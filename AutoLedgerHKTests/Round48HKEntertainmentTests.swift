import XCTest
@testable import AutoLedgerHK

/// Round48：香港娛樂（百老匯院線嘉禾英皇 MCL 影
/// 藝高先戲院、城市售票網快達票、紅館亞博啟德體
/// 育園西九戲曲中心、迪士尼海洋公園主題公園、
/// Neway Red MR 卡拉 OK 唱 K、機舖打機手遊課
/// 金、桌遊密室劇本殺 VR 卡丁車、打麻雀、展覽博
/// 物館、投注賽馬六合彩、戲飛電影票演唱會音樂劇
/// 話劇歌劇門票入場費、戲院演唱會退款中獎派彩、
/// 娛樂場所租金人工、娛樂津貼售票員薪金）。分類
/// 按性質分，唔開新分類——戲院演唱會主題公園
/// KTV 機舖課金投注娛樂、串流影視音樂訂閱、周
/// 邊紀念品實體遊戲購物、娛樂場所租金人工雜費、
/// 娛樂津貼售票員薪金薪金、退款中獎跟返開支分
/// 類；百老匯電器英皇珠寶任天堂照舊購物、直播打
/// 賞照舊副業收入。以前電影票／音樂劇／歌劇／劇
/// 院／主題公園／機舖／課金／麻雀／投注／戲院退
/// 款／娛樂津貼全 repo 零命中（裸電影票主題公園
/// 課金未知商戶＋其他＋轉賬待確認）、裸戲院退款
/// 變轉賬待確認、演唱會門票轉賬成功變自己戶口轉
/// 賬、娛樂預算免費門票門票未付款提早入帳雙重計
/// 算、娛樂戲飛演唱會問法 LocalAI 認唔到。
final class Round48HKEntertainmentTests: XCTestCase {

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

    // MARK: - 戲院演唱會主題公園娛樂、串流訂閱、周邊購物、營運雜費、津貼薪金

