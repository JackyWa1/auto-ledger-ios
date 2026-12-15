import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round5（Part C 剩餘 P2 安全子集）回歸測試：
/// - C8 週預算跨月逐日攤分（分類預算卡只出今個月係 view 判斷，
///   冇 unit test，靠 code review）。
/// - C10 hideBalances 比例遮罩係 view 層，呢度驗底層 share 夾位。
/// - C11 標籤含逗號／分號 JSON 編碼、期初結餘溢出封頂、
///   部份匯率表 getter 補 fallback。
/// - C12 daily 每月等值 ×365÷12、directionRaw 大小寫正規化。
/// - C13 公式前置引號（空白／tab 後先係公式符號）匯入剝返、
///   CSV 最近30日係 30 個曆日。
/// - C14 商戶 share 負數總額夾 0...1。
final class OvernightRound5StatsBudgetBackupTests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedExchangeRates: Data?
    private var savedDisplayCurrency: String?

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
        savedExchangeRates =
            UserDefaults.standard.data(forKey: "exchangeRates")
        savedDisplayCurrency =
            UserDefaults.standard.string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        if let savedExchangeRates = savedExchangeRates {
            UserDefaults.standard.set(savedExchangeRates,
                                      forKey: "exchangeRates")
        } else {
            UserDefaults.standard.removeObject(forKey: "exchangeRates")
        }
        if let savedDisplayCurrency = savedDisplayCurrency {
            FeatureStore.displayCurrency = savedDisplayCurrency
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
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

    // MARK: - C8 週預算跨月攤分

    func testWeeklyBudgetSpreadsAcrossMonthBoundary() {
        // 2026-02-01 星期日，嗰週 1/26–2/1：6 日屬 1 月（31 日）、
        // 1 日屬 2 月（28 日）。以前成週用 2 月日數計 70000，
        // weekSpent 卻包埋 1 月日子，分子分母唔同月。
        let crossMonth = BudgetCalculator.calculate(
            monthlyBudgetMinor: 280000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 2, 1), calendar: calendar)
        XCTAssertEqual(crossMonth.weeklyBudgetMinor, 64194)
        // 週內同一月份：同舊公式（月預算 × 7 ÷ 本月日數）等值。
        let sameMonth = BudgetCalculator.calculate(
            monthlyBudgetMinor: 310000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(sameMonth.weeklyBudgetMinor, 70000)
    }

    // MARK: - C11 標籤編碼

    func testTagEncodingRoundTripsCommaAndSemicolon() {
        let tags = ["出差,公司", "屋企;超市", "普通"]
        let encoded = BackupHelper.encodeTags(tags)
        XCTAssertEqual(BackupHelper.decodeTags(encoded), tags)
        XCTAssertEqual(
            BackupHelper.decodeTags(encoded, legacySeparator: ";"), tags)
        // 舊格式照讀：備份逗號、CSV 分號。
        XCTAssertEqual(BackupHelper.decodeTags("屋企,超市"),
                       ["屋企", "超市"])
        XCTAssertEqual(
            BackupHelper.decodeTags("屋企;超市", legacySeparator: ";"),
            ["屋企", "超市"])
        XCTAssertEqual(BackupHelper.encodeTags([]), "")
        XCTAssertEqual(BackupHelper.decodeTags(""), [])
    }

    // Round104：importCSV 係 @MainActor，同 r22/r27 CI error 同類
    @MainActor
    func testCSVExportImportPreservesCommaSemicolonTags() throws {
        let transaction = LedgerTransaction(
            createdAt: date(2026, 12, 2), amountMinor: 12800,
            currencyCode: "HKD", direction: .expense, merchant: "惠康",
            category: .supermarket, fingerprint: "r5-tags-1",
            source: .manual, status: .confirmed, accountName: "現金",
            tags: BackupHelper.encodeTags(["出差,公司", "屋企;超市"]))
        let csv = CSVExporter.csvText(transactions: [transaction])
        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first.map { BackupHelper.decodeTags($0.tags) },
                       ["出差,公司", "屋企;超市"])
        XCTAssertEqual(rows.first.map { TagStore.tags(for: $0) },
                       ["出差,公司", "屋企;超市"])
    }

    // MARK: - C11 期初結餘溢出／部份匯率表

    func testOpeningBalancesOverflowClamped() {
        // 損壞備份：同一戶口兩個 alias key 各 Int.max，以前
        // balances() += 直接溢出 crash。
        let balances = AccountBalanceCalculator.balances(
            transactions: [],
            openingBalances: ["Cash": Int.max, "現金": Int.max],
            referenceDate: date(2026, 12, 15))
        XCTAssertEqual(balances.count, 1)
        XCTAssertEqual(balances.first?.balanceMinor,
                       FeatureStore.maxConvertedMinor)
        XCTAssertEqual(
            AccountBalanceCalculator.openingMinor(
                forAccount: "現金",
                openingBalances: ["Cash": Int.max, "現金": Int.max]),
            FeatureStore.maxConvertedMinor)
    }

    func testPartialStoredExchangeRatesMergeFallback() {
        FeatureStore.exchangeRates = ["JPY": 0.06]
        let rates = FeatureStore.exchangeRates
        XCTAssertEqual(rates["JPY"] ?? 0, 0.06, accuracy: 0.0001)
        // 缺嘅貨幣補 fallback，貨幣頁唔再顯示 0.0000。
        XCTAssertEqual(rates["USD"] ?? 0,
                       FeatureStore.fallbackExchangeRates["USD"] ?? -1,
                       accuracy: 0.0001)
        XCTAssertEqual(rates["KWD"] ?? 0,
                       FeatureStore.fallbackExchangeRates["KWD"] ?? -1,
                       accuracy: 0.0001)
    }

    // MARK: - C12 定期等值／方向正規化

    func testDailyMonthlyEquivalentUses365Over12() {
        var rule = RecurringRule(merchant: "日票", amountMinor: 1000)
        rule.frequencyRaw = "daily"
        // 1000 × 365 ÷ 12 = 30416.67 → 30417（以前 ×30 = 30000）。
        XCTAssertEqual(
            SubscriptionDueDate.monthlyEquivalentMinor(for: rule), 30417)
    }

    func testRecurringDirectionRawCaseInsensitive() {
        var expense = RecurringRule(merchant: "Netflix", amountMinor: 7800)
        expense.directionRaw = "Expense"
        var income = RecurringRule(merchant: "人工", amountMinor: 500000)
        income.directionRaw = " Income "
        XCTAssertTrue(expense.isExpenseRule)
        XCTAssertFalse(income.isExpenseRule)
        XCTAssertEqual(income.normalizedDirection, .income)
        // 以前 "Expense" 唔計入訂閱總額。
        XCTAssertEqual(
            SubscriptionDueDate.monthlyTotalMinor(rules: [expense, income]),
            7800)
    }

    // MARK: - C13 公式引號／最近30日

    @MainActor
    func testFormulaQuoteWithLeadingTabStrippedOnImport() throws {
        // 匯出防公式注入：商戶以 tab＋= 開頭，欄位變 "'\t=SUM…"，
        // 以前匯入淨睇第二個字元剝唔到引號。
        let csv = "日期,金額,商戶\n"
            + "2026-12-02,-128.00,\"'\t=SUM(A1:A2)\"\n"
            + "2026-12-03,-50.00,\"' =HYPERLINK(x)\""
        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        let merchants = Set(rows.map { $0.merchant })
        XCTAssertTrue(merchants.contains("=SUM(A1:A2)"),
                      "商戶名唔應該多個引號：\(merchants)")
        XCTAssertTrue(merchants.contains("=HYPERLINK(x)"),
                      "商戶名唔應該多個引號：\(merchants)")
    }

    func testLast30DaysIsCalendarDays() {
        // 今日 12/15 下晝：30 個曆日連今日由 11/16 零時起，
        // 11/16 朝早嘅交易要包（以前由而家時刻減 30 日會跌出）。
        let now = date(2026, 12, 15, hour: 15)
        func txn(_ fingerprint: String, _ createdAt: Date)
            -> LedgerTransaction {
            LedgerTransaction(
                createdAt: createdAt, amountMinor: 1000,
                currencyCode: "HKD", direction: .expense, merchant: "惠康",
                category: .supermarket, fingerprint: fingerprint,
                source: .manual, status: .confirmed, accountName: "現金")
        }
        let all = [
            txn("r5-30-in", date(2026, 11, 16, hour: 9)),
            txn("r5-30-out", date(2026, 11, 15, hour: 23)),
            txn("r5-30-today", date(2026, 12, 15, hour: 23))
        ]
        let filtered = CSVExporter.filtered(
            all, range: .last30Days, now: now,
            customStart: now, customEnd: now, calendar: calendar)
        XCTAssertEqual(Set(filtered.map { $0.fingerprint }),
                       ["r5-30-in", "r5-30-today"])
    }

    // MARK: - C14 商戶 share 夾位

    func testMerchantShareClampedWithNegativeTotals() {
        // 損壞數據：商戶 A 10000、商戶 B -5000，總額 5000，
        // 以前 A share = 200%、B = -100% 照出。
        func txn(_ merchant: String, _ amount: Int, _ fingerprint: String)
            -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 2), amountMinor: amount,
                currencyCode: "HKD", direction: .expense,
                merchant: merchant, category: .other,
                fingerprint: fingerprint, source: .manual,
                status: .confirmed, accountName: "現金")
        }
        let ranking = MerchantRankingCalculator.ranking(
            transactions: [txn("A", 10000, "r5-share-a"),
                           txn("B", -5000, "r5-share-b")],
            direction: .expense, limit: 10)
        for entry in ranking {
            XCTAssertGreaterThanOrEqual(entry.share, 0)
            XCTAssertLessThanOrEqual(entry.share, 1)
        }
        XCTAssertEqual(ranking.first?.share ?? -1, 1, accuracy: 0.0001)
    }
}
