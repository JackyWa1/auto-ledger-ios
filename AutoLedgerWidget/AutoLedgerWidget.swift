import SwiftUI
import WidgetKit
import AppIntents
import SwiftData

// Overnight round2：貨幣小數位 minimal copy（widget target
// 唔可以共用 app 嘅 Models.swift）。定義以 app 嘅
// CurrencyMinorUnits 為準，改嗰邊要同步改呢度：JPY／KRW／
// VND／IDR 零位、KWD／BHD／OMR 三位、其餘兩位。
private enum CurrencyMinorUnits {
    /// Round55 fuzz3：貨幣代碼變體（全形／零寬夾雜）同
    /// app CurrencyMinorUnits.normalizedCode 同一把尺，
    /// 唔好 JPY 變體當兩位小數顯示差 100 倍。
    static func normalizedCode(_ currencyCode: String) -> String {
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}",
            "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}",
            "\u{202D}", "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}",
            "\u{00AD}"
        ]
        // Round71 fuzz4：內部空白（NBSP／thin space 夾喺
        // 代碼中間「HK\u{00A0}D」）以前 trim 唔走，認唔到
        // 貨幣跌 HKD／兩位小數。代碼唔會有空白，一律剝走
        // （同 app CurrencyMinorUnits.normalizedCode 一致）。
        return String(String.UnicodeScalarView(
            currencyCode.unicodeScalars.filter {
                !invisible.contains($0)
                    && !CharacterSet.whitespacesAndNewlines
                        .contains($0)
            }))
            .folding(options: [.widthInsensitive], locale: nil)
            .uppercased()
    }

    static func exponent(for currencyCode: String) -> Int {
        switch normalizedCode(currencyCode) {
        case "JPY", "KRW", "VND", "IDR":
            return 0
        case "KWD", "BHD", "OMR":
            return 3
        default:
            return 2
        }
    }

    static func divisor(for currencyCode: String) -> Double {
        switch exponent(for: currencyCode) {
        case 0: return 1.0
        case 3: return 1000.0
        default: return 100.0
        }
    }
}

// Meowneys Widget 款 A：深啡奶油。
// 小：今日＋本週／本月框。中：四頁切換（合一／待確認／分類／最近），
// 箭咀＋圓點，待確認頁可直接確認／忽略（AppIntent 寫共用 store，
// 唔使開 app；store 掂唔到就排隊，app 開嗰陣套用）。
// 鎖屏：圓形／長方形／inline。金額一律 privacySensitive（鎖機遮蔽），
// placeholder 唔用假金額（全 0＋redacted 骨架），撳 widget 用 widgetURL
// 深連結（meowneys://summary|pending|categories|recent）開 app 對應頁。

private let appGroupID = resolvedAppGroupID(requested: "group.com.wong.autoledger")

// 簽名工具（AltStore／萬能簽等）會將 App Group 改寫成
// group.com.wong.autoledger.<TEAMID>，並記錄喺 Info.plist ALTAppGroups；
// 寫死原名就會讀唔到共用資料（Widget 顯示 0）。運行時解析：
// ALTAppGroups → embedded.mobileprovision 授權 groups → 原名。
func resolvedAppGroupID(requested: String) -> String {
    var candidates: [String] = []
    func add(_ s: String) { if s.hasPrefix("group."), !candidates.contains(s) { candidates.append(s) } }
    if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { alt.forEach(add) }
    if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? String { add(alt) }
    if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
       let data = try? Data(contentsOf: url),
       let text = String(data: data, encoding: .isoLatin1),
       let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>"),
       let plistData = String(text[start.lowerBound..<end.upperBound]).data(using: .utf8),
       let obj = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
       let dict = obj as? [String: Any],
       let ents = dict["Entitlements"] as? [String: Any],
       let groups = ents["com.apple.security.application-groups"] as? [String] {
        groups.forEach(add)
    }
    // 優先揀同 requested 同源（改寫版係 requested + .TEAMID），
    // 避免揀錯 watch group；再驗證 container 真係開到。
    let matching = candidates.filter { ($0 == requested || $0.hasPrefix(requested + ".")) && !$0.hasPrefix(requested + ".watch") }
    for id in matching + candidates {
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil { return id }
    }
    return matching.first ?? requested
}


/// 星期一制週界（同 app 快照／統計頁一致，唔跟 locale firstWeekday）。
/// 唔可以用 weekOfYear granularity：zh_HK／en_US 週首係星期日，
/// 星期六快照去到星期日會俾當新週歸零、星期日快照去到星期一
/// 又唔歸零。App／Watch／WatchWidget 有同一份公式，要同步改。
func mondayWeekStart(containing date: Date, calendar: Calendar = .current) -> Date {
    let today = calendar.startOfDay(for: date)
    let daysFromMonday = (calendar.component(.weekday, from: today) + 5) % 7
    return calendar.date(byAdding: .day, value: -daysFromMonday, to: today) ?? today
}

func isSameMondayWeek(_ lhs: Date, _ rhs: Date, calendar: Calendar = .current) -> Bool {
    mondayWeekStart(containing: lhs, calendar: calendar)
        == mondayWeekStart(containing: rhs, calendar: calendar)
}

struct PendingItem: Codable {
    var fingerprint: String
    var merchant: String
    var minor: Int
    var direction: String
    var date: Double
    var category: String
    var categoryEn: String
    // OvernightD：「請核對」標記（app 快照寫入）。Optional 兼容
    // 舊快照 JSON；nil = 未知，當要核對處理，唔俾 widget 確認，
    // 等 app 刷新快照先放行，唔好俾舊快照變成繞過核對嘅後門。
    var needsReview: Bool? = nil
    var requiresReview: Bool { needsReview ?? true }
}
struct RecentItem: Codable {
    var merchant: String
    var minor: Int
    var date: Double
    var category: String
    var categoryEn: String
    var direction: String
}
struct CategoryItem: Codable {
    var name: String
    var nameEn: String
    var minor: Int
}
struct QueuedAction: Codable {
    var action: String
    var fingerprint: String
    // Round24：交易日期同 fingerprint 一齊做身份（同 app
    // WidgetSnapshot.QueuedAction 同步；同 fingerprint 多筆
    // 嗰陣 app 先對得啱嗰一筆，唔會確認埋另一筆 pending）。
    var date: Double? = nil
}

struct LedgerEntry: TimelineEntry {
    var date: Date
    var todayExpenseMinor: Int
    var weekExpenseMinor: Int
    var pendingCount: Int
    var monthExpenseMinor: Int
    var budgetMinor: Int
    var pendingItems: [PendingItem]
    var recentItems: [RecentItem]
    var categories: [CategoryItem]
    var page: Int
    var pendingIndex: Int
    var displayCurrency: String
    var hideBalances: Bool
    var isEnglish: Bool
    // placeholder 骨架用：true 嗰陣成個 view redacted，唔出假金額。
    var isPlaceholder: Bool = false
    var budgetFraction: Double {
        guard budgetMinor > 0 else { return 0 }
        return min(1, max(0, Double(monthExpenseMinor) / Double(budgetMinor)))
    }
    var budgetPercent: Int { Int((budgetFraction * 100).rounded()) }
    var budgetLeftMinor: Int { max(0, budgetMinor - monthExpenseMinor) }
    var dailyAverageMinor: Int {
        // Overnight round22：同 app DailyAverageCalculator 一致
        // 四捨五入（以前整數除法截尾）。Double(Int.max) 係
        // 2^63，monthExpenseMinor 飽和嗰陣 Int(Double) crash，
        // 要先比較再回 Int.max。
        let days = max(1, Calendar.current.component(.day, from: date))
        let average = (Double(monthExpenseMinor) / Double(days)).rounded()
        if average >= Double(Int.max) { return Int.max }
        if average <= Double(Int.min) { return Int.min }
        return Int(average)
    }
    var currentPending: PendingItem? {
        guard !pendingItems.isEmpty else { return nil }
        return pendingItems[min(max(0, pendingIndex), pendingItems.count - 1)]
    }
    var currentPendingPosition: Int {
        guard !pendingItems.isEmpty else { return 0 }
        return min(max(0, pendingIndex), pendingItems.count - 1) + 1
    }
}

