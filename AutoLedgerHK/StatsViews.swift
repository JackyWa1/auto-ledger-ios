import SwiftUI
import SwiftData
import Charts

// MARK: - 統計

struct StatsView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var monthOffset = 0
    @State private var direction: TransactionDirection = .expense
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    @State private var editingTransaction: LedgerTransaction? = nil
    @State private var selectedMerchant: String? = nil
    @State private var showingMerchantSheet = false
    @State private var selectedPieCategory: ExpenseCategory? = nil
    @State private var selectedAngle: Double? = nil

    private var displayedMonth: Date {
        LedgerFormat.month(byAdding: monthOffset, to: Date())
    }

    // v4.1.6：統計只計當前帳本（同 FeatureStore.currentLedger 共用 "currentLedger" key）。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { $0.ledgerName == currentLedger }
    }

    private var monthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: displayedMonth)
    }

    // v4.1.6：顯示月份全部已確認轉賬（按建立時間倒序）。
    private var monthTransfers: [LedgerTransaction] {
        monthConfirmed.filter { $0.direction == .transfer }
    }

    private var transferTotal: Int {
        LedgerStats.total(monthConfirmed, direction: .transfer)
    }

    private var categoryTotals: [LedgerStats.CategoryTotal] {
        LedgerStats.categoryTotals(monthConfirmed, direction: direction)
    }

    private var grandTotal: Int {
        LedgerStats.total(monthConfirmed, direction: direction)
    }

    // v4.1.6：商戶排名 — 今個月支出按商戶加總，頭 10 名。
    private struct MerchantTotal: Identifiable {
        var merchant: String
        var total: Int
        var id: String { merchant }
    }

    private var merchantRanking: [MerchantTotal] {
        var totals: [String: Int] = [:]
        for transaction in monthConfirmed where transaction.direction == .expense {
            totals[transaction.merchant, default: 0] += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        }
        var result: [MerchantTotal] = []
        for (merchant, total) in totals {
            result.append(MerchantTotal(merchant: merchant, total: total))
        }
        result.sort { $0.total > $1.total }
        return Array(result.prefix(10))
    }

    private var currentMonthExpenseTotal: Int {
        LedgerStats.total(monthConfirmed, direction: .expense)
    }

    // v4.1.6：選中商戶今個月全部已確認支出交易。
    private var selectedMerchantTransactions: [LedgerTransaction] {
        guard let merchant = selectedMerchant else { return [] }
        return monthConfirmed.filter { $0.direction == .expense && $0.merchant == merchant }
    }

    // v4.1.6：圓餅圖選中分類今個月全部已確認支出交易。
    private var selectedCategoryTransactions: [LedgerTransaction] {
        guard let category = selectedPieCategory else { return [] }
        return monthConfirmed.filter { $0.direction == .expense && $0.category == category }
    }

    private var selectedCategoryTotal: Int {
        guard let category = selectedPieCategory else { return 0 }
        var sum = 0
        for transaction in selectedCategoryTransactions {
            sum += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        }
        return sum
    }

    private struct MonthBar: Identifiable {
        var month: Date
        var segments: [LedgerStats.CategoryTotal]
        var total: Int
        var id: Date { month }
    }

    private var lastSixMonths: [MonthBar] {
        var bars: [MonthBar] = []
        for offset in stride(from: monthOffset - 5, through: monthOffset, by: 1) {
            let month = LedgerFormat.month(byAdding: offset, to: Date())
            let confirmed = LedgerStats.confirmed(ledgerTransactions, in: month)
            let segments = LedgerStats.categoryTotals(confirmed, direction: direction)
            let total = LedgerStats.total(confirmed, direction: direction)
            bars.append(MonthBar(month: month, segments: segments, total: total))
        }
        return bars
    }

    private var maxBarTotal: Int {
        var maximum = 1
        for bar in lastSixMonths {
            if bar.total > maximum {
                maximum = bar.total
            }
        }
        return maximum
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        MonthSwitcher(monthOffset: $monthOffset)
                        directionToggle
                        chartCard
                        pieChartCard
                        breakdownCard
                        merchantRankingCard
                    }
                    .padding(16)
                }
            }
            .navigationTitle(AppLanguage.text("統計", "Stats", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editingTransaction) { transaction in
                TransactionEditorView(transaction: transaction)
            }
            .sheet(isPresented: $showingMerchantSheet) {
                merchantSheet
            }
            .onChange(of: selectedAngle) { _, newValue in
                updateSelectedPieCategory(from: newValue)
            }
            .onChange(of: direction) { _, _ in
                selectedPieCategory = nil
                selectedAngle = nil
            }
            .onChange(of: monthOffset) { _, _ in
                selectedPieCategory = nil
                selectedAngle = nil
            }
        }
    }

    // v4.1.6：由圓餅圖撳中嘅角度值推算出對應分類。注意 chartAngleSelection 綁定嘅
    // 唔係 0–360 度，而係數據值域（0 至分類總額），所以用累計金額區間去對應。
    private func updateSelectedPieCategory(from angle: Double?) {
        guard let angle = angle else { return }
        guard grandTotal > 0 else { return }
        var start = 0.0
        for item in categoryTotals {
            let end = start + Double(item.total)
            if angle >= start && angle < end {
                selectedPieCategory = item.category
                return
            }
            start = end
        }
        selectedPieCategory = categoryTotals.last?.category
    }

    private var directionToggle: some View {
        HStack(spacing: 0) {
            toggleButton(.expense)
            toggleButton(.income)
            toggleButton(.transfer)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func directionLabel(_ value: TransactionDirection) -> String {
        switch value {
        case .expense: return AppLanguage.text("支出", "Expenses", code: appLanguage)
        case .income: return AppLanguage.text("收入", "Income", code: appLanguage)
        case .transfer: return AppLanguage.text("轉帳", "Transfer", code: appLanguage)
        }
    }

    private func toggleButton(_ value: TransactionDirection) -> some View {
        Button {
            direction = value
        } label: {
            Text(directionLabel(value))
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(direction == value ? Theme.directionColor(value) : Color.clear)
                .foregroundStyle(direction == value ? Color.black : Theme.secondaryText)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AppLanguage.text("最近 6 個月\(directionLabel(direction))（\(displayCurrency)・已確認）", "Last 6 months \(directionLabel(direction)) (\(displayCurrency) · Confirmed)", code: appLanguage))
                .font(.headline)
                .foregroundStyle(.white)
            HStack(alignment: .bottom, spacing: 14) {
                ForEach(lastSixMonths) { bar in
                    VStack(spacing: 6) {
                        Text(bar.total > 0 ? (hideBalances ? "****" : LedgerFormat.display(bar.total)) : "")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        stackedBar(bar)
                        Text(LedgerFormat.shortMonthTitle(bar.month))
                            .font(.caption)
                            .foregroundStyle(
                                LedgerFormat.isSameMonth(bar.month, as: displayedMonth)
                                    ? Theme.accent
                                    : Theme.secondaryText
                            )
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 210)
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func stackedBar(_ bar: MonthBar) -> some View {
        let chartHeight: CGFloat = 150
        let barHeight = chartHeight * CGFloat(bar.total) / CGFloat(maxBarTotal)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if bar.total > 0 {
                VStack(spacing: 0) {
                    ForEach(bar.segments) { segment in
                        Rectangle()
                            .fill(Theme.categoryColor(segment.category))
                            .frame(
                                width: 30,
                                height: max(barHeight * CGFloat(segment.total) / CGFloat(bar.total), 2)
                            )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.cardLight)
                    .frame(width: 30, height: 4)
            }
        }
        .frame(height: chartHeight)
    }

    // v4.1.6：共用交易行（撳落去開 TransactionEditorView 編輯）。
    private func transactionRowButton(_ transaction: LedgerTransaction) -> some View {
        Button {
            editingTransaction = transaction
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(transaction.merchant)
                        .foregroundStyle(.white)
                    Text(LedgerFormat.dateTimeText(transaction.createdAt))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
    }

    // v4.1.6：圓餅圖 — 只喺支出方向而且有數據嗰陣顯示。隱藏結餘開咗就唔顯示比例，
    // 改顯示灰色佔位 +「已隱藏」，唔洩漏任何金額或比例。
    @ViewBuilder
    private var pieChartCard: some View {
        if direction == .expense && !categoryTotals.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(AppLanguage.text("\(LedgerFormat.monthTitle(displayedMonth))支出分類比例", "\(LedgerFormat.monthTitle(displayedMonth)) Spending by Category", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(.white)
                if hideBalances {
                    VStack(spacing: 10) {
                        Circle()
                            .fill(Theme.cardLight)
                            .frame(width: 160, height: 160)
                        Text(AppLanguage.text("已隱藏", "Hidden", code: appLanguage))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                } else {
                    Chart(categoryTotals) { item in
                        SectorMark(
                            angle: .value(AppLanguage.text("金額", "Amount", code: appLanguage), item.total),
                            innerRadius: .ratio(0.55),
                            angularInset: 1.5
                        )
                        .foregroundStyle(Theme.categoryColor(item.category))
                        .opacity(selectedPieCategory == nil || selectedPieCategory == item.category ? 1.0 : 0.45)
                        .annotation(position: .overlay, alignment: .center) {
                            // v4.1.7：扇形上面加百分比字（太細嘅扇形唔加）。
                            if currentMonthExpenseTotal > 0 && Double(item.total) / Double(currentMonthExpenseTotal) >= 0.05 {
                                Text(String(format: "%.0f%%", Double(item.total) / Double(currentMonthExpenseTotal) * 100.0))
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .chartAngleSelection(value: $selectedAngle)
                    .frame(height: 220)
                    if let category = selectedPieCategory {
                        let percent = currentMonthExpenseTotal > 0 ? Double(selectedCategoryTotal) / Double(currentMonthExpenseTotal) : 0
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Image(systemName: category.systemImageName)
                                    .foregroundStyle(Theme.categoryColor(category))
                                    .frame(width: 24)
                                Text(category.rawValue)
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(FeatureStore.maskedBalanceText(selectedCategoryTotal))
                                    .foregroundStyle(.white)
                                Text(String(format: "%.1f%%", percent * 100.0))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                                    .frame(width: 52, alignment: .trailing)
                            }
                            ForEach(selectedCategoryTransactions) { transaction in
                                transactionRowButton(transaction)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private var breakdownCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if direction == .transfer {
                Text(AppLanguage.text("\(LedgerFormat.monthTitle(displayedMonth))轉帳", "\(LedgerFormat.monthTitle(displayedMonth)) Transfers", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(AppLanguage.text("轉賬總額（唔計入支出／收入）", "Total transfers (not counted as expenses / income)", code: appLanguage) + " " + FeatureStore.maskedBalanceText(transferTotal))
                    .foregroundStyle(Theme.secondaryText)
                if monthTransfers.isEmpty {
                    Text(AppLanguage.text("呢個月未有轉賬紀錄。", "No transfers this month.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach(monthTransfers) { transaction in
                        transferRow(transaction)
                    }
                }
            } else {
                Text(AppLanguage.text("\(LedgerFormat.monthTitle(displayedMonth))\(directionLabel(direction))分類", "\(LedgerFormat.monthTitle(displayedMonth)) \(directionLabel(direction)) by Category", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(.white)
                if categoryTotals.isEmpty {
                    Text(AppLanguage.text("呢個月未有\(directionLabel(direction))紀錄。", "No \(directionLabel(direction).lowercased()) records this month.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach(categoryTotals) { item in
                        breakdownRow(item)
                    }
                }
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // v4.1.6：轉賬行 — 商戶、轉出戶口 → 轉入戶口、金額、日期；撳落去編輯。
    private func transferRow(_ transaction: LedgerTransaction) -> some View {
        Button {
            editingTransaction = transaction
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(transaction.merchant)
                        .foregroundStyle(.white)
                    Spacer()
                    Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)))
                        .foregroundStyle(.white)
                }
                HStack(spacing: 10) {
                    Text(transferRouteText(transaction))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Text(LedgerFormat.dateTimeText(transaction.createdAt))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func transferRouteText(_ transaction: LedgerTransaction) -> String {
        if transaction.destinationAccount.isEmpty {
            return transaction.accountName
        }
        return transaction.accountName + " → " + transaction.destinationAccount
    }

    // v4.1.6：商戶排名 — 只喺支出方向顯示；撳商戶開 sheet 睇該商戶今個月全部支出交易。
    @ViewBuilder
    private var merchantRankingCard: some View {
        if direction == .expense && !merchantRanking.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(AppLanguage.text("商戶排名", "Top Merchants", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(.white)
                ForEach(merchantRanking) { item in
                    let percent = currentMonthExpenseTotal > 0 ? Double(item.total) / Double(currentMonthExpenseTotal) : 0
                    Button {
                        selectedMerchant = item.merchant
                        showingMerchantSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.merchant)
                                .foregroundStyle(.white)
                            Spacer()
                            Text(FeatureStore.maskedBalanceText(item.total))
                                .foregroundStyle(.white)
                            Text(String(format: "%.1f%%", percent * 100.0))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    // v4.1.6：選中商戶今個月全部已確認支出交易；撳交易開 TransactionEditorView 編輯。
    private var merchantSheet: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                List {
                    ForEach(selectedMerchantTransactions) { transaction in
                        NavigationLink {
                            TransactionEditorView(transaction: transaction)
                        } label: {
                            HStack(spacing: 10) {
                                Text(LedgerFormat.dateTimeText(transaction.createdAt))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)))
                                    .foregroundStyle(.white)
                            }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(selectedMerchant ?? "")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func breakdownRow(_ item: LedgerStats.CategoryTotal) -> some View {
        let percent = grandTotal > 0 ? Double(item.total) / Double(grandTotal) : 0
        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: item.category.systemImageName)
                    .foregroundStyle(Theme.categoryColor(item.category))
                    .frame(width: 24)
                Text(item.category.rawValue)
                    .foregroundStyle(.white)
                Spacer()
                Text(hideBalances ? "****" : LedgerFormat.display(item.total))
                    .foregroundStyle(.white)
                Text(String(format: "%.1f%%", percent * 100.0))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 52, alignment: .trailing)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.cardLight)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.categoryColor(item.category))
                        .frame(width: geometry.size.width * CGFloat(percent))
                }
            }
            .frame(height: 8)
        }
    }
}

// MARK: - AI 消費洞察（本機分析，唔上網）

struct AIInsightsView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    // v4.1.7：AI 密碼鎖——每次入 AI 頁都要重新入 PIN（預設 PIN 已寫入 App）。
    @ObservedObject private var pinGate = AIPinGate.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var pinSheet: AIPinSheet? = nil

    /// 未解鎖就彈入 PIN 表（PIN 已經預設咗，唔係設定新 PIN）。
    private func requirePinIfNeeded() {
        if !pinGate.unlocked && pinSheet == nil {
            pinSheet = .entry
        }
    }

    // v4.1.6：AI 洞察只計當前帳本（同 FeatureStore.currentLedger 共用 "currentLedger" key）。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { $0.ledgerName == currentLedger }
    }

    private var currentMonthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: LedgerFormat.month(byAdding: 0, to: Date()))
    }

    private var previousMonthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: LedgerFormat.month(byAdding: -1, to: Date()))
    }

    private struct CategoryIncrease {
        var category: ExpenseCategory
        var increase: Int
        var percent: Double
    }

    private var biggestCategoryIncrease: CategoryIncrease? {
        let currentTotals = LedgerStats.categoryTotals(currentMonthConfirmed, direction: .expense)
        let previousTotals = LedgerStats.categoryTotals(previousMonthConfirmed, direction: .expense)
        var best: CategoryIncrease? = nil
        for item in currentTotals {
            var previousTotal = 0
            for previousItem in previousTotals where previousItem.category == item.category {
                previousTotal = previousItem.total
            }
            let increase = item.total - previousTotal
            if increase > 0 {
                let percent = previousTotal > 0 ? Double(increase) / Double(previousTotal) * 100.0 : 100.0
                if let existing = best {
                    if increase > existing.increase {
                        best = CategoryIncrease(category: item.category, increase: increase, percent: percent)
                    }
                } else {
                    best = CategoryIncrease(category: item.category, increase: increase, percent: percent)
                }
            }
        }
        return best
    }

    private var biggestExpense: LedgerTransaction? {
        currentMonthConfirmed
            .filter { $0.direction == .expense }
            .max { FeatureStore.convertedMinor(amountMinor: $0.amountMinor, currencyCode: $0.currencyCode) < FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
    }

    private var weekendExpenseShare: Double {
        let currentExpense = LedgerStats.total(currentMonthConfirmed, direction: .expense)
        if currentExpense <= 0 {
            return 0
        }
        var weekend = 0
        for transaction in currentMonthConfirmed where transaction.direction == .expense {
            let weekday = Calendar.current.component(.weekday, from: transaction.createdAt)
            if weekday == 1 || weekday == 7 {
                weekend += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
            }
        }
        return Double(weekend) / Double(currentExpense)
    }

    private var weekendExpenseMinor: Int {
        let currentExpense = LedgerStats.total(currentMonthConfirmed, direction: .expense)
        return Int((Double(currentExpense) * weekendExpenseShare).rounded())
    }

    private var currentMonthExpenseMinor: Int {
        LedgerStats.total(currentMonthConfirmed, direction: .expense)
    }

    private var suggestedQuestions: [String] {
        [
            AppLanguage.text("今個月飲食使咗幾多？", "How much did I spend on dining this month?", code: appLanguage),
            AppLanguage.text("邊度使最多？", "Where did I spend the most?", code: appLanguage),
            AppLanguage.text("呢個月用咗幾多？", "How much did I spend this month?", code: appLanguage)
        ]
    }

    private func insightCard(icon: String, title: String, value: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Theme.accent)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Text(value)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var insights: [String] {
        let thisMonth = LedgerFormat.month(byAdding: 0, to: Date())
        let lastMonth = LedgerFormat.month(byAdding: -1, to: Date())
        let current = LedgerStats.confirmed(ledgerTransactions, in: thisMonth)
        let previous = LedgerStats.confirmed(ledgerTransactions, in: lastMonth)
        let currentExpense = LedgerStats.total(current, direction: .expense)
        let previousExpense = LedgerStats.total(previous, direction: .expense)
        let currentIncome = LedgerStats.total(current, direction: .income)

        var lines: [String] = []
        if currentExpense == 0 && currentIncome == 0 {
            lines.append(AppLanguage.text("今個月仲未有已確認交易。確認待確認交易之後，呢度會自動分析你嘅消費。", "No confirmed transactions this month yet. Once you confirm pending transactions, this page will automatically analyse your spending."))
            return lines
        }

        // v4.1.4：洞察文字入面嘅金額全部經 maskedBalanceText，隱藏結餘開咗就變「****」。
        lines.append(AppLanguage.text("今個月支出 \(FeatureStore.maskedBalanceText(currentExpense))，收入 \(FeatureStore.maskedBalanceText(currentIncome))。", "This month: expenses \(FeatureStore.maskedBalanceText(currentExpense)), income \(FeatureStore.maskedBalanceText(currentIncome))."))

        if previousExpense > 0 {
            let change = Double(currentExpense - previousExpense) / Double(previousExpense) * 100.0
            if change >= 0 {
                lines.append(String(format: AppLanguage.text("支出比上個月多咗 %.1f%%（上個月 %@）。", "Expenses are up %.1f%% vs last month (last month %@)."), change, FeatureStore.maskedBalanceText(previousExpense)))
            } else {
                lines.append(String(format: AppLanguage.text("支出比上個月少咗 %.1f%%（上個月 %@），控制得唔錯。", "Expenses are down %.1f%% vs last month (last month %@). Well controlled."), -change, FeatureStore.maskedBalanceText(previousExpense)))
            }
        }

        if currentIncome > 0 {
            let savingsRate = Double(currentIncome - currentExpense) / Double(currentIncome) * 100.0
            if savingsRate >= 0 {
                lines.append(String(format: AppLanguage.text("儲蓄率約 %.1f%%，即係每賺 $100 儲到 $%.0f。", "Savings rate is about %.1f%% — for every $100 earned, you save about $%.0f."), savingsRate, savingsRate))
            } else {
                lines.append(String(format: AppLanguage.text("今個月支出超出收入 %.1f%%，要留意現金流。", "Expenses exceed income by %.1f%% this month. Watch your cash flow."), -savingsRate))
            }
        }

        let currentCategories = LedgerStats.categoryTotals(current, direction: .expense)
        if let top = currentCategories.first {
            let share = currentExpense > 0 ? Double(top.total) / Double(currentExpense) * 100.0 : 0
            lines.append(String(format: AppLanguage.text("最大支出分類係「%@」，佔 %.1f%%（%@）。", "Top spending category is \"%@\" at %.1f%% (%@)."), top.category.rawValue, share, FeatureStore.maskedBalanceText(top.total)))
        }

        let previousCategories = LedgerStats.categoryTotals(previous, direction: .expense)
        var biggestIncrease: (category: ExpenseCategory, increase: Int)? = nil
        for item in currentCategories {
            var previousTotal = 0
            for previousItem in previousCategories where previousItem.category == item.category {
                previousTotal = previousItem.total
            }
            let increase = item.total - previousTotal
            if increase > 0 {
                if let existing = biggestIncrease {
                    if increase > existing.increase {
                        biggestIncrease = (category: item.category, increase: increase)
                    }
                } else {
                    biggestIncrease = (category: item.category, increase: increase)
                }
            }
        }
        if let increase = biggestIncrease, previousExpense > 0 {
            // v4.1.4：寫明「比上個月多咗」，同 AI 答案「今個月總額」分清楚，唔好撈亂。
            lines.append(AppLanguage.text("比上個月升得最多係「\(increase.category.rawValue)」，比上個月多咗 \(FeatureStore.maskedBalanceText(increase.increase))。", "The category up most vs last month is \"\(increase.category.rawValue)\", up \(FeatureStore.maskedBalanceText(increase.increase)) vs last month."))
        }

        let pendingCount = ledgerTransactions.filter { $0.status == .pending }.count
        if pendingCount > 0 {
            lines.append(AppLanguage.text("仲有 \(pendingCount) 筆待確認交易未入帳，確認之後分析會再準啲。", "There are still \(pendingCount) pending transactions not yet posted. Confirm them and the analysis will be more accurate."))
        }

        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        if budgetHKD > 0 {
            let budgetMinor = Int(budgetHKD * 100.0)
            let used = Double(currentExpense) / Double(budgetMinor) * 100.0
            lines.append(String(format: AppLanguage.text("每月預算已用 %.1f%%。", "Monthly budget used: %.1f%%."), used))
        }

        return lines
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                if pinGate.unlocked {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.title2)
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppLanguage.text("消費洞察", "Spending Insights", code: appLanguage))
                                    .font(.title3)
                                    .fontWeight(.bold)
                                    .foregroundStyle(.white)
                                Text(AppLanguage.text("本機分析・唔上網・唔使 API key", "On-device analysis · No internet · No API key", code: appLanguage))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        NavigationLink {
                            AIChatView()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                Text(AppLanguage.text("AI 對話問帳目", "Ask AI about your ledger", code: appLanguage))
                                    .font(.headline)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                            }
                            .foregroundStyle(.black)
                            .padding(14)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        Text(AppLanguage.text("AI 對話經加密轉發問 Gemini 雲端（問題會傳去 Google），每次入都要輸入 AI 密碼。", "AI chat answers via Gemini in the cloud through an encrypted relay (questions are sent to Google). You will need to enter your AI PIN every time you open it.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                        if let increase = biggestCategoryIncrease {
                            insightCard(
                                icon: "chart.line.uptrend.xyaxis",
                                title: AppLanguage.text("比上個月升最多嘅分類", "Category up most vs last month", code: appLanguage),
                                // v4.1.4：金額經 maskedBalanceText 遮住；副標題寫明「比上個月多咗」。
                                value: increase.category.rawValue + " +" + FeatureStore.maskedBalanceText(increase.increase),
                                subtitle: String(format: AppLanguage.text("比上個月多咗 %@（升咗 %.1f%%）", "Up %@ vs last month (+%.1f%%)", code: appLanguage), FeatureStore.maskedBalanceText(increase.increase), increase.percent)
                            )
                        }
                        if let biggest = biggestExpense {
                            insightCard(
                                icon: "creditcard.fill",
                                title: AppLanguage.text("最大一筆消費", "Largest single expense", code: appLanguage),
                                value: biggest.merchant + " " + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: biggest.amountMinor, currencyCode: biggest.currencyCode)),
                                subtitle: LedgerFormat.dateTimeText(biggest.createdAt)
                            )
                        }
                        insightCard(
                            icon: "calendar.badge.clock",
                            title: AppLanguage.text("週末消費佔比", "Weekend spending share", code: appLanguage),
                            value: String(format: "%.1f%%", weekendExpenseShare * 100.0),
                            subtitle: AppLanguage.text("六日支出 ", "Weekend spending ", code: appLanguage) + FeatureStore.maskedBalanceText(weekendExpenseMinor) + AppLanguage.text("／今個月支出 ", " / this month's spending ", code: appLanguage) + FeatureStore.maskedBalanceText(currentMonthExpenseMinor)
                        )
                        Text(AppLanguage.text("建議問題（撳落去直接問 AI）", "Suggested questions (tap to ask AI)", code: appLanguage))
                            .font(.headline)
                            .foregroundStyle(.white)
                        ForEach(suggestedQuestions, id: \.self) { question in
                            NavigationLink {
                                AIChatView(initialQuestion: question)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "bubble.left.fill")
                                    Text(question)
                                        .foregroundStyle(.white)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                }
                                .padding(14)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(Array(insights.enumerated()), id: \.offset) { pair in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "lightbulb.fill")
                                    .foregroundStyle(Theme.accent)
                                Text(pair.element)
                                    .foregroundStyle(.white)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                            }
                            .padding(14)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        Text(AppLanguage.text("分析只用你部機入面已確認嘅交易計算（金額已換算做顯示貨幣），資料唔會離開部機。", "Analysis uses only confirmed transactions on your device (amounts converted to your display currency). Your data never leaves your device.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .padding(16)
                }
                } else {
                    AIPinLockView(onEnterPin: { pinSheet = .entry })
                }
            }
            .navigationTitle("AI")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $pinSheet) { sheet in
                switch sheet {
                case .entry:
                    AIPinEntrySheet(onUnlocked: { pinGate.unlock(); pinSheet = nil }, onReset: { pinSheet = .setup })
                case .setup:
                    AIPinSetupSheet(onDone: { pinGate.unlock(); pinSheet = nil })
                }
            }
            .onAppear {
                requirePinIfNeeded()
            }
            .onChange(of: scenePhase) { _, newValue in
                if newValue == .background {
                    pinGate.lock()
                } else if newValue == .active {
                    requirePinIfNeeded()
                }
            }
        }
    }
}

// MARK: - 戶口

struct AccountsView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var customAccounts: [String] = []
    @State private var newAccountName = ""
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("currentLedger") private var currentLedger = "個人"

    // v4.1.6：戶口結餘只計當前帳本（同 FeatureStore.currentLedger 共用 "currentLedger" key）。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { $0.ledgerName == currentLedger }
    }

    private let presetAccounts = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]

    private struct AccountBalance: Identifiable {
        var name: String
        var balance: Int
        var id: String { name }
    }

    private var balances: [AccountBalance] {
        var names = presetAccounts
        for name in customAccounts where !names.contains(name) {
            names.append(name)
        }
        for transaction in ledgerTransactions {
            if !names.contains(transaction.accountName) {
                names.append(transaction.accountName)
            }
            // v4.1.6：轉入戶口都要出現喺戶口列表，否則轉入嗰邊無戶口顯示結餘。
            if !transaction.destinationAccount.isEmpty && !names.contains(transaction.destinationAccount) {
                names.append(transaction.destinationAccount)
            }
        }
        var result: [AccountBalance] = []
        let opening = FeatureStore.openingBalances
        for name in names {
            // 期初結餘以港幣儲存，顯示嗰陣換算做顯示貨幣；交易逐筆換算後加總。
            var balance = FeatureStore.convertedMinor(amountMinor: opening[name] ?? 0, currencyCode: "HKD")
            for transaction in ledgerTransactions {
                if transaction.status == .confirmed {
                    let converted = FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
                    if transaction.direction == .income {
                        if transaction.accountName == name {
                            balance += converted
                        }
                    } else if transaction.direction == .expense {
                        if transaction.accountName == name {
                            balance -= converted
                        }
                    } else if transaction.direction == .transfer {
                        // v4.1.6：轉賬雙邊結餘 — 來源戶口減、目的戶口加（金額已換算做顯示貨幣）。
                        // destinationAccount 係空（舊數據）就跳過唔計，維持舊行為。
                        if !transaction.destinationAccount.isEmpty {
                            if transaction.accountName == name {
                                balance -= converted
                            }
                            if transaction.destinationAccount == name {
                                balance += converted
                            }
                        }
                    }
                }
            }
            result.append(AccountBalance(name: name, balance: balance))
        }
        result.sort { $0.balance > $1.balance }
        return result
    }

    private var netAssets: Int {
        var sum = 0
        for account in balances {
            sum += account.balance
        }
        return sum
    }

    private var totalAssets: Int {
        var sum = 0
        for account in balances where account.balance > 0 {
            sum += account.balance
        }
        return sum
    }

    private var totalLiabilities: Int {
        var sum = 0
        for account in balances where account.balance < 0 {
            sum += -account.balance
        }
        return sum
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(AppLanguage.text("淨資產（已確認交易推算・" + FeatureStore.displayCurrency + "）", "Net assets (estimated from confirmed transactions · " + FeatureStore.displayCurrency + ")", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Text(FeatureStore.maskedBalanceText(netAssets))
                                .font(.largeTitle)
                                .fontWeight(.bold)
                                .foregroundStyle(netAssets >= 0 ? Theme.income : Theme.expense)
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(AppLanguage.text("資產", "Assets", code: appLanguage))
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                    Text(FeatureStore.maskedBalanceText(totalAssets))
                                        .foregroundStyle(Theme.income)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(AppLanguage.text("負債", "Liabilities", code: appLanguage))
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                    Text(FeatureStore.maskedBalanceText(totalLiabilities))
                                        .foregroundStyle(Theme.expense)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(Theme.cardLight)

                    Section(AppLanguage.text("戶口", "Accounts", code: appLanguage)) {
                        ForEach(balances) { account in
                            HStack(spacing: 12) {
                                Image(systemName: "wallet.pass.fill")
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 32, height: 32)
                                    .background(Theme.accent.opacity(0.16))
                                    .clipShape(Circle())
                                Text(account.name)
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(FeatureStore.maskedBalanceText(account.balance))
                                    .font(.headline)
                                    .foregroundStyle(account.balance >= 0 ? Theme.income : Theme.expense)
                            }
                            .listRowBackground(Theme.card)
                        }
                    }

                    Section(AppLanguage.text("戶口期初結餘", "Opening balances", code: appLanguage)) {
                        ForEach(balances) { account in
                            OpeningBalanceRow(accountName: account.name)
                                .listRowBackground(Theme.card)
                        }
                        Text(AppLanguage.text("入返每個戶口開始記帳嗰陣嘅真實結餘，淨資產先準。", "Enter each account's real balance when you started tracking, so net assets are accurate.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .listRowBackground(Color.clear)
                    }

                    Section(AppLanguage.text("新增戶口", "Add account", code: appLanguage)) {
                        HStack {
                            TextField(AppLanguage.text("戶口名稱，例如 渣打銀行", "Account name, e.g. Standard Chartered", code: appLanguage), text: $newAccountName)
                            Button(AppLanguage.text("新增", "Add", code: appLanguage)) {
                                addAccount()
                            }
                            .foregroundStyle(Theme.accent)
                            .disabled(newAccountName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .listRowBackground(Theme.card)
                    }

                    Section {
                        Text(AppLanguage.text("結餘 = 期初結餘 + 已確認交易（收入加、支出減；轉賬會由來源戶口轉去目的戶口，來源減、目的加），外幣交易已按匯率換算做顯示貨幣，唔係銀行即時結餘。信用卡支出會顯示為負數，代表欠款。", "Balance = opening balance + confirmed transactions (income adds, expenses subtract; a transfer moves money from the source account to the destination account — source subtracts, destination adds). Foreign-currency transactions are converted to your display currency at the exchange rate. This is not your bank's live balance. Credit-card spending shows as negative, meaning money owed.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(AppLanguage.text("戶口", "Accounts", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                customAccounts = UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
            }
        }
    }

    private func addAccount() {
        let name = newAccountName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            return
        }
        if !customAccounts.contains(name) {
            customAccounts.append(name)
            UserDefaults.standard.set(customAccounts, forKey: "customAccounts")
        }
        newAccountName = ""
    }
}


struct OpeningBalanceRow: View {
    var accountName: String
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var text = ""
    @State private var saved = false

    var body: some View {
        HStack {
            Text(accountName)
                .foregroundStyle(.white)
            Spacer()
            TextField("0.00", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(width: 110)
            Button(AppLanguage.text(saved ? "已存" : "儲存", saved ? "Saved" : "Save", code: appLanguage)) {
                var balances = FeatureStore.openingBalances
                balances[accountName] = Int(((Double(text) ?? 0) * 100.0).rounded())
                FeatureStore.openingBalances = balances
                saved = true
            }
            .foregroundStyle(Theme.accent)
        }
        .onAppear {
            let value = FeatureStore.openingBalances[accountName] ?? 0
            text = String(format: "%.2f", Double(value) / 100.0)
        }
    }
}
