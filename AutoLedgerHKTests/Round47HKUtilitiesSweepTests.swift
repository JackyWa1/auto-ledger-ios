import XCTest
@testable import AutoLedgerHK

/// Round47 compile sweep 修 Round46：CSV suggestedMap
/// 「上網費津貼」重複 key（dictionary literal 重複
/// key 係 Swift compile error）、中電港燈寬頻電訊工
/// 資收入佣金獎金俾品牌字眼判做家居支出、水費煤
/// 氣費上網費回贈判做支出、電費寬頻待繳未清逾期
/// 申請中補貼待領退款待收提早入帳、CSV 退回回贈
/// 品牌全名商用工資建議缺失、LocalAI 水費退回巴
/// 士退回煤氣問法俾開支主題搶走。
final class Round47HKUtilitiesSweepTests: XCTestCase {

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

    func testUtilitiesWagesAndOperatorIncome() {
        for merchant in ["中電工資", "港燈工資",
                         "香港寬頻工資", "寬頻公司工資",
                         "數碼通工資", "中電收入",
                         "港燈收入", "寬頻收入",
                         "電訊收入", "中電佣金",
                         "電訊佣金", "中電獎金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["商舖水電費", "電訊公司人工",
                         "寬頻公司人工"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 供應商收到電費照舊家居水電收入，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "電費", message: "電費 HKD 300.00 已入賬"),
            .home)
    }

    // MARK: - 回贈／退回複合詞係收入，跟返家居水電

    func testUtilitiesRebateAndReturnCompounds() {
        for merchant in ["水費回贈", "煤氣費回贈",
                         "上網費回贈", "中電退回",
                         "港燈退回", "香港寬頻退回"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .home, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
    }

    // MARK: - parse() 商戶複合詞抽取＋方向

    func testParseMerchantCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("中電工資 HKD 30,000.00 已入賬",
             3000000, "中電", .salary, .income),
            ("中電收入 HKD 30,000.00 已入賬",
             3000000, "中電", .salary, .income),
            ("水費回贈 HKD 50.00 已入賬",
             5000, "水費回贈", .home, .income),
            ("水費退款 HKD 50.00 已入賬",
             5000, "水費退款", .home, .income),
            ("電費回贈 HKD 80.00 已入賬",
             8000, "電費回贈", .home, .income),
            ("商舖電費 HKD 2,500.00 已付款",
             250000, "商舖電費", .misc, .expense),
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

    // MARK: - 待繳／未清／逾期／申請中／待領／待收：錢未郁唔入帳

    func testUtilitiesNoticeGapsIgnored() {
        let ignored = [
            "電費待繳 HKD 456.78",
            "寬頻待繳 HKD 298.00",
            "水費待繳 HKD 320.00",
            "電費未清 HKD 456.78",
            "寬頻未清 HKD 298.00",
            "寬頻逾期 HKD 298.00",
            "水費逾期 HKD 320.00",
            "電話費逾期 HKD 188.00",
            "上網費未付 HKD 298.00",
            "寬頻申請中 HKD 298.00",
            "電費補貼待領 HKD 1,000.00",
            "電費退款待收 HKD 200.00",
            "寬頻退款待收 HKD 298.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 退回／回贈／品牌／商用／工資分類建議

    func testCSVUtilitiesSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,200.00,HKD,200.00,電費退回,銀行,,,,,,,電費退回
        2026-09-02 12:00,income,80.00,HKD,80.00,電費回贈,銀行,,,,,,,電費回贈
        2026-09-03 12:00,expense,456.78,HKD,456.78,香港電燈,銀行,,,,,,,香港電燈
        2026-09-04 12:00,expense,298.00,HKD,298.00,寬頻月費,銀行,,,,,,,寬頻月費
        2026-09-05 12:00,expense,2500.00,HKD,2500.00,商舖電費,銀行,,,,,,,商舖電費
        2026-09-06 12:00,income,30000.00,HKD,30000.00,中電工資,銀行,,,,,,,中電工資
        2026-09-07 12:00,income,1600.00,HKD,1600.00,上網費津貼,銀行,,,,,,,上網費津貼
        2026-09-08 12:00,income,1000.00,HKD,1000.00,水費補貼,銀行,,,,,,,水費補貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .home, .home, .home, .home,
            .misc, .salary, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 退回／煤氣問法唔俾開支主題搶走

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

    func testLocalAIUtilitiesSweepRouting() {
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
            txn("電費", 20000, .expense, .home),
            txn("煤氣費", 21000, .expense, .home),
            txn("電費退款", 5000, .income, .home),
            txn("水費退回", 3000, .income, .home),
            txn("寬頻退回", 2000, .income, .home),
            txn("巴士", 10000, .expense, .transport),
            txn("巴士退回", 900, .income, .transport),
            txn("港鐵退款", 600, .income, .transport),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 水電退款主題總額 50＋30＋20＝100，唔係開支。
        XCTAssertTrue(answer("今年水費退回幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年水費退回幾多？"))")
        XCTAssertTrue(answer("今年寬頻退回幾多？").contains("HKD 100.00"),
                      "實際：\(answer("今年寬頻退回幾多？"))")
        // 煤氣問法只計煤氣費 210，唔俾全部水電總額答。
        XCTAssertTrue(answer("今年煤氣幾多？").contains("HKD 210.00"),
                      "實際：\(answer("今年煤氣幾多？"))")
        // 巴士退回問法計交通退款 9＋6＝15，唔係巴士開支。
        XCTAssertTrue(answer("今年巴士退回幾多？").contains("HKD 15.00"),
                      "實際：\(answer("今年巴士退回幾多？"))")
    }
}
