import XCTest
@testable import AutoLedgerHK

/// Round210：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round206/202）。Web 修 confirmed()/pending()
/// null 項／非陣列 txns 直入 throw；statsToday／
/// latestTxnMonthOffset null 項／數字 date throw；
/// 無效日期字串錨點（2027-02-31 滾去 3 月 3、
/// 2027-13-01 滾去下年 1 月、9999-99-99 去 10007 年，
/// render ctx 同病）；latest／max 月 offset 95676
/// 唔飽和 ±12000；數字 date 交易直入 monthExpense／
/// budgetPeriodData／trendData／weeklyAnalysis throw；
/// weeklyAnalysis 物件商戶出「[object Object]」。
/// Swift 修 monthsBetween／startOfMonth／
/// TrendCalculator.windowStart 非有限日期（同 web
/// 錨點一把尺：壞日期唔做錨、跌今日／回 0）。
final class OvernightRound210AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testMonthsBetweenNonFiniteDateIsZero() {
        let calendar = Calendar.current
        let december = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 15))!
        let february = calendar.date(
            from: DateComponents(year: 2027, month: 2, day: 15))!
        XCTAssertEqual(
            LedgerFormat.monthsBetween(december, february), 2)
        for bad in [Double.nan, .infinity, -.infinity] {
            let badDate = Date(timeIntervalSinceReferenceDate: bad)
            XCTAssertEqual(
                LedgerFormat.monthsBetween(december, badDate), 0)
            XCTAssertEqual(
                LedgerFormat.monthsBetween(badDate, february), 0)
            // 導航上限跟住唔去飽和上限，停喺今個月。
            XCTAssertEqual(
                LedgerMonthNavigation.maxMonthOffset(
                    latestTransactionDate: badDate,
                    now: december),
                0)
        }
        XCTAssertEqual(
            LedgerMonthNavigation.maxMonthOffset(
                latestTransactionDate: february, now: december),
            2)
    }

    func testStartOfMonthAndWindowStartNonFiniteFallBackToToday() {
        let calendar = Calendar.current
        let expectedMonth = LedgerFormat.startOfMonth(Date())
        for bad in [Double.nan, .infinity, -.infinity] {
            let badDate = Date(timeIntervalSinceReferenceDate: bad)
            let monthStart = LedgerFormat.startOfMonth(badDate)
            XCTAssertTrue(
                monthStart.timeIntervalSinceReferenceDate.isFinite)
            XCTAssertEqual(
                calendar.dateComponents([.year, .month], from: monthStart).year,
                calendar.dateComponents([.year, .month], from: expectedMonth).year)
            XCTAssertEqual(
                calendar.component(.day, from: monthStart), 1)
            for granularity in TrendGranularity.allCases {
                let start = TrendCalculator.windowStart(
                    granularity: granularity,
                    windowOffset: 0,
                    referenceDate: badDate,
                    calendar: calendar)
                XCTAssertTrue(
                    start.timeIntervalSinceReferenceDate.isFinite)
                // 跌今日窗口：起點唔早過兩年前、唔遲過今日。
                XCTAssertLessThanOrEqual(start, Date())
                XCTAssertGreaterThan(
                    start.timeIntervalSinceNow,
                    -2 * 366 * 24 * 60 * 60)
            }
        }
    }
}
