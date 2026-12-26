import XCTest
import SwiftData
@testable import AutoLedgerHK

/// 通宵審查 Part D 修復（slice D capture/dedup）回歸測試：
/// - 同商戶同金額 10 分鐘內唔再無條件合併食真・重複消費：
///   要唔同 sender／來源或者互補證據，同一 sender 一律唔合。
/// - 八達通同一 sender 10 分鐘內第二次增值唔再被食。
/// - 訂閱合併唔連環食同日第二、第三筆同額扣款。
/// - exact fingerprint 去重加 24 小時窗，唔再永久擋（連垃圾桶）。
/// - 自動確認／Widget 確認唔可以繞過「請核對」。
/// - Split 第一件繼承原 fingerprint，同一通知再觸發唔復活雙計；
///   繼承備註清系統標記，splitInfo 只俾第一件（helper 層面）。
final class OvernightSliceDCaptureDedupTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_797_000_000)

    private var savedTrusted: [String]?
    private var savedThreshold: Double = 0
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

    override func setUp() {
        super.setUp()
        savedTrusted = UserDefaults.standard.stringArray(forKey: "trustedMerchants")
        savedThreshold = UserDefaults.standard.double(forKey: "autoConfirmThresholdHKD")
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 0
    }

    override func tearDown() {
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
        direction: TransactionDirection = .expense,
        category: ExpenseCategory = .dining,
        status: TransactionStatus = .pending,
        accountName: String = "信用卡",
        fingerprint: String = UUID().uuidString,
        sender: String? = nil,
        cardLast4: String? = nil,
        rawMessage: String? = nil,
        destinationAccount: String = "",
        needsReview: Bool = false,
        note: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: category,
            cardLast4: cardLast4,
            sender: sender,
            rawMessage: rawMessage,
            fingerprint: fingerprint,
            needsReview: needsReview,
            source: .shortcut,
            status: status,
            accountName: accountName,
            note: note
        )
        transaction.destinationAccount = destinationAccount
        return transaction
    }

    @MainActor
    private func mergeOutcome(
        existing: LedgerTransaction,
        candidate: LedgerTransaction
    ) throws -> ImportOutcome? {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        context.insert(existing)
        try context.save()
        return TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate)
    }

    // MARK: - Merge：真重複消費唔食

    @MainActor
    func testSliceDSameSenderRepeatWithinTenMinutesDoesNotMerge() throws {
        // 同一 sender、同一張卡、5 分鐘後再買同一樣嘢：真重複消費。
        let existing = txn(base, merchant: "麥當勞", sender: "HSBC", cardLast4: "1234",
            rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
        let repeatPurchase = txn(base.addingTimeInterval(5 * 60), merchant: "麥當勞",
            sender: "HSBC", cardLast4: "1234",
            rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: existing, candidate: repeatPurchase))

        // sender 大小寫／空白唔同都係同一來源，唔可以當跨來源。
        let existing2 = txn(base, merchant: "麥當勞", sender: " Mox ",
            rawMessage: "Mox 麥當勞 HKD 68.00")
        let repeat2 = txn(base.addingTimeInterval(3 * 60), merchant: "麥當勞",
            sender: "mox", rawMessage: "Mox 麥當勞 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: existing2, candidate: repeat2))

        // 同一 sender 就算商戶 alias 寫法唔同都唔合（同一管道
        // 連發兩筆較似兩筆真消費）。
        let existing3 = txn(base, merchant: "麥當勞", sender: "HSBC",
            rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
        let repeat3 = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK",
            sender: "HSBC", rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: existing3, candidate: repeat3))

        // 兩邊都冇 sender、寫法完全相同：證據唔夠，唔食。
        let existing4 = txn(base, merchant: "百佳", amountMinor: 10000, category: .supermarket)
        let repeat4 = txn(base.addingTimeInterval(5 * 60), merchant: "百佳",
            amountMinor: 10000, category: .supermarket)
        XCTAssertNil(try mergeOutcome(existing: existing4, candidate: repeat4))

        // 未知商戶 -> 已知商戶、同一 sender：唔合。
        let existing5 = txn(base, merchant: BankMessageParser.unknownMerchant,
            amountMinor: 5000, category: .other, sender: "Mox",
            rawMessage: "Mox 消費 HKD 50.00")
        let repeat5 = txn(base.addingTimeInterval(60), merchant: "百佳",
            amountMinor: 5000, category: .supermarket, sender: "Mox",
            rawMessage: "Mox 百佳 HKD 50.00")
        XCTAssertNil(try mergeOutcome(existing: existing5, candidate: repeat5))
    }

    @MainActor
    func testSliceDCrossSourceDuplicateStillMerges() throws {
        // 跨來源（Wallet 點卡＋銀行通知）10 分鐘內：照合併。
        let wallet = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let bank = txn(base.addingTimeInterval(5 * 60), merchant: "麥當勞",
            sender: "HSBC", rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
        XCTAssertEqual(try mergeOutcome(existing: wallet, candidate: bank), .duplicate)

        // 冇 sender 但 alias 寫法唔同（兩個管道先會寫法唔同）：合併。
        let noSender = txn(base, merchant: "麥當勞")
        let alias = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK")
        XCTAssertEqual(try mergeOutcome(existing: noSender, candidate: alias), .duplicate)

        // 未知商戶 -> 已知商戶、跨來源：合併兼升級商戶名。
        let unknown = txn(base, merchant: BankMessageParser.unknownMerchant,
            amountMinor: 5000, category: .other, sender: "Mox",
            rawMessage: "Mox 消費 HKD 50.00")
        let known = txn(base.addingTimeInterval(60), merchant: "百佳",
            amountMinor: 5000, category: .supermarket, sender: "Wallet",
            rawMessage: "Wallet 百佳 HKD 50.00")
        XCTAssertEqual(try mergeOutcome(existing: unknown, candidate: known), .duplicate)
        XCTAssertEqual(unknown.merchant, "百佳")
    }

    @MainActor
    func testSliceDOctopusSecondTopUpSameSenderDoesNotMerge() throws {
        func topUp(_ at: Date, sender: String) -> LedgerTransaction {
            txn(at, merchant: "八達通", amountMinor: 10000, direction: .transfer,
                category: .transport, sender: sender,
                rawMessage: "\(sender) 八達通增值 HKD 100.00",
                destinationAccount: "八達通")
        }
        // 同一 sender 隔 8 分鐘再增值同一金額：真第二次增值。
        XCTAssertNil(try mergeOutcome(
            existing: topUp(base, sender: "Mox"),
            candidate: topUp(base.addingTimeInterval(8 * 60), sender: "Mox")))

        // 跨來源同一筆增值三通知：照合併。
        XCTAssertEqual(try mergeOutcome(
            existing: topUp(base, sender: "Wallet"),
            candidate: topUp(base.addingTimeInterval(8 * 60), sender: "Mox")),
            .duplicate)
    }

    @MainActor
    func testSliceDSubscriptionKeeperDoesNotChainEatSecondCharge() throws {
        let dayStart = Calendar.current.startOfDay(for: base)
        // 第一筆訂閱已經合併完，keeper 備註帶標記（指紋唔係 recurring-）。
        let keeper = txn(dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, category: .subscription, sender: "Mox",
            rawMessage: "Mox HUTCHISON 簽賬 HKD 148.00",
            note: "定期交易自動產生・已合併重複通知")
        // 同日第二筆同額同商戶真扣款（第二條電話線）：唔可以再食。
        let secondCharge = txn(dayStart.addingTimeInterval(15 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, category: .other, sender: "Mox",
            rawMessage: "Mox HUTCHISON 簽賬 HKD 148.00")
        XCTAssertNil(try mergeOutcome(existing: keeper, candidate: secondCharge))

        // 產生器重跑（candidate 真 recurring- 指紋）對 keeper：照合併，
        // 唔會變返兩筆。
        let keeper2 = txn(dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, category: .subscription, sender: "Mox",
            rawMessage: "Mox HUTCHISON 簽賬 HKD 148.00",
            note: "定期交易自動產生・已合併重複通知")
        let rerun = txn(dayStart.addingTimeInterval(15 * 3600),
            merchant: "Hutchison Telecom", amountMinor: 14800,
            category: .subscription, fingerprint: "recurring-rule-1-2026-12",
            note: "定期交易自動產生")
        XCTAssertEqual(try mergeOutcome(existing: keeper2, candidate: rerun), .duplicate)
    }

    @MainActor
    func testSliceDMergeCandidateNeedsReviewDoesNotUpgradeExisting() throws {
        // candidate 已確認但標咗請核對（舊資料／其他路徑造出嚟）：
        // 合併唔可以將 existing 升級做已確認兼清走核對標記。
        let existing = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00", needsReview: true)
        let candidate = txn(base.addingTimeInterval(5 * 60), merchant: "麥當勞",
            status: .confirmed, sender: "HSBC",
            rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00", needsReview: true)
        XCTAssertEqual(try mergeOutcome(existing: existing, candidate: candidate), .duplicate)
        XCTAssertEqual(existing.status, .pending)
        XCTAssertTrue(existing.needsReview)
    }

    // MARK: - Fingerprint 24 小時窗

    func testSliceDFingerprintWindowBlocksWithin48HoursOnly() {
        let window = CaptureFingerprintWindow.window
        XCTAssertEqual(window, 24 * 3600)

        // 窗內（含邊界）擋，窗外唔擋：相同文字隔幾日係真重複消費。
        XCTAssertTrue(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: nil, existingIsTrashed: false,
            candidateCreatedAt: base.addingTimeInterval(3600), now: base))
        XCTAssertTrue(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: nil, existingIsTrashed: false,
            candidateCreatedAt: base.addingTimeInterval(window), now: base))
        XCTAssertFalse(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: nil, existingIsTrashed: false,
            candidateCreatedAt: base.addingTimeInterval(window + 1), now: base))
        XCTAssertFalse(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: nil, existingIsTrashed: false,
            candidateCreatedAt: base.addingTimeInterval(7 * 86_400), now: base))

        // 捷徑帶通知日期重觸發同一事件：事件日期相同，幾耐之後都擋。
        XCTAssertTrue(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: nil, existingIsTrashed: false,
            candidateCreatedAt: base, now: base.addingTimeInterval(30 * 86_400)))

        // 垃圾桶：啱啱忽略完重觸發要擋（唔即刻復活）；忽略咗超過
        // 24 小時，相同文字再嚟當新交易。
        let trashedAt = base.addingTimeInterval(3600)
        XCTAssertTrue(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: trashedAt, existingIsTrashed: true,
            candidateCreatedAt: trashedAt.addingTimeInterval(600),
            now: trashedAt.addingTimeInterval(600)))
        XCTAssertFalse(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: trashedAt, existingIsTrashed: true,
            candidateCreatedAt: trashedAt.addingTimeInterval(window + 1),
            now: trashedAt.addingTimeInterval(window + 1)))

        // 同 fingerprint 多筆：舊嗰筆窗外唔擋，新嗰筆窗內照擋。
        let old = txn(base, merchant: "麥當勞", fingerprint: "slice-d-fp")
        let recent = txn(base.addingTimeInterval(7 * 86_400), merchant: "麥當勞",
            fingerprint: "slice-d-fp")
        XCTAssertFalse(CaptureFingerprintWindow.blocksAny(
            [old], candidateCreatedAt: base.addingTimeInterval(7 * 86_400),
            now: base.addingTimeInterval(7 * 86_400)))
        XCTAssertTrue(CaptureFingerprintWindow.blocksAny(
            [old, recent], candidateCreatedAt: base.addingTimeInterval(7 * 86_400 + 3600),
            now: base.addingTimeInterval(7 * 86_400 + 3600)))
    }

    // MARK: - 自動確認唔繞過請核對

    func testSliceDAutoConfirmGuardNeedsReviewAndDirection() {
        FeatureStore.trustedMerchants = ["港鐵"]
        FeatureStore.autoConfirmThresholdHKD = 50

        // 乾淨支出：信任商戶／細額門檻照自動確認。
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "港鐵", amountMinor: 999900, currencyCode: "HKD",
            needsReview: false, direction: .expense))
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "阿婆麵家", amountMinor: 5000, currencyCode: "HKD",
            needsReview: false, direction: .expense))

        // 標咗請核對：信任商戶同細額都唔俾繞過。
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "港鐵", amountMinor: 999900, currencyCode: "HKD",
            needsReview: true, direction: .expense))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "阿婆麵家", amountMinor: 100, currencyCode: "HKD",
            needsReview: true, direction: .expense))

        // 非支出（退款／增值／還款判錯方向嗰種）：一律入待確認。
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "港鐵", amountMinor: 100, currencyCode: "HKD",
            needsReview: false, direction: .income))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "港鐵", amountMinor: 100, currencyCode: "HKD",
            needsReview: false, direction: .transfer))
    }

    // MARK: - Widget 確認唔繞過請核對

    func testSliceDWidgetQueuedConfirmGuard() {
        XCTAssertFalse(WidgetSnapshot.queuedWidgetConfirmAllowed(
            status: .pending, needsReview: true))
        XCTAssertTrue(WidgetSnapshot.queuedWidgetConfirmAllowed(
            status: .pending, needsReview: false))
        // 已俾 widget 直接確認咗嗰啲照補做學習／回贈。
        XCTAssertTrue(WidgetSnapshot.queuedWidgetConfirmAllowed(
            status: .confirmed, needsReview: false))
    }

    @MainActor
    func testSliceDWidgetSnapshotCarriesNeedsReview() {
        let review = txn(base, merchant: "麥當勞", needsReview: true)
        let clean = txn(base.addingTimeInterval(60), merchant: "百佳",
            amountMinor: 5000, category: .supermarket)
        review.ledgerName = FeatureStore.currentLedger
        clean.ledgerName = FeatureStore.currentLedger
        let figures = WidgetSnapshot.figures(
            transactions: [review, clean], reference: base.addingTimeInterval(3600))
        XCTAssertEqual(figures.pendingItems.count, 2)
        XCTAssertEqual(figures.pendingItems.first?.needsReview, true)
        XCTAssertEqual(figures.pendingItems.last?.needsReview, false)
    }

    // MARK: - Split 復活

    func testSliceDSplitInheritedFingerprint() {
        // 第一件繼承原指紋，其餘件新 UUID。
        XCTAssertEqual(
            SplitCalculator.inheritedFingerprint(original: "bank-fp-1", pieceIndex: 0),
            "bank-fp-1")
        XCTAssertNil(SplitCalculator.inheritedFingerprint(original: "bank-fp-1", pieceIndex: 1))
        // 訂閱自動產生指紋唔繼承，唔好令拆件變自動產生俾清掃合併。
        XCTAssertNil(SplitCalculator.inheritedFingerprint(
            original: "recurring-rule-1-2026-12", pieceIndex: 0))
        XCTAssertNil(SplitCalculator.inheritedFingerprint(original: "", pieceIndex: 0))
    }

    func testSliceDSplitPieceBlocksOriginalNotificationRetrigger() {
        // 模擬 split 後第一件：繼承原 fingerprint、createdAt 係原日期、
        // 金額拆細咗。同一通知（帶原日期）再觸發，exact 去重照擋，
        // 唔會成筆復活同拆件雙計。
        let piece = txn(base, merchant: "麥當勞", amountMinor: 3400,
            fingerprint: SplitCalculator.inheritedFingerprint(
                original: "bank-fp-1", pieceIndex: 0) ?? "split-x",
            note: "分拆自 麥當勞 HKD 68.00")
        XCTAssertEqual(piece.fingerprint, "bank-fp-1")
        XCTAssertTrue(CaptureFingerprintWindow.blocksAny(
            [piece], candidateCreatedAt: base,
            now: base.addingTimeInterval(10 * 86_400)))
    }

    func testSliceDSplitSanitizedInheritedNote() {
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote("定期交易自動產生・已合併重複通知"), "")
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote("買餸・已退款配對"), "買餸")
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote("同阿媽食飯"), "同阿媽食飯")
        XCTAssertEqual(SplitCalculator.sanitizedInheritedNote(""), "")
    }

    func testSplitDoesNotInheritPaymentPairOrSubscriptionEcho() {
        let paired = ["已合併重複通知", WalletBankPairing.marker, WalletBankPairing.reviewMarker]
        let combined = ["定期交易自動產生：0123456789abcdef01234567"] + paired
        for parts in [paired, combined, [WalletBankPairing.subscriptionReviewMarker]] {
            let markers = parts.joined(separator: "・")
            XCTAssertEqual(SplitCalculator.sanitizedInheritedNote(markers), "")
            XCTAssertEqual(SplitCalculator.sanitizedInheritedNote("公司・" + markers + "・收據"), "公司・收據")
        }
        let human = "唔係" + WalletBankPairing.marker + "・家庭"
        XCTAssertEqual(SplitCalculator.sanitizedInheritedNote(human), human)
    }
}
