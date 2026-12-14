import XCTest

/// 模擬器截圖巡遊：單一 launch 逐頁開、逐頁截圖，附件入 xcresult，
/// CI 再 export 做 artifact，唔使真機逐版影相。
/// 用 -UITestSeedData launch argument 入 in-memory 示範資料。
///
/// 設計原則：
/// - 全程只 launch 一次，避免第二次 launch 喺 CI 模擬器 flaky。
/// - 除核心 tab（5 個 tab 存在 + 切換到）之外，任何可選元素搵唔到
///   都唔 fail 成個巡遊：helper 搵到就撳／碌，搵唔到回 false 繼續行，
///   截圖本身就係證據，邊步冇入到由截圖睇得出。
/// - 會改資料嘅動作只做喺巡遊自己新增嗰筆（UITestMerchant）身上，
///   種子待確認交易只睇唔撳確認／垃圾桶掣，留返俾後面設定頁再影。
final class ScreenshotTourTests: XCTestCase {
    private var app: XCUIApplication!
    /// GH354：冇鍵盤嗰陣 snapshot() retry 幾秒（GH346
    /// English／Overnight 已實證同已 cache，呢度漏咗）；
    /// findTappable 每圈查鍵盤，58 張巡遊燒晒 allowance
    /// （run354 screenshot-tour job timeout cancelled）。
    /// 確認冇鍵盤 cache 60 秒，打字／收鍵盤先失效。
    private var keyboardAbsentUntil: Date?

    override func setUpWithError() throws {
        continueAfterFailure = true
        // Round11: single mega-tour, but still bounded (was: only the
        // 45-minute CI job timeout). Generous — 58 screenshots.
        executionTimeAllowance = 600
        app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData"]
        app.launch()
    }

    // MARK: - Helpers

    private func snap(_ name: String) {
        // 等版面定落嚟先截，避免截到轉場一半。0.4 已夠轉場，58 張 snap
        // 每張慳 0.2 = 成個巡遊慳十幾秒純 sleep。
        Thread.sleep(forTimeInterval: 0.3)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func wait(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    /// query 入面而家撳得到嘅元素，依畫面由上到下排。
    /// GH335：同 OvernightTour 一致——中心俾鍵盤遮住嘅元素
    /// isHittable 都回 true，tap 會撳中鍵盤（儲存掣實證風險）；
    /// frame 用 snapshot() 一次過攞，排序唔再逐個重新 snapshot
    /// （CI 慢機 snapshot timeout）。鍵盤 toolbar「完成」中心
    /// 喺鍵盤上面，唔受影響。
    private func hittableElements(_ query: XCUIElementQuery,
                                  keyboardTop: CGFloat) -> [XCUIElement] {
        var candidates: [(element: XCUIElement, frame: CGRect)] = []
        for element in query.allElementsBoundByIndex {
            guard let frame = try? element.snapshot().frame,
                  frame.width > 0, frame.height > 0,
                  frame.midY < keyboardTop, element.isHittable else { continue }
            candidates.append((element, frame))
        }
        return candidates.sorted { $0.frame.minY < $1.frame.minY }.map { $0.element }
    }

    private func keyboardTop() -> CGFloat {
        if let until = keyboardAbsentUntil, until > Date() {
            return .greatestFiniteMagnitude
        }
        let keyboard = app.keyboards.firstMatch
        guard let frame = try? keyboard.snapshot().frame, frame.height > 0 else {
            keyboardAbsentUntil = Date().addingTimeInterval(60)
            return .greatestFiniteMagnitude
        }
        keyboardAbsentUntil = nil
        return frame.minY
    }

    /// snapshot() throwing 版 hittable 等待（GH346／GH354：
    /// .exists／.isHittable 直查慢機 timeout 記錄 failure）。
    @discardableResult
    private func waitHittable(_ element: XCUIElement,
                              timeout: TimeInterval = 2) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if (try? element.snapshot()) != nil, element.isHittable {
                return true
            }
            guard Date() < deadline else { return false }
            wait(0.2)
        }
    }

