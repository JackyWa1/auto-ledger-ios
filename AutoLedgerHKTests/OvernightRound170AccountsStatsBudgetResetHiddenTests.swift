import XCTest
@testable import AutoLedgerHK

/// Round170：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round166/162）。Web 修 hkdMinor 任何值都信
/// （0 令成筆變 $0、符號相反令退款變支出、'abc' 令
/// 總額 NaN）、toHkdMinor 損壞／零目的地入賬、自訂
/// 戶口 bal 損壞值（'abc' 淨資產 NaN、true $0.01、
/// '10000' 字串接駁大十倍）、changeMonth 超出最新
/// 月份卡死返唔到嚟、分類／商戶詳情總額符號顏色
/// 倒轉；Swift 修 AI stat card 預算使用 % 漏夾值
/// （hero round154 已夾、stat card 照出負 %／inf%）、
/// 柱頂 compact 負額「$-1.5M」符號位置。
final class OvernightRound170AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    // MARK: - Budget used percent clamp (stat card + hero)

    func testBudgetUsedPercentClampsRefundAndOverflow() {
        // 正常：用咗一半。
        XCTAssertEqual(
            BudgetCalculator.usedPercent(
                doubleSpentMinor: 5_000, budgetMinor: 10_000),
            50, accuracy: 0.0001)
        // 淨退款月：以前 stat card 出「-13%」，夾 0。
        XCTAssertEqual(
            BudgetCalculator.usedPercent(
                doubleSpentMinor: -1_300, budgetMinor: 10_000),
            0)
        // 有限大額除細預算溢出 inf：封頂 Int.max，
        // 唔出「inf%」（同 hero／分類預算 percent 一把尺）。
        XCTAssertEqual(
            BudgetCalculator.usedPercent(
                doubleSpentMinor: .infinity, budgetMinor: 100),
            Double(Int.max))
        XCTAssertEqual(
            BudgetCalculator.usedPercent(
                doubleSpentMinor: Double(Int.max) * 20,
                budgetMinor: 100),
            Double(Int.max))
        // NaN／零預算／負預算回 0（caller 出「未設定」）。
        XCTAssertEqual(
            BudgetCalculator.usedPercent(
                doubleSpentMinor: .nan, budgetMinor: 10_000),
            0)
        XCTAssertEqual(
            BudgetCalculator.usedPercent(
                doubleSpentMinor: 5_000, budgetMinor: 0),
            0)
        XCTAssertEqual(
            BudgetCalculator.usedPercent(
                doubleSpentMinor: 5_000, budgetMinor: -10_000),
            0)
    }

    // MARK: - Compact bar amount negative sign placement

    func testCompactAmountNegativeSignBeforeDollar() {
        // 以前「$-1.5M」負號夾喺 $ 同數字中間，同 web
        // round166 柱頂「-$1.5M」同小額「-12」對唔上。
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -150_000_000,
                displayCurrency: "HKD"),
            "-$1.5M")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -150_000, displayCurrency: "JPY"),
            "-$150K")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -100_000_000_000_000,
                displayCurrency: "HKD"),
            "-$1T")
        // 正額／小額負額不變。
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: 150_000_000,
                displayCurrency: "HKD"),
            "$1.5M")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -1_200, displayCurrency: "HKD"),
            "-12")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: 0, displayCurrency: "HKD"),
            "0")
    }
}
