import XCTest
@testable import AutoLedgerHK

/// Round33：香港搬屋（搬屋公司／搬運／迷你倉倉租／租金
/// 按金兩按一上／地產佣金打釐印／水電煤轉名開戶按金／
/// 寬頻搬遷／交吉退租清潔／棄置吊運傢俬／搬屋紙箱／
/// 搬屋保險，退租按金退回／收到租客按金）。分類慣例：
/// 唔開新分類，搬屋開支同按金退回一律歸家居水電（同
/// 租金／管理費／地產佣金一致）；搬屋津貼照舊薪金、
/// 證券存倉費照舊其他、入伙清潔照舊裝修家居、零售
/// 商戶買紙箱照跟商戶表。以前嘅缺口：搬屋用詞全 repo
/// 零命中跌做其他＋未知商戶、搬屋費轉賬成功變轉賬
/// 待確認、按金退回分類跌做其他、地產佣金裸字俾
/// 「佣金」薪金字眼搶走、搬屋預算／報價／按金未退
/// 提早入帳雙重計算。
final class Round33HKMovingHouseTests: XCTestCase {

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

    // MARK: - 搬屋開支／按金退回一律家居水電

    func testMovingExpenseAndDepositRefundHome() {
        assertCategories([
            ("搬屋", .home), ("搬屋費", .home),
            ("搬屋公司", .home), ("搬運費", .home),
            ("傢俬搬運", .home), ("搬遷費", .home),
            ("迷你倉", .home), ("迷你倉租金", .home),
            ("倉租", .home), ("租倉費", .home),
            ("租金按金", .home), ("上期按金", .home),
            ("兩按一上", .home), ("按金", .home),
            ("押金", .home), ("地產佣金", .home),
            ("租約登記費", .home), ("打釐印費", .home),
            ("水電煤轉名費", .home), ("轉名費", .home),
            ("開戶按金", .home), ("煤氣按金", .home),
            ("寬頻搬遷費", .home), ("交吉清潔", .home),
            ("退租清潔", .home), ("棄置傢俬", .home),
            ("吊運費", .home), ("搬屋紙箱", .home),
            ("搬屋保險", .home),
            ("按金退回", .home), ("退租按金", .home),
            ("押金退回", .home), ("收到租客按金", .home),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 搬屋津貼薪金、證券存倉費其他、入伙清潔家居、
            // 零售商戶照舊，全部唔俾搬屋搶走。
            ("搬屋津貼", .salary), ("存倉費", .other),
            ("入伙清潔", .home), ("惠康", .supermarket),
            ("IKEA", .shopping), ("補習社", .education),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買搬屋紙箱照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買搬屋紙箱 HKD 100.00"),
            .supermarket)
        // 棄置傢俬唔俾傢俬購物商戶名搶走，歸家居。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "棄置傢俬",
                message: "棄置傢俬 HKD 800.00 已付款"),
            .home)
        // 按金退回跟返開支分類家居，唔變薪金收入分類。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "按金退回",
                message: "按金退回 HKD 28,000.00 已入賬"),
            .home)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("搬屋費 HKD 8,000.00 已付款", .home),
            ("迷你倉租金 HKD 1,200.00 已扣賬", .home),
            ("租金按金 HKD 30,000.00 已付款", .home),
            ("按金退回 HKD 28,000.00 已入賬", .home),
            ("交吉清潔 HKD 1,500.00 已付款", .home),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 搬屋費／倉租／租金按金係支出商戶；按金退回唔係。
        for merchant in ["搬屋費", "迷你倉租金", "倉租", "租金按金"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["按金退回", "收到租客按金", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("按金退回"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("收到租客按金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("搬屋費退款"))
        // 裸搬屋費／倉租／地產佣金唔係收入，捷徑 fallback
        // 唔可以當收入（地產佣金有「佣金」薪金字眼）。
        for title in ["搬屋費", "倉租", "地產佣金", "租金按金"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 搬屋費／按金退回轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "搬屋費 HKD 8,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "按金退回 HKD 28,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 搬屋收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "搬屋費",
            message: "搬屋費 HKD 8,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "按金退回",
            message: "按金退回 HKD 28,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseMovingEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 搬屋費付款係家居支出，商戶抽得到。
            ("搬屋費 HKD 8,000.00 已付款",
             800000, "搬屋費", .home, .expense),
            // 裸搬屋簡寫預設支出，唔係轉賬待確認。
            ("搬屋 HKD 8,000.00",
             800000, "搬屋", .home, .expense),
            // 搬屋公司轉賬成功係俾外人，唔係自己戶口轉賬。
            ("搬屋費 HKD 8,000.00 轉賬成功",
             800000, "搬屋費", .home, .expense),
            ("迷你倉租金 HKD 1,200.00 已扣賬",
             120000, "迷你倉租金", .home, .expense),
            ("倉租 HKD 1,200.00",
             120000, "倉租", .home, .expense),
            // 兩按一上係租屋入伙大額支出。
            ("租金按金 HKD 30,000.00 已付款",
             3000000, "租金按金", .home, .expense),
            ("兩按一上 HKD 45,000.00 已付款",
             4500000, "兩按一上", .home, .expense),
            // 地產佣金付款唔俾「佣金」薪金字眼搶走。
            ("地產佣金 HKD 7,500.00 已付款，商戶：地產代理",
             750000, "地產代理", .home, .expense),
            // 租約登記費簡寫唔俾推廣判斷吞咗。
            ("租約登記費 HKD 500.00",
             50000, "租約登記費", .home, .expense),
            ("水電煤轉名費 HKD 300.00 已付款",
             30000, "水電煤轉名費", .home, .expense),
            ("寬頻搬遷費 HKD 200.00 已付款",
             20000, "寬頻搬遷費", .home, .expense),
            ("交吉清潔 HKD 1,500.00 已付款",
             150000, "交吉清潔", .home, .expense),
            // 棄置傢俬唔俾傢俬購物搶走。
            ("棄置傢俬 HKD 800.00 已付款",
             80000, "棄置傢俬", .home, .expense),
            ("吊運費 HKD 600.00",
             60000, "吊運費", .home, .expense),
            // 退租按金退回係收入，跟返家居分類。
            ("退租按金退回 HKD 28,000.00 已入賬",
             2800000, "退租按金退回", .home, .income),
            ("按金退回 HKD 28,000.00",
             2800000, "按金退回", .home, .income),
            ("收到租客按金 HKD 30,000.00 已入賬",
             3000000, "收到租客按金", .home, .income),
            // 明細按金總額／扣除清潔費／實退揀實退。
            ("退租按金明細：按金總額 HKD 30,000.00，扣除清潔費 HKD 2,000.00，實退 HKD 28,000.00 已入賬",
             2800000, "退租按金", .home, .income),
            // 搬屋費退款係收入，跟返家居分類。
            ("搬屋費退款 HKD 1,000.00 已入賬",
             100000, "搬屋費", .home, .income),
            // 搬屋津貼照舊薪金收入，唔俾搬屋家居搶走。
            ("搬屋津貼 HKD 10,000.00 已入賬",
             1000000, "搬屋", .salary, .income),
            // 證券存倉費照舊 Round24 其他支出，唔係倉租。
            ("存倉費 HKD 100.00 已扣賬",
             10000, "存倉費", .other, .expense),
            // 入伙清潔照舊 Round27 裝修家居支出。
            ("入伙清潔 HKD 2,000.00 已付款",
             200000, "入伙清潔", .home, .expense),
            // 零售商戶買搬屋紙箱照跟商戶表。
            ("惠康買搬屋紙箱 HKD 100.00 已付款",
             10000, "惠康", .supermarket, .expense),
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

    // MARK: - 預算／報價／未退／未繳／累計／推廣：錢未郁唔入帳

    func testMovingNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／報價／預計係未俾嘅錢。
            "搬屋預算 HKD 50,000.00",
            "搬屋報價 HKD 8,000.00",
            "預計搬屋費 HKD 8,000.00",
            // 按金未退未到賬。
            "按金未退 HKD 30,000.00",
            // 倉租未繳錢未郁。
            "倉租未繳 HKD 1,200.00",
            // 累計搬屋開支快照唔係交易。
            "累計搬屋開支 HKD 50,000.00",
            // 搬屋扣款失敗錢未郁。
            "搬屋失敗：搬屋費 HKD 8,000.00 未能扣賬",
            // 酒店按金預授權係凍結額度，唔係租屋按金。
            "酒店按金 HKD 1,000.00 預授權",
            // 真推廣照忽略，搬屋字眼唔可以做免死金牌。
            "搬屋優惠 HKD 100.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款搬屋費，入帳付款嗰筆。
        switch BankMessageParser.parse(
            "搬屋預算 HKD 50,000.00，搬屋費 HKD 8,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 800000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 匯入：搬屋分類預設建議家居水電

    func testCSVMovingCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,8000.00,HKD,8000.00,搬屋,銀行,,,,,,,搬屋費
        2026-12-02 12:00,expense,1200.00,HKD,1200.00,迷你倉,銀行,,,,,,,迷你倉租金
        2026-12-03 12:00,expense,30000.00,HKD,30000.00,租金按金,銀行,,,,,,,租金按金
        2026-12-04 12:00,income,28000.00,HKD,28000.00,按金退回,銀行,,,,,,,按金退回
        2026-12-05 12:00,expense,1500.00,HKD,1500.00,交吉清潔,銀行,,,,,,,交吉清潔
        2026-12-06 12:00,expense,1200.00,HKD,1200.00,倉租,銀行,,,,,,,倉租
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .home, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「搬屋」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "搬屋", icon: "📦", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "搬屋")
    }

    // MARK: - 統計：搬屋支出、按金退回收入、轉賬唔計

    func testMovingStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(800000, "搬屋費", .expense, .home),
            txn(120000, "迷你倉租金", .expense, .home),
            txn(2800000, "按金退回", .income, .home),
            txn(100000, "搬屋儲蓄轉賬", .transfer, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 2800000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 920000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 920000)
    }

    // MARK: - LocalAI：搬屋開支／按金退回主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年搬屋開支
    /// 39,200（1 月搬屋費 8,000＋12 月迷你倉租金 1,200
    /// ＋租金按金 30,000，待確認／未來日期唔計）；今年
    /// 按金退回 28,000。電費（家居）唔計入搬屋主題。
    func testLocalAIMovingTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "搬屋費",
                    amountMinor: 800000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 5), merchant: "迷你倉租金",
                    amountMinor: 120000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 6), merchant: "租金按金",
                    amountMinor: 3000000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 7), merchant: "按金退回",
                    amountMinor: 2800000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 8), merchant: "搬屋費",
                    amountMinor: 50000, direction: .expense,
                    category: .home, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "搬屋費",
                    amountMinor: 50000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "電費",
                    amountMinor: 50000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年搬屋開支幾多？")
        XCTAssertTrue(expense.contains("HKD 39,200.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月搬屋開支幾多？").contains("HKD 31,200.00"))
        XCTAssertTrue(answer("今年按金退回幾多？").contains("HKD 28,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年搬屋開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much moving expenses this year?")
                .contains("HKD 39,200.00"))
    }
}
