import XCTest
@testable import AutoLedgerHK

/// Round26：香港育兒開支（奶粉尿片、產檢分娩兒科、託嬰
/// 育嬰、陪月月子、滿月百日宴、嬰兒車安全座椅、童裝、
/// 出生登記、生育津貼）。
/// 分類慣例：唔開新分類，按性質分——消耗品歸超市（跟
/// Round17–19 奶粉尿片一致）、產檢兒科歸醫療、託嬰歸
/// 教育（跟托兒幼稚園一致）、陪月月子歸家居水電（跟
/// 家傭一致）、滿月百日宴歸社交（跟滿月酒一致）、用品
/// 歸購物、童裝歸服飾、生育津貼歸薪金。
/// 以前嘅缺口：嬰兒用品／產檢／託嬰／陪月／百日宴全部
/// 跌做其他、陪月託嬰轉賬成功判做自己戶口轉賬、生育
/// 津貼獎勵金冇方向詞變轉賬待確認、出生登記費簡寫俾
/// 推廣判斷吞咗、貓奶粉簡寫抽商戶抽走「貓」字變超市；
/// 月子中心明細揀總額／尚欠尾款唔揀實際俾咗嘅訂金；
/// 育兒預算／報價／未付託嬰費／津貼預計發放提早入帳，
/// 真俾錢／真入賬再入一次雙重計算。
final class Round26HKBabyExpensesTests: XCTestCase {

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

    // MARK: - 育兒開支按性質分類

