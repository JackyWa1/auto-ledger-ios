import XCTest
@testable import AutoLedgerHK

/// Round198：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round194/190）。Web 修 restoreAccount 陣列／
/// bool 名 String() 化真係恢復戶口（round194 修
/// hideAccount、恢復漏咗）、sameAccountIdentity／
/// isHiddenAccountName／accResetFor 陣列名對上真戶口、
/// defaultVisibleAccount 物件 preferred、forecastSummary
/// Invalid Date 預測靜靜變零／字串 ref throw、
/// debtRequiredBudget null 項 throw＋字串結餘接駁計大
/// 十倍、debtSimulate apr 'x' 令結餘 NaN 永遠還唔完；
/// Swift 修 TrendCalculator.summary 同
/// ForecastCalculator.doubleAverageMinor ±inf 並存變
/// NaN 毒死總額／平均（round190 totals、round194 NaN
/// 樣本同一把尺漏網）。
final class OvernightRound198AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    private func bucket(
        _ index: Int, total: Int, double: Double?
    ) -> TrendBucket {
        TrendBucket(
            index: index,
            start: Date(timeIntervalSince1970: Double(index) * 86_400),
            end: Date(
                timeIntervalSince1970: Double(index + 1) * 86_400),
            totalMinor: total, count: 1,
            doubleTotalMinor: double)
    }

    func testTrendSummaryPlusMinusInfinityKeepsFinite() {
        // +inf／-inf 並存：有限 bucket 照計，平均唔出 NaN。
        let summary = TrendCalculator.summary(of: [
            bucket(0, total: Int.max, double: .infinity),
            bucket(1, total: Int.min, double: -.infinity),
            bucket(2, total: 30_000, double: 30_000),
        ])
        XCTAssertEqual(summary.totalMinor, 30_000)
        XCTAssertEqual(summary.averageMinor, 10_000)
        XCTAssertEqual(summary.effectiveDoubleAverage, 10_000)
        XCTAssertEqual(summary.maxBucket?.index, 0)

        // 單邊 inf 語意不變（round186）：照飽和 Int.max。
        let inf = TrendCalculator.summary(of: [
            bucket(0, total: Int.max, double: .infinity),
            bucket(1, total: 10_000, double: 10_000),
        ])
        XCTAssertEqual(inf.totalMinor, Int.max)
        XCTAssertEqual(inf.maxBucket?.index, 0)
    }

    func testForecastAveragePlusMinusInfinityKeepsFinite() {
        // ±inf 成對相抵，樣本數不變，有限樣本照計。
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.infinity, -.infinity, 300]),
            100)
        // 相抵回 0 不變（round194 期望）。
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.infinity, -.infinity]),
            0)
        // 淨低單邊 inf 照飽和（round158/194 期望不變）：
        // 夾 Int.max 再除會得返一半，唔可以咁修。
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [.infinity, 100]),
            Int.max)
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.infinity, .infinity, -.infinity, 300]),
            .infinity)
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [-.infinity, 100]),
            -.infinity)
        // NaN 樣本當 0 不變（round194）。
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.nan, 300, 600]),
            300)
    }
}
