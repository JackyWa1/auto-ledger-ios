import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class DailyCheckTests: XCTestCase {
    private typealias Digest = MeowneysDailyDigest
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 28800)!
        return cal
    }
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 7))!
    }
    private func date(_ age: Int) -> Date {
        calendar.date(byAdding: .day, value: -age, to: now)!
    }
    private func sample(_ amount: Int? = 4500, expenses: Int = 2) -> Digest {
        Digest(day: calendar.startOfDay(for: now), currency: "HKD", spending: amount,
               entries: 4, expenses: expenses, openChecks: 3, previousWeekAverage: 3000)
    }
    private func read(_ data: Data?, currency: String = "HKD", hidden: Bool = false, at: Date? = nil) -> Digest? {
        Digest.read(data, now: at ?? now, currency: currency, hidden: hidden, calendar: calendar)
    }

    func testPriorWeekExcludesTodayAndKeepsZeroDays() {
        let rows = [(date(0), 8000), (date(1), 1000), (date(2), 1000),
                    (date(7), 1500), (date(8), 7000), (date(-1), 15000)]
        XCTAssertEqual(Digest.weeklyAverage(rows, now: now, calendar: calendar), 500)
        XCTAssertEqual(sample().change, 1500)
        XCTAssertEqual(sample(1000).change, -2000)
        XCTAssertEqual(sample(3000).change, 0)
        XCTAssertNil(sample(nil).change)
    }

    func testNeedsThreeDistinctDaysAndGuardsOverflow() {
        let recent = [(date(1), 200), (date(1), 700), (date(2), 500)]
        XCTAssertNil(Digest.weeklyAverage(recent, now: now, calendar: calendar))
        XCTAssertNil(Digest.weeklyAverage(recent + [(date(3), Int.max)], now: now, calendar: calendar))
        XCTAssertEqual(Digest.weeklyAverage(recent + [(date(3), 4)], now: now, calendar: calendar), 201)
    }

    func testNewWidgetOnlySharesAggregateFields() throws {
        let data = try JSONEncoder().encode(sample())
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["day", "currency", "spending", "entries", "expenses", "openChecks", "previousWeekAverage"])
        XCTAssertEqual(sample(), read(data))
        XCTAssertNil(read(data, hidden: true))
        XCTAssertNil(read(data, currency: "JPY"))
    }

    func testWidgetExpiresAtLocalMidnight() throws {
        let midnight = calendar.startOfDay(for: date(-1))
        let data = try JSONEncoder().encode(sample())
        XCTAssertNotNil(read(data, at: midnight.addingTimeInterval(-1)))
        XCTAssertNil(read(data, at: midnight))
        XCTAssertNil(read(data, at: date(1)))
    }

    func testWidgetRejectsCorruptAndMissingData() throws {
        XCTAssertNil(read(nil))
        XCTAssertNil(read(Data("wrong".utf8)))
        XCTAssertNil(read(Data(repeating: 65, count: 4096)))
        XCTAssertNil(read(try JSONEncoder().encode(sample(-1))))
        XCTAssertNil(read(try JSONEncoder().encode(sample(50, expenses: 5))))
    }

    func testLocalReminderIsOptIn() {
        XCTAssertEqual(Digest.reminderHour, 21)
        for opted in [true, false] {
            for master in [true, false] {
                for allowed in [true, false] {
                    XCTAssertEqual(Digest.canNotify(optedIn: opted, master: master, authorized: allowed),
                                   opted && master && allowed)
                }
            }
        }
    }

    func testTrustedReadOnlyDestination() throws {
        let url = try XCTUnwrap(URL(string: "meowneys://smartcheck"))
        XCTAssertEqual(DeepLinkPolicy.destination(for: url), Digest.route)
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: Digest.route), 0)
        XCTAssertEqual(DeepLinkPolicy.notificationDestination(identifier: Digest.notificationID,
                                                             userInfoDestination: Digest.route), Digest.route)
        for text in ["meowneys://smartcheck?amount=1", "meowneys://smartcheck/delete",
                     "https://smartcheck", "meowneys://user@smartcheck", "meowneys://smartcheck#edit"] {
            XCTAssertNil(DeepLinkPolicy.destination(for: try XCTUnwrap(URL(string: text))))
        }
    }

    func testCancelledPaymentBlocksShortcutAmountFallback() {
        for text in ["交易不成功 HK$90", "交易已取消 HK$88", "付款 HK$99 失敗",
                     "已取消訂單 HK$100，未有扣款", "已付款 HK$200，交易已取消",
                     "Payment of HK$55 failed", "Payment was cancelled HK$90"] {
            let result = BankMessageParser.parseDetailed(text)
            XCTAssertEqual(result.ignoreKind, .failedOrDue, text)
            XCTAssertTrue(result.ignoreKind?.blocksAmountFallback == true, text)
        }
    }

    func testNonRefundablePurchaseAndActualRefund() {
        for text in ["已支付 HK$199，不設退款", "已繳付報名費 HK$199，不予退款", "已付款 HK$199，不可退款"] {
            guard case .transaction(let record) = BankMessageParser.parse(text) else { return XCTFail(text) }
            XCTAssertEqual(record.direction, .expense, text)
            XCTAssertEqual(record.amountMinor, 19900, text)
        }
        guard case .transaction(let refund) = BankMessageParser.parse("訂單已取消，退款已入賬 HK$99") else {
            return XCTFail("Missing refund")
        }
        XCTAssertEqual(refund.direction, .income)
        XCTAssertEqual(refund.amountMinor, 9900)
        XCTAssertTrue(refund.needsReview)
    }

    func testRetryUsesSuccessfulAmountAndRequiresReview() {
        for text in ["付款失敗 HK$100，再次付款成功 HK$80", "上次付款失敗，未有扣款。重新支付成功 HK$80",
                     "Payment of HK$99 failed. Payment succeeded HK$80"] {
            guard case .transaction(let item) = BankMessageParser.parse(text) else { return XCTFail(text) }
            XCTAssertEqual(item.amountMinor, 8000, text)
            XCTAssertEqual(item.direction, .expense, text)
            XCTAssertTrue(item.needsReview, text)
        }
    }
}
