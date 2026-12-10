import SwiftUI
import WidgetKit

struct LedgerEntry: TimelineEntry {
    var date: Date
    var todayExpenseMinor: Int
    var pendingCount: Int
}

struct LedgerProvider: TimelineProvider {
    func placeholder(in context: Context) -> LedgerEntry {
        LedgerEntry(date: Date(), todayExpenseMinor: 0, pendingCount: 0)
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
        if let defaults = UserDefaults(suiteName: "group.com.wong.autoledger") {
            expense = defaults.integer(forKey: "widgetTodayExpenseMinor")
            pending = defaults.integer(forKey: "widgetPendingCount")
        }
        return LedgerEntry(date: Date(), todayExpenseMinor: expense, pendingCount: pending)
    }
}

struct LedgerWidgetView: View {
    var entry: LedgerEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("自動記帳", systemImage: "wallet.pass.fill")
                .font(.caption)
                .foregroundStyle(.green)
            Text("今日支出")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(String(format: "$%.2f", Double(entry.todayExpenseMinor) / 100.0))
                .font(.title3)
                .fontWeight(.bold)
            Text("待確認 " + String(entry.pendingCount) + " 筆")
                .font(.caption)
                .foregroundStyle(entry.pendingCount > 0 ? .orange : .secondary)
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
        .configurationDisplayName("自動記帳")
        .description("今日支出同待確認交易數。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
