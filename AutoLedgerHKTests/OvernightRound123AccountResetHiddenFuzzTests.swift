import XCTest
@testable import AutoLedgerHK

/// Round123 fuzz：戶口結餘重置（daily／monthly／yearly）＋
/// 隱藏戶口第二輪邊界（v4.1.157–158 新功能）。修咗嘅 bug：
/// (1) 周期值「每一天／每個月／每个月／每一年」認唔到，
///     靜靜當唔重置。
/// (2) 實質空白 schedule key 永遠唔生效又清唔走，匯出
///     備份原樣帶走；匯出冇同匯入同一把尺清洗周期表。
/// (3) 新增交易／分帳／收據草稿／定期／商戶規則／卡對應
///     預設戶口硬寫現金／信用卡，嗰個戶口隱藏咗照預設入
///     隱藏戶口；分帳／收據／定期／規則／卡對應 picker
///     照出隱藏戶口（得編輯器篩咗）。
/// (4) 新增戶口打隱藏咗嘅戶口名：報「已經存在」或者加完
///     照舊唔見，而家恢復顯示。
/// (5) 詳情頁期初打錯擋埋重置周期儲存；改咗周期直接
///     撳隱藏，改動靜靜唔見（view 層，邏輯由
///     updatedResetSchedules 覆蓋）。
/// 語意鎖定：隱藏／重置只影響戶口清單／結餘／淨資產，
/// 交易照入統計分類總額／Widget 今日・本週・本月支出。
final class OvernightRound123AccountResetHiddenFuzzTests: XCTestCase {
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

    private func txn(_ d: Date, _ amt: Int, account: String = "銀行",
                     direction: TransactionDirection = .expense)
        -> LedgerTransaction {
        LedgerTransaction(
            createdAt: d, amountMinor: amt, currencyCode: "HKD",
            direction: direction, merchant: "m", category: .other,
            fingerprint: UUID().uuidString, needsReview: false,
            source: .manual, status: .confirmed, accountName: account)
    }

