import XCTest
@testable import AutoLedgerHK

/// Round60：香港電子錢包增值 vs 消費（八達通增值
/// 自動增值、AlipayHK／PayMe／WeChat Pay HK 增
/// 值充值提現轉帳俾朋友、錢包付款商戶消費、政府
/// 電子消費券、積分回贈入錢包）。增值提現朋友轉
/// 帳係轉賬唔係支出（商戶消費嗰筆先係支出）、消
/// 費券回贈係收入其他唔係薪金、錢包付款照商戶分
/// 類。以前充值提現朋友轉帳變支出／待確認、消費
/// 券俾「消費」判支出、回贈入錢包俾推廣吞。
final class Round60HKEWalletTests: XCTestCase {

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

    // MARK: - 分類：錢包一律其他、零售商戶照跟商戶

    func testEWalletCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("AlipayHK增值", .other),
            ("PayMe增值", .other),
            ("電子錢包增值", .other),
            ("電子錢包提現", .other),
            ("PayMe轉帳俾朋友", .other),
            ("政府電子消費券", .other),
            ("消費券", .other),
            ("錢包回贈", .other),
            ("積分入錢包", .other),
            ("惠康", .supermarket),
            ("茶餐廳", .dining),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
        // 錢包付款訊息唔搶零售商戶分類。
        XCTAssertEqual(BankMessageParser.category(
            merchant: "惠康", message: "AlipayHK付款成功 HKD 68.00"),
            .supermarket)
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseIncomeAndTransferWording() {
        for merchant in ["AlipayHK增值", "電子錢包提現",
                         "PayMe轉帳俾朋友", "消費券",
                         "錢包回贈", "陳大文"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
            merchant: "惠康", message: ""))
        for title in ["政府電子消費券", "消費券",
                      "錢包回贈", "回贈入錢包"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        for title in ["AlipayHK增值", "電子錢包提現",
                      "PayMe轉帳俾朋友"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 增值提現朋友轉帳係強轉賬；消費券回贈入錢包
        // 係外部收入，唔算。
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "PayMe增值 HKD 200.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "電子錢包提現 HKD 600.00"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "錢包回贈 HKD 25.00 轉賬成功"))
        let topUp = BankMessageParser.transferAccounts(
            merchant: "AlipayHK增值", message: "AlipayHK增值 HKD 500.00")
        XCTAssertEqual(topUp?.source, "銀行")
        XCTAssertEqual(topUp?.destination, "AlipayHK")
        let withdraw = BankMessageParser.transferAccounts(
            merchant: "AlipayHK提現",
            message: "AlipayHK提現至銀行 HKD 1,000.00")
        XCTAssertEqual(withdraw?.source, "AlipayHK")
        XCTAssertEqual(withdraw?.destination, "銀行")
        let friend = BankMessageParser.transferAccounts(
            merchant: "陳大文",
            message: "PayMe轉帳 HKD 300.00，收款人：陳大文")
        XCTAssertEqual(friend?.source, "PayMe")
        XCTAssertEqual(friend?.destination, "")
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "消費券", message: "消費券 HKD 500.00 已入賬"))
    }

    // MARK: - parse() 端到端

    func testParseEWalletEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 八達通增值／自動增值：轉賬交通，唔係支出。
            ("八達通自動增值 HKD 250.00，已由信用卡扣賬",
             25000, "八達通", .transport, .transfer),
            ("八達通增值 HKD 100.00",
             10000, "八達通", .transport, .transfer),
            // AlipayHK／PayMe／WeChat Pay 增值充值：
            // 轉賬其他，消費嗰陣先入支出。
            ("AlipayHK增值 HKD 500.00",
             50000, "AlipayHK增值", .other, .transfer),
            ("PayMe增值 HKD 200.00 已扣賬",
             20000, "PayMe增值", .other, .transfer),
            ("WeChat Pay增值 HKD 300.00",
             30000, "WeChat Pay增值", .other, .transfer),
            ("微信支付充值 HKD 300.00",
             30000, "微信支付充值", .other, .transfer),
            ("電子錢包增值 HKD 400.00，錢包結餘 HKD 900.00",
             40000, "電子錢包增值", .other, .transfer),
            // 提現去銀行／轉帳俾朋友：轉賬其他。
            ("AlipayHK提現至銀行 HKD 1,000.00",
             100000, "AlipayHK提現", .other, .transfer),
            ("電子錢包提現 HKD 600.00",
             60000, "電子錢包提現", .other, .transfer),
            ("PayMe轉帳 HKD 300.00，收款人：陳大文",
             30000, "陳大文", .other, .transfer),
            ("PayMe轉帳俾朋友 HKD 150.00",
             15000, "PayMe轉帳俾朋友", .other, .transfer),
            ("AlipayHK轉帳俾朋友 HKD 80.00",
             8000, "AlipayHK轉帳俾朋友", .other, .transfer),
            // 政府電子消費券：收入其他，唔係薪金，裸簡
            // 寫唔俾「消費」判支出。
            ("政府電子消費券 HKD 2,000.00 已存入AlipayHK",
             200000, "政府電子消費券", .other, .income),
            ("電子消費券 HKD 1,000.00 入賬",
             100000, "電子消費券", .other, .income),
            ("消費券 HKD 500.00",
             50000, "消費券", .other, .income),
            // 積分／回贈入錢包：收入其他，裸簡寫唔俾推
            // 廣判斷吞咗。
            ("錢包回贈 HKD 25.00 已入賬",
             2500, "錢包回贈", .other, .income),
            ("回贈入錢包 HKD 30.00",
             3000, "回贈入錢包", .other, .income),
            ("積分入錢包 HKD 10.00",
             1000, "積分入錢包", .other, .income),
            // 增值退款：收入其他，唔係轉賬。
            ("AlipayHK增值退款 HKD 500.00",
             50000, "AlipayHK增值", .other, .income),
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
        // 錢包付款商戶消費照跟商戶分類支出；用消費券
        // 俾錢買嘢都係商戶支出，唔係派發收入。
        let spending: [(String, ExpenseCategory)] = [
            ("AlipayHK付款成功 HKD 68.00，商戶：惠康", .supermarket),
            ("PayMe付款成功 HKD 45.00，商戶：茶餐廳", .dining),
            ("八達通扣賬 HKD 12.50，商戶：港鐵", .transport),
            ("以消費券付款成功 HKD 68.00，商戶：惠康", .supermarket),
        ]
        for (message, category) in spending {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.direction, .expense, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
    }

    // MARK: - 失敗／結餘通知／推廣：錢未郁唔入帳

    func testEWalletNoticesAndPromoIgnored() {
        let ignored = [
            "AlipayHK增值失敗 HKD 500.00",
            "電子錢包提現失敗 HKD 600.00",
            "PayMe轉帳失敗 HKD 300.00",
            "錢包結餘通知 HKD 900.00",
            "消費券到期通知 HKD 100.00",
            // 真推廣照忽略，消費券字眼唔可以做免死金牌。
            "消費券高達 HKD 2,000.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 匯入：電子錢包分類預設建議其他

    func testCSVEWalletCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,transfer,500.00,HKD,500.00,AlipayHK增值,銀行,AlipayHK,,,,,,AlipayHK增值
        2026-09-02 12:00,income,2000.00,HKD,2000.00,政府電子消費券,AlipayHK,,,,,,,政府電子消費券
        2026-09-03 12:00,transfer,300.00,HKD,300.00,PayMe轉帳俾朋友,PayMe,,,,,,,PayMe轉帳俾朋友
        2026-09-04 12:00,income,25.00,HKD,25.00,錢包回贈,AlipayHK,,,,,,,錢包回贈
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 4)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .other, row.categoryName)
            // Round61 sweep 修：轉賬行 resolveCategory
            // 固定 customName「轉賬」（見 CSVImport），
            // 收入行先係空。
            XCTAssertEqual(resolved.customName,
                           row.direction == .transfer ? "轉賬" : "",
                           row.categoryName)
        }
        // 用戶已有自訂「錢包回贈」分類：照用自訂，唔
        // 俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "錢包回贈", icon: "👛", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[3], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "錢包回贈")
    }

    // MARK: - 統計：消費券回贈收入、商戶消費支出、增值轉賬唔計收支

    func testEWalletStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(200000, "政府電子消費券", .income, .other),
            txn(2500, "錢包回贈", .income, .other),
            txn(6800, "惠康", .expense, .supermarket),
            txn(50000, "AlipayHK增值", .transfer, .other),
            txn(30000, "PayMe轉帳俾朋友", .transfer, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 202500)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 6800)
    }

    // MARK: - LocalAI：電子錢包增值／消費券窄主題總額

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
            accountName: "電子錢包")
    }

    /// 合成帳本（「今日」2026-12-13）：今年錢包增值
    /// AlipayHK 500＋PayMe 200＋八達通自動增值 250
    /// ＝950，3 筆；消費券 2000＋錢包回贈 25＝2025；
    /// 待確認／未來日期唔計。
    func testLocalAIEWalletTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "AlipayHK增值",
                    amountMinor: 50000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "PayMe增值",
                    amountMinor: 20000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "八達通自動增值",
                    amountMinor: 25000, direction: .transfer,
                    category: .transport),
            seedTxn(date(2026, 12, 7), merchant: "政府電子消費券",
                    amountMinor: 200000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "錢包回贈",
                    amountMinor: 2500, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "AlipayHK增值",
                    amountMinor: 9999900, direction: .transfer,
                    category: .other, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "政府電子消費券",
                    amountMinor: 9999900, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "惠康",
                    amountMinor: 6800, direction: .expense,
                    category: .supermarket),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let topUps = answer("今年電子錢包增值幾多？")
        XCTAssertTrue(topUps.contains("HKD 950.00") && topUps.contains("3 筆"),
                      "實際：\(topUps)")
        XCTAssertTrue(answer("今年消費券幾多？").contains("HKD 2,025.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年電子錢包增值幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much e-wallet top-ups this year?")
                .contains("HKD 950.00"))
    }
}
