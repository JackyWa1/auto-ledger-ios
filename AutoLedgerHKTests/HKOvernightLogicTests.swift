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
        trashed: Bool = false,
        ledgerName: String = "個人"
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
        transaction.ledgerName = ledgerName
        if trashed { transaction.isTrashed = true }
        return transaction
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "hideBalances", "customCategories",
        "recurringRules", "cardRules", "openingBalances", "savingsGoals",
        "ledgerNames", "currentLedger", "monthlyBudgetHKD", "exchangeRates",
        "customAccounts", "cardAccountMap", "cardRepaymentPaidCycles",
        "cardRepaymentRemindDays", "learnedMerchantMap", "trustedMerchants",
        "autoConfirmThresholdHKD", "anomalyThresholdHKD"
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
        FeatureStore.learnedMap = [:]
        FeatureStore.trustedMerchants = []
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.removeObject(forKey: "autoConfirmThresholdHKD")
        UserDefaults.standard.removeObject(forKey: "anomalyThresholdHKD")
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
        // 直接傳未過濾清單入 total，垃圾桶同待確認都唔可以計
        // （預算提醒 fetch 全部嗰種 caller；Round 8 起 total 自己
        // 篩 pending，見 Round8StatsYearSimulationTests 專門回歸）。
        // total 唔篩月份，所以 1 月／11 月已確認支出照計。
        XCTAssertEqual(LedgerStats.total(december, direction: .expense),
                       12800 + 5000 + 7000)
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
        // Round126：上週只計同一段 elapsed weekdays
        // （週一至週五）；12-27 星期日嗰筆唔入比較。
        XCTAssertEqual(summary.lastWeekExpenseMinor, 0)
        XCTAssertEqual(summary.topCategoryName, "訂閱")
        XCTAssertEqual(summary.topCategoryMinor, 70000)
        XCTAssertEqual(summary.subscriptionMonthMinor, 40000) // 只計 1 月
        XCTAssertEqual(summary.subscriptionMonthCount, 1)
        XCTAssertEqual(summary.monthExpenseMinor, 120000) // 1 月全部（含未來日子嗰筆）
        XCTAssertNil(summary.weekChangeRatio)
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
        XCTAssertEqual(balances["銀行"], 2999500) // Round10：未指定目的地轉賬 777 照扣來源
        XCTAssertEqual(balances["八達通"], 15000)
        XCTAssertEqual(balances["信用卡"], 2800)
        XCTAssertEqual(balances["現金"], -5000)
        // 總和 = 期初 + 收入 − 支出 − 轉出外部 777。
        XCTAssertEqual(balances.values.reduce(0, +), 3012300)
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
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 1000, currencyCode: "AUD"), 5000) // Round10：AUD 有後備匯率，唔再當 1.0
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
        // 1 月 31 號未還，2 月 10 號要繼續顯示逾期嗰期，唔好跳走。
        XCTAssertEqual(
            CardRepaymentHelper.relevantDueDate(
                for: rule, reference: date(2027, 2, 10), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 31)))
        CardRepaymentHelper.markPaid(rule: rule, dueDate: date(2027, 1, 31), calendar: calendar)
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
        // Overnight round5 (Part C C12)：daily ×365÷12，唔再 ×30。
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(
            for: rule("日票", 1000, "daily")), 30417)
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
        // 冇 nextDate 嘅月規則 dayOfMonth 31：跟 ContinuousRound7
        // anchor 語意，1 月 31、短月先夾月尾，唔再一律夾 28。
        var noDate = RecurringRule(merchant: "舊規則", amountMinor: 5000, dayOfMonth: 31)
        noDate.frequencyRaw = "monthly"
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 1, 10), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 31)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 1, 29), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 31)))
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: noDate, from: date(2027, 2, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 2, 28)))
        // GH331：明示 anchorDay 27 號唔可以俾 nextDate 30 號
        // 覆蓋——12 月 30 號嗰期過咗之後，下期係 1 月 27 號，
        // 唔係跟 nextDate 日子漂移做 1 月 30 號。
        var anchored = RecurringRule(merchant: "27號訂閱", amountMinor: 5000, dayOfMonth: 27)
        anchored.frequencyRaw = "monthly"
        anchored.anchorDay = 27
        anchored.nextDate = date(2026, 12, 30)
        XCTAssertEqual(SubscriptionDueDate.anchorDay(for: anchored, calendar: calendar), 27)
        XCTAssertEqual(
            SubscriptionDueDate.nextDueDate(for: anchored, from: date(2027, 1, 1), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 27)))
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
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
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
        // Round64 起負數行取絕對值照入（方向由 Type 決定），
        // 只跳零元同壞日期兩行：10 − 2 = 8。
        XCTAssertEqual(rows.count, 8)
        XCTAssertEqual(rows.last?.merchant, "負數行")
        XCTAssertEqual(rows.last?.amountMinor, 5000)
        XCTAssertEqual(rows.last?.hkdMinor, 5000)
        let known: Set<String> = Set(ExpenseCategory.allCases.map { $0.rawValue })
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金", "八達通", "信用卡"],
            knownCategoryNames: known)
        // 兩行完全相同嘅港鐵：第二行判重複（同檔去重已知取捨）。
        XCTAssertEqual(preview.freshRows.count, 7)
        XCTAssertEqual(preview.duplicateCount, 1)
        XCTAssertEqual(preview.expenseCount, 5)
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
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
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
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
        _ = StatementImporter.importCSV(text: text, context: context, ledgerName: "個人")
        var stored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        // 同一檔兩筆完全相同、冇結餘欄分：跟 ImportExportRound7
        // multiset 語意兩筆都係真交易照入；超大金額同壞行先跳過，
        // 所以係惠康×2＋薪金＋東京酒店＝4，唔係 3。
        XCTAssertEqual(stored.count, 4)
        XCTAssertEqual(stored.filter { $0.merchant == "惠康" }.count, 2)
        XCTAssertFalse(stored.contains { $0.merchant == "超大金額" })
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
        XCTAssertEqual(stored.count, 4)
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
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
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
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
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

    // MARK: - Round 3：AA 分帳

    func testRound3AASplitRemainderOwnShare() {
        // $100 三人 AA：自己 $33.34、朋友合共欠 $66.66，總和一仙不差。
        let split = SplitCalculator.aaSplit(totalMinor: 10000, people: 3)
        XCTAssertEqual(split?.sharesMinor, [3334, 3333, 3333])
        XCTAssertEqual(split?.ownShareMinor, 3334)
        XCTAssertEqual(split?.owedMinor, 6666)
        XCTAssertEqual(split?.sharesMinor.reduce(0, +), 10000)
        // $9.99 四人：餘數逐仙派頭三份。
        let four = SplitCalculator.aaSplit(totalMinor: 999, people: 4)
        XCTAssertEqual(four?.sharesMinor, [250, 250, 250, 249])
        XCTAssertEqual(four?.owedMinor, 749)
        // 一仙兩人：自己包底，朋友欠 0。
        let cent = SplitCalculator.aaSplit(totalMinor: 1, people: 2)
        XCTAssertEqual(cent?.ownShareMinor, 1)
        XCTAssertEqual(cent?.owedMinor, 0)
        // 無效輸入回 nil，唔入帳。
        XCTAssertNil(SplitCalculator.aaSplit(totalMinor: 10000, people: 1))
        XCTAssertNil(SplitCalculator.aaSplit(totalMinor: 0, people: 2))
        XCTAssertNil(SplitCalculator.aaSplit(totalMinor: -100, people: 2))
        // 總額輸入經 parseAmountMinor：千分位可以，inf 唔可以。
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1,000.50", currencyCode: "HKD"), 100050)
        XCTAssertNil(SplitCalculator.parseAmountMinor("inf", currencyCode: "HKD"))
    }

    // MARK: - Round 3：儲蓄目標進度

    func testRound3SavingsGoalProgress() {
        var goal = SavingsGoal(name: "旅行基金", targetMinor: 1000000, savedMinor: 250000)
        XCTAssertEqual(goal.progressFraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(goal.remainingMinor, 750000)
        XCTAssertFalse(goal.isCompleted)
        // 存入啱啱達標。
        goal.savedMinor += 750000
        XCTAssertEqual(goal.progressFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(goal.remainingMinor, 0)
        XCTAssertTrue(goal.isCompleted)
        // 存過頭：進度停喺 1，剩餘唔負數。
        goal.savedMinor = 1200000
        XCTAssertEqual(goal.progressFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(goal.remainingMinor, 0)
        // 目標 0／已存負數（舊資料）：進度 0，唔 crash、唔當完成。
        let zeroTarget = SavingsGoal(name: "舊目標", targetMinor: 0, savedMinor: 5000)
        XCTAssertEqual(zeroTarget.progressFraction, 0, accuracy: 0.0001)
        XCTAssertFalse(zeroTarget.isCompleted)
        let negative = SavingsGoal(name: "舊目標", targetMinor: 100000, savedMinor: -5000)
        XCTAssertEqual(negative.progressFraction, 0, accuracy: 0.0001)
        XCTAssertEqual(negative.remainingMinor, 105000)
        // 存入 FeatureStore 再讀返，進度一致。
        FeatureStore.savingsGoals = [goal]
        XCTAssertEqual(FeatureStore.savingsGoals.first?.progressFraction ?? 0, 1.0, accuracy: 0.0001)
    }

    // MARK: - Round 3：現金流預測

    func testRound3ForecastAveragesRecurringAndLedgerIsolation() {
        var transactions: [LedgerTransaction] = []
        // 過去 3 個月（9／10／11 月）每月出糧 $30,000、支出 $10,000。
        for month in [9, 10, 11] {
            transactions.append(txn(date(2026, month, 15), merchant: "公司",
                                    amountMinor: 3000000, direction: .income,
                                    category: .salary, accountName: "銀行",
                                    fingerprint: "fc-salary-\(month)"))
            transactions.append(txn(date(2026, month, 16),
                                    amountMinor: 1000000,
                                    fingerprint: "fc-expense-\(month)"))
        }
        // 今個月已支出 $2,000。
        transactions.append(txn(date(2026, 12, 10), amountMinor: 200000,
                                fingerprint: "fc-current"))
        // 其他帳本／待確認／垃圾桶唔可以入預測。
        transactions.append(txn(date(2026, 11, 16), amountMinor: 9999900,
                                fingerprint: "fc-other-ledger", ledgerName: "屋企"))
        transactions.append(txn(date(2026, 12, 10), amountMinor: 8888800,
                                status: .pending, fingerprint: "fc-pending"))
        transactions.append(txn(date(2026, 11, 16), amountMinor: 7777700,
                                fingerprint: "fc-trashed", trashed: true))
        // 定期：年費 $1,200 攤分每月 $100 + Netflix $78。
        var yearly = RecurringRule(merchant: "年費保險", amountMinor: 120000)
        yearly.frequencyRaw = "yearly"
        let rules = [yearly, RecurringRule(merchant: "Netflix", amountMinor: 7800)]

        let summary = ForecastCalculator.summary(
            transactions: transactions, recurringRules: rules,
            ledgerName: "個人", referenceDate: date(2026, 12, 15))
        XCTAssertEqual(summary.averageIncomeMinor, 3000000)
        XCTAssertEqual(summary.averageExpenseMinor, 1000000)
        XCTAssertEqual(summary.recurringMonthlyMinor, 17800)
        XCTAssertEqual(summary.currentExpenseMinor, 200000)
        // Overnight round45：兩條規則都係 1 號到期（legacy
        // dayOfMonth=1、冇 nextDate），12 月 15 號今期已經
        // 到期，今個月未扣定期 = 0，唔再將每月等值 $178
        // 加落已支雙重計算。
        XCTAssertEqual(summary.remainingRecurringExpenseMinor, 0)
        // 預測支出 = max（過去平均， 今月已支 + 未扣定期）= $10,000。
        XCTAssertEqual(summary.predictedExpenseMinor, 1000000)
        XCTAssertEqual(summary.predictedBalanceMinor, 2000000)

        // 今個月使大咗：已支 $15,000，預測跟今月走。
        transactions.append(txn(date(2026, 12, 11), amountMinor: 1300000,
                                fingerprint: "fc-current-2"))
        let overspent = ForecastCalculator.summary(
            transactions: transactions, recurringRules: rules,
            ledgerName: "個人", referenceDate: date(2026, 12, 15))
        XCTAssertEqual(overspent.predictedExpenseMinor, 1500000)
        XCTAssertEqual(overspent.predictedBalanceMinor, 1500000)
    }

    func testRound3ForecastEmptyAndZeroMonths() {
        // 冇交易：平均 0。年費 legacy 規則 12 月 1 號到期，
        // 12 月 15 號今期已到期、未扣 = 0（round45 現金流
        // 口徑，唔再每個月攤 $100 入預測），預測支出 0。
        var yearly = RecurringRule(merchant: "年費保險", amountMinor: 120000)
        yearly.frequencyRaw = "yearly"
        let empty = ForecastCalculator.summary(
            transactions: [], recurringRules: [yearly],
            ledgerName: "個人", referenceDate: date(2026, 12, 15))
        XCTAssertEqual(empty.averageIncomeMinor, 0)
        XCTAssertEqual(empty.averageExpenseMinor, 0)
        XCTAssertEqual(empty.recurringMonthlyMinor, 10000)
        XCTAssertEqual(empty.remainingRecurringExpenseMinor, 0)
        XCTAssertEqual(empty.predictedExpenseMinor, 0)
        XCTAssertEqual(empty.predictedBalanceMinor, 0)
        // 得一個月有支出 $3,000：照除 3 個月平均 $1,000。
        let oneMonth = ForecastCalculator.summary(
            transactions: [txn(date(2026, 11, 16), amountMinor: 300000,
                               fingerprint: "fc-one-month")],
            recurringRules: [], ledgerName: "個人",
            referenceDate: date(2026, 12, 15))
        XCTAssertEqual(oneMonth.averageExpenseMinor, 100000)
    }

    // MARK: - Round 3：異常大額

    func testRound3AnomalyThresholdBoundaryAndJPY() {
        // 預設門檻 $5,000；set 0 唔會關閉，照用預設。
        XCTAssertEqual(FeatureStore.anomalyThresholdHKD, 5000)
        FeatureStore.anomalyThresholdHKD = 0
        XCTAssertEqual(FeatureStore.anomalyThresholdHKD, 5000)
        // 港幣邊界：$4,999.99 唔提醒，啱啱 $5,000 提醒。
        XCTAssertFalse(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), amountMinor: 499999, fingerprint: "an-below"),
            thresholdHKD: 5000))
        XCTAssertTrue(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), amountMinor: 500000, fingerprint: "an-at"),
            thresholdHKD: 5000))
        // 日圓折合：¥96,153 ≈ HKD 4,999.96 唔提醒；¥96,154 ≈ HKD 5,000.01 提醒。
        XCTAssertFalse(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), merchant: "東京酒店", amountMinor: 96153,
                currencyCode: "JPY", category: .other, fingerprint: "an-jpy-below"),
            thresholdHKD: 5000))
        XCTAssertTrue(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), merchant: "東京酒店", amountMinor: 96154,
                currencyCode: "JPY", category: .other, fingerprint: "an-jpy-at"),
            thresholdHKD: 5000))
        // 原檔港幣金額優先：¥100,000 估算 HKD 5,200，但原檔 HKD 4,900 就唔誤報。
        XCTAssertFalse(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), merchant: "東京酒店", amountMinor: 100000,
                currencyCode: "JPY", category: .other, fingerprint: "an-jpy-hkd",
                hkdMinor: 490000),
            thresholdHKD: 5000))
        // 收入／轉賬／垃圾桶大額都唔提醒。
        XCTAssertFalse(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), amountMinor: 900000, direction: .income,
                fingerprint: "an-income"), thresholdHKD: 5000))
        XCTAssertFalse(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), amountMinor: 900000, direction: .transfer,
                category: .other, accountName: "銀行", fingerprint: "an-transfer",
                destinationAccount: "八達通"), thresholdHKD: 5000))
        XCTAssertFalse(NotificationHelper.isAnomalousExpense(
            txn(date(2026, 12, 1), amountMinor: 900000, fingerprint: "an-trashed",
                trashed: true), thresholdHKD: 5000))
    }

    // MARK: - Round 3：多帳本隔離

    func testRound3MultiLedgerIsolationStatsAndRepayment() {
        let transactions = [
            txn(date(2026, 12, 5), amountMinor: 10000, accountName: "Mox信用卡",
                fingerprint: "ml-personal"),
            txn(date(2026, 12, 5), amountMinor: 20000, accountName: "Mox信用卡",
                fingerprint: "ml-home", ledgerName: "屋企"),
            txn(date(2026, 12, 6), amountMinor: 30000, direction: .income,
                category: .salary, accountName: "銀行", fingerprint: "ml-salary",
                ledgerName: "屋企")
        ]
        XCTAssertEqual(LedgerStats.inLedger(transactions, ledgerName: "個人").count, 1)
        XCTAssertEqual(LedgerStats.total(
            LedgerStats.inLedger(transactions, ledgerName: "屋企"), direction: .expense), 20000)
        // 還款結欠只計目前帳本：切去「屋企」就只見屋企嗰筆卡支出。
        let rule = CardRule(name: "Mox信用卡", statementDay: 10, dueDay: 21)
        FeatureStore.currentLedger = "屋企"
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(
                rule: rule, transactions: transactions,
                reference: date(2026, 12, 12), calendar: calendar),
            20000)
        FeatureStore.currentLedger = "個人"
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(
                rule: rule, transactions: transactions,
                reference: date(2026, 12, 12), calendar: calendar),
            10000)
    }

    @MainActor
    func testRound3RecurringGeneratedIntoCurrentLedger() throws {
        FeatureStore.currentLedger = "屋企"
        var due = RecurringRule(merchant: "屋企訂閱", amountMinor: 9800, dayOfMonth: 1)
        due.frequencyRaw = "monthly"
        due.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: Date())
        FeatureStore.recurringRules = [due]
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
        RecurringGenerator.generateDue(context: context)
        let generated = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(generated.count, 1)
        XCTAssertEqual(generated.first?.ledgerName, "屋企")
        XCTAssertEqual(generated.first?.status, .pending)
    }

    // MARK: - Round 3：多貨幣顯示換算 JPY

    func testRound3JPYDisplayConversionAndRateGuards() {
        // 顯示 JPY：冇小數位，HKD 52.00 = ¥1,000。
        FeatureStore.displayCurrency = "JPY"
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 5200, currencyCode: "HKD"), 1000)
        XCTAssertEqual(LedgerTransaction.format(amountMinor: 1000, currencyCode: "JPY"), "JPY 1,000")
        // 日圓交易喺 JPY 顯示下原額不變（來回換算唔漂移）。
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "JPY"), 10000)
        // 有原檔港幣金額：以 HKD 523.00 做基準折返日圓 ¥10,058。
        let imported = txn(date(2026, 12, 1), merchant: "東京戲院", amountMinor: 10000,
                           currencyCode: "JPY", category: .entertainment,
                           fingerprint: "jpy-imported", hkdMinor: 52300)
        XCTAssertEqual(FeatureStore.convertedMinor(for: imported), 10058)
        // 顯示 HKD：¥10,000 = HKD 520.00；細寫貨幣代碼都認到。
        FeatureStore.displayCurrency = "HKD"
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "JPY"), 52000)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "jpy"), 52000)
        // 自訂匯率生效；儲存匯率變 0／負數就用返後備匯率，唔俾金額變 0。
        FeatureStore.exchangeRates = ["JPY": 0.05]
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "JPY"), 50000)
        FeatureStore.exchangeRates = ["JPY": 0]
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "JPY"), 52000)
        FeatureStore.exchangeRates = ["JPY": -0.05]
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "JPY"), 52000)
    }

    // MARK: - Round 3：訂閱年費攤分

    func testRound3YearlySubscriptionAmortisation() {
        // 日圓年費 ¥120,000：先折合 HKD 6,240，再攤分每月 HKD 520。
        var jpyYearly = RecurringRule(merchant: "日本年費", amountMinor: 120000)
        jpyYearly.currencyCode = "JPY"
        jpyYearly.frequencyRaw = "yearly"
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(for: jpyYearly), 52000)
        // 頻率大小寫唔敏感。
        var capitalised = RecurringRule(merchant: "年費保險", amountMinor: 120000)
        capitalised.frequencyRaw = "Yearly"
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(for: capitalised), 10000)
        // 除唔盡四捨五入：$100 年費每月約 $8.33。
        var odd = RecurringRule(merchant: "細年費", amountMinor: 10000)
        odd.frequencyRaw = "yearly"
        XCTAssertEqual(SubscriptionDueDate.monthlyEquivalentMinor(for: odd), 833)
        // 合計：年費攤分 + 月費，停用／收入規則唔計。
        var disabled = RecurringRule(merchant: "停用年費", amountMinor: 120000)
        disabled.frequencyRaw = "yearly"
        disabled.enabled = false
        var income = RecurringRule(merchant: "年收入", amountMinor: 120000)
        income.frequencyRaw = "yearly"
        income.directionRaw = "income"
        XCTAssertEqual(
            SubscriptionDueDate.monthlyTotalMinor(rules: [
                jpyYearly,
                RecurringRule(merchant: "Netflix", amountMinor: 7800),
                disabled, income
            ]),
            52000 + 7800)
    }

    // MARK: - Round 3：還款結欠 + 回贈計算

    func testRound3RepaymentBalanceAndCashbackForeign() {
        FeatureStore.cardRules = [
            CardRule(name: "Mox信用卡", statementDay: 10, dueDay: 21,
                     cashbackPercent: 1.5, last4: "1234")
        ]
        // 截數 10 號：12 月 5 號日圓支出（原檔 HKD 523）+ 12 月 6 號港幣 $100。
        let jpyExpense = txn(date(2026, 12, 5), merchant: "東京戲院", amountMinor: 10000,
                             currencyCode: "JPY", category: .entertainment,
                             accountName: "Mox信用卡", fingerprint: "rb-jpy",
                             hkdMinor: 52300, cardLast4: "1234")
        let hkdExpense = txn(date(2026, 12, 6), amountMinor: 10000,
                             accountName: "Mox信用卡", fingerprint: "rb-hkd",
                             cardLast4: "1234")
        let rule = CardRule(name: "Mox信用卡", statementDay: 10, dueDay: 21,
                            cashbackPercent: 1.5, last4: "1234")
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(
                rule: rule, transactions: [jpyExpense, hkdExpense],
                reference: date(2026, 12, 12), calendar: calendar),
            52300 + 10000)
        // 回贈以原貨幣計：¥10,000 × 1.5% = ¥150，顯示折合 HKD 7.80。
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: jpyExpense), 150)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 150, currencyCode: "JPY"), 780)
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: hkdExpense), 150)
        // 四捨五入邊界：$33.33 × 1.5% = $0.49995 → $0.50。
        let rounding = txn(date(2026, 12, 6), amountMinor: 3333,
                           accountName: "Mox信用卡", fingerprint: "rb-round",
                           cardLast4: "1234")
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: rounding), 50)
        // 回贈率 0／負數／異常大都回 0，唔 crash。
        for percent in [0.0, -1.0, 1e308] {
            FeatureStore.cardRules = [
                CardRule(name: "Mox信用卡", statementDay: 10, dueDay: 21,
                         cashbackPercent: percent, last4: "1234")
            ]
            XCTAssertEqual(CashbackHelper.cashbackMinor(for: hkdExpense), 0)
        }
    }

    // MARK: - Round 3：待確認 auto-confirm threshold

    func testRound3AutoConfirmThresholdAndTrusted() {
        // 門檻 $100：啱啱 $100 自動確認，$100.01 入待確認，$0 唔自動確認。
        FeatureStore.autoConfirmThresholdHKD = 100
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "惠康", amountMinor: 10000, currencyCode: "HKD"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "惠康", amountMinor: 10001, currencyCode: "HKD"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "惠康", amountMinor: 0, currencyCode: "HKD"))
        // 外幣折合港幣比較：¥1,000 ≈ HKD 52 自動確認；¥2,000 ≈ HKD 104 唔會。
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "東京便利店", amountMinor: 1000, currencyCode: "JPY"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "東京便利店", amountMinor: 2000, currencyCode: "JPY"))
        // 門檻 0 = 關閉，細額都入待確認。
        FeatureStore.autoConfirmThresholdHKD = 0
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "惠康", amountMinor: 100, currencyCode: "HKD"))
        // 信任商戶：大小寫／空格唔敏感，大額都自動確認。
        FeatureStore.trustedMerchants = [" MTR "]
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "mtr", amountMinor: 999900, currencyCode: "HKD"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "港鐵", amountMinor: 999900, currencyCode: "HKD"))
        // 空信任商戶唔可以令空商戶名自動確認。
        FeatureStore.trustedMerchants = [""]
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "", amountMinor: 999900, currencyCode: "HKD"))
    }

    // MARK: - Round 3：商戶學習規則

    func testRound3MerchantLearningRules() {
        // 學咗之後 trim／大小寫都搵得返；再學就覆寫。
        FeatureStore.learn(merchant: " 麥當勞 ", categoryRaw: "餐飲", accountName: "八達通")
        XCTAssertEqual(FeatureStore.learned(for: "麥當勞")?.categoryRaw, "餐飲")
        XCTAssertEqual(FeatureStore.learned(for: "麥當勞")?.accountName, "八達通")
        FeatureStore.learn(merchant: "麥當勞", categoryRaw: "餐飲", accountName: "信用卡")
        XCTAssertEqual(FeatureStore.learned(for: "麥當勞")?.accountName, "信用卡")
        // 空分類／空戶口／未知商戶唔可以覆寫或者新建規則。
        FeatureStore.learn(merchant: "麥當勞", categoryRaw: "", accountName: "現金")
        XCTAssertEqual(FeatureStore.learned(for: "麥當勞")?.accountName, "信用卡")
        FeatureStore.learn(merchant: "未知商戶", categoryRaw: "餐飲", accountName: "現金")
        XCTAssertNil(FeatureStore.learned(for: "未知商戶"))
        FeatureStore.learn(merchant: "  ", categoryRaw: "餐飲", accountName: "現金")
        XCTAssertNil(FeatureStore.learned(for: ""))
        // 戶口名有「|」都解析得返。
        FeatureStore.learn(merchant: "茶餐廳", categoryRaw: "餐飲", accountName: "現金|屋企")
        XCTAssertEqual(FeatureStore.learned(for: "茶餐廳")?.categoryRaw, "餐飲")
        XCTAssertEqual(FeatureStore.learned(for: "茶餐廳")?.accountName, "現金|屋企")
        // 刪除 trim／大小寫唔敏感。
        FeatureStore.learn(merchant: "MTR", categoryRaw: "交通", accountName: "八達通")
        XCTAssertNotNil(FeatureStore.learned(for: "mtr"))
        FeatureStore.removeLearned(merchant: " mtr ")
        XCTAssertNil(FeatureStore.learned(for: "MTR"))
    }

    @MainActor
    func testRound3MerchantLearningRenameCustomCategory() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
        let transaction = txn(date(2026, 12, 1), merchant: "拼多多", amountMinor: 5000,
                              category: .other, fingerprint: "learn-rename",
                              customCategoryName: "舊分類")
        context.insert(transaction)
        try context.save()
        FeatureStore.learn(merchant: "拼多多", categoryRaw: "舊分類", accountName: "信用卡")
        FeatureStore.renameCustomCategory(from: "舊分類", to: "新分類", context: context)
        XCTAssertEqual(transaction.customCategoryName, "新分類")
        XCTAssertEqual(FeatureStore.learned(for: "拼多多")?.categoryRaw, "新分類")
        XCTAssertEqual(FeatureStore.learned(for: "拼多多")?.accountName, "信用卡")
    }

    // MARK: - Round 5：LocalAI 本機問答 HK 場景（固定「今日」2026-12-13）

    /// 合成 HK 帳本：今個月支出 HKD 708、收入 HKD 30,228；上個月支出 HKD 350。
    /// 含信用卡還款／八達通增值轉賬、惠康退款（收入方向）、待確認、
    /// 垃圾桶（待確認＋已確認各一筆）——全部唔可以入支出總額。
    private func round5Seed() -> [LedgerTransaction] {
        [
            // 上個月（2026-11）：支出 350、薪金 30,000
            txn(date(2026, 11, 5), merchant: "惠康", amountMinor: 20000, fingerprint: "r5-nov-wellcome"),
            txn(date(2026, 11, 6), merchant: "麥當勞", amountMinor: 10000,
                category: .dining, fingerprint: "r5-nov-mcd"),
            txn(date(2026, 11, 7), merchant: "港鐵", amountMinor: 5000,
                category: .transport, accountName: "八達通", fingerprint: "r5-nov-mtr"),
            txn(date(2026, 11, 10), merchant: "公司", amountMinor: 3000000,
                direction: .income, category: .salary, accountName: "銀行",
                fingerprint: "r5-nov-salary"),
            // 今個月（2026-12）支出：超市 350（惠康 128＋「惠康 」72 trim 合併、百佳 150）
            txn(date(2026, 12, 2), merchant: "惠康", amountMinor: 12800, fingerprint: "r5-wellcome-1"),
            txn(date(2026, 12, 3), merchant: "惠康 ", amountMinor: 7200, fingerprint: "r5-wellcome-2"),
            txn(date(2026, 12, 5), merchant: "百佳", amountMinor: 15000, fingerprint: "r5-parknshop"),
            // 餐飲 210、交通 45、訂閱 78、便利店 25
            txn(date(2026, 12, 6), merchant: "麥當勞", amountMinor: 5800,
                category: .dining, fingerprint: "r5-mcd-1"),
            txn(date(2026, 12, 7), merchant: "譚仔三哥", amountMinor: 6200,
                category: .dining, fingerprint: "r5-tamjai"),
            txn(date(2026, 12, 8), merchant: "港鐵", amountMinor: 4500,
                category: .transport, accountName: "八達通", fingerprint: "r5-mtr"),
            txn(date(2026, 12, 9), merchant: "Netflix", amountMinor: 7800,
                category: .subscription, fingerprint: "r5-netflix"),
            txn(date(2026, 12, 12), merchant: "茶餐廳", amountMinor: 4800,
                category: .dining, accountName: "現金", fingerprint: "r5-yesterday"),
            txn(date(2026, 12, 13, hour: 9), merchant: "7-Eleven", amountMinor: 2500,
                category: .convenience, accountName: "八達通", fingerprint: "r5-today-711"),
            txn(date(2026, 12, 13, hour: 10), merchant: "麥當勞", amountMinor: 4200,
                category: .dining, accountName: "八達通", fingerprint: "r5-today-mcd"),
            // 今個月收入 30,228：薪金 30,000＋惠康退款 28＋今日 FPS 收款 200
            txn(date(2026, 12, 11), merchant: "公司", amountMinor: 3000000,
                direction: .income, category: .salary, accountName: "銀行",
                fingerprint: "r5-salary"),
            txn(date(2026, 12, 11), merchant: "惠康", amountMinor: 2800,
                direction: .income, fingerprint: "r5-refund"),
            txn(date(2026, 12, 13, hour: 11), merchant: "朋友", amountMinor: 20000,
                direction: .income, category: .social, accountName: "銀行",
                fingerprint: "r5-today-fps"),
            // 轉賬唔計支出／收入：信用卡還款 2,000、八達通增值 100
            txn(date(2026, 12, 10), merchant: "信用卡還款", amountMinor: 200000,
                direction: .transfer, category: .other, accountName: "銀行",
                fingerprint: "r5-repayment", destinationAccount: "信用卡"),
            txn(date(2026, 12, 10), merchant: "八達通", amountMinor: 10000,
                direction: .transfer, category: .transport, accountName: "銀行",
                fingerprint: "r5-topup", destinationAccount: "八達通"),
            // 待確認 2 筆唔計支出；垃圾桶待確認＋已確認都唔計任何總額
            txn(date(2026, 12, 1), merchant: "HKTVmall", amountMinor: 30000,
                category: .shopping, status: .pending, fingerprint: "r5-pending-1"),
            txn(date(2026, 12, 13, hour: 11), merchant: "Keeta", amountMinor: 11000,
                category: .dining, status: .pending, fingerprint: "r5-pending-2"),
            txn(date(2026, 12, 13, hour: 11), merchant: "拼多多", amountMinor: 99900,
                category: .shopping, status: .pending, fingerprint: "r5-pending-trashed",
                trashed: true),
            txn(date(2026, 12, 13, hour: 11), merchant: "百佳", amountMinor: 88800,
                fingerprint: "r5-confirmed-trashed", trashed: true)
        ]
    }

    private var round5Now: Date { date(2026, 12, 13) }

    private func round5Answer(_ question: String,
                              transactions: [LedgerTransaction]? = nil) -> String {
        LocalAIAnswer.answer(question: question,
                             transactions: transactions ?? round5Seed(),
                             now: round5Now)
    }

    func testRound5LocalAIMonthTodayTopCategoryZh() {
        // 今個月：支出 708（退款 28 唔扣支出、入收入 30,228；轉賬／待確認／垃圾桶排除）
        let month = round5Answer("今個月使咗幾多？")
        XCTAssertTrue(month.contains("HKD 708.00"), "實際：\(month)")
        XCTAssertTrue(month.contains("HKD 30,228.00"), "實際：\(month)")
        XCTAssertTrue(round5Answer("呢個月洗咗幾多").contains("HKD 708.00"))
        // 今日：7-Eleven 25＋麥當勞 42＝67；今日餐飲 42；今日收入 FPS 200
        XCTAssertTrue(round5Answer("今日使咗幾多？").contains("HKD 67.00"))
        XCTAssertTrue(round5Answer("今日餐飲使咗幾多？").contains("HKD 42.00"))
        let todayIncome = round5Answer("今日收入幾多？")
        XCTAssertTrue(todayIncome.contains("HKD 200.00"), "實際：\(todayIncome)")
        XCTAssertTrue(todayIncome.contains("HKD 133.00"), "實際：\(todayIncome)")
        // 今日邊度使最多要收窄到今日（餐飲 42），唔係今個月超市 350
        let todayTop = round5Answer("今日邊度使最多？")
        XCTAssertTrue(todayTop.contains("餐飲") && todayTop.contains("HKD 42.00"),
                      "實際：\(todayTop)")
        // 邊度使最多：超市總額 350；分類總額：餐飲 210 共 4 筆
        let top = round5Answer("邊度使最多？")
        XCTAssertTrue(top.contains("超市") && top.contains("HKD 350.00"), "實際：\(top)")
        let dining = round5Answer("今個月餐飲使咗幾多？")
        XCTAssertTrue(dining.contains("HKD 210.00") && dining.contains("4 筆"),
                      "實際：\(dining)")
        // 邊日使最多：12 月 5 號百佳 150
        XCTAssertTrue(round5Answer("邊日使最多？").contains("HKD 150.00"))
        for question in ["今個月使咗幾多？", "今日使咗幾多？", "邊度使最多？", "邊日使最多？"] {
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
    }

    func testRound5LocalAILastMonthAndComparisonZh() {
        let last = round5Answer("上個月使咗幾多？")
        XCTAssertTrue(last.contains("HKD 350.00") && last.contains("HKD 30,000.00"),
                      "實際：\(last)")
        let lastTop = round5Answer("上個月邊度使最多？")
        XCTAssertTrue(lastTop.contains("超市") && lastTop.contains("HKD 200.00"),
                      "實際：\(lastTop)")
        // 比較：708 vs 350，多 358（+102.3%），升得最多超市 +150
        for question in ["同上個月比點？", "比起上個月點？", "同上個月比較下"] {
            let answer = round5Answer(question)
            XCTAssertTrue(answer.contains("HKD 708.00") && answer.contains("HKD 350.00")
                          && answer.contains("HKD 358.00") && answer.contains("102.3%"),
                          "問題「\(question)」實際：\(answer)")
            XCTAssertTrue(answer.contains("超市") && answer.contains("HKD 150.00"),
                          "問題「\(question)」實際：\(answer)")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        // 上個月冇支出：唔好答 +0.0%
        let onlyThisMonth = [txn(date(2026, 12, 2), amountMinor: 10000, fingerprint: "r5-only")]
        let answer = round5Answer("同上個月比點？", transactions: onlyThisMonth)
        XCTAssertTrue(answer.contains("上個月未有支出"), "實際：\(answer)")
        XCTAssertFalse(answer.contains("0.0%"), "實際：\(answer)")
    }

    func testRound5LocalAIBudgetRemainingZh() {
        UserDefaults.standard.set(1000.0, forKey: "monthlyBudgetHKD")
        // 「仲可以洗幾多」冇「剩」字都要答剩額 292，唔係只答百分比
        for question in ["預算仲可以洗幾多？", "仲可以洗幾多？", "預算仲剩幾多？"] {
            let answer = round5Answer(question)
            XCTAssertTrue(answer.contains("HKD 292.00"), "問題「\(question)」實際：\(answer)")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        // 問已用百分比照舊
        let used = round5Answer("預算用咗幾多？")
        XCTAssertTrue(used.contains("70.8%") && used.contains("HKD 1,000.00"),
                      "實際：\(used)")
        // 超支：預算 500，支出 708，超 208
        UserDefaults.standard.set(500.0, forKey: "monthlyBudgetHKD")
        XCTAssertTrue(round5Answer("預算仲可以洗幾多？").contains("超支 HKD 208.00"))
        // 未設定預算：講明未設定＋今個月支出
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
        let unset = round5Answer("仲可以洗幾多？")
        XCTAssertTrue(unset.contains("未設定") && unset.contains("HKD 708.00"),
                      "實際：\(unset)")
    }

    func testRound5LocalAISubscriptionCountAndTotalZh() {
        var yearly = RecurringRule(merchant: "年費保險", amountMinor: 120000)
        yearly.frequencyRaw = "yearly"
        var disabled = RecurringRule(merchant: "已停用訂閱", amountMinor: 99900)
        disabled.enabled = false
        var incomeRule = RecurringRule(merchant: "定期收入", amountMinor: 50000)
        incomeRule.directionRaw = "income"
        FeatureStore.recurringRules = [
            RecurringRule(merchant: "Netflix", amountMinor: 7800),
            RecurringRule(merchant: "Spotify", amountMinor: 5800),
            yearly, disabled, incomeRule
        ]
        // 每月等值 78＋58＋1200/12＝236；總數 3（停用／收入規則唔計）；實際支出 78
        for question in ["訂閱總數幾多？", "訂閱每月幾多？", "我有幾多個訂閱？"] {
            let answer = round5Answer(question)
            XCTAssertTrue(answer.contains("HKD 236.00") && answer.contains("共 3 個訂閱")
                          && answer.contains("HKD 78.00"),
                          "問題「\(question)」實際：\(answer)")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
    }

    func testRound5LocalAIPendingNetAssetsIncomeZh() {
        // 待確認 2 筆：垃圾桶嗰筆待確認唔計；「今日」唔可以搶走待確認意圖
        for question in ["有幾多待確認？", "有幾多未確認交易？", "今日有幾多待確認？"] {
            let answer = round5Answer(question)
            XCTAssertTrue(answer.contains("2 筆待確認"), "問題「\(question)」實際：\(answer)")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        // 淨資產：期初 10,050＋全部收入 60,228−全部支出 1,058＝69,220（轉賬中性）
        FeatureStore.openingBalances = ["銀行": 1000000, "八達通": 5000]
        XCTAssertTrue(round5Answer("淨資產幾多？").contains("HKD 69,220.00"))
        // 收入：30,228，支出 708，結餘 29,520
        let income = round5Answer("今個月收入幾多？")
        XCTAssertTrue(income.contains("HKD 30,228.00") && income.contains("HKD 29,520.00"),
                      "實際：\(income)")
        XCTAssertTrue(round5Answer("今個月出糧幾多？").contains("HKD 30,228.00"))
        // 薪金分類係收入：唔可以答「薪金支出 0」
        let salary = round5Answer("今個月薪金幾多？")
        XCTAssertTrue(salary.contains("收入 HKD 30,000.00"), "實際：\(salary)")
        XCTAssertFalse(salary.contains("支出 HKD 0.00"), "實際：\(salary)")
    }

    func testRound5LocalAIBiggestAndMerchantRankingZh() {
        // 最大一筆：百佳 150（轉賬 2,000、待確認、垃圾桶 888 全部排除）
        for question in ["最大一筆消費係咩？", "最大嗰筆係邊筆？", "邊間商戶最大一筆？"] {
            let answer = round5Answer(question)
            XCTAssertTrue(answer.contains("百佳") && answer.contains("HKD 150.00"),
                          "問題「\(question)」實際：\(answer)")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        // 分類內最大一筆：餐飲譚仔三哥 62，唔係餐飲總額 210
        let diningBiggest = round5Answer("餐飲最大一筆係邊筆？")
        XCTAssertTrue(diningBiggest.contains("譚仔三哥")
                      && diningBiggest.contains("HKD 62.00"), "實際：\(diningBiggest)")
        // 最大一筆收入：公司薪金 30,000
        let incomeBiggest = round5Answer("最大一筆收入係咩？")
        XCTAssertTrue(incomeBiggest.contains("公司")
                      && incomeBiggest.contains("HKD 30,000.00"), "實際：\(incomeBiggest)")
        // 邊間商戶使最多：「惠康 」trim 後同「惠康」合併 200，贏百佳 150；
        // 惠康退款 28 係收入，唔扣支出排行
        let topMerchant = round5Answer("邊間商戶使最多？")
        XCTAssertTrue(topMerchant.contains("惠康") && topMerchant.contains("HKD 200.00"),
                      "實際：\(topMerchant)")
        // 商戶排行頭五名次序：惠康 200、百佳 150、麥當勞 100、Netflix 78、譚仔三哥 62
        let ranking = round5Answer("商戶排行")
        let expectedOrder = ["惠康", "百佳", "麥當勞", "Netflix", "譚仔三哥"]
        var positions: [Int] = []
        for merchant in expectedOrder {
            let position = ranking.range(of: merchant).map {
                ranking.distance(from: ranking.startIndex, to: $0.lowerBound)
            }
            XCTAssertNotNil(position, "排行欠 \(merchant)，實際：\(ranking)")
            positions.append(position ?? -1)
        }
        XCTAssertEqual(positions, positions.sorted(), "排行次序錯，實際：\(ranking)")
        XCTAssertTrue(ranking.contains("HKD 100.00") && ranking.contains("HKD 62.00"),
                      "實際：\(ranking)")
        XCTAssertFalse(ranking.contains("茶餐廳"), "頭五名唔應有第六名，實際：\(ranking)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "商戶排行"))
    }

    func testRound5LocalAITodayExcludesFuture() {
        // 聽日（未來日期）交易唔可以當今日支出／今日最大一筆
        let transactions = [
            txn(date(2026, 12, 12), merchant: "茶餐廳", amountMinor: 2000,
                category: .dining, fingerprint: "r5-future-yesterday"),
            txn(date(2026, 12, 13, hour: 9), merchant: "7-Eleven", amountMinor: 1000,
                category: .convenience, fingerprint: "r5-future-today"),
            txn(date(2026, 12, 14), merchant: "壽司郎", amountMinor: 50000,
                category: .dining, fingerprint: "r5-future-tomorrow")
        ]
        XCTAssertTrue(round5Answer("今日使咗幾多？", transactions: transactions)
            .contains("HKD 10.00"))
        let biggest = round5Answer("今日最大一筆係咩？", transactions: transactions)
        XCTAssertTrue(biggest.contains("7-Eleven") && biggest.contains("HKD 10.00"),
                      "實際：\(biggest)")
    }

    func testRound5LocalAIEnglishQuestions() {
        FeatureStore.appLanguage = "en"
        UserDefaults.standard.set(1000.0, forKey: "monthlyBudgetHKD")
        FeatureStore.openingBalances = ["銀行": 1000000, "八達通": 5000]
        FeatureStore.recurringRules = [
            RecurringRule(merchant: "Netflix", amountMinor: 7800),
            RecurringRule(merchant: "Spotify", amountMinor: 5800)
        ]
        let cases: [(question: String, expected: [String])] = [
            ("How much did I spend this month?", ["HKD 708.00", "HKD 30,228.00"]),
            ("How much did I spend last month?", ["HKD 350.00"]),
            ("Where did I spend the most?", ["Supermarket", "HKD 350.00"]),
            ("Which category did I spend most on?", ["Supermarket", "HKD 350.00"]),
            ("What is the biggest category this month?", ["Supermarket", "HKD 350.00"]),
            ("How much did I spend today?", ["HKD 67.00"]),
            ("How much did I spend on food this month?", ["Dining", "HKD 210.00"]),
            ("Compare this month to last month", ["HKD 708.00", "HKD 350.00", "102.3%"]),
            ("How much budget do I have left?", ["HKD 292.00"]),
            ("How much can I still spend?", ["HKD 292.00"]),
            ("How many subscriptions do I have?", ["2 subscriptions", "HKD 136.00"]),
            ("How many pending transactions?", ["2 pending"]),
            ("What are my net assets?", ["HKD 69,220.00"]),
            ("What is my net worth?", ["HKD 69,220.00"]),
            ("What was my largest expense this month?", ["百佳", "HKD 150.00"]),
            ("Which merchant did I spend most on?", ["惠康", "HKD 200.00"]),
            ("Top merchants this month", ["惠康", "百佳", "麥當勞"]),
            ("How much income did I get this month?", ["HKD 30,228.00", "HKD 29,520.00"]),
            ("How much salary did I get this month?", ["HKD 30,000.00"])
        ]
        for (question, expected) in cases {
            let answer = round5Answer(question)
            for fragment in expected {
                XCTAssertTrue(answer.contains(fragment),
                              "問題「\(question)」欠「\(fragment)」，實際：\(answer)")
            }
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        // 英文答案唔可以漏中文分類名
        XCTAssertFalse(round5Answer("Where did I spend the most?").contains("超市"))
        // 訂閱總數：2 個規則，實際支出 78
        let subscriptions = round5Answer("How many subscriptions do I have?")
        XCTAssertTrue(subscriptions.contains("2 subscriptions in total")
                      && subscriptions.contains("HKD 78.00"), "實際：\(subscriptions)")
        FeatureStore.appLanguage = "zh-Hant"
    }

    func testRound5LocalAIEnglishSubstringTrapsAndNonLedger() {
        // 英文字界：current≠rent、business≠bus、great/weather≠eat、learn≠earn
        let current = round5Answer("What is my current spending this month?")
        XCTAssertTrue(current.contains("HKD 708.00"), "實際：\(current)")
        XCTAssertFalse(current.contains("家居水電"), "實際：\(current)")
        let business = round5Answer("What are my business expenses this month?")
        XCTAssertTrue(business.contains("HKD 708.00"), "實際：\(business)")
        XCTAssertFalse(business.contains("交通"), "實際：\(business)")
        let great = round5Answer("Great, how much did I spend this month?")
        XCTAssertTrue(great.contains("HKD 708.00"), "實際：\(great)")
        for question in ["今日天氣點？", "What is the weather today?",
                         "I want to learn English", "八達通儲值點整？"] {
            XCTAssertFalse(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
    }

    func testRound5LocalAIEmptyDataAllQuestions() {
        // 零數據：每條問題都要有答案、係記帳問題，唔好 crash 或者答錯分支
        let questions = ["今個月使咗幾多？", "邊度使最多？", "今日使咗幾多？",
                         "同上個月比點？", "預算仲可以洗幾多？", "訂閱總數幾多？",
                         "有幾多待確認？", "淨資產幾多？", "最大一筆消費係咩？",
                         "商戶排行", "今個月收入幾多？", "邊日使最多？"]
        for question in questions {
            let answer = round5Answer(question, transactions: [])
            XCTAssertFalse(answer.isEmpty, question)
            XCTAssertTrue(answer.contains("0.00") || answer.contains("0 筆")
                          || answer.contains("未有") || answer.contains("未設定")
                          || answer.contains("一樣"),
                          "問題「\(question)」實際：\(answer)")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
    }
}
