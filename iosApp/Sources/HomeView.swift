import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(\.appearance) private var appearance
    let timetable: TimetableModel
    let manual: ManualTimetable
    let classrooms: ClassroomModel
    let planner: LocalPlanner
    let services: ServiceDirectory
    let power: PowerQueryModel
    let navigate: (CampusDestination) -> Void
    let openSettings: () -> Void
    let openService: (CampusService) -> Void
    let openClassrooms: () -> Void
    let openDirectory: () -> Void
    let openEvents: () -> Void
    let openTasks: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var courseDetail: CourseMeeting?
    @Query(sort: \PersonalEvent.startsAt) private var events: [PersonalEvent]
    @Query(sort: \PersonalTask.dueAt) private var tasks: [PersonalTask]

    private var index: LoadPhase<SchoolIndex> {
        if timetable.index.value != nil { return timetable.index }
        return manual.index.map { .ready($0) } ?? timetable.index
    }

    private var todayWeek: LoadPhase<SchoolWeek> {
        if timetable.today.value != nil { return timetable.today }
        return manual.today.map { .ready($0) } ?? timetable.today
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let day = CampusClock.day(context.date)
            GeometryReader { geometry in
                PageScroll {
                    VStack(alignment: .leading, spacing: 16) {
                        hero(at: context.date, day: day)
                        if geometry.size.width >= 720 && !textSize.isAccessibilitySize {
                            HStack(alignment: .top, spacing: 16) {
                                VStack(spacing: 16) {
                                    today(day: day, now: context.date)
                                    agenda(day: day)
                                }
                                .frame(maxWidth: .infinity)
                                VStack(spacing: 16) {
                                    teachingWeek(day: day)
                                    favorites
                                    campusOverview
                                }
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            teachingWeek(day: day)
                            today(day: day, now: context.date)
                            agenda(day: day)
                            favorites
                            campusOverview
                        }
                    }
                }
            }
            .task(id: day) {
                manual.updateToday(on: day)
                await timetable.loadToday(on: day)
            }
            .onChange(of: day) { _, _ in courseDetail = nil }
        }
        .navigationTitle("首页")
        .sheet(item: $courseDetail) { course in
            CourseDetailView(course: course, time: timetable.time(for: course))
        }
        .onChange(of: timetable.session) { _, session in
            if session == .opening || session == .clearing || session == .cleanupRequired { courseDetail = nil }
        }
    }

    private func hero(at now: Date, day: String) -> some View {
        let hour = CampusClock.minuteOfDay(now) / 60
        let campus = classrooms.preferredCampus
        let night = !(5...17).contains(hour)
        let textColor = night ? Color.white : Color(red: 0.08, green: 0.20, blue: 0.34)
        let shape = RoundedRectangle(cornerRadius: 26)

        return VStack(alignment: .leading, spacing: 9) {
            Text(CampusClock.weekday(day) + "  " + CampusClock.shortDate(day))
                .font(.subheadline.weight(.semibold).monospacedDigit())
            Text(greeting(at: hour))
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Label("\(campus.name)校区", systemImage: "mappin")
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(textColor)
        .padding(.leading, 20)
        .padding(.trailing, 66)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Image("banner_upc_\(campus.rawValue)_\(night ? "night" : "day")")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .trailing)
            }
            .overlay {
                let shade = night ? Color(red: 0.06, green: 0.12, blue: 0.23) : Color.white
                LinearGradient(stops: [.init(color: shade.opacity(0.87), location: 0),
                                       .init(color: shade.opacity(0.65), location: 0.46),
                                       .init(color: shade.opacity(0.02), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipShape(shape)
        .overlay(alignment: .topTrailing) {
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(textColor)
                    .frame(width: 44, height: 44)
                    .background(night ? Color.black.opacity(0.48) : Color.white.opacity(0.85), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
            .padding(12)
        }
    }

    private func greeting(at hour: Int) -> String {
        switch hour {
        case 5...10: "早上好"
        case 11...13: "中午好"
        case 14...17: "下午好"
        default: "晚上好"
        }
    }

    private func teachingWeek(day: String) -> some View {
        let cachedWeek = timetable.todayDay == day ? timetable.today.value?.selection : nil
        return PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "calendar", tint: appearance.accent.color)
                    Text("教学周").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Text(timetable.session.description)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if let index = index.value,
                   let active = cachedWeek ?? index.activeWeek(on: day), let term = index.term(active.term) {
                    Text("第 \(active.number) 周 / 共 \(term.totalWeeks) 周")
                        .font(.title3.weight(.semibold).monospacedDigit())
                    ProgressView(value: Double(active.number), total: Double(term.totalWeeks))
                        .accessibilityLabel("教学周进度")
                        .accessibilityValue("第 \(active.number) 周，共 \(term.totalWeeks) 周")
                    Text(term.label).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(teachingWeekStatus)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var teachingWeekStatus: String {
        if index.value != nil { return "今天不在已同步的学期范围内" }
        switch index {
        case .idle, .loading: return "正在读取本机学期信息"
        case .failed(.cacheMissing): return timetable.campusEnabled ? "校园登录后显示教学周进度" : "导入课表后显示教学周进度"
        case .failed(let issue): return issue.title
        case .ready: return "当前教学周待确认"
        }
    }

    private var timetableMissingDetail: String {
        timetable.campusEnabled
            ? "在课表页完成校园登录后，当前教学周会自动同步。"
            : "导入包含今天的 V3 课表后，这里会显示课程。"
    }

    private func today(day: String, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("今日课程", action: "打开课表") { navigate(.timetable) }
            switch todayWeek {
            case .ready(let week) where week.days.contains(day):
                if week.courses(on: day).isEmpty {
                    StatePanel(title: "今天无课", detail: "\(week.isImported ? "手动导入" : "本机缓存") · 第 \(week.selection.number) 周", icon: "calendar.badge.checkmark")
                } else {
                    courseList(week, day: day, now: now)
                }
            case .failed(let issue) where timetable.todayDay == nil || timetable.todayDay == day:
                StatePanel(
                    title: issue == .cacheMissing ? "暂无今日课表" : issue.title,
                    detail: issue == .cacheMissing ? timetableMissingDetail : issue.detail,
                    icon: "calendar",
                    actionLabel: timetable.session == .cleanupRequired ? "打开设置" : "前往课表"
                ) {
                    if timetable.session == .cleanupRequired { openSettings() } else { navigate(.timetable) }
                }
            default:
                if !timetable.campusEnabled && manual.todayDay == day {
                    StatePanel(title: "暂无今日课表", detail: "导入包含今天的 V3 课表后，这里会显示课程。", icon: "calendar")
                } else {
                    BusyPanel(title: timetable.session == .clearing ? "正在清除课表" : "正在读取今日课表")
                }
            }
        }
    }

    private func courseList(_ week: SchoolWeek, day: String, now: Date) -> some View {
        let minute = CampusClock.minuteOfDay(now)
        let next = week.nextCourse(at: now, time: timetable.time(for:))
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("\(week.isImported ? "手动导入" : "本机缓存") · 第 \(week.selection.number) 周", systemImage: "internaldrive")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(week.courses(on: day)) { course in
                    let time = timetable.time(for: course)
                    Divider()
                    Button {
                        courseDetail = course
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            if let time, let start = time.startMinute, let end = time.endMinute,
                               minute >= start && minute < end {
                                courseStatus("上课中", color: .green)
                            } else if course.id == next?.id {
                                courseStatus("下一节课", color: appearance.accent.color)
                            }
                            CourseRow(course: course, time: time)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func courseStatus(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
    }

    private func agenda(day: String) -> some View {
        let todayEvents = events.filter { $0.campusDay == day }
        let pending = tasks.filter { task in
            !task.completed && (task.dueAt.map { CampusClock.day($0) <= day } ?? true)
        }
        let minutes = planner.focusedMinutes(on: day)
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeading("个人日程", action: "管理日程", perform: openEvents)
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    if todayEvents.isEmpty && pending.isEmpty {
                        Text("暂无待处理的日程或待办").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(todayEvents.prefix(2)) { event in
                        LabeledContent(event.title, value: CampusClock.clockLabel(event.startsAt))
                    }
                    ForEach(pending.prefix(2)) { task in
                        Label(task.title, systemImage: "checkmark.circle")
                    }
                    Button("管理待办", action: openTasks)
                    Button {
                        navigate(.focus)
                    } label: {
                        Label("今日专注 \(minutes) 分钟", systemImage: "timer")
                            .font(.subheadline)
                    }
                }
            }
        }
    }

    private var favorites: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("常用服务", action: "服务广场") { navigate(.services) }
            if services.pinned.isEmpty {
                StatePanel(title: "还没有置顶服务", detail: "在服务广场点星标，将常用服务放到首页。",
                           icon: "star", actionLabel: "添加常用服务") { navigate(.services) }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 210 : 130), spacing: 9, alignment: .top)],
                          spacing: 9) {
                    ForEach(services.pinned) { service in
                        Button {
                            openService(service)
                        } label: {
                            PocketCard {
                                HStack(spacing: 7) {
                                    PocketIconBadge(icon: service.icon, tint: service.tint, size: 30)
                                    Text(service.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                }
                                .frame(minHeight: 32)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var campusOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("校园概览")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            PocketCard {
                VStack(spacing: 10) {
                    Button(action: openClassrooms) {
                        metric("空闲教室", detail: classroomSummary, icon: "door.left.hand.open",
                               color: .indigo)
                    }
                    .buttonStyle(.plain)
                    Divider()
                    Button(action: openDirectory) {
                        metric("校园通讯录", detail: "公开办公电话与办事地点 · 可离线查看",
                               icon: "person.crop.rectangle", color: .orange)
                    }
                    .buttonStyle(.plain)
                    if let card = services.services.first(where: { $0.id == "campuscard" }) {
                        Divider()
                        Button {
                            openService(card)
                        } label: {
                            metric("校园卡", detail: "余额查询待接入 · 打开校方网页", icon: card.icon, color: card.tint)
                        }
                        .buttonStyle(.plain)
                    }
                    let powerID = classrooms.preferredCampus == .tangdaowan ? "power" : "gzkpower"
                    if let powerService = services.services.first(where: { $0.id == powerID }) {
                        Divider()
                        Button {
                            openService(powerService)
                        } label: {
                            let detail = powerID == "power" ? power.summary : powerService.subtitle
                            metric(powerService.title, detail: detail, icon: powerService.icon, color: powerService.tint)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var classroomSummary: String {
        switch classrooms.availability {
        case .idle: "查询后显示符合条件的教室数"
        case .loading: "正在查询 \(classrooms.filters.campus.name)"
        case .failed: "上次查询失败 · 打开后可重试"
        case .ready(let result):
            "\(classrooms.filters.campus.name) · \(CampusClock.shortDate(classrooms.filters.day)) · \(result.rooms.count) 间"
        }
    }

    private func metric(_ title: String, detail: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.primary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func sectionHeading(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            Button(action, action: perform).font(.subheadline.weight(.medium))
        }
    }
}
