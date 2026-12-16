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

struct PendingItem: Encodable {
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
    // Round83 fuzz5：清洗前嘅原始 fingerprint。store 入面
    // 嗰筆可能真係帶住空白／零寬（figures 原樣寫 tx 嘅
    // fingerprint），淨用清洗版查 store 會對唔上；performer
    // 兩個都試。快照 JSON 本身冇呢欄，sanitizedPending 填。
    var rawFingerprint: String? = nil
    // Round126：同 fingerprint＋同秒第幾筆（app 快照編號）。
    // Optional 兼容舊快照；nil 當第 0 筆。
    var occurrence: Int? = nil
}
struct RecentItem: Encodable {
    var merchant: String
    var minor: Int
    var date: Double
    var category: String
    var categoryEn: String
    var direction: String
}
struct CategoryItem: Encodable {
    var name: String
    var nameEn: String
    var minor: Int
}
struct QueuedAction: Encodable {
    var action: String
    var fingerprint: String
    // Round24：交易日期同 fingerprint 一齊做身份（同 app
    // WidgetSnapshot.QueuedAction 同步；同 fingerprint 多筆
    // 嗰陣 app 先對得啱嗰一筆，唔會確認埋另一筆 pending）。
    var date: Double? = nil
    // Round126：同指紋同秒第幾筆，app 套用排隊嗰陣揀啱。
    var occurrence: Int? = nil
}

// Round83 fuzz5：快照 JSON 型別變體容錯解碼（同 round79
// 備份型別容錯同一把尺：認得照收、垃圾先丟嗰筆）。
// 以前一欄型別寫法唔同（minor 寫成 "6800"、needsReview
// 寫成 "false"／1、date 寫成字串、商戶寫成數字）成筆
// 俾 FailableDecodable 丟棄——待確認 badge 有數、清單
// 冇嗰筆，用家永遠確認唔到。needsReview 垃圾值當要
// 核對（唔俾 widget 確認，安全方向）；排隊 date 垃圾值
// 用 -1 哨兵，唔跌返「冇日期」唯一 match 後備亂估。
private struct FlexibleSnapshotInt: Decodable {
    var value: Int
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
            return
        }
        if let double = try? container.decode(Double.self),
           double.isFinite, double == double.rounded(),
           double >= Double(Int.min),
           double < Double(Int.max) {
            value = Int(double)
            return
        }
        if let raw = try? container.decode(String.self) {
            // Round251：快照整數字串地區數字／夾
            // 不可見／撇號底線千分位（備份
            // BackupFlexibleMinor 一早認）以前
            // 解唔到成筆待確認俾丟棄，badge 有數
            // 清單冇嗰筆。剝不可見＋地區數字映射
            // ＋淨剝數字之間撇號／底線先解。
            var mapped = ""
            for scalar in SnapshotStore
                .cleanedFingerprint(raw).unicodeScalars {
                switch scalar.value {
                case 0x0660...0x0669:
                    mapped.append(String(scalar.value - 0x0660))
                case 0x06F0...0x06F9:
                    mapped.append(String(scalar.value - 0x06F0))
                case 0x0966...0x096F:
                    mapped.append(String(scalar.value - 0x0966))
                case 0x09E6...0x09EF:
                    mapped.append(String(scalar.value - 0x09E6))
                case 0x0E50...0x0E59:
                    mapped.append(String(scalar.value - 0x0E50))
// Round259：其餘地區數字（老撾／高棉／
                // 緬甸／藏文／蒙古文／印度各文／僧伽羅／
                // 數學／分段數字，MMK／KHR 金額日常寫法）
                // 以前認唔到——金額成行跳過／編號跌哨兵。
                case 0x0ED0...0x0ED9:
                    mapped.append(String(scalar.value - 0x0ED0))
                case 0x17E0...0x17E9:
                    mapped.append(String(scalar.value - 0x17E0))
                case 0x1040...0x1049:
                    mapped.append(String(scalar.value - 0x1040))
                case 0x0F20...0x0F29:
                    mapped.append(String(scalar.value - 0x0F20))
                case 0x1810...0x1819:
                    mapped.append(String(scalar.value - 0x1810))
                case 0x0A66...0x0A6F:
                    mapped.append(String(scalar.value - 0x0A66))
                case 0x0AE6...0x0AEF:
                    mapped.append(String(scalar.value - 0x0AE6))
                case 0x0B66...0x0B6F:
                    mapped.append(String(scalar.value - 0x0B66))
                case 0x0BE6...0x0BEF:
                    mapped.append(String(scalar.value - 0x0BE6))
                case 0x0C66...0x0C6F:
                    mapped.append(String(scalar.value - 0x0C66))
                case 0x0CE6...0x0CEF:
                    mapped.append(String(scalar.value - 0x0CE6))
                case 0x0DE6...0x0DEF:
                    mapped.append(String(scalar.value - 0x0DE6))
                case 0x1D7CE...0x1D7D7:
                    mapped.append(String(scalar.value - 0x1D7CE))
                case 0x1D7D8...0x1D7E1:
                    mapped.append(String(scalar.value - 0x1D7D8))
                case 0x1D7E2...0x1D7EB:
                    mapped.append(String(scalar.value - 0x1D7E2))
                case 0x1D7EC...0x1D7F5:
                    mapped.append(String(scalar.value - 0x1D7EC))
                case 0x1D7F6...0x1D7FF:
                    mapped.append(String(scalar.value - 0x1D7F6))
                case 0x1FBF0...0x1FBF9:
                    mapped.append(String(scalar.value - 0x1FBF0))
                case 0x066C:
                    mapped.append(",")
                default:
                    mapped.unicodeScalars.append(scalar)
                }
            }
            let text = mapped
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(
                    of: "(?<=\\d)['’_](?=\\d)", with: "",
                    options: .regularExpression)
                .replacingOccurrences(of: ",", with: "")
            if let int = Int(text) {
                value = int
                return
            }
            if let double = Double(text), double.isFinite,
               double == double.rounded(),
               double >= Double(Int.min),
               double < Double(Int.max) {
                value = Int(double)
                return
            }
        }
        throw DecodingError.dataCorruptedError(
            in: container, debugDescription: "not an integer")
    }
}

