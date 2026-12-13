import XCTest
@testable import AutoLedgerHK

/// Round23：香港業主／按揭開支（供樓還款／按揭保險／火險／
/// 管理費／差餉地租／大廈維修驗樓／裝修家居維修／買樓律師費
/// 地產佣金印花稅／收租）。
/// 分類慣例：唔開新分類——全部業主開支同供樓／管理費／差餉
/// 既有慣例一樣歸「家居水電」；車保照歸交通、住院保險歸醫療、
/// 寵物保險歸雜費、傢俬家居用品照歸購物、房屋津貼照歸薪金。
/// 以前嘅缺口：按揭還款俾「還款」判做銀行→信用卡轉賬，支出
/// 統計見唔到供樓；按揭批核／放款幾百萬當收入入帳；供款明細
/// 本金／利息／尚欠本金同每月供款揀唔中供款總額；裝修／大廈
/// 維修／地產佣金／印花稅／收租全部跌做「其他」；未繳供款／
/// 差餉通知書提早入帳，之後真俾錢再入一次雙重計算。
final class Round23HKHomeownerMortgageTests: XCTestCase {

    private var savedCustomCategories: [CustomCategory] = []
    private var savedDisplayCurrency: String?

    override func setUp() {
        super.setUp()
        savedCustomCategories = FeatureStore.customCategories
        FeatureStore.customCategories = []
        savedDisplayCurrency = UserDefaults.standard.string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        FeatureStore.customCategories = savedCustomCategories
        if let savedDisplayCurrency {
            UserDefaults.standard.set(savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func assertCategories(
        _ cases: [(String, ExpenseCategory)],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant, file: file, line: line)
        }
    }

    // MARK: - 業主開支：歸家居水電

    func testHomeownerExpensesAreHome() {
        assertCategories([
            ("供樓", .home), ("按揭供款", .home),
            ("按揭還款", .home), ("按揭利息", .home),
            ("按揭保險", .home), ("樓按", .home),
            ("MORTGAGE", .home), ("HKMC", .home),
            ("火險", .home), ("家居保險", .home),
            ("物業管理費", .home), ("管理費", .home),
            ("業主立案法團", .home), ("維修基金", .home),
            ("強制驗樓", .home), ("大廈維修", .home),
            ("裝修費", .home), ("室內裝修", .home),
            ("冷氣維修", .home), ("通渠", .home),
            ("家居清潔", .home), ("家居維修", .home),
            ("地產佣金", .home), ("地產代理", .home),
            ("印花稅", .home), ("買樓律師費", .home),
            ("買樓首期", .home), ("買樓訂金", .home),
            ("逾期罰息", .home), ("差餉", .home),
            ("收租", .home), ("租金收入", .home),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 一般保險照舊分開：車保歸交通、醫療歸醫療、寵物歸雜費。
            ("汽車保險", .transport), ("住院保險", .medical),
            ("寵物保險", .misc),
            // 房屋津貼係僱主收入，歸薪金唔歸家居支出。
            ("房屋津貼", .salary),
            // 工作室租金係營運開支歸雜費，學生宿舍歸教育。
            ("工作室租金", .misc), ("學生宿舍", .education),
            // 傢俬／家居用品係購物，唔俾業主開支搶走。
            ("傢俬店", .shopping), ("家居用品", .shopping),
            // 裸維修／律師／地產／首期唔係業主開支關鍵字。
            // GH340：手機維修 Round64 起按性質歸購物（同手機
            // 一致，見 Round64HKDailyRepairTests），唔再係
            // 其他；呢度驗嘅係佢唔俾業主開支搶做家居。
            ("手機維修", .shopping), ("律師費", .other),
            ("地產股", .other), ("裝修雜誌", .other),
            ("汽車首期", .other),
            ("惠康", .supermarket), ("萬寧", .shopping),
            ("驗車", .transport), ("茶餐廳", .dining),
        ])
        // 商戶係保險公司嗰陣，全文火險拗返家居、車保照歸交通。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "保險公司",
                message: "火險保費 HKD 3,600.00 已繳付，商戶：保險公司"),
            .home)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "保險公司",
                message: "汽車保險保費 HKD 8,000.00 已繳付，商戶：保險公司"),
            .transport)
        // 商戶係律師樓／地產代理嗰陣，全文買樓費用歸家居。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "律師樓",
                message: "買樓律師費 HKD 12,000.00 已付款，商戶：律師樓"),
            .home)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "地產代理",
                message: "地產佣金 HKD 80,000.00 已付款，商戶：地產代理"),
            .home)
        // 商戶名優先過全文：惠康提家居清潔都係超市，
        // 萬寧買滅蟲用品都係購物（跟 Round18–22 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康 家居清潔 HKD 300.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "萬寧", message: "萬寧 家居滅蟲 HKD 200.00"),
            .shopping)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("按揭供款 HKD 18,500.00 已扣賬", .home),
            ("裝修費 HKD 120,000.00", .home),
            ("維修基金 HKD 5,000.00 已繳付", .home),
            ("強制驗樓 HKD 8,000.00", .home),
            ("印花稅 HKD 150,000.00 已繳付", .home),
            ("收租 HKD 12,000.00", .home),
            ("汽車保險 HKD 8,000.00 已繳付", .transport),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["供樓", "按揭供款", "按揭還款", "管理費",
                         "裝修費", "印花稅"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 收租／按揭回贈係收入，唔係消費商戶；人名照舊唔係。
        for merchant in ["收租", "租金收入", "按揭回贈", "轉按回贈", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("收租"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("租金收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("按揭回贈"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("轉按回贈"))
        for title in ["供樓", "按揭還款", "管理費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 按揭還款唔係強轉賬字眼，信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("按揭還款 HKD 18,500.00"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("自動轉賬供樓 HKD 18,500.00 已扣賬"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("信用卡還款 HKD 5,000.00"))
        // 按揭還款唔填轉賬目的地，信用卡還款照入信用卡戶口。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "按揭還款", message: "按揭還款 HKD 18,500.00 已扣賬"))
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "信用卡還款", message: "信用卡還款 HKD 5,000.00")?.destination,
            "信用卡")
    }

    // MARK: - parse() 端到端

    func testParseHomeownerEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("按揭供款 HKD 18,500.00 已扣賬",
             1850000, "按揭供款", .home, .expense),
            // 按揭還款係支出，唔係銀行→信用卡轉賬。
            ("按揭還款 HKD 18,500.00 已扣賬",
             1850000, "按揭還款", .home, .expense),
            // 冇方向詞＋已知供樓簡寫：當支出唔當轉賬。
            ("供樓 HKD 18,500.00",
             1850000, "供樓", .home, .expense),
            ("自動轉賬供樓 HKD 18,500.00 已扣賬",
             1850000, "供樓", .home, .expense),
            ("Mortgage payment HKD 18,500.00 debited, merchant: HSBC",
             1850000, "HSBC", .home, .expense),
            // 供款明細本金／利息／總供款三個金額揀總供款。
            ("按揭供款明細：本金 HKD 8,000.00，利息 HKD 10,500.00，總供款 HKD 18,500.00 已扣賬",
             1850000, "按揭供款", .home, .expense),
            // 每月供款／尚欠本金揀每月供款，唔揀幾百萬結欠。
            ("按揭供款已扣賬：每月供款 HKD 18,500.00，尚欠本金 HKD 3,000,000.00",
             1850000, "按揭供款", .home, .expense),
            ("尚欠本金 HKD 3,000,000.00，每月供款 HKD 18,500.00 已扣賬，商戶：按揭供款",
             1850000, "按揭供款", .home, .expense),
            ("物業管理費 HKD 2,100.00 已繳付，商戶：物業管理公司",
             210000, "物業管理公司", .home, .expense),
            // 火險商戶係保險公司，歸家居唔歸交通。
            ("火險保費 HKD 3,600.00 已繳付，商戶：保險公司",
             360000, "保險公司", .home, .expense),
            ("裝修費 HKD 120,000.00 付款成功，商戶：裝修公司",
             12000000, "裝修公司", .home, .expense),
            // 地產佣金俾錢係支出，唔俾「佣金」收入關鍵字搶走。
            ("地產佣金 HKD 80,000.00 已付款，商戶：地產代理",
             8000000, "地產代理", .home, .expense),
            ("買樓訂金 HKD 100,000.00 已付款，商戶：律師樓",
             10000000, "律師樓", .home, .expense),
            ("印花稅 HKD 150,000.00 已繳付",
             15000000, "印花稅", .home, .expense),
            // 逾期罰息已扣賬照入，唔俾未繳通知判斷吞咗。
            ("按揭逾期罰息 HKD 200.00 已扣賬",
             20000, "未知商戶", .home, .expense),
            // 收租／租金收入／按揭回贈係收入，分類跟家居。
            ("收租 HKD 12,000.00",
             1200000, "收租", .home, .income),
            ("租金收入 HKD 12,000.00 已入賬",
             1200000, "租金收入", .home, .income),
            ("按揭回贈 HKD 20,000.00 已入賬",
             2000000, "按揭回贈", .home, .income),
            ("轉按回贈 HKD 20,000.00 已入賬",
             2000000, "轉按回贈", .home, .income),
            // 房屋津貼係收入，歸薪金唔歸家居。
            ("房屋津貼 HKD 5,000.00 已入賬",
             500000, "未知商戶", .salary, .income),
            // 信用卡還款照舊轉賬，唔俾按揭例外影響。
            ("HSBC信用卡還款 HKD 5,000.00 已扣賬",
             500000, "未知商戶", .other, .transfer),
        ]
        for (message, amountMinor, merchant, category, direction) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, direction, message)
                XCTAssertEqual(parsed.merchant, merchant, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
    }

    // MARK: - 未繳通知／批核放款／推廣：錢未郁唔入帳

    func testUnpaidApprovalAndPromoIgnored() {
        let ignored = [
            "按揭供款 HKD 18,500.00 未繳",
            "按揭供款通知書 HKD 18,500.00，請於月底前繳付",
            "差餉通知書 HKD 1,234.00，未繳",
            "管理費 HKD 2,100.00 逾期未繳",
            "火險 HKD 3,600.00 將於下月到期，請繳付",
            // 批核／放款貸款額唔係收入，幾百萬唔可以入帳。
            "按揭貸款已批核，貸款額 HKD 4,000,000.00",
            "按揭放款 HKD 4,000,000.00 已存入律師樓戶口",
            "Mortgage approved: loan amount HKD 4,000,000.00",
            // 真推廣照忽略，按揭字眼唔可以做免死金牌。
            "轉按優惠：按揭現金回贈高達 HKD 20,000.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已繳付嘅供款照入，順帶提下期到期都唔吞。
        switch BankMessageParser.parse("按揭供款 HKD 18,500.00 已繳付，請於下月到期日前繳付下期") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1850000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .home)
        }
        // 批核後真供款扣賬照入，唔俾批核判斷吞咗。
        switch BankMessageParser.parse("按揭已批核後首期供款 HKD 18,500.00 已扣賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1850000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 匯入：業主分類預設建議

    func testCSVHomeownerCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,18500.00,HKD,18500.00,按揭,銀行,,,,,,,按揭供款
        2026-12-02 12:00,expense,18500.00,HKD,18500.00,供樓,銀行,,,,,,,供樓
        2026-12-03 12:00,expense,2100.00,HKD,2100.00,管理費,銀行,,,,,,,物業管理公司
        2026-12-04 12:00,expense,120000.00,HKD,120000.00,裝修,銀行,,,,,,,裝修公司
        2026-12-05 12:00,expense,3600.00,HKD,3600.00,家居保險,銀行,,,,,,,保險公司
        2026-12-06 12:00,income,12000.00,HKD,12000.00,收租,銀行,,,,,,,租客
        2026-12-07 12:00,expense,5000.00,HKD,5000.00,業主開支,銀行,,,,,,,維修基金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .home, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「供樓」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "供樓", icon: "🏠", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[1], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "供樓")
    }

    // MARK: - 統計：業主開支集中家居水電

    func testHomeownerStatsGroupExpenses() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ category: ExpenseCategory,
                 _ direction: TransactionDirection) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(1850000, "按揭供款", .home, .expense),
            txn(210000, "物業管理公司", .home, .expense),
            txn(123400, "差餉物業估價署", .home, .expense),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 2183400)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 2183400)
    }

    // MARK: - LocalAI：供樓開支主題總額

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    private func seedTxn(_ createdAt: Date, merchant: String,
                         amountMinor: Int,
                         direction: TransactionDirection,
                         category: ExpenseCategory,
                         status: TransactionStatus = .confirmed,
                         note: String = "") -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual, status: status,
            accountName: "銀行", note: note)
    }

    /// 合成帳本（「今日」2026-12-13）：今年供樓開支 20,600
    /// （1 月按揭供款 18,500＋12 月管理費 2,100，電費／待確認
    /// 按揭／未來日期裝修唔計入今年）。
    func testLocalAIMortgageTopicTotals() {
        let savedLanguage = FeatureStore.appLanguage
        let savedCurrency = FeatureStore.displayCurrency
        let savedHide = FeatureStore.hideBalances
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.hideBalances = false
        defer {
            FeatureStore.appLanguage = savedLanguage
            FeatureStore.displayCurrency = savedCurrency
            FeatureStore.hideBalances = savedHide
        }
        let transactions = [
            seedTxn(date(2026, 1, 10), merchant: "按揭供款",
                    amountMinor: 1850000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 5), merchant: "物業管理公司",
                    amountMinor: 210000, direction: .expense,
                    category: .home, note: "管理費"),
            seedTxn(date(2026, 12, 3), merchant: "中電",
                    amountMinor: 50000, direction: .expense,
                    category: .home, note: "電費"),
            seedTxn(date(2026, 12, 6), merchant: "按揭供款",
                    amountMinor: 999900, direction: .expense,
                    category: .home, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "裝修公司",
                    amountMinor: 888800, direction: .expense,
                    category: .home, note: "裝修費"),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let year = answer("今年供樓開支幾多？")
        XCTAssertTrue(year.contains("HKD 20,600.00") && year.contains("2 筆"),
                      "實際：\(year)")
        // GH346：月份主題總額同今年一樣唔計未來日期（GH343
        // 慈善／副業 pattern）——今個月只計管理費 2,100，
        // 12 月 20 日裝修 8,888 未到唔計。
        let month = answer("今個月供樓開支幾多？")
        XCTAssertTrue(month.contains("HKD 2,100.00") && month.contains("1 筆"),
                      "實際：\(month)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年供樓開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much mortgage expenses this year?").contains("HKD 20,600.00"))
    }
}
