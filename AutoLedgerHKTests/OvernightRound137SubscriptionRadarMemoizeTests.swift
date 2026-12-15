import XCTest
@testable import AutoLedgerHK

/// Round137 — 訂閱雷達 memoize／效能審計修復（本地，冇 push）。
///
/// 以前 SubscriptionRadarView.candidates 係 computed var，
/// body 每求值一次就成個 detect 重跑（串鏈近似
/// O（商戶筆數²×週期窗））。而家 detectCached 以
/// DetectionKey 查快取；key 包交易簽名（含 trashedAt、
/// 匯率表）、規則抑制欄位、ignoredKeys、reference 日、
/// calendar。呢度驗：命中唔重算、任何輸入變都失效、
/// 結果同直接 detect 一致。
final class OvernightRound137SubscriptionRadarMemoizeTests:
    XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        cal.firstWeekday = 2
        return cal
    }

    private func date(
        _ year: Int, _ month: Int, _ day: Int, hour: Int = 12
    ) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components) ?? .distantPast
    }

    private func txn(
        _ createdAt: Date,
        merchant: String = "Netflix",
        amountMinor: Int = 8800,
        category: ExpenseCategory = .subscription,
        accountName: String = "信用卡"
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
            category: category,
            fingerprint: UUID().uuidString,
            source: .manual,
            status: .confirmed,
            accountName: accountName)
    }

    private func netflixTxns() -> [LedgerTransaction] {
        [
            txn(date(2026, 9, 15)),
            txn(date(2026, 10, 15)),
            txn(date(2026, 11, 15))
        ]
    }

    private var savedExchangeRates: Any?

    override func setUp() {
        super.setUp()
        savedExchangeRates = UserDefaults.standard
            .object(forKey: "exchangeRates")
    }

    override func tearDown() {
        if let savedExchangeRates {
            UserDefaults.standard.set(
                savedExchangeRates, forKey: "exchangeRates")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "exchangeRates")
        }
        super.tearDown()
    }

    // MARK: 命中唔重算，結果同 detect 一致

    func testCacheHitDoesNotRecomputeAndMatchesDetect() {
        let txns = netflixTxns()
        let cache = SubscriptionRadar.DetectionCache()
        let reference = date(2026, 11, 20)
        let first = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(cache.computeCount, 1)
        // body 重求值（同輸入）：命中，唔重跑串鏈。
        for _ in 0..<5 {
            let again = SubscriptionRadar.detectCached(
                cache: cache, transactions: txns,
                calendar: calendar, referenceDate: reference)
            XCTAssertEqual(again, first)
        }
        XCTAssertEqual(cache.computeCount, 1)
        XCTAssertEqual(
            first,
            SubscriptionRadar.detect(
                transactions: txns, calendar: calendar,
                referenceDate: reference))
        // fetch 次序唔同：簽名唔受次序影響，照命中。
        let reversed = SubscriptionRadar.detectCached(
            cache: cache, transactions: Array(txns.reversed()),
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(reversed, first)
        XCTAssertEqual(cache.computeCount, 1)
    }

    func testDenseMerchantSecondRenderIsCacheHit() {
        // 單商戶每日一筆 3 年：串鏈係貴嗰步，第二 render
        // 必須命中而唔係重掃。
        var txns: [LedgerTransaction] = []
        var day = date(2024, 1, 1)
        for _ in 0..<1095 {
            txns.append(txn(
                day, merchant: "Daily Shop", amountMinor: 3000,
                category: .dining))
            day = calendar.date(
                byAdding: .day, value: 1, to: day) ?? day
        }
        let cache = SubscriptionRadar.DetectionCache()
        let reference = date(2026, 12, 31)
        let first = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        let second = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(second, first)
        XCTAssertEqual(cache.computeCount, 1)
    }

    // MARK: trashedAt 入簽名（round137 主修）

    func testSignatureIncludesTrashedAt() {
        let base = txn(date(2026, 11, 15))
        let baseSignature = LedgerStats.signature(
            transactions: [base], exchangeRates: [:])
        // isTrashed=false 但 trashedAt 有值（還原／匯入
        // 帶嚟）：detect 唔計呢筆，簽名必須唔同。
        base.trashedAt = date(2026, 11, 16)
        XCTAssertFalse(base.isTrashed)
        XCTAssertNotEqual(
            LedgerStats.signature(
                transactions: [base], exchangeRates: [:]),
            baseSignature)
        // nil 同 epoch 0 分得開，唔同 trashedAt 亦分得開。
        base.trashedAt = Date(timeIntervalSince1970: 0)
        let epochSignature = LedgerStats.signature(
            transactions: [base], exchangeRates: [:])
        XCTAssertNotEqual(epochSignature, baseSignature)
        base.trashedAt = Date(timeIntervalSince1970: 1)
        XCTAssertNotEqual(
            LedgerStats.signature(
                transactions: [base], exchangeRates: [:]),
            epochSignature)
        base.trashedAt = nil
        XCTAssertEqual(
            LedgerStats.signature(
                transactions: [base], exchangeRates: [:]),
            baseSignature)
    }

    func testTrashedAtOnlyChangeInvalidatesCache() {
        let txns = netflixTxns()
        let cache = SubscriptionRadar.DetectionCache()
        let reference = date(2026, 11, 20)
        let first = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(first.first?.count, 3)
        // 只改 trashedAt（isTrashed 唔郁）：舊簽名唔變
        // 嗰陣會繼續出 3 筆證據嘅舊候選。
        txns[2].trashedAt = date(2026, 11, 16)
        let second = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(cache.computeCount, 2)
        XCTAssertEqual(second.first?.count, 2)
        // 還原（trashedAt 清走）再失效一次，返 3 筆。
        txns[2].trashedAt = nil
        let third = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(cache.computeCount, 3)
        XCTAssertEqual(third.first?.count, 3)
    }

    // MARK: 規則／ignored 失效

    func testRuleAndIgnoredChangesInvalidateCache() {
        let txns = netflixTxns()
        let cache = SubscriptionRadar.DetectionCache()
        let reference = date(2026, 11, 20)
        let first = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(first.count, 1)
        let ignoreKey = first[0].ignoreKey

        // 忽略候選：即刻消失。
        let ignored = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            ignoredKeys: [ignoreKey],
            calendar: calendar, referenceDate: reference)
        XCTAssertTrue(ignored.isEmpty)
        XCTAssertEqual(cache.computeCount, 2)

        // 已有同商戶同額規則：抑制，唔再提示。
        var rule = RecurringRule(
            merchant: "Netflix", amountMinor: 8800,
            dayOfMonth: 15)
        rule.frequencyRaw = "monthly"
        let tracked = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            existingRules: [rule],
            calendar: calendar, referenceDate: reference)
        XCTAssertTrue(tracked.isEmpty)
        XCTAssertEqual(cache.computeCount, 3)

        // 停用規則唔抑制（取消後恢復要提示返）。
        rule.enabled = false
        let resumed = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            existingRules: [rule],
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(resumed.count, 1)
        XCTAssertEqual(cache.computeCount, 4)
    }

    func testDetectionKeyCoversEveryRuleSuppressionField() {
        let txns = netflixTxns()
        var base = RecurringRule(
            merchant: "Netflix", amountMinor: 8800,
            dayOfMonth: 15)
        base.frequencyRaw = "monthly"
        func key(_ rule: RecurringRule)
            -> SubscriptionRadar.DetectionKey {
            SubscriptionRadar.detectionKey(
                transactions: txns, existingRules: [rule],
                calendar: calendar,
                referenceDate: date(2026, 11, 20))
        }
        let baseKey = key(base)
        var variants: [RecurringRule] = []
        var variant = base
        variant.merchant = "Netflix 標準"
        variants.append(variant)
        variant = base
        variant.amountMinor = 9800
        variants.append(variant)
        variant = base
        variant.currencyCode = "USD"
        variants.append(variant)
        variant = base
        variant.directionRaw = "income"
        variants.append(variant)
        variant = base
        variant.frequencyRaw = "yearly"
        variants.append(variant)
        variant = base
        variant.dayOfMonth = 16
        variants.append(variant)
        variant = base
        variant.enabled = false
        variants.append(variant)
        variant = base
        variant.nextDate = date(2026, 12, 15)
        variants.append(variant)
        variant = base
        variant.anchorDay = 15
        variants.append(variant)
        for changed in variants {
            XCTAssertNotEqual(key(changed), baseKey)
        }
        // 規則筆數本身亦入 key。
        XCTAssertNotEqual(
            SubscriptionRadar.detectionKey(
                transactions: txns, existingRules: [],
                calendar: calendar,
                referenceDate: date(2026, 11, 20)),
            baseKey)
    }

    // MARK: reference 日／calendar／匯率失效

    func testReferenceDayGranularityAndExpiryInvalidation() {
        let txns = netflixTxns()
        let cache = SubscriptionRadar.DetectionCache()
        let first = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar,
            referenceDate: date(2026, 11, 20, hour: 1))
        XCTAssertEqual(first.count, 1)
        // 同一日唔同時刻：detect 只睇日差，命中。
        _ = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar,
            referenceDate: date(2026, 11, 20, hour: 23))
        XCTAssertEqual(cache.computeCount, 1)
        // 鏈尾過咗兩個週期窗（月費 80 日）：候選過期消失。
        let expired = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar,
            referenceDate: date(2027, 3, 1))
        XCTAssertTrue(expired.isEmpty)
        XCTAssertEqual(cache.computeCount, 2)
        // nil reference（舊呼叫）同有值分開，行為唔同。
        let legacy = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: nil)
        XCTAssertEqual(legacy.count, 1)
        XCTAssertEqual(cache.computeCount, 3)
    }

    func testCalendarAndExchangeRateChangesInvalidate() {
        let txns = netflixTxns()
        let cache = SubscriptionRadar.DetectionCache()
        let reference = date(2026, 11, 20)
        _ = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar, referenceDate: reference)
        XCTAssertEqual(cache.computeCount, 1)

        var otherCalendar = calendar
        otherCalendar.timeZone = TimeZone(
            identifier: "America/New_York") ?? .current
        _ = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: otherCalendar, referenceDate: reference)
        XCTAssertEqual(cache.computeCount, 2)

        // 匯率表係 detect 隱藏輸入（hkdMinor 換算），
        // 經交易簽名入 key；改匯率要失效。
        FeatureStore.exchangeRates = ["USD": 7.8]
        _ = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: otherCalendar, referenceDate: reference)
        let afterFirstRate = cache.computeCount
        FeatureStore.exchangeRates = ["USD": 8.4]
        _ = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: otherCalendar, referenceDate: reference)
        XCTAssertEqual(cache.computeCount, afterFirstRate + 1)
    }

    // MARK: 交易欄位失效＋cache-miss 路徑等價

    func testTransactionFieldEditsInvalidateKey() {
        func key(_ txns: [LedgerTransaction])
            -> SubscriptionRadar.DetectionKey {
            SubscriptionRadar.detectionKey(
                transactions: txns, calendar: calendar,
                referenceDate: date(2026, 11, 20))
        }
        let baseKey = key(netflixTxns())
        var edited = netflixTxns()
        edited[2].amountMinor = 9800
        XCTAssertNotEqual(key(edited), baseKey)
        edited = netflixTxns()
        edited[2].merchant = "Spotify"
        XCTAssertNotEqual(key(edited), baseKey)
        edited = netflixTxns()
        edited[2].categoryRaw = ExpenseCategory.dining.rawValue
        XCTAssertNotEqual(key(edited), baseKey)
        edited = netflixTxns()
        edited[2].customCategoryName = "串流"
        XCTAssertNotEqual(key(edited), baseKey)
        edited = netflixTxns()
        edited[2].accountName = "銀行"
        XCTAssertNotEqual(key(edited), baseKey)
        edited = netflixTxns()
        edited[2].statusRaw = TransactionStatus.pending.rawValue
        XCTAssertNotEqual(key(edited), baseKey)
        edited = netflixTxns()
        edited[2].currencyCode = "USD"
        XCTAssertNotEqual(key(edited), baseKey)
        edited = netflixTxns()
        edited[2].createdAt = date(2026, 11, 16)
        XCTAssertNotEqual(key(edited), baseKey)
    }

    func testGroupingCachesKeepVariantAndGenericBehaviour() {
        // raw 變體（padded／全形）照入證據：pair cache
        // 唔可以將變體同正常寫法撈亂。
        let variantTxns = netflixTxns()
        variantTxns[0].statusRaw = " Confirmed "
        variantTxns[1].directionRaw = "ＥＸＰＥＮＳＥ"
        let cache = SubscriptionRadar.DetectionCache()
        let found = SubscriptionRadar.detectCached(
            cache: cache, transactions: variantTxns,
            calendar: calendar,
            referenceDate: date(2026, 11, 20))
        XCTAssertEqual(found.first?.count, 3)

        // 通用商戶（八達通）月月同額照舊唔出候選，
        // generic nil cache 唔可以令佢入組。
        let octopus = [
            txn(date(2026, 9, 15), merchant: "八達通",
                amountMinor: 50000, category: .transport),
            txn(date(2026, 10, 15), merchant: "八達通",
                amountMinor: 50000, category: .transport),
            txn(date(2026, 11, 15), merchant: "八達通",
                amountMinor: 50000, category: .transport)
        ]
        XCTAssertTrue(SubscriptionRadar.detectCached(
            cache: cache, transactions: octopus,
            calendar: calendar,
            referenceDate: date(2026, 11, 20)).isEmpty)
    }

    func testExpiryMapCacheValidatesAgainstStoredData() {
        let key = "subscriptionRuleExpiryDates"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved {
                UserDefaults.standard.set(saved, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let expiry = date(2027, 1, 15)
        SubscriptionRadarStore.setExpiryDate(
            expiry, forRuleID: "rule-137")
        XCTAssertEqual(
            SubscriptionRadarStore.expiryDate(
                forRuleID: "rule-137"),
            expiry)
        // 經 defaults 直接寫入（還原路徑）：Data 驗證
        // 要令快取失效，唔可以讀返舊到期日。
        let other = date(2027, 6, 15)
        let data = try? JSONEncoder().encode(
            ["rule-137": other.timeIntervalSince1970])
        UserDefaults.standard.set(data, forKey: key)
        XCTAssertEqual(
            SubscriptionRadarStore.expiryDate(
                forRuleID: "rule-137"),
            other)
        // 清走成份 sidecar：回 nil，唔用舊快取。
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertNil(SubscriptionRadarStore.expiryDate(
            forRuleID: "rule-137"))
        XCTAssertTrue(SubscriptionRadarStore.expiryMap.isEmpty)
    }

    func testTrialCategoryScoreKeyPrecomputeStillDetects() {
        // 未知商戶、靠訂閱分類先入試用鏈：預計 score key
        // 路徑要同逐對 folding 一樣認到「訂閱」。
        let txns = [
            txn(date(2026, 10, 15), merchant: "StreamBox",
                amountMinor: 0),
            txn(date(2026, 11, 15), merchant: "StreamBox",
                amountMinor: 8800)
        ]
        let cache = SubscriptionRadar.DetectionCache()
        let found = SubscriptionRadar.detectCached(
            cache: cache, transactions: txns,
            calendar: calendar,
            referenceDate: date(2026, 11, 20))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .suspected)
        XCTAssertTrue(
            found.first?.reasons.contains(.trialConverted)
                ?? false)
    }
}
