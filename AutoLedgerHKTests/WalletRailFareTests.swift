import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class WalletRailFareTests: XCTestCase {
    private func checkFare(_ raw: String, minor: Int, file: StaticString = #filePath, line: UInt = #line) {
        let result = BankMessageParser.parseDetailed(raw)
        guard case .transaction(let item) = result.result else {
            return XCTFail("Expected a charged rail fare", file: file, line: line)
        }
        XCTAssertNil(result.ignoreKind, file: file, line: line)
        XCTAssertEqual(item.amountMinor, minor, file: file, line: line)
        XCTAssertEqual(item.currencyCode, "HKD", file: file, line: line)
        XCTAssertEqual(item.direction, .expense, file: file, line: line)
        XCTAssertEqual(item.category, .transport, file: file, line: line)
        XCTAssertEqual(item.merchant, "鐵路", file: file, line: line)
        XCTAssertEqual(item.accountName, "八達通", file: file, line: line)
        XCTAssertEqual(item.destinationAccount, "", file: file, line: line)
        XCTAssertFalse(item.needsReview, file: file, line: line)
        XCTAssertFalse(BankMessageParser.isOctopusTopUp(merchant: item.merchant, message: "銀包 " + raw),
                       file: file, line: line)
    }

    func testWalletRailAmountBeforeBalance() {
        let fields = "八達通\n鐵路：HK$15.80\n你的新餘額為 HK$123.45 。"
        checkFare(fields, minor: 1580)
        checkFare("銀包\n" + fields, minor: 1580)
        checkFare(fields.replacingOccurrences(of: "\n", with: " "), minor: 1580)
        checkFare("鐵路：HK$15.80\n你的新餘額為 HK$123.45 。", minor: 1580)
    }

    func testSpacesAndVaryingFares() {
        checkFare("Wallet\nOctopus\n鐵路: HK$ 8.20\n你的新餘額為 HK$-2.50。", minor: 820)
        checkFare("八達通\n鐵路：HK$2.00", minor: 200)
        checkFare("八達通\n鐵路：ＨＫ＄６．２０\n你的新餘額為 HK$1,050.50。", minor: 620)
        checkFare("八達通 鐵路：HKD 15.8 餘額 HKD 9.50", minor: 1580)
    }

    func testNoChargeAndBalanceNeverUseShortcutAmountFallback() {
        let examples = [
            "八達通\n已讀取卡\n此交易沒有收費。現時餘額為 HK$123.45 。",
            "八達通\n已讀取卡\n此交易沒有收費。",
            "八達通\n你的新餘額為 HK$123.45 。",
            "八達通\n鐵路：HK$0.00\n你的新餘額為 HK$123.45。",
            "八達通\n鐵路：\n你的新餘額為 HK$123.45。",
            "銀包\n八達通\n鐵路：HK$1.2.3\n你的新餘額為 HK$123.45。"
        ]
        for raw in examples {
            let result = BankMessageParser.parseDetailed(raw)
            if case .transaction = result.result { XCTFail("Unexpected booking for \(raw)") }
            XCTAssertEqual(result.ignoreKind?.blocksAmountFallback, true, raw)
        }
    }

    func testTapOnlyRailMerchantAndAccount() {
        XCTAssertEqual(BankMessageParser.parseAmountString("15.8")?.amountMinor, 1580)
        XCTAssertEqual(BankMessageParser.category(merchant: "鐵路", message: ""), .transport)
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "八達通 鐵路"), "八達通")
        XCTAssertFalse(BankMessageParser.isOctopusTopUp(merchant: "鐵路", message: "銀包 八達通"))
    }

    func testRefundAndCompletedReloadAreNotRailExpenses() {
        guard case .transaction(let refund) = BankMessageParser.parse("八達通\n鐵路：HK$12.50\n退款已入賬。"),
              case .transaction(let reload) = BankMessageParser.parse("八達通\n鐵路：HK$12.50\n自動增值成功 HK$200.00 餘額 HK$120.00。")
        else { return XCTFail("Missing refund or reload") }
        XCTAssertEqual(refund.direction, .income)
        XCTAssertEqual(reload.direction, .transfer)
        XCTAssertEqual(reload.amountMinor, 20000)
    }
}
