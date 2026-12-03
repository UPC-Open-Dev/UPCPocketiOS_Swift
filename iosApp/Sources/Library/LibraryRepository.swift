import CryptoKit
import Foundation

enum LibraryIssue: LocalizedError, Equatable {
    case disabled, signInRequired, accountChanged, invalidResponse, unavailable, selectionChanged
    case captchaRequired, writeUnknown, duplicateWrite, storage
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .disabled: "此构建尚未开放图书馆预约。"
        case .signInRequired: "图书馆登录已失效，请重新登录。"
        case .accountChanged: "本次登录与本机保存的图书馆账号不一致。请先退出，再切换账号。"
        case .invalidResponse: "无法确认图书馆返回的数据。"
        case .unavailable: "暂时无法连接图书馆座位系统。"
        case .selectionChanged: "座位或时段已变化，请重新选座。"
        case .captchaRequired: "本次预约需要图书馆验证码，尚未提交。"
        case .writeUnknown: "学校没有返回可确认的操作结果。请先刷新「我的预约」核对。"
        case .duplicateWrite: "这项操作的结果尚未确认，请先核对「我的预约」。"
        case .storage: "无法访问钥匙串中的图书馆会话。"
        case .rejected(let message): message
        }
    }
}

struct LibraryUser: Codable, Equatable {
    let id: String
    let username: String
    let name: String
}

struct LibrarySession: Codable, Equatable {
    let user: LibraryUser
    let token: String
}

struct LibraryBuilding: Identifiable, Hashable {
    let id: String
    let name: String
}

struct LibraryFilters {
    let dates: [String]
    let buildings: [LibraryBuilding]
}

struct LibraryRoom: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let floor: Int?
}

struct LibrarySeat: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let row: Int
    let column: Int
    let enabled: Bool
    let campusOnly: Bool
    let status: String

    var selectable: Bool { enabled && !campusOnly && ["FREE", "YESSELECT"].contains(status) }
    var statusLabel: String {
        switch status {
        case "FREE", "YESSELECT": selectable ? "可选" : "不可选"
        case "BOOKED": "已预约"
        case "IN_USE": "使用中"
        case "AWAY": "暂离"
        default: "不可选"
        }
    }
}

struct LibraryLayout {
    let rows: Int
    let columns: Int
    let seats: [LibrarySeat]
}

struct LibraryTime: Identifiable, Hashable, Codable {
    let id: String
    let label: String
}

struct LibraryReservation: Identifiable, Hashable {
    let id: String
    let date: String
    let begin: String
    let end: String
    let location: String
    let status: String

    let seatID: String?
    let roomID: String?
    let roomName: String?
    let seatName: String?

    var isActive: Bool { ["RESERVE", "CHECK_IN", "AWAY"].contains(status) }

    func matches(_ booking: LibraryBooking) -> Bool {
        guard isActive, date == booking.date else { return false }
        let recordEnd = Self.minutes(end) ?? Int(end)
        let expectedEnd = Self.minutes(booking.end.label) ?? Int(booking.end.id)
        guard let recordEnd, let expectedEnd, recordEnd >= 0, recordEnd == expectedEnd else { return false }
        let recordStart = Self.minutes(begin) ?? Int(begin)
        let expectedStart = Self.minutes(booking.start.label) ?? Int(booking.start.id)
        if let expectedStart, expectedStart >= 0 {
            guard recordStart == expectedStart else { return false }
        } else {
            // `-1`/`现在` is resolved by the school at submit time, so the stored
            // record starts at the actual clock time instead of the selector id.
            guard Self.isImmediate(booking.start) else { return false }
        }
        if let roomID, roomID != booking.room.id { return false }
        if let seatID { return seatID == booking.seat.id }
        if let recordSeat = seatName {
            guard Self.normalizedLocation(recordSeat) == Self.normalizedLocation(booking.seat.name) else { return false }
            if let roomName { return Self.normalizedLocation(roomName) == Self.normalizedLocation(booking.room.name) }
            return true
        }

        // Older records may only carry the composed location text.
        return Self.location(location, matches: booking)
    }

