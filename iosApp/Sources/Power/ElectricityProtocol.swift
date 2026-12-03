import Foundation

/// 唐岛湾宿舍电费查询（`dfcz.upc.edu.cn`，ASP.NET WebForms）的页面契约。
///
/// 请求链（只读）：
/// 1. `GET /ShiYou/Default.aspx?code=0`：`code` 缺失会 302 回微信 OAuth；
///    服务端不校验它的值，表单里带 `__VIEWSTATE` / `__VIEWSTATEGENERATOR` /
///    `__EVENTVALIDATION` 与楼号下拉。
/// 2. `POST` 同一地址，字段 `lou`、`yonghu`、`chaxun=查询` 加三个隐藏字段。
/// 3. 命中唯一房间时出现 `yongdianGrid`；命中多个房间时出现 `yonghuGridView` 候选表。
///
/// 学校按模糊匹配选房：输入 `101` 可能返回 `1101` 与 `商铺101`。因此必须用用户输入
/// 做精确比对，只要不能确认读数归属就只展示候选，绝不代猜。
enum ElectricityProtocol {
    static let pageURL = URL(string: "https://dfcz.upc.edu.cn/ShiYou/Default.aspx?code=0")!
    static let neutralCode = "0"

    private static let maxPageLength = 1_048_576
    private static let maxFieldLength = 64

    // MARK: - 表单

