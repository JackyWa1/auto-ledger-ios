import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round77 capture/dedup fuzz5（本地未 push）：寫法變體身份。
/// - directionRaw／statusRaw 變體（收入／待確認／全形）以前
///   exact 對唔上跌支出／已確認，退款變支出合併、待確認消失。
/// - sender 公司後綴（Hang Seng Bank Limited）當跨來源，
///   銀行全名 Title 變商戶名，外幣金額欄變商戶名。
/// - 捷徑種子欄位寫法（68 對 HK$68.00、Mox 對 Mox Bank）
///   指紋唔同，同一事件重觸發入多一筆。
/// - 系統備註標記簡體／尾隨句號認唔出；NaN 日期繞過
///   merge 窗、垃圾桶復活；利息／獎金收入配退款。
final class OvernightRound77CaptureDedupFuzz5Tests: XCTestCase {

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
        rawMessage: String? = nil,
        note: String = ""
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

    // MARK: - direction／status raw 變體

    func testDirectionAndStatusRawVariants() {
        let transaction = txn(base, merchant: "麥當勞")
        transaction.directionRaw = "收入"
        XCTAssertEqual(transaction.direction, .income)
        transaction.directionRaw = " ＩＮＣＯＭＥ "
        XCTAssertEqual(transaction.direction, .income)
        transaction.directionRaw = "轉賬"
        XCTAssertEqual(transaction.direction, .transfer)
        transaction.directionRaw = "unknown"
        XCTAssertEqual(transaction.direction, .expense)

        transaction.statusRaw = "待確認"
        XCTAssertEqual(transaction.status, .pending)
        XCTAssertTrue(transaction.isPending)
        transaction.statusRaw = "ＰＥＮＤＩＮＧ"
        XCTAssertEqual(transaction.status, .pending)
        transaction.statusRaw = "已確認"
        XCTAssertEqual(transaction.status, .confirmed)
        // 認唔到照舊跌 confirmed，唔估。
        transaction.statusRaw = "settled"
        XCTAssertEqual(transaction.status, .confirmed)
    }

