import XCTest
@testable import AutoLedgerHK

/// Round62 sweep 修 Round61：送月餅／月餅禮盒／
/// 送糭送粽／糭粽禮盒俾餐飲預檢（裸月餅／糭）
/// 搶走變餐飲（應社交）；CSV 缺節日複合分類名
/// 跌其他；LocalAI 送禮問法認唔到、花紅紅包俾
/// 社交支出主題搶走、節日食品／年貨退款問法俾
/// 開支主題搶走、月餅糭窄主題包埋送禮商戶。
final class Round62FestivalSweepTests: XCTestCase {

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

    // MARK: - 分類／parse：送禮複合詞社交、裸食品餐飲

    func testGiftCompoundsSocialNotDining() {
        let cases: [(String, ExpenseCategory)] = [
            ("送月餅", .social),
            ("月餅禮盒", .social),
            ("送糭", .social),
            ("送粽", .social),
            ("糭禮盒", .social),
            ("粽禮盒", .social),
            ("月餅", .dining),
            ("糭", .dining),
            ("粽", .dining),
            ("花紅紅包", .salary),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
        let parseCases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("送月餅 HKD 450.00", 45000, "送月餅", .social, .expense),
            ("月餅禮盒 HKD 450.00", 45000, "月餅禮盒", .social, .expense),
            ("送粽 HKD 200.00", 20000, "送粽", .social, .expense),
            ("粽禮盒 HKD 200.00", 20000, "粽禮盒", .social, .expense),
            ("粽 HKD 90.00", 9000, "粽", .dining, .expense),
            ("花紅紅包 HKD 1,000.00", 100000, "花紅紅包", .salary, .income),
            ("送糭退款 HKD 200.00", 20000, "送糭退款", .social, .income),
        ]
        for (message, amountMinor, merchant, category, direction) in parseCases {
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
        XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
            merchant: "送月餅", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "花紅紅包", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("花紅紅包"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "送糭 HKD 200.00 轉賬成功"))
    }

    // MARK: - CSV：Round61 缺嘅節日複合分類名

    func testCSVFestivalSweepCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,450.00,HKD,450.00,月餅禮盒,銀行,,,,,,,月餅禮盒
        2026-09-02 12:00,expense,200.00,HKD,200.00,粽禮盒,銀行,,,,,,,粽禮盒
        2026-09-03 12:00,income,1000.00,HKD,1000.00,花紅紅包,銀行,,,,,,,花紅紅包
        2026-09-04 12:00,expense,90.00,HKD,90.00,粽,銀行,,,,,,,粽
        2026-09-05 12:00,expense,800.00,HKD,800.00,辦年貨,銀行,,,,,,,辦年貨
        2026-09-06 12:00,expense,900.00,HKD,900.00,除夕大餐,銀行,,,,,,,除夕大餐
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        let expected: [ExpenseCategory] = [
            .social, .social, .salary, .dining, .supermarket, .dining
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI：送禮／花紅紅包／退款窄主題分開計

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

    func testLocalAIFestivalSweepTopics() {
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
            seedTxn(date(2026, 9, 20), merchant: "月餅",
                    amountMinor: 18000, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 9, 21), merchant: "送月餅",
                    amountMinor: 45000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 6, 10), merchant: "糭",
                    amountMinor: 9000, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 6, 11), merchant: "糭禮盒",
                    amountMinor: 20000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 7), merchant: "花紅紅包",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 9, 25), merchant: "月餅退款",
                    amountMinor: 26000, direction: .income,
                    category: .dining),
            seedTxn(date(2026, 1, 28), merchant: "年貨退款",
                    amountMinor: 31000, direction: .income,
                    category: .supermarket),
            seedTxn(date(2026, 2, 15), merchant: "賀年禮盒退款",
                    amountMinor: 38000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 10), merchant: "做冬",
                    amountMinor: 70000, direction: .expense,
                    category: .social),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 自己食月餅／糭唔包送禮商戶。
        XCTAssertTrue(answer("今年月餅幾多？").contains("HKD 180.00"),
                      answer("今年月餅幾多？"))
        XCTAssertTrue(answer("今年糭幾多？").contains("HKD 90.00"),
                      answer("今年糭幾多？"))
        // 送禮問法社交（以前跌總支出）。
        XCTAssertTrue(answer("今年送月餅幾多？").contains("HKD 450.00"),
                      answer("今年送月餅幾多？"))
        XCTAssertTrue(answer("今年糭禮盒幾多？").contains("HKD 200.00"),
                      answer("今年糭禮盒幾多？"))
        XCTAssertTrue(answer("今年做冬幾多？").contains("HKD 700.00"),
                      answer("今年做冬幾多？"))
        // 花紅紅包僱主薪金收入，唔係社交支出。
        XCTAssertTrue(answer("今年花紅紅包幾多？").contains("HKD 1,000.00"),
                      answer("今年花紅紅包幾多？"))
        // 退款問法收入，唔俾開支主題搶走。
        XCTAssertTrue(answer("今年月餅退款幾多？").contains("HKD 260.00"),
                      answer("今年月餅退款幾多？"))
        XCTAssertTrue(answer("今年年貨退款幾多？").contains("HKD 310.00"),
                      answer("今年年貨退款幾多？"))
        XCTAssertTrue(answer("今年賀年禮盒退款幾多？").contains("HKD 380.00"),
                      answer("今年賀年禮盒退款幾多？"))
    }
}
