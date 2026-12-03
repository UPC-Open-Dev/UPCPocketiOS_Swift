import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class ManualTimetable {
    private let context: ModelContext
    private(set) var index: SchoolIndex?
    private(set) var selection: WeekSelection?
    private(set) var week: SchoolWeek?
    private(set) var today: SchoolWeek?
    private(set) var todayDay: String?
    private(set) var loadIssue: String?

    @ObservationIgnored private var weeks: [TermID: [Int: SchoolWeek]] = [:]
    @ObservationIgnored private var days: [String: SchoolWeek] = [:]

    init(context: ModelContext) {
        self.context = context
    }

    func restore(on day: String = CampusClock.day(.now)) {
        do {
            let source = StoredSemester.manualImportSource
            let query = FetchDescriptor<StoredSemester>(
                predicate: #Predicate { $0.source == source },
                sortBy: [SortDescriptor(\StoredSemester.importedAt, order: .reverse)]
            )
            let records = try context.fetch(query)
            var terms: [SchoolTerm] = []
            weeks = [:]
            days = [:]
            loadIssue = nil
            for record in records {
                do {
                    let semester = try LocalData.read(record)
                    guard let start = semester.weeks.first?.days.first?.id else {
                        throw LocalDataError.damagedTimetable
                    }
                    let id = TermID(year: semester.year, term: semester.term)
                    terms.append(SchoolTerm(id: id, label: semester.title, startDate: start, totalWeeks: semester.weeks.count))
                    for teachingWeek in semester.weeks {
                        let value = SchoolWeek(
                            selection: WeekSelection(term: id, number: teachingWeek.id),
                            days: teachingWeek.days.map(\.id),
                            courses: teachingWeek.days.flatMap { teachingDay in
                                teachingDay.courses.enumerated().map { number, course in
                                    let times = course.time.split(separator: "–")
                                    return CourseMeeting(
                                        id: "\(teachingDay.id)/\(number)", name: course.name, day: teachingDay.id,
                                        firstPeriod: course.startPeriod, lastPeriod: course.endPeriod,
                                        location: course.location.isEmpty ? nil : course.location,
                                        teacher: course.teacher.isEmpty ? nil : course.teacher, weeks: "",
                                        importedTime: times.count == 2
                                            ? BellTime(startsAt: String(times[0]), endsAt: String(times[1])) : nil
                                    )
                                }
                            },
                            fetchedAt: record.importedAt, isImported: true
                        )
                        weeks[id, default: [:]][teachingWeek.id] = value
                        for date in value.days where days[date] == nil { days[date] = value }
                    }
                } catch {
                    loadIssue = error.localizedDescription
                }
            }
            index = terms.isEmpty ? nil : SchoolIndex(terms: terms, currentTerm: terms.first?.id, reportedWeek: nil)
            updateToday(on: day)
            select(selection.flatMap { index?.contains($0) == true ? $0 : nil }
                   ?? today?.selection ?? index?.suggestedWeek(on: day))
        } catch {
            loadIssue = "无法读取本机导入课表。"
        }
    }

    func updateToday(on day: String) {
        todayDay = day
        today = days[day]
    }

    func select(_ choice: WeekSelection?) {
        selection = choice
        week = choice.flatMap { weeks[$0.term]?[$0.number] }
    }

    func save(_ semester: Semester, on day: String = CampusClock.day(.now)) throws {
        try LocalData.save(semester, in: context)
        restore(on: day)
        let term = TermID(year: semester.year, term: semester.term)
        select(WeekSelection(term: term, number: index?.term(term)?.week(on: day) ?? 1))
    }
}
