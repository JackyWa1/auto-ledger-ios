import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round140 widget／watch／notification audit 回歸：
/// - 有號總額（退款日負數）figures／pending／recent 保留
///   符號，分類「其他」係本月 residual；
/// - occurrence 編號池包垃圾桶孖生筆、needsReview
///   tie-breaker 定序、排隊 occurrence 型別變體解碼；
/// - 內部 "ledger" 深連結目的地（外部 URL 照拒）；
/// - 通知交易級身份分同毫秒孖生筆；
/// - 備份還原開 hideBalances。
/// Widget／Watch extension 嗰邊嘅 signed／occurrence
/// decode／context 驗證冇共用 code，靠 code review 同
/// 本檔 app 側語意對齊，CI 編譯先驗到 extension。
final class OvernightRound140WidgetWatchNotificationTests:
    XCTestCase {

    private var savedDisplayCurrency: Any?
    private var savedHideBalances: Any?

    override func setUp() {
        super.setUp()
        savedDisplayCurrency = UserDefaults.standard
            .object(forKey: "displayCurrency")
        UserDefaults.standard.set("HKD", forKey: "displayCurrency")
        savedHideBalances = UserDefaults.standard
            .object(forKey: "hideBalances")
    }

    override func tearDown() {
        if let savedDisplayCurrency {
            UserDefaults.standard.set(
                savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "displayCurrency")
        }
        if let savedHideBalances {
            UserDefaults.standard.set(
                savedHideBalances, forKey: "hideBalances")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "hideBalances")
        }
        super.tearDown()
    }

    private func txn(
        _ createdAt: Date, amountMinor: Int,
        status: TransactionStatus = .confirmed,
        fingerprint: String,
        merchant: String = "麥當勞",
        category: ExpenseCategory = .dining,
        needsReview: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense,
            merchant: merchant, category: category,
            fingerprint: fingerprint, needsReview: needsReview,
            source: .manual, status: status,
            accountName: "現金")
        transaction.ledgerName = FeatureStore.currentLedger
        return transaction
    }

    /// 今日正午（figures reference 用同一日，今日／今週／
    /// 今月都包到）。
    private func todayNoon() -> Date {
        Calendar.current.date(
            bySettingHour: 12, minute: 0, second: 0,
            of: Date()) ?? Date()
    }

    // MARK: - 有號總額

    func testFiguresSignedTotalsRefundDay() {
        let noon = todayNoon()
        let transactions = [
            txn(noon.addingTimeInterval(-3600),
                amountMinor: 1000, fingerprint: "r140-spend"),
            // 退款（負額支出）多過支出：總額負數，唔夾 0。
            txn(noon.addingTimeInterval(-1800),
                amountMinor: -2500, fingerprint: "r140-refund",
                merchant: "退款商戶"),
            txn(noon.addingTimeInterval(-900),
                amountMinor: -500, status: .pending,
                fingerprint: "r140-pending-refund",
                merchant: "待確認退款")
        ]
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: noon)
        XCTAssertEqual(figures.todayExpenseMinor, -1500)
        XCTAssertEqual(figures.weekExpenseMinor, -1500)
        XCTAssertEqual(figures.monthExpenseMinor, -1500)
        // 待確認／最近退款保留負號，widget 顯示同樂觀
        // 更新先扣得啱總額。
        XCTAssertEqual(figures.pendingItems.first?.minor, -500)
        XCTAssertEqual(figures.recentItems.first?.minor, -2500)
        XCTAssertEqual(figures.recentItems.first?.merchant, "退款商戶")
    }

    func testFiguresCategoryOthersIsSignedResidual() {
        let noon = todayNoon()
        func at(_ offset: Double) -> Date {
            noon.addingTimeInterval(offset)
        }
        let transactions = [
            txn(at(-5000), amountMinor: 10_000,
                fingerprint: "r140-cat-1", category: .dining),
            txn(at(-4000), amountMinor: 9_000,
                fingerprint: "r140-cat-2", category: .supermarket),
            txn(at(-3000), amountMinor: 8_000,
                fingerprint: "r140-cat-3", category: .convenience),
            txn(at(-2000), amountMinor: 5_000,
                fingerprint: "r140-cat-4", category: .transport),
            // 第 5 名淨退款：其他 = 31000 - 27000 = 4000，
            // 唔係淨加正數嘅 5000。
            txn(at(-1000), amountMinor: -1_000,
                fingerprint: "r140-cat-5", category: .shopping)
        ]
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: noon)
        XCTAssertEqual(figures.monthExpenseMinor, 31_000)
        XCTAssertEqual(figures.categories.count, 4)
        XCTAssertEqual(figures.categories.last?.name, "其他")
        XCTAssertEqual(figures.categories.last?.minor, 4_000)
        XCTAssertEqual(
            figures.categories.reduce(0) { $0 + $1.minor },
            figures.monthExpenseMinor)
    }

    // MARK: - Occurrence

    func testOccurrencePoolIncludesTrashedTwin() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let trashed = txn(base, amountMinor: 100,
                          status: .pending,
                          fingerprint: "r140-twin")
        trashed.isTrashed = true
        trashed.trashedAt = base.addingTimeInterval(60)
        let pending = txn(base, amountMinor: 200,
                          status: .pending,
                          fingerprint: "r140-twin")
        // 快照編號池包垃圾桶：待確認嗰筆係第 1 筆。
        let figures = WidgetSnapshot.figures(
            transactions: [trashed, pending],
            reference: base.addingTimeInterval(3600))
        XCTAssertEqual(figures.pendingItems.count, 1)
        XCTAssertEqual(figures.pendingItems.first?.occurrence, 1)
        // 排隊匹配同一把尺：0 揀中垃圾桶回 nil（唔估
        // 下一筆），1 揀啱待確認嗰筆。
        let epoch = base.timeIntervalSince1970
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [trashed, pending], actionDate: epoch,
            occurrence: 0))
        XCTAssertTrue(WidgetSnapshot.queuedWidgetMatch(
            [pending, trashed], actionDate: epoch,
            occurrence: 1) === pending)
    }

    func testOccurrenceOrderNeedsReviewTieBreak() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        // 除 needsReview 外完全一樣嘅孖生筆：定序唔跟
        // 輸入次序，唔使核對嗰筆永遠排先。
        let review = txn(base, amountMinor: 100,
                         status: .pending,
                         fingerprint: "r140-review-twin",
                         needsReview: true)
        let normal = txn(base, amountMinor: 100,
                         status: .pending,
                         fingerprint: "r140-review-twin",
                         needsReview: false)
        XCTAssertTrue(WidgetSnapshot.occurrenceOrder(normal, review))
        XCTAssertFalse(WidgetSnapshot.occurrenceOrder(review, normal))
        let epoch = base.timeIntervalSince1970
        XCTAssertTrue(WidgetSnapshot.queuedWidgetMatch(
            [review, normal], actionDate: epoch,
            occurrence: 0) === normal)
        XCTAssertTrue(WidgetSnapshot.queuedWidgetMatch(
            [normal, review], actionDate: epoch,
            occurrence: 1) === review)
    }

    @MainActor
    func testSavedConfirmationCannotConfirmAnotherLedgerAfterResorting() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let stamp = Date(timeIntervalSince1970: 1_790_000_000.125)
        func row(_ ledger: String) -> LedgerTransaction {
            let tx = LedgerTransaction(
                createdAt: stamp, amountMinor: 3800, currencyCode: "HKD",
                direction: .expense, merchant: "Demo", category: .dining,
                fingerprint: "widget-saved-twins", needsReview: false, source: .manual,
                status: .pending, accountName: "Cash")
            tx.ledgerName = ledger
            return tx
        }
        let a = row("Test Ledger A")
        let b = row("Test Ledger B")
        context.insert(a)
        context.insert(b)
        try context.save()
        let initial = [b, a].sorted(by: WidgetSnapshot.occurrenceOrder)
        XCTAssertTrue(initial[1] === b)
        b.status = .confirmed
        try context.save()

        let item = WidgetSnapshot.QueuedAction(
            action: "finishconfirm", fingerprint: b.fingerprint,
            date: stamp.timeIntervalSince1970, occurrence: 1, savedID: b.persistentModelID)
        let data = try JSONEncoder().encode(item)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Test Ledger"))
        var followUp = try JSONDecoder().decode(WidgetSnapshot.QueuedAction.self, from: data)
        let rendered = try XCTUnwrap(LedgerWidgetPrivacy.actionReference(b.persistentModelID))
        XCTAssertEqual(rendered, LedgerWidgetPrivacy.actionReference(followUp.savedID))
        XCTAssertNotEqual(rendered, LedgerWidgetPrivacy.actionReference(a.persistentModelID))
        let name = try XCTUnwrap(WidgetSnapshot.normalizedQueuedAction(followUp.action))
        for pool in [[a, b], [b, a]] {
            XCTAssertTrue(WidgetSnapshot.queuedTarget(pool, action: followUp, name: name) === b)
        }
        XCTAssertNil(WidgetSnapshot.queuedTarget([a], action: followUp, name: name))
        XCTAssertNil(WidgetSnapshot.queuedTarget([a, b], action: followUp, name: "confirm"))
        b.isTrashed = true
        XCTAssertNil(WidgetSnapshot.queuedTarget([a, b], action: followUp, name: name))
        b.isTrashed = false
        b.status = .pending
        XCTAssertNil(WidgetSnapshot.queuedTarget([a, b], action: followUp, name: name))
        b.status = .confirmed
        followUp.savedID = nil
        XCTAssertNil(WidgetSnapshot.queuedTarget([a, b], action: followUp, name: name))
        XCTAssertEqual(a.status, .pending)

        // A failed or unavailable widget store queues the user's original
        // request. Cleaned fingerprints alone cannot distinguish these rows.
        b.status = .pending
        b.fingerprint = "  widget-saved-twins\u{200B}"
        try context.save()
        let live = WidgetSnapshot.QueuedAction(
            action: "ignore", fingerprint: a.fingerprint, date: stamp.timeIntervalSince1970,
            occurrence: 0, pendingID: b.persistentModelID)
        let intent = try JSONDecoder().decode(
            WidgetSnapshot.QueuedAction.self, from: JSONEncoder().encode(live))
        XCTAssertTrue(WidgetSnapshot.queuedTarget([a, b], action: intent, name: "ignore") === b)
        XCTAssertNil(WidgetSnapshot.queuedTarget([a], action: intent, name: "ignore"))
        XCTAssertNil(WidgetSnapshot.queuedTarget([a, b], action: intent, name: "finishconfirm"))
        b.status = .confirmed
        XCTAssertNil(WidgetSnapshot.queuedTarget([a, b], action: intent, name: "ignore"))
    }

    @MainActor
    func testQueuedRevisionProtectsChangesBeforeSnapshotRefreshAndReplay() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let stamp = Date(timeIntervalSince1970: 1_790_000_000.125)
        let tx = LedgerTransaction(
            createdAt: stamp, amountMinor: 3800, currencyCode: "CNY",
            direction: .expense, merchant: "Test merchant with a long name", category: .dining,
            fingerprint: "widget-payment-test", needsReview: false, source: .manual,
            status: .pending, accountName: "Demo account")
        tx.hkdMinor = 4100
        tx.ledgerName = FeatureStore.currentLedger
        context.insert(tx)
        try context.save()
        let id = tx.persistentModelID
        let revision = try XCTUnwrap(tx.widgetPaymentRevision(for: id))
        let snapshot = try XCTUnwrap(WidgetSnapshot.figures(transactions: [tx]).pendingItems.first)
        XCTAssertEqual(snapshot.paymentRevision, revision)
        XCTAssertEqual(Data(base64Encoded: revision)?.count, 32)
        for name in ["confirm", "ignore", "finishconfirm"] {
            let saved = name == "finishconfirm"
            tx.status = saved ? .confirmed : .pending
            let request = WidgetSnapshot.QueuedAction(
                action: "v2." + name, fingerprint: tx.fingerprint,
                date: stamp.timeIntervalSince1970, occurrence: 0,
                pendingID: saved ? nil : id, savedID: saved ? id : nil,
                paymentRevision: revision)
            let encoded = try JSONEncoder().encode(request)
            let text = String(decoding: encoded, as: UTF8.self)
            for secret in [tx.merchant, tx.accountName] {
                XCTAssertFalse(text.contains(secret))
            }
            var queued = try JSONDecoder().decode(WidgetSnapshot.QueuedAction.self, from: encoded)
            func target() -> LedgerTransaction? {
                WidgetSnapshot.queuedTarget([tx], action: queued, name: name)
            }
            XCTAssertTrue(target() === tx)
            tx.amountMinor += 1
            XCTAssertNil(target())
            tx.amountMinor -= 1
            tx.accountName += "!"
            XCTAssertNil(target())
            tx.accountName = "Demo account"
            tx.merchant += "!"
            XCTAssertNil(target())
            tx.merchant = "Test merchant with a long name"
            tx.note += "irrelevant"
            XCTAssertTrue(target() === tx)
            queued.paymentRevision = nil
            XCTAssertNil(target())
            queued.paymentRevision = "broken"
            XCTAssertNil(target())
            queued.paymentRevision = revision
            queued.pendingID = nil
            queued.savedID = nil
            XCTAssertNil(target())
        }
    }

    func testQueuedActionsPreserveNewTapsAndRespectAReset() throws {
        let suite = "widget-replay-tests-" + UUID().uuidString
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let key = "widgetQueuedActionsJSON"
        typealias Request = WidgetSnapshot.QueuedAction
        let first = Request(action: "confirm", fingerprint: "first")
        let retry = Request(action: "ignore", fingerprint: "retry")
        let later = Request(action: "confirm", fingerprint: "next")
        let started = [first, retry]
        func encode(_ items: [Request]) throws -> String {
            String(decoding: try JSONEncoder().encode(items), as: UTF8.self)
        }
        let original = try encode(started)
        func finish() {
            WidgetSnapshot.finishQueuedWidgetActions(
                defaults: storage, original: original, decoded: started, remaining: [retry])
        }
        storage.set(try encode(started + [later]), forKey: key)
        finish()
        let text = try XCTUnwrap(storage.string(forKey: key))
        XCTAssertEqual(try JSONDecoder().decode([Request].self, from: Data(text.utf8)), [retry, later])
        let replacement = try encode([later])
        storage.set(replacement, forKey: key)
        finish()
        XCTAssertEqual(storage.string(forKey: key), replacement)
        storage.removeObject(forKey: key)
        finish()
        XCTAssertNil(storage.object(forKey: key))
    }

    func testLegacyQueueAndInvalidSavedID() throws {
        let old = Data(#"{"action":"confirm","fingerprint":"test","date":1800,"occurrence":"１"}"#.utf8)
        let item = try JSONDecoder().decode(WidgetSnapshot.QueuedAction.self, from: old)
        XCTAssertNil(item.savedID)
        XCTAssertEqual(item.occurrence, 1)
        let damaged = Data(#"{"action":"finishconfirm","fingerprint":"test","savedID":false}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(WidgetSnapshot.QueuedAction.self, from: damaged))
    }

    func testQueuedActionOccurrenceFlexibleDecode() throws {
        let json = """
        [{"action":"confirm","fingerprint":"a","date":100,"occurrence":"1"},
         {"action":"ignore","fingerprint":"b","date":100,"occurrence":2.0},
         {"action":"confirm","fingerprint":"c","date":100,"occurrence":"２"},
         {"action":"confirm","fingerprint":"d","date":100,"occurrence":-1},
         {"action":"confirm","fingerprint":"e","date":100,"occurrence":"x"},
         {"action":"confirm","fingerprint":"f","date":100}]
        """
        let actions = try JSONDecoder().decode(
            [WidgetSnapshot.QueuedAction].self,
            from: Data(json.utf8))
        XCTAssertEqual(actions.map { $0.occurrence },
                       [1, 2, 2, nil, nil, nil])
    }

    // MARK: - 深連結

    func testInternalLedgerDestinationNotExternallyReachable()
        throws {
        // 內部目的地切帳目 tab，唔開待確認、唔重置。
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "ledger"), 0)
        XCTAssertFalse(DeepLinkPolicy.opensPendingList(for: "ledger"))
        XCTAssertFalse(DeepLinkPolicy.resetsLedger(for: "ledger"))
        XCTAssertFalse(DeepLinkPolicy.resetsStats(for: "ledger"))
        // 外部 URL／通知 userInfo 射唔入 "ledger"。
        let url = try XCTUnwrap(URL(string: "meowneys://ledger"))
        XCTAssertNil(DeepLinkPolicy.destination(for: url))
        XCTAssertNil(DeepLinkPolicy.notificationDestination(
            identifier: "", userInfoDestination: "ledger"))
        XCTAssertFalse(
            DeepLinkPolicy.allowedHosts.contains("ledger"))
    }

    // MARK: - 通知身份

    func testNotificationIdentitySplitsSameMillisecondTwins() {
        let base = Date(timeIntervalSince1970: 1_797_000_000.123)
        let first = txn(base, amountMinor: 100,
                        status: .pending,
                        fingerprint: "r140-notif-twin",
                        merchant: "商戶甲")
        let second = txn(base, amountMinor: 200,
                         status: .pending,
                         fingerprint: "r140-notif-twin",
                         merchant: "商戶乙")
        XCTAssertNotEqual(
            NotificationHelper.captureNotificationIdentifier(
                transaction: first),
            NotificationHelper.captureNotificationIdentifier(
                transaction: second))
        XCTAssertNotEqual(
            NotificationHelper.anomalyIdentity(
                transaction: first),
            NotificationHelper.anomalyIdentity(
                transaction: second))
        // 同一筆重試／確認前後身份不變（狀態唔入 hash）。
        let before = NotificationHelper
            .captureNotificationIdentifier(transaction: first)
        first.status = .confirmed
        first.needsReview = true
        XCTAssertEqual(
            before,
            NotificationHelper.captureNotificationIdentifier(
                transaction: first))
        XCTAssertTrue(before.hasPrefix("capture-"))
    }

    // MARK: - Hide balances 還原

    func testBackupPreferencesApplyHideBalances() {
        UserDefaults.standard.set(false, forKey: "hideBalances")
        var preferences = BackupPreferences()
        preferences.hideBalances = true
        preferences.apply()
        XCTAssertTrue(FeatureStore.hideBalances)
        // 冇呢欄嘅舊備份唔掂現值。
        BackupPreferences().apply()
        XCTAssertTrue(FeatureStore.hideBalances)
    }
}
