import SwiftUI
import SwiftData

// MARK: - 日曆

struct CalendarMonthView: View {
    var month: Date
    var transactions: [LedgerTransaction]
    var onSelectDay: ((Date) -> Void)? = nil
    @AppStorage("hideBalances") private var hideBalances = false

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
                sum += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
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
                Text("格仔下面係嗰日支出總額（已確認，顯示貨幣）。撳任何一日會跳去每日列表睇嗰日交易。")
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
                    // v4.1.4：每日支出總額經 maskedBalanceText，隱藏結餘開咗就變「****」。
                    Text(FeatureStore.maskedBalanceText(total))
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
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var showingEditor = false
    @State private var budgetText = ""

    private var budgetMinor: Int {
        Int(budgetHKD * 100.0)
    }

    /// 預算以港幣輸入儲存，比較／顯示嗰陣換算做顯示貨幣。
    private var budgetDisplayMinor: Int {
        FeatureStore.convertedMinor(amountMinor: budgetMinor, currencyCode: "HKD")
    }

    private var progress: Double {
        if budgetMinor <= 0 {
            return 0
        }
        return min(Double(monthExpense) / Double(budgetDisplayMinor), 1.0)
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
        max(budgetDisplayMinor - monthExpense, 0)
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
            totals[transaction.accountName, default: 0] += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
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
                sum += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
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
                        // v4.1.4：預算金額全部經 maskedBalanceText，隱藏結餘開咗就變「****」。
                        Text("已用 \(FeatureStore.maskedBalanceText(monthExpense)) / \(FeatureStore.maskedBalanceText(budgetDisplayMinor))")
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
                        if monthExpense > budgetDisplayMinor {
                            Text("已超出預算 \(FeatureStore.maskedBalanceText(monthExpense - budgetDisplayMinor))")
                                .font(.subheadline)
                                .foregroundStyle(Theme.expense)
                        } else {
                            Text("仲剩 \(FeatureStore.maskedBalanceText(budgetDisplayMinor - monthExpense))")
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
                Text(FeatureStore.maskedBalanceText(dailyAvailableMinor) + " / 日")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.accent)
                Text("剩餘預算 \(FeatureStore.maskedBalanceText(remainingBudgetMinor))，今個月仲剩 \(remainingDays) 日。")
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
                Text(FeatureStore.maskedBalanceText(split.total))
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
            // v4.1.4：定期規則金額按原貨幣換算做顯示貨幣，隱藏結餘開咗就遮住。
            Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: rule.wrappedValue.amountMinor, currencyCode: rule.wrappedValue.currencyCode)))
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

// MARK: - 待確認交易 sheet（純睇，唔改狀態、唔刪除）

struct PendingTransactionsView: View {
    @Environment(\.dismiss) private var dismiss
    // v4.1.2：唔再自己用 @Query 查一次（佢嘅帳本／狀態篩選同主頁對唔上，
    // 先至顯示「冇待確認交易」）。直接用主頁傳入嘅同一個 pending list，
    // 主頁已經按當前帳本、待確認狀態、排除垃圾桶篩好，sheet 唔再自己篩。
    let transactions: [LedgerTransaction]

    @State private var editingTransaction: LedgerTransaction? = nil

