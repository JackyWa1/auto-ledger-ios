import XCTest
import SwiftData
@testable import AutoLedgerHK

/// ContinuousRound8：帳戶／多帳本／搜尋篩選審查。
/// 以前缺口：帳本名大小寫／全形變體（備份合併「family」對本地
/// 「Family」）變兩個帳本，交易喺帳目／統計／戶口消失；自訂戶口
/// 「Mox」／「mox」結餘、期初、卡結欠、回贈分開計，但搜尋／篩選
/// 又當同一戶口，總額對唔上；同一消費記入兩個帳本互相出
/// 「疑似重複」；搜尋打 mcdonalds／麥當勞、Octopus／八達通、
/// $342／342元 搵唔到對邊；篩選後摘要／日曆總額仲係全月數。
final class ContinuousRound8AccountsLedgersSearchTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "ledgerNames", "currentLedger",
        "openingBalances", "customCategories", "recurringRules",
        "cardRules", "savingsGoals", "customAccounts",
        "learnedMerchantMap", "cardAccountMap", "allTags",
        "transactionTags", "monthlyBudgetHKD", "trustedMerchants"
    ]
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private let calendar = Calendar(identifier: .gregorian)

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
        FeatureStore.openingBalances = [:]
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.savingsGoals = []
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.set([String](), forKey: "customAccounts")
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

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        return context
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
    }

    private func txn(fingerprint: String,
                     amountMinor: Int = 10000,
                     direction: TransactionDirection = .expense,
                     merchant: String = "惠康",
                     category: ExpenseCategory = .supermarket,
                     accountName: String = "現金",
                     destinationAccount: String = "",
                     ledgerName: String = "個人",
                     createdAt: Date? = nil,
                     note: String = "") -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt ?? date(2026, 12, 10),
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: accountName, note: note)
        transaction.destinationAccount = destinationAccount
        transaction.ledgerName = ledgerName
        return transaction
    }

    private func search(_ transactions: [LedgerTransaction],
                        _ query: String,
                        account: String = "全部",
                        category: String = "全部",
                        tags: [String: [String]] = [:]) -> [LedgerTransaction] {
        LedgerFilter.apply(
            transactions, searchText: query, category: category,
            account: account, directionLabel: "全部", tag: "全部",
            tagsFor: { tags[$0.fingerprint] ?? [] },
            includeAmount: true)
    }

    // MARK: - 帳本身份

    func testLedgerIdentityVariantsAreSameLedger() {
        XCTAssertEqual(
            FeatureStore.normalizedLedgers(
                ["Family", "family", "Ｆａｍｉｌｙ", " 家庭 ", "家庭", ""]),
            ["Family", "家庭"])
        XCTAssertTrue(FeatureStore.ledgerMatches("Family", " family "))
        XCTAssertTrue(FeatureStore.ledgerMatches("Ｆａｍｉｌｙ", "FAMILY"))
        XCTAssertFalse(FeatureStore.ledgerMatches("Family", "家庭"))
        // 空名唔係任何帳本，唔可以亂配。
        XCTAssertFalse(FeatureStore.ledgerMatches("", ""))
        XCTAssertFalse(FeatureStore.ledgerMatches("", "個人"))
    }

    func testCurrentLedgerResolvesVariantToStoredSpelling() {
        FeatureStore.ledgers = ["個人", "Family"]
        // 儲存值係變體寫法：getter 對返清單寫法並寫返 defaults，
        // @AppStorage 版面先同交易對得上。
        UserDefaults.standard.set(" family ", forKey: "currentLedger")
        XCTAssertEqual(FeatureStore.currentLedger, "Family")
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: "currentLedger"), "Family")
        // setter 唔加多個大小寫變體帳本。
        FeatureStore.currentLedger = "FAMILY"
        XCTAssertEqual(FeatureStore.ledgers, ["個人", "Family"])
        XCTAssertEqual(FeatureStore.currentLedger, "Family")
    }

    func testInLedgerIncludesVariantSpellingExcludesOtherLedger() {
        let variant = txn(fingerprint: "v", amountMinor: 30000,
                          ledgerName: "family")
        let exact = txn(fingerprint: "e", amountMinor: 20000,
                        ledgerName: "Family")
        let other = txn(fingerprint: "o", amountMinor: 99000,
                        ledgerName: "個人")
        let scoped = LedgerStats.inLedger(
            [variant, exact, other], ledgerName: "Family")
        XCTAssertEqual(Set(scoped.map { $0.fingerprint }), ["v", "e"])
        XCTAssertEqual(
            LedgerStats.total(scoped, direction: .expense), 50000)
    }

    @MainActor
    func testRestoreMergeFamilyVariantDoesNotSplitLedgerOrAccount() throws {
        FeatureStore.ledgers = ["個人", "Family"]
        FeatureStore.openingBalances = ["Mox": 100000]
        UserDefaults.standard.set(["Mox"], forKey: "customAccounts")
        let context = try makeContext()
        // 屋企人部機：帳本叫「family」、交易寫「FAMILY」、
        // 期初／自訂戶口寫「mox」——全部係同一帳本／同一戶口。
        let json = """
        {"version": 4,
         "transactions": [
          {"createdAt": "2026-12-01T04:00:00Z", "amountMinor": 12800,
           "currencyCode": "HKD", "directionRaw": "expense", "merchant": "買餸",
           "categoryRaw": "超市", "fingerprint": "fam-1", "needsReview": false,
           "sourceRaw": "manual", "statusRaw": "confirmed", "accountName": "mox",
           "note": "", "ledgerName": "FAMILY", "customCategoryName": "",
           "splitInfo": "", "cashbackMinor": 0, "isTrashed": false}],
         "openingBalances": {"mox": 99900}, "customCategories": [],
         "recurringRules": [], "cardRules": [], "savingsGoals": [],
         "ledgers": ["family"], "customAccounts": ["mox"]}
        """
        let message = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        XCTAssertTrue(message.contains("新增 1"), "實際：\(message)")
        XCTAssertEqual(FeatureStore.ledgers, ["個人", "Family"])
        let all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.first?.ledgerName, "Family")
        // 期初唔雙計、自訂戶口唔加多行變體。
        XCTAssertEqual(FeatureStore.openingBalances, ["Mox": 100000])
        XCTAssertEqual(
            UserDefaults.standard.stringArray(forKey: "customAccounts"),
            ["Mox"])
    }

    @MainActor
    func testRestoreOverwriteEmptyBackupKeepsLedgerList() throws {
        FeatureStore.ledgers = ["個人", "Family"]
        let context = try makeContext()
        let json = """
        {"version": 4, "transactions": [], "openingBalances": {},
         "customCategories": [], "recurringRules": [], "cardRules": [],
         "savingsGoals": [], "ledgers": []}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .overwrite)
        XCTAssertEqual(FeatureStore.ledgers, ["個人", "Family"])
    }

    // MARK: - 戶口身份／期初結餘

    func testCustomAccountCaseVariantsMergeInBalances() {
        let transactions = [
            txn(fingerprint: "a", amountMinor: 10000, accountName: "Mox"),
            txn(fingerprint: "b", amountMinor: 20000, direction: .income,
                accountName: "mox"),
            // 自己轉俾自己（變體寫法）淨額零。
            txn(fingerprint: "c", amountMinor: 5000, direction: .transfer,
                accountName: "Mox", destinationAccount: "mox"),
            txn(fingerprint: "d", amountMinor: 3000, direction: .transfer,
                accountName: "銀行", destinationAccount: "ＭＯＸ")
        ]
        let balances = AccountBalanceCalculator.balances(
            transactions: transactions,
            openingBalances: ["mox": 100000, "ＭＯＸ": 50000],
            knownAccounts: ["Mox"],
            referenceDate: date(2026, 12, 31))
        let moxRows = balances.filter {
            AccountBalanceCalculator.matchesAccount($0.name, "mox")
        }
        XCTAssertEqual(moxRows.count, 1)
        XCTAssertEqual(moxRows.first?.name, "Mox")
        XCTAssertEqual(moxRows.first?.balanceMinor,
                       150000 - 10000 + 20000 + 3000)
        XCTAssertEqual(
            balances.first { $0.name == "銀行" }?.balanceMinor, -3000)
    }

    func testOpeningBalanceVariantsSumAndUpdateClearsAllKeys() {
        let opening = ["Mox": 1000, "mox": 2000, "Cash": 500, "": 300]
        XCTAssertEqual(
            AccountBalanceCalculator.openingMinor(
                forAccount: "ＭＯＸ", openingBalances: opening), 3000)
        // 空 key 當現金，同 balances() 一致。
        XCTAssertEqual(
            AccountBalanceCalculator.openingMinor(
                forAccount: "現金", openingBalances: opening), 800)
        let updated = AccountBalanceCalculator.updatedOpeningBalances(
            opening, account: "mox", minor: 777)
        XCTAssertEqual(updated["mox"], 777)
        XCTAssertNil(updated["Mox"])
        XCTAssertEqual(
            AccountBalanceCalculator.openingMinor(
                forAccount: "Mox", openingBalances: updated), 777)
    }

    func testMatchesAccountAliasesAndEmptyDestinationGuard() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount("Cash", "現金"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount("Ｃａｓｈ", "現金"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount("Octopus", "八達通"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount("HSBC", "hsbc"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount("Mox", "銀行"))
        // 空目的地唔係現金戶口，唔可以誤配轉賬入現金。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount("", "現金"))
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("ＰａｙＭｅ"),
            "PayMe")
    }

    func testCardOwedAndCashbackMatchAccountCaseVariant() {
        // 截數 10、還款 21；參考 12-15：窗口 11-11 至 12-10。
        let rule = CardRule(id: "r8-mox", name: "mox",
                            statementDay: 10, dueDay: 21,
                            cashbackPercent: 2)
        let spend = txn(fingerprint: "spend", amountMinor: 100000,
                        accountName: "Mox", createdAt: date(2026, 11, 20))
        let repayment = txn(fingerprint: "repay", amountMinor: 40000,
                            direction: .transfer, accountName: "銀行",
                            destinationAccount: "MOX",
                            createdAt: date(2026, 12, 12))
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(
                rule: rule, transactions: [spend, repayment],
                reference: date(2026, 12, 15), calendar: calendar,
                ledgerName: " 個人 "),
            60000)
        FeatureStore.cardRules = [rule]
        XCTAssertEqual(CashbackHelper.cashbackMinor(for: spend), 2000)
    }

    // MARK: - 疑似重複多帳本隔離

    func testSuspectedDuplicateDoesNotCrossLedgers() {
        let personal = txn(fingerprint: "p1", merchant: "惠康",
                           ledgerName: "個人")
        let family = txn(fingerprint: "f1", merchant: "惠康",
                         ledgerName: "家庭")
        let familyVariant = txn(fingerprint: "f2", merchant: "惠康",
                                ledgerName: " 家庭 ")
        // 同一消費有意記入兩個帳本：唔互相出疑似重複。
        XCTAssertTrue(DuplicateDetector.suspectedDuplicates(
            of: personal, in: [personal, family]).isEmpty)
        let counts = DuplicateDetector.duplicateCounts(
            for: [personal, family], in: [personal, family])
        XCTAssertEqual(counts[ObjectIdentifier(personal)], 0)
        XCTAssertEqual(counts[ObjectIdentifier(family)], 0)
        // 同一帳本變體寫法仍然要偵測到。
        XCTAssertEqual(DuplicateDetector.suspectedDuplicates(
            of: family, in: [family, familyVariant]).count, 1)
        let variantCounts = DuplicateDetector.duplicateCounts(
            for: [family], in: [family, familyVariant, personal])
        XCTAssertEqual(variantCounts[ObjectIdentifier(family)], 1)
    }

    // MARK: - 搜尋（商戶別名／中英對稱／標點／金額寫法）

    func testSearchMerchantAliasBothDirectionsAndPunctuation() {
        let english = txn(fingerprint: "en", merchant: "McDonald's HK")
        let chinese = txn(fingerprint: "zh", merchant: "麥當勞")
        XCTAssertEqual(search([english], "麥當勞").count, 1)
        XCTAssertEqual(search([english], "mcdonalds").count, 1)
        XCTAssertEqual(search([chinese], "mcdonalds").count, 1)
        XCTAssertEqual(search([chinese], "McDonald's").count, 1)

        let seven = txn(fingerprint: "7", merchant: "7-Eleven")
        XCTAssertEqual(search([seven], "7eleven").count, 1)
        let hm = txn(fingerprint: "hm", merchant: "衫", note: "H&M 買")
        XCTAssertEqual(search([hm], "hm").count, 1)
        // 標點剝走唔可以令小數金額亂中：3425 唔應該中 342.50。
        let amount = txn(fingerprint: "amt", amountMinor: 34250)
        XCTAssertEqual(search([amount], "3425").count, 0)
    }

    func testSearchAccountAndCategoryChineseEnglishSymmetric() {
        let octopus = txn(fingerprint: "oct", accountName: "Octopus")
        XCTAssertEqual(search([octopus], "八達通").count, 1)
        XCTAssertEqual(search([octopus], "octopus").count, 1)

        let custom = txn(fingerprint: "pet", category: .other,
                         accountName: "現金")
        custom.customCategoryName = "寵物"
        XCTAssertEqual(search([custom], "寵物").count, 1)
        // 底層分類都搜得到（篩選就只跟顯示分類，見下）。
        XCTAssertEqual(search([custom], "其他").count, 1)
        XCTAssertEqual(search([custom], "Other").count, 1)
        XCTAssertEqual(
            search([custom], "", category: "其他").count, 0)
        XCTAssertEqual(
            search([custom], "", category: "寵物").count, 1)

        let tagged = txn(fingerprint: "tag")
        XCTAssertEqual(
            search([tagged], "旅行", tags: ["tag": ["Travel"]]).count, 1)
        XCTAssertEqual(
            search([tagged], "travel", tags: ["tag": ["旅行"]]).count, 1)
    }

    func testSearchAmountHongKongWrittenForms() {
        let integer = txn(fingerprint: "i", amountMinor: 34200)
        XCTAssertEqual(search([integer], "$342").count, 1)
        XCTAssertEqual(search([integer], "HK$342").count, 1)
        XCTAssertEqual(search([integer], "342元").count, 1)
        XCTAssertEqual(search([integer], "342蚊").count, 1)

        let decimal = txn(fingerprint: "d", amountMinor: 34250)
        XCTAssertEqual(search([decimal], "$342.50").count, 1)
        XCTAssertEqual(search([decimal], "342.50元").count, 1)
        // 342.50 唔係 342 元，唔好亂中。
        XCTAssertEqual(search([decimal], "342元").count, 0)
    }

    func testAccountFilterMatchesAliasAndCaseVariant() {
        let cashEnglish = txn(fingerprint: "c1", accountName: "Cash")
        let cashChinese = txn(fingerprint: "c2", accountName: "現金")
        let moxLower = txn(fingerprint: "m1", accountName: "mox")
        let all = [cashEnglish, cashChinese, moxLower]
        XCTAssertEqual(search(all, "", account: "現金").count, 2)
        XCTAssertEqual(search(all, "", account: "Cash").count, 2)
        XCTAssertEqual(search(all, "", account: "Mox").count, 1)
        // 轉賬目的地變體寫法都篩得到。
        let topUp = txn(fingerprint: "t1", direction: .transfer,
                        accountName: "銀行", destinationAccount: "octopus")
        XCTAssertEqual(search([topUp], "", account: "八達通").count, 1)
    }

    // MARK: - 篩選總額一致性

    func testFilteredTotalsMatchListAndCalendarSums() {
        let transactions = [
            txn(fingerprint: "d1", amountMinor: 10000, category: .dining,
                createdAt: date(2026, 12, 5)),
            txn(fingerprint: "d2", amountMinor: 25000, category: .dining,
                createdAt: date(2026, 12, 6)),
            txn(fingerprint: "s1", amountMinor: 99000, category: .supermarket,
                createdAt: date(2026, 12, 6)),
            txn(fingerprint: "i1", amountMinor: 500000, direction: .income,
                category: .salary, createdAt: date(2026, 12, 1))
        ]
        let filtered = search(transactions, "", category: "餐飲")
        let filteredExpense = LedgerStats.total(filtered, direction: .expense)
        XCTAssertEqual(filteredExpense, 35000)
        // 日曆每日總額加埋要等於篩選後摘要支出（同一集合）。
        let calendarSum = DailyExpenseTotals.totalsByDay(
            transactions: filtered, calendar: calendar)
            .values.reduce(0, +)
        XCTAssertEqual(calendarSum, filteredExpense)
        // 未篩選全月支出唔同，證明摘要唔可以永遠用全月數。
        XCTAssertEqual(
            LedgerStats.total(transactions, direction: .expense), 134000)
    }
}
