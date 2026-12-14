import XCTest
import SwiftData
import UserNotifications
@testable import AutoLedgerHK

/// Overnight round17 通知／提醒審核（合成資料，唔含真實個人資料）。
///
/// 修咗嘅 bug（測試有對應回歸）：
/// (1) 系統授權未決定（notDetermined）同被拒一樣彈唔到通知，
///     但以前只有 denied 擋 marker 消耗：預算／異常／卡 catch-up
///     喺未答授權框嗰陣靜靜消失，開返授權都唔再提醒。
/// (2) 空白／padded 卡名、商戶名（還原／匯入／捷徑寫入）令
///     通知／banner 出空白名，padded「信用卡」英文介面譯唔到；
///     新增卡全空白名以前撳得到（UI 閘門，呢度測文字層）。
/// (3) 訂閱提醒 padded " Daily " 認唔到照日日 nag；
///     padded 貨幣令隱藏 key 對唔上、提醒重現。
/// (4) 已還週期 key 無清理、無限增長（其他 marker 早已清理）。
/// (5) 確認／編輯非今個月交易會觸發今月預算提醒兼消耗 marker，
///     嗰筆根本冇改變今月總額。
/// 掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class OvernightRound17NotificationReminderTests: XCTestCase {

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
    private var savedBudgetAlertKeys: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "currentLedger",
        "notificationsEnabled", "overBudgetAlertsEnabled", "monthlyBudgetHKD",
        "anomalyThresholdHKD", "cardRepaymentPaidCycles",
        "anomalyNotifiedFingerprints"
    ]

    override func setUp() {
        super.setUp()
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
        UserDefaults.standard.removeObject(forKey: NotificationHelper.anomalyNotifiedKey)
        NotificationHelper.lastKnownAuthorizationDenied = false
        NotificationHelper.lastKnownAuthorizationUnavailable = false
    }

    override func tearDown() {
        NotificationHelper.lastKnownAuthorizationDenied = false
        NotificationHelper.lastKnownAuthorizationUnavailable = false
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

    // MARK: - 授權未決定唔消耗 marker

    func testCanDeliverImmediatelyStatuses() {
        XCTAssertTrue(NotificationHelper.canDeliverImmediately(status: .authorized))
        XCTAssertTrue(NotificationHelper.canDeliverImmediately(status: .provisional))
        XCTAssertTrue(NotificationHelper.canDeliverImmediately(status: .ephemeral))
        // 未決定同被拒一樣而家彈唔到。
        XCTAssertFalse(NotificationHelper.canDeliverImmediately(status: .notDetermined))
        XCTAssertFalse(NotificationHelper.canDeliverImmediately(status: .denied))
        // 擷取通知判定同一個標準。
        XCTAssertEqual(
            NotificationHelper.canScheduleCaptureNotification(status: .notDetermined),
            NotificationHelper.canDeliverImmediately(status: .notDetermined))
    }

    @MainActor
    func testMarkersNotConsumedWhenAuthorizationUnavailable() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        UserDefaults.standard.set(1000.0, forKey: "monthlyBudgetHKD")
        FeatureStore.anomalyThresholdHKD = 5000
        let transaction = LedgerTransaction(
            amountMinor: 600000, currencyCode: "HKD", direction: .expense,
            merchant: "測試商戶", category: .other, fingerprint: "r17-unavailable",
            source: .manual, status: .confirmed, accountName: "現金")
        transaction.ledgerName = "個人"
        context.insert(transaction)
        try context.save()
        let budgetKey = NotificationHelper.budgetAlertKey(
            monthKey: LedgerFormat.monthKey(Date()),
            ledgerName: "個人", budgetHKDMinor: 100000)

        // 未決定（denied 係 false、unavailable 係 true）：
        // 以前會消耗 marker，而家唔消耗。
        NotificationHelper.lastKnownAuthorizationUnavailable = true
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: budgetKey), 0)
        XCTAssertFalse((UserDefaults.standard.stringArray(
            forKey: NotificationHelper.anomalyNotifiedKey) ?? []).contains("r17-unavailable"))

        // 授權批咗之後同一筆再 check：提醒照出、marker 先記。
        NotificationHelper.lastKnownAuthorizationUnavailable = false
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: budgetKey), 2)
        XCTAssertTrue((UserDefaults.standard.stringArray(
            forKey: NotificationHelper.anomalyNotifiedKey) ?? []).contains("r17-unavailable"))
    }

    // MARK: - 空白／padded 卡名、商戶名

    func testCardReminderBodyBlankAndPaddedName() {
        FeatureStore.appLanguage = "zh-Hant"
        XCTAssertEqual(
            NotificationHelper.cardReminderBody(cardName: "   ", isStatement: false, daysBeforeDue: 1),
            "信用卡 仲有 1 日還款到期，記得還款。")
        XCTAssertEqual(
            NotificationHelper.cardReminderBody(cardName: " 測試卡 ", isStatement: true, daysBeforeDue: 0),
            "測試卡 今日截數，留意今期結欠。")
        FeatureStore.appLanguage = "en"
        XCTAssertEqual(
            NotificationHelper.cardReminderBody(cardName: "", isStatement: false, daysBeforeDue: 0),
            "Credit card payment is due today. Don't forget to pay.")
        // displayCardName：padded 預設卡名英文介面譯得到，空白有 fallback。
        XCTAssertEqual(NotificationHelper.displayCardName(" 信用卡 "), "Credit Card")
        XCTAssertEqual(NotificationHelper.displayCardName("  "), "Credit card")
        FeatureStore.appLanguage = "zh-Hant"
        XCTAssertEqual(NotificationHelper.displayCardName(" 信用卡 "), "信用卡")
        XCTAssertEqual(NotificationHelper.displayCardName(""), "信用卡")
        // DisplayNames 本身 trim（其他顯示位一齊受惠）。
        XCTAssertEqual(DisplayNames.localized(" 八達通 "), "八達通")
    }

    func testCaptureTextBlankAndPaddedMerchant() {
        func transaction(merchant: String, fingerprint: String) -> LedgerTransaction {
            LedgerTransaction(
                amountMinor: 6800, currencyCode: "HKD", direction: .expense,
                merchant: merchant, category: .other, fingerprint: fingerprint,
                source: .shortcut, status: .pending, accountName: "信用卡")
        }
        let blank = NotificationHelper.captureNotificationText(
            transaction: transaction(merchant: "  ", fingerprint: "r17-blank-merchant"))
        XCTAssertTrue(blank.body.hasSuffix("・未知商戶"), blank.body)
        let padded = NotificationHelper.captureNotificationText(
            transaction: transaction(merchant: " 測試商戶 ", fingerprint: "r17-padded-merchant"))
        XCTAssertTrue(padded.body.hasSuffix("・測試商戶"), padded.body)
        XCTAssertEqual(NotificationHelper.displayMerchant(""), "未知商戶")
        FeatureStore.appLanguage = "en"
        XCTAssertEqual(NotificationHelper.displayMerchant(" "), "Unknown merchant")
    }

    // MARK: - 訂閱提醒 padded 頻率／貨幣

    private func subscriptionRule(frequencyRaw: String = "monthly",
                                  currencyCode: String = "HKD",
                                  nextDate: Date? = nil) -> RecurringRule {
        RecurringRule(id: "r17-sub", merchant: "測試訂閱", amountMinor: 8800,
                      currencyCode: currencyCode, directionRaw: "expense",
                      dayOfMonth: 16, enabled: true,
                      frequencyRaw: frequencyRaw, nextDate: nextDate)
    }

    func testSubscriptionPaddedDailyExcluded() {
        let reference = date(2026, 12, 14)
        for frequency in [" Daily ", "DAILY", "daily"] {
            let rule = subscriptionRule(frequencyRaw: frequency,
                                        nextDate: date(2026, 12, 15))
            XCTAssertTrue(SubscriptionReminderLogic.items(
                rules: [rule], hiddenKeys: [], expiryDate: { _ in nil },
                reference: reference, calendar: calendar).isEmpty, frequency)
        }
        // padded monthly 照提醒，唔好誤殺。
        let monthly = subscriptionRule(frequencyRaw: " Monthly ",
                                       nextDate: date(2026, 12, 16))
        XCTAssertEqual(SubscriptionReminderLogic.items(
            rules: [monthly], hiddenKeys: [], expiryDate: { _ in nil },
            reference: reference, calendar: calendar).count, 1)
    }

    func testSubscriptionReminderKeyPaddedCurrency() {
        let padded = subscriptionRule(currencyCode: " hkd ")
        let clean = subscriptionRule(currencyCode: "HKD")
        XCTAssertEqual(
            SubscriptionReminderLogic.reminderKey(
                rule: padded, date: date(2026, 12, 16), isExpiry: false, calendar: calendar),
            SubscriptionReminderLogic.reminderKey(
                rule: clean, date: date(2026, 12, 16), isExpiry: false, calendar: calendar))
    }

    // MARK: - 已還週期清理

    func testPrunedPaidCycleKeys() {
        let keys: Set<String> = [
            "card-a|2025-01-15",   // 過咗 400 日，清
            "card-a|2026-11-15",   // 近期，留
            "card-a|2027-01-15",   // 未來，留
            "唔知咩格式"           // 解析唔到，留（寧願唔重彈）
        ]
        XCTAssertEqual(
            CardRepaymentHelper.prunedPaidCycleKeys(
                keys, reference: date(2026, 12, 15), calendar: calendar),
            ["card-a|2026-11-15", "card-a|2027-01-15", "唔知咩格式"])
    }

    func testMarkPaidPrunesOldCyclesKeepsCurrent() {
        let rule = CardRule(id: "r17-card", name: "測試卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.paidCycleKeys = ["r17-card|2025-01-15", "other|2026-11-15"]
        CardRepaymentHelper.markPaid(rule: rule, dueDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(CardRepaymentHelper.paidCycleKeys,
                       ["other|2026-11-15", "r17-card|2026-12-15"])
        XCTAssertTrue(CardRepaymentHelper.isPaid(
            rule: rule, dueDate: date(2026, 12, 15), calendar: calendar))
    }

    // MARK: - 非今月交易唔觸發今月預算提醒

    @MainActor
    func testOldMonthTransactionDoesNotConsumeBudgetAlert() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        UserDefaults.standard.set(1000.0, forKey: "monthlyBudgetHKD")
        FeatureStore.anomalyThresholdHKD = 100000 // 異常門檻拉高，唔干擾
        let budgetKey = NotificationHelper.budgetAlertKey(
            monthKey: LedgerFormat.monthKey(Date()),
            ledgerName: "個人", budgetHKDMinor: 100000)

        func expense(_ minor: Int, daysAgo: Int, fingerprint: String) -> LedgerTransaction {
            let transaction = LedgerTransaction(
                createdAt: Date().addingTimeInterval(-Double(daysAgo) * 86400),
                amountMinor: minor, currencyCode: "HKD", direction: .expense,
                merchant: "測試商戶", category: .other, fingerprint: fingerprint,
                source: .manual, status: .confirmed, accountName: "現金")
            transaction.ledgerName = "個人"
            context.insert(transaction)
            return transaction
        }

        // 今月已用 85%（未經 check 觸發），跟住確認／編輯一筆
        // 40 日前嘅舊交易：以前會彈今月 80% 提醒兼消耗 marker。
        _ = expense(85000, daysAgo: 0, fingerprint: "r17-current-spend")
        let old = expense(100, daysAgo: 40, fingerprint: "r17-old-edit")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: old)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: budgetKey), 0)

        // 今月交易觸發：照彈 80% 級別。
        let current = expense(100, daysAgo: 0, fingerprint: "r17-current-trigger")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: current)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: budgetKey), 1)
    }
}
