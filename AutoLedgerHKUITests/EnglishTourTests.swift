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

    // MARK: - English hard assertions (Round 4): settings key rows,
    // wishlist sort/filter/like/form gating, reset double-confirmation
    // gating. Mirrors OvernightTourTests' Chinese coverage for these
    // areas; the screenshot tour above only visits a few subpages and
    // silently skips missing rows. Seed wish titles are user content
    // and stay Chinese in English mode — assert the English chrome.

    private func enFind(_ app: XCUIApplication, _ text: String,
                        containing: Bool = true) -> XCUIElement? {
        let predicate = NSPredicate(format: containing ? "label CONTAINS %@" : "label == %@", text)
        for query in [app.buttons.matching(predicate),
                      app.staticTexts.matching(predicate),
                      app.switches.matching(predicate),
                      app.textFields.matching(predicate)] {
            let candidates = query.allElementsBoundByIndex
                .filter { $0.exists && $0.isHittable }
                .sorted { $0.frame.minY < $1.frame.minY }
            if let element = candidates.first { return element }
        }
        return nil
    }

    @discardableResult
    private func enScrollTo(_ app: XCUIApplication, _ text: String,
                            containing: Bool = true, maxSwipes: Int = 8) -> Bool {
        for _ in 0...maxSwipes {
            if enFind(app, text, containing: containing) != nil { return true }
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.3)
        }
        for _ in 0...maxSwipes {
            app.swipeDown(); Thread.sleep(forTimeInterval: 0.3)
            if enFind(app, text, containing: containing) != nil { return true }
        }
        return false
    }

    @discardableResult
    private func enTap(_ app: XCUIApplication, _ text: String,
                       containing: Bool = true, maxSwipes: Int = 8) -> Bool {
        guard enScrollTo(app, text, containing: containing, maxSwipes: maxSwipes),
              let element = enFind(app, text, containing: containing) else { return false }
        element.tap(); Thread.sleep(forTimeInterval: 0.6)
        return true
    }

    private func enAssert(_ app: XCUIApplication, _ text: String,
                          containing: Bool = true, maxSwipes: Int = 8,
                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(enScrollTo(app, text, containing: containing, maxSwipes: maxSwipes),
                      "Missing English text \"\(text)\"", file: file, line: line)
    }

    /// Back from a settings subpage: navigation-bar back button, or the
    /// custom MeowneyHeader chevron (accessibility label "Back").
    private func enGoBack(_ app: XCUIApplication) {
        let navBack = app.navigationBars.buttons.element(boundBy: 0)
        if navBack.exists && navBack.isHittable && navBack.frame.minX < 90 {
            navBack.tap(); Thread.sleep(forTimeInterval: 0.6); return
        }
        let headerBack = app.buttons["Back"].firstMatch
        XCTAssertTrue(headerBack.waitForExistence(timeout: 3) && headerBack.isHittable,
                      "No back button (nav bar or custom header)")
        headerBack.tap(); Thread.sleep(forTimeInterval: 0.6)
    }

    private func enSettingsRow(_ app: XCUIApplication, row: String, marker: String,
                               containingRow: Bool = false) {
        XCTAssertTrue(enTap(app, row, containing: containingRow),
                      "Settings row \"\(row)\" not tappable in English")
        enAssert(app, marker)
        enGoBack(app)
    }

    func testEnglishSettingsWishlistAndResetAssertions() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData", "-UITestEnglish"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        app.tabBars.firstMatch.buttons.element(boundBy: 4).tap()
        Thread.sleep(forTimeInterval: 0.6)

        // Section headers + key rows, top to bottom (hard asserts —
        // a renamed/untranslated row fails instead of being skipped).
        enAssert(app, "Auto Logging", containing: false, maxSwipes: 2)
        enSettingsRow(app, row: "Shortcut setup checklist", marker: "Automatic checks")
        enSettingsRow(app, row: "Scan image to log", marker: "Choose a photo")
        enSettingsRow(app, row: "Payment Capture", marker: "Notify on capture")
        enSettingsRow(app, row: "Pending transactions", marker: "view-only")
        enSettingsRow(app, row: "Categories", marker: "Add custom category")
        enSettingsRow(app, row: "Tags", marker: "Tags are added when editing")
        // Recurring: also pins the toolbar "+" VoiceOver label.
        XCTAssertTrue(enTap(app, "Recurring transactions", containing: false),
                      "Settings row \"Recurring transactions\" not tappable")
        enAssert(app, "Recurring rules", containing: false, maxSwipes: 2)
        XCTAssertTrue(app.buttons["Add recurring transaction"].firstMatch
                        .waitForExistence(timeout: 3),
                      "Recurring toolbar + missing VoiceOver label")
        enGoBack(app)
        enSettingsRow(app, row: "Currency", marker: "Display currency")
        enAssert(app, "Display & Features", containing: false, maxSwipes: 2)
        enSettingsRow(app, row: "General", marker: "Language")
        enSettingsRow(app, row: "Feature switches", marker: "only hides its entry point")
        enSettingsRow(app, row: "Budget alerts", marker: "Budget / Anomaly Alerts")
        // AI & Privacy: custom header (Back label) + PIN pad delete label.
        XCTAssertTrue(enTap(app, "AI & Privacy"),
                      "Settings row \"AI & Privacy\" not tappable")
        enAssert(app, "Gemini features", containing: false, maxSwipes: 2)
        enAssert(app, "AI auto merchant classification", maxSwipes: 2)
        enAssert(app, "Delete digit", containing: false, maxSwipes: 4)
        enGoBack(app)
        enAssert(app, "Data", containing: false, maxSwipes: 2)
        enSettingsRow(app, row: "Backup & restore", marker: "Create Backup File")
        enSettingsRow(app, row: "Import from other apps",
                      marker: "Choose a CSV / PDF Statement")
        enSettingsRow(app, row: "Trash", marker: "Empty trash")
        enSettingsRow(app, row: "Feature Centre", marker: "Auto-Confirm Rules",
                      containingRow: true)
        enAssert(app, "Wishlist & Feedback", containing: false, maxSwipes: 4)
        shot(app, "en-settings-key-rows")

        // Wishlist: sort, category filter, like, detail, form gating.
        let entry = app.buttons["wishlistEntry"].firstMatch
        for _ in 0..<8 where !(entry.exists && entry.isHittable) {
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(entry.exists && entry.isHittable, "Wishlist entry missing")
        entry.tap(); Thread.sleep(forTimeInterval: 0.8)
        enAssert(app, "What does everyone want?", containing: false, maxSwipes: 0)
        enAssert(app, "Wish in public and like the features you want",
                 containing: false, maxSwipes: 0)
        XCTAssertTrue(enTap(app, "Newest", containing: false, maxSwipes: 0))
        XCTAssertTrue(enTap(app, "Hot", containing: false, maxSwipes: 0))
        // Bug-report filter leaves only the 23-like seed wish.
        XCTAssertTrue(enTap(app, "Bug report", containing: false, maxSwipes: 0))
        enAssert(app, "Like, currently 23 likes", containing: false, maxSwipes: 2)
        XCTAssertFalse(app.buttons["Like, currently 86 likes"].firstMatch.exists,
                       "Bug filter should hide non-bug wishes")
        XCTAssertTrue(enTap(app, "All", containing: false, maxSwipes: 0))
        // Like the 86-like wish (the 129-like seed wish is pre-liked).
        XCTAssertTrue(enTap(app, "Like, currently 86 likes", containing: false, maxSwipes: 4),
                      "Wishlist like button (86) missing")
        enAssert(app, "Liked, 87 likes", containing: false, maxSwipes: 2)
        // Detail + developer reply, back via custom-header Back label.
        XCTAssertTrue(enTap(app, "希望加雙貓育成小屋", containing: false, maxSwipes: 4),
                      "Seed wish row missing")
        enAssert(app, "Wish details", containing: false, maxSwipes: 2)
        enAssert(app, "Developer reply", containing: false, maxSwipes: 4)
        enGoBack(app)
        // Form: submit disabled until nickname/title/details filled.
        let add = app.buttons["wishlistAdd"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5) && add.isHittable)
        add.tap(); Thread.sleep(forTimeInterval: 0.8)
        enAssert(app, "What feature do you want?", containing: false, maxSwipes: 2)
        let submit = app.buttons["wishlistSubmit"].firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertFalse(submit.isEnabled, "Empty wish form submit should be disabled")
        let nickname = app.textFields["e.g. CatFanMay"].firstMatch
        XCTAssertTrue(nickname.waitForExistence(timeout: 3) && nickname.isHittable,
                      "Nickname field (English placeholder) missing")
        nickname.tap(); nickname.typeText("EnglishCat")
        let title = app.textFields["Sum up your wish in one line"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3), "Title field missing")
        if !title.isHittable { app.swipeUp(); Thread.sleep(forTimeInterval: 0.3) }
        title.tap(); title.typeText("English wish title")
        let body = app.textViews.firstMatch
        if body.waitForExistence(timeout: 3) {
            if !body.isHittable { app.swipeUp(); Thread.sleep(forTimeInterval: 0.3) }
            body.tap(); body.typeText("English wish body")
        }
        // Dismiss keyboard via its Done button if present.
        let done = app.buttons["Done"].firstMatch
        if done.exists && done.isHittable { done.tap(); Thread.sleep(forTimeInterval: 0.4) }
        XCTAssertTrue(submit.isEnabled, "Filled wish form submit should be enabled")
        shot(app, "en-wishlist-form-filled")
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 3) && cancel.isHittable)
        cancel.tap(); Thread.sleep(forTimeInterval: 0.6)
        enGoBack(app) // wishlist list -> Settings

        // Reset: English sections + double-confirmation gating.
        // Never tap the reset button itself.
        let resetEntry = app.buttons["resetDataEntry"].firstMatch
        for _ in 0..<8 where !(resetEntry.exists && resetEntry.isHittable) {
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.3)
        }
        if !(resetEntry.exists && resetEntry.isHittable) {
            for _ in 0..<8 where !(resetEntry.exists && resetEntry.isHittable) {
                app.swipeDown(); Thread.sleep(forTimeInterval: 0.3)
            }
        }
        XCTAssertTrue(resetEntry.exists && resetEntry.isHittable, "Reset entry missing")
        resetEntry.tap(); Thread.sleep(forTimeInterval: 0.8)
        enAssert(app, "Back up first", containing: false, maxSwipes: 0)
        enAssert(app, "Will be cleared", containing: false, maxSwipes: 2)
        enAssert(app, "Will be kept", containing: false, maxSwipes: 4)
        enAssert(app, "Double confirmation", containing: false, maxSwipes: 4)
        let resetButton = app.buttons["resetAllDataButton"].firstMatch
        XCTAssertTrue(enScrollTo(app, "Reset and clear all data", maxSwipes: 4))
        XCTAssertTrue(resetButton.exists)
        XCTAssertFalse(resetButton.isEnabled,
                       "Reset should be disabled before acknowledgement + RESET")
        let ack = app.switches["resetBackupAcknowledgement"].firstMatch
        XCTAssertTrue(ack.exists, "Backup acknowledgement toggle missing")
        XCTAssertTrue(ack.label.contains("I have backed up"),
                      "Acknowledgement toggle label not English: \(ack.label)")
        ack.tap(); Thread.sleep(forTimeInterval: 0.5)
        if (ack.value as? String) == "0" {
            ack.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertFalse(resetButton.isEnabled,
                       "Reset should stay disabled until RESET is typed")
        let field = app.textFields["resetConfirmationField"].firstMatch
        XCTAssertTrue(field.exists && field.isHittable, "RESET field missing")
        field.tap(); field.typeText("RESET")
        let done2 = app.buttons["Done"].firstMatch
        if done2.exists && done2.isHittable { done2.tap(); Thread.sleep(forTimeInterval: 0.4) }
        XCTAssertTrue(resetButton.isEnabled,
                      "Reset should enable after acknowledgement + RESET")
        shot(app, "en-reset-gating")
        enGoBack(app)
    }
}
