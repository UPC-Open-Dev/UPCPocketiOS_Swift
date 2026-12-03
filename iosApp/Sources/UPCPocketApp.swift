import SwiftUI
import SwiftData

@main
@MainActor
struct UPCPocketApp: App {
    @State private var timetable = TimetableModel(service: NativeSchoolService())
    @State private var classrooms = ClassroomModel(service: NativeSchoolService())
    @State private var services = ServiceDirectory()
    @State private var planner = LocalPlanner()
    @State private var powerQuery = PowerQueryModel()
    @State private var appearance = AppearanceModel()

    @State private var library = LibraryModel()
    private let container: Result<ModelContainer, Error>

    init() {
        TaskReminders.installPresenter()
        container = Result { try LocalData.makeContainer(url: LocalAppStorage.testURL()) }
    }

    var body: some Scene {
        WindowGroup {
            root
        }
    }

    @ViewBuilder
    private var root: some View {
        #if OFFLINE_UI_TESTING && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["UPCPOCKET_UI_TEST_LIBRARY"] == "1" {
            LibraryMapTestFixture()
                .environment(\.appearance, appearance)
        } else {
            campusRoot
        }
        #else
        campusRoot
        #endif
    }

    @ViewBuilder
    private var campusRoot: some View {
        switch container {
        case .success(let store):
            CampusRootView(timetable: timetable, classrooms: classrooms, services: services, planner: planner,
                           powerQuery: powerQuery, library: library,
                           manual: ManualTimetable(context: store.mainContext))
                .environment(\.appearance, appearance)
                .preferredColorScheme(appearance.mode.colorScheme)
                .modelContainer(store)
                .environment(\.calendar, CampusClock.calendar)
                .environment(\.timeZone, CampusClock.timeZone)
        case .failure:
            StatePanel(title: "无法打开本机数据", detail: "请重新打开应用后重试。", icon: "exclamationmark.circle")
        }
    }
}

enum CampusDestination: String, CaseIterable, Identifiable {
    case home, timetable, services, focus

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "首页"
        case .timetable: "课表"
        case .services: "服务"
        case .focus: "专注"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .timetable: "calendar"
        case .services: "square.grid.2x2"
        case .focus: "timer"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: "house.fill"
        case .timetable: "calendar"
        case .services: "square.grid.2x2.fill"
        case .focus: "timer"
        }
    }
}

private enum CampusPage: Hashable {
    case settings, classrooms, directory, library, events, tasks, campusMap, power(URL)
}

struct CampusRootView: View {
    @Environment(\.appearance) private var appearance
    let timetable: TimetableModel
    let classrooms: ClassroomModel
    let services: ServiceDirectory
    let planner: LocalPlanner
    let powerQuery: PowerQueryModel
    let library: LibraryModel
    @State var manual: ManualTimetable

    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @State private var storageIssue = false

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var destination: CampusDestination = .home
    @State private var path: [CampusPage] = []
    @State private var timetableDay: String?
    @State private var serviceCategory: ServiceCategory = .all
    @State private var serviceQuery = ""

    var body: some View {
        GeometryReader { geometry in
            let usesSidebar = horizontalSizeClass == .regular && geometry.size.width >= 760
            HStack(spacing: 0) {
                if usesSidebar {
                    CampusSidebar(selection: destination, select: select)
                        .frame(width: 196)
                    Divider()
                }
                stack.safeAreaInset(edge: .bottom, spacing: 0) {
                    if !usesSidebar && path.isEmpty {
                        CampusTabBar(selection: destination, select: select)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 4)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            #if OFFLINE_UI_TESTING && targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["UPCPOCKET_UI_TEST_COUNT"] == "1" {
                OfflineValidationMetrics().allowsHitTesting(false)
            }
            #endif
        }
        .tint(appearance.accent.color)
        .task {
            manual.restore()
            do {
                try LocalData.migratePlannerItems(planner.allItems, in: context)
                planner.finishItemMigration()
                try LocalData.clearSchoolTimetables(in: context)
                planner.loadLocalFocusHistory(in: context)
            } catch {
                storageIssue = true
            }
            TaskReminders.refresh(in: context)
            await timetable.restore()
        }
        .alert("无法完成本机数据迁移", isPresented: $storageIssue) {
            Button("好", role: .cancel) {}
        } message: {
            Text("已保存的个人记录仍可读取，请重新打开应用重试。")
        }
        .task(id: planner.timer?.deadline) {
            guard let deadline = planner.timer?.deadline else { return }
            let delay = deadline.timeIntervalSinceNow
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            planner.reconcile()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            planner.reconcile()
            manual.updateToday(on: CampusClock.day(.now))
            TaskReminders.refresh(in: context)
            Task { await timetable.loadToday(on: CampusClock.day(.now)) }
        }
        .sheet(item: loginSheet) { attempt in
            SchoolLoginView(attempt: attempt, timetable: timetable)
                .interactiveDismissDisabled()
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            screen(destination)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: CampusPage.self) { page in
                    switch page {
                    case .settings:
                        SettingsView(timetable: timetable, classrooms: classrooms)
                    case .classrooms:
                        ClassroomView(model: classrooms)
                    case .events: PlannerView(kind: .event)
                    case .tasks: PlannerView(kind: .task)
                    case .library:
                        LibraryBranchesView(model: library)
                    case .directory:
                        DirectoryView(preferredCampus: classrooms.preferredCampus)
                    case .campusMap:
                        CampusMapView(preferredCampus: classrooms.preferredCampus)
                    case .power(let portal):
                        PowerView(model: powerQuery, officialURL: portal)
                    }
                }
        }
    }

