import XCTest
@testable import AutoLedgerHK

/// Round37 compile sweep 修 Round36：供應商收入守衛
/// （姐姐／僱傭中心收到月薪／中介費入賬唔係自己支出，
/// 跟護老／移民守衛一致）、「退回」退款寫法、商戶簡寫
/// 複合詞（工資／遣散費／鐘點清潔／緬傭）、月薪預算／
/// 保險報價未繳通知、LocalAI 家傭退款／外傭簽證費／
/// 菲傭問法路由、CSV 泰傭緬傭等分類建議。
final class Round37HKDomesticHelperSweepTests: XCTestCase {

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
        // 收到月薪／中介費入賬係供應商收入，捷徑 fallback
        // 唔可以當自己俾外傭費支出；裸簡寫照舊唔係收入。
        XCTAssertTrue(BankMessageParser.looksLikeIncome("外傭月薪已入賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("僱傭中心收到中介費"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("外傭月薪"))
        // 「退回」寫法係退款收入，跟返家居，唔係支出商戶。
        XCTAssertTrue(BankMessageParser.looksLikeIncome("外傭機票退回"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "外傭中介費退回", message: ""))
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "外傭中介費退回",
                message: "外傭中介費退回 HKD 5,000.00 已入賬"),
            .home)
        XCTAssertEqual(
            BankMessageParser.category(merchant: "鐘點清潔", message: ""),
            .home)
    }

    // MARK: - parse() 商戶簡寫複合詞

    func testParseMerchantShorthandCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("外傭工資 HKD 5,000.00 已付款",
             500000, "外傭工資", .home, .expense),
            ("外傭遣散費 HKD 20,000.00 已付款",
             2000000, "外傭遣散費", .home, .expense),
            ("鐘點清潔 HKD 600.00 已付款",
             60000, "鐘點清潔", .home, .expense),
            ("緬傭 HKD 5,000.00",
             500000, "緬傭", .home, .expense),
            ("外傭中介費退回 HKD 5,000.00 已入賬",
             500000, "外傭中介費退回", .home, .income),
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

    // MARK: - 預算／報價／未繳／累計通知

    func testDomesticHelperNoticeGapsIgnored() {
        let ignored = [
            "外傭月薪預算 HKD 60,000.00",
            "外傭保險報價 HKD 900.00",
            "外傭保險費未繳 HKD 800.00",
            "累計外傭月薪 HKD 60,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 分類建議補漏

    func testCSVDomesticHelperSuggestionGaps() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,5000.00,HKD,5000.00,泰傭,銀行,,,,,,,泰傭月薪
        2026-12-02 12:00,expense,1200.00,HKD,1200.00,家傭膳食津貼,銀行,,,,,,,家傭膳食津貼
        2026-12-03 12:00,income,800.00,HKD,800.00,外傭保險退款,銀行,,,,,,,外傭保險退款
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 3)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .home, row.categoryName)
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

    func testLocalAIDomesticHelperQuestionRouting() {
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
            seedTxn(date(2026, 12, 5), merchant: "外傭簽證費",
                    amountMinor: 23000, direction: .expense,
                    category: .home),
            // 自己簽證費唔計入外傭簽證費主題。
            seedTxn(date(2026, 12, 5), merchant: "簽證費",
                    amountMinor: 1500000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 7), merchant: "家傭中介費退款",
                    amountMinor: 400000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 6), merchant: "菲傭月薪",
                    amountMinor: 500000, direction: .expense,
                    category: .home),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 外傭主題總額 5,230（簽證費 230＋菲傭月薪
        // 5,000）；自己簽證費 15,000 唔計入，唔俾移民
        // 主題搶走變 15,230。
        let visa = answer("今年外傭簽證費幾多？")
        XCTAssertTrue(visa.contains("HKD 5,230.00"), "實際：\(visa)")
        XCTAssertTrue(answer("今年家傭中介費退款幾多？")
            .contains("HKD 4,000.00"))
        XCTAssertTrue(answer("今年菲傭開支幾多？")
            .contains("HKD 5,230.00"))
    }
}
