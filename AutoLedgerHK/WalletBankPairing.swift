import Foundation

/// Optional, local-only matching of two Shortcut captures. The importer checks
/// the ledger, exact minor units, currency and direction before calling us.
enum WalletBankPairing {
    static let settingKey = "walletBankPairing10s"
    static let cacheKey = "walletBankConsumedV1"
    static let marker = "銀包與銀行已配對"
    static let reviewMarker = "10 秒同額配對，請核對商戶"
    static let window: TimeInterval = 10

    private static let bankKeys: Set<String> = [
        "mox", "hsbc", "hangseng", "bochk", "bochk中銀", "scb", "dbs", "zabank",
        "bea", "dahsing", "chonghing", "fubon", "shacom", "chiyu", "ncb", "icbcasia",
        "ccbasia", "bocom", "winglung", "publicbank", "ocbc", "citi", "livi", "welab",
        "antbank", "fusionbank", "paobank", "airstar"
    ]

    static func isPair(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return (a == "wallet" && bankKeys.contains(b)) || (b == "wallet" && bankKeys.contains(a))
    }

    // Only the first capture survives in SwiftData. Keep a bounded list of
    // opaque identifiers so a replay of the second cannot consume another pair.
    // A hit is only valid while its original row is present in the same ledger.
    private struct Receipt: Codable {
        var first: String
        var second: String
        var expires: Date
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

    static func replayOwners(for fingerprint: String, store: UserDefaults) -> Set<String> {
        guard !fingerprint.isEmpty else { return [] }
        let key = BankMessageParser.fingerprint(for: fingerprint)
        return Set(receipts(store).compactMap { $0.second == key ? $0.first : nil })
    }

    static func contains(_ row: LedgerTransaction, in owners: Set<String>) -> Bool {
        !owners.isEmpty && owners.contains(owner(row))
    }

    static func remember(_ first: LedgerTransaction, _ second: LedgerTransaction, store: UserDefaults) {
        guard !first.fingerprint.isEmpty, !second.fingerprint.isEmpty else { return }
        var items = Array(receipts(store).suffix(127))
        items.append(Receipt(first: owner(first), second: BankMessageParser.fingerprint(for: second.fingerprint),
                             expires: Date().addingTimeInterval(86_400)))
        if let encoded = try? JSONEncoder().encode(items) {
            store.set(encoded, forKey: cacheKey)
        }
    }
}
