import XCTest
@testable import AutoLedgerHK

/// Round62：香港便利店／藥妝（7-Eleven／OK便利店／
/// Circle K／7仔便利店、萬寧／屈臣氏購物、藥房配藥
/// 醫療、超市買藥妝超市 vs 藥妝鏈購物 vs 裸藥妝美容、
/// 便利店代繳水電煤家居水電、便利店增值八達通轉賬
/// 現金→八達通、買遊戲點數卡娛樂）。以前各 kind 零售
/// 商戶排除令複合交易俾商戶名搶走分類，無空格便利店
/// 寫法更係未知商戶。
final class Round62HKConvenienceTests: XCTestCase {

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

    // MARK: - 分類：便利店／藥妝鏈／藥房／藥妝分流

    func testConvenienceAndPharmacyCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("7-Eleven", .convenience),
            ("OK便利店", .convenience),
            ("CircleK", .convenience),
            ("7仔", .convenience),
            ("萬寧", .shopping),
            ("屈臣氏", .shopping),
            ("藥房", .medical),
            ("萬寧藥房配藥", .medical),
            ("屈臣氏配藥", .medical),
            ("百佳買藥妝", .supermarket),
            ("萬寧買藥妝", .shopping),
            ("藥妝", .beauty),
            ("藥妝店", .beauty),
            ("便利店代繳電費", .home),
            ("便利店買遊戲點數卡", .entertainment),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
        // 訊息全文複合交易：商戶名唔搶性質分類。
        XCTAssertEqual(BankMessageParser.category(
            merchant: "7-Eleven", message: "7-Eleven代繳水費 HKD 120.00"),
            .home)
        XCTAssertEqual(BankMessageParser.category(
            merchant: "Circle K", message: "Circle K買點數卡 HKD 100.00"),
            .entertainment)
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷

    func testKnownExpenseIncomeAndTransferWording() {
        for merchant in ["便利店代繳", "遊戲點數卡", "藥妝",
                         "萬寧藥房", "OK便利店"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 便利店增值八達通係轉賬，唔係消費商戶。
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "7-Eleven", message: "7-Eleven增值八達通 HKD 100.00"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "遊戲點數卡退款", message: ""))
        for title in ["便利店代繳電費", "遊戲點數卡", "藥妝"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("遊戲點數卡退款"))
        // 代繳「轉賬成功」係俾外人，唔係自己戶口轉賬。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "便利店代繳電費 HKD 350.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "7-Eleven增值八達通 HKD 100.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "便利店代繳", message: "便利店代繳電費 HKD 350.00"))
        // 便利店增值八達通：現金→八達通；信用卡增值照舊。
        let cash = BankMessageParser.transferAccounts(
            merchant: "7-Eleven", message: "7-Eleven增值八達通 HKD 100.00")
        XCTAssertEqual(cash?.source, "現金")
        XCTAssertEqual(cash?.destination, "八達通")
        let card = BankMessageParser.transferAccounts(
            merchant: "八達通", message: "信用卡增值八達通 HKD 100.00")
        XCTAssertEqual(card?.source, "信用卡")
    }

    // MARK: - parse() 端到端

    func testParseConvenienceEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("7-Eleven HKD 45.00", 4500, "7-Eleven", .convenience, .expense),
            ("OK便利店 HKD 38.00", 3800, "OK便利店", .convenience, .expense),
            ("CircleK HKD 52.00", 5200, "CircleK", .convenience, .expense),
            ("7仔 HKD 30.00", 3000, "7仔", .convenience, .expense),
            ("萬寧 HKD 120.00", 12000, "萬寧", .shopping, .expense),
            ("屈臣氏 HKD 98.00", 9800, "屈臣氏", .shopping, .expense),
            ("藥房 HKD 80.00", 8000, "藥房", .medical, .expense),
            ("萬寧藥房配藥 HKD 260.00", 26000, "萬寧藥房", .medical, .expense),
            // 藥妝分流：超市／藥妝鏈／裸藥妝。
            ("百佳買藥妝 HKD 200.00", 20000, "百佳", .supermarket, .expense),
            ("萬寧買藥妝 HKD 180.00", 18000, "萬寧", .shopping, .expense),
            ("藥妝 HKD 160.00", 16000, "藥妝", .beauty, .expense),
            // 便利店代繳水電煤：家居水電，唔係便利店。
            ("7-Eleven代繳電費 HKD 350.00", 35000, "7-Eleven", .home, .expense),
            ("便利店代繳水費 HKD 120.00", 12000, "便利店代繳", .home, .expense),
            ("OK便利店繳交煤氣費 HKD 210.00", 21000, "OK便利店", .home, .expense),
            // 買遊戲點數卡：娛樂，唔係便利店。
            ("便利店買遊戲點數卡 HKD 200.00", 20000, "便利店", .entertainment, .expense),
            ("7-Eleven買點數卡 HKD 100.00", 10000, "7-Eleven", .entertainment, .expense),
            // 退款跟返原分類收入。
            ("遊戲點數卡退款 HKD 200.00", 20000, "遊戲點數卡", .entertainment, .income),
            ("便利店代繳電費退款 HKD 350.00", 35000, "便利店代繳", .home, .income),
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

    func testParseOctopusTopUpAtConvenienceIsTransfer() {
        switch BankMessageParser.parse("7-Eleven增值八達通 HKD 100.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.direction, .transfer)
            XCTAssertEqual(parsed.category, .transport)
            XCTAssertEqual(parsed.accountName, "現金")
            XCTAssertEqual(parsed.destinationAccount, "八達通")
        }
    }

    // MARK: - 失敗／推廣：錢未郁唔入帳

    func testConvenienceNoticesAndPromoIgnored() {
        let ignored = [
            "便利店代繳電費失敗 HKD 350.00",
            "萬寧藥妝高達 HKD 500.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 匯入分類建議

    func testCSVConvenienceCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,350.00,HKD,350.00,便利店代繳,銀行,,,,,,,便利店代繳
        2026-09-02 12:00,expense,200.00,HKD,200.00,遊戲點數卡,銀行,,,,,,,遊戲點數卡
        2026-09-03 12:00,expense,260.00,HKD,260.00,萬寧藥房,銀行,,,,,,,萬寧藥房
        2026-09-04 12:00,expense,160.00,HKD,160.00,藥妝,銀行,,,,,,,藥妝
        2026-09-05 12:00,expense,30.00,HKD,30.00,7仔,銀行,,,,,,,7仔
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 5)
        let expected: [ExpenseCategory] = [
            .home, .entertainment, .medical, .beauty, .convenience
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「藥妝」分類：照用自訂。
        FeatureStore.customCategories = [
            CustomCategory(name: "藥妝", icon: "💄", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[3], choices: [:])
        XCTAssertEqual(custom.customName, "藥妝")
    }

    // MARK: - 統計：代繳／點數卡支出、退款收入分開計

    func testConvenienceStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(35000, "便利店代繳", .expense, .home),
            txn(20000, "遊戲點數卡", .expense, .entertainment),
            txn(4500, "7-Eleven", .expense, .convenience),
            txn(20000, "遊戲點數卡退款", .income, .entertainment),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 59500)
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 20000)
    }
}
