import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round227 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round223／219 之外
/// 新邊界）：
/// - 合併 keeper 泛稱戶口跟 candidate 實名戶口
///   （商戶冇升級嗰陣都跟），兩邊實名保留 keeper；
/// - CSV 公式守衛 |／% 開頭加引號、匯入剝返
///   一個（同 web _csvCell／unformula 同步）；
/// - 月結單斯里蘭卡／巴基斯坦盧比長名認
///   LKR／PKR，淨盧比照舊 INR；
/// - Watch／Ching 同長名照認，未知照拒；
/// - 備份日期香港 dd.MM.yy／dd-MM-yy／
///   dd/MM/yy 照解，壞日期照舊成份拒。
/// Web importKey 長度前綴（欄位移位碰撞）由
/// Node harness 驗，唔喺呢度。
final class OvernightRound227CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - 合併 keeper 泛稱戶口升級

    @MainActor
    func testMergeGenericAccountUpgradesWithoutMerchantUpgrade()
        throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        // 兩邊都係真商戶相近，商戶冇升級；keeper
        // 戶口係推斷嘅現金，candidate 有實名戶口。
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r227-existing",
            source: .shortcut, status: .pending,
            accountName: "現金")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r227-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐信用卡")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐信用卡")
        XCTAssertEqual(existing.merchant, "麥當勞")
    }

    // MARK: - CSV 公式守衛 |／%

    func testCSVFieldGuardPipePercentRoundTrip() {
        XCTAssertEqual(
            CSVFieldGuard.guarded("|SUM(A1)"), "'|SUM(A1)")
        XCTAssertEqual(
            CSVFieldGuard.guarded("%SUM(A1)"), "'%SUM(A1)")
        XCTAssertEqual(
            CSVFieldGuard.strippingGuard("'|SUM(A1)"),
            "|SUM(A1)")
        XCTAssertEqual(
            CSVFieldGuard.strippingGuard("'%SUM(A1)"),
            "%SUM(A1)")
        // 純數字／正常商戶照舊唔加；用戶原本嘅
        // 引號唔剝。
        XCTAssertEqual(
            CSVFieldGuard.guarded("-38.00"), "-38.00")
        XCTAssertEqual(CSVFieldGuard.guarded("百佳"), "百佳")
        XCTAssertEqual(
            CSVFieldGuard.strippingGuard("'普通商戶"),
            "'普通商戶")
    }

    // MARK: - 月結單斯里蘭卡／巴基斯坦盧比

    func testStatementSriLankaPakistanRupeeTwins()
        throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,斯里蘭卡盧比100.00,,900.00
        2026-12-02,Shop,巴基斯坦盧比100.00,,900.00
        2026-12-02,Market,盧比50.00,,900.00
        2026-12-02,Market,sri lanka rupee 25.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        // 長名唔俾淨「盧比」食做 INR；淨盧比照舊
        // INR；英文長名同樣認 LKR。
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }),
            ["LKR", "PKR", "INR"])
        XCTAssertEqual(
            Set(rows.filter { $0.currencyCode == "LKR" }
                .map { $0.amountMinor }),
            [10_000, 2_500])
        // 原檔再入照擋，唔變 8 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4)
    }

    // MARK: - Watch／Ching 長名盧比

    func testWatchSriLankaPakistanRupeeVariants() {
        func parse(_ currency: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 10_000,
                "watchCurrency": currency,
                "watchMerchant": "咖啡店",
                "watchExpenseID": "r227-watch"
            ])
        }
        XCTAssertEqual(parse("斯里蘭卡盧比")?.currencyCode, "LKR")
        XCTAssertEqual(parse("巴基斯坦盧比")?.currencyCode, "PKR")
        XCTAssertEqual(
            parse("sri lanka rupee")?.currencyCode, "LKR")
        XCTAssertEqual(
            parse("pakistan rupee")?.currencyCode, "PKR")
        // 淨盧比照舊 INR；真未知照舊成份拒。
        XCTAssertEqual(parse("盧比")?.currencyCode, "INR")
        XCTAssertNil(parse("JPX"))
        // 字串金額照舊拒（Round43 刻意設計）。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "10000",
            "watchCurrency": "LKR",
            "watchExpenseID": "r227-watch-string"
        ]))
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "斯里蘭卡盧比"),
            "LKR")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                "巴基斯坦盧比"),
            "PKR")
    }

    // MARK: - 備份香港兩位年日期

    func testBackupDayMonthTwoDigitYearDatesDecode() {
        func decode(_ createdAt: String) -> Date? {
            let json = "{\"version\":4,\"transactions\":[{"
                + "\"createdAt\":\"" + createdAt + "\","
                + "\"amountMinor\":6800}]}"
            return BackupHelper.decodeBackupFile(
                data: Data(json.utf8))?
                .transactions.first?.createdAt
        }
        // 香港日行先冇時區當香港時間，三種分隔符
        // 兩位年同 ISO 寫法同一刻。
        let iso = decode("2026-12-01 09:00:00")
        XCTAssertNotNil(iso)
        XCTAssertEqual(decode("01.12.26 09:00:00"), iso)
        XCTAssertEqual(decode("01-12-26 09:00:00"), iso)
        XCTAssertEqual(decode("01/12/26 09:00:00"), iso)
        XCTAssertEqual(
            decode("01.12.2026 09:00:00"), iso)
        // 壞日期回讀驗證擋住，成份照舊拒。
        XCTAssertNil(decode("31.02.26 09:00:00"))
        XCTAssertNil(decode("not-a-date"))
    }
}
