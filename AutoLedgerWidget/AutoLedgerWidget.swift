import SwiftUI
import WidgetKit
import AppIntents
import SwiftData

// Meowneys Widget 款 A：深啡奶油。
// 小：今日＋本週／本月框。中：四頁切換（合一／待確認／分類／最近），
// 箭咀＋圓點，待確認頁可直接確認／忽略（AppIntent 寫共用 store，
// 唔使開 app；store 掂唔到就排隊，app 開嗰陣套用）。
// 鎖屏：圓形／長方形。

private let appGroupID = resolvedAppGroupID(requested: "group.com.wong.autoledger")

// 簽名工具（AltStore／萬能簽等）會將 App Group 改寫成
// group.com.wong.autoledger.<TEAMID>，並記錄喺 Info.plist ALTAppGroups；
// 寫死原名就會讀唔到共用資料（Widget 顯示 0）。運行時解析：
// ALTAppGroups → embedded.mobileprovision 授權 groups → 原名。
func resolvedAppGroupID(requested: String) -> String {
    var candidates: [String] = []
    func add(_ s: String) { if s.hasPrefix("group."), !candidates.contains(s) { candidates.append(s) } }
    if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { alt.forEach(add) }
    if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? String { add(alt) }
    if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
       let data = try? Data(contentsOf: url),
       let text = String(data: data, encoding: .isoLatin1),
       let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>"),
       let plistData = String(text[start.lowerBound..<end.upperBound]).data(using: .utf8),
       let obj = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
       let dict = obj as? [String: Any],
       let ents = dict["Entitlements"] as? [String: Any],
       let groups = ents["com.apple.security.application-groups"] as? [String] {
        groups.forEach(add)
    }
    // 優先揀同 requested 同源（改寫版係 requested + .TEAMID），
    // 避免揀錯 watch group；再驗證 container 真係開到。
    let matching = candidates.filter { ($0 == requested || $0.hasPrefix(requested + ".")) && !$0.hasPrefix(requested + ".watch") }
    for id in matching + candidates {
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil { return id }
    }
    return matching.first ?? requested
}


struct PendingItem: Codable {
    var fingerprint: String
    var merchant: String
    var minor: Int
    var direction: String
    var date: Double
    var category: String
    var categoryEn: String
}
struct RecentItem: Codable {
    var merchant: String
    var minor: Int
    var date: Double
    var category: String
    var categoryEn: String
    var direction: String
}
struct CategoryItem: Codable {
    var name: String
    var nameEn: String
    var minor: Int
}
struct QueuedAction: Codable {
    var action: String
    var fingerprint: String
}

struct LedgerEntry: TimelineEntry {
    var date: Date
    var todayExpenseMinor: Int
    var weekExpenseMinor: Int
    var pendingCount: Int
    var monthExpenseMinor: Int
    var budgetMinor: Int
    var pendingItems: [PendingItem]
    var recentItems: [RecentItem]
    var categories: [CategoryItem]
    var page: Int
    var pendingIndex: Int
    var displayCurrency: String
    var hideBalances: Bool
    var isEnglish: Bool
    var budgetFraction: Double {
        guard budgetMinor > 0 else { return 0 }
        return min(1, max(0, Double(monthExpenseMinor) / Double(budgetMinor)))
    }
    var budgetPercent: Int { Int((budgetFraction * 100).rounded()) }
    var budgetLeftMinor: Int { max(0, budgetMinor - monthExpenseMinor) }
    var dailyAverageMinor: Int {
        monthExpenseMinor / max(1, Calendar.current.component(.day, from: date))
    }
    var currentPending: PendingItem? {
        guard !pendingItems.isEmpty else { return nil }
        return pendingItems[min(max(0, pendingIndex), pendingItems.count - 1)]
    }
    var currentPendingPosition: Int {
        guard !pendingItems.isEmpty else { return 0 }
        return min(max(0, pendingIndex), pendingItems.count - 1) + 1
    }
}