    private var pending: [LedgerTransaction] {
        transactions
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
                            Text("呢版只係睇，唔會改動任何紀錄。唔要嘅交易請返去主頁撳 ✕，會移去垃圾桶，3 日內可以喺設定還原。")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .multilineTextAlignment(.center)
                                .padding(.top, 4)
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
            }
            .sheet(item: $editingTransaction) { transaction in
                TransactionEditorView(transaction: transaction)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func pendingCard(_ transaction: LedgerTransaction) -> some View {
        // v4.1.4：金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
        let converted = FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        let signed = transaction.direction == .expense ? -converted : converted
        let amountText = FeatureStore.maskedBalanceText(signed)
        return VStack(alignment: .leading, spacing: 10) {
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
                Text(amountText)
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
            // 呢版純睇：唔設略過 / 快速新增，唔改狀態、唔刪除。
            // 要確認或者唔要，返去主頁待確認卡處理；唔要嘅會移去垃圾桶，3 日內可以還原。
            HStack(spacing: 10) {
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
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - 垃圾桶（設定 → 已刪除待確認，只保留 3 日）

enum TrashHelper {
    /// 保留期：3 日。
    static let retentionDays = 3

    /// 刪咗超過 3 日嘅交易，自動永久刪除。喺帳目頁 onAppear 同開垃圾桶嗰陣執行。
    static func purgeExpired(context: ModelContext) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -retentionDays, to: Date()) ?? Date()
        let descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { $0.isTrashed }
        )
        guard let trashed = try? context.fetch(descriptor) else { return }
        let expired = trashed.filter { ($0.trashedAt ?? Date.distantPast) < cutoff }
        if expired.isEmpty { return }
        for transaction in expired {
            context.delete(transaction)
        }
        try? context.save()
    }

    /// 仲剩幾多日（最少 0 日）。
    static func daysLeft(for transaction: LedgerTransaction) -> Int {
        guard let trashedAt = transaction.trashedAt else { return retentionDays }
        let deadline = Calendar.current.date(byAdding: .day, value: retentionDays, to: trashedAt) ?? trashedAt
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: deadline)).day ?? 0
        return max(0, days)
    }
}

struct TrashView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<LedgerTransaction> { $0.isTrashed }, sort: \LedgerTransaction.trashedAt, order: .reverse)
    private var trashed: [LedgerTransaction]

    @State private var showingClearConfirm = false
    @State private var deleteTarget: LedgerTransaction? = nil

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if trashed.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "trash")
                        .font(.largeTitle)
                        .foregroundStyle(Theme.secondaryText)
                    Text("垃圾桶係空嘅")
                        .foregroundStyle(.white)
                    Text("刪咗嘅待確認交易會喺呢度留 3 日，3 日內可以還原，過期自動永久刪除。")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            } else {
                List {
                    Section {
                        Text("只保留 3 日：刪咗超過 3 日會自動永久刪除，之後還原唔返。")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Color.clear)
                    ForEach(trashed) { transaction in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(transaction.merchant)
                                        .foregroundStyle(.white)
                                    Text("\(transaction.accountName)・\(LedgerFormat.dateTimeText(transaction.createdAt))")
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                }
                                Spacer()
                                // v4.1.4：金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
                                Text(FeatureStore.maskedBalanceText(transaction.direction == .expense ? -FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode) : FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)))
                                    .font(.headline)
                                    .foregroundStyle(Theme.directionColor(transaction.direction))
                            }
                            // v4.1.2：兩個掣分開兩行，各自係獨立大掣（44pt 高、加 padding、
                            // 背景 + 邊框、.buttonStyle(.plain) + .contentShape），撳位完全分開，
                            // 撳「還原」唔會同時觸發「永久刪除」。
                            HStack {
                                Text("剩 \(TrashHelper.daysLeft(for: transaction)) 日自動刪除")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button {
                                    transaction.restoreFromTrash()
                                    try? modelContext.save()
                                } label: {
                                    Text("還原")
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.black)
                                        .frame(minWidth: 88, minHeight: 44)
                                        .padding(.horizontal, 16)
                                        .background(Theme.accent)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                                .contentShape(RoundedRectangle(cornerRadius: 10))
                            }
                            Button(role: .destructive) {
                                deleteTarget = transaction
                            } label: {
                                Text("永久刪除")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.red)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Color.red.opacity(0.12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(Color.red.opacity(0.6), lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Theme.card)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("已刪除待確認")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("清空垃圾桶", role: .destructive) {
                    showingClearConfirm = true
                }
                .disabled(trashed.isEmpty)
            }
        }
        .onAppear {
            TrashHelper.purgeExpired(context: modelContext)
        }
        .confirmationDialog("永久刪除全部？", isPresented: $showingClearConfirm) {
            Button("全部永久刪除", role: .destructive) {
                for transaction in trashed {
                    modelContext.delete(transaction)
                }
                try? modelContext.save()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("刪除咗就還原唔返。")
        }
        .confirmationDialog("永久刪除呢筆？", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("永久刪除", role: .destructive) {
                if let transaction = deleteTarget {
                    modelContext.delete(transaction)
                    try? modelContext.save()
                }
                deleteTarget = nil
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("刪除咗就還原唔返。")
        }
        .preferredColorScheme(.dark)
    }
}
