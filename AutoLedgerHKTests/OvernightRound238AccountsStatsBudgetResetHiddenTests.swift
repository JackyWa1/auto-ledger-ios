import XCTest
@testable import AutoLedgerHK

/// Round238：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round234/230）。戶口身份：股份有限公司
/// 後綴以前剝剩「…股份」查唔到銀行表（web 同步修）；
/// app 漏咗 Chiyu Banking Corporation／ICBC Asia／
/// CCB Asia／Ping An OneConnect 英文全名同螞蟻／
/// 富融／天星／大眾／集友／南洋／花旗／永隆簡稱
/// （web 一早同一身份）；平安壹賬通舊 alias key
/// 用賬、identityKey folding 做帳永遠查唔中，
/// PAO Bank 同中文名一直拆開。Web 另修 pet／
/// emergency／rent 模擬壞型別同 Calc 壞 date／
/// 商戶／offset／todayKey（web-only，冇 Swift 對應）。
final class OvernightRound238AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testJointStockSuffixAccountIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "恒生銀行股份有限公司", "恒生"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "中國銀行（香港）股份有限公司", "中銀"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "中國建設銀行（亞洲）股份有限公司", "CCB"))
        // 卡同銀行本體照舊分開，表外公司名唔亂合併。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "恒生信用卡股份有限公司", "恒生"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "ABC股份有限公司", "ABC"))
    }

    func testEnglishFullNameAndShortNameIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Chiyu Banking Corporation Limited", "集友銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Industrial and Commercial Bank of China (Asia) Limited",
            "ICBC"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "China Construction Bank (Asia) Corporation Limited",
            "CCB"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Ping An OneConnect Bank (Hong Kong) Limited",
            "平安壹賬通"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "PAO Bank", "平安壹賬通銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "螞蟻", "螞蟻銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "富融", "富融銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "天星", "天星銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "大眾", "大眾銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "集友", "集友銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "南洋", "南洋商業銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "花旗", "花旗銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "永隆", "永隆銀行"))
    }
}
