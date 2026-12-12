import SwiftUI
import WidgetKit

struct LedgerEntry: TimelineEntry {
    var date: Date
    var todayExpenseMinor: Int
    var pendingCount: Int
    var displayCurrency: String
    var hideBalances: Bool
}

struct LedgerProvider: TimelineProvider {
    func placeholder(in context: Context) -> LedgerEntry {
        LedgerEntry(date: Date(), todayExpenseMinor: 0, pendingCount: 0, displayCurrency: "HKD", hideBalances: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (LedgerEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LedgerEntry>) -> Void) {
        let entry = currentEntry()
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func currentEntry() -> LedgerEntry {
        var expense = 0
        var pending = 0
        var currency = "HKD"
        var hideBalances = false
        if let defaults = UserDefaults(suiteName: "group.com.wong.autoledger") {
            expense = defaults.integer(forKey: "widgetTodayExpenseMinor")
            pending = defaults.integer(forKey: "widgetPendingCount")
            currency = defaults.string(forKey: "widgetDisplayCurrency") ?? "HKD"
            hideBalances = defaults.bool(forKey: "widgetHideBalances")
        }
        return LedgerEntry(date: Date(), todayExpenseMinor: expense, pendingCount: pending, displayCurrency: currency, hideBalances: hideBalances)
    }
}

struct LedgerWidgetView: View {
    var entry: LedgerEntry
    @Environment(\.colorScheme) private var colorScheme

    // Round17：widget 底跟系統深淺，唔係 app 嘅深啡底。淺色底
    // （約 #F2F2F7）上面 accent #0099FF 得 2.69:1、系統橙
    // #FF9500 得 1.97:1，caption 細字唔合格；淺色模式改用深
    // 一級（#0066CC 4.99:1、#A85B00 4.52:1），深色模式不變。
    private var accentColor: Color {
        colorScheme == .light
            ? Color(red: 0.0, green: 102.0 / 255.0, blue: 204.0 / 255.0)
            : Color(red: 0.0, green: 153.0 / 255.0, blue: 1.0)
    }

    private var pendingColor: Color {
        colorScheme == .light
            ? Color(red: 168.0 / 255.0, green: 91.0 / 255.0, blue: 0.0)
            : .orange
    }

    private var expenseText: String {
        if entry.hideBalances { return "****" }
        // Round10：KRW 同 JPY 一樣零小數位（以前 KRW 除 100 顯示，
        // 差 100 倍）；金額加千分位，同 app 入面格式一致。
        let code = entry.displayCurrency.uppercased()
        let zeroDecimal = code == "JPY" || code == "KRW"
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = zeroDecimal ? 0 : 2
        formatter.maximumFractionDigits = zeroDecimal ? 0 : 2
        let divisor = zeroDecimal ? 1.0 : 100.0
        let text = formatter.string(
            from: NSNumber(value: Double(entry.todayExpenseMinor) / divisor)) ?? "0"
        return code + " " + text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Meowneys", systemImage: "wallet.pass.fill")
                .font(.caption)
                .foregroundStyle(accentColor)
            Text("今日支出")
                .font(.caption2)
                .foregroundStyle(.secondary)
            // v4.1.4：今日支出已經換算做顯示貨幣（見 WidgetSnapshot.update）；
            // JPY／KRW 冇小數位，其他貨幣兩位小數；隱藏結餘開咗就顯示「****」。
            Text(expenseText)
                .font(.title3)
                .fontWeight(.bold)
            Text("待確認 " + String(entry.pendingCount) + " 筆")
                .font(.caption)
                .foregroundStyle(entry.pendingCount > 0 ? pendingColor : .secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(4)
    }
}

@main
struct AutoLedgerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AutoLedgerWidget", provider: LedgerProvider()) { entry in
            LedgerWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Meowneys")
        .description("今日支出同待確認交易數。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
