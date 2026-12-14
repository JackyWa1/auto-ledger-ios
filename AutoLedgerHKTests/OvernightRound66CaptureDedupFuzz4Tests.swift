import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round66 capture/dedup fuzz4（本地未 push）：身份別名同邊界碰撞。
/// - sender 別名寫法（Mox Bank／匯豐銀行／銀包）以前當跨來源，
///   同一 app 真重複消費俾合併食咗。
/// - 商戶名含 wallet 子串（Wallette）以前當錢包點卡證據。
/// - 捷徑指紋種子 "|" 直駁有欄位邊界碰撞；同一時刻唔同日期
///   寫法指紋唔同。
/// - 訂閱清掃同一筆銀行紀錄做兩次對手，食埋第二個訂閱。
/// - 現金回贈／薪金收入以前照配退款；用戶備註含標記字眼
///   以前當系統標記。
final class OvernightRound66CaptureDedupFuzz4Tests: XCTestCase {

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

    // MARK: - Sender 別名／錢包證據

    func testCanonicalSenderKeyAliases() {
        XCTAssertEqual(
            TransactionImporter.canonicalSenderKey("Mox Bank"),
            TransactionImporter.canonicalSenderKey("Mox"))
        XCTAssertEqual(
            TransactionImporter.canonicalSenderKey("匯豐銀行"),
            TransactionImporter.canonicalSenderKey("HSBC HK"))
        XCTAssertEqual(
            TransactionImporter.canonicalSenderKey("銀包"),
            TransactionImporter.canonicalSenderKey("Apple Wallet"))
        XCTAssertEqual(
            TransactionImporter.canonicalSenderKey("PayMe by HSBC"),
            TransactionImporter.canonicalSenderKey("PayMe"))
        XCTAssertEqual(
            TransactionImporter.canonicalSenderKey("八達通"),
            TransactionImporter.canonicalSenderKey("Octopus"))
        XCTAssertNotEqual(
            TransactionImporter.canonicalSenderKey("Mox"),
            TransactionImporter.canonicalSenderKey("HSBC"))
        XCTAssertNil(TransactionImporter.canonicalSenderKey(" \u{200B} "))
        XCTAssertNil(TransactionImporter.canonicalSenderKey(nil))
    }

