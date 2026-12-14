import XCTest
@testable import AutoLedgerHK

/// Overnight round24：capture/dedup/notification/settings wiring。
/// - Widget 排隊動作以 fingerprint＋日期做身份，同 fingerprint
///   多筆唔可以確認／忽略錯另一筆；舊排隊冇日期多筆就唔估。
/// - 轉賬確認唔學商戶規則（同編輯器一致）。
/// - 擷取／異常通知身份分得開同 fingerprint 嘅新交易。
/// - 自動確認門檻顯示保留仙位；信任商戶變體去重、未知唔入。
final class OvernightRound24CaptureWiringTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_797_000_000)

    private func txn(
        _ createdAt: Date,
        fingerprint: String = "fp-same",
        status: TransactionStatus = .pending,
        trashed: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: 6800,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "麥當勞",
            category: .dining,
            fingerprint: fingerprint,
            source: .shortcut,
            status: status,
            accountName: "信用卡"
        )
        if trashed { transaction.moveToTrash() }
        return transaction
    }

    // MARK: - Widget 排隊身份

    func testQueuedMatchPicksExactDateNotOtherPending() {
        // Widget 直接確認咗 A（已 confirmed）排隊補學習；B 同
        // fingerprint 仲 pending。套用要揀 A，唔可以確認埋 B。
        let confirmedA = txn(base, status: .confirmed)
        let pendingB = txn(base.addingTimeInterval(86_400))
        let match = WidgetSnapshot.queuedWidgetMatch(
            [pendingB, confirmedA],
            actionDate: base.timeIntervalSince1970)
        XCTAssertTrue(match === confirmedA)
        XCTAssertEqual(pendingB.status, .pending)
    }

    func testQueuedMatchLegacyNoDateOnlyWhenUnique() {
        let only = txn(base)
        XCTAssertTrue(
            WidgetSnapshot.queuedWidgetMatch([only], actionDate: nil) === only)
        // 舊排隊冇日期又多筆：唔估，跳過（寧願唔套用都唔好錯筆）。
        let other = txn(base.addingTimeInterval(3600))
        XCTAssertNil(
            WidgetSnapshot.queuedWidgetMatch([only, other], actionDate: nil))
        XCTAssertNil(
            WidgetSnapshot.queuedWidgetMatch([only, other], actionDate: 0))
    }

    func testQueuedMatchIgnoresTrashedAndAmbiguousExact() {
        let trashed = txn(base, trashed: true)
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [trashed], actionDate: base.timeIntervalSince1970))
        // 同 fingerprint 同一秒兩筆：身份分唔開，唔套用。
        let first = txn(base)
        let second = txn(base)
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [first, second], actionDate: base.timeIntervalSince1970))
        // 日期對唔上任何一筆（快照過時）：唔套用。
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [first], actionDate: base.addingTimeInterval(7200).timeIntervalSince1970))
    }

    func testQueuedActionDecodesLegacyJSONWithoutDate() throws {
        let legacy = #"[{"action":"confirm","fingerprint":"fp-same"}]"#
        let actions = try JSONDecoder().decode(
            [WidgetSnapshot.QueuedAction].self,
            from: Data(legacy.utf8))
        XCTAssertEqual(actions.count, 1)
        XCTAssertNil(actions[0].date)
        let current = #"[{"action":"ignore","fingerprint":"fp-same","date":1797000000}]"#
        let decoded = try JSONDecoder().decode(
            [WidgetSnapshot.QueuedAction].self,
            from: Data(current.utf8))
        XCTAssertEqual(decoded[0].date, 1_797_000_000)
    }

    // MARK: - 確認學習守衛

    func testConfirmLearningSkipsTransferOnly() {
        XCTAssertFalse(ConfirmLearningPolicy.shouldLearn(direction: .transfer))
        XCTAssertTrue(ConfirmLearningPolicy.shouldLearn(direction: .expense))
        XCTAssertTrue(ConfirmLearningPolicy.shouldLearn(direction: .income))
    }

    // MARK: - 通知身份

    func testNotificationIdentifiersSeparateSameFingerprintRepeats() {
        let first = NotificationHelper.captureNotificationIdentifier(
            fingerprint: "fp-same", createdAt: base)
        let repeatNextDay = NotificationHelper.captureNotificationIdentifier(
            fingerprint: "fp-same",
            createdAt: base.addingTimeInterval(86_400))
        XCTAssertNotEqual(first, repeatNextDay)
        XCTAssertTrue(first.hasPrefix("capture-"))
        XCTAssertTrue(NotificationHelper.isAmountBearingIdentifier(first))
        // 同一筆（同 fingerprint 同時間）身份穩定，唔重彈。
        XCTAssertEqual(first, NotificationHelper.captureNotificationIdentifier(
            fingerprint: "fp-same", createdAt: base))

        let anomalyFirst = NotificationHelper.anomalyIdentity(
            fingerprint: "fp-same", createdAt: base)
        let anomalyRepeat = NotificationHelper.anomalyIdentity(
            fingerprint: "fp-same",
            createdAt: base.addingTimeInterval(86_400))
        XCTAssertNotEqual(anomalyFirst, anomalyRepeat)
        XCTAssertEqual(anomalyFirst, NotificationHelper.anomalyIdentity(
            fingerprint: "fp-same", createdAt: base))
    }

    // MARK: - 自動確認設定

    func testThresholdTextKeepsCents() {
        XCTAssertEqual(FeatureStore.autoConfirmThresholdText(50.5), "50.5")
        XCTAssertEqual(FeatureStore.autoConfirmThresholdText(50.55), "50.55")
        XCTAssertEqual(FeatureStore.autoConfirmThresholdText(50), "50")
        XCTAssertEqual(FeatureStore.autoConfirmThresholdText(0), "0")
        XCTAssertEqual(FeatureStore.autoConfirmThresholdText(-5), "0")
        XCTAssertEqual(FeatureStore.autoConfirmThresholdText(.infinity), "0")
    }

    func testTrustedMerchantNormalization() {
        XCTAssertEqual(
            FeatureStore.normalizedTrustedMerchant(" 港鐵 ", existing: []),
            "港鐵")
        // 大小寫／空白變體當已存在。
        XCTAssertNil(FeatureStore.normalizedTrustedMerchant(
            "mtr", existing: ["MTR"]))
        XCTAssertNil(FeatureStore.normalizedTrustedMerchant(
            " MTR ", existing: ["mtr"]))
        // 未知商戶入清單都永遠唔生效，唔俾加。
        XCTAssertNil(FeatureStore.normalizedTrustedMerchant(
            BankMessageParser.unknownMerchant, existing: []))
        XCTAssertNil(FeatureStore.normalizedTrustedMerchant(
            "   ", existing: []))
    }
}
