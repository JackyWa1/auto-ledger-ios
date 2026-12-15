import XCTest
@testable import AutoLedgerHK

/// Round135 search/calendar/tags/ledger audit 回歸：
/// - dollars 只跟 USD、euro/pound 單數寫法；
/// - 標籤改名（身份變體一齊改、改做已有名合併去重、
///   model 欄同步、空名唔改）；
/// - 未來月份導航上限（最新交易月份）＋夾返；
/// - 日曆每日總額只計傳入篩選集合＋本月，逐格加埋
///   等於篩選後月支出；
/// - 篩選身份變體（#標籤／全形／英文分類／轉出方向）。
final class OvernightRound135SearchCalendarTagsLedgerTests: XCTestCase {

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
        TagStore.clearMapCache()
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        TagStore.clearMapCache()
        super.tearDown()
    }

    private var hkCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        hkCalendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private func txn(fingerprint: String,
                     createdAt: Date? = nil,
                     amountMinor: Int = 34_250,
                     currencyCode: String = "HKD",
                     direction: TransactionDirection = .expense,
                     merchant: String = "商戶",
                     category: ExpenseCategory = .dining,
                     accountName: String = "現金") -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt ?? date(2026, 12, 10),
            amountMinor: amountMinor, currencyCode: currencyCode,
            direction: direction, merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: accountName)
    }

    private func matches(_ transaction: LedgerTransaction,
                         query: String,
                         tags: [String] = []) -> Bool {
        LedgerSearch.matches(
            query: query,
            fields: LedgerSearch.fields(
                for: transaction, tags: tags, includeAmount: true))
    }

    // MARK: - 金額標記跟幣別

    func testDollarsOnlyMatchesUSD() {
        let hkd = txn(fingerprint: "r135-hkd")
        XCTAssertFalse(matches(hkd, query: "342.50 dollars"))
        XCTAssertFalse(matches(hkd, query: "342.50 dollar"))
        XCTAssertTrue(matches(hkd, query: "342.50蚊"))
        let twd = txn(fingerprint: "r135-twd", currencyCode: "TWD")
        XCTAssertFalse(matches(twd, query: "342.50 dollars"))
        let usd = txn(fingerprint: "r135-usd", currencyCode: "USD")
        XCTAssertTrue(matches(usd, query: "342.50 dollars"))
        XCTAssertTrue(matches(usd, query: "342.50 dollar"))
    }

    func testSingularEnglishCurrencyUnits() {
        let eur = txn(fingerprint: "r135-eur", amountMinor: 100,
                      currencyCode: "EUR")
        XCTAssertTrue(matches(eur, query: "1 euro"))
        XCTAssertTrue(matches(eur, query: "1 euros"))
        XCTAssertTrue(matches(eur, query: "€1"))
        let gbp = txn(fingerprint: "r135-gbp", amountMinor: 100,
                      currencyCode: "GBP")
        XCTAssertTrue(matches(gbp, query: "1 pound"))
        XCTAssertFalse(matches(gbp, query: "1 euro"))
    }

    // MARK: - 標籤改名

    func testRenameTagMergesVariantsAndSyncsModelField() {
        let first = txn(fingerprint: "r135-tag-1")
        let second = txn(fingerprint: "r135-tag-2")
        TagStore.setTags(["Travel", "日本"], for: first)
        TagStore.setTags(["travel", "出差"], for: second)
        // 改做已有標籤名 = 合併，逐筆唔出兩個「出差」。
        let renamed = TagStore.renameTag(
            "#Ｔｒａｖｅｌ", to: "出差",
            fingerprints: [first.fingerprint, second.fingerprint])
        XCTAssertEqual(renamed, "出差")
        XCTAssertEqual(TagStore.tags(for: first), ["出差", "日本"])
        XCTAssertEqual(TagStore.tags(for: second), ["出差"])
        XCTAssertFalse(TagStore.allTags.contains {
            TagStore.sameTag($0, "Travel")
        })
        // model 欄嗰份一齊改，備份 mergedTags 唔帶返舊名。
        let modelText = BackupHelper.encodeTags(["travel", "日本"])
        let updated = TagStore.renamingTag(
            "Travel", to: "出差", inModelTags: modelText)
        XCTAssertEqual(BackupHelper.decodeTags(updated), ["出差", "日本"])
        // 空名唔改。
        XCTAssertNil(TagStore.renameTag(
            "出差", to: "  # ", fingerprints: [first.fingerprint]))
        XCTAssertEqual(TagStore.tags(for: first), ["出差", "日本"])
    }

    // MARK: - 未來月份導航

    func testMonthNavigationAllowsLatestTransactionMonth() {
        let now = date(2026, 12, 15)
        XCTAssertEqual(
            LedgerMonthNavigation.maxMonthOffset(
                latestTransactionDate: nil, now: now), 0)
        XCTAssertEqual(
            LedgerMonthNavigation.maxMonthOffset(
                latestTransactionDate: date(2026, 11, 1), now: now), 0)
        XCTAssertEqual(
            LedgerMonthNavigation.maxMonthOffset(
                latestTransactionDate: date(2027, 2, 1), now: now), 2)
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(3, maxOffset: 2), 2)
        XCTAssertEqual(
            LedgerMonthNavigation.clamped(-5, maxOffset: 2), -5)
    }

    // MARK: - 日曆總額跟篩選集合

    func testCalendarTotalsSumToFilteredMonthExpense() {
        let dec = date(2026, 12, 1)
        let a = txn(fingerprint: "r135-cal-a",
                    createdAt: date(2026, 12, 3), amountMinor: 10_000)
        let b = txn(fingerprint: "r135-cal-b",
                    createdAt: date(2026, 12, 3), amountMinor: 5_000)
        let otherMonth = txn(fingerprint: "r135-cal-c",
                             createdAt: date(2026, 11, 3),
                             amountMinor: 99_900)
        let income = txn(fingerprint: "r135-cal-d",
                         createdAt: date(2026, 12, 4),
                         amountMinor: 88_800, direction: .income)
        // caller 傳篩選後集合（得 a）；日曆唔可以自己加返 b，
        // 其他月份同收入都唔入支出格。
        let totals = DailyExpenseTotals.totalsByDay(
            transactions: [a, otherMonth, income],
            month: dec, calendar: hkCalendar)
        XCTAssertEqual(totals[3], 10_000)
        XCTAssertNil(totals[4])
        XCTAssertEqual(totals.values.reduce(0, +), 10_000)
        _ = b
    }

    // MARK: - 篩選身份變體

    func testFilterIdentityVariants() {
        let expense = txn(fingerprint: "r135-f-exp", merchant: "麥當勞")
        let transfer = txn(fingerprint: "r135-f-tr",
                           direction: .transfer, merchant: "增值")
        let all = [expense, transfer]
        func apply(category: String = "全部",
                   direction: String = "全部",
                   tag: String = "全部") -> [LedgerTransaction] {
            LedgerFilter.apply(
                all, searchText: "", category: category,
                account: "全部", directionLabel: direction, tag: tag,
                tagsFor: { $0.fingerprint == "r135-f-exp"
                    ? ["旅行"] : [] },
                includeAmount: true)
        }
        XCTAssertEqual(apply(category: "Dining").map { $0.fingerprint },
                       ["r135-f-exp", "r135-f-tr"])
        XCTAssertEqual(apply(direction: "轉出").map { $0.fingerprint },
                       ["r135-f-tr"])
        XCTAssertEqual(apply(direction: "轉入").map { $0.fingerprint },
                       ["r135-f-tr"])
        XCTAssertEqual(apply(tag: "#旅行").map { $0.fingerprint },
                       ["r135-f-exp"])
        XCTAssertEqual(apply(tag: "＃旅行").map { $0.fingerprint },
                       ["r135-f-exp"])
    }
}
