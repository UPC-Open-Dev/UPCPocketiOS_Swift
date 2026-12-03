import Foundation

/// Access is serialized by the timetable actor, including the final disk write after a network call.
struct TimetableArchive {
    private static let limit = 16 * 1024 * 1024
    private let folder: URL
    private let legacy: URL?
    private var snapshot: URL { folder.appending(path: "timetable.json") }
    private var marker: URL { folder.appending(path: "cleanup-required") }

    init(directory: URL? = nil) {
        let caches = URL.cachesDirectory
        folder = directory ?? caches.appending(path: "UPCPocketCampusTimetable", directoryHint: .isDirectory)
        legacy = directory == nil ? caches.appending(path: "UPCPocketKit", directoryHint: .isDirectory) : nil
    }

    func read() throws -> TimetableSnapshot? {
        try disk {
            try clearLegacy()
            try ensureReadable()
            guard let file = try openIfPresent(snapshot) else { return nil }
            defer { try? file.close() }
            guard let bytes = try file.read(upToCount: Self.limit + 1), bytes.count <= Self.limit else {
                throw PocketIssue.storage
            }
            let value = try JSONDecoder().decode(TimetableSnapshot.self, from: bytes)
            guard value.version == 1, Self.valid(value) else { throw PocketIssue.storage }
            return value
        }
    }

    func replace(_ value: TimetableSnapshot) throws {
        try disk {
            try clearLegacy()
            try ensureReadable()
            let data = try JSONEncoder().encode(value)
            guard data.count <= Self.limit else { throw PocketIssue.storage }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: snapshot, options: [.atomic, .completeFileProtection])
        }
    }

    func clear() throws {
        try disk {
            do { _ = try FileManager.default.attributesOfItem(atPath: folder.path) }
            catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                try clearLegacy()
                return
            }
            // Set the barrier before touching old data, even if the legacy path fails.
            try Data().write(to: marker, options: [.atomic, .completeFileProtection])
            try clearLegacy()
            try removeIfPresent(folder.appending(path: "timetable.pending"))
            try removeIfPresent(snapshot)
            try removeIfPresent(marker)
        }
    }

    private func ensureReadable() throws {
        if let handle = try openIfPresent(marker) {
            try handle.close()
            throw PocketIssue.storage
        }
    }

    private func clearLegacy() throws {
        if let legacy { try removeIfPresent(legacy) }
    }

    private func openIfPresent(_ url: URL) throws -> FileHandle? {
        do { return try FileHandle(forReadingFrom: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func removeIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }

    private func disk<T>(_ action: () throws -> T) throws -> T {
        do { return try action() }
        catch { throw PocketIssue.storage }
    }

    private static func valid(_ value: TimetableSnapshot) -> Bool {
        let terms = Set(value.index.terms)
        guard !terms.isEmpty, Set(value.index.terms.map(\.id)).count == value.index.terms.count,
              terms.allSatisfy({ SchoolTimetable.teachingWeeks.contains($0.totalWeeks) && CampusClock.date($0.startDate) != nil }),
              value.index.currentTerm.map(terms.contains) ?? true else { return false }
        if let week = value.index.currentWeek {
            guard let current = value.index.currentTerm, (1...current.totalWeeks).contains(week) else { return false }
        }
        // Decode legacy snapshots with their original bounds. SchoolWeek filters obsolete periods for display.
        return value.weeks.allSatisfy { week in
            guard terms.contains(week.term), (1...week.term.totalWeeks).contains(week.week),
                  week.dates.count == 7, let start = CampusClock.date(week.term.startDate) else { return false }
            for (offset, day) in week.dates.enumerated() {
                let expected = CampusClock.calendar.date(byAdding: .day, value: (week.week - 1) * 7 + offset, to: start)
                guard CampusClock.date(day) == expected else { return false }
            }
            return week.meetings.allSatisfy {
                week.dates.contains($0.date) && (1...14).contains($0.startPeriod)
                    && ($0.startPeriod...14).contains($0.endPeriod)
            }
        }
    }
}
