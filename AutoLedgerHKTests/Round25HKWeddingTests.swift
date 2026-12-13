import XCTest
@testable import AutoLedgerHK

/// Round25：香港結婚開支（婚宴酒席訂金尾款、婚紗攝影、
/// 婚戒、過大禮聘禮嫁妝、喜帖回禮、新娘化妝、姊妹裙、
/// 婚車、證婚註冊、蜜月、人情禮金）。
/// 分類慣例：唔開新分類——全部歸「社交」（同人情／賀禮／
/// 飲宴一致），收到禮金／人情都係社交收入。
/// 以前嘅缺口：婚宴訂金俾「訂金」判做雜費、酒樓商戶判做
/// 餐飲、婚禮攝影費判做雜費、訂金退款入賬判做薪金、新娘
/// 化妝判做美容、婚車判做交通、過大禮／人情轉賬成功判做
/// 自己戶口轉賬、禮金收入冇方向詞變轉賬待確認、婚姻登記
/// 費簡寫俾推廣判斷吞咗；酒席明細揀每圍價／總額／尚欠
/// 尾款唔揀實際俾咗嘅訂金；婚禮預算／報價／每圍價提早
/// 入帳，真俾訂金再入一次雙重計算。
final class Round25HKWeddingTests: XCTestCase {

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

    // MARK: - 婚禮開支／禮金收入：歸社交

