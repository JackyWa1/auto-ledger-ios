import XCTest
@testable import AutoLedgerHK

/// Round59：香港銀行收費／FPS深挖（戶口月費低
/// 結餘費跨行提款費電匯手續費支票簿費退票費外
/// 幣兌換差價、FPS轉數快轉帳、入票支票存入、
/// 活期定期利息、銀行回贈開戶獎賞；自動轉帳失
/// 敗／結餘通知錢未郁唔入帳）。分類一律其他，
/// 唔開新分類——收費支出、FPS轉賬、入票利息回
/// 贈收入；FPS商戶付款照商戶、FPS收款照收入。
/// 以前戶口月費俾訂閱搶、低結餘費俾結餘判斷
/// 吞、退票費俾「退票」失敗字眼吞、銀行回贈開
/// 戶獎賞裸簡寫俾推廣吞、FPS轉帳變待確認。
final class Round59HKBankFeesTests: XCTestCase {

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

    // MARK: - 分類：銀行一律其他、零售商戶照跟商戶

    func testBankFeesCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("戶口月費", .other),
            ("低結餘費", .other),
            ("跨行提款費", .other),
            ("電匯手續費", .other),
            ("支票簿費", .other),
            ("退票費", .other),
            ("外幣兌換差價", .other),
            ("銀行收費", .other),
            ("轉數快轉帳", .other),
            ("入票", .other),
            ("支票存入", .other),
            ("活期利息", .other),
            ("定期利息", .other),
            ("利息收入", .other),
            ("銀行回贈", .other),
            ("開戶獎賞", .other),
            ("惠康", .supermarket),
            ("太興", .dining),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["戶口月費", "低結餘費", "退票費", "銀行收費"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["轉數快轉帳", "入票", "活期利息",
                         "銀行回贈", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for title in ["入票", "活期利息", "利息收入",
                      "銀行回贈", "開戶獎賞"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        for title in ["戶口月費", "低結餘費", "退票費",
                      "轉數快轉帳"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // FPS轉帳係強轉賬；利息回贈轉賬成功係外部收
        // 入，唔算。
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "轉數快轉帳 HKD 300.00"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "銀行回贈 HKD 100.00 轉賬成功"))
        let fps = BankMessageParser.transferAccounts(
            merchant: "轉數快轉帳", message: "轉數快轉帳 HKD 300.00")
        XCTAssertEqual(fps?.source, "銀行")
        XCTAssertEqual(fps?.destination, "")
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "銀行回贈", message: "銀行回贈 HKD 100.00 已入賬"))
    }

    // MARK: - parse() 端到端

    func testParseBankFeesEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 銀行收費：支出其他，唔俾訂閱月費／結餘
            // 判斷／退票失敗字眼搶走。
            ("戶口月費 HKD 50.00 已扣賬",
             5000, "戶口月費", .other, .expense),
            ("低結餘費 HKD 100.00，結餘 HKD 800.00",
             10000, "低結餘費", .other, .expense),
            ("跨行提款費 HKD 25.00",
             2500, "跨行提款費", .other, .expense),
            ("電匯手續費 HKD 150.00 已扣賬",
             15000, "電匯手續費", .other, .expense),
            ("支票簿費 HKD 50.00",
             5000, "支票簿費", .other, .expense),
            ("退票費 HKD 150.00",
             15000, "退票費", .other, .expense),
            ("外幣兌換差價 HKD 25.00",
             2500, "外幣兌換差價", .other, .expense),
            ("銀行收費 HKD 80.00 已扣賬",
             8000, "銀行收費", .other, .expense),
            // FPS轉帳：轉賬其他，唔係消費；收款人係
            // 轉出對方，照轉賬。
            ("轉數快轉帳 HKD 300.00",
             30000, "轉數快轉帳", .other, .transfer),
            ("轉數快轉帳 HKD 300.00，收款人：陳大文",
             30000, "陳大文", .other, .transfer),
            // 入票／支票存入：收入其他（支票存入維持
            // 舊規格未知商戶待確認）。
            ("入票 HKD 10,000.00 已入賬",
             1000000, "入票", .other, .income),
            ("支票存入 HKD 10,000.00，結餘 HKD 25,000.00",
             1000000, "未知商戶", .other, .income),
            // 利息收入：收入其他。
            ("活期利息 HKD 12.30 已入賬",
             1230, "活期利息", .other, .income),
            ("定期利息 HKD 500.00 已入賬",
             50000, "定期利息", .other, .income),
            ("利息收入 HKD 88.00",
             8800, "利息收入", .other, .income),
            // 銀行回贈／開戶獎賞：收入其他，裸簡寫唔
            // 俾推廣判斷吞咗。
            ("銀行回贈 HKD 100.00 已入賬",
             10000, "銀行回贈", .other, .income),
            ("開戶獎賞 HKD 500.00 已入賬",
             50000, "開戶獎賞", .other, .income),
            ("開戶獎賞 HKD 500.00",
             50000, "開戶獎賞", .other, .income),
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
        // FPS商戶付款照跟商戶分類，唔俾銀行其他搶
        // 走；FPS收款照收入。
        switch BankMessageParser.parse("轉數快付款成功 HKD 45.00，商戶：茶餐廳") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .dining)
        }
        // CI 修復：收款人標籤唔係收款證據，轉數快付
        // 款俾茶餐廳係餐飲支出唔係收入。
        switch BankMessageParser.parse("轉數快付款 HKD 52.00，收款人：金華茶餐廳") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 5200)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "金華茶餐廳")
            XCTAssertEqual(parsed.category, .dining)
        }
        XCTAssertFalse(BankMessageParser.looksLikeIncome(
            "轉數快付款 HKD 52.00，收款人：金華茶餐廳"))
        switch BankMessageParser.parse("轉數快收款 HKD 500.00，付款人：陳大文") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.merchant, "陳大文")
        }
        // 收費明細同時寫結餘，入收費嗰筆，唔揀結餘。
        switch BankMessageParser.parse(
            "戶口月費 HKD 50.00 已扣賬，戶口結餘 HKD 25,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 5000)
            XCTAssertEqual(parsed.direction, .expense)
        }
    }

    // MARK: - 自動轉帳失敗／結餘通知：錢未郁唔入帳

    func testBankNoticesAndPromoIgnored() {
        let ignored = [
            "自動轉帳失敗 HKD 456.78，未能扣賬",
            "自動轉賬失敗通知 HKD 500.00",
            "結餘通知 HKD 25,000.00",
            "低結餘通知 HKD 800.00",
            "戶口結餘 HKD 25,000.00",
            "支票退票 HKD 5,000.00，請聯絡本行",
            "入票失敗 HKD 10,000.00",
            "轉數快轉帳失敗 HKD 300.00",
            "收費通知：戶口月費 HKD 50.00 將於下月收取",
            // 真推廣照忽略，獎賞字眼唔可以做免死金
            // 牌。
            "開戶獎賞高達 HKD 500.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 匯入：銀行分類預設建議其他

    func testCSVBankFeesCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,50.00,HKD,50.00,戶口月費,銀行,,,,,,,戶口月費
        2026-09-02 12:00,income,500.00,HKD,500.00,定期利息,銀行,,,,,,,定期利息
        2026-09-03 12:00,transfer,300.00,HKD,300.00,轉數快轉帳,銀行,,,,,,,轉數快轉帳
        2026-09-04 12:00,income,100.00,HKD,100.00,銀行回贈,銀行,,,,,,,銀行回贈
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 4)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .other, row.categoryName)
            // CI355：轉賬行 resolveCategory 固定
            // customName「轉賬」（ChingCSVImportTests
            // 既有慣例），非轉賬行先係空。
            XCTAssertEqual(resolved.customName,
                           row.direction == .transfer ? "轉賬" : "",
                           row.categoryName)
        }
        // 用戶已有自訂「銀行回贈」分類：照用自訂，
        // 唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "銀行回贈", icon: "🏦", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[3], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "銀行回贈")
    }

    // MARK: - 統計：利息回贈收入、收費支出、FPS轉賬唔計收支

    func testBankFeesStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(50000, "定期利息", .income, .other),
            txn(10000, "銀行回贈", .income, .other),
            txn(5000, "戶口月費", .expense, .other),
            txn(6800, "太興", .expense, .dining),
            txn(30000, "轉數快轉帳", .transfer, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 60000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 11800)
    }

    // MARK: - LocalAI：銀行收費／利息收入窄主題總額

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
                         status: TransactionStatus = .confirmed) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual, status: status,
            accountName: "銀行")
    }

    /// 合成帳本（「今日」2026-12-13）：今年銀行收
    /// 費戶口月費 50＋低結餘費 100＋電匯手續費
    /// 150＝300，3 筆；利息活期 20＋定期 500＋銀
    /// 行回贈 100＝620；待確認／未來日期唔計。
    func testLocalAIBankFeesTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "戶口月費",
                    amountMinor: 5000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "低結餘費",
                    amountMinor: 10000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "電匯手續費",
                    amountMinor: 15000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "活期利息",
                    amountMinor: 2000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "定期利息",
                    amountMinor: 50000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 9), merchant: "銀行回贈",
                    amountMinor: 10000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "戶口月費",
                    amountMinor: 9999900, direction: .expense,
                    category: .other, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "定期利息",
                    amountMinor: 9999900, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let fees = answer("今年銀行收費幾多？")
        XCTAssertTrue(fees.contains("HKD 300.00") && fees.contains("3 筆"),
                      "實際：\(fees)")
        XCTAssertTrue(answer("今年利息收入幾多？").contains("HKD 620.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年銀行收費幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much bank fees this year?")
                .contains("HKD 300.00"))
    }
}
