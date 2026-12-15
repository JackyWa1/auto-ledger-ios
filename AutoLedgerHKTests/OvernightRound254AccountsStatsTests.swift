import XCTest
@testable import AutoLedgerHK

/// Round254：accounts/stats 新邊界（避開 round250）。
/// 戶口身份簡稱 web/app 唔齊：BOCOM／Airstar／
/// 華僑／建銀／Nanyang web 認、app 以前拆身份；
/// PAO／PAOB 兩邊都漏，今輪補齊（web 同步補
/// scb／ncb／pao，app 一早認 scb／ncb）。Web 另修
/// debt／charity／sideHustle 模擬壞型別同 Calc 壞
/// date／商戶／offset／todayKey（web-only）。
final class OvernightRound254AccountsStatsTests: XCTestCase {

    func testShortFormBankAccountIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "HSBC HK", "HSBC"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "SCB", "渣打銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "NCB", "南洋商業銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "BOCOM", "交通銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "PAO", "平安壹賬通銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "PAOB", "平安壹賬通銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Airstar", "天星銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "華僑", "OCBC"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "建銀", "建銀亞洲"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Nanyang", "南洋商業銀行"))
        // 卡同銀行本體照舊分開，表外 Bank 名唔亂合併。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "SCB Credit Card", "渣打銀行"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "ABC Bank", "ABC"))
    }
}
