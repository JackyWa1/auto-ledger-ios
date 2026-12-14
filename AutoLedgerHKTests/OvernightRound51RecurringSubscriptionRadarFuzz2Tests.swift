import XCTest
@testable import AutoLedgerHK

/// Overnight round51：recurring／subscription／radar fuzz2。
/// - 頻率／方向全形、零寬、中文、同義詞變體以前跌做
///   monthly／expense（年費月月產生、薪金生支出）。
/// - 雷達商戶零寬／簡體分組、分類 padded／簡體加分漏、
///   raw 狀態／方向變體成組漏、收入規則抑制／俾候選改走。
/// - nextDate 異常舊滾唔到今日，重新啟用倒返停用期。
/// - 貨幣全形／零寬、忽略 key、提醒零額／空白商戶。
final class OvernightRound51RecurringSubscriptionRadarFuzz2Tests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = ["displayCurrency", "recurringRuleFrequency"]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.displayCurrency = "HKD"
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
        _ createdAt: Date, amountMinor: Int = 7800,
        merchant: String = "Netflix",
        category: ExpenseCategory = .subscription,
        fingerprint: String
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense, merchant: merchant,
            category: category, fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "信用卡")
    }

    func testFrequencyAndDirectionVariantsCanonical() {
        for (raw, expected) in [
            (" Yearly ", "yearly"), ("ＹＥＡＲＬＹ", "yearly"),
            ("year\u{200B}ly", "yearly"), ("每年", "yearly"),
            ("annual", "yearly"), ("bi-monthly", "bimonthly"),
            ("每兩個月", "bimonthly"), ("每两個月", "bimonthly"),
            ("每日", "daily"), ("每週", "weekly"),
            ("每月", "monthly"), ("fortnightly", "fortnightly")
        ] {
            XCTAssertEqual(
                RecurringRule.canonicalFrequencyRaw(raw), expected, raw)
        }
        var salary = RecurringRule(merchant: "薪金", amountMinor: 100000)
        salary.directionRaw = "收入"
        XCTAssertEqual(salary.normalizedDirection, .income)
        salary.directionRaw = " ＩＮＣＯＭＥ "
        XCTAssertEqual(salary.normalizedDirection, .income)
        salary.directionRaw = "轉賬"
        XCTAssertEqual(salary.normalizedDirection, .transfer)
        salary.directionRaw = "unknown"
        XCTAssertEqual(salary.normalizedDirection, .expense)

        var yearly = RecurringRule(merchant: "保險", amountMinor: 120000)
        yearly.frequencyRaw = "每年"
        XCTAssertEqual(
            SubscriptionDueDate.monthlyEquivalentMinor(for: yearly), 10000)
        XCTAssertEqual(
            SubscriptionDueDate.advancedDate(
                from: date(2026, 1, 31), frequencyRaw: "annual",
                anchorDay: 31, calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 31)))
    }

    func testCurrencyVariantsAndIgnoreKey() {
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode("ＨＫＤ"), "HKD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("HK\u{200B}D"), "HKD")
        XCTAssertEqual(
            SubscriptionRadar.ignoreKey(
                normalizedMerchant: "netflix", amountMinor: 7800,
                currencyCode: " ｈｋｄ "),
            "netflix|7800|HKD")
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 7800)
        rule.currencyCode = "ＨＫＤ"
        XCTAssertTrue(SubscriptionRadar.amountClose(
            rule: rule, amountMinor: 7800, currencyCode: " hkd ",
            tolerance: 0.05))
    }

    func testRadarMerchantAndCategoryVariants() {
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Net\u{200B}flix"),
            "netflix")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("网易云音乐"),
            SubscriptionRadar.normalizedMerchant("網易雲音樂"))
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("Net\u{200B}flix"))

        let first = txn(date(2026, 10, 15), merchant: "神秘服務",
                        category: .other, fingerprint: "r51-a")
        let second = txn(date(2026, 11, 15), merchant: "神秘服務",
                         category: .other, fingerprint: "r51-b")
        first.customCategoryName = " 订阅 "
        second.customCategoryName = "\u{200B}"
        second.categoryRaw = " 訂閱 "
        let found = SubscriptionRadar.detect(
            transactions: [first, second], calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(
            found.first?.reasons.contains(.subscriptionCategory) ?? false)
    }

    func testRadarRawStatusDirectionVariants() {
        let first = txn(date(2026, 10, 15), fingerprint: "r51-c")
        let second = txn(date(2026, 11, 15), fingerprint: "r51-d")
        first.statusRaw = " Confirmed "
        first.directionRaw = "支出"
        second.statusRaw = "ＣＯＮＦＩＲＭＥＤ"
        second.directionRaw = "exp\u{200B}ense"
        XCTAssertEqual(
            SubscriptionRadar.detect(
                transactions: [first, second], calendar: calendar).count, 1)
        // 認唔到嘅狀態照舊唔計（fail-safe）。
        second.statusRaw = "settled"
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: [first, second], calendar: calendar).isEmpty)
    }

    func testIncomeRuleDoesNotSuppressOrGetUpdated() {
        let txns = [
            txn(date(2026, 10, 15), fingerprint: "r51-e"),
            txn(date(2026, 11, 15), fingerprint: "r51-f")
        ]
        var income = RecurringRule(merchant: "Netflix", amountMinor: 7800)
        income.directionRaw = "income"
        income.dayOfMonth = 15
        income.anchorDay = 15
        income.nextDate = date(2026, 12, 15)
        let found = SubscriptionRadar.detect(
            transactions: txns, existingRules: [income],
            calendar: calendar)
        XCTAssertEqual(found.count, 1)
        guard let candidate = found.first else { return }
        let result = SubscriptionRadar.applying(
            candidate: candidate, to: [income], calendar: calendar)
        XCTAssertFalse(result.updatedExisting)
        XCTAssertEqual(result.rules.count, 2)
        XCTAssertEqual(result.rules.first?.directionRaw, "income")
        XCTAssertEqual(result.rules.last?.directionRaw, "expense")
    }

    func testRadarRejectsNonPositiveCandidateAmount() {
        let first = txn(date(2026, 10, 15), amountMinor: -7800,
                        fingerprint: "r51-g")
        let second = txn(date(2026, 11, 15), amountMinor: -7800,
                         fingerprint: "r51-h")
        first.hkdMinor = 7800
        second.hkdMinor = 7800
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: [first, second], calendar: calendar).isEmpty)
    }

    func testNextDueDateAncientJumpsToFuture() {
        var monthly = RecurringRule(merchant: "月費", amountMinor: 10000)
        monthly.nextDate = date(1000, 1, 31)
        monthly.anchorDay = 31
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: monthly, from: date(2026, 12, 15), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 31)))

        var yearly = RecurringRule(merchant: "年費", amountMinor: 10000)
        yearly.frequencyRaw = "yearly"
        yearly.nextDate = date(1000, 2, 28)
        yearly.anchorDay = 29
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: yearly, from: date(2026, 12, 15), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))

        var bimonthly = RecurringRule(merchant: "電費", amountMinor: 10000)
        bimonthly.frequencyRaw = "bimonthly"
        bimonthly.nextDate = date(1000, 1, 15)
        bimonthly.anchorDay = 15
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: bimonthly, from: date(2026, 12, 15),
                calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 15)))

        // 重新啟用唔可以留低過去 nextDate 俾產生器倒返停用期。
        let resumed = SubscriptionDueDate.resumedRule(
            monthly, from: date(2026, 12, 15), calendar: calendar)
        XCTAssertGreaterThanOrEqual(
            resumed.nextDate ?? .distantPast,
            calendar.startOfDay(for: date(2026, 12, 15)))
    }

    func testRemainingThisMonthLegacyPaddedKeys() {
        var yearly = RecurringRule(merchant: "年費", amountMinor: 120000)
        yearly.frequencyRaw = "yearly"
        yearly.dayOfMonth = 20
        yearly.anchorDay = 20
        yearly.lastGeneratedMonth = " 2026 "
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthMinor(
                rules: [yearly], direction: .expense,
                referenceDate: date(2026, 12, 15), calendar: calendar), 0)
        yearly.lastGeneratedMonth = "2026-01"
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthMinor(
                rules: [yearly], direction: .expense,
                referenceDate: date(2026, 12, 15), calendar: calendar), 0)

        var monthly = RecurringRule(merchant: "月費", amountMinor: 10000)
        monthly.dayOfMonth = 20
        monthly.anchorDay = 20
        monthly.lastGeneratedMonth = "2026- 12"
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthMinor(
                rules: [monthly], direction: .expense,
                referenceDate: date(2026, 12, 15), calendar: calendar), 0)
    }

    func testReminderSkipsZeroInvisibleAndChineseDaily() {
        func rule(_ merchant: String, amount: Int,
                  frequency: String = "monthly") -> RecurringRule {
            var rule = RecurringRule(merchant: merchant, amountMinor: amount)
            rule.frequencyRaw = frequency
            rule.nextDate = date(2026, 12, 17)
            rule.anchorDay = 17
            return rule
        }
        let items = SubscriptionReminderLogic.items(
            rules: [
                rule("零元", amount: 0),
                rule("\u{200B}\u{FEFF}", amount: 10000),
                rule("每日服務", amount: 10000, frequency: "每日"),
                rule("Netflix", amount: 7800)
            ],
            hiddenKeys: [], expiryDate: { _ in nil },
            reference: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(items.map { $0.rule.merchant }, ["Netflix"])
    }

    func testDraftVariantsAndInvisibleName() {
        var draft = SubscriptionRuleDraft(
            name: "\u{200B}", amountText: "98",
            currencyCode: "ＨＫＤ", cycleRaw: "每年")
        XCTAssertFalse(draft.isValid)
        XCTAssertNil(draft.makeRule(calendar: calendar))
        XCTAssertEqual(draft.currencyCode, "HKD")
        XCTAssertEqual(draft.cycleRaw, "yearly")
        draft.name = " Netflix "
        draft.accountName = "\u{200B}"
        draft.categoryName = " 订阅 "
        let rule = draft.makeRule(calendar: calendar)
        XCTAssertEqual(rule?.merchant, "Netflix")
        XCTAssertEqual(rule?.accountName, "信用卡")
        XCTAssertEqual(rule?.categoryRaw, "订阅")
        XCTAssertEqual(rule?.frequencyRaw, "yearly")
    }

    func testEvidenceIDsDistinctAndHiddenKeyPruning() {
        let evidence = (0..<2).map { occurrence in
            SubscriptionRadar.Evidence(
                date: date(2026, 11, 15), amountMinor: 7800,
                currencyCode: "HKD", categoryName: "訂閱",
                occurrence: occurrence)
        }
        XCTAssertNotEqual(evidence[0].id, evidence[1].id)

        let invalid = "rule|due|2026-02-31|100|HKD"
        let old = "rule|due|2026-01-01|100|HKD"
        let pruned = SubscriptionReminderLogic.prunedHiddenKeys(
            [invalid, old], reference: date(2026, 12, 15),
            calendar: calendar)
        XCTAssertTrue(pruned.contains(invalid))
        XCTAssertFalse(pruned.contains(old))
    }

    func testFrequencySidecarVariants() {
        var rule = RecurringRule(merchant: "保險", amountMinor: 10000)
        rule.frequencyRaw = "unknown-cycle"
        RecurringFrequencyStore.map = [rule.id: " 每年 "]
        XCTAssertEqual(RecurringFrequencyStore.frequency(for: rule), "每年")
        RecurringFrequencyStore.map = [rule.id: "bi-monthly"]
        XCTAssertEqual(
            RecurringFrequencyStore.frequency(for: rule), "每兩個月")
    }
}
