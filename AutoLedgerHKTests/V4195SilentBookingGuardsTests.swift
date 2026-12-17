import XCTest
@testable import AutoLedgerHK

/// v4.1.195: negated/future refund, zero offset, paused
/// membership, quote/unpaid/due, amount choice, second-hand,
/// credit-card due notice, mortgage/insurance/education/FX/
/// investment lifecycle. Genuine completed controls book.
final class V4195SilentBookingGuardsTests: XCTestCase {

    private func assertCase(_ message: String,
                            _ direction: TransactionDirection,
                            _ amountMinor: Int,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            XCTAssertEqual(txn.direction, direction, message,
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

    func testNegatedAndFutureRefundIgnored() {
        assertIgnored("退款申請不予退回，金額 HKD 500")
        assertIgnored("恕不退款，訂單金額 HKD 500")
        assertIgnored("退费被拒，金额 HKD 500")
        assertIgnored("退款 HKD 500 將全數退回你的戶口")
        assertIgnored("退款 HKD 500 處理中，預計3日到賬，原付款成功")
        assertIgnored("退款 HKD 500 處理中，手續費 HKD 20 已扣除")
        // Genuine refund credited still books as income.
        assertCase("退款 HKD 500 已退回你的戶口", .income, 50000)
    }

    func testZeroOffsetAndCouponPaid() {
        assertIgnored("訂單 HKD 200，優惠券全數抵扣，實付 $0")
        assertIgnored("積分全數抵扣，實付0，商品 HKD 300")
        assertCase("訂單原價 HKD 200，優惠券抵扣 HKD 50，實付 HKD 150 已付款",
                   .expense, 15000)
    }

    func testMembershipPausedAndPendingDebit() {
        assertIgnored("會籍已暫停，下期不扣 HKD 500")
        assertIgnored("月費 HKD 500 扣款處理中")
        assertIgnored("訂閱待審批後扣除 HKD 88")
        assertIgnored("已跳過本月會員費 HKD 500")
        assertCase("健身月費 HKD 500 已扣除", .expense, 50000)
    }

    func testQuoteUnpaidDueAndControls() {
        assertIgnored("維修估價 HKD 800")
        assertIgnored("裝修報價 HKD 80,000")
        assertIgnored("預約成功，到場付款 HKD 600")
        assertIgnored("到店時支付 HKD 600")
        assertIgnored("學費 HKD 5,000 尚未繳付")
        assertIgnored("預計費用 HKD 800")
        assertIgnored("應付金額 HKD 800")
        assertIgnored("應繳 HKD 800")
        assertIgnored("禮券剩餘未使用 HKD 300")
        assertCase("維修費 HKD 800 已支付", .expense, 80000)
        assertCase("學費 HKD 5,000 已繳付", .expense, 500000)
        assertCase("月費 HKD 500 已扣款", .expense, 50000)
    }

    func testAmountChoice() {
        assertCase("訂金 HKD 200 已支付，尾數 HKD 250",
                   .expense, 20000)
        assertCase("總額 HKD 450，訂金 HKD 200 已付，尾數 HKD 250",
                   .expense, 20000)
        assertCase("AA食飯已付 HKD 88，總額 HKD 352",
                   .expense, 8800)
        assertCase("分期總額 HKD 3,600，分6期，每期 HKD 600 已扣",
                   .expense, 60000)
        assertIgnored("分期申请通过，尚未扣款，总额 HKD 3,600，每期 HKD 600")
    }

    func testSecondHandAndWithdrawal() {
        assertIgnored("買家出價 HKD 500，請回覆接受或拒絕")
        assertIgnored("賣家拒絕議價 HKD 450")
        assertIgnored("你已撤回出價 HKD 500")
        assertIgnored("Buyer offered HKD 500, accept or decline")
        assertIgnored("提現 HKD 1,000 處理中")
        assertIgnored("提現失敗 HKD 1,000")
        assertCase("賣家已收到訂金 HKD 200，尾數 HKD 250 未付",
                   .income, 20000)
        assertCase("二手相機已售出，買家已付款 HKD 2,000",
                   .income, 200000)
        assertCase("購買二手相機已付款 HKD 2,000",
                   .expense, 200000)
        assertCase("提現成功 HKD 1,000，已存入銀行戶口",
                   .transfer, 100000)
    }

    func testCreditCardDueAndRepayment() {
        assertIgnored("信用卡到期還款日為5月1日，應繳 HKD 5,000，免息還款期至5月1日")
        assertIgnored("信用卡結欠 HKD 5,000，免息還款期內還款")
        assertIgnored("免息还款期至5月1日，最低还款 HKD 250")
        assertCase("信用卡還款 HKD 5,000 已還款，最低還款 HKD 250",
                   .transfer, 500000)
        assertCase("信用卡還款成功 HKD 5,000", .transfer, 500000)
    }

    func testMortgageInsuranceEducationFxInvestment() {
        assertIgnored("按揭放款 HKD 4,000,000 已存入賣方律師樓戶口")
        assertIgnored("保單寬限期內，尚欠保費 HKD 3,000")
        assertIgnored("保單已lapse，未繳金額 HKD 3,000")
        assertIgnored("入學按金 HKD 10,000 尚未繳付")
        assertIgnored("留位訂金 HKD 5,000，請於截止日前付款")
        assertIgnored("電匯 HKD 10,000 處理中")
        assertIgnored("限價兌換已取消，未成交，金額 USD 1,000")
        assertIgnored("匯率報價 USD 1,000 約得 HKD 7,800")
        assertIgnored("買入股票申請已提交，金額 HKD 10,000，未成交")
        assertIgnored("加密貨幣買入處理中，金額 HKD 5,000")
        assertCase("買入股票 HKD 10,000 已扣除", .transfer, 1000000)
    }

    func testV194Preserved() {
        assertCase("八達通\n巴士：HK$7.20\n你的新餘額為 HK$149.90。",
                   .expense, 720)
        assertIgnored("自動增值已啟用，當餘額低於 HK$50 將增值 HK$500")
        assertIgnored("收款請求 HK$300.00，請確認")
    }
}
