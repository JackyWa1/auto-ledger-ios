import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round199 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round195／191 之外新邊界）：
/// - 合併標記句號接段照認，否定句照舊唔中；
/// - 備份地區數字（阿拉伯／波斯／泰文）照還原，
///   非整數照舊拒；
/// - 月結單 R$／雷亞爾符號金額正規化＋貨幣 BRL；
/// - Widget 排隊日期中文寫法照解，壞日期照舊哨兵；
/// - Watch／Ching R$／雷亞爾／real 照認，未知照拒；
/// - 通知顯示名剝 U+034F，淨 CGJ 行 fallback。
final class OvernightRound199CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記句號接段

    func testMergedRecurringHashFullStopJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行。定期交易自動產生：abc123"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行。定期交易自動產生：abc123",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行。唔係定期交易自動產生：abc123"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup 地區數字

    func testBackupRegionalDigitsDecode() {
        let json = """
        {"version":4,
         "openingBalances":{"現金":"۱۲۸۰۰"},
         "exchangeRates":{"BRL":"١٫٤٤"},
         "transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":"١٢٬٨٠٠","currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r199-minor-a",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":"๑๒๘๐","isTrashed":false}]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.transactions.count, 1)
        XCTAssertEqual(
            backup?.transactions.first?.amountMinor, 12_800)
        XCTAssertEqual(
            backup?.transactions.first?.cashbackMinor, 1_280)
        XCTAssertEqual(backup?.openingBalances["現金"], 12_800)
        XCTAssertEqual(backup?.exchangeRates?["BRL"], 1.44)

        // 非整數照舊成份拒絕，唔估。
        let fractional = json.replacingOccurrences(
            of: "\"١٢٬٨٠٠\"", with: "\"١٢٫٥\"")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(fractional.utf8)))
    }

    // MARK: - 月結單 R$／雷亞爾符號金額

    func testStatementRealTwinsAndVariantReimport() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,R$100.00,,900.00
        2026-12-02,Shop,€100.00,,900.00
        2026-12-02,Market,巴西雷亞爾50.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // R$／€ 同額孖生兩筆都入，貨幣分得開（唔跌
        // HKD）；巴西雷亞爾寫法同樣認 BRL。
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }), ["BRL", "EUR"])
        XCTAssertEqual(
            Set(rows.filter { $0.currencyCode == "BRL" }
                .map { $0.amountMinor }),
            [10_000, 5_000])
        // 同一檔金額改後綴寫法 100.0 R$ 再入：v6
        // 正規化照擋，唔變多一筆。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,100.0 R$,,900.0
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

    // MARK: - Widget 排隊中文日期

    func testQueuedActionChineseDateDecode() throws {
        func decodeDate(_ raw: String) throws -> Double? {
            let json = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r199-widget\","
                + "\"date\":" + raw + "}"
            return try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(json.utf8)).date
        }
        // 中文寫法冇時區當香港時間，同 ISO 寫法同一刻。
        XCTAssertEqual(
            try decodeDate("\"2026年12月01日 09:00:00\""),
            try decodeDate("\"2026-12-01 09:00:00\""))
        XCTAssertEqual(
            try decodeDate("\"2026年12月01日\""),
            try decodeDate("\"2026-12-01\""))
        // 壞日期回讀驗證擋住，垃圾照舊 -1 哨兵。
        XCTAssertEqual(
            try decodeDate("\"2026年02月31日 09:00:00\""), -1)
        XCTAssertEqual(try decodeDate("\"not-a-date\""), -1)
    }

    // MARK: - Watch／Ching R$／雷亞爾貨幣寫法

    func testWatchRealCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r199-watch"
            ])
        }
        XCTAssertEqual(parse("R$")?.currencyCode, "BRL")
        XCTAssertEqual(parse("雷亞爾")?.currencyCode, "BRL")
        XCTAssertEqual(parse("巴西雷亞爾")?.currencyCode, "BRL")
        XCTAssertEqual(parse("real")?.currencyCode, "BRL")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "BRL",
            "watchExpenseID": "r199-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("R$"),
            "BRL")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("雷亞爾"),
            "BRL")
    }

    // MARK: - 通知顯示名 U+034F

    func testNotificationDisplayNameStripsGraphemeJoiner() {
        // 淨 CGJ 商戶實質空白，行 fallback 唔出隱形名。
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{034F}"))
        // 夾喺名入面剝走，唔影響通知內文排版。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "麥\u{034F}當勞"),
            "麥當勞")
        // 正常商戶名不變。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName("麥當勞"),
            "麥當勞")
    }
}
