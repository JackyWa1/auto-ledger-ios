import XCTest
@testable import AutoLedgerHK

/// Round64：香港街坊維修小服務（修鞋補鞋改衫改褲
/// 車邊裁縫歸服飾，修錶換錶帶手機爆mon電腦維修歸
/// 購物，曬相沖曬證件相過膠歸雜費，電器雪櫃維修
/// 清潔公司地氈窗簾清洗歸家居水電）。以前全部未知
/// 商戶跌其他；津貼薪金、買鞋服飾、洗衣家居照舊。
final class Round64HKDailyRepairTests: XCTestCase {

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

    // MARK: - 分類：服飾／購物／雜費／家居、排除照舊

    func testDailyRepairCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("修鞋", .clothing),
            ("補鞋", .clothing),
            ("鞋匠", .clothing),
            ("改衫", .clothing),
            ("改褲", .clothing),
            ("車褲腳", .clothing),
            ("裁縫", .clothing),
            ("修錶", .shopping),
            ("換錶帶", .shopping),
            ("手機維修", .shopping),
            ("爆mon", .shopping),
            ("電腦維修", .shopping),
            ("曬相", .misc),
            ("沖曬", .misc),
            ("證件相", .misc),
            ("過膠", .misc),
            ("電器維修", .home),
            ("雪櫃維修", .home),
            ("清潔公司", .home),
            ("地氈清洗", .home),
            // 排除照舊，唔俾維修小服務搶走。
            ("修鞋津貼", .salary),
            ("買鞋", .clothing),
            ("洗衣店", .home),
            ("改校服", .education),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷

    func testKnownExpenseIncomeAndTransferWording() {
        for merchant in ["修鞋", "改褲", "手機維修",
                         "證件相", "清潔公司"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "修鞋退款", message: ""))
        for title in ["修鞋", "手機維修", "證件相"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("修鞋退款"))
        // 俾外人「轉賬成功」唔係自己戶口轉賬。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "修鞋 HKD 60.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "清潔公司 HKD 800.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "修鞋", message: "修鞋 HKD 60.00"))
    }

    // MARK: - parse() 端到端

    func testParseDailyRepairEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("修鞋 HKD 60.00", 6000, "修鞋", .clothing, .expense),
            ("改褲 HKD 80.00", 8000, "改褲", .clothing, .expense),
            ("裁縫 HKD 200.00", 20000, "裁縫", .clothing, .expense),
            ("修錶 HKD 150.00", 15000, "修錶", .shopping, .expense),
            ("手機維修 HKD 500.00", 50000, "手機維修", .shopping, .expense),
            ("爆mon HKD 900.00", 90000, "爆mon", .shopping, .expense),
            ("曬相 HKD 40.00", 4000, "曬相", .misc, .expense),
            ("證件相 HKD 50.00", 5000, "證件相", .misc, .expense),
            ("電器維修 HKD 600.00", 60000, "電器維修", .home, .expense),
            ("清潔公司 HKD 800.00", 80000, "清潔公司", .home, .expense),
            // 退款跟返原分類收入。
            ("修鞋退款 HKD 60.00", 6000, "修鞋", .clothing, .income),
            ("手機維修退款 HKD 500.00", 50000, "手機維修", .shopping, .income),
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

    // MARK: - 失敗／推廣：錢未郁唔入帳

    func testDailyRepairNoticesAndPromoIgnored() {
        let ignored = [
            "修鞋付款失敗 HKD 60.00",
            "手機維修高達 HKD 500.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 匯入分類建議

    func testCSVDailyRepairCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,60.00,HKD,60.00,修鞋,銀行,,,,,,,修鞋
        2026-09-02 12:00,expense,80.00,HKD,80.00,改褲,銀行,,,,,,,改褲
        2026-09-03 12:00,expense,500.00,HKD,500.00,手機維修,銀行,,,,,,,手機維修
        2026-09-04 12:00,expense,50.00,HKD,50.00,證件相,銀行,,,,,,,證件相
        2026-09-05 12:00,expense,800.00,HKD,800.00,清潔公司,銀行,,,,,,,清潔公司
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 5)
        let expected: [ExpenseCategory] = [
            .clothing, .clothing, .shopping, .misc, .home
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「修鞋」分類：照用自訂。
        FeatureStore.customCategories = [
            CustomCategory(name: "修鞋", icon: "👞", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.customName, "修鞋")
    }

    // MARK: - 統計：維修支出、退款收入分開計

    func testDailyRepairStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(6000, "修鞋", .expense, .clothing),
            txn(50000, "手機維修", .expense, .shopping),
            txn(80000, "清潔公司", .expense, .home),
            txn(6000, "修鞋退款", .income, .clothing),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 136000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 6000)
    }
}
