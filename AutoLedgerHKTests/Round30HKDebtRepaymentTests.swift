import XCTest
@testable import AutoLedgerHK

/// Round30：香港債務償還（還卡數／找卡數、私人／稅務／
/// 學生貸款供款、分期付款、結餘轉戶、財務費用／循環
/// 利息／遲繳費、朋友還錢）。分類慣例：唔開新分類，
/// 按性質分——還卡數／結餘轉戶係銀行→信用卡轉賬歸
/// 其他（簽賬嗰陣已入支出，唔雙重計算）、貸款供款／
/// 分期／財務費用係支出歸其他（學生貸款還款歸教育，
/// 跟 Round20）、朋友還錢／還款回贈係收入歸其他。
/// 以前嘅缺口：「還卡數」冇「還款」字眼唔算強轉賬、
/// 私人貸款還款判做信用卡轉賬（欠款無端端減）、循環
/// 利息俾裸「利息」判做收入、貸款批核／放款幾十萬
/// 入帳爆數、供款未繳／卡數到期提早入帳。
final class Round30HKDebtRepaymentTests: XCTestCase {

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

    private func assertCategories(
        _ cases: [(String, ExpenseCategory)],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant, file: file, line: line)
        }
    }

    // MARK: - 債務收支按性質分類

    func testDebtMerchantsByNature() {
        assertCategories([
            // 還卡數／結餘轉戶／貸款供款／分期／費用／
            // 朋友還錢：其他。學生貸款還款：教育。
            ("還卡數", .other), ("找卡數", .other),
            ("卡數", .other), ("信用卡還款", .other),
            ("結餘轉戶", .other), ("債務重組", .other),
            ("私人貸款還款", .other), ("稅務貸款還款", .other),
            ("財務公司還款", .other), ("貸款供款", .other),
            ("分期付款", .other), ("免息分期", .other),
            ("財務費用", .other), ("循環利息", .other),
            ("現金透支利息", .other), ("遲繳費", .other),
            ("貸款利息", .other), ("朋友還錢", .other),
            ("還款回贈", .other),
            ("學生貸款還款", .education), ("學貸還款", .education),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 按揭／裝修貸款照舊家居、車貸照舊交通、強積金
            // 分期提取照舊其他、惠康照舊超市、誠品照舊教育。
            ("按揭還款", .home), ("裝修貸款還款", .home),
            ("車貸", .transport), ("汽車貸款", .transport),
            ("惠康", .supermarket), ("誠品書店", .education),
        ])
        // 商戶名優先過全文：惠康買嘢順便提卡數照歸超市、
        // 誠品買債務書照歸教育（跟 Round18–29 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "買嘢 HKD 200.00 已付款，商戶：惠康，順便提卡數"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "債務書 HKD 180.00 已付款，商戶：誠品書店"),
            .education)
        // 貸款顧問費收入係自由工作收入，唔係貸款供款。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "貸款顧問費收入",
                message: "貸款顧問費收入 HKD 8,000.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("還卡數 HKD 8,000.00 已扣賬", .other),
            ("私人貸款還款 HKD 5,000.00 已扣賬", .other),
            ("學生貸款還款 HKD 1,500.00 已扣賬", .education),
            ("循環利息 HKD 320.00 已扣賬", .other),
            ("朋友還錢 HKD 500.00 已入賬", .other),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 貸款供款／財務費用係支出商戶；還卡數／結餘轉戶／
        // 朋友還錢唔係。
        for merchant in ["私人貸款還款", "分期付款", "財務費用",
                         "循環利息", "遲繳費"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["還卡數", "卡數", "結餘轉戶",
                         "朋友還錢", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("朋友還錢"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("還款回贈"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("財務費用退款"))
        // 裸還卡數／供款／循環利息唔係收入，捷徑 fallback
        // 唔可以因為「利息」字眼當收入。
        for title in ["還卡數", "私人貸款還款", "循環利息",
                      "貸款利息", "財務費用"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 還卡數／結餘轉戶係自己戶口搬移，係強轉賬字眼；
        // 貸款供款／財務費用轉賬成功係俾外人嘅錢，唔係；
        // 信用卡還款照舊係。
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "還卡數 HKD 8,000.00 已扣賬"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "結餘轉戶 HKD 30,000.00 已扣賬"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "私人貸款還款 HKD 5,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "財務費用 HKD 450.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 還卡數／結餘轉戶填銀行 → 信用卡；貸款供款／
        // 財務費用唔填目的地（唔好入信用卡戶口減欠款）。
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "還卡數",
            message: "還卡數 HKD 8,000.00 已扣賬")?.source, "銀行")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "還卡數",
            message: "還卡數 HKD 8,000.00 已扣賬")?.destination, "信用卡")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "結餘轉戶",
            message: "結餘轉戶 HKD 30,000.00 已扣賬")?.destination, "信用卡")
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "私人貸款還款",
            message: "私人貸款還款 HKD 5,000.00 已扣賬"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "財務費用",
            message: "財務費用 HKD 450.00 已扣賬"))
    }

    // MARK: - parse() 端到端

    func testParseDebtEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 還卡數已扣賬係轉賬唔係支出；裸卡數簡寫預設還卡數。
            ("還卡數 HKD 8,000.00 已扣賬",
             800000, "還卡數", .other, .transfer),
            ("卡數 HKD 8,000.00",
             800000, "卡數", .other, .transfer),
            ("找卡數 HKD 3,500.00 轉賬成功",
             350000, "找卡數", .other, .transfer),
            // 還款完成順帶提最低還款額：揀還款金額。
            ("還卡數 HKD 8,000.00 已扣賬，最低還款額 HKD 400.00",
             800000, "還卡數", .other, .transfer),
            // 貸款供款係支出，唔係信用卡轉賬；轉賬成功都係。
            ("私人貸款還款 HKD 5,000.00 已扣賬",
             500000, "私人貸款還款", .other, .expense),
            ("稅務貸款還款 HKD 3,000.00 轉賬成功",
             300000, "稅務貸款還款", .other, .expense),
            ("學生貸款還款 HKD 1,500.00 已扣賬",
             150000, "學生貸款還款", .education, .expense),
            ("分期付款 HKD 1,000.00 已扣賬",
             100000, "分期付款", .other, .expense),
            // 結餘轉戶係轉賬；之後每月供款係支出。
            ("結餘轉戶 HKD 30,000.00 已扣賬",
             3000000, "結餘轉戶", .other, .transfer),
            ("結餘轉戶還款 HKD 2,500.00 已扣賬",
             250000, "結餘轉戶還款", .other, .expense),
            // 財務費用／循環利息／遲繳費係支出，唔係收入。
            ("財務費用 HKD 450.00 已扣賬",
             45000, "財務費用", .other, .expense),
            ("循環利息 HKD 320.00",
             32000, "循環利息", .other, .expense),
            ("遲繳費 HKD 300.00 已扣賬",
             30000, "遲繳費", .other, .expense),
            // 費用退款係收入，跟返其他分類。
            ("財務費用退款 HKD 450.00 已入賬",
             45000, "財務費用", .other, .income),
            // 朋友還錢／還款回贈係收入。
            ("朋友還錢 HKD 500.00 已入賬",
             50000, "朋友還錢", .other, .income),
            ("還款回贈 HKD 100.00 已入賬",
             10000, "還款回贈", .other, .income),
            // 明細本金／利息／還款總額／尚欠結餘揀還款總額。
            ("貸款還款明細：本金 HKD 4,200.00，利息 HKD 800.00，還款總額 HKD 5,000.00 已扣賬，尚欠結餘 HKD 95,000.00",
             500000, "貸款還款", .other, .expense),
            ("Credit card repayment HKD 5,000.00 debited, merchant: Credit Card",
             500000, "Credit Card", .other, .transfer),
            // 按揭／裝修貸款還款照舊家居支出，唔俾債務判斷吞咗。
            ("按揭還款 HKD 18,500.00 已扣賬",
             1850000, "按揭還款", .home, .expense),
            ("裝修貸款還款 HKD 4,000.00 已扣賬",
             400000, "裝修貸款還款", .home, .expense),
            // 零售商戶優先：惠康買嘢順便提卡數照歸超市支出。
            ("買嘢 HKD 200.00 已付款，商戶：惠康，順便提卡數",
             20000, "惠康", .supermarket, .expense),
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

    // MARK: - 批核放款／到期未繳／結欠／推廣：錢未郁唔入帳

    func testDebtNoticesAndPromoIgnored() {
        let ignored = [
            // 貸款批核／放款額唔係收入亦唔係支出。
            "私人貸款已批核 HKD 200,000.00",
            "私人貸款放款 HKD 200,000.00 已存入戶口",
            "稅務貸款已批出 HKD 80,000.00",
            "私人貸款已批核，每月還款 HKD 5,000.00",
            // 供款未繳／卡數到期／還款日提醒係未俾嘅錢。
            "私人貸款供款 HKD 5,000.00 未繳",
            "卡數到期 HKD 8,000.00，請於月底前還款",
            "還款日提醒：貸款供款 HKD 5,000.00",
            "信用卡結單：最低還款額 HKD 400.00，到期日2027-01-01",
            // 結欠快照唔係交易。
            "信用卡結欠 HKD 8,000.00",
            // 真推廣照忽略，貸款字眼唔可以做免死金牌。
            "私人貸款優惠 HKD 200,000.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已扣賬嗰筆順帶提下期到期都照入，唔俾通知判斷吞咗。
        switch BankMessageParser.parse(
            "私人貸款還款 HKD 5,000.00 已扣賬，下期供款到期請繳付") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .other)
        }
        // 批核後真供款扣賬照入，唔俾批核判斷吞咗。
        switch BankMessageParser.parse(
            "私人貸款已批核後首期供款 HKD 5,000.00 已扣賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .other)
        }
    }

    // MARK: - CSV 匯入：債務分類預設建議按性質分

    func testCSVDebtCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,5000.00,HKD,5000.00,私人貸款,銀行,,,,,,,私人貸款還款
        2026-12-02 12:00,transfer,8000.00,HKD,8000.00,卡數,銀行,信用卡,8000.00,HKD,,,,還卡數
        2026-12-03 12:00,expense,1000.00,HKD,1000.00,分期付款,銀行,,,,,,,分期付款
        2026-12-04 12:00,expense,450.00,HKD,450.00,財務費用,銀行,,,,,,,財務費用
        2026-12-05 12:00,transfer,30000.00,HKD,30000.00,結餘轉戶,銀行,信用卡,30000.00,HKD,,,,結餘轉戶
        2026-12-06 12:00,expense,1500.00,HKD,1500.00,學生貸款還款,銀行,,,,,,,學生貸款還款
        2026-12-07 12:00,expense,8000.00,HKD,8000.00,卡數,銀行,,,,,,,還卡數
        2026-12-08 12:00,expense,30000.00,HKD,30000.00,結餘轉戶,銀行,,,,,,,結餘轉戶
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .other, .other, .other, .other, .other, .education,
            .other, .other
        ]
        // Round31 compile sweep 修正：transfer 行 resolveCategory
        // 跟既有慣例固定回 (.other, "轉賬")（ChingCSVImportTests
        // 同 Round29 sweep 已鎖定），唔會行到 suggestedMap；
        // suggestedMap 嘅「卡數／結餘轉戶 → 其他」要靠上面
        // expense 行先測到。
        let expectedCustomNames = ["", "轉賬", "", "", "轉賬", "", "", ""]
        for ((row, category), customName) in zip(zip(rows, expected),
                                                 expectedCustomNames) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, customName, row.categoryName)
        }
        // 用戶已有自訂「私人貸款」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "私人貸款", icon: "💳", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "私人貸款")
    }

    // MARK: - 統計：還卡數轉賬唔計收支、供款費用支出、朋友還錢收入

    func testDebtStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(800000, "還卡數", .transfer, .other),
            txn(500000, "私人貸款還款", .expense, .other),
            txn(45000, "財務費用", .expense, .other),
            txn(50000, "朋友還錢", .income, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 50000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 545000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .other)
        XCTAssertEqual(categories.first?.total, 545000)
    }

    // MARK: - LocalAI：還卡數／貸款還款／財務費用主題總額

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
                         category: ExpenseCategory,
                         status: TransactionStatus = .confirmed,
                         note: String = "") -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual, status: status,
            accountName: "銀行", note: note)
    }

    /// 合成帳本（「今日」2026-12-13）：今年還卡數 13,000
    /// （1 月 8,000＋12 月 5,000，待確認／未來日期／貸款
    /// 供款唔計）；今年貸款還款 8,000（稅務貸款 3,000＋
    /// 私人貸款 5,000）；財務費用 450。正職薪金唔計入。
    func testLocalAIDebtTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "還卡數",
                    amountMinor: 800000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "信用卡還款",
                    amountMinor: 500000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "還卡數",
                    amountMinor: 800000, direction: .transfer,
                    category: .other, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "還卡數",
                    amountMinor: 800000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 1, 15), merchant: "稅務貸款還款",
                    amountMinor: 300000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "私人貸款還款",
                    amountMinor: 500000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "財務費用",
                    amountMinor: 45000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let card = answer("今年還卡數幾多？")
        XCTAssertTrue(card.contains("HKD 13,000.00") && card.contains("2 筆"),
                      "實際：\(card)")
        let loan = answer("今年貸款還款幾多？")
        XCTAssertTrue(loan.contains("HKD 8,000.00") && loan.contains("2 筆"),
                      "實際：\(loan)")
        XCTAssertTrue(answer("今個月貸款還款幾多？").contains("HKD 5,000.00"))
        XCTAssertTrue(answer("今年財務費用幾多？").contains("HKD 450.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年還卡數幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年貸款還款幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much credit card repayments this year?")
                .contains("HKD 13,000.00"))
    }
}
