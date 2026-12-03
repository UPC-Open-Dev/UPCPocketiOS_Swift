import Foundation

enum PowerCampus: String, CaseIterable, Identifiable, Sendable {
    case tangdaowan = "唐岛湾校区"
    case guzhenkou = "古镇口校区"

    var id: Self { self }

    var supportsNativeQuery: Bool { self == .tangdaowan }

    var officialPage: URL? {
        switch self {
        case .tangdaowan: URL(string: "https://dfcz.upc.edu.cn/ShiYou/Default.aspx")
        case .guzhenkou: URL(string: "https://gzkdf.upc.edu.cn/acmswx/index.aspx")
        }
    }
}

enum PowerServiceError: LocalizedError, Equatable {
    case invalidQuery
    case authRequired
    case roomNotFound
    case invalidResponse
    case unavailable
    case responseTooLarge
    case trustRejected
    case school(String)

    var errorDescription: String? {
        switch self {
        case .invalidQuery: "请选择楼号并填写有效的房间号。"
        case .authRequired: "学校要求先完成微信授权，暂时无法直接查询，请稍后重试。"
        case .roomNotFound: "没有找到该房间，请核对楼号与房间号。"
        case .invalidResponse: "学校返回的数据不完整或格式已变化。"
        case .unavailable: "暂时无法连接学校电费服务，请稍后重试。"
        case .responseTooLarge: "学校返回的数据超过大小限制。"
        case .trustRejected: "无法与学校电费页面建立可信的安全连接。"
        case .school(let message): message
        }
    }
}

struct PowerReading: Equatable, Sendable {
    let building: String
    let room: String
    let systemNo: String
    let kwh: String
}

struct PowerCandidate: Identifiable, Equatable, Sendable {
    let systemNo: String
    let building: String
    let room: String
    var id: String { "\(systemNo)|\(room)" }
}

enum ElectricityOutcome: Equatable, Sendable {
    case reading(PowerReading)
    /// 同一房间号命中多个系统编号：必须交给用户确认，绝不代猜。
    case ambiguous([PowerCandidate])
}

/// 唐岛湾宿舍剩余电量的原生只读查询。
///
/// - 只允许 HTTPS，没有明文入口，也没有添加 ATS 例外。
/// - 叶证书 SHA-256 pin 始终是身份锚点；学校证书已过期，只有 Debug / 试点构建
///   才容忍“曾经有效但已过期”的证书。
/// - 每次查询独立建连：不用 Cookie、不落缓存、不跟随重定向、响应上限 1 MiB。
struct ElectricityService: Sendable {
    static let pageURL = ElectricityProtocol.pageURL

    /// 学校现用叶证书的 SHA-256 指纹。证书更新时由维护者同步更新这一处。
    static let pinnedLeafSHA256: Set<String> = [
        "13396c2ea3a31122d6d2e1a02ef6adcee7b30691b16a4d87af8d8dee6a604b8e",
    ]

    static let allowsExpiredCertificate: Bool = {
        #if DEBUG || CAMPUS_POWER_PILOT
        true
        #else
        false
        #endif
    }()

    private var https: PinnedHTTPS {
        PinnedHTTPS(pins: Self.pinnedLeafSHA256, allowsExpiredCertificate: Self.allowsExpiredCertificate)
    }

    private var commonHeaders: [String: String] {
        ["Accept": "text/html,application/xhtml+xml", "Accept-Language": "zh-CN,zh;q=0.9"]
    }

    func buildings() async throws -> [String] {
        let form = try await self.form()
        return form.buildings.map(\.powerTrimmed).filter { !$0.isEmpty }
    }

