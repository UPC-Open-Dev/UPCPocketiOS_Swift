import UIKit
import XCTest

final class OfflineFlowTests: XCTestCase {
    @MainActor
    private func launchFixture(reminders: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UPCPOCKET_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["UPCPOCKET_UI_TEST_COUNT"] = "1"
        if reminders { app.launchEnvironment["UPCPOCKET_UI_TEST_REMINDERS"] = "1" }
        app.launch()
        return app
    }

    @MainActor
    func testLibraryShowsThreeBranchesInOfflineRelease() {
        let app = launchFixture()
        app.buttons["服务"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "图书馆座位预约")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        for name in ["唐岛湾图书馆", "古镇口东区图书馆", "求是图书馆"] {
            let branch = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(branch.waitForExistence(timeout: 8), name)
        }
        assertZeroRequests(app)
    }

    @MainActor
    func testLibrarySeatMapFitsAndRetainsSeatAcrossRotation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UPCPOCKET_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["UPCPOCKET_UI_TEST_LIBRARY"] = "1"
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()

        let layout = app.buttons["按布局"]
        XCTAssertTrue(layout.waitForExistence(timeout: 10))
        layout.tap()
        let first = app.buttons["A01，可选"]
        let last = app.buttons["B01，可选"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(last.isHittable)
        let seatMap = XCTAttachment(screenshot: app.screenshot())
        seatMap.name = "Numbered library seat map"
        seatMap.lifetime = .keepAlways
        add(seatMap)
        first.tap()
        XCTAssertTrue(app.staticTexts["已选 A01"].exists)
        let center = app.buttons["C01，可选"]
        let initial = center.frame
        app.pinch(withScale: 1.6, velocity: 0.8)
        let zoomed = center.frame
        XCTAssertGreaterThan(zoomed.width, initial.width * 1.1)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let dragStart = origin.withOffset(CGVector(dx: zoomed.midX, dy: zoomed.midY + 6))
        dragStart.press(forDuration: 0.05, thenDragTo: dragStart.withOffset(CGVector(dx: 55, dy: 0)))
        XCTAssertGreaterThan(abs(center.frame.midX - zoomed.midX), 8)
        app.buttons["适应窗口"].tap()
        XCTAssertEqual(center.frame.width, initial.width, accuracy: 1)

        device.orientation = .landscapeLeft
        let reset = app.buttons["适应窗口"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(app.staticTexts["已选 A01"].exists)

        device.orientation = .portrait
        let number = app.buttons["按座号"]
        if !number.isHittable { app.swipeDown() }
        number.tap()
        let selectedNumber = app.buttons["A01"]
        XCTAssertTrue(selectedNumber.waitForExistence(timeout: 5))
        XCTAssertEqual(selectedNumber.value as? String, "已选")
    }

    @MainActor
    func testLibraryMapInNarrowIPadWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let device = XCUIDevice.shared
        device.orientation = .landscapeLeft
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["UPCPOCKET_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["UPCPOCKET_UI_TEST_LIBRARY"] = "1"
        app.launch()
        let layout = app.buttons["按布局"]
        XCTAssertTrue(layout.waitForExistence(timeout: 8))
        layout.tap()
        let first = app.buttons["A01，可选"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()

        let full = app.frame
        let corner = app.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.984))
        corner.press(forDuration: 0.05, thenDragTo: corner.withOffset(CGVector(dx: -full.width * 0.36, dy: -16)))
        let narrowed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < full.width * 0.85 },
                                                 object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [narrowed], timeout: 5), .completed)
        let farCorner = app.buttons["B01，可选"]
        let mapFits = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in first.isHittable && farCorner.isHittable }, object: nil
        )
        let fitted = XCTWaiter.wait(for: [mapFits], timeout: 8)
        if fitted != .completed {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Narrow iPad seat map"
            add(screenshot)
        }
        XCTAssertEqual(fitted, .completed)
        XCTAssertTrue(app.staticTexts["已选 A01"].exists)
    }

    @MainActor
    func testReleaseOfflineTimetableAndZeroCampusRequests() throws {
        let app = launchFixture()
        XCTAssertTrue(app.staticTexts["暂无今日课表"].waitForExistence(timeout: 10))
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        var campusCalendar = calendar
        campusCalendar.timeZone = formatter.timeZone
        let start = campusCalendar.startOfDay(for: .now)

        let weeks = try (0..<2).map { number -> [String: Any] in
            let days = try (0..<7).map { offset in
                formatter.string(from: try XCTUnwrap(campusCalendar.date(byAdding: .day, value: number * 7 + offset, to: start)))
            }
            let course = ["course_name": "Synthetic Course \(number + 1)", "week": "\(number + 1)", "lessArr": [1]] as [String: Any]
            return ["week": number + 1, "dates": days, "classes": [["c_1": [course]]] + Array(repeating: [:], count: 6)]
        }
        let document: [String: Any] = [
            "version": 3, "encoding": "UTF-8", "errors": [],
            "term": ["year": "2026-2027", "term": "1", "startDay": formatter.string(from: start), "totalWeeks": 2],
            "weeks": weeks
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)

        app.buttons["课表"].tap()
        paste(json, in: app)
        let confirmation = app.alerts["确认导入课表"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        confirmation.buttons["确认导入"].tap()
        XCTAssertTrue(course("Synthetic Course 1", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["登录并同步"].exists)
        XCTAssertFalse(app.buttons["节次作息"].exists)
        let weekDays = try XCTUnwrap(weeks.first?["dates"] as? [String])
        let firstDay = app.buttons["timetable.day.\(weekDays[0])"]
        let lastDay = app.buttons["timetable.day.\(weekDays[6])"]
        if !lastDay.exists { app.buttons["周网格"].tap() }
        XCTAssertTrue(firstDay.isHittable)
        XCTAssertTrue(lastDay.isHittable)
        XCTAssertLessThanOrEqual(lastDay.frame.maxX, app.frame.maxX)
        let timetable = XCTAttachment(screenshot: app.screenshot())
        timetable.name = "Seven-column timetable"
        timetable.lifetime = .keepAlways
        add(timetable)
        XCTAssertFalse(app.descendants(matching: .any)["timetable.period.13"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["timetable.period.14"].exists)
        app.buttons["下一周"].tap()
        XCTAssertTrue(course("Synthetic Course 2", in: app).waitForExistence(timeout: 8))

        paste("{", in: app)
        let failure = app.alerts["课表操作失败"]
        XCTAssertTrue(failure.waitForExistence(timeout: 8))
        failure.buttons["好"].tap()
        XCTAssertTrue(course("Synthetic Course 2", in: app).exists)

        app.buttons["首页"].tap()
        XCTAssertTrue(app.staticTexts["Synthetic Course 1"].waitForExistence(timeout: 8))
        app.buttons["服务"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "空闲教室")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["请通过校方查询空闲教室"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["查询空闲教室"].exists)
        assertZeroRequests(app)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Course 1"].waitForExistence(timeout: 10))
        assertZeroRequests(app)
    }

    @MainActor
    func testLocalTaskEditsCompletionAndRelaunch() {
        let app = launchFixture()
        app.buttons["管理待办"].tap()
        app.buttons["添加待办"].tap()
        let title = app.textFields["plannerTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        title.typeText("Synthetic Task")
        app.buttons["保存"].tap()
        let row = app.buttons["Synthetic Task"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        title.tap()
        title.typeText(" Edited")
        app.buttons["保存"].tap()
        app.buttons["标记完成"].tap()
        XCTAssertTrue(app.buttons["标记未完成"].exists)

        app.terminate()
        app.launch()
        app.buttons["管理待办"].tap()
        let edited = app.buttons["Synthetic Task Edited"]
        XCTAssertTrue(edited.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["标记未完成"].exists)
        edited.swipeLeft()
        app.buttons["删除"].tap()
        XCTAssertFalse(edited.exists)
    }

    @MainActor
    func testLocalNotificationIsScheduledUpdatedAndCancelled() {
        let app = launchFixture(reminders: true)
        app.buttons["管理待办"].tap()
        app.buttons["添加待办"].tap()
        let title = app.textFields["plannerTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        title.typeText("Reminder Fixture")
        let reminder = app.switches["一次性提醒"]
        toggleReminder(reminder)
        app.buttons["保存"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            .matching(NSPredicate(format: "label IN %@", ["Allow", "允许", "允許"])).firstMatch
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reminder Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        assertReminderCount(1, in: app)

        row.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
        toggleReminder(reminder)
        app.buttons["保存"].tap()
        assertReminderCount(0, in: app)

        row.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
        toggleReminder(reminder)
        app.buttons["保存"].tap()
        assertReminderCount(1, in: app)
        app.buttons["标记完成"].tap()
        assertReminderCount(0, in: app)
    }

    @MainActor
    private func toggleReminder(_ field: XCUIElement) {
        let control = field.switches.firstMatch
        if control.exists {
            control.tap()
        } else {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
    }

    @MainActor
    private func assertReminderCount(_ count: Int, in app: XCUIApplication) {
        let label = app.staticTexts["pendingReminders"]
        let check = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Pending reminders: \(count)"),
                                              object: label)
        XCTAssertEqual(XCTWaiter.wait(for: [check], timeout: 8), .completed)
    }

    @MainActor
    func testReleaseLaunchMetric() {
        let app = XCUIApplication()
        app.launchEnvironment["UPCPOCKET_UI_TEST_STORE"] = UUID().uuidString
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)]) { app.launch() }
    }

    @MainActor
    private func course(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    @MainActor
    private func paste(_ text: String, in app: XCUIApplication) {
        UIPasteboard.general.string = text
        app.buttons["导入课表"].tap()
        app.buttons["粘贴 V3 JSON"].tap()
        let paste = app.buttons["pasteTimetable"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 8))
        paste.tap()
        let validate = app.buttons["校验"]
        XCTAssertTrue(validate.isEnabled)
        validate.tap()
    }

    @MainActor
    private func assertZeroRequests(_ app: XCUIApplication) {
        let count = app.staticTexts["campusRequestCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertEqual(count.label, "Campus API requests: 0")
    }
}
