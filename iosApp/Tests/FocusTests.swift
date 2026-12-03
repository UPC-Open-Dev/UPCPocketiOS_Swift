import XCTest
@testable import UPCPocket

@MainActor
final class FocusTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "FocusTests.\(UUID())")! }
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testPauseResumeAndCompletionAcrossRestartIsRecordedOnce() {
        let store = defaults()
        let model = LocalPlanner(defaults: store, now: start)
        model.start(phase: .work, minutes: 2, now: start)
        model.pause(now: start.addingTimeInterval(30))
        let paused = LocalPlanner(defaults: store, now: start.addingTimeInterval(500))
        XCTAssertEqual(paused.remaining(now: start.addingTimeInterval(500)), 90)
        paused.resume(now: start.addingTimeInterval(500))
        let completed = LocalPlanner(defaults: store, now: start.addingTimeInterval(600))
        XCTAssertNil(completed.timer)
        XCTAssertEqual(completed.completedPhase, .work)
        XCTAssertEqual(completed.records.count, 1)
        XCTAssertEqual(completed.records[0].finishedAt, start.addingTimeInterval(590))
        XCTAssertEqual(completed.records[0].minutes, 2)
        XCTAssertEqual(LocalPlanner(defaults: store, now: start.addingTimeInterval(700)).records.count, 1)
    }

    func testFractionalPauseDoesNotExtendDeadline() {
        let model = LocalPlanner(defaults: defaults(), now: start)
        model.start(phase: .work, minutes: 1, now: start)
        model.pause(now: start.addingTimeInterval(0.25))
        XCTAssertEqual(model.timer!.pausedSeconds!, 59.75, accuracy: 0.0001)
        model.resume(now: start.addingTimeInterval(10))
        XCTAssertEqual(model.timer!.deadline!.timeIntervalSince(start), 69.75, accuracy: 0.0001)
    }

    func testRestCancelAndInvalidDurationDoNotCreateWorkRecords() {
        let model = LocalPlanner(defaults: defaults(), now: start)
        model.start(phase: .work, minutes: 0, now: start)
        XCTAssertNil(model.timer)
        model.start(phase: .rest, minutes: 1, now: start)
        model.reconcile(now: start.addingTimeInterval(60))
        XCTAssertTrue(model.records.isEmpty)
        XCTAssertEqual(model.completedPhase, .rest)
        model.start(phase: .work, minutes: 1, now: start)
        XCTAssertNil(model.completedPhase)
        model.cancel(now: start.addingTimeInterval(30))
        XCTAssertNil(model.timer)
        XCTAssertTrue(model.records.isEmpty)
    }

    func testCompletionUsesShanghaiDeadlineDay() {
        let date = ISO8601DateFormatter().date(from: "2025-08-31T15:59:30Z")!
        let model = LocalPlanner(defaults: defaults(), now: date)
        model.start(phase: .work, minutes: 1, now: date)
        model.reconcile(now: date.addingTimeInterval(120))
        XCTAssertEqual(model.focusedMinutes(on: "2025-08-31"), 0)
        XCTAssertEqual(model.focusedMinutes(on: "2025-09-01"), 1)
    }
}
