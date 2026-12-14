import XCTest
@testable import AutoLedgerHK

/// Round54 compile sweep 修 Round53：教育培訓講
/// 師教師工資佣金獎金／培訓機構獎金俾教育字眼
/// 判做教育支出、網課教材講座進修回贈
/// looksLikeIncome 認唔到、買網課明講已付款賺
/// 回贈俾回贈詞判做收入、網課教材講座待繳未清
/// 逾期／預算累計／教育津貼申請中提早入帳、CSV
/// 回贈工資佣金建議缺失、LocalAI 網課回贈問法
/// 俾教育開支主題搶走、教育工資問法認唔到排
/// 除、裸「網課回贈」抽唔到成個商戶。靜態掃
/// 描：括號平衡、suggestedMap 冇重複 key、冇
/// 重複 test 名。
final class Round54HKEducationSweepTests: XCTestCase {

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

    // MARK: - 工資／佣金／獎金歸薪金，唔俾教育搶走

    func testEducationWagesAndRoleIncome() {
        for merchant in ["教育工資", "教育佣金",
                         "教育獎金", "培訓工資",
                         "培訓佣金", "培訓獎金",
                         "講師佣金", "講師獎金",
                         "教師工資", "教師佣金",
                         "教師獎金", "培訓機構佣金",
                         "培訓機構獎金", "補習中心收入",
                         "課程佣金", "課程獎金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["培訓中心租金", "教育中心租金",
                         "補習中心租金", "企業培訓費"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 培訓中心收到課程費入賬照舊教育，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "課程費", message: "課程費 HKD 680.00 已入賬"),
            .education)
        // 講師收入照舊薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "講師收入", message: ""),
            .salary)
    }

    // MARK: - 回贈複合詞係收入，跟返教育分類

    func testEducationRebateCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("網課回贈", .education),
            ("教材回贈", .education),
            ("講座回贈", .education),
            ("研討會回贈", .education),
            ("進修回贈", .education),
            ("學費回贈", .education),
            ("課程回贈", .education),
            ("培訓回贈", .education),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
    }

    // MARK: - 明講已付款賺回贈係支出，唔係收入

    func testEducationPaidEarnRebateIsExpense() {
        switch BankMessageParser.parse("網課 HKD 680.00 已付款賺回贈") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 68000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "網課")
            XCTAssertEqual(parsed.category, .education)
        }
        // 裸回贈簡寫抽成個商戶，方向收入。
        switch BankMessageParser.parse("網課回贈 HKD 100.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 10000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.merchant, "網課回贈")
            XCTAssertEqual(parsed.category, .education)
        }
    }

    // MARK: - 待繳／預算／津貼申請中：錢未郁唔入帳

    func testEducationSweepNoticesIgnored() {
        let ignored = [
            "網課待繳 HKD 680.00",
            "教材待繳 HKD 288.00",
            "講座待繳 HKD 380.00",
            "培訓未清 HKD 3,000.00",
            "網課預算 HKD 5,000.00",
            "教材預算 HKD 1,000.00",
            "累計網課開支 HKD 8,000.00",
            "教育津貼申請中 HKD 1,000.00",
            "培訓津貼申請中 HKD 2,000.00",
            "待收培訓津貼 HKD 2,000.00",
            "教育補貼待領 HKD 1,000.00",
            "進修津貼待領 HKD 1,000.00",
            "網課退款待收 HKD 680.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／工資佣金分類建議

    func testCSVEducationSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,100.00,HKD,100.00,網課回贈,銀行,,,,,,,網課回贈
        2026-09-02 12:00,income,380.00,HKD,380.00,課程回贈,銀行,,,,,,,課程回贈
        2026-09-03 12:00,income,200.00,HKD,200.00,教材回贈,銀行,,,,,,,教材回贈
        2026-09-04 12:00,income,25000.00,HKD,25000.00,教育工資,銀行,,,,,,,教育工資
        2026-09-05 12:00,income,5000.00,HKD,5000.00,講師佣金,銀行,,,,,,,講師佣金
        2026-09-06 12:00,income,3000.00,HKD,3000.00,培訓獎金,銀行,,,,,,,培訓獎金
        2026-09-07 12:00,income,18000.00,HKD,18000.00,教師工資,銀行,,,,,,,教師工資
        2026-09-08 12:00,expense,8000.00,HKD,8000.00,培訓中心租金,銀行,,,,,,,培訓中心租金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .education, .education, .education,
            .salary, .salary, .salary, .salary,
            .misc
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 回贈／教育工資問法唔俾開支主題搶走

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

    func testLocalAIEducationSweepRouting() {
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
        func txn(_ merchant: String, _ amountMinor: Int,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 5), amountMinor: amountMinor,
                currencyCode: "HKD", direction: direction,
                merchant: merchant, category: category,
                fingerprint: UUID().uuidString, source: .manual,
                status: .confirmed, accountName: "銀行", note: "")
        }
        let transactions = [
            txn("網課", 68000, .expense, .education),
            txn("培訓費", 300000, .expense, .education),
            txn("課程退款", 68000, .income, .education),
            txn("網課回贈", 10000, .income, .education),
            txn("教材回贈", 5000, .income, .education),
            txn("教育工資", 2500000, .income, .salary),
            txn("講師佣金", 500000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 課程退款主題總額 680＋100＋50＝830，唔係
        // 教育開支 3,680。
        XCTAssertTrue(answer("今年網課回贈幾多？").contains("HKD 830.00"),
                      "實際：\(answer("今年網課回贈幾多？"))")
        XCTAssertTrue(answer("今年教材回贈幾多？").contains("HKD 830.00"),
                      "實際：\(answer("今年教材回贈幾多？"))")
        // 教育工資／講師佣金問法唔俾教育開支主題搶
        // 走答 3,680。
        XCTAssertFalse(answer("今年教育工資幾多？").contains("HKD 3,680.00"),
                       "實際：\(answer("今年教育工資幾多？"))")
        XCTAssertFalse(answer("今年講師佣金幾多？").contains("HKD 3,680.00"),
                       "實際：\(answer("今年講師佣金幾多？"))")
    }
}
