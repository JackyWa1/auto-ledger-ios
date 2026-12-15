import XCTest
@testable import AutoLedgerHK

/// Round162：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round150/154/158）。Web 修趨勢負 bucket 跌出
/// 圖外、日曆／每日／交易行雙負號、預算日可用除數唔包
/// 今日兼過去月除 1、損壞預算得 budgetPeriodData 夾、
/// 卡設定清單／編輯／儲存 exact key 拆身份、損壞
/// dueDay/remindDays、戶口詳情開戶／調整硬寫 HKD、負
/// 總額柱透明空柱；Swift 修 alias 期初逐格飽和加次序
/// 依賴、分類預算剩額用飽和已花、零預算進度空條、
/// 預測兩邊 -inf 俾哨兵食咗回 0。
final class OvernightRound162AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    // MARK: - Opening alias saturation order

    func testOpeningAliasSumOrderIndependent() {
        let cap = FeatureStore.maxConvertedMinor
        // [cap, cap, -cap] 真額 = cap；逐格飽和加會出 0
        // 或者跟 Dictionary 次序隨機。
        let opening: [String: Int] = [
            "ABC": cap, "abc": cap, "ＡＢＣ": -cap
        ]
        XCTAssertEqual(
            AccountBalanceCalculator.openingMinor(
                forAccount: "Abc", openingBalances: opening),
            cap)
        // 兩格 cap 真額 2cap，最後先夾返 cap（唔溢出）。
        XCTAssertEqual(
            AccountBalanceCalculator.openingMinor(
                forAccount: "ABC",
                openingBalances: ["ABC": cap, "abc": cap]),
            cap)
        // 正負相抵真額 0。
        XCTAssertEqual(
            AccountBalanceCalculator.openingMinor(
                forAccount: "ABC",
                openingBalances: ["ABC": cap, "abc": -cap]),
            0)
    }

    func testBalancesOpeningAliasMergedOnce() {
        let cap = FeatureStore.maxConvertedMinor
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        let reference = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 15,
                                 hour: 12)) ?? .distantPast
        let balances = AccountBalanceCalculator.balances(
            transactions: [],
            openingBalances: [
                "ABC": cap, "abc": cap, "ＡＢＣ": -cap
            ],
            knownAccounts: ["ABC"],
            referenceDate: reference,
            resetSchedules: [:],
            hiddenAccounts: [],
            calendar: calendar)
        // 同一身份一行，結餘正數（cap 量級換算），唔係
        // 逐格飽和加出嘅 0。
        XCTAssertEqual(balances.count, 1)
        XCTAssertGreaterThan(balances.first?.balanceMinor ?? 0, 0)
        XCTAssertGreaterThan(
            balances.first?.effectiveDoubleBalance ?? 0, 0)
    }

    // MARK: - Category budget remaining unsaturated

    func testCategoryBudgetRemainingUsesDoubleSpent() {
        // 真額已花 2×Int.max、預算 10000：剩額飽和
        // Int.min 量級，唔係用飽和 spent 計出嘅
        // 10000-Int.max（超支額少一半）。
        let status = CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: Int.max,
            budgetDisplayMinor: 10_000,
            level: 2,
            doubleSpentMinor: Double(Int.max) * 2)
        XCTAssertEqual(status.remainingMinor, Int.min)
        // 正常路徑不變。
        let normal = CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: 3_000,
            budgetDisplayMinor: 10_000,
            level: 0,
            doubleSpentMinor: 3_000)
        XCTAssertEqual(normal.remainingMinor, 7_000)
        // NaN 已花當 0，同 percent 一把尺。
        let nan = CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: 0,
            budgetDisplayMinor: 10_000,
            level: 0,
            doubleSpentMinor: .nan)
        XCTAssertEqual(nan.remainingMinor, 10_000)
        XCTAssertEqual(nan.percent, 0)
    }

    // MARK: - Budget progress zero cap

    func testBudgetProgressZeroCapSpentFillsBar() {
        // 日預算啱啱歸零（已花＝月預算）但今日已花 >0：
        // 填滿，唔空條扮未用（同 web round154 一把尺）。
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: 5_000, budgetMinor: 0), 1)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: 5_000, budgetMinor: -10_000), 1)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: 0, budgetMinor: 0), 0)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: -5_000, budgetMinor: 0), 0)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: .nan, budgetMinor: 0), 0)
        // 正常路徑不變。
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                doubleSpentMinor: 5_000, budgetMinor: 10_000),
            0.5, accuracy: 0.0001)
    }

    // MARK: - Forecast negative infinity

    func testForecastPredictedBothNegativeInfinity() {
        // 兩邊真 -inf：回 -inf（顯示飽和 Int.min），
        // 唔俾 NaN 哨兵食咗變 0。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: -.infinity,
                current: -.infinity, remaining: 0),
            -.infinity)
        // 一邊 NaN、一邊 -inf：跟 -inf 嗰邊。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: .nan,
                current: -.infinity, remaining: 0),
            -.infinity)
        // 兩邊 NaN 照舊回 0（round158）。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: .nan, current: .nan, remaining: .nan),
            0)
    }
}
