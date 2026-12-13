import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Continuous test-fix round 7：定期交易／訂閱審計（合成場景）。
///
/// 修咗嘅 bug（逐項有回歸測試）：
/// (1) RecurringGenerator 漏期只產生一筆再推一期，monthly／yearly
///     仲俾 lastGeneratedMonth 擋住，漏咗嘅期永遠追唔返；
///     1 月 31 號到期 2 月先開 app，2 月嗰期俾指紋月份食咗。
/// (2) 29–31 號／2 月 29 號 anchor 冇儲存，夾到 2 月 28 之後
///     推下期漂移做 28 號；冇 nextDate 嘅 31 號規則 2 月永遠
///     唔到期、到期日顯示一律 clamp 28。
/// (3) 停用規則經列表開關重新啟用會倒返停用期逐筆入待確認，
///     同訂閱編輯頁行為唔一致。
/// (4) 雷達下次預計日加平均間隔日數，15 號月費漂移到 16 號、
///     31 號月費推入下下個月；減價確認加多一條規則兩邊產生；
///     同商戶第二個訂閱金額接近（<5%）俾已追蹤抑制食咗；
///     同金額兩個訂閱 candidate id 撞；全形商戶名串唔埋；
///     英文自訂分類冇加／扣分。
/// (5) Hutchison 合併回歸路徑：銀行紀錄合併後備註帶訂閱標記，
///     產生器再跑（規則未推進）candidate 兩邊都當自動產生
///     唔合併，變返兩筆 -148。
/// (6) 編輯收入定期規則會俾寫死做支出；自訂分類規則產生時
///     跌做「訂閱」唔見咗用戶揀嘅分類。
final class ContinuousRound7RecurringSubscriptionTests: XCTestCase {

