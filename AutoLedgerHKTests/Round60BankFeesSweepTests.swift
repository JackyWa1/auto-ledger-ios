import XCTest
@testable import AutoLedgerHK

/// Round60 compile sweep 修 Round59：銀行收費／
/// FPS回贈退款係收入唔係支出／轉賬、貸款利息分
/// 期付款回贈係收入、出糧戶口獎賞 welcome bonus
/// 係銀行錢歸其他唔俾出糧 bonus 薪金字眼搶、戶
/// 口月費津貼係僱主錢歸薪金、花紅入票佣金 FPS
/// 係出糧歸薪金、收租 FPS 歸家居、還卡數 FPS
/// 係銀行→信用卡轉賬；CSV／LocalAI 配對補返銀
/// 行手續費定期存款利息迎新獎賞等複合詞。
final class Round60BankFeesSweepTests: XCTestCase {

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

    func testBankFeesConflictCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("出糧戶口獎賞", .other),
            ("welcome bonus", .other),
            ("account opening bonus", .other),
            ("戶口月費回贈", .other),
            ("貸款利息回贈", .other),
            ("戶口月費津貼", .salary),
            ("銀行手續費津貼", .salary),
            ("花紅入票", .salary),
            ("佣金轉數快轉帳", .salary),
            ("戶口月費", .other),
            ("定期利息", .other),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
    }

    func testKnownExpenseAndLooksLikeIncome() {
        for merchant in ["戶口月費回贈", "電匯手續費回贈",
                         "出糧戶口獎賞", "戶口月費津貼"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
            merchant: "戶口月費", message: ""))
        for title in ["戶口月費回贈", "電匯手續費回贈",
                      "貸款利息回贈", "出糧戶口獎賞",
                      "轉數快轉帳回贈"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        for title in ["戶口月費", "轉數快轉帳"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        let repayment = BankMessageParser.transferAccounts(
            merchant: "還卡數轉數快轉帳",
            message: "還卡數轉數快轉帳 HKD 3,000.00")
        XCTAssertEqual(repayment?.source, "銀行")
        XCTAssertEqual(repayment?.destination, "信用卡")
    }

    func testParseBankFeesConflicts() {
        let cases: [(String, Int, ExpenseCategory, TransactionDirection)] = [
            ("戶口月費回贈 HKD 50.00 已入賬",
             5000, .other, .income),
            ("電匯手續費回贈 HKD 30.00 已入賬",
             3000, .other, .income),
            ("轉數快轉帳回贈 HKD 20.00 已入賬",
             2000, .other, .income),
            // 明講已付款賺回贈：金額係俾出去嗰筆，
            // 照舊收費支出。
            ("戶口月費回贈積分已付款 HKD 50.00",
             5000, .other, .expense),
            ("貸款利息回贈 HKD 100.00 已入賬",
             10000, .other, .income),
            ("分期付款回贈 HKD 100.00 已入賬",
             10000, .other, .income),
            ("出糧戶口獎賞 HKD 500.00 已入賬",
             50000, .other, .income),
            ("welcome bonus HKD 500.00 credited",
             50000, .other, .income),
            ("戶口月費津貼 HKD 50.00 已入賬",
             5000, .salary, .income),
            ("花紅入票 HKD 5,000.00 已入賬",
             500000, .salary, .income),
            ("佣金轉數快轉帳 HKD 3,000.00 已入賬",
             300000, .salary, .income),
            ("收租轉數快轉帳 HKD 8,000.00 已入賬",
             800000, .home, .income),
            ("還卡數轉數快轉帳 HKD 3,000.00",
             300000, .other, .transfer),
            ("戶口月費 HKD 50.00 已扣賬",
             5000, .other, .expense),
        ]
        for (message, amountMinor, category, direction) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, direction, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
    }

    func testCSVBankFeesSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,80.00,HKD,80.00,銀行手續費,銀行,,,,,,,銀行手續費
        2026-09-02 12:00,income,500.00,HKD,500.00,定期存款利息,銀行,,,,,,,定期存款利息
        2026-09-03 12:00,income,300.00,HKD,300.00,迎新獎賞,銀行,,,,,,,迎新獎賞
        2026-09-04 12:00,income,500.00,HKD,500.00,出糧戶口獎賞,銀行,,,,,,,出糧戶口獎賞
        2026-09-05 12:00,income,50.00,HKD,50.00,戶口月費回贈,銀行,,,,,,,戶口月費回贈
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 5)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .other, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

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
                         category: ExpenseCategory) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual,
            accountName: "銀行")
    }

    /// 合成帳本（「今日」2026-12-13）：銀行收費戶
    /// 口月費 50＋銀行手續費 80＋轉賬手續費 20＝
    /// 150，3 筆；利息回贈定期存款利息 500＋迎新
    /// 獎賞 300＋welcome bonus 200＝1,000；花紅
    /// 1,000 唔包 welcome bonus。
    func testLocalAIBankFeesSweepTotals() {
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
            seedTxn(date(2026, 12, 1), merchant: "戶口月費",
                    amountMinor: 5000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 2), merchant: "銀行手續費",
                    amountMinor: 8000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 3), merchant: "轉賬手續費",
                    amountMinor: 2000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 4), merchant: "定期存款利息",
                    amountMinor: 50000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "迎新獎賞",
                    amountMinor: 30000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "welcome bonus",
                    amountMinor: 20000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "花紅",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let fees = answer("今年銀行收費幾多？")
        XCTAssertTrue(fees.contains("HKD 150.00") && fees.contains("3 筆"),
                      "實際：\(fees)")
        let interest = answer("今年利息收入幾多？")
        XCTAssertTrue(interest.contains("HKD 1,000.00"),
                      "實際：\(interest)")
        let welcome = answer("今年 welcome bonus 幾多？")
        XCTAssertTrue(welcome.contains("HKD 200.00"),
                      "實際：\(welcome)")
        let bonus = answer("今年花紅幾多？")
        XCTAssertTrue(bonus.contains("HKD 1,000.00"),
                      "實際：\(bonus)")
    }
}
