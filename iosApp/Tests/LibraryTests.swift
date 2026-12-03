import Foundation
import XCTest
@testable import UPCPocket

@MainActor
final class LibraryTests: XCTestCase {
    func testLoginPolicyOnlyAcceptsVerifiedSchoolOrigins() {
        XCTAssertTrue(LibraryLoginPolicy.allows(LibraryLoginPolicy.entry))
        let callback = "https://libspace.upc.edu.cn/remote/static/casAuth/getServiceByVerifyTicket/casLogin"
        let validCAS = URL(string: "https://cas.upc.edu.cn/cas/login?service=\(callback)")!
        XCTAssertTrue(LibraryLoginPolicy.allows(validCAS))
        XCTAssertFalse(LibraryLoginPolicy.allows(URL(string: "https://cas.upc.edu.cn/cas/login?service=https://example.test")!))
        XCTAssertFalse(LibraryLoginPolicy.allows(URL(string: "https://libspace.upc.edu.cn.example.test/libseat/")!))
        XCTAssertFalse(LibraryLoginPolicy.allows(URL(string: "https://libspace.upc.edu.cn:444/libseat/")!))
        XCTAssertEqual(LibraryLoginPolicy.appToken(URL(string: "https://libspace.upc.edu.cn/libseat/#/login?token=fixture%2Bvalue")!), "fixture+value")
        XCTAssertNil(LibraryLoginPolicy.appToken(URL(string: "https://libspace.upc.edu.cn/libseat/?token=one#/login?token=two")!))
        XCTAssertNil(LibraryLoginPolicy.appToken(URL(string: "\(callback)?token=unexpected")!))
    }

