import Foundation
import XCTest
@testable import UPCPocket

final class SchoolTransportTests: XCTestCase {
    func testOnlyVerifiedCASOriginsAndPathsAreAllowed() {
        XCTAssertTrue(SchoolLoginPolicy.allowsNavigation(SchoolLoginPolicy.url.absoluteString))
        let landing = SchoolLoginPolicy.appOrigin + SchoolLoginPolicy.landingPath
        XCTAssertTrue(SchoolLoginPolicy.isLanding(landing))
        XCTAssertFalse(SchoolLoginPolicy.isLanding(landing + "?ticket=synthetic"))
        for url in [
            "http://cas.upc.edu.cn/cas/login",
            "https://cas.upc.edu.cn:444/cas/login",
            "https://user@cas.upc.edu.cn/cas/login",
            "https://cas.upc.edu.cn/cas/%2e%2e/cas/login",
            "https://cas.upc.edu.cn/cas/../cas/login",
            "https://cas.upc.edu.cn/cas//login",
            "https://cas.upc.edu.cn.evil.invalid/cas/login",
            "https://cas.upc.edu.cn/cas/login?service=https://example.invalid",
            SchoolLoginPolicy.url.absoluteString + "&service=https://example.invalid",
            "https://app.upc.edu.cn/a_upc/api/cas/login?redirect=https://example.invalid",
            "https://app.upc.edu.cn/a_upc/api/cas/login?from=pc",
            "https://app.upc.edu.cn/freeclass/wap/default/search-all"
        ] {
            XCTAssertFalse(SchoolLoginPolicy.allowsNavigation(url), url)
        }
    }

    func testCookiesExpireRotateAndStayWithinDomainAndPath() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func cookie(_ name: String, _ domain: String, _ path: String) throws -> HTTPCookie {
            try XCTUnwrap(HTTPCookie(properties: [.name: name, .value: "v", .domain: domain, .path: path]))
        }
        var jar = SchoolCookies(web: [
            try cookie("root", ".app.upc.edu.cn", "/"),
            try cookie("onlyIndex", "app.upc.edu.cn", SchoolEndpoint.index.rawValue),
            try cookie("wide", ".upc.edu.cn", "/"),
            try cookie("unrelated", "app.upc.edu.cn", "/other"),
            try cookie("cas", "cas.upc.edu.cn", "/")
        ], now: now)
        XCTAssertEqual(try jar.header(for: .index, now: now), "onlyIndex=v; root=v")
        XCTAssertEqual(try jar.header(for: .week, now: now), "root=v")
        XCTAssertThrowsError(try jar.header(for: .classrooms, now: now))
        jar.apply("root=gone; Path=/; Max-Age=0, school=rotated; Max-Age=60", from: .index, now: now)
        XCTAssertEqual(try jar.header(for: .week, now: now), "school=rotated")
        XCTAssertThrowsError(try jar.header(for: .week, now: now.addingTimeInterval(60)))
    }

    func testResponseEnvelopePreservesErrorTypesAndAuthenticationScope() throws {
        struct Reply: Decodable { let value: SchoolField }
        let data = try SchoolDocument.normalize(Data("\u{FEFF}\u{200B}{\"e\":\"0\",\"d\":{\"value\":13}}".utf8), authenticated: true)
        XCTAssertEqual(try SchoolDocument.decode(Reply.self, from: data, authenticated: true).value.integer, 13)
        let expiry = Data(#"{"e":10013,"d":null}"#.utf8)
        XCTAssertThrowsError(try SchoolDocument.decode(Reply.self, from: expiry, authenticated: true)) {
            XCTAssertEqual($0 as? PocketIssue, .authRequired)
        }
        XCTAssertThrowsError(try SchoolDocument.decode(Reply.self, from: expiry, authenticated: false)) {
            XCTAssertEqual($0 as? PocketIssue, .upstream)
        }
        XCTAssertThrowsError(try SchoolDocument.decode(Reply.self, from: Data([0xff]), authenticated: true)) {
            XCTAssertEqual($0 as? PocketIssue, .invalidResponse)
        }
        XCTAssertThrowsError(try SchoolDocument.normalize(Data(#"<html><input type = "password">"#.utf8), authenticated: true)) {
            XCTAssertEqual($0 as? PocketIssue, .authRequired)
        }
    }
}