    func testWeddingMerchantsAreSocial() {
        assertCategories([
            ("婚宴訂金", .social), ("婚宴尾款", .social),
            ("酒席訂金", .social), ("酒席", .social),
            ("婚紗攝影", .social), ("婚禮攝影費", .social),
            ("婚紗", .social), ("婚戒", .social),
            ("對戒", .social), ("求婚戒指", .social),
            ("過大禮", .social), ("聘禮", .social),
            ("嫁妝", .social), ("龍鳳鐲", .social),
            ("喜帖", .social), ("喜餅", .social),
            ("回禮", .social), ("新娘化妝", .social),
            ("姊妹裙", .social), ("婚車租賃", .social),
            ("證婚律師費", .social), ("結婚註冊費", .social),
            ("婚姻登記費", .social), ("婚禮統籌", .social),
            ("婚禮佈置", .social), ("蜜月旅行", .social),
            ("人情", .social), ("禮金", .social),
            ("禮金收入", .social), ("收到人情", .social),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 離婚唔係結婚，律師費照歸其他。
            ("離婚律師費", .other),
            ("惠康", .supermarket), ("汽車保險", .transport),
            ("誠品書店", .education),
        ])
        // 酒樓收婚宴訂金歸社交唔歸餐飲。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "美心皇宮",
                message: "婚宴訂金 HKD 20,000.00 已付款，商戶：美心皇宮"),
            .social)
        // 結婚週年晚餐係餐飲，唔俾婚禮字眼搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "翠華",
                message: "結婚週年晚餐 HKD 800.00 已付款，商戶：翠華"),
            .dining)
        // 商戶名優先過全文：惠康買喜餅都係超市，誠品買
        // 結婚書都係教育（跟 Round18–24 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "喜餅 HKD 300.00 已付款，商戶：惠康"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "結婚書 HKD 200.00 已付款，商戶：誠品書店"),
            .education)
        // 婚禮供應商收入係自由工作收入，唔係婚禮開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "婚禮攝影費收入",
                message: "婚禮攝影費收入 HKD 20,000.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("婚宴訂金 HKD 20,000.00 已付款", .social),
            ("禮金收入 HKD 50,000.00", .social),
            ("過大禮 HKD 88,888.00 轉賬成功", .social),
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
        // 婚禮開支係支出商戶；禮金收入唔係。
        for merchant in ["婚宴訂金", "過大禮", "人情"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for merchant in ["禮金收入", "收到人情", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("禮金收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("收到人情"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("婚宴訂金退款"))
        // 裸禮金／人情／婚宴訂金唔係收入，捷徑 fallback
        // 唔可以當收入。
        for title in ["禮金", "人情", "婚宴訂金", "過大禮"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 過大禮／人情轉賬成功係俾外人，唔係強轉賬字眼；
        // 信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("過大禮 HKD 88,888.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("人情 HKD 1,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("信用卡還款 HKD 20,000.00"))
        // 婚禮收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "過大禮", message: "過大禮 HKD 88,888.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "禮金收入", message: "禮金收入 HKD 50,000.00"))
    }

    // MARK: - parse() 端到端

    func testParseWeddingEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 酒樓收婚宴訂金係社交支出，唔係餐飲。
            ("婚宴訂金 HKD 20,000.00 已付款，商戶：美心皇宮",
             2000000, "美心皇宮", .social, .expense),
            // 簡寫冇方向詞都係支出，唔變轉賬待確認。
            ("婚宴訂金 HKD 20,000.00",
             2000000, "婚宴訂金", .social, .expense),
            ("酒席尾款 HKD 237,760.00 已付款",
             23776000, "酒席尾款", .social, .expense),
            // 過大禮／人情轉賬成功係俾外人嘅支出，唔係轉賬。
            ("過大禮 HKD 88,888.00 轉賬成功",
             8888800, "過大禮", .social, .expense),
            ("人情 HKD 1,000.00 轉賬成功",
             100000, "人情", .social, .expense),
            // 收到禮金／人情係社交收入，簡寫都係。
            ("收到人情 HKD 10,000.00 已入賬",
             1000000, "收到人情", .social, .income),
            ("禮金收入 HKD 50,000.00",
             5000000, "禮金收入", .social, .income),
            ("人情 HKD 1,000.00 已入賬",
             100000, "人情", .social, .income),
            // 婚紗攝影唔俾攝影費雜費搶走，新娘化妝唔俾美容
            // 搶走，婚車唔俾交通搶走。
            ("婚紗攝影 HKD 12,888.00 已付款",
             1288800, "婚紗攝影", .social, .expense),
            ("婚戒 HKD 30,000.00 已付款，商戶：周大福",
             3000000, "周大福", .social, .expense),
            ("新娘化妝 HKD 6,800.00 已付款",
             680000, "新娘化妝", .social, .expense),
            ("婚車租賃 HKD 3,800.00 已付款",
             380000, "婚車租賃", .social, .expense),
            ("證婚律師費 HKD 8,000.00 已付款",
             800000, "證婚律師費", .social, .expense),
            // 婚姻登記費簡寫唔俾推廣判斷吞咗。
            ("婚姻登記費 HKD 305.00",
             30500, "婚姻登記費", .social, .expense),
            ("蜜月旅行 HKD 40,000.00 已付款",
             4000000, "蜜月旅行", .social, .expense),
            // 訂金退款係社交收入，唔俾訂金自由工作字眼判薪金。
            ("婚宴訂金退款 HKD 20,000.00 已入賬",
             2000000, "婚宴訂金", .social, .income),
            // 酒席明細每圍價／總額／訂金／尚欠尾款揀訂金。
            ("婚宴每圍 HKD 12,888.00，20圍總額 HKD 257,760.00，訂金 HKD 20,000.00 已付款，尚欠尾款 HKD 237,760.00",
             2000000, "婚宴", .social, .expense),
            // 尾款明細總額／已付訂金／尾款揀尾款。
            ("婚宴總額 HKD 257,760.00，已付訂金 HKD 20,000.00，尾款 HKD 237,760.00 已付款",
             23776000, "婚宴", .social, .expense),
            // 簡寫訂金＋尚欠尾款揀訂金，唔俾未付通知吞咗。
            ("婚宴訂金 HKD 20,000.00，尚欠尾款 HKD 237,760.00",
             2000000, "婚宴訂金", .social, .expense),
            ("Wedding banquet deposit HKD 20,000.00 paid, merchant: Maxim's Palace",
             2000000, "Maxim's Palace", .social, .expense),
            // 結婚週年晚餐照歸餐飲，惠康買喜餅照歸超市。
            ("結婚週年晚餐 HKD 800.00 已付款，商戶：翠華",
             80000, "翠華", .dining, .expense),
            ("喜餅 HKD 300.00 已付款，商戶：惠康",
             30000, "惠康", .supermarket, .expense),
            // 婚禮供應商收入照歸薪金。
            ("婚禮攝影費收入 HKD 20,000.00 已入賬",
             2000000, "婚禮攝影", .salary, .income),
            // 信用卡還款照舊轉賬，唔俾婚禮字眼拗做支出
            // （婚宴簽賬嗰筆已經入咗支出，唔好雙重計算）。
            ("信用卡還款 HKD 20,000.00 已扣賬，婚宴訂金",
             2000000, "婚宴訂金", .social, .transfer),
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

    // MARK: - 預算／報價／每圍價／推廣：錢未俾唔入帳

    func testWeddingNoticesAndPromoIgnored() {
        let ignored = [
            "婚禮預算 HKD 300,000.00",
            "酒席每圍 HKD 12,888.00",
            "婚宴報價 HKD 257,760.00",
            "婚宴尾款 HKD 237,760.00 未付，請於婚禮前繳付",
            // 真推廣照忽略，婚禮字眼唔可以做免死金牌。
            "婚展優惠：婚紗套餐 HKD 8,888.00，立即登記，條款及細則適用",
            "婚紗攝影優惠套餐 HKD 8,888.00，立即預約，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已付款嘅酒席明細順帶提每圍價都照入，唔俾通知
        // 判斷吞咗。
        switch BankMessageParser.parse(
            "婚宴每圍 HKD 12,888.00，訂金 HKD 20,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 2000000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .social)
        }
    }

    // MARK: - CSV 匯入：婚禮分類預設建議

    func testCSVWeddingCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,20000.00,HKD,20000.00,結婚,銀行,,,,,,,婚宴訂金
        2026-12-02 12:00,expense,12888.00,HKD,12888.00,婚禮,銀行,,,,,,,婚紗攝影
        2026-12-03 12:00,expense,237760.00,HKD,237760.00,婚宴,銀行,,,,,,,酒席尾款
        2026-12-04 12:00,expense,1000.00,HKD,1000.00,人情,銀行,,,,,,,人情
        2026-12-05 12:00,income,50000.00,HKD,50000.00,禮金,銀行,,,,,,,禮金收入
        2026-12-06 12:00,expense,12888.00,HKD,12888.00,婚紗,銀行,,,,,,,婚紗攝影
        2026-12-07 12:00,expense,40000.00,HKD,40000.00,蜜月,銀行,,,,,,,蜜月旅行
        2026-12-08 12:00,expense,88888.00,HKD,88888.00,酒席,銀行,,,,,,,酒席訂金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .social, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「結婚」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "結婚", icon: "💍", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "結婚")
    }

    // MARK: - 統計：禮金收入同婚禮開支分開計

    func testWeddingStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: .social, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(2000000, "婚宴訂金", .expense),
            txn(100000, "人情", .expense),
            txn(5000000, "禮金收入", .income),
            txn(2000000, "婚宴訂金", .transfer),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 5000000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 2100000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .social)
        XCTAssertEqual(categories.first?.total, 2100000)
    }

    // MARK: - LocalAI：結婚開支／禮金收入主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年結婚開支 33,888
    /// （1 月婚宴訂金 20,000＋12 月婚紗攝影 12,888＋人情
    /// 1,000，待確認／未來日期／信用卡還款轉賬唔計入今年）；
    /// 今年禮金收入 60,000（1 月收到人情 10,000＋12 月禮金
    /// 收入 50,000，薪金唔計）。
    func testLocalAIWeddingTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "婚宴訂金",
                    amountMinor: 2000000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 5), merchant: "婚紗攝影",
                    amountMinor: 1288800, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 6), merchant: "人情",
                    amountMinor: 100000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 7), merchant: "婚宴尾款",
                    amountMinor: 9990000, direction: .expense,
                    category: .social, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "婚戒",
                    amountMinor: 888800, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 8), merchant: "婚宴訂金",
                    amountMinor: 2000000, direction: .transfer,
                    category: .social),
            seedTxn(date(2026, 1, 15), merchant: "收到人情",
                    amountMinor: 1000000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 9), merchant: "禮金收入",
                    amountMinor: 5000000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年結婚開支幾多？")
        XCTAssertTrue(expense.contains("HKD 33,888.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        let income = answer("今年禮金收入幾多？")
        XCTAssertTrue(income.contains("HKD 60,000.00") && income.contains("2 筆"),
                      "實際：\(income)")
        // GH346：月份主題總額同今年一樣唔計未來日期（GH343
        // 慈善／副業 pattern）——今個月只計婚紗攝影 12,888＋
        // 人情 1,000，12 月 20 日婚戒 8,888 未到唔計。
        let month = answer("今個月結婚開支幾多？")
        XCTAssertTrue(month.contains("HKD 13,888.00") && month.contains("2 筆"),
                      "實際：\(month)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年結婚開支幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年禮金收入幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much wedding expenses this year?").contains("HKD 33,888.00"))
    }
}
