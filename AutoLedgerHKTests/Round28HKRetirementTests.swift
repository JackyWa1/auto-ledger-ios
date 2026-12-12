import XCTest
@testable import AutoLedgerHK

/// Round28：香港退休（退休金／長俸、香港年金派發、安老
/// 按揭月入、可扣稅自願性供款、退休儲蓄供款、年金／退休
/// 保險保費、強積金提取／整合、退休歡送宴／禮物）。
/// 分類慣例：唔開新分類，按性質分——退休金／長俸／年金
/// 派發歸薪金（跟津貼／生果金一致）、安老按揭月入同供款
/// 保費歸其他（跟強積金供款／稅務一致）、歡送宴歸社交
/// （跟婚宴一致）；強積金提取／整合係資產搬移當轉賬
/// （跟賣出投資本金一致），唔係收入。
/// 以前嘅缺口：「退休」全 repo 零命中——退休金簡寫變
/// 轉賬待確認、香港年金入賬跌做其他、年金保費俾保費判
/// 家居保險、安老按揭月入俾按揭判家居、強積金提取已
/// 入賬成筆當收入、退休預算／提取申請提早入帳。
final class Round28HKRetirementTests: XCTestCase {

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

    // MARK: - 退休收支按性質分類

    func testRetirementMerchantsByNature() {
        assertCategories([
            // 退休收入：薪金。
            ("退休金", .salary), ("長俸", .salary),
            ("公務員退休金", .salary), ("每月退休金", .salary),
            ("年金派發", .salary), ("每月年金", .salary),
            ("香港年金", .salary), ("年金", .salary),
            ("高齡津貼", .salary), ("長者生活津貼", .salary),
            // 安老按揭月入／供款保費／提取整合：其他。
            // 年金保費同年金派發分開判、退休金供款同退休金
            // 分開判。
            ("安老按揭月入", .other), ("年金保費", .other),
            ("香港年金保費", .other), ("退休保險", .other),
            ("可扣稅自願性供款", .other), ("自願性供款", .other),
            ("退休儲蓄供款", .other), ("退休金供款", .other),
            ("強積金提取", .other), ("強積金整合", .other),
            // 歡送宴／禮物：社交。
            ("退休歡送宴", .social), ("退休禮物", .social),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 退休雜誌唔係退休收入、退休課程係教育、安老
            // 按揭利息冇月入字眼照舊家居、強積金供款照舊
            // 其他、護老院照舊醫療（Round15／19）。
            ("退休雜誌", .other), ("退休課程", .education),
            ("安老按揭利息", .home), ("強積金供款", .other),
            ("護老院", .medical), ("惠康", .supermarket),
            ("誠品書店", .education),
        ])
        // 商戶名優先過全文：惠康買退休禮物照歸超市、誠品
        // 買退休書照歸教育（跟 Round18–27 慣例）；酒樓收
        // 歡送宴、保險公司收年金保費唔喺零售名單，按性質分。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "退休禮物 HKD 2,000.00 已付款，商戶：惠康"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "退休書 HKD 200.00 已付款，商戶：誠品書店"),
            .education)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "酒樓", message: "退休歡送宴 HKD 8,000.00 已付款，商戶：酒樓"),
            .social)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "保險公司", message: "年金保費 HKD 100,000.00 已扣賬，商戶：保險公司"),
            .other)
        // 退休規劃顧問收入係自由工作收入，唔係退休開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "退休規劃顧問費收入",
                message: "退休規劃顧問費收入 HKD 20,000.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("退休金 HKD 15,000.00 已入賬", .salary),
            ("年金保費 HKD 100,000.00 已扣賬", .other),
            ("安老按揭月入 HKD 10,000.00 已入賬", .other),
            ("退休歡送宴 HKD 8,000.00 已付款", .social),
            ("強積金提取 HKD 500,000.00 已入賬", .other),
            ("自願性供款 HKD 3,000.00 已扣賬", .other),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 供款保費／歡送宴係支出商戶；退休收入／提取唔係。
        for merchant in ["年金保費", "自願性供款", "退休歡送宴", "退休禮物"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for merchant in ["退休金", "長俸", "香港年金", "強積金提取",
                         "安老按揭月入", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("退休金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("長俸"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("年金派發"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("安老按揭月入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("年金保費退款"))
        // 裸年金保費／自願性供款／強積金提取／歡送宴唔係
        // 收入，捷徑 fallback 唔可以當收入。
        for title in ["年金保費", "自願性供款", "強積金提取", "退休歡送宴"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 年金保費／歡送宴轉賬成功係俾外人，唔係強轉賬
        // 字眼；強積金提取／整合係自己戶口搬移，係；
        // 信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("年金保費 HKD 100,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("退休歡送宴 HKD 8,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("強積金提取 HKD 500,000.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("強積金整合 HKD 200,000.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("信用卡還款 HKD 5,000.00"))
        // 提取／整合填轉賬戶口對，退休收支唔填目的地。
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "強積金提取", message: "強積金提取 HKD 500,000.00 已入賬")?.source,
            "強積金戶口")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "強積金提取", message: "強積金提取 HKD 500,000.00 已入賬")?.destination,
            "銀行")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "公積金提取", message: "公積金提取 HKD 300,000.00 已入賬")?.source,
            "公積金戶口")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "強積金整合", message: "強積金整合 HKD 200,000.00 已完成")?.destination,
            "強積金戶口")
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "退休金", message: "退休金 HKD 15,000.00 已入賬"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "年金保費", message: "年金保費 HKD 100,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseRetirementEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 退休金／長俸／年金簡寫冇方向詞都係薪金收入。
            ("退休金 HKD 15,000.00",
             1500000, "退休金", .salary, .income),
            ("長俸 HKD 20,000.00 已入賬",
             2000000, "長俸", .salary, .income),
            ("香港年金 HKD 5,000.00 已入賬",
             500000, "香港年金", .salary, .income),
            ("每月年金 HKD 5,000.00",
             500000, "每月年金", .salary, .income),
            ("高齡津貼 HKD 1,640.00",
             164000, "高齡津貼", .salary, .income),
            // 安老按揭月入係其他收入，唔俾按揭判家居。
            ("安老按揭月入 HKD 10,000.00 已入賬",
             1000000, "安老按揭月入", .other, .income),
            // 年金保費轉賬成功係俾外人嘅支出，唔係轉賬，
            // 亦唔俾保費判家居保險。
            ("年金保費 HKD 1,000,000.00 轉賬成功",
             100000000, "年金保費", .other, .expense),
            ("香港年金保費 HKD 500,000.00 已扣賬",
             50000000, "香港年金保費", .other, .expense),
            // 自願性供款冇受託人名都抽到商戶、當支出。
            ("可扣稅自願性供款 HKD 60,000.00 已扣賬",
             6000000, "可扣稅自願性供款", .other, .expense),
            ("自願性供款 HKD 3,000.00",
             300000, "自願性供款", .other, .expense),
            ("退休儲蓄供款 HKD 5,000.00 轉賬成功",
             500000, "退休儲蓄供款", .other, .expense),
            // 強積金提取／整合係資產搬移當轉賬，已入賬都
            // 唔係收入。
            ("強積金提取 HKD 500,000.00 已入賬",
             50000000, "強積金提取", .other, .transfer),
            ("強積金分期提取 HKD 50,000.00 已入賬",
             5000000, "強積金分期提取", .other, .transfer),
            ("強積金整合 HKD 200,000.00 已完成",
             20000000, "強積金整合", .other, .transfer),
            // 歡送宴歸社交，唔俾酒樓商戶名判餐飲。
            ("退休歡送宴 HKD 8,000.00 已付款，商戶：酒樓",
             800000, "酒樓", .social, .expense),
            ("退休禮物 HKD 2,000.00 轉賬成功",
             200000, "退休禮物", .social, .expense),
            // 保費退款係收入，跟返其他分類唔變薪金。
            ("年金保費退款 HKD 10,000.00 已入賬",
             1000000, "年金保費", .other, .income),
            // 退休金明細應付／扣除／實收揀實收。
            ("退休金明細：應付 HKD 15,500.00，扣除醫療保險 HKD 500.00，實收 HKD 15,000.00 已入賬",
             1500000, "退休金", .salary, .income),
            // 提取明細累算權益／提取金額／剩餘結餘揀提取金額。
            ("強積金提取明細：累算權益 HKD 520,000.00，提取金額 HKD 500,000.00 已入賬，剩餘結餘 HKD 20,000.00",
             50000000, "強積金提取", .other, .transfer),
            // 年金明細保費總額／每月年金揀每月年金。
            ("年金明細：保費總額 HKD 1,000,000.00，每月年金 HKD 5,000.00 已入賬",
             500000, "年金", .salary, .income),
            // 信用卡還款照舊轉賬，唔俾退休金字眼拗做收入。
            ("信用卡還款 HKD 5,000.00 已扣賬，退休金",
             500000, "退休金", .salary, .transfer),
            ("Pension HKD 15,000.00 credited, merchant: Pension Fund",
             1500000, "Pension Fund", .salary, .income),
            // 裸退休儲蓄轉賬係自己戶口搬移，照舊轉賬其他。
            ("退休儲蓄 HKD 10,000.00 轉賬成功",
             1000000, "未知商戶", .other, .transfer),
            // 強積金基金轉換／供款照舊 Round15 行為。
            ("強積金基金轉換 HKD 50,000.00 已完成",
             5000000, "未知商戶", .other, .transfer),
            ("強積金供款 HKD 1,500.00 已扣賬，商戶：宏利強積金",
             150000, "宏利強積金", .other, .expense),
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

    // MARK: - 預算／報價／申請審批／預計發放／推廣：錢未郁唔入帳

    func testRetirementNoticesAndPromoIgnored() {
        let ignored = [
            "退休預算 HKD 3,000,000.00",
            "退休儲蓄目標 HKD 3,000,000.00",
            "年金計劃報價 HKD 1,000,000.00",
            "退休金預計發放 HKD 15,000.00",
            "年金派發預計發放 HKD 5,000.00",
            "強積金提取申請 HKD 500,000.00 審批中",
            "年金保費 HKD 100,000.00 未付，請繳付",
            // 安老按揭批核唔係收入（跟按揭批核一致）。
            "安老按揭貸款已批核 HKD 2,000,000.00",
            // 累算權益快照唔係交易。
            "強積金累算權益 HKD 800,000.00",
            // 真推廣照忽略，退休年金字眼唔可以做免死金牌。
            "退休年金優惠套餐 HKD 1,000,000.00，立即登記，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已入賬嘅退休金順帶提下月預計發放都照入，
        // 唔俾通知判斷吞咗。
        switch BankMessageParser.parse(
            "退休金 HKD 15,000.00 已入賬，下月預計發放 HKD 15,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1500000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.category, .salary)
        }
    }

    // MARK: - CSV 匯入：退休分類預設建議按性質分

    func testCSVRetirementCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,income,15000.00,HKD,15000.00,退休金,銀行,,,,,,,退休金
        2026-12-02 12:00,income,20000.00,HKD,20000.00,長俸,銀行,,,,,,,長俸
        2026-12-03 12:00,income,5000.00,HKD,5000.00,年金,銀行,,,,,,,香港年金
        2026-12-04 12:00,income,1640.00,HKD,1640.00,高齡津貼,銀行,,,,,,,高齡津貼
        2026-12-05 12:00,expense,60000.00,HKD,60000.00,自願性供款,銀行,,,,,,,可扣稅自願性供款
        2026-12-06 12:00,expense,100000.00,HKD,100000.00,年金保費,銀行,,,,,,,年金保費
        2026-12-07 12:00,income,10000.00,HKD,10000.00,安老按揭,銀行,,,,,,,安老按揭月入
        2026-12-08 12:00,expense,8000.00,HKD,8000.00,退休歡送,銀行,,,,,,,退休歡送宴
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .salary, .salary, .salary, .salary,
            .other, .other, .other, .social
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「退休金」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "退休金", icon: "🧓", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "退休金")
    }

    // MARK: - 統計：退休收入跨分類、提取轉賬唔計收支

    func testRetirementStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(1500000, "退休金", .income, .salary),
            txn(500000, "香港年金", .income, .salary),
            txn(1000000, "安老按揭月入", .income, .other),
            txn(300000, "自願性供款", .expense, .other),
            txn(800000, "退休歡送宴", .expense, .social),
            txn(50000000, "強積金提取", .transfer, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 3000000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 1100000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .social)
        XCTAssertEqual(categories.first?.total, 800000)
    }

    // MARK: - LocalAI：退休收入／供款／提取主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年退休收入 30,000
    /// （1 月退休金 15,000＋12 月香港年金 5,000＋安老按揭
    /// 月入 10,000，待確認／未來日期／正職薪金唔計）；
    /// 今年退休儲蓄供款 63,000（可扣稅自願性供款 60,000＋
    /// 自願性供款 3,000，強積金供款唔計）；今年強積金提取
    /// 500,000（轉賬主題，唔計入退休收入）。
    func testLocalAIRetirementTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "退休金",
                    amountMinor: 1500000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 5), merchant: "香港年金",
                    amountMinor: 500000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 6), merchant: "安老按揭月入",
                    amountMinor: 1000000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "退休金",
                    amountMinor: 1500000, direction: .income,
                    category: .salary, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "退休金",
                    amountMinor: 1500000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 1, 15), merchant: "可扣稅自願性供款",
                    amountMinor: 6000000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "自願性供款",
                    amountMinor: 300000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 4), merchant: "宏利強積金",
                    amountMinor: 150000, direction: .expense,
                    category: .other, note: "供款"),
            seedTxn(date(2026, 12, 9), merchant: "強積金提取",
                    amountMinor: 50000000, direction: .transfer,
                    category: .other),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let income = answer("今年退休收入幾多？")
        XCTAssertTrue(income.contains("HKD 30,000.00") && income.contains("3 筆"),
                      "實際：\(income)")
        let expense = answer("今年可扣稅自願性供款幾多？")
        XCTAssertTrue(expense.contains("HKD 63,000.00") && expense.contains("2 筆"),
                      "實際：\(expense)")
        let withdrawal = answer("今年強積金提取幾多？")
        XCTAssertTrue(withdrawal.contains("HKD 500,000.00")
                      && withdrawal.contains("1 筆"),
                      "實際：\(withdrawal)")
        XCTAssertTrue(answer("今個月強積金提取幾多？").contains("HKD 500,000.00"))
        // 強積金供款主題照舊，唔俾提取／供款主題搶走。
        XCTAssertTrue(answer("今年強積金供款幾多？").contains("HKD 1,500.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年退休收入幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年強積金提取幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much pension income this year?").contains("HKD 30,000.00"))
    }
}
