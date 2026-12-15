import SwiftUI

// MARK: - Round7（continuous test-fix）：設定接線完整性
//
// 審計發現幾處「半接線」：設定改咗，但部分畫面／入口唔跟。
// 呢度集中純邏輯（可測），各畫面改用同一套判斷，唔好再各自
// 寫死：
// 1. 外觀：root 做咗「內容固定深色 scheme（深啡主題對比）＋
//    preferredColorScheme 跟設定（鍵盤／彈窗／選單）」，但多個
//    sheet 硬寫 .preferredColorScheme(.dark)，淺色／跟隨系統
//    入到 sheet 就失效。統一用 .meowneysAppearance()。
// 2. 顯示帳目時間／標籤／每日備註：主列表交易行以前永遠顯示
//    時間、標籤、備註，關咗開關都照出。
// 3. 日期格式：只有 LedgerFormat.dateTimeText 跟設定，多處全
//    日期顯示（日曆 a11y、定期下次日期、訂閱日期、趨勢標籤、
//    願望時間）硬寫跟語言格式，揀咗 2026/12/11 都唔變。
// 4. 功能開關：訂閱關咗每日頁提醒 banner 同設定入口照出；
//    預算關咗統計分類預算卡同超支通知照出；標籤關咗設定入口
//    同搜尋標籤配對照行。
// 5. AI 自動分類：in-flight 請求返嚟嗰陣唔再查開關，用戶中途
//    關咗都照套用建議。

/// Overnight round47 fuzz2：設定字串值正規化。備份／舊版／
/// 手改 defaults 寫入 "LIGHT"、" light "、"en-US"、"zh_Hant"、
/// "slash_ymd" 呢類變體嗰陣，以前全部認唔到：外觀跌返深色、
/// 英文系統揀咗繁中都出英文、日期格式跌返預設，設定頁
/// Picker 仲因為 tag 對唔上變空白。認得嘅變體一律正規化做
/// Picker tag 寫法；真怪值先跌返預設（語言 system／外觀
/// dark／日期 default，同以前 default 分支一致）。
enum SettingsValuePolicy {
    private static func normalized(_ raw: String) -> String {
        // Overnight round70 fuzz3：全形（ｅｎ／ｌｉｇｈｔ／
        // ｓｌａｓｈ－ｙｍｄ，中文輸入法／手寫備份常見）同
        // 不可見格式字元（en+零寬）以前認唔到，揀繁中出
        // 英文、外觀跌深色、Picker 空白，同 round47 同一
        // 類問題嘅新寫法。先剝不可見、width folding 先比。
        let invisible: Set<Unicode.Scalar> = [
            "\u{00AD}", "\u{034F}", "\u{061C}", "\u{180E}",
            "\u{200B}", "\u{200C}",
            "\u{200D}", "\u{200E}", "\u{200F}", "\u{202A}",
            "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
            "\u{2060}", "\u{2066}", "\u{2067}", "\u{2068}",
            "\u{2069}", "\u{206A}", "\u{206B}", "\u{206C}",
            "\u{206D}", "\u{206E}", "\u{206F}",
            "\u{FE0E}", "\u{FE0F}", "\u{FEFF}",
            "\u{FFF9}", "\u{FFFA}", "\u{FFFB}"
        ]
        return String(String.UnicodeScalarView(
            raw.unicodeScalars.filter { !invisible.contains($0) }))
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
    }

    /// "system" / "zh-Hant" / "en"（Picker tag 寫法）。
    static func canonicalLanguage(_ raw: String) -> String {
        // Overnight round99 fuzz5：帶括號地區尾巴嘅語言名
        // （English (US)／Cantonese (Hong Kong)／
        // 繁體中文（香港））以前認唔到跌跟系統。
        var value = normalized(raw)
        if let paren = value.firstIndex(where: {
            $0 == "(" || $0 == "（"
        }) {
            value = String(value[..<paren])
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
        }
        if value == "en" || value.hasPrefix("en-")
            || value == "english" {
            return "en"
        }
        // Round70 fuzz3：「中文」／粵語 locale（yue-HK，香港
        // 裝置語言寫法）以前跌跟系統，英文系統揀中文都出英文。
        // Overnight round87 fuzz4：廣東話（繁體寫法，round70
        // 只認簡體广东话）／粤语／繁中／英文名 Chinese／
        // Traditional Chinese 以前跌跟系統，英文系統揀中文
        // 都出英文。
        if value == "zh" || value.hasPrefix("zh-")
            || value == "yue" || value.hasPrefix("yue-")
            || value == "cantonese" || value == "chinese"
            || value == "traditional chinese"
            || value == "simplified chinese"
            || value == "中文" || value == "粵語" || value == "粤语"
            || value == "廣東話" || value == "广东话"
            || value == "繁中" || value == "简体" || value == "繁體"
            || value == "繁體中文" || value == "简体中文"
            || value == "繁体中文"
            // Overnight round107 final fuzz：中文繁體／
            // 繁體字寫法以前跌跟系統。
            || value == "中文繁體" || value == "繁體字"
            // Overnight round119 fuzz3：简体字／繁体字
            // （round107 只加繁體字，簡體寫法漏咗）同
            // Cantonese Chinese／Hong Kong Chinese
            // 以前跌跟系統，英文系統揀中文都出英文。
            || value == "简体字" || value == "繁体字"
            || value == "cantonese chinese"
            || value == "hong kong chinese"
            || value == "香港中文" {
            return "zh-Hant"
        }
        // "system"／"跟隨系統"／空／怪值一律跟系統。
        return "system"
    }

