import XCTest
@testable import AutoLedgerHK

/// Round40 compile sweep 修 Round39：供應商存入／到帳
/// ／轉入守衛（律師費存入／到帳、殯儀費存入、學校雜
/// 費存入以前判做俾出去嘅支出）、「退回」退款寫法
/// （法庭費退回／調解費退回／律師訂金退款以前判做支
/// 出商戶）、商戶簡寫複合詞（法律諮詢顧問、律師會年
/// 費、離婚家事訴訟、審裁處法院費、調解仲裁員費、保
/// 釋擔保金、清盤呈請、律師費收入、法援資助、收賠償
/// 金）、法律待繳未付／預算報價／申請中／累計通知、
/// LocalAI 退回退款／法援資助／出庭保釋金問法路由、
/// CSV 法律複合分類名同律師工資收入建議薪金。
final class Round40HKLegalSweepTests: XCTestCase {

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
        XCTAssertTrue(BankMessageParser.looksLikeIncome("律師費存入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("律師費到帳"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("律師費轉入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("殯儀費存入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("學校雜費存入"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("律師費"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "律師費存入", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "律師費到帳", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "殯儀費存入", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "學校雜費存入", message: ""))
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "律師費",
                message: "律師費 HKD 20,000.00 存入"),
            .other)
        // 律師費轉入係外部收入，唔係強轉賬字眼，唔填轉
        // 賬目的地。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "律師費 HKD 20,000.00 轉入"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "律師費",
            message: "律師費 HKD 20,000.00 轉入"))
        // 退回寫法係收入，唔係支出商戶。
        for merchant in ["法庭費退回", "調解費退回",
                         "仲裁費退回", "訴訟費退回",
                         "法律顧問費退回", "律師訂金退款"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .other, merchant)
        }
    }

    // MARK: - parse() 商戶簡寫複合詞

    func testParseMerchantShorthandCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("律師費 HKD 20,000.00 存入",
             2000000, "律師費", .other, .income),
            ("律師費 HKD 20,000.00 到帳",
             2000000, "律師費", .other, .income),
            ("律師費 HKD 20,000.00 轉入",
             2000000, "律師費", .other, .income),
            ("殯儀費 HKD 30,000.00 存入",
             3000000, "殯儀費", .social, .income),
            ("學校雜費 HKD 800.00 存入",
             80000, "學校雜費", .education, .income),
            ("法庭費退回 HKD 1,000.00",
             100000, "法庭費退回", .other, .income),
            ("調解費退回 HKD 3,000.00 已入賬",
             300000, "調解費退回", .other, .income),
            ("律師訂金退款 HKD 10,000.00 已入賬",
             1000000, "律師訂金退款", .other, .income),
            ("收賠償金 HKD 50,000.00 已入賬",
             5000000, "收賠償金", .other, .income),
            ("法援資助 HKD 10,000.00 已入賬",
             1000000, "法援資助", .other, .income),
            ("收到遺贈 HKD 100,000.00 已入賬",
             10000000, "收到遺贈", .other, .income),
            ("法律諮詢 HKD 3,000.00 已付款",
             300000, "法律諮詢", .other, .expense),
            ("法律顧問 HKD 3,000.00 已付款",
             300000, "法律顧問", .other, .expense),
            ("律師會年費 HKD 6,000.00 已付款",
             600000, "律師會年費", .other, .expense),
            ("離婚訴訟費 HKD 20,000.00 已付款",
             2000000, "離婚訴訟費", .other, .expense),
            ("家事訴訟費 HKD 20,000.00 已付款",
             2000000, "家事訴訟費", .other, .expense),
            ("小額錢債費 HKD 100.00 已付款",
             10000, "小額錢債費", .other, .expense),
            ("土地審裁處費 HKD 1,000.00 已付款",
             100000, "土地審裁處費", .other, .expense),
            ("高等法院費 HKD 1,000.00 已付款",
             100000, "高等法院費", .other, .expense),
            ("調解員費 HKD 3,000.00 已付款",
             300000, "調解員費", .other, .expense),
            ("仲裁員費 HKD 10,000.00 已付款",
             1000000, "仲裁員費", .other, .expense),
            ("保釋擔保金 HKD 10,000.00 已付款",
             1000000, "保釋擔保金", .other, .expense),
            ("清盤呈請費 HKD 10,000.00 已付款",
             1000000, "清盤呈請費", .other, .expense),
            ("傳票費 HKD 500.00 已付款",
             50000, "傳票費", .other, .expense),
            // 律師薪金複合詞商戶抽全名，分類歸薪金唔歸其他。
            ("律師費收入 HKD 60,000.00 已入賬",
             6000000, "律師費收入", .salary, .income),
            ("法律顧問費收入 HKD 60,000.00 已入賬",
             6000000, "法律顧問費收入", .salary, .income),
            ("律師工資 HKD 60,000.00 已入賬",
             6000000, "律師工資", .salary, .income),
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

    // MARK: - 待繳未付／預算報價／申請中／累計通知

    func testLegalNoticeGapsIgnored() {
        let ignored = [
            "律師費待繳 HKD 20,000.00",
            "訴訟費待繳 HKD 5,000.00",
            "法庭費待繳 HKD 1,000.00",
            "調解費待繳 HKD 3,000.00",
            "訴訟費未付 HKD 5,000.00",
            "法庭費未付 HKD 1,000.00",
            "調解費未付 HKD 3,000.00",
            "訴訟費預算 HKD 50,000.00",
            "調解費預算 HKD 10,000.00",
            "仲裁費預算 HKD 30,000.00",
            "調解費報價 HKD 3,000.00",
            "仲裁費報價 HKD 10,000.00",
            "遺囑費報價 HKD 8,000.00",
            "賠償金申請中 HKD 50,000.00",
            "和解金申請中 HKD 30,000.00",
            "保釋金申請中 HKD 10,000.00",
            "累計賠償金 HKD 50,000.00",
            "累計調解費 HKD 9,000.00",
            "累計法庭費 HKD 3,000.00",
            "預計調解費 HKD 3,000.00",
            "待收和解金 HKD 30,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款調解費，入帳付款嗰筆，
        // 唔揀預算雙重計算。
        switch BankMessageParser.parse(
            "調解費預算 HKD 10,000.00，調解費 HKD 3,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 300000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "調解費")
            XCTAssertEqual(parsed.category, .other)
        }
    }

    // MARK: - CSV 分類建議補漏

    func testCSVLegalSuggestionGaps() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,3000.00,HKD,3000.00,法律諮詢費,銀行,,,,,,,法律諮詢費
        2026-09-02 12:00,expense,10000.00,HKD,10000.00,律師訂金,銀行,,,,,,,律師訂金
        2026-09-03 12:00,expense,8000.00,HKD,8000.00,遺囑費,銀行,,,,,,,遺囑費
        2026-09-04 12:00,income,1000.00,HKD,1000.00,法庭費退回,銀行,,,,,,,法庭費退回
        2026-09-05 12:00,income,3000.00,HKD,3000.00,調解費退回,銀行,,,,,,,調解費退回
        2026-09-06 12:00,income,60000.00,HKD,60000.00,律師工資,銀行,,,,,,,律師工資
        2026-09-07 12:00,income,60000.00,HKD,60000.00,律師費收入,銀行,,,,,,,律師費收入
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        let expected: [ExpenseCategory] = [
            .other, .other, .other, .other, .other,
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

    func testLocalAILegalQuestionRouting() {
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
            seedTxn(date(2026, 12, 5), merchant: "律師費",
                    amountMinor: 2000000, direction: .expense,
                    category: .other),
            // 出庭費／律師會年費／法律諮詢費以前唔計入
            // 法律主題。
            seedTxn(date(2026, 12, 6), merchant: "出庭費",
                    amountMinor: 500000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "律師會年費",
                    amountMinor: 600000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "法律諮詢費",
                    amountMinor: 300000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "保釋金",
                    amountMinor: 1000000, direction: .expense,
                    category: .other),
            // 稅款唔計入法律主題。
            seedTxn(date(2026, 12, 7), merchant: "稅款",
                    amountMinor: 800000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "賠償金",
                    amountMinor: 5000000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "法庭費退回",
                    amountMinor: 100000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 9), merchant: "調解費退回",
                    amountMinor: 300000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 9), merchant: "律師訂金退款",
                    amountMinor: 1000000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "法援資助",
                    amountMinor: 200000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "保釋金退款",
                    amountMinor: 1000000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 法律開支主題總額 44,000（律師費 20,000＋出庭
        // 費 5,000＋律師會年費 6,000＋法律諮詢費 3,000
        // ＋保釋金 10,000）；稅款唔計入。
        XCTAssertTrue(answer("今年法律諮詢幾多？")
            .contains("HKD 44,000.00"))
        XCTAssertTrue(answer("今年出庭費幾多？")
            .contains("HKD 44,000.00"))
        XCTAssertTrue(answer("今年保釋金幾多？")
            .contains("HKD 44,000.00"))
        // 賠償金主題總額 76,000（賠償金 50,000＋法庭費
        // 退回 1,000＋調解費退回 3,000＋律師訂金退款
        // 10,000＋法援資助 2,000＋保釋金退款 10,000）。
        XCTAssertTrue(answer("今年法庭費退回幾多？")
            .contains("HKD 76,000.00"))
        XCTAssertTrue(answer("今年法援資助幾多？")
            .contains("HKD 76,000.00"))
        XCTAssertTrue(answer("今年保釋金退款幾多？")
            .contains("HKD 76,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "今年出庭費幾多？"))
    }
}
