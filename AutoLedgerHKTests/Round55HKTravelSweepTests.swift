import XCTest
@testable import AutoLedgerHK

/// Round55 compile sweep 修 Round54：旅行旅遊酒
/// 店航空公司國泰旅行社工資佣金獎金俾旅行字眼
/// 判做旅行支出、航班高鐵票船票住宿訂房郵輪自
/// 由行 Klook 回贈 looksLikeIncome 認唔到（高
/// 鐵票船票俾 transportKind、Klook 俾
/// entertainmentKind 搶先判支出）、明講已付款
/// 賺回贈、旅行團住宿訂房待繳未清逾期／預算累
/// 計／旅遊津貼申請中提早入帳、CSV 回贈工資佣
/// 金建議缺失、LocalAI 旅行回贈問法俾旅行開支
/// 主題搶走、旅行工資問法認唔到排除、裸「旅行
/// 團回贈／高鐵票回贈」抽唔到成個商戶。靜態掃
/// 描：括號平衡、suggestedMap 冇重複 key、冇
/// 重複 test 名。
final class Round55HKTravelSweepTests: XCTestCase {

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

    // MARK: - 工資／佣金／獎金歸薪金，唔俾旅行搶走

    func testTravelWagesAndRoleIncome() {
        for merchant in ["旅行工資", "旅行佣金",
                         "旅行獎金", "旅遊工資",
                         "旅遊佣金", "旅遊獎金",
                         "酒店佣金", "航空公司佣金",
                         "航空公司獎金", "國泰工資",
                         "國泰佣金", "旅行社獎金",
                         "旅遊公司佣金", "旅遊公司獎金",
                         "領隊獎金", "機師佣金",
                         "郵輪工資", "Klook工資",
                         "Klook佣金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["旅行社租金", "酒店租金",
                         "航空公司租金", "企業旅遊費"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 酒店收到訂房費入賬照舊娛樂，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "酒店訂房", message: "酒店訂房 HKD 2,400.00 已入賬"),
            .entertainment)
        // 導遊收入照舊薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "導遊收入", message: ""),
            .salary)
    }

    // MARK: - 回贈複合詞係收入，跟返旅行分類

    func testTravelRebateCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("航班回贈", .transport),
            ("高鐵票回贈", .transport),
            ("船票回贈", .transport),
            ("租車回贈", .transport),
            ("國泰回贈", .transport),
            ("旅行團回贈", .entertainment),
            ("住宿回贈", .entertainment),
            ("訂房回贈", .entertainment),
            ("民宿回贈", .entertainment),
            ("郵輪回贈", .entertainment),
            ("景點門票回贈", .entertainment),
            ("自由行回贈", .entertainment),
            ("Klook回贈", .entertainment),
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

    // MARK: - 明講已付款賺回贈係支出，唔係收入

    func testTravelPaidEarnRebateIsExpense() {
        switch BankMessageParser.parse("機票 HKD 3,800.00 已付款賺回贈") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 380000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "機票")
            XCTAssertEqual(parsed.category, .transport)
        }
        switch BankMessageParser.parse("酒店費 HKD 2,400.00 已付款賺回贈") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 240000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "酒店費")
            XCTAssertEqual(parsed.category, .entertainment)
        }
        // 裸回贈簡寫抽成個商戶，方向收入。
        switch BankMessageParser.parse("旅行團回贈 HKD 500.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 50000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.merchant, "旅行團回贈")
            XCTAssertEqual(parsed.category, .entertainment)
        }
        switch BankMessageParser.parse("高鐵票回贈 HKD 100.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 10000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.merchant, "高鐵票回贈")
            XCTAssertEqual(parsed.category, .transport)
        }
    }

    // MARK: - 待繳／預算／津貼申請中：錢未郁唔入帳

    func testTravelSweepNoticesIgnored() {
        let ignored = [
            "旅行團待繳 HKD 8,800.00",
            "住宿待繳 HKD 2,400.00",
            "訂房待繳 HKD 2,400.00",
            "郵輪未清 HKD 12,000.00",
            "旅行團預算 HKD 20,000.00",
            "住宿預算 HKD 5,000.00",
            "累計酒店開支 HKD 30,000.00",
            "累計旅行團開支 HKD 30,000.00",
            "旅遊津貼申請中 HKD 1,000.00",
            "出差津貼申請中 HKD 2,000.00",
            "待收出差津貼 HKD 2,000.00",
            "旅遊補貼待領 HKD 1,000.00",
            "旅行團退款待收 HKD 8,800.00",
            "住宿退款待收 HKD 2,400.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／工資佣金分類建議

    func testCSVTravelSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,500.00,HKD,500.00,旅行團回贈,銀行,,,,,,,旅行團回贈
        2026-09-02 12:00,income,200.00,HKD,200.00,住宿回贈,銀行,,,,,,,住宿回贈
        2026-09-03 12:00,income,100.00,HKD,100.00,高鐵票回贈,銀行,,,,,,,高鐵票回贈
        2026-09-04 12:00,income,25000.00,HKD,25000.00,旅行工資,銀行,,,,,,,旅行工資
        2026-09-05 12:00,income,3000.00,HKD,3000.00,酒店佣金,銀行,,,,,,,酒店佣金
        2026-09-06 12:00,income,5000.00,HKD,5000.00,國泰工資,銀行,,,,,,,國泰工資
        2026-09-07 12:00,income,18000.00,HKD,18000.00,旅遊工資,銀行,,,,,,,旅遊工資
        2026-09-08 12:00,expense,15000.00,HKD,15000.00,旅行社租金,銀行,,,,,,,旅行社租金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .entertainment, .entertainment, .transport,
            .salary, .salary, .salary, .salary,
            .misc
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 回贈／旅行工資問法唔俾開支主題搶走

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

    func testLocalAITravelSweepRouting() {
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
            txn("機票", 380000, .expense, .transport),
            txn("酒店費", 240000, .expense, .entertainment),
            txn("旅行團", 880000, .expense, .entertainment),
            txn("機票退款", 80000, .income, .transport),
            txn("旅行團回贈", 50000, .income, .entertainment),
            txn("住宿回贈", 20000, .income, .entertainment),
            txn("Klook回贈", 5000, .income, .entertainment),
            txn("旅行工資", 2500000, .income, .salary),
            txn("酒店佣金", 300000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 旅行退款主題總額 800＋500＋200＝1,500，
        // 唔係旅行開支 15,000。
        XCTAssertTrue(answer("今年旅行團回贈幾多？").contains("HKD 1,500.00"),
                      "實際：\(answer("今年旅行團回贈幾多？"))")
        XCTAssertTrue(answer("今年住宿回贈幾多？").contains("HKD 1,500.00"),
                      "實際：\(answer("今年住宿回贈幾多？"))")
        XCTAssertTrue(answer("今年Klook回贈幾多？").contains("HKD 50.00"),
                      "實際：\(answer("今年Klook回贈幾多？"))")
        // 旅行工資／酒店佣金問法唔俾旅行開支主題
        // 搶走答 15,000。
        XCTAssertFalse(answer("今年旅行工資幾多？").contains("HKD 15,000.00"),
                       "實際：\(answer("今年旅行工資幾多？"))")
        XCTAssertFalse(answer("今年酒店佣金幾多？").contains("HKD 15,000.00"),
                       "實際：\(answer("今年酒店佣金幾多？"))")
    }
}
