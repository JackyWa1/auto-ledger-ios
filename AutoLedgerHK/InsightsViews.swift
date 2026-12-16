import SwiftUI

// MARK: - Meowneys v4.1.16 洞察元件
//
// 內容：支出／收入趨勢圖（股票圖式折線＋面積）、商戶排行榜（金銀銅頒獎台）、
// AI 每週慳錢卡（全本機計算，唔上網）、預算日／週／月。
//
// 共通規則：
// - 只計已確認（status == .confirmed）、未入垃圾桶（!isTrashed）、
//   方向係支出或收入嘅交易；轉帳唔計。
// - 金額一律經 FeatureStore.convertedMinor(for:) 換算做顯示貨幣先加總，
//   顯示經 FeatureStore.maskedBalanceText，隱藏結餘時自動變「****」。
// - 版面全流動闊度（maxWidth: .infinity），冇固定闊度，
//   Duo 摺合（466pt）／展開（669pt）／細屏（375pt）都唔橫向溢出。

// MARK: - 趨勢純邏輯

/// 趨勢圖粒度：日 = 最近 30 日逐日、週 = 最近 12 週逐週（週一至週日）、
/// 月 = 最近 12 個月逐月。
enum TrendGranularity: String, CaseIterable, Identifiable {
    case day
    case week
    case month

    var id: String { rawValue }

    /// 一個窗口有幾多個 bucket。
    var bucketCount: Int {
        switch self {
        case .day: return 30
        case .week: return 12
        case .month: return 12
        }
    }

    var label: String {
        switch self {
        case .day: return AppLanguage.text("日", "Day")
        case .week: return AppLanguage.text("週", "Week")
        case .month: return AppLanguage.text("月", "Month")
        }
    }

    /// 平均數嘅單位講法，例如「每日平均」。
    var averageLabel: String {
        switch self {
        case .day: return AppLanguage.text("每日平均", "Daily avg")
        case .week: return AppLanguage.text("每週平均", "Weekly avg")
        case .month: return AppLanguage.text("每月平均", "Monthly avg")
        }
    }

    var windowDescription: String {
        switch self {
        case .day: return AppLanguage.text("30 日", "30 days")
        case .week: return AppLanguage.text("12 週", "12 weeks")
        case .month: return AppLanguage.text("12 個月", "12 months")
        }
    }
}

/// 趨勢圖一個 bucket（一段期間嘅總額）。
struct TrendBucket: Identifiable, Equatable {
    /// 窗口內位置，0 = 最舊，bucketCount - 1 = 最新。
    var index: Int
    /// 期間起點（含）。
    var start: Date
    /// 期間終點（不含）。
    var end: Date
    /// 期間總額（顯示貨幣 minor units，正數）。
    var totalMinor: Int
    /// 期間交易筆數。
    var count: Int
    /// Round78 fuzz6：未飽和 Double 總額。totalMinor 飽和
    /// 之後兩個 bucket 真額差一倍都同 Int.max，圖表等高、
    /// 平均／最高揀錯；比例一律跟呢個計。
    var doubleTotalMinor: Double? = nil

    var id: Int { index }
    var effectiveDoubleTotal: Double {
        doubleTotalMinor ?? Double(totalMinor)
    }
}

/// 趨勢窗口嘅彙總數字。
struct TrendSummary: Equatable {
    var totalMinor: Int
    /// 每個 bucket 平均（total / bucketCount，四捨五入）。
    var averageMinor: Int
    /// Round78 fuzz6：未飽和平均（平均線比例用）。
    var doubleAverageMinor: Double? = nil
    var effectiveDoubleAverage: Double {
        doubleAverageMinor ?? Double(averageMinor)
    }
    /// 最大嗰個 bucket；同額（包括全零）取最早嗰個，結果穩定。
    var maxBucket: TrendBucket?
}

/// 趨勢分桶純邏輯：唔掂 UI、唔上網，輸入輸出都係值型別，方便單元測試。
/// 交易版本只係將 LedgerTransaction 映射做 Entry 再交俾純邏輯核心。
enum TrendCalculator {

    /// 純邏輯核心嘅輸入：一筆已換算金額＋日期。
    struct Entry: Equatable {
        var date: Date
        var minor: Int
    }

    /// 週一做一週起點。
    static func mondayOfWeek(containing date: Date, calendar: Calendar = .current) -> Date {
        // Round206 fuzz：NaN／inf 日期（損壞備份／直入）以前
        // 週起點跟住 NaN，趨勢／預算／每週卡窗口全部對唔上
        // 任何交易靜靜變零；壞值跌今日嗰週，同 web mondayOf
        // round206 一把尺。
        let date = date.timeIntervalSinceReferenceDate.isFinite
            ? date : Date()
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day) // 1 = 星期日
        let daysFromMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: day) ?? day
    }

    /// 窗口第一個 bucket 嘅起點。
    /// - windowOffset: 0 = 而家嗰個窗口，-1 = 上一個窗口，依此類推。
    ///   正數一律夾到 0，窗口永遠唔會去到未來。
    static func windowStart(
        granularity: TrendGranularity,
        windowOffset: Int,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        // Overnight round34 fuzz：極端負 offset 乘 bucketCount
        // 會 Int overflow crash；窗口最多去返 1200 個（月粒度
        // =100 年），再舊都冇數據意義。
        let offset = max(-1200, min(0, windowOffset))
        // Round210 fuzz：referenceDate NaN／inf 以前日粒度
        // startOfDay 跟住 NaN、月粒度 components 全 nil，
        // 趨勢窗口成個 NaN 靜靜變零（週粒度 mondayOfWeek
        // round206 已修、日／月漏咗）；壞值跌今日窗口。
        let referenceDate =
            referenceDate.timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        switch granularity {
        case .day:
            let today = calendar.startOfDay(for: referenceDate)
            let windowEndDay = calendar.date(byAdding: .day, value: offset * granularity.bucketCount, to: today) ?? today
            return calendar.date(byAdding: .day, value: -(granularity.bucketCount - 1), to: windowEndDay) ?? windowEndDay
        case .week:
            let monday = mondayOfWeek(containing: referenceDate, calendar: calendar)
            let windowEndMonday = calendar.date(byAdding: .day, value: offset * granularity.bucketCount * 7, to: monday) ?? monday
            return calendar.date(byAdding: .day, value: -(granularity.bucketCount - 1) * 7, to: windowEndMonday) ?? windowEndMonday
        case .month:
            let components = calendar.dateComponents([.year, .month], from: referenceDate)
            let firstOfMonth = calendar.date(from: components) ?? calendar.startOfDay(for: referenceDate)
            let windowEndMonth = calendar.date(byAdding: .month, value: offset * granularity.bucketCount, to: firstOfMonth) ?? firstOfMonth
            return calendar.date(byAdding: .month, value: -(granularity.bucketCount - 1), to: windowEndMonth) ?? windowEndMonth
        }
    }

    /// 第 index 個 bucket 嘅 [start, end)。
    static func bucketRange(
        granularity: TrendGranularity,
        windowStart: Date,
        index: Int,
        calendar: Calendar = .current
    ) -> (start: Date, end: Date) {
        // Round218 fuzz：windowStart 非有限直入以前
        // calendar 加法回 nil 跌返原 NaN，bucket start／end
        // 成個 NaN 標籤／入桶全錯（windowStart() round210
        // 已守、bucketRange 直入漏咗）；壞值跌今日起點。
        let windowStart = windowStart
            .timeIntervalSinceReferenceDate.isFinite
            ? windowStart : calendar.startOfDay(for: Date())
        // Overnight round34：index 極端值乘 7 overflow crash，夾住。
        let index = max(-12000, min(12000, index))
        switch granularity {
        case .day:
            let start = calendar.date(byAdding: .day, value: index, to: windowStart) ?? windowStart
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
            return (start, end)
        case .week:
            let start = calendar.date(byAdding: .day, value: index * 7, to: windowStart) ?? windowStart
            let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
            return (start, end)
        case .month:
            let start = calendar.date(byAdding: .month, value: index, to: windowStart) ?? windowStart
            let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
            return (start, end)
        }
    }

    /// 純邏輯核心：將 entries 分入窗口嘅 buckets。
    /// 窗口以外（太舊或未來）嘅 entry 一律唔計。
    static func buckets(
        entries: [Entry],
        granularity: TrendGranularity,
        windowOffset: Int = 0,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [TrendBucket] {
        let count = granularity.bucketCount
        let start = windowStart(
            granularity: granularity,
            windowOffset: windowOffset,
            referenceDate: referenceDate,
            calendar: calendar
        )
        guard count > 0 else { return [] }
        // Round78 fuzz6：Double 累計——飽和 Int 逐筆加次序
        // 依賴（封頂額加退款排邊度 bucket 總額就唔同）。
        var totals = [Double](repeating: 0, count: count)
        var counts = [Int](repeating: 0, count: count)

        // PerfRound4：bucket 邊界一次過計好（count+1 個日期），
        // 每筆 entry 用二分搜尋入桶。以前每筆做 dateComponents＋
        // startOfDay＋bucketRange（兩次 calendar 加法），5000 筆即係
        // 約 2 萬次 Calendar 運算，仲要 body 每重算一次再嚟。
        // 邊界語意不變：[start, end)，窗口外唔計；用真實邊界入桶
        // 亦唔再受日光節約令日數差走樣影響（舊版嗰種情況會漏計）。
        var boundaries: [Date] = []
        boundaries.reserveCapacity(count + 1)
        for index in 0..<count {
            boundaries.append(bucketRange(
                granularity: granularity, windowStart: start,
                index: index, calendar: calendar).start)
        }
        boundaries.append(bucketRange(
            granularity: granularity, windowStart: start,
            index: count - 1, calendar: calendar).end)

        for entry in entries {
            guard entry.date >= boundaries[0],
                  entry.date < boundaries[count] else { continue }
            // 二分搜尋：搵最大嘅 index 令 boundaries[index] <= entry.date。
            var low = 0
            var high = count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if boundaries[mid] <= entry.date {
                    low = mid
                } else {
                    high = mid - 1
                }
            }
            totals[low] += Double(entry.minor)
            counts[low] += 1
        }

        return (0..<count).map { index in
            TrendBucket(
                index: index,
                start: boundaries[index],
                end: boundaries[index + 1],
                totalMinor: FeatureStore.saturatingInt(
                    fromDouble: totals[index]),
                count: counts[index],
                doubleTotalMinor: totals[index]
            )
        }
    }

    /// 交易版本：只計已確認、未入垃圾桶、指定方向（支出／收入）嘅交易，
    /// 金額經 FeatureStore.convertedMinor(for:) 換算做顯示貨幣。
    static func buckets(
        transactions: [LedgerTransaction],
        granularity: TrendGranularity,
        direction: TransactionDirection,
        windowOffset: Int = 0,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [TrendBucket] {
        let entries = transactions.compactMap { transaction -> Entry? in
            guard transaction.status == .confirmed,
                  !transaction.isTrashed,
                  transaction.direction == direction else { return nil }
            return Entry(date: transaction.createdAt, minor: FeatureStore.convertedMinor(for: transaction))
        }
        return buckets(
            entries: entries,
            granularity: granularity,
            windowOffset: windowOffset,
            referenceDate: referenceDate,
            calendar: calendar
        )
    }

    static func summary(of buckets: [TrendBucket]) -> TrendSummary {
        // Round78 fuzz6：總額／平均／最高全部跟未飽和
        // Double——以前 total 飽和逐 bucket 加，退款 bucket
        // 排尾同排頭總額唔同；最高同額飽和跟次序揀。
        // Round186 fuzz：一個 bucket doubleTotal 損壞成 NaN
        // 以前毒死成個總額／平均（saturatingInt(NaN)=0，
        // 其他 bucket 有數都出 0），maxBucket 首項係 NaN
        // 嗰陣比較永遠 false 揀唔走。同 CategoryBudgets
        // round178 NaN 守衛一把尺：NaN 當 0，±inf 照飽和。
        let sanitized: (TrendBucket) -> Double = {
            // Round198 fuzz：+inf 同 -inf bucket 並存以前
            // doubleTotal=inf+(-inf)=NaN，總額飽和做 0、
            // doubleAverage 出 NaN（平均線比例跟住爛），
            // 有限 bucket 都救唔返。同 totals round190
            // 一把尺只夾 ±inf 到 ±Int.max 量級，有限
            // 大額照留，單邊 inf 照飽和 Int.max。
            if $0.effectiveDoubleTotal.isNaN { return 0 }
            if $0.effectiveDoubleTotal == .infinity {
                return Double(Int.max)
            }
            if $0.effectiveDoubleTotal == -.infinity {
                return Double(Int.min)
            }
            return $0.effectiveDoubleTotal
        }
        let doubleTotal = buckets.reduce(0.0) {
            $0 + sanitized($1)
        }
        let total = FeatureStore.saturatingInt(fromDouble: doubleTotal)
        // Overnight round22：total 飽和到 Int.max 嗰陣
        // Double(total) 係 2^63，Int() overflow crash，
        // 經 saturatingInt 夾返。Round58 fuzz4：平均唔好用飽和
        // total 做分子——兩個 Int.max bucket 平均以前出 Int.max/2，
        // 同佔比 round34 同一類錯；逐 bucket Double 加總先除。
        let doubleAverage = buckets.isEmpty
            ? 0.0
            : doubleTotal / Double(buckets.count)
        let average = FeatureStore.saturatingInt(
            fromDouble: doubleAverage)
        // Round 8：同額取最早嗰個 bucket（舊註解寫全零回最後一個，同實際行為不符）。
        var maxBucket: TrendBucket? = nil
        for bucket in buckets {
            if let current = maxBucket {
                if sanitized(bucket) > sanitized(current) {
                    maxBucket = bucket
                }
            } else {
                maxBucket = bucket
            }
        }
        return TrendSummary(
            totalMinor: total, averageMinor: average,
            doubleAverageMinor: doubleAverage, maxBucket: maxBucket)
    }
}

