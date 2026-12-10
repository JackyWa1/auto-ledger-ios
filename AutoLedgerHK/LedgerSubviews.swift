import SwiftUI
import SwiftData

// MARK: - 日曆

struct CalendarMonthView: View {
    var month: Date
    var transactions: [LedgerTransaction]

    private var daysInMonth: Int {
        Calendar.current.range(of: .day, in: .month, for: month)?.count ?? 30
    }

    private var firstWeekdayOffset: Int {
        // 星期一做第一欄
        let weekday = Calendar.current.component(.weekday, from: month)
        return (weekday + 5) % 7
    }

    private func expenseTotal(onDay day: Int) -> Int {
        var sum = 0
        for transaction in transactions {
            let transactionDay = Calendar.current.component(.day, from: transaction.createdAt)
            if transactionDay == day && transaction.direction == .expense {
                sum += transaction.amountMinor
            }
        }
        return sum
    }

    private func isToday(_ day: Int) -> Bool {
        let today = Date()
        return LedgerFormat.isSameMonth(today, as: month)
            && Calendar.current.component(.day, from: today) == day
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { title in
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(0..<firstWeekdayOffset, id: \.self) { _ in
                        Color.clear.frame(height: 56)
                    }
                    ForEach(1...daysInMonth, id: \.self) { day in
                        dayCell(day)
                    }
                }
                Text("格仔下面係嗰日港幣支出總額（已確認）。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(16)
        }
    }

