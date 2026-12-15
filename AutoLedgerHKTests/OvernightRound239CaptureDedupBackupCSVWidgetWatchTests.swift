import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round239 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round235／231 之外
/// 新邊界）：
/// - 英文長名貨幣（australian dollar／
///   philippine peso／vietnamese dong 等）
///   Ching／Watch／月結單認返代碼，淨比索／
///   盾多國共用照舊唔估；
/// - Ching 金額標記表跟返貨幣欄（₫／₺／zł／
///   R$／瑞典克朗等），標記唔符照舊拒；
/// - 備份數字欄貨幣前後綴（S$12,800／
///   ₫100000／12,800澳元）照解，垃圾照舊拒；
/// - 合併泛稱戶口類型名（儲蓄戶口等）keeper
///   跟實名、candidate 泛稱唔蓋 keeper。
/// Widget／Watch bool 字串表同 extension 貨幣
/// 不可見範圍喺 extension target private，
/// app 測試掂唔到，由 Node harness 驗 source；
/// web CSV 日期／₫ 標記同理。
final class OvernightRound239CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - 英文長名貨幣

    func testWatchChingEnglishLongCurrencyNames() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r239-watch"
            ])
        }
        XCTAssertEqual(
            parse("australian dollar")?.currencyCode, "AUD")
        XCTAssertEqual(
            parse("canadian dollar")?.currencyCode, "CAD")
        XCTAssertEqual(
            parse("singapore dollar")?.currencyCode, "SGD")
        XCTAssertEqual(
            parse("new zealand dollar")?.currencyCode, "NZD")
        XCTAssertEqual(
            parse("philippine peso")?.currencyCode, "PHP")
        XCTAssertEqual(
            parse("indonesian rupiah")?.currencyCode, "IDR")
        XCTAssertEqual(
            parse("vietnamese dong")?.currencyCode, "VND")
        XCTAssertEqual(
            parse("indian rupee")?.currencyCode, "INR")
        // 淨比索／盾多國共用唔估；真未知照舊拒；
        // 字串金額照舊拒（Round43 刻意設計）。
        XCTAssertNil(parse("比索"))
        XCTAssertNil(parse("盾"))
        XCTAssertNil(parse("JPX"))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "AUD",
            "watchExpenseID": "r239-watch-string"
        ]))
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "Australian Dollars"),
            "AUD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "vietnamese dong"),
            "VND")
    }

    @MainActor
    func testStatementEnglishLongCurrencyNameTwins() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,australian dollar 100.00,,900.00
        2026-12-02,Shop,philippine peso 100.00,,900.00
        2026-12-02,Market,vietnamese dong 100000,,900.00
        2026-12-02,Market,indian rupee 25.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["AUD", "PHP", "VND", "INR"])
        // VND 零小數：100000 係 100000 minor。
        XCTAssertEqual(
            rows.filter { $0.currencyCode == "VND" }
                .map { $0.amountMinor },
            [100_000])
        // 原檔再入照擋，唔變 8 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
    }

    // MARK: - Ching 金額標記

    func testChingAmountSymbolAndLongNameMarkers() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "₫100,000", currencyCode: "VND"),
            100_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "瑞典克朗128.00", currencyCode: "SEK"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128.00瑞典克朗", currencyCode: "SEK"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "R$100.00", currencyCode: "BRL"),
            10_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "zł100.00", currencyCode: "PLN"),
            10_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "100.00 Ft", currencyCode: "HUF"),
            10_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "Rp100000", currencyCode: "IDR"),
            100_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "R100.00", currencyCode: "ZAR"),
            10_000)
        // RM 唔俾淨 R 食咗；標記貨幣唔符照舊拒。
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "RM100.00", currencyCode: "MYR"),
            10_000)
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "₫100", currencyCode: "HKD"))
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "瑞典克朗128.00", currencyCode: "HKD"))
    }

    // MARK: - 備份數字欄貨幣標記

    func testBackupNumericCurrencyMarkers() {
        func decodeMinor(_ amount: String) -> Int? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"2026-12-01\","
                + "\"amountMinor\":\"" + amount + "\"}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first?.amountMinor
        }
        XCTAssertEqual(decodeMinor("S$12,800"), 12_800)
        XCTAssertEqual(decodeMinor("₫100000"), 100_000)
        XCTAssertEqual(decodeMinor("12,800澳元"), 12_800)
        XCTAssertEqual(decodeMinor("12,800新加坡元"), 12_800)
        XCTAssertEqual(decodeMinor("(S$12,800)"), -12_800)
        // 垃圾照舊成份拒，唔估數。
        XCTAssertNil(decodeMinor("S$abc"))
        XCTAssertNil(decodeMinor("12.5澳元"))
    }

    // MARK: - 合併泛稱戶口類型名

    @MainActor
    func testMergeGenericAccountTypeNames() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r239-existing",
            source: .shortcut, status: .pending,
            accountName: "儲蓄戶口")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r239-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐儲蓄戶口")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐儲蓄戶口")
    }
}