    /// 搵一個撳得到嘅 button／staticText（exact label 或 containing）。
    /// 同名多個嗰陣預設揀最頂嗰個（例如統計粒度「日」 vs 趨勢粒度「日」，
    /// 統計嗰排喺上面）；bottommost 用喺 confirmationDialog 嘅確認掣。
    private func findTappable(_ text: String, containing: Bool, bottommost: Bool) -> XCUIElement? {
        let format = containing ? "label CONTAINS %@" : "label == %@"
        let predicate = NSPredicate(format: format, text)
        let top = keyboardTop()
        for query in [app.buttons.matching(predicate), app.staticTexts.matching(predicate), app.textFields.matching(predicate)] {
            let candidates = hittableElements(query, keyboardTop: top)
            if let element = bottommost ? candidates.last : candidates.first {
                return element
            }
        }
        return nil
    }

    /// 搵到就撳；唔喺畫面就碌上搵，碌到底都冇就碌返落搵一次。
    /// 搵唔到回 false，唔好成個巡遊停低。
    @discardableResult
    private func tapIfExists(
        _ text: String,
        containing: Bool = false,
        maxSwipes: Int = 6,
        bottommost: Bool = false
    ) -> Bool {
        // Round11 有界：單次搜尋 15 秒死線、查完最後一次唔白碌、
        // 向下碌返唔多過向上碌嘅次數（以前多碌一下，碌過頭）。
        let deadline = Date().addingTimeInterval(15)
        for swipe in 0...maxSwipes {
            if let element = findTappable(text, containing: containing, bottommost: bottommost) {
                element.tap()
                wait(0.4)
                return true
            }
            // RoundC: 碌完等定落嚟先查 isHittable／撳，唔好撳移動中元素。
            if swipe < maxSwipes && Date() < deadline { app.swipeUp(); wait(0.3) }
        }
        // 可能一早碌過頭／元素喺上面：碌返落再搵。
        if maxSwipes > 0 {
            for _ in 0..<maxSwipes where Date() < deadline {
                app.swipeDown(); wait(0.3); wait(0.3)
                if let element = findTappable(text, containing: containing, bottommost: bottommost) {
                    element.tap()
                    wait(0.4)
                    return true
                }
            }
        }
        return false
    }

