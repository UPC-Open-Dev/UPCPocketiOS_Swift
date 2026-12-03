import Foundation

// The snapshot uses the version-1 KMP keys and milliseconds in both directions.
struct TimetableSnapshot: Codable {
    let index: CampusTermIndex
    var weeks: [CampusTimetableWeek]
    var version = 1
}

struct CampusTermRecord: Codable, Hashable {
    let year: String
    let term: String
    let label: String
    let startDate: String
    let totalWeeks: Int

    var id: TermID { TermID(year: year, term: term) }
    var schoolTerm: SchoolTerm {
        SchoolTerm(id: id, label: label, startDate: startDate, totalWeeks: totalWeeks)
    }
}

struct CampusTermIndex: Codable {
    let terms: [CampusTermRecord]
    let currentTerm: CampusTermRecord?
    let currentWeek: Int?
    let fetchedAtEpochMillis: Int64

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(terms, forKey: .terms)
        try values.encode(currentTerm, forKey: .currentTerm)
        try values.encode(currentWeek, forKey: .currentWeek)
        try values.encode(fetchedAtEpochMillis, forKey: .fetchedAtEpochMillis)
    }

    private enum CodingKeys: String, CodingKey {
        case terms, currentTerm, currentWeek, fetchedAtEpochMillis
    }

    var schoolIndex: SchoolIndex {
        SchoolIndex(terms: terms.map(\.schoolTerm), currentTerm: currentTerm?.id, reportedWeek: currentWeek)
    }
}

struct CampusTimetableWeek: Codable {
    let term: CampusTermRecord
    let week: Int
    let dates: [String]
    let meetings: [CampusMeetingRecord]
    let fetchedAtEpochMillis: Int64

    var schoolWeek: SchoolWeek {
        SchoolWeek(selection: WeekSelection(term: term.id, number: week), days: dates, courses: meetings.map(\.course),
                   fetchedAt: Date(timeIntervalSince1970: Double(fetchedAtEpochMillis) / 1000))
    }
}

struct CampusMeetingRecord: Codable {
    let id: String
    let courseId: String?
    let name: String
    let date: String
    let isoWeekday: Int
    let startPeriod: Int
    let endPeriod: Int
    let sourcePeriods: [Int]
    let teachingWeeks: [Int]
    let weekLabel: String
    let weekType: String?
    let teacher: String?
    let location: String?
    let credit: String?
    let courseType: String?
    let examType: String?

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(courseId, forKey: .courseId)
        try values.encode(name, forKey: .name)
        try values.encode(date, forKey: .date)
        try values.encode(isoWeekday, forKey: .isoWeekday)
        try values.encode(startPeriod, forKey: .startPeriod)
        try values.encode(endPeriod, forKey: .endPeriod)
        try values.encode(sourcePeriods, forKey: .sourcePeriods)
        try values.encode(teachingWeeks, forKey: .teachingWeeks)
        try values.encode(weekLabel, forKey: .weekLabel)
        try values.encode(weekType, forKey: .weekType)
        try values.encode(teacher, forKey: .teacher)
        try values.encode(location, forKey: .location)
        try values.encode(credit, forKey: .credit)
        try values.encode(courseType, forKey: .courseType)
        try values.encode(examType, forKey: .examType)
    }

    private enum CodingKeys: String, CodingKey {
        case id, courseId, name, date, isoWeekday, startPeriod, endPeriod, sourcePeriods
        case teachingWeeks, weekLabel, weekType, teacher, location, credit, courseType, examType
    }

    var course: CourseMeeting {
        CourseMeeting(id: id, name: name, day: date, firstPeriod: startPeriod, lastPeriod: endPeriod,
                      location: location, teacher: teacher, weeks: weekLabel)
    }
}

