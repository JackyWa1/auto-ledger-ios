import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class RetailOfferTests: XCTestCase {
    private func assertOffer(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let result = BankMessageParser.parseDetailed(text)
        guard case .ignored = result.result else {
            return XCTFail("Offer captured: \(text)", file: file, line: line)
        }
        XCTAssertEqual(result.ignoreKind, .promo, text, file: file, line: line)
        XCTAssertTrue(result.ignoreKind?.blocksAmountFallback == true, text, file: file, line: line)
    }

    private func check(_ text: String, _ amount: Int, _ code: String, _ direction: TransactionDirection,
                       review: Bool? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard case .transaction(let tx) = BankMessageParser.parse(text) else {
            return XCTFail("Payment lost: \(text)", file: file, line: line)
        }
        XCTAssertEqual(tx.amountMinor, amount, text, file: file, line: line)
        XCTAssertEqual(tx.currencyCode, code, text, file: file, line: line)
        XCTAssertEqual(tx.direction, direction, text, file: file, line: line)
        if let review { XCTAssertEqual(tx.needsReview, review, text, file: file, line: line) }
    }

    func testBankThresholdAndVoucherNeverSupplyTheShortcutAmount() {
        for offer in [
            "資產增值\n新資金達 HK$100,000 可享年利率 4%。",
            "资产增值\n新资金达 HK$100,000 可享年利率 4%。",
            "財富管理\n存入新資金滿 HK$50,000，享特惠年息 3.8%。",
            "最新消息\n八達通自動增值 HK$200 送 HK$10 現金券。",
            "HK$30 禮券\n八達通增值 HK$200 即送 HK$10 優惠券。",
            "Enjoy 4% p.a. on new funds of HK$50,000."
        ] {
            assertOffer(offer)
        }
    }

    func testSeparateReceiptWinsOverRatesAndReloadOffers() {
        let credit = "中銀香港\n利息 HK$58.00 已入賬"
        for footer in ["新資金達 HK$100,000 可享年利率 4%。",
                       "八達通自動增值 HK$200 送 HK$10 現金券。",
                       "Your new auto-reload amount is HK$200."] {
            let text = credit + "。\n" + footer
            check(text, 5800, "HKD", .income, review: true)
            guard case .transaction(let tx) = BankMessageParser.parse(text) else {
                return XCTFail("Credit missing")
            }
            let context = tx.paymentContext ?? text
            XCTAssertFalse(tx.shouldTreatAsOctopusTopUp(merchant: tx.merchant, message: context))
            XCTAssertFalse(context.contains(footer))
            XCTAssertNotEqual(tx.fingerprint, BankMessageParser.fingerprint(for: context))
        }
        check("新資金達 HK$100,000，可享年利率 4%。利息 HK$58.00 已存入你的戶口。",
              5800, "HKD", .income)
        check("八達通自動增值成功 HK$200，送 HK$10 現金券。", 20000, "HKD", .transfer)
    }

    func testReorderNotificationAndBodyAlone() {
        let body = "距上次拼单已经过了 30 天，现在拼单直降 17 元"
        for str in [body, "家乐官方旗舰店\n" + body, "拼多多\n" + body,
                    "距上次拼單已經過了30天，現在拼單直降17元", "拼單直降 17 元",
                    "直 降 ＨＫ＄１７．００", "拼单直\u{200B}降17元"] {
            assertOffer(str)
        }
    }

    func testPriceAlertsWithoutStoreName() {
        for str in ["降价提醒 你关注的商品已降至 17 元", "限時直降 HK$17",
                    "淘宝 领券立减17元", "现在下单可省17元", "拼单价 17 元",
                    "你常买的商品降价了 现在只要17元", "拼多多 券后价 17 元"] {
            assertOffer(str)
        }
    }

    func testHistoricalPaymentsAndConditions() {
        for str in ["上次已付款 99 元，現在拼單直降 17 元",
                    "你上次支付成功 99元，现在拼单直降17元",
                    "下单立减17元，付款成功后返现 5 元",
                    "拼单直降17元，下单实付82元", "今日立減17元，預計實付82元",
                    "拼多多 现在拼单直降17元，实际支付82元",
                    "拼多多 立減17元，付款成功可領5元紅包",
                    "拼單直降17元，付款成功即享額外獎賞 HK$5"] {
            assertOffer(str)
        }
    }

    func testNoFallbackToDiscountThresholdOrBalance() {
        for str in ["拼多多 订单支付成功，满 99 元立减 17 元",
                    "拼多多 支付成功，已为你立减17元",
                    "拼多多 付款成功，已享立減 HK$17，餘額 HK$100",
                    "付款成功，下次拼单直降17元", "拼多多 付款成功，你已省17元"] {
            assertOffer(str)
        }
    }

    func testActualPaymentWinsOverDiscountInEitherOrder() {
        check("拼多多 订单支付成功，直降17元，实付 CNY 82.00", 8200, "CNY", .expense)
        check("拼多多 已支付 CNY 82，直降 17 元", 8200, "CNY", .expense)
        check("商戶：百佳 信用卡簽賬 HK$82，立減 HK$17", 8200, "HKD", .expense)
        check("拼單直降 17 元，實際支付 CNY 4.50", 450, "CNY", .expense)
        check("拼多多 拼單直降17元，實付HK$82", 8200, "HKD", .expense)
    }

    func testCurrencyNotExplicitNeedsReview() {
        check("拼多多 原價 99 元，拼單直降17元，實付82元", 8200, "HKD", .expense, review: true)
        check("拼多多 已支付39.80元，拼單直降17元", 3980, "HKD", .expense, review: true)
    }

    func testRefundNotBlockedByDiscount() {
        check("拼多多 直降17元，退款成功 人民币39.80元", 3980, "CNY", .income)
        check("拼多多 直降17元，退款已到账 CNY 39.80", 3980, "CNY", .income)
        check("拼多多 限時立減10元，已收到退款 CNY 52", 5200, "CNY", .income)
        check("拼多多 退款到賬 CNY 39.80，拼單直降17元", 3980, "CNY", .income)
        check("退款成功 HK$12，立減 HK$17", 1200, "HKD", .income)
    }

    func testRealPaymentsOfSameValue() {
        check("拼多多 付款成功 CNY 17.00", 1700, "CNY", .expense)
        check("轉數快 轉賬成功 HK$17.00", 1700, "HKD", .transfer)
    }

    func testOctopusFare() {
        let fare = "八達通\n鐵路：HK$15.80\n你的新餘額為 HK$123.45"
        check(fare, 1580, "HKD", .expense, review: false)
        check(fare + "，乘車立減 HK$2", 1580, "HKD", .expense, review: false)
        check("八達通 扣賬 HK$15.80，餘額降至 HK$22", 1580, "HKD", .expense)
    }

    func testFailedAndZeroPaymentStayBlocked() {
        for text in ["拼多多 支付失败 82 元，拼单直降 17 元", "拼多多 支付成功 0.00元，已立減17元"] {
            let parsed = BankMessageParser.parseDetailed(text)
            XCTAssertTrue(parsed.ignoreKind?.blocksAmountFallback == true)
        }
    }
}
