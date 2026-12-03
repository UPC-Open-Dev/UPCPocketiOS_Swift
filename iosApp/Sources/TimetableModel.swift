import Foundation
import Observation

enum SchoolSession: Equatable {
    case signedOut, opening, awaiting, verifying, signedIn, clearing, cleanupRequired

    var isChanging: Bool {
        switch self {
        case .opening, .awaiting, .verifying, .clearing: true
        case .signedOut, .signedIn, .cleanupRequired: false
        }
    }

    var description: String {
        switch self {
        case .signedOut: "未登录"
        case .opening, .awaiting: "等待校园登录"
        case .verifying: "正在验证课表会话"
        case .signedIn: "已登录"
        case .clearing: "正在清除课表缓存"
        case .cleanupRequired: "请重试清除课表缓存"
        }
    }
}

@MainActor
@Observable
final class TimetableModel {
    private(set) var index: LoadPhase<SchoolIndex> = .idle
    private(set) var selection: WeekSelection?
    private(set) var week: LoadPhase<SchoolWeek> = .idle
    private(set) var today: LoadPhase<SchoolWeek> = .idle
    private(set) var todayDay: String?
    private(set) var session: SchoolSession = .signedOut
    private(set) var login: SchoolLogin?
    private(set) var notice: PocketIssue?
    private(set) var isSyncing = false

    let campusEnabled: Bool

    @ObservationIgnored private let service: any TimetableService
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var weekReadID = UUID()
    @ObservationIgnored private var todayReadID = UUID()
    @ObservationIgnored private var requestedWeek: WeekSelection?

    private static let pendingCleanupKey = "timetable.pendingCleanup"

    init(service: any TimetableService, campusEnabled: Bool = CampusAccess.build.timetable, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.service = service
        self.campusEnabled = campusEnabled
        self.defaults = defaults
        self.now = now
    }

    var allowsWeekActions: Bool {
        campusEnabled && !session.isChanging && session != .cleanupRequired && !isSyncing && !index.isLoading
    }

    func restore() async {
        guard case .idle = index, !session.isChanging else { return }
        if defaults.bool(forKey: Self.pendingCleanupKey) || !campusEnabled {
            await signOut()
        } else {
            await reloadCache()
        }
    }

    func reloadCache() async {
        guard allowsWeekActions else { return }
        let currentSession = sessionID
        let previousSelection = selection
        weekReadID = UUID()
        todayReadID = UUID()
        notice = nil
        index = .loading
        week = .idle
        today = .idle
        todayDay = nil
        let result = await service.cachedIndex()
        guard currentSession == sessionID else { return }
        index = LoadPhase(result)
        switch result {
        case .success(let info):
            let day = CampusClock.day(now())
            await loadToday(on: day)
            guard currentSession == sessionID,
                  // Preserve a week the user selected while the home cache was loading.
                  selection == previousSelection else { return }
            if let chosen = previousSelection.flatMap({ info.contains($0) ? $0 : nil })
                ?? today.value?.selection ?? info.suggestedWeek(on: day) {
                await select(chosen, fetchIfMissing: false)
            }
        case .failure(let issue):
            selection = nil
            week = .failed(issue)
            today = .failed(issue)
        }
    }

    func select(_ choice: WeekSelection, fetchIfMissing: Bool = true) async {
        guard allowsWeekActions, index.value?.contains(choice) == true else { return }
        selection = choice
        notice = nil
        let readID = UUID()
        let currentSession = sessionID
        weekReadID = readID
        week = .loading
        let result = await service.cachedWeek(choice)
        guard readID == weekReadID, currentSession == sessionID else { return }
        week = LoadPhase(result)
        if case .failure(.cacheMissing) = result, fetchIfMissing, session == .signedIn {
            await synchronize()
        }
    }

    func loadToday(on day: String, force: Bool = false) async {
        guard campusEnabled, index.value != nil, !session.isChanging, force || todayDay != day else { return }
        let readID = UUID()
        let currentSession = sessionID
        todayReadID = readID
        todayDay = day
        today = .loading
        let result = await service.cachedWeek(on: day)
        guard readID == todayReadID, currentSession == sessionID else { return }
        today = LoadPhase(result)
    }