// MARK: - 預算純邏輯

/// 預算日／週／月純邏輯。
///
/// 公式（同畫面顯示一致）：
/// - 月預算 = UserDefaults「monthlyBudgetHKD」（港幣），換算做顯示貨幣。
/// - 週預算 = 月預算 × 7 ÷ 本月日數。
/// - 日預算 = (月預算 − 本月已花) ÷ 剩餘日數（連今日在內）。
///   超支時剩餘係負數，日預算跟住係負數，畫面會標示已超支。
enum BudgetCalculator {

    struct Result: Equatable {
        /// 月預算（顯示貨幣 minor units）。
        var monthlyBudgetMinor: Int
        /// 週預算 = 月預算 × 7 ÷ 本月日數（四捨五入）。
        var weeklyBudgetMinor: Int
        /// 日預算 = 剩餘 ÷ 剩餘日數連今日（四捨五入，可為負數）。
        var dailyBudgetMinor: Int
        /// 本月已花（支出）。
        var monthSpentMinor: Int
        /// 本週（週一至今日）已花。
        var weekSpentMinor: Int
        /// 今日已花。
        var todaySpentMinor: Int
        /// 月預算剩餘 = 月預算 − 本月已花（可為負數）。
        var remainingMinor: Int
        /// 本月總日數。
        var daysInMonth: Int
        /// 剩餘日數，連今日在內（最少 1）。
        var remainingDaysIncludingToday: Int
        /// Round91 fuzz7：未飽和已花（percent／進度用）。
        /// Round78 只將 double 本月已花用喺剩額／日預算，
        /// 冇存入 Result——卡面三行 percent 用飽和 Int
        /// 除預算，已花真額 >Int.max 嗰陣 percent 俾夾細
        /// 好多倍，同剩額嗰邊對唔上。
        var doubleMonthSpentMinor: Double? = nil
        var doubleWeekSpentMinor: Double? = nil
        var doubleTodaySpentMinor: Double? = nil

        var effectiveDoubleMonthSpent: Double {
            doubleMonthSpentMinor ?? Double(monthSpentMinor)
        }
        var effectiveDoubleWeekSpent: Double {
            doubleWeekSpentMinor ?? Double(weekSpentMinor)
        }
        var effectiveDoubleTodaySpent: Double {
            doubleTodaySpentMinor ?? Double(todaySpentMinor)
        }
        var isOverBudget: Bool { remainingMinor < 0 }
        var hasBudget: Bool { monthlyBudgetMinor > 0 }
    }

    /// 純邏輯核心：俾齊數字就計，唔掂 UserDefaults／交易。
    static func calculate(
        monthlyBudgetMinor: Int,
        monthSpentMinor: Int,
        weekSpentMinor: Int,
        todaySpentMinor: Int,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        // Round78 fuzz6：交易版傳未飽和本月已花——已花真額
        // 超過 Int.max 嗰陣剩額／日預算跟飽和值計會少扣一大截。
        doubleMonthSpentMinor: Double? = nil,
        // Round91 fuzz7：週／今日未飽和已花一齊傳，存入
        // Result 俾卡面 percent 用（理由見 Result）。
        doubleWeekSpentMinor: Double? = nil,
        doubleTodaySpentMinor: Double? = nil
    ) -> Result {
        // Round214 fuzz：referenceDate 非有限以前
        // daysInMonth 跌 30、dayOfMonth 壞值令剩餘日數
        // 亂、週窗口 mondayOfWeek round206 跌今日但
        // 月份日數跟 NaN，兩邊對唔上；壞值跌今日。
        let referenceDate = referenceDate
            .timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        // Overnight round34：負月預算（損壞 defaults／備份）以前
        // 計出負週／日預算兼 remaining 更負；冇預算就係 0。
        let monthlyBudgetMinor = max(0, monthlyBudgetMinor)
        // Round142 fuzz：未飽和已花 NaN 以前令 remaining／
        // 日預算變 0、percent 出「nan%」、超支判斷當冇事；
        // inf 就 percent 出「inf%」。NaN 跌返飽和 Int 已花，
        // ±inf 夾 Int.max 量級。
        // Round150 fuzz：有限但 >Int.max 嘅真額（round146
        // 92,300 筆封頂額嗰種）以前一齊夾走，日預算每日要
        // 慳返嘅數少一半、percent 夾細，同 round78/91
        // 「未飽和跟真額」原則打架。有限照留，顯示先飽和。
        func sanitizedSpent(_ value: Double?,
                            fallback: Int) -> Double {
            guard let value, !value.isNaN else {
                return Double(fallback)
            }
            if value == .infinity { return Double(Int.max) }
            if value == -.infinity { return Double(Int.min) }
            return value
        }
        let doubleMonthSpentMinor = sanitizedSpent(
            doubleMonthSpentMinor, fallback: monthSpentMinor)
        let doubleWeekSpentMinor = sanitizedSpent(
            doubleWeekSpentMinor, fallback: weekSpentMinor)
        let doubleTodaySpentMinor = sanitizedSpent(
            doubleTodaySpentMinor, fallback: todaySpentMinor)
        let daysInMonth = calendar.range(of: .day, in: .month, for: referenceDate)?.count ?? 30
        let dayOfMonth = calendar.component(.day, from: referenceDate)
        let remainingDays = max(1, daysInMonth - dayOfMonth + 1)
        let remaining = FeatureStore.saturatingInt(
            fromDouble: Double(monthlyBudgetMinor)
                - doubleMonthSpentMinor)
        // Overnight round5 (Part C C8)：週預算逐日按嗰日所屬月份
        // 日數攤分（月預算 ÷ 該月日數 × 7 日加總）。以前成週用
        // 今日月份日數：跨月嗰週（例如 1/29 週一至 2/4）分子
        // weekSpent 包 1 月日子，分母用 2 月 28 日，兩邊唔同月，
        // 週預算系統性偏高／偏低。週內同一月份嗰陣同舊公式等值。
        let weekStart = TrendCalculator.mondayOfWeek(
            containing: referenceDate, calendar: calendar)
        var weeklyExact = 0.0
        for offset in 0..<7 {
            guard let day = calendar.date(
                byAdding: .day, value: offset, to: weekStart) else { continue }
            let monthDays = calendar.range(
                of: .day, in: .month, for: day)?.count ?? daysInMonth
            if monthDays > 0 {
                weeklyExact += Double(monthlyBudgetMinor) / Double(monthDays)
            }
        }
        // Overnight round22：極端預算／已花令 weeklyExact／
        // daily 超出 Int 範圍嗰陣 Int() crash；經
        // saturatingInt 夾返（正常預算不變）。
        let weekly = FeatureStore.saturatingInt(fromDouble: weeklyExact)
        // 日預算跟未飽和剩額除——remaining 飽和咗再除，
        // 超支真額大嗰陣每日要慳返嘅數俾夾細。
        let daily = FeatureStore.saturatingInt(
            fromDouble: (Double(monthlyBudgetMinor)
                - doubleMonthSpentMinor)
                / Double(remainingDays))
        return Result(
            monthlyBudgetMinor: monthlyBudgetMinor,
            weeklyBudgetMinor: weekly,
            dailyBudgetMinor: daily,
            monthSpentMinor: monthSpentMinor,
            weekSpentMinor: weekSpentMinor,
            todaySpentMinor: todaySpentMinor,
            remainingMinor: remaining,
            daysInMonth: daysInMonth,
            remainingDaysIncludingToday: remainingDays,
            doubleMonthSpentMinor: doubleMonthSpentMinor,
            doubleWeekSpentMinor: doubleWeekSpentMinor,
            doubleTodaySpentMinor: doubleTodaySpentMinor
        )
    }

