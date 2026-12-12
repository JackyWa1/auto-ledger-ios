import XCTest
final class EnglishTourTests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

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
            shot(app, "en-0\(index + 1)-\(label.lowercased())")
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.5)
            shot(app, "en-0\(index + 1)-\(label.lowercased())-scrolled")
        }
        // Ledger > Subscriptions segment (top of Ledger tab).
        app.tabBars.firstMatch.buttons.element(boundBy: 0).tap()
        Thread.sleep(forTimeInterval: 0.6)
        let subscriptions = app.buttons["Subscriptions"].firstMatch
        if subscriptions.waitForExistence(timeout: 5) && subscriptions.isHittable {
            subscriptions.tap(); Thread.sleep(forTimeInterval: 0.8)
            shot(app, "en-ledger-subscriptions")
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.5)
            shot(app, "en-ledger-subscriptions-scrolled")
        }
        // Settings subpages by English labels. NOTE: never query "Accounts"
        // here — that label also matches the tab bar button, which leaves
        // Settings and has no back button (run 248 failure).
        app.tabBars.firstMatch.buttons.element(boundBy: 4).tap()
        Thread.sleep(forTimeInterval: 0.6)
        app.swipeDown(); Thread.sleep(forTimeInterval: 0.4)
        for label in ["Card repayment reminders", "General", "Tags", "Categories", "Currency"] {
            var el = app.buttons[label].firstMatch
            if !(el.exists && el.isHittable) {
                app.swipeUp(); Thread.sleep(forTimeInterval: 0.5)
                el = app.buttons[label].firstMatch
            }
            guard el.exists && el.isHittable else { continue }
            el.tap(); Thread.sleep(forTimeInterval: 0.6)
            shot(app, "en-settings-\(label.lowercased().replacingOccurrences(of: " ", with: "-"))")
            let back = app.navigationBars.buttons.firstMatch
            if back.waitForExistence(timeout: 3) && back.isHittable {
                back.tap(); Thread.sleep(forTimeInterval: 0.4)
            }
        }
        // Wishlist & Feedback section at Settings bottom.
        for _ in 0..<8 {
            if app.staticTexts["Wishlist & Feedback"].exists { break }
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertTrue(app.staticTexts["Wishlist & Feedback"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Make a wish"].exists || app.links["Make a wish"].exists)
        XCTAssertTrue(app.buttons["View feedback"].exists || app.links["View feedback"].exists)
        XCTAssertTrue(app.buttons["Report a bug"].exists || app.links["Report a bug"].exists)
        shot(app, "en-settings-feedback")
    }
}
