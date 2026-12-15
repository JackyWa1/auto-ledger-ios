import XCTest
@testable import AutoLedgerHK

/// Round202：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round198/194）。Web 修 subNextDueKey null
/// 訂閱／字串・物件 ref throw、Invalid Date ref 唔滾
/// 過期到期日；remainingSubsThisMonth 壞 ref throw／
/// Invalid Date 靜靜回 0（預測未到期訂閱消失）；
/// categorySharePercents 非陣列 values throw、±inf
/// 分類唔相抵；openingOf／accBalanceMinor(NoReset)
/// null 戶口 throw；accountNumMapSum 陣列名對上真
/// 戶口期初。Swift 修 LedgerStats.categorySharePercents
/// Double 版 ±inf 並存正 inf 食晒 100%（同 Trend／
/// Forecast round198 一把尺成對相抵）。
final class OvernightRound202AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testCategorySharePlusMinusInfinityCancels() {
        // ±inf 成對相抵，有限分類照計加埋 100。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, -.infinity, 300, 300],
                grandDoubleTotal: 600),
            [0, 0, 50, 50])
        // 淨低單邊 inf 照食晒（round150 期望不變）。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, .infinity, -.infinity, 300],
                grandDoubleTotal: .infinity),
            [0, 100, 0, 0])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, 100],
                grandDoubleTotal: .infinity),
            [100, 0])
        // 相抵後冇有限額：全零，唔扮加得埋。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, -.infinity],
                grandDoubleTotal: 0),
            [0, 0])
        // 正常最大餘數法不變。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [1, 1, 1], grandDoubleTotal: 3),
            [34, 33, 33])
    }

    func testCategoryShareNetNegativeInfinity() {
        // 淨負 inf 主導：佔比全零，唔出負百分比／NaN。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, -.infinity, -.infinity, 300],
                grandDoubleTotal: -.infinity),
            [0, 0, 0, 0])
        // NaN 分類語意不變（round142/150）。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [100, .nan], grandDoubleTotal: 100),
            [100, 0])
    }
}
