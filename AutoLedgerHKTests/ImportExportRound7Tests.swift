import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round7（2026-12-13 連續 test-fix）匯入／匯出審計：
/// - Ching／月結單去重以前用 Set，同一檔兩筆完全相同嘅真交易
///   第二筆俾當重複靜靜雞唔見；改 multiset 按現有筆數扣。
/// - Ching 壞行（日期／金額唔啱）以前靜靜雞跳過冇報告；
///   header 前有說明行、冇 Amount／Currency 欄成個檔入唔到。
/// - 引號淨係欄首先特殊，商戶名吋號（12" 螢幕）唔再黏埋成行。
/// - PDF 空白分隔行照 header 欄序讀會將結餘當 Credit，
///   支出變巨額收入；改啟發式＋剔結餘。
/// - 自己匯出 CSV 再匯入：ISO 日期、轉帳方向、戶口／分類／
///   備註／狀態／標籤／回贈等欄以前全部唔見或變收入。
/// - 匯出負金額俾防公式引號變文字；大金額經 Double 差仙。
/// - Big5 銀行 CSV 以前解唔到；分號／tab 分隔認唔到。
/// - 大檔逐行 predicate fetch + 逐格式建 DateFormatter 好慢。
final class ImportExportRound7Tests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedLanguage: String?
    private var savedCustomAccounts: [String]?

    override func setUp() {
        super.setUp()
        savedLanguage = UserDefaults.standard.string(forKey: "appLanguage")
        savedCustomAccounts =
            UserDefaults.standard.stringArray(forKey: "customAccounts")
        FeatureStore.appLanguage = "zh-Hant"
    }

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        if let savedLanguage = savedLanguage {
            FeatureStore.appLanguage = savedLanguage
        } else {
            UserDefaults.standard.removeObject(forKey: "appLanguage")
        }
        if let savedCustomAccounts = savedCustomAccounts {
            UserDefaults.standard.set(savedCustomAccounts,
                                      forKey: "customAccounts")
        } else {
            UserDefaults.standard.removeObject(forKey: "customAccounts")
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

    private func ymd(_ date: Date) -> [Int] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return [parts.year ?? -1, parts.month ?? -1, parts.day ?? -1]
    }

    // MARK: - Ching multiset 去重

    @MainActor
    func testChingIdenticalRowsBothKeptAndReimportSkipsBoth() throws {
        // 同分鐘買兩杯咖啡：兩行完全相同，係兩筆真交易。
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-02 09:00,expense,38.00,HKD,38.00,餐飲,信用卡,,,咖啡
        2026-12-02 09:00,expense,38.00,HKD,38.00,餐飲,信用卡,,,咖啡
        """
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 2)
        let known = Set(ExpenseCategory.allCases.map { $0.rawValue })
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["信用卡"], knownCategoryNames: known,
            existingFingerprintCounts: [:])
        XCTAssertEqual(preview.freshRows.count, 2, "第二筆相同真交易唔可以俾當重複")
        XCTAssertEqual(preview.duplicateCount, 0)

        let context = try makeContext()
        let inserted = ChingCSVImporter.performImport(
            preview: preview, choices: [:],
            context: context, ledgerName: "個人")
        XCTAssertEqual(inserted, 2)

        // 再入同一檔：庫有 2 筆，兩筆都跳過。
        let again = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: Set(rows.map { $0.fingerprint }),
            knownAccounts: ["信用卡"], knownCategoryNames: known,
            existingFingerprintCounts: [rows[0].fingerprint: 2])
        XCTAssertEqual(again.freshRows.count, 0)
        XCTAssertEqual(again.duplicateCount, 2)

        // 庫得 1 筆（例如刪咗一筆）：入返 1 筆。
        let partial = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: Set(rows.map { $0.fingerprint }),
            knownAccounts: ["信用卡"], knownCategoryNames: known,
            existingFingerprintCounts: [rows[0].fingerprint: 1])
        XCTAssertEqual(partial.freshRows.count, 1)
        XCTAssertEqual(partial.duplicateCount, 1)
    }

    // MARK: - Ching 壞行報告／格式變體

    func testChingBadRowsCountedAndPreambleHeader() {
        let text = """
        Ching 匯出紀錄
        匯出日期,2026-12-13
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-02 09:00,expense,38.00,HKD,38.00,餐飲,信用卡,,,咖啡
        2026-02-31 09:00,expense,38.00,HKD,38.00,餐飲,信用卡,,,壞日期
        2026-12-03 09:00,expense,abc,HKD,38.00,餐飲,信用卡,,,壞金額
        2026-12-04 09:00,expense,0.00,HKD,0.00,餐飲,信用卡,,,零金額
        2026-12-05 09:00,expense,12.34.56,HKD,12.34,餐飲,信用卡,,,壞小數
        """
        XCTAssertTrue(ChingCSVImporter.isChingCSV(text: text),
                      "header 前有說明行都要認到 Ching 格式")
        let parsed = ChingCSVImporter.parseDetailed(text: text)
        XCTAssertEqual(parsed.rows.count, 1)
        XCTAssertEqual(parsed.skippedCount, 4,
                       "壞日期／壞金額／零金額／壞小數要計數報告，唔好靜靜雞唔見")
    }

    func testChingMissingAmountCurrencyColumnsAndAmountVariants() {
        // 得 Amount (HKD) 冇 Amount／Currency：用港幣欄入。
        let noAmount = """
        Date,Type,Amount (HKD),Category,Account,Description
        2026-12-02 09:00,expense,128.00,超市,信用卡,惠康
        """
        let rows = ChingCSVImporter.parse(text: noAmount)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amountMinor, 12800)
        XCTAssertEqual(rows.first?.currencyCode, "HKD")

        // 括號負數／尾隨負號／貨幣符號／貨幣欄符號寫法。
        let variants = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-02 09:00,expense,(128.00),HK$,128.00,超市,信用卡,,,惠康
        2026-12-03 09:00,expense,86.50-,港幣,86.50,超市,信用卡,,,百佳
        2026-12-04 09:00,expense,¥1000,¥,52.30,娛樂,信用卡,,,戲院
        02/12/2026 10:00,expense,-HK$38.00,HKD,38.00,餐飲,信用卡,,,咖啡
        """
        let variantRows = ChingCSVImporter.parse(text: variants)
        XCTAssertEqual(variantRows.count, 4)
        XCTAssertEqual(variantRows[0].amountMinor, 12800)
        XCTAssertEqual(variantRows[0].currencyCode, "HKD")
        XCTAssertEqual(variantRows[1].amountMinor, 8650)
        XCTAssertEqual(variantRows[2].amountMinor, 1000)
        XCTAssertEqual(variantRows[2].currencyCode, "JPY")
        XCTAssertEqual(variantRows[3].amountMinor, 3800)
        XCTAssertEqual(ymd(variantRows[3].date), [2026, 12, 2],
                       "dd/MM/yyyy 係香港日／月次序")
    }

    func testChingInchQuoteMerchantDoesNotSwallowRow() {
        // 商戶名有吋號，之後仲有欄位；以前引號 toggle 令之後
        // 逗號唔切，成行欄位黏埋。
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-02 09:00,expense,1999.00,HKD,1999.00,購物,信用卡,,保養,12" 螢幕
        2026-12-03 09:00,expense,38.00,HKD,38.00,餐飲,信用卡,,,咖啡
        """
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].merchant, "12\" 螢幕")
        XCTAssertEqual(rows[0].note, "保養")
        XCTAssertEqual(rows[1].merchant, "咖啡")
    }

    // MARK: - 月結單 multiset／壞行／訊息

    @MainActor
    func testStatementIdenticalRowsNoBalanceBothKept() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Amount,Currency
        2026-12-02,港鐵,-12.50,HKD
        2026-12-02,港鐵,-12.50,HKD
        2026-12-03,壞行,xyz,HKD
        """
        let message = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2, "冇結餘欄分嘅相同兩筆都係真交易")
        XCTAssertTrue(message.contains("新增 2"), "實際：\(message)")
        XCTAssertTrue(message.contains("重複 0"), "實際：\(message)")
        XCTAssertTrue(message.contains("認唔到 1"), "實際：\(message)")

        let again = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2, "再入同一檔兩筆都跳過")
        XCTAssertTrue(again.contains("新增 0"), "實際：\(again)")
        XCTAssertTrue(again.contains("重複 2"), "實際：\(again)")
    }

    @MainActor
    func testStatementEnglishMessageBreakdown() throws {
        FeatureStore.appLanguage = "en"
        let context = try makeContext()
        let text = """
        Date,Description,Amount
        2026-12-02,Wellcome,-128.00
        garbage line here
        """
        let message = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        XCTAssertTrue(message.contains("added 1"), "實際：\(message)")
        XCTAssertTrue(message.contains("0 duplicates"), "實際：\(message)")
        XCTAssertTrue(message.contains("1 unrecognised"), "實際：\(message)")
    }

    @MainActor
    func testStatementInvalidDateSkippedUSFallbackKept() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Amount
        31/02/2026,壞日期,-10.00
        02/13/2026,美式日期,-11.00
        2026-02-31,壞 ISO,-12.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1, "31/02 同 2026-02-31 唔可以靜靜雞變 3 月入帳")
        XCTAssertEqual(rows.first.map { ymd($0.createdAt) }, [2026, 2, 13])
    }

    // MARK: - PDF 空白分隔行

    @MainActor
    func testPDFWhitespaceLinesBalanceNotCredit() throws {
        // PDF 抽文：header 同數據行都係空白分隔，結餘係最後
        // 一個金額。以前照欄序讀將結餘當 Credit，支出變收入。
        let context = try makeContext()
        let text = """
        Date Description Debit Credit Balance
        2026-12-02 惠康 超級市場 128.00 9872.00
        2026-12-03 SALARY 30000.00 CR 39872.00
        2026-12-04 港鐵 12.50 DR 39859.50
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3)
        let wellcome = rows.first { $0.merchant.contains("惠康") }
        XCTAssertEqual(wellcome?.amountMinor, 12800)
        XCTAssertEqual(wellcome?.direction, .expense)
        let salary = rows.first { $0.merchant.contains("SALARY") }
        XCTAssertEqual(salary?.amountMinor, 3000000)
        XCTAssertEqual(salary?.direction, .income)
        let mtr = rows.first { $0.merchant.contains("港鐵") }
        XCTAssertEqual(mtr?.amountMinor, 1250)
        XCTAssertEqual(mtr?.direction, .expense)
    }

    // MARK: - 分隔符變體／Big5

    @MainActor
    func testSemicolonAndTabWithCommaMerchant() throws {
        let context = try makeContext()
        let semicolon = """
        Date;Description;Amount
        2026-12-02;惠康;-128.00
        """
        _ = StatementImporter.importCSV(
            text: semicolon, context: context, ledgerName: "個人")
        let tab = "Date\tDescription\tAmount\n"
            + "2026-12-03\t惠康, 超級市場\t-86.50\n"
        _ = StatementImporter.importCSV(
            text: tab, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.contains { $0.merchant == "惠康, 超級市場" },
                      "tab 檔商戶名有逗號唔可以俾逗號切散")
    }

    @MainActor
    func testBig5DecodeAndImport() throws {
        // 「日期,商戶,金額\n2026-12-02,惠康,-128.00」Big5 bytes。
        let hex = "a4e9b4c12cb0d3a4e12caaf7c3420a"
            + "323032362d31322d30322cb466b1642c2d3132382e3030"
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        let text = StatementImporter.decodeText(data: data)
        XCTAssertNotNil(text)
        XCTAssertTrue(text?.contains("惠康") ?? false, "實際：\(text ?? "nil")")
        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: text ?? "", context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.merchant, "惠康")
        XCTAssertEqual(rows.first?.amountMinor, 12800)
    }

    // MARK: - 匯出 round-trip

    @MainActor
    func testExportRoundTripPreservesFields() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        func date(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(
                year: 2026, month: 12, day: day, hour: hour))!
        }
        let tricky = LedgerTransaction(
            createdAt: date(2, 12), amountMinor: 12800, currencyCode: "HKD",
            direction: .expense, merchant: "惠康, \"特價\"\n第二行🐱",
            category: .supermarket, cardLast4: "1234", sender: "Mox",
            fingerprint: "r7-rt-1", needsReview: true, source: .manual,
            status: .confirmed, accountName: "Mox", note: "買餸, 備註",
            tags: "屋企,超市")
        tricky.cashbackMinor = 128
        let transfer = LedgerTransaction(
            createdAt: date(3, 9), amountMinor: 10000, currencyCode: "HKD",
            direction: .transfer, merchant: "八達通增值",
            category: .transport, fingerprint: "r7-rt-2", source: .manual,
            status: .confirmed, accountName: "信用卡")
        transfer.destinationAccount = "八達通"
        let foreign = LedgerTransaction(
            createdAt: date(4, 20), amountMinor: 1000, currencyCode: "JPY",
            direction: .expense, merchant: "東京戲院🎬",
            category: .other, fingerprint: "r7-rt-3", source: .manual,
            status: .pending, accountName: "信用卡")
        foreign.customCategoryName = "旅行✈️"
        foreign.hkdMinor = 5230
        foreign.cashbackMinor = -50
        let formula = LedgerTransaction(
            createdAt: date(5, 8), amountMinor: -3800, currencyCode: "HKD",
            direction: .expense, merchant: "=SUM(A1:A2)",
            category: .dining, fingerprint: "r7-rt-4", source: .manual,
            status: .confirmed, accountName: "現金")

        let csv = CSVExporter.csvText(
            transactions: [tricky, transfer, foreign, formula])
        XCTAssertTrue(csv.contains(",-38.00,"),
                      "負金額唔可以加防公式引號變文字：\(csv)")
        XCTAssertFalse(csv.contains("'-38.00"))

        let context = try makeContext()
        let message = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 4, "訊息：\(message)")

        let importedTricky = rows.first { $0.amountMinor == 12800 }
        XCTAssertEqual(importedTricky?.merchant, "惠康, \"特價\"\n第二行🐱")
        XCTAssertEqual(importedTricky?.direction, .expense)
        XCTAssertEqual(importedTricky?.category, .supermarket)
        XCTAssertEqual(importedTricky?.accountName, "Mox")
        XCTAssertEqual(importedTricky?.note, "買餸, 備註")
        XCTAssertEqual(importedTricky?.status, .confirmed)
        XCTAssertEqual(importedTricky?.cardLast4, "1234")
        XCTAssertEqual(importedTricky?.sender, "Mox")
        XCTAssertEqual(importedTricky?.needsReview, true)
        XCTAssertEqual(importedTricky?.cashbackMinor, 128)
        // Overnight round5 (Part C C11)：tags 欄改 JSON 編碼，
        // 標籤含逗號／分號都唔拆爛；解碼後要同原標籤一致。
        XCTAssertEqual(importedTricky.map { BackupHelper.decodeTags($0.tags) },
                       ["屋企", "超市"])
        XCTAssertEqual(importedTricky.map { ymd($0.createdAt) },
                       [2026, 12, 2])

        let importedTransfer = rows.first { $0.direction == .transfer }
        XCTAssertNotNil(importedTransfer, "轉帳再匯入唔可以變收入")
        XCTAssertEqual(importedTransfer?.destinationAccount, "八達通")
        XCTAssertEqual(importedTransfer?.accountName, "信用卡")

        let importedForeign = rows.first { $0.currencyCode == "JPY" }
        XCTAssertEqual(importedForeign?.amountMinor, 1000)
        XCTAssertEqual(importedForeign?.hkdMinor, 5230)
        XCTAssertEqual(importedForeign?.customCategoryName, "旅行✈️")
        XCTAssertEqual(importedForeign?.cashbackMinor, -50)
        XCTAssertEqual(importedForeign?.status, .pending)

        let importedFormula = rows.first { $0.merchant.hasPrefix("=") }
        XCTAssertEqual(importedFormula?.merchant, "=SUM(A1:A2)",
                       "防公式引號再匯入要剝返")
        XCTAssertEqual(importedFormula?.amountMinor, 3800)
        XCTAssertEqual(importedFormula?.direction, .expense)
    }

    func testExportEscapeAndFormatMinor() {
        XCTAssertEqual(CSVExporter.escape("-128.00"), "-128.00")
        XCTAssertEqual(CSVExporter.escape("+852"), "+852")
        XCTAssertEqual(CSVExporter.escape("-abc"), "'-abc")
        XCTAssertEqual(CSVExporter.escape("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(CSVExporter.escape(" 惠康 "), "\" 惠康 \"")
        XCTAssertEqual(CSVExporter.formatMinor(12800, divisor: 100), "128.00")
        XCTAssertEqual(CSVExporter.formatMinor(-5, divisor: 100), "-0.05")
        XCTAssertEqual(CSVExporter.formatMinor(1000, divisor: 1), "1000.00")
        XCTAssertEqual(CSVExporter.formatMinor(-50, divisor: 1), "-50.00")
        // 超出 Double 精確整數範圍嘅 minor 都要一仙不差。
        XCTAssertEqual(
            CSVExporter.formatMinor(9_007_199_254_740_993, divisor: 100),
            "90071992547409.93")
    }

    // MARK: - 大檔

    @MainActor
    func testLargeStatementImportAndReimport() throws {
        var lines = ["Date,Description,Debit,Credit,Balance"]
        var balance = 1_000_000.0
        for index in 0..<3000 {
            balance -= 12.50
            lines.append(
                "2026-12-02,港鐵 \(index),12.50,,\(String(format: "%.2f", balance))")
        }
        let text = lines.joined(separator: "\n")
        let context = try makeContext()
        let message = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3000, "訊息：\(message)")
        let again = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3000)
        XCTAssertTrue(again.contains("重複 3000"), "實際：\(again)")
    }
}
