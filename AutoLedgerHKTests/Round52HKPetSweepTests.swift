import XCTest
@testable import AutoLedgerHK

/// Round52 compile sweep 修 Round51：品牌機構工
/// 資／收入／佣金／獎金俾寵物字眼判做雜費支
/// 出、毛孩絕育狗牌貓砂回贈退回 looksLikeIncome
/// 認唔到、買貓糧明講已付款賺回贈俾回贈詞判做
/// 收入、毛孩絕育待繳未清逾期／毛孩預算累計提
/// 早入帳、CSV 回贈退回品牌工資建議缺失、
/// LocalAI 毛孩回贈問法俾開支主題搶走、寵物國
/// 度問法認唔到窄主題、裸「寵物國度工資」抽唔
/// 到商戶。靜態掃描：括號平衡、suggestedMap 冇
/// 重複 key、冇重複 test 名。
final class Round52HKPetSweepTests: XCTestCase {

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

    // MARK: - 工資／收入／佣金／獎金歸薪金，唔俾寵物搶走

    func testPetWagesAndBrandIncome() {
        for merchant in ["寵物國度工資", "寵物國度收入",
                         "寵物國度佣金", "寵物國度獎金",
                         "愛護動物協會工資",
                         "愛護動物協會收入",
                         "SPCA工資", "SPCA收入",
                         "城大動物醫療中心工資",
                         "Royal Canin工資",
                         "漁護署工資", "漁護署收入",
                         "寵物保姆佣金", "寵物保姆獎金",
                         "放狗佣金", "獸醫佣金",
                         "寵物美容師佣金",
                         "小佩工資", "小佩收入",
                         "小佩佣金", "小佩獎金",
                         "寵物國度薪金", "寵物工資",
                         "寵物訓練師工資",
                         "Q-PETS佣金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["寵物店租金", "獸醫診所租金",
                         "寵物店人工", "獸醫診所人工"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 寵物店收到貓糧入賬照舊雜費，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "寵物店", message: "貓糧已入賬"),
            .misc)
    }

    // MARK: - 回贈／退回複合詞係收入，跟返開支分類

    func testPetRebateAndReturnCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("毛孩回贈", .misc),
            ("毛孩退回", .misc),
            ("毛孩退款", .misc),
            ("絕育退款", .misc),
            ("絕育回贈", .misc),
            ("狗牌退款", .misc),
            ("貓砂回贈", .misc),
            ("貓砂退回", .misc),
            ("寵物寄宿回贈", .misc),
            ("寵物酒店回贈", .misc),
            ("小佩退回", .misc),
            ("寵物用品回贈", .misc),
            ("貓糧回贈", .misc),
            ("獸醫回贈", .misc),
            ("狗糧回贈", .misc),
            ("狗糧退回", .misc),
            ("小佩回贈", .misc),
            ("寵物國度回贈", .misc),
            ("寵物醫療退款", .misc),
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

    func testParsePetSweepCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("寵物國度工資 HKD 25,000.00 已入賬",
             2500000, "寵物國度工資", .salary, .income),
            ("愛護動物協會工資 HKD 28,000.00 已入賬",
             2800000, "愛護動物協會工資", .salary, .income),
            ("毛孩回贈 HKD 30.00 已入賬",
             3000, "毛孩回贈", .misc, .income),
            ("絕育退款 HKD 500.00 已入賬",
             50000, "絕育退款", .misc, .income),
            // 裸品牌名抽到商戶，唔跌做未知商戶。
            ("寵物國度 HKD 268.00 已扣賬",
             26800, "寵物國度", .misc, .expense),
            ("寵物補貼 HKD 1,000.00 已入賬",
             100000, "寵物補貼", .salary, .income),
            ("狗糧回贈 HKD 20.00 已入賬",
             2000, "狗糧回贈", .misc, .income),
            ("獸醫工資 HKD 60,000.00 已入賬",
             6000000, "獸醫工資", .salary, .income),
            // 明講已付款賺回贈係買嘢支出，唔係收入。
            ("寵物店買貓糧回贈積分 HKD 180.00 已付款",
             18000, "寵物店", .misc, .expense),
            ("小佩買貓砂回贈積分 HKD 120.00 已付款",
             12000, "小佩", .misc, .expense),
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

    // MARK: - 待繳／未清／逾期／預算／累計：錢未郁唔入帳

    func testPetNoticeGapsIgnored() {
        let ignored = [
            "毛孩待繳 HKD 680.00",
            "毛孩未清 HKD 680.00",
            "毛孩逾期 HKD 680.00",
            "絕育待繳 HKD 2,800.00",
            "絕育未清 HKD 2,800.00",
            "貓糧未清 HKD 180.00",
            "貓糧逾期 HKD 180.00",
            "寵物退款待收 HKD 200.00",
            "毛孩預算 HKD 2,000.00",
            "絕育預算 HKD 3,000.00",
            "累計毛孩開支 HKD 6,000.00",
            "累計寵物開支 HKD 8,000.00",
            "寵物津貼申請中 HKD 1,000.00",
            "狗糧待繳 HKD 200.00",
            "獸醫退款待收 HKD 850.00",
            "狗糧預算 HKD 500.00",
            "獸醫未付款 HKD 850.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／退回／品牌工資分類建議

    func testCSVPetSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,30.00,HKD,30.00,毛孩回贈,銀行,,,,,,,毛孩回贈
        2026-09-02 12:00,income,500.00,HKD,500.00,絕育退款,銀行,,,,,,,絕育退款
        2026-09-03 12:00,income,120.00,HKD,120.00,小佩退回,銀行,,,,,,,小佩退回
        2026-09-04 12:00,expense,268.00,HKD,268.00,寵物國度,銀行,,,,,,,寵物國度
        2026-09-05 12:00,expense,680.00,HKD,680.00,毛孩,銀行,,,,,,,毛孩
        2026-09-06 12:00,expense,30000.00,HKD,30000.00,寵物店租金,銀行,,,,,,,寵物店租金
        2026-09-07 12:00,income,25000.00,HKD,25000.00,寵物國度工資,銀行,,,,,,,寵物國度工資
        2026-09-08 12:00,income,28000.00,HKD,28000.00,愛護動物協會工資,銀行,,,,,,,愛護動物協會工資
        2026-09-09 12:00,income,20.00,HKD,20.00,狗糧回贈,銀行,,,,,,,狗糧回贈
        2026-09-10 12:00,income,30000.00,HKD,30000.00,小佩工資,銀行,,,,,,,小佩工資
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .misc, .misc, .misc, .misc,
            .misc, .misc, .salary, .salary,
            .misc, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 回贈／寵物國度問法唔俾開支主題搶走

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

    func testLocalAIPetSweepRouting() {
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
            txn("寵物國度", 26800, .expense, .misc),
            txn("小佩", 89900, .expense, .misc),
            txn("貓糧", 18000, .expense, .misc),
            txn("寵物退款", 5000, .income, .misc),
            txn("毛孩回贈", 3000, .income, .misc),
            txn("絕育退款", 2000, .income, .misc),
            txn("貓糧回贈", 1000, .income, .misc),
            txn("狗糧回贈", 1000, .income, .misc),
            txn("寵物國度工資", 2500000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 寵物退款主題總額 50＋30＋20＋10＋10＝
        // 120，唔係開支。
        XCTAssertTrue(answer("今年毛孩回贈幾多？").contains("HKD 120.00"),
                      "實際：\(answer("今年毛孩回贈幾多？"))")
        XCTAssertTrue(answer("今年絕育退款幾多？").contains("HKD 120.00"),
                      "實際：\(answer("今年絕育退款幾多？"))")
        XCTAssertTrue(answer("今年狗糧回贈幾多？").contains("HKD 120.00"),
                      "實際：\(answer("今年狗糧回贈幾多？"))")
        // 寵物國度問法認到品牌窄主題：寵物國度
        // 268＋小佩 899，唔包貓糧 180。
        XCTAssertTrue(answer("今年寵物國度幾多？").contains("HKD 1,167.00"),
                      "實際：\(answer("今年寵物國度幾多？"))")
        // 寵物國度工資問法唔俾寵物開支主題搶走答
        // 1,167。
        XCTAssertFalse(answer("今年寵物國度工資幾多？").contains("HKD 1,167.00"),
                       "實際：\(answer("今年寵物國度工資幾多？"))")
    }
}
