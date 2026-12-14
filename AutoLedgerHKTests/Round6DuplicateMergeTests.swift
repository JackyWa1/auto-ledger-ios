import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round 6：重複／合併深度測試（合成香港場景，唔含真實個人資料）。
///
/// 覆蓋：Wallet＋銀行同一筆唔同商戶寫法（alias）× 時間差 0/5/30/31/60 分鐘、
/// 八達通增值三通知任何次序（連舊式支出紀錄）、同商戶同金額真重複消費、
/// 退款對消費（唔合併＋退款配對）、待確認對已確認合併、
/// 信任商戶／門檻自動確認同合併嘅互動。
///
/// Round 6 修咗嘅 bug（測試有對應回歸）：
/// (1) legacy 10 分鐘路徑「原文同一金額字串」唔再係獨立證據——金額本身
///     已保證相同，唔同商戶同金額（百佳對惠康）10 分鐘內唔再被食；
///     legacy 一律要有商戶證據（相近商戶／一邊未知或卡名商戶）。
/// (2) 合併繼承已確認狀態：待確認嗰筆俾信任商戶／門檻自動確認嘅
///     第二個通知合併之後，保留嗰筆變已確認、清走待確認標記。
/// (3) 合併唔跨帳本；合併搜尋改用金額＋貨幣＋±30 分鐘 predicate，
///     唔再俾最新 50 筆擠走配對嗰筆。
/// (4) 退款配對：商戶 alias 都配到、唔配垃圾桶／未來消費／未知商戶、
///     同一筆消費唔俾兩個退款重複配對、退款通知早過消費通知都配到。
/// (5) 疑似重複 badge 識 alias，而且唔再將退款／異幣當重複；
///     收據配對唔再列退款收入。
final class Round6DuplicateMergeTests: XCTestCase {

    // MARK: - Fixture

    private let base = Date(timeIntervalSince1970: 1_797_000_000)

    private var savedTrusted: [String]?
    private var savedThreshold: Double = 0

