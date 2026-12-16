import SwiftUI
import WidgetKit

// Overnight round2：貨幣小數位 minimal copy（watch widget
// target 唔可以共用 app 嘅 Models.swift）。定義以 app 嘅
// CurrencyMinorUnits 為準，改嗰邊要同步改呢度：JPY／KRW／
// VND／IDR 零位、KWD／BHD／OMR 三位、其餘兩位。
private enum CurrencyMinorUnits {
    /// Round55 fuzz3：貨幣代碼變體（全形／零寬夾雜）同
    /// app CurrencyMinorUnits.normalizedCode 同一把尺。
    static func normalizedCode(_ currencyCode: String) -> String {
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}",
            "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}",
            "\u{202D}", "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}",
            "\u{00AD}",
            // Round235：同 app LedgerSearch 不可見表
            // 對齊（ALM／CGJ／蒙古文分隔符／
            // annotation／變體選擇符／不可見運算
            // 符），夾呢啲字元嘅貨幣碼以前認唔到
            // 跌 HKD／兩位小數。
            "\u{061C}", "\u{034F}", "\u{180E}",
            "\u{2061}", "\u{2062}", "\u{2063}",
            "\u{2064}", "\u{FFF9}", "\u{FFFA}",
            "\u{FFFB}", "\u{FFFC}"
        ]
        // Round71 fuzz4：內部空白（NBSP／thin space 夾喺
        // 代碼中間「HK\u{00A0}D」）以前 trim 唔走，認唔到
        // 貨幣跌 HKD／兩位小數。代碼唔會有空白，一律剝走
        // （同 app CurrencyMinorUnits.normalizedCode 一致）。
        let cleaned = String(String.UnicodeScalarView(
            currencyCode.unicodeScalars.filter {
                !invisible.contains($0)
                    // Round239：不可見範圍同 app
                    // LedgerSearch 對齊（蒙古文
                    // FVS／廢棄格式／filler／
                    // tag／變體補充）——夾呢啲
                    // 字元嘅貨幣碼以前 extension
                    // 認唔到跌 HKD／兩位小數，
                    // Watch context 守衛成份拒收。
                    && !(0x180B...0x180D).contains($0.value)
                    && $0.value != 0x180F
                    && !(0x206A...0x206F).contains($0.value)
                    && $0.value != 0x115F
                    && $0.value != 0x1160
                    && $0.value != 0x3164
                    && $0.value != 0xFFA0
                    && $0.value != 0x2800
                    && $0.value != 0x17B4
                    && $0.value != 0x17B5
                    && !(0xE0000...0xE007F).contains($0.value)
                    && !(0xE0100...0xE01EF).contains($0.value)
                    // Round251：specials／keycap／format
                    // controls／C1 同 app identity 表對齊
                    && !(0xFFF0...0xFFF8).contains($0.value)
                    && $0.value != 0x20E3
                    && !(0x1BCA0...0x1BCA3).contains($0.value)
                    && !(0x1D173...0x1D17A).contains($0.value)
                    && !(0x13430...0x1343F).contains($0.value)
                    && !(0x80...0x9F).contains($0.value)
                    && !(0xFDD0...0xFDEF).contains($0.value) // Round255 noncharacters
                    && ($0.value & 0xFFFE) != 0xFFFE
                    // Round259：其餘 Cf 格式字元同身份表對齊
                    && !(0x0600...0x0605).contains($0.value)
                    && $0.value != 0x06DD
                    && $0.value != 0x070F
                    && !(0x0890...0x0891).contains($0.value)
                    && $0.value != 0x08E2
                    && $0.value != 0x110BD
                    && $0.value != 0x110CD
                    && !(0xFE00...0xFE0F).contains($0.value)
                    && !CharacterSet.whitespacesAndNewlines
                        .contains($0)
            }))
            .folding(options: [.widthInsensitive], locale: nil)
            .uppercased()
        // Round235：符號形貨幣（S$／A$／MOP$／₫
        // 等）同 app CurrencyMinorUnits
        // Round226 一把尺——extension copy 以前
        // 冇同步，快照貨幣寫符號形嗰陣認唔到：
        // widget／WatchWidget 跌 HKD、₫ 小數位
        // 跌兩位差 100 倍，Watch context 守衛
        // （sanitized == normalized）成份拒收、
        // hide 開關都唔更新。真未知照舊原樣。
        switch cleaned {
        case "HK$": return "HKD"
        case "US$": return "USD"
        case "NT$": return "TWD"
        case "S$", "SGD$": return "SGD"
        case "A$", "AUD$": return "AUD"
        case "MOP$": return "MOP"
        case "₫", "VND₫": return "VND"
        // Round247：其餘符號形貨幣（NZ$／C$／
        // R$／RM／RP／¥／€／£／₩／฿／₱／₹／
        // ₺／zł／Kč／៛／৳／RMB，Ching 貨幣欄
        // 一早認）以前存檔／快照寫符號形認唔到：
        // IDR 小數位跌兩位差 100 倍、Widget／
        // Watch 跌 HKD／成份拒收。¥ 跟 Ching
        // 貨幣欄當 JPY；真未知照舊原樣。
        case "NZ$": return "NZD"
        case "C$", "CAD$": return "CAD"
        case "R$": return "BRL"
        case "RM": return "MYR"
        case "RP": return "IDR"
        case "RMB": return "CNY"
        case "¥": return "JPY"
        case "€": return "EUR"
        case "£": return "GBP"
        case "₩": return "KRW"
        case "฿": return "THB"
        case "₱": return "PHP"
        case "₹": return "INR"
        case "₺": return "TRY"
        case "ZŁ": return "PLN"
        case "KČ": return "CZK"
        case "៛": return "KHR"
        case "৳": return "BDT"
        // Round251：其餘 Ching 貨幣欄寫法（FT／R／
        // $／HK／US／円＋中文名／短英文名，同 app
        // CurrencyMinorUnits 一把尺）以前快照寫
        // 呢啲形認唔到跌 HKD／context 成份拒收。
        case "FT": return "HUF"
        case "R": return "ZAR"
        case "$", "HK", "港幣", "港元", "港币",
             "HKDOLLAR", "HKDOLLARS": return "HKD"
        case "US", "美元", "美金",
             "USDOLLAR", "USDOLLARS": return "USD"
        case "円", "日圓", "日元", "日幣", "日圆",
             "YEN", "YENS": return "JPY"
        case "人民幣", "人民币", "RENMINBI",
             "YUAN", "YUANS": return "CNY"
        case "歐元", "欧元", "EURO", "EUROS":
            return "EUR"
        case "英鎊", "英镑": return "GBP"
        case "韓元", "韓圜", "韓幣", "韩元",
             "WON", "WONS": return "KRW"
        case "泰銖", "泰幣", "泰铢",
             "BAHT", "BAHTS": return "THB"
        case "澳門幣", "澳門元", "澳门币", "澳门元",
             "PATACA", "PATACAS": return "MOP"
        case "澳元": return "AUD"
        case "加元": return "CAD"
        case "新加坡元", "新加坡幣": return "SGD"
        case "新台幣", "台幣", "新台币", "台币":
            return "TWD"
        case "越南盾", "DONG": return "VND"
        // Round255：其餘 Ching 貨幣欄長名／短名／
        // 中文長名（Australian dollars／ringgit／
        // zloty／紐元／令吉／盧比／澳大利亞元等）
        // 以前存檔／快照寫呢啲形認唔到——Widget／
        // Watch 跌 HKD、Watch context 成份拒收、
        // IDR 小數位跌兩位；Ching 貨幣欄一早認。
        // 真未知照舊原樣，淨克朗／比索／第納爾／
        // 里亞爾多國共用照舊唔估。
        case "HONGKONGDOLLAR", "HONGKONGDOLLARS",
             "港紙": return "HKD"
        case "美紙": return "USD"
        case "JAPANESEYEN", "JAPANESEYENS": return "JPY"
        case "CHINESEYUAN", "CHINESEYUANS",
             "人仔": return "CNY"
        case "BRITISHPOUND", "BRITISHPOUNDS",
             "POUNDSTERLING": return "GBP"
        case "SOUTHKOREANWON", "SOUTHKOREANWONS",
             "韓圓", "韩圆", "韩币": return "KRW"
        case "THAIBAHT", "THAIBAHTS",
             "泰币": return "THB"
        case "MACANESEPATACA", "MACANESEPATACAS":
            return "MOP"
        case "AUSTRALIANDOLLAR", "AUSTRALIANDOLLARS",
             "澳幣", "澳币", "澳大利亞元",
             "澳大利亚元", "澳洲元": return "AUD"
        case "CANADIANDOLLAR", "CANADIANDOLLARS",
             "加幣", "加币", "加拿大元": return "CAD"
        case "SINGAPOREDOLLAR", "SINGAPOREDOLLARS",
             "新加坡币", "坡幣", "坡币", "坡紙":
            return "SGD"
        case "TAIWANDOLLAR", "TAIWANDOLLARS",
             "臺幣": return "TWD"
        case "VIETNAMESEDONG": return "VND"
        case "NEWZEALANDDOLLAR", "NEWZEALANDDOLLARS",
             "紐元", "紐幣", "纽元", "纽币",
             "新西蘭元", "新西兰元": return "NZD"
        case "SWISSFRANC", "SWISSFRANCS",
             "FRANC", "FRANCS", "瑞士法郎", "法郎":
            return "CHF"
        case "MALAYSIANRINGGIT", "MALAYSIANRINGGITS",
             "RINGGIT", "RINGGITS", "令吉", "馬幣",
             "马币", "馬來西亞令吉",
             "马来西亚令吉": return "MYR"
        case "PHILIPPINEPESO", "PHILIPPINEPESOS",
             "菲律賓比索", "菲律宾比索": return "PHP"
        case "INDONESIANRUPIAH", "RUPIAH", "RUPIAHS",
             "印尼盾", "印度尼西亞盾",
             "印度尼西亚盾": return "IDR"
        case "INDIANRUPEE", "INDIANRUPEES",
             "RUPEE", "RUPEES", "盧比", "卢比",
             "印度盧比", "印度卢比": return "INR"
        case "UAEDIRHAM", "UAEDIRHAMS",
             "DIRHAM", "DIRHAMS", "迪拉姆",
             "阿聯酋迪拉姆", "阿联酋迪拉姆":
            return "AED"
        case "POLISHZLOTY", "POLISHZLOTYS",
             "ZLOTY", "ZLOTYS", "茲羅提", "兹罗提",
             "波蘭茲羅提", "波兰兹罗提": return "PLN"
        case "CZECHKORUNA", "CZECHKORUNAS",
             "KORUNA", "KORUNAS", "捷克克朗":
            return "CZK"
        case "HUNGARIANFORINT", "HUNGARIANFORINTS",
             "FORINT", "FORINTS", "福林",
             "匈牙利福林": return "HUF"
        case "TURKISHLIRA", "TURKISHLIRAS",
             "LIRA", "LIRAS", "里拉", "土耳其里拉":
            return "TRY"
        case "SOUTHAFRICANRAND", "SOUTHAFRICANRANDS",
             "RAND", "RANDS", "蘭特", "兰特",
             "南非蘭特", "南非兰特": return "ZAR"
        case "BRAZILIANREAL", "BRAZILIANREAIS",
             "REAL", "REAIS", "雷亞爾", "雷亚尔",
             "巴西雷亞爾", "巴西雷亚尔": return "BRL"
        case "CAMBODIANRIEL", "CAMBODIANRIELS",
             "RIEL", "RIELS", "瑞爾", "瑞尔",
             "柬埔寨瑞爾", "柬埔寨瑞尔": return "KHR"
        case "BANGLADESHITAKA", "BANGLADESHITAKAS",
             "TAKA", "TAKAS", "塔卡", "孟加拉塔卡":
            return "BDT"
        case "MYANMARKYAT", "MYANMARKYATS",
             "KYAT", "KYATS", "緬元", "緬幣",
             "缅元", "缅币", "緬甸元", "缅甸元":
            return "MMK"
        case "BRUNEIDOLLAR", "BRUNEIDOLLARS",
             "汶萊元", "文萊元", "汶萊幣", "汶幣",
             "汶莱元", "文莱元", "汶币": return "BND"
        case "SRILANKARUPEE", "SRILANKARUPEES",
             "斯里蘭卡盧比", "斯里兰卡卢比":
            return "LKR"
        case "PAKISTANRUPEE", "PAKISTANRUPEES",
             "巴基斯坦盧比", "巴基斯坦卢比":
            return "PKR"
        case "SWEDISHKRONA", "SWEDISHKRONAS",
             "瑞典克朗": return "SEK"
        case "NORWEGIANKRONE", "NORWEGIANKRONER",
             "挪威克朗": return "NOK"
        case "DANISHKRONE", "DANISHKRONER",
             "丹麥克朗", "丹麦克朗": return "DKK"
        case "KUWAITIDINAR", "KUWAITIDINARS",
             "科威特第納爾", "科威特第纳尔":
            return "KWD"
        case "BAHRAINIDINAR", "BAHRAINIDINARS",
             "巴林第納爾", "巴林第纳尔": return "BHD"
        case "OMANIRIAL", "OMANIRIALS",
             "阿曼里亞爾", "阿曼里亚尔": return "OMR"
        case "SAUDIRIYAL", "SAUDIRIYALS",
             "沙特里亞爾", "沙地里亞爾",
             "沙特里亚尔": return "SAR"
        case "QATARIRIYAL", "QATARIRIYALS",
             "卡塔爾里亞爾", "卡塔尔里亚尔":
            return "QAR"
        case "MEXICANPESO", "MEXICANPESOS",
             "墨西哥比索": return "MXN"
        // Round259：港人口語貨幣名（歐羅／英磅／
        // 澳紙／加紙／紐紙／台紙／美鈔／日紙／
        // 韓紙＋簡體寫法，AI 守衛 Round130 一早
        // 認）＋其餘貨幣符號（₽／₴／₸／₼／₾／
        // ֏／₭／₮，AI 符號表一早認）以前存檔／
        // 快照寫呢啲形認唔到——Widget／Watch 跌
        // HKD、Watch context 成份拒收。真未知照舊。
        case "歐羅", "欧罗": return "EUR"
        case "英磅": return "GBP"
        case "澳紙", "澳纸": return "AUD"
        case "加紙", "加纸": return "CAD"
        case "紐紙", "纽纸": return "NZD"
        case "台紙", "台纸": return "TWD"
        case "美鈔", "美钞", "美纸": return "USD"
        case "日紙", "日纸": return "JPY"
        case "韓紙", "韩纸": return "KRW"
        case "港纸": return "HKD"
        case "₽": return "RUB"
        case "₴": return "UAH"
        case "₸": return "KZT"
        case "₼": return "AZN"
        case "₾": return "GEL"
        case "֏": return "AMD"
        case "₭": return "LAK"
        case "₮": return "MNT"
        default: return cleaned
        }
    }

    // Round83 fuzz5：支援貨幣白名單（同 app
    // fallbackExchangeRates key 同步，改嗰邊要同步
    // 改三個 extension copy）。以前淨驗 3 個字母：
    // 損壞快照寫 XXX 照出「XXX 68.00」，Watch 照
    // XXX 入數傳返 phone 靜靜當 HKD，畫面貨幣同
    // 入帳貨幣唔一致。未知代碼一律跌 HKD。
    static let supportedCodes: Set<String> = [
        "HKD", "USD", "JPY", "CNY", "EUR", "GBP", "KRW",
        "THB", "AUD", "CAD", "SGD", "TWD", "MOP", "NZD",
        "CHF", "MYR", "PHP", "IDR", "VND", "INR", "AED",
        "KWD", "BHD", "OMR", "SEK", "NOK", "DKK", "PLN",
        "CZK", "HUF", "TRY", "ZAR", "MXN", "BRL", "SAR",
        "QAR", "LKR", "PKR", "BDT", "MMK", "KHR", "BND"
    ]

    static func isSupported(_ currencyCode: String) -> Bool {
        supportedCodes.contains(normalizedCode(currencyCode))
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

// Apple Watch 錶面 complication：圓形／corner 今日支出、
// 長方形今日＋本週＋預算、inline 一行。金額 privacySensitive
// （錶鎖定／唔喺手腕嗰陣遮蔽），placeholder 唔用假金額。
struct WatchEntry: TimelineEntry {
    var date: Date
    var todayMinor: Int
    var weekMinor: Int
    var monthMinor: Int
    var budgetMinor: Int
    var pendingCount: Int
    var hideBalances: Bool
    var currency: String
    var isEnglish: Bool
    // placeholder 骨架用：true 嗰陣成個 view redacted，唔出假金額。
    var isPlaceholder: Bool = false
    var budgetPercent: Int {
        guard budgetMinor > 0 else { return 0 }
        // Round55 fuzz3：負本月金額（損壞快照）以前出負
        // 百分比，夾返 0...100。
        return Int((min(1, max(0, Double(monthMinor)
            / Double(budgetMinor))) * 100).rounded())
    }
    func money(_ minor: Int) -> String {
        if hideBalances { return "****" }
        // Overnight round14：空貨幣代碼當 HKD（同 app／Watch app／
        // iPhone widget 一致）；以前出「 123」冇貨幣符號。
        // Round43 fuzz：代碼要係 3 個英文字母，損壞快照嘅
        // 超長代碼唔好將金額擠出 complication。
        let stored = CurrencyMinorUnits.normalizedCode(currency)
        let code = CurrencyMinorUnits.isSupported(stored)
            ? stored : "HKD"
        let f = NumberFormatter(); f.numberStyle = .decimal
        f.minimumFractionDigits = 0; f.maximumFractionDigits = 0
        // Overnight round2：除數跟 CurrencyMinorUnits copy
        // （VND／IDR 除 1、KWD／BHD／OMR 除 1000）。
        let major = Double(minor)
            / CurrencyMinorUnits.divisor(for: code)
        // Round83 fuzz5：損壞快照天文數字以前成串擠爆
        // complication（minimumScaleFactor 縮到睇唔到）；
        // 百萬級以上出 M／B compact，正常金額照精確。
        // Round147：門檻同 iPhone widget compactMajorText
        // 一把尺降到一萬加 k 級——HK$12,345 以前成串出
        // 喺圓形 complication 俾 lineLimit 截斷，睇唔到
        // 尾數；一萬以下照精確整數。
        if major.isFinite, abs(major) >= 10_000 {
            let units: [(Double, String)] = [
                (1_000.0, "k"), (1_000_000.0, "M"),
                (1_000_000_000.0, "B"),
                (1_000_000_000_000.0, "T"),
                (1_000_000_000_000_000.0, "P"),
                (1_000_000_000_000_000_000.0, "E")
            ]
            var index = 0
            while index < units.count - 1,
                  abs(major) / units[index].0 >= 999.95 {
                index += 1
            }
            return (code == "HKD" ? "HK$" : code + " ")
                + String(format: "%.1f%@",
                         major / units[index].0,
                         units[index].1)
        }
        let text = f.string(from: NSNumber(
            value: major)) ?? "0"
        return (code == "HKD" ? "HK$" : code + " ") + text
    }
}

struct WatchProvider: TimelineProvider {
    /// Round143 fuzz：placeholder 同 current() 共用
    /// 語言判斷——以前 placeholder 冇剝零寬／不可見
    /// 字元（current() round83 有剝），語言夾零寬嗰陣
    /// placeholder 骨架出中文、真 entry 出英文，兩邊
    /// 唔一致。
    static func isEnglishValue(_ raw: String?) -> Bool {
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}",
            "\u{200E}", "\u{200F}", "\u{202A}",
            "\u{202B}", "\u{202C}", "\u{202D}",
            "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}",
            "\u{FEFF}", "\u{00AD}"
        ]
        // Round243：語言清洗跟返身份
        // 不可見表（ALM／CGJ／蒙古文／
        // 廢棄格式／filler／tag／變體
        // 補充）——「en+tag」以前跌返
        // 中文標籤，同 Watch app 唔一致。
        let value = String(String.UnicodeScalarView(
            (raw ?? "").unicodeScalars.filter {
                !invisible.contains($0)
                    && $0.value != 0x061C
                    && $0.value != 0x034F
                    && !(0x180B...0x180F)
                        .contains($0.value)
                    && !(0x206A...0x206F)
                        .contains($0.value)
                    && $0.value != 0x115F
                    && $0.value != 0x1160
                    && $0.value != 0x3164
                    && $0.value != 0xFFA0
                    && $0.value != 0x2800
                    && $0.value != 0x17B4
                    && $0.value != 0x17B5
                    && !(0xFFF9...0xFFFC)
                        .contains($0.value)
                    && !(0xE0000...0xE007F)
                        .contains($0.value)
                    && !(0xE0100...0xE01EF)
                        .contains($0.value)
                    // Round251：specials／keycap／format
                    // controls／C1 同 app identity 表對齊
                    && !(0xFFF0...0xFFF8).contains($0.value)
                    && $0.value != 0x20E3
                    && !(0x1BCA0...0x1BCA3).contains($0.value)
                    && !(0x1D173...0x1D17A).contains($0.value)
                    && !(0x13430...0x1343F).contains($0.value)
                    && !(0x80...0x9F).contains($0.value)
                    && !(0xFDD0...0xFDEF).contains($0.value) // Round255 noncharacters
                    && ($0.value & 0xFFFE) != 0xFFFE
                    // Round259：其餘 Cf 格式字元同身份表對齊
                    && !(0x0600...0x0605).contains($0.value)
                    && $0.value != 0x06DD
                    && $0.value != 0x070F
                    && !(0x0890...0x0891).contains($0.value)
                    && $0.value != 0x08E2
                    && $0.value != 0x110BD
                    && $0.value != 0x110CD
                    && !(0xFE00...0xFE0F)
                        .contains($0.value)
                    && !(0x2061...0x2064)
                        .contains($0.value)
            }))
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        return value == "en" || value.hasPrefix("en-")
            || value == "english"
    }

    func placeholder(in context: Context) -> WatchEntry {
        // 唔用假金額：全 0＋isPlaceholder，view 會 redacted 做骨架。
        return WatchEntry(date: Date(), todayMinor: 0, weekMinor: 0, monthMinor: 0,
                          budgetMinor: 0, pendingCount: 0, hideBalances: false,
                          currency: "HKD",
                          isEnglish: Self.isEnglishValue(
                              UserDefaults(
                                  suiteName: resolvedAppGroupID(
                                      requested: "group.com.wong.autoledger.watch"))?
                                  .string(forKey: "widgetLanguage")),
                          isPlaceholder: true)
    }
    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        // 預覽出真快照，冇資料就係 0，唔扮有數。
        completion(current())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        // 唔再每小時 reload：一次過俾未來 7 個午夜嘅 entry（今日／
        // 本週／本月按日界預先歸零），policy 去到最後一個午夜先再
        // reload；有新帳嗰陣 Watch app 會主動 reloadAllTimelines。
        let cal = Calendar.current
        let base = current()
        var entries = [base]
        var cursor = cal.startOfDay(for: base.date)
        for _ in 0..<7 {
            guard let midnight = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = midnight
            var e = base
            e.date = midnight
            if !cal.isDate(midnight, inSameDayAs: base.date) { e.todayMinor = 0 }
            if !isSameMondayWeek(midnight, base.date, calendar: cal) {
                e.weekMinor = 0
            }
            if !cal.isDate(midnight, equalTo: base.date, toGranularity: .month) {
                e.monthMinor = 0
            }
            entries.append(e)
        }
        completion(Timeline(entries: entries,
                            policy: .after(entries.last?.date ?? base.date)))
    }
    private func current() -> WatchEntry {
        var e = WatchEntry(date: Date(), todayMinor: 0, weekMinor: 0, monthMinor: 0,
                           budgetMinor: 0, pendingCount: 0, hideBalances: false,
                           currency: "HKD", isEnglish: false)
        guard let d = UserDefaults(suiteName: resolvedAppGroupID(requested: "group.com.wong.autoledger.watch")) else { return e }
        let cal = Calendar.current
        // Round71 fuzz4：scalar 型別清洗（同 widget／
        // Watch app 一把尺）——Bool 快照日／金額、未來
        // 太遠快照、語言變體 en-US 以前全部跌錯分支。
        let snap: Date? = {
            guard let number = d.object(
                    forKey: "widgetSnapshotDay") as? NSNumber,
                  String(cString: number.objCType) != "c"
            else { return nil }
            let value = number.doubleValue
            guard value > 0, value.isFinite,
                  value <= Date().timeIntervalSince1970 + 86_400
            else { return nil }
            return Date(timeIntervalSince1970: value)
        }()
        func snapshotInt(_ key: String) -> Int {
            guard let number = d.object(forKey: key)
                    as? NSNumber,
                  String(cString: number.objCType) != "c"
            else { return 0 }
            let value = number.doubleValue
            guard value.isFinite, value == value.rounded(),
                  value >= Double(Int.min),
                  value < Double(Int.max) else { return 0 }
            return Int(value)
        }
        // Round140：有號總額（退款多過支出係負數，同
        // app／iPhone widget 一把尺），唔夾 0。
        if snap.map({ cal.isDateInToday($0) }) == true {
            e.todayMinor = snapshotInt("widgetTodayExpenseMinor")
        }
        if let s = snap, isSameMondayWeek(s, Date(), calendar: cal) {
            e.weekMinor = snapshotInt("widgetWeekExpenseMinor")
        }
        if snap.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
            e.monthMinor = snapshotInt("widgetMonthExpenseMinor")
        }
        e.budgetMinor = max(0, snapshotInt("widgetBudgetMinor"))
        e.pendingCount = min(999_999,
                             max(0, snapshotInt("widgetPendingCount")))
        // Round83 fuzz5：hide 型別變體 fail-closed（同
        // widget／Watch app 一把尺），唔好錶面露金額。
        e.hideBalances = {
            guard let raw = d.object(
                forKey: "widgetHideBalances") else {
                return false
            }
            if let number = raw as? NSNumber {
                return !number.doubleValue.isFinite
                    || number.doubleValue != 0
            }
            if let string = raw as? String {
                // Round231：hide 字串夾零寬／annotation
                // （"false\u{200B}"）以前對唔上 false 表，
                // 跌 fail-closed 遮金額，同 iPhone widget
                // snapshotBool 清洗後判斷唔一致。先剝
                // 不可見字元先比；認唔到照舊 fail-closed。
                let invisible: Set<Unicode.Scalar> = [
                    "\u{200B}", "\u{200C}", "\u{200D}",
                    "\u{200E}", "\u{200F}", "\u{202A}",
                    "\u{202B}", "\u{202C}", "\u{202D}",
                    "\u{202E}", "\u{2060}", "\u{2066}",
                    "\u{2067}", "\u{2068}", "\u{2069}",
                    "\u{FEFF}", "\u{00AD}", "\u{061C}",
                    "\u{FFF9}", "\u{FFFA}", "\u{FFFB}",
                    "\u{FFFC}"
                ]
                let text = String(String.UnicodeScalarView(
                    string.unicodeScalars.filter {
                        !invisible.contains($0)
                            // Round243：hide 清洗
                            // 補返 CGJ／蒙古文／
                            // 廢棄格式／filler／
                            // tag／變體補充——
                            // 「false+tag」以前跌
                            // fail-closed 遮金額，
                            // 同 widget 唔一致；
                            // 認唔到照舊
                            // fail-closed。
                            && $0.value != 0x034F
                            && !(0x180B...0x180F)
                                .contains($0.value)
                            && !(0x206A...0x206F)
                                .contains($0.value)
                            && $0.value != 0x115F
                            && $0.value != 0x1160
                            && $0.value != 0x3164
                            && $0.value != 0xFFA0
                            && $0.value != 0x2800
                            && $0.value != 0x17B4
                            && $0.value != 0x17B5
                            && !(0xE0000...0xE007F)
                                .contains($0.value)
                            && !(0xE0100...0xE01EF)
                                .contains($0.value)
                            // Round251：specials／keycap／format
                            // controls／C1 同 app identity 表對齊
                            && !(0xFFF0...0xFFF8).contains($0.value)
                            && $0.value != 0x20E3
                            && !(0x1BCA0...0x1BCA3).contains($0.value)
                            && !(0x1D173...0x1D17A).contains($0.value)
                            && !(0x13430...0x1343F).contains($0.value)
                            && !(0x80...0x9F).contains($0.value)
                            && !(0xFDD0...0xFDEF).contains($0.value) // Round255 noncharacters
                            && ($0.value & 0xFFFE) != 0xFFFE
                            // Round259：其餘 Cf 格式字元同身份表對齊
                            && !(0x0600...0x0605).contains($0.value)
                            && $0.value != 0x06DD
                            && $0.value != 0x070F
                            && !(0x0890...0x0891).contains($0.value)
                            && $0.value != 0x08E2
                            && $0.value != 0x110BD
                            && $0.value != 0x110CD
                            && !(0xFE00...0xFE0F)
                                .contains($0.value)
                            && !(0x2061...0x2064)
                                .contains($0.value)
                    }))
                    .folding(options: [.widthInsensitive],
                             locale: nil)
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    .lowercased()
                // Round239：bool 字串寫法同
                // 備份 BackupFlexibleBool 一把
                // 尺（off／n／0.0／✗／冇／
                // 無／停用／關）——以前 hide
                // 寫「off」跌 fail-closed 遮
                // 金額；認唔到照舊 fail-closed。
                if ["false", "no", "off", "n",
                    "0", "0.0", "\u{5426}", "✗",
                    "✘", "冇", "無", "停用",
                    "關", "关", "disabled", "disable", "inactive", "deactivate", "deactivated", "f", "×", "關閉", "关闭", "唔係", "假", "關著", "关着", "閂", "熄", "閂咗", "關住", "关住"].contains(text) { // Round247 // P0: empty string removed, unknown/empty hide fails closed
                    return false
                }
                return true
            }
            return true
        }()
        e.currency = d.string(forKey: "widgetDisplayCurrency") ?? "HKD"
        // Round55 fuzz3：語言變體（"EN"／" en "）唔好跌返中文。
        // Round71 fuzz4：en-US／en_US／english／全形同 app
        // canonicalLanguage 一把尺。
        // Round83 fuzz5：語言夾零寬以前呢度冇剝（widget／
        // Watch app 有剝、complication 漏咗），en+零寬
        // 跌返中文標籤。Round143：同 placeholder 共用
        // isEnglishValue。
        e.isEnglish = Self.isEnglishValue(
            d.string(forKey: "widgetLanguage"))
        return e
    }
}

