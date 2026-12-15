import XCTest
@testable import AutoLedgerHK

/// Round150：accounts/stats/budget/reset-hidden fuzz 回歸。
/// Web 修咗自訂戶口身份變體（ABC／abc／ＡＢＣ）結餘／重置／
/// 詳情／lookup 拆身份；Swift 同步修：(1) BudgetCalculator
/// 有限 >Int.max 已花俾夾走，日預算／percent 跟唔到真額，
/// progressFraction(+inf) 回 0；(2) 分類預算 doubleSpent
/// 有限大額俾夾，percent／排序跟唔到真額、percent 可溢出
/// inf；(3) categorySharePercents grand=inf 成排 0%。
/// 另覆蓋 app 戶口身份變體結餘／重置／隱藏（web 對照基準）。
final class OvernightRound150AccountsStatsBudgetResetHiddenTests:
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
        accountName: String = "abc"
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "測試商戶",
            category: .dining,
            fingerprint: "round150",
            source: .manual,
            status: .confirmed,
            accountName: accountName
        )
    }

    // MARK: - Budget finite > Int.max

    func testBudgetFiniteSpentAboveIntMaxKeepsTrueDaily() {
        // 已花真額 2×2^63（round146 封頂額交易量級），
        // 1 月 1 日剩 31 日：日預算 ≈ -5.95e17，唔係夾走
        // 一半之後嘅 -2.97e17。
        let spent = Double(Int.max) * 2
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 0,
            monthSpentMinor: Int.max,
            weekSpentMinor: 0,
            todaySpentMinor: 0,
            referenceDate: date(2027, 1, 1),
            calendar: calendar,
            doubleMonthSpentMinor: spent)
        XCTAssertEqual(
            result.effectiveDoubleMonthSpent, spent)
        XCTAssertEqual(result.remainingDaysIncludingToday, 31)
        XCTAssertLessThan(result.dailyBudgetMinor, -500_000_000_000_000_000)
        XCTAssertTrue(result.isOverBudget)
    }

    func testBudgetInfiniteSpentClampsAndProgressFills() {
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100000,
            monthSpentMinor: Int.max,
            weekSpentMinor: 0,
            todaySpentMinor: 0,
            referenceDate: date(2027, 1, 1),
            calendar: calendar,
            doubleMonthSpentMinor: .infinity)
        XCTAssertEqual(
            result.effectiveDoubleMonthSpent,
            Double(Int.max))
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: .infinity,
                budgetMinor: 100000),
            1)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: .nan,
                budgetMinor: 100000),
            0)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: -.infinity,
                budgetMinor: 100000),
            0)
    }

    // MARK: - Category budget finite > Int.max

    func testCategoryBudgetFiniteAboveIntMaxSortsByTruePercent() {
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": Int.max, "交通": Int.max],
            budgets: ["餐飲": 100, "交通": 100],
            convert: { $0 },
            doubleTotalsByRaw: [
                "餐飲": Double(Int.max) * 2,
                "交通": Double(Int.max) * 1.5
            ])
        XCTAssertEqual(statuses.count, 2)
        XCTAssertEqual(statuses.first?.category, .dining)
        XCTAssertTrue(statuses.allSatisfy {
            $0.percent.isFinite
        })
        XCTAssertGreaterThan(
            statuses[0].percent, statuses[1].percent)
    }

    func testCategoryBudgetVariantSumOverflowStaysFinite() {
        // 變體格 1e308＋1e308 加總溢出 inf：percent 有限、
        // spent 飽和，唔出 inf%。
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": Int.max],
            budgets: ["餐飲": 100],
            convert: { $0 },
            doubleTotalsByRaw: [
                "餐飲": 1e308, "Dining": 1e308
            ])
        XCTAssertEqual(statuses.count, 1)
        XCTAssertEqual(statuses.first?.spentMinor, Int.max)
        XCTAssertTrue(
            statuses.first?.percent.isFinite ?? false)
    }

    // MARK: - Share percents non-finite

    func testSharePercentsInfiniteGrand() {
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, 100],
                grandDoubleTotal: .infinity),
            [100, 0])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, .infinity, 5],
                grandDoubleTotal: .infinity),
            [50, 50, 0])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [1e308, 1e308],
                grandDoubleTotal: .infinity),
            [50, 50])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [100, .nan],
                grandDoubleTotal: 100),
            [100, 0])
    }

    // MARK: - Account identity variants (app reference)

    func testAccountVariantOpeningResetHidden() {
        let reference = date(2027, 3, 15)
        let transactions = [
            txn(reference),
            txn(date(2027, 2, 15), amountMinor: 7000)
        ]
        let opening = ["abc": 10000, "ＡＢＣ": 5000]
        // 無重置：期初身份加總 15000 − 3000 − 7000。
        XCTAssertEqual(
            AccountBalanceCalculator.balanceMinor(
                forAccount: "ABC",
                transactions: transactions,
                openingBalances: opening,
                knownAccounts: ["ABC"],
                referenceDate: reference,
                resetSchedules: [:],
                calendar: calendar),
            5000)
        // 每月重置（變體 key）：上月嗰筆唔入，15000 − 3000。
        XCTAssertEqual(
            AccountBalanceCalculator.balanceMinor(
                forAccount: "abc",
                transactions: transactions,
                openingBalances: opening,
                knownAccounts: ["ABC"],
                referenceDate: reference,
                resetSchedules: ["abc": "monthly"],
                calendar: calendar),
            12000)
        // 隱藏變體：balances 篩走 ABC。
        let visible = AccountBalanceCalculator.balances(
            transactions: transactions,
            openingBalances: opening,
            knownAccounts: ["ABC", "現金"],
            referenceDate: reference,
            resetSchedules: [:],
            hiddenAccounts: ["abc"],
            calendar: calendar)
        XCTAssertFalse(visible.contains {
            AccountBalanceCalculator.matchesAccount(
                $0.name, "ABC")
        })
    }
}
