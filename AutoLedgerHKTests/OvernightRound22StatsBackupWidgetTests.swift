import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round22 統計／備份／Widget 審計回歸測試：
/// - 同幣顯示唔經港幣兜圈（KRW 1 以前變 2、VND 細額變 0）。
/// - 自己匯出 CSV 嘅 VND／KWD／MYR 再匯入認得返貨幣＋金額，
///   再入同一檔去重。
/// - 分類佔比最大餘數法加埋 100%（三個 1/3 以前 99%）。
/// - 匯率表大小寫變體 key 定序、正規寫法贏（備份還原同 getter）。
/// - Trend／預算極端值飽和唔 crash；Widget figures 閏日／
///   跨年週界（今日／本週／本月／最近／待確認／分類）。
final class OvernightRound22StatsBackupWidgetTests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "displayCurrency", "exchangeRates", "ledgerNames",
        "currentLedger", "monthlyBudgetHKD"
    ]

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour))!
    }

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.removeObject(forKey: "exchangeRates")
    }

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        retainedContainers.append(container)
        let context = ModelContext(container)
        retainedContexts.append(context)
        return context
    }

    private func txn(_ fingerprint: String, _ createdAt: Date,
                     amountMinor: Int = 1000,
                     currencyCode: String = "HKD",
                     direction: TransactionDirection = .expense,
                     category: ExpenseCategory = .dining,
                     status: TransactionStatus = .confirmed)
        -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: currencyCode, direction: direction,
            merchant: fingerprint, category: category,
            fingerprint: fingerprint, source: .manual,
            status: status, accountName: "現金")
        transaction.ledgerName = "個人"
        return transaction
    }

    // MARK: - 同幣換算 identity

    func testSameCurrencyConversionIsIdentity() {
        // 以前經港幣兜圈四捨五入兩次：KRW 1 → 2、VND 1 → 0、
        // THB 1（1 satang）→ 0。
        for (code, amounts) in [
            ("KRW", [1, 3, 6, 1000, 123456]),
            ("VND", [1, 100, 100000, 999999]),
            ("IDR", [1, 50, 100000]),
            ("THB", [1, 2, 3, 12345]),
            ("USD", [1, 199, 12345]),
            ("KWD", [1, 5, 10005])
        ] {
            FeatureStore.displayCurrency = code
            for amount in amounts {
                XCTAssertEqual(
                    FeatureStore.convertedMinor(
                        amountMinor: amount, currencyCode: code),
                    amount, "\(code) \(amount) 同幣顯示要原額")
            }
            // 大小寫／空白變體都係同一貨幣。
            XCTAssertEqual(
                FeatureStore.convertedMinor(
                    amountMinor: 100,
                    currencyCode: " " + code.lowercased() + " "),
                100)
        }
        // 跨幣照舊經匯率（後備表 USD 7.8）。
        FeatureStore.displayCurrency = "HKD"
        XCTAssertEqual(
            FeatureStore.convertedMinor(amountMinor: 100, currencyCode: "USD"),
            780)
    }

    // MARK: - CSV round-trip 外幣

    // Round104：importCSV 係 @MainActor（CI v4.1.135 annotations 實證）
    @MainActor
    func testCSVRoundTripExoticCurrenciesAndDedup() throws {
        let transactions = [
            txn("r22-vnd", date(2026, 12, 2), amountMinor: 100000,
                currencyCode: "VND"),
            txn("r22-kwd", date(2026, 12, 2), amountMinor: 10005,
                currencyCode: "KWD"),
            txn("r22-myr", date(2026, 12, 2), amountMinor: 12345,
                currencyCode: "MYR")
        ]
        let csv = CSVExporter.csvText(transactions: transactions)
        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        var rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3)
        let byFingerprint = Dictionary(
            uniqueKeysWithValues: rows.map { ($0.fingerprint, $0) })
        // 以前貨幣欄認唔到 VND／KWD／MYR 跌做 HKD，
        // VND 100,000 變 10,000,000 minor。
        XCTAssertEqual(byFingerprint["r22-vnd"]?.currencyCode, "VND")
        XCTAssertEqual(byFingerprint["r22-vnd"]?.amountMinor, 100000)
        XCTAssertEqual(byFingerprint["r22-kwd"]?.currencyCode, "KWD")
        XCTAssertEqual(byFingerprint["r22-kwd"]?.amountMinor, 10005)
        XCTAssertEqual(byFingerprint["r22-myr"]?.currencyCode, "MYR")
        XCTAssertEqual(byFingerprint["r22-myr"]?.amountMinor, 12345)
        // 再入同一檔：指紋去重，唔重複。
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3)
    }

    // MARK: - 分類佔比

    func testCategorySharePercentsSumTo100() {
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                totals: [100, 100, 100], grandTotal: 300),
            [34, 33, 33])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                totals: [1], grandTotal: 1), [100])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                totals: [], grandTotal: 0), [])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                totals: [0, 0], grandTotal: 0), [0, 0])
        // 確定性 fuzz：非負總和啱就一定加埋 100。
        var seed: UInt64 = 22
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        for _ in 0..<2000 {
            let count = next(8) + 1
            let totals = (0..<count).map { _ in next(100000) }
            let grandTotal = totals.reduce(0, +)
            guard grandTotal > 0 else { continue }
            let percents = LedgerStats.categorySharePercents(
                totals: totals, grandTotal: grandTotal)
            XCTAssertEqual(percents.reduce(0, +), 100,
                           "totals=\(totals) percents=\(percents)")
        }
        // 有負數分類（退款相抵）：逐行夾 0...100，唔 crash。
        let mixed = LedgerStats.categorySharePercents(
            totals: [150, -50], grandTotal: 100)
        XCTAssertEqual(mixed, [100, 0])
    }

    // MARK: - 匯率變體 key

    func testExchangeRateVariantKeysDeterministic() {
        FeatureStore.exchangeRates = ["usd": 9.9, "USD": 7.7,
                                      " jpy ": 0.09, "JPY": 0.06]
        XCTAssertEqual(FeatureStore.exchangeRates["USD"] ?? 0, 7.7,
                       accuracy: 0.0001)
        XCTAssertEqual(FeatureStore.exchangeRates["JPY"] ?? 0, 0.06,
                       accuracy: 0.0001)
        // 備份還原（覆寫）同一規則。
        var backup = LedgerBackupFile(
            transactions: [], openingBalances: [:],
            customCategories: [], recurringRules: [], cardRules: [],
            savingsGoals: [], ledgers: ["個人"])
        backup.exchangeRates = ["usd": 9.9, "USD": 7.7]
        BackupHelper.applyRestoredSettings(backup, mode: .overwrite)
        XCTAssertEqual(FeatureStore.exchangeRates["USD"] ?? 0, 7.7,
                       accuracy: 0.0001)
    }

    // MARK: - 極端值飽和

    func testTrendAndBudgetExtremesSaturate() {
        let reference = date(2026, 12, 15)
        let buckets = TrendCalculator.buckets(
            entries: [
                TrendCalculator.Entry(date: reference, minor: Int.max),
                TrendCalculator.Entry(date: reference, minor: Int.max)
            ],
            granularity: .day, referenceDate: reference,
            calendar: calendar)
        XCTAssertEqual(buckets.last?.totalMinor, Int.max)
        let summary = TrendCalculator.summary(of: buckets)
        XCTAssertEqual(summary.totalMinor, Int.max)
        XCTAssertGreaterThan(summary.averageMinor, 0)

        let budget = BudgetCalculator.calculate(
            monthlyBudgetMinor: Int.max, monthSpentMinor: Int.min,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: reference, calendar: calendar)
        XCTAssertEqual(budget.remainingMinor, Int.max)
        XCTAssertGreaterThan(budget.weeklyBudgetMinor, 0)
        XCTAssertGreaterThan(budget.dailyBudgetMinor, 0)

        let weekly = WeeklySavingsSummary(
            thisWeekExpenseMinor: Int.max,
            lastWeekExpenseMinor: 1,
            topCategoryName: nil, topCategoryMinor: 0,
            subscriptionMonthMinor: 0, subscriptionMonthCount: 0,
            monthExpenseMinor: 0)
        XCTAssertNotNil(weekly.weekChangeRatio)

        let status = CategoryBudgetStore.Status(
            category: .dining, spentMinor: Int.min,
            budgetDisplayMinor: Int.max, level: 0)
        XCTAssertEqual(status.remainingMinor, Int.max)
    }

    // MARK: - Widget figures 邊界

    func testWidgetFiguresLeapDayBoundaries() {
        // 2024-02-29 星期四（閏日）：週一 2/26、本月 2 月。
        let reference = date(2024, 2, 29)
        let transactions = [
            // 上週日（同月、唔同週）
            txn("r22-prev-week", date(2024, 2, 25), amountMinor: 100),
            // 本週一
            txn("r22-monday", date(2024, 2, 26), amountMinor: 200),
            // 今日
            txn("r22-today", date(2024, 2, 29, hour: 9),
                amountMinor: 400),
            // 聽日（下月、同週、未來）：本週計、本月／今日／最近唔計
            txn("r22-next-month", date(2024, 3, 1), amountMinor: 800,
                category: .transport),
            // 待確認（未來都照計數）
            txn("r22-pending", date(2024, 3, 2), amountMinor: 1600,
                status: .pending),
            // 收入：唔入支出總額，入最近
            txn("r22-income", date(2024, 2, 28), amountMinor: 3200,
                direction: .income, category: .salary)
        ]
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: reference,
            calendar: calendar)
        XCTAssertEqual(figures.todayExpenseMinor, 400)
        XCTAssertEqual(figures.weekExpenseMinor, 200 + 400 + 800)
        XCTAssertEqual(figures.monthExpenseMinor, 100 + 200 + 400)
        XCTAssertEqual(figures.pendingCount, 1)
        XCTAssertEqual(figures.pendingItems.first?.fingerprint,
                       "r22-pending")
        // 最近 3 筆唔包未來；最新係今日嗰筆。
        XCTAssertEqual(figures.recentItems.count, 3)
        XCTAssertEqual(figures.recentItems.first?.merchant, "r22-today")
        XCTAssertFalse(figures.recentItems.contains {
            $0.merchant == "r22-next-month"
        })
        // 分類只計本月支出。
        let byName = Dictionary(
            uniqueKeysWithValues: figures.categories.map {
                ($0.name, $0.minor)
            })
        XCTAssertEqual(byName["餐飲"], 700)
        XCTAssertNil(byName["交通"])
    }

    func testWidgetFiguresCrossYearWeek() {
        // 2026-12-31 星期四：週一 12/28；2027-01-01 同週下月。
        let reference = date(2026, 12, 31)
        let transactions = [
            txn("r22-dec28", date(2026, 12, 28), amountMinor: 100),
            txn("r22-dec31", date(2026, 12, 31, hour: 8),
                amountMinor: 200),
            txn("r22-jan1", date(2027, 1, 1), amountMinor: 400)
        ]
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: reference,
            calendar: calendar)
        XCTAssertEqual(figures.todayExpenseMinor, 200)
        XCTAssertEqual(figures.weekExpenseMinor, 700)
        XCTAssertEqual(figures.monthExpenseMinor, 300)
        // 星期一制週界：12/27 星期日同 12/28 星期一唔同週，
        // 12/28 同 2027-01-03 星期日同週。
        XCTAssertFalse(WidgetSnapshot.isSameMondayWeek(
            date(2026, 12, 27), date(2026, 12, 28), calendar: calendar))
        XCTAssertTrue(WidgetSnapshot.isSameMondayWeek(
            date(2026, 12, 28), date(2027, 1, 3), calendar: calendar))
    }

    func testBudgetLeapAndMonthEndDaily() {
        // 閏年 2/29：剩餘日數連今日 = 1，日預算 = 剩餘全額。
        let leap = BudgetCalculator.calculate(
            monthlyBudgetMinor: 290000, monthSpentMinor: 100000,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2024, 2, 29), calendar: calendar)
        XCTAssertEqual(leap.daysInMonth, 29)
        XCTAssertEqual(leap.remainingDaysIncludingToday, 1)
        XCTAssertEqual(leap.dailyBudgetMinor, 190000)
        // 非閏年 2/28 同樣係月尾。
        let nonLeap = BudgetCalculator.calculate(
            monthlyBudgetMinor: 280000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 2, 28), calendar: calendar)
        XCTAssertEqual(nonLeap.daysInMonth, 28)
        XCTAssertEqual(nonLeap.remainingDaysIncludingToday, 1)
        XCTAssertEqual(nonLeap.dailyBudgetMinor, 280000)
    }
}
