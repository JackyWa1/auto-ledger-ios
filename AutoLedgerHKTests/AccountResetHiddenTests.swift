import XCTest
@testable import AutoLedgerHK

/// Area A audit（v4.1.157）：戶口結餘重置（daily／monthly／
/// yearly）＋隱藏戶口邊界。修咗嘅 bug 有對應回歸：
/// (1) 備份冇包 hiddenAccounts／accountResetSchedules，
///     還原完隱藏戶口現返身、重置設定唔見、淨資產變數。
/// (2) 全資料重置冇清呢兩個 key，重置完 preset 照舊隱藏、
///     新數據照舊俾舊周期截斷。
/// (3) 詳情頁 exact key 查／清重置周期，別名 key（Cash／mox）
///     顯示「唔重置」又清唔走；同一身份多 key 跟 Dictionary
///     次序隨機揀周期。
/// (4) 周期值變體（"Daily"／「每月」）exact 對唔上靜靜唔重置。
/// (5) 隱藏清單空名（身份=現金）無啦啦隱藏現金；重複／別名
///     寫法恢復清唔晒。
/// (6) 指名查隱藏戶口結餘（LocalAI）永遠答 $0。
/// (7) 隱藏戶口照出現喺新增／編輯 picker，入帳後戶口頁唔見。
/// 語意（唔係 bug，測試鎖定）：隱藏只係唔入戶口清單／淨資產
/// 合計——交易照入統計／Widget 支出／CSV／備份，指名查照答
/// 真結餘；重置只截結餘計算，舊交易保留照入統計／CSV。
final class AccountResetHiddenTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12, minute: Int = 0,
                      second: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second)) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "displayCurrency", "currentLedger", "hideBalances",
        "hiddenAccounts", "accountResetSchedules", "openingBalances"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.currentLedger = "個人"
        FeatureStore.hideBalances = false
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        FeatureStore.clearLoadCache()
        super.tearDown()
    }

    func txn(_ d: Date, _ amt: Int, account: String = "銀行",
             direction: TransactionDirection = .expense,
             status: TransactionStatus = .confirmed,
             destination: String = "") -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: d, amountMinor: amt, currencyCode: "HKD",
            direction: direction, merchant: "m", category: .other,
            fingerprint: UUID().uuidString, needsReview: false,
            source: .manual, status: status, accountName: account)
        transaction.destinationAccount = destination
        return transaction
    }

    private func balance(
        _ name: String, transactions: [LedgerTransaction],
        opening: [String: Int] = [:], known: [String] = [],
        reference: Date,
        schedules: [String: String] = [:],
        hidden: [String] = []
    ) -> Int? {
        AccountBalanceCalculator.balances(
            transactions: transactions, openingBalances: opening,
            knownAccounts: known, referenceDate: reference,
            resetSchedules: schedules, hiddenAccounts: hidden,
            calendar: calendar)
            .first { AccountBalanceCalculator.matchesAccount($0.name, name) }?
            .balanceMinor
    }

    // MARK: - 原有測試

    func testMonthlyResetExcludesOldKeepsOpening() {
        let ref = date(2026, 12, 15)
        let old = date(2026, 11, 20)
        let cur = date(2026, 12, 2)
        let b = AccountBalanceCalculator.balances(
            transactions: [txn(old, 50000), txn(cur, 10000)],
            openingBalances: ["銀行": 100000], knownAccounts: ["銀行"],
            referenceDate: ref, resetSchedules: ["銀行": "monthly"],
            hiddenAccounts: [], calendar: calendar)
        XCTAssertEqual(b.first?.balanceMinor, 90000)
    }

    func testHiddenExcluded() {
        let b = AccountBalanceCalculator.balances(
            transactions: [], openingBalances: ["PayMe": 0],
            knownAccounts: ["PayMe", "現金"], resetSchedules: [:],
            hiddenAccounts: ["PayMe"], calendar: calendar)
        XCTAssertFalse(b.contains { $0.name == "PayMe" })
        XCTAssertTrue(b.contains { $0.name == "現金" })
    }

    func testPeriodStarts() {
        let ref = date(2026, 12, 15, hour: 11)
        XCTAssertEqual(
            AccountBalanceCalculator.resetPeriodStart(
                schedule: "daily", referenceDate: ref, calendar: calendar),
            calendar.startOfDay(for: ref))
        XCTAssertEqual(
            AccountBalanceCalculator.resetPeriodStart(
                schedule: "monthly", referenceDate: ref, calendar: calendar),
            date(2026, 12, 1, hour: 0))
        XCTAssertEqual(
            AccountBalanceCalculator.resetPeriodStart(
                schedule: "yearly", referenceDate: ref, calendar: calendar),
            date(2026, 1, 1, hour: 0))
        XCTAssertNil(AccountBalanceCalculator.resetPeriodStart(
            schedule: "none", referenceDate: ref, calendar: calendar))
        XCTAssertNil(AccountBalanceCalculator.resetPeriodStart(
            schedule: "weekly", referenceDate: ref, calendar: calendar))
    }

    // MARK: - 重置邊界（周期第一刻計入、前一秒唔計）

    func testDailyBoundaryExactMidnight() {
        let ref = date(2026, 12, 15, hour: 11)
        let atStart = date(2026, 12, 15, hour: 0)
        let before = date(2026, 12, 14, hour: 23, minute: 59, second: 59)
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(before, 30000), txn(atStart, 10000)],
            opening: ["銀行": 100000], known: ["銀行"], reference: ref,
            schedules: ["銀行": "daily"]), 90000)
    }

    func testMonthlyBoundaryLeapFebruary() {
        // 2028 閏年：2/29 23:59:59 係上周期，3/1 00:00 新周期。
        let ref = date(2028, 3, 15)
        let before = date(2028, 2, 29, hour: 23, minute: 59, second: 59)
        let atStart = date(2028, 3, 1, hour: 0)
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(before, 30000), txn(atStart, 10000)],
            opening: ["銀行": 100000], known: ["銀行"], reference: ref,
            schedules: ["銀行": "monthly"]), 90000)
        // 參考日係 2/29：周期由 2/1 起，1/31 唔計。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2028, 1, 31), 30000),
                           txn(date(2028, 2, 1, hour: 0), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2028, 2, 29),
            schedules: ["銀行": "monthly"]), 90000)
    }

    func testYearlyBoundaryNewYear() {
        let ref = date(2027, 1, 1, hour: 0, minute: 30)
        let before = date(2026, 12, 31, hour: 23, minute: 59, second: 59)
        let atStart = date(2027, 1, 1, hour: 0)
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(before, 30000), txn(atStart, 10000)],
            opening: ["銀行": 100000], known: ["銀行"], reference: ref,
            schedules: ["銀行": "yearly"]), 90000)
    }

    func testDailyPeriodStartAcrossDST() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        // 2026-03-08 春季撥快一小時：嗰日得 23 小時，
        // 周期起點照係當地午夜。
        let ref = ny.date(from: DateComponents(
            year: 2026, month: 3, day: 8, hour: 12)) ?? .distantPast
        let start = AccountBalanceCalculator.resetPeriodStart(
            schedule: "daily", referenceDate: ref, calendar: ny)
        XCTAssertEqual(start, ny.startOfDay(for: ref))
        let next = ny.date(byAdding: .day, value: 1, to: start ?? ref)
        XCTAssertEqual(next?.timeIntervalSince(start ?? ref), 23 * 3600)
    }

    func testResetExcludesPendingTrashedAndFuture() {
        let ref = date(2026, 12, 15, hour: 11)
        let pending = txn(date(2026, 12, 15, hour: 9), 20000,
                          status: .pending)
        let trashed = txn(date(2026, 12, 15, hour: 9), 30000)
        trashed.isTrashed = true
        let future = txn(date(2026, 12, 15, hour: 23), 40000)
        let counted = txn(date(2026, 12, 15, hour: 10), 10000,
                          direction: .income)
        XCTAssertEqual(balance(
            "銀行",
            transactions: [pending, trashed, future, counted],
            opening: ["銀行": 100000], known: ["銀行"], reference: ref,
            schedules: ["銀行": "daily"]), 110000)
    }

    func testResetTransferInAndOutBoundaries() {
        let ref = date(2026, 12, 15)
        // 上月轉入重置戶口唔計；今月轉入計；今月轉出扣。
        let oldIn = txn(date(2026, 11, 20), 50000, account: "現金",
                        direction: .transfer, destination: "銀行")
        let newIn = txn(date(2026, 12, 2), 20000, account: "現金",
                        direction: .transfer, destination: "銀行")
        let newOut = txn(date(2026, 12, 3), 5000, account: "銀行",
                         direction: .transfer, destination: "現金")
        XCTAssertEqual(balance(
            "銀行", transactions: [oldIn, newIn, newOut],
            opening: ["銀行": 100000], known: ["銀行", "現金"],
            reference: ref, schedules: ["銀行": "monthly"]), 115000)
    }

    func testScheduleValueVariantsAndAliasKey() {
        let ref = date(2026, 12, 15)
        let old = txn(date(2026, 11, 20), 50000, account: "現金")
        let cur = txn(date(2026, 12, 2), 10000, account: "現金")
        // key 別名 Cash＋值變體「 Monthly 」都要生效。
        XCTAssertEqual(balance(
            "現金", transactions: [old, cur],
            opening: ["現金": 100000], known: ["現金"], reference: ref,
            schedules: ["Cash": " Monthly "]), 90000)
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedule("每日"),
            "daily")
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedule("YEARLY"),
            "yearly")
        XCTAssertNil(
            AccountBalanceCalculator.normalizedResetSchedule("none"))
        XCTAssertNil(
            AccountBalanceCalculator.normalizedResetSchedule("weekly"))
        XCTAssertNil(
            AccountBalanceCalculator.normalizedResetSchedule(nil))
    }

    func testDuplicateIdentitySchedulesDeterministic() {
        // 同一身份兩個 key 寫唔同周期：正規名 key（現金）贏
        // 別名（Cash），結果唔跟 Dictionary 次序。
        let schedules = ["Cash": "daily", "現金": "monthly"]
        XCTAssertEqual(
            AccountBalanceCalculator.resetSchedule(
                forAccount: "現金", in: schedules), "monthly")
        let ref = date(2026, 12, 15)
        // 12/2 支出：monthly 計、daily 唔計。
        XCTAssertEqual(balance(
            "現金", transactions: [txn(date(2026, 12, 2), 10000,
                                       account: "現金")],
            opening: ["現金": 100000], known: ["現金"], reference: ref,
            schedules: schedules), 90000)
    }

    func testUpdatedResetSchedulesClearsAliasKeys() {
        let schedules = ["Cash": "daily", "銀行": "yearly"]
        let cleared = AccountBalanceCalculator.updatedResetSchedules(
            schedules, account: "現金", schedule: "none")
        XCTAssertNil(cleared["Cash"])
        XCTAssertNil(cleared["現金"])
        XCTAssertEqual(cleared["銀行"], "yearly")
        let set = AccountBalanceCalculator.updatedResetSchedules(
            schedules, account: "現金", schedule: "monthly")
        XCTAssertNil(set["Cash"])
        XCTAssertEqual(set["現金"], "monthly")
    }

    // MARK: - 隱藏戶口

    func testHiddenNetWorthAndRestore() {
        let ref = date(2026, 12, 15)
        let transactions = [
            txn(date(2026, 12, 2), 10000, account: "現金",
                direction: .income),
            txn(date(2026, 12, 2), 50000, account: "PayMe",
                direction: .income)
        ]
        let opening = ["現金": 100000, "PayMe": 200000]
        let known = ["現金", "PayMe"]
        let hiddenBalances = AccountBalanceCalculator.balances(
            transactions: transactions, openingBalances: opening,
            knownAccounts: known, referenceDate: ref,
            resetSchedules: [:], hiddenAccounts: ["PayMe"],
            calendar: calendar)
        XCTAssertEqual(
            AccountBalanceCalculator.totals(balances: hiddenBalances)
                .netMinor, 110000)
        // 恢復（hidden 清空）淨資產即刻包返隱藏戶口。
        let restored = AccountBalanceCalculator.balances(
            transactions: transactions, openingBalances: opening,
            knownAccounts: known, referenceDate: ref,
            resetSchedules: [:], hiddenAccounts: [],
            calendar: calendar)
        XCTAssertEqual(
            AccountBalanceCalculator.totals(balances: restored).netMinor,
            360000)
    }

    func testAllAccountsHiddenTotalsZero() {
        let balances = AccountBalanceCalculator.balances(
            transactions: [], openingBalances: ["現金": 100000],
            knownAccounts: ["現金", "銀行"],
            referenceDate: date(2026, 12, 15), resetSchedules: [:],
            hiddenAccounts: ["現金", "銀行"], calendar: calendar)
        XCTAssertTrue(balances.isEmpty)
        let totals = AccountBalanceCalculator.totals(balances: balances)
        XCTAssertEqual(totals.netMinor, 0)
        XCTAssertEqual(totals.assetsMinor, 0)
        XCTAssertEqual(totals.liabilitiesMinor, 0)
    }

    func testBlankHiddenEntryDoesNotHideCash() {
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedHiddenAccounts(
                ["", "  ", "PayMe", "payme", "Cash", "現金"]),
            ["PayMe", "Cash"])
        let balances = AccountBalanceCalculator.balances(
            transactions: [], openingBalances: ["現金": 100000],
            knownAccounts: ["現金"],
            referenceDate: date(2026, 12, 15), resetSchedules: [:],
            hiddenAccounts: [""], calendar: calendar)
        XCTAssertEqual(balances.first?.balanceMinor, 100000)
    }

    func testTransferToHiddenAccount() {
        let ref = date(2026, 12, 15)
        let transfer = txn(date(2026, 12, 2), 30000, account: "現金",
                           direction: .transfer, destination: "PayMe")
        let opening = ["現金": 100000, "PayMe": 0]
        let known = ["現金", "PayMe"]
        // 轉入隱藏戶口：來源照扣、目的地唔入清單／淨資產
        // （錢去咗唔追蹤嘅戶口，同轉出外部同一效果）。
        let hidden = AccountBalanceCalculator.balances(
            transactions: [transfer], openingBalances: opening,
            knownAccounts: known, referenceDate: ref,
            resetSchedules: [:], hiddenAccounts: ["PayMe"],
            calendar: calendar)
        XCTAssertEqual(hidden.count, 1)
        XCTAssertEqual(hidden.first?.balanceMinor, 70000)
        // 指名查隱藏戶口答真結餘，唔係 $0。
        XCTAssertEqual(
            AccountBalanceCalculator.balanceMinor(
                forAccount: "PayMe", transactions: [transfer],
                openingBalances: opening, knownAccounts: known,
                referenceDate: ref, resetSchedules: [:],
                calendar: calendar), 30000)
        // 恢復後淨資產包返轉入嗰筆，總額唔變。
        let restored = AccountBalanceCalculator.balances(
            transactions: [transfer], openingBalances: opening,
            knownAccounts: known, referenceDate: ref,
            resetSchedules: [:], hiddenAccounts: [],
            calendar: calendar)
        XCTAssertEqual(
            AccountBalanceCalculator.totals(balances: restored).netMinor,
            100000)
    }

    func testHiddenAccountPickerOptions() {
        let options = AccountBalanceCalculator.deduplicatedAccountOptions(
            ["現金", "PayMe", "銀行"], hiddenAccounts: ["payme"])
        XCTAssertEqual(options, ["現金", "銀行"])
        // 編輯緊隱藏戶口嗰筆：現值保留，picker 唔變空白。
        let editing = AccountBalanceCalculator.deduplicatedAccountOptions(
            ["現金", "PayMe", "銀行"], preservingExact: ["PayMe"],
            hiddenAccounts: ["PayMe"])
        XCTAssertEqual(editing, ["現金", "PayMe", "銀行"])
    }

    func testHiddenTransactionsStillInWidgetStatsAndCSV() {
        // 語意鎖定：隱藏戶口支出照入 Widget 今日／本月支出
        // 同 CSV（隱藏係戶口清單層面，唔係刪交易）。
        let ref = date(2026, 12, 15, hour: 11)
        let hiddenExpense = txn(date(2026, 12, 15, hour: 9), 12300,
                                account: "PayMe")
        hiddenExpense.merchant = "隱藏戶口商戶"
        let figures = WidgetSnapshot.figures(
            transactions: [hiddenExpense], reference: ref,
            calendar: calendar)
        XCTAssertEqual(figures.todayExpenseMinor, 12300)
        XCTAssertEqual(figures.monthExpenseMinor, 12300)
        let csv = CSVExporter.csvText(transactions: [hiddenExpense])
        XCTAssertTrue(csv.contains("PayMe"))
        XCTAssertTrue(csv.contains("隱藏戶口商戶"))
    }

    // MARK: - 備份／還原

    func testBackupRoundTripHiddenAndResetSchedules() throws {
        FeatureStore.hiddenAccounts = ["PayMe", "payme", ""]
        FeatureStore.accountResetSchedules = ["銀行": "monthly"]
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: []))
        let decoded = try XCTUnwrap(
            BackupHelper.decodeBackupFile(data: data))
        // 匯出已正規化：去空白／身份去重。
        XCTAssertEqual(decoded.hiddenAccounts, ["PayMe"])
        XCTAssertEqual(decoded.accountResetSchedules, ["銀行": "monthly"])

        FeatureStore.hiddenAccounts = []
        FeatureStore.accountResetSchedules = [:]
        BackupHelper.applyRestoredSettings(decoded, mode: .overwrite)
        XCTAssertEqual(FeatureStore.hiddenAccounts, ["PayMe"])
        XCTAssertEqual(FeatureStore.accountResetSchedules,
                       ["銀行": "monthly"])
    }

    func testBackupMergeHiddenUnionAndResetFillMissing() {
        FeatureStore.hiddenAccounts = ["現金"]
        FeatureStore.accountResetSchedules = ["銀行": "daily"]
        var backup = LedgerBackupFile(
            transactions: [], openingBalances: [:], customCategories: [],
            recurringRules: [], cardRules: [], savingsGoals: [],
            ledgers: ["個人"])
        backup.hiddenAccounts = ["PayMe", "cash"]
        backup.accountResetSchedules = ["銀行": "monthly",
                                        "PayMe": "yearly",
                                        "信用卡": "weekly"]
        BackupHelper.applyRestoredSettings(backup, mode: .merge)
        // union 按身份去重（cash=現金唔重複）。
        XCTAssertEqual(FeatureStore.hiddenAccounts, ["現金", "PayMe"])
        // 本地已有周期唔覆寫；缺嘅補入；認唔到嘅值丟棄。
        XCTAssertEqual(FeatureStore.accountResetSchedules["銀行"], "daily")
        XCTAssertEqual(FeatureStore.accountResetSchedules["PayMe"],
                       "yearly")
        XCTAssertNil(FeatureStore.accountResetSchedules["信用卡"])
    }

    func testOldBackupWithoutFieldsPreservesCurrent() throws {
        FeatureStore.hiddenAccounts = ["PayMe"]
        FeatureStore.accountResetSchedules = ["銀行": "monthly"]
        let json = """
        {"version":4,"transactions":[],"openingBalances":{},
         "customCategories":[],"recurringRules":[],"cardRules":[],
         "savingsGoals":[],"ledgers":["個人"]}
        """
        let decoded = try XCTUnwrap(BackupHelper.decodeBackupFile(
            data: Data(json.utf8)))
        XCTAssertNil(decoded.hiddenAccounts)
        XCTAssertNil(decoded.accountResetSchedules)
        BackupHelper.applyRestoredSettings(decoded, mode: .overwrite)
        XCTAssertEqual(FeatureStore.hiddenAccounts, ["PayMe"])
        XCTAssertEqual(FeatureStore.accountResetSchedules,
                       ["銀行": "monthly"])
    }

    func testCorruptBackupHiddenAndResetSanitized() {
        var backup = LedgerBackupFile(
            transactions: [], openingBalances: [:], customCategories: [],
            recurringRules: [], cardRules: [], savingsGoals: [],
            ledgers: ["個人"])
        backup.hiddenAccounts = ["", "PayMe", "PAYME"]
        backup.accountResetSchedules = ["Cash": "daily",
                                        "現金": " Monthly ",
                                        "銀行": "weekly"]
        BackupHelper.applyRestoredSettings(backup, mode: .overwrite)
        XCTAssertEqual(FeatureStore.hiddenAccounts, ["PayMe"])
        // 正規名 key 贏別名、值正規化、認唔到嘅丟棄。
        XCTAssertEqual(FeatureStore.accountResetSchedules,
                       ["現金": "monthly"])
    }

    // MARK: - 全資料重置

    func testDataResetClearsHiddenAndResetSchedules() throws {
        let suite = "AccountResetHiddenTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["PayMe"], forKey: "hiddenAccounts")
        defaults.set(["銀行": "monthly"],
                     forKey: "accountResetSchedules")
        DataResetter.clearDefaults(defaults)
        XCTAssertNil(defaults.object(forKey: "hiddenAccounts"))
        XCTAssertNil(defaults.object(forKey: "accountResetSchedules"))
    }
}
