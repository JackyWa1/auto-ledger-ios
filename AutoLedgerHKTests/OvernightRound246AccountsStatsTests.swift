import XCTest
@testable import AutoLedgerHK

/// Round246：accounts/stats 新邊界（避開 round242）。
/// 戶口身份：The Bank of East Asia, Limited／The
/// Shanghai Commercial Bank Limited／The Standard
/// Chartered Bank (Hong Kong) Limited 以前 app 剝完
/// 公司後綴剩 the… 查唔到表、同本體拆身份（web
/// 認到），今輪 app 剝 the 查到表先算；無 The 滙豐
/// 全名 web 以前拆身份、app 一早認，web 補別名。
/// Web 另修 mortgage／invest／wedding 模擬壞型別同
/// Calc 壞 date／商戶／offset／todayKey（web-only）。
final class OvernightRound246AccountsStatsTests: XCTestCase {

    func testTheLegalNameAccountIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "The Bank of East Asia, Limited", "東亞銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "The Shanghai Commercial Bank Limited", "上海商業銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "The Standard Chartered Bank (Hong Kong) Limited",
            "渣打銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Hongkong and Shanghai Banking Corporation", "匯豐"))
        // 卡同銀行本體照舊分開，表外 The 公司名唔亂合併。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "The Hang Seng Credit Card Limited", "恒生"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "The ABC Bank Limited", "ABC"))
    }
}
