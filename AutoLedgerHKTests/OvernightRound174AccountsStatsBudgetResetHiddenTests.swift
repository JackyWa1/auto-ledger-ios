import XCTest
@testable import AutoLedgerHK

/// Round174：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round170/166）。Web 修 normalizeState 還原路徑
/// bool／陣列／null 金額照收（budgetMinor true 變 1 仙、
/// [500000] 照入、null 變零預算；opening／balAdj／自訂
/// bal／amountMinor／hkdMinor／訂閱／卡日同類，in-session
/// round166/170 守衛漏咗還原路徑）、sanitizedBudgetMinor
/// in-session 同類、未知貨幣 NaN 總額＋fmt 出
/// 「undefined 100.00」、hiddenAccounts 非陣列令 render
/// crash；Swift 修 weekChangeRatio／monthChangePercent／
/// 分類升幅 percent 漏夾值（上期 1 仙、今期大額出天文
/// % 撐爆版面，usedPercent round170 已夾、呢三處漏）。
final class OvernightRound174AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    private func summary(
        thisWeek: Double, lastWeek: Double
    ) -> WeeklySavingsSummary {
        WeeklySavingsSummary(
            thisWeekExpenseMinor: 0,
            lastWeekExpenseMinor: 0,
            topCategoryName: nil, topCategoryMinor: 0,
            subscriptionMonthMinor: 0,
            subscriptionMonthCount: 0,
            monthExpenseMinor: 0,
            doubleThisWeekMinor: thisWeek,
            doubleLastWeekMinor: lastWeek)
    }

    // MARK: - Week change ratio clamp

    func testWeekChangeRatioNormalUnchanged() {
        // 今週係上週兩倍：+100%（ratio 1.0）。
        XCTAssertEqual(
            summary(thisWeek: 20_000, lastWeek: 10_000)
                .weekChangeRatio ?? 0,
            1.0, accuracy: 1e-9)
        // 今週零支出：-100%（ratio -1.0）。
        XCTAssertEqual(
            summary(thisWeek: 0, lastWeek: 10_000)
                .weekChangeRatio ?? 0,
            -1.0, accuracy: 1e-9)
        // 上週零／淨退款：nil（caller 出文案）。
        XCTAssertNil(
            summary(thisWeek: 10_000, lastWeek: 0)
                .weekChangeRatio)
        XCTAssertNil(
            summary(thisWeek: 10_000, lastWeek: -5_000)
                .weekChangeRatio)
    }

    func testWeekChangeRatioClampsAstronomical() {
        // 上週 1 仙、今週天文數字：以前 ratio 天文，
        // changeText 出「▲ 100000000000%」撐爆版面；
        // 夾到顯示 % 唔過 Int.max（同 usedPercent 一把尺）。
        let ratio = summary(
            thisWeek: Double(Int.max) * 1_000,
            lastWeek: 1).weekChangeRatio
        XCTAssertEqual(
            ratio ?? 0, Double(Int.max) / 100.0,
            accuracy: 1.0)
        // 有限但超夾值一樣夾。
        let finite = summary(
            thisWeek: 1e18, lastWeek: 1).weekChangeRatio
        XCTAssertEqual(
            finite ?? 0, Double(Int.max) / 100.0,
            accuracy: 1.0)
    }

    func testWeekChangeRatioNonFiniteTotalsNil() {
        // NaN／inf 總額以前出「nan%／inf%」；當冇得比。
        XCTAssertNil(
            summary(thisWeek: .nan, lastWeek: 10_000)
                .weekChangeRatio)
        XCTAssertNil(
            summary(thisWeek: .infinity, lastWeek: 10_000)
                .weekChangeRatio)
        XCTAssertNil(
            summary(thisWeek: 10_000, lastWeek: .infinity)
                .weekChangeRatio)
        XCTAssertNil(
            summary(thisWeek: 10_000, lastWeek: .nan)
                .weekChangeRatio)
    }
}
