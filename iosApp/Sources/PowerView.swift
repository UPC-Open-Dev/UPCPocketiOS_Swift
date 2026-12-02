import SwiftUI

struct PowerView: View {
    @Bindable var model: PowerQueryModel
    let officialURL: URL
    @FocusState private var roomFocused: Bool

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                #if DEBUG || CAMPUS_POWER_PILOT
                queryCard
                if let error = model.error { messageCard(error, color: .red) }
                if let notice = model.persistenceNotice { messageCard(notice, color: .secondary) }
                if !model.persistenceAvailable {
                    messageCard("本机加密组件未启用：查询结果与输入不会保存。", color: .secondary)
                }
                resultCard
                candidateCard
                #else
                officialCard
                #endif
                guzhenkouCard
            }
        }
        .navigationTitle("唐岛湾电量")
        .task { await model.start() }
        .onChange(of: model.building) { _, _ in
            model.invalidate()
            model.scheduleInputSave()
        }
        .onChange(of: model.room) { _, _ in
            model.invalidate()
            model.scheduleInputSave()
        }
    }

    private var queryCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("宿舍剩余电量").font(.headline)
                Text("原生直查学校页面，只读、不充值。").font(.subheadline).foregroundStyle(.secondary)

                if model.loadingBuildings {
                    HStack {
                        Text("楼号")
                        Spacer()
                        ProgressView()
                    }
                } else if model.buildings.isEmpty {
                    Button("加载楼号列表") { Task { await model.loadBuildings() } }
                        .buttonStyle(.bordered)
                    if let failure = model.buildingsError {
                        Text(failure).font(.footnote).foregroundStyle(.red)
                    }
                } else {
                    Picker("楼号", selection: $model.building) {
                        Text("请选择").tag("")
                        // 上次保存的楼号可能已不在学校列表里：保留可见并提示重选。
                        if !model.building.isEmpty, !model.buildings.contains(model.building) {
                            Text(model.building).tag(model.building)
                        }
                        ForEach(model.buildings, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    Button("重新加载楼号") { Task { await model.loadBuildings() } }
                        .buttonStyle(.bordered)
                    if let warning = model.buildingWarning {
                        Text(warning).font(.footnote).foregroundStyle(.orange)
                    }
                    if let failure = model.buildingsError {
                        Text(failure).font(.footnote).foregroundStyle(.red)
                    }
                }

                TextField("房间号", text: $model.room)
                    .textFieldStyle(.roundedBorder)
                    .focused($roomFocused)
                    .submitLabel(.done)
                    .onSubmit { roomFocused = false }

                HStack {
                    Button {
                        roomFocused = false
                        model.query()
                    } label: {
                        Label(model.querying ? "正在查询…" : "查询剩余电量", systemImage: "bolt.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canQuery)

                    if !model.building.isEmpty || !model.room.isEmpty {
                        Button("清除记录", role: .destructive) { model.clear() }
                            .buttonStyle(.bordered)
                            .disabled(model.querying)
                    }
                }
                if model.querying { ProgressView() }

                Text("只发送楼号与房间号，不发送账号信息。结果与输入加密保存在本机。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var resultCard: some View {
        if let snapshot = model.snapshot,
           snapshot.matches(building: model.building, room: model.room) {
            PocketCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("最近一次结果").font(.headline)
                    Text("\(snapshot.kwh) 度")
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                    Text("\(snapshot.building) · \(snapshot.room)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("读取于 \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var candidateCard: some View {
        if !model.candidates.isEmpty {
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("该房间号对应多个房间，请选择").font(.headline)
                    ForEach(Array(model.candidates.enumerated()), id: \.element.id) { index, candidate in
                        Button {
                            model.selectCandidate(candidate)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.room).foregroundStyle(.primary)
                                    Text("\(candidate.building) · 编号 \(candidate.systemNo)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < model.candidates.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    private var officialCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("唐岛湾电费").font(.headline)
                Text("正式版暂不直接连接学校电费页面（证书已过期），请使用学校官方入口。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Link(destination: officialURL) {
                    Label("打开学校页面", systemImage: "arrow.up.right")
                }
            }
        }
    }

    private var guzhenkouCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("古镇口校区").font(.headline)
                Text("与唐岛湾是两套独立系统，楼号规则不同；该校证书已过期，App 不绕过证书校验，只提供官方入口。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let url = PowerCampus.guzhenkou.officialPage {
                    Link(destination: url) {
                        Label("打开学校页面", systemImage: "arrow.up.right")
                    }
                }
            }
        }
    }

    private func messageCard(_ message: String, color: Color) -> some View {
        PocketCard {
            Text(message).font(.subheadline).foregroundStyle(color)
        }
    }
}
