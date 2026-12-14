import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round9 通知／提醒邏輯審核（合成資料，唔含真實個人資料）。
///
/// 修咗嘅 bug（測試有對應回歸）：
/// (1) 還款 catch-up 補排每次 refresh（帳目頁 onAppear）都重新排
///     「1 分鐘後」，送達／清走之後再開 app 無限重彈；而且內文
///     寫 remindDays 而唔係實際剩餘日數。截數日今日過咗 9 點就
///     直接跳下個月，今期永遠唔彈。
/// (2) 預算提醒狀態 key 唔分帳本、又跟顯示貨幣變：帳本 A 彈咗
///     帳本 B 唔彈，轉貨幣／匯率更新同一月重彈；預算計目前顯示
///     帳本而唔係交易所屬帳本。
/// (3) 異常提醒只靠 identifier 去重，清走已送達之後確認／編輯
///     同一筆會重彈。
/// (4) 訂閱 banner key 唔分到期／扣款同貨幣，同日同額撞 key；
///     過期到期日唔顯示；daily 規則日日 nag。
/// 掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class Round9NotificationLogicTests: XCTestCase {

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

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "currentLedger",
        "notificationsEnabled", "overBudgetAlertsEnabled", "monthlyBudgetHKD",
        "anomalyThresholdHKD", "cardRepaymentPaidCycles", "cardRepaymentRemindDays",
        "cardReminderCatchUpNotified", "anomalyNotifiedFingerprints"
    ]

    private var savedBudgetAlertKeys: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        // CI355：budgetAlerted-* 去重 marker 唔清嘅話，
        // 其他 test 同月同帳本同預算彈過超支（level 2）
        // 會污染呢度 85% 應彈 level 1 嘅斷言。保存後
        // 清走，tearDown 還原。
        savedBudgetAlertKeys = UserDefaults.standard
            .dictionaryRepresentation()
            .filter { $0.key.hasPrefix("budgetAlerted-") }
        for key in savedBudgetAlertKeys.keys {
            UserDefaults.standard.removeObject(forKey: key)
        }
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
        FeatureStore.notificationsEnabled = true
        FeatureStore.overBudgetAlertsEnabled = true
        UserDefaults.standard.set(0.0, forKey: "monthlyBudgetHKD")
        CardRepaymentHelper.paidCycleKeys = []
        CardRepaymentHelper.remindDaysByRuleID = [:]
        CardRepaymentHelper.catchUpNotifiedIdentifiers = []
        UserDefaults.standard.removeObject(forKey: NotificationHelper.anomalyNotifiedKey)
    }

    override func tearDown() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys
        where key.hasPrefix("budgetAlerted-") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        for (key, value) in savedBudgetAlertKeys {
            UserDefaults.standard.set(value, forKey: key)
        }
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    // MARK: - 還款 catch-up 去重

    func testDueCatchUpOnlyOnceWithActualDays() {
        let rule = CardRule(id: "r9-due", name: "測試卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.setRemindDays(3, for: rule)
        // 12-14 正午：原定 12-12 朝早 9 點已過，還款聽日到期。
        let reference = date(2026, 12, 14)
        let plan = CardRepaymentHelper.notificationPlan(rule: rule, reference: reference, calendar: calendar)
        let catchUp = plan.first { $0.identifier == "card-due-r9-due|2026-12-15" }
        XCTAssertNotNil(catchUp)
        XCTAssertEqual(catchUp?.isCatchUp, true)
        XCTAssertEqual(catchUp?.daysBeforeDue, 1) // 實際剩 1 日，唔係 remindDays 3
        XCTAssertEqual(catchUp?.fireDate, reference.addingTimeInterval(60))

        // 排成功 mark 咗之後，之後每次 refresh 都唔再補排同一週期，
        // 但下期正常提醒照排。
        CardRepaymentHelper.markCatchUpNotified(identifier: "card-due-r9-due|2026-12-15",
                                                reference: reference, calendar: calendar)
        let replanned = CardRepaymentHelper.notificationPlan(rule: rule, reference: reference, calendar: calendar)
        XCTAssertFalse(replanned.contains { $0.identifier == "card-due-r9-due|2026-12-15" })
        XCTAssertTrue(replanned.contains { $0.identifier == "card-due-r9-due|2027-01-15" && !$0.isCatchUp })
        // refresh 計已送達 keep 集合嗰陣忽略 marker：未還週期仲有效，
        // 已送達提醒保留；還咗之後連 ignoring 計劃都冇，refresh 會清走。
        XCTAssertTrue(CardRepaymentHelper.notificationPlan(
            rule: rule, reference: reference, calendar: calendar,
            ignoringCatchUpMarkers: true
        ).contains { $0.identifier == "card-due-r9-due|2026-12-15" })
        CardRepaymentHelper.markPaid(rule: rule, dueDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertFalse(CardRepaymentHelper.notificationPlan(
            rule: rule, reference: reference, calendar: calendar,
            ignoringCatchUpMarkers: true
        ).contains { $0.identifier == "card-due-r9-due|2026-12-15" })
    }

    func testDueTodayCatchUpDaysZero() {
        let rule = CardRule(id: "r9-today", name: "今日卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.setRemindDays(3, for: rule)
        let plan = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: date(2026, 12, 15), calendar: calendar)
        let item = plan.first { $0.identifier == "card-due-r9-today|2026-12-15" }
        XCTAssertEqual(item?.isCatchUp, true)
        XCTAssertEqual(item?.daysBeforeDue, 0)
    }

    func testStatementCatchUpTodayOnlyOnceAndNotPastDay() {
        let rule = CardRule(id: "r9-stmt", name: "截數卡", statementDay: 10, dueDay: 21)
        // 今日截數但 9 點已過：補排一次，唔跳去下個月先算。
        let reference = date(2026, 12, 10)
        let plan = CardRepaymentHelper.notificationPlan(rule: rule, reference: reference, calendar: calendar)
        let item = plan.first { $0.identifier == "card-statement-r9-stmt|2026-12-10" }
        XCTAssertEqual(item?.isCatchUp, true)
        XCTAssertEqual(item?.isStatement, true)

        CardRepaymentHelper.markCatchUpNotified(identifier: "card-statement-r9-stmt|2026-12-10",
                                                reference: reference, calendar: calendar)
        let replanned = CardRepaymentHelper.notificationPlan(rule: rule, reference: reference, calendar: calendar)
        XCTAssertFalse(replanned.contains { $0.identifier == "card-statement-r9-stmt|2026-12-10" })
        XCTAssertTrue(replanned.contains { $0.identifier == "card-statement-r9-stmt|2027-01-10" })

        // 截數日已經係琴日：唔追舊通知，下期照排。
        let pastPlan = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: date(2026, 12, 11), calendar: calendar)
        XCTAssertFalse(pastPlan.contains { $0.isStatement && $0.isCatchUp })
        XCTAssertTrue(pastPlan.contains { $0.identifier == "card-statement-r9-stmt|2027-01-10" })
    }

    func testOverdueAndPaidDueGetNoCatchUp() {
        let overdue = CardRule(id: "r9-overdue", name: "逾期卡", statementDay: 25, dueDay: 10)
        let plan = CardRepaymentHelper.notificationPlan(
            rule: overdue, reference: date(2026, 12, 15), calendar: calendar)
        XCTAssertFalse(plan.contains { $0.identifier == "card-due-r9-overdue|2026-12-10" })
        XCTAssertTrue(plan.contains { $0.identifier == "card-due-r9-overdue|2027-01-10" })

        // 已還今期：窗口入面都唔補排（paid 取消）。
        let paid = CardRule(id: "r9-paid", name: "已還卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.markPaid(rule: paid, dueDate: date(2026, 12, 15), calendar: calendar)
        let paidPlan = CardRepaymentHelper.notificationPlan(
            rule: paid, reference: date(2026, 12, 14), calendar: calendar)
        XCTAssertFalse(paidPlan.contains { $0.identifier == "card-due-r9-paid|2026-12-15" })
    }

    func testPlanIdentifiersUniqueSortedFuture() {
        let rule = CardRule(id: "r9-plan", name: "計劃卡", statementDay: 10, dueDay: 21)
        let reference = date(2026, 12, 1, hour: 8)
        let plan = CardRepaymentHelper.notificationPlan(rule: rule, reference: reference, calendar: calendar)
        XCTAssertEqual(Set(plan.map(\.identifier)).count, plan.count)
        XCTAssertEqual(plan.map(\.fireDate), plan.map(\.fireDate).sorted())
        XCTAssertTrue(plan.allSatisfy { $0.fireDate > reference })
        XCTAssertTrue(plan.allSatisfy { !$0.isCatchUp })
        // 朝早 9 點（香港時間，冇 DST 問題）。
        XCTAssertTrue(plan.allSatisfy { calendar.component(.hour, from: $0.fireDate) == 9 })
    }

    func testPruneCatchUpIdentifiers() {
        let identifiers: Set<String> = [
            "card-due-a|2026-09-01",   // 過咗 40 日，清
            "card-due-a|2026-12-15",   // 近期，留
            "card-statement-a|2027-01-10",
            "唔知咩格式"               // 解析唔到，留（寧願唔重彈）
        ]
        let pruned = CardRepaymentHelper.prunedCatchUpIdentifiers(
            identifiers, reference: date(2026, 12, 14), calendar: calendar)
        XCTAssertEqual(pruned, ["card-due-a|2026-12-15", "card-statement-a|2027-01-10", "唔知咩格式"])
    }

    func testCatchUpMarkersAfterDisable() {
        // 停用清現行週期 marker（重新開啟補排得返），舊週期 marker 留低靠 prune。
        XCTAssertEqual(
            CardRepaymentHelper.catchUpMarkersAfterDisable(
                markers: ["card-due-a|2026-12-15", "card-due-a|2026-11-15"],
                currentIdentifiers: ["card-due-a|2026-12-15", "card-due-a|2027-01-15"]),
            ["card-due-a|2026-11-15"])
    }

    func testStaleDeliveredCardIdentifiers() {
        let delivered = ["card-due-a|2026-12-15", "card-statement-a|2026-12-10",
                         "capture-xyz", "anomaly-xyz", "budgetAlerted-2026-12-x-100"]
        // 已還／刪卡：keep 冇嗰項就清；擷取／異常／預算已送達唔掂。
        XCTAssertEqual(
            NotificationHelper.staleDeliveredCardIdentifiers(
                delivered: delivered, keep: ["card-due-a|2026-12-15"]),
            ["card-statement-a|2026-12-10"])
        // 總開關關閉 keep 空集：卡提醒已送達全部清。
        XCTAssertEqual(
            NotificationHelper.staleDeliveredCardIdentifiers(delivered: delivered, keep: []),
            ["card-due-a|2026-12-15", "card-statement-a|2026-12-10"])
    }

    // MARK: - 預算 key／級別

    func testBudgetAlertKeyPerLedgerStable() {
        let personal = NotificationHelper.budgetAlertKey(
            monthKey: "2026-12", ledgerName: "個人", budgetHKDMinor: 100000)
        let family = NotificationHelper.budgetAlertKey(
            monthKey: "2026-12", ledgerName: "屋企", budgetHKDMinor: 100000)
        XCTAssertNotEqual(personal, family) // 唔同帳本唔可以互相抑制
        XCTAssertEqual(personal, NotificationHelper.budgetAlertKey(
            monthKey: "2026-12", ledgerName: "個人", budgetHKDMinor: 100000))
        XCTAssertTrue(personal.hasPrefix("budgetAlerted-")) // 重置 prefix 清得到
        XCTAssertNotEqual(personal, NotificationHelper.budgetAlertKey(
            monthKey: "2026-12", ledgerName: "個人", budgetHKDMinor: 200000)) // 改預算可再提醒
        XCTAssertNotEqual(personal, NotificationHelper.budgetAlertKey(
            monthKey: "2027-01", ledgerName: "個人", budgetHKDMinor: 100000))
    }

    func testBudgetAlertLevelThresholdsAndDedup() {
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 79000, budgetDisplayMinor: 100000, alreadyAlerted: 0), 0)
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 80000, budgetDisplayMinor: 100000, alreadyAlerted: 0), 1)
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 90000, budgetDisplayMinor: 100000, alreadyAlerted: 1), 0)
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 100000, budgetDisplayMinor: 100000, alreadyAlerted: 1), 2)
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 150000, budgetDisplayMinor: 100000, alreadyAlerted: 2), 0)
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 150000, budgetDisplayMinor: 100000, alreadyAlerted: 0), 2) // 直跳超支只彈 100%
        // 極細預算換算做 0／冇支出：唔誤報。
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 100, budgetDisplayMinor: 0, alreadyAlerted: 0), 0)
        XCTAssertEqual(NotificationHelper.budgetAlertLevel(
            expenseMinor: 0, budgetDisplayMinor: 100000, alreadyAlerted: 0), 0)
    }

    func testAnomalyFingerprintDedupAndCap() {
        var notified: [String] = []
        notified = NotificationHelper.appendingAnomalyFingerprint("a", to: notified)
        notified = NotificationHelper.appendingAnomalyFingerprint("a", to: notified)
        XCTAssertEqual(notified, ["a"])
        notified = NotificationHelper.appendingAnomalyFingerprint("", to: notified)
        XCTAssertEqual(notified, ["a"])
        notified = NotificationHelper.appendingAnomalyFingerprint("b", to: notified, cap: 2)
        notified = NotificationHelper.appendingAnomalyFingerprint("c", to: notified, cap: 2)
        XCTAssertEqual(notified, ["b", "c"]) // 超 cap 淘汰最舊
    }

    @MainActor
    func testCheckBudgetPerTransactionLedgerAndAnomalyOnce() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
        UserDefaults.standard.set(1000.0, forKey: "monthlyBudgetHKD") // 預算 HK$1,000
        FeatureStore.anomalyThresholdHKD = 5000
        let monthKey = LedgerFormat.monthKey(Date())

        func expense(_ minor: Int, ledger: String, fingerprint: String) -> LedgerTransaction {
            let transaction = LedgerTransaction(
                amountMinor: minor, currencyCode: "HKD", direction: .expense,
                merchant: "測試商戶", category: .other, fingerprint: fingerprint,
                source: .manual, status: .confirmed, accountName: "現金")
            transaction.ledgerName = ledger
            context.insert(transaction)
            return transaction
        }

        // 個人帳本用咗 85%：彈 80% 級別，狀態記喺個人 key。
        let personal = expense(85000, ledger: "個人", fingerprint: "r9-budget-personal")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: personal)
        let personalKey = NotificationHelper.budgetAlertKey(
            monthKey: monthKey, ledgerName: "個人", budgetHKDMinor: 100000)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: personalKey), 1)

        // 屋企帳本同樣 85%（目前顯示帳本仍然係個人）：
        // 以前共用 key 會俾個人抑制，而家要獨立彈。
        let family = expense(85000, ledger: "屋企", fingerprint: "r9-budget-family")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: family)
        let familyKey = NotificationHelper.budgetAlertKey(
            monthKey: monthKey, ledgerName: "屋企", budgetHKDMinor: 100000)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: familyKey), 1)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: personalKey), 1)

        // 異常大額同一筆 check 多次（匯入→確認→編輯）只記一次。
        let big = expense(600000, ledger: "個人", fingerprint: "r9-anomaly-once")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: big)
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: big)
        let notified = UserDefaults.standard.stringArray(forKey: NotificationHelper.anomalyNotifiedKey) ?? []
        XCTAssertEqual(notified.filter { $0 == "r9-anomaly-once" }.count, 1)
    }

    // MARK: - 訂閱 banner 邏輯

    private func subscriptionRule(id: String = "r9-sub",
                                  amountMinor: Int = 8800,
                                  currencyCode: String = "HKD",
                                  frequencyRaw: String = "monthly",
                                  enabled: Bool = true,
                                  directionRaw: String = "expense",
                                  nextDate: Date? = nil) -> RecurringRule {
        RecurringRule(id: id, merchant: "測試訂閱", amountMinor: amountMinor,
                      currencyCode: currencyCode, directionRaw: directionRaw,
                      dayOfMonth: 16, enabled: enabled,
                      frequencyRaw: frequencyRaw, nextDate: nextDate)
    }

    func testSubscriptionExpiryDueKeyCollisionAndLegacyHide() {
        let reference = date(2026, 12, 14)
        let rule = subscriptionRule(nextDate: date(2026, 12, 16))
        let expiryKey = SubscriptionReminderLogic.reminderKey(
            rule: rule, date: date(2026, 12, 16), isExpiry: true, calendar: calendar)
        let dueKey = SubscriptionReminderLogic.reminderKey(
            rule: rule, date: date(2026, 12, 16), isExpiry: false, calendar: calendar)
        XCTAssertNotEqual(expiryKey, dueKey) // 同日同額唔再撞 key

        // 到期同扣款同日：先提示扣款；隱藏扣款之後到期浮返出嚟。
        let items = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [],
            expiryDate: { _ in self.date(2026, 12, 16) },
            reference: reference, calendar: calendar)
        XCTAssertEqual(items.map(\.isExpiry), [false])
        let afterHideDue = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [dueKey],
            expiryDate: { _ in self.date(2026, 12, 16) },
            reference: reference, calendar: calendar)
        XCTAssertEqual(afterHideDue.map(\.isExpiry), [true])

        // 舊版 key 隱藏咗嘅提醒更新後唔重現。
        let legacy = SubscriptionReminderLogic.legacyReminderKey(
            rule: rule, date: date(2026, 12, 16), calendar: calendar)
        let afterLegacyHide = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [legacy],
            expiryDate: { _ in self.date(2026, 12, 16) },
            reference: reference, calendar: calendar)
        XCTAssertTrue(afterLegacyHide.isEmpty)
    }

    func testSubscriptionPastExpiryWindow() {
        let reference = date(2026, 12, 14)
        let rule = subscriptionRule(nextDate: date(2027, 1, 16))
        // 到期過咗 2 日：仍然提示（days 負數，banner 寫已到期）。
        let recent = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [],
            expiryDate: { _ in self.date(2026, 12, 12) },
            reference: reference, calendar: calendar)
        XCTAssertEqual(recent.map(\.days), [-2])
        XCTAssertEqual(recent.map(\.isExpiry), [true])
        // 過咗 4 日：唔再提示。
        let old = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [],
            expiryDate: { _ in self.date(2026, 12, 10) },
            reference: reference, calendar: calendar)
        XCTAssertTrue(old.isEmpty)
    }

    func testSubscriptionDailyDisabledIncomeExcluded() {
        let reference = date(2026, 12, 14)
        let daily = subscriptionRule(id: "r9-daily", frequencyRaw: "daily",
                                     nextDate: date(2026, 12, 15))
        let disabled = subscriptionRule(id: "r9-off", enabled: false,
                                        nextDate: date(2026, 12, 15))
        let income = subscriptionRule(id: "r9-income", directionRaw: "income",
                                      nextDate: date(2026, 12, 15))
        let weekly = subscriptionRule(id: "r9-weekly", frequencyRaw: "weekly",
                                      nextDate: date(2026, 12, 16))
        let items = SubscriptionReminderLogic.items(
            rules: [daily, disabled, income, weekly], hiddenKeys: [],
            expiryDate: { _ in nil }, reference: reference, calendar: calendar)
        XCTAssertEqual(items.map(\.rule.id), ["r9-weekly"])
        // 刪走規則（rules 空）即刻冇提醒，唔使取消排程。
        XCTAssertTrue(SubscriptionReminderLogic.items(
            rules: [], hiddenKeys: [], expiryDate: { _ in nil },
            reference: reference, calendar: calendar).isEmpty)
    }

    func testSubscriptionPriceOrCurrencyChangeReshows() {
        let reference = date(2026, 12, 14)
        let original = subscriptionRule(nextDate: date(2026, 12, 16))
        let hidden = [SubscriptionReminderLogic.reminderKey(
            rule: original, date: date(2026, 12, 16), isExpiry: false, calendar: calendar)]
        // 加價之後同一扣款日要再提示（金額入 key 係原設計）。
        let pricier = subscriptionRule(amountMinor: 9800, nextDate: date(2026, 12, 16))
        XCTAssertEqual(SubscriptionReminderLogic.items(
            rules: [pricier], hiddenKeys: Set(hidden), expiryDate: { _ in nil },
            reference: reference, calendar: calendar).count, 1)
        // 同額轉貨幣都係新提醒，唔俾舊 key 遮。
        let foreign = subscriptionRule(currencyCode: "USD", nextDate: date(2026, 12, 16))
        XCTAssertEqual(SubscriptionReminderLogic.items(
            rules: [foreign], hiddenKeys: Set(hidden), expiryDate: { _ in nil },
            reference: reference, calendar: calendar).count, 1)
    }
}
