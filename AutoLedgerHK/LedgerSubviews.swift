import SwiftUI
import SwiftData

// MARK: - 日曆

struct CalendarMonthView: View {
    var month: Date
    var transactions: [LedgerTransaction]
    var onSelectDay: ((Date) -> Void)? = nil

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
                Text("格仔下面係嗰日港幣支出總額（已確認）。撳任何一日會跳去每日列表睇嗰日交易。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(16)
        }
    }

    private func dayCell(_ day: Int) -> some View {
        let total = expenseTotal(onDay: day)
        let date = Calendar.current.date(byAdding: .day, value: day - 1, to: LedgerFormat.startOfMonth(month)) ?? month
        return Button {
            onSelectDay?(date)
        } label: {
            VStack(spacing: 3) {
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
        .buttonStyle(.plain)
    }
}

// MARK: - 預算

struct BudgetView: View {
    var month: Date
    var monthExpense: Int
    var transactions: [LedgerTransaction] = []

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

    private var daysInMonth: Int {
        Calendar.current.range(of: .day, in: .month, for: month)?.count ?? 30
    }

    // 今個月剩低日數：睇緊今個月就由今日計起，未來月份就成個月，過去月份就 0 日。
    private var remainingDays: Int {
        let today = Date()
        if LedgerFormat.isSameMonth(today, as: month) {
            let todayDay = Calendar.current.component(.day, from: today)
            return max(daysInMonth - todayDay + 1, 0)
        }
        if month > LedgerFormat.startOfMonth(today) {
            return daysInMonth
        }
        return 0
    }

    private var remainingBudgetMinor: Int {
        max(budgetMinor - monthExpense, 0)
    }

    private var dailyAvailableMinor: Int {
        if remainingDays <= 0 {
            return 0
        }
        return remainingBudgetMinor / remainingDays
    }

    private var monthExpenses: [LedgerTransaction] {
        transactions.filter { $0.direction == .expense }
    }

    private struct AccountSplit: Identifiable {
        var name: String
        var total: Int
        var id: String { name }
    }

    private var accountSplits: [AccountSplit] {
        var totals: [String: Int] = [:]
        for transaction in monthExpenses {
            totals[transaction.accountName, default: 0] += transaction.amountMinor
        }
        var result: [AccountSplit] = []
        for (name, total) in totals {
            result.append(AccountSplit(name: name, total: total))
        }
        result.sort { $0.total > $1.total }
        return result
    }

    private func dailyExpenseTotal(onDay day: Int) -> Int {
        var sum = 0
        for transaction in monthExpenses {
            if Calendar.current.component(.day, from: transaction.createdAt) == day {
                sum += transaction.amountMinor
            }
        }
        return sum
    }

    private var maxDailyExpense: Int {
        var maxValue = 0
        for day in 1...daysInMonth {
            maxValue = max(maxValue, dailyExpenseTotal(onDay: day))
        }
        return maxValue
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
                    dailyAvailableCard
                    accountSplitCard
                    dailyTrendCard
                }
            }
            .padding(16)
        }
        .sheet(isPresented: $showingEditor) {
            budgetEditor
        }
    }

    private var dailyAvailableCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("每日可用金額")
                .font(.headline)
                .foregroundStyle(.white)
            if remainingDays <= 0 {
                Text("呢個月已經完結。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else if remainingBudgetMinor <= 0 {
                Text("預算已經用晒，剩低 \(remainingDays) 日每日可用 $0.00。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.expense)
            } else {
                Text(LedgerFormat.hkd(dailyAvailableMinor) + " / 日")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.accent)
                Text("剩餘預算 \(LedgerFormat.hkd(remainingBudgetMinor))，今個月仲剩 \(remainingDays) 日。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var accountSplitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按付款方式分拆")
                .font(.headline)
                .foregroundStyle(.white)
            if accountSplits.isEmpty {
                Text("今個月未有已確認支出。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(accountSplits) { split in
                    accountSplitRow(split)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func accountSplitRow(_ split: AccountSplit) -> some View {
        let share = monthExpense > 0 ? Double(split.total) / Double(monthExpense) : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(split.name)
                    .foregroundStyle(.white)
                Spacer()
                Text(LedgerFormat.hkd(split.total))
                    .foregroundStyle(.white)
                Text(String(format: "%.1f%%", share * 100.0))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 52, alignment: .trailing)
            }
            .font(.subheadline)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.cardLight)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.accent)
                        .frame(width: geometry.size.width * CGFloat(share))
                }
            }
            .frame(height: 8)
        }
    }

    private var dailyTrendCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("每日支出趨勢")
                .font(.headline)
                .foregroundStyle(.white)
            if maxDailyExpense <= 0 {
                Text("今個月未有已確認支出。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(1...daysInMonth, id: \.self) { day in
                        dailyTrendBar(day: day)
                    }
                }
                .frame(height: 96)
                HStack(spacing: 2) {
                    ForEach(1...daysInMonth, id: \.self) { day in
                        Text(day % 5 == 0 || day == 1 ? "\(day)" : "")
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func dailyTrendBar(day: Int) -> some View {
        let total = dailyExpenseTotal(onDay: day)
        let height = maxDailyExpense > 0 ? CGFloat(total) / CGFloat(maxDailyExpense) * 72.0 : 0
        return VStack(spacing: 0) {
            Spacer()
            RoundedRectangle(cornerRadius: 2)
                .fill(total > 0 ? Theme.expense : Color.clear)
                .frame(height: max(height, total > 0 ? 4.0 : 0.0))
        }
        .frame(maxWidth: .infinity)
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

// MARK: - 定期交易頻率（RecurringRule 數據層未有 frequencyRaw / nextDate，
// 用 UserDefaults sidecar 存頻率，下次日期由 dayOfMonth 計出，唔改 model）

enum RecurringFrequencyStore {
    static let frequencies = ["每日", "每週", "每月"]

    private static var map: [String: String] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "recurringRuleFrequency") else { return [:] }
            return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "recurringRuleFrequency")
            }
        }
    }

    static func frequency(for rule: RecurringRule) -> String {
        switch rule.frequencyRaw.lowercased() {
        case "daily": return "每日"
        case "weekly": return "每週"
        case "monthly": return "每月"
        default: break
        }
        return map[rule.id] ?? "每月"
    }

    static func setFrequency(_ frequency: String, for rule: RecurringRule) {
        var current = map
        current[rule.id] = frequency
        map = current
    }

    static func removeFrequency(for rule: RecurringRule) {
        var current = map
        current.removeValue(forKey: rule.id)
        map = current
    }

    // 下次日期：每月 = 下一個指定號數；每週 = 7 日後；每日 = 聽日。
    static func nextDate(for rule: RecurringRule) -> Date {
        let frequency = frequency(for: rule)
        let today = Date()
        if frequency == "每日" {
            return Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
        }
        if frequency == "每週" {
            return Calendar.current.date(byAdding: .day, value: 7, to: today) ?? today
        }
        let day = min(max(rule.dayOfMonth, 1), 28)
        let todayDay = Calendar.current.component(.day, from: today)
        if todayDay < day {
            return Calendar.current.date(bySetting: .day, value: day, of: today) ?? today
        }
        let nextMonth = Calendar.current.date(byAdding: .month, value: 1, to: LedgerFormat.startOfMonth(today)) ?? today
        return Calendar.current.date(bySetting: .day, value: day, of: nextMonth) ?? nextMonth
    }
}

