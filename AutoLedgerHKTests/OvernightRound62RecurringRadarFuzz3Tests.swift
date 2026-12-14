import XCTest
@testable import AutoLedgerHK

/// Overnight round62：recurring／radar fuzz3。
/// - 過期鏈同今日比：2020 年月費鏈以前照出候選，確認後
///   產生器倒返 cap 期數；確認／草稿 nextDate 已過要滾去未來。
/// - 負額退款當試用證據、通用商戶變體漏走、www 前綴分組。
/// - applying 跨貨幣證據比 minor 數字當改價、更新路徑貨幣
///   唔正規化；提醒 key 全形貨幣、重複 rule id 提醒撞行。
/// - 頻率／方向標點同數字寫法、到期 sidecar NaN 毒化成個 map。
final class OvernightRound62RecurringRadarFuzz3Tests: XCTestCase {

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
    private let touchedKeys = ["displayCurrency", "exchangeRates"]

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

    private func candidate(
        merchant: String = "Netflix", normalized: String = "netflix",
        amountMinor: Int = 9800, currencyCode: String = "HKD",
        lastDate: Date, nextExpectedDate: Date,
        evidence: [SubscriptionRadar.Evidence] = []
    ) -> SubscriptionRadar.Candidate {
        SubscriptionRadar.Candidate(
            merchant: merchant, normalizedMerchant: normalized,
            score: 90, confidence: .certain, count: 2,
            amountMinor: amountMinor, currencyCode: currencyCode,
            accountName: "信用卡", categoryName: "訂閱",
            averageGapDays: 30, lastDate: lastDate,
            nextExpectedDate: nextExpectedDate, priceUp: false,
            frequencyRaw: "monthly", reasons: [.monthlyGap],
            evidence: evidence)
    }

