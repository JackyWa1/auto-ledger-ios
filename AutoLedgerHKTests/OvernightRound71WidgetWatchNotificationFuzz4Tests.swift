import XCTest
import UserNotifications
@testable import AutoLedgerHK

/// Overnight round71：widget／Watch／通知 fuzz4
/// （round55 fuzz3 之後第四輪，專攻身份變體／型別邊界／
/// 部分損壞數據）。
/// - Watch payload 貨幣白名單寫死 9 種，備份還原將顯示
///   貨幣寫做 AUD／VND 之後 Watch 入數靜靜當 HKD。
/// - 前景通知唔跟分開關（擷取／預算），關咗照彈照響。
/// - 目的地變體喺 tabIndex 等 exact 對唔上，撳通知冇反應。
/// - 快照分類 exact 名分行，「餐饮／Dining／餐飲」donut
///   出三行同一分類。
/// Widget／Watch target 冇 unit test target，嗰邊改動
/// （fingerprint 清洗、分類身份合併、scalar 型別清洗、
/// 部分 context 守衛、金額分隔符、佔比飽和）只有 parse
/// ＋本地 harness 驗證。
final class OvernightRound71WidgetWatchNotificationFuzz4Tests:
    XCTestCase {

    private var savedCurrency: Any?
    private var savedLedger: Any?

    override func setUp() {
        super.setUp()
        savedCurrency = UserDefaults.standard
            .object(forKey: "displayCurrency")
        savedLedger = UserDefaults.standard
            .object(forKey: "currentLedger")
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.currentLedger = "個人"
    }

    override func tearDown() {
        if let savedCurrency {
            UserDefaults.standard.set(
                savedCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard
                .removeObject(forKey: "displayCurrency")
        }
        if let savedLedger {
            UserDefaults.standard.set(
                savedLedger, forKey: "currentLedger")
        } else {
            UserDefaults.standard
                .removeObject(forKey: "currentLedger")
        }
        super.tearDown()
    }

    // MARK: - 目的地變體（消費端）

    func testDestinationConsumersNormalizeVariants() {
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: " Pending "), 0)
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "ＳＵＭＭＡＲＹ"), 1)
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "accounts"), 3)
        XCTAssertNil(DeepLinkPolicy.tabIndex(for: "settings"))
        XCTAssertTrue(DeepLinkPolicy.opensPendingList(for: "PENDING"))
        XCTAssertFalse(DeepLinkPolicy.opensPendingList(for: "recent"))
        XCTAssertTrue(DeepLinkPolicy.resetsStats(for: " Categories "))
        XCTAssertTrue(DeepLinkPolicy.resetsLedger(for: "ＲＥＣＥＮＴ"))
        XCTAssertFalse(DeepLinkPolicy.resetsLedger(for: "pending"))
    }

    // MARK: - 前景呈現分開關

    func testForegroundPresentationRespectsSubToggles() {
        func options(
            capture: Bool = true, budget: Bool = true,
            identifier: String,
            status: UNAuthorizationStatus = .authorized
        ) -> UNNotificationPresentationOptions {
            NotificationHelper.foregroundPresentationOptions(
                notificationsEnabled: true,
                captureEnabled: capture,
                budgetAlertsAllowed: budget,
                identifier: identifier, status: status)
        }
        // 關咗擷取通知：擷取／記錄成功只入列表。
        XCTAssertEqual(
            options(capture: false, identifier: "capture-abc-1"),
            [.list])
        XCTAssertEqual(
            options(capture: false,
                    identifier: "record-success-abc"),
            [.list])
        // 其他類唔受擷取開關影響。
        XCTAssertEqual(
            options(capture: false, identifier: "anomaly-abc|1"),
            [.banner, .list, .sound])
        // 關咗預算提醒：預算通知只入列表（identifier 變體
        // 一樣認得）。
        XCTAssertEqual(
            options(budget: false,
                    identifier: "budgetAlerted-2026-12-x-100"),
            [.list])
        XCTAssertEqual(
            options(budget: false, identifier: "capture-abc-1"),
            [.banner, .list, .sound])
        // denied／notDetermined 唔扮彈到。
        XCTAssertEqual(
            options(identifier: "capture-abc-1", status: .denied),
            [.list])
        XCTAssertEqual(
            options(identifier: "capture-abc-1",
                    status: .notDetermined),
            [.list])
        // 舊簽名行為不變。
        XCTAssertEqual(
            NotificationHelper.foregroundPresentationOptions(
                notificationsEnabled: true, status: .authorized),
            [.banner, .list, .sound])
    }

    // MARK: - Watch payload 貨幣／ID

    func testWatchPayloadAcceptsFallbackRateCurrencies() {
        // 備份還原可以將顯示貨幣寫做匯率表入面任何一種，
        // Watch 照嗰種貨幣入數，phone 唔可以靜靜當 HKD。
        for code in ["AUD", "SGD", "VND", "IDR", "KWD", "MOP"] {
            XCTAssertEqual(WatchExpensePayload.parse([
                "watchExpenseMinor": 1000,
                "watchCurrency": code,
                "watchExpenseID": "r71-\(code.lowercased())"
            ])?.currencyCode, code, code)
        }
        // Round155：冇匯率嘅怪代碼唔再靜靜跌 HKD
        // （舊 round18 約定改）——Watch 畫面貨幣同入帳
        // 貨幣唔一致差成倍，成份拒、Watch 保留金額。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "XXX",
            "watchExpenseID": "r71-xxx"
        ]))
        // 內部空白貨幣變體認返。
        XCTAssertEqual(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "J\u{00A0}P Y",
            "watchExpenseID": "r71-jpy"
        ])?.currencyCode, "JPY")
    }

    func testWatchPayloadUUIDCaseCanonical() {
        let upper = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchExpenseID": "123E4567-E89B-12D3-A456-426614174000"])
        let lower = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchExpenseID": "123e4567-e89b-12d3-a456-426614174000"])
        XCTAssertEqual(upper?.fingerprint, lower?.fingerprint)
        // 非 UUID ID 大小寫照舊分開。
        let a = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000, "watchExpenseID": "R71-ID"])
        let b = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000, "watchExpenseID": "r71-id"])
        XCTAssertNotEqual(a?.fingerprint, b?.fingerprint)
    }

    // MARK: - 貨幣代碼內部空白

    func testCurrencyCodeInternalWhitespaceStripped() {
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("HK\u{00A0}D"), "HKD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("J P Y"), "JPY")
        XCTAssertEqual(
            CurrencyMinorUnits.exponent(for: "J\u{2009}PY"), 0)
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode(""), "")
    }

    // MARK: - 排隊 fingerprint 清洗

    func testCleanedQueuedFingerprint() {
        XCTAssertEqual(
            WidgetSnapshot.cleanedQueuedFingerprint(" abc\u{200B} "),
            "abc")
        XCTAssertEqual(
            WidgetSnapshot.cleanedQueuedFingerprint("\u{FEFF}xyz"),
            "xyz")
        XCTAssertEqual(
            WidgetSnapshot.cleanedQueuedFingerprint(" \u{200B} "), "")
        XCTAssertEqual(
            WidgetSnapshot.cleanedQueuedFingerprint("watch-123"),
            "watch-123")
    }

    // MARK: - 快照分類身份合併

    func testWidgetFiguresCategoryIdentityMerge() {
        let calendar = Calendar.current
        let reference = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 15, hour: 12)) ?? Date()
        func txn(_ fingerprint: String, _ minor: Int,
                 custom: String) -> LedgerTransaction {
            let transaction = LedgerTransaction(
                createdAt: reference, amountMinor: minor,
                currencyCode: "HKD", direction: .expense,
                merchant: "商戶", category: .dining,
                fingerprint: fingerprint, source: .manual,
                status: .confirmed, accountName: "現金")
            transaction.ledgerName =
                FeatureStore.currentLedger
            transaction.customCategoryName = custom
            return transaction
        }
        let figures = WidgetSnapshot.figures(
            transactions: [
                txn("r71-a", 1000, custom: ""),
                txn("r71-b", 2000, custom: "餐饮"),
                txn("r71-c", 4000, custom: "Dining"),
                txn("r71-d", 8000, custom: "餐飲\u{200B}")
            ],
            reference: reference)
        // 四種寫法同一分類，donut 只出一行、總額相加。
        XCTAssertEqual(figures.categories.count, 1)
        XCTAssertEqual(figures.categories.first?.name, "餐飲")
        XCTAssertEqual(figures.categories.first?.minor, 15_000)
    }
}
