import SwiftUI
import WidgetKit

struct LedgerEntry: TimelineEntry {
    var date: Date
    var todayExpenseMinor: Int
    var pendingCount: Int
    var displayCurrency: String
    var hideBalances: Bool
    // Round18：跟 app 介面語言（快照寫入），唔再永遠中文標籤。
    var isEnglish: Bool
}

struct LedgerProvider: TimelineProvider {
    func placeholder(in context: Context) -> LedgerEntry {
        LedgerEntry(date: Date(), todayExpenseMinor: 0, pendingCount: 0,
                    displayCurrency: "HKD", hideBalances: false, isEnglish: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (LedgerEntry) -> Void) {
        // Round18：widget gallery 預覽唔好顯示真金額／待確認數，
        // 用示範數字（隱藏結餘開咗固然遮，冇開都唔應該喺揀
        // widget 嗰陣俾人睇到今日使咗幾多）。
        if context.isPreview {
            completion(LedgerEntry(date: Date(), todayExpenseMinor: 12800, pendingCount: 2,
                                   displayCurrency: "HKD", hideBalances: false,
                                   isEnglish: currentEntry().isEnglish))
            return
        }
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LedgerEntry>) -> Void) {
        let entry = currentEntry()
        let now = Date()
        let nextHour = Calendar.current.date(byAdding: .hour, value: 1, to: now) ?? now
        // Round18：午夜準時刷新——以前固定一小時後，23:30 刷新嘅
        // timeline 會將尋日支出顯示到 00:30 先變。快照日檢查
        // （currentEntry）係第二重保險，呢度令佢準時歸零。
        let startOfToday = Calendar.current.startOfDay(for: now)
        let nextMidnight = Calendar.current.date(byAdding: .day, value: 1, to: startOfToday) ?? nextHour
        completion(Timeline(entries: [entry], policy: .after(min(nextHour, nextMidnight))))
    }

    private func currentEntry() -> LedgerEntry {
        var expense = 0
        var pending = 0
        var currency = "HKD"
        var hideBalances = false
        var isEnglish = false
        if let defaults = UserDefaults(suiteName: "group.com.wong.autoledger") {
            expense = defaults.integer(forKey: "widgetTodayExpenseMinor")
            // Round18：快照唔係今日（過午夜未開 app、舊版冇日期）
            // 就唔好將尋日支出當今日；待確認數照顯示。
            // 同 app 嘅 WidgetSnapshot.displayedTodayExpenseMinor 一致。
            let snapshotDay = defaults.object(forKey: "widgetSnapshotDay") as? Double
            if let snapshotDay = snapshotDay, snapshotDay > 0,
               Calendar.current.isDate(Date(timeIntervalSince1970: snapshotDay),
                                       inSameDayAs: Date()) {
                // 今日快照，照用
            } else {
                expense = 0
            }
            pending = max(0, defaults.integer(forKey: "widgetPendingCount"))
            // Round18：貨幣代碼正規化——空字串／細階唔好顯示成
            // 「 128.00」或者將 jpy 當兩位小數。
            let storedCurrency = (defaults.string(forKey: "widgetDisplayCurrency") ?? "HKD")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            currency = storedCurrency.isEmpty ? "HKD" : storedCurrency
            hideBalances = defaults.bool(forKey: "widgetHideBalances")
            isEnglish = defaults.string(forKey: "widgetLanguage") == "en"
        }
        return LedgerEntry(date: Date(), todayExpenseMinor: expense, pendingCount: pending,
                           displayCurrency: currency, hideBalances: hideBalances,
                           isEnglish: isEnglish)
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
            Text(entry.isEnglish ? "Today's spending" : "今日支出")
                .font(.caption2)
                .foregroundStyle(.secondary)
            // v4.1.4：今日支出已經換算做顯示貨幣（見 WidgetSnapshot.update）；
            // JPY／KRW 冇小數位，其他貨幣兩位小數；隱藏結餘開咗就顯示「****」。
            Text(expenseText)
                .font(.title3)
                .fontWeight(.bold)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(entry.isEnglish
                 ? "Pending: \(entry.pendingCount)"
                 : "待確認 " + String(entry.pendingCount) + " 筆")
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
        .description("今日支出同待確認交易數。Today's spending and pending count.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
