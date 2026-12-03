import SwiftUI
import WebKit

enum LibraryLoginPolicy {
    static let entry = URL(string: "https://libspace.upc.edu.cn/remote/static/sso/login?redirectUrl=https%3A%2F%2Flibspace.upc.edu.cn%2Flibseat%2F%23%2Flogin")!
    private static let callback = "/remote/static/casAuth/getServiceByVerifyTicket/casLogin"

    static func allows(_ url: URL) -> Bool {
        guard let parts = checked(url) else { return false }
        switch parts.host?.lowercased() {
        case "libspace.upc.edu.cn":
            let path = parts.percentEncodedPath
            return isSeatPage(url) || path == callback || path == entry.path
        case "cas.upc.edu.cn":
            guard parts.percentEncodedPath.hasPrefix("/cas/") else { return false }
            let services = (parts.queryItems ?? []).filter { $0.name == "service" }
            guard services.count <= 1 else { return false }
            return services.allSatisfy { item in
                guard let value = item.value, let target = URL(string: value), let address = checked(target) else { return false }
                return address.host?.lowercased() == "libspace.upc.edu.cn" && address.percentEncodedPath == callback
            }
        default:
            return false
        }
    }

    static func isSeatPage(_ url: URL) -> Bool {
        guard let parts = checked(url), parts.host?.lowercased() == "libspace.upc.edu.cn" else { return false }
        return parts.percentEncodedPath == "/libseat" || parts.percentEncodedPath.hasPrefix("/libseat/")
    }

    static func appToken(_ url: URL) -> String? {
        guard isSeatPage(url), let parts = checked(url) else { return nil }
        let fragment = parts.percentEncodedFragment.flatMap { value -> [URLQueryItem]? in
            guard let index = value.firstIndex(of: "?") else { return nil }
            let query = value[value.index(after: index)...]
            return URLComponents(string: "https://libspace.upc.edu.cn/?\(query)")?.queryItems
        }
        let values = ((parts.queryItems ?? []) + (fragment ?? [])).filter { $0.name == "token" }
        guard values.count == 1, let token = values.first?.value, !token.isEmpty else { return nil }
        return token
    }

    private static func checked(_ url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443,
              !parts.percentEncodedPath.contains("%"), !parts.percentEncodedPath.contains("\\"),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        return parts
    }
}

struct LibraryLoginView: View {
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var remember = false
    @State private var error: String?
    @State private var page = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Toggle("在此设备上记住图书馆登录", isOn: $remember)
                    .padding()
                    .disabled(model.isSigningIn)
                if let error {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.subheadline)
                        Button("重新打开登录页") {
                            self.error = nil
                            page = UUID()
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                LibraryLoginWebView(failed: { error = $0 }) { token, alreadySeatToken in
                    let remember = remember
                    Task {
                        do {
                            try await model.signIn(token: token, alreadySeatToken: alreadySeatToken, remember: remember)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
                .id(page)
                .overlay {
                    if model.isSigningIn {
                        ZStack {
                            Rectangle().fill(.regularMaterial)
                            ProgressView("正在验证图书馆账号")
                        }
                    }
                }
            }
            .navigationTitle("图书馆校园登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(model.isSigningIn)
                }
            }
        }
        .interactiveDismissDisabled(model.isSigningIn)
    }
}

private struct LibraryLoginWebView: UIViewRepresentable {
    let failed: @MainActor (String) -> Void
    let token: @MainActor (String, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(failed: failed, token: token) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: LibraryLoginPolicy.entry))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.capture?.cancel()
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let failed: @MainActor (String) -> Void
        private let token: @MainActor (String, Bool) -> Void
        private var handedOff = false
        var capture: Task<Void, Never>?

        init(failed: @escaping @MainActor (String) -> Void, token: @escaping @MainActor (String, Bool) -> Void) {
            self.failed = failed
            self.token = token
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let frame = action.targetFrame, let url = action.request.url, LibraryLoginPolicy.allows(url), !handedOff else {
                if action.targetFrame?.isMainFrame == true, !handedOff { failed("校方登录跳转到了无法验证的页面。") }
                return .cancel
            }
            if frame.isMainFrame, let value = LibraryLoginPolicy.appToken(url) {
                handOff(value, alreadySeatToken: false)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard let url = response.response.url, LibraryLoginPolicy.allows(url) else {
                if response.isForMainFrame { failed("校方登录跳转到了无法验证的页面。") }
                return .cancel
            }
            if response.isForMainFrame, let value = LibraryLoginPolicy.appToken(url) {
                handOff(value, alreadySeatToken: false)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !handedOff, let page = webView.url, LibraryLoginPolicy.isSeatPage(page) else { return }
            capture?.cancel()
            capture = Task { [weak self, weak webView] in
                for _ in 0..<20 {
                    guard let self, let webView, !Task.isCancelled, !handedOff,
                          let url = webView.url, LibraryLoginPolicy.isSeatPage(url) else { return }
                    if let value = LibraryLoginPolicy.appToken(url) {
                        handOff(value, alreadySeatToken: false)
                        return
                    }
                    let value = try? await webView.evaluateJavaScript(
                        "window.location.origin === 'https://libspace.upc.edu.cn' ? window.sessionStorage.getItem('libseat-m-token') : null"
                    )
                    guard !Task.isCancelled, webView.url == url else { return }
                    if let value = value as? String, !value.isEmpty {
                        handOff(value, alreadySeatToken: true)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(450))
                }
                if !Task.isCancelled { self?.failed("校方页面已打开，但还没有取得图书馆会话。") }
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let failure = error as NSError
            if !handedOff && !(failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled) {
                failed("无法加载图书馆登录，请检查网络后重试。")
            }
        }

        private func handOff(_ value: String, alreadySeatToken: Bool) {
            guard !handedOff else { return }
            handedOff = true
            token(value, alreadySeatToken)
        }
    }
}
