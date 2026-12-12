import XCTest
@testable import AutoLedgerHK

/// Round39 compile sweep 修 Round38：供應商裸「入賬」
/// 守衛（殯儀費入賬／帛金入賬／學校雜費入賬以前判做
/// 俾出去嘅支出）、商戶簡寫複合詞（靈位／花圈／火葬
/// 費退款退回、收帛金、守夜出殯、長生店、殮葬津貼
/// 補助）、龕位墓地花圈喪宴預算報價未繳待繳／殮葬補
/// 助恩恤金申請中／累計帛金通知、LocalAI 花圈喪宴帛
/// 金開支／骨灰龕退回／殮葬津貼問法路由、CSV 花圈費
/// 靈位年費墓地管理費等分類建議。
final class Round39HKFuneralSweepTests: XCTestCase {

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

    // MARK: - 供應商裸「入賬」守衛

    func testSupplierBareCreditedGuard() {
        // 裸「入賬／入帳／到賬」係供應商／家屬收入，捷
        // 徑 fallback 唔可以當俾出去嘅支出；裸簡寫照舊
        // 唔係收入。
        XCTAssertTrue(BankMessageParser.looksLikeIncome("殯儀費入賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("帛金入帳"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("龕位費到賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("學校雜費入賬"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("殯儀費"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "殯儀費入賬", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "帛金入賬", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "學校雜費入賬", message: ""))
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "殯儀費",
                message: "殯儀費 HKD 30,000.00 入賬"),
            .social)
        // 帛金退款／退回係收入，跟返社交，唔係支出商戶。
        XCTAssertTrue(BankMessageParser.looksLikeIncome("帛金退回"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "帛金退回", message: ""))
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "帛金退回",
                message: "帛金退回 HKD 500.00 已入賬"),
            .social)
    }

    // MARK: - parse() 商戶簡寫複合詞

    func testParseMerchantShorthandCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("殯儀費 HKD 30,000.00 入賬",
             3000000, "殯儀費", .social, .income),
            ("帛金 HKD 500.00 入賬",
             50000, "帛金", .social, .income),
            ("學校雜費 HKD 800.00 入賬",
             80000, "學校雜費", .education, .income),
            ("靈位退款 HKD 1,000.00 已入賬",
             100000, "靈位退款", .social, .income),
            ("花圈退回 HKD 800.00 已入賬",
             80000, "花圈退回", .social, .income),
            ("火葬費退款 HKD 2,000.00 已入賬",
             200000, "火葬費退款", .social, .income),
            ("收帛金 HKD 500.00 已入賬",
             50000, "收帛金", .social, .income),
            ("帛金退回 HKD 500.00 已入賬",
             50000, "帛金退回", .social, .income),
            ("守夜費 HKD 3,000.00 已付款",
             300000, "守夜費", .social, .expense),
            ("出殯費 HKD 5,000.00 已付款",
             500000, "出殯費", .social, .expense),
            ("長生店 HKD 20,000.00 已付款",
             2000000, "長生店", .social, .expense),
            ("棺木 HKD 8,000.00 已付款",
             800000, "棺木", .social, .expense),
            ("殮葬津貼 HKD 16,000.00 已入賬",
             1600000, "殮葬津貼", .salary, .income),
            ("喪葬補助 HKD 1,000.00 已入賬",
             100000, "喪葬補助", .salary, .income),
            ("喪假薪酬 HKD 2,000.00 已入賬",
             200000, "喪假薪酬", .salary, .income),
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

    // MARK: - 預算／報價／未繳待繳／申請中／累計通知

    func testFuneralNoticeGapsIgnored() {
        let ignored = [
            "龕位費預算 HKD 30,000.00",
            "墓地報價 HKD 100,000.00",
            "喪宴預算 HKD 12,000.00",
            "花圈報價 HKD 800.00",
            "龕位費未付 HKD 30,000.00",
            "喪宴未繳 HKD 12,000.00",
            "殯儀費待繳 HKD 30,000.00",
            "殮葬補助申請中 HKD 16,000.00",
            "恩恤金申請中 HKD 10,000.00",
            "撫恤金申請中 HKD 10,000.00",
            "累計帛金 HKD 5,000.00",
            "累計龕位費 HKD 60,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 分類建議補漏

    func testCSVFuneralSuggestionGaps() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,800.00,HKD,800.00,花圈費,銀行,,,,,,,花圈費
        2026-09-02 12:00,expense,2000.00,HKD,2000.00,靈位年費,銀行,,,,,,,靈位年費
        2026-09-03 12:00,expense,2000.00,HKD,2000.00,墓地管理費,銀行,,,,,,,墓地管理費
        2026-09-04 12:00,expense,140.00,HKD,140.00,死亡登記費,銀行,,,,,,,死亡登記費
        2026-09-05 12:00,income,2000.00,HKD,2000.00,骨灰龕退回,銀行,,,,,,,骨灰龕退回
        2026-09-06 12:00,income,16000.00,HKD,16000.00,殮葬津貼,銀行,,,,,,,殮葬津貼
        2026-09-07 12:00,income,2000.00,HKD,2000.00,喪假薪酬,銀行,,,,,,,喪假薪酬
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        let expected: [ExpenseCategory] = [
            .social, .social, .social, .social, .social,
            .salary, .salary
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

    func testLocalAIFuneralQuestionRouting() {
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
            seedTxn(date(2026, 12, 5), merchant: "殯儀費",
                    amountMinor: 3000000, direction: .expense,
                    category: .social),
            // 喪宴商戶以前唔計入喪禮主題。
            seedTxn(date(2026, 12, 6), merchant: "喪宴",
                    amountMinor: 1200000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 6), merchant: "花圈費",
                    amountMinor: 80000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 7), merchant: "帛金",
                    amountMinor: 50000, direction: .expense,
                    category: .social),
            // 人情唔計入喪禮主題。
            seedTxn(date(2026, 12, 7), merchant: "人情",
                    amountMinor: 100000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 8), merchant: "收到帛金",
                    amountMinor: 500000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 8), merchant: "骨灰龕退回",
                    amountMinor: 200000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 9), merchant: "帛金退回",
                    amountMinor: 50000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 9), merchant: "殮葬津貼",
                    amountMinor: 1600000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 10), merchant: "喪葬補助",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 喪禮開支主題總額 43,300（殯儀費 30,000＋喪宴
        // 12,000＋花圈費 800＋帛金 500）；人情唔計入。
        XCTAssertTrue(answer("今年花圈幾多？")
            .contains("HKD 43,300.00"))
        XCTAssertTrue(answer("今年喪宴幾多？")
            .contains("HKD 43,300.00"))
        XCTAssertTrue(answer("今年帛金開支幾多？")
            .contains("HKD 43,300.00"))
        // 收到帛金主題總額 7,500（收到帛金 5,000＋骨灰
        // 龕退回 2,000＋帛金退回 500）。
        XCTAssertTrue(answer("今年骨灰龕退回幾多？")
            .contains("HKD 7,500.00"))
        XCTAssertTrue(answer("今年帛金退回幾多？")
            .contains("HKD 7,500.00"))
        // 殮葬費津貼主題總額 17,000（殮葬津貼 16,000＋
        // 喪葬補助 1,000）；正職薪金唔計入。
        XCTAssertTrue(answer("今年殮葬津貼幾多？")
            .contains("HKD 17,000.00"))
        XCTAssertTrue(answer("今年喪葬補助幾多？")
            .contains("HKD 17,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "今年花圈幾多？"))
    }
}