    func testEntertainmentCategoriesByNature() {
        assertCategories([
            // 戲院／售票／場館／主題公園／KTV／遊戲
            // 品牌：娛樂。
            ("百老匯院線", .entertainment),
            ("嘉禾院線", .entertainment),
            ("英皇戲院", .entertainment),
            ("MCL戲院", .entertainment),
            ("影藝戲院", .entertainment),
            ("高先電影院", .entertainment),
            ("城市售票網", .entertainment),
            ("快達票", .entertainment),
            ("紅館", .entertainment),
            ("啟德體育園", .entertainment),
            ("戲曲中心", .entertainment),
            ("迪士尼樂園", .entertainment),
            ("海洋公園", .entertainment),
            ("主題公園", .entertainment),
            ("Neway", .entertainment),
            ("Red MR", .entertainment),
            ("卡拉OK", .entertainment),
            ("唱K", .entertainment),
            ("Steam", .entertainment),
            ("PlayStation", .entertainment),
            ("機舖", .entertainment),
            ("香港賽馬會", .entertainment),
            ("六合彩", .entertainment),
            ("香港故宮文化博物館", .entertainment),
            ("URBTIX", .entertainment),
            // 開支泛稱：娛樂。
            ("娛樂", .entertainment),
            ("娛樂開支", .entertainment),
            ("戲飛", .entertainment),
            ("電影票", .entertainment),
            ("睇戲", .entertainment),
            ("演唱會", .entertainment),
            ("音樂會", .entertainment),
            ("音樂劇", .entertainment),
            ("話劇", .entertainment),
            ("舞台劇", .entertainment),
            ("歌劇", .entertainment),
            ("劇院", .entertainment),
            ("門票", .entertainment),
            ("入場費", .entertainment),
            ("樂園年票", .entertainment),
            ("課金", .entertainment),
            ("手遊課金", .entertainment),
            ("遊戲課金", .entertainment),
            ("打麻雀", .entertainment),
            ("麻雀館", .entertainment),
            ("卡丁車", .entertainment),
            ("摩天輪", .entertainment),
            ("展覽", .entertainment),
            ("博物館", .entertainment),
            ("投注", .entertainment),
            ("賽馬", .entertainment),
            ("足球博彩", .entertainment),
            ("entertainment", .entertainment),
            ("concert", .entertainment),
            ("karaoke", .entertainment),
            // 串流影視音樂按性質分，唔跌去娛樂。
            ("Netflix", .subscription),
            ("Disney+", .subscription),
            ("Now TV", .subscription),
            ("myTVSUPER", .subscription),
            ("Spotify", .subscription),
            ("串流訂閱", .subscription),
            ("APPLE.COM/BILL", .subscription),
            // 周邊紀念品實體遊戲按性質分，唔跌去娛樂。
            ("演唱會周邊", .shopping),
            ("紀念品", .shopping),
            ("迪士尼紀念品", .shopping),
            ("遊戲機", .shopping),
            ("扭蛋", .shopping),
            // 娛樂場所營運開支雜費。
            ("戲院租金", .misc),
            ("戲院人工", .misc),
            ("KTV租金", .misc),
            ("機舖人工", .misc),
            ("娛樂牌照", .misc),
            // 退款／中獎跟返開支分類。
            ("娛樂退款", .entertainment),
            ("戲院退款", .entertainment),
            ("戲飛退款", .entertainment),
            ("演唱會退款", .entertainment),
            ("門票退款", .entertainment),
            ("迪士尼退款", .entertainment),
            ("課金退款", .entertainment),
            ("中獎獎金", .entertainment),
            ("六合彩中獎", .entertainment),
            ("Netflix退款", .subscription),
            ("周邊退款", .shopping),
            // 津貼／員工薪金係收入，歸薪金唔歸娛樂。
            ("娛樂津貼", .salary),
            ("售票員薪金", .salary),
            ("戲院員工薪金", .salary),
            ("演員薪金", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 百老匯電器購物、英皇珠寶購物、任天堂購
            // 物、直播打賞副業收入、健身中心娛樂、工
            // 作坊娛樂、校服教育、信用卡還款，全部唔
            // 俾娛樂搶走。
            ("百老匯", .shopping),
            ("英皇珠寶", .shopping),
            ("任天堂", .shopping),
            ("直播打賞", .salary),
            ("健身中心", .entertainment),
            ("工作坊", .entertainment),
            ("校服", .education),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買戲飛照歸超市、太
        // 興餐費照歸餐飲、英皇戲院買門票照歸娛樂。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買戲飛 HKD 120.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "太興",
                message: "太興餐費 HKD 68.00 已付款"),
            .dining)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "英皇戲院",
                message: "英皇戲院門票 HKD 240.00 已付款"),
            .entertainment)
        // 明講紀念品按性質歸購物，唔俾迪士尼品牌搶
        // 做娛樂；明講門票照歸娛樂。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "迪士尼",
                message: "迪士尼紀念品 HKD 299.00 已付款"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "迪士尼",
                message: "迪士尼樂園門票 HKD 639.00 已付款"),
            .entertainment)
        // 戲院退款跟返開支分類娛樂，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "戲院退款",
                message: "戲院退款 HKD 240.00 已入賬"),
            .entertainment)
        // 場館收到娛樂入賬係供應商收入，分類照歸娛
        // 樂，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "娛樂", message: "娛樂 HKD 500.00 已入賬"),
            .entertainment)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("英皇戲院 HKD 240.00 已扣賬", .entertainment),
            ("電影票 HKD 120.00 已付款", .entertainment),
            ("演唱會門票 HKD 880.00 已付款", .entertainment),
            ("主題公園 HKD 699.00 已付款", .entertainment),
            ("課金 HKD 648.00 已付款", .entertainment),
            ("戲院退款 HKD 240.00 已入賬", .entertainment),
            ("娛樂津貼 HKD 500.00 已入賬", .salary),
            ("Netflix HKD 88.00 已扣賬", .subscription),
            ("戲院租金 HKD 80,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["英皇戲院", "演唱會門票", "主題公園", "課金"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["戲院退款", "中獎獎金", "娛樂津貼",
                         "陳大文", "售票員薪金"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：娛樂已入賬／存入／到帳／
        // 轉入唔係支出商戶，捷徑 fallback 唔可以當
        // 支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "娛樂" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("娛樂" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("戲院退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("中獎獎金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("娛樂津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("售票員薪金"))
        for title in ["英皇戲院", "演唱會門票", "課金"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 演唱會門票／戲院退款轉賬成功係外部收支，
        // 唔係強轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "演唱會門票 HKD 880.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "戲院退款 HKD 240.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "演唱會門票",
            message: "演唱會門票 HKD 880.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "戲院退款",
            message: "戲院退款 HKD 240.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseEntertainmentEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("英皇戲院 HKD 240.00 已扣賬",
             24000, "英皇戲院", .entertainment, .expense),
            // 裸電影票簡寫預設支出，唔係轉賬待確認。
            ("電影票 HKD 120.00",
             12000, "電影票", .entertainment, .expense),
            ("演唱會門票 HKD 880.00 已付款",
             88000, "演唱會門票", .entertainment, .expense),
            ("主題公園 HKD 699.00",
             69900, "主題公園", .entertainment, .expense),
            ("迪士尼樂園 HKD 639.00 已付款",
             63900, "迪士尼樂園", .entertainment, .expense),
            ("海洋公園 HKD 498.00 已扣賬",
             49800, "海洋公園", .entertainment, .expense),
            ("唱K HKD 300.00 已付款",
             30000, "唱K", .entertainment, .expense),
            ("課金 HKD 648.00",
             64800, "課金", .entertainment, .expense),
            ("機舖 HKD 100.00 已付款",
             10000, "機舖", .entertainment, .expense),
            ("城市售票網 HKD 880.00 已扣賬",
             88000, "城市售票網", .entertainment, .expense),
            ("打麻雀 HKD 200.00 已付款",
             20000, "打麻雀", .entertainment, .expense),
            ("投注 HKD 100.00 已付款",
             10000, "投注", .entertainment, .expense),
            // 演唱會門票轉賬成功係俾場館，唔係自己戶
            // 口轉賬。
            ("演唱會門票 HKD 880.00 轉賬成功",
             88000, "演唱會門票", .entertainment, .expense),
            // 會員登記簡寫入面嘅「登記」唔係推廣。
            ("英皇戲院會員登記 HKD 100.00",
             10000, "英皇戲院", .entertainment, .expense),
            ("AlipayHK\n付款成功\n商戶：英皇戲院\n金額：HK$240.00",
             24000, "英皇戲院", .entertainment, .expense),
            // 串流按性質歸訂閱，唔跌去娛樂。
            ("Netflix HKD 88.00 已扣賬",
             8800, "Netflix", .subscription, .expense),
            // 周邊紀念品按性質歸購物。
            ("迪士尼紀念品 HKD 299.00 已付款",
             29900, "紀念品", .shopping, .expense),
            ("演唱會周邊 HKD 399.00 已付款",
             39900, "演唱會周邊", .shopping, .expense),
            // 戲院／演唱會／門票／課金退款同中獎係收
            // 入，跟返開支分類。
            ("戲院退款 HKD 240.00 已入賬",
             24000, "戲院退款", .entertainment, .income),
            ("演唱會退款 HKD 880.00",
             88000, "演唱會退款", .entertainment, .income),
            ("門票退款 HKD 200.00 已入賬",
             20000, "門票退款", .entertainment, .income),
            ("課金退款 HKD 648.00 已入賬",
             64800, "課金退款", .entertainment, .income),
            ("六合彩中獎 HKD 640.00 已入賬",
             64000, "六合彩中獎", .entertainment, .income),
            ("Netflix退款 HKD 88.00 已入賬",
             8800, "Netflix", .subscription, .income),
            // 娛樂津貼／售票員薪金係收入，唔係娛樂支
            // 出。
            ("娛樂津貼 HKD 500.00 已入賬",
             50000, "娛樂津貼", .salary, .income),
            ("售票員薪金 HKD 16,000.00 已入賬",
             1600000, "售票員薪金", .salary, .income),
            // 場館收到娛樂入賬／存入係供應商收入。
            ("娛樂 HKD 500.00 已入賬",
             50000, "娛樂", .entertainment, .income),
            ("主題公園 HKD 699.00 存入",
             69900, "主題公園", .entertainment, .income),
            // 娛樂場所營運雜費。
            ("戲院租金 HKD 80,000.00 已付款",
             8000000, "戲院租金", .misc, .expense),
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

    // MARK: - 預算／免費門票／門票未付款：錢未郁唔入帳

    func testEntertainmentNoticesAndPromoIgnored() {
        let ignored = [
            "娛樂預算 HKD 1,000.00",
            "戲飛預算 HKD 500.00",
            "預計娛樂開支 HKD 1,000.00",
            "累計娛樂開支 HKD 5,000.00",
            "免費門票 HKD 880.00",
            "門票積分 HKD 50.00",
            "門票未付款 HKD 880.00",
            "未付款門票 HKD 880.00",
            "待收戲院退款 HKD 240.00",
            "戲院退款申請中 HKD 240.00",
            "演唱會付款失敗：演唱會門票 HKD 880.00 未能扣賬",
            // 真推廣照忽略，娛樂字眼唔可以做免死金牌。
            "英皇戲院優惠 HKD 240.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬門票同娛樂預算，入帳門票
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "演唱會門票 HKD 880.00 已扣賬，娛樂預算 HKD 1,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 88000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "演唱會門票")
            XCTAssertEqual(parsed.category, .entertainment)
        }
    }

    // MARK: - CSV 匯入：娛樂分類預設建議按性質分

    func testCSVEntertainmentCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,120.00,HKD,120.00,戲飛,銀行,,,,,,,戲飛
        2026-09-02 12:00,expense,880.00,HKD,880.00,演唱會,銀行,,,,,,,演唱會
        2026-09-03 12:00,expense,639.00,HKD,639.00,迪士尼,銀行,,,,,,,迪士尼
        2026-09-04 12:00,expense,300.00,HKD,300.00,唱K,銀行,,,,,,,唱K
        2026-09-05 12:00,expense,648.00,HKD,648.00,課金,銀行,,,,,,,課金
        2026-09-06 12:00,income,240.00,HKD,240.00,戲院退款,銀行,,,,,,,戲院退款
        2026-09-07 12:00,expense,88.00,HKD,88.00,Netflix,銀行,,,,,,,Netflix
        2026-09-08 12:00,expense,399.00,HKD,399.00,演唱會周邊,銀行,,,,,,,演唱會周邊
        2026-09-09 12:00,expense,80000.00,HKD,80000.00,戲院租金,銀行,,,,,,,戲院租金
        2026-09-10 12:00,income,500.00,HKD,500.00,娛樂津貼,銀行,,,,,,,娛樂津貼
        2026-09-11 12:00,income,16000.00,HKD,16000.00,售票員薪金,銀行,,,,,,,售票員薪金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 11)
        let expected: [ExpenseCategory] = [
            .entertainment, .entertainment, .entertainment,
            .entertainment, .entertainment, .entertainment,
            .subscription, .shopping, .misc,
            .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「戲飛」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "戲飛", icon: "🎬", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "戲飛")
    }

    // MARK: - 統計：娛樂支出、退款收入、津貼唔計支出

    func testEntertainmentStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(24000, "英皇戲院", .expense, .entertainment),
            txn(88000, "演唱會門票", .expense, .entertainment),
            txn(6800, "太興", .expense, .dining),
            txn(24000, "戲院退款", .income, .entertainment),
            txn(50000, "娛樂津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 74000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 118800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .entertainment)
        XCTAssertEqual(categories.first?.total, 112000)
    }

    // MARK: - LocalAI：娛樂開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年娛樂開支
    /// 2,827（1 月英皇戲院 100＋12 月娛樂 200＋演
    /// 唱會門票 880＋主題公園 699＋唱 K 300＋課金
    /// 648，待確認／未來日期唔計）；今年娛樂退款
    /// 80。太興餐飲同娛樂津貼（薪金）唔計入娛樂主
    /// 題。
    func testLocalAIEntertainmentTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "英皇戲院",
                    amountMinor: 10000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 5), merchant: "娛樂",
                    amountMinor: 20000, direction: .expense,
                    category: .entertainment, note: "英皇戲院娛樂"),
            seedTxn(date(2026, 12, 6), merchant: "演唱會門票",
                    amountMinor: 88000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 7), merchant: "主題公園",
                    amountMinor: 69900, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 8), merchant: "唱K",
                    amountMinor: 30000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 9), merchant: "課金",
                    amountMinor: 64800, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 10), merchant: "戲院退款",
                    amountMinor: 5000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 11), merchant: "演唱會退款",
                    amountMinor: 3000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 12), merchant: "英皇戲院",
                    amountMinor: 50000, direction: .expense,
                    category: .entertainment, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "英皇戲院",
                    amountMinor: 50000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "娛樂津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年娛樂開支幾多？")
        XCTAssertTrue(expense.contains("HKD 2,827.00") && expense.contains("6 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月娛樂使咗幾多？").contains("HKD 2,727.00"))
        // 明講種類只計嗰種，唔俾全部娛樂總額答非所
        // 問。
        XCTAssertTrue(answer("今年戲飛幾多？").contains("HKD 300.00"))
        XCTAssertTrue(answer("今年演唱會幾多？").contains("HKD 880.00"))
        XCTAssertTrue(answer("今年主題公園幾多？").contains("HKD 699.00"))
        XCTAssertTrue(answer("今年唱K幾多？").contains("HKD 300.00"))
        XCTAssertTrue(answer("今年課金幾多？").contains("HKD 648.00"))
        XCTAssertTrue(answer("今年娛樂退款幾多？").contains("HKD 80.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年娛樂幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much entertainment expense this year?")
                .contains("HKD 2,827.00"))
    }
}
