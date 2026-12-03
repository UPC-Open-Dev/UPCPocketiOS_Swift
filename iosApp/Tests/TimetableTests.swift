import Foundation
import SwiftData
import XCTest
@testable import UPCPocket

final class TimetableTests: XCTestCase {
    private func fixtureURL() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "upstream-v3", withExtension: "json"))
    }

    private func changingFixture(_ edit: (inout [String: Any]) -> Void) throws -> Data {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL())) as? [String: Any])
        edit(&root)
        return try JSONSerialization.data(withJSONObject: root)
    }

    func testFileAndPasteProduceSameSemesterIncludingEmptyWeeks() throws {
        let url = try fixtureURL()
        let result = try TimetableImport.parse(file: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(try TimetableImport.parse(text: "\u{FEFF}" + text), result)
        XCTAssertEqual(result.weeks.map(\.id), Array(1...19))
        XCTAssertTrue(result.weeks[1].days.allSatisfy { $0.courses.isEmpty })
        XCTAssertEqual(result.weeks.last?.days.last?.courses.first?.name, "示例末周课程")
    }

    func testSplitPeriodsAndSameNameCoursesKeepSeparateRows() throws {
        let semester = try TimetableImport.parse(file: fixtureURL())
        let firstDay = semester.weeks[0].days[0]
        let split = firstDay.courses.filter { $0.teacher == "示例教师甲" }
        XCTAssertEqual(firstDay.id, "2026-09-06")
        XCTAssertEqual(split.map(\.startPeriod), [1, 4])
        XCTAssertEqual(split.map(\.endPeriod), [2, 4])
        XCTAssertEqual(split.map(\.time), ["08:00–09:35", "10:45–11:30"])
        XCTAssertEqual(firstDay.courses.first { $0.teacher == "示例教师乙" }?.location, "合成实验楼 B202")
    }

    func testRejectsMissingDuplicateFailedAndMisalignedWeeks() throws {
        for mode in 0...3 {
            let data = try changingFixture { root in
                var weeks = root["weeks"] as! [[String: Any]]
                switch mode {
                case 0: weeks.removeLast()
                case 1: weeks[1] = weeks[0]
                case 2: root["errors"] = [["week": 3]]
                default:
                    var dates = weeks[0]["dates"] as! [String]
                    dates[0] = dates[1]
                    weeks[0]["dates"] = dates
                }
                root["weeks"] = weeks
            }
            XCTAssertThrowsError(try TimetableImport.parse(data: data))
        }
    }

    func testRejectsInvalidCoursesAndMalformedInput() throws {
        let edits: [(String, Any)] = [
            ("week", "2,4~6"), ("lessArr", [1, 15]), ("lessArr", [12, 13]), ("lessArr", ["14"]), ("lessArr", [true]),
            ("course_name", String(repeating: "课", count: 257)), ("teacher", "\u{FFFD}")
        ]
        for (key, invalid) in edits {
            let data = try changingFixture { root in
                var weeks = root["weeks"] as! [[String: Any]]
                var classes = weeks[0]["classes"] as! [[String: Any]]
                var courses = classes[0]["c_1"] as! [[String: Any]]
                courses[0][key] = invalid
                classes[0]["c_1"] = courses
                weeks[0]["classes"] = classes
                root["weeks"] = weeks
            }
            XCTAssertThrowsError(try TimetableImport.parse(data: data), key)
        }
        XCTAssertThrowsError(try TimetableImport.parse(data: Data([0xC3, 0x28])))
        XCTAssertThrowsError(try TimetableImport.parse(text: "{"))
        XCTAssertThrowsError(try TimetableImport.parse(data: Data(count: TimetableImport.maximumBytes + 1)))
    }

    func testTeachingDayUsesShanghaiMidnight() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-06T16:00:00Z"))
        XCTAssertEqual(CampusCalendar.dayID(date), "2026-09-07")
        XCTAssertEqual(CampusCalendar.dayID(date.addingTimeInterval(-1)), "2026-09-06")
        XCTAssertNil(CampusCalendar.date("2026-02-29"))
        XCTAssertNil(CampusCalendar.date("2026-2-30"))
    }

    @MainActor
    func testReplacementAndFailedImportKeepPersistedSemester() throws {
        let url = try fixtureURL()
        let semester = try TimetableImport.parse(file: url)
        let database = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: database) }
        let storeURL = database.appending(path: "test.store")
        do {
            let container = try LocalData.makeContainer(url: storeURL)
            try LocalData.save(semester, in: container.mainContext)
            let replacementData = try changingFixture { root in
                var weeks = root["weeks"] as! [[String: Any]]
                weeks[0]["classes"] = Array(repeating: [String: Any](), count: 7)
                root["weeks"] = weeks
            }
            let replacement = try TimetableImport.parse(data: replacementData)
            try LocalData.save(replacement, in: container.mainContext)
            XCTAssertThrowsError(try LocalData.save(TimetableImport.parse(text: "{"), in: container.mainContext))
        }
        try autoreleasepool {
            let reopened = try LocalData.makeContainer(url: storeURL)
            let rows = try reopened.mainContext.fetch(FetchDescriptor<StoredSemester>())
            XCTAssertEqual(rows.count, 1)
            let stored = try XCTUnwrap(rows.first)
            XCTAssertEqual(stored.source, "manualV3")
            XCTAssertTrue(try LocalData.read(stored).weeks[0].days.allSatisfy { $0.courses.isEmpty })
            stored.payload = Data()
            XCTAssertThrowsError(try LocalData.read(stored))
        }
    }
}
