import XCTest
@testable import AutoLedgerHK

/// Round63：香港生活服務（洗衣店／乾洗／自助洗衣／
/// 熨衫同家居小維修鎖匠開鎖配匙爆水喉通馬桶洗冷氣
/// 歸家居水電，寄件快遞郵寄快遞費郵局寄包裹香港郵政
/// 歸雜費）。以前全部未知商戶跌其他；洗衣液超市、
/// 洗衣機購物、洗衣津貼薪金、便利店代繳家居照舊。
final class Round63HKLifeServiceTests: XCTestCase {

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

    // MARK: - 分類：洗衣／維修家居、寄件雜費、排除照舊

    func testLifeServiceCategories() {
        let cases: [(String, ExpenseCategory)] = [
            ("洗衣店", .home),
            ("乾洗", .home),
            ("自助洗衣", .home),
            ("熨衫", .home),
            ("鎖匠", .home),
            ("開鎖費", .home),
            ("配鎖匙", .home),
            ("爆水喉", .home),
            ("通馬桶", .home),
            ("洗冷氣", .home),
            ("快遞費", .misc),
            ("寄件費", .misc),
            ("郵費", .misc),
            ("香港郵政", .misc),
            ("順豐寄件", .misc),
            // 排除照舊，唔俾生活服務搶走。
            ("洗衣液", .supermarket),
            ("洗衣機", .shopping),
            ("洗衣津貼", .salary),
            ("順豐速運", .misc),
            ("便利店代繳電費", .home),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
        // 便利店寄件係雜費，唔係便利店消費。
        XCTAssertEqual(BankMessageParser.category(
            merchant: "7-Eleven", message: "7-Eleven寄快遞 HKD 45.00"),
            .misc)
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷

    func testKnownExpenseIncomeAndTransferWording() {
        for merchant in ["洗衣店", "乾洗", "快遞費",
                         "香港郵政", "鎖匠"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "乾洗退款", message: ""))
        for title in ["洗衣店", "快遞費", "鎖匠"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("乾洗退款"))
        // 俾外人「轉賬成功」唔係自己戶口轉賬。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "快遞費 HKD 45.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "鎖匠開鎖費 HKD 300.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "快遞費", message: "快遞費 HKD 45.00"))
    }

    // MARK: - parse() 端到端

    func testParseLifeServiceEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("洗衣店 HKD 80.00", 8000, "洗衣店", .home, .expense),
            ("乾洗 HKD 120.00", 12000, "乾洗", .home, .expense),
            ("自助洗衣 HKD 40.00", 4000, "自助洗衣", .home, .expense),
            ("鎖匠 HKD 300.00", 30000, "鎖匠", .home, .expense),
            ("爆水喉 HKD 800.00", 80000, "爆水喉", .home, .expense),
            ("洗冷氣 HKD 600.00", 60000, "洗冷氣", .home, .expense),
            ("快遞費 HKD 45.00", 4500, "快遞費", .misc, .expense),
            ("寄件費 HKD 60.00", 6000, "寄件費", .misc, .expense),
            ("香港郵政 HKD 32.00", 3200, "香港郵政", .misc, .expense),
            ("順豐寄件 HKD 55.00", 5500, "順豐寄件", .misc, .expense),
            // 便利店寄件：商戶便利店、分類雜費。
            ("7-Eleven寄快遞 HKD 45.00", 4500, "7-Eleven", .misc, .expense),
            // 退款跟返原分類收入。
            ("乾洗退款 HKD 120.00", 12000, "乾洗", .home, .income),
            ("快遞費退款 HKD 45.00", 4500, "快遞費", .misc, .income),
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

    func testLifeServiceNoticesAndPromoIgnored() {
        let ignored = [
            "寄件費付款失敗 HKD 45.00",
            "洗衣店乾洗高達 HKD 500.00，立即申請，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 匯入分類建議

    func testCSVLifeServiceCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,80.00,HKD,80.00,洗衣店,銀行,,,,,,,洗衣店
        2026-09-02 12:00,expense,120.00,HKD,120.00,乾洗,銀行,,,,,,,乾洗
        2026-09-03 12:00,expense,45.00,HKD,45.00,快遞費,銀行,,,,,,,快遞費
        2026-09-04 12:00,expense,32.00,HKD,32.00,香港郵政,銀行,,,,,,,香港郵政
        2026-09-05 12:00,expense,300.00,HKD,300.00,鎖匠,銀行,,,,,,,鎖匠
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 5)
        let expected: [ExpenseCategory] = [
            .home, .home, .misc, .misc, .home
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「洗衣店」分類：照用自訂。
        FeatureStore.customCategories = [
            CustomCategory(name: "洗衣店", icon: "🧺", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.customName, "洗衣店")
    }

    // MARK: - 統計：生活服務支出、退款收入分開計

    func testLifeServiceStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(8000, "洗衣店", .expense, .home),
            txn(4500, "快遞費", .expense, .misc),
            txn(30000, "鎖匠", .expense, .home),
            txn(12000, "乾洗退款", .income, .home),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 42500)
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 12000)
    }
}