enum SnapshotStore {
    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    static func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let raw = defaults?.string(forKey: key),
              let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func encode<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return }
        defaults?.set(text, forKey: key)
    }

    static func currentEntry() -> LedgerEntry {
        var today = 0, week = 0, pending = 0, month = 0, budget = 0
        var currency = "HKD", hide = false, english = false
        var pendingItems: [PendingItem] = []
        var recentItems: [RecentItem] = []
        var categories: [CategoryItem] = []
        var page = 0, pendingIndex = 0
        if let d = defaults {
            let day = d.object(forKey: "widgetSnapshotDay") as? Double
            let snapDate = day.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            let cal = Calendar.current
            if snapDate.map({ cal.isDateInToday($0) }) == true {
                today = max(0, d.integer(forKey: "widgetTodayExpenseMinor"))
            }
            if let snap = snapDate,
               cal.isDate(snap, equalTo: Date(), toGranularity: .weekOfYear) {
                week = max(0, d.integer(forKey: "widgetWeekExpenseMinor"))
            }
            if snapDate.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
                month = max(0, d.integer(forKey: "widgetMonthExpenseMinor"))
                categories = decode([CategoryItem].self, key: "widgetCategoriesJSON") ?? []
            }
            pending = max(0, d.integer(forKey: "widgetPendingCount"))
            budget = max(0, d.integer(forKey: "widgetBudgetMinor"))
            pendingItems = decode([PendingItem].self, key: "widgetPendingItemsJSON") ?? []
            recentItems = decode([RecentItem].self, key: "widgetRecentItemsJSON") ?? []
            let stored = (d.string(forKey: "widgetDisplayCurrency") ?? "HKD")
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            currency = stored.isEmpty ? "HKD" : stored
            hide = d.bool(forKey: "widgetHideBalances")
            english = d.string(forKey: "widgetLanguage") == "en"
            page = min(3, max(0, d.integer(forKey: "widgetPage")))
            pendingIndex = max(0, d.integer(forKey: "widgetPendingIndex"))
        }
        return LedgerEntry(date: Date(), todayExpenseMinor: today, weekExpenseMinor: week,
                           pendingCount: pending, monthExpenseMinor: month, budgetMinor: budget,
                           pendingItems: pendingItems, recentItems: recentItems,
                           categories: categories, page: page, pendingIndex: pendingIndex,
                           displayCurrency: currency, hideBalances: hide, isEnglish: english)
    }

    /// 確認／忽略後即刻更新快照顯示，唔等 app 開。
    static func applyOptimistic(action: String, item: PendingItem) {
        guard let d = defaults else { return }
        var items = decode([PendingItem].self, key: "widgetPendingItemsJSON") ?? []
        items.removeAll { $0.fingerprint == item.fingerprint }
        encode(items, key: "widgetPendingItemsJSON")
        d.set(max(0, d.integer(forKey: "widgetPendingCount") - 1), forKey: "widgetPendingCount")
        let idx = d.integer(forKey: "widgetPendingIndex")
        if idx >= items.count { d.set(max(0, items.count - 1), forKey: "widgetPendingIndex") }
        if action == "confirm" && item.direction == "expense" {
            let cal = Calendar.current
            let itemDate = Date(timeIntervalSince1970: item.date)
            if cal.isDateInToday(itemDate) {
                d.set(d.integer(forKey: "widgetTodayExpenseMinor") + item.minor,
                      forKey: "widgetTodayExpenseMinor")
            }
            if cal.isDate(itemDate, equalTo: Date(), toGranularity: .weekOfYear) {
                d.set(d.integer(forKey: "widgetWeekExpenseMinor") + item.minor,
                      forKey: "widgetWeekExpenseMinor")
            }
            if cal.isDate(itemDate, equalTo: Date(), toGranularity: .month) {
                d.set(d.integer(forKey: "widgetMonthExpenseMinor") + item.minor,
                      forKey: "widgetMonthExpenseMinor")
                var cats = decode([CategoryItem].self, key: "widgetCategoriesJSON") ?? []
                if let i = cats.firstIndex(where: { $0.name == item.category }) {
                    cats[i].minor += item.minor
                } else if cats.count < 4 {
                    cats.append(CategoryItem(name: item.category, nameEn: item.categoryEn, minor: item.minor))
                }
                encode(cats.sorted { $0.minor > $1.minor }, key: "widgetCategoriesJSON")
            }
        }
        if action == "confirm" {
            var recent = decode([RecentItem].self, key: "widgetRecentItemsJSON") ?? []
            recent.insert(RecentItem(merchant: item.merchant, minor: item.minor, date: item.date,
                                     category: item.category, categoryEn: item.categoryEn,
                                     direction: item.direction), at: 0)
            encode(Array(recent.prefix(3)), key: "widgetRecentItemsJSON")
        }
    }

    static func queue(action: String, fingerprint: String) {
        var actions = decode([QueuedAction].self, key: "widgetQueuedActionsJSON") ?? []
        actions.append(QueuedAction(action: action, fingerprint: fingerprint))
        encode(actions, key: "widgetQueuedActionsJSON")
    }
}

