import XCTest
@testable import AutoLedgerHK

/// Overnight round31：widget／Watch／深連結／通知深審。
/// - 撳通知以前冇 didReceive 路由，淨係開 app 停喺上次嗰頁；
///   而家 userInfo 目的地優先、舊通知按 identifier 前綴推斷。
/// - 深連結／widget 記帳旗以前冇時間戳，隔日開 app 無啦啦
///   跳頁／彈記帳 sheet；15 分鐘外當過期，冇時間戳都唔跳。
/// - summary／categories／recent 深連結要重置對應頁去今個月，
///   唔好淨切 tab 停喺舊月份同 widget 對唔上。
/// - 通知按類分組 threadIdentifier。
final class OvernightRound31WidgetWatchNotificationTests: XCTestCase {

    // MARK: - 通知撳入目的地

    func testNotificationDestinationFromUserInfo() {
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "capture-abc-123",
                userInfoDestination: "recent"),
            "recent")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "card-due-x|2026-12-15",
                userInfoDestination: "accounts"),
            "accounts")
        // userInfo 唔喺白名單就跌返去 identifier 推斷，
        // 唔俾偽造目的地帶去任意頁。
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "capture-abc-123",
                userInfoDestination: "settings"),
            "pending")
    }

    func testNotificationDestinationLegacyIdentifiers() {
        // 更新前已送達、冇 userInfo 嘅舊通知都要去得啱。
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "capture-abc-123", userInfoDestination: nil),
            "pending")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "record-success-abc-123",
                userInfoDestination: nil),
            "recent")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "anomaly-abc|123", userInfoDestination: nil),
            "recent")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "budgetAlerted-2026-12-x-100000-100",
                userInfoDestination: nil),
            "summary")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "budgetAlerted-cat-2026-12-x-y-50000-80",
                userInfoDestination: nil),
            "summary")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "card-statement-x|2026-12-10",
                userInfoDestination: nil),
            "accounts")
        // 測試通知同未知 identifier 唔跳頁。
        XCTAssertNil(
            DeepLinkPolicy.notificationDestination(
                identifier: "capture-test", userInfoDestination: nil))
        XCTAssertNil(
            DeepLinkPolicy.notificationDestination(
                identifier: "something-else", userInfoDestination: nil))
    }

    func testResolvedDestinationExplicitNoneDoesNotInfer() {
        // 失敗 toast／測試通知指定 "none"：唔跳頁，唔好因為
        // identifier 係 record-success-／capture- 就推斷跳頁。
        XCTAssertNil(NotificationHelper.resolvedDestination(
            identifier: "record-success-abc", destination: "none"))
        XCTAssertNil(NotificationHelper.resolvedDestination(
            identifier: "capture-test", destination: "none"))
        XCTAssertEqual(
            NotificationHelper.resolvedDestination(
                identifier: "record-success-abc", destination: "pending"),
            "pending")
        XCTAssertEqual(
            NotificationHelper.resolvedDestination(
                identifier: "budgetAlerted-2026-12-x-1-80",
                destination: nil),
            "summary")
    }

    func testNotificationThreadGrouping() {
        XCTAssertEqual(
            NotificationHelper.threadIdentifier(for: "capture-abc"),
            "meowneys-capture")
        XCTAssertEqual(
            NotificationHelper.threadIdentifier(for: "record-success-abc"),
            "meowneys-capture")
        XCTAssertEqual(
            NotificationHelper.threadIdentifier(
                for: "budgetAlerted-2026-12-x-1-80"),
            "meowneys-budget")
        XCTAssertEqual(
            NotificationHelper.threadIdentifier(for: "anomaly-abc"),
            "meowneys-anomaly")
        XCTAssertEqual(
            NotificationHelper.threadIdentifier(for: "card-due-x|2026-12-15"),
            "meowneys-card")
        XCTAssertEqual(
            NotificationHelper.threadIdentifier(for: "other"),
            "meowneys-general")
    }

    // MARK: - 深連結目的地／重置

    func testAccountsDestinationTab() throws {
        let url = try XCTUnwrap(URL(string: "meowneys://accounts"))
        XCTAssertEqual(DeepLinkPolicy.destination(for: url), "accounts")
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "accounts"), 3)
        XCTAssertFalse(DeepLinkPolicy.opensPendingList(for: "accounts"))
    }

    func testDeepLinkResetFlags() {
        XCTAssertTrue(DeepLinkPolicy.resetsStats(for: "summary"))
        XCTAssertTrue(DeepLinkPolicy.resetsStats(for: "categories"))
        XCTAssertFalse(DeepLinkPolicy.resetsStats(for: "pending"))
        XCTAssertFalse(DeepLinkPolicy.resetsStats(for: "recent"))
        XCTAssertTrue(DeepLinkPolicy.resetsLedger(for: "recent"))
        XCTAssertFalse(DeepLinkPolicy.resetsLedger(for: "pending"))
        XCTAssertFalse(DeepLinkPolicy.resetsLedger(for: "summary"))
    }

    // MARK: - 新鮮度（深連結／widget 記帳旗）

    func testFreshnessWindow() {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        // 啱啱寫入、15 分鐘內都新鮮。
        XCTAssertTrue(DeepLinkPolicy.isFresh(
            storedAt: now.timeIntervalSince1970, now: now))
        XCTAssertTrue(DeepLinkPolicy.isFresh(
            storedAt: now.timeIntervalSince1970 - 900, now: now))
        // 超過 15 分鐘（隔日開 app）唔跳頁／唔彈記帳。
        XCTAssertFalse(DeepLinkPolicy.isFresh(
            storedAt: now.timeIntervalSince1970 - 901, now: now))
        XCTAssertFalse(DeepLinkPolicy.isFresh(
            storedAt: now.timeIntervalSince1970 - 86_400, now: now))
        // 冇時間戳（舊版留低嘅旗）當過期。
        XCTAssertFalse(DeepLinkPolicy.isFresh(storedAt: 0, now: now))
        XCTAssertFalse(DeepLinkPolicy.isFresh(storedAt: -1, now: now))
        // 60 秒內時鐘偏差照新鮮，偏差太大當損壞唔跳。
        XCTAssertTrue(DeepLinkPolicy.isFresh(
            storedAt: now.timeIntervalSince1970 + 60, now: now))
        XCTAssertFalse(DeepLinkPolicy.isFresh(
            storedAt: now.timeIntervalSince1970 + 3600, now: now))
    }
}
