import XCTest
@testable import AutoLedgerHK

/// Round56：香港租屋交租深挖（唔重複 Round23 業
/// 主供樓收租／Round33 搬屋按金迷你倉嗰套：租金
/// 交租房租月租泛稱、公屋劏房套房唐樓村屋住宅類
/// 型、合租分租、租金連管理費、預繳續租、寫字樓
/// 商用租金、租金退款收租出租收入、租金津貼）。
/// 分類按性質分，唔開新分類——住宅租金一律家居水
/// 電、商用租金雜費、退款收租跟返家居、津貼薪
/// 金；供樓按揭管理費差餉家居、迷你倉按金家居、
/// 車位租車交通、學生宿舍教育、場地租用娛樂、商
/// 舖餐廳酒店租金雜費、檔租工作室雜費、惠康裸名
/// 照舊跟商戶。以前裸租金／交租／公屋租金冇商戶
/// 抽取＋轉賬待確認、租金轉賬成功變自己戶口轉
/// 賬、租金預算欠租加租通知未付款提早入帳雙重計
/// 算、今年租金／公屋租金問法 LocalAI 認唔到主
/// 題。
final class Round56HKRentTests: XCTestCase {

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

    // MARK: - 住宅租金家居、商用雜費、退款收租家居、津貼薪金

