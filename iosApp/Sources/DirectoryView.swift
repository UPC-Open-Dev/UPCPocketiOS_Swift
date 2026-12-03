import SwiftUI
import UIKit

struct DirectoryView: View {
    @State private var campus: CampusChoice
    @State private var keyword = ""
    private static let directory: CampusDirectory? = {
        guard let url = Bundle.main.url(forResource: "DirectoryData", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return CampusDirectory(data: data)
    }()

    init(preferredCampus: CampusChoice) {
        _campus = State(initialValue: preferredCampus)
    }

    var body: some View {
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("校区", selection: $campus) {
                            ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                        }.pickerStyle(.segmented)
                        TextField("搜索单位、窗口、地址或电话", text: $keyword)
                            .textFieldStyle(.roundedBorder)
                        Text("离线办公电话 · 信息可能变更，请以官网为准")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let directory = Self.directory {
                    let offices = directory.search(campus: campus == .tangdaowan ? "tdw" : "gzk", keyword: keyword)
                    if offices.isEmpty {
                        StatePanel(title: "没有匹配的办公电话", detail: "试试其他关键词或校区。", icon: "magnifyingglass")
                    } else {
                        ForEach(offices, id: \.id) { office in
                            officeCard(office)
                        }
                    }
                } else {
                    StatePanel(title: "通讯录无法读取", detail: "随应用提供的离线数据不可用，请更新或重新安装应用。", icon: "exclamationmark.circle")
                }
                Text("数据整理自 UPCPocket Android 校园通讯录（MIT），来源为各单位官网。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("校园通讯录")
    }

    private func officeCard(_ office: DirectoryOffice) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 9) {
                Text(office.unit).font(.headline)
                if office.name != office.unit { Text(office.name).font(.subheadline) }
                if !office.address.isEmpty { Label(office.address, systemImage: "mappin") }
                ForEach(office.phones, id: \.number) { phone in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(phone.number).monospacedDigit()
                            if !phone.label.isEmpty { Text(phone.label).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if let url = URL(string: "tel:" + phone.number.filter { $0.isNumber }) {
                            Link(destination: url) { Label("拨号", systemImage: "phone") }
                        }
                        Button { UIPasteboard.general.string = phone.number } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                    }.buttonStyle(.bordered)
                }
                if !office.checkedOn.isEmpty {
                    Text("资料核对：\(office.checkedOn)").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(office.sources.enumerated()), id: \.offset) { index, source in
                    if let url = URL(string: source) {
                        Link("官网来源 \(index + 1)", destination: url).font(.footnote)
                    }
                }
            }
        }
    }
}
