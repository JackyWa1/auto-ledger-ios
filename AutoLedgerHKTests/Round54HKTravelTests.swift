import XCTest
@testable import AutoLedgerHK

/// Round54：香港日常旅行深挖（唔重複 Round16
/// 外幣／雙金額／兌換／預授權嗰套：旅行旅遊旅
/// 費泛稱、機票航班航空公司高鐵船票機場接送租
/// 車、酒店民宿住宿訂房同訂房平台、旅行團自由
/// 行機加酒、旅行社導遊領隊、景點門票郵輪、機
/// 票酒店旅行團退款、旅遊出差津貼導遊收入）。
/// 分類按性質分，唔開新分類——機票航班交通、酒
/// 店旅行團景點娛樂、旅行社酒店租金人工企業出
/// 差雜費、津貼導遊收入薪金、退款跟返性質；旅
/// 遊保險家居、簽證護照雜費、外傭機票家居、學
/// 校旅行教育、蜜月旅行社交、寵物酒店雜費、酒
/// 店自助餐餐飲、漫遊費家居、惠康崇光裸名照舊
/// 跟商戶。以前旅行開支／酒店費／Trip.com／
/// Agoda／Airbnb／郵輪／旅行社全 repo 零命
/// 中（裸機票酒店費未知商戶＋其他＋轉賬待確
/// 認、東京酒店分類其他）、機票轉賬成功變自己
/// 戶口轉賬、旅行預算免費旅行未付款提早入帳雙
/// 重計算、旅行機票酒店問法 LocalAI 認唔到主
/// 題。
final class Round54HKTravelTests: XCTestCase {

    private var savedCustomCategories: [CustomCategory] = []
    private var savedDisplayCurrency: String?

