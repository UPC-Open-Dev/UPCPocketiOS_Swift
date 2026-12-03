import Foundation
import SwiftData
import XCTest
@testable import UPCPocket

final class LocalDataTests: XCTestCase {
    @MainActor
    func testReminderIsIndependentOfDeadlineAndCompletion() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let task = PersonalTask(title: "示例待办", dueAt: now.addingTimeInterval(-120))
        task.reminderID = UUID()
        task.reminderAt = now.addingTimeInterval(60)
        XCTAssertEqual(TaskReminder.from(task, now: now)?.fireDate, task.reminderAt)
        task.completed = true
        XCTAssertNil(TaskReminder.from(task, now: now))
        task.completed = false
        XCTAssertNil(TaskReminder.from(task, now: now.addingTimeInterval(61)))
        task.reminderAt = nil
        XCTAssertNil(TaskReminder.from(task, now: now))
    }

    @MainActor
    func testFocusRestoresFromDiskAndFinishesOnce() throws {
        let database = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: database) }
        let storeURL = database.appending(path: "test.store")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        do {
            let store = try LocalData.makeContainer(url: storeURL)
            try LocalData.startFocus(minutes: 1, in: store.mainContext, now: start)
            try LocalData.startFocus(minutes: 5, in: store.mainContext, now: start)
        }
        try autoreleasepool {
            let store = try LocalData.makeContainer(url: storeURL)
            let context = store.mainContext
            let active = try LocalData.reconcileFocus(in: context, now: start.addingTimeInterval(59))
            XCTAssertEqual(active?.endsAt, start.addingTimeInterval(60))
            for offset: TimeInterval in [60, 90] {
                XCTAssertNil(try LocalData.reconcileFocus(in: context, now: start.addingTimeInterval(offset)))
            }
            let history = try context.fetch(FetchDescriptor<FocusSession>())
            XCTAssertEqual(history.count, 1)
            XCTAssertEqual(history.first?.completedAt, start.addingTimeInterval(60))

            try LocalData.startFocus(minutes: 1, in: context, now: start.addingTimeInterval(90))
            try LocalData.cancelFocus(in: context, now: start.addingTimeInterval(91))
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<FocusSession>()), 1)
        }
    }

    @MainActor
    func testLegacyCampusRowsStayHiddenAndCleanupKeepsPersonalData() throws {
        let container = try LocalData.makeContainer(inMemory: true)
        let context = container.mainContext
        let term = Semester(year: "2026-2027", term: "1", weeks: [
            TeachingWeek(id: 1, days: [TeachingDay(id: "2026-09-07", courses: [])])
        ])
        let encoded = try JSONEncoder().encode(term)
        try LocalData.save(term, in: context)
        try LocalData.commit(context) {
            context.insert(StoredSemester(semester: term, payload: encoded,
                                         source: StoredSemester.schoolSyncSource, importedAt: .now))
            context.insert(PersonalEvent(title: "个人日程", startsAt: .now))
            context.insert(PersonalTask(title: "个人待办", dueAt: nil))
        }

        let manual = ManualTimetable(context: context)
        manual.restore(on: "2026-09-07")
        XCTAssertEqual(manual.index?.terms.count, 1)
        XCTAssertEqual(manual.today?.isImported, true)
        try LocalData.clearSchoolTimetables(in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StoredSemester>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PersonalEvent>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PersonalTask>()), 1)
    }

}
