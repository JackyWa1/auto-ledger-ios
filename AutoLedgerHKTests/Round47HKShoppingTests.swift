import XCTest
@testable import AutoLedgerHK

/// Round47：香港購物品零售（崇光連卡佛永安先施裕
/// 華千色店、海港城太古廣場又一城朗豪坊、卓悅卡
/// 萊美莎莎屈臣氏萬寧、豐澤百老匯蘇寧中原電器、
/// 淘寶天貓京東拼多多 HKTVmall、宜家實惠日本城
/// 無印、優衣庫佐丹奴 G2000、周大福六福周生生、
/// 購物網購買嘢訂貨集運手信、電器家電雪櫃洗衣機
/// 冷氣機、梳化床褥衣櫃、買衫衫褲鞋襪波鞋手袋、
/// 化妝品護膚品香水、購物退貨退款、零售租金人工、
/// 購物津貼售貨員薪金）。分類按性質分，唔開新分
/// 類——百貨商場網購電器傢俬購物、買衫手袋服飾、
/// 化妝品香水美容、零售租金人工雜費、購物津貼售
/// 貨員薪金薪金、退款跟返開支分類；時裝藥妝品牌
/// 裸名照舊購物。以前崇光／京東／天貓／卓悅／海
/// 港城／網購／買衫／化妝品／購物退款／退貨／購
/// 物津貼全 repo 零命中（裸崇光京東未知商戶＋其
/// 他＋轉賬待確認）、裸購物退款變轉賬待確認、網
/// 購轉賬成功變自己戶口轉賬、購物預算購物車訂單
/// 未付款提早入帳雙重計算、購物網購買衫問法
/// LocalAI 認唔到。
final class Round47HKShoppingTests: XCTestCase {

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

    // MARK: - 百貨商場網購電器購物、買衫服飾、化妝品美容、零售雜費、津貼薪金

