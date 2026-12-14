import XCTest
@testable import AutoLedgerHK

/// Overnight round43：widget／Watch／通知／深連結 fuzz 2
/// （round31 之後第二輪）。
/// - 通知目的地哨兵值 "none" 以前跌返去 identifier 推斷
///   跳頁，同 resolvedDestination 約定打架；測試通知
///   userInfo 誤寫目的地都照跳。
/// - 授權已知狀態以前係 process 內 static，背景 App
///   Intent 全新 process 歸零，預算／異常去重 marker
///   照消耗；改做 UserDefaults 持久化。
/// - Watch payload 金額傳 Bool（plist NSNumber bool）
///   以前 `as? Int` cast 做 1，入到一仙支出。
/// Widget／Watch target 冇 unit test target，嗰邊改動
/// （page delta 溢出、快照夾值、Watch 傳送 timeout、
/// 損壞 context 唔洗快照、金額長度上限）只有靜態檢查
/// ＋本地鏡像驗證，真機／CI 先驗到。
final class OvernightRound43WidgetWatchNotificationFuzzTests: XCTestCase {

    // MARK: - 通知目的地哨兵值

    func testExplicitNoneUserInfoDoesNotInferDestination() {
        // 明確 "none" = 唔跳頁，唔好因為 identifier 係
        // capture-／record-success- 就推斷跳去待確認／最近。
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "capture-abc-123",
            userInfoDestination: "none"))
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "record-success-abc-123",
            userInfoDestination: "none"))
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "card-due-x|2026-12-15",
            userInfoDestination: "none"))
    }

    func testCaptureTestNeverRoutes() {
        // 測試通知永遠唔跳頁，就算 userInfo 誤寫目的地。
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "capture-test",
            userInfoDestination: "pending"))
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "capture-test",
            userInfoDestination: nil))
        // 真擷取通知唔受影響。
        XCTAssertEqual(DeepLinkPolicy.notificationDestination(
            identifier: "capture-abc-123",
            userInfoDestination: "pending"), "pending")
    }

    // MARK: - 深連結 URL fuzz

    func testDeepLinkURLFuzz() throws {
        let accepted: [(String, String)] = [
            ("meowneys://summary", "summary"),
            ("meowneys://pending", "pending"),
            ("meowneys://categories", "categories"),
            ("meowneys://recent", "recent"),
            ("meowneys://accounts", "accounts"),
            ("meowneys://pending/", "pending"),
            // scheme／host 大小寫唔敏感（URL 規範）。
            ("MEOWNEYS://PENDING", "pending"),
        ]
        for (raw, expected) in accepted {
            let url = try XCTUnwrap(URL(string: raw), raw)
            XCTAssertEqual(DeepLinkPolicy.destination(for: url),
                           expected, raw)
        }
        let rejected = [
            "meowneys://settings",          // 唔喺白名單
            "meowneys://pending.",          // host 尾點唔係同一 host
            "meowneys://pending.evil.com",  // 子域名夾帶
            "meowneys://pending?x=1",       // query 夾帶
            "meowneys://pending#frag",      // fragment 夾帶
            "meowneys://user@pending",      // userinfo
            "meowneys://user:pass@pending", // userinfo＋密碼
            "meowneys://pending:443",       // port
            "meowneys://pending/extra",     // path
            "meowneys:pending",             // 冇 host
            "meowneys:///pending",          // 空 host＋path
            "https://pending",              // 錯 scheme
            "meowneys://",                  // 空
        ]
        for raw in rejected {
            if let url = URL(string: raw) {
                XCTAssertNil(DeepLinkPolicy.destination(for: url), raw)
            }
        }
    }

    func testFreshnessRejectsNonFiniteTimestamps() {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertFalse(DeepLinkPolicy.isFresh(
            storedAt: .nan, now: now))
        XCTAssertFalse(DeepLinkPolicy.isFresh(
            storedAt: .infinity, now: now))
        XCTAssertFalse(DeepLinkPolicy.isFresh(
            storedAt: -.infinity, now: now))
    }

    // MARK: - 授權已知狀態持久化

    func testAuthorizationKnownStatePersistsInDefaults() {
        let deniedKey = "notificationAuthorizationDeniedKnown"
        let unavailableKey =
            "notificationAuthorizationUnavailableKnown"
        let savedDenied = UserDefaults.standard.object(forKey: deniedKey)
        let savedUnavailable =
            UserDefaults.standard.object(forKey: unavailableKey)
        defer {
            if let savedDenied {
                UserDefaults.standard.set(savedDenied, forKey: deniedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: deniedKey)
            }
            if let savedUnavailable {
                UserDefaults.standard.set(
                    savedUnavailable, forKey: unavailableKey)
            } else {
                UserDefaults.standard.removeObject(forKey: unavailableKey)
            }
        }
        // 寫入要落到 defaults，背景 process（全新 static）
        // 先讀得返，唔消耗去重 marker。
        NotificationHelper.lastKnownAuthorizationDenied = true
        NotificationHelper.lastKnownAuthorizationUnavailable = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: deniedKey))
        XCTAssertTrue(UserDefaults.standard.bool(forKey: unavailableKey))
        XCTAssertTrue(NotificationHelper.lastKnownAuthorizationDenied)
        XCTAssertTrue(
            NotificationHelper.lastKnownAuthorizationUnavailable)
        // 授權批咗寫返 false 一樣要持久化。
        NotificationHelper.lastKnownAuthorizationDenied = false
        NotificationHelper.lastKnownAuthorizationUnavailable = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: deniedKey))
        XCTAssertFalse(UserDefaults.standard.bool(forKey: unavailableKey))
    }

    // MARK: - Watch payload 型別 fuzz

    func testWatchPayloadRejectsNonIntegerAmounts() {
        // Bool 到 phone 係 NSNumber(bool)，以前 cast 做 1。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": NSNumber(value: true),
            "watchCurrency": "HKD",
            "watchExpenseID": "r43-bool",
        ]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": true,
            "watchCurrency": "HKD",
            "watchExpenseID": "r43-bool2",
        ]))
        // Double（整數值都唔收，Watch 傳嘅係 Int）／
        // String／0／負數／超上限一律拒。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 68.0, "watchExpenseID": "r43-d1"]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 68.5, "watchExpenseID": "r43-d2"]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": "6800", "watchExpenseID": "r43-s"]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 0, "watchExpenseID": "r43-zero"]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": -6800, "watchExpenseID": "r43-neg"]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": WatchExpensePayload.maxAmountMinor + 1,
            "watchExpenseID": "r43-big"]))
        // 正常 Int 照收，貨幣正規化。
        let ok = WatchExpensePayload.parse([
            "watchExpenseMinor": 6800,
            "watchCurrency": " jpy ",
            "watchMerchant": " Apple Watch ",
            "watchExpenseID": "r43-ok",
        ])
        XCTAssertEqual(ok?.amountMinor, 6800)
        XCTAssertEqual(ok?.currencyCode, "JPY")
        XCTAssertEqual(ok?.fingerprint, "watch-r43-ok")
    }
}
