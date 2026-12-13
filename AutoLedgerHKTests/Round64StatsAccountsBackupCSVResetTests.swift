import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round64：統計／戶口／備份／CSV／重置邊界。
/// 修咗嘅 bug（測試有對應回歸）：
/// (1) 統計：零總額分類出 0% 行；損壞備份 Int.max 金額換算溢出 crash；
///     貨幣代碼帶空白（" jpy "）匯率當 1.0。
/// (2) 戶口： "WeChat  Pay"／"Alipay HK"／"Octopus Card" 分開計；
///     期初結餘 "-HK$5,000" 解析唔到。
/// (3) 備份：空指紋交易全部撞埋得第一筆入到；版本 0／負數照還原；
///     負金額／負 hkdMinor 毒統計；顯示貨幣冇白名單（"XXX"／" jpy "）。
/// (4) CSV（Ching）：引號內換行拆散一筆；中文 Type 收入／轉帳變支出；
///     "-128.00"／"HK$128" 金額入唔到；ISO T 日期唔認；2 月 31 號
///     寬鬆解析變 3 月入帳。
/// (5) 重置：PIN 鎖定狀態保留、許願暱稱清除（守衛）。
final class Round64StatsAccountsBackupCSVResetTests: XCTestCase {

    private var savedDisplayCurrency: String?

    override func setUp() {
        super.setUp()
        savedDisplayCurrency = UserDefaults.standard.string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
        UserDefaults.standard.removeObject(forKey: "exchangeRates")
    }

    override func tearDown() {
        if let savedDisplayCurrency {
            UserDefaults.standard.set(savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func txn(amountMinor: Int = 10000,
                     currencyCode: String = "HKD",
                     direction: TransactionDirection = .expense,
                     category: ExpenseCategory = .dining,
                     status: TransactionStatus = .confirmed,
                     trashed: Bool = false) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_766_000_000),
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: "測試商戶",
            category: category,
            fingerprint: UUID().uuidString,
            source: .manual,
            status: status,
            accountName: "現金")
        transaction.isTrashed = trashed
        return transaction
    }

    // MARK: - 統計

    func testStatsZeroCategoryFilteredAndPendingTrashExcluded() {
        let transactions = [
            txn(amountMinor: 0, category: .dining),
            txn(amountMinor: 5000, category: .transport),
            txn(amountMinor: 7000, category: .transport, status: .pending),
            txn(amountMinor: 9000, category: .transport, trashed: true)
        ]
        let totals = LedgerStats.categoryTotals(transactions, direction: .expense)
        XCTAssertEqual(totals.count, 1)
        XCTAssertEqual(totals.first?.category, .transport)
        XCTAssertEqual(totals.first?.total, 5000)
        XCTAssertEqual(LedgerStats.total(transactions, direction: .expense), 5000)
    }

    func testStatsHugeAmountClampedAndCurrencyWhitespace() {
        // Int.max 唔可以令換算 crash，封頂做 maxConvertedMinor。
        XCTAssertEqual(
            FeatureStore.hkdEquivalent(amountMinor: Int.max, currencyCode: "USD"),
            FeatureStore.maxConvertedMinor)
        XCTAssertEqual(
            FeatureStore.convertedMinor(amountMinor: Int.max, currencyCode: "HKD"),
            FeatureStore.maxConvertedMinor)
        // " jpy " 要認到 JPY 匯率（0.052），唔係當 1.0。
        XCTAssertEqual(
            FeatureStore.hkdEquivalent(amountMinor: 1000, currencyCode: " jpy "),
            5200)
    }

    // MARK: - 戶口

    func testCanonicalAccountWhitespaceAndAliases() {
        XCTAssertEqual(AccountBalanceCalculator.canonicalAccountName("WeChat  Pay"), "WeChat Pay")
        XCTAssertEqual(AccountBalanceCalculator.canonicalAccountName("Alipay HK"), "AlipayHK")
        XCTAssertEqual(AccountBalanceCalculator.canonicalAccountName("Octopus Card"), "八達通")
        XCTAssertEqual(AccountBalanceCalculator.canonicalAccountName("credit-card"), "信用卡")
        XCTAssertEqual(AccountBalanceCalculator.canonicalAccountName(" 渣打  銀行 "), "渣打 銀行")
        // 別名同 preset 期初加總做同一戶口。
        let balances = AccountBalanceCalculator.balanceMap(
            transactions: [],
            openingBalances: ["Alipay HK": 10000, "AlipayHK": 5000])
        XCTAssertEqual(balances["AlipayHK"], 15000)
        XCTAssertEqual(balances.count, 1)
    }

