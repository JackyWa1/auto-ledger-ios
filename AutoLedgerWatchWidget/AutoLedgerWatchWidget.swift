import SwiftUI
import WidgetKit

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

// Apple Watch 錶面 complication：圓形今日支出、長方形今日＋本週＋預算。
struct WatchEntry: TimelineEntry {
    var date: Date
    var todayMinor: Int
    var weekMinor: Int
    var monthMinor: Int
    var budgetMinor: Int
    var pendingCount: Int
    var hideBalances: Bool
    var currency: String
    var isEnglish: Bool
    var budgetPercent: Int {
        guard budgetMinor > 0 else { return 0 }
        return Int((min(1, Double(monthMinor) / Double(budgetMinor)) * 100).rounded())
    }
    func money(_ minor: Int) -> String {
        if hideBalances { return "****" }
        let code = currency.uppercased()
        let zero = code == "JPY" || code == "KRW"
        let f = NumberFormatter(); f.numberStyle = .decimal
        f.minimumFractionDigits = 0; f.maximumFractionDigits = 0
        let text = f.string(from: NSNumber(value: Double(minor) / (zero ? 1 : 100))) ?? "0"
        return (code == "HKD" ? "HK$" : code + " ") + text
    }
}

struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry {
        WatchEntry(date: Date(), todayMinor: 12800, weekMinor: 85600, monthMinor: 342000,
                   budgetMinor: 550000, pendingCount: 2, hideBalances: false,
                   currency: "HKD", isEnglish: false)
    }
    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [current()], policy: .after(next)))
    }
    private func current() -> WatchEntry {
        var e = WatchEntry(date: Date(), todayMinor: 0, weekMinor: 0, monthMinor: 0,
                           budgetMinor: 0, pendingCount: 0, hideBalances: false,
                           currency: "HKD", isEnglish: false)
        guard let d = UserDefaults(suiteName: resolvedAppGroupID(requested: "group.com.wong.autoledger.watch")) else { return e }
        let cal = Calendar.current
        let day = d.object(forKey: "widgetSnapshotDay") as? Double
        let snap = day.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        if snap.map({ cal.isDateInToday($0) }) == true {
            e.todayMinor = max(0, d.integer(forKey: "widgetTodayExpenseMinor"))
        }
        if let s = snap, cal.isDate(s, equalTo: Date(), toGranularity: .weekOfYear) {
            e.weekMinor = max(0, d.integer(forKey: "widgetWeekExpenseMinor"))
        }
        if snap.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
            e.monthMinor = max(0, d.integer(forKey: "widgetMonthExpenseMinor"))
        }
        e.budgetMinor = max(0, d.integer(forKey: "widgetBudgetMinor"))
        e.pendingCount = max(0, d.integer(forKey: "widgetPendingCount"))
        e.hideBalances = d.bool(forKey: "widgetHideBalances")
        e.currency = d.string(forKey: "widgetDisplayCurrency") ?? "HKD"
        e.isEnglish = d.string(forKey: "widgetLanguage") == "en"
        return e
    }
}

struct WatchWidgetView: View {
    var entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    private var blue: Color { Color(red: 0, green: 153.0/255, blue: 1) }
    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "pawprint.fill").foregroundStyle(blue)
                        Text(entry.isEnglish ? "Today" : "今日支出")
                            .font(.system(size: 11, weight: .bold))
                        Spacer()
                        if entry.pendingCount > 0 {
                            Text(entry.isEnglish ? "Pending \(entry.pendingCount)"
                                                 : "待確認 \(entry.pendingCount)")
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(.orange)
                        }
                    }
                    Text(entry.money(entry.todayMinor))
                        .font(.system(size: 17, weight: .heavy)).lineLimit(1)
                        .minimumScaleFactor(0.6)
                    HStack {
                        Text((entry.isEnglish ? "Week " : "本週 ") + entry.money(entry.weekMinor))
                        Spacer()
                        if entry.budgetMinor > 0 {
                            Text((entry.isEnglish ? "Budget " : "預算 ") + "\(entry.budgetPercent)%")
                        }
                    }.font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    if entry.budgetMinor > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.2))
                                Capsule().fill(entry.budgetPercent >= 100 ? Color.orange : blue)
                                    .frame(width: max(5, geo.size.width
                                           * min(1, Double(entry.monthMinor) / Double(max(1, entry.budgetMinor)))))
                            }
                        }.frame(height: 4)
                    }
                }
            case .accessoryInline:
                Text("🐾 " + entry.money(entry.todayMinor)
                     + (entry.pendingCount > 0 ? " · \(entry.pendingCount)" : ""))
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 10)).foregroundStyle(blue)
                        Text(entry.money(entry.todayMinor))
                            .font(.system(size: 13, weight: .heavy))
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Text(entry.isEnglish ? "Today" : "今日")
                            .font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
            }
        }.containerBackground(for: .widget) { Color.clear }
    }
}

@main
struct AutoLedgerWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AutoLedgerWatchWidget", provider: WatchProvider()) { entry in
            WatchWidgetView(entry: entry)
        }
        .configurationDisplayName("Meowneys")
        .description("今日支出同待確認。Today's spending and pending.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
