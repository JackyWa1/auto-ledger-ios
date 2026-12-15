import XCTest
@testable import AutoLedgerHK

/// Round242：accounts/stats 新邊界（避開 round238）。
/// 戶口身份：帶標點法定名（Hang Seng Bank Ltd.／
/// Hang Seng Bank, Limited／HSBC (Hong Kong) Ltd.）
/// web 以前標點留喺查表 key、公司後綴剝唔走同本體
/// 拆身份，今輪 web 修；app compact 只留字母數字
/// 一早認，呢度鎖住兩邊一致。Web 另修 student／
/// freelance／car 模擬壞型別同 Calc 壞 date／商戶／
/// offset／todayKey（web-only，冇 Swift 對應）。
final class OvernightRound242AccountsStatsTests: XCTestCase {

    func testPunctuatedLegalNameAccountIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Hang Seng Bank Ltd.", "恒生"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Hang Seng Bank, Limited", "恒生銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "HSBC (Hong Kong) Ltd.", "匯豐"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "Mox Bank Ltd.", "Mox"))
        // 卡同銀行本體照舊分開，表外公司名唔亂合併。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "Hang Seng Credit Card Ltd.", "恒生"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "ABC Ltd.", "ABC"))
    }
}
