import SwiftUI
import SwiftData

// MARK: - 統計

struct StatsView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    // v4.1.9：日／周／月粒度＋期間偏移（0 = 而家嗰段）。
    @State private var granularity = "月"
    @State private var periodOffset = 0
    @State private var direction: TransactionDirection = .expense
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    // Round7：預算功能關咗，分類預算卡都要收埋（以前只藏帳目分頁）。
    @AppStorage("featureBudgetEnabled") private var featureBudgetEnabled = true
    // Round31：summary／categories 深連結重置統計頁去今個月。
    @AppStorage("deepLinkResetStats") private var deepLinkResetStats = false
    // Round55 fuzz3：reset 旗寫入時間（過期唔重置）。
    @AppStorage("deepLinkResetStatsAt") private var deepLinkResetStatsAt: Double = 0
    @State private var editingTransaction: LedgerTransaction? = nil
    @State private var selectedMerchant: String? = nil
    @State private var showingMerchantSheet = false
    // v4.1.10：日粒度撳柱揀日（窗口尾日偏移，箭嘴照舊逐段移）。
    @State private var dayShift = 0
    // v4.1.16：拖拉位移搬去圖表子 view，拖嗰陣唔再重畫成頁；
    // 統計數據快取，同一期間／方向只計一次（動畫逐幀唔重計）。
    @State private var snapshotCache = SnapshotCache()

    // v4.1.6：統計只計當前帳本（同 FeatureStore.currentLedger 共用 "currentLedger" key）。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    // v4.1.9：揀緊嗰段期間（日=7日窗、周=一星期、月=一個月）。
    private var periodRange: (start: Date, end: Date) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        if granularity == "日" {
            let endDay = calendar.date(byAdding: .day, value: periodOffset * 7 + dayShift, to: today) ?? today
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
        // Round206 fuzz：同 TrendCalculator.mondayOfWeek 一把
        // 尺，NaN／inf 日期跌今日嗰週，唔好統計週窗口變 NaN。
        let date = date.timeIntervalSinceReferenceDate.isFinite
            ? date : Date()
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
        // Round 8：用共用 MerchantRankingCalculator（trim＋大小寫合併＋同額定序＋
        // 空名顯示「未命名商戶」），同商戶排行榜卡／AI 排行一致。
        MerchantRankingCalculator.ranking(transactions: periodConfirmed, direction: .expense, limit: 10)
            .map { MerchantTotal(merchant: $0.merchant, total: $0.totalMinor) }
    }

    private var currentMonthExpenseTotal: Int {
        LedgerStats.total(periodConfirmed, direction: .expense)
    }

    // v4.1.6：選中商戶今個月全部已確認支出交易。
    private var selectedMerchantTransactions: [LedgerTransaction] {
        guard let merchant = selectedMerchant else { return [] }
        // Round 8：排名已按 trim＋小寫合併，詳情要包晒同一商戶嘅大小寫變體；
        // 「未命名商戶」對應空名交易。
        let selectedKey = MerchantRankingCalculator.merchantKey(merchant)
        let unnamedKey = MerchantRankingCalculator.merchantKey(
            AppLanguage.text("未命名商戶", "Unnamed merchant", code: appLanguage))
        return periodConfirmed.filter { transaction in
            guard transaction.direction == .expense else { return false }
            let key = MerchantRankingCalculator.merchantKey(transaction.merchant)
            if key.isEmpty {
                return selectedKey == unnamedKey
            }
            return key == selectedKey
        }
    }

    struct MonthBar: Identifiable {
        var month: Date
        var label: String
        var isCurrent: Bool
        var segments: [LedgerStats.CategoryTotal]
        var total: Int
        /// Round78 fuzz6：未飽和總額（柱高比例用）。
        var doubleTotal: Double? = nil
        var id: Date { month }
        var effectiveDoubleTotal: Double {
            doubleTotal ?? Double(total)
        }
    }

    // v4.1.16：一次計齊圖表＋分類＋商戶排名，之後拖拉／吸附動畫直接用快取。
    private struct Snapshot {
        var bars: [MonthBar]
        var maxBarDoubleTotal: Double = 1
        var legendCategories: [ExpenseCategory]
        var segmentColors: [ExpenseCategory: Color]
        var categoryTotals: [LedgerStats.CategoryTotal]
        var grandTotal: Int
        var grandDoubleTotal: Double = 0
        var merchantRanking: [MerchantTotal]
        var expenseTotal: Int
        var transfers: [LedgerTransaction]
        var transferTotal: Int
    }

    private struct SnapshotKey: Hashable {
        var granularity: String
        var periodOffset: Int
        var dayShift: Int
        var directionRaw: String
        var ledger: String
        var language: String
        var currency: String
        // Round 8：全欄位簽名取代「筆數＋金額總和」——同額改分類／商戶／
        // 日期／方向／狀態，或者匯率更新，都要令快取失效。
        var transactionSignature: String
        var customCategorySignature: String
        // Round78 fuzz6：快取要跟日走——app 開住過午夜／
        // 月尾，periodOffset 冇變、交易簽名冇變，舊快取
        // 嘅「今日／今月」柱同標籤停喺尋日唔失效。
        var dayStamp: Date
    }

    private final class SnapshotCache {
        var key: SnapshotKey? = nil
        var value: Snapshot? = nil
    }

    private var snapshot: Snapshot {
        let key = SnapshotKey(
            granularity: granularity,
            periodOffset: periodOffset,
            dayShift: dayShift,
            directionRaw: direction.rawValue,
            ledger: currentLedger,
            language: appLanguage,
            currency: displayCurrency,
            transactionSignature: LedgerStats.signature(transactions: transactions),
            // Round78 fuzz6：欄位長度前綴——以前 name+color+
            // icon 直接黐埋加「|」，改名／改色令邊界移位嗰陣
            // 簽名可以一樣（同 round67 交易簽名同一類撞），
            // 圖例顏色唔更新。
            customCategorySignature: StatsChartMath
                .lengthPrefixedSignature(fields:
                    FeatureStore.customCategories.flatMap {
                        [$0.name, $0.colorHex, $0.icon]
                    }),
            dayStamp: Calendar.current.startOfDay(for: Date())
        )
        if snapshotCache.key == key, let cached = snapshotCache.value {
            return cached
        }
        let bars = periodBars
        let confirmed = periodConfirmed
        var legendTotals: [ExpenseCategory: Double] = [:]
        var colors: [ExpenseCategory: Color] = [:]
        for bar in bars {
            for segment in bar.segments
            where segment.effectiveDoubleTotal > 0 {
                legendTotals[segment.category, default: 0] +=
                    segment.effectiveDoubleTotal
                if colors[segment.category] == nil {
                    colors[segment.category] = segmentColor(segment.category)
                }
            }
        }
        let totals = LedgerStats.categoryTotals(confirmed, direction: direction)
        for item in totals where colors[item.category] == nil {
            colors[item.category] = segmentColor(item.category)
        }
        let computed = Snapshot(
            bars: bars,
            maxBarDoubleTotal: max(
                1.0, bars.map { $0.effectiveDoubleTotal }.max() ?? 1),
            // Round 8：圖例同額按分類名排，次序穩定。
            legendCategories: legendTotals.sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.key.rawValue < $1.key.rawValue
            }.map { $0.key },
            segmentColors: colors,
            categoryTotals: totals,
            grandTotal: LedgerStats.total(confirmed, direction: direction),
            grandDoubleTotal: LedgerStats.doubleTotal(
                confirmed, direction: direction),
            merchantRanking: merchantRanking,
            expenseTotal: LedgerStats.total(confirmed, direction: .expense),
            transfers: confirmed.filter { $0.direction == .transfer },
            transferTotal: LedgerStats.total(confirmed, direction: .transfer)
        )
        snapshotCache.key = key
        snapshotCache.value = computed
        return computed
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
                bars.append(MonthBar(month: day, label: label, isCurrent: isToday, segments: LedgerStats.categoryTotals(confirmed, direction: direction), total: LedgerStats.total(confirmed, direction: direction), doubleTotal: LedgerStats.doubleTotal(confirmed, direction: direction)))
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
                bars.append(MonthBar(month: monday, label: label, isCurrent: isCurrent, segments: LedgerStats.categoryTotals(confirmed, direction: direction), total: LedgerStats.total(confirmed, direction: direction), doubleTotal: LedgerStats.doubleTotal(confirmed, direction: direction)))
            }
            return bars
        }
        for offset in stride(from: periodOffset - 5, through: periodOffset, by: 1) {
            let month = LedgerFormat.month(byAdding: offset, to: Date())
            let confirmed = LedgerStats.confirmed(ledgerTransactions, in: month)
            bars.append(MonthBar(month: month, label: LedgerFormat.shortMonthTitle(month), isCurrent: offset == 0, segments: LedgerStats.categoryTotals(confirmed, direction: direction), total: LedgerStats.total(confirmed, direction: direction), doubleTotal: LedgerStats.doubleTotal(confirmed, direction: direction)))
        }
        return bars
    }

    private static func dayMonthLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        return "\(calendar.component(.day, from: date))/\(calendar.component(.month, from: date))"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    let snap = snapshot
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
                        chartCard(snap)
                        SpendingTrendCardView(transactions: ledgerTransactions)
                        WeeklySavingsCardView(transactions: ledgerTransactions)
                        breakdownCard(snap)
                        // Round3：分類預算係每月預算，只喺月粒度＋支出顯示；
                        // 未設定任何分類預算就唔出卡（卡內部判斷）。
                        // Overnight round5 (Part C C8)：預算係現行一份，
                        // 冇歷史版本；舊月份支出對現行預算計 % 會誤導
                        // （上年 12 月用今年先 set 嘅預算判斷超支），
                        // 所以只喺今個月（periodOffset == 0）顯示。
                        if granularity == "月" && periodOffset == 0 && direction == .expense && FeatureVisibilityPolicy.showsCategoryBudgetCard(budgetEnabled: featureBudgetEnabled) {
                            CategoryBudgetStatsCard(totals: snap.categoryTotals,
                                                    periodLabel: periodSelectorLabel)
                        }
                        // Overnight round34：商戶排名跟揀緊期間——
                        // 以前永遠今個月，揀上個月分類總額係上月、
                        // 排名係今月，兩張卡對唔上又冇標明。
                        MerchantRankingCardView(transactions: periodConfirmed)
                    }
                    .padding(.horizontal, Theme.pageMargin)
                    .readableContentWidth()
                    .padding(.top, 16)
                    // v4.1.17：底留位俾浮動 tab bar，趨勢卡提示字唔再俾佢遮住
                    .padding(.bottom, 110)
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
            .onChange(of: granularity) { _, _ in
                periodOffset = 0
                dayShift = 0
            }
            .onAppear { consumeDeepLinkResetStats() }
            .onChange(of: deepLinkResetStats) { _, _ in
                consumeDeepLinkResetStats()
            }
        }
    }

    /// Round31：widget summary／categories 講緊今個月支出，
    /// 落統計頁要返今個月＋月粒度＋支出方向——以前淨切 tab，
    /// 停喺舊月份／收入方向，數字同 widget 對唔上。
    private func consumeDeepLinkResetStats() {
        guard deepLinkResetStats else { return }
        let storedAt = deepLinkResetStatsAt
        deepLinkResetStats = false
        deepLinkResetStatsAt = 0
        guard DeepLinkPolicy.isFresh(storedAt: storedAt) else { return }
        periodOffset = 0
        dayShift = 0
        granularity = "月"
        direction = .expense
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
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 10)
                .background(direction == value ? Theme.directionColor(value) : Color.clear)
                .foregroundStyle(direction == value ? Color.black : Theme.secondaryText)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(direction == value ? [.isButton, .isSelected] : [.isButton])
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
                movePeriod(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLanguage.text("上一期", "Previous period", code: appLanguage))
            Text(periodSelectorLabel)
                .font(.subheadline)
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Button {
                movePeriod(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLanguage.text("下一期", "Next period", code: appLanguage))
            .disabled(!canMoveForward)
            .opacity(canMoveForward ? 1.0 : 0.3)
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
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 8)
                .background(granularity == value ? Theme.accentFill : Color.clear)
                .foregroundStyle(granularity == value ? Color.white : Theme.secondaryText)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(granularity == value ? [.isButton, .isSelected] : [.isButton])
    }

    // v4.1.10：疊色 Bar（照 Ching 款，Wong 22:41 批准）——每段一條柱按分類顏色疊，
    // 金額喺柱頂，揀緊嗰段白框，撳柱揀段，下面圖例色塊＋logo＋名。圓環圖刪走。
    private func chartCard(_ snapshot: Snapshot) -> some View {
        StatsChartCardView(
            title: chartTitle,
            bars: snapshot.bars,
            maxBarDoubleTotal: snapshot.maxBarDoubleTotal,
            legendCategories: snapshot.legendCategories,
            segmentColors: snapshot.segmentColors,
            hideBalances: hideBalances,
            displayCurrency: displayCurrency,
            canMoveForward: canMoveForward,
            onMove: { steps in movePeriod(by: steps) },
            onSelectBar: { index in selectBar(at: index, barCount: snapshot.bars.count) }
        )
    }

    // v4.1.15：期間移動統一封頂，唔去未來。
    // 日粒度 combined = periodOffset*7+dayShift 必須 <= 0（舊 bug：dayShift 負數時
    // 右箭嘴照加 periodOffset，一跳就去到未來 12月24-30日）。
    private var canMoveForward: Bool {
        if granularity == "日" {
            return periodOffset * 7 + dayShift < 0
        }
        return periodOffset < 0
    }

    private func movePeriod(by steps: Int) {
        // Round67 fuzz5：下限夾 -1200 期（同 AI 月份／趨勢窗口
        // 一致）——以前無限向舊，月份標籤俾 LedgerFormat 夾住
        // 停喺 -12000 個月、6 支柱變同一月，撳極都唔郁。
        if granularity == "日" {
            let combined = max(-1200 * 7,
                min(0, periodOffset * 7 + dayShift + steps * 7))
            periodOffset = combined / 7
            dayShift = combined - periodOffset * 7
        } else {
            periodOffset = max(-1200, min(0, periodOffset + steps))
        }
    }

    // 撳柱揀段：周／月直接移 periodOffset；日就將窗口尾日移去嗰日。
    private func selectBar(at index: Int, barCount: Int) {
        let lastIndex = barCount - 1
        if index == lastIndex {
            return
        }
        if granularity == "日" {
            let combined = max(-1200 * 7,
                min(0, periodOffset * 7 + dayShift + index - lastIndex))
            periodOffset = combined / 7
            dayShift = combined - periodOffset * 7
        } else {
            periodOffset = max(-1200,
                min(0, periodOffset + index - lastIndex))
        }
    }

    // 分類顏色：自訂分類有自訂色就用自訂色，冇就用內置分類色。
    private func segmentColor(_ category: ExpenseCategory) -> Color {
        if let custom = FeatureStore.customCategories.first(where: { $0.name == category.rawValue }) {
            return Color(hex: custom.colorHex)
        }
        return Theme.categoryColor(category)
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
        if AppLanguage.isEnglish(code: appLanguage) {
            return periodText + " " + directionLabel(direction) + " (" + displayCurrency + " · Confirmed)"
        }
        return periodText + directionLabel(direction) + "（" + displayCurrency + "・已確認）"
    }

    private func breakdownCard(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if direction == .transfer {
                Text(AppLanguage.text("\(periodSelectorLabel)轉帳", "\(periodSelectorLabel) Transfers", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Text(AppLanguage.text("轉賬總額（唔計入支出／收入）", "Total transfers (not counted as expenses / income)", code: appLanguage) + " " + FeatureStore.maskedBalanceText(snapshot.transferTotal))
                    .foregroundStyle(Theme.secondaryText)
                if snapshot.transfers.isEmpty {
                    Text(AppLanguage.text("呢段期間未有轉賬紀錄。", "No transfers in this period.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach(snapshot.transfers) { transaction in
                        transferRow(transaction)
                    }
                }
            } else {
                HStack {
                    Text(AppLanguage.text("\(periodSelectorLabel)\(directionLabel(direction))分類", "\(periodSelectorLabel) \(directionLabel(direction)) by Category", code: appLanguage))
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Text(FeatureStore.maskedBalanceText(snapshot.grandTotal))
                        .font(.headline)
                        .foregroundStyle(direction == .expense ? Theme.expense : Theme.income)
                }
                if snapshot.categoryTotals.isEmpty {
                    // Round67 fuzz5：分類總額全零（相抵／零金額）
                    // 唔等於冇紀錄，文案分開講。
                    Text(periodConfirmed.contains(where: {
                        $0.direction == direction
                    })
                        ? AppLanguage.text("呢段期間\(directionLabel(direction))相抵或零金額，分類總額係 0。", "\(directionLabel(direction)) in this period net to zero.", code: appLanguage)
                        : AppLanguage.text("呢段期間未有\(directionLabel(direction))紀錄。", "No \(directionLabel(direction).lowercased()) records in this period.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    // Overnight round22：佔比用最大餘數法加埋 100%
                    // （見 LedgerStats.categorySharePercents）。
                    // Round78 fuzz6：佔比跟未飽和 Double——
                    // 兩類都飽和 Int.max 嗰陣以前出 50/50。
                    let sharePercents = LedgerStats.categorySharePercents(
                        doubleTotals: snapshot.categoryTotals.map {
                            $0.effectiveDoubleTotal
                        },
                        grandDoubleTotal: snapshot.grandDoubleTotal)
                    ForEach(Array(snapshot.categoryTotals.enumerated()),
                            id: \.element.id) { index, item in
                        breakdownRow(item, snapshot: snapshot,
                                     sharePercent: sharePercents[index])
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
                    Text(FeatureStore.maskedText(transaction.merchant)) // Round131
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: transaction)))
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
            return DisplayNames.localized(transaction.accountName)
        }
        return DisplayNames.localized(transaction.accountName) + " → " + DisplayNames.localized(transaction.destinationAccount)
    }

    // v4.1.6：商戶排名 — 只喺支出方向顯示；撳商戶開 sheet 睇該商戶今個月全部支出交易。
    @ViewBuilder
    private func merchantRankingCard(_ snapshot: Snapshot) -> some View {
        if direction == .expense && !snapshot.merchantRanking.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(AppLanguage.text("商戶排名", "Top Merchants", code: appLanguage))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                ForEach(snapshot.merchantRanking) { item in
                    let percent = snapshot.expenseTotal > 0 ? Double(item.total) / Double(snapshot.expenseTotal) : 0
                    Button {
                        selectedMerchant = item.merchant
                        showingMerchantSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.merchant)
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Spacer()
                            Text(FeatureStore.maskedBalanceText(item.total))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            // C10 隱藏結餘遮佔比；C14 負數總額夾 0...100%。
                            Text(hideBalances ? "****" : String(format: "%.1f%%", min(max(percent, 0), 1) * 100.0))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                                .frame(minWidth: 52, alignment: .trailing)
                        }
                        // A11y Round4：卡入面唔係 List row，之前撳位得
                        // 文字高（約 20pt），補返 44pt。
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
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
                                Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: transaction)))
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
            // v4.1.127：唯讀 sheet 加右上「完成」，同 Insights 版睇齊，
            // 唔使靠下拉關閉。用 binding 關，唔用 @Environment dismiss
            // （呢個係 StatsView 內 computed var，env 會指去 tab 嗰層）。
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLanguage.text("完成", "Done", code: appLanguage)) {
                        showingMerchantSheet = false
                    }
                }
            }
        }
    }

    // v4.1.10：分類行照 Ching 款——色點＋logo＋名＋金額＋%＋›，下面幼進度條用分類色。
    private func breakdownRow(_ item: LedgerStats.CategoryTotal, snapshot: Snapshot, sharePercent: Int) -> some View {
        let percent = snapshot.grandDoubleTotal > 0
            ? item.effectiveDoubleTotal / snapshot.grandDoubleTotal : 0
        let rowColor = snapshot.segmentColors[item.category] ?? segmentColor(item.category)
        return VStack(spacing: 8) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(rowColor)
                    .frame(width: 11, height: 11)
                CategoryIconView(category: item.category, size: 28)
                Text(item.category.localizedLabel)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer()
                Text(hideBalances ? "****" : LedgerFormat.display(item.total))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(hideBalances ? "****" : "\(sharePercent)%")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .frame(minWidth: 40, alignment: .trailing)
                // Round16：呢行唔係掣，chevron 唔好俾 VoiceOver 當可撳提示讀。
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.cardLight)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(rowColor)
                        // Round7：負數分類嗰陣 percent 可以負／>1，條闊夾 0...1。
                        .frame(width: hideBalances ? 0 : geometry.size.width * CGFloat(min(max(percent, 0), 1)))
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}


