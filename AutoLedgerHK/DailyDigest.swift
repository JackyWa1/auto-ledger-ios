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
        if restricted == true || hidden == true { return .restricted }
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
