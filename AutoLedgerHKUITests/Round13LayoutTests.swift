import XCTest
import UIKit

/// Round13：Dynamic Type（AX 大字級）／橫向／iPad 版面巡遊。
/// - AX：launch argument -UITestAXLarge 將 app 固定做 accessibility3
///   字級（DEBUG only，見 UITestSupport.isAXLarge），逐個 tab 入去
///   驗 tab bar 同頁首掣仲喺畫面入面、撳得到，並截圖留底。
/// - 橫向：iPad 支援四個方向，旋轉後應該真係變橫向而且版面可用；
///   iPhone 喺 project.yml 鎖死直向，旋轉後應該保持直向唔好亂版
///   （呢個係現行設計，唔係 bug——改唔改開橫向要 Wong 決定）。
/// 兩個 test 都用 -UITestSeedData 種子，唔掂真資料、唔出網絡。
final class Round13LayoutTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        executionTimeAllowance = 300
        app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData"]
    }

    override func tearDownWithError() throws {
        // 方向係模擬器全域狀態，唔還原會污染之後嘅 test。
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 0.4)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func tapTab(_ index: Int) -> Bool {
        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 5), tabBar.buttons.count > index else { return false }
        let button = tabBar.buttons.element(boundBy: index)
        // RoundC: 轉 tab／旋轉動畫途中單次 isHittable 會假 fail，等最多約 2 秒。
        var polls = 0
        while !button.isHittable && polls < 10 {
            Thread.sleep(forTimeInterval: 0.2); polls += 1
        }
        guard button.isHittable else { return false }
        button.tap()
        Thread.sleep(forTimeInterval: 0.6)
        return true
    }

    /// tab bar 五個掣全部喺畫面入面而且撳得到。
    private func assertTabBarUsable(_ context: String) {
        let window = app.windows.firstMatch.frame
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "\(context)：tab bar 冇出現")
        XCTAssertGreaterThanOrEqual(tabBar.buttons.count, 5, "\(context)：tab 掣唔夠 5 個")
        for index in 0..<min(tabBar.buttons.count, 5) {
            let button = tabBar.buttons.element(boundBy: index)
            XCTAssertTrue(button.isHittable, "\(context)：第 \(index) 個 tab 撳唔到")
            XCTAssertTrue(window.contains(button.frame),
                          "\(context)：第 \(index) 個 tab 超出畫面 \(button.frame) vs \(window)")
        }
    }

    func testAccessibilityLargeTypeAllTabs() {
        app.launchArguments += ["-UITestAXLarge"]
        app.launch()
        assertTabBarUsable("AX3 帳目")
        print("Round13 AX3 window: \(app.windows.firstMatch.frame)")

        // 帳目頁首三個 icon 掣 + FAB：AX 字級下唔好俾擠出畫面。
        let window = app.windows.firstMatch.frame
        for label in ["搜尋交易", "見圖入帳", "篩選", "新增交易"] {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 3) && button.isHittable,
                          "AX3：「\(label)」撳唔到")
            XCTAssertTrue(window.contains(button.frame),
                          "AX3：「\(label)」超出畫面 \(button.frame) vs \(window)")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44,
                                        "AX3：「\(label)」撳位矮過 44pt")
        }
        snap("round13-ax3-01-ledger")

        // 日曆子分頁：AX 格仔撐高之後說明文字仲喺度、子分頁撳得返。
        let calendarTab = app.buttons["日曆"].firstMatch
        if calendarTab.waitForExistence(timeout: 3) && calendarTab.isHittable {
            calendarTab.tap()
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertTrue(app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "格仔下面係嗰日支出總額")
            ).firstMatch.waitForExistence(timeout: 3), "AX3：日曆說明文字唔見咗")
            snap("round13-ax3-02-calendar")
            let dailyTab = app.buttons["每日"].firstMatch
            if dailyTab.exists && dailyTab.isHittable { dailyTab.tap() }
            Thread.sleep(forTimeInterval: 0.4)
        } else {
            XCTFail("AX3：日曆子分頁撳唔到")
        }

        // 其餘四個 tab 逐個入：唔 crash、tab bar 仲用得、截圖。
        let names = ["stats", "ai", "accounts", "settings"]
        for (offset, name) in names.enumerated() {
            XCTAssertTrue(tapTab(offset + 1), "AX3：入唔到第 \(offset + 1) 個 tab（\(name)）")
            assertTabBarUsable("AX3 \(name)")
            snap("round13-ax3-0\(offset + 3)-\(name)")
        }
    }

    func testLandscapeOrientationBehaviour() {
        app.launch()
        assertTabBarUsable("直向")
        snap("round13-landscape-01-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1.0)
        let window = app.windows.firstMatch.frame
        print("Round13 after rotate window: \(window), idiom pad=\(UIDevice.current.userInterfaceIdiom == .pad)")

        if UIDevice.current.userInterfaceIdiom == .pad {
            // iPad：四方向支援，應該真係橫向，內容封頂置中後照用得。
            XCTAssertGreaterThan(window.width, window.height,
                                 "iPad 旋轉後冇變橫向：\(window)")
            assertTabBarUsable("iPad 橫向")
            XCTAssertTrue(tapTab(1), "iPad 橫向入唔到統計 tab")
            snap("round13-landscape-02-ipad-stats")
            XCTAssertTrue(tapTab(0), "iPad 橫向返唔到帳目 tab")
            snap("round13-landscape-03-ipad-ledger")
        } else {
            // iPhone：project.yml 鎖死直向，旋轉後保持直向、版面唔亂。
            XCTAssertLessThan(window.width, window.height,
                              "iPhone 應該鎖直向，但視窗變咗橫向：\(window)")
            assertTabBarUsable("iPhone 旋轉後（鎖直向）")
            snap("round13-landscape-02-iphone-portrait-locked")
        }

        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.8)
        assertTabBarUsable("旋轉返直向")
    }
}
