import XCTest
@testable import UPCPocket

@MainActor
final class CampusModelsTests: XCTestCase {
    private let term = TermID(year: "2025-2026", term: "1")
    private var selection: WeekSelection { WeekSelection(term: term, number: 1) }
    private var index: SchoolIndex {
        SchoolIndex(terms: [SchoolTerm(id: term, label: "学期", startDate: "2025-09-01", totalWeeks: 20)], currentTerm: term, reportedWeek: 1)
    }
    private func week(_ number: Int = 1, courses: [CourseMeeting] = []) -> SchoolWeek {
        SchoolWeek(selection: WeekSelection(term: term, number: number), days: (1...7).map { String(format: "2025-09-%02d", $0 + (number - 1) * 7) }, courses: courses, fetchedAt: Date(timeIntervalSince1970: 0))
    }
    private func defaults() -> UserDefaults {
        let name = "UPCPocketTests.\(UUID().uuidString)"
        let result = UserDefaults(suiteName: name)!
        result.removePersistentDomain(forName: name)
        return result
    }
    private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testShanghaiDateAcrossUTCDateBoundaryAndTermWeeks() {
        XCTAssertEqual(CampusClock.day(instant("2025-08-31T16:00:00Z")), "2025-09-01")
        XCTAssertEqual(CampusClock.minuteOfDay(instant("2025-08-31T16:00:00Z")), 0)
        XCTAssertNil(CampusClock.date("2025-02-30"))
        XCTAssertEqual(index.suggestedWeek(on: "2025-09-08")?.number, 2)
        XCTAssertEqual(index.activeWeek(on: "2025-09-08")?.number, 2)
        XCTAssertNil(index.activeWeek(on: "2026-01-19"))
    }

    func testWeekLayoutThresholdAndAccessibility() {
        XCTAssertFalse(WeekLayout.usesColumns(width: 279, accessibilitySize: false))
        XCTAssertTrue(WeekLayout.usesColumns(width: 280, accessibilitySize: false))
        XCTAssertTrue(WeekLayout.usesColumns(width: 350, accessibilitySize: false))
        XCTAssertFalse(WeekLayout.usesColumns(width: 1000, accessibilitySize: true))
        XCTAssertEqual(WeekLayout.periods, 1...12)
    }

    func testWeekGridGroupsOnlyOverlappingPeriods() {
        func course(_ id: String, start: Int, end: Int) -> CourseMeeting {
            CourseMeeting(id: id, name: id, day: "2025-09-01", firstPeriod: start, lastPeriod: end,
                          location: nil, teacher: nil, weeks: "")
        }
        let blocks = TimetableGridBlock.make(for: [
            course("晚课", start: 11, end: 12),
            course("早课 A", start: 1, end: 2),
            course("早课 B", start: 2, end: 4),
            course("早课 C", start: 4, end: 6),
            course("相邻课", start: 7, end: 7)
        ])
        XCTAssertEqual(blocks.map(\.firstPeriod), [1, 7, 11])
        XCTAssertEqual(blocks.map(\.lastPeriod), [6, 7, 12])
        XCTAssertEqual(blocks.map { $0.courses.map(\.id) }, [["早课 A", "早课 B", "早课 C"], ["相邻课"], ["晚课"]])
    }

    func testLegacyWeekKeepsSupportedCoursesWithoutRewritingThem() {
        let day = "2025-09-01"
        let courses = [12, 13, 14].map { period in
            CourseMeeting(id: String(period), name: "合成课程", day: day, firstPeriod: period, lastPeriod: period,
                          location: nil, teacher: nil, weeks: "")
        }
        let week = SchoolWeek(selection: WeekSelection(term: TermID(year: "2025", term: "1"), number: 1),
                              days: [day], courses: courses, fetchedAt: .now)
        XCTAssertEqual(week.courses(on: day), [courses[0]])
    }

    func testCoursePaletteUsesStableNormalizedNames() {
        XCTAssertEqual(CoursePalette.index(for: "高等数学"), 7)
        XCTAssertEqual(CoursePalette.index(for: "  高等数学\n"), CoursePalette.index(for: "高等数学"))
        XCTAssertEqual(CoursePalette.index(for: "Café"), CoursePalette.index(for: "Cafe\u{0301}"))
    }

