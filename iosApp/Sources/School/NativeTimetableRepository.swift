import Foundation

actor NativeTimetableRepository {
    private enum Identity {
        case signedOut
        case signingIn(UUID)
        case session(UUID, SchoolCookies)
    }

    private let transport: SchoolHTTP
    private let archive: TimetableArchive
    private let clock: @Sendable () -> Date
    private var identity = Identity.signedOut
    private var epoch = UUID()
    private var cacheBlocked = false
    private var request: Task<SchoolResponse, Error>?

    // Serialize reads that rotate cookies. Cached views and sign-out can enter while a request is awaiting the network.
    private var requestLocked = false
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    init(transport: SchoolHTTP, archive: TimetableArchive = TimetableArchive(), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.archive = archive
        self.clock = clock
    }

    func beginLogin() throws -> UUID {
        try signOut()
        let id = UUID()
        identity = .signingIn(id)
        return id
    }

    func cancelLogin(_ id: UUID) throws {
        guard case .signingIn(id) = identity else { return }
        try signOut()
    }

    func completeLogin(_ id: UUID, landing: String, cookies: [HTTPCookie]) async throws -> SchoolIndex {
        try await acquire()
        defer { release() }
        try checkAttempt(id)
        guard SchoolLoginPolicy.isLanding(landing) else { throw PocketIssue.invalidInput }
        let current = epoch
        let candidate = SchoolCookies(web: cookies, now: clock())
        let (index, updated) = try await fetchIndex(candidate, epoch: current)
        try checkAttempt(id)
        try Task.checkCancellation()
        guard !cacheBlocked else { throw PocketIssue.storage }
        try archive.replace(TimetableSnapshot(index: index, weeks: []))
        identity = .session(id, updated)
        return index.schoolIndex
    }

    func signOut() throws {
        epoch = UUID()
        identity = .signedOut
        request?.cancel()
        cacheBlocked = true
        try archive.clear()
        cacheBlocked = false
    }

    func cachedIndex() throws -> SchoolIndex { try cache().index.schoolIndex }

    func cachedWeek(_ selection: WeekSelection) throws -> SchoolWeek {
        try validate(selection)
        guard let value = try cache().weeks.first(where: { $0.term.id == selection.term && $0.week == selection.number }) else {
            throw PocketIssue.cacheMissing
        }
        return value.schoolWeek
    }

    func cachedWeek(on day: String) throws -> SchoolWeek {
        guard let date = SchoolDocument.date(day) else { throw PocketIssue.invalidInput }
        let normalized = CampusClock.day(date)
        guard let value = try cache().weeks.filter({ $0.dates.contains(normalized) })
            .max(by: { $0.fetchedAtEpochMillis < $1.fetchedAtEpochMillis }) else { throw PocketIssue.cacheMissing }
        return value.schoolWeek
    }

    func refreshIndex() async throws -> SchoolIndex {
        let current = epoch
        _ = try activeSession(epoch: current)
        try await acquire()
        defer { release() }
        let (id, cookies) = try activeSession(epoch: current)
        do {
            let (index, updated) = try await fetchIndex(cookies, epoch: current)
            _ = try activeSession(epoch: current)
            try Task.checkCancellation()
            let compatible = Set(index.terms)
            let weeks = try archive.read()?.weeks.filter { compatible.contains($0.term) } ?? []
            try archive.replace(TimetableSnapshot(index: index, weeks: weeks))
            identity = .session(id, updated)
            return index.schoolIndex
        } catch {
            throw sessionError(error, epoch: current)
        }
    }

    func syncWeek(_ selection: WeekSelection) async throws -> SchoolWeek {
        try validate(selection)
        let current = epoch
        _ = try activeSession(epoch: current)
        try await acquire()
        defer { release() }
        let (id, cookies) = try activeSession(epoch: current)
        var before = try cache()
        guard let term = before.index.terms.first(where: { $0.id == selection.term }),
              (1...term.totalWeeks).contains(selection.number) else { throw PocketIssue.invalidInput }
        do {
            let form = [("year", term.year), ("term", term.term), ("week", String(selection.number)), ("type", "2")]
            let response = try await fetch(.week, form: form, cookies: cookies, epoch: current)
            _ = try activeSession(epoch: current)
            try Task.checkCancellation()
            let now = clock()
            let value = try SchoolTimetable.week(from: response.body, term: term, number: selection.number, now: now)
            before.weeks.removeAll { $0.term == term && $0.week == selection.number }
            before.weeks.append(value)
            try archive.replace(before)
            var updated = cookies
            updated.apply(response.setCookie, from: .week, now: now)
            identity = .session(id, updated)
            return value.schoolWeek
        } catch {
            throw sessionError(error, epoch: current)
        }
    }

    private func cache() throws -> TimetableSnapshot {
        if case .signingIn = identity { throw PocketIssue.loginInProgress }
        guard !cacheBlocked else { throw PocketIssue.storage }
        guard let value = try archive.read() else { throw PocketIssue.cacheMissing }
        return value
    }

    private func validate(_ selection: WeekSelection) throws {
        let year = selection.term.year
        let term = selection.term.term
        guard !year.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, year.utf16.count <= 40,
              !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, term.utf16.count <= 20,
              SchoolTimetable.teachingWeeks.contains(selection.number) else { throw PocketIssue.invalidInput }
    }

    private func checkAttempt(_ id: UUID) throws {
        guard case .signingIn(id) = identity else { throw PocketIssue.superseded }
    }

    private func activeSession(epoch current: UUID) throws -> (UUID, SchoolCookies) {
        guard epoch == current else { throw PocketIssue.superseded }
        switch identity {
        case .session(let id, let cookies): return (id, cookies)
        case .signingIn: throw PocketIssue.loginInProgress
        case .signedOut: throw PocketIssue.authRequired
        }
    }

    private func sessionError(_ error: Error, epoch current: UUID) -> Error {
        guard epoch == current else { return PocketIssue.superseded }
        if error as? PocketIssue == .authRequired { identity = .signedOut }
        return error
    }

    private func fetchIndex(_ cookies: SchoolCookies, epoch: UUID) async throws -> (CampusTermIndex, SchoolCookies) {
        let response = try await fetch(.index, cookies: cookies, epoch: epoch)
        let now = clock()
        let index = try SchoolTimetable.index(from: response.body, now: now)
        var updated = cookies
        updated.apply(response.setCookie, from: .index, now: now)
        return (index, updated)
    }

    private func fetch(
        _ endpoint: SchoolEndpoint, form: [(String, String)]? = nil, cookies: SchoolCookies, epoch current: UUID
    ) async throws -> SchoolResponse {
        try Task.checkCancellation()
        let header = try cookies.header(for: endpoint, now: clock())
        let call = Task { [transport] in try await transport.request(endpoint, form: form, cookie: header) }
        request = call
        defer { request = nil }
        let result = await withTaskCancellationHandler {
            await call.result
        } onCancel: {
            call.cancel()
        }
        guard current == epoch else { throw PocketIssue.superseded }
        try Task.checkCancellation()
        return try result.get()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if !requestLocked {
            requestLocked = true
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
        if Task.isCancelled {
            release()
            throw CancellationError()
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func release() {
        if waiters.isEmpty { requestLocked = false }
        else { waiters.removeFirst().continuation.resume() }
    }
}
