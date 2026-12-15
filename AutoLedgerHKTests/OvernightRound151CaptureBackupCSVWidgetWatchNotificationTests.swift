import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round151 capture dedup／backup／CSV／Widget／Watch／
/// notification 審核回歸：
/// - generated 訂閱 keeper 已合併過一次之後，唔再食同日
///   第二筆同額銀行扣款（merge＋清掃兩條路）；
/// - 備份指紋夾零寬變體同一身份、淨不可見行衍生身份、
///   超長指紋用 hash 唔截斷撞身份；
/// - 月結單指紋 v3：簡繁商戶變體同一身份、三位小數
///   金額唔撞，v2／v1 舊指紋照查舊庫；
/// - 通知交易身份欄位長度前綴，\u{1} 邊界移位唔撞。
/// Widget queue／快照 fetch 失敗、Watch handle fetch
/// 失敗冇共用注入點，靠 harness source check＋code
/// review，CI 編譯驗證。
final class OvernightRound151CaptureBackupCSVWidgetWatchNotificationTests:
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
        note: String = ""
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
            status: .pending,
            accountName: "信用卡",
            note: note)
        transaction.ledgerName = "個人"
        return transaction
    }

    // MARK: - 訂閱 generated keeper 連環食

    @MainActor
    func testGeneratedKeeperAlreadyMergedDoesNotEatSecondCharge()
        throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        // generated keeper 已合併第一筆銀行通知（備註帶
        // 兩個標記、指紋仍係 recurring-）。
        let keeper = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-1-2026-12",
            sender: "Mox",
            note: "定期交易自動產生・已合併重複通知")
        context.insert(keeper)
        try context.save()
        // 同日 6 小時後第二條電話線同額扣款：真第二筆，
        // 唔可以俾訂閱路徑食咗。
        let secondCharge = txn(
            dayStart.addingTimeInterval(15 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r151-second-charge",
            sender: "Mox")
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: secondCharge))
    }

    @MainActor
    func testFreshGeneratedStillMergesBankCharge() throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        // 未合併過嘅 generated：銀行扣款通知照合併。
        let generated = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-1-2026-12",
            note: "定期交易自動產生")
        context.insert(generated)
        try context.save()
        let bankCharge = txn(
            dayStart.addingTimeInterval(15 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r151-bank-charge",
            sender: "Mox")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: bankCharge),
            .duplicate)
    }

    @MainActor
    func testSweepDoesNotTrashSecondChargeAfterGeneratedMerged()
        throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        let keeper = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-rule-1-2026-12",
            sender: "Mox",
            note: "定期交易自動產生・已合併重複通知")
        let secondCharge = txn(
            dayStart.addingTimeInterval(15 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r151-sweep-second",
            sender: "Mox")
        context.insert(keeper)
        context.insert(secondCharge)
        try context.save()

        TransactionImporter.mergeExistingSubscriptionDuplicates(
            context: context)
        XCTAssertFalse(keeper.isTrashed)
        XCTAssertFalse(secondCharge.isTrashed)
    }

    // MARK: - 備份指紋清洗

    private func backupItem(fingerprint: String) -> TransactionBackup {
        TransactionBackup(
            createdAt: Date(timeIntervalSince1970: 1_797_000_000),
            amountMinor: 6800, currencyCode: "HKD",
            directionRaw: "expense", merchant: "麥當勞",
            categoryRaw: "餐飲", fingerprint: fingerprint,
            needsReview: false, sourceRaw: "manual",
            statusRaw: "confirmed", accountName: "現金",
            note: "", ledgerName: "個人",
            customCategoryName: "", splitInfo: "",
            cashbackMinor: 0)
    }

    func testBackupFingerprintInvisibleVariantsSameIdentity() {
        let plain = BackupHelper.sanitizedBackupItem(
            backupItem(fingerprint: "abc123"))
        let variant = BackupHelper.sanitizedBackupItem(
            backupItem(fingerprint: " a\u{200B}bc123 \n"))
        XCTAssertEqual(plain.fingerprint, "abc123")
        XCTAssertEqual(variant.fingerprint, plain.fingerprint)
        // 淨不可見：變空，之後行 Round147 衍生身份。
        let invisibleOnly = BackupHelper.sanitizedBackupItem(
            backupItem(fingerprint: "\u{200B} \u{FEFF}"))
        XCTAssertEqual(invisibleOnly.fingerprint, "")
        XCTAssertTrue(BackupHelper.restoredFingerprint(
            for: invisibleOnly).hasPrefix("backup-derived-"))
    }

    func testBackupLongFingerprintsDoNotCollideAfterCap() {
        let prefix = String(repeating: "x", count: 512)
        let first = BackupHelper.sanitizedBackupItem(
            backupItem(fingerprint: prefix + "A"))
        let second = BackupHelper.sanitizedBackupItem(
            backupItem(fingerprint: prefix + "B"))
        XCTAssertTrue(first.fingerprint.hasPrefix("backup-long-"))
        XCTAssertNotEqual(first.fingerprint, second.fingerprint)
        // 同一份檔再還原：同一超長指紋砌返同一身份。
        let again = BackupHelper.sanitizedBackupItem(
            backupItem(fingerprint: prefix + "A"))
        XCTAssertEqual(again.fingerprint, first.fingerprint)
    }

    // MARK: - 月結單 CSV 指紋 v3

    @MainActor
    func testStatementSimplifiedMerchantVariantIsDuplicate()
        throws {
        let context = try makeContext()
        let traditional = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,餐飲集團,128.00,,9872.00
        """
        let simplified = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,餐饮集团,128.00,,9872.00
        """
        _ = StatementImporter.importCSV(
            text: traditional, context: context, ledgerName: "個人")
        _ = StatementImporter.importCSV(
            text: simplified, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
    }

    @MainActor
    func testStatementThreeDecimalAmountsStayDistinct() throws {
        let context = try makeContext()
        // KWD 三位小數：12.345 對 12.346 以前 %.2f 指紋
        // 撞埋，同一檔再入嗰陣筆數對唔上／第二筆俾食。
        let text = """
        Date,Description,Amount,Currency
        2026-12-02,Shop A,-12.345,KWD
        2026-12-02,Shop A,-12.346,KWD
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(
            Set(rows.map { $0.fingerprint }).count, 2)
        // 同一檔再入：兩筆都係重複，唔變 4 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
    }

    // MARK: - 通知交易身份邊界

    func testNotificationIdentityFieldBoundaryDoesNotCollide() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        // 商戶夾 \u{1} 移位：以前欄位直駁砌出同一串，
        // 同 fingerprint 同毫秒兩筆通知互相取代。
        // ledgerName／note 係相鄰欄位：舊直駁砌法兩邊
        // 都係「a\u{1}b\u{1}c」，身份完全撞埋。
        let first = txn(
            base, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r151-notif", note: "c")
        first.ledgerName = "a\u{1}b"
        let second = txn(
            base, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r151-notif", note: "b\u{1}c")
        second.ledgerName = "a"
        // 直接比身份組件：欄位內容唔同，身份要唔同；
        // 同一筆重試砌返同一身份。
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(second))
        XCTAssertEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(first))
        XCTAssertNotEqual(
            NotificationHelper.captureNotificationIdentifier(
                transaction: first),
            NotificationHelper.captureNotificationIdentifier(
                transaction: second))
    }
}
