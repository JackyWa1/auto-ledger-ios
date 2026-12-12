import XCTest
@testable import AutoLedgerHK

/// Round44：香港買餸（百佳惠康一田永旺、Market
/// Place／Fusion／Taste、city'super、AEON／UNY／
/// Apita、Donki 驚安之殿堂、759阿信屋、優品360、
/// 佳寶大生家興華潤萬家、士多 pandamart 網上買餸、
/// 街市菜檔肉檔魚檔海鮮檔、蔬菜生果肉類海鮮雞蛋牛
/// 奶食米調味料罐頭急凍食品、廁紙洗潔精洗衣液牙膏
/// 日用品、超市送貨費會員費禮券、超市買餸退款、檔
/// 主收入買餸津貼）。分類慣例：唔開新分類，按性質
/// 分——超市街市食材日用品一律超市、便利店買嘢便利
/// 店、萬寧屈臣氏購物、即食餐飲餐飲、廚具咖啡豆茶
/// 葉購物、烹飪班教育、寵物食品雜費、營養奶粉醫療
/// 、超市入貨檔租租金人工牌照雜費、檔主收入買餸津
/// 貼薪金；婚宴學校午膳外傭膳食津貼生果金照舊跟原
/// 本慣例。以前嘅缺口：Fusion／Taste／家興／士多
/// ／pandamart／菜檔肉檔魚檔／蔬菜水果豬肉海鮮食
/// 米廁紙洗潔精全 repo 零命中（裸 Fusion／菜檔未
/// 知商戶＋其他＋轉賬待確認）、裸超市退款變轉賬待
/// 確認、買餸錢轉賬成功變自己戶口轉賬、買餸預算免
/// 費送貨門檻禮券未用提早入帳雙重計算、買餸／街市
/// 問法 LocalAI 認唔到。
final class Round44HKGroceryTests: XCTestCase {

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

    // MARK: - 買餸按性質分類，檔主收入歸薪金

