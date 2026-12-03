import Foundation
import Observation
import SwiftData

struct PlannerItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var isCompleted = false
    var scheduledAt: Date?
}

struct FocusRecord: Identifiable, Codable, Equatable {
    var id = UUID()
    var finishedAt: Date
    var minutes: Int
}

enum FocusPhase: String, Codable, CaseIterable {
    case work, rest
    var label: String { self == .work ? "专注" : "休息" }
}

struct FocusTimer: Codable, Equatable {
    var phase: FocusPhase
    var minutes: Int
    var deadline: Date?
    var pausedSeconds: TimeInterval?
}

private struct PlannerSnapshot: Codable {
    var items: [PlannerItem] = []
    var records: [FocusRecord] = []
    var timer: FocusTimer?
}

@MainActor @Observable final class LocalPlanner {
    private let defaults: UserDefaults
    private let key: String
    private(set) var allItems: [PlannerItem]
    private(set) var records: [FocusRecord]
    private(set) var timer: FocusTimer?
    private(set) var completedPhase: FocusPhase?
    private(set) var storageIssue: String?

    init(defaults: UserDefaults = .standard, key: String = "localPlanner.v1", now: Date = .now) {
        self.defaults = defaults
        self.key = key
        var snapshot = PlannerSnapshot()
        if let data = defaults.data(forKey: key) {
            if let decoded = try? JSONDecoder().decode(PlannerSnapshot.self, from: data) {
                snapshot = decoded
            } else {
                storageIssue = "本机数据无法读取，暂时不能修改。"
            }
        }
        allItems = snapshot.items
        records = snapshot.records
        timer = snapshot.timer
        reconcile(now: now)
    }

    private(set) var legacyFocusRecords: [FocusRecord] = []

    func finishItemMigration() {
        guard !allItems.isEmpty, storageIssue == nil else { return }
        allItems = []
        persist()
    }

    func loadLocalFocusHistory(in context: ModelContext) {
        guard let rows = try? context.fetch(FetchDescriptor<FocusSession>()) else { return }
        legacyFocusRecords = rows.compactMap { row in
            let finished = row.completedAt ?? (row.endsAt <= .now ? row.endsAt : nil)
            guard let finished else { return nil }
            return FocusRecord(finishedAt: finished, minutes: Int(row.endsAt.timeIntervalSince(row.startedAt) / 60))
        }
    }

    var focusHistory: [FocusRecord] { (records + legacyFocusRecords).sorted { $0.finishedAt > $1.finishedAt } }

    func focusedMinutes(on day: String) -> Int {
        focusHistory.filter { CampusClock.day($0.finishedAt) == day }.reduce(0) { $0 + $1.minutes }
    }

    func start(phase: FocusPhase, minutes: Int, now: Date = .now) {
        guard storageIssue == nil, timer == nil, (1...180).contains(minutes) else { return }
        completedPhase = nil
        timer = FocusTimer(phase: phase, minutes: minutes, deadline: now.addingTimeInterval(Double(minutes * 60)), pausedSeconds: nil)
        persist()
    }
    func remaining(now: Date = .now) -> Int {
        guard let timer else { return 0 }
        return max(0, Int(ceil(timer.pausedSeconds ?? timer.deadline?.timeIntervalSince(now) ?? 0)))
    }
    func pause(now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, var current = timer, let deadline = current.deadline else { return }
        current.pausedSeconds = max(0, deadline.timeIntervalSince(now))
        current.deadline = nil
        timer = current
        persist()
    }
    func resume(now: Date = .now) {
        guard storageIssue == nil, var current = timer, let seconds = current.pausedSeconds else { return }
        current.deadline = now.addingTimeInterval(seconds)
        current.pausedSeconds = nil
        timer = current
        persist()
    }
    func cancel(now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, timer != nil else { return }
        timer = nil
        persist()
    }
    func reconcile(now: Date = .now) {
        guard storageIssue == nil, let current = timer, let deadline = current.deadline, deadline <= now else { return }
        if current.phase == .work {
            records.append(FocusRecord(finishedAt: deadline, minutes: current.minutes))
        }
        completedPhase = current.phase
        timer = nil
        persist()
    }
    private func persist() {
        guard storageIssue == nil else { return }
        do {
            let data = try JSONEncoder().encode(PlannerSnapshot(items: allItems, records: records, timer: timer))
            defaults.set(data, forKey: key)
        } catch {
            storageIssue = "本机数据无法保存，请重新打开应用后重试。"
        }
    }
}
