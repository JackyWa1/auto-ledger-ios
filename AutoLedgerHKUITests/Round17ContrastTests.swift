import XCTest

/// Round17：淺色外觀對比守衛。
/// 主題係固定深啡底；淺色外觀以前會令用系統預設前景色嘅標籤
/// （設定頁 Picker／Toggle／Label 等）變黑字 on 深啡卡
/// （1.19:1）。呢度用淺色外觀開 app、入設定 → 一般影相，
/// 截圖俾 CI 人手／agent 覆核標籤係咪奶油字；同時硬 assert
/// 關鍵行存在，唔好靜靜雞跳過。
final class Round17ContrastUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 180
        app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData", "-UITestLightAppearance"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10),
                      "Tab bar 冇出現")
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 0.4)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLightAppearanceKeepsDarkThemeLabelsReadable() {
        snap("round17-light-ledger")

        let settingsTab = app.tabBars.buttons["設定"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 5) && settingsTab.isHittable,
                      "搵唔到設定 tab")
        settingsTab.tap()
        snap("round17-light-settings")

        // 「一般」行本身就係 Label（系統預設前景色），係今次
        // 淺色外觀 bug 嘅代表；入到去再影 Picker／Toggle 嗰頁。
        let generalRow = app.buttons["一般"]
        var swipes = 0
        while !generalRow.isHittable && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        // RoundC: 存在唔等於撳得到（碌完可能半遮住），撳之前驗 hittable。
        XCTAssertTrue(generalRow.waitForExistence(timeout: 5) && generalRow.isHittable,
                      "搵唔到「一般」行")
        generalRow.tap()

        XCTAssertTrue(app.staticTexts["語言"].waitForExistence(timeout: 5),
                      "一般頁冇「語言」標籤")
        snap("round17-light-general")
    }
}