enum SchoolTimetable {
    static let teachingWeeks = 1...30
    private static let periods = [
        ("08:00", "08:45"), ("08:50", "09:35"), ("09:55", "10:40"), ("10:45", "11:30"),
        ("11:35", "12:20"), ("14:00", "14:45"), ("14:50", "15:35"), ("15:55", "16:40"),
        ("16:45", "17:30"), ("19:00", "19:45"), ("19:50", "20:35"), ("20:40", "21:25")
    ].map { BellTime(startsAt: $0.0, endsAt: $0.1) }

    static func time(for period: Int) -> BellTime? {
        (1...periods.count).contains(period) ? periods[period - 1] : nil
    }

    private struct Index: Decodable {
        let termInfo: [Term]
        let params: Term?

        enum CodingKeys: String, CodingKey { case termInfo, params }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            var list = try container.nestedUnkeyedContainer(forKey: .termInfo)
            var terms: [Term] = []
            while !list.isAtEnd {
                if let term = try? Term(from: list.superDecoder()) { terms.append(term) }
            }
            termInfo = terms
            params = try? container.decode(Term.self, forKey: .params)
        }
    }

    private struct Term: Decodable {
        let year: SchoolField?
        let term: SchoolField?
        let startday: SchoolField?
        let countweek: SchoolField?
        let week: SchoolField?

        var record: CampusTermRecord? {
            guard let year = year?.text, year.utf16.count <= 40, let term = term?.text, term.utf16.count <= 20,
                  let date = startday?.text.flatMap(SchoolDocument.date),
                  let weeks = countweek?.integer, SchoolTimetable.teachingWeeks.contains(weeks) else { return nil }
            let season = ["1": "秋季", "2": "春季", "3": "夏季"][term] ?? "第\(term)学期"
            return CampusTermRecord(year: year, term: term, label: "\(year) \(season)",
                                    startDate: CampusClock.day(date), totalWeeks: weeks)
        }
    }

    private struct Week: Decodable {
        let classes: [Day]
        let weekdays: [SchoolField]
    }

    private struct Day: Decodable {
        let rows: [(key: String, meetings: [Row])]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Cell.self)
            rows = try container.allKeys.filter { $0.stringValue.hasPrefix("c_") }.map { key in
                guard let match = key.stringValue.wholeMatch(of: /c_([0-9]{1,2})/),
                      let period = Int(match.1) else { throw PocketIssue.invalidResponse }
                let items = try container.decodeIfPresent([Row].self, forKey: key) ?? []
                guard items.isEmpty || WeekLayout.periods.contains(period) else { throw PocketIssue.invalidResponse }
                return (key.stringValue, items)
            }
        }

        private struct Cell: CodingKey {
            let stringValue: String
            let intValue: Int? = nil
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
    }

    private struct Row: Decodable {
        let courseID: SchoolField?
        let name: SchoolField
        let week: SchoolField
        let periods: [SchoolField]
        let weekType: SchoolField?
        let teacher: SchoolField?
        let location: SchoolField?
        let credit: SchoolField?
        let courseType: SchoolField?
        let examType: SchoolField?

        enum CodingKeys: String, CodingKey {
            case courseID = "course_id", name = "course_name", week, periods = "lessArr", weekType = "week_type"
            case teacher, location, credit, courseType = "course_type", examType = "khfs"
        }

        func meetings(on date: Date, cell: String, offset: Int, week number: Int, total: Int) throws -> [CampusMeetingRecord] {
            guard let courseName = name.text, let weekLabel = week.text else { throw PocketIssue.invalidResponse }
            let weeks = try SchoolTimetable.weeks(in: weekLabel, total: total)
            let source = periods.compactMap(\.integer)
            guard weeks.contains(number), !source.isEmpty, source.count == periods.count,
                  source.allSatisfy({ WeekLayout.periods.contains($0) }) else { throw PocketIssue.invalidResponse }
            let day = CampusClock.day(date)
            let weekday = (CampusClock.calendar.component(.weekday, from: date) + 5) % 7 + 1
            var groups: [ClosedRange<Int>] = []
            for period in Set(source).sorted() {
                if let previous = groups.last, previous.upperBound + 1 == period {
                    groups[groups.count - 1] = previous.lowerBound...period
                } else {
                    groups.append(period...period)
                }
            }
            return groups.map { group in
                CampusMeetingRecord(
                    id: "\(day)/\(cell)/\(offset)/\(group.lowerBound)", courseId: courseID?.text,
                    name: courseName, date: day, isoWeekday: weekday, startPeriod: group.lowerBound,
                    endPeriod: group.upperBound, sourcePeriods: source, teachingWeeks: weeks, weekLabel: weekLabel,
                    weekType: weekType?.text, teacher: teacher?.text, location: location?.text,
                    credit: credit?.text, courseType: courseType?.text, examType: examType?.text
                )
            }
        }
    }

    static func index(from data: Data, now: Date) throws -> CampusTermIndex {
        let payload = try SchoolDocument.decode(Index.self, from: data, authenticated: true)
        var seen = Set<TermID>()
        let terms = payload.termInfo.compactMap(\.record).filter { seen.insert($0.id).inserted }
        guard !terms.isEmpty else { throw PocketIssue.invalidResponse }
        var current: CampusTermRecord?
        if let year = payload.params?.year?.text, let term = payload.params?.term?.text {
            guard let match = terms.first(where: { $0.year == year && $0.term == term }) else {
                throw PocketIssue.invalidResponse
            }
            current = match
        }
        let reported = payload.params?.week?.integer.flatMap { number in
            current.flatMap { (1...$0.totalWeeks).contains(number) ? number : nil }
        }
        return CampusTermIndex(terms: terms, currentTerm: current, currentWeek: reported,
                               fetchedAtEpochMillis: SchoolDocument.timestamp(now))
    }

    static func week(from data: Data, term: CampusTermRecord, number: Int, now: Date) throws -> CampusTimetableWeek {
        let payload = try SchoolDocument.decode(Week.self, from: data, authenticated: true)
        guard teachingWeeks.contains(number), number <= term.totalWeeks,
              payload.classes.count == 7, payload.weekdays.count == 7,
              let start = CampusClock.date(term.startDate) else { throw PocketIssue.invalidResponse }
        let dates = payload.weekdays.compactMap { $0.text.flatMap(SchoolDocument.date) }
        guard dates.count == 7 else { throw PocketIssue.invalidResponse }
        var meetings: [CampusMeetingRecord] = []
        for (offset, date) in dates.enumerated() {
            guard date == CampusClock.calendar.date(byAdding: .day, value: (number - 1) * 7 + offset, to: start) else {
                throw PocketIssue.invalidResponse
            }
            var day: [CampusMeetingRecord] = []
            for (cell, rows) in payload.classes[offset].rows {
                for (row, item) in rows.enumerated() {
                    day += try item.meetings(on: date, cell: cell, offset: row, week: number, total: term.totalWeeks)
                }
            }
            meetings += day.sorted { ($0.startPeriod, $0.endPeriod, $0.id) < ($1.startPeriod, $1.endPeriod, $1.id) }
        }
        return CampusTimetableWeek(term: term, week: number, dates: dates.map(CampusClock.day), meetings: meetings,
                                   fetchedAtEpochMillis: SchoolDocument.timestamp(now))
    }

    private static func weeks(in label: String, total: Int) throws -> [Int] {
        let compact = label.replacing(/\s*([-~—－])\s*/) { String($0.1) }
        var weeks = Set<Int>()
        for token in compact.split(separator: /[,，、;；\s]+/) {
            guard let parts = token.wholeMatch(of: /([0-9]{1,2})(?:[-~—－]([0-9]{1,2}))?周?/),
                  let first = Int(parts.1) else { throw PocketIssue.invalidResponse }
            let last = parts.2.flatMap { Int($0) } ?? first
            guard last >= first else { throw PocketIssue.invalidResponse }
            let lower = max(first, 1)
            let upper = min(last, total)
            if lower <= upper { weeks.formUnion(lower...upper) }
        }
        return weeks.sorted()
    }
}
