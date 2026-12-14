import XCTest
@testable import AutoLedgerHK

/// Overnight round45 stats/forecast/budget fuzz3 回歸測試。
/// 主線：預測唔再將定期每月等值成份加落今月已支雙重計算，
/// 改計今個月仲未到期嘅定期全額（支出＋收入）；分類預算
/// key／每週慳錢分類按身份合併；全退款週冇 top 分類。
final class OvernightRound45StatsForecastBudgetFuzzTests: XCTestCase {

    private var savedLanguage: Any?
    private var savedCurrency: Any?
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        return calendar
    }

    override func setUp() {
        super.setUp()
        savedLanguage = UserDefaults.standard.object(forKey: "appLanguage")
        savedCurrency = UserDefaults.standard.object(forKey: "displayCurrency")
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        if let savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: "appLanguage")
        } else {
            UserDefaults.standard.removeObject(forKey: "appLanguage")
        }
        if let savedCurrency {
            UserDefaults.standard.set(savedCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
    }

    private func rule(
        _ merchant: String, _ amountMinor: Int,
        frequency: String = "monthly",
        nextDate: Date? = nil,
        dayOfMonth: Int = 1,
        lastGeneratedMonth: String = "",
        direction: String = "expense",
        enabled: Bool = true
    ) -> RecurringRule {
        var rule = RecurringRule(
            merchant: merchant, amountMinor: amountMinor,
            dayOfMonth: dayOfMonth)
        rule.frequencyRaw = frequency
        rule.nextDate = nextDate
        rule.lastGeneratedMonth = lastGeneratedMonth
        rule.directionRaw = direction
        rule.enabled = enabled
        return rule
    }

    private func remaining(
        _ rules: [RecurringRule],
        direction: TransactionDirection = .expense,
        reference: Date? = nil
    ) -> Int {
        SubscriptionDueDate.remainingThisMonthMinor(
            rules: rules, direction: direction,
            referenceDate: reference ?? date(2026, 12, 15),
            calendar: calendar)
    }

    // MARK: - 定期未扣（現金流口徑）

    func testRemainingMonthlyDueLaterThisMonthCountsOnce() {
        // 12 月 20 號到期：今個月未扣一期全額。
        XCTAssertEqual(remaining([
            rule("Netflix", 7800, nextDate: date(2026, 12, 20))
        ]), 7800)
        // 今期已到期（nextDate 停喺 12 月 1 號未更新）：
        // 下次到期滾去 1 月，今個月未扣 0，唔雙計已扣嗰期。
        XCTAssertEqual(remaining([
            rule("Netflix", 7800, nextDate: date(2026, 12, 1))
        ]), 0)
        // 今日到期又未產生（nextDate 仲係今日）：計入未扣。
        XCTAssertEqual(remaining([
            rule("Netflix", 7800, nextDate: date(2026, 12, 15))
        ]), 7800)
        // 下個月先到期：0。
        XCTAssertEqual(remaining([
            rule("Netflix", 7800, nextDate: date(2027, 1, 20))
        ]), 0)
    }

    func testRemainingYearlyFullAmountOnlyInDueMonth() {
        // 年費今個月到期計全額，唔攤分；唔到期月份計 0。
        XCTAssertEqual(remaining([
            rule("年費保險", 120000, frequency: "yearly",
                 nextDate: date(2026, 12, 20))
        ]), 120000)
        XCTAssertEqual(remaining([
            rule("年費保險", 120000, frequency: "yearly",
                 nextDate: date(2027, 1, 20))
        ]), 0)
    }

    func testRemainingWeeklyAndDailyCountEveryOccurrence() {
        // 週費 12/16、23、30 三期。
        XCTAssertEqual(remaining([
            rule("週票", 7000, frequency: "weekly",
                 nextDate: date(2026, 12, 16))
        ]), 21000)
        // 日費由 12/30 起剩 30、31 兩期。
        XCTAssertEqual(remaining([
            rule("日票", 1000, frequency: "daily",
                 nextDate: date(2026, 12, 30))
        ]), 2000)
    }

    func testRemainingLegacyRulesUseLastGeneratedMonth() {
        // legacy monthly 冇 nextDate：上月產生過、今月 20 號到期。
        XCTAssertEqual(remaining([
            rule("月費", 5000, dayOfMonth: 20,
                 lastGeneratedMonth: "2026-11")
        ]), 5000)
        // 今月已經產生咗：唔重覆計。
        XCTAssertEqual(remaining([
            rule("月費", 5000, dayOfMonth: 20,
                 lastGeneratedMonth: "2026-12")
        ]), 0)
        // bimonthly：11 月產生過，12 月唔係到期月。
        XCTAssertEqual(remaining([
            rule("雙月費", 9000, frequency: "bimonthly",
                 dayOfMonth: 20, lastGeneratedMonth: "2026-11")
        ]), 0)
        // bimonthly：10 月產生過，12 月到期。
        XCTAssertEqual(remaining([
            rule("雙月費", 9000, frequency: "bimonthly",
                 dayOfMonth: 20, lastGeneratedMonth: "2026-10")
        ]), 9000)
        // yearly legacy：舊年份產生過、今月 20 號到期計全額；
        // 今年產生過就唔計。
        XCTAssertEqual(remaining([
            rule("年費", 120000, frequency: "yearly",
                 dayOfMonth: 20, lastGeneratedMonth: "2025")
        ]), 120000)
        XCTAssertEqual(remaining([
            rule("年費", 120000, frequency: "yearly",
                 dayOfMonth: 20, lastGeneratedMonth: "2026")
        ]), 0)
    }

    func testRemainingFiltersDisabledNegativeAndDirection() {
        let rules = [
            rule("Netflix", 7800, nextDate: date(2026, 12, 20)),
            rule("已停用", 99900, nextDate: date(2026, 12, 20),
                 enabled: false),
            rule("負數規則", -50000, nextDate: date(2026, 12, 20)),
            rule("人工", 3000000, nextDate: date(2026, 12, 28),
                 direction: "income")
        ]
        XCTAssertEqual(remaining(rules), 7800)
        XCTAssertEqual(remaining(rules, direction: .income), 3000000)
        // 每月等值總額同樣唔俾負數規則拉低。
        XCTAssertEqual(
            SubscriptionDueDate.monthlyTotalMinor(rules: rules), 7800)
    }

    func testForecastDoesNotDoubleCountPaidRecurring() {
        // 今個月 Netflix 已扣 $78 入已支，規則下次到期 1 月；
        // 人工 12 月 28 號未出。以前預測支出再加 $78 等值、
        // 收入又唔計未出糧，結餘兩邊都偏。
        let transactions = [
            LedgerTransaction(
                createdAt: date(2026, 12, 1), amountMinor: 7800,
                currencyCode: "HKD", direction: .expense,
                merchant: "Netflix", category: .subscription,
                fingerprint: "r45-netflix-paid", source: .manual,
                status: .confirmed, accountName: "信用卡")
        ]
        let rules = [
            rule("Netflix", 7800, nextDate: date(2027, 1, 1)),
            rule("人工", 3000000, nextDate: date(2026, 12, 28),
                 direction: "income")
        ]
        let summary = ForecastCalculator.summary(
            transactions: transactions, recurringRules: rules,
            ledgerName: "個人", referenceDate: date(2026, 12, 15))
        XCTAssertEqual(summary.currentExpenseMinor, 7800)
        XCTAssertEqual(summary.remainingRecurringExpenseMinor, 0)
        XCTAssertEqual(summary.remainingRecurringIncomeMinor, 3000000)
        XCTAssertEqual(summary.predictedExpenseMinor, 7800)
        XCTAssertEqual(summary.predictedBalanceMinor, 3000000 - 7800)
    }

    // MARK: - 分類預算 key 身份

    func testCategoryBudgetSanitizedResolvesKeyVariants() {
        let cleaned = CategoryBudgetStore.sanitized([
            "餐饮": 3000,              // 簡體
            " Dining ": 9999,          // 英文＋空白；同類 canonical 優先
            "餐飲": 2500,              // canonical 寫法贏
            "訂閱\u{200B}": 200,       // 零寬字元
            "Subscriptions": 300,      // 同訂閱同一類，唔重覆
            "交通": 800
        ])
        XCTAssertEqual(cleaned["餐飲"], 2500)
        // 訂閱兩個寫法只留一個（按 key 排序先到先得，穩定）。
        XCTAssertNotNil(cleaned["訂閱"])
        XCTAssertEqual(cleaned["交通"], 800)
        XCTAssertEqual(cleaned.count, 3)
        XCTAssertNil(CategoryBudgetStore.canonicalCategoryRaw("薪金"))
        XCTAssertNil(CategoryBudgetStore.canonicalCategoryRaw("  "))
        XCTAssertEqual(
            CategoryBudgetStore.canonicalCategoryRaw("家居水电"),
            "家居水電")
    }

    func testCategoryBudgetStatusesSumVariantTotals() {
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐饮": 100000, "Dining": 50000],
            budgets: ["餐飲": 1000],
            convert: { $0 })
        XCTAssertEqual(statuses.count, 1)
        XCTAssertEqual(statuses.first?.spentMinor, 150000)
        XCTAssertEqual(statuses.first?.level, 2)
    }

    // MARK: - 每週慳錢分類身份／負數

    private func weeklyTxn(
        amountMinor: Int, fingerprint: String,
        category: ExpenseCategory = .dining,
        customCategoryName: String = "",
        categoryRawOverride: String? = nil
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: date(2026, 12, 15), amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense,
            merchant: "商戶", category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "現金")
        transaction.customCategoryName = customCategoryName
        if let categoryRawOverride {
            transaction.categoryRaw = categoryRawOverride
        }
        return transaction
    }

    func testWeeklySavingsTopCategoryMergesIdentityVariants() {
        // 「餐飲」同簡體「餐饮」係同一類，加埋先贏交通。
        let summary = WeeklySavingsCalculator.summary(
            transactions: [
                weeklyTxn(amountMinor: 6000, fingerprint: "r45-a",
                          customCategoryName: "餐飲"),
                weeklyTxn(amountMinor: 6000, fingerprint: "r45-b",
                          customCategoryName: "餐饮"),
                weeklyTxn(amountMinor: 10000, fingerprint: "r45-c",
                          category: .transport)
            ],
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(summary.topCategoryName, "餐飲")
        XCTAssertEqual(summary.topCategoryMinor, 12000)
    }

    func testWeeklySavingsSubscriptionVariantRawCounts() {
        // categoryRaw 簡體「订阅」以前 exact 比對唔中。
        let summary = WeeklySavingsCalculator.summary(
            transactions: [
                weeklyTxn(amountMinor: 7800, fingerprint: "r45-sub",
                          category: .other,
                          categoryRawOverride: "订阅")
            ],
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(summary.subscriptionMonthMinor, 7800)
        XCTAssertEqual(summary.subscriptionMonthCount, 1)
    }

    func testWeeklySavingsAllRefundsHasNoTopCategory() {
        let summary = WeeklySavingsCalculator.summary(
            transactions: [
                weeklyTxn(amountMinor: -5000, fingerprint: "r45-refund")
            ],
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(summary.thisWeekExpenseMinor, -5000)
        XCTAssertNil(summary.topCategoryName)
        XCTAssertEqual(summary.topCategoryMinor, 0)
    }

    func testDisplayedCategoryInvisibleOnlyFallsBack() {
        XCTAssertEqual(
            LedgerSearch.displayedCategory(
                customCategoryName: "\u{200B}\u{200B}",
                categoryRaw: "餐飲"),
            "餐飲")
        XCTAssertEqual(
            LedgerSearch.displayedCategory(
                customCategoryName: "",
                categoryRaw: " \u{200B} "),
            "其他")
        // 有實質內容嘅自訂名原樣保留（emoji ZWJ 唔散開）。
        XCTAssertEqual(
            LedgerSearch.normalizedCustomCategoryName(" 👨‍👩‍👧 "),
            "👨‍👩‍👧")
    }
}
