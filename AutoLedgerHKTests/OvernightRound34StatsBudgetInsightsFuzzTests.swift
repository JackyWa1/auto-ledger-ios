import XCTest
@testable import AutoLedgerHK

/// Overnight round34 stats/budget/insights fuzz2 回歸測試。
final class OvernightRound34StatsBudgetInsightsFuzzTests: XCTestCase {

    private var savedLanguage: Any?
    private var savedCurrency: Any?

    override func setUp() {
        super.setUp()
        savedLanguage = UserDefaults.standard.object(forKey: "appLanguage")
        savedCurrency = UserDefaults.standard.object(forKey: "displayCurrency")
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        if let savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: "appLanguage")
        } else {
            UserDefaults.standard.removeObject(forKey: "appLanguage")
        }
        if let savedCurrency {
            UserDefaults.standard.set(savedCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func txn(merchant: String, amountMinor: Int,
                     fingerprint: String) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_767_225_600),
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: .expense, merchant: merchant, category: .dining,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "現金")
    }

    func testCategoryShareSaturatedTotalsSumTo100() {
        // 以前飽和 sum == grandTotal 成立，[100, 100] 加埋 200%。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                totals: [Int.max, Int.max], grandTotal: Int.max),
            [50, 50])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                totals: [Int.max, Int.max / 2], grandTotal: Int.max),
            [67, 33])
        // 正常路徑不變。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                totals: [100, 100, 100], grandTotal: 300),
            [34, 33, 33])
    }

    func testMerchantRankingUnnamedIdDoesNotCollideWithRealName() {
        let ranking = MerchantRankingCalculator.ranking(transactions: [
            txn(merchant: "", amountMinor: 20000, fingerprint: "r34-unnamed"),
            txn(merchant: "未命名商戶", amountMinor: 10000,
                fingerprint: "r34-named-unnamed")
        ])
        XCTAssertEqual(ranking.count, 2)
        XCTAssertEqual(ranking.map { $0.merchant },
                       ["未命名商戶", "未命名商戶"])
        XCTAssertEqual(Set(ranking.map { $0.id }).count, 2)
        XCTAssertEqual(ranking[0].share, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(ranking[1].share, 1.0 / 3.0, accuracy: 0.0001)
    }

    func testCategoryBudgetSanitizedRoundsToCents() {
        let cleaned = CategoryBudgetStore.sanitized([
            "餐飲": 0.004,      // 唔夠一仙 = 未設定，唔好 texts 出 0.00 再消失
            "交通": 0.005,      // 四捨五入一仙
            "購物": 123.456,    // 以前 texts 123.46 儲存靜靜改數
            "娛樂": 800.5
        ])
        XCTAssertNil(cleaned["餐飲"])
        XCTAssertEqual(cleaned["交通"] ?? 0, 0.01, accuracy: 0.0001)
        XCTAssertEqual(cleaned["購物"] ?? 0, 123.46, accuracy: 0.0001)
        XCTAssertEqual(cleaned["娛樂"] ?? 0, 800.5, accuracy: 0.0001)
        // texts round-trip 穩定。
        let texts = CategoryBudgetStore.texts(from: cleaned)
        XCTAssertEqual(CategoryBudgetStore.budgets(fromTexts: texts), cleaned)
    }

    func testTrendExtremeOffsetsClampedNotCrash() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let reference = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 15, hour: 12))!
        for granularity in TrendGranularity.allCases {
            XCTAssertEqual(
                TrendCalculator.windowStart(
                    granularity: granularity, windowOffset: Int.min,
                    referenceDate: reference, calendar: calendar),
                TrendCalculator.windowStart(
                    granularity: granularity, windowOffset: -1200,
                    referenceDate: reference, calendar: calendar))
        }
        let start = calendar.startOfDay(for: reference)
        XCTAssertEqual(
            TrendCalculator.bucketRange(
                granularity: .week, windowStart: start,
                index: Int.max, calendar: calendar).start,
            TrendCalculator.bucketRange(
                granularity: .week, windowStart: start,
                index: 12000, calendar: calendar).start)
        XCTAssertEqual(
            DailyAverageCalculator.dailyAverageMinor(
                transactions: [], monthOffset: Int.min,
                referenceDate: reference, calendar: calendar),
            0)
        XCTAssertEqual(
            LedgerFormat.month(byAdding: Int.max, to: reference),
            LedgerFormat.month(byAdding: 12000, to: reference))
    }

    func testBudgetNegativeMonthlyBudgetTreatedAsNoBudget() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let reference = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 15, hour: 12))!
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: -100_000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: reference, calendar: calendar)
        XCTAssertFalse(result.hasBudget)
        XCTAssertEqual(result.monthlyBudgetMinor, 0)
        XCTAssertEqual(result.weeklyBudgetMinor, 0)
        XCTAssertEqual(result.dailyBudgetMinor, 0)
        XCTAssertEqual(result.remainingMinor, 0)
        XCTAssertFalse(result.isOverBudget)
    }
}
