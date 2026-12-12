import XCTest
@testable import AutoLedgerHK

/// Round43：香港餐飲（太興敏華茶餐廳、利苑稻香酒
/// 家、蓮香樓陸羽茶室、添好運一點心鼎泰豐點心、大
/// 排檔小炒、糖水甜品、火鍋燒肉壽司拉麵、咖啡手搖
/// 奶茶、麵包蛋糕餅店、酒吧啤酒紅酒、粵潮川泰越韓
/// 日西印度菜、早午晚餐下午茶宵夜、盆菜到會餐券、
/// 訂枱訂金茶芥加一服務費、餐飲外賣退款、廚師侍應
/// 收入餐飲津貼）。分類慣例：唔開新分類，按性質
/// 分——食飯外賣到會餐券一律餐飲、買餸食材超市、廚
/// 具餐具咖啡豆茶葉酒舖購物、烹飪班廚藝課程教育、
/// 壽宴生日宴社交、餐廳入貨租金人工牌照雜費、廚師
/// 收入同餐飲津貼薪金；婚宴百日宴喪宴謝師宴、學校
/// 午膳、外傭膳食津貼、烹飪工作坊咖啡拉花照舊跟原
/// 本慣例。以前嘅缺口：太興／敏華／添好運／鼎泰豐
/// ／大排檔／點心／糖水／宵夜／下午茶／盆菜／到會
/// ／餐券全 repo 零命中（裸太興未知商戶＋其他＋轉
/// 賬待確認）、裸餐飲退款變轉賬待確認、餐費轉賬成
/// 功變自己戶口轉賬、餐飲預算到會報價免費試食提早
/// 入帳雙重計算、飲食／外食／食飯問法 LocalAI 認唔
/// 到。
final class Round43HKDiningTests: XCTestCase {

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

    // MARK: - 餐飲按性質分類，廚師收入歸薪金

