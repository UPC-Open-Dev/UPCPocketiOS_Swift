import Foundation
import SwiftData
import UserNotifications

struct TaskReminder: Equatable, Sendable {
    let id: UUID
    let time: Date

    var fireDate: Date {
        Date(timeIntervalSince1970: floor(time.timeIntervalSince1970))
    }

    @MainActor
    static func from(_ task: PersonalTask, now: Date) -> Self? {
        guard !task.completed, let id = task.reminderID, let time = task.reminderAt else { return nil }
        let reminder = Self(id: id, time: time)
        return reminder.fireDate > now ? reminder : nil
    }
}

@MainActor
enum TaskReminders {
    private static let center = UNUserNotificationCenter.current()
    private static let presenter = TaskReminderPresenter()
    private static var lastUpdate: Task<Bool, Never>?
    private static var prefix: String {
        #if OFFLINE_UI_TESTING && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["UPCPOCKET_UI_TEST_STORE"],
           let id = UUID(uuidString: value) {
            return "upcpocket.task.test.\(id.uuidString)."
        }
        #endif
        return "upcpocket.task.active."
    }

    #if OFFLINE_UI_TESTING && targetEnvironment(simulator)
    static func pendingTestCount() async -> Int {
        await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }.count
    }
    #endif

    static func installPresenter() {
        center.delegate = presenter
    }

    /// Serializes updates so a delayed edit cannot recreate a reminder after deletion.
    @discardableResult
    static func refresh(in context: ModelContext, requestPermission: Bool = false) -> Task<Bool, Never>? {
        guard let rows = try? context.fetch(FetchDescriptor<PersonalTask>()) else { return nil }
        let now = Date.now
        let reminders = rows.compactMap { TaskReminder.from($0, now: now) }.sorted { $0.fireDate < $1.fireDate }
        let deliveredToKeep = Set(rows.compactMap { task -> String? in
            guard !task.completed, let id = task.reminderID, let date = task.reminderAt, date <= now else { return nil }
            return prefix + id.uuidString
        })
        let previous = lastUpdate
        let update = Task {
            _ = await previous?.value
            return await synchronize(reminders, deliveredToKeep: deliveredToKeep, requestPermission: requestPermission)
        }
        lastUpdate = update
        return update
    }

    private static func synchronize(
        _ reminders: [TaskReminder], deliveredToKeep: Set<String>, requestPermission: Bool
    ) async -> Bool {
        let settings = await center.notificationSettings()
        let authorized: Bool
        switch settings.authorizationStatus {
        case .notDetermined:
            authorized = requestPermission && !reminders.isEmpty
                ? (try? await center.requestAuthorization(options: [.alert, .sound])) == true
                : false
        case .authorized, .provisional, .ephemeral:
            authorized = true
        default:
            authorized = false
        }

        let existing = await center.pendingNotificationRequests()
        let capacity = max(0, 64 - existing.filter { !$0.identifier.hasPrefix(prefix) }.count)
        let scheduled = authorized ? Array(reminders.prefix(capacity)) : []
        let dates = Dictionary(uniqueKeysWithValues: scheduled.map { (prefix + $0.id.uuidString, $0.fireDate) })
        var matching = Set<String>()
        var obsolete: [String] = []
        for request in existing where request.identifier.hasPrefix(prefix) {
            if let time = dates[request.identifier], request.trigger?.calendarFireDate == time {
                matching.insert(request.identifier)
            } else {
                obsolete.append(request.identifier)
            }
        }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.compactMap {
            let id = $0.request.identifier
            return id.hasPrefix(prefix) && !deliveredToKeep.contains(id) ? id : nil
        })

        var allScheduled = authorized && scheduled.count == reminders.count
        for (id, time) in dates where !matching.contains(id) && time > .now {
            let content = UNMutableNotificationContent()
            content.title = "待办提醒"
            content.body = "打开 UPCPocket 查看待办。"
            content.sound = .default
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: time)
            components.timeZone = calendar.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            } catch {
                allScheduled = false
            }
        }
        return allScheduled
    }
}

private final class TaskReminderPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

private extension UNNotificationTrigger {
    var calendarFireDate: Date? { (self as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
}
