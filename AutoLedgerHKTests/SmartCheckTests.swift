import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class SmartCheckTests: XCTestCase {
    typealias Row = SmartCheck.Entry
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return c
    }
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 12))! }
    private func day(_ age: Int) -> Date { cal.date(byAdding: .day, value: -age, to: now)! }
    private func row(_ id: String, _ age: Int = 0, _ amount: Int = 3500,
                     name: String = "Cafe", account: String = "Visa", currency: String = "HKD") -> Row {
        Row(id: id, date: day(age), amount: amount, currency: currency, merchantKey: name, accountKey: account)
    }
    private func scan(_ entries: [Row], _ requests: [String: Date] = [:]) -> SmartCheck.Report {
        SmartCheck.scan(entries, requests: requests, now: now, calendar: cal)
    }
    private func kinds(_ entries: [Row]) -> [SmartCheck.Kind] { scan(entries).findings.map(\.kind) }

    func testApplePayAndBankAcrossAccounts() {
        let wallet = Row(id: "1", date: now.addingTimeInterval(-300), amount: 3500, currency: "HKD",
                         merchantKey: "Cafe", accountKey: "Apple Pay")
        var bank = row("2")
        bank.confirmed = false
        let result = scan([bank, wallet])
        XCTAssertEqual(result.findings.map(\.kind), [.duplicate])
        XCTAssertEqual(result.findings.first?.other?.id, wallet.id)
        XCTAssertEqual(result.todayCount, 2)
        XCTAssertEqual(result.todayExpenses.map(\.id), [wallet.id])
    }

    func testNoDuplicateWithoutStrongEvidence() {
        var first = row("1")
        first.card = "1234"
        var second = row("2")
        second.card = "5678"
        XCTAssertTrue(kinds([first, second]).isEmpty)
        XCTAssertTrue(kinds([first, row("2", currency: "USD")]).isEmpty)
        XCTAssertTrue(kinds([first, row("2", 1)]).isEmpty)
        XCTAssertTrue(kinds([row("a", name: ""), row("b", name: "")]).isEmpty)
        second.expense = false
        second.income = true
        second.card = nil
        XCTAssertTrue(kinds([first, second]).isEmpty)
    }

    func testTopUpsRequireEvidenceAndExpense() {
        XCTAssertTrue(SmartCheck.isTopUp("八達通自動增值"))
        XCTAssertTrue(SmartCheck.isTopUp("OCTOPUS Top-Up"))
        XCTAssertFalse(SmartCheck.isTopUp("八達通 港鐵車費"))
        XCTAssertFalse(SmartCheck.isTopUp("手機增值"))
        XCTAssertTrue(SmartCheck.isTopUp("OCL*OCTOPUS"))
        XCTAssertFalse(SmartCheck.isTopUp("八達通港鐵車費 $17，請盡快增值"))
        XCTAssertFalse(SmartCheck.isTopUp("八達通增值手續費"))
        XCTAssertFalse(SmartCheck.isTopUp("八達通自動增值上限"))
        var t = row("1")
        t.topUp = true
        XCTAssertEqual(kinds([t]), [.topUp])
        t.expense = false
        XCTAssertTrue(kinds([t]).isEmpty)
    }

    func testMedianIncludesConfirmedHistoryOnly() {
        let base = [row("1", 5, 3400),row("2", 3),row("3", 2, 3600)]
        var unusual = row("4", 0, 35000)
        unusual.confirmed = false
        let result = scan([unusual] + base)
        XCTAssertEqual(result.findings.map(\.kind), [.unusual])
        XCTAssertEqual(result.findings.first?.baseline, 3500)
        XCTAssertEqual(kinds(base + [row("4", 0, 10500)]), [.unusual])
        XCTAssertTrue(kinds(base + [row("4", 0, 10499)]).isEmpty)
        XCTAssertTrue(kinds(base + [row("4", 0, 35000, currency: "USD")]).isEmpty)
        XCTAssertTrue(kinds([base[0],base[1],unusual]).isEmpty)
        XCTAssertTrue(kinds([base[0],base[1],row("3",91),unusual]).isEmpty)
        var pending = base[2]
        pending.confirmed = false
        XCTAssertTrue(kinds([base[0],base[1],pending,unusual]).isEmpty)
    }

    func testSubscriptionComparesPreviousChargeOnSameAccount() {
        var old = row("old", 32, 6800, name: "netflix")
        var next = row("new", 2, 7800, name: "netflix")
        old.subscription = true
        next.subscription = true
        XCTAssertEqual(kinds([old, next]), [.subscription])
        XCTAssertEqual(scan([old,next]).findings.first?.other?.amount, 6800)
        var different = row("other", 32, 6900, name: "netflix", account: "Other")
        different.subscription = true
        XCTAssertTrue(kinds([next, different]).isEmpty)
        old.confirmed = false
        XCTAssertTrue(kinds([next, old]).isEmpty)
    }

    func testShortcutGapRequiresAnActualShortcut() {
        var s = row("s", 3)
        XCTAssertTrue(kinds([s]).isEmpty)
        s.shortcut = true
        XCTAssertEqual(kinds([s,row("manual")]), [.shortcut])
        var newer = row("new", 2)
        newer.shortcut = true
        XCTAssertTrue(kinds([s,newer]).isEmpty)
        var ancient = row("old", 130)
        ancient.shortcut = true
        XCTAssertEqual(kinds([ancient]), [.shortcut])
    }

    func testWindowAndInvalidData() {
        var old = row("old", 30)
        old.topUp = true
        var recent = row("recent", 29)
        recent.topUp = true
        var future = row("future", -1)
        future.topUp = true
        let r = scan([old,recent,future,row("0",0,0),row("bad",0,-1)])
        XCTAssertEqual(r.findings.map(\.entry.id), ["recent"])
        XCTAssertEqual(r.recentCount, 1)
        XCTAssertEqual(r.todayCount, 0)
    }

    func testRefundOnlyAfterRequestAndSevenCalendarDays() {
        let purchase = row("p", 12)
        XCTAssertTrue(scan([purchase]).findings.isEmpty)
        XCTAssertTrue(scan([purchase],["p":day(6)]).findings.isEmpty)
        XCTAssertTrue(scan([purchase],["p":day(13)]).followUps.isEmpty)
        XCTAssertTrue(scan([purchase],["p":day(-1)]).followUps.isEmpty)
        let requested = cal.startOfDay(for: day(7))
        let result = scan([purchase], ["p":requested])
        XCTAssertEqual(result.findings.map(\.kind), [.refund])
        XCTAssertEqual(result.findings.first?.requested, requested)
        XCTAssertTrue(result.eligible.isEmpty)
        XCTAssertEqual(scan([row("p", 140)], ["p":requested]).findings.map(\.kind), [.refund])
    }

    func testOneRefundCannotClearTwoRequests() {
        let p = row("a", 15), q = row("b", 14)
        var credit = row("credit", 1)
        credit.expense = false
        credit.income = true
        credit.refundCredit = true
        let r = scan([q,credit,p],["a":day(12),"b":day(11)])
        XCTAssertEqual(r.followUps.first?.credit?.id, "credit")
        XCTAssertEqual(r.findings.map(\.entry.id), ["b"])
    }

    func testUnrelatedIncomeNeverClosesRequest() {
        let p = row("p", 12)
        for var credit in [row("1",9),row("2",1,1700),row("3",1,currency:"USD"),
                           row("4",1,account:"Other"),row("5",1,name:"Other"),row("6",1),row("7",1)] {
            credit.expense = false
            credit.income = true
            credit.confirmed = credit.id != "6"
            credit.refundCredit = credit.id != "7"
            XCTAssertEqual(scan([p,credit],["p":day(8)]).findings.map(\.kind), [.refund])
        }
        XCTAssertTrue(SmartCheck.isRefundCredit("已退款配對"))
        XCTAssertFalse(SmartCheck.isRefundCredit("cashback"))
        XCTAssertFalse(SmartCheck.isRefundCredit("不設退款"))
    }

    func testReviewIdentityFollowsEvidence() {
        var t = row("a")
        t.topUp = true
        var corrected = row("a",0,5300)
        corrected.topUp = true
        XCTAssertNotEqual(scan([t]).findings.first?.id, scan([corrected]).findings.first?.id)
        XCTAssertEqual(scan([t]).findings.first?.id, scan([t,row("b", 1)]).findings.first?.id)
    }
}
