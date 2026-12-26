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

    func testEnglishAndChineseWalletFaresKeepTransportAndOctopus() {
        for label in ["Railway", "Rail", "MTR", "Bus", "Minibus", "Ferry", "Tram", "Taxi"] {
            let body = "\(label): HK$15.80\nYour new balance is HK$1,234.50."
            for (raw, knownWallet) in [("Wallet\nOctopus\n" + body, false),
                                       ("JoyYou Card\n" + body, false), (body, true)] {
                let detail = BankMessageParser.parseDetailed(raw, walletOctopus: knownWallet)
                guard case let .transaction(item) = detail.result else {
                    XCTFail(raw); continue
                }
                XCTAssertEqual(item.amountMinor, 1580, raw)
                XCTAssertEqual(item.direction, .expense, raw)
                XCTAssertEqual(item.category, .transport, raw)
                XCTAssertEqual(item.accountName, "八達通", raw)
                XCTAssertTrue(item.isWalletRide, raw)
                XCTAssertFalse(item.needsReview, raw)
                XCTAssertNotEqual(item.merchant, "New Balance")
            }
        }
        checkFare("八達通\n鐵路：HK$15.80\n現有餘額 HK$189.50", minor: 1580)
        checkFare("八達通\n鐵路：HK$15.80\n現時餘額為 HK$189.50。", minor: 1580)
        checkFare("八達通\n鐵路：HK$15.80\n你的新餘額為 HK$189.50。請盡快增值", minor: 1580)
    }

    func testUnchargedRideNeverFallsBackToTheAmountField() {
        for line in ["未成功扣除", "交易未完成", "未扣除", "尚未扣款", "交易已撤銷", "並無扣賬",
                     "未能扣除。請再拍卡", "費用全免", "未扣款。請重新拍卡", "請再拍卡"] {
            for tail in ["\(line)。你的新餘額為 HK$189.50。", "你的新餘額為 HK$189.50。\n\(line)"] {
                for prefix in ["八達通\n", ""] {
                    let raw = "\(prefix)巴士：HK$15.80\n\(tail)"
                    XCTAssertEqual(BankMessageParser.parseDetailed(raw).ignoreKind?.blocksAmountFallback, true, raw)
                }
            }
        }
        for line in ["Your Octopus has not been charged", "No money was deducted",
                     "No charge. Please tap again", "No charge for this transaction",
                     "Transaction not completed", "Payment reversed"] {
            let raw = "Octopus\nMTR: HK$15.80\n\(line). Your new balance is HK$1,201.90."
            XCTAssertEqual(BankMessageParser.parseDetailed(raw).ignoreKind?.blocksAmountFallback, true, raw)
        }
    }

    func testRideSettlementUsesItsOwnAmountAndRequiresReview() {
        let cases: [(String, Int, TransactionDirection)] = [
            ("八達通\n巴士：HK$15.80\n未成功扣除。重試付款成功 HK$13.80。你的新餘額為 HK$189.50。", 1380, .expense),
            ("八達通\n鐵路：HK$15.80\n未有收費，付款成功 HK$13.80。", 1380, .expense),
            ("八達通\n港鐵：HK$15.80\n交易已撤銷。退款已入賬 HK$12.50。", 1250, .income),
            ("八達通\n鐵路：HK$15.80\n此交易沒有收費。退款 HK$12.50 已退回你的戶口。", 1250, .income),
            ("八達通\n巴士：HK$15.80\n自動增值失敗。已扣除車費 HK$15.80。", 1580, .expense),
            ("Octopus\nRailway: HK$15.80\nPayment declined. Payment successful HK$13.80.", 1380, .expense),
            ("Octopus\nBus: HK$15.80\nRefund credited HK$12.50. Your new balance is HK$103.20.", 1250, .income),
            ("Octopus\nMTR: HK$15.80\nAuto-reload successful HK$200.00. Your new balance is HK$203.50.", 20000, .transfer)
        ]
        for (raw, value, direction) in cases {
            guard case let .transaction(item) = BankMessageParser.parse(raw) else { XCTFail(raw); continue }
            XCTAssertEqual(item.direction, direction, raw)
            XCTAssertEqual(item.amountMinor, value, raw)
            XCTAssertTrue(item.needsReview, raw)
            XCTAssertFalse(item.reviewReasons.isEmpty)
            XCTAssertEqual(item.category, .transport)
            XCTAssertEqual(item.destinationAccount, direction == .transfer ? "八達通" : "")
            XCTAssertEqual(item.isWalletRide, direction != .transfer)
        }
    }

    func testGroupedFareAndBalanceAreCheckedSeparately() {
        for fare in ["1,001.00", "1001.00", "ＨＫ＄１，００１．００"] {
            let amount = fare.hasPrefix("Ｈ") ? fare : "HK$" + fare
            let raw = "銀包\n八達通\n鐵路：\(amount)\n你的新餘額為 HK$2,002.00。"
            guard case let .transaction(item) = BankMessageParser.parse(raw) else { XCTFail(raw); continue }
            XCTAssertEqual(item.amountMinor, 100100, raw)
            XCTAssertTrue(item.needsReview, raw)
            XCTAssertFalse(item.reviewReasons.isEmpty, raw)
        }
        checkFare("八達通\n鐵路：HK$15.80\n你的新餘額為 HK$1,001.00。", minor: 1580)
        for amount in ["1,23.40", "1.2.3", "12,345.678", "0.00"] {
            let raw = "八達通\n鐵路：HK$\(amount)\n你的新餘額為 HK$1,001.00。"
            XCTAssertEqual(BankMessageParser.parseDetailed(raw).ignoreKind?.blocksAmountFallback, true, raw)
        }
    }

    func testRideFastPathNeedsEvidenceAndCompleteMessage() {
        for raw in ["Bus: HK$15.80\nYour new balance is HK$189.50.",
                    "八達通\n巴士：HK$15.80\n新餘額 HK$189.50。優惠券即減 HK$17",
                    "八達通\n鐵路：HK$15.80\n現時餘額為 HK$189.50。OTP 123456",
                    "八達通\n鐵路：HK$15.80\n你的新餘額為 HK$189.50。\n回贈 HK$5",
                    "Octopus\nMTR: USD 15.80\nYour new balance is HK$189.50."] {
            if case let .transaction(item) = BankMessageParser.parse(raw) {
                XCTAssertFalse(item.isWalletRide, raw)
            }
        }
    }

    func testSeparateMaskedCardRequiresExactWalletSource() {
        let raw = "Railway: HK$15.80\nYour new balance is HK$189.50."
        for name in ["Octopus •••• 4321", "Octopus Card •• 4321", "Octopus(4321)",
                     "八達通卡 •••• 4321", "八達通 ＊＊４３２１", "JoyYou Card", "樂悠咭"] {
            let matches = BankMessageParser.isWalletOctopusSource(app: "Wallet", card: name)
            XCTAssertTrue(matches, name)
            guard case let .transaction(ride) = BankMessageParser.parseDetailed(
                raw, walletOctopus: matches).result else { XCTFail(name); continue }
            XCTAssertTrue(ride.isWalletRide)
            XCTAssertEqual(ride.amountMinor, 1580)
            XCTAssertNil(ride.cardLast4)
            XCTAssertFalse(ride.needsReview)
        }
        for name in ["Octopus Bank", "Octopus Credit Card", "Test Octopus", "Octopus Rewards",
                     "Octopus 123456", "八達通銀行", "Octopus •• 4321 Visa"] {
            XCTAssertFalse(BankMessageParser.isWalletOctopusSource(app: "銀包", card: name), name)
        }
        for source in ["Mox", "Wallet Bank", "", "Wallet Rewards"] {
            XCTAssertFalse(BankMessageParser.isWalletOctopusSource(app: source, card: "八達通"))
        }
        XCTAssertFalse(BankMessageParser.isWalletOctopusSource(app: nil, card: "Octopus"))
        XCTAssertFalse(BankMessageParser.isWalletOctopusSource(app: "Wallet", card: nil))
    }

    func testUnpaidClausesBeforeAndAfterBalanceAndFeeExemption() {
        for status in ["此交易並沒有收費", "交易未能完成", "車費全免", "尚未成功扣賬",
                       "並無扣除款項", "請重新拍卡", "未收取車費", "並未扣賬"] {
            let balance = "你的新餘額為 HK$189.50"
            for body in [status + "。" + balance, balance + "。" + status] {
                let raw = "八達通\n巴士：HK$15.80\n" + body
                XCTAssertEqual(BankMessageParser.parseDetailed(raw).ignoreKind?.blocksAmountFallback, true, raw)
            }
        }
        for status in ["Your card was not charged", "No fare was charged", "No amount deducted",
                       "No charge for this trip", "Tap in only", "Not charged", "Payment not completed"] {
            let raw = "Octopus\nRailway: HK$15.80\nYour new balance is HK$189.50. " + status
            XCTAssertEqual(BankMessageParser.parseDetailed(raw).ignoreKind?.blocksAmountFallback, true, raw)
        }
        checkFare("八達通\n鐵路：HK$15.80\n手續費全免。你的新餘額為 HK$189.50。", minor: 1580)
    }

    func testBalancePositionDoesNotChangePostedAmountOrDirection() {
        let cases: [(String, Int, TransactionDirection)] = [
            ("退款已入賬 HK$12.50。", 1250, .income),
            ("付款成功 HK$13.80。", 1380, .expense),
            ("自動增值成功 HK$200。", 20000, .transfer)
        ]
        let balance = "你的新餘額為 HK$189.50。"
        let failure = "扣款失敗。"
        for (paid, minor, direction) in cases {
            for body in [balance + failure + paid, failure + balance + paid, failure + paid + balance] {
                let raw = "八達通\n鐵路：HK$15.80\n" + body
                guard case let .transaction(item) = BankMessageParser.parse(raw) else { XCTFail(raw); continue }
                XCTAssertEqual(item.direction, direction, raw)
                XCTAssertEqual(item.amountMinor, minor, raw)
                XCTAssertTrue(item.needsReview, raw)
            }
        }
    }

    func testWalletSenderCannotTurnSpacedFareOrRefundIntoTopUp() {
        let cases: [(String, TransactionDirection)] = [
            ("你的新餘額為 HK$189.50。", .expense),
            ("退款已入賬 HK$12.50。", .income),
            ("自動增值成功 HK$200。", .transfer)
        ]
        for (body, direction) in cases {
            let raw = "八達通\n巴士 ： HK$15.80\n" + body
            guard case let .transaction(item) = BankMessageParser.parse(raw) else { XCTFail(raw); continue }
            XCTAssertEqual(item.direction, direction)
            for sender in ["Wallet", "銀包"] {
                XCTAssertEqual(item.shouldTreatAsOctopusTopUp(
                    merchant: item.merchant, message: sender + " " + raw), direction == .transfer, raw)
            }
        }
    }

    func testEnglishAutoReloadUsesFundingEvidenceNotTransportLabel() {
        XCTAssertTrue(BankMessageParser.isOctopusFare(
            "octopus bus: hk$15.80. auto-reload successfully disabled. new balance hk$189.50"))
        for label in ["Railway", "MTR", "Bus", "Minibus", "Tram", "Ferry"] {
            let raw = "Octopus\n" + label + ": HK$15.80\nAuto-reload successful HK$200.00."
            guard case let .transaction(item) = BankMessageParser.parse(raw) else { XCTFail(raw); continue }
            XCTAssertEqual(item.direction, .transfer, raw)
            XCTAssertEqual(item.destinationAccount, "八達通")
            XCTAssertEqual(item.amountMinor, 20000)
            XCTAssertTrue(item.needsReview)
            XCTAssertEqual(item.accountName, "銀行", raw)
            XCTAssertTrue(item.shouldTreatAsOctopusTopUp(merchant: item.merchant, message: "Wallet " + raw))
            XCTAssertEqual(BankMessageParser.transferAccounts(
                merchant: item.merchant, message: "Wallet " + raw)?.source, "信用卡", raw)
        }
    }

    func testTapCardIdentityAndExactTransportLabels() {
        for card in ["樂悠咭", "JoyYou Card •••• 1234", "八達通卡", "Octopus •••• 4321"] {
            XCTAssertTrue(BankMessageParser.isOctopusCardLabel(card), card)
            XCTAssertFalse(BankMessageParser.isWalletOctopusSource(app: nil, card: card))
        }
        for card in ["Visa", "Octopus Rewards", "JoyYou Bank", "Test Octopus Visa"] {
            XCTAssertFalse(BankMessageParser.isOctopusCardLabel(card), card)
        }
        for merchant in ["Railway", "Bus", "Ferry", "Tram", "ＭＴＲ", "巴士"] {
            XCTAssertTrue(BankMessageParser.isTransitMerchant(merchant), merchant)
        }
        for merchant in ["Bus Cafe", "Tram Museum", "Railway Diner", "八達通", "OCL*OCTOPUS"] {
            XCTAssertFalse(BankMessageParser.isTransitMerchant(merchant), merchant)
        }
        let pair = BankMessageParser.transferAccounts(merchant: "OCL*OCTOPUS", message: "樂悠咭")
        XCTAssertEqual(pair?.source, "信用卡")
        XCTAssertEqual(pair?.destination, "八達通")
    }

    func testNoChargePhrasesNeverBookTheQuotedFareOrBalance() {
        let cases = [
            ("八達通\n鐵路：HK$15.80", "你的新餘額為 HK$189.50。", [
                "此交易未有扣費", "未扣除任何款項", "未成功付款", "此交易不涉及扣款",
                "拍卡失敗", "扣費失敗", "此交易沒有扣除任何款項", "沒有收取車費", "並無扣費"
            ]),
            ("Octopus\nRailway: HK$15.80", "Your new balance is HK$189.50.", [
                "Payment did not go through", "You were not charged", "No payment has been taken",
                "No payment was made", "Fare not charged", "This trip was free",
                "No funds have been deducted", "There was no charge", "The fare was not deducted",
                "This transaction was not charged", "HK$4.50 not refunded"
            ])
        ]
        for (head, balance, messages) in cases {
            for text in messages {
                for parts in [[head, text], [head, text, balance], [head, balance, text]] {
                    let raw = parts.joined(separator: "\n")
                    let parsed = BankMessageParser.parseDetailed(raw)
                    if case .transaction = parsed.result { XCTFail(raw) }
                    XCTAssertEqual(parsed.ignoreKind?.blocksAmountFallback, true, raw)
                    XCTAssertNil(BankMessageParser.chargedRideMode(raw), raw)
                }
            }
        }
    }

    func testCreditedFareUsesRefundAmountAndCannotMatchAnotherTap() {
        for (head, balance, messages) in [
            ("銀包\n八達通\n鐵路：HK$15.80", "你的新餘額為 HK$189.50。", [
                "已退回車費 HK$4.50", "已退還 HK$4.50", "已退款 HK$4.50", "退款 HK$4.50 已存入八達通"
            ]),
            ("Wallet\nOctopus\nBus: HK$15.80", "Your new balance is HK$189.50.", [
                "HK$4.50 refunded", "HK$4.50 has been refunded to your Octopus", "Refund of HK$4.50 credited"
            ])
        ] {
            for text in messages {
                for parts in [[head, text, balance], [head, balance, text]] {
                    let raw = parts.joined(separator: "\n")
                    guard case let .transaction(tx) = BankMessageParser.parse(raw) else { XCTFail(raw); continue }
                    XCTAssertEqual(tx.amountMinor, 450, raw)
                    XCTAssertEqual(tx.currencyCode, "HKD", raw)
                    XCTAssertEqual(tx.direction, .income, raw)
                    XCTAssertEqual(tx.category, .transport, raw)
                    XCTAssertEqual(tx.accountName, "八達通", raw)
                    XCTAssertTrue(tx.needsReview, raw)
                    XCTAssertNil(BankMessageParser.chargedRideMode(raw), raw)
                }
            }
        }
    }

    func testRideStatusAfterBalanceKeepsReviewAndNeverBecomesReload() {
        for status in ["付款成功", "交易成功", "支付成功", "已收費", "已扣款", "交易已完成"] {
            let raw = "八達通\n鐵路：HK$15.80\n你的新餘額為 HK$189.50。\n" + status
            guard case let .transaction(tx) = BankMessageParser.parse(raw) else { XCTFail(raw); continue }
            XCTAssertEqual(tx.amountMinor, 1580)
            XCTAssertEqual(tx.category, .transport)
            XCTAssertEqual(tx.direction, .expense)
            XCTAssertEqual(tx.accountName, "八達通")
            XCTAssertTrue(tx.needsReview)
            XCTAssertNotNil(BankMessageParser.chargedRideMode(raw, amountMinor: 1580))
            XCTAssertNil(BankMessageParser.chargedRideMode(raw, amountMinor: 18950))
        }
    }

    func testRidePunctuationOnlySeparatesCompleteClauses() {
        let head = "八達通\n鐵路：HK$15.80"
        let balance = "你的新餘額為 HK$189.50。"
        for mark in ["!", "！", "；", "，", "：", ":", "\u{200B}", "\u{200E}", "\u{2060}", "\u{FEFF}"] {
            for before in [true, false] {
                func notice(_ status: String) -> String {
                    let fields = before ? [head, status + mark, balance] : [head, balance, status + mark]
                    return fields.joined(separator: "\n")
                }
                let credit = notice("已退回車費 HK$4.50")
                guard case let .transaction(refund) = BankMessageParser.parse(credit) else {
                    XCTFail(credit)
                    continue
                }
                XCTAssertEqual(refund.amountMinor, 450, credit)
                XCTAssertEqual(refund.direction, .income, credit)
                XCTAssertTrue(refund.needsReview, credit)
                XCTAssertNil(BankMessageParser.chargedRideMode(credit), credit)
                let rejected = notice("未扣除任何款項")
                XCTAssertEqual(BankMessageParser.parseDetailed(rejected).ignoreKind?.blocksAmountFallback, true, rejected)
                XCTAssertNil(BankMessageParser.chargedRideMode(rejected), rejected)
                let paid = notice("支付成功")
                guard case let .transaction(fare) = BankMessageParser.parse(paid) else {
                    XCTFail(paid)
                    continue
                }
                XCTAssertEqual(fare.amountMinor, 1580, paid)
                XCTAssertEqual(fare.direction, .expense, paid)
                XCTAssertNotNil(BankMessageParser.chargedRideMode(paid, amountMinor: 1580), paid)
                XCTAssertNil(BankMessageParser.chargedRideMode(paid, amountMinor: 18950), paid)
            }
            let broken = "八達通\n鐵路：HK$1" + mark + "5.80\n" + balance
            XCTAssertNil(BankMessageParser.chargedRideMode(broken), broken)
        }
    }

    func testUncertainRideStatusCannotConfirmAChargeOrRefund() {
        for clause in ["HK$4.50 refunded?", "Payment completed？", "Payment completed…"] {
            let message = "Octopus\nRailway: HK$15.80\n" + clause + "\nYour new balance is HK$189.50."
            XCTAssertEqual(BankMessageParser.parseDetailed(message).ignoreKind?.blocksAmountFallback, true, message)
            XCTAssertNil(BankMessageParser.chargedRideMode(message), message)
        }
    }

    func testBrokenOctopusAmountsNeverUseFirstFragmentOrBalance() {
        let head = "Octopus\nRailway: HK$"
        for mark in ["!", "；", ":", "…", "?", "..", "\u{200B}", "\u{2060}", "\u{FEFF}", ","] {
            for number in ["1" + mark + "5.80", "15.8" + mark + "0"] {
                for text in [number, "21.00\nRefund credited HK$" + number,
                             "21.00\nPayment successful HK$" + number,
                             "21.00\nAuto-reload successful HK$" + number] {
                    let raw = head + text + "\nYour new balance is HK$189.50."
                    let result = BankMessageParser.parseDetailed(raw)
                    if case .transaction = result.result { XCTFail(raw) }
                    XCTAssertEqual(result.ignoreKind?.blocksAmountFallback, true, raw)
                    XCTAssertNil(BankMessageParser.chargedRideMode(raw), raw)
                }
            }
        }
        // Valid comma grouping and a separate credit still use the strict rule.
        let raw = head + "1,234.50\nRefund credited HK$4.50\nYour new balance is HK$189.50."
        guard case let .transaction(credit) = BankMessageParser.parse(raw) else { return XCTFail(raw) }
        XCTAssertEqual(credit.amountMinor, 450)
        XCTAssertEqual(credit.direction, .income)
        XCTAssertTrue(credit.needsReview)
    }
}
