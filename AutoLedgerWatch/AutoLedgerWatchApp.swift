import SwiftUI
import WatchConnectivity
#if canImport(WidgetKit)
import WidgetKit
#endif

// Overnight round2：貨幣小數位 minimal copy（watch target
// 唔可以共用 app 嘅 Models.swift）。定義以 app 嘅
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

/// Round31：Watch 快速記帳金額解析（整數精確換算）。
/// 以前 Double(amountText) 再四捨五入：JPY 入 100.5 靜靜
/// 變 101、HKD 入 1.005 變 1.01（多咗一仙）、"5e3" 當
/// 5000、"1,2,3" 剝逗號變 123——用家照畫面金額入，入帳
/// 係另一個數。而家：小數位唔可以多過貨幣小數位、唔收
/// 科學記數／正負號、逗號要係正確千分位分組、唔經 Double。
enum WatchAmountParser {
    static func minorUnits(text: String, currencyCode: String) -> Int? {
        // Round55 fuzz3：全形數字／小數點／逗號（中文輸入
        // 法／手寫辨識好易出「１２３．５」）以前一律拒，
        // 用家照畫面入啱都入唔到；零寬字元夾雜一樣。
        // 先剝不可見＋全形摺疊，之後驗證規則不變。
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}",
            "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}",
            "\u{202D}", "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}",
            "\u{00AD}"
        ]
        // Round83 fuzz5：地區數字（阿拉伯／波斯／天城／
        // 孟加拉／泰文，聽寫／貼上收據常見，同 round79
        // CSV 同一把尺）、阿拉伯小數／千分分隔符、句號
        // 小數點、彎撇號千分位以前一律拒，照畫面入啱
        // 都入唔到。先逐字映射做 ASCII，驗證規則不變。
        var mapped = ""
        for scalar in text.unicodeScalars
        where !invisible.contains(scalar) {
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
            case 0x066B, 0x3002:
                mapped.append(".")
            case 0x066C:
                mapped.append(",")
            case 0x2019, 0x2032:
                mapped.append("'")
            // Round251：其餘不可見格式字元（ALM／
            // CGJ／蒙古文／filler／tag／specials／
            // keycap／format controls／C1，同 app
            // identity 表對齊）以前夾喺金額入面
            // 一律拒，照畫面入啱都入唔到。
            case 0x061C, 0x034F, 0x115F, 0x1160,
                 0x17B4, 0x17B5, 0x180E, 0x180F,
                 0x20E3, 0x2800, 0x3164, 0xFFA0,
                 0x80...0x9F, 0x180B...0x180D,
                 0x2060...0x206F, 0xFE00...0xFE0F,
                 0xFFF0...0xFFFC,
                 0x1BCA0...0x1BCA3,
                 0x1D173...0x1D17A,
                 0x13430...0x1343F,
                 0xE0000...0xE007F,
                 0xE0100...0xE01EF,
                 // Round255：noncharacters 同身份表對齊。
                 0xFDD0...0xFDEF,
                 // Round259：其餘 Cf 格式字元。
                 0x0600...0x0605, 0x06DD, 0x070F,
                 0x0890...0x0891, 0x08E2,
                 0x110BD, 0x110CD:
                break
            case let v where (v & 0xFFFE) == 0xFFFE:
                break
            default:
                mapped.unicodeScalars.append(scalar)
            }
        }
        let folded = mapped
            .folding(options: [.widthInsensitive], locale: nil)
        var trimmed = folded.trimmingCharacters(in: .whitespacesAndNewlines)
        // Round83 fuzz5：正號＋貨幣標記（同 app 金額欄
        // round63 一把尺）。以前「+68／HK$68／68 HKD」
        // 一律拒；標記同欄位幣別相符先剝走，唔相符
        // （US$68 入 HKD 欄）照舊拒，唔靜靜當港幣。
        if trimmed.hasPrefix("+") {
            trimmed = String(trimmed.dropFirst())
                .trimmingCharacters(in: .whitespaces)
        }
        let targetCurrency = CurrencyMinorUnits
            .normalizedCode(currencyCode)
        let markerCurrencies: [(String, Set<String>)] = [
            ("HK$", ["HKD"]), ("US$", ["USD"]),
            ("NT$", ["TWD"]), ("CA$", ["CAD"]),
            ("NZ$", ["NZD"]), ("AU$", ["AUD"]),
            ("S$", ["SGD"]), ("A$", ["AUD"]),
            ("C$", ["CAD"]), ("CN\u{00A5}", ["CNY"]),
            ("JP\u{00A5}", ["JPY"]), ("RMB", ["CNY"]),
            ("\u{6E2F}\u{5E63}", ["HKD"]),
            ("\u{6E2F}\u{5143}", ["HKD"]),
            ("\u{7F8E}\u{5143}", ["USD"]),
            ("\u{4EBA}\u{6C11}\u{5E63}", ["CNY"]),
            ("\u{65E5}\u{5713}", ["JPY"]),
            ("\u{65E5}\u{5143}", ["JPY"]),
            ("\u{97D3}\u{5143}", ["KRW"]),
            ("\u{6CF0}\u{92D6}", ["THB"]),
            ("\u{6B50}\u{5143}", ["EUR"]),
            ("\u{82F1}\u{938A}", ["GBP"]),
            ("\u{65B0}\u{53F0}\u{5E63}", ["TWD"]),
            ("\u{53F0}\u{5E63}", ["TWD"]),
            ("\u{6FB3}\u{9580}\u{5E63}", ["MOP"]),
            ("\u{6FB3}\u{5143}", ["AUD"]),
            ("\u{52A0}\u{5143}", ["CAD"]),
            ("$", ["HKD", "USD", "SGD", "AUD", "CAD",
                   "TWD", "NZD", "MOP"]),
            ("\u{00A5}", ["JPY", "CNY"]),
            ("\u{20AC}", ["EUR"]), ("\u{00A3}", ["GBP"]),
            ("\u{20A9}", ["KRW"]), ("\u{0E3F}", ["THB"])
        ]
        var markerChecked = false
        for (marker, currencies) in markerCurrencies {
            let upper = trimmed.uppercased()
            let isPrefix = upper.hasPrefix(marker)
            let isSuffix = upper.hasSuffix(marker)
            guard isPrefix || isSuffix else { continue }
            var remainder = trimmed
            if isPrefix {
                remainder = String(
                    remainder.dropFirst(marker.count))
            } else {
                remainder = String(
                    remainder.dropLast(marker.count))
            }
            remainder = remainder.trimmingCharacters(
                in: .whitespaces)
            guard remainder.contains(where: {
                $0.isNumber && $0.isASCII
            }) else { continue }
            guard currencies.contains(targetCurrency)
            else { return nil }
            trimmed = remainder
            markerChecked = true
            break
        }
        if !markerChecked, targetCurrency.count == 3 {
            // 貨幣代碼本身做標記（「HKD68／68HKD」）；
            // 其他三字母代碼做標記而唔相符就拒。
            let upper = trimmed.uppercased()
            for isPrefix in [true, false] {
                let edge = isPrefix
                    ? String(upper.prefix(3))
                    : String(upper.suffix(3))
                guard edge.count == 3,
                      edge.allSatisfy({
                          $0.isLetter && $0.isASCII
                      }) else { continue }
                let remainder = (isPrefix
                    ? String(trimmed.dropFirst(3))
                    : String(trimmed.dropLast(3)))
                    .trimmingCharacters(in: .whitespaces)
                guard remainder.contains(where: {
                    $0.isNumber && $0.isASCII
                }) else { continue }
                guard edge == targetCurrency else {
                    return nil
                }
                trimmed = remainder
                break
            }
        }
        // Round83 fuzz5：歐洲寫法「1 234,50／1'234,50」
        // （空格／撇號千分位＋逗號小數，同 app 金額欄
        // 一致）以前分組驗證拒。淨係千分位分隔符存在
        // 先至將逗號當小數點；「12,50」冇千分位照舊
        // 拒（同 app 一把尺，唔估）。
        if !trimmed.contains("."),
           trimmed.filter({ $0 == "," }).count == 1,
           trimmed.contains(where: {
               $0 == " " || $0 == "'"
                   || $0 == "\u{00A0}" || $0 == "\u{2009}"
                   || $0 == "\u{202F}" || $0 == "\u{3000}"
           }) {
            trimmed = trimmed.replacingOccurrences(
                of: ",", with: ".")
        }
        // Round43 fuzz：封頂金額最多 13 位數字＋逗號＋
        // 小數點＋3 位小數，24 字元綽綽有餘；貼上超長
        // 字串唔好逐字掃晒先拒。
        guard !trimmed.isEmpty, trimmed.count <= 24 else { return nil }
        let exponent = CurrencyMinorUnits.exponent(for: currencyCode)
        let parts = trimmed.split(separator: ".",
                                  omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let integerPart = String(parts[0])
        let fractionPart = parts.count == 2 ? String(parts[1]) : ""
        if parts.count == 2 {
            // 有小數點就要有小數位、唔可以多過貨幣小數位
            // （JPY／KRW 零位：100.5 直接拒，唔四捨五入）。
            guard !fractionPart.isEmpty,
                  fractionPart.count <= exponent,
                  fractionPart.allSatisfy({ $0.isNumber && $0.isASCII })
            else { return nil }
        }
        // 整數部分：可空（.5），逗號要正確分組。
        // Round55 fuzz3：空格千分位「1 234.50」同逗號同一
        // 把尺（同 app 金額欄 round52 一致）；逗號空格混用
        // 或者分組唔啱（「12 34」）照舊拒，唔食前綴入錯數。
        // Round71 fuzz4：撇號千分位「1'234.50」（瑞士
        // 收據，同 app 金額欄 round63 一致）同 NBSP／
        // thin／narrow／全形空格千分位以前一律拒，Watch
        // 照畫面入啱都入唔到。分隔符只可以同一種，混用
        // 照舊拒（唔食前綴入錯數），分組規則不變。
        var integerDigits = integerPart
        let separators: [Character] = [
            ",", " ", "'", "\u{00A0}", "\u{2009}",
            "\u{202F}", "\u{3000}"
        ]
        let used = separators.filter {
            integerPart.contains($0)
        }
        if used.count > 1 { return nil }
        if let separator = used.first {
            let groups = integerPart.split(
                separator: separator,
                omittingEmptySubsequences: false)
            guard let first = groups.first,
                  (1...3).contains(first.count),
                  groups.dropFirst().allSatisfy({ $0.count == 3 })
            else { return nil }
            integerDigits = groups.joined()
        }
        guard integerDigits.allSatisfy({ $0.isNumber && $0.isASCII }),
              !integerDigits.isEmpty || !fractionPart.isEmpty
        else { return nil }
        // 封頂同 phone payload 上限一致，逐位累加防溢出。
        // Watch 32-bit Int 上限 2,147,483,647：cap/minor 用 Int64，
        // 最後先夾返 Int，唔好俾字面量溢出編譯失敗。
        let cap: Int64 = 9_999_999_999
        var minor: Int64 = 0
        for character in integerDigits {
            guard let digit = character.wholeNumberValue else { return nil }
            minor = minor * 10 + Int64(digit)
            if minor > cap { return nil }
        }
        for _ in 0..<exponent {
            minor *= 10
            if minor > cap { return nil }
        }
        var fractionValue: Int64 = 0
        for character in fractionPart {
            guard let digit = character.wholeNumberValue else { return nil }
            fractionValue = fractionValue * 10 + Int64(digit)
        }
        for _ in fractionPart.count..<exponent {
            fractionValue *= 10
        }
        minor += fractionValue
        guard minor > 0, minor <= cap,
              let result = Int(exactly: minor) else { return nil }
        return result
    }
}

