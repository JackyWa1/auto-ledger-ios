import XCTest

/// Round16：VoiceOver 無障礙守衛。
/// 圖示掣要有 label 而且撳位最少 44pt；子分頁揀緊嗰個要有
/// selected trait；日曆格 label 要有完整日期（唔係淨係日數）。
final class Round16AccessibilityTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 180
        app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "Tab bar 冇出現")
    }

    func testHeaderIconButtonsHaveLabelsAnd44ptTargets() {
        for label in ["搜尋交易", "見圖入帳", "篩選", "新增交易"] {
            let button = app.buttons[label]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "搵唔到圖示掣「\(label)」")
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, "「\(label)」闊度細過 44pt")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "「\(label)」高度細過 44pt")
        }
    }

    func testSelectedSubTabExposesSelectedTrait() {
        let daily = app.buttons["每日"]
        XCTAssertTrue(daily.waitForExistence(timeout: 5), "搵唔到「每日」子分頁")
        XCTAssertTrue(daily.isSelected, "「每日」係揀緊嗰個子分頁，要有 selected trait")
        let calendar = app.buttons["日曆"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5), "搵唔到「日曆」子分頁")
        XCTAssertFalse(calendar.isSelected, "「日曆」唔係揀緊，唔應該有 selected trait")
    }

    func testCalendarDayLabelHasFullDate() {
        let calendar = app.buttons["日曆"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5) && calendar.isHittable,
                      "搵唔到「日曆」子分頁")
        calendar.tap()
        // 日曆格 label 格式：「yyyy年M月d日，今日／支出 …／未有支出」
        let predicate = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "年", "日，")
        let dayCell = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(dayCell.waitForExistence(timeout: 5),
                      "日曆格 label 要有完整年月日，唔可以淨係日數")
        XCTAssertGreaterThanOrEqual(dayCell.frame.height, 44, "日曆格高度細過 44pt")
    }
}