    func testActionableCampusErrors() {
        for issue in [PocketIssue.invalidInput, .authRequired, .loginInProgress, .superseded, .cacheMissing, .network, .timeout, .upstream, .invalidResponse, .responseTooLarge, .storage, .cancelled, .campusAccessDisabled, .blockedPage, .webConnection, .unexpected] {
            XCTAssertFalse(issue.title.isEmpty)
            XCTAssertFalse(issue.detail.isEmpty)
        }
    }

    func testRealBellScheduleDoesNotInventPeriods13And14() {
        let service = NativeSchoolService()
        XCTAssertNotNil(service.time(for: 1))
        XCTAssertEqual(service.time(for: 12)?.endsAt, "21:25")
        XCTAssertNil(service.time(for: 13))
        XCTAssertNil(service.time(for: 14))
        XCTAssertNil(service.time(for: 0))
    }

    func testNextCourseUsesTodayAndSkipsUnknownTimes() {
        let courses = [
            CourseMeeting(id: "early", name: "早", day: "2025-09-01", firstPeriod: 1, lastPeriod: 1, location: nil, teacher: nil, weeks: ""),
            CourseMeeting(id: "next", name: "下节", day: "2025-09-01", firstPeriod: 3, lastPeriod: 3, location: nil, teacher: nil, weeks: ""),
            CourseMeeting(id: "unknown", name: "未知", day: "2025-09-01", firstPeriod: 12, lastPeriod: 12, location: nil, teacher: nil, weeks: ""),
            CourseMeeting(id: "tomorrow", name: "明天", day: "2025-09-02", firstPeriod: 1, lastPeriod: 1, location: nil, teacher: nil, weeks: "")
        ]
        let time: (CourseMeeting) -> BellTime? = { course in
            switch course.firstPeriod {
            case 1: BellTime(startsAt: "08:00", endsAt: "08:45")
            case 3: BellTime(startsAt: "10:00", endsAt: "10:45")
            default: nil
            }
        }
        XCTAssertEqual(week(courses: courses).nextCourse(at: instant("2025-09-01T01:00:00Z"), time: time)?.id, "next")
        XCTAssertNil(week(courses: courses).nextCourse(at: instant("2025-09-01T04:00:00Z"), time: time))
    }

