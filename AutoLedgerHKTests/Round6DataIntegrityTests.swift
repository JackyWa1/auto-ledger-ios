import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round6（continuous test-fix）數據完整性／備份／還原／重置回歸：
/// (1) DataResetter.resetKeys 漏咗 lastBackupExportedAt／
///     lastBackupExportScope——重置完仲話「上次備份 X 日前」，
///     用戶以為新數據有備份。
/// (2) 還原 isTrashed=true 但 trashedAt=nil（舊備份）以前一入庫
///     就俾 TrashHelper.purgeExpired 當 distantPast 即刻永久刪除，
///     daysLeft 仲話剩 3 日；未刪但有 trashedAt 嘅矛盾狀態亦清走。
/// (3) 同一指紋喺備份出現兩次、標籤唔同，還原標籤取 union，
///     以前後者覆寫前者。
/// (4) 還原去重守衛：同一份備份還原兩次唔重複入帳，待確認→
///     已確認、未刪→已刪嘅單調同步照生效。
/// (5) renameCustomCategory 回傳成功與否（caller 失敗還原清單）。
/// 掂 UserDefaults.standard 嘅一律 setUp 保存、tearDown 還原。
final class Round6DataIntegrityTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "allTags", "transactionTags", "learnedMerchantMap",
        "ledgerNames", "currentLedger", "openingBalances",
        "customCategories", "recurringRules", "cardRules",
        "savingsGoals", "customAccounts"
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
        FeatureStore.appLanguage = "zh-Hant"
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

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        retainedContainers.append(container)
        return container.mainContext
    }

    // MARK: - (1) 重置清走上次備份紀錄

    func testResetKeysIncludeLastBackupRecord() throws {
        XCTAssertTrue(DataResetter.resetKeys.contains(
            BackupExportRecord.lastBackupAtKey))
        XCTAssertTrue(DataResetter.resetKeys.contains(
            BackupExportRecord.lastBackupScopeKey))
        XCTAssertFalse(DataResetter.preservedKeys.contains(
            BackupExportRecord.lastBackupAtKey))

        let suite = "Round6DataIntegrityTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        BackupExportRecord.record(scope: .allLedgers, defaults: defaults)
        XCTAssertNotNil(BackupExportRecord.lastBackup(defaults: defaults))

        DataResetter.clearDefaults(defaults)

        XCTAssertNil(BackupExportRecord.lastBackup(defaults: defaults))
        XCTAssertNil(defaults.object(
            forKey: BackupExportRecord.lastBackupScopeKey))
    }

    // MARK: - (2) 垃圾桶 trashedAt 正規化 + purge 唔誤刪

    @MainActor
    func testRestoreTrashedWithoutTrashedAtGetsRetentionWindow() throws {
        let context = try makeContext()
        let json = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,
           "fingerprint":"trashed-no-date","merchant":"甲",
           "isTrashed":true},
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":20000,
           "fingerprint":"alive-with-date","merchant":"乙",
           "isTrashed":false,"trashedAt":"2026-12-02T12:00:00Z"}
        ],"openingBalances":{},"customCategories":[],"recurringRules":[],
         "cardRules":[],"savingsGoals":[],"ledgers":["個人"]}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 2)
        let trashed = try XCTUnwrap(
            restored.first { $0.fingerprint == "trashed-no-date" })
        XCTAssertTrue(trashed.isTrashed)
        // 保留期由還原嗰刻起計，唔係 nil 等 purge 即刻刪。
        let trashedAt = try XCTUnwrap(trashed.trashedAt)
        XCTAssertLessThan(abs(trashedAt.timeIntervalSinceNow), 60)
        let alive = try XCTUnwrap(
            restored.first { $0.fingerprint == "alive-with-date" })
        XCTAssertFalse(alive.isTrashed)
        XCTAssertNil(alive.trashedAt)

        // purge 唔可以刪走啱啱還原、仲喺保留期內嘅垃圾桶交易。
        TrashHelper.purgeExpired(context: context)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 2)
    }

    @MainActor
    func testPurgeExpiredKeepsNilTrashedAtButDeletesOld() throws {
        let context = try makeContext()
        let nilDate = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD", direction: .expense,
            merchant: "甲", category: .dining, fingerprint: "nil-date",
            source: .manual, status: .pending)
        nilDate.isTrashed = true
        nilDate.trashedAt = nil
        let old = LedgerTransaction(
            amountMinor: 200, currencyCode: "HKD", direction: .expense,
            merchant: "乙", category: .dining, fingerprint: "old-date",
            source: .manual, status: .pending)
        old.isTrashed = true
        old.trashedAt = Date().addingTimeInterval(-4 * 24 * 3600)
        let recent = LedgerTransaction(
            amountMinor: 300, currencyCode: "HKD", direction: .expense,
            merchant: "丙", category: .dining, fingerprint: "recent-date",
            source: .manual, status: .pending)
        recent.isTrashed = true
        recent.trashedAt = Date().addingTimeInterval(-3600)
        context.insert(nilDate)
        context.insert(old)
        context.insert(recent)
        try context.save()

        TrashHelper.purgeExpired(context: context)

        let remaining = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(Set(remaining.map(\.fingerprint)),
                       ["nil-date", "recent-date"])
    }

    // MARK: - (3) 同指紋兩次出現：標籤 union

    @MainActor
    func testRestoreDuplicateFingerprintUnionsTags() throws {
        let context = try makeContext()
        UserDefaults.standard.removeObject(forKey: "allTags")
        UserDefaults.standard.removeObject(forKey: "transactionTags")
        let json = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,
           "fingerprint":"dup-tags","merchant":"甲","tags":"早餐"},
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,
           "fingerprint":"dup-tags","merchant":"甲","tags":"公司"}
        ],"openingBalances":{},"customCategories":[],"recurringRules":[],
         "cardRules":[],"savingsGoals":[],"ledgers":["個人"]}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 1)
        let transaction = try XCTUnwrap(restored.first)
        XCTAssertEqual(Set(TagStore.tags(for: transaction)),
                       ["早餐", "公司"])
    }

    // MARK: - (4) 還原兩次唔重複 + 單調同步

    @MainActor
    func testRestoreTwiceDedupsAndSyncsMonotonicUpdates() throws {
        let context = try makeContext()
        let pending = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,
           "fingerprint":"sync-1","merchant":"甲","statusRaw":"pending",
           "needsReview":true}
        ],"openingBalances":{},"customCategories":[],"recurringRules":[],
         "cardRules":[],"savingsGoals":[],"ledgers":["個人"]}
        """
        _ = BackupHelper.restore(
            data: Data(pending.utf8), context: context, mode: .merge)
        _ = BackupHelper.restore(
            data: Data(pending.utf8), context: context, mode: .merge)
        var restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.status, .pending)

        // 屋企人確認咗 + 刪咗，合併返嚟要同步，唔可以重複入帳。
        let confirmedTrashed = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,
           "fingerprint":"sync-1","merchant":"甲","statusRaw":"confirmed",
           "isTrashed":true,"trashedAt":"2026-12-03T12:00:00Z"}
        ],"openingBalances":{},"customCategories":[],"recurringRules":[],
         "cardRules":[],"savingsGoals":[],"ledgers":["個人"]}
        """
        _ = BackupHelper.restore(
            data: Data(confirmedTrashed.utf8), context: context, mode: .merge)
        restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.status, .confirmed)
        XCTAssertEqual(restored.first?.isTrashed, true)
        XCTAssertNotNil(restored.first?.trashedAt)
    }

    // MARK: - (5) 改分類名回傳 + 同步學習規則

    @MainActor
    func testRenameCustomCategoryReturnsTrueAndSyncs() throws {
        let context = try makeContext()
        let transaction = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD", direction: .expense,
            merchant: "貓糧店", category: .other, fingerprint: "rename-1",
            source: .manual, status: .confirmed)
        transaction.customCategoryName = "貓咪用品"
        context.insert(transaction)
        try context.save()
        FeatureStore.learnedMap = ["貓糧店": "貓咪用品|現金"]

        let ok = FeatureStore.renameCustomCategory(
            from: "貓咪用品", to: "寵物用品", context: context)

        XCTAssertTrue(ok)
        XCTAssertEqual(transaction.customCategoryName, "寵物用品")
        XCTAssertEqual(FeatureStore.learnedMap["貓糧店"], "寵物用品|現金")
        // 空名／同名當成功（冇嘢要改），唔好令 caller 誤還原。
        XCTAssertTrue(FeatureStore.renameCustomCategory(
            from: "", to: "x", context: context))
        XCTAssertTrue(FeatureStore.renameCustomCategory(
            from: "寵物用品", to: "寵物用品", context: context))
    }

    // MARK: - overwrite 設定照套用（交易 save 後先套用嘅次序唔影響結果）

    @MainActor
    func testOverwriteRestoreAppliesSettings() throws {
        let context = try makeContext()
        FeatureStore.openingBalances = ["現金": 111]
        let json = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,
           "fingerprint":"overwrite-1","merchant":"甲"}
        ],"openingBalances":{"現金":999},"customCategories":[],
         "recurringRules":[],"cardRules":[],"savingsGoals":[],
         "ledgers":["個人"]}
        """
        let message = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("1"), message)
        XCTAssertEqual(FeatureStore.openingBalances["現金"], 999)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 1)
    }
}
