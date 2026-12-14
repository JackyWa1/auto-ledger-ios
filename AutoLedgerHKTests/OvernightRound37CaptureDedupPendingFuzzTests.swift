import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round37 capture/dedup/pending fuzz2（v4.1.137，本地未 push）：
/// - merge 揀最近嗰筆，唔揀 fetch 次序第一筆。
/// - 兩邊未知／非真商戶，淨係 sender 唔同唔合併；同卡／錢包證據先合。
/// - candidate 自動確認唔可以繞過 existing「請核對」。
/// - 商戶相似：簡繁同一商戶認得；短 ASCII 巧合包含唔認。
/// - CaptureSaveGuard 記全部簽名（A-B-A 擋得住），簽名正規化。
/// - 學習／信任商戶身份簡繁全形互通，舊 key 照查。
/// - PendingQueue.canConfirm 守衛。
final class OvernightRound37CaptureDedupPendingFuzzTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_797_000_000)
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedLearned: [String: String] = [:]
    private var savedTrusted: [String]?
    private var savedThreshold: Double = 0

    override func setUp() {
        super.setUp()
        savedLearned = FeatureStore.learnedMap
        savedTrusted = UserDefaults.standard.stringArray(forKey: "trustedMerchants")
        savedThreshold = FeatureStore.autoConfirmThresholdHKD
        FeatureStore.learnedMap = [:]
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 0
    }

    override func tearDown() {
        FeatureStore.learnedMap = savedLearned
        if let savedTrusted = savedTrusted {
            FeatureStore.trustedMerchants = savedTrusted
        } else {
            UserDefaults.standard.removeObject(forKey: "trustedMerchants")
        }
        FeatureStore.autoConfirmThresholdHKD = savedThreshold
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        super.tearDown()
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        amountMinor: Int = 6800,
        status: TransactionStatus = .pending,
        fingerprint: String = UUID().uuidString,
        sender: String? = nil,
        cardLast4: String? = nil,
        rawMessage: String? = nil,
        needsReview: Bool = false
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
            category: .dining,
            cardLast4: cardLast4,
            sender: sender,
            rawMessage: rawMessage,
            fingerprint: fingerprint,
            needsReview: needsReview,
            source: .shortcut,
            status: status,
            accountName: "信用卡"
        )
    }

    @MainActor
    private func mergeOutcome(
        existing: [LedgerTransaction],
        candidate: LedgerTransaction
    ) throws -> ImportOutcome? {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        for transaction in existing { context.insert(transaction) }
        try context.save()
        return TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate)
    }

    // MARK: - Merge 揀最近嗰筆

    @MainActor
    func testMergePicksNearestExistingNotNewest() throws {
        // 10:00 待確認、10:29 已確認，10:02 重複通知係 10:00 嗰筆嘅。
        let near = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let far = txn(base.addingTimeInterval(29 * 60), merchant: "麥當勞",
            status: .confirmed, sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(2 * 60), merchant: "麥當勞",
            sender: "HSBC", rawMessage: "HSBC 麥當勞 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [near, far], candidate: candidate),
            .duplicate)
        XCTAssertTrue(near.note.contains("已合併重複通知"))
        XCTAssertFalse(far.note.contains("已合併重複通知"))
    }

    // MARK: - 未知＋未知收緊

    @MainActor
    func testUnknownUnknownDifferentSendersDoesNotMerge() throws {
        // 支付寶未知消費對微信未知消費同金額：兩筆真消費，唔食。
        let existing = txn(base, merchant: BankMessageParser.unknownMerchant,
            sender: "AlipayHK", rawMessage: "AlipayHK 消費 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: BankMessageParser.unknownMerchant,
            sender: "WeChat", rawMessage: "WeChat 消費 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    @MainActor
    func testUnknownUnknownWalletEvidenceStillMerges() throws {
        // Wallet 點卡未知＋銀行通知未知：經典同一筆雙通知，照合。
        let existing = txn(base, merchant: BankMessageParser.unknownMerchant,
            sender: "Wallet", rawMessage: "Wallet 消費 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: BankMessageParser.unknownMerchant,
            sender: "HSBC", rawMessage: "HSBC 消費 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [existing], candidate: candidate),
            .duplicate)
    }

    @MainActor
    func testUnknownUnknownSameCardStillMerges() throws {
        let existing = txn(base, merchant: BankMessageParser.unknownMerchant,
            sender: "AlipayHK", cardLast4: "1234",
            rawMessage: "AlipayHK 消費 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: BankMessageParser.unknownMerchant,
            sender: "HSBC", cardLast4: "1234",
            rawMessage: "HSBC 消費 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [existing], candidate: candidate),
            .duplicate)
    }

    // MARK: - needsReview 唔俾合併繞過

    @MainActor
    func testAutoConfirmedCandidateDoesNotConfirmFlaggedExisting() throws {
        // existing 標咗請核對（例如金額欄位唔一致），candidate
        // 信任商戶自動確認：合併可以，但 existing 要留待確認。
        let existing = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00", needsReview: true)
        let candidate = txn(base.addingTimeInterval(5 * 60), merchant: "麥當勞",
            status: .confirmed, sender: "HSBC",
            rawMessage: "HSBC 麥當勞 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [existing], candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.status, .pending)
    }

    func testMergeConfirmPolicy() {
        XCTAssertTrue(MergeConfirmPolicy.canInheritConfirmed(
            existingNeedsReview: false, candidateStatus: .confirmed,
            candidateNeedsReview: false))
        XCTAssertFalse(MergeConfirmPolicy.canInheritConfirmed(
            existingNeedsReview: true, candidateStatus: .confirmed,
            candidateNeedsReview: false))
        XCTAssertFalse(MergeConfirmPolicy.canInheritConfirmed(
            existingNeedsReview: false, candidateStatus: .confirmed,
            candidateNeedsReview: true))
        XCTAssertFalse(MergeConfirmPolicy.canInheritConfirmed(
            existingNeedsReview: false, candidateStatus: .pending,
            candidateNeedsReview: false))
    }

    // MARK: - 商戶相似 fuzz

    func testMerchantsSimilarSimplifiedTraditional() {
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("麦当劳", "麥當勞"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("现金", "現金"))
        XCTAssertEqual(
            DuplicateDetector.normalizedMerchant("ＭＴＲ"),
            DuplicateDetector.normalizedMerchant("MTR"))
    }

    func testMerchantsSimilarShortASCIICoincidence() {
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("HK", "HKTVMALL"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("ON", "AMAZON"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("GO", "GOGOVAN"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("MART", "SMARTONE"))
        // 真包含照認：OK便利店、中文包含、alias。
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("OK", "OK便利店"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("茶餐廳", "冰室茶餐廳有限公司"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("MTR", "MTR CORPORATION"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("麥當勞", "MCDONALD'S HK"))
    }

    // MARK: - CaptureSaveGuard

    func testCaptureSaveGuardRemembersAllSignatures() {
        var guardState = CaptureSaveGuard()
        let first = CaptureSaveGuard.signature(
            merchant: "麥當勞", amountMinor: 6800, currencyCode: "HKD",
            date: base, direction: .expense)
        let second = CaptureSaveGuard.signature(
            merchant: "百佳", amountMinor: 8800, currencyCode: "HKD",
            date: base, direction: .expense)
        guardState.markSaved(first)
        guardState.markSaved(second)
        // A-B-A：入完 B 之後 A 仍然擋得住。
        XCTAssertTrue(guardState.alreadySaved(first))
        XCTAssertTrue(guardState.alreadySaved(second))
        guardState.reset()
        XCTAssertFalse(guardState.alreadySaved(first))
    }

    func testCaptureSaveGuardSignatureNormalization() {
        let traditional = CaptureSaveGuard.signature(
            merchant: "麥當勞", amountMinor: 6800, currencyCode: "hkd",
            date: base, direction: .expense)
        let simplified = CaptureSaveGuard.signature(
            merchant: " 麦当劳 ", amountMinor: 6800, currencyCode: "HKD",
            date: base, direction: .expense)
        XCTAssertEqual(traditional, simplified)
    }

    // MARK: - 學習／信任身份

    func testLearnedMerchantSimplifiedTraditionalInterop() {
        FeatureStore.learn(merchant: "麦当劳", categoryRaw: "餐飲", accountName: "八達通")
        XCTAssertEqual(FeatureStore.learned(for: "麥當勞")?.categoryRaw, "餐飲")
        XCTAssertEqual(FeatureStore.learned(for: "麥當勞")?.accountName, "八達通")
        // 舊版小寫／全形 key 照查到。
        FeatureStore.learnedMap = ["ｍｔｒ": "交通|八達通"]
        XCTAssertEqual(FeatureStore.learned(for: "MTR")?.categoryRaw, "交通")
        FeatureStore.removeLearned(merchant: "MTR")
        XCTAssertNil(FeatureStore.learned(for: "ｍｔｒ"))
    }

    func testTrustedMerchantIdentityNormalization() {
        XCTAssertNil(FeatureStore.normalizedTrustedMerchant(
            "ＭＴＲ", existing: ["MTR"]))
        XCTAssertNil(FeatureStore.normalizedTrustedMerchant(
            "麦当劳", existing: ["麥當勞"]))
        FeatureStore.trustedMerchants = ["麥當勞"]
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "麦当劳", amountMinor: 6800, currencyCode: "HKD"))
    }

    // MARK: - Pending 守衛

    func testPendingCanConfirmGuard() {
        XCTAssertTrue(PendingQueue.canConfirm(status: .pending, isTrashed: false))
        XCTAssertFalse(PendingQueue.canConfirm(status: .confirmed, isTrashed: false))
        XCTAssertFalse(PendingQueue.canConfirm(status: .pending, isTrashed: true))
        XCTAssertFalse(PendingQueue.canConfirm(status: .confirmed, isTrashed: true))
    }
}