    static func parseForm(_ html: String) throws -> ElectricityForm {
        try rejectOversized(html)
        if html.contains("open.weixin.qq.com") && !html.contains("id=\"form1\"") {
            throw ElectricityProtocolException(
                kind: .authRequired, message: "学校电费页面要求先完成微信授权，当前会话不可用"
            )
        }
        guard let viewState = hidden(html, "__VIEWSTATE"),
              let validation = hidden(html, "__EVENTVALIDATION"),
              html.contains("id=\"form1\"")
        else {
            throw ElectricityProtocolException(kind: .formatChanged, message: "学校电费页面结构已变化，暂时无法查询")
        }
        let buildings = matches(optionPattern, in: html).compactMap { result -> String? in
            guard let range = Range(result.range(at: 1), in: html) else { return nil }
            let value = decodeEntities(String(html[range])).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        guard !buildings.isEmpty else {
            throw ElectricityProtocolException(kind: .formatChanged, message: "学校电费页面没有返回楼号列表，稍后再试")
        }
        return ElectricityForm(
            viewState: viewState,
            viewStateGenerator: hidden(html, "__VIEWSTATEGENERATOR") ?? "",
            eventValidation: validation,
            buildings: buildings
        )
    }

    static func formBody(_ form: ElectricityForm, building: String, room: String) throws -> String {
        guard !building.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              building.count <= maxFieldLength, room.count <= maxFieldLength
        else {
            throw ElectricityProtocolException(kind: .formatChanged, message: "楼号或房间号无效")
        }
        let fields = [
            ("__VIEWSTATE", form.viewState),
            ("__VIEWSTATEGENERATOR", form.viewStateGenerator),
            ("__EVENTVALIDATION", form.eventValidation),
            ("lou", building),
            ("yonghu", room),
            ("chaxun", "查询"),
        ]
        return fields.map { "\(encodeComponent($0.0))=\(encodeComponent($0.1))" }.joined(separator: "&")
    }

    // MARK: - 结果

    static func parseResult(_ html: String, requestedRoom: String) throws -> ElectricityResult {
        try rejectOversized(html)
        let requested = requestedRoom.trimmingCharacters(in: .whitespacesAndNewlines)
        let grid = try parseGrid(html)
        let candidates = parseCandidates(html)

        if !candidates.isEmpty {
            let exact = candidates.filter {
                $0.room.trimmingCharacters(in: .whitespacesAndNewlines) == requested
            }
            // 只有“候选表恰好一条与输入一致”且“电量表也明确写成该房间”时才接受读数。
            if exact.count == 1, let plotted = grid,
               plotted.room.trimmingCharacters(in: .whitespacesAndNewlines) == requested {
                let hit = exact[0]
                return ElectricityResult(
                    reading: ElectricityReading(
                        building: hit.building, room: hit.room, systemNo: hit.systemNo, kwh: plotted.kwh
                    ),
                    candidates: []
                )
            }
            // 模糊命中、缺读数或归属不明，一律交给用户确认。
            return ElectricityResult(reading: nil, candidates: candidates)
        }

        if let grid {
            let room = grid.room.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !room.isEmpty else {
                // 页面给了电量却没写房间号：无法证明这条读数属于本次输入。
                throw ElectricityProtocolException(kind: .formatChanged, message: "学校页面未标明读数所属房间，未显示结果")
            }
            guard room == requested else {
                return ElectricityResult(
                    reading: nil,
                    candidates: [
                        ElectricityCandidate(systemNo: grid.systemNo, building: grid.building, room: grid.room)
                    ]
                )
            }
            return ElectricityResult(reading: grid, candidates: [])
        }

        throw ElectricityProtocolException(kind: .roomNotFound, message: "没有找到该房间，请核对楼号与房间号")
    }

    static func parseKwh(_ raw: String) throws -> String {
        let text = decodeEntities(raw)
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = regex("^([0-9]+(?:\\.[0-9]+)?)\\s*度$")
            .firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else {
            throw ElectricityProtocolException(kind: .formatChanged, message: "剩余电量字段格式已变化，请稍后重试")
        }
        return String(text[range])
    }

    // MARK: - 解析辅助

    private static func parseGrid(_ html: String) throws -> ElectricityReading? {
        guard let table = table(byID: "yongdianGrid", in: html) else { return nil }
        let cells = cells(table)
        guard let labelIndex = cells.firstIndex(where: { $0.contains("当前剩余电量") }),
              labelIndex + 1 < cells.count
        else {
            throw ElectricityProtocolException(kind: .formatChanged, message: "学校电费页面已变化，未能读到剩余电量")
        }
        let hidden = Array(cells.dropFirst(labelIndex + 2)).filter { !$0.isEmpty }
        return ElectricityReading(
            building: "",
            room: hidden.count > 1 ? hidden[1] : "",
            systemNo: hidden.first ?? "",
            kwh: try parseKwh(cells[labelIndex + 1])
        )
    }

    private static func parseCandidates(_ html: String) -> [ElectricityCandidate] {
        guard let table = table(byID: "yonghuGridView", in: html) else { return [] }
        var result: [ElectricityCandidate] = []
        for row in matches(rowPattern, in: table) {
            guard let range = Range(row.range(at: 1), in: table) else { continue }
            let cells = cells(String(table[range]))
            guard cells.count >= 3, !cells.contains(where: { $0.contains("系统编号") }) else { continue }
            let systemNo = cells[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let building = cells[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let room = cells[2].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !systemNo.isEmpty, !room.isEmpty else { continue }
            result.append(ElectricityCandidate(systemNo: systemNo, building: building, room: room))
        }
        return result
    }

    private static func hidden(_ html: String, _ name: String) -> String? {
        let pattern = "name=\"" + NSRegularExpression.escapedPattern(for: name) + "\"[^>]*value=\"([^\"]*)\""
        guard let match = regex(pattern, options: .caseInsensitive)
            .firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html)
        else { return nil }
        return decodeEntities(String(html[range]))
    }

    /// 表格内容止于 id 所在 `<table>` 之后的第一个 `</table>`，不跨表读取。
    private static func table(byID id: String, in html: String) -> String? {
        let pattern = "<table[^>]*id=\"" + NSRegularExpression.escapedPattern(for: id) + "\"[^>]*>"
        guard let open = regex(pattern, options: .caseInsensitive)
            .firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let openRange = Range(open.range, in: html),
              let end = html.range(of: "</table>", options: .caseInsensitive, range: openRange.upperBound..<html.endIndex)
        else { return nil }
        return String(html[openRange.lowerBound..<end.upperBound])
    }

    private static func cells(_ fragment: String) -> [String] {
        matches(cellPattern, in: fragment).compactMap { result in
            guard let range = Range(result.range(at: 1), in: fragment) else { return nil }
            return stripTags(String(fragment[range]))
        }
    }

    private static func stripTags(_ raw: String) -> String {
        let stripped = tagPattern.stringByReplacingMatches(
            in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: " "
        )
        return decodeEntities(stripped)
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func rejectOversized(_ html: String) throws {
        guard html.utf8.count <= maxPageLength else {
            throw ElectricityProtocolException(kind: .formatChanged, message: "学校电费页面响应过大，请稍后重试")
        }
    }

    /// 与共享模块的 `encodeFormComponent` 一致：仅保留 `A-Za-z0-9-_.*`，空格转 `+`。
    private static func encodeComponent(_ value: String) -> String {
        var output = ""
        for byte in value.utf8 {
            switch byte {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x5F, 0x2E, 0x2A:
                output.append(Character(UnicodeScalar(byte)))
            case 0x20:
                output.append("+")
            default:
                output += String(format: "%%%02X", byte)
            }
        }
        return output
    }

    private static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // 模式全部是文件内常量，失败属于编程错误。
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func matches(_ expression: NSRegularExpression, in text: String) -> [NSTextCheckingResult] {
        expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static let optionPattern = regex("<option\\s+value=\"([^\"]+)\"")
    private static let rowPattern = regex("<tr[^>]*>(.*?)</tr>", options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let cellPattern = regex("<td[^>]*>(.*?)</td>", options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let tagPattern = regex("<[^>]+>", options: [.caseInsensitive, .dotMatchesLineSeparators])
}

struct ElectricityForm: Equatable, Sendable {
    let viewState: String
    let viewStateGenerator: String
    let eventValidation: String
    let buildings: [String]
}

struct ElectricityCandidate: Identifiable, Equatable, Sendable {
    let systemNo: String
    let building: String
    let room: String
    var id: String { "\(systemNo)|\(room)" }
}

struct ElectricityReading: Equatable, Sendable {
    let building: String
    let room: String
    let systemNo: String
    let kwh: String
}

struct ElectricityResult: Equatable, Sendable {
    let reading: ElectricityReading?
    let candidates: [ElectricityCandidate]
}

enum ElectricityProtocolError: String, Error, Equatable {
    case authRequired = "AUTH_REQUIRED"
    case formatChanged = "FORMAT_CHANGED"
    case roomNotFound = "ROOM_NOT_FOUND"
}

struct ElectricityProtocolException: LocalizedError, Equatable {
    let kind: ElectricityProtocolError
    let message: String
    var errorDescription: String? { message }
}
