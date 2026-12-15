import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round231 capture／dedup-merge／backup／CSV／
/// Widget／Watch 審核回歸（Round227／223 之外
/// 新邊界）：
/// - 合併泛稱戶口加戶口後綴寫法（銀行戶口等），
///   keeper 升級、candidate 泛稱唔蓋 keeper；
/// - 備份字串欄 bool／小數照字面轉文字，物件
///   照舊成份拒；
/// - CSV 公式守衛雙向控制／annotation 前綴
///   加引號、匯入剝返一個（同 web 同步）；
/// - CSV unicode 空白喺引號欄之前唔食欄首身份。
/// Widget sanitizedName annotation 剝除同
/// WatchWidget hide 字串清洗喺 extension target
/// private，app 測試掂唔到，由 Node harness 驗
/// source；web _csvCell／unformula 同步同理。
final class OvernightRound231CaptureDedupBackupCSVWidgetWatchTests:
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

    // MARK: - 合併泛稱戶口後綴寫法

    @MainActor
    func testMergeGenericAccountSuffixVariants() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        // keeper 戶口係「銀行戶口」（canonical 表映射
        // 做泛稱銀行），candidate 有實名戶口要跟。
        let existing = LedgerTransaction(
            createdAt: base, amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00",
            fingerprint: "r231-existing",
            source: .shortcut, status: .pending,
            accountName: "銀行戶口")
        context.insert(existing)
        try context.save()
        let candidate = LedgerTransaction(
            createdAt: base.addingTimeInterval(300),
            amountMinor: 6_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            fingerprint: "r231-candidate",
            source: .shortcut, status: .pending,
            accountName: "匯豐信用卡")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.accountName, "匯豐信用卡")

        // 反過來 candidate 係「銀行戶口」泛稱，唔可以
        // 當實名蓋走 keeper 嘅現金。
        let existing2 = LedgerTransaction(
            createdAt: base.addingTimeInterval(86_400),
            amountMinor: 3_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 38.00",
            fingerprint: "r231-existing2",
            source: .shortcut, status: .pending,
            accountName: "現金")
        context.insert(existing2)
        try context.save()
        let candidate2 = LedgerTransaction(
            createdAt: base.addingTimeInterval(86_700),
            amountMinor: 3_800,
            currencyCode: "HKD", direction: .expense,
            merchant: "MCDONALD'S HK", category: .dining,
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 38.00",
            fingerprint: "r231-candidate2",
            source: .shortcut, status: .pending,
            accountName: "bank account")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate2),
            .duplicate)
        XCTAssertEqual(existing2.accountName, "現金")
    }

    // MARK: - 備份字串欄 bool／小數

    func testBackupStringFieldBoolAndDecimalDecode() {
        let json = "{\"version\":4,\"transactions\":[{"
            + "\"createdAt\":\"2026-12-01 09:00:00\","
            + "\"amountMinor\":6800,"
            + "\"merchant\":true,"
            + "\"cardLast4\":1234.5,"
            + "\"note\":12.5}]}"
        let decoded = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))?.transactions.first
        XCTAssertEqual(decoded?.merchant, "true")
        XCTAssertEqual(decoded?.cardLast4, "1234.5")
        XCTAssertEqual(decoded?.note, "12.5")
        // 物件型字串欄照舊唔估，成份拒。
        let bad = "{\"version\":4,\"transactions\":[{"
            + "\"createdAt\":\"2026-12-01 09:00:00\","
            + "\"amountMinor\":6800,"
            + "\"merchant\":{\"name\":\"x\"}}]}"
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(bad.utf8)))
    }

    // MARK: - CSV 公式守衛不可見前綴

    func testCSVFieldGuardBidiAnnotationPrefixRoundTrip() {
        for prefix in ["\u{202E}", "\u{2066}", "\u{061C}",
                       "\u{FFFC}", "\u{FE0F}"] {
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

    // MARK: - CSV unicode 空白引號欄

    func testCSVUnicodeSpaceBeforeQuotedField() {
        // em space／全形空格喺引號欄之前，欄內逗號
        // 唔可以照切；閉引號後 unicode 空白係格式
        // 空白，唔入內容。
        XCTAssertEqual(
            ChingCSVImporter.splitCSVLine(
                "\u{2003}\"一蘭, 拉麵\",128"),
            ["一蘭, 拉麵", "128"])
        XCTAssertEqual(
            ChingCSVImporter.splitCSVLine(
                "\u{3000}\"惠康\"\u{2003},38"),
            ["惠康", "38"])
        XCTAssertEqual(
            ChingCSVImporter.splitCSVRecords(
                "a,b\n\u{2003}\"x\ny\",2"),
            ["a,b", "\u{2003}\"x\ny\",2"])
    }
}
