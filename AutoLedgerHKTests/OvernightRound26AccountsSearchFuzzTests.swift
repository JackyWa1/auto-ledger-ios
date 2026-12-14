import XCTest
@testable import AutoLedgerHK

/// Overnight round26：帳戶／轉帳／結餘／搜尋／標籤／月曆 fuzz。
/// 簡繁 folding 以前缺席——「现金／转账／麦当劳」搜唔到繁體
/// 儲存、「转帐」方向標籤對唔上香港寫法「轉賬」、簡體戶口／
/// 帳本同繁體拆開計；DailyTotals／商戶排行普通加法溢出、
/// 商戶 key 只 lowercased 拆開全形／重音／簡繁寫法；標籤
/// 內部連續空白變兩個標籤。轉帳雙計／未來交易／月曆總額
/// 係驗證既有規格（結餘唔計未來、月總額包月內未來）。
final class OvernightRound26AccountsSearchFuzzTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency",
        "currentLedger", "ledgerNames", "openingBalances",
        "exchangeRates", "allTags", "transactionTags"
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

    private var hkCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12) -> Date {
        hkCalendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    private func txn(fingerprint: String,
                     createdAt: Date? = nil,
                     amountMinor: Int = 10_000,
                     direction: TransactionDirection = .expense,
                     merchant: String = "商戶",
                     category: ExpenseCategory = .dining,
                     accountName: String = "現金",
                     destination: String = "",
                     ledgerName: String = "個人") -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt ?? date(2026, 12, 10),
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: accountName)
        transaction.destinationAccount = destination
        transaction.ledgerName = ledgerName
        return transaction
    }

    private func search(_ transactions: [LedgerTransaction],
                        _ query: String) -> [LedgerTransaction] {
        LedgerFilter.apply(
            transactions, searchText: query, category: "全部",
            account: "全部", directionLabel: "全部", tag: "全部",
            tagsFor: { _ in [] }, includeAmount: true)
    }

    // MARK: - 簡繁／異體搜尋

    func testSimplifiedAndVariantSearchMatchesTraditionalStorage() {
        let expense = txn(fingerprint: "e", merchant: "麥當勞",
                          accountName: "現金")
        let transfer = txn(fingerprint: "t", direction: .transfer,
                           merchant: "增值", category: .other,
                           accountName: "銀行",
                           destination: "八達通")
        let all = [expense, transfer]
        XCTAssertEqual(search(all, "麦当劳").map(\.fingerprint), ["e"])
        XCTAssertEqual(search(all, "现金").map(\.fingerprint), ["e"])
        XCTAssertEqual(search(all, "餐饮").map(\.fingerprint), ["e"])
        // 簡體「转账」同香港寫法「轉賬」都要中方向標籤「轉帳」。
        XCTAssertEqual(search(all, "转账").map(\.fingerprint), ["t"])
        XCTAssertEqual(search(all, "轉賬").map(\.fingerprint), ["t"])
        XCTAssertEqual(search(all, "银行").map(\.fingerprint), ["t"])
        XCTAssertEqual(search(all, "八达通").map(\.fingerprint), ["t"])
        // 分類篩選簡體一樣中。
        let byCategory = LedgerFilter.apply(
            all, searchText: "", category: "餐饮", account: "全部",
            directionLabel: "全部", tag: "全部",
            tagsFor: { _ in [] }, includeAmount: true)
        XCTAssertEqual(byCategory.map(\.fingerprint), ["e"])
        XCTAssertEqual(DisplayNames.english("现金"), "Cash")
        XCTAssertEqual(DisplayNames.english(" 現金 "), "Cash")
    }

    func testSimplifiedAccountAndLedgerIdentityMerge() {
        // 簡體戶口同 preset 合併，唔拆兩行結餘。
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("现金"), "現金")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("银行"), "銀行")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("八达通卡"), "八達通")
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount("汇丰", "匯豐"))
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(fingerprint: "a", amountMinor: 3_000,
                    accountName: "汇丰"),
                txn(fingerprint: "b", amountMinor: 2_000,
                    accountName: "匯豐")
            ],
            openingBalances: ["现金": 100_000],
            knownAccounts: ["現金"],
            referenceDate: date(2026, 12, 15))
        XCTAssertEqual(balances.first { $0.name == "現金" }?.balanceMinor,
                       100_000)
        let hsbc = balances.filter {
            AccountBalanceCalculator.matchesAccount($0.name, "匯豐")
        }
        XCTAssertEqual(hsbc.count, 1)
        XCTAssertEqual(hsbc.first?.balanceMinor, -5_000)
        // 帳本簡繁同一身份，唔拆兩個帳本。
        XCTAssertTrue(FeatureStore.ledgerMatches("个人", "個人"))
        XCTAssertEqual(
            FeatureStore.normalizedLedgers(["個人", "个人", "家庭"]),
            ["個人", "家庭"])
        XCTAssertEqual(
            LedgerStats.inLedger(
                [txn(fingerprint: "x", ledgerName: "个人"),
                 txn(fingerprint: "y", ledgerName: "家庭")],
                ledgerName: "個人").map(\.fingerprint),
            ["x"])
    }

    // MARK: - 轉帳唔雙計／未來交易

    func testTransferNeverDoubleCountsAndFutureExcludedFromBalance() {
        let reference = date(2026, 12, 15)
        let transactions = [
            txn(fingerprint: "exp", createdAt: date(2026, 12, 10),
                amountMinor: 10_000),
            txn(fingerprint: "inc", createdAt: date(2026, 12, 10),
                amountMinor: 50_000, direction: .income,
                accountName: "銀行"),
            txn(fingerprint: "tr", createdAt: date(2026, 12, 11),
                amountMinor: 20_000, direction: .transfer,
                accountName: "銀行", destination: "現金"),
            txn(fingerprint: "ext", createdAt: date(2026, 12, 11),
                amountMinor: 5_000, direction: .transfer,
                accountName: "現金", destination: ""),
            // 未來交易唔入現時結餘（到嗰日先計）。
            txn(fingerprint: "future-exp", createdAt: date(2026, 12, 20),
                amountMinor: 99_000),
            txn(fingerprint: "future-tr", createdAt: date(2026, 12, 20),
                amountMinor: 88_000, direction: .transfer,
                accountName: "銀行", destination: "現金")
        ]
        let balances = AccountBalanceCalculator.balances(
            transactions: transactions,
            openingBalances: ["現金": 100_000, "銀行": 100_000],
            referenceDate: reference)
        // 現金：100000 -10000 +20000 -5000；銀行：100000 +50000 -20000。
        XCTAssertEqual(balances.first { $0.name == "現金" }?.balanceMinor,
                       105_000)
        XCTAssertEqual(balances.first { $0.name == "銀行" }?.balanceMinor,
                       130_000)
        // 淨資產只俾收入／支出／轉出外部郁，內部轉帳淨額零。
        XCTAssertEqual(balances.reduce(0) { $0 + $1.balanceMinor }, 235_000)
        // 統計收入／支出唔包轉帳（唔雙計）。
        XCTAssertEqual(LedgerStats.total(transactions, direction: .expense),
                       10_000 + 99_000)
        XCTAssertEqual(LedgerStats.total(transactions, direction: .income),
                       50_000)
        // 每日總數淨額唔包轉帳。
        let daily = DailyTotals.totals(
            for: transactions, calendar: hkCalendar)
        let dec11 = daily.first {
            hkCalendar.component(.day, from: $0.date) == 11
        }
        XCTAssertEqual(dec11?.transferMinor, 25_000)
        XCTAssertEqual(dec11?.netMinor, 0)
        // 邊界：createdAt == referenceDate 當已發生。
        let boundary = AccountBalanceCalculator.balances(
            transactions: [txn(fingerprint: "now", createdAt: reference,
                               amountMinor: 1_000)],
            openingBalances: ["現金": 10_000],
            referenceDate: reference)
        XCTAssertEqual(boundary.first { $0.name == "現金" }?.balanceMinor,
                       9_000)
    }

    func testCalendarTotalsSumToMonthExpenseIncludingFutureDay() {
        // 既有規格：月總額／預算包月內未來日子，日曆逐格加埋
        // 要同月支出總額一致；轉帳／收入唔入日曆支出格。
        let transactions = [
            txn(fingerprint: "a", createdAt: date(2026, 12, 10),
                amountMinor: 10_000),
            txn(fingerprint: "b", createdAt: date(2026, 12, 20),
                amountMinor: 3_000),
            txn(fingerprint: "tr", createdAt: date(2026, 12, 10),
                amountMinor: 70_000, direction: .transfer,
                accountName: "銀行", destination: "現金"),
            txn(fingerprint: "inc", createdAt: date(2026, 12, 10),
                amountMinor: 90_000, direction: .income)
        ]
        let daily = DailyExpenseTotals.totalsByDay(
            transactions: transactions, month: date(2026, 12, 1),
            calendar: hkCalendar)
        XCTAssertEqual(daily[10], 10_000)
        XCTAssertEqual(daily[20], 3_000)
        let monthConfirmed = LedgerStats.confirmed(
            transactions, in: date(2026, 12, 1))
        XCTAssertEqual(daily.values.reduce(0, +),
                       LedgerStats.total(monthConfirmed, direction: .expense))
    }

    // MARK: - 標籤身份

    func testTagWhitespaceAndSimplifiedIdentity() {
        XCTAssertEqual(TagStore.cleanedTag("  business   trip "),
                       "business trip")
        XCTAssertEqual(TagStore.cleanedTag("business　trip"),
                       "business trip")
        XCTAssertTrue(TagStore.sameTag("business  trip", "Business Trip"))
        XCTAssertTrue(TagStore.sameTag("现金", "現金"))
        XCTAssertEqual(
            TagStore.cleanedTags(["business  trip", "business trip", "#旅行"]),
            ["business trip", "旅行"])
        // 試算表貼上 tab 分隔。
        XCTAssertEqual(TagStore.normalizedTags(from: "旅行\t日本"),
                       ["旅行", "日本"])
    }

    // MARK: - 商戶排行／每日總數飽和

    func testMerchantRankingFoldsVariants() {
        let ranking = MerchantRankingCalculator.ranking(transactions: [
            txn(fingerprint: "1", amountMinor: 1_000, merchant: "Café"),
            txn(fingerprint: "2", amountMinor: 2_000, merchant: "cafe"),
            txn(fingerprint: "3", amountMinor: 4_000, merchant: "ＣＡＦＥ"),
            txn(fingerprint: "4", amountMinor: 8_000, merchant: "麦当劳"),
            txn(fingerprint: "5", amountMinor: 16_000, merchant: "麥當勞")
        ])
        XCTAssertEqual(ranking.count, 2)
        XCTAssertEqual(ranking.first?.totalMinor, 24_000)
        XCTAssertEqual(ranking.last?.totalMinor, 7_000)
        XCTAssertEqual(ranking.last?.count, 3)
    }

    func testDailyTotalNetSaturates() {
        let total = DailyTotals.DayTotal(
            date: date(2026, 12, 10), expenseMinor: -1,
            incomeMinor: Int.max, transferMinor: 0, count: 1)
        XCTAssertEqual(total.netMinor, Int.max)
    }

    // MARK: - LocalAI 簡體問法

    func testLocalAISimplifiedMerchantQuestion() {
        let transactions = [
            txn(fingerprint: "m", createdAt: date(2026, 12, 10),
                amountMinor: 5_000, merchant: "麥當勞"),
            txn(fingerprint: "w", createdAt: date(2026, 12, 10),
                amountMinor: 7_000, merchant: "惠康",
                category: .supermarket)
        ]
        let result = LocalAIAnswer.answer(
            question: "今個月喺麦当劳使咗幾多？",
            transactions: transactions, now: date(2026, 12, 15))
        XCTAssertTrue(result.contains("「麥當勞」支出 HKD 50.00"), result)
    }
}
