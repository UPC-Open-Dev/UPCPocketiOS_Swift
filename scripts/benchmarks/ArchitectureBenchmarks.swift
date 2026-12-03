import Darwin
import SwiftData
import XCTest
@testable import UPCPocket
#if canImport(UPCPocketKit)
import UPCPocketKit
#endif

final class ArchitectureBenchmarks: XCTestCase {
    func testBundledMapDecodeAndRoute() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "campus_map", withExtension: "json", subdirectory: "CampusMapResources"))
        let data = try Data(contentsOf: url)
        #if canImport(UPCPocketKit)
        func decode() throws -> CampusMap {
            let raw = try XCTUnwrap(String(data: data, encoding: .utf8))
            return try XCTUnwrap(CampusMap.companion.parse(raw: raw).value)
        }
        func route(_ map: CampusMap) throws -> MapRoute {
            try XCTUnwrap(map.routePlaces(campus: "tdw", startPlaceId: "south-gate", startPoint: nil,
                                          endPlaceId: "stadium-tennis", bike: true).value)
        }
        #else
        func decode() throws -> CampusMap { try CampusMap(data: data) }
        func route(_ map: CampusMap) throws -> MapRoute {
            try map.routePlaces(campus: "tdw", startPlaceId: "south-gate", startPoint: nil,
                                endPlaceId: "stadium-tennis", bike: true)
        }
        #endif
        let map = try decode()
        XCTAssertEqual(Set(map.campuses.map(\.id)), ["tdw", "gzk"])
        let planned = try route(map)
        XCTAssertGreaterThan(planned.meters, 100)
        XCTAssertGreaterThanOrEqual(planned.walkFromIndex, 0)
        XCTAssertNotNil(planned.destinationEntrance)
        print("BENCHMARK_ROUTE \(planned.meters) \(planned.seconds) \(planned.points.count) \(planned.destinationEntrance ?? "none")")
        try samples("map.decode", work: decode) { $0.campuses.count == 2 }
        try samples("map.route", work: { try route(map) }) { $0.points.count == planned.points.count }
    }

    @MainActor
    func testV3ImportAndOfflineCache() throws {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: "upstream-v3", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let semester = try TimetableImport.parse(data: data)
        let weeks = semester.weeks.count
        XCTAssertGreaterThan(weeks, 0)
        try samples("v3.decode", work: { try TimetableImport.parse(data: data) }) { $0.weeks.count == weeks }

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try LocalData.makeContainer(url: folder.appending(path: "bench.store"))
        let context = store.mainContext
        var time = Date(timeIntervalSince1970: 1_788_750_000)
        try samples("v3.cache.write", work: {
            time.addTimeInterval(1)
            try LocalData.save(semester, in: context, now: time)
            return context.hasChanges
        }) { !$0 }
        try samples("v3.cache.read", work: {
            let rows = try ModelContext(store).fetch(FetchDescriptor<StoredSemester>())
            let row = try XCTUnwrap(rows.first)
            return try LocalData.read(row)
        }) { $0 == semester }
    }

    @MainActor
    func testCampusCacheReadsVersionOne() async throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "campus-cache-v1", withExtension: "json"))
        let folder = URL.cachesDirectory.appending(path: "UPCPocketCampusTimetable", directoryHint: .isDirectory)
        let target = folder.appending(path: "timetable.json")
        // The benchmark only runs in its disposable app container.
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(contentsOf: file).write(to: target, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: target) }
        #if canImport(UPCPocketKit)
        let repo = CampusRepositories(timetableEnabled: true, classroomsEnabled: false).timetable
        func read() async throws -> Int {
            let result = try await repo.cachedWeek(year: "2026-2027", term: "1", week: 1)
            return try XCTUnwrap(result.value).meetings.count
        }
        #else
        let repo = NativeTimetableRepository(transport: SchoolHTTP(timetableEnabled: true, classroomsEnabled: false))
        func read() async throws -> Int {
            let selection = WeekSelection(term: TermID(year: "2026-2027", term: "1"), number: 1)
            return try await repo.cachedWeek(selection).courses.count
        }
        #endif
        for iteration in 0..<23 {
            let start = DispatchTime.now().uptimeNanoseconds
            let meetings = try await read()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            XCTAssertEqual(meetings, 2)
            if iteration >= 3 { print("BENCHMARK_WALL campus.cache.read \(elapsed)") }
        }
    }

    private func samples<T>(_ name: String, work: () throws -> T, matches: (T) -> Bool) throws {
        for iteration in 0..<23 {
            let wall = DispatchTime.now().uptimeNanoseconds
            let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let result = try work()
            let cpuElapsed = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu
            let wallElapsed = DispatchTime.now().uptimeNanoseconds - wall
            XCTAssertTrue(matches(result))
            if iteration >= 3 { print("BENCHMARK \(name) \(wallElapsed) \(cpuElapsed)") }
        }
    }
}
