import XCTest

/// 隔夜補覆蓋巡遊（Partition C）：補 ScreenshotTourTests 只影唔撳／未入嘅位。
/// 每個 test 自己 launch 一次 -UITestSeedData（in-memory 種子，唔掂真資料、
/// 唔出網絡：Gemini 未解鎖、許願係本機示範、匯率唔撳上網更新）。
/// 同截圖巡遊唔同，呢度核心動作有硬 assert（確認／分拆／還原／搜尋…），
/// 搵唔到掣即 fail，唔好靜靜雞跳過當過咗。
final class OvernightTourTests: XCTestCase {
    private var app: XCUIApplication!
    /// GH346：鍵盤唔存在嗰陣 snapshot() 會 retry 幾秒到十幾秒
    /// （run346 settings 一次 19 秒、ledger 每圈 5-9 秒），
    /// searchText 每圈查一次就燒晒 30 秒死線。確認冇鍵盤之後
    /// cache 60 秒；打字 focus helper 先失效重查，
    /// 唔會將鍵盤下面嘅元素誤判 hittable（GH334 不減）。
    private var keyboardAbsentUntil: Date?

    override func setUpWithError() throws {
        continueAfterFailure = true
        // Round11: 每個 test 有上限，唔好一個卡死食晒 CI 45 分鐘 job。
        // 設定全行嗰個自己再放寬（見 testSettingsAllRowsAndFeatureCentre）。
        executionTimeAllowance = 300
        app = XCUIApplication()
        app.launchArguments += ["-UITestSeedData"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "Tab bar 冇出現")
    }

    // MARK: - Helpers