    private static func isImmediate(_ time: LibraryTime) -> Bool {
        time.id == "-1" || time.id.lowercased() == "now" || time.label == "现在"
    }

    private static func normalizedLocation(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .filter { !$0.isWhitespace }
            .lowercased()
    }

    /// Match the seat name as the trailing token of the location and accept an
    /// optional room/building prefix before it, so `A01`, `示例阅览室 A01` and
    /// `唐岛湾 示例阅览室-A01` match while `A010` or `A01-` do not.
    private static func location(_ value: String, matches booking: LibraryBooking) -> Bool {
        let place = normalizedLocation(value)
        let room = normalizedLocation(booking.room.name)
        let seat = normalizedLocation(booking.seat.name)
        guard !place.isEmpty, !seat.isEmpty,
              let range = place.range(of: seat, options: .backwards),
              range.upperBound == place.endIndex else { return false }
        let prefix = place[..<range.lowerBound]
        if prefix.isEmpty { return true }
        let separators = CharacterSet(charactersIn: "-–—·,，/：:_")
        let trimmed = prefix.trimmingCharacters(in: separators)
        return !room.isEmpty && !trimmed.isEmpty && trimmed.hasSuffix(room)
    }

    private static func minutes(_ time: String) -> Int? {
        let parts = time.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || (parts.count == 3 && parts[2] == "00"),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<60).contains(minute),
              (0..<24).contains(hour) || (hour == 24 && minute == 0) else { return nil }
        return hour * 60 + minute
    }

    var cancellable: Bool { status == "RESERVE" }
    var statusLabel: String {
        switch status {
        case "RESERVE": "已预约"
        case "CHECK_IN": "履约中"
        case "AWAY": "暂离"
        case "COMPLETE": "已履约"
        case "INCOMPLETE": "早退"
        case "MISS": "失约"
        case "CANCEL": "已取消"
        case "STOP": "结束使用"
        default: "待学校确认"
        }
    }
}

struct LibraryHistoryPage {
    let records: [LibraryReservation]
    let total: Int
}

struct LibraryBooking: Hashable, Codable {
    let room: LibraryRoom
    let date: String
    let seat: LibrarySeat
    let start: LibraryTime
    let end: LibraryTime
}


@MainActor
protocol LibraryServing {
    func authenticate(_ token: String, alreadySeatToken: Bool) async throws -> LibrarySession
    func filters(_ token: String) async throws -> LibraryFilters
    func rooms(_ token: String, building: String, date: String) async throws -> [LibraryRoom]
    func layout(_ token: String, room: String, date: String) async throws -> LibraryLayout
    func startTimes(_ token: String, seat: String, date: String) async throws -> [LibraryTime]
    func endTimes(_ token: String, seat: String, date: String, start: String) async throws -> [LibraryTime]
    func reservations(_ token: String, timeout: TimeInterval) async throws -> [LibraryReservation]
    func history(_ token: String, page: Int) async throws -> LibraryHistoryPage
    func requiresCaptcha(_ token: String) async throws -> Bool
    func reserve(_ session: LibrarySession, booking: LibraryBooking) async throws
    func cancel(_ token: String, reservation: String) async throws
}

extension LibraryServing {
    func reservations(_ token: String) async throws -> [LibraryReservation] {
        try await reservations(token, timeout: 20)
    }
}

@MainActor
struct LibraryRepository: LibraryServing {
    typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let enabled: Bool
    private let transport: Transport
    private static let host = "libspace.upc.edu.cn"
    private static let limit = 2 * 1024 * 1024
    // Public request-signing configuration from libseat's client, also used by Android UpcLibrarySigning.
    private static let signingKey = SymmetricKey(data: Data([0x6c, 0x65, 0x6f, 0x73, 0x33, 0x63, 0x72, 0x33, 0x74]))

    init(enabled: Bool = CampusAccess.build.library, transport: Transport? = nil) {
        self.enabled = enabled
        self.transport = transport ?? Self.send
    }

