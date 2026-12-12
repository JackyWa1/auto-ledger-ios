import XCTest
@testable import AutoLedgerHK

/// Round29：香港緊急基金（存入／提取緊急基金、應急儲備、
/// 備用金、緊急援助金、基金利息、捐款）。分類慣例：唔開
/// 新分類，按性質分——存入／提取係自己戶口搬移當轉賬
/// （跟強積金提取／買入投資一致）歸其他、利息歸其他
/// （跟存款利息一致）、緊急援助金歸薪金（跟津貼一致）、
/// 捐款歸雜費（跟慈善捐款一致）。
/// 以前嘅缺口：「緊急／應急」全 repo 零命中——存入緊急
/// 基金已扣賬當支出、提取已入賬當收入、簡寫變轉賬待
/// 確認兼未知商戶、緊急援助金跌做其他、目標金額提早
/// 入帳。
final class Round29HKEmergencyFundTests: XCTestCase {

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

    // MARK: - 緊急基金收支按性質分類

    func testEmergencyFundMerchantsByNature() {
        assertCategories([
            // 存入／提取／裸名／利息：其他。
            ("存入緊急基金", .other), ("緊急基金", .other),
            ("應急基金", .other), ("緊急儲備", .other),
            ("應急儲備", .other), ("應急錢", .other),
            ("備用金", .other), ("緊急備用金", .other),
            ("緊急基金提取", .other), ("提取應急錢", .other),
            ("緊急基金利息", .other),
            // 緊急援助／救濟：薪金。捐款：雜費。
            ("緊急援助金", .salary), ("緊急救濟金", .salary),
            ("災後援助金", .salary),
            ("緊急基金捐款", .misc),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 緊急維修／醫療係真支出按性質分、緊急基金課程
            // 係教育、維修基金照舊家居（Round23）、惠康照舊
            // 超市。裸「緊急」唔可以搶走呢啲。
            ("緊急水喉維修", .home), ("緊急醫療費", .medical),
            ("緊急基金課程", .education), ("維修基金", .home),
            ("惠康", .supermarket), ("誠品書店", .education),
        ])
        // 商戶名優先過全文：惠康買應急錢包照歸超市、誠品
        // 買緊急基金書照歸教育（跟 Round18–28 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "應急錢包 HKD 200.00 已付款，商戶：惠康"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "緊急基金書 HKD 180.00 已付款，商戶：誠品書店"),
            .education)
        // 緊急基金顧問費收入係自由工作收入，唔係存錢轉賬。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "緊急基金顧問費收入",
                message: "緊急基金顧問費收入 HKD 8,000.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("存入緊急基金 HKD 5,000.00 已扣賬", .other),
            ("緊急基金提取 HKD 20,000.00 已入賬", .other),
            ("緊急援助金 HKD 10,000.00 已入賬", .salary),
            ("緊急基金利息 HKD 120.00 已入賬", .other),
            ("緊急基金捐款 HKD 500.00 轉賬成功", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 捐款係支出商戶；存入／提取／援助／利息唔係。
        XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
            merchant: "緊急基金捐款", message: ""))
        for merchant in ["存入緊急基金", "緊急基金提取", "緊急基金",
                         "緊急援助金", "緊急基金利息", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("緊急援助金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("緊急基金利息"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("緊急基金捐款退款"))
        // 裸存入／提取／捐款唔係收入，捷徑 fallback 唔可以
        // 因為「存入」字眼當收入。
        for title in ["存入緊急基金", "緊急基金提取", "緊急基金",
                      "緊急基金捐款"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 存入／提取係自己戶口搬移，係強轉賬字眼；援助金
        // 入賬／捐款轉賬成功係外部收支，唔係；信用卡還款
        // 照舊係。
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "存入緊急基金 HKD 5,000.00 已扣賬"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "緊急基金提取 HKD 20,000.00 已入賬"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "緊急援助金 HKD 10,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "緊急基金捐款 HKD 500.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 存入填銀行 → 緊急基金、提取填緊急基金 → 銀行
        // （應急錢正規化做緊急基金戶口）；援助／捐款唔填
        // 目的地。
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "存入緊急基金",
            message: "存入緊急基金 HKD 5,000.00 已扣賬")?.source, "銀行")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "存入緊急基金",
            message: "存入緊急基金 HKD 5,000.00 已扣賬")?.destination, "緊急基金")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "應急錢",
            message: "動用應急錢 HKD 8,000.00")?.source, "緊急基金")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "應急錢",
            message: "動用應急錢 HKD 8,000.00")?.destination, "銀行")
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "緊急援助金",
            message: "緊急援助金 HKD 10,000.00 已入賬"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "緊急基金捐款",
            message: "緊急基金捐款 HKD 500.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseEmergencyFundEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 存入已扣賬係轉賬唔係支出；裸名簡寫預設存入。
            ("存入緊急基金 HKD 5,000.00 已扣賬",
             500000, "存入緊急基金", .other, .transfer),
            ("緊急基金 HKD 5,000.00",
             500000, "緊急基金", .other, .transfer),
            ("每月緊急基金 HKD 3,000.00 轉賬成功",
             300000, "緊急基金", .other, .transfer),
            ("存入備用金 HKD 2,000.00 已扣賬",
             200000, "存入備用金", .other, .transfer),
            // 提取已入賬係轉賬唔係收入。
            ("提取緊急基金 HKD 20,000.00 已入賬",
             2000000, "提取緊急基金", .other, .transfer),
            ("動用應急錢 HKD 8,000.00",
             800000, "應急錢", .other, .transfer),
            // 援助金簡寫冇方向詞都係薪金收入；利息係其他收入。
            ("緊急援助金 HKD 10,000.00",
             1000000, "緊急援助金", .salary, .income),
            ("緊急救濟金 HKD 6,000.00 已入賬",
             600000, "緊急救濟金", .salary, .income),
            ("緊急基金利息 HKD 120.00 已入賬",
             12000, "緊急基金利息", .other, .income),
            // 捐款轉賬成功係俾外人嘅雜費支出，唔係轉賬。
            ("緊急基金捐款 HKD 500.00 轉賬成功",
             50000, "緊急基金捐款", .misc, .expense),
            ("捐俾緊急基金 HKD 500.00 已付款",
             50000, "緊急基金", .misc, .expense),
            // 捐款退款係收入，跟返雜費分類唔變薪金。
            ("緊急基金捐款退款 HKD 500.00 已入賬",
             50000, "緊急基金捐款", .misc, .income),
            // 明細目標／存入／結餘三個金額揀存入嗰筆。
            ("緊急基金明細：目標金額 HKD 180,000.00，存入緊急基金 HKD 5,000.00 已存入，緊急基金結餘 HKD 65,000.00",
             500000, "緊急基金", .other, .transfer),
            // 提取明細結餘／提取金額／剩餘結餘揀提取金額。
            ("緊急基金提取明細：緊急基金結餘 HKD 65,000.00，提取金額 HKD 20,000.00 已入賬，剩餘結餘 HKD 45,000.00",
             2000000, "緊急基金提取", .other, .transfer),
            // 信用卡還款照舊轉賬，唔俾援助金字眼拗做收入。
            ("信用卡還款 HKD 5,000.00 已扣賬，緊急援助金",
             500000, "緊急援助金", .salary, .transfer),
            ("Emergency fund deposit HKD 5,000.00 debited, merchant: Emergency Fund",
             500000, "Emergency Fund", .other, .transfer),
            // 緊急維修係家居支出，唔俾緊急基金判斷吞咗。
            ("緊急水喉維修 HKD 1,500.00 已付款，商戶：水喉師傅",
             150000, "水喉師傅", .home, .expense),
            // 零售商戶優先：惠康買應急錢包照歸超市支出。
            ("應急錢包 HKD 200.00 已付款，商戶：惠康",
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

    // MARK: - 目標／預算／申請審批／預計／結餘／推廣：錢未郁唔入帳

    func testEmergencyFundNoticesAndPromoIgnored() {
        let ignored = [
            "緊急基金目標 HKD 180,000.00",
            "應急儲備目標 HKD 120,000.00",
            "緊急基金預算 HKD 180,000.00",
            "建議緊急基金 HKD 180,000.00",
            "緊急援助金預計發放 HKD 10,000.00",
            "緊急援助申請 HKD 10,000.00 審批中",
            "預計存入緊急基金 HKD 5,000.00",
            // 結餘快照唔係交易。
            "緊急基金結餘 HKD 65,000.00",
            // 真推廣照忽略，緊急基金字眼唔可以做免死金牌。
            "緊急基金優惠套餐 HKD 100,000.00，立即登記，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已存入嗰筆順帶提目標都照入，唔俾通知判斷吞咗，
        // 金額揀存入嗰筆唔係目標。
        switch BankMessageParser.parse(
            "存入緊急基金 HKD 5,000.00 已存入，緊急基金目標 HKD 180,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .transfer)
            XCTAssertEqual(parsed.category, .other)
        }
    }

    // MARK: - CSV 匯入：緊急基金分類預設建議按性質分

    func testCSVEmergencyFundCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,transfer,5000.00,HKD,5000.00,緊急基金,銀行,緊急基金,5000.00,HKD,,,,存入緊急基金
        2026-12-02 12:00,transfer,3000.00,HKD,3000.00,應急儲備,銀行,緊急基金,3000.00,HKD,,,,存入應急儲備
        2026-12-03 12:00,transfer,2000.00,HKD,2000.00,備用金,銀行,緊急基金,2000.00,HKD,,,,存入備用金
        2026-12-04 12:00,income,10000.00,HKD,10000.00,緊急援助金,銀行,,,,,,,緊急援助金
        2026-12-05 12:00,income,120.00,HKD,120.00,緊急基金利息,銀行,,,,,,,緊急基金利息
        2026-12-06 12:00,expense,500.00,HKD,500.00,緊急基金捐款,銀行,,,,,,,緊急基金捐款
        2026-12-07 12:00,expense,5000.00,HKD,5000.00,緊急基金,銀行,,,,,,,存入緊急基金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        let expected: [ExpenseCategory] = [
            .other, .other, .other, .salary, .other, .misc, .other
        ]
        // Round30 compile sweep 修正：transfer 行 resolveCategory
        // 跟既有慣例固定回 (.other, "轉賬")（ChingCSVImportTests
        // 已鎖定），唔會行到 suggestedMap；suggestedMap 嘅
        // 「緊急基金 → 其他」要靠上面 expense 行先測到。
        let expectedCustomNames = ["轉賬", "轉賬", "轉賬", "", "", "", ""]
        for ((row, category), customName) in zip(zip(rows, expected),
                                                 expectedCustomNames) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, customName, row.categoryName)
        }
        // 用戶已有自訂「緊急基金」分類：照用自訂，唔俾建議蓋過
        // （要用 expense 行，transfer 行固定回「轉賬」）。
        FeatureStore.customCategories = [
            CustomCategory(name: "緊急基金", icon: "🛟", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[6], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "緊急基金")
    }

    // MARK: - 統計：存入提取轉賬唔計收支、援助利息收入、捐款支出

    func testEmergencyFundStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(500000, "存入緊急基金", .transfer, .other),
            txn(2000000, "緊急基金提取", .transfer, .other),
            txn(1000000, "緊急援助金", .income, .salary),
            txn(12000, "緊急基金利息", .income, .other),
            txn(50000, "緊急基金捐款", .expense, .misc),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 1012000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 50000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .misc)
        XCTAssertEqual(categories.first?.total, 50000)
    }

    // MARK: - LocalAI：緊急基金存入／提取／援助／利息主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年存入緊急基金
    /// 8,000（1 月 5,000＋12 月 3,000，待確認／未來日期／
    /// 提取唔計）；今年提取 20,000；援助金 10,000；利息
    /// 120。正職薪金唔計入援助金。
    func testLocalAIEmergencyFundTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "存入緊急基金",
                    amountMinor: 500000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "存入緊急基金",
                    amountMinor: 300000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "存入緊急基金",
                    amountMinor: 500000, direction: .transfer,
                    category: .other, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "存入緊急基金",
                    amountMinor: 500000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "緊急基金提取",
                    amountMinor: 2000000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "緊急援助金",
                    amountMinor: 1000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 8), merchant: "緊急基金利息",
                    amountMinor: 12000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let deposit = answer("今年存入緊急基金幾多？")
        XCTAssertTrue(deposit.contains("HKD 8,000.00") && deposit.contains("2 筆"),
                      "實際：\(deposit)")
        let withdrawal = answer("今年緊急基金提取幾多？")
        XCTAssertTrue(withdrawal.contains("HKD 20,000.00")
                      && withdrawal.contains("1 筆"),
                      "實際：\(withdrawal)")
        XCTAssertTrue(answer("今個月緊急基金提取幾多？").contains("HKD 20,000.00"))
        XCTAssertTrue(answer("今年緊急援助金幾多？").contains("HKD 10,000.00"))
        XCTAssertTrue(answer("今年緊急基金利息幾多？").contains("HKD 120.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年存入緊急基金幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年緊急基金提取幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much emergency fund deposits this year?")
                .contains("HKD 8,000.00"))
    }
}
