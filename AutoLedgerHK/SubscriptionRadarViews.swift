import SwiftUI
import Foundation

// MARK: - v4.1.16 訂閱雷達 + 香港訂閱目錄 + 定期規則編輯 + 細行提醒
//
// 整合方式（俾主頁接駁用）：
//   SubscriptionRadarView(transactions: transactions)   // 全頁：雷達／我的訂閱／目錄（摺疊）
//   SubscriptionReminderBannerView()                    // 細行提醒，嵌喺任何頁頂部
// 數據層沿用 FeatureStore.recurringRules（RecurringRule）；
// 週期存 frequencyRaw = "monthly" / "yearly"（舊 daily / weekly 規則照顯示照計）。
// 注意：RecurringGenerator 目前未識 yearly（會跌入 monthly 分支），
// 接駁時要喺 CoreFeatures 補 yearly 到期判斷，唔好喺呢度改數據層。
// 到期日（expiry）RecurringRule 冇欄位，用 UserDefaults sidecar 存（跟 rule id）。

// MARK: - 訂閱雷達計分（純邏輯，冇 UI、冇副作用）

enum SubscriptionRadar {

    enum Confidence: String, Equatable {
        case certain   // 肯定係訂閱
        case suspected // 疑似訂閱
    }

    /// 計分理由（顯示文字由 View 按語言翻譯，邏輯層唔綁語言）。
    enum Reason: String, Equatable {
        case monthlyGap          // 相隔約一個月 +40
        case similarDay          // 每月差唔多日子（≤2 日）+25
        case closeDay            // 日子接近（≤4 日）+15
        case sameAmount          // 金額一樣 +25
        case similarAmount       // 金額接近（≤5%）+15
        case subscriptionCategory // 訂閱／電訊分類 +20
        case knownMerchant       // 已知訂閱商戶 +20
        case dailyCategory       // 日常分類 -25
        case threePlusRegular    // 3 筆或以上規律 +15
    }

    struct Evidence: Identifiable, Equatable {
        var date: Date
        var amountMinor: Int
        var currencyCode: String
        var categoryName: String
        var id: String { "\(date.timeIntervalSince1970)-\(amountMinor)-\(currencyCode)" }
    }

    struct Candidate: Identifiable, Equatable {
        var merchant: String
        var normalizedMerchant: String
        var score: Int
        var confidence: Confidence
        var count: Int
        /// 最近一筆金額（原貨幣 minor units）。
        var amountMinor: Int
        var currencyCode: String
        var accountName: String
        var categoryName: String
        var averageGapDays: Int
        var lastDate: Date
        var nextExpectedDate: Date
        var priceUp: Bool
        var reasons: [Reason]
        var evidence: [Evidence]
        var id: String { normalizedMerchant + "|" + String(amountMinor) + "|" + currencyCode }
        /// 忽略記憶 key：商戶 + 金額。
        var ignoreKey: String { SubscriptionRadar.ignoreKey(normalizedMerchant: normalizedMerchant, amountMinor: amountMinor, currencyCode: currencyCode) }
    }

    // MARK: 商戶正規化 / 已知商戶

