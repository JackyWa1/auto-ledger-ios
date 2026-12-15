import XCTest
@testable import AutoLedgerHK

/// Round190：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round186/182）。Web 修 stats/trend/budget 粒度
/// in-session 損壞（range／標籤／toggle 對唔上）、shift／
/// 揀柱參數 NaN 令 offset 卡死、cardSettings／catIcons／
/// customCats／cardMap／merchantRules 容器損壞寫入遺失
/// 或 throw、卡提醒清單 dueDay true／[15] 照收、__proto__
/// 卡清單消失；Swift 修 AccountBalanceCalculator.totals
/// ±inf 結餘並存 net 變 NaN 出 0、同 assets／liabilities
/// 飽和值對唔上（同 CategoryBudgets round178 一把尺）。
final class OvernightRound190AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    private func balance(
        _ name: String, _ minor: Int, double: Double?
    ) -> AccountBalanceCalculator.Balance {
        AccountBalanceCalculator.Balance(
            name: name, balanceMinor: minor,
            doubleBalanceMinor: double)
    }

    func testTotalsInfinityPairDoesNotPoisonNet() {
        // +inf 同 -inf 並存：net 0，兩邊各自飽和。
        let totals = AccountBalanceCalculator.totals(balances: [
            balance("a", Int.max, double: .infinity),
            balance("b", Int.min, double: -.infinity),
        ])
        XCTAssertEqual(totals.netMinor, 0)
        XCTAssertEqual(totals.assetsMinor, Int.max)
        XCTAssertEqual(totals.liabilitiesMinor, Int.max)

        // inf 加有限值：跟夾後量級計，唔出 NaN 歸零。
        let mixed = AccountBalanceCalculator.totals(balances: [
            balance("a", Int.max, double: .infinity),
            balance("b", -500, double: -500),
        ])
        XCTAssertEqual(mixed.assetsMinor, Int.max)
        XCTAssertEqual(mixed.liabilitiesMinor, 500)
        // Double(Int.max) 本身係 2^63，減 500 捨入返去，
        // saturatingInt 夾 Int.max（唔係 NaN 歸零）。
        XCTAssertEqual(mixed.netMinor, Int.max)
    }

    func testTotalsNaNAndFiniteUnchanged() {
        // NaN 照舊跳過；有限 >Int.max 真額唔夾（round158）。
        let totals = AccountBalanceCalculator.totals(balances: [
            balance("a", 0, double: .nan),
            balance("b", 30_000, double: 30_000),
            balance("c", -10_000, double: -10_000),
        ])
        XCTAssertEqual(totals.netMinor, 20_000)
        XCTAssertEqual(totals.assetsMinor, 30_000)
        XCTAssertEqual(totals.liabilitiesMinor, 10_000)

        let huge = AccountBalanceCalculator.totals(balances: [
            balance("a", Int.max, double: Double(Int.max) * 2),
            balance("b", Int.min, double: -Double(Int.max)),
        ])
        XCTAssertEqual(huge.netMinor, Int.max)
        XCTAssertEqual(huge.assetsMinor, Int.max)
        XCTAssertEqual(huge.liabilitiesMinor, Int.max)
    }
}
