import SwiftUI
import WidgetKit

// Overnight round2：貨幣小數位 minimal copy（watch widget
// target 唔可以共用 app 嘅 Models.swift）。定義以 app 嘅
// CurrencyMinorUnits 為準，改嗰邊要同步改呢度：JPY／KRW／
// VND／IDR 零位、KWD／BHD／OMR 三位、其餘兩位。
private enum CurrencyMinorUnits {
    /// Round55 fuzz3：貨幣代碼變體（全形／零寬夾雜）同
    /// app CurrencyMinorUnits.normalizedCode 同一把尺。
    static func normalizedCode(_ currencyCode: String) -> String {
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}",
            "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}",
            "\u{202D}", "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}",
            "\u{00AD}"
        ]
        return String(String.UnicodeScalarView(
            currencyCode.unicodeScalars.filter {
                !invisible.contains($0)
            }))
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    static func exponent(for currencyCode: String) -> Int {
        switch normalizedCode(currencyCode) {
        case "JPY", "KRW", "VND", "IDR":
            return 0
        case "KWD", "BHD", "OMR":
            return 3
        default:
            return 2
        }
    }

    static func divisor(for currencyCode: String) -> Double {
        switch exponent(for: currencyCode) {
        case 0: return 1.0
        case 3: return 1000.0
        default: return 100.0
        }
    }
}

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

/// 星期一制週界（同 app 快照／統計頁一致，唔跟 locale firstWeekday）。
/// 唔可以用 weekOfYear granularity：zh_HK／en_US 週首係星期日，
/// 星期六快照去到星期日會俾當新週歸零、星期日快照去到星期一
/// 又唔歸零。App／Watch／WatchWidget 有同一份公式，要同步改。
func mondayWeekStart(containing date: Date, calendar: Calendar = .current) -> Date {
    let today = calendar.startOfDay(for: date)
    let daysFromMonday = (calendar.component(.weekday, from: today) + 5) % 7
    return calendar.date(byAdding: .day, value: -daysFromMonday, to: today) ?? today
}

func isSameMondayWeek(_ lhs: Date, _ rhs: Date, calendar: Calendar = .current) -> Bool {
    mondayWeekStart(containing: lhs, calendar: calendar)
        == mondayWeekStart(containing: rhs, calendar: calendar)
}

// Apple Watch 錶面 complication：圓形／corner 今日支出、
// 長方形今日＋本週＋預算、inline 一行。金額 privacySensitive
// （錶鎖定／唔喺手腕嗰陣遮蔽），placeholder 唔用假金額。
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
    // placeholder 骨架用：true 嗰陣成個 view redacted，唔出假金額。
    var isPlaceholder: Bool = false
    var budgetPercent: Int {
        guard budgetMinor > 0 else { return 0 }
        // Round55 fuzz3：負本月金額（損壞快照）以前出負
        // 百分比，夾返 0...100。
        return Int((min(1, max(0, Double(monthMinor)
            / Double(budgetMinor))) * 100).rounded())
    }
    func money(_ minor: Int) -> String {
        if hideBalances { return "****" }
        // Overnight round14：空貨幣代碼當 HKD（同 app／Watch app／
        // iPhone widget 一致）；以前出「 123」冇貨幣符號。
        // Round43 fuzz：代碼要係 3 個英文字母，損壞快照嘅
        // 超長代碼唔好將金額擠出 complication。
        let stored = CurrencyMinorUnits.normalizedCode(currency)
        let code = stored.count == 3
            && stored.allSatisfy({ $0.isLetter && $0.isASCII })
            ? stored : "HKD"
        let f = NumberFormatter(); f.numberStyle = .decimal
        f.minimumFractionDigits = 0; f.maximumFractionDigits = 0
        // Overnight round2：除數跟 CurrencyMinorUnits copy
        // （VND／IDR 除 1、KWD／BHD／OMR 除 1000）。
        let text = f.string(from: NSNumber(
            value: Double(minor) / CurrencyMinorUnits.divisor(for: code))) ?? "0"
        return (code == "HKD" ? "HK$" : code + " ") + text
    }
}

struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry {
        // 唔用假金額：全 0＋isPlaceholder，view 會 redacted 做骨架。
        return WatchEntry(date: Date(), todayMinor: 0, weekMinor: 0, monthMinor: 0,
                          budgetMinor: 0, pendingCount: 0, hideBalances: false,
                          currency: "HKD", isEnglish: false,
                          isPlaceholder: true)
    }
    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        // 預覽出真快照，冇資料就係 0，唔扮有數。
        completion(current())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        // 唔再每小時 reload：一次過俾未來 7 個午夜嘅 entry（今日／
        // 本週／本月按日界預先歸零），policy 去到最後一個午夜先再
        // reload；有新帳嗰陣 Watch app 會主動 reloadAllTimelines。
        let cal = Calendar.current
        let base = current()
        var entries = [base]
        var cursor = cal.startOfDay(for: base.date)
        for _ in 0..<7 {
            guard let midnight = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = midnight
            var e = base
            e.date = midnight
            if !cal.isDate(midnight, inSameDayAs: base.date) { e.todayMinor = 0 }
            if !isSameMondayWeek(midnight, base.date, calendar: cal) {
                e.weekMinor = 0
            }
            if !cal.isDate(midnight, equalTo: base.date, toGranularity: .month) {
                e.monthMinor = 0
            }
            entries.append(e)
        }
        completion(Timeline(entries: entries,
                            policy: .after(entries.last?.date ?? base.date)))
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
        if let s = snap, isSameMondayWeek(s, Date(), calendar: cal) {
            e.weekMinor = max(0, d.integer(forKey: "widgetWeekExpenseMinor"))
        }
        if snap.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
            e.monthMinor = max(0, d.integer(forKey: "widgetMonthExpenseMinor"))
        }
        e.budgetMinor = max(0, d.integer(forKey: "widgetBudgetMinor"))
        e.pendingCount = min(999_999,
                             max(0, d.integer(forKey: "widgetPendingCount")))
        e.hideBalances = d.bool(forKey: "widgetHideBalances")
        e.currency = d.string(forKey: "widgetDisplayCurrency") ?? "HKD"
        // Round55 fuzz3：語言變體（"EN"／" en "）唔好跌返中文。
        e.isEnglish = (d.string(forKey: "widgetLanguage") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "en"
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
                            .accessibilityHidden(true)
                        Text(entry.isEnglish ? "Today" : "今日支出")
                            .font(.system(size: 11, weight: .bold))
                        Spacer()
                        if entry.pendingCount > 0 {
                            Text(entry.isEnglish ? "Pending \(entry.pendingCount)"
                                                 : "待確認 \(entry.pendingCount)")
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(.orange)
                                .privacySensitive()
                        }
                    }
                    Text(entry.money(entry.todayMinor))
                        .font(.system(size: 17, weight: .heavy)).lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .privacySensitive()
                    HStack {
                        Text((entry.isEnglish ? "Week " : "本週 ") + entry.money(entry.weekMinor))
                        Spacer()
                        if entry.budgetMinor > 0 {
                            Text((entry.isEnglish ? "Budget " : "預算 ")
                                 + (entry.hideBalances ? "****%" : "\(entry.budgetPercent)%"))
                        }
                    }.font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        .privacySensitive()
                    if entry.budgetMinor > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.2))
                                Capsule().fill(entry.budgetPercent >= 100 ? Color.orange : blue)
                                    .frame(width: entry.hideBalances || entry.monthMinor <= 0 ? 0
                                           : max(5, geo.size.width
                                           * min(1, Double(entry.monthMinor) / Double(max(1, entry.budgetMinor)))))
                            }
                        }.frame(height: 4)
                            .privacySensitive()
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                    + entry.money(entry.todayMinor)
                    + (entry.pendingCount > 0
                       ? (entry.isEnglish ? ", \(entry.pendingCount) pending"
                                          : "，待確認 \(entry.pendingCount) 筆")
                       : ""))
            case .accessoryInline:
                Text("🐾 " + entry.money(entry.todayMinor)
                     + (entry.pendingCount > 0 ? " · \(entry.pendingCount)" : ""))
                    .privacySensitive()
                    .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                        + entry.money(entry.todayMinor)
                        + (entry.pendingCount > 0
                           ? (entry.isEnglish ? ", \(entry.pendingCount) pending"
                                              : "，待確認 \(entry.pendingCount) 筆")
                           : ""))
            case .accessoryCorner:
                // 錶面四角：金額喺角位，弧形標籤寫「今日支出」，
                // 有待確認就改標籤提用家（唔出筆數以外嘅資料）。
                Text(entry.money(entry.todayMinor))
                    .font(.system(size: 14, weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .privacySensitive()
                    .widgetLabel {
                        Text(entry.pendingCount > 0
                             ? (entry.isEnglish ? "\(entry.pendingCount) pending"
                                                : "待確認 \(entry.pendingCount)")
                             : (entry.isEnglish ? "Today" : "今日支出"))
                            .privacySensitive()
                    }
                    .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                        + entry.money(entry.todayMinor)
                        + (entry.pendingCount > 0
                           ? (entry.isEnglish ? ", \(entry.pendingCount) pending"
                                              : "，待確認 \(entry.pendingCount) 筆")
                           : ""))
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 10)).foregroundStyle(blue)
                            .accessibilityHidden(true)
                        Text(entry.money(entry.todayMinor))
                            .font(.system(size: 13, weight: .heavy))
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .privacySensitive()
                        Text(entry.isEnglish ? "Today" : "今日")
                            .font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                    + entry.money(entry.todayMinor))
            }
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
        .containerBackground(for: .widget) { Color.clear }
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
        .supportedFamilies([.accessoryCircular, .accessoryRectangular,
                            .accessoryInline, .accessoryCorner])
    }
}