    static func normalizedMerchant(_ merchant: String) -> String {
        let lowered = merchant.lowercased()
        var scalars: [UnicodeScalar] = []
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                scalars.append(scalar)
            } else {
                scalars.append(" ")
            }
        }
        let collapsed = String(String.UnicodeScalarView(scalars))
            .split(separator: " ")
            .map(String.init)
            .filter { !["com", "hk", "ltd", "limited", "inc", "co"].contains($0) }
        return collapsed.joined(separator: " ")
    }

    static func ignoreKey(normalizedMerchant: String, amountMinor: Int, currencyCode: String) -> String {
        normalizedMerchant + "|" + String(amountMinor) + "|" + currencyCode
    }

    static let knownMerchantKeywords: [String] = [
        "netflix", "spotify", "youtube", "icloud", "apple", "disney", "hbo",
        "prime video", "viu", "mytv", "kkbox", "joox", "chatgpt", "openai",
        "google one", "google ai", "microsoft", "adobe", "nintendo",
        "playstation", "xbox", "hutchison", "csl", "smartone", "smt",
        "3hk", "3supreme", "hkbn", "now tv", "now e", "hkt", "pccw",
        "netvigator", "i cable", "clp", "towngas",
        "中電", "港燈", "煤氣", "水務", "數碼通", "和記", "香港寬頻", "網上行", "有線"
    ]

    static func isKnownMerchant(_ merchant: String) -> Bool {
        let normalized = normalizedMerchant(merchant)
        if normalized.isEmpty { return false }
        let tokens = normalized.split(separator: " ").map(String.init)
        return knownMerchantKeywords.contains { keyword in
            let normalizedKeyword = normalizedMerchant(keyword)
            if normalizedKeyword.isEmpty { return false }
            // 中文關鍵字冇空格分詞，照用子字串（中電控股）。
            if normalizedKeyword.unicodeScalars.contains(where: { $0.value > 0x2FFF }) {
                return normalized.contains(normalizedKeyword)
            }
            // 英文關鍵字要成個詞對上，避免 "pineapple" 誤中 "apple"、
            // "now entertainment" 誤中 "now e"。
            let keywordTokens = normalizedKeyword.split(separator: " ").map(String.init)
            guard !keywordTokens.isEmpty, keywordTokens.count <= tokens.count else { return false }
            for start in 0...(tokens.count - keywordTokens.count) {
                if Array(tokens[start..<(start + keywordTokens.count)]) == keywordTokens {
                    return true
                }
            }
            return false
        }
    }

    /// 通用商戶名（八達通／支付寶等）唔當訂閱證據，避免日常消費誤判。
    private static func isGenericMerchant(_ merchant: String) -> Bool {
        let normalized = normalizedMerchant(merchant)
        if normalized.isEmpty { return true }
        let generic: Set<String> = ["消費", "鐵路", "巴士", "octopus", "八達通", "支付寶", "alipayhk", "alipay", "payme", "wechat pay", "未知商戶"]
        if generic.contains(normalized) { return true }
        if normalized.hasPrefix("八達通") { return true }
        return false
    }

    private static func effectiveCategoryName(_ transaction: LedgerTransaction) -> String {
        let custom = transaction.customCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? transaction.categoryRaw : custom
    }

    /// 計分用港幣等值 minor units：匯入交易優先用原檔 hkdMinor。
    private static func hkdMinor(for transaction: LedgerTransaction) -> Int {
        if transaction.hkdMinor > 0 { return transaction.hkdMinor }
        return FeatureStore.hkdEquivalent(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
    }

    // MARK: 偵測
    //
    // 計分：間隔 25–35 日 +40；每月日子差 ≤2 +25（≤4 +15）；
    // 金額一樣 +25（≤5% +15）；分類 訂閱／電訊 +20；已知商戶 +20；
    // 日常分類（餐飲／超市／交通／便利店）-25；≥3 筆規律 +15。
    // ≥85 肯定；55–84 疑似；≥3 筆規律且 ≥70 亦肯定。低過 55 唔提示。
    // 規律鏈：相鄰兩筆相隔 20–40 日、金額差 ≤10% 先串埋一齊計。
    static func detect(
        transactions: [LedgerTransaction],
        existingRules: [RecurringRule] = [],
        ignoredKeys: Set<String> = [],
        calendar: Calendar = .current
    ) -> [Candidate] {
        let confirmedExpenses = transactions.filter { transaction in
            transaction.status == .confirmed
                && transaction.direction == .expense
                && !transaction.isTrashed
                && !isGenericMerchant(transaction.merchant)
        }
        var groups: [String: [LedgerTransaction]] = [:]
        for transaction in confirmedExpenses {
            let key = normalizedMerchant(transaction.merchant)
            if key.isEmpty { continue }
            groups[key, default: []].append(transaction)
        }

        var candidates: [Candidate] = []
        for (normalized, list) in groups {
            if list.count < 2 { continue }
            let sorted = list.sorted { $0.createdAt < $1.createdAt }

            // 串規律鏈（每筆做起點，貪心向後串），再去重疊／同金額鏈。
            var chains: [[LedgerTransaction]] = []
            for start in sorted.indices {
                var chain: [LedgerTransaction] = [sorted[start]]
                for index in (start + 1)..<sorted.count {
                    guard let previous = chain.last else { break }
                    let gap = calendar.dateComponents(
                        [.day],
                        from: calendar.startOfDay(for: previous.createdAt),
                        to: calendar.startOfDay(for: sorted[index].createdAt)
                    ).day ?? 0
                    let previousAmount = hkdMinor(for: previous)
                    let amount = hkdMinor(for: sorted[index])
                    if gap >= 20 && gap <= 40 && previousAmount > 0
                        && abs(Double(amount - previousAmount)) / Double(previousAmount) <= 0.10 {
                        chain.append(sorted[index])
                    }
                }
                if chain.count >= 2 { chains.append(chain) }
            }
            if chains.isEmpty { continue }
            chains.sort { ($0.last?.createdAt ?? .distantPast) > ($1.last?.createdAt ?? .distantPast) }

            var accepted: [[LedgerTransaction]] = []
            for chain in chains {
                guard let last = chain.last else { continue }
                let lastAmount = hkdMinor(for: last)
                let overlaps = accepted.contains { existing in
                    existing.contains { item in chain.contains { $0 === item } }
                }
                let sameAmount = accepted.contains { existing in
                    guard let existingLast = existing.last else { return false }
                    let existingAmount = hkdMinor(for: existingLast)
                    return existingAmount > 0
                        && abs(Double(lastAmount - existingAmount)) / Double(existingAmount) <= 0.10
                }
                if !overlaps && !sameAmount { accepted.append(chain) }
            }

            for chain in accepted {
                guard let last = chain.last, chain.count >= 2 else { continue }
                let previous = chain[chain.count - 2]

                var gaps: [Int] = []
                for index in 1..<chain.count {
                    let gap = calendar.dateComponents(
                        [.day],
                        from: calendar.startOfDay(for: chain[index - 1].createdAt),
                        to: calendar.startOfDay(for: chain[index].createdAt)
                    ).day ?? 0
                    gaps.append(gap)
                }
                let averageGap = gaps.isEmpty ? 30 : Int((Double(gaps.reduce(0, +)) / Double(gaps.count)).rounded())

                var score = 0
                var reasons: [Reason] = []

                if averageGap >= 25 && averageGap <= 35 {
                    score += 40
                    reasons.append(.monthlyGap)
                }

                let lastDay = calendar.component(.day, from: last.createdAt)
                let previousDay = calendar.component(.day, from: previous.createdAt)
                let rawDayDiff = abs(lastDay - previousDay)
                let dayDiff = min(rawDayDiff, 31 - rawDayDiff)
                if dayDiff <= 2 {
                    score += 25
                    reasons.append(.similarDay)
                } else if dayDiff <= 4 {
                    score += 15
                    reasons.append(.closeDay)
                }

                let lastAmount = hkdMinor(for: last)
                let previousAmount = hkdMinor(for: previous)
                if lastAmount == previousAmount && lastAmount > 0 {
                    score += 25
                    reasons.append(.sameAmount)
                } else if previousAmount > 0
                    && abs(Double(lastAmount - previousAmount)) / Double(previousAmount) <= 0.05 {
                    score += 15
                    reasons.append(.similarAmount)
                }

                let categoryNames = chain.map { effectiveCategoryName($0) }
                if categoryNames.contains(where: { $0 == "訂閱" || $0 == "電訊" || $0 == "通訊" }) {
                    score += 20
                    reasons.append(.subscriptionCategory)
                }
                if isKnownMerchant(last.merchant) {
                    score += 20
                    reasons.append(.knownMerchant)
                }
                let dailyCategories: Set<String> = ["餐飲", "超市", "交通", "便利店"]
                if categoryNames.contains(where: { dailyCategories.contains($0) }) {
                    score -= 25
                    reasons.append(.dailyCategory)
                }
                if chain.count >= 3 {
                    score += 15
                    reasons.append(.threePlusRegular)
                }

                score = max(0, min(100, score))
                let confidence: Confidence
                if score >= 85 || (chain.count >= 3 && score >= 70) {
                    confidence = .certain
                } else if score >= 55 {
                    confidence = .suspected
                } else {
                    continue
                }

                let candidate = Candidate(
                    merchant: last.merchant,
                    normalizedMerchant: normalized,
                    score: score,
                    confidence: confidence,
                    count: chain.count,
                    amountMinor: last.amountMinor,
                    currencyCode: last.currencyCode,
                    accountName: last.accountName,
                    categoryName: effectiveCategoryName(last),
                    averageGapDays: averageGap,
                    lastDate: last.createdAt,
                    nextExpectedDate: calendar.date(byAdding: .day, value: averageGap, to: last.createdAt) ?? last.createdAt,
                    priceUp: previousAmount > 0 && Double(lastAmount) > Double(previousAmount) * 1.02,
                    reasons: reasons,
                    evidence: chain.map { transaction in
                        Evidence(
                            date: transaction.createdAt,
                            amountMinor: transaction.amountMinor,
                            currencyCode: transaction.currencyCode,
                            categoryName: effectiveCategoryName(transaction)
                        )
                    }
                )

                if ignoredKeys.contains(candidate.ignoreKey) { continue }
                // 已有差唔多金額嘅同商戶規則就唔再提示（加價超過 15% 先再出）。
                let alreadyTracked = existingRules.contains { rule in
                    let ruleNormalized = normalizedMerchant(rule.merchant)
                    let sameMerchant = ruleNormalized == normalized
                        || ruleNormalized.hasPrefix(normalized + " ")
                        || normalized.hasPrefix(ruleNormalized + " ")
                    if !sameMerchant { return false }
                    let ruleAmount = FeatureStore.hkdEquivalent(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
                    if ruleAmount <= 0 || lastAmount <= 0 { return true }
                    return abs(Double(lastAmount - ruleAmount)) / Double(ruleAmount) <= 0.15
                }
                if alreadyTracked { continue }

                candidates.append(candidate)
            }
        }

        return candidates.sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence == .certain }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.nextExpectedDate < rhs.nextExpectedDate
        }
    }

    /// 確認候選 → RecurringRule（monthly；日子 clamp 1–28 跟現有規則慣例）。
    static func makeRule(from candidate: Candidate, calendar: Calendar = .current) -> RecurringRule {
        let day = min(max(calendar.component(.day, from: candidate.lastDate), 1), 28)
        var rule = RecurringRule(
            merchant: candidate.merchant,
            amountMinor: candidate.amountMinor,
            currencyCode: candidate.currencyCode,
            directionRaw: "expense",
            categoryRaw: candidate.categoryName.isEmpty ? "訂閱" : candidate.categoryName,
            accountName: candidate.accountName.isEmpty ? "信用卡" : candidate.accountName,
            dayOfMonth: day
        )
        rule.frequencyRaw = "monthly"
        rule.nextDate = candidate.nextExpectedDate
        rule.enabled = true
        return rule
    }
}

