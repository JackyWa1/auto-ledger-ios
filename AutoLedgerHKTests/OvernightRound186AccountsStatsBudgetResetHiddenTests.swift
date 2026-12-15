import XCTest
@testable import AutoLedgerHK

/// Round186：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round182/178）。Web 修 _trendOffset in-session
/// NaN／Infinity 出「NaN/NaN」標籤、true／1.7 去未來
/// 窗口兼 shift 卡死、statsDir／hide／_dailyLimit／
/// aiGroup 損壞、容器欄位損壞成字串／陣列寫入靜默遺失、
/// constructor／__proto__ 名戶口／分類／商戶消失或毒
/// map／render throw；Swift 修 TrendCalculator.summary
/// 一個 NaN bucket 毒死總額／平均變 0、maxBucket 首項
/// NaN 揀唔走（同 CategoryBudgets round178 NaN 守衛）。
final class OvernightRound186AccountsStatsBudgetResetHiddenTests:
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

    func testTrendSummaryNaNBucketDoesNotPoisonTotal() {
        // NaN bucket 當 0，其他 bucket 照計。
        let summary = TrendCalculator.summary(of: [
            bucket(0, total: 0, double: .nan),
            bucket(1, total: 30_000, double: 30_000),
            bucket(2, total: 10_000, double: 10_000),
        ])
        XCTAssertEqual(summary.totalMinor, 40_000)
        XCTAssertEqual(summary.averageMinor, 13_333)
        XCTAssertEqual(summary.maxBucket?.index, 1)
    }

    func testTrendSummaryNaNAndInfinityUnchanged() {
        // ±inf 照飽和（round178 一把尺），正常值不變。
        let inf = TrendCalculator.summary(of: [
            bucket(0, total: 0, double: .nan),
            bucket(1, total: Int.max, double: .infinity),
        ])
        XCTAssertEqual(inf.totalMinor, Int.max)
        XCTAssertEqual(inf.maxBucket?.index, 1)

        let normal = TrendCalculator.summary(of: [
            bucket(0, total: 500, double: nil),
            bucket(1, total: 1_500, double: nil),
        ])
        XCTAssertEqual(normal.totalMinor, 2_000)
        XCTAssertEqual(normal.averageMinor, 1_000)
        XCTAssertEqual(normal.maxBucket?.index, 1)

        let empty = TrendCalculator.summary(of: [])
        XCTAssertEqual(empty.totalMinor, 0)
        XCTAssertNil(empty.maxBucket)
    }
}
