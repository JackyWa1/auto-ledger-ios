import XCTest
@testable import AutoLedgerHK

/// Logic round2（合成資料，唔含真實個人資料）：
/// (1) 未來日期嘅已確認交易唔入現時結餘／淨資產／卡結欠，
///     referenceDate 到嗰日先計；邊界（== referenceDate）照計。
/// (2) 批次確認只揀唔使核對（needsReview == false）嘅待確認，
///     「請核對」／已確認／垃圾桶一律留低，FIFO 次序。
final class LogicRound2BalanceBatchTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "currentLedger",
        "openingBalances", "exchangeRates", "monthlyBudgetHKD"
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
        FeatureStore.hideBalances = false
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.currentLedger = "個人"
        FeatureStore.openingBalances = [:]
        UserDefaults.standard.removeObject(forKey: "exchangeRates")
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

    private func txn(
        _ createdAt: Date,
        amountMinor: Int = 10000,
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .confirmed,
        accountName: String = "銀行",
        destinationAccount: String = "",
        fingerprint: String = UUID().uuidString,
        needsReview: Bool = false,
        trashed: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: "測試商戶",
            category: .other,
            fingerprint: fingerprint,
            needsReview: needsReview,
            source: .manual,
            status: status,
            accountName: accountName
        )
        transaction.destinationAccount = destinationAccount
        transaction.isTrashed = trashed
        return transaction
    }

    // MARK: - 未來交易唔入現時結餘

    func testFutureConfirmedExcludedFromCurrentBalances() {
        let reference = date(2026, 12, 13)
        let transactions = [
            // 已發生：照計。
            txn(date(2026, 12, 12), amountMinor: 10000, fingerprint: "past-expense"),
            // 邊界：同 referenceDate 同一刻，當已發生照計。
            txn(reference, amountMinor: 5000, direction: .income,
                fingerprint: "boundary-income"),
            // 未來支出／收入／轉賬：全部唔入現時結餘。
            txn(date(2026, 12, 20), amountMinor: 99900, fingerprint: "future-expense"),
            txn(date(2026, 12, 21), amountMinor: 88800, direction: .income,
                fingerprint: "future-income"),
            txn(date(2026, 12, 22), amountMinor: 77700, direction: .transfer,
                destinationAccount: "八達通", fingerprint: "future-transfer")
        ]
        let opening = ["銀行": 100000]
        let balances = AccountBalanceCalculator.balanceMap(
            transactions: transactions, openingBalances: opening,
            referenceDate: reference)
        XCTAssertEqual(balances["銀行"], 100000 - 10000 + 5000)
        // 未來轉賬目的地唔會因為未發生嘅交易無端出現喺結餘表。
        XCTAssertNil(balances["八達通"])
        XCTAssertEqual(AccountBalanceCalculator.netAssets(
            transactions: transactions, openingBalances: opening,
            referenceDate: reference), 95000)

        // referenceDate 推到未來交易之後：全部自動計入。
        let later = AccountBalanceCalculator.balanceMap(
            transactions: transactions, openingBalances: opening,
            referenceDate: date(2026, 12, 31))
        XCTAssertEqual(later["銀行"], 100000 - 10000 + 5000 - 99900 + 88800 - 77700)
        XCTAssertEqual(later["八達通"], 77700)
    }

    func testFutureOnlyAccountAbsentUnlessKnownOrOpening() {
        let reference = date(2026, 12, 13)
        let transactions = [
            txn(date(2027, 1, 5), amountMinor: 30000, accountName: "未來戶口",
                fingerprint: "future-only")
        ]
        // 淨係未來交易嘅戶口唔出現；knownAccounts／期初有嘅照出現（結餘 0／期初）。
        let balances = AccountBalanceCalculator.balances(
            transactions: transactions,
            openingBalances: ["期初戶口": 12300],
            knownAccounts: ["已知戶口"],
            referenceDate: reference)
        let byName = Dictionary(uniqueKeysWithValues: balances.map { ($0.name, $0.balanceMinor) })
        XCTAssertNil(byName["未來戶口"])
        XCTAssertEqual(byName["期初戶口"], 12300)
        XCTAssertEqual(byName["已知戶口"], 0)
    }

    func testLocalAIAndSummaryUseReferenceDate() {
        let reference = date(2026, 12, 13)
        FeatureStore.openingBalances = ["銀行": 100000]
        let transactions = [
            txn(date(2026, 12, 12), amountMinor: 10000, fingerprint: "past"),
            txn(date(2026, 12, 25), amountMinor: 90000, fingerprint: "future")
        ]
        // LocalAI 用佢嘅 now 做 referenceDate，同戶口頁一致。
        let answer = LocalAIAnswer.answer(
            question: "淨資產幾多？", transactions: transactions, now: reference)
        XCTAssertTrue(answer.contains("HKD 900.00"), "實際：\(answer)")
        // AI 摘要同理：accountBalances 只計已發生。
        let summary = LocalAIAnswer.aiSummaryJSON(
            transactions: transactions, referenceDate: reference)
        XCTAssertTrue(summary.contains("\"銀行\":90000"), "實際：\(summary)")
    }

    func testCardOwedExcludesFutureDatedInStatementWindow() {
        // 截數 18、還款 28：12-13 參考，今期窗口 11-19 至 12-18，
        // 窗口入面 12-16 嘅未來支出未發生，唔入現時結欠。
        // GH326：唔用 12-12——上期還款日 11-28 啱啱逾期
        // 14 日，relevantDueDate 按既有逾期語義（FullFeature
        // testRepaymentOverdueWithinFourteenDays）仲指住上期，
        // 結欠計嘅係上期窗口，12-10 支出唔入，唔係未來
        // 支出邏輯錯。12-13 逾期 15 日跳今期先啱測呢度。
        let rule = CardRule(id: "lr2-card", name: "信用卡",
                            statementDay: 18, dueDay: 28)
        let transactions = [
            txn(date(2026, 12, 10), amountMinor: 20000, accountName: "信用卡",
                fingerprint: "past-spend"),
            txn(date(2026, 12, 16), amountMinor: 50000, accountName: "信用卡",
                fingerprint: "future-spend")
        ]
        XCTAssertEqual(CardRepaymentHelper.balanceMinor(
            rule: rule, transactions: transactions,
            reference: date(2026, 12, 13), calendar: calendar, ledgerName: "個人"), 20000)
        // 到 12-17（截數前、未來支出已發生）：兩筆都入結欠。
        XCTAssertEqual(CardRepaymentHelper.balanceMinor(
            rule: rule, transactions: transactions,
            reference: date(2026, 12, 17), calendar: calendar, ledgerName: "個人"), 70000)
    }

    // MARK: - 批次確認只揀唔使核對

    func testBatchConfirmableFiltersReviewConfirmedTrashedAndOrdersFIFO() {
        let transactions = [
            txn(date(2026, 12, 3), status: .pending, fingerprint: "c-ok"),
            txn(date(2026, 12, 1), status: .pending, fingerprint: "a-ok"),
            txn(date(2026, 12, 2), status: .pending, fingerprint: "b-review",
                needsReview: true),
            txn(date(2026, 12, 1, hour: 9), status: .confirmed,
                fingerprint: "confirmed"),
            txn(date(2026, 12, 1, hour: 10), status: .pending,
                fingerprint: "trashed", trashed: true),
            // 同一時間：fingerprint 定序，同 ordered 一致。
            txn(date(2026, 12, 3), status: .pending, fingerprint: "c-ok-2")
        ]
        let batch = PendingQueue.batchConfirmable(transactions)
        XCTAssertEqual(batch.map { $0.fingerprint }, ["a-ok", "c-ok", "c-ok-2"])
        // 「請核對」嗰筆仍然喺隊列，冇俾批次確認食咗。
        XCTAssertEqual(PendingQueue.ordered(transactions).map { $0.fingerprint },
                       ["a-ok", "b-review", "c-ok", "c-ok-2"])
    }

    func testBatchConfirmableEmptyWhenAllNeedReview() {
        let transactions = [
            txn(date(2026, 12, 1), status: .pending, fingerprint: "r1",
                needsReview: true),
            txn(date(2026, 12, 2), status: .pending, fingerprint: "r2",
                needsReview: true)
        ]
        XCTAssertTrue(PendingQueue.batchConfirmable(transactions).isEmpty)
        XCTAssertTrue(PendingQueue.batchConfirmable([]).isEmpty)
    }
}
