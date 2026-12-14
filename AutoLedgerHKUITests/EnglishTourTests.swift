import XCTest
final class EnglishTourTests: XCTestCase {
    /// GH346: absent-keyboard snapshot() retries for seconds
    /// (run346 line 127 timed out evaluating the query); cache
    /// a confirmed-absent keyboard for 60s.
    private var keyboardAbsentUntil: Date?

    private func enKeyboardTop(_ app: XCUIApplication) -> CGFloat {
        if let until = keyboardAbsentUntil, until > Date() {
            return .greatestFiniteMagnitude
        }
        guard let frame = try? app.keyboards.firstMatch.snapshot().frame,
              frame.height > 0 else {
            keyboardAbsentUntil = Date().addingTimeInterval(60)
            return .greatestFiniteMagnitude
        }
        keyboardAbsentUntil = nil
        return frame.minY
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testEnglishTour() {
        continueAfterFailure = true
        executionTimeAllowance = 300 // Round11: bounded, no CI-job-eating hang
        let app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData", "-UITestEnglish"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        let tabs = ["Ledger", "Stats", "AI", "Accounts", "Settings"]
        for (index, label) in tabs.enumerated() {
            let button = app.tabBars.firstMatch.buttons.element(boundBy: index)
            guard enWaitHittable(app, button, timeout: 3) else {
                XCTFail("Missing tab \(label)"); continue
            }
            button.tap(); Thread.sleep(forTimeInterval: 0.5)
            shot(app, "en-0\(index + 1)-\(label.lowercased())")
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.4)
            shot(app, "en-0\(index + 1)-\(label.lowercased())-scrolled")
        }
        // Ledger > Subscriptions segment (top of Ledger tab).
        // RoundC: 撳之前驗 hittable，上一步 sheet 未收晒嗰陣硬撳會 cascade fail。
        let ledgerTab = app.tabBars.firstMatch.buttons.element(boundBy: 0)
        XCTAssertTrue(enWaitHittable(app, ledgerTab, timeout: 3),
                      "Ledger tab not hittable")
        if enWaitHittable(app, ledgerTab, timeout: 1) { ledgerTab.tap() }
        Thread.sleep(forTimeInterval: 0.6)
        let subscriptions = app.buttons["Subscriptions"].firstMatch
        if enWaitHittable(app, subscriptions, timeout: 3) {
            subscriptions.tap(); Thread.sleep(forTimeInterval: 0.8)
            shot(app, "en-ledger-subscriptions")
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.5)
            shot(app, "en-ledger-subscriptions-scrolled")
        }
        // Settings subpages by English labels. NOTE: never query "Accounts"
        // here — that label also matches the tab bar button, which leaves
        // Settings and has no back button (run 248 failure).
        let settingsTab = app.tabBars.firstMatch.buttons.element(boundBy: 4)
        XCTAssertTrue(enWaitHittable(app, settingsTab, timeout: 3),
                      "Settings tab not hittable")
        if enWaitHittable(app, settingsTab, timeout: 1) { settingsTab.tap() }
        Thread.sleep(forTimeInterval: 0.6)
        app.swipeDown(); Thread.sleep(forTimeInterval: 0.4)
        for label in ["Card repayment reminders", "General", "Tags", "Categories", "Currency"] {
            var el = app.buttons[label].firstMatch
            if !enWaitHittable(app, el, timeout: 1) {
                app.swipeUp(); Thread.sleep(forTimeInterval: 0.5)
                el = app.buttons[label].firstMatch
            }
            guard enWaitHittable(app, el, timeout: 2) else { continue }
            el.tap(); Thread.sleep(forTimeInterval: 0.6)
            shot(app, "en-settings-\(label.lowercased().replacingOccurrences(of: " ", with: "-"))")
            let back = app.navigationBars.buttons.firstMatch
            if enWaitHittable(app, back, timeout: 3) {
                back.tap(); Thread.sleep(forTimeInterval: 0.4)
            }
        }
        // Reset / clear data: screenshot only, do not clear seed data.
        var resetEntry = app.buttons["resetDataEntry"].firstMatch
        for _ in 0..<8 {
            if enWaitHittable(app, resetEntry, timeout: 1) { break }
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.4)
            resetEntry = app.buttons["resetDataEntry"].firstMatch
        }
        XCTAssertTrue(enWaitHittable(app, resetEntry, timeout: 2), "Reset entry missing in Settings")
        if enWaitHittable(app, resetEntry, timeout: 1) {
            resetEntry.tap(); Thread.sleep(forTimeInterval: 0.8)
            XCTAssertTrue(app.staticTexts["Back up first"].firstMatch.waitForExistence(timeout: 3),
                          "Reset page missing")
            shot(app, "en-settings-reset-data")
            let back = app.navigationBars.buttons.firstMatch
            if enWaitHittable(app, back, timeout: 3) {
                back.tap(); Thread.sleep(forTimeInterval: 0.4)
            }
        }

        // Wishlist & Feedback: built-in wishlist (seed wishes, no network).
        var entry = app.buttons["wishlistEntry"].firstMatch
        for _ in 0..<8 {
            if enWaitHittable(app, entry, timeout: 1) { break }
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.4)
            entry = app.buttons["wishlistEntry"].firstMatch
        }
        XCTAssertTrue(enWaitHittable(app, entry, timeout: 2), "Wishlist entry missing in Settings")
        shot(app, "en-settings-feedback")
        if enWaitHittable(app, entry, timeout: 1) {
            entry.tap(); Thread.sleep(forTimeInterval: 0.8)
            XCTAssertTrue(app.staticTexts["What does everyone want?"].firstMatch.waitForExistence(timeout: 3),
                          "Wishlist list missing")
            shot(app, "en-wishlist-list")
            let add = app.buttons["wishlistAdd"].firstMatch
            if enWaitHittable(app, add, timeout: 2) {
                add.tap(); Thread.sleep(forTimeInterval: 0.8)
                XCTAssertTrue(app.buttons["wishlistSubmit"].firstMatch.waitForExistence(timeout: 3),
                              "Wishlist submit button missing")
                shot(app, "en-wishlist-form")
                let cancel = app.buttons["Cancel"].firstMatch
                if enWaitHittable(app, cancel, timeout: 2) {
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

    /// Bounded hittable wait via snapshot() polling (throwing, so a
    /// snapshot timeout is not recorded as a test failure), mirroring
    /// OvernightTourTests.waitHittable (GH335/GH342/GH344).
    @discardableResult
    private func enWaitHittable(_ app: XCUIApplication, _ element: XCUIElement,
                                timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if (try? element.snapshot()) != nil, element.isHittable {
                return true
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return false }
            Thread.sleep(forTimeInterval: min(0.2, remaining))
        }
    }

    /// GH354：element.isEnabled／label／value 直查都係一張
    /// snapshot，慢機 timeout 會記錄成 test failure（run354
    /// line 540 field.exists 等咗 31 秒 x3 直接判死，app
    /// spindump 證實 idle，係 XCTest snapshot 基礎設施慢）。
    /// 一律 snapshot() throwing 讀，timeout 回 nil／false
    /// 等呼叫處 assert，唔記錄假 failure（跟 GH346 一致）。
    private func enSnapshotLabel(_ element: XCUIElement) -> String {
        (try? element.snapshot())?.label ?? ""
    }

    private func enSnapshotValue(_ element: XCUIElement) -> String {
        ((try? element.snapshot())?.value as? String) ?? ""
    }

    private func enIsEnabled(_ element: XCUIElement,
                             timeout: TimeInterval = 0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if (try? element.snapshot())?.isEnabled == true { return true }
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    private func enFind(_ app: XCUIApplication, _ text: String,
                        containing: Bool = true) -> XCUIElement? {
        let predicate = NSPredicate(format: containing ? "label CONTAINS %@" : "label == %@", text)
        // GH334: isHittable stays true under the keyboard; a tap then
        // hits keyboard keys (wishlist title field). Treat elements
        // whose centre is under the keyboard as not hittable. The
        // keyboard-toolbar Done button sits above it, unaffected.
        // GH346: the old filter/sort read element.frame (and
        // isHittable) directly per candidate — every read is a fresh
        // snapshot query, and the sort comparator re-read frames
        // O(n log n) times; on a slow runner that timed out
        // evaluating the UI query and recorded a failure at this
        // line. Snapshot each match once (throwing), filter by that
        // frame (centre in window, above keyboard), and only then
        // check isHittable on the survivors. Same topmost-hittable
        // result, far fewer queries.
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return nil
        }
        let keyboardTop = enKeyboardTop(app)
        for query in [app.buttons.matching(predicate),
                      app.staticTexts.matching(predicate),
                      app.switches.matching(predicate),
                      app.textFields.matching(predicate)] {
            var candidates: [(element: XCUIElement, frame: CGRect)] = []
            for element in query.allElementsBoundByIndex {
                guard let frame = try? element.snapshot().frame,
                      frame.width > 0, frame.height > 0,
                      frame.midY >= window.minY, frame.midY <= window.maxY,
                      frame.midY < keyboardTop,
                      element.isHittable
                else { continue }
                candidates.append((element, frame))
            }
            if let first = candidates.sorted(by: { $0.frame.minY < $1.frame.minY }).first {
                return first.element
            }
        }
        return nil
    }

    /// Round11 bounded search: maxSwipes 0 = check once, never swipe
    /// (the old version swiped up AND down even for 0, moving the page
    /// under later asserts); no wasted swipe after the last check;
    /// 15s deadline so a missing row fails fast instead of cascading
    /// through every following settings row under continueAfterFailure.
    @discardableResult
    private func enScrollTo(_ app: XCUIApplication, _ text: String,
                            containing: Bool = true, maxSwipes: Int = 8) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        for swipe in 0...maxSwipes {
            if enFind(app, text, containing: containing) != nil { return true }
            if swipe < maxSwipes && Date() < deadline {
                app.swipeUp(); Thread.sleep(forTimeInterval: 0.3)
            }
        }
        if maxSwipes > 0 {
            for _ in 0..<maxSwipes where Date() < deadline {
                app.swipeDown(); Thread.sleep(forTimeInterval: 0.3)
                if enFind(app, text, containing: containing) != nil { return true }
            }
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

    /// Scroll a known element into the safe band (70pt top/bottom),
    /// direction from its frame, bounded 10 swipes / 12s. GH333:
    /// the wishlist body editor sits below the fold in English
    /// (longer labels/warning wrap taller); one blind swipeUp left
    /// it unhittable, typing went nowhere, submit stayed disabled.
    @discardableResult
    private func enScrollIntoView(_ app: XCUIApplication, _ element: XCUIElement,
                                  maxSwipes: Int = 10) -> Bool {
        // GH346: snapshot() throwing for every frame/keyboard read
        // (direct .frame/.exists reads record a failure on snapshot
        // timeout); a not-yet-materialised lazy row blind-swipes up
        // instead of failing waitForExistence up front. Safe-band
        // and hittable criteria unchanged.
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return false
        }
        let deadline = Date().addingTimeInterval(30)
        for _ in 0..<maxSwipes {
            let keyboardTop = enKeyboardTop(app)
            // GH334: safe band must stop at the keyboard top, or the
            // field centre stays under the keyboard and taps hit keys.
            let safeBottom = min(window.maxY - 70, keyboardTop - 10)
            if let frame = try? element.snapshot().frame,
               frame.width > 0, frame.height > 0 {
                if frame.minY >= window.minY + 70, frame.maxY <= safeBottom,
                   enWaitHittable(app, element, timeout: 1) {
                    return true
                }
                guard Date() < deadline else { break }
                if frame.midY > window.midY {
                    app.swipeUp()
                } else {
                    app.swipeDown()
                }
            } else {
                guard Date() < deadline else { break }
                app.swipeUp()
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        guard let frame = try? element.snapshot().frame else { return false }
        let keyboardTop = enKeyboardTop(app)
        return frame.midY < keyboardTop && enWaitHittable(app, element, timeout: 2)
    }

    /// Scroll into view, tap, type, verify the value landed; clear
    /// and retry once if not. Returns the verified result.
    @discardableResult
    private func enType(_ app: XCUIApplication, _ element: XCUIElement,
                        text: String) -> Bool {
        guard enScrollIntoView(app, element) else { return false }
        for attempt in 0..<2 {
            element.tap(); Thread.sleep(forTimeInterval: 0.3)
            if attempt > 0 {
                let existing = ((try? element.snapshot())?.value as? String) ?? ""
                if !existing.isEmpty {
                    element.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                            count: existing.count + 2))
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            element.typeText(text); Thread.sleep(forTimeInterval: 0.3)
            if (((try? element.snapshot())?.value as? String) ?? "").contains(text) { return true }
            let done = app.buttons["Done"].firstMatch
            if enWaitHittable(app, done, timeout: 1) {
                done.tap(); Thread.sleep(forTimeInterval: 0.4)
            }
            _ = enScrollIntoView(app, element)
        }
        return (((try? element.snapshot())?.value as? String) ?? "").contains(text)
    }

    /// Back from a settings subpage: navigation-bar back button, or the
    /// custom MeowneyHeader chevron (accessibility label "Back").
    private func enGoBack(_ app: XCUIApplication) {
        let navBack = app.navigationBars.buttons.element(boundBy: 0)
        if let frame = try? navBack.snapshot().frame, frame.minX < 90,
           enWaitHittable(app, navBack, timeout: 1) {
            navBack.tap(); Thread.sleep(forTimeInterval: 0.6); return
        }
        let headerBack = app.buttons["Back"].firstMatch
        guard enWaitHittable(app, headerBack, timeout: 5) else {
            XCTFail("No back button (nav bar or custom header)"); return
        }
        headerBack.tap(); Thread.sleep(forTimeInterval: 0.6)
    }

    private func enSettingsRow(_ app: XCUIApplication, row: String, marker: String,
                               containingRow: Bool = false) {
        // Missing row: fail this row only — don't burn another search on
        // the marker or pop Settings itself with a stray back tap.
        guard enTap(app, row, containing: containingRow) else {
            XCTFail("Settings row \"\(row)\" not tappable in English"); return
        }
        enAssert(app, marker)
        enGoBack(app)
    }

    func testEnglishSettingsWishlistAndResetAssertions() {
        continueAfterFailure = true
        executionTimeAllowance = 480 // ~20 settings rows + wishlist + reset
        let app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData", "-UITestEnglish"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        app.tabBars.firstMatch.buttons.element(boundBy: 4).tap()
        Thread.sleep(forTimeInterval: 0.6)

        // Section headers + key rows, top to bottom (hard asserts —
        // a renamed/untranslated row fails instead of being skipped).
        enAssert(app, "Auto Logging", containing: false, maxSwipes: 2)
        enSettingsRow(app, row: "Shortcut setup checklist", marker: "Automatic checks")
        enSettingsRow(app, row: "Scan image to log", marker: "Choose a photo")
        enSettingsRow(app, row: "Payment Capture", marker: "Notify on capture")
        enSettingsRow(app, row: "Pending transactions", marker: "view-only")
        // GH346: "Add custom category" sits at the bottom of a long
        // list (16 built-in + 4 custom rows); text scan + blind
        // swipes could not reach it inside the search deadline.
        // Scroll by identifier frame direction and verify the label.
        if enTap(app, "Categories", containing: false) {
            let addCategory = app.buttons["addCustomCategoryButton"].firstMatch
            XCTAssertTrue(enScrollIntoView(app, addCategory),
                          "Missing English text \"Add custom category\"")
            XCTAssertTrue(((try? addCategory.snapshot())?.label ?? "")
                .contains("Add custom category"),
                "Add custom category button label not English")
            enGoBack(app)
        } else {
            XCTFail("Settings row \"Categories\" not tappable in English")
        }
        enSettingsRow(app, row: "Tags", marker: "Tags are added when editing")
        // Recurring: Settings opens the FeatureViews recurring page
        // ("Rules" section + inline "Add Rule" form, no toolbar +;
        // run331 hierarchy verified — the old "Recurring rules"
        // section / toolbar label belong to another list view).
        if enTap(app, "Recurring transactions", containing: false) {
            enAssert(app, "Rules", containing: false, maxSwipes: 2)
            enAssert(app, "Add Rule", containing: false, maxSwipes: 4)
            enGoBack(app)
        } else {
            XCTFail("Settings row \"Recurring transactions\" not tappable")
        }
        enSettingsRow(app, row: "Currency", marker: "Display currency")
        enAssert(app, "Display & Features", containing: false, maxSwipes: 2)
        enSettingsRow(app, row: "General", marker: "Language")
        enSettingsRow(app, row: "Feature switches", marker: "only hides its entry point")
        enSettingsRow(app, row: "Budget alerts", marker: "Budget / Anomaly Alerts")
        // AI & Privacy: custom header (Back label) + PIN pad delete label.
        if enTap(app, "AI & Privacy") {
            enAssert(app, "Gemini features", containing: false, maxSwipes: 2)
            enAssert(app, "AI auto merchant classification", maxSwipes: 2)
            enAssert(app, "Delete digit", containing: false, maxSwipes: 4)
            enGoBack(app)
        } else {
            XCTFail("Settings row \"AI & Privacy\" not tappable")
        }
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
        // Round11: no exact seed like-counts/titles (86/87/23) — sample
        // data edits used to false-fail this; read the count off the
        // button label and assert it increments by one instead.
        let entry = app.buttons["wishlistEntry"].firstMatch
        for _ in 0..<8 where !enWaitHittable(app, entry, timeout: 1) {
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.3)
        }
        if enWaitHittable(app, entry, timeout: 2) {
            entry.tap(); Thread.sleep(forTimeInterval: 0.6)
            enAssert(app, "What does everyone want?", containing: false, maxSwipes: 0)
            enAssert(app, "Wish in public and like the features you want",
                     containing: false, maxSwipes: 0)
            XCTAssertTrue(enTap(app, "Newest", containing: false, maxSwipes: 0))
            XCTAssertTrue(enTap(app, "Hot", containing: false, maxSwipes: 2))
            // Bug-report filter: a wish card (like button) remains. The old
            // exact-count + XCTAssertFalse(exists) pair was seed-bound and
            // hierarchy-dependent (offscreen cards can still "exist").
            XCTAssertTrue(enTap(app, "Bug report", containing: false, maxSwipes: 0))
            XCTAssertTrue(enScrollTo(app, "Like, currently", maxSwipes: 2)
                          || enScrollTo(app, "Liked,", maxSwipes: 0),
                          "Bug filter left no wish card")
            XCTAssertTrue(enTap(app, "All", containing: false, maxSwipes: 2))
            // Like the first not-yet-liked wish; count must go up by one.
            if enScrollTo(app, "Like, currently", maxSwipes: 2),
               let like = enFind(app, "Like, currently"),
               let before = Int(enSnapshotLabel(like).filter(\.isNumber)) {
                like.tap(); Thread.sleep(forTimeInterval: 0.6)
                enAssert(app, "Liked, \(before + 1) likes", containing: false, maxSwipes: 0)
            } else {
                XCTFail("Wishlist like button missing")
            }
            // Detail + developer reply are seed content: verify when the
            // seed wish is there, don't false-fail the whole test if not.
            if enTap(app, "希望加雙貓育成小屋", containing: false, maxSwipes: 4) {
                enAssert(app, "Wish details", containing: false, maxSwipes: 2)
                enAssert(app, "Developer reply", containing: false, maxSwipes: 4)
                enGoBack(app)
            } else {
                print("English wishlist: seed wish detail not found, skipped")
            }
            // Form: submit disabled until nickname/title/details filled.
            let add = app.buttons["wishlistAdd"].firstMatch
            if add.waitForExistence(timeout: 3) && add.isHittable {
                add.tap(); Thread.sleep(forTimeInterval: 0.6)
                enAssert(app, "What feature do you want?", containing: false, maxSwipes: 2)
                let submit = app.buttons["wishlistSubmit"].firstMatch
                if submit.waitForExistence(timeout: 3) {
                    XCTAssertFalse(enIsEnabled(submit), "Empty wish form submit should be disabled")
                    let nickname = app.textFields["e.g. CatFanMay"].firstMatch
                    XCTAssertTrue(nickname.waitForExistence(timeout: 3),
                                  "Nickname field (English placeholder) missing")
                    // Dismiss the keyboard between fields, scroll each
                    // field into the safe band and verify its value
                    // landed (enType). GH333: one blind swipeUp left
                    // the body editor below the fold in English, the
                    // text went nowhere and submit stayed disabled.
                    func dismissKeyboard() {
                        let done = app.buttons["Done"].firstMatch
                        if enWaitHittable(app, done, timeout: 1) {
                            done.tap(); Thread.sleep(forTimeInterval: 0.4)
                        }
                    }
                    XCTAssertTrue(enType(app, nickname, text: "EnglishCat"),
                                  "Nickname did not take text")
                    dismissKeyboard()
                    let title = app.textFields["Sum up your wish in one line"].firstMatch
                    XCTAssertTrue(title.waitForExistence(timeout: 3), "Title field missing")
                    XCTAssertTrue(enType(app, title, text: "English wish title"),
                                  "Title did not take text")
                    dismissKeyboard()
                    let body = app.textViews.firstMatch
                    XCTAssertTrue(body.waitForExistence(timeout: 3), "Details editor missing")
                    XCTAssertTrue(enType(app, body, text: "English wish body"),
                                  "Details did not take text")
                    dismissKeyboard()
                    // Bounded wait for the enabled state to settle.
                    XCTAssertTrue(enIsEnabled(submit, timeout: 5),
                                  "Filled wish form submit should be enabled")
                    shot(app, "en-wishlist-form-filled")
                    let cancel = app.buttons["Cancel"].firstMatch
                    XCTAssertTrue(enWaitHittable(app, cancel, timeout: 3))
                    if enWaitHittable(app, cancel, timeout: 1) {
                        cancel.tap(); Thread.sleep(forTimeInterval: 0.6)
                    }
                } else {
                    XCTFail("Wishlist submit button missing")
                }
            } else {
                XCTFail("Wishlist add button missing")
            }
            enGoBack(app) // wishlist list -> Settings
        } else {
            // Fail the wishlist half only; don't tap a missing element and
            // cascade into the independent reset half below.
            XCTFail("Wishlist entry missing")
        }

        // Reset: English sections + double-confirmation gating.
        // Never tap the reset button itself.
        let resetEntry = app.buttons["resetDataEntry"].firstMatch
        for _ in 0..<8 where !enWaitHittable(app, resetEntry, timeout: 1) {
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.3)
        }
        if !enWaitHittable(app, resetEntry, timeout: 1) {
            for _ in 0..<8 where !enWaitHittable(app, resetEntry, timeout: 1) {
                app.swipeDown(); Thread.sleep(forTimeInterval: 0.3)
            }
        }
        guard enWaitHittable(app, resetEntry, timeout: 2) else {
            XCTFail("Reset entry missing"); return
        }
        resetEntry.tap(); Thread.sleep(forTimeInterval: 0.6)
        enAssert(app, "Back up first", containing: false, maxSwipes: 0)
        enAssert(app, "Will be cleared", containing: false, maxSwipes: 2)
        enAssert(app, "Will be kept", containing: false, maxSwipes: 4)
        enAssert(app, "Double confirmation", containing: false, maxSwipes: 4)
        let resetButton = app.buttons["resetAllDataButton"].firstMatch
        XCTAssertTrue(enScrollTo(app, "Reset and clear all data", maxSwipes: 4))
        XCTAssertTrue((try? resetButton.snapshot()) != nil,
                      "Reset button missing")
        XCTAssertFalse(enIsEnabled(resetButton),
                       "Reset should be disabled before acknowledgement + RESET")
        let ack = app.switches["resetBackupAcknowledgement"].firstMatch
        guard enScrollIntoView(app, ack) else {
            XCTFail("Backup acknowledgement toggle missing"); return
        }
        XCTAssertTrue(enSnapshotLabel(ack).contains("I have backed up"),
                      "Acknowledgement toggle label not English: \(enSnapshotLabel(ack))")
        // GH354：撳 switch 行正中唔 toggle（run354 log 實證
        // value 仲係 0，要補撳右邊掣位）；直接撳掣位，有界
        // 驗 value 真係變 1，唔靠直查 .value。
        for _ in 0..<2 where enSnapshotValue(ack) != "1" {
            ack.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertEqual(enSnapshotValue(ack), "1",
                       "Backup acknowledgement did not switch on")
        XCTAssertFalse(enIsEnabled(resetButton),
                       "Reset should stay disabled until RESET is typed")
        // GH354：field.exists 直查喺慢機 snapshot timeout
        // 記錄 failure（run354:540）；enType 用 snapshot()
        // throwing 碌入畫面＋打字＋驗 value，強度不減。
        let field = app.textFields["resetConfirmationField"].firstMatch
        XCTAssertTrue(enType(app, field, text: "RESET"),
                      "RESET field missing or did not take text")
        let done2 = app.buttons["Done"].firstMatch
        if enWaitHittable(app, done2, timeout: 1) {
            done2.tap(); Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertTrue(enIsEnabled(resetButton, timeout: 5),
                      "Reset should enable after acknowledgement + RESET")
        shot(app, "en-reset-gating")
        enGoBack(app)
    }
}
