import XCTest
@testable import AutoLedgerHK

/// Round154：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round150 身份變體／inf 佔比／>Int.max）。
/// Web 修分類詳情期間、AI 本月分類、商戶／付款身份、
/// 期初／預算溢出、balAdj reload 縮水、vsLast 負上月等；
/// Swift 同步修分類預算／預算卡 percent 淨退款出負數。
final class OvernightRound154AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        return cal
    }

    private func date(
        _ year: Int, _ month: Int, _ day: Int
    ) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    private func txn(
        _ createdAt: Date,
        amountMinor: Int = 3000,
        accountName: String = "ABC",
        status: TransactionStatus = .confirmed
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "測試商戶",
            category: .dining,
            fingerprint: "round154",
            source: .manual,
            status: status,
            accountName: accountName
        )
    }

    // MARK: - Category budget negative percent

    func testCategoryBudgetNetRefundPercentClampsToZero() {
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": -3000, "交通": 5000],
            budgets: ["餐飲": 100, "交通": 100],
            convert: { $0 })
        XCTAssertEqual(statuses.count, 2)
        XCTAssertEqual(statuses.first?.category, .transport)
        let dining = statuses.first { $0.category == .dining }
        XCTAssertEqual(dining?.percent, 0)
        XCTAssertEqual(dining?.spentMinor, -3000)
    }

    func testCategoryBudgetNegativeSortByTrueSpent() {
        // 兩類都淨退款 percent 同夾 0：跟真額排（-1000 先
        // 過 -9000），唔跟分類名。
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": -9000, "交通": -1000],
            budgets: ["餐飲": 100, "交通": 100],
            convert: { $0 })
        XCTAssertEqual(
            statuses.map(\.category), [.transport, .dining])
        XCTAssertTrue(statuses.allSatisfy { $0.percent == 0 })
    }

    func testBudgetProgressNegativeSpentIsZero() {
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: -5000, budgetMinor: 10000),
            0)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: .nan, budgetMinor: 10000),
            0)
    }

    // MARK: - Share percents negative categories

    func testSharePercentsNegativeCategoryClamps() {
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [-50, 150], grandDoubleTotal: 100),
            [0, 100])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [-300, 100], grandDoubleTotal: -200),
            [0, 0])
    }

    // MARK: - Reset boundaries (daily / yearly)

    func testDailyResetExcludesYesterdayFuturePending() {
        let ref = date(2027, 3, 15)
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(date(2027, 3, 15), amountMinor: 1000),
                txn(date(2027, 3, 14), amountMinor: 2000),
                txn(date(2027, 3, 16), amountMinor: 4000),
                txn(date(2027, 3, 15), amountMinor: 8000,
                    status: .pending)
            ],
            openingBalances: ["ABC": 100000],
            knownAccounts: ["ABC"],
            referenceDate: ref,
            resetSchedules: ["ABC": "daily"],
            hiddenAccounts: [],
            calendar: calendar)
        XCTAssertEqual(
            balances.first { $0.name == "ABC" }?.balanceMinor,
            99000)
    }

    func testYearlyResetExcludesPreviousYear() {
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(date(2027, 1, 1), amountMinor: 1000),
                txn(date(2026, 12, 31), amountMinor: 2000)
            ],
            openingBalances: ["ABC": 100000],
            knownAccounts: ["ABC"],
            referenceDate: date(2027, 6, 1),
            resetSchedules: ["ABC": "yearly"],
            hiddenAccounts: [],
            calendar: calendar)
        XCTAssertEqual(
            balances.first { $0.name == "ABC" }?.balanceMinor,
            99000)
    }

    // MARK: - Hidden accounts

    func testHiddenAllAccountsEmptyBalances() {
        let balances = AccountBalanceCalculator.balances(
            transactions: [txn(date(2027, 3, 15))],
            openingBalances: ["ABC": 100000],
            knownAccounts: ["ABC"],
            referenceDate: date(2027, 3, 15),
            resetSchedules: [:],
            hiddenAccounts: ["abc", "", "ABC"],
            calendar: calendar)
        XCTAssertTrue(balances.isEmpty)
    }
}
