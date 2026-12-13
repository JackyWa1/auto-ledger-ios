import XCTest
@testable import AutoLedgerHK

/// Round22：香港車主養車開支（油費／電動車充電／停車車位／
/// 易通行隧道費／牌費／車保／維修驗車洗車／違泊罰款／租車車貸）。
/// 分類慣例：唔開新分類——全部養車開支同停車場／隧道／油站
/// 既有慣例一樣歸「交通」；家居保險照歸家居、住院保險歸醫療、
/// 寵物保險歸雜費、汽車美容先至歸交通（一般美容照歸美容）。
/// 以前嘅缺口：牌費／車保／驗車／車房維修／充電樁／月租車位／
/// 定額罰款全部跌做「其他」，車保俾家居「保險」搶走、汽車
/// 美容俾「美容」搶走；未繳嘅罰款通知書／車保續保通知提早
/// 入帳，之後真俾錢再入一次雙重計算；油站原價／折扣／實付
/// 三個金額揀唔中實付。
final class Round22HKCarOwnerTests: XCTestCase {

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

    // MARK: - 養車開支：歸交通

    func testCarOwnerExpensesAreTransport() {
        assertCategories([
            ("Shell", .transport), ("Caltex", .transport),
            ("Esso HK", .transport), ("中石化", .transport),
            ("加油", .transport), ("油費", .transport),
            ("電動車充電", .transport), ("充電樁", .transport),
            ("Tesla", .transport), ("Supercharger", .transport),
            ("停車場", .transport), ("泊車費", .transport),
            ("月租車位", .transport), ("車位租金", .transport),
            ("易通行", .transport), ("隧道費", .transport),
            ("快易通", .transport), ("港車北上", .transport),
            ("牌費", .transport), ("車輛牌照", .transport),
            ("運輸署", .transport), ("首次登記稅", .transport),
            ("車保", .transport), ("汽車保險", .transport),
            ("第三者保險", .transport), ("MOTOR INSURANCE", .transport),
            ("車房", .transport), ("汽車維修", .transport),
            ("驗車", .transport), ("換機油", .transport),
            ("輪胎", .transport), ("車胎", .transport),
            ("汽車保養", .transport), ("洗車", .transport),
            ("汽車美容", .transport), ("拖車", .transport),
            ("定額罰款", .transport), ("違例泊車", .transport),
            ("交通罰款", .transport), ("罰單", .transport),
            ("租車", .transport), ("車貸", .transport),
            ("供車", .transport), ("豐田", .transport),
            ("比亞迪", .transport),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 一般保險照舊分開：家居歸家居、醫療歸醫療、寵物歸雜費。
            ("家居保險", .home), ("住院保險", .medical),
            ("寵物保險", .misc),
            // 一般美容照歸美容，汽車美容先歸交通（上面已驗）。
            ("美容院", .beauty),
            // 圖書館罰款係教育，唔俾交通罰款字眼搶走。
            ("圖書館罰款", .education),
            // 手機充電器係購物，唔係電動車充電。
            ("手機充電器", .shopping),
            // 裸汽車／充電寶唔係養車開支關鍵字。
            ("汽車雜誌", .other), ("充電寶", .other),
            ("Espresso", .dining),
            // 交通津貼係僱主收入，歸薪金唔歸交通支出。
            ("交通津貼", .salary),
            ("惠康", .supermarket), ("萬寧", .shopping),
            ("港鐵", .transport), ("茶餐廳", .dining),
        ])
        // 商戶係保險公司／中電嗰陣，全文車保／電動車充電拗返交通。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "保險公司",
                message: "汽車保險保費 HKD 8,000.00 已繳付，商戶：保險公司"),
            .transport)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "中電",
                message: "中電電動車充電 HKD 120.00 已扣賬"),
            .transport)
        // 中電電費照歸家居，唔俾養車預檢搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "中電", message: "中電電費 HKD 456.00 已扣賬"),
            .home)
        // 商戶名優先過全文：惠康提停車場都係超市，
        // 萬寧買車胎都係購物（跟 Round18／19／20／21 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康 停車場 HKD 50.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "萬寧", message: "萬寧 車胎 HKD 200.00"),
            .shopping)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("牌費 HKD 5,794.00 已繳付", .transport),
            ("車保保費 HKD 8,000.00", .transport),
            ("月租車位 HKD 3,000.00", .transport),
            ("易通行隧道費 HKD 80.00 已扣賬", .transport),
            ("充電樁充電 HKD 120.00", .transport),
            ("驗車 HKD 585.00 已繳付", .transport),
            ("定額罰款 HKD 320.00", .transport),
            ("家居保險 HKD 3,600.00 已繳付", .home),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsAndIncomeTitles() {
        for merchant in ["牌費", "車保", "月租車位", "易通行",
                         "Shell", "驗車", "定額罰款"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 交通津貼係收入，唔係消費商戶；人名照舊唔係。
        for merchant in ["交通津貼", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("交通津貼"))
        for title in ["牌費", "車保", "定額罰款", "月租車位"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
    }

    // MARK: - parse() 端到端

    func testParseCarOwnerEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("Shell 加油 HKD 600.00 已扣賬",
             60000, "Shell", .transport, .expense),
            ("中石化入油 HKD 500.00 付款成功",
             50000, "中石化", .transport, .expense),
            ("Caltex petrol HKD 550.00 charged",
             55000, "Caltex", .transport, .expense),
            ("易通行隧道費 HKD 80.00 已扣賬",
             8000, "易通行", .transport, .expense),
            ("停車費 HKD 120.00 已扣賬，商戶：威信停車場",
             12000, "威信停車場", .transport, .expense),
            ("月租車位 HKD 3,000.00 已繳付",
             300000, "月租車位", .transport, .expense),
            ("運輸署牌費 HKD 5,794.00 已繳付",
             579400, "運輸署", .transport, .expense),
            // 車保商戶係保險公司，唔俾家居「保險」搶走。
            ("汽車保險保費 HKD 8,000.00 已繳付，商戶：保險公司",
             800000, "保險公司", .transport, .expense),
            ("Tesla Supercharger 電動車充電 HKD 180.00 已扣賬",
             18000, "Tesla", .transport, .expense),
            // 中電電動車充電歸交通，唔歸家居電費。
            ("中電電動車充電 HKD 120.00 已扣賬",
             12000, "中電", .transport, .expense),
            ("車房汽車維修 HKD 4,500.00 付款成功",
             450000, "車房", .transport, .expense),
            ("驗車 HKD 585.00 已繳付",
             58500, "驗車", .transport, .expense),
            // 冇方向詞＋已知養車開支簡寫：當支出唔當轉賬。
            ("洗車 HKD 100.00",
             10000, "洗車", .transport, .expense),
            ("定額罰款 HKD 320.00",
             32000, "定額罰款", .transport, .expense),
            ("租車 HKD 800.00 簽賬成功",
             80000, "租車", .transport, .expense),
            ("供車 HKD 5,000.00 已扣賬",
             500000, "供車", .transport, .expense),
            // 油站原價／折扣／實付三個金額揀實付。
            ("Shell 加油：原價 HKD 600.00，折扣 HKD 60.00，實付 HKD 540.00 已扣賬",
             54000, "Shell", .transport, .expense),
            // 易通行月結總額／折扣／實付揀實付。
            ("易通行月結：隧道費總額 HKD 800.00，折扣 HKD 40.00，實付 HKD 760.00 已扣賬",
             76000, "易通行", .transport, .expense),
            // 車保退款係收入，分類跟返開支（交通）。
            ("車保退款 HKD 1,000.00 已入賬，商戶：保險公司",
             100000, "保險公司", .transport, .income),
            // 交通津貼係收入，歸薪金唔歸交通。
            ("交通津貼 HKD 1,000.00 已入賬",
             100000, "未知商戶", .salary, .income),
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

    // MARK: - 未繳通知／推廣：錢未俾唔入帳

    func testUnpaidCarNoticesAndPromoIgnored() {
        let ignored = [
            "定額罰款通知書 HKD 320.00，請於21日內繳付",
            "違例泊車定額罰款 HKD 320.00，未繳",
            "車保續保通知：保費 HKD 8,000.00，請繳付",
            "牌費 HKD 5,794.00 將於下月到期，請繳付",
            "月租車位 HKD 3,000.00，請於月底前繳付",
            // 真推廣照忽略，車保／油站字眼唔可以做免死金牌。
            "汽車保險優惠：投保消費滿 HKD 8,000.00 賺回贈，條款及細則適用",
            "Shell 加油優惠：消費滿 HKD 600.00 賺回贈，立即登記，條款適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已繳付嘅車保續保照入，唔俾未繳通知判斷吞咗。
        switch BankMessageParser.parse("車保續保 HKD 8,000.00 已繳付，商戶：保險公司") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 800000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .transport)
        }
    }

    // MARK: - CSV 匯入：養車分類預設建議

    func testCSVCarCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,3000.00,HKD,3000.00,養車,銀行,,,,,,,月租車位
        2026-12-02 12:00,expense,120.00,HKD,120.00,停車,八達通,,,,,,,停車場
        2026-12-03 12:00,expense,600.00,HKD,600.00,油費,信用卡,,,,,,,Shell
        2026-12-04 12:00,expense,8000.00,HKD,8000.00,車保,銀行,,,,,,,保險公司
        2026-12-05 12:00,expense,5794.00,HKD,5794.00,牌費,銀行,,,,,,,運輸署
        2026-12-06 12:00,expense,80.00,HKD,80.00,隧道費,信用卡,,,,,,,易通行
        2026-12-07 12:00,expense,4500.00,HKD,4500.00,汽車維修,信用卡,,,,,,,車房
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .transport, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「養車」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "養車", icon: "🚗", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "養車")
    }

    // MARK: - 統計：養車開支集中交通

    func testCarStatsGroupExpenses() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ category: ExpenseCategory,
                 _ direction: TransactionDirection) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(579400, "運輸署", .transport, .expense),
            txn(60000, "Shell", .transport, .expense),
            txn(300000, "月租車位", .transport, .expense),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 939400)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .transport)
        XCTAssertEqual(categories.first?.total, 939400)
    }

    // MARK: - LocalAI：養車開支主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年養車開支 5,900
    /// （1 月牌費 5,000＋12 月油費 600＋停車 300，港鐵交通／
    /// 待確認車保／未來日期洗車唔計）。
    func testLocalAICarTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "運輸署",
                    amountMinor: 500000, direction: .expense,
                    category: .transport, note: "牌費"),
            seedTxn(date(2026, 12, 5), merchant: "Shell",
                    amountMinor: 60000, direction: .expense,
                    category: .transport, note: "油費"),
            seedTxn(date(2026, 12, 4), merchant: "停車場",
                    amountMinor: 30000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 3), merchant: "港鐵",
                    amountMinor: 20000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 6), merchant: "保險公司",
                    amountMinor: 999900, direction: .expense,
                    category: .transport, status: .pending, note: "車保"),
            seedTxn(date(2026, 12, 20), merchant: "洗車",
                    amountMinor: 88800, direction: .expense,
                    category: .transport),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let year = answer("今年養車開支幾多？")
        XCTAssertTrue(year.contains("HKD 5,900.00") && year.contains("3 筆"),
                      "實際：\(year)")
        // GH346：月份主題總額同今年一樣唔計未來日期（GH343
        // 慈善／副業 pattern）——今個月只計油費 600＋停車 300，
        // 12 月 20 日洗車 888 未到唔計。
        let month = answer("今個月養車開支幾多？")
        XCTAssertTrue(month.contains("HKD 900.00") && month.contains("2 筆"),
                      "實際：\(month)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年養車開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much car expenses this year?").contains("HKD 5,900.00"))
    }
}