// MARK: - 本機儲存（忽略記憶／提醒隱藏／到期日 sidecar／提醒開關）

enum SubscriptionRadarStore {
    private static let ignoredKey = "subscriptionRadarIgnoredKeys"
    private static let hiddenReminderKey = "subscriptionReminderHiddenKeys"
    private static let expiryKey = "subscriptionRuleExpiryDates"
    static let reminderEnabledKey = "subscriptionReminderEnabled"

    static var ignoredKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: ignoredKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: ignoredKey) }
    }

    static func ignore(_ candidate: SubscriptionRadar.Candidate) {
        var keys = ignoredKeys
        keys.insert(candidate.ignoreKey)
        ignoredKeys = keys
    }

    static var hiddenReminderKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: hiddenReminderKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: hiddenReminderKey) }
    }

    static func hideReminder(key: String) {
        var keys = hiddenReminderKeys
        keys.insert(key)
        hiddenReminderKeys = keys
    }

    /// 提醒開關預設開。
    static var reminderEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: reminderEnabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: reminderEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: reminderEnabledKey) }
    }

    private static var expiryMap: [String: Double] {
        get {
            guard let data = UserDefaults.standard.data(forKey: expiryKey) else { return [:] }
            return (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:]
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: expiryKey)
            }
        }
    }

    static func expiryDate(forRuleID ruleID: String) -> Date? {
        guard let interval = expiryMap[ruleID] else { return nil }
        return Date(timeIntervalSince1970: interval)
    }

    static func setExpiryDate(_ date: Date?, forRuleID ruleID: String) {
        var map = expiryMap
        if let date = date {
            map[ruleID] = date.timeIntervalSince1970
        } else {
            map.removeValue(forKey: ruleID)
        }
        expiryMap = map
    }
}

// MARK: - 到期日 / 每月等值計算

enum SubscriptionDueDate {

    /// 下次到期日：monthly / yearly 跟 nextDate 向前滾（冇 nextDate 就用 dayOfMonth 計）；
    /// daily / weekly 跟 nextDate 以 1 / 7 日向前滾。
    static func nextDueDate(for rule: RecurringRule, from reference: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: reference)
        let frequency = rule.frequencyRaw.lowercased()
        switch frequency {
        case "daily", "weekly":
            let step = frequency == "daily" ? 1 : 7
            var date = calendar.startOfDay(for: rule.nextDate ?? reference)
            if date < today {
                let elapsed = calendar.dateComponents([.day], from: date, to: today).day ?? 0
                let jumps = elapsed / step + 1
                date = calendar.date(byAdding: .day, value: jumps * step, to: date) ?? today
            }
            return date
        case "yearly":
            if let nextDate = rule.nextDate {
                // 保留原定月／日向前滾：2 月 29 號年費喺非閏年係 2 月 28，
                // 到閏年要返去 29，唔好逐年加一年漂移走。
                let anchor = calendar.dateComponents([.month, .day], from: nextDate)
                var date = calendar.startOfDay(for: nextDate)
                while date < today {
                    let nextYear = calendar.component(.year, from: date) + 1
                    date = clampedDate(year: nextYear, month: anchor.month ?? 1,
                                       day: anchor.day ?? 1, calendar: calendar) ?? today
                }
                return date
            }
            let day = min(max(rule.dayOfMonth, 1), 28)
            var components = calendar.dateComponents([.year, .month], from: reference)
            components.day = day
            var date = calendar.date(from: components) ?? today
            if date < today {
                date = calendar.date(byAdding: .year, value: 1, to: date) ?? today
            }
            return date
        default: // monthly（同未知頻率當 monthly）
            if let nextDate = rule.nextDate {
                // 保留原定日子向前滾：1 月 31 號到期，2 月夾到月尾，
                // 3 月要返去 31，唔好逐月加一個月漂移做 28／29 號。
                let anchorDay = calendar.component(.day, from: nextDate)
                var date = calendar.startOfDay(for: nextDate)
                while date < today {
                    let components = calendar.dateComponents([.year, .month], from: date)
                    var year = components.year ?? 2000
                    var month = (components.month ?? 1) + 1
                    if month > 12 { month = 1; year += 1 }
                    date = clampedDate(year: year, month: month, day: anchorDay,
                                       calendar: calendar) ?? today
                }
                return date
            }
            let day = min(max(rule.dayOfMonth, 1), 28)
            var components = calendar.dateComponents([.year, .month], from: reference)
            components.day = day
            var date = calendar.date(from: components) ?? today
            if date < today {
                date = calendar.date(byAdding: .month, value: 1, to: date) ?? today
            }
            return date
        }
    }

    /// 指定年／月／日，日子超出當月日數就夾到月尾。
    private static func clampedDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        var first = DateComponents()
        first.year = year
        first.month = month
        first.day = 1
        guard let monthStart = calendar.date(from: first) else { return nil }
        let daysInMonth = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 28
        var target = DateComponents()
        target.year = year
        target.month = month
        target.day = min(max(day, 1), daysInMonth)
        return calendar.date(from: target)
    }

    static func daysUntil(_ date: Date, from reference: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: reference),
            to: calendar.startOfDay(for: date)
        ).day ?? 0
    }

    /// 每月等值（顯示貨幣 minor units）：yearly ÷12、weekly ×52÷12、daily ×30。
    static func monthlyEquivalentMinor(for rule: RecurringRule) -> Int {
        let converted = FeatureStore.convertedMinor(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
        switch rule.frequencyRaw.lowercased() {
        case "yearly":
            return Int((Double(converted) / 12.0).rounded())
        case "weekly":
            return Int((Double(converted) * 52.0 / 12.0).rounded())
        case "daily":
            return converted * 30
        default:
            return converted
        }
    }

    static func monthlyTotalMinor(rules: [RecurringRule]) -> Int {
        rules.filter { $0.enabled && $0.directionRaw == "expense" }
            .reduce(0) { $0 + monthlyEquivalentMinor(for: $1) }
    }
}

// MARK: - 香港常用訂閱目錄（2026-12 參考價，撳計劃填入表格，金額可改）

enum HKSubscriptionCatalog {

    enum Category: String, CaseIterable, Identifiable {
        case video = "影視"
        case music = "音樂"
        case cloud = "雲端"
        case games = "遊戲"
        case ai = "AI"
        case utilities = "家居賬單"
        case transport = "交通月票"

        var id: String { rawValue }

