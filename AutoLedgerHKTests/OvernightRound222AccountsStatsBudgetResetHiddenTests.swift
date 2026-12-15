import XCTest
@testable import AutoLedgerHK

/// Round222：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round218/214）。Web 修 txnRow／dupSuspect／
/// detectRecurring／manualSubPriceUp／confirmTxn 家族
/// null 項・非陣列 txns・數字 date throw、applyBalAdj
/// 壞 sign NaN 毒 balAdj、subBanners／renderSubRadar
/// 壞顯示貨幣「$ —」、subName/PlanLabel constructor
/// 繼承 function。Swift 修 WeeklySavingsCalculator.
/// summary 同 CardRepaymentHelper 各入口非有限
/// reference：以前每週窗口／月份樣本對唔上靜靜變零、
/// 截數／還款日成個 NaN、結欠 createdAt <= NaN 全
/// false 變零；同 BudgetCalculator round214 一把尺，
/// 壞值跌今日。
final class OvernightRound222AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    private func todayTransaction(
        account: String = "現金"
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: Date(), amountMinor: 31000,
            currencyCode: "HKD", direction: .expense,
            merchant: "m", category: .other,
            fingerprint: UUID().uuidString, needsReview: false,
            source: .manual, status: .confirmed,
            accountName: account)
    }

    func testWeeklySavingsNonFiniteReferenceFallsBackToToday() {
        let calendar = Calendar.current
        let transactions = [todayTransaction()]
        let expected = WeeklySavingsCalculator.summary(
            transactions: transactions, referenceDate: Date(),
            calendar: calendar)
        XCTAssertEqual(expected.thisWeekExpenseMinor, 31000)
        XCTAssertEqual(expected.monthExpenseMinor, 31000)
        for bad in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(
                WeeklySavingsCalculator.summary(
                    transactions: transactions,
                    referenceDate: Date(
                        timeIntervalSinceReferenceDate: bad),
                    calendar: calendar),
                expected)
        }
    }

    func testCardRepaymentNonFiniteReferenceFallsBackToToday() {
        let calendar = Calendar.current
        let rule = CardRule(
            id: "r222-\(UUID().uuidString)", name: "MyCard",
            statementDay: 10, dueDay: 21)
        let transactions = [todayTransaction(account: "MyCard")]
        let expectedDue = CardRepaymentHelper.relevantDueDate(
            for: rule, reference: Date(), calendar: calendar)
        let expectedDays = CardRepaymentHelper.daysUntilDue(
            for: rule, reference: Date(), calendar: calendar)
        let expectedStatement = CardRepaymentHelper.statementDate(
            for: rule, reference: Date(), calendar: calendar)
        let expectedBalance = CardRepaymentHelper.balanceMinor(
            rule: rule, transactions: transactions,
            reference: Date(), calendar: calendar)
        for bad in [Double.nan, .infinity, -.infinity] {
            let badDate = Date(timeIntervalSinceReferenceDate: bad)
            XCTAssertTrue(
                CardRepaymentHelper.date(
                    day: 21, inMonthOf: badDate, calendar: calendar)
                    .timeIntervalSinceReferenceDate.isFinite)
            XCTAssertEqual(
                CardRepaymentHelper.relevantDueDate(
                    for: rule, reference: badDate,
                    calendar: calendar),
                expectedDue)
            XCTAssertEqual(
                CardRepaymentHelper.daysUntilDue(
                    for: rule, reference: badDate,
                    calendar: calendar),
                expectedDays)
            XCTAssertEqual(
                CardRepaymentHelper.statementDate(
                    for: rule, reference: badDate,
                    calendar: calendar),
                expectedStatement)
            XCTAssertEqual(
                CardRepaymentHelper.balanceMinor(
                    rule: rule, transactions: transactions,
                    reference: badDate, calendar: calendar),
                expectedBalance)
            XCTAssertEqual(
                CardRepaymentHelper.statementDateForDueDate(
                    rule: rule, dueDate: badDate,
                    calendar: calendar),
                CardRepaymentHelper.statementDateForDueDate(
                    rule: rule, dueDate: Date(),
                    calendar: calendar))
        }
        // 正常 reference 不變。
        let december = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 12))!
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: rule, reference: december, calendar: calendar),
            calendar.startOfDay(for: calendar.date(
                from: DateComponents(
                    year: 2026, month: 12, day: 21))!))
    }
}
