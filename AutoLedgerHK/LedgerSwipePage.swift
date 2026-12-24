import Foundation

/// Keep these raw values aligned with the existing medium widget's widgetPage key.
/// The link includes only the visible page, never transactions or amounts.
enum LedgerSwipePage: Int, CaseIterable, Identifiable, Hashable {
    case summary = 0
    case pending = 1
    case categories = 2
    case recent = 3

    var id: Int { rawValue }
    static let key = "widgetPage"
    static let kind = "AutoLedgerWidget"

    var route: String {
        switch self {
        case .summary: return "swipe-summary"
        case .pending: return "swipe-pending"
        case .categories: return "swipe-categories"
        case .recent: return "swipe-recent"
        }
    }

    var url: URL? { URL(string: "meowneys://" + route) }

    init?(route: String) {
        guard let page = Self.allCases.first(where: { $0.route == route }) else { return nil }
        self = page
    }

    func shifted(_ delta: Int) -> Self {
        let n = Self.allCases.count
        return Self(rawValue: (rawValue + delta % n + n) % n) ?? .summary
    }

    func title(english: Bool) -> String {
        switch self {
        case .summary: return english ? "Spending" : "支出總覽"
        case .pending: return english ? "Pending" : "待確認"
        case .categories: return english ? "Categories" : "本月分類"
        case .recent: return english ? "Recent" : "最近交易"
        }
    }

    /// Only the page is shared. Never change the selected pending item or action queue.
    func remember(in store: UserDefaults) {
        store.set(rawValue, forKey: Self.key)
    }
}
