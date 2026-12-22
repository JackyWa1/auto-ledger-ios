import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round255 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round251 之外新邊界）：
/// - 身份不可見表 noncharacters（FDD0–FDEF／
///   FFFE／FFFF／plane 尾）sender／泛稱戶口
///   唔拆身份、CSV 公式守衛 round-trip、
///   通知顯示名剝走；
/// - normalizedCode 其餘 Ching 長名／短名／
///   中文長名（Australian dollars／ringgit／
///   zloty／紐元／澳大利亞元）；
/// - Ching 貨幣欄中文長名／口語名＋金額標記
///   長名排短名之前（波蘭茲羅提後綴），
///   標記唔符照舊拒；
/// - 備份數字欄英文長名／中文長名前後綴，
///   垃圾照舊拒；
/// - 合併泛稱帳戶寫法／個人／期貨戶口
///   keeper 跟實名；
/// - 備份 bool active／inactive。
/// Widget／Watch／WatchWidget private 邏輯
/// app 測試掂唔到，由 Node harness 驗 source；
/// web 同理。
final class OvernightRound255CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - noncharacters

    func testIdentityNoncharacters() {
        // Swift 6 rejects these noncharacters as source escapes. Keep the same test scalars.
        let first = String(decoding: [0xEF, 0xB7, 0x90], as: UTF8.self)
        let last = String(decoding: [0xEF, 0xB7, 0xAF], as: UTF8.self)
        for suffix in [first, last, "\u{FFFE}",
                       "\u{FFFF}", "\u{1FFFE}",
                       "\u{10FFFF}"] {
            XCTAssertEqual(
                LedgerSearch.identityKey("Mox" + suffix),
                LedgerSearch.identityKey("Mox"))
            XCTAssertEqual(
                LedgerSearch.identityKey("現金" + suffix),
                LedgerSearch.identityKey("現金"))
            let value = suffix + "=SUM(A1)"
            XCTAssertEqual(
                CSVFieldGuard.guarded(value), "'" + value)
            XCTAssertEqual(
                CSVFieldGuard.strippingGuard(
                    CSVFieldGuard.guarded(value)),
                value)
        }
        XCTAssertNil(
            NotificationHelper.sanitizedDisplayName(
                first + "\u{FFFE}"))
        XCTAssertEqual(
            NotificationHelper.sanitizedDisplayName(
                "惠" + first + "康"),
            "惠康")
        XCTAssertEqual(
            CSVFieldGuard.guarded("-38.00"), "-38.00")
    }

    // MARK: - normalizedCode 長名

    func testNormalizedCodeLongNames() {
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode(
                "Australian dollars"), "AUD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode(
                "Hong Kong dollars"), "HKD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("ringgit"),
            "MYR")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("zloty"),
            "PLN")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("koruna"),
            "CZK")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("紐元"), "NZD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("澳大利亞元"),
            "AUD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("波蘭茲羅提"),
            "PLN")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("韓圓"), "KRW")
        XCTAssertEqual(
            CurrencyMinorUnits.exponent(
                for: "Indonesian rupiah"), 0)
        // 真未知／多國共用名照舊原樣唔估。
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("XXX"), "XXX")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("克朗"), "克朗")
    }

    // MARK: - Ching 貨幣欄／金額標記長名

    func testChingLongChineseNames() {
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "澳大利亞元"), "AUD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("澳洲元"),
            "AUD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "新西蘭元"), "NZD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("港紙"),
            "HKD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "新加坡币"), "SGD")
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r255-watch"
            ])
        }
        XCTAssertEqual(parse("澳大利亞元")?.currencyCode,
                       "AUD")
        XCTAssertNil(parse("JPX"))
        // 金額標記長名排短名之前。
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128.00波蘭茲羅提", currencyCode: "PLN"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "澳大利亞元128.00", currencyCode: "AUD"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128.00馬來西亞令吉", currencyCode: "MYR"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "韓圓12800", currencyCode: "KRW"),
            12_800)
        // 標記貨幣唔符照舊拒。
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "128.00波蘭茲羅提", currencyCode: "HKD"))
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "澳大利亞元128.00", currencyCode: "HKD"))
    }

    // MARK: - 備份數字欄長名

    func testBackupNumericLongNames() {
        func decode(_ amount: String) -> TransactionBackup? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"2026-12-01\","
                + "\"amountMinor\":\"" + amount + "\"}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first
        }
        XCTAssertEqual(
            decode("Australian dollars 12,800")?.amountMinor,
            12_800)
        XCTAssertEqual(
            decode("12,800 Australian dollars")?.amountMinor,
            12_800)
        XCTAssertEqual(
            decode("South African rands 12,800")?.amountMinor,
            12_800)
        XCTAssertEqual(
            decode("澳大利亞元12,800")?.amountMinor, 12_800)
        XCTAssertEqual(
            decode("12,800澳大利亞元")?.amountMinor, 12_800)
        XCTAssertEqual(
            decode("12,800波蘭茲羅提")?.amountMinor, 12_800)
        // 垃圾照舊成份拒，唔估數。
        XCTAssertNil(decode("Australian dollars abc"))
        XCTAssertNil(decode("12,800澳大利亞元abc"))
    }

    // MARK: - 備份 bool active／inactive

    func testBackupBoolActiveInactive() {
        func decode(_ flag: String) -> TransactionBackup? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"2026-12-01\","
                + "\"amountMinor\":6800,"
                + "\"needsReview\":\"" + flag + "\"}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first
        }
        XCTAssertEqual(decode("active")?.needsReview, true)
        XCTAssertEqual(decode("inactive")?.needsReview, false)
        XCTAssertNil(decode("maybe"))
    }

    // MARK: - 合併泛稱帳戶寫法／個人戶口

    @MainActor
    func testMergeGenericAccountVariants() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r255-existing",
            source: .shortcut, status: .pending,
            accountName: "基金帳戶")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r255-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐基金帳戶")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐基金帳戶")
    }
}