    // Overnight round87 fuzz4：canonical 同備份白名單共用
    // 同一組寫法，唔好兩邊各寫一份再漂移（以前加新寫法要
    // 改兩處，漏一處就還原唔到或者 Picker 空白）。
    // 新寫法：dark/light mode、深色／淺色模式、automatic、
    // 跟隨系統設定、系統預設；日期 yyyy-mm-dd（ISO pattern，
    // 手寫備份最常見）／dd-mm-yyyy／點分隔以前全部認唔到。
    // mm/dd/yyyy 唔估——同 dd/mm 撞義，寧願跌預設。
    // Overnight round99 fuzz5：dark-mode／light-mode
    // 連字號寫法、夜間／日間模式、跟隨系統外觀／系統、
    // yyyy年MM月dd日／dd/MM/yy／slashYMD 駝峰寫法以前
    // 全部認唔到（外觀跌深色、日期跌預設）。
    // Overnight round107 final fuzz：darkmode／
    // night mode／深色主題／黑色模式、跟系統、單字母
    // 日期 pattern（yyyy年M月d日／yyyy-M-d／d/M/yyyy）
    // 以前全部認唔到跌預設。
    private static let lightValues: Set<String> = [
        "light", "light mode", "light-mode", "lightmode",
        "day mode",
        "淺色", "浅色", "淺色模式", "浅色模式", "日間模式",
        "淺色主題", "白色模式",
        // Overnight round119 fuzz3：日間／白天模式
        // （夜間模式 round99 已認，日間淨名漏咗）。
        "日間", "白天模式"
    ]
    private static let darkValues: Set<String> = [
        "dark", "dark mode", "dark-mode", "darkmode",
        "night mode",
        "深色", "深色模式", "夜間模式",
        "深色主題", "黑色模式", "夜間", "黑夜模式"
    ]
    private static let systemAppearanceValues: Set<String> = [
        "system", "auto", "automatic", "跟隨系統", "跟随系统",
        "跟隨系統設定", "跟随系统设置", "系統預設", "系统默认",
        "跟隨系統外觀", "系统", "系統", "跟系統", "跟随"
    ]
    private static let slashYmdValues: Set<String> = [
        "slash-ymd", "slashymd", "yyyy/mm/dd", "yyyy-mm-dd",
        "yyyy.mm.dd", "yyyy年mm月dd日",
        "yyyy年m月d日", "yyyy-m-d", "yyyy/m/d"
    ]
    private static let slashDmyValues: Set<String> = [
        "slash-dmy", "slashdmy", "dd/mm/yyyy", "dd-mm-yyyy",
        "dd.mm.yyyy", "dd/mm/yy", "d/m/yyyy", "d-m-yyyy"
    ]

    /// "dark" / "light" / "system"。
    static func canonicalAppearance(_ raw: String) -> String {
        // Round70 fuzz3：中文／auto 寫法（淺色／深色／
        // 跟隨系統／auto）以前全部跌深色——揀跟隨系統
        // 嘅備份還原完變深色，仲唔知點解。
        let value = normalized(raw)
        if lightValues.contains(value) { return "light" }
        if systemAppearanceValues.contains(value) { return "system" }
        return "dark"
    }

    /// 備份白名單用：變體認得先套用，真怪值唔好覆寫現有設定。
    static func isRecognizedAppearance(_ raw: String) -> Bool {
        let value = normalized(raw)
        return lightValues.contains(value)
            || darkValues.contains(value)
            || systemAppearanceValues.contains(value)
    }