    override func setUp() {
        super.setUp()
        savedCustomCategories = FeatureStore.customCategories
        FeatureStore.customCategories = []
        savedDisplayCurrency = UserDefaults.standard.string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        FeatureStore.customCategories = savedCustomCategories
        if let savedDisplayCurrency {
            UserDefaults.standard.set(savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func assertCategories(
        _ cases: [(String, ExpenseCategory)],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant, file: file, line: line)
        }
    }

    // MARK: - 旅行開支按性質分、營運出差雜費、津貼薪金

    func testTravelCategoriesByNature() {
        assertCategories([
            // 機票／航班／航空公司：交通。
            ("機票費", .transport),
            ("機票", .transport),
            ("來回機票", .transport),
            ("單程機票", .transport),
            ("航班費", .transport),
            ("機場稅", .transport),
            ("燃油附加費", .transport),
            ("行李費", .transport),
            ("託運行李", .transport),
            ("選座費", .transport),
            ("航空公司", .transport),
            ("國泰航空", .transport),
            ("國泰", .transport),
            ("Cathay Pacific", .transport),
            ("香港快運", .transport),
            ("HK Express", .transport),
            ("大灣區航空", .transport),
            ("長榮航空", .transport),
            ("中華航空", .transport),
            ("全日空", .transport),
            ("日本航空", .transport),
            ("韓亞航空", .transport),
            ("大韓航空", .transport),
            ("新加坡航空", .transport),
            ("酷航", .transport),
            ("亞洲航空", .transport),
            ("AirAsia", .transport),
            ("樂桃航空", .transport),
            ("捷星", .transport),
            ("Jetstar", .transport),
            ("高鐵票", .transport),
            ("高鐵車票", .transport),
            ("港澳船票", .transport),
            ("船票", .transport),
            ("噴射飛航", .transport),
            ("金光飛航", .transport),
            ("機場巴士", .transport),
            ("機場接送", .transport),
            ("租車費", .transport),
            ("自駕租車", .transport),
            // 泛稱／酒店／旅行團／景點：娛樂。
            ("旅行開支", .entertainment),
            ("旅行支出", .entertainment),
            ("旅行費用", .entertainment),
            ("旅行費", .entertainment),
            ("旅遊開支", .entertainment),
            ("旅遊支出", .entertainment),
            ("旅遊費用", .entertainment),
            ("旅遊費", .entertainment),
            ("旅費", .entertainment),
            ("去旅行", .entertainment),
            ("旅行團費", .entertainment),
            ("旅行團", .entertainment),
            ("自由行", .entertainment),
            ("機加酒", .entertainment),
            ("旅遊套票", .entertainment),
            ("酒店費", .entertainment),
            ("酒店", .entertainment),
            ("東京酒店", .entertainment),
            ("曼谷酒店", .entertainment),
            ("住宿費", .entertainment),
            ("住宿", .entertainment),
            ("訂房費", .entertainment),
            ("訂房", .entertainment),
            ("民宿費", .entertainment),
            ("民宿", .entertainment),
            ("青年旅舍", .entertainment),
            ("度假村", .entertainment),
            ("Airbnb", .entertainment),
            ("Agoda", .entertainment),
            ("Booking.com", .entertainment),
            ("Expedia", .entertainment),
            ("Trip.com", .entertainment),
            ("Hotels.com", .entertainment),
            ("Traveloka", .entertainment),
            ("Klook", .entertainment),
            ("KKday", .entertainment),
            ("旅行社", .entertainment),
            ("永安旅遊", .entertainment),
            ("康泰旅行社", .entertainment),
            ("縱橫遊", .entertainment),
            ("東瀛遊", .entertainment),
            ("新華旅遊", .entertainment),
            ("中國旅行社", .entertainment),
            ("導遊費", .entertainment),
            ("領隊費", .entertainment),
            ("景點門票", .entertainment),
            ("旅遊景點", .entertainment),
            ("郵輪費", .entertainment),
            ("郵輪", .entertainment),
            ("travel expense", .entertainment),
            ("hotel fee", .entertainment),
            ("tour fee", .entertainment),
            // 營運／企業出差雜費。
            ("旅行社租金", .misc),
            ("旅行社人工", .misc),
            ("酒店租金", .misc),
            ("酒店人工", .misc),
            ("航空公司租金", .misc),
            ("企業旅遊費", .misc),
            ("員工旅遊費", .misc),
            ("出差開支", .misc),
            ("出差費", .misc),
            ("差旅費", .misc),
            // 退款跟返開支分類。
            ("機票退款", .transport),
            ("機票退回", .transport),
            ("機票回贈", .transport),
            ("航班延誤賠償", .transport),
            ("延誤賠償", .transport),
            ("酒店退款", .entertainment),
            ("酒店退回", .entertainment),
            ("酒店回贈", .entertainment),
            ("旅行團退款", .entertainment),
            ("旅遊退款", .entertainment),
            ("旅行退款", .entertainment),
            ("住宿退款", .entertainment),
            ("訂房退款", .entertainment),
            ("郵輪退款", .entertainment),
            // 津貼／導遊收入係收入，歸薪金。
            ("旅遊津貼", .salary),
            ("旅行津貼", .salary),
            ("出差津貼", .salary),
            ("差旅津貼", .salary),
            ("旅遊補貼", .salary),
            ("導遊收入", .salary),
            ("導遊工資", .salary),
            ("領隊工資", .salary),
            ("旅行社工資", .salary),
            ("航空公司工資", .salary),
            ("機師收入", .salary),
            ("空中服務員工資", .salary),
            ("酒店工資", .salary),
            ("酒店獎金", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 旅遊保險家居、簽證雜費、外傭機票家居、
            // 學校旅行教育、蜜月旅行社交、寵物酒店雜
            // 費、酒店自助餐餐飲、漫遊費家居、導遊考
            // 試教育、國泰君安其他、惠康超市、HKTVmall
            // 購物、陳大文其他、信用卡還款其他，全部
            // 唔俾旅行搶走。
            ("旅遊保險", .home),
            ("簽證費", .misc),
            ("旅遊簽證", .misc),
            ("外傭機票", .home),
            ("學校旅行", .education),
            ("蜜月旅行", .social),
            ("寵物酒店", .misc),
            ("酒店自助餐", .dining),
            ("漫遊費", .home),
            ("導遊考試", .education),
            ("國泰君安", .other),
            ("惠康", .supermarket),
            ("HKTVmall", .shopping),
            ("陳大文", .other),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買旅行用品照歸超
        // 市、崇光買行李箱照歸購物、酒樓蜜月旅行按
        // 性質歸社交。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買旅行用品 HKD 288.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "崇光",
                message: "崇光買行李箱 HKD 1,680.00 已付款"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "酒樓",
                message: "酒樓蜜月旅行 HKD 3,800.00 已付款"),
            .social)
        // 供應商收入分類照跟性質：酒店訂房入賬歸娛
        // 樂、機票入賬歸交通，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "酒店訂房", message: "酒店訂房 HKD 2,400.00 已入賬"),
            .entertainment)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "機票", message: "機票 HKD 3,800.00 已入賬"),
            .transport)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("機票 HKD 3,800.00 已扣賬", .transport),
            ("酒店費 HKD 2,400.00 已付款", .entertainment),
            ("旅行團 HKD 8,800.00 已付款", .entertainment),
            ("機票退款 HKD 3,800.00 已入賬", .transport),
            ("酒店退款 HKD 2,400.00 已入賬", .entertainment),
            ("旅遊津貼 HKD 1,000.00 已入賬", .salary),
            ("旅行社租金 HKD 15,000.00 已付款", .misc),
            ("惠康買旅行用品 HKD 288.00 已付款", .supermarket),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["旅行開支", "機票", "酒店費", "旅行團", "國泰航空"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["機票退款", "酒店退款",
                         "陳大文", "旅遊津貼"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：酒店費已入賬／存入／到帳
        // ／轉入唔係支出商戶，捷徑 fallback 唔可以
        // 當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "酒店費" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("酒店費" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("機票退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("酒店退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("旅遊津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("出差津貼"))
        for title in ["機票", "酒店費", "旅行團"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 機票／酒店費轉賬成功係外部收支，唔係強轉
        // 賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "機票 HKD 3,800.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "酒店費 HKD 2,400.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "機票",
            message: "機票 HKD 3,800.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "酒店退款",
            message: "酒店退款 HKD 2,400.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseTravelEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("機票 HKD 3,800.00 已扣賬",
             380000, "機票", .transport, .expense),
            // 裸旅行開支簡寫預設支出，唔係轉賬待確認。
            ("旅行開支 HKD 12,000.00",
             1200000, "旅行開支", .entertainment, .expense),
            ("酒店費 HKD 2,400.00 已付款",
             240000, "酒店費", .entertainment, .expense),
            ("旅行團 HKD 8,800.00 已扣賬",
             880000, "旅行團", .entertainment, .expense),
            ("國泰航空 HKD 3,800.00 已付款",
             380000, "國泰航空", .transport, .expense),
            ("Klook HKD 680.00 已付款",
             68000, "Klook", .entertainment, .expense),
            // 機票轉賬成功係俾航空公司，唔係自己戶口
            // 轉賬。
            ("機票 HKD 3,800.00 轉賬成功",
             380000, "機票", .transport, .expense),
            // 旅行團報名簡寫入面嘅「報名」唔係推廣。
            ("旅行團報名 HKD 8,800.00",
             880000, "旅行團報名", .entertainment, .expense),
            ("AlipayHK\n付款成功\n商戶：酒店費\n金額：HK$2,400.00",
             240000, "酒店費", .entertainment, .expense),
            ("於東京酒店簽賬 JPY 28,500",
             28500, "東京酒店", .entertainment, .expense),
            // 機票／酒店退款係收入，跟返開支分類。
            ("機票退款 HKD 3,800.00 已入賬",
             380000, "機票退款", .transport, .income),
            ("酒店退款 HKD 2,400.00",
             240000, "酒店退款", .entertainment, .income),
            // 旅遊／出差津貼係收入，唔係旅行支出。
            ("旅遊津貼 HKD 1,000.00 已入賬",
             100000, "旅遊津貼", .salary, .income),
            ("出差津貼 HKD 2,000.00",
             200000, "出差津貼", .salary, .income),
            // 酒店收到訂房費入賬／機票存入係供應商收
            // 入。
            ("酒店費 HKD 2,400.00 已入賬",
             240000, "酒店費", .entertainment, .income),
            ("機票 HKD 3,800.00 存入",
             380000, "機票", .transport, .income),
            // 營運／企業出差雜費。
            ("旅行社租金 HKD 15,000.00 已付款",
             1500000, "旅行社租金", .misc, .expense),
            ("出差費 HKD 5,000.00 已付款",
             500000, "出差費", .misc, .expense),
            // 積分兌換機票照舊轉賬＋其他，唔俾旅行搶
            // 做交通支出（Round3 既有規格）。
            ("以積分兌換 HKD 100.00 機票",
             10000, "機票", .other, .transfer),
        ]
        for (message, amountMinor, merchant, category, direction) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, direction, message)
                XCTAssertEqual(parsed.merchant, merchant, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
    }

