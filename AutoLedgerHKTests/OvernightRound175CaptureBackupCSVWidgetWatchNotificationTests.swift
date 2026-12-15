import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round175 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round167／171 之外新邊界）：
/// - 合併 recurring hash 段變體（全形／零寬／尾隨
///   標點）照認，唔俾第二條訂閱俾食；
/// - 備份整數欄字串全形數字／千分位照還原；
/// - Ching CSV 指紋 v7 商戶欄換行統一；
/// - Widget 排隊日期／編號字串變體照解；
/// - Watch UUID 變體寫法同一 fingerprint；
/// - 通知收據四分位抽樣＋Widget 定序同步。
final class OvernightRound175CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併 hash 變體

    func testMergedRecurringHashVariants() {
        // 全形 hex＋尾隨句號（其他工具／手改備註）。
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "定期交易自動產生：ａｂｃ１２３。"),
            "abc123")
        // 夾零寬＋全形冒號。
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "已合併重複通知・定期交易自動產生：ab\u{200B}c123"),
            "abc123")
        // 非 hex 照舊唔認，唔估。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "定期交易自動產生：xyz"))
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "普通備註"))
    }

    // MARK: - Backup 整數欄字串變體

    @MainActor
    func testRestoreFullwidthAndGroupedMinorStrings() throws {
        let context = try makeContext()
        let json = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":"１２，８００","currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r175-backup",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":"６８","hkdMinor":"12,800"}]}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context,
            mode: .merge)
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amountMinor, 12800)
        XCTAssertEqual(rows.first?.cashbackMinor, 68)
        XCTAssertEqual(rows.first?.hkdMinor, 12800)

        // 非整數字串照舊成份拒絕，唔估數。
        let bad = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":"12.5","currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r175-bad",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":0}]}
        """
        _ = BackupHelper.restore(
            data: Data(bad.utf8), context: context,
            mode: .merge)
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
    }

    // MARK: - Ching v7 商戶換行統一

    func testChingMerchantNewlineVariantSameFingerprint() {
        let header = "Date,Description,Note,Amount,Currency,"
            + "Amount (HKD),Category,Account,Type\n"
        let tail = ",電話費,128.00,HKD,128.00,訂閱,現金,expense\n"
        let crlf = ChingCSVImporter.parse(
            text: header + "2026-12-01,\"中國\r\n移動\"" + tail)
        let lf = ChingCSVImporter.parse(
            text: header + "2026-12-01,\"中國\n移動\"" + tail)
        XCTAssertEqual(crlf.count, 1)
        XCTAssertEqual(lf.count, 1)
        // v7 商戶換行統一：CRLF／LF 同一身份。
        XCTAssertEqual(
            crlf.first?.fingerprint, lf.first?.fingerprint)
        // v6（previous）商戶原文，的確唔同——證明舊漏網。
        XCTAssertNotEqual(
            crlf.first?.previousFingerprint,
            lf.first?.previousFingerprint)
        XCTAssertFalse(
            crlf.first?.archaicFingerprint.isEmpty ?? true)
        // v7 入庫後換行寫法再入：preview 照認重複。
        let preview = ChingCSVImporter.preview(
            rows: lf,
            existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: ["訂閱"],
            existingFingerprintCounts: [
                crlf[0].fingerprint: 1
            ])
        XCTAssertEqual(preview.duplicateCount, 1)
        XCTAssertTrue(preview.freshRows.isEmpty)
    }

    // MARK: - Widget 排隊字串變體

    func testQueuedActionStringVariantsDecode() throws {
        let json = "{\"action\":\"confirm\","
            + "\"fingerprint\":\"r175-widget\","
            + "\"date\":\"1,797,000,000\","
            + "\"occurrence\":\"\\u200b１\"}"
        let action = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(json.utf8))
        XCTAssertEqual(action.action, "confirm")
        XCTAssertEqual(action.date, 1_797_000_000)
        XCTAssertEqual(action.occurrence, 1)

        // 真垃圾日期照舊跌 -1 哨兵，唔估。
        let badJSON = "{\"action\":\"confirm\","
            + "\"fingerprint\":\"r175-widget\","
            + "\"date\":\"not-a-date\"}"
        let bad = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(badJSON.utf8))
        XCTAssertEqual(bad.date, -1)
    }

    // MARK: - Watch UUID 變體

    func testWatchUUIDVariantSameFingerprint() {
        let uuid = "123E4567-E89B-12D3-A456-426614174000"
        func parse(_ id: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 1000,
                "watchCurrency": "HKD",
                "watchMerchant": "麥當勞",
                "watchExpenseID": id
            ])
        }
        let plain = parse(uuid)
        XCTAssertEqual(plain?.fingerprint, "watch-" + uuid)
        // 花括號／urn 前綴／細階變體同一 fingerprint，
        // 重試唔入第二筆。
        XCTAssertEqual(
            parse("{" + uuid.lowercased() + "}")?.fingerprint,
            plain?.fingerprint)
        XCTAssertEqual(
            parse("urn:uuid:" + uuid.lowercased())?.fingerprint,
            plain?.fingerprint)
        // 非 UUID ID 照舊穩定 hash，唔同 ID 唔撞。
        XCTAssertNotEqual(
            parse("r175.watch")?.fingerprint,
            parse("r175-watch")?.fingerprint)
        XCTAssertEqual(
            parse("r175.watch")?.fingerprint,
            parse("r175.watch")?.fingerprint)
    }

    // MARK: - 通知收據四分位＋Widget 定序

    func testReceiptQuarterPositionDistinguished() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        var firstPhoto = Data(repeating: 1, count: 20_000)
        var secondPhoto = Data(repeating: 1, count: 20_000)
        // 四分一位置（頭／中／尾三窗都睇唔到）。
        secondPhoto[5_000] = 9
        firstPhoto[0] = 1
        XCTAssertNotEqual(
            NotificationHelper.receiptIdentityComponent(
                firstPhoto),
            NotificationHelper.receiptIdentityComponent(
                secondPhoto))
        // 細相抽樣不變：同內容同一身份。
        XCTAssertEqual(
            NotificationHelper.receiptIdentityComponent(
                Data([1, 2, 3])),
            NotificationHelper.receiptIdentityComponent(
                Data([1, 2, 3])))

        // Widget 定序同通知一把尺：次序無關。
        let first = txn(date, fingerprint: "r175-widget")
        first.receiptPhotoData = firstPhoto
        let second = txn(date, fingerprint: "r175-widget")
        second.receiptPhotoData = secondPhoto
        let forward = [first, second].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        let reversed = [second, first].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        XCTAssertTrue(forward.first === reversed.first)
    }
}
