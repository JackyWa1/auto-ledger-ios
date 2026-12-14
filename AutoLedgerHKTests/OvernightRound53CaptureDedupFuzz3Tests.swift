import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round53 capture/dedup fuzz3（本地未 push）：變體寫法身份。
/// - 未知商戶夾零寬／簡體／英文以前當真商戶，繞過未知＋未知收緊。
/// - sender 全形／零寬／簡體以前當跨來源，食真重複消費。
/// - 貨幣寫法（hkd／全形）以前 merge／退款／疑似重複全部對唔上。
/// - 訂閱清掃以前清走 keeper「請核對」。
final class OvernightRound53CaptureDedupFuzz3Tests: XCTestCase {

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
        currencyCode: String = "HKD",
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .pending,
        fingerprint: String = UUID().uuidString,
        sender: String? = nil,
        cardLast4: String? = nil,
        rawMessage: String? = nil,
        needsReview: Bool = false,
        note: String = ""
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: merchant,
            category: .dining,
            cardLast4: cardLast4,
            sender: sender,
            rawMessage: rawMessage,
            fingerprint: fingerprint,
            needsReview: needsReview,
            source: .shortcut,
            status: status,
            accountName: "信用卡",
            note: note
        )
    }

    @MainActor
    private func makeContext(
        inserting existing: [LedgerTransaction]
    ) throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        for transaction in existing { context.insert(transaction) }
        try context.save()
        return context
    }

    @MainActor
    private func mergeOutcome(
        existing: [LedgerTransaction],
        candidate: LedgerTransaction
    ) throws -> ImportOutcome? {
        let context = try makeContext(inserting: existing)
        return TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate)
    }

    // MARK: - 真商戶身份

    func testRealMerchantNameVariants() {
        XCTAssertFalse(BankMessageParser.isRealMerchantName("未知商戶\u{200B}"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("未知商户"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("Unknown merchant"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("ＭＯＸ"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("ＷＡＬＬＥＴ"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("WeChatPay"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("學生八達通"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("\u{200B}"))
        // ASCII 付款字 substring 巧合唔再誤殺真商戶。
        XCTAssertTrue(BankMessageParser.isRealMerchantName("Moxie"))
        XCTAssertTrue(BankMessageParser.isRealMerchantName("Wallette"))
        XCTAssertTrue(BankMessageParser.isRealMerchantName("麥當勞"))
    }

    func testFingerprintIgnoresInvisibleCharacters() {
        XCTAssertEqual(
            BankMessageParser.fingerprint(for: "Mox 麥當勞 HKD 68.00"),
            BankMessageParser.fingerprint(for: "Mox\u{200B} 麥當勞 HKD 68.00"))
        XCTAssertEqual(
            BankMessageParser.fingerprint(for: "Mox 麥當勞 HKD 68.00"),
            BankMessageParser.fingerprint(for: "\u{FEFF}Mox 麥當勞 HKD 68.00"))
    }

    func testCardLast4FullWidthDigits() {
        XCTAssertEqual(
            BankMessageParser.cardLast4(fromCardText: "卡 １２３４"), "1234")
        XCTAssertEqual(
            BankMessageParser.cardLast4(fromCardText: "尾號１２３４"), "1234")
    }

    // MARK: - 捷徑商戶／日期

    func testShortcutMerchantVariants() {
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "AlipayHK",
                subtitle: "麥當勞", app: "AlipayHK"),
            "麥當勞")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "ＭＯＸ",
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "支付宝",
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "\u{200B}", name: nil, title: "百佳",
                subtitle: nil, app: nil),
            "百佳")
    }

    func testParseShortcutDateRejectsRolledAndAbsurdDates() {
        XCTAssertNil(TransactionImporter.parseShortcutDate("2026-02-31"))
        XCTAssertNil(TransactionImporter.parseShortcutDate("31/02/2026"))
        XCTAssertNil(TransactionImporter.parseShortcutDate("9999-12-13"))
        XCTAssertNotNil(TransactionImporter.parseShortcutDate("2026-12-13"))
        XCTAssertNotNil(
            TransactionImporter.parseShortcutDate("13/12/2026 01:46"))
    }

    func testFingerprintWindowFutureTrashedAtStillBlocks() {
        let now = base
        XCTAssertTrue(CaptureFingerprintWindow.blocks(
            existingCreatedAt: now.addingTimeInterval(-3600),
            existingTrashedAt: now.addingTimeInterval(7 * 86_400),
            existingIsTrashed: true,
            candidateCreatedAt: now,
            now: now))
    }

    // MARK: - Merge 身份

    @MainActor
    func testUnknownVariantUnknownDifferentSendersDoesNotMerge() throws {
        let existing = txn(base, merchant: "未知商戶\u{200B}",
            sender: "AlipayHK", rawMessage: "AlipayHK 消費 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "未知商户",
            sender: "WeChat", rawMessage: "WeChat 消費 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    @MainActor
    func testSameSenderFullWidthVariantDoesNotMerge() throws {
        // 同一來源真重複消費，sender 全形寫法唔可以變跨來源。
        let existing = txn(base, merchant: "麥當勞", sender: "Mox",
            rawMessage: "Mox 麥當勞 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", sender: "ＭＯＸ",
            rawMessage: "Mox 麥當勞 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    @MainActor
    func testInvisibleMerchantSpellingIsNotAliasEvidence() throws {
        let existing = txn(base, merchant: "麥當勞",
            rawMessage: "麥當勞 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞\u{200B}",
            rawMessage: "麥當勞 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    @MainActor
    func testCurrencySpellingVariantStillMerges() throws {
        let existing = txn(base, merchant: "麥當勞", currencyCode: "hkd",
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", currencyCode: "ＨＫＤ",
            sender: "HSBC", rawMessage: "HSBC 麥當勞 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [existing], candidate: candidate),
            .duplicate)
    }

    @MainActor
    func testUnknownUnknownSameCardFullWidthStillMerges() throws {
        let existing = txn(base, merchant: BankMessageParser.unknownMerchant,
            sender: "AlipayHK", cardLast4: "１２３４",
            rawMessage: "AlipayHK 消費 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: BankMessageParser.unknownMerchant,
            sender: "HSBC", cardLast4: "••1234",
            rawMessage: "HSBC 消費 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [existing], candidate: candidate),
            .duplicate)
    }

    @MainActor
    func testZeroAmountDoesNotMerge() throws {
        let existing = txn(base, merchant: "麥當勞", amountMinor: 0,
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 0.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", amountMinor: 0,
            sender: "HSBC", rawMessage: "HSBC 麥當勞 HKD 0.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    @MainActor
    func testSimplifiedStrongTransferDoesNotMergeWithExpense() throws {
        let existing = txn(base, merchant: "百佳", direction: .transfer,
            sender: "Mox", rawMessage: "转入 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "百佳", sender: "HSBC",
            rawMessage: "HSBC 百佳 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    // MARK: - 疑似重複／退款／清掃／widget

    func testSuspectedDuplicatesUnknownVariantsAndCurrency() {
        let unknown = txn(base, merchant: "未知商户")
        XCTAssertTrue(DuplicateDetector.suspectedDuplicates(
            merchant: "未知商戶\u{200B}", amountMinor: 6800, date: base,
            currencyCode: "HKD", direction: .expense,
            in: [unknown]).isEmpty)

        let existing = txn(base, merchant: "麥當勞", currencyCode: "hkd")
        XCTAssertEqual(DuplicateDetector.suspectedDuplicates(
            merchant: "麥當勞", amountMinor: 6800, date: base,
            currencyCode: "ＨＫＤ", direction: .expense,
            in: [existing]).count, 1)
    }

    @MainActor
    func testRefundMatchingCurrencyVariant() throws {
        let expense = txn(base, merchant: "麥當勞", currencyCode: "hkd",
            status: .confirmed)
        let context = try makeContext(inserting: [expense])
        let refund = txn(base.addingTimeInterval(3600), merchant: "麥當勞",
            currencyCode: "ＨＫＤ", direction: .income)
        TransactionImporter.applyRefundMatching(
            context: context, transaction: refund)
        XCTAssertTrue(expense.note.contains("已退款配對"))
        XCTAssertTrue(refund.note.contains("退款配對"))
    }

    @MainActor
    func testSubscriptionSweepKeepsKeeperNeedsReview() throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let generated = txn(dayStart.addingTimeInterval(9 * 3600),
            merchant: "Netflix", amountMinor: 9800,
            fingerprint: "recurring-rule53-2026-12",
            note: "定期交易自動產生")
        let bank = txn(dayStart.addingTimeInterval(15 * 3600),
            merchant: "Netflix", amountMinor: 9800,
            sender: "HSBC", rawMessage: "HSBC Netflix HKD 98.00",
            needsReview: true)
        let context = try makeContext(inserting: [generated, bank])
        TransactionImporter.mergeExistingSubscriptionDuplicates(
            context: context)
        XCTAssertTrue(generated.isTrashed)
        XCTAssertFalse(bank.isTrashed)
        XCTAssertTrue(bank.needsReview)
    }

    func testWidgetQueuedConfirmConfirmedFlaggedNotAllowed() {
        XCTAssertFalse(WidgetSnapshot.queuedWidgetConfirmAllowed(
            status: .confirmed, needsReview: true))
        XCTAssertTrue(WidgetSnapshot.queuedWidgetConfirmAllowed(
            status: .confirmed, needsReview: false))
        XCTAssertFalse(WidgetSnapshot.queuedWidgetConfirmAllowed(
            status: .pending, needsReview: true))
    }
}