    func testGroceryCategoriesByNature() {
        assertCategories([
            // 品牌／渠道／街市檔口：超市。
            ("百佳", .supermarket), ("惠康", .supermarket),
            ("一田", .supermarket), ("永旺", .supermarket),
            ("佳寶", .supermarket), ("大生", .supermarket),
            ("家興超市", .supermarket), ("家興", .supermarket),
            ("華潤萬家", .supermarket),
            ("優品360", .supermarket),
            ("759阿信屋", .supermarket),
            ("阿信屋", .supermarket),
            ("驚安之殿堂", .supermarket),
            ("士多", .supermarket), ("街市", .supermarket),
            ("菜市場", .supermarket), ("菜檔", .supermarket),
            ("肉檔", .supermarket), ("魚檔", .supermarket),
            ("海鮮檔", .supermarket), ("生果檔", .supermarket),
            ("豆腐檔", .supermarket), ("雜貨店", .supermarket),
            ("糧油店", .supermarket), ("凍肉店", .supermarket),
            ("Fusion", .supermarket), ("Taste", .supermarket),
            ("Market Place", .supermarket),
            ("city'super", .supermarket),
            ("AEON", .supermarket), ("UNY", .supermarket),
            ("Apita", .supermarket), ("Donki", .supermarket),
            ("Ztore", .supermarket),
            ("pandamart", .supermarket),
            ("supermarket", .supermarket),
            ("wet market", .supermarket),
            // 食材／日用品／送貨會員禮券：超市。
            ("買餸", .supermarket), ("買餸錢", .supermarket),
            ("餸菜", .supermarket), ("食材", .supermarket),
            ("雜貨", .supermarket), ("日用品", .supermarket),
            ("蔬菜", .supermarket), ("生果", .supermarket),
            ("水果", .supermarket), ("豬肉", .supermarket),
            ("牛肉", .supermarket), ("雞肉", .supermarket),
            ("肉類", .supermarket), ("海鮮", .supermarket),
            ("鮮魚", .supermarket), ("雞蛋", .supermarket),
            ("牛奶", .supermarket), ("食米", .supermarket),
            ("調味料", .supermarket), ("醬油", .supermarket),
            ("罐頭食品", .supermarket),
            ("急凍食品", .supermarket),
            ("急凍餃子", .supermarket),
            ("午餐肉", .supermarket), ("餅乾", .supermarket),
            ("零食", .supermarket), ("廁紙", .supermarket),
            ("紙巾", .supermarket), ("洗潔精", .supermarket),
            ("洗衣液", .supermarket), ("牙膏", .supermarket),
            ("洗頭水", .supermarket), ("沐浴露", .supermarket),
            ("清潔用品", .supermarket),
            ("超市開支", .supermarket),
            ("買餸開支", .supermarket),
            ("超市送貨費", .supermarket),
            ("超市會員費", .supermarket),
            ("超市禮券", .supermarket),
            ("groceries", .supermarket),
            // 營運開支雜費。
            ("超市入貨", .misc), ("街市入貨", .misc),
            ("街市檔租", .misc), ("菜檔租金", .misc),
            ("超市租金", .misc), ("超市人工", .misc),
            ("食物業牌照", .misc),
            // 退款跟返開支分類超市。
            ("超市退款", .supermarket),
            ("買餸退款", .supermarket),
            ("百佳退款", .supermarket),
            ("街市退款", .supermarket),
            // 檔主收入／買餸津貼係收入，歸薪金唔歸超市。
            ("超市收入", .salary), ("菜檔收入", .salary),
            ("肉檔收入", .salary), ("檔主收入", .salary),
            ("賣菜收入", .salary), ("買餸津貼", .salary),
            ("超市津貼", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 婚宴社交、學校午膳教育、外傭膳食津貼家
            // 居、寵物食品雜費、營養奶粉成人尿片醫療、
            // 生果金薪金、即食餐飲、廚具咖啡豆購物、烹
            // 飪班教育、超市保險家居、信用卡還款，全部
            // 唔俾買餸搶走。
            ("婚宴", .social),
            ("學校午膳費", .education),
            ("外傭膳食津貼", .home),
            ("寵物食品", .misc), ("貓糧", .misc),
            ("營養奶粉", .medical), ("成人尿片", .medical),
            ("生果金", .salary),
            ("芝士蛋糕", .dining), ("牛肉麵", .dining),
            ("雞肉飯", .dining), ("牛奶公司", .dining),
            ("海鮮酒家", .dining), ("太興", .dining),
            ("廚具", .shopping), ("咖啡豆", .shopping),
            ("茶葉", .shopping), ("烹飪班", .education),
            ("超市保險", .home),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買啤酒照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買啤酒 HKD 68.00 已付款"),
            .supermarket)
        // 便利店／藥房零售商戶買日用品照跟商戶表，唔
        // 俾買餸字眼搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "7-Eleven",
                message: "7-Eleven買牛奶 HKD 25.00 已付款"),
            .convenience)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "萬寧",
                message: "萬寧買牙膏 HKD 45.00 已付款"),
            .shopping)
        // 餐飲品牌買牛奶照歸餐飲。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "星巴克",
                message: "星巴克買牛奶 HKD 30.00 已付款"),
            .dining)
        // 超市退款跟返開支分類超市，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "超市退款",
                message: "超市退款 HKD 50.00 已入賬"),
            .supermarket)
        // 檔主收到買餸錢入賬係供應商收入，分類照歸超
        // 市，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "買餸", message: "買餸 HKD 300.00 已入賬"),
            .supermarket)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("Fusion HKD 150.00 已扣賬", .supermarket),
            ("菜檔 HKD 120.00 已付款", .supermarket),
            ("超市退款 HKD 50.00 已入賬", .supermarket),
            ("菜檔收入 HKD 20,000.00 已入賬", .salary),
            ("廁紙 HKD 45.00 已付款", .supermarket),
            ("超市入貨 HKD 5,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["Fusion", "菜檔", "買餸", "超市送貨費"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["超市退款", "超市收入",
                         "買餸津貼", "陳大文", "生果金"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：買餸已入賬／存入／到帳／轉
        // 入唔係支出商戶，捷徑 fallback 唔可以當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "買餸" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("買餸" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("超市退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("超市收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("買餸津貼"))
        for title in ["Fusion", "菜檔", "買餸"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 買餸錢／退款轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "買餸錢 HKD 300.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "超市退款 HKD 50.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "買餸錢",
            message: "買餸錢 HKD 300.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "超市退款",
            message: "超市退款 HKD 50.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseGroceryEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("Fusion HKD 150.00 已扣賬",
             15000, "Fusion", .supermarket, .expense),
            // 裸檔口簡寫預設支出，唔係轉賬待確認。
            ("菜檔 HKD 120.00",
             12000, "菜檔", .supermarket, .expense),
            ("家興超市 HKD 88.00 已付款",
             8800, "家興超市", .supermarket, .expense),
            ("士多 HKD 200.00 已付款",
             20000, "士多", .supermarket, .expense),
            ("pandamart HKD 180.00 已付款",
             18000, "pandamart", .supermarket, .expense),
            ("蔬菜 HKD 60.00 已付款",
             6000, "蔬菜", .supermarket, .expense),
            ("豬肉 HKD 85.00",
             8500, "豬肉", .supermarket, .expense),
            ("廁紙 HKD 45.00 已付款",
             4500, "廁紙", .supermarket, .expense),
            // 買餸錢／送貨費轉賬成功係俾超市街市，唔係
            // 自己戶口轉賬。
            ("買餸錢 HKD 300.00 轉賬成功",
             30000, "買餸錢", .supermarket, .expense),
            ("超市送貨費 HKD 50.00 轉賬成功",
             5000, "超市送貨費", .supermarket, .expense),
            // 超市會員登記簡寫入面嘅「登記」唔係推廣。
            ("超市會員登記 HKD 100.00",
             10000, "超市", .supermarket, .expense),
            ("AlipayHK\n付款成功\n商戶：百佳\n金額：HK$260.00",
             26000, "百佳", .supermarket, .expense),
            // 超市／買餸／品牌退款退回係收入，跟返超
            // 市。
            ("超市退款 HKD 50.00 已入賬",
             5000, "超市退款", .supermarket, .income),
            ("買餸退款 HKD 30.00",
             3000, "買餸退款", .supermarket, .income),
            ("百佳退款 HKD 50.00 已入賬",
             5000, "百佳退款", .supermarket, .income),
            // 超市檔主收入／買餸津貼係收入，唔係買餸支
            // 出。
            ("超市收入 HKD 50,000.00 已入賬",
             5000000, "超市收入", .salary, .income),
            ("菜檔收入 HKD 20,000.00 已入賬",
             2000000, "菜檔收入", .salary, .income),
            ("買餸津貼 HKD 1,000.00 已入賬",
             100000, "買餸津貼", .salary, .income),
            // 檔主收到買餸錢入賬／存入係供應商收入。
            ("買餸 HKD 300.00 已入賬",
             30000, "買餸", .supermarket, .income),
            ("買餸 HKD 300.00 存入",
             30000, "買餸", .supermarket, .income),
            // 營運入貨檔租雜費。
            ("超市入貨 HKD 5,000.00 已付款",
             500000, "超市入貨", .misc, .expense),
            ("街市檔租 HKD 8,000.00 已付款",
             800000, "街市檔租", .misc, .expense),
            // 零售商戶買日用品照跟商戶表。
            ("7-Eleven買牛奶 HKD 25.00 已付款",
             2500, "7-Eleven", .convenience, .expense),
            ("萬寧買牙膏 HKD 45.00 已付款",
             4500, "萬寧", .shopping, .expense),
            ("惠康買啤酒 HKD 68.00 已付款",
             6800, "惠康", .supermarket, .expense),
            // 去超市八達通增值照舊交通轉賬。
            ("八達通增值去超市 HKD 200.00",
             20000, "八達通", .transport, .transfer),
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

    // MARK: - 預算／報價／未付／免費送貨門檻／禮券未用／推廣：錢未郁唔入帳

    func testGroceryNoticesAndPromoIgnored() {
        let ignored = [
            "買餸預算 HKD 6,000.00",
            "超市預算 HKD 6,000.00",
            "預計買餸 HKD 6,000.00",
            "超市報價 HKD 5,000.00",
            "買餸未付 HKD 300.00",
            "掛賬未清 HKD 300.00",
            "累計買餸開支 HKD 12,000.00",
            "免費送貨 HKD 500.00",
            "超市禮券未用 HKD 200.00",
            "易賞錢積分 HKD 50.00",
            "超市印花未用 HKD 50.00",
            "買餸付款失敗：買餸 HKD 300.00 未能扣賬",
            // 真推廣照忽略，買餸字眼唔可以做免死金牌。
            "超市優惠 HKD 5,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬買餸同買餸預算，入帳買餸嗰
        // 筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "買餸 HKD 260.00 已扣賬，買餸預算 HKD 6,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 26000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "買餸")
            XCTAssertEqual(parsed.category, .supermarket)
        }
    }

    // MARK: - CSV 匯入：買餸分類預設建議按性質分

    func testCSVGroceryCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,120.00,HKD,120.00,街市,銀行,,,,,,,街市
        2026-09-02 12:00,expense,120.00,HKD,120.00,菜檔,銀行,,,,,,,菜檔
        2026-09-03 12:00,expense,200.00,HKD,200.00,雜貨,銀行,,,,,,,雜貨
        2026-09-04 12:00,expense,150.00,HKD,150.00,日用品,銀行,,,,,,,日用品
        2026-09-05 12:00,expense,60.00,HKD,60.00,蔬菜,銀行,,,,,,,蔬菜
        2026-09-06 12:00,income,50.00,HKD,50.00,超市退款,銀行,,,,,,,超市退款
        2026-09-07 12:00,expense,5000.00,HKD,5000.00,超市入貨,銀行,,,,,,,超市入貨
        2026-09-08 12:00,income,20000.00,HKD,20000.00,菜檔收入,銀行,,,,,,,菜檔收入
        2026-09-09 12:00,income,1000.00,HKD,1000.00,買餸津貼,銀行,,,,,,,買餸津貼
        2026-09-10 12:00,expense,260.00,HKD,260.00,買餸,銀行,,,,,,,買餸
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .supermarket, .supermarket, .supermarket,
            .supermarket, .supermarket, .supermarket,
            .misc, .salary, .salary, .supermarket
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「買餸」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "買餸", icon: "🥬", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[9], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "買餸")
    }

    // MARK: - 統計：買餸支出、退款收入、檔主收入唔計支出

    func testGroceryStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(26000, "百佳", .expense, .supermarket),
            txn(12000, "菜檔", .expense, .supermarket),
            txn(6800, "太興", .expense, .dining),
            txn(5000, "超市退款", .income, .supermarket),
            txn(2000000, "菜檔收入", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 2005000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 44800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .supermarket)
        XCTAssertEqual(categories.first?.total, 38000)
    }

    // MARK: - LocalAI：買餸開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年買餸開支
    /// 800（1 月百佳 260＋12 月惠康 180＋街市菜檔
    /// 120＋買餸 90＋Fusion 150，待確認／未來日期唔
    /// 計）；今年超市退款 80。太興餐飲同超市收入（薪
    /// 金）唔計入買餸主題。
    func testLocalAIGroceryTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "百佳",
                    amountMinor: 26000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 5), merchant: "惠康",
                    amountMinor: 18000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 6), merchant: "街市菜檔",
                    amountMinor: 12000, direction: .expense,
                    category: .supermarket, note: "蔬菜生果"),
            seedTxn(date(2026, 12, 6), merchant: "買餸",
                    amountMinor: 9000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 7), merchant: "Fusion",
                    amountMinor: 15000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 8), merchant: "超市退款",
                    amountMinor: 5000, direction: .income,
                    category: .supermarket),
            seedTxn(date(2026, 12, 9), merchant: "買餸退款",
                    amountMinor: 3000, direction: .income,
                    category: .supermarket),
            seedTxn(date(2026, 12, 10), merchant: "百佳",
                    amountMinor: 50000, direction: .expense,
                    category: .supermarket, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "百佳",
                    amountMinor: 50000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "超市收入",
                    amountMinor: 5000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年買餸幾多？")
        XCTAssertTrue(expense.contains("HKD 800.00") && expense.contains("5 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月超市開支使咗幾多？").contains("HKD 540.00"))
        // 明講渠道種類只計嗰種，唔俾全部買餸總額答非
        // 所問。
        XCTAssertTrue(answer("今年街市幾多？").contains("HKD 120.00"))
        XCTAssertTrue(answer("今年百佳幾多？").contains("HKD 260.00"))
        XCTAssertTrue(answer("今年蔬菜幾多？").contains("HKD 120.00"))
        XCTAssertTrue(answer("今年超市退款幾多？").contains("HKD 80.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年買餸幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much grocery expenses this year?")
                .contains("HKD 800.00"))
    }
}
