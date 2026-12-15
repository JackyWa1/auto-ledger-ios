import XCTest
@testable import AutoLedgerHK

/// Round194：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round190/186）。Web 修 setTab 壞參數熄晒 page
/// 再 throw、setSub 壞參數收埋所有分頁、changeMonth
/// NaN／小數毒入存檔 monthOffset、stats offset／dayShift
/// 本身損壞令 shift／揀柱卡死、selectTrendPoint／aiGroup
/// 字串型別令詳情同選中狀態對唔上、hideAccount／
/// setAccReset 物件名寫垃圾 key 入存檔；Swift 修
/// ForecastCalculator NaN 樣本毒晒平均、current／remaining
/// 其中一邊 NaN 令已知組件救唔返。
final class OvernightRound194AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testForecastAverageNaNSampleCountsAsZero() {
        // 一個 NaN 樣本當 0，樣本數不變，其餘月份照計
        // （同 TrendCalculator round186 NaN bucket 一把尺）。
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.nan, 300, 600]),
            300)
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.nan, .nan]),
            0)
        // ±inf 語意不變（round158）：inf 照留、相抵跌 0。
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [.infinity, 100]),
            Int.max)
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.infinity, -.infinity]),
            0)
        // 正常路徑不變。
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [300, 600, 900]),
            600)
    }

    func testForecastPredictedNaNComponentKeepsOther() {
        // current NaN、remaining 已知：預測最少跟 remaining。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: 10, current: .nan, remaining: 50),
            50)
        // remaining NaN、current 已知：跟 current。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: 10, current: 80, remaining: .nan),
            80)
        // 既有語意不變（round158/162）：平均邊贏、全 NaN
        // 回 0、兩邊 -inf 飽和唔跌 0。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: 200, current: .nan, remaining: 50),
            200)
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: .nan, current: .nan, remaining: .nan),
            0)
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: -.infinity, current: -.infinity,
                remaining: 0),
            -.infinity)
    }
}
