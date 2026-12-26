import Foundation
import CryptoKit

/// Shared between the app and the Today widget. Never includes a transaction,
/// account, receipt, merchant, ledger name or unredacted bank message.
struct MeowneysDailyDigest: Codable, Equatable {
    static let storageKey = "meowneys.dailyDigest.v1"
    static let restrictedKey = "meowneys.dailyDigest.restricted.v1"
    // Keep the 4.1.206 kind tied to its configuration, including Private.
    static let widgetKind = "MeowneysDailyWidget"
    static let standardKind = "MeowneysDailyStandard"
    static let widgetKinds = [standardKind, widgetKind]
    static let route = "smartcheck"
    static let notificationID = "daily-check-2100"
    static let reminderKey = "dailyCheckReminder"
    static let reminderHour = 21

    let day: Date
    let currency: String
    let spending: Int?
    let entries: Int
    let expenses: Int
    let openChecks: Int
    let previousWeekAverage: Int?

    /// Ignore today's incomplete day. Include zero-spend days in the denominator,
    /// but require records on at least three different days before comparing.
    static func weeklyAverage(_ purchases: [(date: Date, minor: Int)], now: Date,
                              calendar: Calendar = .current) -> Int? {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -7, to: today) else { return nil }
        var total = 0
        var active = Set<Date>()
        for item in purchases where item.date >= start && item.date < today && item.minor > 0 {
            let sum = total.addingReportingOverflow(item.minor)
            guard !sum.overflow else { return nil }
            total = sum.partialValue
            active.insert(calendar.startOfDay(for: item.date))
        }
        guard active.count >= 3 else { return nil }
        return total / 7 + (total % 7 >= 4 ? 1 : 0)
    }

    var change: Int? {
        guard let amount = spending, let average = previousWeekAverage,
              amount >= 0, average > 0 else { return nil }
        return amount - average
    }

    /// Missing or damaged data, new day and changes of currency all need a refresh.
    static func read(_ data: Data?, now: Date, currency: String, hidden: Bool,
                     calendar: Calendar = .current) -> Self? {
        guard !hidden, let data, data.count < 2048,
              let item = try? JSONDecoder().decode(Self.self, from: data),
              item.day == calendar.startOfDay(for: now),
              item.currency == currency, !currency.isEmpty, currency.utf8.count <= 8,
              item.entries >= 0, item.expenses >= 0, item.expenses <= item.entries,
              item.openChecks >= 0, (item.spending ?? 0) >= 0,
              (item.previousWeekAverage ?? 0) >= 0 else { return nil }
        return item
    }

    static func canNotify(optedIn: Bool, master: Bool, authorized: Bool) -> Bool {
        optedIn && master && authorized
    }
}

/// Both targets read these fields directly from their SwiftData model.
/// Compare the original money, even when different amounts convert to the
/// same display value. Exclude receipts, messages, notes and mutable status.
protocol LedgerWidgetPayment {
    var amountMinor: Int { get }
    var hkdMinor: Int { get }
    var currencyCode: String { get }
    var directionRaw: String { get }
    var merchant: String { get }
    var categoryRaw: String { get }
    var customCategoryName: String { get }
    var accountName: String { get }
    var destinationAccount: String { get }
    var ledgerName: String { get }
    var sourceRaw: String { get }
    var cardLast4: String? { get }
}

extension LedgerWidgetPayment {
    func widgetPaymentRevision<ID: Encodable>(for id: ID) -> String? {
        guard let row = LedgerWidgetPrivacy.actionReference(id) else { return nil }
        let fields = ["widget-payment-v1", row, String(amountMinor), String(hkdMinor),
                      currencyCode, directionRaw, merchant, categoryRaw, customCategoryName,
                      accountName, destinationAccount, ledgerName, sourceRaw, cardLast4 ?? ""]
        // Oversized imported text is reviewable in the app. Do not copy a
        // partial value (or large JSON) into a widget request.
        guard fields.allSatisfy({ $0.utf8.count <= 16_384 }),
              let data = try? JSONEncoder().encode(fields) else { return nil }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }
}

