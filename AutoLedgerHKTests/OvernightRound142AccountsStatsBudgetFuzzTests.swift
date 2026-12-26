import XCTest
@testable import AutoLedgerHK

/// Round142 fuzz：帳戶重置／隱藏＋統計／預算。
/// 修咗嘅 bug：
/// (1) defaultAccountName preferred 空白／別名原樣回傳，
///     新交易入空白戶口／picker 重複行；balanceMinor 查
///     空白戶口永遠 $0，同 balances 空白當現金對唔上。
/// (2) categorySharePercents Double 版 NaN 分類總額
///     Int(NaN) crash 統計頁；段高 inf 輸入成支柱歸零。
/// (3) BudgetCalculator 未飽和已花 NaN 令剩額／日預算
///     變 0、percent 出 nan%；inf 出 inf%。分類預算
///     變體格加總溢出 inf 同理。
/// (4) 預算頁按戶口拆分飽和 Int 逐筆加次序依賴、隱藏
///     結餘照出百分比／條長、剩額普通減法 overflow、
///     編輯預算文字 %.0f 食咗仙位。
/// (5) 戶口詳情改咗期初直接撳隱藏，期初改動靜靜唔見
///     （view 層，邏輯由 updatedOpeningBalances 覆蓋）。
final class OvernightRound142AccountsStatsBudgetFuzzTests:
    XCTestCase {

    private var savedCurrency: Any?
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        return calendar
    }

    override func setUp() {
        super.setUp()
        savedCurrency = UserDefaults.standard
            .object(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        if let savedCurrency {
            UserDefaults.standard.set(
                savedCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard
                .removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func date(
        _ year: Int, _ month: Int, _ day: Int
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
    }

    private func txn(
        amountMinor: Int, account: String = "現金",
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .confirmed,
        on day: Date? = nil
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: day ?? date(2026, 12, 15),
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: "m",
            category: .other, fingerprint: UUID().uuidString,
            source: .manual, status: status,
            accountName: account)
    }

    // MARK: - 隱藏／重置：預設戶口同指名查詢

    func testDefaultAccountNameBlankAndAliasPreferred() {
        // 空白 preferred 當現金，唔好回空白做預設戶口。
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: [], preferred: ""),
            "現金")
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: ["現金"], preferred: "  "),
            "八達通")
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: [], preferred: "\u{200B}"),
            "現金")
        // 別名寫法 canonical，唔同 preset 重複出兩行。
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: [], preferred: "Cash"),
            "現金")
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: ["現金"], preferred: "Cash"),
            "八達通")
        // 自訂戶口寫法保留。
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: [], preferred: "mox"),
            "mox")
    }

    func testBalanceMinorBlankAndAliasQueryMatchesCash() {
        let reference = date(2026, 12, 15)
        let txns = [
            txn(amountMinor: 10_000, account: "現金",
                on: date(2026, 12, 10)),
            // 重置周期之前嗰筆唔入結餘（舊交易保留）。
            txn(amountMinor: 30_000, account: "Cash",
                on: date(2026, 11, 30))
        ]
        func query(_ name: String) -> Int {
            AccountBalanceCalculator.balanceMinor(
                forAccount: name, transactions: txns,
                openingBalances: ["現金": 100_000],
                referenceDate: reference,
                resetSchedules: ["現金": "monthly"],
                calendar: calendar)
        }
        // 期初 100000 − 今月 10000 = 90000；空白／別名／
        // 正規名查出嚟要一樣，唔好空白永遠答 $0。
        XCTAssertEqual(query("現金"), 90_000)
        XCTAssertEqual(query("Cash"), 90_000)
        XCTAssertEqual(query(""), 90_000)
        XCTAssertEqual(query("  "), 90_000)
    }

    // MARK: - 統計：NaN／inf 唔 crash、唔出 NaN 比例

    func testCategorySharePercentsNonFinite() {
        // NaN 以前 Int(NaN) crash；而家當 0，其餘照計。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.nan, 50],
                grandDoubleTotal: 100),
            [0, 50])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.infinity, 50],
                grandDoubleTotal: 100),
            [100, 50])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [.nan, .nan],
                grandDoubleTotal: .nan),
            [0, 0])
    }

    func testSegmentHeightsNonFinite() {
        // inf 段／inf 柱總額以前成支柱歸零，比例明明計到。
        XCTAssertEqual(
            StatsChartMath.segmentHeights(
                doubleSegmentTotals: [.infinity, .infinity],
                barDoubleTotal: .infinity, barHeight: 100),
            [50, 50])
        XCTAssertEqual(
            StatsChartMath.segmentHeights(
                doubleSegmentTotals: [.nan, 100],
                barDoubleTotal: 100, barHeight: 100),
            [0, 100])
        XCTAssertEqual(
            StatsChartMath.segmentHeights(
                doubleSegmentTotals: [1e308, 1e308],
                barDoubleTotal: .infinity, barHeight: 80),
            [40, 40])
    }

    // MARK: - 預算：NaN／inf 已花

    func testBudgetCalculatorNonFiniteDoubleSpent() {
        let reference = date(2026, 12, 15)
        // NaN 跌返飽和 Int 已花，剩額／日預算／percent 有限。
        let nanResult = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100_000,
            monthSpentMinor: 50_000, weekSpentMinor: 10_000,
            todaySpentMinor: 1_000,
            referenceDate: reference, calendar: calendar,
            doubleMonthSpentMinor: .nan,
            doubleWeekSpentMinor: .nan,
            doubleTodaySpentMinor: .nan)
        XCTAssertEqual(nanResult.remainingMinor, 50_000)
        XCTAssertEqual(nanResult.effectiveDoubleMonthSpent, 50_000)
        XCTAssertTrue(nanResult.effectiveDoubleWeekSpent.isFinite)
        XCTAssertTrue(nanResult.effectiveDoubleTodaySpent.isFinite)
        XCTAssertFalse(nanResult.isOverBudget)

        // inf 夾有限：超支判斷照舊，percent 唔出 inf%。
        let infResult = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100_000,
            monthSpentMinor: Int.max, weekSpentMinor: 0,
            todaySpentMinor: 0,
            referenceDate: reference, calendar: calendar,
            doubleMonthSpentMinor: .infinity)
        XCTAssertTrue(infResult.isOverBudget)
        XCTAssertTrue(infResult.effectiveDoubleMonthSpent.isFinite)
        XCTAssertEqual(infResult.effectiveDoubleMonthSpent,
                       Double(Int.max))
    }

    func testCategoryBudgetStatusPercentFiniteOnOverflow() {
        // 變體格各自有限、加總溢出 inf：percent 以前出
        // inf%，而家有限，level 照舊超支。
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: [:],
            budgets: ["餐飲": 1_000],
            convert: { $0 },
            doubleTotalsByRaw: ["餐飲": 1e308, "Dining": 1e308])
        XCTAssertEqual(statuses.count, 1)
        XCTAssertEqual(statuses.first?.level, 2)
        XCTAssertEqual(statuses.first?.spentMinor, Int.max)
        XCTAssertTrue(statuses.first?.percent.isFinite ?? false)
    }

    // MARK: - 預算頁拆分同編輯文字

    func testBudgetAccountSplitsIdentityAndDoubleTotals() {
        let splits = BudgetAccountSplitCalculator.splits(
            transactions: [
                txn(amountMinor: 10_000, account: "Cash"),
                txn(amountMinor: 5_000, account: "現金"),
                txn(amountMinor: 3_000, account: "mox"),
                txn(amountMinor: 2_000, account: "Mox"),
                // 待確認／收入／轉賬唔入支出拆分。
                txn(amountMinor: 99_000, account: "銀行",
                    status: .pending),
                txn(amountMinor: 88_000, account: "銀行",
                    direction: .income),
                txn(amountMinor: 77_000, account: "銀行",
                    direction: .transfer)
            ])
        XCTAssertEqual(splits.map { $0.name }, ["現金", "mox"])
        XCTAssertEqual(splits.map { $0.total }, [15_000, 5_000])
        XCTAssertEqual(splits.map { $0.doubleTotal },
                       [15_000, 5_000])
    }

    func testRepeatedBudgetAccountsOnlyCacheWithinOneCalculation() {
        let first = txn(amountMinor: 100, account: "mox")
        let second = txn(amountMinor: 200, account: "Mox")
        let other = txn(amountMinor: 300, account: "mox")
        let rows = [first, second, other]
        let initial = BudgetAccountSplitCalculator.splits(transactions: rows)
        XCTAssertEqual(initial.map { $0.name }, ["mox"])
        XCTAssertEqual(initial.map { $0.total }, [600])
        first.accountName = "Cash"
        other.isTrashed = true
        let changed = BudgetAccountSplitCalculator.splits(transactions: rows)
        XCTAssertEqual(changed.map { $0.name }, ["Mox", "現金"])
        XCTAssertEqual(changed.map { $0.total }, [200, 100])
    }

    func testBudgetTextPreservesCents() {
        XCTAssertEqual(
            SheetSavePolicy.budgetText(minor: 800_050), "8000.50")
        XCTAssertEqual(
            SheetSavePolicy.budgetText(minor: 800_000), "8000")
        XCTAssertEqual(
            SheetSavePolicy.budgetText(minor: 1), "0.01")
        XCTAssertEqual(SheetSavePolicy.budgetText(minor: 0), "")
        XCTAssertEqual(SheetSavePolicy.budgetText(minor: -500), "")
        // 編輯欄冇改過撳儲存，預算唔可以靜靜變數。
        for minor in [1, 99, 100, 800_050, 123_456] {
            XCTAssertEqual(
                SheetSavePolicy.budgetMinor(
                    text: SheetSavePolicy.budgetText(minor: minor)),
                minor)
        }
    }

    func testPurchasePreviewUsesDisplayCurrencyAndConfirmedSpending() throws {
        func preview(_ price: String, _ currency: String) throws -> BudgetPurchasePreview {
            try XCTUnwrap(BudgetPurchasePreview.calculate(text: price, currency: currency,
                                                         budget: 800_000, spent: 590_000, days: 6))
        }
        let sample = try preview("600", "HKD")
        XCTAssertEqual(sample.price, 60_000)
        XCTAssertEqual(sample.remaining, 150_000)
        XCTAssertEqual(sample.perDay, 25_000)
        XCTAssertEqual(sample.overBudget, 0)
        XCTAssertEqual(try preview("２，２８０．００", "HKD").overBudget, 18_000)
        XCTAssertEqual(try preview("2.675", "HKD").price, 268)
        XCTAssertEqual(try preview("250", "JPY").price, 250)
        XCTAssertEqual(try preview("1.235", "KWD").price, 1235)
    }

    func testPurchasePreviewBudgetEdges() throws {
        func estimate(_ spent: Int, _ days: Int) throws -> BudgetPurchasePreview {
            try XCTUnwrap(BudgetPurchasePreview.calculate(
                text: "1", currency: "HKD", budget: 200, spent: spent, days: days))
        }
        XCTAssertEqual(try estimate(100, 1).remaining, 0)
        XCTAssertEqual(try estimate(100, 1).overBudget, 0)
        XCTAssertEqual(try estimate(250, 1).overBudget, 150)
        XCTAssertEqual(try estimate(250, 1).perDay, 0)
        XCTAssertEqual(try estimate(-1, 2).perDay, 51)
        XCTAssertEqual(try estimate(70, 1).perDay, 30)
    }

    func testPurchasePreviewRejectsInvalidInputsAndOverflow() {
        for price in ["", "0", "-80", "12.3.4", "US$99", "nan", "1e50", String(repeating: "7", count: 500)] {
            XCTAssertNil(BudgetPurchasePreview.calculate(text: price, currency: "HKD",
                                                         budget: 500, spent: 50, days: 3), price)
        }
        for (budget, spent, days) in [(0, 0, 3), (1, 0, 0), (5, 0, 32), (5, Int.min, 1), (1, Int.max, 3)] {
            XCTAssertNil(BudgetPurchasePreview.calculate(text: "100", currency: "HKD",
                                                         budget: budget, spent: spent, days: days))
        }
    }
}
