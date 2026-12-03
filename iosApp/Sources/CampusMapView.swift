import SwiftUI
import CoreLocation
import Observation

@MainActor
@Observable
private final class CampusMapLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private var fix: CLLocation?
    private(set) var message = ""
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var pendingRequest = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    var point: CLLocationCoordinate2D? {
        guard let fix, abs(fix.timestamp.timeIntervalSinceNow) < 60 else { return nil }
        return fix.coordinate
    }

    func request() {
        guard !pendingRequest else { return }
        fix = nil
        message = "正在获取位置…"
        pendingRequest = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: beginRequest()
        default: showDenied()
        }
    }

    func cancel() {
        if pendingRequest || fix != nil { message = "请重新获取当前位置。" }
        fix = nil
        pendingRequest = false
        manager.stopUpdatingLocation()
    }

    private func beginRequest() {
        guard pendingRequest else { return }
        manager.requestLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard pendingRequest else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: beginRequest()
        case .denied, .restricted: showDenied()
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard pendingRequest else { return }
        pendingRequest = false
        guard let location = locations.last, location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= 100, abs(location.timestamp.timeIntervalSinceNow) < 60 else {
            message = "位置精度不足，请重试。"
            return
        }
        fix = location
        message = "已获取当前位置"
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard pendingRequest else { return }
        pendingRequest = false
        message = "无法获取位置，请重试。"
    }

    private func showDenied() {
        pendingRequest = false
        message = "定位未授权，请在系统设置中允许使用位置。"
    }
}

