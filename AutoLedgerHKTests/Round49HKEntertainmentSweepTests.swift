import XCTest
@testable import AutoLedgerHK

/// Round49 compile sweep 修 Round48：品牌工資／收
/// 入／佣金／獎金俾品牌字眼判做娛樂支出、娛樂回
/// 贈／戲飛課金退回判做支出、裸「周邊退款」分
/// 類跌返娛樂唔係購物、門票待繳未清逾期／退款
/// 待收／津貼待領提早入帳、CSV 回贈退回品牌全
/// 名商用工資建議缺失、LocalAI 娛樂回贈戲飛退
/// 回問法俾開支主題搶走、英皇戲院問法認唔到主
/// 題。靜態掃描：括號平衡、suggestedMap 冇重複
/// key、冇重複 test 名。
final class Round49HKEntertainmentSweepTests: XCTestCase {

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

    // MARK: - 工資／收入／佣金／獎金／補貼歸薪金，唔俾品牌搶走

    func testEntertainmentWagesAndVenueIncome() {
        for merchant in ["英皇戲院工資", "嘉禾工資",
                         "迪士尼工資", "海洋公園工資",
                         "主題公園工資", "戲院工資",
                         "演唱會工資", "售票員收入",
                         "戲院收入", "迪士尼收入",
                         "海洋公園收入", "演員收入",
                         "歌手收入", "表演者收入",
                         "售票員佣金", "演員佣金",
                         "售票員獎金", "演員獎金",
                         "娛樂補貼"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["戲院租金", "戲院人工",
                         "KTV租金", "KTV人工",
                         "機舖租金", "機舖人工"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 場館收到門票入賬照舊娛樂，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "英皇戲院", message: "門票已入賬"),
            .entertainment)
    }

    // MARK: - 回贈／退回複合詞係收入，跟返開支分類

    func testEntertainmentRebateAndReturnCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("娛樂回贈", .entertainment),
            ("戲飛回贈", .entertainment),
            ("演唱會回贈", .entertainment),
            ("門票回贈", .entertainment),
            ("戲院回贈", .entertainment),
            ("主題公園回贈", .entertainment),
            ("迪士尼回贈", .entertainment),
            ("課金回贈", .entertainment),
            ("Netflix回贈", .subscription),
            ("周邊回贈", .shopping),
            ("紀念品回贈", .shopping),
            ("戲飛退回", .entertainment),
            ("電影票退回", .entertainment),
            ("戲院退回", .entertainment),
            ("演唱會退回", .entertainment),
            ("門票退回", .entertainment),
            ("主題公園退回", .entertainment),
            ("迪士尼退回", .entertainment),
            ("海洋公園退回", .entertainment),
            ("KTV退回", .entertainment),
            ("課金退回", .entertainment),
            ("展覽退回", .entertainment),
            ("Netflix退回", .subscription),
            // 裸「周邊」跟返購物性質，唔跌返娛樂。
            ("周邊退款", .shopping),
            ("周邊退回", .shopping),
            ("紀念品退回", .shopping),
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

    // MARK: - parse() 商戶複合詞抽取＋方向

    func testParseEntertainmentSweepCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("英皇戲院工資 HKD 30,000.00 已入賬",
             3000000, "英皇戲院", .salary, .income),
            ("售票員收入 HKD 18,000.00 已入賬",
             1800000, "售票員收入", .salary, .income),
            ("娛樂回贈 HKD 50.00 已入賬",
             5000, "娛樂回贈", .entertainment, .income),
            ("戲飛回贈 HKD 30.00 已入賬",
             3000, "戲飛回贈", .entertainment, .income),
            ("戲飛退回 HKD 120.00 已入賬",
             12000, "戲飛退回", .entertainment, .income),
            ("演唱會退回 HKD 880.00 已入賬",
             88000, "演唱會退回", .entertainment, .income),
            ("Netflix退回 HKD 88.00 已入賬",
             8800, "Netflix", .subscription, .income),
            ("周邊退回 HKD 399.00 已入賬",
             39900, "周邊退回", .shopping, .income),
            ("娛樂補貼 HKD 1,000.00 已入賬",
             100000, "娛樂補貼", .salary, .income),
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

    // MARK: - 待繳／未清／逾期／待收／待領：錢未郁唔入帳

    func testEntertainmentNoticeGapsIgnored() {
        let ignored = [
            "門票待繳 HKD 880.00",
            "演唱會待繳 HKD 880.00",
            "戲飛待繳 HKD 120.00",
            "門票未清 HKD 880.00",
            "演唱會未清 HKD 880.00",
            "門票逾期 HKD 880.00",
            "演唱會逾期 HKD 880.00",
            "戲院退款待收 HKD 240.00",
            "演唱會退款待收 HKD 880.00",
            "門票退款待收 HKD 200.00",
            "娛樂津貼待領 HKD 500.00",
            "娛樂補貼待領 HKD 1,000.00",
            "課金預算 HKD 1,000.00",
            "主題公園預算 HKD 2,000.00",
            "累計演唱會開支 HKD 5,000.00",
            "累計課金開支 HKD 3,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／退回／品牌／商用／工資分類建議

    func testCSVEntertainmentSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,50.00,HKD,50.00,娛樂回贈,銀行,,,,,,,娛樂回贈
        2026-09-02 12:00,income,120.00,HKD,120.00,戲飛退回,銀行,,,,,,,戲飛退回
        2026-09-03 12:00,income,88.00,HKD,88.00,Netflix退回,銀行,,,,,,,Netflix退回
        2026-09-04 12:00,income,399.00,HKD,399.00,周邊退回,銀行,,,,,,,周邊退回
        2026-09-05 12:00,expense,240.00,HKD,240.00,英皇戲院,銀行,,,,,,,英皇戲院
        2026-09-06 12:00,expense,30000.00,HKD,30000.00,KTV租金,銀行,,,,,,,KTV租金
        2026-09-07 12:00,income,30000.00,HKD,30000.00,英皇戲院工資,銀行,,,,,,,英皇戲院工資
        2026-09-08 12:00,income,1000.00,HKD,1000.00,娛樂補貼,銀行,,,,,,,娛樂補貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .entertainment, .entertainment, .subscription,
            .shopping, .entertainment, .misc,
            .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 回贈／退回／英皇戲院問法唔俾開支主題搶走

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

    func testLocalAIEntertainmentSweepRouting() {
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
            txn("英皇戲院", 20000, .expense, .entertainment),
            txn("嘉禾院線", 30000, .expense, .entertainment),
            txn("娛樂回贈", 5000, .income, .entertainment),
            txn("戲飛退回", 3000, .income, .entertainment),
            txn("演唱會退款", 2000, .income, .entertainment),
            txn("英皇戲院工資", 3000000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 娛樂退款主題總額 50＋30＋20＝100，唔係開支。
        XCTAssertTrue(answer("今年娛樂回贈幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年娛樂回贈幾多？"))")
        XCTAssertTrue(answer("今年戲飛退回幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年戲飛退回幾多？"))")
        XCTAssertTrue(answer("今年演唱會退款幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年演唱會退款幾多？"))")
        // 英皇戲院問法認到戲院主題：英皇 200＋嘉禾 300。
        XCTAssertTrue(answer("今年英皇戲院幾多？").contains("HKD 500.00"),
                      "實際：\(answer("今年英皇戲院幾多？"))")
        // 英皇戲院工資問法唔俾娛樂開支主題搶走答 500。
        XCTAssertFalse(answer("今年英皇戲院工資幾多？").contains("HKD 500.00"),
                       "實際：\(answer("今年英皇戲院工資幾多？"))")
    }
}