    func authenticate(_ token: String, alreadySeatToken: Bool) async throws -> LibrarySession {
        let seatToken: String
        if alreadySeatToken {
            seatToken = token
        } else {
            let body = try await request("POST", ["rest", "ssoAuth"], token: token, form: ["token": token])
            seatToken = try Self.required(body as? [String: Any], "token")
        }
        guard let user = try await request("GET", ["rest", "v2", "user"], token: seatToken) as? [String: Any] else {
            throw LibraryIssue.invalidResponse
        }
        let username = try Self.required(user, "username")
        return LibrarySession(
            user: LibraryUser(id: try Self.required(user, "id"), username: username, name: Self.text(user["name"]) ?? username),
            token: seatToken
        )
    }

    func filters(_ token: String) async throws -> LibraryFilters {
        guard let body = try await request("GET", ["rest", "v2", "free", "filters"], token: token) as? [String: Any],
              let dates = body["dates"] as? [String], !dates.isEmpty,
              let buildings = body["buildings"] as? [Any], !buildings.isEmpty,
              dates.allSatisfy({ CampusClock.date($0) != nil }) else { throw LibraryIssue.invalidResponse }
        let parsed = try buildings.map { entry -> LibraryBuilding in
            if let pair = entry as? [Any], pair.count >= 2,
               let id = Self.text(pair[0]), let name = Self.text(pair[1]) {
                return LibraryBuilding(id: id, name: name)
            }
            return LibraryBuilding(id: try Self.required(entry as? [String: Any], "id"),
                                   name: try Self.required(entry as? [String: Any], "name"))
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LibraryIssue.invalidResponse }
        return LibraryFilters(dates: Array(Set(dates)).sorted(), buildings: parsed)
    }

    func rooms(_ token: String, building: String, date: String) async throws -> [LibraryRoom] {
        guard let rooms = try await request("GET", ["rest", "v2", "room", "stats2", building, date], token: token) as? [[String: Any]] else {
            throw LibraryIssue.invalidResponse
        }
        let parsed = try rooms.map { room in
            LibraryRoom(id: try Self.required(room, "roomId", "id"), name: try Self.required(room, "room", "roomName", "name"),
                        floor: Self.text(room["floor"]).flatMap(Int.init))
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LibraryIssue.invalidResponse }
        return parsed
    }

    func layout(_ token: String, room: String, date: String) async throws -> LibraryLayout {
        try Self.parseLayout(await request("GET", ["rest", "v2", "room", "layoutByDate", room, date], token: token))
    }

    static func parseLayout(_ data: Any) throws -> LibraryLayout {
        guard let body = data as? [String: Any], let rows = text(body["rows"]).flatMap(Int.init),
              let columns = text(body["cols"]).flatMap(Int.init), (1...200).contains(rows), (1...200).contains(columns),
              let cells = body["layout"] as? [String: [String: Any]] else { throw LibraryIssue.invalidResponse }
        let seats = try cells.compactMap { key, cell -> LibrarySeat? in
            guard (text(cell["type"]) ?? "seat").lowercased() == "seat" else { return nil }
            let position = Int(key)
            let parts = key.split(separator: "_").compactMap { Int($0) }
            guard let row = text(cell["row"]).flatMap(Int.init) ?? position.map({ $0 / 1000 }) ?? parts.first,
                  let column = text(cell["col"]).flatMap(Int.init) ?? position.map({ $0 % 1000 }) ?? (parts.count == 2 ? parts[1] : nil),
                  (0...rows).contains(row), (0...columns).contains(column) else { throw LibraryIssue.invalidResponse }
            return LibrarySeat(id: try required(cell, "id"), name: try required(cell, "name"), row: row, column: column,
                               enabled: flag(cell["enabled"]) == true, campusOnly: flag(cell["local"]) == true,
                               status: text(cell["status"])?.uppercased() ?? "")
        }
        let positions = Set(seats.map { $0.row * 1000 + $0.column })
        guard !seats.isEmpty, positions.count == seats.count, Set(seats.map(\.id)).count == seats.count
        else { throw LibraryIssue.invalidResponse }
        return LibraryLayout(rows: rows, columns: columns, seats: seats.sorted { ($0.row, $0.column) < ($1.row, $1.column) })
    }

