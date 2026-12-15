import XCTest
@testable import AutoLedgerHK

/// Round18 widget／Watch 邏輯：
/// (1) 快照冇日期，過午夜唔開 app 尋日支出當今日顯示；
/// (2) Watch 入帳寫死 HKD，顯示貨幣 JPY／KRW 嗰陣差廿倍，
///     payload 冇金額上限／商戶正規化／防重 ID；
/// (3) widget 快照要連快照日同語言一齊寫。
/// 掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class Round18WidgetWatchTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency",
        "ledgerNames", "currentLedger",
        "widgetTodayExpenseMinor", "widgetPendingCount",
        "widgetDisplayCurrency", "widgetHideBalances",
        "widgetSnapshotDay", "widgetLanguage"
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
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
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

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour))!
    }

    // MARK: - 快照日期（跨午夜歸零）

    func testDisplayedTodayExpenseOnlyForSameDaySnapshot() {
        let reference = date(2026, 12, 13, hour: 0)
        let todayStart = calendar.startOfDay(for: reference).timeIntervalSince1970
        let yesterdayStart = calendar.startOfDay(
            for: date(2026, 12, 12, hour: 23)).timeIntervalSince1970
        let tomorrowStart = calendar.startOfDay(
            for: date(2026, 12, 14, hour: 1)).timeIntervalSince1970

        XCTAssertEqual(WidgetSnapshot.displayedTodayExpenseMinor(
            snapshotMinor: 12800, snapshotDay: todayStart,
            reference: reference, calendar: calendar), 12800)
        // 尋日快照唔可以當今日支出顯示。
        XCTAssertEqual(WidgetSnapshot.displayedTodayExpenseMinor(
            snapshotMinor: 12800, snapshotDay: yesterdayStart,
            reference: reference, calendar: calendar), 0)
        // 未來日期（時鐘／時區異常）一樣唔顯示。
        XCTAssertEqual(WidgetSnapshot.displayedTodayExpenseMinor(
            snapshotMinor: 12800, snapshotDay: tomorrowStart,
            reference: reference, calendar: calendar), 0)
        // 舊版快照冇日期：寧願顯示 0 都唔好顯示唔知邊日嘅數。
        XCTAssertEqual(WidgetSnapshot.displayedTodayExpenseMinor(
            snapshotMinor: 12800, snapshotDay: nil,
            reference: reference, calendar: calendar), 0)
        XCTAssertEqual(WidgetSnapshot.displayedTodayExpenseMinor(
            snapshotMinor: 12800, snapshotDay: 0,
            reference: reference, calendar: calendar), 0)
    }

    // MARK: - 快照寫入日期同語言

    @MainActor
    func testWidgetSnapshotUpdateWritesDayAndLanguage() {
        FeatureStore.appLanguage = "en"
        let transaction = LedgerTransaction(
            amountMinor: 10000, currencyCode: "HKD", direction: .expense,
            merchant: "惠康", category: .supermarket,
            fingerprint: "r18-w1", source: .manual, status: .pending,
            accountName: "Mox")
        transaction.ledgerName = "個人"
        WidgetSnapshot.update(transactions: [transaction])

        XCTAssertEqual(UserDefaults.standard.integer(forKey: "widgetPendingCount"), 1)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "widgetLanguage"), "en")
        let snapshotDay = UserDefaults.standard.double(forKey: "widgetSnapshotDay")
        XCTAssertGreaterThan(snapshotDay, 0)
        XCTAssertTrue(Calendar.current.isDate(
            Date(timeIntervalSince1970: snapshotDay), inSameDayAs: Date()))
    }

    // MARK: - Watch payload 解析

    func testWatchPayloadKeepsDisplayCurrency() {
        // JPY 1000 圓入帳要係 JPY 1000，唔係 HKD 1,000.00。
        let parsed = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": " jpy ",
            "watchMerchant": " Apple Watch ",
            "watchExpenseID": "ABC-123"
        ])
        XCTAssertEqual(parsed?.amountMinor, 1000)
        XCTAssertEqual(parsed?.currencyCode, "JPY")
        XCTAssertEqual(parsed?.merchant, "Apple Watch")
        XCTAssertEqual(parsed?.fingerprint, "watch-ABC-123")
    }

    func testWatchPayloadFallsBackForOldOrBrokenPayload() {
        // 舊版 Watch 冇傳貨幣／ID：照舊當 HKD 入帳，ID 自動俾。
        let legacy = WatchExpensePayload.parse(["watchExpenseMinor": 5000])
        XCTAssertEqual(legacy?.currencyCode, "HKD")
        XCTAssertEqual(legacy?.merchant, "Apple Watch")
        XCTAssertTrue(legacy?.fingerprint.hasPrefix("watch-") ?? false)

        // Round155：清單以外嘅貨幣成份拒（以前跌 HKD，
        // Watch 畫面貨幣同入帳唔一致差成倍）。
        let unknown = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000, "watchCurrency": "XXX"
        ])
        XCTAssertNil(unknown)

        // 損壞 ID（太長／有符號）唔好入 fingerprint。
        let badID = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchExpenseID": String(repeating: "a", count: 65)
        ])
        XCTAssertNotEqual(badID?.fingerprint,
                          "watch-" + String(repeating: "a", count: 65))
    }

    func testWatchPayloadRejectsInvalidAmounts() {
        XCTAssertNil(WatchExpensePayload.parse([:]))
        XCTAssertNil(WatchExpensePayload.parse(["watchExpenseMinor": 0]))
        XCTAssertNil(WatchExpensePayload.parse(["watchExpenseMinor": -5000]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": WatchExpensePayload.maxAmountMinor + 1
        ]))
        XCTAssertNotNil(WatchExpensePayload.parse([
            "watchExpenseMinor": WatchExpensePayload.maxAmountMinor
        ]))
    }

    func testWatchPayloadTrimsAndCapsMerchant() {
        let parsed = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchMerchant": "  " + String(repeating: "店", count: 100) + "  "
        ])
        XCTAssertEqual(parsed?.merchant.count, 60)
        let blank = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000, "watchMerchant": "   "
        ])
        XCTAssertEqual(blank?.merchant, "Apple Watch")
    }
}
