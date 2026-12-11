import SwiftUI
import SwiftData
import UniformTypeIdentifiers
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Widget 快照

enum WidgetSnapshot {
    static func update(transactions: [LedgerTransaction]) {
        let today = Calendar.current.startOfDay(for: Date())
        // v4.1.4：唔再只計 HKD，全部貨幣換算做顯示貨幣先加總（同 AI「今日支出」一致）。
        let todayExpense = transactions
            .filter { $0.status == .confirmed && $0.direction == .expense && $0.createdAt >= today }
            .reduce(0) { $0 + FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
        let pending = transactions.filter { $0.status == .pending }.count
        if let defaults = UserDefaults(suiteName: "group.com.wong.autoledger") {
            defaults.set(todayExpense, forKey: "widgetTodayExpenseMinor")
            defaults.set(pending, forKey: "widgetPendingCount")
            defaults.set(FeatureStore.displayCurrency, forKey: "widgetDisplayCurrency")
            defaults.set(FeatureStore.hideBalances, forKey: "widgetHideBalances")
        }
        UserDefaults.standard.set(todayExpense, forKey: "widgetTodayExpenseMinor")
        UserDefaults.standard.set(pending, forKey: "widgetPendingCount")
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        PhoneWatchSession.shared.pushSnapshot(todayExpenseMinor: todayExpense, pendingCount: pending)
    }
}

// MARK: - 功能中心（設定入面）

struct FeatureCenterView: View {
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            List {
                Section("自動化規則") {
                    NavigationLink { AutoConfirmView() } label: {
                        Label("自動確認規則", systemImage: "checkmark.seal.fill")
                    }
                    NavigationLink { LearnedMerchantsView() } label: {
                        Label("分類學習紀錄", systemImage: "brain.head.profile")
                    }
                    NavigationLink { RecurringRulesView() } label: {
                        Label("訂閱 / 定期自動產生", systemImage: "repeat.circle.fill")
                    }
                    NavigationLink { AlertSettingsView() } label: {
                        Label("預算 / 異常提醒", systemImage: "bell.badge.fill")
                    }
                }
                .listRowBackground(Theme.card)
                Section("入帳方式") {
                    NavigationLink { ReceiptOCRView() } label: {
                        Label("收據影相 OCR 入帳", systemImage: "camera.viewfinder")
                    }
                    NavigationLink { VoiceEntryView() } label: {
                        Label("語音入帳", systemImage: "mic.fill")
                    }
                    NavigationLink { StatementImportView() } label: {
                        Label("匯入月結單 CSV / PDF", systemImage: "doc.text.fill")
                    }
                }
                .listRowBackground(Theme.card)
                Section("財務工具") {
                    NavigationLink { CardRulesView() } label: {
                        Label("信用卡還款 / 回贈", systemImage: "creditcard.fill")
                    }
                    NavigationLink { SplitBillView() } label: {
                        Label("AA 分帳", systemImage: "person.2.fill")
                    }
                    NavigationLink { ForecastView() } label: {
                        Label("現金流預測", systemImage: "chart.line.uptrend.xyaxis")
                    }
                    NavigationLink { SavingsGoalsView() } label: {
                        Label("儲蓄目標", systemImage: "target")
                    }
                    NavigationLink { CurrencyView() } label: {
                        Label("多貨幣換算", systemImage: "dollarsign.arrow.circlepath")
                    }
                }
                .listRowBackground(Theme.card)
                Section("資料同共享") {
                    NavigationLink { BackupView() } label: {
                        Label("備份 / 還原 / 共享帳本", systemImage: "externaldrive.fill")
                    }
                    NavigationLink { LedgersView() } label: {
                        Label("多帳本", systemImage: "books.vertical.fill")
                    }
                    NavigationLink { CustomCategoriesView() } label: {
                        Label("自訂分類", systemImage: "square.grid.2x2.fill")
                    }
                    NavigationLink { SecurityView() } label: {
                        Label("Face ID 鎖", systemImage: "faceid")
                    }
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("全部功能")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func featureForm<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
    ZStack {
        Theme.background.ignoresSafeArea()
        Form { content() }
            .scrollContentBackground(.hidden)
    }
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
}

// MARK: - 自動確認

struct AutoConfirmView: View {
    @State private var thresholdText = ""
    @State private var trustedText = ""
    @State private var trusted: [String] = []

    var body: some View {
        featureForm(title: "自動確認規則") {
            Section("細額自動確認") {
                Text("金額細過門檻嘅自動交易會直接入帳，唔入待確認。0 = 關閉。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                HStack {
                    Text("門檻（港幣）")
                    Spacer()
                    TextField("0", text: $thresholdText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 100)
                }
                Button("儲存門檻") {
                    FeatureStore.autoConfirmThresholdHKD = Double(thresholdText) ?? 0
                }
            }
            .listRowBackground(Theme.card)
            Section("信任商戶（永遠自動確認）") {
                ForEach(trusted, id: \.self) { name in
                    Text(name)
                }
                .onDelete { offsets in
                    trusted.remove(atOffsets: offsets)
                    FeatureStore.trustedMerchants = trusted
                }
                HStack {
                    TextField("商戶名，例如 港鐵", text: $trustedText)
                    Button("新增") {
                        let name = trustedText.trimmingCharacters(in: .whitespaces)
                        if !name.isEmpty && !trusted.contains(name) {
                            trusted.append(name)
                            FeatureStore.trustedMerchants = trusted
                        }
                        trustedText = ""
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            thresholdText = String(format: "%.0f", FeatureStore.autoConfirmThresholdHKD)
            trusted = FeatureStore.trustedMerchants
        }
    }
}

struct LearnedMerchantsView: View {
    @State private var map: [String: String] = [:]
    @State private var searchText = ""
    @State private var newMerchant = ""
    @State private var newCategoryRaw = "餐飲"
    @State private var newAccount = "現金"
    @State private var editingMerchant: String? = nil
    @State private var editingCategoryRaw = "餐飲"
    @State private var editingAccount = "現金"

    private let accountOptions = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]

    private var categoryOptions: [String] {
        var options = ExpenseCategory.allCases.map { $0.rawValue }
        for custom in FeatureStore.customCategories where !options.contains(custom.name) {
            options.append(custom.name)
        }
        return options
    }

    private struct MerchantItem {
        var merchant: String
        var account: String
    }

    private struct MerchantGroup {
        var category: String
        var items: [MerchantItem]
    }

    private var groupedMerchants: [MerchantGroup] {
        var groups: [String: [MerchantItem]] = [:]
        for (key, value) in map {
            let parts = value.components(separatedBy: "|")
            let category = parts.first ?? "其他"
            let account = parts.count > 1 ? parts[1] : ""
            let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
            if !query.isEmpty && !key.lowercased().contains(query) && !category.lowercased().contains(query) {
                continue
            }
            groups[category, default: []].append(MerchantItem(merchant: key, account: account))
        }
        var result: [MerchantGroup] = []
        for category in groups.keys.sorted() {
            let items = (groups[category] ?? []).sorted { $0.merchant < $1.merchant }
            result.append(MerchantGroup(category: category, items: items))
        }
        return result
    }

    var body: some View {
        featureForm(title: "分類學習") {
            Section {
                Text("你編輯交易改分類/戶口之後，app 會記住商戶，下次自動入帳會用返。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                TextField("搜尋商戶或分類", text: $searchText)
            }
            .listRowBackground(Theme.card)
            Section("自己加商戶規則") {
                TextField("商戶名，例如 麥當勞", text: $newMerchant)
                Picker("分類", selection: $newCategoryRaw) {
                    ForEach(categoryOptions, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                Picker("戶口", selection: $newAccount) {
                    ForEach(accountOptions, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                Button("新增規則") {
                    let name = newMerchant.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        FeatureStore.learn(merchant: name, categoryRaw: newCategoryRaw, accountName: newAccount)
                        map = FeatureStore.learnedMap
                        newMerchant = ""
                    }
                }
                .disabled(newMerchant.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .listRowBackground(Theme.card)
            if let editingMerchant = editingMerchant {
                Section("改分類：\(editingMerchant)") {
                    Picker("分類", selection: $editingCategoryRaw) {
                        ForEach(categoryOptions, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    Picker("戶口", selection: $editingAccount) {
                        ForEach(accountOptions, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    Button("儲存修改") {
                        FeatureStore.learn(merchant: editingMerchant, categoryRaw: editingCategoryRaw, accountName: editingAccount)
                        map = FeatureStore.learnedMap
                        self.editingMerchant = nil
                    }
                    Button("取消") {
                        self.editingMerchant = nil
                    }
                    .foregroundStyle(Theme.secondaryText)
                }
                .listRowBackground(Theme.card)
            }
            if groupedMerchants.isEmpty {
                Section {
                    Text("未有學習紀錄。")
                        .foregroundStyle(Theme.secondaryText)
                }
                .listRowBackground(Theme.card)
            }
            ForEach(groupedMerchants, id: \.category) { group in
                Section(group.category) {
                    ForEach(group.items, id: \.merchant) { item in
                        Button {
                            editingMerchant = item.merchant
                            let parts = (map[item.merchant] ?? "").components(separatedBy: "|")
                            editingCategoryRaw = parts.first ?? group.category
                            editingAccount = parts.count > 1 ? parts[1] : "現金"
                        } label: {
                            HStack {
                                Text(item.merchant)
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(item.account)
                                    .foregroundStyle(Theme.secondaryText)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            map.removeValue(forKey: group.items[index].merchant)
                        }
                        FeatureStore.learnedMap = map
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .onAppear { map = FeatureStore.learnedMap }
    }
}

// MARK: - 定期交易

struct RecurringRulesView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var rules: [RecurringRule] = []
    @State private var merchant = ""
    @State private var amountText = ""
    @State private var dayText = "1"
    @State private var categoryRaw = "訂閱"
    @State private var accountName = "信用卡"

    var body: some View {
        featureForm(title: "定期自動產生") {
            Section("規則") {
                if rules.isEmpty {
                    Text("未有規則。加咗之後，每月到指定日子開 app 就會自動產生一筆入待確認。")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(rules) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.merchant)
                            Text("每月 " + String(rule.dayOfMonth) + " 號・" + rule.categoryRaw + "・" + rule.accountName)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)))
                            .foregroundStyle(Theme.expense)
                    }
                }
                .onDelete { offsets in
                    rules.remove(atOffsets: offsets)
                    FeatureStore.recurringRules = rules
                }
            }
            .listRowBackground(Theme.card)
            Section("新增規則") {
                TextField("名稱，例如 Netflix", text: $merchant)
                TextField("金額（港幣）", text: $amountText)
                    .keyboardType(.decimalPad)
                TextField("每月幾號（1-28）", text: $dayText)
                    .keyboardType(.numberPad)
                Picker("分類", selection: $categoryRaw) {
                    ForEach(ExpenseCategory.allCases) { category in
                        Text(category.rawValue).tag(category.rawValue)
                    }
                }
                Picker("戶口", selection: $accountName) {
                    ForEach(["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"], id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                Button("新增") { addRule() }
                    .disabled(merchant.isEmpty || Double(amountText) == nil)
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { rules = FeatureStore.recurringRules }
    }

    private func addRule() {
        guard let amount = Double(amountText), amount > 0 else { return }
        let day = min(max(Int(dayText) ?? 1, 1), 28)
        rules.append(RecurringRule(
            merchant: merchant,
            amountMinor: Int((amount * 100.0).rounded()),
            categoryRaw: categoryRaw,
            accountName: accountName,
            dayOfMonth: day
        ))
        FeatureStore.recurringRules = rules
        RecurringGenerator.generateDue(context: modelContext)
        merchant = ""
        amountText = ""
    }
}

// MARK: - 提醒設定

struct AlertSettingsView: View {
    @AppStorage("monthlyBudgetHKD") private var budgetHKD: Double = 0
    @State private var budgetText = ""
    @State private var anomalyText = ""
    @State private var message = ""

    var body: some View {
        featureForm(title: "預算 / 異常提醒") {
            Section("每月預算") {
                TextField("預算（港幣）", text: $budgetText)
                    .keyboardType(.decimalPad)
                Text("支出去到預算 80% 同超支嗰陣會彈本機通知。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section("異常消費") {
                TextField("單筆門檻（港幣）", text: $anomalyText)
                    .keyboardType(.decimalPad)
                Text("單筆支出大過門檻會即刻提醒核對。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section {
                Button("儲存並開啟通知權限") {
                    budgetHKD = Double(budgetText) ?? 0
                    if let value = Double(anomalyText), value > 0 {
                        FeatureStore.anomalyThresholdHKD = value
                    }
                    NotificationHelper.requestAuthorization()
                    NotificationHelper.refreshCardReminders()
                    message = "已儲存。通知權限如果之前拒絕咗，要去系統設定開啟。"
                }
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            budgetText = budgetHKD > 0 ? String(format: "%.0f", budgetHKD) : ""
            anomalyText = String(format: "%.0f", FeatureStore.anomalyThresholdHKD)
        }
    }
}

// MARK: - 信用卡 / 回贈

struct CardRulesView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var cards: [CardRule] = []
    @State private var cardAccountMap: [String: String] = [:]
    @State private var newLast4 = ""
    @State private var newCardAccount = "信用卡"
    @State private var name = ""
    @State private var statementText = "1"
    @State private var dueText = "21"
    @State private var cashbackText = ""

    // v4.1.4：回贈按逐筆交易原貨幣換算做顯示貨幣先加總，唔再當全部係港幣。
    private var totalCashback: Int {
        transactions.filter { $0.status == .confirmed }.reduce(0) { $0 + FeatureStore.convertedMinor(amountMinor: $1.cashbackMinor, currencyCode: $1.currencyCode) }
    }

    var body: some View {
        featureForm(title: "信用卡還款 / 回贈") {
            Section("回贈總覽") {
                Text("已記錄回贈：" + FeatureStore.maskedBalanceText(totalCashback))
                Text("回贈率設定好之後，新交易入帳會按戶口名配對卡名計算回贈。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section("我嘅卡") {
                ForEach(cards) { card in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.name)
                        Text("截數每月 " + String(card.statementDay) + " 號・還款每月 " + String(card.dueDay) + " 號・回贈 " + String(format: "%.2f%%", card.cashbackPercent))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                        Text("本月支出：" + FeatureStore.maskedBalanceText(monthSpend(cardName: card.name)))
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                    }
                }
                .onDelete { offsets in
                    cards.remove(atOffsets: offsets)
                    FeatureStore.cardRules = cards
                    NotificationHelper.refreshCardReminders()
                }
            }
            .listRowBackground(Theme.card)
            Section("卡片對應（卡尾號 → 戶口）") {
                Text("收到銀行訊息嗰陣，app 會用卡尾號搵返對應戶口入帳。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if cardAccountMap.isEmpty {
                    Text("未有對應。")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(cardAccountMap.keys.sorted()), id: \.self) { last4 in
                    Button {
                        newLast4 = last4
                        newCardAccount = cardAccountMap[last4] ?? "信用卡"
                    } label: {
                        HStack {
                            Text("尾號 " + last4)
                                .foregroundStyle(.white)
                            Text("→")
                                .foregroundStyle(Theme.secondaryText)
                            Text(cardAccountMap[last4] ?? "")
                                .foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    let keys = Array(cardAccountMap.keys.sorted())
                    for index in offsets {
                        cardAccountMap.removeValue(forKey: keys[index])
                    }
                    FeatureStore.cardAccountMap = cardAccountMap
                }
                TextField("卡尾號 4 位，例如 1234", text: $newLast4)
                    .keyboardType(.numberPad)
                Picker("對應戶口", selection: $newCardAccount) {
                    ForEach(["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"], id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                Button(cardAccountMap[newLast4] == nil ? "新增對應" : "更新對應") {
                    let last4 = newLast4.trimmingCharacters(in: .whitespaces)
                    if last4.count == 4 {
                        cardAccountMap[last4] = newCardAccount
                        FeatureStore.cardAccountMap = cardAccountMap
                        newLast4 = ""
                    }
                }
                .disabled(newLast4.trimmingCharacters(in: .whitespaces).count != 4)
            }
            .listRowBackground(Theme.card)
            Section("新增卡") {
                TextField("卡名（要同戶口名一樣先配對到）", text: $name)
                TextField("截數日（1-28）", text: $statementText)
                    .keyboardType(.numberPad)
                TextField("還款日（1-28）", text: $dueText)
                    .keyboardType(.numberPad)
                TextField("回贈率 %，例如 2", text: $cashbackText)
                    .keyboardType(.decimalPad)
                Button("新增並設定提醒") { addCard() }
                    .disabled(name.isEmpty)
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { cards = FeatureStore.cardRules; cardAccountMap = FeatureStore.cardAccountMap }
    }

    // v4.1.4：唔再只計 HKD，外幣按匯率換算做顯示貨幣計入。
    private func monthSpend(cardName: String) -> Int {
        let month = LedgerFormat.month(byAdding: 0, to: Date())
        return transactions
            .filter { $0.accountName == cardName && $0.status == .confirmed && $0.direction == .expense && LedgerFormat.isSameMonth($0.createdAt, as: month) }
            .reduce(0) { $0 + FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
    }

    private func addCard() {
        cards.append(CardRule(
            name: name,
            statementDay: min(max(Int(statementText) ?? 1, 1), 28),
            dueDay: min(max(Int(dueText) ?? 21, 1), 28),
            cashbackPercent: Double(cashbackText) ?? 0
        ))
        FeatureStore.cardRules = cards
        NotificationHelper.requestAuthorization()
        NotificationHelper.refreshCardReminders()
        name = ""
        cashbackText = ""
    }
}

// MARK: - AA 分帳

struct SplitBillView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var merchant = ""
    @State private var totalText = ""
    @State private var peopleText = "2"
    @State private var namesText = ""
    @State private var message = ""

    private var splits: [LedgerTransaction] {
        transactions.filter { !$0.splitInfo.isEmpty }
    }

    var body: some View {
        featureForm(title: "AA 分帳") {
            Section("新增分帳") {
                TextField("項目，例如 同朋友食飯", text: $merchant)
                TextField("總額（港幣）", text: $totalText)
                    .keyboardType(.decimalPad)
                TextField("人數（包括你）", text: $peopleText)
                    .keyboardType(.numberPad)
                TextField("朋友名（逗號分隔，可選）", text: $namesText)
                Button("入帳（你嗰份入支出，其餘記應收）") { addSplit() }
                    .disabled(merchant.isEmpty || Double(totalText) == nil)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
            Section("分帳紀錄") {
                if splits.isEmpty {
                    Text("未有分帳紀錄。")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(splits) { transaction in
                    VStack(alignment: .leading, spacing: 2) {
                        // v4.1.4：金額經 maskedBalanceText 遮住；splitInfo 係已拼好嘅字串，用 maskedText 遮入面嘅金額。
                        Text(transaction.merchant + " " + (hideBalances ? "****" : transaction.formattedAmount))
                        Text(FeatureStore.maskedText(transaction.splitInfo))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    private func addSplit() {
        guard let total = Double(totalText), total > 0 else { return }
        let people = max(Int(peopleText) ?? 2, 2)
        let totalMinor = Int((total * 100.0).rounded())
        let shareMinor = totalMinor / people
        let owedMinor = totalMinor - shareMinor
        let names = namesText.isEmpty ? "朋友" : namesText
        let transaction = LedgerTransaction(
            amountMinor: shareMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
            category: .dining,
            fingerprint: "split-" + UUID().uuidString,
            source: .manual,
            status: .confirmed,
            accountName: "現金",
            note: "AA 分帳"
        )
        transaction.ledgerName = FeatureStore.currentLedger
        // v4.1.4：分帳總額以港幣輸入，換算做顯示貨幣先儲存；
        // 注意：splitInfo 存唔遮嘅金額（顯示嗰陣先經 maskedText 遮），唔好將「****」寫入資料。
        let displayTotal = LedgerFormat.display(FeatureStore.convertedMinor(amountMinor: totalMinor, currencyCode: "HKD"))
        let displayOwed = LedgerFormat.display(FeatureStore.convertedMinor(amountMinor: owedMinor, currencyCode: "HKD"))
        let displayShare = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: shareMinor, currencyCode: "HKD"))
        let displayOwedMasked = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: owedMinor, currencyCode: "HKD"))
        transaction.splitInfo = "總額 " + displayTotal + "・" + String(people) + " 人・" + names + " 欠你 " + displayOwed
        modelContext.insert(transaction)
        try? modelContext.save()
        message = "已入帳，你嗰份 " + displayShare + "，" + names + " 欠你 " + displayOwedMasked + "。"
        merchant = ""
        totalText = ""
    }
}

// MARK: - 現金流預測

struct ForecastView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    private var forecastLines: [String] {
        var lines: [String] = []
        var incomeSamples: [Int] = []
        var expenseSamples: [Int] = []
        for offset in [-3, -2, -1] {
            let month = LedgerFormat.month(byAdding: offset, to: Date())
            let confirmed = LedgerStats.confirmed(transactions, in: month)
            incomeSamples.append(LedgerStats.total(confirmed, direction: .income))
            expenseSamples.append(LedgerStats.total(confirmed, direction: .expense))
        }
        let avgIncome = incomeSamples.reduce(0, +) / max(incomeSamples.count, 1)
        let avgExpense = expenseSamples.reduce(0, +) / max(expenseSamples.count, 1)
        // v4.1.4：定期規則金額按各自原貨幣換算做顯示貨幣先加總，
        // 唔可以直接將 HKD 假設嘅 raw minor 加落已經換算咗嘅今個月支出。
        let recurringTotal = FeatureStore.recurringRules
            .filter { $0.enabled && $0.directionRaw == "expense" }
            .reduce(0) { $0 + FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
        let thisMonth = LedgerFormat.month(byAdding: 0, to: Date())
        let current = LedgerStats.confirmed(transactions, in: thisMonth)
        let currentExpense = LedgerStats.total(current, direction: .expense)
        let currentIncome = LedgerStats.total(current, direction: .income)
        let predictedExpense = max(avgExpense, currentExpense + recurringTotal)
        let predictedBalance = max(avgIncome, currentIncome) - predictedExpense
        // v4.1.4：上面嘅平均數／今個月數已經係顯示貨幣 minor，直接經 maskedBalanceText 顯示，
        // 唔好再經 convertedMinor 換算多次；隱藏結餘開咗就變「****」。
        lines.append("過去 3 個月平均收入：" + FeatureStore.maskedBalanceText(avgIncome))
        lines.append("過去 3 個月平均支出：" + FeatureStore.maskedBalanceText(avgExpense))
        lines.append("每月定期支出合計：" + FeatureStore.maskedBalanceText(recurringTotal))
        lines.append("今個月已支出：" + FeatureStore.maskedBalanceText(currentExpense))
        lines.append("預測今個月總支出約：" + FeatureStore.maskedBalanceText(predictedExpense))
        lines.append("預測月尾結餘約：" + FeatureStore.maskedBalanceText(predictedBalance))
        if predictedBalance < 0 {
            lines.append("預測會入不敷支，建議減少非必要支出或者調整預算。")
        }
        return lines
    }

    var body: some View {
        featureForm(title: "現金流預測") {
            Section("預測（本機計算）") {
                ForEach(forecastLines, id: \.self) { line in
                    Text(line)
                }
                Text("用過去 3 個月平均同定期支出推算，只供參考。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
    }
}

// MARK: - 儲蓄目標

struct SavingsGoalsView: View {
    @State private var goals: [SavingsGoal] = []
    @State private var name = ""
    @State private var targetText = ""
    @State private var addText: [String: String] = [:]

    var body: some View {
        featureForm(title: "儲蓄目標") {
            Section("目標") {
                if goals.isEmpty {
                    Text("未有目標。")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(goals) { goal in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(goal.name)
                            Spacer()
                            // v4.1.4：儲蓄目標以港幣儲存，換算做顯示貨幣顯示；隱藏結餘開咗就遮住。
                            Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: goal.savedMinor, currencyCode: "HKD")) + " / " + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: goal.targetMinor, currencyCode: "HKD")))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        ProgressView(value: goal.targetMinor > 0 ? min(Double(goal.savedMinor) / Double(goal.targetMinor), 1.0) : 0)
                            .tint(Theme.accent)
                        HStack {
                            TextField("存入金額", text: binding(for: goal.id))
                                .keyboardType(.decimalPad)
                            Button("存入") { deposit(goalID: goal.id) }
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                .onDelete { offsets in
                    goals.remove(atOffsets: offsets)
                    FeatureStore.savingsGoals = goals
                }
            }
            .listRowBackground(Theme.card)
            Section("新增目標") {
                TextField("名稱，例如 旅行基金", text: $name)
                TextField("目標金額（港幣）", text: $targetText)
                    .keyboardType(.decimalPad)
                Button("新增") {
                    guard let target = Double(targetText), target > 0, !name.isEmpty else { return }
                    goals.append(SavingsGoal(name: name, targetMinor: Int((target * 100.0).rounded())))
                    FeatureStore.savingsGoals = goals
                    name = ""
                    targetText = ""
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { goals = FeatureStore.savingsGoals }
    }

    private func binding(for id: String) -> Binding<String> {
        Binding(
            get: { addText[id] ?? "" },
            set: { addText[id] = $0 }
        )
    }

    private func deposit(goalID: String) {
        guard let amount = Double(addText[goalID] ?? ""), amount > 0 else { return }
        for index in goals.indices where goals[index].id == goalID {
            goals[index].savedMinor += Int((amount * 100.0).rounded())
        }
        FeatureStore.savingsGoals = goals
        addText[goalID] = ""
    }
}

// MARK: - 多貨幣

struct CurrencyView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var rates: [String: Double] = [:]
    @State private var message = ""

    private let codes = ["USD", "JPY", "CNY", "EUR", "GBP"]

    var body: some View {
        featureForm(title: "多貨幣換算") {
            Section("匯率（1 單位 = 港幣）") {
                ForEach(codes, id: \.self) { code in
                    HStack {
                        Text(code)
                        Spacer()
                        Text(String(format: "%.4f", rates[code] ?? 0))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Button("上網更新匯率（免費來源）") {
                    Task {
                        let ok = await FeatureStore.refreshExchangeRates()
                        rates = FeatureStore.exchangeRates
                        message = ok ? "匯率已更新。" : "更新失敗，繼續用離線匯率。"
                    }
                }
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
                Text("冇網絡嗰陣會用上次/預設匯率，唔會阻住記帳。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section("外幣交易折合港幣") {
                let foreign = transactions.filter { $0.currencyCode != "HKD" && $0.status == .confirmed }
                if foreign.isEmpty {
                    Text("未有外幣交易。")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(foreign.prefix(20))) { transaction in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(transaction.merchant)
                            // v4.1.4：原貨幣金額同換算金額都要遮；換算改做顯示貨幣，唔再硬寫港幣。
                            Text(hideBalances ? "****" : transaction.formattedAmount)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        Text(hideBalances ? "****" : "≈ " + FeatureStore.convertedText(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { rates = FeatureStore.exchangeRates }
    }
}

// MARK: - 備份 / 還原 / 共享

struct BackupView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var exportURL: URL? = nil
    @State private var showingImporter = false
    @State private var message = ""

    var body: some View {
        featureForm(title: "備份 / 還原 / 共享") {
            Section("備份") {
                if let exportURL = exportURL {
                    ShareLink(item: exportURL) {
                        Label("分享備份檔", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Button("產生備份檔") {
                        exportURL = makeBackupFile()
                    }
                }
                Text("備份包含全部交易、期初結餘、自訂分類、定期規則、卡同目標。存去檔案/iCloud Drive 就得。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section("還原 / 共享帳本") {
                Button("匯入備份檔（合併，唔覆蓋）") {
                    showingImporter = true
                }
                Text("共享帳本做法：將備份檔傳畀屋企人（AirDrop/訊息/iCloud Drive 共享資料夾），對方喺度匯入就會合併，重複交易自動略過。證書簽名版用唔到 CloudKit 即時同步，所以用檔案共享代替，唔使開帳戶。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json, .data]) { result in
            handleImport(result)
        }
    }

    private func makeBackupFile() -> URL? {
        guard let data = BackupHelper.makeBackupData(transactions: transactions) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("auto-ledger-backup.json")
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            guard let data = try? Data(contentsOf: url) else {
                message = "讀唔到檔案。"
                return
            }
            message = BackupHelper.restore(data: data, context: modelContext)
        case .failure(let error):
            message = "匯入失敗：" + error.localizedDescription
        }
    }
}

// MARK: - 多帳本

struct LedgersView: View {
    @State private var ledgers: [String] = []
    @State private var current = "個人"
    @State private var newName = ""

    var body: some View {
        featureForm(title: "多帳本") {
            Section("目前帳本") {
                ForEach(ledgers, id: \.self) { name in
                    Button {
                        current = name
                        FeatureStore.currentLedger = name
                    } label: {
                        HStack {
                            Text(name)
                                .foregroundStyle(.white)
                            Spacer()
                            if name == current {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    let removed = offsets.map { ledgers[$0] }
                    if removed.contains("個人") {
                        return
                    }
                    ledgers.remove(atOffsets: offsets)
                    if ledgers.isEmpty {
                        ledgers = ["個人"]
                    }
                    FeatureStore.ledgers = ledgers
                    if !ledgers.contains(current) {
                        current = ledgers[0]
                        FeatureStore.currentLedger = current
                    }
                }
                Text("新交易會入目前帳本；帳目頁只顯示目前帳本。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section("新增帳本") {
                HStack {
                    TextField("名稱，例如 旅行 / 生意", text: $newName)
                    Button("新增") {
                        let name = newName.trimmingCharacters(in: .whitespaces)
                        if !name.isEmpty && !ledgers.contains(name) {
                            ledgers.append(name)
                            FeatureStore.ledgers = ledgers
                        }
                        newName = ""
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            ledgers = FeatureStore.ledgers
            current = FeatureStore.currentLedger
        }
    }
}

// MARK: - 自訂分類

struct CustomCategoriesView: View {
    @State private var categories: [CustomCategory] = []
    @State private var showingEditor = false
    @State private var editingOldName: String? = nil
    @State private var editingName = ""
    @State private var editingIcon = "🏷️"
    @State private var editingColorHex = "2ED573"

    var body: some View {
        featureForm(title: "自訂分類") {
            Section("我嘅分類（撳入去改名、換圖示、改顏色）") {
                if categories.isEmpty {
                    Text("未有自訂分類。")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(categories) { category in
                    Button {
                        openEditor(oldName: category.name, name: category.name, icon: category.icon, colorHex: category.colorHex)
                    } label: {
                        HStack(spacing: 12) {
                            Text(category.icon)
                                .font(.title2)
                                .frame(width: 34, height: 34)
                                .background(Color(hex: category.colorHex).opacity(0.16))
                                .clipShape(Circle())
                            Text(category.name)
                                .foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    categories.remove(atOffsets: offsets)
                    FeatureStore.customCategories = categories
                }
            }
            .listRowBackground(Theme.card)
            Section {
                Button("新增分類") {
                    openEditor(oldName: nil, name: "", icon: "🏷️", colorHex: "2ED573")
                }
                .foregroundStyle(Theme.accent)
                Text("新增交易嗰陣可以揀自訂分類；分類學習亦會記住。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
        .sheet(isPresented: $showingEditor) {
            CustomCategoryEditor(initialName: editingName, initialIcon: editingIcon, initialColorHex: editingColorHex) { saved in
                saveEdited(saved)
            }
        }
        .onAppear { categories = FeatureStore.customCategories }
    }

    private func openEditor(oldName: String?, name: String, icon: String, colorHex: String) {
        editingOldName = oldName
        editingName = name
        editingIcon = icon
        editingColorHex = colorHex
        showingEditor = true
    }

    private func saveEdited(_ saved: CustomCategory) {
        var updated = FeatureStore.customCategories
        if let oldName = editingOldName {
            updated.removeAll { $0.name == oldName }
        }
        updated.removeAll { $0.name == saved.name }
        updated.append(saved)
        FeatureStore.customCategories = updated
        categories = updated
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "").replacingOccurrences(of: "0x", with: "")
        Scanner(string: cleaned).scanHexInt64(&value)
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}

// MARK: - Face ID

struct SecurityView: View {
    @State private var enabled = false

    var body: some View {
        featureForm(title: "Face ID 鎖") {
            Section {
                Toggle("開 app 需要 Face ID / 密碼", isOn: $enabled)
                    .onChange(of: enabled) { _, newValue in
                        FeatureStore.faceIDEnabled = newValue
                    }
                Text("開啟之後，每次開 app 都要驗證先睇到帳目。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { enabled = FeatureStore.faceIDEnabled }
    }
}

// MARK: - 月結單匯入

struct StatementImportView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var showingImporter = false
    @State private var message = ""

    var body: some View {
        featureForm(title: "匯入月結單") {
            Section {
                Button("揀 CSV / PDF 月結單") {
                    showingImporter = true
                }
                Text("支援銀行 CSV 同文字型 PDF。匯入嘅交易會入待確認，你核對先正式入帳；重複行自動略過。舊帳 CSV 亦可以用呢度匯入。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.commaSeparatedText, .pdf, .plainText, .data]) { result in
            handleImport(result)
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            if url.pathExtension.lowercased() == "pdf" {
                message = StatementImporter.importPDF(url: url, context: modelContext, ledgerName: FeatureStore.currentLedger)
            } else if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
                message = StatementImporter.importCSV(text: text, context: modelContext, ledgerName: FeatureStore.currentLedger)
            } else {
                message = "讀唔到檔案，或者唔係 UTF-8 文字。"
            }
        case .failure(let error):
            message = "匯入失敗：" + error.localizedDescription
        }
    }
}
