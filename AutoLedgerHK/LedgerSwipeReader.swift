import SwiftUI
import WidgetKit

/// The Home Screen owns its pan gesture. Only the page counter opens this
/// reader. Tapping widget content still follows the original ledger links.
@MainActor
struct LedgerSwipeReader: View {
    let transactions: [LedgerTransaction]
    let dismiss: () -> Void
    @State private var selected: LedgerSwipePage
    @State private var values: Figures?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("hideBalances") private var hidden = false
    @AppStorage("currentLedger") private var ledger = "個人"

    init(start: LedgerSwipePage, transactions: [LedgerTransaction], dismiss: @escaping () -> Void) {
        _selected = State(initialValue: start)
        self.transactions = transactions
        self.dismiss = dismiss
    }

    /// A read-only snapshot. Paging never refetches SwiftData, confirms a
    /// pending item, or overwrites the widget's action queue.
    private struct Figures {
        let today: Int
        let week: Int
        let month: Int
        let average: Int
        let budget: Int
        let pendingCount: Int
        let pending: WidgetSnapshot.PendingItem?
        let categories: [WidgetSnapshot.CategoryItem]
        let recent: [WidgetSnapshot.RecentItem]
        let currency: String
        let ledger: String

        @MainActor init(_ items: [LedgerTransaction]) {
            let now = Date()
            let result = WidgetSnapshot.figures(transactions: items, reference: now)
            today = result.todayExpenseMinor
            week = result.weekExpenseMinor
            month = result.monthExpenseMinor
            let days = max(1, Calendar.current.component(.day, from: now))
            average = WidgetSnapshot.snapshotTotalMinor((Double(result.monthExpenseMinor) / Double(days)).rounded())
            budget = WidgetSnapshot.currentBudgetMinor()
            pendingCount = result.pendingCount
            let shared = UserDefaults(suiteName: SharedModelContainer.appGroupID)
            let index = WidgetSnapshot.clampedSnapshotIndex(
                shared?.object(forKey: "widgetPendingIndex"),
                maxValue: max(0, result.pendingItems.count - 1))
            pending = result.pendingItems.indices.contains(index) ? result.pendingItems[index] : nil
            categories = result.categories.filter { $0.minor > 0 }.sorted {
                $0.minor == $1.minor ? $0.name < $1.name : $0.minor > $1.minor
            }
            recent = Array(result.recentItems.prefix(3))
            currency = FeatureStore.displayCurrency
            ledger = FeatureStore.currentLedger
        }
    }

