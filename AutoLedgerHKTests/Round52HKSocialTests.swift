import XCTest
@testable import AutoLedgerHK

/// Round52：香港日常社交深挖（社交開支泛稱、利
/// 是紅包人情費喜酒、聚會聚餐飯局派對慶生歡送
/// 迎新慶功散水團年開年春茗公司晚宴、送禮生日
/// 聖誕情人節母親節父親節禮物賀年禮盒送月餅探
/// 病慰問金、夾錢 AA 制請客做東、同學會社團工
/// 會會費、收利是收紅包聚會派對退款、派對聚會
/// 場地租金人工、社交津貼開工利是活動統籌薪
/// 金）。分類按性質分，唔開新分類——利是聚會派
/// 對送禮夾錢一律社交（跟利是／人情／飲宴既有
/// 慣例）、場地營運雜費、津貼開工利是薪金、收
/// 利是退款跟返社交；外傭利是家居、校友會費教
/// 育、超市禮券超市、花束手信購物、生日蛋糕餐
/// 飲、慈善晚宴雜費、寵物派對雜費、惠康崇光麥
/// 當勞裸名照舊跟商戶、社交媒體訂閱訂閱。以前
/// 聚會／派對／送禮／生日禮物／夾錢／團年飯／
/// 收利是全 repo 零命中（裸利是聚餐未知商戶＋
/// 其他＋轉賬待確認）、利是轉賬成功變自己戶口
/// 轉賬、社交預算免費派對聚餐未付款提早入帳雙
/// 重計算、社交開支利是聚會問法 LocalAI 認唔到
/// 主題。
final class Round52HKSocialTests: XCTestCase {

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

    // MARK: - 社交開支社交、場地營運雜費、津貼薪金

