import XCTest
@testable import AutoLedgerHK

/// Round250：accounts/stats 新邊界（避開 round246）。
/// 戶口身份：Oversea-Chinese Banking Corporation
/// (Hong Kong) Limited 以前 app 剝完公司後綴剩
/// overseachinesebanking 查唔到表、同 OCBC 拆
/// 身份；web 別名拼錯 overseas（多個 s）一齊拆，
/// 今輪兩邊補 overseachinesebanking。Web 另修
/// baby／reno／retire 模擬壞型別同 Calc 壞 date／
/// 商戶／offset／todayKey（web-only）。
final class OvernightRound250AccountsStatsTests: XCTestCase {

    func testOCBCLegalNameAccountIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Oversea-Chinese Banking Corporation Limited",
            "華僑銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Oversea-Chinese Banking Corporation "
                + "(Hong Kong) Limited", "OCBC"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "滙豐銀行有限公司", "HSBC"))
        // 卡同銀行本體照舊分開，表外 Banking
        // Corporation 名唔亂合併。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "OCBC Credit Card Limited", "OCBC"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "ABC Banking Corporation Limited", "ABC"))
    }
}
