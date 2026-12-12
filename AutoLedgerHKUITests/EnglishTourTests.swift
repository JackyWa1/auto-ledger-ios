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
        // Reset / clear data: screenshot only, do not clear seed data.
        var resetEntry = app.buttons["resetDataEntry"].firstMatch
        for _ in 0..<8 {
            if resetEntry.exists && resetEntry.isHittable { break }
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.4)
            resetEntry = app.buttons["resetDataEntry"].firstMatch
        }
        XCTAssertTrue(resetEntry.waitForExistence(timeout: 3), "Reset entry missing in Settings")
        if resetEntry.exists && resetEntry.isHittable {
            resetEntry.tap(); Thread.sleep(forTimeInterval: 0.8)
            XCTAssertTrue(app.staticTexts["Back up first"].firstMatch.waitForExistence(timeout: 3),
                          "Reset page missing")
            shot(app, "en-settings-reset-data")
            let back = app.navigationBars.buttons.firstMatch
            if back.waitForExistence(timeout: 3) && back.isHittable {
                back.tap(); Thread.sleep(forTimeInterval: 0.4)
            }
        }

        // Wishlist & Feedback: built-in wishlist (seed wishes, no network).
        var entry = app.buttons["wishlistEntry"].firstMatch
        for _ in 0..<8 {
            if entry.exists && entry.isHittable { break }
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.4)
            entry = app.buttons["wishlistEntry"].firstMatch
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 3), "Wishlist entry missing in Settings")
        shot(app, "en-settings-feedback")
        if entry.exists && entry.isHittable {
            entry.tap(); Thread.sleep(forTimeInterval: 0.8)
            XCTAssertTrue(app.staticTexts["What does everyone want?"].firstMatch.waitForExistence(timeout: 3),
                          "Wishlist list missing")
            shot(app, "en-wishlist-list")
            let add = app.buttons["wishlistAdd"].firstMatch
            if add.exists && add.isHittable {
                add.tap(); Thread.sleep(forTimeInterval: 0.8)
                XCTAssertTrue(app.buttons["wishlistSubmit"].firstMatch.waitForExistence(timeout: 3),
                              "Wishlist submit button missing")
                shot(app, "en-wishlist-form")
                let cancel = app.buttons["Cancel"].firstMatch
                if cancel.exists && cancel.isHittable {
                    cancel.tap(); Thread.sleep(forTimeInterval: 0.5)
                }
            }
        }
    }
}