    /// 用 accessibility identifier 搵掣撳（同 tapIfExists 一樣上下碌搵）。
    @discardableResult
    private func tapIdentifier(_ identifier: String, maxSwipes: Int = 8) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        for swipe in 0...maxSwipes {
            let element = app.buttons[identifier].firstMatch
            if waitHittable(element, timeout: 1) {
                element.tap()
                wait(0.5)
                return true
            }
            if swipe < maxSwipes && Date() < deadline { app.swipeUp(); wait(0.3) }
        }
        if maxSwipes > 0 {
            for _ in 0..<maxSwipes where Date() < deadline {
                app.swipeDown()
                let element = app.buttons[identifier].firstMatch
                if waitHittable(element, timeout: 1) {
                    element.tap()
                    wait(0.5)
                    return true
                }
            }
        }
        return false
    }

    /// 碌到文字出現喺畫面（唔撳），俾截圖影到嗰個位。
    @discardableResult
    private func scrollToText(_ text: String, containing: Bool = false, maxSwipes: Int = 8) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        for swipe in 0...maxSwipes {
            if findTappable(text, containing: containing, bottommost: false) != nil {
                return true
            }
            if swipe < maxSwipes && Date() < deadline { app.swipeUp(); wait(0.3) }
        }
        // RoundC: 同 tapIfExists 一致——碌過頭就碌返落搵，
        // 以前 scrollToText 冇呢步，過頭即假 fail。
        if maxSwipes > 0 {
            for _ in 0..<maxSwipes where Date() < deadline {
                app.swipeDown(); wait(0.3)
                if findTappable(text, containing: containing, bottommost: false) != nil {
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    private func tapTab(index: Int, label: String) -> Bool {
        // 有 sheet／子頁卡住就先試吓閂，唔好因為上一步收唔到尾而 fail 核心 tab。
        dismissKeyboard()
        if !waitHittable(app.tabBars.firstMatch, timeout: 1) {
            dismissSheet()
            if !waitHittable(app.tabBars.firstMatch, timeout: 1) {
                goBack()
            }
        }
        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 5) else { return false }
        let byLabel = tabBar.buttons[label]
        if waitHittable(byLabel, timeout: 1) {
            byLabel.tap()
            wait(0.4)
            return true
        }
        let buttons = tabBar.buttons
        guard buttons.count > index else { return false }
        // RoundC: fallback 撳之前等 hittable，唔好喺 sheet 未收晒嗰陣硬撳。
        let fallback = buttons.element(boundBy: index)
        guard waitHittable(fallback, timeout: 2) else { return false }
        fallback.tap()
        wait(0.4)
        return true
    }

    /// 收鍵盤：鍵盤 toolbar 有「完成」掣，唔好俾佢遮住 tab bar／下面啲掣。
    private func dismissKeyboard() {
        keyboardAbsentUntil = nil
        guard (try? app.keyboards.firstMatch.snapshot()) != nil else { return }
        if let done = findTappable("完成", containing: false, bottommost: false) {
            done.tap()
            wait(0.4)
        }
    }

    /// 閂 sheet：先收鍵盤，再試取消／關閉／完成掣，冇就由頂拖落嚟。
    private func dismissSheet() {
        dismissKeyboard()
        for label in ["取消", "關閉", "完成"] {
            if let button = findTappable(label, containing: false, bottommost: false) {
                button.tap()
                wait(0.5)
                return
            }
        }
        drag(fromX: 0.5, fromY: 0.12, toX: 0.5, toY: 0.95)
        wait(0.5)
    }

    /// 返上一頁：nav bar 返回掣優先；AI 及私隱頁 nav bar 收埋咗，
    /// 用自訂 header 左上角 chevron 嘅座標（customHeader）。
    private func goBack(customHeader: Bool = false) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if let frame = try? back.snapshot().frame, frame.minX < 90,
           waitHittable(back, timeout: 1) {
            back.tap()
            wait(0.5)
            return
        }
        if customHeader {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.097, dy: 0.11)).tap()
            wait(0.5)
            return
        }
        // 左邊緣掃入：interactive pop。
        drag(fromX: 0.01, fromY: 0.5, toX: 0.65, toY: 0.5)
        wait(0.5)
    }

    private func drag(fromX: CGFloat, fromY: CGFloat, toX: CGFloat, toY: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: fromX, dy: fromY))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: toX, dy: toY))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// 將欄碌入畫面安全帶（方向按 frame，有界 10 碌／30 秒）。
    /// GH335：商戶欄喺 Form 下半部、金額欄喺上半部，填完
    /// 一個另一個就離屏；舊版只查 isHittable，離屏就靜靜雞
    /// 回 false，金額入唔到、儲存掣 disable，巡遊影唔到
    /// filled 狀態。snapshot() throwing，timeout 嗰圈重查
    /// 唔碌、唔記錄 failure。
    @discardableResult
    private func scrollFieldIntoView(_ field: XCUIElement) -> Bool {
        guard field.waitForExistence(timeout: 15) else { return false } // CI356 慢機金額欄等耐啲
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return false
        }
        let deadline = Date().addingTimeInterval(30)
        var swipes = 0
        var inBandWaits = 0
        while true {
            if let frame = try? field.snapshot().frame,
               frame.width > 0, frame.height > 0 {
                if frame.minY >= window.minY + 70, frame.maxY <= window.maxY - 70 {
                    let top = keyboardTop()
                    if frame.midY < top, waitHittable(field, timeout: 1) { return true }
                    if frame.midY >= top {
                        dismissKeyboard()
                        wait(0.4)
                        if waitHittable(field, timeout: 1),
                           frame.midY < keyboardTop() {
                            return true
                        }
                        guard swipes < 10, Date() < deadline else { return false }
                        app.swipeUp(); swipes += 1; wait(0.3)
                        continue
                    }
                    inBandWaits += 1
                    guard inBandWaits <= 12, Date() < deadline else { return false }
                    wait(0.4)
                    continue
                }
                guard swipes < 10, Date() < deadline else {
                    return waitHittable(field, timeout: 1) && frame.midY < keyboardTop()
                }
                if frame.midY > window.midY { app.swipeUp() } else { app.swipeDown() }
            } else {
                inBandWaits += 1
                guard inBandWaits <= 12, Date() < deadline else { return false }
                wait(0.4)
                continue
            }
            swipes += 1
            wait(0.3)
        }
    }

    /// 填 text field，驗到 value 真係入咗先回 true。
    /// GH335（235 keyboard focus）：sheet 動畫未完嗰陣 tap
    /// 商戶欄落空，舊版照 typeText，XCTest 記錄「Neither
    /// element nor any descendant has keyboard focus」硬
    /// failure。而家撳完用 predicate 等 focus，有界重撳
    /// 三次，攞到 focus 先打字；打完驗 value，入唔到清走
    /// 重打一次（同 OvernightTour typeIntoField 一致）。
    @discardableResult
    private func typeIntoField(_ label: String, text: String) -> Bool {
        let field = app.textFields[label].firstMatch
        guard scrollFieldIntoView(field) else { return false }
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for attempt in 0..<2 {
            var hasFocus = false
            for _ in 0..<3 where !hasFocus {
                field.tap()
                let expectation = XCTNSPredicateExpectation(predicate: focused,
                                                            object: field)
                hasFocus = XCTWaiter().wait(for: [expectation], timeout: 3) == .completed
                if !hasFocus { wait(0.3) }
            }
            keyboardAbsentUntil = nil
            guard hasFocus else {
                dismissKeyboard()
                _ = scrollFieldIntoView(field)
                continue
            }
            if attempt > 0 {
                let existing = ((try? field.snapshot())?.value as? String) ?? ""
                if !existing.isEmpty, existing != label {
                    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                          count: existing.count + 2))
                    wait(0.2)
                }
            }
            field.typeText(text)
            wait(0.3)
            if (((try? field.snapshot())?.value as? String) ?? "").contains(text) { return true }
            dismissKeyboard()
            _ = scrollFieldIntoView(field)
        }
        return (((try? field.snapshot())?.value as? String) ?? "").contains(text)
    }

    /// 撳 Toggle 開關（switch 元素，label containing）。
    @discardableResult
    private func tapSwitch(_ label: String) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", label)
        guard let toggle = hittableElements(app.switches.matching(predicate), keyboardTop: keyboardTop()).first else {
            return false
        }
        let before = (try? toggle.snapshot())?.value as? String
        toggle.tap()
        wait(0.4)
        if ((try? toggle.snapshot())?.value as? String) == before {
            // 撳正中間有時撳唔中 switch 本體，補撳右邊掣位。
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            wait(0.4)
        }
        return true
    }

    // MARK: - Tests

    func testScreenshotTour() {
        // 單一 launch 完成全部檢查，避免第二次 launch 喺 CI 模擬器 flaky。
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "Tab bar 冇出現，app 可能開唔到")
        XCTAssertEqual(app.tabBars.firstMatch.buttons.count, 5, "應該有 5 個 tab：帳目/統計/AI/戶口/設定")

        // MARK: 帳目（每日）+ 待確認卡
        XCTAssertTrue(tapTab(index: 0, label: "帳目"), "切唔到帳目 tab")
        snap("01-ledger-daily-pending")
        // 待確認行三個 icon 掣（✕／鉛筆／✓）只驗存在，唔撳：
        // 撳咗種子待確認就會消失，後面設定 → 待確認交易冇嘢影。
        let pendingIcons = ["xmark", "pencil", "checkmark"].filter { (try? app.buttons[$0].snapshot()) != nil }
        print("ScreenshotTour pending icon buttons present: \(pendingIcons)")
        if tapIfExists("查看全部", containing: true, maxSwipes: 0) {
            snap("02-pending-sheet")
            dismissSheet() // 關閉
        }

        // MARK: 新增交易（FAB）填金額＋商戶＋分類再儲存
        let addButton = app.buttons["addTransactionButton"]
        if addButton.waitForExistence(timeout: 3), waitHittable(addButton, timeout: 2) {
            addButton.tap()
            wait(0.5)
            snap("03-add-transaction-sheet")
            typeIntoField("說明（商戶）", text: "UITestMerchant")
            dismissKeyboard()
            // GH335：金額欄 accessibility label 係「金額」，
            // 0.00 只係 placeholder；用 0.00 查欄永遠查唔到、
            // 金額入唔到、儲存掣一直 disable（OvernightTour
            // GH333 已實證，呢度係同一 latent bug）。
            typeIntoField("金額", text: "12.34")
            dismissKeyboard()
            if tapIfExists("分類", maxSwipes: 0) {
                snap("04-add-category-grid")
                if !tapIfExists("餐飲", maxSwipes: 2) {
                    dismissSheet()
                }
            }
            snap("05-add-transaction-filled")
            // 儲存掣喺 form 下半部，鍵盤開住都要碌到先撳到。
            tapIfExists("儲存", maxSwipes: 6)
            wait(0.6)
            if !waitHittable(addButton, timeout: 2) {
                // 儲存唔成功就取消收尾，唔好卡死喺 sheet。
                dismissSheet()
            }
            snap("06-ledger-after-add")
        }

        // MARK: 編輯自己新增嗰筆 + 分拆入口
        if tapIfExists("UITestMerchant", containing: true, maxSwipes: 8) { // GH341：交易行 combine label 含商戶名，exact 搵唔到
            snap("07-edit-transaction")
            // 分拆／移去垃圾桶喺編輯器最底 section。
            if scrollToText("分拆交易", maxSwipes: 6) {
                snap("08-edit-transaction-actions")
                if tapIfExists("分拆交易", maxSwipes: 0) {
                    snap("09-split-transaction")
                    dismissSheet() // 分拆頁取消掣／拖落閂
                    wait(0.4)
                }
            }
            dismissSheet() // 編輯器取消
        }

        // MARK: 左掃刪除自己新增嗰筆
        let addedRow = app.descendants(matching: .any).matching(identifier: "transactionRow-UITestMerchant").firstMatch // GH341：見上
        if waitHittable(addedRow, timeout: 2) {
            addedRow.swipeLeft()
            wait(0.5)
            snap("10-ledger-swipe-delete")
            let deleted = tapIfExists("Delete", maxSwipes: 0) || tapIfExists("刪除", maxSwipes: 0)
            if !deleted {
                // 掃唔出刪除掣就經編輯器移去垃圾桶（dialog 確認掣喺最底）。
                if tapIfExists("UITestMerchant", containing: true, maxSwipes: 0),
                   tapIfExists("移去垃圾桶", maxSwipes: 6) {
                    tapIfExists("移去垃圾桶", maxSwipes: 0, bottommost: true)
                }
            }
            wait(0.5)
            snap("11-ledger-after-delete")
        }

        // MARK: 帳目子分頁：日曆／預算／備註
        if tapIfExists("日曆", maxSwipes: 0) { snap("12-ledger-calendar") }
        if tapIfExists("預算", maxSwipes: 0) {
            snap("13-ledger-budget")
            if tapIfExists("修改", maxSwipes: 5) || tapIfExists("設定預算", maxSwipes: 2) {
                snap("14-budget-editor")
                // Overnight round7：預算編輯 sheet 有左上取消；
                // 唔好撳儲存（空金額而家會留低出錯誤，唔會閂）。
                if !tapIfExists("取消", maxSwipes: 0) { dismissSheet() }
            }
        }
        if tapIfExists("備註", maxSwipes: 0) { snap("15-ledger-notes") }

        // MARK: 訂閱雷達／目錄搜尋／編輯入口
        if tapIfExists("訂閱", maxSwipes: 0) {
            snap("16-subscriptions-radar")
            app.swipeUp()
            snap("17-subscriptions-scrolled")
            if tapIfExists("新增", maxSwipes: 6) {
                snap("18-subscription-add-editor")
                dismissSheet() // 取消
            }
            if tapIfExists("香港常用訂閱目錄", containing: true, maxSwipes: 6) {
                for _ in 0..<4 { app.swipeDown() }
                scrollToText("搜尋服務…", maxSwipes: 4)
                snap("19-subscription-catalog")
                if typeIntoField("搜尋服務…", text: "Netflix") {
                    snap("20-subscription-catalog-search")
                    // 撳搜尋結果嘅計劃行（價錢含「／月」）入編輯器，唔儲存。
                    if tapIfExists("／月", containing: true, maxSwipes: 4) {
                        snap("21-subscription-catalog-plan-editor")
                        dismissSheet() // 取消
                    }
                }
            }
        }
        dismissKeyboard() // 目錄搜尋鍵盤唔好遮住 tab bar
        if tapIfExists("每日", maxSwipes: 0) { snap("22-ledger-daily-return") }

        // MARK: 統計 日／周／月 + 圖表掃動 + 趨勢／商戶
        XCTAssertTrue(tapTab(index: 1, label: "統計"), "切唔到統計 tab")
        snap("23-stats-month")
        // 粒度掣同趨勢卡同名（日／月），揀最頂嗰個即係統計粒度排。
        if tapIfExists("日", maxSwipes: 0) { snap("24-stats-day") }
        if tapIfExists("周", maxSwipes: 0) { snap("25-stats-week") }
        if tapIfExists("月", maxSwipes: 0) { snap("26-stats-month-return") }
        drag(fromX: 0.25, fromY: 0.5, toX: 0.78, toY: 0.5) // 向右掃圖表睇上一期
        wait(0.5)
        snap("27-stats-chart-swiped")
        if scrollToText("支出趨勢", maxSwipes: 8) {
            app.swipeUp() // 俾趨勢圖成張入畫面
            snap("28-stats-trend")
            if tapIfExists("週", maxSwipes: 0) { snap("29-stats-trend-week") }
            drag(fromX: 0.25, fromY: 0.55, toX: 0.78, toY: 0.55) // 掃趨勢圖換窗口
            wait(0.5)
            snap("30-stats-trend-swiped")
        }
        if scrollToText("商戶排行榜", maxSwipes: 8) {
            app.swipeUp()
            snap("31-stats-merchant-ranking")
            if tapIfExists("第 1 名", containing: true, maxSwipes: 2) {
                snap("32-stats-merchant-detail")
                dismissSheet() // 完成
            }
        }

        // MARK: AI chips
        XCTAssertTrue(tapTab(index: 2, label: "AI"), "切唔到 AI tab")
        snap("33-ai-home")
        if scrollToText("照現在這樣用", containing: true, maxSwipes: 8) {
            snap("34-ai-chips")
            if tapIfExists("照現在這樣用", containing: true, maxSwipes: 0) {
                wait(0.8) // 本機 AI 即答，唔使等網絡
                snap("35-ai-chip-answer")
            }
        }

        // MARK: 戶口 + 戶口詳情
        XCTAssertTrue(tapTab(index: 3, label: "戶口"), "切唔到戶口 tab")
        snap("36-accounts")
        if tapIfExists("銀行", maxSwipes: 4) {
            snap("37-account-detail")
            dismissSheet() // 詳情 sheet 冇關閉掣，拖落閂
        }

        // MARK: 設定 + 全部子頁（依列表由上到下順序入，少碌啲）
        XCTAssertTrue(tapTab(index: 4, label: "設定"), "切唔到設定 tab")
        snap("38-settings")

        if tapIfExists("捷徑設定核對", containing: true, maxSwipes: 6) {
            snap("39-settings-shortcut-checklist")
            app.swipeUp()
            snap("40-settings-shortcut-checklist-scrolled")
            goBack()
        }
        if tapIfExists("見圖入帳", containing: true, maxSwipes: 6) {
            // 未解鎖 Gemini 嗰陣頂部有「Gemini 未解鎖」提示（locked 狀態）。
            snap("41-settings-image-capture-locked")
            goBack()
        }
        if tapIfExists("信用卡還款提醒", containing: true, maxSwipes: 6) {
            snap("42-settings-repayment")
            // Round11: 唔好即刻 exists 硬 assert 種子/日期相關 banner
            // （lazy list 未 render 嘅 row exists=false、收埋嘅 row 又
            // 可能 exists=true，兩個方向都假 fail）。碌到先驗；
            // 收埋檢查改 isHittable，唔受 hierarchy 殘留影響。
            XCTAssertTrue(scrollToText("已逾期", containing: true, maxSwipes: 2),
                          "逾期卡 banner 應該顯示已逾期")
            XCTAssertFalse(waitHittable(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "提前 7 日提醒")).firstMatch, timeout: 1),
                           "還款設定預設應該收埋")
            if tapIfExists("信用卡還款提醒設定", containing: true, maxSwipes: 2) {
                snap("43-settings-repayment-expanded")
                XCTAssertTrue(scrollToText("恒生信用卡", containing: true, maxSwipes: 2),
                              "展開後應該見到未到期卡")
            }
            goBack()
        }
        if tapIfExists("付款擷取", containing: true, maxSwipes: 6) {
            snap("44-settings-payment-capture")
            goBack()
        }
        if tapIfExists("待確認交易", containing: true, maxSwipes: 6) {
            snap("45-settings-pending")
            goBack()
        }
        if tapIfExists("分類", containing: true, maxSwipes: 6) {
            snap("46-settings-categories")
            if tapIfExists("新增自訂分類", containing: true, maxSwipes: 8) {
                snap("47-settings-category-editor")
                dismissSheet() // 分類編輯 sheet 冇取消掣，拖落閂，唔儲存
            }
            goBack()
        }
        if tapIfExists("一般", containing: true, maxSwipes: 6) {
            snap("48-settings-general")
            // 語言 picker：只開嚟影，唔揀 English（揀咗之後啲 label 變晒）。
            if tapIfExists("語言", containing: true, maxSwipes: 2) {
                snap("49-settings-language-picker")
                let back = app.navigationBars.buttons.element(boundBy: 0)
                if let frame = try? back.snapshot().frame, frame.minX < 90,
                   waitHittable(back, timeout: 1) {
                    back.tap() // picker 推入式列表：返回一般頁
                } else {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.07)).tap() // menu 式：撳出面閂
                }
                wait(0.5)
            }
            // 隱藏結餘：開嚟影再閂返，唔好影響之後截圖。
            if scrollToText("隱藏結餘", containing: true, maxSwipes: 6), tapSwitch("隱藏結餘") {
                snap("50-settings-hide-balances-on")
                tapSwitch("隱藏結餘")
                wait(0.4)
            }
            goBack()
        }
        if tapIfExists("功能開關", containing: true, maxSwipes: 6) {
            snap("51-settings-feature-switches")
            goBack()
        }
        if tapIfExists("AI 及私隱", containing: true, maxSwipes: 6) {
            snap("52-settings-ai-privacy")
            goBack(customHeader: true)
        }
        if tapIfExists("垃圾桶", containing: true, maxSwipes: 8) {
            // 左掃刪咗嗰筆 UITestMerchant 應該喺呢度（3 日內可還原）。
            snap("53-settings-trash")
            goBack()
        }

        // MARK: 許願意見區（-UITestSeedData 本機示範許願，唔出網絡）
        if tapIdentifier("wishlistEntry") {
            snap("54-wishlist-list")
            if tapIfExists("希望加雙貓育成小屋", maxSwipes: 0) {
                snap("55-wishlist-detail")
                goBack(customHeader: true)
            }
            if tapIdentifier("wishlistAdd", maxSwipes: 0) {
                snap("56-wishlist-form")
                dismissSheet() // 取消，唔提交
            }
            goBack(customHeader: true)
        }

        // 重置／清空資料：只影確認頁，唔真係清空種子資料。
        if tapIdentifier("resetDataEntry") {
            snap("57-settings-reset-data")
            goBack()
        }

        // 返帳目作結，確認巡遊冇卡死喺子頁。
        XCTAssertTrue(tapTab(index: 0, label: "帳目"), "巡遊完切唔返帳目 tab")
        _ = tapIfExists("每日", maxSwipes: 0)
        snap("58-ledger-final")
    }
}
