import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round139 單帳本共享備份 scope 審計：
/// - 以前目前帳本匯出淨係篩交易同帳本名，期初結餘（全部
///   戶口）、每月備註、月預算、信任商戶、商戶學習規則、
///   卡規則連尾號、儲蓄目標、訂閱 sidecar、偏好設定全部
///   照入共享檔，洩漏全局數據；接收者合併會 union 入自己
///   部機，揀覆寫更加成份設定俾人取代、帳本清單縮到得
///   返共享嗰個。
/// - 而家：exportScope 欄寫明範圍；單帳本檔只留該帳本
///   交易＋交易用到嘅自訂分類／標籤／自訂戶口名，全局
///   設定剝走；接收端就算揀覆寫都只覆寫交易編輯，設定
///   強制合併，檔案夾帶嘅全局設定同其他帳本交易忽略。
/// - 完整備份（allLedgers／舊檔冇 exportScope）語意不變。
final class OvernightRound139SharedLedgerScopeTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "customAccounts",
        "ledgerNames", "currentLedger", "openingBalances", "customCategories",
        "recurringRules", "cardRules", "savingsGoals",
        "learnedMerchantMap", "cardAccountMap", "allTags", "transactionTags",
        "monthlyBudgetHKD", "monthlyNote-2026-12",
        "trustedMerchants", "autoConfirmThresholdHKD", "anomalyThresholdHKD",
        "exchangeRates", "subscriptionRadarIgnoredKeys",
        "subscriptionReminderHiddenKeys", "subscriptionRuleExpiryDates",
        "subscriptionReminderEnabled", "cardRepaymentRemindDays",
        "cardRepaymentRemindDaysList", "cardRepaymentPaidCycles",
        "recurringRuleFrequency", "hiddenAccounts", "accountResetSchedules",
        "dateFormat", "showTransactionTime", "appearance",
        "notificationsEnabled", "captureNotificationsEnabled",
        "overBudgetAlertsEnabled", "featureTagsEnabled", "featureNotesEnabled",
        "featureDailyNotesEnabled", "featureCalendarEnabled",
        "featureBudgetEnabled", "featureSubscriptionsEnabled",
        "aiAutoClassifyEnabled", "categoryBudgetsHKD"
    ]
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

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
    }

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        return context
    }

    private func txn(fingerprint: String, ledger: String,
                     amountMinor: Int = 12800,
                     account: String = "家庭戶口") -> LedgerTransaction {
        let transaction = LedgerTransaction(
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: .expense, merchant: "惠康", category: .supermarket,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: account)
        transaction.ledgerName = ledger
        return transaction
    }

    /// 傳送者狀態：全局設定全部有辨識度嘅值，洩漏一睇就知。
    private func seedSenderState() {
        FeatureStore.ledgers = ["個人", "家庭", "生意"]
        FeatureStore.currentLedger = "家庭"
        FeatureStore.openingBalances = ["秘密戶口XYZ": 9_999_900]
        FeatureStore.customCategories = [
            CustomCategory(name: "買餸分類", icon: "cart", colorHex: "#111111"),
            CustomCategory(name: "未用分類XYZ", icon: "x", colorHex: "#222222")
        ]
        FeatureStore.recurringRules = [
            RecurringRule(merchant: "定期XYZ", amountMinor: 50000)
        ]
        FeatureStore.cardRules = [
            CardRule(name: "卡XYZ", statementDay: 10, dueDay: 25,
                     cashbackPercent: 2, last4: "9876")
        ]
        FeatureStore.savingsGoals = [
            SavingsGoal(name: "目標XYZ", targetMinor: 1_000_000,
                        savedMinor: 500_000)
        ]
        FeatureStore.learnedMap = ["學習XYZ": "超市|秘密戶口XYZ"]
        FeatureStore.cardAccountMap = ["9876": "秘密戶口XYZ"]
        FeatureStore.trustedMerchants = ["信任商戶XYZ"]
        FeatureStore.hiddenAccounts = ["秘密戶口XYZ"]
        FeatureStore.accountResetSchedules = ["秘密戶口XYZ": "monthly"]
        UserDefaults.standard.set(
            ["家庭戶口", "未用戶口XYZ"], forKey: "customAccounts")
        UserDefaults.standard.set(8888.0, forKey: "monthlyBudgetHKD")
        UserDefaults.standard.set(
            "私人日記XYZ", forKey: "monthlyNote-2026-12")
        UserDefaults.standard.set(
            ["屋企", "未用標籤XYZ"], forKey: "allTags")
        SubscriptionRadarStore.ignoredKeys = ["訂閱XYZ"]
        CardRepaymentHelper.paidCycleKeys = ["卡XYZ|2026-12"]
    }

    /// 接收者狀態：自己嘅設定，唔可以俾共享檔郁。
    private func seedRecipientState() {
        FeatureStore.ledgers = ["個人", "生意"]
        FeatureStore.currentLedger = "個人"
        FeatureStore.openingBalances = ["現金": 123_400]
        FeatureStore.customCategories = [
            CustomCategory(name: "自己分類", icon: "s", colorHex: "#333333")
        ]
        FeatureStore.recurringRules = [
            RecurringRule(merchant: "自己定期", amountMinor: 11100)
        ]
        FeatureStore.cardRules = [
            CardRule(name: "自己卡", statementDay: 1, dueDay: 21,
                     cashbackPercent: 1, last4: "1111")
        ]
        FeatureStore.savingsGoals = [
            SavingsGoal(name: "自己目標", targetMinor: 200_000,
                        savedMinor: 10_000)
        ]
        FeatureStore.learnedMap = ["自己商戶": "餐飲|現金"]
        FeatureStore.trustedMerchants = ["自己信任"]
        FeatureStore.hiddenAccounts = ["自己隱藏戶口"]
        UserDefaults.standard.set(["自己戶口"], forKey: "customAccounts")
        UserDefaults.standard.set(9999.0, forKey: "monthlyBudgetHKD")
        UserDefaults.standard.set(
            "自己備註", forKey: "monthlyNote-2026-12")
        UserDefaults.standard.set(["自己標籤"], forKey: "allTags")
        SubscriptionRadarStore.ignoredKeys = ["自己訂閱"]
        CardRepaymentHelper.paidCycleKeys = ["自己卡|2026-12"]
        FeatureStore.hideBalances = false
    }

    private func assertRecipientSettingsIntact(
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(FeatureStore.openingBalances, ["現金": 123_400],
                       file: file, line: line)
        XCTAssertEqual(FeatureStore.recurringRules.map(\.merchant),
                       ["自己定期"], file: file, line: line)
        XCTAssertEqual(FeatureStore.cardRules.map(\.name), ["自己卡"],
                       file: file, line: line)
        XCTAssertEqual(FeatureStore.savingsGoals.map(\.name), ["自己目標"],
                       file: file, line: line)
        XCTAssertEqual(FeatureStore.learnedMap, ["自己商戶": "餐飲|現金"],
                       file: file, line: line)
        XCTAssertEqual(FeatureStore.trustedMerchants, ["自己信任"],
                       file: file, line: line)
        XCTAssertEqual(FeatureStore.hiddenAccounts, ["自己隱藏戶口"],
                       file: file, line: line)
        XCTAssertEqual(
            UserDefaults.standard.double(forKey: "monthlyBudgetHKD"), 9999,
            file: file, line: line)
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: "monthlyNote-2026-12"),
            "自己備註", file: file, line: line)
        XCTAssertEqual(SubscriptionRadarStore.ignoredKeys, ["自己訂閱"],
                       file: file, line: line)
        XCTAssertEqual(CardRepaymentHelper.paidCycleKeys,
                       ["自己卡|2026-12"], file: file, line: line)
        XCTAssertFalse(FeatureStore.hideBalances, file: file, line: line)
        // 帳本清單只可以加共享帳本，唔可以縮走自己嘅。
        XCTAssertTrue(FeatureStore.ledgers.contains("個人"),
                      file: file, line: line)
        XCTAssertTrue(FeatureStore.ledgers.contains("生意"),
                      file: file, line: line)
        XCTAssertTrue(FeatureStore.ledgers.contains("家庭"),
                      file: file, line: line)
    }

    // MARK: - 匯出邊界

    func testSingleLedgerExportStripsGlobalSettings() throws {
        seedSenderState()
        let family = txn(fingerprint: "r139-fam", ledger: "家庭")
        family.customCategoryName = "買餸分類"
        TagStore.setTags(["屋企"], for: family)
        let personal = txn(fingerprint: "r139-per", ledger: "個人")
        // caller 篩漏傳晒入嚟，匯出都要自己再篩。
        let data = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [family, personal], ledgerNames: ["家庭"],
            scope: .currentLedger))
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        for secret in ["秘密戶口XYZ", "私人日記XYZ", "信任商戶XYZ",
                       "學習XYZ", "卡XYZ", "9876", "目標XYZ", "定期XYZ",
                       "訂閱XYZ", "未用分類XYZ", "未用標籤XYZ",
                       "未用戶口XYZ", "個人", "生意", "8888"] {
            XCTAssertFalse(text.contains(secret),
                           "單帳本檔洩漏 \(secret)")
        }
        XCTAssertTrue(text.contains("\"exportScope\""))
        XCTAssertTrue(text.contains("currentLedger"))
        let backup = try XCTUnwrap(BackupHelper.decodeBackupFile(data: data))
        XCTAssertTrue(backup.isSingleLedgerScope)
        XCTAssertEqual(backup.ledgers, ["家庭"])
        XCTAssertEqual(backup.transactions.map(\.fingerprint), ["r139-fam"])
        XCTAssertEqual(backup.openingBalances, [:])
        XCTAssertTrue(backup.recurringRules.isEmpty)
        XCTAssertTrue(backup.cardRules.isEmpty)
        XCTAssertTrue(backup.savingsGoals.isEmpty)
        XCTAssertNil(backup.learnedMerchantMap)
        XCTAssertNil(backup.cardAccountMap)
        XCTAssertNil(backup.monthlyBudgetHKD)
        XCTAssertNil(backup.monthlyNotes)
        XCTAssertNil(backup.trustedMerchants)
        XCTAssertNil(backup.exchangeRates)
        XCTAssertNil(backup.subscriptionIgnoredKeys)
        XCTAssertNil(backup.cardPaidCycles)
        XCTAssertNil(backup.preferences)
        XCTAssertNil(backup.hiddenAccounts)
        XCTAssertNil(backup.accountResetSchedules)
        // 交易用到嘅定義保留，未用嘅唔包。
        XCTAssertEqual(backup.customCategories.map(\.name), ["買餸分類"])
        XCTAssertEqual(backup.allTags, ["屋企"])
        XCTAssertEqual(backup.customAccounts, ["家庭戶口"])
    }

    func testFullExportPreservesEverything() throws {
        seedSenderState()
        let family = txn(fingerprint: "r139-full", ledger: "家庭")
        let data = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [family],
            ledgerNames: ["個人", "家庭", "生意"], scope: .allLedgers))
        let backup = try XCTUnwrap(BackupHelper.decodeBackupFile(data: data))
        XCTAssertEqual(backup.exportScope, "allLedgers")
        XCTAssertFalse(backup.isSingleLedgerScope)
        XCTAssertEqual(backup.openingBalances, ["秘密戶口XYZ": 9_999_900])
        XCTAssertEqual(backup.recurringRules.map(\.merchant), ["定期XYZ"])
        XCTAssertEqual(backup.cardRules.map(\.name), ["卡XYZ"])
        XCTAssertEqual(backup.savingsGoals.map(\.name), ["目標XYZ"])
        XCTAssertEqual(backup.learnedMerchantMap,
                       ["學習XYZ": "超市|秘密戶口XYZ"])
        XCTAssertEqual(backup.monthlyBudgetHKD, 8888)
        XCTAssertEqual(backup.monthlyNotes?["2026-12"], "私人日記XYZ")
        XCTAssertEqual(backup.trustedMerchants, ["信任商戶XYZ"])
        XCTAssertNotNil(backup.preferences)
        XCTAssertEqual(backup.hiddenAccounts, ["秘密戶口XYZ"])
        // 預設 scope 都係完整備份（舊 caller 語意不變）。
        let defaultData = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [family]))
        let defaultBackup = try XCTUnwrap(
            BackupHelper.decodeBackupFile(data: defaultData))
        XCTAssertEqual(defaultBackup.exportScope, "allLedgers")
        XCTAssertEqual(defaultBackup.openingBalances,
                       ["秘密戶口XYZ": 9_999_900])
    }

    // MARK: - 接收端合併／覆寫安全

    @MainActor
    func testRecipientMergeKeepsOwnSettings() throws {
        seedSenderState()
        let family = txn(fingerprint: "r139-merge", ledger: "家庭")
        family.customCategoryName = "買餸分類"
        TagStore.setTags(["屋企"], for: family)
        let data = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [family], ledgerNames: ["家庭"],
            scope: .currentLedger))

        seedRecipientState()
        let context = try makeContext()
        let message = BackupHelper.restore(
            data: data, context: context, mode: .merge)
        XCTAssertTrue(message.contains("新增 1"), message)
        assertRecipientSettingsIntact()
        // 用到嘅自訂分類合併入嚟，自己嘅保留。
        XCTAssertEqual(
            Set(FeatureStore.customCategories.map(\.name)),
            ["自己分類", "買餸分類"])
        let all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.map(\.fingerprint), ["r139-merge"])
        XCTAssertEqual(all.first?.ledgerName, "家庭")
    }

    @MainActor
    func testRecipientOverwriteOfSingleLedgerOnlySyncsTransactions() throws {
        seedSenderState()
        let family = txn(fingerprint: "r139-ow", ledger: "家庭",
                         amountMinor: 22200)
        let scoped = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [family], ledgerNames: ["家庭"],
            scope: .currentLedger))
        // 偽造／手改：夾帶全局設定＋其他帳本交易入單帳本檔。
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: scoped) as? [String: Any])
        object["openingBalances"] = ["秘密戶口XYZ": 9_999_900]
        object["trustedMerchants"] = ["信任商戶XYZ"]
        object["learnedMerchantMap"] = ["學習XYZ": "超市|現金"]
        object["monthlyNotes"] = ["2026-12": "私人日記XYZ"]
        object["monthlyBudgetHKD"] = 8888
        object["preferences"] = ["hideBalances": true]
        object["hiddenAccounts"] = ["秘密戶口XYZ"]
        object["subscriptionIgnoredKeys"] = ["訂閱XYZ"]
        object["cardPaidCycles"] = ["卡XYZ|2026-12"]
        object["allTags"] = ["屋企", "未用標籤XYZ"]
        var transactions = try XCTUnwrap(
            object["transactions"] as? [[String: Any]])
        var smuggled = try XCTUnwrap(transactions.first)
        smuggled["fingerprint"] = "r139-smuggled"
        smuggled["ledgerName"] = "生意"
        transactions.append(smuggled)
        object["transactions"] = transactions
        let forged = try JSONSerialization.data(withJSONObject: object)

        seedRecipientState()
        let context = try makeContext()
        let existing = txn(fingerprint: "r139-ow", ledger: "家庭",
                           amountMinor: 11100)
        context.insert(existing)
        try context.save()

        let message = BackupHelper.restore(
            data: forged, context: context, mode: .overwrite)
        // 交易編輯照覆寫同步（金額跟備份）。
        XCTAssertEqual(existing.amountMinor, 22200, message)
        // 夾帶嘅其他帳本交易略過，訊息講明。
        XCTAssertTrue(message.contains("略過 1"), message)
        let all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.map(\.fingerprint), ["r139-ow"])
        // 設定全部保留接收者自己嘅，偽造全局設定冇入。
        assertRecipientSettingsIntact()
    }

    @MainActor
    func testLegacyFullBackupOverwriteSemanticsPreserved() throws {
        seedRecipientState()
        let context = try makeContext()
        // 舊檔冇 exportScope = 完整備份，覆寫照舊取代設定。
        let json = """
        {"version": 4, "transactions": [],
         "openingBalances": {"現金": 55500},
         "customCategories": [], "recurringRules": [],
         "cardRules": [], "savingsGoals": [],
         "ledgers": ["個人", "生意"]}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .overwrite)
        XCTAssertEqual(FeatureStore.openingBalances, ["現金": 55500])
        XCTAssertTrue(FeatureStore.recurringRules.isEmpty)
        XCTAssertTrue(FeatureStore.cardRules.isEmpty)
    }

    func testExportScopeVariants() {
        func scope(_ value: String?) -> Bool {
            var backup = LedgerBackupFile(
                transactions: [], openingBalances: [:],
                customCategories: [], recurringRules: [],
                cardRules: [], savingsGoals: [], ledgers: ["家庭"])
            backup.exportScope = value
            return backup.isSingleLedgerScope
        }
        XCTAssertTrue(scope("currentLedger"))
        XCTAssertTrue(scope("current-ledger"))
        XCTAssertTrue(scope(" singleLedger "))
        XCTAssertFalse(scope("allLedgers"))
        XCTAssertFalse(scope(nil))
        XCTAssertFalse(scope("garbage"))
        XCTAssertFalse(scope(""))
    }
}