/// 統計柱圖純數學（round67 fuzz5 抽出俾測試）。
enum StatsChartMath {
    /// 柱頂縮寫金額。負數以前經 LedgerFormat.display 出
    /// "-HKD 12.00"，剝唔走貨幣前綴，柱頂闊過正數嗰邊；
    /// 直接用 LedgerTransaction.format（"HKD -12.00"）剝前綴。
    static func compactAmount(totalMinor: Int,
                              displayCurrency: String) -> String {
        if totalMinor == 0 {
            return "0"
        }
        // Round7：JPY／KRW 顯示貨幣 minor 就係整數單位，唔除 100——
        // 以前 JPY 150,000 柱頂寫 $1.50K（差 100 倍）。
        // Overnight round2：除數跟 CurrencyMinorUnits，VND／IDR
        // 顯示貨幣同樣唔除、KWD／BHD／OMR 除 1000。
        let divisor = CurrencyMinorUnits.divisor(for: displayCurrency)
        let dollars = Double(totalMinor) / divisor
        if abs(dollars) >= 1000 {
            // Round78 fuzz6：加 M／B 級——以前 $1,500,000
            // 柱頂寫「$1500K」、999,999.99 四捨五入寫
            // 「$1000K」，闊過柱又唔啱級。揀級嗰陣預留
            // 四捨五入升級（999.995K 直接入 M）。
            // Overnight round111 final fuzz：加 T／P 級同
            // widget compactMajorText 一把尺——以前一萬億
            // 柱頂寫「$1000B」，同 widget「$1.0T」對唔上。
            let units: [(scale: Double, suffix: String)] = [
                (1e15, "P"), (1e12, "T"), (1e9, "B"),
                (1e6, "M"), (1e3, "K")
            ]
            for unit in units
            where abs(dollars) >= unit.scale * 0.999995 {
                // Round170 fuzz：負額以前出「$-1.5M」，負號
                // 夾喺 $ 同數字中間，同 web round166 柱頂
                // 「-$1.5M」同小額嗰邊「-12」都對唔上；
                // 符號行先、絕對值跟後。
                var text = String(
                    format: "%@$%.2f%@",
                    dollars < 0 ? "-" : "",
                    abs(dollars) / unit.scale,
                    unit.suffix)
                if text.hasSuffix("0" + unit.suffix) {
                    text = String(text.dropLast(2)) + unit.suffix
                }
                if text.hasSuffix(".0" + unit.suffix) {
                    text = String(text.dropLast(3)) + unit.suffix
                }
                return text
            }
        }
        let code = CurrencyMinorUnits.normalizedCode(displayCurrency)
        let full = LedgerTransaction.format(
            amountMinor: totalMinor, currencyCode: code)
        let prefix = code + " "
        var text = full
        if text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if text.hasSuffix(".000") {
            text = String(text.dropLast(4))
        } else if text.hasSuffix(".00") {
            text = String(text.dropLast(3))
        }
        return text
    }

