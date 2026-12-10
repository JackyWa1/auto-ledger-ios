import SwiftUI
import SwiftData

struct ContentView: View {
    var body: some View {
        TabView {
            LedgerView()
                .tabItem { Label("帳目", systemImage: "list.bullet.rectangle.fill") }
            StatsView()
                .tabItem { Label("統計", systemImage: "chart.bar.fill") }
            AIInsightsView()
                .tabItem { Label("AI", systemImage: "sparkles") }
            AccountsView()
                .tabItem { Label("戶口", systemImage: "wallet.pass.fill") }
            SettingsView()
                .tabItem { Label("設定", systemImage: "gearshape.fill") }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }
}

// MARK: - 帳目

struct LedgerView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var monthOffset = 0
    @State private var subTab = "每日"
    @State private var searchText = ""
    @State private var showingAdd = false
    @State private var showingPending = false
    @State private var editingTransaction: LedgerTransaction? = nil

    private let subTabs = ["每日", "日曆", "預算", "備註", "訂閱"]

    private var displayedMonth: Date {
        LedgerFormat.month(byAdding: monthOffset, to: Date())
    }

    private var pendingTransactions: [LedgerTransaction] {
        transactions.filter { $0.status == .pending }
    }

    private var monthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(transactions, in: displayedMonth)
    }

    private var monthIncome: Int {
        LedgerStats.total(monthConfirmed, direction: .income)
    }

    private var monthExpense: Int {
        LedgerStats.total(monthConfirmed, direction: .expense)
    }

    private struct DayGroup: Identifiable {
        var day: Date
        var items: [LedgerTransaction]
        var id: Date { day }
        var expenseTotal: Int {
            var sum = 0
            for item in items where item.direction == .expense && item.currencyCode == "HKD" {
                sum += item.amountMinor
            }
            return sum
        }
        var incomeTotal: Int {
            var sum = 0
            for item in items where item.direction == .income && item.currencyCode == "HKD" {
                sum += item.amountMinor
            }
            return sum
        }
    }

    private var dayGroups: [DayGroup] {
        var filtered = monthConfirmed
        if !searchText.isEmpty {
            filtered = filtered.filter { transaction in
                transaction.merchant.localizedCaseInsensitiveContains(searchText)
                    || transaction.note.localizedCaseInsensitiveContains(searchText)
                    || transaction.accountName.localizedCaseInsensitiveContains(searchText)
                    || transaction.categoryRaw.localizedCaseInsensitiveContains(searchText)
            }
        }
        var groups: [DayGroup] = []
        for transaction in filtered {
            let day = Calendar.current.startOfDay(for: transaction.createdAt)
            if let index = groups.firstIndex(where: { $0.day == day }) {
                groups[index].items.append(transaction)
            } else {
                groups.append(DayGroup(day: day, items: [transaction]))
            }
        }
        groups.sort { $0.day > $1.day }
        return groups
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    MonthSwitcher(monthOffset: $monthOffset)
                        .padding(.vertical, 10)
                    subTabBar
                    summaryRow
                    content
                }
                addButton
            }
            .navigationTitle("帳目")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜尋商戶、備註、戶口")
            .sheet(isPresented: $showingAdd) {
                TransactionEditorView(transaction: nil)
            }
            .sheet(isPresented: $showingPending) {
                PendingTransactionsView()
            }
            .sheet(item: $editingTransaction) { transaction in
                TransactionEditorView(transaction: transaction)
            }
        }
    }

    private var subTabBar: some View {
        HStack(spacing: 0) {
            ForEach(subTabs, id: \.self) { tab in
                Button {
                    subTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Text(tab)
                            .font(.subheadline)
                            .foregroundStyle(subTab == tab ? Theme.accent : Theme.secondaryText)
                        Rectangle()
                            .fill(subTab == tab ? Theme.accent : Color.clear)
                            .frame(height: 2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 8)
    }

    private var summaryRow: some View {
        HStack {
            summaryCell(title: "收入", amount: monthIncome, color: Theme.income)
            summaryCell(title: "支出", amount: monthExpense, color: Theme.expense)
            summaryCell(title: "總計", amount: monthIncome - monthExpense, color: .white)
        }
        .padding(.vertical, 10)
        .background(Theme.card)
    }

    private func summaryCell(title: String, amount: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            Text(LedgerFormat.signedHKD(amount))
                .font(.headline)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        if subTab == "日曆" {
            CalendarMonthView(month: displayedMonth, transactions: monthConfirmed)
        } else if subTab == "預算" {
            BudgetView(month: displayedMonth, monthExpense: monthExpense)
        } else if subTab == "備註" {
            MonthlyNoteView(month: displayedMonth)
        } else if subTab == "訂閱" {
            SubscriptionListView(transactions: transactions)
        } else {
            dailyList
        }
    }

    private var dailyList: some View {
        List {
            if !pendingTransactions.isEmpty {
                Section {
                    pendingCard
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }
            if dayGroups.isEmpty {
                Section {
                    Text("呢個月未有已確認交易。撳右下角 + 新增，或者等銀行訊息自動入待確認。")
                        .foregroundStyle(Theme.secondaryText)
                }
                .listRowBackground(Theme.card)
            }
            ForEach(dayGroups) { group in
                Section {
                    ForEach(group.items) { transaction in
                        TransactionRowView(transaction: transaction)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingTransaction = transaction
                            }
                            .listRowBackground(Theme.card)
                    }
                    .onDelete { offsets in
                        deleteItems(group.items, at: offsets)
                    }
                } header: {
                    dayHeader(group)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func dayHeader(_ group: DayGroup) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(Calendar.current.component(.day, from: group.day))")
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(.white)
            Text(LedgerFormat.dayTitle(group.day))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            Spacer()
            if group.incomeTotal > 0 {
                Text("+" + LedgerFormat.hkd(group.incomeTotal))
                    .font(.caption)
                    .foregroundStyle(Theme.income)
            }
            if group.expenseTotal > 0 {
                Text("-" + LedgerFormat.hkd(group.expenseTotal))
                    .font(.caption)
                    .foregroundStyle(Theme.expense)
            }
        }
        .textCase(nil)
    }

    private var pendingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("待確認交易", systemImage: "clock.badge.exclamationmark")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Spacer()
                Text("\(pendingTransactions.count) 筆")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(Array(pendingTransactions.prefix(2))) { transaction in
                PendingRowView(
                    transaction: transaction,
                    onSkip: { deleteTransaction(transaction) },
                    onEdit: { editingTransaction = transaction },
                    onConfirm: { confirmTransaction(transaction) }
                )
            }
            HStack {
                if pendingTransactions.count > 2 {
                    Button("仲有 \(pendingTransactions.count - 2) 筆，查看全部") {
                        showingPending = true
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
                } else {
                    Button("查看全部") {
                        showingPending = true
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
                }
                Spacer()
                Button("全部清除", role: .destructive) {
                    for transaction in pendingTransactions {
                        modelContext.delete(transaction)
                    }
                    try? modelContext.save()
                }
                .font(.subheadline)
            }
        }
        .padding(12)
        .background(Theme.cardLight)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var addButton: some View {
        Button {
            showingAdd = true
        } label: {
            Image(systemName: "plus")
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(.black)
                .frame(width: 58, height: 58)
                .background(Theme.accent)
                .clipShape(Circle())
                .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 3)
        }
        .padding(.trailing, 20)
        .padding(.bottom, 20)
    }

    private func confirmTransaction(_ transaction: LedgerTransaction) {
        transaction.status = .confirmed
        transaction.needsReview = false
        try? modelContext.save()
    }

    private func deleteTransaction(_ transaction: LedgerTransaction) {
        modelContext.delete(transaction)
        try? modelContext.save()
    }

    private func deleteItems(_ items: [LedgerTransaction], at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(items[index])
        }
        try? modelContext.save()
    }
}

// MARK: - 交易行

struct TransactionRowView: View {
    var transaction: LedgerTransaction

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: transaction.category.systemImageName)
                .font(.body)
                .foregroundStyle(Theme.categoryColor(transaction.category))
                .frame(width: 36, height: 36)
                .background(Theme.categoryColor(transaction.category).opacity(0.16))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.merchant)
                    .foregroundStyle(.white)
                Text(detailText)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Text(transaction.formattedAmount)
                .font(.headline)
                .foregroundStyle(Theme.directionColor(transaction.direction))
        }
        .padding(.vertical, 2)
    }

    private var detailText: String {
        var parts = [transaction.categoryRaw, transaction.accountName, LedgerFormat.timeText(transaction.createdAt)]
        if !transaction.note.isEmpty {
            parts.append(transaction.note)
        }
        return parts.joined(separator: "・")
    }
}

// MARK: - 待確認行（帳目卡內）

struct PendingRowView: View {
    var transaction: LedgerTransaction
    var onSkip: () -> Void
    var onEdit: () -> Void
    var onConfirm: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.merchant)
                    .foregroundStyle(.white)
                Text("\(transaction.accountName)・\(LedgerFormat.dateTimeText(transaction.createdAt))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Text(transaction.formattedAmount)
                .font(.headline)
                .foregroundStyle(Theme.directionColor(transaction.direction))
            Button {
                onSkip()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Theme.expense)
            }
            Button {
                onEdit()
            } label: {
                Image(systemName: "pencil.circle.fill")
                    .foregroundStyle(.orange)
            }
            Button {
                onConfirm()
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accent)
            }
        }
        .buttonStyle(.plain)
    }
}
