import XCTest
@testable import AutoLedgerHK

/// Round206：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round202/198）。Web 修 mondayOf null／字串
/// throw、Invalid Date 週起點；dateKey null／字串
/// throw、Invalid Date 出「NaN-NaN-NaN」當未來；
/// addDaysKey 壞參數出 NaN key、true／[7] 當日數、
/// 2026-02-31 靜靜滾去 3 月；weeklyText null throw、
/// 缺欄／NaN 出 undefined／NaN 日、字串 topMerch／
/// topChange 出錯句；elapsedDaysIn null throw／壞
/// mp NaN 分母；inCurrentMonth／inStatsPeriod null
/// 或數字 date 交易 throw；categorySharePercents
/// 稀疏洞 NaN%、grand true／字串跌入 inf 縮放路。
/// Swift 修 TrendCalculator／StatsView mondayOfWeek
/// NaN／inf 日期窗口變 NaN（同 web 一把尺跌今日嗰週）。
final class OvernightRound206AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testMondayOfWeekNonFiniteDateFallsBackToThisWeek() {
        let calendar = Calendar.current
        for bad in [Double.nan, .infinity, -.infinity] {
            let monday = TrendCalculator.mondayOfWeek(
                containing: Date(
                    timeIntervalSinceReferenceDate: bad),
                calendar: calendar)
            XCTAssertTrue(
                monday.timeIntervalSinceReferenceDate.isFinite)
            // 週一起點（weekday 2 = 星期一），同今日相差
            // 唔過一週（跌今日嗰週，唔係遠古／未來）。
            XCTAssertEqual(
                calendar.component(.weekday, from: monday), 2)
            XCTAssertLessThan(
                abs(monday.timeIntervalSinceNow),
                8 * 24 * 60 * 60)
        }
    }

    func testMondayOfWeekNormalDateUnchanged() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // 2026-12-15 係星期二，週一起點 2026-12-14。
        let tuesday = calendar.date(
            from: DateComponents(
                year: 2026, month: 12, day: 15, hour: 12))!
        let monday = TrendCalculator.mondayOfWeek(
            containing: tuesday, calendar: calendar)
        let parts = calendar.dateComponents(
            [.year, .month, .day, .weekday], from: monday)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 12)
        XCTAssertEqual(parts.day, 14)
        XCTAssertEqual(parts.weekday, 2)
    }
}
