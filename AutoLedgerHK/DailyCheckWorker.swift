import Foundation
import CryptoKit
import SwiftData

/// Local-only review metadata, separate from transaction notes and exported backups.
struct SmartCheckHistory: Codable, Sendable {
    var reviewed: Set<String> = []
    var requests: [String: Date] = [:]

    static func key(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).base64EncodedString()
    }

    static func reviewKey(_ finding: SmartCheck.Finding) -> String {
        key(Data(finding.id.utf8))
    }
}

/// Plain display values only. Never retain a SwiftData model from the worker
/// or copy receipt images, notes or bank messages into the UI snapshot.
struct SmartCheckRecord: Sendable {
    let id: PersistentIdentifier
    let fingerprint: String
    let merchant: String
    let accountName: String
    let createdAt: Date
    let amount: Int
    let currency: String
    let sign: String
    let source: TransactionSource

    init(_ row: LedgerTransaction) {
        id = row.persistentModelID
        fingerprint = row.fingerprint
        merchant = row.merchant
        accountName = row.accountName
        createdAt = row.createdAt
        amount = row.amountMinor
        currency = row.currencyCode
        sign = row.direction == .expense ? "-" : row.direction == .income ? "+" : ""
        source = row.source
    }

    var formattedAmount: String { sign + LedgerTransaction.format(amountMinor: amount, currencyCode: currency) }
}

struct SmartCheckSnapshot: Sendable {
    var digest: MeowneysDailyDigest?
    var widgetDetails: DailyCatsDetails?
    var report = SmartCheck.Report()
    var records: [String: SmartCheckRecord] = [:]
    var open: [SmartCheck.Finding] = []
    var reviewed: [SmartCheck.Finding] = []
    var spend: Int? = 0

    init() {}

