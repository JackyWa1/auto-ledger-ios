import SwiftUI
import WidgetKit

// Meowneys Widget 款 A：深啡奶油。小／中／鎖屏。
struct LedgerEntry: TimelineEntry {
    var date: Date
    var todayExpenseMinor: Int
    var pendingCount: Int
    var monthExpenseMinor: Int
    var budgetMinor: Int
    var recentMerchant: String
    var recentExpenseMinor: Int
    var displayCurrency: String
    var hideBalances: Bool
    var isEnglish: Bool
    var budgetFraction: Double {
        guard budgetMinor > 0 else { return 0 }
        return min(1, max(0, Double(monthExpenseMinor) / Double(budgetMinor)))
    }
    var budgetPercent: Int { Int((budgetFraction * 100).rounded()) }
    var dailyAverageMinor: Int {
        monthExpenseMinor / max(1, Calendar.current.component(.day, from: date))
    }
}

struct LedgerProvider: TimelineProvider {
    func placeholder(in context: Context) -> LedgerEntry {
        LedgerEntry(date: Date(), todayExpenseMinor: 12800, pendingCount: 2,
                    monthExpenseMinor: 342000, budgetMinor: 550000,
                    recentMerchant: "午餐", recentExpenseMinor: 5800,
                    displayCurrency: "HKD", hideBalances: false, isEnglish: false)
    }
    func getSnapshot(in context: Context, completion: @escaping (LedgerEntry) -> Void) {
        if context.isPreview {
            var demo = placeholder(in: context)
            demo.isEnglish = currentEntry().isEnglish
            completion(demo); return
        }
        completion(currentEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LedgerEntry>) -> Void) {
        let now = Date()
        let nextHour = Calendar.current.date(byAdding: .hour, value: 1, to: now) ?? now
        let start = Calendar.current.startOfDay(for: now)
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? nextHour
        completion(Timeline(entries: [currentEntry()], policy: .after(min(nextHour, midnight))))
    }
    private func currentEntry() -> LedgerEntry {
        var today = 0, pending = 0, month = 0, budget = 0, recent = 0
        var merchant = "", currency = "HKD", hide = false, english = false
        if let d = UserDefaults(suiteName: "group.com.wong.autoledger") {
            today = d.integer(forKey: "widgetTodayExpenseMinor")
            let day = d.object(forKey: "widgetSnapshotDay") as? Double
            let snapDate = day.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            if snapDate.map({ Calendar.current.isDateInToday($0) }) != true { today = 0 }
            if snapDate.map({ Calendar.current.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
                month = max(0, d.integer(forKey: "widgetMonthExpenseMinor"))
            }
            pending = max(0, d.integer(forKey: "widgetPendingCount"))
            budget = max(0, d.integer(forKey: "widgetBudgetMinor"))
            merchant = d.string(forKey: "widgetRecentMerchant") ?? ""
            recent = max(0, d.integer(forKey: "widgetRecentExpenseMinor"))
            let stored = (d.string(forKey: "widgetDisplayCurrency") ?? "HKD")
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            currency = stored.isEmpty ? "HKD" : stored
            hide = d.bool(forKey: "widgetHideBalances")
            english = d.string(forKey: "widgetLanguage") == "en"
        }
        return LedgerEntry(date: Date(), todayExpenseMinor: today, pendingCount: pending,
                           monthExpenseMinor: month, budgetMinor: budget,
                           recentMerchant: merchant, recentExpenseMinor: recent,
                           displayCurrency: currency, hideBalances: hide, isEnglish: english)
    }
}

private enum WT {
    static let cream = Color(red: 245.0/255, green: 239.0/255, blue: 232.0/255)
    static let muted = cream.opacity(0.72)
    static let blue = Color(red: 0, green: 153.0/255, blue: 1)
    static let orange = Color(red: 1, green: 149.0/255, blue: 0)
    static var gradient: LinearGradient {
        LinearGradient(colors: [Color(red: 32.0/255, green: 23.0/255, blue: 20.0/255),
                                Color(red: 58.0/255, green: 42.0/255, blue: 36.0/255),
                                Color(red: 39.0/255, green: 75.0/255, blue: 102.0/255)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct LedgerWidgetView: View {
    var entry: LedgerEntry
    @Environment(\.widgetFamily) private var family
    private func money(_ minor: Int) -> String {
        if entry.hideBalances { return "****" }
        let code = entry.displayCurrency.uppercased()
        let zero = code == "JPY" || code == "KRW"
        let f = NumberFormatter(); f.numberStyle = .decimal
        f.minimumFractionDigits = zero ? 0 : 2; f.maximumFractionDigits = zero ? 0 : 2
        return code + " " + (f.string(from: NSNumber(value: Double(minor) / (zero ? 1 : 100))) ?? "0")
    }
    @ViewBuilder private var badge: some View {
        if entry.pendingCount > 0 {
            Text(entry.isEnglish ? "Pending \(entry.pendingCount)" : "待確認 \(entry.pendingCount)")
                .font(.caption2).fontWeight(.bold).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(WT.orange, in: Capsule())
        }
    }
    private var budgetBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule().fill(entry.budgetFraction >= 1 ? WT.orange : WT.blue)
                        .frame(width: max(6, geo.size.width * entry.budgetFraction))
                }
            }.frame(height: 7)
            HStack {
                Text(entry.isEnglish ? "Budget \(entry.budgetPercent)%" : "預算 \(entry.budgetPercent)%")
                Spacer(); badge
            }.font(.caption2).foregroundStyle(WT.muted)
        }
    }
    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "pawprint.fill").foregroundStyle(WT.blue)
            Text("Meowneys").fontWeight(.bold)
            Spacer()
            Text(entry.isEnglish ? "Today" : "今日支出")
        }.font(.caption).foregroundStyle(WT.cream)
    }
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: "pawprint.fill").font(.caption2)
                        Text(money(entry.todayExpenseMinor)).font(.caption2).fontWeight(.bold)
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    Image(systemName: "pawprint.fill")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.isEnglish ? "Today's spending" : "今日支出").font(.caption2)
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
                VStack(alignment: .leading, spacing: 6) {
                    header
                    Text(money(entry.todayExpenseMinor)).font(.title).fontWeight(.heavy)
                        .foregroundStyle(WT.cream).lineLimit(1).minimumScaleFactor(0.6)
                    if entry.budgetMinor > 0 { budgetBar }
                    HStack(spacing: 12) {
                        Text((entry.isEnglish ? "Month " : "本月 ") + money(entry.monthExpenseMinor))
                        Text((entry.isEnglish ? "Avg/day " : "每日平均 ") + money(entry.dailyAverageMinor))
                        Spacer()
                        if entry.budgetMinor <= 0 { badge }
                    }.font(.caption2).foregroundStyle(WT.muted).lineLimit(1).minimumScaleFactor(0.7)
                    if !entry.recentMerchant.isEmpty && !entry.hideBalances {
                        Text((entry.isEnglish ? "Recent: " : "最近：") + entry.recentMerchant
                             + " " + money(entry.recentExpenseMinor))
                            .font(.caption2).foregroundStyle(WT.muted).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: 6) {
                    header
                    Text(money(entry.todayExpenseMinor)).font(.title2).fontWeight(.heavy)
                        .foregroundStyle(WT.cream).lineLimit(1).minimumScaleFactor(0.55)
                    Spacer(minLength: 0)
                    if entry.budgetMinor > 0 { budgetBar } else {
                        HStack {
                            Text((entry.isEnglish ? "Month " : "本月 ") + money(entry.monthExpenseMinor))
                            Spacer(); badge
                        }.font(.caption2).foregroundStyle(WT.muted).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }.widgetURL(URL(string: "meowneys://open"))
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
        .description("今日支出、預算進度同待確認。Today's spending, budget and pending.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}
