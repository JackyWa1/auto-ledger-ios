import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round8 設定／數據完整性：備份自訂戶口 roundtrip、覆寫帳本孤兒、
/// Ching CSV 正規化指紋同重複確認、隱藏結餘通知遮蔽、widget 只計
/// 目前帳本、重置清走 AI 對話同暫存匯出檔、app 鎖重鎖邏輯。
/// 掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class Round8SettingsDataIntegrityTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "customAccounts",
        "ledgerNames", "currentLedger", "openingBalances", "customCategories",
        "recurringRules", "cardRules", "savingsGoals",
        "widgetTodayExpenseMinor", "widgetPendingCount",
        "aiPinFailedAttempts"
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
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.openingBalances = [:]
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.savingsGoals = []
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.set([String](), forKey: "customAccounts")
    }

    /// 必須保留到成個 test 結束嘅 in-memory container／context。
    /// `mainContext` 唔會保留 container：makeContext 只回傳
    /// context，container 一釋放 SwiftData 就 reset model
    /// backing data，再讀屬性會 fatal crash（同 Round6 CI v33）。
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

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

    private func txn(fingerprint: String, amountMinor: Int = 12800,
                     status: TransactionStatus = .confirmed,
                     ledgerName: String = "個人",
                     createdAt: Date = Date()) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: .expense, merchant: "惠康", category: .supermarket,
            fingerprint: fingerprint, source: .manual, status: status,
            accountName: "Mox")
        transaction.ledgerName = ledgerName
        return transaction
    }

    // MARK: - 備份：自訂戶口

    @MainActor
    func testBackupCustomAccountsRoundtripMergeAndOverwrite() throws {
        UserDefaults.standard.set(["Mox", "ZA Bank"], forKey: "customAccounts")
        let data = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [txn(fingerprint: "r8-acct")]))
        // 以前 customAccounts 唔喺 CodingKeys，備份檔入面根本冇呢欄。
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("customAccounts"))

        // Merge：新戶口補上，現有唔覆寫唔刪除。
        UserDefaults.standard.set(["Mox", "恒生"], forKey: "customAccounts")
        let mergeContext = try makeContext()
        _ = BackupHelper.restore(data: data, context: mergeContext, mode: .merge)
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "customAccounts"),
                       ["Mox", "恒生", "ZA Bank"])

        // Overwrite：用備份檔嘅戶口清單取代。
        UserDefaults.standard.set(["唔要嘅戶口"], forKey: "customAccounts")
        let overwriteContext = try makeContext()
        _ = BackupHelper.restore(data: data, context: overwriteContext, mode: .overwrite)
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "customAccounts"),
                       ["Mox", "ZA Bank"])
    }

    @MainActor
    func testBackupOldFormatWithoutCustomAccountsKeepsExistingOnOverwrite() throws {
        // 舊備份冇 customAccounts 欄：overwrite 唔可以清走現有自訂戶口。
        UserDefaults.standard.set(["Mox"], forKey: "customAccounts")
        let oldJSON = """
        {"version": 3, "transactions": [], "openingBalances": {},
         "customCategories": [], "recurringRules": [], "cardRules": [],
         "savingsGoals": [], "ledgers": ["個人"]}
        """
        let context = try makeContext()
        _ = BackupHelper.restore(data: Data(oldJSON.utf8), context: context, mode: .overwrite)
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "customAccounts"), ["Mox"])
    }

    // MARK: - 備份：帳本孤兒

    @MainActor
    func testBackupOverwriteLedgerSanitizeAndCurrentFallback() throws {
        FeatureStore.ledgers = ["個人", "屋企"]
        FeatureStore.currentLedger = "屋企"
        // 備份帳本清單有重複／空白，交易屬於清單冇嘅「旅行」帳本。
        let json = """
        {"version": 4,
         "transactions": [{
           "createdAt": "2026-12-01T04:00:00Z", "amountMinor": 12800,
           "currencyCode": "HKD", "directionRaw": "expense", "merchant": "惠康",
           "categoryRaw": "超市", "fingerprint": "r8-trip", "needsReview": false,
           "sourceRaw": "manual", "statusRaw": "confirmed", "accountName": "現金",
           "note": "", "ledgerName": "旅行", "customCategoryName": "",
           "splitInfo": "", "cashbackMinor": 0}],
         "openingBalances": {}, "customCategories": [], "recurringRules": [],
         "cardRules": [], "savingsGoals": [],
         "ledgers": ["個人", "個人", "  ", " 生意 "]}
        """
        let context = try makeContext()
        _ = BackupHelper.restore(data: Data(json.utf8), context: context, mode: .overwrite)
        // 去重去空 trim，交易所屬帳本自動入清單（唔變孤兒）。
        XCTAssertEqual(FeatureStore.ledgers, ["個人", "生意", "旅行"])
        // 目前帳本「屋企」唔喺新清單，切去第一個，唔指向幽靈帳本。
        XCTAssertEqual(FeatureStore.currentLedger, "個人")
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.first?.ledgerName, "旅行")
    }

    // MARK: - Ching CSV 重匯

    func testChingNormalizedFingerprintAcrossFormatting() {
        let original = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-01 12:00,expense,128.00,HKD,128.00,飲食,信用卡,,,一蘭
        """
        // Excel 另存：金額 128.0、欄位加引號、日期加秒、欄位次序調轉。
        let resaved = """
        Account,Date,Type,Amount,Currency,Amount (HKD),Category,To account,Note,Description
        "信用卡","2026-12-01 12:00:00",expense,128.0,HKD,128.00,飲食,,,"一蘭"
        """
        let rowsA = ChingCSVImporter.parse(text: original)
        let rowsC = ChingCSVImporter.parse(text: resaved)
        XCTAssertEqual(rowsA.count, 1)
        XCTAssertEqual(rowsC.count, 1)
        // 正規化指紋撞得返，原文指紋唔同。
        XCTAssertEqual(rowsA.first?.fingerprint, rowsC.first?.fingerprint)
        XCTAssertNotEqual(rowsA.first?.legacyFingerprint, rowsC.first?.legacyFingerprint)

        // 舊版匯入存嘅原文指紋（legacy）都要判重複，升級後再入舊檔唔重複。
        let previewSameFile = ChingCSVImporter.preview(
            rows: rowsA,
            existingFingerprints: [rowsA.first?.legacyFingerprint ?? ""],
            knownAccounts: ["信用卡"],
            knownCategoryNames: Set(ExpenseCategory.allCases.map { $0.rawValue }))
        XCTAssertEqual(previewSameFile.freshRows.count, 0)
        XCTAssertEqual(previewSameFile.duplicateCount, 1)
    }

    @MainActor
    func testChingPerformImportTwiceDoesNotDuplicate() throws {
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-01 12:00,expense,128.00,HKD,128.00,飲食,信用卡,,,一蘭
        2026-12-02 12:00,income,30000.00,HKD,30000.00,薪金,銀行,,,出糧
        """
        let rows = ChingCSVImporter.parse(text: text)
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["信用卡", "銀行"],
            knownCategoryNames: Set(ExpenseCategory.allCases.map { $0.rawValue }))
        let context = try makeContext()
        let first = ChingCSVImporter.performImport(
            preview: preview, choices: [:], context: context, ledgerName: "個人")
        XCTAssertEqual(first, 2)
        // 同一個 preview 再確認一次（stale／雙撳）：入 0 筆，總數唔變。
        let second = ChingCSVImporter.performImport(
            preview: preview, choices: [:], context: context, ledgerName: "個人")
        XCTAssertEqual(second, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 2)
    }

    // MARK: - 隱藏結餘：通知／toast

    func testHideBalancesMasksNotificationAndToast() {
        let transaction = txn(fingerprint: "r8-hide", status: .pending)
        FeatureStore.hideBalances = true
        let text = NotificationHelper.captureNotificationText(transaction: transaction)
        XCTAssertTrue(text.body.contains("****"), "實際：\(text.body)")
        XCTAssertFalse(text.body.contains("128"), "實際：\(text.body)")
        let toast = RecordSuccessToast.from(transaction)
        XCTAssertTrue(toast.message.contains("****"), "實際：\(toast.message)")
        XCTAssertFalse(toast.message.contains("128"), "實際：\(toast.message)")

        FeatureStore.hideBalances = false
        let shown = NotificationHelper.captureNotificationText(transaction: transaction)
        XCTAssertTrue(shown.body.contains("128"), "實際：\(shown.body)")
    }

    // MARK: - Widget 只計目前帳本

    @MainActor
    func testWidgetSnapshotCountsCurrentLedgerOnly() {
        FeatureStore.currentLedger = "個人"
        let mine = txn(fingerprint: "r8-w1", amountMinor: 10000)
        let minePending = txn(fingerprint: "r8-w2", amountMinor: 5000, status: .pending)
        let other = txn(fingerprint: "r8-w3", amountMinor: 99900, ledgerName: "生意")
        let otherPending = txn(fingerprint: "r8-w4", amountMinor: 88800,
                               status: .pending, ledgerName: "生意")
        WidgetSnapshot.update(transactions: [mine, minePending, other, otherPending])
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "widgetTodayExpenseMinor"), 10000)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "widgetPendingCount"), 1)
    }

    // MARK: - 重置清走對話同暫存匯出檔

    @MainActor
    func testResetClearsChatHistoryAndTempExports() throws {
        let store = AIChatStore.shared
        store.appendLocal(question: "今個月使咗幾多", answer: "今個月支出 HKD 12,345.00")
        XCTAssertTrue(store.messages.contains { $0.text.contains("12,345") })

        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auto-ledger-backup.json")
        let csvURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auto-ledger-transactions.csv")
        try Data("{}".utf8).write(to: backupURL)
        try "a,b".write(to: csvURL, atomically: true, encoding: .utf8)

        // 用 suite defaults 唔好清走 test host 嘅 standard defaults。
        let suite = "Round8ResetTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("zh-Hant", forKey: "appLanguage")
        defaults.set(3, forKey: "aiPinFailedAttempts")
        defaults.set(["Mox"], forKey: "customAccounts")
        let context = try makeContext()
        context.insert(txn(fingerprint: "r8-reset"))
        try context.save()
        try DataResetter.resetAll(context: context, defaults: defaults)

        XCTAssertFalse(store.messages.contains { $0.text.contains("12,345") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: csvURL.path))
        // 保留項：語言同 PIN 失敗計數唔清（防重置繞過鎖定）；戶口清走。
        XCTAssertEqual(defaults.string(forKey: "appLanguage"), "zh-Hant")
        XCTAssertEqual(defaults.integer(forKey: "aiPinFailedAttempts"), 3)
        XCTAssertNil(defaults.object(forKey: "customAccounts"))
        XCTAssertEqual(try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 0)
    }

    // MARK: - App 鎖邏輯

    func testAppLockPolicy() {
        XCTAssertTrue(AppLockPolicy.initialUnlocked(faceIDEnabled: false))
        XCTAssertFalse(AppLockPolicy.initialUnlocked(faceIDEnabled: true))
        // 退背景重鎖；inactive（驗證彈窗）唔鎖，唔會自己鎖自己。
        XCTAssertTrue(AppLockPolicy.shouldRelock(faceIDEnabled: true, isBackground: true))
        XCTAssertFalse(AppLockPolicy.shouldRelock(faceIDEnabled: true, isBackground: false))
        XCTAssertFalse(AppLockPolicy.shouldRelock(faceIDEnabled: false, isBackground: true))
        XCTAssertTrue(AppLockPolicy.shouldCover(faceIDEnabled: true, isInactive: true))
        XCTAssertFalse(AppLockPolicy.shouldCover(faceIDEnabled: false, isInactive: true))
        // 驗證唔到 fail-closed。
        XCTAssertFalse(AppLockPolicy.unlockedAfterUnavailablePolicy())
    }
}
