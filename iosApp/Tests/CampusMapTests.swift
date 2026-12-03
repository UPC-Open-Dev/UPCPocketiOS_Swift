import XCTest
@testable import UPCPocket

final class CampusMapTests: XCTestCase {
    func testBundledMapFindsCampusesAndPlansCyclingWithWalkingTail() throws {
        let bundleDirectory = "CampusMapResources"
        let url = try XCTUnwrap(Bundle.main.url(forResource: "campus_map", withExtension: "json", subdirectory: bundleDirectory))
        let map = try CampusMap(data: Data(contentsOf: url))

        XCTAssertEqual(Set(map.campuses.map(\.id)), ["tdw", "gzk"])
        XCTAssertFalse(map.search(campus: "tdw", query: "图书馆").isEmpty)

        let route = try map.routePlaces(campus: "tdw", startPlaceId: "south-gate", startPoint: nil,
                                     endPlaceId: "stadium-tennis", bike: true)
        XCTAssertGreaterThan(route.meters, 100)
        XCTAssertGreaterThanOrEqual(route.walkFromIndex, 0)
        XCTAssertLessThan(Int(route.walkFromIndex), route.points.count - 1)
        XCTAssertNotNil(route.destinationEntrance)

        let dorm = try map.routePlaces(campus: "tdw", startPlaceId: "dorm-1", startPoint: nil,
                                                endPlaceId: "south-gate", bike: true)
        XCTAssertGreaterThan(dorm.bikeFromIndex, 0)
        XCTAssertLessThan(Int(dorm.bikeFromIndex), dorm.points.count - 1)

        for name in ["CampusMap-Provenance", "CampusMap-ODbL", "CampusMap-MIT"] {
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: bundleDirectory))
        }
    }

    private let campus = #"{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[{"id":"p","name":"图书馆","kind":"building","aliases":["图书"],"point":[0.001,0.001],"confidence":"osm"}],"network":{"nodes":[{"id":"a","point":[0.001,0.001]},{"id":"b","point":[0.0011,0.001]},{"id":"c","point":[0.0012,0.001]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"b","to":"c","walk":true,"bike":false}]}}"#

    func testDirectedRoadBicycleHandoffAndMidEdgeProjection() throws {
        let map = try fixture(campus)
        XCTAssertEqual(map.search(campus: "tdw", query: "图书").first?.name, "图书馆")
        XCTAssertTrue(map.search(campus: "other", query: "图书").isEmpty)
        let start = MapPoint(lon: 0.001, lat: 0.001)
        let end = MapPoint(lon: 0.0012, lat: 0.001)
        let route = try map.route(campus: "tdw", start: start, end: end, bike: true)
        XCTAssertEqual(route.walkFromIndex, 1)
        expect(.cacheMissing) { try map.route(campus: "tdw", start: end, end: start, bike: false) }
        expect(.invalidInput) { try map.route(campus: "tdw", start: MapPoint(lon: 2, lat: 2), end: start, bike: false) }
        let earlier = MapPoint(lon: 0.00102, lat: 0.001)
        let later = MapPoint(lon: 0.00108, lat: 0.001)
        XCTAssertGreaterThan(try map.route(campus: "tdw", start: earlier, end: later, bike: false).meters, 0)
        expect(.cacheMissing) { try map.route(campus: "tdw", start: later, end: earlier, bike: false) }
        XCTAssertThrowsError(try CampusMap(data: Data("{}".utf8)))
    }

    func testCrossingWithoutSharedNodeStaysDisconnected() throws {
        let raw = #"{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[],"network":{"nodes":[{"id":"a","point":[0.001,0.002]},{"id":"b","point":[0.003,0.002]},{"id":"c","point":[0.002,0.001]},{"id":"d","point":[0.002,0.003]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"c","to":"d","walk":true,"bike":false}]}}"#
        let map = try fixture(raw)
        let start = MapPoint(lon: 0.0015, lat: 0.002)
        let end = MapPoint(lon: 0.002, lat: 0.0028)
        for bike in [true, false] { expect(.cacheMissing) { try map.route(campus: "tdw", start: start, end: end, bike: bike) } }
    }

    func testSnapAtJunctionAllowsAnotherOutgoingRoad() throws {
        let fork = campus.replacingOccurrences(of: "[0.0012,0.001]", with: "[0.001,0.0012]")
            .replacingOccurrences(of: #""from":"b","to":"c""#, with: #""from":"a","to":"c""#)
        let map = try fixture(fork)
        let junction = MapPoint(lon: 0.001, lat: 0.001)
        let destination = MapPoint(lon: 0.001, lat: 0.0012)
        XCTAssertEqual(try map.route(campus: "tdw", start: junction, end: destination, bike: false).points, [junction, destination])
        expect(.cacheMissing) { try map.route(campus: "tdw", start: destination, end: junction, bike: false) }
    }

    func testChoosesReachableSurveyedEntranceAndRejectsUntrustedEndpoint() throws {
        let raw = #"{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[{"id":"building","name":"教学楼","kind":"building","aliases":[],"point":[0.002,0.002],"confidence":"osm"},{"id":"untrusted","name":"待核地点","kind":"building","aliases":[],"point":[0.001,0.001],"confidence":"estimated"},{"id":"near","name":"断路入口","kind":"entrance","aliases":[],"point":[0.001,0.002],"accessPoint":[0.001,0.002],"parentId":"building","confidence":"surveyed"},{"id":"far","name":"可达入口","kind":"entrance","aliases":[],"point":[0.002,0.001],"accessPoint":[0.002,0.001],"parentId":"building","confidence":"surveyed"}],"network":{"nodes":[{"id":"a","point":[0.001,0.001]},{"id":"b","point":[0.002,0.001]},{"id":"c","point":[0.001,0.002]},{"id":"d","point":[0.002,0.002]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"c","to":"d","walk":true,"bike":true}]}}"#
        let map = try fixture(raw)
        let start = MapPoint(lon: 0.001, lat: 0.001)
        XCTAssertEqual(try map.routePlaces(campus: "tdw", startPlaceId: nil, startPoint: start,
                                           endPlaceId: "building", bike: false).destinationEntrance, "可达入口")
        expect(.cacheMissing) {
            try map.routePlaces(campus: "tdw", startPlaceId: nil, startPoint: start, endPlaceId: "untrusted", bike: false)
        }
    }

    private func fixture(_ campus: String) throws -> CampusMap {
        let campuses = ["tdw", "gzk"].map { campus.replacingOccurrences(of: "%s", with: $0) }.joined(separator: ",")
        return try CampusMap(data: Data("{\"version\":1,\"campuses\":[\(campuses)]}".utf8))
    }

    private func expect(_ issue: PocketIssue, file: StaticString = #filePath, line: UInt = #line, _ route: () throws -> MapRoute) {
        XCTAssertThrowsError(try route(), file: file, line: line) {
            XCTAssertEqual($0 as? PocketIssue, issue, file: file, line: line)
        }
    }

    func testPlaceBrowserIncludesEveryMappedPlaceInBothCampuses() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "campus_map", withExtension: "json",
                                                subdirectory: "CampusMapResources"))
        let map = try CampusMap(data: Data(contentsOf: url))
        for campus in map.campuses {
            let groups = CampusMapPlaceGroup.make(from: campus.places)
            let browsable = groups.flatMap(\.places).map(\.id).sorted()
            let mapped = campus.places.filter { $0.point != nil }.map(\.id).sorted()
            XCTAssertEqual(browsable, mapped, campus.name)
            XCTAssertGreaterThan(groups.first { $0.category == .residence }?.places.count ?? 0, 8, campus.name)
        }
    }

    func testRouteProgressFindsTurnAndArrivalOnAnLShapedPath() throws {
        let origin = MapPoint(lon: 120, lat: 35)
        let corner = MapPoint(lon: 120, lat: 35.00054)
        let destination = MapPoint(lon: 120.00066, lat: 35.00054)
        let route = MapRoute(points: [origin, corner, destination], meters: 120, seconds: 89,
                             bikeFromIndex: -1, walkFromIndex: -1, destinationEntrance: nil)
        let geometry = try XCTUnwrap(CampusRouteProgress(route: route))

        let initial = geometry.position(at: MapPoint(lon: 120, lat: 35.00018), near: 0, maximumAdvance: 65)
        let turn = geometry.nextStep(after: initial.alongRoute)
        XCTAssertEqual(turn.action, .right)
        XCTAssertEqual(turn.distance, 40, accuracy: 1)
        XCTAssertEqual(initial.distanceFromRoute, 0, accuracy: 0.01)

        let finish = geometry.position(at: destination, near: 70, maximumAdvance: 65)
        XCTAssertEqual(finish.alongRoute, geometry.length, accuracy: 0.01)
        XCTAssertEqual(finish.distanceToEnd, 0, accuracy: 0.01)
        XCTAssertEqual(geometry.nextStep(after: finish.alongRoute).action, .destination)
    }

    func testProgressStaysOnCurrentLegWhenRouteDoublesBack() throws {
        let route = MapRoute(points: [
            MapPoint(lon: 120, lat: 35),
            MapPoint(lon: 120, lat: 35.001),
            MapPoint(lon: 120.00007, lat: 35.001),
            MapPoint(lon: 120.00007, lat: 35)
        ], meters: 230, seconds: 168, bikeFromIndex: -1, walkFromIndex: -1, destinationEntrance: nil)
        let geometry = try XCTUnwrap(CampusRouteProgress(route: route))
        let current = geometry.position(at: MapPoint(lon: 120.00006, lat: 35.0002), near: 18, maximumAdvance: 65)
        XCTAssertEqual(current.alongRoute, 22, accuracy: 1)
        XCTAssertGreaterThan(current.distanceFromRoute, 4)
    }

    func testHeadingUpProjectsEastAheadAndWrapsCompassAtNorth() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "campus_map", withExtension: "json",
                                                subdirectory: "CampusMapResources"))
        let map = try CampusMap(data: Data(contentsOf: url))
        let campus = try XCTUnwrap(map.campuses.first)
        let center = MapPoint(lon: 120.173, lat: 35.939)
        let east = MapPoint(lon: 120.1733, lat: 35.939)
        let viewport = CampusMapViewport(campus: campus, fitting: [center])
        let northUp = viewport.projection(size: CGSize(width: 390, height: 750), scale: 1,
                                          offset: .zero, heading: 0, padding: .zero)
        let headingUp = viewport.projection(size: CGSize(width: 390, height: 750), scale: 1,
                                            offset: .zero, heading: 90, padding: .zero)
        XCTAssertGreaterThan(northUp(east).x, northUp(center).x)
        XCTAssertEqual(headingUp(east).x, headingUp(center).x, accuracy: 0.01)
        XCTAssertLessThan(headingUp(east).y, headingUp(center).y)
        XCTAssertEqual(CampusRouteProgress.headingChange(from: 358, to: 2), 4)
    }
}
