import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round219 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round215／211 之外新邊界）：
/// - 合併標記方括號註解接段照認，否定句照舊唔中；
/// - 備份小數／整數欄 DR／CR 前綴照還原，
///   英文字頭照舊丟棄；
/// - 月結單緬元／kyat 符號金額正規化＋貨幣 MMK；
/// - Widget 排隊日期香港 dd-MM-yy 照解，
///   壞日期照舊哨兵；
/// - Watch／Ching 緬元／kyat 照認，未知照拒；
/// - 通知顯示名剝 Hangul filler／braille blank，
///   淨呢啲字元行 fallback，ZWJ 照舊保留。
final class OvernightRound219CaptureBackupCSVWidgetWatchNotificationTests:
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

    // MARK: - Capture 合併標記方括號接段

    func testMergedRecurringHashBracketJoinedMarker() {
        XCTAssertEqual(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行\u{3010}定期交易自動產生：abc123\u{3011}"),
            "abc123")
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "旅行\u{3010}定期交易自動產生：abc123\u{3011}",
            "定期交易自動產生"))
        // 否定句段唔係標記開頭，照舊唔認。
        XCTAssertNil(
            TransactionImporter.mergedRecurringFingerprintHash(
                "旅行\u{3010}唔係定期交易自動產生：abc123\u{3011}"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
    }

    // MARK: - Backup DR／CR 前綴

    func testBackupDebitCreditPrefixDecode() {
        let json = """
        {"version":4,
         "monthlyBudgetHKD":"DR 1,280.50",
         "autoConfirmThresholdHKD":"CR.68.50",
         "savingsGoals":[{"id":"g1","name":"目標",
           "targetMinor":"DR 12,800","savedMinor":"CR.6800"}],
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

        // 英文字頭唔誤中：嗰欄 lossy 丟棄，
        // 成份照還原。
        let wordy = json.replacingOccurrences(
            of: "\"CR.68.50\"",
            with: "\"DRAGON\"")
        let wordyBackup = BackupHelper.decodeBackupFile(
            data: Data(wordy.utf8))
        XCTAssertNotNil(wordyBackup)
        XCTAssertNil(wordyBackup?.autoConfirmThresholdHKD)
    }

    // MARK: - 月結單緬元／kyat 符號金額

    func testStatementKyatTwinsAndVariantReimport() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,緬元100.00,,900.00
        2026-12-02,Shop,€100.00,,900.00
        2026-12-02,Market,緬甸元50.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // 緬元／€ 同額孖生兩筆都入，貨幣分得開
        // （唔跌 HKD）；長名寫法同樣認 MMK。
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["MMK", "EUR"])
        XCTAssertEqual(
            Set(rows.filter { $0.currencyCode == "MMK" }
                .map { $0.amountMinor }),
            [10_000, 5_000])
        // 同一檔金額改後綴寫法 100.0 kyat 再入：
        // v6 正規化照擋，唔變多一筆。
        let variant = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,100.0 kyat,,900.0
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

    // MARK: - Widget 排隊香港 dd-MM-yy 日期

    func testQueuedActionDayMonthTwoDigitYearDashDateDecode() throws {
        func decodeDate(_ raw: String) throws -> Double? {
            let json = "{\"action\":\"confirm\","
                + "\"fingerprint\":\"r219-widget\","
                + "\"date\":" + raw + "}"
            return try JSONDecoder().decode(
                WidgetSnapshot.QueuedAction.self,
                from: Data(json.utf8)).date
        }
        // 香港日行先冇時區當香港時間，同 ISO 寫法
        // 同一刻（01-12-26 係 2026 年 12 月 1 號，
        // 唔係美式）。
        XCTAssertEqual(
            try decodeDate("\"01-12-26 09:00:00\""),
            try decodeDate("\"2026-12-01 09:00:00\""))
        XCTAssertEqual(
            try decodeDate("\"01-12-26\""),
            try decodeDate("\"2026-12-01\""))
        // 壞日期回讀驗證擋住，垃圾照舊 -1 哨兵。
        XCTAssertEqual(
            try decodeDate("\"31-02-26 09:00:00\""), -1)
        XCTAssertEqual(try decodeDate("\"not-a-date\""), -1)
    }

    // MARK: - Watch／Ching 緬元／kyat 貨幣寫法

    func testWatchKyatCurrencyVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r219-watch"
            ])
        }
        XCTAssertEqual(parse("緬元")?.currencyCode, "MMK")
        XCTAssertEqual(parse("緬甸元")?.currencyCode, "MMK")
        XCTAssertEqual(parse("緬幣")?.currencyCode, "MMK")
        XCTAssertEqual(parse("kyat")?.currencyCode, "MMK")
        // 真未知貨幣照舊成份拒，唔靜靜當 HKD。
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計，唔推翻）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "MMK",
            "watchExpenseID": "r219-watch-string"
        ]))
        // Ching 貨幣欄同一把尺。
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("緬元"),
            "MMK")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("kyat"),
            "MMK")
    }

    // MARK: - 通知顯示名 Hangul filler／braille blank

    func testNotificationDisplayNameStripsFillers() {
        // 淨 filler／braille blank 商戶實質空白，
        // 行 fallback 唔出隱形名。
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{3164}"))
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{2800}"))
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{115F}\u{1160}\u{FFA0}"))
        // 夾喺名入面剝走，唔影響通知內文排版。
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "麥\u{3164}當\u{2800}勞\u{17B4}"),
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
