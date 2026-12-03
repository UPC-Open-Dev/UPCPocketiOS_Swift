import SwiftUI
import UniformTypeIdentifiers

private struct TimetableImportControls: ViewModifier {
    let store: ManualTimetable
    let didImport: () -> Void

    @State private var showingFiles = false
    @State private var showingPaste = false
    @State private var processing = false
    @State private var preview: Semester?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("导入课表", systemImage: "square.and.arrow.down") {
                        Button("选择 V3 JSON 文件") { showingFiles = true }
                        Button("粘贴 V3 JSON") { showingPaste = true }
                    }
                    .disabled(processing)
                }
            }
            .fileImporter(isPresented: $showingFiles, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    parse { try TimetableImport.parse(file: url) }
                case .failure(let error):
                    failure = error.localizedDescription
                }
            }
            .sheet(isPresented: $showingPaste) {
                PasteTimetableView { input in parse { try TimetableImport.parse(text: input) } }
            }
            .alert("确认导入课表", isPresented: Binding(
                get: { preview != nil && !showingPaste },
                set: { if !$0 { preview = nil } }
            ), presenting: preview) { semester in
                Button("确认导入") {
                    do {
                        try store.save(semester)
                        didImport()
                    } catch {
                        failure = "无法保存课表，原有课表已保留。"
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { semester in
                Text("\(semester.title) · \(semester.weeks.count) 周 · \(semester.courseCount) 条课程。同学期的手动导入课表将被替换。")
            }
            .alert("课表操作失败", isPresented: Binding(
                get: { failure != nil && !showingPaste },
                set: { if !$0 { failure = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func parse(_ work: @escaping @Sendable () throws -> Semester) {
        guard !processing else { return }
        processing = true
        Task {
            defer { processing = false }
            do {
                preview = try await Task.detached(priority: .userInitiated, operation: work).value
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

extension View {
    func timetableImport(_ store: ManualTimetable, didImport: @escaping () -> Void) -> some View {
        modifier(TimetableImportControls(store: store, didImport: didImport))
    }
}
private struct PasteTimetableView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    let check: (String) -> Void

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityLabel("课表 JSON")
                .accessibilityIdentifier("timetableJSON")
                .padding()
                .navigationTitle("粘贴课表 JSON")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .bottomBar) {
                        PasteButton(payloadType: String.self) { values in
                            if let value = values.first { text = value }
                        }
                        .accessibilityIdentifier("pasteTimetable")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("校验") {
                            check(text)
                            dismiss()
                        }
                        .disabled(text.isEmpty)
                    }
                }
        }
    }
}
