import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round243 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round239／235／231
/// 之外新邊界）：
/// - 其餘英文長名貨幣（polish zloty／czech
///   koruna／hungarian forint／turkish lira／
///   south african rand／brazilian real／
///   swiss franc／taiwan dollar 等）
///   Ching／Watch／月結單認返代碼；
/// - Ching 金額標記表跟返其餘長名，標記
///   唔符照舊拒；
/// - 備份數字欄中文貨幣前綴（港幣12,800）
///   同後綴補齊（12,800美元）照解，垃圾拒；
/// - 合併泛稱支票／外幣／電子錢包／扣賬卡
///   戶口 keeper 跟實名、candidate 泛稱唔蓋；
/// - CSV 公式守衛 filler／tag／變體補充
///   前綴匯出加引號、匯入剝返 round-trip。
/// Widget／Watch／WatchWidget 清洗喺
/// extension target private，app 測試掂唔到，
/// 由 Node harness 驗 source；web 同理。
final class OvernightRound243CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - 其餘英文長名貨幣

    func testWatchChingRemainingLongCurrencyNames() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r243-watch"
            ])
        }
        XCTAssertEqual(
            parse("polish zloty")?.currencyCode, "PLN")
        XCTAssertEqual(
            parse("czech koruna")?.currencyCode, "CZK")
        XCTAssertEqual(
            parse("hungarian forint")?.currencyCode, "HUF")
        XCTAssertEqual(
            parse("turkish lira")?.currencyCode, "TRY")
        XCTAssertEqual(
            parse("south african rand")?.currencyCode, "ZAR")
        XCTAssertEqual(
            parse("brazilian real")?.currencyCode, "BRL")
        XCTAssertEqual(
            parse("swiss franc")?.currencyCode, "CHF")
        XCTAssertEqual(
            parse("taiwan dollar")?.currencyCode, "TWD")
        XCTAssertEqual(
            parse("波蘭茲羅提")?.currencyCode, "PLN")
        // 真未知照舊拒；字串金額照舊拒（Round43）。
        XCTAssertNil(parse("JPX"))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "PLN",
            "watchExpenseID": "r243-watch-string"
        ]))
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "South African Rand"),
            "ZAR")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "malaysian ringgit"),
            "MYR")
    }

    @MainActor
    func testStatementRemainingLongCurrencyNameTwins() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,polish zloty 100.00,,900.00
        2026-12-02,Shop,south african rand 100.00,,900.00
        2026-12-02,Market,hungarian forint 1000.00,,900.00
        2026-12-02,Market,swiss franc 25.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["PLN", "ZAR", "HUF", "CHF"])
        // 原檔再入照擋，唔變 8 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
    }

    // MARK: - Ching 金額長名標記

    func testChingAmountRemainingLongNameMarkers() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "Polish zloty 128.00", currencyCode: "PLN"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128.00 South African Rand",
                currencyCode: "ZAR"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "波蘭茲羅提128.00", currencyCode: "PLN"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "Swiss Franc 25.00", currencyCode: "CHF"),
            2_500)
        // 標記貨幣唔符照舊拒。
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "Polish zloty 128.00", currencyCode: "HKD"))
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "South African Rand 128.00",
                currencyCode: "MYR"))
    }

    // MARK: - 備份數字欄中文貨幣前後綴

    func testBackupNumericChineseCurrencyMarkers() {
        func decodeMinor(_ amount: String) -> Int? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"2026-12-01\","
                + "\"amountMinor\":\"" + amount + "\"}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first?.amountMinor
        }
        XCTAssertEqual(decodeMinor("港幣12,800"), 12_800)
        XCTAssertEqual(decodeMinor("澳元12,800"), 12_800)
        XCTAssertEqual(decodeMinor("新加坡元12,800"), 12_800)
        XCTAssertEqual(decodeMinor("(港幣12,800)"), -12_800)
        XCTAssertEqual(decodeMinor("12,800美元"), 12_800)
        XCTAssertEqual(decodeMinor("12,800瑞士法郎"), 12_800)
        XCTAssertEqual(decodeMinor("12,800瑞典克朗"), 12_800)
        // 垃圾照舊成份拒，唔估數。
        XCTAssertNil(decodeMinor("港幣abc"))
        XCTAssertNil(decodeMinor("12.5美元"))
    }

    // MARK: - CSV 公式守衛 filler／tag

    func testCSVGuardFillerTagPrefixes() {
        for prefix in ["\u{115F}", "\u{2800}", "\u{17B4}",
                       "\u{E0041}", "\u{E0100}"] {
            let value = prefix + "=SUM(A1)"
            XCTAssertEqual(
                CSVFieldGuard.guarded(value), "'" + value)
            XCTAssertEqual(
                CSVFieldGuard.strippingGuard(
                    CSVFieldGuard.guarded(value)),
                value)
        }
        // 純數字／正常商戶照舊唔加。
        XCTAssertEqual(
            CSVFieldGuard.guarded("-38.00"), "-38.00")
        XCTAssertEqual(
            CSVFieldGuard.guarded("惠康"), "惠康")
    }

    // MARK: - 合併泛稱支票／錢包戶口

    @MainActor
    func testMergeGenericChequeWalletAccounts() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r243-existing",
            source: .shortcut, status: .pending,
            accountName: "支票戶口")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r243-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐支票戶口")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐支票戶口")
    }
}
