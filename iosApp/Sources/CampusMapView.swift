import SwiftUI
import CoreLocation
import Observation

@MainActor
@Observable
private final class CampusMapLocation: NSObject, CLLocationManagerDelegate {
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
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var campus: CampusChoice
    @State private var engine: CampusMap?
    @State private var didLoad = false
    @State private var query = ""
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

    private var results: [MapPlace] {
        guard let data, let engine else { return [] }
        return Array(engine.search(campus: data.id, query: query).prefix(30))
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
                            mapCard(data, height: 285)
                            searchCard(data)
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
        .onDisappear { location.cancel(); routeRequest = nil }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { location.cancel() }
        }
    }

    private func mapCard(_ data: MapCampus, height: CGFloat) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                CampusMapCanvas(data: data, route: route, start: start, end: end,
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
                        }, including: scale > 1 ? .gesture : .none)
                    .simultaneousGesture(MagnifyGesture()
                        .updating($magnification) { value, state, _ in state = value.magnification }
                        .onEnded { value in setScale(scale * value.magnification) })
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack {
                    Button("缩小") { setScale(scale / 1.5) }.disabled(scale <= 1)
                    Button("放大") { setScale(scale * 1.5) }.disabled(scale >= 8)
                    Button("重置地图") { setScale(1) }.disabled(scale <= 1)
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
            VStack(alignment: .leading, spacing: 10) {
                TextField("搜索地点", text: $query, prompt: Text("如图书馆、教学楼、南门"))
                    .textFieldStyle(.roundedBorder)
                ForEach(results, id: \.id) { place in
                    HStack {
                        Text(place.name)
                        Spacer()
                        Button("起点") { location.cancel(); start = place; useLocation = false; clearRoute() }
                        Button("终点") { end = place; clearRoute() }
                    }.font(.subheadline)
                }
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && results.isEmpty {
                    Text("没有找到地点，请换个关键词。").foregroundStyle(.secondary)
                }
                Text("起点：\(useLocation ? "当前位置" : start?.name ?? "未选择")")
                Text("终点：\(end?.name ?? "未选择")")
                Button("使用当前位置作为起点") {
                    useLocation = true
                    start = nil
                    clearRoute()
                    location.request()
                }
                if useLocation && !location.message.isEmpty { Text(location.message).font(.caption) }
                Picker("出行方式", selection: $bike) {
                    Text("步行").tag(false)
                    Text("骑行").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: bike) { _, _ in clearRoute() }
                Button("预览路线") { calculate(data) }.buttonStyle(.borderedProminent)
                if !message.isEmpty { Text(message).font(.footnote) }
                if offerWalking {
                    Button("改为步行") { bike = false }.buttonStyle(.bordered)
                }
            }
        }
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
        query = ""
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

private struct CampusMapCanvas: View {
    let data: MapCampus
    let route: MapRoute?
    let start: MapPlace?
    let end: MapPlace?
    let location: CLLocationCoordinate2D?
    let scale: CGFloat
    let offset: CGSize

    var body: some View {
        Canvas { context, size in
            let centerLon = (data.west + data.east) / 2
            let centerLat = (data.south + data.north) / 2
            let longitudeScale = cos(centerLat * .pi / 180)
            let fit = min(size.width / ((data.east - data.west) * longitudeScale),
                          size.height / (data.north - data.south)) * 0.95 * scale
            func xy(_ point: MapPoint) -> CGPoint {
                CGPoint(x: size.width / 2 + offset.width + (point.lon - centerLon) * longitudeScale * fit,
                        y: size.height / 2 + offset.height - (point.lat - centerLat) * fit)
            }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.green.opacity(0.08)))
            for shape in data.geometry {
                let points = shape.points
                guard let first = points.first, points.count > 1 else { continue }
                var path = Path()
                path.move(to: xy(first))
                for point in points.dropFirst() { path.addLine(to: xy(point)) }
                if ["building", "area", "water"].contains(shape.kind) {
                    path.closeSubpath()
                    context.fill(path, with: .color(shape.kind == "building" ? .gray.opacity(0.35) : .green.opacity(0.12)))
                } else {
                    context.stroke(path, with: .color(.gray.opacity(0.55)), lineWidth: 1)
                }
            }
            if let route, route.points.count > 1 {
                let points = route.points.map(xy)
                let bikeStart = Int(route.bikeFromIndex)
                let walkStart = Int(route.walkFromIndex)
                if points.indices.contains(bikeStart) {
                    let bikeEnd = points.indices.contains(walkStart) ? walkStart : points.count - 1
                    stroke(points[...bikeStart], color: .orange, dash: [5, 4], context: context)
                    stroke(points[bikeStart...bikeEnd], color: .blue, context: context)
                    if bikeStart > 0 { dot(points[bikeStart], color: .blue, context: context) }
                    if points.indices.contains(walkStart) {
                        stroke(points[walkStart...], color: .orange, dash: [5, 4], context: context)
                        dot(points[walkStart], color: .orange, context: context)
                    }
                } else {
                    stroke(points[...], color: .teal, context: context)
                }
            }
            let locationPoint = location.map { MapPoint(lon: $0.longitude, lat: $0.latitude) }
            if let point = start?.point { dot(xy(point), color: .teal, context: context) }
            if let point = end?.point { dot(xy(point), color: .red, context: context) }
            if let point = locationPoint { dot(xy(point), color: .blue, context: context) }
        }
        .accessibilityLabel("校园离线地图，北方朝上")
    }

    private func stroke(_ points: ArraySlice<CGPoint>, color: Color, dash: [CGFloat] = [], context: GraphicsContext) {
        guard points.count > 1 else { return }
        var path = Path()
        path.addLines(Array(points))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: dash))
    }

    private func dot(_ point: CGPoint, color: Color, context: GraphicsContext) {
        let frame = CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)
        context.fill(Path(ellipseIn: frame), with: .color(color))
    }
}
