import XCTest
@testable import AutoLedgerHK

/// Round21：香港自由工作／gig 收入同開支（兼職／接案／稿費版稅／
/// 外賣平台車手／Uber 司機／平台結算抽佣／商業登記會計／共享
/// 工作空間／軟件訂閱器材／利得稅自僱強積金）。
/// 分類慣例：唔開新分類——自由工作收入同薪金／獎學金一樣歸
/// 「薪金」；營運開支（平台抽佣／商業登記／會計審計／共享工作
/// 空間／外判廣告包裝）歸「雜費」；軟件訂閱歸「訂閱」、器材
/// 購買歸「購物」、gig 交通（Lalamove／電單車）歸「交通」；
/// 利得稅／自僱強積金跟 Round15 慣例歸「其他」。
/// 以前嘅缺口：兼職收入／稿費／平台結算入賬跌做「其他」，
/// Foodpanda 車手收入俾商戶表搶做餐飲、Uber 司機收入搶做
/// 交通、平台抽佣搶做餐飲；商業登記費／廣告費簡寫俾推廣
/// 判斷吞咗；已發出發票／報價單未收款就當轉賬入帳，之後真
/// 收款再入一次雙重計算；平台結算總收入／抽佣／實收三個
/// 金額揀唔中實收。
final class Round21HKFreelancerGigTests: XCTestCase {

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

    // MARK: - 自由工作收入：歸薪金

    func testFreelancerIncomeIsSalary() {
        assertCategories([
            ("兼職收入", .salary), ("自由工作收入", .salary),
            ("接案收入", .salary), ("稿費", .salary),
            ("版稅", .salary), ("平台結算", .salary),
            ("車手收入", .salary), ("送遞員收入", .salary),
            ("日薪", .salary), ("時薪", .salary),
            ("網店收入", .salary), ("直播收入", .salary),
            ("FREELANCE INCOME", .salary), ("PAYOUT", .salary),
            ("ROYALTY", .salary),
        ])
    }

    // MARK: - 營運開支：歸雜費／訂閱／購物／交通