    private func dayCell(_ day: Int) -> some View {
        let total = expenseTotal(onDay: day)
        return VStack(spacing: 3) {
            Text("\(day)")
                .font(.subheadline)
                .fontWeight(isToday(day) ? .bold : .regular)
                .foregroundStyle(isToday(day) ? .black : .white)
                .frame(width: 28, height: 28)
                .background(isToday(day) ? Theme.accent : Color.clear)
                .clipShape(Circle())
            if total > 0 {
                Text(LedgerFormat.hkd(total))
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(" ")
                    .font(.system(size: 9))
            }
        }
        .frame(height: 56)
        .frame(maxWidth: .infinity)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 預算

struct BudgetView: View {
    var month: Date
    var monthExpense: Int

    @AppStorage("monthlyBudgetHKD") private var budgetHKD: Double = 0
    @State private var showingEditor = false
    @State private var budgetText = ""

    private var budgetMinor: Int {
        Int(budgetHKD * 100.0)
    }

    private var progress: Double {
        if budgetMinor <= 0 {
            return 0
        }
        return min(Double(monthExpense) / Double(budgetMinor), 1.0)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if budgetMinor <= 0 {
                    VStack(spacing: 12) {
                        Image(systemName: "chart.pie")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.secondaryText)
                        Text("未設定每月預算")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("設定之後，呢度會顯示本月支出用咗預算幾多。")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                            .multilineTextAlignment(.center)
                        Button("設定預算") {
                            budgetText = ""
                            showingEditor = true
                        }
                        .font(.headline)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .background(Theme.accent)
                        .clipShape(Capsule())
                    }
                    .padding(.top, 60)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("\(LedgerFormat.monthTitle(month))預算")
                                .font(.headline)
                                .foregroundStyle(.white)
                            Spacer()
                            Button("修改") {
                                budgetText = String(format: "%.0f", budgetHKD)
                                showingEditor = true
                            }
                            .foregroundStyle(Theme.accent)
                        }
                        Text("已用 \(LedgerFormat.hkd(monthExpense)) / \(LedgerFormat.hkd(budgetMinor))")
                            .foregroundStyle(Theme.secondaryText)
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Theme.cardLight)
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(progress >= 1.0 ? Theme.expense : Theme.accent)
                                    .frame(width: geometry.size.width * CGFloat(progress))
                            }
                        }
                        .frame(height: 14)
                        if monthExpense > budgetMinor {
                            Text("已超出預算 \(LedgerFormat.hkd(monthExpense - budgetMinor))")
                                .font(.subheadline)
                                .foregroundStyle(Theme.expense)
                        } else {
                            Text("仲剩 \(LedgerFormat.hkd(budgetMinor - monthExpense))")
                                .font(.subheadline)
                                .foregroundStyle(Theme.income)
                        }
                    }
                    .padding(16)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(16)
        }
        .sheet(isPresented: $showingEditor) {
            budgetEditor
        }
    }

    private var budgetEditor: some View {
        NavigationStack {
            Form {
                Section("每月預算（港幣）") {
                    TextField("例如 8000", text: $budgetText)
                        .keyboardType(.decimalPad)
                }
                Section {
                    Button("儲存預算") {
                        if let value = Double(budgetText), value > 0 {
                            budgetHKD = value
                        }
                        showingEditor = false
                    }
                    Button("清除預算", role: .destructive) {
                        budgetHKD = 0
                        showingEditor = false
                    }
                }
            }
            .navigationTitle("設定預算")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 每月備註

struct MonthlyNoteView: View {
    var month: Date

    @State private var noteText = ""

    private var storageKey: String {
        "monthlyNote-" + LedgerFormat.monthKey(month)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(LedgerFormat.monthTitle(month))備註")
                .font(.headline)
                .foregroundStyle(.white)
            TextEditor(text: $noteText)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(minHeight: 180)
            Text("備註只儲喺部機，自動儲存。")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            Spacer()
        }
        .padding(16)
        .onAppear {
            noteText = UserDefaults.standard.string(forKey: storageKey) ?? ""
        }
        .onChange(of: noteText) { _, newValue in
            UserDefaults.standard.set(newValue, forKey: storageKey)
        }
        .onChange(of: storageKey) { _, newKey in
            noteText = UserDefaults.standard.string(forKey: newKey) ?? ""
        }
    }
}

// MARK: - 訂閱 / 定期

struct SubscriptionListView: View {
    var transactions: [LedgerTransaction]

    private var subscriptions: [LedgerTransaction] {
        transactions.filter { transaction in
            transaction.status == .confirmed && transaction.category == .subscription
        }
    }

    var body: some View {
        List {
            if subscriptions.isEmpty {
                Section {
                    Text("未有訂閱交易。將 Netflix、Spotify 等交易分類揀做「訂閱」，就會喺呢度列出。")
                        .foregroundStyle(Theme.secondaryText)
                }
                .listRowBackground(Theme.card)
            } else {
                Section("訂閱 / 定期交易") {
                    ForEach(subscriptions) { transaction in
                        TransactionRowView(transaction: transaction)
                            .listRowBackground(Theme.card)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - 待確認交易 sheet

struct PendingTransactionsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var editingTransaction: LedgerTransaction? = nil

    private var pending: [LedgerTransaction] {
        transactions.filter { $0.status == .pending }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                if pending.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.accent)
                        Text("冇待確認交易")
                            .foregroundStyle(.white)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(pending) { transaction in
                                pendingCard(transaction)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("待確認交易")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("全部清除", role: .destructive) {
                        for transaction in pending {
                            modelContext.delete(transaction)
                        }
                        try? modelContext.save()
                    }
                    .disabled(pending.isEmpty)
                }
            }
            .sheet(item: $editingTransaction) { transaction in
                TransactionEditorView(transaction: transaction)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func pendingCard(_ transaction: LedgerTransaction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(transaction.merchant)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(LedgerFormat.dateTimeText(transaction.createdAt))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    if let sender = transaction.sender, !sender.isEmpty {
                        Text("來源：\(sender)")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer()
                Text(transaction.formattedAmount)
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.directionColor(transaction.direction))
            }
            HStack(spacing: 8) {
                ChipView(text: transaction.accountName, systemImage: "wallet.pass.fill", color: Theme.accent)
                ChipView(
                    text: transaction.categoryRaw,
                    systemImage: transaction.category.systemImageName,
                    color: Theme.categoryColor(transaction.category)
                )
                if transaction.needsReview {
                    ChipView(text: "請核對", systemImage: "exclamationmark.triangle.fill", color: .orange)
                }
                Spacer()
            }
            if let raw = transaction.rawMessage, !raw.isEmpty {
                Text(raw)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(3)
            }
            HStack(spacing: 10) {
                Button {
                    modelContext.delete(transaction)
                    try? modelContext.save()
                } label: {
                    Label("略過", systemImage: "xmark")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.cardLight)
                        .foregroundStyle(Theme.expense)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                Button {
                    editingTransaction = transaction
                } label: {
                    Label("編輯", systemImage: "pencil")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.cardLight)
                        .foregroundStyle(.orange)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                Button {
                    transaction.status = .confirmed
                    transaction.needsReview = false
                    let learnedCategory = transaction.customCategoryName.isEmpty ? transaction.categoryRaw : transaction.customCategoryName
                    FeatureStore.learn(merchant: transaction.merchant, categoryRaw: learnedCategory, accountName: transaction.accountName)
                    try? modelContext.save()
                } label: {
                    Label("快速新增", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.accent)
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
