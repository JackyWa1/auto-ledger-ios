import XCTest
@testable import AutoLedgerHK

/// Round178：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round174/170）。Web 修訂閱 in-session 損壞值
/// （a=true 出 $0.01、a=[2000] 照入、a=Infinity 每月
/// 總額 Infinity、null 項／subs 字串 render crash、
/// 未知顯示貨幣總額 NaN；normalize 一早消毒）、
/// amountMinor／hkdMinor／toHkdMinor 有限天文數字
/// in-session 總額 1e306（normalize 封頂 MAX_MINOR）、
/// fmt(-0) 出「$ -0.00」、自訂戶口數字名入淨資產；
/// Swift 修分類預算 Status.sortRatio 未飽和已花 ±inf
/// 出 ±inf（statuses() 一早夾 Int.max 量級，直接入
/// Status 漏咗，同 percent 封頂對唔上）。
final class OvernightRound178AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    private func status(
        doubleSpent: Double,
        budget: Int = 10_000
    ) -> CategoryBudgetStore.Status {
        CategoryBudgetStore.Status(
            category: .dining,
            spentMinor: 0,
            budgetDisplayMinor: budget,
            level: 0,
            doubleSpentMinor: doubleSpent)
    }

    func testSortRatioClampsInfiniteSpent() {
        // +inf 已花：夾 Int.max 量級除預算，唔出 inf。
        let pos = status(doubleSpent: .infinity)
        XCTAssertTrue(pos.sortRatio.isFinite)
        XCTAssertEqual(
            pos.sortRatio,
            Double(Int.max) / 10_000.0,
            accuracy: 1.0)
        // -inf 已花：夾 -Int.max 量級，排序照墊底。
        let neg = status(doubleSpent: -.infinity)
        XCTAssertTrue(neg.sortRatio.isFinite)
        XCTAssertEqual(
            neg.sortRatio,
            -Double(Int.max) / 10_000.0,
            accuracy: 1.0)
        XCTAssertLessThan(neg.sortRatio, pos.sortRatio)
    }

    func testSortRatioNormalUnchanged() {
        XCTAssertEqual(
            status(doubleSpent: 5_000).sortRatio,
            0.5, accuracy: 0.0001)
        // 有限 >Int.max 真額照留（round166 未封頂排序），
        // 唔俾今輪 inf 夾值誤殺。
        let huge = status(
            doubleSpent: Double(Int.max) * 30,
            budget: 100)
        XCTAssertEqual(
            huge.sortRatio,
            Double(Int.max) * 30 / 100.0,
            accuracy: Double(Int.max) / 100.0)
        // NaN／零預算照舊回 0。
        XCTAssertEqual(status(doubleSpent: .nan).sortRatio, 0)
        XCTAssertEqual(
            status(doubleSpent: 5_000, budget: 0).sortRatio, 0)
    }
}