// MARK: - 訂閱 / 定期

struct SubscriptionListView: View {
    var transactions: [LedgerTransaction]

    @State private var rules: [RecurringRule] = []
    @State private var showingAddRule = false
    @State private var newMerchant = ""
    @State private var newAmountText = ""
    @State private var newFrequency = "每月"
    @State private var newNextDate = Date()
    @State private var newAccountName = "信用卡"
    @State private var newCategoryRaw = "訂閱"

    private var subscriptions: [LedgerTransaction] {
        transactions.filter { transaction in
            transaction.status == .confirmed && transaction.category == .subscription
        }
    }

    private var accountOptions: [String] {
        var options = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]
        for transaction in transactions {
            if !options.contains(transaction.accountName) {
                options.append(transaction.accountName)
            }
        }
        return options
    }

    var body: some View {
        List {
            Section("定期交易規則") {
                if rules.isEmpty {
                    Text("未有定期交易規則。撳右上角 + 新增，例如 Netflix 每月扣款。")
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach($rules) { $rule in
                        ruleRow(rule: $rule)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            RecurringFrequencyStore.removeFrequency(for: rules[index])
                        }
                        rules.remove(atOffsets: offsets)
                        FeatureStore.recurringRules = rules
                    }
                }
            }
            .listRowBackground(Theme.card)
            Section("訂閱交易（已確認）") {
                if subscriptions.isEmpty {
                    Text("未有訂閱交易。將 Netflix、Spotify 等交易分類揀做「訂閱」，就會喺呢度列出。")
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach(subscriptions) { transaction in
                        TransactionRowView(transaction: transaction)
                            .listRowBackground(Theme.card)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    newMerchant = ""
                    newAmountText = ""
                    newFrequency = "每月"
                    newNextDate = Date()
                    newAccountName = "信用卡"
                    newCategoryRaw = "訂閱"
                    showingAddRule = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .onAppear {
            rules = FeatureStore.recurringRules
        }
        .onChange(of: rules) { _, newValue in
            FeatureStore.recurringRules = newValue
        }
        .sheet(isPresented: $showingAddRule) {
            addRuleSheet
        }
    }

    private func ruleRow(rule: Binding<RecurringRule>) -> some View {
        let frequency = RecurringFrequencyStore.frequency(for: rule.wrappedValue)
        let nextDate = RecurringFrequencyStore.nextDate(for: rule.wrappedValue)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_HK")
        formatter.dateFormat = "yyyy年M月d日"
        let nextText = formatter.string(from: nextDate)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.wrappedValue.merchant)
                    .foregroundStyle(.white)
                Text(frequency + "・下次 " + nextText + "・" + rule.wrappedValue.categoryRaw + "・" + rule.wrappedValue.accountName)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Text(LedgerFormat.hkd(rule.wrappedValue.amountMinor))
                .foregroundStyle(Theme.expense)
            Toggle("", isOn: rule.enabled)
                .labelsHidden()
        }
        .listRowBackground(Theme.card)
    }

    private var addRuleSheet: some View {
        NavigationStack {
            Form {
                Section("新增定期交易") {
                    TextField("商戶，例如 Netflix", text: $newMerchant)
                    TextField("金額（港幣）", text: $newAmountText)
                        .keyboardType(.decimalPad)
                    Picker("頻率", selection: $newFrequency) {
                        ForEach(RecurringFrequencyStore.frequencies, id: \.self) { frequency in
                            Text(frequency).tag(frequency)
                        }
                    }
                    DatePicker("下次日期", selection: $newNextDate, displayedComponents: .date)
                    Picker("戶口", selection: $newAccountName) {
                        ForEach(accountOptions, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    Picker("分類", selection: $newCategoryRaw) {
                        ForEach(ExpenseCategory.allCases) { category in
                            Text(category.rawValue).tag(category.rawValue)
                        }
                    }
                    Text("每日 / 每週 / 每月頻率都會按設定自動產生入待確認。")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Section {
                    Button("儲存定期交易") {
                        saveNewRule()
                    }
                    .disabled(newMerchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || Double(newAmountText) == nil)
                }
            }
            .navigationTitle("新增定期交易")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingAddRule = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func saveNewRule() {
        guard let amount = Double(newAmountText), amount > 0 else { return }
        let merchant = newMerchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if merchant.isEmpty { return }
        let day = min(max(Calendar.current.component(.day, from: newNextDate), 1), 28)
        var rule = RecurringRule(
            merchant: merchant,
            amountMinor: Int((amount * 100.0).rounded()),
            categoryRaw: newCategoryRaw,
            accountName: newAccountName,
            dayOfMonth: day
        )
        rule.frequencyRaw = newFrequency == "每日" ? "daily" : newFrequency == "每週" ? "weekly" : "monthly"
        rule.nextDate = newNextDate
        rules.append(rule)
        RecurringFrequencyStore.setFrequency(newFrequency, for: rule)
        FeatureStore.recurringRules = rules
        showingAddRule = false
    }
}

// MARK: - 待確認交易 sheet

struct PendingTransactionsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var editingTransaction: LedgerTransaction? = nil

    // 主入口由 LedgerView 傳入已按 currentLedger 過濾嘅 pending，唔再自己查，
    // 先至唔會同主頁卡片數目唔一致。呢個 sheet 只讀唔改狀態，
    // 除咗用戶明確撳略過 / 編輯 / 快速新增 / 全部清除。
    private var pendingOverride: [LedgerTransaction]? = nil

    init(pending: [LedgerTransaction]) {
        self.pendingOverride = pending
    }

    // SettingsView 嘅 NavigationLink 用無參數入口：自己 @Query，
    // 但加 ledgerName == FeatureStore.currentLedger 過濾，唔好顯示其他帳本嘅待確認。
    init() {
        self.pendingOverride = nil
    }

    private var pending: [LedgerTransaction] {
        if let pendingOverride = pendingOverride {
            return pendingOverride
        }
        return transactions.filter { $0.status == .pending && $0.ledgerName == FeatureStore.currentLedger }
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