    private func wait(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    private func snap(_ name: String) {
        wait(0.3)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 鍵盤頂 Y（冇鍵盤回無限大）。GH335：一次 find 查三種
    /// query，以前每種都重新查鍵盤 exists＋frame，成個搜尋
    /// loop 嘅 snapshot 數目翻倍，CI 慢機直接 snapshot timeout
    /// （CRUD 153 實證）。而家 find 只查一次傳入嚟。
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

    /// tap／打字之後鍵盤狀態可能變，cache 即刻失效（見上）。
    private func invalidateKeyboardCache() { keyboardAbsentUntil = nil }

    private func hittable(_ query: XCUIElementQuery,
                          keyboardTop knownKeyboardTop: CGFloat? = nil) -> [XCUIElement] {
        // GH334：isHittable 喺鍵盤遮住元素嗰陣都回 true（貼上文字
        // 「本機解析做草稿」掣中心喺鍵盤下面，tap 撳中鍵盤、解析
        // 冇發生）。中心俾鍵盤遮住嘅元素當唔 hittable，searchText
        // 先會收鍵盤／碌開再撳。鍵盤 toolbar「完成」中心喺鍵盤
        // 上面，唔受影響。
        // GH335：frame 用 snapshot() 一次過攞（throwing，timeout
        // 唔會記錄成 test failure）；排序用已攞到嘅 frame，
        // 唔再逐個重新 snapshot。
        // GH342：GH340 改用 NSPredicate "isHittable == true"
        // 喺 query 層篩，CI 證實 isHittable 唔係 query
        // predicate 嘅有效 key path（Invalid key path），
        // 查詢即刻爆。GH344：改用 snapshot.isHittable 又
        // compile 爆——XCUIElementSnapshot 根本冇
        // isHittable，呢個 property 只喺 XCUIElement 上面。
        // 而家逐個 match：snapshot() throwing 攞 frame
        // 篩中心位置（window 入面＋鍵盤上面，timeout 唔
        // 記錄 failure），位置合格先直查 element.isHittable；
        // query 本身已用 label／identifier 篩窄，match
        // 數目細。半截露喺邊緣嘅元素就算有 hittable
        // point 都唔揀（GH339），等搜尋碌到佢完整入
        // 畫面先撳，強度不減。
        let top = knownKeyboardTop ?? keyboardTop()
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return []
        }
        return hittableCandidates(query, window: window, keyboardTop: top)
            .map { $0.element }
    }

    /// query 入面真係 hittable 嘅 match（中心喺 window 入面、
    /// 唔俾鍵盤遮住），按 frame.minY 排序。GH342／GH344：
    /// isHittable 唔可以入 NSPredicate（Invalid key path），
    /// XCUIElementSnapshot 亦冇 isHittable（compile 爆），
    /// 只可以直查 element.isHittable。逐個 match 先
    /// snapshot() throwing 驗 frame 中心位置（timeout 唔
    /// 記錄 failure，GH335），位置合格先查 isHittable，
    /// 唔合格嘅 match 唔使俾多一次查詢。
    private func hittableCandidates(_ query: XCUIElementQuery,
                                    window: CGRect, keyboardTop top: CGFloat)
        -> [(element: XCUIElement, frame: CGRect)] {
        var candidates: [(element: XCUIElement, frame: CGRect)] = []
        for element in query.allElementsBoundByIndex {
            guard let frame = try? element.snapshot().frame,
                  frame.width > 0, frame.height > 0, frame.midY < top,
                  frame.midY >= window.minY, frame.midY <= window.maxY,
                  element.isHittable
            else { continue }
            candidates.append((element, frame))
        }
        return candidates.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// 一次 scan 同時攞 hittable match 同任何 match 嘅 frame。
    /// GH339：舊版 searchText 每圈先 find（3 種 query）再
    /// anyMatch（再 3 種 query）再 snapshot 目標，CI 慢機每圈
    /// 幾秒，30 秒死線碌幾下就燒晒，目標未入畫面已經判死
    /// （CRUD 商戶行／目錄搜尋欄 cascade）。而家一圈只 scan
    /// 一次：掣優先、之後 staticText、之後 textField（同舊版
    /// 次序一致）；冇 hittable 先用最接近畫面中心嘅 match
    /// frame 決定碌邊個方向（GH334）。
    private func scanText(_ text: String, containing: Bool,
                          bottommost: Bool = false)
        -> (hittable: XCUIElement?, anyFrame: CGRect?) {
        let predicate = NSPredicate(format: containing ? "label CONTAINS %@" : "label == %@", text)
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return (nil, nil)
        }
        let top = keyboardTop()
        var bestFrame: CGRect? = nil
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for query in [app.buttons.matching(predicate),
                      app.staticTexts.matching(predicate),
                      app.textFields.matching(predicate)] {
            // GH342／GH344：isHittable 唔可以入 query
            // predicate（Invalid key path），snapshot 亦冇
            // isHittable，逐個 match snapshot() 驗中心位置
            // ＋直查 element.isHittable（見
            // hittableCandidates）。篩唔到先掃全部
            // match 嘅 frame 決定碌邊個方向。snapshot()
            // throwing，timeout 唔會記錄成 failure（GH335）。
            let candidates = hittableCandidates(query, window: window,
                                                keyboardTop: top)
            if !candidates.isEmpty {
                return (bottommost ? candidates.last?.element
                                   : candidates.first?.element,
                        candidates.first?.frame)
            }
            for element in query.allElementsBoundByIndex {
                guard let frame = try? element.snapshot().frame,
                      frame.width > 0, frame.height > 0 else { continue }
                let distance = abs(frame.midY - window.midY)
                if distance < bestDistance {
                    bestDistance = distance
                    bestFrame = frame
                }
            }
        }
        return (nil, bestFrame)
    }

    private func find(_ text: String, containing: Bool, bottommost: Bool = false) -> XCUIElement? {
        scanText(text, containing: containing, bottommost: bottommost).hittable
    }

    /// 有界搜尋核心：maxSwipes 0 = 只查一次唔碌；目標存在但唔
    /// hittable 就按 frame 位置碌啱方向；目標唔存在先碌上後碌落。
    /// 總碌數上限 2*maxSwipes、30 秒死線，失敗即刻返 false 等
    /// assert 報，唔好 continueAfterFailure 之下逐行 cascade。
    /// GH334：CI 每輪查詢要 4-5 秒，15 秒死線碌 4 下就燒晒，
    /// 目標未入畫面已經判死（新增交易後搵商戶實證）。
    /// GH339：目標喺 window 入面但唔 hittable，舊版一律
    /// swipeUp——但帳目頁固定頁首＋子分頁＋摘要佔頂約 260pt、
    /// tab bar＋FAB 佔底，目標俾頁首遮住嗰陣 swipeUp 只會將
    /// 佢推得更入頁首下面，來回震盪燒晒碌數（待確認確認掣／
    /// 商戶行實證）。而家先收鍵盤＋短等動畫／toast，仲唔
    /// hittable 就向離開最近遮擋邊嘅方向碌：上半屏向下碌
    /// （內容向下移，離開頁首），下半屏向上碌（離開 tab bar）。
    private func searchText(_ text: String, containing: Bool, maxSwipes: Int,
                            bottommost: Bool) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(30)
        // GH340：window frame 用 snapshot() throwing 攞，
        // 唔用 .frame 直查（timeout 記錄 failure）。
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return nil
        }
        var swipesLeft = maxSwipes * 2
        var blindSwipes = 0
        var obscuredWaits = 0
        while true {
            let scan = scanText(text, containing: containing, bottommost: bottommost)
            if let element = scan.hittable {
                return element
            }
            guard swipesLeft > 0, Date() < deadline else { return nil }
            if let targetFrame = scan.anyFrame {
                if targetFrame.midY > window.maxY - 60 {
                    app.swipeUp(); obscuredWaits = 0
                } else if targetFrame.midY < window.minY + 60 {
                    app.swipeDown(); obscuredWaits = 0
                } else {
                    // 喺畫面入面但唔 hittable：鍵盤／toast／動畫
                    // 先短等兩圈，之後向離開遮擋邊方向碌（見上）。
                    if obscuredWaits == 0 { dismissKeyboard() }
                    obscuredWaits += 1
                    if obscuredWaits <= 2 {
                        wait(0.4)
                        continue
                    }
                    dragAwayFromObscuredEdge(frame: targetFrame, window: window)
                    obscuredWaits = 0
                }
            } else if blindSwipes < maxSwipes {
                app.swipeUp(); blindSwipes += 1
            } else {
                app.swipeDown()
            }
            swipesLeft -= 1
            // RoundC: 碌完等版面定落嚟先再查 isHittable／撳，
            // 減速途中查會假陰性、撳移動中元素會撳失。
            wait(0.3)
        }
    }

    /// 搵到就撳（方向感知有界搜尋，見 searchText）。
    @discardableResult
    private func tapText(_ text: String, containing: Bool = false, maxSwipes: Int = 6,
                         bottommost: Bool = false) -> Bool {
        guard let element = searchText(text, containing: containing,
                                       maxSwipes: maxSwipes, bottommost: bottommost)
        else { return false }
        element.tap(); wait(0.5); return true
    }

    @discardableResult
    private func scrollToText(_ text: String, containing: Bool = false, maxSwipes: Int = 8) -> Bool {
        searchText(text, containing: containing, maxSwipes: maxSwipes, bottommost: false) != nil
    }

    /// 元素喺 window 入面但俾遮住嗰陣，用細 drag 向離開遮擋
    /// 邊方向移約 15% 屏高，唔用全屏 swipe：全屏 swipeDown
    /// 喺 sheet 頂會拖閂 sheet，全屏 swipeUp 又會將元素由底
    /// 遮擋區推入頂遮擋區來回震盪（GH339）。細 drag 移出
    /// 頁首／tab bar 遮擋已經夠，唔 overshoot。
    private func dragAwayFromObscuredEdge(frame: CGRect, window: CGRect) {
        if frame.midY < window.midY {
            drag(fromX: 0.5, fromY: 0.42, toX: 0.5, toY: 0.58)
        } else {
            drag(fromX: 0.5, fromY: 0.58, toX: 0.5, toY: 0.42)
        }
    }

    /// 將已知元素碌到真係撳得到（中心喺 window 入面、唔俾
    /// 鍵盤遮住、isHittable），方向按 frame 決定，有界
    /// 10 碌／30 秒。
    /// GH333：貼上文字欄／許願詳細欄以前只碌一下就硬撳，欄仲喺
    /// fold 下面嗰陣 tap/typeText 全部落空，之後成串 assert cascade。
    /// GH335：window frame 只查一次、element 用 snapshot()
    /// 一次過攞 frame、snapshot timeout 嗰圈等一等重查唔碌、
    /// 唔俾 XCTest 記錄「Failed to get matching snapshot」。
    /// towardTop：已知元素喺上面（目錄搜尋欄碌返上去）而
    /// lazy 內容未 materialize、frame 攞唔到嗰陣，向下碌
    /// （內容向下移）搵返佢，唔好一律 swipeUp 越碌越遠。
    /// GH339：舊版「上下各留 70pt 安全帶」同真版面唔符——
    /// 帳目頁固定頁首＋子分頁＋摘要佔頂約 260pt、tab bar＋
    /// FAB 佔底約 140pt，元素中心喺 70pt 帶入面但俾頁首／
    /// tab bar 遮住嗰陣，舊版當 toast／動畫等 12 圈就判死，
    /// 永遠唔碌（目錄搜尋欄 824／839 實證：reposition 一下
    /// swipeUp 將欄推入頁首下面，之後點等都唔 hittable）。
    /// 而家唔用假安全帶：hittable 就即刻收；喺 window 入面
    /// 但唔 hittable 就短等兩圈（動畫／toast），之後向離開
    /// 最近遮擋邊方向碌（上半屏向下、下半屏向上）；中心離開
    /// window 就按位置碌返入嚟。元素未 materialize（Form／
    /// List lazy row 喺 fold 外，waitForExistence 等極都冇）
    /// 就短等 sheet 動畫之後盲碌搵：towardTop 向下、否則
    /// 向上（欄多數喺下面），唔再企定等 8 秒判死（編輯器
    /// 重開搵備註欄實證）。
    @discardableResult
    private func scrollIntoView(_ element: XCUIElement, maxSwipes: Int = 10,
                                towardTop: Bool = false) -> Bool {
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return false
        }
        let deadline = Date().addingTimeInterval(45)
        var swipes = 0
        var waits = 0
        var hadFrame = false
        while true {
            if let frame = try? element.snapshot().frame,
               frame.width > 0, frame.height > 0 {
                if !hadFrame { hadFrame = true; waits = 0 }
                if frame.midY >= window.minY, frame.midY <= window.maxY {
                    let top = keyboardTop()
                    if frame.midY >= top {
                        // 俾鍵盤遮住：收鍵盤再用新 frame 查；收唔到
                        // 就碌上將欄推到鍵盤上面，唔好等死線燒晒。
                        dismissKeyboard()
                        wait(0.4)
                        if let fresh = try? element.snapshot().frame,
                           fresh.midY >= window.minY, fresh.midY <= window.maxY,
                           fresh.midY < keyboardTop(),
                           waitHittable(element, timeout: 0.5) {
                            return true
                        }
                        guard swipes < maxSwipes, Date() < deadline else {
                            return false
                        }
                        app.swipeUp(); swipes += 1; waits = 0; wait(0.3)
                        continue
                    }
                    // GH342：snapshot polling 短等 hittable（見
                    // waitHittable），唔直查 .isHittable。
                    if waitHittable(element, timeout: 0.5) { return true }
                    // 喺 window 入面但唔 hittable：俾固定頁首／
                    // tab bar／toast／動畫遮住。短等兩圈，之後
                    // 向離開最近遮擋邊方向碌，唔好等死（GH339）。
                    waits += 1
                    if waits <= 2 {
                        guard Date() < deadline else { return false }
                        wait(0.4)
                        continue
                    }
                    guard swipes < maxSwipes, Date() < deadline else {
                        return false
                    }
                    dragAwayFromObscuredEdge(frame: frame, window: window)
                    swipes += 1; waits = 0; wait(0.3)
                    continue
                }
                // 中心離開 window：按位置碌返入嚟。碌數／死線用晒
                // 先至接受半截露邊但真係 hittable 嘅元素。
                guard swipes < maxSwipes, Date() < deadline else {
                    return frame.midY < keyboardTop()
                        && waitHittable(element, timeout: 2)
                }
                if frame.midY > window.midY { app.swipeUp() } else { app.swipeDown() }
                swipes += 1; waits = 0; wait(0.3)
                continue
            }
            // 元素未 materialize／snapshot timeout：短等 sheet
            // 動畫（towardTop 唔等，元素要碌返上去先出現），
            // 之後盲碌搵，方向見上；有界唔無限等。
            waits += 1
            if waits <= 2, !towardTop {
                guard Date() < deadline else { return false }
                wait(0.4)
                continue
            }
            guard swipes < maxSwipes, Date() < deadline else { return false }
            if towardTop { app.swipeDown() } else { app.swipeUp() }
            swipes += 1; wait(0.3)
        }
    }

    /// 撳欄之後等佢真係攞到 keyboard focus，先好 typeText。
    /// GH335：sheet 動畫未完／欄俾人遮住嗰陣 tap 落空，之後
    /// typeText 會俾 XCTest 記錄「Neither element nor any
    /// descendant has keyboard focus」硬 failure（ScreenshotTour
    /// 235 實證），唔係回 false 咁簡單。有界重撳三次，每次
    /// 等鍵盤出現（caller 再驗 value），等唔到就回 false
    /// 等 caller assert。
    @discardableResult
    private func focusField(_ element: XCUIElement) -> Bool {
        invalidateKeyboardCache()
        // GH346：predicate expectation 等 focus，慢機每次都要
        // capture debug description（17-30 秒），金額欄 tap
        // 三次都確認唔到 focus、typeText 根本冇試就判死
        // （run347 CRUD 金額打唔入）。唔再用 predicate
        // expectation；鍵盤真係彈咗出嚟當 focus 成功，
        // caller 之後驗
        // value 入唔入到，強度不減。
        // Compile fix：XCUIElement 冇 hasKeyboardFocus
        // member（snapshot 都冇），直查嗰個 property
        // compile 爆，唔好再寫。predicate
        // "hasKeyboardFocus == true" 係有效 KVC key path
        // （ScreenshotTour 一直用緊），但 expectation
        // timeout 慢機 capture debug description 問題如上
        // （GH346），唔用返。改等鍵盤真係出現：waitFor-
        // Existence 內部 polling、timeout 唔記錄 failure，
        // 亦唔使逐圈 snapshot 查鍵盤（冇鍵盤嗰陣 snapshot
        // retry 好耐，見 keyboardTop cache）。caller
        // （typeIntoField／typeIntoEditor）打完字會驗
        // value 真係入咗，入唔到收鍵盤重撳重打，強度不減。
        for _ in 0..<3 {
            element.tap()
            // 鍵盤本身已經開住（上一欄打完直接撳下一欄）
            // 嗰陣 waitForExistence 即刻 true，俾少少時間
            // focus 轉移／鍵盤動畫定落嚟先返，唔好即刻
            // typeText 撞「冇 keyboard focus」硬 failure。
            wait(0.4)
            if app.keyboards.firstMatch.waitForExistence(timeout: 4) {
                // 鍵盤狀態啱啱變咗，keyboardTop 嘅「冇
                // 鍵盤」cache 唔可以再用。
                invalidateKeyboardCache()
                return true
            }
            wait(0.3)
        }
        return false
    }

    /// 有界等元素 hittable。GH342：GH340 改用 NSPredicate
    /// "isHittable == true" expectation，CI 證實 isHittable
    /// 唔係有效 predicate key path（Invalid key path）。
    /// GH344：snapshot.isHittable 又 compile 爆——
    /// XCUIElementSnapshot 冇 isHittable，只喺
    /// XCUIElement 上面。改用 polling：每圈先 snapshot()
    /// throwing 確認元素存在兼 hierarchy 有反應（timeout
    /// 唔記錄 failure，元素未存在照等），先直查
    /// element.isHittable，唔好喺 snapshot timeout 嗰陣
    /// 再直查累積記錄 failure（CRUD FAB poll 25 圈
    /// 實證）。0.2 秒一圈、死線前最後一查唔跳過，
    /// timeout 語意同 caller assert 強度不變。
    @discardableResult
    private func waitHittable(_ element: XCUIElement,
                              timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if (try? element.snapshot()) != nil, element.isHittable {
                return true
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return false }
            wait(min(0.2, remaining))
        }
    }

    /// 元素 value（snapshot 版，throwing 唔記錄 failure）。
    private func snapshotValue(_ element: XCUIElement) -> String {
        ((try? element.snapshot())?.value as? String) ?? ""
    }

    /// GH354：.isEnabled 直查慢機 snapshot timeout 記錄
    /// failure（English reset run354:540 同類）；snapshot()
    /// throwing 讀，timeout 回 false 等 assert 報。
    private func snapshotIsEnabled(_ element: XCUIElement) -> Bool {
        (try? element.snapshot())?.isEnabled == true
    }

    /// 有界等掣 enable（toast／動畫／state 更新期間唔好即刻判死）。
    /// GH340：exists＋isEnabled 逐圈查係兩張 snapshot，改
    /// predicate expectation 等。
    @discardableResult
    private func waitEnabled(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true"),
            object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// 有界等元素消失（sheet 收起／待確認確認完掣冇咗）。
    /// GH339：儲存後只等 FAB 存在＋hittable 唔夠——FAB 喺
    /// sheet 後面都存在，sheet 收起動畫慢嗰陣跟住 tapText
    /// 搵商戶行，行喺 sheet 後面唔 hittable，searchText
    /// 就碌編輯器 Form 燒晒碌數，之後成串 CRUD cascade。
    /// 等編輯器標題真係消失先返列表查行。元素本身唔存在
    /// 就即刻 true（唔好等 predicate 超時）。
    @discardableResult
    private func waitForDisappearance(_ element: XCUIElement,
                                      timeout: TimeInterval = 5) -> Bool {
        // GH340：exists 直查係一張 snapshot，timeout 記錄
        // failure；snapshot() throwing 冇呢個問題。
        if (try? element.snapshot()) == nil { return true }
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// 等交易編輯器 sheet 收晒（標題消失），唔係等固定秒數。
    @discardableResult
    private func waitEditorDismissed(_ title: String) -> Bool {
        waitForDisappearance(app.staticTexts[title].firstMatch)
    }

    private func assertText(_ text: String, containing: Bool = true, maxSwipes: Int = 8,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(scrollToText(text, containing: containing, maxSwipes: maxSwipes),
                      "搵唔到文字「\(text)」", file: file, line: line)
    }

    @discardableResult
    private func tapTab(_ index: Int) -> Bool {
        dismissKeyboard()
        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 5),
              tabBar.buttons.allElementsBoundByIndex.count > index else { return false }
        let button = tabBar.buttons.element(boundBy: index)
        // RoundC: sheet 收起動畫途中 tab bar 存在但未 hittable，
        // 單次檢查會假 fail；等最多約 2 秒。GH342：用
        // snapshot polling 等（見 waitHittable）。
        guard waitHittable(button, timeout: 2) else { return false }
        button.tap(); wait(0.6); return true
    }

    private func dismissKeyboard() {
        // GH340：snapshot() throwing 查鍵盤，唔用 exists 直查。
        // GH346：cache 未過期即係啱啱確認冇鍵盤，唔使再查；
        // 查到冇鍵盤就 set cache，撳完成收鍵盤就失效重查。
        if let until = keyboardAbsentUntil, until > Date() { return }
        guard let frame = try? app.keyboards.firstMatch.snapshot().frame,
              frame.height > 0 else {
            keyboardAbsentUntil = Date().addingTimeInterval(60)
            return
        }
        keyboardAbsentUntil = nil
        if let done = find("完成", containing: false) { done.tap(); wait(0.4) }
        invalidateKeyboardCache()
    }

    /// 撳帳目頁固定頁首掣（篩選／上個月／下個月）。
    /// GH335：頁首喺 List 外面嘅 VStack，永遠唔會碌走；舊版
    /// 用 searchText 碌住搵「篩選」，只會將 List 碌離待確認區、
    /// 燒 30 秒死線，menu 開咗但清除掣未 materialize 嗰陣
    /// 第二次重撳仲會喺 menu 開住嗰陣亂碌（355 實證）。而家
    /// 直接等掣 hittable（搜尋欄收起動畫完）先撳，唔碌。
    /// GH346：頁首掣用 identifier 查——「篩選」生效中 label
    /// 會變「篩選（生效中）」、「上個月／下個月」統計頁都有
    /// 同名掣，label firstMatch 可能揀中隱藏分頁嗰粒，5 秒
    /// waitHittable 喺慢機一兩圈 snapshot 就燒晒（GH346
    /// 篩選／月份 cascade）。identifier 鎖定帳目頁首嗰粒，
    /// 有界等 15 秒 hittable 先撳，assert 強度不變。
    private func headerButton(_ label: String) -> XCUIElement {
        let identifier: String
        switch label {
        case "篩選": identifier = "ledgerFilterButton"
        case "上個月": identifier = "ledgerPreviousMonth"
        case "下個月": identifier = "ledgerNextMonth"
        default: return app.buttons[label].firstMatch
        }
        return app.buttons[identifier].firstMatch
    }

    @discardableResult
    private func tapHeaderButton(_ label: String) -> Bool {
        let button = headerButton(label)
        guard waitHittable(button, timeout: 15) else { return false }
        button.tap(); wait(0.5); return true
    }

    /// 頁首掣 enable 有界等（identifier 版，見 headerButton）。
    @discardableResult
    private func waitHeaderEnabled(_ label: String) -> Bool {
        waitEnabled(headerButton(label), timeout: 15)
    }

    /// 等文字掣出現兼 hittable 先撳（dialog 動畫未完嗰陣
    /// tapText maxSwipes 0 只 scan 一次就判死，GH346 永久
    /// 刪除 dialog 實證）。有界 15 秒逐圈 find，唔碌。
    @discardableResult
    private func waitTapText(_ text: String, containing: Bool = false,
                             bottommost: Bool = false) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        while true {
            if let element = find(text, containing: containing,
                                  bottommost: bottommost) {
                element.tap(); wait(0.5); return true
            }
            guard Date() < deadline else { return false }
            wait(0.4)
        }
    }

    /// 取消 confirmationDialog，驗 marker（確認掣／訊息）
    /// 真係消失。GH354：run354 hierarchy 證實 dialog 喺
    /// 模擬器以 Popover 呈現（{{81,62},{240,137}}），
    /// role .cancel 掣根本唔入 hierarchy——系統用撳
    /// PopoverDismissRegion 代替取消，identifier／label
    /// scan 等極都冇（964／1163 紅，1164 硬撳唔存在嘅
    /// 掣仲即刻停 test）。先撳 dialog 外左邊中段（Popover
    /// 同 compact action sheet 都係取消），marker 未消失
    /// 先 fallback 撳「取消」掣（alert 呈現嗰陣）。最終
    /// 狀態 assert（冇刪到嘢）喺呼叫處照舊驗，強度不減。
    @discardableResult
    private func dismissConfirmationDialog(marker: XCUIElement) -> Bool {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        wait(0.5)
        if waitForDisappearance(marker, timeout: 5) { return true }
        guard waitTapText("取消", bottommost: true) else { return false }
        return waitForDisappearance(marker, timeout: 5)
    }

    /// identifier 掣碌入畫面先撳，兼驗 label 真係預期文字
    /// （identifier 唔可以代替文字 assert，兩樣都要啱）。
    @discardableResult
    private func tapIdentifier(_ identifier: String,
                               labelContains expectedLabel: String) -> Bool {
        let button = app.buttons[identifier].firstMatch
        guard scrollIntoView(button) else { return false }
        let label = (try? button.snapshot())?.label ?? ""
        guard label.contains(expectedLabel) else { return false }
        button.tap(); wait(0.5); return true
    }

    /// 將帳目 List 碌返頂，令待確認區（List 第一個 section）
    /// 入返畫面。GH335：搜尋 assert 碌落去搵茶餐廳之後，清
    /// 搜尋／切月份都唔會重置 List 捲動位置，待確認區喺上面
    /// 離屏、lazy row 未 materialize；舊版 maxSwipes 2 嘅
    /// searchText 先盲碌上（越碌越遠）先碌返落，碌數唔夠
    /// 返唔到頂，確認的士／查看全部／編輯成串搵唔到
    /// （377-390 實證）。待確認位置已知喺頂：只向下碌
    /// （內容向下移返頂），有界 10 下，唔碌上。
    /// GH339：標題喺 window 上半屏但唔 hittable，係俾固定
    /// 頁首遮住，唔係 toast——舊版一律等遮擋消失，等足
    /// 11 圈都唔碌就判死。而家上半屏唔 hittable 照向下碌
    /// 離開頁首；下半屏唔 hittable 先等 toast／動畫消失。
    @discardableResult
    private func scrollLedgerToPending() -> Bool {
        // GH346：用 pendingTransactionsHeader identifier 直接
        // 查標題 frame——舊版 scanText 三種 query 逐圈掃，
        // 設定行同名「待確認交易」嘅 hidden match frame 會
        // 誤導方向，慢機 30 秒死線碌幾下就燒晒（GH346
        // 待確認區碌唔返入畫面）。待確認喺 List 頂：標題
        // 未入安全帶（固定頁首下面、tab bar 上面）就向下
        // 碌返頂，有界 12 下／45 秒；入咗安全帶兼 hittable
        // 先算到，強度不減。
        let header = app.descendants(matching: .any)
            .matching(identifier: "pendingTransactionsHeader").firstMatch
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return false
        }
        let deadline = Date().addingTimeInterval(45)
        for _ in 0...12 {
            if let frame = try? header.snapshot().frame,
               frame.width > 0, frame.height > 0,
               frame.midY >= window.minY + 120,
               frame.midY <= window.maxY - 80,
               waitHittable(header, timeout: 1) {
                return true
            }
            guard Date() < deadline else { return false }
            app.swipeDown(); wait(0.3)
        }
        guard let frame = try? header.snapshot().frame else { return false }
        return frame.midY >= window.minY + 120
            && frame.midY <= window.maxY - 80
            && waitHittable(header, timeout: 2)
    }

    /// 逐筆確認待確認預覽排喺 merchant 前面嘅交易（FIFO），
    /// 直到 merchant 自己嘅確認掣出現先撳佢。requiredBlockers
    /// 係種子待確認，必須真係確認晒先准撳 merchant，唔弱化
    /// 原本逐筆確認的士／網上商店嘅覆蓋。
    /// GH339：舊版寫死次序「先確認的士、再確認網上商店、
    /// 之後 merchant 喺預覽」——種子待確認 GH341 起用相對
    /// 時間（的士 26 小時前／網上商店 2 小時前／快餐店
    /// 1 小時前），merchant 永遠排最後；但定期規則到期
    /// 產生嘅待確認仍可能插隊。次序唔啱嗰陣寫死嘅確認掣根本
    /// 唔喺頭 2 筆預覽，tapText 燒晒碌數之後成串 cascade。
    /// 而家每圈碌返待確認區、撳最頂嗰粒非 merchant 確認掣、
    /// 等粒掣真係消失（撳中 toast 就下一圈重撳，唔當確認咗），
    /// 有界 10 圈；merchant 掣出現而且 blockers 確認晒先撳佢，
    /// 撳完等佢消失先算成功。
    @discardableResult
    private func confirmPendingThroughFIFO(merchant: String,
                                           requiredBlockers: [String]) -> Bool {
        var confirmedBlockers: Set<String> = []
        let confirmPredicate = NSPredicate(format: "label BEGINSWITH %@", "確認 ")
        for _ in 0..<10 {
            guard scrollLedgerToPending() else { return false }
            // GH340：label 用 snapshot() throwing 攞，唔逐粒
            // 直查 .label（snapshot timeout 記錄 failure）。
            let candidates: [(element: XCUIElement, label: String)] =
                hittable(app.buttons.matching(confirmPredicate)).compactMap {
                    guard let label = (try? $0.snapshot())?.label else { return nil }
                    return ($0, label)
                }
            let merchantLabel = "確認 \(merchant)"
            if let merchantButton = candidates.first(where: { $0.label == merchantLabel })?.element,
               requiredBlockers.allSatisfy({ confirmedBlockers.contains($0) }) {
                merchantButton.tap(); wait(0.6)
                if waitForDisappearance(app.buttons[merchantLabel].firstMatch) {
                    return true
                }
                continue // 撳中 toast／動畫：下一圈重撳，唔當成功
            }
            guard let target = candidates.first(where: { $0.label != merchantLabel })
            else { return false }
            let label = target.label
            target.element.tap(); wait(0.6)
            if waitForDisappearance(app.buttons[label].firstMatch) {
                let name = String(label.dropFirst("確認 ".count))
                if requiredBlockers.contains(name) {
                    confirmedBlockers.insert(name)
                }
            }
        }
        return false
    }

    /// GH341：帳目交易行 accessibility combine 之後 label
    /// 係「商戶, 分類・戶口・時間, 金額」，exact 商戶名
    /// staticText 根本唔存在——舊版 assertText/tapText
    /// exact 搵行永遠搵唔到，searchText 盲碌燒晒碌數同
    /// 30 秒死線，編輯／備註／儲存／移返待確認成串
    /// cascade。行有穩定 identifier
    /// （transactionRow-<商戶>），用 identifier 查。
    /// 行日期係今日（新增／分拆／還原都係今日組），
    /// 日子組倒序＋待確認喺頂，行永遠喺列表頭段：
    /// 先向下碌返頂（有界 8 下），再向上碌搵（有界
    /// 8 下），每下都查 hittable，唔盲等死線。
    private func merchantRowQuery(_ merchant: String) -> XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(identifier: "transactionRow-\(merchant)")
    }

    @discardableResult
    private func scrollToMerchantRow(_ merchant: String) -> XCUIElement? {
        let query = merchantRowQuery(merchant)
        guard let window = try? app.windows.firstMatch.snapshot().frame else {
            return hittable(query).first
        }
        var blindDowns = 0
        for _ in 0..<24 { // CI357 慢機加圈，斷言強度不減
            if let row = hittable(query).first { return row }
            // 行已 materialize 就按 frame 位置碌啱方向；
            // 未 materialize（lazy row 離屏）先向下碌返
            // 頂（行喺頭段），碌到頂都冇先向上碌搵。
            let frames = query.allElementsBoundByIndex.compactMap {
                try? $0.snapshot().frame
            }.filter { $0.width > 0 && $0.height > 0 }
            if let frame = frames.min(by: {
                abs($0.midY - window.midY) < abs($1.midY - window.midY)
            }) {
                if frame.midY > window.maxY - 60 {
                    app.swipeUp()
                } else if frame.midY < window.minY + 60 {
                    app.swipeDown()
                } else {
                    // 喺畫面入面但俾頁首／FAB 遮住。
                    dragAwayFromObscuredEdge(frame: frame, window: window)
                }
            } else if blindDowns < 12 {
                app.swipeDown(); blindDowns += 1
            } else {
                app.swipeUp()
            }
            wait(0.3)
        }
        if let row = hittable(query).first { return row }
        // CI357/358：慢機 lazy row 一直唔 materialize，盲碌
        // 24 圈都搵唔到（frame 全空）。用搜尋欄篩商戶名，
        // 行即刻去列表頭段；斷言強度不減（行必須真係存在
        // 同 hittable）。搜尋欄唔存在（唔喺帳目頁）就照舊
        // 回 nil，唔掩蓋真 failure。
        let searchField = app.textFields["搜尋商戶、備註、戶口、分類、標籤、金額"].firstMatch
        guard searchField.waitForExistence(timeout: 3) else { return nil }
        // 已篩緊同一個商戶就唔好重打（value 含商戶名）。
        let current = ((try? searchField.snapshot())?.value as? String) ?? ""
        if !current.contains(merchant) {
            guard typeIntoField("搜尋商戶、備註、戶口、分類、標籤、金額",
                                text: merchant) else { return nil }
            dismissKeyboard()
        }
        for _ in 0..<8 {
            if let row = hittable(query).first { return row }
            app.swipeUp(); wait(0.3)
        }
        return hittable(query).first
    }

    @discardableResult
    private func tapMerchantRow(_ merchant: String) -> Bool {
        guard let row = scrollToMerchantRow(merchant) else { return false }
        row.tap(); wait(0.5); return true
    }

    private func drag(fromX: CGFloat, fromY: CGFloat, toX: CGFloat, toY: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: fromX, dy: fromY))
            .press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: toX, dy: toY)))
    }

    /// 閂 sheet：取消／關閉／完成優先，冇就由頂拖落。
    private func dismissSheet() {
        dismissKeyboard()
        for label in ["取消", "關閉", "完成"] {
            if let button = find(label, containing: false) { button.tap(); wait(0.6); return }
        }
        drag(fromX: 0.5, fromY: 0.12, toX: 0.5, toY: 0.95)
        wait(0.6)
    }

    /// 返上一頁；customHeader 係 AI 及私隱／許願嗰種自訂 header（左上 chevron）。
    private func goBack(customHeader: Bool = false) {
        dismissKeyboard()
        let back = app.navigationBars.buttons.element(boundBy: 0)
        // GH342：snapshot frame＋snapshot polling 等 hittable，
        // 唔直查 exists/isHittable/frame 三張 snapshot。
        if let frame = try? back.snapshot().frame, frame.minX < 90,
           waitHittable(back, timeout: 1) {
            back.tap(); wait(0.6); return
        }
        if customHeader {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.097, dy: 0.11)).tap()
            wait(0.6); return
        }
        drag(fromX: 0.01, fromY: 0.5, toX: 0.65, toY: 0.5)
        wait(0.6)
    }

    /// 碌入畫面、撳、打字、驗 value 真係入咗；入唔到清走重打一次。
    /// GH333：舊版只碌一下（方向仲可能錯）就打字兼唔驗值，欄喺
    /// fold 外／俾鍵盤遮住嗰陣靜靜雞打唔入，之後 assert 先爆。
    @discardableResult
    private func typeIntoField(_ label: String, text: String) -> Bool {
        let field = app.textFields[label].firstMatch
        guard scrollIntoView(field) else { return false }
        for attempt in 0..<2 {
            guard focusField(field) else {
                dismissKeyboard()
                _ = scrollIntoView(field)
                continue
            }
            if attempt > 0 {
                // 清走上次可能入咗嘅半截字，先再打過。
                let existing = snapshotValue(field)
                if !existing.isEmpty, existing != label {
                    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                          count: existing.count + 2))
                    wait(0.2)
                }
            }
            field.typeText(text); wait(0.3)
            if snapshotValue(field).contains(text) { return true }
            dismissKeyboard()
            _ = scrollIntoView(field)
        }
        return snapshotValue(field).contains(text)
    }

    /// TextEditor 版 typeIntoField：碌入畫面、打字、驗 value。
    /// verify 俾子字串用（autocorrect 改咗個別字都唔好假 fail）。
    @discardableResult
    private func typeIntoEditor(_ editor: XCUIElement, text: String,
                                verify: String? = nil) -> Bool {
        let expected = verify ?? text
        guard scrollIntoView(editor) else { return false }
        for attempt in 0..<2 {
            guard focusField(editor) else {
                dismissKeyboard()
                _ = scrollIntoView(editor)
                continue
            }
            if attempt > 0 {
                let existing = snapshotValue(editor)
                if !existing.isEmpty {
                    editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                           count: existing.count + 2))
                    wait(0.2)
                }
            }
            editor.typeText(text); wait(0.3)
            if snapshotValue(editor).contains(expected) { return true }
            dismissKeyboard()
            _ = scrollIntoView(editor)
        }
        return snapshotValue(editor).contains(expected)
    }

    @discardableResult
    private func tapSwitch(_ label: String) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", label)
        guard let toggle = hittable(app.switches.matching(predicate)).first else { return false }
        let before = snapshotValue(toggle)
        toggle.tap(); wait(0.5)
        if snapshotValue(toggle) == before {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            wait(0.5)
        }
        return snapshotValue(toggle) != before
    }

    /// 入設定子頁（containing 搵行）、驗 marker、返出嚟。
    private func settingsRow(_ row: String, marker: String, customHeader: Bool = false,
                             sheet: Bool = false) {
        // 入唔到就即刻停呢行：唔好再驗 marker（又碌 16 下）同 goBack
        // （可能 pop 走設定頁本身，令之後每一行都跟住 fail 燒時間）。
        guard tapText(row, containing: true, maxSwipes: 8) else {
            XCTFail("設定入唔到「\(row)」"); return
        }
        assertText(marker)
        if sheet { dismissSheet() } else { goBack(customHeader: customHeader) }
    }

    // MARK: - 帳目：搜尋／篩選／月份／待確認動作／子分頁

    func testLedgerSearchFilterMonthPendingAndSubTabs() {
        XCTAssertTrue(tapTab(0))

        // 版面基本盤：FAB 同頁首三個 icon 掣要撳得到、唔出畫面邊。
        // GH342：frame 用 snapshot() throwing、hittable 用
        // snapshot polling 等，唔直查 .frame/.isHittable
        // （逐粒掣三張 snapshot，慢機 timeout 記錄 failure）。
        let window = (try? app.windows.firstMatch.snapshot().frame) ?? .zero
        print("Overnight window size: \(window.width)x\(window.height)")
        for label in ["搜尋交易", "見圖入帳", "篩選", "新增交易"] {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 3)
                          && waitHittable(button, timeout: 3), "「\(label)」撳唔到")
            let frame = (try? button.snapshot().frame) ?? .zero
            XCTAssertTrue(window.contains(frame), "「\(label)」超出畫面：\(frame)")
            XCTAssertGreaterThanOrEqual(frame.height, 44, "「\(label)」撳位矮過 44pt")
        }

        // 搜尋：開、打字篩選、清除、取消收埋。
        XCTAssertTrue(tapText("搜尋交易", maxSwipes: 0))
        XCTAssertTrue(typeIntoField("搜尋商戶、備註、戶口、分類、標籤、金額", text: "茶餐廳"))
        dismissKeyboard()
        assertText("茶餐廳", containing: true, maxSwipes: 2)
        XCTAssertTrue(tapText("清除搜尋", maxSwipes: 0), "清除搜尋掣搵唔到")
        XCTAssertTrue(tapText("取消", maxSwipes: 0), "搜尋取消掣搵唔到")
        // GH340：等搜尋欄收起動畫真係完先撳篩選——欄未收晒
        // 嗰陣頁首版面郁緊，篩選 tap 落空／menu 開完即閂，
        // 之後等清除掣等到死線都冇。
        XCTAssertTrue(waitForDisappearance(
            app.textFields["搜尋商戶、備註、戶口、分類、標籤、金額"].firstMatch),
            "取消後搜尋欄冇收起")

        // 篩選 menu：開到、清除篩選收得返。GH335：篩選掣喺
        // 固定頁首，唔使碌（見 tapHeaderButton）。
        // GH353：run353 證實 descendants(any) label snapshot
        // 查 menu 項目永遠 throw（每查 4-6 秒 retry），menu
        // 明明開咗遮住頁首，test 以為冇開、唔閂 menu，月份／
        // 待確認成串 cascade。而家 app 將清除篩選放 menu 頂
        // 兼加 identifier，test 用 identifier button +
        // waitForExistence（predicate 等，唔用 snapshot 查
        // descendants）認 menu 開咗；label 照舊驗文字。
        // 重撳前先驗清除掣存在未，開咗唔再撳篩選閂佢；
        // 真係冇開先重撳一次。有界兩輪，assert 強度不減。
        let clearFilter = app.buttons["ledgerClearFiltersButton"].firstMatch
        var menuOpened = false
        for _ in 0..<2 where !menuOpened {
            if !clearFilter.waitForExistence(timeout: 1) {
                XCTAssertTrue(tapHeaderButton("篩選"), "篩選掣撳唔到")
            }
            guard clearFilter.waitForExistence(timeout: 10) else { continue }
            XCTAssertTrue(((try? clearFilter.snapshot())?.label ?? "")
                .contains("清除篩選"), "清除篩選掣 label 唔啱")
            menuOpened = waitHittable(clearFilter, timeout: 10)
            if !menuOpened {
                // Menu 開咗但清除掣未 hittable（動畫／版面未定）：
                // 碌 menu 本身露出佢，唔碌下面 List、唔再撳篩選。
                let menu = app.menus.firstMatch
                if menu.waitForExistence(timeout: 1) {
                    menu.swipeUp(); wait(0.4)
                } else {
                    drag(fromX: 0.78, fromY: 0.5, toX: 0.78, toY: 0.3)
                    wait(0.4)
                }
                menuOpened = waitHittable(clearFilter, timeout: 10)
            }
        }
        XCTAssertTrue(menuOpened, "篩選 menu 冇開")
        if menuOpened {
            clearFilter.tap(); wait(0.5)
            // 等 menu 真係收晒先撳月份掣，唔好俾收起動畫
            // 食咗下一個 tap。
            XCTAssertTrue(waitForDisappearance(clearFilter),
                          "清除篩選後 menu 冇收起")
        } else if clearFilter.waitForExistence(timeout: 1) {
            // Menu 開咗但清除掣一直唔 hittable：撳 menu 外
            // 左邊閂返（唔撳底，嗰度係 tab bar／FAB，會
            // 切頁／開編輯器 cascade），唔好俾佢遮住月份掣。
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.45)).tap()
            wait(0.5)
            _ = waitForDisappearance(clearFilter)
        }

        // 月份切換：上個月之後下個月掣要 enable 返撳得。
        // GH335：同篩選一樣係固定頁首掣，直接撳唔碌 List；
        // enable 狀態有界等，唔好即刻查判死。
        XCTAssertTrue(tapHeaderButton("上個月"), "上個月掣撳唔到")
        // GH346：identifier 查下個月掣（統計頁同名掣唔好揀錯）。
        XCTAssertTrue(waitHeaderEnabled("下個月"), "去咗上個月之後下個月掣應該撳得")
        XCTAssertTrue(tapHeaderButton("下個月"), "下個月掣撳唔到")

        // 待確認：確認一筆，剩 2 筆「查看全部」唔再寫仲有幾多筆。
        // 種子 3 筆 FIFO 預覽頭 2 筆係的士（26 小時前）同網上商店
        // （2 小時前），快餐店（1 小時前）唔喺預覽，確認掣根本唔存在
        // （GH333 前舊 assert 寫死快餐店，deterministic fail）。
        // GH335：搜尋碌落過去，List 捲動位置唔會自己返頂；
        // 先碌返頂令待確認區入畫面，先撳確認掣（377-390）。
        // GH340：每個待確認動作前都碌返待確認區、撳完等
        // 結果真係發生先下一步。舊版 maxSwipes 2＋固定
        // wait 0.6：確認 tap 俾 toast／動畫食咗都當成功，
        // 之後「查看全部」exact label 對唔上、編輯掣位置
        // 跟住變，成串 cascade 判死喺編輯嗰行。而家確認
        // 掣消失先算確認咗，唔消失就碌返頂重撳一次（有界
        // 兩次，唔弱化：的士必須真係確認到）。
        var taxiConfirmed = false
        for _ in 0..<2 where !taxiConfirmed {
            XCTAssertTrue(scrollLedgerToPending(), "待確認區碌唔返入畫面")
            XCTAssertTrue(tapIdentifier("pendingConfirm-的士", labelContains: "確認 的士"),
                          "待確認確認掣（的士）搵唔到")
            taxiConfirmed = waitForDisappearance(
                app.buttons["確認 的士"].firstMatch)
        }
        XCTAssertTrue(taxiConfirmed, "確認 的士撳完掣冇消失（未確認到）")
        assertText("查看全部", containing: false, maxSwipes: 4)

        // 全部移去垃圾桶：彈確認 dialog，撳取消唔應該郁到啲待確認。
        XCTAssertTrue(scrollLedgerToPending(), "待確認區碌唔返入畫面（垃圾桶前）")
        XCTAssertTrue(tapIdentifier("pendingTrashAllButton", labelContains: "全部移去垃圾桶"))
        // GH346：dialog 動畫有界等標題出現，唔好單次 scan 判死。
        let trashAllMessage = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "全部待確認交易會移去垃圾桶"))
            .firstMatch
        XCTAssertTrue(trashAllMessage.waitForExistence(timeout: 10),
            "全部移去垃圾桶 dialog 冇出現")
        // GH354：Popover 呈現冇取消掣，撳出面取消（見
        // dismissConfirmationDialog），唔再 label scan 等死。
        XCTAssertTrue(dismissConfirmationDialog(marker: trashAllMessage),
                      "全部移去垃圾桶 dialog 取消唔到")
        assertText("查看全部", containing: false, maxSwipes: 4)

        // 待確認鉛筆：開編輯器再取消。編輯器標題用
        // waitForExistence 直接等 sheet 出，唔用 assertText
        // 三種 query scan（慢機每圈幾秒，sheet 動畫未完
        // 就判死）；閂完等標題消失先開查看全部 sheet。
        XCTAssertTrue(scrollLedgerToPending(), "待確認區碌唔返入畫面（編輯前）")
        XCTAssertTrue(tapIdentifier("pendingEdit-網上商店", labelContains: "編輯 網上商店"),
                      "待確認編輯掣搵唔到")
        XCTAssertTrue(app.staticTexts["編輯交易"].firstMatch
                        .waitForExistence(timeout: 5),
                      "待確認編輯器冇出現")
        dismissSheet()
        XCTAssertTrue(waitEditorDismissed("編輯交易"), "待確認編輯器冇收起")

        // 查看全部 sheet：入面編輯掣開到編輯器，閂返 sheet。
        XCTAssertTrue(scrollLedgerToPending(), "待確認區碌唔返入畫面（查看全部前）")
        XCTAssertTrue(tapIdentifier("pendingViewAllButton", labelContains: "查看全部"))
        assertText("呢版只係睇", maxSwipes: 4)
        XCTAssertTrue(tapText("編輯", containing: true, maxSwipes: 4), "待確認 sheet 編輯掣搵唔到")
        XCTAssertTrue(app.staticTexts["編輯交易"].firstMatch
                        .waitForExistence(timeout: 5),
                      "待確認 sheet 編輯器冇出現")
        dismissSheet() // 編輯器取消
        XCTAssertTrue(waitEditorDismissed("編輯交易"), "sheet 編輯器冇收起")
        dismissSheet() // 待確認 sheet 關閉
        XCTAssertTrue(waitForDisappearance(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "呢版只係睇")).firstMatch),
            "待確認 sheet 冇收起")

        // 子分頁：日曆／預算／備註（打字）／返每日。子分頁列喺
        // 頁首，碌過版面之後可能離屏，方向感知碌返去先撳。
        XCTAssertTrue(tapText("日曆", maxSwipes: 4))
        assertText("格仔下面係嗰日支出總額", maxSwipes: 2)
        XCTAssertTrue(tapText("預算", maxSwipes: 4))
        assertText("每日可用金額", maxSwipes: 6)
        XCTAssertTrue(tapText("備註", maxSwipes: 4))
        let noteEditor = app.textViews.firstMatch
        XCTAssertTrue(noteEditor.waitForExistence(timeout: 3), "備註分頁冇 TextEditor")
        XCTAssertTrue(typeIntoEditor(noteEditor, text: "OvernightNote"),
                      "每月備註打唔入字")
        dismissKeyboard()
        XCTAssertTrue(tapText("每日", maxSwipes: 4))
        snap("overnight-01-ledger")
    }

    // MARK: - 帳目 CRUD：新增／編輯／移返待確認／分拆／垃圾桶還原＋永久刪除

    func testLedgerCRUDSplitAndTrashRestore() {
        // GH334：CRUD 全段喺 CI 慢查詢之下 300 秒唔夠（未行到
        // 分拆已經超時），同目錄／設定全行一樣放寬到 480。
        executionTimeAllowance = 480
        XCTAssertTrue(tapTab(0))
        let merchant = "OvernightMerchant"

        // 新增。
        let fab = app.buttons["addTransactionButton"]
        // GH342：snapshot polling 等 FAB hittable，唔直查 .isHittable。
        guard fab.waitForExistence(timeout: 3)
                && waitHittable(fab, timeout: 3) else {
            XCTFail("新增交易 FAB 撳唔到"); return
        }
        fab.tap()
        // 等編輯器真係出咗先打字，唔靠固定 0.6 秒估動畫完。
        XCTAssertTrue(app.staticTexts["新增交易"].firstMatch.waitForExistence(timeout: 5),
                      "新增交易編輯器冇出現")
        // GH339：跟 Form 次序由上而下填（金額喺商戶上面）：
        // 舊版先碌落商戶、收鍵盤、再碌返上金額、再碌落儲存，
        // 來回碌＋focus 三次，慢機每一步都係 cascade 起點。
        // 金額欄 accessibility label 係「金額」（placeholder 先係
        // 0.00）；用 0.00 查欄永遠查唔到、金額入唔到、儲存掣
        // 一直 disable，之後成串 CRUD assert cascade（GH333）。
        // typeIntoField 會驗 value 真係入咗先返 true。
        XCTAssertTrue(typeIntoField("金額", text: "100"), "金額打唔入")
        dismissKeyboard()
        XCTAssertTrue(typeIntoField("說明（商戶）", text: merchant), "商戶打唔入")
        dismissKeyboard()
        let saveButton = app.buttons["儲存"].firstMatch
        XCTAssertTrue(scrollToText("儲存", maxSwipes: 6), "儲存掣搵唔到")
        XCTAssertTrue(waitEnabled(saveButton, timeout: 15), "填齊商戶＋金額後儲存掣應該 enable") // CI359 慢機
        XCTAssertTrue(tapText("儲存", maxSwipes: 2), "儲存掣撳唔到")
        // 等 sheet 收晒（編輯器標題消失＋FAB hittable）先查
        // 列表，唔好喺動畫途中查（GH339，見 waitEditorDismissed）。
        XCTAssertTrue(waitEditorDismissed("新增交易"), "儲存後編輯器冇收起")
        // GH342：舊版 25 圈逐圈直查 fab.isHittable，慢機
        // snapshot timeout 記錄 failure（CRUD 實證）；改
        // snapshot() polling 等 5 秒，assert 強度不變。
        XCTAssertTrue(waitHittable(fab, timeout: 5),
                      "儲存後 FAB 唔 hittable（sheet 未收？）")
        XCTAssertNotNil(scrollToMerchantRow(merchant),
                        "新增後帳目列表搵唔到 \(merchant) 行")

        // 編輯加備註，儲存後重開要見返。
        XCTAssertTrue(tapMerchantRow(merchant), "商戶行撳唔到（編輯）")
        XCTAssertTrue(app.staticTexts["編輯交易"].firstMatch.waitForExistence(timeout: 5),
                      "編輯交易編輯器冇出現")
        XCTAssertTrue(typeIntoField("備註", text: "OvernightNote"), "備註打唔入")
        dismissKeyboard()
        XCTAssertTrue(tapText("儲存", maxSwipes: 6), "編輯儲存掣撳唔到")
        XCTAssertTrue(waitEditorDismissed("編輯交易"), "編輯儲存後編輯器冇收起")
        XCTAssertTrue(tapMerchantRow(merchant), "商戶行撳唔到（重開）")
        XCTAssertTrue(app.staticTexts["編輯交易"].firstMatch.waitForExistence(timeout: 5),
                      "重開編輯器冇出現")
        // Form 欄位離屏嗰陣未必 materialize，先碌到備註欄先驗值。
        let noteField = app.textFields["備註"].firstMatch
        XCTAssertTrue(scrollIntoView(noteField), "重開編輯器搵唔到備註欄")
        let notePredicate = NSPredicate(format: "value CONTAINS %@", "OvernightNote")
        XCTAssertTrue(app.textFields.matching(notePredicate).firstMatch.waitForExistence(timeout: 3),
                      "編輯後備註冇儲存到")

        // 移返待確認，再喺待確認卡確認返。種子已有 3 筆待確認，
        // 預覽只出頭 2 筆（FIFO）；merchant 日期係新增嗰陣、
        // 種子係相對時間，排最後，但定期產生仍可能插隊，
        // 唔寫死次序，逐筆確認排前面嘅
        // 直到 merchant 掣出現（GH339，見 confirmPendingThroughFIFO）。
        // 的士／網上商店必須真係確認晒先准撳 merchant，覆蓋不減。
        XCTAssertTrue(tapText("移返待確認", maxSwipes: 6), "移返待確認掣撳唔到")
        XCTAssertTrue(waitEditorDismissed("編輯交易"), "移返待確認後編輯器冇收起")
        XCTAssertTrue(confirmPendingThroughFIFO(merchant: merchant,
                                                requiredBlockers: ["的士", "網上商店"]),
                      "移返待確認後確認唔到 \(merchant)（FIFO 預覽／種子待確認）")

        // 分拆：加一項變 3 行、刪返一行、餘額填入、確認分拆。
        XCTAssertTrue(tapMerchantRow(merchant), "商戶行撳唔到（分拆前）")
        XCTAssertTrue(app.staticTexts["編輯交易"].firstMatch.waitForExistence(timeout: 5),
                      "分拆前編輯器冇出現")
        XCTAssertTrue(tapText("分拆交易", maxSwipes: 6))
        assertText("確認分拆", maxSwipes: 2)
        XCTAssertTrue(tapText("加一項", containing: true, maxSwipes: 4))
        XCTAssertTrue(scrollToText("刪除呢一項", maxSwipes: 4), "加到 3 行之後應該有刪除呢一項掣")
        XCTAssertTrue(tapText("刪除呢一項", maxSwipes: 0))
        XCTAssertTrue(tapText("餘額填入最後一項", containing: true, maxSwipes: 4))
        XCTAssertTrue(tapText("確認分拆", maxSwipes: 4))
        // 分拆完編輯器一齊閂：等標題消失＋FAB hittable 先查
        // 列表，唔靠固定秒數估動畫完（GH339）。
        XCTAssertTrue(waitEditorDismissed("編輯交易"), "分拆完編輯器冇收起")
        // GH342：snapshot polling 等 FAB，唔直查 .isHittable。
        XCTAssertTrue(waitHittable(fab, timeout: 5), "分拆完冇返到列表")
        // 列表應該有兩筆同名（各 50）。
        // 先碌到同名行 materialize，先數行數（離屏行未必入 hierarchy）。
        XCTAssertNotNil(scrollToMerchantRow(merchant),
                        "分拆後帳目列表搵唔到 \(merchant) 行")
        let splitRows = merchantRowQuery(merchant)
        // CI359：第二行 lazy materialize 慢，有界碌等兩行齊。
        for _ in 0..<6 where splitRows.allElementsBoundByIndex.count < 2 {
            app.swipeUp(); wait(0.4)
        }
        XCTAssertGreaterThanOrEqual(splitRows.allElementsBoundByIndex.count, 2,
                                    "分拆後應該有兩筆 \(merchant)")

        // 左掃刪一筆入垃圾桶。
        let row = scrollToMerchantRow(merchant)
        XCTAssertNotNil(row)
        row?.swipeLeft(); wait(0.6)
        XCTAssertTrue(tapText("Delete", maxSwipes: 0) || tapText("刪除", maxSwipes: 0),
                      "左掃冇出刪除掣")
        wait(0.6)

        // 設定 → 垃圾桶還原。
        XCTAssertTrue(tapTab(4))
        XCTAssertTrue(tapText("垃圾桶", containing: true, maxSwipes: 8))
        assertText(merchant, containing: false, maxSwipes: 2)
        XCTAssertTrue(tapText("還原", maxSwipes: 2), "垃圾桶還原掣搵唔到")
        wait(0.6)
        assertText("垃圾桶係空嘅", maxSwipes: 2)
        goBack()
        XCTAssertTrue(tapTab(0))
        XCTAssertNotNil(scrollToMerchantRow(merchant),
                        "還原後帳目列表搵唔到 \(merchant) 行")

        // 再刪一次，垃圾桶永久刪除：先取消（仲喺度），再確認（冇咗）。
        scrollToMerchantRow(merchant)?.swipeLeft()
        wait(0.6)
        XCTAssertTrue(tapText("Delete", maxSwipes: 0) || tapText("刪除", maxSwipes: 0))
        wait(0.6)
        XCTAssertTrue(tapTab(4))
        XCTAssertTrue(tapText("垃圾桶", containing: true, maxSwipes: 8))
        // GH346：行掣用 identifier（dialog 確認掣同名）。
        // GH353：confirmationDialog 標題唔暴露做 staticText
        // （run353 兩次等「永久刪除呢筆」標題都等唔到，但
        // 確認掣 identifier 撳到、真係刪到），唔再靠標題判
        // dialog 開咗未；確認掣 identifier hittable＋label
        // 先算 dialog 真係出咗。GH354：run354 hierarchy
        // 證實 Popover 呈現冇取消掣（identifier 等極都
        // 冇，1163 紅、1164 硬撳即停 test），取消改撳
        // dialog 外面（見 dismissConfirmationDialog）。
        // 第一次 tap 可能俾入垃圾桶導航動畫食咗，dialog
        // 5 秒唔出就有界重撳一次；最終狀態 assert（取消
        // 後仲喺度／確認後冇咗）不變。
        let confirmDelete = app.buttons["trashPermanentDeleteConfirmButton"].firstMatch
        func openTrashDeleteDialog() -> Bool {
            for _ in 0..<2 {
                guard tapIdentifier("trashPermanentDeleteButton",
                                    labelContains: "永久刪除") else { return false }
                if waitHittable(confirmDelete, timeout: 5) {
                    return ((try? confirmDelete.snapshot())?.label ?? "")
                        .contains("永久刪除")
                }
            }
            return false
        }
        XCTAssertTrue(openTrashDeleteDialog(), "永久刪除 dialog 冇出現")
        XCTAssertTrue(dismissConfirmationDialog(marker: confirmDelete),
                      "取消後永久刪除 dialog 冇收起")
        assertText(merchant, containing: false, maxSwipes: 2)
        XCTAssertTrue(openTrashDeleteDialog(), "永久刪除 dialog 第二次冇出現")
        confirmDelete.tap(); wait(0.6)
        XCTAssertTrue(waitForDisappearance(
            app.staticTexts[merchant].firstMatch),
            "永久刪除後垃圾桶仲有 \(merchant)")
        assertText("垃圾桶係空嘅", maxSwipes: 2)
        snap("overnight-02-trash-empty")
    }

    // MARK: - 統計掃動／方向／趨勢窗口 + AI 分組 chips／ask bar

    func testStatsSwipeAndAIChips() {
        // GH354：run354 呢個 test 321 秒先行完（snap 已出，
        // 只係超 300 秒 allowance 俾 XCTest 判死），同
        // accounts／settings／CRUD 一樣放寬到 480，仍然有界。
        executionTimeAllowance = 480
        XCTAssertTrue(tapTab(1))
        // 方向切換（最頂嗰排）。
        XCTAssertTrue(tapText("收入", maxSwipes: 0))
        // 分類卡喺趨勢／儲蓄卡下面，2 下碌唔到（run331）；碌到之後
        // 要碌返頂，先撳得返方向切換同期間掣。
        assertText("收入分類", maxSwipes: 6)
        for _ in 0..<6 { app.swipeDown(); wait(0.2) }
        XCTAssertTrue(tapText("轉帳", maxSwipes: 2))
        assertText("轉帳", maxSwipes: 0)
        XCTAssertTrue(tapText("支出", maxSwipes: 0))
        // 期間箭嘴＋粒度。
        XCTAssertTrue(tapText("上一期", maxSwipes: 0))
        XCTAssertTrue(tapText("下一期", maxSwipes: 0))
        XCTAssertTrue(tapText("日", maxSwipes: 0))
        XCTAssertTrue(tapText("周", maxSwipes: 0))
        XCTAssertTrue(tapText("月", maxSwipes: 0))
        // 圖表左右掃換期（唔 crash、頁面仲喺度）。
        drag(fromX: 0.25, fromY: 0.5, toX: 0.78, toY: 0.5); wait(0.6)
        drag(fromX: 0.78, fromY: 0.5, toX: 0.25, toY: 0.5); wait(0.6)
        // 趨勢卡：週粒度＋窗口前後。
        XCTAssertTrue(scrollToText("支出趨勢", maxSwipes: 8))
        app.swipeUp(); wait(0.4)
        XCTAssertTrue(tapText("週", maxSwipes: 2), "趨勢週粒度掣搵唔到")
        XCTAssertTrue(tapText("上一個窗口", maxSwipes: 2))
        assertText("之前 1 個窗口", maxSwipes: 0)
        XCTAssertTrue(tapText("下一個窗口", maxSwipes: 0))
        assertText("最近", maxSwipes: 0)
        // 商戶排行榜詳情 sheet。
        if scrollToText("商戶排行榜", maxSwipes: 8) {
            app.swipeUp(); wait(0.4)
            if tapText("第 1 名", containing: true, maxSwipes: 2) {
                wait(0.6)
                dismissSheet()
            }
        }

        // AI：月份、分析／查數 chips、ask bar 本機答。
        XCTAssertTrue(tapTab(2))
        XCTAssertTrue(tapText("上個月", maxSwipes: 2))
        XCTAssertTrue(tapText("下個月", maxSwipes: 0))
        XCTAssertTrue(scrollToText("分析", containing: false, maxSwipes: 6))
        XCTAssertTrue(tapText("分析", maxSwipes: 0))
        XCTAssertTrue(tapText("邊度使最多？", maxSwipes: 2), "AI 分析 chip 搵唔到")
        wait(0.6)
        let questionBubbles = app.staticTexts
            .matching(NSPredicate(format: "label == %@", "邊度使最多？"))
        XCTAssertGreaterThanOrEqual(questionBubbles.count, 1, "撳 chip 後對話串冇出現問題")
        XCTAssertTrue(scrollToText("查數", containing: false, maxSwipes: 6))
        XCTAssertTrue(tapText("查數", maxSwipes: 0))
        XCTAssertTrue(tapText("淨資產幾多？", maxSwipes: 2), "AI 查數 chip 搵唔到")
        wait(0.6)
        XCTAssertTrue(typeIntoField("問問 Meowneys AI…", text: "今個月使咗幾多？"))
        XCTAssertTrue(tapText("傳送問題", maxSwipes: 0), "AI 傳送掣搵唔到")
        wait(0.8)
        dismissKeyboard()
        assertText("今個月使咗幾多？", containing: false, maxSwipes: 4)

        // 未解鎖 badge 入 AI 及私隱，自動分類 toggle 開關再還原。
        for _ in 0..<4 { app.swipeDown() }
        wait(0.4)
        if tapText("未解鎖 Gemini", containing: true, maxSwipes: 2) {
            assertText("AI 自動商家分類", maxSwipes: 4)
            XCTAssertTrue(tapSwitch("AI 自動商家分類"), "AI 自動分類 toggle 撳唔郁")
            XCTAssertTrue(tapSwitch("AI 自動商家分類"), "AI 自動分類 toggle 還原唔到")
            goBack(customHeader: true)
        }
        snap("overnight-03-ai")
    }

    // MARK: - 戶口新增／詳情／期初結餘 + 訂閱雷達／目錄

    func testAccountsAndSubscriptionCatalog() {
        // GH334：戶口＋訂閱目錄成段喺 CI 慢查詢之下 300 秒唔夠
        // （目錄展開後 hierarchy 大、每次查詢幾秒），同設定全行
        // 一樣放寬到 480，仍然有界。
        executionTimeAllowance = 480
        XCTAssertTrue(tapTab(3))
        assertText("總資產淨值", maxSwipes: 0)
        // 戶口詳情 sheet（銀行）。
        XCTAssertTrue(tapText("銀行", maxSwipes: 4))
        assertText("儲存期初結餘", maxSwipes: 2)
        dismissSheet()
        // 期初結餘一次過儲存（同值儲存，順便閂 sheet）。
        XCTAssertTrue(tapText("期初結餘", containing: true, maxSwipes: 6))
        XCTAssertTrue(tapText("一次過儲存", maxSwipes: 6), "期初結餘儲存掣搵唔到")
        wait(0.6)
        // 新增戶口。
        XCTAssertTrue(tapText("新增戶口", containing: true, maxSwipes: 6))
        XCTAssertTrue(typeIntoField("戶口名稱，例如 渣打銀行", text: "OvernightAccount"))
        dismissKeyboard()
        XCTAssertTrue(tapText("新增", maxSwipes: 2))
        wait(0.6)
        assertText("OvernightAccount", containing: false, maxSwipes: 6)

        // 訂閱分頁：雷達忽略、我的訂閱編輯、目錄分類＋搜尋＋計劃。
        XCTAssertTrue(tapTab(0))
        XCTAssertTrue(tapText("訂閱", maxSwipes: 0))
        assertText("訂閱每月共", maxSwipes: 2)
        if tapText("忽略", maxSwipes: 4) {
            wait(0.6) // 忽略一個雷達候選，頁面唔應該 crash
            assertText("訂閱每月共", maxSwipes: 4)
        }
        // 我的訂閱規則行（Netflix）入編輯器取消。
        if tapText("Netflix", containing: true, maxSwipes: 6) {
            assertText("編輯訂閱", maxSwipes: 0)
            dismissSheet()
        }
        // 目錄：展開、音樂分類、搜尋無結果、搜尋 Spotify、撳計劃入編輯器。
        XCTAssertTrue(tapText("香港常用訂閱目錄", containing: true, maxSwipes: 8),
                      "訂閱目錄入口搵唔到")
        let catalogField = app.textFields["搜尋服務…"].firstMatch
        // GH334：舊版盲碌上 8 下等搜尋欄 hittable，目錄展開後
        // 每次查詢幾秒、碌到欄離屏都唔知；改方向感知碌到
        // 真係 hittable（GH339 scrollIntoView）。
        XCTAssertTrue(scrollIntoView(catalogField), "目錄搜尋欄搵唔到")
        // GH353：chip label 同目錄卡分類文字同名，靠 label
        // firstMatch 撳／等 isSelected 喺慢機 3 秒一圈 snapshot
        // 都未查完就超時（run353 1312）。identifier 鎖定 chip
        // 本身（label 照舊驗文字），tap 俾碌動慣性食咗就
        // 有界重撳；驗 chip 真係揀中（selected trait），唔好
        // 撳失咗都靠「全部」入面嘅 Spotify 扮過到篩選。
        let musicChip = app.buttons["catalogCategoryChip-音樂"].firstMatch
        XCTAssertTrue(scrollIntoView(musicChip), "目錄音樂分類 chip 搵唔到")
        XCTAssertTrue(((try? musicChip.snapshot())?.label ?? "")
            .contains("音樂"), "目錄音樂分類 chip label 唔啱")
        var musicIsSelected = false
        for _ in 0..<2 where !musicIsSelected {
            musicChip.tap(); wait(0.5)
            let musicSelected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isSelected == true"), object: musicChip)
            musicIsSelected = XCTWaiter().wait(
                for: [musicSelected], timeout: 10) == .completed
        }
        XCTAssertTrue(musicIsSelected, "目錄音樂分類 chip 冇揀中")
        assertText("Spotify", maxSwipes: 6)
        // 上面 assert 可能將頁碌到搜尋欄離屏／入固定頁首下面；
        // 打字前將搜尋欄碌返到真係 hittable。GH335：搜尋欄喺
        // 上面，towardTop 向下碌搵返，唔好 frame 攞唔到就
        // swipeUp 越碌越遠。
        // GH339：唔再用 reposition loop 將欄推到上 40%——
        // 固定頁首＋子分頁＋摘要已佔頂約 260pt（細屏約四成），
        // 一下 swipeUp 就將欄推入頁首下面，之後 scrollIntoView
        // 等死、打字／空狀態／清除成串 cascade（824-839）。
        // 欄 hittable 就直接打字；空狀態喺欄下面，收鍵盤後
        // scrollToText 方向感知碌到佢，唔使欄企喺上半屏。
        XCTAssertTrue(scrollIntoView(catalogField, towardTop: true),
                      "目錄搜尋欄碌唔返入畫面")
        XCTAssertTrue(typeIntoField("搜尋服務…", text: "zzzznope"),
                      "目錄搜尋欄打唔入字")
        dismissKeyboard()
        // 空狀態文字喺 fold 外未 materialize 嗰陣 waitForExistence
        // 等唔到，直接方向感知搜尋碌到佢（GH334）。
        XCTAssertTrue(scrollToText("搵唔到，試吓其他關鍵字", containing: true, maxSwipes: 6),
                      "目錄搜尋無結果空狀態冇出現")
        // 清走搜尋字再打 Spotify：用欄邊清除掣（deterministic），
        // 唔靠長按全選 menu 彈唔彈；清完驗 value 真係空咗，
        // 打完驗 value（typeIntoField 入面驗）。
        XCTAssertTrue(scrollIntoView(catalogField, towardTop: true),
                      "清搜尋前搜尋欄碌唔返入畫面")
        XCTAssertTrue(tapText("清除搜尋", maxSwipes: 2), "目錄清除搜尋掣搵唔到")
        let clearedValue = (catalogField.value as? String) ?? ""
        XCTAssertFalse(clearedValue.contains("zzzznope"),
                       "清除搜尋後欄入面仲有舊字：\(clearedValue)")
        XCTAssertTrue(typeIntoField("搜尋服務…", text: "Spotify"),
                      "目錄搜尋欄打唔入 Spotify")
        dismissKeyboard()
        assertText("Spotify Premium", maxSwipes: 4)
        XCTAssertTrue(tapText("／月", containing: true, maxSwipes: 4), "目錄計劃行搵唔到")
        assertText("訂閱", maxSwipes: 0)
        dismissSheet()
        snap("overnight-04-subscriptions")
    }

    // MARK: - 設定全部行 + 功能中心全部行 + 匯出

    func testSettingsAllRowsAndFeatureCentre() {
        executionTimeAllowance = 480 // 18 行設定 + 16 行功能中心，正常都耐
        XCTAssertTrue(tapTab(4))
        settingsRow("一鍵設定自動記帳捷徑", marker: "一鍵設定自動記帳", sheet: true)
        settingsRow("捷徑設定核對", marker: "自動檢查")
        settingsRow("見圖入帳", marker: "揀相片")
        settingsRow("信用卡還款提醒", marker: "信用卡還款提醒設定") // 結構標記，唔靠逾期種子/日期
        settingsRow("付款擷取", marker: "擷取時通知")
        settingsRow("待確認交易", marker: "呢版只係睇")
        // GH346：「新增自訂分類」喺長 List 底（16 內置＋4 自訂
        // 之後），三種 query scan＋盲碌喺慢機 30 秒死線內
        // 到唔到底。identifier 直接查 frame 方向碌入畫面，
        // 兼驗 label 文字，強度不減。
        XCTAssertTrue(tapText("分類", containing: true, maxSwipes: 8),
                      "設定入唔到「分類」")
        // CI355：先驗真係入咗分類頁（內置分類 section
        // 標記），慢機 tap 落空／入錯頁嗰陣即刻知，唔好
        // 盲碌 45 秒先判死；碌數加到 20 俾長 List 到底，
        // 斷言強度不減（label 照驗）。
        assertText("內置分類", containing: true, maxSwipes: 2)
        let addCategory = app.buttons["addCustomCategoryButton"].firstMatch
        XCTAssertTrue(scrollIntoView(addCategory, maxSwipes: 20),
                      "搵唔到文字「新增自訂分類」")
        XCTAssertTrue(((try? addCategory.snapshot())?.label ?? "")
            .contains("新增自訂分類"), "新增自訂分類掣 label 唔啱")
        goBack()
        settingsRow("標籤", marker: "標籤喺編輯交易")
        // 設定「定期交易」入嘅係 FeatureViews 定期頁（「規則」+
        // 「新增規則」inline form），唔係 LedgerSubviews 嗰版
        // 「定期交易規則」section（run331 hierarchy 實測）。
        settingsRow("定期交易", marker: "新增規則")
        settingsRow("戶口分組", marker: "總資產淨值", sheet: true)
        settingsRow("貨幣", marker: "顯示貨幣")
        settingsRow("一般", marker: "語言")
        // 功能開關：日曆 toggle 關再開返（還原，唔影響其他 test）。
        XCTAssertTrue(tapText("功能開關", containing: true, maxSwipes: 8))
        assertText("關閉後只會隱藏入口", maxSwipes: 2)
        XCTAssertTrue(scrollToText("日曆", maxSwipes: 6))
        XCTAssertTrue(tapSwitch("日曆"), "功能開關日曆 toggle 撳唔郁")
        XCTAssertTrue(tapSwitch("日曆"), "功能開關日曆 toggle 還原唔到")
        goBack()
        settingsRow("預算提示", marker: "預算 / 異常提醒")
        settingsRow("AI 及私隱", marker: "Gemini 功能", customHeader: true)
        settingsRow("備份與還原", marker: "產生備份檔")
        settingsRow("從其他 App 匯入", marker: "揀 CSV / PDF 月結單")
        settingsRow("垃圾桶", marker: "清空垃圾桶")

        // 匯出：預覽 disclosure＋匯出 CSV 產生分享掣（唔撳分享，唔開 share sheet）。
        XCTAssertTrue(tapText("匯出預覽", containing: true, maxSwipes: 8))
        assertText("預覽：共", maxSwipes: 2)
        if tapText("匯出 CSV", containing: true, maxSwipes: 4) {
            assertText("分享 CSV", maxSwipes: 2)
        }

        // 功能中心全部行逐個入、驗標題、返出嚟。
        XCTAssertTrue(tapText("功能中心", containing: true, maxSwipes: 8), "功能中心入口搵唔到")
        assertText("自動確認規則", maxSwipes: 2)
        let featureRows: [(row: String, marker: String)] = [
            ("自動確認規則", "自動確認規則"),
            ("分類學習紀錄", "分類學習"),
            ("訂閱 / 定期自動產生", "定期自動產生"),
            ("預算 / 異常提醒", "預算 / 異常提醒"),
            ("收據影相 OCR 入帳", "收據 OCR"),
            ("語音入帳", "語音入帳"),
            ("匯入月結單 CSV / PDF", "揀 CSV / PDF 月結單"),
            ("信用卡還款 / 回贈", "信用卡還款 / 回贈"),
            ("AA 分帳", "AA 分帳"),
            ("現金流預測", "現金流預測"),
            ("儲蓄目標", "儲蓄目標"),
            ("多貨幣換算", "顯示貨幣"),
            ("備份 / 還原 / 共享帳本", "產生備份檔"),
            ("多帳本", "目前帳本"),
            ("自訂分類", "自訂分類"),
            ("Face ID 鎖", "Face ID 鎖"),
        ]
        for item in featureRows {
            guard tapText(item.row, containing: true, maxSwipes: 8) else {
                XCTFail("功能中心入唔到「\(item.row)」"); continue
            }
            assertText(item.marker, maxSwipes: 4)
            goBack()
        }
        goBack() // 功能中心返設定
        snap("overnight-05-settings")
    }

    // MARK: - 捷徑核對動作 + 見圖入帳（貼上文字解析入待確認）

    func testShortcutChecklistAndImageCaptureEntry() {
        XCTAssertTrue(tapTab(4))
        XCTAssertTrue(tapText("捷徑設定核對", containing: true, maxSwipes: 8))
        assertText("自動檢查", maxSwipes: 0)
        // 手動勾選撳兩下還原。
        XCTAssertTrue(tapText("已安裝自動記帳捷徑", containing: true, maxSwipes: 6))
        XCTAssertTrue(tapText("已安裝自動記帳捷徑", containing: true, maxSwipes: 2))
        // HK$1 測試交易：加入再刪除。
        XCTAssertTrue(tapText("加入 HK$1 測試交易", containing: true, maxSwipes: 8),
                      "測試交易掣搵唔到")
        wait(0.6)
        XCTAssertTrue(scrollToText("刪除測試交易", containing: true, maxSwipes: 4), "加入測試交易後冇刪除掣")
        // 成功 toast 顯示 2.5 秒，可能遮住刪除掣；有界等佢消失
        // （掣變返 hittable）先撳，唔好硬撳 toast 位置。
        let deleteTestButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "刪除測試交易")).firstMatch
        // GH354：exists／isHittable 直查慢機 snapshot timeout
        // 記錄 failure，改 snapshot() throwing 版 waitHittable。
        XCTAssertTrue(waitHittable(deleteTestButton, timeout: 5),
                      "刪除測試交易掣俾 toast 遮住／唔 hittable")
        XCTAssertTrue(tapText("刪除測試交易", containing: true, maxSwipes: 0))
        wait(0.6)
        // 教學展開。
        XCTAssertTrue(tapText("設定教學步驟", containing: true, maxSwipes: 8))
        assertText("開「捷徑」app", maxSwipes: 4)
        goBack()

        // 帳目頁相機入口入見圖入帳（sheet）。
        XCTAssertTrue(tapTab(0))
        XCTAssertTrue(tapText("見圖入帳", maxSwipes: 0), "帳目頁見圖入帳入口搵唔到")
        assertText("揀相片", maxSwipes: 2)
        assertText("Gemini 未解鎖", maxSwipes: 4)
        // 貼上文字本機解析做草稿，再入待確認。貼上欄喺相片＋
        // 未解鎖 section 下面，舊版只碌一下就硬撳硬打，欄未入
        // 畫面嗰陣字打唔入、解析掣 disable 撳落冇反應，之後
        // 解析完成／入帳／查看全部成串 missing（GH333 605-613）。
        let pasteEditor = app.textViews["貼上銀行訊息文字"].firstMatch
        XCTAssertTrue(pasteEditor.waitForExistence(timeout: 5), "貼上文字欄搵唔到")
        XCTAssertTrue(typeIntoEditor(pasteEditor, text: "PayMe 付款 HKD 66.00 快餐店", verify: "HKD 66.00"),
                      "貼上文字打唔入欄")
        dismissKeyboard()
        let parseButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "本機解析做草稿")).firstMatch
        XCTAssertTrue(scrollToText("本機解析做草稿", containing: true, maxSwipes: 6),
                      "本機解析掣搵唔到")
        XCTAssertTrue(waitEnabled(parseButton), "填咗貼上文字後本機解析掣應該 enable")
        // GH334：解析掣中心俾鍵盤遮住嗰陣 isHittable 都係 true，
        // tap 撳中鍵盤、解析冇發生（hierarchy 冇草稿 section）。
        // 而家 hittable() 已排除鍵盤下面嘅元素、app 亦補返鍵盤
        // 「完成」toolbar；保險再加一次有界重撳：解析完成訊息喺
        // Form 最底未 materialize，waitForExistence 等唔到，要用
        // 方向感知搜尋碌到佢出現先算數，碌唔到就碌返去解析掣重撳
        // （重複解析只係覆寫草稿，唔會入多筆）。
        var parsed = false
        for _ in 0..<2 where !parsed {
            dismissKeyboard()
            XCTAssertTrue(tapText("本機解析做草稿", containing: true, maxSwipes: 4),
                          "本機解析掣撳唔到")
            parsed = scrollToText("解析完成", containing: true, maxSwipes: 6)
        }
        XCTAssertTrue(parsed, "解析完成訊息冇出現")
        let savePendingButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "入帳（待確認）")).firstMatch
        XCTAssertTrue(scrollToText("入帳（待確認）", containing: true, maxSwipes: 6),
                      "入帳（待確認）掣搵唔到")
        XCTAssertTrue(waitEnabled(savePendingButton), "草稿金額有效，入帳掣應該 enable")
        XCTAssertTrue(tapText("入帳（待確認）", containing: true, maxSwipes: 0),
                      "入帳（待確認）掣撳唔到")
        // 入帳成功狀態訊息先證明真入咗隊列，之後先閂 sheet。
        // 訊息喺 Form 最底未 materialize 嗰陣 waitForExistence
        // 等唔到，直接用方向感知搜尋碌到佢（GH334）。
        XCTAssertTrue(scrollToText("已入待確認隊列", containing: true, maxSwipes: 6),
                      "入帳後冇「已入待確認隊列」狀態")
        // sheet 冇關閉掣：由頂拖落閂，有界重試到貼上欄消失為止，
        // 唔好拖一次唔成仲喺 sheet 入面查待確認區。
        dismissKeyboard()
        // 碌返 Form 頂先拖，唔係拖曳俾 Form 捲動食咗唔閂 sheet。
        for _ in 0..<3 { app.swipeDown(); wait(0.3) }
        var dismissAttempts = 0
        while dismissAttempts < 4,
              !waitForDisappearance(pasteEditor, timeout: 1) {
            drag(fromX: 0.5, fromY: 0.1, toX: 0.5, toY: 0.95)
            wait(0.7)
            dismissAttempts += 1
        }
        XCTAssertTrue(waitForDisappearance(pasteEditor, timeout: 3),
                      "見圖入帳 sheet 拖唔閂")
        // 種子 3 筆＋啱啱入 1 筆（測試交易已刪）= 4 筆待確認，
        // 預覽 2 筆，掣寫「仲有 2 筆，查看全部」；舊版 exact 查
        // 「查看全部」deterministic 唔 match。
        assertText("待確認交易", maxSwipes: 4)
        assertText("仲有 2 筆，查看全部", containing: false, maxSwipes: 4)
        snap("overnight-06-image-capture")
    }

    // MARK: - 許願排序／分類／讚好／表格 + 重置雙重確認 gating（唔真清空）

    /// 任何一個未讚好嘅讚好掣（label 前綴），唔綁種子精確讚數。
    private func unlikedWishButton() -> XCUIElement? {
        let predicate = NSPredicate(format: "label BEGINSWITH %@", "讚好，現有")
        return hittable(app.buttons.matching(predicate)).first
    }

    private func wishLikeCount(_ label: String) -> Int? {
        Int(label.filter(\.isNumber))
    }

    func testWishlistAndResetGating() {
        XCTAssertTrue(tapTab(4))
        let entry = app.buttons["wishlistEntry"].firstMatch
        for _ in 0..<8 where !waitHittable(entry, timeout: 1) { app.swipeUp(); wait(0.3) }
        if waitHittable(entry, timeout: 2) {
            entry.tap(); wait(0.6)
            assertText("大家想要咩？", maxSwipes: 0)
            // 排序／分類切換：只驗仲有許願卡（有讚好掣），唔綁種子標題
            // 同精確讚數——示範資料一改，舊 assert 就假 fail。
            XCTAssertTrue(tapText("最新", maxSwipes: 0))
            XCTAssertTrue(scrollToText("讚好，現有", containing: true, maxSwipes: 2)
                          || scrollToText("已讚好", containing: true, maxSwipes: 0),
                          "最新排序後冇許願卡")
            XCTAssertTrue(tapText("熱門", maxSwipes: 2))
            XCTAssertTrue(tapText("報 bug", maxSwipes: 0))
            XCTAssertTrue(scrollToText("讚好，現有", containing: true, maxSwipes: 2)
                          || scrollToText("已讚好", containing: true, maxSwipes: 0),
                          "報 bug 篩選後冇許願卡")
            XCTAssertTrue(tapText("全部", maxSwipes: 2))
            // 讚好：撳第一個未讚好嘅，讚數應該 +1（由 label 讀數，唔寫死）。
            if scrollToText("讚好，現有", containing: true, maxSwipes: 2),
               let like = unlikedWishButton(), let before = wishLikeCount(like.label) {
                like.tap(); wait(0.6)
                assertText("已讚好，\(before + 1) 個讚", containing: false, maxSwipes: 0)
            } else {
                XCTFail("許願讚好掣搵唔到")
            }
            // 詳情＋開發者回覆係種子內容：見到先驗，唔見唔假 fail 成個 test。
            if tapText("希望加雙貓育成小屋", maxSwipes: 2) {
                assertText("開發者回覆", maxSwipes: 4)
                goBack(customHeader: true)
            } else {
                print("Overnight wishlist: seed wish detail not found, skipped")
            }
            // 提許願表格：填齊 submit 先 enable，取消唔提交。
            let add = app.buttons["wishlistAdd"].firstMatch
            if add.waitForExistence(timeout: 3), waitHittable(add, timeout: 2) {
                add.tap(); wait(0.6)
                let submit = app.buttons["wishlistSubmit"].firstMatch
                if submit.waitForExistence(timeout: 3) {
                    XCTAssertFalse(snapshotIsEnabled(submit), "未填表格 submit 應該 disable")
                    XCTAssertTrue(typeIntoField("例如：貓奴阿May", text: "OvernightCat"))
                    dismissKeyboard()
                    XCTAssertTrue(typeIntoField("一句講晒你想要咩", text: "Overnight wish title"))
                    dismissKeyboard()
                    let bodyEditor = app.textViews.firstMatch
                    XCTAssertTrue(bodyEditor.waitForExistence(timeout: 3), "許願詳細欄搵唔到")
                    XCTAssertTrue(typeIntoEditor(bodyEditor, text: "Overnight wish body"),
                                  "許願詳細打唔入欄")
                    dismissKeyboard()
                    XCTAssertTrue(waitEnabled(submit), "填齊表格 submit 應該 enable")
                } else {
                    XCTFail("許願 submit 掣搵唔到")
                }
                dismissSheet() // 取消
            } else {
                XCTFail("提許願掣搵唔到")
            }
            goBack(customHeader: true) // 許願列表返設定
        } else {
            // 入口唔見只 fail 許願半段，唔好 tap 空元素再 cascade 去重置半段。
            XCTFail("許願入口搵唔到")
        }

        // 重置 gating：未勾備份＋未打 RESET 之前掣 disable，齊晒先 enable；唔撳落去。
        // GH354：同 English reset 一樣，.exists／.isHittable／
        // .isEnabled／.value 直查慢機 snapshot timeout 記錄
        // failure；一律 snapshot() throwing helper（見
        // snapshotIsEnabled／waitHittable），assert 強度不變。
        let resetEntry = app.buttons["resetDataEntry"].firstMatch
        for _ in 0..<8 where !waitHittable(resetEntry, timeout: 1) {
            app.swipeUp(); wait(0.3)
        }
        if !waitHittable(resetEntry, timeout: 1) {
            for _ in 0..<8 where !waitHittable(resetEntry, timeout: 1) {
                app.swipeDown(); wait(0.3)
            }
        }
        guard waitHittable(resetEntry, timeout: 2) else {
            XCTFail("重置入口搵唔到"); return
        }
        resetEntry.tap(); wait(0.6)
        assertText("建議先備份", maxSwipes: 0)
        let resetButton = app.buttons["resetAllDataButton"].firstMatch
        XCTAssertTrue(scrollToText("重置並清空全部資料", maxSwipes: 6))
        XCTAssertTrue((try? resetButton.snapshot()) != nil, "重置掣搵唔到")
        XCTAssertFalse(snapshotIsEnabled(resetButton), "未確認之前重置掣應該 disable")
        let ack = app.switches["resetBackupAcknowledgement"].firstMatch
        guard scrollIntoView(ack) else { XCTFail("備份確認 toggle 搵唔到"); return }
        for _ in 0..<2 where snapshotValue(ack) != "1" {
            ack.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            wait(0.5)
        }
        XCTAssertEqual(snapshotValue(ack), "1", "備份確認 toggle 撳唔開")
        XCTAssertFalse(snapshotIsEnabled(resetButton), "只勾備份未打 RESET 重置掣應該仲 disable")
        let field = app.textFields["resetConfirmationField"].firstMatch
        guard scrollIntoView(field) else {
            XCTFail("RESET 輸入欄搵唔到"); return
        }
        field.tap(); wait(0.3)
        field.typeText("RESET")
        dismissKeyboard()
        XCTAssertTrue(waitEnabled(resetButton), "勾備份＋打 RESET 後重置掣應該 enable")
        goBack() // 唔真清空種子資料
        snap("overnight-07-reset-gating")
    }
}
