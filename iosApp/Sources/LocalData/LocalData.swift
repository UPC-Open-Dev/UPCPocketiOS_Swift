import Foundation
import SwiftData

@Model
final class StoredSemester {
    static let currentFormatVersion = 1
    static let manualImportSource = "manualV3"
    static let schoolSyncSource = "schoolSync"

    static func storageKey(for semester: Semester, source: String) -> String {
        source == schoolSyncSource ? "school:\(semester.id)" : semester.id
    }

    @Attribute(.unique) var key: String
    var title: String
    var payload: Data
    var formatVersion: Int
    var source: String
    var importedAt: Date

    init(semester: Semester, payload: Data, source: String, importedAt: Date) {
        key = Self.storageKey(for: semester, source: source)
        title = semester.title
        self.payload = payload
        formatVersion = Self.currentFormatVersion
        self.source = source
        self.importedAt = importedAt
    }
}

@Model
final class PersonalEvent {
    var title: String
    var startsAt: Date

    var campusDay: String { CampusClock.day(startsAt) }

    init(title: String, startsAt: Date) {
        self.title = title
        self.startsAt = startsAt
    }
}

@Model
final class PersonalTask {
    var title: String
    var dueAt: Date?
    var completed: Bool
    var createdAt: Date
    var reminderAt: Date?
    var reminderID: UUID?
    var important: Bool?
    var manualRank: Int?
    var legacyPlannerID: UUID?

    init(title: String, dueAt: Date?, createdAt: Date = .now) {
        self.title = title
        self.dueAt = dueAt
        completed = false
        self.createdAt = createdAt
    }
}

@Model
final class FocusSession {
    var startedAt: Date
    var endsAt: Date
    var completedAt: Date?

    init(startedAt: Date, duration: TimeInterval) {
        self.startedAt = startedAt
        endsAt = startedAt.addingTimeInterval(duration)
        completedAt = nil
    }
}

enum LocalDataError: LocalizedError {
    case invalidTitle, damagedTimetable, invalidFocusDuration

    var errorDescription: String? {
        switch self {
        case .invalidTitle: "请输入 1–120 字的标题。"
        case .damagedTimetable: "本机课表无法读取，请重新导入原始文件。"
        case .invalidFocusDuration: "专注时长必须在 1–120 分钟之间。"
        }
    }
}

@MainActor
enum LocalData {
    static func makeContainer(url: URL? = nil, inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([StoredSemester.self, PersonalEvent.self, PersonalTask.self, FocusSession.self])
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        }
        let container = try ModelContainer(for: schema, configurations: configuration)
        container.mainContext.autosaveEnabled = false
        return container
    }

    static func migratePlannerItems(_ items: [PlannerItem], in context: ModelContext) throws {
        guard !items.isEmpty else { return }
        let imported = Set(try context.fetch(FetchDescriptor<PersonalTask>()).compactMap(\.legacyPlannerID))
        try commit(context) {
            for item in items where !imported.contains(item.id) {
                let task = PersonalTask(title: item.title, dueAt: item.scheduledAt)
                task.completed = item.isCompleted
                task.legacyPlannerID = item.id
                context.insert(task)
            }
        }
    }

    static func commit(_ context: ModelContext, _ changes: () -> Void) throws {
        changes()
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    static func save(_ semester: Semester, in context: ModelContext, now: Date = .now) throws {
        let payload = try JSONEncoder().encode(semester)
        let source = StoredSemester.manualImportSource
        let key = StoredSemester.storageKey(for: semester, source: source)
        let query = FetchDescriptor<StoredSemester>(predicate: #Predicate { $0.key == key })
        let existing = try context.fetch(query).first
        try commit(context) {
            if let existing {
                existing.title = semester.title
                existing.payload = payload
                existing.formatVersion = StoredSemester.currentFormatVersion
                existing.source = source
                existing.importedAt = now
            } else {
                context.insert(StoredSemester(semester: semester, payload: payload, source: source, importedAt: now))
            }
        }
    }

    static func clearSchoolTimetables(in context: ModelContext) throws {
        let records = try schoolRecords(in: context)
        guard !records.isEmpty else { return }
        try commit(context) { for record in records { context.delete(record) } }
    }

    private static func schoolRecords(in context: ModelContext) throws -> [StoredSemester] {
        let source = StoredSemester.schoolSyncSource
        return try context.fetch(FetchDescriptor<StoredSemester>(predicate: #Predicate { $0.source == source }))
    }

    static func read(_ stored: StoredSemester) throws -> Semester {
        guard stored.formatVersion == StoredSemester.currentFormatVersion,
              let semester = try? JSONDecoder().decode(Semester.self, from: stored.payload),
              StoredSemester.storageKey(for: semester, source: stored.source) == stored.key, !semester.weeks.isEmpty
        else { throw LocalDataError.damagedTimetable }
        return semester
    }

    static func title(_ input: String) throws -> String {
        let title = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...120).contains(title.count) else { throw LocalDataError.invalidTitle }
        return title
    }

    static func reconcileFocus(in context: ModelContext, now: Date = .now) throws -> FocusSession? {
        let query = FetchDescriptor<FocusSession>(predicate: #Predicate { $0.completedAt == nil })
        let sessions = try context.fetch(query)
        let expired = sessions.filter { $0.endsAt <= now }
        if !expired.isEmpty {
            try commit(context) { for session in expired { session.completedAt = session.endsAt } }
        }
        return sessions.first { $0.completedAt == nil }
    }

    static func startFocus(minutes: Int, in context: ModelContext, now: Date = .now) throws {
        guard (1...120).contains(minutes) else { throw LocalDataError.invalidFocusDuration }
        guard try reconcileFocus(in: context, now: now) == nil else { return }
        try commit(context) {
            context.insert(FocusSession(startedAt: now, duration: TimeInterval(minutes * 60)))
        }
    }

    static func cancelFocus(in context: ModelContext, now: Date = .now) throws {
        guard let session = try reconcileFocus(in: context, now: now) else { return }
        try commit(context) { context.delete(session) }
    }
}


enum LocalAppStorage {
    static func testURL() throws -> URL? {
        #if OFFLINE_UI_TESTING && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["UPCPOCKET_UI_TEST_STORE"],
           let id = UUID(uuidString: value) {
            let directory = URL.applicationSupportDirectory.appending(path: "UITests", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.appending(path: id.uuidString + ".store")
        }
        #endif
        return nil
    }
}
