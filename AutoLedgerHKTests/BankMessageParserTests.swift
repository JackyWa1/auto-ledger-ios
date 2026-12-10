import XCTest
@testable import AutoLedgerHK

/// 所有範例訊息都係合成嘅，唔係真實銀行訊息，唔含任何個人資料。
final class BankMessageParserTests: XCTestCase {

    private func parsed(_ message: String, file: StaticString = #filePath, line: UInt = #line) -> ParsedTransaction {
        switch BankMessageParser.parse(message) {
            case .transaction(let transaction):
            return transaction
            case .ignored(let reason):
            XCTFail("預期成功解析，但被忽略：\(reason)", file: file, line: line)
            // XCTFail 之後仍然要回傳一個值俾 compiler。
            return ParsedTransaction(
            amountMinor: 0,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "",
            category: .other,
            cardLast4: nil,
            needsReview: true,
            reviewReasons: [reason],
            fingerprint: ""
        )
        }
    }

    func testSupermarketExpenseIgnoresBalance() {
        let result = parsed("【合成範例】閣下信用卡(尾1234)於百佳簽賬 HKD 342.50，結餘 HKD 12,345.67")
        XCTAssertEqual(result.amountMinor, 34250)
        XCTAssertEqual(result.currencyCode, "HKD")
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "百佳")
        XCTAssertEqual(result.category, .supermarket)
        XCTAssertEqual(result.cardLast4, "1234")
        XCTAssertFalse(result.needsReview)
    }

    func testIncomeSalary() {
        let result = parsed("【合成範例】閣下戶口已存入薪金 HKD 25,000.00，結餘 HKD 40,000.00")
        XCTAssertEqual(result.amountMinor, 2_500_000)
        XCTAssertEqual(result.direction, .income)
        // 冇商戶名，應該標記待確認。
        XCTAssertTrue(result.needsReview)
    }

    func testOTPIgnored() {
        let result = BankMessageParser.parse("【合成範例】你的一次性密碼是 123456，切勿向任何人透露。")
        guard case .ignored = result else {
            return XCTFail("驗證碼訊息應該被忽略")
        }
    }

    func testPromotionIgnored() {
        let result = BankMessageParser.parse("【合成範例】推廣優惠：立即申請信用卡，迎新獎賞高達 HKD 800！")
        guard case .ignored = result else {
            return XCTFail("推廣訊息應該被忽略")
        }
    }

    func testForeignCurrencyExpense() {
        let result = parsed("【合成範例】Your card ending 9876 was charged USD 19.99 at NETFLIX.COM. Available balance USD 500.00")
        XCTAssertEqual(result.amountMinor, 1999)
        XCTAssertEqual(result.currencyCode, "USD")
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.category, .subscription)
        XCTAssertEqual(result.cardLast4, "9876")
    }

    func testOctopusMTRTransport() {
        let result = parsed("【合成範例】八達通於港鐵站扣賬 HK$12.50")
        XCTAssertEqual(result.amountMinor, 1250)
        XCTAssertEqual(result.currencyCode, "HKD")
        XCTAssertEqual(result.category, .transport)
    }

    func testSupermarketDollarSign() {
        let result = parsed("【合成範例】閣下於惠康付款 $88.20")
        XCTAssertEqual(result.amountMinor, 8820)
        XCTAssertEqual(result.currencyCode, "HKD")
        XCTAssertEqual(result.merchant, "惠康")
        XCTAssertEqual(result.category, .supermarket)
    }

    func testRefundIsIncome() {
        let result = parsed("【合成範例】商戶：莎莎 已退款 HKD 199.00 入閣下信用卡(尾1234)")
        XCTAssertEqual(result.amountMinor, 19900)
        XCTAssertEqual(result.direction, .income)
        XCTAssertEqual(result.merchant, "莎莎")
    }

    func testJapaneseYenNoMinorUnits() {
        let result = parsed("【合成範例】閣下於東京購物簽賬 JPY 12,000")
        XCTAssertEqual(result.amountMinor, 12000)
        XCTAssertEqual(result.currencyCode, "JPY")
    }

    func testBalanceOnlyIgnored() {
        let result = BankMessageParser.parse("【合成範例】閣下戶口結餘 HKD 40,000.00")
        guard case .ignored = result else {
            return XCTFail("純結餘通知應該被忽略")
        }
    }

    func testInferAccountName() {
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "Octopus", message: "扣賬 HK$12.50"), "八達通")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "Mox", message: "簽賬 HKD 100"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "WeChat Pay 付款 HKD 50"), "WeChat Pay")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "微信支付 HKD 50"), "WeChat Pay")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "信用卡簽賬 HKD 100"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "付款 HKD 100"), "現金")
    }

    func testFingerprintStableAndDistinct() {
        let a = BankMessageParser.fingerprint(for: "簽賬 HKD 100")
        let b = BankMessageParser.fingerprint(for: "簽賬 HKD 100")
        let c = BankMessageParser.fingerprint(for: "簽賬 HKD 101")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }
}
