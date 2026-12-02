import CryptoKit
import Foundation
import Network
import Security

enum PinnedHTTPSError: LocalizedError, Equatable {
    case invalidRequest
    case connectionFailed
    case timeout
    case trustRejected
    case invalidResponse
    case responseTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidRequest: "查询地址无效。"
        case .connectionFailed: "无法连接学校服务，请稍后重试。"
        case .timeout: "连接学校服务超时，请稍后重试。"
        case .trustRejected: "无法与学校服务建立可信的安全连接。"
        case .invalidResponse: "学校返回的数据不完整或格式已变化。"
        case .responseTooLarge: "学校返回的数据超过大小限制。"
        }
    }
}

struct PinnedHTTPSResponse: Sendable {
    let status: Int
    let mimeType: String?
    let body: Data
}

/// 只支持 HTTPS 的最小 HTTP/1.1 客户端。
///
/// 为什么不用 URLSession：当前 iOS 会在 TLS 层硬拒绝过期证书，
/// 即使 `URLSessionDelegate` 明确返回 `.useCredential` 也会以 `-1200` 失败。
/// 学校电费页面的证书已于 2025-06 过期，因此这里改用 Network.framework 的
/// 自定义 TLS 校验块：标准校验优先，失败时只放行“已过期且叶证书精确命中 pin”，
/// 从而在**不降级到明文 HTTP** 的前提下完成只读查询。
///
/// ATS 不适用于 Network.framework，所以安全责任在这里：
/// - 只接受 https URL，最低 TLS 1.2；
/// - 标准校验通过才接受；否则必须同时满足“证书已过期 + 精确 pin”；
/// - 不跟随重定向、不使用 Cookie、响应上限固定、超时固定；
/// - 没有任何明文 HTTP 入口。
struct PinnedHTTPS: Sendable {
    let pins: Set<String>
    let allowsExpiredCertificate: Bool
    let maximumResponseBytes: Int
    let timeout: Duration

    init(
        pins: Set<String>,
        allowsExpiredCertificate: Bool,
        maximumResponseBytes: Int = 1024 * 1024,
        timeout: Duration = .seconds(25)
    ) {
        self.pins = Set(pins.map { $0.lowercased() })
        self.allowsExpiredCertificate = allowsExpiredCertificate
        self.maximumResponseBytes = maximumResponseBytes
        self.timeout = timeout
    }

    func get(_ url: URL, headers: [String: String] = [:]) async throws -> PinnedHTTPSResponse {
        try await Session(https: self, method: "GET", url: url, headers: headers, body: nil).run()
    }

    func post(_ url: URL, headers: [String: String] = [:], body: Data) async throws -> PinnedHTTPSResponse {
        try await Session(https: self, method: "POST", url: url, headers: headers, body: body).run()
    }

    // MARK: - HTTP 解析