    static func isRecognizedDateFormat(_ raw: String) -> Bool {
        let value = normalized(raw)
        return value == "default"
            || slashYmdValues.contains(value)
            || slashDmyValues.contains(value)
    }

    /// "default" / "slash-ymd" / "slash-dmy"。
    static func canonicalDateFormat(_ raw: String) -> String {
        // Round70 fuzz3：手寫備份用 pattern 本身
        // （yyyy/mm/dd）以前認唔到跌預設。
        let value = normalized(raw)
        if slashYmdValues.contains(value) { return "slash-ymd" }
        if slashDmyValues.contains(value) { return "slash-dmy" }
        return "default"
    }
}

/// Overnight round87 fuzz4：私隱 bool 設定（隱藏結餘／
/// 生物辨識鎖）嘅 defaults 型別變體。以前 getter 用
/// `bool(forKey:)`：寫入字串「是」／「on」／數字字串
/// 嗰陣回 false——用戶明明開咗隱藏／鎖，金額照出、
/// app 唔鎖；@AppStorage Bool 讀字串一樣跌預設 false，
/// 兩邊仲可能唔一致。Widget 嗰邊 round83 已做
/// fail-closed，app 本體漏咗。認得嘅寫法照認；有值但
/// 認唔到就 fail-closed（當開住）；冇 key 先係預設關。
enum SettingsBoolPolicy {
    static func value(stored: Any?, failClosed: Bool) -> Bool {
        guard let stored else { return false }
        if let number = stored as? NSNumber {
            // Bool 同數字都橋接做 NSNumber；objCType 分：
            // "c"/"B" 係 Bool，其餘數字非零當開。
            let type = String(cString: number.objCType)
            if type == "c" || type == "B" {
                return number.boolValue
            }
            return number.doubleValue != 0
        }
        if let text = stored as? String {
            // Overnight round99 fuzz5：disable／n／f／停用／
            // ✗／"0.0" 呢啲明確關閉寫法以前認唔到，
            // fail-closed 當開住——用戶關咗隱藏／鎖都仲遮
            // 住鎖住；enable／y／t／啟用／開啓／✓ 同數字
            // 字串（"2"）一併認返。零寬字元夾住（t+ZWSP
            // +rue）先剝走再比。真怪值照舊 fail-closed。
            let invisible: Set<Unicode.Scalar> = [
                "\u{00AD}", "\u{034F}", "\u{061C}", "\u{180E}",
                "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}",
                "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}",
                "\u{202D}", "\u{202E}", "\u{2060}", "\u{2066}",
                "\u{2067}", "\u{2068}", "\u{2069}", "\u{206A}",
                "\u{206B}", "\u{206C}", "\u{206D}", "\u{206E}",
                "\u{206F}", "\u{FE0E}", "\u{FE0F}", "\u{FEFF}",
                "\u{FFF9}", "\u{FFFA}", "\u{FFFB}"
            ]
            let value = String(String.UnicodeScalarView(
                text.unicodeScalars.filter {
                    !invisible.contains($0)
                }))
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch value {
            // Overnight round107 final fuzz：粵語係／
            // 唔係、真／假、開著／關著以前認唔到，
            // fail-closed 當開住——關咗隱藏／鎖都仲
            // 遮住鎖住。
            case "true", "yes", "on", "1", "enabled", "enable",
                 "y", "t", "✓", "✔",
                 "是", "開", "开", "開啟", "开启", "開啓",
                 "啟用", "启用", "係", "真", "開著", "开着",
                 // Overnight round119 fuzz3：粵語開咗／
                 // 開住以前認唔到，fail-closed 當開住。
                 "開咗", "開住":
                return true
            case "false", "no", "off", "0", "disabled",
                 "disable", "n", "f", "✗", "✘", "×",
                 "否", "關", "关", "關閉", "关闭", "停用", "",
                 "唔係", "假", "關著", "关着",
                 // Overnight round119 fuzz3：粵語閂／熄／
                 // 閂咗／關住以前認唔到，fail-closed
                 // 當開住——用戶閂咗隱藏／鎖都仲遮住鎖住。
                 "閂", "熄", "閂咗", "關住", "关住":
                return false
            default:
                if let number = Double(value) {
                    return number != 0
                }
                return failClosed
            }
        }
        return failClosed
    }