        var englishLabel: String {
            switch self {
            case .video: return "Video"
            case .music: return "Music"
            case .cloud: return "Cloud"
            case .games: return "Games"
            case .ai: return "AI"
            case .utilities: return "Utilities"
            case .transport: return "Transport passes"
            }
        }

        /// 填入表格時嘅帳目分類。
        var ledgerCategoryName: String {
            switch self {
            case .utilities: return "家居水電"
            case .transport: return "交通"
            default: return "訂閱"
            }
        }
    }

    struct Plan: Identifiable, Equatable {
        var name: String
        /// 港幣月費；nil = 金額自己填（家居賬單）。
        var priceHKD: Double?
        var people: Int = 1
        /// 價錢後綴，例如「起」「約」。
        var priceSuffix: String = ""
        var id: String { name }
    }

    struct Entry: Identifiable, Equatable {
        var name: String
        var systemImage: String
        var category: Category
        var aliases: String = ""
        var plans: [Plan]
        var id: String { name }
    }

    static let priceNoteZh = "參考價（2026-12），撳計劃即填入，金額可以改；家居賬單金額自己填。"
    static let priceNoteEn = "Reference prices (Dec 2026). Tap a plan to prefill; amounts stay editable. Utility bills: enter your own amount."

    static let entries: [Entry] = [
        // 影視
        Entry(name: "YouTube Premium", systemImage: "play.rectangle.fill", category: .video, aliases: "youtube premium lite", plans: [
            Plan(name: "Lite", priceHKD: 48),
            Plan(name: "個人", priceHKD: 88),
            Plan(name: "學生", priceHKD: 58),
            Plan(name: "雙人", priceHKD: 128, people: 2),
            Plan(name: "家庭", priceHKD: 208, people: 6)
        ]),
        Entry(name: "Netflix", systemImage: "film.fill", category: .video, aliases: "netflix", plans: [
            Plan(name: "基本", priceHKD: 78),
            Plan(name: "標準", priceHKD: 98, people: 2),
            Plan(name: "高級", priceHKD: 118, people: 4)
        ]),
        Entry(name: "Disney+", systemImage: "sparkles.tv.fill", category: .video, aliases: "disney plus", plans: [
            Plan(name: "標準", priceHKD: 88, people: 2),
            Plan(name: "高級", priceHKD: 108, people: 4)
        ]),
        Entry(name: "Apple TV", systemImage: "appletv.fill", category: .video, aliases: "apple tv+", plans: [
            Plan(name: "個人／家庭共享", priceHKD: 68, people: 6)
        ]),
        // 音樂
        Entry(name: "Spotify Premium", systemImage: "music.note", category: .music, aliases: "spotify", plans: [
            Plan(name: "個人", priceHKD: 78)
        ]),
        Entry(name: "Apple Music", systemImage: "music.note.list", category: .music, aliases: "apple music", plans: [
            Plan(name: "個人", priceHKD: 78),
            Plan(name: "學生", priceHKD: 48),
            Plan(name: "家庭", priceHKD: 128, people: 6)
        ]),
        // 雲端
        Entry(name: "iCloud+", systemImage: "icloud.fill", category: .cloud, aliases: "icloud apple storage", plans: [
            Plan(name: "50GB", priceHKD: 8, people: 6),
            Plan(name: "200GB", priceHKD: 23, people: 6),
            Plan(name: "2TB", priceHKD: 68, people: 6)
        ]),
        Entry(name: "Google One", systemImage: "externaldrive.fill", category: .cloud, aliases: "google one storage", plans: [
            Plan(name: "100GB", priceHKD: 15, people: 6),
            Plan(name: "200GB", priceHKD: 23, people: 6),
            Plan(name: "2TB", priceHKD: 79, people: 6)
        ]),
        Entry(name: "Microsoft 365", systemImage: "doc.fill", category: .cloud, aliases: "microsoft office 365", plans: [
            Plan(name: "個人", priceHKD: 78),
            Plan(name: "家庭", priceHKD: 102, people: 6)
        ]),
        // 遊戲
        Entry(name: "Nintendo Switch Online", systemImage: "gamecontroller.fill", category: .games, aliases: "nintendo switch online", plans: [
            Plan(name: "個人（年費平均）", priceHKD: 13),
            Plan(name: "家庭（年費平均）", priceHKD: 25, people: 8)
        ]),
        Entry(name: "PS Plus", systemImage: "playstation.logo", category: .games, aliases: "playstation plus psn", plans: [
            Plan(name: "基本", priceHKD: 70),
            Plan(name: "升級", priceHKD: 105),
            Plan(name: "高級", priceHKD: 125)
        ]),
        Entry(name: "Xbox Game Pass", systemImage: "xbox.logo", category: .games, aliases: "xbox game pass", plans: [
            Plan(name: "Ultimate", priceHKD: 120)
        ]),
        // AI
        Entry(name: "ChatGPT Plus", systemImage: "brain.head.profile", category: .ai, aliases: "chatgpt openai plus", plans: [
            Plan(name: "Plus", priceHKD: 156, priceSuffix: "約")
        ]),
        Entry(name: "Google AI Pro", systemImage: "sparkles", category: .ai, aliases: "google ai pro gemini", plans: [
            Plan(name: "AI Pro", priceHKD: 156, people: 6, priceSuffix: "約")
        ]),
        // 家居賬單（金額自填，分類 家居水電）
        Entry(name: "中電", systemImage: "bolt.fill", category: .utilities, aliases: "clp 電力", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "港燈", systemImage: "lightbulb.fill", category: .utilities, aliases: "hk electric 電力", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "煤氣公司", systemImage: "flame.fill", category: .utilities, aliases: "towngas 煤氣", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "水務署", systemImage: "drop.fill", category: .utilities, aliases: "wsd 水費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "HKT 網上行", systemImage: "wifi", category: .utilities, aliases: "netvigator 寬頻 pccw hkt", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "CSL", systemImage: "antenna.radiowaves.left.and.right", category: .utilities, aliases: "csl 流動電話", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "SmarTone", systemImage: "antenna.radiowaves.left.and.right", category: .utilities, aliases: "smartone 數碼通 流動電話", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "3HK", systemImage: "antenna.radiowaves.left.and.right", category: .utilities, aliases: "3hk hutchison 和記 流動電話", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "HKBN", systemImage: "wifi", category: .utilities, aliases: "hkbn 香港寬頻", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        // 交通月票（分類 交通）
        Entry(name: "港鐵全月通", systemImage: "tram.fill", category: .transport, aliases: "mtr monthly pass 全月通", plans: [
            Plan(name: "全月通", priceHKD: 430, priceSuffix: "起")
        ]),
        Entry(name: "港鐵都會票", systemImage: "ticket.fill", category: .transport, aliases: "mtr city saver 都會票", plans: [
            Plan(name: "40日40程", priceHKD: 460)
        ]),
        Entry(name: "九巴月票", systemImage: "bus.fill", category: .transport, aliases: "kmb 九巴 龍運 月票", plans: [
            Plan(name: "30日月票", priceHKD: 834)
        ]),
        Entry(name: "香港電車月票", systemImage: "tram.fill", category: .transport, aliases: "tramways 電車 叮叮 月票", plans: [
            Plan(name: "月票", priceHKD: 260)
        ]),
        Entry(name: "天星小輪月票", systemImage: "ferry.fill", category: .transport, aliases: "star ferry 天星小輪 月票", plans: [
            Plan(name: "月票", priceHKD: 190)
        ])
    ]

    static func filtered(searchText: String, category: Category?) -> [Entry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { entry in
            if let category = category, entry.category != category { return false }
            if query.isEmpty { return true }
            let haystack = (entry.name + " " + entry.aliases + " " + entry.category.rawValue + " "
                + entry.plans.map { $0.name }.joined(separator: " ")).lowercased()
            return haystack.contains(query)
        }
    }
}

// MARK: - 新增／編輯表格草稿

struct SubscriptionRuleDraft: Identifiable, Equatable {
    /// 現有規則 id；新增時係新 UUID（儲存時先寫入規則）。
    var id: String
    var isNew: Bool
    var name: String
    var amountText: String
    var currencyCode: String
    /// "monthly" / "yearly"（編輯舊 daily / weekly 規則時保留原值，表格只俾揀月／年，
    /// 用戶唔改週期就唔會被改走——見 SubscriptionRuleEditorView 週期 Picker）。
    var cycleRaw: String
    var nextDate: Date
    var accountName: String
    var categoryName: String
    var expiryEnabled: Bool
    var expiryDate: Date
    var enabled: Bool