// MARK: - 共用 SwiftData store（同 app 同一 schema）

@Model
final class LedgerTransaction {
    var createdAt: Date
    var amountMinor: Int
    var hkdMinor: Int = 0
    var currencyCode: String
    var directionRaw: String
    var merchant: String
    var categoryRaw: String
    var cardLast4: String?
    var sender: String?
    var rawMessage: String?
    var fingerprint: String
    var needsReview: Bool
    var sourceRaw: String
    var statusRaw: String = "confirmed"
    var accountName: String = "現金"
    var destinationAccount: String = ""
    var note: String = ""
    var ledgerName: String = "個人"
    var customCategoryName: String = ""
    var aiSuggestedCategoryRaw: String = ""
    var splitInfo: String = ""
    var cashbackMinor: Int = 0
    var tags: String = ""
    var receiptPhotoData: Data? = nil
    var isTrashed: Bool = false
    var trashedAt: Date? = nil

    init(createdAt: Date = Date(), amountMinor: Int = 0, currencyCode: String = "HKD",
         directionRaw: String = "expense", merchant: String = "", categoryRaw: String = "其他",
         fingerprint: String = "", needsReview: Bool = false, sourceRaw: String = "manual") {
        self.createdAt = createdAt
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.directionRaw = directionRaw
        self.merchant = merchant
        self.categoryRaw = categoryRaw
        self.fingerprint = fingerprint
        self.needsReview = needsReview
        self.sourceRaw = sourceRaw
    }
}

enum WidgetActionPerformer {
    /// 直接寫共用 store 確認／忽略；掂唔到 store 就排隊等 app 套用。
    static func perform(action: String, fingerprint: String) {
        let entry = SnapshotStore.currentEntry()
        guard let item = entry.pendingItems.first(where: { $0.fingerprint == fingerprint }) else { return }
        var done = false
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil,
           let container = try? ModelContainer(
               for: LedgerTransaction.self,
               configurations: ModelConfiguration(groupContainer: .identifier(appGroupID))) {
            let context = ModelContext(container)
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint })
            if let tx = (try? context.fetch(descriptor))?.first,
               tx.statusRaw == "pending", !tx.isTrashed {
                if action == "confirm" {
                    tx.statusRaw = "confirmed"
                    tx.needsReview = false
                } else {
                    tx.isTrashed = true
                    tx.trashedAt = Date()
                }
                done = (try? context.save()) != nil
            }
        }
        if !done {
            SnapshotStore.queue(action: action, fingerprint: fingerprint)
        }
        SnapshotStore.applyOptimistic(action: action, item: item)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - Intents

