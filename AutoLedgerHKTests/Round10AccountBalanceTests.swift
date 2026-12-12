import XCTest
@testable import AutoLedgerHK

/// Round10 戶口結餘深挖（合成資料，唔含真實個人資料）。
///
/// 修咗嘅 bug（測試有對應回歸）：
/// (1) 三套結餘算法唔一致：期初戶口喺戶口頁消失、LocalAI 計埋；
///     未指定目的地轉賬成筆跳過，確認咗結餘唔郁、淨資產虛高。
/// (2) 信用卡還款訊息來源推斷做信用卡、目的地空，欠款永遠唔減；
///     銀包增值目的地空；八達通銀行自動增值寫死信用卡來源。
/// (3) 卡結欠唔扣退款／截數後部分還款，唔計信用卡增值八達通，
///     banner 顯示全額會還多咗。
/// (4) Widget 今日支出計埋聽日、待確認計埋垃圾桶；KRW 當兩位小數。
/// (5) AUD 等月結單貨幣冇匯率當 1.0；"jpy" 小寫當兩位小數。
/// (6) 期初結餘打錯字當 0 清走舊值；別名 key 儲存後雙計。
/// (7) LocalAI 答唔到「八達通仲有幾多／信用卡欠幾多」。
final class Round10AccountBalanceTests: XCTestCase {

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
        currencyCode: String = "HKD",
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .confirmed,
        accountName: String = "信用卡",
        destinationAccount: String = "",
        fingerprint: String = UUID().uuidString,
        trashed: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: "測試商戶",
            category: .other,
            fingerprint: fingerprint,
            source: .manual,
            status: status,
            accountName: accountName
        )
        transaction.destinationAccount = destinationAccount
        transaction.isTrashed = trashed
        return transaction
    }

    // MARK: - 統一結餘算法

    func testOpeningOnlyAccountAppearsAndNetMatchesLocalAI() {
        // 期初有「渣打銀行」但未有交易、唔係 preset：三處都要計。
        FeatureStore.openingBalances = ["渣打銀行": 500000, "信用卡": -200000]
        let transactions = [
            txn(date(2026, 12, 1), amountMinor: 10000, accountName: "現金")
        ]
        let balances = AccountBalanceCalculator.balanceMap(transactions: transactions)
        XCTAssertEqual(balances["渣打銀行"], 500000)
        XCTAssertEqual(balances["信用卡"], -200000)
        XCTAssertEqual(balances["現金"], -10000)
        XCTAssertEqual(AccountBalanceCalculator.netAssets(transactions: transactions), 290000)
        let answer = LocalAIAnswer.answer(question: "淨資產幾多？", transactions: transactions)
        XCTAssertTrue(answer.contains("HKD 2,900.00"), "實際：\(answer)")
        let summary = LocalAIAnswer.aiSummaryJSON(transactions: transactions)
        XCTAssertTrue(summary.contains("\"渣打銀行\":500000"), "實際：\(summary)")
    }

    func testTransferSemanticsExternalSelfAndDoubleSided() {
        let transactions = [
            // 未指定目的地：轉出外部，來源照扣，淨資產減少。
            txn(date(2026, 12, 1), amountMinor: 30000, direction: .transfer,
                accountName: "銀行", fingerprint: "external"),
            // 自己轉俾自己：淨額零。
            txn(date(2026, 12, 2), amountMinor: 99900, direction: .transfer,
                accountName: "銀行", destinationAccount: "銀行", fingerprint: "self"),
            // 雙邊：信用卡增值八達通。
            txn(date(2026, 12, 3), amountMinor: 10000, direction: .transfer,
                accountName: "信用卡", destinationAccount: "八達通", fingerprint: "topup"),
            // 待確認／垃圾桶唔計。
            txn(date(2026, 12, 4), amountMinor: 50000, direction: .transfer,
                status: .pending, accountName: "銀行",
                destinationAccount: "現金", fingerprint: "pending"),
            txn(date(2026, 12, 5), amountMinor: 50000, accountName: "銀行",
                fingerprint: "trashed", trashed: true)
        ]
        let balances = AccountBalanceCalculator.balanceMap(
            transactions: transactions, openingBalances: ["銀行": 100000])
        XCTAssertEqual(balances["銀行"], 70000)
        XCTAssertEqual(balances["信用卡"], -10000)
        XCTAssertEqual(balances["八達通"], 10000)
        XCTAssertNil(balances["現金"])
        XCTAssertEqual(AccountBalanceCalculator.netAssets(
            transactions: transactions, openingBalances: ["銀行": 100000]), 70000)
    }

    func testAccountAliasesMergeAndOpeningKeysSum() {
        let transactions = [
            txn(date(2026, 12, 1), amountMinor: 5000, accountName: " Cash "),
            txn(date(2026, 12, 2), amountMinor: 3000, direction: .income,
                accountName: "payme"),
            txn(date(2026, 12, 3), amountMinor: 2000, accountName: "")
        ]
        let balances = AccountBalanceCalculator.balanceMap(
            transactions: transactions,
            openingBalances: ["現金": 10000, "Cash": 5000, "PayMe": 1000])
        XCTAssertEqual(balances["現金"], 10000 + 5000 - 5000 - 2000)
        XCTAssertEqual(balances["PayMe"], 1000 + 3000)
        XCTAssertNil(balances["Cash"])
        XCTAssertNil(balances["payme"])
        // 期初讀寫別名：讀到加總，寫入清走別名唔雙計。
        XCTAssertEqual(AccountBalanceCalculator.openingMinor(
            forAccount: "現金", openingBalances: ["現金": 10000, "Cash": 5000]), 15000)
        let updated = AccountBalanceCalculator.updatedOpeningBalances(
            ["現金": 10000, "Cash": 5000, "銀行": 700], account: "Cash", minor: 20000)
        XCTAssertEqual(updated, ["現金": 20000, "銀行": 700])
    }

    func testKnownAccountsListedAtZeroAndSortStable() {
        let balances = AccountBalanceCalculator.balances(
            transactions: [], openingBalances: [:],
            knownAccounts: AccountBalanceCalculator.presetAccounts + ["自訂戶口", "Cash"])
        XCTAssertEqual(balances.count, AccountBalanceCalculator.presetAccounts.count + 1)
        XCTAssertTrue(balances.allSatisfy { $0.balanceMinor == 0 })
    }

    func testMultiCurrencyBalancesAndNegativeOpening() {
        // 顯示 USD：期初信用卡欠 HKD 7,800 → USD -100.00；
        // JPY 支出 10,000（HKD 520）→ USD -66.67（逐筆換算捨入）。
        FeatureStore.displayCurrency = "USD"
        let balances = AccountBalanceCalculator.balanceMap(
            transactions: [
                txn(date(2026, 12, 1), amountMinor: 10000, currencyCode: "JPY",
                    accountName: "信用卡")
            ],
            openingBalances: ["信用卡": -780000, "銀行": 780000])
        XCTAssertEqual(balances["銀行"], 100000)
        XCTAssertEqual(balances["信用卡"], -100000 - 6667)
    }

    // MARK: - 期初結餘解析

    func testOpeningBalanceParser() {
        XCTAssertEqual(OpeningBalanceParser.parseMinor(""), 0)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("0.00"), 0)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("-5,000.50"), -500050)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("−5000"), -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("(5,000.50)"), -500050)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("+1,234"), 123400)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("HK$ 888.8"), 88880)
        XCTAssertNil(OpeningBalanceParser.parseMinor("abc"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("inf"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("-"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("999999999999999999999"))
    }

    // MARK: - Parser 轉賬來源／目的地

    func testParserRepaymentAndWalletTopUpAccounts() {
        guard case .transaction(let repayment) = BankMessageParser.parse(
            "HSBC信用卡還款 HKD 5,000.00 已扣賬") else {
            XCTFail("還款應該解析到交易"); return
        }
        XCTAssertEqual(repayment.direction, .transfer)
        XCTAssertEqual(repayment.accountName, "銀行")
        XCTAssertEqual(repayment.destinationAccount, "信用卡")

        guard case .transaction(let payme) = BankMessageParser.parse(
            "PayMe 增值 HKD 500.00 成功") else {
            XCTFail("PayMe 增值應該解析到交易"); return
        }
        XCTAssertEqual(payme.direction, .transfer)
        XCTAssertEqual(payme.destinationAccount, "PayMe")
        XCTAssertEqual(payme.accountName, "銀行")
    }

    func testOctopusTopUpSourceEvidence() {
        // 銀行戶口自動增值：來源銀行，唔好寫死信用卡。
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "八達通", message: "銀行戶口自動增值八達通 HKD 250")?.source, "銀行")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "八達通", message: "現金增值八達通 HKD 100")?.source, "現金")
        // Mox／Wallet 點卡：來源信用卡。
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "OCL*OCTOPUS", message: "Mox 消費 HKD 100")?.source, "信用卡")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "八達通", message: "增值 +HK$100")?.destination, "八達通")
    }

    // MARK: - 信用卡結欠

    func testCardOwedRefundsTopUpAndPartialRepayment() {
        // 截數 10、還款 21；參考 12-15：窗口 11-11 至 12-10。
        let rule = CardRule(id: "r10-card", name: "信用卡", statementDay: 10, dueDay: 21)
        let transactions = [
            txn(date(2026, 11, 20), amountMinor: 100000, accountName: "信用卡",
                fingerprint: "spend"),
            // 信用卡增值八達通：轉出都係結欠。
            txn(date(2026, 11, 21), amountMinor: 10000, direction: .transfer,
                accountName: "信用卡", destinationAccount: "八達通",
                fingerprint: "octopus-topup"),
            // 同期退款扣減。
            txn(date(2026, 11, 22), amountMinor: 5000, direction: .income,
                accountName: "信用卡", fingerprint: "refund"),
            // 截數前還款係還上期，唔扣今期。
            txn(date(2026, 11, 25), amountMinor: 99900, direction: .transfer,
                accountName: "銀行", destinationAccount: "信用卡",
                fingerprint: "prev-repayment"),
            // 截數後部分還款扣減剩餘結欠。
            txn(date(2026, 12, 12), amountMinor: 40000, direction: .transfer,
                accountName: "銀行", destinationAccount: "信用卡",
                fingerprint: "partial-repayment"),
            // 截數後新消費屬下期，唔計。
            txn(date(2026, 12, 13), amountMinor: 77700, accountName: "信用卡",
                fingerprint: "next-cycle")
        ]
        XCTAssertEqual(CardRepaymentHelper.balanceMinor(
            rule: rule, transactions: transactions,
            reference: date(2026, 12, 15), calendar: calendar),
            100000 + 10000 - 5000 - 40000)
        // 全額還清（再入一筆剩餘金額）→ 結欠零，banner 唔再顯示。
        let paid = transactions + [
            txn(date(2026, 12, 14), amountMinor: 65000, direction: .transfer,
                accountName: "現金", destinationAccount: "信用卡",
                fingerprint: "full-repayment")
        ]
        XCTAssertEqual(CardRepaymentHelper.balanceMinor(
            rule: rule, transactions: paid,
            reference: date(2026, 12, 15), calendar: calendar), 0)
    }

    func testCardOwedFloorZeroWhenRefundExceedsSpend() {
        let rule = CardRule(id: "r10-floor", name: "信用卡", statementDay: 10, dueDay: 21)
        let transactions = [
            txn(date(2026, 11, 20), amountMinor: 10000, accountName: "信用卡"),
            txn(date(2026, 11, 21), amountMinor: 30000, direction: .income,
                accountName: "信用卡")
        ]
        XCTAssertEqual(CardRepaymentHelper.balanceMinor(
            rule: rule, transactions: transactions,
            reference: date(2026, 12, 15), calendar: calendar), 0)
    }

    // MARK: - Widget

    func testWidgetFiguresTodayBoundsTrashAndLedger() {
        let reference = date(2026, 12, 13, hour: 15)
        let transactions = [
            txn(date(2026, 12, 13, hour: 9), amountMinor: 10000, fingerprint: "today"),
            txn(date(2026, 12, 14, hour: 9), amountMinor: 99900, fingerprint: "tomorrow"),
            txn(date(2026, 12, 12, hour: 23), amountMinor: 88800, fingerprint: "yesterday"),
            txn(date(2026, 12, 13, hour: 10), amountMinor: 5000,
                status: .pending, fingerprint: "pending"),
            txn(date(2026, 12, 13, hour: 11), amountMinor: 5000,
                status: .pending, fingerprint: "pending-trashed", trashed: true)
        ]
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: reference, calendar: calendar)
        XCTAssertEqual(figures.todayExpenseMinor, 10000)
        XCTAssertEqual(figures.pendingCount, 1)
    }

    // MARK: - 多幣種

    func testFallbackRatesForStatementCurrencies() {
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "AUD"), 50000)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "SGD"), 58000)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 10000, currencyCode: "MOP"), 9700)
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 100000, currencyCode: "TWD"), 25000)
    }

    func testCurrencyCodeCaseNormalization() {
        XCTAssertEqual(LedgerTransaction.format(amountMinor: 10000, currencyCode: "jpy"), "JPY 10,000")
        XCTAssertEqual(LedgerTransaction.format(amountMinor: 45000, currencyCode: "krw"), "KRW 45,000")
        FeatureStore.displayCurrency = " jpy "
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 5200, currencyCode: "HKD"), 1000)
    }

    // MARK: - LocalAI 戶口問題

    func testLocalAIAccountBalanceQuestions() {
        FeatureStore.openingBalances = ["八達通": 25050, "信用卡": -100000]
        let transactions = [
            txn(date(2026, 12, 1), amountMinor: 1250, accountName: "八達通"),
            txn(date(2026, 12, 2), amountMinor: 20000, accountName: "信用卡")
        ]
        let octopus = LocalAIAnswer.answer(
            question: "八達通仲有幾多？", transactions: transactions)
        XCTAssertTrue(octopus.contains("HKD 238.00"), "實際：\(octopus)")
        let card = LocalAIAnswer.answer(
            question: "信用卡欠幾多？", transactions: transactions)
        XCTAssertTrue(card.contains("欠款"), "實際：\(card)")
        XCTAssertTrue(card.contains("HKD 1,200.00"), "實際：\(card)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "八達通結餘幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "信用卡欠幾多？"))
        // 隱藏結餘：金額遮罩。
        FeatureStore.hideBalances = true
        let masked = LocalAIAnswer.answer(
            question: "八達通仲有幾多？", transactions: transactions)
        XCTAssertTrue(masked.contains("****"), "實際：\(masked)")
        XCTAssertFalse(masked.contains("238"), "實際：\(masked)")
    }

    func testLocalAITotalAssetsBreakdown() {
        FeatureStore.openingBalances = ["銀行": 100000, "信用卡": -30000]
        let answer = LocalAIAnswer.answer(question: "總資產幾多？", transactions: [])
        XCTAssertTrue(answer.contains("總資產 HKD 1,000.00"), "實際：\(answer)")
        XCTAssertTrue(answer.contains("負債 HKD 300.00"), "實際：\(answer)")
        XCTAssertTrue(answer.contains("淨資產 HKD 700.00"), "實際：\(answer)")
    }
}
