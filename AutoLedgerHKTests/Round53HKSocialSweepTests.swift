import XCTest
@testable import AutoLedgerHK

/// Round53 compile sweep 修 Round52：社交工資佣
/// 金獎金／派對公司獎金／統籌司儀工資俾社交字
/// 眼判做社交支出、利是聚會派對送禮回贈生日禮
/// 物退款夾錢退款 looksLikeIncome 認唔到、買生
/// 日禮物明講已付款賺回贈俾回贈詞判做收入、利
/// 是聚會送禮待繳未清逾期／預算累計／開工利是
/// 待領社交津貼申請中提早入帳、CSV 回贈統籌工
/// 資建議缺失、LocalAI 利是回贈問法俾社交開支
/// 主題搶走、社交工資問法認唔到排除、裸「利是
/// 回贈」抽唔到成個商戶。靜態掃描：括號平衡、
/// suggestedMap 冇重複 key、冇重複 test 名。
final class Round53HKSocialSweepTests: XCTestCase {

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

    // MARK: - 工資／佣金／獎金歸薪金，唔俾社交搶走

    func testSocialWagesAndRoleIncome() {
        for merchant in ["社交工資", "社交佣金",
                         "社交獎金", "派對公司獎金",
                         "派對統籌工資", "派對統籌收入",
                         "派對統籌佣金", "派對統籌獎金",
                         "聚會統籌工資", "聚會統籌收入",
                         "聚會統籌佣金", "活動統籌獎金",
                         "活動司儀工資", "活動司儀收入",
                         "活動司儀佣金", "司儀工資",
                         "司儀收入", "司儀佣金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["派對場地租金", "聚會場地租金",
                         "派對公司租金", "派對公司人工"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 場地收到聚會費入賬照舊社交，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "聚會", message: "聚會 HKD 680.00 已入賬"),
            .social)
        // 收利是照舊社交，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "收利是", message: ""),
            .social)
    }

    // MARK: - 回贈／退款複合詞係收入，跟返社交分類

    func testSocialRebateAndRefundCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("利是回贈", .social),
            ("紅包回贈", .social),
            ("賀禮回贈", .social),
            ("賀禮退回", .social),
            ("聚會回贈", .social),
            ("聚餐回贈", .social),
            ("派對回贈", .social),
            ("送禮回贈", .social),
            ("送禮退回", .social),
            ("生日禮物退款", .social),
            ("生日禮物退回", .social),
            ("生日禮物回贈", .social),
            ("聖誕禮物退款", .social),
            ("團年飯回贈", .social),
            ("團年飯退回", .social),
            ("夾錢退款", .social),
            ("夾錢回贈", .social),
            ("喜酒退款", .social),
            ("同學會費退款", .social),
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

    func testParseSocialSweepCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("社交工資 HKD 25,000.00 已入賬",
             2500000, "社交工資", .salary, .income),
            ("派對公司獎金 HKD 5,000.00 已入賬",
             500000, "派對公司獎金", .salary, .income),
            ("派對統籌工資 HKD 18,000.00 已入賬",
             1800000, "派對統籌工資", .salary, .income),
            ("活動司儀工資 HKD 3,000.00 已入賬",
             300000, "活動司儀工資", .salary, .income),
            ("利是回贈 HKD 30.00 已入賬",
             3000, "利是回贈", .social, .income),
            ("生日禮物退款 HKD 380.00 已入賬",
             38000, "生日禮物退款", .social, .income),
            ("聚會回贈 HKD 20.00 已入賬",
             2000, "聚會回贈", .social, .income),
            ("夾錢退款 HKD 200.00 已入賬",
             20000, "夾錢退款", .social, .income),
            // 明講已付款賺回贈係買嘢支出，唔係收入。
            ("派對買生日禮物回贈積分 HKD 380.00 已付款",
             38000, "派對", .social, .expense),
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

    // MARK: - 待繳／未清／逾期／預算／累計／待領：錢未郁唔入帳

    func testSocialNoticeGapsIgnored() {
        let ignored = [
            "利是待繳 HKD 500.00",
            "利是未清 HKD 500.00",
            "利是逾期 HKD 500.00",
            "聚會待繳 HKD 680.00",
            "聚會未清 HKD 680.00",
            "聚會逾期 HKD 680.00",
            "派對逾期 HKD 880.00",
            "送禮待繳 HKD 380.00",
            "送禮預算 HKD 2,000.00",
            "生日禮物預算 HKD 1,000.00",
            "團年飯預算 HKD 5,000.00",
            "團年飯待繳 HKD 3,800.00",
            "夾錢待繳 HKD 200.00",
            "夾錢未清 HKD 200.00",
            "聚餐預算 HKD 3,000.00",
            "累計派對開支 HKD 8,000.00",
            "累計送禮開支 HKD 6,000.00",
            "派對退款待收 HKD 300.00",
            "利是退款待收 HKD 500.00",
            "社交津貼申請中 HKD 1,000.00",
            "開工利是待領 HKD 500.00",
            "開工利是申請中 HKD 500.00",
            "待收開工利是 HKD 500.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／統籌工資分類建議

    func testCSVSocialSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,30.00,HKD,30.00,利是回贈,銀行,,,,,,,利是回贈
        2026-09-02 12:00,income,380.00,HKD,380.00,生日禮物退款,銀行,,,,,,,生日禮物退款
        2026-09-03 12:00,income,200.00,HKD,200.00,夾錢退款,銀行,,,,,,,夾錢退款
        2026-09-04 12:00,income,300.00,HKD,300.00,聚餐退款,銀行,,,,,,,聚餐退款
        2026-09-05 12:00,income,500.00,HKD,500.00,利是退回,銀行,,,,,,,利是退回
        2026-09-06 12:00,income,25000.00,HKD,25000.00,社交工資,銀行,,,,,,,社交工資
        2026-09-07 12:00,income,5000.00,HKD,5000.00,派對公司獎金,銀行,,,,,,,派對公司獎金
        2026-09-08 12:00,income,18000.00,HKD,18000.00,活動統籌工資,銀行,,,,,,,活動統籌工資
        2026-09-09 12:00,income,3000.00,HKD,3000.00,活動司儀工資,銀行,,,,,,,活動司儀工資
        2026-09-10 12:00,expense,8000.00,HKD,8000.00,派對場地租金,銀行,,,,,,,派對場地租金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .social, .social, .social, .social,
            .social, .salary, .salary, .salary,
            .salary, .misc
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 回贈／社交工資問法唔俾開支主題搶走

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

    func testLocalAISocialSweepRouting() {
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
            txn("利是", 50000, .expense, .social),
            txn("聚餐", 68000, .expense, .social),
            txn("收利是", 50000, .income, .social),
            txn("利是回贈", 3000, .income, .social),
            txn("聚會回贈", 2000, .income, .social),
            txn("夾錢退款", 20000, .income, .social),
            txn("社交工資", 2500000, .income, .salary),
            txn("派對公司獎金", 500000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 收利是主題總額 500＋30＋20＋200＝750，
        // 唔係社交開支 1,180。
        XCTAssertTrue(answer("今年利是回贈幾多？").contains("HKD 750.00"),
                      "實際：\(answer("今年利是回贈幾多？"))")
        XCTAssertTrue(answer("今年派對回贈幾多？").contains("HKD 750.00"),
                      "實際：\(answer("今年派對回贈幾多？"))")
        XCTAssertTrue(answer("今年夾錢退款幾多？").contains("HKD 750.00"),
                      "實際：\(answer("今年夾錢退款幾多？"))")
        // 社交工資／派對公司獎金問法唔俾社交開支
        // 主題搶走答 1,180。
        XCTAssertFalse(answer("今年社交工資幾多？").contains("HKD 1,180.00"),
                       "實際：\(answer("今年社交工資幾多？"))")
        XCTAssertFalse(answer("今年派對公司獎金幾多？").contains("HKD 1,180.00"),
                       "實際：\(answer("今年派對公司獎金幾多？"))")
    }
}