    /// 啟動嗰陣將變體寫法寫返真 Bool，令 @AppStorage
    /// 讀者（隱私遮蓋、列表金額、設定開關）同
    /// FeatureStore getter 睇到同一個值。
    static func normalize(defaults: UserDefaults, key: String) {
        guard let stored = defaults.object(forKey: key) else { return }
        if let number = stored as? NSNumber {
            let type = String(cString: number.objCType)
            if type == "c" || type == "B" { return }
        }
        defaults.set(value(stored: stored, failClosed: true),
                     forKey: key)
    }
}

/// Overnight round70 fuzz3：顯示貨幣 Picker 只有九個 tag，
/// 但備份白名單認 fallbackExchangeRates 全部貨幣（AUD／
/// SGD／MOP…）——還原一份 AUD 備份之後 Picker tag 對唔上
/// 變空白，用戶唔知而家顯示緊邊種貨幣；defaults 寫小寫
/// 「jpy」一樣空白。Picker 選項要包埋目前值（正規化後
/// 係三字代碼先包，垃圾長字串唔好入 Picker 撐爆版面）。
enum DisplayCurrencyPickerPolicy {
    static let baseCodes = ["HKD", "USD", "JPY", "KRW", "THB",
                            "TWD", "CNY", "EUR", "GBP"]

    static func codes(current: String) -> [String] {
        let normalized = current
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard normalized.count == 3,
              normalized.unicodeScalars.allSatisfy({
                  $0.value >= 65 && $0.value <= 90
              }),
              !baseCodes.contains(normalized) else {
            return baseCodes
        }
        return baseCodes + [normalized]
    }
}

/// 外觀設定 → 系統介面 scheme。內容本身永遠深色（見 modifier），
/// 呢度只決定鍵盤／彈窗／選單等系統介面深淺，同設定頁文案一致。
enum AppearancePolicy {
    /// "light" / "dark" / nil（跟隨系統或者唔認得嘅值當跟隨系統？
    /// 唔係——舊資料／備份寫咗怪值嗰陣，預設係 dark（app 主題），
    /// 同 ContentView 以前 default 分支一致）。
    static func preferredSchemeName(appearance: String) -> String? {
        // Overnight round47：大小寫／空白變體（"LIGHT"）認返，
        // 唔好靜靜雞跌深色；真怪值先當預設 dark。
        switch SettingsValuePolicy.canonicalAppearance(appearance) {
        case "light": return "light"
        case "system": return nil
        default: return "dark"
        }
    }

