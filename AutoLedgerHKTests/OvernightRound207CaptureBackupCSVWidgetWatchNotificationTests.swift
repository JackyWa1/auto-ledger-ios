import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round207 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round203／199 之外新邊界）：
/// - 合併標記斜線接段照認，否定句照舊唔中；
/// - 備份小數欄 unicode／尾隨負號照還原，
///   雙尾隨負號照舊丟棄；
/// - 月結單迪拉姆符號金額正規化＋貨幣 AED；
/// - Widget 排隊日期香港 dd-MM-yyyy 照解，
///   壞日期照舊哨兵；
/// - Watch／Ching 迪拉姆照認，未知照拒；
/// - 通知顯示名剝蒙古文 FVS，淨 FVS 行 fallback。
final class OvernightRound207CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記斜線接段

    func testMergedRecurringHashSlashJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行/定期交易自動產生：abc123"),
            "abc123")
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行／定期交易自動產生：abc123"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行/定期交易自動產生：abc123",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行/唔係定期交易自動產生：abc123"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup 小數欄 unicode／尾隨負號

    func testBackupDoubleUnicodeAndTrailingMinusDecode() {
        let json = """
        {"version":4,
         "monthlyBudgetHKD":"\\u22121,280.50",
         "autoConfirmThresholdHKD":"68.50-",
         "exchangeRates":{"AED":"2.12"},
         "transactions":[]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.monthlyBudgetHKD, -1_280.5)
        XCTAssertEqual(backup?.autoConfirmThresholdHKD, -68.5)
        XCTAssertEqual(backup?.exchangeRates?["AED"], 2.12)

        // 雙尾隨負號照舊唔估：嗰欄 lossy 丟棄，
        // 成份照還原。
        let doubled = json.replacingOccurrences(
            of: "\"68.50-\"",
            with: "\"68.50--\"")
        let doubledBackup = BackupHelper.decodeBackupFile(
            data: Data(doubled.utf8))
        XCTAssertNotNil(doubledBackup)
        XCTAssertNil(doubledBackup?.autoConfirmThresholdHKD)
    }

    // MARK: - 月結單迪拉姆符號金額

    func testStatementDirhamTwinsAndVariantReimport() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,迪拉姆100.00,,900.00
        2026-12-02,Shop,€100.00,,900.00
        2026-12-02,Market,阿聯酋迪拉姆50.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // 迪拉姆／€ 同額孖生兩筆都入，貨幣分得開
        // （唔跌 HKD）；長名寫法同樣認 AED。
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["AED", "EUR"])
        XCTAssertEqual(
            Set(rows.filter { $0.currencyCode == "AED" }
                .map { $0.amountMinor }),
            [10_000, 5_000])
        // 同一檔金額改後綴寫法 100.0 迪拉姆再入：
        // v6 正規化照擋，唔變多一筆。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,100.0 迪拉姆,,900.0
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

    // MARK: - Widget 排隊香港 dd-MM-yyyy 日期

    func testQueuedActionDayMonthYearDashDateDecode() throws {
        func decodeDate(_ raw: String) throws -> Double? {
            let json = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r207-widget\","
                + "\"date\":" + raw + "}"
            return try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(json.utf8)).date
        }
        // 香港日行先冇時區當香港時間，同 ISO 寫法
        // 同一刻（01-12 係 12 月 1 號，唔係美式）。
        XCTAssertEqual(
            try decodeDate("\"01-12-2026 09:00:00\""),
            try decodeDate("\"2026-12-01 09:00:00\""))
        XCTAssertEqual(
            try decodeDate("\"01-12-2026\""),
            try decodeDate("\"2026-12-01\""))
        // 壞日期回讀驗證擋住，垃圾照舊 -1 哨兵。
        XCTAssertEqual(
            try decodeDate("\"31-02-2026 09:00:00\""), -1)
        XCTAssertEqual(try decodeDate("\"not-a-date\""), -1)
    }

    // MARK: - Watch／Ching 迪拉姆貨幣寫法

    func testWatchDirhamCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r207-watch"
            ])
        }
        XCTAssertEqual(parse("迪拉姆")?.currencyCode, "AED")
        XCTAssertEqual(parse("阿聯酋迪拉姆")?.currencyCode, "AED")
        XCTAssertEqual(parse("dirham")?.currencyCode, "AED")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "AED",
            "watchExpenseID": "r207-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("迪拉姆"),
            "AED")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("阿聯酋迪拉姆"),
            "AED")
    }

    // MARK: - 通知顯示名蒙古文 FVS

    func testNotificationDisplayNameStripsMongolianFVS() {
        // 淨 FVS 商戶實質空白，行 fallback 唔出
        // 隱形名。
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{180B}"))
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{180F}"))
        // 夾喺名入面剝走，唔影響通知內文排版。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "麥\u{180D}當勞"),
            "麥當勞")
        // 正常商戶名不變。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName("麥當勞"),
            "麥當勞")
    }
}
