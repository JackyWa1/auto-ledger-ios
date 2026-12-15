import XCTest
@testable import AutoLedgerHK

/// Round166：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round158/162）。Web 修頁首總額／預算期間已用行
/// 雙負號、預算分類行淨退款紅色 $-x、零預算 AI 卡 0%＋
/// 冇超支提示、AI 使最多分類揀淨退款類、統計柱負總額
/// compact 標籤、統計日粒度下一段／swipe 卡死＋週粒度
/// 下一段掣冇停用、損壞 opening/balAdj ''/null/bool
/// 食 preset 期初、卡設定編輯欄損壞值原樣出；Swift 修
/// 分類預算排序 percent 封頂後跟已花絕對值、預算行零
/// cap 未花紅色空條。
final class OvernightRound166AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    // MARK: - Category budget sort uncapped ratio

    func testCategoryBudgetSortByUncappedRatio() {
        // 兩類 percent 顯示都封頂 Int.max：餐飲預算細
        // （HKD 1 → 100 minor）真比例大交通（HKD 10 →
        // 1000 minor），但已花絕對值交通大啲。
        // 以前 percent 同分跟已花排，交通排先；跟未封頂
        // ratio 餐飲先。
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": Int.max, "交通": Int.max],
            budgets: ["餐飲": 1, "交通": 10],
            convert: { $0 },
            doubleTotalsByRaw: [
                "餐飲": Double(Int.max) * 20,
                "交通": Double(Int.max) * 30
            ])
        XCTAssertEqual(statuses.count, 2)
        XCTAssertEqual(statuses.first?.category, .dining)
        XCTAssertEqual(
            statuses[0].percent, statuses[1].percent)
        XCTAssertGreaterThan(
            statuses[0].sortRatio, statuses[1].sortRatio)
    }

    func testCategoryBudgetSortRatioNormalAndNaN() {
        let normal = CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: 5_000,
            budgetDisplayMinor: 10_000,
            level: 0,
            doubleSpentMinor: 5_000)
        XCTAssertEqual(normal.sortRatio, 0.5, accuracy: 0.0001)
        // 淨退款 ratio 負數（排序次序同 round154 一致）。
        let refund = CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: -3_000,
            budgetDisplayMinor: 10_000,
            level: 0,
            doubleSpentMinor: -3_000)
        XCTAssertEqual(refund.sortRatio, -0.3, accuracy: 0.0001)
        // NaN／零預算當 0，同 percent 一把尺。
        let nan = CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: 0,
            budgetDisplayMinor: 10_000,
            level: 0,
            doubleSpentMinor: .nan)
        XCTAssertEqual(nan.sortRatio, 0)
        let zeroBudget = CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: 5_000,
            budgetDisplayMinor: 0,
            level: 0,
            doubleSpentMinor: 5_000)
        XCTAssertEqual(zeroBudget.sortRatio, 0)
    }

    // MARK: - Budget row over-cap colour判定

    func testBudgetIsOverCapZeroCapUnspentNotOver() {
        // 日預算啱啱歸零、今日未花／淨退款：唔紅。
        XCTAssertFalse(BudgetCalculator.isOverCap(
            doubleSpentMinor: 0, budgetMinor: 0))
        XCTAssertFalse(BudgetCalculator.isOverCap(
            doubleSpentMinor: -5_000, budgetMinor: 0))
        // 零預算已花 >0：紅（同 progressFraction 填滿一致）。
        XCTAssertTrue(BudgetCalculator.isOverCap(
            doubleSpentMinor: 5_000, budgetMinor: 0))
        // 負預算（本月已超支）照紅，就算今日淨退款。
        XCTAssertTrue(BudgetCalculator.isOverCap(
            doubleSpentMinor: -5_000, budgetMinor: -10_000))
        // 正預算：100% 紅、未到唔紅、NaN 唔紅。
        XCTAssertTrue(BudgetCalculator.isOverCap(
            doubleSpentMinor: 10_000, budgetMinor: 10_000))
        XCTAssertFalse(BudgetCalculator.isOverCap(
            doubleSpentMinor: 9_999, budgetMinor: 10_000))
        XCTAssertFalse(BudgetCalculator.isOverCap(
            doubleSpentMinor: .nan, budgetMinor: 10_000))
        XCTAssertFalse(BudgetCalculator.isOverCap(
            doubleSpentMinor: .nan, budgetMinor: 0))
    }
}
