import XCTest
@testable import AutoLedgerHK

/// v4.1.16 web 功能整合邏輯測試：訂閱雷達計分、預算日週月、分拆、疑似重複。
final class WebFeaturesLogicTests: XCTestCase {

    private func txn(daysAgo: Int, merchant: String, amountMinor: Int,
                     category: ExpenseCategory = .subscription,
                     fingerprint: String = UUID().uuidString) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date(),
            amountMinor: amountMinor, currencyCode: "HKD", direction: .expense,
            merchant: merchant, category: category, fingerprint: fingerprint,
            source: .manual, status: .confirmed, accountName: "信用卡")
    }

    func testSubscriptionRadarCertain() {
        let txns = [txn(daysAgo: 60, merchant: "Netflix", amountMinor: 7800),
                    txn(daysAgo: 30, merchant: "Netflix", amountMinor: 7800),
                    txn(daysAgo: 0, merchant: "Netflix", amountMinor: 7800)]
        let found = SubscriptionRadar.detect(transactions: txns)
        XCTAssertEqual(found.count, 1)
        XCTAssertGreaterThanOrEqual(found.first?.score ?? 0, 85)
    }

    func testSubscriptionRadarDailyCategoryPenalised() {
        let txns = [txn(daysAgo: 30, merchant: "茶餐廳", amountMinor: 5000, category: .dining),
                    txn(daysAgo: 0, merchant: "茶餐廳", amountMinor: 5000, category: .dining)]
        let found = SubscriptionRadar.detect(transactions: txns)
        if let candidate = found.first {
            XCTAssertLessThan(candidate.score, 85)
        }
    }

    func testBudgetDayWeekMonth() {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 12
        let date = Calendar.current.date(from: components) ?? Date()
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 310000, monthSpentMinor: 62000,
            weekSpentMinor: 10000, todaySpentMinor: 1000, referenceDate: date)
        XCTAssertEqual(result.daysInMonth, 31)
        XCTAssertEqual(result.weeklyBudgetMinor, 70000)
        XCTAssertEqual(result.remainingDaysIncludingToday, 20)
        XCTAssertEqual(result.dailyBudgetMinor, (310000 - 62000) / 20)
    }

    func testSplitValidation() {
        let parts = [SplitCalculator.Part(merchant: "A", category: .dining, amountMinor: 6000),
                     SplitCalculator.Part(merchant: "B", category: .transport, amountMinor: 4000)]
        XCTAssertTrue(SplitCalculator.isValid(totalMinor: 10000, parts: parts))
        XCTAssertFalse(SplitCalculator.isValid(totalMinor: 9999, parts: parts))
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 10001, count: 2).reduce(0, +), 10001)
    }

    func testSuspectedDuplicate() {
        let a = txn(daysAgo: 0, merchant: "一蘭拉麵", amountMinor: 12800, category: .dining, fingerprint: "a")
        let b = txn(daysAgo: 1, merchant: "一蘭拉麵", amountMinor: 12800, category: .dining, fingerprint: "b")
        let c = txn(daysAgo: 10, merchant: "一蘭拉麵", amountMinor: 12800, category: .dining, fingerprint: "c")
        XCTAssertTrue(DuplicateDetector.hasSuspectedDuplicate(of: a, in: [a, b, c]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(of: c, in: [a, b, c]))
    }
}