@main
struct AutoLedgerWatchApp: App {
    var body: some Scene {
        WindowGroup {
            WatchContentView()
        }
    }
}

struct WatchContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var todayExpenseMinor = 0
    @State private var weekExpenseMinor = 0
    @State private var monthExpenseMinor = 0
    @State private var budgetMinor = 0
    @State private var pendingCount = 0
    @State private var showingQuickAdd = false
    // Round8：跟 iPhone 嘅隱藏結餘同顯示貨幣，唔再永遠顯示真金額。
    @State private var hideBalances = false
    @State private var displayCurrency = "HKD"
    // Round18：跟 app 介面語言，唔再永遠中文。
    @State private var isEnglish = false
    @State private var amountText = ""
    @State private var message = ""
    // Round18：傳送中唔俾再撳，防連撳入兩筆。
    @State private var isSending = false
    // Round18：失敗重試用返同一 ID（金額／貨幣冇改先至），
    // phone 靠 ID 防重；改咗金額就係新一筆，俾新 ID。
    @State private var lastAttemptID = ""
    @State private var lastAttemptMinor = 0
    @State private var lastAttemptCurrency = ""

    private func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }

    private var currencyCode: String {
        let code = displayCurrency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        return code.isEmpty ? "HKD" : code
    }

    private var expenseText: String { money(todayExpenseMinor) }
    private func money(_ minor: Int) -> String {
        if hideBalances { return "****" }
        // Round18：同 widget 一樣加千分位、貨幣代碼正規化
        // （以前 JPY 顯示「JPY 12800」、細階 jpy 會當兩位小數）。
        let code = currencyCode
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        // Overnight round2：小數位跟 CurrencyMinorUnits copy
        // （VND／IDR 零位、KWD／BHD／OMR 三位）。
        let digits = CurrencyMinorUnits.exponent(for: code)
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        let divisor = CurrencyMinorUnits.divisor(for: code)
        let text = formatter.string(
            from: NSNumber(value: Double(minor) / divisor)) ?? "0"
        return (code == "HKD" ? "HK$" : code + " ") + text
    }

    private var cream: Color { Color(red: 245.0/255, green: 239.0/255, blue: 232.0/255) }
    private var blue: Color { Color(red: 0, green: 153.0/255, blue: 1) }
    private var budgetFraction: Double {
        guard budgetMinor > 0 else { return 0 }
        return min(1, max(0, Double(monthExpenseMinor) / Double(budgetMinor)))
    }
    // Overnight round111 final fuzz：同 widget budgetLeftMinor
    // 一樣，負飽和本月支出普通減法會 overflow crash。
    private var budgetLeftMinor: Int {
        let (diff, overflow) = budgetMinor
            .subtractingReportingOverflow(monthExpenseMinor)
        if overflow {
            return monthExpenseMinor < 0 ? Int.max : 0
        }
        return max(0, diff)
    }

    private func statBox(_ label: String, _ minor: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(cream.opacity(0.72))
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(money(minor)).font(.system(size: 14, weight: .bold))
                .foregroundStyle(cream).lineLimit(1).minimumScaleFactor(0.65)
                .privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.10), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(money(minor))")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 11)).foregroundStyle(blue)
                        .frame(width: 20, height: 20)
                        .background(blue.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                    Text("Meowneys").font(.system(size: 13, weight: .bold)).foregroundStyle(cream)
                    Spacer()
                    if pendingCount > 0 {
                        Text(t("待確認 \(pendingCount)", "Pending \(pendingCount)"))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(red: 1, green: 179.0/255, blue: 64.0/255))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .overlay(Capsule().stroke(Color.orange.opacity(0.35), lineWidth: 1))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .layoutPriority(1)
                            .privacySensitive()
                            .accessibilityLabel(t("待確認 \(pendingCount) 筆",
                                                  "\(pendingCount) pending"))
                    }
                }
                Text(t("今日支出", "TODAY'S SPENDING"))
                    .font(.system(size: 10)).foregroundStyle(cream.opacity(0.72))
                Text(expenseText)
                    .font(.system(size: 27, weight: .heavy)).foregroundStyle(cream)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .privacySensitive()
                    .accessibilityLabel(t("今日支出 \(expenseText)",
                                          "Today's spending \(expenseText)"))
                HStack(spacing: 6) {
                    statBox(t("本週", "This Week"), weekExpenseMinor)
                    statBox(t("本月", "This Month"), monthExpenseMinor)
                }
                if budgetMinor > 0 {
                    // 隱藏結餘嗰陣連預算 % 同 bar 比例都遮（同 app 一致）；
                    // 0% 嗰陣 bar 闊度要係 0，唔好有條假嘅細藍 bar。
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.18))
                            Capsule().fill(budgetFraction >= 1 ? Color.orange : blue)
                                .frame(width: hideBalances || budgetFraction <= 0
                                       ? 0 : max(6, geo.size.width * budgetFraction))
                        }
                    }.frame(height: 6)
                        .privacySensitive()
                        .accessibilityHidden(true)
                    HStack {
                        Text(t("本月預算", "Budget"))
                        Spacer()
                        Text((hideBalances ? "****% · "
                              : "\(Int((budgetFraction * 100).rounded()))% · ")
                             + t("剩 ", "Left ") + money(budgetLeftMinor))
                            .fontWeight(.bold).foregroundStyle(cream)
                    }.font(.system(size: 10.5)).foregroundStyle(cream.opacity(0.72))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .privacySensitive()
                }
                if showingQuickAdd {
                    TextField(t("金額（\(currencyCode)）", "Amount (\(currencyCode))"),
                              text: $amountText)
                        // Round83 fuzz5：傳送中唔俾改金額欄，
                        // 唔好成功清欄嗰陣清埋啱啱打嘅新金額。
                        .disabled(isSending)
                        .accessibilityLabel(t("金額（\(currencyCode)）",
                                              "Amount (\(currencyCode))"))
                    Button(t("快速記支出", "Quick expense")) { sendExpense() }
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .disabled(isSending)
                        .accessibilityLabel(t("快速記支出", "Quick expense"))
                } else {
                    Button {
                        showingQuickAdd = true
                    } label: {
                        Text(t("＋ 快速記帳", "+ Quick Add"))
                            // A11y Round4：blue 字 on blue 0.16 tint／漸變藍端得 2.96:1；
                            // 光一級（accentLight 同值）最差 4.53:1。
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Color(red: 102.0/255, green: 194.0/255, blue: 1))
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .contentShape(Rectangle())
                            .background(blue.opacity(0.16), in: Capsule())
                            .overlay(Capsule().stroke(blue.opacity(0.45), lineWidth: 1))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(t("快速記帳", "Quick add"))
                }
                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(Color(red: 102.0/255, green: 194.0/255, blue: 1))
                }
            }
            .padding(.horizontal, 4)
        }
        .background(LinearGradient(
            colors: [Color(red: 36.0/255, green: 26.0/255, blue: 22.0/255),
                     Color(red: 34.0/255, green: 63.0/255, blue: 87.0/255)],
            startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
        .onAppear {
            // 先用錶面 complication 嗰份 group 快照墊底，唔好每次開
            // app 先閃一吓 0；WCSession 有新 context 再覆寫。
            if let snap = WatchSessionHelper.shared.storedSnapshot() {
                apply(snap)
            }
            WatchSessionHelper.shared.activate { snap in apply(snap) }
        }
        .onChange(of: scenePhase) { _, phase in
            // 返前景／跨午夜之後重新套用最後 context（入面有日期檢查，
            // 尋日嘅今日支出會歸零），唔好停喺舊數字。
            if phase == .active {
                WatchSessionHelper.shared.refreshFromReceivedContext()
            }
        }
    }

    private func apply(_ snap: WatchSessionHelper.Snapshot) {
        todayExpenseMinor = snap.today
        weekExpenseMinor = snap.week
        monthExpenseMinor = snap.month
        budgetMinor = snap.budget
        pendingCount = snap.pending
        hideBalances = snap.hide
        displayCurrency = snap.currency
        isEnglish = snap.english
    }

    private func sendExpense() {
        // Round31：整數精確解析（見 WatchAmountParser）——
        // 小數位多過貨幣小數位、科學記數、亂逗號一律拒，
        // 唔再靜靜四捨五入入另一個金額。
        let code = currencyCode
        if amountText.trimmingCharacters(
            in: .whitespacesAndNewlines).isEmpty {
            message = t("入返金額先。", "Enter an amount first.")
            return
        }
        guard let amountMinor = WatchAmountParser.minorUnits(
            text: amountText, currencyCode: code) else {
            message = t("金額唔合理，檢查吓再入。",
                        "That amount looks wrong — check and retry.")
            return
        }
        if lastAttemptID.isEmpty || lastAttemptMinor != amountMinor
            || lastAttemptCurrency != code {
            lastAttemptID = UUID().uuidString
            lastAttemptMinor = amountMinor
            lastAttemptCurrency = code
        }
        let attemptID = lastAttemptID
        let sentText = amountText
        isSending = true
        message = t("傳送中…", "Sending…")
        WatchSessionHelper.shared.sendExpense(
            amountMinor: amountMinor, currencyCode: code, expenseID: attemptID
        ) { result in
            isSending = false
            switch result {
            case .confirmed:
                lastAttemptID = ""
                // Round18：iPhone 回覆確認入咗待確認先清金額欄。
                message = t("已傳去 iPhone 待確認。", "Sent to iPhone for review.")
                if amountText == sentText { amountText = "" }
            case .queued:
                lastAttemptID = ""
                message = t("iPhone 暫時連唔到，已排隊傳送。",
                            "iPhone unreachable — queued to send.")
                if amountText == sentText { amountText = "" }
            case .failed:
                // 失敗保留金額俾用家重試，唔好扮成功。
                message = t("傳送失敗，金額保留咗，請再試。",
                            "Send failed — amount kept, please retry.")
            }
        }
    }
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

enum WatchSendResult {
    case confirmed
    case queued
    case failed
}

/// Round43 fuzz：sendMessage 嘅 reply／error／timeout 三條
/// 路邊條先到邊條贏，completion 只可以叫一次。
private final class WatchSendOnceGate {
    private let lock = NSLock()
    private var finished = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }
}

