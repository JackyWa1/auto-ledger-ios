import XCTest
@testable import AutoLedgerHK

/// Overnight round58 stats/budget fuzz4 回歸測試。
/// 主線：分類身份歸屬同分類預算同一把尺（變體唔跌「其他」）、
/// 商戶排名唔出零／負額同不可見顯示名、趨勢／預測平均唔俾
/// 飽和總額拉低、分類預算一格損壞唔成份消失、訂閱零額唔計。
final class OvernightRound58StatsBudgetFuzz4Tests: XCTestCase {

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
        direction: TransactionDirection = .expense,
        category: ExpenseCategory = .dining,
        categoryRawOverride: String? = nil
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: date(2026, 12, 15), amountMinor: amountMinor,
            currencyCode: "HKD", direction: direction,
            merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "現金")
        if let categoryRawOverride {
            transaction.categoryRaw = categoryRawOverride
        }
        return transaction
    }

    // MARK: - 分類身份歸屬

    func testCategoryTotalsResolveVariantRaw() {
        // 簡體／英文／padded／零寬變體以前全部跌「其他」，
        // 分類預算卡已花計 0。家陣歸返餐飲加總。
        let totals = LedgerStats.categoryTotals([
            txn(amountMinor: 10000, fingerprint: "r58-a",
                categoryRawOverride: "餐饮"),
            txn(amountMinor: 5000, fingerprint: "r58-b",
                categoryRawOverride: " Dining "),
            txn(amountMinor: 3000, fingerprint: "r58-c",
                categoryRawOverride: "餐飲\u{200B}"),
            txn(amountMinor: 2000, fingerprint: "r58-d",
                category: .transport)
        ], direction: .expense)
        XCTAssertEqual(totals.count, 2)
        XCTAssertEqual(totals.first?.category, .dining)
        XCTAssertEqual(totals.first?.total, 18000)
        XCTAssertEqual(totals.last?.category, .transport)
    }

    func testCategoryTotalsResolveSalaryVariantForIncome() {
        let totals = LedgerStats.categoryTotals([
            txn(amountMinor: 3000000, fingerprint: "r58-salary",
                direction: .income, category: .other,
                categoryRawOverride: " Salary ")
        ], direction: .income)
        XCTAssertEqual(totals.first?.category, .salary)
        XCTAssertEqual(totals.first?.total, 3000000)
        // 未知／實質空白照舊「其他」。
        XCTAssertEqual(LedgerStats.resolvedCategory(raw: "不存在的分類"), .other)
        XCTAssertEqual(LedgerStats.resolvedCategory(raw: " \u{200B} "), .other)
    }

    // MARK: - 商戶排名

    func testMerchantRankingDropsZeroAndNegativeTotals() {
        let ranking = MerchantRankingCalculator.ranking(transactions: [
            txn(merchant: "甲店", amountMinor: 10000, fingerprint: "r58-m1"),
            txn(merchant: "甲店", amountMinor: -4000, fingerprint: "r58-m2"),
            txn(merchant: "乙店", amountMinor: 4000, fingerprint: "r58-m3"),
            txn(merchant: "零額店", amountMinor: 0, fingerprint: "r58-m4"),
            txn(merchant: "負額店", amountMinor: -9000, fingerprint: "r58-m5")
        ])
        XCTAssertEqual(ranking.map { $0.merchant }, ["甲店", "乙店"])
        // 佔比分母 = 正額商戶總和（6000+4000），唔俾負額拉低。
        XCTAssertEqual(ranking[0].share, 0.6, accuracy: 0.0001)
        XCTAssertEqual(ranking[1].share, 0.4, accuracy: 0.0001)
    }

    func testMerchantRankingDisplayNameStripsInvisible() {
        let ranking = MerchantRankingCalculator.ranking(transactions: [
            txn(merchant: "Net\u{200B}flix", amountMinor: 7800,
                fingerprint: "r58-netflix"),
            txn(merchant: "  Café   Roma ", amountMinor: 5000,
                fingerprint: "r58-cafe")
        ])
        XCTAssertEqual(ranking.first?.merchant, "Netflix")
        XCTAssertEqual(ranking.last?.merchant, "Café Roma")
    }

    func testMerchantRankingTieBreakDeterministic() {
        // 真商戶「未命名商戶」同空名商戶同額同顯示名，次序定序。
        let ranking = MerchantRankingCalculator.ranking(transactions: [
            txn(merchant: "未命名商戶", amountMinor: 10000,
                fingerprint: "r58-tie-a"),
            txn(merchant: "", amountMinor: 10000,
                fingerprint: "r58-tie-b")
        ])
        XCTAssertEqual(ranking.count, 2)
        XCTAssertEqual(ranking.map { $0.id },
                       ["merchant:", "merchant:未命名商戶"])
    }

    // MARK: - 趨勢／預測平均飽和

    func testTrendSummaryAverageNotHalvedBySaturation() {
        let bucket = { (index: Int, total: Int) in
            TrendBucket(index: index, start: self.date(2026, 12, 1),
                        end: self.date(2026, 12, 2),
                        totalMinor: total, count: 1)
        }
        let summary = TrendCalculator.summary(of: [
            bucket(0, Int.max), bucket(1, Int.max)
        ])
        XCTAssertEqual(summary.totalMinor, Int.max)
        XCTAssertEqual(summary.averageMinor, Int.max)
        // 正常路徑不變（四捨五入）。
        XCTAssertEqual(TrendCalculator.summary(of: [
            bucket(0, 100), bucket(1, 201)
        ]).averageMinor, 151)
    }

    func testForecastAverageNotSaturated() {
        XCTAssertEqual(
            ForecastCalculator.averageMinor(samples: [Int.max, Int.max, 0]),
            Int(Double(Int.max) * 2.0 / 3.0))
        // 截尾語意同舊整數除法一致。
        XCTAssertEqual(ForecastCalculator.averageMinor(samples: [2, 0, 0]), 0)
        XCTAssertEqual(ForecastCalculator.averageMinor(samples: [-2, 0, 0]), 0)
        XCTAssertEqual(ForecastCalculator.averageMinor(samples: []), 0)
    }

    // MARK: - 分類預算容錯

    func testCategoryBudgetDecodeToleratesCorruptEntry() {
        let json = #"{"餐飲": 3000, "交通": "800", "購物": null, "娛樂": true, "醫療": "壞"}"#
        let decoded = CategoryBudgetStore.decode(Data(json.utf8))
        XCTAssertEqual(decoded["餐飲"] ?? 0, 3000, accuracy: 0.0001)
        XCTAssertEqual(decoded["交通"] ?? 0, 800, accuracy: 0.0001)
        XCTAssertNil(decoded["購物"])
        XCTAssertNil(decoded["娛樂"])
        XCTAssertNil(decoded["醫療"])
        // 頂層唔係 object 照舊回空。
        XCTAssertTrue(CategoryBudgetStore.decode(Data("[1,2]".utf8)).isEmpty)
    }

    func testCategoryBudgetFromTextsVariantKeys() {
        let budgets = CategoryBudgetStore.budgets(fromTexts: [
            "餐饮": "1111",
            "餐飲": "3000",       // canonical 優先
            "Transport": "800",
            " 娛樂 ": "500"
        ])
        XCTAssertEqual(budgets["餐飲"] ?? 0, 3000, accuracy: 0.0001)
        XCTAssertEqual(budgets["交通"] ?? 0, 800, accuracy: 0.0001)
        XCTAssertEqual(budgets["娛樂"] ?? 0, 500, accuracy: 0.0001)
    }

    // MARK: - 每週慳錢訂閱零額

    func testWeeklySavingsSubscriptionIgnoresZeroAndNegative() {
        let summary = WeeklySavingsCalculator.summary(
            transactions: [
                txn(amountMinor: 7800, fingerprint: "r58-sub-ok",
                    category: .subscription),
                txn(amountMinor: 0, fingerprint: "r58-sub-zero",
                    category: .subscription),
                txn(amountMinor: -1000, fingerprint: "r58-sub-neg",
                    category: .subscription)
            ],
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(summary.subscriptionMonthMinor, 7800)
        XCTAssertEqual(summary.subscriptionMonthCount, 1)
    }
}
