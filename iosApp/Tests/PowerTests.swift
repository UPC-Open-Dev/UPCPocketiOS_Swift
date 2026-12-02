import XCTest
@testable import UPCPocket

@MainActor
private final class FakePowerStorage: PowerStorage {
    var value: PowerEntry?
    var failure: PocketIssue?
    func read() async -> Result<PowerEntry, PocketIssue> {
        if let failure { return .failure(failure) }
        if let value { return .success(value) }
        return .failure(.cacheMissing)
    }
    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue> {
        if let failure { return .failure(failure) }
        let entry = PowerEntry(building: building, room: room, kwh: kwh, recordedAt: Date())
        value = entry
        return .success(entry)
    }
    func clear() async -> Result<Void, PocketIssue> {
        if let failure { return .failure(failure) }
        value = nil; return .success(())
    }
}

@MainActor
private final class DelayedPowerStorage: PowerStorage {
    var pending: CheckedContinuation<Result<PowerEntry, PocketIssue>, Never>?
    func read() async -> Result<PowerEntry, PocketIssue> {
        await withCheckedContinuation { pending = $0 }
    }
    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue> {
        .success(PowerEntry(building: building, room: room, kwh: kwh, recordedAt: Date()))
    }
    func clear() async -> Result<Void, PocketIssue> { .success(()) }
}

@MainActor
final class PowerTests: XCTestCase {
    func testOldRestoreCannotOverwriteClear() async {
        let storage = DelayedPowerStorage()
        let model = PowerModel(storage: storage)
        let task = Task { await model.restore() }
        while storage.pending == nil { await Task.yield() }
        await model.clear()
        storage.pending?.resume(returning: .success(PowerEntry(building: "旧楼", room: "101", kwh: "1", recordedAt: Date())))
        await task.value
        XCTAssertNil(model.entry)
    }
    func testOldRestoreCannotOverwriteSave() async {
        let storage = DelayedPowerStorage()
        let model = PowerModel(storage: storage)
        let task = Task { await model.restore() }
        while storage.pending == nil { await Task.yield() }
        await model.save(building: "新楼", room: "202", kwh: "2")
        storage.pending?.resume(returning: .success(PowerEntry(building: "旧楼", room: "101", kwh: "1", recordedAt: Date())))
        await task.value
        XCTAssertEqual(model.entry?.building, "新楼")
    }
    func testRestoreSaveClearAndFailure() async {
        let storage = FakePowerStorage()
        let model = PowerModel(storage: storage)
        await model.restore()
        XCTAssertEqual(model.summary, "尚无电量记录")
        await model.save(building: "一号楼", room: "101", kwh: "12")
        XCTAssertTrue(model.summary.contains("12 度"))
        storage.failure = .storage
        await model.clear()
        XCTAssertNotNil(model.entry)
        XCTAssertNotNil(model.issue)
        storage.failure = nil
        await model.clear()
        XCTAssertNil(model.entry)
    }
}