    private var english: Bool { AppLanguage.isEnglish }
    private func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    private var masked: Bool { hidden || FeatureStore.hideBalances }
    private let blue = Color(red: 0.12, green: 0.67, blue: 1)
    private let colors: [Color] = [.init(red: 0, green: 0.6, blue: 1), .orange, .green, .purple]
    private var gradient: LinearGradient {
        LinearGradient(colors: [
            Color(red: 0.14, green: 0.10, blue: 0.085),
            Color(red: 0.20, green: 0.145, blue: 0.12),
            Color(red: 0.13, green: 0.247, blue: 0.34)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func money(_ amount: Int, _ data: Figures, precise: Bool = false) -> String {
        guard !masked else { return "••••" }
        let number = NSNumber(value: Double(amount) / CurrencyMinorUnits.divisor(for: data.currency))
        let digits = precise ? CurrencyMinorUnits.exponent(for: data.currency) : 0
        let prefix = data.currency == "HKD" ? "HK$" : data.currency + " "
        return prefix + (FormatterCache.decimalText(number, fractionDigits: digits) ?? "—")
    }

    private func remember(_ page: LedgerSwipePage) {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedModelContainer.appGroupID) != nil,
              let shared = UserDefaults(suiteName: SharedModelContainer.appGroupID) else { return }
        page.remember(in: shared)
        WidgetCenter.shared.reloadTimelines(ofKind: LedgerSwipePage.kind)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
                .onTapGesture { dismiss() }
                .accessibilityHidden(true)
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "pawprint.fill").foregroundStyle(blue)
                        .frame(width: 30, height: 30)
                        .background(blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                    Text("Meowneys").bold()
                    Spacer(minLength: 2)
                    Text(selected.title(english: english)).font(.subheadline)
                        .foregroundStyle(.white.opacity(0.78))
                    Button(action: dismiss) {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .frame(width: 32, height: 32).background(.white.opacity(0.11), in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(t("關閉", "Close"))
                }
                if let values, values.ledger == FeatureStore.currentLedger {
                    TabView(selection: $selected) {
                        ForEach(LedgerSwipePage.allCases) { page in
                            content(page, values)
                                .padding(.horizontal, 2)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .tag(page)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: 174)
                    .accessibilityIdentifier("widgetReader.pages")
                    .privacySensitive()
                } else {
                    ProgressView().frame(height: 174)
                }
                HStack {
                    arrow(-1)
                    Spacer(minLength: 2)
                    HStack(spacing: 6) {
                        ForEach(LedgerSwipePage.allCases) { page in
                            Capsule().fill(selected == page ? blue : Color.white.opacity(0.3))
                                .frame(width: selected == page ? 18 : 7, height: 7)
                        }
                        Text("\(selected.rawValue + 1) / 4").font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(selected.title(english: english) + " \(selected.rawValue + 1) / 4")
                    .accessibilityAdjustableAction { direction in
                        move(direction == .increment ? 1 : -1)
                    }
                    Spacer(minLength: 2)
                    arrow(1)
                }
            }
            .font(.system(size: 16))
            .buttonStyle(.plain)
            .lineLimit(1).minimumScaleFactor(0.65)
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(gradient, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(.white.opacity(0.14)))
            .frame(maxWidth: 490)
            .padding(.horizontal, 12)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { dismiss() }
        }
        .task(id: ledger) { values = Figures(transactions) }
        .onChange(of: selected) { _, page in remember(page) }
    }

    private func move(_ delta: Int) {
        let target = selected.shifted(delta)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { selected = target }
    }

    private func arrow(_ delta: Int) -> some View {
        Button { move(delta) } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 14, weight: .bold))
                .frame(width: 48, height: 34)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
                .frame(height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(delta < 0 ? t("上一頁", "Previous page") : t("下一頁", "Next page"))
    }

    @ViewBuilder private func content(_ page: LedgerSwipePage, _ data: Figures) -> some View {
        switch page {
        case .summary: summary(data)
        case .pending: pending(data)
        case .categories: categories(data)
        case .recent: recent(data)
        }
    }

    private func summary(_ data: Figures) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(t("今日支出", "Today’s spending")).font(.subheadline).opacity(0.76)
            Text(money(data.today, data, precise: true)).font(.system(size: 32, weight: .bold))
            if data.budget > 0 {
                let remaining = data.budget.subtractingReportingOverflow(data.month)
                Text(t("本月預算餘額 ", "Budget left ") + money(remaining.overflow ? Int.max : remaining.partialValue, data))
                    .font(.caption).opacity(0.82)
            }
            HStack(spacing: 6) {
                stat(t("本週", "Week"), money(data.week, data))
                stat(t("本月", "Month"), money(data.month, data))
                stat(t("每日平均", "Daily avg"), money(data.average, data))
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12)).opacity(0.72)
            Text(value).font(.system(size: 15, weight: .bold))
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func pending(_ data: Figures) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if data.pendingCount == 0 {
                Text(t("冇待確認", "Nothing pending")).font(.title3.bold())
                Text(t("全部入晒帳 🐾", "All caught up 🐾")).opacity(0.75)
            } else {
                Text(t("有 \(data.pendingCount) 筆待確認", "\(data.pendingCount) pending")).font(.headline)
                if let item = data.pending {
                    row(item.merchant, item.category, item.categoryEn, item.date,
                        item.direction, money(item.minor, data, precise: true))
                }
                Text(t("去「待確認交易」核對及入帳", "Review and record in Pending transactions"))
                    .font(.footnote).opacity(0.75)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func categories(_ data: Figures) -> some View {
        let items = data.categories
        let totals = items.map { Double($0.minor) }
        let sum = totals.reduce(0, +)
        let shares = LedgerStats.categorySharePercents(doubleTotals: totals, grandDoubleTotal: sum)
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 13)
                if !masked && sum > 0 {
                    ForEach(items.indices, id: \.self) { i in
                        let start = totals.prefix(i).reduce(0, +)
                        Circle().trim(from: CGFloat(start / sum), to: CGFloat((start + totals[i]) / sum))
                            .stroke(colors[i % colors.count], lineWidth: 13)
                            .rotationEffect(.degrees(-90))
                    }
                }
            }
            .frame(width: 76, height: 76).padding(7).accessibilityHidden(true)
            VStack(spacing: 12) {
                if items.isEmpty { Text(t("本月未有支出", "No spending this month")).font(.footnote) }
                ForEach(items.indices, id: \.self) { i in
                    let item = items[i]
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(colors[i % colors.count])
                            .frame(width: 10, height: 10)
                        Text(english ? item.nameEn : item.name)
                        Spacer(minLength: 1)
                        Text(money(item.minor, data)).bold().layoutPriority(1)
                        Text(masked ? "••" : "\(shares[i])%").opacity(0.7)
                            .frame(width: 38, alignment: .trailing)
                    }.font(.system(size: 14)).accessibilityElement(children: .combine)
                }
            }.frame(maxWidth: .infinity)
        }
    }

    private func recent(_ data: Figures) -> some View {
        VStack(spacing: 6) {
            if data.recent.isEmpty { Text(t("未有交易", "No transactions yet")) }
            ForEach(data.recent.indices, id: \.self) { i in
                let item = data.recent[i]
                if i > 0 { Divider().overlay(.white.opacity(0.15)) }
                row(item.merchant, item.category, item.categoryEn, item.date, item.direction, money(item.minor, data))
            }
        }
    }

    private func row(_ shop: String, _ category: String, _ categoryEn: String, _ stamp: Double,
                     _ direction: String, _ amount: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: ExpenseCategory(rawValue: category)?.systemImageName ?? "ellipsis.circle.fill")
                .foregroundStyle(blue).frame(width: 36, height: 36)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(shop.isEmpty ? t("未知商戶", "Unknown") : shop).bold()
                Text(subtitle(stamp, category: english ? categoryEn : category))
                    .font(.system(size: 12)).opacity(0.72)
            }
            Spacer(minLength: 2)
            Text((direction == "income" && !masked ? "+" : "") + amount)
                .bold().layoutPriority(1)
        }.frame(minHeight: 42).accessibilityElement(children: .combine)
    }

    private func subtitle(_ stamp: Double, category: String) -> String {
        guard stamp.isFinite, stamp > -2_208_988_800, stamp < 253_402_300_800 else { return category }
        let date = Date(timeIntervalSince1970: stamp)
        let calendar = Calendar.current
        let format = DateFormatter()
        format.locale = Locale(identifier: english ? "en_US" : "zh_Hant_HK")
        format.dateFormat = "M/d"
        let day = calendar.isDateInToday(date) ? t("今日", "Today")
            : calendar.isDateInYesterday(date) ? t("尋日", "Yesterday") : format.string(from: date)
        format.dateFormat = "HH:mm"
        return day + " " + format.string(from: date) + " · " + category
    }
}