/// Overnight round14：飽和加法（同 app FeatureStore.saturatingAddMinor
/// 同一約定，widget target 冇共用 code）。快照總額喺 app 嗰邊係
/// 飽和加法，損壞大額數據可以去到 Int.max；樂觀更新以前用普通
/// `+ item.minor`，確認一筆就會 overflow crash 個 widget extension。
func saturatingAddMinor(_ lhs: Int, _ rhs: Int) -> Int {
    let (sum, overflow) = lhs.addingReportingOverflow(rhs)
    guard overflow else { return sum }
    return rhs > 0 ? Int.max : Int.min
}

/// Overnight round22：分類佔比整數百分比（最大餘數法，同 app
/// LedgerStats.categorySharePercents 一致；widget target 冇共用
/// code）。逐行獨立四捨五入三個 1/3 出 33+33+33=99%。
func categorySharePercents(minors: [Int]) -> [Int] {
    // Round71 fuzz4：總額用 Double 累計——以前飽和 Int
    // 加法，兩行 Int.max（損壞快照）總額夾做 Int.max，
    // 每行佔比計出 100%，加埋 200%。
    let total = minors.reduce(0.0) { $0 + Double($1) }
    guard total > 0, !minors.isEmpty else { return minors.map { _ in 0 } }
    guard minors.allSatisfy({ $0 >= 0 }) else {
        return minors.map {
            Int((min(max(Double($0) / total, 0), 1) * 100).rounded())
        }
    }
    let exact = minors.map { Double($0) / total * 100 }
    var percents = exact.map { Int($0) }
    var remaining = 100 - percents.reduce(0, +)
    let order = minors.indices.sorted {
        let leftRemainder = exact[$0] - Double(percents[$0])
        let rightRemainder = exact[$1] - Double(percents[$1])
        if leftRemainder != rightRemainder {
            return leftRemainder > rightRemainder
        }
        if minors[$0] != minors[$1] { return minors[$0] > minors[$1] }
        return $0 < $1
    }
    for index in order where remaining > 0 {
        percents[index] += 1
        remaining -= 1
    }
    return percents
}

