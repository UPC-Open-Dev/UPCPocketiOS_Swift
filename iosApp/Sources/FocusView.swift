import SwiftUI
import SwiftData

struct FocusView: View {
    @Environment(\.appearance) private var appearance
    let model: LocalPlanner
    let openEvents: () -> Void
    let openTasks: () -> Void
    @Query(sort: \PersonalEvent.startsAt) private var events: [PersonalEvent]
    @Query(sort: \PersonalTask.dueAt) private var tasks: [PersonalTask]
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: FocusPhase = .work
    @AppStorage("focus.workMinutes") private var workMinutes = 25
    @AppStorage("focus.restMinutes") private var restMinutes = 5
    @State private var selectedDate = Date()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    if let issue = model.storageIssue { Text(issue).foregroundStyle(.red) }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 14) {
                            if let timer = model.timer {
                                let seconds = model.remaining(now: context.date)
                                dial(label: timer.phase.label, seconds: seconds, total: timer.minutes * 60,
                                     color: timer.phase == .work ? appearance.accent.color : .teal)
                                HStack {
                                    if timer.pausedSeconds != nil {
                                        Button("继续") { model.resume() }.buttonStyle(.borderedProminent)
                                    } else {
                                        Button("暂停") { model.pause() }.buttonStyle(.borderedProminent)
                                    }
                                    Button("取消计时", role: .destructive) { model.cancel() }.buttonStyle(.bordered)
                                }
                            } else {
                                let seconds = (phase == .work ? workMinutes : restMinutes) * 60
                                dial(label: phase.label, seconds: seconds, total: seconds,
                                     color: phase == .work ? appearance.accent.color : .teal)
                                if let completed = model.completedPhase {
                                    Label(completed == .work ? "专注完成，已保存记录" : "休息结束",
                                          systemImage: "checkmark.circle.fill")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(appearance.accent.color)
                                }
                                Picker("计时类型", selection: $phase) {
                                    ForEach(FocusPhase.allCases, id: \.self) { Text($0.label).tag($0) }
                                }.pickerStyle(.segmented)
                                Stepper("专注时长：\(workMinutes) 分钟", value: $workMinutes, in: 1...180)
                                Stepper("休息时长：\(restMinutes) 分钟", value: $restMinutes, in: 1...180)
                                Button("开始\(phase.label)") {
                                    model.start(phase: phase, minutes: phase == .work ? workMinutes : restMinutes)
                                }.buttonStyle(.borderedProminent).disabled(model.storageIssue != nil)
                            }
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 12) {
                            DatePicker("浏览日程", selection: $selectedDate, displayedComponents: .date)
                            let day = CampusClock.day(selectedDate)
                            ForEach(events.filter { $0.campusDay == day }) { event in
                                LabeledContent(event.title, value: CampusClock.clockLabel(event.startsAt))
                            }
                            ForEach(tasks.filter { !$0.completed && $0.dueAt.map(CampusClock.day) == day }) { task in
                                Label(task.title, systemImage: "checkmark.circle")
                            }
                            HStack {
                                Button("管理日程", action: openEvents)
                                Button("管理待办", action: openTasks)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("专注统计").font(.headline)
                            Text("今日 \(model.focusedMinutes(on: CampusClock.day(context.date))) 分钟 · 累计 \(model.focusHistory.reduce(0) { $0 + $1.minutes }) 分钟")
                            Text("完成 \(model.focusHistory.count) 次专注").foregroundStyle(.secondary)
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("专注记录").font(.headline)
                            if model.focusHistory.isEmpty {
                                Text("完成一次专注后，记录会显示在这里。").foregroundStyle(.secondary)
                            } else {
                                ForEach(model.focusHistory) { record in
                                    HStack {
                                        Text("\(CampusClock.day(record.finishedAt)) \(CampusClock.clockLabel(record.finishedAt))")
                                        Spacer()
                                        Text("\(record.minutes) 分钟")
                                    }.font(.subheadline)
                                }
                            }
                        }
                    }
                }
            }
            .onChange(of: context.date) { _, now in model.reconcile(now: now) }
        }
        .navigationTitle("专注")
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
        .onAppear { model.reconcile() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.reconcile() } }
    }
    private func dial(label: String, seconds: Int, total: Int, color: Color) -> some View {
        let progress = total > 0 ? min(1, max(0, Double(seconds) / Double(total))) : 0
        return ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: 16)
            Circle()
                .trim(from: 0, to: CGFloat(progress))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 6) {
                Text(label).font(.headline).foregroundStyle(color)
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.system(size: 42, weight: .semibold, design: .rounded).monospacedDigit())
            }
        }
        .frame(width: 210, height: 210)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