@MainActor
struct CampusMapView: View {
    private struct PlaceBrowser: Identifiable {
        let category: CampusMapPlaceGroup.Category?
        var id: String { category?.rawValue ?? "all" }
    }

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .subheadline) private var categoryWidth = 96.0
    @State private var campus: CampusChoice
    @State private var engine: CampusMap?
    @State private var showNavigation = false
    @State private var didLoad = false
    @State private var drawings: [String: CampusMapCanvas.Drawing] = [:]
    @State private var placeGroups: [String: [CampusMapPlaceGroup]] = [:]
    @State private var placeBrowser: PlaceBrowser?
    @State private var query = ""
    @State private var choosingStart = false
    @State private var showPreviewOptions = false
    @FocusState private var searchFocused: Bool
    @State private var start: MapPlace?
    @State private var end: MapPlace?
    @State private var useLocation = false
    @State private var bike = false
    @State private var route: MapRoute?
    @State private var routeRequest: RouteRequest?
    @State private var message = ""
    @State private var offerWalking = false
    @State private var scale: CGFloat = 1
    @State private var mapOffset: CGSize = .zero
    @GestureState private var dragOffset: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    @State private var location = CampusMapLocation()

    init(preferredCampus: CampusChoice) {
        _campus = State(initialValue: preferredCampus)
    }

    private var data: MapCampus? {
        engine?.campuses.first { $0.id == (campus == .tangdaowan ? "tdw" : "gzk") }
    }

    private var isBrowsingPlaces: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var visiblePlaceGroups: [CampusMapPlaceGroup] {
        guard let data, let groups = placeGroups[data.id] else { return [] }
        guard choosingStart, let end else { return groups }
        return groups.compactMap { group in
            let choices = group.places.filter { $0.id != end.id }
            return choices.isEmpty ? nil : CampusMapPlaceGroup(category: group.category, places: choices)
        }
    }

    private var results: [MapPlace] {
        guard let data, let engine else { return [] }
        let places: [MapPlace]
        if isBrowsingPlaces {
            let suggested = campus == .tangdaowan ? ["library", "south-building", "south-gate"] : ["teach", "learning", "west-food"]
            places = suggested.compactMap { id in data.places.first { $0.id == id && $0.point != nil } }
        } else {
            places = engine.search(campus: data.id, query: query)
        }
        return places.filter { !choosingStart || $0.id != end?.id }
    }

    var body: some View {
        GeometryReader { geometry in
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("校区", selection: $campus) {
                        ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: campus) { _, _ in resetCampus() }
                    if let data {
                        if geometry.size.width >= 820 && !textSize.isAccessibilitySize {
                            HStack(alignment: .top, spacing: 16) {
                                mapCard(data, height: 420)
                                searchCard(data).frame(width: min(380, geometry.size.width * 0.40))
                            }
                        } else {
                            searchCard(data)
                            mapCard(data, height: 320)
                        }
                    } else if didLoad {
                        StatePanel(title: "地图数据无法读取", detail: "请更新或重新安装应用。", icon: "map")
                    } else {
                        BusyPanel(title: "正在载入离线地图")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("校园地图")
        .task { await load() }
        .task(id: routeRequest?.id) {
            if let routeRequest { await plan(routeRequest) }
        }
        .sheet(item: $placeBrowser) { request in
            browsePlaces(request)
        }
        .fullScreenCover(isPresented: $showNavigation) {
            if let engine, let data, let drawing = drawings[data.id], let end {
                CampusNavigationView(engine: engine, campus: data, destination: end, bike: bike, drawing: drawing)
            }
        }
        .onDisappear {
            location.cancel()
            routeRequest = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { location.cancel() }
        }
    }

    private func mapCard(_ data: MapCampus, height: CGFloat) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                if let drawing = drawings[data.id] {
                    CampusMapCanvas(drawing: drawing, viewport: CampusMapViewport(campus: data, fitting: route?.points ?? [end?.point].compactMap { $0 }),
                                    route: route, start: start, end: end,
                                    location: useLocation ? location.point : nil,
                                    scale: min(8, max(1, scale * magnification)),
                                    offset: CGSize(width: mapOffset.width + dragOffset.width,
                                                   height: mapOffset.height + dragOffset.height))
                        .frame(height: height)
                        .gesture(DragGesture()
                            .updating($dragOffset) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                mapOffset.width += value.translation.width
                                mapOffset.height += value.translation.height
                            }, including: scale > 1 || end != nil ? .gesture : .none)
                        .simultaneousGesture(MagnifyGesture()
                            .updating($magnification) { value, state, _ in state = value.magnification }
                            .onEnded { value in setScale(scale * value.magnification) })
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                HStack {
                    Button("缩小") { setScale(scale / 1.5) }.disabled(scale <= 1)
                    Button("放大") { setScale(scale * 1.5) }.disabled(scale >= 8)
                    Button("重置地图") { setScale(1) }.disabled(scale <= 1 && mapOffset == .zero)
                }
                .buttonStyle(.bordered)
                Text("© OpenStreetMap contributors · ODbL 1.0").font(.caption)
                Link("地图数据来源与许可", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    .font(.caption)
                Text("离线地图；道路、楼门及现场通行情况仍需核实。古镇口西区路网不足。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func searchCard(_ data: MapCampus) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                if let end {
                    HStack(alignment: .firstTextBaseline) {
                        Label(end.name, systemImage: "mappin.circle.fill")
                            .font(.title3.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("更换") {
                            endSelection(nil)
                        }
                        .accessibilityLabel("更换目的地")
                    }
                }
                if end == nil || choosingStart {
                    placeSearch
                }
                if end != nil && !choosingStart {
                    Picker("出行方式", selection: $bike) {
                        Text("步行").tag(false)
                        Text("骑行").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: bike) { _, _ in
                        if routeRequest != nil || route != nil || offerWalking { calculate(data) }
                        else { clearRoute() }
                    }
                    Button {
                        location.cancel()
                        showNavigation = true
                    } label: {
                        Label("开始导航", systemImage: "location.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("campusMap.startNavigation")
                    DisclosureGroup("手动预览路线", isExpanded: $showPreviewOptions) {
                        previewOptions(data)
                    }
                }
            }
        }
    }

    private var placeSearch: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(choosingStart ? "搜索起点" : "搜索目的地", text: $query,
                          prompt: Text(choosingStart ? "输入楼名或地标" : "搜索目的地，如图书馆、南门"))
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                    .accessibilityIdentifier("campusMap.search")
                if choosingStart {
                    Button("取消") {
                        choosingStart = false
                        query = ""
                        searchFocused = false
                    }
                }
            }
            if isBrowsingPlaces && !visiblePlaceGroups.isEmpty {
                browseCategories
            }
            let matches = results
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(matches, id: \.id) { place in
                    placeRow(place)
                }
            }
            if matches.isEmpty && !isBrowsingPlaces {
                Text("没有找到地点。试试其他楼名或切换校区。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var browseCategories: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("按类别浏览")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("全部地点") { openPlaceBrowser() }
                    .accessibilityIdentifier("campusMap.allPlaces")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: categoryWidth), spacing: 8)], spacing: 8) {
                ForEach(visiblePlaceGroups) { group in
                    PocketChip(title: group.category.title, selected: false, expands: true) {
                        openPlaceBrowser(category: group.category)
                    }
                }
            }
            if !results.isEmpty {
                Text("常用地点")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 4)
            }
        }
    }

    private func openPlaceBrowser(category: CampusMapPlaceGroup.Category? = nil) {
        searchFocused = false
        placeBrowser = PlaceBrowser(category: category)
    }

    private func browsePlaces(_ request: PlaceBrowser) -> some View {
        let groups = visiblePlaceGroups.filter { request.category == nil || $0.category == request.category }
        return NavigationStack {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.places, id: \.id) { place in
                            placeRow(place)
                        }
                    } header: {
                        if request.category == nil {
                            Text(group.category.title)
                        }
                    }
                }
            }
            .navigationTitle(request.category?.title ?? "全部地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { placeBrowser = nil }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func placeRow(_ place: MapPlace) -> some View {
        Button {
            selectPlace(place)
        } label: {
            HStack {
                Label(place.name, systemImage: "mappin")
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectPlace(_ place: MapPlace) {
        placeBrowser = nil
        if choosingStart {
            location.cancel()
            start = place
            useLocation = false
            choosingStart = false
            query = ""
            searchFocused = false
            clearRoute()
        } else {
            endSelection(place)
        }
    }

    private func previewOptions(_ data: MapCampus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("起点：\(useLocation ? "当前位置" : start?.name ?? "手动选择")") {
                choosingStart = true
            }
            Button("使用当前位置作为起点") {
                useLocation = true
                start = nil
                clearRoute()
                location.request()
            }
            if useLocation && !location.message.isEmpty { Text(location.message).font(.caption) }
            Button("预览路线") { calculate(data) }
                .buttonStyle(.bordered).disabled(start == nil && !useLocation)
            if !message.isEmpty { Text(message).font(.footnote) }
            if offerWalking {
                Button("改为步行") { bike = false }.buttonStyle(.bordered)
            }
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func endSelection(_ place: MapPlace?) {
        end = place
        query = ""
        searchFocused = false
        setScale(1)
        clearRoute()
    }

    private func clearRoute() {
        routeRequest = nil
        route = nil
        message = ""
        offerWalking = false
    }

    private func setScale(_ next: CGFloat) {
        scale = min(8, max(1, next))
        if scale == 1 { mapOffset = .zero }
    }

    private func resetCampus() {
        location.cancel()
        start = nil
        end = nil
        useLocation = false
        choosingStart = false
        showPreviewOptions = false
        placeBrowser = nil
        query = ""
        searchFocused = false
        setScale(1)
        clearRoute()
    }

    private func load() async {
        guard !didLoad else { return }
        let load = Task.detached(priority: .userInitiated) {
            guard let url = Bundle.main.url(forResource: "campus_map", withExtension: "json", subdirectory: "CampusMapResources"),
                  let data = try? Data(contentsOf: url) else { return nil as CampusMap? }
            return try? CampusMap(data: data)
        }
        let result = await load.value
        guard !Task.isCancelled else { return }
        engine = result
        if let result {
            drawings = Dictionary(uniqueKeysWithValues: result.campuses.map {
                ($0.id, CampusMapCanvas.Drawing($0))
            })
            placeGroups = Dictionary(uniqueKeysWithValues: result.campuses.map {
                ($0.id, CampusMapPlaceGroup.make(from: $0.places))
            })
        }
        didLoad = true
    }

    private struct RouteRequest: Sendable {
        let id = UUID()
        let campus: String
        let start: String?
        let point: MapPoint?
        let end: String
        let bike: Bool
    }

    private func calculate(_ data: MapCampus) {
        clearRoute()
        guard engine != nil, let end else { message = "请选择起点和终点。"; return }
        if !useLocation && start?.id == end.id { message = "请分别选择不同的起点和终点。"; return }
        let origin = useLocation ? location.point.map { MapPoint(lon: $0.longitude, lat: $0.latitude) } : nil
        guard origin != nil || (!useLocation && start != nil) else {
            message = useLocation ? "当前位置已过期或尚未获取，请重新定位。" : "请选择起点，或先获取当前位置。"
            return
        }
        routeRequest = RouteRequest(campus: data.id, start: useLocation ? nil : start?.id,
                                    point: origin, end: end.id, bike: bike)
        message = "正在规划路线…"
    }

    private func plan(_ request: RouteRequest) async {
        guard let engine else { return }
        let computation = Task.detached(priority: .userInitiated) {
            try engine.routePlaces(campus: request.campus, startPlaceId: request.start, startPoint: request.point,
                                   endPlaceId: request.end, bike: request.bike)
        }
        let result = await withTaskCancellationHandler {
            await computation.result
        } onCancel: {
            computation.cancel()
        }
        guard !Task.isCancelled, routeRequest?.id == request.id else { return }
        routeRequest = nil
        route = try? result.get()
        if let route {
            setScale(1)
            message = "路线约 \(Int(route.meters)) 米，\(Int(ceil(route.seconds / 60))) 分钟。"
            if let entrance = route.destinationEntrance { message += " 终点：\(entrance)。" }
            if route.bikeFromIndex > 0 { message += " 请步行至蓝色上车点。" }
            if route.walkFromIndex >= 0 { message += " 请在橙色标记处下车步行。" }
            message += " 路线从已有道路开始，现场请留意通行条件。"
        } else if case .failure(let error) = result, error as? PocketIssue == .invalidInput {
            message = "当前起点或终点不在已录入的校区范围内，请重新选择。"
        } else {
            if case .failure(let error) = result { offerWalking = request.bike && error as? PocketIssue == .cacheMissing }
            message = offerWalking ? "没有可用的骑行路线，可以尝试步行。" : "附近缺少可连接的路线，请试一个附近的地点。"
        }
    }
}
