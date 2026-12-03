import Foundation

enum SchoolEndpoint: String {
    case index = "/timetable/wap/default/get-index"
    case week = "/timetable/wap/default/get-datatmp"
    case classrooms = "/freeclass/wap/default/search-all"

    var needsSession: Bool { self != .classrooms }
}

struct SchoolResponse {
    let body: Data
    let setCookie: String?
}

final class SchoolHTTP: Sendable {
    static let responseLimit = 2 * 1024 * 1024
    private let protocolClasses: [AnyClass]?
    nonisolated(unsafe) private var session: URLSession?
    private let timetableEnabled: Bool
    private let classroomsEnabled: Bool
    private let lock = NSLock()
    nonisolated(unsafe) private var count = 0

    init(timetableEnabled: Bool, classroomsEnabled: Bool, protocolClasses: [AnyClass]? = nil) {
        self.timetableEnabled = timetableEnabled
        self.classroomsEnabled = classroomsEnabled
        self.protocolClasses = protocolClasses
    }

    deinit { session?.invalidateAndCancel() }

    var requestCount: Int { lock.withLock { count } }

    private func sessionForRequest() -> URLSession {
        lock.withLock {
            count += 1
            if let session { return session }
            let new = makeSession()
            session = new
            return new
        }
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20
        configuration.protocolClasses = protocolClasses
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    func request(
        _ endpoint: SchoolEndpoint, form: [(String, String)]? = nil, cookie: String? = nil
    ) async throws -> SchoolResponse {
        guard endpoint.needsSession ? timetableEnabled : classroomsEnabled else { throw PocketIssue.campusAccessDisabled }
        try Task.checkCancellation()
        let url = URL(string: SchoolLoginPolicy.appOrigin + endpoint.rawValue)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if endpoint.needsSession {
            guard let cookie else { throw PocketIssue.authRequired }
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            request.setValue(SchoolLoginPolicy.appOrigin + SchoolLoginPolicy.landingPath, forHTTPHeaderField: "Referer")
        }
        if let form {
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789*-._")
            func encode(_ value: String) -> String {
                value.addingPercentEncoding(withAllowedCharacters: allowed)!.replacingOccurrences(of: "%20", with: "+")
            }
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(form.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&").utf8)
        }

        let session = sessionForRequest()
        do {
            let (bytes, rawResponse) = try await session.bytes(for: request)
            var completed = false
            defer { if !completed { bytes.task.cancel() } }
            guard let response = rawResponse as? HTTPURLResponse else { throw PocketIssue.invalidResponse }
            if endpoint.needsSession {
                let status = response.statusCode
                let location = response.value(forHTTPHeaderField: "Location") ?? ""
                let loginRedirect = (300..<400).contains(status) && SchoolLoginPolicy.isLoginRedirect(location)
                if status == 401 || status == 403 || loginRedirect { throw PocketIssue.authRequired }
            }
            guard response.statusCode == 200 else { throw PocketIssue.upstream }
            guard response.expectedContentLength <= Self.responseLimit else { throw PocketIssue.responseTooLarge }
            var body = Data()
            if response.expectedContentLength > 0 { body.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                guard body.count < Self.responseLimit else { throw PocketIssue.responseTooLarge }
                body.append(byte)
            }
            completed = true
            try Task.checkCancellation()
            return SchoolResponse(
                body: try SchoolDocument.normalize(body, authenticated: endpoint.needsSession),
                setCookie: response.value(forHTTPHeaderField: "Set-Cookie")
            )
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw PocketIssue.timeout
            default: throw PocketIssue.network
            }
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
