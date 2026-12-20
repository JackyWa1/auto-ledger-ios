import SwiftUI
import SwiftData

// MARK: - 日曆

/// PerfRound4：每日支出總額一遍過計好（day-of-month → 顯示貨幣 minor）。
/// 以前日曆每格（31 格）各自掃一次全部交易＋逐筆 Calendar.component，
/// 預算趨勢圖更係每條 bar 掃一次、再計 maxDailyExpense 又掃 31 次，
/// 即係約 1000×N（5000 筆 ≈ 500 萬次迭代）先畫到一版，body 每次
/// 重算（例如拖動／開關）再嚟一次。而家一遍 O(N)，格仔／bar 查表。
/// 語意同舊 expenseTotal(onDay:)／dailyExpenseTotal(onDay:) 完全一樣：
/// 只睇 day-of-month（月份篩選由 caller 傳入嗰批交易負責）、
/// 只計 direction == .expense、金額經 convertedMinor 換算。
/// Round7 統計審核：同 LedgerStats.total 一致，待確認／垃圾桶
/// 喺呢度都排除，唔靠 caller 預先過濾——caller 傳錯成個 fetch
/// 結果嗰陣，日曆每日總額唔可以同月總額對唔上。

/// Overnight round11：日曆格幾何抽純函數。以前 firstWeekdayOffset
/// 用傳入嗰日嘅 weekday，唔係月頭——caller 而家傳月頭所以冇事，
/// 但傳月中任何一日成個 grid 就會錯位，日期同星期欄對唔上。
/// 而家一律由月頭計，傳邊日入嚟都同一格。
enum CalendarGrid {
    static func daysInMonth(month: Date,
                            calendar: Calendar = .current) -> Int {
        calendar.range(of: .day, in: .month, for: month)?.count ?? 30
    }

    /// 星期一做第一欄，月頭之前要留幾多空格（0...6）。
    static func firstWeekdayOffset(month: Date,
                                   calendar: Calendar = .current) -> Int {
        let components = calendar.dateComponents([.year, .month], from: month)
        let first = calendar.date(from: components) ?? month
        let weekday = calendar.component(.weekday, from: first)
        return (weekday + 5) % 7
    }

    static func date(day: Int, month: Date,
                     calendar: Calendar = .current) -> Date {
        let components = calendar.dateComponents([.year, .month], from: month)
        let first = calendar.date(from: components) ?? month
        // Overnight round61 fuzz3：day 越界以前靜靜雞跳去
        // 上／下個月（day 0 = 上月尾、day 32 = 下月頭），
        // 日曆格撳落去跳咗去第二個月嘅每日列表，同格仔
        // 顯示嘅月份對唔上。夾返入本月 1...月尾。
        let clampedDay = max(1, min(
            daysInMonth(month: month, calendar: calendar), day))
        return calendar.date(
            byAdding: .day, value: clampedDay - 1, to: first) ?? first
    }
}

enum DailyExpenseTotals {
    static func totalsByDay(
        transactions: [LedgerTransaction],
        month: Date? = nil,
        calendar: Calendar = .current
    ) -> [Int: Int] {
        // Round146 fuzz：Double 累計、最後先飽和（同 round78
        // 統計／round142 預算拆分一把尺）——飽和 Int 逐筆加
        // 係次序依賴，大量封頂額加一筆同額退款，退款排尾
        // 每日格少成筆 cap、排頭就飽和，格仔加埋同月總額
        // 對唔上。
        var doubleTotals: [Int: Double] = [:]
        // Round7：同月總額同一集合（已確認、非垃圾桶），唔靠 caller 預先過濾。
        // Overnight round11：月份都唔靠 caller——key 只係 day-of-month，
        // caller 傳錯成個 fetch 結果嗰陣，上個月同日支出會疊入今個月格仔，
        // 逐格加埋同月總額對唔上。俾咗 month 就喺度擋走其他月份。
        for transaction in transactions
        where transaction.direction == .expense
            && transaction.status == .confirmed
            && !transaction.isTrashed
            && (month == nil
                || calendar.isDate(transaction.createdAt,
                                   equalTo: month!, toGranularity: .month)) {
            let day = calendar.component(.day, from: transaction.createdAt)
            doubleTotals[day, default: 0] += Double(
                FeatureStore.convertedMinor(for: transaction))
            // 唔逐筆夾 Int.max 量級（夾完先嚟退款又係次序
            // 依賴，同 LedgerStats.doubleTotal 一把尺）。
        }
        return doubleTotals.mapValues {
            FeatureStore.saturatingInt(fromDouble: $0)
        }
    }
}

