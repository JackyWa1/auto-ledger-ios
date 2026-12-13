import XCTest

/// 待確認卡捲動重影／重複行回歸測試。
/// 以前成張待確認卡係每日 List 入面一整行超高複合 VStack
/// （內含 ForEach、AnyLayout、confirmationDialog），捲動嗰陣
/// cell 高度快取同重用對唔上，卡同下面日子行重疊、出重影
/// 甚至重複行。修好之後卡拆做逐行獨立 row；呢度捲上捲落
/// 幾轉之後，待確認標題、預覽確認掣、「查看全部」掣都只
/// 應該各得一個，而且畫面位置唔可以互相重疊。
/// 用 -UITestSeedData 種子（3 筆待確認，預覽頭 2 筆）。
final class PendingCardScrollTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 180
        app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "Tab bar 冇出現")
    }

    private func wait(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    /// 標籤完全相同嘅元素數目（重影／重複 cell 會令數目多過 1）。
    private func count(_ query: XCUIElementQuery, label: String) -> Int {
        query.matching(NSPredicate(format: "label == %@", label)).count
    }

    func testPendingCardDoesNotDuplicateOrOverlapAfterScrolling() {
        let header = app.staticTexts["待確認交易"]
        XCTAssertTrue(header.waitForExistence(timeout: 10), "待確認卡標題冇出現")

        // 捲落去再捲返上嚟幾轉，逼 List 重用待確認嗰幾行嘅 cell。
        for _ in 0..<3 {
            app.swipeUp()
            wait(0.4)
        }
        for _ in 0..<4 {
            app.swipeDown()
            wait(0.4)
        }
        wait(0.6)

        XCTAssertTrue(header.waitForExistence(timeout: 5), "捲返上嚟之後待確認卡標題唔見咗")
        XCTAssertEqual(count(app.staticTexts, label: "待確認交易"), 1,
                       "待確認標題重複出現（重影／重複 cell）")
        // 種子 3 筆待確認，預覽頭 2 筆（FIFO：的士、網上商店），
        // 查看全部掣寫「仲有 1 筆，查看全部」。
        XCTAssertEqual(count(app.buttons, label: "仲有 1 筆，查看全部"), 1,
                       "查看全部掣重複出現（重影／重複 cell）")
        XCTAssertEqual(count(app.buttons, label: "全部移去垃圾桶"), 1,
                       "全部移去垃圾桶掣重複出現（重影／重複 cell）")
        let confirmButtons = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "確認 "))
        XCTAssertEqual(confirmButtons.count, 2,
                       "預覽確認掣應該啱啱 2 個，實際 \(confirmButtons.count) 個")

        // 位置唔重疊：標題喺查看全部掣上面，兩個確認掣上下分開。
        let viewAll = app.buttons["仲有 1 筆，查看全部"]
        XCTAssertTrue(viewAll.exists, "查看全部掣唔存在")
        XCTAssertLessThanOrEqual(header.frame.maxY, viewAll.frame.minY + 1,
                                 "待確認標題同查看全部掣重疊")
        let frames = confirmButtons.allElementsBoundByIndex
            .map(\.frame)
            .sorted { $0.minY < $1.minY }
        if frames.count == 2 {
            XCTAssertLessThanOrEqual(frames[0].maxY, frames[1].minY + 1,
                                     "兩個預覽確認掣互相重疊")
            XCTAssertLessThanOrEqual(frames[1].maxY, viewAll.frame.minY + 1,
                                     "預覽行同查看全部掣重疊")
        }

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "pending-card-after-scroll"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
