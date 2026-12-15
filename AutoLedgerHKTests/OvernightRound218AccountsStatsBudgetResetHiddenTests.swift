import XCTest
@testable import AutoLedgerHK

/// Round218：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round214/210）。Web 修 openMerchantDetail
/// 數字／null date throw、answerAI 數字 date／null 項／
/// 非陣列 txns throw、weeklyAnalysis 同柱圖圖例
/// __proto__／constructor map 毒、cardBanners 壞顯示
/// 貨幣結欠「$ —」、金額 helper null 交易 throw。
/// Swift 修 DailyAverageCalculator／TrendCalculator
/// .bucketRange／ForecastCalculator.summary 非有限
/// 日期：以前日均窗口 NaN 靜靜變零、bucket start／end
/// 成個 NaN、預測月份樣本跌今月但未到期定期回 0
/// 兩邊錨唔同；同 BudgetCalculator round214 一把尺，
/// 壞值跌今日。
final class OvernightRound218AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    private func todayTransaction() -> LedgerTransaction {
        LedgerTransaction(
            createdAt: Date(), amountMinor: 31000,
            currencyCode: "HKD", direction: .expense,
            merchant: "m", category: .other,
            fingerprint: UUID().uuidString, needsReview: false,
            source: .manual, status: .confirmed,
            accountName: "現金")
    }

    func testDailyAverageNonFiniteReferenceFallsBackToToday() {
        let calendar = Calendar.current
        let transactions = [todayTransaction()]
        let expected = DailyAverageCalculator.dailyAverageMinor(
            transactions: transactions, monthOffset: 0,
            referenceDate: Date(), calendar: calendar)
        XCTAssertGreaterThan(expected, 0)
        for bad in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(
                DailyAverageCalculator.dailyAverageMinor(
                    transactions: transactions, monthOffset: 0,
                    referenceDate: Date(
                        timeIntervalSinceReferenceDate: bad),
                    calendar: calendar),
                expected)
        }
    }

    func testBucketRangeNonFiniteWindowStartFallsBackToToday() {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        for bad in [Double.nan, .infinity, -.infinity] {
            let range = TrendCalculator.bucketRange(
                granularity: .day,
                windowStart: Date(timeIntervalSinceReferenceDate: bad),
                index: 0, calendar: calendar)
            XCTAssertTrue(
                range.start.timeIntervalSinceReferenceDate.isFinite)
            XCTAssertTrue(
                range.end.timeIntervalSinceReferenceDate.isFinite)
            XCTAssertEqual(range.start, todayStart)
            XCTAssertEqual(
                range.end,
                calendar.date(byAdding: .day, value: 1, to: todayStart))
        }
        // 正常 windowStart 不變。
        let december = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 1))!
        let normal = TrendCalculator.bucketRange(
            granularity: .month, windowStart: december,
            index: 1, calendar: calendar)
        XCTAssertEqual(calendar.component(.month, from: normal.start), 1)
        XCTAssertEqual(calendar.component(.year, from: normal.start), 2027)
    }

    func testForecastNonFiniteReferenceFallsBackToToday() {
        let calendar = Calendar.current
        var rule = RecurringRule(merchant: "Netflix", amountMinor: 9800)
        rule.nextDate = calendar.date(
            byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
        let transactions = [todayTransaction()]
        let expected = ForecastCalculator.summary(
            transactions: transactions, recurringRules: [rule],
            ledgerName: "個人", referenceDate: Date())
        XCTAssertEqual(expected.currentExpenseMinor, 31000)
        for bad in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(
                ForecastCalculator.summary(
                    transactions: transactions, recurringRules: [rule],
                    ledgerName: "個人",
                    referenceDate: Date(
                        timeIntervalSinceReferenceDate: bad)),
                expected)
        }
    }
}
