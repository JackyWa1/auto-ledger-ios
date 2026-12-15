import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round183 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round175／179 之外新邊界）：
/// - 合併標記「 | 」接段照認，否定句照舊唔中；
/// - 備份整數欄貨幣標記／括號負數照還原；
/// - 月結單 ₫／Rp 符號金額正規化＋貨幣 VND／IDR；
/// - Widget 排隊日期 ISO 字串照解，垃圾照哨兵；
/// - Watch／Ching ₫／Rp 貨幣照認，未知照拒；
/// - 通知 fingerprint 清洗後同一身份，正常不變。
final class OvernightRound183CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記 pipe 接段

    func testMergedRecurringHashPipeJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 | 定期交易自動產生：abc123"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行 | 定期交易自動產生：abc123",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 | 唔係定期交易自動產生：abc123"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup 整數欄貨幣／括號寫法

    func testBackupMinorCurrencyAndParenthesesDecode() {
        let json = """
        {"version":4,"openingBalances":{"現金":"(1,280)"},
         "transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":"HK$12,800","currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r183-minor-a",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":"68元","isTrashed":false}]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.transactions.count, 1)
        XCTAssertEqual(
            backup?.transactions.first?.amountMinor, 12_800)
        XCTAssertEqual(
            backup?.transactions.first?.cashbackMinor, 68)
        XCTAssertEqual(backup?.openingBalances["現金"], -1_280)

        // 非整數括號寫法照舊成份拒絕，唔估。
        let bad = json.replacingOccurrences(
            of: "\"HK$12,800\"", with: "\"(12.5)\"")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(bad.utf8)))
    }

    // MARK: - 月結單 ₫／Rp 符號金額

    func testStatementDongRupiahTwinsAndVariantReimport()
        throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,"₫100,000",,"900,000"
        2026-12-02,Shop,"Rp100,000",,"900,000"
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // ₫／Rp 同額孖生兩筆都入，貨幣分得開（唔跌 HKD）。
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }), ["VND", "IDR"])
        XCTAssertEqual(
            Set(rows.map { $0.amountMinor }), [100_000])
        // 同一檔金額寫法變 ₫100000 再入：v6 正規化照擋。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,₫100000,,900000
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

    // MARK: - Widget 排隊 ISO 日期字串

    func testQueuedActionISODateStringDecode() throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let expected = try XCTUnwrap(formatter.date(
            from: "2026-12-01T09:00:00+08:00"))
            .timeIntervalSince1970
        let json = "{\"action\":\"confirm\","
            + "\"fingerprint\":\"r183-widget\","
            + "\"date\":\"2026-12-01T09:00:00+08:00\","
            + "\"occurrence\":1}"
        let action = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(json.utf8))
        XCTAssertEqual(action.date, expected)
        XCTAssertEqual(action.occurrence, 1)

        // 冇時區寫法當香港時間，同一個 epoch。
        let localJSON = "{\"action\":\"ignore\","
            + "\"fingerprint\":\"r183-widget\","
            + "\"date\":\"2026-12-01 09:00:00\"}"
        let localAction = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(localJSON.utf8))
        XCTAssertEqual(localAction.date, expected)

        // 垃圾／唔存在日期照舊 -1 哨兵，唔估。
        for badDate in ["not-a-date", "2026-02-31"] {
            let badJSON = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r183-widget\","
                + "\"date\":\"" + badDate + "\"}"
            let bad = try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(badJSON.utf8))
            XCTAssertEqual(bad.date, -1)
        }
    }

    // MARK: - Watch／Ching ₫／Rp 貨幣寫法

    func testWatchDongRupiahCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 100_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r183-watch"
            ])
        }
        XCTAssertEqual(parse("₫")?.currencyCode, "VND")
        XCTAssertEqual(parse("Rp")?.currencyCode, "IDR")
        XCTAssertEqual(parse("越南盾")?.currencyCode, "VND")
        XCTAssertEqual(parse("印尼盾")?.currencyCode, "IDR")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "100000",
            "watchCurrency": "VND",
            "watchExpenseID": "r183-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("₫"),
            "VND")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("Rp"),
            "IDR")
    }

    // MARK: - 通知 fingerprint 清洗身份

    func testNotificationIdentifierFingerprintCleaning() {
        // 首尾空白／夾零寬同乾淨版同一身份。
        XCTAssertEqual(
            NotificationHelper.identifierComponent(
                fingerprint: " abc\u{200B} "),
            "abc")
        XCTAssertEqual(
            NotificationHelper.identifierComponent(
                fingerprint: "abc"),
            "abc")
        // 夾住真空格照舊 hash，唔原樣砌入 identifier。
        let spaced = NotificationHelper.identifierComponent(
            fingerprint: "a b")
        XCTAssertTrue(spaced.hasPrefix("fp-"))
        XCTAssertFalse(spaced.contains(" "))
        // 同一筆兩種寫法 anomaly 身份一致。
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertEqual(
            NotificationHelper.anomalyIdentity(
                fingerprint: " abc ", createdAt: date),
            NotificationHelper.anomalyIdentity(
                fingerprint: "abc", createdAt: date))
    }
}
