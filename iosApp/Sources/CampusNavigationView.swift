import SwiftUI

@MainActor
struct CampusNavigationView: View {
    private struct Camera {
        let viewport: CampusMapViewport
        let heading: Double
        let offset: CGSize
        let padding: CGSize
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: CampusNavigationSession
    @State private var northUp = false
    @State private var overview = false
    @State private var frozenCamera: Camera?
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    private let drawing: CampusMapCanvas.Drawing

    init(engine: CampusMap, campus: MapCampus, destination: MapPlace, bike: Bool, drawing: CampusMapCanvas.Drawing) {
        _session = State(initialValue: CampusNavigationSession(engine: engine, campus: campus, destination: destination, bike: bike))
        self.drawing = drawing
    }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 640
            let camera = frozenCamera ?? automaticCamera(size: geometry.size, wide: wide)
            ZStack {
                map(camera).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 12) {
                    TimelineView(.periodic(from: .now, by: 3)) { timeline in
                        guidance(at: timeline.date)
                    }
                    .frame(maxWidth: wide ? 370 : .infinity, alignment: .leading)
                    Spacer(minLength: 4)
                    if wide {
                        HStack(alignment: .bottom) {
                            footer.frame(maxWidth: 370)
                            Spacer()
                            controls(heading: camera.heading)
                        }
                    } else {
                        controls(heading: camera.heading).frame(maxWidth: .infinity, alignment: .trailing)
                        footer
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .background {
            CampusHeadingOrientation { session.setHeadingOffset($0) }
        }
        .onAppear { if scenePhase == .active { session.start() } }
        .onDisappear { session.pause() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.start() }
            if phase == .background { session.pause() }
        }
    }

    private func automaticCamera(size: CGSize, wide: Bool) -> Camera {
        let point = session.fix.map { MapPoint(lon: $0.coordinate.longitude, lat: $0.coordinate.latitude) }
        if !overview, let point {
            return Camera(viewport: CampusMapViewport(campus: session.campus, fitting: [point]),
                          heading: northUp ? 0 : session.bearing ?? 0,
                          offset: CGSize(width: wide ? size.width * 0.12 : 0, height: wide ? 0 : 42),
                          padding: CGSize(width: 26, height: 26))
        }
        let points = session.route?.points ?? [session.destination.point].compactMap { $0 }
        return Camera(viewport: CampusMapViewport(campus: session.campus, fitting: points),
                      heading: 0,
                      offset: CGSize(width: wide ? size.width * 0.10 : 0, height: 0),
                      padding: CGSize(width: wide ? size.width * 0.20 : 40, height: min(size.height * 0.22, 150)))
    }

    private func map(_ camera: Camera) -> some View {
        CampusMapCanvas(drawing: drawing, viewport: camera.viewport, route: session.route, start: nil,
                        end: session.destination, location: session.fix?.coordinate,
                        scale: min(5, max(0.65, scale * magnification)),
                        offset: CGSize(width: camera.offset.width + offset.width + drag.width,
                                       height: camera.offset.height + offset.height + drag.height),
                        heading: camera.heading, bearing: session.bearing, padding: camera.padding)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in state = value.translation }
                .onChanged { _ in
                    if frozenCamera == nil { frozenCamera = camera }
                }
                .onEnded { value in
                    offset.width += value.translation.width
                    offset.height += value.translation.height
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($magnification) { value, state, _ in state = value.magnification }
                .onEnded { value in scale = min(5, max(0.65, scale * value.magnification)) })
    }

    private func guidance(at date: Date) -> some View {
        let isStale = session.fix.map { date.timeIntervalSince($0.timestamp) > 15 } ?? false
        let instruction = instruction(isStale: isStale)
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: instruction.symbol)
                .font(.system(.title, weight: .semibold))
                .frame(width: 48, height: 48)
                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(instruction.title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                if let detail = instruction.detail {
                    Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.86))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .foregroundStyle(.white)
        .background(Color(red: 0.05, green: 0.22, blue: 0.36), in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("campusNavigation.guidance")
    }

