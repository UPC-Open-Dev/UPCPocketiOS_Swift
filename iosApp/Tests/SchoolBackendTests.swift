import XCTest
@testable import UPCPocket

final class SchoolBackendTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_788_750_000)
    private let selection = WeekSelection(term: TermID(year: "2026-2027", term: "1"), number: 1)
    private let landing = SchoolLoginPolicy.appOrigin + SchoolLoginPolicy.landingPath

    override func tearDown() {
        CampusURLProtocol.configure { _ in .error(.badURL) }
        super.tearDown()
    }

    func testCASWeekAndVersionOneCacheRoundTripAcrossRelaunch() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (transport, repo) = repository(in: folder)
        let index = try fixture("campus-index")
        let week = try fixture("campus-week")
        CampusURLProtocol.configure { request in
            XCTAssertEqual(request.url?.host, "app.upc.edu.cn")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), self.landing)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Requested-With"), "XMLHttpRequest")
            switch request.url?.path {
            case SchoolEndpoint.index.rawValue:
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "indexOnly=a; session=before")
                return .reply(200, ["Set-Cookie": "session=after; Path=/; Secure; HttpOnly, ignored=value; Domain=.upc.edu.cn; Path=/"], index)
            case SchoolEndpoint.week.rawValue:
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "session=after")
                XCTAssertEqual(CampusURLProtocol.form(request), "year=2026-2027&term=1&week=1&type=2")
                return .reply(200, [:], week)
            default: return .error(.badURL)
            }
        }
        await expect(.cacheMissing) { try await repo.cachedIndex() }
        await expect(.authRequired) { try await repo.syncWeek(selection) }
        XCTAssertEqual(transport.requestCount, 0)
        let attempt = try await repo.beginLogin()
        await expect(.loginInProgress) { try await repo.cachedIndex() }
        let loggedIn = try await repo.completeLogin(attempt, landing: landing, cookies: [
            try cookie("session", value: "before"),
            try cookie("indexOnly", value: "a", path: SchoolEndpoint.index.rawValue),
            try cookie("parent", value: "never", domain: ".upc.edu.cn"),
            try cookie("other", value: "never", domain: "cas.upc.edu.cn"),
        ])
        XCTAssertEqual(loggedIn.currentTerm, selection.term)
        XCTAssertEqual(loggedIn.terms.first?.startDate, "2026-09-06")
        XCTAssertEqual(loggedIn.reportedWeek, 1)
        await expect(.cacheMissing) { try await repo.cachedWeek(selection) }
        let synced = try await repo.syncWeek(selection)
        XCTAssertEqual(synced.days.count, 7)
        XCTAssertEqual(synced.courses.map(\.firstPeriod), [2, 6])
        XCTAssertEqual(synced.courses.map(\.lastPeriod), [3, 6])
        XCTAssertEqual(synced.courses.map(\.day), ["2026-09-07", "2026-09-07"])

        let (_, reopened) = repository(in: folder)
        let offline = try await reopened.cachedWeek(on: "2026-9-7")
        XCTAssertEqual(offline.courses, synced.courses)
        await expect(.authRequired) { try await reopened.refreshIndex() }
        await expect(.cacheMissing) { try await reopened.cachedWeek(on: "2026-09-13") }
        let archive = try XCTUnwrap(TimetableArchive(directory: folder).read())
        let first = try XCTUnwrap(archive.weeks.first?.meetings.first)
        XCTAssertEqual(first.sourcePeriods, [6, 3, 2, 2])
        XCTAssertEqual(first.teachingWeeks, [1, 2, 3, 4, 5, 7, 9])
        XCTAssertEqual(first.isoWeekday, 1)
        let raw = try Data(contentsOf: folder.appending(path: "timetable.json"))
        let encoded = try XCTUnwrap(String(data: raw, encoding: .utf8))
        XCTAssertTrue(encoded.contains(#""credit":null"#))
        XCTAssertFalse(encoded.contains("session="))
        XCTAssertEqual(transport.requestCount, 2)
    }

    func testEmptyWeekMalformedResponseAndSessionExpiry() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (transport, repo) = repository(in: folder)
        let index = try fixture("campus-index")
        let week = try fixture("campus-week")
        let empty = Data(#"{"e":0,"d":{"weekdays":["2026-09-06","2026-09-07","2026-09-08","2026-09-09","2026-09-10","2026-09-11","2026-09-12"],"classes":[{},{},{},{},{},{},{}]}}"#.utf8)
        CampusURLProtocol.configure { .reply(200, [:], $0.url?.path == SchoolEndpoint.index.rawValue ? index : empty) }
        let attempt = try await repo.beginLogin()
        _ = try await repo.completeLogin(attempt, landing: landing, cookies: [try cookie("session", value: "a")])
        let result = try await repo.syncWeek(selection)
        XCTAssertTrue(result.courses.isEmpty)
        let misaligned = String(decoding: week, as: UTF8.self).replacingOccurrences(of: "2026-09-07", with: "2026-09-08")
        CampusURLProtocol.configure { _ in .reply(200, [:], Data(misaligned.utf8)) }
        await expect(.invalidResponse) { try await repo.syncWeek(selection) }
        let cached = try await repo.cachedWeek(selection)
        XCTAssertEqual(cached.days, result.days)
        XCTAssertTrue(cached.courses.isEmpty)

        CampusURLProtocol.configure { _ in .reply(302, ["Location": SchoolLoginPolicy.url.absoluteString], Data()) }
        await expect(.authRequired) { try await repo.syncWeek(selection) }
        await expect(.authRequired) { try await repo.syncWeek(selection) }
        XCTAssertEqual(transport.requestCount, 4)
    }

    func testSchoolTimetableAcceptsPeriodTwelveAndRejectsOccupiedLaterPeriods() throws {
        let term = try XCTUnwrap(SchoolTimetable.index(from: fixture("campus-index"), now: date).terms.first)
        let fixture = String(decoding: try fixture("campus-week"), as: UTF8.self)
        for period in [12, 13, 14] {
            let document = fixture.replacingOccurrences(of: #""6.0",3,2,2"#, with: String(period))
            let result = { try SchoolTimetable.week(from: Data(document.utf8), term: term, number: 1, now: self.date) }
            if period == 12 {
                XCTAssertEqual(try result().meetings.map(\.endPeriod), [12])
            } else {
                XCTAssertThrowsError(try result()) { XCTAssertEqual($0 as? PocketIssue, .invalidResponse) }
            }
        }
    }

    func testIndexRefreshPreservesOnlyCompatibleCachedTerms() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (_, repo) = repository(in: folder)
        let index = try fixture("campus-index")
        let week = try fixture("campus-week")
        CampusURLProtocol.configure { .reply(200, [:], $0.url?.path == SchoolEndpoint.index.rawValue ? index : week) }
        let attempt = try await repo.beginLogin()
        _ = try await repo.completeLogin(attempt, landing: landing, cookies: [try cookie("session", value: "a")])
        _ = try await repo.syncWeek(selection)
        _ = try await repo.refreshIndex()
        let cached = try await repo.cachedWeek(selection)
        XCTAssertEqual(cached.courses.count, 2)
        let changed = String(decoding: index, as: UTF8.self).replacingOccurrences(of: "2026-9-6", with: "2026-9-7")
        CampusURLProtocol.configure { _ in .reply(200, [:], Data(changed.utf8)) }
        let updated = try await repo.refreshIndex()
        XCTAssertEqual(updated.terms.first?.startDate, "2026-09-07")
        await expect(.cacheMissing) { try await repo.cachedWeek(selection) }
    }

    func testCancelledAttemptAndLateWeekCannotPublishAfterAccountChange() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (_, repo) = repository(in: folder)
        let index = try fixture("campus-index")
        let started = expectation(description: "Old week started")
        let stopped = expectation(description: "Old week cancelled")
        CampusURLProtocol.configure {
            if $0.url?.path == SchoolEndpoint.index.rawValue { return .reply(200, [:], index) }
            started.fulfill()
            return .pending { stopped.fulfill() }
        }
        let abandoned = try await repo.beginLogin()
        try await repo.cancelLogin(abandoned)
        await expect(.superseded) { try await repo.completeLogin(abandoned, landing: landing, cookies: []) }
        let first = try await repo.beginLogin()
        _ = try await repo.completeLogin(first, landing: landing, cookies: [try cookie("session", value: "old")])
        let old = Task { try await repo.syncWeek(selection) }
        await fulfillment(of: [started], timeout: 5)
        let next = try await repo.beginLogin()
        await expect(.superseded) { try await old.value }
        await fulfillment(of: [stopped], timeout: 5)
        await expect(.loginInProgress) { try await repo.cachedIndex() }
        _ = try await repo.completeLogin(next, landing: landing, cookies: [try cookie("session", value: "new")])
        await expect(.cacheMissing) { try await repo.cachedWeek(selection) }
    }

    func testCorruptSnapshotAndCleanupMarkerAreSafeAcrossRestart() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (_, repo) = repository(in: folder)
        let raw = folder.appending(path: "timetable.json")
        try Data("corrupt".utf8).write(to: raw)
        await expect(.storage) { try await repo.cachedIndex() }
        try await repo.signOut()
        await expect(.cacheMissing) { try await repo.cachedIndex() }
        let pending = folder.appending(path: "timetable.pending")
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: false)
        try Data().write(to: folder.appending(path: "cleanup-required"))
        let (_, reopened) = repository(in: folder)
        await expect(.storage) { try await reopened.cachedIndex() }
        try await reopened.signOut()
        await expect(.cacheMissing) { try await reopened.cachedIndex() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testClassroomFormIntersectionAndValidEmptyResults() async throws {
        let transport = SchoolHTTP(timetableEnabled: true, classroomsEnabled: true, protocolClasses: [CampusURLProtocol.self])
        var filters = ClassroomFilters(campus: .guzhenkou, day: "2026-9-7", building: " 示例楼 ", periods: [13, 1])
        let json = #"{"e":0,"d":{"js":{"示例楼":[{"code":"demo-101"}]},"listLh":[{"id":"示例楼"}],"all":{"示例楼":[{"code":"demo-101","name":"示例 101","jxlm":"示例楼","xqm":"古镇口校区","num":"48"},{"code":"demo-102","name":"示例 102","jxlm":"示例楼","xqm":"古镇口校区","num":""}]}}}"#
        CampusURLProtocol.configure { request in
            XCTAssertEqual(request.url?.path, SchoolEndpoint.classrooms.rawValue)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
            XCTAssertEqual(CampusURLProtocol.form(request)?.removingPercentEncoding,
                           "xq=古镇口校区&date=2026-09-07&lh=示例楼&jc[]=1&jc[]=13")
            return .reply(200, [:], Data(json.utf8))
        }
        let result = try await SchoolClassrooms.query(filters, using: transport)
        XCTAssertEqual(result.buildings, ["全部", "示例楼"])
        XCTAssertEqual(result.rooms.map(\.id), ["demo-101"])
        XCTAssertEqual(result.rooms.first?.capacity, 48)
        for invalid in [
            json.replacingOccurrences(of: #""js":{"示例楼":[{"code":"demo-101"}]},"#, with: ""),
            json.replacingOccurrences(of: #""js":{"示例楼""#, with: #""js":{"其他楼""#)
        ] {
            CampusURLProtocol.configure { _ in .reply(200, [:], Data(invalid.utf8)) }
            await expect(.invalidResponse) { try await SchoolClassrooms.query(filters, using: transport) }
        }
        CampusURLProtocol.configure { _ in .reply(200, [:], Data(#"{"e":0,"d":{"all":[],"js":[],"listLh":[]}}"#.utf8)) }
        let empty = try await SchoolClassrooms.query(filters, using: transport)
        XCTAssertTrue(empty.rooms.isEmpty)
        filters.periods = [14]
        await expect(.invalidInput) { try await SchoolClassrooms.query(filters, using: transport) }
        XCTAssertEqual(transport.requestCount, 4)
    }

    func testTransportCancellationAndBoundedResponse() async throws {
        let transport = SchoolHTTP(timetableEnabled: true, classroomsEnabled: true, protocolClasses: [CampusURLProtocol.self])
        let started = expectation(description: "Request started")
        let stopped = expectation(description: "Transport cancelled")
        CampusURLProtocol.configure { _ in
            started.fulfill()
            return .pending { stopped.fulfill() }
        }
        let active = Task { try await transport.request(.classrooms) }
        await fulfillment(of: [started], timeout: 5)
        active.cancel()
        do {
            _ = try await active.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        await fulfillment(of: [stopped], timeout: 5)
        CampusURLProtocol.configure { _ in .reply(200, [:], Data(repeating: 120, count: SchoolHTTP.responseLimit + 1)) }
        await expect(.responseTooLarge) { try await transport.request(.classrooms) }
        CampusURLProtocol.configure { _ in .error(.timedOut) }
        await expect(.timeout) { try await transport.request(.classrooms) }
        CampusURLProtocol.configure { _ in .error(.notConnectedToInternet) }
        await expect(.network) { try await transport.request(.classrooms) }
    }

    private func expect<T>(_ issue: PocketIssue, file: StaticString = #filePath, line: UInt = #line,
                           _ action: () async throws -> T) async {
        do {
            _ = try await action()
            XCTFail("Expected \(issue)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PocketIssue, issue, file: file, line: line)
        }
    }

    private func fixture(_ name: String) throws -> Data {
        let bundle = Bundle(for: SchoolBackendTests.self)
        return try Data(contentsOf: XCTUnwrap(bundle.url(forResource: name, withExtension: "json")))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func repository(in folder: URL) -> (SchoolHTTP, NativeTimetableRepository) {
        let transport = SchoolHTTP(timetableEnabled: true, classroomsEnabled: true, protocolClasses: [CampusURLProtocol.self])
        let now = date
        return (transport, NativeTimetableRepository(transport: transport, archive: TimetableArchive(directory: folder), clock: { now }))
    }

    private func cookie(_ name: String, value: String, domain: String = "app.upc.edu.cn", path: String = "/") throws -> HTTPCookie {
        try XCTUnwrap(HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: path]))
    }
}

/// This protocol claims every request from the isolated test session, including unexpected destinations.
private final class CampusURLProtocol: URLProtocol, @unchecked Sendable {
    enum Outcome {
        case reply(Int, [String: String], Data)
        case error(URLError.Code)
        case pending(() -> Void)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (URLRequest) -> Outcome = { _ in .error(.badURL) }
    private var onStop: (() -> Void)?

    static func configure(_ handler: @escaping (URLRequest) -> Outcome) {
        lock.withLock { self.handler = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = Self.lock.withLock { Self.handler }(request)
        switch response {
        case .reply(let status, let headers, let data):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .error(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .pending(let stopped):
            onStop = stopped
        }
    }

    override func stopLoading() {
        onStop?()
        onStop = nil
    }

    static func form(_ request: URLRequest) -> String? {
        if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 512)
        var count = stream.read(&buffer, maxLength: buffer.count)
        while count > 0 {
            data.append(contentsOf: buffer.prefix(count))
            count = stream.read(&buffer, maxLength: buffer.count)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
