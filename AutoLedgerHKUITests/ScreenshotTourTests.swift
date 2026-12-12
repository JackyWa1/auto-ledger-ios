import XCTest

/// 模擬器截圖巡遊：逐頁開、逐頁截圖，附件入 xcresult，
/// CI 再 export 做 artifact，唔使真機逐版影相。
/// 用 -UITestSeedData launch argument 入 in-memory 示範資料。
final class ScreenshotTourTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData"]
        app.launch()
    }

    // MARK: - Helpers

    private func snap(_ name: String) {
        // 等版面定落嚟先截，避免截到轉場一半。
        Thread.sleep(forTimeInterval: 0.6)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func tapTab(index: Int, label: String) -> Bool {
        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 10) else { return false }
        let byLabel = tabBar.buttons[label]
        if byLabel.exists {
            byLabel.tap()
            return true
        }
        let buttons = tabBar.buttons
        guard buttons.count > index else { return false }
        buttons.element(boundBy: index).tap()
        return true
    }

    /// 搵到就撳（要碌就碌），搵唔到回 false，唔好成個巡遊停低。
    @discardableResult
    private func tapText(_ text: String, maxSwipes: Int = 6) -> Bool {
        for _ in 0...maxSwipes {
            let button = app.buttons[text]
            if button.exists && button.isHittable {
                button.tap()
                return true
            }
            let staticText = app.staticTexts[text]
            if staticText.exists && staticText.isHittable {
                staticText.tap()
                return true
            }
            app.swipeUp()
        }
        return false
    }

    private func goBack() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists && back.isHittable {
            back.tap()
            Thread.sleep(forTimeInterval: 0.4)
        }
    }

    // MARK: - Tests

    func testTabsExist() {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15), "Tab bar 冇出現，app 可能開唔到")
        XCTAssertEqual(tabBar.buttons.count, 5, "應該有 5 個 tab：帳目/統計/AI/戶口/設定")
    }

    func testScreenshotTour() {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))

        // 帳目（每日）
        tapTab(index: 0, label: "帳目")
        snap("01-ledger-daily")

        // 新增交易 sheet（FAB）
        let addButton = app.buttons["addTransactionButton"]
        if addButton.waitForExistence(timeout: 5) {
            addButton.tap()
            snap("02-add-transaction")
            if app.buttons["取消"].exists {
                app.buttons["取消"].tap()
            } else {
                app.swipeDown()
            }
            Thread.sleep(forTimeInterval: 0.4)
        }

        // 帳目子分頁：日曆 / 預算 / 訂閱
        if tapText("日曆", maxSwipes: 0) { snap("03-ledger-calendar") }
        if tapText("預算", maxSwipes: 0) { snap("04-ledger-budget") }
        if tapText("訂閱", maxSwipes: 0) {
            snap("05-subscriptions")
            app.swipeUp()
            snap("06-subscriptions-scrolled")
            app.swipeDown()
        }
        _ = tapText("每日", maxSwipes: 0)

        // 統計
        tapTab(index: 1, label: "統計")
        snap("07-stats")
        app.swipeUp()
        snap("08-stats-scrolled")
        app.swipeUp()
        snap("09-stats-scrolled-2")

        // AI
        tapTab(index: 2, label: "AI")
        snap("10-ai")

        // 戶口
        tapTab(index: 3, label: "戶口")
        snap("11-accounts")

        // 設定 + 子頁
        tapTab(index: 4, label: "設定")
        snap("12-settings")

        if tapText("一般") {
            snap("13-settings-general")
            goBack()
        }
        if tapText("AI 及私隱") {
            snap("14-settings-ai-privacy")
            goBack()
        }
        if tapText("分類") {
            snap("15-settings-categories")
            goBack()
        }
        if tapText("捷徑設定核對") {
            snap("16-settings-shortcut-checklist")
            goBack()
        }
        if tapText("待確認交易") {
            snap("17-pending-queue")
            goBack()
        }

        // 返帳目作結，確認巡遊冇卡死喺子頁。
        tapTab(index: 0, label: "帳目")
        snap("18-ledger-final")
    }
}
