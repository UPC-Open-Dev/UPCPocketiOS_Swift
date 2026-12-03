import SwiftUI
import UIKit

struct LibraryView: View {
    let model: LibraryModel
    @State private var mode: Mode = .book
    @State private var seatMode: SeatMode = .number
    @State private var search = ""
    @State private var showLogin = false
    @State private var showSignOut = false
    @State private var confirmation: LibraryWrite?

    private enum Mode: String, CaseIterable {
        case book = "选座预约"
        case reservations = "我的预约"
    }

    private enum SeatMode: String, CaseIterable {
        case number = "按座号"
        case layout = "按布局"
    }

    var body: some View {
        Group {
            if !model.enabled {
                ContentUnavailableView("图书馆座位预约", systemImage: "books.vertical",
                                       description: Text("此版本尚未开放校园图书馆预约。"))
            } else if model.user == nil {
                signIn
            } else {
                content
            }
        }
        .navigationTitle("图书馆座位预约")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.user != nil || model.rememberedAccount != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right") { showSignOut = true }
                        .disabled(model.isWriting || model.isSigningIn)
                }
            }
        }
        .task { if model.user == nil { await model.restore() } }
        .task(id: model.user?.id) {
            guard model.user != nil else { return }
            if model.filters == nil { await model.loadFilters() }
            if mode == .reservations { await model.refreshReservations() }
        }
        .task(id: mode) {
            if mode == .reservations { await model.refreshReservations() }
        }
        .sheet(isPresented: $showLogin) { LibraryLoginView(model: model) }
        .confirmationDialog("退出图书馆登录？", isPresented: $showSignOut, titleVisibility: .visible) {
            Button("退出并清除本机登录", role: .destructive) { model.signOut() }
            Button("取消", role: .cancel) {}
        }
        .alert(confirmationTitle, isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { action in
            switch action {
            case .reserve:
                Button("确认预约") { submit(action) }
            case .cancel:
                Button("确认取消预约", role: .destructive) { submit(action) }
            }
            Button("返回", role: .cancel) {}
        } message: { action in
            Text(action.summary)
        }
    }

    private var signIn: some View {
        PageScroll(maxWidth: 600) {
            VStack(alignment: .leading, spacing: 14) {
                StatePanel(title: "唐岛湾图书馆", detail: "登录后可选座、预约和管理本人预约。", icon: "books.vertical")
                if model.isSigningIn {
                    ProgressView("正在验证本机保存的登录")
                } else {
                    if let account = model.rememberedAccount { Text("本机账号：\(account.username)").font(.subheadline) }
                    if let error = model.error { Text(error).font(.subheadline).foregroundStyle(.secondary) }
                    Button("校园登录", systemImage: "person.crop.circle") { showLogin = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var isIPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var content: some View {
        GeometryReader { viewport in
            ScrollViewReader { scroll in
                libraryList(viewportHeight: viewport.size.height)
                    .onChange(of: seatMode) { _, newMode in
                        if newMode == .layout { scroll.scrollTo("librarySeatMapRow", anchor: .center) }
                    }
                    .onChange(of: viewport.size) { _, _ in
                        if isIPad && mode == .book && seatMode == .layout {
                            scroll.scrollTo("librarySeatMapRow", anchor: .center)
                        }
                    }
            }
        }
    }

    private func libraryList(viewportHeight: CGFloat) -> some View {
        List {
            Section {
                Picker("图书馆", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if let user = model.user { LabeledContent("当前登录", value: user.name) }
            }
            if model.isWriting { Section { ProgressView("正在处理预约") } }
            if let message = model.feedback { Section { Text(message) } }
            switch mode {
            case .book: bookingSections(viewportHeight: viewportHeight)
            case .reservations:
                reservationSection
                historySection
            }
        }
        .refreshable {
            if mode == .reservations {
                await model.refreshReservations()
            } else if let room = model.room {
                await model.selectRoom(room)
            } else {
                await model.loadFilters()
            }
        }
    }

    @ViewBuilder
    private func bookingSections(viewportHeight: CGFloat) -> some View {
        Section("馆区与房间") {
            if let filters = model.filters {
                Picker("馆区", selection: Binding(
                    get: { model.building?.id ?? "" },
                    set: { id in Task { await model.selectBuilding(id) } }
                )) {
                    ForEach(filters.buildings) { Text($0.name).tag($0.id) }
                }
                Picker("预约日期", selection: Binding(
                    get: { model.date ?? "" },
                    set: { date in Task { await model.selectDate(date) } }
                )) {
                    ForEach(filters.dates, id: \.self) { Text($0).tag($0) }
                }
                if let rooms = model.rooms, !rooms.isEmpty {
                    Picker("房间", selection: Binding(
                        get: { model.room?.id ?? "" },
                        set: { id in if let room = rooms.first(where: { $0.id == id }) { Task { await model.selectRoom(room) } } }
                    )) {
                        Text("请选择").tag("")
                        ForEach(rooms) { room in
                            Text(room.floor.map { "\($0) 层 · \(room.name)" } ?? room.name).tag(room.id)
                        }
                    }
                } else if model.rooms?.isEmpty == true {
                    Text("该馆区当天没有可选房间。").foregroundStyle(.secondary)
                }
            }
            if let error = model.error {
                Text(error).foregroundStyle(.secondary)
                Button("重试") { Task { await retrySelection() } }
            }
            if model.isLoading { ProgressView("正在读取学校数据") }
        }
        .disabled(model.isWriting)
        if let layout = model.layout {
            Section("选座") {
                Picker("选座方式", selection: $seatMode) {
                    ForEach(SeatMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if seatMode == .number {
                    TextField("搜索座位号", text: $search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    let matches = matchingSeats(layout.seats)
                    if matches.isEmpty { Text("没有匹配的座位。").foregroundStyle(.secondary) }
                    ForEach(matches) { seat in
                        Button { select(seat) } label: {
                            LabeledContent(seat.name, value: seat.id == model.seat?.id ? "已选" : seat.statusLabel)
                        }
                        .accessibilityLabel(seat.name)
                        .accessibilityValue(seat.id == model.seat?.id ? "已选" : seat.statusLabel)
                        .accessibilityAddTraits(seat.id == model.seat?.id ? .isSelected : [])
                        .disabled(!seat.selectable)
                    }
                } else {
                    LibrarySeatMap(layout: layout, selected: model.seat, select: select)
                        .frame(height: max(0, viewportHeight - (isIPad ? 64 : 24)))
                        .id(model.room?.id)
                        .id("librarySeatMapRow")
                }
            }
            .disabled(model.isWriting)
        }
        if let seat = model.seat {
            Section("预约时段") {
                LabeledContent("已选座位", value: seat.name)
                if model.startTimes.isEmpty && !model.isLoading { Text("学校暂无可选开始时间。").foregroundStyle(.secondary) }
                timeMenu("开始时间", selection: model.start, options: model.startTimes) { time in
                    Task { await model.chooseStart(time) }
                }
                if model.start != nil {
                    if model.endTimes.isEmpty && !model.isLoading { Text("学校暂无可选结束时间。").foregroundStyle(.secondary) }
                    timeMenu("结束时间", selection: model.end, options: model.endTimes) { model.chooseEnd($0) }
                }
                Button("确认预约…", systemImage: "calendar.badge.plus") {
                    if let booking = model.booking { confirmation = .reserve(booking) }
                }
                .disabled(model.booking == nil || model.isLoading || model.isWriting || model.isBookingAwaitingVerification)
                if model.isBookingAwaitingVerification {
                    Button("前往「我的预约」核对") { mode = .reservations }
                }
            }
            .disabled(model.isWriting)
        }
    }

    private var reservationSection: some View {
        Section("当前预约") {
            if model.isLoadingReservations || (model.isLoadingHistory && model.history == nil) {
                ProgressView("正在读取我的预约")
            }
            if let error = model.reservationError { Text(error).foregroundStyle(.secondary) }
            if let conflict = model.reservationConflict {
                Label(conflict, systemImage: "exclamationmark.circle")
            }
            let list = model.activeReservations
            if list.isEmpty && model.reservationConflict == nil && model.reservationError == nil
                && !model.isLoadingReservations && !model.isLoadingHistory {
                Text("暂无进行中的预约。").foregroundStyle(.secondary)
            }
            let confirmedID = model.confirmedReservation?.id
            let ordered = list.filter { $0.id == confirmedID } + list.filter { $0.id != confirmedID }
            ForEach(ordered) { reservation in
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent(reservation.location, value: reservation.statusLabel)
                    Text("\(reservation.date) · \(reservation.begin)–\(reservation.end)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if reservation.cancellable {
                        Button("取消预约…", role: .destructive) { confirmation = .cancel(reservation) }
                            .disabled(model.isWriting)
                    }
                }
            }
            Button("刷新我的预约", systemImage: "arrow.clockwise") {
                Task { await model.refreshReservations() }
            }
            .disabled(model.isLoadingReservations || model.isWriting)
        }
    }

    private var historySection: some View {
        Section("历史预约") {
            if model.isLoadingHistory && model.history == nil {
                ProgressView("正在读取预约记录")
            }
            let past = model.pastReservations
            if let history = model.history {
                if past.isEmpty {
                    Text(history.isEmpty ? "暂无预约记录。" : "暂无已结束的预约。")
                        .foregroundStyle(.secondary)
                }
                ForEach(past) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(item.location, value: item.statusLabel)
                        Text("\(item.date) · \(item.begin)–\(item.end)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = model.historyError { Text(error).foregroundStyle(.secondary) }
                if model.isLoadingHistory {
                    ProgressView("正在读取历史预约")
                } else if model.canLoadMoreHistory {
                    Button("加载更多") {
                        Task { await model.loadHistory() }
                    }
                    .disabled(model.isWriting)
                }
            } else {
                if let error = model.historyError {
                    Text(error).foregroundStyle(.secondary)
                    Button("重新读取预约记录") {
                        Task { await model.refreshReservations() }
                    }
                    .disabled(model.isWriting)
                }
            }
        }
    }

    private var confirmationTitle: String {
        if case .cancel = confirmation { return "取消这笔预约？" }
        return "提交座位预约？"
    }

    private func submit(_ action: LibraryWrite) {
        Task {
            async let result: Void = model.perform(action)
            mode = .reservations
            await result
        }
    }

    private func select(_ seat: LibrarySeat) {
        Task { await model.selectSeat(seat) }
    }

    private func matchingSeats(_ seats: [LibrarySeat]) -> [LibrarySeat] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return seats.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func retrySelection() async {
        if let seat = model.seat {
            if let start = model.start { await model.chooseStart(start) } else { await model.selectSeat(seat) }
        } else if let room = model.room {
            await model.selectRoom(room)
        } else if model.filters == nil {
            await model.loadFilters()
        } else {
            await model.loadRooms()
        }
    }

    private func timeMenu(_ label: String, selection: LibraryTime?, options: [LibraryTime],
                          select: @escaping (LibraryTime) -> Void) -> some View {
        Menu {
            ForEach(options) { option in Button(option.label) { select(option) } }
        } label: {
            LabeledContent(label, value: selection?.label ?? "请选择")
        }
        .disabled(options.isEmpty || model.isLoading)
    }
}

private struct LibrarySeatMap: View {
    @Environment(\.appearance) private var appearance
    let layout: LibraryLayout
    let selected: LibrarySeat?
    let select: (LibrarySeat) -> Void
    private let labelLength: Int

    @State private var zoom: CGFloat?
    @State private var centerOffset: CGSize = .zero
    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var drag: CGSize = .zero
    @ScaledMetric(relativeTo: .caption) private var preferredLabelSize = 12.0

    init(layout: LibraryLayout, selected: LibrarySeat?, select: @escaping (LibrarySeat) -> Void) {
        self.layout = layout
        self.selected = selected
        self.select = select
        labelLength = layout.seats.reduce(1) { max($0, $1.name.count) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let selected {
                    Text("已选 \(selected.name)").font(.subheadline.weight(.semibold))
                }
                Spacer()
                Button("放大座号", systemImage: "plus.magnifyingglass") { reset(to: nil) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                Button("适应窗口", systemImage: "arrow.up.left.and.arrow.down.right") { reset(to: 1) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            GeometryReader { viewport in
                map(in: viewport.size)
                    .onChange(of: viewport.size) { _, _ in reset(to: nil) }
            }
        }
    }

    private func map(in viewport: CGSize) -> some View {
        let geometry = LibrarySeatMapGeometry(layout: layout, viewport: viewport)
        let base = zoom ?? geometry.readableZoom(labelLength: labelLength)
        let scale = geometry.clampZoom(base * (pinch?.magnification ?? 1))
        let origin = zoom == nil && base > 1
            ? geometry.clampOffset(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), zoom: base)
            : centerOffset
        let mapOffset = offset(in: geometry, from: base, origin: origin, to: scale,
                               anchor: pinch?.startAnchor ?? .center, drag: drag)
        let cell = geometry.fitCell * scale
        return ZStack {
            ForEach(layout.seats) { seat in
                let point = geometry.position(of: seat, zoom: scale, offset: mapOffset)
                seatButton(seat, cell: cell)
                    .position(point)
            }
        }
        .frame(width: viewport.width, height: viewport.height)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .clipped()
        .simultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { value in
                    let scale = geometry.clampZoom(base * value.magnification)
                    centerOffset = offset(in: geometry, from: base, origin: origin, to: scale,
                                          anchor: value.startAnchor, drag: .zero)
                    zoom = scale
                }
        )
        .highPriorityGesture(
            DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in
                    centerOffset = offset(in: geometry, from: base, origin: origin, to: base,
                                          anchor: .center, drag: value.translation)
                    zoom = base
                },
            including: base > 1 ? .all : .none
        )
    }

    private func seatButton(_ seat: LibrarySeat, cell: CGFloat) -> some View {
        let isSelected = seat.id == selected?.id
        let inset = min(4, cell * 0.12)
        let side = max(0, cell - inset)
        let labelSize = min(preferredLabelSize, side / CGFloat(max(2, seat.name.count)) / 0.68)
        let color: Color = isSelected ? appearance.accent.color
            : seat.selectable ? appearance.accent.color.opacity(0.28) : Color.secondary.opacity(0.24)
        return Button { select(seat) } label: {
            RoundedRectangle(cornerRadius: min(6, side * 0.18))
                .fill(color)
                .overlay {
                    Text(seat.name)
                        .font(.system(size: max(1, labelSize), weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(isSelected ? .white : .primary)
                        .padding(.horizontal, 1)
                        .accessibilityHidden(true)
                }
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!seat.selectable)
        .accessibilityLabel("\(seat.name)，\(seat.statusLabel)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func offset(in geometry: LibrarySeatMapGeometry, from base: CGFloat, origin: CGSize,
                        to scale: CGFloat, anchor: UnitPoint, drag: CGSize) -> CGSize {
        let ratio = scale / base
        let anchorX = (anchor.x - 0.5) * geometry.viewport.width
        let anchorY = (anchor.y - 0.5) * geometry.viewport.height
        return geometry.clampOffset(CGSize(
            width: anchorX + (origin.width - anchorX) * ratio + drag.width,
            height: anchorY + (origin.height - anchorY) * ratio + drag.height
        ), zoom: scale)
    }

    private func reset(to scale: CGFloat?) {
        zoom = scale
        centerOffset = .zero
    }
}

struct LibrarySeatMapGeometry {
    let viewport: CGSize
    let rows: CGFloat
    let columns: CGFloat
    let fitCell: CGFloat

    init(layout: LibraryLayout, viewport: CGSize) {
        self.viewport = viewport
        rows = CGFloat(layout.rows + 1)
        columns = CGFloat(layout.columns + 1)
        fitCell = min(max(0, viewport.width - 12) / columns, max(0, viewport.height - 12) / rows)
    }

    func readableZoom(labelLength: Int) -> CGFloat {
        let labelCell = max(24, CGFloat(labelLength) * 7 + 5)
        return clampZoom(labelCell / max(fitCell, 0.1))
    }

    func clampZoom(_ zoom: CGFloat) -> CGFloat {
        min(max(1, zoom), max(4, 80 / max(fitCell, 0.1)))
    }

    func clampOffset(_ offset: CGSize, zoom: CGFloat) -> CGSize {
        let cell = fitCell * zoom
        let x = max(0, (columns * cell + 12 - viewport.width) / 2)
        let y = max(0, (rows * cell + 12 - viewport.height) / 2)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
    }

    func position(of seat: LibrarySeat, zoom: CGFloat, offset: CGSize) -> CGPoint {
        let cell = fitCell * zoom
        return CGPoint(x: viewport.width / 2 + offset.width + (CGFloat(seat.column) + 0.5 - columns / 2) * cell,
                       y: viewport.height / 2 + offset.height + (CGFloat(seat.row) + 0.5 - rows / 2) * cell)
    }
}

#if OFFLINE_UI_TESTING && targetEnvironment(simulator)
struct LibraryMapTestFixture: View {
    @State private var model = LibraryModel(enabled: true, repository: LibraryRepository(enabled: true) { request in
        guard let url = request.url else { throw LibraryIssue.invalidResponse }
        let data: Any
        switch url.path {
        case "/rest/v2/user":
            data = ["id": "map-fixture", "username": "map-fixture", "name": "合成测试"]
        case "/rest/v2/free/filters":
            data = ["dates": ["2026-12-02"], "buildings": [[1, "测试馆区"]]]
        case "/rest/v2/room/stats2/1/2026-12-02":
            data = [["roomId": 4, "room": "测试阅览室", "floor": 2]]
        case "/rest/v2/room/layoutByDate/4/2026-12-02":
            data = ["rows": 5, "cols": 9, "layout": [
                "0": ["id": 11, "name": "A01", "type": "seat", "enabled": true, "status": "FREE"],
                "2": ["id": 12, "name": "A02", "type": "seat", "enabled": true, "status": "FREE"],
                "2004": ["id": 14, "name": "C01", "type": "seat", "enabled": true, "status": "FREE"],
                "5009": ["id": 13, "name": "B01", "type": "seat", "enabled": true, "status": "FREE"]
            ]]
        case "/rest/v2/startTimesForSeat/11/2026-12-02":
            data = ["startTimes": [["id": 480, "value": "08:00"]]]
        default:
            throw LibraryIssue.invalidResponse
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { throw LibraryIssue.invalidResponse }
        let bytes = try JSONSerialization.data(withJSONObject: ["status": "success", "data": data])
        return (bytes, response)
    })
    @State private var ready = false

    var body: some View {
        NavigationStack {
            if ready {
                LibraryView(model: model)
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                try await model.signIn(token: "synthetic-map", alreadySeatToken: true, remember: false)
                await model.loadFilters()
                if let room = model.rooms?.first { await model.selectRoom(room) }
                ready = true
            } catch {
                return
            }
        }
    }
}
#endif
