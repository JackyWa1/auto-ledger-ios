import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round46（2026-12-15）backup／CSV fuzz 3：
/// - 空格／撇號千分位＋小數逗號「1 234,50」大 100 倍；
///   全形英文字母／＄金額成行跳過。
/// - 不可見前綴（BOM／零寬）＋公式匯出唔加防護引號。
/// - 備份 version:null／true 解做空備份，覆寫清設定；
///   淨日期／epoch 日期成份備份解碼失敗。
/// - 兩欄分號檔（Date;Amount）匯入 0 筆。
/// - CSV／PDF 匯入冇檔案大小上限、欄位冇長度上限；
///   備份設定清單冇數量上限。
/// - Ching 日期認唔到月份名／年月日寫法（月結單入到）。
final class OvernightRound46BackupCSVFuzz3Tests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "customAccounts", "customCategories",
        "recurringRules", "cardRules", "savingsGoals",
        "openingBalances", "ledgerNames", "currentLedger",
        "allTags", "transactionTags", "trustedMerchants"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.appLanguage = "zh-Hant"
    }

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        return context
    }

    // MARK: - 金額正規化

    func testGroupedThousandsAndFullwidthAmounts() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("1 234,50", currencyCode: "EUR"),
            123450, "空格千分位＋小數逗號唔好大 100 倍")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "1\u{00A0}234,50", currencyCode: "EUR"),
            123450, "NBSP 千分位同理")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "12 345 678,90", currencyCode: "EUR"),
            1_234_567_890)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("1'234.50", currencyCode: "CHF"),
            123450, "撇號千分位唔好成行跳過")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("1'234,50", currencyCode: "CHF"),
            123450)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("1 234.56", currencyCode: "HKD"),
            123456, "空格千分位＋小數點照舊")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("ＨＫ＄１２８", currencyCode: "HKD"),
            12800, "全形英文字母／＄要認到貨幣標記")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "（１２８．５０）", currencyCode: "HKD"),
            12850, "全形括號負數要入到")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("−128.00", currencyCode: "HKD"),
            12800, "數學減號要認到")
    }

    @MainActor
    func testStatementSemicolonGroupedDecimalComma() throws {
        let context = try makeContext()
        let text = "Date;Description;Amount\n"
            + "2026-12-02;歐洲超市;-1 234,50\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amountMinor, 123450,
                       "月結單流程空格千分位小數逗號唔好大 100 倍")
    }

    // MARK: - 防公式不可見前綴

    func testInvisiblePrefixFormulaGuard() {
        for merchant in ["\u{FEFF}=SUM(A1)", "\u{200B}=SUM(A1)",
                         "\u{0001}=SUM(A1)", "\u{2060}@SUM(A1)"] {
            XCTAssertEqual(CSVExporter.escape(merchant), "'" + merchant,
                           "不可見前綴＋公式要加防護引號")
            XCTAssertEqual(
                CSVFieldGuard.strippingGuard("'" + merchant), merchant,
                "匯入剝返一個，round-trip 不變")
        }
        XCTAssertEqual(CSVExporter.escape("\u{FEFF}惠康"), "\u{FEFF}惠康",
                       "不可見前綴＋普通商戶唔加引號")
    }

    // MARK: - 備份 version／日期

    @MainActor
    func testBackupNonIntegerVersionRejected() throws {
        FeatureStore.customCategories = [
            CustomCategory(name: "貓咪", icon: "🐱", colorHex: "#123456")
        ]
        for json in [#"{"version":null,"transactions":[]}"#,
                     #"{"version":true,"transactions":[]}"#,
                     #"{"version":"4","transactions":[]}"#,
                     #"{"version":4.5,"transactions":[]}"#] {
            XCTAssertNil(
                BackupHelper.decodeBackupFile(data: Data(json.utf8)),
                "version 唔係整數係損壞檔：\(json)")
        }
        let context = try makeContext()
        let message = BackupHelper.restore(
            data: Data(#"{"version":null,"transactions":[]}"#.utf8),
            context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("格式唔啱"), "實際：\(message)")
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name },
                       ["貓咪"], "損壞備份唔可以清走設定")
        XCTAssertNotNil(BackupHelper.decodeBackupFile(
            data: Data(#"{"version":4,"transactions":[]}"#.utf8)),
            "真空備份照解到")
    }

    func testBackupDateOnlyAndEpochDates() {
        let json = #"""
        {"version":4,"exportedAt":1764547200,"transactions":[
          {"createdAt":"2026-12-01","amountMinor":12800,
           "merchant":"惠康","fingerprint":"r46-date-only"},
          {"createdAt":"2026-12-02 10:30:00","amountMinor":500,
           "merchant":"咖啡","fingerprint":"r46-no-tz"},
          {"createdAt":1764633600,"amountMinor":700,
           "merchant":"車費","fingerprint":"r46-epoch"}
        ]}
        """#
        let backup = BackupHelper.decodeBackupFile(data: Data(json.utf8))
        XCTAssertEqual(backup?.transactions.count, 3,
                       "淨日期／冇時區／epoch 日期都要解到")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let first = backup?.transactions.first?.createdAt
        XCTAssertEqual(first.map {
            calendar.dateComponents([.year, .month, .day], from: $0).day
        }, 1, "淨日期當香港時間嗰日")
        // 唔存在嘅日期唔可以寬鬆解析變另一日。
        let bad = #"""
        {"version":4,"transactions":[
          {"createdAt":"2026-02-31","amountMinor":100,
           "fingerprint":"r46-bad-date"}]}
        """#
        XCTAssertNil(BackupHelper.decodeBackupFile(data: Data(bad.utf8)),
                     "2026-02-31 唔可以變 3 月 3 號")
    }

    // MARK: - 分隔符／日期格式

    @MainActor
    func testStatementTwoColumnSemicolon() throws {
        let context = try makeContext()
        let text = "Date;Amount\n2026-12-02;-128.00\n2026-12-03;500.00\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2,
                       "兩欄分號檔得一個分號都要認到分隔符")
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 12800 && $0.direction == .expense
        })
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 50000 && $0.direction == .income
        })
    }

    func testChingDateFormatVariants() {
        let header = "Date,Type,Amount,Currency,Amount (HKD),"
            + "Category,Account,To account,Note,Description"
        let text = header + "\n"
            + "01-Dec-2026,expense,10.00,HKD,10.00,餐飲,信用卡,,,甲\n"
            + "\"Dec 2, 2026\",expense,20.00,HKD,20.00,餐飲,信用卡,,,乙\n"
            + "2026年12月3日,expense,30.00,HKD,30.00,餐飲,信用卡,,,丙\n"
            + "04.12.2026,expense,40.00,HKD,40.00,餐飲,信用卡,,,丁\n"
            + "20261205,expense,50.00,HKD,50.00,餐飲,信用卡,,,戊\n"
            + "31-Feb-2026,expense,60.00,HKD,60.00,餐飲,信用卡,,,壞一\n"
            + "2026年2月31日,expense,70.00,HKD,70.00,餐飲,信用卡,,,壞二\n"
            + "20260231,expense,80.00,HKD,80.00,餐飲,信用卡,,,壞三\n"
        let parsed = ChingCSVImporter.parseDetailed(text: text)
        XCTAssertEqual(parsed.rows.count, 5,
                       "月份名／年月日／dd.MM.yyyy／yyyyMMdd 都要入到")
        XCTAssertEqual(parsed.skippedCount, 3,
                       "唔存在嘅日期計壞行，唔好寬鬆解析變另一日")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        XCTAssertEqual(parsed.rows.map {
            calendar.dateComponents([.day], from: $0.date).day ?? 0
        }, [1, 2, 3, 4, 5])
    }

    // MARK: - 大小／長度／數量上限

    @MainActor
    func testImportSizeAndFieldCaps() throws {
        let context = try makeContext()
        let huge = String(
            repeating: "a",
            count: StatementImporter.maxImportDataBytes + 1)
        let message = StatementImporter.importCSV(
            text: huge, context: context, ledgerName: "個人")
        XCTAssertTrue(message.contains("太大"), "實際：\(message)")
        XCTAssertEqual(
            ChingCSVImporter.parseDetailed(text: huge).rows.count, 0,
            "Ching 流程同樣封頂")

        let longMerchant = String(repeating: "商", count: 600)
        let longNote = String(repeating: "註", count: 5000)
        let text = "Date,Description,Note,Amount\n"
            + "2026-12-02,\(longMerchant),\(longNote),-10.00\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.merchant.count, 500,
                       "商戶欄封頂，同備份還原一致")
        XCTAssertEqual(rows.first?.note.count, 4000, "備註欄封頂")
        XCTAssertLessThanOrEqual(rows.first?.rawMessage?.count ?? 0, 4000,
                                 "原始行封頂")
    }

    func testChingFieldCaps() {
        let longMerchant = String(repeating: "商", count: 600)
        let header = "Date,Type,Amount,Currency,Amount (HKD),"
            + "Category,Account,To account,Note,Description"
        let text = header + "\n2026-12-02,expense,10.00,HKD,10.00,"
            + "餐飲,信用卡,,\(String(repeating: "註", count: 5000)),"
            + longMerchant + "\n"
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.merchant.count, 500)
        XCTAssertEqual(rows.first?.note.count, 4000)
    }

    func testBackupSettingsCountCaps() {
        let categories = (0..<2500).map {
            CustomCategory(name: "分類\($0)", icon: "🐾",
                           colorHex: "#748695")
        }
        XCTAssertEqual(
            BackupHelper.normalizedCustomCategories(categories).count,
            2000, "自訂分類清單封頂")
        XCTAssertEqual(
            FeatureStore.normalizedLedgers(
                (0..<250).map { "帳本\($0)" }).count,
            200, "帳本清單封頂")
        var backup = LedgerBackupFile(
            transactions: [], openingBalances: [:],
            customCategories: [], recurringRules: [], cardRules: [],
            savingsGoals: [], ledgers: [])
        backup.trustedMerchants = (0..<6000).map { "商戶\($0)" }
        BackupHelper.applyRestoredSettings(backup, mode: .overwrite)
        XCTAssertEqual(FeatureStore.trustedMerchants.count, 5000,
                       "信任商戶清單封頂，唔好成份寫入 defaults")
    }
}