    func testDiningCategoriesByNature() {
        assertCategories([
            // 品牌／茶餐廳／酒家／點心／大排檔：餐飲。
            ("太興", .dining), ("敏華", .dining),
            ("添好運", .dining), ("一點心", .dining),
            ("鼎泰豐", .dining), ("利苑", .dining),
            ("稻香", .dining), ("蓮香樓", .dining),
            ("陸羽茶室", .dining), ("大排檔", .dining),
            ("茶樓", .dining), ("酒家", .dining),
            ("菜館", .dining), ("私房菜", .dining),
            ("廚師發辦", .dining), ("點心", .dining),
            ("飲茶", .dining), ("早茶", .dining),
            ("下午茶", .dining), ("宵夜", .dining),
            ("早餐", .dining), ("午餐", .dining),
            ("晚餐", .dining),
            // 糖水甜品／麵包蛋糕／酒吧酒類：餐飲。
            ("糖水", .dining), ("甜品", .dining),
            ("豆腐花", .dining), ("楊枝甘露", .dining),
            ("涼茶", .dining), ("凍檸茶", .dining),
            ("鴛鴦", .dining), ("雪糕", .dining),
            ("蛋糕店", .dining), ("麵包店", .dining),
            ("餅店", .dining), ("酒吧", .dining),
            ("啤酒", .dining), ("紅酒", .dining),
            ("威士忌", .dining), ("雞尾酒", .dining),
            // 菜系／餐種／菜式：餐飲。
            ("粵菜", .dining), ("潮州菜", .dining),
            ("川菜", .dining), ("泰國菜", .dining),
            ("越南菜", .dining), ("韓國菜", .dining),
            ("日本菜", .dining), ("西餐", .dining),
            ("印度菜", .dining), ("素食", .dining),
            ("自助餐", .dining), ("放題", .dining),
            ("鐵板燒", .dining), ("壽喜燒", .dining),
            ("天婦羅", .dining), ("烏冬", .dining),
            ("刀削麵", .dining), ("餃子", .dining),
            ("小籠包", .dining), ("雲吞麵", .dining),
            ("牛腩麵", .dining), ("燒賣", .dining),
            ("腸粉", .dining), ("菠蘿包", .dining),
            ("蛋撻", .dining), ("煲仔飯", .dining),
            ("叉燒飯", .dining), ("海南雞飯", .dining),
            ("乾炒牛河", .dining), ("及第粥", .dining),
            ("盆菜", .dining), ("到會", .dining),
            ("餐券", .dining), ("食券", .dining),
            ("訂枱訂金", .dining), ("茶芥", .dining),
            ("加一服務費", .dining), ("餐費", .dining),
            ("伙食費", .dining), ("餐飲開支", .dining),
            ("飲食開支", .dining), ("外食", .dining),
            ("酸辣粉", .dining), ("喇沙", .dining),
            ("肉骨茶", .dining), ("打邊爐", .dining),
            ("雞煲", .dining), ("椰子雞", .dining),
            ("酸菜魚", .dining), ("滷水", .dining),
            ("散水餅", .dining), ("霸王茶姬", .dining),
            ("蜜雪冰城", .dining), ("必勝客", .dining),
            ("食其家", .dining), ("omakase", .dining),
            ("dim sum", .dining), ("yum cha", .dining),
            ("dai pai dong", .dining), ("hotpot", .dining),
            ("buffet", .dining), ("takeaway", .dining),
            ("lunch", .dining), ("dinner", .dining),
            // 買餸食材超市、廚具用品購物、烹飪班教育、
            // 壽宴社交、餐廳營運雜費。
            ("買餸", .supermarket), ("餸菜", .supermarket),
            ("食材", .supermarket),
            ("廚具", .shopping), ("餐具", .shopping),
            ("咖啡豆", .shopping), ("茶葉", .shopping),
            ("酒舖", .shopping), ("咖啡機", .shopping),
            ("烹飪班", .education), ("廚藝課程", .education),
            ("烘焙班", .education),
            ("壽宴", .social), ("生日宴", .social),
            ("入伙宴", .social),
            ("餐廳入貨", .misc), ("食材入貨", .misc),
            ("餐廳租金", .misc), ("餐廳人工", .misc),
            ("食肆牌照", .misc), ("酒牌", .misc),
            // 退款跟返開支分類餐飲。
            ("餐飲退款", .dining), ("外賣退款", .dining),
            ("太興退款", .dining), ("餐費退回", .dining),
            // 廚師侍應收入／餐飲津貼係收入，歸薪金唔歸
            // 餐飲。
            ("餐廳收入", .salary), ("廚師收入", .salary),
            ("侍應收入", .salary), ("餐飲津貼", .salary),
            ("膳食津貼", .salary), ("伙食津貼", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 婚宴百日宴喪宴社交、謝師宴學校午膳教育、
            // 外傭膳食津貼家居、烹飪工作坊咖啡拉花娛
            // 樂、寵物食品雜費、餐飲保險家居、零售商戶
            // ／信用卡還款，全部唔俾餐飲搶走。
            ("婚宴", .social), ("百日宴", .social),
            ("退休歡送宴", .social), ("慈善晚宴", .misc),
            ("喪宴", .social), ("謝師宴", .education),
            ("學校午膳費", .education),
            ("膳食費", .education),
            ("外傭膳食津貼", .home),
            ("烹飪工作坊", .entertainment),
            ("咖啡拉花堂", .entertainment),
            ("品酒會", .entertainment),
            ("桌遊cafe", .entertainment),
            ("寵物食品", .misc), ("貓糧", .misc),
            ("餐飲保險", .home),
            ("惠康", .supermarket), ("星巴克", .dining),
            ("學校飯堂", .dining), ("小食部", .dining),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買啤酒照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買啤酒 HKD 68.00 已付款"),
            .supermarket)
        // 餐飲品牌買用品照歸餐飲，唔俾用品字眼搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "星巴克",
                message: "星巴克買咖啡豆 HKD 120.00 已付款"),
            .dining)
        // 餐飲退款跟返開支分類餐飲，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "餐飲退款",
                message: "餐飲退款 HKD 68.00 已入賬"),
            .dining)
        // 餐廳收到餐費入賬係供應商收入，分類照歸餐
        // 飲，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "餐費", message: "餐費 HKD 680.00 已入賬"),
            .dining)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("太興 HKD 68.00 已扣賬", .dining),
            ("大排檔 HKD 380.00 已付款", .dining),
            ("餐飲退款 HKD 68.00 已入賬", .dining),
            ("廚師收入 HKD 18,000.00 已入賬", .salary),
            ("咖啡豆 HKD 120.00 已付款", .shopping),
            ("買餸 HKD 260.00 已付款", .supermarket),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["太興", "大排檔", "餐費", "到會"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["餐飲退款", "廚師收入",
                         "餐飲津貼", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：餐費已入賬／存入／到帳／轉
        // 入唔係支出商戶，捷徑 fallback 唔可以當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "餐費" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("餐費" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("餐飲退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("廚師收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("餐飲津貼"))
        for title in ["太興", "大排檔", "餐費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 餐費／退款轉賬成功係外部收支，唔係強轉賬字
        // 眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "餐費 HKD 680.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "餐飲退款 HKD 68.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "餐費",
            message: "餐費 HKD 680.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "餐飲退款",
            message: "餐飲退款 HKD 68.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseDiningEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("太興 HKD 68.00 已扣賬",
             6800, "太興", .dining, .expense),
            // 裸品牌簡寫預設支出，唔係轉賬待確認。
            ("大排檔 HKD 380.00",
             38000, "大排檔", .dining, .expense),
            ("添好運 HKD 188.00 已付款",
             18800, "添好運", .dining, .expense),
            ("點心 HKD 128.00 已付款",
             12800, "點心", .dining, .expense),
            ("糖水 HKD 45.00 已付款",
             4500, "糖水", .dining, .expense),
            ("盆菜 HKD 1,280.00 已付款",
             128000, "盆菜", .dining, .expense),
            ("到會 HKD 8,800.00 已付款",
             880000, "到會", .dining, .expense),
            // 餐費／訂枱訂金轉賬成功係俾餐廳，唔係自己
            // 戶口轉賬。
            ("餐費 HKD 680.00 轉賬成功",
             68000, "餐費", .dining, .expense),
            ("訂枱訂金 HKD 1,000.00 轉賬成功",
             100000, "訂枱訂金", .dining, .expense),
            ("AlipayHK\n付款成功\n商戶：太興\n金額：HK$68.00",
             6800, "太興", .dining, .expense),
            // 餐飲／外賣／品牌退款退回係收入，跟返餐
            // 飲。
            ("餐飲退款 HKD 68.00 已入賬",
             6800, "餐飲退款", .dining, .income),
            ("外賣退款 HKD 128.00",
             12800, "外賣退款", .dining, .income),
            ("太興退款 HKD 68.00 已入賬",
             6800, "太興退款", .dining, .income),
            // 餐廳廚師收入／餐飲津貼係收入，唔係餐費支
            // 出。
            ("餐廳收入 HKD 50,000.00 已入賬",
             5000000, "餐廳收入", .salary, .income),
            ("廚師收入 HKD 18,000.00 已入賬",
             1800000, "廚師收入", .salary, .income),
            ("餐飲津貼 HKD 1,000.00 已入賬",
             100000, "餐飲津貼", .salary, .income),
            // 餐廳收到餐費入賬／存入係供應商收入。
            ("餐費 HKD 680.00 已入賬",
             68000, "餐費", .dining, .income),
            ("餐費 HKD 680.00 存入",
             68000, "餐費", .dining, .income),
            // 買餸超市、廚具咖啡豆購物、烹飪班教育、壽
            // 宴社交、餐廳入貨雜費。
            ("買餸 HKD 260.00 已付款",
             26000, "買餸", .supermarket, .expense),
            ("咖啡豆 HKD 120.00 已付款",
             12000, "咖啡豆", .shopping, .expense),
            ("廚具 HKD 380.00 已付款",
             38000, "廚具", .shopping, .expense),
            ("烹飪班 HKD 800.00 已付款",
             80000, "烹飪班", .education, .expense),
            ("壽宴 HKD 12,800.00 已付款",
             1280000, "壽宴", .social, .expense),
            ("餐廳入貨 HKD 5,000.00 已付款",
             500000, "餐廳入貨", .misc, .expense),
            // 零售商戶買啤酒照跟商戶表。
            ("惠康買啤酒 HKD 68.00 已付款",
             6800, "惠康", .supermarket, .expense),
            // 婚宴照舊社交，唔當一般食飯餐飲。
            ("婚宴 HKD 50,000.00 已付款",
             5000000, "婚宴", .social, .expense),
            // 學校午膳費照舊教育。
            ("午膳費 HKD 800.00 已付款",
             80000, "午膳費", .education, .expense),
            // 去餐廳八達通增值照舊交通轉賬。
            ("八達通增值去餐廳 HKD 200.00",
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

    // MARK: - 預算／報價／未繳／訂枱未確認／免費試食／推廣：錢未郁唔入帳

    func testDiningNoticesAndPromoIgnored() {
        let ignored = [
            "餐飲預算 HKD 6,000.00",
            "預計餐費 HKD 6,000.00",
            "到會報價 HKD 8,800.00",
            "餐廳報價 HKD 12,800.00",
            "餐費未繳 HKD 680.00",
            "訂枱未確認 HKD 1,000.00",
            "累計餐飲開支 HKD 12,000.00",
            "免費試食 HKD 680.00",
            "免費外賣 HKD 128.00",
            "餐券未用 HKD 200.00",
            "餐飲付款失敗：餐費 HKD 680.00 未能扣賬",
            // 真推廣照忽略，餐飲字眼唔可以做免死金牌。
            "餐飲優惠 HKD 5,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬餐費同餐飲預算，入帳餐費嗰
        // 筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "餐費 HKD 680.00 已扣賬，餐飲預算 HKD 6,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 68000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "餐費")
            XCTAssertEqual(parsed.category, .dining)
        }
    }

    // MARK: - CSV 匯入：餐飲分類預設建議按性質分

    func testCSVDiningCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,68.00,HKD,68.00,外食,銀行,,,,,,,太興
        2026-09-02 12:00,expense,188.00,HKD,188.00,茶餐廳,銀行,,,,,,,添好運
        2026-09-03 12:00,expense,380.00,HKD,380.00,大排檔,銀行,,,,,,,大排檔
        2026-09-04 12:00,expense,128.00,HKD,128.00,點心,銀行,,,,,,,點心
        2026-09-05 12:00,expense,260.00,HKD,260.00,買餸,銀行,,,,,,,買餸
        2026-09-06 12:00,expense,380.00,HKD,380.00,廚具,銀行,,,,,,,廚具
        2026-09-07 12:00,expense,800.00,HKD,800.00,烹飪班,銀行,,,,,,,烹飪班
        2026-09-08 12:00,income,18000.00,HKD,18000.00,廚師收入,銀行,,,,,,,廚師收入
        2026-09-09 12:00,income,68.00,HKD,68.00,餐飲退款,銀行,,,,,,,餐飲退款
        2026-09-10 12:00,expense,12800.00,HKD,12800.00,壽宴,銀行,,,,,,,壽宴
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .dining, .dining, .dining, .dining,
            .supermarket, .shopping, .education,
            .salary, .dining, .social
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「外食」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "外食", icon: "🍜", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "外食")
    }

    // MARK: - 統計：餐飲支出、退款收入、廚師收入唔計支出

    func testDiningStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(6800, "太興", .expense, .dining),
            txn(38000, "大排檔", .expense, .dining),
            txn(26000, "買餸", .expense, .supermarket),
            txn(6800, "餐飲退款", .income, .dining),
            txn(1800000, "廚師收入", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 1806800)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 70800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .dining)
        XCTAssertEqual(categories.first?.total, 44800)
    }

    // MARK: - LocalAI：餐飲開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年餐飲開支
    /// 847（1 月太興 68＋12 月添好運 188＋Foodpanda
    /// 外賣 128＋星巴克 45＋佳佳甜品 38＋大排檔 380，
    /// 待確認／未來日期唔計）；今年餐飲退款 196。惠康
    /// 買餸（超市）同廚師收入（薪金）唔計入餐飲主題。
    func testLocalAIDiningTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 5), merchant: "添好運",
                    amountMinor: 18800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 6), merchant: "Foodpanda",
                    amountMinor: 12800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 6), merchant: "星巴克",
                    amountMinor: 4500, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 7), merchant: "佳佳甜品",
                    amountMinor: 3800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 8), merchant: "大排檔",
                    amountMinor: 38000, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 8), merchant: "餐飲退款",
                    amountMinor: 6800, direction: .income,
                    category: .dining),
            seedTxn(date(2026, 12, 9), merchant: "外賣退款",
                    amountMinor: 12800, direction: .income,
                    category: .dining),
            seedTxn(date(2026, 12, 10), merchant: "太興",
                    amountMinor: 50000, direction: .expense,
                    category: .dining, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "太興",
                    amountMinor: 50000, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "惠康",
                    amountMinor: 26000, direction: .expense,
                    category: .supermarket),
            seedTxn(date(2026, 12, 1), merchant: "廚師收入",
                    amountMinor: 1800000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年飲食開支幾多？")
        XCTAssertTrue(expense.contains("HKD 847.00") && expense.contains("6 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月食飯使咗幾多？").contains("HKD 779.00"))
        // 明講種類只計嗰種，唔俾全部餐飲總額答非所問。
        XCTAssertTrue(answer("今年外賣幾多？").contains("HKD 128.00"))
        XCTAssertTrue(answer("今年點心幾多？").contains("HKD 188.00"))
        XCTAssertTrue(answer("今年咖啡幾多？").contains("HKD 45.00"))
        XCTAssertTrue(answer("今年餐飲退款幾多？").contains("HKD 196.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年飲食開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much dining expenses this year?")
                .contains("HKD 847.00"))
    }
}
