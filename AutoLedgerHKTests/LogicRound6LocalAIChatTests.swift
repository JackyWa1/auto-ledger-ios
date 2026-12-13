import XCTest
@testable import AutoLedgerHK

/// Round6 continuous test-fix：Local AI／AI Chat 邏輯審計回歸。
///
/// 修咗嘅 bug（測試有對應回歸）：
/// (1) 尋日／今個星期／上個星期／今年／去年冇時間範圍，
///     一律跌入今個月總額（標籤同數字都錯，跨月仲漏數）。
/// (2) 商戶／戶口專問（「惠康使咗幾多」「信用卡使咗幾多」）
///     跌入今個月總額，答非所問。
/// (3) 通用結餘（「我戶口結餘幾多」）跌入今個月總額；
///     未知戶口結餘唔可以攞淨資產冒充。
/// (4) 隱藏結餘遮咗金額但百分比（升跌／預算／儲蓄率）照出。
/// (5) 預算 NaN／inf 令 Int() 溢出 crash；截尾同
///     BudgetCalculator 四捨五入差一仙。
/// (6) 公開用戶（未解鎖）無關問題跌入 Apple 一般模式／
///     今個月總額，而唔係拒絕；已解鎖不受影響。
/// (7) numbersMatch 唔睇負號、百分比同金額互換、中文數字
///     金額同全形數字繞過驗證。
/// (8) AI 分類建議：收入交易俾支出分類、否定句當建議；
///     商戶學習分類名含「|」寫入壞規則。
final class LogicRound6LocalAIChatTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    /// 2026-12-13 星期日中午。
    private var now: Date { date(2026, 12, 13) }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "currentLedger",
        "openingBalances", "exchangeRates", "monthlyBudgetHKD",
        "learnedMerchantMap", "customCategories", "recurringRules"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.hideBalances = false
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.currentLedger = "個人"
        FeatureStore.openingBalances = [:]
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.learnedMap = [:]
        UserDefaults.standard.removeObject(forKey: "exchangeRates")
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private func txn(
        _ createdAt: Date,
        amountMinor: Int = 10000,
        merchant: String = "測試商戶",
        category: ExpenseCategory = .other,
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .confirmed,
        accountName: String = "現金",
        trashed: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: category,
            fingerprint: UUID().uuidString,
            source: .manual,
            status: status,
            accountName: accountName
        )
        transaction.isTrashed = trashed
        return transaction
    }

    private func answer(_ question: String,
                        _ transactions: [LedgerTransaction],
                        now: Date? = nil) -> String {
        LocalAIAnswer.answer(question: question, transactions: transactions,
                             now: now ?? self.now)
    }

    // MARK: - 時間範圍

    func testYesterdayCrossesMonthBoundary() {
        // 12 月 1 日問尋日，要計 11 月 30 日，唔係 12 月總額。
        let transactions = [
            txn(date(2026, 11, 30), amountMinor: 4200),
            txn(date(2026, 12, 1), amountMinor: 9900),
            txn(date(2026, 11, 30), amountMinor: 7700, status: .pending),
            txn(date(2026, 11, 30), amountMinor: 8800, trashed: true)
        ]
        let result = answer("尋日使咗幾多？", transactions, now: date(2026, 12, 1))
        XCTAssertTrue(result.contains("尋日支出 HKD 42.00"), result)
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "尋日使咗幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "How much did I spend yesterday?"))
    }

    func testThisWeekMondayToSundayMatchesStatsWeek() {
        // 2026-12-09 星期三：本週一 12-07 至週日 12-13。
        // 週內未來（12-11）跟統計頁週粒度照計，下週一唔計，
        // 上週日唔計，待確認／垃圾桶唔計。
        let transactions = [
            txn(date(2026, 12, 7), amountMinor: 10000),
            txn(date(2026, 12, 11), amountMinor: 20000),
            txn(date(2026, 12, 6), amountMinor: 40000),
            txn(date(2026, 12, 14), amountMinor: 80000),
            txn(date(2026, 12, 8), amountMinor: 16000, status: .pending),
            txn(date(2026, 12, 8), amountMinor: 32000, trashed: true)
        ]
        let wednesday = date(2026, 12, 9)
        let result = answer("今個星期使咗幾多？", transactions, now: wednesday)
        XCTAssertTrue(result.contains("今個星期支出 HKD 300.00"), result)
        let lastWeek = answer("上個星期使咗幾多？", transactions, now: wednesday)
        XCTAssertTrue(lastWeek.contains("上個星期支出 HKD 400.00"), lastWeek)
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今個星期使咗幾多？"))
        FeatureStore.appLanguage = "en"
        let english = answer("How much did I spend this week?",
                             transactions, now: wednesday)
        XCTAssertTrue(english.contains("This week spending is HKD 300.00"), english)
    }

    func testThisYearCategoryExcludesFuturePendingTrashed() {
        let transactions = [
            txn(date(2026, 1, 10), amountMinor: 6800, category: .dining),
            txn(date(2026, 12, 5), amountMinor: 10000, category: .dining),
            txn(date(2026, 12, 20), amountMinor: 50000, category: .dining),
            txn(date(2026, 6, 1), amountMinor: 70000, category: .dining,
                status: .pending),
            txn(date(2026, 6, 2), amountMinor: 90000, category: .dining,
                trashed: true),
            txn(date(2025, 12, 31), amountMinor: 11000, category: .dining)
        ]
        let result = answer("今年餐飲使咗幾多？", transactions)
        XCTAssertTrue(result.contains("今年"), result)
        XCTAssertTrue(result.contains("HKD 168.00"), result)
        XCTAssertTrue(result.contains("2 筆"), result)
        let lastYear = answer("去年餐飲使咗幾多？", transactions)
        XCTAssertTrue(lastYear.contains("HKD 110.00"), lastYear)
    }

    func testEmptyDataPeriodAnswers() {
        XCTAssertTrue(answer("今個星期使咗幾多？", [])
            .contains("今個星期支出 HKD 0.00"))
        XCTAssertTrue(answer("尋日使咗幾多？", [])
            .contains("尋日支出 HKD 0.00"))
        XCTAssertTrue(answer("今年邊度使最多？", [])
            .contains("今年未有支出紀錄"))
    }

    // MARK: - 商戶／戶口專問

    func testMerchantSpecificSpending() {
        let transactions = [
            txn(date(2026, 12, 2), amountMinor: 26000, merchant: "惠康",
                category: .supermarket),
            txn(date(2026, 12, 9), amountMinor: 13000, merchant: "惠康",
                category: .supermarket),
            txn(date(2026, 12, 9), amountMinor: 99900, merchant: "其他店"),
            txn(date(2026, 12, 10), amountMinor: 50000, merchant: "惠康",
                status: .pending),
            txn(date(2026, 11, 20), amountMinor: 70000, merchant: "惠康")
        ]
        let result = answer("今個月喺惠康使咗幾多？", transactions)
        XCTAssertTrue(result.contains("「惠康」支出 HKD 390.00"), result)
        XCTAssertTrue(result.contains("2 筆"), result)
    }

    func testAccountSpecificSpending() {
        let transactions = [
            txn(date(2026, 12, 2), amountMinor: 20000, accountName: "信用卡"),
            txn(date(2026, 12, 9), amountMinor: 5000, accountName: "信用卡"),
            txn(date(2026, 12, 9), amountMinor: 99900, accountName: "現金"),
            txn(date(2026, 12, 10), amountMinor: 30000, direction: .transfer,
                accountName: "信用卡")
        ]
        let result = answer("今個月信用卡使咗幾多？", transactions)
        XCTAssertTrue(result.contains("用「信用卡」支出 HKD 250.00"), result)
        // 八達通增值係轉賬，唔好當八達通支出答。
        let topUp = answer("八達通增值幾多？", transactions)
        XCTAssertFalse(topUp.contains("用「八達通」支出"), topUp)
    }

    func testMerchantTotalInDisplayCurrency() {
        FeatureStore.displayCurrency = "JPY"
        let transactions = [
            txn(date(2026, 12, 2), amountMinor: 5200, merchant: "惠康")
        ]
        let result = answer("今個月喺惠康使咗幾多？", transactions)
        // HKD 52.00 ÷ 0.052 = JPY 1,000（零小數位）。
        XCTAssertTrue(result.contains("JPY 1,000"), result)
        XCTAssertFalse(result.contains("JPY 1,000.00"), result)
    }

    // MARK: - 通用／未知戶口結餘

    func testGenericAndUnknownAccountBalance() {
        FeatureStore.openingBalances = ["銀行": 100000, "信用卡": -30000]
        let generic = answer("我戶口結餘幾多？", [])
        XCTAssertTrue(generic.contains("總結餘（淨資產）係 HKD 700.00"), generic)
        XCTAssertTrue(generic.contains("負債 HKD 300.00"), generic)
        let unknown = answer("恒生結餘幾多？", [])
        XCTAssertTrue(unknown.contains("冇「恒生」呢個戶口"), unknown)
        XCTAssertFalse(unknown.contains("HKD 700.00"), unknown)
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "結餘幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "恒生結餘幾多？"))
        XCTAssertFalse(LocalAIAnswer.isLedgerQuestion(question: "今日天氣點？"))
    }

    // MARK: - 隱藏結餘百分比

    func testHideBalancesMasksPercents() {
        UserDefaults.standard.set(1000.0, forKey: "monthlyBudgetHKD")
        let transactions = [
            txn(date(2026, 11, 10), amountMinor: 10000),
            txn(date(2026, 12, 10), amountMinor: 15000),
            txn(date(2026, 12, 1), amountMinor: 20000, direction: .income,
                category: .salary)
        ]
        FeatureStore.hideBalances = true
        let budget = answer("預算用咗幾多？", transactions)
        XCTAssertTrue(budget.contains("****%"), budget)
        XCTAssertFalse(budget.contains("15.0%"), budget)
        let comparison = answer("同上個月比點？", transactions)
        XCTAssertTrue(comparison.contains("****%"), comparison)
        XCTAssertFalse(comparison.contains("50.0%"), comparison)
        let savings = answer("儲蓄率幾多？", transactions)
        XCTAssertTrue(savings.contains("****%"), savings)
        XCTAssertFalse(savings.contains("25.0%"), savings)
    }

    func testBudgetNaNAndInfinityDoNotCrash() {
        UserDefaults.standard.set(Double.nan, forKey: "monthlyBudgetHKD")
        XCTAssertTrue(answer("預算用咗幾多？", []).contains("未設定每月預算"))
        UserDefaults.standard.set(Double.infinity, forKey: "monthlyBudgetHKD")
        XCTAssertTrue(answer("預算用咗幾多？", []).contains("未設定每月預算"))
    }

    // MARK: - 公開用戶無關問題拒絕

    func testUnrelatedRejectionDecision() {
        // 未解鎖＋無關 = 拒絕（唔 call Gemini／Apple）。
        XCTAssertTrue(AIChatStore.shouldRejectUnrelated(
            geminiUnlocked: false, isLedger: false))
        // 未解鎖＋記帳 = 本機答。
        XCTAssertFalse(AIChatStore.shouldRejectUnrelated(
            geminiUnlocked: false, isLedger: true))
        // 已解鎖（Wong 本人）一般問題 unrestricted。
        XCTAssertFalse(AIChatStore.shouldRejectUnrelated(
            geminiUnlocked: true, isLedger: false))
        let text = AIChatStore.unrelatedRejectionText(languageCode: "zh-Hant")
        XCTAssertTrue(text.contains("只答帳目問題"), text)
    }

    // MARK: - numbersMatch

    func testNumbersMatchSignPercentChineseFullWidth() {
        // 負號唔可以繞過。
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "結餘 -500。", localAnswer: "結餘 HKD 500.00。"))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "結餘 -HKD 500.00。", localAnswer: "結餘 -HKD 500.00。"))
        // 百分比同金額唔可以互換。
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "支出 HKD 50.00。", localAnswer: "已用 50.0%。"))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "已用 50%。", localAnswer: "已用 50.0%。"))
        // 中文數字金額係作數；量詞唔受影響。
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "大約一千蚊。", localAnswer: "支出 HKD 900.00。"))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "每日少飲一杯，支出 HKD 900.00。",
            localAnswer: "支出 HKD 900.00。"))
        // 全形數字照驗。
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "支出 HKD ９９９。", localAnswer: "支出 HKD 900.00。"))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "支出 HKD ９００。", localAnswer: "支出 HKD 900.00。"))
    }

    // MARK: - AI 分類建議＋學習迴路

    func testParseSuggestionNegationAndExact() {
        XCTAssertEqual(AICategorySuggester.parseSuggestion("餐飲"), .dining)
        XCTAssertEqual(AICategorySuggester.parseSuggestion("餐飲。"), .dining)
        XCTAssertNil(AICategorySuggester.parseSuggestion("唔係餐飲"))
        XCTAssertNil(AICategorySuggester.parseSuggestion("非交通"))
        XCTAssertNil(AICategorySuggester.parseSuggestion("餐飲／交通"))
        XCTAssertNil(AICategorySuggester.parseSuggestion("未知"))
        XCTAssertNil(AICategorySuggester.parseSuggestion("薪金"))
    }

    func testLearnRejectsPipeInCategoryName() {
        FeatureStore.learn(merchant: "惠康", categoryRaw: "超市", accountName: "現金")
        XCTAssertEqual(FeatureStore.learned(for: "惠康")?.categoryRaw, "超市")
        // 分類名含「|」唔可以覆寫好地地嘅規則。
        FeatureStore.learn(merchant: "惠康", categoryRaw: "a|b", accountName: "銀行")
        XCTAssertEqual(FeatureStore.learned(for: "惠康")?.categoryRaw, "超市")
        XCTAssertEqual(FeatureStore.learned(for: "惠康")?.accountName, "現金")
    }
}