    func testSocialCategoriesByNature() {
        assertCategories([
            // 泛稱／利是人情：社交。
            ("社交開支", .social),
            ("社交支出", .social),
            ("社交費", .social),
            ("社交活動", .social),
            ("社交", .social),
            ("利是", .social),
            ("派利是", .social),
            ("利是錢", .social),
            ("紅包", .social),
            ("派紅包", .social),
            ("人情費", .social),
            ("人情", .social),
            ("賀禮", .social),
            ("喜酒", .social),
            ("飲喜酒", .social),
            // 聚會／派對／宴會：社交。
            ("聚會", .social),
            ("聚會費", .social),
            ("聚餐", .social),
            ("聚餐費", .social),
            ("朋友聚會", .social),
            ("同事聚餐", .social),
            ("同學聚會", .social),
            ("家庭聚會", .social),
            ("飯局", .social),
            ("朋友飯局", .social),
            ("派對", .social),
            ("派對費", .social),
            ("生日派對", .social),
            ("聖誕派對", .social),
            ("生日會", .social),
            ("慶生", .social),
            ("歡送會", .social),
            ("迎新會", .social),
            ("慶功宴", .social),
            ("慶功酒", .social),
            ("散水宴", .social),
            ("團年飯", .social),
            ("開年飯", .social),
            ("團年宴", .social),
            ("開年宴", .social),
            ("春茗", .social),
            ("公司晚宴", .social),
            ("週年晚宴", .social),
            // 送禮：社交。
            ("送禮", .social),
            ("送禮費", .social),
            ("生日禮物", .social),
            ("聖誕禮物", .social),
            ("交換禮物", .social),
            ("情人節禮物", .social),
            ("母親節禮物", .social),
            ("父親節禮物", .social),
            ("拜年賀禮", .social),
            ("賀年禮盒", .social),
            ("送月餅", .social),
            ("月餅禮盒", .social),
            ("探病慰問", .social),
            ("慰問金", .social),
            ("送花", .social),
            // 夾錢／請客／會費：社交。
            ("夾錢", .social),
            ("夾錢食飯", .social),
            ("AA制", .social),
            ("請客", .social),
            ("請食飯", .social),
            ("做東", .social),
            ("同學會費", .social),
            ("同學會", .social),
            ("社團會費", .social),
            ("工會會費", .social),
            ("lai see", .social),
            ("red packet", .social),
            ("reunion dinner", .social),
            ("birthday party", .social),
            ("birthday gift", .social),
            ("social expense", .social),
            // 場地營運開支雜費。
            ("派對場地租金", .misc),
            ("聚會場地租金", .misc),
            ("派對公司租金", .misc),
            ("派對公司人工", .misc),
            // 收利是／退款跟返開支分類。
            ("收利是", .social),
            ("收到利是", .social),
            ("利是收入", .social),
            ("逗利是", .social),
            ("收紅包", .social),
            ("紅包收入", .social),
            ("收到賀禮", .social),
            ("聚會退款", .social),
            ("聚餐退款", .social),
            ("派對退款", .social),
            ("送禮退款", .social),
            ("利是退回", .social),
            // 津貼／開工利是／員工薪金係收入，歸薪金。
            ("社交津貼", .salary),
            ("社交補貼", .salary),
            ("開工利是", .salary),
            ("活動統籌薪金", .salary),
            ("活動統籌工資", .salary),
            ("活動統籌收入", .salary),
            ("派對公司薪金", .salary),
            ("派對公司工資", .salary),
            ("派對公司收入", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 外傭利是家居、校友會費教育、超市禮券超
            // 市、花束購物、生日蛋糕餐飲、慈善晚宴雜
            // 費、寵物派對雜費、謝師宴教育、婚宴社交、
            // 帛金社交、滿月酒社交、社交媒體訂閱訂
            // 閱、惠康超市、HKTVmall 購物、陳大文其
            // 他、信用卡還款，全部唔俾社交搶走。
            ("外傭利是", .home),
            ("校友會費", .education),
            ("超市禮券", .supermarket),
            ("花束", .shopping),
            ("生日蛋糕", .dining),
            ("慈善晚宴", .misc),
            ("寵物派對", .misc),
            ("謝師宴", .education),
            ("婚宴", .social),
            ("帛金", .social),
            ("滿月酒", .social),
            ("社交媒體訂閱", .subscription),
            ("惠康", .supermarket),
            ("HKTVmall", .shopping),
            ("陳大文", .other),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買賀年禮盒照歸超
        // 市、崇光買生日禮物照歸購物、麥當勞生日派
        // 對照歸餐飲、酒樓團年飯按性質歸社交。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買賀年禮盒 HKD 288.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "崇光",
                message: "崇光買生日禮物 HKD 680.00 已付款"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "麥當勞",
                message: "麥當勞生日派對 HKD 880.00 已付款"),
            .dining)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "酒樓",
                message: "酒樓團年飯 HKD 3,800.00 已付款"),
            .social)
        // 收利是跟返社交，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "收利是",
                message: "收利是 HKD 500.00 已入賬"),
            .social)
        // 場地收到聚會費入賬係供應商收入，分類照
        // 歸社交，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "聚會", message: "聚會 HKD 680.00 已入賬"),
            .social)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("利是 HKD 500.00 已扣賬", .social),
            ("聚餐 HKD 680.00 已付款", .social),
            ("生日禮物 HKD 380.00 已付款", .social),
            ("團年飯 HKD 3,800.00 已扣賬", .social),
            ("收利是 HKD 500.00 已入賬", .social),
            ("社交津貼 HKD 1,000.00 已入賬", .salary),
            ("派對場地租金 HKD 8,000.00 已付款", .misc),
            ("惠康買賀年禮盒 HKD 288.00 已付款", .supermarket),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["利是", "聚餐", "派對", "生日禮物", "社交開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["收利是", "聚會退款",
                         "陳大文", "社交津貼"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：聚會已入賬／存入／到帳／
        // 轉入唔係支出商戶，捷徑 fallback 唔可以當
        // 支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "聚會" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("聚會" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("收利是"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("社交津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("開工利是"))
        for title in ["利是", "聚餐", "派對"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 利是／夾錢轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "利是 HKD 500.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "夾錢 HKD 200.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "利是",
            message: "利是 HKD 500.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "收利是",
            message: "收利是 HKD 500.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseSocialEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("利是 HKD 500.00 已扣賬",
             50000, "利是", .social, .expense),
            // 裸社交開支簡寫預設支出，唔係轉賬待確認。
            ("社交開支 HKD 1,200.00",
             120000, "社交開支", .social, .expense),
            ("聚餐 HKD 680.00",
             68000, "聚餐", .social, .expense),
            ("派利是 HKD 1,000.00 已付款",
             100000, "派利是", .social, .expense),
            ("生日禮物 HKD 380.00 已扣賬",
             38000, "生日禮物", .social, .expense),
            ("團年飯 HKD 3,800.00 已付款",
             380000, "團年飯", .social, .expense),
            ("夾錢 HKD 200.00 已付款",
             20000, "夾錢", .social, .expense),
            ("同學會費 HKD 300.00 已扣賬",
             30000, "同學會費", .social, .expense),
            // 利是轉賬成功係俾親友，唔係自己戶口轉賬。
            ("利是 HKD 500.00 轉賬成功",
             50000, "利是", .social, .expense),
            // 聚會登記簡寫入面嘅「登記」唔係推廣。
            ("聚會登記 HKD 300.00",
             30000, "聚會", .social, .expense),
            ("AlipayHK\n付款成功\n商戶：派對\n金額：HK$680.00",
             68000, "派對", .social, .expense),
            // 酒樓團年飯歸社交，商戶照抽酒樓。
            ("酒樓團年飯 HKD 3,800.00 已付款",
             380000, "酒樓", .social, .expense),
            // 收利是／聚會退款係收入，跟返開支分類。
            ("收利是 HKD 500.00 已入賬",
             50000, "收利是", .social, .income),
            ("利是收入 HKD 500.00",
             50000, "利是收入", .social, .income),
            ("聚會退款 HKD 300.00 已入賬",
             30000, "聚會退款", .social, .income),
            // 社交津貼／開工利是係收入，唔係社交支出。
            ("社交津貼 HKD 1,000.00 已入賬",
             100000, "社交津貼", .salary, .income),
            ("開工利是 HKD 500.00 已入賬",
             50000, "開工利是", .salary, .income),
            // 場地收到聚會費入賬／利是存入係供應商
            // 收入。
            ("聚會 HKD 680.00 已入賬",
             68000, "聚會", .social, .income),
            ("利是 HKD 500.00 存入",
             50000, "利是", .social, .income),
            // 場地營運雜費。
            ("派對場地租金 HKD 8,000.00 已付款",
             800000, "派對場地租金", .misc, .expense),
            ("聚會場地租金 HKD 6,000.00 已付款",
             600000, "聚會場地租金", .misc, .expense),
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

    // MARK: - 預算／免費派對／聚餐未付款：錢未郁唔入帳

    func testSocialNoticesAndPromoIgnored() {
        let ignored = [
            "社交預算 HKD 5,000.00",
            "利是預算 HKD 2,000.00",
            "預計社交開支 HKD 5,000.00",
            "累計社交開支 HKD 8,000.00",
            "免費派對 HKD 680.00",
            "社交積分 HKD 50.00",
            "聚餐未付款 HKD 680.00",
            "未付款聚餐 HKD 680.00",
            "待收利是 HKD 500.00",
            "聚會退款申請中 HKD 300.00",
            "社交津貼待領 HKD 1,000.00",
            "聚餐待繳 HKD 680.00",
            "社交未清 HKD 1,200.00",
            "聚餐付款失敗：聚餐 HKD 680.00 未能扣賬",
            // 真推廣照忽略，社交字眼唔可以做免死金牌。
            "派對優惠 HKD 680.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬利是同社交預算，入帳利是
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "利是 HKD 500.00 已扣賬，社交預算 HKD 5,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 50000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "利是")
            XCTAssertEqual(parsed.category, .social)
        }
    }

    // MARK: - CSV 匯入：社交分類預設建議按性質分

    func testCSVSocialCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,500.00,HKD,500.00,利是,銀行,,,,,,,利是
        2026-09-02 12:00,expense,680.00,HKD,680.00,聚餐,銀行,,,,,,,聚餐
        2026-09-03 12:00,expense,380.00,HKD,380.00,生日禮物,銀行,,,,,,,生日禮物
        2026-09-04 12:00,expense,3800.00,HKD,3800.00,團年飯,銀行,,,,,,,團年飯
        2026-09-05 12:00,income,500.00,HKD,500.00,收利是,銀行,,,,,,,收利是
        2026-09-06 12:00,expense,8000.00,HKD,8000.00,派對場地租金,銀行,,,,,,,派對場地租金
        2026-09-07 12:00,income,1000.00,HKD,1000.00,社交津貼,銀行,,,,,,,社交津貼
        2026-09-08 12:00,income,500.00,HKD,500.00,開工利是,銀行,,,,,,,開工利是
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .social, .social, .social, .social,
            .social, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「利是」分類：照用自訂，唔俾
        // 建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "利是", icon: "🧧", colorHex: "#C0392B")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "利是")
    }

    // MARK: - 統計：社交支出、收利是收入、津貼唔計支出

    func testSocialStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(50000, "利是", .expense, .social),
            txn(68000, "聚餐", .expense, .social),
            txn(6800, "太興", .expense, .dining),
            txn(50000, "收利是", .income, .social),
            txn(100000, "社交津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 150000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 124800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .social)
        XCTAssertEqual(categories.first?.total, 118000)
    }

    // MARK: - LocalAI：社交開支／收利是主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年社交開
    /// 支 6,740（1 月利是 100＋12 月社交 200＋派
    /// 利是 500＋聚餐 680＋派對 880＋生日禮物
    /// 380＋團年飯 3,800＋夾錢 200，待確認／未來
    /// 日期唔
    /// 計）；今年收利是 800。太興餐飲同社交津貼
    /// （薪金）唔計入社交主題。
    func testLocalAISocialTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "利是",
                    amountMinor: 10000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 5), merchant: "社交",
                    amountMinor: 20000, direction: .expense,
                    category: .social, note: "聚餐訂枱"),
            seedTxn(date(2026, 12, 6), merchant: "派利是",
                    amountMinor: 50000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 7), merchant: "聚餐",
                    amountMinor: 68000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 8), merchant: "派對",
                    amountMinor: 88000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 9), merchant: "生日禮物",
                    amountMinor: 38000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 10), merchant: "團年飯",
                    amountMinor: 380000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 10), merchant: "夾錢",
                    amountMinor: 20000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 11), merchant: "收利是",
                    amountMinor: 50000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 12), merchant: "紅包收入",
                    amountMinor: 30000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 12), merchant: "聚會",
                    amountMinor: 50000, direction: .expense,
                    category: .social, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "聚會",
                    amountMinor: 50000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "社交津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 今年社交 100＋200＋500＋680＋880＋380＋
        // 3,800＋200＝6,740，8 筆。
        let expense = answer("今年社交開支幾多？")
        XCTAssertTrue(expense.contains("HKD 6,740.00") && expense.contains("8 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月社交使咗幾多？").contains("HKD 6,640.00"))
        // 明講種類只計嗰種，唔俾全部社交總額答非所
        // 問。利是窄關鍵字包派利是嗰筆，合共 600。
        XCTAssertTrue(answer("今年利是幾多？").contains("HKD 600.00"))
        // 聚會窄關鍵字包備註聚餐訂枱嗰筆，合共
        // 200＋680＋880＝1,760。
        XCTAssertTrue(answer("今年聚會幾多？").contains("HKD 1,760.00"))
        XCTAssertTrue(answer("今年送禮幾多？").contains("HKD 380.00"))
        XCTAssertTrue(answer("今年團年飯幾多？").contains("HKD 3,800.00"))
        XCTAssertTrue(answer("今年夾錢幾多？").contains("HKD 200.00"))
        XCTAssertTrue(answer("今年收利是幾多？").contains("HKD 800.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年社交幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much social expense this year?")
                .contains("HKD 6,740.00"))
    }
}
