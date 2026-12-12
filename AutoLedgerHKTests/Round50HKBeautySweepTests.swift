import XCTest
@testable import AutoLedgerHK

/// Round50 compile sweep 修 Round49：品牌工資／收
/// 入／佣金／獎金俾品牌字眼判做美容支出、剪髮
/// facial 美甲脫毛香水回贈同品牌回贈退回判做支
/// 出、美甲脫毛待繳未清逾期／退款待收／津貼待領
/// 申請中提早入帳、CSV 回贈退回品牌全名商用工資
/// 建議缺失、LocalAI 美容回贈剪髮回贈問法俾開支
/// 主題搶走、Sephora 問法認唔到窄主題。靜態掃
/// 描：括號平衡、suggestedMap 冇重複 key、冇重複
/// test 名。
final class Round50HKBeautySweepTests: XCTestCase {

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

    // MARK: - 工資／收入／佣金／獎金歸薪金，唔俾品牌搶走

    func testBeautyWagesAndBrandIncome() {
        for merchant in ["資生堂工資", "資生堂收入",
                         "資生堂薪金", "雅詩蘭黛工資",
                         "雅詩蘭黛收入", "蘭蔻工資",
                         "植村秀工資", "歐萊雅工資",
                         "Sephora收入", "Sephora薪金",
                         "Sephora佣金", "Sephora獎金",
                         "美甲師工資", "美甲師佣金",
                         "美甲師獎金", "理髮師薪金",
                         "理髮師工資", "理髮師收入",
                         "美容院佣金", "美容院獎金",
                         "髮廊佣金", "髮廊獎金",
                         "化妝師獎金", "美容中心工資",
                         "美容中心收入", "美甲店工資",
                         "美甲店收入", "髮型屋工資",
                         "髮型屋收入"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["美容院租金", "髮廊租金",
                         "美甲店租金", "美容院人工",
                         "髮廊人工", "美甲店人工"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 美容院收到療程入賬照舊美容，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "美容院", message: "美容療程已入賬"),
            .beauty)
    }

    // MARK: - 回贈／退回複合詞係收入，跟返開支分類

    func testBeautyRebateAndReturnCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("剪髮回贈", .beauty),
            ("facial回贈", .beauty),
            ("美甲回贈", .beauty),
            ("脫毛回贈", .beauty),
            ("染髮回贈", .beauty),
            ("染髮退回", .beauty),
            ("護膚品回贈", .beauty),
            ("香水回贈", .beauty),
            ("Sephora回贈", .beauty),
            ("Sephora退回", .beauty),
            ("資生堂回贈", .beauty),
            ("資生堂退回", .beauty),
            ("雅詩蘭黛退款", .beauty),
            ("雅詩蘭黛回贈", .beauty),
            ("蘭蔻退款", .beauty),
            ("美容套票退回", .beauty),
            ("美容套票回贈", .beauty),
            ("療程回贈", .beauty),
            ("醫美退款", .beauty),
            ("醫美回贈", .beauty),
            ("美容院退款", .beauty),
            ("美容院回贈", .beauty),
            ("髮廊退款", .beauty),
            ("髮廊回贈", .beauty),
            ("髮型屋退款", .beauty),
            ("紋眉退款", .beauty),
            ("種睫毛退款", .beauty),
            ("化妝退款", .beauty),
            ("美妝回贈", .beauty),
            ("精華回贈", .beauty),
            ("面膜回贈", .beauty),
            ("纖體退款", .beauty),
            ("洗剪吹退款", .beauty),
            ("電髮退款", .beauty),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 買嘢明講已付款賺回贈照舊支出，唔俾通用回
        // 贈 fallback 判做收入。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Sephora",
                message: "Sephora買香水回贈積分 HKD 680.00 已付款"),
            .beauty)
    }

    // MARK: - parse() 商戶複合詞抽取＋方向

    func testParseBeautySweepCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("資生堂工資 HKD 25,000.00 已入賬",
             2500000, "資生堂", .salary, .income),
            ("美甲師工資 HKD 18,000.00 已入賬",
             1800000, "美甲師工資", .salary, .income),
            ("剪髮回贈 HKD 30.00 已入賬",
             3000, "剪髮回贈", .beauty, .income),
            ("Sephora回贈 HKD 50.00 已入賬",
             5000, "Sephora回贈", .beauty, .income),
            ("香水回贈 HKD 50.00 已入賬",
             5000, "香水回贈", .beauty, .income),
            ("資生堂退回 HKD 880.00 已入賬",
             88000, "資生堂退回", .beauty, .income),
            ("美容補貼 HKD 1,000.00 已入賬",
             100000, "美容補貼", .salary, .income),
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

    func testBeautyNoticeGapsIgnored() {
        let ignored = [
            "美甲待繳 HKD 380.00",
            "脫毛待繳 HKD 1,200.00",
            "美甲未清 HKD 380.00",
            "脫毛未清 HKD 1,200.00",
            "美甲逾期 HKD 380.00",
            "facial未清 HKD 680.00",
            "facial逾期 HKD 680.00",
            "美容套票待繳 HKD 5,000.00",
            "facial退款待收 HKD 680.00",
            "美甲退款待收 HKD 380.00",
            "脫毛退款待收 HKD 1,200.00",
            "理髮津貼待領 HKD 500.00",
            "美容津貼申請中 HKD 500.00",
            "待收美容補貼 HKD 1,000.00",
            "美甲預算 HKD 1,000.00",
            "脫毛預算 HKD 2,000.00",
            "累計美甲開支 HKD 3,000.00",
            "累計脫毛開支 HKD 5,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／退回／品牌／商用／工資分類建議

    func testCSVBeautySweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,30.00,HKD,30.00,剪髮回贈,銀行,,,,,,,剪髮回贈
        2026-09-02 12:00,income,50.00,HKD,50.00,Sephora回贈,銀行,,,,,,,Sephora回贈
        2026-09-03 12:00,income,880.00,HKD,880.00,資生堂退回,銀行,,,,,,,資生堂退回
        2026-09-04 12:00,income,680.00,HKD,680.00,美容院退款,銀行,,,,,,,美容院退款
        2026-09-05 12:00,expense,680.00,HKD,680.00,Sephora,銀行,,,,,,,Sephora
        2026-09-06 12:00,expense,20000.00,HKD,20000.00,美甲店租金,銀行,,,,,,,美甲店租金
        2026-09-07 12:00,income,25000.00,HKD,25000.00,資生堂工資,銀行,,,,,,,資生堂工資
        2026-09-08 12:00,income,18000.00,HKD,18000.00,美甲師工資,銀行,,,,,,,美甲師工資
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .beauty, .beauty, .beauty, .beauty,
            .beauty, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 回贈／Sephora 問法唔俾開支主題搶走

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

    func testLocalAIBeautySweepRouting() {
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
            txn("Sephora", 68000, .expense, .beauty),
            txn("資生堂", 88000, .expense, .beauty),
            txn("剪髮", 22000, .expense, .beauty),
            txn("美容回贈", 5000, .income, .beauty),
            txn("剪髮回贈", 3000, .income, .beauty),
            txn("美容退款", 2000, .income, .beauty),
            txn("資生堂工資", 2500000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 美容退款主題總額 50＋30＋20＝100，唔係開支。
        XCTAssertTrue(answer("今年美容回贈幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年美容回贈幾多？"))")
        XCTAssertTrue(answer("今年剪髮回贈幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年剪髮回贈幾多？"))")
        // Sephora 問法認到品牌窄主題：Sephora 680
        // ＋資生堂 880，唔包剪髮 220。
        XCTAssertTrue(answer("今年Sephora幾多？").contains("HKD 1,560.00"),
                      "實際：\(answer("今年Sephora幾多？"))")
        // 資生堂工資問法唔俾美容開支主題搶走答
        // 1,560。
        XCTAssertFalse(answer("今年資生堂工資幾多？").contains("HKD 1,560.00"),
                       "實際：\(answer("今年資生堂工資幾多？"))")
    }
}
