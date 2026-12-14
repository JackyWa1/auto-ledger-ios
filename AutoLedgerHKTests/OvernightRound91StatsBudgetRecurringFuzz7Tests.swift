import XCTest
@testable import AutoLedgerHK

/// Overnight round91 stats/budget/recurring fuzz7 回歸測試。
/// - 預測樣本／今月／未到期定期飽和 Int 先計，平均／
///   預測／結餘俾夾細；預算卡 percent 用飽和已花。
/// - 頻率「每週一次」跌 monthly、方向 credit／收款跌支出。
/// - 分類身份別名（飲食／utilities／transportation）同
///   標點／連續空白變體統計跌「其他」、預算認唔到。
/// - 負額退款原檔 hkdMinor 唔信，跌返匯率估算。
/// - 雷達描述詞疊加／中文後綴／ref 參考編號分組，
///   FPS／bank transfer 通用名帶後綴照串鏈。
final class OvernightRound91StatsBudgetRecurringFuzz7Tests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "displayCurrency", "exchangeRates", "appLanguage"
    ]
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        return cal
    }

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
            UserDefaults.standard.removeObject(forKey: key)
        }
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.appLanguage = "zh-Hant"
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

    private func date(
        _ year: Int, _ month: Int, _ day: Int
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))
            ?? .distantPast
    }

    private func txn(
        _ createdAt: Date, amountMinor: Int,
        merchant: String = "商戶",
        currencyCode: String = "HKD",
        direction: TransactionDirection = .expense,
        category: ExpenseCategory = .dining,
        categoryRawOverride: String? = nil,
        fingerprint: String
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: currencyCode, direction: direction,
            merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "現金")
        if let categoryRawOverride {
            transaction.categoryRaw = categoryRawOverride
        }
        return transaction
    }

    // MARK: - 頻率／方向變體

    func testFrequencyOncePerVariants() {
        let cases: [(String, String)] = [
            ("每週一次", "weekly"), ("每周一次", "weekly"),
            ("每星期一次", "weekly"), ("每日一次", "daily"),
            ("每兩個月一次", "bimonthly"),
            ("once per week", "weekly"),
            ("once per day", "daily"),
            ("once per month", "monthly"),
            ("once per year", "yearly"),
            ("each week", "weekly"), ("each month", "monthly"),
            ("按週", "weekly"), ("按月", "monthly"),
            ("按年", "yearly"), ("週繳", "weekly"),
            ("月繳", "monthly"), ("年繳", "yearly")
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(
                RecurringRule.canonicalFrequencyRaw(raw), expected,
                raw)
        }
    }

    func testDirectionCreditAndChineseVariants() {
        XCTAssertEqual(
            RecurringRule.canonicalDirection("credit"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("cr"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("收款"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("入賬"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("存入"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("debit"), .expense)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("付款"), .expense)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("扣賬"), .expense)
        // 交易方向 getter 同一把尺：credit 唔再跌支出。
        let salary = txn(
            date(2026, 12, 15), amountMinor: 3000000,
            category: .salary, fingerprint: "r91-dir")
        salary.directionRaw = "credit"
        XCTAssertEqual(salary.direction, .income)
    }

    // MARK: - 分類身份

    func testCategoryIdentityAliasesAndPunctuation() {
        let cases: [(String, ExpenseCategory)] = [
            ("飲食", .dining), ("外食", .dining),
            ("Dining.", .dining), ("（餐飲）", .dining),
            ("餐飲🍜", .dining), ("food & drink", .dining),
            ("transportation", .transport),
            ("交通費", .transport),
            ("groceries", .supermarket),
            ("utilities", .home), ("utility", .home),
            ("home  &  utilities", .home),
            ("水電煤", .home), ("家居水電費", .home),
            ("healthcare", .medical), ("醫療保健", .medical),
            ("雜項", .misc), ("訂閱服務", .subscription),
            ("工資", .salary), ("月薪", .salary),
            ("payroll", .salary), ("其他支出", .other)
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(
                LedgerStats.categoryIdentityMatch(raw: raw),
                expected, raw)
        }
        // 含糊名照舊唔估。
        XCTAssertNil(LedgerStats.categoryIdentityMatch(raw: "家居"))
        XCTAssertNil(LedgerStats.categoryIdentityMatch(raw: "health"))
    }

    func testCategoryBudgetCanonicalSharesIdentity() {
        XCTAssertEqual(
            CategoryBudgetStore.canonicalCategoryRaw("飲食"),
            ExpenseCategory.dining.rawValue)
        XCTAssertEqual(
            CategoryBudgetStore.canonicalCategoryRaw("utilities"),
            ExpenseCategory.home.rawValue)
        XCTAssertEqual(
            CategoryBudgetStore.canonicalCategoryRaw(
                "home  &  utilities"),
            ExpenseCategory.home.rawValue)
        // 薪金同義詞都係收入，唔設分類預算。
        XCTAssertNil(
            CategoryBudgetStore.canonicalCategoryRaw("工資"))
        XCTAssertNil(
            CategoryBudgetStore.canonicalCategoryRaw("薪金"))
        XCTAssertNil(
            CategoryBudgetStore.canonicalCategoryRaw("未知分類"))
    }

    func testCategoryTotalsMergeAliasVariants() {
        let txns = [
            txn(date(2026, 12, 15), amountMinor: 10000,
                categoryRawOverride: "飲食",
                fingerprint: "r91-cat-a"),
            txn(date(2026, 12, 15), amountMinor: 5000,
                categoryRawOverride: "Dining.",
                fingerprint: "r91-cat-b"),
            txn(date(2026, 12, 15), amountMinor: 3000,
                fingerprint: "r91-cat-c")
        ]
        let totals = LedgerStats.categoryTotals(
            txns, direction: .expense)
        XCTAssertEqual(totals.count, 1)
        XCTAssertEqual(totals.first?.category, .dining)
        XCTAssertEqual(totals.first?.total, 18000)
    }

    func testWeeklySubscriptionIdentityVariants() {
        // 2026-12-15 星期二，今週一係 12-14。
        let txns = [
            txn(date(2026, 12, 15), amountMinor: 9800,
                merchant: "Netflix", category: .subscription,
                categoryRawOverride: "訂閱服務",
                fingerprint: "r91-sub-a"),
            txn(date(2026, 12, 15), amountMinor: 6800,
                merchant: "Spotify", category: .subscription,
                categoryRawOverride: "Subscription.",
                fingerprint: "r91-sub-b")
        ]
        let summary = WeeklySavingsCalculator.summary(
            transactions: txns,
            referenceDate: date(2026, 12, 16),
            calendar: calendar)
        XCTAssertEqual(summary.subscriptionMonthMinor, 16600)
        XCTAssertEqual(summary.subscriptionMonthCount, 2)
    }

    // MARK: - 多貨幣負額原檔金額

    func testConvertedMinorNegativeHkdOriginal() {
        // 負額退款：原檔港幣 -99.99 要照信，唔好用匯率
        // 估算 -78.00。
        let refund = txn(
            date(2026, 12, 15), amountMinor: -1000,
            currencyCode: "USD", fingerprint: "r91-fx-a")
        refund.hkdMinor = -9999
        XCTAssertEqual(
            FeatureStore.convertedMinor(for: refund), -9999)
        // 符號相反係損壞數據，唔信原檔，跌返匯率換算。
        let corrupt = txn(
            date(2026, 12, 15), amountMinor: -1000,
            currencyCode: "USD", fingerprint: "r91-fx-b")
        corrupt.hkdMinor = 9999
        XCTAssertEqual(
            FeatureStore.convertedMinor(for: corrupt), -7800)
        // 原額零、hkdMinor 有數：唔信，照舊零。
        let zero = txn(
            date(2026, 12, 15), amountMinor: 0,
            currencyCode: "USD", fingerprint: "r91-fx-c")
        zero.hkdMinor = 9999
        XCTAssertEqual(FeatureStore.convertedMinor(for: zero), 0)
    }

    // MARK: - 預測未飽和

    func testForecastDoubleAverageAndPrediction() {
        // 三個月樣本真額各 2×Int.max：平均跟真額，
        // 顯示先夾 Int.max。
        let huge = Double(Int.max) * 2
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [huge, huge, huge]),
            huge, accuracy: huge * 1e-9)
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [huge, huge, huge]),
            Int.max)
        // 預測兩邊都超過 Int.max：揀真額大嗰邊。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: huge, current: huge, remaining: huge),
            huge * 2, accuracy: huge * 1e-9)
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: huge * 3, current: huge,
                remaining: huge),
            huge * 3, accuracy: huge * 1e-9)
        // 截尾語意不變。
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [2, 0, 0]), 0)
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [-2, 0, 0]), 0)
    }

    func testForecastSummaryLeapFebruarySample() {
        // 參考日 2028-03-15：樣本係 2027-12／2028-01／
        // 2028-02（閏年），今月已支＋未到期定期 vs 平均。
        var txns: [LedgerTransaction] = []
        for (index, month) in [(2027, 12), (2028, 1), (2028, 2)]
            .enumerated() {
            txns.append(txn(
                date(month.0, month.1, 10), amountMinor: 3000000,
                direction: .income, category: .salary,
                fingerprint: "r91-fc-inc-\(index)"))
            txns.append(txn(
                date(month.0, month.1, 11),
                amountMinor: (index + 1) * 1000000,
                fingerprint: "r91-fc-exp-\(index)"))
        }
        txns.append(txn(
            date(2028, 3, 5), amountMinor: 500000,
            fingerprint: "r91-fc-current"))
        var rule = RecurringRule(
            merchant: "Netflix", amountMinor: 800000,
            dayOfMonth: 20)
        rule.frequencyRaw = "monthly"
        rule.nextDate = date(2028, 3, 20)
        let summary = ForecastCalculator.summary(
            transactions: txns, recurringRules: [rule],
            ledgerName: "個人",
            referenceDate: date(2028, 3, 15))
        XCTAssertEqual(summary.averageIncomeMinor, 3000000)
        XCTAssertEqual(summary.averageExpenseMinor, 2000000)
        XCTAssertEqual(summary.currentExpenseMinor, 500000)
        XCTAssertEqual(
            summary.remainingRecurringExpenseMinor, 800000)
        XCTAssertEqual(summary.predictedExpenseMinor, 2000000)
        XCTAssertEqual(summary.predictedBalanceMinor, 1000000)
    }

    // MARK: - 預算 double／月界

    func testBudgetDoubleSpentFieldsAndProgress() {
        let huge = Double(Int.max) * 2
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100000,
            monthSpentMinor: Int.max,
            weekSpentMinor: Int.max,
            todaySpentMinor: Int.max,
            referenceDate: date(2026, 12, 15),
            calendar: calendar,
            doubleMonthSpentMinor: huge,
            doubleWeekSpentMinor: huge,
            doubleTodaySpentMinor: huge)
        XCTAssertEqual(
            result.effectiveDoubleMonthSpent, huge,
            accuracy: huge * 1e-9)
        XCTAssertEqual(
            result.effectiveDoubleWeekSpent, huge,
            accuracy: huge * 1e-9)
        XCTAssertEqual(
            result.effectiveDoubleTodaySpent, huge,
            accuracy: huge * 1e-9)
        // 進度跟真額：已花係預算兩倍就填滿；非有限回 0。
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: 200000, budgetMinor: 100000),
            1.0)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: 40000, budgetMinor: 100000),
            0.4, accuracy: 1e-9)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: .nan, budgetMinor: 100000),
            0)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: -5000, budgetMinor: 100000),
            0)
    }

    func testBudgetLeapDayAndCrossMonthWeek() {
        // 2028-02-29 閏日：本月 29 日，剩餘連今日 1 日，
        // 日預算 = 成份剩額；週預算逐日攤（2 日 2 月
        // 29 日月＋5 日 3 月 31 日月）。
        let leap = BudgetCalculator.calculate(
            monthlyBudgetMinor: 290000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2028, 2, 29),
            calendar: calendar)
        XCTAssertEqual(leap.daysInMonth, 29)
        XCTAssertEqual(leap.remainingDaysIncludingToday, 1)
        XCTAssertEqual(leap.dailyBudgetMinor, 290000)
        XCTAssertEqual(leap.weeklyBudgetMinor, 66774)
        // 跨月週 2027-03-29（一）至 04-04：3 日按 31 日
        // 月、4 日按 30 日月攤分。
        let cross = BudgetCalculator.calculate(
            monthlyBudgetMinor: 310000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2027, 3, 31),
            calendar: calendar)
        XCTAssertEqual(cross.weeklyBudgetMinor, 71333)
        XCTAssertEqual(cross.remainingDaysIncludingToday, 1)
    }

    // MARK: - 趨勢月界／閏日

    func testTrendMonthBucketsYearBoundaryAndLeap() {
        // 參考 2028-03-15，月粒度窗口 2027-04 至 2028-03；
        // 2028-02 bucket 包閏日 2-29，3-01 入下一個 bucket。
        let buckets = TrendCalculator.buckets(
            entries: [
                TrendCalculator.Entry(
                    date: date(2027, 12, 31), minor: 1000),
                TrendCalculator.Entry(
                    date: date(2028, 1, 1), minor: 2000),
                TrendCalculator.Entry(
                    date: date(2028, 2, 29), minor: 4000),
                TrendCalculator.Entry(
                    date: date(2028, 3, 1), minor: 8000)
            ],
            granularity: .month, windowOffset: 0,
            referenceDate: date(2028, 3, 15),
            calendar: calendar)
        XCTAssertEqual(buckets.count, 12)
        // index: 8=2027-12、9=2028-01、10=2028-02、11=2028-03
        XCTAssertEqual(buckets[8].totalMinor, 1000)
        XCTAssertEqual(buckets[9].totalMinor, 2000)
        XCTAssertEqual(buckets[10].totalMinor, 4000)
        XCTAssertEqual(buckets[11].totalMinor, 8000)
        XCTAssertEqual(
            calendar.component(.month, from: buckets[10].end), 3)
        XCTAssertEqual(
            calendar.component(.day, from: buckets[10].end), 1)
    }

    // MARK: - 定期未到期月界

    func testRemainingThisMonthLeapAndBimonthly() {
        // 年費 2-29 anchor：2028 閏年 2 月未到期計全額。
        var yearly = RecurringRule(
            merchant: "年費", amountMinor: 120000, dayOfMonth: 28)
        yearly.frequencyRaw = "yearly"
        yearly.anchorDay = 29
        yearly.nextDate = date(2028, 2, 29)
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthMinor(
                rules: [yearly], direction: .expense,
                referenceDate: date(2028, 2, 15),
                calendar: calendar),
            120000)
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthDoubleMinor(
                rules: [yearly], direction: .expense,
                referenceDate: date(2028, 2, 15),
                calendar: calendar),
            120000)
        // 雙月 12-31 anchor：1 月唔到期計 0，2 月夾月尾
        // 2-28 到期計全額。
        var bimonthly = RecurringRule(
            merchant: "中電", amountMinor: 60000, dayOfMonth: 28)
        bimonthly.frequencyRaw = "bimonthly"
        bimonthly.anchorDay = 31
        bimonthly.nextDate = date(2026, 12, 31)
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthMinor(
                rules: [bimonthly], direction: .expense,
                referenceDate: date(2027, 1, 15),
                calendar: calendar),
            0)
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthMinor(
                rules: [bimonthly], direction: .expense,
                referenceDate: date(2027, 2, 15),
                calendar: calendar),
            60000)
    }

    // MARK: - 雷達商戶分組／通用名

    func testRadarMerchantDescriptorVariants() {
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant(
                "POS purchase autopay Netflix"),
            "netflix")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant(
                "Autopay direct debit Netflix"),
            "netflix")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("中電自動轉賬"),
            "中電")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant(
                "Netflix ref ABC123"),
            "netflix")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant(
                "Netflix reference XYZ789"),
            "netflix")
        // 短編號／商戶名本身唔剝。
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("759"),
            "759")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Route 66"),
            "route 66")
    }

    func testRadarGenericChannelSuffixNotCandidate() {
        // FPS／bank transfer 帶後綴月月同額：支付通道
        // 唔係商戶，唔好誤報訂閱。
        for merchant in ["FPS transfer", "Bank transfer rent",
                         "Unknown payment"] {
            let txns = [
                txn(date(2026, 10, 15), amountMinor: 500000,
                    merchant: merchant, category: .subscription,
                    fingerprint: "r91-gen-a-\(merchant)"),
                txn(date(2026, 11, 15), amountMinor: 500000,
                    merchant: merchant, category: .subscription,
                    fingerprint: "r91-gen-b-\(merchant)"),
                txn(date(2026, 12, 15), amountMinor: 500000,
                    merchant: merchant, category: .subscription,
                    fingerprint: "r91-gen-c-\(merchant)")
            ]
            XCTAssertTrue(
                SubscriptionRadar.detect(
                    transactions: txns, calendar: calendar,
                    referenceDate: date(2026, 12, 20)).isEmpty,
                merchant)
        }
    }
}
