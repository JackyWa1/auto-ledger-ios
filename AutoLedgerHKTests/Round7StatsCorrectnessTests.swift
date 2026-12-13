import XCTest
@testable import AutoLedgerHK

/// Round7 統計正確性審核（2026-12-13）：
/// (1) 每月預算換算以前五處各寫一套（截尾 vs 四捨五入），
///     同一預算喺預算頁／AI 洞察／widget／LocalAI 差一仙；
///     BudgetCalculator 仲冇封頂，天文數字預算 Int() 溢出 crash。
/// (2) Widget「今週支出」跟 locale 星期日開始，統計頁／預算卡／
///     LocalAI 一律星期一開始，星期日兩邊差成個星期。
/// (3) 每日平均分子計埋未來日期交易、分母用已過日數，月初
///     入一筆月尾大額就脹幾倍；整數除法截尾永遠少一仙。
/// (4) 日曆每日總額靠 caller 預先過濾待確認／垃圾桶。
/// 邊界一律用 Asia/Hong_Kong calendar 注入（2026-12-13 係星期日，
/// 12-07 係星期一）。掂 UserDefaults 嘅 setUp 保存、tearDown 還原。
final class Round7StatsCorrectnessTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "hideBalances",
        "monthlyBudgetHKD", "exchangeRates", "currentLedger", "ledgerNames"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.hideBalances = false
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private var hkCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        calendar.firstWeekday = 2 // 星期一
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12, minute: Int = 0) -> Date {
        hkCalendar.date(from: DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute)) ?? .distantPast
    }

    private var serial = 0
    private func tx(_ createdAt: Date, _ amountMinor: Int,
                    merchant: String = "商戶",
                    direction: TransactionDirection = .expense,
                    category: ExpenseCategory = .dining,
                    status: TransactionStatus = .confirmed,
                    trashed: Bool = false,
                    currencyCode: String = "HKD") -> LedgerTransaction {
        serial += 1
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: merchant,
            category: category,
            fingerprint: "round7-stats-\(serial)",
            source: .manual,
            status: status,
            accountName: "現金")
        transaction.ledgerName = "個人"
        if trashed { transaction.isTrashed = true }
        return transaction
    }

    // MARK: - 預算換算統一

    func testBudgetMinorRoundsHalfUpAndClamps() {
        // 0.29 * 100 = 28.999…，截尾得 28，四捨五入先啱 29。
        XCTAssertEqual(FeatureStore.budgetMinor(hkd: 0.29), 29)
        XCTAssertEqual(FeatureStore.budgetMinor(hkd: 8000), 800_000)
        XCTAssertEqual(FeatureStore.budgetMinor(hkd: 0), 0)
        XCTAssertEqual(FeatureStore.budgetMinor(hkd: -100), 0)
        XCTAssertEqual(FeatureStore.budgetMinor(hkd: .nan), 0)
        XCTAssertEqual(FeatureStore.budgetMinor(hkd: .infinity), 0)
        // 損壞備份天文數字：封頂唔 crash。
        XCTAssertEqual(FeatureStore.budgetMinor(hkd: 1e20),
                       FeatureStore.maxConvertedMinor)
        XCTAssertEqual(FeatureStore.budgetDisplayMinor(hkd: 0.29), 29)
    }

    func testBudgetCalculatorSurvivesHugeStoredBudget() {
        UserDefaults.standard.set(1e20, forKey: "monthlyBudgetHKD")
        let result = BudgetCalculator.calculate(
            transactions: [], referenceDate: date(2026, 12, 13),
            calendar: hkCalendar)
        XCTAssertTrue(result.hasBudget)
        XCTAssertEqual(result.monthlyBudgetMinor,
                       FeatureStore.maxConvertedMinor)
        XCTAssertEqual(result.daysInMonth, 31)
        XCTAssertEqual(result.remainingDaysIncludingToday, 19)
    }

    // MARK: - Widget 今週星期一開始

    func testWidgetWeekStartsMondayEvenWithSundayFirstCalendar() {
        var sundayFirst = hkCalendar
        sundayFirst.firstWeekday = 1 // en_US／zh_HK locale 預設星期日
        let transactions = [
            tx(date(2026, 12, 6), 40_000),   // 上星期日：唔入今週
            tx(date(2026, 12, 7), 10_000),   // 星期一：入今週
            tx(date(2026, 12, 13), 20_000),  // 今日（星期日）：入今週＋今日
            tx(date(2026, 12, 14), 80_000),  // 下星期一：唔入今週，入今個月
            tx(date(2026, 12, 13), 5_000, status: .pending),
            tx(date(2026, 12, 13), 6_000, trashed: true),
            tx(date(2026, 12, 13), 7_000, direction: .income, category: .salary),
            tx(date(2026, 12, 13), 9_000, direction: .transfer, category: .misc)
        ]
        let figures = WidgetSnapshot.figures(
            transactions: transactions,
            reference: date(2026, 12, 13),
            calendar: sundayFirst)
        XCTAssertEqual(figures.weekExpenseMinor, 30_000)
        XCTAssertEqual(figures.todayExpenseMinor, 20_000)
        // 今個月連未來日期（12-14）同上星期日（12-06）都計，
        // 同統計頁月粒度／LocalAI 今個月同一集合。
        XCTAssertEqual(figures.monthExpenseMinor, 150_000)
        XCTAssertEqual(figures.pendingCount, 1)
        // 同 LedgerStats 月總額對數（月中日期，唔受 runner 時區影響）。
        XCTAssertEqual(
            LedgerStats.total(transactions, direction: .expense), 150_000)
    }

    // MARK: - 每日平均

    func testDailyAverageExcludesFutureDatedSpending() {
        let transactions = [
            tx(date(2026, 12, 1), 13_000),
            tx(date(2026, 12, 13), 13_000),
            tx(date(2026, 12, 20), 99_900), // 未來日期：唔入分子
            tx(date(2026, 12, 13), 5_000, status: .pending),
            tx(date(2026, 12, 13), 6_000, trashed: true),
            tx(date(2026, 12, 13), 7_000, direction: .income, category: .salary),
            tx(date(2026, 12, 13), 9_000, direction: .transfer, category: .misc)
        ]
        // (13000 + 13000) / 13 日 = 2000。
        XCTAssertEqual(
            DailyAverageCalculator.dailyAverageMinor(
                transactions: transactions, monthOffset: 0,
                referenceDate: date(2026, 12, 13), calendar: hkCalendar),
            2_000)
    }

    func testDailyAveragePastMonthUsesFullMonthAndRounds() {
        let transactions = [
            tx(date(2026, 11, 1), 15_000),
            tx(date(2026, 11, 30, hour: 23, minute: 59), 15_015),
            tx(date(2026, 12, 1, hour: 0, minute: 1), 99_900) // 下個月唔入
        ]
        // 30015 / 30 = 1000.5 → 四捨五入 1001（截尾會得 1000）。
        XCTAssertEqual(
            DailyAverageCalculator.dailyAverageMinor(
                transactions: transactions, monthOffset: -1,
                referenceDate: date(2026, 12, 13), calendar: hkCalendar),
            1_001)
        // 未來 offset 夾返今個月，唔好計去未來月份。
        XCTAssertEqual(
            DailyAverageCalculator.dailyAverageMinor(
                transactions: transactions, monthOffset: 3,
                referenceDate: date(2026, 12, 13), calendar: hkCalendar),
            DailyAverageCalculator.dailyAverageMinor(
                transactions: transactions, monthOffset: 0,
                referenceDate: date(2026, 12, 13), calendar: hkCalendar))
    }

    // MARK: - 日曆每日總額

    func testDailyExpenseTotalsExcludePendingTrashedAndNonExpense() {
        let transactions = [
            tx(date(2026, 12, 10), 10_000),
            tx(date(2026, 12, 10), -3_000), // 淨退款日
            tx(date(2026, 12, 10), 5_000, status: .pending),
            tx(date(2026, 12, 10), 6_000, trashed: true),
            tx(date(2026, 12, 10), 7_000, direction: .income, category: .salary),
            tx(date(2026, 12, 10), 9_000, direction: .transfer, category: .misc),
            tx(date(2026, 12, 11), 2_000)
        ]
        let totals = DailyExpenseTotals.totalsByDay(
            transactions: transactions, calendar: hkCalendar)
        XCTAssertEqual(totals[10], 7_000)
        XCTAssertEqual(totals[11], 2_000)
        // 逐日加埋 = 月總額（同一集合）。
        XCTAssertEqual(totals.values.reduce(0, +),
                       LedgerStats.total(transactions, direction: .expense))
    }

    // MARK: - 分類／商戶總額同總數一致

    func testCategoryAndMerchantTotalsSumToGrandTotal() {
        let transactions = [
            tx(date(2026, 12, 10), 10_000, merchant: "茶餐廳", category: .dining),
            tx(date(2026, 12, 10), -4_000, merchant: "茶餐廳", category: .dining),
            tx(date(2026, 12, 11), 3_000, merchant: "港鐵", category: .transport),
            tx(date(2026, 12, 11), 2_000, merchant: "退款店", category: .shopping),
            tx(date(2026, 12, 11), -2_000, merchant: "退款店", category: .shopping),
            tx(date(2026, 12, 11), 5_000, merchant: "待確認店",
               category: .dining, status: .pending)
        ]
        let grand = LedgerStats.total(transactions, direction: .expense)
        XCTAssertEqual(grand, 9_000)
        let categories = LedgerStats.categoryTotals(
            transactions, direction: .expense)
        // 零總額分類（購物 +2000 -2000）唔出列，但加總照等於總數。
        XCTAssertEqual(categories.map { $0.category }, [.dining, .transport])
        XCTAssertEqual(categories.reduce(0) { $0 + $1.total }, grand)
        let merchants = MerchantRankingCalculator.ranking(
            transactions: transactions, direction: .expense, limit: 10)
        XCTAssertEqual(merchants.reduce(0) { $0 + $1.totalMinor }, grand)
        XCTAssertEqual(merchants.first?.merchant, "茶餐廳")
        XCTAssertEqual(merchants.first?.totalMinor, 6_000)
    }

    // MARK: - 貨幣換算四捨五入

    func testCurrencyConversionRounding() {
        // JPY 1000（minor = 整數日圓）× 0.052 = HKD 52.00。
        XCTAssertEqual(
            FeatureStore.convertedMinor(amountMinor: 1_000, currencyCode: "JPY"),
            5_200)
        // USD 1 仙 × 7.8 = HKD 7.8 仙 → 四捨五入 8 仙。
        XCTAssertEqual(
            FeatureStore.convertedMinor(amountMinor: 1, currencyCode: "USD"), 8)
        // 顯示貨幣 JPY：HKD 52.00 → JPY 1000（冇小數位）。
        FeatureStore.displayCurrency = "JPY"
        XCTAssertEqual(
            FeatureStore.convertedMinor(amountMinor: 5_200, currencyCode: "HKD"),
            1_000)
        XCTAssertEqual(FeatureStore.budgetDisplayMinor(hkd: 52), 1_000)
    }

    // MARK: - 趨勢 bucket 邊界

    func testTrendWeekBucketsStartMondayInHongKong() {
        let entries = [
            TrendCalculator.Entry(date: date(2026, 12, 6, hour: 23, minute: 59), minor: 400),
            TrendCalculator.Entry(date: date(2026, 12, 7, hour: 0, minute: 1), minor: 100),
            TrendCalculator.Entry(date: date(2026, 12, 13, hour: 23, minute: 59), minor: 200),
            TrendCalculator.Entry(date: date(2026, 12, 14, hour: 0, minute: 1), minor: 800)
        ]
        let buckets = TrendCalculator.buckets(
            entries: entries, granularity: .week,
            referenceDate: date(2026, 12, 13), calendar: hkCalendar)
        // 最後一個 bucket = 今週（12-07 星期一至 12-13 星期日）。
        XCTAssertEqual(buckets.last?.totalMinor, 300)
        XCTAssertEqual(buckets.last?.start, date(2026, 12, 7, hour: 0, minute: 0))
        // 12-14 係下週，窗口外唔計；12-06 入上一個 bucket。
        XCTAssertEqual(buckets.reduce(0) { $0 + $1.totalMinor }, 700)
    }

    // MARK: - LocalAI 同統計總數一致

    func testLocalAIMonthTotalMatchesStatsTotal() {
        let transactions = [
            tx(date(2026, 12, 10), 10_000, merchant: "茶餐廳"),
            tx(date(2026, 12, 12), 16_000, merchant: "惠康", category: .supermarket),
            tx(date(2026, 12, 12), 5_000, status: .pending),
            tx(date(2026, 12, 12), 9_000, direction: .transfer, category: .misc)
        ]
        let statsTotal = LedgerStats.total(transactions, direction: .expense)
        XCTAssertEqual(statsTotal, 26_000)
        let answer = LocalAIAnswer.answer(
            question: "今個月使咗幾多？", transactions: transactions,
            now: date(2026, 12, 13))
        XCTAssertTrue(answer.contains("HKD 260.00"), answer)
    }
}
