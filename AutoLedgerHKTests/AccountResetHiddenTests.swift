import XCTest
@testable import AutoLedgerHK
final class AccountResetHiddenTests: XCTestCase {
    func txn(_ d: Date, _ amt: Int, account: String = "銀行") -> LedgerTransaction {
        LedgerTransaction(createdAt: d, amountMinor: amt, currencyCode: "HKD", direction: .expense, merchant: "m", category: .other, fingerprint: UUID().uuidString, needsReview: false, source: .manual, status: .confirmed, accountName: account)
    }
    func testMonthlyResetExcludesOldKeepsOpening() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let old = cal.date(from: DateComponents(year: 2026, month: 11, day: 20))!
        let cur = cal.date(from: DateComponents(year: 2026, month: 12, day: 2))!
        let b = AccountBalanceCalculator.balances(transactions: [txn(old, 50000), txn(cur, 10000)], openingBalances: ["銀行": 100000], knownAccounts: ["銀行"], referenceDate: ref, resetSchedules: ["銀行": "monthly"], hiddenAccounts: [])
        XCTAssertEqual(b.first?.balanceMinor, 90000)
    }
    func testHiddenExcluded() {
        let b = AccountBalanceCalculator.balances(transactions: [], openingBalances: ["PayMe": 0], knownAccounts: ["PayMe", "現金"], resetSchedules: [:], hiddenAccounts: ["PayMe"])
        XCTAssertFalse(b.contains { $0.name == "PayMe" })
        XCTAssertTrue(b.contains { $0.name == "現金" })
    }
    func testPeriodStarts() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 11))!
        XCTAssertEqual(AccountBalanceCalculator.resetPeriodStart(schedule: "daily", referenceDate: ref, calendar: cal), cal.startOfDay(for: ref))
        XCTAssertNotNil(AccountBalanceCalculator.resetPeriodStart(schedule: "yearly", referenceDate: ref, calendar: cal))
        XCTAssertNil(AccountBalanceCalculator.resetPeriodStart(schedule: "none", referenceDate: ref, calendar: cal))
    }
}