    func testStaleAndFutureChainsNotDetectedWithReference() {
        let txns = [
            txn(date(2026, 9, 15), fingerprint: "r62-a"),
            txn(date(2026, 10, 15), fingerprint: "r62-b"),
            txn(date(2026, 11, 15), fingerprint: "r62-c")
        ]
        // 鏈尾 30 日前：照出。
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: txns, calendar: calendar,
            referenceDate: date(2026, 12, 15)).count, 1)
        // 鏈尾 106 日前（> 兩個月費窗 80 日）：當已取消。
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: txns, calendar: calendar,
            referenceDate: date(2027, 3, 1)).isEmpty)
        // 唔傳 referenceDate 行為不變（舊呼叫／固定日期測試）。
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: txns, calendar: calendar).count, 1)
        // 未來日期匯入：鏈尾喺未來超過一個週期窗唔出。
        let future = [
            txn(date(2027, 2, 15), fingerprint: "r62-d"),
            txn(date(2027, 3, 15), fingerprint: "r62-e")
        ]
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: future, calendar: calendar,
            referenceDate: date(2026, 12, 15)).isEmpty)
    }

    func testConfirmRollsPastNextDateForward() {
        let stale = candidate(
            lastDate: date(2026, 1, 31),
            nextExpectedDate: date(2026, 2, 28))
        let rule = SubscriptionRadar.makeRule(
            from: stale, calendar: calendar,
            referenceDate: date(2026, 12, 15))
        XCTAssertEqual(rule.anchorDay, 31)
        XCTAssertEqual(rule.nextDate,
                       calendar.startOfDay(for: date(2026, 12, 31)))

        // applying 更新現有規則同樣滾，貨幣正規化。
        var old = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        old.frequencyRaw = "monthly"
        old.anchorDay = 31
        old.nextDate = date(2026, 1, 31)
        var variant = stale
        variant.currencyCode = "ＨＫＤ"
        let result = SubscriptionRadar.applying(
            candidate: variant, to: [old], calendar: calendar,
            referenceDate: date(2026, 12, 15))
        XCTAssertTrue(result.updatedExisting)
        XCTAssertEqual(result.rules.first?.currencyCode, "HKD")
        XCTAssertEqual(result.rules.first?.nextDate,
                       calendar.startOfDay(for: date(2026, 12, 31)))
    }

    func testNegativeAndCorruptZeroEvidence() {
        // 退款 -100 唔當試用證據：淨返兩筆正價月費。
        let txns = [
            txn(date(2026, 9, 15), amountMinor: -100,
                fingerprint: "r62-refund"),
            txn(date(2026, 10, 15), amountMinor: 9800,
                fingerprint: "r62-p1"),
            txn(date(2026, 11, 15), amountMinor: 9800,
                fingerprint: "r62-p2")
        ]
        let found = SubscriptionRadar.detect(
            transactions: txns, calendar: calendar)
        XCTAssertEqual(found.first?.count, 2)
        XCTAssertFalse(found.first?.reasons.contains(
            .trialConverted) ?? true)

        // 原額 0 但 hkdMinor 正數（損壞匯入）：唔信 hkdMinor，
        // 當 $0 試用封頂疑似，唔係同金額肯定。
        let zero = txn(date(2026, 10, 15), amountMinor: 0,
                       fingerprint: "r62-zero")
        zero.hkdMinor = 9800
        let paid = txn(date(2026, 11, 15), amountMinor: 9800,
                       fingerprint: "r62-paid")
        let trial = SubscriptionRadar.detect(
            transactions: [zero, paid], calendar: calendar)
        XCTAssertEqual(trial.first?.confidence, .suspected)
        XCTAssertTrue(trial.first?.reasons.contains(
            .trialConverted) ?? false)
    }

    func testGenericMerchantVariantsAndWww() {
        for merchant in ["WeChatPay", "Pay Me", "Octopus Card",
                         "支付寶HK", "未知商戶A"] {
            let txns = [
                txn(date(2026, 10, 15), amountMinor: 5000,
                    merchant: merchant, fingerprint: "r62-g1-\(merchant)"),
                txn(date(2026, 11, 15), amountMinor: 5000,
                    merchant: merchant, fingerprint: "r62-g2-\(merchant)")
            ]
            XCTAssertTrue(SubscriptionRadar.detect(
                transactions: txns, calendar: calendar).isEmpty, merchant)
        }
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("www.netflix.com"),
            "netflix")
        XCTAssertTrue(SubscriptionRadar.sameMerchant(
            ruleMerchant: "www.netflix.com",
            normalizedMerchant: "netflix"))
    }

    func testApplyingCrossCurrencyPreviousEvidence() {
        // 上一筆 US$10（≈HK$78）、今筆 HK$98 加價；舊規則
        // HK$78 但扣款日差遠。舊價證據要用證據自己貨幣配，
        // 先認到係同一條規則改價，唔加新規則。
        let cand = candidate(
            amountMinor: 9800, currencyCode: "HKD",
            lastDate: date(2026, 11, 15),
            nextExpectedDate: date(2026, 12, 15),
            evidence: [
                SubscriptionRadar.Evidence(
                    date: date(2026, 10, 15), amountMinor: 1000,
                    currencyCode: "USD", categoryName: "訂閱"),
                SubscriptionRadar.Evidence(
                    date: date(2026, 11, 15), amountMinor: 9800,
                    currencyCode: "HKD", categoryName: "訂閱")
            ])
        var old = RecurringRule(merchant: "Netflix", amountMinor: 7800)
        old.frequencyRaw = "monthly"
        old.anchorDay = 1
        old.nextDate = date(2026, 12, 1)
        let result = SubscriptionRadar.applying(
            candidate: cand, to: [old], calendar: calendar)
        XCTAssertTrue(result.updatedExisting)
        XCTAssertEqual(result.rules.count, 1)
        XCTAssertEqual(result.rules.first?.amountMinor, 9800)
    }

    func testReminderKeyCurrencyVariantAndDuplicateRules() {
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        rule.currencyCode = "ＨＫＤ"
        rule.frequencyRaw = "monthly"
        rule.nextDate = date(2026, 12, 16)
        let reference = date(2026, 12, 15)
        XCTAssertTrue(SubscriptionReminderLogic.reminderKey(
            rule: rule, date: date(2026, 12, 16), isExpiry: false,
            calendar: calendar).hasSuffix("|HKD"))
        // 舊 key（全形原樣）隱藏過要照認。
        let oldKey = SubscriptionReminderLogic.variantReminderKey(
            rule: rule, date: date(2026, 12, 16), isExpiry: false,
            calendar: calendar)
        XCTAssertTrue(SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [oldKey],
            expiryDate: { _ in nil }, reference: reference,
            calendar: calendar).isEmpty)
        // 重複 rule id 只出一行。
        XCTAssertEqual(SubscriptionReminderLogic.items(
            rules: [rule, rule], hiddenKeys: [],
            expiryDate: { _ in nil }, reference: reference,
            calendar: calendar).count, 1)
    }

    func testFrequencyDirectionPunctuationAndDigitVariants() {
        for (raw, expected) in [
            ("monthly.", "monthly"), ("每月。", "monthly"),
            ("per month", "monthly"), ("月付", "monthly"),
            ("每2個月", "bimonthly"), ("每二個月", "bimonthly"),
            ("年付", "yearly"), ("每12個月", "yearly"),
            ("週付", "weekly")
        ] {
            XCTAssertEqual(
                RecurringRule.canonicalFrequencyRaw(raw), expected, raw)
        }
        XCTAssertEqual(
            RecurringRule.canonicalDirection("incomes"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("收入。"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("開支"), .expense)
        // 未知週期照舊回清洗後原字串（唔扮識 quarterly）。
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("quarterly"),
            "quarterly")
    }

    func testDraftPastNextDateRollsForward() {
        var draft = SubscriptionRuleDraft(
            name: "Netflix", amountText: "98", cycleRaw: "monthly",
            nextDate: date(2026, 11, 10))
        let rule = draft.makeRule(
            calendar: calendar, referenceDate: date(2026, 12, 15))
        XCTAssertEqual(rule?.nextDate,
                       calendar.startOfDay(for: date(2027, 1, 10)))
        // 停用規則唔郁（重新啟用嗰陣先滾）。
        draft.enabled = false
        let disabled = draft.makeRule(
            calendar: calendar, referenceDate: date(2026, 12, 15))
        XCTAssertEqual(disabled?.nextDate,
                       calendar.startOfDay(for: date(2026, 11, 10)))
        // 今日到期保留今日。
        draft.enabled = true
        draft.nextDate = date(2026, 12, 15)
        XCTAssertEqual(draft.makeRule(
            calendar: calendar,
            referenceDate: date(2026, 12, 15))?.nextDate,
            calendar.startOfDay(for: date(2026, 12, 15)))
    }

    func testExpiryMapSanitizesPoisonedValues() {
        let saved = SubscriptionRadarStore.expiryMap
        defer { SubscriptionRadarStore.expiryMap = saved }
        let valid = date(2027, 1, 1).timeIntervalSince1970
        SubscriptionRadarStore.expiryMap = [
            "ok": valid, "nan": .nan, "inf": .infinity,
            "huge": 1e20
        ]
        XCTAssertEqual(SubscriptionRadarStore.expiryMap, ["ok": valid])
        XCTAssertNotNil(
            SubscriptionRadarStore.expiryDate(forRuleID: "ok"))
    }

    func testCandidateMerchantCleaned() {
        let txns = [
            txn(date(2026, 10, 15), merchant: " Net\u{200B}flix ",
                fingerprint: "r62-m1"),
            txn(date(2026, 11, 15), merchant: " Net\u{200B}flix ",
                fingerprint: "r62-m2")
        ]
        let found = SubscriptionRadar.detect(
            transactions: txns, calendar: calendar)
        XCTAssertEqual(found.first?.merchant, "Netflix")
    }
}
