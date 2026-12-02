import SwiftUI

struct SettingsView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let timetable: TimetableModel
    let classrooms: ClassroomModel
    @State private var confirmSignOut = false

    var body: some View {
        PageScroll(maxWidth: 650) {
            VStack(spacing: 14) {
                PocketCard {
                    @Bindable var settings = appearance
                    VStack(alignment: .leading, spacing: 12) {
                        heading("外观", icon: "paintpalette", color: appearance.accent.color)
                        Picker("显示模式", selection: $settings.mode) {
                            ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("表面样式", selection: $settings.surface) {
                            ForEach(AppearanceSurface.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("强调色", selection: $settings.accent) {
                            ForEach(AppearanceAccent.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("课表配色", selection: $settings.palette) {
                            ForEach(AppearancePalette.allCases) { Text($0.title).tag($0) }
                        }
                        HStack(spacing: 4) {
                            let colors = appearance.palette.colors
                            ForEach(colors.indices, id: \.self) { index in
                                Capsule().fill(colors[index]).frame(height: 8)
                            }
                        }
                        .accessibilityHidden(true)
                        if reduceTransparency && appearance.surface == .glass {
                            Text("已按系统减弱透明度设置使用实色背景。").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        heading("课表会话", icon: "person.crop.circle", color: appearance.accent.color)
                        if timetable.campusEnabled {
                            LabeledContent("状态", value: timetable.session.description)
                            if timetable.session == .signedOut {
                                Button("校园登录并同步课表") { Task { await timetable.beginLogin() } }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!timetable.allowsWeekActions)
                            }
                            if timetable.session != .cleanupRequired {
                                Button("退出登录并清除课表缓存", role: .destructive) { confirmSignOut = true }
                                    .disabled(timetable.session.isChanging)
                            }
                        } else {
                            Link("打开校方课表", destination: CampusAccess.timetableURL)
                        }
                        if timetable.session == .cleanupRequired {
                            Button("重试清除缓存", role: .destructive) { Task { await timetable.signOut() } }
                        }
                        if let issue = timetable.notice {
                            Text("\(issue.title)。\(issue.detail)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                    }
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        heading("校区偏好", icon: "mappin", color: .indigo)
                        Picker("常用校区", selection: Binding(
                            get: { classrooms.preferredCampus }, set: classrooms.setPreferredCampus
                        )) {
                            ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        heading("关于", icon: "info.circle", color: .teal)
                        LabeledContent("版本", value: version)
                        Text("面向中国石油大学（华东）的非官方校园工具。校园账号登录由学校统一认证页面处理。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Link("项目主页", destination: URL(string: "https://github.com/UPC-Open-Dev/UPCPocket-iOS")!)
                    }
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("退出登录并清除课表缓存？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("退出并清除", role: .destructive) {
                Task { await timetable.signOut() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("再次查看课表时，需要登录并重新同步所需教学周。")
        }
    }

    private func heading(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "原型"
    }
}