    @MainActor
    func testIncomeRawVariantDoesNotMergeWithExpense() throws {
        let existing = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        existing.directionRaw = "收入"
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", sender: "HSBC",
            rawMessage: "HSBC 麥當勞 HKD 68.00")
        let context = try makeContext(inserting: [existing])
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate))
    }

    // MARK: - Sender 後綴／商戶候選

    func testCanonicalSenderKeyCompanySuffixes() {
        let pairs: [(String, String)] = [
            ("Hang Seng Bank Limited", "恒生銀行"),
            ("Bank of China (Hong Kong) Limited", "中銀香港"),
            ("中國銀行（香港）有限公司", "BOCHK"),
            ("Standard Chartered Bank", "渣打銀行"),
            ("DBS Bank (Hong Kong) Limited", "星展"),
            ("Alipay HK", "支付寶"),
            ("WeChat Pay HK", "微信支付"),
            ("Octopus Cards Limited", "八達通"),
            ("Google Pay", "Apple Wallet"),
            ("匯豐銀行有限公司", "HSBC")
        ]
        for (first, second) in pairs {
            XCTAssertEqual(
                TransactionImporter.canonicalSenderKey(first),
                TransactionImporter.canonicalSenderKey(second),
                "\(first) vs \(second)")
        }
        XCTAssertNotEqual(
            TransactionImporter.canonicalSenderKey("Mox Bank Limited"),
            TransactionImporter.canonicalSenderKey("HSBC"))
        // "hk" 後綴唔可以剝到剩一個字亂撞。
        XCTAssertEqual(
            TransactionImporter.canonicalSenderKey("3HK"), "3hk")
    }

    @MainActor
    func testSameSenderSuffixVariantDoesNotMerge() throws {
        let existing = txn(base, merchant: "麥當勞",
            sender: "Hang Seng Bank",
            rawMessage: "Hang Seng 麥當勞 HKD 68.00")
        let candidate = txn(base.addingTimeInterval(5 * 60),
            merchant: "麥當勞", sender: "Hang Seng Bank Limited",
            rawMessage: "Hang Seng 麥當勞 HKD 68.00")
        let context = try makeContext(inserting: [existing])
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate))
    }

    func testShortcutMerchantForeignAmountAndBankName() {
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "US$68", name: nil, title: nil,
                subtitle: "麥當勞", app: nil),
            "麥當勞")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "¥1000", name: nil, title: nil,
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "68蚊", name: nil, title: nil,
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        // explicit 小數／負金額唔係商戶名；裸整數照收。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "68.00", name: nil, title: nil,
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "-68", name: nil, title: nil,
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "759", name: nil, title: nil,
                subtitle: nil, app: nil),
            "759")
        // 銀行全名 Title 唔變商戶名，Subtitle 真商戶照用。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "Hang Seng Bank",
                subtitle: "麥當勞", app: nil),
            "麥當勞")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "USD", name: nil, title: nil,
                subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        // 含「元」嘅真商戶名冇金額，照收。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "元氣壽司", name: nil, title: nil,
                subtitle: nil, app: nil),
            "元氣壽司")
    }

    // MARK: - 捷徑種子正規化

    func testShortcutSeedFieldsIdentityVariants() {
        let first = TransactionImporter.shortcutSeedFields(
            amount: "68", merchant: "麥當勞", card: "****1234",
            name: nil, app: "Mox", title: "消費",
            subtitle: nil, body: "麥當勞 HKD 68.00")
        let second = TransactionImporter.shortcutSeedFields(
            amount: "HK$68.00", merchant: "麦当劳", card: "1234",
            name: nil, app: "Mox Bank", title: "消費",
            subtitle: nil, body: "麦当劳  HKD   68.00")
        // body 金額寫法唔同（68.00 對 68.00 其實一樣，空白
        // 摺疊後相同）；成組種子要一致。
        XCTAssertEqual(first, second)
        let different = TransactionImporter.shortcutSeedFields(
            amount: "69", merchant: "麥當勞", card: "****1234",
            name: nil, app: "Mox", title: "消費",
            subtitle: nil, body: "麥當勞 HKD 68.00")
        XCTAssertNotEqual(first, different)
    }

    // MARK: - 備註標記／指紋變體

    func testNoteHasMarkerIdentityVariants() {
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "已退款配对", "已退款配對"))
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "買餸・已退款配對。", "已退款配對"))
        XCTAssertTrue(TransactionImporter.noteHasMarker(
            "退款配对：麥當勞", "退款配對"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "唔係定期交易自動產生嗰種", "定期交易自動產生"))
        XCTAssertFalse(TransactionImporter.noteHasMarker(
            "未已退款配對，仲等緊", "已退款配對"))
        let generated = txn(base, merchant: "Netflix",
            fingerprint: " Recurring-rule77-2026-12 ")
        XCTAssertTrue(
            TransactionImporter.hasRecurringFingerprint(generated))
        let noted = txn(base, merchant: "Netflix",
            note: "定期交易自动产生")
        XCTAssertTrue(TransactionImporter.isRecurringGenerated(noted))
    }

    // MARK: - NaN 日期

    func testFingerprintWindowAndPendingQueueNaNDates() {
        let nanDate = Date(timeIntervalSince1970: .nan)
        // 垃圾桶壞日期照擋，唔俾重觸發復活。
        XCTAssertTrue(CaptureFingerprintWindow.blocks(
            existingCreatedAt: base, existingTrashedAt: nanDate,
            existingIsTrashed: true, candidateCreatedAt: base,
            now: base))
        // 非垃圾桶壞日期唔永久擋真重複消費。
        XCTAssertFalse(CaptureFingerprintWindow.blocks(
            existingCreatedAt: nanDate, existingTrashedAt: nil,
            existingIsTrashed: false, candidateCreatedAt: base,
            now: base))
        let bad = txn(nanDate, merchant: "麥當勞", fingerprint: "r77-nan")
        let good = txn(base, merchant: "麥當勞", fingerprint: "r77-good")
        XCTAssertEqual(
            PendingQueue.ordered([bad, good]).map { $0.fingerprint },
            ["r77-good", "r77-nan"])
    }

    @MainActor
    func testMergeNaNCandidateDateDoesNotMerge() throws {
        let existing = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let candidate = txn(Date(timeIntervalSince1970: .nan),
            merchant: "麥當勞", sender: "HSBC",
            rawMessage: "HSBC 麥當勞 HKD 68.00")
        let context = try makeContext(inserting: [existing])
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate))
    }

    func testDuplicateCountsNaNDatesIgnored() {
        let first = txn(base, merchant: "麥當勞", fingerprint: "r77-a")
        let bad = txn(Date(timeIntervalSince1970: .nan),
            merchant: "麥當勞", fingerprint: "r77-b")
        let counts = DuplicateDetector.duplicateCounts(
            in: [first, bad])
        XCTAssertEqual(counts[ObjectIdentifier(first)], 0)
        XCTAssertEqual(counts[ObjectIdentifier(bad)], 0)
    }

    // MARK: - 退款非退款收入

    @MainActor
    func testInterestAndBonusIncomeDoNotPairAsRefund() throws {
        for raw in ["HSBC interest HKD 68.00",
                    "HSBC cash back HKD 68.00",
                    "HSBC 獎金 HKD 68.00"] {
            let expense = txn(base, merchant: "HSBC",
                status: .confirmed)
            let context = try makeContext(inserting: [expense])
            let income = txn(base.addingTimeInterval(3600),
                merchant: "HSBC", direction: .income, rawMessage: raw)
            TransactionImporter.applyRefundMatching(
                context: context, transaction: income)
            XCTAssertFalse(
                TransactionImporter.noteHasMarker(
                    expense.note, "已退款配對"), raw)
        }
    }

    // MARK: - 疑似重複佔位／alias

    func testSuspectedDuplicatesPlaceholderAndAliases() {
        let receipt1 = txn(base, merchant: "收據消費",
            fingerprint: "r77-r1")
        let receipt2 = txn(base.addingTimeInterval(3600),
            merchant: "收據消費", fingerprint: "r77-r2")
        XCTAssertTrue(DuplicateDetector.suspectedDuplicates(
            of: receipt1, in: [receipt1, receipt2]).isEmpty)
        XCTAssertEqual(
            DuplicateDetector.duplicateCounts(
                in: [receipt1, receipt2])[ObjectIdentifier(receipt1)], 0)

        let muji = txn(base, merchant: "MUJI", fingerprint: "r77-m1")
        let mujiChinese = txn(base.addingTimeInterval(3600),
            merchant: "無印良品", fingerprint: "r77-m2")
        XCTAssertEqual(DuplicateDetector.suspectedDuplicates(
            of: muji, in: [muji, mujiChinese]).count, 1)
        let parknshop = txn(base, merchant: "百佳超市",
            fingerprint: "r77-p1")
        let parknshopShort = txn(base.addingTimeInterval(3600),
            merchant: "百佳", fingerprint: "r77-p2")
        XCTAssertEqual(DuplicateDetector.suspectedDuplicates(
            of: parknshop, in: [parknshop, parknshopShort]).count, 1)

        XCTAssertTrue(DuplicateDetector.merchantsSimilar(
            "SOGO", "崇光"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar(
            "DON DON DONKI", "驚安之殿堂"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar(
            "百佳", "惠康"))
        // 短 ASCII alias 喺長名中間唔係同一商戶。
        XCTAssertFalse(DuplicateDetector.merchantsSimilar(
            "OK", "BOOKSTORE"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar(
            "MTR", "SMTRADING"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar(
            "MUJI HK", "無印良品"))
    }

    // MARK: - SaveGuard／錢包證據／捷徑日期

    func testCaptureSaveGuardNaNAndSuffixMerchant() {
        let nanSignature = CaptureSaveGuard.signature(
            merchant: "麥當勞", amountMinor: 6800, currencyCode: "HKD",
            date: Date(timeIntervalSince1970: .nan), direction: .expense)
        XCTAssertNotEqual(nanSignature, CaptureSaveGuard.signature(
            merchant: "麥當勞", amountMinor: 6800, currencyCode: "HKD",
            date: Date(timeIntervalSince1970: 0), direction: .expense))
        XCTAssertEqual(nanSignature, CaptureSaveGuard.signature(
            merchant: "麥當勞有限公司", amountMinor: 6800,
            currencyCode: "HKD",
            date: Date(timeIntervalSince1970: .nan), direction: .expense))
        XCTAssertEqual(
            CaptureSaveGuard.signature(
                merchant: "", amountMinor: 6800, currencyCode: "HKD",
                date: base, direction: .expense),
            CaptureSaveGuard.signature(
                merchant: "unknown", amountMinor: 6800,
                currencyCode: "HKD", date: base, direction: .expense))
    }

    func testWalletEvidenceOtherWallets() {
        XCTAssertTrue(TransactionImporter.hasWalletEvidenceText(
            "Google Pay 付款"))
        XCTAssertTrue(TransactionImporter.hasWalletEvidenceText(
            "apple-pay 付款"))
        XCTAssertFalse(TransactionImporter.hasWalletEvidenceText(
            "Wallette 消費"))
    }

    func testParseShortcutDateEpochAndVariants() {
        XCTAssertEqual(
            TransactionImporter.parseShortcutDate("1797000000"),
            Date(timeIntervalSince1970: 1_797_000_000))
        XCTAssertEqual(
            TransactionImporter.parseShortcutDate("1797000000000"),
            Date(timeIntervalSince1970: 1_797_000_000))
        // 位數唔啱嘅純數字唔當日期。
        XCTAssertNil(TransactionImporter.parseShortcutDate("12345678"))
        let afternoon = TransactionImporter.parseShortcutDate(
            "15/12/2026 6:30 PM")
        XCTAssertEqual(
            afternoon.map {
                Calendar.current.component(.hour, from: $0)
            }, 18)
        XCTAssertNotNil(TransactionImporter.parseShortcutDate(
            "15 Dec 2026 06:30"))
        XCTAssertNotNil(TransactionImporter.parseShortcutDate(
            "2026-12-15 06:30:00.123"))
    }
}