    func testBabyMerchantsByNature() {
        assertCategories([
            // 消耗品：超市。
            ("奶粉", .supermarket), ("尿片", .supermarket),
            ("尿褲", .supermarket), ("嬰兒用品", .supermarket),
            ("母嬰用品", .supermarket), ("嬰兒食品", .supermarket),
            ("奶樽", .supermarket),
            // 產檢分娩兒科：醫療。
            ("產檢", .medical), ("婦產科", .medical),
            ("母嬰健康院", .medical), ("嬰兒疫苗", .medical),
            ("分娩費", .medical), ("嬰兒醫療保險", .medical),
            // 託嬰育嬰：教育。
            ("託嬰費", .education), ("育嬰園", .education),
            ("幼兒中心", .education), ("playgroup", .education),
            // 陪月月子：家居水電。
            ("陪月費", .home), ("月子中心", .home),
            ("月子餐", .home),
            // 滿月百日宴：社交。
            ("百日宴", .social), ("滿月酒", .social),
            // 用品：購物；童裝：服飾。
            ("嬰兒車", .shopping), ("安全座椅", .shopping),
            ("Mothercare", .shopping), ("荷花親子", .shopping),
            ("嬰兒用品店", .shopping), ("童裝", .clothing),
            // 生育津貼：薪金；出生登記：其他。
            ("生育津貼", .salary), ("新生嬰兒獎勵金", .salary),
            ("出生登記費", .other),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 貓奶粉係寵物、成人尿片營養奶粉係長者醫療，
            // 唔俾育兒表搶走。
            ("貓奶粉", .misc), ("成人尿片", .medical),
            ("營養奶粉", .medical),
            ("美容院", .beauty), ("惠康", .supermarket),
            ("誠品書店", .education), ("玩具反斗城", .shopping),
        ])
        // 酒樓收百日宴歸社交唔歸餐飲，保險公司收嬰兒醫療
        // 保險歸醫療唔歸家居一般保險。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "美心皇宮",
                message: "百日宴 HKD 30,000.00 已付款，商戶：美心皇宮"),
            .social)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "安盛保險",
                message: "嬰兒醫療保險 HKD 6,000.00 已繳付，商戶：安盛保險"),
            .medical)
        // 商戶名優先過全文：惠康買嬰兒車都係超市，萬寧買
        // 尿片都係購物，誠品買育兒書都係教育（跟
        // Round18–25 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "嬰兒車 HKD 3,999.00 已付款，商戶：惠康"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "萬寧", message: "尿片 HKD 90.00 已付款，商戶：萬寧"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "育兒書 HKD 200.00 已付款，商戶：誠品書店"),
            .education)
        // 陪月／託嬰供應商收入係自由工作收入，唔係育兒開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "陪月服務收入",
                message: "陪月服務收入 HKD 25,000.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("產檢 HKD 1,200.00 已付款", .medical),
            ("陪月費 HKD 25,000.00 轉賬成功", .home),
            ("託嬰費 HKD 8,000.00 已繳付", .education),
            ("百日宴 HKD 30,000.00 已付款", .social),
            ("嬰兒車 HKD 3,999.00 已付款", .shopping),
            ("奶粉 HKD 1,800.00 已付款", .supermarket),
            ("貓奶粉 HKD 120.00 已付款", .misc),
            ("成人尿片 HKD 180.00 已付款", .medical),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 育兒開支係支出商戶；生育津貼唔係。
        for merchant in ["陪月費", "託嬰費", "產檢", "奶粉"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for merchant in ["生育津貼", "新生嬰兒獎勵金", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("生育津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("新生嬰兒獎勵金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("陪月費退款"))
        // 裸陪月費／託嬰費／奶粉／產檢唔係收入，捷徑
        // fallback 唔可以當收入。
        for title in ["陪月費", "託嬰費", "奶粉", "產檢"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 陪月／託嬰轉賬成功係俾外人，唔係強轉賬字眼；
        // 信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("陪月費 HKD 25,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("託嬰費 HKD 8,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("信用卡還款 HKD 3,999.00"))
        // 育兒收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "陪月費", message: "陪月費 HKD 25,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "生育津貼", message: "生育津貼 HKD 20,000.00"))
    }

    // MARK: - parse() 端到端

    func testParseBabyEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 陪月轉賬成功係俾外人嘅支出，唔係轉賬。
            ("陪月費 HKD 25,000.00 轉賬成功",
             2500000, "陪月費", .home, .expense),
            // 簡寫冇方向詞都係支出，唔變轉賬待確認。
            ("託嬰費 HKD 8,000.00",
             800000, "託嬰費", .education, .expense),
            ("產檢 HKD 1,200.00 已付款，商戶：婦產科診所",
             120000, "婦產科診所", .medical, .expense),
            ("分娩費 HKD 80,000.00 已付款，商戶：仁安醫院",
             8000000, "仁安醫院", .medical, .expense),
            // 酒樓收百日宴係社交支出，唔係餐飲。
            ("百日宴 HKD 30,000.00 已付款，商戶：美心皇宮",
             3000000, "美心皇宮", .social, .expense),
            // 保險公司收嬰兒醫療保險係醫療，唔係家居保險。
            ("嬰兒醫療保險 HKD 6,000.00 已繳付，商戶：安盛保險",
             600000, "安盛保險", .medical, .expense),
            ("奶粉訂購 HKD 1,800.00",
             180000, "奶粉", .supermarket, .expense),
            ("嬰兒用品 HKD 680.00",
             68000, "嬰兒用品", .supermarket, .expense),
            ("嬰兒車 HKD 3,999.00 已付款，商戶：荷花親子",
             399900, "荷花親子", .shopping, .expense),
            ("童裝 HKD 299.00 已付款",
             29900, "童裝", .clothing, .expense),
            // 生育津貼／獎勵金簡寫都係薪金收入。
            ("生育津貼 HKD 20,000.00",
             2000000, "生育津貼", .salary, .income),
            ("新生嬰兒獎勵金 HKD 20,000.00 已入賬",
             2000000, "新生嬰兒獎勵金", .salary, .income),
            // 月子中心訂金唔俾訂金自由工作字眼判雜費／薪金。
            ("月子中心訂金 HKD 20,000.00 已付款",
             2000000, "月子中心", .home, .expense),
            ("月子中心訂金退款 HKD 20,000.00 已入賬",
             2000000, "月子中心", .home, .income),
            // 明細總額／訂金／尚欠尾款揀訂金。
            ("月子中心總額 HKD 80,000.00，訂金 HKD 20,000.00 已付款，尚欠尾款 HKD 60,000.00",
             2000000, "月子中心", .home, .expense),
            // 託嬰按金＋每月託嬰費揀實際俾咗嘅按金。
            ("託嬰按金 HKD 5,000.00 已付款，每月託嬰費 HKD 8,000.00",
             500000, "託嬰", .education, .expense),
            // 出生登記費簡寫唔俾推廣判斷吞咗。
            ("出生登記費 HKD 140.00",
             14000, "出生登記費", .other, .expense),
            ("Prenatal checkup HKD 1,200.00 paid, merchant: City Clinic",
             120000, "City Clinic", .medical, .expense),
            // 商戶名優先：惠康買嬰兒車照歸超市，萬寧買尿片
            // 照歸購物。
            ("嬰兒車 HKD 3,999.00 已付款，商戶：惠康",
             399900, "惠康", .supermarket, .expense),
            ("尿片 HKD 90.00 已付款，商戶：萬寧",
             9000, "萬寧", .shopping, .expense),
            // 陪月供應商收入照歸薪金。
            ("陪月服務收入 HKD 25,000.00 已入賬",
             2500000, "陪月", .salary, .income),
            // 信用卡還款照舊轉賬，唔俾育兒字眼拗做支出
            // （嬰兒車簽賬嗰筆已經入咗支出，唔好雙重計算）。
            ("信用卡還款 HKD 3,999.00 已扣賬，嬰兒車",
             399900, "嬰兒車", .shopping, .transfer),
            // 貓奶粉係寵物雜費、成人尿片係長者醫療，唔俾
            // 育兒表搶走。
            ("貓奶粉 HKD 120.00 已付款",
             12000, "貓奶粉", .misc, .expense),
            ("成人尿片 HKD 180.00 已付款",
             18000, "成人尿片", .medical, .expense),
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

    // MARK: - 預算／報價／未付／津貼預計發放／推廣：錢未郁唔入帳

    func testBabyNoticesAndPromoIgnored() {
        let ignored = [
            "託嬰預算 HKD 96,000.00",
            "月子中心報價 HKD 80,000.00",
            "陪月報價 HKD 25,000.00",
            "託嬰費 HKD 8,000.00 未付，請繳付",
            "生育津貼預計發放 HKD 20,000.00",
            // 真推廣照忽略，育兒字眼唔可以做免死金牌。
            "嬰兒用品優惠套餐 HKD 888.00，立即登記，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已付款嘅託嬰明細順帶提每月費都照入，唔俾通知
        // 判斷吞咗。
        switch BankMessageParser.parse(
            "託嬰按金 HKD 5,000.00 已付款，每月託嬰費 HKD 8,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .education)
        }
    }

    // MARK: - CSV 匯入：育兒分類預設建議按性質分

    func testCSVBabyCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,1800.00,HKD,1800.00,育兒,銀行,,,,,,,奶粉
        2026-12-02 12:00,expense,1800.00,HKD,1800.00,奶粉,銀行,,,,,,,奶粉
        2026-12-03 12:00,expense,1200.00,HKD,1200.00,產檢,銀行,,,,,,,產檢
        2026-12-04 12:00,expense,8000.00,HKD,8000.00,託嬰,銀行,,,,,,,託嬰費
        2026-12-05 12:00,expense,25000.00,HKD,25000.00,陪月,銀行,,,,,,,陪月費
        2026-12-06 12:00,expense,30000.00,HKD,30000.00,百日宴,銀行,,,,,,,百日宴
        2026-12-07 12:00,expense,3999.00,HKD,3999.00,嬰兒車,銀行,,,,,,,嬰兒車
        2026-12-08 12:00,income,20000.00,HKD,20000.00,生育津貼,銀行,,,,,,,生育津貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .supermarket, .supermarket, .medical, .education,
            .home, .social, .shopping, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「育兒」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "育兒", icon: "👶", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "育兒")
    }

    // MARK: - 統計：育兒開支跨分類、津貼收入分開計

    func testBabyStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(180000, "奶粉", .expense, .supermarket),
            txn(800000, "託嬰費", .expense, .education),
            txn(2500000, "陪月費", .expense, .home),
            txn(2000000, "生育津貼", .income, .salary),
            txn(399900, "嬰兒車", .transfer, .shopping),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 2000000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 3480000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 2500000)
    }

    // MARK: - LocalAI：育兒開支／生育津貼主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年育兒開支 34,800
    /// （1 月奶粉 1,800＋12 月託嬰費 8,000＋陪月費 25,000，
    /// 待確認／未來日期／信用卡還款轉賬唔計入今年）；
    /// 今年生育津貼 20,000（薪金唔計）。
    func testLocalAIBabyTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "奶粉",
                    amountMinor: 180000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 5), merchant: "託嬰費",
                    amountMinor: 800000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 6), merchant: "陪月費",
                    amountMinor: 2500000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 7), merchant: "嬰兒車",
                    amountMinor: 399900, direction: .expense,
                    category: .shopping, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "百日宴",
                    amountMinor: 3000000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 8), merchant: "嬰兒車",
                    amountMinor: 399900, direction: .transfer,
                    category: .shopping),
            seedTxn(date(2026, 1, 15), merchant: "生育津貼",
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
        let expense = answer("今年育兒開支幾多？")
        XCTAssertTrue(expense.contains("HKD 34,800.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        let income = answer("今年生育津貼幾多？")
        XCTAssertTrue(income.contains("HKD 20,000.00") && income.contains("1 筆"),
                      "實際：\(income)")
        // GH346：月份主題總額同今年一樣唔計未來日期（GH343
        // 慈善／副業 pattern）——今個月只計託嬰費 8,000＋
        // 陪月費 25,000，12 月 20 日百日宴 30,000 未到唔計。
        let month = answer("今個月育兒開支幾多？")
        XCTAssertTrue(month.contains("HKD 33,000.00") && month.contains("2 筆"),
                      "實際：\(month)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年育兒開支幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年生育津貼幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much baby expenses this year?").contains("HKD 34,800.00"))
    }
}
