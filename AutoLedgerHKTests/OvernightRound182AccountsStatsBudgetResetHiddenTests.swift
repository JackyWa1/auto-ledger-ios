import XCTest
@testable import AutoLedgerHK

/// Round182：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round178/174）。Web 修 cardDueInfo dueDay／
/// remindDays in-session true／[15] 經 +v 照收（normalize
/// round174 一早擋）、monthOffset in-session 1.7 出
/// 「1.7000…月」標籤／true 當下個月／Infinity 去 3026 年、
/// stats 週／日 offset NaN 出「NaN月NaN日」、txns
/// in-session null／字串項同 null／數字 date 成版 render
/// throw；Swift 修 LedgerMonthNavigation.clamped 只有
/// 上限冇下限，offset -99999 導航卡死（month(byAdding:)
/// 一早夾 ±12000，狀態同顯示對唔上，同 web -12000 一把尺）。
final class OvernightRound182AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testMonthNavigationClampedLowerBound() {
        // 極端負 offset 夾返 -12000，唔好卡死導航。
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(-99_999, maxOffset: 2),
            -12_000)
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(Int.min, maxOffset: 0),
            -12_000)
    }

    func testMonthNavigationClampedNormalUnchanged() {
        // 正常範圍／上限行為照舊（round135）。
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(-5, maxOffset: 2), -5)
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(0, maxOffset: 2), 0)
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(3, maxOffset: 2), 2)
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(-12_000, maxOffset: 2),
            -12_000)
        // maxOffset 損壞負值照舊當 0。
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(1, maxOffset: -3), 0)
    }
}
