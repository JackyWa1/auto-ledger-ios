import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round251 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round247 之外新邊界）：
/// - 身份不可見表 specials／keycap／format
///   controls／C1（CSV 守衛 Round247 一早認）
///   sender／泛稱戶口唔拆身份；
/// - 短英文貨幣名（renminbi／yuan／zloty／
///   koruna／lira／dong／pataca）Ching 貨幣欄
///   ／金額標記（forint／real／rand／rupee）
///   ／簡體標記（澳门元／韩币／泰币）認返，
///   標記唔符照舊拒；
/// - 備份數字欄後綴 RM／Rp／zł／Kč／$／
///   新台币＋英文短名前後綴照解，垃圾拒；
/// - CSV 公式守衛 C1 控制前綴 round-trip；
/// - normalizedCode FT／R／$／中文名／短英文名；
/// - 合併泛稱強積金／保險戶口 keeper 跟實名；
/// - 通知顯示名剝 specials／format／C1。
/// Widget／Watch／WatchWidget private 邏輯
/// app 測試掂唔到，由 Node harness 驗 source；
/// web 同理。
final class OvernightRound251CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - 身份不可見表

    func testIdentityInvisibleSpecialsFormatC1() {
        for suffix in ["\u{FFF0}", "\u{20E3}", "\u{1BCA0}",
                       "\u{1D173}", "\u{13430}", "\u{0085}"] {
            XCTAssertEqual(
                LedgerSearch.identityKey("Mox" + suffix),
                LedgerSearch.identityKey("Mox"))
            XCTAssertEqual(
                LedgerSearch.identityKey("現金" + suffix),
                LedgerSearch.identityKey("現金"))
        }
        // 通知顯示名：淨 specials 行 fallback，
        // 夾喺名入面剝走。
        XCTAssertNil(
            NotificationHelper.sanitizedDisplayName(
                "\u{FFF0}\u{20E3}"))
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "惠\u{0085}康"),
            "惠康")
    }

    // MARK: - 短英文貨幣名

    func testPlainCurrencyNames() {
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("韓圜"),
            "KRW")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "renminbi"), "CNY")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("yuan"),
            "CNY")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("zloty"),
            "PLN")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("koruna"),
            "CZK")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("lira"),
            "TRY")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("dong"),
            "VND")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("pataca"),
            "MOP")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "pounds sterling"), "GBP")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "dirhams"), "AED")
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r251-watch"
            ])
        }
        XCTAssertEqual(parse("renminbi")?.currencyCode, "CNY")
        XCTAssertEqual(parse("pataca")?.currencyCode, "MOP")
        XCTAssertNil(parse("JPX"))
    }

    func testChingAmountPlainSimplifiedMarkers() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "forint 12800", currencyCode: "HUF"),
            1_280_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128.00 reais", currencyCode: "BRL"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "rand 128.00", currencyCode: "ZAR"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "rupees 128.00", currencyCode: "INR"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "HK dollars 128.00", currencyCode: "HKD"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128.00澳门元", currencyCode: "MOP"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "韩币12800", currencyCode: "KRW"),
            12_800)
        // 標記貨幣唔符照舊拒。
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "forint 12800", currencyCode: "HKD"))
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "128.00澳门元", currencyCode: "HKD"))
    }

    // MARK: - 備份數字欄後綴／英文短名

    func testBackupNumericSuffixAndEnglishNames() {
        func decode(_ amount: String) -> TransactionBackup? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"2026-12-01\","
                + "\"amountMinor\":\"" + amount + "\"}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first
        }
        XCTAssertEqual(decode("12,800RM")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800Rp")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800zł")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800Kč")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800$")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800HK$")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800新台币")?.amountMinor,
                       12_800)
        XCTAssertEqual(decode("yen12,800")?.amountMinor, 12_800)
        XCTAssertEqual(decode("12,800yen")?.amountMinor, 12_800)
        XCTAssertEqual(decode("renminbi12,800")?.amountMinor,
                       12_800)
        XCTAssertEqual(decode("12,800forints")?.amountMinor,
                       12_800)
        XCTAssertEqual(decode("HK dollars 12,800")?.amountMinor,
                       12_800)
        // 垃圾照舊成份拒，唔估數。
        XCTAssertNil(decode("12,800RMabc"))
        XCTAssertNil(decode("yenabc"))
    }

    // MARK: - CSV 公式守衛 C1

    func testCSVGuardC1Prefixes() {
        for prefix in ["\u{0080}", "\u{0085}", "\u{009F}"] {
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

    // MARK: - normalizedCode 其餘寫法

    func testNormalizedCodeRemainingForms() {
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("FT"), "HUF")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("R"), "ZAR")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("$"), "HKD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("港幣"), "HKD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("yen"), "JPY")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("renminbi"),
            "CNY")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("pataca"), "MOP")
        XCTAssertEqual(
            CurrencyMinorUnits.exponent(for: "dong"), 0)
        // 真未知照舊原樣。
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("XXX"), "XXX")
    }

    // MARK: - 合併泛稱強積金／保險戶口

    @MainActor
    func testMergeGenericMPFAccount() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r251-existing",
            source: .shortcut, status: .pending,
            accountName: "強積金戶口")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r251-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐強積金戶口")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐強積金戶口")
    }
}
