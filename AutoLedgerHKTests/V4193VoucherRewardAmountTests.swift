import XCTest
@testable import AutoLedgerHK

/// v4.1.193 (Wong 2026-12-16 截圖)：真支出 139.04 元
/// 夾「点击领1元话费券」，以前揀咗券額 1 元入帳。
/// 券／紅包／返現／回贈額唔係交易金額，有真交易額
/// 並列嗰陣揀真交易額；得獎勵額一個（現金回贈已
/// 存入）照舊收入；純券推廣冇交易照舊忽略。
final class V4193VoucherRewardAmountTests: XCTestCase {

    private func assertCase(_ message: String,
                            _ direction: TransactionDirection,
                            _ currency: String, _ amountMinor: Int,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            XCTAssertEqual(txn.direction, direction, message,
                           file: file, line: line)
            XCTAssertEqual(txn.currencyCode, currency, message,
                           file: file, line: line)
            XCTAssertEqual(txn.amountMinor, amountMinor, message,
                           file: file, line: line)
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)",
                    file: file, line: line)
        }
    }

    private func assertIgnored(_ message: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        if case .transaction(let txn) = BankMessageParser.parse(message) {
            XCTFail("應該忽略「\(message)」，實際入帳 "
                    + "\(txn.currencyCode) \(txn.amountMinor) "
                    + "\(txn.direction)",
                    file: file, line: line)
        }
    }

    func testVoucherRewardAmountNotPicked() {
        // Wong 截圖原文
        assertCase("交易提醒\n你有一筆139.04元的支出，点击领1元话费券。",
                   .expense, "HKD", 13904)
        assertCase("交易提醒：你有一筆139.04元的支出，點擊領1元話費券。",
                   .expense, "HKD", 13904)
        assertCase("AlipayHK 付款成功 HKD 88.00，獲得 HKD 5.00 紅包",
                   .expense, "HKD", 8800)
        assertCase("消費 HKD 200.00 成功，返現 HKD 10.00 將於下月入賬",
                   .expense, "HKD", 20000)
        assertCase("領取 HKD 20.00 優惠券後，付款成功 HKD 66.00",
                   .expense, "HKD", 6600)
        assertCase("賬單 HKD 880.00，優惠券抵扣 HKD 100.00，實際支付 HKD 780.00",
                   .expense, "HKD", 78000)
        assertCase("你有一筆50元的支出，已獲得5元优惠券",
                   .expense, "HKD", 5000)
        // 得獎勵額一個照舊收入，簽賬滿門檻唔搶
        assertCase("現金回贈 HKD 86.20 已存入，簽賬滿 HKD 1,000 雙倍",
                   .income, "HKD", 8620)
        // 純券推廣冇真交易，照舊忽略
        assertIgnored("點擊領1元话费券，數量有限")
        assertIgnored("點擊領取 HKD 20.00 優惠券，數量有限，立即領取")
    }
}
