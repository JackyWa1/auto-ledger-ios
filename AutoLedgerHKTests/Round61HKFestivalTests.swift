import XCTest
@testable import AutoLedgerHK

/// Round61：香港節日／利是（派利是社交支出、收
/// 利是社交收入、禮金人情社交、節日禮物禮盒送禮
/// 社交、月餅糭盆菜生日蛋糕聖誕大餐餐飲、年貨超
/// 市、生日飯冬至飯社交飯局、開工利是花紅利是僱
/// 主俾係薪金收入）。以前節日禮物／中秋禮盒／送
/// 糭／月餅／糭／年貨／生日飯／利是封全 repo 零
/// 命中跌其他，花紅利是更俾「利是」判社交支出
/// （方向反埋）。
final class Round61HKFestivalTests: XCTestCase {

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

    // MARK: - 分類：送禮社交、節日食品餐飲、年貨超市、僱主利是薪金

    func testFestivalCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("派利是", .social),
            ("收利是", .social),
            ("人情費", .social),
            ("節日禮物", .social),
            ("中秋禮盒", .social),
            ("端午禮盒", .social),
            ("賀年禮品", .social),
            ("送糭", .social),
            ("聖誕禮物", .social),
            ("交換禮物", .social),
            ("利是封", .social),
            ("生日飯", .social),
            ("冬至飯", .social),
            ("月餅", .dining),
            ("糭", .dining),
            ("盆菜", .dining),
            ("年糕", .dining),
            ("湯圓", .dining),
            ("生日蛋糕", .dining),
            ("聖誕大餐", .dining),
            ("年貨", .supermarket),
            ("賀年食品", .supermarket),
            ("開工利是", .salary),
            ("花紅利是", .salary),
            ("公司利是", .salary),
            ("老闆利是", .salary),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
        // 零售商戶買節日禮物照跟商戶，唔搶分類。
        XCTAssertEqual(BankMessageParser.category(
            merchant: "惠康", message: "惠康買節日禮物 HKD 300.00 已付款"),
            .supermarket)
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseIncomeAndTransferWording() {
        for merchant in ["節日禮物", "中秋禮盒", "生日飯",
                         "月餅", "糭", "年貨", "派利是"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["收利是", "開工利是", "花紅利是",
                         "節日禮物退款"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for title in ["收利是", "開工利是", "花紅利是",
                      "節日禮物退款", "月餅退款"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        for title in ["派利是", "節日禮物", "生日飯", "月餅"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 派利是／僱主利是「轉賬成功」係外部收支，
        // 唔係自己戶口轉賬。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "派利是 HKD 500.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "花紅利是 HKD 2,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "節日禮物", message: "節日禮物 HKD 300.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "花紅利是", message: "花紅利是 HKD 2,000.00"))
    }

    // MARK: - parse() 端到端

    func testParseFestivalEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 派利是支出社交、收利是收入社交。
            ("派利是 HKD 500.00", 50000, "派利是", .social, .expense),
            ("收利是 HKD 800.00 已入賬", 80000, "收利是", .social, .income),
            ("收紅包 HKD 100.00", 10000, "收紅包", .social, .income),
            ("人情費 HKD 1,000.00 轉賬成功",
             100000, "人情費", .social, .expense),
            // 節日送禮社交。
            ("節日禮物 HKD 300.00", 30000, "節日禮物", .social, .expense),
            ("中秋禮盒 HKD 450.00", 45000, "中秋禮盒", .social, .expense),
            ("賀年禮盒 HKD 380.00", 38000, "賀年禮盒", .social, .expense),
            ("送糭 HKD 200.00", 20000, "送糭", .social, .expense),
            ("聖誕禮物 HKD 250.00", 25000, "聖誕禮物", .social, .expense),
            ("交換禮物 HKD 150.00", 15000, "交換禮物", .social, .expense),
            ("利是封 HKD 60.00", 6000, "利是封", .social, .expense),
            // 生日飯／冬至飯社交飯局；生日蛋糕餐飲。
            ("生日飯 HKD 680.00", 68000, "生日飯", .social, .expense),
            ("冬至飯 HKD 700.00", 70000, "冬至飯", .social, .expense),
            ("生日蛋糕 HKD 320.00", 32000, "生日蛋糕", .dining, .expense),
            // 節日食品自己食餐飲、年貨超市。
            ("月餅 HKD 180.00", 18000, "月餅", .dining, .expense),
            ("糭 HKD 90.00", 9000, "糭", .dining, .expense),
            ("盆菜 HKD 1,200.00", 120000, "盆菜", .dining, .expense),
            ("聖誕大餐 HKD 900.00", 90000, "聖誕大餐", .dining, .expense),
            ("年貨 HKD 800.00", 80000, "年貨", .supermarket, .expense),
            // 僱主利是薪金收入，唔係派利是支出。
            ("開工利是 HKD 100.00", 10000, "開工利是", .salary, .income),
            ("花紅利是 HKD 2,000.00", 200000, "花紅利是", .salary, .income),
            ("公司利是 HKD 500.00 已入賬",
             50000, "公司利是", .salary, .income),
            // 退款跟返原分類收入。
            ("節日禮物退款 HKD 300.00",
             30000, "節日禮物退款", .social, .income),
            ("月餅退款 HKD 180.00", 18000, "月餅退款", .dining, .income),
            ("生日蛋糕退款 HKD 320.00",
             32000, "生日蛋糕退款", .dining, .income),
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

    // MARK: - 失敗／推廣：錢未郁唔入帳

    func testFestivalNoticesAndPromoIgnored() {
        let ignored = [
            "派利是失敗 HKD 500.00",
            "節日禮物高達 HKD 500.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 匯入：節日分類預設建議

    func testCSVFestivalCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,300.00,HKD,300.00,節日禮物,銀行,,,,,,,節日禮物
        2026-09-02 12:00,income,2000.00,HKD,2000.00,花紅利是,銀行,,,,,,,花紅利是
        2026-09-03 12:00,expense,180.00,HKD,180.00,月餅,銀行,,,,,,,月餅
        2026-09-04 12:00,expense,800.00,HKD,800.00,年貨,銀行,,,,,,,年貨
        2026-09-05 12:00,expense,680.00,HKD,680.00,生日飯,銀行,,,,,,,生日飯
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 5)
        let expected: [ExpenseCategory] = [
            .social, .salary, .dining, .supermarket, .social
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「節日禮物」分類：照用自訂。
        FeatureStore.customCategories = [
            CustomCategory(name: "節日禮物", icon: "🎁", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.customName, "節日禮物")
    }

    // MARK: - 統計：派利是送禮支出、收利是僱主利是收入分開計

    func testFestivalStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(50000, "派利是", .expense, .social),
            txn(30000, "節日禮物", .expense, .social),
            txn(80000, "收利是", .income, .social),
            txn(200000, "花紅利是", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 80000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 280000)
    }

    // MARK: - LocalAI：節日送禮／生日飯／僱主利是／月餅／年貨窄主題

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

    /// 合成帳本（「今日」2026-12-13）：派利是 500、
    /// 節日禮物 300、生日飯 680、收利是 800、開工
    /// 利是 100、花紅利是 2000、月餅 180、年貨
    /// 800；待確認唔計。
    func testLocalAIFestivalTopicTotals() {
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
            seedTxn(date(2026, 2, 10), merchant: "派利是",
                    amountMinor: 50000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 5), merchant: "節日禮物",
                    amountMinor: 30000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 6), merchant: "生日飯",
                    amountMinor: 68000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 2, 11), merchant: "收利是",
                    amountMinor: 80000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 2, 20), merchant: "開工利是",
                    amountMinor: 10000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 7), merchant: "花紅利是",
                    amountMinor: 200000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 9, 20), merchant: "月餅",
                    amountMinor: 18000, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 1, 25), merchant: "年貨",
                    amountMinor: 80000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 10), merchant: "節日禮物",
                    amountMinor: 9999900, direction: .expense,
                    category: .social, status: .pending),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        XCTAssertTrue(answer("今年節日禮物幾多？").contains("HKD 300.00"),
                      answer("今年節日禮物幾多？"))
        XCTAssertTrue(answer("今年生日飯幾多？").contains("HKD 680.00"),
                      answer("今年生日飯幾多？"))
        XCTAssertTrue(answer("今年派利是幾多？").contains("HKD 500.00"),
                      answer("今年派利是幾多？"))
        XCTAssertTrue(answer("今年收利是幾多？").contains("HKD 800.00"),
                      answer("今年收利是幾多？"))
        // 僱主利是薪金收入，同派／收利是社交分開；
        // 明講邊種只計嗰種。
        XCTAssertTrue(answer("今年開工利是幾多？").contains("HKD 100.00"),
                      answer("今年開工利是幾多？"))
        XCTAssertTrue(answer("今年花紅利是幾多？").contains("HKD 2,000.00"),
                      answer("今年花紅利是幾多？"))
        XCTAssertTrue(answer("今年月餅幾多？").contains("HKD 180.00"),
                      answer("今年月餅幾多？"))
        XCTAssertTrue(answer("今年年貨幾多？").contains("HKD 800.00"),
                      answer("今年年貨幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年節日禮物幾多？"))
    }
}
