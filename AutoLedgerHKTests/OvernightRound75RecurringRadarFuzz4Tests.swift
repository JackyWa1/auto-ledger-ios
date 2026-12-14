import XCTest
@testable import AutoLedgerHK

/// Overnight round75：recurring／radar fuzz4。
/// - 月尾鏈 anchor 漂移（1/31→2/28 推 3/28）、DST 跳鐘日
///   nextExpected 錯一日、daily／weekly 今日到期跳過今日。
/// - 頻率「12 months」跌 monthly、方向「transfers」跌支出。
/// - 商戶描述詞／參考編號分組、英文通用商戶串鏈、
///   hkdMinor 唔合理照信串唔埋。
/// - lastGeneratedMonth 全形／斜線／緊湊寫法當冇記錄；
///   RecurringRule 欄位型別變體一欄錯全失。
final class OvernightRound75RecurringRadarFuzz4Tests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(
        _ year: Int, _ month: Int, _ day: Int, hour: Int = 12
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour))
            ?? .distantPast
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
        _ createdAt: Date, amountMinor: Int = 9800,
        merchant: String = "Netflix",
        currencyCode: String = "HKD",
        fingerprint: String
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: currencyCode, direction: .expense,
            merchant: merchant, category: .subscription,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "信用卡")
    }

    func testMonthEndChainKeepsAnchor31() {
        // 1/31 → 2/28 月尾鏈：下次預計要係 3/31，唔係 3/28；
        // 確認成規則 anchor 保留 31。
        let txns = [
            txn(date(2026, 12, 31), fingerprint: "r75-a"),
            txn(date(2027, 1, 31), fingerprint: "r75-b"),
            txn(date(2027, 2, 28), fingerprint: "r75-c")
        ]
        let found = SubscriptionRadar.detect(
            transactions: txns, calendar: calendar,
            referenceDate: date(2027, 3, 5))
        XCTAssertEqual(found.count, 1)
        let candidate = found[0]
        XCTAssertEqual(candidate.anchorDay, 31)
        XCTAssertEqual(
            calendar.component(.month, from: candidate.nextExpectedDate), 3)
        XCTAssertEqual(
            calendar.component(.day, from: candidate.nextExpectedDate), 31)
        let rule = SubscriptionRadar.makeRule(
            from: candidate, calendar: calendar,
            referenceDate: date(2027, 3, 5))
        XCTAssertEqual(rule.anchorDay, 31)
        XCTAssertEqual(rule.dayOfMonth, 28)
        XCTAssertEqual(
            rule.nextDate, calendar.startOfDay(for: date(2027, 3, 31)))
    }

    func testNextExpectedDSTSpringForwardKeepsDay() {
        // 2026-03-08 美國 DST 跳鐘（23 小時日）：2/8 23:30
        // 月費下次預計要係 3/8 23:30，唔係加 23.5 小時去 3/9。
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        func nyDate(_ month: Int, _ day: Int) -> Date {
            ny.date(from: DateComponents(
                year: 2026, month: month, day: day,
                hour: 23, minute: 30)) ?? .distantPast
        }
        let txns = [
            txn(nyDate(1, 8), fingerprint: "r75-dst-a"),
            txn(nyDate(2, 8), fingerprint: "r75-dst-b")
        ]
        let found = SubscriptionRadar.detect(
            transactions: txns, calendar: ny,
            referenceDate: nyDate(2, 20))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(
            ny.component(.month, from: found[0].nextExpectedDate), 3)
        XCTAssertEqual(
            ny.component(.day, from: found[0].nextExpectedDate), 8)
        XCTAssertEqual(
            ny.component(.hour, from: found[0].nextExpectedDate), 23)
    }

    func testDailyWeeklyDueTodayNotSkipped() {
        var weekly = RecurringRule(merchant: "週費", amountMinor: 1000)
        weekly.frequencyRaw = "weekly"
        weekly.nextDate = date(2026, 12, 8)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: weekly, from: date(2026, 12, 15),
                calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 15)))
        var daily = RecurringRule(merchant: "日費", amountMinor: 1000)
        daily.frequencyRaw = "daily"
        daily.nextDate = date(2026, 12, 12)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: daily, from: date(2026, 12, 15),
                calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 15)))
        // 重新啟用 weekly 今日到期保留今日，唔跳去下週。
        weekly.enabled = false
        let resumed = SubscriptionDueDate.resumedRule(
            weekly, from: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(
            resumed.nextDate,
            calendar.startOfDay(for: date(2026, 12, 15)))
    }

    func testFrequencyDirectionVariants() {
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("12 months"), "yearly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("every 12 months"),
            "yearly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("1 year"), "yearly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("monthly:"), "monthly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("（每月）"), "monthly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("once a month"),
            "monthly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("per annum"), "yearly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("every other month"),
            "bimonthly")
        XCTAssertEqual(
            RecurringRule.canonicalFrequencyRaw("每一年"), "yearly")
        XCTAssertEqual(
            RecurringRule.canonicalDirection("transfers"), .transfer)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("income:"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("outflow"), .expense)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("inflow"), .income)
    }

    func testMerchantDescriptorsAndGeneric() {
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Autopay Netflix"),
            "netflix")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Direct Debit CLP"),
            "clp")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Apple bill"), "apple")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Netflix 987654"),
            "netflix")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Netflix 12345"),
            "netflix 12345")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("自動轉賬中電"), "中電")
        XCTAssertEqual(
            SubscriptionRadar.normalizedMerchant("Spotify AB"),
            "spotify ab")
        // 描述詞寫法唔同都串得埋同一條鏈。
        let txns = [
            txn(date(2026, 10, 15), merchant: "Autopay Netflix 111111",
                fingerprint: "r75-desc-a"),
            txn(date(2026, 11, 15), merchant: "Netflix 222222",
                fingerprint: "r75-desc-b"),
            txn(date(2026, 12, 15), merchant: "NETFLIX",
                fingerprint: "r75-desc-c")
        ]
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: txns, calendar: calendar,
            referenceDate: date(2026, 12, 20)).count, 1)
        // 英文通用商戶／支付通道唔串鏈。
        for merchant in ["Unknown Merchant", "轉數快", "Bank Transfer"] {
            let generic = [
                txn(date(2026, 11, 15), merchant: merchant,
                    fingerprint: "r75-gen-a-\(merchant)"),
                txn(date(2026, 12, 15), merchant: merchant,
                    fingerprint: "r75-gen-b-\(merchant)")
            ]
            XCTAssertTrue(SubscriptionRadar.detect(
                transactions: generic, calendar: calendar,
                referenceDate: date(2026, 12, 20)).isEmpty, merchant)
        }
    }

    func testImplausibleHKDMinorDistrusted() {
        // 港幣交易 hkdMinor 寫錯 100 倍：以前嗰筆同其他月份
        // 串唔埋；唔合理就用返原額。
        let bad = txn(date(2026, 11, 15), fingerprint: "r75-hkd-b")
        bad.hkdMinor = 980_000
        let txns = [
            txn(date(2026, 10, 15), fingerprint: "r75-hkd-a"),
            bad,
            txn(date(2026, 12, 15), fingerprint: "r75-hkd-c")
        ]
        let found = SubscriptionRadar.detect(
            transactions: txns, calendar: calendar,
            referenceDate: date(2026, 12, 20))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.count, 3)
        // 外幣 hkdMinor 小數位寫錯 100 倍同樣唔信。
        let usdBad = txn(
            date(2026, 11, 15), amountMinor: 1000,
            currencyCode: "USD", fingerprint: "r75-usd-b")
        usdBad.hkdMinor = 780_000
        let usdTxns = [
            txn(date(2026, 10, 15), amountMinor: 1000,
                currencyCode: "USD", fingerprint: "r75-usd-a"),
            usdBad,
            txn(date(2026, 12, 15), amountMinor: 1000,
                currencyCode: "USD", fingerprint: "r75-usd-c")
        ]
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: usdTxns, calendar: calendar,
            referenceDate: date(2026, 12, 20)).first?.count, 3)
    }

    func testLastGeneratedMonthVariants() {
        XCTAssertEqual(
            SubscriptionDueDate.parseLastGeneratedMonth("２０２６-１２")?.month,
            12)
        XCTAssertEqual(
            SubscriptionDueDate.parseLastGeneratedMonth("2026/12")?.year,
            2026)
        XCTAssertEqual(
            SubscriptionDueDate.parseLastGeneratedMonth("202612")?.month,
            12)
        XCTAssertEqual(
            SubscriptionDueDate.parseLastGeneratedMonth("2026-12-15")?.month,
            12)
        XCTAssertNil(
            SubscriptionDueDate.parseLastGeneratedMonth("2026-13"))
        XCTAssertNil(SubscriptionDueDate.parseLastGeneratedMonth(
            "999999999999999-01"))
        XCTAssertEqual(
            SubscriptionDueDate.parseLastGeneratedYear("２０２６"), 2026)
        // remainingThisMonth：今期已產生（緊湊寫法）唔雙計。
        var monthly = RecurringRule(merchant: "月費", amountMinor: 10000)
        monthly.dayOfMonth = 20
        monthly.anchorDay = 20
        monthly.lastGeneratedMonth = "202612"
        XCTAssertEqual(
            SubscriptionDueDate.remainingThisMonthMinor(
                rules: [monthly], direction: .expense,
                referenceDate: date(2026, 12, 15),
                calendar: calendar), 0)
    }

    func testRecurringRuleTolerantDecode() throws {
        let json = """
        [{"id":123,"merchant":"Netflix","amountMinor":"9,800",
          "currencyCode":"HKD","dayOfMonth":"15",
          "lastGeneratedMonth":202612,"enabled":"false",
          "frequencyRaw":"yearly","nextDate":"2027-01-15",
          "anchorDay":15.0},
         {"merchant":"Spotify","amountMinor":7800.0,"enabled":0}]
        """
        let rules = try JSONDecoder().decode(
            [RecurringRule].self, from: Data(json.utf8))
        XCTAssertEqual(rules.count, 2)
        XCTAssertEqual(rules[0].id, "123")
        XCTAssertEqual(rules[0].amountMinor, 9800)
        XCTAssertEqual(rules[0].dayOfMonth, 15)
        XCTAssertEqual(rules[0].lastGeneratedMonth, "202612")
        XCTAssertFalse(rules[0].enabled)
        XCTAssertEqual(rules[0].anchorDay, 15)
        XCTAssertNotNil(rules[0].nextDate)
        XCTAssertEqual(rules[1].amountMinor, 7800)
        XCTAssertFalse(rules[1].enabled)
        // 非整數／垃圾型別照舊 throw，唔估數。
        XCTAssertThrowsError(try JSONDecoder().decode(
            [RecurringRule].self,
            from: Data(#"[{"merchant":"X","amountMinor":98.5}]"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(
            [RecurringRule].self,
            from: Data(
                #"[{"merchant":"X","amountMinor":true}]"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(
            [RecurringRule].self,
            from: Data(
                #"[{"merchant":"X","amountMinor":100,"enabled":"maybe"}]"#
                    .utf8)))
    }

    func testApplyingGuardsAndSanitizes() {
        func candidate(
            amountMinor: Int, merchant: String = "Netflix",
            currencyCode: String = "HKD",
            frequencyRaw: String = "monthly",
            anchorDay: Int? = nil
        ) -> SubscriptionRadar.Candidate {
            SubscriptionRadar.Candidate(
                merchant: merchant, normalizedMerchant: "netflix",
                score: 90, confidence: .certain, count: 2,
                amountMinor: amountMinor, currencyCode: currencyCode,
                accountName: "信用卡", categoryName: "訂閱",
                averageGapDays: 30, lastDate: date(2027, 2, 28),
                nextExpectedDate: date(2027, 3, 31), priceUp: false,
                frequencyRaw: frequencyRaw, anchorDay: anchorDay,
                reasons: [.monthlyGap], evidence: [])
        }
        // 損壞候選唔加規則、唔改現有規則。
        let invalid = SubscriptionRadar.applying(
            candidate: candidate(amountMinor: -100), to: [],
            calendar: calendar)
        XCTAssertTrue(invalid.rules.isEmpty)
        XCTAssertFalse(invalid.updatedExisting)
        // 貨幣／週期垃圾跌返預設，anchor 跟推斷值。
        let added = SubscriptionRadar.applying(
            candidate: candidate(
                amountMinor: 9800, currencyCode: "HKDOLLAR",
                frequencyRaw: "fortnightly", anchorDay: 31),
            to: [], calendar: calendar)
        XCTAssertEqual(added.rules.first?.currencyCode, "HKD")
        XCTAssertEqual(added.rules.first?.frequencyRaw, "monthly")
        XCTAssertEqual(added.rules.first?.anchorDay, 31)
        XCTAssertEqual(added.rules.first?.dayOfMonth, 28)
    }
}
