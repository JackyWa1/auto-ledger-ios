import XCTest
@testable import AutoLedgerHK

/// Round27：香港裝修開支（全屋翻新、室內設計、泥水油漆
/// 木工水電、防水清拆、訂造廚櫃衣櫃、冷氣安裝、除甲醛
/// 入伙清潔、傢俬建材、裝修津貼資助、裝修貸款）。
/// 分類慣例：唔開新分類，按性質分——工程服務歸家居水電
/// （跟 Round23 裝修費／家居維修一致）、傢俬建材零售歸
/// 購物（跟傢俬／家居用品一致）、津貼資助歸薪金。
/// 以前嘅缺口：裸「裝修」、泥水油漆、翻新、室內設計費
/// 全部跌做其他／雜費、裝修訂金尾款轉賬成功判做自己
/// 戶口轉賬、裝修貸款還款判做信用卡還款轉賬、裝修預算
/// 合約總額提早入帳、貸款批核放款當支出；合約明細揀
/// 總額／尚欠尾款唔揀實際俾咗嘅訂金。
final class Round27HKRenovationTests: XCTestCase {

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

    // MARK: - 裝修開支按性質分類

    func testRenovationMerchantsByNature() {
        assertCategories([
            // 工程服務：家居水電。
            ("裝修", .home), ("全屋裝修", .home),
            ("室內設計費", .home), ("泥水費", .home),
            ("油漆工程", .home), ("木工", .home),
            ("水電工程", .home), ("防水工程", .home),
            ("廚房翻新", .home), ("浴室翻新", .home),
            ("訂造廚櫃", .home), ("訂造衣櫃", .home),
            ("冷氣安裝", .home), ("除甲醛", .home),
            ("入伙清潔", .home), ("裝修公司", .home),
            // 傢俬建材零售：購物。油漆／磁磚／潔具材料同
            // 油漆工程／磁磚工程／潔具安裝分開判。
            ("訂造傢俬", .shopping), ("窗簾", .shopping),
            ("燈飾", .shopping), ("建材", .shopping),
            ("五金店", .shopping), ("磁磚", .shopping),
            ("地板", .shopping), ("油漆", .shopping),
            ("潔具", .shopping), ("沙發", .shopping),
            ("床褥", .shopping), ("傢俬店", .shopping),
            // 津貼資助：薪金。
            ("裝修津貼", .salary), ("裝修資助", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 裝修雜誌唔係裝修工程（跟 Round23 一致）。
            ("裝修雜誌", .other),
            ("誠品書店", .education), ("惠康", .supermarket),
            ("IKEA", .shopping), ("豐澤", .shopping),
        ])
        // 商戶名優先過全文：IKEA 買窗簾、豐澤收冷氣安裝
        // 都係購物，誠品買裝修書都係教育（跟 Round18–26
        // 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "IKEA", message: "窗簾 HKD 3,800.00 已付款，商戶：IKEA"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "豐澤", message: "冷氣安裝 HKD 2,500.00 已付款，商戶：豐澤"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "裝修書 HKD 200.00 已付款，商戶：誠品書店"),
            .education)
        // 裝修供應商收入係自由工作收入，唔係裝修開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "裝修工程收入",
                message: "裝修工程收入 HKD 120,000.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("泥水費 HKD 18,000.00 已付款", .home),
            ("油漆工程 HKD 12,000.00 已付款", .home),
            ("廚房翻新 HKD 120,000.00 已付款", .home),
            ("窗簾 HKD 3,800.00 已付款", .shopping),
            ("油漆 HKD 800.00 已付款", .shopping),
            ("裝修津貼 HKD 20,000.00 已入賬", .salary),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 裝修開支係支出商戶；津貼資助唔係。
        for merchant in ["裝修訂金", "泥水費", "室內設計費", "窗簾"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for merchant in ["裝修津貼", "裝修資助", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("裝修津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("裝修資助"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("裝修訂金退款"))
        // 裸裝修訂金／泥水費／室內設計費唔係收入，捷徑
        // fallback 唔可以當收入。
        for title in ["裝修訂金", "泥水費", "室內設計費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 裝修訂金轉賬成功係俾外人、裝修貸款還款係俾銀行，
        // 都唔係強轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("裝修訂金 HKD 50,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("裝修貸款還款 HKD 5,000.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("信用卡還款 HKD 50,000.00"))
        // 裝修收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "裝修訂金", message: "裝修訂金 HKD 50,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "裝修津貼", message: "裝修津貼 HKD 20,000.00"))
    }

    // MARK: - parse() 端到端

    func testParseRenovationEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 裝修訂金／尾款轉賬成功係俾外人嘅支出，唔係轉賬。
            ("裝修訂金 HKD 50,000.00 轉賬成功",
             5000000, "裝修訂金", .home, .expense),
            ("裝修尾款 HKD 80,000.00 轉賬成功，商戶：裝修公司",
             8000000, "裝修公司", .home, .expense),
            // 簡寫冇方向詞都係支出，唔變轉賬待確認。
            ("泥水費 HKD 18,000.00",
             1800000, "泥水費", .home, .expense),
            // 室內設計費唔俾設計費自由工作字眼判雜費／薪金。
            ("室內設計費 HKD 30,000.00 已付款",
             3000000, "室內設計費", .home, .expense),
            ("廚房翻新 HKD 120,000.00 已付款，商戶：裝修公司",
             12000000, "裝修公司", .home, .expense),
            ("訂造廚櫃 HKD 45,000.00 已付款",
             4500000, "訂造廚櫃", .home, .expense),
            // 傢俬建材係購物支出。
            ("訂造傢俬 HKD 20,000.00 已付款，商戶：傢俬店",
             2000000, "傢俬店", .shopping, .expense),
            ("建材 HKD 6,000.00 已付款",
             600000, "建材", .shopping, .expense),
            // 商戶名優先：IKEA 買窗簾、豐澤收冷氣安裝照歸購物。
            ("窗簾 HKD 3,800.00 已付款，商戶：IKEA",
             380000, "IKEA", .shopping, .expense),
            ("冷氣安裝 HKD 2,500.00 已付款，商戶：豐澤",
             250000, "豐澤", .shopping, .expense),
            // 津貼資助簡寫都係薪金收入。
            ("裝修津貼 HKD 20,000.00",
             2000000, "裝修津貼", .salary, .income),
            ("裝修資助 HKD 10,000.00 已入賬",
             1000000, "裝修資助", .salary, .income),
            // 訂金退款係收入，跟返家居分類唔變薪金。
            ("裝修訂金退款 HKD 50,000.00 已入賬",
             5000000, "裝修訂金", .home, .income),
            // 合約明細總額／訂金／尚欠尾款揀訂金。
            ("裝修合約總額 HKD 300,000.00，訂金 HKD 50,000.00 已付款，尚欠尾款 HKD 250,000.00",
             5000000, "裝修", .home, .expense),
            // 已付訂金係舊數，今次入帳係尾款。
            ("裝修已付訂金 HKD 50,000.00，尾款 HKD 250,000.00 已付款",
             25000000, "裝修", .home, .expense),
            // 裝修貸款還款係家居支出，唔係信用卡還款轉賬。
            ("裝修貸款還款 HKD 5,000.00 已扣賬",
             500000, "裝修貸款還款", .home, .expense),
            ("Interior design HKD 30,000.00 paid, merchant: Design Studio",
             3000000, "Design Studio", .home, .expense),
            // 信用卡還款照舊轉賬，唔俾裝修字眼拗做支出
            // （裝修簽賬嗰筆已經入咗支出，唔好雙重計算）。
            ("信用卡還款 HKD 50,000.00 已扣賬，裝修訂金",
             5000000, "裝修訂金", .home, .transfer),
            // 裝修供應商收入照歸薪金。
            ("裝修工程收入 HKD 120,000.00 已入賬",
             12000000, "裝修工程", .salary, .income),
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

    // MARK: - 預算／報價／合約總額／未付／貸款批核／推廣：錢未郁唔入帳

    func testRenovationNoticesAndPromoIgnored() {
        let ignored = [
            "裝修預算 HKD 300,000.00",
            "裝修報價 HKD 300,000.00",
            "裝修合約總額 HKD 300,000.00",
            "裝修尾款 HKD 80,000.00 未付，請繳付",
            "裝修津貼預計發放 HKD 20,000.00",
            // 貸款批核／放款唔係收入亦唔係支出。
            "裝修貸款已批核 HKD 200,000.00",
            "裝修貸款已放款 HKD 200,000.00 已存入",
            // 真推廣照忽略，裝修字眼唔可以做免死金牌。
            "裝修優惠套餐 HKD 88,888.00，立即登記，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已付款嘅合約明細順帶提總額／尚欠尾款都照入，
        // 唔俾通知判斷吞咗，入帳訂金嗰筆。
        switch BankMessageParser.parse(
            "裝修合約總額 HKD 300,000.00，訂金 HKD 50,000.00 已付款，尚欠尾款 HKD 250,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 5000000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 匯入：裝修分類預設建議按性質分

    func testCSVRenovationCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,50000.00,HKD,50000.00,裝修,銀行,,,,,,,裝修訂金
        2026-12-02 12:00,expense,30000.00,HKD,30000.00,室內設計,銀行,,,,,,,室內設計費
        2026-12-03 12:00,expense,18000.00,HKD,18000.00,泥水,銀行,,,,,,,泥水費
        2026-12-04 12:00,expense,120000.00,HKD,120000.00,翻新,銀行,,,,,,,廚房翻新
        2026-12-05 12:00,expense,20000.00,HKD,20000.00,傢俬,銀行,,,,,,,訂造傢俬
        2026-12-06 12:00,expense,3800.00,HKD,3800.00,窗簾,銀行,,,,,,,窗簾
        2026-12-07 12:00,expense,6000.00,HKD,6000.00,建材,銀行,,,,,,,建材
        2026-12-08 12:00,income,20000.00,HKD,20000.00,裝修津貼,銀行,,,,,,,裝修津貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .home, .home, .home, .home,
            .shopping, .shopping, .shopping, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「裝修」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "裝修", icon: "🔨", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "裝修")
    }

    // MARK: - 統計：裝修開支跨分類、津貼收入分開計

    func testRenovationStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(5000000, "裝修訂金", .expense, .home),
            txn(2000000, "訂造傢俬", .expense, .shopping),
            txn(380000, "窗簾", .expense, .shopping),
            txn(2000000, "裝修津貼", .income, .salary),
            txn(5000000, "裝修訂金", .transfer, .home),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 2000000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 7380000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 5000000)
    }

    // MARK: - LocalAI：裝修開支／裝修津貼主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年裝修開支 73,800
    /// （1 月裝修訂金 50,000＋12 月訂造傢俬 20,000＋窗簾
    /// 3,800，待確認／未來日期／信用卡還款轉賬唔計入
    /// 今年）；今年裝修津貼 20,000（薪金唔計）。
    func testLocalAIRenovationTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "裝修訂金",
                    amountMinor: 5000000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 5), merchant: "訂造傢俬",
                    amountMinor: 2000000, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 6), merchant: "窗簾",
                    amountMinor: 380000, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 7), merchant: "泥水費",
                    amountMinor: 1800000, direction: .expense,
                    category: .home, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "裝修尾款",
                    amountMinor: 8000000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 8), merchant: "裝修訂金",
                    amountMinor: 5000000, direction: .transfer,
                    category: .home),
            seedTxn(date(2026, 1, 15), merchant: "裝修津貼",
                    amountMinor: 2000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年裝修開支幾多？")
        XCTAssertTrue(expense.contains("HKD 73,800.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        let income = answer("今年裝修津貼幾多？")
        XCTAssertTrue(income.contains("HKD 20,000.00") && income.contains("1 筆"),
                      "實際：\(income)")
        // GH346：月份主題總額同今年一樣唔計未來日期（GH343
        // 慈善／副業 pattern）——今個月只計訂造傢俬 20,000＋
        // 窗簾 3,800，12 月 20 日裝修尾款 80,000 未到唔計。
        let month = answer("今個月裝修開支幾多？")
        XCTAssertTrue(month.contains("HKD 23,800.00") && month.contains("2 筆"),
                      "實際：\(month)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年裝修開支幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年裝修津貼幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much renovation expenses this year?").contains("HKD 73,800.00"))
    }
}