    /// 必須保留到成個 test 結束嘅 in-memory container／context。
    ///
    /// `mergeOutcome` 喺 helper 入面建立 container／context 再 insert
    /// `existing`；如果只靠 helper 入面嘅 `defer { _ = container }`，
    /// helper 一 return，container／context 就會釋放，SwiftData 會
    /// reset／destroy 已 insert model 嘅 backing data。Caller 之後再讀
    /// `existing.merchant`／`status`／`note` 等屬性就會 fatal crash
    /// （「model destroyed by ModelContext.reset」）。所以每個 context
    /// 都要由 test case 持有到 tearDown，先至可以安全咁喺 caller
    /// 檢查合併後嘅 existing。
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
        // Test method 嘅 local model 已經釋放，而家先釋放 container／
        // context，唔會有人再讀已 reset 嘅 model。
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
        category: ExpenseCategory = .dining,
        status: TransactionStatus = .pending,
        accountName: String = "信用卡",
        fingerprint: String = UUID().uuidString,
        sender: String? = nil,
        cardLast4: String? = nil,
        rawMessage: String? = nil,
        destinationAccount: String = "",
        needsReview: Bool = false,
        ledgerName: String = "個人",
        trashed: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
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
            accountName: accountName
        )
        transaction.destinationAccount = destinationAccount
        transaction.ledgerName = ledgerName
        transaction.isTrashed = trashed
        return transaction
    }

    @MainActor
    private func inMemoryContext() throws -> (ModelContainer, ModelContext) {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        // 唔可以只靠 caller 嘅 `defer { _ = container }`：mergeOutcome
        // 嘅 defer 喺 helper return 嗰刻就完，caller 之後讀 existing
        // 就會讀到已 reset 嘅 model 而 crash。由 test case 持有到
        // tearDown，保證成個 test 期間 backing data 仍然有效。
        retainedContainers.append(container)
        retainedContexts.append(context)
        return (container, context)
    }

    /// 插入 existing，再試合併 candidate，回 outcome。
    /// Container／context 由 inMemoryContext() 保留到 tearDown，
    /// 所以 caller 可以安全咁檢查合併後嘅 existing 屬性。
    @MainActor
    private func mergeOutcome(
        existing: LedgerTransaction,
        candidate: LedgerTransaction
    ) throws -> ImportOutcome? {
        let (_, context) = try inMemoryContext()
        context.insert(existing)
        try context.save()
        return TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate)
    }

    // MARK: - Wallet＋銀行 alias × 時間差

    @MainActor
    func testR6WalletBankAliasTimeGapMatrix() throws {
        // 同一筆消費：Wallet 點卡寫中文名，銀行通知寫英文 descriptor。
        let pairs: [(wallet: String, bank: String)] = [
            ("麥當勞", "MCDONALD'S HK"),
            ("百佳", "PARKNSHOP"),
            ("百佳", "PARKNSHOP SUPERSTORE"),
            ("惠康", "WELLCOME SUPERMARKET"),
            ("星巴克", "STARBUCKS COFFEE"),
            ("港鐵", "MTR CORPORATION"),
            ("淘寶", "TAOBAO.COM"),
            ("宜家家居", "IKEA HONG KONG")
        ]
        for pair in pairs {
            for gapMinutes in [0, 5, 30] {
                let existing = txn(base, merchant: pair.wallet, sender: "Wallet",
                    rawMessage: "Wallet \(pair.wallet) HKD 68.00")
                let candidate = txn(base.addingTimeInterval(Double(gapMinutes) * 60),
                    merchant: pair.bank, sender: "HSBC",
                    rawMessage: "HSBC \(pair.bank) 簽賬 HKD 68.00")
                XCTAssertEqual(try mergeOutcome(existing: existing, candidate: candidate),
                    .duplicate, "\(pair.wallet)/\(pair.bank) 相差 \(gapMinutes) 分鐘應該合併")
            }
            for gapMinutes in [31, 60] {
                let existing = txn(base, merchant: pair.wallet, sender: "Wallet",
                    rawMessage: "Wallet \(pair.wallet) HKD 68.00")
                let candidate = txn(base.addingTimeInterval(Double(gapMinutes) * 60),
                    merchant: pair.bank, sender: "HSBC",
                    rawMessage: "HSBC \(pair.bank) 簽賬 HKD 68.00")
                XCTAssertNil(try mergeOutcome(existing: existing, candidate: candidate),
                    "\(pair.wallet)/\(pair.bank) 相差 \(gapMinutes) 分鐘唔應該合併")
            }
        }
    }

    @MainActor
    func testR6BankFirstWalletLaterAndBackdatedCandidate() throws {
        // 銀行通知先入、Wallet 30 分鐘後先到：照合併，保留銀行嗰筆。
        let bankFirst = txn(base, merchant: "MCDONALD'S HK", sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00")
        let walletLater = txn(base.addingTimeInterval(30 * 60), merchant: "麥當勞",
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00")
        XCTAssertEqual(try mergeOutcome(existing: bankFirst, candidate: walletLater), .duplicate)
        XCTAssertEqual(bankFirst.merchant, "MCDONALD'S HK")

        // 捷徑日期早過已入帳嗰筆（補登）：時間差用絕對值，25 分鐘內合併、31 分鐘唔合併。
        let existing = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let backdated = txn(base.addingTimeInterval(-25 * 60), merchant: "MCDONALD'S HK",
            sender: "HSBC", rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00")
        XCTAssertEqual(try mergeOutcome(existing: existing, candidate: backdated), .duplicate)

        let existing2 = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let tooEarly = txn(base.addingTimeInterval(-31 * 60), merchant: "MCDONALD'S HK",
            sender: "HSBC", rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: existing2, candidate: tooEarly))
    }

    func testR6MerchantAliasSimilarityUnits() {
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("星巴克", "STARBUCKS COFFEE"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("港鐵", "MTR CORPORATION"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("淘寶", "TAOBAO.COM"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("惠康", "WELLCOME SUPERMARKET"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("百佳", "PARKNSHOP SUPERSTORE"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("宜家家居", "IKEA HONG KONG"))
        // 唔可以亂配：百老匯電器對百老匯院線、唔同商戶。
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("百老匯", "BROADWAY CIRCUIT"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("星巴克", "麥當勞"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("百佳", "惠康"))
    }

    // MARK: - 唔同商戶同金額（legacy 金額字串 bug 回歸）

    @MainActor
    func testR6DifferentMerchantsSameAmountWithinTenMinutesDoNotMerge() throws {
        // 兩邊原文都寫住 HKD 100.00、5 分鐘內、跨來源：以前俾
        // 「原文同一金額字串」證據食咗一筆，而家唔合併。
        let parknshop = txn(base, merchant: "百佳", amountMinor: 10000,
            category: .supermarket, sender: "Wallet",
            rawMessage: "Wallet 百佳 HKD 100.00")
        let wellcome = txn(base.addingTimeInterval(5 * 60), merchant: "惠康",
            amountMinor: 10000, category: .supermarket, sender: "HSBC",
            rawMessage: "HSBC 惠康 簽賬 HKD 100.00")
        XCTAssertNil(try mergeOutcome(existing: parknshop, candidate: wellcome))
        XCTAssertTrue(parknshop.note.isEmpty)

        // 同一 sender、唔同商戶、同金額：係兩筆消費，唔合併。
        let first = txn(base, merchant: "百佳", amountMinor: 10000,
            category: .supermarket, sender: "HSBC",
            rawMessage: "HSBC 百佳 簽賬 HKD 100.00")
        let second = txn(base.addingTimeInterval(5 * 60), merchant: "惠康",
            amountMinor: 10000, category: .supermarket, sender: "HSBC",
            rawMessage: "HSBC 惠康 簽賬 HKD 100.00")
        XCTAssertNil(try mergeOutcome(existing: first, candidate: second))

        // 同一張卡、唔同商戶、同金額：都係兩筆消費，唔合併。
        let cardFirst = txn(base, merchant: "百佳", amountMinor: 10000,
            category: .supermarket, sender: "HSBC", cardLast4: "1234",
            rawMessage: "HSBC 百佳 簽賬 HKD 100.00")
        let cardSecond = txn(base.addingTimeInterval(5 * 60), merchant: "莎莎",
            amountMinor: 10000, category: .beauty, sender: "Wallet", cardLast4: "1234",
            rawMessage: "Wallet 莎莎 HKD 100.00")
        XCTAssertNil(try mergeOutcome(existing: cardFirst, candidate: cardSecond))
    }

    // MARK: - 同商戶同金額真重複消費

    @MainActor
    func testR6LegitRepeatSameMerchantSameAmount() throws {
        // 同一 sender 再買同一商戶同一金額（OvernightD：10 分鐘內
        // 都計）：真重複消費，唔食。
        for gapMinutes in [1, 5, 10, 11, 20, 30, 60] {
            let existing = txn(base, merchant: "麥當勞", sender: "HSBC", cardLast4: "1234",
                rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
            let repeatPurchase = txn(base.addingTimeInterval(Double(gapMinutes) * 60),
                merchant: "麥當勞", sender: "HSBC", cardLast4: "1234",
                rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
            XCTAssertNil(try mergeOutcome(existing: existing, candidate: repeatPurchase),
                "同一 sender 相差 \(gapMinutes) 分鐘唔應該合併")
        }

        // OvernightD：同一 sender 10 分鐘內同商戶同金額係真重複
        // 消費，唔再當重複通知合併（以前 legacy 路徑無條件食咗）；
        // 跨來源 25 分鐘內照合併（點卡＋通知延遲）。
        let legacyExisting = txn(base, merchant: "麥當勞", sender: "HSBC",
            rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
        let legacyCandidate = txn(base.addingTimeInterval(5 * 60), merchant: "麥當勞",
            sender: "HSBC", rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: legacyExisting, candidate: legacyCandidate))

        let crossExisting = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let crossCandidate = txn(base.addingTimeInterval(25 * 60), merchant: "麥當勞",
            sender: "HSBC", rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00")
        XCTAssertEqual(try mergeOutcome(existing: crossExisting, candidate: crossCandidate),
            .duplicate)

        // 兩邊都冇 sender：alias 商戶 5 分鐘內合併（相近商戶係強證據），
        // 20 分鐘就冇跨來源證據，唔合併（防食真重複消費）。
        let noSenderExisting = txn(base, merchant: "麥當勞")
        let noSenderCandidate = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK")
        XCTAssertEqual(try mergeOutcome(existing: noSenderExisting, candidate: noSenderCandidate),
            .duplicate)

        let noSenderExisting2 = txn(base, merchant: "麥當勞")
        let noSenderCandidate2 = txn(base.addingTimeInterval(20 * 60), merchant: "MCDONALD'S HK")
        XCTAssertNil(try mergeOutcome(existing: noSenderExisting2, candidate: noSenderCandidate2))
    }

    // MARK: - 八達通增值三通知

    private func octopusRecord(
        source: String,
        createdAt: Date,
        status: TransactionStatus = .pending,
        legacyExpense: Bool = false
    ) -> LedgerTransaction {
        switch source {
        case "Wallet":
            return txn(createdAt, merchant: "八達通", amountMinor: 10000,
                direction: .transfer, category: .transport, status: status,
                fingerprint: "r6-oct-wallet", sender: "Wallet",
                rawMessage: "Wallet\nOctopus\nHK$100.00\nMox •••• 1234",
                destinationAccount: "八達通")
        case "Mox":
            if legacyExpense {
                // 舊紀錄：Mox「消費」誤判支出。
                return txn(createdAt, merchant: "Octopus", amountMinor: 10000,
                    direction: .expense, category: .transport, status: status,
                    accountName: "八達通", fingerprint: "r6-oct-mox-legacy",
                    sender: "Mox",
                    rawMessage: "Mox\nOCL*OCTOPUS 消費 HKD 100.00\n信用卡 •••• 1234")
            }
            return txn(createdAt, merchant: "八達通", amountMinor: 10000,
                direction: .transfer, category: .transport, status: status,
                fingerprint: "r6-oct-mox", sender: "Mox",
                rawMessage: "Mox\nOCL*OCTOPUS 消費 HKD 100.00\n信用卡 •••• 1234",
                destinationAccount: "八達通")
        default:
            return txn(createdAt, merchant: "八達通", amountMinor: 10000,
                direction: .transfer, category: .transport, status: status,
                fingerprint: "r6-oct-app", sender: "八達通",
                rawMessage: "八達通\n增值 +HK$100.00\n新餘額 HKD 250.50",
                destinationAccount: "八達通")
        }
    }

    @MainActor
    func testR6OctopusTripleAnyOrderWithThirtyMinuteSpread() throws {
        let sources = ["Wallet", "Mox", "八達通"]
        // 三個通知時間散開到啱啱 30 分鐘（0/15/30），到達次序逐個排列。
        let offsets: [TimeInterval] = [0, 15 * 60, 30 * 60]
        let orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        for order in orders {
            let (container, context) = try inMemoryContext()
            defer { _ = container }
            var kept: LedgerTransaction?
            for (position, sourceIndex) in order.enumerated() {
                let record = octopusRecord(
                    source: sources[sourceIndex],
                    createdAt: base.addingTimeInterval(offsets[sourceIndex]),
                    status: sources[sourceIndex] == "八達通" ? .confirmed : .pending)
                if position == 0 {
                    context.insert(record)
                    try context.save()
                    kept = record
                } else {
                    XCTAssertEqual(
                        TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: record),
                        .duplicate, "次序 \(order) 第 \(position) 筆應該合併")
                }
            }
            let all = try context.fetch(FetchDescriptor<LedgerTransaction>())
            XCTAssertEqual(all.count, 1, "次序 \(order) 應該剩一筆")
            XCTAssertEqual(kept?.direction, .transfer, "次序 \(order)")
            XCTAssertEqual(kept?.merchant, "八達通", "次序 \(order)")
            XCTAssertEqual(kept?.accountName, "信用卡", "次序 \(order)")
            XCTAssertEqual(kept?.destinationAccount, "八達通", "次序 \(order)")
            // 八達通 app 嗰筆已確認，合併後保留嗰筆都要已確認（任何次序）。
            XCTAssertEqual(kept?.status, .confirmed, "次序 \(order)")
        }
    }

    @MainActor
    func testR6OctopusTripleWithLegacyExpenseAnyPosition() throws {
        let sources = ["Wallet", "Mox", "八達通"]
        // Mox 嗰筆係舊式支出紀錄，排第一／中間／最後都要合併成一筆轉賬。
        for order in [[1, 0, 2], [0, 1, 2], [0, 2, 1]] {
            let (container, context) = try inMemoryContext()
            defer { _ = container }
            var kept: LedgerTransaction?
            for (position, sourceIndex) in order.enumerated() {
                let record = octopusRecord(
                    source: sources[sourceIndex],
                    createdAt: base.addingTimeInterval(Double(sourceIndex) * 60),
                    legacyExpense: sources[sourceIndex] == "Mox")
                if position == 0 {
                    context.insert(record)
                    try context.save()
                    kept = record
                } else {
                    XCTAssertEqual(
                        TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: record),
                        .duplicate, "次序 \(order) 第 \(position) 筆應該合併")
                }
            }
            XCTAssertEqual(kept?.direction, .transfer, "次序 \(order)")
            XCTAssertEqual(kept?.merchant, "八達通", "次序 \(order)")
            XCTAssertEqual(kept?.accountName, "信用卡", "次序 \(order)")
            XCTAssertEqual(kept?.destinationAccount, "八達通", "次序 \(order)")
        }
    }

    @MainActor
    func testR6OctopusSecondTopUpAndFareDoNotMerge() throws {
        // 45 分鐘後跨來源再增值同一金額：真第二次增值，唔合併。
        let firstTopUp = octopusRecord(source: "Wallet", createdAt: base)
        let secondTopUp = octopusRecord(source: "八達通",
            createdAt: base.addingTimeInterval(45 * 60))
        XCTAssertNil(try mergeOutcome(existing: firstTopUp, candidate: secondTopUp))

        // 同金額八達通扣賬（車費／消費）唔可以俾增值食咗，調轉都唔得。
        let topUp = octopusRecord(source: "Mox", createdAt: base)
        let fare = txn(base.addingTimeInterval(5 * 60), merchant: "八達通",
            amountMinor: 10000, direction: .expense, category: .transport,
            accountName: "八達通", sender: "八達通",
            rawMessage: "八達通扣賬 HK$100.00")
        XCTAssertNil(try mergeOutcome(existing: topUp, candidate: fare))
        XCTAssertEqual(topUp.direction, .transfer)

        let fareFirst = txn(base, merchant: "八達通", amountMinor: 10000,
            direction: .expense, category: .transport, accountName: "八達通",
            sender: "八達通", rawMessage: "八達通扣賬 HK$100.00")
        let topUpLater = octopusRecord(source: "Wallet",
            createdAt: base.addingTimeInterval(5 * 60))
        XCTAssertNil(try mergeOutcome(existing: fareFirst, candidate: topUpLater))
        XCTAssertEqual(fareFirst.direction, .expense)
    }

    // MARK: - 退款對消費

    @MainActor
    func testR6RefundVsPurchaseNeverMerge() throws {
        // 消費先、退款後（跨來源、alias、同金額）：唔合併，兩筆都要留。
        let purchase = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let refund = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK",
            direction: .income, sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 退款 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: purchase, candidate: refund))

        // 退款先、消費後：都唔合併。
        let refundFirst = txn(base, merchant: "MCDONALD'S HK", direction: .income,
            sender: "HSBC", rawMessage: "HSBC MCDONALD'S HK 退款 HKD 68.00")
        let purchaseLater = txn(base.addingTimeInterval(5 * 60), merchant: "麥當勞",
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: refundFirst, candidate: purchaseLater))

        // 退款對退款（同一筆退款兩個通知，跨來源 alias）：合併。
        let walletRefund = txn(base, merchant: "麥當勞", direction: .income,
            sender: "Wallet", rawMessage: "Wallet 麥當勞 退款 HKD 68.00")
        let bankRefund = txn(base.addingTimeInterval(20 * 60), merchant: "MCDONALD'S HK",
            direction: .income, sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 退款 HKD 68.00")
        XCTAssertEqual(try mergeOutcome(existing: walletRefund, candidate: bankRefund), .duplicate)

        // 同一 sender 20 分鐘後第二筆退款：真第二次退款，唔食。
        let firstRefund = txn(base, merchant: "麥當勞", direction: .income,
            sender: "HSBC", rawMessage: "HSBC 麥當勞 退款 HKD 68.00")
        let secondRefund = txn(base.addingTimeInterval(20 * 60), merchant: "麥當勞",
            direction: .income, sender: "HSBC",
            rawMessage: "HSBC 麥當勞 退款 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: firstRefund, candidate: secondRefund))
    }

    @MainActor
    func testR6RefundMatchingAliasTrashedFutureUnknownAndDouble() throws {
        // Alias 都配到，消費嗰筆標記已退款配對。
        do {
            let (container, context) = try inMemoryContext()
            defer { _ = container }
            let expense = txn(base, merchant: "麥當勞", status: .confirmed)
            context.insert(expense)
            try context.save()
            let refund = txn(base.addingTimeInterval(2 * 86_400), merchant: "MCDONALD'S HK",
                direction: .income)
            TransactionImporter.applyRefundMatching(context: context, transaction: refund)
            XCTAssertTrue(refund.note.contains("退款配對"), refund.note)
            XCTAssertTrue(expense.note.contains("已退款配對"), expense.note)

            // 同一筆消費唔俾第二個退款重複配對。
            let secondRefund = txn(base.addingTimeInterval(3 * 86_400), merchant: "麥當勞",
                direction: .income)
            TransactionImporter.applyRefundMatching(context: context, transaction: secondRefund)
            XCTAssertTrue(secondRefund.note.isEmpty, secondRefund.note)
        }

        // 兩筆同金額消費、兩個退款：逐個配，唔會兩個都配最新嗰筆。
        do {
            let (container, context) = try inMemoryContext()
            defer { _ = container }
            let older = txn(base, merchant: "莎莎", amountMinor: 19900,
                category: .beauty, status: .confirmed)
            let newer = txn(base.addingTimeInterval(86_400), merchant: "莎莎",
                amountMinor: 19900, category: .beauty, status: .confirmed)
            context.insert(older)
            context.insert(newer)
            try context.save()
            let refund1 = txn(base.addingTimeInterval(2 * 86_400), merchant: "SASA",
                amountMinor: 19900, direction: .income, category: .beauty)
            TransactionImporter.applyRefundMatching(context: context, transaction: refund1)
            XCTAssertTrue(refund1.note.contains("退款配對"))
            XCTAssertTrue(newer.note.contains("已退款配對"))
            XCTAssertFalse(older.note.contains("已退款配對"))
            let refund2 = txn(base.addingTimeInterval(3 * 86_400), merchant: "莎莎",
                amountMinor: 19900, direction: .income, category: .beauty)
            TransactionImporter.applyRefundMatching(context: context, transaction: refund2)
            XCTAssertTrue(refund2.note.contains("退款配對"))
            XCTAssertTrue(older.note.contains("已退款配對"))
        }

        // 垃圾桶入面嘅消費唔配；未知商戶對未知商戶唔配；部分退款唔配。
        do {
            let (container, context) = try inMemoryContext()
            defer { _ = container }
            context.insert(txn(base, merchant: "莎莎", amountMinor: 19900,
                category: .beauty, status: .confirmed, trashed: true))
            context.insert(txn(base, merchant: BankMessageParser.unknownMerchant,
                amountMinor: 5000, status: .confirmed))
            try context.save()
            let refund = txn(base.addingTimeInterval(86_400), merchant: "莎莎",
                amountMinor: 19900, direction: .income, category: .beauty)
            TransactionImporter.applyRefundMatching(context: context, transaction: refund)
            XCTAssertTrue(refund.note.isEmpty, refund.note)

            let unknownRefund = txn(base.addingTimeInterval(86_400),
                merchant: BankMessageParser.unknownMerchant, amountMinor: 5000,
                direction: .income)
            TransactionImporter.applyRefundMatching(context: context, transaction: unknownRefund)
            XCTAssertTrue(unknownRefund.note.isEmpty, unknownRefund.note)

            let partialRefund = txn(base.addingTimeInterval(86_400), merchant: "莎莎",
                amountMinor: 10000, direction: .income, category: .beauty)
            TransactionImporter.applyRefundMatching(context: context, transaction: partialRefund)
            XCTAssertTrue(partialRefund.note.isEmpty, partialRefund.note)

            // 唔同帳本唔配對。
            context.insert(txn(base, merchant: "豐澤", amountMinor: 88800,
                category: .shopping, status: .confirmed, ledgerName: "公司"))
            try context.save()
            let crossLedgerRefund = txn(base.addingTimeInterval(86_400), merchant: "FORTRESS",
                amountMinor: 88800, direction: .income, category: .shopping)
            TransactionImporter.applyRefundMatching(context: context, transaction: crossLedgerRefund)
            XCTAssertTrue(crossLedgerRefund.note.isEmpty, crossLedgerRefund.note)
        }

        // 未來嘅消費唔可以俾而家嘅退款配走；有舊消費就配舊嗰筆。
        do {
            let (container, context) = try inMemoryContext()
            defer { _ = container }
            let futureExpense = txn(base.addingTimeInterval(2 * 86_400), merchant: "莎莎",
                amountMinor: 19900, category: .beauty, status: .confirmed)
            context.insert(futureExpense)
            try context.save()
            let refund = txn(base, merchant: "莎莎", amountMinor: 19900,
                direction: .income, category: .beauty)
            TransactionImporter.applyRefundMatching(context: context, transaction: refund)
            XCTAssertTrue(refund.note.isEmpty, refund.note)
            XCTAssertFalse(futureExpense.note.contains("已退款配對"))

            let oldExpense = txn(base.addingTimeInterval(-5 * 86_400), merchant: "莎莎",
                amountMinor: 19900, category: .beauty, status: .confirmed)
            context.insert(oldExpense)
            try context.save()
            let refund2 = txn(base, merchant: "莎莎", amountMinor: 19900,
                direction: .income, category: .beauty)
            TransactionImporter.applyRefundMatching(context: context, transaction: refund2)
            XCTAssertTrue(refund2.note.contains("退款配對"))
            XCTAssertTrue(oldExpense.note.contains("已退款配對"))
            XCTAssertFalse(futureExpense.note.contains("已退款配對"))
        }
    }

    @MainActor
    func testR6RefundArrivingBeforePurchaseStillMatches() throws {
        // 退款通知早過消費通知入帳：消費入帳嗰陣補配對。
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let refund = txn(base, merchant: "MCDONALD'S HK", direction: .income,
            sender: "HSBC", rawMessage: "HSBC MCDONALD'S HK 退款 HKD 68.00")
        TransactionImporter.applyRefundMatching(context: context, transaction: refund)
        XCTAssertTrue(refund.note.isEmpty)
        context.insert(refund)
        try context.save()

        let purchase = txn(base.addingTimeInterval(-3600), merchant: "麥當勞",
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00")
        TransactionImporter.applyRefundMatching(context: context, transaction: purchase)
        XCTAssertTrue(refund.note.contains("退款配對"), refund.note)
        XCTAssertTrue(purchase.note.contains("已退款配對"), purchase.note)

        // 已配對嘅退款唔會再俾另一筆消費搶走。
        let anotherPurchase = txn(base.addingTimeInterval(-7200), merchant: "麥當勞",
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00")
        TransactionImporter.applyRefundMatching(context: context, transaction: anotherPurchase)
        XCTAssertFalse(anotherPurchase.note.contains("已退款配對"))
    }

    @MainActor
    func testR6RefundMatchingBeyondTwoHundredNewerRecords() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let target = txn(base, merchant: "莎莎", amountMinor: 19900,
            category: .beauty, status: .confirmed)
        context.insert(target)
        // 250 筆更新、唔同金額嘅紀錄：以前 prefix(200) 會擠走 target。
        for index in 0..<250 {
            context.insert(txn(base.addingTimeInterval(Double(index + 1) * 3600),
                merchant: "惠康", amountMinor: 1000 + index,
                category: .supermarket, status: .confirmed))
        }
        try context.save()
        let refund = txn(base.addingTimeInterval(300 * 3600), merchant: "SASA",
            amountMinor: 19900, direction: .income, category: .beauty)
        TransactionImporter.applyRefundMatching(context: context, transaction: refund)
        XCTAssertTrue(refund.note.contains("退款配對"), refund.note)
        XCTAssertTrue(target.note.contains("已退款配對"))
    }

    // MARK: - 待確認對已確認

    @MainActor
    func testR6PendingConfirmedMergeMatrix() throws {
        let combos: [(existing: TransactionStatus, candidate: TransactionStatus,
                      expected: TransactionStatus)] = [
            (.pending, .pending, .pending),
            (.confirmed, .pending, .confirmed),
            (.pending, .confirmed, .confirmed),
            (.confirmed, .confirmed, .confirmed)
        ]
        for combo in combos {
            let existing = txn(base, merchant: "麥當勞", status: combo.existing,
                sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00",
                needsReview: combo.existing == .pending)
            let candidate = txn(base.addingTimeInterval(20 * 60), merchant: "MCDONALD'S HK",
                status: combo.candidate, sender: "HSBC",
                rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
                needsReview: combo.candidate == .pending)
            XCTAssertEqual(try mergeOutcome(existing: existing, candidate: candidate), .duplicate,
                "\(combo.existing)/\(combo.candidate) 應該合併")
            XCTAssertEqual(existing.status, combo.expected,
                "\(combo.existing) + \(combo.candidate) 合併後應該係 \(combo.expected)")
            if combo.expected == .confirmed {
                XCTAssertFalse(existing.needsReview,
                    "\(combo.existing) + \(combo.candidate) 合併後唔應該再標待確認")
            }
        }
    }

    // MARK: - 信任商戶／門檻自動確認 × 合併

    @MainActor
    func testR6TrustedAutoConfirmMergeInteraction() throws {
        // 信任商戶用中文名：Wallet alias 寫法唔中信任名（現有設計，精確比對），
        // 先入待確認；銀行通知寫信任名自動確認，合併後保留嗰筆要變已確認。
        FeatureStore.trustedMerchants = ["麥當勞"]
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "MCDONALD'S HK", amountMinor: 6800, currencyCode: "HKD"))
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 6800, currencyCode: "HKD"))

        let existing = txn(base, merchant: "MCDONALD'S HK", status: .pending,
            sender: "Wallet", rawMessage: "Wallet MCDONALD'S HK HKD 68.00",
            needsReview: true)
        let autoConfirm = FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 6800, currencyCode: "HKD")
        let candidate = txn(base.addingTimeInterval(20 * 60), merchant: "麥當勞",
            status: autoConfirm ? .confirmed : .pending, sender: "HSBC",
            rawMessage: "HSBC 麥當勞 簽賬 HKD 68.00", needsReview: !autoConfirm)
        XCTAssertEqual(try mergeOutcome(existing: existing, candidate: candidate), .duplicate)
        XCTAssertEqual(existing.status, .confirmed)
        XCTAssertFalse(existing.needsReview)
    }

    @MainActor
    func testR6ThresholdAutoConfirmMergeInteraction() throws {
        // 門檻之後先開：第一個通知入咗待確認，第二個通知俾門檻自動確認，
        // 合併後保留嗰筆變已確認，唔使用戶再撳一次。
        FeatureStore.autoConfirmThresholdHKD = 100
        let existing = txn(base, merchant: "百佳",
            category: .supermarket, status: .pending, sender: "Wallet",
            rawMessage: "Wallet 百佳 HKD 68.00", needsReview: true)
        let autoConfirm = FeatureStore.shouldAutoConfirm(
            merchant: "PARKNSHOP", amountMinor: 6800, currencyCode: "HKD")
        XCTAssertTrue(autoConfirm)
        let candidate = txn(base.addingTimeInterval(20 * 60), merchant: "PARKNSHOP",
            category: .supermarket, status: autoConfirm ? .confirmed : .pending,
            sender: "HSBC", rawMessage: "HSBC PARKNSHOP 簽賬 HKD 68.00",
            needsReview: !autoConfirm)
        XCTAssertEqual(try mergeOutcome(existing: existing, candidate: candidate), .duplicate)
        XCTAssertEqual(existing.status, .confirmed)
        XCTAssertFalse(existing.needsReview)
    }

    // MARK: - 合併守衛：帳本／垃圾桶／指紋／貨幣／方向

    @MainActor
    func testR6MergeGuardsLedgerTrashedFingerprintCurrencyDirection() throws {
        // 唔同帳本唔合併（公司帳本嘅消費唔可以俾個人帳本食咗）。
        let personal = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00", ledgerName: "個人")
        let company = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK",
            sender: "HSBC", rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00",
            ledgerName: "公司")
        XCTAssertNil(try mergeOutcome(existing: personal, candidate: company))

        // 垃圾桶入面嘅紀錄唔做合併目標（alias 都唔得）。
        let trashed = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00", trashed: true)
        let afterTrash = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK",
            sender: "HSBC", rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: trashed, candidate: afterTrash))

        // 同指紋跳過（指紋去重喺匯入上層處理）。
        let sameFingerprint = txn(base, merchant: "麥當勞", fingerprint: "r6-same",
            sender: "Wallet", rawMessage: "Wallet 麥當勞 HKD 68.00")
        let duplicateFingerprint = txn(base.addingTimeInterval(60), merchant: "MCDONALD'S HK",
            fingerprint: "r6-same", sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: sameFingerprint, candidate: duplicateFingerprint))

        // 貨幣唔同（minor 數值相同都唔得）。
        let hkd = txn(base, merchant: "麥當勞", sender: "Wallet",
            rawMessage: "Wallet 麥當勞 HKD 68.00")
        let jpy = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK",
            currencyCode: "JPY", sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 簽賬 JPY 68")
        XCTAssertNil(try mergeOutcome(existing: hkd, candidate: jpy))

        // 收入對轉賬、轉賬對收入都唔合併。
        let income = txn(base, merchant: "麥當勞", direction: .income, sender: "Wallet",
            rawMessage: "Wallet 麥當勞 退款 HKD 68.00")
        let transfer = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK",
            direction: .transfer, sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 轉賬 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: income, candidate: transfer))

        let transferFirst = txn(base, merchant: "麥當勞", direction: .transfer,
            sender: "Wallet", rawMessage: "Wallet 麥當勞 轉賬 HKD 68.00")
        let incomeLater = txn(base.addingTimeInterval(5 * 60), merchant: "MCDONALD'S HK",
            direction: .income, sender: "HSBC",
            rawMessage: "HSBC MCDONALD'S HK 退款 HKD 68.00")
        XCTAssertNil(try mergeOutcome(existing: transferFirst, candidate: incomeLater))
    }

    // MARK: - 合併搜尋唔俾最新 50 筆擠走

    @MainActor
    func testR6MergeFindsPairBeyondFiftyNewerRecords() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let existing = txn(base, merchant: "百佳", amountMinor: 10000,
            category: .supermarket, sender: "Wallet",
            rawMessage: "Wallet 百佳 HKD 100.00")
        context.insert(existing)
        // 60 筆更新、同金額、唔同商戶嘅紀錄（原文都寫住金額）：
        // 以前 prefix(50) 擠走配對嗰筆，仲可能俾金額字串證據亂合併。
        let fillerMerchants = ["惠康", "莎莎", "豐澤", "萬寧"]
        var fillers: [LedgerTransaction] = []
        for index in 0..<60 {
            let filler = txn(base.addingTimeInterval(Double(index + 6) * 60),
                merchant: fillerMerchants[index % fillerMerchants.count],
                amountMinor: 10000, category: .supermarket, sender: "HSBC",
                rawMessage: "HSBC \(fillerMerchants[index % fillerMerchants.count]) 簽賬 HKD 100.00")
            fillers.append(filler)
            context.insert(filler)
        }
        try context.save()

        let candidate = txn(base.addingTimeInterval(5 * 60), merchant: "PARKNSHOP",
            amountMinor: 10000, category: .supermarket, sender: "HSBC",
            rawMessage: "HSBC PARKNSHOP 簽賬 HKD 100.00")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate),
            .duplicate)
        XCTAssertTrue(existing.note.contains("已合併重複通知"), existing.note)
        for filler in fillers {
            XCTAssertFalse(filler.note.contains("已合併重複通知"),
                "唔同商戶 \(filler.merchant) 唔應該俾合併")
        }
    }

    // MARK: - 未知／卡名商戶

    @MainActor
    func testR6UnknownAndCardNameMerchantMerge() throws {
        // 卡名商戶（「信用卡」）唔係真商戶名：跨來源合併後升級做真名。
        XCTAssertFalse(BankMessageParser.isRealMerchantName("信用卡"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("銀行"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("現金"))
        XCTAssertTrue(BankMessageParser.isRealMerchantName("百佳"))

        let cardName = txn(base, merchant: "信用卡", amountMinor: 10000,
            category: .other, sender: "HSBC", cardLast4: "1234",
            rawMessage: "HSBC 信用卡 簽賬 HKD 100.00", needsReview: true)
        let realName = txn(base.addingTimeInterval(20 * 60), merchant: "百佳",
            amountMinor: 10000, category: .supermarket, sender: "Wallet",
            cardLast4: "1234", rawMessage: "Wallet 百佳 HKD 100.00")
        XCTAssertEqual(try mergeOutcome(existing: cardName, candidate: realName), .duplicate)
        XCTAssertEqual(cardName.merchant, "百佳")
        XCTAssertEqual(cardName.category, .supermarket)
        XCTAssertFalse(cardName.needsReview)

        // 未知商戶對已知商戶、同一張卡、5 分鐘內：合併升級。
        let unknown = txn(base, merchant: BankMessageParser.unknownMerchant,
            amountMinor: 5000, category: .other, sender: "HSBC", cardLast4: "1234",
            rawMessage: "HSBC 消費 HKD 50.00", needsReview: true)
        let known = txn(base.addingTimeInterval(5 * 60), merchant: "百佳",
            amountMinor: 5000, category: .supermarket, sender: "Wallet",
            cardLast4: "1234", rawMessage: "Wallet 百佳 HKD 50.00")
        XCTAssertEqual(try mergeOutcome(existing: unknown, candidate: known), .duplicate)
        XCTAssertEqual(unknown.merchant, "百佳")

        // 未知對未知、同一 sender、20 分鐘：真重複消費保護，唔合併。
        let unknownFirst = txn(base, merchant: BankMessageParser.unknownMerchant,
            amountMinor: 5000, category: .other, sender: "HSBC",
            rawMessage: "HSBC 消費 HKD 50.00")
        let unknownSecond = txn(base.addingTimeInterval(20 * 60),
            merchant: BankMessageParser.unknownMerchant, amountMinor: 5000,
            category: .other, sender: "HSBC", rawMessage: "HSBC 消費 HKD 50.00")
        XCTAssertNil(try mergeOutcome(existing: unknownFirst, candidate: unknownSecond))
    }

    // MARK: - 疑似重複 badge／收據配對

    func testR6SuspectedDuplicatesAliasDirectionCurrency() {
        let original = txn(base, merchant: "麥當勞", status: .confirmed)
        let alias = txn(base.addingTimeInterval(3600), merchant: "MCDONALD'S HK",
            status: .confirmed)
        let refund = txn(base.addingTimeInterval(3600), merchant: "麥當勞",
            direction: .income, status: .confirmed)
        let otherCurrency = txn(base.addingTimeInterval(3600), merchant: "麥當勞",
            currencyCode: "USD", status: .confirmed)
        let transfer = txn(base.addingTimeInterval(3600), merchant: "麥當勞",
            direction: .transfer, status: .confirmed)

        // Alias 寫法都當疑似重複；退款／異幣／轉賬唔係重複消費。
        XCTAssertTrue(DuplicateDetector.hasSuspectedDuplicate(
            of: original, in: [original, alias]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(
            of: original, in: [original, refund]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(
            of: original, in: [original, otherCurrency]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(
            of: original, in: [original, transfer]))

        // 原始 API 唔傳貨幣／方向嗰陣維持舊行為（只睇商戶＋金額＋日期）。
        let found = DuplicateDetector.suspectedDuplicates(
            merchant: "MCDONALD'S HK", amountMinor: 6800, date: base,
            excludingFingerprint: alias.fingerprint, in: [original, alias])
        XCTAssertEqual(found.map { $0.fingerprint }, [original.fingerprint])
    }

    func testR6ReceiptMatcherIgnoresRefundIncome() {
        let expense = txn(base, merchant: "百佳", amountMinor: 10000,
            category: .supermarket, status: .confirmed, fingerprint: "r6-expense")
        let refund = txn(base, merchant: "百佳", amountMinor: 10000,
            direction: .income, category: .supermarket, status: .confirmed,
            fingerprint: "r6-refund")
        let transfer = txn(base, merchant: "百佳", amountMinor: 10000,
            direction: .transfer, category: .supermarket, status: .confirmed,
            fingerprint: "r6-transfer")
        let matches = ReceiptMatcher.matches(
            merchant: "百佳", amountMinor: 10000, currencyCode: "HKD",
            date: base, in: [refund, transfer, expense])
        XCTAssertEqual(matches.map { $0.fingerprint }, ["r6-expense"])

        // 草稿商戶未知嗰陣都唔列退款／轉賬。
        let unknownMatches = ReceiptMatcher.matches(
            merchant: BankMessageParser.unknownMerchant, amountMinor: 10000,
            currencyCode: "HKD", date: base, in: [refund, transfer, expense])
        XCTAssertEqual(unknownMatches.map { $0.fingerprint }, ["r6-expense"])
    }

    // MARK: - 訂閱自動產生 vs 銀行待確認（Hutchison -148 重複）

    private func generatedTxn(
        _ createdAt: Date,
        merchant: String = "Hutchison Telecom",
        amountMinor: Int = 14800,
        status: TransactionStatus = .pending,
        fingerprint: String = "recurring-rule-hutchison-2026-12"
    ) -> LedgerTransaction {
        let transaction = txn(createdAt, merchant: merchant,
            amountMinor: amountMinor, category: .subscription,
            status: status, fingerprint: fingerprint)
        transaction.sourceRaw = TransactionSource.manual.rawValue
        transaction.note = "定期交易自動產生"
        return transaction
    }

    @MainActor
    func testSubscriptionGeneratedAndBankPendingSameDayMergeBeyondThirtyMinutes() throws {
        let dayStart = Calendar.current.startOfDay(for: base)
        // 商戶寫法對照：規則名／銀行 descriptor／3HK／和記電訊都係同一商戶。
        XCTAssertTrue(DuplicateDetector.merchantsSimilar(
            "Hutchison Telecom", "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("3HK", "Hutchison Telecom"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("和記電訊", "HUTCHISON TELECOM"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("Hutchison Telecom", "CSL"))

        // 自動產生朝早入待確認，銀行通知下晝先到（隔 6.5 小時）：
        // 以前 30 分鐘窗漏合併變兩筆 -148，而家同日訂閱路徑合併。
        let generated = generatedTxn(dayStart.addingTimeInterval(9 * 3600))
        let bankTime = dayStart.addingTimeInterval(15.5 * 3600)
        let bank = txn(bankTime,
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, category: .other, sender: "Mox",
            cardLast4: "1234",
            rawMessage: "Mox HUTCHISON TELECOMMUNICATIONS 簽賬 HKD 148.00")
        XCTAssertEqual(try mergeOutcome(existing: generated, candidate: bank), .duplicate)
        XCTAssertEqual(generated.status, .pending)
        XCTAssertEqual(generated.createdAt, bankTime)
        XCTAssertEqual(generated.cardLast4, "1234")
        XCTAssertEqual(generated.sender, "Mox")
        XCTAssertTrue(generated.note.contains("定期交易自動產生"))
        XCTAssertTrue(generated.note.contains("已合併重複通知"))

        // 調轉次序：銀行待確認先入，自動產生 candidate 後到（產生器
        // 而家會行 mergeDuplicateIfNeeded），保留銀行嗰筆加訂閱標記。
        let bankFirst = txn(dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, category: .other, sender: "Mox",
            rawMessage: "Mox HUTCHISON 簽賬 HKD 148.00")
        let generatedLater = generatedTxn(dayStart.addingTimeInterval(15.5 * 3600))
        XCTAssertEqual(try mergeOutcome(existing: bankFirst, candidate: generatedLater),
            .duplicate)
        XCTAssertTrue(bankFirst.note.contains("定期交易自動產生"))
        XCTAssertTrue(bankFirst.note.contains("已合併重複通知"))

        // 銀行嗰筆俾信任商戶／門檻自動確認：合併後保留嗰筆變已確認。
        let generatedPending = generatedTxn(dayStart.addingTimeInterval(9 * 3600),
            fingerprint: "recurring-rule-hutchison-b")
        let bankConfirmed = txn(dayStart.addingTimeInterval(15.5 * 3600),
            merchant: "3HK", amountMinor: 14800, category: .other,
            status: .confirmed, sender: "Mox",
            rawMessage: "Mox 3HK 簽賬 HKD 148.00")
        XCTAssertEqual(try mergeOutcome(existing: generatedPending, candidate: bankConfirmed),
            .duplicate)
        XCTAssertEqual(generatedPending.status, .confirmed)
    }

    @MainActor
    func testSubscriptionSameDayMergeRejectsCashbackAndOtherNonDuplicates() throws {
        let dayStart = Calendar.current.startOfDay(for: base)
        let morning = dayStart.addingTimeInterval(9 * 3600)
        let afternoon = dayStart.addingTimeInterval(15.5 * 3600)

        // 回贈 +148 係收入：同日同額同商戶都唔可以俾訂閱支出食咗。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: txn(afternoon, merchant: "Hutchison Telecom",
                amountMinor: 14800, direction: .income, category: .other,
                sender: "Mox", rawMessage: "Mox 回贈 +HKD 148.00")))
        // 唔同日：下個月扣款唔合併。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: txn(afternoon.addingTimeInterval(86_400),
                merchant: "Hutchison Telecom", amountMinor: 14800,
                category: .other, sender: "Mox")))
        // 唔同金額（加價／另一計劃）：唔合併。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: txn(afternoon, merchant: "Hutchison Telecom",
                amountMinor: 15800, category: .other, sender: "Mox")))
        // 唔同商戶同額同日：唔合併。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: txn(afternoon, merchant: "CSL",
                amountMinor: 14800, category: .other, sender: "Mox")))
        // 未知商戶同額同日：證據唔夠，唔合併。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: txn(afternoon, merchant: BankMessageParser.unknownMerchant,
                amountMinor: 14800, category: .other, sender: "Mox")))
        // 兩邊都係自動產生（兩個同額訂閱）：唔合併。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: generatedTxn(afternoon,
                fingerprint: "recurring-rule-hutchison-2-2026-12")))
        // 唔同帳本：唔跨帳本合併。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: txn(afternoon, merchant: "Hutchison Telecom",
                amountMinor: 14800, category: .other, sender: "Mox",
                ledgerName: "公司")))
        // 轉賬同額同商戶隔幾個鐘：唔係訂閱扣款，唔合併。
        XCTAssertNil(try mergeOutcome(
            existing: generatedTxn(morning),
            candidate: txn(afternoon, merchant: "Hutchison Telecom",
                amountMinor: 14800, direction: .transfer, category: .other,
                sender: "Mox")))
    }

    @MainActor
    func testRecurringGeneratorDoesNotInsertWhenBankPendingAlreadyExistsToday() throws {
        let savedRules = FeatureStore.recurringRules
        let savedLedger = FeatureStore.currentLedger
        defer {
            FeatureStore.recurringRules = savedRules
            FeatureStore.currentLedger = savedLedger
        }
        FeatureStore.currentLedger = "個人"
        let (_, context) = try inMemoryContext()
        let now = Date()
        let bank = txn(now,
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, category: .other, sender: "Mox",
            rawMessage: "Mox HUTCHISON 簽賬 HKD 148.00")
        let cashback = txn(now, merchant: "Mox 回贈", amountMinor: 14800,
            direction: .income, category: .other, sender: "Mox",
            rawMessage: "Mox 回贈 +HKD 148.00")
        context.insert(bank)
        context.insert(cashback)
        try context.save()

        var rule = RecurringRule(merchant: "Hutchison Telecom", amountMinor: 14800)
        rule.frequencyRaw = "monthly"
        rule.nextDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        FeatureStore.recurringRules = [rule]

        RecurringGenerator.generateDue(context: context)
        var all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        // 銀行 -148 同回贈 +148 各一筆，冇多一筆自動產生 -148。
        XCTAssertEqual(all.count, 2)
        XCTAssertFalse(all.contains { $0.fingerprint.hasPrefix("recurring-") })
        XCTAssertTrue(bank.note.contains("已合併重複通知"))
        XCTAssertFalse(cashback.isTrashed)
        XCTAssertTrue(cashback.note.isEmpty)
        // 規則已推進下個週期，再行唔會再產生／再合併出新紀錄。
        XCTAssertTrue((FeatureStore.recurringRules.first?.nextDate ?? .distantPast) > now)
        RecurringGenerator.generateDue(context: context)
        all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.count, 2)
        XCTAssertFalse(cashback.isTrashed)
    }

    @MainActor
    func testSweepMergesExistingSubscriptionDuplicateAndLeavesCashback() throws {
        let savedRules = FeatureStore.recurringRules
        defer { FeatureStore.recurringRules = savedRules }
        FeatureStore.recurringRules = []
        let (_, context) = try inMemoryContext()
        let dayStart = Calendar.current.startOfDay(for: Date())
        let generated = generatedTxn(dayStart.addingTimeInterval(9 * 3600))
        let bank = txn(dayStart.addingTimeInterval(15.5 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            amountMinor: 14800, category: .other, sender: "Mox",
            rawMessage: "Mox HUTCHISON 簽賬 HKD 148.00")
        let cashback = txn(dayStart.addingTimeInterval(16 * 3600),
            merchant: "Hutchison Telecom", amountMinor: 14800,
            direction: .income, category: .other, sender: "Mox",
            rawMessage: "Mox 回贈 +HKD 148.00")
        context.insert(generated)
        context.insert(bank)
        context.insert(cashback)
        try context.save()

        // 修復之前已經入咗帳嗰對：開 app 行 generateDue 就清掃合併。
        RecurringGenerator.generateDue(context: context)
        XCTAssertTrue(generated.isTrashed)
        XCTAssertFalse(bank.isTrashed)
        XCTAssertEqual(bank.status, .pending)
        XCTAssertTrue(bank.note.contains("定期交易自動產生"))
        XCTAssertTrue(bank.note.contains("已合併重複通知"))
        // 回贈 +148 原封不動。
        XCTAssertFalse(cashback.isTrashed)
        XCTAssertTrue(cashback.note.isEmpty)
        // 再行一次唔會再郁任何一筆。
        RecurringGenerator.generateDue(context: context)
        XCTAssertFalse(bank.isTrashed)
        XCTAssertFalse(cashback.isTrashed)
    }

    @MainActor
    func testSweepKeepsConfirmedSideAndSkipsBothConfirmed() throws {
        let dayStart = Calendar.current.startOfDay(for: Date())

        // 自動產生已確認、銀行待確認：保留已確認嗰筆，銀行嗰筆入垃圾桶。
        let (_, context) = try inMemoryContext()
        let generatedConfirmed = generatedTxn(dayStart.addingTimeInterval(9 * 3600),
            status: .confirmed)
        let bankTime = dayStart.addingTimeInterval(15.5 * 3600)
        let bankPending = txn(bankTime, merchant: "3HK", amountMinor: 14800,
            category: .other, sender: "Mox",
            rawMessage: "Mox 3HK 簽賬 HKD 148.00")
        context.insert(generatedConfirmed)
        context.insert(bankPending)
        try context.save()
        TransactionImporter.mergeExistingSubscriptionDuplicates(context: context)
        XCTAssertFalse(generatedConfirmed.isTrashed)
        XCTAssertEqual(generatedConfirmed.status, .confirmed)
        XCTAssertEqual(generatedConfirmed.createdAt, bankTime)
        XCTAssertTrue(bankPending.isTrashed)

        // 兩邊都已確認：可能真係兩筆，唔自動郁。
        let (_, context2) = try inMemoryContext()
        let generated2 = generatedTxn(dayStart.addingTimeInterval(9 * 3600),
            status: .confirmed, fingerprint: "recurring-rule-hutchison-c")
        let bank2 = txn(dayStart.addingTimeInterval(15.5 * 3600),
            merchant: "3HK", amountMinor: 14800, category: .other,
            status: .confirmed, sender: "Mox",
            rawMessage: "Mox 3HK 簽賬 HKD 148.00")
        context2.insert(generated2)
        context2.insert(bank2)
        try context2.save()
        TransactionImporter.mergeExistingSubscriptionDuplicates(context: context2)
        XCTAssertFalse(generated2.isTrashed)
        XCTAssertFalse(bank2.isTrashed)
    }
}
