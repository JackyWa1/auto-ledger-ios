import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round6：香港銀行月結單 CSV 格式模擬（全部合成數據）。
/// 匯豐 Debit/Credit/Balance、恒生 Withdrawal/Deposit（提款／存款）、
/// 中銀 支出／存入＋結餘金額陷阱、Mox 簽名金額；DR/CR 後綴、
/// 結餘欄唔當交易、外幣原額＋港幣欄、重複匯入、引號逗號商戶。
final class Round6HKBankStatementCSVTests: XCTestCase {

    /// 必須保留到成個 test 結束嘅 in-memory container／context。
    /// `mainContext` 唔會保留 container：helper 只回傳 context／
    /// fetch 出嚟嘅 model，container 一釋放 SwiftData 就 reset
    /// model backing data，caller 再讀屬性會 fatal crash
    /// （CI v33）。由 test case 持有到 tearDown 先安全。
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        // v37 CI：模擬器係英文 locale，appLanguage 跟系統嗰陣匯入
        // 訊息係英文「added 0 … skipped 2」，唔釘死語言下面
        // 「新增 0」斷言必紅。去重本身冇事（added 0／skipped 2
        // 正確），係測試冇跟其他 test class 咁釘 zh-Hant。
        savedLanguage = UserDefaults.standard.string(forKey: "appLanguage")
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

    @MainActor
    private func importRows(_ text: String) throws -> [LedgerTransaction] {
        let context = try makeContext()
        _ = StatementImporter.importCSV(text: text, context: context, ledgerName: "個人")
        return try context.fetch(FetchDescriptor<LedgerTransaction>())
    }