    init(_ transactions: [LedgerTransaction], history: SmartCheckHistory, subscriptions: Bool,
         ledger: String, hidden: [String], now: Date) throws {
        var visibility: [String: Bool] = [:]
        func visible(_ account: String) -> Bool {
            if hidden.isEmpty { return true }
            if let cached = visibility[account] { return cached }
            let allowed = !AccountBalanceCalculator.isHiddenAccount(account, hiddenAccounts: hidden)
            visibility[account] = allowed
            return allowed
        }
        var rules = Set<[String]>()
        if subscriptions {
            for rule in FeatureStore.recurringRules where rule.enabled && rule.isExpenseRule && rule.amountMinor > 0 {
                let account = rule.accountName.isEmpty ? "信用卡" : rule.accountName
                guard visible(account), FeatureStore.ledgerMatches(rule.ledgerName ?? ledger, ledger) else { continue }
                rules.insert([SubscriptionRadar.normalizedMerchant(rule.merchant),
                              CurrencyMinorUnits.normalizedCode(rule.currencyCode),
                              AccountBalanceCalculator.accountIdentityKey(account)])
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let scope = Data(FeatureStore.ledgerIdentityKey(ledger).utf8)
        let start = Calendar.current.date(byAdding: .day, value: -120, to: now) ?? .distantPast
        let oldest = min(start, history.requests.values.min() ?? start)
        var rows: [SmartCheck.Entry] = []
        // Reuse the worker's visible rows. Never expose hidden accounts through
        // a second, unfiltered widget query. Exclude older shortcut history.
        var confirmedForWidget: [LedgerTransaction] = []
        var pendingForWidget = 0
        var latestShortcut: Date?
        var names: [String: String] = [:]
        var accounts: [String: String] = [:]
        var previous: [(date: Date, minor: Int)] = []
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let week = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        for tx in transactions {
            try Task.checkCancellation()
            guard !tx.isTrashed, tx.createdAt <= now, tx.amountMinor > 0 else { continue }
            let shortcut = tx.source == .shortcut
            let outside = tx.createdAt < oldest && (!shortcut || tx.createdAt <= (latestShortcut ?? .distantPast))
            if outside && history.requests.isEmpty { continue }
            guard !tx.fingerprint.hasPrefix("checklist-test-"),
                  FeatureStore.ledgerMatches(tx.ledgerName, ledger),
                  visible(tx.accountName), visible(tx.destinationAccount) else { continue }
            guard let encoded = try? encoder.encode(tx.persistentModelID) else { continue }
            let id = SmartCheckHistory.key(scope + encoded)
            if outside && history.requests[id] == nil { continue }
            if tx.createdAt >= start {
                if tx.status == .confirmed { confirmedForWidget.append(tx) }
                if tx.status == .pending { pendingForWidget += 1 }
            }
            if shortcut { latestShortcut = max(latestShortcut ?? .distantPast, tx.createdAt) }
            if tx.createdAt >= week, tx.direction == .expense, tx.status == .confirmed {
                let converted = FeatureStore.convertedMinor(for: tx)
                if tx.createdAt < today {
                    previous.append((tx.createdAt, converted))
                } else if let total = spend {
                    let sum = total.addingReportingOverflow(converted)
                    spend = sum.overflow ? nil : sum.partialValue
                }
            }
            let name = names[tx.merchant] ?? (BankMessageParser.isRealMerchantName(tx.merchant)
                ? SubscriptionRadar.normalizedMerchant(tx.merchant) : "")
            names[tx.merchant] = name
            let currency = CurrencyMinorUnits.normalizedCode(tx.currencyCode)
            let account = accounts[tx.accountName] ?? AccountBalanceCalculator.accountIdentityKey(tx.accountName)
            accounts[tx.accountName] = account
            let details = tx.merchant + " " + tx.note + " " + BankMessageParser.paymentTextForReview(tx.rawMessage)
            let card = tx.cardLast4?.trimmingCharacters(in: .whitespacesAndNewlines)
            let isSub = subscriptions && (tx.category == .subscription || rules.contains([name, currency, account]))
            let row = SmartCheck.Entry(
                id: id, date: tx.createdAt, amount: tx.amountMinor, currency: currency,
                merchantKey: name, accountKey: account, expense: tx.direction == .expense,
                income: tx.direction == .income, confirmed: tx.status == .confirmed,
                shortcut: shortcut, subscription: isSub,
                topUp: tx.direction == .expense && SmartCheck.isTopUp(details),
                refundCredit: tx.direction == .income && SmartCheck.isRefundCredit(details),
                card: card?.count == 4 ? card : nil)
            rows.append(row)
            records[id] = SmartCheckRecord(tx)
        }
        try Task.checkCancellation()
        report = SmartCheck.scan(rows, requests: history.requests, now: now)
        try Task.checkCancellation()
        for finding in report.findings {
            if history.reviewed.contains(SmartCheckHistory.reviewKey(finding)) {
                reviewed.append(finding)
            } else {
                open.append(finding)
            }
        }
        digest = MeowneysDailyDigest(day: today, currency: FeatureStore.displayCurrency,
            spending: spend, entries: report.todayCount, expenses: report.todayExpenses.count,
            openChecks: open.count,
            previousWeekAverage: MeowneysDailyDigest.weeklyAverage(previous, now: now, calendar: calendar))
        guard !FeatureStore.faceIDEnabled, !FeatureStore.hideBalances, let digest else { return }
        try Task.checkCancellation()
        let figures = WidgetSnapshot.figures(transactions: confirmedForWidget, reference: now, calendar: calendar)
        widgetDetails = DailyCatsDetails(day: today, currency: digest.currency, pending: pendingForWidget,
            categories: figures.categories.filter { $0.minor > 0 }.prefix(4).map {
                DailyCatsDetails.Category(name: $0.name, nameEn: $0.nameEn, minor: $0.minor)
            }, recent: figures.recentItems.prefix(3).map {
                DailyCatsDetails.Recent(merchant: $0.merchant, minor: $0.minor, date: $0.date,
                    category: $0.category, categoryEn: $0.categoryEn, direction: $0.direction)
            })
    }
}

/// An immutable request. Check the same scope at publication so an old
/// account, a previous day or an earlier privacy setting cannot win a race.
struct DailyCheckScope: Equatable, Sendable {
    let ledger: String
    let hidden: [String]
    let currency: String
    let day: Date
    let reviews: Data?
    let rates: Data?
    let rules: Data?
    let subscriptions: Bool
    let masked: Bool
    let locked: Bool

    @MainActor static func current() -> Self {
        let defaults = UserDefaults.standard
        return Self(ledger: FeatureStore.currentLedger, hidden: FeatureStore.hiddenAccounts,
                    currency: FeatureStore.displayCurrency, day: Calendar.current.startOfDay(for: Date()),
                    reviews: defaults.data(forKey: "smartCheckV1"), rates: defaults.data(forKey: "exchangeRates"),
                    rules: defaults.data(forKey: "recurringRules"), subscriptions: FeatureStore.featureSubscriptionsEnabled,
                    masked: FeatureStore.hideBalances, locked: FeatureStore.faceIDEnabled)
    }
}

/// A fresh, read-only context on this actor's executor sees committed changes.
/// All fetches and model accesses finish here before returning value types.
actor DailyCheckWorker {
    func load(container: ModelContainer, scope: DailyCheckScope) throws -> SmartCheckSnapshot {
        try Task.checkCancellation()
        let history = scope.reviews.flatMap { try? JSONDecoder().decode(SmartCheckHistory.self, from: $0) }
            ?? SmartCheckHistory()
        let now = Date()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        // Old shortcut activity and outstanding refund tracking can predate
        // the ordinary 120-day window. Keep these records eligible.
        let start = Calendar.current.date(byAdding: .day, value: -120, to: now) ?? .distantPast
        let shortcut = TransactionSource.shortcut.rawValue
        var descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { !$0.isTrashed && ($0.createdAt >= start || $0.sourceRaw == shortcut) }
        )
        if !history.requests.isEmpty {
            descriptor.predicate = #Predicate<LedgerTransaction> { !$0.isTrashed }
        }
        descriptor.propertiesToFetch = [
            \.createdAt, \.amountMinor, \.hkdMinor, \.currencyCode, \.directionRaw, \.merchant,
            \.categoryRaw, \.customCategoryName, \.fingerprint, \.statusRaw, \.ledgerName, \.isTrashed, \.accountName,
            \.destinationAccount, \.sourceRaw, \.cardLast4, \.note, \.rawMessage
        ]
        let rows = try context.fetch(descriptor)
        return try SmartCheckSnapshot(rows, history: history, subscriptions: scope.subscriptions,
                                      ledger: scope.ledger, hidden: scope.hidden, now: now)
    }
}
