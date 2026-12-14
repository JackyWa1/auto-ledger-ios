import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round79（2026-12-15）backup／CSV fuzz 6：
/// - 備份型別變體（cardLast4 數字、bool 字串、tags
///   array、卡規則／目標／偏好一欄寫法唔同）成份拒絕。
/// - 簡體 header（Ching＋月結單）、Money In/Out、
///   Statement Date／Fee Amount 搶位、pipe 分隔。
/// - 貨幣縮寫 S$／A$／RM／NZD 標記認唔到跌 HKD／
///   成行跳過；科學記數法、底線千分位、阿拉伯數字、
///   HK$(128) 括號負數。
/// - 日期星期前綴／AM-PM／兩位年份／美式 MM/dd、
///   備份 dd/MM/yyyy＋epoch 字串；指紋空白重複入帳。
final class OvernightRound79BackupCSVFuzz6Tests: XCTestCase {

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

    // MARK: - 備份型別變體

    func testBackupFlexibleFieldTypes() {
        let json = #"""
        {"version":4,
         "monthlyBudgetHKD":"HK$10,000",
         "exchangeRates":{"USD":"7.8"},
         "cardRemindDays":{"card-1":"3"},
         "ledgers":["個人",123],
         "customCategories":[{"name":888,"icon":"🐾"}],
         "cardRules":[{"id":42,"name":"Mox",
           "statementDay":"15","dueDay":5,
           "cashbackPercent":"1.5%","last4":1234}],
         "savingsGoals":[{"id":"g1","name":"旅行",
           "targetMinor":"100000","savedMinor":2500.0}],
         "preferences":{"displayCurrency":"S$",
           "hideBalances":"true",
           "categoryBudgetsHKD":{"餐飲":"1000"}},
         "transactions":[
           {"createdAt":"01/12/2026 10:00:00",
            "amountMinor":12800,"merchant":"惠康",
            "cardLast4":1234,"fingerprint":98765,
            "needsReview":"是","isTrashed":0,
            "tags":["旅行","工作"]},
           {"createdAt":"1767225600",
            "amountMinor":100,"merchant":"百佳",
            "fingerprint":" r79-padded "}]}
        """#
        let backup = BackupHelper.decodeBackupFile(
            data: Data(json.utf8))
        XCTAssertNotNil(backup, "型別變體唔好成份備份拒絕")
        XCTAssertEqual(backup?.monthlyBudgetHKD, 10_000)
        XCTAssertEqual(backup?.exchangeRates?["USD"], 7.8)
        XCTAssertEqual(backup?.cardRemindDays?["card-1"], 3)
        XCTAssertEqual(backup?.ledgers, ["個人", "123"])
        XCTAssertEqual(backup?.customCategories.first?.name, "888")
        XCTAssertEqual(backup?.cardRules.first?.id, "42")
        XCTAssertEqual(backup?.cardRules.first?.statementDay, 15)
        XCTAssertEqual(backup?.cardRules.first?.cashbackPercent, 1.5)
        XCTAssertEqual(backup?.cardRules.first?.last4, "1234")
        XCTAssertEqual(backup?.savingsGoals.first?.targetMinor,
                       100_000)
        XCTAssertEqual(backup?.preferences?.hideBalances, true,
                       "偏好一欄字串 bool 唔好成嚿丟棄")
        XCTAssertEqual(
            backup?.preferences?.categoryBudgetsHKD?["餐飲"], 1000)
        let first = backup?.transactions.first
        XCTAssertEqual(first?.cardLast4, "1234")
        XCTAssertEqual(first?.fingerprint, "98765")
        XCTAssertEqual(first?.needsReview, true)
        XCTAssertEqual(first?.isTrashed, false)
        XCTAssertEqual(
            BackupHelper.decodeTags(first?.tags ?? ""),
            ["旅行", "工作"], "tags array 要認到")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        XCTAssertEqual(
            first.map { calendar.component(.day, from: $0.createdAt) },
            1, "備份 dd/MM/yyyy 要認到")
        XCTAssertEqual(
            backup?.transactions.last.map {
                calendar.component(.year, from: $0.createdAt)
            },
            2026, "epoch 字串要認到")
        // 指紋 trim：同原交易對得返，唔好重複新增。
        let sanitized = (backup?.transactions ?? []).map {
            BackupHelper.sanitizedBackupItem($0)
        }
        XCTAssertEqual(sanitized.last?.fingerprint, "r79-padded")
        // Control：垃圾 bool 照舊拒絕，唔估值。
        let garbage = #"""
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T00:00:00Z",
           "amountMinor":100,"needsReview":"maybe",
           "fingerprint":"r79-garbage"}]}
        """#
        XCTAssertNil(
            BackupHelper.decodeBackupFile(
                data: Data(garbage.utf8)),
            "未知 bool 字串照舊拒絕")
    }

    // MARK: - Ching 中文 header／pipe／日期

    func testChingChineseHeadersAndPipe() {
        let text = "日期|类型|金额|货币|金额（港币）|分类|账户|转入账户|备注|描述\n"
            + "2026-12-02|支出|128.00|HKD|128.00|餐饮|信用卡|||惠康\n"
            + "2026-12-03|转账|50.00|HKD|50.00|其他|银行|现金||转账\n"
        XCTAssertTrue(ChingCSVImporter.isChingCSV(text: text),
                      "簡體 Ching header＋pipe 要認到")
        let parsed = ChingCSVImporter.parseDetailed(text: text)
        XCTAssertEqual(parsed.rows.count, 2)
        XCTAssertEqual(parsed.skippedCount, 0)
        XCTAssertEqual(parsed.rows.map { $0.direction },
                       [.expense, .transfer])
        XCTAssertEqual(parsed.rows.last?.destinationAccount, "现金")
        // Control：英文 header 照舊。
        let english = "Date,Type,Amount,Currency,Amount (HKD),"
            + "Category,Account\n"
            + "2026-12-02,Expense,128.00,HKD,128.00,餐飲,信用卡\n"
        XCTAssertEqual(
            ChingCSVImporter.parse(text: english).count, 1)
    }

    func testChingDateVariants() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        func dayMonth(_ text: String) -> [Int]? {
            ChingCSVImporter.parseDate(text).map {
                [calendar.component(.day, from: $0),
                 calendar.component(.month, from: $0),
                 calendar.component(.hour, from: $0)]
            }
        }
        XCTAssertEqual(dayMonth("Monday, December 1, 2026"),
                       [1, 12, 0], "星期前綴＋全月份名")
        XCTAssertEqual(dayMonth("01/12/2026 2:30 PM"),
                       [1, 12, 14], "AM/PM 時間")
        XCTAssertEqual(dayMonth("01/12/26"), [1, 12, 0],
                       "兩位年份")
        XCTAssertEqual(dayMonth("12/31/2026"), [31, 12, 0],
                       "美式 MM/dd fallback")
        // Control：香港 dd/MM 優先，唔俾美式搶。
        XCTAssertEqual(dayMonth("03/12/2026"), [3, 12, 0])
        XCTAssertNil(dayMonth("31/02/2026"),
                     "壞日期照舊拒絕")
    }

    // MARK: - 貨幣標記／金額寫法

    func testCurrencyAbbreviationsAndAmountVariants() {
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("S$"), "SGD")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("RM"), "MYR")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("港币"), "HKD")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "NZD128.00", currencyCode: "NZD"), 12_800,
            "NZD 標記以前成行跳過")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "S$128.00", currencyCode: "SGD"), 12_800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "RM128.00", currencyCode: "MYR"), 12_800)
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "S$128.00", currencyCode: "HKD"),
            "S$ 唔可以當港幣")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "HK$(128.00)", currencyCode: "HKD"), 12_800,
            "括號喺標記之後")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "1_234.50", currencyCode: "HKD"), 123_450,
            "底線千分位")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "١٢٨٫٥٠", currencyCode: "HKD"), 12_850,
            "阿拉伯數字＋小數分隔符")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "–128.00", currencyCode: "HKD"), 12_800,
            "en dash 負號")
    }

    // MARK: - 月結單 header／金額／日期

    @MainActor
    func testStatementSimplifiedMoneyInOutAndFee() throws {
        let context = try makeContext()
        let text = "Statement Date,Transaction Date,Description,"
            + "Fee Amount,Money Out,Money In\n"
            + "2026-12-31,2026-12-02,惠康,2.00,128.00,\n"
            + "2026-12-31,2026-12-03,薪金,0,,5000.00\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2,
                       "Money In/Out 欄要認到")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        let expense = rows.first { $0.direction == .expense }
        XCTAssertEqual(expense?.amountMinor, 12_800,
                       "Fee Amount 唔好搶金額位")
        XCTAssertEqual(
            expense.map { calendar.component(.day, from: $0.createdAt) },
            2, "Statement Date 唔好搶交易日")
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 500_000 && $0.direction == .income
        })
        // Fee Amount 排真 Amount 之前唔好搶主金額位。
        let feeText = "Date,Description,Fee Amount,Amount,Direction\n"
            + "2026-12-04,百佳,2.00,60.00,Debit\n"
        _ = StatementImporter.importCSV(
            text: feeText, context: context, ledgerName: "個人")
        let allRows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(allRows.count, 3)
        XCTAssertTrue(allRows.contains {
            $0.amountMinor == 6_000 && $0.direction == .expense
        }, "手續費唔可以當交易金額")
        XCTAssertFalse(allRows.contains { $0.amountMinor == 200 })
    }

    @MainActor
    func testStatementSimplifiedHeadersScientificAndPipe() throws {
        let context = try makeContext()
        let text = "日期|描述|金额|货币|分类|账户|状态\n"
            + "01/12/2026 2:30 PM|惠康|1.28E+02|港币|餐饮|信用卡|已确认\n"
            + "2026-12-03|新加坡商店|S$50.00||购物|银行|已确认\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2, "簡體 header＋pipe 要入到")
        let first = rows.first { $0.amountMinor == 12_800 }
        XCTAssertNotNil(first, "科學記數法 1.28E+02 = 128.00")
        XCTAssertEqual(first?.currencyCode, "HKD",
                       "簡體港币要認")
        XCTAssertEqual(first?.category, .dining)
        XCTAssertEqual(first?.status, .confirmed)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        XCTAssertEqual(
            first.map { calendar.component(.hour, from: $0.createdAt) },
            14, "dd/MM AM/PM 時間唔好掉")
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 5_000 && $0.currencyCode == "SGD"
        }, "S$ 金額唔好跌 HKD")
    }

    @MainActor
    func testStatementParenthesizedCurrencyIsExpense() throws {
        let context = try makeContext()
        let text = "Date,Description,Amount\n"
            + "2026-12-02,惠康,HK$(128.00)\n"
            + "2026-12-03,薪金,500.00\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 12_800 && $0.direction == .expense
        }, "HK$(128) 係支出，唔好變收入")
    }

    // MARK: - 解碼／匯出

    func testWindows1252DecodeFallback() {
        // Café £128：é／£ 單 byte CP1252，UTF-8 解唔到。
        let bytes: [UInt8] = Array(
            "Date,Description,Amount\n2026-12-01,Caf".utf8)
            + [0xE9] + Array(",128\n".utf8)
        let decoded = StatementImporter.decodeText(
            data: Data(bytes))
        XCTAssertTrue(decoded?.contains("Café") == true,
                      "CP1252 fallback：\(decoded ?? "nil")")
    }

    func testExportFingerprintTrimmed() {
        let transaction = LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_767_225_600),
            amountMinor: 12_800,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "惠康",
            category: .supermarket,
            fingerprint: " r79-export ",
            source: .manual,
            status: .confirmed,
            accountName: "信用卡")
        let csv = CSVExporter.csvText(transactions: [transaction])
        XCTAssertTrue(csv.contains(",r79-export,"),
                      "匯出指紋 trim：\(csv)")
        XCTAssertFalse(csv.contains(" r79-export "))
    }
}