    /// 交易版本：月預算讀 UserDefaults「monthlyBudgetHKD」再換算顯示貨幣；
    /// 已花只計已確認、未入垃圾桶嘅支出。
    static func calculate(
        transactions: [LedgerTransaction],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Result {
        // Round214：同純邏輯版一把尺，壞 referenceDate
        // 跌今日，唔好 monthStart 跌 todayStart 但
        // weekStart／todayStart 跟 NaN 各行各路。
        let referenceDate = referenceDate
            .timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        // Round7：共用 budgetDisplayMinor（四捨五入＋封頂）——以前
        // 損壞備份嘅天文數字預算會令 Int() 溢出 crash 統計頁。
        let monthlyBudgetMinor = FeatureStore.budgetDisplayMinor(hkd: budgetHKD)

        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        let weekStart = TrendCalculator.mondayOfWeek(containing: referenceDate, calendar: calendar)
        let monthComponents = calendar.dateComponents([.year, .month], from: referenceDate)
        let monthStart = calendar.date(from: monthComponents) ?? todayStart
        let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart

        // Round78 fuzz6：Double 累計——飽和 Int 逐筆加次序
        // 依賴（封頂額＋退款排邊度已花就唔同，round22 只
        // 防 crash 冇防次序）。顯示先 saturatingInt 夾返。
        var monthSpent = 0.0
        var weekSpent = 0.0
        var todaySpent = 0.0
        for transaction in transactions {
            guard transaction.status == .confirmed,
                  !transaction.isTrashed,
                  transaction.direction == .expense else { continue }
            // Round136 效能：只換算入到今月／今週／今日嘅
            // 支出，成個歷史舊支出唔好逐筆 convertedMinor。
            // P1: future-dated rows must not hijack budget spent.
            let inMonth = transaction.createdAt >= monthStart
                && transaction.createdAt < nextMonthStart
                && transaction.createdAt <= referenceDate
            let inWeek = transaction.createdAt >= weekStart
                && transaction.createdAt < tomorrowStart
                && transaction.createdAt <= referenceDate
            let inToday = transaction.createdAt >= todayStart
                && transaction.createdAt < tomorrowStart
            guard inMonth || inWeek || inToday else { continue }
            let minor = Double(FeatureStore.convertedMinor(for: transaction))
            if inMonth { monthSpent += minor }
            if inWeek { weekSpent += minor }
            if inToday { todaySpent += minor }
        }

        return calculate(
            monthlyBudgetMinor: monthlyBudgetMinor,
            monthSpentMinor: FeatureStore.saturatingInt(fromDouble: monthSpent),
            weekSpentMinor: FeatureStore.saturatingInt(fromDouble: weekSpent),
            todaySpentMinor: FeatureStore.saturatingInt(fromDouble: todaySpent),
            referenceDate: referenceDate,
            calendar: calendar,
            doubleMonthSpentMinor: monthSpent,
            doubleWeekSpentMinor: weekSpent,
            doubleTodaySpentMinor: todaySpent
        )
    }

    /// 進度比例（0...1 夾好俾進度條用；預算 ≤ 0 而已花 >0 填滿，見下）。
    static func progressFraction(spentMinor: Int, budgetMinor: Int) -> Double {
        progressFraction(
            doubleSpentMinor: Double(spentMinor),
            budgetMinor: budgetMinor)
    }

    /// Round91 fuzz7：未飽和已花版——飽和 Int 除預算
    /// 嗰陣 percent／進度俾夾細（進度條本身夾 1 睇唔出，
    /// percent 文字同 80% 顏色門檻要跟真額）。
    static func progressFraction(
        doubleSpentMinor: Double, budgetMinor: Int
    ) -> Double {
        // Round150 fuzz：+inf 已花以前回 0（條空咗扮未用），
        // 爆晒應該填滿；NaN／-inf 先回 0。
        // Round162 fuzz：預算啱啱 0（已花＝月預算令日預算
        // 歸零／週預算捨入做 0）但已花 >0 以前回 0，條
        // 空咗扮未用（web round154 零 cap 已填滿、負預算
        // budgetRow 一早填滿，唯獨零漏咗）。cap ≤0 而
        // 已花 >0 即爆晒填滿；已花 ≤0 先回 0。
        guard !doubleSpentMinor.isNaN else { return 0 }
        guard budgetMinor > 0 else {
            return doubleSpentMinor > 0 ? 1 : 0
        }
        if doubleSpentMinor == .infinity { return 1 }
        return min(1.0, max(
            0.0, doubleSpentMinor / Double(budgetMinor)))
    }

    /// Round166 fuzz：預算行超支色判定。以前 budgetMinor
    /// <= 0 一律紅——日預算啱啱歸零、今日未花（或者淨
    /// 退款）嗰陣條空咗但顏色紅，睇落似爆晒。負預算
    /// （本月已超支）照紅；零預算要已花 >0 先紅；正預算
    /// 已花 >= 預算（100%）紅，同舊行為一致。NaN 唔紅。
    static func isOverCap(
        doubleSpentMinor: Double, budgetMinor: Int
    ) -> Bool {
        guard !doubleSpentMinor.isNaN else { return false }
        if budgetMinor < 0 { return true }
        if budgetMinor == 0 { return doubleSpentMinor > 0 }
        return doubleSpentMinor >= Double(budgetMinor)
    }

    /// Round170 fuzz：預算使用 % 文字共用一把尺。AI hero
    /// round154 已夾 0...Int.max（淨退款負 %／有限大額除
    /// 細預算 inf%），但同一版 stat card「預算使用」漏咗，
    /// 照出「-13%」／「inf%」。NaN 當 0、預算 <=0 回 0
    /// （caller 出「未設定」），同分類預算 percent 一把尺。
    static func usedPercent(
        doubleSpentMinor: Double, budgetMinor: Int
    ) -> Double {
        guard budgetMinor > 0,
              !doubleSpentMinor.isNaN else { return 0 }
        return max(0, min(
            doubleSpentMinor / Double(budgetMinor) * 100.0,
            Double(Int.max)))
    }
}

// MARK: - 共用小元件（本檔專用）

private struct InsightsCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(Theme.border, lineWidth: 1)
        }
    }
}

private struct InsightsCardTitle: View {
    var title: String
    var subtitle: String? = nil
    var systemImage: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// 流動闊度嘅膠囊選擇器（粒度／方向共用）。
private struct InsightsPillSelector<Option: Hashable>: View {
    var options: [(value: Option, label: String)]
    @Binding var selection: Option

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selection = option.value
                    }
                } label: {
                    Text(option.label)
                        .font(.subheadline.weight(selection == option.value ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selection == option.value ? Theme.accent.opacity(0.22) : Color.clear)
                        .foregroundStyle(selection == option.value ? Theme.text : Theme.secondaryText)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option.value ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(Theme.cardLight)
        .clipShape(Capsule())
    }
}

// MARK: - 支出／收入趨勢圖

/// 股票圖式趨勢卡：折線＋漸變面積、平均虛線、總數／平均／最高、
/// 撳點睇詳情、左右掃切換窗口（唔會去到未來）。
/// 隱藏結餘開咗嗰陣條線壓平做水平線，金額全部遮罩。
struct SpendingTrendCardView: View {
    var transactions: [LedgerTransaction]
    /// 撳中某個 bucket 嗰陣通知上層（可選）。
    var onSelectBucket: ((TrendBucket) -> Void)? = nil

    @State private var granularity: TrendGranularity = .day
    @State private var direction: TransactionDirection = .expense
    /// 0 = 而家窗口，負數 = 之前窗口；永遠 ≤ 0。
    @State private var windowOffset = 0
    @State private var selectedIndex: Int? = nil
    /// 掃嗰陣嘅視覺位移（只郁畫面，唔改數據），放手彈返 0。
    @State private var dragOffset: CGFloat = 0

    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // Round13：X 軸標籤以前固定 offset 18／預留 20pt，AX 字級標籤
    // 高過預留位會同下面內容重疊。預留位跟 caption2 字級放大。
    @ScaledMetric(relativeTo: .caption2) private var axisLabelSpace: CGFloat = 20

    private var lineColor: Color {
        direction == .income ? Theme.income : Theme.expense
    }

    var body: some View {
        // PerfRound4：buckets／summary 以前係 computed var，body 入面
        // 每引用一次就全表重掃一次（標題、圖、點、軸、統計加埋十幾次，
        // 拖圖嗰陣 body 連續重算）。而家計一次，傳俾各子 view。
        let buckets = TrendCalculator.buckets(
            transactions: transactions,
            granularity: granularity,
            direction: direction,
            windowOffset: windowOffset
        )
        let summary = TrendCalculator.summary(of: buckets)
        let selectedBucket: TrendBucket? = selectedIndex.flatMap {
            buckets.indices.contains($0) ? buckets[$0] : nil
        }
        return InsightsCard {
            InsightsCardTitle(
                title: direction == .income
                    ? AppLanguage.text("收入趨勢", "Income trend")
                    : AppLanguage.text("支出趨勢", "Spending trend"),
                subtitle: windowRangeText(buckets: buckets),
                systemImage: "chart.line.uptrend.xyaxis"
            )

            // Round13：AX 字級下兩排 pill 並排會截斷標籤，改疊直。
            let selectorLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            selectorLayout {
                InsightsPillSelector(
                    options: TrendGranularity.allCases.map { (value: $0, label: $0.label) },
                    selection: $granularity
                )
                InsightsPillSelector(
                    options: [
                        (value: TransactionDirection.expense, label: AppLanguage.text("支出", "Expense")),
                        (value: TransactionDirection.income, label: AppLanguage.text("收入", "Income"))
                    ],
                    selection: $direction
                )
            }

            windowControls

            chart(buckets: buckets, summary: summary)
                .offset(x: dragOffset)
                .clipped()

            if let bucket = selectedBucket {
                selectedDetail(bucket)
            }

            statsRow(summary: summary)
        }
        .onChange(of: granularity) { _, _ in
            // 換粒度即返去而家窗口，唔好留住舊偏移令人困惑。
            windowOffset = 0
            selectedIndex = nil
        }
        .onChange(of: direction) { _, _ in
            selectedIndex = nil
        }
    }

    // MARK: 窗口控制

