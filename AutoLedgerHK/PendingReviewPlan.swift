import Foundation

/// Optional presentation choices. Never change transaction data on toggle.
enum LedgerOptions {
    static let reviewHints = "featurePendingReviewHintsEnabled"
    static let pendingFilters = "featurePendingFiltersEnabled"
    static let holdDuplicates = "featureHoldBatchDuplicatesEnabled"
    static let purchasePreview = "featureBudgetPurchasePreviewEnabled"
    static let starryCats = "featureStarryCatsEnabled"
}

/// Snapshot for a single render of the active ledger. Confirmed rows can be
/// evidence of a duplicate, but only pending rows are ever offered for posting.
struct PendingReviewPlan {
    enum Filter: Hashable { case all, review, duplicates }

    let pending: [LedgerTransaction]
    let counts: [ObjectIdentifier: Int]
    let batch: [LedgerTransaction]

    init(_ ledger: [LedgerTransaction], holdDuplicates: Bool, scanAll: Bool, previewLimit: Int = 2) {
        let queue = PendingQueue.ordered(ledger)
        let targets = scanAll || holdDuplicates ? queue : Array(queue.prefix(max(0, previewLimit)))
        let counts = targets.isEmpty ? [:] : DuplicateDetector.duplicateCounts(for: targets, in: ledger)
        self.pending = queue
        self.counts = counts
        self.batch = queue.filter {
            !$0.needsReview && (!holdDuplicates || counts[ObjectIdentifier($0), default: 0] == 0)
        }
    }

    func duplicateCount(_ transaction: LedgerTransaction) -> Int {
        counts[ObjectIdentifier(transaction), default: 0]
    }

    func rows(_ filter: Filter) -> [LedgerTransaction] {
        switch filter {
        case .all: return pending
        case .review: return pending.filter { $0.needsReview }
        case .duplicates: return pending.filter { duplicateCount($0) > 0 }
        }
    }
}

/// Advice is based on present evidence only. Older rows have a review flag,
/// not the parser's original reason. Never echo a merchant, card or raw text.
enum PendingReviewHint: CaseIterable {
    case subscriptionEcho, amountOnly, matchedSubscription, transfer, credit, merchant, general
    case fare, fareCredit, reload, similarFare

    static func hint(for row: LedgerTransaction) -> Self? {
        guard !row.isTrashed, row.status == .pending, row.needsReview else { return nil }
        if !row.note.isEmpty {
            if row.direction == .expense && row.source == .shortcut
                && TransactionImporter.noteHasMarker(row.note, WalletBankPairing.subscriptionReviewMarker) {
                return .subscriptionEcho
            }
            let match = TransactionImporter.SubscriptionNote(row.note)
            if match.amountOnly { return .amountOnly }
            if match.paired { return .matchedSubscription }
            if row.source == .shortcut, row.direction == .expense, row.accountName == "八達通",
               row.category == .transport || BankMessageParser.isTransitMerchant(row.merchant),
               TransactionImporter.noteHasMarker(row.note, WalletBankPairing.rideReviewMarker) {
                return .similarFare
            }
        }
        // Use the fields on the current row. A receipt may have been
        // corrected since import, or its notification may have been erased.
        if row.source == .shortcut, row.currencyCode == "HKD" {
            if row.category == .transport, row.direction == .transfer, row.destinationAccount == "八達通",
               row.merchant == "八達通" {
                return .reload
            }
            if row.accountName == "八達通",
               (row.category == .transport && row.merchant == "八達通")
                || BankMessageParser.isTransitMerchant(row.merchant) {
                if row.direction == .expense { return .fare }
                if row.direction == .income { return .fareCredit }
            }
        }
        switch row.direction {
        case .transfer: return .transfer
        case .income: return .credit
        case .expense:
            return BankMessageParser.isRealMerchantName(row.merchant) ? .general : .merchant
        }
    }

    var message: (zh: String, en: String) {
        switch self {
        case .subscriptionEcho:
            return ("有筆同額訂閱已經配對。請查吓實際扣咗幾多次。", "A matched subscription has the same amount. Check how many times you were charged.")
        case .amountOnly:
            return ("銀包同銀行喺 10 秒內報咗同一金額。請核對商戶同時間。", "Wallet and bank amounts matched within 10 seconds. Check the merchant and time.")
        case .matchedSubscription:
            return ("呢筆已配對訂閱。請核對今期金額同付款戶口。", "Subscription matched. Check this period’s charge and payment account.")
        case .similarFare:
            return ("附近時間有另一筆同額車費。請核對拍卡紀錄，睇吓實際扣咗幾次。", "Another fare for the same amount was recorded around this time. Check how many times you were charged.")
        case .fare:
            return ("請核對付款戶口同八達通實扣車費，留意唔好填咗餘額。", "Check the payment account and fare in your Octopus history. The balance is separate.")
        case .fareCredit:
            return ("如屬車費退款，請核對實收金額，部分退款可能少過原車費。", "For a fare refund, check the amount received. A partial refund can be less than the fare.")
        case .reload:
            return ("請分開核對增值同車費。增值係轉帳，車費先計支出。", "Check the top-up and fare separately. The top-up is a transfer. Only the fare counts as spending.")
        case .transfer:
            return ("請核對轉出同轉入戶口，避免將轉帳當成消費。", "Check the sending and receiving accounts to avoid counting a transfer as spending.")
        case .credit:
            return ("請核對入帳來源，分清係收入、退款定轉帳。", "Check whether this credit is income, a refund or a transfer.")
        case .merchant:
            return ("未能確定商戶。請對照收據或付款通知。", "Merchant unclear. Check the receipt or payment notification.")
        case .general:
            return ("請對照原本嘅付款紀錄，核對金額同分類。", "Compare the amount and category with the original payment record.")
        }
    }
}
