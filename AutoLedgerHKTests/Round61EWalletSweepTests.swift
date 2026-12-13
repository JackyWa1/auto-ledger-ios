import XCTest
@testable import AutoLedgerHK

/// Round61 compile sweep 修 Round60 電子錢包：增值
/// ／充值／提現回贈係收入唔係增值本金轉賬、增值提
/// 現手續費係支出、裸「以消費券付款」係商戶支出、
/// 交通津貼增值入錢包歸薪金、車費回贈入錢包跟返
/// 交通、錢包轉帳還信用卡係還款轉賬；CSV／
/// LocalAI 補返電子錢包複合詞。
final class Round61EWalletSweepTests: XCTestCase {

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

    func testEWalletConflictCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("AlipayHK增值回贈", .other),
            ("錢包增值回贈", .other),
            ("PayMe增值手續費", .other),
            ("電子錢包提現手續費", .other),
            ("車費回贈入錢包", .transport),
            ("交通津貼增值入八達通", .salary),
            ("八達通增值", .transport),
            ("惠康", .supermarket),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
    }

    func testKnownExpenseIncomeAndTransferWording() {
        XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
            merchant: "PayMe增值手續費", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "AlipayHK增值回贈", message: ""))
        for title in ["AlipayHK增值回贈", "錢包增值回贈",
                      "電子錢包提現回贈"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        for title in ["PayMe增值手續費", "電子錢包提現手續費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "AlipayHK增值回贈 HKD 20.00 已入賬"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "PayMe增值手續費 HKD 5.00 已扣賬"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "PayMe增值 HKD 200.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "AlipayHK增值回贈",
            message: "AlipayHK增值回贈 HKD 20.00 已入賬"))
        let repayment = BankMessageParser.transferAccounts(
            merchant: "AlipayHK轉帳還信用卡",
            message: "AlipayHK轉帳還信用卡 HKD 3,000.00")
        XCTAssertEqual(repayment?.source, "銀行")
        XCTAssertEqual(repayment?.destination, "信用卡")
    }

    func testParseEWalletConflicts() {
        let cases: [(String, Int, ExpenseCategory, TransactionDirection)] = [
            // 增值／充值／提現回贈：收入其他，唔係轉賬。
            ("AlipayHK增值回贈 HKD 20.00 已入賬",
             2000, .other, .income),
            ("錢包增值回贈 HKD 15.00 已入賬",
             1500, .other, .income),
            ("PayMe充值回贈 HKD 10.00 已入賬",
             1000, .other, .income),
            ("電子錢包提現回贈 HKD 5.00 已入賬",
             500, .other, .income),
            ("八達通增值回贈 HKD 20.00 已入賬",
             2000, .other, .income),
            // 明講已付款賺回贈：金額係增值本金，照轉賬。
            ("AlipayHK增值回贈積分已付款 HKD 500.00",
             50000, .other, .transfer),
            // 增值／提現手續費：支出其他，唔係轉賬。
            ("PayMe增值手續費 HKD 5.00 已扣賬",
             500, .other, .expense),
            ("電子錢包提現手續費 HKD 15.00 已扣賬",
             1500, .other, .expense),
            ("八達通增值手續費 HKD 5.00 已扣賬",
             500, .other, .expense),
            // 裸消費券付款買嘢：商戶支出；付款回贈入賬
            // 照收入。
            ("以消費券付款 HKD 68.00，商戶：惠康",
             6800, .supermarket, .expense),
            ("消費券支付 HKD 45.00，商戶：茶餐廳",
             4500, .dining, .expense),
            ("消費券付款回贈 HKD 10.00 已入賬",
             1000, .other, .income),
            // 交通津貼增值入八達通歸薪金收入；車費回贈
            // 入錢包跟返交通收入。
            ("交通津貼增值入八達通 HKD 400.00 已入賬",
             40000, .salary, .income),
            ("車費回贈入錢包 HKD 20.00 已入賬",
             2000, .transport, .income),
            // 錢包轉帳還信用卡：還款轉賬其他。
            ("AlipayHK轉帳還信用卡 HKD 3,000.00",
             300000, .other, .transfer),
            // 原本增值／消費券派發照舊。
            ("AlipayHK增值 HKD 500.00",
             50000, .other, .transfer),
            ("政府電子消費券 HKD 2,000.00 已存入AlipayHK",
             200000, .other, .income),
            ("八達通自動增值 HKD 250.00，已由信用卡扣賬",
             25000, .transport, .transfer),
        ]
        for (message, amountMinor, category, direction) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, direction, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
    }

    func testCSVEWalletSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,2000.00,HKD,2000.00,政府電子消費券,AlipayHK,,,,,,,政府電子消費券
        2026-09-02 12:00,income,20.00,HKD,20.00,增值回贈,AlipayHK,,,,,,,增值回贈
        2026-09-03 12:00,expense,5.00,HKD,5.00,增值手續費,PayMe,,,,,,,增值手續費
        2026-09-04 12:00,income,25.00,HKD,25.00,錢包回贈,AlipayHK,,,,,,,錢包回贈
        2026-09-05 12:00,transfer,250.00,HKD,250.00,八達通增值,信用卡,八達通,,,,,,八達通增值
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 5)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .other, row.categoryName)
            XCTAssertEqual(resolved.customName,
                           row.direction == .transfer ? "轉賬" : "",
                           row.categoryName)
        }
        XCTAssertEqual(ChingCSVImporter.suggestedMap["八達通增值"], "交通")
        XCTAssertEqual(ChingCSVImporter.suggestedMap["車費回贈"], "交通")
        XCTAssertEqual(ChingCSVImporter.suggestedMap["消費券"], "其他")
    }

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
            accountName: "電子錢包")
    }

    /// 合成帳本（「今日」2026-12-13）：增值微信支
    /// 付充值 300＋八達通自動增值 250＋支付寶增值
    /// 100＝650，3 筆；消費券 2000＋增值回贈 20＝
    /// 2,020；增值手續費 5 計入銀行收費。
    func testLocalAIEWalletSweepTotals() {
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
            seedTxn(date(2026, 12, 1), merchant: "微信支付充值",
                    amountMinor: 30000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 2), merchant: "八達通自動增值",
                    amountMinor: 25000, direction: .transfer,
                    category: .transport),
            seedTxn(date(2026, 12, 3), merchant: "支付寶增值",
                    amountMinor: 10000, direction: .transfer,
                    category: .other),
            seedTxn(date(2026, 12, 4), merchant: "政府電子消費券",
                    amountMinor: 200000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "AlipayHK增值回贈",
                    amountMinor: 2000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "PayMe增值手續費",
                    amountMinor: 500, direction: .expense,
                    category: .other),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let topUps = answer("今年八達通自動增值幾多？")
        XCTAssertTrue(topUps.contains("HKD 650.00") && topUps.contains("3 筆"),
                      "實際：\(topUps)")
        XCTAssertTrue(answer("今年微信支付充值幾多？").contains("HKD 650.00"))
        let voucher = answer("今年增值回贈幾多？")
        XCTAssertTrue(voucher.contains("HKD 2,020.00"),
                      "實際：\(voucher)")
        let fees = answer("今年銀行收費幾多？")
        XCTAssertTrue(fees.contains("HKD 5.00"),
                      "實際：\(fees)")
    }
}