    func startTimes(_ token: String, seat: String, date: String) async throws -> [LibraryTime] {
        try Self.times(await request("GET", ["rest", "v2", "startTimesForSeat", seat, date], token: token), "startTimes")
    }

    func endTimes(_ token: String, seat: String, date: String, start: String) async throws -> [LibraryTime] {
        try Self.times(await request("GET", ["rest", "v2", "endTimesForSeat", seat, date, start], token: token), "endTimes")
    }

    func reservations(_ token: String, timeout: TimeInterval) async throws -> [LibraryReservation] {
        let body = try await request("GET", ["rest", "v2", "user", "reservations"], token: token,
                                     timeout: timeout, requiresData: true)
        if body is NSNull { return [] }
        return try Self.reservationRows(body)
    }

    func history(_ token: String, page: Int) async throws -> LibraryHistoryPage {
        let size = 50
        let pageNumber = String(page)
        let body = try await request("GET", ["rest", "v2", "history", pageNumber, String(size)], token: token,
                                     query: ["page": pageNumber, "pageSize": String(size)])
        do {
            return try Self.parseHistory(body, size: size)
        } catch {
            Self.logHistorySchema(body, page: page)
            NSLog("LIBRARY_HISTORY_ERROR %@", String(describing: error))
            throw error
        }
    }

    static func parseHistory(_ body: Any, size: Int = 50) throws -> LibraryHistoryPage {
        if body is NSNull { return LibraryHistoryPage(records: [], total: 0) }
        if let rows = body as? [[String: Any]] {
            let parsed = try reservationRows(rows)
            guard parsed.count <= size else { throw LibraryIssue.invalidResponse }
            return LibraryHistoryPage(records: parsed, total: parsed.count)
        }
        guard let object = body as? [String: Any] else { throw LibraryIssue.invalidResponse }
        let raw = object["reservations"] ?? object["records"] ?? object["list"]
        if raw == nil || raw is NSNull {
            let total = Self.text(object["count"] ?? object["total"] ?? object["totalCount"]).flatMap(Int.init)
            guard total == nil || total == 0 else { throw LibraryIssue.invalidResponse }
            return LibraryHistoryPage(records: [], total: 0)
        }
        guard let rows = raw as? [[String: Any]] else { throw LibraryIssue.invalidResponse }
        let parsed = try reservationRows(rows)
        let reported = Self.text(object["count"] ?? object["total"] ?? object["totalCount"]).flatMap(Int.init)
        guard parsed.count <= size, reported == nil || reported! >= 0 else { throw LibraryIssue.invalidResponse }
        // Some deployments report a page-local or stale count. Showing the rows
        // that were actually returned is safer than failing the whole list.
        return LibraryHistoryPage(records: parsed, total: max(reported ?? parsed.count, parsed.count))
    }

    /// Log only field names and value types when the school changes the history
    /// payload. Record contents and tokens are never logged.
    static func logHistorySchema(_ body: Any, page: Int) {
        func shape(_ value: Any) -> String {
            switch value {
            case is NSNull: "null"
            case is [String: Any]: "object"
            case is [Any]: "array"
            case is String: "string"
            case is NSNumber: "number"
            default: "other"
            }
        }
        var parts = ["page=\(page)", "type=\(shape(body))"]
        if let object = body as? [String: Any] {
            parts.append("keys=\(object.keys.sorted().joined(separator: ","))")
            for key in ["reservations", "records", "list", "count", "total"] where object[key] != nil {
                parts.append("\(key)=\(shape(object[key]!))")
            }
            if let reported = Self.text(object["count"] ?? object["total"] ?? object["totalCount"]).flatMap(Int.init) {
                parts.append("countValue=\(reported)")
            }
            let rows = (object["reservations"] ?? object["records"] ?? object["list"]) as? [Any]
            if let rows {
                parts.append("rows=\(rows.count)")
                if let first = rows.first as? [String: Any] {
                    parts.append("rowKeys=\(first.keys.sorted().joined(separator: ","))")
                }
                let required = ["id", "date", "begin", "end", "loc"]
                var issues: [String] = []
                for (index, item) in rows.enumerated() {
                    guard let row = item as? [String: Any] else {
                        issues.append("row\(index):notObject")
                        continue
                    }
                    let missing = required.filter { key in
                        let value = key == "loc" ? (row["loc"] ?? row["location"]) : row[key]
                        guard let raw = Self.text(value) else { return true }
                        return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }
                    if !missing.isEmpty { issues.append("row\(index):missing=\(missing.joined(separator: ","))") }
                }
                let ids = rows.compactMap { ($0 as? [String: Any]).flatMap { Self.text($0["id"]) } }
                if Set(ids).count != ids.count { issues.append("duplicateIds") }
                if !issues.isEmpty { parts.append("issues=\(issues.joined(separator: ";"))") }
            }
        } else if let rows = body as? [Any] {
            parts.append("rows=\(rows.count)")
            if let first = rows.first as? [String: Any] {
                parts.append("rowKeys=\(first.keys.sorted().joined(separator: ","))")
            }
        }
        NSLog("LIBRARY_HISTORY_SCHEMA %@", parts.joined(separator: " "))
    }

