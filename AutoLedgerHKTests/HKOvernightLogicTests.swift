import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight partition B 邏輯測試（合成香港場景，唔含真實個人資料）。
///
/// 覆蓋：統計月界／閏年跨年、退款淨額、轉賬排除同雙邊結餘、分拆總和、
/// 訂閱間隔（月／週／日／年）同雷達、信用卡還款跨月截數、預算跨年週、
/// Ching CSV 重複／外幣、月結單 CSV、備份還原 roundtrip 同舊格式、
/// 重置、許願區解碼。現有 FullFeatureLogicTests 已覆蓋嘅唔重複。
///
/// 會掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class HKOvernightLogicTests: XCTestCase {

    // MARK: - Fixture

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2 // 星期一
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12, minute: Int = 0, second: Int = 0) -> Date {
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
        merchant: String = "惠康",
        amountMinor: Int = 12800,
        currencyCode: String = "HKD",
        direction: TransactionDirection = .expense,
        category: ExpenseCategory = .supermarket,
        status: TransactionStatus = .confirmed,
        accountName: String = "信用卡",
        fingerprint: String = UUID().uuidString,
        destinationAccount: String = "",
        hkdMinor: Int = 0,
        customCategoryName: String = "",
        cardLast4: String? = nil,
        trashed: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: merchant,
            category: category,
            cardLast4: cardLast4,
            fingerprint: fingerprint,
            source: .manual,
            status: status,
            accountName: accountName
        )
        transaction.destinationAccount = destinationAccount
        transaction.hkdMinor = hkdMinor
        transaction.customCategoryName = customCategoryName
        if trashed { transaction.isTrashed = true }
        return transaction
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "hideBalances", "customCategories",
        "recurringRules", "cardRules", "openingBalances", "savingsGoals",
        "ledgerNames", "currentLedger", "monthlyBudgetHKD", "exchangeRates",
        "customAccounts", "cardAccountMap", "cardRepaymentPaidCycles",
        "cardRepaymentRemindDays"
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
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.openingBalances = [:]
        FeatureStore.savingsGoals = []
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
        UserDefaults.standard.removeObject(forKey: "cardRepaymentPaidCycles")
        UserDefaults.standard.removeObject(forKey: "cardRepaymentRemindDays")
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

    private func jsonObject(_ text: String) -> [String: Any] {
        let data = Data(text.utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    // MARK: - 統計：月界、退款、轉賬排除、垃圾桶

    func testStatsMonthBoundaryRefundNettingAndTransferExcluded() {
        // 12 月：超市支出 $128、退款入賬 $128（淨額 0，但支出／收入分開計）、
        // 八達通增值轉賬 $100、待確認同垃圾桶唔計；1 月 1 號唔入 12 月。
        let december = [
            txn(date(2026, 12, 1), amountMinor: 12800, fingerprint: "dec-expense"),
            txn(date(2026, 12, 20), amountMinor: 12800, direction: .income,
                fingerprint: "dec-refund"),
            txn(date(2026, 12, 31), merchant: "八達通", amountMinor: 10000,
                direction: .transfer, category: .transport,
                accountName: "銀行", fingerprint: "dec-topup",
                destinationAccount: "八達通"),
            txn(date(2026, 12, 15), amountMinor: 99000, status: .pending,
                fingerprint: "dec-pending"),
            txn(date(2026, 12, 15), amountMinor: 88000, fingerprint: "dec-trashed",
                trashed: true),
            txn(date(2027, 1, 1), amountMinor: 5000, fingerprint: "jan-expense"),
            txn(date(2026, 11, 30), amountMinor: 7000, fingerprint: "nov-expense")
        ]
        let month = LedgerFormat.month(byAdding: 0, to: date(2026, 12, 15))
        let confirmed = LedgerStats.confirmed(december, in: month)
        XCTAssertEqual(confirmed.count, 3)
        XCTAssertEqual(LedgerStats.total(confirmed, direction: .expense), 12800)
        XCTAssertEqual(LedgerStats.total(confirmed, direction: .income), 12800)
        XCTAssertEqual(LedgerStats.total(confirmed, direction: .transfer), 10000)
        // 退款淨額：收入 − 支出 = 0；轉賬唔入淨額。
        let net = LedgerStats.total(confirmed, direction: .income)
            - LedgerStats.total(confirmed, direction: .expense)
        XCTAssertEqual(net, 0)
        // 分類總和等於支出總額。
        let categorySum = LedgerStats.categoryTotals(confirmed, direction: .expense)
            .reduce(0) { $0 + $1.total }
        XCTAssertEqual(categorySum, 12800)
        // 直接傳未過濾清單入 total，垃圾桶都唔可以計（預算提醒 fetch 全部嗰種 caller）。
        XCTAssertEqual(LedgerStats.total(december, direction: .expense),
                       12800 + 99000 + 5000 + 7000)
    }

    func testLedgerFormatLeapAndYearRollover() {
        // 跨年加一個月：2026 年 12 月 → 2027 年 1 月。
        let january = LedgerFormat.month(byAdding: 1, to: date(2026, 12, 15))
        XCTAssertEqual(LedgerFormat.monthKey(january), "2027-01")
        let december = LedgerFormat.month(byAdding: -1, to: date(2027, 1, 15))
        XCTAssertEqual(LedgerFormat.monthKey(december), "2026-12")
        XCTAssertEqual(LedgerFormat.monthsBetween(date(2026, 12, 15), date(2027, 1, 15)), 1)
        XCTAssertEqual(LedgerFormat.monthsBetween(date(2027, 1, 15), date(2026, 12, 15)), -1)
        XCTAssertEqual(LedgerFormat.monthsBetween(date(2024, 2, 29), date(2025, 2, 28)), 12)
        // 閏年 2 月 29 號屬於 2 月，唔屬於 3 月。
        XCTAssertTrue(LedgerFormat.isSameMonth(date(2024, 2, 29), as: date(2024, 2, 1)))
        XCTAssertFalse(LedgerFormat.isSameMonth(date(2024, 2, 29), as: date(2024, 3, 1)))
    }

    func testTrendDayBucketsMonthBoundarySeconds() {
        // 參考日 2027-01-01，30 日窗由 2026-12-03 起。
        let entries = [
            TrendCalculator.Entry(date: date(2026, 12, 2, hour: 23, minute: 59), minor: 100),
            TrendCalculator.Entry(date: date(2026, 12, 3, hour: 0, minute: 0), minor: 200),
            TrendCalculator.Entry(date: date(2026, 12, 31, hour: 23, minute: 59, second: 59), minor: 300),
            TrendCalculator.Entry(date: date(2027, 1, 1, hour: 0, minute: 0), minor: 400),
            TrendCalculator.Entry(date: date(2027, 1, 1, hour: 23, minute: 59), minor: 500),
            TrendCalculator.Entry(date: date(2027, 1, 2, hour: 0, minute: 0), minor: 600)
        ]
        let buckets = TrendCalculator.buckets(
            entries: entries, granularity: .day,
            referenceDate: date(2027, 1, 1), calendar: calendar)
        XCTAssertEqual(buckets.count, 30)
        XCTAssertEqual(buckets[0].totalMinor, 200)
        XCTAssertEqual(buckets[28].totalMinor, 300)
        XCTAssertEqual(buckets[29].totalMinor, 900)
        XCTAssertEqual(TrendCalculator.summary(of: buckets).totalMinor, 1400)
    }

    func testTrendMonthBucketsLeapFebruary() {
        // 參考 2028-03-15，12 個月窗 2027-04 至 2028-03；2 月 29 號入 2 月 bucket。
        let entries = [
            TrendCalculator.Entry(date: date(2027, 3, 31), minor: 999),
            TrendCalculator.Entry(date: date(2027, 4, 1), minor: 400),
            TrendCalculator.Entry(date: date(2028, 2, 29), minor: 2900),
            TrendCalculator.Entry(date: date(2028, 3, 1), minor: 3100),
            TrendCalculator.Entry(date: date(2028, 3, 31), minor: 100)
        ]
        let buckets = TrendCalculator.buckets(
            entries: entries, granularity: .month,
            referenceDate: date(2028, 3, 15), calendar: calendar)
        XCTAssertEqual(buckets[0].totalMinor, 400)
        XCTAssertEqual(buckets[10].totalMinor, 2900)
        XCTAssertEqual(buckets[11].totalMinor, 3200)
        XCTAssertEqual(TrendCalculator.summary(of: buckets).totalMinor, 6500)
    }

    func testDailyTotalsMidnightBoundaryAndRefundNet() {
        let transactions = [
            txn(date(2026, 12, 31, hour: 23, minute: 59), amountMinor: 1000, fingerprint: "nye"),
            txn(date(2027, 1, 1, hour: 0, minute: 1), amountMinor: 2000, fingerprint: "nyd-exp"),
            txn(date(2027, 1, 1, hour: 9), amountMinor: 5000, direction: .income,
                fingerprint: "nyd-refund"),
            txn(date(2027, 1, 1, hour: 10), merchant: "八達通", amountMinor: 3000,
                direction: .transfer, category: .transport, accountName: "銀行",
                fingerprint: "nyd-topup", destinationAccount: "八達通")
        ]
        let totals = DailyTotals.totals(for: transactions, calendar: calendar)
        XCTAssertEqual(totals.count, 2)
        XCTAssertEqual(totals.first?.expenseMinor, 2000)
        XCTAssertEqual(totals.first?.incomeMinor, 5000)
        XCTAssertEqual(totals.first?.transferMinor, 3000)
        XCTAssertEqual(totals.first?.netMinor, 3000) // 轉賬唔入淨額
        XCTAssertEqual(totals.last?.netMinor, -1000)
    }

    func testMerchantRankingRefundNotNettedAndTrimMerges() {
        let transactions = [
            txn(date(2026, 12, 1), merchant: "惠康", amountMinor: 10000, fingerprint: "a"),
            txn(date(2026, 12, 2), merchant: "惠康 ", amountMinor: 5000, fingerprint: "b"),
            txn(date(2026, 12, 3), merchant: "百佳", amountMinor: 12000, fingerprint: "c"),
            txn(date(2026, 12, 4), merchant: "惠康", amountMinor: 15000,
                direction: .income, fingerprint: "refund")
        ]
        let ranking = MerchantRankingCalculator.ranking(transactions: transactions)
        XCTAssertEqual(ranking.count, 2)
        XCTAssertEqual(ranking.first?.merchant, "惠康")
        XCTAssertEqual(ranking.first?.totalMinor, 15000) // 支出排名係總額，退款唔扣
        XCTAssertEqual(ranking.first?.count, 2)
        XCTAssertEqual(ranking.first?.share ?? 0, 15000.0 / 27000.0, accuracy: 0.0001)
    }

    func testWeeklySavingsCrossYearWeek() {
        // 2027-01-01 星期五；今週由 2026-12-28 星期一起，上週 12-21 至 12-27。
        let transactions = [
            txn(date(2026, 12, 27), amountMinor: 10000, category: .dining, fingerprint: "last-week"),
            txn(date(2026, 12, 28), amountMinor: 20000, category: .dining, fingerprint: "monday"),
            txn(date(2026, 12, 31), merchant: "Netflix", amountMinor: 30000,
                category: .subscription, fingerprint: "nye-sub"),
            txn(date(2027, 1, 1), merchant: "Netflix", amountMinor: 40000,
                category: .subscription, fingerprint: "nyd-sub"),
            txn(date(2027, 1, 2), amountMinor: 80000, category: .dining, fingerprint: "future"),
            txn(date(2027, 1, 1), amountMinor: 99000, status: .pending, fingerprint: "pending"),
            txn(date(2027, 1, 1), amountMinor: 88000, fingerprint: "trashed", trashed: true)
        ]
        let summary = WeeklySavingsCalculator.summary(
            transactions: transactions, referenceDate: date(2027, 1, 1), calendar: calendar)
        XCTAssertEqual(summary.thisWeekExpenseMinor, 90000)
        XCTAssertEqual(summary.lastWeekExpenseMinor, 10000)
        XCTAssertEqual(summary.topCategoryName, "訂閱")
        XCTAssertEqual(summary.topCategoryMinor, 70000)
        XCTAssertEqual(summary.subscriptionMonthMinor, 40000) // 只計 1 月
        XCTAssertEqual(summary.subscriptionMonthCount, 1)
        XCTAssertEqual(summary.monthExpenseMinor, 120000) // 1 月全部（含未來日子嗰筆）
        XCTAssertEqual(summary.weekChangeRatio ?? 0, 8.0, accuracy: 0.0001)
    }

    func testBudgetCrossYearWeekCountsDecemberDays() {
        // 預算 $3,100；參考 2027-01-01：12 月 31 號支出入今週唔入今月。
        UserDefaults.standard.set(3100.0, forKey: "monthlyBudgetHKD")
        let transactions = [
            txn(date(2026, 12, 27), amountMinor: 40000, fingerprint: "prev-week"),
            txn(date(2026, 12, 31), amountMinor: 10000, fingerprint: "nye"),
            txn(date(2027, 1, 1), amountMinor: 20000, fingerprint: "nyd"),
            txn(date(2027, 1, 31), amountMinor: 80000, fingerprint: "jan-future")
        ]
        let result = BudgetCalculator.calculate(
            transactions: transactions, referenceDate: date(2027, 1, 1), calendar: calendar)
        XCTAssertEqual(result.monthSpentMinor, 100000)
        XCTAssertEqual(result.weekSpentMinor, 30000)
        XCTAssertEqual(result.todaySpentMinor, 20000)
        XCTAssertEqual(result.daysInMonth, 31)
        XCTAssertEqual(result.remainingDaysIncludingToday, 31)
        XCTAssertEqual(result.weeklyBudgetMinor, 70000)
        XCTAssertEqual(result.dailyBudgetMinor, 6774)
    }

    // MARK: - 戶口結餘 / 轉賬雙邊

    func testAccountBalancesTransferDoubleSidedViaAISummary() {
        FeatureStore.openingBalances = ["銀行": 100000, "八達通": 5000]
        let transactions = [
            txn(date(2026, 12, 1), merchant: "公司", amountMinor: 3000000,
                direction: .income, category: .salary, accountName: "銀行", fingerprint: "salary"),
            txn(date(2026, 12, 2), amountMinor: 12800, fingerprint: "card-expense"),
            txn(date(2026, 12, 3), merchant: "八達通", amountMinor: 10000,
                direction: .transfer, category: .transport, accountName: "銀行",
                fingerprint: "topup", destinationAccount: "八達通"),
            txn(date(2026, 12, 4), merchant: "信用卡還款", amountMinor: 12800,
                direction: .transfer, category: .other, accountName: "銀行",
                fingerprint: "repayment", destinationAccount: "信用卡"),
            txn(date(2026, 12, 5), amountMinor: 2800, direction: .income,
                fingerprint: "card-refund"),
            txn(date(2026, 12, 6), amountMinor: 5000, accountName: "現金", fingerprint: "cash"),
            txn(date(2026, 12, 7), amountMinor: 99900, status: .pending,
                accountName: "銀行", fingerprint: "pending"),
            txn(date(2026, 12, 8), amountMinor: 88800, accountName: "銀行",
                fingerprint: "trashed", trashed: true),
            txn(date(2026, 12, 9), amountMinor: 77700, direction: .transfer,
                category: .other, accountName: "銀行", fingerprint: "no-destination")
        ]
        let summary = jsonObject(LocalAIAnswer.aiSummaryJSON(transactions: transactions))
        let balances = summary["accountBalances"] as? [String: Int] ?? [:]
        XCTAssertEqual(balances["銀行"], 3077200)
        XCTAssertEqual(balances["八達通"], 15000)
        XCTAssertEqual(balances["信用卡"], 2800)
        XCTAssertEqual(balances["現金"], -5000)
        // 轉賬雙邊抵銷：總和 = 期初 + 收入 − 支出。
        XCTAssertEqual(balances.values.reduce(0, +), 3090000)
    }

    func testLocalAINetAssetsIgnoresTransferPendingAndTrash() {
        FeatureStore.openingBalances = ["銀行": 100000]
        let transactions = [
            txn(date(2026, 12, 1), amountMinor: 300000, direction: .income,
                category: .salary, accountName: "銀行", fingerprint: "salary"),
            txn(date(2026, 12, 2), amountMinor: 50000, accountName: "銀行", fingerprint: "expense"),
            txn(date(2026, 12, 3), merchant: "八達通", amountMinor: 10000,
                direction: .transfer, category: .transport, accountName: "銀行",
                fingerprint: "topup", destinationAccount: "八達通"),
            txn(date(2026, 12, 4), amountMinor: 99900, accountName: "銀行",
                fingerprint: "trashed", trashed: true),
            txn(date(2026, 12, 5), amountMinor: 88800, direction: .income,
                status: .pending, accountName: "銀行", fingerprint: "pending")
        ]
        let answer = LocalAIAnswer.answer(question: "淨資產有幾多？", transactions: transactions)
        XCTAssertTrue(answer.contains("HKD 3,500.00"), "實際：\(answer)")
    }

    func testExchangeConversionHkdMinorPriorityAndDisplayCurrency() {
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 1000, currencyCode: "USD"), 7800)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "JPY"), 52000)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 5000, currencyCode: "CNY"), 5400)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 1000, currencyCode: "AUD"), 1000)
        // 匯入原檔港幣金額優先，唔用匯率重算。
        let imported = txn(date(2026, 12, 1), amountMinor: 1000, currencyCode: "USD",
                           fingerprint: "imported", hkdMinor: 9999)
        XCTAssertEqual(FeatureStore.convertedMinor(for: imported), 9999)
        // 顯示貨幣 USD / JPY。
        FeatureStore.displayCurrency = "USD"
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 7800, currencyCode: "HKD"), 1000)
        FeatureStore.displayCurrency = "JPY"
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 5200, currencyCode: "HKD"), 1000)
        FeatureStore.displayCurrency = "HKD"
    }

    func testCashbackByLast4AccountMapAndDirection() {
        FeatureStore.cardRules = [
            CardRule(name: "Mox信用卡", statementDay: 10, dueDay: 21,
                     cashbackPercent: 1.5, last4: "1234"),
            CardRule(name: "信用卡", statementDay: 1, dueDay: 21, cashbackPercent: 2)
        ]
        FeatureStore.cardAccountMap = ["9999": "Mox信用卡"]
        let byLast4 = txn(date(2026, 12, 1), amountMinor: 12800, accountName: "銀行",
                          fingerprint: "a", cardLast4: "1234")
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: byLast4), 192)
        let byMap = txn(date(2026, 12, 1), amountMinor: 12800, accountName: "銀行",
                        fingerprint: "b", cardLast4: "9999")
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: byMap), 192)
        let byAccount = txn(date(2026, 12, 1), amountMinor: 10000, fingerprint: "c")
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: byAccount), 200)
        let refund = txn(date(2026, 12, 1), amountMinor: 12800, direction: .income,
                         accountName: "銀行", fingerprint: "d", cardLast4: "1234")
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: refund), 0)
        let cash = txn(date(2026, 12, 1), amountMinor: 12800, accountName: "現金",
                       fingerprint: "e")
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: cash), 0)
    }

    // MARK: - 分拆

    func testSplitSumsNegativeAndOverflowGuards() {
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: -100, count: 3), [-34, -33, -33])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: -100, count: 3).reduce(0, +), -100)
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: -1, count: 2), [-1, 0])
        // AA 三人分 $100：每份加埋等於總額，唔會唔見一仙。
        let shares = SplitCalculator.equalSplit(totalMinor: 10000, count: 3)
        XCTAssertEqual(shares.reduce(0, +), 10000)
        XCTAssertEqual(shares, [3334, 3333, 3333])
        // 貼上 inf／超長數字唔可以 crash，要回 nil。
        XCTAssertNil(SplitCalculator.parseAmountMinor("inf", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("nan", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("99999999999999999999999", currencyCode: "HKD"))
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1e3", currencyCode: "HKD"), 100000)
    }

    // MARK: - 信用卡還款跨月 / 閏年

    func testRepaymentStatementDay31LeapFebruary() {
        // 截數 31、還款 15；2028-03-10 參考：今期截數 2028-02-29（夾月尾），
        // 窗口 2028-02-01 至 02-29。
        let rule = CardRule(name: "測試卡", statementDay: 31, dueDay: 15)
        let transactions = [
            txn(date(2028, 1, 31), amountMinor: 1000, accountName: "測試卡", fingerprint: "jan31"),
            txn(date(2028, 2, 1), amountMinor: 2000, accountName: "測試卡", fingerprint: "feb1"),
            txn(date(2028, 2, 29, hour: 23), amountMinor: 4000, accountName: "測試卡", fingerprint: "feb29"),
            txn(date(2028, 3, 1), amountMinor: 8000, accountName: "測試卡", fingerprint: "mar1")
        ]
        XCTAssertEqual(
            CardRepaymentHelper.statementDateForDueDate(
                rule: rule, dueDate: date(2028, 3, 15), calendar: calendar),
            calendar.startOfDay(for: date(2028, 2, 29)))
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(
                rule: rule, transactions: transactions,
                reference: date(2028, 3, 10), calendar: calendar),
            6000)
    }

    func testRepaymentDueDay31FebruaryAndCrossMonthOverdue() {
        let rule = CardRule(name: "月尾卡", statementDay: 10, dueDay: 31)
        // 2 月冇 31 號，還款日夾到 2 月 28 號（2027 非閏年）。
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: rule, reference: date(2027, 2, 10), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        // 3 月 1 號未還：繼續顯示已逾期嘅 2 月 28 號，唔好跳去 3 月 31 號。
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: rule, reference: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        XCTAssertEqual(
            CardRepaymentHelper.daysUntilDue(
                for: rule, reference: date(2027, 3, 1), calendar: calendar),
            -1)
        // 標記已還之後先跳去 3 月 31 號。
        CardRepaymentHelper.markPaid(rule: rule, dueDate: date(2027, 2, 28), calendar: calendar)
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: rule, reference: date(2027, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 3, 31)))
    }

    func testRepaymentBalanceForeignCurrency() {
        // 截數 10、還款 21；2026-12-12 窗口 11-11 至 12-10。
        // JPY 用原檔港幣金額，USD 用匯率換算。
        let rule = CardRule(name: "Mox信用卡", statementDay: 10, dueDay: 21)
        let transactions = [
            txn(date(2026, 12, 5), merchant: "東京戲院", amountMinor: 10000,
                currencyCode: "JPY", category: .entertainment,
                accountName: "Mox信用卡", fingerprint: "jpy", hkdMinor: 52300),
            txn(date(2026, 12, 6), merchant: "Amazon", amountMinor: 1000,
                currencyCode: "USD", category: .shopping,
                accountName: "Mox信用卡", fingerprint: "usd")
        ]
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(
                rule: rule, transactions: transactions,
                reference: date(2026, 12, 12), calendar: calendar),
            52300 + 7800)
    }

    // MARK: - 訂閱間隔 / 每月等值 / 到期日

    func testSubscriptionMonthlyEquivalentAllFrequencies() {
        func rule(_ merchant: String, _ amount: Int, _ frequency: String,
                  enabled: Bool = true, direction: String = "expense") -> RecurringRule {
            var rule = RecurringRule(merchant: merchant, amountMinor: amount)
            rule.frequencyRaw = frequency
            rule.enabled = enabled
            rule.directionRaw = direction
            return rule
        }
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(
            for: rule("年費保險", 120000, "yearly")), 10000)
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(
            for: rule("週票", 7000, "weekly")), 30333)
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(
            for: rule("日票", 1000, "daily")), 30000)
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(
            for: rule("Netflix", 7800, "monthly")), 7800)
        let rules = [
            rule("年費保險", 120000, "yearly"),
            rule("Netflix", 7800, "monthly"),
            rule("週票", 7000, "weekly"),
            rule("已停用", 99900, "yearly", enabled: false),
            rule("收入規則", 50000, "monthly", direction: "income")
        ]
        XCTAssertEqual(SubscriptionDueDate.monthlyTotalMinor(rules: rules),
                       10000 + 7800 + 30333)
    }

    func testLocalAISubscriptionYearlyNotCountedAsMonthly() {
        var yearly = RecurringRule(merchant: "年費保險", amountMinor: 120000)
        yearly.frequencyRaw = "yearly"
        var weekly = RecurringRule(merchant: "週票", amountMinor: 7000)
        weekly.frequencyRaw = "weekly"
        FeatureStore.recurringRules = [
            yearly,
            RecurringRule(merchant: "Netflix", amountMinor: 7800),
            weekly
        ]
        let answer = LocalAIAnswer.answer(question: "訂閱每月幾多錢？", transactions: [])
        XCTAssertTrue(answer.contains("HKD 481.33"), "實際：\(answer)")
    }

    func testSubscriptionNextDueDateAnchorDayPreserved() {
        // 月訂閱 1 月 31 號到期：2 月夾到月尾（閏年 29），3 月返去 31。
        var monthly = RecurringRule(merchant: "月尾訂閱", amountMinor: 10000, dayOfMonth: 28)
        monthly.frequencyRaw = "monthly"
        monthly.nextDate = date(2028, 1, 31)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: monthly, from: date(2028, 1, 31), calendar: calendar),
            calendar.startOfDay(for: date(2028, 1, 31)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: monthly, from: date(2028, 2, 1), calendar: calendar),
            calendar.startOfDay(for: date(2028, 2, 29)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: monthly, from: date(2028, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2028, 3, 31)))
        // 年訂閱 2 月 29 號：非閏年 2 月 28，下個閏年返去 29。
        var yearly = RecurringRule(merchant: "閏日年費", amountMinor: 120000)
        yearly.frequencyRaw = "yearly"
        yearly.nextDate = date(2028, 2, 29)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: yearly, from: date(2029, 2, 1), calendar: calendar),
            calendar.startOfDay(for: date(2029, 2, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: yearly, from: date(2031, 3, 1), calendar: calendar),
            calendar.startOfDay(for: date(2032, 2, 29)))
        // 週訂閱過期多週：向前滾到下一個未來日子。
        var weekly = RecurringRule(merchant: "週票", amountMinor: 7000)
        weekly.frequencyRaw = "weekly"
        weekly.nextDate = date(2026, 12, 1)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: weekly, from: date(2026, 12, 20), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 22)))
        // 冇 nextDate 嘅月規則 dayOfMonth 夾 28。
        var noDate = RecurringRule(merchant: "舊規則", amountMinor: 5000, dayOfMonth: 31)
        noDate.frequencyRaw = "monthly"
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 1, 10), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 28)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 1, 29), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
    }

    func testSubscriptionRadarHKUtilityAndFebruaryShortMonth() {
        // 中電每月同額：已知商戶 + 規律三筆，肯定係訂閱式賬單。
        let utility = [
            txn(date(2026, 10, 15), merchant: "中電", amountMinor: 35000,
                category: .home, accountName: "銀行", fingerprint: "clp-10"),
            txn(date(2026, 11, 15), merchant: "中電", amountMinor: 35000,
                category: .home, accountName: "銀行", fingerprint: "clp-11"),
            txn(date(2026, 12, 15), merchant: "中電", amountMinor: 35000,
                category: .home, accountName: "銀行", fingerprint: "clp-12")
        ]
        let utilityFound = SubscriptionRadar.detect(transactions: utility, calendar: calendar)
        XCTAssertEqual(utilityFound.count, 1)
        XCTAssertEqual(utilityFound.first?.confidence, .certain)

        // 月尾訂閱遇上 2 月短月：1/31 → 2/28 → 3/31 仍然串到鏈。
        let monthEnd = [
            txn(date(2027, 1, 31), merchant: "Netflix", amountMinor: 7800,
                category: .subscription, fingerprint: "n-jan"),
            txn(date(2027, 2, 28), merchant: "Netflix", amountMinor: 7800,
                category: .subscription, fingerprint: "n-feb"),
            txn(date(2027, 3, 31), merchant: "Netflix", amountMinor: 7800,
                category: .subscription, fingerprint: "n-mar")
        ]
        let monthEndFound = SubscriptionRadar.detect(transactions: monthEnd, calendar: calendar)
        XCTAssertEqual(monthEndFound.count, 1)
        XCTAssertEqual(monthEndFound.first?.count, 3)
        XCTAssertEqual(monthEndFound.first?.confidence, .certain)
    }

    func testSubscriptionRadarPriceJumpAndForeignCurrency() {
        // 加價超過 10% 斷鏈：候選停喺加價前嗰兩筆（已知行為，唔會誤報新價）。
        let jumped = [
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 7800,
                category: .subscription, fingerprint: "j-oct"),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 7800,
                category: .subscription, fingerprint: "j-nov"),
            txn(date(2026, 12, 15), merchant: "Netflix", amountMinor: 10000,
                category: .subscription, fingerprint: "j-dec")
        ]
        let jumpedFound = SubscriptionRadar.detect(transactions: jumped, calendar: calendar)
        XCTAssertEqual(jumpedFound.count, 1)
        XCTAssertEqual(jumpedFound.first?.count, 2)
        XCTAssertEqual(jumpedFound.first?.amountMinor, 7800)

        // 外幣訂閱用原檔港幣金額計分，候選保留原幣金額。
        let foreign = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 999,
                currencyCode: "USD", category: .subscription,
                fingerprint: "f-sep", hkdMinor: 7800),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 999,
                currencyCode: "USD", category: .subscription,
                fingerprint: "f-oct", hkdMinor: 7850),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 999,
                currencyCode: "USD", category: .subscription,
                fingerprint: "f-nov", hkdMinor: 7900)
        ]
        let foreignFound = SubscriptionRadar.detect(transactions: foreign, calendar: calendar)
        XCTAssertEqual(foreignFound.count, 1)
        XCTAssertEqual(foreignFound.first?.currencyCode, "USD")
        XCTAssertEqual(foreignFound.first?.amountMinor, 999)
        XCTAssertEqual(foreignFound.first?.count, 3)
    }

    func testSubscriptionKnownMerchantWordBoundary() {
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("Apple"))
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("APPLE.COM/BILL"))
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("Now E"))
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("中電控股"))
        XCTAssertFalse(SubscriptionRadar.isKnownMerchant("Pineapple Bakery"))
        XCTAssertFalse(SubscriptionRadar.isKnownMerchant("Now Entertainment"))
        XCTAssertFalse(SubscriptionRadar.isKnownMerchant("茶餐廳"))
    }

    func testSubscriptionCatalogFilterAndDraft() {
        XCTAssertEqual(
            HKSubscriptionCatalog.filtered(searchText: "netflix", category: nil).map { $0.name },
            ["Netflix"])
        XCTAssertEqual(
            HKSubscriptionCatalog.filtered(searchText: "電力", category: .utilities).count, 2)
        XCTAssertEqual(
            HKSubscriptionCatalog.filtered(searchText: "", category: .transport).count, 5)
        XCTAssertTrue(
            HKSubscriptionCatalog.filtered(searchText: "不存在xyz", category: nil).isEmpty)

        // 目錄填入：家居賬單金額自填、分類家居水電、戶口銀行。
        let utility = HKSubscriptionCatalog.entries.first { $0.name == "中電" }
        XCTAssertNotNil(utility)
        if let utility = utility, let plan = utility.plans.first {
            let draft = SubscriptionRuleDraft(catalogEntry: utility, plan: plan)
            XCTAssertEqual(draft.amountText, "")
            XCTAssertEqual(draft.categoryName, "家居水電")
            XCTAssertEqual(draft.accountName, "銀行")
            XCTAssertFalse(draft.isValid)
        }
        // 草稿金額防溢出；JPY 冇小數；日子夾 28。
        var draft = SubscriptionRuleDraft(name: "測試訂閱", amountText: "inf")
        XCTAssertNil(draft.amountMinor)
        XCTAssertFalse(draft.isValid)
        draft.amountText = "999999999999999999999"
        XCTAssertNil(draft.amountMinor)
        draft.amountText = "1200"
        draft.currencyCode = "JPY"
        XCTAssertEqual(draft.amountMinor, 1200)
        draft.nextDate = date(2027, 1, 31)
        XCTAssertEqual(draft.makeRule(calendar: calendar)?.dayOfMonth, 28)
    }

    @MainActor
    func testRecurringGeneratorMonthlyRespectsNextDate() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let now = Date()
        var future = RecurringRule(merchant: "下月訂閱", amountMinor: 7800, dayOfMonth: 1)
        future.frequencyRaw = "monthly"
        future.nextDate = Calendar.current.date(byAdding: .day, value: 20, to: now)
        var due = RecurringRule(merchant: "到期訂閱", amountMinor: 9800, dayOfMonth: 1)
        due.frequencyRaw = "monthly"
        due.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        var disabled = RecurringRule(merchant: "停用訂閱", amountMinor: 1000, dayOfMonth: 1)
        disabled.frequencyRaw = "monthly"
        disabled.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        disabled.enabled = false
        var yearlyFuture = RecurringRule(merchant: "年費", amountMinor: 120000, dayOfMonth: 1)
        yearlyFuture.frequencyRaw = "yearly"
        yearlyFuture.nextDate = Calendar.current.date(byAdding: .day, value: 20, to: now)
        let todayDay = min(Calendar.current.component(.day, from: now), 28)
        let legacy = RecurringRule(merchant: "舊月規則", amountMinor: 5000, dayOfMonth: todayDay)
        FeatureStore.recurringRules = [future, due, disabled, yearlyFuture, legacy]

        RecurringGenerator.generateDue(context: context)
        var generated = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(Set(generated.map { $0.merchant }), ["到期訂閱", "舊月規則"])
        XCTAssertTrue(generated.allSatisfy { $0.status == .pending })
        // 到期規則下次日期已推後一個月；未到期規則原封不動。
        let stored = FeatureStore.recurringRules
        let storedDue = stored.first { $0.merchant == "到期訂閱" }
        XCTAssertTrue((storedDue?.nextDate ?? .distantPast) > now)
        let storedFuture = stored.first { $0.merchant == "下月訂閱" }
        XCTAssertEqual(storedFuture?.nextDate?.timeIntervalSince1970 ?? 0,
                       future.nextDate?.timeIntervalSince1970 ?? -1, accuracy: 1)
        // 再行一次唔重複產生。
        RecurringGenerator.generateDue(context: context)
        generated = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(generated.count, 2)
    }

    // MARK: - CSV 匯入

    func testChingCSVDuplicatesForeignAndBadRows() {
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 08:00,expense,10.00,HKD,10.00,交通,八達通,,,,,,,港鐵
        2026-12-01 08:00,expense,10.00,HKD,10.00,交通,八達通,,,,,,,港鐵
        2026-12-02 12:00,expense,10000,JPY,523.00,娛樂,信用卡,,,,,,,東京戲院
        2026-12-03 12:00,expense,10.00,USD,,購物,信用卡,,,,,,,Amazon
        2026-12-04 12:00,expense,50.00,CNY,54.10,拼多多,信用卡,,,,,,,拼多多
        2026-12-05 12:00,transfer,100.00,HKD,100.00,,銀行,八達通,100.00,HKD,,,,增值
        2026-12-06 12:00,income,128.00,HKD,128.00,餐飲,信用卡,,,,,,,退款
        2026-12-07 12:00,expense,-50.00,HKD,-50.00,餐飲,信用卡,,,,,,,負數行
        2026-12-08 12:00,expense,0.00,HKD,0.00,餐飲,信用卡,,,,,,,零元行
        不是日期,expense,50.00,HKD,50.00,餐飲,信用卡,,,,,,,壞日期行
        """
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 7)
        let known: Set<String> = Set(ExpenseCategory.allCases.map { $0.rawValue })
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金", "八達通", "信用卡"],
            knownCategoryNames: known)
        // 兩行完全相同嘅港鐵：第二行判重複（同檔去重已知取捨）。
        XCTAssertEqual(preview.freshRows.count, 6)
        XCTAssertEqual(preview.duplicateCount, 1)
        XCTAssertEqual(preview.expenseCount, 4)
        XCTAssertEqual(preview.incomeCount, 1)
        XCTAssertEqual(preview.transferCount, 1)
        XCTAssertEqual(preview.newAccounts, ["銀行"])
        XCTAssertEqual(preview.unmatchedCategories.map { $0.name }, ["拼多多"])
        let usd = rows.first { $0.currencyCode == "USD" }
        XCTAssertEqual(usd?.amountMinor, 1000)
        XCTAssertEqual(usd?.hkdMinor, 0) // 原檔冇港幣金額，之後用匯率換算
        // 金額溢出／四捨五入邊界。
        XCTAssertNil(ChingCSVImporter.minorUnits("999999999999999999999999", currencyCode: "HKD"))
        XCTAssertNil(ChingCSVImporter.minorUnits("0.001", currencyCode: "HKD"))
        XCTAssertEqual(ChingCSVImporter.minorUnits("0.005", currencyCode: "HKD"), 1)
        XCTAssertEqual(ChingCSVImporter.minorUnits("1000.5", currencyCode: "JPY"), 1001)
    }

    @MainActor
    func testChingCSVPerformImportAndReimportDedup() throws {
        UserDefaults.standard.set([String](), forKey: "customAccounts")
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,50.00,CNY,54.10,拼多多,Mox,,,,,,,拼多多
        2026-12-02 12:00,transfer,100.00,HKD,100.00,,Mox,八達通,100.00,HKD,,,,增值
        2026-12-03 12:00,income,30000.00,HKD,30000.00,薪金,Mox,,,,,,,出糧
        """
        let rows = ChingCSVImporter.parse(text: text)
        let known: Set<String> = Set(ExpenseCategory.allCases.map { $0.rawValue })
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金", "八達通", "信用卡"],
            knownCategoryNames: known)
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let inserted = ChingCSVImporter.performImport(
            preview: preview, choices: ["拼多多": .addNew],
            context: context, ledgerName: "個人")
        XCTAssertEqual(inserted, 3)
        let stored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(stored.count, 3)
        XCTAssertTrue(stored.allSatisfy { $0.status == .confirmed })
        let pinduoduo = stored.first { $0.merchant == "拼多多" }
        XCTAssertEqual(pinduoduo?.customCategoryName, "拼多多")
        XCTAssertEqual(pinduoduo?.hkdMinor, 5410)
        XCTAssertEqual(pinduoduo?.currencyCode, "CNY")
        let transfer = stored.first { $0.direction == .transfer }
        XCTAssertEqual(transfer?.destinationAccount, "八達通")
        XCTAssertTrue(FeatureStore.customCategories.contains { $0.name == "拼多多" })
        XCTAssertTrue((UserDefaults.standard.stringArray(forKey: "customAccounts") ?? [])
            .contains("Mox"))
        // 同一檔再預覽：全部重複，入 0 筆。
        let again = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: Set(stored.map { $0.fingerprint }),
            knownAccounts: ["現金", "八達通", "信用卡", "Mox"],
            knownCategoryNames: known.union(["拼多多"]))
        XCTAssertEqual(again.freshRows.count, 0)
        XCTAssertEqual(again.duplicateCount, 3)
    }

    @MainActor
    func testStatementCSVImportDuplicatesForeignAndHugeAmount() throws {
        let text = """
        Date,Description,Amount,Currency,Type
        2026-12-01,惠康,-128.00,HKD,DR
        2026-12-02,薪金,30000.00,HKD,CR
        2026-12-03,東京酒店,-10000,JPY,DR
        2026-12-01,惠康,-128.00,HKD,DR
        2026-12-04,超大金額,-9999999999999.99,HKD,DR
        hello world
        """
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        _ = StatementImporter.importCSV(text: text, context: context, ledgerName: "個人")
        var stored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(stored.count, 3)
        XCTAssertTrue(stored.allSatisfy { $0.status == .pending })
        let wellcome = stored.first { $0.merchant == "惠康" }
        XCTAssertEqual(wellcome?.direction, .expense)
        XCTAssertEqual(wellcome?.amountMinor, 12800)
        let salary = stored.first { $0.merchant == "薪金" }
        XCTAssertEqual(salary?.direction, .income)
        XCTAssertEqual(salary?.amountMinor, 3000000)
        let hotel = stored.first { $0.merchant == "東京酒店" }
        XCTAssertEqual(hotel?.currencyCode, "JPY")
        XCTAssertEqual(hotel?.amountMinor, 10000)
        // 同一檔再入：全部重複，唔加新筆。
        let message = StatementImporter.importCSV(text: text, context: context, ledgerName: "個人")
        stored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(stored.count, 3)
        XCTAssertTrue(message.contains("新增 0"), "實際：\(message)")
    }

    // MARK: - 備份 / 還原

    @MainActor
    func testBackupRoundtripAllFieldsAndMergeDedup() throws {
        let expense = txn(date(2026, 12, 1), amountMinor: 12800,
                          fingerprint: "bk-expense", cardLast4: "1234")
        expense.tags = "超市,屋企"
        expense.cashbackMinor = 192
        expense.aiSuggestedCategoryRaw = "超市"
        expense.receiptPhotoData = Data([1, 2, 3])
        let transfer = txn(date(2026, 12, 2), merchant: "八達通", amountMinor: 10000,
                           direction: .transfer, category: .transport,
                           accountName: "銀行", fingerprint: "bk-transfer",
                           destinationAccount: "八達通")
        let foreign = txn(date(2026, 12, 3), merchant: "東京戲院", amountMinor: 10000,
                          currencyCode: "JPY", category: .entertainment,
                          fingerprint: "bk-jpy", hkdMinor: 52300)
        let pending = txn(date(2026, 12, 4), amountMinor: 2800, direction: .income,
                          status: .pending, fingerprint: "bk-pending")
        let trashed = txn(date(2026, 12, 5), amountMinor: 5000,
                          fingerprint: "bk-trashed", trashed: true)
        trashed.trashedAt = date(2026, 12, 6)
        let custom = txn(date(2026, 12, 7), merchant: "拼多多", amountMinor: 5000,
                         currencyCode: "CNY", category: .other,
                         fingerprint: "bk-custom", hkdMinor: 5410,
                         customCategoryName: "拼多多💸")
        custom.splitInfo = "總額 HKD 100.00・2 人・朋友 欠你 HKD 50.00"
        let originals = [expense, transfer, foreign, pending, trashed, custom]

        FeatureStore.openingBalances = ["銀行": 100000, "八達通": 5000]
        FeatureStore.customCategories = [
            CustomCategory(name: "拼多多💸", icon: "💸", colorHex: "#748695")]
        FeatureStore.recurringRules = [RecurringRule(merchant: "Netflix", amountMinor: 7800)]
        FeatureStore.cardRules = [
            CardRule(name: "Mox信用卡", statementDay: 10, dueDay: 21,
                     cashbackPercent: 1.5, last4: "1234")]
        FeatureStore.savingsGoals = [
            SavingsGoal(name: "旅行基金", targetMinor: 1000000, savedMinor: 50000)]
        FeatureStore.ledgers = ["個人", "屋企"]

        let data = try XCTUnwrap(BackupHelper.makeBackupData(transactions: originals))
        // 收據相片唔入 JSON 備份。
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("receiptPhotoData"))

        // 改走設定，再還原（overwrite）去新資料庫。
        FeatureStore.openingBalances = [:]
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.savingsGoals = []
        FeatureStore.ledgers = ["個人"]
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let message = BackupHelper.restore(data: data, context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("新增 6"), "實際：\(message)")
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 6)
        let byFingerprint = Dictionary(uniqueKeysWithValues: restored.map { ($0.fingerprint, $0) })
        XCTAssertEqual(byFingerprint["bk-expense"]?.tags, "超市,屋企")
        XCTAssertEqual(byFingerprint["bk-expense"]?.cashbackMinor, 192)
        XCTAssertEqual(byFingerprint["bk-expense"]?.aiSuggestedCategoryRaw, "超市")
        XCTAssertNil(byFingerprint["bk-expense"]?.receiptPhotoData)
        XCTAssertEqual(byFingerprint["bk-transfer"]?.destinationAccount, "八達通")
        XCTAssertEqual(byFingerprint["bk-jpy"]?.hkdMinor, 52300)
        XCTAssertEqual(byFingerprint["bk-pending"]?.status, .pending)
        XCTAssertEqual(byFingerprint["bk-trashed"]?.isTrashed, true)
        XCTAssertNotNil(byFingerprint["bk-trashed"]?.trashedAt)
        XCTAssertEqual(byFingerprint["bk-custom"]?.customCategoryName, "拼多多💸")
        XCTAssertEqual(byFingerprint["bk-custom"]?.splitInfo,
                       "總額 HKD 100.00・2 人・朋友 欠你 HKD 50.00")
        XCTAssertEqual(FeatureStore.openingBalances, ["銀行": 100000, "八達通": 5000])
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name }, ["拼多多💸"])
        XCTAssertEqual(FeatureStore.recurringRules.map { $0.merchant }, ["Netflix"])
        XCTAssertEqual(FeatureStore.cardRules.first?.last4, "1234")
        XCTAssertEqual(FeatureStore.savingsGoals.first?.savedMinor, 50000)
        XCTAssertEqual(FeatureStore.ledgers, ["個人", "屋企"])

        // Merge 再還原同一檔：交易全部重複跳過，期初結餘已有嘅唔覆寫、冇嘅補上。
        FeatureStore.openingBalances = ["銀行": 999]
        let mergeMessage = BackupHelper.restore(data: data, context: context, mode: .merge)
        XCTAssertTrue(mergeMessage.contains("新增 0"), "實際：\(mergeMessage)")
        XCTAssertEqual(try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 6)
        XCTAssertEqual(FeatureStore.openingBalances, ["銀行": 999, "八達通": 5000])
    }

    @MainActor
    func testBackupOldFormatMissingFieldsAndFutureVersion() throws {
        // 舊備份：冇 version、交易缺 tags／destinationAccount／isTrashed 等後加欄位、
        // 規則缺 frequencyRaw／last4／savedMinor、冇 ledgers。
        let oldJSON = """
        {
          "transactions": [{
            "createdAt": "2026-12-01T04:00:00Z",
            "amountMinor": 12800,
            "currencyCode": "HKD",
            "directionRaw": "expense",
            "merchant": "惠康",
            "categoryRaw": "超市",
            "fingerprint": "old-1",
            "needsReview": false,
            "sourceRaw": "manual",
            "statusRaw": "confirmed",
            "accountName": "信用卡",
            "note": "",
            "ledgerName": "個人",
            "customCategoryName": "",
            "splitInfo": "",
            "cashbackMinor": 0
          }],
          "openingBalances": {"銀行": 100000},
          "customCategories": [{"name": "舊分類"}],
          "recurringRules": [{"id": "r1", "merchant": "Netflix", "amountMinor": 7800}],
          "cardRules": [{"id": "c1", "name": "舊卡", "statementDay": 10, "dueDay": 21}],
          "savingsGoals": [{"id": "g1", "name": "舊目標", "targetMinor": 100000}]
        }
        """
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let message = BackupHelper.restore(
            data: Data(oldJSON.utf8), context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("新增 1"), "實際：\(message)")
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.destinationAccount, "")
        XCTAssertEqual(restored.first?.tags, "")
        XCTAssertEqual(restored.first?.isTrashed, false)
        XCTAssertEqual(restored.first?.hkdMinor, 0)
        XCTAssertEqual(FeatureStore.recurringRules.first?.frequencyRaw, "monthly")
        XCTAssertEqual(FeatureStore.cardRules.first?.last4, "")
        XCTAssertEqual(FeatureStore.cardRules.first?.cashbackPercent, 0)
        XCTAssertEqual(FeatureStore.savingsGoals.first?.savedMinor, 0)
        XCTAssertEqual(FeatureStore.customCategories.first?.name, "舊分類")

        // 版本太新同垃圾檔案：唔還原、唔加交易。
        let future = BackupHelper.restore(
            data: Data(#"{"version": 99, "transactions": []}"#.utf8),
            context: context, mode: .overwrite)
        XCTAssertTrue(future.contains("版本太新"), "實際：\(future)")
        let garbage = BackupHelper.restore(
            data: Data("not json".utf8), context: context, mode: .overwrite)
        XCTAssertTrue(garbage.contains("格式唔啱"), "實際：\(garbage)")
        XCTAssertEqual(try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 1)
    }

    func testStoredStructsOldJSONDecode() throws {
        let rules = try JSONDecoder().decode(
            [RecurringRule].self,
            from: Data(#"[{"merchant":"Netflix","amountMinor":7800}]"#.utf8))
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules.first?.frequencyRaw, "monthly")
        XCTAssertEqual(rules.first?.currencyCode, "HKD")
        XCTAssertEqual(rules.first?.enabled, true)
        XCTAssertNil(rules.first?.nextDate)
        let cards = try JSONDecoder().decode(
            [CardRule].self,
            from: Data(#"[{"name":"舊卡"}]"#.utf8))
        XCTAssertEqual(cards.first?.statementDay, 1)
        XCTAssertEqual(cards.first?.dueDay, 21)
        XCTAssertEqual(cards.first?.last4, "")
        // Encode 仍然齊欄位，roundtrip 唔失資料。
        var rule = RecurringRule(merchant: "年費", amountMinor: 120000)
        rule.frequencyRaw = "yearly"
        rule.nextDate = date(2027, 1, 15)
        let encoded = try JSONEncoder().encode([rule])
        let decoded = try JSONDecoder().decode([RecurringRule].self, from: encoded)
        XCTAssertEqual(decoded.first?.frequencyRaw, "yearly")
        XCTAssertEqual(decoded.first?.nextDate?.timeIntervalSince1970 ?? 0,
                       rule.nextDate?.timeIntervalSince1970 ?? -1, accuracy: 1)
    }

    // MARK: - 重置

    func testResetClearDefaultsAllKeysPrefixesAndPreserved() throws {
        let suite = "HKOvernightLogicTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in DataResetter.resetKeys {
            defaults.set("x", forKey: key)
        }
        for key in DataResetter.preservedKeys {
            defaults.set("keep", forKey: key)
        }
        defaults.set("note", forKey: "monthlyNote-2027-01")
        defaults.set("photo", forKey: "receiptPhoto-abc")
        defaults.set(2, forKey: "budgetAlerted-2027-01-100")
        defaults.set("keep", forKey: "unrelatedKey")

        DataResetter.clearDefaults(defaults)

        for key in DataResetter.resetKeys {
            XCTAssertNil(defaults.object(forKey: key), "未清除：\(key)")
        }
        for key in DataResetter.preservedKeys {
            XCTAssertEqual(defaults.string(forKey: key), "keep", "誤刪保留 key：\(key)")
        }
        XCTAssertNil(defaults.object(forKey: "monthlyNote-2027-01"))
        XCTAssertNil(defaults.object(forKey: "receiptPhoto-abc"))
        XCTAssertNil(defaults.object(forKey: "budgetAlerted-2027-01-100"))
        XCTAssertEqual(defaults.string(forKey: "unrelatedKey"), "keep")
        // 保留同清除清單唔可以重疊。
        XCTAssertTrue(Set(DataResetter.resetKeys).isDisjoint(with: DataResetter.preservedKeys))
    }

    func testResetConfirmationVariants() {
        XCTAssertTrue(DataResetter.isConfirmationValid(" 清空 "))
        XCTAssertTrue(DataResetter.isConfirmationValid("ReSeT"))
        XCTAssertFalse(DataResetter.isConfirmationValid("RESET!"))
        XCTAssertFalse(DataResetter.isConfirmationValid("清 空"))
        XCTAssertFalse(DataResetter.isConfirmationValid("清空資料"))
        XCTAssertFalse(DataResetter.isConfirmationValid(""))
    }

    // MARK: - 許願區

    func testWishlistDecodeTolerance() throws {
        let json = """
        [
          {"id": 123, "nickname": "阿明", "category": "feature",
           "title": "加月曆顯示", "body": "想睇每月總數", "likes": 12.6,
           "createdAt": 1765000000000},
          {"id": "b", "likes": -5, "createdAt": "2026-12-01T00:00:00.123Z"},
          {"id": "c", "likes": 1e30, "createdAt": "garbage"}
        ]
        """
        let wishes = try JSONDecoder().decode([Wish].self, from: Data(json.utf8))
        XCTAssertEqual(wishes.count, 3)
        XCTAssertEqual(wishes[0].id, "123")
        XCTAssertEqual(wishes[0].likes, 13)
        XCTAssertEqual(wishes[0].createdAt.timeIntervalSince1970, 1765000000, accuracy: 1)
        XCTAssertEqual(wishes[1].likes, 0)
        XCTAssertEqual(wishes[1].nickname, "")
        XCTAssertEqual(wishes[2].likes, 1000000000)
        XCTAssertEqual(wishes[2].createdAt.timeIntervalSince1970, 0, accuracy: 1)
        // 缺 id 嗰筆要 throw，唔可以靜靜變空 id。
        XCTAssertThrowsError(
            try JSONDecoder().decode([Wish].self, from: Data(#"[{"title":"x"}]"#.utf8)))
        XCTAssertEqual(WishCategory.displayName(for: "unknown-code"), "unknown-code")
        XCTAssertEqual(WishCategory.displayStatus(for: "未知狀態"), "未知狀態")
    }

    func testWishTimeTextBoundaries() {
        let now = date(2026, 12, 12)
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(-59), now: now), "剛剛")
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(3600), now: now), "剛剛")
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(-60), now: now), "1分鐘前")
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(-59 * 60), now: now), "59分鐘前")
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(-3600), now: now), "1小時前")
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(-23 * 3600), now: now), "23小時前")
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(-24 * 3600), now: now), "1日前")
        XCTAssertEqual(WishTimeText.text(for: now.addingTimeInterval(-29 * 86400), now: now), "29日前")
        let thirtyDays = WishTimeText.text(for: now.addingTimeInterval(-30 * 86400), now: now)
        XCTAssertTrue(thirtyDays.contains("2026"), "實際：\(thirtyDays)")
        // epoch 0 兜底日期唔可以 crash。
        XCTAssertTrue(WishTimeText.text(
            for: Date(timeIntervalSince1970: 0), now: now).contains("年"))
    }
}