private struct FlexibleSnapshotDouble: Decodable {
    var value: Double
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Round251：快照日期毫秒／微秒／納秒
        // epoch 同 ISO 字串（app 排隊日期
        // Round179–191 一早認）以前照當秒／
        // 解唔到，isValidItemDate 判無效成筆
        // 待確認俾丟棄。秒／毫秒／微秒／納秒
        // 範圍唔重疊逐級除返；ISO 冇時區當
        // 香港時間；真垃圾照舊 throw 丟嗰筆。
        func normalizedEpoch(_ raw: Double) -> Double {
            if raw >= 100_000_000_000_000_000 {
                return raw / 1_000_000_000
            }
            if raw >= 100_000_000_000_000 {
                return raw / 1_000_000
            }
            return raw >= 100_000_000_000
                ? raw / 1000 : raw
        }
        if let double = try? container.decode(Double.self),
           double.isFinite {
            value = normalizedEpoch(double)
            return
        }
        if let raw = try? container.decode(String.self) {
            // Round255：快照日期地區數字／撇號底線
            // 千分位 epoch（FlexibleSnapshotInt
            // Round251 一早認）以前 Double／日期
            // 格式解唔到，成筆待確認俾丟棄。
            var mapped = ""
            for scalar in SnapshotStore
                .cleanedFingerprint(raw).unicodeScalars {
                switch scalar.value {
                case 0x0660...0x0669:
                    mapped.append(String(scalar.value - 0x0660))
                case 0x06F0...0x06F9:
                    mapped.append(String(scalar.value - 0x06F0))
                case 0x0966...0x096F:
                    mapped.append(String(scalar.value - 0x0966))
                case 0x09E6...0x09EF:
                    mapped.append(String(scalar.value - 0x09E6))
                case 0x0E50...0x0E59:
                    mapped.append(String(scalar.value - 0x0E50))
// Round259：其餘地區數字（老撾／高棉／
                // 緬甸／藏文／蒙古文／印度各文／僧伽羅／
                // 數學／分段數字，MMK／KHR 金額日常寫法）
                // 以前認唔到——金額成行跳過／編號跌哨兵。
                case 0x0ED0...0x0ED9:
                    mapped.append(String(scalar.value - 0x0ED0))
                case 0x17E0...0x17E9:
                    mapped.append(String(scalar.value - 0x17E0))
                case 0x1040...0x1049:
                    mapped.append(String(scalar.value - 0x1040))
                case 0x0F20...0x0F29:
                    mapped.append(String(scalar.value - 0x0F20))
                case 0x1810...0x1819:
                    mapped.append(String(scalar.value - 0x1810))
                case 0x0A66...0x0A6F:
                    mapped.append(String(scalar.value - 0x0A66))
                case 0x0AE6...0x0AEF:
                    mapped.append(String(scalar.value - 0x0AE6))
                case 0x0B66...0x0B6F:
                    mapped.append(String(scalar.value - 0x0B66))
                case 0x0BE6...0x0BEF:
                    mapped.append(String(scalar.value - 0x0BE6))
                case 0x0C66...0x0C6F:
                    mapped.append(String(scalar.value - 0x0C66))
                case 0x0CE6...0x0CEF:
                    mapped.append(String(scalar.value - 0x0CE6))
                case 0x0DE6...0x0DEF:
                    mapped.append(String(scalar.value - 0x0DE6))
                case 0x1D7CE...0x1D7D7:
                    mapped.append(String(scalar.value - 0x1D7CE))
                case 0x1D7D8...0x1D7E1:
                    mapped.append(String(scalar.value - 0x1D7D8))
                case 0x1D7E2...0x1D7EB:
                    mapped.append(String(scalar.value - 0x1D7E2))
                case 0x1D7EC...0x1D7F5:
                    mapped.append(String(scalar.value - 0x1D7EC))
                case 0x1D7F6...0x1D7FF:
                    mapped.append(String(scalar.value - 0x1D7F6))
                case 0x1FBF0...0x1FBF9:
                    mapped.append(String(scalar.value - 0x1FBF0))
                case 0x066C:
                    mapped.append(",")
                default:
                    mapped.unicodeScalars.append(scalar)
                }
            }
            let text = mapped
                .folding(options: [.widthInsensitive],
                         locale: nil)
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
                .replacingOccurrences(
                    of: "(?<=\\d)['’_](?=\\d)", with: "",
                    options: .regularExpression)
                .replacingOccurrences(of: ",", with: "")
            if let double = Double(text), double.isFinite {
                value = normalizedEpoch(double)
                return
            }
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [
                .withInternetDateTime, .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = fractional.date(from: text)
                ?? plain.date(from: text) {
                value = date.timeIntervalSince1970
                return
            }
            // Round255：快照日期格式跟返 app 排隊
            // 日期表（點號／中文／香港日月年／
            // 兩位年，Round195–223 一早認）以前
            // widget 得年行先六式，呢啲寫法成筆
            // 待確認俾丟棄。香港解法日行先，唔估
            // 美式；回讀驗證照舊拒 31/02。
            for format in ["yyyy-MM-dd HH:mm:ss",
                           "yyyy-MM-dd HH:mm",
                           "yyyy-MM-dd",
                           "yyyy/MM/dd HH:mm:ss",
                           "yyyy/MM/dd HH:mm",
                           "yyyy/MM/dd",
                           "yyyy.MM.dd HH:mm:ss",
                           "yyyy.MM.dd HH:mm",
                           "yyyy.MM.dd",
                           "yyyy年MM月dd日 HH:mm:ss",
                           "yyyy年MM月dd日 HH:mm",
                           "yyyy年MM月dd日",
                           "dd/MM/yyyy HH:mm:ss",
                           "dd/MM/yyyy HH:mm",
                           "dd/MM/yyyy",
                           "dd-MM-yyyy HH:mm:ss",
                           "dd-MM-yyyy HH:mm",
                           "dd-MM-yyyy",
                           "dd.MM.yyyy HH:mm:ss",
                           "dd.MM.yyyy HH:mm",
                           "dd.MM.yyyy",
                           "dd/MM/yy HH:mm:ss",
                           "dd/MM/yy HH:mm",
                           "dd/MM/yy",
                           "dd-MM-yy HH:mm:ss",
                           "dd-MM-yy HH:mm",
                           "dd-MM-yy",
                           "dd.MM.yy HH:mm:ss",
                           "dd.MM.yy HH:mm",
                           "dd.MM.yy"] {
                let formatter = DateFormatter()
                formatter.locale =
                    Locale(identifier: "en_US_POSIX")
                formatter.timeZone =
                    TimeZone(identifier: "Asia/Hong_Kong")
                formatter.dateFormat = format
                formatter.isLenient = false
                if let date = formatter.date(from: text) {
                    // 回讀年月日，唔俾 2026-02-31 變 3 月。
                    var calendar =
                        Calendar(identifier: .gregorian)
                    calendar.timeZone =
                        TimeZone(identifier: "Asia/Hong_Kong")
                        ?? .current
                    let parts = text.components(
                        separatedBy:
                            CharacterSet.decimalDigits.inverted)
                        .filter { !$0.isEmpty }
                        .compactMap { Int($0) }
                    let comps = calendar.dateComponents(
                        [.year, .month, .day], from: date)
                    // Round255：日行先格式回讀次序跟格式，
                    // 兩位年補 2000。
                    let expected: (Int, Int, Int)? =
                        parts.count >= 3
                        ? (format.hasPrefix("dd")
                           ? ((parts[2] < 100
                               ? parts[2] + 2000 : parts[2]),
                              parts[1], parts[0])
                           : (parts[0], parts[1], parts[2]))
                        : nil
                    if let expected,
                       comps.year == expected.0,
                       comps.month == expected.1,
                       comps.day == expected.2 {
                        value = date.timeIntervalSince1970
                        return
                    }
                }
            }
        }
        throw DecodingError.dataCorruptedError(
            in: container, debugDescription: "not a number")
    }
}

private struct FlexibleSnapshotString: Decodable {
    var value: String
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            value = string
            return
        }
        // Round251：快照字串欄 bool／非整數
        // 小數（備份 BackupFlexibleString
        // 一早照字面轉文字）以前解唔到——
        // 商戶變空、fingerprint 成筆丟棄。
        if let bool = try? container.decode(Bool.self) {
            value = bool ? "true" : "false"
            return
        }
        if let int = try? container.decode(Int.self) {
            value = String(int)
            return
        }
        if let double = try? container.decode(Double.self),
           double.isFinite {
            if double == double.rounded(),
               double >= Double(Int.min),
               double < Double(Int.max) {
                value = String(Int(double))
            } else {
                value = String(double)
            }
            return
        }
        throw DecodingError.dataCorruptedError(
            in: container, debugDescription: "not a string")
    }
}

