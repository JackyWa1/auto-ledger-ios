import XCTest
@testable import AutoLedgerHK

/// Overnight round95：widget／Watch／notification fuzz6
/// （round83 fuzz5 之後第六輪）。
/// - 顯示貨幣 XXX 原樣回傳：app 標 XXX、widget 跌 HKD、
///   Watch context 成份拒永遠唔更新。
/// - figures 待確認頭 100 位俾淨不可見 fingerprint／
///   同身份重複行／壞日期佔位，去到 widget 先丟棄。
/// - 通知 identifier 內部 NBSP 對唔上前綴；超長／夾
///   空白 fingerprint 原樣砌入 identifier。
/// - Watch payload 貨幣型別錯靜靜當 HKD；唔合格 ID
///   每次新 UUID 防重失效；同 ID 同額第五個商戶候選
///   佔晒入唔到帳。
/// Widget target 改動（過時快照身份判定）冇 unit test
/// target，只有 parse＋本地 harness 驗證。
final class OvernightRound95WidgetWatchNotificationFuzz6Tests:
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

    private func txn(
        _ fingerprint: String, minor: Int = 6800,
        status: TransactionStatus = .pending,
        at date: Date
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: date, amountMinor: minor,
            currencyCode: "HKD", direction: .expense,
            merchant: "商戶", category: .dining,
            fingerprint: fingerprint, source: .manual,
            status: status, accountName: "現金")
        transaction.ledgerName = FeatureStore.currentLedger
        return transaction
    }

    private var reference: Date {
        Calendar.current.date(from: DateComponents(
            year: 2026, month: 12, day: 15, hour: 12)) ?? Date()
    }

    // MARK: - 顯示貨幣白名單

    func testDisplayCurrencyUnsupportedFallsBackToHKD() {
        UserDefaults.standard.set(
            "XXX", forKey: "displayCurrency")
        XCTAssertEqual(FeatureStore.displayCurrency, "HKD")
        FeatureStore.displayCurrency = "XXX"
        XCTAssertEqual(FeatureStore.displayCurrency, "HKD")
        XCTAssertEqual(
            UserDefaults.standard.string(
                forKey: "displayCurrency"), "HKD")
        // 支援貨幣照舊保留。
        FeatureStore.displayCurrency = "JPY"
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
        FeatureStore.displayCurrency = " jpy "
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
    }

    // MARK: - figures 待確認佔位／總額

    func testFiguresPendingSlotsSkipInvisibleDuplicateBadDate() {
        let badDate = txn(
            "r95-bad-date",
            at: Date(timeIntervalSince1970: -2_208_988_801))
        let invisible = txn(
            "\u{200B}\u{FEFF} ",
            at: reference.addingTimeInterval(-10))
        let first = txn("r95-dup", at: reference)
        // 同身份（清洗後 fingerprint＋四捨五入秒）重複行。
        let duplicate = txn(
            " r95-dup\u{200B}",
            at: reference.addingTimeInterval(0.4))
        let normal = txn(
            "r95-normal",
            at: reference.addingTimeInterval(60))
        let figures = WidgetSnapshot.figures(
            transactions: [badDate, invisible, first,
                           duplicate, normal],
            reference: reference)
        XCTAssertEqual(figures.pendingCount, 5)
        XCTAssertEqual(
            figures.pendingItems.map { $0.fingerprint },
            ["r95-dup", "r95-normal"])
        XCTAssertNil(WidgetSnapshot.pendingSnapshotIdentity(
            fingerprint: "\u{200B}", date: 1_700_000_000))
        XCTAssertNil(WidgetSnapshot.pendingSnapshotIdentity(
            fingerprint: "ok", date: .nan))
        XCTAssertNotNil(WidgetSnapshot.pendingSnapshotIdentity(
            fingerprint: "ok", date: 1_700_000_000))
    }

    func testSnapshotTotalMinorDoubleAccumulation() {
        // 大量封頂額加一筆同額退款：Double 累計唔受
        // 次序影響，唔飽和做 Int.max（同統計頁一致）。
        let cap = 100_000_000_000_000.0
        var total = 0.0
        for _ in 0..<92_234 { total += cap }
        total -= cap
        XCTAssertLessThan(
            WidgetSnapshot.snapshotTotalMinor(total), Int.max)
        XCTAssertEqual(
            WidgetSnapshot.snapshotTotalMinor(6800.0), 6800)
        XCTAssertEqual(
            WidgetSnapshot.snapshotTotalMinor(-6800.0), -6800)
    }

    // MARK: - 通知 token／identifier

    func testNormalizedTokenStripsInternalWhitespace() {
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "capture\u{00A0}-abc",
                userInfoDestination: nil), "pending")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "budgetAlerted\u{2009}-x",
                userInfoDestination: nil), "summary")
        XCTAssertEqual(
            DeepLinkPolicy.notificationDestination(
                identifier: "whatever",
                userInfoDestination: "pend\u{00A0}ing"),
            "pending")
        // 測試通知夾 NBSP 都唔可以繞過唔跳頁。
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "capture\u{00A0}-test",
            userInfoDestination: "pending"))
        XCTAssertTrue(NotificationHelper
            .isAmountBearingIdentifier("anomaly\u{00A0}-x"))
        XCTAssertEqual(
            DeepLinkPolicy.tabIndex(for: "summ\u{2009}ary"), 1)
    }

    func testNotificationIdentifierComponent() {
        let date = reference
        // 正常 fingerprint identifier 不變。
        XCTAssertEqual(
            NotificationHelper.captureNotificationIdentifier(
                fingerprint: "abc-123", createdAt: date),
            "capture-abc-123-"
                + String(NotificationHelper
                    .clampedEpochSeconds(date)))
        let long = String(repeating: "x", count: 500)
        let first = NotificationHelper
            .captureNotificationIdentifier(
                fingerprint: long, createdAt: date)
        XCTAssertEqual(first, NotificationHelper
            .captureNotificationIdentifier(
                fingerprint: long, createdAt: date))
        XCTAssertLessThan(first.count, 80)
        XCTAssertNotEqual(first, NotificationHelper
            .captureNotificationIdentifier(
                fingerprint: long + "y", createdAt: date))
        // Round120：`unsafe` 係 Xcode 27 Swift 關鍵字，改名。
        let unsafeFingerprint = "a b\nc\u{202E}d"
        XCTAssertEqual(
            NotificationHelper.identifierComponent(
                fingerprint: unsafeFingerprint),
            NotificationHelper.identifierComponent(
                fingerprint: unsafeFingerprint))
        XCTAssertFalse(NotificationHelper
            .identifierComponent(fingerprint: unsafeFingerprint)
            .contains(" "))
        XCTAssertEqual(
            NotificationHelper.anomalyIdentity(
                fingerprint: long, createdAt: date),
            NotificationHelper.identifierComponent(
                fingerprint: long) + "|"
                + String(NotificationHelper
                    .clampedEpochSeconds(date)))
    }

    func testDeepLinkDestinationVariants() {
        XCTAssertEqual(
            DeepLinkPolicy.destination(
                for: URL(string: "meowneys://pend%69ng")!),
            "pending")
        XCTAssertNil(DeepLinkPolicy.destination(
            for: URL(string: "meowneys://pending.")!))
        XCTAssertNil(DeepLinkPolicy.destination(
            for: URL(string: "meowneys://pending?x=1")!))
        XCTAssertNil(DeepLinkPolicy.destination(
            for: URL(string: "meowneys:///pending")!))
    }

    // MARK: - Watch payload

    func testWatchPayloadCurrencyWrongTypeRejected() {
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchCurrency": 123,
            "watchExpenseID": "r95-1"
        ]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchCurrency": true,
            "watchExpenseID": "r95-1"
        ]))
        // 缺欄（舊版）照舊當 HKD。
        XCTAssertEqual(WatchExpensePayload.parse([
            "watchExpenseMinor": 5000
        ])?.currencyCode, "HKD")
    }

    func testWatchPayloadInvalidIDDeterministic() {
        let longID = String(repeating: "a", count: 65)
        let first = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchExpenseID": longID
        ])
        let retry = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchExpenseID": longID
        ])
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.fingerprint, retry?.fingerprint)
        XCTAssertNotEqual(
            first?.fingerprint, "watch-" + longID)
        // 型別唔啱嘅 ID 一樣 deterministic，唔入兩筆。
        let numericFirst = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchExpenseID": 12345
        ])
        let numericRetry = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000,
            "watchExpenseID": 12345
        ])
        XCTAssertEqual(
            numericFirst?.fingerprint,
            numericRetry?.fingerprint)
        // 真係冇 ID 先每次新 UUID，唔同筆唔互相食。
        let legacyA = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000
        ])
        let legacyB = WatchExpensePayload.parse([
            "watchExpenseMinor": 5000
        ])
        XCTAssertNotEqual(
            legacyA?.fingerprint, legacyB?.fingerprint)
    }

    func testWatchCandidateFingerprintsMerchantDerived() {
        let base = WatchExpensePayload.candidateFingerprints(
            base: "watch-abc", amountMinor: 6800,
            currencyCode: "HKD")
        let merchantA = WatchExpensePayload
            .candidateFingerprints(
                base: "watch-abc", amountMinor: 6800,
                currencyCode: "HKD", merchant: "麥當勞")
        // 舊候選次序不變，後面先加商戶衍生。
        XCTAssertEqual(Array(merchantA.prefix(4)), base)
        XCTAssertGreaterThan(merchantA.count, 4)
        XCTAssertEqual(merchantA, WatchExpensePayload
            .candidateFingerprints(
                base: "watch-abc", amountMinor: 6800,
                currencyCode: "HKD", merchant: "麥當勞"))
        // 簡繁同一商戶身份砌同一組候選。
        XCTAssertEqual(merchantA, WatchExpensePayload
            .candidateFingerprints(
                base: "watch-abc", amountMinor: 6800,
                currencyCode: "HKD", merchant: "麦当劳"))
        // 唔同商戶衍生候選唔同，第五個商戶都有位入。
        let merchantB = WatchExpensePayload
            .candidateFingerprints(
                base: "watch-abc", amountMinor: 6800,
                currencyCode: "HKD", merchant: "大家樂")
        XCTAssertNotEqual(merchantA[4], merchantB[4])
    }
}
