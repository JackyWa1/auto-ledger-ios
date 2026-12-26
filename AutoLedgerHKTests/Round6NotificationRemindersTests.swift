import XCTest
import SwiftData
import UserNotifications
@testable import AutoLedgerHK

/// Round6 通知／提醒審核（合成資料，唔含真實個人資料）。
///
/// 新增／修復：
/// (1) 每張卡多個還款提醒日數（例如 7 日前＋1 日前＋當日）：
///     新 sidecar 儲存，舊單值 key 同步最早提醒，舊備份／舊版
///     app 照讀；最早提醒沿用舊 identifier，升級唔重彈 catch-up；
///     已過多個提醒只補排最近嗰個，唔一次彈幾個。
/// (2) 系統授權被拒：UI 改去 iOS 設定（authorizationAction），
///     預算／異常去重 marker 唔喺明知彈唔到嗰陣消耗，
///     卡 catch-up 唔排唔消耗 marker。
/// (3) 開「隱藏結餘」清走通知中心含金額舊通知（classifier）。
/// (4) 卡提醒內文英文單數 day、卡名跟語言；訂閱隱藏 key 清理。
final class Round6NotificationRemindersTests: XCTestCase {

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
        "appLanguage", "hideBalances", "faceIDEnabled", "displayCurrency", "currentLedger",
        "notificationsEnabled", "captureNotificationsEnabled",
        "overBudgetAlertsEnabled", "monthlyBudgetHKD",
        "anomalyThresholdHKD", "cardRepaymentPaidCycles", "cardRepaymentRemindDays",
        "cardRepaymentRemindDaysList", "cardReminderCatchUpNotified",
        "anomalyNotifiedFingerprints"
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
        FeatureStore.faceIDEnabled = false
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.currentLedger = "個人"
        FeatureStore.notificationsEnabled = true
        FeatureStore.overBudgetAlertsEnabled = true
        UserDefaults.standard.set(0.0, forKey: "monthlyBudgetHKD")
        CardRepaymentHelper.paidCycleKeys = []
        CardRepaymentHelper.remindDaysByRuleID = [:]
        CardRepaymentHelper.remindDaysListByRuleID = [:]
        CardRepaymentHelper.catchUpNotifiedIdentifiers = []
        UserDefaults.standard.removeObject(forKey: NotificationHelper.anomalyNotifiedKey)
        NotificationHelper.lastKnownAuthorizationDenied = false
    }

    override func tearDown() {
        NotificationHelper.lastKnownAuthorizationDenied = false
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    // MARK: - 多提醒日數：正規化／儲存相容

    func testNormalizedRemindDaysList() {
        XCTAssertEqual(CardRepaymentHelper.normalizedRemindDaysList([1, 7, 7, 0]), [7, 1, 0])
        XCTAssertEqual(CardRepaymentHelper.normalizedRemindDaysList([99, -3]), [14, 0])
        XCTAssertEqual(CardRepaymentHelper.normalizedRemindDaysList([]),
                       [CardRepaymentHelper.defaultRemindDays])
        // 封頂 3 個，保留最早嗰啲。
        XCTAssertEqual(CardRepaymentHelper.normalizedRemindDaysList([14, 7, 3, 1, 0]), [14, 7, 3])
    }

    func testLegacySingleValueFallbackAndSync() {
        let rule = CardRule(id: "r6-legacy", name: "舊卡", statementDay: 25, dueDay: 15)
        // 升級前只有舊單值：清單 fallback 返嗰個值，行為不變。
        CardRepaymentHelper.remindDaysByRuleID = ["r6-legacy": 5]
        XCTAssertEqual(CardRepaymentHelper.remindDaysList(for: rule), [5])
        XCTAssertEqual(CardRepaymentHelper.remindDays(for: rule), 5)

        // 設定多值：舊單值同步做最早提醒（舊版 app／舊備份照提醒）。
        CardRepaymentHelper.setRemindDaysList([1, 7, 0], for: rule)
        XCTAssertEqual(CardRepaymentHelper.remindDaysList(for: rule), [7, 1, 0])
        XCTAssertEqual(CardRepaymentHelper.remindDaysByRuleID["r6-legacy"], 7)
        XCTAssertEqual(CardRepaymentHelper.remindDays(for: rule), 7)

        // 舊單值 API 設定：sidecar 同步做單元素，唔留舊多值。
        CardRepaymentHelper.setRemindDays(2, for: rule)
        XCTAssertEqual(CardRepaymentHelper.remindDaysList(for: rule), [2])
        XCTAssertEqual(CardRepaymentHelper.remindDaysByRuleID["r6-legacy"], 2)
    }

    func testRemindDaysListStorageSanitizes() {
        CardRepaymentHelper.remindDaysListByRuleID = [
            "a": [3, 3, 99, 1, 0, 7],
            "b": []
        ]
        XCTAssertEqual(CardRepaymentHelper.remindDaysListByRuleID["a"], [14, 7, 3])
        XCTAssertNil(CardRepaymentHelper.remindDaysListByRuleID["b"])
    }

    // MARK: - 多提醒通知計劃

    func testMultiRemindPlanIdentifiersAndFireDates() {
        let rule = CardRule(id: "r6-multi", name: "多提醒卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.setRemindDaysList([7, 1, 0], for: rule)
        // 12-01 朝早：今期還款 12-15，三個提醒全部喺未來。
        let plan = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: date(2026, 12, 1, hour: 8), calendar: calendar)
        let dueItems = plan.filter { $0.identifier.hasPrefix("card-due-r6-multi|2026-12-15") }
        XCTAssertEqual(dueItems.map(\.identifier), [
            "card-due-r6-multi|2026-12-15",       // 最早（7 日前）沿用舊格式
            "card-due-r6-multi|2026-12-15|d1",
            "card-due-r6-multi|2026-12-15|d0"
        ])
        XCTAssertEqual(dueItems.map(\.daysBeforeDue), [7, 1, 0])
        XCTAssertTrue(dueItems.allSatisfy { !$0.isCatchUp })
        XCTAssertEqual(dueItems.map { calendar.component(.day, from: $0.fireDate) }, [8, 14, 15])
        XCTAssertTrue(dueItems.allSatisfy { calendar.component(.hour, from: $0.fireDate) == 9 })
        // 全計劃 identifier 唯一、按時間排序（relaunch 重排唔重複）。
        XCTAssertEqual(Set(plan.map(\.identifier)).count, plan.count)
        XCTAssertEqual(plan.map(\.fireDate), plan.map(\.fireDate).sorted())
    }

    func testMultiRemindCatchUpOnlyMostRecentOnce() {
        let rule = CardRule(id: "r6-catchup", name: "補排卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.setRemindDaysList([7, 3, 1], for: rule)
        // 12-14 正午：7 日前同 3 日前提醒已過，1 日前（聽日還款，
        // 提醒係今日 9 點）都過咗——只補排最近嗰個（d1）一次，
        // 唔一次彈三個。
        let reference = date(2026, 12, 14)
        let plan = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: reference, calendar: calendar)
        let catchUps = plan.filter { $0.isCatchUp && !$0.isStatement }
        XCTAssertEqual(catchUps.map(\.identifier), ["card-due-r6-catchup|2026-12-15|d1"])
        XCTAssertEqual(catchUps.first?.daysBeforeDue, 1) // 實際剩 1 日

        // marker 記低之後唔再補排，亦唔跌返去補排舊嗰啲。
        CardRepaymentHelper.markCatchUpNotified(
            identifier: "card-due-r6-catchup|2026-12-15|d1",
            reference: reference, calendar: calendar)
        let replanned = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: reference, calendar: calendar)
        XCTAssertFalse(replanned.contains {
            $0.isCatchUp && $0.identifier.hasPrefix("card-due-r6-catchup|2026-12-15")
        })

        // keep 集合（ignoring markers）包晒三個已過提醒 identifier，
        // 已送達嘅唔會俾 refresh 誤清。
        let keep = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: reference, calendar: calendar,
            ignoringCatchUpMarkers: true)
        let keepIDs = Set(keep.map(\.identifier))
        XCTAssertTrue(keepIDs.contains("card-due-r6-catchup|2026-12-15"))
        XCTAssertTrue(keepIDs.contains("card-due-r6-catchup|2026-12-15|d3"))
        XCTAssertTrue(keepIDs.contains("card-due-r6-catchup|2026-12-15|d1"))
    }

    func testPruneCatchUpWithMultiSuffix() {
        let identifiers: Set<String> = [
            "card-due-a|2026-09-01|d1",  // 過咗 40 日，清（日期唔喺尾段）
            "card-due-a|2026-12-15|d1",  // 近期，留
            "card-due-a|2026-09-01"      // 舊格式過期，清
        ]
        let pruned = CardRepaymentHelper.prunedCatchUpIdentifiers(
            identifiers, reference: date(2026, 12, 14), calendar: calendar)
        XCTAssertEqual(pruned, ["card-due-a|2026-12-15|d1"])
    }

    func testMultiRemindPaidCycleSkipsAll() {
        let rule = CardRule(id: "r6-paid", name: "已還卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.setRemindDaysList([7, 1], for: rule)
        CardRepaymentHelper.markPaid(rule: rule, dueDate: date(2026, 12, 15), calendar: calendar)
        let plan = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: date(2026, 12, 1, hour: 8), calendar: calendar)
        XCTAssertFalse(plan.contains { $0.identifier.hasPrefix("card-due-r6-paid|2026-12-15") })
        XCTAssertTrue(plan.contains { $0.identifier == "card-due-r6-paid|2027-01-15" })
    }

    // MARK: - 備份相容

    func testBackupDecodeOldAndNewRemindDays() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // 舊備份：只有單值，list 係 nil。
        let old = try decoder.decode(
            LedgerBackupFile.self,
            from: Data(#"{"version":4,"cardRemindDays":{"r6":5}}"#.utf8))
        XCTAssertEqual(old.cardRemindDays, ["r6": 5])
        XCTAssertNil(old.cardRemindDaysList)
        // 新備份：兩個欄都有。
        let new = try decoder.decode(
            LedgerBackupFile.self,
            from: Data(#"{"version":4,"cardRemindDays":{"r6":7},"cardRemindDaysList":{"r6":[7,1,0]}}"#.utf8))
        XCTAssertEqual(new.cardRemindDaysList, ["r6": [7, 1, 0]])
    }

    func testBackupRestoreOverwriteOldClearsSidecarAndMergeKeepsExisting() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rule = CardRule(id: "r6", name: "備份卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.setRemindDaysList([7, 1], for: rule)

        // 覆寫還原舊備份（只有單值 5）：sidecar 清走，單值生效。
        let old = try decoder.decode(
            LedgerBackupFile.self,
            from: Data(#"{"version":4,"cardRemindDays":{"r6":5}}"#.utf8))
        BackupHelper.applyRestoredSettings(old, mode: .overwrite)
        XCTAssertEqual(CardRepaymentHelper.remindDaysList(for: rule), [5])

        // 合併：現有設定優先，入嚟嘅多值唔遮住現有單值；
        // 未設定過嘅卡先補入。
        let incoming = try decoder.decode(
            LedgerBackupFile.self,
            from: Data(#"{"version":4,"cardRemindDaysList":{"r6":[7,1],"other":[3,0]}}"#.utf8))
        BackupHelper.applyRestoredSettings(incoming, mode: .merge)
        XCTAssertEqual(CardRepaymentHelper.remindDaysList(for: rule), [5])
        XCTAssertEqual(CardRepaymentHelper.remindDaysListByRuleID["other"], [3, 0])
    }

    // MARK: - 授權被拒

    func testAuthorizationAction() {
        XCTAssertEqual(NotificationHelper.authorizationAction(status: .notDetermined), .request)
        XCTAssertEqual(NotificationHelper.authorizationAction(status: .denied), .openSettings)
        XCTAssertEqual(NotificationHelper.authorizationAction(status: .authorized), .none)
        XCTAssertEqual(NotificationHelper.authorizationAction(status: .provisional), .none)
        XCTAssertEqual(NotificationHelper.authorizationAction(status: .ephemeral), .none)
    }

    /// 擷取通知（RecordTransactionIntent 背景入待確認）：只有系統已授權
    /// 先排本機通知；未決定／被拒唔排亦唔喺 Intent 彈授權框，
    /// 授權只喺設定頁開掣／開 app 嗰陣要求。開關預設開。
    func testCaptureNotificationSchedulesOnlyWhenAuthorized() {
        XCTAssertTrue(NotificationHelper.canScheduleCaptureNotification(status: .authorized))
        XCTAssertTrue(NotificationHelper.canScheduleCaptureNotification(status: .provisional))
        XCTAssertTrue(NotificationHelper.canScheduleCaptureNotification(status: .ephemeral))
        XCTAssertFalse(NotificationHelper.canScheduleCaptureNotification(status: .notDetermined))
        XCTAssertFalse(NotificationHelper.canScheduleCaptureNotification(status: .denied))

        UserDefaults.standard.removeObject(forKey: "captureNotificationsEnabled")
        XCTAssertTrue(FeatureStore.captureNotificationsEnabled, "擷取時通知預設要開")
        FeatureStore.captureNotificationsEnabled = false
        XCTAssertFalse(FeatureStore.captureNotificationsEnabled)
    }

    func testCaptureNotificationPendingTextHKAmountAndMerchant() {
        let transaction = LedgerTransaction(
            amountMinor: 6800, currencyCode: "HKD", direction: .expense,
            merchant: "測試商戶", category: .other, fingerprint: "r6-pending-text",
            source: .shortcut, status: .pending, accountName: "信用卡")
        let text = NotificationHelper.captureNotificationText(transaction: transaction)
        XCTAssertEqual(text.title, "已記錄待確認")
        XCTAssertTrue(text.body.contains("HK$68.00"), text.body)
        XCTAssertTrue(text.body.contains("測試商戶"), text.body)
    }

    @MainActor
    func testBudgetAnomalyMarkersNotConsumedWhenDenied() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        UserDefaults.standard.set(1000.0, forKey: "monthlyBudgetHKD")
        FeatureStore.anomalyThresholdHKD = 5000
        let transaction = LedgerTransaction(
            amountMinor: 600000, currencyCode: "HKD", direction: .expense,
            merchant: "測試商戶", category: .other, fingerprint: "r6-denied",
            source: .manual, status: .confirmed, accountName: "現金")
        transaction.ledgerName = "個人"
        context.insert(transaction)
        try context.save()
        let budgetKey = NotificationHelper.budgetAlertKey(
            monthKey: LedgerFormat.monthKey(Date()),
            ledgerName: "個人", budgetHKDMinor: 100000)

        // 明知被拒：唔消耗異常／預算 marker。
        NotificationHelper.lastKnownAuthorizationDenied = true
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: budgetKey), 0)
        XCTAssertFalse((UserDefaults.standard.stringArray(
            forKey: NotificationHelper.anomalyNotifiedKey) ?? []).contains("r6-denied"))

        // 開返授權後同一筆再 check：提醒照出、marker 先記。
        NotificationHelper.lastKnownAuthorizationDenied = false
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: budgetKey), 2)
        XCTAssertTrue((UserDefaults.standard.stringArray(
            forKey: NotificationHelper.anomalyNotifiedKey) ?? []).contains("r6-denied"))
    }

    // MARK: - 隱藏結餘／文字

    func testAmountBearingIdentifierClassifier() {
        XCTAssertTrue(NotificationHelper.isAmountBearingIdentifier("capture-abc"))
        XCTAssertTrue(NotificationHelper.isAmountBearingIdentifier("anomaly-abc"))
        XCTAssertTrue(NotificationHelper.isAmountBearingIdentifier("budgetAlerted-2026-12-x-100"))
        XCTAssertTrue(NotificationHelper.isAmountBearingIdentifier("record-success-abc"))
        // 卡提醒冇金額，開隱藏結餘唔清。
        XCTAssertFalse(NotificationHelper.isAmountBearingIdentifier("card-due-a|2026-12-15"))
        XCTAssertFalse(NotificationHelper.isAmountBearingIdentifier("card-statement-a|2026-12-10"))
    }

    func testCardReminderBodyZhEn() {
        FeatureStore.appLanguage = "en"
        XCTAssertEqual(
            NotificationHelper.cardReminderBody(cardName: "Credit Card", isStatement: false, daysBeforeDue: 1),
            "Credit Card payment is due in 1 day. Don't forget to pay.")
        XCTAssertEqual(
            NotificationHelper.cardReminderBody(cardName: "Credit Card", isStatement: false, daysBeforeDue: 7),
            "Credit Card payment is due in 7 days. Don't forget to pay.")
        XCTAssertEqual(
            NotificationHelper.cardReminderBody(cardName: "Credit Card", isStatement: false, daysBeforeDue: 0),
            "Credit Card payment is due today. Don't forget to pay.")
        FeatureStore.appLanguage = "zh-Hant"
        XCTAssertEqual(
            NotificationHelper.cardReminderBody(cardName: "信用卡", isStatement: false, daysBeforeDue: 1),
            "信用卡 仲有 1 日還款到期，記得還款。")
        XCTAssertTrue(NotificationHelper.cardReminderBody(
            cardName: "信用卡", isStatement: true, daysBeforeDue: 0).contains("今日截數"))
    }

    func testShortcutDialogMasksUntrustedSummaryAndKeepsStatus() {
        for language in ["zh-Hant", "en"] {
            FeatureStore.appLanguage = language
            for (review, automatic) in [(false, true), (false, false), (true, false)] {
                let summary = "HK$38.00・Test Shop"
                let outcome = ImportOutcome.inserted(
                    summary: summary, needsReview: review, autoConfirmed: automatic)
                let status = automatic ? AppLanguage.text("已自動確認入帳", "Auto-confirmed")
                    : (review ? AppLanguage.text("請核對", "please check")
                        : AppLanguage.text("已加入待確認", "Added to pending"))
                for hide in [false, true] {
                    for lock in [false, true] {
                        FeatureStore.hideBalances = hide
                        FeatureStore.faceIDEnabled = lock
                        XCTAssertTrue(outcome.shortcutDialogText.contains(status))
                        XCTAssertEqual(outcome.shortcutDialogText.contains("****"), hide || lock)
                        XCTAssertEqual(outcome.shortcutDialogText.contains(summary), !(hide || lock))
                        XCTAssertEqual(outcome.dialogText.contains(summary), !hide)
                        XCTAssertEqual(ImportOutcome.duplicate.shortcutDialogText, ImportOutcome.duplicate.dialogText)
                    }
                }
            }
        }
    }

    func testProtectedNotificationHidesMerchantAndLedgerToo() {
        let transaction = LedgerTransaction(
            amountMinor: 3800, currencyCode: "HKD", direction: .expense,
            merchant: "測試 HK$1,889.00 ••••1234", category: .other, fingerprint: "r6-private-capture",
            source: .shortcut, status: .pending, accountName: "信用卡")
        transaction.ledgerName = "測試私人帳本 HK$77"
        let ready = RecordSuccessToast.from(transaction)
        for hide in [false, true] {
            for lock in [false, true] {
                FeatureStore.hideBalances = hide
                FeatureStore.faceIDEnabled = lock
                let capture = NotificationHelper.captureNotificationText(transaction: transaction)
                XCTAssertEqual(capture.title, "已記錄待確認")
                let bodies = ["capture-test", "record-success-a", "budgetAlerted-1", "anomaly-a"].map {
                    NotificationHelper.protectedNotificationBody("測試 HK$38.00", identifier: $0)
                } + [capture.body]
                for text in bodies {
                    if hide || lock {
                        XCTAssertTrue(text.contains("****"))
                        for token in ["測試", "38.00", "1,889", "1234", "77"] {
                            XCTAssertFalse(text.contains(token), text)
                        }
                    } else {
                        XCTAssertTrue(text.contains("38.00"), text)
                    }
                }
                if hide {
                    XCTAssertEqual(ready.message, "****")
                    XCTAssertEqual(RecordSuccessToast.from(transaction).message, "****")
                }
                XCTAssertEqual(NotificationHelper.protectedNotificationBody(
                    "卡還款提醒", identifier: "card-reminder-1"), "卡還款提醒")
            }
        }
    }

    func testCaptureTextMaskedWhenHideBalances() {
        let transaction = LedgerTransaction(
            amountMinor: 12345, currencyCode: "HKD", direction: .expense,
            merchant: "測試商戶", category: .other, fingerprint: "r6-mask",
            source: .shortcut, status: .pending, accountName: "信用卡")
        FeatureStore.hideBalances = true
        let masked = NotificationHelper.captureNotificationText(transaction: transaction)
        XCTAssertTrue(masked.body.contains("****"))
        XCTAssertFalse(masked.body.contains("123"))
        FeatureStore.hideBalances = false
        let shown = NotificationHelper.captureNotificationText(transaction: transaction)
        XCTAssertFalse(shown.body.contains("****"))
    }

    // MARK: - 訂閱隱藏 key 清理

    func testPrunedSubscriptionHiddenKeys() {
        let keys: Set<String> = [
            "sub|due|2026-09-01|8800|HKD",   // 新格式過期，清
            "sub|2026-09-01|8800",           // 舊格式過期，清
            "sub|due|2026-12-16|8800|HKD",   // 近期，留
            "唔知咩格式"                      // 解析唔到，留
        ]
        let pruned = SubscriptionReminderLogic.prunedHiddenKeys(
            keys, reference: date(2026, 12, 14), calendar: calendar)
        XCTAssertEqual(pruned, ["sub|due|2026-12-16|8800|HKD", "唔知咩格式"])
    }
}