enum SnapshotStore {
    /// Round31：intent 可能並行（連撳確認＋忽略、切頁撞確認）。
    /// 快照係 read-modify-write，冇鎖嗰陣兩個 intent 可以同時
    /// 「認領」同一筆，待確認數扣兩次、總額加兩次。所有改
    /// 快照／排隊嘅 intent 共用一把遞迴鎖串行化。
    static let lock = NSRecursiveLock()

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    /// Round55 fuzz3：逐筆容錯解碼。一筆損壞（型別錯／
    /// 缺欄位／1e400 溢出數字）以前令成份清單 JSON 解碼
    /// 失敗——待確認 badge 有數、清單頁話「冇待確認」，
    /// 全部筆一齊唔見。而家壞筆跳過、好筆照顯示。
    /// 超長原始字串（損壞 defaults）直接拒，唔好喺
    /// widget extension 入面解幾 MB JSON 俾系統殺。
    private struct FailableDecodable<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws {
            value = try? T(from: decoder)
        }
    }

    static func decodeList<T: Decodable>(
        _ type: T.Type, key: String
    ) -> [T] {
        guard let raw = defaults?.string(forKey: key),
              raw.count <= 2_000_000,
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(
                  [FailableDecodable<T>].self, from: data)
        else { return [] }
        return decoded.compactMap { $0.value }
    }

    // MARK: Round55 fuzz3 快照項目清洗
    // 快照係跨 process defaults 數據，損壞／舊版寫入可以
    // 有方向變體、淨不可見商戶、負金額、非有限日期、
    // 重複分類。顯示同樂觀更新之前一律清洗，唔好俾
    // 用家照住錯方向／錯金額撳確認。

    static func normalizedDirection(_ raw: String) -> String {
        let normalized = raw
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalized == "income" || normalized == "transfer"
            ? normalized : "expense"
    }

    /// 淨不可見／空白商戶回空字串，view 會出「未知商戶」；
    /// 有實質內容原樣保留（emoji ZWJ 唔拆）。
    static func sanitizedName(_ raw: String) -> String {
        let substantive = raw.unicodeScalars.contains { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !(0x200B...0x200F).contains(scalar.value)
                && !(0x202A...0x202E).contains(scalar.value)
                && !(0x2060...0x2064).contains(scalar.value)
                && !(0x2066...0x2069).contains(scalar.value)
                && !(0xFE00...0xFE0F).contains(scalar.value)
                && scalar.value != 0xFEFF
                && scalar.value != 0x00AD
        }
        return substantive
            ? raw.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
    }

    /// 日期要有限兼喺合理範圍（1970 前交易容許，9999 年
    /// 後唔容許）：NaN 日期以前令最近清單排序 comparator
    /// 唔一致、待確認掣永遠 match 唔到（abs(NaN) 比較
    /// 永遠 false），嗰筆喺 widget 死咗。
    static func isValidItemDate(_ date: Double) -> Bool {
        date.isFinite && date > -2_208_988_800
            && date < 253_402_300_800
    }

    /// Round71 fuzz4：fingerprint 清洗（剝不可見＋trim）。
    /// 快照 fingerprint 夾空白／零寬嗰陣，intent 帶住變體
    /// 去查 store／排隊 exact 對唔上——樂觀更新移除咗嗰筆
    /// 加埋總額，但帳永遠入唔到。清洗後同 store 原
    /// fingerprint 一致；淨不可見當冇身份，嗰筆唔出。
    static func cleanedFingerprint(_ raw: String) -> String {
        String(String.UnicodeScalarView(raw.unicodeScalars.filter {
            !(0x200B...0x200F).contains($0.value)
                && !(0x202A...0x202E).contains($0.value)
                && !(0x2060...0x2064).contains($0.value)
                && !(0x2066...0x2069).contains($0.value)
                && !(0xFE00...0xFE0F).contains($0.value)
                && $0.value != 0xFEFF && $0.value != 0x00AD
        })).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Round71 fuzz4：分類身份 key（同 app identityKey／
    /// canonicalCategoryRaw 子集：剝不可見、全形摺疊、
    /// 小寫、常用簡體分類字、英文別名）。「餐饮／餐飲／
    /// Dining／餐飲+零寬」以前喺 donut 出幾行同一分類，
    /// 確認嗰陣分類金額加落「其他」唔加落嗰行。
    static func categoryIdentityKey(_ raw: String) -> String {
        let folded = cleanedFingerprint(raw)
            .folding(options: [.widthInsensitive, .caseInsensitive],
                     locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let simp: [Character: Character] = [
            "饮": "飲", "购": "購", "娱": "娛", "乐": "樂",
            "医": "醫", "疗": "療", "学": "學", "习": "習",
            "费": "費", "订": "訂", "阅": "閱", "个": "個",
            "户": "戶", "储": "儲", "达": "達", "宝": "寶",
            "贷": "貸", "还": "還", "汇": "匯", "币": "幣",
            "饭": "飯", "厅": "廳", "馆": "館", "场": "場",
            "饰": "飾", "杂": "雜", "电": "電", "险": "險",
            "运": "運", "动": "動", "游": "遊", "机": "機",
            "话": "話", "网": "網", "络": "絡", "宽": "寬",
            "频": "頻", "卫": "衛", "纸": "紙", "药": "藥",
            "宠": "寵", "猫": "貓", "儿": "兒", "书": "書",
            "报": "報", "软": "軟", "戏": "戲", "视": "視",
            "会": "會", "员": "員", "卖": "賣", "递": "遞",
            "丰": "豐", "邮": "郵", "记": "記", "录": "錄",
            "单": "單", "结": "結", "余": "餘", "额": "額",
            "奖": "獎", "红": "紅", "补": "補", "贴": "貼",
            "门": "門", "东": "東", "亚": "亞", "农": "農",
            "业": "業", "货": "貨", "债": "債", "马": "馬",
            "来": "來", "宾": "賓", "么": "麼", "这": "這",
            "们": "們", "为": "為", "与": "與", "对": "對",
            "时": "時", "间": "間", "过": "過", "进": "進",
            "远": "遠", "选": "選", "择": "擇", "买": "買",
            "读": "讀", "说": "說", "语": "語", "认": "認",
            "识": "識", "谢": "謝", "请": "請", "问": "問",
            "题": "題", "点": "點", "开": "開", "关": "關",
            "闻": "聞", "听": "聽", "见": "見", "观": "觀",
            "览": "覽", "觉": "覺", "梦": "夢", "欢": "歡",
            "庆": "慶", "节": "節", "礼": "禮", "诞": "誕",
            "圣": "聖", "车": "車", "铁": "鐵", "线": "線",
            "桥": "橋", "岛": "島", "区": "區", "县": "縣",
            "镇": "鎮", "乡": "鄉", "楼": "樓", "层": "層",
            "厨": "廚", "厕": "廁", "阳": "陽", "阴": "陰",
            "云": "雲", "风": "風", "气": "氣", "温": "溫",
            "热": "熱", "凉": "涼", "湿": "濕", "净": "淨",
            "脏": "髒", "旧": "舊", "坏": "壞", "贵": "貴",
            "贱": "賤", "长": "長", "轻": "輕", "难": "難",
            "简": "簡", "钱": "錢", "帐": "帳", "账": "帳",
            "賬": "帳", "转": "轉", "麦": "麥", "当": "當",
            "劳": "勞", "现": "現", "银": "銀", "韩": "韓",
            "国": "國", "湾": "灣", "臺": "台"
        ]
        let converted = String(folded.map { simp[$0] ?? $0 })
        let aliases: [String: String] = [
            "dining": "餐飲", "transport": "交通",
            "supermarket": "超市", "convenience": "便利店",
            "shopping": "購物", "entertainment": "娛樂",
            "medical": "醫療", "home & utilities": "家居",
            "home": "家居", "education": "教育",
            "miscellaneous": "雜項", "misc": "雜項",
            "clothing": "服飾", "subscriptions": "訂閱",
            "subscription": "訂閱", "social": "社交",
            "beauty": "美容", "other": "其他",
            "others": "其他"
        ]
        return aliases[converted] ?? converted
    }

    /// Round71 fuzz4：快照 scalar 型別清洗。defaults 損壞
    /// 寫入 Bool／小數／字串嗰陣，integer(forKey:) 會將
    /// true 當 1（待確認數無啦啦變 1）、5.9 截做 5。
    /// 只收非 Bool 整數值 NSNumber；其餘當 0（同 Watch
    /// contextInt 同一把尺）。
    static func snapshotInt(
        _ defaults: UserDefaults, key: String
    ) -> Int {
        guard let number = defaults.object(forKey: key)
                as? NSNumber,
              String(cString: number.objCType) != "c" else {
            return 0
        }
        let value = number.doubleValue
        guard value.isFinite, value == value.rounded(),
              value >= Double(Int.min),
              value < Double(Int.max) else { return 0 }
        return Int(value)
    }

    /// 快照日：Bool／字串／未來太遠一律當冇快照（金額
    /// 遮罩歸零，唔好 Bool true 當 1970 或者未來快照
    /// 嘅本週／本月照出）。容許 +1 日時區／改鐘差。
    static func snapshotDate(
        _ defaults: UserDefaults
    ) -> Date? {
        guard let number = defaults.object(
                forKey: "widgetSnapshotDay") as? NSNumber,
              String(cString: number.objCType) != "c" else {
            return nil
        }
        let value = number.doubleValue
        guard value > 0, value.isFinite,
              value <= Date().timeIntervalSince1970 + 86_400
        else { return nil }
        return Date(timeIntervalSince1970: value)
    }

    /// 語言變體（en-US／en_US／english／全形／零寬）同
    /// app canonicalLanguage 同一把尺，以前淨認 "en"，
    /// 變體跌返中文標籤。
    static func isEnglishValue(_ raw: String?) -> Bool {
        let value = cleanedFingerprint(raw ?? "")
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        return value == "en" || value.hasPrefix("en-")
            || value == "english"
    }

    static func sanitizedPending(
        _ items: [PendingItem]
    ) -> [PendingItem] {
        // Round71 fuzz4：同一身份（清洗後 fingerprint＋
        // 日期秒）重複行只留第一行——損壞快照重複寫入
        // 以前出兩行，確認完一行另一行仲喺度，撳第二次
        // 排隊重複確認／待確認數扣兩次。
        var seen: Set<String> = []
        return items.compactMap { item in
            let fingerprint = cleanedFingerprint(item.fingerprint)
            guard isValidItemDate(item.date),
                  !fingerprint.isEmpty,
                  seen.insert(fingerprint + "|"
                      + String(Int(item.date.rounded()))).inserted
            else { return nil }
            var cleaned = item
            cleaned.fingerprint = fingerprint
            cleaned.merchant = sanitizedName(item.merchant)
            cleaned.minor = max(0, item.minor)
            cleaned.direction = normalizedDirection(item.direction)
            cleaned.category = sanitizedName(item.category)
            cleaned.categoryEn = sanitizedName(item.categoryEn)
            if cleaned.category.isEmpty { cleaned.category = "其他" }
            if cleaned.categoryEn.isEmpty {
                cleaned.categoryEn = cleaned.category
            }
            return cleaned
        }
    }

    static func sanitizedRecent(
        _ items: [RecentItem]
    ) -> [RecentItem] {
        items.compactMap { item in
            guard isValidItemDate(item.date) else { return nil }
            var cleaned = item
            cleaned.merchant = sanitizedName(item.merchant)
            cleaned.minor = max(0, item.minor)
            cleaned.direction = normalizedDirection(item.direction)
            cleaned.category = sanitizedName(item.category)
            cleaned.categoryEn = sanitizedName(item.categoryEn)
            if cleaned.category.isEmpty { cleaned.category = "其他" }
            if cleaned.categoryEn.isEmpty {
                cleaned.categoryEn = cleaned.category
            }
            return cleaned
        }
    }

    /// 分類：濾零／負數、合併同名（donut 唔好出兩行同名）、
    /// 按金額倒序、最多 4 行；淨不可見名當「其他」合併，
    /// 英文名空白用返中文名（英文介面唔好出空白行）。
    static func normalizedCategories(
        _ items: [CategoryItem]
    ) -> [CategoryItem] {
        var merged: [String: CategoryItem] = [:]
        var order: [String] = []
        for item in items where item.minor > 0 {
            var cleaned = item
            cleaned.name = sanitizedName(item.name)
            if cleaned.name.isEmpty { cleaned.name = "其他" }
            cleaned.nameEn = sanitizedName(item.nameEn)
            if cleaned.nameEn.isEmpty {
                cleaned.nameEn = cleaned.name == "其他"
                    ? "Others" : cleaned.name
            }
            // Round71 fuzz4：按分類身份合併（見
            // categoryIdentityKey），顯示名優先 canonical
            // 寫法（身份 key 本身係內置名嗰陣用返佢）。
            let identity = categoryIdentityKey(cleaned.name)
            if var existing = merged[identity] {
                existing.minor = saturatingAddMinor(
                    existing.minor, cleaned.minor)
                if existing.name != identity,
                   cleaned.name == identity {
                    existing.name = cleaned.name
                    existing.nameEn = cleaned.nameEn
                }
                merged[identity] = existing
            } else {
                merged[identity] = cleaned
                order.append(identity)
            }
        }
        return Array(order.compactMap { merged[$0] }.sorted {
            $0.minor != $1.minor ? $0.minor > $1.minor
                : $0.name < $1.name
        }.prefix(4))
    }
    static func encode<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return }
        defaults?.set(text, forKey: key)
    }

    static func currentEntry() -> LedgerEntry {
        var today = 0, week = 0, pending = 0, month = 0, budget = 0
        var currency = "HKD", hide = false, english = false
        var pendingItems: [PendingItem] = []
        var recentItems: [RecentItem] = []
        var categories: [CategoryItem] = []
        var page = 0, pendingIndex = 0
        if let d = defaults {
            // Round71 fuzz4：scalar 型別清洗（見
            // snapshotInt／snapshotDate）。
            let snapDate = snapshotDate(d)
            let cal = Calendar.current
            if snapDate.map({ cal.isDateInToday($0) }) == true {
                today = max(0, snapshotInt(
                    d, key: "widgetTodayExpenseMinor"))
            }
            if let snap = snapDate,
               isSameMondayWeek(snap, Date(), calendar: cal) {
                week = max(0, snapshotInt(
                    d, key: "widgetWeekExpenseMinor"))
            }
            if snapDate.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
                month = max(0, snapshotInt(
                    d, key: "widgetMonthExpenseMinor"))
                categories = decodeList(CategoryItem.self, key: "widgetCategoriesJSON")
            }
            // Round43 fuzz：快照係跨 process 嘅 defaults 數據，
            // 損壞／舊版寫入可以有超大數同超長清單。顯示層
            // 夾返合理範圍：待確認數封頂（badge 唔好出
            // 19 位數）、待確認清單跟 app 寫入上限 100 筆、
            // 最近 3 筆按日期倒序、分類最多 4 行兼唔出
            // 零／負數行（donut trim 負分數會畫錯）、貨幣
            // 代碼要係 3 個英文字母先用，唔係當 HKD
            // （超長代碼會將金額擠出 widget）。
            pending = min(999_999,
                          max(0, snapshotInt(
                              d, key: "widgetPendingCount")))
            budget = max(0, snapshotInt(d, key: "widgetBudgetMinor"))
            // Round55 fuzz3：清單項目逐筆清洗（方向變體／
            // 不可見商戶／負金額／壞日期／重複分類，見上）。
            pendingItems = Array(
                sanitizedPending(decodeList(
                    PendingItem.self,
                    key: "widgetPendingItemsJSON")).prefix(100))
            recentItems = Array(
                sanitizedRecent(decodeList(
                    RecentItem.self,
                    key: "widgetRecentItemsJSON"))
                    .sorted { $0.date > $1.date }
                    .prefix(3))
            categories = normalizedCategories(categories)
            let stored = CurrencyMinorUnits.normalizedCode(
                d.string(forKey: "widgetDisplayCurrency") ?? "HKD")
            currency = stored.count == 3
                && stored.allSatisfy({ $0.isLetter && $0.isASCII })
                ? stored : "HKD"
            hide = d.bool(forKey: "widgetHideBalances")
            // Round55 fuzz3：語言變體（"EN"／" en "）以前
            // 跌返中文標籤，同金額貨幣唔一致。
            english = isEnglishValue(
                d.string(forKey: "widgetLanguage"))
            page = min(3, max(0, snapshotInt(d, key: "widgetPage")))
            pendingIndex = max(0, snapshotInt(
                d, key: "widgetPendingIndex"))
        }
        return LedgerEntry(date: Date(), todayExpenseMinor: today, weekExpenseMinor: week,
                           pendingCount: pending, monthExpenseMinor: month, budgetMinor: budget,
                           pendingItems: pendingItems, recentItems: recentItems,
                           categories: categories, page: page, pendingIndex: pendingIndex,
                           displayCurrency: currency, hideBalances: hide, isEnglish: english)
    }

    /// 確認／忽略後即刻更新快照顯示，唔等 app 開。
    /// 回傳 false = 呢筆已經俾之前一次撳掣處理咗（連撳／重複 intent），
    /// caller 唔好再寫 store／排隊，唔係待確認數同總額會扣／加兩次。
    /// 只移除第一筆同 fingerprint 嘅：萬一有重複 fingerprint 嘅另一筆
    /// 仲喺待確認，唔可以一次過喺 widget 收埋晒但 app 仲有。
    @discardableResult
    static func applyOptimistic(action: String, item rawItem: PendingItem) -> Bool {
        guard let d = defaults else { return false }
        // Round55 fuzz3：樂觀更新用嘅方向／金額同顯示同一
        // 把清洗（方向變體以前唔加總額、負金額以前扣總額）。
        var item = rawItem
        item.direction = normalizedDirection(rawItem.direction)
        item.minor = max(0, rawItem.minor)
        var items = decodeList(PendingItem.self, key: "widgetPendingItemsJSON")
        // Round24：移除撳嗰一筆（fingerprint＋日期），唔係第一筆
        // 同 fingerprint 嗰筆——日期唔同總額歸屬（今日／本週）會錯。
        guard let removeIndex = items.firstIndex(where: {
            $0.fingerprint == item.fingerprint && abs($0.date - item.date) <= 1
        }) else {
            return false
        }
        items.remove(at: removeIndex)
        encode(items, key: "widgetPendingItemsJSON")
        // Overnight round22：快照唔係今日寫嘅（過咗午夜未開
        // app）就要先按日／週／月界歸零過期 bucket 再推進
        // snapshotDay——以前直接加落尋日嘅今日總額，currentEntry
        // 又因為 snapshotDay 唔係今日將今日遮做 0，啱啱確認嗰筆
        // 喺 widget 完全唔見；跨月確認仲會加落上個月分類。
        // 同 currentEntry 遮罩規則一致：唔同日今日歸零、唔同
        // 星期一制週本週歸零、唔同月本月＋分類歸零。
        let normalizeCalendar = Calendar.current
        let normalizeNow = Date()
        let snapshotDate = Self.snapshotDate(d)
        if snapshotDate.map({
            normalizeCalendar.isDateInToday($0)
        }) != true {
            d.set(0, forKey: "widgetTodayExpenseMinor")
            if snapshotDate.map({
                isSameMondayWeek($0, normalizeNow,
                                 calendar: normalizeCalendar)
            }) != true {
                d.set(0, forKey: "widgetWeekExpenseMinor")
            }
            if snapshotDate.map({
                normalizeCalendar.isDate(
                    $0, equalTo: normalizeNow, toGranularity: .month)
            }) != true {
                d.set(0, forKey: "widgetMonthExpenseMinor")
                encode([CategoryItem](), key: "widgetCategoriesJSON")
            }
            d.set(normalizeCalendar.startOfDay(for: normalizeNow)
                    .timeIntervalSince1970,
                  forKey: "widgetSnapshotDay")
        }
        d.set(max(0, snapshotInt(d, key: "widgetPendingCount") - 1), forKey: "widgetPendingCount")
        let idx = snapshotInt(d, key: "widgetPendingIndex")
        if idx >= items.count { d.set(max(0, items.count - 1), forKey: "widgetPendingIndex") }
        if action == "confirm" && item.direction == "expense" {
            let cal = Calendar.current
            let itemDate = Date(timeIntervalSince1970: item.date)
            if cal.isDateInToday(itemDate) {
                d.set(saturatingAddMinor(snapshotInt(d, key: "widgetTodayExpenseMinor"), item.minor),
                      forKey: "widgetTodayExpenseMinor")
            }
            if isSameMondayWeek(itemDate, Date(), calendar: cal) {
                d.set(saturatingAddMinor(snapshotInt(d, key: "widgetWeekExpenseMinor"), item.minor),
                      forKey: "widgetWeekExpenseMinor")
            }
            if cal.isDate(itemDate, equalTo: Date(), toGranularity: .month) {
                d.set(saturatingAddMinor(snapshotInt(d, key: "widgetMonthExpenseMinor"), item.minor),
                      forKey: "widgetMonthExpenseMinor")
                // Round55 fuzz3：分類先正規化（合併同名／
                // 濾負數／封頂 4 行），損壞清單以前可以有
                // 幾百行，確認一次就原樣寫返去越滾越大。
                var cats = normalizedCategories(
                    decodeList(CategoryItem.self,
                               key: "widgetCategoriesJSON"))
                if let i = cats.firstIndex(where: {
                    categoryIdentityKey($0.name)
                        == categoryIdentityKey(item.category)
                }) {
                    cats[i].minor = saturatingAddMinor(cats[i].minor, item.minor)
                } else if cats.count < 4 {
                    cats.append(CategoryItem(name: item.category, nameEn: item.categoryEn, minor: item.minor))
                } else if let i = cats.firstIndex(where: {
                    categoryIdentityKey($0.name) == "其他"
                }) {
                    // 快照分類係頭 3 名＋「其他」聚合：唔入頭 3 嘅分類
                    // 要加落「其他」，唔係分類總和會細過本月支出、% 計錯。
                    cats[i].minor = saturatingAddMinor(cats[i].minor, item.minor)
                } else {
                    cats[cats.count - 1].minor = saturatingAddMinor(cats[cats.count - 1].minor, item.minor)
                }
                encode(normalizedCategories(cats),
                       key: "widgetCategoriesJSON")
            }
        }
        if action == "confirm" {
            var recent = sanitizedRecent(
                decodeList(RecentItem.self,
                           key: "widgetRecentItemsJSON"))
            // 跟日期插入，唔係一律放最前：確認一筆舊待確認唔應該
            // 變成「最近」第一筆、擠走真係新啲嘅交易。
            recent.append(RecentItem(merchant: item.merchant, minor: item.minor, date: item.date,
                                     category: item.category, categoryEn: item.categoryEn,
                                     direction: item.direction))
            recent.sort { $0.date > $1.date }
            encode(Array(recent.prefix(3)), key: "widgetRecentItemsJSON")
        }
        return true
    }

    static func queue(action: String, fingerprint: String, date: Double) {
        // Round55 fuzz3：逐筆容錯＋封頂（同 app 套用上限
        // 1000 一致，保留最新嗰批，唔好新動作俾損壞
        // 舊 queue 擠走）。
        var actions = decodeList(QueuedAction.self,
                                 key: "widgetQueuedActionsJSON")
        actions.append(QueuedAction(
            action: action,
            fingerprint: cleanedFingerprint(fingerprint),
            date: date))
        if actions.count > 1000 {
            actions.removeFirst(actions.count - 1000)
        }
        encode(actions, key: "widgetQueuedActionsJSON")
    }
}

