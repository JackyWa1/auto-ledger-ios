import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round 7：訂閱雷達加價鏈 + 賬單（合成香港場景，唔含真實個人資料）。
///
/// 覆蓋：Netflix 88→98 加價鏈、中電雙月可變金額賬單、港燈月費波動、
/// 租金月付（同加租）、健身年費、試用轉付費、取消後恢復、
/// 同商戶兩個訂閱（同日／錯開日子／金額接近）、雙月規則產生同每月等值。
///
/// Round 7 修咗嘅 bug（測試有對應回歸）：
/// (1) 加價超過 10%（88→98）斷鏈，候選停喺舊價甚至出兩個候選；
///     容忍放寬到 15% + 最佳下一步揀選，同商戶第二個訂閱唔會交叉串入。
/// (2) 已有規則 15% 抑制食咗加價提示同同商戶第二個訂閱；改做同週期
///     金額接近 ≤5% 先抑制，停用規則唔抑制（取消後恢復要提示返）。
/// (3) 確認加價候選會加多一條規則兩邊一齊產生；改做更新現有規則。
/// (4) 中電雙月賬單完全偵測唔到、目錄仲寫每月；新增 bimonthly 週期
///     （偵測／目錄／編輯／到期日／每月等值 ÷2／自動產生）。
/// (5) 可變金額賬單（電費）金額波動斷鏈又誤報加價；公用事業商戶放寬容忍。
/// (6) 年費（健身）偵測唔到；新增 yearly 串鏈。
/// (7) 試用轉付費要等第二筆正價先提示；試用／優惠價可以串鏈，
///     得一筆正價嗰陣封頂「疑似」。
/// (8) 取消後只恢復一筆嗰陣出過期舊鏈；鏈尾落後商戶最新交易超過
///     一個週期就唔出。
/// (9) 產生器逐月加日子漂移（31 號→28 號）；改用 anchor 日子推進。
final class Round7SubscriptionRadarTests: XCTestCase {