    func testShoppingCategoriesByNature() {
        assertCategories([
            // 百貨／商場／藥妝／電器／網購品牌：購物。
            ("崇光", .shopping), ("連卡佛", .shopping),
            ("永安百貨", .shopping),
            ("先施百貨", .shopping),
            ("裕華國貨", .shopping),
            ("千色店", .shopping),
            ("海港城", .shopping),
            ("太古廣場", .shopping),
            ("又一城", .shopping),
            ("朗豪坊", .shopping),
            ("卓悅", .shopping), ("卡萊美", .shopping),
            ("莎莎", .shopping), ("屈臣氏", .shopping),
            ("萬寧", .shopping), ("豐澤", .shopping),
            ("百老匯", .shopping), ("蘇寧", .shopping),
            ("中原電器", .shopping),
            ("淘寶", .shopping), ("天貓", .shopping),
            ("京東", .shopping), ("拼多多", .shopping),
            ("HKTVmall", .shopping),
            ("宜家", .shopping), ("實惠", .shopping),
            ("日本城", .shopping),
            ("無印良品", .shopping),
            ("優衣庫", .shopping),
            ("佐丹奴", .shopping),
            ("周大福", .shopping),
            ("六福珠寶", .shopping),
            ("周生生", .shopping),
            ("SOGO", .shopping), ("Samsung", .shopping),
            ("Sony", .shopping), ("Dyson", .shopping),
            ("Cartier", .shopping),
            ("Rolex", .shopping),
            ("Chanel", .shopping),
            // 開支泛稱：購物。
            ("購物", .shopping), ("網購", .shopping),
            ("買嘢", .shopping), ("訂貨", .shopping),
            ("集運費", .shopping), ("手信", .shopping),
            ("花束", .shopping), ("百貨", .shopping),
            ("電器", .shopping), ("家電", .shopping),
            ("手提電腦", .shopping),
            ("智能手錶", .shopping),
            ("遊戲機", .shopping), ("雪櫃", .shopping),
            ("洗衣機", .shopping),
            ("冷氣機", .shopping),
            ("電視機", .shopping), ("梳化", .shopping),
            ("床褥", .shopping), ("衣櫃", .shopping),
            ("書枱", .shopping), ("地氈", .shopping),
            ("床單", .shopping), ("枕頭", .shopping),
            ("收納箱", .shopping),
            ("退貨費", .shopping),
            ("shopping", .shopping),
            ("online shopping", .shopping),
            // 服飾按性質分，唔跌去購物。
            ("買衫", .clothing), ("服飾", .clothing),
            ("衫褲鞋襪", .clothing),
            ("衣物", .clothing), ("外套", .clothing),
            ("牛仔褲", .clothing),
            ("連身裙", .clothing),
            ("波鞋", .clothing), ("皮鞋", .clothing),
            ("高踭鞋", .clothing),
            ("手袋", .clothing), ("背囊", .clothing),
            ("clothing", .clothing),
            ("sneakers", .clothing),
            // 美妝護膚按性質分，唔跌去購物。
            ("化妝品", .beauty), ("護膚品", .beauty),
            ("香水", .beauty), ("口紅", .beauty),
            ("粉底", .beauty), ("面膜", .beauty),
            ("防曬", .beauty), ("美容院", .beauty),
            ("理髮店", .beauty),
            ("cosmetics", .beauty),
            ("skincare", .beauty),
            // 零售營運開支雜費。
            ("零售店租金", .misc),
            ("商舖租金", .misc),
            ("專櫃租金", .misc),
            ("商場租金", .misc),
            ("零售人工", .misc),
            // 退款／退貨跟返開支分類。
            ("購物退款", .shopping),
            ("網購退款", .shopping),
            ("淘寶退款", .shopping),
            ("崇光退款", .shopping),
            ("退貨退款", .shopping),
            ("退貨", .shopping),
            ("訂單退款", .shopping),
            ("買衫退款", .clothing),
            ("手袋退款", .clothing),
            ("化妝品退款", .beauty),
            ("護膚品退款", .beauty),
            // 津貼／員工薪金係收入，歸薪金唔歸購物。
            ("購物津貼", .salary),
            ("服飾津貼", .salary),
            ("置裝津貼", .salary),
            ("售貨員薪金", .salary),
            ("店員薪金", .salary),
            ("零售員工薪金", .salary),
            ("崇光薪金", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 百老匯院線戲院、APPLE.COM/BILL 訂閱、校服
            // 教育、童裝服飾、婚戒社交、寵物玩具雜費、
            // 運動鞋瑜伽墊購物、信用卡還款，全部唔俾購
            // 物搶走。
            ("百老匯院線", .entertainment),
            ("APPLE.COM/BILL", .subscription),
            ("校服", .education),
            ("童裝", .clothing),
            ("婚戒", .social),
            ("寵物玩具", .misc),
            ("運動鞋", .shopping),
            ("瑜伽墊", .shopping),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買衫照歸超市、太興餐
        // 費照歸餐飲、豐澤買雪櫃照歸購物。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買衫 HKD 199.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "太興",
                message: "太興餐費 HKD 68.00 已付款"),
            .dining)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "豐澤",
                message: "豐澤買雪櫃 HKD 5,999.00 已付款"),
            .shopping)
        // 明講買香水按性質歸美容，唔俾莎莎品牌搶做購
        // 物；品牌裸名照舊購物。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "莎莎",
                message: "莎莎買香水 HKD 580.00 已付款"),
            .beauty)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "莎莎", message: ""),
            .shopping)
        // 購物退款跟返開支分類購物，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "購物退款",
                message: "購物退款 HKD 299.00 已入賬"),
            .shopping)
        // 商戶收到購物入賬係商戶收入，分類照歸購物，
        // 唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "購物", message: "購物 HKD 500.00 已入賬"),
            .shopping)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("崇光 HKD 1,299.00 已扣賬", .shopping),
            ("京東 HKD 499.00 已付款", .shopping),
            ("買衫 HKD 399.00 已付款", .clothing),
            ("化妝品 HKD 680.00 已付款", .beauty),
            ("購物退款 HKD 299.00 已入賬", .shopping),
            ("購物津貼 HKD 1,000.00 已入賬", .salary),
            ("零售店租金 HKD 30,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["崇光", "京東", "網購", "買衫"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["購物退款", "退貨", "購物津貼",
                         "陳大文", "售貨員薪金"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 商戶收入守衛：購物已入賬／存入／到帳／轉入
        // 唔係支出商戶，捷徑 fallback 唔可以當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "購物" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("購物" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("購物退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("退貨"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("購物津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("售貨員薪金"))
        for title in ["崇光", "網購", "買衫"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 網購／購物退款轉賬成功係外部收支，唔係強轉
        // 賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "網購 HKD 688.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "購物退款 HKD 299.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "網購",
            message: "網購 HKD 688.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "購物退款",
            message: "購物退款 HKD 299.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseShoppingEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("崇光 HKD 1,299.00 已扣賬",
             129900, "崇光", .shopping, .expense),
            // 裸京東簡寫預設支出，唔係轉賬待確認。
            ("京東 HKD 499.00",
             49900, "京東", .shopping, .expense),
            ("天貓 HKD 299.00 已付款",
             29900, "天貓", .shopping, .expense),
            ("海港城 HKD 2,000.00 已付款",
             200000, "海港城", .shopping, .expense),
            ("卓悅 HKD 388.00 已扣賬",
             38800, "卓悅", .shopping, .expense),
            ("周大福 HKD 8,800.00 已付款",
             880000, "周大福", .shopping, .expense),
            ("Samsung HKD 6,999.00 已扣賬",
             699900, "Samsung", .shopping, .expense),
            // 網購轉賬成功係俾商戶，唔係自己戶口轉賬。
            ("網購 HKD 688.00 轉賬成功",
             68800, "網購", .shopping, .expense),
            // 會員登記簡寫入面嘅「登記」唔係推廣。
            ("崇光會員登記 HKD 100.00",
             10000, "崇光", .shopping, .expense),
            ("AlipayHK\n付款成功\n商戶：崇光\n金額：HK$1,299.00",
             129900, "崇光", .shopping, .expense),
            // 零售商戶順便提買衫照跟商戶表；豐澤買雪櫃
            // 係購物。
            ("惠康買衫 HKD 199.00 已付款",
             19900, "惠康", .supermarket, .expense),
            ("豐澤買雪櫃 HKD 5,999.00 已付款",
             599900, "豐澤", .shopping, .expense),
            // 服飾／美容按性質分。
            ("買衫 HKD 399.00",
             39900, "買衫", .clothing, .expense),
            ("波鞋 HKD 899.00 已付款",
             89900, "波鞋", .clothing, .expense),
            ("手袋 HKD 1,999.00 已付款",
             199900, "手袋", .clothing, .expense),
            ("化妝品 HKD 680.00",
             68000, "化妝品", .beauty, .expense),
            ("莎莎買香水 HKD 580.00 已付款",
             58000, "莎莎", .beauty, .expense),
            // 時裝品牌裸名照舊購物，唔俾服飾搶走。
            ("UNIQLO HK 簽賬 HKD 299.00",
             29900, "Uniqlo", .shopping, .expense),
            // 購物／退貨／品牌退款係收入，跟返開支分
            // 類。
            ("購物退款 HKD 299.00 已入賬",
             29900, "購物退款", .shopping, .income),
            ("退貨退款 HKD 399.00",
             39900, "退貨退款", .shopping, .income),
            ("淘寶退款 HKD 199.00 已入賬",
             19900, "淘寶退款", .shopping, .income),
            ("買衫退款 HKD 399.00 已入賬",
             39900, "買衫退款", .clothing, .income),
            ("化妝品退款 HKD 680.00 已入賬",
             68000, "化妝品退款", .beauty, .income),
            // 裸退貨簡寫係退款收入，唔係轉賬待確認。
            ("退貨 HKD 299.00",
             29900, "退貨", .shopping, .income),
            // 退貨費係支出，唔俾裸退貨收入詞搶走。
            ("退貨費 HKD 50.00",
             5000, "退貨費", .shopping, .expense),
            // 購物津貼／員工薪金係收入，唔係購物支出。
            ("購物津貼 HKD 1,000.00 已入賬",
             100000, "購物津貼", .salary, .income),
            ("售貨員薪金 HKD 18,000.00 已入賬",
             1800000, "售貨員薪金", .salary, .income),
            // 商戶收到購物入賬／存入係商戶收入。
            ("購物 HKD 500.00 已入賬",
             50000, "購物", .shopping, .income),
            ("網購 HKD 688.00 存入",
             68800, "網購", .shopping, .income),
            // 零售營運雜費。
            ("零售店租金 HKD 30,000.00 已付款",
             3000000, "零售店租金", .misc, .expense),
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

    // MARK: - 預算／購物車／訂單未付款／免費購物：錢未郁唔入帳

    func testShoppingNoticesAndPromoIgnored() {
        let ignored = [
            "購物預算 HKD 2,000.00",
            "網購預算 HKD 1,000.00",
            "預計購物 HKD 2,000.00",
            "累計購物開支 HKD 12,000.00",
            "購物車 HKD 688.00",
            "購物車總額 HKD 688.00",
            "訂單未付款 HKD 688.00",
            "未付款訂單 HKD 688.00",
            "免費購物 HKD 299.00",
            "購物積分 HKD 50.00",
            "待收購物退款 HKD 299.00",
            "購物付款失敗：購物 HKD 688.00 未能扣賬",
            // 真推廣照忽略，購物字眼唔可以做免死金牌。
            "崇光優惠 HKD 500.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬購物同購物預算，入帳購物嗰
        // 筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "購物 HKD 688.00 已扣賬，購物預算 HKD 2,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 68800)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "購物")
            XCTAssertEqual(parsed.category, .shopping)
        }
    }

    // MARK: - CSV 匯入：購物分類預設建議按性質分

    func testCSVShoppingCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,1299.00,HKD,1299.00,崇光,銀行,,,,,,,崇光
        2026-09-02 12:00,expense,688.00,HKD,688.00,網購,銀行,,,,,,,網購
        2026-09-03 12:00,expense,499.00,HKD,499.00,京東,銀行,,,,,,,京東
        2026-09-04 12:00,expense,399.00,HKD,399.00,買衫,銀行,,,,,,,買衫
        2026-09-05 12:00,expense,899.00,HKD,899.00,波鞋,銀行,,,,,,,波鞋
        2026-09-06 12:00,expense,680.00,HKD,680.00,化妝品,銀行,,,,,,,化妝品
        2026-09-07 12:00,expense,580.00,HKD,580.00,香水,銀行,,,,,,,香水
        2026-09-08 12:00,income,299.00,HKD,299.00,購物退款,銀行,,,,,,,購物退款
        2026-09-09 12:00,expense,30000.00,HKD,30000.00,零售店租金,銀行,,,,,,,零售店租金
        2026-09-10 12:00,income,1000.00,HKD,1000.00,購物津貼,銀行,,,,,,,購物津貼
        2026-09-11 12:00,income,18000.00,HKD,18000.00,售貨員薪金,銀行,,,,,,,售貨員薪金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 11)
        let expected: [ExpenseCategory] = [
            .shopping, .shopping, .shopping,
            .clothing, .clothing, .beauty,
            .beauty, .shopping, .misc,
            .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「網購」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "網購", icon: "🛍️", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[1], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "網購")
    }

    // MARK: - 統計：購物支出、退款收入、津貼唔計支出

    func testShoppingStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(129900, "崇光", .expense, .shopping),
            txn(68800, "網購", .expense, .shopping),
            txn(6800, "太興", .expense, .dining),
            txn(29900, "購物退款", .income, .shopping),
            txn(100000, "購物津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 129900)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 205500)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .shopping)
        XCTAssertEqual(categories.first?.total, 198700)
    }

    // MARK: - LocalAI：購物開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年購物開支
    /// 2,386（1 月崇光 100＋12 月購物 200＋網購
    /// 688＋買衫 399＋化妝品 680＋豐澤 319，待確認
    /// ／未來日期唔計）；今年購物退款 80。太興餐飲
    /// 同購物津貼（薪金）唔計入購物主題。
    func testLocalAIShoppingTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "崇光",
                    amountMinor: 10000, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 5), merchant: "購物",
                    amountMinor: 20000, direction: .expense,
                    category: .shopping, note: "崇光購物"),
            seedTxn(date(2026, 12, 6), merchant: "網購",
                    amountMinor: 68800, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 7), merchant: "買衫",
                    amountMinor: 39900, direction: .expense,
                    category: .clothing),
            seedTxn(date(2026, 12, 8), merchant: "化妝品",
                    amountMinor: 68000, direction: .expense,
                    category: .beauty),
            seedTxn(date(2026, 12, 9), merchant: "豐澤",
                    amountMinor: 31900, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 10), merchant: "購物退款",
                    amountMinor: 5000, direction: .income,
                    category: .shopping),
            seedTxn(date(2026, 12, 11), merchant: "退貨退款",
                    amountMinor: 3000, direction: .income,
                    category: .shopping),
            seedTxn(date(2026, 12, 12), merchant: "崇光",
                    amountMinor: 50000, direction: .expense,
                    category: .shopping, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "崇光",
                    amountMinor: 50000, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "購物津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年購物開支幾多？")
        XCTAssertTrue(expense.contains("HKD 2,386.00") && expense.contains("6 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月購物使咗幾多？").contains("HKD 2,286.00"))
        // 明講種類只計嗰種，唔俾全部購物總額答非所
        // 問。
        XCTAssertTrue(answer("今年網購幾多？").contains("HKD 688.00"))
        XCTAssertTrue(answer("今年買衫幾多？").contains("HKD 399.00"))
        XCTAssertTrue(answer("今年化妝品幾多？").contains("HKD 680.00"))
        XCTAssertTrue(answer("今年電器幾多？").contains("HKD 319.00"))
        XCTAssertTrue(answer("今年購物退款幾多？").contains("HKD 80.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年購物幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much shopping expense this year?")
                .contains("HKD 2,386.00"))
    }
}
