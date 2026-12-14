import XCTest
@testable import AutoLedgerHK

/// Overnight round67 stats/budget fuzz5 回歸測試。
/// 主線：統計快取簽名欄位邊界撞、每日平均飽和、預算提醒
/// key 身份變體重彈、分類預算字串值解析、每週 top 分類
/// 顯示名次序依賴、柱圖段高衝出／負數縮寫帶貨幣前綴。
final class OvernightRound67StatsBudgetFuzz5Tests: XCTestCase {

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

    // MARK: - 簽名欄位邊界

    func testSignatureFieldBoundaryPipeSwap() {
        // 商戶「x|y」＋分類「z」vs 商戶「x」＋分類「y|z」：
        // 以前 byte 串一樣，改分類統計快取唔失效。
        let a = txn(merchant: "x|y", amountMinor: 10000,
                    fingerprint: "r67-sig-a",
                    categoryRawOverride: "z")
        let b = txn(merchant: "x", amountMinor: 10000,
                    fingerprint: "r67-sig-b",
                    categoryRawOverride: "y|z")
        XCTAssertNotEqual(
            LedgerStats.signature(transactions: [a], exchangeRates: [:]),
            LedgerStats.signature(transactions: [b], exchangeRates: [:]))
        // 次序不變性照舊。
        let c = txn(merchant: "另一間", amountMinor: 5000,
                    fingerprint: "r67-sig-c")
        XCTAssertEqual(
            LedgerStats.signature(transactions: [a, c], exchangeRates: [:]),
            LedgerStats.signature(transactions: [c, a], exchangeRates: [:]))
    }

    // MARK: - 每日平均飽和

    func testDailyAverageNotSaturated() {
        // 100,000 筆封頂額（1e14）÷10 日 = 1e18，唔俾飽和
        // Int 總額拉低做 Int.max/10。
        XCTAssertEqual(
            DailyAverageCalculator.averageMinor(
                doubleTotal: 100_000.0 * 1e14, elapsedDays: 10),
            1_000_000_000_000_000_000)
        XCTAssertEqual(
            DailyAverageCalculator.averageMinor(
                doubleTotal: 10005, elapsedDays: 10),
            1001) // 四捨五入照舊
        XCTAssertEqual(
            DailyAverageCalculator.averageMinor(
                doubleTotal: 100, elapsedDays: 0),
            0)
    }

    // MARK: - 預算提醒 key 身份

    func testBudgetAlertKeysUseLedgerIdentity() {
        XCTAssertEqual(
            NotificationHelper.budgetAlertKey(
                monthKey: "2026-12", ledgerName: "Family",
                budgetHKDMinor: 100000),
            NotificationHelper.budgetAlertKey(
                monthKey: "2026-12", ledgerName: " family ",
                budgetHKDMinor: 100000))
        XCTAssertEqual(
            CategoryBudgetStore.alertKey(
                monthKey: "2026-12", ledgerName: "Family",
                categoryRaw: "餐饮", budgetHKDMinor: 300000),
            CategoryBudgetStore.alertKey(
                monthKey: "2026-12", ledgerName: "FAMILY",
                categoryRaw: "餐飲", budgetHKDMinor: 300000))
        // 唔同帳本／分類照舊唔同 key。
        XCTAssertNotEqual(
            CategoryBudgetStore.alertKey(
                monthKey: "2026-12", ledgerName: "個人",
                categoryRaw: "餐飲", budgetHKDMinor: 300000),
            CategoryBudgetStore.alertKey(
                monthKey: "2026-12", ledgerName: "屋企",
                categoryRaw: "餐飲", budgetHKDMinor: 300000))
    }

    // MARK: - 分類預算字串值

    func testCategoryBudgetDecodeStringAmounts() {
        let json = """
        {"餐飲":"1,000","交通":"HK$800","購物":"三千蚊",\
        "娛樂":"100 USD","醫療":500}
        """
        let decoded = CategoryBudgetStore.decode(Data(json.utf8))
        XCTAssertEqual(decoded["餐飲"], 1000)
        XCTAssertEqual(decoded["交通"], 800)
        XCTAssertEqual(decoded["購物"], 3000)
        XCTAssertEqual(decoded["醫療"], 500)
        // 幣別唔符唔亂當港幣。
        XCTAssertNil(decoded["娛樂"])
    }