// MARK: - 共用 SwiftData store（同 app 同一 schema）

@Model
final class LedgerTransaction {
    var createdAt: Date
    var amountMinor: Int
    var hkdMinor: Int = 0
    var currencyCode: String
    var directionRaw: String
    var merchant: String
    var categoryRaw: String
    var cardLast4: String?
    var sender: String?
    var rawMessage: String?
    var fingerprint: String
    var needsReview: Bool
    var sourceRaw: String
    var statusRaw: String = "confirmed"
    var accountName: String = "現金"
    var destinationAccount: String = ""
    var note: String = ""
    var ledgerName: String = "個人"
    var customCategoryName: String = ""
    var aiSuggestedCategoryRaw: String = ""
    var splitInfo: String = ""
    var cashbackMinor: Int = 0
    var tags: String = ""
    var receiptPhotoData: Data? = nil
    var isTrashed: Bool = false
    var trashedAt: Date? = nil

    init(createdAt: Date = Date(), amountMinor: Int = 0, currencyCode: String = "HKD",
         directionRaw: String = "expense", merchant: String = "", categoryRaw: String = "其他",
         fingerprint: String = "", needsReview: Bool = false, sourceRaw: String = "manual") {
        self.createdAt = createdAt
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.directionRaw = directionRaw
        self.merchant = merchant
        self.categoryRaw = categoryRaw
        self.fingerprint = fingerprint
        self.needsReview = needsReview
        self.sourceRaw = sourceRaw
    }
}

