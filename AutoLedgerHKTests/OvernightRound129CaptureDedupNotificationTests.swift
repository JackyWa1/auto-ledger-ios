import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round129 capture/dedup/notification audit 回歸：
/// - 垃圾桶 dated 事件超過 24 小時重觸發唔復活；
/// - 冇日期捷徑跨分鐘桶重觸發用上一桶 alternate＋60 秒窗擋；
/// - merge 補 hkdMinor／轉賬目的地；
/// - widget occurrence 編號池包已確認／垃圾桶孖生筆，
///   快照編號同排隊匹配同一把尺；
/// - 通知 identifier／異常 marker 毫秒分辨同秒孖生筆，
///   marker 清單去重。
final class OvernightRound129CaptureDedupNotificationTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_797_000_000)
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        super.tearDown()
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        amountMinor: Int = 6800,
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .pending,
        fingerprint: String = UUID().uuidString,
        sender: String? = nil,
        rawMessage: String? = nil
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: .dining,
            sender: sender,
            rawMessage: rawMessage,
            fingerprint: fingerprint,
            needsReview: false,
            source: .shortcut,
            status: status,
            accountName: "信用卡")
    }

    @MainActor
    private func mergeOutcome(
        existing: LedgerTransaction,
        candidate: LedgerTransaction
    ) throws -> ImportOutcome? {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(
                isStoredInMemoryOnly: true))
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        context.insert(existing)
        try context.save()
        return TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate)
    }

    // MARK: - Fingerprint 窗：垃圾桶 dated 事件

    func testTrashedDatedEventDoesNotReviveAfterWindow() {
        let trashedAt = base.addingTimeInterval(3600)
        // 同一 dated 事件（candidate 日期＝事件日期）忽略咗
        // 30 日之後俾自動化重跑：照擋，唔復活。
        XCTAssertTrue(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: trashedAt,
            existingIsTrashed: true, candidateCreatedAt: base,
            now: base.addingTimeInterval(30 * 86_400)))
        // 真・新消費（candidate 日期同舊事件差超過 24 小時、
        // 忽略亦超過 24 小時）：照放行。
        let later = trashedAt.addingTimeInterval(25 * 3600)
        XCTAssertFalse(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: trashedAt,
            existingIsTrashed: true, candidateCreatedAt: later,
            now: later))
    }

    // MARK: - 分鐘桶邊界 alternate

    func testMinuteBoundaryAlternateFingerprintsAndWindow() {
        let normalized = TransactionImporter.shortcutSeedFields(
            amount: "HK$68", merchant: "麥當勞", card: nil,
            name: nil, app: "Mox", title: nil, subtitle: nil,
            body: nil)
        let legacyFields = [
            "HK$68", "麥當勞", "", "", "Mox", "", "", ""
        ]
        // base 係整分鐘；candidate 喺 base（新桶），第一次
        // 觸發喺 base-1（上一桶）。
        let candidateBucket = Int(base.timeIntervalSince1970 / 60)
        let alternates = TransactionImporter
            .minuteBoundaryAlternateFingerprints(
                normalizedFields: normalized,
                legacyFields: legacyFields,
                previousMinuteBucket: candidateBucket - 1)
        XCTAssertEqual(alternates.count, 2)
        XCTAssertNotEqual(alternates[0], alternates[1])

        // 上一桶嗰筆相隔 1 秒：60 秒滑動窗擋。
        let first = txn(base.addingTimeInterval(-1),
                        merchant: "麥當勞",
                        fingerprint: alternates[0])
        XCTAssertTrue(CaptureFingerprintWindow.blocksAny(
            [first], candidateCreatedAt: base, now: base,
            windowSeconds: 60))
        // 同 alternate 指紋但相隔 90 秒（真重複消費）：放行，
        // 唔好用 24 小時窗食咗。
        let older = txn(base.addingTimeInterval(-90),
                        merchant: "麥當勞",
                        fingerprint: alternates[0])
        XCTAssertFalse(CaptureFingerprintWindow.blocksAny(
            [older], candidateCreatedAt: base, now: base,
            windowSeconds: 60))
    }

    // MARK: - Merge 補欄

    @MainActor
    func testMergeFillsHkdMinorFromCandidate() throws {
        let existing = txn(
            base, merchant: BankMessageParser.unknownMerchant,
            sender: "Wallet",
            rawMessage: "Wallet USD 68.00")
        existing.currencyCode = "USD"
        existing.hkdMinor = 0
        let candidate = txn(
            base.addingTimeInterval(300), merchant: "麥當勞",
            sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S USD 68.00")
        candidate.currencyCode = "USD"
        candidate.hkdMinor = 53_040
        XCTAssertEqual(
            try mergeOutcome(existing: existing, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.merchant, "麥當勞")
        XCTAssertEqual(existing.hkdMinor, 53_040)
    }

    @MainActor
    func testMergeFillsTransferDestinationFromCandidate() throws {
        let existing = txn(
            base, merchant: BankMessageParser.unknownMerchant,
            direction: .transfer, sender: "Wallet",
            rawMessage: "Wallet transfer HKD 68.00")
        existing.destinationAccount = ""
        let candidate = txn(
            base.addingTimeInterval(300), merchant: "朋友",
            direction: .transfer, sender: "HSBC",
            rawMessage: "HSBC transfer HKD 68.00")
        candidate.destinationAccount = "朋友戶口"
        XCTAssertEqual(
            try mergeOutcome(existing: existing, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.destinationAccount, "朋友戶口")
    }

    // MARK: - Widget occurrence 池一致

    @MainActor
    func testOccurrenceCountsConfirmedTwin() {
        let confirmed = txn(
            base, merchant: "麥當勞", amountMinor: 3400,
            status: .confirmed, fingerprint: "r129-fp")
        let pending = txn(
            base, merchant: "麥當勞", amountMinor: 6800,
            status: .pending, fingerprint: "r129-fp")
        confirmed.ledgerName = FeatureStore.currentLedger
        pending.ledgerName = FeatureStore.currentLedger
        let figures = WidgetSnapshot.figures(
            transactions: [pending, confirmed],
            reference: base.addingTimeInterval(3600))
        XCTAssertEqual(figures.pendingItems.count, 1)
        // 已確認孖生筆排第 0，待確認嗰筆編號係 1——
        // 排隊匹配同一池，唔會揀中已確認嗰筆補學習。
        XCTAssertEqual(figures.pendingItems.first?.occurrence, 1)
        XCTAssertTrue(WidgetSnapshot.queuedWidgetMatch(
            [confirmed, pending],
            actionDate: base.timeIntervalSince1970,
            occurrence: 1) === pending)
        XCTAssertTrue(WidgetSnapshot.queuedWidgetMatch(
            [confirmed, pending],
            actionDate: base.timeIntervalSince1970,
            occurrence: 0) === confirmed)
    }

    @MainActor
    func testOccurrenceTrashedTwinDoesNotShift() {
        let first = txn(
            base, merchant: "麥當勞", amountMinor: 3400,
            status: .pending, fingerprint: "r129-fp2")
        let second = txn(
            base, merchant: "麥當勞", amountMinor: 6800,
            status: .pending, fingerprint: "r129-fp2")
        first.moveToTrash()
        first.ledgerName = FeatureStore.currentLedger
        second.ledgerName = FeatureStore.currentLedger
        let figures = WidgetSnapshot.figures(
            transactions: [second, first],
            reference: base.addingTimeInterval(3600))
        XCTAssertEqual(figures.pendingItems.count, 1)
        XCTAssertEqual(figures.pendingItems.first?.occurrence, 1)
        // 排隊忽略第 0 筆（已喺垃圾桶）回 nil，唔好移位
        // 揀中第 1 筆一齊掉；確認第 1 筆揀得啱。
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            [first, second],
            actionDate: base.timeIntervalSince1970,
            occurrence: 0))
        XCTAssertTrue(WidgetSnapshot.queuedWidgetMatch(
            [first, second],
            actionDate: base.timeIntervalSince1970,
            occurrence: 1) === second)
    }

    // MARK: - 通知身份／異常 marker

    func testNotificationIdentifiersSeparateSameSecondTwins() {
        let whole = NotificationHelper.captureNotificationIdentifier(
            fingerprint: "fp", createdAt: base)
        // 整秒維持舊格式，舊 marker／identifier 照對得上。
        XCTAssertEqual(whole, "capture-fp-1797000000")
        let quarter = NotificationHelper.captureNotificationIdentifier(
            fingerprint: "fp",
            createdAt: base.addingTimeInterval(0.25))
        let half = NotificationHelper.captureNotificationIdentifier(
            fingerprint: "fp",
            createdAt: base.addingTimeInterval(0.5))
        XCTAssertNotEqual(whole, quarter)
        XCTAssertNotEqual(quarter, half)
        XCTAssertNotEqual(
            NotificationHelper.anomalyIdentity(
                fingerprint: "fp", createdAt: base),
            NotificationHelper.anomalyIdentity(
                fingerprint: "fp",
                createdAt: base.addingTimeInterval(0.25)))
        XCTAssertEqual(
            RecordSuccessToast.notificationIdentifier(
                fingerprint: "fp", createdAt: base),
            "record-success-fp-1797000000")
        XCTAssertNotEqual(
            RecordSuccessToast.notificationIdentifier(
                fingerprint: "fp", createdAt: base),
            RecordSuccessToast.notificationIdentifier(
                fingerprint: "fp",
                createdAt: base.addingTimeInterval(0.25)))
    }

    func testAnomalyMarkerListDedupAndRefresh() {
        XCTAssertEqual(
            NotificationHelper.appendingAnomalyFingerprint(
                "c", to: ["a", "a", "", "b", "a"], cap: 3),
            ["b", "a", "c"])
        XCTAssertEqual(
            NotificationHelper.appendingAnomalyFingerprint(
                "a", to: ["a", "b"]),
            ["b", "a"])
        XCTAssertEqual(
            NotificationHelper.appendingAnomalyFingerprint(
                "", to: ["a", "a"]),
            ["a"])
    }
}