    private var windowControls: some View {
        HStack(spacing: 8) {
            Button {
                moveWindow(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text)
            .accessibilityLabel(AppLanguage.text("上一個窗口", "Previous window"))

            VStack(spacing: 1) {
                Text(windowOffset == 0
                    ? AppLanguage.text("最近 \(granularity.windowDescription)", "Last \(granularity.windowDescription)")
                    : AppLanguage.text("之前 \(abs(windowOffset)) 個窗口", "\(abs(windowOffset)) window(s) ago"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(AppLanguage.text("左右掃圖表都可以切換", "Swipe the chart to switch"))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)

            Button {
                moveWindow(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text)
            .disabled(windowOffset >= 0)
            .opacity(windowOffset >= 0 ? 0.3 : 1)
            .accessibilityLabel(AppLanguage.text("下一個窗口", "Next window"))
        }
    }

    private func moveWindow(by delta: Int) {
        // 夾住上限 0：唔俾去未來窗口。Round67 fuzz5：下限夾
        // -1200 同 TrendCalculator.windowStart 一致——以前
        // offset 可以去到 -5000，標籤寫「之前 5000 個窗口」
        // 但圖表停喺 -1200 嗰個窗口，兩邊對唔上。
        let next = max(-1200, min(0, windowOffset + delta))
        guard next != windowOffset else { return }
        withAnimation(.easeInOut(duration: 0.22)) {
            windowOffset = next
            selectedIndex = nil
        }
    }

    private func windowRangeText(buckets: [TrendBucket]) -> String {
        guard let first = buckets.first, let last = buckets.last else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "zh_HK")
        formatter.dateFormat = granularity == .month ? "yyyy/M" : "yyyy/M/d"
        // last.end 係不含，顯示用最後一日。
        let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: last.end) ?? last.start
        return formatter.string(from: first.start) + " – " + formatter.string(from: lastDay)
    }

    // MARK: 圖表

    private func chart(buckets: [TrendBucket], summary: TrendSummary) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            let points = chartPoints(buckets: buckets, summary: summary, in: size)
            ZStack(alignment: .topLeading) {
                gridlines(in: size)
                areaPath(points: points, in: size)
                    .fill(
                        LinearGradient(
                            colors: [lineColor.opacity(0.38), lineColor.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                averageLine(summary: summary, in: size)
                linePath(points: points)
                    .stroke(lineColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                pointDots(points: points, summary: summary)
                // Round67 fuzz5：總額 0 唔等於冇記錄——支出退款
                // 相抵（+100/-100）以前照寫「未有記錄」。
                if buckets.allSatisfy({ $0.count == 0 }) {
                    Text(AppLanguage.text("呢段期間未有記錄", "No records in this window"))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                selectNearestPoint(buckets: buckets, atX: location.x, width: size.width)
            }
            .simultaneousGesture(swipeGesture)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityChartLabel(summary: summary))
            .accessibilityHint(AppLanguage.text("撳圖表睇嗰段詳情，左右掃切換窗口；亦可以用上一個／下一個窗口掣", "Tap the chart for that period's detail, or swipe to change window; the previous and next window buttons do the same"))
        }
        .frame(height: 190)
        .overlay(alignment: .topLeading) {
            // Y 軸最高值標籤。
            Text(FeatureStore.maskedBalanceText(summary.maxBucket?.totalMinor ?? 0))
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 2)
        }
        .overlay(alignment: .bottom) {
            xAxisLabels(buckets: buckets)
                .offset(y: axisLabelSpace - 2)
        }
        .padding(.bottom, axisLabelSpace)
    }

    private func accessibilityChartLabel(summary: TrendSummary) -> String {
        let directionText = direction == .income
            ? AppLanguage.text("收入", "income")
            : AppLanguage.text("支出", "spending")
        return AppLanguage.text(
            "\(directionText)趨勢圖，總數 \(FeatureStore.maskedBalanceText(summary.totalMinor))，\(granularity.averageLabel) \(FeatureStore.maskedBalanceText(summary.averageMinor))",
            "\(directionText) trend chart, total \(FeatureStore.maskedBalanceText(summary.totalMinor)), average \(FeatureStore.maskedBalanceText(summary.averageMinor))"
        )
    }

    /// 左右掃：拖嗰陣只郁視覺位移，放手先 snap 去相鄰窗口。
    /// 向右掃 = 睇舊啲（offset -1），向左掃 = 睇新啲（offset +1，夾住 0）。
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                dragOffset = min(80, max(-80, value.translation.width * 0.45))
            }
            .onEnded { value in
                let width = value.translation.width
                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                    dragOffset = 0
                }
                guard abs(width) > 56, abs(width) > abs(value.translation.height) else { return }
                moveWindow(by: width > 0 ? -1 : 1)
            }
    }

    private func selectNearestPoint(buckets: [TrendBucket], atX x: CGFloat, width: CGFloat) {
        guard buckets.count > 1, width > 0 else { return }
        let inset = chartInset
        let plotWidth = max(1, width - inset * 2)
        let ratio = min(1, max(0, (x - inset) / plotWidth))
        let index = Int((ratio * CGFloat(buckets.count - 1)).rounded())
        withAnimation(.easeInOut(duration: 0.15)) {
            selectedIndex = index
        }
        if buckets.indices.contains(index) {
            onSelectBucket?(buckets[index])
        }
    }

    private var chartInset: CGFloat { 8 }
    private var chartTopPadding: CGFloat { 18 }
    private var chartBottomPadding: CGFloat { 10 }

    /// 數據點座標。隱藏結餘時全部壓平去中線，唔洩露走勢形狀。
    private func chartPoints(buckets: [TrendBucket], summary: TrendSummary, in size: CGSize) -> [CGPoint] {
        guard !buckets.isEmpty else { return [] }
        let inset = chartInset
        let plotWidth = max(1, size.width - inset * 2)
        let plotHeight = max(1, size.height - chartTopPadding - chartBottomPadding)
        // Round78 fuzz6：比例跟未飽和 Double——兩 bucket 都
        // 飽和 Int.max 嗰陣以前畫到等高，真額差一倍都唔知。
        let maxValue = max(1.0, summary.maxBucket?.effectiveDoubleTotal ?? 0)
        return buckets.enumerated().map { index, bucket in
            let x = buckets.count == 1
                ? size.width / 2
                : inset + plotWidth * CGFloat(index) / CGFloat(buckets.count - 1)
            let y: CGFloat
            if hideBalances {
                y = chartTopPadding + plotHeight / 2
            } else {
                // Overnight round34：負數 bucket（退款相抵／損壞
                // 數據）ratio 負數令點跌出圖底；夾 0...1。
                let ratio = min(1, max(0, CGFloat(bucket.effectiveDoubleTotal / maxValue)))
                y = chartTopPadding + plotHeight * (1 - ratio)
            }
            return CGPoint(x: x, y: y)
        }
    }

    private func averageY(summary: TrendSummary, in size: CGSize) -> CGFloat {
        let plotHeight = max(1, size.height - chartTopPadding - chartBottomPadding)
        if hideBalances {
            return chartTopPadding + plotHeight / 2
        }
        let maxValue = max(1.0, summary.maxBucket?.effectiveDoubleTotal ?? 0)
        let ratio = min(1, max(0, CGFloat(summary.effectiveDoubleAverage / maxValue)))
        return chartTopPadding + plotHeight * (1 - ratio)
    }

    private func gridlines(in size: CGSize) -> some View {
        Path { path in
            let plotHeight = max(1, size.height - chartTopPadding - chartBottomPadding)
            for step in 0...3 {
                let y = chartTopPadding + plotHeight * CGFloat(step) / 3
                path.move(to: CGPoint(x: chartInset, y: y))
                path.addLine(to: CGPoint(x: size.width - chartInset, y: y))
            }
        }
        .stroke(Theme.border.opacity(0.55), lineWidth: 0.7)
    }

    private func averageLine(summary: TrendSummary, in size: CGSize) -> some View {
        let y = averageY(summary: summary, in: size)
        return Path { path in
            path.move(to: CGPoint(x: chartInset, y: y))
            path.addLine(to: CGPoint(x: size.width - chartInset, y: y))
        }
        .stroke(
            Theme.secondaryText.opacity(0.85),
            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
        )
        .overlay(alignment: .topTrailing) {
            Text(AppLanguage.text("平均", "Avg"))
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .offset(y: y - 14)
        }
    }

