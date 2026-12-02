import XCTest
@testable import UPCPocket

final class DirectoryTests: XCTestCase {
    func testBundledDirectoryLoadsAndFilters() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "DirectoryData", withExtension: "json"))
        let directory = try XCTUnwrap(CampusDirectory(data: Data(contentsOf: url)))
        XCTAssertFalse(directory.search(campus: "tdw", keyword: "").isEmpty)
        XCTAssertFalse(directory.search(campus: "gzk", keyword: "").isEmpty)
        XCTAssertTrue(directory.search(campus: "tdw", keyword: "不可能匹配的关键词").isEmpty)
    }

    func testCatalogFiltersAllTermsAndRejectsUnsafeEntries() throws {
        let json = #"{"offices":[{"id":"a","unit":"教务处","aliases":["教务"],"name":"学籍科","campus":"tdw","address":"办公楼","phones":[{"number":"0532-86981600"}],"sources":["https://jwc.upc.edu.cn/list.htm"]},{"id":"b","unit":"学院","name":"办公室","campus":"gzk","phones":[{"number":"86981601"}],"sources":["https://upol.upc.edu.cn/"]}]}"#
        let directory = try XCTUnwrap(CampusDirectory(data: Data(json.utf8)))
        XCTAssertEqual(directory.search(campus: "tdw", keyword: "教务 81600").map(\.id), ["a"])
        XCTAssertTrue(directory.search(campus: "gzk", keyword: "学籍").isEmpty)
        XCTAssertEqual(directory.search(campus: "gzk", keyword: "").count, 1)
        XCTAssertTrue(directory.search(campus: "unknown", keyword: "").isEmpty)
        for invalid in [
            "not json",
            json.replacingOccurrences(of: "https://jwc.upc.edu.cn", with: "http://jwc.upc.edu.cn"),
            json.replacingOccurrences(of: "0532-86981600", with: "13800000000"),
            json.replacingOccurrences(of: #""id":"b""#, with: #""id":"a""#)
        ] {
            XCTAssertNil(CampusDirectory(data: Data(invalid.utf8)))
        }
    }
}
