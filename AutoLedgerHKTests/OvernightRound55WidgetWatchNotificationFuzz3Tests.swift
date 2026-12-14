import XCTest
import UserNotifications
@testable import AutoLedgerHK

/// Overnight round55：widget／Watch／通知 fuzz3
/// （round43 fuzz2 之後第三輪，專攻變體寫法／型別邊界／
/// 損壞清單）。
/// - 目的地／identifier 變體（padded／全形／大小寫）以前
///   繞過 "none" 哨兵同 capture-test 唔跳頁約定。
/// - Watch payload Double 68.0／Float／Decimal 以前
///   `as? Int` 成功 cast 入帳（round43 以為 cast 唔到）。
/// - 極端交易日期 `Int(timeIntervalSince1970)` overflow
///   crash 擷取通知。
/// - 排隊動作日期 NaN／負數以前跌返唯一 match 後備照套用。
/// Widget／Watch target 冇 unit test target，嗰邊改動
/// （容錯解碼、快照清洗、stale needsReview 預檢、金額
/// 解析變體、context 型別清洗）只有 parse＋本地鏡像驗證。
final class OvernightRound55WidgetWatchNotificationFuzz3Tests: XCTestCase {

    // MARK: - 目的地／identifier 變體

    func testDestinationVariantsNormalize() {
        XCTAssertEqual(DeepLinkPolicy.notificationDestination(
            identifier: "capture-abc-123",
            userInfoDestination: " Pending "), "pending")
        XCTAssertEqual(DeepLinkPolicy.notificationDestination(
            identifier: "budgetAlerted-2026-12-x-100",
            userInfoDestination: "ＳＵＭＭＡＲＹ"), "summary")
        // 哨兵變體唔可以繞過「唔跳」跌返推斷。
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "capture-abc-123",
            userInfoDestination: " none "))
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "record-success-abc",
            userInfoDestination: "ＮＯＮＥ"))
        // capture-test 變體永遠唔跳。
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: " capture-test ",
            userInfoDestination: "pending"))
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "CAPTURE-TEST",
            userInfoDestination: nil))
        // identifier 前綴變體照推斷。
        XCTAssertEqual(DeepLinkPolicy.notificationDestination(
            identifier: "Capture-abc-123",
            userInfoDestination: nil), "pending")
        XCTAssertEqual(DeepLinkPolicy.notificationDestination(
            identifier: "CARD-DUE-x|2026-12-15",
            userInfoDestination: nil), "accounts")
    }

    func testResolvedDestinationAndIdentifierHelpersNormalize() {
        XCTAssertEqual(NotificationHelper.resolvedDestination(
            identifier: "capture-abc", destination: " Recent "),
            "recent")
        XCTAssertNil(NotificationHelper.resolvedDestination(
            identifier: "capture-abc", destination: " none "))
        XCTAssertTrue(NotificationHelper.isAmountBearingIdentifier(
            "Capture-abc-123"))
        XCTAssertTrue(NotificationHelper.isAmountBearingIdentifier(
            " BUDGETALERTED-2026-12-x-80"))
        XCTAssertFalse(NotificationHelper.isAmountBearingIdentifier(
            "card-due-x"))
        XCTAssertTrue(NotificationHelper.isCardReminderIdentifier(
            "Card-Statement-x"))
        XCTAssertEqual(NotificationHelper.threadIdentifier(
            for: "ANOMALY-abc"), "meowneys-anomaly")
        XCTAssertEqual(NotificationHelper.threadIdentifier(
            for: " capture-abc"), "meowneys-capture")
    }

    // MARK: - 通知顯示名清洗

    func testSanitizedDisplayName() {
        XCTAssertNil(NotificationHelper.sanitizedDisplayName(
            "\u{200B}\u{FEFF}"))
        XCTAssertNil(NotificationHelper.sanitizedDisplayName("  \n "))
        // 換行摺做空格，唔俾偽造多一行假金額。
        XCTAssertEqual(NotificationHelper.sanitizedDisplayName(
            "麥當勞\n支出 HK$0"), "麥當勞 支出 HK$0")
        // 雙向控制剝走，實質內容保留。
        XCTAssertEqual(NotificationHelper.sanitizedDisplayName(
            "\u{202E}abc\u{202C}"), "abc")
        // emoji ZWJ 序列唔拆散。
        XCTAssertEqual(NotificationHelper.sanitizedDisplayName(
            "👨‍👩‍👧 餐廳"), "👨‍👩‍👧 餐廳")
        // 淨不可見商戶用 fallback，唔出睇唔到名。
        XCTAssertFalse(NotificationHelper.displayMerchant(
            "\u{200B}").isEmpty)
        XCTAssertNotEqual(NotificationHelper.displayMerchant(
            "\u{200B}"), "\u{200B}")
    }

    // MARK: - 極端日期唔 crash

    func testClampedEpochSeconds() {
        XCTAssertEqual(NotificationHelper.clampedEpochSeconds(
            Date(timeIntervalSince1970: 1_797_000_000)),
            1_797_000_000)
        XCTAssertEqual(NotificationHelper.clampedEpochSeconds(
            Date(timeIntervalSince1970: 1e19)), Int.max)
        XCTAssertEqual(NotificationHelper.clampedEpochSeconds(
            Date(timeIntervalSince1970: -1e19)), Int.min)
        XCTAssertEqual(NotificationHelper.clampedEpochSeconds(
            Date(timeIntervalSince1970: .nan)), 0)
        // identifier 砌得出，唔 crash。
        XCTAssertTrue(NotificationHelper.captureNotificationIdentifier(
            fingerprint: "abc",
            createdAt: Date(timeIntervalSince1970: 1e19))
            .hasPrefix("capture-abc-"))
        XCTAssertTrue(NotificationHelper.anomalyIdentity(
            fingerprint: "abc",
            createdAt: Date(timeIntervalSince1970: -1e19))
            .hasPrefix("abc|"))
    }

    // MARK: - 前景呈現政策

    func testForegroundPresentationOptions() {
        XCTAssertEqual(NotificationHelper.foregroundPresentationOptions(
            notificationsEnabled: true, status: .authorized),
            [.banner, .list, .sound])
        // 總開關關閉：只入列表，唔彈唔響。
        XCTAssertEqual(NotificationHelper.foregroundPresentationOptions(
            notificationsEnabled: false, status: .authorized),
            [.list])
        // provisional 靜默授權唔俾 banner＋sound 繞過。
        XCTAssertEqual(NotificationHelper.foregroundPresentationOptions(
            notificationsEnabled: true, status: .provisional),
            [.list])
    }

    // MARK: - Watch payload 型別／變體

    func testWatchPayloadRejectsFloatingAmounts() {
        // 實測 Double 整數值／Float／Decimal 嘅 as? Int
        // 都成功 cast，以前照入帳。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": NSNumber(value: 68.0),
            "watchExpenseID": "r55-d"]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": NSNumber(value: Float(68)),
            "watchExpenseID": "r55-f"]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": NSDecimalNumber(string: "68"),
            "watchExpenseID": "r55-dec"]))
        // 整數型別照收。
        XCTAssertEqual(WatchExpensePayload.parse([
            "watchExpenseMinor": NSNumber(value: Int32(6800)),
            "watchExpenseID": "r55-i32"])?.amountMinor, 6800)
    }

    func testWatchPayloadVariants() {
        // 全形貨幣唔好跌做 HKD。
        XCTAssertEqual(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "ＪＰＹ",
            "watchExpenseID": "r55-jpy"])?.currencyCode, "JPY")
        XCTAssertEqual(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "JP\u{200B}Y",
            "watchExpenseID": "r55-jpy2"])?.currencyCode, "JPY")
        // 淨不可見商戶用返 Apple Watch。
        XCTAssertEqual(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchMerchant": "\u{200B}\u{FEFF}",
            "watchExpenseID": "r55-m"])?.merchant, "Apple Watch")
        // ID 夾零寬／全形：同一 ID 每次同一 fingerprint，
        // 防重唔失效。
        let a = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchExpenseID": "ｒ55\u{200B}-id"])
        let b = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchExpenseID": "r55-id"])
        XCTAssertEqual(a?.fingerprint, "watch-r55-id")
        XCTAssertEqual(a?.fingerprint, b?.fingerprint)
    }

    // MARK: - 排隊動作

    @MainActor
    func testQueuedWidgetMatchRejectsCorruptActionDate() {
        let tx = LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_797_000_000),
            amountMinor: 6800, currencyCode: "HKD",
            direction: .expense, merchant: "麥當勞",
            category: .dining, fingerprint: "r55-fp",
            source: .shortcut, status: .pending)
        // 冇日期（舊版排隊）唯一 match 後備照舊。
        XCTAssertNotNil(WidgetSnapshot.queuedWidgetMatch(
            [tx], actionDate: nil))
        XCTAssertNotNil(WidgetSnapshot.queuedWidgetMatch(
            [tx], actionDate: 1_797_000_000))
        // 日期存在但損壞：唔估、唔套用。
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [tx], actionDate: .nan))
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [tx], actionDate: -123))
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [tx], actionDate: 0))
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [tx], actionDate: .infinity))
    }

    func testNormalizedQueuedAction() {
        XCTAssertEqual(WidgetSnapshot.normalizedQueuedAction(
            "Confirm"), "confirm")
        XCTAssertEqual(WidgetSnapshot.normalizedQueuedAction(
            " ignore "), "ignore")
        XCTAssertEqual(WidgetSnapshot.normalizedQueuedAction(
            "ＣＯＮＦＩＲＭ"), "confirm")
        XCTAssertNil(WidgetSnapshot.normalizedQueuedAction("delete"))
        XCTAssertNil(WidgetSnapshot.normalizedQueuedAction(""))
    }

    func testFailableDecodableSkipsCorruptElements() throws {
        struct Item: Decodable { var date: Double; var name: String }
        let json = """
        [{"date":1e400,"name":"bad"},{"date":5,"name":"ok"},\
        {"date":"x","name":"bad2"},{"date":6,"name":"ok2"}]
        """
        let decoded = try JSONDecoder().decode(
            [WidgetSnapshot.FailableDecodable<Item>].self,
            from: Data(json.utf8))
        XCTAssertEqual(decoded.compactMap { $0.value?.name },
                       ["ok", "ok2"])
    }
}
