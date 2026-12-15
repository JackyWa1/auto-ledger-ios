import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round235 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round231／227 之外
/// 新邊界）：
/// - 身份不可見表同通知／web 對齊（ALM／CGJ／
///   annotation／filler），sender／泛稱戶口
///   夾呢啲字元照認同一身份；
/// - 備份日期 yyyy.MM.dd／yyyy年M月d日／
///   yyyyMMdd 照解，壞日期照舊成份拒；
/// - CSV 公式守衛 CGJ／蒙古文／不可見運算符／
///   廢棄格式前綴加引號、匯入剝返一個
///   （同 web 同步）；
/// - 月結單／Ching／Watch 長名貨幣（瑞典克朗／
///   科威特第納爾／墨西哥比索等）認返代碼，
///   淨克朗／比索多國共用照舊唔估。
/// Widget sanitizedName／cleanedFingerprint 同
/// extension 貨幣符號形喺 extension target
/// private，app 測試掂唔到，由 Node harness 驗
/// source；web _csvCell／_backupDateStr 同理。
final class OvernightRound235CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - 身份不可見字元

    @MainActor
    func testIdentityInvisibleSupersetAndMergeGeneric()
        throws {
        // sender／戶口／商戶夾 ALM／annotation／
        // CGJ／filler 同乾淨寫法同一身份。
        XCTAssertEqual(
            LedgerSearch.identityKey("Mox\u{061C}"),
            LedgerSearch.identityKey("Mox"))
        XCTAssertEqual(
            LedgerSearch.identityKey("現金\u{FFF9}"),
            LedgerSearch.identityKey("現金"))
        XCTAssertEqual(
            LedgerSearch.identityKey("麥當勞\u{034F}"),
            LedgerSearch.identityKey("麥當勞"))
        XCTAssertEqual(
            LedgerSearch.identityKey("\u{3164}"),
            "")
        // keeper 泛稱戶口夾 annotation，合併照跟
        // candidate 實名戶口，結餘唔扣錯邊。
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r235-existing",
            source: .shortcut, status: .pending,
            accountName: "現金\u{FFF9}")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r235-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐信用卡")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐信用卡")
    }

    // MARK: - 備份日期寫法

    func testBackupYearFirstDateVariantsDecode() {
        func decode(_ createdAt: String) -> Date? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"" + createdAt + "\","
                + "\"amountMinor\":6800}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first?.createdAt
        }
        let iso = decode("2026-12-01 09:00:00")
        XCTAssertNotNil(iso)
        XCTAssertEqual(decode("2026.12.01 09:00:00"), iso)
        XCTAssertEqual(decode("2026年12月1日 09:00:00"), iso)
        // yyyyMMdd 冇時間，同 ISO 淨日期同一刻。
        XCTAssertEqual(
            decode("20261201"), decode("2026-12-01"))
        // 壞日期回讀驗證擋住，成份照舊拒。
        XCTAssertNil(decode("2026.02.31 09:00:00"))
        XCTAssertNil(decode("20260231"))
        XCTAssertNil(decode("not-a-date"))
    }

    // MARK: - CSV 公式守衛不可見前綴

    func testCSVFieldGuardCgjOperatorPrefixRoundTrip() {
        for prefix in ["\u{034F}", "\u{180B}", "\u{180F}",
                       "\u{2061}", "\u{2064}", "\u{206A}",
                       "\u{206F}"] {
            let value = prefix + "=SUM(A1)"
            XCTAssertEqual(
                CSVFieldGuard.guarded(value), "'" + value)
            XCTAssertEqual(
                CSVFieldGuard.strippingGuard("'" + value),
                value)
        }
        // 正常商戶／純數字照舊唔加。
        XCTAssertEqual(CSVFieldGuard.guarded("百佳"), "百佳")
        XCTAssertEqual(
            CSVFieldGuard.guarded("-38.00"), "-38.00")
    }

    // MARK: - 月結單長名貨幣

    func testStatementLongCurrencyNameTwins() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,瑞典克朗100.00,,900.00
        2026-12-02,Shop,科威特第納爾10.000,,900.00
        2026-12-02,Market,墨西哥比索100.00,,900.00
        2026-12-02,Market,swedish krona 25.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["SEK", "KWD", "MXN"])
        XCTAssertEqual(
            Set(rows.filter { $0.currencyCode == "SEK" }
                .map { $0.amountMinor }),
            [10_000, 2_500])
        // KWD 三位小數：10.000 係 10000 minor。
        XCTAssertEqual(
            rows.filter { $0.currencyCode == "KWD" }
                .map { $0.amountMinor },
            [10_000])
        // 原檔再入照擋，唔變 8 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
    }

    // MARK: - Watch／Ching 長名貨幣

    func testWatchChingLongCurrencyNames() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r235-watch"
            ])
        }
        XCTAssertEqual(parse("瑞典克朗")?.currencyCode, "SEK")
        XCTAssertEqual(parse("挪威克朗")?.currencyCode, "NOK")
        XCTAssertEqual(parse("丹麥克朗")?.currencyCode, "DKK")
        XCTAssertEqual(
            parse("科威特第納爾")?.currencyCode, "KWD")
        XCTAssertEqual(
            parse("巴林第納爾")?.currencyCode, "BHD")
        XCTAssertEqual(
            parse("阿曼里亞爾")?.currencyCode, "OMR")
        XCTAssertEqual(
            parse("沙特里亞爾")?.currencyCode, "SAR")
        XCTAssertEqual(
            parse("卡塔爾里亞爾")?.currencyCode, "QAR")
        XCTAssertEqual(
            parse("墨西哥比索")?.currencyCode, "MXN")
        XCTAssertEqual(
            parse("swedish krona")?.currencyCode, "SEK")
        // 淨克朗／比索多國共用唔估；真未知照舊拒；
        // 字串金額照舊拒（Round43 刻意設計）。
        XCTAssertNil(parse("克朗"))
        XCTAssertNil(parse("比索"))
        XCTAssertNil(parse("JPX"))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "SEK",
            "watchExpenseID": "r235-watch-string"
        ]))
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("瑞典克朗"),
            "SEK")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "mexican peso"),
            "MXN")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("克朗"),
            "克朗")
    }
}
