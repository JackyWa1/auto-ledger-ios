import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round247 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round243／239／235／
/// 231 之外新邊界）：
/// - 複數長名貨幣（thai bahts／south korean
///   wons／japanese yens／chinese yuans，封 16
///   截唔返單數嗰啲）Ching／Watch／月結單認返；
/// - Ching 金額複數／短名標記（bahts／yen／
///   ringgit）剝到，標記唔符照舊拒；
/// - 備份數字欄貨幣代碼前後綴（AUD12,800／
///   12,800EUR）同簡體貨幣名（澳门币／
///   缅甸元）照解，垃圾拒；
/// - 備份 bool 字跟 SettingsBoolPolicy
///   （enabled／disabled／唔係）；
/// - 合併泛稱投資／證券戶口 keeper 跟實名；
/// - CSV 公式守衛 specials／keycap／format
///   controls 前綴 round-trip；
/// - 符號形貨幣 normalizedCode（RP→IDR
///   零小數、¥→JPY、NZ$→NZD）。
/// Widget／Watch／WatchWidget private 邏輯
/// app 測試掂唔到，由 Node harness 驗 source；
/// web 同理。
final class OvernightRound247CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - 複數長名貨幣

    func testPluralLongCurrencyNames() {
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "Thai bahts"), "THB")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "South Korean wons"), "KRW")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "Japanese yens"), "JPY")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "Chinese yuans"), "CNY")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "ringgits"), "MYR")
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r247-watch"
            ])
        }
        XCTAssertEqual(parse("thai bahts")?.currencyCode, "THB")
        XCTAssertEqual(
            parse("japanese yens")?.currencyCode, "JPY")
        // 真未知照舊拒；字串金額照舊拒（Round43）。
        XCTAssertNil(parse("JPX"))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "THB",
            "watchExpenseID": "r247-watch-string"
        ]))
    }

    @MainActor
    func testStatementPluralLongCurrencyNameTwins() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,thai bahts 100.00,,900.00
        2026-12-02,Shop,south korean wons 1000,,900.00
        2026-12-02,Market,malaysian ringgits 25.00,,900.00
        2026-12-02,Market,japanese yens 1000,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["THB", "KRW", "MYR", "JPY"])
        // 原檔再入照擋，唔變 8 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
    }

    // MARK: - Ching 金額複數／短名標記

    func testChingAmountPluralShortMarkers() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "Thai bahts 128.00", currencyCode: "THB"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128.00 South Korean wons",
                currencyCode: "KRW"),
            128)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "yen 1000", currencyCode: "JPY"),
            1_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "ringgit 25.00", currencyCode: "MYR"),
            2_500)
        // 標記貨幣唔符照舊拒。
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "Thai bahts 128.00", currencyCode: "HKD"))
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "yen 1000", currencyCode: "CNY"))
    }

    // MARK: - 備份數字欄代碼／簡體名／bool

    func testBackupNumericCodesSimplifiedAndBool() {
        func decode(_ amount: String,
                    needsReview: String = "false")
            -> TransactionBackup? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"2026-12-01\","
                + "\"amountMinor\":\"" + amount + "\","
                + "\"needsReview\":\"" + needsReview
                + "\"}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first
        }
        XCTAssertEqual(decode("AUD12,800")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800EUR")?.amountMinor, 12_800)
        XCTAssertEqual(decode("JPY12,800")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800RMB")?.amountMinor, 12_800)
        XCTAssertEqual(decode("澳门币12,800")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800缅甸元")?.amountMinor, 12_800)
        XCTAssertEqual(
            decode("12,800斯里兰卡卢比")?.amountMinor, 12_800)
        XCTAssertEqual(decode("土耳其里拉12,800")?.amountMinor,
                       12_800)
        XCTAssertEqual(
            decode("12800", needsReview: "enabled")?
                .needsReview, true)
        XCTAssertEqual(
            decode("12800", needsReview: "disabled")?
                .needsReview, false)
        XCTAssertEqual(
            decode("12800", needsReview: "唔係")?
                .needsReview, false)
        // 垃圾照舊成份拒，唔估數。
        XCTAssertNil(decode("AUDabc"))
        XCTAssertNil(decode("12.5EUR"))
        XCTAssertNil(decode("12800", needsReview: "maybe"))
    }

    // MARK: - CSV 公式守衛 specials／format

    func testCSVGuardSpecialsFormatPrefixes() {
        for prefix in ["\u{FFF0}", "\u{FFF8}", "\u{20E3}",
                       "\u{1BCA0}", "\u{1D173}",
                       "\u{13430}"] {
            let value = prefix + "=SUM(A1)"
            XCTAssertEqual(
                CSVFieldGuard.guarded(value), "'" + value)
            XCTAssertEqual(
                CSVFieldGuard.strippingGuard(
                    CSVFieldGuard.guarded(value)),
                value)
        }
        XCTAssertEqual(
            CSVFieldGuard.guarded("-38.00"), "-38.00")
        XCTAssertEqual(
            CSVFieldGuard.guarded("惠康"), "惠康")
    }

    // MARK: - 符號形貨幣 normalizedCode

    func testSymbolCurrencyNormalizedCode() {
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("NZ$"), "NZD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("RP"), "IDR")
        XCTAssertEqual(
            CurrencyMinorUnits.exponent(for: "RP"), 0)
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("¥"), "JPY")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("€"), "EUR")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("RMB"), "CNY")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("zł"), "PLN")
        // 真未知照舊原樣。
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("XXX"), "XXX")
    }

    // MARK: - 合併泛稱投資／證券戶口

    @MainActor
    func testMergeGenericSecuritiesAccount() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r247-existing",
            source: .shortcut, status: .pending,
            accountName: "證券戶口")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r247-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐證券戶口")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐證券戶口")
    }
}