    @MainActor
    func testSameSenderAliasSpellingDoesNotMerge() throws {
        // 同一 app 兩筆真重複消費，sender 寫法唔同唔係跨來源。
        let existing = txn(base, merchant: "麥當勞", sender: "Mox",
            rawMessage: "Mox 麥當勞 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", sender: "Mox Bank",
            rawMessage: "Mox 麥當勞 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    func testWalletEvidenceNeedsWordBoundary() {
        XCTAssertFalse(TransactionImporter.hasWalletEvidenceText("Wallette 消費"))
        XCTAssertFalse(TransactionImporter.hasWalletEvidenceText("MyWallet shop"))
        XCTAssertTrue(TransactionImporter.hasWalletEvidenceText("Wallet 麥當勞"))
        XCTAssertTrue(TransactionImporter.hasWalletEvidenceText("Apple Pay 付款"))
        XCTAssertTrue(TransactionImporter.hasWalletEvidenceText("銀包點卡"))
        XCTAssertTrue(TransactionImporter.hasWalletEvidenceText("ＷＡＬＬＥＴ 付款"))
    }

    @MainActor
    func testWalletSubstringMerchantIsNotWalletEvidence() throws {
        // 兩邊未知商戶，原文提 Wallette 店名唔係錢包點卡證據，
        // 唔可以靠 exactlyOneWalletSide 合併食一筆。
        let existing = txn(base, merchant: BankMessageParser.unknownMerchant,
            sender: "AlipayHK", rawMessage: "AlipayHK 消費 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: BankMessageParser.unknownMerchant,
            sender: "HSBC", rawMessage: "HSBC Wallette HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: [existing], candidate: candidate))
    }

    // MARK: - 捷徑指紋種子／商戶

    func testShortcutFingerprintSeedFieldBoundary() {
        let first = TransactionImporter.shortcutFingerprintSeed(
            fields: ["", "", "", "", "", "A|B", "", "C"], dateSeed: "epoch-1")
        let second = TransactionImporter.shortcutFingerprintSeed(
            fields: ["", "", "", "", "", "A", "", "B|C"], dateSeed: "epoch-1")
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(
            BankMessageParser.fingerprint(for: first),
            BankMessageParser.fingerprint(for: second))
    }

    func testShortcutMerchantAmountMarkerExplicitField() {
        // 明確商戶欄接錯金額變數：跳去下一個候選，唔變商戶名。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "HK$68", name: nil, title: nil,
                subtitle: "麥當勞", app: nil),
            "麥當勞")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "HKD68", name: nil, title: nil,
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "港幣68", name: nil, title: nil,
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        // 裸數字商戶名照收；金額＋真商戶名嘅 Title 照收。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "759", name: nil, title: nil,
                subtitle: nil, app: nil),
            "759")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "HK$68 麥當勞",
                subtitle: nil, app: nil),
            "HK$68 麥當勞")
    }

    // MARK: - Merge 邊界

    @MainActor
    func testDirectionRawVariantStillMerges() throws {
        let existing = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        existing.directionRaw = "Expense"
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", sender: "HSBC",
            rawMessage: "HSBC 麥當勞 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [existing], candidate: candidate),
            .duplicate)
    }

    @MainActor
    func testEmptyFingerprintsStillMerge() throws {
        let existing = txn(base, merchant: "麥當勞", fingerprint: "",
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", fingerprint: "",
            sender: "HSBC", rawMessage: "HSBC 麥當勞 HKD 68.00")
        XCTAssertEqual(
            try mergeOutcome(existing: [existing], candidate: candidate),
            .duplicate)
    }

    // MARK: - 訂閱清掃唔重用對手

    @MainActor
    func testSubscriptionSweepDoesNotReuseBankCounterpart() throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let generated1 = txn(dayStart.addingTimeInterval(9 * 3600),
            merchant: "Netflix", amountMinor: 9800,
            fingerprint: "recurring-rule66a-2026-12",
            note: "定期交易自動產生")
        let generated2 = txn(dayStart.addingTimeInterval(9 * 3600 + 60),
            merchant: "Netflix", amountMinor: 9800,
            fingerprint: "recurring-rule66b-2026-12",
            note: "定期交易自動產生")
        let bank = txn(dayStart.addingTimeInterval(15 * 3600),
            merchant: "Netflix", amountMinor: 9800,
            sender: "HSBC", rawMessage: "HSBC Netflix HKD 98.00")
        let context = try makeContext(
            inserting: [generated1, generated2, bank])
        TransactionImporter.mergeExistingSubscriptionDuplicates(
            context: context)
        // 一筆銀行通知只合併一個訂閱；第二個訂閱唔俾食。
        let trashed = [generated1, generated2, bank]
            .filter { $0.isTrashed }.count
        XCTAssertEqual(trashed, 1)
        XCTAssertFalse(bank.isTrashed)
    }

    // MARK: - 退款配對／備註標記

    @MainActor
    func testCashbackIncomeDoesNotPairAsRefund() throws {
        let expense = txn(base, merchant: "Hutchison",
            amountMinor: 14800, status: .confirmed)
        let context = try makeContext(inserting: [expense])
        let cashback = txn(base.addingTimeInterval(3600),
            merchant: "Hutchison", amountMinor: 14800,
            direction: .income,
            rawMessage: "Hutchison 現金回贈 HKD 148.00")
        TransactionImporter.applyRefundMatching(
            context: context, transaction: cashback)
        XCTAssertFalse(expense.note.contains("已退款配對"))
        XCTAssertFalse(cashback.note.contains("退款配對"))
    }

    @MainActor
    func testUserNoteMarkerWordingDoesNotBlockRefundPairing() throws {
        let expense = txn(base, merchant: "麥當勞", status: .confirmed,
            note: "未已退款配對，仲等緊")
        let context = try makeContext(inserting: [expense])
        let refund = txn(base.addingTimeInterval(3600), merchant: "麥當勞",
            direction: .income, rawMessage: "HSBC 麥當勞 退款 HKD 68.00")
        TransactionImporter.applyRefundMatching(
            context: context, transaction: refund)
        XCTAssertTrue(
            TransactionImporter.noteHasMarker(expense.note, "已退款配對"))
        XCTAssertTrue(refund.note.contains("退款配對"))
    }

    func testNoteHasMarkerSegmentOnly() {
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "買餸・定期交易自動產生", "定期交易自動產生"))
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "退款配對：麥當勞", "退款配對"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "等退款配對中", "退款配對"))
        let userNote = txn(base, merchant: "Netflix",
            note: "唔係定期交易自動產生嗰種")
        XCTAssertFalse(TransactionImporter.isRecurringGenerated(userNote))
    }

    // MARK: - 疑似重複／收據配對空指紋

    func testSuspectedDuplicatesEmptyFingerprintCountsEach() {
        let first = txn(base, merchant: "麥當勞", fingerprint: "")
        let second = txn(base.addingTimeInterval(3600),
            merchant: "麥當勞", fingerprint: "")
        XCTAssertEqual(DuplicateDetector.suspectedDuplicates(
            merchant: "麥當勞", amountMinor: 6800, date: base,
            excludingFingerprint: "", currencyCode: "HKD",
            direction: .expense, in: [first, second]).count, 2)
        let counts = DuplicateDetector.duplicateCounts(in: [first, second])
        XCTAssertEqual(counts[ObjectIdentifier(first)], 1)
        XCTAssertEqual(counts[ObjectIdentifier(second)], 1)
    }

    func testReceiptMatcherEmptyFingerprintKeepsCandidates() {
        let first = txn(base, merchant: "麥當勞", status: .confirmed,
            fingerprint: "")
        let second = txn(base.addingTimeInterval(3600),
            merchant: "麥當勞", status: .confirmed, fingerprint: "")
        XCTAssertEqual(ReceiptMatcher.matches(
            merchant: "麥當勞", amountMinor: 6800, currencyCode: "HKD",
            date: base, in: [first, second]).count, 2)
    }

    // MARK: - CaptureSaveGuard

    func testCaptureSaveGuardAliasPlaceholderAndCurrency() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertEqual(
            CaptureSaveGuard.signature(
                merchant: "麥當勞", amountMinor: 6800,
                currencyCode: "HKD", date: date, direction: .expense),
            CaptureSaveGuard.signature(
                merchant: "McDonald's", amountMinor: 6800,
                currencyCode: "ＨＫＤ", date: date, direction: .expense))
        XCTAssertEqual(
            CaptureSaveGuard.signature(
                merchant: "", amountMinor: 6800,
                currencyCode: "HKD", date: date, direction: .expense),
            CaptureSaveGuard.signature(
                merchant: "收據消費", amountMinor: 6800,
                currencyCode: "hkd", date: date, direction: .expense))
        // 1970 前日期 minute bucket 用 floor，唔同分鐘唔撞。
        XCTAssertNotEqual(
            CaptureSaveGuard.signature(
                merchant: "麥當勞", amountMinor: 6800,
                currencyCode: "HKD",
                date: Date(timeIntervalSince1970: -30),
                direction: .expense),
            CaptureSaveGuard.signature(
                merchant: "麥當勞", amountMinor: 6800,
                currencyCode: "HKD",
                date: Date(timeIntervalSince1970: 30),
                direction: .expense))
    }
}
