import Foundation

enum CampusChoice: String, CaseIterable, Identifiable {
    case tangdaowan
    case guzhenkou

    var id: Self { self }

    var name: String {
        switch self {
        case .tangdaowan: "唐岛湾"
        case .guzhenkou: "古镇口"
        }
    }
}

enum CampusClock {
    static let timeZone = TimeZone(identifier: "Asia/Shanghai")!
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)),
              self.day(date) == day else { return nil }
        return date
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func weekday(_ day: String) -> String {
        guard let date = date(day) else { return "" }
        return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][calendar.component(.weekday, from: date) - 1]
    }

    static func shortDate(_ day: String) -> String {
        String(day.dropFirst(5)).replacingOccurrences(of: "-", with: "/")
    }

    static func clockLabel(_ date: Date) -> String {
        let minute = minuteOfDay(date)
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

enum WeekLayout {
    static let periods = 1...12

    static func usesColumns(width: CGFloat, accessibilitySize: Bool) -> Bool {
        width >= 280 && !accessibilitySize
    }
}

struct TermID: Hashable {
    let year: String
    let term: String
}

struct SchoolTerm: Identifiable {
    let id: TermID
    let label: String
    let startDate: String
    let totalWeeks: Int

    func week(on day: String) -> Int? {
        guard let start = CampusClock.date(startDate), let date = CampusClock.date(day),
              let elapsed = CampusClock.calendar.dateComponents([.day], from: start, to: date).day,
              elapsed >= 0 else { return nil }
        let week = elapsed / 7 + 1
        return week <= totalWeeks ? week : nil
    }
}

struct WeekSelection: Equatable {
    let term: TermID
    let number: Int
}

struct SchoolIndex {
    let terms: [SchoolTerm]
    let currentTerm: TermID?
    let reportedWeek: Int?

    func term(_ id: TermID) -> SchoolTerm? {
        terms.first { $0.id == id }
    }

    func contains(_ selection: WeekSelection) -> Bool {
        guard let term = term(selection.term) else { return false }
        return (1...term.totalWeeks).contains(selection.number)
    }

    func activeWeek(on day: String) -> WeekSelection? {
        if let current = currentTerm.flatMap(term), let week = current.week(on: day) {
            return WeekSelection(term: current.id, number: week)
        }
        for term in terms.sorted(by: { $0.startDate > $1.startDate }) {
            if let week = term.week(on: day) {
                return WeekSelection(term: term.id, number: week)
            }
        }
        return nil
    }

    func suggestedWeek(on day: String) -> WeekSelection? {
        if let active = activeWeek(on: day) { return active }
        if let current = currentTerm.flatMap(term) {
            return WeekSelection(term: current.id, number: reportedWeek ?? 1)
        }
        return terms.max(by: { $0.startDate < $1.startDate }).map { WeekSelection(term: $0.id, number: 1) }
    }
}

struct CourseMeeting: Identifiable, Equatable {
    let id: String
    let name: String
    let day: String
    let firstPeriod: Int
    let lastPeriod: Int
    let location: String?
    let teacher: String?
    let weeks: String
    var importedTime: BellTime? = nil

    var hasSupportedPeriods: Bool {
        WeekLayout.periods.contains(firstPeriod) && WeekLayout.periods.contains(lastPeriod) && firstPeriod <= lastPeriod
    }

    var periods: String {
        firstPeriod == lastPeriod ? "第 \(firstPeriod) 节" : "第 \(firstPeriod)–\(lastPeriod) 节"
    }
}

struct SchoolWeek {
    let selection: WeekSelection
    let days: [String]
    let courses: [CourseMeeting]
    let fetchedAt: Date
    var isImported: Bool

    init(selection: WeekSelection, days: [String], courses: [CourseMeeting], fetchedAt: Date, isImported: Bool = false) {
        self.selection = selection
        self.days = days
        self.courses = courses.filter(\.hasSupportedPeriods)
        self.fetchedAt = fetchedAt
        self.isImported = isImported
    }

    func courses(on day: String) -> [CourseMeeting] {
        courses.filter { $0.day == day }
            .sorted { ($0.firstPeriod, $0.lastPeriod, $0.id) < ($1.firstPeriod, $1.lastPeriod, $1.id) }
    }

    func nextCourse(at now: Date, time: (CourseMeeting) -> BellTime?) -> CourseMeeting? {
        let minute = CampusClock.minuteOfDay(now)
        return courses(on: CampusClock.day(now)).first {
            guard let starts = time($0)?.startMinute else { return false }
            return starts >= minute
        }
    }
}

struct BellTime: Equatable {
    let startsAt: String
    let endsAt: String

    var startMinute: Int? { minute(startsAt) }
    var endMinute: Int? { minute(endsAt) }

    private func minute(_ time: String) -> Int? {
        let components = time.split(separator: ":")
        guard components.count == 2,
              let hour = Int(components[0]), (0..<24).contains(hour),
              let minute = Int(components[1]), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    var label: String { "\(startsAt)–\(endsAt)" }
}

struct ClassroomFilters: Equatable {
    static let allBuildings = "全部"

    var campus: CampusChoice
    var day: String
    var building = ClassroomFilters.allBuildings
    var periods: Set<Int> = [1, 2, 3, 4, 5]
}

struct AvailableClassroom: Identifiable {
    let id: String
    let name: String
    let building: String
    let capacity: Int?
}

struct ClassroomAvailability {
    let buildings: [String]
    let rooms: [AvailableClassroom]
}

enum LoadPhase<Value> {
    case idle
    case loading
    case ready(Value)
    case failed(PocketIssue)

    init(_ result: Result<Value, PocketIssue>) {
        switch result {
        case .success(let value): self = .ready(value)
        case .failure(let issue): self = .failed(issue)
        }
    }

    var value: Value? {
        if case .ready(let value) = self { return value }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

enum PocketIssue: Error {
    case invalidInput
    case authRequired
    case loginInProgress
    case superseded
    case cancelled
    case cacheMissing
    case network
    case timeout
    case upstream
    case invalidResponse
    case responseTooLarge
    case storage
    case campusAccessDisabled
    case blockedPage
    case webConnection
    case unexpected

    var title: String {
        switch self {
        case .campusAccessDisabled: "此版本未开放校园直连"
        case .invalidInput: "请检查查询条件"
        case .authRequired: "需要校园登录"
        case .loginInProgress: "正在处理校园登录"
        case .superseded: "请求已被替换"
        case .cancelled: "请求已取消"
        case .cacheMissing: "还没有缓存"
        case .network: "无法连接校园服务"
        case .timeout: "校园服务响应超时"
        case .upstream: "校园服务暂时不可用"
        case .invalidResponse, .responseTooLarge: "无法读取校园服务返回的数据"
        case .storage: "无法访问本机课表缓存"
        case .blockedPage: "已阻止这次页面跳转"
        case .webConnection: "无法加载校方登录页面"
        case .unexpected: "操作未完成"
        }
    }

    var detail: String {
        switch self {
        case .campusAccessDisabled: "请通过学校官方网页办理。"
        case .invalidInput: "核对日期、周次或节次后重试。"
        case .authRequired: "完成校方统一认证后，即可同步课表。"
        case .loginInProgress: "请先完成或关闭校园登录，再重试。"
        case .superseded: "确认当前周次和登录状态，再重新操作。"
        case .cancelled: "需要时可以重新操作。"
        case .cacheMissing: "同步所需教学周后，就能离线查看。"
        case .network, .webConnection: "检查网络是否能访问学校服务，然后重试。"
        case .timeout, .upstream: "请稍后重试。"
        case .invalidResponse, .responseTooLarge: "请稍后重试，或通过校方入口查看。"
        case .storage: "检查设备可用空间后重试。"
        case .blockedPage: "请重新加载校方统一认证页面。"
        case .unexpected: "请重试当前操作。"
        }
    }
}
