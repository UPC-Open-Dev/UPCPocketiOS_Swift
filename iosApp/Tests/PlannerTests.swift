import SwiftData
import XCTest
@testable import UPCPocket

@MainActor
final class PlannerTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "PlannerTests.\(UUID())")! }

    func testLegacyPlannerMigrationPreservesDateAndCompletion() throws {
        struct LegacySnapshot: Encodable {
            let items: [PlannerItem]
            let records: [FocusRecord] = []
        }
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-08-31T16:30:00Z"))
        let item = PlannerItem(title: "旧待办", isCompleted: true, scheduledAt: date)
        let store = defaults()
        store.set(try JSONEncoder().encode(LegacySnapshot(items: [item])), forKey: "localPlanner.v1")
        let planner = LocalPlanner(defaults: store)
        let container = try LocalData.makeContainer(inMemory: true)
        let context = container.mainContext
        try LocalData.migratePlannerItems(planner.allItems, in: context)
        try LocalData.migratePlannerItems(planner.allItems, in: context)
        planner.finishItemMigration()

        let tasks = try context.fetch(FetchDescriptor<PersonalTask>())
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.dueAt, date)
        XCTAssertEqual(tasks.first?.completed, true)
        XCTAssertTrue(LocalPlanner(defaults: store).allItems.isEmpty)
        XCTAssertEqual(PersonalEvent(title: "跨时区日程", startsAt: date).campusDay, "2025-09-01")
    }

    func testCorruptStorageIsNotOverwritten() {
        let store = defaults()
        let bad = Data("invalid".utf8)
        store.set(bad, forKey: "localPlanner.v1")
        let model = LocalPlanner(defaults: store)
        XCTAssertNotNil(model.storageIssue)
        model.start(phase: .work, minutes: 1)
        model.finishItemMigration()
        XCTAssertEqual(store.data(forKey: "localPlanner.v1"), bad)
    }
}