    // MARK: - Fixture

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components) ?? .distantPast
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        amountMinor: Int,
        category: ExpenseCategory = .other,
        customCategoryName: String = "",
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .confirmed,
        fingerprint: String = UUID().uuidString,
        note: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: category,
            fingerprint: fingerprint,
            source: .manual,
            status: status,
            accountName: "信用卡",
            note: note
        )
        transaction.customCategoryName = customCategoryName
        transaction.ledgerName = "個人"
        return transaction
    }

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = ["displayCurrency", "recurringRules", "currentLedger"]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.recurringRules = []
        FeatureStore.currentLedger = "個人"
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        super.tearDown()
    }

    @MainActor
    private func inMemoryContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        retainedContainers.append(container)
        retainedContexts.append(container.mainContext)
        return container.mainContext
    }

    @MainActor
    private func allTransactions(_ context: ModelContext) throws -> [LedgerTransaction] {
        try context.fetch(FetchDescriptor<LedgerTransaction>(
            sortBy: [SortDescriptor(\LedgerTransaction.createdAt)]))
    }

    // MARK: - 漏期補齊

    @MainActor
    func testMonthlyMissedPeriodsBackfilledInOneRun() throws {
        let context = try inMemoryContext()
        let today = Calendar.current.startOfDay(for: Date())
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        rule.frequencyRaw = "monthly"
        rule.nextDate = Calendar.current.date(byAdding: .month, value: -2, to: today)
        FeatureStore.recurringRules = [rule]

        RecurringGenerator.generateDue(context: context)
        let generated = try allTransactions(context)
        XCTAssertEqual(generated.count, 3)
        XCTAssertTrue(generated.allSatisfy { $0.status == .pending })
        // 指紋跟到期月份，唔係全部寫開 app 嗰個月。
        let expectedSuffixes = [-2, -1, 0].map { offset in
            LedgerFormat.monthKey(
                Calendar.current.date(byAdding: .month, value: offset, to: today) ?? today)
        }
        XCTAssertEqual(
            Set(generated.map { $0.fingerprint }),
            Set(expectedSuffixes.map { "recurring-" + rule.id + "-" + $0 }))
        let stored = FeatureStore.recurringRules.first
        XCTAssertTrue((stored?.nextDate ?? .distantPast) > Date())
        XCTAssertEqual(stored?.lastGeneratedMonth, expectedSuffixes.last)

        // 再行一次唔重複。
        RecurringGenerator.generateDue(context: context)
        XCTAssertEqual(try allTransactions(context).count, 3)
    }

    @MainActor
    func testMonthlyNoNextDateMissedMonthsBackfilled() throws {
        let context = try inMemoryContext()
        let today = Calendar.current.startOfDay(for: Date())
        var rule = RecurringRule(merchant: "租金", amountMinor: 1_200_000, dayOfMonth: 1)
        rule.frequencyRaw = "monthly"
        rule.anchorDay = 1
        rule.lastGeneratedMonth = LedgerFormat.monthKey(
            Calendar.current.date(byAdding: .month, value: -3, to: today) ?? today)
        FeatureStore.recurringRules = [rule]

        RecurringGenerator.generateDue(context: context)
        XCTAssertEqual(try allTransactions(context).count, 3)
        XCTAssertEqual(
            FeatureStore.recurringRules.first?.lastGeneratedMonth,
            LedgerFormat.monthKey(today))
        XCTAssertNil(FeatureStore.recurringRules.first?.nextDate)
    }

    @MainActor
    func testBimonthlyYearlyDailyWeeklyMissedPeriods() throws {
        let context = try inMemoryContext()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let firstOfMonth = cal.date(
            from: cal.dateComponents([.year, .month], from: today)) ?? today

        var bimonthly = RecurringRule(merchant: "中電", amountMinor: 39000, dayOfMonth: 1)
        bimonthly.frequencyRaw = "bimonthly"
        bimonthly.nextDate = cal.date(byAdding: .month, value: -5, to: firstOfMonth)
        var yearly = RecurringRule(merchant: "健身年費", amountMinor: 480000, dayOfMonth: 1)
        yearly.frequencyRaw = "yearly"
        yearly.nextDate = cal.date(byAdding: .year, value: -2, to: firstOfMonth)
        var daily = RecurringRule(merchant: "每日計劃", amountMinor: 1000)
        daily.frequencyRaw = "daily"
        daily.nextDate = cal.date(byAdding: .day, value: -3, to: today)
        var weekly = RecurringRule(merchant: "每週計劃", amountMinor: 7000)
        weekly.frequencyRaw = "weekly"
        weekly.nextDate = cal.date(byAdding: .day, value: -15, to: today)
        FeatureStore.recurringRules = [bimonthly, yearly, daily, weekly]

        RecurringGenerator.generateDue(context: context)
        let generated = try allTransactions(context)
        XCTAssertEqual(generated.filter { $0.merchant == "中電" }.count, 3)
        XCTAssertEqual(generated.filter { $0.merchant == "健身年費" }.count, 3)
        XCTAssertEqual(generated.filter { $0.merchant == "每日計劃" }.count, 4)
        XCTAssertEqual(generated.filter { $0.merchant == "每週計劃" }.count, 3)
        for stored in FeatureStore.recurringRules {
            XCTAssertTrue((stored.nextDate ?? .distantPast) > Date(), stored.merchant)
        }

        RecurringGenerator.generateDue(context: context)
        XCTAssertEqual(try allTransactions(context).count, generated.count)
    }

    @MainActor
    func testDailyCatchUpCappedAndWeeklyDueLaterTodayStillGenerates() throws {
        let context = try inMemoryContext()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var daily = RecurringRule(merchant: "舊每日規則", amountMinor: 1000)
        daily.frequencyRaw = "daily"
        daily.nextDate = cal.date(byAdding: .day, value: -400, to: today)
        var weekly = RecurringRule(merchant: "今晚到期每週", amountMinor: 7000)
        weekly.frequencyRaw = "weekly"
        // nextDate 帶住夜晚時間：到期日以曆日計，朝早開 app 都要產生。
        weekly.nextDate = today.addingTimeInterval(23 * 3600)
        FeatureStore.recurringRules = [daily, weekly]

        RecurringGenerator.generateDue(context: context)
        let generated = try allTransactions(context)
        XCTAssertEqual(generated.filter { $0.merchant == "舊每日規則" }.count, 366)
        XCTAssertEqual(generated.filter { $0.merchant == "今晚到期每週" }.count, 1)
    }

    @MainActor
    func testLegacyFingerprintMonthDoesNotBlockCurrentPeriod() throws {
        // 舊版：1 月期 2 月先產生，指紋寫 2 月、日期喺 2 月初。
        // 今期（今個月 1 號到期）指紋同名但舊紀錄早過到期日，
        // 唔可以擋住今期產生。
        let context = try inMemoryContext()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let firstOfMonth = cal.date(
            from: cal.dateComponents([.year, .month], from: today)) ?? today
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800, dayOfMonth: 1)
        rule.frequencyRaw = "monthly"
        rule.nextDate = firstOfMonth
        let legacy = txn(
            cal.date(byAdding: .day, value: -40, to: today) ?? today,
            merchant: "其他商戶", amountMinor: 100,
            fingerprint: "recurring-" + rule.id + "-" + LedgerFormat.monthKey(today))
        context.insert(legacy)
        try context.save()
        FeatureStore.recurringRules = [rule]

        RecurringGenerator.generateDue(context: context)
        let generated = try allTransactions(context)
        XCTAssertEqual(generated.filter { $0.merchant == "Netflix" }.count, 1)
    }

    // MARK: - 月尾 29/30/31 + 閏年

    func testMonthEndAndLeapYearDueDates() {
        var monthly31 = RecurringRule(merchant: "月尾訂閱", amountMinor: 9800, dayOfMonth: 28)
        monthly31.frequencyRaw = "monthly"
        monthly31.nextDate = date(2027, 1, 31)
        monthly31.anchorDay = 31
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: monthly31, from: date(2027, 2, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: monthly31, from: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 3, 31)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: monthly31, from: date(2027, 4, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 4, 30)))

        // 冇 anchorDay 嘅舊規則：nextDate 31 號照推斷 anchor。
        var legacy = monthly31
        legacy.anchorDay = nil
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: legacy, from: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 3, 31)))

        // 冇 nextDate、dayOfMonth 31：1 月 31、2 月 28、3 月 31，
        // 以前一律 clamp 28。
        var noDate = RecurringRule(merchant: "月尾租金", amountMinor: 1_200_000, dayOfMonth: 31)
        noDate.frequencyRaw = "monthly"
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 1, 15), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 31)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 2, 15), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 3, 31)))

        // 2 月 29 號年費：非閏年 28，閏年返 29。
        var yearly = RecurringRule(merchant: "年費", amountMinor: 480000, dayOfMonth: 28)
        yearly.frequencyRaw = "yearly"
        yearly.nextDate = date(2028, 2, 29)
        yearly.anchorDay = 29
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: yearly, from: date(2029, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2030, 2, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: yearly, from: date(2032, 1, 1), calendar: calendar),
            calendar.startOfDay(for: date(2032, 2, 29)))
    }

    @MainActor
    func testGeneratorPreservesMonthEndAnchor() throws {
        let context = try inMemoryContext()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let firstOfMonth = cal.date(
            from: cal.dateComponents([.year, .month], from: today)) ?? today
        let previousMonthEnd = cal.date(byAdding: .day, value: -1, to: firstOfMonth) ?? today
        var rule = RecurringRule(merchant: "月尾訂閱", amountMinor: 9800, dayOfMonth: 28)
        rule.frequencyRaw = "monthly"
        rule.nextDate = previousMonthEnd
        rule.anchorDay = 31
        FeatureStore.recurringRules = [rule]

        RecurringGenerator.generateDue(context: context)
        let stored = FeatureStore.recurringRules.first
        XCTAssertEqual(stored?.anchorDay, 31)
        let next = stored?.nextDate ?? .distantPast
        XCTAssertTrue(next > Date())
        // 下期日子跟 anchor 31 夾月尾，唔係跟上期夾完嘅日子漂移。
        let daysInNextMonth = cal.range(of: .day, in: .month, for: next)?.count ?? 31
        XCTAssertEqual(cal.component(.day, from: next), min(31, daysInNextMonth))
    }

    func testAnchorDayDecodingBackwardCompatible() throws {
        let legacyJSON = """
        {"id":"r1","merchant":"Netflix","amountMinor":9800,"dayOfMonth":28,\
        "frequencyRaw":"monthly","enabled":true}
        """
        let legacy = try JSONDecoder().decode(
            RecurringRule.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.anchorDay)
        var withAnchor = legacy
        withAnchor.anchorDay = 31
        let roundTripped = try JSONDecoder().decode(
            RecurringRule.self, from: JSONEncoder().encode(withAnchor))
        XCTAssertEqual(roundTripped.anchorDay, 31)
    }

    // MARK: - 停用 / 恢復 / 編輯

    @MainActor
    func testPausedRuleDoesNotGenerateAndResumeDoesNotBackfill() throws {
        let context = try inMemoryContext()
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800, dayOfMonth: 15)
        rule.frequencyRaw = "monthly"
        rule.nextDate = date(2026, 9, 15)
        rule.anchorDay = 15
        rule.enabled = false
        FeatureStore.recurringRules = [rule]
        RecurringGenerator.generateDue(context: context)
        XCTAssertEqual(try allTransactions(context).count, 0)

        // 恢復：下次到期推去未來第一期，停用期間唔補。
        let resumed = SubscriptionDueDate.resumedRule(
            rule, from: date(2026, 12, 10), calendar: calendar)
        XCTAssertTrue(resumed.enabled)
        XCTAssertEqual(resumed.nextDate, calendar.startOfDay(for: date(2026, 12, 15)))
        let resumedAfter = SubscriptionDueDate.resumedRule(
            rule, from: date(2026, 12, 20), calendar: calendar)
        XCTAssertEqual(resumedAfter.nextDate, calendar.startOfDay(for: date(2027, 1, 15)))
    }

    @MainActor
    func testInvalidRuleDoesNotGenerateOrAdvance() throws {
        let context = try inMemoryContext()
        var zero = RecurringRule(merchant: "零金額", amountMinor: 0)
        zero.frequencyRaw = "monthly"
        zero.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: Date())
        FeatureStore.recurringRules = [zero]
        RecurringGenerator.generateDue(context: context)
        XCTAssertEqual(try allTransactions(context).count, 0)
        XCTAssertEqual(FeatureStore.recurringRules.first?.nextDate?.timeIntervalSince1970 ?? 0,
                       zero.nextDate?.timeIntervalSince1970 ?? 0, accuracy: 1)
    }

    func testDraftEditPreservesDirectionAndAnchor() {
        var income = RecurringRule(merchant: "薪金", amountMinor: 3_000_000, dayOfMonth: 28)
        income.directionRaw = "income"
        income.categoryRaw = "薪金"
        income.frequencyRaw = "monthly"
        income.nextDate = date(2027, 2, 28)
        income.anchorDay = 31
        let draft = SubscriptionRuleDraft(rule: income)
        let saved = draft.makeRule(existing: income, calendar: .current)
        XCTAssertEqual(saved?.directionRaw, "income")
        XCTAssertEqual(saved?.anchorDay, 31)
    }

    @MainActor
    func testGeneratedTransactionKeepsCustomCategory() throws {
        let context = try inMemoryContext()
        var rule = RecurringRule(merchant: "CSL", amountMinor: 19800)
        rule.categoryRaw = "電訊"
        rule.frequencyRaw = "monthly"
        rule.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: Date())
        FeatureStore.recurringRules = [rule]
        RecurringGenerator.generateDue(context: context)
        let generated = try allTransactions(context)
        XCTAssertEqual(generated.count, 1)
        XCTAssertEqual(generated.first?.customCategoryName, "電訊")
    }

    // MARK: - Hutchison 合併回歸

    @MainActor
    func testGeneratorRerunAfterBankMergeDoesNotDuplicateHutchison() throws {
        let context = try inMemoryContext()
        let now = Date()
        let bank = txn(
            now, merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, status: .pending)
        let cashback = txn(
            now, merchant: "Mox 回贈", amountMinor: 14800,
            direction: .income, status: .pending)
        context.insert(bank)
        context.insert(cashback)
        try context.save()

        var rule = RecurringRule(merchant: "Hutchison Telecom", amountMinor: 14800)
        rule.frequencyRaw = "monthly"
        rule.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        FeatureStore.recurringRules = [rule]
        RecurringGenerator.generateDue(context: context)
        XCTAssertEqual(try allTransactions(context).count, 2)
        XCTAssertTrue(bank.note.contains("定期交易自動產生"))

        // 模擬規則未推進（save 失敗／用戶改返到期日）再跑一次：
        // 銀行紀錄備註已經帶訂閱標記，candidate 唔可以變第二筆。
        var resetRule = rule
        resetRule.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        resetRule.lastGeneratedMonth = ""
        FeatureStore.recurringRules = [resetRule]
        RecurringGenerator.generateDue(context: context)
        let all = try allTransactions(context)
        XCTAssertEqual(all.count, 2)
        XCTAssertFalse(all.contains { $0.fingerprint.hasPrefix("recurring-") })
        XCTAssertFalse(cashback.isTrashed)
    }

    @MainActor
    func testSweepMergesRecurringDuplicateIntoMergedBankKeeper() throws {
        let context = try inMemoryContext()
        let dayStart = Calendar.current.startOfDay(for: Date())
        let keeper = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, status: .pending,
            note: "定期交易自動產生・已合併重複通知")
        let duplicate = txn(
            dayStart.addingTimeInterval(15 * 3600),
            merchant: "Hutchison Telecom", amountMinor: 14800,
            category: .subscription, status: .pending,
            fingerprint: "recurring-rule-1-2026-12",
            note: "定期交易自動產生")
        context.insert(keeper)
        context.insert(duplicate)
        try context.save()

        TransactionImporter.mergeExistingSubscriptionDuplicates(context: context)
        XCTAssertFalse(keeper.isTrashed)
        XCTAssertTrue(duplicate.isTrashed)
    }

    @MainActor
    func testSweepDoesNotMergeTwoDistinctMergedBankKeepers() throws {
        // 兩個同額訂閱各自同銀行紀錄合併完，兩筆 keeper 都帶標記：
        // 清掃唔可以將佢哋當重複合併埋。
        let context = try inMemoryContext()
        let dayStart = Calendar.current.startOfDay(for: Date())
        let first = txn(
            dayStart.addingTimeInterval(9 * 3600), merchant: "APPLE.COM/BILL",
            amountMinor: 6800, status: .pending,
            note: "定期交易自動產生・已合併重複通知")
        let second = txn(
            dayStart.addingTimeInterval(15 * 3600), merchant: "APPLE.COM/BILL",
            amountMinor: 6800, status: .pending,
            note: "定期交易自動產生・已合併重複通知")
        context.insert(first)
        context.insert(second)
        try context.save()

        TransactionImporter.mergeExistingSubscriptionDuplicates(context: context)
        XCTAssertFalse(first.isTrashed)
        XCTAssertFalse(second.isTrashed)
    }

    // MARK: - 雷達

    func testRadarNextExpectedFollowsCalendarNotAverageGap() {
        let midMonth = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        XCTAssertEqual(
            SubscriptionRadar.detect(transactions: midMonth, calendar: calendar)
                .first?.nextExpectedDate,
            date(2026, 12, 15))

        let monthEnd = [
            txn(date(2026, 10, 31), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 11, 30), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 12, 31), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        let found = SubscriptionRadar.detect(transactions: monthEnd, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.nextExpectedDate, date(2027, 1, 31))
        if let candidate = found.first {
            let rule = SubscriptionRadar.makeRule(from: candidate, calendar: calendar)
            XCTAssertEqual(rule.anchorDay, 31)
            XCTAssertEqual(rule.dayOfMonth, 28)
        }
    }

    func testRadarPriceDownApplyingUpdatesExistingRule() {
        let txns = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription)
        ]
        var oldRule = RecurringRule(merchant: "Netflix", amountMinor: 9800, dayOfMonth: 15)
        oldRule.frequencyRaw = "monthly"
        oldRule.anchorDay = 15
        let found = SubscriptionRadar.detect(
            transactions: txns, existingRules: [oldRule], calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.amountMinor, 8800)
        guard let candidate = found.first else { return XCTFail("缺候選") }
        let result = SubscriptionRadar.applying(
            candidate: candidate, to: [oldRule], calendar: calendar)
        XCTAssertTrue(result.updatedExisting)
        XCTAssertEqual(result.rules.count, 1)
        XCTAssertEqual(result.rules.first?.amountMinor, 8800)
    }

    func testRadarSecondSubscriptionCloseAmountOffsetDay() {
        var txns: [LedgerTransaction] = []
        for month in [9, 10, 11] {
            txns.append(txn(date(2026, month, 1), merchant: "APPLE.COM/BILL",
                            amountMinor: 6800, category: .subscription))
            txns.append(txn(date(2026, month, 26), merchant: "APPLE.COM/BILL",
                            amountMinor: 7000, category: .subscription))
        }
        var rule68 = RecurringRule(merchant: "APPLE.COM/BILL", amountMinor: 6800, dayOfMonth: 1)
        rule68.frequencyRaw = "monthly"
        rule68.anchorDay = 1
        let found = SubscriptionRadar.detect(
            transactions: txns, existingRules: [rule68], calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.amountMinor, 7000)
        guard let candidate = found.first else { return XCTFail("缺候選") }
        let result = SubscriptionRadar.applying(
            candidate: candidate, to: [rule68], calendar: calendar)
        XCTAssertFalse(result.updatedExisting)
        XCTAssertEqual(result.rules.count, 2)
        XCTAssertEqual(Set(result.rules.map { $0.amountMinor }), [6800, 7000])
    }

    func testRadarSameAmountTwoSubscriptionsDistinctCandidateIDs() {
        var txns: [LedgerTransaction] = []
        for month in [9, 10, 11] {
            txns.append(txn(date(2026, month, 1), merchant: "APPLE.COM/BILL",
                            amountMinor: 6800, category: .subscription))
            txns.append(txn(date(2026, month, 26), merchant: "APPLE.COM/BILL",
                            amountMinor: 6800, category: .subscription))
        }
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(Set(found.map { $0.id }).count, 2)
    }

    func testRadarFullWidthMerchantAndEnglishCategories() {
        let fullWidth = [
            txn(date(2026, 9, 15), merchant: "ＮＥＴＦＬＩＸ", amountMinor: 9800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Ｎｅｔｆｌｉｘ", amountMinor: 9800, category: .subscription)
        ]
        let found = SubscriptionRadar.detect(transactions: fullWidth, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.count, 3)
        XCTAssertTrue(found.first?.reasons.contains(.knownMerchant) ?? false)

        // 英文自訂分類 Subscription 要加分。
        let englishSubscription = [
            txn(date(2026, 9, 5), merchant: "Mystery Service", amountMinor: 10000,
                customCategoryName: "Subscription"),
            txn(date(2026, 10, 9), merchant: "Mystery Service", amountMinor: 11000,
                customCategoryName: "Subscription")
        ]
        let englishFound = SubscriptionRadar.detect(
            transactions: englishSubscription, calendar: calendar)
        XCTAssertEqual(englishFound.first?.score, 75)
        XCTAssertTrue(englishFound.first?.reasons.contains(.subscriptionCategory) ?? false)

        // 英文日常分類 Dining 要扣分，唔好扮肯定係訂閱。
        let englishDining = [
            txn(date(2026, 9, 15), merchant: "Mystery Diner", amountMinor: 9800,
                customCategoryName: "Dining"),
            txn(date(2026, 10, 15), merchant: "Mystery Diner", amountMinor: 9800,
                customCategoryName: "Dining")
        ]
        let diningFound = SubscriptionRadar.detect(
            transactions: englishDining, calendar: calendar)
        XCTAssertEqual(diningFound.first?.confidence, .suspected)
        XCTAssertTrue(diningFound.first?.reasons.contains(.dailyCategory) ?? false)
    }

    // MARK: - 提醒時機

    func testReminderMonthEndDueDates() {
        var rule = RecurringRule(merchant: "月尾訂閱", amountMinor: 9800, dayOfMonth: 28)
        rule.frequencyRaw = "monthly"
        rule.nextDate = date(2027, 1, 31)
        rule.anchorDay = 31

        let february = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: date(2027, 2, 26), calendar: calendar)
        XCTAssertEqual(february.count, 1)
        XCTAssertEqual(february.first?.date, calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(february.first?.days, 2)

        let march = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: date(2027, 3, 29), calendar: calendar)
        XCTAssertEqual(march.count, 1)
        XCTAssertEqual(march.first?.date, calendar.startOfDay(for: date(2027, 3, 31)))
        XCTAssertEqual(march.first?.days, 2)

        // 窗口外（4 日後）唔提示。
        let tooEarly = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: date(2027, 3, 27), calendar: calendar)
        XCTAssertTrue(tooEarly.isEmpty)
    }
}
