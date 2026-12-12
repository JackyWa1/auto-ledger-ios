import XCTest
@testable import AutoLedgerHK

/// Round41 compile sweep 修 Round40：供應商存入／到帳
/// ／轉入守衛（保費存入／到帳、車保轉入、外傭保險存
/// 入以前判做俾出去嘅支出）、「退回」同各類保險退款
/// 複合詞（車保退回／醫療保險退回／寵物保險退款／學
/// 校保險退款以前判做支出商戶）、商戶簡寫複合詞（保
/// 險顧問經紀代理費、團體醫療保險、續期附加保費、保
/// 單行政費、退保退款、理賠款、保單派息、住院醫療意
/// 外賠償、收保險賠償、保險工資收入、理財顧問佣金）、
/// 保險逾期待繳未清／續保車保外傭保險報價／理賠核保
/// 申請中／累計預計待收賠償通知、LocalAI 退回期滿生
/// 存金保單派息住院賠償索償同保險顧問費手機婚禮法律
/// 保險問法路由、CSV 保險複合分類名同保險工資收入建
/// 議薪金。
final class Round41HKInsuranceSweepTests: XCTestCase {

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
        // 存入／到帳／轉入同入賬一樣係供應商收入，捷徑
        // fallback 唔可以當俾出去嘅支出；裸簡寫照舊唔
        // 係收入。
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保費存入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保費到帳"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保費轉入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("醫療保險存入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("車保轉入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("外傭保險存入"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("保費"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "保費存入", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "保費到帳", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "車保轉入", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "外傭保險存入", message: ""))
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "保費",
                message: "保費 HKD 1,200.00 存入"),
            .home)
        // 保費轉入係外部收入，唔係強轉賬字眼，唔填轉
        // 賬目的地。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "保費 HKD 1,200.00 轉入"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "保費",
            message: "保費 HKD 1,200.00 轉入"))
        // 退回／退款複合詞係收入，唔係支出商戶，分類
        // 跟返保險性質。
        let refunds: [(String, ExpenseCategory)] = [
            ("車保退回", .transport),
            ("醫療保險退回", .medical),
            ("寵物保險退款", .misc),
            ("家居保險退回", .home),
            ("旅遊保險退款", .home),
            ("人壽保險退回", .home),
            ("意外保險退款", .home),
            ("學生保險退回", .education),
            ("學校保險退款", .education),
        ]
        for (merchant, expected) in refunds {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
    }

    // MARK: - parse() 商戶簡寫複合詞

    func testParseMerchantShorthandCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("保費 HKD 1,200.00 存入",
             120000, "保費", .home, .income),
            ("保費 HKD 1,200.00 到帳",
             120000, "保費", .home, .income),
            ("醫療保險 HKD 850.00 存入",
             85000, "醫療保險", .medical, .income),
            ("車保 HKD 8,000.00 轉入",
             800000, "車保", .transport, .income),
            ("外傭保險 HKD 500.00 存入",
             50000, "外傭保險", .home, .income),
            ("車保退回 HKD 1,000.00",
             100000, "車保退回", .transport, .income),
            ("醫療保險退回 HKD 2,000.00 已入賬",
             200000, "醫療保險退回", .medical, .income),
            ("寵物保險退款 HKD 300.00 已入賬",
             30000, "寵物保險退款", .misc, .income),
            ("學校保險退款 HKD 500.00 已入賬",
             50000, "學校保險退款", .education, .income),
            ("退保退款 HKD 50,000.00 已入賬",
             5000000, "退保退款", .home, .income),
            ("理賠款 HKD 20,000.00 已入賬",
             2000000, "理賠款", .home, .income),
            ("保單派息 HKD 3,000.00 已入賬",
             300000, "保單派息", .home, .income),
            ("住院賠償 HKD 5,000.00 已入賬",
             500000, "住院賠償", .medical, .income),
            ("醫療賠償 HKD 5,000.00 已入賬",
             500000, "醫療賠償", .medical, .income),
            ("意外賠償 HKD 10,000.00 已入賬",
             1000000, "意外賠償", .home, .income),
            ("收保險賠償 HKD 50,000.00 已入賬",
             5000000, "收保險賠償", .home, .income),
            // 保險顧問／經紀／代理費係俾出去嘅開支，商
            // 戶抽全名，唔係佣金收入。
            ("保險顧問費 HKD 3,000.00 已付款",
             300000, "保險顧問費", .home, .expense),
            ("保險經紀費 HKD 3,000.00 已付款",
             300000, "保險經紀費", .home, .expense),
            ("保險代理費 HKD 3,000.00 已付款",
             300000, "保險代理費", .home, .expense),
            ("團體醫療保險 HKD 2,000.00 已扣賬",
             200000, "團體醫療保險", .medical, .expense),
            ("續期保費 HKD 1,200.00 已扣賬",
             120000, "續期保費", .home, .expense),
            ("附加保費 HKD 200.00 已扣賬",
             20000, "附加保費", .home, .expense),
            ("保單行政費 HKD 100.00 已扣賬",
             10000, "保單行政費", .home, .expense),
            // 保險薪金複合詞商戶抽全名，分類歸薪金唔歸
            // 家居。
            ("保險工資 HKD 60,000.00 已入賬",
             6000000, "保險工資", .salary, .income),
            ("保險收入 HKD 60,000.00 已入賬",
             6000000, "保險收入", .salary, .income),
            ("理財顧問佣金 HKD 10,000.00 已入賬",
             1000000, "理財顧問佣金", .salary, .income),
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

    // MARK: - 逾期待繳未清／報價／申請中／累計預計待收通知

    func testInsuranceNoticeGapsIgnored() {
        let ignored = [
            "保費逾期 HKD 1,200.00",
            "逾期保費 HKD 1,200.00",
            "保險費待繳 HKD 1,200.00",
            "待繳保費 HKD 1,200.00",
            "待繳保險費 HKD 1,200.00",
            "保費未清 HKD 1,200.00",
            "續保報價 HKD 8,000.00",
            "車保報價 HKD 8,000.00",
            "外傭保險報價 HKD 500.00",
            "理賠申請中 HKD 50,000.00",
            "核保申請中 HKD 1,200.00",
            "累計賠償 HKD 50,000.00",
            "累計理賠 HKD 50,000.00",
            "預計賠償 HKD 50,000.00",
            "預計理賠 HKD 50,000.00",
            "待收賠償 HKD 50,000.00",
            "待收理賠 HKD 50,000.00",
            "續保預算 HKD 12,000.00",
            "保險費預算 HKD 12,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫報價同已付款車保，入帳付款嗰筆，
        // 唔揀報價雙重計算。
        switch BankMessageParser.parse(
            "車保報價 HKD 10,000.00，車保 HKD 8,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 800000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "車保")
            XCTAssertEqual(parsed.category, .transport)
        }
        // 明細同時寫累計賠償同已入賬保險賠償，入帳實
        // 收嗰筆，唔揀累計快照爆數。
        switch BankMessageParser.parse(
            "累計賠償 HKD 50,000.00，保險賠償 HKD 5,000.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.merchant, "保險賠償")
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 分類建議補漏

    func testCSVInsuranceSuggestionGaps() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,3000.00,HKD,3000.00,保險顧問費,銀行,,,,,,,保險顧問費
        2026-09-02 12:00,expense,1200.00,HKD,1200.00,續保費,銀行,,,,,,,續保費
        2026-09-03 12:00,income,50000.00,HKD,50000.00,退保退款,銀行,,,,,,,退保退款
        2026-09-04 12:00,income,20000.00,HKD,20000.00,理賠款,銀行,,,,,,,理賠款
        2026-09-05 12:00,income,3000.00,HKD,3000.00,保單派息,銀行,,,,,,,保單派息
        2026-09-06 12:00,income,5000.00,HKD,5000.00,住院賠償,銀行,,,,,,,住院賠償
        2026-09-07 12:00,income,2000.00,HKD,2000.00,醫療保險退回,銀行,,,,,,,醫療保險退回
        2026-09-08 12:00,income,1000.00,HKD,1000.00,車保退回,銀行,,,,,,,車保退回
        2026-09-09 12:00,income,300.00,HKD,300.00,寵物保險退款,銀行,,,,,,,寵物保險退款
        2026-09-10 12:00,income,500.00,HKD,500.00,學生保險退款,銀行,,,,,,,學生保險退款
        2026-09-11 12:00,income,60000.00,HKD,60000.00,保險工資,銀行,,,,,,,保險工資
        2026-09-12 12:00,income,10000.00,HKD,10000.00,理財顧問佣金,銀行,,,,,,,理財顧問佣金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 12)
        let expected: [ExpenseCategory] = [
            .home, .home, .home, .home, .home, .medical,
            .medical, .transport, .misc, .education,
            .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 問法路由補漏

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

    func testLocalAIInsuranceQuestionRouting() {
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
            seedTxn(date(2026, 12, 5), merchant: "保險顧問費",
                    amountMinor: 300000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 6), merchant: "手機保險",
                    amountMinor: 50000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 6), merchant: "婚禮保險",
                    amountMinor: 100000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 7), merchant: "保費",
                    amountMinor: 120000, direction: .expense,
                    category: .home),
            // 稅款唔計入保險主題。
            seedTxn(date(2026, 12, 7), merchant: "稅款",
                    amountMinor: 800000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "保險賠償",
                    amountMinor: 5000000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 8), merchant: "車保退回",
                    amountMinor: 100000, direction: .income,
                    category: .transport),
            seedTxn(date(2026, 12, 9), merchant: "醫療保險退回",
                    amountMinor: 200000, direction: .income,
                    category: .medical),
            seedTxn(date(2026, 12, 9), merchant: "期滿金",
                    amountMinor: 2000000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 10), merchant: "生存金",
                    amountMinor: 500000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 10), merchant: "保單派息",
                    amountMinor: 300000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 10), merchant: "住院賠償",
                    amountMinor: 400000, direction: .income,
                    category: .medical),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 保險開支主題總額 5,700（保險顧問費 3,000＋
        // 手機保險 500＋婚禮保險 1,000＋保費 1,200）；
        // 稅款唔計入。
        XCTAssertTrue(answer("今年保險顧問費幾多？")
            .contains("HKD 5,700.00"))
        XCTAssertTrue(answer("今年手機保險幾多？")
            .contains("HKD 5,700.00"))
        XCTAssertTrue(answer("今年婚禮保險幾多？")
            .contains("HKD 5,700.00"))
        XCTAssertTrue(answer("今年法律保險幾多？")
            .contains("HKD 5,700.00"))
        // 保險賠償主題總額 85,000（保險賠償 50,000＋
        // 車保退回 1,000＋醫療保險退回 2,000＋期滿金
        // 20,000＋生存金 5,000＋保單派息 3,000＋住院
        // 賠償 4,000）。
        XCTAssertTrue(answer("今年車保退回幾多？")
            .contains("HKD 85,000.00"))
        XCTAssertTrue(answer("今年期滿金幾多？")
            .contains("HKD 85,000.00"))
        XCTAssertTrue(answer("今年生存金幾多？")
            .contains("HKD 85,000.00"))
        XCTAssertTrue(answer("今年保單派息幾多？")
            .contains("HKD 85,000.00"))
        XCTAssertTrue(answer("今年住院賠償幾多？")
            .contains("HKD 85,000.00"))
        XCTAssertTrue(answer("今年索償幾多？")
            .contains("HKD 85,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "今年保險顧問費幾多？"))
    }
}