struct WidgetPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch Widget Page"
    @Parameter(title: "Delta") var delta: Int
    init() { delta = 1 }
    init(delta: Int) { self.delta = delta }
    func perform() async throws -> some IntentResult {
        let d = SnapshotStore.defaults
        let page = d?.integer(forKey: "widgetPage") ?? 0
        d?.set(min(3, max(0, page + delta)), forKey: "widgetPage")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct WidgetPendingNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Pending Item"
    init() {}
    func perform() async throws -> some IntentResult {
        let entry = SnapshotStore.currentEntry()
        guard !entry.pendingItems.isEmpty else { return .result() }
        let next = (entry.currentPendingPosition) % entry.pendingItems.count
        SnapshotStore.defaults?.set(next, forKey: "widgetPendingIndex")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct WidgetConfirmIntent: AppIntent {
    static var title: LocalizedStringResource = "Confirm Pending Transaction"
    @Parameter(title: "Fingerprint") var fingerprint: String
    init() { fingerprint = "" }
    init(fingerprint: String) { self.fingerprint = fingerprint }
    func perform() async throws -> some IntentResult {
        WidgetActionPerformer.perform(action: "confirm", fingerprint: fingerprint)
        return .result()
    }
}

struct WidgetIgnoreIntent: AppIntent {
    static var title: LocalizedStringResource = "Ignore Pending Transaction"
    @Parameter(title: "Fingerprint") var fingerprint: String
    init() { fingerprint = "" }
    init(fingerprint: String) { self.fingerprint = fingerprint }
    func perform() async throws -> some IntentResult {
        WidgetActionPerformer.perform(action: "ignore", fingerprint: fingerprint)
        return .result()
    }
}

struct WidgetAddIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Transaction"
    static var openAppWhenRun: Bool = true
    init() {}
    func perform() async throws -> some IntentResult {
        SnapshotStore.defaults?.set(true, forKey: "widgetOpenAdd")
        return .result()
    }
}

// MARK: - Provider

struct LedgerProvider: TimelineProvider {
    func placeholder(in context: Context) -> LedgerEntry {
        LedgerEntry(date: Date(), todayExpenseMinor: 12800, weekExpenseMinor: 85600,
                    pendingCount: 2, monthExpenseMinor: 342000, budgetMinor: 550000,
                    pendingItems: [PendingItem(fingerprint: "demo", merchant: "咖啡", minor: 4200,
                                               direction: "expense", date: Date().timeIntervalSince1970,
                                               category: "餐飲", categoryEn: "Dining")],
                    recentItems: [], categories: [], page: 0, pendingIndex: 0,
                    displayCurrency: "HKD", hideBalances: false, isEnglish: false)
    }
    func getSnapshot(in context: Context, completion: @escaping (LedgerEntry) -> Void) {
        if context.isPreview {
            var demo = placeholder(in: context)
            demo.isEnglish = SnapshotStore.currentEntry().isEnglish
            completion(demo); return
        }
        completion(SnapshotStore.currentEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LedgerEntry>) -> Void) {
        let now = Date()
        let nextHour = Calendar.current.date(byAdding: .hour, value: 1, to: now) ?? now
        let start = Calendar.current.startOfDay(for: now)
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? nextHour
        completion(Timeline(entries: [SnapshotStore.currentEntry()],
                            policy: .after(min(nextHour, midnight))))
    }
}

// MARK: - 樣式

private enum WT {
    static let cream = Color(red: 245.0/255, green: 239.0/255, blue: 232.0/255)
    static let muted = cream.opacity(0.62)
    static let blue = Color(red: 0, green: 153.0/255, blue: 1)
    static let orange = Color(red: 1, green: 149.0/255, blue: 0)
    static let boxFill = Color.white.opacity(0.065)
    static let boxStroke = Color.white.opacity(0.10)
    static var gradient: LinearGradient {
        LinearGradient(colors: [Color(red: 36.0/255, green: 26.0/255, blue: 22.0/255),
                                Color(red: 51.0/255, green: 37.0/255, blue: 31.0/255),
                                Color(red: 34.0/255, green: 63.0/255, blue: 87.0/255)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static let categoryColors: [Color] = [
        Color(red: 0, green: 153.0/255, blue: 1),
        Color(red: 1, green: 149.0/255, blue: 0),
        Color(red: 52.0/255, green: 199.0/255, blue: 89.0/255),
        Color(red: 175.0/255, green: 142.0/255, blue: 222.0/255)
    ]
}

struct LedgerWidgetView: View {
    var entry: LedgerEntry
    @Environment(\.widgetFamily) private var family

    private func t(_ zh: String, _ en: String) -> String { entry.isEnglish ? en : zh }
    private var symbol: String {
        switch entry.displayCurrency.uppercased() {
        case "HKD": return "HK$"
        case "USD": return "US$"
        case "CNY": return "CN¥"
        case "JPY": return "JP¥"
        case "TWD": return "NT$"
        case "GBP": return "£"
        case "EUR": return "€"
        default: return entry.displayCurrency.uppercased() + " "
        }
    }
    private func money(_ minor: Int, decimals: Bool = true) -> String {
        if entry.hideBalances { return "****" }
        let code = entry.displayCurrency.uppercased()
        let zero = code == "JPY" || code == "KRW"
        let f = NumberFormatter(); f.numberStyle = .decimal
        let digits = (zero || !decimals) ? 0 : 2
        f.minimumFractionDigits = digits; f.maximumFractionDigits = digits
        return symbol + (f.string(from: NSNumber(value: Double(minor) / (zero ? 1 : 100))) ?? "0")
    }
    private func moneyShort(_ minor: Int) -> String {
        if entry.hideBalances { return "****" }
        let code = entry.displayCurrency.uppercased()
        let major = Double(minor) / ((code == "JPY" || code == "KRW") ? 1 : 100)
        if major >= 10000 {
            return symbol + String(format: "%.1fk", major / 1000)
        }
        return money(minor, decimals: false)
    }

    @ViewBuilder private var badge: some View {
        if entry.pendingCount > 0 {
            Text(t("待確認 \(entry.pendingCount)", "Pending \(entry.pendingCount)"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(WT.orange.opacity(0.16), in: Capsule())
                .overlay(Capsule().stroke(WT.orange.opacity(0.35), lineWidth: 1))
                .lineLimit(1)
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 11)).foregroundStyle(WT.blue)
                .frame(width: 20, height: 20)
                .background(WT.blue.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
            Text("Meowneys").font(.system(size: 12, weight: .bold))
            Spacer()
            badge
        }.foregroundStyle(WT.cream)
    }

    private func statBox(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 9.5)).foregroundStyle(WT.muted).lineLimit(1)
            Text(value).font(.system(size: 13, weight: .bold))
                .foregroundStyle(WT.cream).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(WT.boxStroke, lineWidth: 1))
    }

    private var navRow: some View {
        HStack(spacing: 8) {
            Button(intent: WidgetPageIntent(delta: -1)) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                    .frame(width: 30, height: 20)
                    .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(WT.boxStroke, lineWidth: 1))
            }.buttonStyle(.plain).foregroundStyle(WT.cream)
            Spacer()
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(i == entry.page ? WT.blue : Color.white.opacity(0.3))
                        .frame(width: i == entry.page ? 16 : 6, height: 6)
                }
            }
            Text("\(entry.page + 1) / 4").font(.system(size: 10)).foregroundStyle(WT.muted)
            Spacer()
            if entry.page == 1 && entry.pendingItems.count > 1 {
                Button(intent: WidgetPendingNextIntent()) {
                    HStack(spacing: 2) {
                        Text(t("下一筆", "Next")).font(.system(size: 10, weight: .bold))
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    }
                    .frame(height: 20).padding(.horizontal, 7)
                    .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(WT.boxStroke, lineWidth: 1))
                }.buttonStyle(.plain).foregroundStyle(WT.cream)
            } else {
                Button(intent: WidgetPageIntent(delta: 1)) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        .frame(width: 30, height: 20)
                        .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(WT.boxStroke, lineWidth: 1))
                }.buttonStyle(.plain).foregroundStyle(WT.cream)
            }
        }
    }

    // 第1頁：今日／本週／本月合一
    private var summaryPage: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("今日支出", "TODAY'S SPENDING"))
                        .font(.system(size: 10)).foregroundStyle(WT.muted)
                    Text(money(entry.todayExpenseMinor))
                        .font(.system(size: 25, weight: .heavy)).foregroundStyle(WT.cream)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                Spacer()
                if entry.budgetMinor > 0 {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(t("預算", "BUDGET")).font(.system(size: 10)).foregroundStyle(WT.muted)
                        Text("\(entry.budgetPercent)% " + t("剩 ", "Left ") + moneyShort(entry.budgetLeftMinor))
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(WT.cream)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            HStack(spacing: 7) {
                statBox(t("本週", "This Week"), moneyShort(entry.weekExpenseMinor))
                statBox(t("本月", "This Month"), moneyShort(entry.monthExpenseMinor))
                statBox(t("每日平均", "Daily Avg"), moneyShort(entry.dailyAverageMinor))
            }
        }
    }

    // 第2頁：待確認逐筆確認
    private var pendingPage: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let item = entry.currentPending {
                HStack(spacing: 6) {
                    Text(item.merchant.isEmpty ? t("未知商戶", "Unknown") : item.merchant)
                        .font(.system(size: 15, weight: .bold)).lineLimit(1)
                    Text(money(item.minor, decimals: false))
                        .font(.system(size: 15, weight: .bold))
                    Spacer()
                    Text(t("第 \(entry.currentPendingPosition) / \(entry.pendingItems.count) 筆",
                           "Item \(entry.currentPendingPosition) / \(entry.pendingItems.count)"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                }
                .foregroundStyle(WT.cream)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(WT.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(WT.orange.opacity(0.3), lineWidth: 1))
                HStack(spacing: 7) {
                    Button(intent: WidgetAddIntent()) {
                        Text(t("＋ 記帳", "+ Add"))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(WT.blue, in: RoundedRectangle(cornerRadius: 11))
                    }.buttonStyle(.plain)
                    Button(intent: WidgetConfirmIntent(fingerprint: item.fingerprint)) {
                        Text(t("✓ 確認", "✓ Confirm"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(red: 52.0/255, green: 199.0/255, blue: 89.0/255))
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11)
                                .stroke(WT.boxStroke, lineWidth: 1))
                    }.buttonStyle(.plain)
                    Button(intent: WidgetIgnoreIntent(fingerprint: item.fingerprint)) {
                        Text(t("× 忽略", "× Ignore"))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(WT.cream)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11)
                                .stroke(WT.boxStroke, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("冇待確認", "Nothing pending"))
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(WT.cream)
                    Text(t("全部入晒帳 🐾", "All caught up 🐾"))
                        .font(.system(size: 11)).foregroundStyle(WT.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
        }
    }

    // 第3頁：分類圖表
    private var categoryPage: some View {
        let total = max(1, entry.categories.reduce(0) { $0 + $1.minor })
        return HStack(spacing: 12) {
            ZStack {
                if entry.categories.isEmpty {
                    Circle().stroke(Color.white.opacity(0.15), lineWidth: 11)
                } else {
                    ForEach(Array(entry.categories.enumerated()), id: \.offset) { index, cat in
                        let start = entry.categories.prefix(index).reduce(0) { $0 + $1.minor }
                        Circle()
                            .trim(from: CGFloat(start) / CGFloat(total),
                                  to: CGFloat(start + cat.minor) / CGFloat(total))
                            .stroke(WT.categoryColors[index % WT.categoryColors.count],
                                    style: StrokeStyle(lineWidth: 11))
                            .rotationEffect(.degrees(-90))
                    }
                }
            }.frame(width: 62, height: 62)
            VStack(alignment: .leading, spacing: 4) {
                if entry.categories.isEmpty {
                    Text(t("本月未有支出", "No spending this month"))
                        .font(.system(size: 12)).foregroundStyle(WT.muted)
                } else {
                    ForEach(Array(entry.categories.enumerated()), id: \.offset) { index, cat in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(WT.categoryColors[index % WT.categoryColors.count])
                                .frame(width: 8, height: 8)
                            Text(entry.isEnglish ? cat.nameEn : cat.name)
                                .font(.system(size: 11.5)).foregroundStyle(WT.cream).lineLimit(1)
                            Spacer()
                            Text(moneyShort(cat.minor))
                                .font(.system(size: 11.5, weight: .bold)).foregroundStyle(WT.cream)
                            Text("\(Int((Double(cat.minor) / Double(total) * 100).rounded()))%")
                                .font(.system(size: 11)).foregroundStyle(WT.muted)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    // 第4頁：最近3筆
    private var recentPage: some View {
        VStack(spacing: 0) {
            if entry.recentItems.isEmpty {
                Text(t("未有交易", "No transactions yet"))
                    .font(.system(size: 12)).foregroundStyle(WT.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            } else {
                ForEach(Array(entry.recentItems.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 8) {
                        Image(systemName: categorySymbol(item.category))
                            .font(.system(size: 11)).foregroundStyle(WT.blue)
                            .frame(width: 24, height: 24)
                            .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 7))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.merchant.isEmpty ? t("未知商戶", "Unknown") : item.merchant)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(WT.cream).lineLimit(1)
                            Text(recentSubtitle(item))
                                .font(.system(size: 9.5)).foregroundStyle(WT.muted).lineLimit(1)
                        }
                        Spacer()
                        Text((item.direction == "income" ? "+" : "") + moneyShort(item.minor))
                            .font(.system(size: 12.5, weight: .bold)).foregroundStyle(WT.cream)
                    }.padding(.vertical, 3)
                    if index < entry.recentItems.count - 1 {
                        Divider().overlay(Color.white.opacity(0.08))
                    }
                }
            }
        }
    }

    private func categorySymbol(_ category: String) -> String {
        switch category {
        case "餐飲": return "fork.knife"
        case "交通": return "tram.fill"
        case "超市": return "cart.fill"
        case "便利店": return "storefront.fill"
        case "購物": return "bag.fill"
        case "娛樂": return "play.tv.fill"
        case "醫療": return "cross.case.fill"
        case "家居水電": return "house.fill"
        case "教育": return "book.fill"
        case "服飾": return "tshirt.fill"
        case "訂閱": return "repeat.circle.fill"
        case "社交": return "person.2.fill"
        case "美容": return "sparkles"
        case "薪金": return "banknote.fill"
        default: return "ellipsis.circle.fill"
        }
    }

    private func recentSubtitle(_ item: RecentItem) -> String {
        let date = Date(timeIntervalSince1970: item.date)
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: entry.isEnglish ? "en_US" : "zh_Hant_HK")
        let day: String
        if cal.isDateInToday(date) { day = t("今日", "Today") }
        else if cal.isDateInYesterday(date) { day = t("尋日", "Yesterday") }
        else { f.dateFormat = "M/d"; day = f.string(from: date) }
        f.dateFormat = "HH:mm"
        let cat = entry.isEnglish ? item.categoryEn : item.category
        return "\(day) \(f.string(from: date)) · \(cat)"
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Group {
                switch entry.page {
                case 1: pendingPage
                case 2: categoryPage
                case 3: recentPage
                default: summaryPage
                }
            }.frame(maxHeight: .infinity)
            navRow
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Text(t("今日支出", "TODAY"))
                .font(.system(size: 10)).foregroundStyle(WT.muted)
            Text(money(entry.todayExpenseMinor, decimals: false))
                .font(.system(size: 26, weight: .heavy)).foregroundStyle(WT.cream)
                .lineLimit(1).minimumScaleFactor(0.55)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                statBox(t("本週", "This Week"), moneyShort(entry.weekExpenseMinor))
                statBox(t("本月", "This Month"), moneyShort(entry.monthExpenseMinor))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: "pawprint.fill").font(.caption2)
                        Text(moneyShort(entry.todayExpenseMinor))
                            .font(.caption2).fontWeight(.bold)
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    Image(systemName: "pawprint.fill")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("今日支出", "Today's spending")).font(.caption2)
                        Text(money(entry.todayExpenseMinor)).font(.headline)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer()
                    if entry.pendingCount > 0 {
                        Text("\(entry.pendingCount)").font(.caption).fontWeight(.bold)
                            .padding(5).background(Circle().stroke(lineWidth: 1.5))
                    }
                }
            case .systemMedium:
                mediumView
            default:
                smallView
            }
        }
    }
}

@main
struct AutoLedgerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AutoLedgerWidget", provider: LedgerProvider()) { entry in
            LedgerWidgetView(entry: entry)
                .containerBackground(for: .widget) { WT.gradient }
        }
        .configurationDisplayName("Meowneys")
        .description("今日／本週／本月、待確認確認、分類同最近交易。Summary, pending, categories and recent.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}