    func synchronize() async {
        guard allowsWeekActions else { return }
        guard session == .signedIn else {
            await beginLogin(preferredWeek: selection)
            return
        }
        guard let selection, index.value?.contains(selection) == true else { return }
        let currentSession = sessionID
        weekReadID = UUID()
        isSyncing = true
        notice = nil
        if week.value == nil { week = .loading }

        let result = await service.syncWeek(selection)
        guard currentSession == sessionID else { return }
        isSyncing = false
        switch result {
        case .success(let savedWeek):
            week = .ready(savedWeek)
            let day = CampusClock.day(now())
            if savedWeek.days.contains(day) {
                todayReadID = UUID()
                todayDay = day
                today = .ready(savedWeek)
            } else {
                await loadToday(on: day, force: true)
            }
        case .failure(let issue):
            if issue == .authRequired || issue == .superseded {
                await signOut()
                if session == .signedOut { notice = issue }
                return
            }
            if week.value == nil {
                week = .failed(issue)
            } else {
                notice = issue
            }
        }
    }

    func beginLogin(preferredWeek: WeekSelection? = nil) async {
        guard allowsWeekActions, session == .signedOut else { return }
        let attemptSession = UUID()
        sessionID = attemptSession
        session = .opening
        requestedWeek = preferredWeek
        hideCampusData()
        guard await clearCache(for: attemptSession) else { return }
        switch await service.beginLogin() {
        case .success(let attempt):
            guard attemptSession == sessionID else {
                await attempt.cancel()
                return
            }
            login = attempt
            session = .awaiting
        case .failure(let issue):
            guard attemptSession == sessionID else { return }
            session = .signedOut
            index = .failed(.cacheMissing)
            week = .failed(.cacheMissing)
            today = .failed(.cacheMissing)
            notice = issue
        }
    }

    func completeLogin(id: UUID, landing: String, cookies: [HTTPCookie]) async {
        guard campusEnabled, session == .awaiting, let attempt = login, attempt.id == id,
              attempt.isLandingPage(landing) else { return }
        let currentSession = sessionID
        session = .verifying
        notice = nil
        let result = await attempt.complete(landing, cookies)
        guard currentSession == sessionID else { return }
        switch result {
        case .success(let info):
            let day = CampusClock.day(now())
            let requested = requestedWeek.flatMap { info.contains($0) ? $0 : nil }
            index = .ready(info)
            selection = requested ?? info.suggestedWeek(on: day)
            week = .failed(.cacheMissing)
            today = .failed(.cacheMissing)
            todayDay = nil
            session = .signedIn
            login = nil
            if selection != nil {
                await synchronize()
            } else {
                notice = .invalidResponse
            }
        case .failure(let issue) where issue == .authRequired || issue == .network || issue == .timeout || issue == .upstream:
            session = .awaiting
            notice = issue
        case .failure(let issue):
            await signOut()
            if session == .signedOut { notice = issue }
        }
    }

    func cancelLogin() async {
        guard session == .awaiting || session == .verifying else { return }
        await signOut()
    }

    func signOut() async {
        guard session != .clearing else { return }
        let attempt = login
        let cleanupSession = UUID()
        sessionID = cleanupSession
        session = .clearing
        hideCampusData()
        let cleared = await clearCache(for: cleanupSession)
        await attempt?.cancel()
        guard cleared, cleanupSession == sessionID else { return }
        session = .signedOut
        index = .failed(.cacheMissing)
        week = .failed(.cacheMissing)
        today = .failed(.cacheMissing)
    }

    private func hideCampusData() {
        index = .idle
        selection = nil
        week = .idle
        today = .idle
        todayDay = nil
        login = nil
        notice = nil
        isSyncing = false
    }

    private func clearCache(for cleanupSession: UUID) async -> Bool {
        defaults.set(true, forKey: Self.pendingCleanupKey)
        let result = await service.signOut()
        guard cleanupSession == sessionID else { return false }
        switch result {
        case .success:
            defaults.removeObject(forKey: Self.pendingCleanupKey)
            return true
        case .failure(let issue):
            session = .cleanupRequired
            index = .failed(issue)
            week = .failed(issue)
            today = .failed(issue)
            return false
        }
    }

    func time(for period: Int) -> BellTime? {
        service.time(for: period)
    }

    func time(for course: CourseMeeting) -> BellTime? {
        if let importedTime = course.importedTime { return importedTime }
        guard let start = time(for: course.firstPeriod), let end = time(for: course.lastPeriod) else { return nil }
        return BellTime(startsAt: start.startsAt, endsAt: end.endsAt)
    }
}
