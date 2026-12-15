import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round179 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round171／175 之外新邊界）：
/// - 合併 recurring hash 簡體標記／冒號夾空格照認；
/// - 備份 bool 試算表寫法（1.0／y／✓）照還原；
/// - 月結單 CSV 指紋 v6 €／£ 符號金額正規化＋貨幣；
/// - Widget 排隊日期毫秒 epoch 照解；
/// - Watch 貨幣符號寫法照認，未知照拒；
/// - 通知身份微秒分辨，整毫秒格式不變。
final class OvernightRound179CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併 hash 簡體標記

    func testMergedRecurringHashSimplifiedMarker() {
        // 簡體標記（noteHasMarker 認得，hash 以前唔認）。
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "定期交易自动产生：abc123"),
            "abc123")
        // 冒號前夾空格（手改備註）。
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "已合併重複通知・定期交易自動產生 : abc123"),
            "abc123")
        // 否定句唔係標記，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "唔係定期交易自動產生：abc123"))
        // 非 hex 照舊唔認，唔估。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "定期交易自动产生：xyz"))
    }

    // MARK: - Backup bool 試算表寫法

    func testBackupBoolSpreadsheetVariantsDecode() {
        let json = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T09:00:00+08:00",
           "amountMinor":12800,"currencyCode":"HKD",
           "directionRaw":"expense","merchant":"中國移動",
           "categoryRaw":"訂閱","fingerprint":"r179-bool-a",
           "needsReview":1.0,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":0,"isTrashed":"n"},
          {"createdAt":"2026-12-01T10:00:00+08:00",
           "amountMinor":6800,"currencyCode":"HKD",
           "directionRaw":"expense","merchant":"麥當勞",
           "categoryRaw":"餐飲","fingerprint":"r179-bool-b",
           "needsReview":"✓","sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":0,"isTrashed":0.0}]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.transactions.count, 2)
        XCTAssertEqual(
            backup?.transactions.first?.needsReview, true)
        XCTAssertEqual(
            backup?.transactions.first?.isTrashed, false)
        XCTAssertEqual(
            backup?.transactions.last?.needsReview, true)
        XCTAssertEqual(
            backup?.transactions.last?.isTrashed, false)

        // 未知 bool 值照舊成份拒絕，唔估。
        let bad = json.replacingOccurrences(
            of: "\"needsReview\":1.0",
            with: "\"needsReview\":\"maybe\"")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(bad.utf8)))
        let badNumber = json.replacingOccurrences(
            of: "\"needsReview\":1.0",
            with: "\"needsReview\":2")
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(badNumber.utf8)))
    }

    // MARK: - 月結單 v6 符號金額

    func testStatementSymbolCurrencyTwinsAndVariantReimport()
        throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,€100.00,,900.00
        2026-12-02,Shop,£100.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // €／£ 同額孖生兩筆都入，貨幣分得開（唔跌 HKD）。
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }), ["EUR", "GBP"])
        // 同一檔金額寫法變 €100.0 再入：v6 正規化照擋。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,€100.0,,900.00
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

    // MARK: - Widget 排隊毫秒 epoch

    func testQueuedActionMillisecondEpochDecode() throws {
        let json = "{\"action\":\"confirm\","
            + "\"fingerprint\":\"r179-widget\","
            + "\"date\":1797000000000,\"occurrence\":1}"
        let action = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(json.utf8))
        XCTAssertEqual(action.date, 1_797_000_000)
        XCTAssertEqual(action.occurrence, 1)

        // 字串毫秒 epoch 同一把尺。
        let stringJSON = "{\"action\":\"ignore\","
            + "\"fingerprint\":\"r179-widget\","
            + "\"date\":\"1797000000000\"}"
        let stringAction = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(stringJSON.utf8))
        XCTAssertEqual(stringAction.date, 1_797_000_000)

        // 正常秒數不變，垃圾日期照舊 -1 哨兵。
        let secondsJSON = "{\"action\":\"confirm\","
            + "\"fingerprint\":\"r179-widget\","
            + "\"date\":1797000000}"
        let secondsAction = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(secondsJSON.utf8))
        XCTAssertEqual(secondsAction.date, 1_797_000_000)
        let badJSON = "{\"action\":\"confirm\","
            + "\"fingerprint\":\"r179-widget\","
            + "\"date\":\"not-a-date\"}"
        let bad = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self,
            from: Data(badJSON.utf8))
        XCTAssertEqual(bad.date, -1)
    }

    // MARK: - Watch 貨幣符號寫法

    func testWatchCurrencySymbolVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 1000,
                "watchCurrency": currency,
                "watchMerchant": "麥當勞",
                "watchExpenseID": "r179-watch"
            ])
        }
        XCTAssertEqual(parse("HK$")?.currencyCode, "HKD")
        XCTAssertEqual(parse("¥")?.currencyCode, "JPY")
        XCTAssertEqual(parse("€")?.currencyCode, "EUR")
        XCTAssertEqual(parse("S$")?.currencyCode, "SGD")
        XCTAssertEqual(parse("港幣")?.currencyCode, "HKD")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 空白貨幣照舊拒（Round163），空字串先當 HKD。
        XCTAssertNil(parse("  "))
        XCTAssertEqual(parse("")?.currencyCode, "HKD")
    }

    // MARK: - 通知身份微秒

    func testNotificationEpochMicrosecondComponent() {
        let base = 1_797_000_000.0
        // 同一毫秒入面 .1004／.1009 分得開。
        XCTAssertNotEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: base + 0.1004)),
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: base + 0.1009)))
        XCTAssertNotEqual(
            NotificationHelper.captureNotificationIdentifier(
                fingerprint: "r179-note",
                createdAt: Date(
                    timeIntervalSince1970: base + 0.1004)),
            NotificationHelper.captureNotificationIdentifier(
                fingerprint: "r179-note",
                createdAt: Date(
                    timeIntervalSince1970: base + 0.1009)))
        // 整毫秒／整秒格式不變，舊 marker 照對得返。
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: base + 0.1)),
            "1797000000-100")
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: base)),
            "1797000000")
        // 負 epoch 格式不變（Round143）。
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: -0.5)),
            "-1-500")
    }
}
