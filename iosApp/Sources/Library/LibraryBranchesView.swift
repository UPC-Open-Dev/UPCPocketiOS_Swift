import SafariServices
import SwiftUI

enum LibraryBranch: String, CaseIterable, Identifiable {
    case tangdaowan, guzhenkouEast, qiushi

    var id: Self { self }

    var name: String {
        switch self {
        case .tangdaowan: "唐岛湾图书馆"
        case .guzhenkouEast: "古镇口东区图书馆"
        case .qiushi: "求是图书馆"
        }
    }

    var reservationURL: URL {
        switch self {
        case .tangdaowan:
            URL(string: "https://libspace.upc.edu.cn/libseat/")!
        case .guzhenkouEast:
            URL(string: "https://office.chaoxing.com/front/third/apps/seat/index?fidEnc=e32f8fbde51f9dba&mappId=4197453")!
        case .qiushi:
            URL(string: "https://office.chaoxing.com/front/third/apps/seatengine/index?fidEnc=e32f8fbde51f9dba&mappId=20853788&seatId=4258")!
        }
    }

    func usesNativeBooking(enabled: Bool) -> Bool { self == .tangdaowan && enabled }
}

struct LibraryBranchesView: View {
    let model: LibraryModel
    @State private var officialBranch: LibraryBranch?

    var body: some View {
        List {
            ForEach(LibraryBranch.allCases) { branch in
                if branch.usesNativeBooking(enabled: model.enabled) {
                    NavigationLink {
                        LibraryView(model: model)
                    } label: {
                        Label(branch.name, systemImage: "books.vertical")
                    }
                } else {
                    Button {
                        officialBranch = branch
                    } label: {
                        HStack {
                            Label(branch.name, systemImage: "books.vertical")
                            Spacer()
                            Text("官方预约").font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .navigationTitle("图书馆座位预约")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $officialBranch) { branch in
            OfficialLibraryReservation(url: branch.reservationURL)
                .ignoresSafeArea()
        }
    }
}

private struct OfficialLibraryReservation: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let browser = SFSafariViewController(url: url)
        browser.dismissButtonStyle = .done
        browser.delegate = context.coordinator
        return browser
    }

    func updateUIViewController(_ browser: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let dismiss: DismissAction

        init(dismiss: DismissAction) { self.dismiss = dismiss }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            dismiss()
        }
    }
}