struct CalendarMonthView: View {
    var month: Date
    var transactions: [LedgerTransaction]
    var onSelectDay: ((Date) -> Void)? = nil
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("appLanguage") private var appLanguage = "system"
    // Round7：日期格式改咗要即刻重畫（a11y 日期跟 LedgerFormat.dateText）。
    @AppStorage("dateFormat") private var dateFormatSetting = "default"
    // Round13：日曆格以前固定 56pt 高、28pt 圓圈、9pt 金額字，
    // AX 字級下日期數字凸出圓圈、金額唔跟字級。改 ScaledMetric
    // 跟住放大（預設字級數值不變）。
    @ScaledMetric(relativeTo: .body) private var cellMinHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .subheadline) private var dayCircleSize: CGFloat = 28

    private var daysInMonth: Int {
        CalendarGrid.daysInMonth(month: month)
    }

    private var firstWeekdayOffset: Int {
        CalendarGrid.firstWeekdayOffset(month: month)
    }

    private func isToday(_ day: Int) -> Bool {
        let today = Date()
        return LedgerFormat.isSameMonth(today, as: month)
            && Calendar.current.component(.day, from: today) == day
    }

    var body: some View {
        // PerfRound4：全月每日總額計一次，31 格查表，唔好每格掃全表。
        let dailyTotals = DailyExpenseTotals.totalsByDay(transactions: transactions, month: month)
        return ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    ForEach([("一", "Mon"), ("二", "Tue"), ("三", "Wed"), ("四", "Thu"), ("五", "Fri"), ("六", "Sat"), ("日", "Sun")], id: \.0) { pair in
                        Text(AppLanguage.text(pair.0, pair.1, code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(0..<firstWeekdayOffset, id: \.self) { _ in
                        Color.clear.frame(height: cellMinHeight)
                    }
                    ForEach(1...daysInMonth, id: \.self) { day in
                        dayCell(day, total: dailyTotals[day] ?? 0)
                    }
                }
                Text(AppLanguage.text("格仔下面係嗰日支出總額（已確認，顯示貨幣）。撳任何一日會跳去每日列表睇嗰日交易。", "Each cell shows that day's confirmed spending total (in the display currency). Tap any day to see that day's transactions.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(16)
        }
    }

    private func dayCell(_ day: Int, total: Int) -> some View {
        // PerfRound4：isToday 以前每格計 4 次（字重／字色／底色／a11y），計一次。
        let today = isToday(day)
        let date = CalendarGrid.date(day: day, month: month)
        return Button {
            onSelectDay?(date)
        } label: {
            VStack(spacing: 3) {
                Text("\(day)")
                    .font(.subheadline)
                    .fontWeight(today ? .bold : .regular)
                    .foregroundStyle(today ? .black : .white)
                    .frame(width: dayCircleSize, height: dayCircleSize)
                    .background(today ? Theme.accent : Color.clear)
                    .clipShape(Circle())
                if total != 0 {
                    // v4.1.4：每日支出總額經 maskedBalanceText，隱藏結餘開咗就變「****」。
                    // Round7：淨退款日（負數）都要顯示——以前 total > 0 先出，
                    // 負數日喺日曆變空白，逐格加埋同月總額對唔上。
                    Text(FeatureStore.maskedBalanceText(total))
                        .font(.caption2)
                        .foregroundStyle(total > 0 ? Theme.expense : Theme.income)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                } else {
                    Text(" ")
                        .font(.caption2)
                }
            }
            .frame(minHeight: cellMinHeight)
            .frame(maxWidth: .infinity)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        // Round16：日曆格以前淨係讀「15」同金額，唔知邊年邊月、係咪今日。
        .accessibilityLabel(calendarDayAccessibilityLabel(day: day, total: total, isToday: today))
        .accessibilityHint(AppLanguage.text("撳入去睇嗰日交易", "Shows that day's transactions", code: appLanguage))
    }

    private func calendarDayAccessibilityLabel(day: Int, total: Int, isToday: Bool) -> String {
        let date = CalendarGrid.date(day: day, month: month)
        // Round7：跟「日期格式」設定（以前硬寫跟語言格式）。
        _ = dateFormatSetting
        var parts = [LedgerFormat.dateText(date)]
        if isToday {
            parts.append(AppLanguage.text("今日", "today", code: appLanguage))
        }
        if total != 0 {
            parts.append(AppLanguage.text("支出 \(FeatureStore.maskedBalanceText(total))", "spending \(FeatureStore.maskedBalanceText(total))", code: appLanguage))
        } else {
            parts.append(AppLanguage.text("未有支出", "no spending", code: appLanguage))
        }
        return parts.joined(separator: AppLanguage.isEnglish(code: appLanguage) ? ", " : "，")
    }
}

// MARK: - Sheet 儲存守衛（Overnight round7）

/// 以前預算／新增戶口／期初結餘輸入唔合法嗰陣，sheet 照關、
/// 冇任何訊息，用戶以為儲咗其實冇。呢度抽純判斷出嚟俾
/// view 決定「留喺 sheet 出錯誤」定「儲存＋關」，有 unit test。
enum SheetSavePolicy {
    /// 預算文字 → HKD minor；空／0／唔係數字／負數一律 nil
    /// （清除預算有專用掣，唔經呢度）。
    static func budgetMinor(text: String) -> Int? {
        SplitCalculator.parseAmountMinor(text, currencyCode: "HKD")
    }

    /// Round142 fuzz：預算編輯欄初始文字保留仙——以前
    /// String(format: "%.0f") 將 8000.50 顯示做 8000／8001，
    /// 用戶冇改過撳儲存都靜靜改咗預算。整數就唔出小數。
    static func budgetText(minor: Int) -> String {
        guard minor > 0 else { return "" }
        if minor % 100 == 0 { return String(minor / 100) }
        return String(format: "%.2f", Double(minor) / 100.0)
    }

    enum AccountAddOutcome: Equatable {
        case added(String)
        case presetDuplicate(String)
        case customDuplicate(String)
        // Round123 fuzz：戶口存在但隱藏咗——view 要恢復
        // 顯示，唔係報「已經存在」或者加完照舊唔見。
        case hiddenDuplicate(String)
        case empty
    }

    /// 新增戶口判斷：別名先 canonical（Cash→現金），
    /// preset／已存在自訂戶口唔重複加，俾 view 出訊息唔好靜默關。
    /// Round123 fuzz：隱藏咗嘅戶口以前報 duplicate「已經
    /// 存在」（preset／自訂）或者照加自訂清單（匯入戶口），
    /// 但戶口頁照舊唔見——用戶打名新增即係想用返，view
    /// 收到 hiddenDuplicate 就恢復顯示。
    static func accountAddOutcome(rawName: String,
                                  customAccounts: [String],
                                  hiddenAccounts: [String] = [])
        -> AccountAddOutcome {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Overnight round85 fuzz4：淨零寬字元名以前 canonical
        // 做現金、報「現金已經存在」，用戶唔知自己打咗咩。
        if trimmed.isEmpty
            || AccountBalanceCalculator.isBlankAccountName(trimmed) {
            return .empty
        }
        let name = AccountBalanceCalculator.canonicalAccountName(trimmed)
        if AccountBalanceCalculator.isHiddenAccount(
            name, hiddenAccounts: hiddenAccounts) {
            return .hiddenDuplicate(name)
        }
        if AccountBalanceCalculator.presetAccounts.contains(name) {
            return .presetDuplicate(name)
        }
        if customAccounts.contains(where: {
            AccountBalanceCalculator.matchesAccount($0, name)
        }) {
            return .customDuplicate(name)
        }
        return .added(name)
    }

    /// 期初結餘邊啲戶口輸入唔合法（parse 唔到）。空字串 = 0，
    /// 跟 OpeningBalanceParser 既有語意，唔算唔合法。
    static func invalidOpeningBalanceNames(accountNames: [String],
                                           texts: [String: String]) -> [String] {
        accountNames.filter {
            OpeningBalanceParser.parseMinor(texts[$0] ?? "") == nil
        }
    }
}

// MARK: - 預算

/// Round142 fuzz：預算頁按戶口拆分純邏輯（抽出俾測試）。
/// 以前 view 入面飽和 Int 逐筆加，封頂額＋退款排邊度
/// 總額就唔同（同 round78 統計同一類，呢度漏咗）；而家
/// Double 累計、顯示先飽和，排序跟未飽和真額。
enum BudgetAccountSplitCalculator {
    struct Split: Identifiable, Equatable {
        var name: String
        var total: Int
        var doubleTotal: Double
        var id: String { name }
    }

    static func splits(
        transactions: [LedgerTransaction]
    ) -> [Split] {
        // ContinuousRound8：按戶口身份合併（「Cash」／「現金」／
        // 「Mox」／「mox」同一行），同戶口頁結餘一致；以前原名
        // 做 key，預算頁戶口拆分同戶口頁對唔上，空戶口仲自成一行。
        var totals: [String: Double] = [:]
        var displayNames: [String: String] = [:]
        var keyCache: [String: String] = [:]
        // Round7：同月總額同一集合（已確認、非垃圾桶），唔靠 caller 預先過濾。
        for transaction in transactions
        where transaction.direction == .expense
            && transaction.status == .confirmed
            && !transaction.isTrashed {
            let name = AccountBalanceCalculator
                .canonicalAccountName(transaction.accountName)
            let key: String
            if let cached = keyCache[transaction.accountName] {
                key = cached
            } else {
                key = AccountBalanceCalculator
                    .accountIdentityKey(name)
                keyCache[transaction.accountName] = key
            }
            if displayNames[key] == nil { displayNames[key] = name }
            totals[key, default: 0] += Double(
                FeatureStore.convertedMinor(for: transaction))
            // Round146 fuzz：唔逐筆夾 Int.max 量級（夾完先嚟
            // 退款次序依賴，同 LedgerStats.doubleTotal 一把尺）。
        }
        var result = totals.map { key, doubleTotal in
            Split(name: displayNames[key] ?? key,
                  total: FeatureStore.saturatingInt(
                      fromDouble: doubleTotal),
                  doubleTotal: doubleTotal)
        }
        // 同額按戶口名排，次序穩定唔受 Dictionary 次序影響。
        result.sort {
            if $0.doubleTotal != $1.doubleTotal {
                return $0.doubleTotal > $1.doubleTotal
            }
            return $0.name < $1.name
        }
        return result
    }
}

struct BudgetView: View {
    var month: Date
    var monthExpense: Int
    var transactions: [LedgerTransaction] = []

    @AppStorage("monthlyBudgetHKD") private var budgetHKD: Double = 0
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var showingEditor = false
    @State private var budgetText = ""
    @State private var budgetSaveError = false

    private var budgetMinor: Int {
        // Round7：共用四捨五入算法，同 LocalAI／widget 預算一致。
        FeatureStore.budgetMinor(hkd: budgetHKD)
    }

    /// 預算以港幣輸入儲存，比較／顯示嗰陣換算做顯示貨幣。
    private var budgetDisplayMinor: Int {
        FeatureStore.convertedMinor(amountMinor: budgetMinor, currencyCode: "HKD")
    }

    private var progress: Double {
        // Round7：顯示貨幣換算後可能係 0（細預算換 JPY／KRW 四捨五入
        // 到 0），以前除以 0 得 inf、min 後變 1.0，進度條無啦啦全滿；
        // 淨退款月（負支出）進度亦唔可以係負數闊度。
        if budgetDisplayMinor <= 0 {
            return 0
        }
        return min(max(Double(monthExpense) / Double(budgetDisplayMinor), 0), 1.0)
    }

    private var daysInMonth: Int {
        CalendarGrid.daysInMonth(month: month)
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
        // Round142 fuzz：monthExpense 飽和到 Int.min（淨退款
        // 極端值）嗰陣普通減法 overflow crash 預算頁。
        max(FeatureStore.saturatingSubtractMinor(
            budgetDisplayMinor, monthExpense), 0)
    }

    private var dailyAvailableMinor: Int {
        if remainingDays <= 0 {
            return 0
        }
        // Round146 fuzz：四捨五入同 BudgetCalculator 日預算
        // 一把尺——以前整數除法截尾，剩 101 仙剩 2 日呢度
        // 出 50 仙、洞察卡出 51 仙，同一預算兩個畫面差一仙。
        return FeatureStore.saturatingInt(
            fromDouble: Double(remainingBudgetMinor)
                / Double(remainingDays))
    }

    private var accountSplits: [BudgetAccountSplitCalculator.Split] {
        BudgetAccountSplitCalculator.splits(transactions: transactions)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if budgetMinor <= 0 {
                    VStack(spacing: 12) {
                        Image(systemName: "chart.pie")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.secondaryText)
                            .accessibilityHidden(true)
                        Text(AppLanguage.text("未設定每月預算", "No monthly budget set", code: appLanguage))
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        Text(AppLanguage.text("設定之後，呢度會顯示本月支出用咗預算幾多。", "Once set, this shows how much of the monthly budget this month's spending has used.", code: appLanguage))
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                            .multilineTextAlignment(.center)
                        Button(AppLanguage.text("設定預算", "Set budget", code: appLanguage)) {
                            budgetText = ""
                            showingEditor = true
                        }
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .background(Theme.accentFill)
                        .clipShape(Capsule())
                    }
                    .padding(.top, 60)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(AppLanguage.text("\(LedgerFormat.monthTitle(month))預算", "\(LedgerFormat.monthTitle(month)) Budget", code: appLanguage))
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Button(AppLanguage.text("修改", "Edit", code: appLanguage)) {
                                budgetText = SheetSavePolicy.budgetText(minor: budgetMinor)
                                showingEditor = true
                            }
                            .foregroundStyle(Theme.accent)
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel(AppLanguage.text("修改每月預算", "Edit monthly budget", code: appLanguage))
                        }
                        // v4.1.4：預算金額全部經 maskedBalanceText，隱藏結餘開咗就變「****」。
                        Text(AppLanguage.text("已用", "Used", code: appLanguage) + " \(FeatureStore.maskedBalanceText(monthExpense)) / \(FeatureStore.maskedBalanceText(budgetDisplayMinor))")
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
                        // Round16：自畫進度條 VoiceOver 以前完全跳過，唔知用咗幾多成。
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(AppLanguage.text("預算使用進度", "Budget usage", code: appLanguage))
                        .accessibilityValue(hideBalances
                            ? AppLanguage.text("金額已隱藏", "amount hidden", code: appLanguage)
                            : AppLanguage.text("已用 \(Int((progress * 100).rounded()))%", "\(Int((progress * 100).rounded()))% used", code: appLanguage))
                        if monthExpense > budgetDisplayMinor {
                            Text(AppLanguage.text("已超出預算", "Over budget by", code: appLanguage) + " \(FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(monthExpense, budgetDisplayMinor)))")
                                .font(.subheadline)
                                .foregroundStyle(Theme.expense)
                        } else {
                            Text(AppLanguage.text("仲剩", "Remaining", code: appLanguage) + " \(FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(budgetDisplayMinor, monthExpense)))")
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
            Text(AppLanguage.text("每日可用金額", "Daily available amount", code: appLanguage))
                .font(.headline)
                .foregroundStyle(Theme.text)
            if remainingDays <= 0 {
                Text(AppLanguage.text("呢個月已經完結。", "This month has ended.", code: appLanguage))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else if remainingBudgetMinor <= 0 {
                Text(AppLanguage.text("預算已經用晒，剩低 \(remainingDays) 日每日可用 $0.00。", remainingDays == 1 ? "Budget used up — $0.00 per day for the remaining 1 day." : "Budget used up — $0.00 per day for the remaining \(remainingDays) days.", code: appLanguage))
                    .font(.subheadline)
                    .foregroundStyle(Theme.expense)
            } else {
                Text(FeatureStore.maskedBalanceText(dailyAvailableMinor) + AppLanguage.text(" / 日", " / day", code: appLanguage))
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.accent)
                Text(AppLanguage.text("剩餘預算 \(FeatureStore.maskedBalanceText(remainingBudgetMinor))，今個月仲剩 \(remainingDays) 日。", remainingDays == 1 ? "Remaining budget \(FeatureStore.maskedBalanceText(remainingBudgetMinor)), 1 day left this month." : "Remaining budget \(FeatureStore.maskedBalanceText(remainingBudgetMinor)), \(remainingDays) days left this month.", code: appLanguage))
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
            Text(AppLanguage.text("按付款方式分拆", "Split by payment method", code: appLanguage))
                .font(.headline)
                .foregroundStyle(Theme.text)
            if accountSplits.isEmpty {
                Text(AppLanguage.text("今個月未有已確認支出。", "No confirmed expenses this month.", code: appLanguage))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                let splits = accountSplits
                let doubleMonthExpense = splits.reduce(0.0) {
                    $0 + $1.doubleTotal
                }
                ForEach(splits) { split in
                    accountSplitRow(
                        split,
                        doubleMonthExpense: doubleMonthExpense)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func accountSplitRow(
        _ split: BudgetAccountSplitCalculator.Split,
        doubleMonthExpense: Double
    ) -> some View {
        // Round142 fuzz：佔比跟未飽和 Double（同統計一把尺），
        // 分母用拆分 Double 總和，唔用飽和 monthExpense。
        let share = doubleMonthExpense > 0
            ? split.doubleTotal / doubleMonthExpense : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                // Overnight round3：英文模式本地化戶口名。
                Text(DisplayNames.localized(split.name))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                Text(FeatureStore.maskedBalanceText(split.total))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // Round13：52pt 固定闊喺 AX 字級下會截斷／折行百分比，
                // 改 minWidth 對齊照舊、大字級自動撐闊。
                // Round142 fuzz：隱藏結餘嗰陣百分比／條長照出，
                // 等於洩露邊個戶口使幾多成（金額遮咗都冇用），
                // 同統計／分類預算卡同一把尺遮埋。
                Text(hideBalances
                        ? "****"
                        : String(format: "%.1f%%",
                                 min(max(share, 0), 1) * 100.0))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            .font(.subheadline)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.cardLight)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.accent)
                        // Round7：有負數戶口（淨退款）嗰陣 share 可以
                        // 超過 1／負數，條闊要夾返 0...1。
                        .frame(width: hideBalances
                            ? 0
                            : geometry.size.width
                                * CGFloat(min(max(share, 0), 1)))
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var dailyTrendCard: some View {
        // PerfRound4：每日總額＋最高一日一遍計好傳俾每條 bar；
        // 以前每條 bar 掃全表一次、計 max 又掃 31 次（約 1000×N）。
        let dailyTotals = DailyExpenseTotals.totalsByDay(transactions: transactions, month: month)
        // 同舊版一樣：只計本月 1...daysInMonth 嘅日子、最低 0。
        let maxDailyExpense = max(0, (1...daysInMonth).map { dailyTotals[$0] ?? 0 }.max() ?? 0)
        return VStack(alignment: .leading, spacing: 10) {
            Text(AppLanguage.text("每日支出趨勢", "Daily spending trend", code: appLanguage))
                .font(.headline)
                .foregroundStyle(Theme.text)
            if maxDailyExpense <= 0 {
                Text(AppLanguage.text("今個月未有已確認支出。", "No confirmed expenses this month.", code: appLanguage))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(1...daysInMonth, id: \.self) { day in
                        dailyTrendBar(total: dailyTotals[day] ?? 0, maxDailyExpense: maxDailyExpense)
                    }
                }
                .frame(height: 96)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AppLanguage.text("每日支出趨勢圖，最高一日 \(FeatureStore.maskedBalanceText(maxDailyExpense))", "Daily spending trend chart, highest day \(FeatureStore.maskedBalanceText(maxDailyExpense))", code: appLanguage))
                HStack(spacing: 2) {
                    ForEach(1...daysInMonth, id: \.self) { day in
                        Text(day % 5 == 0 || day == 1 ? "\(day)" : "")
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func dailyTrendBar(total: Int, maxDailyExpense: Int) -> some View {
        let height = maxDailyExpense > 0 ? CGFloat(total) / CGFloat(maxDailyExpense) * 72.0 : 0
        return VStack(spacing: 0) {
            Spacer()
            RoundedRectangle(cornerRadius: 2)
                .fill(total > 0 ? Theme.expense : Color.clear)
                .frame(height: max(height, total > 0 ? 4.0 : 0.0))
        }
        .frame(maxWidth: .infinity)
    }

    /// Overnight round7：輸入唔合法唔好靜默關 sheet扮儲咗；
    /// 留喺度出錯誤，等用戶改啱或者撳取消／清除。
    private func saveBudget() {
        // 經 SheetSavePolicy（parseAmountMinor）擋 inf／超長數字貼上。
        guard let minor = SheetSavePolicy.budgetMinor(text: budgetText) else {
            budgetSaveError = true
            return
        }
        budgetHKD = Double(minor) / 100.0
        budgetSaveError = false
        showingEditor = false
    }

    private var budgetEditor: some View {
        NavigationStack {
            Form {
                Section(AppLanguage.text("每月預算（港幣）", "Monthly budget (HKD)", code: appLanguage)) {
                    TextField(AppLanguage.text("例如 8000", "e.g. 8000", code: appLanguage), text: $budgetText)
                        .keyboardType(.decimalPad)
                        .accessibilityLabel(AppLanguage.text("每月預算（港幣）", "Monthly budget (HKD)", code: appLanguage))
                        .onChange(of: budgetText) { _, _ in budgetSaveError = false }
                    if budgetSaveError {
                        Text(AppLanguage.text("金額唔啱，預算未儲存。請填大過 0 嘅數字，或者撳「清除預算」。",
                                              "Invalid amount — budget not saved. Enter a number greater than 0, or tap \"Clear budget\".",
                                              code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section {
                    Button(AppLanguage.text("儲存預算", "Save budget", code: appLanguage)) {
                        saveBudget()
                    }
                    Button(AppLanguage.text("清除預算", "Clear budget", code: appLanguage), role: .destructive) {
                        budgetHKD = 0
                        budgetSaveError = false
                        showingEditor = false
                    }
                }
            }
            .navigationTitle(AppLanguage.text("設定預算", "Set budget", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                        budgetSaveError = false
                        showingEditor = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLanguage.text("儲存", "Save", code: appLanguage)) {
                        saveBudget()
                    }.font(.headline)
                }
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }
}

// MARK: - 每月備註

struct MonthlyNoteView: View {
    var month: Date

    @State private var noteText = ""
    @AppStorage("appLanguage") private var appLanguage = "system"

    private var storageKey: String {
        "monthlyNote-" + LedgerFormat.monthKey(month)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AppLanguage.text("\(LedgerFormat.monthTitle(month))備註", "\(LedgerFormat.monthTitle(month)) Notes", code: appLanguage))
                .font(.headline)
                .foregroundStyle(Theme.text)
            TextEditor(text: $noteText)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(AppLanguage.text("\(LedgerFormat.monthTitle(month))備註內容", "\(LedgerFormat.monthTitle(month)) notes", code: appLanguage))
                .padding(10)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(minHeight: 180)
            Text(AppLanguage.text("備註只儲喺部機，自動儲存。", "Notes are stored only on this device and save automatically.", code: appLanguage))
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
    static let frequencies = ["每日", "每週", "每月", "每兩個月", "每年"]

    /// Round23：internal 俾備份匯出／還原批量讀寫頻率 sidecar。
    static var map: [String: String] {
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
        // Round51：sidecar 值本身 padded／英文／全形變體
        // （還原／手改）以前原樣回傳，frequencyLabel 認唔到
        // 跌顯示每月，同實際頻率對唔上。兩邊都正規化。
        func label(_ canonical: String) -> String? {
            switch canonical {
            case "daily": return "每日"
            case "weekly": return "每週"
            case "monthly": return "每月"
            case "bimonthly": return "每兩個月"
            case "yearly": return "每年"
            default: return nil
            }
        }
        if let known = label(rule.normalizedFrequencyRaw) {
            return known
        }
        if let sidecar = map[rule.id],
           let known = label(RecurringRule.canonicalFrequencyRaw(sidecar)) {
            return known
        }
        return "每月"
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

    // 下次日期：統一經 SubscriptionDueDate（識月／雙月／年同 anchor 日子），
    // 唔好喺呢度再計一套同訂閱頁唔同嘅日子。
    static func nextDate(for rule: RecurringRule) -> Date {
        SubscriptionDueDate.nextDueDate(for: rule)
    }
}

// MARK: - 訂閱 / 定期

struct SubscriptionListView: View {
    var transactions: [LedgerTransaction]

    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("dateFormat") private var dateFormatSetting = "default"
    @State private var rules: [RecurringRule] = []
    @State private var showingAddRule = false
    @State private var newMerchant = ""
    @State private var newAmountText = ""
    @State private var newFrequency = "每月"
    @State private var newNextDate = Date()
    // Round134：信用卡隱藏咗就預設第一個未隱藏戶口
    // （同 FeatureViews 定期入口 round123 一致）。
    @State private var newAccountName = AccountBalanceCalculator
        .defaultAccountName(preferred: "信用卡")
    @State private var newCategoryRaw = "訂閱"

    private var subscriptions: [LedgerTransaction] {
        transactions.filter { transaction in
            transaction.status == .confirmed && transaction.category == .subscription
        }
    }

    private var accountOptions: [String] {
        // Round134：以前原樣列晒 preset＋交易戶口，隱藏戶口
        // 照揀到入新定期規則（產生入隱藏戶口、戶口頁唔見）；
        // 同其他 picker 一把尺：身份去重＋篩隱藏，現值保留。
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts
                + transactions.map { $0.accountName },
            preservingExact: [newAccountName],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    /// 頻率係儲存用嘅中文 key（"每日" / "每週" / "每月" / "每兩個月" / "每年"），
    /// 顯示嗰陣先翻譯，唔改儲存值。
    private func frequencyLabel(_ zh: String) -> String {
        switch zh {
        case "每日": return AppLanguage.text("每日", "Daily", code: appLanguage)
        case "每週": return AppLanguage.text("每週", "Weekly", code: appLanguage)
        case "每兩個月": return AppLanguage.text("每兩個月", "Every 2 months", code: appLanguage)
        case "每年": return AppLanguage.text("每年", "Yearly", code: appLanguage)
        default: return AppLanguage.text("每月", "Monthly", code: appLanguage)
        }
    }

    var body: some View {
        List {
            Section(AppLanguage.text("定期交易規則", "Recurring rules", code: appLanguage)) {
                if rules.isEmpty {
                    Text(AppLanguage.text("未有定期交易規則。撳右上角 + 新增，例如 Netflix 每月扣款。", "No recurring rules yet. Tap + at the top right to add one, e.g. Netflix charged monthly.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach($rules) { $rule in
                        ruleRow(rule: $rule)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            RecurringFrequencyStore.removeFrequency(for: rules[index])
                            // ContinuousRound7：到期日 sidecar 一齊清，
                            // 唔好刪咗規則仲留低到期日俾備份帶返出嚟。
                            SubscriptionRadarStore.setExpiryDate(nil, forRuleID: rules[index].id)
                            // v4.1.204 area C（5341）：留 tombstone，
                            // merge 舊備份唔好復活已刪規則。
                            FeatureStore.recordDeletedRecurringRule(
                                id: rules[index].id)
                        }
                        rules.remove(atOffsets: offsets)
                        FeatureStore.recurringRules = rules
                    }
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("訂閱交易（已確認）", "Subscription transactions (confirmed)", code: appLanguage)) {
                if subscriptions.isEmpty {
                    Text(AppLanguage.text("未有訂閱交易。將 Netflix、Spotify 等交易分類揀做「訂閱」，就會喺呢度列出。", "No subscription transactions yet. Set a transaction's category to \"訂閱\" (e.g. Netflix, Spotify) and it will appear here.", code: appLanguage))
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
                    newAccountName = AccountBalanceCalculator
                        .defaultAccountName(preferred: "信用卡")
                    newCategoryRaw = "訂閱"
                    showingAddRule = true
                } label: {
                    Image(systemName: "plus")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(AppLanguage.text("新增定期交易", "Add recurring transaction", code: appLanguage))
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
        _ = dateFormatSetting // Round7：日期格式改咗要重畫
        let nextText = LedgerFormat.dateText(nextDate)
        // v4.1.6 D3：舊佈局將商戶、頻率、下次日期、分類、戶口、金額、開關全部
        // 擠喺一個唔會換行嘅 HStack 入面，長文字會同金額／開關重疊。
        // 改做兩行：第一行商戶＋金額＋開關，第二行詳細資料獨立一行，可換兩行。
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(rule.wrappedValue.merchant)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer()
                // v4.1.4：定期規則金額按原貨幣換算做顯示貨幣，隱藏結餘開咗就遮住。
                Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: rule.wrappedValue.amountMinor, currencyCode: rule.wrappedValue.currencyCode)))
                    .foregroundStyle(Theme.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // Round16：空 label Toggle VoiceOver 淨係讀「開關」，唔知邊條規則。
                // ContinuousRound7：重新啟用要將下次到期推去未來
                // 第一期，停用期間唔補產生（同訂閱編輯頁一致）；
                // 直接翻 enabled 會令產生器倒返停用期逐筆入待確認。
                Toggle(AppLanguage.text("啟用 \(rule.wrappedValue.merchant) 定期交易", "Enable \(rule.wrappedValue.merchant) recurring transaction", code: appLanguage), isOn: Binding(
                    get: { rule.wrappedValue.enabled },
                    set: { newValue in
                        if newValue {
                            rule.wrappedValue = SubscriptionDueDate.resumedRule(rule.wrappedValue)
                        } else {
                            rule.wrappedValue.enabled = false
                        }
                    }
                ))
                    .labelsHidden()
            }
            Text(frequencyLabel(frequency) + "・" + AppLanguage.text("下次 ", "Next ", code: appLanguage) + nextText + "・" + DisplayNames.localized(rule.wrappedValue.categoryRaw) + "・" + DisplayNames.localized(rule.wrappedValue.accountName))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Theme.card)
    }

    private var addRuleSheet: some View {
        NavigationStack {
            Form {
                Section(AppLanguage.text("新增定期交易", "Add recurring transaction", code: appLanguage)) {
                    TextField(AppLanguage.text("商戶，例如 Netflix", "Merchant, e.g. Netflix", code: appLanguage), text: $newMerchant)
                    TextField(AppLanguage.text("金額（港幣）", "Amount (HKD)", code: appLanguage), text: $newAmountText)
                        .keyboardType(.decimalPad)
                    Picker(AppLanguage.text("頻率", "Frequency", code: appLanguage), selection: $newFrequency) {
                        ForEach(RecurringFrequencyStore.frequencies, id: \.self) { frequency in
                            Text(frequencyLabel(frequency)).tag(frequency)
                        }
                    }
                    DatePicker(AppLanguage.text("下次日期", "Next date", code: appLanguage), selection: $newNextDate, displayedComponents: .date)
                    Picker(AppLanguage.text("戶口", "Account", code: appLanguage), selection: $newAccountName) {
                        ForEach(accountOptions, id: \.self) { name in
                            Text(DisplayNames.localized(name)).tag(name)
                        }
                    }
                    Picker(AppLanguage.text("分類", "Category", code: appLanguage), selection: $newCategoryRaw) {
                        ForEach(ExpenseCategory.allCases) { category in
                            Text(category.localizedLabel).tag(category.rawValue)
                        }
                    }
                    Text(AppLanguage.text("每日 / 每週 / 每月 / 每兩個月 / 每年頻率都會按設定自動產生入待確認。", "Daily / Weekly / Monthly / Bimonthly / Yearly rules auto-generate into the pending queue as set.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Section {
                    Button(AppLanguage.text("儲存定期交易", "Save recurring transaction", code: appLanguage)) {
                        saveNewRule()
                    }
                    .disabled(LedgerSearch.strippingInvisibleFormatCharacters(newMerchant).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || SplitCalculator.parseAmountMinor(newAmountText, currencyCode: "HKD") == nil)
                }
            }
            .navigationTitle(AppLanguage.text("新增定期交易", "Add recurring transaction", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) { showingAddRule = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLanguage.text("儲存", "Save", code: appLanguage)) { saveNewRule() }
                        .font(.headline)
                        .disabled(LedgerSearch.strippingInvisibleFormatCharacters(newMerchant).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || SplitCalculator.parseAmountMinor(newAmountText, currencyCode: "HKD") == nil)
                }
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }

    private func saveNewRule() {
        // 經 parseAmountMinor 擋 inf／超長數字貼上令 Int() crash。
        guard let amountMinor = SplitCalculator.parseAmountMinor(newAmountText, currencyCode: "HKD") else { return }
        let merchant = newMerchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if LedgerSearch.strippingInvisibleFormatCharacters(merchant)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        let day = min(max(Calendar.current.component(.day, from: newNextDate), 1), 28)
        var rule = RecurringRule(
            merchant: merchant,
            amountMinor: amountMinor,
            categoryRaw: newCategoryRaw,
            accountName: newAccountName,
            dayOfMonth: day
        )
        rule.frequencyRaw = newFrequency == "每日" ? "daily" : newFrequency == "每週" ? "weekly" : newFrequency == "每兩個月" ? "bimonthly" : newFrequency == "每年" ? "yearly" : "monthly"
        // ContinuousRound7：下次日期存曆日（唔帶建立時間），
        // anchor 保留 29–31 號，推下期唔漂移做 28。
        rule.nextDate = Calendar.current.startOfDay(for: newNextDate)
        rule.anchorDay = min(max(Calendar.current.component(.day, from: newNextDate), 1), 31)
        // Round75 fuzz4：「下次日期」揀咗過去日子以前原樣
        // 儲存，產生器即刻倒返中間期數（揀幾年前就倒 cap
        // 期數）入待確認。訂閱草稿 round62 已滾前，呢個入口
        // 漏咗；跟 anchor 滾去今日或未來第一期，今日到期
        // 照保留今日。
        rule.nextDate = SubscriptionDueDate.nextDueDate(for: rule)
        rules.append(rule)
        RecurringFrequencyStore.setFrequency(newFrequency, for: rule)
        FeatureStore.recurringRules = rules
        showingAddRule = false
    }
}

// MARK: - 待確認交易 sheet（v4.1.203：卡上直接確認入帳／刪除／編輯）

struct PendingTransactionsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    // v4.1.2：唔再自己用 @Query 查一次（佢嘅帳本／狀態篩選同主頁對唔上，
    // 先至顯示「冇待確認交易」）。直接用主頁傳入嘅同一個 pending list，
    // 主頁已經按當前帳本、待確認狀態、排除垃圾桶篩好，sheet 唔再自己篩。
    let transactions: [LedgerTransaction]

    @AppStorage("appLanguage") private var appLanguage = "system"
    // Overnight round3：跟隱藏結餘即時遮 rawMessage 數字。
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var editingTransaction: LedgerTransaction? = nil

    private var pending: [LedgerTransaction] {
        // Round7：同主頁一致 FIFO 排序（最舊行先）。
        // v4.1.203：卡上確認／刪除後即刻喺呢版消失，唔等主頁重傳。
        PendingQueue.ordered(transactions.filter { $0.status == .pending && !$0.isTrashed })
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                if pending.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .font(.largeTitle)
                            .foregroundStyle(Theme.accent)
                        Text(AppLanguage.text("冇待確認交易", "No pending transactions", code: appLanguage))
                            .foregroundStyle(Theme.text)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(pending) { transaction in
                                pendingCard(transaction)
                            }
                            Text(AppLanguage.text("撳「確認入帳」即刻正式入帳；「刪除」會移去垃圾桶，3 日內可以喺設定還原。", "Tap Confirm to post it into your ledger; Delete moves it to Trash, where you can restore it within 3 days from Settings.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .multilineTextAlignment(.center)
                                .padding(.top, 4)
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle(AppLanguage.text("待確認交易", "Pending transactions", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("關閉", "Close", code: appLanguage)) { dismiss() }
                }
            }
            .sheet(item: $editingTransaction) { transaction in
                TransactionEditorView(transaction: transaction)
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }

    private func pendingCard(_ transaction: LedgerTransaction) -> some View {
        // v4.1.4：金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
        let converted = FeatureStore.convertedMinor(for: transaction)
        let signed = transaction.direction == .expense ? -converted : converted
        let amountText = FeatureStore.maskedBalanceText(signed)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(FeatureStore.maskedText(transaction.merchant)) // Round131
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Text(LedgerFormat.dateTimeText(transaction.createdAt))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    if let sender = transaction.sender, !sender.isEmpty {
                        Text(AppLanguage.text("來源：", "Source: ", code: appLanguage) + sender)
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
                ChipView(text: DisplayNames.localized(transaction.accountName), systemImage: "wallet.pass.fill", color: Theme.accent)
                ChipView(
                    // A11y Round4：英文模式以前直接出中文 categoryRaw，
                    // 自訂分類名亦俾內置分類蓋住；同交易行 detail 一致。
                    text: DisplayNames.localized(transaction.displayedCategoryName),
                    systemImage: transaction.category.systemImageName,
                    color: Theme.categoryColor(transaction.category)
                )
                if transaction.needsReview {
                    ChipView(text: AppLanguage.text("請核對", "Please check", code: appLanguage), systemImage: "exclamationmark.triangle.fill", color: .orange)
                }
                Spacer()
            }
            if let raw = transaction.rawMessage, !raw.isEmpty {
                Text(FeatureStore.maskedRawMessageText(
                    raw, hideBalances: hideBalances))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(3)
            }
            // v4.1.203（Wong 要求）：卡上直接確認入帳／刪除，唔使入編輯。
            // 語意跟主頁一致：確認＝正式入帳；刪除＝移去垃圾桶（3 日還原），唔彈確認框。
            HStack(spacing: 8) {
                Button {
                    confirmTransaction(transaction)
                } label: {
                    Label(AppLanguage.text("確認入帳", "Confirm", code: appLanguage), systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.accentFill)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                Button {
                    editingTransaction = transaction
                } label: {
                    Label(AppLanguage.text("編輯", "Edit", code: appLanguage), systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.cardLight)
                        .foregroundStyle(.orange)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                Button {
                    trashTransaction(transaction)
                } label: {
                    Label(AppLanguage.text("刪除", "Delete", code: appLanguage), systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.cardLight)
                        .foregroundStyle(.red)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // v4.1.203：跟主頁 confirmTransaction 同一語意（guard／回贈／
    // 儲存失敗 rollback／商戶學習／預算異常檢查），唔另創流程。
    private func confirmTransaction(_ transaction: LedgerTransaction) {
        guard PendingQueue.canConfirm(
            status: transaction.status, isTrashed: transaction.isTrashed)
        else { return }
        transaction.status = .confirmed
        transaction.needsReview = false
        transaction.cashbackMinor = CashbackHelper.cashbackMinor(for: transaction)
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            return
        }
        if ConfirmLearningPolicy.shouldLearn(direction: transaction.direction) {
            FeatureStore.learn(merchant: transaction.merchant, categoryRaw: transaction.displayedCategoryName, accountName: transaction.accountName)
        }
        NotificationHelper.checkBudgetAndAnomaly(context: modelContext, newTransaction: transaction)
    }

    private func trashTransaction(_ transaction: LedgerTransaction) {
        guard PendingQueue.canConfirm(
            status: transaction.status, isTrashed: transaction.isTrashed)
        else { return }
        transaction.moveToTrash()
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
        }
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
        // Round6：trashedAt 係 nil（舊備份還原）唔知刪咗幾耐，
        // 唔可以當 distantPast 即刻永久刪除——daysLeft 仲話剩 3 日。
        let expired = trashed.filter {
            guard let trashedAt = $0.trashedAt else { return false }
            return trashedAt < cutoff
        }
        if expired.isEmpty { return }
        for transaction in expired {
            context.delete(transaction)
        }
        do {
            try context.save()
        } catch {
            // 儲存失敗 rollback，下次開頁再試，唔好記憶體同磁碟唔一致。
            context.rollback()
            return
        }
        // Round8：永久刪除要清標籤／收據 sidecar，唔好收據相
        // 永遠留喺 UserDefaults（私隱＋儲存）。
        for transaction in expired {
            TagStore.removeTags(for: transaction)
            ReceiptStore.remove(for: transaction)
        }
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

    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false // Round131：商戶遮罩跟掣即時重畫
    @State private var showingClearConfirm = false
    @State private var deleteTarget: LedgerTransaction? = nil
    @State private var errorText: String? = nil

    /// Round6：垃圾桶還原／永久刪除以前 try? 吞咗儲存失敗，
    /// 畫面扮成功、重開 app 又變返。而家 rollback＋出訊息。
    @discardableResult
    private func saveOrReport() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            errorText = UserFacingError.message(.save, code: appLanguage)
            return false
        }
    }

    /// Round8：永久刪除成功先清 sidecar；儲存失敗 rollback
    /// 嗰陣交易仲喺度，標籤／收據唔可以先刪。
    private func permanentlyDelete(_ targets: [LedgerTransaction]) {
        for transaction in targets {
            modelContext.delete(transaction)
        }
        if saveOrReport() {
            for transaction in targets {
                TagStore.removeTags(for: transaction)
                ReceiptStore.remove(for: transaction)
            }
        }
    }

    private func daysLeftText(for transaction: LedgerTransaction) -> String {
        let days = TrashHelper.daysLeft(for: transaction)
        return AppLanguage.text("剩 \(days) 日自動刪除", days == 1 ? "Auto-deletes in 1 day" : "Auto-deletes in \(days) days", code: appLanguage)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if trashed.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "trash")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.largeTitle)
                        .foregroundStyle(Theme.secondaryText)
                    Text(AppLanguage.text("垃圾桶係空嘅", "Trash is empty", code: appLanguage))
                        .foregroundStyle(Theme.text)
                    Text(AppLanguage.text("刪咗嘅待確認交易會喺呢度留 3 日，3 日內可以還原，過期自動永久刪除。", "Deleted pending transactions stay here for 3 days. You can restore them within 3 days; after that they are permanently deleted automatically.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            } else {
                List {
                    Section {
                        Text(AppLanguage.text("只保留 3 日：刪咗超過 3 日會自動永久刪除，之後還原唔返。", "Kept for 3 days only: items deleted over 3 days ago are permanently deleted automatically and cannot be restored.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Color.clear)
                    ForEach(trashed) { transaction in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(FeatureStore.maskedText(transaction.merchant)) // Round131
                                        .foregroundStyle(Theme.text)
                                    Text("\(DisplayNames.localized(transaction.accountName))・\(LedgerFormat.dateTimeText(transaction.createdAt))")
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                }
                                Spacer()
                                // v4.1.4：金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
                                Text(FeatureStore.maskedBalanceText(transaction.direction == .expense ? -FeatureStore.convertedMinor(for: transaction) : FeatureStore.convertedMinor(for: transaction)))
                                    .font(.headline)
                                    .foregroundStyle(Theme.directionColor(transaction.direction))
                            }
                            // v4.1.2：兩個掣分開兩行，各自係獨立大掣（44pt 高、加 padding、
                            // 背景 + 邊框、.buttonStyle(.plain) + .contentShape），撳位完全分開，
                            // 撳「還原」唔會同時觸發「永久刪除」。
                            HStack {
                                Text(daysLeftText(for: transaction))
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button {
                                    transaction.restoreFromTrash()
                                    saveOrReport()
                                } label: {
                                    Text(AppLanguage.text("還原", "Restore", code: appLanguage))
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.white)
                                        .frame(minWidth: 88, minHeight: 44)
                                        .padding(.horizontal, 16)
                                        .background(Theme.accentFill)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                                .contentShape(RoundedRectangle(cornerRadius: 10))
                            }
                            Button(role: .destructive) {
                                deleteTarget = transaction
                            } label: {
                                Text(AppLanguage.text("永久刪除", "Delete permanently", code: appLanguage))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    // A11y Round4：系統紅 on 紅 0.12 tint 得約 4.5:1 邊緣，改光一級。
                                    .foregroundStyle(Theme.expenseLight)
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
                            // GH346：dialog 入面同名掣，identifier 分開行掣同確認掣。
                            .accessibilityIdentifier("trashPermanentDeleteButton")
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Theme.card)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle(AppLanguage.text("垃圾桶", "Trash", code: appLanguage))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(AppLanguage.text("清空垃圾桶", "Empty trash", code: appLanguage), role: .destructive) {
                    showingClearConfirm = true
                }
                .disabled(trashed.isEmpty)
            }
        }
        .onAppear {
            TrashHelper.purgeExpired(context: modelContext)
        }
        // GH346：清空／逐筆兩個 confirmationDialog 掛同一 view，
        // SwiftUI 只呈現一個，逐筆永久刪除撳咗 dialog 冇出現
        // （run346 CRUD 1028/1029）。合併做一個，標題／掣按
        // showingClearConfirm 定 deleteTarget 切換。
        .confirmationDialog(
            showingClearConfirm
                ? AppLanguage.text("永久刪除全部？", "Delete everything permanently?", code: appLanguage)
                : AppLanguage.text("永久刪除呢筆？", "Delete this transaction permanently?", code: appLanguage),
            isPresented: Binding(
                get: { showingClearConfirm || deleteTarget != nil },
                set: { if !$0 { showingClearConfirm = false; deleteTarget = nil } }
            )
        ) {
            if showingClearConfirm {
                Button(AppLanguage.text("全部永久刪除", "Delete all permanently", code: appLanguage), role: .destructive) {
                    permanentlyDelete(trashed)
                }
            } else {
                Button(AppLanguage.text("永久刪除", "Delete permanently", code: appLanguage), role: .destructive) {
                    if let transaction = deleteTarget {
                        permanentlyDelete([transaction])
                    }
                    deleteTarget = nil
                }
                .accessibilityIdentifier("trashPermanentDeleteConfirmButton")
            }
            Button(AppLanguage.text("取消", "Cancel", code: appLanguage), role: .cancel) { deleteTarget = nil }
                // GH353：dialog 標題唔暴露做 staticText（run353
                // 兩次等標題都等唔到，但確認掣 identifier 撳到、
                // 真係刪到），取消掣加 identifier 俾 UI test
                // 直接鎖定，唔靠標題／label scan 估 dialog 開咗未。
                .accessibilityIdentifier("trashPermanentDeleteCancelButton")
        } message: {
            Text(AppLanguage.text("刪除咗就還原唔返。", "This cannot be undone.", code: appLanguage))
        }
        .alert(AppLanguage.text("儲存唔到", "Couldn't save", code: appLanguage), isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button(AppLanguage.text("好", "OK"), role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }
}
