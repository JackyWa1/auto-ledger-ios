import XCTest
final class EnglishTourTests: XCTestCase {
    func testEnglishTour() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData", "-UITestEnglish"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        let tabs = ["Ledger", "Stats", "AI", "Accounts", "Settings"]
        for (index, label) in tabs.enumerated() {
            let button = app.tabBars.firstMatch.buttons.element(boundBy: index)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(label)")
            button.tap(); Thread.sleep(forTimeInterval: 0.8)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "en-0\(index + 1)-\(label.lowercased())"; shot.lifetime = .keepAlways; add(shot)
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.5)
            let shot2 = XCTAttachment(screenshot: app.screenshot())
            shot2.name = "en-0\(index + 1)-\(label.lowercased())-scrolled"; shot2.lifetime = .keepAlways; add(shot2)
        }
        // Settings subpages by English labels when present.
        for label in ["General", "Tags", "Categories", "Accounts", "Subscriptions"] {
            let el = app.buttons[label].firstMatch
            if el.exists && el.isHittable {
                el.tap(); Thread.sleep(forTimeInterval: 0.6)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "en-settings-\(label.lowercased())"; shot.lifetime = .keepAlways; add(shot)
                app.navigationBars.buttons.firstMatch.tap(); Thread.sleep(forTimeInterval: 0.4)
            }
        }
    }
}