struct WatchWidgetView: View {
    var entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    private var blue: Color { Color(red: 0, green: 153.0/255, blue: 1) }
    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "pawprint.fill").foregroundStyle(blue)
                            .accessibilityHidden(true)
                        Text(entry.isEnglish ? "Today" : "今日支出")
                            .font(.system(size: 11, weight: .bold))
                        Spacer()
                        if entry.pendingCount > 0 {
                            Text(entry.isEnglish ? "Pending \(entry.pendingCount)"
                                                 : "待確認 \(entry.pendingCount)")
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(.orange)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .layoutPriority(1)
                                .privacySensitive()
                        }
                    }
                    Text(entry.money(entry.todayMinor))
                        .font(.system(size: 17, weight: .heavy)).lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .privacySensitive()
                    HStack {
                        Text((entry.isEnglish ? "Week " : "本週 ") + entry.money(entry.weekMinor))
                        Spacer()
                        if entry.budgetMinor > 0 {
                            Text((entry.isEnglish ? "Budget " : "預算 ")
                                 + (entry.hideBalances ? "****%" : "\(entry.budgetPercent)%"))
                        }
                    }.font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .privacySensitive()
                    if entry.budgetMinor > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.2))
                                Capsule().fill(entry.budgetPercent >= 100 ? Color.orange : blue)
                                    .frame(width: entry.hideBalances || entry.monthMinor <= 0 ? 0
                                           : max(5, geo.size.width
                                           * min(1, Double(entry.monthMinor) / Double(max(1, entry.budgetMinor)))))
                            }
                        }.frame(height: 4)
                            .privacySensitive()
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                    + entry.money(entry.todayMinor)
                    + (entry.pendingCount > 0
                       ? (entry.isEnglish ? ", \(entry.pendingCount) pending"
                                          : "，待確認 \(entry.pendingCount) 筆")
                       : ""))
            case .accessoryInline:
                Text("🐾 " + entry.money(entry.todayMinor)
                     + (entry.pendingCount > 0 ? " · \(entry.pendingCount)" : ""))
                    .privacySensitive()
                    .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                        + entry.money(entry.todayMinor)
                        + (entry.pendingCount > 0
                           ? (entry.isEnglish ? ", \(entry.pendingCount) pending"
                                              : "，待確認 \(entry.pendingCount) 筆")
                           : ""))
            case .accessoryCorner:
                // 錶面四角：金額喺角位，弧形標籤寫「今日支出」，
                // 有待確認就改標籤提用家（唔出筆數以外嘅資料）。
                Text(entry.money(entry.todayMinor))
                    .font(.system(size: 14, weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .privacySensitive()
                    .widgetLabel {
                        Text(entry.pendingCount > 0
                             ? (entry.isEnglish ? "\(entry.pendingCount) pending"
                                                : "待確認 \(entry.pendingCount)")
                             : (entry.isEnglish ? "Today" : "今日支出"))
                            .privacySensitive()
                    }
                    .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                        + entry.money(entry.todayMinor)
                        + (entry.pendingCount > 0
                           ? (entry.isEnglish ? ", \(entry.pendingCount) pending"
                                              : "，待確認 \(entry.pendingCount) 筆")
                           : ""))
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 10)).foregroundStyle(blue)
                            .accessibilityHidden(true)
                        Text(entry.money(entry.todayMinor))
                            .font(.system(size: 13, weight: .heavy))
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .privacySensitive()
                        Text(entry.isEnglish ? "Today" : "今日")
                            .font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel((entry.isEnglish ? "Today's spending " : "今日支出 ")
                    + entry.money(entry.todayMinor))
            }
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
        .containerBackground(for: .widget) { Color.clear }
    }
}

@main
struct AutoLedgerWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AutoLedgerWatchWidget", provider: WatchProvider()) { entry in
            WatchWidgetView(entry: entry)
        }
        .configurationDisplayName("Meowneys")
        .description("今日支出同待確認。Today's spending and pending.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular,
                            .accessoryInline, .accessoryCorner])
    }
}
