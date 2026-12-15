import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round167 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round159／163 之外新邊界）：
/// - 合併 keeper 空白欄（cardLast4／sender／原文／
///   分帳／AI 建議／目的地／空收據）唔擋 loser 真值；
/// - 備份 trashedAt 寫爛 lossy，成份照還原；
/// - Ching v6 小數秒日期計毫秒，六代指紋去重；
/// - Widget 定序包指紋原文／trashedAt；
/// - Watch 商戶封頂 500，長商戶尾段唔俾截斷食走；
/// - 通知收據身份包頭尾抽樣 hash，同大小唔同相分得開。
final class OvernightRound167CaptureBackupCSVWidgetWatchNotificationTests:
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
        merchant: String = "Shop",
        amountMinor: Int = 1000,
        fingerprint: String,
        status: TransactionStatus = .pending
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
            category: .other,
            fingerprint: fingerprint,
            source: .shortcut,
            status: status,
            accountName: "現金")
        transaction.ledgerName = "個人"
        return transaction
    }

    // MARK: - Capture 空白 keeper 欄

    @MainActor
    func testTransferMergedFieldsBlankKeeperFilled() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let keeper = txn(date, fingerprint: "r167-keeper")
        keeper.cardLast4 = "   "
        keeper.sender = "\u{200B}"
        keeper.rawMessage = " "
        keeper.splitInfo = "  "
        keeper.aiSuggestedCategoryRaw = "\u{200B}"
        keeper.receiptPhotoData = Data()
        let loser = txn(date, fingerprint: "r167-loser")
        loser.cardLast4 = "1234"
        loser.sender = "Mox"
        loser.rawMessage = "Mox 簽賬"
        loser.splitInfo = "AA:2"
        loser.aiSuggestedCategoryRaw = "餐飲"
        loser.receiptPhotoData = Data([1, 2, 3])

        _ = TransactionImporter.transferMergedFields(
            keeper: keeper, loser: loser)

        XCTAssertEqual(keeper.cardLast4, "1234")
        XCTAssertEqual(keeper.sender, "Mox")
        XCTAssertEqual(keeper.rawMessage, "Mox 簽賬")
        XCTAssertEqual(keeper.splitInfo, "AA:2")
        XCTAssertEqual(keeper.aiSuggestedCategoryRaw, "餐飲")
        XCTAssertEqual(keeper.receiptPhotoData, Data([1, 2, 3]))
        // 真值 keeper 唔俾 loser 蓋走。
        let real = txn(date, fingerprint: "r167-real")
        real.cardLast4 = "9999"
        _ = TransactionImporter.transferMergedFields(
            keeper: real, loser: loser)
        XCTAssertEqual(real.cardLast4, "9999")
    }

    // MARK: - Backup trashedAt lossy

    @MainActor
    func testRestoreGarbageTrashedAtStillRestores() throws {
        let context = try makeContext()
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let exported = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r167-backup", status: .confirmed)
        exported.isTrashed = true
        exported.trashedAt = date
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: [exported]))
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data)
                as? [String: Any])
        var transactions = try XCTUnwrap(
            object["transactions"] as? [[String: Any]])
        transactions[0]["trashedAt"] = true
        object["transactions"] = transactions
        let corrupted = try JSONSerialization.data(
            withJSONObject: object)

        _ = BackupHelper.restore(
            data: corrupted, context: context, mode: .merge)
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.first?.isTrashed ?? false)
        // 保留期由還原時刻起計，唔係 nil 即刻到期。
        XCTAssertNotNil(rows.first?.trashedAt)
    }

    // MARK: - Ching v6 小數秒

    func testChingFractionalSecondTwinsDistinct() {
        func csv(time: String) -> String {
            """
            Date,Description,Note,Amount,Currency,Amount (HKD),Category,Account,Type
            2026-12-01T09:00:00.\(time),中國移動,電話費,128.00,HKD,128.00,訂閱,現金,expense
            """
        }
        let early = ChingCSVImporter.parse(text: csv(time: "100"))
        let late = ChingCSVImporter.parse(text: csv(time: "900"))
        XCTAssertEqual(early.count, 1)
        XCTAssertEqual(late.count, 1)
        XCTAssertNotEqual(
            early.first?.fingerprint, late.first?.fingerprint)
        // Round175：previous 而家係 v6（計毫秒，唔撞）；
        // v5（older）淨計秒，的確撞——證明舊漏網。
        XCTAssertNotEqual(
            early.first?.previousFingerprint,
            late.first?.previousFingerprint)
        XCTAssertEqual(
            early.first?.olderFingerprint,
            late.first?.olderFingerprint)
        XCTAssertFalse(
            early.first?.ancientFingerprint.isEmpty ?? true)
        // 舊庫存 v5 指紋（older）：preview 照認重複扣一筆。
        let preview = ChingCSVImporter.preview(
            rows: late,
            existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: ["訂閱"],
            existingFingerprintCounts: [
                early[0].olderFingerprint: 1
            ])
        XCTAssertEqual(preview.duplicateCount, 1)
    }

    // MARK: - Widget 定序

    func testOccurrenceOrderVariantFingerprintAndTrashedAt() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let clean = txn(date, fingerprint: "r167-widget")
        let padded = txn(date, fingerprint: " r167-widget")
        let forward = [clean, padded].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        let reversed = [padded, clean].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        XCTAssertTrue(forward.first === reversed.first)
        XCTAssertTrue(forward.first === padded)

        let trashedEarly = txn(date, fingerprint: "r167-widget")
        trashedEarly.isTrashed = true
        trashedEarly.trashedAt = date
        let trashedLate = txn(date, fingerprint: "r167-widget")
        trashedLate.isTrashed = true
        trashedLate.trashedAt = date.addingTimeInterval(3600)
        let sorted = [trashedLate, trashedEarly].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        let sortedReversed = [trashedEarly, trashedLate].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        XCTAssertTrue(sorted.first === sortedReversed.first)
        XCTAssertTrue(sorted.first === trashedEarly)
    }

    // MARK: - Watch 長商戶

    func testWatchLongMerchantTailPreserved() {
        let prefix = String(repeating: "A", count: 60)
        let first = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "HKD",
            "watchMerchant": prefix + "X",
            "watchExpenseID": "r167-watch"
        ])
        let second = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "HKD",
            "watchMerchant": prefix + "Y",
            "watchExpenseID": "r167-watch"
        ])
        XCTAssertEqual(first?.merchant, prefix + "X")
        XCTAssertEqual(second?.merchant, prefix + "Y")
        XCTAssertFalse(WatchExpensePayload.isRetryMatch(
            existingAmountMinor: 1000,
            existingCurrencyCode: "HKD",
            existingMerchant: first?.merchant ?? "",
            amountMinor: 1000,
            currencyCode: "HKD",
            merchant: second?.merchant ?? ""))
    }

    // MARK: - 通知收據抽樣 hash

    func testNotificationIdentitySameSizeReceiptsDistinct() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let first = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r167-notif")
        first.receiptPhotoData = Data([1, 2, 3])
        let second = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r167-notif")
        second.receiptPhotoData = Data([9, 8, 7])
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(second))
        XCTAssertEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(first))
    }
}
