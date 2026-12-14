import XCTest
@testable import AutoLedgerHK

/// Overnight round9：AI／LocalAI、訂閱雷達、定期交易審計回歸。
/// - 飽和減法：總額飽和後做差額／取負唔 overflow crash。
/// - 每月訂閱總額、LocalAI 各分支總額、戶口結餘、預測飽和加總。
/// - 雷達金額比較改 Double 相減，Int 極端值唔 crash。
/// - 定期產生：異常舊 nextDate 跳去最近 cap 期；daily／weekly
///   下次到期由今日倒數計，唔用會溢出嘅乘法。
/// - numbersMatch：Unicode 負號、科學記數法、中文數字金額
///   （五百／十萬）、percent 寫法、超長回覆。
/// - 空名自訂分類唔再令每條問題誤中分類分支。
/// - 到期日 sidecar／PIN 鎖定異常值唔 crash、唔繞過鎖定。
final class OvernightRound9AIRecurringTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "currentLedger",
        "openingBalances", "exchangeRates", "monthlyBudgetHKD",
        "customCategories", "recurringRules",
        "subscriptionRuleExpiryDates",
        "aiPinFailedAttempts", "aiPinLockedUntil"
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
        fingerprint: String
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense, merchant: merchant,
            category: .other, fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "現金")
    }

    // MARK: - 飽和減法

    func testSaturatingSubtractMinor() {
        XCTAssertEqual(FeatureStore.saturatingSubtractMinor(500, 200), 300)
        XCTAssertEqual(FeatureStore.saturatingSubtractMinor(200, 500), -300)
        XCTAssertEqual(FeatureStore.saturatingSubtractMinor(Int.max, -1), Int.max)
        XCTAssertEqual(FeatureStore.saturatingSubtractMinor(Int.min, 1), Int.min)
        XCTAssertEqual(FeatureStore.saturatingSubtractMinor(0, Int.min), Int.max)
        XCTAssertEqual(FeatureStore.saturatingSubtractMinor(Int.min, Int.min), 0)
    }

    // MARK: - 訂閱每月總額飽和

    func testMonthlyTotalMinorSaturates() {
        // daily 規則每月等值約 3.04e15 minor（逐條封頂換算），
        // 4000 條以前逐條 += 會 overflow crash。
        let rules = (0..<4000).map { index -> RecurringRule in
            var rule = RecurringRule(
                merchant: "訂閱\(index)",
                amountMinor: FeatureStore.maxConvertedMinor)
            rule.frequencyRaw = "daily"
            return rule
        }
        XCTAssertEqual(
            SubscriptionDueDate.monthlyTotalMinor(rules: rules), Int.max)
        // 正常金額不受影響。
        var netflix = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        netflix.frequencyRaw = "monthly"
        XCTAssertEqual(
            SubscriptionDueDate.monthlyTotalMinor(rules: [netflix]), 9800)
    }

    // MARK: - 定期跳期 / 下次到期

    func testSkippingOverduePeriodsAncientMonthly() {
        // 公元 1000 年到期、anchor 31 號、cap 120：
        // 跳去 2017-01-31，之後到 2026-12-15 共 120 期。
        let skipped = SubscriptionDueDate.skippingOverduePeriods(
            from: date(1000, 1, 31), frequencyRaw: "monthly",
            anchorDay: 31, cap: 120,
            today: date(2026, 12, 15), calendar: calendar)
        let components = calendar.dateComponents(
            [.year, .month, .day], from: skipped)
        XCTAssertEqual(components.year, 2017)
        XCTAssertEqual(components.month, 1)
        XCTAssertEqual(components.day, 31)
    }

    func testSkippingOverduePeriodsWithinCapUnchanged() {
        let due = date(2026, 10, 15)
        let skipped = SubscriptionDueDate.skippingOverduePeriods(
            from: due, frequencyRaw: "monthly",
            anchorDay: 15, cap: 120,
            today: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(
            calendar.startOfDay(for: skipped),
            calendar.startOfDay(for: due))
        // 未到期都唔跳。
        let future = date(2027, 1, 15)
        XCTAssertEqual(
            calendar.startOfDay(for: SubscriptionDueDate.skippingOverduePeriods(
                from: future, frequencyRaw: "monthly",
                anchorDay: 15, cap: 120,
                today: date(2026, 12, 15), calendar: calendar)),
            calendar.startOfDay(for: future))
    }

    func testSkippingOverduePeriodsYearlyLeapAnchor() {
        // 1900-02-29 年費（anchor 29）cap 120，跳 7 期去
        // 1907-02，1907 非閏年夾到 28 號。
        let skipped = SubscriptionDueDate.skippingOverduePeriods(
            from: date(1900, 2, 28), frequencyRaw: "yearly",
            anchorDay: 29, cap: 120,
            today: date(2026, 12, 15), calendar: calendar)
        let components = calendar.dateComponents(
            [.year, .month, .day], from: skipped)
        XCTAssertEqual(components.year, 1907)
        XCTAssertEqual(components.month, 2)
        XCTAssertEqual(components.day, 28)
    }

    func testNextDueDateWeeklyAncientAndDaily() {
        var weekly = RecurringRule(merchant: "週費", amountMinor: 1000)
        weekly.frequencyRaw = "weekly"
        weekly.nextDate = date(2020, 1, 1)
        // 2020-01-01 起每 7 日，2026-12-13 之後第一期係 12-16。
        let weeklyDue = SubscriptionDueDate.nextDueDate(
            for: weekly, from: date(2026, 12, 13), calendar: calendar)
        let weeklyComponents = calendar.dateComponents(
            [.year, .month, .day], from: weeklyDue)
        XCTAssertEqual(weeklyComponents.year, 2026)
        XCTAssertEqual(weeklyComponents.month, 12)
        XCTAssertEqual(weeklyComponents.day, 16)

        var daily = RecurringRule(merchant: "日費", amountMinor: 1000)
        daily.frequencyRaw = "daily"
        daily.nextDate = date(2026, 12, 12)
        let dailyDue = SubscriptionDueDate.nextDueDate(
            for: daily, from: date(2026, 12, 13), calendar: calendar)
        // Round75 fuzz4：daily 今日就係到期日，以前跳去聽日
        // （14 號），同 monthly「今日到期保留今日」打架。
        XCTAssertEqual(calendar.component(.day, from: dailyDue), 13)
    }

    // MARK: - 雷達金額極端值

    func testRadarAmountCloseExtremeValuesDoNotCrash() {
        var rule = RecurringRule(merchant: "Netflix", amountMinor: Int.max)
        rule.currencyCode = "HKD"
        XCTAssertFalse(SubscriptionRadar.amountClose(
            rule: rule, amountMinor: -Int.max,
            currencyCode: "HKD", tolerance: 0.05))
        XCTAssertTrue(SubscriptionRadar.amountClose(
            rule: rule, amountMinor: Int.max,
            currencyCode: "HKD", tolerance: 0.05))
    }

    // MARK: - numbersMatch 硬化

    func testNumbersMatchUnicodeMinusAndScientific() {
        // Unicode 負號 −500 唔可以扮 +500 過關。
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "今個月支出 \u{2212}500。", localAnswer: "今個月支出 HKD 500.00。"))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "結餘 \u{2212}500。", localAnswer: "結餘 -HKD 500.00。"))
        // 科學記數法作數（本機啱啱有 1 同 3 都唔俾過）。
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "今個月支出 1e3。", localAnswer: "共 1 筆，支出 HKD 3.00。"))
    }

    func testNumbersMatchChineseNumeralAmounts() {
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "今個月使咗五百。", localAnswer: "今個月支出 HKD 500.00。"))
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "今年使咗十萬。", localAnswer: "今年支出 HKD 100,000.00。"))
        // 「十月」唔係金額，阿拉伯數字對得上照過。
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "十月使咗 HKD 500。", localAnswer: "十月支出 HKD 500.00。"))
    }

    func testNumbersMatchPercentWordAndLengthCap() {
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "預算用咗 50 percent。", localAnswer: "預算用咗 50.0%。"))
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "預算用咗 50 percent。", localAnswer: "支出 HKD 50.00。"))
        let longText = String(repeating: "好", count: 6001)
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: longText, localAnswer: "今個月支出 HKD 500.00。"))
    }

    func testWithDeadlineInvalidSeconds() async {
        let nanResult = await AIChatView.withDeadline(seconds: .nan) { "x" }
        XCTAssertNil(nanResult)
        let negativeResult = await AIChatView.withDeadline(seconds: -5) { "x" }
        XCTAssertNil(negativeResult)
        let okResult = await AIChatView.withDeadline(seconds: 5) { "x" }
        XCTAssertEqual(okResult, "x")
    }

    // MARK: - AI 分類建議否定句

    func testParseSuggestionNegations() {
        XCTAssertNil(AICategorySuggester.parseSuggestion("唔好揀餐飲"))
        XCTAssertNil(AICategorySuggester.parseSuggestion("不建議交通"))
        XCTAssertNil(AICategorySuggester.parseSuggestion("排除購物"))
        XCTAssertEqual(AICategorySuggester.parseSuggestion("餐飲"), .dining)
    }

    // MARK: - 空名自訂分類

    func testEmptyCustomCategoryDoesNotHijackLocalAI() {
        FeatureStore.customCategories = [
            CustomCategory(name: "", icon: "🐾", colorHex: "#748695"),
            CustomCategory(name: "   ", icon: "🐾", colorHex: "#748695")
        ]
        // 一般問題唔可以因為空名分類變成記帳問題。
        XCTAssertFalse(LocalAIAnswer.isLedgerQuestion(question: "今日天氣點"))
        // 今個月總額照答總額，唔入空名分類分支。
        let answer = LocalAIAnswer.answer(
            question: "今個月使咗幾多",
            transactions: [txn(date(2026, 12, 10), fingerprint: "r9-empty-cat")],
            now: date(2026, 12, 13))
        XCTAssertTrue(answer.contains("100"), answer)
    }

    func testTrimmedCustomCategoryNameMatches() {
        FeatureStore.customCategories = [
            CustomCategory(name: " 寵物 ", icon: "🐱", colorHex: "#748695")
        ]
        let transaction = txn(
            date(2026, 12, 10), merchant: "寵物店",
            fingerprint: "r9-trim-cat")
        transaction.customCategoryName = " 寵物 "
        let answer = LocalAIAnswer.answer(
            question: "寵物使咗幾多",
            transactions: [transaction],
            now: date(2026, 12, 13))
        XCTAssertTrue(answer.contains("100"), answer)
    }

    // MARK: - 到期日 sidecar 異常值

    func testExpiryDateRejectsCorruptValues() {
        let corrupt = Data("{\"r1\": 1e20, \"r2\": -5}".utf8)
        UserDefaults.standard.set(corrupt, forKey: "subscriptionRuleExpiryDates")
        XCTAssertNil(SubscriptionRadarStore.expiryDate(forRuleID: "r1"))
        XCTAssertNil(SubscriptionRadarStore.expiryDate(forRuleID: "r2"))
        // 正常值照讀。
        let valid = date(2027, 6, 1)
        SubscriptionRadarStore.setExpiryDate(valid, forRuleID: "r3")
        let readBack = SubscriptionRadarStore.expiryDate(forRuleID: "r3")
        XCTAssertNotNil(readBack)
        XCTAssertEqual(
            readBack?.timeIntervalSince1970 ?? 0,
            valid.timeIntervalSince1970, accuracy: 1)
    }

    // MARK: - PIN 鎖定異常值

    func testPinLockCorruptDefaults() {
        UserDefaults.standard.set(-50, forKey: "aiPinFailedAttempts")
        XCTAssertEqual(AIPinStore.failedAttempts, 0)
        AIPinStore.failedAttempts = 10000
        XCTAssertEqual(AIPinStore.failedAttempts, 100)
        UserDefaults.standard.set(1e20, forKey: "aiPinLockedUntil")
        XCTAssertNil(AIPinStore.lockedUntil)
        XCTAssertEqual(AIPinStore.lockRemainingSeconds, 0)
        XCTAssertFalse(AIPinStore.isLocked)
    }
}