    private func balance(
        _ name: String, transactions: [LedgerTransaction],
        opening: [String: Int] = [:], known: [String] = [],
        reference: Date, schedules: [String: String] = [:],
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

    // MARK: - 重置邊界（參考時刻正正係周期起點）

    func testResetReferenceExactlyAtPeriodStart() {
        // daily：參考 = 今日 00:00，嗰刻支出計、尋日 23:59:59 唔計。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2026, 12, 14, hour: 23, minute: 59,
                                    second: 59), 30000),
                           txn(date(2026, 12, 15, hour: 0), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2026, 12, 15, hour: 0),
            schedules: ["銀行": "daily"]), 90000)
        // monthly：參考 = 12/1 00:00。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2026, 11, 30, hour: 23, minute: 59,
                                    second: 59), 30000),
                           txn(date(2026, 12, 1, hour: 0), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2026, 12, 1, hour: 0),
            schedules: ["銀行": "monthly"]), 90000)
        // yearly：參考 = 1/1 00:00。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2025, 12, 31, hour: 23, minute: 59,
                                    second: 59), 30000),
                           txn(date(2026, 1, 1, hour: 0), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2026, 1, 1, hour: 0),
            schedules: ["銀行": "yearly"]), 90000)
    }

    func testMonthlyResetMonthLengthsAndYearBoundary() {
        // 1/31 參考：周期由 1/1 起，上年 12/31 唔計。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2025, 12, 31, hour: 23, minute: 59,
                                    second: 59), 30000),
                           txn(date(2026, 1, 1, hour: 0), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2026, 1, 31, hour: 23, minute: 59,
                            second: 59),
            schedules: ["銀行": "monthly"]), 90000)
        // 4/30（30 日月）：3/31 唔計、4/1 計。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2026, 3, 31, hour: 23, minute: 59,
                                    second: 59), 30000),
                           txn(date(2026, 4, 1, hour: 0), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2026, 4, 30),
            schedules: ["銀行": "monthly"]), 90000)
        // daily 跨年：1/1 參考，12/31 唔計。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2025, 12, 31, hour: 23, minute: 59,
                                    second: 59), 30000),
                           txn(date(2026, 1, 1, hour: 0), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2026, 1, 1, hour: 1),
            schedules: ["銀行": "daily"]), 90000)
    }

    func testDailyPeriodStartDSTFallBack() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        // 2026-11-01 秋季撥慢：嗰日 25 小時，起點照當地午夜。
        let ref = ny.date(from: DateComponents(
            year: 2026, month: 11, day: 1, hour: 12)) ?? .distantPast
        let start = AccountBalanceCalculator.resetPeriodStart(
            schedule: "daily", referenceDate: ref, calendar: ny)
        XCTAssertEqual(start, ny.startOfDay(for: ref))
        let next = ny.date(byAdding: .day, value: 1, to: start ?? ref)
        XCTAssertEqual(next?.timeIntervalSince(start ?? ref), 25 * 3600)
        // DST 月 monthly 起點照係 3/1 當地 00:00。
        let marRef = ny.date(from: DateComponents(
            year: 2026, month: 3, day: 15, hour: 12)) ?? .distantPast
        let marStart = AccountBalanceCalculator.resetPeriodStart(
            schedule: "monthly", referenceDate: marRef, calendar: ny)
        XCTAssertEqual(marStart.map { ny.component(.day, from: $0) }, 1)
        XCTAssertEqual(marStart.map { ny.component(.hour, from: $0) }, 0)
    }

    // MARK: - 周期值變體／空白 key

    func testScheduleValueLongFormVariants() {
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedule("每一天"),
            "daily")
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedule("每個月"),
            "monthly")
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedule("每个月"),
            "monthly")
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedule("每一年"),
            "yearly")
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedule("ｄａｉｌｙ"),
            "daily")
        XCTAssertNil(
            AccountBalanceCalculator.normalizedResetSchedule("每週"))
        XCTAssertNil(
            AccountBalanceCalculator.normalizedResetSchedule("唔重置"))
        // 長寫法真係截斷結餘，唔係淨係認得個字。
        XCTAssertEqual(balance(
            "銀行",
            transactions: [txn(date(2026, 11, 20), 30000),
                           txn(date(2026, 12, 2), 10000)],
            opening: ["銀行": 100000], known: ["銀行"],
            reference: date(2026, 12, 15),
            schedules: ["銀行": "每個月"]), 90000)
    }

    func testBlankScheduleKeyCleanedOnUpdate() {
        // 空白 key 永遠唔生效，寫入嗰陣清走唔留死設定。
        XCTAssertEqual(
            AccountBalanceCalculator.updatedResetSchedules(
                ["": "daily", "銀行": "weekly"],
                account: "現金", schedule: "none"),
            ["銀行": "weekly"])
        XCTAssertEqual(
            AccountBalanceCalculator.updatedResetSchedules(
                ["\u{200B}": "daily"],
                account: "銀行", schedule: "monthly"),
            ["銀行": "monthly"])
    }

    func testNormalizedResetSchedules() {
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedules(
                ["Cash": "daily", "現金": " Monthly ",
                 "銀行": "weekly", "": "daily", "PayMe": "每個月"]),
            ["現金": "monthly", "PayMe": "monthly"])
        // 得別名 key 照保留寫法（同匯入舊行為一致）。
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedules(
                ["Cash": "daily"]),
            ["Cash": "daily"])
        XCTAssertEqual(
            AccountBalanceCalculator.normalizedResetSchedules([:]), [:])
    }

    // MARK: - 隱藏戶口：預設戶口／picker／新增

    func testDefaultAccountNameSkipsHidden() {
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: []), "現金")
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: ["現金"]), "八達通")
        // 別名寫法隱藏都避得開。
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: ["cash"]), "八達通")
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: ["信用卡"], preferred: "信用卡"),
            "現金")
        // 全部 preset 隱藏：照用 preferred，picker 保留現值。
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: AccountBalanceCalculator.presetAccounts),
            "現金")
        // 空白隱藏項唔算隱藏現金。
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: [""]), "現金")
        XCTAssertTrue(AccountBalanceCalculator.isHiddenAccount(
            "WeChat Pay", hiddenAccounts: ["微信支付"]))
        XCTAssertFalse(AccountBalanceCalculator.isHiddenAccount(
            "現金", hiddenAccounts: [""]))
    }

    func testHiddenAccountAddOutcome() {
        // preset 隱藏咗：唔報 duplicate，叫 view 恢復。
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "現金", customAccounts: [],
                hiddenAccounts: ["現金"]),
            .hiddenDuplicate("現金"))
        // 別名輸入同樣認得。
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "Cash", customAccounts: [],
                hiddenAccounts: ["現金"]),
            .hiddenDuplicate("現金"))
        // 自訂戶口隱藏咗。
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "Mox", customAccounts: ["Mox"],
                hiddenAccounts: ["mox"]),
            .hiddenDuplicate("Mox"))
        // 匯入戶口（唔喺自訂清單）隱藏咗都唔好加完唔見。
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "匯豐銀行", customAccounts: [],
                hiddenAccounts: ["HSBC"]),
            .hiddenDuplicate("匯豐銀行"))
        // 冇隱藏照舊 duplicate／added。
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "現金", customAccounts: [],
                hiddenAccounts: ["PayMe"]),
            .presetDuplicate("現金"))
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "渣打銀行", customAccounts: [],
                hiddenAccounts: ["PayMe"]),
            .added("渣打銀行"))
    }

    func testHiddenVariantsExcludeFromNetWorth() {
        // 全形／零寬／中文產品名／銀行中英名隱藏寫法全部生效。
        for hidden in ["ＰａｙＭｅ", "payme\u{200B}", " PayMe "] {
            XCTAssertNil(balance(
                "PayMe", transactions: [], opening: ["PayMe": 100000],
                known: ["PayMe"], reference: date(2026, 12, 15),
                hidden: [hidden]), hidden)
        }
        XCTAssertNil(balance(
            "WeChat Pay", transactions: [],
            opening: ["WeChat Pay": 100000], known: ["WeChat Pay"],
            reference: date(2026, 12, 15), hidden: ["微信支付"]))
        XCTAssertNil(balance(
            "匯豐銀行", transactions: [],
            opening: ["匯豐銀行": 100000], known: ["匯豐銀行"],
            reference: date(2026, 12, 15), hidden: ["HSBC"]))
    }

    func testHiddenPlusResetNetWorthAndNamedBalance() {
        let transactions = [
            txn(date(2026, 11, 20), 50000, account: "PayMe"),
            txn(date(2026, 12, 2), 10000, account: "PayMe")
        ]
        let balances = AccountBalanceCalculator.balances(
            transactions: transactions,
            openingBalances: ["PayMe": 100000, "現金": 50000],
            knownAccounts: ["PayMe", "現金"],
            referenceDate: date(2026, 12, 15),
            resetSchedules: ["PayMe": "monthly"],
            hiddenAccounts: ["PayMe"], calendar: calendar)
        XCTAssertEqual(
            AccountBalanceCalculator.totals(balances: balances).netMinor,
            50000)
        // 指名查隱藏＋重置戶口：答本周期真結餘。
        XCTAssertEqual(
            AccountBalanceCalculator.balanceMinor(
                forAccount: "PayMe", transactions: transactions,
                openingBalances: ["PayMe": 100000], knownAccounts: [],
                referenceDate: date(2026, 12, 15),
                resetSchedules: ["PayMe": "monthly"],
                calendar: calendar), 90000)
    }

    // MARK: - 統計／Widget 語意（隱藏／重置唔刪交易）

    func testStatsAndWidgetIncludeHiddenAndPreResetTransactions() {
        // 2026-12-15 星期二；本週一 = 12/14。
        let ref = date(2026, 12, 15, hour: 11)
        let hiddenToday = txn(date(2026, 12, 15, hour: 9), 12300,
                              account: "PayMe")
        let preResetThisMonth = txn(date(2026, 12, 2), 20000,
                                    account: "銀行")
        let transactions = [hiddenToday, preResetThisMonth]
        // 統計分類總額：隱藏戶口＋重置戶口本月支出照計。
        let confirmed = LedgerStats.confirmed(
            transactions, in: date(2026, 12, 1))
        XCTAssertEqual(
            LedgerStats.total(confirmed, direction: .expense), 32300)
        XCTAssertEqual(
            LedgerStats.categoryTotals(confirmed, direction: .expense)
                .first?.total, 32300)
        // Widget 今日／本週／本月照計隱藏戶口支出。
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: ref,
            calendar: calendar)
        XCTAssertEqual(figures.todayExpenseMinor, 12300)
        XCTAssertEqual(figures.weekExpenseMinor, 12300)
        XCTAssertEqual(figures.monthExpenseMinor, 32300)
        // 但戶口結餘：PayMe 隱藏唔入清單，銀行 daily 重置
        // 只計今日（今日冇銀行交易）＝期初。
        let balances = AccountBalanceCalculator.balances(
            transactions: transactions,
            openingBalances: ["PayMe": 100000, "銀行": 100000],
            knownAccounts: ["PayMe", "銀行"], referenceDate: ref,
            resetSchedules: ["銀行": "daily"],
            hiddenAccounts: ["PayMe"], calendar: calendar)
        XCTAssertEqual(balances.map { $0.name }, ["銀行"])
        XCTAssertEqual(balances.first?.balanceMinor, 100000)
    }

    // MARK: - 備份

    func testBackupExportNormalizesResetSchedules() throws {
        FeatureStore.hiddenAccounts = ["PayMe"]
        FeatureStore.accountResetSchedules = [
            "Cash": "daily", "現金": " Monthly ",
            "銀行": "weekly", "": "daily"
        ]
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: []))
        let decoded = try XCTUnwrap(
            BackupHelper.decodeBackupFile(data: data))
        // 匯出已清洗，同匯入同一把尺，唔帶死設定入備份檔。
        XCTAssertEqual(decoded.accountResetSchedules,
                       ["現金": "monthly"])
        XCTAssertEqual(decoded.hiddenAccounts, ["PayMe"])
    }

    func testBackupOverwriteEmptyClearsHiddenAndReset() {
        FeatureStore.hiddenAccounts = ["PayMe"]
        FeatureStore.accountResetSchedules = ["銀行": "monthly"]
        var backup = LedgerBackupFile(
            transactions: [], openingBalances: [:], customCategories: [],
            recurringRules: [], cardRules: [], savingsGoals: [],
            ledgers: ["個人"])
        // 備份明寫空清單（匯出嗰陣冇隱藏／冇重置）覆寫要清走，
        // 同舊備份冇欄（nil 保留現有）分開。
        backup.hiddenAccounts = []
        backup.accountResetSchedules = [:]
        BackupHelper.applyRestoredSettings(backup, mode: .overwrite)
        XCTAssertEqual(FeatureStore.hiddenAccounts, [])
        XCTAssertEqual(FeatureStore.accountResetSchedules, [:])
    }

    func testBackupMergeHiddenResetWithLongFormSchedule() {
        FeatureStore.hiddenAccounts = []
        FeatureStore.accountResetSchedules = [:]
        var backup = LedgerBackupFile(
            transactions: [], openingBalances: [:], customCategories: [],
            recurringRules: [], cardRules: [], savingsGoals: [],
            ledgers: ["個人"])
        backup.hiddenAccounts = ["微信支付"]
        backup.accountResetSchedules = ["銀行": "每個月"]
        BackupHelper.applyRestoredSettings(backup, mode: .merge)
        XCTAssertEqual(FeatureStore.hiddenAccounts, ["微信支付"])
        XCTAssertTrue(AccountBalanceCalculator.isHiddenAccount(
            "WeChat Pay", hiddenAccounts: FeatureStore.hiddenAccounts))
        XCTAssertEqual(FeatureStore.accountResetSchedules,
                       ["銀行": "monthly"])
    }
}