    /// Catmull-Rom 平滑折線，控制點 Y 夾喺圖內，唔會 overshoot 落基線下。
    private func linePath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let beforePrevious = points[max(0, index - 2)]
            let afterCurrent = points[min(points.count - 1, index + 1)]
            let control1 = CGPoint(
                x: previous.x + (current.x - beforePrevious.x) / 6,
                y: previous.y + (current.y - beforePrevious.y) / 6
            )
            let control2 = CGPoint(
                x: current.x - (afterCurrent.x - previous.x) / 6,
                y: current.y - (afterCurrent.y - previous.y) / 6
            )
            path.addCurve(to: current, control1: control1, control2: control2)
        }
        return path
    }

    private func areaPath(points: [CGPoint], in size: CGSize) -> Path {
        var path = linePath(points: points)
        guard let first = points.first, let last = points.last else { return path }
        let baseline = size.height - chartBottomPadding
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }

    @ViewBuilder
    private func pointDots(points: [CGPoint], summary: TrendSummary) -> some View {
        ForEach(Array(points.enumerated()), id: \.offset) { index, point in
            let isSelected = selectedIndex == index
            // 點太多嗰陣只畫揀中同最高嗰點，避免成條線變珠鏈。
            if isSelected || index == summary.maxBucket?.index {
                Circle()
                    .fill(isSelected ? Theme.text : lineColor)
                    .overlay {
                        Circle().stroke(lineColor, lineWidth: isSelected ? 2.5 : 1.5)
                    }
                    .frame(width: isSelected ? 11 : 7, height: isSelected ? 11 : 7)
                    .position(point)
            }
        }
        if let selectedIndex, points.indices.contains(selectedIndex) {
            Path { path in
                let x = points[selectedIndex].x
                path.move(to: CGPoint(x: x, y: chartTopPadding))
                path.addLine(to: CGPoint(x: x, y: points[selectedIndex].y))
            }
            .stroke(Theme.secondaryText.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
    }

    private func xAxisLabels(buckets: [TrendBucket]) -> some View {
        HStack {
            Text(bucketShortLabel(buckets.first))
            Spacer()
            Text(bucketShortLabel(buckets.indices.contains(buckets.count / 2) ? buckets[buckets.count / 2] : nil))
            Spacer()
            Text(bucketShortLabel(buckets.last))
        }
        .font(.caption2)
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, chartInset)
    }

    private func bucketShortLabel(_ bucket: TrendBucket?) -> String {
        guard let bucket else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "zh_HK")
        switch granularity {
        case .day:
            formatter.dateFormat = "M/d"
        case .week:
            formatter.dateFormat = "M/d"
        case .month:
            formatter.dateFormat = AppLanguage.isEnglish ? "MMM" : "M月"
        }
        return formatter.string(from: bucket.start)
    }

    private func bucketFullLabel(_ bucket: TrendBucket) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "zh_HK")
        switch granularity {
        case .day:
            // Round7：跟「日期格式」設定。
            return LedgerFormat.dateText(bucket.start)
        case .week:
            formatter.dateFormat = "M/d"
            let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: bucket.end) ?? bucket.start
            return formatter.string(from: bucket.start) + " – " + formatter.string(from: lastDay)
        case .month:
            formatter.dateFormat = AppLanguage.isEnglish ? "MMMM yyyy" : "yyyy年M月"
            return formatter.string(from: bucket.start)
        }
    }

    // MARK: 詳情＋彙總

    private func selectedDetail(_ bucket: TrendBucket) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bucketFullLabel(bucket))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                Text(AppLanguage.text("\(bucket.count) 筆", "\(bucket.count) txn(s)"))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 8)
            Text(FeatureStore.maskedBalanceText(bucket.totalMinor))
                .font(.headline)
                .foregroundStyle(lineColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    selectedIndex = nil
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .foregroundStyle(Theme.secondaryText)
                    // Round16：36pt 細過 HIG 44pt 最小撳位。
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLanguage.text("關閉詳情", "Close detail"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.cardLight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func statsRow(summary: TrendSummary) -> some View {
        HStack(alignment: .top, spacing: 12) {
            statCell(
                title: AppLanguage.text("總數", "Total"),
                value: FeatureStore.maskedBalanceText(summary.totalMinor)
            )
            statCell(
                title: granularity.averageLabel,
                value: FeatureStore.maskedBalanceText(summary.averageMinor)
            )
            statCell(
                title: AppLanguage.text("最高", "Peak"),
                value: FeatureStore.maskedBalanceText(summary.maxBucket?.totalMinor ?? 0),
                caption: summary.maxBucket.map { bucketShortLabel($0) }
            )
        }
    }

    private func statCell(title: String, value: String, caption: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 商戶排行榜

/// 一個商戶嘅排名資料。
struct MerchantRankEntry: Identifiable {
    /// Overnight round34：id 唔可以用顯示名——空名商戶顯示
    /// 「未命名商戶」，同真係叫「未命名商戶」嘅商戶撞 id，
    /// ForEach／sheet 身份混亂。排名用合併 key 做 id。
    var id: String = UUID().uuidString
    var merchant: String
    /// 總額（顯示貨幣 minor units）。
    var totalMinor: Int
    /// 交易筆數。
    var count: Int
    /// 佔全部商戶總額比例 0...1。
    var share: Double
    /// 呢個商戶嘅交易（新至舊），俾詳情 sheet 用。
    var transactions: [LedgerTransaction]
}

/// 商戶排名計算：只計已確認、未入垃圾桶、指定方向嘅交易。
/// Round 8：商戶名 trim 後再按小寫合併——銀行訊息「NETFLIX」、
/// 手動「Netflix」、匯入「 netflix 」係同一商戶，唔可以拆成三名。
/// 顯示名取最常見嘅寫法；同頻優先有小寫字母嘅寫法，再按字典序，結果穩定。
enum MerchantRankingCalculator {
    /// 合併 key：trim + 同搜尋同一套 folding。空名回空字串，
    /// 顯示嗰陣先換做「未命名商戶」。
    /// Overnight round26：以前只 lowercased——全形「ＮＥＴＦＬＩＸ」、
    /// 重音「Café／Cafe」、簡繁「麦当劳／麥當勞」、內部連續空白
    /// 全部拆成唔同商戶，排行榜同搜尋結果對唔上。
    static func merchantKey(_ merchant: String) -> String {
        // Overnight round119 fuzz3：銀行商戶名標點／
        // 公司尾巴（NETFLIX.COM／Netflix Ltd／
        // McDonald's／7-Eleven）以前同手動寫法拆成
        // 唔同商戶，排行榜分兩名、撳入詳情少一半筆。
        // 同訂閱雷達 normalizedMerchant 一把尺：
        // 標點當分隔、剝 com／hk／ltd 等尾巴；
        // 撇號直接剝（McDonald's = McDonalds）。
        // 淨返尾巴本身（商戶真係叫「HK」）就保留。
        let normalized = LedgerSearch.normalized(merchant)
        var scalars: [UnicodeScalar] = []
        for scalar in normalized.unicodeScalars {
            if scalar == "'" || scalar == "\u{2019}" {
                continue
            }
            scalars.append(
                CharacterSet.alphanumerics.contains(scalar)
                    ? scalar : " ")
        }
        let tokens = String(String.UnicodeScalarView(scalars))
            .split(separator: " ")
            .map(String.init)
        let stopwords: Set<String> = [
            "com", "hk", "ltd", "limited", "inc", "co",
            "www", "http", "https"
        ]
        let kept = tokens.filter { !stopwords.contains($0) }
        return (kept.isEmpty ? tokens : kept)
            .joined(separator: " ")
    }

    static func ranking(
        transactions: [LedgerTransaction],
        direction: TransactionDirection = .expense,
        limit: Int = 10
    ) -> [MerchantRankEntry] {
        // Round14：一遍過累計每商戶總額＋grandTotal，唔好以前咁
        // flatMap 全表計一次 convertedMinor、分組再逐筆計第二次，
        // 仲要每個商戶（唔只頭 limit 名）都 sort 成串交易。
        // 而家只有入圍頭 limit 名嘅商戶先 sort 佢嘅交易俾詳情頁用。
        var grouped: [String: [LedgerTransaction]] = [:]
        var variants: [String: [String: Int]] = [:]
        // Round78 fuzz6：Double 累計——飽和 Int 逐筆加次序
        // 依賴（封頂額＋退款排邊度商戶總額／名次就唔同），
        // 兩商戶都飽和 Int.max 嗰陣佔比 50/50、名次跟名。
        var totals: [String: Double] = [:]
        // Overnight round34：grandTotal 用 Double——Int 飽和
        // 加法下兩個 Int.max 商戶各佔 100%（加埋 200%）。
        // Round58：分母改入圍正額商戶總和（下面計）。
        var grandTotal = 0.0
        for transaction in transactions {
            guard transaction.status == .confirmed,
                  !transaction.isTrashed,
                  transaction.direction == direction else { continue }
            // Round58 fuzz4：顯示名剝不可見格式字元＋收合連續空白
            // ——「Net\u{200B}flix」以前同 Netflix 合併咗，但顯示名
            // 照帶零寬／bidi 控制字元，頒獎台同詳情標題俾佢調轉字序。
            let name = LedgerSearch
                .strippingInvisibleFormatCharacters(transaction.merchant)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let key = merchantKey(name)
            grouped[key, default: []].append(transaction)
            let converted = FeatureStore.convertedMinor(for: transaction)
            totals[key, default: 0] += Double(converted)
            if !name.isEmpty {
                variants[key, default: [:]][name, default: 0] += 1
            }
        }
        var ranked: [(key: String, merchant: String, total: Double, count: Int)] = []
        ranked.reserveCapacity(grouped.count)
        for (key, merchantTransactions) in grouped {
            // Round58 fuzz4：總額 <= 0（零額／負額損壞匯入）唔入
            // 排行榜，同 categoryTotals 唔出零額行一致——以前零額
            // 商戶照上頒獎台，負額仲拉低 grandTotal 令第一名佔比
            // 夾到 100%／變 0%，同分類佔比對唔上。
            guard (totals[key] ?? 0) > 0 else { continue }
            let displayName: String
            if key.isEmpty {
                displayName = AppLanguage.text("未命名商戶", "Unnamed merchant")
            } else {
                let counts = variants[key] ?? [:]
                displayName = counts.keys.sorted { lhs, rhs in
                    let lhsCount = counts[lhs] ?? 0
                    let rhsCount = counts[rhs] ?? 0
                    if lhsCount != rhsCount { return lhsCount > rhsCount }
                    let lhsHasLowercase = lhs.contains { $0.isLowercase }
                    let rhsHasLowercase = rhs.contains { $0.isLowercase }
                    if lhsHasLowercase != rhsHasLowercase { return lhsHasLowercase }
                    return lhs < rhs
                }.first ?? key
            }
            ranked.append((
                key: key,
                merchant: displayName,
                total: totals[key] ?? 0,
                count: merchantTransactions.count
            ))
        }
        // 佔比分母 = 入圍商戶正額總和（未飽和 Double）。
        grandTotal = ranked.reduce(0.0) { $0 + $1.total }
        ranked.sort {
            if $0.total != $1.total { return $0.total > $1.total }
            if $0.merchant != $1.merchant { return $0.merchant < $1.merchant }
            // Round58：真商戶叫「未命名商戶」同空名商戶同額同顯示名
            // 嗰陣以前次序跟 Dictionary，次次開頁可能唔同；key 定序。
            return $0.key < $1.key
        }
        return ranked.prefix(max(0, limit)).map { entry in
            MerchantRankEntry(
                id: "merchant:" + entry.key,
                merchant: entry.merchant,
                totalMinor: FeatureStore.saturatingInt(
                    fromDouble: entry.total),
                count: entry.count,
                share: grandTotal > 0 ? min(max(entry.total / grandTotal, 0), 1) : 0,
                transactions: (grouped[entry.key] ?? []).sorted { $0.createdAt > $1.createdAt }
            )
        }
    }
}

/// 商戶排行榜卡：頭三名金銀銅頒獎台，其餘排名列
/// （頭像首字＋佔比＋進度條＋筆數）。撳商戶：有 callback 就交上層，
/// 冇就自己彈 sheet 列出嗰個商戶嘅交易。
/// 傳入嘅 transactions 決定統計範圍（例如今個月），本卡唔再篩期間。
struct MerchantRankingCardView: View {
    var transactions: [LedgerTransaction]
    var direction: TransactionDirection = .expense
    var limit: Int = 10
    var onSelectMerchant: ((MerchantRankEntry) -> Void)? = nil

    @State private var sheetEntry: MerchantRankEntry? = nil

    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @AppStorage("appLanguage") private var appLanguage = "system"

    var body: some View {
        // PerfRound4：ranking 以前係 computed var，body／podium／每行
        // rankRow 各自全表重計（每行淨係為咗拎第一名總額）。
        // 而家計一次，topTotal 直接傳入每行。
        let ranking = MerchantRankingCalculator.ranking(
            transactions: transactions,
            direction: direction,
            limit: limit
        )
        return InsightsCard {
            InsightsCardTitle(
                title: AppLanguage.text("商戶排行榜", "Top merchants"),
                subtitle: direction == .income
                    ? AppLanguage.text("收入最多嘅商戶", "Merchants by income")
                    : AppLanguage.text("使錢最多嘅商戶", "Merchants by spending"),
                systemImage: "trophy.fill"
            )

            if ranking.isEmpty {
                Text(AppLanguage.text("未有已確認交易，暫時排唔到名。", "No confirmed transactions yet."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                podium(ranking: ranking)
                if ranking.count > 3 {
                    VStack(spacing: 6) {
                        ForEach(Array(ranking.dropFirst(3).enumerated()), id: \.element.id) { offset, entry in
                            rankRow(rank: offset + 4, entry: entry,
                                    topShare: ranking.first?.share ?? 0)
                        }
                    }
                }
            }
        }
        .sheet(item: $sheetEntry) { entry in
            MerchantTransactionsSheet(entry: entry)
        }
    }

    private func select(_ entry: MerchantRankEntry) {
        if let onSelectMerchant {
            onSelectMerchant(entry)
        } else {
            sheetEntry = entry
        }
    }

    // MARK: 頒獎台（視覺次序：銀、金、銅）

    private func podium(ranking: [MerchantRankEntry]) -> some View {
        let top = Array(ranking.prefix(3))
        // 唔夠三個就順序排，夠三個就第二、一、三名咁企。
        let visualOrder: [(rank: Int, entry: MerchantRankEntry)] = top.count == 3
            ? [(2, top[1]), (1, top[0]), (3, top[2])]
            : top.enumerated().map { (rank: $0.offset + 1, entry: $0.element) }
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(visualOrder, id: \.entry.id) { item in
                podiumColumn(rank: item.rank, entry: item.entry)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func podiumColumn(rank: Int, entry: MerchantRankEntry) -> some View {
        let medal = medalStyle(rank: rank)
        return Button {
            select(entry)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    merchantAvatar(entry.merchant, size: rank == 1 ? 52 : 44)
                    Image(systemName: "medal.fill")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.caption)
                        .foregroundStyle(medal.color)
                        .background(Circle().fill(Theme.card).padding(-2))
                }
                Text(entry.merchant)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(FeatureStore.maskedBalanceText(entry.totalMinor))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(medal.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(shareText(entry) + " · " + AppLanguage.text("\(entry.count) 筆", "\(entry.count) txn(s)"))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // 頒獎台座：第一名最高，高度固定、闊度流動。
                VStack(spacing: 2) {
                    Text(medal.label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.background)
                    Text("#\(rank)")
                        .font(.caption2.weight(.semibold))
                        // A11y Round4：0.75 透明深字喺漸變底得 2.55–3.48:1。
                        .foregroundStyle(Theme.background)
                }
                .frame(maxWidth: .infinity)
                .frame(height: rank == 1 ? 56 : (rank == 2 ? 42 : 34))
                .background(
                    LinearGradient(
                        // A11y Round4：0.55 底端深字得 3.14:1（銅）；0.8 最差 5.08:1。
                        colors: [medal.color, medal.color.opacity(0.8)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLanguage.text(
            "第 \(rank) 名 \(entry.merchant)，\(FeatureStore.maskedBalanceText(entry.totalMinor))",
            "Rank \(rank), \(entry.merchant), \(FeatureStore.maskedBalanceText(entry.totalMinor))"
        ))
    }

    private func medalStyle(rank: Int) -> (color: Color, label: String) {
        switch rank {
        case 1:
            return (Color(red: 0.98, green: 0.78, blue: 0.25), AppLanguage.text("金", "Gold"))
        case 2:
            return (Color(red: 0.78, green: 0.82, blue: 0.88), AppLanguage.text("銀", "Silver"))
        default:
            return (Color(red: 0.85, green: 0.55, blue: 0.35), AppLanguage.text("銅", "Bronze"))
        }
    }

    // MARK: 排名列

    private func rankRow(rank: Int, entry: MerchantRankEntry, topShare: Double) -> some View {
        // Round78 fuzz6：進度跟未飽和 share 比例——totalMinor
        // 飽和咗之後第 4 名同第一名都 Int.max，條畫到一樣長。
        let progress = topShare > 0 ? entry.share / topShare : 0
        return Button {
            select(entry)
        } label: {
            HStack(spacing: 12) {
                Text("\(rank)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minWidth: 24)
                merchantAvatar(entry.merchant, size: 40)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(entry.merchant)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(FeatureStore.maskedBalanceText(entry.totalMinor))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    // 進度條：同第一名比較。Overnight round5 (Part C
                    // C10)：隱藏結餘時比例都係洩露，條歸零、佔比遮罩
                    // （同分類行一致），唔再「條照顯示比例」。
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.cardLight)
                            Capsule()
                                .fill(Theme.accent)
                                .frame(width: hideBalances ? 0 : geometry.size.width * CGFloat(min(1, max(0, progress))))
                        }
                    }
                    .frame(height: 6)
                    Text(shareText(entry) + " · " + AppLanguage.text("\(entry.count) 筆", "\(entry.count) txn(s)"))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.cardLight.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLanguage.text(
            "第 \(rank) 名 \(entry.merchant)，\(FeatureStore.maskedBalanceText(entry.totalMinor))，佔 \(shareText(entry))",
            "Rank \(rank), \(entry.merchant), \(FeatureStore.maskedBalanceText(entry.totalMinor)), \(shareText(entry)) share"
        ))
    }

    private func shareText(_ entry: MerchantRankEntry) -> String {
        // C10 隱藏結餘遮佔比（頒獎台／排名列／VoiceOver 共用）；
        // C14 負數商戶總額令 share 超出 0...1，顯示夾返。
        if hideBalances { return "****" }
        return String(format: "%.1f%%", min(max(entry.share, 0), 1) * 100)
    }

    /// 頭像：商戶名首字（grapheme），底色由名稱穩定 hash 出嚟，同一商戶永遠同色。
    private func merchantAvatar(_ merchant: String, size: CGFloat) -> some View {
        let initial = merchant.first.map { String($0).uppercased() } ?? "?"
        return Text(initial)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.text)
            .frame(width: size, height: size)
            .background(avatarColor(for: merchant))
            .clipShape(Circle())
            .accessibilityHidden(true)
    }

    private func avatarColor(for merchant: String) -> Color {
        let palette: [Color] = [
            Theme.accent,
            Color(red: 0.98, green: 0.60, blue: 0.25),
            Color(red: 0.45, green: 0.85, blue: 0.35),
            Color(red: 0.95, green: 0.45, blue: 0.70),
            Color(red: 0.65, green: 0.45, blue: 0.98),
            Color(red: 0.35, green: 0.80, blue: 0.85),
            Color(red: 0.90, green: 0.55, blue: 0.85),
            Color(red: 0.85, green: 0.70, blue: 0.30)
        ]
        let hash = merchant.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[abs(hash) % palette.count].opacity(0.75)
    }
}

/// 商戶交易詳情 sheet：列出嗰個商戶全部（傳入範圍內）交易。
struct MerchantTransactionsSheet: View {
    var entry: MerchantRankEntry

    @Environment(\.dismiss) private var dismiss
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @AppStorage("appLanguage") private var appLanguage = "system"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(AppLanguage.text("總數（\(entry.count) 筆）", "Total (\(entry.count) txn(s))"))
                            .foregroundStyle(Theme.secondaryText)
                        Spacer()
                        Text(FeatureStore.maskedBalanceText(entry.totalMinor))
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                    }
                    .listRowBackground(Theme.card)
                }
                Section {
                    ForEach(Array(entry.transactions.enumerated()), id: \.offset) { _, transaction in
                        HStack(spacing: 12) {
                            Image(systemName: transaction.category.systemImageName)
                                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                .foregroundStyle(Theme.categoryColor(transaction.category))
                                .frame(minWidth: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(categoryDisplayName(transaction))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Text(LedgerFormat.dateTimeText(transaction.createdAt))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer(minLength: 8)
                            Text(signedAmountText(transaction))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.directionColor(transaction.direction))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .listRowBackground(Theme.card)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(entry.merchant)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLanguage.text("完成", "Done")) {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func categoryDisplayName(_ transaction: LedgerTransaction) -> String {
        let custom = transaction.customCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? transaction.categoryRaw : custom
    }

    private func signedAmountText(_ transaction: LedgerTransaction) -> String {
        let converted = FeatureStore.convertedMinor(for: transaction)
        let signed = transaction.direction == .expense ? -converted : converted
        return FeatureStore.maskedBalanceText(signed)
    }
}

// MARK: - AI 每週慳錢卡（本機計算）

/// 每週慳錢彙總（純本機計，唔上網、唔叫 Gemini）。
struct WeeklySavingsSummary: Equatable {
    /// 今週（週一至今日）支出。
    var thisWeekExpenseMinor: Int
    /// 上週同一段 elapsed weekdays（週一至上週同今日
    /// 星期幾）支出——同今週（週一至今日）公平比較，
    /// 唔好星期一就同上週全週比話慳咗好多。
    var lastWeekExpenseMinor: Int
    /// 今週使最多嘅分類名（自訂分類名優先）；冇支出時 nil。
    var topCategoryName: String?
    var topCategoryMinor: Int
    /// 今個月訂閱分類支出總額同筆數。
    var subscriptionMonthMinor: Int
    var subscriptionMonthCount: Int
    /// 今個月總支出（計訂閱佔比用）。
    var monthExpenseMinor: Int
    /// Round78 fuzz6：未飽和今／上週總額（變化率／建議
    /// 佔比用）。Int 欄飽和咗之後變化率俾夾細。
    var doubleThisWeekMinor: Double? = nil
    var doubleLastWeekMinor: Double? = nil
    var doubleTopCategoryMinor: Double? = nil
    var doubleSubscriptionMonthMinor: Double? = nil
    var doubleMonthExpenseMinor: Double? = nil

    var effectiveDoubleThisWeek: Double {
        doubleThisWeekMinor ?? Double(thisWeekExpenseMinor)
    }
    var effectiveDoubleLastWeek: Double {
        doubleLastWeekMinor ?? Double(lastWeekExpenseMinor)
    }

    /// 今週比上週變化比例；上週零支出時 nil。
    var weekChangeRatio: Double? {
        let last = effectiveDoubleLastWeek
        guard last > 0, last.isFinite,
              effectiveDoubleThisWeek.isFinite else { return nil }
        // Round67 fuzz5：差額用 Double 計。Round78：分子
        // 分母都用未飽和總額，唔好飽和咗先除。
        // Round174 fuzz：上週 1 仙、今週大額嗰陣比例天文
        // 數字，changeText 出「▲ 100000000000%」撐爆版面；
        // NaN／inf 總額出「nan%／inf%」。同 usedPercent
        // round170 一把尺夾到顯示 % 唔過 Int.max。
        let ratio = (effectiveDoubleThisWeek - last) / last
        guard ratio.isFinite else {
            return ratio > 0
                ? Double(Int.max) / 100.0
                : -Double(Int.max) / 100.0
        }
        return max(-Double(Int.max) / 100.0,
                   min(ratio, Double(Int.max) / 100.0))
    }
}

enum WeeklySavingsCalculator {
    static func summary(
        transactions: [LedgerTransaction],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> WeeklySavingsSummary {
        // Round222 fuzz：referenceDate 非有限以前 mondayOfWeek
        // （round206 已守）跌今日、但 todayStart／monthStart
        // 跟 NaN，今週窗口同月份樣本對唔上靜靜變零；同
        // BudgetCalculator round214 一把尺壞值跌今日。
        let referenceDate = referenceDate
            .timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        let thisWeekStart = TrendCalculator.mondayOfWeek(containing: referenceDate, calendar: calendar)
        let lastWeekStart = calendar.date(byAdding: .day, value: -7, to: thisWeekStart) ?? thisWeekStart
        // Round126：上週 elapsed 結束（上週同今日同一
        // 星期幾嘅翌日零時），同今週日數一致。
        let lastWeekElapsedEnd = calendar.date(
            byAdding: .day, value: -7, to: tomorrowStart)
            ?? thisWeekStart
        let monthComponents = calendar.dateComponents([.year, .month], from: referenceDate)
        let monthStart = calendar.date(from: monthComponents) ?? todayStart
        let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart

        // Round78 fuzz6：Double 累計——飽和 Int 逐筆加次序
        // 依賴（封頂額＋退款排邊度今／上週總額就唔同）。
        var thisWeek = 0.0
        var lastWeek = 0.0
        // Overnight round45：分類按身份合併（簡體／大小寫／
        // 零寬變體係同一類，同商戶排名／搜尋同一把尺）——
        // 以前 exact 名分組，「餐飲」同「餐饮」各計一半，
        // top 分類俾第二名搶走。顯示名保留第一個乾淨寫法。
        var categoryTotals: [String: Double] = [:]
        // Round67 fuzz5：顯示名變體計頻——以前取第一筆遇到嘅
        // 寫法，fetch 次序（日期倒序）一變，top 分類名就喺
        // 「餐飲／餐饮」之間跳，同商戶排名取最常見寫法唔一致。
        var categoryNameVariants: [String: [String: Int]] = [:]
        var subscriptionMonth = 0.0
        var subscriptionCount = 0
        var monthExpense = 0.0

        for transaction in transactions {
            guard transaction.status == .confirmed,
                  !transaction.isTrashed,
                  transaction.direction == .expense else { continue }
            let minor = FeatureStore.convertedMinor(for: transaction)
            let doubleMinor = Double(minor)
            let date = transaction.createdAt
            if date >= thisWeekStart, date < tomorrowStart {
                thisWeek += doubleMinor
                // Round78 fuzz6：冇自訂名嗰陣分類身份跟
                // LedgerStats 同一把尺——「Dining」同「餐飲」
                // 以前 identityKey 唔同拆兩組，top 分類俾
                // 第二名搶走，但分類總額嗰邊一早合併咗。
                // 有自訂名就跟自訂名身份（用戶自己嘅分類）。
                let custom = LedgerSearch
                    .normalizedCustomCategoryName(
                        transaction.customCategoryName)
                let canonical = custom.isEmpty
                    ? LedgerStats.categoryIdentityMatch(
                        raw: transaction.categoryRaw)
                    : nil
                let displayed = canonical?.rawValue
                    ?? transaction.displayedCategoryName
                let key = LedgerSearch.identityKey(displayed)
                // 顯示名實質空白（categoryRaw 空／淨零寬字元）
                // 歸返內置分類名，唔好 top 分類出個睇唔到嘅名。
                let effectiveKey = key.isEmpty
                    ? LedgerSearch.identityKey(
                        LedgerStats.resolvedCategory(
                            raw: transaction.categoryRaw).rawValue)
                    : key
                let clean = LedgerSearch
                    .strippingInvisibleFormatCharacters(displayed)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let variant = clean.isEmpty
                    ? LedgerStats.resolvedCategory(
                        raw: transaction.categoryRaw).rawValue
                    : clean
                categoryNameVariants[effectiveKey, default: [:]][
                    variant, default: 0] += 1
                categoryTotals[effectiveKey, default: 0] += doubleMinor
            }
            if date >= lastWeekStart, date < lastWeekElapsedEnd {
                lastWeek += doubleMinor
            }
            if date >= monthStart, date < nextMonthStart,
               date < tomorrowStart {
                monthExpense += doubleMinor
                // 分類身份判定：categoryRaw 寫法變體（「 訂閱 」／
                // 「订阅」／"Subscriptions"，備份還原）以前 exact
                // 比對唔中，訂閱總額靜靜少計；同分類總額嘅
                // 內置分類歸屬一致，唔睇自訂顯示名。
                // Round58 fuzz4：零／負額（損壞匯入）唔計訂閱筆數
                // 同總額——以前「訂閱 HK$0.00 · 1 筆」或者負數總額
                // 出卡，同訂閱雷達唔出零額候選唔一致。
                // Round91 fuzz7：同統計分類身份同一把尺——
                // 「訂閱服務」／「Subscription.」以前呢度三個
                // exact 變體認唔到，訂閱總額少計，但分類
                // 總額嗰邊歸訂閱，兩張卡對唔上。
                // P1 privacy: hidden-account subscriptions excluded
                // from weekly card total/count.
                if minor > 0,
                   !AccountBalanceCalculator.isHiddenAccount(
                       AccountBalanceCalculator.isBlankAccountName(
                           transaction.accountName)
                           ? "現金" : transaction.accountName),
                   LedgerStats.categoryIdentityMatch(
                       raw: transaction.categoryRaw)
                       == .subscription {
                    subscriptionMonth += doubleMinor
                    subscriptionCount += 1
                }
            }
        }

        // 顯示名：最常見寫法優先，同頻按字典序，唔受輸入次序影響。
        var categoryDisplayNames: [String: String] = [:]
        for (key, variants) in categoryNameVariants {
            categoryDisplayNames[key] = variants.keys.sorted {
                let lhsCount = variants[$0] ?? 0
                let rhsCount = variants[$1] ?? 0
                if lhsCount != rhsCount { return lhsCount > rhsCount }
                return $0 < $1
            }.first
        }
        // Round 8：同額按分類名排，唔受 Dictionary 次序影響（同分類排行一致）。
        // Overnight round45：全週淨退款（分類總額全部 <= 0）
        // 冇「使最多分類」——以前揀最唔負嗰類，建議句仲會
        // 計出負數除負數嘅「佔四成以上」。
        let top = categoryTotals
            .filter { $0.value > 0 }
            .sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return (categoryDisplayNames[$0.key] ?? $0.key)
                    < (categoryDisplayNames[$1.key] ?? $1.key)
            }.first
        return WeeklySavingsSummary(
            thisWeekExpenseMinor: FeatureStore.saturatingInt(
                fromDouble: thisWeek),
            lastWeekExpenseMinor: FeatureStore.saturatingInt(
                fromDouble: lastWeek),
            topCategoryName: top.flatMap {
                categoryDisplayNames[$0.key]
            },
            topCategoryMinor: FeatureStore.saturatingInt(
                fromDouble: top?.value ?? 0),
            subscriptionMonthMinor: FeatureStore.saturatingInt(
                fromDouble: subscriptionMonth),
            subscriptionMonthCount: subscriptionCount,
            monthExpenseMinor: FeatureStore.saturatingInt(
                fromDouble: monthExpense),
            doubleThisWeekMinor: thisWeek,
            doubleLastWeekMinor: lastWeek,
            doubleTopCategoryMinor: top?.value,
            doubleSubscriptionMonthMinor: subscriptionMonth,
            doubleMonthExpenseMinor: monthExpense
        )
    }
}

/// AI 每週慳錢卡：今週 vs 上週、最高分類、訂閱總額、一句建議。
/// 全部喺部機用已確認交易即時計，唔上網、唔用 Gemini 配額。
struct WeeklySavingsCardView: View {
    var transactions: [LedgerTransaction]

    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @AppStorage("appLanguage") private var appLanguage = "system"

    var body: some View {
        // PerfRound4：summary 以前係 computed var，body 入面引用
        // 二十幾次即係全表掃二十幾次。而家計一次傳入各文字函數。
        let summary = WeeklySavingsCalculator.summary(transactions: transactions)
        return InsightsCard {
            InsightsCardTitle(
                title: AppLanguage.text("AI 每週慳錢", "AI weekly savings"),
                subtitle: AppLanguage.text("本機即時計算，唔上網", "Computed on-device, no network"),
                systemImage: "sparkles"
            )

            HStack(alignment: .top, spacing: 12) {
                weekCell(
                    title: AppLanguage.text("今週支出", "This week"),
                    minor: summary.thisWeekExpenseMinor
                )
                weekCell(
                    title: AppLanguage.text("上週支出", "Last week"),
                    minor: summary.lastWeekExpenseMinor
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppLanguage.text("變化", "Change"))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Text(changeText(summary: summary))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(changeColor(summary: summary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider().overlay(Theme.border)

            infoRow(
                systemImage: "chart.pie.fill",
                label: AppLanguage.text("今週使最多", "Top category this week"),
                value: topCategoryText(summary: summary)
            )
            infoRow(
                systemImage: "repeat.circle.fill",
                label: AppLanguage.text("今個月訂閱", "Subscriptions this month"),
                value: subscriptionText(summary: summary)
            )

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lightbulb.fill")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.25))
                Text(suggestionText(summary: summary))
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.heroGradient)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private func weekCell(title: String, minor: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(FeatureStore.maskedBalanceText(minor))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func changeText(summary: WeeklySavingsSummary) -> String {
        // C10：隱藏結餘時變化 % 同方向色都洩露今週使多／少幾多。
        if hideBalances { return "****" }
        guard let ratio = summary.weekChangeRatio else {
            // Round58：上週淨退款（負數）唔係「冇支出」，講清楚。
            if summary.lastWeekExpenseMinor < 0 {
                return AppLanguage.text("上週淨退款", "Net refund last week")
            }
            return summary.thisWeekExpenseMinor > 0
                ? AppLanguage.text("上週冇支出", "No spend last week")
                : "—"
        }
        let arrow = ratio > 0.005 ? "▲" : (ratio < -0.005 ? "▼" : "＝")
        return arrow + " " + String(format: "%.0f%%", abs(ratio) * 100)
    }

    private func changeColor(summary: WeeklySavingsSummary) -> Color {
        if hideBalances { return Theme.secondaryText }
        guard let ratio = summary.weekChangeRatio else { return Theme.secondaryText }
        if ratio > 0.005 { return Theme.expense }
        if ratio < -0.005 { return Theme.income }
        return Theme.secondaryText
    }

    private func topCategoryText(summary: WeeklySavingsSummary) -> String {
        guard let name = summary.topCategoryName else {
            return AppLanguage.text("今週未有支出", "No spending this week")
        }
        return DisplayNames.localized(name) + " · " + FeatureStore.maskedBalanceText(summary.topCategoryMinor)
    }

    private func subscriptionText(summary: WeeklySavingsSummary) -> String {
        if summary.subscriptionMonthCount == 0 {
            return AppLanguage.text("今個月未有訂閱支出", "None this month")
        }
        return FeatureStore.maskedBalanceText(summary.subscriptionMonthMinor)
            + " · " + AppLanguage.text("\(summary.subscriptionMonthCount) 筆", "\(summary.subscriptionMonthCount) txn(s)")
    }

    /// 一句建議，規則順序：超上週好多 → 訂閱佔比高 → 單一分類佔比高 → 保持。
    private func suggestionText(summary: WeeklySavingsSummary) -> String {
        let thisWeek = summary.thisWeekExpenseMinor
        let lastWeek = summary.lastWeekExpenseMinor
        if thisWeek < 0 {
            // Round58：今週淨退款唔係「未有支出記錄」。
            return AppLanguage.text(
                "今週退款多過支出，係淨退款週，繼續保持記帳習慣。",
                "Refunds outweigh spending this week — a net-refund week. Keep logging."
            )
        }
        if thisWeek == 0 {
            return AppLanguage.text(
                "今週未有支出記錄，繼續保持，記得入帳先睇到準確建議。",
                "No spending recorded this week yet — keep logging for sharper tips."
            )
        }
        if !hideBalances, let ratio = summary.weekChangeRatio, ratio > 0.2, let topName = summary.topCategoryName {
            let over = FeatureStore.saturatingInt(
                fromDouble: summary.effectiveDoubleThisWeek
                    - summary.effectiveDoubleLastWeek)
            return AppLanguage.text(
                "今週比上週多使咗 \(FeatureStore.maskedBalanceText(over))，主要係「\(topName)」。下週試下將「\(topName)」壓返去上週水平，已經慳到呢筆。",
                "You spent \(FeatureStore.maskedBalanceText(over)) more than last week, mostly on \(DisplayNames.localized(topName)). Bringing \(DisplayNames.localized(topName)) back to last week's level next week saves that amount."
            )
        }
        if !hideBalances,
           (summary.doubleMonthExpenseMinor
                ?? Double(summary.monthExpenseMinor)) > 0,
           (summary.doubleSubscriptionMonthMinor
                ?? Double(summary.subscriptionMonthMinor)) > 0,
           (summary.doubleSubscriptionMonthMinor
                ?? Double(summary.subscriptionMonthMinor))
            / (summary.doubleMonthExpenseMinor
                ?? Double(summary.monthExpenseMinor)) > 0.1 {
            return AppLanguage.text(
                "今個月訂閱已經佔支出一成以上（\(FeatureStore.maskedBalanceText(summary.subscriptionMonthMinor))），抽時間睇下有冇唔再用嘅訂閱可以取消。",
                "Subscriptions are over 10% of this month's spending (\(FeatureStore.maskedBalanceText(summary.subscriptionMonthMinor))). Worth checking for ones you no longer use."
            )
        }
        if !hideBalances, let topName = summary.topCategoryName,
           summary.effectiveDoubleThisWeek > 0,
           (summary.doubleTopCategoryMinor
                ?? Double(summary.topCategoryMinor))
            / summary.effectiveDoubleThisWeek > 0.4 {
            return AppLanguage.text(
                "今週「\(topName)」佔咗支出四成以上，係最值得落手嘅一環；定個上限俾佢，慳錢效果最明顯。",
                "\(DisplayNames.localized(topName)) is over 40% of this week's spending — capping that one category will help most."
            )
        }
        if !hideBalances, let ratio = summary.weekChangeRatio, ratio < -0.05 {
            return AppLanguage.text(
                "今週比上週慳咗，方向正確。將慳到嘅錢撥去儲蓄目標，唔好俾佢慢慢使返出去。",
                "Spending is down versus last week — move the difference into savings before it drifts away."
            )
        }
        return AppLanguage.text(
            "今週支出同上週差唔多，幾穩定。想再慳，優先睇今週最大分類同訂閱有冇得減。",
            "Spending is steady versus last week. For extra savings, look at the top category and subscriptions first."
        )
    }

    private func infoRow(systemImage: String, label: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .foregroundStyle(Theme.accent)
                .frame(minWidth: 24)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 預算日／週／月

/// 預算卡：日／週／月三條進度（已花 vs 預算），公式寫明喺每行下面。
/// 月預算讀 UserDefaults「monthlyBudgetHKD」，未設定時顯示提示（唔喺度改設定）。
struct BudgetDayWeekMonthCardView: View {
    var transactions: [LedgerTransaction]

    @AppStorage("monthlyBudgetHKD") private var monthlyBudgetHKD: Double = 0
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @AppStorage("appLanguage") private var appLanguage = "system"

    var body: some View {
        // PerfRound4：result 以前係 computed var，body 引用十幾次
        // 即係全表掃十幾次。而家計一次。
        let result = BudgetCalculator.calculate(transactions: transactions)
        return InsightsCard {
            InsightsCardTitle(
                title: AppLanguage.text("預算日／週／月", "Budget: day / week / month"),
                subtitle: result.hasBudget
                    ? AppLanguage.text(
                        "月預算 \(FeatureStore.maskedBalanceText(result.monthlyBudgetMinor))，剩餘 \(FeatureStore.maskedBalanceText(result.remainingMinor))",
                        "Monthly budget \(FeatureStore.maskedBalanceText(result.monthlyBudgetMinor)), \(FeatureStore.maskedBalanceText(result.remainingMinor)) left"
                    )
                    : nil,
                systemImage: "chart.bar.fill"
            )

            if !result.hasBudget {
                Text(AppLanguage.text(
                    "未設定每月預算。可以喺「帳目 → 預算」設定，之後呢度會自動計埋每日同每週可用幾多。",
                    "No monthly budget set yet. Set one in Ledger → Budget and daily/weekly allowances will appear here."
                ))
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                budgetRow(
                    title: AppLanguage.text("今日", "Today"),
                    spentMinor: result.todaySpentMinor,
                    doubleSpentMinor: result.effectiveDoubleTodaySpent,
                    budgetMinor: result.dailyBudgetMinor,
                    formula: AppLanguage.text(
                        "日預算 =（月預算 − 本月已花）÷ 剩餘 \(result.remainingDaysIncludingToday) 日（連今日）",
                        "Daily = (monthly − spent this month) ÷ \(result.remainingDaysIncludingToday) remaining day(s) incl. today"
                    )
                )
                budgetRow(
                    title: AppLanguage.text("本週", "This week"),
                    spentMinor: result.weekSpentMinor,
                    doubleSpentMinor: result.effectiveDoubleWeekSpent,
                    budgetMinor: result.weeklyBudgetMinor,
                    formula: AppLanguage.text(
                        "週預算 = 本週 7 日逐日按所屬月份日數攤分月預算；已花計週一至今日",
                        "Weekly = monthly budget spread over this week's 7 days by each day's month length; spent counts Mon–today"
                    )
                )
                budgetRow(
                    title: AppLanguage.text("本月", "This month"),
                    spentMinor: result.monthSpentMinor,
                    doubleSpentMinor: result.effectiveDoubleMonthSpent,
                    budgetMinor: result.monthlyBudgetMinor,
                    formula: AppLanguage.text(
                        "月預算 = 設定嘅每月預算（港幣換算做顯示貨幣）",
                        "Monthly = your set budget (HKD converted to display currency)"
                    )
                )
                // Round78 fuzz6：隱藏結餘嗰陣「已經超支 ****」
                // 本身洩露預算狀態（同 AI alertText round34
                // 同一把尺），成段收起。
                if result.isOverBudget && !hideBalances {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .foregroundStyle(Theme.expense)
                        Text(AppLanguage.text(
                            "本月已經超支 \(FeatureStore.maskedBalanceText(LedgerFormat.magnitudeMinor(result.remainingMinor)))，日預算變負數，之後每日要慳返先追得返。",
                            "Over budget by \(FeatureStore.maskedBalanceText(LedgerFormat.magnitudeMinor(result.remainingMinor))) this month; the daily allowance is negative until you catch up."
                        ))
                        .font(.caption)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func budgetRow(title: String, spentMinor: Int, doubleSpentMinor: Double, budgetMinor: Int, formula: String) -> some View {
        // C10：hideBalances 以前宣告咗冇用，%／進度條／顏色
        // （≥80% 橙、超支紅）照洩露預算使用比例。
        // Round78 fuzz6：日預算負數（已超支）嗰陣
        // progressFraction 回 0，條空咗但顏色紅——睇落似
        // 未用。負預算即係爆晒，條填滿。
        // Round91 fuzz7：percent／進度／超支色跟未飽和
        // 已花——飽和 Int 除預算 percent 俾夾細好多倍。
        let fraction = hideBalances ? 0
            : (budgetMinor < 0 ? 1.0
                : BudgetCalculator.progressFraction(
                    doubleSpentMinor: doubleSpentMinor,
                    budgetMinor: budgetMinor))
        let percentText = hideBalances ? "****"
            : (budgetMinor > 0
                ? String(format: "%.0f%%", max(0, min(doubleSpentMinor / Double(budgetMinor) * 100, Double(Int.max)))) // Round154：淨退款 percent 以前出負數，同 web 夾 0 一把尺
                : "—")
        let barColor: Color = hideBalances
            ? Theme.accent
            : (BudgetCalculator.isOverCap(
                doubleSpentMinor: doubleSpentMinor,
                budgetMinor: budgetMinor)
                ? Theme.expense
                : (fraction >= 0.8 ? Color(red: 0.98, green: 0.70, blue: 0.25) : Theme.income)) // Round166：零預算未花唔再紅條空扮爆晒
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text(FeatureStore.maskedBalanceText(spentMinor)
                    + " / " + FeatureStore.maskedBalanceText(budgetMinor)
                    + " · " + percentText)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.cardLight)
                    Capsule()
                        .fill(barColor)
                        .frame(width: geometry.size.width * CGFloat(fraction))
                }
            }
            .frame(height: 10)
            Text(formula)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