    // MARK: - 預算／免費旅行／酒店未付款：錢未郁唔入帳

    func testTravelNoticesAndPromoIgnored() {
        let ignored = [
            "旅行預算 HKD 20,000.00",
            "旅遊預算 HKD 20,000.00",
            "預計旅行開支 HKD 20,000.00",
            "累計旅行開支 HKD 30,000.00",
            "免費旅行 HKD 3,800.00",
            "旅行積分 HKD 50.00",
            "酒店未付款 HKD 2,400.00",
            "未付款酒店 HKD 2,400.00",
            "旅遊津貼待領 HKD 1,000.00",
            "機票退款申請中 HKD 3,800.00",
            "旅行待繳 HKD 8,800.00",
            "酒店未清 HKD 2,400.00",
            "機票付款失敗：機票 HKD 3,800.00 未能扣賬",
            // 真推廣照忽略，旅行字眼唔可以做免死金牌。
            "旅行優惠 HKD 3,800.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬機票同旅行預算，入帳機票
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "機票 HKD 3,800.00 已扣賬，旅行預算 HKD 20,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 380000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "機票")
            XCTAssertEqual(parsed.category, .transport)
        }
    }

    // MARK: - CSV 匯入：旅行分類預設建議按性質分

    func testCSVTravelCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,12000.00,HKD,12000.00,旅行開支,銀行,,,,,,,旅行開支
        2026-09-02 12:00,expense,3800.00,HKD,3800.00,機票,銀行,,,,,,,機票
        2026-09-03 12:00,expense,2400.00,HKD,2400.00,酒店費,銀行,,,,,,,酒店費
        2026-09-04 12:00,expense,8800.00,HKD,8800.00,旅行團,銀行,,,,,,,旅行團
        2026-09-05 12:00,income,3800.00,HKD,3800.00,機票退款,銀行,,,,,,,機票退款
        2026-09-06 12:00,expense,15000.00,HKD,15000.00,旅行社租金,銀行,,,,,,,旅行社租金
        2026-09-07 12:00,income,1000.00,HKD,1000.00,旅遊津貼,銀行,,,,,,,旅遊津貼
        2026-09-08 12:00,income,2000.00,HKD,2000.00,導遊收入,銀行,,,,,,,導遊收入
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .entertainment, .transport, .entertainment, .entertainment,
            .transport, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「旅行開支」分類：照用自訂，唔
        // 俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "旅行開支", icon: "✈️", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "旅行開支")
    }

    // MARK: - 統計：旅行支出、酒店退款收入、津貼唔計支出

    func testTravelStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(380000, "機票", .expense, .transport),
            txn(240000, "酒店費", .expense, .entertainment),
            txn(6800, "太興", .expense, .dining),
            txn(80000, "酒店退款", .income, .entertainment),
            txn(100000, "旅遊津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 180000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 626800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .transport)
        XCTAssertEqual(categories.first?.total, 380000)
    }

    // MARK: - LocalAI：旅行開支／旅行退款主題總額

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    private func seedTxn(_ createdAt: Date, merchant: String,
                         amountMinor: Int,
                         direction: TransactionDirection,
                         category: ExpenseCategory,
                         status: TransactionStatus = .confirmed,
                         note: String = "") -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual, status: status,
            accountName: "銀行", note: note)
    }

    /// 合成帳本（「今日」2026-12-13）：今年旅行開
    /// 支 16,480（1 月旅行開支 100＋12 月旅行
    /// 200＋機票 3,800＋酒店費 2,400＋旅行團
    /// 8,800＋景點門票 680＋導遊費 500，待確認
    /// ／未來日期唔計）；今年旅行退款 1,100、旅
    /// 遊津貼 1,000。太興餐飲同社交津貼（薪金）
    /// 唔計入旅行主題。
    func testLocalAITravelTopicTotals() {
        let savedLanguage = FeatureStore.appLanguage
        let savedCurrency = FeatureStore.displayCurrency
        let savedHide = FeatureStore.hideBalances
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.hideBalances = false
        defer {
            FeatureStore.appLanguage = savedLanguage
            FeatureStore.displayCurrency = savedCurrency
            FeatureStore.hideBalances = savedHide
        }
        let transactions = [
            seedTxn(date(2026, 1, 10), merchant: "旅行開支",
                    amountMinor: 10000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 5), merchant: "旅行",
                    amountMinor: 20000, direction: .expense,
                    category: .entertainment, note: "機票酒店"),
            seedTxn(date(2026, 12, 6), merchant: "機票",
                    amountMinor: 380000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 7), merchant: "酒店費",
                    amountMinor: 240000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 8), merchant: "旅行團",
                    amountMinor: 880000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 9), merchant: "景點門票",
                    amountMinor: 68000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 10), merchant: "導遊費",
                    amountMinor: 50000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 11), merchant: "機票退款",
                    amountMinor: 80000, direction: .income,
                    category: .transport),
            seedTxn(date(2026, 12, 12), merchant: "酒店退款",
                    amountMinor: 30000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 12), merchant: "旅遊津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 12), merchant: "機票",
                    amountMinor: 50000, direction: .expense,
                    category: .transport, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "機票",
                    amountMinor: 50000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "社交津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 今年旅行 100＋200＋3,800＋2,400＋8,800
        // ＋680＋500＝16,480，7 筆。
        let expense = answer("今年旅行開支幾多？")
        XCTAssertTrue(expense.contains("HKD 16,480.00") && expense.contains("7 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月旅行使咗幾多？").contains("HKD 16,380.00"))
        // 明講種類只計嗰種，唔俾全部旅行總額答非所
        // 問。機票窄關鍵字包備註機票酒店嗰筆，合共
        // 4,000；酒店窄關鍵字包備註嗰筆，合共
        // 200＋2,400＝2,600。
        XCTAssertTrue(answer("今年機票幾多？").contains("HKD 4,000.00"))
        XCTAssertTrue(answer("今年酒店幾多？").contains("HKD 2,600.00"))
        XCTAssertTrue(answer("今年旅行團幾多？").contains("HKD 8,800.00"))
        XCTAssertTrue(answer("今年景點幾多？").contains("HKD 680.00"))
        XCTAssertTrue(answer("今年旅行退款幾多？").contains("HKD 1,100.00"))
        XCTAssertTrue(answer("今年旅遊津貼幾多？").contains("HKD 1,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年旅行幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much travel expense this year?")
                .contains("HKD 16,480.00"))
    }
}