    /// 疊色段高：加埋等於柱高（最少 4pt 可見）。
    /// 以前每段 max(比例, 2pt)：分類多／有負數分類相抵嗰陣
    /// 段高總和超過柱高，柱頂衝出圖表、比例亦走樣。而家按
    /// 正額段比例縮放去柱高；2pt 最小段高只喺塞得落先用。
    /// Round78 fuzz6：欄位長度前綴簽名（快取 key 用）——
    /// 欄位本身有分隔符嗰陣邊界唔會撞。
    static func lengthPrefixedSignature(fields: [String]) -> String {
        fields.map { "\($0.utf8.count):\($0)" }
            .joined(separator: "|")
    }

    static func segmentHeights(segmentTotals: [Int],
                               barTotal: Int,
                               barHeight: Double) -> [Double] {
        segmentHeights(
            doubleSegmentTotals: segmentTotals.map { Double($0) },
            barDoubleTotal: Double(barTotal),
            barHeight: barHeight)
    }

    /// Round78 fuzz6：Double 版段高——段總額飽和咗之後
    /// 比例救唔返；barHeight 非有限（NaN／inf）以前出
    /// NaN 高度俾 SwiftUI frame，而家當 4pt 最小柱。
    static func segmentHeights(doubleSegmentTotals: [Double],
                               barDoubleTotal: Double,
                               barHeight: Double) -> [Double] {
        // Round142 fuzz：段總額加到 inf／bar 總額 inf 以前
        // 成支柱段高歸零（比例本身明明計到）。夾喺有限
        // 量級先計比例，NaN 段照舊當 0。
        let cappedSegments = doubleSegmentTotals.map {
            $0.isNaN ? 0
                : min(1e18, max(-1e18, $0))
        }
        let cappedBarTotal = barDoubleTotal.isNaN
            ? 0 : min(1e18, barDoubleTotal)
        guard cappedBarTotal > 0 else {
            return doubleSegmentTotals.map { _ in 0 }
        }
        let positiveSum = cappedSegments.reduce(0.0) {
            $0 + max(0, $1)
        }
        guard positiveSum > 0, positiveSum.isFinite else {
            return doubleSegmentTotals.map { _ in 0 }
        }
        let target = barHeight.isFinite ? max(barHeight, 4) : 4
        // v4.1.157 area C：先除後乘——段額接近 Double
        // 上限嗰陣 target * 段額溢出 inf，段高出 inf
        // 俾 SwiftUI frame；比例本身永遠喺 0...1。
        let proportional = cappedSegments.map {
            $0 > 0 ? target * ($0 / positiveSum) : 0
        }
        let withMinimum = proportional.map {
            $0 > 0 ? max($0, 2) : 0
        }
        if withMinimum.reduce(0, +) <= target + 0.001 {
            // 最小段高塞得落：補返差額去最大段，總和仍等於柱高。
            var heights = withMinimum
            let shortfall = target - heights.reduce(0, +)
            if shortfall > 0,
               let largest = proportional.indices.max(by: {
                   proportional[$0] < proportional[$1]
               }) {
                heights[largest] += shortfall
            }
            return heights
        }
        return proportional
    }
}

// MARK: - 統計圖表卡（v4.1.16：拖拉狀態獨立，逐幀只移位，唔重計數據）

private struct StatsChartCardView: View {
    var title: String
    var bars: [StatsView.MonthBar]
    var maxBarDoubleTotal: Double = 1
    var legendCategories: [ExpenseCategory]
    var segmentColors: [ExpenseCategory: Color]
    var hideBalances: Bool
    var displayCurrency: String
    var canMoveForward: Bool
    var onMove: (Int) -> Void
    var onSelectBar: (Int) -> Void

    @State private var dragX: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.text)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                    Button {
                        onSelectBar(index)
                    } label: {
                        VStack(spacing: 4) {
                            Text(hideBalances ? "****" : compactBarAmount(bar.total))
                                .font(.caption2)
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            stackedBar(bar, isSelected: index == bars.count - 1)
                            Text(bar.label)
                                .font(.caption)
                                .fontWeight(bar.isCurrent || index == bars.count - 1 ? .bold : .regular)
                                .foregroundStyle(bar.isCurrent ? Theme.accent : Theme.secondaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Round16：柱以前 VoiceOver 淨係讀縮寫金額同標籤，
                    // 唔知邊支係揀緊嗰期、撳咗會點。
                    .accessibilityLabel(bar.label + AppLanguage.text("，總數 ", ", total ") + (hideBalances ? AppLanguage.text("金額已隱藏", "amount hidden") : compactBarAmount(bar.total)))
                    .accessibilityHint(AppLanguage.text("撳入去睇嗰期", "Shows that period"))
                    .accessibilityAddTraits(index == bars.count - 1 ? [.isButton, .isSelected] : [.isButton])
                }
            }
            // Round13：固定 210pt 高喺 AX 字級下柱頂金額＋柱底標籤
            // 會俾截，改 minHeight，圖表照舊、大字級自動撐高。
            .frame(minHeight: 210)
            .offset(x: dragX)
            .simultaneousGesture(swipeGesture)
            if !legendCategories.isEmpty {
                legendView
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // 左右拉切期：拖嗰陣只改 dragX（本 view 重畫，數據唔重計）；
    // 放手先吸附一段並通知上層換期；已到而家嗰段向左拉橡筋，唔去未來。
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let dx = value.translation.width
                dragX = (dx < 0 && !canMoveForward) ? dx * 0.3 : dx
            }
            .onEnded { value in
                let dx = value.predictedEndTranslation.width
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    dragX = 0
                    if dx > 60 {
                        onMove(-1)
                    } else if dx < -60 {
                        onMove(1)
                    }
                }
            }
    }

    private var legendView: some View {
        // Round13：AX 字級下圖例名（尤其英文長分類名）喺 92/150pt
        // 格入面截斷，AX 時每格最少 220pt，自動變少欄。
        let minimum: CGFloat = dynamicTypeSize.isAccessibilitySize ? 220 : (AppLanguage.isEnglish ? 150 : 92)
        let columns = [GridItem(.adaptive(minimum: minimum), alignment: .leading)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(legendCategories, id: \.self) { category in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(segmentColors[category] ?? Theme.categoryColor(category))
                        .frame(width: 11, height: 11)
                    CategoryIconView(category: category, size: 18, showBackground: false)
                    Text(category.localizedLabel)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }
        }
    }

    private func compactBarAmount(_ totalMinor: Int) -> String {
        StatsChartMath.compactAmount(
            totalMinor: totalMinor, displayCurrency: displayCurrency)
    }

    private func stackedBar(_ bar: StatsView.MonthBar, isSelected: Bool) -> some View {
        let chartHeight: CGFloat = 150
        // C10：隱藏結餘時柱高／疊色段比例照畫等於洩露邊期使多
        // 幾多；改全部等高佔位柱（仍可撳揀期，金額已遮罩）。
        // 同一個 VStack 入面用條件分支，唔好 early return 另一種
        // view type（some View opaque type 唔容許）。
        // Round78 fuzz6：柱高跟未飽和 Double——兩期都飽和
        // Int.max 嗰陣以前等高，真額差一倍都唔知。
        let barHeight = chartHeight
            * CGFloat(bar.effectiveDoubleTotal / maxBarDoubleTotal)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if hideBalances {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.cardLight)
                    .frame(width: 34, height: 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
                    )
            } else if bar.total > 0 {
                // Round67 fuzz5：段高經 StatsChartMath 縮放，
                // 加埋等於柱高（負數段 0、多分類唔衝出圖表）。
                let segments = Array(bar.segments.reversed())
                let heights = StatsChartMath.segmentHeights(
                    doubleSegmentTotals: segments.map {
                        $0.effectiveDoubleTotal
                    },
                    barDoubleTotal: bar.effectiveDoubleTotal,
                    barHeight: Double(barHeight))
                VStack(spacing: 0) {
                    ForEach(Array(segments.enumerated()),
                            id: \.element.id) { index, segment in
                        Rectangle()
                            .fill(segmentColors[segment.category] ?? Theme.categoryColor(segment.category))
                            .frame(width: 34,
                                   height: CGFloat(heights[index]))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
                )
                .drawingGroup()
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.cardLight)
                    .frame(width: 34, height: 4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
                    )
            }
        }
        .frame(height: chartHeight)
    }
}

// MARK: - AI 消費洞察（本機分析，唔上網）

