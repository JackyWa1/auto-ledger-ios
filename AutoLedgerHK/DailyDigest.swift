import Foundation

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

/// No amounts or counts are carried in any fallback state.
enum DailyWidgetContent: Equatable {
    case loading, restricted, unavailable, waiting, summary(MeowneysDailyDigest)

    static func read(group: UserDefaults?, privateMode: Bool, now: Date,
                     supportedCurrency: (String) -> Bool) -> Self {
        guard !privateMode else { return .restricted }
        guard let group else { return .unavailable }
        let restricted = group.object(forKey: MeowneysDailyDigest.restrictedKey) as? Bool
        let hidden = group.object(forKey: "widgetHideBalances") as? Bool
        if restricted == true || hidden == true || DailyCatsPage.hidden(group) { return .restricted }
        guard restricted == false, hidden == false else { return .waiting }
        guard let currency = group.string(forKey: "widgetDisplayCurrency"), supportedCurrency(currency),
              let digest = MeowneysDailyDigest.read(group.data(forKey: MeowneysDailyDigest.storageKey),
                  now: now, currency: currency, hidden: false) else { return .waiting }
        return .summary(digest)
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

    // No preference in a previous install means the existing privacy rules apply.
    static func hidden(_ group: UserDefaults?) -> Bool {
        guard let group else { return true }
        guard let raw = group.object(forKey: hideKey) else { return false }
        return (raw as? Bool) ?? true
    }

    static func canToggle(_ group: UserDefaults?, privateMode: Bool) -> Bool {
        guard let group, !privateMode else { return false }
        return group.object(forKey: MeowneysDailyDigest.restrictedKey) as? Bool == false
            && group.object(forKey: "widgetHideBalances") as? Bool == false
    }

    /// Eye buttons can only change this widget's own display preference.
    /// Neither action touches the app lock, global balance mask or private configuration.
    static func setFromWidget(hidden: Bool, in group: UserDefaults, privateMode: Bool) {
        guard canToggle(group, privateMode: privateMode) else { return }
        group.set(hidden, forKey: hideKey)
    }

    static func reset(_ group: UserDefaults) {
        for name in [hideKey, key(custom: true), key(custom: false), DailyCatsDetails.key] {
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
