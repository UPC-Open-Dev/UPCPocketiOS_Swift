import Foundation

enum SchoolLoginPolicy {
    static let appHost = "app.upc.edu.cn"
    static let appOrigin = "https://" + appHost
    private static let casHost = "cas.upc.edu.cn"
    static let landingPath = "/site/weekschedule/index"
    private static let callbackPath = "/a_upc/api/cas/login"
    private static let service = appOrigin + callbackPath + "?redirect=" + appOrigin + landingPath
    private static let encodedService = appOrigin + callbackPath + "?redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fweekschedule%2Findex"
    static let url = URL(string: "https://" + casHost + "/cas/login?service=" + encodedService + "&from=wap&noAutoRedirect=1")!

    static func allowsNavigation(_ raw: String) -> Bool {
        guard let url = parse(raw) else { return false }
        let query = url.queryItems ?? []
        func values(_ key: String) -> [URLQueryItem] { query.filter { $0.name == key } }
        switch url.host?.lowercased() {
        case casHost:
            return url.percentEncodedPath.hasPrefix("/cas/") &&
                values("service").allSatisfy { $0.value == service || $0.value == encodedService }
        case appHost:
            switch url.percentEncodedPath {
            case callbackPath:
                return values("redirect").allSatisfy { $0.value == appOrigin + landingPath }
                    && values("from").allSatisfy { $0.value == "wap" }
            case landingPath, SchoolEndpoint.index.rawValue:
                return true
            default:
                return false
            }
        default:
            return false
        }
    }

    static func isLanding(_ raw: String) -> Bool {
        guard let url = parse(raw) else { return false }
        return url.host?.lowercased() == appHost && url.percentEncodedPath == landingPath
            && !(url.queryItems ?? []).contains { $0.name == "ticket" }
    }

    static func isLoginRedirect(_ location: String) -> Bool {
        allowsNavigation(location) || location == callbackPath || location.hasPrefix(callbackPath + "?")
    }

    static func isBusinessCookie(_ cookie: HTTPCookie) -> Bool { isBusinessDomain(cookie.domain) }

    static func isBusinessDomain(_ domain: String) -> Bool {
        (domain.hasPrefix(".") ? String(domain.dropFirst()) : domain).lowercased() == appHost
    }

    private static func parse(_ raw: String) -> URLComponents? {
        guard raw.utf16.count <= 8192, raw.lowercased().hasPrefix("https://"),
              !raw.utf8.contains(where: { $0 <= 32 || $0 == 92 || $0 == 127 }),
              let absolute = URL(string: raw, encodingInvalidCharacters: false),
              let url = URLComponents(url: absolute,
                                      resolvingAgainstBaseURL: false),
              url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil,
              url.percentEncodedHost?.lowercased() == url.host?.lowercased() else { return nil }
        let path = url.percentEncodedPath
        guard !path.contains("%"), !path.contains("//"),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return url
    }
}

struct SchoolCookies {
    private struct Entry {
        let name: String
        let value: String
        let path: String
        let expiry: Date?
    }

    private static let namePattern = /[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}/
    private static let valuePattern = /[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]{0,4096}/
    private var entries: [Entry] = []

    init(web: [HTTPCookie], now: Date) {
        for cookie in web where SchoolLoginPolicy.isBusinessCookie(cookie) {
            let entry = Entry(name: cookie.name, value: cookie.value, path: cookie.path, expiry: cookie.expiresDate)
            guard Self.accepts(entry), Self.isLive(entry, at: now),
                  !entries.contains(where: { $0.name == entry.name && $0.path == entry.path }) else { continue }
            entries.append(entry)
        }
    }

    func header(for endpoint: SchoolEndpoint, now: Date) throws -> String {
        let header = entries.filter { Self.isLive($0, at: now) && Self.matches(endpoint.rawValue, path: $0.path) }
            .sorted { $0.path.count > $1.path.count }
            .map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        guard endpoint.needsSession, !header.isEmpty, header.utf8.count <= 16_384 else { throw PocketIssue.authRequired }
        return header
    }

    mutating func apply(_ header: String?, from endpoint: SchoolEndpoint, now: Date) {
        entries.removeAll { !Self.isLive($0, at: now) }
        guard endpoint.needsSession, let header else { return }
        // Foundation may join repeated headers with commas. Expires contains a comma but no cookie assignment.
        let separator = /,\s*(?=[!#$%&'*+.^_`|~0-9A-Za-z-]+=)/
        let requestURL = URL(string: SchoolLoginPolicy.appOrigin + endpoint.rawValue)!
        for line in header.split(separator: separator) where line.utf8.count <= 8192 {
            guard let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": String(line)], for: requestURL).first,
                  SchoolLoginPolicy.isBusinessCookie(cookie) else { continue }
            let attributes = line.split(separator: ";").dropFirst().compactMap { part -> (String, String)? in
                let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2 else { return nil }
                return (Self.trim(pair[0]).lowercased(), Self.trim(pair[1]))
            }
            let declaredPath = attributes.last { $0.0 == "path" }?.1
            let path = declaredPath.flatMap { $0.hasPrefix("/") ? $0 : nil }
                ?? String(endpoint.rawValue.prefix(upTo: endpoint.rawValue.lastIndex(of: "/")!))
            let maxAge = attributes.last { $0.0 == "max-age" }.flatMap { Int32($0.1) }
            let expiry = maxAge.map { now.addingTimeInterval(TimeInterval($0)) } ?? cookie.expiresDate
            let entry = Entry(name: cookie.name, value: cookie.value, path: path, expiry: expiry)
            guard Self.accepts(entry) else { continue }
            entries.removeAll { $0.name == entry.name && $0.path == entry.path }
            if Self.isLive(entry, at: now) { entries.append(entry) }
        }
    }

    private static func accepts(_ entry: Entry) -> Bool {
        entry.name.wholeMatch(of: namePattern) != nil && entry.value.wholeMatch(of: valuePattern) != nil
            && [SchoolEndpoint.index, .week].contains { matches($0.rawValue, path: entry.path) }
    }

    private static func matches(_ request: String, path: String) -> Bool {
        path.hasPrefix("/") && (request == path || request.hasPrefix(path.hasSuffix("/") ? path : path + "/"))
    }

    private static func isLive(_ entry: Entry, at now: Date) -> Bool { entry.expiry.map { $0 > now } ?? true }

    private static func trim(_ string: Substring) -> String { string.trimmingCharacters(in: .whitespacesAndNewlines) }
}