/// The original four-page widget and Daily cats share the app lock and
/// balance mask. The Daily cats eye is an additional, independent choice.
/// A fresh write is required after an upgrade, a reset or a private session.
enum LedgerWidgetPrivacy {
    static let readyKey = "meowneys.ledgerWidget.ready.v1"
    static let revisionKey = "meowneys.widgets.revision.v1"
    static let localScopeKey = "meowneys.widgets.localScope.v1"

    // Only an opaque revision crosses into the widget group. Rotate on
    // account/currency changes and after concealment, even on A → B → A.
    static func revision(in group: UserDefaults?) -> String? {
        guard let value = group?.object(forKey: revisionKey) as? String,
              value.utf8.count == 36, UUID(uuidString: value) != nil else { return nil }
        return value
    }

    // Use the same opaque row ID across the rendered button and the
    // refreshed snapshot. Never pass a transaction or its text here.
    static func actionReference<ID: Encodable>(_ id: ID?) -> String? {
        guard let id else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(id), data.count <= 1024 else { return nil }
        return data.base64EncodedString()
    }

    // A pending row can change in place without a new ID or ledger.
    // Bind the action to the displayed values. Only the opaque digest,
    // never the displayed text or amount, goes into the intent parameter.
    static func displayReference<ID: Encodable>(
        _ id: ID?, minor: Int, merchant: String, direction: String,
        category: String, categoryEn: String, paymentRevision: String? = nil
    ) -> String? {
        guard let row = actionReference(id) else { return nil }
        var fields = ["widget-display-v1", row, String(minor), merchant, direction,
                      category, categoryEn]
        if let paymentRevision {
            guard paymentRevision.utf8.count == 44,
                  Data(base64Encoded: paymentRevision)?.count == 32 else { return nil }
            fields.append(paymentRevision)
        }
        guard let data = try? JSONEncoder().encode(fields) else { return nil }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }

    static func isCurrent(_ id: String?, in group: UserDefaults?) -> Bool {
        guard let id else { return false }
        return id == revision(in: group)
    }

    @discardableResult
    static func prepare(scope: String, in group: UserDefaults, local: UserDefaults) -> Bool {
        let last = local.dictionary(forKey: localScopeKey)
        if let id = revision(in: group), last?["revision"] as? String == id,
           last?["scope"] as? String == scope { return false }
        conceal(in: group)
        for key in snapshotKeys { local.removeObject(forKey: key) }
        local.set(true, forKey: "widgetHideBalances")
        let next = UUID().uuidString
        local.set(["scope": scope, "revision": next], forKey: localScopeKey)
        group.set(next, forKey: revisionKey)
        return true
    }

    static let kind = "AutoLedgerWidget"
    static let snapshotKeys = [
        "widgetTodayExpenseMinor", "widgetWeekExpenseMinor", "widgetMonthExpenseMinor",
        "widgetBudgetMinor", "widgetPendingCount", "widgetRecentMerchant",
        "widgetRecentExpenseMinor", "widgetPendingItemsJSON", "widgetRecentItemsJSON",
        "widgetCategoriesJSON", "widgetSnapshotDay"
    ]

    // NSNumber(0) and NSNumber(1) can bridge to Bool on Apple platforms.
    // Accept only flags written as real booleans, never a damaged number.
    static func flag(_ group: UserDefaults, _ key: String) -> Bool? {
        guard let raw = group.object(forKey: key) as? NSNumber,
              String(cString: raw.objCType) == "c" else { return nil }
        return raw.boolValue
    }

    static func canDisplay(_ group: UserDefaults?) -> Bool {
        guard let group, revision(in: group) != nil, flag(group, readyKey) == true else { return false }
        return DailyCatsPage.canToggle(group, privateMode: false)
    }

    // Keep navigation, the independent Daily cats preference and actions
    // already accepted before locking. No change to the transaction store.
    static func conceal(in group: UserDefaults) {
        group.removeObject(forKey: revisionKey)
        group.set(false, forKey: readyKey)
        group.set(true, forKey: MeowneysDailyDigest.restrictedKey)
        group.set(true, forKey: "widgetHideBalances")
        for key in snapshotKeys + [MeowneysDailyDigest.storageKey, DailyCatsDetails.key] {
            if group.object(forKey: key) != nil { group.removeObject(forKey: key) }
        }
    }