private struct FlexibleSnapshotBool: Decodable {
    var value: Bool
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            value = bool
            return
        }
        if let int = try? container.decode(Int.self),
           int == 0 || int == 1 {
            value = int == 1
            return
        }
        // Round251：needsReview 寫成 1.0／0.0
        // （備份 BackupFlexibleBool 一早認）
        // 以前解唔到跌 fail-closed 當要核對，
        // widget 永遠確認唔到嗰筆。
        if let double = try? container.decode(Double.self),
           double == 0 || double == 1 {
            value = double == 1
            return
        }
        if let raw = try? container.decode(String.self) {
            let text = SnapshotStore.cleanedFingerprint(raw)
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            // Round239：bool 字串寫法同備份
            // BackupFlexibleBool 一把尺
            // （on／y／1.0／✓／啟用／開 對
            // off／n／0.0／✗／停用／關）
            // ——以前 needsReview 寫「off」
            // 解碼 throw，成行待確認唔出；
            // 未知字串照舊 throw 唔估。
            if ["true", "yes", "on", "y", "1",
                "1.0", "是", "有", "✓", "✔",
                "啟用", "启用", "開", "开", "enabled", "enable", "active", "activate", "activated", "t", "開啟", "开启", "開啓", "係", "真", "開著", "开着", "開咗", "開住"] // Round247 bool 字跟 SettingsBoolPolicy；Round259 還原 Round255 註解食咗嘅表尾
                .contains(text) {
                value = true
                return
            }
            if ["false", "no", "off", "n", "0",
                "0.0", "否", "✗", "✘", "冇", "無",
                "停用", "關", "关", "disabled", "disable", "inactive", "deactivate", "deactivated", "f", "×", "關閉", "关闭", "唔係", "假", "關著", "关着", "閂", "熄", "閂咗", "關住", "关住"].contains(text) {
                value = false
                return
            }
        }
        throw DecodingError.dataCorruptedError(
            in: container, debugDescription: "not a bool")
    }
}

extension PendingItem: Decodable {
    private enum CodingKeys: String, CodingKey {
        case fingerprint, merchant, minor, direction, date
        case category, categoryEn, needsReview, rawFingerprint
        case occurrence
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        fingerprint = try container.decode(
            FlexibleSnapshotString.self,
            forKey: .fingerprint).value
        merchant = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .merchant))??.value ?? ""
        minor = try container.decode(
            FlexibleSnapshotInt.self, forKey: .minor).value
        direction = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .direction))??.value ?? "expense"
        date = try container.decode(
            FlexibleSnapshotDouble.self, forKey: .date).value
        category = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .category))??.value ?? ""
        categoryEn = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .categoryEn))??.value ?? ""
        if container.contains(.needsReview) {
            // 垃圾 needsReview 當要核對，唔好丟筆又唔好放行。
            needsReview = (try? container.decode(
                FlexibleSnapshotBool.self,
                forKey: .needsReview))?.value ?? true
        } else {
            needsReview = nil
        }
        rawFingerprint = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .rawFingerprint))??.value
        // Round126：occurrence 垃圾／負數當 nil（第 0 筆）。
        if let value = (try? container.decodeIfPresent(
            FlexibleSnapshotInt.self, forKey: .occurrence))??.value,
           value >= 0 {
            occurrence = value
        } else {
            occurrence = nil
        }
    }
}

extension RecentItem: Decodable {
    private enum CodingKeys: String, CodingKey {
        case merchant, minor, date, category, categoryEn
        case direction
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        merchant = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .merchant))??.value ?? ""
        minor = try container.decode(
            FlexibleSnapshotInt.self, forKey: .minor).value
        date = try container.decode(
            FlexibleSnapshotDouble.self, forKey: .date).value
        category = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .category))??.value ?? ""
        categoryEn = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .categoryEn))??.value ?? ""
        direction = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .direction))??.value ?? "expense"
    }
}

extension CategoryItem: Decodable {
    private enum CodingKeys: String, CodingKey {
        case name, nameEn, minor
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        name = try container.decode(
            FlexibleSnapshotString.self, forKey: .name).value
        nameEn = (try? container.decodeIfPresent(
            FlexibleSnapshotString.self,
            forKey: .nameEn))??.value ?? ""
        minor = try container.decode(
            FlexibleSnapshotInt.self, forKey: .minor).value
    }
}

extension QueuedAction: Decodable {
    private enum CodingKeys: String, CodingKey {
        case action, fingerprint, date, occurrence
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        action = try container.decode(
            FlexibleSnapshotString.self, forKey: .action).value
        fingerprint = try container.decode(
            FlexibleSnapshotString.self,
            forKey: .fingerprint).value
        if container.contains(.date) {
            date = (try? container.decode(
                FlexibleSnapshotDouble.self,
                forKey: .date))?.value ?? -1
        } else {
            date = nil
        }
        // Round140：occurrence 以前冇 decode——widget
        // 第二次排隊 re-encode 成份 queue 嗰陣，之前嗰筆
        // 嘅 occurrence 俾洗走，app 嗰邊同指紋同秒兩筆
        // 當 ambiguous 成個動作丟棄。垃圾／負數當 nil。
        if let value = (try? container.decodeIfPresent(
            FlexibleSnapshotInt.self, forKey: .occurrence))??.value,
           value >= 0 {
            occurrence = value
        } else {
            occurrence = nil
        }
    }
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
    var budgetLeftMinor: Int {
        // Overnight round111 final fuzz：本月支出負飽和
        // （退款多過支出嘅損壞快照）嗰陣普通減法 overflow
        // crash widget extension；飽和減法同 app 一把尺。
        let (diff, overflow) = budgetMinor
            .subtractingReportingOverflow(monthExpenseMinor)
        if overflow {
            return monthExpenseMinor < 0 ? Int.max : 0
        }
        return max(0, diff)
    }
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

/// Round83 fuzz5：donut 段界用 Double 累計。以前飽和
/// Int 累計（round71 修咗佔比 %、漏咗 donut 本身）：
/// 兩行 Int.max 總額夾做 Int.max，第一段 trim 0...1
/// 食晒成圈、第二段 1...1 唔見，但 % 出 50/50，
/// 圖同數打架。
func categoryDonutFractions(
    minors: [Int]
) -> [(start: Double, end: Double)] {
    let total = minors.reduce(0.0) {
        $0 + Double(max(0, $1))
    }
    guard total > 0 else {
        return minors.map { _ in (start: 0, end: 0) }
    }
    var cumulative = 0.0
    return minors.map { minor in
        let start = cumulative / total
        cumulative += Double(max(0, minor))
        return (start: start, end: cumulative / total)
    }
}

/// Round83 fuzz5：compact 金額加 M／B 級兼四捨五入
/// 升級（同 app 統計柱 round78 一把尺）。以前得 k：
/// 999,950 出「1000.0k」、一百萬出「1000.0k」，
/// 擠爆格又難讀。major 細過一萬回 nil，caller 出
/// 精確整數。
func compactMajorText(major: Double, symbol: String) -> String? {
    guard major.isFinite, abs(major) >= 10_000 else {
        return nil
    }
    let units: [(divisor: Double, suffix: String)] = [
        (1_000, "k"), (1_000_000, "M"),
        (1_000_000_000, "B"), (1_000_000_000_000, "T"),
        (1_000_000_000_000_000, "P"),
        (1_000_000_000_000_000_000, "E")
    ]
    var index = 0
    while index < units.count - 1,
          abs(major) / units[index].divisor >= 999.95 {
        index += 1
    }
    let value = major / units[index].divisor
    return symbol + String(
        format: "%.1f%@", value, units[index].suffix)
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
        // Round83 fuzz5：跟 app canonicalDirection 同一把
        // 尺。以前淨認 income／transfer exact：快照方向
        // 寫「收入／轉賬／incomes／inflow／夾零寬」全部
        // 當支出，widget 標支出、確認仲加落今日／本週／
        // 本月支出總額。figures 而家寫 canonical rawValue，
        // 呢度係損壞快照嘅第二道防線。
        let compact = cleanedFingerprint(raw)
            .folding(options: [.widthInsensitive], locale: nil)
            .lowercased()
            .filter {
                !$0.isWhitespace && $0 != "-" && $0 != "_"
                    && $0 != "." && $0 != "。" && $0 != "/"
                    && $0 != "／" && $0 != ":" && $0 != "："
                    && $0 != ";" && $0 != "；" && $0 != ","
                    && $0 != "，" && $0 != "(" && $0 != ")"
                    && $0 != "（" && $0 != "）"
            }
        switch compact {
        case "income", "incomes", "inflow", "inflows", "收入":
            return "income"
        case "transfer", "transfers", "轉帳", "轉賬",
             "转账", "轉帐":
            return "transfer"
        default:
            return "expense"
        }
    }

