import Foundation

/// The school sends identifiers and integral fields as either JSON numbers or text.
struct SchoolField: Decodable {
    let text: String?

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let string = try? value.decode(String.self) {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            text = trimmed.isEmpty ? nil : trimmed
        } else if let number = try? value.decode(Int64.self) {
            text = String(number)
        } else if let number = try? value.decode(Double.self), number.isFinite {
            text = String(number)
        } else {
            text = nil
        }
    }

    var integer: Int? {
        guard let text, let number = Double(text), let value = Int32(exactly: number) else { return nil }
        return Int(value)
    }
}

enum SchoolDocument {
    private struct Envelope<Payload: Decodable>: Decodable {
        let payload: Payload

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            guard let code = try container.decode(SchoolField.self, forKey: .code).integer else {
                throw PocketIssue.invalidResponse
            }
            if code == 10013, decoder.userInfo[.authenticatedSchoolRequest] as? Bool == true {
                throw PocketIssue.authRequired
            }
            guard code == 0 else { throw PocketIssue.upstream }
            payload = try container.decode(Payload.self, forKey: .payload)
        }

        private enum CodingKeys: String, CodingKey { case code = "e", payload = "d" }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, authenticated: Bool) throws -> T {
        let decoder = JSONDecoder()
        decoder.userInfo[.authenticatedSchoolRequest] = authenticated
        do {
            return try decoder.decode(Envelope<T>.self, from: data).payload
        } catch let issue as PocketIssue {
            throw issue
        } catch {
            throw PocketIssue.invalidResponse
        }
    }

    static func normalize(_ body: Data, authenticated: Bool) throws -> Data {
        var start = body.startIndex
        while start < body.endIndex, body[start] == 0xEF || body[start] == 0xE2 {
            let prefix = body.dropFirst(start - body.startIndex)
            guard prefix.starts(with: [0xEF, 0xBB, 0xBF]) || prefix.starts(with: [0xE2, 0x80, 0x8B]) else { break }
            start += 3
        }
        let normalized = body[start...]
        guard !normalized.contains(0), String(data: normalized, encoding: .utf8) != nil else { throw PocketIssue.invalidResponse }
        if authenticated, normalized.first(where: { ![9, 10, 13, 32].contains($0) }) == 60 {
            let prefix = String(decoding: normalized.prefix(8192), as: UTF8.self).lowercased()
            if prefix.contains("cas.upc.edu.cn/cas/login")
                || prefix.firstMatch(of: /<input\b[^>]*type\s*=\s*['"]password['"]/) != nil {
                throw PocketIssue.authRequired
            }
        }
        return normalized
    }

    static func date(_ raw: String) -> Date? {
        guard let parts = raw.wholeMatch(of: /([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})/),
              let year = Int(parts.1), let month = Int(parts.2), let day = Int(parts.3) else { return nil }
        return CampusClock.date(String(format: "%04d-%02d-%02d", year, month, day))
    }

    static func timestamp(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }
}

private extension CodingUserInfoKey {
    static let authenticatedSchoolRequest = CodingUserInfoKey(rawValue: "authenticatedSchoolRequest")!
}
