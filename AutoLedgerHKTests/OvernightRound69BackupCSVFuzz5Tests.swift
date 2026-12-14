import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round69（2026-12-15）backup／CSV fuzz 5：
/// - 歐洲三位小數逗號「1.234,567」細 1000 倍。
/// - Ching 金額貨幣標記同 Currency 欄唔符照入帳；
///   Type／分類身份變體計壞行／逐個問。
/// - 月結單 Available Credit／Credit Score 搶金額位；
///   DR/CR 前綴冇空格、方向／狀態／來源變體認唔到；
///   負回贈經 amountMinor 絕對值變正數（round59 漏）。
/// - 備份 UTF-32／冇 BOM endian 另存還原唔到；整數
///   字串、斜線日期、epoch 毫秒成份拒絕；enum／貨幣／
///   分類變體還原翻轉。
/// - CSV 匯出貨幣變體原樣出，再匯入跌 HKD。
final class OvernightRound69BackupCSVFuzz5Tests: XCTestCase {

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

    // MARK: - 金額正規化／貨幣標記

    func testEuropeanThreeDecimalComma() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "1.234,567", currencyCode: "KWD"),
            1_234_567, "點分組＋三位小數逗號唔好細 1000 倍")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "1 234,567", currencyCode: "KWD"),
            1_234_567, "空格分組＋三位小數逗號唔好大 1000 倍")
        // Control：千分位／兩位小數逗號照舊。
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "1,234", currencyCode: "HKD"),
            123_400)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "128,50", currencyCode: "EUR"),
            12_850)
    }

    func testChingCurrencyMarkerMismatch() {
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "US$128", currencyCode: "HKD"),
            "標記 US$ 唔可以當港幣入帳")
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "HK$128", currencyCode: "USD"))
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "HK$128USD", currencyCode: "HKD"),
            "前後標記矛盾要拒絕")
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "¥1000", currencyCode: "HKD"))
        // Control：標記相符／歧義標記照入。
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "US$128", currencyCode: "USD"),
            12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "¥1000", currencyCode: "JPY"),
            1000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "港幣128", currencyCode: "HKD"),
            12_800, "中文標記前綴要認到")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "$128", currencyCode: "HKD"),
            12_800, "歧義 $ 照舊")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("CNY¥"),
            "CNY")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("USD$"),
            "USD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("HK"),
            "HKD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("XXX"),
            "XXX", "未知代碼照保留")
    }

    // MARK: - Ching Type／分類身份

    func testChingTypeAndCategoryIdentity() {
        let text = "Date,Type,Amount,Currency,Amount (HKD),"
            + "Category,Account,To account,Note,Description\n"
            + "2026-12-02,Ｉｎｃｏｍｅ,100.00,HKD,100.00,"
            + "薪金,銀行,,,人工\n"
            + "2026-12-03,转帐,50.00,HKD,50.00,"
            + "其他,銀行,現金,,轉賬\n"
            + "2026-12-04,Expense.,128.00,HKD,128.00,"
            + "餐饮,信用卡,,,惠康\n"
        let parsed = ChingCSVImporter.parseDetailed(text: text)
        XCTAssertEqual(parsed.rows.count, 3,
                       "Type 變體唔好計壞行")
        XCTAssertEqual(parsed.skippedCount, 0)
        XCTAssertEqual(parsed.rows.map { $0.direction },
                       [.income, .transfer, .expense])
        let preview = ChingCSVImporter.preview(
            rows: parsed.rows,
            existingFingerprints: [],
            knownAccounts: ["銀行", "現金", "信用卡"],
            knownCategoryNames: Set(
                ExpenseCategory.allCases.map { $0.rawValue }))
        XCTAssertTrue(preview.unmatchedCategories.isEmpty,
                      "簡體分類身份認到，唔使逐個問")
        XCTAssertEqual(
            ChingCSVImporter.resolveCategory(
                row: parsed.rows[2], choices: [:]).category,
            .dining, "餐饮要對應餐飲，唔好跌其他／購物")
    }

    // MARK: - 月結單 header／方向／回贈

    @MainActor
    func testStatementLimitColumnsAndDirectionVariants() throws {
        let context = try makeContext()
        let text = "Date,Description,Available Credit,"
            + "Credit Score,Amount,Direction\n"
            + "2026-12-02,惠康,50000,750,128.00,Ｄｅｂｉｔ\n"
            + "2026-12-03,薪金,50000,750,CR500.00,\n"
            + "2026-12-04,百佳,50000,750,60.00 Dr.,\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 12_800 && $0.direction == .expense
        }, "Available Credit 唔好搶金額位、全形 Debit 要認")
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 50_000 && $0.direction == .income
        }, "CR 前綴冇空格要認方向")
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 6_000 && $0.direction == .expense
        }, "尾隨 Dr. 要認方向")
        XCTAssertFalse(rows.contains { $0.amountMinor == 5_000_000 },
                       "可用額度唔可以當收入入帳")
    }

    @MainActor
    func testStatementCategoryStatusSourceAndCashback() throws {
        let context = try makeContext()
        let text = "日期,狀態,方向,金額,貨幣,商戶,分類,戶口,來源,回贈\n"
            + "2026-12-02,已确认,支出,128.00,HKD,惠康,餐饮,信用卡,CSV匯入,-5.00\n"
            + "2026-12-03,已確認,支出,60.00,HKD,百佳,超市,信用卡,手動新增,2.00\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        let first = rows.first { $0.amountMinor == 12_800 }
        XCTAssertEqual(first?.status, .confirmed,
                       "簡體已确认唔好跌待確認")
        XCTAssertEqual(first?.category, .dining,
                       "簡體分類唔好跌去商戶估")
        XCTAssertEqual(first?.source, .csvImport,
                       "CSV匯入冇空格要認來源")
        XCTAssertEqual(first?.cashbackMinor, 0,
                       "負回贈夾 0，唔好經絕對值變正數")
        let second = rows.first { $0.amountMinor == 6_000 }
        XCTAssertEqual(second?.cashbackMinor, 200,
                       "正回贈照入（control）")
    }

    // MARK: - 備份編碼／靈活整數／日期

    func testBackupAndCSVEndianEncodings() {
        let json = #"{"version":4,"transactions":[]}"#
        for encoding in [String.Encoding.utf32,
                         .utf32BigEndian,
                         .utf32LittleEndian,
                         .utf16LittleEndian,
                         .utf16BigEndian] {
            XCTAssertNotNil(
                json.data(using: encoding).flatMap {
                    BackupHelper.decodeBackupFile(data: $0)
                },
                "備份 endian 另存要還原到：\(encoding)")
        }
        let csv = "Date,Amount\n2026-12-01,128"
        for encoding in [String.Encoding.utf32BigEndian,
                         .utf32LittleEndian,
                         .utf16LittleEndian,
                         .utf16BigEndian] {
            XCTAssertEqual(
                csv.data(using: encoding).flatMap {
                    StatementImporter.decodeText(data: $0)
                },
                csv,
                "CSV 冇 BOM endian 唔好解做夾 NUL 亂碼：\(encoding)")
        }
    }

    func testBackupFlexibleMinorAndDates() {
        let json = #"""
        {"version":4,
         "openingBalances":{"現金":"12800","Mox":500.0},
         "transactions":[
           {"createdAt":"2026/12/01 10:00:00",
            "amountMinor":"12800","merchant":"惠康",
            "fingerprint":"r69-slash"},
           {"createdAt":1767225600000,
            "amountMinor":100,"merchant":"百佳",
            "fingerprint":"r69-epoch-ms"}]}
        """#
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertEqual(backup?.openingBalances["現金"], 12_800,
                       "期初結餘字串整數照收")
        XCTAssertEqual(backup?.openingBalances["Mox"], 500)
        XCTAssertEqual(backup?.transactions.first?.amountMinor,
                       12_800, "交易金額字串整數照收")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        XCTAssertEqual(
            backup?.transactions.first.map {
                calendar.component(.day, from: $0.createdAt)
            },
            1, "斜線日期要認到")
        XCTAssertEqual(
            backup?.transactions.last.map {
                calendar.component(.year, from: $0.createdAt)
            },
            2026, "epoch 毫秒要認到")
        let fractional = #"""
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T00:00:00Z",
           "amountMinor":"12800.5","fingerprint":"r69-frac"}]}
        """#
        XCTAssertNil(
            BackupHelper.decodeBackupFile(
                data: Data(fractional.utf8)),
            "非整數字串照舊拒絕，唔估數")
    }

    func testBackupSanitizedVariants() {
        let json = #"""
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T00:00:00Z",
           "amountMinor":12800,"directionRaw":"收入",
           "statusRaw":"已确认","sourceRaw":"CSV匯入",
           "currencyCode":"ＵＳＤ","categoryRaw":"餐饮",
           "aiSuggestedCategoryRaw":"Dining",
           "merchant":"惠康","fingerprint":"r69-variant"},
          {"createdAt":"2026-12-01T00:00:00Z",
           "amountMinor":100,"directionRaw":"weird",
           "categoryRaw":"寵物","merchant":"獸醫",
           "fingerprint":"r69-unknown"}]}
        """#
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        let items = (backup?.transactions ?? []).map {
            BackupHelper.sanitizedBackupItem($0)
        }
        XCTAssertEqual(items.first?.directionRaw, "income",
                       "收入唔好還原變支出")
        XCTAssertEqual(items.first?.statusRaw, "confirmed")
        XCTAssertEqual(items.first?.sourceRaw, "csvImport")
        XCTAssertEqual(items.first?.currencyCode, "USD")
        XCTAssertEqual(items.first?.categoryRaw, "餐飲")
        XCTAssertEqual(items.first?.aiSuggestedCategoryRaw, "餐飲")
        XCTAssertEqual(items.last?.directionRaw, "weird",
                       "未知方向原樣保留")
        XCTAssertEqual(items.last?.categoryRaw, "寵物",
                       "未知分類原樣保留，唔好食咗個名")
    }

    // MARK: - 匯出貨幣正規化

    func testExportCurrencyNormalization() {
        let transaction = LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_767_225_600),
            amountMinor: 12_800,
            currencyCode: "ＵＳＤ",
            direction: .expense,
            merchant: "惠康",
            category: .supermarket,
            fingerprint: "r69-export",
            source: .manual,
            status: .confirmed,
            accountName: "信用卡")
        let csv = CSVExporter.csvText(transactions: [transaction])
        XCTAssertTrue(csv.contains(",USD,"),
                      "匯出貨幣要正規化：\(csv)")
        XCTAssertFalse(csv.contains("ＵＳＤ"))
    }
}
