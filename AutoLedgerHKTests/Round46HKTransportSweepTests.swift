import XCTest
@testable import AutoLedgerHK

/// Round46 compile sweep 修 Round45：品牌／票證「退
/// 回」複合詞（港鐵退回／巴士退回／全月通退回以前靠
/// 裸退回先判到、商戶抽剩品牌名）、港鐵巴士的士工
/// 資／司機佣金／巴士收入俾品牌字眼判做交通支出、
/// 「港鐵退款／小巴租金」商戶簡寫抽唔到成個複合詞、
/// 車費待繳／月票未付逾期／申請中／補貼待領／退款
/// 待收提早入帳、CSV 退回複合分類名建議、LocalAI
/// 月票退回／港鐵退款問法俾開支主題搶走。
final class Round46HKTransportSweepTests: XCTestCase {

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

    // MARK: - 退回複合詞係收入，跟返交通

    func testTransportReturnCompounds() {
        for merchant in ["港鐵退回", "九巴退回", "巴士退回",
                         "小巴退回", "電車退回", "的士退回",
                         "渡輪退回", "高鐵退回", "車票退回",
                         "全月通退回", "都會票退回"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .transport, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
    }

    // MARK: - 工資／佣金／營運收入歸薪金，唔俾品牌搶走

    func testTransportWagesAndOperatorIncome() {
        for merchant in ["港鐵工資", "巴士工資", "的士工資",
                         "小巴工資", "司機佣金", "司機獎金",
                         "巴士收入", "小巴收入", "港鐵收入"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 營運租金照舊雜費，唔俾工資修法影響。
        for merchant in ["的士租金", "小巴租金", "車隊租金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
    }

    // MARK: - parse() 商戶複合詞抽取＋方向

    func testParseMerchantCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // Round45 預期商戶「港鐵退款」，以前抽剩「港鐵」。
            ("港鐵退款 HKD 12.50 已入賬",
             1250, "港鐵退款", .transport, .income),
            ("港鐵退回 HKD 12.50 已入賬",
             1250, "港鐵退回", .transport, .income),
            ("巴士退回 HKD 9.80 已入賬",
             980, "巴士退回", .transport, .income),
            ("小巴租金 HKD 8,000.00 已付款",
             800000, "小巴租金", .misc, .expense),
            ("港鐵工資 HKD 30,000.00 已入賬",
             3000000, "港鐵工資", .salary, .income),
            ("的士工資 HKD 18,000.00",
             1800000, "的士工資", .salary, .income),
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

    // MARK: - 待繳／未付／申請中／待領／待收：錢未郁唔入帳

    func testTransportNoticeGapsIgnored() {
        let ignored = [
            "車費待繳 HKD 12.50",
            "月票待繳 HKD 430.00",
            "月票未付 HKD 430.00",
            "月票逾期 HKD 430.00",
            "車費未清 HKD 12.50",
            "月票申請中 HKD 430.00",
            "交通補貼待領 HKD 400.00",
            "車費退款待收 HKD 12.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 退回／品牌／租金／工資分類建議

    func testCSVTransportSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,12.00,HKD,12.00,車費退回,銀行,,,,,,,車費退回
        2026-09-02 12:00,income,12.50,HKD,12.50,港鐵退款,銀行,,,,,,,港鐵退款
        2026-09-03 12:00,expense,12.00,HKD,12.00,專線小巴,銀行,,,,,,,專線小巴
        2026-09-04 12:00,expense,800.00,HKD,800.00,交通開支,銀行,,,,,,,交通開支
        2026-09-05 12:00,expense,5000.00,HKD,5000.00,的士租金,銀行,,,,,,,的士租金
        2026-09-06 12:00,income,18000.00,HKD,18000.00,司機工資,銀行,,,,,,,司機工資
        2026-09-07 12:00,income,600.00,HKD,600.00,乘車津貼,銀行,,,,,,,乘車津貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        let expected: [ExpenseCategory] = [
            .transport, .transport, .transport, .transport,
            .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 退款問法唔俾開支主題搶走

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

    func testLocalAITransportRefundRouting() {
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
                 _ direction: TransactionDirection) -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 5), amountMinor: amountMinor,
                currencyCode: "HKD", direction: direction,
                merchant: merchant, category: .transport,
                fingerprint: UUID().uuidString, source: .manual,
                status: .confirmed, accountName: "銀行", note: "")
        }
        let transactions = [
            txn("港鐵", 20000, .expense),
            txn("車費退款", 1200, .income),
            txn("月票退回", 1200, .income),
            txn("港鐵退款", 600, .income),
            txn("MTR refund", 500, .income),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 退款主題總額 12＋12＋6＋5＝35，唔係交通開支 200。
        XCTAssertTrue(answer("今年月票退回幾多？").contains("HKD 35.00"),
                      "實際：\(answer("今年月票退回幾多？"))")
        XCTAssertTrue(answer("今年港鐵退款幾多？").contains("HKD 35.00"),
                      "實際：\(answer("今年港鐵退款幾多？"))")
        XCTAssertTrue(answer("今年港鐵幾多？").contains("HKD 200.00"),
                      "實際：\(answer("今年港鐵幾多？"))")
    }
}
