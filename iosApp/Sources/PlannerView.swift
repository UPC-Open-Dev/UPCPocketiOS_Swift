import SwiftData
import SwiftUI

enum PlannerKind {
    case event, task

    var title: String { self == .event ? "日程" : "待办" }
}

private enum TaskSort: String, CaseIterable, Identifiable {
    case date = "截止时间"
    case importance = "重要程度"
    case manual = "手动"

    var id: Self { self }

    @MainActor
    func precedes(_ left: PersonalTask, _ right: PersonalTask) -> Bool {
        if self == .manual {
            let leftRank = left.manualRank ?? .max
            let rightRank = right.manualRank ?? .max
            if leftRank != rightRank { return leftRank < rightRank }
        }
        if self == .importance, (left.important == true) != (right.important == true) {
            return left.important == true
        }
        let leftDate = left.dueAt ?? .distantFuture
        let rightDate = right.dueAt ?? .distantFuture
        if self != .manual, leftDate != rightDate { return leftDate < rightDate }
        return left.createdAt > right.createdAt
    }
}

struct PlannerView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \PersonalEvent.startsAt) private var events: [PersonalEvent]
    @Query(sort: \PersonalTask.createdAt, order: .reverse) private var tasks: [PersonalTask]
    @AppStorage("task.sort") private var taskSort: TaskSort = .date
    @State private var editor: PlannerEditorState?
    @State private var failure: String?
    let kind: PlannerKind

    var body: some View {
        List {
            switch kind {
            case .event:
                if events.isEmpty { Text("暂无日程").foregroundStyle(.secondary) }
                ForEach(events) { event in
                    Button {
                        editor = PlannerEditorState(title: event.title, date: event.startsAt, event: event)
                    } label: {
                        row(event.title, date: event.startsAt)
                    }
                    .swipeActions { delete { context.delete(event) } }
                }
            case .task:
                if tasks.isEmpty { Text("暂无待办").foregroundStyle(.secondary) }
                let ordered = tasks.sorted(by: taskSort.precedes)
                ForEach(ordered) { task in taskRow(task) }
                    .onMove { indices, destination in
                        var updated = ordered
                        updated.move(fromOffsets: indices, toOffset: destination)
                        change {
                            for (index, task) in updated.enumerated() { task.manualRank = index }
                        }
                    }
                    .moveDisabled(taskSort != .manual)
            }
        }
        .navigationTitle(kind.title)
        .toolbar {
            if kind == .task {
                Menu("排序", systemImage: "arrow.up.arrow.down") {
                    Picker("排序", selection: $taskSort) {
                        ForEach(TaskSort.allCases) { sort in Text(sort.rawValue).tag(sort) }
                    }
                }
                if taskSort == .manual { EditButton() }
            }
            Button("添加\(kind.title)", systemImage: "plus") {
                editor = PlannerEditorState(date: kind == .event ? .now : nil)
            }
        }
        .sheet(item: $editor) { initial in
            PlannerEditor(kind: kind, initial: initial)
        }
        .alert("无法保存更改", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("好", role: .cancel) { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func taskRow(_ task: PersonalTask) -> some View {
        HStack {
            Button {
                change(reconcile: true) { task.completed.toggle() }
            } label: {
                Image(systemName: task.completed ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(task.completed ? "标记未完成" : "标记完成")

            Button {
                editor = PlannerEditorState(
                    title: task.title, date: task.dueAt, reminderAt: task.reminderAt,
                    important: task.important == true, task: task
                )
            } label: {
                VStack(alignment: .leading) {
                    row(task.title, date: task.dueAt)
                    if let reminder = task.reminderAt {
                        Label {
                            Text(reminder, format: .dateTime.month().day().hour().minute())
                        } icon: {
                            Image(systemName: "bell")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.borderless)
            if task.important == true {
                Image(systemName: "star.fill").foregroundStyle(.orange).accessibilityLabel("重要")
            }
        }
        .swipeActions {
            Button("删除", role: .destructive) {
                change(reconcile: true) { context.delete(task) }
            }
        }
    }

    private func row(_ title: String, date: Date?) -> some View {
        VStack(alignment: .leading) {
            Text(title)
            if let date {
                Text(date, format: .dateTime.month().day().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func delete(_ action: @escaping () -> Void) -> some View {
        Button("删除", role: .destructive) { change(action) }
    }

    private func change(reconcile: Bool = false, _ action: () -> Void) {
        do {
            try LocalData.commit(context, action)
            if reconcile { TaskReminders.refresh(in: context) }
        } catch { failure = "更改未保存，请重试。" }
    }
}

private struct PlannerEditorState: Identifiable {
    let id = UUID()
    var title = ""
    var date: Date?
    var reminderAt: Date?
    var important = false
    var event: PersonalEvent?
    var task: PersonalTask?
}

private struct PlannerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var draft: PlannerEditorState
    @State private var failure: String?
    @State private var saving = false
    let kind: PlannerKind

    init(kind: PlannerKind, initial: PlannerEditorState) {
        self.kind = kind
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("标题", text: $draft.title)
                    .accessibilityIdentifier("plannerTitle")
                if kind == .task {
                    Toggle("截止时间", isOn: Binding(
                        get: { draft.date != nil },
                        set: { draft.date = $0 ? .now : nil }
                    ))
                }
                if draft.date != nil {
                    DatePicker(kind == .event ? "开始时间" : "截止时间", selection: Binding(
                        get: { draft.date ?? .now }, set: { draft.date = $0 }
                    ))
                }
                if kind == .task {
                    Toggle("重要待办", isOn: $draft.important)
                    Toggle("一次性提醒", isOn: Binding(
                        get: { draft.reminderAt != nil },
                        set: { draft.reminderAt = $0 ? .now.addingTimeInterval(600) : nil }
                    ))
                    if draft.reminderAt != nil {
                        DatePicker("提醒时间", selection: Binding(
                            get: { draft.reminderAt ?? .now }, set: { draft.reminderAt = $0 }
                        ))
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(saving)
                }
            }
        }
    }

    private func save() {
        do {
            let title = try LocalData.title(draft.title)
            let changedReminder = draft.reminderAt != draft.task?.reminderAt
            if changedReminder, let time = draft.reminderAt,
               floor(time.timeIntervalSince1970) <= Date.now.timeIntervalSince1970 {
                failure = "请选择未来的提醒时间。"
                return
            }
            var savedTask: PersonalTask?
            try LocalData.commit(context) {
                switch kind {
                case .event:
                    let date = draft.date ?? .now
                    if let event = draft.event {
                        event.title = title
                        event.startsAt = date
                    } else {
                        context.insert(PersonalEvent(title: title, startsAt: date))
                    }
                case .task:
                    let task = draft.task ?? PersonalTask(title: title, dueAt: draft.date)
                    if draft.task == nil {
                        context.insert(task)
                    }
                    savedTask = task
                    task.title = title
                    task.dueAt = draft.date
                    task.important = draft.important
                    task.reminderAt = draft.reminderAt
                    if draft.reminderAt != nil, task.reminderID == nil { task.reminderID = UUID() }
                }
            }
            if let savedTask { draft.task = savedTask }
            if kind == .task,
               let update = TaskReminders.refresh(in: context, requestPermission: changedReminder) {
                if changedReminder, draft.reminderAt != nil, draft.task?.completed == false {
                    saving = true
                    Task {
                        let scheduled = await update.value
                        saving = false
                        if scheduled {
                            dismiss()
                        } else {
                            failure = "待办已保存。提醒尚未安排，请检查通知权限后重试。"
                        }
                    }
                    return
                }
            }
            dismiss()
        } catch let error as LocalDataError {
            failure = error.localizedDescription
        } catch {
            failure = "更改未保存，请重试。"
        }
    }
}