    private var loginSheet: Binding<SchoolLogin?> {
        Binding(get: { timetable.login }, set: { attempt in
            if attempt == nil { Task { await timetable.cancelLogin() } }
        })
    }

    @ViewBuilder
    private func screen(_ item: CampusDestination) -> some View {
        switch item {
        case .home:
            HomeView(timetable: timetable, manual: manual, classrooms: classrooms, planner: planner, services: services,
                     power: powerQuery,
                     navigate: select, openSettings: { path.append(.settings) }, openService: openService,
                     openClassrooms: { path.append(.classrooms) }, openDirectory: { path.append(.directory) },
                     openEvents: { path.append(.events) }, openTasks: { path.append(.tasks) })
        case .timetable:
            TimetableView(model: timetable, manual: manual, focusedDay: $timetableDay, openEvents: { path.append(.events) })
        case .services:
            ServicesView(directory: services, open: openService, category: $serviceCategory, query: $serviceQuery)
        case .focus:
            FocusView(model: planner, openEvents: { path.append(.events) }, openTasks: { path.append(.tasks) })
        }
    }

    private func select(_ item: CampusDestination) {
        guard destination != item else { return }
        path = []
        destination = item
    }

    private func openService(_ service: CampusService) {
        switch service.route {
        case .timetable:
            select(.timetable)
        case .classrooms:
            path.append(.classrooms)
        case .directory:
            path.append(.directory)
        case .library:
            path.append(.library)
        case .campusMap:
            path.append(.campusMap)
        case .power(let portal):
            path.append(.power(portal))
        case .web(let url):
            openURL(url)
        }
    }
}

private struct CampusSidebar: View {
    @Environment(\.appearance) private var appearance
    let selection: CampusDestination
    let select: (CampusDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                PocketIconBadge(icon: "graduationcap.fill", size: 34)
                Text("UPCPocket").font(.headline).accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, 14)
            ForEach(CampusDestination.allCases) { item in
                let selected = selection == item
                Button {
                    select(item)
                } label: {
                    Label(item.title, systemImage: selected ? item.selectedIcon : item.icon)
                        .font(.body.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? appearance.accent.color : Color.primary)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        .background(selected ? appearance.accent.color.opacity(0.16) : .clear,
                                    in: RoundedRectangle(cornerRadius: 13))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .background { PocketBackdrop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }
}

private struct CampusTabBar: View {
    @Environment(\.appearance) private var appearance
    let selection: CampusDestination
    let select: (CampusDestination) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 3) {
            ForEach(CampusDestination.allCases) { item in
                let selected = selection == item
                Button {
                    select(item)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: selected ? item.selectedIcon : item.icon)
                            .font(.system(size: 19, weight: selected ? .semibold : .medium))
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(.caption.weight(.semibold))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(selected ? .white : Color.secondary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(selected ? appearance.accent.selection : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(5)
        .frame(maxWidth: 480)
        .background {
            if !appearance.surface.usesTransparency(reduceTransparency: reduceTransparency) {
                Capsule().fill(PocketStyle.card)
            } else {
                Capsule().fill(.regularMaterial)
            }
        }
        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08)) }
        .shadow(color: .black.opacity(0.16), radius: 16, x: 0, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }
}


#if OFFLINE_UI_TESTING && targetEnvironment(simulator)
private struct OfflineValidationMetrics: View {
    @State private var pendingReminders = 0

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                Text("Campus API requests: \(NativeSchoolService.campusRequestCount)")
                    .accessibilityIdentifier("campusRequestCount")
            }
            if ProcessInfo.processInfo.environment["UPCPOCKET_UI_TEST_REMINDERS"] == "1" {
                Text("Pending reminders: \(pendingReminders)")
                    .accessibilityIdentifier("pendingReminders")
                    .task {
                        while !Task.isCancelled {
                            pendingReminders = await TaskReminders.pendingTestCount()
                            try? await Task.sleep(for: .milliseconds(250))
                        }
                    }
            }
        }
        .font(.caption2)
    }
}
#endif
