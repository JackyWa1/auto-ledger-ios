import XCTest
@testable import AutoLedgerHK

/// Overnight round78 stats/budget fuzz6 回歸測試。
/// 主線：飽和 Int 逐筆加次序依賴（Double 累計）、佔比／
/// 名次／段高跟未飽和真額、快取簽名欄位邊界、每週 top
/// 分類英文別名合併、分類預算文字 fallback、柱頂 M/B 級。
final class OvernightRound78StatsBudgetFuzz6Tests: XCTestCase {

    private var savedLanguage: Any?
    private var savedCurrency: Any?
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        return calendar
    }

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

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
    }

    private func txn(
        merchant: String = "商戶", amountMinor: Int,
        fingerprint: String,
        category: ExpenseCategory = .dining,
        categoryRawOverride: String? = nil,
        on day: Date? = nil
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: day ?? date(2026, 12, 15),
            amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense,
            merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "現金")
        if let categoryRawOverride {
            transaction.categoryRaw = categoryRawOverride
        }
        return transaction
    }

    // MARK: - 飽和次序依賴

    func testTrendBucketTotalOrderIndependent() {
        // 同一日 +Int.max +Int.max -Int.max：飽和逐筆加
        // 退款排尾出 0、排頭出 Int.max；Double 累計兩邊
        // 都係 Int.max（真額）。
        let day = date(2026, 12, 15)
        func bucketTotal(_ minors: [Int]) -> TrendBucket {
            TrendCalculator.buckets(
                entries: minors.map {
                    TrendCalculator.Entry(date: day, minor: $0)
                },
                granularity: .day, windowOffset: 0,
                referenceDate: day, calendar: calendar).last!
        }
        let refundLast = bucketTotal([Int.max, Int.max, -Int.max])
        let refundFirst = bucketTotal([-Int.max, Int.max, Int.max])
        XCTAssertEqual(refundLast.totalMinor, Int.max)
        XCTAssertEqual(refundFirst.totalMinor, Int.max)
        XCTAssertEqual(refundLast.effectiveDoubleTotal,
                       refundFirst.effectiveDoubleTotal)
        XCTAssertEqual(refundLast.count, 3)
    }

    func testTrendSummaryUsesDoubleTotals() {
        // 兩 bucket 都飽和 Int.max，真額差一倍：最高要揀
        // 真額大嗰個，平均跟真額唔俾飽和拉低。
        let reference = date(2026, 12, 15)
        let buckets = [
            TrendBucket(index: 0, start: reference, end: reference,
                        totalMinor: Int.max, count: 1,
                        doubleTotalMinor: Double(Int.max)),
            TrendBucket(index: 1, start: reference, end: reference,
                        totalMinor: Int.max, count: 1,
                        doubleTotalMinor: Double(Int.max) * 2)
        ]
        let summary = TrendCalculator.summary(of: buckets)
        XCTAssertEqual(summary.maxBucket?.index, 1)
        XCTAssertEqual(summary.effectiveDoubleAverage,
                       Double(Int.max) * 1.5,
                       accuracy: Double(Int.max) * 1e-9)
    }

    func testCategorySharePercentsDouble() {
        // 兩類真額 2:1 但都超過 Int.max：以前 Int 入參
        // 飽和咗出 50/50，而家 67/33 加埋 100。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [2e19, 1e19], grandDoubleTotal: 3e19),
            [67, 33])
        // 有負數分類相抵：逐行夾，唔扮加得埋。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [150, -50], grandDoubleTotal: 100),
            [100, 0])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [1, 1, 1], grandDoubleTotal: 3),
            [34, 33, 33])
    }

    func testLedgerDoubleTotalAndCategoryOrder() {
        // 封頂額交易 Double 累計唔受次序影響；分類排序
        // 跟真額。
        let cap = FeatureStore.maxConvertedMinor
        let txns = [
            txn(amountMinor: cap, fingerprint: "r78-a1"),
            txn(amountMinor: cap, fingerprint: "r78-a2"),
            txn(amountMinor: cap, fingerprint: "r78-b1",
                category: .transport)
        ]
        XCTAssertEqual(
            LedgerStats.doubleTotal(txns, direction: .expense),
            Double(cap) * 3)
        XCTAssertEqual(
            LedgerStats.doubleTotal(
                Array(txns.reversed()), direction: .expense),
            Double(cap) * 3)
        let totals = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(totals.first?.category, .dining)
        XCTAssertEqual(totals.first?.effectiveDoubleTotal,
                       Double(cap) * 2)
    }

    func testMerchantRankingShareDouble() {
        let cap = FeatureStore.maxConvertedMinor
        let txns = [
            txn(merchant: "甲店", amountMinor: cap, fingerprint: "r78-m1"),
            txn(merchant: "甲店", amountMinor: cap, fingerprint: "r78-m2"),
            txn(merchant: "乙店", amountMinor: cap, fingerprint: "r78-m3")
        ]
        let ranking = MerchantRankingCalculator.ranking(transactions: txns)
        XCTAssertEqual(ranking.first?.merchant, "甲店")
        XCTAssertEqual(ranking.first?.share ?? 0, 2.0 / 3.0,
                       accuracy: 1e-9)
        XCTAssertEqual(ranking.last?.share ?? 0, 1.0 / 3.0,
                       accuracy: 1e-9)
    }

    // MARK: - 預算未飽和已花

    func testBudgetRemainingUsesDoubleSpent() {
        // 本月已花真額 5e18（Int 欄已飽和 Int.max）：
        // 剩額跟真額，唔好用飽和值扣到 -9.2e18。
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100_000,
            monthSpentMinor: Int.max,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 12, 15), calendar: calendar,
            doubleMonthSpentMinor: 5e18)
        XCTAssertEqual(result.remainingMinor,
                       FeatureStore.saturatingInt(
                           fromDouble: 100_000.0 - 5e18))
        XCTAssertTrue(result.isOverBudget)
        // 冇傳 double 嗰陣舊行為不變。
        let plain = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100_000,
            monthSpentMinor: 40_000,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(plain.remainingMinor, 60_000)
    }

    func testCategoryBudgetStatusPercentDouble() {
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": Int.max],
            budgets: ["餐飲": 1000],
            convert: { $0 },
            doubleTotalsByRaw: ["餐飲": 2e19])
        XCTAssertEqual(statuses.count, 1)
        XCTAssertEqual(statuses.first?.level, 2)
        // percent = 2e19 / 100_000 * 100 = 2e16，跟真額
        // 唔俾飽和 Int.max 夾細一半有多。
        XCTAssertGreaterThan(statuses.first?.percent ?? 0, 1.9e16)
    }

    func testCategoryBudgetTextsCanonicalBlankFallsBack() {
        // canonical 格空白／0，變體格有真預算：以前靜靜
        // 消失，而家 fallback（同 sanitized 一致）。
        XCTAssertEqual(
            CategoryBudgetStore.budgets(fromTexts: [
                "餐飲": "", "餐饮": "800"
            ])["餐飲"], 800)
        XCTAssertEqual(
            CategoryBudgetStore.budgets(fromTexts: [
                "餐飲": "0", "Dining": "500"
            ])["餐飲"], 500)
        // canonical 有真值嗰陣照 canonical 優先。
        XCTAssertEqual(
            CategoryBudgetStore.budgets(fromTexts: [
                "餐飲": "900", "餐饮": "800"
            ])["餐飲"], 900)
    }

    // MARK: - 每週 top 分類身份

    func testWeeklyTopCategoryEnglishAliasMerges() {
        // 2026-12-15 星期二，今週由 12-14 星期一起。
        // 「Dining」同「餐飲」以前拆兩組，top 俾交通搶走；
        // 而家跟分類總額同一把尺合併。
        let reference = date(2026, 12, 15)
        let txns = [
            txn(amountMinor: 10000, fingerprint: "r78-w1",
                categoryRawOverride: "Dining"),
            txn(amountMinor: 10000, fingerprint: "r78-w2",
                categoryRawOverride: "餐飲"),
            txn(amountMinor: 15000, fingerprint: "r78-w3",
                category: .transport)
        ]
        let summary = WeeklySavingsCalculator.summary(
            transactions: txns, referenceDate: reference,
            calendar: calendar)
        XCTAssertEqual(summary.topCategoryName, "餐飲")
        XCTAssertEqual(summary.topCategoryMinor, 20000)
    }

    func testWeeklyChangeRatioDoubleFields() {
        // Int 欄兩邊都飽和 Int.max，真額今週係上週兩倍：
        // 變化率 +100%，唔係 0%。
        let summary = WeeklySavingsSummary(
            thisWeekExpenseMinor: Int.max,
            lastWeekExpenseMinor: Int.max,
            topCategoryName: nil, topCategoryMinor: 0,
            subscriptionMonthMinor: 0, subscriptionMonthCount: 0,
            monthExpenseMinor: 0,
            doubleThisWeekMinor: Double(Int.max) * 2,
            doubleLastWeekMinor: Double(Int.max))
        XCTAssertEqual(summary.weekChangeRatio ?? 0, 1.0,
                       accuracy: 1e-9)
    }

    // MARK: - 圖表數學

    func testCompactAmountMillionBillion() {
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: 150_000_000, displayCurrency: "HKD"),
            "$1.5M")
        // 999,999.99 四捨五入升級，唔出「$1000K」。
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: 99_999_999, displayCurrency: "HKD"),
            "$1M")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: 250_000_000_000, displayCurrency: "HKD"),
            "$2.5B")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -150_000_000, displayCurrency: "HKD"),
            "-$1.5M")
        // K 級舊行為不變。
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -150000, displayCurrency: "JPY"),
            "-$150K")
    }

    func testSegmentHeightsDoubleAndNonFinite() {
        let heights = StatsChartMath.segmentHeights(
            doubleSegmentTotals: [2e19, 1e19],
            barDoubleTotal: 3e19, barHeight: 150)
        XCTAssertEqual(heights[0], 100, accuracy: 0.001)
        XCTAssertEqual(heights[1], 50, accuracy: 0.001)
        // barHeight NaN／inf 唔出 NaN 高度。
        let nanHeights = StatsChartMath.segmentHeights(
            segmentTotals: [100, 100], barTotal: 200,
            barHeight: .nan)
        XCTAssertEqual(nanHeights.reduce(0, +), 4, accuracy: 0.001)
        XCTAssertTrue(nanHeights.allSatisfy { $0.isFinite })
    }

    func testLengthPrefixedSignatureBoundary() {
        // 欄位邊界移位唔可以撞簽名（自訂分類名／色／圖示）。
        XCTAssertNotEqual(
            StatsChartMath.lengthPrefixedSignature(
                fields: ["a|b", "c", "d"]),
            StatsChartMath.lengthPrefixedSignature(
                fields: ["a", "b|c", "d"]))
        XCTAssertEqual(
            StatsChartMath.lengthPrefixedSignature(
                fields: ["餐飲", "#fff", "x"]),
            StatsChartMath.lengthPrefixedSignature(
                fields: ["餐飲", "#fff", "x"]))
    }
}
