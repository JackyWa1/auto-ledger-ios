import XCTest
@testable import AutoLedgerHK

/// v4.1.194 (Wong 2026-12-16 截圖 + r685-687)：八達通
/// 巴士車費唔係增值轉賬／餐飲；登記／PIN／QR／自動增值
/// 設定等錢未郁通知唔入帳；退款保障唔翻收入；OCR 空格
/// 金額唔變 HK$1；PayMe/FPS 收到係收入。
final class V4194OctopusFareLifecycleTests: XCTestCase {

    private func assertCase(_ message: String,
                            _ direction: TransactionDirection,
                            _ amountMinor: Int,
                            category: ExpenseCategory? = nil,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            XCTAssertEqual(txn.direction, direction, message,
                           file: file, line: line)
            XCTAssertEqual(txn.amountMinor, amountMinor, message,
                           file: file, line: line)
            if let category = category {
                XCTAssertEqual(txn.category, category, message,
                               file: file, line: line)
            }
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

    func testOctopusFareIsExpenseTransport() {
        assertCase("八達通\n巴士：HK$7.20\n你的新餘額為 HK$149.90。",
                   .expense, 720, category: .transport)
        assertCase("八達通\n港鐵：HK$12.50\n你的新餘額為 HK$137.40。",
                   .expense, 1250, category: .transport)
        assertCase("八達通扣賬 HK$12.50", .expense, 1250,
                   category: .transport)
        assertCase("閣下以八達通於麥當勞付款 HKD 68",
                   .expense, 6800, category: .dining)
    }

    func testGenuineOctopusTopUpStaysTransfer() {
        assertCase("Mox\nOCL*OCTOPUS 消費 HKD 100.00\n信用卡 •••• 1234",
                   .transfer, 10000)
        assertCase("八達通\n增值 +HK$100.00\n新餘額 HKD 250.50",
                   .transfer, 10000)
    }

    func testLifecycleNoticesIgnored() {
        assertIgnored("轉數快登記成功，每日收款限額 HKD 200,000")
        assertIgnored("你的 PIN 已更改，每日轉賬限額 HKD 50,000")
        assertIgnored("PayMe 二維碼已過期，金額 HK$210.00")
        assertIgnored("已掃描 PayMe 二維碼，請確認付款 HK$265.00")
        assertIgnored("自動增值已啟用，當餘額低於 HK$50 將增值 HK$500")
        assertIgnored("現金回贈 HK$55.00 已過期，冇款項存入")
        assertIgnored("收款請求 HK$300.00，請確認")
    }

    func testDirectionAndAmountFixes() {
        assertCase("惠康簽賬 HKD 128.50，付款成功，退款保障 HKD 10,000",
                   .expense, 12850)
        assertCase("惠康簽賬 HKD 1 28.50，付款成功", .expense, 12850)
        assertCase("PayMe：May Chan 已支付 HK$200.00 俾你",
                   .income, 20000)
        assertCase("轉數快 +HK$200.00", .income, 20000)
        assertCase("支付宝返现 ¥18.80 已到账", .income, 1880)
        assertCase("AlipayHK 自動增值完成，HK$300.00 已由銀行戶口轉入",
                   .transfer, 30000)
    }
}
