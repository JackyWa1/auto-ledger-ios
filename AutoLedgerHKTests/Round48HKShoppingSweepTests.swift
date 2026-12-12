import XCTest
@testable import AutoLedgerHK

/// Round48 compile sweep 修 Round47：品牌工資／收
/// 入／佣金／獎金俾品牌字眼判做購物支出、購物回
/// 贈／買衫化妝品電器退回判做支出、訂單待繳未清
/// 逾期／退款待收／津貼待領提早入帳、CSV 回贈退
/// 回品牌全名商用工資建議缺失、LocalAI 網購退回
/// 購物回贈京東退款問法俾開支主題搶走、天貓宜家
/// 屈臣氏問法認唔到主題。靜態掃描：108 個 Swift
/// 檔括號平衡、suggestedMap 冇重複 key、冇重複
/// test 名。
final class Round48HKShoppingSweepTests: XCTestCase {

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

    // MARK: - 工資／收入／佣金／獎金／補貼歸薪金，唔俾品牌搶走

    func testShoppingWagesAndRetailIncome() {
        for merchant in ["崇光工資", "京東工資",
                         "淘寶工資", "莎莎工資",
                         "豐澤工資", "宜家工資",
                         "百貨公司工資", "商場工資",
                         "零售工資", "崇光收入",
                         "京東收入", "淘寶收入",
                         "售貨員收入", "店員收入",
                         "零售收入", "售貨員佣金",
                         "店員佣金", "零售佣金",
                         "崇光佣金", "售貨員獎金",
                         "店員獎金", "崇光獎金",
                         "購物補貼", "服飾補貼"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["零售店租金", "店舖人工",
                         "商場人工", "專櫃人工",
                         "百貨公司人工"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 商戶收到購物入賬照舊跟性質，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "崇光", message: "購物已入賬"),
            .shopping)
    }

    // MARK: - 回贈／退回複合詞係收入，跟返開支分類

    func testShoppingRebateAndReturnCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("購物回贈", .shopping), ("網購回贈", .shopping),
            ("淘寶回贈", .shopping), ("崇光回贈", .shopping),
            ("豐澤回贈", .shopping), ("電器回贈", .shopping),
            ("退貨回贈", .shopping), ("訂單回贈", .shopping),
            ("買衫回贈", .clothing),
            ("化妝品回贈", .beauty),
            ("買衫退回", .clothing), ("手袋退回", .clothing),
            ("波鞋退回", .clothing), ("服飾退回", .clothing),
            ("化妝品退回", .beauty),
            ("電器退回", .shopping), ("傢俬退回", .shopping),
            ("京東退回", .shopping), ("天貓退回", .shopping),
            ("拼多多退回", .shopping), ("宜家退回", .shopping),
            ("屈臣氏退回", .shopping), ("萬寧退回", .shopping),
            ("訂單退回", .shopping), ("商戶退回", .shopping),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
    }

    // MARK: - parse() 商戶複合詞抽取＋方向

    func testParseShoppingSweepCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("崇光工資 HKD 30,000.00 已入賬",
             3000000, "崇光", .salary, .income),
            ("京東收入 HKD 30,000.00 已入賬",
             3000000, "京東", .salary, .income),
            ("購物回贈 HKD 50.00 已入賬",
             5000, "購物回贈", .shopping, .income),
            ("網購回贈 HKD 30.00 已入賬",
             3000, "網購回贈", .shopping, .income),
            ("買衫退回 HKD 399.00 已入賬",
             39900, "買衫退回", .clothing, .income),
            ("化妝品退回 HKD 680.00 已入賬",
             68000, "化妝品退回", .beauty, .income),
            ("購物補貼 HKD 1,000.00 已入賬",
             100000, "購物補貼", .salary, .income),
            ("售貨員收入 HKD 18,000.00 已入賬",
             1800000, "售貨員收入", .salary, .income),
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

    // MARK: - 待繳／未清／逾期／待收／待領：錢未郁唔入帳

    func testShoppingNoticeGapsIgnored() {
        let ignored = [
            "訂單待繳 HKD 688.00",
            "網購待繳 HKD 688.00",
            "購物待繳 HKD 688.00",
            "訂單未清 HKD 688.00",
            "網購未清 HKD 688.00",
            "訂單逾期 HKD 688.00",
            "網購逾期 HKD 688.00",
            "購物退款待收 HKD 299.00",
            "網購退款待收 HKD 299.00",
            "退貨待收 HKD 299.00",
            "購物津貼待領 HKD 1,000.00",
            "購物補貼待領 HKD 1,000.00",
            "服飾津貼待領 HKD 1,000.00",
            "化妝品預算 HKD 2,000.00",
            "電器預算 HKD 5,000.00",
            "累計服飾開支 HKD 3,000.00",
            "累計化妝品開支 HKD 2,000.00",
            "累計電器開支 HKD 8,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／退回／品牌／商用／工資分類建議

    func testCSVShoppingSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,50.00,HKD,50.00,購物回贈,銀行,,,,,,,購物回贈
        2026-09-02 12:00,income,399.00,HKD,399.00,買衫退回,銀行,,,,,,,買衫退回
        2026-09-03 12:00,income,680.00,HKD,680.00,化妝品退回,銀行,,,,,,,化妝品退回
        2026-09-04 12:00,expense,1299.00,HKD,1299.00,時代廣場,銀行,,,,,,,時代廣場
        2026-09-05 12:00,expense,1299.00,HKD,1299.00,永安,銀行,,,,,,,永安
        2026-09-06 12:00,expense,30000.00,HKD,30000.00,店舖人工,銀行,,,,,,,店舖人工
        2026-09-07 12:00,income,30000.00,HKD,30000.00,崇光工資,銀行,,,,,,,崇光工資
        2026-09-08 12:00,income,1000.00,HKD,1000.00,購物補貼,銀行,,,,,,,購物補貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .shopping, .clothing, .beauty, .shopping,
            .shopping, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 退回／回贈／天貓問法唔俾開支主題搶走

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

    func testLocalAIShoppingSweepRouting() {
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
        func txn(_ merchant: String, _ amountMinor: Int,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 5), amountMinor: amountMinor,
                currencyCode: "HKD", direction: direction,
                merchant: merchant, category: category,
                fingerprint: UUID().uuidString, source: .manual,
                status: .confirmed, accountName: "銀行", note: "")
        }
        let transactions = [
            txn("崇光", 20000, .expense, .shopping),
            txn("天貓", 30000, .expense, .shopping),
            txn("購物回贈", 5000, .income, .shopping),
            txn("網購退回", 3000, .income, .shopping),
            txn("京東退款", 2000, .income, .shopping),
            txn("崇光工資", 3000000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 購物退款主題總額 50＋30＋20＝100，唔係開支。
        XCTAssertTrue(answer("今年購物回贈幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年購物回贈幾多？"))")
        XCTAssertTrue(answer("今年網購退回幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年網購退回幾多？"))")
        XCTAssertTrue(answer("今年京東退款幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年京東退款幾多？"))")
        // 天貓問法認到購物主題：崇光 200＋天貓 300。
        XCTAssertTrue(answer("今年天貓幾多？").contains("HKD 500.00"),
                      "實際：\(answer("今年天貓幾多？"))")
        // 崇光工資問法唔俾購物開支主題搶走答 500。
        XCTAssertFalse(answer("今年崇光工資幾多？").contains("HKD 500.00"),
                       "實際：\(answer("今年崇光工資幾多？"))")
    }
}