    static func preferredScheme(appearance: String) -> ColorScheme? {
        switch preferredSchemeName(appearance: appearance) {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

/// 同 root（ContentView）一致嘅外觀套用：內容固定深色 scheme
/// 保證深啡主題對比，preferredColorScheme 跟用戶設定俾系統
/// 介面（鍵盤、彈窗、選單、sheet 本身）。Sheet 呈現會重置
/// environment，所以每個 sheet 根都要套，唔可以硬寫 .dark。
struct MeowneysAppearanceModifier: ViewModifier {
    @AppStorage("appearance") private var appearance = "dark"

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(AppearancePolicy.preferredScheme(appearance: appearance))
    }
}

extension View {
    func meowneysAppearance() -> some View {
        modifier(MeowneysAppearanceModifier())
    }
}

/// 日期顯示格式選擇（純邏輯）：跟「日期格式」設定＋語言＋
/// 「顯示帳目時間」。LedgerFormat.dateText / dateTimeText 共用，
/// 其他全日期顯示唔好再自己砌 formatter。
enum DateDisplayPolicy {
    static func format(dateFormat: String, isEnglish: Bool, showTime: Bool)
        -> (pattern: String, localeID: String) {
        let base: (pattern: String, localeID: String)
        // Overnight round47："slash_ymd"／" SLASH-YMD " 變體認返。
        switch SettingsValuePolicy.canonicalDateFormat(dateFormat) {
        case "slash-ymd":
            base = ("yyyy/MM/dd", "en_US_POSIX")
        case "slash-dmy":
            base = ("dd/MM/yyyy", "en_US_POSIX")
        default:
            base = isEnglish ? ("MMM d, yyyy", "en_US") : ("yyyy年M月d日", "zh_HK")
        }
        return (showTime ? base.pattern + " HH:mm" : base.pattern, base.localeID)
    }
}

/// 主列表交易行第二行（分類・戶口・時間・標籤・備註）嘅組成：
/// 時間跟「顯示帳目時間」，標籤跟標籤功能開關，備註跟每日
/// 備註開關。以前三樣都無條件顯示。
enum TransactionDetailPolicy {
    static func parts(category: String,
                      account: String,
                      timeText: String,
                      showTime: Bool,
                      tags: [String],
                      showTags: Bool,
                      note: String,
                      showNote: Bool) -> [String] {
        var parts = [category, account]
        if showTime {
            parts.append(timeText)
        }
        if showTags && !tags.isEmpty {
            parts.append(tags.joined(separator: " "))
        }
        if showNote && !note.isEmpty {
            parts.append(note)
        }
        return parts
    }
}

/// 功能開關對「分頁以外入口／提醒」嘅可見性。開關文案講明只係
/// 隱藏入口、資料同計算不變——但入口唔止分頁：banner、統計卡、
/// 設定頁入口、搜尋配對、超支通知都係入口／提醒，要一齊跟。
enum FeatureVisibilityPolicy {
    /// 每日頁訂閱扣款提醒 banner。
    static func showsSubscriptionBanner(subscriptionsEnabled: Bool) -> Bool {
        subscriptionsEnabled
    }

    /// 設定頁「標籤」管理入口。
    static func showsTagsEntry(tagsEnabled: Bool) -> Bool {
        tagsEnabled
    }

    /// 設定頁／功能中心「定期交易／訂閱」入口。
    static func showsRecurringEntry(subscriptionsEnabled: Bool) -> Bool {
        subscriptionsEnabled
    }

    /// 統計頁分類預算卡。
    static func showsCategoryBudgetCard(budgetEnabled: Bool) -> Bool {
        budgetEnabled
    }

    /// 超支／分類預算通知：預算功能關咗就唔彈（異常提醒唔受影響，
    /// 嗰個係另一個功能）。overBudgetAlertsEnabled 係預算頁入面
    /// 嘅提醒開關，兩個都要開先彈。
    static func budgetAlertsAllowed(budgetEnabled: Bool,
                                    overBudgetAlertsEnabled: Bool) -> Bool {
        budgetEnabled && overBudgetAlertsEnabled
    }

    /// 搜尋配對用嘅標籤：標籤功能關咗，搜尋唔好再靠睇唔到嘅
    /// 標籤命中（用戶會唔明點解嗰筆出咗嚟）。
    static func searchableTags(tags: [String], tagsEnabled: Bool) -> [String] {
        tagsEnabled ? tags : []
    }

    /// Overnight round3：Widget 預算條以前唔理預算開關，快照
    /// 照寫 budgetMinor，關咗預算主畫面照出 %／剩額。關咗就
    /// 寫 0，Widget 嗰邊 budgetMinor > 0 先出條，自動隱藏。
    static func widgetBudgetMinor(budgetEnabled: Bool,
                                  budgetMinor: Int) -> Int {
        budgetEnabled ? budgetMinor : 0
    }

    /// Overnight round3：AI 洞察預算卡／% 以前唔理預算開關。
    /// 關咗回 0，卡顯示「未設定」、進度條同超支提示一齊收起，
    /// 同統計頁分類預算卡一致。
    static func aiBudgetDisplayMinor(budgetEnabled: Bool,
                                     budgetMinor: Int) -> Int {
        budgetEnabled ? budgetMinor : 0
    }
}

/// Overnight round3：測試通知掣唔可以俾假訊號。以前擷取通知
/// 關咗照彈「已記錄待確認」（用戶以為擷取通知開住）、總開關
/// 關咗撳落冇反應冇解釋、系統授權被拒但擷取開關關咗嗰陣
/// 警告唔出。判定次序：總開關 → 擷取開關 → 系統授權，
/// 邊樣擋住就講邊樣，全部通先真送。
enum TestNotificationPolicy {
    enum Outcome: Equatable {
        case send
        case masterOff
        case captureOff
        case authorizationDenied
    }

    static func outcome(masterEnabled: Bool,
                        captureEnabled: Bool,
                        authorized: Bool) -> Outcome {
        if !masterEnabled { return .masterOff }
        if !captureEnabled { return .captureOff }
        if !authorized { return .authorizationDenied }
        return .send
    }
}

/// AI 自動分類建議套用閘門：請求出發前查過開關唔夠——用戶
/// 喺請求 in-flight 期間關咗開關（或者鎖返 Gemini），返嚟
/// 嗰陣唔可以照套用。
enum AIClassifyApplyPolicy {
    static func shouldApply(autoClassifyEnabled: Bool,
                            geminiUnlocked: Bool,
                            isPending: Bool,
                            isTrashed: Bool,
                            categoryUnchanged: Bool,
                            alreadyLearned: Bool) -> Bool {
        autoClassifyEnabled
            && geminiUnlocked
            && isPending
            && !isTrashed
            && categoryUnchanged
            && !alreadyLearned
    }
}
