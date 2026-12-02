import SwiftUI

struct PowerView: View {
    let model: PowerModel
    let officialURL: URL
    let openOfficialPage: () -> Void
    @State private var building = ""
    @State private var room = ""
    @State private var kwh = ""
    @State private var amount = ""
    @State private var price = ""

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("唐岛湾剩余电量").font(.headline)
                        Text("打开学校页面，按网页提示完成授权并查询。查到数值后可在此手工记录。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("打开学校页面", action: openOfficialPage).buttonStyle(.borderedProminent)
                        ShareLink(item: officialURL) {
                            Label("分享学校入口（可在微信打开）", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("手工记录").font(.headline)
                        TextField("楼号", text: $building).textFieldStyle(.roundedBorder)
                        TextField("房间号", text: $room).textFieldStyle(.roundedBorder)
                        TextField("剩余电量（度）", text: $kwh).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("保存记录") { Task { await model.save(building: building, room: room, kwh: kwh) } }
                            .buttonStyle(.bordered).disabled(model.busy)
                        if let issue = model.issue { Text(issue).foregroundStyle(.red).font(.subheadline) }
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("充值电量估算").font(.headline)
                        Text("输入校方页面显示的单价与拟充值金额，仅供估算，实际以校方为准。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        TextField("拟充值金额（元）", text: $amount).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        TextField("每度单价（元）", text: $price).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("计算估算电量") { model.calculate(amount: amount, price: price) }.buttonStyle(.bordered)
                        if let estimate = model.estimate { Text("约 \(estimate) 度") }
                        if let issue = model.estimateIssue { Text(issue).foregroundStyle(.red).font(.subheadline) }
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("本机记录").font(.headline)
                        if let entry = model.entry {
                            Text(model.summary)
                            Text("记录于 \(entry.recordedAt.formatted(date: .abbreviated, time: .shortened))；电量不会自动更新。")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Button("清除记录", role: .destructive) { Task { await model.clear() } }.disabled(model.busy)
                        } else { Text("尚无记录，请先查询并手工保存。").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle("电费")
        .task { await model.restore() }
        .onChange(of: model.entry, initial: true) { _, entry in
            guard let entry else { return }
            if building.isEmpty { building = entry.building }
            if room.isEmpty { room = entry.room }
        }
        .onChange(of: amount) { _, _ in model.clearEstimate() }
        .onChange(of: price) { _, _ in model.clearEstimate() }
    }
}