    func query(building: String, room: String) async throws -> ElectricityOutcome {
        let targetBuilding = building.powerTrimmed
        let targetRoom = room.powerTrimmed
        guard PowerSnapshot.isValidTarget(targetBuilding), PowerSnapshot.isValidTarget(targetRoom) else {
            throw PowerServiceError.invalidQuery
        }

        let form = try await self.form()
        guard form.buildings.contains(where: { $0.powerTrimmed == targetBuilding }) else {
            throw PowerServiceError.invalidQuery
        }
        let body: String
        do {
            body = try ElectricityProtocol.formBody(form, building: targetBuilding, room: targetRoom)
        } catch {
            throw PowerServiceError.invalidQuery
        }

        var headers = commonHeaders
        headers["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8"
        let html = try await postForm(Data(body.utf8), headers: headers)
        let result: ElectricityResult
        do {
            result = try ElectricityProtocol.parseResult(html, requestedRoom: targetRoom)
        } catch {
            throw Self.protocolError(error)
        }
        return try Self.outcome(from: result, building: targetBuilding, room: targetRoom)
    }

    /// 把协议层结果收敛成本地模型，并做最后一道归属校验。
    static func outcome(
        from result: ElectricityResult, building: String, room: String
    ) throws -> ElectricityOutcome {
        if let reading = result.reading {
            let resolvedRoom = reading.room.powerTrimmed
            let resolvedBuilding = reading.building.powerTrimmed.isEmpty
                ? building : reading.building.powerTrimmed
            guard resolvedRoom == room, resolvedBuilding == building,
                  PowerSnapshot.isValidTarget(resolvedRoom),
                  PowerSnapshot.isValidTarget(resolvedBuilding),
                  PowerSnapshot.isValidKwh(reading.kwh)
            else { throw PowerServiceError.invalidResponse }
            return .reading(
                PowerReading(building: resolvedBuilding, room: resolvedRoom,
                             systemNo: reading.systemNo, kwh: reading.kwh)
            )
        }

        let candidates = try result.candidates.map { candidate -> PowerCandidate in
            let systemNo = candidate.systemNo.powerTrimmed
            let candidateBuilding = candidate.building.powerTrimmed
            let candidateRoom = candidate.room.powerTrimmed
            guard PowerSnapshot.isValidTarget(systemNo), PowerSnapshot.isValidTarget(candidateRoom),
                  candidateBuilding.isEmpty || PowerSnapshot.isValidTarget(candidateBuilding)
            else { throw PowerServiceError.invalidResponse }
            return PowerCandidate(systemNo: systemNo, building: candidateBuilding, room: candidateRoom)
        }
        guard !candidates.isEmpty else { throw PowerServiceError.invalidResponse }
        return .ambiguous(candidates)
    }

    // MARK: - 请求

    private func form() async throws -> ElectricityForm {
        let html = try await getForm()
        do {
            return try ElectricityProtocol.parseForm(html)
        } catch {
            throw Self.protocolError(error)
        }
    }

    private func getForm() async throws -> String {
        do {
            return try text(from: await https.get(Self.pageURL, headers: commonHeaders))
        } catch let error as PinnedHTTPSError {
            throw Self.map(error)
        }
    }

    private func postForm(_ body: Data, headers: [String: String]) async throws -> String {
        do {
            return try text(from: await https.post(Self.pageURL, headers: headers, body: body))
        } catch let error as PinnedHTTPSError {
            throw Self.map(error)
        }
    }

    private func text(from response: PinnedHTTPSResponse) throws -> String {
        switch response.status {
        case 200:
            break
        case 300..<400:
            // 学校用 302 要求微信 OAuth；不跟随重定向。
            throw PowerServiceError.authRequired
        default:
            throw PowerServiceError.unavailable
        }
        if let mime = response.mimeType, mime != "text/html", mime != "application/xhtml+xml" {
            throw PowerServiceError.invalidResponse
        }
        guard let text = String(data: response.body, encoding: .utf8), !text.contains("\u{FFFD}") else {
            throw PowerServiceError.invalidResponse
        }
        return text
    }

    private static func map(_ error: PinnedHTTPSError) -> PowerServiceError {
        switch error {
        case .trustRejected: .trustRejected
        case .responseTooLarge: .responseTooLarge
        case .invalidResponse: .invalidResponse
        case .invalidRequest: .invalidQuery
        case .connectionFailed, .timeout: .unavailable
        }
    }

    static func protocolError(_ error: Error) -> PowerServiceError {
        guard let error = error as? ElectricityProtocolException else { return .invalidResponse }
        switch error.kind {
        case .authRequired: return .authRequired
        case .roomNotFound: return .roomNotFound
        case .formatChanged: return .school(error.message)
        }
    }
}