    // MARK: - Fixture

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        amountMinor: Int,
        category: ExpenseCategory = .other,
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
            accountName: accountName
        )
    }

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

    // MARK: - Netflix 88→98 加價鏈

    func testNetflixPriceUpChain() {
        let txns = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .certain)
        XCTAssertEqual(found.first?.count, 3)
        XCTAssertEqual(found.first?.amountMinor, 9800)
        XCTAssertEqual(found.first?.priceUp, true)
        XCTAssertEqual(found.first?.frequencyRaw, "monthly")

        // 加價後第二筆新價：仍然一條鏈，唔再標加價，唔會出舊價候選。
        let settled = txns + [
            txn(date(2026, 12, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        let settledFound = SubscriptionRadar.detect(transactions: settled, calendar: calendar)
        XCTAssertEqual(settledFound.count, 1)
        XCTAssertEqual(settledFound.first?.count, 4)
        XCTAssertEqual(settledFound.first?.amountMinor, 9800)
        XCTAssertEqual(settledFound.first?.priceUp, false)
    }

    func testPriceUpSurfacesAgainstExistingRuleAndApplyingUpdatesIt() {
        let txns = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        // 已有 88 規則：加價到 98 要再提示（舊版 15% 抑制會食咗）。
        var oldRule = RecurringRule(merchant: "Netflix", amountMinor: 8800, dayOfMonth: 15)
        oldRule.frequencyRaw = "monthly"
        let found = SubscriptionRadar.detect(
            transactions: txns, existingRules: [oldRule], calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.priceUp, true)

        // 確認之後更新返舊規則金額，唔加多一條。
        guard let candidate = found.first else { return XCTFail("缺候選") }
        let result = SubscriptionRadar.applying(candidate: candidate, to: [oldRule], calendar: calendar)
        XCTAssertTrue(result.updatedExisting)
        XCTAssertEqual(result.rules.count, 1)
        XCTAssertEqual(result.rules.first?.id, oldRule.id)
        XCTAssertEqual(result.rules.first?.amountMinor, 9800)
        XCTAssertEqual(result.rules.first?.nextDate, candidate.nextExpectedDate)

        // 規則已經係新價：唔再提示。
        var newRule = oldRule
        newRule.amountMinor = 9800
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: txns, existingRules: [newRule], calendar: calendar).isEmpty)

        // 停用咗嘅舊規則唔抑制（取消後恢復扣款要提示返）。
        var disabledRule = oldRule
        disabledRule.enabled = false
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: txns, existingRules: [disabledRule], calendar: calendar).count, 1)
    }

    func testBigJumpOldChainSupersededByNewPriceChain() {
        // 78→100（+28%）唔串埋做一條鏈；新價有兩筆之後舊價鏈唔再出。
        let txns = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 10000, category: .subscription),
            txn(date(2026, 12, 15), merchant: "Netflix", amountMinor: 10000, category: .subscription)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.amountMinor, 10000)
        XCTAssertEqual(found.first?.count, 2)
    }

    // MARK: - 中電雙月賬單 / 港燈月費

    func testCLPBimonthlyVariableBill() {
        let txns = [
            txn(date(2026, 6, 10), merchant: "中電", amountMinor: 32000, category: .home, accountName: "銀行"),
            txn(date(2026, 8, 10), merchant: "中電", amountMinor: 48000, category: .home, accountName: "銀行"),
            txn(date(2026, 10, 12), merchant: "中電", amountMinor: 39000, category: .home, accountName: "銀行"),
            txn(date(2026, 12, 10), merchant: "中電", amountMinor: 28000, category: .home, accountName: "銀行")
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .certain)
        XCTAssertEqual(found.first?.count, 4)
        XCTAssertEqual(found.first?.frequencyRaw, "bimonthly")
        XCTAssertEqual(found.first?.amountMinor, 28000)
        XCTAssertEqual(found.first?.priceUp, false) // 用量波動唔係加價
        XCTAssertEqual(found.first?.nextExpectedDate, date(2027, 2, 10))
        XCTAssertTrue(found.first?.reasons.contains(.bimonthlyGap) ?? false)
        XCTAssertTrue(found.first?.reasons.contains(.billCategory) ?? false)

        // 確認後規則係雙月；每月等值除 2。
        guard let candidate = found.first else { return XCTFail("缺候選") }
        let rule = SubscriptionRadar.makeRule(from: candidate, calendar: calendar)
        XCTAssertEqual(rule.frequencyRaw, "bimonthly")
        XCTAssertEqual(rule.categoryRaw, "家居水電")
        var billRule = RecurringRule(merchant: "中電", amountMinor: 39000)
        billRule.frequencyRaw = "bimonthly"
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(for: billRule), 19500)
        let netflix = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        XCTAssertEqual(
            SubscriptionDueDate.monthlyTotalMinor(rules: [billRule, netflix]), 19500 + 9800)

        // 已有雙月規則（金額唔同都好）當已追蹤；寫錯做每月規則就照提示。
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: txns, existingRules: [billRule], calendar: calendar).isEmpty)
        var monthlyRule = billRule
        monthlyRule.frequencyRaw = "monthly"
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: txns, existingRules: [monthlyRule], calendar: calendar).count, 1)
    }

    func testCLPCatalogPlanIsBimonthly() {
        let entry = HKSubscriptionCatalog.entries.first { $0.name == "中電" }
        XCTAssertNotNil(entry)
        guard let entry = entry, let plan = entry.plans.first else { return }
        XCTAssertEqual(plan.cycleRaw, "bimonthly")
        let draft = SubscriptionRuleDraft(catalogEntry: entry, plan: plan)
        XCTAssertEqual(draft.cycleRaw, "bimonthly")
        XCTAssertEqual(draft.categoryName, "家居水電")
        XCTAssertEqual(draft.accountName, "銀行")
    }

    func testHKElectricMonthlyVariableAmount() {
        // 港燈月費跟用量走：300→450→380 唔斷鏈、唔誤報加價。
        let txns = [
            txn(date(2026, 9, 15), merchant: "港燈", amountMinor: 30000, category: .home, accountName: "銀行"),
            txn(date(2026, 10, 15), merchant: "港燈", amountMinor: 45000, category: .home, accountName: "銀行"),
            txn(date(2026, 11, 15), merchant: "港燈", amountMinor: 38000, category: .home, accountName: "銀行")
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.count, 3)
        XCTAssertEqual(found.first?.frequencyRaw, "monthly")
        XCTAssertEqual(found.first?.priceUp, false)
    }

    func testBimonthlyDueDateAnchorAndNoNextDate() {
        var rule = RecurringRule(merchant: "中電", amountMinor: 39000, dayOfMonth: 28)
        rule.frequencyRaw = "bimonthly"
        rule.nextDate = date(2026, 12, 31)
        // 12/31 → 2/28（夾月尾）→ 4/30，anchor 31 唔漂移。
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: rule, from: date(2027, 1, 15), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: rule, from: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 4, 30)))

        var noDate = RecurringRule(merchant: "中電", amountMinor: 39000, dayOfMonth: 10)
        noDate.frequencyRaw = "bimonthly"
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2026, 12, 5), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 10)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2026, 12, 15), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 10)))
    }

    func testAdvancedDatePreservesAnchorDay() {
        // 月費 31 號：1/31 → 2/28 →（anchor 31）3/31。
        let feb = SubscriptionDueDate.advancedDate(
            from: date(2027, 1, 31), frequencyRaw: "monthly", calendar: calendar)
        XCTAssertEqual(feb, calendar.startOfDay(for: date(2027, 2, 28)))
        let mar = SubscriptionDueDate.advancedDate(
            from: feb, frequencyRaw: "monthly", anchorDay: 31, calendar: calendar)
        XCTAssertEqual(mar, calendar.startOfDay(for: date(2027, 3, 31)))
        // 年費 2 月 29 號：非閏年 2/28，anchor 29 到閏年返 29。
        let nonLeap = SubscriptionDueDate.advancedDate(
            from: date(2028, 2, 29), frequencyRaw: "yearly", calendar: calendar)
        XCTAssertEqual(nonLeap, calendar.startOfDay(for: date(2029, 2, 28)))
        var cursor = nonLeap
        for _ in 0..<3 {
            cursor = SubscriptionDueDate.advancedDate(
                from: cursor, frequencyRaw: "yearly", anchorDay: 29, calendar: calendar)
        }
        XCTAssertEqual(cursor, calendar.startOfDay(for: date(2032, 2, 29)))
        // 雙月跨年：11/30 → 1/30。
        XCTAssertEqual(
            SubscriptionDueDate.advancedDate(
                from: date(2026, 11, 30), frequencyRaw: "bimonthly", calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 30)))
    }

    // MARK: - 租金月付

    func testRentMonthlyAndRentIncrease() {
        let rent = [
            txn(date(2026, 9, 1), merchant: "物業管理公司", amountMinor: 1500000, category: .home, accountName: "銀行"),
            txn(date(2026, 10, 1), merchant: "物業管理公司", amountMinor: 1500000, category: .home, accountName: "銀行"),
            txn(date(2026, 11, 1), merchant: "物業管理公司", amountMinor: 1500000, category: .home, accountName: "銀行")
        ]
        let found = SubscriptionRadar.detect(transactions: rent, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .certain)
        XCTAssertEqual(found.first?.frequencyRaw, "monthly")
        XCTAssertEqual(found.first?.amountMinor, 1500000)
        XCTAssertEqual(found.first?.priceUp, false)

        // 加租 15000→16500（+10%）：串得埋，標加價（租金唔係可變賬單）。
        var increased = rent
        increased[2] = txn(date(2026, 11, 1), merchant: "物業管理公司",
                           amountMinor: 1650000, category: .home, accountName: "銀行")
        let increasedFound = SubscriptionRadar.detect(transactions: increased, calendar: calendar)
        XCTAssertEqual(increasedFound.count, 1)
        XCTAssertEqual(increasedFound.first?.count, 3)
        XCTAssertEqual(increasedFound.first?.amountMinor, 1650000)
        XCTAssertEqual(increasedFound.first?.priceUp, true)
    }

    func testRentPaidOnVaryingDaysUnknownLandlord() {
        // 業主私人戶口名、每月 1–3 號入數：照樣肯定。
        let txns = [
            txn(date(2026, 9, 1), merchant: "陳大文", amountMinor: 1200000, category: .home, accountName: "銀行"),
            txn(date(2026, 10, 3), merchant: "陳大文", amountMinor: 1200000, category: .home, accountName: "銀行"),
            txn(date(2026, 11, 2), merchant: "陳大文", amountMinor: 1200000, category: .home, accountName: "銀行")
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .certain)
        XCTAssertEqual(found.first?.count, 3)
    }

    // MARK: - 健身年費

    func testGymAnnualDetectedAsYearly() {
        let txns = [
            txn(date(2025, 3, 15), merchant: "Pure Fitness", amountMinor: 480000, category: .entertainment),
            txn(date(2026, 3, 15), merchant: "Pure Fitness", amountMinor: 480000, category: .entertainment)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .certain)
        XCTAssertEqual(found.first?.frequencyRaw, "yearly")
        XCTAssertEqual(found.first?.count, 2)
        XCTAssertEqual(found.first?.nextExpectedDate, date(2027, 3, 15))
        XCTAssertTrue(found.first?.reasons.contains(.yearlyGap) ?? false)

        guard let candidate = found.first else { return XCTFail("缺候選") }
        let rule = SubscriptionRadar.makeRule(from: candidate, calendar: calendar)
        XCTAssertEqual(rule.frequencyRaw, "yearly")
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(for: rule), 40000)

        // 已有年費規則就唔再提示；寫錯做月費規則就照提示。
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: txns, existingRules: [rule], calendar: calendar).isEmpty)
        var monthlyRule = rule
        monthlyRule.frequencyRaw = "monthly"
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: txns, existingRules: [monthlyRule], calendar: calendar).count, 1)
    }

    func testGymAnnualPriceUpThreeYears() {
        let txns = [
            txn(date(2024, 3, 15), merchant: "Pure Fitness", amountMinor: 480000, category: .entertainment),
            txn(date(2025, 3, 16), merchant: "Pure Fitness", amountMinor: 480000, category: .entertainment),
            txn(date(2026, 3, 15), merchant: "Pure Fitness", amountMinor: 520000, category: .entertainment)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.count, 3)
        XCTAssertEqual(found.first?.amountMinor, 520000)
        XCTAssertEqual(found.first?.priceUp, true)
        XCTAssertEqual(found.first?.frequencyRaw, "yearly")
    }

    // MARK: - 試用轉付費

    func testTrialToPaid() {
        // $0 試用 → 首筆正價：疑似（封頂），標試用轉付費，唔標加價。
        let trialOnly = [
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 0, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        let trialFound = SubscriptionRadar.detect(transactions: trialOnly, calendar: calendar)
        XCTAssertEqual(trialFound.count, 1)
        XCTAssertEqual(trialFound.first?.confidence, .suspected)
        XCTAssertEqual(trialFound.first?.amountMinor, 9800)
        XCTAssertEqual(trialFound.first?.priceUp, false)
        XCTAssertTrue(trialFound.first?.reasons.contains(.trialConverted) ?? false)

        // 優惠價 $8 → $98 → $98：一條鏈三筆，肯定。
        let intro = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        let introFound = SubscriptionRadar.detect(transactions: intro, calendar: calendar)
        XCTAssertEqual(introFound.count, 1)
        XCTAssertEqual(introFound.first?.confidence, .certain)
        XCTAssertEqual(introFound.first?.count, 3)
        XCTAssertEqual(introFound.first?.amountMinor, 9800)

        // 7 日試用：唔好跳過首筆付費直接串第二筆。
        let sevenDay = [
            txn(date(2026, 9, 8), merchant: "Netflix", amountMinor: 0, category: .subscription),
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 9800, category: .subscription)
        ]
        let sevenFound = SubscriptionRadar.detect(transactions: sevenDay, calendar: calendar)
        XCTAssertEqual(sevenFound.count, 1)
        XCTAssertEqual(sevenFound.first?.count, 3)
        XCTAssertEqual(sevenFound.first?.evidence.map { $0.amountMinor }, [0, 9800, 9800])

        // 未知商戶 + 其他分類嘅 $0→正價唔當試用轉付費證據。
        let unknown = [
            txn(date(2026, 10, 15), merchant: "神秘服務", amountMinor: 0),
            txn(date(2026, 11, 15), merchant: "神秘服務", amountMinor: 9800)
        ]
        XCTAssertTrue(SubscriptionRadar.detect(transactions: unknown, calendar: calendar).isEmpty)
    }

    // MARK: - 取消後恢復

    func testCancelledThenResume() {
        let before = [
            txn(date(2026, 3, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 4, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 5, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription)
        ]
        // 取消後恢復兩筆：候選只計恢復後嗰段。
        let resumed = before + [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription)
        ]
        let resumedFound = SubscriptionRadar.detect(transactions: resumed, calendar: calendar)
        XCTAssertEqual(resumedFound.count, 1)
        XCTAssertEqual(resumedFound.first?.count, 2)
        XCTAssertEqual(resumedFound.first?.lastDate, date(2026, 10, 15))

        // 只恢復一筆：唔好出取消前嘅過期鏈。
        let resumedOnce = before + [
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription)
        ]
        XCTAssertTrue(SubscriptionRadar.detect(transactions: resumedOnce, calendar: calendar).isEmpty)

        // 冇恢復、冇更新交易：照出候選俾用戶自己決定加唔加／忽略。
        let cancelledOnly = SubscriptionRadar.detect(transactions: before, calendar: calendar)
        XCTAssertEqual(cancelledOnly.count, 1)
        XCTAssertEqual(cancelledOnly.first?.count, 3)
    }

    func testResumeReenablesDisabledRuleViaApplying() {
        let txns = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 8800, category: .subscription)
        ]
        var disabled = RecurringRule(merchant: "Netflix", amountMinor: 8800, dayOfMonth: 15)
        disabled.frequencyRaw = "monthly"
        disabled.enabled = false
        let found = SubscriptionRadar.detect(
            transactions: txns, existingRules: [disabled], calendar: calendar)
        XCTAssertEqual(found.count, 1)
        guard let candidate = found.first else { return XCTFail("缺候選") }
        let result = SubscriptionRadar.applying(candidate: candidate, to: [disabled], calendar: calendar)
        XCTAssertTrue(result.updatedExisting)
        XCTAssertEqual(result.rules.count, 1)
        XCTAssertEqual(result.rules.first?.id, disabled.id)
        XCTAssertEqual(result.rules.first?.enabled, true)
    }

    // MARK: - 同商戶兩個訂閱

    func testSameMerchantTwoSubscriptionsSameDay() {
        var txns: [LedgerTransaction] = []
        for month in [9, 10, 11] {
            txns.append(txn(date(2026, month, 15), merchant: "APPLE.COM/BILL",
                            amountMinor: 2300, category: .subscription))
            txns.append(txn(date(2026, month, 15), merchant: "APPLE.COM/BILL",
                            amountMinor: 7800, category: .subscription))
        }
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(Set(found.map { $0.amountMinor }), [2300, 7800])
        XCTAssertTrue(found.allSatisfy { $0.count == 3 && $0.confidence == .certain })
    }

    func testSameMerchantTwoSubscriptionsOffsetDays() {
        // 68@1 號 + 78@26 號：金額差 14.7%，唔可以交叉串埋扮加價鏈。
        var txns: [LedgerTransaction] = []
        for month in [9, 10, 11] {
            txns.append(txn(date(2026, month, 1), merchant: "APPLE.COM/BILL",
                            amountMinor: 6800, category: .subscription))
            txns.append(txn(date(2026, month, 26), merchant: "APPLE.COM/BILL",
                            amountMinor: 7800, category: .subscription))
        }
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(Set(found.map { $0.amountMinor }), [6800, 7800])
        XCTAssertTrue(found.allSatisfy { $0.count == 3 && !$0.priceUp })

        // 已有 68 規則：只出 78 候選（舊版 15% 抑制會食咗第二個訂閱），
        // 確認 78 係加新規則，唔會改走 68 嗰條。
        var rule68 = RecurringRule(merchant: "APPLE.COM/BILL", amountMinor: 6800, dayOfMonth: 1)
        rule68.frequencyRaw = "monthly"
        let secondOnly = SubscriptionRadar.detect(
            transactions: txns, existingRules: [rule68], calendar: calendar)
        XCTAssertEqual(secondOnly.count, 1)
        XCTAssertEqual(secondOnly.first?.amountMinor, 7800)
        guard let candidate = secondOnly.first else { return XCTFail("缺候選") }
        let result = SubscriptionRadar.applying(candidate: candidate, to: [rule68], calendar: calendar)
        XCTAssertFalse(result.updatedExisting)
        XCTAssertEqual(result.rules.count, 2)
        XCTAssertEqual(result.rules.first?.amountMinor, 6800)
    }

    func testSameMerchantTwoSubscriptionsCloseAmounts() {
        // 68 + 73（差 7.4%）同日扣款：兩個都出，唔俾同額去重食咗一個。
        var txns: [LedgerTransaction] = []
        for month in [9, 10, 11] {
            txns.append(txn(date(2026, month, 15), merchant: "APPLE.COM/BILL",
                            amountMinor: 6800, category: .subscription))
            txns.append(txn(date(2026, month, 15), merchant: "APPLE.COM/BILL",
                            amountMinor: 7300, category: .subscription))
        }
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(Set(found.map { $0.amountMinor }), [6800, 7300])
    }

    // MARK: - 雙月／年費自動產生

    @MainActor
    func testRecurringGeneratorBimonthlyAndYearlyDue() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
        let now = Date()
        var bimonthlyDue = RecurringRule(merchant: "中電", amountMinor: 39000, dayOfMonth: 1)
        bimonthlyDue.frequencyRaw = "bimonthly"
        bimonthlyDue.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        var bimonthlyFuture = RecurringRule(merchant: "煤氣公司", amountMinor: 20000, dayOfMonth: 1)
        bimonthlyFuture.frequencyRaw = "bimonthly"
        bimonthlyFuture.nextDate = Calendar.current.date(byAdding: .day, value: 20, to: now)
        var yearlyDue = RecurringRule(merchant: "健身年費", amountMinor: 480000, dayOfMonth: 1)
        yearlyDue.frequencyRaw = "yearly"
        yearlyDue.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        FeatureStore.recurringRules = [bimonthlyDue, bimonthlyFuture, yearlyDue]

        RecurringGenerator.generateDue(context: context)
        var generated = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(Set(generated.map { $0.merchant }), ["中電", "健身年費"])
        XCTAssertTrue(generated.allSatisfy { $0.status == .pending })

        let stored = FeatureStore.recurringRules
        let storedBimonthly = stored.first { $0.merchant == "中電" }
        let bimonthlyNext = storedBimonthly?.nextDate ?? .distantPast
        XCTAssertTrue(bimonthlyNext > now.addingTimeInterval(50 * 86400))
        XCTAssertTrue(bimonthlyNext < now.addingTimeInterval(70 * 86400))
        let storedYearly = stored.first { $0.merchant == "健身年費" }
        XCTAssertTrue((storedYearly?.nextDate ?? .distantPast) > now.addingTimeInterval(350 * 86400))

        // 再行一次唔重複產生，未到期雙月規則原封不動。
        RecurringGenerator.generateDue(context: context)
        generated = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(generated.count, 2)
    }
}
