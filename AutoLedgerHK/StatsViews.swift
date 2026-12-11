import SwiftUI
import SwiftData
import Charts

// MARK: - 統計

struct StatsView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var monthOffset = 0
    // v4.1.9：日／周／月粒度＋期間偏移（0 = 而家嗰段）。
    @State private var granularity = "月"
    @State private var periodOffset = 0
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

    // v4.1.9：揀緊嗰段期間（日=7日窗、周=一星期、月=一個月）。
    private var periodRange: (start: Date, end: Date) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        if granularity == "日" {
            let endDay = calendar.date(byAdding: .day, value: periodOffset * 7, to: today) ?? today
            let start = calendar.date(byAdding: .day, value: -6, to: endDay) ?? endDay
            let end = calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay
            return (start, end)
        }
        if granularity == "周" {
            let monday = StatsView.mondayOfWeek(containing: today)
            let start = calendar.date(byAdding: .day, value: periodOffset * 7, to: monday) ?? monday
            let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
            return (start, end)
        }
        let month = LedgerFormat.month(byAdding: periodOffset, to: Date())
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
        return (start, end)
    }

    private static func mondayOfWeek(containing date: Date) -> Date {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: date)
        let daysFromMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: calendar.startOfDay(for: date)) ?? date
    }

    private var periodConfirmed: [LedgerTransaction] {
        let range = periodRange
        return ledgerTransactions.filter { transaction in
            transaction.status == .confirmed
                && transaction.createdAt >= range.start
                && transaction.createdAt < range.end
        }
    }

    private func confirmedInRange(start: Date, end: Date) -> [LedgerTransaction] {
        ledgerTransactions.filter { transaction in
            transaction.status == .confirmed
                && transaction.createdAt >= start
                && transaction.createdAt < end
        }
    }

    // v4.1.6：顯示月份全部已確認轉賬（按建立時間倒序）。
    private var monthTransfers: [LedgerTransaction] {
        periodConfirmed.filter { $0.direction == .transfer }
    }

    private var transferTotal: Int {
        LedgerStats.total(periodConfirmed, direction: .transfer)
    }

    private var categoryTotals: [LedgerStats.CategoryTotal] {
        LedgerStats.categoryTotals(periodConfirmed, direction: direction)
    }

    private var grandTotal: Int {
        LedgerStats.total(periodConfirmed, direction: direction)
    }

    // v4.1.6：商戶排名 — 今個月支出按商戶加總，頭 10 名。
    private struct MerchantTotal: Identifiable {
        var merchant: String
        var total: Int
        var id: String { merchant }
    }

    private var merchantRanking: [MerchantTotal] {
        var totals: [String: Int] = [:]
        for transaction in periodConfirmed where transaction.direction == .expense {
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
        LedgerStats.total(periodConfirmed, direction: .expense)
    }

    // v4.1.6：選中商戶今個月全部已確認支出交易。
    private var selectedMerchantTransactions: [LedgerTransaction] {
        guard let merchant = selectedMerchant else { return [] }
        return periodConfirmed.filter { $0.direction == .expense && $0.merchant == merchant }
    }

    // v4.1.6：圓餅圖選中分類今個月全部已確認支出交易。
    private var selectedCategoryTransactions: [LedgerTransaction] {
        guard let category = selectedPieCategory else { return [] }
        return periodConfirmed.filter { $0.direction == .expense && $0.category == category }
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
        var label: String
        var isCurrent: Bool
        var segments: [LedgerStats.CategoryTotal]
        var total: Int
        var id: Date { month }
    }

    // v4.1.9：日=最近7日、周=最近6周（星期一開始）、月=最近6個月。
    private var periodBars: [MonthBar] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var bars: [MonthBar] = []
        if granularity == "日" {
            let range = periodRange
            for index in 0..<7 {
                let day = calendar.date(byAdding: .day, value: index, to: range.start) ?? range.start
                let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                let confirmed = confirmedInRange(start: day, end: end)
                let isToday = calendar.isDate(day, inSameDayAs: today)
                let label = isToday ? AppLanguage.text("今日", "Today", code: appLanguage) : StatsView.dayMonthLabel(day)
                bars.append(MonthBar(month: day, label: label, isCurrent: isToday, segments: LedgerStats.categoryTotals(confirmed, direction: direction), total: LedgerStats.total(confirmed, direction: direction)))
            }
            return bars
        }
        if granularity == "周" {
            let selectedMonday = periodRange.start
            let currentMonday = StatsView.mondayOfWeek(containing: today)
            for offset in stride(from: -5, through: 0, by: 1) {
                let monday = calendar.date(byAdding: .day, value: offset * 7, to: selectedMonday) ?? selectedMonday
                let end = calendar.date(byAdding: .day, value: 7, to: monday) ?? monday
                let confirmed = confirmedInRange(start: monday, end: end)
                let isCurrent = calendar.isDate(monday, inSameDayAs: currentMonday)
                let label = isCurrent ? AppLanguage.text("今周", "This week", code: appLanguage) : StatsView.dayMonthLabel(monday)
                bars.append(MonthBar(month: monday, label: label, isCurrent: isCurrent, segments: LedgerStats.categoryTotals(confirmed, direction: direction), total: LedgerStats.total(confirmed, direction: direction)))
            }
            return bars
        }
        for offset in stride(from: periodOffset - 5, through: periodOffset, by: 1) {
            let month = LedgerFormat.month(byAdding: offset, to: Date())
            let confirmed = LedgerStats.confirmed(ledgerTransactions, in: month)
            bars.append(MonthBar(month: month, label: LedgerFormat.shortMonthTitle(month), isCurrent: offset == 0, segments: LedgerStats.categoryTotals(confirmed, direction: direction), total: LedgerStats.total(confirmed, direction: direction)))
        }
        return bars
    }

    private static func dayMonthLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        return "\(calendar.component(.day, from: date))/\(calendar.component(.month, from: date))"
    }

    private var maxBarTotal: Int {
        var maximum = 1
        for bar in periodBars {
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
                    VStack(spacing: 14) {
                        HStack {
                            MeowneyWordmark()
                            Spacer()
                        }
                        HStack(alignment: .center, spacing: 8) {
                            Text(AppLanguage.text("統計", "Stats", code: appLanguage))
                                .font(.title3)
                                .fontWeight(.bold)
                                .foregroundStyle(Theme.text)
                            Spacer(minLength: 8)
                            periodSelector
                        }
                        directionToggle
                        granularityToggle
                        chartCard
                        pieChartCard
                        breakdownCard
                        merchantRankingCard
                    }
                    .padding(16)
                }
            }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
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
            .onChange(of: periodOffset) { _, _ in
                selectedPieCategory = nil
                selectedAngle = nil
            }
            .onChange(of: granularity) { _, _ in
                periodOffset = 0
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

    private var periodSelectorLabel: String {
        let range = periodRange
        let calendar = Calendar.current
        if granularity == "月" {
            return LedgerFormat.monthTitle(LedgerFormat.month(byAdding: periodOffset, to: Date()))
        }
        let endDay = calendar.date(byAdding: .day, value: -1, to: range.end) ?? range.end
        let startMonth = calendar.component(.month, from: range.start)
        let startDay = calendar.component(.day, from: range.start)
        let endMonth = calendar.component(.month, from: endDay)
        let endDayNumber = calendar.component(.day, from: endDay)
        if appLanguage == "en" {
            return "\(startDay)/\(startMonth)–\(endDayNumber)/\(endMonth)"
        }
        if startMonth == endMonth {
            return "\(startMonth)月\(startDay)–\(endDayNumber)日"
        }
        return "\(startMonth)月\(startDay)日–\(endMonth)月\(endDayNumber)日"
    }

    private var periodSelector: some View {
        HStack(spacing: 2) {
            Button {
                periodOffset -= 1
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text(periodSelectorLabel)
                .font(.subheadline)
                .fontWeight(.semibold)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Button {
                periodOffset += 1
            } label: {
                Image(systemName: "chevron.right")
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(periodOffset >= 0)
            .opacity(periodOffset >= 0 ? 0.3 : 1.0)
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 4)
        .background(Theme.card)
        .clipShape(Capsule())
    }

    private var granularityToggle: some View {
        HStack(spacing: 0) {
            granularityButton("日", AppLanguage.text("日", "Day", code: appLanguage))
            granularityButton("周", AppLanguage.text("周", "Week", code: appLanguage))
            granularityButton("月", AppLanguage.text("月", "Month", code: appLanguage))
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func granularityButton(_ value: String, _ label: String) -> some View {
        Button {
            granularity = value
        } label: {
            Text(label)
                .font(.subheadline)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(granularity == value ? Theme.accent : Color.clear)
                .foregroundStyle(granularity == value ? Color.white : Theme.secondaryText)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(chartTitle)
                .font(.headline)
                .foregroundStyle(Theme.text)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(periodBars) { bar in
                    VStack(spacing: 4) {
                        stackedBar(bar)
                        Text(bar.label)
                            .font(.caption)
                            .fontWeight(bar.isCurrent ? .bold : .regular)
                            .foregroundStyle(bar.isCurrent ? Theme.accent : Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        // v4.1.9：金額放月份標籤下面，唔寫貨幣前綴，唔截斷。
                        Text(hideBalances ? "****" : compactBarAmount(bar.total))
                            .font(.system(size: 10))
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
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

    private var chartTitle: String {
        let periodText: String
        if granularity == "日" {
            periodText = AppLanguage.text("最近 7 日", "Last 7 days", code: appLanguage)
        } else if granularity == "周" {
            periodText = AppLanguage.text("最近 6 周", "Last 6 weeks", code: appLanguage)
        } else {
            periodText = AppLanguage.text("最近 6 個月", "Last 6 months", code: appLanguage)
        }
        return periodText + directionLabel(direction) + "（" + displayCurrency + "・" + AppLanguage.text("已確認", "Confirmed", code: appLanguage) + "）"
    }

    private func compactBarAmount(_ totalMinor: Int) -> String {
        if totalMinor == 0 {
            return "0"
        }
        let full = LedgerFormat.display(totalMinor)
        let prefix = displayCurrency + " "
        var text = full
        if text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if text.hasSuffix(".00") {
            text = String(text.dropLast(3))
        }
        return text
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
                        .foregroundStyle(Theme.text)
                    Text(LedgerFormat.dateTimeText(transaction.createdAt))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)))
                    .foregroundStyle(Theme.text)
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
                Text(AppLanguage.text("\(periodSelectorLabel)支出分類比例", "\(periodSelectorLabel) Spending by Category", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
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
                                    .foregroundStyle(Theme.text)
                            }
                        }
                    }
                    .chartAngleSelection(value: $selectedAngle)
                    .frame(height: 220)
                    if let category = selectedPieCategory {
                        let percent = currentMonthExpenseTotal > 0 ? Double(selectedCategoryTotal) / Double(currentMonthExpenseTotal) : 0
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                CategoryIconView(category: category, size: 28)
                                Text(category.rawValue)
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Text(FeatureStore.maskedBalanceText(selectedCategoryTotal))
                                    .foregroundStyle(Theme.text)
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
                Text(AppLanguage.text("\(periodSelectorLabel)轉帳", "\(periodSelectorLabel) Transfers", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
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
                Text(AppLanguage.text("\(periodSelectorLabel)\(directionLabel(direction))分類", "\(periodSelectorLabel) \(directionLabel(direction)) by Category", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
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
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)))
                        .foregroundStyle(Theme.text)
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
                    .foregroundStyle(Theme.text)
                ForEach(merchantRanking) { item in
                    let percent = currentMonthExpenseTotal > 0 ? Double(item.total) / Double(currentMonthExpenseTotal) : 0
                    Button {
                        selectedMerchant = item.merchant
                        showingMerchantSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.merchant)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text(FeatureStore.maskedBalanceText(item.total))
                                .foregroundStyle(Theme.text)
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
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)))
                                    .foregroundStyle(Theme.text)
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
                CategoryIconView(category: item.category, size: 28)
                Text(item.category.rawValue)
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(hideBalances ? "****" : LedgerFormat.display(item.total))
                    .foregroundStyle(Theme.text)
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
    // v4.1.8：本機 AI 免費入頁唔使密碼；Gemini 解鎖狀態只影響 badge／ask bar／自動分類。
    @ObservedObject private var pinGate = AIPinGate.shared
    @State private var askText = ""
    @State private var chatQuestion = ""
    @State private var showingChat = false
    @State private var showingUnlock = false
    @State private var chipQuestion = ""
    @State private var chipAnswer = ""

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    // AI 洞察只計當前帳本（同 FeatureStore.currentLedger 共用 "currentLedger" key）。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { $0.ledgerName == currentLedger }
    }

    private var currentMonthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: LedgerFormat.month(byAdding: 0, to: Date()))
    }

    private var previousMonthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: LedgerFormat.month(byAdding: -1, to: Date()))
    }

    private var currentMonthExpenseMinor: Int {
        LedgerStats.total(currentMonthConfirmed, direction: .expense)
    }

    private var previousMonthExpenseMinor: Int {
        LedgerStats.total(previousMonthConfirmed, direction: .expense)
    }

    private var monthChangePercent: Double {
        if previousMonthExpenseMinor <= 0 {
            return 0
        }
        return Double(currentMonthExpenseMinor - previousMonthExpenseMinor) / Double(previousMonthExpenseMinor) * 100.0
    }

    private var dailyAverageMinor: Int {
        let dayOfMonth = Calendar.current.component(.day, from: Date())
        if dayOfMonth <= 0 {
            return 0
        }
        return currentMonthExpenseMinor / dayOfMonth
    }

    private var budgetDisplayMinor: Int {
        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        if budgetHKD <= 0 {
            return 0
        }
        return FeatureStore.convertedMinor(amountMinor: Int(budgetHKD * 100.0), currencyCode: "HKD")
    }

    private var budgetProgress: Double {
        if budgetDisplayMinor <= 0 {
            return 0
        }
        return min(Double(currentMonthExpenseMinor) / Double(budgetDisplayMinor), 1.0)
    }

    private var categoryTotals: [LedgerStats.CategoryTotal] {
        LedgerStats.categoryTotals(currentMonthConfirmed, direction: .expense)
    }

    private struct MerchantTotal: Identifiable {
        var merchant: String
        var total: Int
        var id: String { merchant }
    }

    private var topMerchants: [MerchantTotal] {
        var totals: [String: Int] = [:]
        for transaction in currentMonthConfirmed where transaction.direction == .expense {
            totals[transaction.merchant, default: 0] += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        }
        var result: [MerchantTotal] = []
        for (merchant, total) in totals {
            result.append(MerchantTotal(merchant: merchant, total: total))
        }
        result.sort { $0.total > $1.total }
        return Array(result.prefix(3))
    }

    private var subscriptionMonthlyMinor: Int {
        var total = 0
        for rule in FeatureStore.recurringRules where rule.enabled && rule.directionRaw == "expense" {
            let converted = FeatureStore.convertedMinor(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
            if rule.frequencyRaw == "daily" {
                total += converted * 30
            } else if rule.frequencyRaw == "weekly" {
                total += converted * 52 / 12
            } else {
                total += converted
            }
        }
        return total
    }

    private var alertText: String? {
        if budgetDisplayMinor > 0 && currentMonthExpenseMinor > budgetDisplayMinor {
            return t("今個月已超支 ", "Over budget by ") + FeatureStore.maskedBalanceText(currentMonthExpenseMinor - budgetDisplayMinor) + t("，要留意喵。", " this month — watch out.")
        }
        if subscriptionMonthlyMinor > 0 {
            return t("訂閱每月約 ", "Subscriptions cost about ") + FeatureStore.maskedBalanceText(subscriptionMonthlyMinor) + t("，記得定期檢查有冇唔用嘅訂閱喵。", " per month — review unused subscriptions regularly.")
        }
        return nil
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

    private var observationText: String {
        if let increase = biggestCategoryIncrease, previousMonthExpenseMinor > 0 {
            return t("主子提示：今個月「", "Heads up: \"") + increase.category.rawValue + t("」比上個月多咗 ", "\" is up ") + FeatureStore.maskedBalanceText(increase.increase) + String(format: t("（升咗 %.1f%%）喵～", " (+%.1f%%) vs last month."), increase.percent)
        }
        if currentMonthExpenseMinor == 0 {
            return t("今個月仲未有已確認支出，確認待確認交易之後，呢度會自動分析你嘅消費喵。", "No confirmed spending yet this month. Confirm pending transactions and this page will analyse your spending.")
        }
        return t("今個月支出 ", "Spending this month is ") + FeatureStore.maskedBalanceText(currentMonthExpenseMinor) + t("，撳下面嘅問題即刻有答案喵。", ". Tap a question below for an instant answer.")
    }

    // 預設問題：顯示跟語言，問嗰陣用中文原句（本機問答引擎認中文分支）。
    private var presetQuestions: [(zh: String, en: String)] {
        [
            (zh: "今個月使咗幾多？", en: "How much did I spend this month?"),
            (zh: "邊度使最多？", en: "Where did I spend the most?"),
            (zh: "邊間商戶使最多？", en: "Which merchant did I spend most on?"),
            (zh: "同上個月比點？", en: "How does it compare to last month?"),
            (zh: "預算仲剩幾多？", en: "How much budget is left?"),
            (zh: "邊日使最多？", en: "Which day did I spend the most?"),
            (zh: "訂閱每月幾多？", en: "How much are subscriptions per month?"),
            (zh: "淨資產幾多？", en: "What are my net assets?")
        ]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            headerView
                            observationCard
                            heroCard
                            statsRow
                            categoryCard
                            merchantCard
                            if let alertText = alertText {
                                alertCard(alertText)
                            }
                            chipsView
                            if !chipAnswer.isEmpty {
                                answerCard
                                    .id("chipAnswerCard")
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: chipAnswer) { _, newValue in
                        if !newValue.isEmpty {
                            withAnimation {
                                scrollProxy.scrollTo("chipAnswerCard", anchor: .bottom)
                            }
                        }
                    }
                    }
                    askBar
                }
            }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showingChat) {
                AIChatView(initialQuestion: chatQuestion)
            }
            .navigationDestination(isPresented: $showingUnlock) {
                AIPrivacyView()
            }
            .onAppear {
                pinGate.refresh()
            }
        }
    }

    private var headerView: some View {
        MeowneyHeader(title: t("AI 貓喵助理", "AI Cat Assistant")) {
            if pinGate.unlocked {
                Text(t("已解鎖 Gemini", "Gemini unlocked"))
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.income)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Theme.income.opacity(0.10))
                    .clipShape(Capsule())
                    .frame(minHeight: 44)
            } else {
                Button {
                    showingUnlock = true
                } label: {
                    GeminiLockedBadge(text: t("未解鎖 Gemini", "Gemini locked"))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var observationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                MeowneyLogoAvatar(size: 30)
                Text(t("本月消費觀察", "This month's spending"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
            }
            Text(observationText)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(t("本機分析・唔上網・唔使密碼", "On-device analysis · No internet · No PIN needed"))
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("本月支出", "Spending this month"))
                .font(.caption)
                .foregroundStyle(Theme.heroCaption)
            Text(FeatureStore.maskedBalanceText(currentMonthExpenseMinor))
                .font(.largeTitle)
                .fontWeight(.bold)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(heroSubtitle)
                .font(.caption)
                .foregroundStyle(Theme.heroCaption)
                .fixedSize(horizontal: false, vertical: true)
            if budgetDisplayMinor > 0 {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(Theme.accent)
                            .frame(width: geometry.size.width * budgetProgress)
                    }
                }
                .frame(height: 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.heroGradient)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var heroSubtitle: String {
        var parts: [String] = []
        if previousMonthExpenseMinor > 0 {
            let sign = monthChangePercent >= 0 ? "+" : ""
            parts.append(t("比上個月 ", "vs last month ") + sign + String(format: "%.1f%%", monthChangePercent) + t("（上個月 ", " (last month ") + FeatureStore.maskedBalanceText(previousMonthExpenseMinor) + "）")
        } else {
            parts.append(t("上個月支出 ", "Last month ") + FeatureStore.maskedBalanceText(previousMonthExpenseMinor))
        }
        if budgetDisplayMinor > 0 {
            let usedPercent = Double(currentMonthExpenseMinor) / Double(budgetDisplayMinor) * 100.0
            parts.append(t("預算 ", "Budget ") + FeatureStore.maskedBalanceText(budgetDisplayMinor) + String(format: t("・用咗 %.0f%%", " · %.0f%% used"), usedPercent))
        }
        return parts.joined(separator: " · ")
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            statCard(title: t("每日平均", "Daily average"), value: FeatureStore.maskedBalanceText(dailyAverageMinor))
            statCard(title: t("預算仲剩", "Budget left"), value: budgetDisplayMinor > 0 ? FeatureStore.maskedBalanceText(max(budgetDisplayMinor - currentMonthExpenseMinor, 0)) : t("未設定", "Not set"))
        }
    }

    private func statCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            Text(value)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var categoryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("分類佔比", "Category share"))
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(Theme.secondaryText)
            if categoryTotals.isEmpty {
                Text(t("今個月未有支出，分類佔比 0%。", "No spending this month yet — category share 0%."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(Array(categoryTotals.prefix(4))) { item in
                    categoryBarRow(item)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func categoryBarRow(_ item: LedgerStats.CategoryTotal) -> some View {
        let share = currentMonthExpenseMinor > 0 ? Double(item.total) / Double(currentMonthExpenseMinor) : 0
        return HStack(spacing: 8) {
            Text(item.category.rawValue)
                .font(.caption)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .frame(width: 64, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.cardLight)
                    Capsule()
                        .fill(Theme.categoryColor(item.category))
                        .frame(width: geometry.size.width * share)
                }
            }
            .frame(height: 6)
            Text(String(format: "%.0f%%", share * 100.0) + " · " + FeatureStore.maskedBalanceText(item.total))
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 24)
    }

    private var merchantCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("使最多商戶 Top 3", "Top 3 merchants"))
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(Theme.secondaryText)
            if topMerchants.isEmpty {
                Text(t("今個月未有商戶支出，總額 ", "No merchant spending this month, total ") + FeatureStore.maskedBalanceText(0) + "。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(topMerchants) { merchant in
                    HStack(spacing: 8) {
                        Text(merchant.merchant)
                            .font(.subheadline)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Spacer(minLength: 8)
                        Text(FeatureStore.maskedBalanceText(merchant.total))
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(2)
                    }
                    .frame(minHeight: 28)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func alertCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.orange.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var chipsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("撳一撳即刻答（本機計算）", "Tap for an instant on-device answer"))
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(Theme.secondaryText)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(presetQuestions, id: \.zh) { question in
                    Button {
                        chipQuestion = t(question.zh, question.en)
                        chipAnswer = LocalAIAnswer.answer(question: question.zh, transactions: ledgerTransactions)
                    } label: {
                        Text(t(question.zh, question.en))
                            .font(.caption)
                            .foregroundStyle(Color(red: 207.0 / 255.0, green: 233.0 / 255.0, blue: 1.0))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 12)
                            .background(chipQuestion == t(question.zh, question.en) ? Theme.accent.opacity(0.25) : Theme.card)
                            .overlay(
                                Capsule()
                                    .stroke(chipQuestion == t(question.zh, question.en) ? Theme.accent : Color(red: 0.0, green: 92.0 / 255.0, blue: 153.0 / 255.0), lineWidth: chipQuestion == t(question.zh, question.en) ? 2 : 1)
                            )
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var answerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                MeowneyLogoAvatar(size: 30)
                Text(chipQuestion)
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            Text(chipAnswer)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var askBar: some View {
        HStack(spacing: 10) {
            TextField(t("問問 Meowney AI…", "Ask Meowney AI…"), text: $askText)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Theme.card)
                .overlay(
                    Capsule()
                        .stroke(Theme.border, lineWidth: 1)
                )
                .clipShape(Capsule())
                .submitLabel(.send)
                .onSubmit {
                    submitAsk()
                }
            Button {
                submitAsk()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .background(Theme.accent)
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.background)
    }

    private func submitAsk() {
        let question = askText.trimmingCharacters(in: .whitespacesAndNewlines)
        if pinGate.unlocked {
            chatQuestion = question
            askText = ""
            showingChat = true
        } else {
            showingUnlock = true
        }
    }
}


// MARK: - 戶口

struct AccountsView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var customAccounts: [String] = []
    @State private var newAccountName = ""
    @State private var showingAddAccount = false
    @State private var showingOpeningBalances = false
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
                        MeowneyHeader(title: AppLanguage.text("戶口", "Accounts", code: appLanguage)) {
                            Button {
                                showingAddAccount = true
                            } label: {
                                Text(AppLanguage.text("＋ 新增", "+ Add", code: appLanguage))
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Theme.card)
                                    .clipShape(Capsule())
                                    .frame(minHeight: 44)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(AppLanguage.text("總資產淨值（已確認交易推算・" + FeatureStore.displayCurrency + "）", "Net assets (estimated from confirmed transactions · " + FeatureStore.displayCurrency + ")", code: appLanguage))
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
                    .listRowBackground(Theme.heroGradient)

                    Section(AppLanguage.text("戶口", "Accounts", code: appLanguage)) {
                        ForEach(balances) { account in
                            HStack(spacing: 12) {
                                Image(systemName: "wallet.pass.fill")
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 32, height: 32)
                                    .background(Theme.accent.opacity(0.16))
                                    .clipShape(Circle())
                                Text(account.name)
                                    .foregroundStyle(Theme.text)
                                if account.balance < 0 {
                                    Text(AppLanguage.text("欠款", "Owed", code: appLanguage))
                                        .font(.caption2)
                                        .fontWeight(.bold)
                                        .foregroundStyle(Theme.expense)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Theme.expense.opacity(0.14))
                                        .clipShape(Capsule())
                                }
                                Spacer()
                                Text(FeatureStore.maskedBalanceText(account.balance))
                                    .font(.headline)
                                    .foregroundStyle(account.balance >= 0 ? Theme.income : Theme.expense)
                            }
                            .listRowBackground(Theme.card)
                        }
                    }

                    Section {
                        HStack(spacing: 12) {
                            Button {
                                showingOpeningBalances = true
                            } label: {
                                Text(AppLanguage.text("⚙ 期初結餘", "⚙ Opening balances", code: appLanguage))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.accent)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Theme.accent.opacity(0.13))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .contentShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            Button {
                                showingAddAccount = true
                            } label: {
                                Text(AppLanguage.text("＋ 新增戶口", "+ Add account", code: appLanguage))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.accent)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Theme.accent.opacity(0.13))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .contentShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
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
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingAddAccount) {
                NavigationStack {
                    Form {
                        Section(AppLanguage.text("新增戶口", "Add account", code: appLanguage)) {
                            TextField(AppLanguage.text("戶口名稱，例如 渣打銀行", "Account name, e.g. Standard Chartered", code: appLanguage), text: $newAccountName)
                            Button(AppLanguage.text("新增", "Add", code: appLanguage)) {
                                addAccount()
                                showingAddAccount = false
                            }
                            .disabled(newAccountName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .listRowBackground(Theme.card)
                    }
                    .scrollContentBackground(.hidden)
                    .background(Theme.background)
                    .navigationTitle(AppLanguage.text("新增戶口", "Add account", code: appLanguage))
                    .navigationBarTitleDisplayMode(.inline)
                }
                .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showingOpeningBalances) {
                OpeningBalancesSheet(accountNames: balances.map { $0.name })
                    .preferredColorScheme(.dark)
            }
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


// v4.1.9：期初結餘收埋喺 sheet，一次過儲存全部戶口。
struct OpeningBalancesSheet: View {
    var accountNames: [String]
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var texts: [String: String] = [:]

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLanguage.text("戶口期初結餘", "Opening balances", code: appLanguage)) {
                    ForEach(accountNames, id: \.self) { name in
                        HStack {
                            Text(name)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            TextField("0.00", text: binding(for: name))
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                        .listRowBackground(Theme.card)
                    }
                    Text(AppLanguage.text("入返每個戶口開始記帳嗰陣嘅真實結餘，淨資產先準。", "Enter each account's real balance when you started tracking, so net assets are accurate.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Color.clear)
                }
                Section {
                    Button(AppLanguage.text("一次過儲存", "Save all", code: appLanguage)) {
                        var balances = FeatureStore.openingBalances
                        for name in accountNames {
                            balances[name] = Int(((Double(texts[name] ?? "") ?? 0) * 100.0).rounded())
                        }
                        FeatureStore.openingBalances = balances
                        dismiss()
                    }
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(AppLanguage.text("期初結餘", "Opening balances", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                let opening = FeatureStore.openingBalances
                for name in accountNames {
                    texts[name] = String(format: "%.2f", Double(opening[name] ?? 0) / 100.0)
                }
            }
        }
    }

    private func binding(for name: String) -> Binding<String> {
        Binding(
            get: { texts[name] ?? "" },
            set: { texts[name] = $0 }
        )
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
                .foregroundStyle(Theme.text)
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