    func testOpeningBalanceParserSignBeforeCurrency() {
        XCTAssertEqual(OpeningBalanceParser.parseMinor("-HK$5,000"), -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("-$5.50"), -550)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("+$5"), 500)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("HK$-5,000"), -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("(HK$5,000)"), -500000)
        XCTAssertNil(OpeningBalanceParser.parseMinor("--5"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("-abc"))
    }

    // MARK: - 備份

    func testBackupPreferencesCurrencyWhitelist() {
        FeatureStore.displayCurrency = "HKD"
        BackupPreferences(displayCurrency: "XXX").apply()
        XCTAssertEqual(FeatureStore.displayCurrency, "HKD")
        BackupPreferences(displayCurrency: " jpy ").apply()
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
        BackupPreferences(displayCurrency: "").apply()
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
    }

    @MainActor
    func testRestoreEmptyFingerprintAndNegativeAmounts() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        // 兩筆空指紋＋一筆負金額：三筆都要入到，金額取絕對值。
        let json = """
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,"fingerprint":"","merchant":"甲"},
          {"createdAt":"2026-12-02T12:00:00Z","amountMinor":20000,"fingerprint":"  ","merchant":"乙"},
          {"createdAt":"2026-12-03T12:00:00Z","amountMinor":-30000,"fingerprint":"neg","merchant":"丙","currencyCode":" jpy ","hkdMinor":-5,"cashbackMinor":-9}
        ],"openingBalances":{},"customCategories":[],"recurringRules":[],
         "cardRules":[],"savingsGoals":[],"ledgers":["個人"]}
        """
        let message = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        XCTAssertTrue(message.contains("3"), message)
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 3)
        XCTAssertEqual(Set(restored.map { $0.fingerprint }).count, 3)
        let negative = try XCTUnwrap(restored.first { $0.merchant == "丙" })
        XCTAssertEqual(negative.amountMinor, 30000)
        XCTAssertEqual(negative.currencyCode, "JPY")
        XCTAssertEqual(negative.hkdMinor, 0)
        XCTAssertEqual(negative.cashbackMinor, 0)
    }

    @MainActor
    func testRestoreRejectsVersionZeroAndNegative() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        for version in [0, -1, 99] {
            let json = """
            {"version":\(version),"transactions":[
              {"createdAt":"2026-12-01T12:00:00Z","amountMinor":10000,"fingerprint":"v\(version)"}
            ],"openingBalances":{},"customCategories":[],"recurringRules":[],
             "cardRules":[],"savingsGoals":[],"ledgers":[]}
            """
            _ = BackupHelper.restore(
                data: Data(json.utf8), context: context, mode: .merge)
        }
        XCTAssertEqual(try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 0)
    }

    // MARK: - CSV（Ching）

    func testChingCSVChineseTypeNegativeAmountAndMultilineNote() {
        let csv = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-01,收入,25000.00,HKD,25000.00,薪金,銀行,,,薪金
        2026-12-02,轉帳,600.00,HKD,600.00,轉賬,現金,八達通,,八達通增值
        2026-12-03,支出,-128.00,HKD,128.00,餐飲,現金,,,"茶餐廳
        第二行備註"
        2026-12-04T10:30:00,expense,HK$45.50,HKD,45.50,餐飲,現金,,,咖啡
        """
        let rows = ChingCSVImporter.parse(text: csv)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.map { $0.direction }, [.income, .transfer, .expense, .expense])
        XCTAssertEqual(rows[2].amountMinor, 12800)
        XCTAssertTrue(rows[2].merchant.contains("第二行備註"), rows[2].merchant)
        XCTAssertEqual(rows[3].amountMinor, 4550)
    }

    func testChingCSVInvalidDateRejected() {
        XCTAssertNil(ChingCSVImporter.parseDate("2026-02-31"))
        XCTAssertNil(ChingCSVImporter.parseDate("2026-13-01"))
        XCTAssertNotNil(ChingCSVImporter.parseDate("2026-02-28"))
        XCTAssertNotNil(ChingCSVImporter.parseDate("2026-12-04T10:30:00"))
        XCTAssertEqual(ChingCSVImporter.minorUnits("-HK$1,234.50", currencyCode: "HKD"), 123450)
        XCTAssertEqual(ChingCSVImporter.minorUnits("HK$ 45.50", currencyCode: "HKD"), 4550)
    }

    func testCSVExportCustomRangeReversedIsEmpty() {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let filtered = CSVExporter.filtered(
            [txn()], range: .custom, now: now,
            customStart: now.addingTimeInterval(86400 * 10),
            customEnd: now)
        XCTAssertTrue(filtered.isEmpty)
    }

    // MARK: - 重置

    func testResetPreservesPinLockClearsNickname() throws {
        let suite = "Round64ResetTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(12345.0, forKey: "aiPinLockedUntil")
        defaults.set("阿貓", forKey: "wishlistNickname")
        defaults.set("note", forKey: "monthlyNote-2026-12")
        DataResetter.clearDefaults(defaults)
        XCTAssertEqual(defaults.double(forKey: "aiPinLockedUntil"), 12345.0)
        XCTAssertNil(defaults.object(forKey: "wishlistNickname"))
        XCTAssertNil(defaults.object(forKey: "monthlyNote-2026-12"))
        XCTAssertTrue(DataResetter.isConfirmationValid(" 清空 "))
        XCTAssertFalse(DataResetter.isConfirmationValid("清空資料"))
    }
}
