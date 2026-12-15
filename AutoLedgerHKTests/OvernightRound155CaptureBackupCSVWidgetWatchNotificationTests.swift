import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round155 capture dedup／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round151 之外新邊界）：
/// - 已合併 generated keeper 跨來源路徑都唔再食第二筆；
/// - 備份還原索引指紋清洗同備份嗰邊同一把尺；
/// - 月結單指紋 v4：同日唔同時刻、六位小數金額分得開，
///   v3 舊庫照去重；
/// - Widget 最近支出同秒孖生筆定序唔跟 fetch 次序；
/// - Watch payload 怪貨幣／商戶型別錯成份拒；
/// - 通知身份包 tags，淨標籤唔同嘅孖生筆唔撞。
final class OvernightRound155CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture：已合併 keeper 跨來源都唔食

    @MainActor
    func testMergedGeneratedKeeperCrossSourceDoesNotEatSecond()
        throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        // keeper 已合併第一筆（sender Mox）；第二條線
        // 5 分鐘後由 Wallet 通知嚟——以前訂閱路徑擋咗，
        // crossSource／legacy 路徑照食。
        let keeper = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-1-2026-12",
            sender: "Mox",
            note: "定期交易自動產生・已合併重複通知")
        context.insert(keeper)
        try context.save()
        let secondCharge = txn(
            dayStart.addingTimeInterval(9 * 3600 + 300),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r155-second-charge",
            sender: "Wallet")
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: secondCharge))
    }

    // MARK: - Backup：索引清洗同一把尺

    func testCleanedBackupFingerprintMatchesSanitized() {
        XCTAssertEqual(
            BackupHelper.cleanedBackupFingerprint("a\u{200B}bc123"),
            "abc123")
        let long = String(repeating: "x", count: 512) + "A"
        XCTAssertTrue(BackupHelper.cleanedBackupFingerprint(long)
            .hasPrefix("backup-long-"))
        XCTAssertEqual(
            BackupHelper.cleanedBackupFingerprint(long),
            BackupHelper.cleanedBackupFingerprint(long))
    }

    @MainActor
    func testRestoreMatchesExistingZeroWidthFingerprint() throws {
        let context = try makeContext()
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        // 舊庫嗰筆指紋夾零寬；備份嗰筆係清洗版。
        let existing = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "a\u{200B}bc123", status: .confirmed)
        context.insert(existing)
        try context.save()
        let exported = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "abc123", status: .confirmed)
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: [exported]))
        _ = BackupHelper.restore(
            data: data, context: context, mode: .merge)
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
    }

    // MARK: - CSV 月結單指紋 v4

    @MainActor
    func testStatementSameDayDifferentTimesStayDistinct() throws {
        let context = try makeContext()
        // 同日同商戶同金額、朝早同下晝兩筆（冇結餘欄）：
        // 以前指紋淨計到日，先入一筆之後第二筆俾食。
        let morning = """
        Date,Description,Debit,Credit
        2026-12-02 09:00,Shop A,128.00,
        """
        let afternoon = """
        Date,Description,Debit,Credit
        2026-12-02 15:00,Shop A,128.00,
        """
        _ = StatementImporter.importCSV(
            text: morning, context: context, ledgerName: "個人")
        _ = StatementImporter.importCSV(
            text: afternoon, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        // 同一檔再入：兩筆都係重複，唔變 4 筆。
        _ = StatementImporter.importCSV(
            text: morning, context: context, ledgerName: "個人")
        _ = StatementImporter.importCSV(
            text: afternoon, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
    }

    @MainActor
    func testStatementMidnightAndDateOnlySameIdentity() throws {
        let context = try makeContext()
        let dateOnly = """
        Date,Description,Debit,Credit
        2026-12-02,Shop A,128.00,
        """
        let midnight = """
        Date,Description,Debit,Credit
        2026-12-02 00:00,Shop A,128.00,
        """
        _ = StatementImporter.importCSV(
            text: dateOnly, context: context, ledgerName: "個人")
        _ = StatementImporter.importCSV(
            text: midnight, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
    }

    // MARK: - Widget 最近支出定序

    func testWidgetRecentExpenseTieBreakOrderIndependent() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        func expense(
            _ merchant: String, _ fingerprint: String,
            _ amountMinor: Int
        ) -> LedgerTransaction {
            let transaction = txn(
                date, merchant: merchant,
                amountMinor: amountMinor,
                fingerprint: fingerprint, status: .confirmed)
            transaction.ledgerName = FeatureStore.currentLedger
            return transaction
        }
        let first = expense("Shop B", "r155-b", 2000)
        let second = expense("Shop A", "r155-a", 1000)
        let reference = date.addingTimeInterval(3600)
        let forward = WidgetSnapshot.figures(
            transactions: [first, second], reference: reference)
        let reversed = WidgetSnapshot.figures(
            transactions: [second, first], reference: reference)
        XCTAssertEqual(forward.recentMerchant, "Shop A")
        XCTAssertEqual(reversed.recentMerchant, "Shop A")
        XCTAssertEqual(
            forward.recentExpenseMinor, reversed.recentExpenseMinor)
    }

    // MARK: - Watch payload

    func testWatchPayloadRejectsUnknownCurrencyAndBadMerchant() {
        // 怪貨幣唔再靜靜當 HKD 入帳。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "JPX",
            "watchExpenseID": "r155-jpx"
        ]))
        // 商戶型別錯成份拒，唔靜靜換預設名入帳。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "HKD",
            "watchMerchant": 42,
            "watchExpenseID": "r155-merchant"
        ]))
        // 缺貨幣／商戶（舊版）照舊 HKD＋Apple Watch。
        let legacy = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchExpenseID": "r155-legacy"
        ])
        XCTAssertEqual(legacy?.currencyCode, "HKD")
        XCTAssertEqual(legacy?.merchant, "Apple Watch")
    }

    // MARK: - 通知身份包 tags

    func testNotificationIdentityDistinguishesTagsOnlyTwins() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let first = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r155-notif", tags: "[\"出差\"]")
        let second = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r155-notif", tags: "[\"公司\"]")
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(second))
        XCTAssertNotEqual(
            NotificationHelper.captureNotificationIdentifier(
                transaction: first),
            NotificationHelper.captureNotificationIdentifier(
                transaction: second))
        XCTAssertEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(first))
    }
}