/// Round7 統計審核：每日平均純邏輯。
/// 今個月：分子只計月初至今日（連今日全日），分母係已過日數——
/// 以前分子用成個月總額（連未來日期交易），分母用已過日數，
/// 月初入咗一筆月尾大額支出，每日平均同月尾推算即刻脹幾倍。
/// 過去月份：成個月總額 ÷ 成個月日數。四捨五入，同趨勢平均一致
/// （以前整數除法截尾，每日平均永遠少一仙）。
enum DailyAverageCalculator {
    static func dailyAverageMinor(
        transactions: [LedgerTransaction],
        monthOffset: Int,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        // Round218 fuzz：referenceDate 非有限以前 components
        // 全 nil、startOfDay 跟住 NaN，日均窗口對唔上任何
        // 交易靜靜變零／elapsed 壞值（BudgetCalculator
        // round214、Trend windowStart round210 已守、日均
        // 漏咗）；壞值跌今日，同 web elapsedDaysIn 一把尺。
        let referenceDate = referenceDate
            .timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        let offset = max(-1200, min(0, monthOffset)) // round34 極端 offset 防 Calendar 跌返今月
        let components = calendar.dateComponents([.year, .month], from: referenceDate)
        let thisMonthStart = calendar.date(from: components)
            ?? calendar.startOfDay(for: referenceDate)
        let start = calendar.date(byAdding: .month, value: offset, to: thisMonthStart)
            ?? thisMonthStart
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: start) ?? start
        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        let isCurrentMonth = offset == 0
        let end = isCurrentMonth ? min(nextMonth, tomorrowStart) : nextMonth
        let daysInMonth = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let elapsed = isCurrentMonth
            ? calendar.component(.day, from: referenceDate)
            : daysInMonth
        guard elapsed > 0 else { return 0 }
        // Overnight round67 fuzz5：逐筆 Double 累計先除——以前
        // 飽和 Int 總額做分子，大量封頂額交易嗰陣平均俾拉低
        // （同 round58 趨勢／預測平均同一類，呢度漏咗）。
        var total = 0.0
        for transaction in transactions
        where transaction.direction == .expense
            && transaction.status == .confirmed
            && !transaction.isTrashed
            && transaction.createdAt >= start
            && transaction.createdAt < end {
            total += Double(FeatureStore.convertedMinor(for: transaction))
        }
        return averageMinor(doubleTotal: total, elapsedDays: elapsed)
    }

    /// 平均純數學（抽出俾測試飽和邊界）：四捨五入、飽和夾返。
    static func averageMinor(doubleTotal: Double, elapsedDays: Int) -> Int {
        guard elapsedDays > 0 else { return 0 }
        return FeatureStore.saturatingInt(
            fromDouble: doubleTotal / Double(elapsedDays))
    }
}

