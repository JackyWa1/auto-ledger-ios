import XCTest
@testable import AutoLedgerHK

/// Overnight round83：widget／Watch fuzz5（round71 fuzz4
/// 之後第五輪，專攻 canonical 整合漏網／型別變體／
/// 身份最近匹配）。
/// - figures 原樣寫 directionRaw「收入／轉賬」去 widget
///   當支出；widget 直接寫 store exact "pending" 對唔上
///   status 變體，needsReview 預檢俾繞過。
/// - applyOptimistic exact 對原始清單，清洗後 fingerprint
///   永遠對唔上夾零寬嗰筆。
/// - 快照／排隊 JSON 一欄型別變體成筆丟棄。
/// Widget／Watch target 冇 unit test target，嗰邊改動
/// （方向／狀態正規化、flexible 解碼、最近匹配、hide
/// fail-closed、donut／compact、Watch 金額變體、context
/// 守衛）只有 parse＋本地 harness 驗證。
final class OvernightRound83WidgetWatchFuzz5Tests: XCTestCase {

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
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .pending,
        at date: Date
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: date, amountMinor: minor,
            currencyCode: "HKD", direction: direction,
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

    // MARK: - figures canonical 方向

    func testFiguresWritesCanonicalDirection() {
        let income = txn("r83-income", direction: .income,
                         status: .pending, at: reference)
        income.directionRaw = "收入"
        let transfer = txn("r83-transfer",
                           direction: .transfer,
                           status: .confirmed, at: reference)
        transfer.directionRaw = "轉賬"
        let figures = WidgetSnapshot.figures(
            transactions: [income, transfer],
            reference: reference)
        XCTAssertEqual(figures.pendingItems.first?.direction,
                       "income")
        XCTAssertEqual(figures.recentItems.first?.direction,
                       "transfer")
    }

    func testFiguresCategoryCapAndFingerprintSlot() {
        let longCategory = txn("r83-long", status: .confirmed,
                               at: reference)
        longCategory.customCategoryName =
            String(repeating: "分", count: 200)
        let hugeFingerprint = txn(
            String(repeating: "x", count: 600),
            status: .pending, at: reference)
        let normal = txn("r83-normal", status: .pending,
                         at: reference)
        let figures = WidgetSnapshot.figures(
            transactions: [longCategory, hugeFingerprint,
                           normal],
            reference: reference)
        XCTAssertEqual(figures.pendingCount, 2)
        XCTAssertEqual(figures.pendingItems.map {
            $0.fingerprint
        }, ["r83-normal"])
        XCTAssertEqual(figures.categories.first?.name.count, 60)
        XCTAssertEqual(
            figures.categories.first?.nameEn.count, 60)
        XCTAssertEqual(
            figures.recentItems.first?.category.count, 60)
    }

    // MARK: - 排隊最近匹配

    func testQueuedWidgetMatchNearest() {
        let base = reference
        let first = txn("r83-same", at: base)
        let second = txn(
            "r83-same",
            at: base.addingTimeInterval(0.6))
        // 排隊日期係第二筆嘅精確日期：以前 1 秒內兩筆
        // 回 nil 成個確認丟棄，而家揀最近嗰筆。
        let matched = WidgetSnapshot.queuedWidgetMatch(
            [first, second],
            actionDate: second.createdAt
                .timeIntervalSince1970)
        XCTAssertTrue(matched === second)
        // 距離打和但日期唔同：分唔開唔估。
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [first, second],
            actionDate: base.timeIntervalSince1970 + 0.3))
        // 冇日期舊排隊：唯一 match 先套用（不變）。
        XCTAssertTrue(WidgetSnapshot.queuedWidgetMatch(
            [first], actionDate: nil) === first)
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [first, second], actionDate: nil))
        // 損壞日期照舊拒（round55 不變）。
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [first], actionDate: -1))
    }

    func testQueuedFingerprintEquivalent() {
        XCTAssertTrue(WidgetSnapshot
            .queuedFingerprintEquivalent(" abc\u{200B} ", "abc"))
        XCTAssertTrue(WidgetSnapshot
            .queuedFingerprintEquivalent("xyz", "\u{FEFF}xyz"))
        XCTAssertFalse(WidgetSnapshot
            .queuedFingerprintEquivalent("abc", "abd"))
        XCTAssertFalse(WidgetSnapshot
            .queuedFingerprintEquivalent(" \u{200B} ", ""))
    }

    // MARK: - 排隊型別變體解碼

    func testQueuedActionFlexibleDecode() throws {
        let json = """
        [{"action":"confirm","fingerprint":12345,\
        "date":"1765771200.5"},\
        {"action":"ignore","fingerprint":"abc",\
        "date":"garbage"},\
        {"action":"confirm","fingerprint":"def"}]
        """
        let actions = try JSONDecoder().decode(
            [WidgetSnapshot.QueuedAction].self,
            from: Data(json.utf8))
        XCTAssertEqual(actions.count, 3)
        XCTAssertEqual(actions[0].fingerprint, "12345")
        XCTAssertEqual(actions[0].date, 1_765_771_200.5)
        // 垃圾日期用 -1 哨兵，唔跌返冇日期後備。
        XCTAssertEqual(actions[1].date, -1)
        XCTAssertNil(actions[2].date)
    }

    // MARK: - index／page 夾值

    func testClampedSnapshotIndex() {
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            NSNumber(value: 2), maxValue: 3), 2)
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            NSNumber(value: -5), maxValue: 3), 0)
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            NSNumber(value: 99), maxValue: 3), 3)
        // Bool／小數／字串當 0，唔好 integer(forKey:)
        // 將 true 當 1、5.9 截做 5。
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            NSNumber(value: true), maxValue: 3), 0)
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            NSNumber(value: 2.9), maxValue: 3), 0)
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            "2", maxValue: 3), 0)
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            nil, maxValue: 3), 0)
        XCTAssertEqual(WidgetSnapshot.clampedSnapshotIndex(
            NSNumber(value: 2), maxValue: 0), 0)
    }

    // MARK: - Watch ID 碰撞候選

    func testWatchCandidateFingerprints() {
        let candidates = WatchExpensePayload
            .candidateFingerprints(
                base: "watch-abc", amountMinor: 6800,
                currencyCode: "JPY")
        XCTAssertEqual(candidates.first, "watch-abc")
        XCTAssertEqual(candidates[1], "watch-abc-6800-jpy")
        // 同一筆重試砌出同一組候選，衍生筆對得返自己。
        XCTAssertEqual(candidates, WatchExpensePayload
            .candidateFingerprints(
                base: "watch-abc", amountMinor: 6800,
                currencyCode: "JPY"))
        XCTAssertNotEqual(candidates[1], WatchExpensePayload
            .candidateFingerprints(
                base: "watch-abc", amountMinor: 6900,
                currencyCode: "JPY")[1])
    }
}
