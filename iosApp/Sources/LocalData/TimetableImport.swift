import CoreFoundation
import Foundation

enum TimetableImportError: LocalizedError {
    case tooLarge, badEncoding, invalidJSON, invalidHeader, invalidTerm, incomplete
    case unreadable, invalidWeek(Int), invalidCourse(Int), tooManyCourses

    var errorDescription: String? {
        switch self {
        case .tooLarge: "课表 JSON 不能超过 16 MiB。"
        case .badEncoding: "课表含无效或损坏的 UTF-8 文字。"
        case .invalidJSON: "课表 JSON 格式错误。"
        case .invalidHeader: "请选择 UPC Pocket V3 导出的 UTF-8 JSON。"
        case .invalidTerm: "学期信息不完整或无效。"
        case .incomplete: "课表含失败、缺失或重复的教学周，请重新导出完整学期。"
        case .unreadable: "无法读取课表文件，请确认文件已下载后重试。"
        case .invalidWeek(let week): "第 \(week) 周的七天日期或课表结构不正确。"
        case .invalidCourse(let week): "第 \(week) 周的课程字段、周次或节次不正确。"
        case .tooManyCourses: "课表中的课程时段超过 10,000 条。"
        }
    }
}

enum TimetableImport {
    static let maximumBytes = 16 * 1024 * 1024
    private static let maximumCourses = 10_000
    private static let periods = [
        ("08:00", "08:45"), ("08:50", "09:35"), ("09:55", "10:40"),
        ("10:45", "11:30"), ("11:35", "12:20"), ("14:00", "14:45"),
        ("14:50", "15:35"), ("15:55", "16:40"), ("16:45", "17:30"),
        ("19:00", "19:45"), ("19:50", "20:35"), ("20:40", "21:25")
    ]