enum WidgetActionPerformer {
    /// 直接寫共用 store 確認／忽略；掂唔到 store 就排隊等 app 套用。
    static func perform(action: String, fingerprint rawFingerprint: String, date: Double) {
        SnapshotStore.lock.lock()
        defer { SnapshotStore.lock.unlock() }
        // Round71 fuzz4：intent 帶入嘅 fingerprint 先清洗
        // （同 sanitizedPending 一把尺），唔好變體對唔上
        // 清單／store 就靜靜冇反應。
        let fingerprint = SnapshotStore.cleanedFingerprint(
            rawFingerprint)
        let entry = SnapshotStore.currentEntry()
        // Round24：fingerprint＋日期先係身份（同 fingerprint 可以
        // 有多筆 pending，撳第二筆唔可以處理第一筆）。
        guard let item = entry.pendingItems.first(where: {
            $0.fingerprint == fingerprint && abs($0.date - date) <= 1
        }) else { return }
        // OvernightD：標咗「請核對」嘅交易唔俾 widget 確認（忽略
        // 照得，用戶主動掉棄冇入錯帳風險）。要喺 app 逐筆核對，
        // 同批次確認排除 needsReview 一致。
        if action == "confirm" && item.requiresReview { return }
        guard action == "confirm" || action == "ignore" else { return }
        // Round55 fuzz3：認領之前先預檢 store。快照過時
        // （快照話唔使核對、store 已經標咗「請核對」）嗰陣
        // 以前照樂觀移除待確認＋加總額，先至發現直接寫唔俾
        // 確認、排隊嗰邊 app 又跳過——widget 數字虛增、嗰筆
        // 喺 widget 唔見咗但 app 仲係待確認。而家預檢見到
        // needsReview 就成個動作唔做（唔認領、唔排隊），等
        // app 刷新快照出返「請喺 app 核對」。
        // 只開已經存在嘅 group store：app 未將舊 store 搬入 App Group
        // 之前喺度開 ModelContainer 會建立一個空 store，app 之後見到
        // group store 存在就唔搬舊資料，舊帳會俾空資料庫遮住。
        // store 未存在就排隊，等 app 開嗰陣套用。
        let groupStoreExists = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            .map { FileManager.default.fileExists(
                atPath: $0.appendingPathComponent("Library/Application Support/default.store").path) }
            ?? false
        var storeContainer: ModelContainer? = nil
        var storeContext: ModelContext? = nil
        var matchedTx: LedgerTransaction? = nil
        if groupStoreExists,
           let container = try? ModelContainer(
               for: LedgerTransaction.self,
               configurations: ModelConfiguration(groupContainer: .identifier(appGroupID))) {
            storeContainer = container
            let context = ModelContext(container)
            storeContext = context
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint })
            // Round24：同 fingerprint 多筆嗰陣用日期對啱待確認嗰筆。
            let matches = (try? context.fetch(descriptor)) ?? []
            matchedTx = matches.first(where: {
                $0.statusRaw == "pending" && !$0.isTrashed
                    && abs($0.createdAt.timeIntervalSince1970 - item.date) <= 1
            })
            if action == "confirm", let tx = matchedTx, tx.needsReview {
                return
            }
        }
        // 先喺快照「認領」呢筆：連撳第二次會喺度停，唔會重複扣數／加總額。
        guard SnapshotStore.applyOptimistic(action: action, item: item) else { return }
        var done = false
        if let context = storeContext, let tx = matchedTx {
            if action == "confirm" {
                tx.statusRaw = "confirmed"
                tx.needsReview = false
                done = (try? context.save()) != nil
            } else {
                tx.isTrashed = true
                tx.trashedAt = Date()
                done = (try? context.save()) != nil
            }
        }
        // container 要活到 save 完（context 唔 retain 佢）。
        _ = storeContainer
        // 確認成功都要排隊俾 app 補做 widget 做唔到嘅事：商戶分類學習、
        // 回贈計算、預算／異常通知（嗰啲資料喺 app 嘅 defaults，widget
        // 讀唔到）。app 套用嗰陣見到已確認會只補做呢啲，唔會重複入帳。
        // 直接寫唔到 store 嗰陣，排隊就係唯一入帳途徑，一樣要排。
        if !done || action == "confirm" {
            SnapshotStore.queue(action: action, fingerprint: fingerprint, date: item.date)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - Intents

struct WidgetPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch Widget Page"
    static var isDiscoverable: Bool = false
    @Parameter(title: "Delta") var delta: Int
    init() { delta = 1 }
    init(delta: Int) { self.delta = delta }
    func perform() async throws -> some IntentResult {
        SnapshotStore.lock.lock()
        defer { SnapshotStore.lock.unlock() }
        let d = SnapshotStore.defaults
        let page = min(3, max(0, d.map {
            SnapshotStore.snapshotInt($0, key: "widgetPage")
        } ?? 0))
        // 循環切換：最後一頁再撳右返第一頁，唔好有撳咗冇反應嘅箭咀。
        // Round43 fuzz：delta 係 intent 參數，先 mod 4 再加——
        // 以前 page + delta，delta = Int.max（捷徑／損壞
        // 參數）直接 overflow crash 個 widget extension。
        let step = ((delta % 4) + 4) % 4
        d?.set((page + step) % 4, forKey: "widgetPage")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct WidgetPendingNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Pending Item"
    static var isDiscoverable: Bool = false
    init() {}
    func perform() async throws -> some IntentResult {
        SnapshotStore.lock.lock()
        defer { SnapshotStore.lock.unlock() }
        let entry = SnapshotStore.currentEntry()
        guard !entry.pendingItems.isEmpty else { return .result() }
        let next = (entry.currentPendingPosition) % entry.pendingItems.count
        SnapshotStore.defaults?.set(next, forKey: "widgetPendingIndex")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct WidgetConfirmIntent: AppIntent {
    static var title: LocalizedStringResource = "Confirm Pending Transaction"
    static var isDiscoverable: Bool = false
    @Parameter(title: "Fingerprint") var fingerprint: String
    @Parameter(title: "Date") var date: Double
    init() { fingerprint = ""; date = 0 }
    init(fingerprint: String, date: Double) {
        self.fingerprint = fingerprint
        self.date = date
    }
    func perform() async throws -> some IntentResult {
        WidgetActionPerformer.perform(action: "confirm", fingerprint: fingerprint, date: date)
        return .result()
    }
}

struct WidgetIgnoreIntent: AppIntent {
    static var title: LocalizedStringResource = "Ignore Pending Transaction"
    static var isDiscoverable: Bool = false
    @Parameter(title: "Fingerprint") var fingerprint: String
    @Parameter(title: "Date") var date: Double
    init() { fingerprint = ""; date = 0 }
    init(fingerprint: String, date: Double) {
        self.fingerprint = fingerprint
        self.date = date
    }
    func perform() async throws -> some IntentResult {
        WidgetActionPerformer.perform(action: "ignore", fingerprint: fingerprint, date: date)
        return .result()
    }
}

struct WidgetAddIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Transaction"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = true
    init() {}
    func perform() async throws -> some IntentResult {
        SnapshotStore.lock.lock()
        defer { SnapshotStore.lock.unlock() }
        // Round31：連時間戳，app 嗰邊過期唔彈記帳 sheet。
        // Round55 fuzz3：時間戳寫先、旗寫後，app 嗰邊
        // 唔好喺兩次寫入之間讀到舊時間戳當過期清旗。
        SnapshotStore.defaults?.set(Date().timeIntervalSince1970,
                                    forKey: "widgetOpenAddAt")
        SnapshotStore.defaults?.set(true, forKey: "widgetOpenAdd")
        return .result()
    }
}

// MARK: - Provider

struct LedgerProvider: TimelineProvider {
    func placeholder(in context: Context) -> LedgerEntry {
        // 唔用假金額：全 0＋isPlaceholder，view 會 redacted 做骨架，
        // 用家唔會將示範數字誤認做自己嘅帳。
        return LedgerEntry(date: Date(), todayExpenseMinor: 0, weekExpenseMinor: 0,
                           pendingCount: 0, monthExpenseMinor: 0, budgetMinor: 0,
                           pendingItems: [], recentItems: [], categories: [],
                           page: 0, pendingIndex: 0,
                           displayCurrency: "HKD",
                           hideBalances: false, isEnglish: false,
                           isPlaceholder: true)
    }
    func getSnapshot(in context: Context, completion: @escaping (LedgerEntry) -> Void) {
        // 預覽（widget gallery）出真快照，冇資料就係 0，唔扮有數。
        completion(SnapshotStore.currentEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LedgerEntry>) -> Void) {
        // 唔再每小時 reload 燒 timeline budget：一次過俾未來 7 個午夜
        // 嘅 entry（今日／本週／本月按日界預先歸零），policy 去到最後
        // 一個午夜先再 reload；有新帳嗰陣 app 會主動 reloadAllTimelines。
        let cal = Calendar.current
        let base = SnapshotStore.currentEntry()
        var entries = [base]
        var cursor = cal.startOfDay(for: base.date)
        for _ in 0..<7 {
            guard let midnight = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = midnight
            entries.append(Self.rolled(base, to: midnight, calendar: cal))
        }
        completion(Timeline(entries: entries,
                            policy: .after(entries.last?.date ?? base.date)))
    }
    /// 將快照推去未來某個午夜：唔同日今日歸零、唔同週本週歸零、
    /// 唔同月本月＋分類歸零；待確認／最近／預算照留。
    static func rolled(_ base: LedgerEntry, to date: Date, calendar cal: Calendar) -> LedgerEntry {
        var e = base
        e.date = date
        if !cal.isDate(date, inSameDayAs: base.date) { e.todayExpenseMinor = 0 }
        if !isSameMondayWeek(date, base.date, calendar: cal) {
            e.weekExpenseMinor = 0
        }
        if !cal.isDate(date, equalTo: base.date, toGranularity: .month) {
            e.monthExpenseMinor = 0
            e.categories = []
        }
        return e
    }
}

// MARK: - 樣式

private enum WT {
    static let cream = Color(red: 245.0/255, green: 239.0/255, blue: 232.0/255)
    // A11y Round4：0.62 喺漸變藍端 box 上得 3.93:1；0.72 最差 4.81:1。
    static let muted = cream.opacity(0.72)
    static let blue = Color(red: 0, green: 153.0/255, blue: 1)
    static let orange = Color(red: 1, green: 149.0/255, blue: 0)
    static let boxFill = Color.white.opacity(0.065)
    static let boxStroke = Color.white.opacity(0.10)
    static var gradient: LinearGradient {
        LinearGradient(colors: [Color(red: 36.0/255, green: 26.0/255, blue: 22.0/255),
                                Color(red: 51.0/255, green: 37.0/255, blue: 31.0/255),
                                Color(red: 34.0/255, green: 63.0/255, blue: 87.0/255)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static let categoryColors: [Color] = [
        Color(red: 0, green: 153.0/255, blue: 1),
        Color(red: 1, green: 149.0/255, blue: 0),
        Color(red: 52.0/255, green: 199.0/255, blue: 89.0/255),
        Color(red: 175.0/255, green: 142.0/255, blue: 222.0/255)
    ]
}

struct LedgerWidgetView: View {
    var entry: LedgerEntry
    @Environment(\.widgetFamily) private var family

    private func t(_ zh: String, _ en: String) -> String { entry.isEnglish ? en : zh }
    private var symbol: String {
        switch entry.displayCurrency.uppercased() {
        case "HKD": return "HK$"
        case "USD": return "US$"
        case "CNY": return "CN¥"
        case "JPY": return "JP¥"
        case "TWD": return "NT$"
        case "GBP": return "£"
        case "EUR": return "€"
        default: return entry.displayCurrency.uppercased() + " "
        }
    }
    private func money(_ minor: Int, decimals: Bool = true) -> String {
        if entry.hideBalances { return "****" }
        let code = entry.displayCurrency.uppercased()
        let f = NumberFormatter(); f.numberStyle = .decimal
        let digits = decimals
            ? CurrencyMinorUnits.exponent(for: code) : 0
        f.minimumFractionDigits = digits; f.maximumFractionDigits = digits
        return symbol + (f.string(from: NSNumber(
            value: Double(minor) / CurrencyMinorUnits.divisor(for: code))) ?? "0")
    }
    private func moneyShort(_ minor: Int) -> String {
        if entry.hideBalances { return "****" }
        let code = entry.displayCurrency.uppercased()
        let major = Double(minor) / CurrencyMinorUnits.divisor(for: code)
        // Round55 fuzz3：負大額（損壞快照）以前唔入 k 格式，
        // 成串數字擠爆 widget 格。
        if abs(major) >= 10000 {
            return symbol + String(format: "%.1fk", major / 1000)
        }
        return money(minor, decimals: false)
    }

    @ViewBuilder private var badge: some View {
        if entry.pendingCount > 0 {
            Text(t("待確認 \(entry.pendingCount)", "Pending \(entry.pendingCount)"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(WT.orange.opacity(0.16), in: Capsule())
                .overlay(Capsule().stroke(WT.orange.opacity(0.35), lineWidth: 1))
                .lineLimit(1)
                .privacySensitive()
                .accessibilityLabel(t("待確認 \(entry.pendingCount) 筆",
                                      "\(entry.pendingCount) pending"))
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 11)).foregroundStyle(WT.blue)
                .frame(width: 20, height: 20)
                .background(WT.blue.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            Text("Meowneys").font(.system(size: 12, weight: .bold))
            Spacer()
            badge
        }.foregroundStyle(WT.cream)
    }

    private func statBox(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // Overnight round7：英文標籤（Daily Avg）窄格唔好硬截。
            Text(label).font(.system(size: 9.5)).foregroundStyle(WT.muted)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(value).font(.system(size: 13, weight: .bold))
                .foregroundStyle(WT.cream).lineLimit(1).minimumScaleFactor(0.7)
                .privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(WT.boxStroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value)")
    }

    private var navRow: some View {
        HStack(spacing: 8) {
            Button(intent: WidgetPageIntent(delta: -1)) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                    .frame(width: 34, height: 24)
                    .contentShape(Rectangle())
                    .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(WT.boxStroke, lineWidth: 1))
            }.buttonStyle(.plain).foregroundStyle(WT.cream)
                .accessibilityLabel(t("上一頁", "Previous page"))
            Spacer()
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(i == entry.page ? WT.blue : Color.white.opacity(0.3))
                        .frame(width: i == entry.page ? 16 : 6, height: 6)
                }
            }
            Text("\(entry.page + 1) / 4").font(.system(size: 10)).foregroundStyle(WT.muted)
                .accessibilityLabel(t("第 \(entry.page + 1) 頁，共 4 頁",
                                      "Page \(entry.page + 1) of 4"))
            Spacer()
            // 「下一筆」同下一頁箭咀要同時存在：以前待確認多過一筆嗰陣
            // 右箭咀俾「下一筆」取代，分類／最近兩頁完全去唔到。
            if entry.page == 1 && entry.pendingItems.count > 1 {
                Button(intent: WidgetPendingNextIntent()) {
                    HStack(spacing: 2) {
                        Text(t("下一筆", "Next")).font(.system(size: 10, weight: .bold))
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    }
                    .frame(height: 24).padding(.horizontal, 8)
                    .contentShape(Rectangle())
                    .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(WT.boxStroke, lineWidth: 1))
                }.buttonStyle(.plain).foregroundStyle(WT.cream)
                    .accessibilityLabel(t("下一筆待確認", "Next pending item"))
            }
            Button(intent: WidgetPageIntent(delta: 1)) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    .frame(width: 34, height: 24)
                    .contentShape(Rectangle())
                    .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(WT.boxStroke, lineWidth: 1))
            }.buttonStyle(.plain).foregroundStyle(WT.cream)
                .accessibilityLabel(t("下一頁", "Next page"))
        }
    }

    // 第1頁：今日／本週／本月合一
    private var summaryPage: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("今日支出", "TODAY'S SPENDING"))
                        .font(.system(size: 10)).foregroundStyle(WT.muted)
                    Text(money(entry.todayExpenseMinor))
                        .font(.system(size: 25, weight: .heavy)).foregroundStyle(WT.cream)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .privacySensitive()
                        .accessibilityLabel(t("今日支出 \(money(entry.todayExpenseMinor))",
                                              "Today's spending \(money(entry.todayExpenseMinor))"))
                }
                Spacer()
                if entry.budgetMinor > 0 {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(t("預算", "BUDGET")).font(.system(size: 10)).foregroundStyle(WT.muted)
                        Text((entry.hideBalances ? "****% " : "\(entry.budgetPercent)% ")
                             + t("剩 ", "Left ") + moneyShort(entry.budgetLeftMinor))
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(WT.cream)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .privacySensitive()
                    }
                }
            }
            HStack(spacing: 7) {
                statBox(t("本週", "This Week"), moneyShort(entry.weekExpenseMinor))
                statBox(t("本月", "This Month"), moneyShort(entry.monthExpenseMinor))
                statBox(t("每日平均", "Daily Avg"), moneyShort(entry.dailyAverageMinor))
            }
        }
    }

    // Round31：待確認方向標籤。以前淨係商戶＋金額，收入／
    // 轉賬同支出分唔開，用家可能當支出確認咗一筆收入。
    private func pendingDirectionLabel(_ item: PendingItem) -> String {
        switch item.direction {
        case "income": return t("收入", "Income")
        case "transfer": return t("轉賬", "Transfer")
        default: return t("支出", "Expense")
        }
    }
    private func pendingSignedMoney(_ item: PendingItem) -> String {
        (item.direction == "income" ? "+" : "") + money(item.minor)
    }

    // 第2頁：待確認逐筆確認
    private var pendingPage: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let item = entry.currentPending {
                HStack(spacing: 6) {
                    Text(item.merchant.isEmpty ? t("未知商戶", "Unknown") : item.merchant)
                        .font(.system(size: 15, weight: .bold)).lineLimit(1)
                    // 確認金額要精確到仙，唔好四捨五入做整數俾用家確認；
                    // 方向＋收入正號一齊出，唔好同支出撈亂。
                    Text(pendingDirectionLabel(item) + " "
                         + pendingSignedMoney(item))
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Text(t("第 \(entry.currentPendingPosition) / \(entry.pendingItems.count) 筆",
                           "Item \(entry.currentPendingPosition) / \(entry.pendingItems.count)"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                }
                .foregroundStyle(WT.cream)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(WT.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(WT.orange.opacity(0.3), lineWidth: 1))
                .privacySensitive()
                .accessibilityElement(children: .combine)
                .accessibilityLabel(t("待確認：\(item.merchant.isEmpty ? "未知商戶" : item.merchant) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))，第 \(entry.currentPendingPosition) / \(entry.pendingItems.count) 筆",
                                      "Pending: \(item.merchant.isEmpty ? "Unknown" : item.merchant) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item)), item \(entry.currentPendingPosition) of \(entry.pendingItems.count)"))
                HStack(spacing: 7) {
                    Button(intent: WidgetAddIntent()) {
                        Text(t("＋ 記帳", "+ Add"))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .contentShape(Rectangle())
                            // A11y Round4：白字 on WT.blue 得 3.00:1；用主 app accentFill 深一級（5.23:1）。
                            .background(Color(red: 0, green: 111.0/255, blue: 190.0/255), in: RoundedRectangle(cornerRadius: 11))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(t("記帳", "Add transaction"))
                    // OvernightD：標咗「請核對」唔出確認掣，改出提示
                    // 叫用戶開 app 逐筆核對（忽略掣照留）。
                    if item.requiresReview {
                        Text(t("⚠ 請喺 app 核對", "⚠ Review in app"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11)
                                .stroke(WT.boxStroke, lineWidth: 1))
                            .accessibilityLabel(t("呢筆要請核對，請開 app 逐筆確認",
                                                  "This item needs review — open the app to confirm it"))
                    } else {
                        Button(intent: WidgetConfirmIntent(fingerprint: item.fingerprint, date: item.date)) {
                            Text(t("✓ 確認", "✓ Confirm"))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color(red: 52.0/255, green: 199.0/255, blue: 89.0/255))
                                .frame(maxWidth: .infinity).frame(height: 36)
                                .contentShape(Rectangle())
                                .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 11))
                                .overlay(RoundedRectangle(cornerRadius: 11)
                                    .stroke(WT.boxStroke, lineWidth: 1))
                        }.buttonStyle(.plain)
                            .accessibilityLabel(t("確認 \(item.merchant.isEmpty ? "未知商戶" : item.merchant) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))",
                                                  "Confirm \(item.merchant.isEmpty ? "Unknown" : item.merchant) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))"))
                    }
                    Button(intent: WidgetIgnoreIntent(fingerprint: item.fingerprint, date: item.date)) {
                        Text(t("× 忽略", "× Ignore"))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(WT.cream)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .contentShape(Rectangle())
                            .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11)
                                .stroke(WT.boxStroke, lineWidth: 1))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(t("忽略 \(item.merchant.isEmpty ? "未知商戶" : item.merchant) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))",
                                              "Ignore \(item.merchant.isEmpty ? "Unknown" : item.merchant) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))"))
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("冇待確認", "Nothing pending"))
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(WT.cream)
                    Text(t("全部入晒帳 🐾", "All caught up 🐾"))
                        .font(.system(size: 11)).foregroundStyle(WT.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
        }
    }

    // 第3頁：分類圖表
    private var categoryPage: some View {
        let total = max(1, entry.categories.reduce(0) { saturatingAddMinor($0, $1.minor) })
        // Overnight round22：佔比最大餘數法加埋 100%。
        let sharePercents = categorySharePercents(
            minors: entry.categories.map { $0.minor })
        return HStack(spacing: 12) {
            ZStack {
                if entry.categories.isEmpty || entry.hideBalances {
                    // 隱藏結餘嗰陣連分類比例都唔出（同 app 統計頁遮 %／bar 一致）。
                    Circle().stroke(Color.white.opacity(0.15), lineWidth: 11)
                } else {
                    ForEach(Array(entry.categories.enumerated()), id: \.offset) { index, cat in
                        let start = entry.categories.prefix(index).reduce(0) { saturatingAddMinor($0, $1.minor) }
                        Circle()
                            .trim(from: CGFloat(start) / CGFloat(total),
                                  to: CGFloat(saturatingAddMinor(start, cat.minor)) / CGFloat(total))
                            .stroke(WT.categoryColors[index % WT.categoryColors.count],
                                    style: StrokeStyle(lineWidth: 11))
                            .rotationEffect(.degrees(-90))
                    }
                }
            }.frame(width: 62, height: 62)
                .privacySensitive()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if entry.categories.isEmpty {
                    Text(t("本月未有支出", "No spending this month"))
                        .font(.system(size: 12)).foregroundStyle(WT.muted)
                } else {
                    ForEach(Array(entry.categories.enumerated()), id: \.offset) { index, cat in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(WT.categoryColors[index % WT.categoryColors.count])
                                .frame(width: 8, height: 8)
                            Text(entry.isEnglish ? cat.nameEn : cat.name)
                                .font(.system(size: 11.5)).foregroundStyle(WT.cream).lineLimit(1)
                            Spacer()
                            Text(moneyShort(cat.minor))
                                .font(.system(size: 11.5, weight: .bold)).foregroundStyle(WT.cream)
                            Text(entry.hideBalances ? "****"
                                 : "\(sharePercents[index])%")
                                .font(.system(size: 11)).foregroundStyle(WT.muted)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .privacySensitive()
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel((entry.isEnglish ? cat.nameEn : cat.name)
                            + " " + moneyShort(cat.minor) + " "
                            + (entry.hideBalances ? "****"
                               : "\(sharePercents[index])%"))
                    }
                }
            }
        }
    }

    // 第4頁：最近3筆
    private var recentPage: some View {
        VStack(spacing: 0) {
            if entry.recentItems.isEmpty {
                Text(t("未有交易", "No transactions yet"))
                    .font(.system(size: 12)).foregroundStyle(WT.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            } else {
                ForEach(Array(entry.recentItems.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 8) {
                        Image(systemName: categorySymbol(item.category))
                            .font(.system(size: 11)).foregroundStyle(WT.blue)
                            .frame(width: 24, height: 24)
                            .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 7))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.merchant.isEmpty ? t("未知商戶", "Unknown") : item.merchant)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(WT.cream).lineLimit(1)
                            Text(recentSubtitle(item))
                                .font(.system(size: 9.5)).foregroundStyle(WT.muted).lineLimit(1)
                        }
                        Spacer()
                        Text((item.direction == "income" ? "+" : "") + moneyShort(item.minor))
                            .font(.system(size: 12.5, weight: .bold)).foregroundStyle(WT.cream)
                    }.padding(.vertical, 3)
                    .privacySensitive()
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.merchant.isEmpty ? t("未知商戶", "Unknown") : item.merchant)，\(recentSubtitle(item))，\((item.direction == "income" ? "+" : "") + moneyShort(item.minor))")
                    if index < entry.recentItems.count - 1 {
                        Divider().overlay(Color.white.opacity(0.08))
                    }
                }
            }
        }
    }

    private func categorySymbol(_ category: String) -> String {
        switch category {
        case "餐飲": return "fork.knife"
        case "交通": return "tram.fill"
        case "超市": return "cart.fill"
        case "便利店": return "storefront.fill"
        case "購物": return "bag.fill"
        case "娛樂": return "play.tv.fill"
        case "醫療": return "cross.case.fill"
        case "家居水電": return "house.fill"
        case "教育": return "book.fill"
        case "服飾": return "tshirt.fill"
        case "訂閱": return "repeat.circle.fill"
        case "社交": return "person.2.fill"
        case "美容": return "sparkles"
        case "薪金": return "banknote.fill"
        default: return "ellipsis.circle.fill"
        }
    }

    private func recentSubtitle(_ item: RecentItem) -> String {
        let date = Date(timeIntervalSince1970: item.date)
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: entry.isEnglish ? "en_US" : "zh_Hant_HK")
        let day: String
        if cal.isDateInToday(date) { day = t("今日", "Today") }
        else if cal.isDateInYesterday(date) { day = t("尋日", "Yesterday") }
        else { f.dateFormat = "M/d"; day = f.string(from: date) }
        f.dateFormat = "HH:mm"
        let cat = entry.isEnglish ? item.categoryEn : item.category
        return "\(day) \(f.string(from: date)) · \(cat)"
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            Group {
                switch entry.page {
                case 1: pendingPage
                case 2: categoryPage
                case 3: recentPage
                default: summaryPage
                }
            }.frame(maxHeight: .infinity)
            navRow
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Text(t("今日支出", "TODAY"))
                .font(.system(size: 10)).foregroundStyle(WT.muted)
            Text(money(entry.todayExpenseMinor, decimals: false))
                .font(.system(size: 26, weight: .heavy)).foregroundStyle(WT.cream)
                .lineLimit(1).minimumScaleFactor(0.55)
                .privacySensitive()
                .accessibilityLabel(t("今日支出 \(money(entry.todayExpenseMinor, decimals: false))",
                                      "Today's spending \(money(entry.todayExpenseMinor, decimals: false))"))
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                statBox(t("本週", "This Week"), moneyShort(entry.weekExpenseMinor))
                statBox(t("本月", "This Month"), moneyShort(entry.monthExpenseMinor))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// 撳 widget 開 app 對應頁：中 widget 跟目前頁，小／鎖屏有待確認
    /// 就去待確認，冇就去總覽。掣（確認／忽略／切頁）唔受影響，
    /// 撳掣以外範圍先跟 widgetURL。
    private var deepLink: URL? {
        let host: String
        switch family {
        case .systemMedium:
            host = ["summary", "pending", "categories", "recent"][min(3, max(0, entry.page))]
        default:
            host = entry.pendingCount > 0 ? "pending" : "summary"
        }
        return URL(string: "meowneys://\(host)")
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                // 鎖屏時鐘上面一行：inline 只容許 Text／Image。
                Text("🐾 " + t("今日 ", "Today ") + moneyShort(entry.todayExpenseMinor)
                     + (entry.pendingCount > 0
                        ? t(" · 待確認 \(entry.pendingCount)", " · \(entry.pendingCount) pending")
                        : ""))
                    .privacySensitive()
                    .accessibilityLabel(t("今日支出 \(money(entry.todayExpenseMinor))\(entry.pendingCount > 0 ? "，待確認 \(entry.pendingCount) 筆" : "")",
                                          "Today's spending \(money(entry.todayExpenseMinor))\(entry.pendingCount > 0 ? ", \(entry.pendingCount) pending" : "")"))
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: "pawprint.fill").font(.caption2)
                            .accessibilityHidden(true)
                        Text(moneyShort(entry.todayExpenseMinor))
                            .font(.caption2).fontWeight(.bold)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .privacySensitive()
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(t("今日支出 \(money(entry.todayExpenseMinor))",
                                      "Today's spending \(money(entry.todayExpenseMinor))"))
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    Image(systemName: "pawprint.fill").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("今日支出", "Today's spending")).font(.caption2)
                        Text(money(entry.todayExpenseMinor)).font(.headline)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .privacySensitive()
                    }
                    Spacer()
                    if entry.pendingCount > 0 {
                        Text("\(entry.pendingCount)").font(.caption).fontWeight(.bold)
                            .padding(5).background(Circle().stroke(lineWidth: 1.5))
                            .privacySensitive()
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(t("今日支出 \(money(entry.todayExpenseMinor))\(entry.pendingCount > 0 ? "，待確認 \(entry.pendingCount) 筆" : "")",
                                      "Today's spending \(money(entry.todayExpenseMinor))\(entry.pendingCount > 0 ? ", \(entry.pendingCount) pending" : "")"))
            case .systemMedium:
                mediumView
            default:
                smallView
            }
        }
        .widgetURL(deepLink)
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }
}

@main
struct AutoLedgerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AutoLedgerWidget", provider: LedgerProvider()) { entry in
            LedgerWidgetView(entry: entry)
                .containerBackground(for: .widget) { WT.gradient }
        }
        .configurationDisplayName("Meowneys")
        .description("今日／本週／本月、待確認確認、分類同最近交易。Summary, pending, categories and recent.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular,
                            .accessoryCircular, .accessoryInline])
    }
}