    // MARK: - 每週 top 分類顯示名定序

    func testWeeklyTopCategoryDisplayNameOrderIndependent() {
        // 2026-12-15 星期二，今週由 12-14 星期一起。
        let reference = date(2026, 12, 15)
        func summary(_ transactions: [LedgerTransaction])
            -> WeeklySavingsSummary {
            WeeklySavingsCalculator.summary(
                transactions: transactions,
                referenceDate: reference, calendar: calendar)
        }
        let simplifiedFirst = [
            txn(amountMinor: 10000, fingerprint: "r67-w1",
                categoryRawOverride: "餐饮"),
            txn(amountMinor: 10000, fingerprint: "r67-w2",
                categoryRawOverride: "餐飲"),
            txn(amountMinor: 10000, fingerprint: "r67-w3",
                categoryRawOverride: "餐飲")
        ]
        let traditionalFirst = Array(simplifiedFirst.reversed())
        // 最常見寫法（餐飲 2 筆）贏，唔受輸入次序影響。
        XCTAssertEqual(summary(simplifiedFirst).topCategoryName, "餐飲")
        XCTAssertEqual(summary(traditionalFirst).topCategoryName, "餐飲")
        XCTAssertEqual(summary(simplifiedFirst).topCategoryMinor, 30000)
    }

    func testWeeklyChangeRatioNotSaturated() {
        let summary = WeeklySavingsSummary(
            thisWeekExpenseMinor: Int.max,
            lastWeekExpenseMinor: 100,
            topCategoryName: nil, topCategoryMinor: 0,
            subscriptionMonthMinor: 0, subscriptionMonthCount: 0,
            monthExpenseMinor: 0)
        let ratio = summary.weekChangeRatio ?? 0
        XCTAssertEqual(
            ratio, (Double(Int.max) - 100.0) / 100.0,
            accuracy: Double(Int.max) / 100.0 * 1e-9)
    }

    // MARK: - 柱圖數學

    func testCompactAmountNegativeNoCurrencyPrefix() {
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -1200, displayCurrency: "HKD"),
            "-12")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: 1250, displayCurrency: "HKD"),
            "12.50")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: 0, displayCurrency: "HKD"),
            "0")
        XCTAssertEqual(
            StatsChartMath.compactAmount(
                totalMinor: -150000, displayCurrency: "JPY"),
            "$-150K")
    }

    func testSegmentHeightsSumToBarHeight() {
        // 有負數分類相抵：正額段縮放去柱高，唔衝出。
        let offsetting = StatsChartMath.segmentHeights(
            segmentTotals: [10000, 5000, -5000],
            barTotal: 10000, barHeight: 150)
        XCTAssertEqual(offsetting.reduce(0, +), 150, accuracy: 0.001)
        XCTAssertEqual(offsetting[2], 0)
        // 多分類細柱：以前每段最少 2pt，10 段衝到 20pt；
        // 而家加埋等於柱高（最少 4pt 可見）。
        let many = StatsChartMath.segmentHeights(
            segmentTotals: Array(repeating: 100, count: 10),
            barTotal: 1000, barHeight: 3)
        XCTAssertEqual(many.reduce(0, +), 4, accuracy: 0.001)
        // 正常比例不變。
        let normal = StatsChartMath.segmentHeights(
            segmentTotals: [7500, 2500],
            barTotal: 10000, barHeight: 100)
        XCTAssertEqual(normal[0], 75, accuracy: 0.001)
        XCTAssertEqual(normal[1], 25, accuracy: 0.001)
        // 總額非正唔畫段。
        XCTAssertEqual(
            StatsChartMath.segmentHeights(
                segmentTotals: [100, -200],
                barTotal: -100, barHeight: 100),
            [0, 0])
    }
}
