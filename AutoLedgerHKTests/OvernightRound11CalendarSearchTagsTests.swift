import XCTest
@testable import AutoLedgerHK

/// Overnight round11：日曆／搜尋／標籤審核（local，未 push）。
/// 日曆格 offset 以前用傳入嗰日嘅 weekday、每日總額唔擋其他
/// 月份；搜尋／戶口篩選認支出留低嘅舊目的地、全空格自訂分類
/// 篩唔到；標籤寫入／刪除 exact 相等，變體寫法刪唔走、計數
/// 同篩選對唔上。掂 UserDefaults 嘅 setUp 保存、tearDown 還原。
final class OvernightRound11CalendarSearchTagsTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "allTags", "transactionTags", "displayCurrency",
        "hideBalances", "exchangeRates", "appLanguage"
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
        FeatureStore.hideBalances = false
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
        UserDefaults.standard.removeObject(forKey: "allTags")
        UserDefaults.standard.removeObject(forKey: "transactionTags")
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
        calendar.firstWeekday = 2 // 星期一
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        hkCalendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private func txn(fingerprint: String,
                     createdAt: Date? = nil,
                     amountMinor: Int = 10_000,
                     direction: TransactionDirection = .expense,
                     merchant: String = "商戶",
                     category: ExpenseCategory = .dining,
                     accountName: String = "現金") -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt ?? date(2026, 12, 10),
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: accountName)
    }

    private func apply(_ transactions: [LedgerTransaction],
                       search: String = "",
                       category: String = "全部",
                       account: String = "全部") -> [LedgerTransaction] {
        LedgerFilter.apply(
            transactions, searchText: search, category: category,
            account: account, directionLabel: "全部", tag: "全部",
            tagsFor: { _ in [] }, includeAmount: true)
    }

    // MARK: - 日曆

    func testCalendarGridOffsetFromMonthStartNotPassedDay() {
        // 2026-12-01 星期二，星期一做第一欄 offset = 1；
        // 傳月中／月尾入嚟都要同一格。
        XCTAssertEqual(
            CalendarGrid.firstWeekdayOffset(
                month: date(2026, 12, 1), calendar: hkCalendar), 1)
        XCTAssertEqual(
            CalendarGrid.firstWeekdayOffset(
                month: date(2026, 12, 15), calendar: hkCalendar), 1)
        XCTAssertEqual(
            CalendarGrid.firstWeekdayOffset(
                month: date(2026, 12, 31), calendar: hkCalendar), 1)
        // 2026-11-01 星期日，offset = 6。
        XCTAssertEqual(
            CalendarGrid.firstWeekdayOffset(
                month: date(2026, 11, 20), calendar: hkCalendar), 6)
    }

    func testCalendarGridDaysInMonthAndDate() {
        XCTAssertEqual(
            CalendarGrid.daysInMonth(
                month: date(2024, 2, 10), calendar: hkCalendar), 29)
        XCTAssertEqual(
            CalendarGrid.daysInMonth(
                month: date(2026, 2, 10), calendar: hkCalendar), 28)
        XCTAssertEqual(
            CalendarGrid.daysInMonth(
                month: date(2026, 12, 10), calendar: hkCalendar), 31)
        let day = CalendarGrid.date(
            day: 15, month: date(2026, 12, 28), calendar: hkCalendar)
        XCTAssertEqual(hkCalendar.component(.day, from: day), 15)
        XCTAssertEqual(hkCalendar.component(.month, from: day), 12)
    }

    func testDailyExpenseTotalsMonthGuardExcludesOtherMonths() {
        let transactions = [
            txn(fingerprint: "dec", createdAt: date(2026, 12, 10),
                amountMinor: 10_000),
            // 上個月同日唔可以疊入今個月 10 號格。
            txn(fingerprint: "nov", createdAt: date(2026, 11, 10),
                amountMinor: 99_000),
            txn(fingerprint: "dec11", createdAt: date(2026, 12, 11),
                amountMinor: 2_000)
        ]
        let totals = DailyExpenseTotals.totalsByDay(
            transactions: transactions,
            month: date(2026, 12, 20), calendar: hkCalendar)
        XCTAssertEqual(totals[10], 10_000)
        XCTAssertEqual(totals[11], 2_000)
        XCTAssertEqual(totals.values.reduce(0, +), 12_000)
    }

    // MARK: - 搜尋／篩選

    func testStaleDestinationIgnoredForNonTransfer() {
        let expense = txn(fingerprint: "e", accountName: "現金")
        expense.destinationAccount = "八達通"
        XCTAssertEqual(apply([expense], search: "八達通").count, 0)
        XCTAssertEqual(apply([expense], search: "Octopus").count, 0)
        XCTAssertEqual(apply([expense], account: "八達通").count, 0)
        XCTAssertEqual(apply([expense], account: "現金").count, 1)

        let income = txn(fingerprint: "i", direction: .income,
                         merchant: "薪金", category: .salary,
                         accountName: "銀行")
        income.destinationAccount = "八達通"
        XCTAssertEqual(apply([income], account: "八達通").count, 0)
    }

    func testTransferDestinationStillSearchableAndFilterable() {
        let topUp = txn(fingerprint: "t", direction: .transfer,
                        merchant: "增值", category: .transport,
                        accountName: "銀行")
        topUp.destinationAccount = "Cash"
        // 目的地別名 Cash 正規名現金都要搜／篩得到。
        XCTAssertEqual(apply([topUp], search: "現金").count, 1)
        XCTAssertEqual(apply([topUp], account: "現金").count, 1)
        XCTAssertEqual(apply([topUp], account: "銀行").count, 1)
    }

    func testTransferToExternalIsNotCash() {
        let external = txn(fingerprint: "x", direction: .transfer,
                           merchant: "轉出", category: .misc,
                           accountName: "銀行")
        external.destinationAccount = ""
        XCTAssertEqual(apply([external], search: "現金").count, 0)
        XCTAssertEqual(apply([external], account: "現金").count, 0)
        XCTAssertEqual(apply([external], account: "銀行").count, 1)
    }

    func testWhitespaceCustomCategoryFallsBackToRaw() {
        let tx = txn(fingerprint: "w", category: .dining)
        tx.customCategoryName = "   "
        XCTAssertEqual(
            LedgerSearch.displayedCategory(
                customCategoryName: "   ", categoryRaw: "餐飲"), "餐飲")
        XCTAssertEqual(
            LedgerSearch.displayedCategory(
                customCategoryName: " 寵物 ", categoryRaw: "其他"), "寵物")
        XCTAssertEqual(apply([tx], category: "餐飲").count, 1)
        XCTAssertEqual(apply([tx], search: "餐飲").count, 1)
    }

    // MARK: - 標籤

    func testCleanedTagsIdentityDedupe() {
        XCTAssertEqual(
            TagStore.cleanedTags(
                ["#旅行", "旅行", " Travel ", "travel", "Ｔｒａｖｅｌ",
                 "", "  ", "#", "＃出差"]),
            ["旅行", "Travel", "出差"])
        XCTAssertTrue(TagStore.sameTag("#Travel", " travel "))
        XCTAssertFalse(TagStore.sameTag("", ""))
        XCTAssertFalse(TagStore.sameTag("旅行", "出差"))
    }

    func testNormalizedTagsCleansExisting() {
        XCTAssertEqual(
            TagStore.normalizedTags(
                from: "travel，#日本",
                existing: ["#Travel", "旅行", "旅行"]),
            ["Travel", "旅行", "日本"])
    }

    func testSetTagsCleansAndAllTagsIdentityMerge() {
        let tx = txn(fingerprint: "tag1")
        TagStore.allTags = ["Travel", "travel", "#旅行"]
        // 讀 allTags 已去重清洗，唔出重複 id。
        XCTAssertEqual(TagStore.allTags, ["Travel", "旅行"])
        TagStore.setTags(["travel", "#日本", "日本", ""], for: tx)
        XCTAssertEqual(TagStore.tags(for: tx), ["travel", "日本"])
        // allTags 保留原寫法，唔加變體。
        XCTAssertEqual(TagStore.allTags, ["Travel", "旅行", "日本"])
    }

    func testDeleteTagRemovesVariantsEverywhere() {
        let first = txn(fingerprint: "d1")
        let second = txn(fingerprint: "d2")
        TagStore.setTags(["Travel", "旅行"], for: first)
        TagStore.setTags(["travel"], for: second)
        TagStore.deleteTag(
            "TRAVEL", fingerprints: ["d1", "d2", "missing"])
        XCTAssertEqual(TagStore.tags(for: first), ["旅行"])
        XCTAssertEqual(TagStore.tags(for: second), [])
        XCTAssertEqual(TagStore.allTags, ["旅行"])
    }

    func testApplyRestoredTagsIdentityUnion() {
        let tx = txn(fingerprint: "r1")
        TagStore.setTags(["旅行"], for: tx)
        TagStore.applyRestoredTags(
            ["r1": ["#旅行", "Travel", "travel"]],
            extraAllTags: ["#出差", "出差"])
        XCTAssertEqual(TagStore.tags(for: tx), ["旅行", "Travel"])
        XCTAssertEqual(TagStore.allTags, ["旅行", "出差", "Travel"])
    }

    func testRecordTagsAndBackupTagCodingUseSameCleaning() {
        FeatureStore.recordTags("#旅行，日本、travel;Travel")
        XCTAssertEqual(
            Set(TagStore.allTags), Set(["旅行", "日本", "travel"]))

        let encoded = BackupHelper.encodeTags(["#旅行", "旅行", "出差,公司"])
        XCTAssertEqual(
            BackupHelper.decodeTags(encoded), ["旅行", "出差,公司"])
        XCTAssertEqual(
            BackupHelper.decodeTags("#屋企,超市;屋企",
                                    legacySeparator: ","),
            ["屋企", "超市;屋企"])
    }
}
