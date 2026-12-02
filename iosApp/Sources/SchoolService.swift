import Foundation

struct SchoolLogin: Identifiable {
    let id = UUID()
    let url: URL
    let allowsNavigation: @MainActor (String) -> Bool
    let isLandingPage: @MainActor (String) -> Bool
    let complete: @MainActor (String, [HTTPCookie]) async -> Result<SchoolIndex, PocketIssue>
    let cancel: @MainActor () async -> Void
}

@MainActor
protocol TimetableService {
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue>
    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue>
    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue>
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue>
    func beginLogin() async -> Result<SchoolLogin, PocketIssue>
    func signOut() async -> Result<Void, PocketIssue>
    func time(for period: Int) -> BellTime?
}

@MainActor
protocol ClassroomService {
    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue>
}

@MainActor
struct NativeSchoolService: TimetableService, ClassroomService {
    let access: CampusAccess

    private static let transport = SchoolHTTP(timetableEnabled: CampusAccess.build.timetable,
                                              classroomsEnabled: CampusAccess.build.classrooms)
    private static let sharedTimetable = NativeTimetableRepository(transport: transport)
    private let transport: SchoolHTTP
    private let timetable: NativeTimetableRepository

    static var campusRequestCount: Int { transport.requestCount }

    init() {
        access = .build
        transport = Self.transport
        timetable = Self.sharedTimetable
    }

    init(access: CampusAccess, transport: SchoolHTTP, timetable: NativeTimetableRepository) {
        self.access = access
        self.transport = transport
        self.timetable = timetable
    }

    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await resolve { try await timetable.cachedIndex() }
    }

    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await resolve { try await timetable.cachedWeek(selection) }
    }

    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await resolve { try await timetable.cachedWeek(on: day) }
    }

    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await resolve { try await timetable.syncWeek(selection) }
    }

    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await resolve {
            let attempt = try await timetable.beginLogin()
            return SchoolLogin(
                url: SchoolLoginPolicy.url,
                allowsNavigation: SchoolLoginPolicy.allowsNavigation,
                isLandingPage: SchoolLoginPolicy.isLanding,
                complete: { landing, cookies in
                    await resolve { try await timetable.completeLogin(attempt, landing: landing, cookies: cookies) }
                },
                cancel: { try? await timetable.cancelLogin(attempt) }
            )
        }
    }

    func signOut() async -> Result<Void, PocketIssue> {
        await resolve { try await timetable.signOut() }
    }

    func time(for period: Int) -> BellTime? { SchoolTimetable.time(for: period) }

    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue> {
        guard access.classrooms else { return .failure(.campusAccessDisabled) }
        return await resolve { try await SchoolClassrooms.query(filters, using: transport) }
    }

    private func resolve<Value>(_ request: () async throws -> Value) async -> Result<Value, PocketIssue> {
        do { return .success(try await request()) }
        catch let issue as PocketIssue { return .failure(issue) }
        catch is CancellationError { return .failure(.superseded) }
        catch { return .failure(.unexpected) }
    }
}
