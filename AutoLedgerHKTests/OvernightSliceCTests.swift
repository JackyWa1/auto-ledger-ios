import XCTest
import SwiftData
@testable import AutoLedgerHK

/// 通宵審計 Part C 修復（slice C）：
/// - Widget 快照帳本名 exact match，變體寫法交易 Widget 全部 0。
/// - Widget／Watch 跨午夜星期界用 locale weekOfYear，同快照
///   星期一制打架（星期六→日歸零、星期日→一唔歸零）。
/// - CSV 匯出冇指紋欄，匯出再匯入同一部機全數重複；帳本欄
///   被忽略多帳本塌成一個；標籤入唔到 TagStore UI 睇唔到。
/// - 備份覆寫唔同步同指紋編輯（金額／狀態／取消刪除／標籤）。
/// - meowneys:// 深連結目的地對 tab 對應（註冊喺 project.yml，
///   消費喺 ContentView，呢度測純邏輯）。
final class OvernightSliceCTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "ledgerNames", "currentLedger",
        "openingBalances", "customCategories", "recurringRules",
        "cardRules", "savingsGoals", "customAccounts",
        "transactionTags", "allTags"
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
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.openingBalances = [:]
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.savingsGoals = []
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.set([String](), forKey: "customAccounts")
        UserDefaults.standard.removeObject(forKey: "transactionTags")
        UserDefaults.standard.removeObject(forKey: "allTags")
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

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        // 模擬 zh_HK／en_US locale 週首星期日，星期一制唔可以受影響。
        calendar.firstWeekday = 1
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour))!
    }

    // MARK: - Widget 帳本名變體

    func testWidgetFiguresMatchLedgerNameVariants() {
        FeatureStore.ledgers = ["Family"]
        FeatureStore.currentLedger = "Family"
        let reference = date(2026, 12, 14) // 星期一
        let confirmed = LedgerTransaction(
            createdAt: reference, amountMinor: 70000, currencyCode: "HKD",
            direction: .expense, merchant: "惠康", category: .supermarket,
            fingerprint: "slice-c-w1", source: .manual, status: .confirmed,
            accountName: "現金")
        confirmed.ledgerName = " family "
        let pending = LedgerTransaction(
            createdAt: reference, amountMinor: 1000, currencyCode: "HKD",
            direction: .expense, merchant: "港鐵", category: .transport,
            fingerprint: "slice-c-w2", source: .manual, status: .pending,
            accountName: "八達通")
        pending.ledgerName = "Ｆａｍｉｌｙ"
        let other = LedgerTransaction(
            createdAt: reference, amountMinor: 99900, currencyCode: "HKD",
            direction: .expense, merchant: "生意開支", category: .other,
            fingerprint: "slice-c-w3", source: .manual, status: .confirmed,
            accountName: "銀行")
        other.ledgerName = "生意"

        let figures = WidgetSnapshot.figures(
            transactions: [confirmed, pending, other],
            reference: reference, calendar: calendar)
        XCTAssertEqual(figures.todayExpenseMinor, 70000,
                       "「family 」變體要計入 Family 帳本")
        XCTAssertEqual(figures.weekExpenseMinor, 70000)
        XCTAssertEqual(figures.monthExpenseMinor, 70000)
        XCTAssertEqual(figures.pendingCount, 1,
                       "全形帳本名嘅待確認要出現喺 Widget")
        XCTAssertEqual(figures.pendingItems.first?.fingerprint, "slice-c-w2")
    }

    // MARK: - 星期一制週界

    func testMondayWeekBoundariesIgnoreLocaleFirstWeekday() {
        // 2026-12-12 星期六、13 星期日、14 星期一、20 星期日。
        let saturday = date(2026, 12, 12)
        let sunday = date(2026, 12, 13)
        let monday = date(2026, 12, 14)
        let nextSunday = date(2026, 12, 20)
        XCTAssertTrue(WidgetSnapshot.isSameMondayWeek(
            saturday, sunday, calendar: calendar),
            "星期六快照去到星期日仍係同一週，唔可以歸零")
        XCTAssertFalse(WidgetSnapshot.isSameMondayWeek(
            sunday, monday, calendar: calendar),
            "星期日快照去到星期一係新一週，要歸零")
        XCTAssertTrue(WidgetSnapshot.isSameMondayWeek(
            monday, nextSunday, calendar: calendar))
        XCTAssertEqual(
            WidgetSnapshot.mondayWeekStart(
                containing: sunday, calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 7)))
        XCTAssertEqual(
            WidgetSnapshot.mondayWeekStart(
                containing: monday, calendar: calendar),
            calendar.startOfDay(for: monday))
    }

    // MARK: - CSV 指紋去重／帳本／標籤

    @MainActor
    func testCSVReimportSameDeviceDedupByFingerprint() throws {
        let context = try makeContext()
        let transaction = LedgerTransaction(
            createdAt: date(2026, 12, 2), amountMinor: 12800,
            currencyCode: "HKD", direction: .expense, merchant: "惠康",
            category: .supermarket, fingerprint: "slice-c-csv-1",
            source: .shortcut, status: .pending, accountName: "Mox")
        transaction.ledgerName = "家庭"
        context.insert(transaction)
        try context.save()
        TagStore.setTags(["屋企"], for: transaction)

        let csv = CSVExporter.csvText(transactions: [transaction])
        XCTAssertTrue(csv.contains("指紋"), "匯出要有指紋欄：\(csv)")
        XCTAssertTrue(csv.contains("slice-c-csv-1"))

        let message = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        var rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1, "匯出再匯入同一部機唔可以重複：\(message)")
        XCTAssertTrue(message.contains("重複 1"), "實際：\(message)")

        // 確認咗之後再匯入同一份（狀態欄仲係待確認）都唔重複。
        transaction.status = .confirmed
        try context.save()
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.status, .confirmed,
                       "去重跳過唔可以將已確認降級返待確認")
    }

    @MainActor
    func testCSVImportPreservesLedgerFingerprintSourceTagsAndTrash() throws {
        let kept = LedgerTransaction(
            createdAt: date(2026, 12, 2), amountMinor: 12800,
            currencyCode: "HKD", direction: .expense, merchant: "惠康",
            category: .supermarket, fingerprint: "slice-c-csv-2",
            source: .shortcut, status: .confirmed, accountName: "Mox")
        kept.ledgerName = "家庭"
        TagStore.setTags(["屋企", "超市"], for: kept)
        let trashed = LedgerTransaction(
            createdAt: date(2026, 12, 3), amountMinor: 5000,
            currencyCode: "HKD", direction: .expense, merchant: "重複買餸",
            category: .supermarket, fingerprint: "slice-c-csv-3",
            source: .manual, status: .confirmed, accountName: "現金")
        trashed.ledgerName = "家庭"
        trashed.isTrashed = true
        trashed.trashedAt = date(2026, 12, 4)

        let csv = CSVExporter.csvText(transactions: [kept, trashed])
        // 模擬新機：帳本清單得「個人」，標籤 sidecar 清空。
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.removeObject(forKey: "transactionTags")
        UserDefaults.standard.removeObject(forKey: "allTags")

        let context = try makeContext()
        let message = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2, "訊息：\(message)")
        let imported = rows.first { $0.fingerprint == "slice-c-csv-2" }
        XCTAssertNotNil(imported, "指紋要保留，唔好換月結單指紋")
        XCTAssertEqual(imported?.ledgerName, "家庭",
                       "帳本欄要入返原帳本，唔塌成 caller 帳本")
        XCTAssertEqual(imported?.source, .shortcut, "來源欄要保留")
        XCTAssertEqual(imported.map { TagStore.tags(for: $0) } ?? [],
                       ["屋企", "超市"],
                       "標籤要入 TagStore sidecar，UI 先睇到")
        XCTAssertTrue(FeatureStore.ledgers.contains("家庭"),
                      "新帳本要入帳本清單")
        let importedTrashed = rows.first { $0.fingerprint == "slice-c-csv-3" }
        XCTAssertEqual(importedTrashed?.isTrashed, true,
                       "是否已刪除欄要保留")
    }

    func testSanitizedExportedFingerprint() {
        XCTAssertEqual(
            StatementImporter.sanitizedExportedFingerprint(" abc-123 "),
            "abc-123")
        XCTAssertNil(StatementImporter.sanitizedExportedFingerprint(""))
        XCTAssertNil(StatementImporter.sanitizedExportedFingerprint("a b"))
        XCTAssertNil(StatementImporter.sanitizedExportedFingerprint(
            String(repeating: "a", count: 257)))
    }

    // MARK: - 備份覆寫同步編輯

    private func backupJSON(amountMinor: Int, statusRaw: String,
                            isTrashed: Bool) -> Data {
        let json = """
        {"version": 4,
         "transactions": [
          {"createdAt": "2026-12-01T04:00:00Z",
           "amountMinor": \(amountMinor),
           "currencyCode": "HKD", "directionRaw": "expense",
           "merchant": "新店", "categoryRaw": "餐飲",
           "fingerprint": "slice-c-backup-1", "needsReview": true,
           "sourceRaw": "manual", "statusRaw": "\(statusRaw)",
           "accountName": "Mox", "note": "新備註", "ledgerName": "家庭",
           "customCategoryName": "", "splitInfo": "",
           "cashbackMinor": 0, "tags": "新標籤",
           "isTrashed": \(isTrashed)}],
         "openingBalances": {}, "customCategories": [],
         "recurringRules": [], "cardRules": [], "savingsGoals": [],
         "ledgers": ["家庭"]}
        """
        return Data(json.utf8)
    }

    @MainActor
    func testBackupOverwriteSyncsEditsAndTagsWithoutDeletingOthers() throws {
        let context = try makeContext()
        let existing = LedgerTransaction(
            createdAt: date(2026, 12, 5), amountMinor: 10000,
            currencyCode: "HKD", direction: .expense, merchant: "舊店",
            category: .supermarket, fingerprint: "slice-c-backup-1",
            source: .manual, status: .confirmed, accountName: "現金",
            note: "舊備註")
        existing.ledgerName = "家庭"
        existing.isTrashed = true
        existing.trashedAt = date(2026, 12, 6)
        let extra = LedgerTransaction(
            amountMinor: 99900, currencyCode: "HKD", direction: .expense,
            merchant: "生意開支", category: .other,
            fingerprint: "slice-c-extra-1", source: .manual,
            status: .confirmed, accountName: "銀行")
        extra.ledgerName = "生意"
        context.insert(existing)
        context.insert(extra)
        try context.save()
        TagStore.setTags(["舊標籤"], for: existing)

        let message = BackupHelper.restore(
            data: backupJSON(amountMinor: 15000, statusRaw: "pending",
                             isTrashed: false),
            context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("覆寫咗 1"), "實際：\(message)")

        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2,
                       "備份以外交易唔刪（單帳本備份唔誤刪其他帳本）")
        let restored = rows.first { $0.fingerprint == "slice-c-backup-1" }
        XCTAssertEqual(restored?.amountMinor, 15000, "金額編輯要同步")
        XCTAssertEqual(restored?.merchant, "新店")
        XCTAssertEqual(restored?.categoryRaw, "餐飲")
        XCTAssertEqual(restored?.accountName, "Mox")
        XCTAssertEqual(restored?.note, "新備註")
        XCTAssertEqual(restored?.status, .pending,
                       "覆寫要退得返待確認")
        XCTAssertEqual(restored?.isTrashed, false, "覆寫要取消得刪除")
        XCTAssertNil(restored?.trashedAt)
        XCTAssertEqual(restored.map { TagStore.tags(for: $0) } ?? [], ["新標籤"],
                       "標籤覆寫取代，舊標籤唔復活")
        XCTAssertNotNil(rows.first { $0.fingerprint == "slice-c-extra-1" })
    }

    @MainActor
    func testBackupMergeStillDoesNotSyncEditsOrDowngrade() throws {
        let context = try makeContext()
        let existing = LedgerTransaction(
            amountMinor: 10000, currencyCode: "HKD", direction: .expense,
            merchant: "舊店", category: .supermarket,
            fingerprint: "slice-c-backup-1", source: .manual,
            status: .confirmed, accountName: "現金")
        existing.ledgerName = "家庭"
        context.insert(existing)
        try context.save()

        _ = BackupHelper.restore(
            data: backupJSON(amountMinor: 15000, statusRaw: "pending",
                             isTrashed: false),
            context: context, mode: .merge)
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amountMinor, 10000,
                       "合併冇 updatedAt，唔做 last-write-wins")
        XCTAssertEqual(rows.first?.status, .confirmed,
                       "合併唔可以將已確認降級")
    }

    // MARK: - 深連結目的地對應

    func testDeepLinkDestinationTabMapping() {
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "summary"), 1)
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "categories"), 1)
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "pending"), 0)
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "recent"), 0)
        XCTAssertNil(DeepLinkPolicy.tabIndex(for: "settings"))
        XCTAssertTrue(DeepLinkPolicy.opensPendingList(for: "pending"))
        XCTAssertFalse(DeepLinkPolicy.opensPendingList(for: "recent"))
        // 白名單驗證照舊：合格目的地先入到消費嗰步。
        XCTAssertEqual(
            DeepLinkPolicy.destination(for: URL(string: "meowneys://pending")!),
            "pending")
        XCTAssertNil(
            DeepLinkPolicy.destination(for: URL(string: "meowneys://pending?x=1")!))
    }
}