    func testRentCategoriesByNature() {
        assertCategories([
            // 泛稱／住宅類型／合租分租／預繳續租：家居。
            ("租金開支", .home),
            ("租金支出", .home),
            ("租金費用", .home),
            ("交租", .home),
            ("房租", .home),
            ("月租", .home),
            ("租金", .home),
            ("租屋", .home),
            ("租樓", .home),
            ("住宅租金", .home),
            ("公屋租金", .home),
            ("簡約公屋租金", .home),
            ("過渡性房屋租金", .home),
            ("房委會租金", .home),
            ("劏房租金", .home),
            ("套房租金", .home),
            ("唐樓租金", .home),
            ("村屋租金", .home),
            ("合租租金", .home),
            ("分租租金", .home),
            ("每月租金", .home),
            ("預繳租金", .home),
            ("續租費", .home),
            ("租金連管理費", .home),
            // 商用租金：雜費。
            ("寫字樓租金", .misc),
            ("辦公室租金", .misc),
            ("商用租金", .misc),
            ("舖位租金", .misc),
            ("地舖租金", .misc),
            ("工廈租金", .misc),
            ("廠房租金", .misc),
            ("倉庫租金", .misc),
            // 退款／收租／出租收入跟返家居。
            ("租金退款", .home),
            ("租金退回", .home),
            ("租金回贈", .home),
            ("房租退款", .home),
            ("收租", .home),
            ("租金收入", .home),
            ("租客租金", .home),
            ("出租收入", .home),
            ("物業出租收入", .home),
            // 津貼／代理工資係收入，歸薪金。
            ("租金津貼", .salary),
            ("租金補貼", .salary),
            ("租屋津貼", .salary),
            ("房屋津貼", .salary),
            ("住屋津貼", .salary),
            ("租金援助", .salary),
            ("地產代理工資", .salary),
            ("物業管理工資", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 供樓按揭管理費差餉地租家居、迷你倉按金
            // 地產佣金家居、車位租車交通、學生宿舍教
            // 育、場地租用娛樂、商舖餐廳酒店訂閱平台
            // 租金雜費、工作室檔租雜費、惠康超市、陳
            // 大文其他、信用卡還款其他，全部唔俾租金
            // 搶走。
            ("供樓", .home),
            ("按揭", .home),
            ("管理費", .home),
            ("差餉", .home),
            ("地租", .home),
            ("迷你倉租金", .home),
            ("租金按金", .home),
            ("地產佣金", .home),
            ("月租車位", .transport),
            ("車位租金", .transport),
            ("租車", .transport),
            ("學生宿舍", .education),
            ("場地租用費", .entertainment),
            ("商舖租金", .misc),
            ("餐廳租金", .misc),
            ("酒店租金", .misc),
            ("訂閱平台租金", .misc),
            ("工作室租金", .misc),
            ("檔租", .misc),
            ("惠康", .supermarket),
            ("陳大文", .other),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買租屋用品照歸超
        // 市、崇光買租屋禮品照歸購物。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買租屋用品 HKD 88.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "崇光",
                message: "崇光買租屋禮品 HKD 388.00 已付款"),
            .shopping)
        // 業主收入分類照跟性質：租金已入賬歸家
        // 居，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "租金", message: "租金 HKD 15,000.00 已入賬"),
            .home)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("租金 HKD 15,000.00 已扣賬", .home),
            ("交租 HKD 15,000.00 已扣賬", .home),
            ("公屋租金 HKD 2,500.00 已扣賬", .home),
            ("租金退款 HKD 3,000.00 已入賬", .home),
            ("租金津貼 HKD 5,000.00 已入賬", .salary),
            ("寫字樓租金 HKD 30,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["租金", "交租", "公屋租金", "劏房租金"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["租金退款", "收租", "租金津貼", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 業主收入守衛：租金已入賬／存入／到帳／轉
        // 入唔係支出商戶，捷徑 fallback 唔可以當支
        // 出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "租金" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("租金" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("租金退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("租金津貼"))
        for title in ["租金", "交租"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 交租轉賬成功係俾業主，唔係強轉賬字眼；信
        // 用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "交租 HKD 15,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "租金",
            message: "租金 HKD 15,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "租金退款",
            message: "租金退款 HKD 3,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseRentEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("租金 HKD 15,000.00 已扣賬",
             1500000, "租金", .home, .expense),
            // 裸租金開支簡寫預設支出，唔係轉賬待確認。
            ("租金開支 HKD 15,000.00",
             1500000, "租金開支", .home, .expense),
            // 交租轉賬成功係俾業主，唔係自己戶口轉賬。
            ("交租 HKD 15,000.00 轉賬成功",
             1500000, "交租", .home, .expense),
            ("公屋租金 HKD 2,500.00 已扣賬",
             250000, "公屋租金", .home, .expense),
            ("劏房租金 HKD 6,000.00 已付款",
             600000, "劏房租金", .home, .expense),
            ("租金連管理費 HKD 16,500.00 已扣賬",
             1650000, "租金連管理費", .home, .expense),
            ("預繳租金 HKD 30,000.00 已付款",
             3000000, "預繳租金", .home, .expense),
            // 租屋登記簡寫入面嘅「登記」唔係推廣。
            ("租屋登記 HKD 500.00",
             50000, "租屋登記", .home, .expense),
            ("AlipayHK\n付款成功\n商戶：租金\n金額：HK$15,000.00",
             1500000, "租金", .home, .expense),
            // 租金退款係收入，跟返家居分類。
            ("租金退款 HKD 3,000.00 已入賬",
             300000, "租金退款", .home, .income),
            ("租金退款 HKD 3,000.00",
             300000, "租金退款", .home, .income),
            ("收租 HKD 12,000.00 已入賬",
             1200000, "收租", .home, .income),
            // 租金津貼係收入，唔係租金支出。
            ("租金津貼 HKD 5,000.00 已入賬",
             500000, "租金津貼", .salary, .income),
            // 業主收到租金入賬係供應商收入。
            ("租金 HKD 15,000.00 已入賬",
             1500000, "租金", .home, .income),
            // 商用租金雜費。
            ("寫字樓租金 HKD 30,000.00 已付款",
             3000000, "寫字樓租金", .misc, .expense),
            // 轉賬俾業主個人、備註裸租金照舊轉賬＋家
            // 居（HKOvernight／Round12 既有規格）。
            ("轉賬成功 HKD 8,500.00，收款人：陳大文，備註：租金",
             850000, "陳大文", .home, .transfer),
            // 積分兌換租金照舊轉賬＋其他，唔俾租金搶
            // 做家居支出（跟 Round55 訂閱規格）。
            ("以積分兌換 HKD 100.00 租金",
             10000, "租金", .other, .transfer),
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

    // MARK: - 預算／欠租／加租通知／未付款：錢未郁唔入帳

    func testRentNoticesAndPromoIgnored() {
        let ignored = [
            "租金預算 HKD 15,000.00",
            "預計租金 HKD 15,000.00",
            "累計租金開支 HKD 180,000.00",
            "租金未付 HKD 15,000.00",
            "未付租金 HKD 15,000.00",
            "欠租 HKD 15,000.00",
            "租金待繳 HKD 15,000.00",
            "加租通知 HKD 1,000.00",
            "續租通知 HKD 15,000.00",
            "租約到期 HKD 15,000.00",
            "免租期 HKD 15,000.00",
            "租金津貼待領 HKD 5,000.00",
            "租金退款申請中 HKD 3,000.00",
            "租金付款失敗：租金 HKD 15,000.00 未能扣賬",
            // 真推廣照忽略，租屋字眼唔可以做免死金牌。
            "租屋優惠 HKD 15,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬租金同租金預算，入帳租金
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "租金 HKD 15,000.00 已扣賬，租金預算 HKD 18,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1500000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "租金")
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 匯入：租金分類預設建議按性質分

    func testCSVRentCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,15000.00,HKD,15000.00,租金開支,銀行,,,,,,,租金開支
        2026-09-02 12:00,expense,15000.00,HKD,15000.00,交租,銀行,,,,,,,交租
        2026-09-03 12:00,expense,2500.00,HKD,2500.00,公屋租金,銀行,,,,,,,公屋租金
        2026-09-04 12:00,expense,6000.00,HKD,6000.00,劏房租金,銀行,,,,,,,劏房租金
        2026-09-05 12:00,income,3000.00,HKD,3000.00,租金退款,銀行,,,,,,,租金退款
        2026-09-06 12:00,expense,30000.00,HKD,30000.00,寫字樓租金,銀行,,,,,,,寫字樓租金
        2026-09-07 12:00,income,5000.00,HKD,5000.00,租金津貼,銀行,,,,,,,租金津貼
        2026-09-08 12:00,income,12000.00,HKD,12000.00,收租,銀行,,,,,,,收租
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .home, .home, .home, .home,
            .home, .misc, .salary, .home
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「租金開支」分類：照用自訂，
        // 唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "租金開支", icon: "🏠", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "租金開支")
    }

    // MARK: - 統計：租金支出、租金退款收入、津貼唔計支出

    func testRentStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(1500000, "租金", .expense, .home),
            txn(250000, "公屋租金", .expense, .home),
            txn(6800, "太興", .expense, .dining),
            txn(300000, "租金退款", .income, .home),
            txn(500000, "租金津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 800000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 1756800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 1750000)
    }

    // MARK: - LocalAI：租金開支／租金退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年租金
    /// 開支 73,000（1 月租金開支 12,000＋12 月租
    /// 金 15,000＋交租 15,000＋公屋租金 2,500＋
    /// 劏房租金 6,000＋合租租金 7,500＋每月租金
    /// 15,000，待確認／未來日期唔計）；今年租金退
    /// 款收租 15,000、租金津貼 5,000。太興餐飲同
    /// 社交津貼（薪金）唔計入租金主題。
    func testLocalAIRentTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "租金開支",
                    amountMinor: 1200000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 5), merchant: "租金",
                    amountMinor: 1500000, direction: .expense,
                    category: .home, note: "公屋租金"),
            seedTxn(date(2026, 12, 6), merchant: "交租",
                    amountMinor: 1500000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 7), merchant: "公屋租金",
                    amountMinor: 250000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 8), merchant: "劏房租金",
                    amountMinor: 600000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 9), merchant: "合租租金",
                    amountMinor: 750000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 10), merchant: "每月租金",
                    amountMinor: 1500000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 11), merchant: "租金退款",
                    amountMinor: 300000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 12), merchant: "收租",
                    amountMinor: 1200000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 12), merchant: "租金津貼",
                    amountMinor: 500000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 12), merchant: "租金",
                    amountMinor: 9999900, direction: .expense,
                    category: .home, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "交租",
                    amountMinor: 9999900, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "社交津貼",
                    amountMinor: 10000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 今年租金 12,000＋15,000＋15,000＋2,500＋
        // 6,000＋7,500＋15,000＝73,000，7 筆。
        let expense = answer("今年租金開支幾多？")
        XCTAssertTrue(expense.contains("HKD 73,000.00") && expense.contains("7 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月交租幾多？").contains("HKD 61,000.00"))
        // 明講種類只計嗰種，唔俾全部租金總額答非所
        // 問。公屋窄關鍵字包備註公屋租金嗰筆，合共
        // 17,500。
        XCTAssertTrue(answer("今年公屋租金幾多？").contains("HKD 17,500.00"))
        XCTAssertTrue(answer("今年劏房租金幾多？").contains("HKD 6,000.00"))
        XCTAssertTrue(answer("今年合租租金幾多？").contains("HKD 7,500.00"))
        XCTAssertTrue(answer("今年租金退款幾多？").contains("HKD 15,000.00"))
        XCTAssertTrue(answer("今年租金津貼幾多？").contains("HKD 5,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年租金幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much rent expense this year?")
                .contains("HKD 73,000.00"))
    }
}
