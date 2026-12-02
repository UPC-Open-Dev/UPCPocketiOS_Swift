import XCTest
@testable import UPCPocket

@MainActor
final class ServiceDirectoryTests: XCTestCase {
    func testSearchAndCategories() {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        XCTAssertEqual(directory.filtered(category: .all, query: "  智慧树  ").map(\.id), ["zhidao", "weizhen"])
        XCTAssertTrue(directory.filtered(category: .life, query: "教室").isEmpty)
        XCTAssertFalse(directory.filtered(category: .official, query: "").contains { $0.id == "classrooms" })
        XCTAssertTrue(directory.filtered(category: .all, query: "不存在的服务").isEmpty)
    }

    func testPinPersistenceAndExplicitEmpty() {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        for item in directory.pinned { directory.togglePin(item) }
        XCTAssertTrue(ServiceDirectory(defaults: defaults).pinned.isEmpty)
        let item = directory.services.first { $0.id == "academic" }!
        directory.togglePin(item)
        XCTAssertEqual(ServiceDirectory(defaults: defaults).pinned.map(\.id), ["academic"])
        directory.togglePin(item)
        XCTAssertTrue(ServiceDirectory(defaults: defaults).pinned.isEmpty)
    }
    func testNativeMapAndPowerRoutesKeepOfficialLinksSeparate() {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        XCTAssertEqual(directory.pinned.map(\.id), ["classrooms", "directory", "calendar", "library"])
        guard let contact = directory.services.first(where: { $0.id == "directory" }),
              case .directory = contact.route else { return XCTFail("通讯录应使用原生路由") }
        let map = directory.filtered(category: .study, query: "校园地图")
        XCTAssertEqual(map.map(\.id), ["campusmap"])
        guard let campusMap = map.first, case .campusMap = campusMap.route else {
            return XCTFail("地图应使用原生路由")
        }
        let power = directory.filtered(category: .life, query: "唐岛湾电量")
        XCTAssertEqual(power.map(\.id), ["power"])
        guard let tangdaowan = power.first, case .power(let portal) = tangdaowan.route else {
            return XCTFail("唐岛湾电量应先打开记录页面")
        }
        XCTAssertEqual(portal.absoluteString, "https://dfcz.upc.edu.cn/ShiYou/Default.aspx")
        XCTAssertFalse(directory.filtered(category: .official, query: "").contains { ["power", "campusmap"].contains($0.id) })
        for (id, expected) in [
            ("gzkpower", "https://gzkdf.upc.edu.cn/acmswx/index.aspx"),
            ("campuscard", "https://mb-xyk.upc.edu.cn/berserker-auth/cas/redirect/wislearn?targetUrl=https%3A%2F%2Fmb-xyk.upc.edu.cn%2Fplat%2F%3Fname%3DloginTransit")
        ] {
            guard let service = directory.services.first(where: { $0.id == id }),
                  case .web(let url) = service.route else { XCTFail("缺少网页入口 \(id)"); continue }
            XCTAssertEqual(url.absoluteString, expected)
        }
    }

}
