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

extension PowerTests {
    func testLegacyManualRecordReopensAndInvalidWritesPreserveIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "power.json")
        let legacy = Data(#"{"building":"旧楼","room":"101","kwh":"12.30","recordedAtEpochMillis":1000}"#.utf8)
        try legacy.write(to: file)
        let store = ManualPowerStore(directory: folder)
        let initial = try await store.read().get()
        XCTAssertEqual(initial.building, "旧楼")
        XCTAssertEqual(initial.recordedAt.timeIntervalSince1970, 1)
        for bad in ["-1", "NaN", "1e3", "1.2345", "", "99999999"] {
            let failed = await store.save(building: "楼", room: "101", kwh: bad)
            XCTAssertThrowsError(try failed.get()) { XCTAssertEqual($0 as? PocketIssue, .invalidInput) }
        }
        XCTAssertEqual(try Data(contentsOf: file), legacy)
        let newer = try await store.save(building: " 新楼 ", room: " 201 ", kwh: " 26.4 ").get()
        let reopened = try await ManualPowerStore(directory: folder).read().get()
        XCTAssertEqual(reopened, newer)
        XCTAssertEqual(newer.building, "新楼")
        XCTAssertEqual(newer.room, "201")
        try Data(#"{"building":"楼","room":"101","kwh":"NaN","recordedAtEpochMillis":1}"#.utf8).write(to: file)
        let corrupt = await store.read()
        XCTAssertThrowsError(try corrupt.get()) { XCTAssertEqual($0 as? PocketIssue, .storage) }
        try await store.clear().get()
        let absent = await store.read()
        XCTAssertThrowsError(try absent.get()) { XCTAssertEqual($0 as? PocketIssue, .cacheMissing) }
    }

    func testRechargeEstimateKeepsFixedPointBoundsAndHalfUpRounding() {
        XCTAssertEqual(PowerEstimate.kwh(amount: "10", unitPrice: "0.5"), "20.00")
        XCTAssertEqual(PowerEstimate.kwh(amount: "0.01", unitPrice: "0.4"), "0.03")
        XCTAssertEqual(PowerEstimate.kwh(amount: "0", unitPrice: "1"), "0.00")
        XCTAssertEqual(PowerEstimate.kwh(amount: "9999999.99", unitPrice: "0.0001"), "99999999900.00")
        for (amount, price) in [("1", "0"), ("1", "0.00001"), ("1.001", "1"), ("-1", "1"), ("1", "NaN"), ("10000000", "1")] {
            XCTAssertNil(PowerEstimate.kwh(amount: amount, unitPrice: price))
        }
    }
}
