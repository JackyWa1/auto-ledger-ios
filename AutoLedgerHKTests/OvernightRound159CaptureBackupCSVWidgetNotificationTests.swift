import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round159 capture dedup／backup／CSV／Widget／notification
/// 審核回歸（Round147／151／155 之外新邊界）：
/// - 銀行 keeper 已合併 generated 之後，第二條訂閱
///   generated／第二條線銀行扣款唔再俾食，產生器重跑
///   同一規則照合併（備註標記段記錄 generated 指紋 hash）；
/// - 清掃對手係已合併銀行 keeper 嗰陣，第二條訂閱
///   generated 唔俾掉垃圾桶；
/// - 備份還原配對到變體指紋舊筆後 canonicalize 儲存
///   指紋，標籤 sidecar key 對得返；
/// - 月結單／Ching CSV 去重索引 key 清洗，變體指紋舊筆
///   照擋再匯入，標籤掛返實際指紋；
/// - Widget occurrence 0 變體孖生筆揀啱嗰筆；
/// - 通知身份包 aiSuggestedCategoryRaw。
final class OvernightRound159CaptureBackupCSVWidgetNotificationTests:
    XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        super.tearDown()
    }

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(
                isStoredInMemoryOnly: true))
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        return context
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        amountMinor: Int = 14800,
        fingerprint: String,
        sender: String? = nil,
        note: String = "",
        status: TransactionStatus = .pending,
        tags: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
            category: .subscription,
            sender: sender,
            rawMessage: sender.map {
                "\($0) HUTCHISON 簽賬 HKD 148.00"
            },
            fingerprint: fingerprint,
            source: .shortcut,
            status: status,
            accountName: "信用卡",
            note: note,
            tags: tags)
        transaction.ledgerName = "個人"
        return transaction
    }

    private func bankKeeperNote(
        mergedFingerprint: String
    ) -> String {
        "定期交易自動產生："
            + TransactionImporter.recurringFingerprintHash(
                mergedFingerprint)
            + "・已合併重複通知"
    }

    // MARK: - Capture：銀行 keeper 唔連環食

    @MainActor
    func testMergedBankKeeperDoesNotEatSecondSubscription()
        throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        // 銀行 keeper 已合併第一條線 generated（hash 記錄）。
        let keeper = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r159-bank-1",
            sender: "Mox",
            note: bankKeeperNote(
                mergedFingerprint: "recurring-rule-1-2026-12"))
        context.insert(keeper)
        try context.save()

        // 第二條線 generated candidate：以前行訂閱路徑俾食。
        let secondGenerated = txn(
            dayStart.addingTimeInterval(10 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-2-2026-12",
            note: "定期交易自動產生")
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: secondGenerated))

        // 第二條線銀行扣款 cross-source 5 分鐘內：以前俾
        // crossSource 路徑食。
        let secondBank = txn(
            dayStart.addingTimeInterval(9 * 3600 + 300),
            merchant: "Hutchison Telecom",
            fingerprint: "r159-bank-2",
            sender: "Wallet")
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: secondBank))

        // 產生器重跑同一規則：hash 對得返，照合併唔變兩筆。
        let rerun = txn(
            dayStart.addingTimeInterval(15 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-1-2026-12",
            note: "定期交易自動產生")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: rerun),
            .duplicate)
    }

    @MainActor
    func testMergeRecordsGeneratedHashThenSparesSecond()
        throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        // 銀行通知先到，第一條線 generated 之後合併入去。
        let bank = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r159-bank-first",
            sender: "Mox")
        context.insert(bank)
        try context.save()
        let generated = txn(
            dayStart.addingTimeInterval(10 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-1-2026-12",
            note: "定期交易自動產生")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: generated),
            .duplicate)
        // 合併嗰陣記錄咗 generated 指紋 hash。
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                bank.note),
            TransactionImporter.recurringFingerprintHash(
                "recurring-rule-1-2026-12"))
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            bank.note, "定期交易自動產生"))

        // 第二條線 generated 唔再俾食。
        let secondGenerated = txn(
            dayStart.addingTimeInterval(11 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-2-2026-12",
            note: "定期交易自動產生")
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: secondGenerated))
    }

    @MainActor
    func testSweepSparesSecondSubscriptionGenerated() throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        let keeper = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r159-sweep-keeper",
            sender: "Mox",
            note: bankKeeperNote(
                mergedFingerprint: "recurring-rule-1-2026-12"))
        // 第二條線 generated 已入待確認，銀行通知未到。
        let secondGenerated = txn(
            dayStart.addingTimeInterval(10 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-2-2026-12",
            note: "定期交易自動產生")
        context.insert(keeper)
        context.insert(secondGenerated)
        try context.save()

        TransactionImporter.mergeExistingSubscriptionDuplicates(
            context: context)
        XCTAssertFalse(keeper.isTrashed)
        XCTAssertFalse(secondGenerated.isTrashed)

        // 同一規則重跑 duplicate 照俾清掃合併入 keeper。
        let rerun = txn(
            dayStart.addingTimeInterval(11 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-1-2026-12",
            note: "定期交易自動產生")
        context.insert(rerun)
        try context.save()
        TransactionImporter.mergeExistingSubscriptionDuplicates(
            context: context)
        XCTAssertFalse(keeper.isTrashed)
        XCTAssertTrue(rerun.isTrashed)
        XCTAssertFalse(secondGenerated.isTrashed)
    }

    // MARK: - Backup：配對後 canonicalize 指紋

    @MainActor
    func testRestoreCanonicalizesVariantFingerprintAndTags()
        throws {
        let context = try makeContext()
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let existing = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r159\u{200B}backup", status: .confirmed)
        context.insert(existing)
        try context.save()
        let exported = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r159backup", status: .confirmed,
            tags: "[\"r159tag\"]")
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: [exported]))
        _ = BackupHelper.restore(
            data: data, context: context, mode: .merge)
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        // 儲存指紋 canonicalize 做清洗版，標籤掛得返。
        XCTAssertEqual(rows.first?.fingerprint, "r159backup")
        XCTAssertEqual(
            rows.first.map { TagStore.tags(for: $0) } ?? [],
            ["r159tag"])
    }

    // MARK: - CSV：索引清洗＋標籤實際指紋

    @MainActor
    func testStatementReimportMatchesVariantFingerprint()
        throws {
        let context = try makeContext()
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        // 庫入面嗰筆指紋夾零寬；匯出 CSV 指紋係清洗版。
        let existing = txn(
            date, merchant: "惠康", amountMinor: 12800,
            fingerprint: "r159\u{200B}csv", status: .confirmed)
        context.insert(existing)
        try context.save()
        let exported = txn(
            date, merchant: "惠康", amountMinor: 12800,
            fingerprint: "r159csv", status: .confirmed,
            tags: "[\"r159csvtag\"]")
        let csv = CSVExporter.csvText(transactions: [exported])
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        // 標籤掛返實際儲存指紋（變體版），UI 睇得到。
        XCTAssertEqual(
            rows.first.map { TagStore.tags(for: $0) } ?? [],
            ["r159csvtag"])
    }

    func testSanitizedExportedFingerprintStripsInvisible() {
        XCTAssertEqual(
            StatementImporter.sanitizedExportedFingerprint(
                "r159\u{200B}csv"),
            "r159csv")
        XCTAssertNil(
            StatementImporter.sanitizedExportedFingerprint(
                "\u{200B}\u{FEFF}"))
    }

    func testChingPreviewMatchesVariantFingerprintCounts() {
        let row = ChingCSVRow(
            id: 0,
            date: Date(timeIntervalSince1970: 1_797_000_000),
            direction: .expense,
            amountMinor: 6800,
            currencyCode: "HKD",
            hkdMinor: 0,
            categoryName: "餐飲",
            accountName: "現金",
            destinationAccount: "",
            merchant: "麥當勞",
            note: "",
            fingerprint: "r159ching")
        // 現有筆數 key 係變體寫法，照判重複唔再入。
        let preview = ChingCSVImporter.preview(
            rows: [row],
            existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: ["餐飲"],
            existingFingerprintCounts: [
                "r159\u{200B}ching": 1
            ])
        XCTAssertEqual(preview.duplicateCount, 1)
        XCTAssertTrue(preview.freshRows.isEmpty)
    }

    // MARK: - Widget occurrence 0 變體孖生

    func testQueuedWidgetMatchOccurrenceZeroPicksVariantTwin() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        // 變體指紋嗰筆商戶排前（occurrence 0），乾淨嗰筆排 1；
        // 池齊嗰陣 occurrence 0 要揀變體嗰筆，唔係乾淨嗰筆。
        let variant = txn(
            date, merchant: "Shop A", amountMinor: 1000,
            fingerprint: "r159\u{200B}widget")
        let clean = txn(
            date, merchant: "Shop B", amountMinor: 1000,
            fingerprint: "r159widget")
        let picked = WidgetSnapshot.queuedWidgetMatch(
            [clean, variant],
            actionDate: date.timeIntervalSince1970,
            occurrence: 0)
        XCTAssertTrue(picked === variant)
        let pickedSecond = WidgetSnapshot.queuedWidgetMatch(
            [clean, variant],
            actionDate: date.timeIntervalSince1970,
            occurrence: 1)
        XCTAssertTrue(pickedSecond === clean)
    }

    // MARK: - 通知身份包 AI 建議分類

    func testNotificationIdentityDistinguishesAISuggestionTwins() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let first = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r159-notif")
        first.aiSuggestedCategoryRaw = "餐飲"
        let second = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r159-notif")
        second.aiSuggestedCategoryRaw = "交通"
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(second))
        XCTAssertNotEqual(
            NotificationHelper.captureNotificationIdentifier(
                transaction: first),
            NotificationHelper.captureNotificationIdentifier(
                transaction: second))
    }
}
