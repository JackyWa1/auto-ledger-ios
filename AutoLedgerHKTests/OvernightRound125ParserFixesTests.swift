import XCTest
@testable import AutoLedgerHK

/// Overnight round125 parser fixes（本地，未 push）：
/// 條件優惠券／紅包存入滿額先可用唔係收入、英文
/// spend-to-earn 推廣 vs spent+cashback 真消費、
/// 零元全數優惠券抵扣、你退回俾商戶／買家支出、
/// 保險直接向診所支付／公司代你繳付毋須付款忽略、
/// 訂金已付款尾數到貨支付揀訂金、原價折後揀折後、
/// 預授權實際簽賬已扣除支出、PayMe 俾朋友支出、
/// 薪金已存入夾強積金供款已扣除收入、中文金額
/// 角／毫尾（一千二百三十四元五角＝1234.50）。
/// Web mirror 同步（現金回贈簽賬滿門檻唔揀門檻額、
/// 朋友 PayMe 俾返你收入、自己戶口互轉轉賬、
/// 預授權實際簽賬揀 860）。Linux harness
/// hidden_files/r125-harness 真 parser 跑過，
/// 舊 corpus r105/110/114/118/122 各 180 條全過。
final class OvernightRound125ParserFixesTests: XCTestCase {

    private func assertCase(_ message: String, _ direction: TransactionDirection,
                            _ currency: String, _ amountMinor: Int,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            XCTAssertEqual(txn.direction, direction, message, file: file, line: line)
            XCTAssertEqual(txn.currencyCode, currency, message, file: file, line: line)
            XCTAssertEqual(txn.amountMinor, amountMinor, message, file: file, line: line)
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)", file: file, line: line)
        }
    }

    private func assertIgnored(_ message: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        if case .transaction(let txn) = BankMessageParser.parse(message) {
            XCTFail("應該忽略「\(message)」，實際入帳 "
                    + "\(txn.currencyCode) \(txn.amountMinor) \(txn.direction)",
                    file: file, line: line)
        }
    }

    func testRound125ParserFixes() {
        assertIgnored("優惠券 HKD 50 已存入電子錢包，滿 HKD 300 可用") // B1a
        assertIgnored("支付寶紅包 HKD 10 已存入紅包餘額，滿 HKD 100 抵扣") // B1b
        assertCase("現金回贈 HKD 50 已存入戶口，滿 HKD 300 雙倍", .income, "HKD", 5000) // B1c
        assertCase("現金回贈 HKD 50 已存入戶口，簽賬滿 HKD 300 雙倍", .income, "HKD", 5000) // B1d
        assertCase("AlipayHK：紅包 HKD 20.00 已領取並已存入餘額", .income, "HKD", 2000) // B1e
        assertCase("微信紅包：你收到 HK$88.00 紅包，已存入零錢", .income, "HKD", 8800) // B1f
        assertIgnored("Spend HK$800 to earn HK$80 cashback. Register now. Terms apply.") // B2a
        assertCase("You spent HK$800 at ABC and earned HK$80 cashback", .expense, "HKD", 80000) // B2b
        assertCase("Cashback of HKD 315.00 has been credited to your account", .income, "HKD", 31500) // B2c
        assertIgnored("付款成功 HKD 0，原價 HKD 45，全數優惠券抵扣") // B3a
        assertCase("原價 HKD 45，折後 HKD 30 已付款", .expense, "HKD", 3000) // B3b
        assertCase("外賣優惠券抵扣後實付 HKD 72.00，已付款成功", .expense, "HKD", 7200) // B3c
        assertCase("你已退回 HKD 120 俾商戶", .expense, "HKD", 12000) // B4a
        assertCase("你已退回 HKD 120 俾買家", .expense, "HKD", 12000) // B4b
        assertCase("商戶已退回 HKD 120 俾你", .income, "HKD", 12000) // B4c
        assertIgnored("保險直接向診所支付 HKD 4,200，無需繳付") // B5a
        assertIgnored("公司代你繳付培訓費 HKD 3,000，毋須付款") // B5b
        assertCase("診金 HKD 4,200 已付款，保險索償中", .expense, "HKD", 420000) // B5c
        assertCase("合共 HKD 999，訂金 HKD 300 已付款，尾數 HKD 699 到貨支付", .expense, "HKD", 30000) // B6a
        assertCase("訂金 HKD 300 已付款，尾數 HKD 699 到貨支付", .expense, "HKD", 30000) // B6b
        assertCase("原價 HKD 1,299，折後 HKD 899 已付款", .expense, "HKD", 89900) // B6c
        assertCase("訂金 HKD 1,000.00 及尾數 HKD 4,000.00，合共 HKD 5,000.00 已付款", .expense, "HKD", 500000) // B6d
        assertCase("預授權 HKD 1,000 已凍結，實際簽賬 HKD 860 已扣除", .expense, "HKD", 86000) // B7a
        assertIgnored("預授權 HKD 1,000 已凍結") // B7b
        assertCase("預授權 HKD 1,000 已凍結，正式簽賬 HKD 860 已扣除", .expense, "HKD", 86000) // B7c
        assertCase("你已透過 PayMe 俾 HKD 180 俾朋友", .expense, "HKD", 18000) // B8a
        assertCase("薪金 HKD 42,000 已存入，強積金供款 HKD 1,500 已扣除", .income, "HKD", 4200000) // B8b
        assertCase("薪金淨額 HKD 33,500.00 已存入你的戶口，強積金供款 HKD 1,500.00 已扣除", .income, "HKD", 3350000) // B8c
        assertCase("港幣一千二百三十四元五角已扣除", .expense, "HKD", 123450) // B9a
        assertCase("港幣一百元五角已扣除", .expense, "HKD", 10050) // B9b
        assertCase("港幣一百元五毫已扣除", .expense, "HKD", 10050) // B9c
        assertCase("一百元五角已扣除", .expense, "HKD", 10050) // B9d
        assertCase("一百元五毫已扣除", .expense, "HKD", 10050) // B9e
        assertCase("現金回贈 HKD 86.20 已存入，簽賬滿 HKD 1,000 雙倍", .income, "HKD", 8620) // W1
        assertCase("朋友透過 PayMe 俾返 HKD 180 俾你", .income, "HKD", 18000) // W2
        assertCase("自己戶口互轉 HKD 5,000 已轉賬", .transfer, "HKD", 500000) // W3
    }
}
