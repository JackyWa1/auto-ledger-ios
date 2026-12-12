import XCTest
@testable import AutoLedgerHK

/// Round42 compile sweep 修 Round41：供應商存入／到帳
/// ／轉入守衛（健身月費存入／到帳、瑜伽堂轉入以前判
/// 做俾出去嘅支出）、「退回」同各類健身退款複合詞
/// （健身月費退回／會籍退回／瑜伽退回／場地租用退回
/// 以前判做支出商戶）、LocalAI 退回健身退款問法路
/// 由、CSV 健身退回複合分類名建議娛樂。另修：健身
/// 月費退款等複合問法俾開支主題搶走、瑜伽導師收入
/// 俾瑜伽字眼搶做開支、健身工資收入教練佣金俾裸健
/// 身判娛樂支出、瑜伽健身堂費俾學校裸「堂費」搶做
/// 教育、兒童瑜伽班判娛樂、月費逾期待繳未清續會報
/// 價退款申請中待收退款提早入帳、場地租用費等商戶
/// 簡寫抽唔到、CSV 健身複合分類名建議。
final class Round42HKFitnessSweepTests: XCTestCase {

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

    // MARK: - 供應商存入／到帳／轉入守衛

    func testSupplierCreditedVariantsGuard() {
        for title in ["健身月費存入", "健身月費到帳",
                      "健身月費轉入", "瑜伽堂存入",
                      "瑜伽堂到帳", "場地租用存入"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: title, message: ""), title)
        }
        XCTAssertFalse(BankMessageParser.looksLikeIncome("健身月費"))
    }

    // MARK: - 退回複合詞係收入，跟返娛樂

    func testFitnessReturnCompounds() {
        for merchant in ["健身月費退回", "健身會籍退回",
                         "會籍退回", "會費退回", "瑜伽退回",
                         "瑜伽堂退回", "普拉提退回",
                         "私人教練退回", "場地租用退回",
                         "馬拉松報名退回"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .entertainment, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        let cases: [(String, Int, String)] = [
            ("健身月費退回 HKD 480.00 已入賬", 48000, "健身月費退回"),
            ("會籍退回 HKD 1,000.00", 100000, "會籍退回"),
            ("瑜伽退回 HKD 250.00 已入賬", 25000, "瑜伽退回"),
            ("健身月費 HKD 480.00 存入", 48000, "健身月費"),
            ("健身月費 HKD 480.00 到帳", 48000, "健身月費"),
        ]
        for (message, amountMinor, merchant) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, .income, message)
                XCTAssertEqual(parsed.merchant, merchant, message)
                XCTAssertEqual(parsed.category, .entertainment, message)
            }
        }
    }

    // MARK: - CSV 健身退回分類建議

    func testCSVFitnessReturnSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,480.00,HKD,480.00,健身月費退回,銀行,,,,,,,月費退回
        2026-09-02 12:00,income,1000.00,HKD,1000.00,會籍退回,銀行,,,,,,,會籍退回
        2026-09-03 12:00,income,250.00,HKD,250.00,瑜伽退回,銀行,,,,,,,瑜伽退回
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 3)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .entertainment, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - 堂費唔俾學校裸「堂費」搶走、兒童班教育

    func testClassFeesAndChildrenClasses() {
        for merchant in ["瑜伽堂費", "健身堂費",
                         "普拉提堂費", "教練堂費"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .entertainment, merchant)
        }
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "兒童瑜伽班", message: ""),
            .education)
        // 健身工資／收入／教練佣金係薪金，唔係娛樂支出。
        for merchant in ["健身工資", "健身收入", "教練佣金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
    }

    // MARK: - parse() 商戶簡寫複合詞

    func testParseMerchantShorthandCompounds() {
        let cases: [(String, Int, String, ExpenseCategory,
                     TransactionDirection)] = [
            ("場地租用費 HKD 59.00 已付款",
             5900, "場地租用費", .entertainment, .expense),
            ("健身堂費 HKD 300.00 已付款",
             30000, "健身堂費", .entertainment, .expense),
            ("瑜伽堂費 HKD 250.00 已付款",
             25000, "瑜伽堂費", .entertainment, .expense),
            ("普拉提退款 HKD 350.00 已入賬",
             35000, "普拉提退款", .entertainment, .income),
            ("私人教練退款 HKD 600.00 已入賬",
             60000, "私人教練退款", .entertainment, .income),
            ("兒童瑜伽班 HKD 800.00 已付款",
             80000, "兒童瑜伽班", .education, .expense),
            ("健身工資 HKD 60,000.00 已入賬",
             6000000, "健身工資", .salary, .income),
            ("健身收入 HKD 60,000.00 已入賬",
             6000000, "健身收入", .salary, .income),
            ("教練佣金 HKD 10,000.00 已入賬",
             1000000, "教練佣金", .salary, .income),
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

    // MARK: - 逾期待繳未清／續會報價／申請中／待收退款通知

    func testFitnessNoticeGapsIgnored() {
        let ignored = [
            "健身月費逾期 HKD 480.00",
            "逾期健身月費 HKD 480.00",
            "會費逾期 HKD 480.00",
            "健身月費未清 HKD 480.00",
            "會費未清 HKD 480.00",
            "健身費待繳 HKD 480.00",
            "會費待繳 HKD 480.00",
            "待繳會費 HKD 480.00",
            "續會報價 HKD 12,000.00",
            "場地租用報價 HKD 59.00",
            "健身退款申請中 HKD 480.00",
            "會籍退款申請中 HKD 1,000.00",
            "待收健身退款 HKD 480.00",
            "待收會籍退款 HKD 1,000.00",
            "累計瑜伽開支 HKD 6,000.00",
            "預計瑜伽費 HKD 6,000.00",
            // Round43 sweep：冇健身名詞嘅通知複合詞入口。
            "逾期會費 HKD 480.00",
            "續會提醒 HKD 480.00",
            "賽事抽籤 HKD 500.00",
            "場地租用申請審批 HKD 59.00",
            "會籍總額 HKD 12,000.00",
            "預繳會費總額 HKD 12,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫續會報價同已付款月費，入帳付款嗰
        // 筆，唔揀報價雙重計算。
        switch BankMessageParser.parse(
            "續會報價 HKD 12,000.00，健身月費 HKD 480.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 48000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "健身月費")
            XCTAssertEqual(parsed.category, .entertainment)
        }
    }

    // MARK: - CSV 健身複合分類名建議

    func testCSVFitnessSuggestionGaps() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,4800.00,HKD,4800.00,健身年費退款,銀行,,,,,,,年費退款
        2026-09-02 12:00,income,350.00,HKD,350.00,普拉提退款,銀行,,,,,,,普拉提退款
        2026-09-03 12:00,expense,59.00,HKD,59.00,場地租用,銀行,,,,,,,場地租用
        2026-09-04 12:00,expense,300.00,HKD,300.00,健身堂費,銀行,,,,,,,健身堂費
        2026-09-05 12:00,expense,1000.00,HKD,1000.00,入會費,銀行,,,,,,,入會費
        2026-09-06 12:00,expense,199.00,HKD,199.00,啞鈴,銀行,,,,,,,啞鈴
        2026-09-07 12:00,expense,12000.00,HKD,12000.00,普拉提導師課程,銀行,,,,,,,導師課程
        2026-09-08 12:00,expense,500.00,HKD,500.00,運動復康,銀行,,,,,,,運動復康
        2026-09-09 12:00,income,60000.00,HKD,60000.00,健身工資,銀行,,,,,,,健身工資
        2026-09-10 12:00,expense,800.00,HKD,800.00,兒童瑜伽班,銀行,,,,,,,兒童瑜伽班
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .entertainment, .entertainment, .entertainment,
            .entertainment, .entertainment, .shopping,
            .education, .medical, .salary, .education
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 健身退款複合問法路由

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
                         category: ExpenseCategory) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual,
            accountName: "銀行")
    }

    func testLocalAIFitnessQuestionRouting() {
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
            seedTxn(date(2026, 12, 5), merchant: "健身月費",
                    amountMinor: 48000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 6), merchant: "場地租用費",
                    amountMinor: 5900, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 6), merchant: "保齡球場",
                    amountMinor: 12000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 7), merchant: "家教會費",
                    amountMinor: 10000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 8), merchant: "健身月費退款",
                    amountMinor: 48000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 9), merchant: "普拉提退款",
                    amountMinor: 35000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 9), merchant: "瑜伽導師收入",
                    amountMinor: 800000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 健身退款主題總額 830（月費退款 480＋普拉提
        // 退款 350）；複合問法唔好答健身開支總額。
        XCTAssertTrue(answer("今年健身月費退款幾多？")
            .contains("HKD 830.00"))
        XCTAssertTrue(answer("今年普拉提退款幾多？")
            .contains("HKD 830.00"))
        XCTAssertTrue(answer("今年私人教練退款幾多？")
            .contains("HKD 830.00"))
        // 健身開支主題總額 659（月費 480＋場地租用費
        // 59＋保齡球場 120）；家教會費唔計入。
        XCTAssertTrue(answer("今年健身開支幾多？")
            .contains("HKD 659.00"))
        XCTAssertTrue(answer("今年場地租用幾多？")
            .contains("HKD 59.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "今年健身月費退款幾多？"))
    }
}