    private static func reservationRows(_ body: Any) throws -> [LibraryReservation] {
        guard let rows = body as? [[String: Any]] else { throw LibraryIssue.invalidResponse }
        let parsed = try rows.map { row in
            LibraryReservation(id: try required(row, "id"), date: try required(row, "date", "onDate"),
                               begin: try required(row, "begin"), end: try required(row, "end"),
                               location: try required(row, "location", "loc"), status: text(row["stat"] ?? row["status"])?.uppercased() ?? "",
                               seatID: text(row["seatId"]), roomID: text(row["roomId"]),
                               roomName: text(row["roomName"] ?? row["room"]),
                               seatName: text(row["seatName"] ?? row["seatNo"]))
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LibraryIssue.invalidResponse }
        return parsed
    }

    func requiresCaptcha(_ token: String) async throws -> Bool {
        let body = try await request("GET", ["rest", "v2", "settings"], token: token, tokenInQuery: false)
        guard let response = body as? [String: Any], let enabled = Self.flag(response["isCaptchaOpen"]) else {
            throw LibraryIssue.invalidResponse
        }
        return enabled
    }

    func reserve(_ session: LibrarySession, booking: LibraryBooking) async throws {
        _ = try await request("POST", ["rest", "v2", "freeBook"], token: session.token, form: [
            "startTime": booking.start.id == "now" ? "-1" : booking.start.id, "endTime": booking.end.id,
            "seat": booking.seat.id, "date": booking.date, "userId": session.user.id,
            "username": session.user.username, "authid": ""
        ], write: true)
    }

    func cancel(_ token: String, reservation: String) async throws {
        _ = try await request("GET", ["rest", "v2", "cancel", reservation], token: token, write: true)
    }

