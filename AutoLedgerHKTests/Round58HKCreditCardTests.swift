import XCTest
@testable import AutoLedgerHK

/// Round58：香港信用卡深挖（唔重複 Round30 還
/// 卡數貸款財務費用嗰套：簽帳碌卡刷卡消費、信
/// 用卡年費 annual fee、信用卡利息財務費遲繳
/// 費、現金回贈簽賬回贈 cashback、積分兌換現
/// 金回贈／禮券、年費退回、自動還款全數找數、
/// 預借現金現金透支、分期供款、信用額度截數日
/// 到期還款日最低還款通知）。分類一律其他，唔
/// 開新分類——簽帳年費費用分期支出、回贈收入、
/// 還款預借現金轉賬；零售商戶簽帳照跟商戶、信
/// 用卡捐款照慈善。以前簽帳碌卡零命中、年費俾
/// 訂閱搶、信用卡利息判收入、現金回贈裸簡寫俾
/// 推廣吞、預借現金當收入、額度截數通知入帳。
final class Round58HKCreditCardTests: XCTestCase {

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

    // MARK: - 分類：信用卡一律其他、零售商戶照跟商戶

    func testCreditCardCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("簽帳消費", .other),
            ("碌卡消費", .other),
            ("信用卡年費", .other),
            ("annual fee", .other),
            ("信用卡利息", .other),
            ("財務費用", .other),
            ("遲繳費", .other),
            ("現金回贈", .other),
            ("簽賬回贈", .other),
            ("cashback", .other),
            ("年費退回", .other),
            ("自動還款", .other),
            ("全數找數", .other),
            ("預借現金", .other),
            ("現金透支", .other),
            ("分期付款", .other),
            ("惠康", .supermarket),
            ("太興", .dining),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["簽帳消費", "信用卡年費", "財務費用", "分期付款"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["現金回贈", "自動還款", "預借現金", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for title in ["現金回贈", "簽賬回贈", "年費退回", "cashback"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        // 信用卡利息有「利息」字眼都唔係收入。
        for title in ["信用卡年費", "信用卡利息", "簽帳消費",
                      "自動還款", "預借現金"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 還款找數／預借現金係強轉賬；回贈轉賬成功
        // 係外部收入，唔算。
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "自動還款 HKD 5,000.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "預借現金 HKD 3,000.00"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "現金回贈 HKD 50.00 轉賬成功"))
        let repayment = BankMessageParser.transferAccounts(
            merchant: "自動還款", message: "自動還款 HKD 5,000.00")
        XCTAssertEqual(repayment?.source, "銀行")
        XCTAssertEqual(repayment?.destination, "信用卡")
        let advance = BankMessageParser.transferAccounts(
            merchant: "預借現金", message: "預借現金 HKD 3,000.00 已存入")
        XCTAssertEqual(advance?.source, "信用卡")
        XCTAssertEqual(advance?.destination, "銀行")
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "現金回贈", message: "現金回贈 HKD 50.00 已入賬"))
    }

    // MARK: - parse() 端到端

    func testParseCreditCardEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 簽帳碌卡消費：支出其他。
            ("簽帳消費 HKD 500.00",
             50000, "簽帳消費", .other, .expense),
            ("碌卡消費 HKD 500.00 已扣賬",
             50000, "碌卡消費", .other, .expense),
            // 年費／利息／財務費用／遲繳費：支出其他，
            // 唔俾訂閱／利息收入搶走。
            ("信用卡年費 HKD 1,800.00 已扣賬",
             180000, "信用卡年費", .other, .expense),
            ("annual fee HKD 1,800.00 charged",
             180000, "未知商戶", .other, .expense),
            ("信用卡利息 HKD 150.00",
             15000, "信用卡利息", .other, .expense),
            ("財務費用 HKD 320.00",
             32000, "財務費用", .other, .expense),
            ("遲繳費 HKD 300.00",
             30000, "遲繳費", .other, .expense),
            // 現金回贈／積分兌換現金／年費退回：收入
            // 其他；裸回贈簡寫唔俾推廣判斷吞咗。
            ("現金回贈 HKD 50.00 已入賬",
             5000, "未知商戶", .other, .income),
            ("現金回贈 HKD 50.00",
             5000, "未知商戶", .other, .income),
            ("積分兌換現金回贈 HKD 100.00 已入賬",
             10000, "未知商戶", .other, .income),
            ("年費退回 HKD 1,800.00 已入賬",
             180000, "年費退回", .other, .income),
            // 積分兌換禮券：轉賬其他待確認，唔係現金
            // 支出。
            ("積分兌換禮券 HKD 100.00",
             10000, "積分兌換禮券", .other, .transfer),
            // 還款／自動還款／全數找數：轉賬，唔係支
            // 出（簽賬嗰陣已入支出）。
            ("信用卡還款 HKD 5,000.00",
             500000, "未知商戶", .other, .transfer),
            ("自動還款 HKD 5,000.00 已扣賬",
             500000, "自動還款", .other, .transfer),
            ("全數找數 HKD 5,000.00",
             500000, "全數找數", .other, .transfer),
            // 分期供款：支出其他。
            ("分期付款 HKD 1,000.00",
             100000, "分期付款", .other, .expense),
            ("信用卡分期供款 HKD 1,000.00 已扣賬",
             100000, "信用卡分期", .other, .expense),
            // 預借現金／現金透支本金：轉賬，唔係收入。
            ("預借現金 HKD 3,000.00 已存入",
             300000, "預借現金", .other, .transfer),
            ("現金透支 HKD 3,000.00",
             300000, "現金透支", .other, .transfer),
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
        // 零售商戶簽帳照跟商戶分類，唔俾信用卡其他
        // 搶走。
        switch BankMessageParser.parse("惠康簽帳 HKD 200.00 已扣賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 20000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .supermarket)
        }
        // 還款明細同時寫最低還款額，入還款嗰筆，唔
        // 揀最低還款額，戶口銀行→信用卡。
        switch BankMessageParser.parse(
            "信用卡還款成功 HKD 5,000.00，最低還款額 HKD 500.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .transfer)
            XCTAssertEqual(parsed.accountName, "銀行")
            XCTAssertEqual(parsed.destinationAccount, "信用卡")
        }
    }

