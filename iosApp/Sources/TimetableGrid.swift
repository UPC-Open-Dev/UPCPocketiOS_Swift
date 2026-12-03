import SwiftUI

enum CoursePalette {
    static let colorCount = 8

    static func index(for name: String) -> Int {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        var hash: UInt32 = 2_166_136_261
        for byte in key.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return Int(hash % UInt32(colorCount))
    }

    static func color(for course: CourseMeeting, palette: AppearancePalette) -> Color {
        palette.colors[index(for: course.name)]
    }
}

struct TimetableGridBlock: Identifiable, Equatable {
    let firstPeriod: Int
    var lastPeriod: Int
    var courses: [CourseMeeting]

    var id: String { courses[0].id }

    // Courses with overlapping periods share a block so every meeting stays selectable on narrow screens.
    static func make(for courses: [CourseMeeting]) -> [TimetableGridBlock] {
        var blocks: [TimetableGridBlock] = []
        for course in courses.sorted(by: {
            ($0.firstPeriod, $0.lastPeriod, $0.id) < ($1.firstPeriod, $1.lastPeriod, $1.id)
        }) {
            if let index = blocks.indices.last, course.firstPeriod <= blocks[index].lastPeriod {
                blocks[index].lastPeriod = max(blocks[index].lastPeriod, course.lastPeriod)
                blocks[index].courses.append(course)
            } else {
                blocks.append(TimetableGridBlock(firstPeriod: course.firstPeriod, lastPeriod: course.lastPeriod, courses: [course]))
            }
        }
        return blocks
    }
}

struct TimetableDayLabel: View {
    @Environment(\.appearance) private var appearance
    let day: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 3) {
            Text(CampusClock.weekday(day))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(CampusClock.shortDate(day))
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(selected ? appearance.accent.color : Color.primary)
        .accessibilityElement(children: .combine)
    }
}

struct TimetableGrid: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let week: SchoolWeek
    let availableWidth: CGFloat
    let today: String
    let selectedDay: String?
    let time: (Int) -> BellTime?
    let selectDay: (String) -> Void
    let showDetails: (TimetableGridBlock) -> Void

    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .caption) private var regularAxisWidth: CGFloat = 47
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .subheadline) private var headerHeight: CGFloat = 54

    var body: some View {
        let compact = availableWidth < 560
        let axisWidth = min(compact ? 33 : regularAxisWidth, availableWidth / 8)
        let columnWidth = max(0, availableWidth - axisWidth) / CGFloat(max(1, week.days.count))
        return HStack(alignment: .top, spacing: 0) {
            axis(width: axisWidth)
            ForEach(week.days, id: \.self) { day in
                dayColumn(day, width: columnWidth, compact: compact)
            }
        }
        .frame(width: availableWidth)
        .background(PocketStyle.card.opacity(appearance.surface.usesTransparency(reduceTransparency: reduceTransparency) ? 0.92 : 1),
                    in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.09)) }
    }

    private func axis(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text("节次")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(height: headerHeight)
            ForEach(WeekLayout.periods, id: \.self) { period in
                VStack(spacing: 3) {
                    Text("\(period)").font(.subheadline.weight(.semibold))
                    Text(time(period)?.startsAt ?? "待定")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                }
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .overlay(alignment: .top) { separator }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("第 \(period) 节，\(time(period)?.label ?? "时间待确认")")
                .accessibilityIdentifier("timetable.period.\(period)")
            }
        }
        .frame(width: width)
        .background(appearance.accent.color.opacity(0.06))
    }

    private func dayColumn(_ day: String, width: CGFloat, compact: Bool) -> some View {
        let selected = selectedDay == day
        let blocks = TimetableGridBlock.make(for: week.courses(on: day))
        return VStack(spacing: 0) {
            Button {
                selectDay(day)
            } label: {
                TimetableDayLabel(day: day, selected: selected || day == today)
                    .frame(maxWidth: .infinity)
                    .frame(height: headerHeight)
                    .background(appearance.accent.color.opacity(selected ? 0.19 : day == today ? 0.07 : 0))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint("查看这一天的个人日程")
            .accessibilityIdentifier("timetable.day.\(day)")

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(WeekLayout.periods, id: \.self) { period in
                        Rectangle()
                            .fill(period.isMultiple(of: 2) ? appearance.accent.color.opacity(0.025) : Color.clear)
                            .frame(height: rowHeight)
                            .overlay(alignment: .top) { separator }
                    }
                }
                .accessibilityHidden(true)
                ForEach(blocks) { block in
                    courseButton(block, width: width, compact: compact)
                        .offset(x: compact ? 1 : 3, y: CGFloat(block.firstPeriod - 1) * rowHeight + 2)
                }
            }
        }
        .frame(width: width)
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1)
                .allowsHitTesting(false)
        }
    }

    private func courseButton(_ block: TimetableGridBlock, width: CGFloat, compact: Bool) -> some View {
        let course = block.courses[0]
        let color = CoursePalette.color(for: course, palette: appearance.palette)
        let height = CGFloat(block.lastPeriod - block.firstPeriod + 1) * rowHeight - 4
        return Button {
            showDetails(block)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(course.name)
                    .font((compact ? Font.caption2 : .caption).weight(.semibold))
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(.primary)
                    .lineLimit(height >= rowHeight * 2 ? 3 : 2)
                if block.courses.count > 1 {
                    Text(compact ? "+\(block.courses.count - 1)" : "共 \(block.courses.count) 门")
                        .font(.caption2).foregroundStyle(.primary)
                } else if let location = course.location, height >= rowHeight {
                    Text(location).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal, compact ? 3 : 5)
            .frame(width: max(0, width - (compact ? 2 : 6)), height: height, alignment: .leading)
            .background(color.opacity(scheme == .dark ? 0.32 : 0.19), in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: 2).padding(.vertical, 5).allowsHitTesting(false)
            }
            .clipped()
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(block.courses.count == 1
            ? "\(course.name)，\(course.periods)" : "第 \(block.firstPeriod) 至 \(block.lastPeriod) 节，共 \(block.courses.count) 门课程")
    }

    private var separator: some View {
        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).allowsHitTesting(false)
    }
}