struct AIInsightsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    // Overnight round3：預算功能開關——關咗 AI 預算卡要收起。
    @AppStorage("featureBudgetEnabled") private var featureBudgetEnabled = true
    // v4.1.8：本機 AI 免費入頁唔使密碼；Gemini 解鎖狀態只影響 badge／ask bar／自動分類。
    @ObservedObject private var pinGate = AIPinGate.shared
    @State private var askText = ""
    @State private var showingUnlock = false
    @State private var chipQuestion = ""
    // v4.1.10 AI 一版過：月份選擇、預測／分析／查數分組、內嵌對話串。
    @ObservedObject private var chatStore = AIChatStore.shared
    @State private var aiMonthOffset = 0
    @State private var aiGroup = 0

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    // AI 洞察只計當前帳本（同 FeatureStore.currentLedger 共用 "currentLedger" key）。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    private var currentMonthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: LedgerFormat.month(byAdding: aiMonthOffset, to: Date()))
    }

    private var previousMonthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: LedgerFormat.month(byAdding: aiMonthOffset - 1, to: Date()))
    }

    private var currentMonthExpenseMinor: Int {
        LedgerStats.total(currentMonthConfirmed, direction: .expense)
    }

    /// Round91 fuzz7：未飽和今月支出——預算使用 %／
    /// 超支額／預算剩額以前用飽和 Int 計，真額超過
    /// Int.max 嗰陣 % 俾夾細、剩額夾到啱啱好 0 扮未
    /// 超支（budgetProgress round78 已跟 double，
    /// 文字嗰幾處漏咗）。
    private var currentMonthDoubleExpenseMinor: Double {
        LedgerStats.doubleTotal(
            currentMonthConfirmed, direction: .expense)
    }

    private var previousMonthExpenseMinor: Int {
        LedgerStats.total(previousMonthConfirmed, direction: .expense)
    }

    private var monthChangePercent: Double {
        // Round78 fuzz6：分子分母都用未飽和 Double 總額——
        // 兩月都飽和 Int.max 嗰陣以前變化率出 0%。
        let previous = LedgerStats.doubleTotal(
            previousMonthConfirmed, direction: .expense)
        guard previous > 0, previous.isFinite else { return 0 }
        let current = LedgerStats.doubleTotal(
            currentMonthConfirmed, direction: .expense)
        guard current.isFinite else {
            if current.isNaN { return 0 }
            return current > 0
                ? Double(Int.max) : -Double(Int.max)
        }
        // Round174 fuzz：上月 1 仙、今月大額嗰陣 stat card
        // 「對比上月」出天文 % 撐爆版面（usedPercent
        // round170 已夾，呢處漏咗）；同把尺夾 ±Int.max。
        return max(-Double(Int.max), min(
            (current - previous) / previous * 100.0,
            Double(Int.max)))
    }

    private var dailyAverageMinor: Int {
        DailyAverageCalculator.dailyAverageMinor(
            transactions: ledgerTransactions, monthOffset: aiMonthOffset)
    }

    private var selectedMonthDate: Date {
        LedgerFormat.month(byAdding: aiMonthOffset, to: Date())
    }

    private var daysInSelectedMonth: Int {
        Calendar.current.range(of: .day, in: .month, for: selectedMonthDate)?.count ?? 30
    }

    private var monthLabel: String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish(code: appLanguage) {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMM yyyy"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "yyyy年M月"
        }
        return formatter.string(from: selectedMonthDate)
    }

    private var budgetDisplayMinor: Int {
        // Round7：共用四捨五入算法，同預算頁／LocalAI／widget 一致。
        // Overnight round3：預算功能關咗回 0，AI 預算卡／%／
        // 進度條／超支提示一齊收起（以前關咗照出）。
        // Overnight round34：預算係現行一份冇歷史版本，揀舊月份
        // 唔好用今日預算判斷舊月超支（同分類預算卡 round5 一致）。
        aiMonthOffset == 0 ? FeatureVisibilityPolicy.aiBudgetDisplayMinor(
            budgetEnabled: featureBudgetEnabled,
            budgetMinor: FeatureStore.budgetDisplayMinor(
                hkd: UserDefaults.standard.double(forKey: "monthlyBudgetHKD"))) : 0
    }

    private var budgetProgress: Double {
        if budgetDisplayMinor <= 0 {
            return 0
        }
        return min(max(LedgerStats.doubleTotal(
            currentMonthConfirmed, direction: .expense)
            / Double(budgetDisplayMinor), 0), 1.0)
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
        // Round 8：用共用 MerchantRankingCalculator，同統計頁排名一致。
        MerchantRankingCalculator.ranking(transactions: currentMonthConfirmed, direction: .expense, limit: 3)
            .map { MerchantTotal(merchant: $0.merchant, total: $0.totalMinor) }
    }

    private var subscriptionMonthlyMinor: Int {
        // 用共用每月等值（yearly ÷12），唔好將年費當月費。
        SubscriptionDueDate.monthlyTotalMinor(rules: FeatureStore.recurringRules)
    }

    private var alertText: String? {
        // C10：隱藏結餘時「已超支」本身都洩露預算狀態，跳過。
        if !hideBalances && budgetDisplayMinor > 0 && currentMonthDoubleExpenseMinor > Double(budgetDisplayMinor) {
            return t("今個月已超支 ", "Over budget by ") + FeatureStore.maskedBalanceText(FeatureStore.saturatingInt(fromDouble: currentMonthDoubleExpenseMinor - Double(budgetDisplayMinor))) + t("，要留意喵。", " this month — watch out.")
        }
        if subscriptionMonthlyMinor > 0 {
            return t("訂閱每月約 ", "Subscriptions cost about ") + FeatureStore.maskedBalanceText(subscriptionMonthlyMinor) + t("，記得定期檢查有冇唔用嘅訂閱喵。", " per month — review unused subscriptions regularly.")
        }
        return nil
    }

    private struct CategoryIncrease {
        var category: ExpenseCategory
        var increase: Int
        var doubleIncrease: Double = 0
        /// 上月冇／負數嗰陣百分比冇意義（以前硬寫 +100%）；nil 顯示「上個月未有」。
        var percent: Double?
        /// Round58 fuzz4：上月嗰類係淨退款（負數）唔係「未有」，
        /// 文案要分開，唔好講錯。
        var previousWasNegative: Bool = false
    }

    private var biggestCategoryIncrease: CategoryIncrease? {
        let currentTotals = LedgerStats.categoryTotals(currentMonthConfirmed, direction: .expense)
        let previousTotals = LedgerStats.categoryTotals(previousMonthConfirmed, direction: .expense)
        var best: CategoryIncrease? = nil
        for item in currentTotals where item.effectiveDoubleTotal > 0 {
            // Round58：今月嗰類本身淨退款（負數）唔係「使多咗」。
            // Round78 fuzz6：升幅跟未飽和 Double——兩月嗰類
            // 都飽和 Int.max 嗰陣以前升幅計做 0，提示唔出。
            var previousTotal = 0.0
            for previousItem in previousTotals where previousItem.category == item.category {
                previousTotal = previousItem.effectiveDoubleTotal
            }
            let doubleIncrease = item.effectiveDoubleTotal - previousTotal
            let increase = FeatureStore.saturatingInt(
                fromDouble: doubleIncrease)
            if doubleIncrease > 0 {
                // Round174 fuzz：上月嗰類 1 仙、今月大額升幅
                // % 天文數字撐爆提示句；同 monthChangePercent
                // 一把尺夾 Int.max，NaN 當冇百分比。
                let rawPercent = previousTotal > 0
                    ? doubleIncrease / previousTotal * 100.0
                    : Double.nan
                let percent: Double? = rawPercent.isNaN
                    ? nil
                    : min(rawPercent, Double(Int.max))
                if let existing = best {
                    if doubleIncrease > existing.doubleIncrease {
                        best = CategoryIncrease(category: item.category, increase: increase, doubleIncrease: doubleIncrease, percent: percent, previousWasNegative: previousTotal < 0)
                    }
                } else {
                    best = CategoryIncrease(category: item.category, increase: increase, doubleIncrease: doubleIncrease, percent: percent, previousWasNegative: previousTotal < 0)
                }
            }
        }
        return best
    }

    private var observationText: String {
        // Round58：上月總額 <= 0（淨退款月）嗰陣分類升幅照成立，
        // 以前成句提示俾 previousMonthExpenseMinor > 0 擋走。
        if let increase = biggestCategoryIncrease {
            // C10：隱藏結餘時唔出升幅 %（金額已遮罩）。
            let percentSuffix: String
            if hideBalances {
                percentSuffix = t("喵～", ".")
            } else if let percent = increase.percent {
                percentSuffix = String(format: t("（升咗 %.1f%%）喵～", " (+%.1f%%) vs last month."), percent)
            } else if increase.previousWasNegative {
                percentSuffix = t("（上個月呢類係淨退款）喵～", " (net refunds in this category last month).")
            } else {
                percentSuffix = t("（上個月未有呢類支出）喵～", " (new category vs last month).")
            }
            let periodWord = aiMonthOffset == 0 ? t("今個月", "this month") : monthLabel
            return t("主子提示：", "Heads up: ") + periodWord + t("「", " \"") + increase.category.localizedLabel + t("」比上個月多咗 ", "\" is up ") + FeatureStore.maskedBalanceText(increase.increase) + percentSuffix
        }
        // Round67 fuzz5：總額 0 但有支出相抵嗰陣唔好講
        // 「未有已確認支出」——跌去下面總結句報總額。
        if currentMonthExpenseMinor == 0,
           !currentMonthConfirmed.contains(where: {
               $0.direction == .expense
           }) {
            // Round19：以前一律叫人「確認待確認交易」，但首次使用
            // 根本未有任何交易（亦未設定捷徑），講錯下一步。
            if ledgerTransactions.isEmpty {
                return t("未有任何交易。去「帳目」撳 + 新增，或者喺設定設定自動記帳捷徑，呢度就會開始分析你嘅消費喵。", "No transactions yet. Add one with + on the Ledger tab, or set up the auto-logging Shortcut in Settings, and this page will start analysing your spending.")
            }
            // Overnight round45：揀舊月份嗰陣呢兩句以前照寫
            // 「今個月」（round34 修咗升幅句同支出格，漏咗
            // 零支出同總結句），月份名跟揀緊嗰個月。
            let periodWord = aiMonthOffset == 0
                ? t("今個月", "this month") : monthLabel
            if ledgerTransactions.contains(where: { $0.status == .pending }) {
                return periodWord + t("仲未有已確認支出，確認待確認交易之後，呢度會自動分析你嘅消費喵。", " has no confirmed spending yet. Confirm pending transactions and this page will analyse your spending.")
            }
            return periodWord + t("仲未有已確認支出，入咗帳之後呢度會自動分析你嘅消費喵。", " has no confirmed spending yet. Once you log some, this page will analyse your spending.")
        }
        let periodWord = aiMonthOffset == 0
            ? t("今個月", "this month") : monthLabel
        return periodWord + t("支出 ", " spending is ") + FeatureStore.maskedBalanceText(currentMonthExpenseMinor) + t("，撳下面嘅問題即刻有答案喵。", ". Tap a question below for an instant answer.")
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
                            monthSelector
                            summaryCard
                            metricsGrid
                            if let alertText = alertText {
                                alertCard(alertText)
                            }
                            groupsView
                            threadView
                            disclaimerText
                                .id("aiThreadBottom")
                        }
                        .padding(16)
                    }
                    .onChange(of: chatStore.messages.count) { _, _ in
                        withAnimation {
                            scrollProxy.scrollTo("aiThreadBottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: chatStore.isThinking) { _, _ in
                        withAnimation {
                            scrollProxy.scrollTo("aiThreadBottom", anchor: .bottom)
                        }
                    }
                    }
                    askBar
                }
                // Round13：iPad 內容＋ask bar 一齊封頂置中。
                .readableContentWidth()
            }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showingUnlock) {
                AIPrivacyView()
            }
            .onAppear {
                pinGate.refresh()
                MainActor.assumeIsolated {
                    chatStore.isChatVisible = true
                    chatStore.hasUnreadAnswer = false
                }
            }
            .onDisappear {
                MainActor.assumeIsolated {
                    chatStore.isChatVisible = false
                }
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


    private var monthSelector: some View {
        HStack {
            Button {
                // Round58：夾 -1200（100 年）同 DailyAverageCalculator
                // 同一範圍——再舊嗰陣總額跟 LedgerFormat（±12000）
                // 行、每日平均停喺 -1200，兩邊唔同月。
                aiMonthOffset = max(-1200, aiMonthOffset - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(t("上個月", "Previous month"))
            Spacer()
            Text(monthLabel)
                .font(.headline)
                .foregroundStyle(Theme.text)
            Spacer()
            Button {
                if aiMonthOffset < 0 {
                    aiMonthOffset += 1
                }
            } label: {
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(t("下個月", "Next month"))
            .disabled(aiMonthOffset >= 0)
            .opacity(aiMonthOffset >= 0 ? 0.3 : 1.0)
        }
        .foregroundStyle(Theme.secondaryText)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("✦ " + t("摘要", "Summary"))
                .font(.headline)
                .foregroundStyle(Theme.text)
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
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var metricsGrid: some View {
        // Round13：AX 字級下兩欄金額格太窄會截斷，改單欄疊直。
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 10)]
            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            // Overnight round34：揀舊月份嗰陣標籤跟月份，唔好寫「本月」。
            statCard(title: aiMonthOffset == 0 ? t("本月支出", "Spending this month") : monthLabel + t("支出", " spending"), value: FeatureStore.maskedBalanceText(currentMonthExpenseMinor))
            statCard(title: t("對比上月", "Vs last month"), value: hideBalances ? "****" : (previousMonthExpenseMinor > 0 ? String(format: "%+.1f%%", monthChangePercent) : t("冇紀錄", "No data")))
            statCard(title: t("每日平均", "Daily average"), value: FeatureStore.maskedBalanceText(dailyAverageMinor))
            statCard(title: t("預算使用", "Budget used"), value: hideBalances ? "****" : (aiMonthOffset != 0 ? "—" : (budgetDisplayMinor > 0 ? String(format: "%.0f%%", BudgetCalculator.usedPercent(doubleSpentMinor: currentMonthDoubleExpenseMinor, budgetMinor: budgetDisplayMinor)) : t("未設定", "Not set")))) // Round170：同 hero 一把尺夾 0...Int.max，淨退款唔出負 %、大額唔出 inf%
        }
    }

    private var groupQuestions: [[(zh: String, en: String)]] {
        [
            [(zh: "照現在這樣用，月尾會用多少？", en: "At this pace, how much by month end?"),
             (zh: "預算仲剩幾多？", en: "How much budget is left?"),
             (zh: "訂閱每月幾多？", en: "How much are subscriptions per month?")],
            [(zh: "同上個月比點？", en: "How does it compare to last month?"),
             (zh: "邊度使最多？", en: "Where did I spend the most?"),
             (zh: "邊日使最多？", en: "Which day did I spend the most?")],
            [(zh: "今個月使咗幾多？", en: "How much did I spend this month?"),
             (zh: "邊間商戶使最多？", en: "Which merchant did I spend most on?"),
             (zh: "淨資產幾多？", en: "What are my net assets?")]
        ]
    }

    private var groupsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ForEach(0..<3, id: \.self) { index in
                    Button {
                        aiGroup = index
                    } label: {
                        Text([t("預測", "Forecast"), t("分析", "Analyse"), t("查數", "Look up")][index])
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(aiGroup == index ? Theme.accent : Theme.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(aiGroup == index ? Theme.accent.opacity(0.10) : Theme.card)
                            .overlay(RoundedRectangle(cornerRadius: 13).stroke(aiGroup == index ? Theme.accent : Theme.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                    .buttonStyle(.plain)
                    // A11y Round4：揀緊邊組以前淨係靠顏色。
                    .accessibilityAddTraits(aiGroup == index ? [.isButton, .isSelected] : [.isButton])
                }
            }
            ForEach(groupQuestions[aiGroup], id: \.zh) { question in
                Button {
                    askPreset(question)
                } label: {
                    HStack {
                        Text(t(question.zh, question.en))
                            .font(.subheadline)
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 13)
                    .background(chipQuestion == question.zh ? Theme.accent.opacity(0.18) : Theme.card)
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(chipQuestion == question.zh ? Theme.accent : Theme.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func askPreset(_ question: (zh: String, en: String)) {
        chipQuestion = question.zh
        let answer: String
        if question.zh.hasPrefix("照現在"), aiMonthOffset != 0 {
            // Overnight round45：揀緊舊月份嗰陣 dailyAverage
            // 係嗰個月全月平均，乘返日數只係還原嗰個月總額，
            // 以前照寫「按目前速度推算月尾」，將已完結月份
            // 講成預測。舊月份直接報嗰個月實際總額。
            answer = monthLabel + t("實際支出 ", " actual spending was ") + FeatureStore.maskedBalanceText(currentMonthExpenseMinor) + t("，嗰個月已經完結，唔使推算。想睇今個月推算，撳返去今個月再問。", ". That month is already over, so there is nothing to project. Switch back to this month for a projection.")
        } else if question.zh.hasPrefix("照現在") {
            // Overnight round25：dailyAverage 可以飽和到
            // Int.max（損壞備份大額交易），直接乘日數
            // overflow crash。經 saturatingInt 夾返。
            let projected = FeatureStore.saturatingInt(
                fromDouble: Double(dailyAverageMinor)
                    * Double(daysInSelectedMonth))
            answer = t("按目前速度推算，月尾大約會用到 ", "At the current pace, month-end spending will be about ") + FeatureStore.maskedBalanceText(projected) + t("。呢個係用已記錄消費按日平均直線推出嘅粗略估計。", ". This is a rough straight-line projection from recorded spending.")
        } else {
            answer = LocalAIAnswer.answer(question: question.zh, transactions: ledgerTransactions)
        }
        // v4.1.11：解鎖咗 Gemini，預設／跟進選項都經 Gemini 答（本機答案做底）；
        // 未解鎖照舊本機即答。
        if pinGate.unlocked {
            MainActor.assumeIsolated {
                chatStore.ask(question: t(question.zh, question.en), transactions: ledgerTransactions, languageCode: appLanguage, geminiUnlocked: true, localOverride: answer, forceLedger: true)
            }
        } else {
            MainActor.assumeIsolated {
                chatStore.appendLocal(question: t(question.zh, question.en), answer: answer)
            }
        }
    }

    private var threadView: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(chatStore.messages) { message in
                HStack(alignment: .top) {
                    if message.isUser { Spacer(minLength: 40) }
                    VStack(alignment: message.isUser ? .trailing : .leading, spacing: 3) {
                        // Round236：AI 回覆行 markdown（表格/code/粗體），用戶原文照純文字
                        Group {
                            if message.isUser {
                                Text(message.text)
                            } else {
                                AIMarkdownText(text: message.text,
                                               font: .subheadline,
                                               tableFont: .caption)
                            }
                        }
                            .font(.subheadline)
                            .foregroundStyle(message.isUser ? Color.white : Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .background(message.isUser ? Color(red: 13.0 / 255.0, green: 58.0 / 255.0, blue: 92.0 / 255.0) : Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        if !message.isUser, let source = message.source {
                            Text(source.label(languageCode: appLanguage))
                                .font(.caption2)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    if !message.isUser { Spacer(minLength: 24) }
                }
            }
            if chatStore.isThinking {
                HStack(spacing: 12) {
                    ProgressView(t("諗緊…", "Thinking…"))
                        .foregroundStyle(Theme.secondaryText)
                    Button(t("取消", "Cancel")) {
                        MainActor.assumeIsolated {
                            chatStore.cancelAsk()
                        }
                    }
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                }
            } else if chatStore.messages.count > 1 {
                followUpsView
            }
        }
    }

    private var followUpsView: some View {
        let followUps: [(zh: String, en: String)] = [
            (zh: "邊度使最多？", en: "Where did I spend the most?"),
            (zh: "同上個月比點？", en: "How does it compare to last month?"),
            (zh: "預算仲剩幾多？", en: "How much budget is left?")
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(followUps, id: \.zh) { question in
                Button {
                    askPreset(question)
                } label: {
                    Text(t(question.zh, question.en))
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var disclaimerText: some View {
        Text(t("AI 可能會出錯，回應僅供參考，請自行核實。僅供參考，並非財務或投資建議。", "AI can make mistakes. Answers are for reference only — please verify. Not financial or investment advice."))
            .font(.caption2)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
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
            // Round58：揀舊月份標題跟月份（round34 修咗 statCard，
            // hero／分類卡／商戶卡漏咗，舊月數據寫「本月／今個月」）。
            Text(aiMonthOffset == 0 ? t("本月支出", "Spending this month") : monthLabel + t("支出", " spending"))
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
        if previousMonthExpenseMinor > 0 && !hideBalances {
            let sign = monthChangePercent >= 0 ? "+" : ""
            parts.append(t("比上個月 ", "vs last month ") + sign + String(format: "%.1f%%", monthChangePercent) + t("（上個月 ", " (last month ") + FeatureStore.maskedBalanceText(previousMonthExpenseMinor) + "）")
        } else {
            parts.append(t("上個月支出 ", "Last month ") + FeatureStore.maskedBalanceText(previousMonthExpenseMinor))
        }
        if budgetDisplayMinor > 0 {
            if hideBalances {
                parts.append(t("預算 ", "Budget ") + FeatureStore.maskedBalanceText(budgetDisplayMinor))
            } else {
                // Round154 fuzz：淨退款月 usedPercent 以前出
                // 負數、有限大額除細預算溢出 inf 出「inf%」；
                // 夾 0...Int.max（同分類預算 percent 一把尺）。
                // Round170：抽去 BudgetCalculator.usedPercent，
                // stat card 同 hero 共用，唔好一邊夾一邊漏。
                let usedPercent = BudgetCalculator.usedPercent(
                    doubleSpentMinor: currentMonthDoubleExpenseMinor,
                    budgetMinor: budgetDisplayMinor)
                parts.append(t("預算 ", "Budget ") + FeatureStore.maskedBalanceText(budgetDisplayMinor) + String(format: t("・用咗 %.0f%%", " · %.0f%% used"), usedPercent))
            }
        }
        return parts.joined(separator: " · ")
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            statCard(title: t("每日平均", "Daily average"), value: FeatureStore.maskedBalanceText(dailyAverageMinor))
            statCard(title: t("預算仲剩", "Budget left"), value: budgetDisplayMinor > 0 ? FeatureStore.maskedBalanceText(max(FeatureStore.saturatingInt(fromDouble: Double(budgetDisplayMinor) - currentMonthDoubleExpenseMinor), 0)) : t("未設定", "Not set"))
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
                // Round78 fuzz6：分類全零（相抵／零金額）唔係
                // 未有支出（round67 修咗統計卡同觀察句，漏咗
                // AI 分類卡同商戶卡）。
                Text(currentMonthConfirmed.contains(where: {
                        $0.direction == .expense
                    })
                    ? t("呢個月支出相抵或零金額，分類總額係 0。", "Spending this month nets to zero by category.")
                    : (aiMonthOffset == 0
                        ? t("今個月未有支出，分類佔比 0%。", "No spending this month yet — category share 0%.")
                        : monthLabel + t("未有支出，分類佔比 0%。", " had no spending — category share 0%.")))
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
        let grandDouble = LedgerStats.doubleTotal(
            currentMonthConfirmed, direction: .expense)
        let share = grandDouble > 0
            ? item.effectiveDoubleTotal / grandDouble : 0
        // Round13：以前分類名固定 64pt 闊，英文長名（Entertainment／
        // Subscription）預設字級已經截斷，AX 更嚴重，進度條亦俾
        // 右邊金額擠到得返一截。改兩行：名＋%・金額一行，條全闊一行。
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(item.category.localizedLabel)
                    .font(.caption)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text((hideBalances ? "****" : String(format: "%.0f%%", min(max(share, 0), 1) * 100.0)) + " · " + FeatureStore.maskedBalanceText(item.total))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.cardLight)
                    Capsule()
                        .fill(Theme.categoryColor(item.category))
                        .frame(width: hideBalances ? 0 : geometry.size.width * min(max(share, 0), 1))
                }
            }
            .frame(height: 6)
        }
        .frame(minHeight: 24)
    }

    private var merchantCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(aiMonthOffset == 0 ? t("使最多商戶 Top 3", "Top 3 merchants") : monthLabel + t("使最多商戶 Top 3", " top merchants"))
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(Theme.secondaryText)
            if topMerchants.isEmpty {
                // Round78 fuzz6：商戶全零／淨退款俾排名擋走
                // 唔係未有商戶支出，總額亦唔一定係 0。
                Text(currentMonthConfirmed.contains(where: {
                        $0.direction == .expense
                    })
                    ? t("呢個月商戶支出相抵或零金額，排唔到名，總額 ", "Merchant spending nets to zero this month, total ")
                        + FeatureStore.maskedBalanceText(currentMonthExpenseMinor) + "。"
                    : (aiMonthOffset == 0
                        ? t("今個月未有商戶支出，總額 ", "No merchant spending this month, total ")
                        : monthLabel + t("未有商戶支出，總額 ", " had no merchant spending, total "))
                        + FeatureStore.maskedBalanceText(0) + "。")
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
                            .minimumScaleFactor(0.7)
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
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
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

    private var askBar: some View {
        HStack(spacing: 10) {
            TextField(t("問問 Meowneys AI…", "Ask Meowneys AI…"), text: $askText)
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
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(Color.white)
                    .frame(width: 46, height: 46)
                    .background(Theme.accent.opacity(0.35))
                    .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("傳送問題", "Send question"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.background)
    }

    private func submitAsk() {
        let question = askText.trimmingCharacters(in: .whitespacesAndNewlines)
        if question.isEmpty {
            return
        }
        if pinGate.unlocked {
            askText = ""
            MainActor.assumeIsolated {
                chatStore.ask(question: question, transactions: ledgerTransactions, languageCode: appLanguage, geminiUnlocked: true)
            }
        } else if LocalAIAnswer.isLedgerQuestion(question: question) {
            // 未解鎖：記帳問題本機即答，免費。
            askText = ""
            let answer = LocalAIAnswer.answer(question: question, transactions: ledgerTransactions)
            MainActor.assumeIsolated {
                chatStore.appendLocal(question: question, answer: answer)
            }
        } else {
            showingUnlock = true
        }
    }
}


// MARK: - 戶口

struct AccountsView: View {
    /// v4.1.127：設定以 sheet 開嗰陣出凍結頂欄＋右上「完成」；
    /// 做 tab 嗰陣維持隱藏 nav bar＋MeowneyHeader。
    var showsCloseButton = false

    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var customAccounts: [String] = []
    @State private var newAccountName = ""
    @State private var showingAddAccount = false
    @State private var addAccountError: String? = nil
    @State private var showingOpeningBalances = false
    @State private var selectedAccount: AccountBalance? = nil
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("currentLedger") private var currentLedger = "個人"

    // v4.1.6：戶口結餘只計當前帳本（同 FeatureStore.currentLedger 共用 "currentLedger" key）。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    /// Area A audit：隱藏清單顯示前正規化（去空白／身份
    /// 去重，唔好出空白行／重複 id 行）；恢復嗰陣清走同一
    /// 身份所有別名寫法（見下面恢復掣）。
    private var hiddenAccountNames: [String] {
        AccountBalanceCalculator.normalizedHiddenAccounts(
            FeatureStore.hiddenAccounts)
    }

    private struct AccountBalance: Identifiable {
        var name: String
        var balance: Int
        // Round158 fuzz：未飽和結餘跟埋入嚟，總數 totals()
        // 先跟真額加，唔好 mapping 嗰陣跌返飽和 Int。
        var doubleBalance: Double? = nil
        var id: String { name }
    }

    private var balances: [AccountBalance] {
        // Round10：共用 AccountBalanceCalculator（同 LocalAI／AI 摘要一致）：
        // 期初結餘有但未有交易嘅戶口都出現、別名合併、未指定目的地
        // 轉賬照扣來源。preset＋自訂戶口就算零結餘都列出。
        let calculated = AccountBalanceCalculator.balances(
            transactions: ledgerTransactions,
            knownAccounts: AccountBalanceCalculator.presetAccounts + customAccounts
        ).map { AccountBalance(name: $0.name, balance: $0.balanceMinor, doubleBalance: $0.doubleBalanceMinor) }
        if hideBalances {
            // Round10：隱藏結餘嗰陣唔可以按結餘排序——次序本身就洩露邊個戶口多錢。
            let presetOrder = AccountBalanceCalculator.presetAccounts
            return calculated.sorted {
                let left = presetOrder.firstIndex(of: $0.name) ?? Int.max
                let right = presetOrder.firstIndex(of: $1.name) ?? Int.max
                if left != right { return left < right }
                return $0.name < $1.name
            }
        }
        return calculated
    }

    // Round14：balances 係 O(N) 全表掃，body 入面只計一次再傳落去。
    // 以前 netAssets（用兩次）／totalAssets／totalLiabilities／
    // ForEach／sheet 各自再計一次 balances，一次 body 求值掃全表
    // 六次，5000 筆嗰陣戶口頁明顯窒。
    var body: some View {
        let currentBalances = balances
        // Overnight round10：飽和加總（同 LocalAI 一致），
        // 損壞備份嘅 Int 極端結餘唔好令戶口頁 overflow crash。
        let totals = AccountBalanceCalculator.totals(
            balances: currentBalances.map {
                AccountBalanceCalculator.Balance(
                    name: $0.name, balanceMinor: $0.balance,
                    doubleBalanceMinor: $0.doubleBalance)
            })
        let netAssets = totals.netMinor
        let totalAssets = totals.assetsMinor
        let totalLiabilities = totals.liabilitiesMinor
        return NavigationStack {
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
                                    .minimumScaleFactor(0.7)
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
                                .foregroundStyle(hideBalances ? Theme.text : (netAssets >= 0 ? Theme.income : Theme.expense))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(AppLanguage.text("資產", "Assets", code: appLanguage))
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                    Text(FeatureStore.maskedBalanceText(totalAssets))
                                        .foregroundStyle(Theme.income)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(AppLanguage.text("負債", "Liabilities", code: appLanguage))
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                    Text(FeatureStore.maskedBalanceText(totalLiabilities))
                                        .foregroundStyle(Theme.expense)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(Theme.heroGradient)

                    Section(AppLanguage.text("戶口", "Accounts", code: appLanguage)) {
                        ForEach(currentBalances) { account in
                            HStack(spacing: 12) {
                                Image(systemName: "wallet.pass.fill")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 32, height: 32)
                                    .background(Theme.accent.opacity(0.16))
                                    .clipShape(Circle())
                                Text(DisplayNames.localized(account.name))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .minimumScaleFactor(0.8)
                                if account.balance < 0 && !hideBalances {
                                    Text(AppLanguage.text("欠款", "Owed", code: appLanguage))
                                        .font(.caption2)
                                        .fontWeight(.bold)
                                        // A11y Round4：expense on expense 0.14 tint 得約 4.46:1。
                                        .foregroundStyle(Theme.expenseLight)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Theme.expense.opacity(0.14))
                                        .clipShape(Capsule())
                                        .lineLimit(1)
                                        .fixedSize() // Round124：375pt 欠款 badge 唔好俾長戶口名擠到換行
                                }
                                Spacer()
                                Text(FeatureStore.maskedBalanceText(account.balance))
                                    .font(.headline)
                                    .foregroundStyle(hideBalances ? Theme.text : (account.balance >= 0 ? Theme.income : Theme.expense))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .layoutPriority(1) // Round124：結餘優先，戶口名先截斷
                                Image(systemName: "chevron.right")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { selectedAccount = account }
                            // Round16：onTapGesture 戶口行 VoiceOver 以前唔知撳得。
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint(AppLanguage.text("撳入去睇戶口交易同設定期初結餘", "Shows account transactions and opening balance settings", code: appLanguage))
                            .listRowBackground(Theme.card)
                        }
                    }

                    // Round19：首次使用全部戶口 $0、淨值 $0，冇提示
                    // 要設定期初結餘先有意義。
                    if ledgerTransactions.isEmpty && FeatureStore.openingBalances.isEmpty {
                        Section {
                            Text(AppLanguage.text("未有交易，戶口結餘暫時全部係 $0。撳下面「期初結餘」填返而家各戶口實際有幾多，之後入帳就會自動加減；唔用嘅預設戶口唔使理。",
                                                  "No transactions yet, so every balance is $0. Tap \"Opening balances\" below to enter what each account actually holds now — logging will then adjust them automatically. Preset accounts you don't use can be ignored.",
                                                  code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .listRowBackground(Theme.card)
                    }

                    if !hiddenAccountNames.isEmpty {
                        Section(AppLanguage.text("已隱藏戶口", "Hidden accounts", code: appLanguage)) {
                            ForEach(hiddenAccountNames, id: \.self) { name in
                                HStack { Text(DisplayNames.localized(name))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                        .minimumScaleFactor(0.8) // Round124：長名截斷，恢復掣唔好俾擠走
                                    Spacer()
                                    Button(AppLanguage.text("恢復", "Restore", code: appLanguage)) {
                                        // Round123 fuzz：順手清走實質空白項，
                                        // 唔好永遠留喺存檔（顯示已正規化遮住，
                                        // 但匯出／合併要逐次再清洗）。
                                        FeatureStore.hiddenAccounts = FeatureStore.hiddenAccounts.filter {
                                            !AccountBalanceCalculator.isBlankAccountName($0)
                                                && !AccountBalanceCalculator.matchesAccount($0, name)
                                        }
                                        // v4.1.195：恢復卡戶口要即刻重排還款提醒，
                                        // 唔好等下次開 app／入帳先有提醒。
                                        NotificationHelper.refreshCardReminders()
                                        customAccounts = UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
                                    } }
                            }
                        }.listRowBackground(Theme.card)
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
                        Text(AppLanguage.text("結餘 = 期初結餘 + 已確認交易（收入加、支出減；轉賬會由來源戶口轉去目的戶口，來源減、目的加；未指定目的地嘅轉賬當轉出至外部，來源照減），外幣交易已按匯率換算做顯示貨幣，唔係銀行即時結餘。信用卡支出會顯示為負數，代表欠款。未來日期嘅已確認交易到嗰日先計入現時結餘。隱藏咗嘅戶口唔入上面清單同淨資產合計（交易照入統計，恢復即刻計返）；設咗結餘重置嘅戶口，結餘只計今個周期嘅交易加期初結餘，舊交易保留唔刪。", "Balance = opening balance + confirmed transactions (income adds, expenses subtract; a transfer moves money from the source account to the destination account — source subtracts, destination adds; a transfer with no destination is treated as leaving your tracked accounts, so the source still subtracts). Foreign-currency transactions are converted to your display currency at the exchange rate. This is not your bank's live balance. Credit-card spending shows as negative, meaning money owed. Future-dated confirmed transactions only count towards the current balance once their date arrives. Hidden accounts are excluded from the list above and from net assets (their transactions still count in stats, and restoring an account counts it again at once); for an account with balance reset, the balance counts only the current period's transactions plus the opening balance, and older transactions are kept.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                // Round13：iPad 戶口列表封頂置中。
                .readableContentWidth()
            }
            // 標題由 MeowneyHeader 出，頂欄只放「完成」，唔好雙標題。
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(showsCloseButton ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if showsCloseButton {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(AppLanguage.text("完成", "Done", code: appLanguage)) {
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: $showingAddAccount) {
                NavigationStack {
                    Form {
                        Section(AppLanguage.text("新增戶口", "Add account", code: appLanguage)) {
                            TextField(AppLanguage.text("戶口名稱，例如 渣打銀行", "Account name, e.g. Standard Chartered", code: appLanguage), text: $newAccountName)
                                .onChange(of: newAccountName) { _, _ in addAccountError = nil }
                            if let addAccountError {
                                Text(addAccountError)
                                    .font(.caption)
                                    .foregroundStyle(Theme.expense)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Button(AppLanguage.text("新增", "Add", code: appLanguage)) {
                                submitAddAccount()
                            }
                            .disabled(newAccountName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .listRowBackground(Theme.card)
                    }
                    .scrollContentBackground(.hidden)
                    .background(Theme.background)
                    .navigationTitle(AppLanguage.text("新增戶口", "Add account", code: appLanguage))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                                addAccountError = nil
                                showingAddAccount = false
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(AppLanguage.text("新增", "Add", code: appLanguage)) {
                                submitAddAccount()
                            }.font(.headline)
                            .disabled(newAccountName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
            }
            .sheet(item: $selectedAccount) { account in
                AccountDetailSheet(accountName: account.name, balance: account.balance,
                                   transactions: ledgerTransactions.filter {
                                       // ContinuousRound8：大小寫變體戶口
                                       // 交易都要入詳情，唔好結餘包咗、
                                       // 詳情列表又冇嗰啲交易。
                                       // Overnight round10：收入／支出
                                       // 只認來源，目的地舊值唔好令筆
                                       // 交易出現喺冇計佢結餘嘅戶口。
                                       AccountBalanceCalculator
                                           .belongsToAccount(
                                               $0, account: account.name)
                                   })
                    .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
            }
            .sheet(isPresented: $showingOpeningBalances) {
                OpeningBalancesSheet(accountNames: currentBalances.map { $0.name })
                    .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
            }
            .onAppear {
                customAccounts = UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
            }
        }
    }

    /// Overnight round7：重複／preset 戶口唔好靜默關 sheet
    /// 扮加咗；留喺度講明邊個戶口已經存在。
    private func submitAddAccount() {
        switch SheetSavePolicy.accountAddOutcome(
            rawName: newAccountName,
            customAccounts: customAccounts,
            hiddenAccounts: FeatureStore.hiddenAccounts) {
        case .empty:
            return
        case .hiddenDuplicate(let name):
            // Round123 fuzz：打名新增隱藏咗嘅戶口即係想用返——
            // 恢復顯示（清走同一身份所有別名寫法），自訂戶口
            // 未入清單就補入，唔好報「已經存在」又唔見戶口。
            FeatureStore.hiddenAccounts = FeatureStore.hiddenAccounts
                .filter {
                    !AccountBalanceCalculator.isBlankAccountName($0)
                        && !AccountBalanceCalculator
                            .matchesAccount($0, name)
                }
            if !AccountBalanceCalculator.presetAccounts.contains(name),
               !customAccounts.contains(where: {
                   AccountBalanceCalculator.matchesAccount($0, name)
               }) {
                customAccounts.append(name)
                UserDefaults.standard.set(customAccounts,
                                          forKey: "customAccounts")
            }
            // v4.1.195：經新增戶口恢復隱藏卡，同恢復掣一樣
            // 即刻重排還款提醒。
            NotificationHelper.refreshCardReminders()
            newAccountName = ""
            addAccountError = nil
            showingAddAccount = false
        case .presetDuplicate(let name), .customDuplicate(let name):
            addAccountError = AppLanguage.text(
                "「\(DisplayNames.localized(name))」已經存在，唔使再加。",
                "\"\(DisplayNames.localized(name))\" already exists — no need to add it again.",
                code: appLanguage)
        case .added(let name):
            customAccounts.append(name)
            UserDefaults.standard.set(customAccounts, forKey: "customAccounts")
            newAccountName = ""
            addAccountError = nil
            showingAddAccount = false
        }
    }
}


// 戶口詳情：自訂／匯入戶口撳入去睇交易＋改期初結餘。
struct AccountDetailSheet: View { // reset+hide
    var accountName: String
    var balance: Int
    var transactions: [LedgerTransaction]
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var openingText = ""
    @State private var openingSaveError = false
    @State private var resetSchedule: String
    init(accountName: String, balance: Int, transactions: [LedgerTransaction]) { self.accountName=accountName; self.balance=balance; self.transactions=transactions; _resetSchedule=State(initialValue: AccountBalanceCalculator.resetSchedule(forAccount: accountName, in: FeatureStore.accountResetSchedules) ?? "none") }

    /// Overnight round7：期初結餘唔合法唔好靜默關 sheet；
    /// 舊值保留，留喺度出錯誤。
    /// 重置周期寫入（按身份清別名 key 再寫正規名——以前
    /// exact key 操作，存檔 key 係別名寫法嗰陣揀「唔重置」
    /// 都清唔走，結餘照舊重置）。
    private func saveResetSchedule() {
        FeatureStore.accountResetSchedules = AccountBalanceCalculator
            .updatedResetSchedules(FeatureStore.accountResetSchedules,
                                   account: accountName,
                                   schedule: resetSchedule)
    }

    private func saveOpeningBalance() {
        // Round123 fuzz：重置周期先儲存——以前期初結餘打錯
        // 就成批唔儲，用戶淨係改咗重置周期都被擋，改完
        // 以為儲咗其實冇。期初唔合法照留喺度出錯誤。
        saveResetSchedule()
        guard let minor = OpeningBalanceParser.parseMinor(openingText) else {
            openingSaveError = true
            return
        }
        FeatureStore.openingBalances = AccountBalanceCalculator
            .updatedOpeningBalances(FeatureStore.openingBalances,
                                    account: accountName, minor: minor)
        openingSaveError = false
        dismiss()
    }

    /// Round10：呢個戶口角度嘅有號金額（轉入加、轉出／支出減、收入加），
    /// 以前全部顯示正數，轉出同轉入分唔到。Overnight round10
    /// 抽去 AccountBalanceCalculator 同結餘算法共用，收入／
    /// 支出唔再俾目的地舊值誤認做呢個戶口嘅金額。
    private func signedMinor(for transaction: LedgerTransaction) -> Int {
        AccountBalanceCalculator.signedMinor(
            for: transaction, account: accountName)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(AppLanguage.text("結餘", "Balance", code: appLanguage))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Text(FeatureStore.maskedBalanceText(balance))
                            .font(.headline)
                            .foregroundStyle(hideBalances ? Theme.text : (balance >= 0 ? Theme.income : Theme.expense))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7) // Round124：大結餘縮放唔換行
                    }
                    HStack {
                        Text(AppLanguage.text("期初結餘（HKD）", "Opening balance (HKD)", code: appLanguage))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        TextField("0.00", text: $openingText)
                            .keyboardType(.numbersAndPunctuation)
                            .accessibilityLabel(AppLanguage.text("\(DisplayNames.localized(accountName)) 期初結餘（港幣）", "\(DisplayNames.localized(accountName)) opening balance (HKD)", code: appLanguage))
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 150)
                            .onChange(of: openingText) { _, _ in openingSaveError = false }
                    }
                    if openingSaveError {
                        Text(AppLanguage.text("期初結餘唔啱，未儲存。請填數字（欠款填負數）。",
                                              "Invalid opening balance — not saved. Enter a number (negative for money owed).",
                                              code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Picker(AppLanguage.text("結餘重置", "Balance reset", code: appLanguage), selection: $resetSchedule) {
                        Text(AppLanguage.text("唔重置", "Never", code: appLanguage)).tag("none")
                        Text(AppLanguage.text("每日", "Daily", code: appLanguage)).tag("daily")
                        Text(AppLanguage.text("每月", "Monthly", code: appLanguage)).tag("monthly")
                        Text(AppLanguage.text("每年", "Yearly", code: appLanguage)).tag("yearly")
                    }
                    Text(AppLanguage.text("重置後結餘由周期開始計（加期初結餘），舊交易保留唔刪。", "After reset, balance counts from period start plus opening balance. Old transactions are kept.", code: appLanguage))
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                    Button(AppLanguage.text("隱藏呢個戶口", "Hide this account", code: appLanguage), role: .destructive) {
                        // Round123 fuzz：隱藏前先儲存重置周期
                        // 改動——以前改咗 picker 直接撳隱藏，
                        // 周期改動靜靜雞唔見，恢復返先發現。
                        // Round142 fuzz：期初結餘改動同理——
                        // 以前改咗期初直接撳隱藏，期初改動
                        // 靜靜雞唔見；唔合法就留喺度出錯誤，
                        // 唔好隱藏完先發現冇儲到。
                        guard let minor = OpeningBalanceParser
                            .parseMinor(openingText) else {
                            openingSaveError = true
                            return
                        }
                        saveResetSchedule()
                        FeatureStore.openingBalances =
                            AccountBalanceCalculator
                                .updatedOpeningBalances(
                                    FeatureStore.openingBalances,
                                    account: accountName,
                                    minor: minor)
                        openingSaveError = false
                        // 按身份去重，唔好同別名寫法重複入清單。
                        FeatureStore.hiddenAccounts = AccountBalanceCalculator
                            .normalizedHiddenAccounts(
                                FeatureStore.hiddenAccounts + [accountName])
                        // v4.1.195：隱藏卡戶口即刻清走已排還款
                        // 提醒，唔好隱藏完仲彈還款通知。
                        NotificationHelper.refreshCardReminders()
                        dismiss()
                    }
                    Button(AppLanguage.text("儲存期初結餘", "Save opening balance", code: appLanguage)) {
                        saveOpeningBalance()
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
                }
                .listRowBackground(Theme.card)
                Section(AppLanguage.text("交易", "Transactions", code: appLanguage)) {
                    if transactions.isEmpty {
                        Text(AppLanguage.text("未有交易。", "No transactions yet.", code: appLanguage))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(transactions) { transaction in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(FeatureStore.maskedText(transaction.merchant)) // Round131
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Text(LedgerFormat.dateTimeText(transaction.createdAt))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            Spacer()
                            Text(FeatureStore.maskedBalanceText(signedMinor(for: transaction)))
                                .foregroundStyle(hideBalances ? Theme.text : (signedMinor(for: transaction) >= 0 ? Theme.income : Theme.expense))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            // Overnight round7：英文模式標題唔好出原始中文戶口名
            // （自訂戶口名 DisplayNames 會原樣保留）。
            .navigationTitle(DisplayNames.localized(accountName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLanguage.text("儲存", "Save", code: appLanguage)) {
                        saveOpeningBalance()
                    }.font(.headline)
                }
            }
            .onAppear {
                let opening = AccountBalanceCalculator.openingMinor(forAccount: accountName)
                openingText = String(format: "%.2f", Double(opening) / 100.0)
            }
        }
    }
}

// v4.1.9：期初結餘收埋喺 sheet，一次過儲存全部戶口。
struct OpeningBalancesSheet: View {
    var accountNames: [String]
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var texts: [String: String] = [:]
    @State private var invalidNames: [String] = []

    /// Overnight round7：有戶口輸入唔合法就成批唔儲存、唔關
    /// sheet，講明邊啲戶口要改；以前合法嘅照儲、唔合法靜默保留
    /// 舊值，用戶以為全部儲咗。
    private func saveAll() {
        let invalid = SheetSavePolicy.invalidOpeningBalanceNames(
            accountNames: accountNames, texts: texts)
        guard invalid.isEmpty else {
            invalidNames = invalid
            return
        }
        var balances = FeatureStore.openingBalances
        for name in accountNames {
            if let minor = OpeningBalanceParser.parseMinor(texts[name] ?? "") {
                balances = AccountBalanceCalculator
                    .updatedOpeningBalances(balances, account: name, minor: minor)
            }
        }
        FeatureStore.openingBalances = balances
        invalidNames = []
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLanguage.text("戶口期初結餘", "Opening balances", code: appLanguage)) {
                    ForEach(accountNames, id: \.self) { name in
                        HStack {
                            Text(DisplayNames.localized(name))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .minimumScaleFactor(0.8) // Round124：長戶口名唔好擠走金額欄
                            Spacer()
                            TextField("0.00", text: binding(for: name))
                                .keyboardType(.numbersAndPunctuation)
                                .accessibilityLabel(AppLanguage.text("\(DisplayNames.localized(name)) 期初結餘（港幣）", "\(DisplayNames.localized(name)) opening balance (HKD)", code: appLanguage))
                                .multilineTextAlignment(.trailing)
                                .frame(minWidth: 90, maxWidth: 150)
                        }
                        .listRowBackground(Theme.card)
                    }
                    if !invalidNames.isEmpty {
                        Text(AppLanguage.text(
                            "以下戶口金額唔啱，未儲存：\(invalidNames.map { DisplayNames.localized($0) }.joined(separator: "、"))。改啱再撳儲存。",
                            "Invalid amount for: \(invalidNames.map { DisplayNames.localized($0) }.joined(separator: ", ")). Nothing was saved — fix and save again.",
                            code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                            .fixedSize(horizontal: false, vertical: true)
                            .listRowBackground(Color.clear)
                    }
                    Text(AppLanguage.text("入返每個戶口開始記帳嗰陣嘅真實結餘（港幣 HKD，信用卡欠款入負數），淨資產先準。", "Enter each account's real balance when you started tracking (in HKD; enter credit-card money owed as a negative number), so net assets are accurate.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Color.clear)
                }
                Section {
                    Button(AppLanguage.text("一次過儲存", "Save all", code: appLanguage)) {
                        saveAll()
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLanguage.text("儲存", "Save", code: appLanguage)) {
                        saveAll()
                    }.font(.headline)
                }
            }
            .onAppear {
                for name in accountNames {
                    let opening = AccountBalanceCalculator.openingMinor(forAccount: name)
                    texts[name] = String(format: "%.2f", Double(opening) / 100.0)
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
    @State private var saveError = false

    var body: some View {
        HStack {
            // Overnight round3：英文模式唔好出原始中文戶口名
            // （以前得 accessibilityLabel 有本地化）。
            Text(DisplayNames.localized(accountName))
                .foregroundStyle(Theme.text)
            Spacer()
            TextField("0.00", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .accessibilityLabel(AppLanguage.text("\(DisplayNames.localized(accountName)) 期初結餘（港幣）", "\(DisplayNames.localized(accountName)) opening balance (HKD)", code: appLanguage))
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
                .onChange(of: text) { _, _ in
                    saved = false
                    saveError = false
                }
            Button(AppLanguage.text(saveError ? "唔啱" : (saved ? "已存" : "儲存"),
                                    saveError ? "Invalid" : (saved ? "Saved" : "Save"),
                                    code: appLanguage)) {
                // Overnight round7：唔合法要出聲，唔好撳完冇反應。
                if let minor = OpeningBalanceParser.parseMinor(text) {
                    FeatureStore.openingBalances = AccountBalanceCalculator
                        .updatedOpeningBalances(FeatureStore.openingBalances,
                                                account: accountName, minor: minor)
                    saved = true
                    saveError = false
                } else {
                    saved = false
                    saveError = true
                }
            }
            .foregroundStyle(saveError ? Theme.expense : Theme.accent)
            .accessibilityLabel(AppLanguage.text(
                "儲存\(DisplayNames.localized(accountName))期初結餘\(saveError ? "，金額唔啱" : "")",
                "Save \(DisplayNames.localized(accountName)) opening balance\(saveError ? ", invalid amount" : "")",
                code: appLanguage))
        }
        .onAppear {
            let value = AccountBalanceCalculator.openingMinor(forAccount: accountName)
            text = String(format: "%.2f", Double(value) / 100.0)
        }
    }
}

// v4.1.10 build retrigger (runner infra failure on run 189)