    // MARK: - 額度／截數／到期日／最低還款通知：錢未郁唔入帳

    func testCreditCardNoticesAndPromoIgnored() {
        let ignored = [
            "最低還款額 HKD 500.00",
            "信用額度已提升至 HKD 100,000.00",
            "可用信用額 HKD 80,000.00",
            "截數日通知，本期結欠 HKD 5,000.00",
            "到期還款日 HKD 5,000.00",
            "還款到期日 HKD 5,000.00",
            "可用積分 HKD 100.00",
            "年費豁免 HKD 1,800.00",
            "信用卡還款失敗 HKD 5,000.00",
            // 真推廣照忽略，回贈字眼唔可以做免死金
            // 牌。
            "現金回贈高達 HKD 500.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 匯入：信用卡分類預設建議其他

    func testCSVCreditCardCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,1800.00,HKD,1800.00,信用卡年費,信用卡,,,,,,,信用卡年費
        2026-09-02 12:00,income,50.00,HKD,50.00,現金回贈,信用卡,,,,,,,現金回贈
        2026-09-03 12:00,transfer,3000.00,HKD,3000.00,預借現金,信用卡,銀行,,,,,,預借現金
        2026-09-04 12:00,transfer,5000.00,HKD,5000.00,自動還款,銀行,信用卡,,,,,,自動還款
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 4)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .other, row.categoryName)
            // CI355：轉賬行 resolveCategory 固定
            // customName「轉賬」（ChingCSVImportTests
            // 既有慣例），非轉賬行先係空。
            XCTAssertEqual(resolved.customName,
                           row.direction == .transfer ? "轉賬" : "",
                           row.categoryName)
        }
        // 用戶已有自訂「現金回贈」分類：照用自訂，
        // 唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "現金回贈", icon: "💳", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[1], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "現金回贈")
    }

    // MARK: - 統計：回贈收入、年費支出、還款轉賬唔計收支

    func testCreditCardStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(5000, "現金回贈", .income, .other),
            txn(180000, "信用卡年費", .expense, .other),
            txn(6800, "太興", .expense, .dining),
            txn(500000, "自動還款", .transfer, .other),
            txn(300000, "預借現金", .transfer, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 5000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 186800)
    }

    // MARK: - LocalAI：現金回贈／信用卡年費窄主題總額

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
                         status: TransactionStatus = .confirmed) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual, status: status,
            accountName: "信用卡")
    }

    /// 合成帳本（「今日」2026-12-13）：今年現金回
    /// 贈 50＋30＋簽賬回贈 20＝100，3 筆；信用卡
    /// 年費 1,800＋財務費用 320＝2,120；待確認／
    /// 未來日期唔計。
    func testLocalAICreditCardTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "現金回贈",
                    amountMinor: 5000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "現金回贈",
                    amountMinor: 3000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "簽賬回贈",
                    amountMinor: 2000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "信用卡年費",
                    amountMinor: 180000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "財務費用",
                    amountMinor: 32000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 9), merchant: "現金回贈",
                    amountMinor: 9999900, direction: .income,
                    category: .other, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "現金回贈",
                    amountMinor: 9999900, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let cashback = answer("今年現金回贈幾多？")
        XCTAssertTrue(cashback.contains("HKD 100.00") && cashback.contains("3 筆"),
                      "實際：\(cashback)")
        XCTAssertTrue(answer("今年信用卡年費幾多？").contains("HKD 2,120.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年現金回贈幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much cashback this year?")
                .contains("HKD 100.00"))
    }

    // MARK: - Round59 sweep：回贈／還款／通知複合詞
    // 唔俾 creditCardKind 搶走 debt／訂閱／薪金

    func testRound59SweepCreditCardCompounds() {
        let cases: [(String, ExpenseCategory, TransactionDirection)] = [
            // 還款／年費回贈係收入，唔係轉賬／支出。
            ("自動還款回贈 HKD 100.00 已入賬", .other, .income),
            ("全數找數回贈 HKD 100.00 已入賬", .other, .income),
            ("信用卡年費回贈 HKD 100.00 已入賬", .other, .income),
            ("財務費用退款 HKD 320.00 已入賬", .other, .income),
            // 現金透支利息／cash advance fee 係費用支出，
            // 唔係預借現金本金轉賬。
            ("現金透支利息 HKD 150.00", .other, .expense),
            ("cash advance fee HKD 100.00 charged", .other, .expense),
            // 訂閱／會員年費退款、品牌 annual fee 照跟
            // 訂閱，唔俾年費退回／annual fee 搶做其他。
            ("訂閱年費退回 HKD 500.00 已入賬", .subscription, .income),
            ("會員年費退款 HKD 500.00 已入賬", .subscription, .income),
            ("Netflix annual fee HKD 500.00 已扣賬",
             .subscription, .expense),
            // 健身年費退回照跟娛樂；年費津貼係薪金收入。
            ("健身年費退回 HKD 1,000.00 已入賬",
             .entertainment, .income),
            ("信用卡年費津貼 HKD 1,800.00 已入賬", .salary, .income),
            // 明講已扣賬賺回贈，金額係俾出去嗰筆年費。
            ("信用卡年費 HKD 1,800.00 已扣賬賺回贈",
             .other, .expense),
        ]
        for (message, category, direction) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.direction, direction, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("自動還款回贈"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "自動還款回贈 HKD 100.00 已入賬"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "自動還款回贈",
            message: "自動還款回贈 HKD 100.00 已入賬"))
    }

    func testRound59SweepCreditCardNoticeCompounds() {
        for message in ["信用卡還款通知 HKD 5,000.00",
                        "自動還款通知 HKD 5,000.00",
                        "到期還款通知 HKD 5,000.00",
                        "信用卡年費通知 HKD 1,800.00",
                        "現金回贈通知 HKD 50.00",
                        "預借現金通知 HKD 3,000.00"] {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 通知寫明已入賬係真交易，照入帳。
        switch BankMessageParser.parse("現金回贈通知 HKD 50.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.category, .other)
        }
    }
}
