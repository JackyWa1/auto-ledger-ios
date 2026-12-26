import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class PaymentContextTests: XCTestCase {
    private func expect(_ message: String, _ minor: Int, _ direction: TransactionDirection,
                        review: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .transaction(tx) = BankMessageParser.parse(message) else {
            return XCTFail(message, file: file, line: line)
        }
        XCTAssertEqual(tx.amountMinor, minor, message, file: file, line: line)
        XCTAssertEqual(tx.direction, direction, message, file: file, line: line)
        if review { XCTAssertTrue(tx.needsReview, message, file: file, line: line) }
    }

    func testAutoReloadSettlementRequiresItsOwnPrice() {
        for line in ["已自動增值 HK$200", "自动增值 HKD 200 已成功", "自動增值 HK$200 已完成",
                     "Auto-reload of HK$200 was successful", "Your Octopus was automatically topped up by HK$200"] {
            let text = "八達通\n" + line + "\n你的新餘額為 HK$208.50。"
            guard case .transaction(let tx) = BankMessageParser.parse(text) else {
                return XCTFail("Missing reload \(text)")
            }
            XCTAssertEqual(tx.amountMinor, 20000, text)
            XCTAssertEqual(tx.currencyCode, "HKD", text)
            XCTAssertEqual(tx.direction, .transfer, text)
            XCTAssertEqual(tx.destinationAccount, "八達通", text)
            XCTAssertTrue(tx.needsReview, text)
            XCTAssertFalse(tx.isWalletRide, text)
            XCTAssertNil(BankMessageParser.chargedRideMode(text), text)
        }
    }

    func testReloadStatusAndDamagedAmountsRefuseFallback() {
        for line in ["當餘額不足，系統將自動增值 HK$200。","自動增值申請獲批，增值額 HK$200。",
                     "自動增值 HK$200 未成功", "Auto-reload of HK$200 failed",
                     "Your new auto-reload amount is HK$200.", "已自動增值 HK$0",
                     "自動增值成功 HK$2\u{200B}00", "自動增值成功 HK$2 00",
                     "已自動增值 HK$200？", "自動增值成功 HK$1,00", "自動增值成功 HK$2.3.1"] {
            let text = "八達通\n" + line + "\n你的新餘額為 HK$208.50。"
            let parsed = BankMessageParser.parseDetailed(text)
            XCTAssertEqual(parsed.ignoreKind?.blocksAmountFallback, true, text)
            guard case .ignored = parsed.result else { return XCTFail("Unexpected reload \(text)") }
        }
    }

    func testActualFareAndRefundWithSeparateReloadSetting() {
        for footer in ["當餘額不足，系統將自動增值 HK$200。", "Your new auto-reload amount is HK$200.",
                       "八達通自動增值 HK$200 送 HK$10 現金券。"] {
            for line in ["鐵路：HK$15.80", "巴士 HK$15.80", "Railway: HK$15.80"] {
                let text = "八達通\n" + line + "\n" + footer
                expect(text, 1580, .expense, review: true)
                guard case .transaction(let tx) = BankMessageParser.parse(text) else {
                    return XCTFail(text)
                }
                XCTAssertEqual(tx.accountName, "八達通")
                XCTAssertTrue(tx.isWalletRide)
                XCTAssertFalse(tx.shouldTreatAsOctopusTopUp(merchant: tx.merchant, message: text))
                XCTAssertNil(BankMessageParser.chargedRideMode(text))
            }
            expect("八達通\n鐵路：HK$15.80。已退回車費 HK$4.50。\n" + footer, 450, .income, review: true)
            let failed = BankMessageParser.parseDetailed("八達通\n鐵路：HK$15.80。此交易沒有收費。\n" + footer)
            XCTAssertEqual(failed.ignoreKind?.blocksAmountFallback, true)
        }
    }

    func testAmountBetweenActionAndStatus() {
        for message in [
            "退款 HK$120.00 處理中，手續費 HK$3 已扣除",
            "退費 200 元 待處理，原付款成功",
            "提現：HKD 2,340.10 處理中",
            "提现 HKD 380 正在处理",
            "電匯 USD 530.95 處理中",
            "匯款 HKD 2,000.50 待處理"
        ] {
            let result = BankMessageParser.parseDetailed(message)
            guard case .ignored = result.result else { XCTFail(message); continue }
            XCTAssertNotEqual(result.ignoreKind, .noAmount, message)
        }
    }

    func testSeparateClausesDoNotCancelCompletedPayments() {
        expect("退款 HKD 500 已退回你的戶口", 50_000, .income)
        expect("提現成功 HKD 900 已存入你的銀行", 90_000, .transfer)
        expect("維修費 HKD 850 已支付", 85_000, .expense)
        expect("月費 HKD 288 已扣款", 28_800, .expense)
        expect("維修費 HKD 900 已支付，信用卡還款成功", 90_000, .transfer)
    }

    func testDepositAndTotalHaveSeparateCompletionStatus() {
        for separator in ["，", "；", "\n", "  "] {
            expect("合共 HKD 1,800" + separator + "訂金 HKD 600 已支付" + separator
                   + "尾數 HKD 1,200 到貨支付", 60_000, .expense, review: true)
        }
        expect("賣家已收到訂金 HKD 350，尾數 HKD 280 未付", 35_000, .income, review: true)
        expect("裝修已付訂金 HKD 8,000，尾款 HKD 32,000 已付款", 3_200_000, .expense)
        expect("訂金 HKD 600 及尾數 HKD 1,200，合共 HKD 1,800 已付款", 180_000, .expense)
    }

    func testSplitFieldsWithShortAmounts() {
        for separator in ["\n", "\r\n", "  ", "　"] {
            expect(["銀包", "合共 HK$47.40", "訂金 HK$15.80 已支付", "尾數 HK$31.60"]
                   .joined(separator: separator), 1580, .expense, review: true)
            expect(["分期總額 HK$47.40", "分3期", "每期 HK$15.80 已扣"]
                   .joined(separator: separator), 1580, .expense, review: true)
        }
        expect("訊息\n八達通\n鐵路：HK$8.40\n你的新餘額為 HK$122.50。", 840, .expense)
        expect("八達通\n鐵路：港幣 8.40\n你的新餘額為 港幣 122.50。", 840, .expense)
    }

    func testInstalmentMustShowPayment() {
        expect("分期總額 HKD 4,800，分6期，每期 HKD 800 已扣", 80_000, .expense, review: true)
        expect("每期已扣 HK$500，分期總額 HK$3,000", 50_000, .expense, review: true)
        for message in ["分期總額 HKD 4,800，分6期，每期 HKD 800",
                        "分期申請成功，尚未扣款，總額 HKD 4,800，每期 HKD 800"] {
            if case .transaction = BankMessageParser.parse(message) { XCTFail(message) }
        }
    }

    func testPendingAndCreditedRefundAmountsDiffer() {
        for message in ["退款 HK$300 等待處理", "退款 HK$300 尚待處理", "提現 HK$300 等待處理",
                        "匯款 HK$300 等待處理", "退款 HK$300 處理中，稍後會收到退款成功通知"] {
            if case .transaction = BankMessageParser.parse(message) { XCTFail(message) }
        }
        expect("退款 HK$300 處理中，實際已退回 HK$200", 20_000, .income, review: true)
        expect("退款 HK$300 等待處理，款項已退回你的戶口", 30_000, .income)
        expect("退款 HK$300 已到賬", 30_000, .income)
    }

    func testRailWithBankNotificationHeaderRequiresOctopus() {
        expect("銀行通知\n八達通\n鐵路：港幣 15.80\n你的新餘額為 港幣 31.60。", 1580, .expense)
        expect("銀行通知\n八達通\n鐵路：HK$15.80\n退款已入賬。", 1580, .income)
        expect("銀行通知\n八達通\n鐵路：HK$15.80\n自動增值成功 HK$200.00 餘額 HK$120.00。", 20000, .transfer)
        for message in ["銀行通知\n八達通\n已讀取卡\n此交易沒有收費。現時餘額為 HK$189.50。",
                        "銀行通知\n八達通\n鐵路：HK$0.00\n你的新餘額為 HK$189.50。",
                        "銀行通知\n鐵路：HK$15.80\n你的新餘額為 HK$189.50。"] {
            if case .transaction = BankMessageParser.parse(message) { XCTFail(message) }
        }
    }

    func testOctopusUnsuccessfulChargesBlockAmountFallback() {
        for status in ["未能扣款", "扣款未成功", "未成功扣款", "未能完成交易", "未能支付", "未能完成付款",
                       "無須扣款", "扣款被拒", "扣款已拒絕", "未有扣除", "並無扣款", "此交易未有收費"] {
            let text = "銀包\n八達通\n巴士：HK$15.80\n\(status)。現時餘額為 HK$189.50。"
            XCTAssertEqual(BankMessageParser.parseDetailed(text).ignoreKind?.blocksAmountFallback, true, status)
        }
        expect("八達通\n巴士：HK$15.80\n你的新餘額為 HK$-1.50。", 1580, .expense)
        expect("八達通\n地鐵：HK$15.80\n你的新餘額為 HK$1,234.50。", 1580, .expense)
        expect("八達通\n鐵路：HK$15.80\n你的新餘額為 HK$-1.50。", 1580, .expense)
    }

    func testRefundCreditWithBalanceInEitherOrder() {
        for credit in ["退款 HK$38.00 已退回你的戶口", "已退回 HK$38.00 至你的戶口",
                       "退款 HK$38.00 已入賬"] {
            for balance in ["可用餘額 HK$1,889.00", "餘額 HK$8.00"] {
                expect(credit + "，" + balance, 3800, .income)
                expect(balance + "。\n" + credit, 3800, .income)
            }
        }
        XCTAssertEqual(BankMessageParser.parseDetailed(
            "退款 HK$0.00 已退回你的戶口，可用餘額 HK$1,889.00").ignoreKind?.blocksAmountFallback, true)
    }

    func testRefundApplicationIsNotMoneyReceived() {
        for request in ["退款申請 HK$38.00 已受理", "退款 HK$38.00 已批核，稍後入賬",
                        "退款 HK$38.00 已完成審批", "已提交退款申請 HK$38.00",
                        "已申請退款 HK$38.00", "退款 HK$38.00 已完成後會通知你",
                        "退款申請 HK$38.00 已完成", "退款申請成功 HK$38.00"] {
            let result = BankMessageParser.parseDetailed(request + "，可用餘額 HK$1,889.00")
            XCTAssertEqual(result.ignoreKind?.blocksAmountFallback, true, request)
        }
        expect("退款申請已提交，HK$38.00 已退回你的戶口", 3800, .income)
        expect("退款 HK$38.00 已完成，下一單即減 HK$17.00", 3800, .income)
        expect("滿 HK$80 可用 HK$17 優惠券。退款 HK$38.00 已完成", 3800, .income)
        expect("退款 HK$38.00 已到賬，即減 HK$17.00", 3800, .income)
    }

    func testNoTitleAndSignedWalletFaresNeedIndependentEvidence() {
        for status in ["未能扣款", "扣款未成功", "扣款已拒絕", "未有收費"] {
            let raw = "巴士：HK$15.80\n\(status)。你的新餘額為 HK$180.00。"
            XCTAssertEqual(BankMessageParser.parseDetailed(raw).ignoreKind?.blocksAmountFallback, true, raw)
        }
        for label in ["港鐵", "巴士", "小巴", "渡輪", "電車", "的士"] {
            let raw = "八達通\n\(label)：HK$-1.80\n你的新餘額為 HK$189.50。"
            expect(raw, 180, .expense, review: true)
        }
        guard case let .transaction(fare) = BankMessageParser.parse(
            "八達通\n巴士：HK$15.80\n你的新餘額為 HK$-1.50。"
        ) else { return XCTFail("Missing fare") }
        XCTAssertFalse(fare.needsReview)
        XCTAssertEqual(fare.amountMinor, 1580)
    }

    func testRefundQuotesStayOutAndActualCreditBeatsRequest() {
        for text in ["已收到退款申請 HK$38.00，可用餘額 HK$1,889.00",
                     "已受理退款 HK$38.00", "退款成功後會發出通知 HK$38.00",
                     "若退款 HK$38 已完成，下一單即減 HK$17",
                     "上次退款 HK$38 已完成，立即下單即減 HK$17",
                     "如成功退款 HK$38 可再即減 HK$17",
                     "成功退款 HK$38 後即減 HK$17"] {
            XCTAssertEqual(BankMessageParser.parseDetailed(text).ignoreKind?.blocksAmountFallback, true, text)
        }
        expect("退款申請 HK$100 已受理，實際已退回 HK$38.00", 3800, .income, review: true)
        expect("退款 HK$38.00 已完成，送你 HK$17.00 優惠券", 3800, .income)
        expect("退款 HK$38.00 已完成，下一單即減 HK$17.00", 3800, .income)
    }

    func testReturnedRemainderIsItselfThePayment() {
        expect("八達通退卡按金及餘額 HKD 137.20 已退回你的銀行戶口", 13720, .income)
        expect("醫院按金餘額 HKD 6,420.00 已退回你的信用卡", 642000, .income)
        expect("按金 HKD 30,000.00 扣除清潔費 HKD 1,500.00 後，餘額 HKD 28,500.00 已退回戶口",
               2850000, .income)
        expect("朋友已退回旅行夾錢餘額 HKD 420.00，已存入你的戶口", 42000, .income)
        expect("已退回餘額 HK$123.00 至你的銀行", 12300, .income)
    }

    func testThreeFieldRefundWithIndependentShopAndOffer() {
        let credit = "退款 HK$38.00 已完成"
        let offer = "送你 HK$17.00 優惠券"
        for shop in ["小米食堂", "元氣壽司", "拼多多", "銀包", "商戶：Green Corner"] {
            for parts in [[credit, shop, offer], [shop, credit, offer], [shop, offer, credit]] {
                expect(parts.joined(separator: "\n"), 3800, .income)
            }
        }
        guard case let .transaction(row) = BankMessageParser.parse(
            [credit, "商戶：Green Corner", offer].joined(separator: "\n")
        ) else { return XCTFail("Should keep explicitly named shop") }
        XCTAssertEqual(row.merchant, "Green Corner")
        XCTAssertEqual(row.currencyCode, "HKD")
    }

    func testEnglishStoreRefundAndSeparateCouponNeedReview() {
        let coupon = "送你 HK$17.00 優惠券"
        for name in ["Green Corner", "Juniper Coffee", "Maple Leaf Bakery", "Sand Bay Cafe"] {
            for credit in ["退款 HK$38.00 已到賬", "成功退款 HK$38.00"] {
                for parts in [[name, credit, coupon], [credit, name, coupon], [coupon, credit, name]] {
                    let message = parts.joined(separator: "\n")
                    guard case let .transaction(row) = BankMessageParser.parse(message) else {
                        return XCTFail(message)
                    }
                    XCTAssertEqual(row.merchant, name)
                    XCTAssertEqual(row.amountMinor, 3800)
                    XCTAssertEqual(row.currencyCode, "HKD")
                    XCTAssertEqual(row.direction, .income)
                    XCTAssertTrue(row.needsReview)
                }
            }
        }
        for title in ["Your Last Corner", "Yesterday At Maple Leaf Bakery", "Original Transaction",
                      "Pending Green Corner", "Demo Bakery", "Sample Coffee", "Unpaid Cafe",
                      "Return To Store", "Redeem In Store", "Buy Coffee", "Promotion Corner",
                      "Coupon Corner", "Rejected Store", "Bonus Coffee"] {
            let message = [title, "退款 HK$38.00 已完成", coupon].joined(separator: "\n")
            XCTAssertEqual(BankMessageParser.parseDetailed(message).ignoreKind?.blocksAmountFallback, true, message)
        }
    }

    func testThirdLineCannotBeArbitraryHistoryOrStatus() {
        for extra in ["上次交易", "昨天於元氣壽司", "如於便利店", "曾經光顧茶餐廳",
                      "僅適用於百佳超市", "Last Starbucks", "If purchasing at Starbucks",
                      "申請中", "原交易：HK$88", "付款失敗", "商戶：HKD 88", "驗證碼 123456"] {
            let text = ["退款 HK$38.00 已完成", extra, "下一單即減 HK$17"].joined(separator: "\n")
            XCTAssertEqual(BankMessageParser.parseDetailed(text).ignoreKind?.blocksAmountFallback, true, text)
        }
    }
}