    init(
        id: String = UUID().uuidString,
        isNew: Bool = true,
        name: String = "",
        amountText: String = "",
        currencyCode: String = "HKD",
        cycleRaw: String = "monthly",
        nextDate: Date = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date(),
        accountName: String = "信用卡",
        categoryName: String = "訂閱",
        expiryEnabled: Bool = false,
        expiryDate: Date = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date(),
        enabled: Bool = true
    ) {
        self.id = id
        self.isNew = isNew
        self.name = name
        self.amountText = amountText
        self.currencyCode = currencyCode
        self.cycleRaw = cycleRaw
        self.nextDate = nextDate
        self.accountName = accountName
        self.categoryName = categoryName
        self.expiryEnabled = expiryEnabled
        self.expiryDate = expiryDate
        self.enabled = enabled
    }

    init(rule: RecurringRule) {
        // JPY／KRW 零小數位：直接用 minor 整數做文字，唔經 Double
        // （超大 minor 轉 Double 再 Int() 會溢出 crash）。
        let code = rule.currencyCode.uppercased()
        let divisor = (code == "JPY" || code == "KRW") ? 1.0 : 100.0
        let amount = Double(rule.amountMinor) / divisor
        let expiry = SubscriptionRadarStore.expiryDate(forRuleID: rule.id)
        self.init(
            id: rule.id,
            isNew: false,
            name: rule.merchant,
            amountText: divisor == 1.0 ? String(rule.amountMinor) : (amount == amount.rounded() ? String(Int(amount)) : String(format: "%.2f", amount)),
            currencyCode: rule.currencyCode,
            cycleRaw: rule.frequencyRaw.lowercased(),
            nextDate: SubscriptionDueDate.nextDueDate(for: rule),
            accountName: rule.accountName,
            categoryName: rule.categoryRaw,
            expiryEnabled: expiry != nil,
            expiryDate: expiry ?? (Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()),
            enabled: rule.enabled
        )
    }

    /// 目錄計劃填入：家居賬單／交通月票用服務名，其他加計劃名。
    init(catalogEntry: HKSubscriptionCatalog.Entry, plan: HKSubscriptionCatalog.Plan) {
        let useServiceNameOnly = catalogEntry.category == .utilities || catalogEntry.category == .transport
        let amountText: String
        if let price = plan.priceHKD {
            amountText = price == price.rounded() ? String(Int(price)) : String(format: "%.2f", price)
        } else {
            amountText = ""
        }
        let account: String
        switch catalogEntry.category {
        case .utilities: account = "銀行"
        case .transport: account = "八達通"
        default: account = "信用卡"
        }
        self.init(
            name: useServiceNameOnly ? catalogEntry.name : catalogEntry.name + " " + plan.name,
            amountText: amountText,
            currencyCode: "HKD",
            cycleRaw: "monthly",
            accountName: account,
            categoryName: catalogEntry.category.ledgerCategoryName
        )
    }

    var amountMinor: Int? {
        // 統一經 parseAmountMinor：擋 "inf"／超長數字貼上，KRW 零小數位、THB 兩位。
        SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode)
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && amountMinor != nil
    }

    /// 草稿 → RecurringRule。existing 傳入時保留 lastGeneratedMonth 等未編輯欄位。
    func makeRule(existing: RecurringRule? = nil, calendar: Calendar = .current) -> RecurringRule? {
        guard let amountMinor = amountMinor else { return nil }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty { return nil }
        var rule = existing ?? RecurringRule(merchant: trimmedName, amountMinor: amountMinor)
        rule.id = id
        rule.merchant = trimmedName
        rule.amountMinor = amountMinor
        rule.currencyCode = currencyCode
        rule.directionRaw = "expense"
        rule.categoryRaw = categoryName
        rule.accountName = accountName
        rule.dayOfMonth = min(max(calendar.component(.day, from: nextDate), 1), 28)
        rule.enabled = enabled
        rule.frequencyRaw = cycleRaw
        rule.nextDate = calendar.startOfDay(for: nextDate)
        return rule
    }
}

// MARK: - 新增／編輯 sheet（到期日等次要欄位摺疊喺「更多設定」）

