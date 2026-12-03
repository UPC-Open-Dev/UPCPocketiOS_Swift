import SwiftUI
import WebKit

struct SchoolLoginView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let attempt: SchoolLogin
    let timetable: TimetableModel

    @State private var loadIssue: PocketIssue?
    @State private var pageID = UUID()
    @State private var verificationRequest = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if timetable.session == .awaiting {
                    if loadIssue == .authRequired {
                        Label("请在校方页面完成登录，再验证课表会话。", systemImage: "info.circle")
                            .font(.subheadline)
                            .padding()
                    } else if let loadIssue {
                        StatePanel(title: loadIssue.title, detail: loadIssue.detail,
                                   icon: "exclamationmark.circle", actionLabel: "重新加载登录页") {
                            self.loadIssue = nil
                            pageID = UUID()
                        }
                        .padding()
                    } else if let issue = timetable.notice {
                        Label(issue.title + "。完成校方登录后，可点「验证登录」。", systemImage: "info.circle")
                            .font(.subheadline)
                            .padding()
                    }
                }
                SchoolWebView(attempt: attempt, verificationRequest: verificationRequest, onFailure: { loadIssue = $0 }) { landing, cookies in
                    loadIssue = nil
                    Task { await timetable.completeLogin(id: attempt.id, landing: landing, cookies: cookies) }
                }
                .id(pageID)
                .overlay {
                    if timetable.session == .verifying {
                        ZStack {
                            if appearance.surface.usesTransparency(reduceTransparency: reduceTransparency) {
                                Rectangle().fill(.regularMaterial)
                            } else {
                                Rectangle().fill(PocketStyle.card)
                            }
                            ProgressView("正在验证课表会话")
                        }
                    }
                }
            }
            .navigationTitle("校园登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("验证登录") { verificationRequest = UUID() }
                        .disabled(timetable.session != .awaiting)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { Task { await timetable.cancelLogin() } }
                        .disabled(timetable.session != .awaiting && timetable.session != .verifying)
                }
            }
        }
    }
}

private struct SchoolWebView: UIViewRepresentable {
    let attempt: SchoolLogin
    let verificationRequest: UUID
    let onFailure: @MainActor (PocketIssue) -> Void
    let onLanding: @MainActor (String, [HTTPCookie]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(attempt: attempt, verificationRequest: verificationRequest, onFailure: onFailure, onLanding: onLanding)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: attempt.url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.verify(uiView, request: verificationRequest)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let attempt: SchoolLogin
        private let onFailure: @MainActor (PocketIssue) -> Void
        private let onLanding: @MainActor (String, [HTTPCookie]) -> Void
        private var cookieRead: Task<Void, Never>?
        private var verificationRequest: UUID

        init(
            attempt: SchoolLogin,
            verificationRequest: UUID,
            onFailure: @escaping @MainActor (PocketIssue) -> Void,
            onLanding: @escaping @MainActor (String, [HTTPCookie]) -> Void
        ) {
            self.attempt = attempt
            self.verificationRequest = verificationRequest
            self.onFailure = onFailure
            self.onLanding = onLanding
        }

        func stop() {
            cookieRead?.cancel()
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let target = action.targetFrame else { return .cancel }
            let allowed = action.request.url.map { attempt.allowsNavigation($0.absoluteString) } == true
            if !allowed && target.isMainFrame { onFailure(.blockedPage) }
            return allowed ? .allow : .cancel
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            let allowed = response.response.url.map { attempt.allowsNavigation($0.absoluteString) } == true
            if !allowed && response.isForMainFrame { onFailure(.blockedPage) }
            return allowed ? .allow : .cancel
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            captureCookies(in: webView, explicit: false)
        }

        func verify(_ webView: WKWebView, request: UUID) {
            guard verificationRequest != request else { return }
            verificationRequest = request
            captureCookies(in: webView, explicit: true)
        }

        private func captureCookies(in webView: WKWebView, explicit: Bool) {
            guard cookieRead == nil else { return }
            cookieRead = Task { [weak self, weak webView] in
                guard let self, let webView else { return }
                defer { cookieRead = nil }
                guard let landing = webView.url?.absoluteString, attempt.isLandingPage(landing) else {
                    if explicit { onFailure(.authRequired) }
                    return
                }
                // The school page may set its business cookies after the main document finishes.
                if !explicit { try? await Task.sleep(for: .milliseconds(350)) }
                guard !Task.isCancelled, webView.url?.absoluteString == landing else { return }
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard !Task.isCancelled, webView.url?.absoluteString == landing else { return }
                let scoped = cookies.filter(SchoolLoginPolicy.isBusinessCookie)
                if scoped.isEmpty {
                    if explicit { onFailure(.authRequired) }
                    return
                }
                onLanding(landing, scoped)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            showWebError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            showWebError(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onFailure(.webConnection)
        }

        private func showWebError(_ error: Error) {
            let failure = error as NSError
            if !(failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled) {
                onFailure(.webConnection)
            }
        }
    }
}
