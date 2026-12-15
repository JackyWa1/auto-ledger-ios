import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round195 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round191／187 之外新邊界）：
/// - 合併標記 em／en dash 接段照認，否定句照舊唔中；
/// - 備份貨幣標記喺括號外面嘅會計負數照還原，
///   雙括號／非整數照舊拒；
/// - 月結單 Ft／福林符號金額正規化＋貨幣 HUF；
/// - Widget 排隊日期點號寫法照解，壞日期照舊哨兵；
/// - Watch／Ching Ft／福林／匈牙利福林／forint 照認，
///   未知照拒；
/// - 通知顯示名剝 U+206A–206F，淨廢棄字元行 fallback。
final class OvernightRound195CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記 em／en dash 接段

    func testMergedRecurringHashDashJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 — 定期交易自動產生：abc123"),
            "abc123")
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行–定期交易自動產生：abc123"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行 — 定期交易自動產生：abc123",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 — 唔係定期交易自動產生：abc123"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup 貨幣標記喺括號外面

    func testBackupCurrencyOutsideParenthesesDecode() {
        let json = """
        {"version":4,
         "openingBalances":{"現金":"HK$(12,800)"},
         "transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":"HK$(12,800)","currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r195-minor-a",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":"(1,280)元","isTrashed":false}]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.transactions.count, 1)
        XCTAssertEqual(
            backup?.transactions.first?.amountMinor, -12_800)
        XCTAssertEqual(
            backup?.transactions.first?.cashbackMinor, -1_280)
        XCTAssertEqual(backup?.openingBalances["現金"], -12_800)

        // 雙括號唔係會計負數，照舊成份拒絕，唔估。
        let bad = json.replacingOccurrences(
            of: "\"HK$(12,800)\"", with: "\"HK$((128))\"")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(bad.utf8)))
        // 非整數照舊拒絕。
        let fractional = json.replacingOccurrences(
            of: "\"HK$(12,800)\"", with: "\"HK$(12.5)\"")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(fractional.utf8)))
    }

    // MARK: - 月結單 Ft／福林符號金額

    func testStatementForintTwinsAndVariantReimport() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,Ft1000.00,,900.00
        2026-12-02,Shop,€1000.00,,900.00
        2026-12-02,Market,福林500.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // Ft／€ 同額孖生兩筆都入，貨幣分得開（唔跌 HKD）；
        // 福林寫法同樣認 HUF。
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }), ["HUF", "EUR"])
        XCTAssertEqual(
            Set(rows.filter { $0.currencyCode == "HUF" }
                .map { $0.amountMinor }),
            [100_000, 50_000])
        // 同一檔金額改後綴寫法 1000.0 Ft 再入：v6
        // 正規化照擋，唔變多一筆。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,1000.0 Ft,,900.0
        """
        _ = StatementImporter.importCSV(
            text: variant, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3)
        // 原檔再入照擋，唔變 6 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3)
    }

    // MARK: - Widget 排隊點號日期

    func testQueuedActionDottedDateDecode() throws {
        func decodeDate(_ raw: String) throws -> Double? {
            let json = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r195-widget\","
                + "\"date\":" + raw + "}"
            return try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(json.utf8)).date
        }
        // 點號寫法冇時區當香港時間，同 ISO 寫法同一刻。
        XCTAssertEqual(
            try decodeDate("\"2026.12.01 09:00:00\""),
            try decodeDate("\"2026-12-01 09:00:00\""))
        XCTAssertEqual(
            try decodeDate("\"2026.12.01\""),
            try decodeDate("\"2026-12-01\""))
        // 壞日期回讀驗證擋住，垃圾照舊 -1 哨兵。
        XCTAssertEqual(
            try decodeDate("\"2026.02.31 09:00:00\""), -1)
        XCTAssertEqual(try decodeDate("\"not-a-date\""), -1)
    }

    // MARK: - Watch／Ching Ft／福林貨幣寫法

    func testWatchForintCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r195-watch"
            ])
        }
        XCTAssertEqual(parse("Ft")?.currencyCode, "HUF")
        XCTAssertEqual(parse("福林")?.currencyCode, "HUF")
        XCTAssertEqual(parse("匈牙利福林")?.currencyCode, "HUF")
        XCTAssertEqual(parse("forint")?.currencyCode, "HUF")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "HUF",
            "watchExpenseID": "r195-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("Ft"),
            "HUF")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("福林"),
            "HUF")
    }

    // MARK: - 通知顯示名 U+206A–206F

    func testNotificationDisplayNameStripsDeprecatedFormat() {
        // 淨廢棄格式字元商戶實質空白，行 fallback
        // 唔出隱形名。
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{206A}"))
        // 夾喺名入面剝走，唔影響通知內文排版。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "麥\u{206B}當勞"),
            "麥當勞")
        // 正常商戶名不變。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName("麥當勞"),
            "麥當勞")
    }
}
