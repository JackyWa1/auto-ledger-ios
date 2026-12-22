import XCTest

final class DailySummaryNavigationTests: XCTestCase {
    private func launchSettings(english: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITestSeedData"] + (english ? ["-UITestEnglish"] : [])
        app.launch()
        let tab = app.tabBars.buttons[english ? "Settings" : "設定"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        return app
    }

    private func open(_ id: String, in app: XCUIApplication) {
        let row = app.buttons[id].firstMatch
        _ = row.waitForExistence(timeout: 2)
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable, id)
        row.tap()
    }

    func testDailyCardOpensSummaryClosesAndReopensWithoutEnteringSmartCheck() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITestSeedData"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["帳目"].waitForExistence(timeout: 10))
        app.tabBars.buttons["帳目"].tap()
        let card = app.buttons["ledger.smartCheck"].firstMatch
        for _ in 0..<3 {
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            card.tap()
            let done = app.buttons["summary.done"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 3))
            XCTAssertTrue(app.staticTexts["summary.total"].waitForExistence(timeout: 6))
            XCTAssertFalse(app.staticTexts["smartCheck.dailySummary"].exists)
            done.tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: done)
            XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 4), .completed)
        }
        card.tap()
        open("summary.smartCheck", in: app)
        XCTAssertTrue(app.staticTexts["smartCheck.dailySummary"].waitForExistence(timeout: 6))
    }

    func testSummaryHasItsOwnRouteAndSmartCheck() {
        let app = launchSettings(english: false)
        open("settings.dailySummary", in: app)
        XCTAssertTrue(app.staticTexts["summary.total"].waitForExistence(timeout: 6))
        open("summary.smartCheck", in: app)
        XCTAssertTrue(app.staticTexts["smartCheck.dailySummary"].waitForExistence(timeout: 6))
    }

    func testWidgetHelpCanRequestARefresh() {
        let app = launchSettings(english: true)
        open("settings.dailyWidget", in: app)
        open("dailyWidget.refresh", in: app)
        XCTAssertTrue(app.staticTexts["dailyWidget.requested"].waitForExistence(timeout: 6))
    }
}