    /// `complete == false` 时返回 nil 表示还需要更多字节；`complete == true` 时按已收到的内容收尾。
    static func parse(_ data: Data, complete: Bool) throws -> PinnedHTTPSResponse? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator) else {
            guard complete else { return nil }
            throw PinnedHTTPSError.invalidResponse
        }
        let headerText = String(decoding: data[data.startIndex..<headerEnd.lowerBound], as: UTF8.self)
        let body = data[headerEnd.upperBound...]

        var lines = headerText.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else { throw PinnedHTTPSError.invalidResponse }
        let statusParts = statusLine.split(separator: " ", maxSplits: 2)
        guard statusParts.count >= 2, let status = Int(statusParts[1]), (100...599).contains(status) else {
            throw PinnedHTTPSError.invalidResponse
        }
        lines.removeFirst()

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            headers[name] = headers[name].map { $0 + ", " + value } ?? value
        }
        let mime = headers["content-type"]?
            .split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }

        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            guard let decoded = decodeChunked(Data(body)) else {
                guard complete else { return nil }
                throw PinnedHTTPSError.invalidResponse
            }
            return PinnedHTTPSResponse(status: status, mimeType: mime, body: decoded)
        }
        if let lengthText = headers["content-length"] {
            // 重复或无法解析的 Content-Length 一律视为格式错误，不能退化成“读到断开为止”。
            guard !lengthText.contains(","), let length = Int(lengthText), length >= 0 else {
                throw PinnedHTTPSError.invalidResponse
            }
            guard body.count >= length else {
                guard complete else { return nil }
                throw PinnedHTTPSError.invalidResponse
            }
            return PinnedHTTPSResponse(status: status, mimeType: mime, body: Data(body.prefix(length)))
        }
        guard complete else { return nil }
        return PinnedHTTPSResponse(status: status, mimeType: mime, body: Data(body))
    }

    private static func decodeChunked(_ body: Data) -> Data? {
        let crlf = Data("\r\n".utf8)
        var cursor = body.startIndex
        var output = Data()
        while true {
            guard let lineEnd = body[cursor...].range(of: crlf) else { return nil }
            let sizeText = String(decoding: body[cursor..<lineEnd.lowerBound], as: UTF8.self)
                .split(separator: ";").first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard let size = Int(sizeText, radix: 16), size >= 0 else { return nil }
            cursor = lineEnd.upperBound
            if size == 0 { return output }
            // 先比较剩余长度再偏移：`size + 2` 在 size 接近 Int.max 时会溢出。
            let available = body.distance(from: cursor, to: body.endIndex)
            guard available >= 2, size <= available - 2 else { return nil }
            let end = body.index(cursor, offsetBy: size)
            output.append(body[cursor..<end])
            guard body[end...].starts(with: crlf) else { return nil }
            cursor = body.index(end, offsetBy: 2)
        }
    }

    // MARK: - TLS 校验

    fileprivate static func evaluate(
        trust: SecTrust, pins: Set<String>, allowsExpiredCertificate: Bool
    ) -> Bool {
        // 证书 pin 是这台主机的身份锚点：无论标准校验是否通过，叶证书都必须精确命中。
        // 标准校验只在 pin 命中之后追加链、主机名等检查；过期容忍仍然仅限试点构建。
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first,
              pins.contains(fingerprint(leaf))
        else { return false }

        var evaluationError: CFError?
        if SecTrustEvaluateWithError(trust, &evaluationError) { return true }
        guard allowsExpiredCertificate else { return false }

        if #available(iOS 18, *) {
            guard let notBefore = SecCertificateCopyNotValidBeforeDate(leaf) as? Date,
                  let notAfter = SecCertificateCopyNotValidAfterDate(leaf) as? Date
            else { return false }
            let now = Date()
            return notBefore <= now && notAfter < now
        }

        // iOS 17 没有叶证书日期 API，退回到系统错误码；只容忍“证书已过期”这一种失败。
        guard let evaluationError else { return false }
        let error = evaluationError as Error as NSError
        return error.domain == NSOSStatusErrorDomain && error.code == Int(errSecCertificateExpired)
    }

    private static func fingerprint(_ certificate: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
            .map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 单次连接

private final class Session: @unchecked Sendable {
    private let https: PinnedHTTPS
    private let method: String
    private let url: URL
    private let host: String
    private let headers: [String: String]
    private let body: Data?
    private let queue: DispatchQueue
    private let trust: TrustState
    private let connection: NWConnection

    init(https: PinnedHTTPS, method: String, url: URL, headers: [String: String], body: Data?) throws {
        guard let host = url.host, url.scheme?.lowercased() == "https" else {
            throw PinnedHTTPSError.invalidRequest
        }
        let port = url.port ?? 443
        guard let rawPort = UInt16(exactly: port),
              let endpointPort = NWEndpoint.Port(rawValue: rawPort)
        else { throw PinnedHTTPSError.invalidRequest }

        let queue = DispatchQueue(label: "org.upcopendev.upcpocket.pinned-https")
        let trust = TrustState()
        let holder = ConnectionHolder()
        let pins = https.pins
        let allowsExpired = https.allowsExpiredCertificate
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        // 会话恢复不会重新走证书校验块；禁用后每次连接都必须经过 pin 判定。
        sec_protocol_options_set_tls_resumption_enabled(tls.securityProtocolOptions, false)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, secTrust, complete in
            let evaluated = sec_trust_copy_ref(secTrust).takeRetainedValue()
            let accepted = PinnedHTTPS.evaluate(
                trust: evaluated, pins: pins, allowsExpiredCertificate: allowsExpired
            )
            trust.markAccepted(accepted)
            complete(accepted)
            if !accepted {
                // 系统可能对失败的握手自动重试；主动取消，让调用方立刻拿到失败而不是等超时。
                holder.cancel()
            }
        }, queue)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.allowLocalEndpointReuse = true

        self.https = https
        self.method = method
        self.url = url
        self.host = host
        self.headers = headers
        self.body = body
        self.queue = queue
        self.trust = trust
        let connection = NWConnection(
            host: NWEndpoint.Host(host), port: endpointPort, using: parameters
        )
        holder.set(connection)
        self.connection = connection
    }

    func run() async throws -> PinnedHTTPSResponse {
        let timeout = https.timeout
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self else { return }
            self.trust.markTimedOut()
            self.connection.cancel()
        }
        defer { watchdog.cancel() }

        do {
            try await open()
            // 校验块必须真的给过一次“接受”；不能因为连接复用或实现变化跳过 pin。
            guard trust.accepted else { throw PinnedHTTPSError.trustRejected }
            try await send(requestData())
            let response = try await read()
            connection.cancel()
            return response
        } catch {
            connection.cancel()
            if trust.timedOut { throw PinnedHTTPSError.timeout }
            if let error = error as? PinnedHTTPSError { throw error }
            throw PinnedHTTPSError.connectionFailed
        }
    }

    private func open() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = ContinuationBox(continuation)
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    box.resume(with: .success(()))
                case .failed:
                    box.resume(with: .failure(self?.trustFailure() ?? PinnedHTTPSError.connectionFailed))
                case .cancelled:
                    box.resume(with: .failure(self?.trustFailure() ?? PinnedHTTPSError.connectionFailed))
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    private func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = ContinuationBox(continuation)
            connection.send(content: data, completion: .contentProcessed { error in
                if error == nil {
                    box.resume(with: .success(()))
                } else {
                    box.resume(with: .failure(PinnedHTTPSError.connectionFailed))
                }
            })
        }
    }

    private func read() async throws -> PinnedHTTPSResponse {
        var buffer = Data()
        while true {
            let (chunk, isComplete) = try await receive()
            buffer.append(chunk)
            if buffer.count > https.maximumResponseBytes + 128 * 1024 {
                throw PinnedHTTPSError.responseTooLarge
            }
            if let parsed = try PinnedHTTPS.parse(buffer, complete: false) {
                guard parsed.body.count <= https.maximumResponseBytes else {
                    throw PinnedHTTPSError.responseTooLarge
                }
                return parsed
            }
            if isComplete { break }
        }
        guard let parsed = try PinnedHTTPS.parse(buffer, complete: true) else {
            throw PinnedHTTPSError.invalidResponse
        }
        guard parsed.body.count <= https.maximumResponseBytes else {
            throw PinnedHTTPSError.responseTooLarge
        }
        return parsed
    }

    private func receive() async throws -> (Data, Bool) {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, Bool), Error>) in
            let box = ContinuationBox(continuation)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if error == nil {
                    box.resume(with: .success((data ?? Data(), isComplete)))
                } else {
                    box.resume(with: .failure(self.trustFailure()))
                }
            }
        }
    }

    private func trustFailure() -> PinnedHTTPSError {
        if trust.timedOut { return .timeout }
        return trust.rejected ? .trustRejected : .connectionFailed
    }

    private func requestData() -> Data {
        let encodedPath = url.path(percentEncoded: true)
        let path = encodedPath.isEmpty ? "/" : encodedPath
        let query = url.query(percentEncoded: true).map { "?" + $0 } ?? ""
        var lines = [
            "\(method) \(path)\(query) HTTP/1.1",
            "Host: \(host)",
            "Accept: text/html,application/xhtml+xml",
            "Accept-Language: zh-CN,zh;q=0.9",
            "User-Agent: UPCPocket-iOS/1.0",
            "Connection: close",
        ]
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            lines.append("\(name): \(value)")
        }
        if let body {
            lines.append("Content-Length: \(body.count)")
        }
        let head = lines.joined(separator: "\r\n") + "\r\n\r\n"
        return Data(head.utf8) + (body ?? Data())
    }
}

private final class ContinuationBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<T, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}

private final class ConnectionHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var connection: NWConnection?

    func set(_ value: NWConnection) {
        lock.lock()
        connection = value
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let value = connection
        connection = nil
        lock.unlock()
        value?.cancel()
    }
}

private final class TrustState: @unchecked Sendable {
    private let lock = NSLock()
    private var didAccept = false
    private var didReject = false
    private var didTimeout = false

    func markAccepted(_ value: Bool) {
        lock.lock()
        if value { didAccept = true } else { didReject = true }
        lock.unlock()
    }

    var accepted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didAccept
    }

    func markTimedOut() {
        lock.lock()
        didTimeout = true
        lock.unlock()
    }

    var rejected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didReject
    }

    var timedOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didTimeout
    }
}