    static func parse(file url: URL) throws -> Semester {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var bytes = Data()
            while bytes.count <= maximumBytes {
                let count = min(64 * 1024, maximumBytes + 1 - bytes.count)
                guard let chunk = try file.read(upToCount: count), !chunk.isEmpty else { break }
                bytes.append(chunk)
            }
            data = bytes
        } catch {
            throw TimetableImportError.unreadable
        }
        return try parse(data: data)
    }

    static func parse(data: Data) throws -> Semester {
        guard data.count <= maximumBytes else { throw TimetableImportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw TimetableImportError.badEncoding }
        return try parse(text: text)
    }

    static func parse(text: String) throws -> Semester {
        guard text.utf8.count <= maximumBytes else { throw TimetableImportError.tooLarge }
        guard !text.contains("\u{FFFD}") else { throw TimetableImportError.badEncoding }
        let json = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let value: Any
        do {
            value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])
        } catch {
            throw TimetableImportError.invalidJSON
        }
        guard let root = value as? [String: Any],
              integer(root["version"], within: 3...3) != nil,
              root["encoding"] as? String == "UTF-8"
        else { throw TimetableImportError.invalidHeader }
        guard let term = root["term"] as? [String: Any],
              let yearText = term["year"] as? String, let year = boundedText(yearText, max: 40), !year.isEmpty,
              let termText = term["term"] as? String, let code = boundedText(termText, max: 20), !code.isEmpty,
              let startText = term["startDay"] as? String, let start = CampusCalendar.date(startText),
              let count = integer(term["totalWeeks"], within: 1...30)
        else { throw TimetableImportError.invalidTerm }
        guard let errors = root["errors"] as? [Any], errors.isEmpty,
              let entries = root["weeks"] as? [[String: Any]], entries.count == count
        else { throw TimetableImportError.incomplete }

        var weeks: [Int: TeachingWeek] = [:]
        var remaining = maximumCourses
        for entry in entries {
            guard let week = integer(entry["week"], within: 1...count), weeks[week] == nil else {
                throw TimetableImportError.incomplete
            }
            guard let dates = entry["dates"] as? [String], dates.count == 7,
                  let classes = entry["classes"] as? [[String: Any]], classes.count == 7
            else { throw TimetableImportError.invalidWeek(week) }

            var days: [TeachingDay] = []
            for index in dates.indices {
                let offset = (week - 1) * 7 + index
                guard let expected = CampusCalendar.calendar.date(byAdding: .day, value: offset, to: start),
                      CampusCalendar.date(dates[index]) == expected
                else { throw TimetableImportError.invalidWeek(week) }
                let courses = try parseDay(classes[index], week: week, remaining: &remaining)
                days.append(TeachingDay(id: CampusCalendar.dayID(expected), courses: courses))
            }
            weeks[week] = TeachingWeek(id: week, days: days)
        }
        return Semester(year: year, term: code, weeks: weeks.values.sorted { $0.id < $1.id })
    }

    private static func parseDay(_ day: [String: Any], week: Int, remaining: inout Int) throws -> [TimetableCourse] {
        var courses: [TimetableCourse] = []
        for key in day.keys.filter({ $0.hasPrefix("c_") }).sorted() {
            guard let cell = key.wholeMatch(of: /c_([0-9]{1,2})/) else {
                throw TimetableImportError.invalidCourse(week)
            }
            if day[key] is NSNull { continue }
            guard let entries = day[key] as? [[String: Any]] else { throw TimetableImportError.invalidCourse(week) }
            if entries.isEmpty { continue }
            guard let period = Int(cell.1), WeekLayout.periods.contains(period) else {
                throw TimetableImportError.invalidCourse(week)
            }

            for entry in entries {
                guard let nameText = entry["course_name"] as? String,
                      let name = boundedText(nameText, max: 256), !name.isEmpty,
                      let teacher = boundedText(entry["teacher"], max: 256),
                      let location = boundedText(entry["location"], max: 256),
                      let clockText = boundedText(entry["course_time"], max: 64),
                      let label = boundedText(entry["week"], max: 256), includes(week, in: label),
                      let raw = entry["lessArr"] as? [Any], (1...64).contains(raw.count)
                else { throw TimetableImportError.invalidCourse(week) }
                let values = raw.compactMap(periodNumber)
                guard values.count == raw.count else { throw TimetableImportError.invalidCourse(week) }

                let ranges = consecutiveRanges(values)
                guard ranges.count <= remaining else { throw TimetableImportError.tooManyCourses }
                remaining -= ranges.count
                for range in ranges {
                    courses.append(TimetableCourse(
                        name: name, teacher: teacher, location: location,
                        startPeriod: range.lowerBound, endPeriod: range.upperBound,
                        time: displayTime(source: ranges.count == 1 ? clockText : nil, start: range.lowerBound, end: range.upperBound)
                    ))
                }
            }
        }
        return courses.sorted {
            $0.startPeriod == $1.startPeriod ? $0.endPeriod > $1.endPeriod : $0.startPeriod < $1.startPeriod
        }
    }

    private static func integer(_ value: Any?, within bounds: ClosedRange<Int>) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let result = Int(exactly: number.doubleValue), bounds.contains(result)
        else { return nil }
        return result
    }

    private static func periodNumber(_ value: Any) -> Int? {
        if let text = value as? String,
           let match = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .wholeMatch(of: /([0-9]+)(?:\.0+)?/),
           let result = Int(match.1), WeekLayout.periods.contains(result) {
            return result
        }
        return integer(value, within: WeekLayout.periods)
    }

    private static func boundedText(_ value: Any?, max: Int) -> String? {
        let text: String
        if let string = value as? String {
            text = string
        } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            text = number.stringValue
        } else {
            text = ""
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.utf16.count <= max && !trimmed.contains("\u{FFFD}") ? trimmed : nil
    }

    private static func includes(_ week: Int, in label: String) -> Bool {
        let normalized = label.replacing(/\s*([-~—－])\s*/) { String($0.1) }
        var included = false
        for token in normalized.split(whereSeparator: { $0.isWhitespace || ",，、;；".contains($0) }) {
            guard let range = token.wholeMatch(of: /([0-9]{1,2})(?:[-~—－]([0-9]{1,2}))?周?/),
                  let start = Int(range.1) else { return false }
            let end = range.2.flatMap { Int($0) } ?? start
            guard start <= end else { return false }
            included = included || (start...end).contains(week)
        }
        return included
    }

    private static func consecutiveRanges(_ values: [Int]) -> [ClosedRange<Int>] {
        var ranges: [ClosedRange<Int>] = []
        for value in Set(values).sorted() {
            if let last = ranges.last, last.upperBound + 1 == value {
                ranges[ranges.count - 1] = last.lowerBound...value
            } else {
                ranges.append(value...value)
            }
        }
        return ranges
    }

    static func displayTime(source: String?, start: Int, end: Int) -> String {
        if let source, source.utf16.count <= 64, let time = sourceClock(source) { return time }
        guard periods.indices.contains(start - 1), periods.indices.contains(end - 1) else { return "" }
        return "\(periods[start - 1].0)–\(periods[end - 1].1)"
    }

    private static func sourceClock(_ text: String) -> String? {
        guard let time = text.wholeMatch(of: /([0-9]{1,2})\s*[:：]\s*([0-9]{2})\s*[~～\-–—]\s*([0-9]{1,2})\s*[:：]\s*([0-9]{2})/),
              let hour = Int(time.1), let minute = Int(time.2),
              let endHour = Int(time.3), let endMinute = Int(time.4),
              minute < 60, endMinute < 60,
              hour * 60 + minute < endHour * 60 + endMinute,
              endHour * 60 + endMinute <= 1440
        else { return nil }
        return String(format: "%02d:%02d–%02d:%02d", hour, minute, endHour, endMinute)
    }
}
