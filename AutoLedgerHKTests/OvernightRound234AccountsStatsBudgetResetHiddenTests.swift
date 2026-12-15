import XCTest
@testable import AutoLedgerHK

/// Round234：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round230/226）。Web 修戶口身份拆開：恒生銀行
/// 有限公司／中銀香港有限公司（有限公司後綴剝唔走）、
/// 八達通卡／咭、中國工商銀行亞洲／中國建設銀行亞洲
/// 全名、PAO Bank 以前同本體係兩個戶口，結餘／期初／
/// 隱藏／重置全部拆開計；app 一早同一身份（aliases
/// round26＋bankIdentity corporateSuffixes），呢度鎖住
/// app 嗰把尺，唔好日後改到同 web 對唔上。Web 另修
/// trialEnd 日超界 banner、訂閱模擬壞型別、
/// subscriptionCalc 壞 date／商戶／offset／todayKey
/// （web-only，冇 Swift 對應）。
final class OvernightRound234AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testCorporateSuffixAccountIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "恒生銀行有限公司", "恒生"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "渣打銀行有限公司", "渣打"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "中銀香港有限公司", "中銀"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "恒生銀行 (香港) 有限公司", "恒生銀行"))
        // 卡同銀行本體照舊分開，表外公司名唔亂合併。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "恒生信用卡", "恒生"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "ABC公司", "ABC"))
    }

    func testWalletAndAsiaBankFullNameIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "八達通卡", "八達通"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "八達通咭", "八達通"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "中國工商銀行亞洲", "ICBC"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "中國建設銀行亞洲", "CCB"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "PAO Bank", "平安壹賬通銀行"))
    }
}
