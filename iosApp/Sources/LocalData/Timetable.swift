import Foundation

enum CampusCalendar {
    static let calendar = CampusClock.calendar

    static func dayID(_ date: Date) -> String { CampusClock.day(date) }

    static func date(_ text: String) -> Date? {
        guard text.wholeMatch(of: /[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}/) != nil else { return nil }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[0] > 0 else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day], from: date) == components
        else { return nil }
        return date
    }
}

struct Semester: Codable, Equatable, Sendable, Identifiable {
    let year: String
    let term: String
    let weeks: [TeachingWeek]

    var id: String { "\(year.utf8.count):\(year)\(term)" }
    var title: String { "\(year) 学年第 \(term) 学期" }
    var courseCount: Int { weeks.reduce(0) { $0 + $1.days.reduce(0) { $0 + $1.courses.count } } }

    func week(containing date: Date) -> TeachingWeek? {
        let day = CampusCalendar.dayID(date)
        return weeks.first { $0.days.contains { $0.id == day } }
    }
}

struct TeachingWeek: Codable, Equatable, Sendable, Identifiable {
    let id: Int
    let days: [TeachingDay]
}

struct TeachingDay: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let courses: [TimetableCourse]
}

struct TimetableCourse: Codable, Equatable, Sendable {
    let name: String
    let teacher: String
    let location: String
    let startPeriod: Int
    let endPeriod: Int
    let time: String

    var periodLabel: String {
        startPeriod == endPeriod ? "第 \(startPeriod) 节" : "第 \(startPeriod)–\(endPeriod) 节"
    }
}
