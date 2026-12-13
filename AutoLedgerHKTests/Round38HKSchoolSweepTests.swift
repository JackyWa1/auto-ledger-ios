import XCTest
@testable import AutoLedgerHK

/// Round38 compile sweep 修 Round37：供應商收入守衛
/// （學校收到雜費／家教會費已入賬唔係家長支出，跟
/// 護老／外傭守衛一致）、「退回」退款寫法（學費退
/// 回／學校雜費退回以前判做支出商戶）、商戶簡寫複
/// 合詞（退回／獎學金／開學津貼／陸運會／模擬試／
/// 暑期課程／補習費）、雜費預算／學費報價／家教會
/// 費未繳／津貼申請中通知、LocalAI 家教會費退款／
/// 學校按金退回／開學津貼／暑期班問法路由、CSV 退
/// 回／訂飯費／書簿津貼等分類建議。
final class Round38HKSchoolSweepTests: XCTestCase {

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

    // MARK: - 供應商收入守衛／退回退款

    func testSupplierIncomeGuardAndReturnWording() {
        // 學校收到雜費／家教會費入賬係供應商收入，捷徑
        // fallback 唔可以當家長俾學校雜費支出；裸簡寫
        // 照舊唔係收入。
        XCTAssertTrue(BankMessageParser.looksLikeIncome("學校雜費已入賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("家教會費收到"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("學校雜費"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "學校收到雜費", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "學校雜費已入賬", message: ""))
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "學校雜費",
                message: "學校雜費 HKD 800.00 已入賬"),
            .education)
        // 「退回」寫法係退款收入，跟返教育，唔係支出商戶。
        XCTAssertTrue(BankMessageParser.looksLikeIncome("學費退回"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "學校雜費退回", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "學費退回", message: ""))
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "學費退回",
                message: "學費退回 HKD 1,000.00 已入賬"),
            .education)
    }

    // MARK: - parse() 商戶簡寫複合詞

    func testParseMerchantShorthandCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("學費退回 HKD 1,000.00 已入賬",
             100000, "學費退回", .education, .income),
            ("學校雜費退回 HKD 800.00 已入賬",
             80000, "學校雜費退回", .education, .income),
            ("家教會費退款 HKD 100.00 已入賬",
             10000, "家教會費退款", .education, .income),
            ("陸運會 HKD 100.00 已付款",
             10000, "陸運會", .education, .expense),
            ("模擬試 HKD 300.00 已付款",
             30000, "模擬試", .education, .expense),
            ("暑期課程 HKD 2,800.00 已付款",
             280000, "暑期課程", .education, .expense),
            ("補習費 HKD 1,500.00 已付款",
             150000, "補習費", .education, .expense),
            ("獎學金 HKD 5,000.00 已入賬",
             500000, "未知商戶", .salary, .income),
            ("開學津貼 HKD 1,000.00 已入賬",
             100000, "開學津貼", .salary, .income),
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

    // MARK: - 預算／報價／未繳／申請中／累計通知

    func testSchoolNoticeGapsIgnored() {
        let ignored = [
            "學校雜費預算 HKD 10,000.00",
            "學費報價 HKD 50,000.00",
            "家教會費未繳 HKD 100.00",
            "訂飯費未繳 HKD 600.00",
            "學生津貼申請中 HKD 2,500.00",
            "獎學金申請中 HKD 5,000.00",
            "累計學校雜費 HKD 8,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 分類建議補漏

    func testCSVSchoolSuggestionGaps() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,800.00,HKD,800.00,學校雜費退回,銀行,,,,,,,學校雜費退回
        2026-09-02 12:00,expense,600.00,HKD,600.00,訂飯費,銀行,,,,,,,訂飯費
        2026-09-03 12:00,income,2500.00,HKD,2500.00,書簿津貼,銀行,,,,,,,書簿津貼
        2026-09-04 12:00,income,10000.00,HKD,10000.00,學生資助,銀行,,,,,,,學生資助
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 4)
        let expected: [ExpenseCategory] = [
            .education, .education, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 問法路由補漏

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

    func testLocalAISchoolQuestionRouting() {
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
            seedTxn(date(2026, 12, 5), merchant: "學校雜費",
                    amountMinor: 80000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 6), merchant: "暑期班",
                    amountMinor: 280000, direction: .expense,
                    category: .education),
            // 補習社唔計入學校主題。
            seedTxn(date(2026, 12, 6), merchant: "補習社",
                    amountMinor: 180000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 7), merchant: "家教會費退款",
                    amountMinor: 10000, direction: .income,
                    category: .education),
            seedTxn(date(2026, 12, 8), merchant: "學校按金退回",
                    amountMinor: 2000000, direction: .income,
                    category: .education),
            // 搬屋按金退回唔計入學校退款主題。
            seedTxn(date(2026, 12, 8), merchant: "按金退回",
                    amountMinor: 3000000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 9), merchant: "開學津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 9), merchant: "學生津貼",
                    amountMinor: 250000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 學校退款總額 20,100（家教會費退款 100＋學校
        // 按金退回 20,000）；搬屋按金退回 30,000 唔計入。
        let refund = answer("今年家教會費退款幾多？")
        XCTAssertTrue(refund.contains("HKD 20,100.00"), "實際：\(refund)")
        XCTAssertTrue(answer("今年學校按金退回幾多？")
            .contains("HKD 20,100.00"))
        // 學生津貼主題總額 3,500（開學津貼 1,000＋學生
        // 津貼 2,500）；正職薪金唔計入。
        XCTAssertTrue(answer("今年開學津貼幾多？")
            .contains("HKD 3,500.00"))
        // 學校開支主題總額 3,600（雜費 800＋暑期班
        // 2,800）；補習社 1,800 唔計入。
        XCTAssertTrue(answer("今年暑期班幾多？")
            .contains("HKD 3,600.00"))
        XCTAssertTrue(answer("今年堂費幾多？")
            .contains("HKD 3,600.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "今年家教會費退款幾多？"))
    }
}