    private func instruction(isStale: Bool) -> (title: String, detail: String?, symbol: String) {
        if isStale && session.phase != .arrived && session.phase != .permissionDenied {
            return ("正在重新定位", "信号较弱，请到空旷处。", "location")
        }
        switch session.phase {
        case .locating:
            return ("正在获取位置", "定位后将从你身边的道路出发。", "location")
        case .permissionDenied:
            return ("需要位置权限", "请在系统设置中允许使用位置。", "location.slash")
        case .precisionRequired:
            return ("需要精确位置", "请在系统设置中开启精确位置。", "location.slash")
        case .joiningRoute:
            return ("前往路线起点", "请沿可通行的道路接入地图上的路线。", "arrow.up")
        case .offRoute:
            return ("已偏离路线", "靠近校园道路后将重新规划。", "arrow.clockwise")
        case .arrived:
            return ("已到达附近", session.route?.destinationEntrance ?? session.destination.name, "checkmark")
        case .unavailable(let cause):
            return ("暂时无法规划", cause, "exclamationmark")
        case .guiding:
            guard let step = session.step else { return ("沿路线前行", session.destination.name, "arrow.up") }
            let meters = Int(step.distance.rounded())
            let title: String
            switch step.action {
            case .straight: title = "沿路线直行 \(meters) 米"
            default: title = meters >= 10 ? "\(meters) 米后\(step.action.title)" : step.action.title
            }
            return (title, nil, step.action.symbol)
        }
    }

    private func controls(heading: Double) -> some View {
        VStack(spacing: 8) {
            Button {
                northUp.toggle()
                recenter()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "location.north.fill")
                        .rotationEffect(.degrees(-heading))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.red)
                    Text("北").font(.caption2.weight(.semibold))
                }
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(northUp ? "切换朝向跟随" : "切换正北朝上")
            .accessibilityIdentifier("campusNavigation.compass")
            cameraButton(overview ? "返回跟随" : "查看全程", icon: overview ? "location" : "map") {
                if overview {
                    recenter()
                } else {
                    recenter()
                    overview = true
                }
            }
            .accessibilityIdentifier("campusNavigation.overview")
            cameraButton("回到当前位置", icon: frozenCamera == nil && !overview ? "location.fill" : "location") {
                recenter()
            }
            .accessibilityIdentifier("campusNavigation.recenter")
        }
        .buttonStyle(.plain)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
    }

    private func cameraButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .frame(width: 48, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if let minutes = session.minutesRemaining, let remaining = session.remaining, session.phase != .arrived {
                        Text("约 \(minutes) 分钟 · \(Int(remaining.rounded())) 米")
                            .font(.headline.monospacedDigit())
                            .accessibilityLabel("剩余约 \(minutes) 分钟，\(Int(remaining.rounded())) 米")
                    }
                    Label(session.destination.name, systemImage: session.bike ? "bicycle" : "figure.walk")
                        .font(.subheadline.weight(.medium))
                    if let entrance = session.route?.destinationEntrance {
                        Text(entrance).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Button(session.phase == .arrived ? "完成" : "结束") { dismiss() }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(session.phase == .arrived ? "完成导航" : "结束导航")
            }
            switch session.phase {
            case .permissionDenied, .precisionRequired:
                Button("打开设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.borderedProminent)
            case .offRoute, .unavailable:
                Button("重算路线") { session.retry() }
                    .buttonStyle(.bordered)
            default:
                EmptyView()
            }
            Link("© OpenStreetMap contributors · ODbL 1.0", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private func recenter() {
        overview = false
        frozenCamera = nil
        offset = .zero
        scale = 1
    }
}

private struct CampusHeadingOrientation: UIViewRepresentable {
    let onOrientation: (Double) -> Void

    func makeUIView(context: Context) -> OrientationView {
        let view = OrientationView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: OrientationView, context: Context) {
        view.onOrientation = onOrientation
    }

    final class OrientationView: UIView {
        var onOrientation: ((Double) -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let scene = window?.windowScene else { return }
            let orientation: UIInterfaceOrientation
            if #available(iOS 26.0, *) {
                orientation = scene.effectiveGeometry.interfaceOrientation
            } else {
                orientation = scene.interfaceOrientation
            }
            let degrees: Double = switch orientation {
            case .landscapeLeft: -90
            case .landscapeRight: 90
            case .portraitUpsideDown: 180
            default: 0
            }
            DispatchQueue.main.async { [weak self] in self?.onOrientation?(degrees) }
        }
    }
}