    static func finishPublication(in group: UserDefaults) {
        if revision(in: group) == nil { group.set(UUID().uuidString, forKey: revisionKey) }
        group.set(false, forKey: MeowneysDailyDigest.restrictedKey)
        group.set(true, forKey: readyKey)
    }
}

/// No amounts or counts are carried in any fallback state.
enum DailyWidgetContent: Equatable {
    case loading, restricted, unavailable, waiting, summary(MeowneysDailyDigest)

    static func read(group: UserDefaults?, privateMode: Bool, now: Date,
                     supportedCurrency: (String) -> Bool) -> Self {
        guard !privateMode else { return .restricted }
        guard let group else { return .unavailable }
        let restricted = LedgerWidgetPrivacy.flag(group, MeowneysDailyDigest.restrictedKey)
        let hidden = LedgerWidgetPrivacy.flag(group, "widgetHideBalances")
        if restricted == true || hidden == true || DailyCatsPage.hidden(group) { return .restricted }
        guard restricted == false, hidden == false else { return .waiting }
        guard let currency = group.string(forKey: "widgetDisplayCurrency"), supportedCurrency(currency),
              let digest = MeowneysDailyDigest.read(group.data(forKey: MeowneysDailyDigest.storageKey),
                  now: now, currency: currency, hidden: false) else { return .waiting }
        return .summary(digest)
    }

    /// An account can be hidden or a transaction removed while WidgetKit
    /// still holds a timeline for this same ledger. A mismatch invalidates
    /// the old view. Never combine a newer total with the previous panels.
    func checkedForDisplay(group: UserDefaults?, details: DailyCatsDetails?, now: Date,
                           supportedCurrency: (String) -> Bool) -> Self {
        guard case .summary = self else { return self }
        let current = Self.read(group: group, privateMode: false, now: now,
                                supportedCurrency: supportedCurrency)
        guard current == self else { return current == .restricted ? .restricted : .waiting }
        if let details, DailyCatsDetails.read(group, content: self, now: now, privateMode: false) != details {
            return .waiting
        }
        return self
    }

    func refreshDate(now: Date, midnight: Date) -> Date {
        // A cold-start read can race the app's first snapshot. Request another
        // read before midnight, subject to the system's timeline budget.
        self == .waiting ? min(midnight, now.addingTimeInterval(15 * 60)) : midnight
    }
}

/// Separate from the original ledger widget and its transaction action queue.
enum DailyCatsPage: Int, CaseIterable, Identifiable {
    case summary = 0, pending, categories, recent
    var id: Int { rawValue }
    static let hideKey = "meowneys.dailyCats.hide.v1"
    static func key(custom: Bool) -> String {
        custom ? "meowneys.dailyCats.custom.page" : "meowneys.dailyCats.standard.page"
    }

    static func read(_ group: UserDefaults?, custom: Bool) -> Self {
        guard let number = group?.object(forKey: key(custom: custom)) as? NSNumber,
              String(cString: number.objCType) != "c",
              let index = Int(exactly: number.doubleValue) else { return .summary }
        return Self(rawValue: index) ?? .summary
    }

    func shifted(_ delta: Int) -> Self {
        let count = Self.allCases.count
        return Self(rawValue: (rawValue + delta % count + count) % count) ?? .summary
    }

    static func turn(_ delta: Int, custom: Bool, in group: UserDefaults) {
        let target = read(group, custom: custom).shifted(delta)
        group.set(target.rawValue, forKey: key(custom: custom))
    }

    var route: String {
        switch self {
        case .summary: return MeowneysDailyDigest.route
        case .pending: return "pending"
        case .categories: return "categories"
        case .recent: return "recent"
        }
    }

    func title(english: Bool) -> String {
        switch self {
        case .summary: return english ? "Daily cats" : "雙貓今日總結"
        case .pending: return english ? "Pending" : "待確認交易"
        case .categories: return english ? "This month" : "本月支出分類"
        case .recent: return english ? "Recent" : "最近交易"
        }
    }

    // Each hide starts a new interval shared by both Daily Cats widgets.
    // A delayed show may grant only the interval that supplied its button.
    static let visibilityKey = "meowneys.dailyCats.visibility.v1"
    static let grantKey = "meowneys.dailyCats.grant.v1"
    private static let original = "initial"