    func testOfflineBuildStopsBeforeTransport() async {
        let fixture = LibraryTransportFixture()
        let repository = LibraryRepository(enabled: CampusAccess.build.library, transport: fixture.send)
        XCTAssertFalse(CampusAccess.build.library)
        do {
            _ = try await repository.filters("fixture")
            XCTFail("Campus API must be disabled")
        } catch {
            XCTAssertEqual(error as? LibraryIssue, .disabled)
        }
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testLoginLayoutBookingAndCancellationThroughNativeModel() async throws {
        let fixture = LibraryTransportFixture()
        let model = try await selectedModel(fixture)
        let booking = try XCTUnwrap(model.booking)
        XCTAssertEqual(model.user?.username, "synthetic-user")
        XCTAssertEqual(model.layout?.seats.map(\.name), ["A01", "A02"])
        XCTAssertEqual(model.layout?.seats[0].column, 2)
        XCTAssertFalse(try XCTUnwrap(model.layout?.seats[1]).selectable)

        await model.perform(.reserve(booking))
        let write = try XCTUnwrap(fixture.requests.first { $0.url?.path == "/rest/v2/freeBook" })
        XCTAssertEqual(write.httpMethod, "POST")
        XCTAssertEqual(write.value(forHTTPHeaderField: "Authorization"), "fixture-seat-token")
        let body = String(decoding: try XCTUnwrap(write.httpBody), as: UTF8.self)
        XCTAssertEqual(body, "authid=&date=2026-12-02&endTime=600&seat=11&startTime=480&userId=fixture-id&username=synthetic-user")
        let expected = LibraryRepository.sign(
            method: "POST", id: try XCTUnwrap(write.value(forHTTPHeaderField: "X-request-id")),
            timestamp: try XCTUnwrap(Int64(write.value(forHTTPHeaderField: "X-request-date") ?? ""))
        )
        XCTAssertEqual(write.value(forHTTPHeaderField: "X-hmac-request-key"), expected)
        let reservation = try XCTUnwrap(model.reservations?.first)
        XCTAssertTrue(reservation.cancellable)
        XCTAssertEqual(model.confirmedReservation?.id, reservation.id)
        XCTAssertEqual(model.feedback, "预约成功")
        let bookingRoutes = fixture.requests.compactMap { $0.url?.path }.filter {
            ["/rest/v2/freeBook", "/rest/v2/user/reservations", "/rest/v2/history/1/50"].contains($0)
        }
        XCTAssertEqual(bookingRoutes, ["/rest/v2/user/reservations", "/rest/v2/history/1/50",
                                       "/rest/v2/freeBook", "/rest/v2/user/reservations"])

        await model.perform(.cancel(reservation))
        XCTAssertEqual(model.reservations, [])
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/cancel/81" }.count, 1)
        await model.loadHistory()
        XCTAssertEqual(model.history?.first?.statusLabel, "已取消")
        XCTAssertFalse(model.canLoadMoreHistory)
    }

    func testCancelledRecordIsConfirmedAndCannotBeSubmittedTwice() async throws {
        let fixture = LibraryTransportFixture()
        let model = try await selectedModel(fixture)
        fixture.baselineRows = [fixture.row]
        await model.refreshReservations()
        let record = try XCTUnwrap(model.reservations?.first)
        fixture.baselineRows = []
        await model.perform(.cancel(record))
        XCTAssertEqual(model.feedback, LibraryIssue.selectionChanged.localizedDescription)
        XCTAssertFalse(fixture.requests.contains { $0.url?.path == "/rest/v2/cancel/81" })

        fixture.baselineRows = [fixture.row]
        fixture.loseCancellationReply = true
        await model.perform(.cancel(record))
        XCTAssertTrue(fixture.cancelled)
        await model.perform(.cancel(record))
        XCTAssertEqual(model.feedback, LibraryIssue.duplicateWrite.localizedDescription)
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/cancel/81" }.count, 1)
    }

    func testOldCurrentListCannotTriggerHistoryReadAfterNewLogin() async throws {
        let fixture = LibraryTransportFixture()
        let model = try await selectedModel(fixture)
        let started = expectation(description: "Old account request started")
        fixture.holdRead = { started.fulfill() }
        let refresh = Task { await model.refreshReservations() }
        await fulfillment(of: [started], timeout: 5)
        model.signOut()
        try await model.signIn(token: "replacement-synthetic-token", alreadySeatToken: true, remember: false)
        let previousHistoryReads = fixture.requests.filter { $0.url?.path == "/rest/v2/history/1/50" }.count
        fixture.resumeHeldRead?()
        await refresh.value
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/history/1/50" }.count, previousHistoryReads)
        XCTAssertNil(model.history)
    }

    func testUnknownWriteDoesNotSubmitAgain() async throws {
        let fixture = LibraryTransportFixture()
        fixture.ambiguousWrite = true
        let model = try await selectedModel(fixture)
        let action = LibraryWrite.reserve(try XCTUnwrap(model.booking))
        await model.perform(action)
        XCTAssertEqual(model.feedback, "结果待核对")
        await model.perform(action)
        XCTAssertEqual(model.feedback, LibraryIssue.duplicateWrite.localizedDescription)
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/freeBook" }.count, 1)
    }

    func testDelayedBookingIsConfirmedByLaterRead() async throws {
        let fixture = LibraryTransportFixture()
        fixture.delayedReads = 1
        let model = try await selectedModel(fixture)
        fixture.onDelayedRead = { XCTAssertEqual(model.feedback, "已提交，等待学校确认") }
        defer { fixture.onDelayedRead = nil }
        await model.perform(.reserve(try XCTUnwrap(model.booking)))
        XCTAssertEqual(model.confirmedReservation?.id, "81")
        XCTAssertEqual(fixture.postBookingReads, 2)
    }

    func testUnmatchedRowsStayPendingUntilManualRefresh() async throws {
        let fixture = LibraryTransportFixture()
        fixture.baselineRows = [fixture.row]
        fixture.listedRows = [
            fixture.row,
            fixture.row.merging(["id": "82", "location": "示例阅览室 A010"]) { _, new in new },
            fixture.row.merging(["id": "83", "stat": "CANCEL"]) { _, new in new },
            fixture.row.merging(["id": "84", "end": "10:01"]) { _, new in new },
            fixture.row.merging(["id": "86", "location": "示例阅览室 A01-"]) { _, new in new }
        ]
        let model = try await selectedModel(fixture)
        let action = LibraryWrite.reserve(try XCTUnwrap(model.booking))
        await model.perform(action)
        XCTAssertNil(model.confirmedReservation)
        XCTAssertEqual(model.feedback, "结果待核对")
        XCTAssertTrue(model.isBookingAwaitingVerification)
        await model.perform(action)
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/freeBook" }.count, 1)
        fixture.listedRows = [fixture.row.merging(["id": "85"]) { _, new in new }]
        await model.refreshReservations()
        XCTAssertEqual(model.confirmedReservation?.id, "85")
    }

    func testPendingBookingSurvivesModelRecreationWithoutResubmitting() async throws {
        let fixture = LibraryTransportFixture()
        fixture.listedRows = []
        let storageKey = UUID().uuidString
        let model = try await selectedModel(fixture, pendingStorageKey: storageKey)
        await model.perform(.reserve(try XCTUnwrap(model.booking)))

        let reopened = try await selectedModel(fixture, pendingStorageKey: storageKey)
        XCTAssertTrue(reopened.isBookingAwaitingVerification)
        await reopened.perform(.reserve(try XCTUnwrap(reopened.booking)))
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/freeBook" }.count, 1)
        fixture.listedRows = [fixture.row]
        await reopened.refreshReservations()
        XCTAssertEqual(reopened.confirmedReservation?.id, "81")
    }

    func testExistingReservationWithEmptyListIsAConflict() async throws {
        let fixture = LibraryTransportFixture()
        fixture.reportsExistingReservation = true
        let model = try await selectedModel(fixture)
        let action = LibraryWrite.reserve(try XCTUnwrap(model.booking))
        await model.perform(action)
        XCTAssertEqual(model.reservations, [])
        XCTAssertNotNil(model.reservationConflict)
        XCTAssertNil(model.confirmedReservation)
        XCTAssertTrue(model.isBookingAwaitingVerification)
    }

    func testRefreshFailureKeepsLastListAndAllowsReadOnlyRecovery() async throws {
        let fixture = LibraryTransportFixture()
        fixture.failPostBookingReads = true
        let model = try await selectedModel(fixture)
        await model.perform(.reserve(try XCTUnwrap(model.booking)))
        XCTAssertEqual(model.reservations, [])
        XCTAssertNotNil(model.reservationError)
        XCTAssertEqual(model.feedback, "结果待核对")
        fixture.failPostBookingReads = false
        await model.refreshReservations()
        XCTAssertNil(model.reservationError)
        XCTAssertEqual(model.confirmedReservation?.id, "81")
    }

    func testOlderRefreshCannotOverwriteConfirmedRecord() async throws {
        let fixture = LibraryTransportFixture()
        let model = try await selectedModel(fixture)
        let action = LibraryWrite.reserve(try XCTUnwrap(model.booking))
        let started = expectation(description: "Old list request captured its result")
        fixture.holdRead = { started.fulfill() }
        let olderRead = Task { await model.refreshReservations() }
        await fulfillment(of: [started], timeout: 2)
        await model.perform(action)
        fixture.resumeHeldRead?()
        await olderRead.value
        XCTAssertEqual(model.reservations?.map(\.id), ["81"])
        XCTAssertEqual(model.confirmedReservation?.id, "81")
    }

    func testFailedBaselinePreventsBookingWrite() async throws {
        let fixture = LibraryTransportFixture()
        fixture.failBaselineRead = true
        let model = try await selectedModel(fixture)
        await model.perform(.reserve(try XCTUnwrap(model.booking)))
        XCTAssertNotNil(model.reservationError)
        XCTAssertFalse(fixture.requests.contains { $0.url?.path == "/rest/v2/freeBook" })
    }

    func testChangedSeatOrCaptchaPreventsSubmission() async throws {
        let fixture = LibraryTransportFixture()
        let model = try await selectedModel(fixture)
        let action = LibraryWrite.reserve(try XCTUnwrap(model.booking))
        fixture.seatStatus = "BOOKED"
        await model.perform(action)
        XCTAssertEqual(model.feedback, LibraryIssue.selectionChanged.localizedDescription)
        fixture.seatStatus = "FREE"
        fixture.captcha = true
        await model.perform(action)
        XCTAssertEqual(model.feedback, LibraryIssue.captchaRequired.localizedDescription)
        XCTAssertFalse(fixture.requests.contains { $0.url?.path == "/rest/v2/freeBook" })
    }

    func testMissingReservationPayloadDoesNotCountAsEmptyList() async throws {
        let fixture = LibraryTransportFixture()
        fixture.omitReservationPayload = true
        let model = try await selectedModel(fixture)
        await model.perform(.reserve(try XCTUnwrap(model.booking)))
        XCTAssertNil(model.reservations)
        XCTAssertEqual(model.reservationError, LibraryIssue.invalidResponse.localizedDescription)
        XCTAssertFalse(fixture.requests.contains { $0.url?.path == "/rest/v2/freeBook" })
    }

    func testFutureBookingIsConfirmedAndShownFromHistoryWhenCurrentListIsEmpty() async throws {
        let fixture = LibraryTransportFixture()
        fixture.booksIntoHistoryOnly = true
        let model = try await selectedModel(fixture)
        await model.perform(.reserve(try XCTUnwrap(model.booking)))

        XCTAssertEqual(model.reservations, [])
        XCTAssertEqual(model.activeReservations.map(\.id), ["81"])
        XCTAssertTrue(model.pastReservations.isEmpty)
        XCTAssertEqual(model.confirmedReservation?.id, "81")
        XCTAssertEqual(model.feedback, "预约成功")

        await model.refreshReservations()
        XCTAssertEqual(model.activeReservations.map(\.id), ["81"])
        XCTAssertEqual(model.confirmedReservation?.id, "81")
    }

    func testImmediateBookingMatchesActualStartAndLocationVariants() {
        let room = LibraryRoom(id: "4", name: "示例阅览室", floor: 2)
        let seat = LibrarySeat(id: "11", name: "A01", row: 1, column: 2, enabled: true,
                               campusOnly: false, status: "FREE")
        let booking = LibraryBooking(room: room, date: "2026-12-02", seat: seat,
                                     start: LibraryTime(id: "-1", label: "现在"),
                                     end: LibraryTime(id: "600", label: "10:00"))
        func record(_ location: String, seatID: String? = nil, roomID: String? = nil,
                    roomName: String? = nil, seatName: String? = nil) -> LibraryReservation {
            LibraryReservation(id: "90", date: "2026-12-02", begin: "09:05", end: "10:00",
                               location: location, status: "RESERVE", seatID: seatID, roomID: roomID,
                               roomName: roomName, seatName: seatName)
        }

        XCTAssertTrue(record("A01").matches(booking))
        XCTAssertTrue(record("示例阅览室 A01").matches(booking))
        XCTAssertTrue(record("唐岛湾 示例阅览室-A01").matches(booking))
        XCTAssertFalse(record("示例阅览室 A010").matches(booking))
        XCTAssertFalse(record("示例阅览室 A01-").matches(booking))
        XCTAssertFalse(record("其他阅览室 A01").matches(booking))
        XCTAssertTrue(record("A01", seatID: "11").matches(booking))
        XCTAssertFalse(record("A01", seatID: "12").matches(booking))
        XCTAssertFalse(record("A01", roomID: "5").matches(booking))
        XCTAssertTrue(record("A01", roomName: "示例阅览室", seatName: "A01").matches(booking))
        XCTAssertFalse(record("A01", roomName: "其他阅览室", seatName: "A01").matches(booking))
        XCTAssertFalse(record("A01", seatName: "A02").matches(booking))
    }

    func testMapFitsDifferentWindowsAndPreservesCoordinateGaps() {
        let seats = [
            LibrarySeat(id: "1", name: "A01", row: 0, column: 0, enabled: true, campusOnly: false, status: "FREE"),
            LibrarySeat(id: "2", name: "A02", row: 19, column: 29, enabled: true, campusOnly: false, status: "FREE")
        ]
        let layout = LibraryLayout(rows: 19, columns: 29, seats: seats)
        let windows = [CGSize(width: 350, height: 680), CGSize(width: 920, height: 390),
                       CGSize(width: 1000, height: 750), CGSize(width: 280, height: 750)]
        for window in windows {
            let map = LibrarySeatMapGeometry(layout: layout, viewport: window)
            let first = map.position(of: seats[0], zoom: 1, offset: .zero)
            let last = map.position(of: seats[1], zoom: 1, offset: .zero)
            XCTAssertGreaterThan(first.x, 0)
            XCTAssertGreaterThan(first.y, 0)
            XCTAssertLessThan(last.x, window.width)
            XCTAssertLessThan(last.y, window.height)
            XCTAssertEqual(last.x - first.x, 29 * map.fitCell, accuracy: 0.001)
            XCTAssertEqual(last.y - first.y, 19 * map.fitCell, accuracy: 0.001)
            XCTAssertEqual(map.clampOffset(CGSize(width: 10000, height: -10000), zoom: 1), .zero)
        }
    }

    func testDenseSeatMapOpensAtLegibleScaleAndCanFitTheRoom() {
        let layout = LibraryLayout(rows: 19, columns: 29, seats: [])
        let map = LibrarySeatMapGeometry(layout: layout, viewport: CGSize(width: 300, height: 420))
        XCTAssertLessThan(map.fitCell, 24)
        XCTAssertEqual(map.fitCell * map.readableZoom(labelLength: 3), 26, accuracy: 0.001)
        XCTAssertEqual(map.clampZoom(1), 1)
    }

    func testThreeLibraryBranchesUseTheirOwnOfficialSeatServices() {
        XCTAssertEqual(LibraryBranch.allCases.count, 3)
        XCTAssertTrue(LibraryBranch.tangdaowan.usesNativeBooking(enabled: true))
        XCTAssertFalse(LibraryBranch.tangdaowan.usesNativeBooking(enabled: false))
        XCTAssertEqual(LibraryBranch.tangdaowan.reservationURL.host, "libspace.upc.edu.cn")
        for (branch, service, appID, seatID) in [
            (LibraryBranch.guzhenkouEast, "seat", "4197453", nil as String?),
            (.qiushi, "seatengine", "20853788", "4258")
        ] {
            XCTAssertFalse(branch.usesNativeBooking(enabled: true))
            XCTAssertEqual(branch.reservationURL.host, "office.chaoxing.com")
            XCTAssertEqual(branch.reservationURL.path, "/front/third/apps/\(service)/index")
            let parameters = URLComponents(url: branch.reservationURL, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(parameters?.first { $0.name == "mappId" }?.value, appID)
            XCTAssertEqual(parameters?.first { $0.name == "seatId" }?.value, seatID)
        }
    }

    func testHistoryAcceptsNullEmptyAndArrayShapes() throws {
        XCTAssertEqual(try LibraryRepository.parseHistory(NSNull()).records, [])
        XCTAssertEqual(try LibraryRepository.parseHistory(NSNull()).total, 0)
        let empty: [String: Any] = ["count": 0, "reservations": NSNull()]
        XCTAssertEqual(try LibraryRepository.parseHistory(empty).total, 0)
        let missing: [String: Any] = ["count": 0]
        XCTAssertEqual(try LibraryRepository.parseHistory(missing).records, [])
        XCTAssertThrowsError(try LibraryRepository.parseHistory(["count": 2] as [String: Any]))

        let array: [[String: Any]] = [["id": "90", "date": "2026-12-02", "begin": "09:00",
                                       "end": "10:00", "loc": "示例阅览室 A01", "stat": "RESERVE"]]
        let page = try LibraryRepository.parseHistory(array)
        XCTAssertEqual(page.records.map(\.id), ["90"])
        XCTAssertEqual(page.total, 1)
        XCTAssertTrue(page.records[0].isActive)
    }

    func testHistoryCountMismatchStillShowsReturnedRows() throws {
        let rows: [[String: Any]] = [
            ["id": "90", "date": "2026-12-02", "begin": "09:00", "end": "10:00",
             "loc": "示例阅览室 A01", "stat": "RESERVE"],
            ["id": "91", "date": "2026-12-02", "begin": "10:00", "end": "11:00",
             "loc": "示例阅览室 A02", "stat": "RESERVE"]
        ]
        let page = try LibraryRepository.parseHistory(["count": 1, "reservations": rows] as [String: Any])
        XCTAssertEqual(page.records.map(\.id), ["90", "91"])
        XCTAssertEqual(page.total, 2)
    }

    func testMalformedWriteResponseIsNotSuccess() {
        XCTAssertThrowsError(try LibraryRepository.parseEnvelope(Data(#"{"data":null}"#.utf8), write: true)) {
            XCTAssertEqual($0 as? LibraryIssue, .writeUnknown)
        }
        XCTAssertThrowsError(try LibraryRepository.parseEnvelope(Data(#"{"code":"12"}"#.utf8), write: true)) {
            XCTAssertEqual($0 as? LibraryIssue, .signInRequired)
        }
    }

    private func selectedModel(_ fixture: LibraryTransportFixture, pendingStorageKey: String? = nil) async throws -> LibraryModel {
        let model = LibraryModel(enabled: true, repository: LibraryRepository(enabled: true, transport: fixture.send),
                                 verificationDelays: [.zero, .zero, .zero], pendingStorageKey: pendingStorageKey)
        try await model.signIn(token: "fixture-cas-token", alreadySeatToken: false, remember: false)
        await model.loadFilters()
        await model.selectRoom(try XCTUnwrap(model.rooms?.first))
        await model.selectSeat(try XCTUnwrap(model.layout?.seats.first))
        await model.chooseStart(try XCTUnwrap(model.startTimes.first))
        model.chooseEnd(try XCTUnwrap(model.endTimes.first))
        return model
    }
}

@MainActor
private final class LibraryTransportFixture {
    var requests: [URLRequest] = []
    var ambiguousWrite = false
    var captcha = false
    var seatStatus = "FREE"
    var booked = false
    var cancelled = false
    var loseCancellationReply = false

    var baselineRows: [[String: String]] = []
    var listedRows: [[String: String]]?
    var historyRows: [[String: String]]?
    var booksIntoHistoryOnly = false
    var reportsExistingReservation = false
    var failBaselineRead = false
    var omitReservationPayload = false
    var failPostBookingReads = false
    var delayedReads = 0
    var postBookingReads = 0
    var onDelayedRead: (() -> Void)?
    var holdRead: (() -> Void)?
    var resumeHeldRead: (() -> Void)?

    let row = ["id": "81", "date": "2026-12-02", "begin": "08:00", "end": "10:00",
                       "location": "示例阅览室 A01", "stat": "RESERVE"]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.host, "libspace.upc.edu.cn")
        requests.append(request)
        let payload: Any
        switch url.path {
        case "/rest/ssoAuth":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "fixture-cas-token")
            payload = ["token": "fixture-seat-token"]
        case "/rest/v2/user":
            payload = ["id": "fixture-id", "username": "synthetic-user", "name": "合成用户"]
        case "/rest/v2/free/filters":
            payload = ["dates": ["2026-12-02"], "buildings": [[1, "示例馆区"]]]
        case "/rest/v2/room/stats2/1/2026-12-02":
            payload = [["roomId": 4, "room": "示例阅览室", "floor": 2]]
        case "/rest/v2/room/layoutByDate/4/2026-12-02":
            payload = ["rows": 3, "cols": 6, "layout": [
                "1002": ["id": 11, "name": "A01", "type": "seat", "enabled": true, "status": seatStatus],
                "1004": ["id": 12, "name": "A02", "type": "seat", "enabled": false, "status": "FREE"]
            ]]
        case "/rest/v2/startTimesForSeat/11/2026-12-02":
            payload = ["startTimes": [["id": 480, "value": "08:00"]]]
        case "/rest/v2/endTimesForSeat/11/2026-12-02/480":
            payload = ["endTimes": [["id": 600, "value": "10:00"]]]
        case "/rest/v2/settings":
            XCTAssertNil(url.query)
            payload = ["isCaptchaOpen": captcha]
        case "/rest/v2/freeBook":
            if ambiguousWrite { throw URLError(.timedOut) }
            if reportsExistingReservation {
                let body = Data(#"{"status":"fail","message":"已有有效预约"}"#.utf8)
                return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
            }
            booked = true
            if booksIntoHistoryOnly { historyRows = [row] }
            payload = NSNull()
        case "/rest/v2/user/reservations":
            if omitReservationPayload {
                let body = Data(#"{"status":"success"}"#.utf8)
                return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
            }
            if booked {
                postBookingReads += 1
                if failPostBookingReads { throw URLError(.timedOut) }
                if postBookingReads <= delayedReads {
                    onDelayedRead?()
                    payload = NSNull()
                } else {
                    payload = cancelled || booksIntoHistoryOnly ? [] : (listedRows ?? [row])
                }
            } else {
                if failBaselineRead { throw URLError(.timedOut) }
                payload = baselineRows
                if let notify = holdRead {
                    holdRead = nil
                    await withCheckedContinuation { continuation in
                        resumeHeldRead = { continuation.resume() }
                        notify()
                    }
                    resumeHeldRead = nil
                }
            }
        case "/rest/v2/cancel/81":
            XCTAssertEqual(request.httpMethod, "GET")
            cancelled = true
            baselineRows = []
            if loseCancellationReply { throw URLError(.timedOut) }
            payload = NSNull()
        case "/rest/v2/history/1/50":
            let rows: [[String: String]]
            if let historyRows {
                rows = historyRows
            } else if cancelled {
                rows = [row.merging(["stat": "CANCEL"]) { _, new in new }]
            } else {
                rows = []
            }
            payload = ["count": rows.count, "reservations": rows]
        default:
            XCTFail("Unexpected synthetic protocol route: \(url.path)")
            throw URLError(.badServerResponse)
        }
        let body = try JSONSerialization.data(withJSONObject: ["status": "success", "data": payload])
        return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
}