final class WatchSessionHelper: NSObject, WCSessionDelegate {
    static let shared = WatchSessionHelper()
    struct Snapshot {
        var today = 0, week = 0, month = 0, budget = 0, pending = 0
        var hide = false, currency = "HKD", english = false
    }
    private var onUpdate: ((Snapshot) -> Void)? = nil

    /// Round43 fuzz：貨幣代碼要係 3 個英文字母先用，唔係
    /// 當 HKD——損壞快照嘅超長代碼會將金額擠出錶面。
    static func sanitizedCurrency(_ raw: String?) -> String {
        // Round55 fuzz3：全形／零寬貨幣變體先正規化，
        // 唔好「ＪＰＹ」跌做 HKD 顯示兼入帳。
        let code = CurrencyMinorUnits.normalizedCode(raw ?? "HKD")
        return CurrencyMinorUnits.isSupported(code)
            ? code : "HKD"
    }

    /// Round55 fuzz3：語言變體（"EN"／" en "）以前跌返
    /// 中文標籤。
    static func isEnglishValue(_ raw: String?) -> Bool {
        // Round71 fuzz4：en-US／en_US／english／全形／
        // 零寬變體同 app canonicalLanguage 同一把尺，
        // 以前淨認 "en"，變體跌返中文標籤。
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}",
            "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}",
            "\u{202D}", "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}",
            "\u{00AD}"
        ]
        // Round243：語言清洗跟返貨幣／
        // 身份不可見表（ALM／CGJ／蒙古
        // 文／廢棄格式／filler／tag／
        // 變體補充）——「en+tag」以前
        // 跌返中文標籤，context 語言
        // 守衛成份拒收。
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

    /// Round83 fuzz5：context 語言要係認得嘅寫法先
    /// 套用（en 變體／zh 變體／中文），空字串／垃圾
    /// 成份 context 拒，唔好跌返中文洗走設定。
    static func isRecognizedLanguage(_ raw: String) -> Bool {
        if isEnglishValue(raw) { return true }
        let invisible: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}",
            "\u{200E}", "\u{200F}", "\u{202A}",
            "\u{202B}", "\u{202C}", "\u{202D}",
            "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}",
            "\u{FEFF}", "\u{00AD}"
        ]
        let value = String(String.UnicodeScalarView(
            raw.unicodeScalars.filter {
                !invisible.contains($0)
                    // Round243：同 isEnglishValue
                    // 一把尺（見上）。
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
        return value == "zh" || value.hasPrefix("zh-")
            || value == "chinese"
            || value == "\u{4E2D}\u{6587}"
            || value == "\u{7E41}\u{9AD4}"
            || value == "\u{7B80}\u{4F53}"
    }

    /// Round71 fuzz4：快照 scalar 型別清洗（同 widget
    /// snapshotInt 一把尺）：Bool／小數／字串當 0，唔好
    /// integer(forKey:) 將 true 當待確認 1 筆。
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

    /// 快照日型別清洗：Bool／字串／未來太遠當冇快照。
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

    /// Round55 fuzz3：context 金額型別清洗。Bool 以前
    /// `as? Int` cast 做 1（待確認數／金額無啦啦變 1），
    /// Double 123.0 以前 cast 唔到變 0 洗走金額。而家：
    /// Bool 拒（當 0）、整數值 NSNumber（Int／Double
    /// 整數）照收、非整數／字串當 0。
    static func contextInt(_ raw: Any?) -> Int {
        guard let number = raw as? NSNumber,
              String(cString: number.objCType) != "c" else {
            return 0
        }
        let value = number.doubleValue
        guard value.isFinite,
              value == value.rounded(),
              value >= Double(Int.min), value < Double(Int.max)
        else { return 0 }
        return Int(value)
    }

    /// Round83 fuzz5：hideBalances 型別變體 fail-closed
    /// （同 widget snapshotBool 一把尺）。以前
    /// bool(forKey:) 估字串／數字寫法，估錯就喺錶面
    /// 露金額；有值認唔到當隱藏，冇 key 先係 false。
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
            let invisible: Set<Unicode.Scalar> = [
                "\u{200B}", "\u{200C}", "\u{200D}",
                "\u{200E}", "\u{200F}", "\u{202A}",
                "\u{202B}", "\u{202C}", "\u{202D}",
                "\u{202E}", "\u{2060}", "\u{2066}",
                "\u{2067}", "\u{2068}", "\u{2069}",
                "\u{FEFF}", "\u{00AD}"
            ]
            let text = String(String.UnicodeScalarView(
                string.unicodeScalars.filter {
                    !invisible.contains($0)
                        // Round243：hide 清洗跟
                        // 返身份不可見表——
                        // 「false+ALM／tag」以前
                        // 對唔上 false 表跌
                        // fail-closed 遮金額，
                        // 同 widget snapshotBool
                        // 唔一致；認唔到照舊
                        // fail-closed 唔露金額。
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
                .folding(options: [.widthInsensitive],
                         locale: nil)
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
                .lowercased()
            // Round239：bool 字串寫法同備份
            // BackupFlexibleBool 一把尺
            // （off／n／0.0／✗／冇／無／
            // 停用／關）——以前 hide 寫
            // 「off」跌 fail-closed 遮金額；
            // 認唔到照舊 fail-closed。
            if ["false", "no", "off", "n", "0",
                "0.0", "\u{5426}", "✗", "✘",
                "冇", "無", "停用", "關", "关", "disabled", "disable", "inactive", "deactivate", "deactivated", "f", "×", "關閉", "关闭", "唔係", "假", "關著", "关着", "閂", "熄", "閂咗", "關住", "关住"] // P0: empty string removed, unknown/empty hide fails closed
                .contains(text) { // Round247
                return false
            }
            return true
        }
        return true
    }

    /// Round83 fuzz5：phone 回覆 ok 型別變體。以前淨認
    /// Bool true：回覆寫 NSNumber 1／"true" 嗰陣
    /// phone 明明入咗帳，Watch 報失敗保留金額，
    /// 用家重撳靠 ID 防重先冇入兩筆。
    static func replyConfirmed(
        _ reply: [String: Any]
    ) -> Bool {
        guard let raw = reply["ok"] else { return false }
        if let number = raw as? NSNumber {
            if String(cString: number.objCType) == "c" {
                return number.boolValue
            }
            return number.doubleValue.isFinite
                && number.doubleValue != 0
        }
        if let string = raw as? String {
            // Round243：ok 字串夾不可見
            // 字元（「true+ALM／tag」）以前
            // 對唔上 true 表，phone 明明入
            // 咗帳 Watch 報失敗；先剝身份
            // 不可見表先比，垃圾照舊 false。
            let text = String(String.UnicodeScalarView(
                string.unicodeScalars.filter {
                    !(0x200B...0x200F).contains($0.value)
                        && !(0x202A...0x202E)
                            .contains($0.value)
                        && !(0x2060...0x2064)
                            .contains($0.value)
                        && !(0x2066...0x2069)
                            .contains($0.value)
                        && !(0xFE00...0xFE0F)
                            .contains($0.value)
                        && $0.value != 0xFEFF
                        && $0.value != 0x00AD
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
                }))
                .folding(options: [.widthInsensitive],
                         locale: nil)
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
                .lowercased()
            // Round239：ok 字串寫法同備份
            // 一把尺（on／1.0／✓／是／啟用）
            // ——以前 phone 回「on」Watch
            // 報失敗保留金額，用家重撳靠
            // ID 防重先冇入兩筆。
            return ["true", "yes", "on", "y",
                    "1", "1.0", "是", "有", "✓",
                    "✔", "啟用", "启用", "開",
                    "开", "enabled", "enable", "active", "activate", "activated", "t", "開啟", "开启", "開啓", "係", "真", "開著", "开着", "開咗", "開住"].contains(text) // Round247；Round259 還原表尾
        }
        return false
    }

    func activate(onUpdate: @escaping (Snapshot) -> Void) {
        self.onUpdate = onUpdate
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        // Round18：session 一早啟動完嗰陣 activate() 唔會再觸發
        // activationDidComplete，畫面會停喺 0 直到下一次推送；
        // 即刻用最後收到嘅 context 更新一次。
        if WCSession.default.activationState == .activated {
            deliver(context: WCSession.default.receivedApplicationContext)
        }
    }

    /// 讀返之前寫落 Watch App Group 嘅快照（同 complication 同一份），
    /// 日期過期嘅 today／week／month 歸零，同 deliver 嘅規則一致。
    func storedSnapshot() -> Snapshot? {
        guard let d = UserDefaults(
            suiteName: resolvedAppGroupID(requested: "group.com.wong.autoledger.watch")),
              d.object(forKey: "widgetSnapshotDay") != nil else { return nil }
        var snap = Snapshot()
        let cal = Calendar.current
        let snapDate = Self.snapshotDate(d)
        // Round140：有號總額保留負號（退款日），唔夾 0。
        if snapDate.map({ cal.isDateInToday($0) }) == true {
            snap.today = Self.snapshotInt(
                d, key: "widgetTodayExpenseMinor")
        }
        if let dt = snapDate, isSameMondayWeek(dt, Date(), calendar: cal) {
            snap.week = Self.snapshotInt(
                d, key: "widgetWeekExpenseMinor")
        }
        if snapDate.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
            snap.month = Self.snapshotInt(
                d, key: "widgetMonthExpenseMinor")
        }
        snap.budget = max(0, Self.snapshotInt(
            d, key: "widgetBudgetMinor"))
        snap.pending = min(999_999,
                           max(0, Self.snapshotInt(
                               d, key: "widgetPendingCount")))
        snap.hide = Self.snapshotBool(
            d, key: "widgetHideBalances")
        snap.currency = Self.sanitizedCurrency(
            d.string(forKey: "widgetDisplayCurrency"))
        snap.english = Self.isEnglishValue(
            d.string(forKey: "widgetLanguage"))
        return snap
    }

    func refreshFromReceivedContext() {
        guard WCSession.isSupported(),
              WCSession.default.activationState == .activated else { return }
        deliver(context: WCSession.default.receivedApplicationContext)
    }

    func sendExpense(amountMinor: Int, currencyCode: String, expenseID: String,
                     completion: @escaping (WatchSendResult) -> Void) {
        // Round18：每筆俾個 ID，phone 用嚟防重——即時傳送失敗
        // 轉排隊、或者回覆唔見咗用家重撳，同一 ID 只入一次。
        let payload: [String: Any] = [
            "watchExpenseMinor": amountMinor,
            "watchCurrency": currencyCode,
            "watchMerchant": "Apple Watch",
            "watchExpenseID": expenseID
        ]
        guard WCSession.isSupported() else {
            DispatchQueue.main.async { completion(.failed) }
            return
        }
        // Round55 fuzz3：iPhone 未裝 companion app 嗰陣
        // transferUserInfo 永遠送唔到，以前照報「已排隊」
        // 清走金額欄，筆帳靜靜唔見。明確失敗保留金額。
        if WCSession.default.activationState == .activated,
           !WCSession.default.isReachable,
           !WCSession.default.isCompanionAppInstalled {
            DispatchQueue.main.async { completion(.failed) }
            return
        }
        // Round43 fuzz（round31 殘餘 3）：以前 sendMessage
        // 冇 timeout，reply 同 error 都唔嚟嗰陣 isSending
        // 永遠 true、快速記帳掣停用要重開 Watch app。
        // 而家 10 秒冇回音就轉排隊（同一 expenseID，
        // phone 靠 ID 防重，遲到嘅 reply 唔會入第二筆），
        // completion 經 once-gate 只叫一次。
        let gate = WatchSendOnceGate()
        let finish: (WatchSendResult) -> Void = { result in
            guard gate.claim() else { return }
            if result == .queued {
                // 即時傳送失敗／逾時就轉排隊（transferUserInfo
                // 會持久保存，iPhone 返嚟自動送），唔好唔見筆帳。
                WCSession.default.transferUserInfo(payload)
            }
            DispatchQueue.main.async { completion(result) }
        }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: { reply in
                finish(Self.replyConfirmed(reply)
                    ? .confirmed : .failed)
            }, errorHandler: { _ in
                finish(.queued)
            })
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                finish(.queued)
            }
        } else {
            finish(.queued)
        }
    }

    private func deliver(context: [String: Any]) {
        // 空 context（未配對／phone 未推過）唔好用全 0 覆寫 group
        // 快照同畫面，complication 本來有嘅數字會俾洗走。
        guard !context.isEmpty else { return }
        var snap = Snapshot()
        let cal = Calendar.current
        // Round71 fuzz4：部分／損壞 context 守衛。phone
        // 正常 context 一定齊 9 個 key；以前淨係驗快照日，
        // 缺金額／hide／貨幣／語言 key 嘅 context 照套用
        // 兼寫入 group——金額歸零、hide 跌 false 露金額、
        // 貨幣跌 HKD，complication 啱嘅數字俾一份壞
        // context 洗走。核心 key 缺失或者型別唔啱成份唔要。
        let numericKeys = [
            "widgetTodayExpenseMinor", "widgetWeekExpenseMinor",
            "widgetMonthExpenseMinor", "widgetBudgetMinor",
            "widgetPendingCount"
        ]
        for key in numericKeys {
            // Round83 fuzz5：超 Int 範圍金額唔套用，
            // contextInt 跌 0 洗走 complication 啱嘅
            // 數字兼寫入 group，唔啱成份唔要。
            // Round140：今日／本週／本月係有號總額，
            // 退款多過支出 phone 真係推負數——以前
            // 負數成份 context 拒收，Watch 停喺舊快照，
            // 連同一份 context 嘅 hideBalances 開關都
            // 唔更新，開咗隱藏錶面照露金額。預算／
            // 待確認數先至要非負。
            let signedTotal = key != "widgetBudgetMinor"
                && key != "widgetPendingCount"
            guard let number = context[key] as? NSNumber,
                  String(cString: number.objCType) != "c",
                  number.doubleValue.isFinite,
                  number.doubleValue
                    == number.doubleValue.rounded(),
                  number.doubleValue
                    >= (signedTotal ? Double(Int.min) : 0),
                  number.doubleValue < Double(Int.max)
            else { return }
        }
        // Round83 fuzz5：hide 認字串變體（"true"／是），
        // 垃圾值成份拒（唔跌 false 露金額）；貨幣／
        // 語言空字串／垃圾以前照套用，貨幣跌 HKD、
        // 語言跌中文兼寫入 group 洗走啱嘅設定。
        let hideValue: Bool? = {
            if let number = context["widgetHideBalances"]
                as? NSNumber {
                guard number.doubleValue.isFinite
                else { return nil }
                return number.doubleValue != 0
            }
            if let string = context["widgetHideBalances"]
                as? String {
                // Round243：context hide 夾
                // 不可見字元（「off+ALM／
                // tag」）以前對唔上 bool 表
                // 成份拒收，金額同開關都唔
                // 更新；先剝身份不可見表
                // 先比，垃圾照舊成份拒。
                let text = String(
                    String.UnicodeScalarView(
                    string.unicodeScalars.filter {
                        !(0x200B...0x200F)
                            .contains($0.value)
                            && !(0x202A...0x202E)
                                .contains($0.value)
                            && !(0x2060...0x2064)
                                .contains($0.value)
                            && !(0x2066...0x2069)
                                .contains($0.value)
                            && !(0xFE00...0xFE0F)
                                .contains($0.value)
                            && $0.value != 0xFEFF
                            && $0.value != 0x00AD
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
                    }))
                    .folding(options: [.widthInsensitive],
                             locale: nil)
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    .lowercased()
                // Round239：bool 字串寫法同
                // 備份一把尺（on／1.0／✓／
                // 啟用 對 off／0.0／✗／停用）
                // ——以前 context hide 寫
                // 「off」成份拒收，金額同
                // 開關都唔更新；垃圾值照舊
                // 成份拒唔跌 false 露金額。
                if ["true", "yes", "on", "y",
                    "1", "1.0", "\u{662F}", "有",
                    "✓", "✔", "啟用", "启用",
                    "開", "开", "enabled", "enable", "active", "activate", "activated", "t", "開啟", "开启", "開啓", "係", "真", "開著", "开着", "開咗", "開住"].contains(text) { // Round247；Round259 還原表尾
                    return true
                }
                if ["false", "no", "off", "n",
                    "0", "0.0", "\u{5426}", "✗",
                    "✘", "冇", "無", "停用",
                    "關", "关", "disabled", "disable", "inactive", "deactivate", "deactivated", "f", "×", "關閉", "关闭", "唔係", "假", "關著", "关着", "閂", "熄", "閂咗", "關住", "关住"].contains(text) {
                    return false
                }
            }
            return nil
        }()
        guard let hideValue,
              let currencyRaw = context[
                  "widgetDisplayCurrency"] as? String,
              Self.sanitizedCurrency(currencyRaw)
                  == CurrencyMinorUnits.normalizedCode(
                      currencyRaw),
              let languageRaw = context["widgetLanguage"]
                  as? String,
              Self.isRecognizedLanguage(languageRaw)
        else { return }
        // 快照日型別：Bool true 以前 as? Double 可能當
        // 1.0（1970）通過 >0 守衛，成份金額遮罩歸零再
        // 寫入 group。只收非 Bool NSNumber。
        let snapshotDay: Double? = {
            guard let number = context["widgetSnapshotDay"]
                    as? NSNumber,
                  String(cString: number.objCType) != "c"
            else { return nil }
            return number.doubleValue
        }()
        // Round43 fuzz：冇有效快照日（缺 key／0／NaN／
        // 未來好遠）嘅 context 係損壞或者唔完整——以前照
        // 套用兼寫入 group（金額全歸零、snapshotDay 改
        // 今日），complication 本來啱嘅數字俾一份壞
        // context 洗走。phone 正常推嘅 context 一定有
        // 今日零時嘅 snapshotDay，冇就成份唔要。
        guard let snapshotDay, snapshotDay > 0,
              snapshotDay.isFinite,
              snapshotDay <= Date().timeIntervalSince1970 + 86_400
        else { return }
        let snapDate: Date? = Date(timeIntervalSince1970: snapshotDay)
        // Round140：有號總額保留負號（見上驗證）。
        if snapDate.map({ cal.isDateInToday($0) }) == true {
            snap.today = Self.contextInt(context["widgetTodayExpenseMinor"])
        }
        if let d = snapDate, isSameMondayWeek(d, Date(), calendar: cal) {
            snap.week = Self.contextInt(context["widgetWeekExpenseMinor"])
        }
        if snapDate.map({ cal.isDate($0, equalTo: Date(), toGranularity: .month) }) == true {
            snap.month = Self.contextInt(context["widgetMonthExpenseMinor"])
        }
        snap.budget = max(0, Self.contextInt(context["widgetBudgetMinor"]))
        snap.pending = min(999_999,
                           max(0, Self.contextInt(context["widgetPendingCount"])))
        snap.hide = hideValue
        snap.currency = Self.sanitizedCurrency(
            context["widgetDisplayCurrency"] as? String)
        snap.english = Self.isEnglishValue(
            context["widgetLanguage"] as? String)
        // 寫去 Watch App Group 俾錶面 complication 讀。
        if let d = UserDefaults(suiteName: resolvedAppGroupID(requested: "group.com.wong.autoledger.watch")) {
            d.set(snap.today, forKey: "widgetTodayExpenseMinor")
            d.set(snap.week, forKey: "widgetWeekExpenseMinor")
            d.set(snap.month, forKey: "widgetMonthExpenseMinor")
            d.set(snap.budget, forKey: "widgetBudgetMinor")
            d.set(snap.pending, forKey: "widgetPendingCount")
            d.set(snap.hide, forKey: "widgetHideBalances")
            d.set(snap.currency, forKey: "widgetDisplayCurrency")
            d.set(snap.english ? "en" : "zh-Hant", forKey: "widgetLanguage")
            // Round140：快照日寫返 context 原本嗰日，唔好
            // re-date 做今日——舊 context（phone 幾日冇推）
            // 每次開 Watch app 俾 refreshFromReceivedContext
            // 重新套用嗰陣，過期總額俾標做今日快照，
            // complication／storedSnapshot 嘅日／週／月
            // 遮罩判斷跟住錯。原日期先至遮得啱。
            d.set(cal.startOfDay(
                for: Date(timeIntervalSince1970: snapshotDay))
                .timeIntervalSince1970,
                  forKey: "widgetSnapshotDay")
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        DispatchQueue.main.async { self.onUpdate?(snap) }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        deliver(context: session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        deliver(context: applicationContext)
    }
}