    func testCacheMissingAndEmptyWeekAreDistinctAndHistoryDoesNotReplaceToday() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, campusEnabled: true, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        XCTAssertEqual(model.today.value?.days.count, 7)
        XCTAssertEqual(model.today.value?.courses.count, 0)
        service.selected = .failure(.cacheMissing)
        await model.select(WeekSelection(term: term, number: 2))
        if case .failed(.cacheMissing) = model.week {} else { XCTFail("Expected missing historical cache") }
        XCTAssertEqual(model.today.value?.selection.number, 1)
    }

    func testExplicitLoginCancelAndLoginThenSyncAndSignOut() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, campusEnabled: true, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        XCTAssertEqual(service.loginCount, 0)
        await model.synchronize()
        XCTAssertEqual(model.session, .awaiting)
        XCTAssertEqual(service.syncCount, 0)
        await model.cancelLogin()
        XCTAssertEqual(service.cancelCount, 1)
        XCTAssertEqual(model.session, .signedOut)
        await model.synchronize()
        let login = try! XCTUnwrap(model.login)
        await model.completeLogin(id: login.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(model.session, .signedIn)
        XCTAssertEqual(service.syncCount, 1)
        await model.signOut()
        XCTAssertEqual(service.signOutCount, 4)
        XCTAssertNil(model.selection)
        XCTAssertNil(model.today.value)
        if case .failed(.cacheMissing) = model.week {} else { XCTFail("Expected cleared cache") }
    }

    func testSettingsLoginAutomaticallySyncsAndRetriesTransientHandoff() async throws {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, campusEnabled: true, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.beginLogin()
        let attempt = try XCTUnwrap(model.login)
        service.complete = { .failure(.authRequired) }
        let landing = "https://example.test/landing"
        await model.completeLogin(id: attempt.id, landing: landing, cookies: [])
        XCTAssertEqual(model.session, .awaiting)
        XCTAssertEqual(model.login?.id, attempt.id)
        XCTAssertEqual(model.notice, .authRequired)
        XCTAssertEqual(service.syncCount, 0)

        service.complete = nil
        await model.completeLogin(id: attempt.id, landing: landing, cookies: [])
        XCTAssertEqual(model.session, .signedIn)
        XCTAssertNil(model.login)
        XCTAssertEqual(service.syncedSelections, [selection])
        XCTAssertEqual(model.week.value?.selection, selection)
        XCTAssertEqual(model.today.value?.selection, selection)
    }

    func testSignedInWeekSelectionUsesCacheAndFetchesOnlyMissingWeek() async throws {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, campusEnabled: true, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.beginLogin()
        let attempt = try XCTUnwrap(model.login)
        await model.completeLogin(id: attempt.id, landing: "https://example.test/landing", cookies: [])

        let second = WeekSelection(term: term, number: 2)
        service.today = .success(week(2))
        service.selected = .failure(.cacheMissing)
        await model.select(second)
        XCTAssertEqual(service.syncedSelections, [selection, second])
        XCTAssertEqual(model.week.value?.selection, second)

        service.selected = .success(week())
        await model.select(selection)
        XCTAssertEqual(service.syncedSelections, [selection, second])
        XCTAssertEqual(model.week.value?.selection, selection)
    }

    func testCancellingLoginDuringCacheRestoreHidesOldWeek() async {
        let cached = week()
        let service = FakeTimetable(index: index, today: cached, selected: cached)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextTodayRead = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(cached)
        }
        let model = TimetableModel(service: service, campusEnabled: true, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        let restoring = Task { await model.restore() }
        for await _ in entered.stream {}

        await model.beginLogin()
        XCTAssertEqual(model.session, .awaiting)
        await model.cancelLogin()
        release.continuation.finish()
        await restoring.value

        XCTAssertNil(model.selection)
        XCTAssertNil(model.week.value)
        XCTAssertNil(model.today.value)
    }

    func testOfflineReleaseServiceAndModelsSendZeroCampusRequests() async {
        let access = CampusAccess.build
        XCTAssertFalse(access.timetable)
        XCTAssertFalse(access.classrooms)
        let service = NativeSchoolService()
        let model = TimetableModel(service: service, defaults: defaults())
        let classrooms = ClassroomModel(service: service, defaults: defaults())
        await model.restore()
        await model.reloadCache()
        await model.loadToday(on: "2025-09-01")
        await model.synchronize()
        await model.beginLogin()
        await classrooms.query()
        XCTAssertNil(model.login)
        XCTAssertNil(model.today.value)
        XCTAssertNil(classrooms.availability.value)
        for issue in [
            await service.cachedIndex().failure,
            await service.cachedWeek(selection).failure,
            await service.cachedWeek(on: "2025-09-01").failure,
            await service.beginLogin().failure,
            await service.syncWeek(selection).failure,
            await service.query(classrooms.filters).failure
        ] {
            XCTAssertEqual(issue, .campusAccessDisabled)
        }
        XCTAssertEqual(NativeSchoolService.campusRequestCount, 0)
    }

    func testCleanupFailureIsRetriedBeforeReadingOldCacheAfterRestart() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let shared = defaults()
        let model = TimetableModel(service: service, campusEnabled: true, defaults: shared)
        await model.restore()
        service.clearResult = .failure(.storage)
        await model.beginLogin()
        XCTAssertEqual(model.session, .cleanupRequired)
        XCTAssertNil(model.week.value)
        XCTAssertEqual(service.loginCount, 0)
        let reads = service.indexReadCount
        let restarted = TimetableModel(service: service, campusEnabled: true, defaults: shared)
        await restarted.restore()
        XCTAssertEqual(restarted.session, .cleanupRequired)
        XCTAssertEqual(service.indexReadCount, reads)
        service.clearResult = .success(())
        await restarted.signOut()
        XCTAssertEqual(restarted.session, .signedOut)
        XCTAssertNil(restarted.week.value)
    }

    func testVerificationFromCancelledAccountIsDiscardedAfterSwitch() async throws {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, campusEnabled: true, defaults: defaults())
        await model.restore()
        await model.beginLogin()
        let prior = try XCTUnwrap(model.login)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.complete = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(self.index)
        }
        let stale = Task { await model.completeLogin(id: prior.id, landing: "https://example.test/landing", cookies: []) }
        for await _ in entered.stream {}
        await model.cancelLogin()
        await model.beginLogin()
        let next = try XCTUnwrap(model.login)
        XCTAssertNotEqual(next.id, prior.id)
        release.continuation.finish()
        await stale.value
        XCTAssertEqual(model.login?.id, next.id)
        XCTAssertEqual(model.session, .awaiting)
        XCTAssertNil(model.week.value)
    }

    func testClassroomPresetsTriggerAutomaticQueryAndCustomPeriodsDoNot() {
        let service = FakeClassrooms()
        let model = ClassroomModel(service: service, campusEnabled: true, defaults: defaults(), now: instant("2025-09-01T01:00:00Z"))
        let initial = model.automaticQuery
        model.selectPreset(.afternoon)
        XCTAssertNotEqual(model.automaticQuery, initial)
        XCTAssertEqual(model.filters.periods, Set(1...9))

        let afterPreset = model.automaticQuery
        model.togglePeriod(1)
        model.selectDate(instant("2025-09-02T01:00:00Z"))
        XCTAssertFalse(model.usesPresets)
        XCTAssertEqual(model.automaticQuery, afterPreset)
        model.selectPreset(.evening)
        XCTAssertTrue(model.usesPresets)
        XCTAssertEqual(model.filters.periods, Set(10...13))
        XCTAssertNotEqual(model.automaticQuery, afterPreset)
    }

    func testClassroomFiltersAndLateResultDiscarded() async {
        let service = FakeClassrooms()
        let model = ClassroomModel(service: service, campusEnabled: true, defaults: defaults(), now: instant("2025-09-01T01:00:00Z"))
        let task = Task { await model.query() }
        await service.waitForRequest()
        XCTAssertEqual(service.requests.first?.campus, .tangdaowan)
        model.selectCampus(.guzhenkou)
        model.togglePeriod(1)
        service.finish(ClassroomAvailability(buildings: ["全部", "旧楼"], rooms: []))
        await task.value
        XCTAssertEqual(model.filters.campus, .guzhenkou)
        XCTAssertFalse(model.filters.periods.contains(1))
        XCTAssertEqual(model.buildings, ["全部"])
        if case .idle = model.availability {} else { XCTFail("Stale response must be discarded") }
        for period in 2...5 { model.togglePeriod(period) }
        await model.query()
        XCTAssertEqual(service.requests.count, 1, "Empty period filter must not query")
    }
}