struct SubscriptionRuleEditorView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.dismiss) private var dismiss

    @State private var draft: SubscriptionRuleDraft
    @State private var showingMore = false
    @State private var showingDeleteConfirm = false

    var accountOptions: [String]
    var categoryOptions: [String]
    var onSave: (SubscriptionRuleDraft) -> Void
    var onDelete: ((SubscriptionRuleDraft) -> Void)?

    init(
        draft: SubscriptionRuleDraft,
        accountOptions: [String],
        categoryOptions: [String],
        onSave: @escaping (SubscriptionRuleDraft) -> Void,
        onDelete: ((SubscriptionRuleDraft) -> Void)? = nil
    ) {
        _draft = State(initialValue: draft)
        self.accountOptions = accountOptions
        self.categoryOptions = categoryOptions
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    /// 貨幣選項同其他入帳頁一致（含 KRW／THB）；舊規則貨幣唔喺清單都要顯示到。
    private var currencyOptions: [String] {
        let options = ["HKD", "CNY", "JPY", "KRW", "THB", "USD", "EUR", "GBP"]
        return options.contains(draft.currencyCode) ? options : options + [draft.currencyCode]
    }

    private var accounts: [String] {
        accountOptions.contains(draft.accountName) ? accountOptions : accountOptions + [draft.accountName]
    }

    private var categories: [String] {
        categoryOptions.contains(draft.categoryName) ? categoryOptions : categoryOptions + [draft.categoryName]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("基本", "Basics")) {
                    TextField(t("名稱，例如 Netflix 標準", "Name, e.g. Netflix Standard"), text: $draft.name)
                    HStack(spacing: 8) {
                        TextField(t("金額", "Amount"), text: $draft.amountText)
                            .keyboardType(.decimalPad)
                        Picker(t("貨幣", "Currency"), selection: $draft.currencyCode) {
                            ForEach(currencyOptions, id: \.self) { code in
                                Text(code).tag(code)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                    if draft.amountText.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(t("家居賬單金額自己填返。", "Enter your own amount for utility bills."))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Picker(t("週期", "Cycle"), selection: $draft.cycleRaw) {
                        Text(t("每月", "Monthly")).tag("monthly")
                        Text(t("每年", "Yearly")).tag("yearly")
                        if draft.cycleRaw == "daily" {
                            Text(t("每日（舊規則）", "Daily (existing)")).tag("daily")
                        }
                        if draft.cycleRaw == "weekly" {
                            Text(t("每週（舊規則）", "Weekly (existing)")).tag("weekly")
                        }
                    }
                    .pickerStyle(.segmented)
                    DatePicker(t("下次扣款日", "Next charge date"), selection: $draft.nextDate, displayedComponents: .date)
                    if draft.cycleRaw == "yearly", let amountMinor = draft.amountMinor {
                        Text(t("每月等值約 ", "Monthly equivalent ≈ ")
                            + FeatureStore.maskedBalanceText(
                                Int((Double(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: draft.currencyCode)) / 12.0).rounded())
                            ))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .listRowBackground(Theme.card)

                Section(t("戶口與分類", "Account & category")) {
                    Picker(t("戶口", "Account"), selection: $draft.accountName) {
                        ForEach(accounts, id: \.self) { name in
                            Text(DisplayNames.localized(name)).tag(name)
                        }
                    }
                    Picker(t("分類", "Category"), selection: $draft.categoryName) {
                        ForEach(categories, id: \.self) { name in
                            Text(DisplayNames.localized(name)).tag(name)
                        }
                    }
                }
                .listRowBackground(Theme.card)

                Section {
                    DisclosureGroup(t("更多設定", "More options"), isExpanded: $showingMore) {
                        Toggle(t("設到期日（試用／合約完）", "Set expiry date (trial / contract end)"), isOn: $draft.expiryEnabled)
                        if draft.expiryEnabled {
                            DatePicker(t("到期日", "Expiry date"), selection: $draft.expiryDate, displayedComponents: .date)
                        }
                        Toggle(t("啟用（自動產生待確認）", "Enabled (auto-create pending)"), isOn: $draft.enabled)
                    }
                }
                .listRowBackground(Theme.card)

                if !draft.isNew, onDelete != nil {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label(t("刪除呢個訂閱", "Delete this subscription"), systemImage: "trash")
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(draft.isNew ? t("新增訂閱", "Add subscription") : t("編輯訂閱", "Edit subscription"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("儲存", "Save")) {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
            .confirmationDialog(
                t("刪除「\(draft.name)」？", "Delete \"\(draft.name)\"?"),
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button(t("刪除", "Delete"), role: .destructive) {
                    onDelete?(draft)
                    dismiss()
                }
                Button(t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(t("規則會刪除，已經入帳嘅交易唔受影響。", "The rule will be removed. Recorded transactions are not affected."))
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 訂閱目錄（搜尋 + 分類篩選；撳計劃填入新增表格）

struct SubscriptionCatalogView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var searchText = ""
    @State private var selectedCategory: HKSubscriptionCatalog.Category? = nil

    var onPick: (HKSubscriptionCatalog.Entry, HKSubscriptionCatalog.Plan) -> Void

    init(onPick: @escaping (HKSubscriptionCatalog.Entry, HKSubscriptionCatalog.Plan) -> Void) {
        self.onPick = onPick
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var filteredEntries: [HKSubscriptionCatalog.Entry] {
        HKSubscriptionCatalog.filtered(searchText: searchText, category: selectedCategory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t(HKSubscriptionCatalog.priceNoteZh, HKSubscriptionCatalog.priceNoteEn))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.secondaryText)
                TextField(t("搜尋服務…", "Search services…"), text: $searchText)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("清除搜尋", "Clear search"))
                }
            }
            .padding(.horizontal, 10)
            .background(Theme.cardLight)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    categoryChip(title: t("全部", "All"), isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(HKSubscriptionCatalog.Category.allCases) { category in
                        categoryChip(
                            title: t(category.rawValue, category.englishLabel),
                            isSelected: selectedCategory == category
                        ) {
                            selectedCategory = category
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            if filteredEntries.isEmpty {
                Text(t("搵唔到，試吓其他關鍵字。", "No matches. Try another keyword."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], alignment: .leading, spacing: 10) {
                    ForEach(filteredEntries) { entry in
                        entryCard(entry)
                    }
                }
            }
        }
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .fontWeight(isSelected ? .bold : .regular)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(isSelected ? Theme.accent.opacity(0.22) : Theme.cardLight)
                .foregroundStyle(isSelected ? Theme.accent : Theme.text)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(isSelected ? Theme.accent : Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func entryCard(_ entry: HKSubscriptionCatalog.Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: entry.systemImage)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.accent.opacity(0.14))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(DisplayNames.localized(entry.name))
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(t(entry.category.rawValue, entry.category.englishLabel))
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            ForEach(entry.plans) { plan in
                Button {
                    onPick(entry, plan)
                } label: {
                    HStack(spacing: 8) {
                        Text(DisplayNames.localized(plan.name))
                            .font(.caption)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Text(planPriceText(plan))
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Theme.cardLight)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
    }

    private func planPriceText(_ plan: HKSubscriptionCatalog.Plan) -> String {
        guard let price = plan.priceHKD else {
            return t("自填金額／月", "Your amount/mo")
        }
        let priceText = price == price.rounded() ? String(Int(price)) : String(format: "%.2f", price)
        var text = plan.priceSuffix == "約"
            ? t("約HK$", "≈HK$") + priceText + t("／月", "/mo")
            : "HK$" + priceText + plan.priceSuffix + t("／月", "/mo")
        if plan.people > 1 {
            text += t("・每人約 $", " · ≈$") + String(format: "%.1f", price / Double(plan.people))
        }
        return text
    }
}

// MARK: - 細行提醒 banner（3 日內到期，一行；✕ 隱藏嗰一次；有總開關）

struct SubscriptionReminderBannerView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage(SubscriptionRadarStore.reminderEnabledKey) private var reminderEnabled = true
    @State private var loadedRules: [RecurringRule] = []
    @State private var hiddenKeys: Set<String> = []

    /// 傳入 rules 就用傳入嘅；唔傳就自己讀 FeatureStore.recurringRules。
    var rules: [RecurringRule]?

    init(rules: [RecurringRule]? = nil) {
        self.rules = rules
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private struct DueItem: Identifiable {
        var rule: RecurringRule
        var date: Date
        var days: Int
        var isExpiry: Bool
        var key: String
        var id: String { key }
    }

    private var dueItems: [DueItem] {
        let effectiveRules = rules ?? loadedRules
        var items: [DueItem] = []
        for rule in effectiveRules where rule.enabled && rule.directionRaw == "expense" {
            let dueDate = SubscriptionDueDate.nextDueDate(for: rule)
            let dueDays = SubscriptionDueDate.daysUntil(dueDate)
            let expiryDate = SubscriptionRadarStore.expiryDate(forRuleID: rule.id)
            let expiryDays = expiryDate.map { SubscriptionDueDate.daysUntil($0) }
            // 到期日（試用／合約完）喺 3 日內而且早過扣款日，優先提示到期。
            if let expiryDate = expiryDate, let expiryDays = expiryDays,
               expiryDays >= 0 && expiryDays <= 3 && !(dueDays >= 0 && dueDays <= 3) {
                let key = reminderKey(rule: rule, date: expiryDate)
                if !hiddenKeys.contains(key) {
                    items.append(DueItem(rule: rule, date: expiryDate, days: expiryDays, isExpiry: true, key: key))
                }
            } else if dueDays >= 0 && dueDays <= 3 {
                let key = reminderKey(rule: rule, date: dueDate)
                if !hiddenKeys.contains(key) {
                    items.append(DueItem(rule: rule, date: dueDate, days: dueDays, isExpiry: false, key: key))
                }
            }
        }
        return items.sorted { $0.days < $1.days }
    }

    private func reminderKey(rule: RecurringRule, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return rule.id + "|" + formatter.string(from: date) + "|" + String(rule.amountMinor)
    }

    var body: some View {
        Group {
            if reminderEnabled, let item = dueItems.first {
                HStack(spacing: 6) {
                    Image(systemName: "bell.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.expense)
                    Text(bannerText(item))
                        .font(.caption)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        SubscriptionRadarStore.hideReminder(key: item.key)
                        hiddenKeys = SubscriptionRadarStore.hiddenReminderKeys
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("隱藏呢個提醒", "Hide this reminder"))
                }
                .padding(.leading, 10)
                .padding(.vertical, 2)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    HStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.expense)
                            .frame(width: 3)
                        Spacer()
                    }
                )
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
            }
        }
        .onAppear {
            loadedRules = FeatureStore.recurringRules
            hiddenKeys = SubscriptionRadarStore.hiddenReminderKeys
        }
    }

    private func bannerText(_ item: DueItem) -> String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish(code: appLanguage) {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMM d"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "M月d日"
        }
        let when = item.days <= 0 ? t("今日", "today") : t("\(item.days) 日後", "in \(item.days)d")
        let action = item.isExpiry ? t("即將到期", "ending soon") : t("即將扣款", "charging soon")
        let amount = FeatureStore.maskedBalanceText(
            FeatureStore.convertedMinor(amountMinor: item.rule.amountMinor, currencyCode: item.rule.currencyCode)
        )
        var text = item.rule.merchant + " " + action + " " + formatter.string(from: item.date)
            + "（" + when + "）・" + amount
        let others = dueItems.count - 1
        if others > 0 {
            text += t("・另有 \(others) 個", " · +\(others) more")
        }
        return text
    }
}

// MARK: - 訂閱雷達全頁（雷達候選／我的訂閱／目錄摺疊／提醒開關）

struct SubscriptionRadarView: View {
    var transactions: [LedgerTransaction]

    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage(SubscriptionRadarStore.reminderEnabledKey) private var reminderEnabled = true
    @State private var rules: [RecurringRule] = []
    @State private var ignoredKeys: Set<String> = []
    @State private var draft: SubscriptionRuleDraft? = nil
    @State private var showingCatalog = false
    @State private var message = ""

    init(transactions: [LedgerTransaction] = []) {
        self.transactions = transactions
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var candidates: [SubscriptionRadar.Candidate] {
        SubscriptionRadar.detect(
            transactions: transactions,
            existingRules: rules,
            ignoredKeys: ignoredKeys
        )
    }

    private var accountOptions: [String] {
        var options = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]
        for transaction in transactions where !options.contains(transaction.accountName) {
            options.append(transaction.accountName)
        }
        for rule in rules where !options.contains(rule.accountName) {
            options.append(rule.accountName)
        }
        return options
    }

    private var categoryOptions: [String] {
        var options = ExpenseCategory.allCases.map { $0.rawValue }
        for custom in FeatureStore.customCategories where !options.contains(custom.name) {
            options.append(custom.name)
        }
        return options
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                summaryCard
                SubscriptionReminderBannerView(rules: rules)
                radarSection
                mySubscriptionsSection
                catalogSection
                reminderToggleRow
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .onAppear { reload() }
        .sheet(item: $draft) { currentDraft in
            SubscriptionRuleEditorView(
                draft: currentDraft,
                accountOptions: accountOptions,
                categoryOptions: categoryOptions,
                onSave: { savedDraft in saveDraft(savedDraft) },
                onDelete: currentDraft.isNew ? nil : { deletedDraft in deleteDraft(deletedDraft) }
            )
        }
    }

    private func reload() {
        rules = FeatureStore.recurringRules
        ignoredKeys = SubscriptionRadarStore.ignoredKeys
    }

    // MARK: 總覽

    private var summaryCard: some View {
        let monthlyTotal = SubscriptionDueDate.monthlyTotalMinor(rules: rules)
        let enabledCount = rules.filter { $0.enabled && $0.directionRaw == "expense" }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(t("訂閱每月共", "Subscriptions per month"))
                .font(.caption)
                .foregroundStyle(Theme.heroCaption)
            Text(FeatureStore.maskedBalanceText(monthlyTotal))
                .font(.title)
                .fontWeight(.bold)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(t("\(enabledCount) 個啟用中・年費已除 12 計入每月等值",
                   "\(enabledCount) active · yearly plans counted as ÷12 monthly"))
                .font(.caption)
                .foregroundStyle(Theme.heroCaption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: 雷達候選

    private var radarSection: some View {
        let detected = candidates
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: t("訂閱雷達（自動偵測）", "Subscription radar (auto-detected)"),
                systemImage: "dot.radiowaves.left.and.right"
            )
            if detected.isEmpty {
                Text(t("未偵測到定期扣款（計分制：相隔約一個月、日子同金額接近先提示）。",
                       "No recurring charges detected (scoring: ~monthly gap, similar day and amount)."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(detected) { candidate in
                    candidateCard(candidate)
                }
            }
        }
    }

    private func candidateCard(_ candidate: SubscriptionRadar.Candidate) -> some View {
        let isCertain = candidate.confidence == .certain
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.merchant)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text((isCertain ? t("肯定係訂閱", "Likely subscription") : t("疑似訂閱", "Possible subscription"))
                        + "・" + t("\(candidate.score) 分", "\(candidate.score) pts")
                        + "・" + t("\(candidate.count) 筆", "\(candidate.count) charges"))
                        .font(.caption)
                        .foregroundStyle(isCertain ? Theme.accent : Theme.heroCaption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Text(FeatureStore.maskedBalanceText(
                    FeatureStore.convertedMinor(amountMinor: candidate.amountMinor, currencyCode: candidate.currencyCode)
                ))
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.expense)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }

            Text(t("下次預計 ", "Next expected ") + dateText(candidate.nextExpectedDate)
                + t("・約每 \(candidate.averageGapDays) 日", " · every ~\(candidate.averageGapDays) days")
                + (candidate.priceUp ? t("・已加價", " · price up") : ""))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if !candidate.reasons.isEmpty {
                Text(candidate.reasons.map { reasonText($0) }.joined(separator: "、"))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DisclosureGroup(t("證據（\(candidate.evidence.count) 筆）", "Evidence (\(candidate.evidence.count))")) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(candidate.evidence) { item in
                        HStack(spacing: 8) {
                            Text(dateText(item.date))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Text(item.categoryName)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(FeatureStore.maskedBalanceText(
                                FeatureStore.convertedMinor(amountMinor: item.amountMinor, currencyCode: item.currencyCode)
                            ))
                            .font(.caption)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)
            .foregroundStyle(Theme.accent)

            HStack(spacing: 10) {
                Button {
                    confirmCandidate(candidate)
                } label: {
                    Label(isCertain ? t("加入訂閱", "Add as subscription") : t("係訂閱，加入", "Yes, add"),
                          systemImage: "plus.circle.fill")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Theme.accent.opacity(0.18))
                        .foregroundStyle(Theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                Button {
                    SubscriptionRadarStore.ignore(candidate)
                    ignoredKeys = SubscriptionRadarStore.ignoredKeys
                    message = t("已忽略，唔再提示：\(candidate.merchant)",
                                "Ignored, will not suggest again: \(candidate.merchant)")
                } label: {
                    Text(t("忽略", "Ignore"))
                        .font(.caption)
                        .frame(minWidth: 72, minHeight: 44)
                        .background(Theme.cardLight)
                        .foregroundStyle(Theme.secondaryText)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
    }

    private func confirmCandidate(_ candidate: SubscriptionRadar.Candidate) {
        var updated = FeatureStore.recurringRules
        let rule = SubscriptionRadar.makeRule(from: candidate)
        updated.append(rule)
        FeatureStore.recurringRules = updated
        rules = updated
        message = t("已加入訂閱：\(candidate.merchant)（每月 \(rule.dayOfMonth) 號）",
                    "Added subscription: \(candidate.merchant) (monthly, day \(rule.dayOfMonth))")
    }

    private func reasonText(_ reason: SubscriptionRadar.Reason) -> String {
        switch reason {
        case .monthlyGap: return t("相隔約一個月", "~monthly gap")
        case .similarDay: return t("每月差唔多日子", "similar day monthly")
        case .closeDay: return t("日子接近", "close day")
        case .sameAmount: return t("金額一樣", "same amount")
        case .similarAmount: return t("金額接近", "similar amount")
        case .subscriptionCategory: return t("訂閱／電訊分類", "subscription/telecom category")
        case .knownMerchant: return t("已知訂閱商戶", "known subscription merchant")
        case .dailyCategory: return t("日常分類扣分", "daily category penalty")
        case .threePlusRegular: return t("3 筆或以上規律", "3+ regular charges")
        }
    }

    // MARK: 我的訂閱（撳行編輯，刪除喺編輯頁確認）

    private var mySubscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                sectionHeader(title: t("我的訂閱", "My subscriptions"), systemImage: "repeat.circle.fill")
                Spacer(minLength: 4)
                Button {
                    draft = SubscriptionRuleDraft()
                } label: {
                    Label(t("新增", "Add"), systemImage: "plus")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Theme.accent.opacity(0.18))
                        .foregroundStyle(Theme.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            if rules.isEmpty {
                Text(t("未有訂閱規則。撳「新增」，或者喺下面目錄揀計劃填入。",
                       "No subscription rules yet. Tap Add, or pick a plan from the catalog below."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(rules) { rule in
                    ruleRow(rule)
                }
            }
        }
    }

    private func ruleRow(_ rule: RecurringRule) -> some View {
        let dueDate = SubscriptionDueDate.nextDueDate(for: rule)
        let expiry = SubscriptionRadarStore.expiryDate(forRuleID: rule.id)
        return Button {
            draft = SubscriptionRuleDraft(rule: rule)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "repeat.circle.fill")
                    .foregroundStyle(rule.enabled ? Theme.accent : Theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(Theme.accent.opacity(0.14))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.merchant)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(rule.enabled ? Theme.text : Theme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(cycleText(rule) + "・" + t("下次 ", "Next ") + dateText(dueDate)
                        + "・" + rule.categoryRaw + "・" + rule.accountName
                        + (rule.enabled ? "" : t("・已停用", " · disabled"))
                        + (expiry.map { t("・到期 ", " · ends ") + dateText($0) } ?? ""))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(FeatureStore.maskedBalanceText(
                        FeatureStore.convertedMinor(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
                    ))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    if rule.frequencyRaw.lowercased() == "yearly" {
                        Text(t("每月約 ", "≈") + FeatureStore.maskedBalanceText(SubscriptionDueDate.monthlyEquivalentMinor(for: rule)) + t("／月", "/mo"))
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.top, 4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func cycleText(_ rule: RecurringRule) -> String {
        switch rule.frequencyRaw.lowercased() {
        case "yearly": return t("每年", "Yearly")
        case "weekly": return t("每週", "Weekly")
        case "daily": return t("每日", "Daily")
        default: return t("每月", "Monthly")
        }
    }

    // MARK: 目錄（摺疊）

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $showingCatalog) {
                SubscriptionCatalogView { entry, plan in
                    draft = SubscriptionRuleDraft(catalogEntry: entry, plan: plan)
                }
                .padding(.top, 10)
            } label: {
                sectionHeader(title: t("香港常用訂閱目錄", "Popular HK subscriptions"), systemImage: "list.bullet.rectangle.fill")
            }
            .padding(12)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
        }
    }

    private var reminderToggleRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.fill")
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("扣款提醒", "Charge reminders"))
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
                Text(t("到期前 3 日喺頁頂細行提示，可撳 ✕ 隱藏嗰一次。",
                       "One-line banner at the top within 3 days of a charge; tap ✕ to hide that instance."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $reminderEnabled)
                .labelsHidden()
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
    }

    private func sectionHeader(title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish(code: appLanguage) {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMM d, yyyy"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "yyyy年M月d日"
        }
        return formatter.string(from: date)
    }

    // MARK: 儲存／刪除

    private func saveDraft(_ savedDraft: SubscriptionRuleDraft) {
        var updated = FeatureStore.recurringRules
        let existing = updated.first { $0.id == savedDraft.id }
        guard let rule = savedDraft.makeRule(existing: existing) else { return }
        if let index = updated.firstIndex(where: { $0.id == rule.id }) {
            updated[index] = rule
        } else {
            updated.append(rule)
        }
        FeatureStore.recurringRules = updated
        SubscriptionRadarStore.setExpiryDate(
            savedDraft.expiryEnabled ? Calendar.current.startOfDay(for: savedDraft.expiryDate) : nil,
            forRuleID: rule.id
        )
        rules = updated
        message = t("已儲存：\(rule.merchant)", "Saved: \(rule.merchant)")
    }

    private func deleteDraft(_ deletedDraft: SubscriptionRuleDraft) {
        var updated = FeatureStore.recurringRules
        updated.removeAll { $0.id == deletedDraft.id }
        FeatureStore.recurringRules = updated
        SubscriptionRadarStore.setExpiryDate(nil, forRuleID: deletedDraft.id)
        rules = updated
        message = t("已刪除：\(deletedDraft.name)", "Deleted: \(deletedDraft.name)")
    }
}
