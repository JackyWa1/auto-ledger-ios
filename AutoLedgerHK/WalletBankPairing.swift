import Foundation

/// Optional, local-only matching of two Shortcut captures. The importer checks
/// the ledger, exact minor units, currency and direction before calling us.
enum WalletBankPairing {
    static let settingKey = "walletBankPairing10s"
    static let cacheKey = "walletBankConsumedV1"
    static let marker = "銀包與銀行已配對"
    static let rideMarker = "八達通拍卡與通知已配對"
    static let rideReviewMarker = "另有相近車費通知"
    static let reviewMarker = "10 秒同額配對，請核對商戶"
    // Keep history neutral once the user confirms a separate charge.
    static let subscriptionReviewMarker = "訂閱另有同額通知"
    static let window: TimeInterval = 10

    private static let bankKeys: Set<String> = [
        "mox", "hsbc", "hangseng", "bochk", "bochk中銀", "scb", "dbs", "zabank",
        "bea", "dahsing", "chonghing", "fubon", "shacom", "chiyu", "ncb", "icbcasia",
        "ccbasia", "bocom", "winglung", "publicbank", "ocbc", "citi", "livi", "welab",
        "antbank", "fusionbank", "paobank", "airstar"
    ]

    static func isBank(_ sender: String?) -> Bool {
        guard let sender else { return false }
        return bankKeys.contains(sender)
    }

    static func isPair(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return (a == "wallet" && bankKeys.contains(b)) || (b == "wallet" && bankKeys.contains(a))
    }

    // Only one row survives a merge, sometimes a generated subscription.
    // Bounded opaque IDs keep a replay from consuming another pair.
    // A hit is only valid while its original row is present in the same ledger.
    private struct Receipt: Codable {
        var first: String
        var second: String
        var expires: Date
        // Older receipts have no event time and remain exact-match only.
        var secondAt: Date?
        // Pre-split receipts and older app versions omit these fields.
        var scope: String?
        var split: Split?
    }

    private struct Split: Codable {
        let at: Date
        let part: String
    }

    // Retain only value types across deletion of the original SwiftData row.
    struct SplitSource {
        fileprivate let owner: String
        fileprivate let scope: String
        fileprivate let part: String
        fileprivate let at: Date
    }

    private static func scope(_ row: LedgerTransaction) -> String? {
        guard !row.isTrashed, row.amountMinor > 0, row.direction == .expense else { return nil }
        let ledger = FeatureStore.ledgerIdentityKey(row.ledgerName)
        let currency = CurrencyMinorUnits.normalizedCode(row.currencyCode)
        guard !ledger.isEmpty, !currency.isEmpty else { return nil }
        return BankMessageParser.fingerprint(for: "\(row.amountMinor)|\(currency.utf8.count)|\(currency)|\(ledger)")
    }

    static func splitSource(_ row: LedgerTransaction) -> SplitSource? {
        guard !row.fingerprint.isEmpty, row.createdAt.timeIntervalSince1970.isFinite,
              let scope = scope(row) else { return nil }
        let key = owner(row)
        return SplitSource(owner: key, scope: scope,
                           part: BankMessageParser.fingerprint(for: key + scope), at: row.createdAt)
    }

    // Preserve the original amount proof and expiry. As with exact fingerprint
    // replay, the first piece is the anchor. Splitting that piece moves it again.
    static func recordSplit(_ original: SplitSource?, first: LedgerTransaction, store: UserDefaults) {
        guard let original, let next = splitSource(first), original.at == next.at else { return }
        var items = receipts(store)
        var changed = false
        for i in items.indices {
            if let previous = items[i].split {
                guard previous.part == original.part else { continue }
            } else {
                guard items[i].first == original.owner,
                      items[i].scope == nil || items[i].scope == original.scope else { continue }
                items[i].scope = original.scope
            }
            items[i].split = Split(at: next.at, part: next.part)
            changed = true
        }
        if changed, let encoded = try? JSONEncoder().encode(items) {
            store.set(encoded, forKey: cacheKey)
        }
    }

    private static func owner(_ row: LedgerTransaction) -> String {
        BankMessageParser.fingerprint(for: "\(row.createdAt.timeIntervalSinceReferenceDate.bitPattern)|\(row.fingerprint)")
    }

    private static func receipts(_ store: UserDefaults) -> [Receipt] {
        guard let data = store.data(forKey: cacheKey),
              let items = try? JSONDecoder().decode([Receipt].self, from: data) else { return [] }
        let now = Date()
        return items.suffix(128).filter { $0.expires > now }
    }

    struct Replay {
        var owners: Set<String> = []
        fileprivate var splitParts: [Date: Set<String>] = [:]

        // Only perform an extra lookup on a matching, unexpired split
        // receipt. Never broaden the ordinary same-amount search.
        func hasLiveSplit(in window: ClosedRange<Date>,
                          fetch: (Date) -> [LedgerTransaction]) -> Bool {
            for (date, keys) in splitParts where window.contains(date) {
                if fetch(date).contains(where: { row in
                    guard let token = WalletBankPairing.splitSource(row) else { return false }
                    return keys.contains(token.part)
                }) { return true }
            }
            return false
        }
    }

    static func replay(for fingerprint: String, store: UserDefaults, candidate: LedgerTransaction? = nil,
                       previousMinuteFingerprint: String? = nil, capturedAt: Date? = nil) -> Replay {
        var result = Replay()
        guard !fingerprint.isEmpty else { return result }
        let items = receipts(store)
        guard !items.isEmpty else { return result }
        let key = BankMessageParser.fingerprint(for: fingerprint)
        let previous = previousMinuteFingerprint.flatMap {
            $0.isEmpty ? nil : BankMessageParser.fingerprint(for: $0)
        }
        for receipt in items {
            if receipt.second != key {
                guard let previous, receipt.second == previous,
                      let secondAt = receipt.secondAt, let capturedAt else { continue }
                let elapsed = capturedAt.timeIntervalSince(secondAt)
                guard elapsed >= 0 && elapsed <= 60 else { continue }
            }
            if let split = receipt.split {
                guard let candidate, let original = receipt.scope, original == scope(candidate) else { continue }
                result.splitParts[split.at, default: []].insert(split.part)
            } else {
                result.owners.insert(receipt.first)
            }
        }
        return result
    }

    static func replayOwners(for fingerprint: String, store: UserDefaults,
                             previousMinuteFingerprint: String? = nil, capturedAt: Date? = nil) -> Set<String> {
        replay(for: fingerprint, store: store, previousMinuteFingerprint: previousMinuteFingerprint,
               capturedAt: capturedAt).owners
    }

    static func contains(_ row: LedgerTransaction, in owners: Set<String>) -> Bool {
        !owners.isEmpty && owners.contains(owner(row))
    }

    static func remember(_ first: LedgerTransaction, _ second: LedgerTransaction, store: UserDefaults) {
        guard !first.fingerprint.isEmpty, !second.fingerprint.isEmpty else { return }
        var items = Array(receipts(store).suffix(127))
        items.append(Receipt(first: owner(first), second: BankMessageParser.fingerprint(for: second.fingerprint),
                             expires: Date().addingTimeInterval(86_400), secondAt: second.createdAt,
                             scope: scope(first)))
        if let encoded = try? JSONEncoder().encode(items) {
            store.set(encoded, forKey: cacheKey)
        }
    }
}
