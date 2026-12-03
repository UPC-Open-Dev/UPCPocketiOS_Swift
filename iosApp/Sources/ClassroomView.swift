import SwiftUI

struct ClassroomView: View {
    let model: ClassroomModel
    @ScaledMetric(relativeTo: .subheadline) private var periodChipWidth = 59.0

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                if model.campusEnabled {
                    filters
                    results
                } else {
                    StatePanel(title: "请通过校方查询空闲教室", detail: "此版本提供学校官方查询网页。", icon: "door.left.hand.open")
                    Link("打开校方空闲教室", destination: CampusAccess.classroomsURL)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .task { await model.open() }
        .onChange(of: model.automaticQuery) { _, token in
            Task {
                guard token == model.automaticQuery, model.usesPresets else { return }
                await model.query()
            }
        }
        .navigationTitle("空闲教室")
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
    }

    private var filters: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "slider.horizontal.3", tint: .indigo)
                    Text("查询条件").font(.headline).accessibilityAddTraits(.isHeader)
                }
                Text("请连接校园网后查询，结果为所选节次均空闲的教室。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Picker("校区", selection: Binding(get: { model.filters.campus }, set: model.selectCampus)) {
                    ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("校区")

                Divider()
                DatePicker("查询日期", selection: dateSelection, displayedComponents: .date)
                    .datePickerStyle(.compact)
                buildings

                Divider()
                Text("节次")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    ForEach(ClassroomPeriodGroup.allCases, id: \.self) { group in
                        PocketChip(title: group.rawValue, selected: model.usesPresets && group.periods.isSubset(of: model.filters.periods)) {
                            model.selectPreset(group)
                        }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: periodChipWidth), spacing: 6)], spacing: 6) {
                    ForEach(1...13, id: \.self) { period in
                        PocketChip(title: "\(period) 节", selected: model.filters.periods.contains(period), expands: true) {
                            model.togglePeriod(period)
                        }
                        .accessibilityLabel("第 \(period) 节")
                    }
                }
                if model.filters.periods.isEmpty {
                    Text("至少选择一节课。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await model.query() }
                } label: {
                    Label("查询空闲教室", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.filters.periods.isEmpty || model.availability.isLoading)
            }
        }
    }

    private var dateSelection: Binding<Date> {
        Binding(get: { CampusClock.date(model.filters.day) ?? .now }, set: model.selectDate)
    }

    private var buildings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("教学楼").font(.headline).accessibilityAddTraits(.isHeader)
            if model.buildings.count == 1 {
                Text("先查询全部教学楼，随后可按楼栋筛选。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(model.buildings, id: \.self) { building in
                            PocketChip(title: building, selected: building == model.filters.building) {
                                model.selectBuilding(building)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        switch model.availability {
        case .idle:
            StatePanel(title: "等待查询", detail: "选好日期和节次后，点击查询。", icon: "door.left.hand.open")
        case .loading:
            BusyPanel(title: "正在查询空闲教室")
        case .failed(let issue):
            StatePanel(title: issue.title, detail: issue.detail, icon: "exclamationmark.circle", actionLabel: "重试查询") {
                Task { await model.query() }
            }
        case .ready(let result):
            if result.rooms.isEmpty {
                StatePanel(title: "没有符合条件的空闲教室",
                           detail: "试试调整节次、教学楼或查询日期。", icon: "door.left.hand.closed")
            } else {
                roomGroups(result.rooms)
            }
        }
    }

    private func roomGroups(_ rooms: [AvailableClassroom]) -> some View {
        let grouped = Dictionary(grouping: rooms, by: \.building)
        return VStack(alignment: .leading, spacing: 10) {
            Text("\(rooms.count) 间空闲教室")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14, alignment: .top)], spacing: 14) {
                ForEach(grouped.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }), id: \.self) { building in
                    PocketCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(building)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            ForEach((grouped[building] ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { room in
                                Divider()
                                HStack(alignment: .firstTextBaseline) {
                                    Text(room.name)
                                    Spacer()
                                    if let capacity = room.capacity {
                                        Text("\(capacity) 座")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
        }
    }
}