    func testGigBusinessExpenses() {
        assertCategories([
            ("平台抽佣", .misc), ("平台佣金", .misc),
            ("商業登記", .misc), ("商業登記費", .misc),
            ("公司註冊", .misc), ("會計師費", .misc),
            ("審計費", .misc), ("共享工作空間", .misc),
            ("COWORKING SPACE", .misc), ("工作室租金", .misc),
            ("外判費", .misc), ("兼職人工", .misc),
            ("廣告費", .misc), ("推廣費", .misc),
            ("包裝物料", .misc), ("寄貨費", .misc),
            ("外賣袋", .misc), ("保溫袋", .misc),
            ("車手裝備", .misc), ("頭盔", .misc),
            // 服務費商戶名預設支出（請人做嘢），入賬先拗收入。
            ("設計費", .misc), ("顧問費", .misc),
            ("翻譯費", .misc), ("Upwork", .misc),
            ("Fiverr", .misc), ("HelloToby", .misc),
            ("Canva", .subscription), ("Figma", .subscription),
            ("Notion", .subscription), ("軟件訂閱", .subscription),
            ("攝影器材", .shopping), ("相機店", .shopping),
            ("鏡頭", .shopping),
            ("Lalamove", .transport), ("GoGoX", .transport),
            ("電單車維修", .transport),
            // 利得稅／自僱強積金跟 Round15 慣例歸其他。
            ("利得稅", .other), ("自僱強積金", .other),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 平台商戶名本身照舊：叫外賣餐飲、搭 Uber 交通。
            ("Foodpanda", .dining), ("Uber", .transport),
            ("茶餐廳", .dining), ("九巴", .transport),
            ("陳大文", .other), ("航班", .other),
        ])
        // 車手／司機收入唔俾平台商戶表搶走，歸薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Foodpanda",
                message: "Foodpanda 車手收入 HKD 800.00 已入賬"),
            .salary)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Uber",
                message: "Uber 司機收入 HKD 1,200.00 已入賬"),
            .salary)
        // 平台抽佣唔歸餐飲，歸雜費。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Foodpanda",
                message: "平台抽佣 HKD 150.00 已扣賬，商戶：Foodpanda"),
            .misc)
        // 設計費入賬係收入、付款係支出、退款跟返開支分類。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "設計費", message: "設計費 HKD 5,000.00 已入賬"),
            .salary)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "設計費", message: "設計費 HKD 5,000.00 付款成功"),
            .misc)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "設計費", message: "設計費退款 HKD 1,000.00 已入賬"),
            .misc)
        // 商戶名優先過全文：惠康買包裝物料都係超市，
        // 萬寧買頭盔都係購物（跟 Round18／19／20 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康 包裝物料 HKD 100.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "萬寧", message: "萬寧 頭盔 HKD 200.00"),
            .shopping)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("稿費 HKD 3,000.00 已入賬", .salary),
            ("兼職收入 HKD 2,000.00", .salary),
            ("版稅 HKD 1,500.00 已存入", .salary),
            ("平台抽佣 HKD 150.00 已扣賬", .misc),
            ("商業登記費 HKD 2,250.00", .misc),
            ("共享工作空間月費 HKD 1,800.00", .misc),
            ("會計師費 HKD 6,000.00 已付款", .misc),
            ("Canva 訂閱 HKD 99.00", .subscription),
            ("攝影器材 HKD 8,000.00", .shopping),
            ("Lalamove 運費 HKD 120.00", .transport),
            ("利得稅 HKD 12,000.00 已扣賬", .other),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsAndIncomeTitles() {
        for merchant in ["平台抽佣", "商業登記", "設計費", "共享工作空間",
                         "廣告費", "Canva", "Lalamove"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 收入用詞唔係消費商戶；人名照舊唔係。
        for merchant in ["稿費", "兼職收入", "平台結算", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for title in ["稿費", "兼職收入", "平台結算", "車手收入", "版稅"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        // 裸設計費預設支出（請人做嘢），唔當收入。
        for title in ["商業登記費", "平台抽佣", "利得稅", "設計費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
    }

    // MARK: - parse() 端到端

    func testParseFreelancerGigEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 平台車手／司機收入：唔俾餐飲／交通商戶表搶走。
            ("Foodpanda 車手收入 HKD 800.00 已入賬",
             80000, "Foodpanda", .salary, .income),
            ("Uber 司機收入 HKD 1,200.00 已入賬",
             120000, "Uber", .salary, .income),
            ("Deliveroo 送遞員收入 HKD 950.00 已存入戶口",
             95000, "Deliveroo", .salary, .income),
            // 平台結算三個金額揀實收，唔揀總收入／抽佣額。
            ("平台結算：總收入 HKD 1,000.00，扣除平台抽佣 HKD 200.00，實收 HKD 800.00 已入賬",
             80000, "平台結算", .salary, .income),
            ("稿費 HKD 3,000.00 已入賬",
             300000, "稿費", .salary, .income),
            // 冇方向詞＋強收入用詞：當收入唔當轉賬。
            ("兼職收入 HKD 2,000.00",
             200000, "兼職收入", .salary, .income),
            ("設計費 HKD 5,000.00 已入賬，商戶：ABC設計公司",
             500000, "ABC設計公司", .salary, .income),
            // 客戶已付款係收款，唔係自己俾錢。
            ("客戶已付款 HKD 5,000.00，設計費",
             500000, "設計費", .salary, .income),
            ("尾款 HKD 8,000.00 已入賬，商戶：ABC公司",
             800000, "ABC公司", .salary, .income),
            // 訂金付款俾傢俬店照舊購物支出，唔俾尾款／訂金字眼拗走。
            ("訂金 HKD 2,000.00 付款成功，商戶：傢俬店",
             200000, "傢俬店", .shopping, .expense),
            ("設計費 HKD 5,000.00 付款成功",
             500000, "設計費", .misc, .expense),
            ("平台抽佣 HKD 150.00 已扣賬，商戶：Foodpanda",
             15000, "Foodpanda", .misc, .expense),
            // 商業登記費／廣告費簡寫唔俾推廣判斷吞咗。
            ("商業登記費 HKD 2,250.00",
             225000, "商業登記", .misc, .expense),
            ("廣告費 HKD 500.00",
             50000, "廣告費", .misc, .expense),
            ("共享工作空間 HKD 1,800.00 已扣賬",
             180000, "共享工作空間", .misc, .expense),
            ("Canva HKD 99.00 已扣賬",
             9900, "Canva", .subscription, .expense),
            ("攝影器材 HKD 8,000.00 簽賬成功",
             800000, "攝影器材", .shopping, .expense),
            ("利得稅 HKD 12,000.00 已扣賬，商戶：稅務局",
             1200000, "稅務局", .other, .expense),
            ("自僱強積金供款 HKD 1,500.00 已扣賬",
             150000, "自僱強積金", .other, .expense),
            ("Lalamove HKD 120.00 付款成功",
             12000, "Lalamove", .transport, .expense),
            // 設計費退款係收入，分類跟返開支（雜費）。
            ("設計費退款 HKD 1,000.00 已入賬，商戶：設計公司",
             100000, "設計公司", .misc, .income),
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
        // 海外平台 payout：外幣照入，分類薪金。
        switch BankMessageParser.parse("Upwork payout USD 500.00 credited") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 50000)
            XCTAssertEqual(parsed.currencyCode, "USD")
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.merchant, "Upwork")
            XCTAssertEqual(parsed.category, .salary)
        }
    }

    // MARK: - 未收款／未來收入／推廣：錢未到唔入帳

    func testUnpaidInvoiceFutureIncomeAndPromoIgnored() {
        let ignored = [
            "已發出發票 HKD 10,000.00，客戶尚未付款",
            "報價單 HKD 8,000.00",
            "應收款 HKD 6,000.00",
            "尾款 HKD 8,000.00 將於下週收到",
            "平台結算 HKD 800.00 將於週五入賬",
            "稿費將於下月發放 HKD 3,000.00",
            // 真推廣照忽略，商業登記字眼唔可以做免死金牌。
            "商業登記推廣優惠：立即登記，消費滿 HKD 2,250.00 賺回贈，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 客戶接受報價兼俾咗訂金入賬：照入，唔俾報價字眼吞咗。
        switch BankMessageParser.parse("客戶接受報價，訂金 HKD 2,000.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 200000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.category, .salary)
        }
    }

    // MARK: - CSV 匯入：自由工作分類預設建議

    func testCSVFreelancerCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,income,2000.00,HKD,2000.00,兼職收入,PayMe,,,,,,,週末兼職
        2026-12-02 12:00,income,3000.00,HKD,3000.00,稿費,銀行,,,,,,,雜誌稿費
        2026-12-03 12:00,expense,2250.00,HKD,2250.00,商業登記,銀行,,,,,,,商業登記費
        2026-12-04 12:00,expense,150.00,HKD,150.00,平台抽佣,銀行,,,,,,,Foodpanda
        2026-12-05 12:00,expense,12000.00,HKD,12000.00,利得稅,銀行,,,,,,,稅務局
        2026-12-06 12:00,expense,99.00,HKD,99.00,軟件訂閱,信用卡,,,,,,,Canva
        2026-12-07 12:00,income,5000.00,HKD,5000.00,自由工作,銀行,,,,,,,設計費
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        let expected: [ExpenseCategory] = [
            .salary, .salary, .misc, .misc, .other, .subscription, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「自由工作」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "自由工作", icon: "💼", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[6], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "自由工作")
    }

    // MARK: - 統計：收入集中薪金，營運開支集中雜費

    func testFreelancerStatsGroupIncomeAndExpenses() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ category: ExpenseCategory,
                 _ direction: TransactionDirection) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(200000, "兼職收入", .salary, .income),
            txn(300000, "稿費", .salary, .income),
            txn(225000, "商業登記", .misc, .expense),
            txn(15000, "平台抽佣", .misc, .expense),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 500000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 240000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .misc)
        XCTAssertEqual(categories.first?.total, 240000)
    }

    // MARK: - LocalAI：自由工作收入／生意開支主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年自由工作收入 5,000
    /// （1 月兼職 2,000＋12 月稿費 3,000，正職薪金／待確認／
    /// 未來日期唔計）；今年生意開支 2,400（11 月商業登記
    /// 2,250＋12 月平台抽佣 150，寵物雜費唔計）。
    func testLocalAIFreelancerTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "兼職收入",
                    amountMinor: 200000, direction: .income, category: .salary),
            seedTxn(date(2026, 12, 5), merchant: "雜誌社",
                    amountMinor: 300000, direction: .income, category: .salary,
                    note: "稿費"),
            seedTxn(date(2026, 12, 3), merchant: "ABC有限公司",
                    amountMinor: 2850000, direction: .income, category: .salary),
            seedTxn(date(2026, 12, 6), merchant: "雜誌社",
                    amountMinor: 999900, direction: .income, category: .salary,
                    status: .pending, note: "稿費"),
            seedTxn(date(2026, 12, 20), merchant: "雜誌社",
                    amountMinor: 888800, direction: .income, category: .salary,
                    note: "稿費"),
            seedTxn(date(2026, 11, 4), merchant: "商業登記",
                    amountMinor: 225000, direction: .expense, category: .misc),
            seedTxn(date(2026, 12, 4), merchant: "Foodpanda",
                    amountMinor: 15000, direction: .expense, category: .misc,
                    note: "平台抽佣"),
            seedTxn(date(2026, 12, 4), merchant: "寵物店",
                    amountMinor: 50000, direction: .expense, category: .misc),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let incomeYear = answer("今年自由工作收入幾多？")
        XCTAssertTrue(incomeYear.contains("HKD 5,000.00") && incomeYear.contains("2 筆"),
                      "實際：\(incomeYear)")
        // GH346：月份主題總額同今年一樣唔計未來日期（GH343
        // 慈善／副業 pattern）——今個月只計已到嘅稿費 3,000，
        // 12 月 20 日嗰筆 8,888 未到唔計。
        let incomeMonth = answer("今個月自由工作收入幾多？")
        XCTAssertTrue(incomeMonth.contains("HKD 3,000.00") && incomeMonth.contains("1 筆"),
                      "實際：\(incomeMonth)")
        let expenseYear = answer("今年生意開支幾多？")
        XCTAssertTrue(expenseYear.contains("HKD 2,400.00") && expenseYear.contains("2 筆"),
                      "實際：\(expenseYear)")
        XCTAssertTrue(answer("今個月生意開支幾多？").contains("HKD 150.00"))
        for question in ["今年自由工作收入幾多？", "今年生意開支幾多？"] {
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much freelance income this year?").contains("HKD 5,000.00"))
    }
}
