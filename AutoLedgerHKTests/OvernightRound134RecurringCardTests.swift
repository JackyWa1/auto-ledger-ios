import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round134：recurring／subscription／card repayment audit。
/// 修：(1) 隱藏戶口訂閱照出帳目頁提醒 banner（同 round126
/// 隱藏卡唔出還款 banner／通知不一致）；產生同總額照舊。
/// (2) app 留喺記憶體跨到期日返前景唔補產生（ContentView
/// scenePhase 已補 generateDue，呢度驗產生器重跑唔重複）。
/// Web 同輪修訂閱 next 滾前／卡逾期窗口（web 測試檔另計）。
final class OvernightRound134RecurringCardTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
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
        "displayCurrency", "recurringRules", "currentLedger",
        "hiddenAccounts", "cardRepaymentPaidCycles",
        "cardRepaymentRemindDays", "cardRepaymentRemindDaysList",
        "cardReminderCatchUpNotified"
    ]
    private var retainedContainers: [ModelContainer] = []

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
        FeatureStore.hiddenAccounts = []
        CardRepaymentHelper.paidCycleKeys = []
        CardRepaymentHelper.catchUpNotifiedIdentifiers = []
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        retainedContainers.removeAll()
        super.tearDown()
    }

    // MARK: - 隱藏戶口訂閱提醒

    func testHiddenAccountSubscriptionReminderSuppressed() {
        let reference = date(2027, 3, 1)
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        rule.accountName = "信用卡"
        rule.nextDate = date(2027, 3, 3)
        let visible = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: reference, calendar: calendar, hiddenAccounts: [])
        XCTAssertEqual(visible.count, 1)
        let hidden = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: reference, calendar: calendar,
            hiddenAccounts: ["信用卡"])
        XCTAssertTrue(hidden.isEmpty)
        // 別名寫法（Credit Card）一樣認得係同一戶口。
        let aliasHidden = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: reference, calendar: calendar,
            hiddenAccounts: ["Credit Card"])
        XCTAssertTrue(aliasHidden.isEmpty)
    }

    func testBlankAccountReminderFollowsGeneratorDefaultCard() {
        // 空戶口名產生器跌信用卡；信用卡隱藏咗 banner 要一齊收。
        let reference = date(2027, 3, 1)
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        rule.accountName = "  "
        rule.nextDate = date(2027, 3, 2)
        let hidden = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: reference, calendar: calendar,
            hiddenAccounts: ["信用卡"])
        XCTAssertTrue(hidden.isEmpty)
        let visible = SubscriptionReminderLogic.items(
            rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
            reference: reference, calendar: calendar,
            hiddenAccounts: ["現金"])
        XCTAssertEqual(visible.count, 1)
    }

    @MainActor
    func testHiddenAccountRuleStillGeneratesOnce() throws {
        // 隱藏只收 banner／通知，唔停產生（真扣款照入待確認，
        // 統計一早包隱藏戶口交易）；重跑唔重複（前景 catch-up 安全）。
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        retainedContainers.append(container)
        let context = container.mainContext
        FeatureStore.hiddenAccounts = ["信用卡"]
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        rule.accountName = "信用卡"
        rule.nextDate = Calendar.current.startOfDay(for: Date())
        FeatureStore.recurringRules = [rule]

        RecurringGenerator.generateDue(context: context)
        RecurringGenerator.generateDue(context: context)
        let generated = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(generated.count, 1)
        XCTAssertEqual(generated.first?.accountName, "信用卡")
        XCTAssertEqual(generated.first?.status, .pending)
    }

    // MARK: - 月尾／逾期還款日

    func testCardDueDay31ClampsAndOverdueWindow() {
        var card = CardRule(name: "信用卡")
        card.statementDay = 10
        card.dueDay = 31
        // 2 月夾 28；3 月 1 號未還照顯示逾期嗰期。
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: card, reference: date(2027, 2, 25), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: card, reference: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(
            CardRepaymentHelper.daysUntilDue(
                for: card, reference: date(2027, 3, 1), calendar: calendar),
            -1)
        // 逾期超過 14 日跳去今期（3 月 31，唔漂移做 28）。
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: card, reference: date(2027, 3, 20), calendar: calendar),
            calendar.startOfDay(for: date(2027, 3, 31)))
        // 逾期嗰期還咗，3 月 1 號就跟 3 月 31 嗰期。
        CardRepaymentHelper.markPaid(
            rule: card, dueDate: date(2027, 2, 28), calendar: calendar)
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: card, reference: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 3, 31)))
    }

    func testCardNotificationPlanMonthEndCatchUp() {
        var card = CardRule(name: "信用卡")
        card.statementDay = 10
        card.dueDay = 31
        CardRepaymentHelper.setRemindDaysList([3], for: card)
        // 2 月 25 朝早 10 點：還款日夾 2 月 28，提前 3 日即係
        // 今日 9 點已過 -> catch-up 補排一次，identifier 跟夾後日期。
        let plan = CardRepaymentHelper.notificationPlan(
            rule: card, reference: date(2027, 2, 25, hour: 10),
            calendar: calendar)
        let dueItems = plan.filter { !$0.isStatement }
        XCTAssertEqual(dueItems.first?.dueDate,
                       calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(dueItems.first?.isCatchUp, true)
        XCTAssertTrue(dueItems.first?.identifier.hasSuffix("|2027-02-28") ?? false)
        XCTAssertEqual(dueItems.first?.daysBeforeDue, 3)
        // 之後週期返 31／夾 30，唔漂移。
        XCTAssertEqual(
            dueItems.dropFirst().map { $0.dueDate },
            [calendar.startOfDay(for: date(2027, 3, 31)),
             calendar.startOfDay(for: date(2027, 4, 30))])
        // 補排過就唔再補（同一 identifier 去重）。
        CardRepaymentHelper.markCatchUpNotified(
            identifier: dueItems.first?.identifier ?? "",
            reference: date(2027, 2, 25, hour: 10), calendar: calendar)
        let replanned = CardRepaymentHelper.notificationPlan(
            rule: card, reference: date(2027, 2, 25, hour: 11),
            calendar: calendar)
        XCTAssertFalse(replanned.contains { $0.isCatchUp && !$0.isStatement })
    }

    // MARK: - 月尾訂閱到期日（回歸）

    func testSubscriptionMonthEndAnchorPreserved() {
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        rule.frequencyRaw = "monthly"
        rule.anchorDay = 31
        rule.nextDate = date(2027, 1, 31)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: rule, from: date(2027, 2, 15), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: rule, from: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 3, 31)))
        var yearly = RecurringRule(merchant: "年費", amountMinor: 12000)
        yearly.frequencyRaw = "yearly"
        yearly.anchorDay = 29
        yearly.nextDate = date(2028, 2, 29)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: yearly, from: date(2029, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2030, 2, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(
                for: yearly, from: date(2032, 1, 1), calendar: calendar),
            calendar.startOfDay(for: date(2032, 2, 29)))
    }

    // MARK: - Reset 互動

    func testResetKeysCoverRecurringCardHiddenState() {
        for key in ["recurringRules", "recurringRuleFrequency",
                    "cardRules", "cardRepaymentRemindDays",
                    "cardRepaymentRemindDaysList",
                    "cardRepaymentPaidCycles",
                    "cardReminderCatchUpNotified",
                    "hiddenAccounts", "accountResetSchedules",
                    "subscriptionRadarIgnoredKeys",
                    "subscriptionReminderHiddenKeys",
                    "subscriptionReminderEnabled",
                    "subscriptionRuleExpiryDates",
                    "featureSubscriptionsEnabled"] {
            XCTAssertTrue(DataResetter.resetKeys.contains(key), key)
        }
    }
}
