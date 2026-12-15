import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round215 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round211／207 之外新邊界）：
/// - 合併標記 & 接段照認，否定句照舊唔中；
/// - 備份小數／整數欄 DR.／CR. 帶點尾標照還原，
///   英文字尾巴照舊丟棄；
/// - 月結單৳／塔卡符號金額正規化＋貨幣 BDT；
/// - Widget 排隊日期香港 dd/MM/yy 照解，
///   壞日期照舊哨兵；
/// - Watch／Ching ৳／塔卡照認，未知照拒；
/// - 通知顯示名剝 ZWSP／BOM／soft hyphen，
///   淨呢啲字元行 fallback，ZWJ 照舊保留。
final class OvernightRound215CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記 & 接段

    func testMergedRecurringHashAmpersandJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 & 定期交易自動產生：abc123"),
            "abc123")
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行＆定期交易自動產生：abc123"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行 & 定期交易自動產生：abc123",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行 & 唔係定期交易自動產生：abc123"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup DR.／CR. 帶點尾標

    func testBackupDottedDebitCreditSuffixDecode() {
        let json = """
        {"version":4,
         "monthlyBudgetHKD":"1,280.50 DR.",
         "autoConfirmThresholdHKD":"68.50CR.",
         "savingsGoals":[{"id":"g1","name":"目標",
           "targetMinor":"12,800 DR.","savedMinor":"6800CR."}],
         "transactions":[]}
        """
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.monthlyBudgetHKD, -1_280.5)
        XCTAssertEqual(backup?.autoConfirmThresholdHKD, 68.5)
        XCTAssertEqual(
            backup?.savingsGoals.first?.targetMinor, -12_800)
        XCTAssertEqual(
            backup?.savingsGoals.first?.savedMinor, 6_800)

        // 英文字尾巴唔誤中：嗰欄 lossy 丟棄，
        // 成份照還原。
        let wordy = json.replacingOccurrences(
            of: "\"68.50CR.\"",
            with: "\"68.50DRAGON\"")
        let wordyBackup = BackupHelper.decodeBackupFile(
            data: Data(wordy.utf8))
        XCTAssertNotNil(wordyBackup)
        XCTAssertNil(wordyBackup?.autoConfirmThresholdHKD)
    }

    // MARK: - 月結單৳／塔卡符號金額

    func testStatementTakaTwinsAndVariantReimport() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,৳100.00,,900.00
        2026-12-02,Shop,€100.00,,900.00
        2026-12-02,Market,孟加拉塔卡50.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // ৳／€ 同額孖生兩筆都入，貨幣分得開
        // （唔跌 HKD）；長名寫法同樣認 BDT。
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["BDT", "EUR"])
        XCTAssertEqual(
            Set(rows.filter { $0.currencyCode == "BDT" }
                .map { $0.amountMinor }),
            [10_000, 5_000])
        // 同一檔金額改後綴寫法 100.0 塔卡再入：
        // v6 正規化照擋，唔變多一筆。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,100.0 塔卡,,900.0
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

    // MARK: - Widget 排隊香港 dd/MM/yy 日期

    func testQueuedActionDayMonthTwoDigitYearDateDecode() throws {
        func decodeDate(_ raw: String) throws -> Double? {
            let json = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r215-widget\","
                + "\"date\":" + raw + "}"
            return try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(json.utf8)).date
        }
        // 香港日行先冇時區當香港時間，同 ISO 寫法
        // 同一刻（01/12/26 係 2026 年 12 月 1 號，
        // 唔係美式）。
        XCTAssertEqual(
            try decodeDate("\"01/12/26 09:00:00\""),
            try decodeDate("\"2026-12-01 09:00:00\""))
        XCTAssertEqual(
            try decodeDate("\"01/12/26\""),
            try decodeDate("\"2026-12-01\""))
        // 壞日期回讀驗證擋住，垃圾照舊 -1 哨兵。
        XCTAssertEqual(
            try decodeDate("\"31/02/26 09:00:00\""), -1)
        XCTAssertEqual(try decodeDate("\"not-a-date\""), -1)
    }

    // MARK: - Watch／Ching ৳／塔卡貨幣寫法

    func testWatchTakaCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r215-watch"
            ])
        }
        XCTAssertEqual(parse("৳")?.currencyCode, "BDT")
        XCTAssertEqual(parse("塔卡")?.currencyCode, "BDT")
        XCTAssertEqual(parse("孟加拉塔卡")?.currencyCode, "BDT")
        XCTAssertEqual(parse("taka")?.currencyCode, "BDT")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "BDT",
            "watchExpenseID": "r215-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("৳"),
            "BDT")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("塔卡"),
            "BDT")
    }

    // MARK: - 通知顯示名 ZWSP／BOM／soft hyphen

    func testNotificationDisplayNameStripsZeroWidthSpace() {
        // 淨 ZWSP／BOM／soft hyphen 商戶實質空白，
        // 行 fallback 唔出隱形名。
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{200B}"))
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{FEFF}"))
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{00AD}"))
        // 夾喺名入面剝走，唔影響通知內文排版。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "麥\u{200B}當\u{FEFF}勞\u{00AD}"),
            "麥當勞")
        // ZWJ 照舊保留（emoji 商戶名唔拆散）。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "👨\u{200D}👩"),
            "👨\u{200D}👩")
        // 正常商戶名不變。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName("麥當勞"),
            "麥當勞")
    }
}
