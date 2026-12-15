import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round187 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round179／183 之外新邊界）：
/// - 合併標記 bullet／中點接段照認，否定句照舊唔中；
/// - 備份整數欄尾隨負號／unicode 負號照還原；
/// - 月結單 ₺ 符號金額正規化＋貨幣 TRY；
/// - Widget 排隊日期微秒／納秒 epoch 照解；
/// - Watch／Ching ₺／里拉貨幣照認，未知照拒；
/// - 通知身份納秒分辨，整毫秒／整微秒格式不變。
final class OvernightRound187CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記 bullet／中點接段

    func testMergedRecurringHashBulletJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 • 定期交易自動產生：abc123"),
            "abc123")
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行·定期交易自動產生：abc123"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行 • 定期交易自動產生：abc123",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 • 唔係定期交易自動產生：abc123"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup 整數欄尾隨／unicode 負號

    func testBackupMinorTrailingAndUnicodeMinusDecode() {
        let json = """
        {"version":4,
         "openingBalances":{"現金":"−1,280"},
         "transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":"1,280-","currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r187-minor-a",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":"68-","isTrashed":false}]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.transactions.count, 1)
        XCTAssertEqual(
            backup?.transactions.first?.amountMinor, -1_280)
        XCTAssertEqual(
            backup?.transactions.first?.cashbackMinor, -68)
        XCTAssertEqual(backup?.openingBalances["現金"], -1_280)

        // 雙尾隨負號照舊成份拒絕，唔估。
        let bad = json.replacingOccurrences(
            of: "\"1,280-\"", with: "\"1280--\"")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(bad.utf8)))
    }

    // MARK: - 月結單 ₺ 符號金額

    func testStatementLiraTwinsAndVariantReimport() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,₺100.00,,900.00
        2026-12-02,Shop,€100.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // ₺／€ 同額孖生兩筆都入，貨幣分得開（唔跌 HKD）。
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }), ["TRY", "EUR"])
        XCTAssertEqual(
            Set(rows.map { $0.amountMinor }), [10_000])
        // 同一檔金額寫法變 ₺100.0 再入：v6 正規化照擋。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,₺100.0,,900.0
        """
        _ = StatementImporter.importCSV(
            text: variant, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        // 原檔再入照擋，唔變 4 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
    }

    // MARK: - Widget 排隊微秒／納秒 epoch

    func testQueuedActionMicroNanoEpochDecode() throws {
        func decodeDate(_ raw: String) throws -> Double? {
            let json = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r187-widget\","
                + "\"date\":" + raw + "}"
            return try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(json.utf8)).date
        }
        // 微秒（數字）／納秒（字串）除返做秒。
        XCTAssertEqual(
            try decodeDate("1797000000000000"), 1_797_000_000)
        let nano = try XCTUnwrap(
            decodeDate("\"1797000000000000000\""))
        XCTAssertEqual(nano, 1_797_000_000, accuracy: 0.001)
        // 毫秒／秒數不變，垃圾照舊 -1 哨兵。
        XCTAssertEqual(
            try decodeDate("1797000000000"), 1_797_000_000)
        XCTAssertEqual(
            try decodeDate("1797000000"), 1_797_000_000)
        XCTAssertEqual(try decodeDate("\"not-a-date\""), -1)
    }

    // MARK: - Watch／Ching ₺／里拉貨幣寫法

    func testWatchLiraCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r187-watch"
            ])
        }
        XCTAssertEqual(parse("₺")?.currencyCode, "TRY")
        XCTAssertEqual(parse("里拉")?.currencyCode, "TRY")
        XCTAssertEqual(parse("土耳其里拉")?.currencyCode, "TRY")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "TRY",
            "watchExpenseID": "r187-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("₺"),
            "TRY")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("里拉"),
            "TRY")
    }

    // MARK: - 通知身份納秒

    func testNotificationEpochNanosecondIdentity() {
        // 同一微秒入面兩筆真交易身份分得開。
        XCTAssertNotEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970:
                    1_767_225_600.1000006)),
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970:
                    1_767_225_600.1000009)))
        // 整秒／整毫秒／整微秒格式完全不變，舊 marker 照對。
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: 1_767_225_600)),
            "1767225600")
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: 1_767_225_600.1)),
            "1767225600-100")
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970:
                    1_767_225_600.1004)),
            "1767225600-100400us")
    }
}
