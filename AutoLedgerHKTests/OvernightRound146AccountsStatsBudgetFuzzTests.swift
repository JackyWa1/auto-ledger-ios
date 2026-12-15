import XCTest
@testable import AutoLedgerHK

/// Round146：戶口重置／隱藏＋統計／預算 fuzz 回歸。
/// 修咗：(1) clampedMinor ±inf 回 0，極端匯率令外幣交易
/// 喺結餘／統計消失；(2) Double 總額逐筆夾 Int.max 量級，
/// 夾完先嚟退款次序依賴（doubleTotal／categoryTotals／
/// DailyExpenseTotals／預算拆分／每日總額）；(3) BudgetView
/// 每日可用截尾同 BudgetCalculator 四捨五入差一仙。
/// 另覆蓋重置邊界（午夜／月／年／閏年二月）、隱藏排除
/// 淨資產、未來交易唔入結餘、分類佔比加埋 100。
final class OvernightRound146AccountsStatsBudgetFuzzTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(
        _ year: Int, _ month: Int, _ day: Int,
        hour: Int = 12, minute: Int = 0, second: Int = 0
    ) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components) ?? .distantPast
    }

    private func txn(
        _ createdAt: Date,
        amountMinor: Int = 10000,
        direction: TransactionDirection = .expense,
        accountName: String = "現金",
        destinationAccount: String = "",
        category: ExpenseCategory = .dining
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: "測試商戶",
            category: category,
            fingerprint: "round146",
            source: .manual,
            status: .confirmed,
            accountName: accountName
        )
        transaction.destinationAccount = destinationAccount
        return transaction
    }

    private var savedExchangeRates: Any?
    private var savedDisplayCurrency: Any?

    override func setUp() {
        super.setUp()
        savedExchangeRates = UserDefaults.standard
            .object(forKey: "exchangeRates")
        savedDisplayCurrency = UserDefaults.standard
            .object(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        if let savedExchangeRates {
            UserDefaults.standard.set(
                savedExchangeRates, forKey: "exchangeRates")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "exchangeRates")
        }
        if let savedDisplayCurrency {
            UserDefaults.standard.set(
                savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "displayCurrency")
        }
        super.tearDown()
    }

    // MARK: clampedMinor ±inf 飽和唔係變 0

    func testClampedMinorInfinitySaturates() {
        XCTAssertEqual(
            FeatureStore.clampedMinor(.infinity),
            FeatureStore.maxConvertedMinor)
        XCTAssertEqual(
            FeatureStore.clampedMinor(-.infinity),
            -FeatureStore.maxConvertedMinor)
        XCTAssertEqual(FeatureStore.clampedMinor(.nan), 0)
        XCTAssertEqual(FeatureStore.clampedMinor(123.6), 124)
    }

    func testHugeExchangeRateDoesNotZeroForeignAmount() {
        // 手改／損壞匯率極大：USD 100 折港幣溢出 inf，
        // 以前 clampedMinor 回 0，成筆喺結餘／統計消失。
        FeatureStore.exchangeRates = ["USD": 1e308]
        XCTAssertEqual(
            FeatureStore.hkdEquivalent(
                amountMinor: 10000, currencyCode: "USD"),
            FeatureStore.maxConvertedMinor)
        XCTAssertEqual(
            FeatureStore.convertedMinor(
                amountMinor: -10000, currencyCode: "USD"),
            -FeatureStore.maxConvertedMinor)
    }

    // MARK: Double 總額唔逐筆夾（次序獨立）

    func testDoubleTotalOrderIndependentAtSaturation() {
        // 92,300 筆封頂額支出（每筆換算封頂 maxConvertedMinor）
        // 加一筆同額退款：真總額仍超 Int.max，兩種次序都應
        // 飽和 Int.max；逐筆夾嗰陣退款排尾會少成筆 cap。
        let cap = FeatureStore.maxConvertedMinor
        let day = date(2026, 12, 15)
        var expenses: [LedgerTransaction] = []
        expenses.reserveCapacity(92_300)
        for _ in 0..<92_300 {
            expenses.append(txn(day, amountMinor: cap))
        }
        let refund = txn(day, amountMinor: -cap)
        XCTAssertEqual(
            LedgerStats.total(expenses + [refund], direction: .expense),
            Int.max)
        XCTAssertEqual(
            LedgerStats.total([refund] + expenses, direction: .expense),
            Int.max)
        let dailyLast = DailyExpenseTotals.totalsByDay(
            transactions: expenses + [refund],
            month: day, calendar: calendar)
        let dailyFirst = DailyExpenseTotals.totalsByDay(
            transactions: [refund] + expenses,
            month: day, calendar: calendar)
        XCTAssertEqual(dailyLast[15], Int.max)
        XCTAssertEqual(dailyFirst[15], Int.max)
    }

    // MARK: 重置邊界／隱藏／未來交易

    func testResetBoundariesLeapFebruary() {
        let reference = date(2028, 2, 29)
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(date(2028, 2, 29, hour: 0), amountMinor: 2900,
                    accountName: "八達通"),
                txn(date(2028, 2, 28, hour: 23, minute: 59, second: 59),
                    amountMinor: 99900, accountName: "八達通")
            ],
            openingBalances: ["八達通": 10000],
            knownAccounts: [],
            referenceDate: reference,
            resetSchedules: ["八達通": "daily"],
            hiddenAccounts: [],
            calendar: calendar)
        XCTAssertEqual(
            balances.first { $0.name == "八達通" }?.balanceMinor, 7100)
        XCTAssertEqual(
            AccountBalanceCalculator.resetPeriodStart(
                schedule: "monthly", referenceDate: reference,
                calendar: calendar),
            date(2028, 2, 1, hour: 0))
    }

    func testHiddenExcludedFromNetAssetsAndFutureExcluded() {
        let reference = date(2026, 12, 15)
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(date(2026, 12, 20), amountMinor: 40000),
                txn(date(2026, 12, 10), amountMinor: 50000,
                    accountName: "信用卡")
            ],
            openingBalances: ["現金": 100000, "信用卡": -20000],
            knownAccounts: [],
            referenceDate: reference,
            resetSchedules: [:],
            hiddenAccounts: ["信用卡"],
            calendar: calendar)
        // 未來支出唔入結餘；隱藏信用卡唔入清單同淨資產。
        XCTAssertEqual(balances.map { $0.name }, ["現金"])
        XCTAssertEqual(balances.first?.balanceMinor, 100000)
    }

    func testTransferToHiddenDeductsSourceOnly() {
        let reference = date(2026, 12, 15)
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(date(2026, 12, 10), amountMinor: 30000,
                    direction: .transfer, accountName: "現金",
                    destinationAccount: "信用卡")
            ],
            openingBalances: ["現金": 100000, "信用卡": 0],
            knownAccounts: [],
            referenceDate: reference,
            resetSchedules: [:],
            hiddenAccounts: ["信用卡"],
            calendar: calendar)
        XCTAssertEqual(balances.map { $0.name }, ["現金"])
        XCTAssertEqual(balances.first?.balanceMinor, 70000)
    }

    // MARK: 預算日／週／月＋佔比

    func testBudgetLeapFebruaryAndOverspentDaily() {
        let leap = BudgetCalculator.calculate(
            monthlyBudgetMinor: 290000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2028, 2, 29), calendar: calendar)
        XCTAssertEqual(leap.daysInMonth, 29)
        XCTAssertEqual(leap.remainingDaysIncludingToday, 1)
        let over = BudgetCalculator.calculate(
            monthlyBudgetMinor: 10000, monthSpentMinor: 15000,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertTrue(over.isOverBudget)
        XCTAssertLessThan(over.dailyBudgetMinor, 0)
        // 剩 101 仙剩 2 日：四捨五入 51（BudgetView 每日可用
        // 同一把尺，唔再截尾 50）。
        let rounding = BudgetCalculator.calculate(
            monthlyBudgetMinor: 101, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 12, 30), calendar: calendar)
        XCTAssertEqual(rounding.dailyBudgetMinor, 51)
    }

    func testCategorySharePercentsSumTo100() {
        let thirds = LedgerStats.categorySharePercents(
            doubleTotals: [100, 100, 100], grandDoubleTotal: 300)
        XCTAssertEqual(thirds.reduce(0, +), 100)
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [150, -50], grandDoubleTotal: 100),
            [100, 0])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [5, 5], grandDoubleTotal: 0),
            [0, 0])
    }
}
