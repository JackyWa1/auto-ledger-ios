import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round191 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round183／187 之外新邊界）：
/// - 合併標記頓號／全形逗號接段照認，否定句照舊唔中；
/// - 備份數字欄撇號／底線千分位照還原，垃圾照舊拒；
/// - 月結單 zł／Kč 符號金額正規化＋貨幣 PLN／CZK；
/// - Widget 排隊日期斜線寫法照解，壞日期照舊哨兵；
/// - Watch／Ching zł／Kč／茲羅提／捷克克朗照認，
///   淨「克朗」同未知照拒；
/// - 通知顯示名剝 U+061C，淨 ALM 商戶行 fallback。
final class OvernightRound191CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記頓號／全形逗號接段

    func testMergedRecurringHashEnumerationCommaJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行、定期交易自動產生：abc123"),
            "abc123")
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行，定期交易自動產生：abc123"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行、定期交易自動產生：abc123",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行、唔係定期交易自動產生：abc123"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup 撇號／底線千分位

    func testBackupApostropheUnderscoreThousandsDecode() {
        let json = """
        {"version":4,
         "openingBalances":{"現金":"12'800"},
         "monthlyBudgetHKD":"12'800.5",
         "transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":"12_800","currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r191-minor-a",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":"1'280","isTrashed":false}]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.transactions.count, 1)
        XCTAssertEqual(
            backup?.transactions.first?.amountMinor, 12_800)
        XCTAssertEqual(
            backup?.transactions.first?.cashbackMinor, 1_280)
        XCTAssertEqual(backup?.openingBalances["現金"], 12_800)
        XCTAssertEqual(backup?.monthlyBudgetHKD, 12_800.5)

        // 雙底線唔係千分位，照舊成份拒絕，唔估。
        let bad = json.replacingOccurrences(
            of: "\"12_800\"", with: "\"12__800\"")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(bad.utf8)))
    }

    // MARK: - 月結單 zł／Kč 符號金額

    func testStatementZlotyKorunaTwinsAndVariantReimport() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,zł100.00,,900.00
        2026-12-02,Shop,100 Kč,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // zł／Kč 同額孖生兩筆都入，貨幣分得開（唔跌 HKD）。
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }), ["PLN", "CZK"])
        XCTAssertEqual(
            Set(rows.map { $0.amountMinor }), [10_000])
        // 同一檔金額寫法變 zł100.0 再入：v6 正規化照擋。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,zł100.0,,900.0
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

    // MARK: - Widget 排隊斜線日期

    func testQueuedActionSlashDateDecode() throws {
        func decodeDate(_ raw: String) throws -> Double? {
            let json = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r191-widget\","
                + "\"date\":" + raw + "}"
            return try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(json.utf8)).date
        }
        // 斜線寫法冇時區當香港時間，同 ISO 寫法同一刻。
        XCTAssertEqual(
            try decodeDate("\"2026/12/01 09:00:00\""),
            try decodeDate("\"2026-12-01 09:00:00\""))
        XCTAssertEqual(
            try decodeDate("\"2026/12/01\""),
            try decodeDate("\"2026-12-01\""))
        // 壞日期回讀驗證擋住，垃圾照舊 -1 哨兵。
        XCTAssertEqual(
            try decodeDate("\"2026/02/31 09:00:00\""), -1)
        XCTAssertEqual(try decodeDate("\"not-a-date\""), -1)
    }

    // MARK: - Watch／Ching zł／Kč 貨幣寫法

    func testWatchZlotyKorunaCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r191-watch"
            ])
        }
        XCTAssertEqual(parse("zł")?.currencyCode, "PLN")
        XCTAssertEqual(parse("Kč")?.currencyCode, "CZK")
        XCTAssertEqual(parse("茲羅提")?.currencyCode, "PLN")
        XCTAssertEqual(parse("捷克克朗")?.currencyCode, "CZK")
        // 淨「克朗」多國共用，唔估，照舊成份拒。
        XCTAssertNil(parse("克朗"))
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "PLN",
            "watchExpenseID": "r191-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("zł"),
            "PLN")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("Kč"),
            "CZK")
    }

    // MARK: - 通知顯示名 U+061C

    func testNotificationDisplayNameStripsArabicLetterMark() {
        // 淨 ALM 商戶實質空白，行 fallback 唔出隱形名。
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{061C}"))
        // 夾喺名入面剝走，唔重排通知內文。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "麥\u{061C}當勞"),
            "麥當勞")
        // 正常商戶名不變。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName("麥當勞"),
            "麥當勞")
    }
}