@MainActor
private final class FakeTimetable: TimetableService {
    let info: SchoolIndex
    var today: Result<SchoolWeek, PocketIssue>
    var nextTodayRead: (() async -> Result<SchoolWeek, PocketIssue>)?
    var selected: Result<SchoolWeek, PocketIssue>
    var loginCount = 0
    var cancelCount = 0
    var syncedSelections: [WeekSelection] = []
    var syncCount: Int { syncedSelections.count }
    var signOutCount = 0
    var indexReadCount = 0
    var clearResult: Result<Void, PocketIssue> = .success(())
    var complete: (() async -> Result<SchoolIndex, PocketIssue>)?
    init(index: SchoolIndex, today: SchoolWeek, selected: SchoolWeek) {
        info = index; self.today = .success(today); self.selected = .success(selected)
    }
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> { indexReadCount += 1; return .success(info) }
    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { selected }
    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> {
        if let read = nextTodayRead {
            nextTodayRead = nil
            return await read()
        }
        return today
    }
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { syncedSelections.append(selection); return today }
    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        loginCount += 1
        return .success(SchoolLogin(url: URL(string: "https://example.test")!, allowsNavigation: { _ in true }, isLandingPage: { $0 == "https://example.test/landing" }, complete: { _, _ in await self.complete?() ?? .success(self.info) }, cancel: { self.cancelCount += 1 }))
    }
    func signOut() async -> Result<Void, PocketIssue> { signOutCount += 1; return clearResult }
    func time(for period: Int) -> BellTime? { nil }
}

@MainActor
private final class FakeClassrooms: ClassroomService {
    var requests: [ClassroomFilters] = []
    private var pending: CheckedContinuation<Result<ClassroomAvailability, PocketIssue>, Never>?
    private var started: CheckedContinuation<Void, Never>?
    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue> {
        requests.append(filters)
        return await withCheckedContinuation { continuation in
            pending = continuation
            started?.resume()
            started = nil
        }
    }
    func waitForRequest() async {
        if !requests.isEmpty { return }
        await withCheckedContinuation { started = $0 }
    }
    func finish(_ result: ClassroomAvailability) { pending?.resume(returning: .success(result)); pending = nil }
}


private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
