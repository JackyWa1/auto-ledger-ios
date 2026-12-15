import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round32（2026-12-15）backup／CSV／import／export
/// roundtrip fuzz 2 + Ching CSV + corrupt：
/// - 防公式單引號匯出／匯入規則唔一致：「'=SUM」每 round-trip
///   多個引號、「\rhello」誤加引號、NBSP padding／公式唔擋。
/// - 分隔符逐行估：tab／分號檔商戶名逗號多就成行錯位；
///   Ching tab／分號檔認唔到跌去月結單匯入。
/// - 歐洲小數逗號「128,50」變 12850 大 100 倍；全形數字、
///   NT$／円金額成行跳過；雙符號「--128」照入帳。
/// - Ching 認唔到嘅 Type 靜靜雞當支出，收入翻轉。
/// - 指紋欄位用「|」join，商戶／備註含「|」移位碰撞，
///   第二筆俾當重複唔見。
/// - 任意 JSON object 解碼做空備份，覆寫還原清走全部設定。
final class OvernightRound32BackupCSVFuzzTests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "customAccounts", "customCategories",
        "recurringRules", "cardRules", "savingsGoals",
        "openingBalances", "ledgerNames", "currentLedger",
        "allTags", "transactionTags"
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

    // MARK: - 防公式引號 round-trip

    func testEscapeGuardUnits() {
        XCTAssertEqual(CSVExporter.escape("'=SUM(A1)"), "''=SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("''=SUM(A1)"), "'''=SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("'普通商戶"), "'普通商戶")
        XCTAssertEqual(CSVExporter.escape("-128.00"), "-128.00",
                       "純數字唔係公式，唔加引號")
        XCTAssertEqual(CSVExporter.escape("\rhello"), "\"\rhello\"",
                       "CR 開頭唔係公式，唔好誤加引號")
        XCTAssertEqual(CSVExporter.escape("\u{00A0}惠康\u{00A0}"),
                       "\"\u{00A0}惠康\u{00A0}\"",
                       "NBSP 首尾 padding 要加引號保住")
        XCTAssertEqual(CSVFieldGuard.strippingGuard("''=SUM(A1)"),
                       "'=SUM(A1)", "剝一個，保留用戶原本嗰個")
        XCTAssertEqual(CSVFieldGuard.strippingGuard("'普通商戶"),
                       "'普通商戶")
    }

    @MainActor
    func testExportRoundTripFormulaAndWhitespaceMerchants() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let date = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 2, hour: 12))!
        let merchants = [
            "'=SUM(A1:A2)", "''=SUM(A1)", "\rhello",
            "\u{00A0}惠康\u{00A0}", "\u{00A0}=SUM(A1)", " '=SUM(A1)"
        ]
        let transactions = merchants.enumerated().map { index, merchant in
            LedgerTransaction(
                createdAt: date, amountMinor: 1000 + index,
                currencyCode: "HKD", direction: .expense,
                merchant: merchant, category: .other,
                fingerprint: "r32-rt-\(index)", source: .manual,
                status: .confirmed, accountName: "現金")
        }
        let csv = CSVExporter.csvText(transactions: transactions)
        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, merchants.count, "CSV：\(csv)")
        for (index, merchant) in merchants.enumerated() {
            XCTAssertEqual(
                rows.first { $0.fingerprint == "r32-rt-\(index)" }?.merchant,
                merchant,
                "商戶 round-trip 唔可以多／少引號或者唔見空白")
        }
    }

    // MARK: - 分隔符跟 header

    @MainActor
    func testStatementTabSemicolonMerchantCommasAndDecimalComma() throws {
        let context = try makeContext()
        let tab = "Date\tDescription\tAmount\n"
            + "2026-12-03\t惠康, 超級市場, 分店\t-86.50\n"
        _ = StatementImporter.importCSV(
            text: tab, context: context, ledgerName: "個人")
        // 歐洲分號檔：商戶有逗號、金額小數逗號。
        let semicolon = "Date;Description;Amount\n"
            + "2026-12-02;Shop, Central, HK, Floor 1;-128,50\n"
        _ = StatementImporter.importCSV(
            text: semicolon, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2, "實際：\(rows.map { $0.merchant })")
        XCTAssertTrue(rows.contains {
            $0.merchant == "惠康, 超級市場, 分店" && $0.amountMinor == 8650
        }, "tab 檔商戶逗號唔可以令成行錯位")
        XCTAssertTrue(rows.contains {
            $0.merchant == "Shop, Central, HK, Floor 1"
                && $0.amountMinor == 12850
        }, "小數逗號 128,50 係 128.50，唔係 12850")
    }

    @MainActor
    func testStatementNTDollarAndHalfCentRounding() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Amount
        2026-12-02,台北夜市,-NT$1000
        2026-12-03,半仙測試,-1.005
        2026-12-04,全形金額,-１２８．５０
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3, "實際：\(rows.map { $0.merchant })")
        let taipei = rows.first { $0.merchant == "台北夜市" }
        XCTAssertEqual(taipei?.currencyCode, "TWD")
        XCTAssertEqual(taipei?.amountMinor, 100000)
        XCTAssertEqual(
            rows.first { $0.merchant == "半仙測試" }?.amountMinor, 101,
            "1.005 四捨五入 101，同 Ching Decimal 一致")
        XCTAssertEqual(
            rows.first { $0.merchant == "全形金額" }?.amountMinor, 12850)
    }

    // MARK: - Ching 分隔符／Type／金額變體

    func testChingTabDelimitedAndTypeVariants() {
        let header = ["Date", "Type", "Amount", "Currency",
                      "Amount (HKD)", "Category", "Account",
                      "To account", "Note", "Description"]
            .joined(separator: "\t")
        let text = header + "\n"
            + "2026-12-02 09:00\texpense\t38.00\tHKD\t38.00\t餐飲\t信用卡\t\t\t咖啡, 大杯\n"
            + "2026-12-03 09:00\trefund\t20.00\tHKD\t20.00\t餐飲\t信用卡\t\t\t退款\n"
            + "2026-12-04 09:00\tincom\t100.00\tHKD\t100.00\t薪金\t銀行\t\t\t打錯字\n"
        XCTAssertTrue(ChingCSVImporter.isChingCSV(text: text),
                      "tab 分隔 Ching 檔都要認到")
        let parsed = ChingCSVImporter.parseDetailed(text: text)
        XCTAssertEqual(parsed.rows.count, 2)
        XCTAssertEqual(parsed.skippedCount, 1,
                       "認唔到嘅 Type 計壞行，唔好當支出翻轉收入")
        XCTAssertEqual(parsed.rows.first?.merchant, "咖啡, 大杯")
        XCTAssertEqual(parsed.rows.last?.direction, .income,
                       "refund 係收入")
    }

    func testChingMinorUnitsVariants() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("NT$1000", currencyCode: "TWD"),
            100000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("1000円", currencyCode: "JPY"),
            1000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("128,50", currencyCode: "EUR"),
            12850, "小數逗號唔好大 100 倍")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("1.234,56", currencyCode: "EUR"),
            123456)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("1,234.56", currencyCode: "HKD"),
            123456, "千分位寫法照舊")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("１２８．５０", currencyCode: "HKD"),
            12850)
        XCTAssertNil(
            ChingCSVImporter.minorUnits("--128", currencyCode: "HKD"),
            "雙符號係損壞寫法，唔入帳")
        XCTAssertNil(
            ChingCSVImporter.minorUnits("+-128", currencyCode: "HKD"))
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("-HK$128", currencyCode: "HKD"),
            12800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("HK$-128", currencyCode: "HKD"),
            12800)
    }

    // MARK: - 指紋「|」碰撞

    func testChingFingerprintPipeCollision() {
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-02 09:00,expense,38.00,HKD,38.00,餐飲,信用卡,,c,a|b
        2026-12-02 09:00,expense,38.00,HKD,38.00,餐飲,信用卡,,b|c,a
        """
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertNotEqual(rows[0].fingerprint, rows[1].fingerprint,
                          "欄位含「|」移位唔可以撞指紋")
        // Round175：v2 指紋而家喺 archaicFingerprint
        // （previous 係 v6、older 係 v5、oldest 係 v4、
        // ancient 係 v3，全部長度前綴唔撞）；撞嘅係 v2。
        XCTAssertEqual(rows[0].archaicFingerprint,
                       rows[1].archaicFingerprint,
                       "舊 v2 指紋的確會撞（證明碰撞存在）")
        let known = Set(ExpenseCategory.allCases.map { $0.rawValue })
        let fresh = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["信用卡"], knownCategoryNames: known,
            existingFingerprintCounts: [:])
        XCTAssertEqual(fresh.freshRows.count, 2, "兩筆都係真交易")
        // 舊版匯入過一筆（庫存 v2 指紋）：再入同一檔扣一筆。
        let again = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: [rows[0].archaicFingerprint],
            knownAccounts: ["信用卡"], knownCategoryNames: known,
            existingFingerprintCounts: [rows[0].archaicFingerprint: 1])
        XCTAssertEqual(again.duplicateCount, 1)
        XCTAssertEqual(again.freshRows.count, 1)
    }

    @MainActor
    func testStatementFingerprintPipeCollisionBothImported() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Note,Amount
        2026-12-02,a|b,c,-10.00
        2026-12-02,a,b|c,-10.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2,
                       "「|」移位碰撞唔可以令第二筆俾當重複")
        // 再入同一檔：兩筆都去重。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 2)
    }

    // MARK: - 損壞備份

    @MainActor
    func testBackupRandomJSONOverwriteDoesNotWipeSettings() throws {
        FeatureStore.customCategories = [
            CustomCategory(name: "貓咪", icon: "🐱", colorHex: "#123456")
        ]
        FeatureStore.openingBalances = ["現金": 10000]
        let context = try makeContext()
        // 揀錯檔：第二個 app 嘅 JSON，冇 version／transactions。
        let message = BackupHelper.restore(
            data: Data(#"{"hello":"world"}"#.utf8),
            context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("格式唔啱"), "實際：\(message)")
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name },
                       ["貓咪"], "唔係備份檔唔可以清走設定")
        XCTAssertEqual(FeatureStore.openingBalances["現金"], 10000)

        // 有 version 冇 transactions 一樣唔係真備份。
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(#"{"version":4}"#.utf8)))
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(#"{"transactions":[]}"#.utf8)))
        // 真空備份（有齊兩欄）照解到。
        XCTAssertNotNil(BackupHelper.decodeBackupFile(
            data: Data(#"{"version":4,"transactions":[]}"#.utf8)))
        // 版本太新照出版本訊息，唔俾格式檢查遮住。
        let future = BackupHelper.restore(
            data: Data(#"{"version":99,"transactions":[]}"#.utf8),
            context: context, mode: .overwrite)
        XCTAssertTrue(future.contains("版本太新"), "實際：\(future)")
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name },
                       ["貓咪"])
    }
}
