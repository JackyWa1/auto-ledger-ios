import XCTest
@testable import AutoLedgerHK

/// Round214：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round210/206）。Web 修 accBalanceMinor／
/// NoReset（netWorth／cardOwed／cardDueInfo 連帶）
/// 非陣列 txns 直入 throw、數字 date counted 筆當
/// 未來扣返 balAdj、openAccountDetail null 項／
/// 非陣列 txns throw＋壞貨幣 NaN 行、fmtDate 家族
/// null／數字／物件 throw＋「13 月」／en「undefined」。
/// Swift 修 AccountBalanceCalculator.balances／
/// resetPeriodStart、BudgetCalculator.calculate
/// （兩版）非有限 referenceDate：以前 balances 全部
/// 交易跌出結餘、monthly reset 靜靜變唔重置、
/// budget 月份日數同週窗口對唔上；同 web 錨點／
/// windowStart round210 一把尺，壞值跌今日。
final class OvernightRound214AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testBalancesAndResetStartNonFiniteReferenceFallBackToToday() {
        let calendar = Calendar.current
        let transaction = LedgerTransaction(
            createdAt: Date(), amountMinor: 10000,
            currencyCode: "HKD", direction: .expense,
            merchant: "m", category: .other,
            fingerprint: UUID().uuidString, needsReview: false,
            source: .manual, status: .confirmed,
            accountName: "銀行")
        for bad in [Double.nan, .infinity, -.infinity] {
            let badDate = Date(timeIntervalSinceReferenceDate: bad)
            // monthly 起點唔再 nil／NaN：今個月 1 號。
            let start = AccountBalanceCalculator.resetPeriodStart(
                schedule: "monthly", referenceDate: badDate,
                calendar: calendar)
            XCTAssertNotNil(start)
            XCTAssertTrue(
                start!.timeIntervalSinceReferenceDate.isFinite)
            XCTAssertEqual(calendar.component(.day, from: start!), 1)
            XCTAssertEqual(
                calendar.dateComponents([.year, .month], from: start!).year,
                calendar.dateComponents([.year, .month], from: Date()).year)
            // 今日交易照入結餘（以前 <= NaN 全 false 得返期初）。
            let balances = AccountBalanceCalculator.balances(
                transactions: [transaction],
                openingBalances: ["銀行": 100000],
                knownAccounts: ["銀行"], referenceDate: badDate,
                resetSchedules: ["銀行": "monthly"],
                hiddenAccounts: [], calendar: calendar)
            XCTAssertEqual(balances.first?.balanceMinor, 90000)
        }
    }

    func testBudgetCalculatorNonFiniteReferenceFallsBackToToday() {
        let calendar = Calendar.current
        let expectedDays = calendar.range(
            of: .day, in: .month, for: Date())?.count
        for bad in [Double.nan, .infinity, -.infinity] {
            let result = BudgetCalculator.calculate(
                monthlyBudgetMinor: 800000, monthSpentMinor: 10000,
                weekSpentMinor: 10000, todaySpentMinor: 10000,
                referenceDate: Date(timeIntervalSinceReferenceDate: bad),
                calendar: calendar)
            XCTAssertEqual(result.daysInMonth, expectedDays)
            XCTAssertTrue(
                (1...31).contains(result.remainingDaysIncludingToday))
            XCTAssertEqual(result.remainingMinor, 790000)
            XCTAssertGreaterThan(result.weeklyBudgetMinor, 0)
        }
        // 正常 reference 不變。
        let december = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 15))!
        let normal = BudgetCalculator.calculate(
            monthlyBudgetMinor: 800000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: december, calendar: calendar)
        XCTAssertEqual(normal.daysInMonth, 31)
        XCTAssertEqual(normal.remainingDaysIncludingToday, 17)
    }
}