    private func day(_ transaction: LedgerTransaction) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return calendar.component(.day, from: transaction.createdAt)
    }

    /// [年, 月, 日]（香港時間），日期格式測試要連年月一齊驗，
    /// 淨驗日會漏咗年份俾寬鬆解析食錯（02-Dec-26 → 公元 2 年）。
    private func ymd(_ transaction: LedgerTransaction) -> [Int] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day],
                                            from: transaction.createdAt)
        return [parts.year ?? -1, parts.month ?? -1, parts.day ?? -1]
    }

    // MARK: - 匯豐：Debit / Credit / Balance 分欄

    @MainActor
    func testHSBCDebitCreditBalanceColumns() throws {
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-01,BALANCE BROUGHT FORWARD,,,10000.00
        2026-12-02,"惠康, 超級市場",128.00,,9872.00
        2026-12-03,SALARY,,30000.00,39872.00
        2026-12-04,ATM WITHDRAWAL,500.00,,39372.00
        """
        let rows = try importRows(text)
        // 結轉行得結餘有數，唔入；結餘欄永遠唔當金額。
        XCTAssertEqual(rows.count, 3)
        let wellcome = rows.first { $0.merchant.contains("惠康") }
        XCTAssertEqual(wellcome?.merchant, "惠康, 超級市場")
        XCTAssertEqual(wellcome?.direction, .expense)
        XCTAssertEqual(wellcome?.amountMinor, 12800)
        XCTAssertEqual(wellcome?.hkdMinor, 12800)
        let salary = rows.first { $0.merchant == "SALARY" }
        XCTAssertEqual(salary?.direction, .income)
        XCTAssertEqual(salary?.amountMinor, 3000000)
    }

    @MainActor
    func testHSBCPreambleBeforeHeader() throws {
        // 戶口資料行喺 header 前，唔可以令成個檔跌落啟發式亂估。
        let text = """
        HSBC Statement
        Account Number,004-123456-001
        Statement Period,2026-12-01 to 2026-12-31
        Currency,HKD
        Transaction Date,Description,Debit,Credit,Balance
        02/12/2026,惠康,128.00,,9872.00
        03/12/2026,薪金,,30000.00,39872.00
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.amountMinor, 12800)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }.map { day($0) }, 2)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.direction, .income)
    }

    @MainActor
    func testHSBCAmountDRCRSuffixAndTrailingMinus() throws {
        let text = """
        Transaction Date,Description,Amount,Balance
        2026-12-02,惠康,128.00 DR,9872.00
        2026-12-03,薪金,"30,000.00 CR",39872.00
        2026-12-04,港鐵,12.50-,39859.50
        2026-12-05,退款,(50.00),39909.50
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.amountMinor, 12800)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.direction, .income)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.amountMinor, 3000000)
        XCTAssertEqual(rows.first { $0.merchant == "港鐵" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "港鐵" }?.amountMinor, 1250)
        // 括號負數照舊係支出方向（金額取絕對值）。
        XCTAssertEqual(rows.first { $0.merchant == "退款" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "退款" }?.amountMinor, 5000)
    }

    @MainActor
    func testPostingDateDoesNotOverrideTransactionDate() throws {
        let text = """
        Posting Date,Transaction Date,Description,Amount
        2026-12-05,2026-12-02,惠康,-128.00
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first.map { day($0) }, 2)
    }

    // MARK: - 恒生：Withdrawal / Deposit、提款 / 存款

    @MainActor
    func testHangSengWithdrawalDeposit() throws {
        let text = """
        Date,Transaction Details,Withdrawal,Deposit,Balance
        2026-12-01,BALANCE BROUGHT FORWARD,,,5000.00
        2026-12-02,百佳,86.50,,4913.50
        2026-12-03,轉賬存入,,1000.00,5913.50
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.merchant == "百佳" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "百佳" }?.amountMinor, 8650)
        XCTAssertEqual(rows.first { $0.merchant == "轉賬存入" }?.direction, .income)
        XCTAssertEqual(rows.first { $0.merchant == "轉賬存入" }?.amountMinor, 100000)
    }

    @MainActor
    func testHangSengChineseHeaders() throws {
        let text = """
        日期,交易詳情,提款,存款,結餘
        2026-12-02,百佳,86.50,,4913.50
        2026-12-03,薪金,,20000.00,24913.50
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.merchant == "百佳" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.direction, .income)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.amountMinor, 2000000)
    }

    // MARK: - 中銀：支出 / 存入、結餘金額陷阱、tab 分隔

    @MainActor
    func testBOCHKChineseDebitCreditAndBalanceTrap() throws {
        // 結餘金額欄排喺支出／存入之前，唔可以搶金額位。
        let text = """
        交易日期,摘要,結餘金額,支出,存入
        2026-12-02,惠康,9872.00,128.00,
        2026-12-03,薪金,39872.00,,30000.00
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.amountMinor, 12800)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.amountMinor, 3000000)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.direction, .income)
    }

    @MainActor
    func testBOCHKSingleAmountAfterBalanceAmount() throws {
        let text = """
        交易日期,摘要,結餘金額,交易金額,借貸
        2026-12-02,惠康,9872.00,128.00,借方
        2026-12-03,薪金,39872.00,30000.00,貸方
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.amountMinor, 12800)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.direction, .income)
    }

    @MainActor
    func testBOCHKTabSeparated() throws {
        let text = "交易日期\t摘要\t支出\t存入\t結餘\n"
            + "2026-12-02\t惠康 超級市場\t128.00\t\t9872.00\n"
            + "2026-12-03\t薪金\t\t30000.00\t39872.00"
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.merchant == "惠康 超級市場" }?.amountMinor, 12800)
        XCTAssertEqual(rows.first { $0.merchant == "薪金" }?.direction, .income)
    }

    @MainActor
    func testBalanceOnlyFileImportsNothing() throws {
        // 得結餘欄嘅檔：結餘唔係交易，入 0 筆。
        let text = """
        Date,Description,Balance
        2026-12-02,惠康,9872.00
        2026-12-03,薪金,39872.00
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 0)
    }

    // MARK: - Mox：簽名金額 + 貨幣欄 + 引號商戶

    @MainActor
    func testMoxSignedAmountCurrencyAndQuotedMerchant() throws {
        let text = """
        Date,Description,Amount,Currency,Balance
        2026-12-02,"一蘭, 拉麵",-128.00,HKD,9872.00
        2026-12-03,"佢話 ""好味"" 餐廳",-88.00,HKD,9784.00
        2026-12-04,利息,12.34,HKD,9796.34
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.first { $0.amountMinor == 12800 }?.merchant, "一蘭, 拉麵")
        XCTAssertEqual(rows.first { $0.amountMinor == 12800 }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.amountMinor == 8800 }?.merchant, "佢話 \"好味\" 餐廳")
        XCTAssertEqual(rows.first { $0.merchant == "利息" }?.direction, .income)
    }

    @MainActor
    func testMoxTypeColumnValues() throws {
        let text = """
        Date,Description,Amount,Type
        2026-12-02,惠康,128.00,Purchase
        2026-12-03,惠康退款,128.00,Refund
        2026-12-04,ATM,500.00,Withdrawal
        2026-12-05,存入,1000.00,Deposit
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "惠康退款" }?.direction, .income)
        XCTAssertEqual(rows.first { $0.merchant == "ATM" }?.direction, .expense)
        XCTAssertEqual(rows.first { $0.merchant == "存入" }?.direction, .income)
    }

    @MainActor
    func testMultilineQuotedMerchant() throws {
        let text = "Date,Description,Amount,Currency\n"
            + "2026-12-02,\"惠康\n超級市場\",-128.00,HKD\n"
            + "2026-12-03,港鐵,-12.50,HKD"
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.contains { $0.merchant.contains("惠康") && $0.amountMinor == 12800 })
        XCTAssertEqual(rows.first { $0.merchant == "港鐵" }?.amountMinor, 1250)
    }

    // MARK: - 外幣行

    @MainActor
    func testForeignOriginalAmountWithHKDColumn() throws {
        let text = """
        Date,Description,Original Amount,Currency,Amount (HKD),Balance
        2026-12-02,東京酒店,-10000,JPY,-523.00,9477.00
        2026-12-03,首爾餐廳,-45000,KRW,-256.50,9220.50
        2026-12-04,曼谷酒店,-850.00,THB,-198.30,9022.20
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 3)
        let hotel = rows.first { $0.merchant == "東京酒店" }
        XCTAssertEqual(hotel?.currencyCode, "JPY")
        XCTAssertEqual(hotel?.amountMinor, 10000)
        XCTAssertEqual(hotel?.hkdMinor, 52300)
        XCTAssertEqual(hotel?.direction, .expense)
        // KRW 零小數位：45000 韓元 minor 就係 45000，唔係乘 100。
        let seoul = rows.first { $0.merchant == "首爾餐廳" }
        XCTAssertEqual(seoul?.currencyCode, "KRW")
        XCTAssertEqual(seoul?.amountMinor, 45000)
        XCTAssertEqual(seoul?.hkdMinor, 25650)
        let bangkok = rows.first { $0.merchant == "曼谷酒店" }
        XCTAssertEqual(bangkok?.currencyCode, "THB")
        XCTAssertEqual(bangkok?.amountMinor, 85000)
        XCTAssertEqual(bangkok?.hkdMinor, 19830)
    }

    @MainActor
    func testForeignCurrencyInAmountHeaderOnly() throws {
        // 冇貨幣欄，貨幣寫喺欄名：Amount (JPY) 唔可以當港幣分。
        let text = """
        Date,Description,Amount (JPY)
        2026-12-02,東京酒店,-10000
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.currencyCode, "JPY")
        XCTAssertEqual(rows.first?.amountMinor, 10000)
        XCTAssertEqual(rows.first?.hkdMinor, 0)
    }

    @MainActor
    func testForeignDebitColumnWithCurrency() throws {
        let text = """
        Date,Description,Debit (USD),Credit (USD),Balance (USD)
        2026-12-02,Amazon,25.99,,974.01
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.currencyCode, "USD")
        XCTAssertEqual(rows.first?.amountMinor, 2599)
        XCTAssertEqual(rows.first?.direction, .expense)
    }

    // MARK: - 重複匯入

    @MainActor
    func testDuplicateImportSameFileAndFormatVariants() throws {
        let context = try makeContext()
        let original = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,"惠康, 超級市場",128.00,,9872.00
        2026-12-03,港鐵,12.50,,9859.50
        """
        _ = StatementImporter.importCSV(text: original, context: context, ledgerName: "個人")
        var rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)

        // 同一檔再入：全部重複。
        let again = StatementImporter.importCSV(text: original, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(again.contains("新增 0"), "實際：\(again)")

        // 重新匯出變體：CRLF、金額 12.5、日期格式唔同，都係同一筆，
        // 靠正規化指紋判重複，唔可以再入。
        let variant = "Date,Description,Debit,Credit,Balance\r\n"
            + "03/12/2026,港鐵,12.5,,9859.5\r\n"
        _ = StatementImporter.importCSV(text: variant, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.filter { $0.merchant == "港鐵" }.count, 1)

        // 兩位年份變體 03/12/26（香港 dd/MM/yy）都係同一筆：
        // 寬鬆解析唔可以將 26 當 yyyy 變公元 26 年，否則指紋
        // 日期對唔返 2026-12-03，會重複入。
        let shortYearVariant = "Date,Description,Debit,Credit,Balance\r\n"
            + "03/12/26,港鐵,12.50,,9859.50\r\n"
        _ = StatementImporter.importCSV(text: shortYearVariant, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.filter { $0.merchant == "港鐵" }.count, 1)
    }

    @MainActor
    func testDuplicateQuotedVsUnquotedMerchant() throws {
        let context = try makeContext()
        let quoted = """
        Date,Description,Amount,Currency
        2026-12-02,惠康,-128.00,HKD
        """
        let unquotedVariant = """
        Date,Description,Amount,Currency
        02/12/2026,"惠康",-128.0,HKD
        """
        _ = StatementImporter.importCSV(text: quoted, context: context, ledgerName: "個人")
        _ = StatementImporter.importCSV(text: unquotedVariant, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
    }

    @MainActor
    func testTwoIdenticalPurchasesDifferentBalanceBothKept() throws {
        // 同一日同金額買兩次，結餘唔同，係兩筆真交易，唔可以去重。
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,港鐵,12.50,,9987.50
        2026-12-02,港鐵,12.50,,9975.00
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 2)
    }

    // MARK: - 日期格式變體

    @MainActor
    func testStatementDateFormatVariants() throws {
        // v37 CI 紅嘅兩行：02-Dec-26／04 Dec 26 俾寬鬆解析嘅
        // yyyy-MM-dd 食做 yyyy=02／04、MM=Dec、dd=26，日變 26。
        // 香港斜線日期係 dd/MM：03/12/2026 係 12 月 3 號唔係
        // 3 月 12 號；美式 MM/dd 只喺日／月解唔通（12/31）先用。
        let text = """
        Date,Description,Amount
        02-Dec-26,惠康,-128.00
        20261203,港鐵,-12.50
        04 Dec 26,百佳,-86.50
        03/12/2026,斜線香港,-10.00
        12/31/2026,斜線美式,-11.00
        05/12/26,斜線兩位年,-12.00
        06-12-26,橫線兩位年,-13.00
        08 Dec 2026,月份名四位年,-14.00
        "Dec 7, 2026",月份名行先,-15.00
        """
        let rows = try importRows(text)
        XCTAssertEqual(rows.count, 9)
        XCTAssertEqual(rows.first { $0.merchant == "惠康" }.map { ymd($0) },
                       [2026, 12, 2])
        XCTAssertEqual(rows.first { $0.merchant == "港鐵" }.map { ymd($0) },
                       [2026, 12, 3])
        XCTAssertEqual(rows.first { $0.merchant == "百佳" }.map { ymd($0) },
                       [2026, 12, 4])
        XCTAssertEqual(rows.first { $0.merchant == "斜線香港" }.map { ymd($0) },
                       [2026, 12, 3])
        XCTAssertEqual(rows.first { $0.merchant == "斜線美式" }.map { ymd($0) },
                       [2026, 12, 31])
        XCTAssertEqual(rows.first { $0.merchant == "斜線兩位年" }.map { ymd($0) },
                       [2026, 12, 5])
        XCTAssertEqual(rows.first { $0.merchant == "橫線兩位年" }.map { ymd($0) },
                       [2026, 12, 6])
        XCTAssertEqual(rows.first { $0.merchant == "月份名四位年" }.map { ymd($0) },
                       [2026, 12, 8])
        XCTAssertEqual(rows.first { $0.merchant == "月份名行先" }.map { ymd($0) },
                       [2026, 12, 7])
    }
}