    /// Round83 fuzz5：store statusRaw 變體（round77 app
    /// canonical 認「待確認／Pending／全形／夾零寬」，
    /// widget 直接寫 store 以前 exact "pending" 對唔上
    /// 就當冇嗰筆——needsReview 預檢俾繞過，樂觀更新
    /// 加咗總額先至俾 app 排隊守衛擋返，數字虛增。
    static func isPendingStatusRaw(_ raw: String) -> Bool {
        let compact = cleanedFingerprint(raw)
            .folding(options: [.widthInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return ["pending", "unconfirmed", "待確認", "未確認",
                "待确认", "未确认"].contains(compact)
    }

    /// Round83 fuzz5：待確認身份最近匹配。以前 first
    /// within 1 秒：同 fingerprint 兩筆日期差 0.6 秒，
    /// 撳第二筆會處理第一筆（金額唔同就入錯數）。
    /// 而家揀日期距離最近嗰筆；距離打和但日期唔同
    /// （身份真係分唔開）回 nil 唔估；同日期重複行
    /// 拎第一行（身份完全一樣）。
    static func pendingMatchIndex(
        items: [PendingItem], fingerprint: String, date: Double,
        occurrence: Int? = nil
    ) -> Int? {
        guard date.isFinite else { return nil }
        let target = cleanedFingerprint(fingerprint)
        guard !target.isEmpty else { return nil }
        // Round126：有 occurrence 先按編號揀同秒嗰筆，
        // 同指紋同秒兩筆唔再 ambiguous 成個動作唔做。
        if let occurrence {
            guard occurrence >= 0 else { return nil }
            let sameSecond = items.enumerated().filter {
                cleanedFingerprint($0.element.fingerprint) == target
                    && $0.element.date.rounded() == date.rounded()
            }
            if let hit = sameSecond.first(where: {
                ($0.element.occurrence ?? 0) == occurrence
            }) {
                return hit.offset
            }
            // 快照冇編號（舊版）就跌返下面最近日期邏輯。
            if sameSecond.contains(where: {
                $0.element.occurrence != nil
            }) {
                return nil
            }
        }
        var bestIndex: Int? = nil
        var bestDiff = Double.greatestFiniteMagnitude
        var bestDate = 0.0
        var ambiguous = false
        for (index, item) in items.enumerated()
        where cleanedFingerprint(item.fingerprint) == target {
            let diff = abs(item.date - date)
            guard diff <= 1 else { continue }
            if diff < bestDiff {
                bestIndex = index
                bestDiff = diff
                bestDate = item.date
                ambiguous = false
            } else if diff == bestDiff, item.date != bestDate {
                ambiguous = true
            }
        }
        return ambiguous ? nil : bestIndex
    }

    /// Round95 fuzz6：快照過時身份判定。store 開得到、
    /// fingerprint 查到交易、但冇一筆係待確認近日期
    /// match（已經喺 app 確認／忽略／改咗日期，快照
    /// 未刷新）嗰陣，成個動作唔做。以前照樂觀移除＋
    /// 待確認數再扣一次＋總額再加一次，仲排隊俾 app
    /// 重複學習／回贈／通知；忽略嗰邊 app 守衛擋返
    /// 入垃圾桶，但 widget 數字已經扣錯。store 掂唔
    /// 到（排隊後備）或者查唔到任何交易（清洗等值要
    /// app 全表掃）照舊排隊，唔受影響。
    static func shouldAbortStaleAction(
        storeOpened: Bool, matchCount: Int,
        hasPendingMatch: Bool
    ) -> Bool {
        storeOpened && matchCount > 0 && !hasPendingMatch
    }

    /// Round83 fuzz5：hideBalances 型別變體 fail-closed。
    /// 以前 bool(forKey:)：損壞 defaults 寫字串 "true"／
    /// 數字嗰陣行為跟橋接估，估錯就喺鎖屏 widget 露
    /// 金額。而家認得嘅寫法照認（Bool／NSNumber／
    /// "true"／"false"／是／否），有值但認唔到當
    /// 隱藏（寧願遮唔好露）；冇 key 先係 false。
    static func snapshotBool(
        _ defaults: UserDefaults, key: String
    ) -> Bool {
        guard let raw = defaults.object(forKey: key) else {
            return false
        }
        if let number = raw as? NSNumber {
            return !number.doubleValue.isFinite
                || number.doubleValue != 0
        }
        if let string = raw as? String {
            let text = cleanedFingerprint(string)
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
                .lowercased()
            // Round239：bool 字串寫法同備份
            // BackupFlexibleBool 一把尺
            // （off／n／0.0／✗／冇／無／
            // 停用／關）——以前 hide 寫
            // 「off」跌 fail-closed 遮金額，
            // 關咗隱藏都仲遮；認唔到照舊
            // fail-closed 唔露金額。
            if ["false", "no", "off", "n", "0",
                "0.0", "否", "✗", "✘", "冇", "無",
                "停用", "關", "关", "disabled", "disable", "inactive", "deactivate", "deactivated", "f", "×", "關閉", "关闭", "唔係", "假", "關著", "关着", "閂", "熄", "閂咗", "關住", "关住"].contains(text) { // Round247 // P0: empty string removed, unknown/empty hide fails closed
                return false
            }
            return true
        }
        return true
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
                // Round231：annotation／object replacement
                // （U+FFF9–FFFC，通知 Round223 已剝）唔算
                // 實質內容——淨呢啲字元嘅商戶以前出睇唔到
                // 嘅名，唔行「未知商戶」fallback。
                && !(0xFFF9...0xFFFC).contains(scalar.value)
                // Round235：同通知 sanitizedDisplayName
                // 一把尺——ALM／CGJ／蒙古文 FVS／
                // 分隔符／廢棄格式／Hangul／braille／
                // Khmer filler 以前算實質內容又唔剝，
                // 淨 filler 商戶出睇唔到嘅名唔行
                // fallback，夾喺名入面原樣帶住。
                && scalar.value != 0x061C
                && scalar.value != 0x034F
                && !(0x180B...0x180D).contains(scalar.value)
                && scalar.value != 0x180E
                && scalar.value != 0x180F
                && !(0x206A...0x206F).contains(scalar.value)
                && scalar.value != 0x115F
                && scalar.value != 0x1160
                && scalar.value != 0x3164
                && scalar.value != 0xFFA0
                && scalar.value != 0x2800
                && scalar.value != 0x17B4
                && scalar.value != 0x17B5
                // Round243：tag／變體補充
                // （E0000–E007F／E0100–
                // E01EF，貨幣清洗 Round239
                // 一早剝）唔算實質內容——淨
                // tag 商戶以前出睇唔到嘅名
                // 唔行 fallback。
                && !(0xE0000...0xE007F)
                    .contains(scalar.value)
                && !(0xE0100...0xE01EF)
                    .contains(scalar.value)
                // Round251：specials／keycap／format
                // controls／C1 同 app identity 表對齊
                && !(0xFFF0...0xFFF8).contains(scalar.value)
                && scalar.value != 0x20E3
                && !(0x1BCA0...0x1BCA3).contains(scalar.value)
                && !(0x1D173...0x1D17A).contains(scalar.value)
                && !(0x13430...0x1343F).contains(scalar.value)
                && !(0x80...0x9F).contains(scalar.value)
                && !(0xFDD0...0xFDEF).contains(scalar.value) // Round255 noncharacters
                && (scalar.value & 0xFFFE) != 0xFFFE
                // Round259：其餘 Cf 格式字元同身份表對齊
                && !(0x0600...0x0605).contains(scalar.value)
                && scalar.value != 0x06DD
                && scalar.value != 0x070F
                && !(0x0890...0x0891).contains(scalar.value)
                && scalar.value != 0x08E2
                && scalar.value != 0x110BD
                && scalar.value != 0x110CD
        }
        guard substantive else { return "" }
        // Round83 fuzz5：雙向控制（U+202E 等）以前原樣
        // 出喺 widget 商戶名，可以倒轉顯示文字偽造金額；
        // 換行／tab 摺做一個空格；超長名（損壞快照幾千
        // 字）封頂 60，唔好塞爆 accessibility label 同
        // 重新 encode 嘅快照。ZWJ／變體選擇符保留。
        let stripped = String(String.UnicodeScalarView(
            raw.unicodeScalars.filter {
                !(0x202A...0x202E).contains($0.value)
                    && !(0x2066...0x2069).contains($0.value)
                    && $0.value != 0x200E && $0.value != 0x200F
                    && $0.value != 0x061C
                    // Round231：夾喺名入面嘅 annotation
                    // 一併剝走（見上）。
                    && !(0xFFF9...0xFFFC).contains($0.value)
                    // Round235：夾喺名入面嘅 CGJ／
                    // 蒙古文／廢棄格式／filler 一併
                    // 剝走（見上）；ZWJ／變體選擇符
                    // 照舊保留。
                    && $0.value != 0x034F
                    && !(0x180B...0x180D).contains($0.value)
                    && $0.value != 0x180E
                    && $0.value != 0x180F
                    && !(0x206A...0x206F).contains($0.value)
                    && $0.value != 0x115F
                    && $0.value != 0x1160
                    && $0.value != 0x3164
                    && $0.value != 0xFFA0
                    && $0.value != 0x2800
                    && $0.value != 0x17B4
                    && $0.value != 0x17B5
                    // Round243：夾喺名入面
                    // 嘅 tag／變體補充一併
                    // 剝走（見上）。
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
            }))
        let collapsed = stripped
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return String(collapsed.prefix(60))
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
                // Round235：ALM／CGJ／蒙古文分隔符／
                // annotation 以前唔剝——fingerprint
                // 夾呢啲字元同 store 原值 exact 對
                // 唔上，樂觀移除咗但帳入唔到；
                // snapshotBool 共用呢度清洗，
                // 「false\u{061C}」以前對唔上 false
                // 表跌 fail-closed 遮金額，同
                // WatchWidget Round231 唔一致。
                && $0.value != 0x061C
                && $0.value != 0x034F
                && $0.value != 0x180E
                && !(0xFFF9...0xFFFC).contains($0.value)
                // Round243：蒙古文 FVS／廢棄
                // 格式／filler／tag／變體
                // 補充以前唔剝——fingerprint
                // 夾呢啲字元同 store exact
                // 對唔上樂觀移除咗但帳入唔
                // 到；snapshotBool 共用清洗，
                // 「false+tag」以前跌
                // fail-closed 遮金額，同貨幣
                // 清洗 Round239 唔一致。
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
            "medical": "醫療",
            // Overnight round115 fuzz2：home／misc 以前
            // 映射做「家居／雜項」，同 app rawValue
            // 「家居水電／雜費」係兩個身份——donut 出
            // 兩行同一分類，樂觀確認加唔落嗰行。
            "home & utilities": "家居水電",
            "home": "家居水電", "家居": "家居水電",
            "utilities": "家居水電",
            "education": "教育",
            "miscellaneous": "雜費", "misc": "雜費",
            "雜項": "雜費",
            // 同 app 分類身份 round115 同義詞一把尺。
            "超級市場": "超市", "便利商店": "便利店",
            "醫藥": "醫療", "學費": "教育",
            "化妝": "美容", "月費": "訂閱",
            "飲食": "餐飲", "服裝": "服飾",
            "transportation": "交通",
            "groceries": "超市", "clothes": "服飾",
            "clothing": "服飾", "subscriptions": "訂閱",
            "subscription": "訂閱", "social": "社交",
            "beauty": "美容", "other": "其他",
            // Overnight round119 fuzz3：同 app 分類身份
            // round119 同義詞一把尺，唔好 donut 拆行。
            "水電費": "家居水電", "煤氣費": "家居水電",
            "管理費": "家居水電", "交通出行": "交通",
            "出行": "交通", "娛樂休閒": "娛樂",
            "休閒娛樂": "娛樂", "醫療健康": "醫療",
            "日用品": "超市", "雜貨": "超市",
            "食物": "餐飲", "購物消費": "購物",
            "教育培訓": "教育", "培訓": "教育",
            "美容美髮": "美容", "社交聚會": "社交",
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
        _ items: [PendingItem], limit: Int = Int.max
    ) -> [PendingItem] {
        // Round71 fuzz4：同一身份（清洗後 fingerprint＋
        // 日期秒）重複行只留第一行——損壞快照重複寫入
        // 以前出兩行，確認完一行另一行仲喺度，撳第二次
        // 排隊重複確認／待確認數扣兩次。
        // Round143 fuzz：limit 早停——損壞快照 2MB 可以
        // 塞幾萬行細項目，以前全部清洗（逐行 folding）
        // 完先 prefix(100)，extension 記憶體／時間俾
        // 損壞數據拖死。夠 limit 行即停。
        var seen: Set<String> = []
        var result: [PendingItem] = []
        for item in items {
            if result.count >= limit { break }
            let fingerprint = cleanedFingerprint(item.fingerprint)
            // Round83 fuzz5：超長 fingerprint（損壞快照）
            // 唔出——intent 參數／排隊 JSON 會俾佢塞爆，
            // 真 fingerprint（hash／UUID）遠短過 512。
            guard isValidItemDate(item.date),
                  !fingerprint.isEmpty, fingerprint.count <= 512,
                  // Round126：身份包 occurrence，同指紋同秒
                  // 兩筆真待確認兩行都留；舊快照冇編號
                  // （nil→0）重複行照舊只留第一行。
                  seen.insert(fingerprint + "|"
                      + String(Int(item.date.rounded())) + "|"
                      + String(max(0, item.occurrence ?? 0))).inserted
            else { continue }
            var cleaned = item
            cleaned.fingerprint = fingerprint
            cleaned.rawFingerprint = item.fingerprint
            cleaned.merchant = sanitizedName(item.merchant)
            // Round140：負額支出係退款（CSV／還原），符號
            // 要保留——以前夾 0，widget 顯示 0、確認樂觀
            // 更新唔扣總額，同 app 統計有號總額對唔上。
            cleaned.minor = item.minor
            cleaned.direction = normalizedDirection(item.direction)
            cleaned.category = sanitizedName(item.category)
            cleaned.categoryEn = sanitizedName(item.categoryEn)
            if cleaned.category.isEmpty { cleaned.category = "其他" }
            if cleaned.categoryEn.isEmpty {
                cleaned.categoryEn = cleaned.category
            }
            result.append(cleaned)
        }
        return result
    }

    static func sanitizedRecent(
        _ items: [RecentItem]
    ) -> [RecentItem] {
        items.compactMap { item in
            guard isValidItemDate(item.date) else { return nil }
            var cleaned = item
            cleaned.merchant = sanitizedName(item.merchant)
            // Round140：最近退款保留負號（見 sanitizedPending）。
            cleaned.minor = item.minor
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
            // Round140：今日／本週／本月係有號總額——退款
            // 多過支出嗰日 app 統計係負數，以前 widget
            // 夾 0，兩邊對唔上。預算／待確認數先夾非負。
            if snapDate.map({ cal.isDateInToday($0) }) == true {
                today = snapshotInt(
                    d, key: "widgetTodayExpenseMinor")
            }
            if let snap = snapDate,
               isSameMondayWeek(snap, Date(), calendar: cal) {
                week = snapshotInt(
                    d, key: "widgetWeekExpenseMinor")
            }
            if snapDate.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
                month = snapshotInt(
                    d, key: "widgetMonthExpenseMinor")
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
            pendingItems = sanitizedPending(decodeList(
                PendingItem.self,
                key: "widgetPendingItemsJSON"), limit: 100)
            recentItems = Array(
                sanitizedRecent(decodeList(
                    RecentItem.self,
                    key: "widgetRecentItemsJSON"))
                    .sorted { $0.date > $1.date }
                    .prefix(3))
            categories = normalizedCategories(categories)
            let stored = CurrencyMinorUnits.normalizedCode(
                d.string(forKey: "widgetDisplayCurrency") ?? "HKD")
            currency = CurrencyMinorUnits.isSupported(stored)
                ? stored : "HKD"
            // Round83 fuzz5：型別變體 fail-closed（見
            // snapshotBool），唔好鎖屏露金額。
            hide = snapshotBool(d, key: "widgetHideBalances")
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
        // Round140：退款確認要扣總額，唔夾 0（見上）。
        item.minor = rawItem.minor
        var items = decodeList(PendingItem.self, key: "widgetPendingItemsJSON")
        // Round24：移除撳嗰一筆（fingerprint＋日期），唔係第一筆
        // 同 fingerprint 嗰筆——日期唔同總額歸屬（今日／本週）會錯。
        // Round83 fuzz5：用清洗後 fingerprint＋最近日期
        // 匹配。以前 exact 對原始清單：快照 fingerprint
        // 夾零寬嗰陣 entry 嗰筆係清洗版、清單係原始版，
        // 永遠對唔上，round71 嘅清洗修復喺呢步斷咗——
        // 撳確認完全冇反應。同 fingerprint 日期差 <1 秒
        // 兩筆以前拎第一筆，而家拎最近嗰筆。
        guard let removeIndex = pendingMatchIndex(
            items: items, fingerprint: item.fingerprint,
            date: item.date, occurrence: item.occurrence) else {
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

    static func queue(action: String, fingerprint: String, date: Double,
                      occurrence: Int? = nil) {
        // Round83 fuzz5：冇身份／超長 fingerprint 唔排隊，
        // app 嗰邊對唔上只會靜靜丟棄，唔好塞 queue。
        let cleaned = cleanedFingerprint(fingerprint)
        guard !cleaned.isEmpty, cleaned.count <= 512 else {
            return
        }
        // Round55 fuzz3：逐筆容錯＋封頂（同 app 套用上限
        // 1000 一致，保留最新嗰批，唔好新動作俾損壞
        // 舊 queue 擠走）。
        var actions = decodeList(QueuedAction.self,
                                 key: "widgetQueuedActionsJSON")
        actions.append(QueuedAction(
            action: action,
            fingerprint: cleaned,
            date: date,
            occurrence: occurrence))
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
    /// Round171：收據抽樣身份，同 app
    /// NotificationHelper.receiptIdentityComponent
    /// 同一把尺（byte 數＋頭／中／尾抽樣 FNV hash），
    /// occurrence 定序兩邊先揀同一筆。widget target
    /// 唔可以共用 app 檔案，呢度係同步 copy。
    /// Round175：同 app 一齊改四分位五窗，唔好兩邊
    /// 定序揀唔同筆。
    static func receiptIdentityComponent(
        _ data: Data?
    ) -> String {
        guard let data, !data.isEmpty else {
            return String(data?.count ?? -1)
        }
        var sample = data.prefix(4096) + data.suffix(4096)
        if data.count > 8192 {
            // Round175：四分位五窗，同 app 同一把尺。
            let span = data.count - 4096
            sample = Data()
            for numerator in 0...4 {
                let start = span * numerator / 4
                sample += data.dropFirst(start).prefix(4096)
            }
        }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in sample.map({
            String(format: "%02x", $0)
        }).joined().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(data.count) + "-"
            + String(hash, radix: 16)
    }

    /// 直接寫共用 store 確認／忽略；掂唔到 store 就排隊等 app 套用。
    static func perform(action: String, fingerprint rawFingerprint: String, date: Double,
                        occurrence: Int? = nil) {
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
        // Round83 fuzz5：最近日期匹配（見
        // pendingMatchIndex），唔好同 fingerprint
        // 日期接近兩筆撳第二筆處理第一筆。
        guard let itemIndex = SnapshotStore.pendingMatchIndex(
            items: entry.pendingItems,
            fingerprint: fingerprint, date: date,
            occurrence: occurrence)
        else { return }
        let item = entry.pendingItems[itemIndex]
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
            // Round83 fuzz5：清洗版＋原始版 fingerprint
            // 都試（store 嗰筆可能真係帶住空白／零寬，
            // figures 原樣寫入）；status 用 canonical
            // 子集（「待確認／Pending」變體以前對唔上，
            // needsReview 預檢俾繞過）；同 fingerprint
            // 多筆揀日期最近，距離打和分唔開就成個
            // 動作唔做，唔好樂觀更新完先發現入錯筆。
            var fingerprintCandidates = [fingerprint]
            if let raw = item.rawFingerprint, raw != fingerprint {
                fingerprintCandidates.append(raw)
            }
            var seenObjects: Set<ObjectIdentifier> = []
            var matches: [LedgerTransaction] = []
            for candidate in fingerprintCandidates {
                let descriptor = FetchDescriptor<LedgerTransaction>(
                    predicate: #Predicate {
                        $0.fingerprint == candidate
                    })
                for tx in (try? context.fetch(descriptor)) ?? []
                where seenObjects.insert(
                    ObjectIdentifier(tx)).inserted {
                    matches.append(tx)
                }
            }
            // Round140：快照身份係清洗後 fingerprint——
            // 孖生筆一筆帶空白／零寬、一筆冇，exact fetch
            // 只拎到其中一邊，occurrence 編號同快照池
            // （figures 清洗身份分組）對唔上，揀錯筆或者
            // 出界成個動作丟棄。真係有孖生跡象（occurrence
            // >0 或者 exact 同秒多過一筆）先全表掃清洗等值
            // 補齊個池；單筆 occurrence 0 唔使掃（清洗孖生
            // 排前面嘅話快照編號唔會係 0）。
            // Round159：occurrence 0 都要掃——快照指紋超長
            // 嗰陣 figures 寫清洗版（rawFingerprint 對唔返
            // store 變體原文），變體孖生筆排 0、乾淨嗰筆
            // 排 1，用戶處理變體嗰筆 exact 淨拎到乾淨嗰筆，
            // 舊條件唔掃就直接寫錯筆入 store（app queue
            // 同一修復）。帶 occurrence 就補齊成個池。
            let exactSameSecondCount = matches.filter {
                $0.createdAt.timeIntervalSince1970.rounded()
                    == item.date.rounded()
            }.count
            if item.occurrence != nil
                || exactSameSecondCount > 1 {
                let all = (try? context.fetch(
                    FetchDescriptor<LedgerTransaction>())) ?? []
                for tx in all where
                    SnapshotStore.cleanedFingerprint(
                        tx.fingerprint) == fingerprint
                    && tx.createdAt.timeIntervalSince1970
                        .rounded() == item.date.rounded()
                    && seenObjects.insert(
                        ObjectIdentifier(tx)).inserted {
                    matches.append(tx)
                }
            }
            let pendingMatches = matches.filter {
                SnapshotStore.isPendingStatusRaw($0.statusRaw)
                    && !$0.isTrashed
                    && abs($0.createdAt.timeIntervalSince1970
                           - item.date) <= 1
            }
            if let occurrence = item.occurrence {
                // Round126：同秒候選定序揀第 N 筆（同 app
                // queuedWidgetMatch 一把尺），唔再 ambiguous
                // 成個動作唔做、第二筆永遠確認唔到。
                // Round129：候選池包已確認／垃圾桶先編號
                // （同快照編號同一池）；以前淨池待確認，
                // 孖生筆俾 app 確認／忽略咗之後編號移位，
                // 撳第 1 筆出界成個動作丟棄。揀中非待確認
                // 就 matchedTx 留空，shouldAbortStaleAction
                // 會停成個動作（唔樂觀更新、唔排隊估下一筆）。
                let sameSecond = matches.filter {
                    abs($0.createdAt.timeIntervalSince1970
                        - item.date) <= 1
                        && $0.createdAt.timeIntervalSince1970.rounded()
                            == item.date.rounded()
                }.sorted {
                    if $0.createdAt != $1.createdAt {
                        return $0.createdAt < $1.createdAt
                    }
                    if $0.merchant != $1.merchant {
                        return $0.merchant < $1.merchant
                    }
                    if $0.amountMinor != $1.amountMinor {
                        return $0.amountMinor < $1.amountMinor
                    }
                    if $0.accountName != $1.accountName {
                        return $0.accountName < $1.accountName
                    }
                    if $0.categoryRaw != $1.categoryRaw {
                        return $0.categoryRaw < $1.categoryRaw
                    }
                    if $0.directionRaw != $1.directionRaw {
                        return $0.directionRaw < $1.directionRaw
                    }
                    if $0.note != $1.note {
                        return $0.note < $1.note
                    }
                    // Round140：定序 tie-breaker 擴到狀態／
                    // 請核對／垃圾桶等欄（同 app
                    // occurrenceOrder 一把尺）。以前淨差
                    // needsReview 嘅孖生筆定序跟 fetch 次序，
                    // 快照同 widget 可以揀唔同筆——要核對
                    // 嗰筆俾 widget 確認咗，或者唔使核對
                    // 嗰筆俾擋住。
                    if $0.statusRaw != $1.statusRaw {
                        return $0.statusRaw < $1.statusRaw
                    }
                    if $0.needsReview != $1.needsReview {
                        return !$0.needsReview
                    }
                    if $0.isTrashed != $1.isTrashed {
                        return !$0.isTrashed
                    }
                    if $0.ledgerName != $1.ledgerName {
                        return $0.ledgerName < $1.ledgerName
                    }
                    if $0.currencyCode != $1.currencyCode {
                        return $0.currencyCode < $1.currencyCode
                    }
                    if $0.hkdMinor != $1.hkdMinor {
                        return $0.hkdMinor < $1.hkdMinor
                    }
                    if $0.customCategoryName
                        != $1.customCategoryName {
                        return $0.customCategoryName
                            < $1.customCategoryName
                    }
                    if $0.destinationAccount
                        != $1.destinationAccount {
                        return $0.destinationAccount
                            < $1.destinationAccount
                    }
                    if $0.sourceRaw != $1.sourceRaw {
                        return $0.sourceRaw < $1.sourceRaw
                    }
                    if $0.cashbackMinor != $1.cashbackMinor {
                        return $0.cashbackMinor < $1.cashbackMinor
                    }
                    if $0.splitInfo != $1.splitInfo {
                        return $0.splitInfo < $1.splitInfo
                    }
                    if $0.tags != $1.tags {
                        return $0.tags < $1.tags
                    }
                    // Round171：同 app occurrenceOrder
                    // 一把尺——可選欄 nil 同空字串分開定序。
                    if ($0.cardLast4 == nil)
                        != ($1.cardLast4 == nil) {
                        return $0.cardLast4 == nil
                    }
                    if ($0.cardLast4 ?? "") != ($1.cardLast4 ?? "") {
                        return ($0.cardLast4 ?? "")
                            < ($1.cardLast4 ?? "")
                    }
                    if ($0.sender == nil)
                        != ($1.sender == nil) {
                        return $0.sender == nil
                    }
                    if ($0.sender ?? "") != ($1.sender ?? "") {
                        return ($0.sender ?? "")
                            < ($1.sender ?? "")
                    }
                    // Round163：同 app occurrenceOrder
                    // 一把尺——淨差 AI 建議／原文／收據相
                    // 嘅孖生筆定序唔跟 fetch 次序。
                    if $0.aiSuggestedCategoryRaw
                        != $1.aiSuggestedCategoryRaw {
                        return $0.aiSuggestedCategoryRaw
                            < $1.aiSuggestedCategoryRaw
                    }
                    if ($0.rawMessage == nil)
                        != ($1.rawMessage == nil) {
                        return $0.rawMessage == nil
                    }
                    if ($0.rawMessage ?? "")
                        != ($1.rawMessage ?? "") {
                        return ($0.rawMessage ?? "")
                            < ($1.rawMessage ?? "")
                    }
                    // Round167：同 app occurrenceOrder
                    // 一把尺——變體指紋／trashedAt 孖生筆
                    // 定序唔跟 fetch 次序。
                    if $0.fingerprint != $1.fingerprint {
                        return $0.fingerprint < $1.fingerprint
                    }
                    let firstTrashed = $0.trashedAt?
                        .timeIntervalSince1970 ?? -1
                    let secondTrashed = $1.trashedAt?
                        .timeIntervalSince1970 ?? -1
                    if firstTrashed != secondTrashed {
                        return firstTrashed < secondTrashed
                    }
                    // Round171：同 app occurrenceOrder
                    // 一把尺——收據 byte 數相同再比抽樣
                    // 身份，同大小唔同相定序唔跟 fetch。
                    let firstReceiptCount =
                        $0.receiptPhotoData?.count ?? -1
                    let secondReceiptCount =
                        $1.receiptPhotoData?.count ?? -1
                    if firstReceiptCount != secondReceiptCount {
                        return firstReceiptCount
                            < secondReceiptCount
                    }
                    return WidgetActionPerformer
                        .receiptIdentityComponent(
                            $0.receiptPhotoData)
                        < WidgetActionPerformer
                            .receiptIdentityComponent(
                                $1.receiptPhotoData)
                }
                if occurrence >= 0,
                   occurrence < sameSecond.count {
                    let selected = sameSecond[occurrence]
                    if SnapshotStore.isPendingStatusRaw(
                        selected.statusRaw), !selected.isTrashed {
                        matchedTx = selected
                    }
                }
            } else if let nearest = pendingMatches.min(by: {
                abs($0.createdAt.timeIntervalSince1970 - item.date)
                    < abs($1.createdAt.timeIntervalSince1970
                          - item.date)
            }) {
                let nearestDiff = abs(
                    nearest.createdAt.timeIntervalSince1970
                        - item.date)
                let ambiguous = pendingMatches.contains {
                    $0 !== nearest
                        && abs($0.createdAt.timeIntervalSince1970
                               - item.date) == nearestDiff
                }
                if ambiguous { return }
                matchedTx = nearest
            }
            if action == "confirm", let tx = matchedTx, tx.needsReview {
                return
            }
            // Round95 fuzz6：見 shouldAbortStaleAction。
            if SnapshotStore.shouldAbortStaleAction(
                storeOpened: true, matchCount: matches.count,
                hasPendingMatch: matchedTx != nil) {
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
            SnapshotStore.queue(action: action, fingerprint: fingerprint, date: item.date,
                                occurrence: item.occurrence)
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
    @Parameter(title: "Occurrence") var occurrence: Int
    init() { fingerprint = ""; date = 0; occurrence = -1 }
    init(fingerprint: String, date: Double, occurrence: Int = -1) {
        self.fingerprint = fingerprint
        self.date = date
        self.occurrence = occurrence
    }
    func perform() async throws -> some IntentResult {
        WidgetActionPerformer.perform(action: "confirm", fingerprint: fingerprint, date: date,
                                      occurrence: occurrence >= 0 ? occurrence : nil)
        return .result()
    }
}

struct WidgetIgnoreIntent: AppIntent {
    static var title: LocalizedStringResource = "Ignore Pending Transaction"
    static var isDiscoverable: Bool = false
    @Parameter(title: "Fingerprint") var fingerprint: String
    @Parameter(title: "Date") var date: Double
    @Parameter(title: "Occurrence") var occurrence: Int
    init() { fingerprint = ""; date = 0; occurrence = -1 }
    init(fingerprint: String, date: Double, occurrence: Int = -1) {
        self.fingerprint = fingerprint
        self.date = date
        self.occurrence = occurrence
    }
    func perform() async throws -> some IntentResult {
        WidgetActionPerformer.perform(action: "ignore", fingerprint: fingerprint, date: date,
                                      occurrence: occurrence >= 0 ? occurrence : nil)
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
                           hideBalances: SnapshotStore.defaults.map {
                               SnapshotStore.snapshotBool(
                                   $0, key: "widgetHideBalances")
                           } ?? false,
                           isEnglish: SnapshotStore.isEnglishValue(
                               SnapshotStore.defaults?.string(
                                   forKey: "widgetLanguage")),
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
        // Round83 fuzz5：M／B 級＋四捨五入升級（見
        // compactMajorText），唔再出「1000.0k」。
        if let compact = compactMajorText(
            major: major, symbol: symbol) {
            return compact
        }
        return money(minor, decimals: false)
    }

    // P0 privacy (2026-12-16): hideBalances 時商戶名同金額
    // 一齊遮，pending／recent 顯示同 accessibility label
    // 都唔可以露商戶（以前金額遮咗、商戶照出）。
    private func displayMerchant(_ raw: String) -> String {
        if entry.hideBalances { return "****" }
        return raw.isEmpty ? t("未知商戶", "Unknown") : raw
    }

    @ViewBuilder private var badge: some View {
        if entry.pendingCount > 0 {
            Text(t("待確認 \(entry.pendingCount)", "Pending \(entry.pendingCount)"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(WT.orange.opacity(0.16), in: Capsule())
                .overlay(Capsule().stroke(WT.orange.opacity(0.35), lineWidth: 1))
                .lineLimit(1).minimumScaleFactor(0.7)
                .layoutPriority(1)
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
                    Text(displayMerchant(item.merchant))
                        .font(.system(size: 15, weight: .bold)).lineLimit(1)
                        .truncationMode(.tail)
                    // 確認金額要精確到仙，唔好四捨五入做整數俾用家確認；
                    // 方向＋收入正號一齊出，唔好同支出撈亂。
                    Text(pendingDirectionLabel(item) + " "
                         + pendingSignedMoney(item))
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .layoutPriority(2)
                    Spacer(minLength: 0)
                    Text(t("第 \(entry.currentPendingPosition) / \(entry.pendingItems.count) 筆",
                           "Item \(entry.currentPendingPosition) / \(entry.pendingItems.count)"))
                        .font(.system(size: 11, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .layoutPriority(1)
                        .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                }
                .foregroundStyle(WT.cream)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(WT.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(WT.orange.opacity(0.3), lineWidth: 1))
                .privacySensitive()
                .accessibilityElement(children: .combine)
                .accessibilityLabel(t("待確認：\(displayMerchant(item.merchant)) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))，第 \(entry.currentPendingPosition) / \(entry.pendingItems.count) 筆",
                                      "Pending: \(displayMerchant(item.merchant)) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item)), item \(entry.currentPendingPosition) of \(entry.pendingItems.count)"))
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
                        Button(intent: WidgetConfirmIntent(fingerprint: item.fingerprint, date: item.date, occurrence: item.occurrence ?? -1)) {
                            Text(t("✓ 確認", "✓ Confirm"))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color(red: 52.0/255, green: 199.0/255, blue: 89.0/255))
                                .frame(maxWidth: .infinity).frame(height: 36)
                                .contentShape(Rectangle())
                                .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 11))
                                .overlay(RoundedRectangle(cornerRadius: 11)
                                    .stroke(WT.boxStroke, lineWidth: 1))
                        }.buttonStyle(.plain)
                            .accessibilityLabel(t("確認 \(displayMerchant(item.merchant)) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))",
                                                  "Confirm \(displayMerchant(item.merchant)) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))"))
                    }
                    Button(intent: WidgetIgnoreIntent(fingerprint: item.fingerprint, date: item.date, occurrence: item.occurrence ?? -1)) {
                        Text(t("× 忽略", "× Ignore"))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(WT.cream)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .contentShape(Rectangle())
                            .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11)
                                .stroke(WT.boxStroke, lineWidth: 1))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(t("忽略 \(displayMerchant(item.merchant)) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))",
                                              "Ignore \(displayMerchant(item.merchant)) \(pendingDirectionLabel(item)) \(pendingSignedMoney(item))"))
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
        // Round83 fuzz5：donut 段界 Double 累計（見
        // categoryDonutFractions），唔好飽和 Int 令
        // 第一段食晒成圈同 % 打架。
        let donutFractions = categoryDonutFractions(
            minors: entry.categories.map { $0.minor })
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
                        Circle()
                            .trim(from: CGFloat(donutFractions[index].start),
                                  to: CGFloat(donutFractions[index].end))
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
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                            Text(moneyShort(cat.minor))
                                .font(.system(size: 11.5, weight: .bold)).foregroundStyle(WT.cream)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .layoutPriority(1)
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
                            Text(displayMerchant(item.merchant))
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(WT.cream).lineLimit(1)
                                .truncationMode(.tail)
                            Text(recentSubtitle(item))
                                .font(.system(size: 9.5)).foregroundStyle(WT.muted).lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                        Text((item.direction == "income" ? "+" : "") + moneyShort(item.minor))
                            .font(.system(size: 12.5, weight: .bold)).foregroundStyle(WT.cream)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .layoutPriority(1)
                    }.padding(.vertical, 3)
                    .privacySensitive()
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(displayMerchant(item.merchant))，\(recentSubtitle(item))，\((item.direction == "income" ? "+" : "") + moneyShort(item.minor))")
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