    private func request(_ method: String, _ path: [String], token: String, form: [String: String]? = nil,
                         tokenInQuery: Bool = true, query: [String: String] = [:], write: Bool = false,
                         timeout: TimeInterval = 20, requiresData: Bool = false) async throws -> Any {
        guard enabled else { throw LibraryIssue.disabled }
        guard !token.isEmpty, token.utf8.count <= 4096,
              token.utf8.allSatisfy({ (33...126).contains($0) }),
              path.allSatisfy(Self.isPathComponent) else { throw LibraryIssue.invalidResponse }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = Self.host
        parts.path = "/" + path.joined(separator: "/")
        var query = query
        if tokenInQuery { query["token"] = token }
        if !query.isEmpty { parts.percentEncodedQuery = Self.formEncode(query) }
        guard let url = parts.url else { throw LibraryIssue.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        let id = UUID().uuidString.lowercased()
        let timestamp = Int64(Date.now.timeIntervalSince1970 * 1000)
        for (key, value) in [
            "Authorization": token, "Accept": "application/json", "loginType": "PC",
            "X-request-id": id, "X-request-date": String(timestamp),
            "X-hmac-request-key": Self.sign(method: method, id: id, timestamp: timestamp),
            "Cache-Control": "no-store"
        ] { request.setValue(value, forHTTPHeaderField: key) }
        if let form {
            request.httpBody = Data(Self.formEncode(form).utf8)
            request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        }

        let (bytes, response): (Data, HTTPURLResponse)
        do {
            (bytes, response) = try await transport(request)
        } catch {
            if write { throw LibraryIssue.writeUnknown }
            if error is CancellationError { throw error }
            throw (error as? LibraryIssue) ?? LibraryIssue.unavailable
        }
        if [401, 403].contains(response.statusCode) { throw LibraryIssue.signInRequired }
        guard (200..<300).contains(response.statusCode), bytes.count <= Self.limit else {
            throw write ? LibraryIssue.writeUnknown : LibraryIssue.unavailable
        }
        return try Self.parseEnvelope(bytes, write: write, requiresData: requiresData)
    }

    static func parseEnvelope(_ bytes: Data, write: Bool, requiresData: Bool = false) throws -> Any {
        let unconfirmed: LibraryIssue = write ? .writeUnknown : .invalidResponse
        guard let root = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw unconfirmed }
        let code = text(root["code"]).flatMap(Int.init)
        if code == 12 { throw LibraryIssue.signInRequired }
        let status = text(root["status"])?.lowercased()
        if flag(root["status"]) == false || flag(root["success"]) == false || ["fail", "error", "failure"].contains(status ?? "") {
            throw LibraryIssue.rejected(text(root["message"]).map { String($0.prefix(160)) } ?? "图书馆拒绝了这项操作。")
        }
        if let code, ![0, 200].contains(code) {
            if write { throw unconfirmed }
            throw LibraryIssue.rejected(text(root["message"]).map { String($0.prefix(160)) } ?? "图书馆拒绝了这项操作。")
        }
        let confirmed = flag(root["status"]) == true || flag(root["success"]) == true || status == "success" || code == 0 || code == 200
        guard confirmed || (!write && root["data"] != nil) else { throw unconfirmed }
        if let data = root["data"] { return data }
        if requiresData { throw unconfirmed }
        return NSNull()
    }

    static func sign(method: String, id: String, timestamp: Int64) -> String {
        let message = Data("seat::\(id)::\(timestamp)::\(method)".utf8)
        return HMAC<SHA256>.authenticationCode(for: message, using: signingKey)
            .map { String(format: "%02x", $0) }.joined()
    }

    private static func formEncode(_ fields: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowed)?.replacingOccurrences(of: "%20", with: "+") ?? ""
        }
        return fields.sorted { $0.key < $1.key }.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&")
    }

    private static func isPathComponent(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 80 && value != "." && value != ".."
            && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 58, 95].contains($0) }
    }

    private static func text(_ value: Any?) -> String? {
        let raw = (value as? String) ?? (value as? NSNumber)?.stringValue
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }

    private static func required(_ object: [String: Any]?, _ keys: String...) throws -> String {
        for key in keys {
            if let value = text(object?[key]), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        throw LibraryIssue.invalidResponse
    }

    private static func flag(_ input: Any?) -> Bool? {
        switch text(input)?.lowercased() {
        case "true", "1": true
        case "false", "0": false
        default: nil
        }
    }

    private static func times(_ value: Any, _ key: String) throws -> [LibraryTime] {
        guard let rows = (value as? [String: Any])?[key] as? [[String: Any]] else { throw LibraryIssue.invalidResponse }
        let parsed = try rows.map { row in
            let id = try required(row, "id")
            return LibraryTime(id: id, label: text(row["value"]) ?? id)
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LibraryIssue.invalidResponse }
        return parsed
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 25
        return URLSession(configuration: config, delegate: LibraryNoRedirect(), delegateQueue: nil)
    }()

    private static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw LibraryIssue.invalidResponse }
        guard http.expectedContentLength <= limit else { throw LibraryIssue.invalidResponse }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw LibraryIssue.invalidResponse }
            data.append(byte)
        }
        return (data, http)
    }
}

private final class LibraryNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