    static func visibilityID(_ group: UserDefaults?) -> String? {
        guard let group else { return nil }
        if group.object(forKey: hideKey) != nil, LedgerWidgetPrivacy.flag(group, hideKey) == nil { return nil }
        guard let raw = group.object(forKey: visibilityKey) else {
            // Previous installations have only the original Boolean or no preference.
            return group.object(forKey: grantKey) == nil ? original : nil
        }
        guard let id = raw as? String, id.utf8.count == 36, UUID(uuidString: id) != nil,
              LedgerWidgetPrivacy.flag(group, hideKey) != nil else { return nil }
        return id
    }

    static func hidden(_ group: UserDefaults?) -> Bool {
        guard let group, let id = visibilityID(group) else { return true }
        if id == original, group.object(forKey: hideKey) == nil { return false }
        guard LedgerWidgetPrivacy.flag(group, hideKey) == false else { return true }
        return id != original && group.object(forKey: grantKey) as? String != id
    }

    static func canToggle(_ group: UserDefaults?, privateMode: Bool) -> Bool {
        guard let group, !privateMode else { return false }
        return LedgerWidgetPrivacy.flag(group, MeowneysDailyDigest.restrictedKey) == false
            && LedgerWidgetPrivacy.flag(group, "widgetHideBalances") == false
    }

    private static func hide(in group: UserDefaults) {
        // Invalidate older grants first. A concurrent show never writes this key.
        group.set(UUID().uuidString, forKey: visibilityKey)
        group.set(true, forKey: hideKey)
        group.removeObject(forKey: grantKey)
    }

    private static func show(_ id: String, in group: UserDefaults) {
        if id != original { group.set(id, forKey: grantKey) }
        group.set(false, forKey: hideKey)
    }

    static func setFromApp(hidden: Bool, in group: UserDefaults) {
        if hidden { hide(in: group); return }
        // Only an explicit in-app choice can repair unreadable preferences.
        if visibilityID(group) == nil { hide(in: group) }
        if let id = visibilityID(group) { show(id, in: group) }
    }

    /// Changing the eye never edits the ledger, app lock or global mask.
    static func setFromWidget(hidden: Bool, in group: UserDefaults, privateMode: Bool,
                              visibility: String) {
        guard canToggle(group, privateMode: privateMode), let id = visibilityID(group),
              visibility == id else { return }
        if hidden { hide(in: group) } else { show(id, in: group) }
    }

    static func reset(_ group: UserDefaults) {
        for name in [hideKey, visibilityKey, grantKey, key(custom: true), key(custom: false), DailyCatsDetails.key] {
            group.removeObject(forKey: name)
        }
    }
}

/// Only the bounded, display-ready values required by the medium widget.
/// Keep them separate from the aggregate-only daily digest. No IDs, bank
/// messages, card numbers, account names, notes, or pending transaction rows.
struct DailyCatsDetails: Codable, Equatable, Sendable {
    static let key = "meowneys.dailyCats.panels.v1"
    struct Category: Codable, Equatable, Sendable {
        let name: String
        let nameEn: String
        let minor: Int
    }
    struct Recent: Codable, Equatable, Sendable {
        let merchant: String
        let minor: Int
        let date: Double
        let category: String
        let categoryEn: String
        let direction: String
    }
    let day: Date
    let currency: String
    let pending: Int
    let categories: [Category]
    let recent: [Recent]

    static func read(_ group: UserDefaults?, content: DailyWidgetContent, now: Date,
                     privateMode: Bool) -> Self? {
        guard case .summary(let digest) = content, let group,
              DailyCatsPage.canToggle(group, privateMode: privateMode),
              !DailyCatsPage.hidden(group),
              let bytes = group.data(forKey: key), bytes.count <= 32_768,
              let value = try? JSONDecoder().decode(Self.self, from: bytes),
              value.day == digest.day, Calendar.current.isDate(value.day, inSameDayAs: now),
              value.currency == digest.currency, value.pending >= 0,
              value.categories.count <= 4, value.recent.count <= 3,
              value.categories.allSatisfy({ $0.minor > 0 }),
              value.recent.allSatisfy({ $0.date.isFinite && $0.date <= now.timeIntervalSince1970
                  && $0.date > -2_208_988_800 }) else { return nil }
        return value
    }
}
