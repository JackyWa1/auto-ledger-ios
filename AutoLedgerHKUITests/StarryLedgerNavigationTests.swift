import XCTest

final class StarryLedgerNavigationTests: XCTestCase {
    private func launch(_ options: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITestSeedData"] + options
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        return app
    }

    private func switchTheme(_ name: String, in app: XCUIApplication) {
        app.tabBars.buttons["設定"].tap()
        let choice = app.buttons[name].firstMatch
        if !choice.waitForExistence(timeout: 1) {
            let link = app.buttons["settings.featureSwitches"].firstMatch
            for _ in 0..<8 where !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.isHittable)
            link.tap()
        }
        XCTAssertTrue(choice.waitForExistence(timeout: 4))
        choice.tap()
        app.tabBars.buttons["帳目"].tap()
    }

    func testSwitchToCatsAndBackKeepsDailySummaryAccessible() {
        let app = launch()
        let pet = app.buttons["ledger.petCats"].firstMatch
        let card = app.buttons["ledger.smartCheck"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        XCTAssertFalse(pet.exists)
        switchTheme("雙貓星夜", in: app)
        XCTAssertTrue(pet.waitForExistence(timeout: 4))
        pet.tap()
        XCTAssertEqual(pet.value as? String, "呼嚕呼嚕")
        XCTAssertFalse(app.buttons["summary.done"].exists)
        card.tap()
        let done = app.buttons["summary.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 4))
        done.tap()
        switchTheme("經典原版", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        XCTAssertFalse(pet.exists)
    }

    func testHiddenNetDoesNotLeakThroughVoiceOverOrDailySheet() {
        let app = launch("-UITestEnglish", "-UITestStarryCats", "-UITestHideBalances")
        let net = app.descendants(matching: .any)["ledger.starryNet"].firstMatch
        XCTAssertTrue(net.waitForExistence(timeout: 6))
        XCTAssertEqual(net.label, "Net Amount hidden")
        app.buttons["ledger.smartCheck"].firstMatch.tap()
        XCTAssertTrue(app.buttons["summary.done"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["summary.total"].exists)
    }

    func testAccessibilitySizeUsesOriginalSummaryLayout() {
        let app = launch("-UITestStarryCats", "-UITestAXLarge")
        XCTAssertTrue(app.buttons["ledger.smartCheck"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["ledger.petCats"].exists)
    }

    func testMatchedSubscriptionNoteCanBeEditedWithoutExposingReceipt() {
        let app = launch("-UITestEnglish", "-UITestStarryCats", "-UITestPairedSubscription")
        let row = app.descendants(matching: .any)["transactionRow-Aurora Mobile"].firstMatch
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(row.label.contains("Family"))
        XCTAssertTrue(row.label.contains("Subscription matched"))
        XCTAssertFalse(row.label.contains("0123456789abcdef01234567"))
        row.tap()
        let field = app.textFields["Notes"].firstMatch
        XCTAssertTrue(app.buttons["editorConfirmButton"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<5 where !field.isHittable { app.swipeUp() }
        XCTAssertTrue(field.isHittable)
        XCTAssertEqual(field.value as? String, "Family")
        XCTAssertTrue(app.descendants(matching: .any)["editor.subscriptionMatched"].firstMatch.exists)
        field.tap()
        field.typeText(" Plan")
        app.buttons["editorConfirmButton"].firstMatch.tap()
        let updated = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                  "Family Plan", "Subscription matched")
        let ready = XCTNSPredicateExpectation(predicate: updated, object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        XCTAssertFalse(row.label.contains("0123456789abcdef01234567"))
    }

    func testPendingPreviewShowsHeldRowsWithoutLeakingAmountsInActions() {
        let app = launch("-UITestEnglish", "-UITestStarryCats", "-UITestHideBalances", "-UITestPrivatePending")
        let summary = app.descendants(matching: .any)["pending.batchSummary"].firstMatch
        for _ in 0..<5 where !summary.exists { app.swipeUp() }
        XCTAssertTrue(summary.exists)
        XCTAssertTrue(summary.label.contains("Batch ready: 1"))
        XCTAssertTrue(summary.label.contains("Check separately: 3"))
        let warning = app.descendants(matching: .any)["pending.review"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["pending.hint"].firstMatch.exists)
        for action in ["Skip", "Edit", "Confirm"] {
            let control = app.buttons["pending" + action + "-Aurora ****"].firstMatch
            XCTAssertTrue(control.exists)
            XCTAssertEqual(control.label, action + " Aurora ****")
        }
        for amount in ["234.50", "6789", "777"] {
            let match = NSPredicate(format: "label CONTAINS %@", amount)
            XCTAssertFalse(app.staticTexts.matching(match).firstMatch.exists)
        }
    }

    func testReviewHintsStayPrivateWithLargeText() {
        let app = launch("-UITestEnglish", "-UITestPrivatePending", "-UITestStarryCats",
                         "-UITestHideBalances", "-UITestReviewHints", "-UITestAXLarge")
        let hint = app.descendants(matching: .any)["pending.hint"].firstMatch
        for _ in 0..<6 where !hint.exists { app.swipeUp() }
        XCTAssertTrue(hint.exists)
        XCTAssertTrue(hint.label.contains("Check how many times you were charged"))
        for value in ["234.50", "6789", "777", "Aurora"] {
            XCTAssertFalse(hint.label.contains(value))
        }
    }

    private func openAllPending(_ app: XCUIApplication) {
        let all = app.buttons["pendingViewAllButton"].firstMatch
        for _ in 0..<10 where !all.isHittable { app.swipeUp() }
        XCTAssertTrue(all.isHittable)
        all.tap()
        XCTAssertTrue(app.navigationBars["待確認交易"].waitForExistence(timeout: 5))
    }

    func testOriginalPendingListDoesNotShowCats() {
        let app = launch()
        openAllPending(app)
        XCTAssertFalse(app.buttons["pending.petCats"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["pending.inboxSummary"].firstMatch.exists)
    }

    func testFullPendingListKeepsCountsAndPrivacyWhenPettingCats() {
        let app = launch("-UITestStarryCats", "-UITestPrivatePending", "-UITestHideBalances",
                         "-UITestLightAppearance", "-UITestReviewHints")
        openAllPending(app)
        let summary = app.descendants(matching: .any)["pending.inboxSummary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        let initial = summary.label
        XCTAssertTrue(initial.contains("共 4 筆待確認"))
        XCTAssertTrue(initial.contains("當中 3 筆要逐筆核對"))
        let pet = app.buttons["pending.petCats"].firstMatch
        XCTAssertTrue(pet.isHittable)
        pet.tap()
        XCTAssertEqual(pet.value as? String, "呼嚕呼嚕")
        XCTAssertEqual(summary.label, initial)
        XCTAssertFalse(initial.contains("Aurora"))
        for fragment in ["234.50", "6789", "777"] {
            let exposed = NSPredicate(format: "label CONTAINS %@", fragment)
            XCTAssertFalse(app.staticTexts.matching(exposed).firstMatch.exists)
        }
    }

    private func openBudget(_ app: XCUIApplication) {
        let budget = app.buttons["預算"].firstMatch
        XCTAssertTrue(budget.waitForExistence(timeout: 5))
        budget.tap()
        XCTAssertTrue(app.staticTexts["每日可用金額"].firstMatch.waitForExistence(timeout: 5))
    }

    func testBudgetTrialIsOffByDefault() {
        let app = launch()
        openBudget(app)
        XCTAssertFalse(app.textFields["budget.testPrice"].exists)
    }

    func testBudgetTrialShowsAndClearsAnEstimate() {
        let app = launch("-UITestStarryCats", "-UITestPurchasePreview")
        openBudget(app)
        let input = app.textFields["budget.testPrice"]
        for _ in 0..<4 where !input.isHittable { app.swipeUp() }
        XCTAssertTrue(input.isHittable)
        input.tap()
        input.typeText("600")
        let result = app.descendants(matching: .any)["budget.previewResult"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 4))
        XCTAssertTrue(result.label.contains("買完每日可用"))
        app.buttons["budget.clearPreview"].tap()
        XCTAssertFalse(result.exists)
    }

    func testHiddenBudgetHasNoTrialOrSpendingChart() {
        let app = launch("-UITestPurchasePreview", "-UITestHideBalances")
        openBudget(app)
        XCTAssertTrue(app.descendants(matching: .any)["budget.hidden"].firstMatch.exists)
        XCTAssertFalse(app.textFields["budget.testPrice"].exists)
        XCTAssertFalse(app.staticTexts["每日支出趨勢"].exists)
    }

    func testLiveBudgetCardIsOnlyInCurrentMonth() {
        let app = launch()
        openBudget(app)
        let current = app.descendants(matching: .any)["budget.currentPeriods"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["budget.petCats"].firstMatch.exists)
        app.buttons["ledgerPreviousMonth"].firstMatch.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: current)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
        XCTAssertTrue(app.staticTexts["呢個月已經完結。"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["ledgerNextMonth"].firstMatch.tap()
        XCTAssertTrue(current.waitForExistence(timeout: 5))
    }

    func testStarryBudgetKeepsTheAmountWhilePettingCats() {
        let app = launch("-UITestStarryCats")
        openBudget(app)
        let pet = app.buttons["budget.petCats"].firstMatch
        let usage = app.descendants(matching: .any)["budget.usage"].firstMatch
        XCTAssertTrue(pet.waitForExistence(timeout: 5))
        XCTAssertTrue(usage.waitForExistence(timeout: 5))
        let initial = usage.label
        XCTAssertTrue(initial.contains("已用"))
        pet.tap()
        XCTAssertEqual(pet.value as? String, "呼嚕呼嚕")
        XCTAssertEqual(usage.label, initial)
        XCTAssertFalse(app.textFields["budget.testPrice"].exists)
    }

    func testStarryBudgetHiddenModeRemovesProgressAndTrial() {
        let app = launch("-UITestStarryCats", "-UITestHideBalances", "-UITestPurchasePreview", "-UITestAXLarge")
        openBudget(app)
        XCTAssertTrue(app.descendants(matching: .any)["budget.hidden"].firstMatch.waitForExistence(timeout: 4))
        for id in ["budget.balance", "budget.usage", "budget.editMonth", "budget.testPrice", "budget.currentPeriods"] {
            XCTAssertFalse(app.descendants(matching: .any)[id].firstMatch.exists)
        }
        XCTAssertFalse(app.staticTexts["每日支出趨勢"].exists)
    }
    private func openChecks(_ app: XCUIApplication) {
        let card = app.buttons["ledger.smartCheck"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        card.tap()
        let checks = app.buttons["summary.smartCheck"].firstMatch
        XCTAssertTrue(checks.waitForExistence(timeout: 5))
        for _ in 0..<5 where !checks.isHittable { app.swipeUp() }
        XCTAssertTrue(checks.isHittable)
        checks.tap()
    }

    func testSmartCheckDefaultKeepsClassicSummary() {
        let app = launch()
        openChecks(app)
        XCTAssertTrue(app.staticTexts["smartCheck.dailySummary"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["smartCheck.petCats"].exists)
    }

    func testSmartCheckPettingPreservesAmount() {
        let app = launch("-UITestStarryCats", "-UITestEnglish")
        openChecks(app)
        let pet = app.buttons["smartCheck.petCats"].firstMatch
        let total = app.staticTexts["smartCheck.total"].firstMatch
        XCTAssertTrue(pet.waitForExistence(timeout: 6))
        XCTAssertTrue(total.exists)
        let amount = total.label
        pet.tap()
        XCTAssertEqual(pet.value as? String, "Purring")
        XCTAssertEqual(total.label, amount)
        pet.tap()
        XCTAssertEqual(total.label, amount)
    }

    func testSmartCheckHidingBalancesRemovesHeader() {
        let app = launch("-UITestStarryCats", "-UITestHideBalances")
        openChecks(app)
        XCTAssertTrue(app.descendants(matching: .any)["smartCheck.masked"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["smartCheck.petCats"].exists)
        XCTAssertFalse(app.staticTexts["smartCheck.dailySummary"].exists)
        XCTAssertFalse(app.staticTexts["smartCheck.total"].exists)
    }
}
