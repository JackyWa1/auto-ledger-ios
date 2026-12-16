import Foundation
import SwiftData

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

// MARK: - 貨幣 minor units（唯一小數位定義）

/// Overnight 2026-12-15 Part C C1：parser 一向用 JPY／KRW／
/// VND／IDR 零小數、KWD／BHD／OMR 三小數，但換算／顯示
/// 只認 JPY／KRW，VND 100,000 入帳折合少 100 倍、KWD
/// 10.000 顯示同折合都錯。呢度做全 app 唯一小數位定義，
/// parser／hkdEquivalent／顯示格式共用，唔好再各寫一份。
/// 其餘貨幣（包括 HUF／KHR／MMK，跟 parser 既有約定）兩位。
enum CurrencyMinorUnits {
    /// Overnight round8 效能：已正規化嘅貨幣代碼（全大寫字母，
    /// 絕大部份交易都係）唔使再 trim＋uppercased 砌新字串——
    /// 呢個函數逐筆換算／逐行顯示都 call。語意不變：全大寫
    /// 字母 trim／upper 都係原樣。
    static func normalizedCode(_ currencyCode: String) -> String {
        if !currencyCode.isEmpty,
           currencyCode.unicodeScalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) {
            return currencyCode
        }
        // Overnight round51：全形「ＨＫＤ」／零寬夾雜
        // 「HK\u{200B}D」以前認唔到貨幣，匯率跌後備約數、
        // 小數位跌兩位、雷達 amountClose 當異貨幣比。
        // Round71 fuzz4：貨幣代碼唔會有內部空白——「HK\u{00A0}D」
        // ／「J P Y」（月結單複製／手改 defaults）以前 trim 完
        // 仲係四個字，匯率／小數位認唔到跌後備。空白一律剝走
        // （連 NBSP／thin space，whitespacesAndNewlines 包埋）。
        let cleaned = String(LedgerSearch
            .strippingInvisibleFormatCharacters(currencyCode)
            .folding(options: [.widthInsensitive], locale: nil)
            .unicodeScalars.filter {
                !CharacterSet.whitespacesAndNewlines.contains($0)
            }.map(Character.init))
            .uppercased()
        // Round226 fuzz：存檔貨幣寫符號形（S$／A$／MOP$／₫，
        // 匯入正規化 Ching normalizedCurrencyCode 一早認、
        // 直入換算呢度漏咗）以前匯率跌 1.0 佔位、VND 小數位
        // 跌兩位，結餘／統計差成倍。同 web canonicalCurrency
        // 一把尺認返代碼；真未知照舊原樣保留。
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
        // $／HK／US／円＋中文名／短英文名）以前
        // 存檔／快照寫呢啲形認唔到——Widget／
        // Watch 跌 HKD、Watch context 成份拒收；
        // Ching 貨幣欄一早認。真未知照舊原樣。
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

    /// minor → major 嘅除數（零小數 1、兩位 100、三位 1000）。
    static func divisor(for currencyCode: String) -> Double {
        switch exponent(for: currencyCode) {
        case 0: return 1.0
        case 3: return 1000.0
        default: return 100.0
        }
    }
}

// MARK: - Formatter 快取（Overnight round8 效能）

/// DateFormatter／NumberFormatter 建立好貴（locale 資料載入），
/// 以前 LedgerFormat／LedgerTransaction.format 逐行逐格新建一個——
/// 帳目列表每行日期＋金額、統計每格都中。改為按
/// (locale, pattern, 時區)／(locale, 小數位) 快取重用。
/// 時區入 key：用戶飛去第二個時區、系統時區變咗，快取唔會
/// 繼續用舊時區出錯時間。formatter 本身唔再改設定，
/// 用 NSLock 守住字典同 string(from:)（formatter 唔保證
/// thread-safe，背景匯入同主畫面可以同時 format）。
enum FormatterCache {
    private static let lock = NSLock()
    // lock 守住，標 nonisolated(unsafe) 同 FeatureStore.loadCache 一致。
    private nonisolated(unsafe) static var dateFormatters: [String: DateFormatter] = [:]
    private nonisolated(unsafe) static var numberFormatters: [String: NumberFormatter] = [:]

    static func dateText(_ date: Date, localeID: String, pattern: String) -> String {
        let timeZone = TimeZone.current
        let key = localeID + "|" + pattern + "|" + timeZone.identifier
        lock.lock()
        defer { lock.unlock() }
        if let cached = dateFormatters[key] {
            return cached.string(from: date)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: localeID)
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        dateFormatters[key] = formatter
        return formatter.string(from: date)
    }

    static func decimalText(_ number: NSNumber, fractionDigits: Int) -> String? {
        let locale = Locale.current
        let key = locale.identifier + "|" + String(fractionDigits)
        lock.lock()
        defer { lock.unlock() }
        if let cached = numberFormatters[key] {
            return cached.string(from: number)
        }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        numberFormatters[key] = formatter
        return formatter.string(from: number)
    }
}

// MARK: - 列舉

enum TransactionDirection: String, Codable, CaseIterable, Identifiable {
    case expense
    case income
    case transfer

    var id: String { rawValue }

    var label: String {
        switch self {
        case .expense: return "支出"
        case .income: return "收入"
        case .transfer: return "轉帳"
        }
    }

    /// v4.1.5：跟語言切換嘅顯示標籤。label 本身保持中文（有地方用嚟做 state 比較，
    /// 例如 ContentView 嘅方向篩選），顯示嗰陣先用呢個。
    var localizedLabel: String {
        switch self {
        case .expense: return AppLanguage.text("支出", "Expense")
        case .income: return AppLanguage.text("收入", "Income")
        case .transfer: return AppLanguage.text("轉帳", "Transfer")
        }
    }
}

enum TransactionStatus: String, Codable, CaseIterable, Identifiable {
    case pending
    case confirmed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pending: return "待確認"
        case .confirmed: return "已確認"
        }
    }

    /// v4.1.5：跟語言切換嘅顯示標籤。
    var localizedLabel: String {
        switch self {
        case .pending: return AppLanguage.text("待確認", "Pending")
        case .confirmed: return AppLanguage.text("已確認", "Confirmed")
        }
    }

    /// Round77 fuzz5：statusRaw 寫法變體（損壞匯入／手改備份
    /// 寫「待確認／Pending／ＰＥＮＤＩＮＧ／padded／夾零寬」）
    /// 以前 exact rawValue 對唔上就跌 .confirmed——待確認嗰筆
    /// 靜靜雞入帳、隊列消失，合併仲會當已確認繼承。認得嘅
    /// 變體照認；完全認唔到先至照舊跌 confirmed（唔估）。
    static func canonical(rawValue raw: String) -> TransactionStatus? {
        if let exact = TransactionStatus(rawValue: raw) { return exact }
        let compact = LedgerSearch.identityKey(raw)
            .filter { $0.isLetter || $0.isNumber }
        switch compact {
        case "pending", "unconfirmed", "待確認", "未確認", "待确认", "未确认":
            return .pending
        case "confirmed", "已確認", "已确认":
            return .confirmed
        default:
            return nil
        }
    }
}

enum ExpenseCategory: String, Codable, CaseIterable, Identifiable {
    case dining = "餐飲"
    case transport = "交通"
    case supermarket = "超市"
    case convenience = "便利店"
    case shopping = "購物"
    case entertainment = "娛樂"
    case medical = "醫療"
    case home = "家居水電"
    case education = "教育"
    case misc = "雜費"
    case clothing = "服飾"
    case subscription = "訂閱"
    case social = "社交"
    case beauty = "美容"
    case salary = "薪金"
    case other = "其他"

    var id: String { rawValue }

    var systemImageName: String {
        switch self {
        case .dining: return "fork.knife"
        case .transport: return "tram.fill"
        case .supermarket: return "cart.fill"
        case .convenience: return "storefront.fill"
        case .shopping: return "bag.fill"
        case .entertainment: return "play.tv.fill"
        case .medical: return "cross.case.fill"
        case .home: return "house.fill"
        case .education: return "book.fill"
        case .misc: return "tray.fill"
        case .clothing: return "tshirt.fill"
        case .subscription: return "repeat.circle.fill"
        case .social: return "person.2.fill"
        case .beauty: return "sparkles"
        case .salary: return "banknote.fill"
        case .other: return "ellipsis.circle.fill"
        }
    }

    var localizedLabel: String { DisplayNames.localized(rawValue) }
}

enum TransactionSource: String, Codable {
    case shortcut
    case pasteTest
    case manual
    case csvImport

    var label: String {
        switch self {
        case .shortcut: return "捷徑自動匯入"
        case .pasteTest: return "貼上測試"
        case .manual: return "手動新增"
        case .csvImport: return "CSV 匯入"
        }
    }

    /// v4.1.5：跟語言切換嘅顯示標籤。
    var localizedLabel: String {
        switch self {
        case .shortcut: return AppLanguage.text("捷徑自動匯入", "Shortcut auto-import")
        case .pasteTest: return AppLanguage.text("貼上測試", "Paste test")
        case .manual: return AppLanguage.text("手動新增", "Added manually")
        case .csvImport: return AppLanguage.text("CSV 匯入", "CSV import")
        }
    }
}

// MARK: - SwiftData 模型

@Model
final class LedgerTransaction {
    var createdAt: Date
    /// 金額（minor units，例如港幣分）。永遠係正數，方向睇 directionRaw。
    var amountMinor: Int
    /// v4.1.11：匯入時原檔嘅港幣金額（minor units，0 = 冇，照匯率換算）。
    /// 總數／統計／AI／結餘優先用佢，唔用估計匯率重算外幣。
    var hkdMinor: Int = 0
    var currencyCode: String
    var directionRaw: String
    var merchant: String
    var categoryRaw: String
    var cardLast4: String?
    var sender: String?
    /// 原始訊息，方便日後核對／微調 parser。只儲喺部機，唔會上傳。
    /// 如果唔想儲存，喺 TransactionImporter 入面將 rawMessage 傳 nil 即可。
    var rawMessage: String?
    /// 訊息指紋（SHA256），用嚟去重。手動新增會用隨機 UUID，唔會撞。
    var fingerprint: String
    var needsReview: Bool
    var sourceRaw: String
    /// pending = 待確認（自動匯入先入隊列），confirmed = 已確認入帳。
    var statusRaw: String = TransactionStatus.confirmed.rawValue
    /// 戶口名稱，例如 現金 / 八達通 / 信用卡 / 銀行 / WeChat Pay。
    var accountName: String = "現金"
    /// 轉賬目的地戶口名稱（轉賬先用；空 = 未指定）。v4.1.6：正式欄位，
    /// 取代之前靠 note 前綴「轉入：XXX」存目的地嘅做法。
    var destinationAccount: String = ""
    var note: String = ""
    /// 多帳本：所屬帳本名稱。
    var ledgerName: String = "個人"
    /// 自訂分類名稱（空 = 用內置分類）。
    var customCategoryName: String = ""
    /// v4.1.7：AI 自動商家分類建議嘅分類（空 = 冇建議／規則分類）。
    /// 建議只係建議，交易仍然待確認，等用戶確認先入帳；確認嗰陣會記入商戶規則。
    var aiSuggestedCategoryRaw: String = ""
    /// AA 分帳資料文字。
    var splitInfo: String = ""
    /// 回贈金額（minor units）。
    var cashbackMinor: Int = 0
    /// 自訂標籤，逗號分隔多個 tag，例如「出差,公司」。
    var tags: String = ""
    /// 收據相片（原始圖片 Data），SwiftData 可存 Data?；備份 JSON 會略過。
    var receiptPhotoData: Data? = nil
    /// 垃圾桶：刪咗嘅交易唔係即刻永久刪除，只係標記已刪除，喺設定 → 已刪除待確認可以還原。
    var isTrashed: Bool = false
    /// 移去垃圾桶嘅時間（用嚟喺垃圾桶排序）。
    var trashedAt: Date? = nil

    init(
        createdAt: Date = Date(),
        amountMinor: Int,
        currencyCode: String,
        direction: TransactionDirection,
        merchant: String,
        category: ExpenseCategory,
        cardLast4: String? = nil,
        sender: String? = nil,
        rawMessage: String? = nil,
        fingerprint: String,
        needsReview: Bool = false,
        source: TransactionSource,
        status: TransactionStatus = .confirmed,
        accountName: String = "現金",
        note: String = "",
        tags: String = "",
        receiptPhotoData: Data? = nil
    ) {
        self.createdAt = createdAt
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.directionRaw = direction.rawValue
        self.merchant = merchant
        self.categoryRaw = category.rawValue
        self.cardLast4 = cardLast4
        self.sender = sender
        self.rawMessage = rawMessage
        self.fingerprint = fingerprint
        self.needsReview = needsReview
        self.sourceRaw = source.rawValue
        self.statusRaw = status.rawValue
        self.accountName = accountName
        self.note = note
        self.tags = tags
        self.receiptPhotoData = receiptPhotoData
    }

    var direction: TransactionDirection {
        // Round77 fuzz5：directionRaw 變體（「收入／Income／
        // 轉賬／全形／padded」）以前 exact 對唔上跌 .expense
        // ——退款收入變支出同消費合併、轉賬變支出。跟定期
        // 規則同一把尺（RecurringRule.canonicalDirection）；
        // 認唔到照舊跌支出。
        if let exact = TransactionDirection(rawValue: directionRaw) {
            return exact
        }
        return RecurringRule.canonicalDirection(directionRaw) ?? .expense
    }

    var category: ExpenseCategory {
        ExpenseCategory(rawValue: categoryRaw) ?? .other
    }

    /// 畫面／學習／摘要用嘅分類名（自訂優先）。
    /// Overnight round16：round11 只修咗搜尋／篩選，行標籤、
    /// 待確認 chip、widget 分類、AI 摘要、商戶學習仲用緊
    /// `customCategoryName.isEmpty ? categoryRaw : custom`，
    /// 全空格自訂名（還原／匯入）嗰陣顯示空白、學習規則
    /// 俾 learn() 嘅空分類守衛成條丟棄。全 app 統一經呢度。
    var displayedCategoryName: String {
        LedgerSearch.displayedCategory(
            customCategoryName: customCategoryName,
            categoryRaw: categoryRaw)
    }

    var source: TransactionSource {
        TransactionSource(rawValue: sourceRaw) ?? .manual
    }

    var status: TransactionStatus {
        get {
            TransactionStatus.canonical(rawValue: statusRaw) ?? .confirmed
        }
        set { statusRaw = newValue.rawValue }
    }

    var isPending: Bool {
        status == .pending
    }

    /// 移去垃圾桶：唔刪除，只標記，隨時可以還原。
    func moveToTrash() {
        isTrashed = true
        trashedAt = Date()
    }

    /// 喺垃圾桶還原：返去原本狀態（待確認會繼續係待確認）。
    func restoreFromTrash() {
        isTrashed = false
        trashedAt = nil
    }

    /// 主單位金額（例如 342.50）。只用嚟顯示，唔好用嚟做精確運算。
    var amountMajor: Double {
        Double(amountMinor)
            / CurrencyMinorUnits.divisor(for: currencyCode)
    }

    var formattedAmount: String {
        let sign: String
        switch direction {
        case .expense: sign = "-"
        case .income: sign = "+"
        case .transfer: sign = ""
        }
        return sign + Self.format(amountMinor: amountMinor, currencyCode: currencyCode)
    }

    static func format(amountMinor: Int, currencyCode: String) -> String {
        // Round10：貨幣代碼正規化大寫（備份入面 "jpy" 唔可以當兩位小數）。
        let code = CurrencyMinorUnits.normalizedCode(currencyCode)
        // Overnight Part C C1：VND／IDR 零小數、KWD／BHD／
        // OMR 三小數，同 parser 入帳約定一致（以前 VND
        // 100,000 顯示做「VND 1,000.00」）。
        let fractionDigits = CurrencyMinorUnits.exponent(for: code)
        let divisor = CurrencyMinorUnits.divisor(for: code)
        let number = NSNumber(value: Double(amountMinor) / divisor)
        let amountText = FormatterCache.decimalText(number, fractionDigits: fractionDigits)
            ?? "\(amountMinor)"
        return "\(code) \(amountText)"
    }
}

// MARK: - 共用 ModelContainer

/// App UI 同 App Intent 共用同一個 SwiftData store。
/// App Intent 喺背景執行嗰陣，靠呢個 singleton 寫入同一個資料庫。
enum SharedModelContainer {
    static let appGroupID = resolvedAppGroupID(requested: "group.com.wong.autoledger")

    /// Overnight round27：資料庫開唔到嗰陣嘅復原通知（App 頂層
    /// 彈俾用戶睇）。nil = 正常開到。以前開唔到就 fatalError，
    /// 用戶每次開 app 都即刻 crash、帳目永遠攞唔返；group store
    /// 損壞嗰陣仲會靜靜雞退去 sandbox 開一份空庫，兩邊數據
    /// 分叉。而家：損壞 store 先隔離（改名保留，唔刪除）再開
    /// 新庫，連新庫都開唔到先退去記憶體模式，點都入到 app
    /// 還原備份，唔 crash loop。
    private(set) static var recoveryNotice: String? = nil

    /// 而家用緊邊個 store 檔（記憶體模式 nil）。重置資料嗰陣
    /// 要知邊份係現行庫，先清得走另一邊嘅舊副本／隔離檔，
    /// 唔好刪錯開緊嗰份。
    private(set) static var activeStoreURL: URL? = nil

    static let shared: ModelContainer = makeShared()

    private static func makeShared() -> ModelContainer {
        #if DEBUG
        if UITestSupport.isEnabled,
           let container = try? ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)) {
            MainActor.assumeIsolated {
                UITestSupport.seed(into: container)
            }
            return container
        }
        #endif
        // Widget 互動確認要同 app 共用 store：搬去 App Group。
        // 舊 store 喺 app sandbox，第一次搬要 copy 過去，唔好唔見資料。
        // App Group 唔可用（簽名剝走 entitlement）就退返舊位置，
        // app 照常運作，Widget 動作改行排隊套用。
        if let groupURL = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID),
           migrateLegacyStoreIfNeeded(to: groupURL) {
            let groupStore = groupURL
                .appendingPathComponent("Library/Application Support", isDirectory: true)
                .appendingPathComponent("default.store")
            if let container = groupContainer() {
                activeStoreURL = groupStore
                return container
            }
            // group store 存在但開唔到（損壞／schema 遷移失敗）：
            // 唔好退去 sandbox 開空庫分叉數據。隔離損壞檔
            // （保留原檔俾日後搶救），喺 group 開新庫。
            if quarantineStoreFiles(at: groupStore) != nil {
                // 通知喺隔離成功嗰刻就定好：就算新 group 庫都
                // 開唔到、要退去 sandbox，都唔好靜靜雞當冇事。
                recoveryNotice = AppLanguage.text(
                    "原本嘅帳目資料庫損壞咗，開唔到。損壞檔案已保留喺裝置入面（冇刪除），而家用緊一個新資料庫——請用備份檔還原帳目。",
                    "Your ledger database was damaged and could not be opened. The damaged file has been kept on this device (not deleted) and a new database is in use — please restore your ledger from a backup file.")
                if let container = groupContainer() {
                    activeStoreURL = groupStore
                    return container
                }
            }
        }
        if let container = try? ModelContainer(for: LedgerTransaction.self) {
            activeStoreURL = legacyStoreURL()
            return container
        }
        // sandbox store 都開唔到：同樣隔離再開新庫。
        if let legacyStore = legacyStoreURL(),
           quarantineStoreFiles(at: legacyStore) != nil,
           let container = try? ModelContainer(for: LedgerTransaction.self) {
            activeStoreURL = legacyStore
            recoveryNotice = AppLanguage.text(
                "原本嘅帳目資料庫損壞咗，開唔到。損壞檔案已保留喺裝置入面（冇刪除），而家用緊一個新資料庫——請用備份檔還原帳目。",
                "Your ledger database was damaged and could not be opened. The damaged file has been kept on this device (not deleted) and a new database is in use — please restore your ledger from a backup file.")
            return container
        }
        // 最後防線：記憶體模式。入到 app、還原到備份（還原結果
        // 關 app 會唔見，要講明）；點都好過 crash loop 入唔到。
        recoveryNotice = AppLanguage.text(
            "帳目資料庫開唔到，而家用緊臨時模式——新入嘅帳關閉 app 後會唔見。請先匯出／還原備份，並重新開機再試。",
            "The ledger database could not be opened, so temporary mode is in use — entries made now will be lost when the app closes. Please export or restore a backup, then restart the device and try again.")
        if let container = try? ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)) {
            return container
        }
        // 記憶體模式都開唔到代表 SwiftData 本身不可用，冇任何
        // 可行後備；重試一次（瞬時失敗）先至放棄。
        return try! ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private static func groupContainer() -> ModelContainer? {
        try? ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(
                groupContainer: .identifier(appGroupID)))
    }

    private static func legacyStoreURL() -> URL? {
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false) else { return nil }
        return appSupport.appendingPathComponent("default.store")
    }

    /// Overnight round27：隔離損壞 store。主檔連 -wal／-shm
    /// 一齊改名做 `default.store.corrupt-<epoch>`（保留原檔，
    /// 唔刪除，俾日後搶救／支援跟進）；sidecar 先搬、主檔
    /// 最後搬，中途失敗就搬返原位、回 nil（唔好留低半套
    /// 令新庫配舊 wal）。主檔唔存在回 nil。internal 俾測試。
    @discardableResult
    static func quarantineStoreFiles(
        at storeURL: URL,
        fileManager fm: FileManager = .default,
        now: Date = Date()
    ) -> URL? {
        guard fm.fileExists(atPath: storeURL.path) else { return nil }
        var base = storeURL.path + ".corrupt-\(Int(now.timeIntervalSince1970))"
        var attempt = 1
        while fm.fileExists(atPath: base) {
            attempt += 1
            base = storeURL.path + ".corrupt-\(Int(now.timeIntervalSince1970))-\(attempt)"
        }
        var moved: [(from: URL, to: URL)] = []
        for suffix in ["-wal", "-shm", ""] {
            let src = URL(fileURLWithPath: storeURL.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = URL(fileURLWithPath: base + suffix)
            do {
                try fm.moveItem(at: src, to: dst)
                moved.append((src, dst))
            } catch {
                for pair in moved.reversed() {
                    try? fm.moveItem(at: pair.to, to: pair.from)
                }
                return nil
            }
        }
        return URL(fileURLWithPath: base)
    }

    /// 呢個檔名係咪 store 相關檔案（主檔／sidecar／隔離檔／
    /// 遷移暫存檔）。重置清理同測試共用。
    static func isStoreFileName(_ name: String) -> Bool {
        name == "default.store"
            || name.hasPrefix("default.store-")
            || name.hasPrefix("default.store.corrupt-")
            || name.hasPrefix("default.store.migrating")
            || name.hasSuffix(".migrating")
                && name.hasPrefix("default.store")
    }

    /// Overnight round27：清走非現行 store 副本。搬去 App
    /// Group 之後舊 sandbox store 原檔一直留喺度、損壞隔離
    /// 檔又保留成份舊帳——重置資料只刪現行庫嘅行，呢啲
    /// 副本入面嘅全部舊交易仲喺裝置入面，同「永久清空」
    /// 承諾唔符。現行 store（連 sidecar）保留唔掂，其餘
    /// store 檔全部刪。internal 俾測試用暫存目錄驗證。
    static func purgeStaleStoreFiles(
        in directories: [URL],
        keeping activeStore: URL?,
        fileManager fm: FileManager = .default
    ) {
        let keepPaths: Set<String> = activeStore.map { store in
            Set(["", "-wal", "-shm"].map { store.path + $0 })
        } ?? []
        for directory in directories {
            guard let names = try? fm.contentsOfDirectory(
                atPath: directory.path) else { continue }
            for name in names where isStoreFileName(name) {
                let url = directory.appendingPathComponent(name)
                if keepPaths.contains(url.path) { continue }
                try? fm.removeItem(at: url)
            }
        }
    }

    /// 重置資料用：group＋sandbox 兩個位置一齊清（現行庫保留）。
    static func purgeStaleStoreFiles() {
        var directories: [URL] = []
        if let groupURL = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            directories.append(groupURL.appendingPathComponent(
                "Library/Application Support", isDirectory: true))
        }
        if let legacyStore = legacyStoreURL() {
            directories.append(legacyStore.deletingLastPathComponent())
        }
        purgeStaleStoreFiles(in: directories, keeping: activeStoreURL)
    }

    /// true = group store 可用（已搬／冇舊資料）；false = 有舊資料但搬唔到，唔好開空 group 資料庫。
    private static func migrateLegacyStoreIfNeeded(to groupURL: URL) -> Bool {
        let fm = FileManager.default
        let groupSupport = groupURL.appendingPathComponent("Library/Application Support", isDirectory: true)
        let groupStore = groupSupport.appendingPathComponent("default.store")
        if fm.fileExists(atPath: groupStore.path) { return true }
        guard let appSupport = try? fm.url(for: .applicationSupportDirectory,
                                           in: .userDomainMask,
                                           appropriateFor: nil, create: false) else { return true }
        let legacyStore = appSupport.appendingPathComponent("default.store")
        guard fm.fileExists(atPath: legacyStore.path) else { return true }
        do {
            try fm.createDirectory(at: groupSupport, withIntermediateDirectories: true)
            try copyLegacyStoreFiles(from: legacyStore, to: groupStore, fileManager: fm)
        } catch {
            // 搬唔到：刪走搬到一半嘅 group store，退返舊位置開，
            // 資料唔會唔見，下次啟動再試搬。
            for suffix in ["", "-wal", "-shm"] {
                try? fm.removeItem(at: URL(fileURLWithPath: groupStore.path + suffix))
                try? fm.removeItem(at: URL(fileURLWithPath: groupStore.path + suffix + ".migrating"))
            }
            return false
        }
        return fm.fileExists(atPath: groupStore.path)
    }

    /// Overnight round8 資料完整性：搬 store 要原子化。以往逐個
    /// 檔案直接 copy 去目的地，中途 crash／俾系統殺 app 會留低
    /// 半份 group store——下次啟動見到 default.store 存在就當
    /// 搬好，開一份殘缺資料庫，舊 sandbox 嗰份完整資料永遠
    /// 唔再理。而家先 copy 去 .migrating 暫存名、核對主檔
    /// 大小一致，先搬 -wal／-shm，最後先搬主檔（主檔存在 =
    /// 搬完嘅標記）；中途死咗主檔未到，下次啟動會成份重搬。
    /// internal 俾 unit test 用暫存目錄驗證。
    static func copyLegacyStoreFiles(
        from legacyStore: URL, to groupStore: URL,
        fileManager fm: FileManager = .default
    ) throws {
        let suffixes = ["", "-wal", "-shm"]
        // 先清走上次搬到一半留低嘅暫存檔。
        for suffix in suffixes {
            try? fm.removeItem(at: URL(fileURLWithPath: groupStore.path + suffix + ".migrating"))
        }
        for suffix in suffixes {
            let src = URL(fileURLWithPath: legacyStore.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            let tmp = URL(fileURLWithPath: groupStore.path + suffix + ".migrating")
            try fm.copyItem(at: src, to: tmp)
            let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? NSNumber)?.int64Value
            let tmpSize = (try? fm.attributesOfItem(atPath: tmp.path)[.size] as? NSNumber)?.int64Value
            guard let srcSize, let tmpSize, srcSize == tmpSize else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        // -wal／-shm 先就位，主檔最後（存在即搬完）。
        for suffix in ["-wal", "-shm", ""] {
            let tmp = URL(fileURLWithPath: groupStore.path + suffix + ".migrating")
            let dst = URL(fileURLWithPath: groupStore.path + suffix)
            if fm.fileExists(atPath: tmp.path) {
                try? fm.removeItem(at: dst)
                try fm.moveItem(at: tmp, to: dst)
            } else if suffix != "" {
                // 舊 store 冇呢個 sidecar：目的地唔好留低上次
                // 殘留嘅 wal/shm 配新主檔，SQLite 會讀錯。
                try? fm.removeItem(at: dst)
            }
        }
    }
}

// MARK: - 匯入邏輯（去重 + 入帳）

enum ImportOutcome: Equatable {
    /// autoConfirmed = 信任商戶／細額門檻直接入帳，唔入待確認隊列。
    /// Round7：以前 dialog 一律講「已加入待確認」，自動確認咗都照講，
    /// 用家喺捷徑彈窗會以為仲要去隊列確認。
    case inserted(summary: String, needsReview: Bool, autoConfirmed: Bool)
    case duplicate
    case ignored(reason: String)

    var dialogText: String {
        switch self {
        case .inserted(let summary, let needsReview, let autoConfirmed):
            if autoConfirmed {
                return AppLanguage.text("已自動確認入帳：", "Auto-confirmed and recorded: ") + summary
            }
            if AppLanguage.isEnglish {
                return needsReview ? "Added to pending (please check): \(summary)" : "Added to pending: \(summary)"
            }
            return needsReview ? "已加入待確認（請核對）：\(summary)" : "已加入待確認：\(summary)"
        case .duplicate:
            return AppLanguage.text("呢條訊息之前已經記過，唔重複入帳。", "This message was already recorded — not added again.")
        case .ignored(let reason):
            // Round21：reason 本身已有句號（儲存失敗訊息）就唔好
            // 再加，唔好出「。。」／「..」。
            let needsPeriod = !reason.hasSuffix("。") && !reason.hasSuffix(".")
            return AppLanguage.text("冇入帳：", "Not added: ") + reason
                + (needsPeriod ? AppLanguage.text("。", ".") : "")
        }
    }
}

/// Round7：待確認隊列排序。以前跟 @Query 嘅 createdAt 倒序（最新行先），
/// 主頁只顯示頭 2 筆，新交易不斷入嚟嗰陣舊待確認永遠唔會浮上預覽，
/// 補登舊日期嘅捷徑交易一入嚟就沉底。隊列改 FIFO：最舊行先，
/// 同一時間用 fingerprint 做 deterministic tie-break；
/// 順手擋走已確認／垃圾桶，唔靠呼叫方篩得啱。
/// Round24：確認嗰陣學唔學商戶規則。轉賬對手唔可以學做
/// 消費分類／戶口（編輯器一早有呢個守衛，待確認逐筆／批次／
/// Widget 確認以前冇：確認八達通增值會學「八達通→交通|信用卡」，
/// 之後八達通消費入錯戶口）。收入照學（糧／退款商戶分類有用）。
enum ConfirmLearningPolicy {
    static func shouldLearn(direction: TransactionDirection) -> Bool {
        direction != .transfer
    }
}

/// Round37：合併繼承已確認嘅守衛。candidate 已確認（信任商戶
/// 自動確認）唔可以順手將標咗「請核對」嘅 existing 一齊確認兼
/// 清走核對標記——existing 標記可能係金額欄位唔一致嗰種，商戶
/// 升級都唔代表嗰個疑點解咗。existing 本身冇標記先可以繼承。
enum MergeConfirmPolicy {
    static func canInheritConfirmed(
        existingNeedsReview: Bool,
        candidateStatus: TransactionStatus,
        candidateNeedsReview: Bool
    ) -> Bool {
        !existingNeedsReview
            && candidateStatus == .confirmed
            && !candidateNeedsReview
    }
}

enum PendingQueue {
    /// Round37：逐筆確認守衛。以前 confirmTransaction 唔查狀態，
    /// 連撳兩次／widget 排隊同主頁同時確認／略過之後舊行再撳確認，
    /// 已確認／已掉垃圾桶嗰筆會再學一次商戶規則、再計回贈、
    /// 垃圾桶嗰筆仲會俾改做已確認（狀態同垃圾桶自相矛盾）。
    static func canConfirm(status: TransactionStatus, isTrashed: Bool) -> Bool {
        status == .pending && !isTrashed
    }

    static func ordered(_ transactions: [LedgerTransaction]) -> [LedgerTransaction] {
        transactions
            .filter { $0.status == .pending && !$0.isTrashed }
            .sorted {
                // Round77 fuzz5：NaN／inf 日期（損壞還原）同任何
                // 日期比較都係 false，排序次序唔確定，隊列
                // 預覽忽前忽後。有限日期行先，壞日期沉底再用
                // fingerprint 定序。
                let firstFinite = $0.createdAt.timeIntervalSince1970.isFinite
                let secondFinite = $1.createdAt.timeIntervalSince1970.isFinite
                if firstFinite != secondFinite { return firstFinite }
                if firstFinite, $0.createdAt != $1.createdAt {
                    return $0.createdAt < $1.createdAt
                }
                return $0.fingerprint < $1.fingerprint
            }
    }

    /// Logic round2：批次確認只揀唔使核對（needsReview == false）
    /// 嘅待確認交易，FIFO 次序同 ordered 一致。標咗「請核對」嘅
    /// 一律留低逐筆睇——批次確認唔可以順手將唔肯定嘅交易入帳。
    /// 已確認／垃圾桶照 ordered 擋走，唔靠呼叫方篩得啱。
    static func batchConfirmable(_ transactions: [LedgerTransaction]) -> [LedgerTransaction] {
        ordered(transactions).filter { !$0.needsReview }
    }
}

/// Round25：搜尋／篩選共用正規化。以前帳目搜尋用
/// localizedCaseInsensitiveContains 原字串直比：貼上帶頭尾空格、
/// 打多個關鍵字（「麥當勞 餐飲」）、全形英文（ＭＴＲ，銀行訊息常見）、
/// 重音字（cafe 搵 Café）全部搵唔到；分類／戶口／標籤儲存係中文、
/// 英文介面顯示英文名，照畫面打英文亦搵唔到。商戶規則搜尋同
/// 訂閱目錄搜尋又各自一套 lowercased().contains，行為唔一致。
/// 統一：case／diacritic／width folding + 空白分詞逐個 AND 比對。
enum LedgerSearch {
    /// Overnight round26：簡體／異體字 folding。case／diacritic／
    /// width folding 唔處理簡繁——打「现金／银行／转账／麦当劳／
    /// 餐饮」搵唔到存做繁體嘅戶口／方向／商戶／分類，香港慣用
    /// 寫法「轉賬」亦同方向標籤「轉帳」對唔上。呢度加一張常用
    /// 財務／生活字對照（簡體→繁體，賬→帳、臺→台等異體統一），
    /// 只用喺搜尋／身份比對，唔改儲存同顯示名。歧義字（干／
    /// 发／里／面）唔入表，免合併唔同意思嘅標籤。
    private static let simplifiedToTraditional: [Character: Character] = [
        "现": "現", "银": "銀", "账": "帳", "賬": "帳", "转": "轉",
        "麦": "麥", "当": "當", "劳": "勞", "饮": "飲", "购": "購",
        "娱": "娛", "乐": "樂", "医": "醫", "疗": "療", "学": "學",
        "习": "習", "费": "費", "订": "訂", "阅": "閱", "个": "個",
        "户": "戶", "储": "儲", "达": "達", "宝": "寶", "贷": "貸",
        "还": "還", "汇": "匯", "币": "幣", "韩": "韓", "国": "國",
        "湾": "灣", "臺": "台", "饭": "飯", "厅": "廳", "馆": "館",
        "场": "場", "饰": "飾", "杂": "雜", "电": "電", "险": "險",
        "运": "運", "动": "動", "游": "遊", "机": "機", "话": "話",
        "网": "網", "络": "絡", "宽": "寬", "频": "頻", "卫": "衛",
        "纸": "紙", "药": "藥", "宠": "寵", "猫": "貓", "儿": "兒",
        "书": "書", "报": "報", "软": "軟", "戏": "戲", "视": "視",
        "会": "會", "员": "員", "优": "優", "卖": "賣", "递": "遞",
        "丰": "豐", "邮": "郵", "记": "記", "录": "錄", "单": "單",
        "结": "結", "余": "餘", "额": "額", "奖": "獎", "红": "紅",
        "补": "補", "贴": "貼", "欧": "歐", "镑": "鎊", "门": "門",
        "东": "東", "亚": "亞", "农": "農", "业": "業", "货": "貨",
        "债": "債", "马": "馬", "来": "來", "宾": "賓", "么": "麼",
        "这": "這", "们": "們", "为": "為", "与": "與", "对": "對",
        "时": "時", "间": "間", "过": "過", "进": "進", "远": "遠",
        "选": "選", "择": "擇", "买": "買", "读": "讀", "说": "說",
        "语": "語", "认": "認", "识": "識", "谢": "謝", "请": "請",
        "问": "問", "题": "題", "点": "點", "开": "開", "关": "關",
        "闻": "聞", "听": "聽", "见": "見", "观": "觀", "览": "覽",
        "觉": "覺", "梦": "夢", "欢": "歡", "庆": "慶", "节": "節",
        "礼": "禮", "诞": "誕", "圣": "聖", "车": "車", "铁": "鐵",
        "线": "線", "桥": "橋", "岛": "島", "区": "區", "县": "縣",
        "镇": "鎮", "乡": "鄉", "楼": "樓", "层": "層", "厨": "廚",
        "厕": "廁", "阳": "陽", "阴": "陰", "云": "雲", "风": "風",
        "气": "氣", "温": "溫", "热": "熱", "凉": "涼", "湿": "濕",
        "净": "淨", "脏": "髒", "旧": "舊", "坏": "壞", "贵": "貴",
        "贱": "賤", "长": "長", "轻": "輕", "难": "難", "简": "簡",
        // Round53 fuzz3：錢包／帳單／收據／證據簡體字以前
        // 唔 folding，錢包證據同商戶身份都認唔出簡體寫法。
        "钱": "錢", "帐": "帳", "据": "據", "证": "證",
        // Overnight round61 fuzz3：常用財務／工作／生活簡體字
        // 以前唔 folding——簡體備份／匯入嘅標籤「报销／工资／
        // 税务」、戶口「众安银行」、搜尋打「兑换／投资／通讯」
        // 同繁體「報銷／工資／稅務／眾安銀行／兌換／投資／
        // 通訊」係兩個身份，結餘／篩選／搜尋全部對唔上。
        // 只入無歧義字（干／发／里／面／历／复等一簡對多繁
        // 照舊唔入，免合併唔同意思嘅標籤）。
        "资": "資", "销": "銷", "税": "稅", "兑": "兌", "换": "換",
        "讯": "訊", "产": "產", "辆": "輛", "脑": "腦", "妆": "妝",
        "护": "護", "婴": "嬰", "类": "類", "鲜": "鮮", "粮": "糧",
        "办": "辦", "议": "議", "训": "訓", "试": "試", "课": "課",
        "兴": "興", "钢": "鋼", "骑": "騎", "营": "營", "钓": "釣",
        "鱼": "魚", "摄": "攝", "画": "畫", "绘": "繪", "写": "寫",
        "译": "譯", "设": "設", "计": "計", "维": "維", "务": "務",
        "预": "預", "润": "潤", "亏": "虧", "损": "損", "担": "擔",
        "赔": "賠", "偿": "償", "养": "養", "伤": "傷", "积": "積",
        "离": "離", "职": "職", "终": "終", "丧": "喪", "调": "調",
        "绩": "績", "晋": "晉", "罚": "罰", "签": "簽", "叶": "葉",
        "烟": "煙", "轮": "輪", "队": "隊", "领": "領", "导": "導",
        "经": "經", "伙": "夥", "争": "爭", "竞": "競", "专": "專",
        "术": "術", "质": "質", "环": "環", "减": "減", "续": "續",
        "创": "創", "权": "權", "广": "廣", "应": "應", "传": "傳",
        "艺": "藝", "体": "體", "赛": "賽", "军": "軍", "联": "聯",
        "奥": "奧", "残": "殘", "价": "價", "凭": "憑", "条": "條",
        "违": "違", "责": "責", "负": "負", "财": "財", "审": "審",
        "装": "裝", "众": "眾", "赠": "贈", "满": "滿", "块": "塊",
        "链": "鏈", "数": "數", "赁": "賃", "筑": "築",
        "协": "協", "约": "約", "团": "團", "肤": "膚", "标": "標",
        "评": "評", "论": "論", "讲": "講", "访": "訪", "谈": "談",
        "验": "驗", "词": "詞", "厂": "廠", "压": "壓", "库": "庫",
        "庙": "廟", "废": "廢", "异": "異", "弃": "棄", "归": "歸",
        "彻": "徹", "径": "徑",
        // Overnight round86 fuzz4：AI 簡體問法常用字以前唔
        // folding——「待确认几笔／多少钱」嘅确／几／笔對唔上
        // 本機分支嘅待確認／幾多／幾筆，簡體問題入咗記帳
        // 模式都答唔對題。只入無歧義字。
        "确": "確", "几": "幾", "笔": "筆",
        // Overnight round85 fuzz4：香港異體字同簡體財務字
        // 以前唔 folding——滙豐（銀行正式寫法）同匯豐、
        // 樂悠咭同樂悠卡、贖回／咨询／仓库／运输／闲鱼／
        // 花呗／差饷同繁體係兩個身份，戶口結餘拆開、搜尋
        // 搵唔到。只入無歧義字（干／发／里／面照舊唔入）。
        "滙": "匯", "咭": "卡", "赎": "贖", "询": "詢",
        "仓": "倉", "输": "輸", "闲": "閒", "呗": "唄",
        "饷": "餉", "麪": "麵", "裏": "裡", "麽": "麼",
        "牀": "床", "枱": "檯", "爱": "愛", "咨": "諮",
        // Overnight round99 fuzz5：華僑銀行／螞蟻銀行簡體
        // 寫法（华侨银行／蚂蚁银行）以前唔 folding，兩個
        // 銀行同繁體名拆身份（其餘銀行簡體名一早認得）。
        "华": "華", "侨": "僑", "蚂": "螞", "蚁": "蟻",
        // Overnight round111 final fuzz：香港異體「恆生」
        // （銀行正式寫法恒生，好多人打恆）以前同「恒生」
        // 係兩個戶口身份，結餘拆開、搜尋打恒生搵唔到
        // 恆生嗰啲筆；簡體「幼儿园／开启」同理（园／启
        // 一簡對一繁，無歧義）。
        "恆": "恒", "园": "園", "启": "啟",
        // Overnight round119 fuzz3：外賣／旅行／香港地名
        // 簡體字以前唔 folding——「饿了么／飞猪／龙运／
        // 铜锣湾／将军澳／钻石山」同繁體係兩個身份，搜尋
        // 打繁體搵唔到、商戶排名／戶口結餘拆開。只入
        // 一簡對一繁無歧義字（干／发／里／面照舊唔入）。
        "饿": "餓", "携": "攜", "飞": "飛", "猪": "豬",
        "龙": "龍", "际": "際", "贸": "貿", "镜": "鏡",
        "兽": "獸", "师": "師", "图": "圖", "顶": "頂",
        "缆": "纜", "铜": "銅", "锣": "鑼", "黄": "黃",
        "将": "將", "岭": "嶺", "蓝": "藍",
        "头": "頭", "钻": "鑽", "乌": "烏", "显": "顯",
        "围": "圍", "窝": "窩", "殡": "殯", "仪": "儀",
        "灵": "靈", "坟": "墳"
    ]

    /// Overnight round42：不可見格式字元（零寬空格／連接符、
    /// 雙向控制、word joiner、BOM、soft hyphen、變體選擇符）。
    /// 由網頁／月結單貼上嘅戶口／帳本名好易黐住呢啲字元：
    /// 「現金\u{200B}」以前同「現金」係兩個戶口，結餘拆開、
    /// 自己轉俾自己守衛都繞得過；淨係零寬字元嘅名仲會變
    /// 一個睇唔到嘅戶口／帳本。身份／搜尋比對一律剝走，
    /// 儲存同顯示名唔改（canonical 寫入嗰邊另行清理）。
    static func isInvisibleFormatScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0x200B...0x200F).contains(scalar.value)
            || (0x202A...0x202E).contains(scalar.value)
            || (0x2060...0x2064).contains(scalar.value)
            || (0x2066...0x2069).contains(scalar.value)
            || (0xFE00...0xFE0F).contains(scalar.value)
            || scalar.value == 0xFEFF
            || scalar.value == 0x00AD
            // Round235：身份不可見表同通知／AI 消毒／
            // web stripInvisibleFormat 對齊——ALM
            // （061C）、CGJ（034F）、蒙古文 FVS／
            // 分隔符（180B–180F）、廢棄格式
            // （206A–206F）、Hangul／braille／
            // Khmer filler（115F／1160／3164／
            // FFA0／2800／17B4／17B5）、annotation
            // （FFF9–FFFC）、tag／變體補充
            // （E0000–E007F／E0100–E01EF）以前唔
            // 剝——sender「Mox\u{061C}」同「Mox」
            // 當唔同來源、真重複消費俾跨來源合併
            // 食咗；泛稱戶口「現金\u{FFF9}」唔認
            // 泛稱、合併唔跟實名戶口；淨 filler
            // 分類／帳本名變睇唔到嘅身份。剝走
            // 先比，儲存同顯示名唔改。
            || scalar.value == 0x061C
            || scalar.value == 0x034F
            || (0x180B...0x180F).contains(scalar.value)
            || (0x206A...0x206F).contains(scalar.value)
            || scalar.value == 0x115F
            || scalar.value == 0x1160
            || scalar.value == 0x3164
            || scalar.value == 0xFFA0
            || scalar.value == 0x2800
            || scalar.value == 0x17B4
            || scalar.value == 0x17B5
            || (0xFFF9...0xFFFC).contains(scalar.value)
            || (0xE0000...0xE007F).contains(scalar.value)
            || (0xE0100...0xE01EF).contains(scalar.value)
            // Round251：specials／keycap／format
            // controls／C1（CSV 守衛 Round247 一早
            // 認、web stripInvisibleFormat 一早剝）
            // 以前身份表唔剝——sender「Mox+FFF0」
            // 同「Mox」當唔同來源、真重複消費俾
            // 跨來源合併食咗；泛稱戶口「現金+keycap」
            // 唔認泛稱、合併唔跟實名戶口。
            || (0xFFF0...0xFFF8).contains(scalar.value)
            || scalar.value == 0x20E3
            || (0x1BCA0...0x1BCA3).contains(scalar.value)
            || (0x1D173...0x1D17A).contains(scalar.value)
            || (0x13430...0x1343F).contains(scalar.value)
            || (0x80...0x9F).contains(scalar.value)
            // Round255：noncharacters（FDD0–FDEF／
            // FFFE／FFFF 及各 plane 尾）以前唔剝——
            // sender「Mox+FDD0」同「Mox」當唔同來源、
            // 真重複俾跨來源合併食咗，泛稱戶口夾
            // noncharacter 唔認泛稱。
            || (0xFDD0...0xFDEF).contains(scalar.value)
            || (scalar.value & 0xFFFE) == 0xFFFE
// Round259：其餘 Unicode Cf 格式字元
            // （0600–0605／06DD／070F／0890–0891／
            // 08E2／110BD／110CD）以前唔剝——sender
            // 夾呢啲字元同冇夾當唔同來源、真重複俾
            // 跨來源合併食咗，CSV 公式前綴同理。
            || (0x0600...0x0605).contains(scalar.value)
            || scalar.value == 0x06DD
            || scalar.value == 0x070F
            || (0x0890...0x0891).contains(scalar.value)
            || scalar.value == 0x08E2
            || scalar.value == 0x110BD
            || scalar.value == 0x110CD
    }

    static func strippingInvisibleFormatCharacters(
        _ value: String
    ) -> String {
        guard value.unicodeScalars.contains(where: {
            isInvisibleFormatScalar($0)
        }) else { return value }
        return String(String.UnicodeScalarView(
            value.unicodeScalars.filter {
                !isInvisibleFormatScalar($0)
            }))
    }

    /// Overnight round85 fuzz4：地區數字（阿拉伯／波斯／
    /// 天城／孟加拉／泰文，同 CSV round79／Watch round83
    /// 一把尺）以前搜尋／身份唔認——打「٣٤٢٫٥٠」搵唔到
    /// 342.50、戶口名夾地區數字同 ASCII 寫法拆身份。
    /// 阿拉伯小數／千分分隔符一齊轉做 .／,。冇呢啲字
    /// 原樣回，唔逐筆砌新字串。
    static func normalizingRegionalDigits(_ value: String) -> String {
        func digitValue(_ scalar: Unicode.Scalar) -> UInt32? {
            switch scalar.value {
            case 0x0660...0x0669: return scalar.value - 0x0660
            case 0x06F0...0x06F9: return scalar.value - 0x06F0
            case 0x0966...0x096F: return scalar.value - 0x0966
            case 0x09E6...0x09EF: return scalar.value - 0x09E6
            case 0x0E50...0x0E59: return scalar.value - 0x0E50
// Round259：其餘地區數字（老撾／高棉／
            // 緬甸／藏文／蒙古文／印度各文／僧伽羅／
            // 數學／分段數字，MMK／KHR 金額日常寫法）
            // 以前認唔到——金額成行跳過／編號跌哨兵。
            case 0x0ED0...0x0ED9: return scalar.value - 0x0ED0
            case 0x17E0...0x17E9: return scalar.value - 0x17E0
            case 0x1040...0x1049: return scalar.value - 0x1040
            case 0x0F20...0x0F29: return scalar.value - 0x0F20
            case 0x1810...0x1819: return scalar.value - 0x1810
            case 0x0A66...0x0A6F: return scalar.value - 0x0A66
            case 0x0AE6...0x0AEF: return scalar.value - 0x0AE6
            case 0x0B66...0x0B6F: return scalar.value - 0x0B66
            case 0x0BE6...0x0BEF: return scalar.value - 0x0BE6
            case 0x0C66...0x0C6F: return scalar.value - 0x0C66
            case 0x0CE6...0x0CEF: return scalar.value - 0x0CE6
            case 0x0DE6...0x0DEF: return scalar.value - 0x0DE6
            case 0x1D7CE...0x1D7D7: return scalar.value - 0x1D7CE
            case 0x1D7D8...0x1D7E1: return scalar.value - 0x1D7D8
            case 0x1D7E2...0x1D7EB: return scalar.value - 0x1D7E2
            case 0x1D7EC...0x1D7F5: return scalar.value - 0x1D7EC
            case 0x1D7F6...0x1D7FF: return scalar.value - 0x1D7F6
            case 0x1FBF0...0x1FBF9: return scalar.value - 0x1FBF0
            default: return nil
            }
        }
        guard value.unicodeScalars.contains(where: {
            digitValue($0) != nil || $0.value == 0x066B
                || $0.value == 0x066C
        }) else { return value }
        var result = ""
        result.reserveCapacity(value.count)
        for scalar in value.unicodeScalars {
            if let digit = digitValue(scalar) {
                result.append(Character(
                    UnicodeScalar(0x30 + digit)!))
            } else if scalar.value == 0x066B {
                result.append(".")
            } else if scalar.value == 0x066C {
                result.append(",")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    static func normalized(_ value: String) -> String {
        let folded = normalizingRegionalDigits(
            strippingInvisibleFormatCharacters(value.folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: nil)))
        // 冇簡體／異體字就原樣回，唔使逐字砌新字串。
        guard folded.contains(where: {
            simplifiedToTraditional[$0] != nil
        }) else { return folded }
        return String(folded.map { simplifiedToTraditional[$0] ?? $0 })
    }

    /// 查詢分詞：空白（連全形空格、換行）分隔；標籤慣用嘅
    /// 開頭「#」剝走（打 #旅行 同打旅行一樣）。
    static func tokens(_ query: String) -> [String] {
        // Overnight round85 fuzz4：頓號／分號／直線都係
        // 用戶貼上多詞搜尋嘅分隔符（「麥當勞、餐飲」以前
        // 成個 token 搵唔到）；逗號唔切，金額千分位要用。
        // 重複 token 去重——貼上重複幾千次以前逐筆交易
        // 逐個 token 重掃 haystack，結果唔變但卡死列表。
        // Overnight round99 fuzz5：全形逗號／句號／中點
        // （「麥當勞，餐飲」「麥當勞。餐飲」「麥當勞·餐飲」）
        // 一樣係貼上分隔符，以前成個 token 搵唔到；半形
        // 逗號照舊唔切（千分位），斜線／加號／& 係商戶名
        // 一部分（H&M）都唔切。
        var seen: Set<String> = []
        return query
            .components(separatedBy: CharacterSet
                .whitespacesAndNewlines
                .union(CharacterSet(
                    charactersIn: "、；;｜|，。·・")))
            .compactMap { raw -> String? in
                var token = raw
                while token.hasPrefix("#") || token.hasPrefix("＃") {
                    token.removeFirst()
                }
                let normalizedToken = normalized(token)
                guard !normalizedToken.isEmpty,
                      seen.insert(normalizedToken).inserted
                else { return nil }
                return normalizedToken
            }
    }

    /// 空查詢（包括淨係空格）= 冇搜尋，全部中。
    static func isActive(_ query: String) -> Bool {
        !tokens(query).isEmpty
    }

    /// ContinuousRound8：標點唔敏感嘅第二重比對。以前
    /// 「mcdonalds」搵唔到 "McDonald's"、「7eleven」搵唔到
    /// 「7-Eleven」、「hm」搵唔到 "H&M"、「$342」搵唔到
    /// 「HKD 342.50」——商戶名標點用戶好少打足。剝走標點
    /// （保留小數點／逗號，金額「342.5」唔會變「3425」亂中）
    /// 再比一次；原字串比對照舊行先，唔收窄現有結果。
    static func punctuationStripped(_ value: String) -> String {
        String(value.filter { character in
            character.isLetter || character.isNumber
                || character == "." || character == ","
                || character == " "
        })
    }

    /// 每個詞都要喺欄位集合入面搵到（可以分佈喺唔同欄位，
    /// 例如「麥當勞 餐飲」商戶中一個、分類中另一個）。
    static func matches(query: String, fields: [String]) -> Bool {
        matches(tokens: tokens(query), fields: fields)
    }

    /// Overnight round27：token 預算版。LedgerFilter 逐筆 call
    /// matches(query:) 嗰陣，以前每筆都重新分詞＋folding 查詢
    /// 字串（10k 筆搜尋 = 10k 次同一查詢正規化）。呼叫方計
    /// 一次 tokens 傳入，結果同 matches(query:) 完全一致。
    static func matches(tokens queryTokens: [String],
                        fields: [String]) -> Bool {
        if queryTokens.isEmpty { return true }
        let haystack = normalized(fields.joined(separator: " "))
        let strippedHaystack = punctuationStripped(haystack)
        return queryTokens.allSatisfy { token in
            if haystack.contains(token) { return true }
            // Overnight round85 fuzz4：帶貨幣符號嘅 token
            // （$1000／€342.50）唔可以用標點剝除後備——
            // 剝走符號剩返裸金額，任何幣別都中，round85
            // 金額標記跟幣別嘅限制俾繞過。符號要 exact 中
            // （欄位一早有相符幣別嘅符號寫法）。
            if token.contains(where: {
                "$¥￥€£₩฿₹₱₫".contains($0)
            }) {
                return false
            }
            let strippedToken = punctuationStripped(token)
            return !strippedToken.isEmpty
                && strippedHaystack.contains(strippedToken)
        }
    }

    /// 等值比對嘅身份 key（trim＋folding）。篩選嗰陣目標值
    /// 計一次，逐筆只計自己嗰邊，唔好兩邊都逐筆 folding。
    static func identityKey(_ value: String) -> String {
        normalized(value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 篩選等值比對同搜尋同一套 folding：匯入戶口大小寫／全形
    /// 變體（"mox" vs "Mox"）揀一個要包埋另一個。
    static func equal(_ lhs: String, _ rhs: String) -> Bool {
        normalized(lhs.trimmingCharacters(in: .whitespacesAndNewlines))
            == normalized(rhs.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 畫面顯示緊嘅分類名：自訂名 trim 完唔空先用自訂。
    /// Overnight round11：還原／匯入帶嚟全空格 customCategoryName
    /// 嗰陣，以前顯示分類變空白，分類篩選揀邊個都唔中嗰筆，
    /// 篩選選單仲多一行空白選項。搜尋／篩選／選項共用呢度。
    static func displayedCategory(customCategoryName: String,
                                  categoryRaw: String) -> String {
        let custom = normalizedCustomCategoryName(customCategoryName)
        if !custom.isEmpty { return custom }
        // Overnight round45：categoryRaw 本身空／全空格／淨
        // 零寬字元（損壞備份）嗰陣以前顯示空白分類，統計
        // 歸「其他」但行標籤係空，兩邊對唔上。實質空白就
        // 顯示返歸屬嗰個內置分類名（.other）。
        let raw = categoryRaw
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if strippingInvisibleFormatCharacters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty {
            return ExpenseCategory.other.rawValue
        }
        return categoryRaw
    }

    /// 寫入前正規化自訂分類名：trim 前後空白，全空格當冇自訂
    /// 分類（round16：編輯儲存／備份還原／合併／定期產生
    /// 以前原樣寫入，全空格名一路留喺庫入面顯示空白）。
    /// 自訂分類建立嗰陣本身有 trim，padded 名只嚟自還原／
    /// 匯入，trim 唔會改到用戶真名。
    static func normalizedCustomCategoryName(_ name: String) -> String {
        let trimmed = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Overnight round45：淨零寬／格式字元嘅自訂名同全空格
        // 一樣當冇自訂分類（round42 戶口／帳本修咗，分類漏咗）
        // ——以前顯示一個睇唔到嘅分類名、學習規則又入唔到。
        // 有實質內容就原樣保留，emoji ZWJ／變體選擇符唔剝，
        // 免得組合 emoji 散開。
        if strippingInvisibleFormatCharacters(trimmed)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty {
            return ""
        }
        return trimmed
    }

    /// 一筆交易可搜尋欄位。分類用顯示嗰個（自訂優先）＋中英兩名，
    /// 戶口連轉賬目的地，標籤連「#標籤」寫法。金額只喺冇隱藏
    /// 結餘嗰陣先入欄位——隱藏緊嗰陣用金額搜尋會洩露邊筆係邊個數。
    static func fields(for transaction: LedgerTransaction,
                       tags: [String],
                       includeAmount: Bool) -> [String] {
        let displayedCategory = displayedCategory(
            customCategoryName: transaction.customCategoryName,
            categoryRaw: transaction.categoryRaw)
        // ContinuousRound8：中英兩邊對稱＋戶口別名正規名＋商戶
        // 中英別名。以前戶口存 "Octopus" 打「八達通」搵唔到、
        // 商戶存 "McDonald's" 打「麥當勞」（同反過嚟）都搵唔到，
        // 但疑似重複偵測一早認得係同一商戶。底層分類（自訂分類
        // 背後嘅 categoryRaw）都入欄位，篩選就照舊只跟顯示分類。
        var fields = [
            transaction.merchant,
            transaction.note,
            transaction.accountName,
            DisplayNames.english(transaction.accountName),
            DisplayNames.chinese(transaction.accountName),
            AccountBalanceCalculator.canonicalAccountName(
                transaction.accountName),
            displayedCategory,
            DisplayNames.english(displayedCategory),
            DisplayNames.chinese(displayedCategory),
            transaction.categoryRaw,
            DisplayNames.english(transaction.categoryRaw),
            DisplayNames.chinese(transaction.categoryRaw),
            transaction.direction.label,
            // 方向英文名唔靠介面語言：中文介面打 expense 都要中。
            ["支出": "Expense", "收入": "Income", "轉帳": "Transfer"][transaction.direction.label] ?? "",
            transaction.currencyCode,
        ]
        // Overnight round11：目的地戶口只係轉賬先有意思（round10
        // 結餘／戶口詳情已跟方向）。支出／收入留低嘅舊目的地
        // （匯入／還原／改方向）以前搜目的地戶口名都中，同戶口頁
        // 對唔上——嗰筆根本唔屬於嗰個戶口。
        // 目的地空 = 轉出外部，唔入欄位：canonicalAccountName("")
        // 係現金，入咗會令轉出外部搜「現金」都中。
        if transaction.direction == .transfer,
           !AccountBalanceCalculator.isBlankAccountName(
               transaction.destinationAccount) {
            fields.append(transaction.destinationAccount)
            fields.append(DisplayNames.english(transaction.destinationAccount))
            fields.append(DisplayNames.chinese(transaction.destinationAccount))
            fields.append(AccountBalanceCalculator.canonicalAccountName(
                transaction.destinationAccount))
            fields.append(contentsOf: AccountBalanceCalculator
                .accountSearchAliases(
                    for: transaction.destinationAccount))
        }
        // Overnight round85 fuzz4：銀行戶口中英全名別名
        // （HSBC／匯豐銀行／Hang Seng Bank Limited）同
        // 結餘身份同一把尺——存 HSBC 打「匯豐」以前搵唔到，
        // 篩選／結餘合併咗搜尋又拆開。
        fields.append(contentsOf: AccountBalanceCalculator
            .accountSearchAliases(for: transaction.accountName))
        fields.append(contentsOf:
            DuplicateDetector.searchAliasFields(for: transaction.merchant))
        for tag in tags {
            fields.append(tag)
            fields.append("#" + tag)
            fields.append(DisplayNames.english(tag))
            fields.append(DisplayNames.chinese(tag))
        }
        if includeAmount {
            // 「342」「342.5」「342.50」都中：原格式＋去尾零寫法。
            let formatted = LedgerTransaction.format(
                amountMinor: transaction.amountMinor,
                currencyCode: transaction.currencyCode)
            fields.append(formatted)
            fields.append(formatted.replacingOccurrences(of: ",", with: ""))
            // ContinuousRound8：「$342.50」／「HK$342.50」／
            // 「342.50元」係香港人打金額嘅慣用寫法，以前得
            // 「HKD 342.50」同裸數字中。
            // Overnight round85 fuzz4：貨幣標記要跟返交易
            // 幣別——以前任何幣別都加 HK$／$／元／蚊欄位，
            // JPY 1,000 搜「HK$1000／1000蚊」都中、EUR 搜
            // 「$342」都中，同 round61 港幣只限 HKD、
            // round82 蚊只認港幣同一把尺。貨幣代碼用
            // normalizedCode（全形「ＨＫＤ」／夾零寬／
            // 小寫以前 numericText 剝唔走前綴、港幣欄位
            // 又出唔到）。外幣符號／中文名（US$／¥／€／
            // 美元／日圓）以前搜唔到，一併補齊。
            let code = CurrencyMinorUnits.normalizedCode(
                transaction.currencyCode)
            let numericText = code.isEmpty
                ? formatted.trimmingCharacters(
                    in: .whitespacesAndNewlines)
                : String(formatted.dropFirst(code.count + 1))
            let compactNumeric = numericText
                .replacingOccurrences(of: ",", with: "")
            let dollarCurrencies: Set<String> = [
                "HKD", "USD", "SGD", "AUD", "CAD", "TWD",
                "NZD", "MOP"
            ]
            if dollarCurrencies.contains(code) {
                fields.append("$" + numericText)
                fields.append("$" + compactNumeric)
            }
            // Round135：dollars／dollar 只跟 USD（同 web
            // Round109 一把尺）——以前所有美元系貨幣都入
            // dollars 欄位，HKD／TWD 搜「342 dollars」都中，
            // 同金額標記跟幣別嘅約定打架。單數 dollar 一併補。
            if code == "USD" {
                fields.append(numericText + " dollars")
                fields.append(compactNumeric + " dollars")
                fields.append(numericText + " dollar")
                fields.append(compactNumeric + " dollar")
            }
            // Round107：英文貨幣單位後綴（yen／won／
            // baht／euros／pounds）同理跟幣別入欄位，
            // 唔好任何幣別都中。
            // Round135：單數寫法（1 euro／1 pound）一併入，
            // 以前得複數 euros／pounds，搜「1 euro」搵唔到。
            let englishUnitMarkers: [String: [String]] = [
                "JPY": ["yen"], "KRW": ["won"], "THB": ["baht"],
                "EUR": ["euros", "euro"], "GBP": ["pounds", "pound"],
                "CNY": ["yuan"], "MYR": ["ringgit"]
            ]
            for unit in englishUnitMarkers[code] ?? [] {
                fields.append(numericText + " " + unit)
                fields.append(compactNumeric + " " + unit)
            }
            // 符號標記：相符幣別先入，唔好 ¥ 中晒日圓同
            // 人民幣以外嘅交易（¥ 本身兩幣共用，照舊兩邊入）。
            let symbolMarkers: [String: [String]] = [
                "HKD": ["HK$"], "USD": ["US$"], "TWD": ["NT$"],
                "SGD": ["S$"], "AUD": ["A$", "AU$"],
                "CAD": ["C$", "CA$"], "NZD": ["NZ$"],
                "JPY": ["¥", "JP¥"], "CNY": ["¥", "CN¥", "RMB"],
                "EUR": ["€"], "GBP": ["£"], "KRW": ["₩"],
                "THB": ["฿"], "INR": ["₹"], "PHP": ["₱"],
                "VND": ["₫"], "MYR": ["RM"]
            ]
            for marker in symbolMarkers[code] ?? [] {
                fields.append(marker + numericText)
                fields.append(marker + compactNumeric)
            }
            // 中文貨幣名黐住金額（港幣342.50／342.50美元）。
            // Overnight round99 fuzz5：港紙／美紙係香港
            // 口語貨幣名，搜「港紙342.50」以前搵唔到。
            let chineseMarkers: [String: [String]] = [
                "HKD": ["港幣", "港元", "港紙"],
                "USD": ["美元", "美金", "美紙"],
                "JPY": ["日圓", "日元"], "CNY": ["人民幣"],
                "EUR": ["歐元"], "GBP": ["英鎊"],
                "KRW": ["韓元", "韓幣"], "THB": ["泰銖", "泰幣"],
                "TWD": ["台幣", "新台幣"], "MOP": ["澳門幣"],
                "AUD": ["澳元", "澳幣"], "CAD": ["加元", "加幣"],
                "SGD": ["新加坡元", "坡幣"], "NZD": ["紐元"],
                "MYR": ["馬幣", "令吉"], "PHP": ["披索"],
                "INR": ["盧比"], "VND": ["越南盾"],
                "IDR": ["印尼盾"], "CHF": ["瑞士法郎"]
            ]
            for marker in chineseMarkers[code] ?? [] {
                fields.append(marker + numericText)
                fields.append(marker + compactNumeric)
                fields.append(numericText + marker)
                fields.append(compactNumeric + marker)
            }
            // Overnight round61 fuzz3：金額黐住貨幣寫法
            // （HKD342.50／342.50HKD）；「342蚊」照舊唔中
            // 342.50（欄位係 342.50蚊，唔係 342蚊）。
            if code == "HKD" {
                fields.append(numericText + "蚊")
                fields.append(compactNumeric + "蚊")
            }
            if ["HKD", "CNY", "TWD", "MOP"].contains(code) {
                fields.append(numericText + "元")
                fields.append(compactNumeric + "元")
            }
            if !code.isEmpty {
                fields.append(code + numericText)
                fields.append(code + compactNumeric)
                fields.append(numericText + code)
                fields.append(compactNumeric + code)
            }
            let major = transaction.amountMajor
            if major == major.rounded() && major < 9_000_000_000_000_000 {
                fields.append(String(Int(major)))
                if ["HKD", "CNY", "TWD", "MOP"].contains(code) {
                    fields.append(String(Int(major)) + "元")
                }
                if code == "HKD" {
                    fields.append(String(Int(major)) + "蚊")
                }
            }
        }
        return fields
    }
}

/// Round135：帳目月份導航上限。以前下個月掣喺 monthOffset>=0
/// 就停用、開頁自動跳月又 min(0,...)——未來日期已確認交易
/// （預約入帳／匯入未來月結單／定期產生）喺帳目頁永遠去唔到
/// 嗰個月，搜尋又只睇顯示緊嗰個月，成筆好似唔見咗。web 一早
/// 俾去到最新交易月份，app 跟返：上限 = 最新交易月份（最少
/// 今個月），唔俾去冇數據嘅未來月份。
enum LedgerMonthNavigation {
    static func maxMonthOffset(latestTransactionDate: Date?,
                               now: Date = Date()) -> Int {
        guard let latestTransactionDate else { return 0 }
        return max(0, LedgerFormat.monthsBetween(
            now, latestTransactionDate))
    }

    static func clamped(_ offset: Int, maxOffset: Int) -> Int {
        // Round182 fuzz：以前只有上限冇下限——offset 去到
        // -99999 嗰陣 month(byAdding:) 夾 ±12000 顯示照舊，
        // 但導航狀態卡死，撳下個月要撳返幾萬次先郁。
        // 同 web changeMonth／normalize -12000 一把尺。
        max(-12000, min(offset, max(0, maxOffset)))
    }
}

/// Round25：帳目列表篩選抽做純函數（以前 inline 喺 ContentView，
/// 冇得測）。「全部」= 唔篩嗰一維。
/// Round136 效能：篩選選項合併（分類／標籤共用）。
/// 以前帳目頁 body 入面逐筆交易對成份 options 做
/// LedgerSearch.equal（兩邊都 folding）——50k 筆 ×
/// 幾十個選項 × 每次 render 係百萬級 folding。
/// 而家身份 key 入 Set、原字串 cache：base 原樣保留
/// （連入面既有重複都唔郁，同舊版一致），observed
/// 按第一次出現次序補入未見過嘅身份，current（現行
/// 篩選值）未見過都補尾。空字串 observed 跳過
/// （同舊分類路徑一致；標籤本身已清洗唔會空）。
enum LedgerFilterOptions {
    static func merged(
        base: [String],
        observed: [String],
        current: String?
    ) -> [String] {
        var options = base
        var seenIdentities = Set(base.map {
            LedgerSearch.identityKey($0)
        })
        var identityCache: [String: String] = [:]
        func identity(of name: String) -> String {
            if let cached = identityCache[name] { return cached }
            let key = LedgerSearch.identityKey(name)
            identityCache[name] = key
            return key
        }
        for name in observed where !name.isEmpty {
            if seenIdentities.insert(identity(of: name)).inserted {
                options.append(name)
            }
        }
        if let current = current,
           seenIdentities.insert(identity(of: current)).inserted {
            options.append(current)
        }
        return options
    }
}

enum LedgerFilter {
    static let all = "全部"

    /// Overnight round85 fuzz4：「全部」寫法變體（padded／
    /// 全形／All／空）以前 exact 對唔上，isFiltering 當
    /// 篩緊、apply 又逐維篩到一筆都冇——篩選狀態只要
    /// 經還原／手改／英文介面寫法入嚟就成個列表空白。
    /// 方向標籤同理認轉賬／Transfer／expense 變體。
    static func isAll(_ value: String) -> Bool {
        // Overnight round99 fuzz5：「所有」／「不限」／
        // 「任何」／英文 "All categories" 呢類寫法（還原／
        // 手改篩選狀態）以前當真篩選，逐維篩到一筆都冇。
        // Overnight round107 final fuzz：「全部戶口／
        // 所有分類／any／冇篩選」呢類寫法以前當真篩選，
        // 逐維篩到一筆都冇。
        ["", "全部", "all", "所有", "不限", "任何",
         "all categories", "all accounts", "all tags",
         "all directions",
         "全部戶口", "全部帳戶", "全部標籤", "全部方向",
         "全部類別", "全部顯示", "所有戶口", "所有分類",
         "所有帳戶", "不限分類", "不限戶口",
         "any", "any category", "any account",
         "everything", "無篩選", "冇篩選", "不篩選"].contains(
            LedgerSearch.identityKey(value))
    }

    static func canonicalDirectionLabel(
        _ value: String
    ) -> String? {
        switch LedgerSearch.identityKey(value) {
        // Overnight round99 fuzz5：扣賬／入賬係香港銀行
        // 慣用方向寫法，以前認唔到篩到一筆都冇。
        // debit／credit 唔估（信用卡語境意思相反）。
        // Overnight round107 final fuzz：outgoing／
        // incoming／轉出／轉入方向寫法以前認唔到，
        // 篩到一筆都冇。
        case "支出", "扣賬", "扣帳", "expense", "expenses",
             "outgoing", "spending":
            return TransactionDirection.expense.label
        case "收入", "入賬", "入帳", "income", "incomes",
             "incoming", "earnings":
            return TransactionDirection.income.label
        case "轉帳", "轉賬", "transfer", "transfers",
             "轉出", "轉入":
            return TransactionDirection.transfer.label
        default:
            return nil
        }
    }

    static func isFiltering(searchText: String,
                            category: String,
                            account: String,
                            directionLabel: String,
                            tag: String) -> Bool {
        LedgerSearch.isActive(searchText)
            || !isAll(category) || !isAll(account)
            || !isAll(directionLabel) || !isAll(tag)
    }

    static func apply(_ transactions: [LedgerTransaction],
                      searchText: String,
                      category: String,
                      account: String,
                      directionLabel: String,
                      tag: String,
                      tagsFor: (LedgerTransaction) -> [String],
                      includeAmount: Bool) -> [LedgerTransaction] {
        // Overnight round27（10k 效能）：查詢 token、分類／標籤
        // 身份 key 全部計一次。以前逐筆重新分詞查詢、兩邊一齊
        // folding、tagsFor 仲 call 兩次（標籤篩選＋搜尋欄位）。
        let queryTokens = LedgerSearch.tokens(searchText)
        let categoryKey = isAll(category)
            ? nil : LedgerSearch.identityKey(category)
        // Overnight round99 fuzz5：標籤篩選值帶「#」前綴
        // （"#旅行"／全形＃，還原／手改狀態）以前同存儲
        // 標籤「旅行」對唔上，篩到一筆都冇；搜尋一早剝
        // #，篩選漏咗。兩邊一齊剝。
        func tagIdentityKey(_ value: String) -> String {
            var key = LedgerSearch.identityKey(value)
            while key.hasPrefix("#") { key.removeFirst() }
            return key
        }
        let tagKey = isAll(tag) ? nil : tagIdentityKey(tag)
        let accountFilter = isAll(account) ? nil : account
        // 認唔到嘅方向寫法照舊 exact 比（唔估），認得嘅
        // 變體先正規化做 label。
        let directionFilter = isAll(directionLabel)
            ? nil
            : (canonicalDirectionLabel(directionLabel)
                ?? directionLabel)
        return transactions.filter { transaction in
            if let categoryKey {
                // 跟畫面顯示嘅分類（自訂優先）：以前 raw 同自訂任一
                // 中都算，一筆顯示「寵物」嘅交易篩「其他」都會出。
                let displayed = LedgerSearch.displayedCategory(
                    customCategoryName: transaction.customCategoryName,
                    categoryRaw: transaction.categoryRaw)
                // Overnight round99 fuzz5：分類篩選值係英文
                // 名（"Dining"，英文介面／還原狀態）以前同
                // 顯示中文名對唔上篩到一筆都冇；搜尋一早
                // 中英兩邊都中，篩選漏咗。
                if LedgerSearch.identityKey(displayed) != categoryKey
                    && LedgerSearch.identityKey(
                        DisplayNames.english(displayed))
                        != categoryKey
                    && LedgerSearch.identityKey(
                        DisplayNames.chinese(displayed))
                        != categoryKey {
                    return false
                }
            }
            if let account = accountFilter {
                // 轉賬兩邊戶口都算：篩八達通要見到增值入八達通嗰筆。
                // ContinuousRound8：跟戶口身份比對——篩「現金」
                // 要包埋存做 "Cash" 嘅交易、篩「Mox」包埋 "mox"，
                // 同戶口頁結餘合併一致，唔好篩選總額少過結餘行。
                // 空戶口名當現金（模型預設，結餘嗰邊都係咁計）。
                let sourceMatches = AccountBalanceCalculator
                    .isBlankAccountName(transaction.accountName)
                    ? AccountBalanceCalculator.matchesAccount("現金", account)
                    : AccountBalanceCalculator.matchesAccount(
                        transaction.accountName, account)
                // Overnight round11：目的地只計轉賬（同搜尋欄位、
                // round10 戶口歸屬一致）；支出留低嘅舊目的地唔可以
                // 令嗰筆出現喺目的地戶口嘅篩選結果入面。
                // 目的地空 = 外部，唔當現金（matchesAccount("") 會
                // canonical 做現金，篩現金會包埋轉出外部嗰啲）。
                let destinationMatches = transaction.direction == .transfer
                    && !AccountBalanceCalculator.isBlankAccountName(
                        transaction.destinationAccount)
                    && AccountBalanceCalculator.matchesAccount(
                        transaction.destinationAccount, account)
                if !sourceMatches && !destinationMatches {
                    return false
                }
            }
            if let directionFilter,
               transaction.direction.label != directionFilter {
                return false
            }
            // 標籤只攞一次，標籤篩選同搜尋欄位共用。
            var cachedTags: [String]? = nil
            func tags() -> [String] {
                if let cachedTags { return cachedTags }
                let value = tagsFor(transaction)
                cachedTags = value
                return value
            }
            if let tagKey,
               !tags().contains(where: {
                   tagIdentityKey($0) == tagKey
               }) {
                return false
            }
            if !queryTokens.isEmpty
                && !LedgerSearch.matches(
                    tokens: queryTokens,
                    fields: LedgerSearch.fields(
                        for: transaction, tags: tags(),
                        includeAmount: includeAmount)) {
                return false
            }
            return true
        }
    }
}

/// OvernightD：exact fingerprint 去重嘅時間窗。
///
/// 以前同 fingerprint 嘅紀錄（連垃圾桶）永久擋住重入：銀行通知
/// 唔帶時間／結餘嗰陣（例如固定格式「Mox 卡消費 HK$68.00 麥當勞」），
/// 下星期再買同一樣嘢、通知文字一模一樣，就永遠入唔到。
/// 而家只喺 24 小時窗內先當 exact duplicate（唔用 48 小時）：
/// - 同一通知重複觸發／捷徑重跑／銀行延遲重送通常係幾分鐘至
///   幾小時內，24 小時已經好寬裕；
/// - 固定格式通知嘅真・重複消費係日日發生（港鐵車費、咖啡），
///   隔約 24 小時再嚟一模一樣嘅文字，較可能係新一筆。48 小時
///   窗會連續食咗第二、第三日嗰啲，先至放行。
/// - 誤判代價唔對稱：窗太短最多入多一筆待確認（用戶睇到、
///   忽略得），窗太長係靜默食咗真交易（用戶唔知）。寧短勿長。
/// 垃圾桶紀錄用 trashedAt 計窗（唔係 createdAt）：用戶啱啱忽略
/// 咗一筆，自動化即刻重觸發唔可以即刻復活；忽略咗超過 24 小時
/// 之後相同文字再嚟，就當新交易俾佢入（或者用戶可以喺垃圾桶
/// 3 日 purge 之前還原原本嗰筆）。
/// 注意：捷徑路徑 candidate createdAt 係通知日期嗰陣，同一事件
/// 重觸發嘅事件日期相同、差 0，幾耐之後重觸發都仍然擋——嗰種
/// 係同一筆，唔係新消費，擋得啱。
enum CaptureFingerprintWindow {
    static let window: TimeInterval = 24 * 3600

    static func blocks(
        existingCreatedAt: Date,
        existingTrashedAt: Date?,
        existingIsTrashed: Bool,
        candidateCreatedAt: Date,
        now: Date = Date(),
        windowSeconds: TimeInterval = 24 * 3600
    ) -> Bool {
        // Round129：垃圾桶嗰筆係「同一事件」嗰陣（candidate
        // 帶住通知日期、同 existing 事件日期喺窗內）幾耐之後
        // 重觸發都要擋——以前垃圾桶分支淨睇 trashedAt 距今，
        // 忽略咗超過 24 小時，同一 dated 事件俾自動化重跑就
        // 復活入多一筆，同上面「差 0 幾耐都擋」嘅約定矛盾。
        // 真・新消費 candidate 日期同舊事件差超過窗，照放行。
        if existingCreatedAt.timeIntervalSince1970.isFinite,
           candidateCreatedAt.timeIntervalSince1970.isFinite,
           abs(candidateCreatedAt.timeIntervalSince(existingCreatedAt))
               <= windowSeconds {
            return true
        }
        if existingIsTrashed {
            let reference = existingTrashedAt ?? existingCreatedAt
            // Round77 fuzz5：trashedAt／createdAt 係 NaN／inf
            // （損壞還原）嗰陣差值係 NaN，<= 窗永遠 false，
            // 用戶啱啱忽略嗰筆俾重觸發即刻復活。壞日期當
            // 啱啱掉咗咁擋（同未來 trashedAt 同一道理）。
            if !reference.timeIntervalSince1970.isFinite
                || !now.timeIntervalSince1970.isFinite {
                return true
            }
            // Round53 fuzz3：trashedAt 喺未來（時鐘撥快／還原
            // 壞資料）以前 abs 差大過窗就唔擋，用戶啱啱忽略
            // 嗰筆即刻俾重觸發復活。未來 reference 一律當
            // 啱啱掉咗咁擋，窗由 reference 起計。
            return now.timeIntervalSince(reference) <= windowSeconds
        }
        // 非垃圾桶壞日期：窗計唔到，寧入多一筆待確認俾
        // 用戶忽略，都唔好永久擋住相同文字嘅真重複消費。
        guard existingCreatedAt.timeIntervalSince1970.isFinite,
              candidateCreatedAt.timeIntervalSince1970.isFinite
        else { return false }
        return abs(candidateCreatedAt.timeIntervalSince(existingCreatedAt)) <= windowSeconds
    }

    /// 一批同 fingerprint 紀錄入面，有冇任何一筆喺窗內擋住 candidate。
    /// 窗外嘅舊紀錄唔擋，但同 fingerprint 嘅新紀錄入咗之後，
    /// 之後嘅重觸發會俾新嗰筆擋返。
    static func blocksAny(
        _ existing: [LedgerTransaction],
        candidateCreatedAt: Date,
        now: Date = Date(),
        windowSeconds: TimeInterval = 24 * 3600
    ) -> Bool {
        existing.contains {
            blocks(existingCreatedAt: $0.createdAt,
                   existingTrashedAt: $0.trashedAt,
                   existingIsTrashed: $0.isTrashed,
                   candidateCreatedAt: candidateCreatedAt,
                   now: now,
                   windowSeconds: windowSeconds)
        }
    }
}

enum TransactionImporter {

    /// 解析一條銀行訊息並入帳。必須喺 MainActor 執行（SwiftData ModelContext 唔係 Sendable）。
    @MainActor
    static func importMessage(
        _ message: String,
        sender: String? = nil,
        source: TransactionSource
    ) -> ImportOutcome {
        switch BankMessageParser.parse(message) {
        case .ignored(let reason):
            return .ignored(reason: reason)
        case .transaction(let parsed):
            let context = SharedModelContainer.shared.mainContext
            let fingerprint = parsed.fingerprint
            // v4.1.6：去重唔再排除垃圾桶——垃圾桶入面嘅紀錄都擋住重入，
            // 避免同一訊息將已刪除嘅交易重新匯入。還原唔經匯入，唔受影響。
            // OvernightD：但只擋 24 小時窗內（見 CaptureFingerprintWindow），
            // 唔再永久擋住相同文字嘅真・重複消費。
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint }
            )
            if let existing = try? context.fetch(descriptor),
               CaptureFingerprintWindow.blocksAny(existing, candidateCreatedAt: Date()) {
                return .duplicate
            }

            var finalCategory = parsed.category
            var finalDirection = parsed.direction
            var finalMerchant = parsed.merchant
            var destinationAccount = parsed.destinationAccount
            var finalAccount = parsed.accountName.isEmpty
                ? BankMessageParser.inferAccountName(sender: sender, message: message)
                : parsed.accountName
            // 寄件人補充八達通證據（例如八達通 app 內文淨係寫「增值」）：
            // 轉賬入八達通，唔俾「消費」字眼變支出；來源按證據推斷
            // （銀行自動增值／現金增值唔好寫死信用卡，Round10）。
            if BankMessageParser.isOctopusTopUp(
                merchant: finalMerchant,
                message: (sender ?? "") + " " + message) {
                finalDirection = .transfer
                if finalMerchant == BankMessageParser.unknownMerchant
                    || finalMerchant.lowercased().contains("octopus")
                    || finalMerchant.contains("八達通") {
                    finalMerchant = "八達通"
                }
                finalAccount = BankMessageParser.transferAccounts(
                    merchant: finalMerchant,
                    message: (sender ?? "") + " " + message)?.source ?? "信用卡"
                destinationAccount = "八達通"
                finalCategory = .transport
            }
            var customName = ""
            // v4.1.194：已學規則唔覆寫轉賬／付款方式商戶（八達通→餐飲）
            let _learnedOk194 = finalDirection != .transfer
                && !["八達通", "octopus", "樂悠咭", "joyyou"].contains(finalMerchant.lowercased())
            var _learnedConflict194 = false
            if _learnedOk194, let learned = FeatureStore.learned(for: finalMerchant) {
                if let learnedCategory = ExpenseCategory(rawValue: learned.categoryRaw) {
                    finalCategory = learnedCategory
                } else {
                    customName = learned.categoryRaw
                }
                // 轉賬目的地已定（八達通增值）嗰陣，唔俾商戶規則
                // 將來源戶口改返做八達通。
                if destinationAccount.isEmpty {
                    finalAccount = learned.accountName
                }
            }
            if !_learnedOk194, let _l = FeatureStore.learned(for: finalMerchant),
               ExpenseCategory(rawValue: _l.categoryRaw) != nil,
               ExpenseCategory(rawValue: _l.categoryRaw) != finalCategory {
                _learnedConflict194 = true
            }
            // v4.1.194 (r686)：擷取入隱藏戶口要待確認，唔好靜靜雞
            // 入咗淨資產唔計嘅戶口似唔見錢。
            let _hidden194 = AccountBalanceCalculator.isHiddenAccount(finalAccount)
                || (!destinationAccount.isEmpty
                    && AccountBalanceCalculator.isHiddenAccount(destinationAccount))
            // OvernightD：自動確認唔可以繞過「請核對」，亦只限支出——
            // parser 標咗唔肯定、或者方向係收入／轉賬（退款／增值
            // 判錯方向嗰種），一律入待確認俾用戶睇，信任商戶／細額
            // 門檻都唔可以直接入帳。
            let autoConfirm = FeatureStore.shouldAutoConfirm(
                merchant: finalMerchant,
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode,
                needsReview: parsed.needsReview || _learnedConflict194 || _hidden194,
                direction: finalDirection
            )
            let transaction = LedgerTransaction(
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode,
                direction: finalDirection,
                merchant: finalMerchant,
                category: finalCategory,
                cardLast4: parsed.cardLast4,
                sender: sender,
                rawMessage: message,
                fingerprint: parsed.fingerprint,
                needsReview: (parsed.needsReview || _learnedConflict194 || _hidden194) && !autoConfirm,
                source: source,
                status: autoConfirm ? .confirmed : .pending,
                accountName: finalAccount
            )
            transaction.hkdMinor = parsed.hkdMinor
            transaction.ledgerName = FeatureStore.currentLedger
            transaction.customCategoryName = customName
            transaction.destinationAccount = destinationAccount
            // OvernightD：自動確認直接入帳都要計回贈，同手動確認一致，
            // 唔好系統性少計 auto-confirm 嗰批。商戶學習就唔做——
            // 未經用戶核對嘅 parser 分類唔應該寫入規則污染之後嘅交易。
            if autoConfirm {
                transaction.cashbackMinor = CashbackHelper.cashbackMinor(for: transaction)
            }
            if let merged = TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: transaction) {
                return merged
            }
            TransactionImporter.applyRefundMatching(context: context, transaction: transaction)
            context.insert(transaction)
            do {
                try context.save()
            } catch {
                // Round21：rollback 埋已 insert 交易＋退款配對改動，
                // 唔好口講冇入帳、之後 save 又生效；訊息跟 app
                // 語言，唔拼系統原文（dialog 會加句號，呢度唔加）。
                context.rollback()
                return .ignored(reason: UserFacingError.message(.save))
            }
            NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
            NotificationHelper.notifyCapture(transaction: transaction)
            // v4.1.7：規則認唔出分類嗰陣，背景問 AI 建議分類（只傳商戶名）。
            AICategorySuggester.classifyIfNeeded(transaction: transaction)

            let amountText = LedgerTransaction.format(
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode
            )
            let summary = "\(finalDirection.localizedLabel) \(amountText)・\(finalMerchant)（\(finalCategory.rawValue)）"
            return .inserted(summary: summary, needsReview: parsed.needsReview && !autoConfirm, autoConfirmed: autoConfirm)
        }
    }
}

// MARK: - 捷徑「記錄交易」匯入（通知／錢包點卡）

extension TransactionImporter {

    /// 俾「記錄交易」App Intent 用：參數全部可選，捷徑接駁邊啲變數就用邊啲。
    /// 優先解析通知文字（Title / Subtitle / Body），解析唔到先用金額欄位直接入帳。
    /// 一律入待確認隊列，同匯入銀行訊息一致。
    @MainActor
    static func importShortcutTransaction(
        amount: String?,
        merchant: String?,
        card: String?,
        name: String?,
        app: String?,
        title: String?,
        subtitle: String?,
        body: String?,
        date: String?
    ) -> ImportOutcome {
        let amountText = cleaned(amount)
        let merchantText = cleaned(merchant)
        let cardText = cleaned(card)
        let nameText = cleaned(name)
        let appText = cleaned(app)
        let titleText = cleaned(title)
        let subtitleText = cleaned(subtitle)
        let bodyText = cleaned(body)
        let dateText = cleaned(date)

        let combinedParts = [titleText, subtitleText, bodyText].compactMap { $0 }
        let combined = combinedParts.joined(separator: "\n")
        let createdAt = parseShortcutDate(dateText) ?? Date()

        // 去重指紋：所有欄位一齊計。冇日期嗰陣加分鐘桶，
        // 避免同一商戶同一金額嘅重複消費（例如日日搭港鐵）被永久去重，
        // 同一分鐘內重複觸發就仍然會擋住。
        let dateSeed: String
        let legacyDateSeed: String
        // Round129：冇日期嗰陣上一分鐘桶（見下面 alternate）。
        var previousMinuteBucket: Int? = nil
        if let providedDate = dateText {
            // Round66 fuzz4：同一時刻唔同寫法（ISO 對 dd/MM/yyyy）
            // 以前指紋唔同，同一事件換個日期格式重觸發入多一筆
            // （round53 記錄嘅殘餘）。parse 到就用 epoch 秒做種子；
            // 舊種子（原字串）照計 legacy 指紋俾 insertPending
            // 一齊查，升級前已入帳嗰筆照擋得住重觸發。
            legacyDateSeed = providedDate
            if let parsedDate = parseShortcutDate(providedDate) {
                dateSeed = "epoch-\(Int(parsedDate.timeIntervalSince1970))"
            } else {
                dateSeed = providedDate
            }
        } else {
            // Round90 fuzz6：分鐘桶跟 createdAt 同一瞬間計。
            // 以前再 call 一次 Date()，啱啱跨分鐘嗰陣交易日期
            // 喺上一分鐘、指紋桶喺下一分鐘，同一事件即刻重觸發
            // （桶又唔同）入多一筆。
            let minuteBucket = Int(createdAt.timeIntervalSince1970 / 60)
            dateSeed = "minute-\(minuteBucket)"
            legacyDateSeed = dateSeed
            previousMinuteBucket = minuteBucket - 1
        }
        let seedFields = [
            amountText ?? "",
            merchantText ?? "",
            cardText ?? "",
            nameText ?? "",
            appText ?? "",
            titleText ?? "",
            subtitleText ?? "",
            bodyText ?? ""
        ]
        // Round77 fuzz5：新種子欄位先正規化——同一事件重觸發
        // 嗰陣金額寫法（68／68.00／HK$68）、商戶大小寫／簡繁／
        // 夾零寬、App 別名（Mox／Mox Bank）、卡寫法（****1234／
        // 1234）唔同，以前指紋唔同，同一 sender merge 又唔合，
        // 直接入多一筆。legacy 指紋照用原欄位計，升級前嗰筆
        // 照擋得住。
        let normalizedSeedFields = shortcutSeedFields(
            amount: amountText, merchant: merchantText, card: cardText,
            name: nameText, app: appText, title: titleText,
            subtitle: subtitleText, body: bodyText)
        // Round66 fuzz4：欄位用 "|" 直駁有邊界碰撞——Title="A|B"
        // Body="C" 同 Title="A" Body="B|C" 種子一模一樣，後者
        // 係另一筆通知都會俾 exact 去重擋走。新種子逐欄加長度
        // 前綴，舊種子計 legacy 指紋一齊查（見 insertPending）。
        let fingerprint = BankMessageParser.fingerprint(
            for: shortcutFingerprintSeed(
                fields: normalizedSeedFields, dateSeed: dateSeed))
        let legacyFingerprint = BankMessageParser.fingerprint(
            for: (seedFields + [legacyDateSeed]).joined(separator: "|"))
        // Round129：分鐘桶邊界——第一次觸發喺 12:00:59、
        // 自動化 12:01:00 重跑，桶唔同指紋就唔同，同一
        // sender merge 又刻意唔合，同一事件入多一筆待確認。
        // 上一分鐘桶嘅指紋（新種子＋legacy）做 alternate
        // 一齊查，insertPending 用 60 秒滑動窗擋（同同一
        // 分鐘內重觸發同一把尺，唔會食到隔分幾鐘嘅真
        // 重複消費：嗰啲同 existing 差超過 60 秒就放行）。
        let alternateFingerprints = previousMinuteBucket.map {
            Self.minuteBoundaryAlternateFingerprints(
                normalizedFields: normalizedSeedFields,
                legacyFields: seedFields,
                previousMinuteBucket: $0)
        } ?? []

        // 1. 通知文字解析到交易：用 parser 結果，商戶／戶口可以用捷徑欄位補強。
        if !combined.isEmpty {
            let detailed = BankMessageParser.parseDetailed(combined)
            switch detailed.result {
            case .transaction(let parsed):
                var finalMerchant = parsed.merchant
                if finalMerchant == BankMessageParser.unknownMerchant {
                    finalMerchant = shortcutMerchant(
                        merchant: merchantText, name: nameText,
                        title: titleText, subtitle: subtitleText, app: appText)
                }
                // 金額／商戶欄位同內文唔一致（接錯變數／內文係結餘等）：
                // 以內文為準，但標待確認俾用家核對，唔好靜靜雞揀一邊。
                // 商戶 alias（麥當勞對 MCDONALD'S HK）唔算不一致。
                var fieldMismatch = false
                if let amountText = amountText,
                   let fieldAmount = BankMessageParser.parseAmountString(amountText),
                   fieldAmount.amountMinor != parsed.amountMinor
                    || fieldAmount.currencyCode != parsed.currencyCode {
                    fieldMismatch = true
                }
                if let merchantText = merchantText,
                   BankMessageParser.isRealMerchantName(parsed.merchant),
                   BankMessageParser.isRealMerchantName(merchantText),
                   !DuplicateDetector.merchantsSimilar(merchantText, parsed.merchant) {
                    fieldMismatch = true
                }
                var finalDirection = parsed.direction
                var finalCategory = parsed.category
                var destinationAccount = parsed.destinationAccount
                let accountSeed = [appText ?? "", cardText ?? "", nameText ?? "", combined].joined(separator: " ")
                var finalAccount = parsed.accountName.isEmpty
                    ? BankMessageParser.inferAccountName(sender: appText, message: accountSeed)
                    : parsed.accountName
                // 八達通證據可能拆散喺捷徑欄位（商戶 OCL*OCTOPUS、
                // 卡 Mox、app Wallet、內文淨係寫「消費 HKD 100」）：
                // 齊埋欄位再判一次，增值一律轉賬，唔俾消費字眼贏。
                let evidenceText = [appText ?? "", cardText ?? "", merchantText ?? "",
                    nameText ?? "", combined].joined(separator: " ")
                if BankMessageParser.isOctopusTopUp(merchant: finalMerchant, message: evidenceText) {
                    finalDirection = .transfer
                    if finalMerchant == BankMessageParser.unknownMerchant
                        || finalMerchant.lowercased().contains("octopus")
                        || finalMerchant.contains("八達通") {
                        finalMerchant = "八達通"
                    }
                    finalCategory = .transport
                    finalAccount = BankMessageParser.transferAccounts(
                        merchant: finalMerchant, message: evidenceText)?.source ?? "信用卡"
                    destinationAccount = "八達通"
                }
                return insertPending(
                    createdAt: createdAt,
                    amountMinor: parsed.amountMinor,
                    currencyCode: parsed.currencyCode,
                    direction: finalDirection,
                    merchant: finalMerchant,
                    category: finalCategory,
                    cardLast4: parsed.cardLast4 ?? cardText.flatMap { BankMessageParser.cardLast4(fromCardText: $0) },
                    sender: appText,
                    rawMessage: combined,
                    fingerprint: fingerprint,
                    legacyFingerprint: legacyFingerprint,
                    alternateFingerprints: alternateFingerprints,
                    needsReview: parsed.needsReview || fieldMismatch
                        || finalMerchant == BankMessageParser.unknownMerchant,
                    accountName: finalAccount,
                    destinationAccount: destinationAccount,
                    hkdMinor: parsed.hkdMinor
                )
            case .ignored(let reason):
                // Round7：OTP／推廣／失敗／釣魚／結餘係 hard ignore，
                // 就算捷徑同時接駁咗金額欄位都唔可以兜底入帳；
                // 只有內文搵唔到金額（noAmount，例如內文淨係商戶名）
                // 先俾金額欄位 fallback。
                if amountText == nil || (detailed.ignoreKind?.blocksAmountFallback ?? true) {
                    return .ignored(reason: reason)
                }
            }
        }

        // 2. 錢包點卡等情況：用金額欄位直接入帳。
        guard let providedAmount = amountText,
              let parsedAmount = BankMessageParser.parseAmountString(providedAmount) else {
            return .ignored(reason: AppLanguage.text("搵唔到金額，請檢查捷徑有冇接駁金額或者通知內文", "No amount found — check whether the Shortcut passes the amount or the notification text"))
        }

        var finalMerchant = shortcutMerchant(
            merchant: merchantText, name: nameText,
            title: titleText, subtitle: subtitleText, app: appText)
        let directionText = [nameText ?? "", titleText ?? "", subtitleText ?? "", bodyText ?? ""].joined(separator: " ")
        // v4.1.6：先檢查轉賬字眼（增值／還款／轉賬／轉帳／top-up／transfer），
        // 有就方向 .transfer，避免八達通增值／信用卡還款被當成支出；冇先至用收入判斷。
        // 已知消費商戶（Foodpanda／Deliveroo／KeeTa 等）例外：淨係強轉賬
        // 字眼（轉賬成功／轉帳成功／轉入／還款／增值去戶口）先當轉賬，
        // 淨係寫「轉賬」或者「增值」就當支出，同 BankMessageParser 一致。
        let lowerDirectionText = directionText.lowercased()
        let knownExpenseMerchant = BankMessageParser.isKnownExpenseMerchant(
            merchant: finalMerchant, message: directionText)
        let isTransfer = knownExpenseMerchant
            ? (BankMessageParser.hasStrongTransferWording(directionText)
                || lowerDirectionText.contains("轉入"))
            : (lowerDirectionText.contains("增值")
                || lowerDirectionText.contains("還款")
                || lowerDirectionText.contains("轉賬")
                || lowerDirectionText.contains("轉帳")
                || lowerDirectionText.contains("top-up")
                || lowerDirectionText.contains("top up")
                || lowerDirectionText.contains("transfer"))
        // 錢包點卡增值：商戶 Octopus／OCL*OCTOPUS + 卡 Mox／Wallet，
        // 就算冇方向詞都係信用卡 → 八達通轉賬，唔係支出。
        let evidenceText = [appText ?? "", cardText ?? "", directionText].joined(separator: " ")
        let isOctopusTopUp = BankMessageParser.isOctopusTopUp(
            merchant: finalMerchant, message: evidenceText)
        if isOctopusTopUp
            && (finalMerchant.lowercased().contains("octopus")
                || finalMerchant.contains("八達通")) {
            finalMerchant = "八達通"
        }
        // Round10：「收到轉賬／轉入戶口」係收入，唔可以因為有「轉賬」字
        // 就變轉出轉賬（目的地空嗰陣結餘會扣錯邊）。還款／增值例外，
        // 嗰啲先係真轉賬。
        let receivedTransfer = (lowerDirectionText.contains("收到")
                || lowerDirectionText.contains("收款")
                || lowerDirectionText.contains("轉入")
                || lowerDirectionText.contains("向你付款"))
            && !lowerDirectionText.contains("還款")
            && !lowerDirectionText.contains("增值")
        let direction: TransactionDirection = receivedTransfer
            ? .income
            : ((isTransfer || isOctopusTopUp)
                ? .transfer
                : (BankMessageParser.looksLikeIncome(directionText) ? .income : .expense))
        // 已知轉賬（還款／銀包增值／八達通增值）填來源＋目的地，
        // 結餘雙邊入賬；其餘用原本戶口推斷、目的地空（轉出外部）。
        let transferPair = direction == .transfer
            ? BankMessageParser.transferAccounts(merchant: finalMerchant, message: evidenceText)
            : nil
        let accountSeed = [appText ?? "", cardText ?? "", nameText ?? "", finalMerchant].joined(separator: " ")
        let rawParts = [combined, cardText ?? ""].filter { !$0.isEmpty }
        return insertPending(
            createdAt: createdAt,
            amountMinor: parsedAmount.amountMinor,
            currencyCode: parsedAmount.currencyCode,
            direction: direction,
            merchant: finalMerchant,
            category: isOctopusTopUp
                ? .transport
                : BankMessageParser.category(merchant: finalMerchant, message: directionText),
            cardLast4: cardText.flatMap { BankMessageParser.cardLast4(fromCardText: $0) },
            sender: appText,
            rawMessage: rawParts.isEmpty ? nil : rawParts.joined(separator: "\n"),
            fingerprint: fingerprint,
            legacyFingerprint: legacyFingerprint,
            alternateFingerprints: alternateFingerprints,
            needsReview: finalMerchant == BankMessageParser.unknownMerchant,
            accountName: transferPair?.source
                ?? BankMessageParser.inferAccountName(sender: appText, message: accountSeed),
            destinationAccount: transferPair?.destination ?? ""
        )
    }

    /// Round66 fuzz4：捷徑指紋種子逐欄長度前綴，欄位入面有
    /// "|" 都唔會同另一種欄位切分撞種子。
    static func shortcutFingerprintSeed(fields: [String], dateSeed: String) -> String {
        (fields + [dateSeed])
            .map { "\($0.count):\($0)" }
            .joined(separator: "|")
    }

    /// Round129：上一分鐘桶嘅 alternate 指紋（新種子＋
    /// legacy 原欄位），俾跨分鐘重觸發查返上一桶嗰筆。
    static func minuteBoundaryAlternateFingerprints(
        normalizedFields: [String],
        legacyFields: [String],
        previousMinuteBucket: Int
    ) -> [String] {
        let seed = "minute-\(previousMinuteBucket)"
        return [
            BankMessageParser.fingerprint(
                for: shortcutFingerprintSeed(
                    fields: normalizedFields, dateSeed: seed)),
            BankMessageParser.fingerprint(
                for: (legacyFields + [seed]).joined(separator: "|"))
        ]
    }

    /// Round77 fuzz5：捷徑種子欄位身份正規化（見呼叫處）。
    /// 金額認到就用 minor＋貨幣，卡認到尾四位就用尾四位，
    /// App 用 sender 別名身份，其餘文字 identity folding＋
    /// 空白摺疊。欄位次序同 seedFields 一致。
    static func shortcutSeedFields(
        amount: String?, merchant: String?, card: String?,
        name: String?, app: String?, title: String?,
        subtitle: String?, body: String?
    ) -> [String] {
        func textKey(_ value: String?) -> String {
            guard let value = value else { return "" }
            return LedgerSearch.identityKey(value)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        let amountKey: String
        if let amount = amount,
           let parsed = BankMessageParser.parseAmountString(amount) {
            amountKey = "\(parsed.amountMinor)|\(parsed.currencyCode)"
        } else {
            amountKey = textKey(amount)
        }
        let cardKey: String
        if let card = card,
           let last4 = BankMessageParser.cardLast4(fromCardText: card) {
            cardKey = last4
        } else {
            cardKey = textKey(card)
        }
        return [
            amountKey,
            textKey(merchant),
            cardKey,
            textKey(name),
            canonicalSenderKey(app) ?? textKey(app),
            textKey(title),
            textKey(subtitle),
            textKey(body)
        ]
    }

    /// Round66 fuzz4：sender 別名身份。同一來源唔同寫法
    /// （Mox 對 Mox Bank、HSBC 對匯豐銀行、Wallet 對銀包、
    /// PayMe 對 PayMe by HSBC）以前當跨來源，同一 app 連發
    /// 兩筆真重複消費俾跨來源路徑合併食咗。先 identity
    /// folding＋剝空白標點，再查別名表；表外原樣回。
    static func canonicalSenderKey(_ sender: String?) -> String? {
        guard let sender = sender else { return nil }
        let folded = LedgerSearch.identityKey(sender)
        var compact = String(folded.filter { $0.isLetter || $0.isNumber })
        if compact.isEmpty { return nil }
        if let hit = senderAliases[compact] { return hit }
        // Round77 fuzz5：公司後綴寫法（Hang Seng Bank Limited／
        // Bank of China (Hong Kong) Limited／匯豐銀行有限公司／
        // Alipay HK／WeChat Pay HK）以前 compact 對唔上別名表，
        // 同一來源當跨來源，真重複消費俾合併食。逐層剝後綴
        // 再查表；剝完查唔到就回剝後嘅 compact（唔同寫法
        // 至少收斂做同一個 key）。"hk" 後綴要剩返至少 3 字，
        // 免得 "3HK" 變 "3" 同其他 sender 撞。
        let suffixes = [
            "有限公司", "limited", "corporation", "company",
            "hongkong", "香港", "cards", "card", "bank", "ltd", "hk"
        ]
        var stripped = true
        while stripped {
            stripped = false
            for suffix in suffixes where compact.hasSuffix(suffix) {
                let remaining = String(compact.dropLast(suffix.count))
                let minimum = suffix == "hk" ? 3 : 2
                guard remaining.count >= minimum else { continue }
                compact = remaining
                stripped = true
                if let hit = senderAliases[compact] { return hit }
                break
            }
        }
        return senderAliases[compact] ?? compact
    }

    private static let senderAliases: [String: String] = [
        "mox": "mox", "moxbank": "mox",
        "hsbc": "hsbc", "hsbchk": "hsbc", "hsbcbank": "hsbc",
        "匯豐": "hsbc", "匯豐銀行": "hsbc",
        "hangseng": "hangseng", "hangsengbank": "hangseng",
        "恒生": "hangseng", "恒生銀行": "hangseng",
        "bochk": "bochk", "bankofchina": "bochk",
        "bankofchinahk": "bochk", "中銀": "bochk", "中銀香港": "bochk",
        "standardchartered": "scb", "渣打": "scb", "渣打銀行": "scb",
        "dbs": "dbs", "dbsbank": "dbs", "星展": "dbs", "星展銀行": "dbs",
        "zabank": "zabank", "眾安": "zabank", "眾安銀行": "zabank",
        "wallet": "wallet", "applewallet": "wallet",
        "applepay": "wallet", "銀包": "wallet", "錢包": "wallet",
        "payme": "payme", "paymebyhsbc": "payme",
        "alipay": "alipayhk", "alipayhk": "alipayhk",
        "支付寶": "alipayhk", "支付寶香港": "alipayhk",
        "wechat": "wechatpay", "wechatpay": "wechatpay",
        "微信": "wechatpay", "微信支付": "wechatpay",
        "octopus": "octopus", "octopuscard": "octopus",
        // Overnight round85：咭→卡 folding 後 key 用正規化
        // 寫法，唔係樂悠咭 sender 身份會斷（round77）。
        "joyyou": "octopus", "樂悠卡": "octopus",
        "八達通": "octopus", "八達通卡": "octopus",
        // Round77 fuzz5：全名／其他錢包寫法。
        "thehongkongandshanghaibankingcorporation": "hsbc",
        "standardcharteredbank": "scb",
        "中國銀行": "bochk", "中国银行": "bochk",
        "googlepay": "wallet", "samsungpay": "wallet",
        "garminpay": "wallet", "za": "zabank",
        // Round102 final fuzz：sender 身份同戶口銀行身份
        // （AccountBalanceCalculator.bankIdentityAliases）
        // 對齊——以前只有大行，東亞／大新／花旗／livi
        // 等 sender 當跨來源（同一 app 連發真重複消費俾
        // 合併食）、Title 係銀行名嗰陣 shortcutMerchant
        // 又認唔出、直接變商戶名入帳。拍住賞／BoC Pay／
        // PayPal 錢包同理（parser 一早認得）。
        "bankofeastasia": "bea", "bea": "bea",
        "東亞": "bea", "東亞銀行": "bea",
        "dahsing": "dahsing", "大新": "dahsing",
        "大新銀行": "dahsing",
        "chonghing": "chonghing", "創興": "chonghing",
        "創興銀行": "chonghing",
        "fubon": "fubon", "富邦": "fubon", "富邦銀行": "fubon",
        "shanghaicommercial": "shacom",
        "上海商業銀行": "shacom", "上商": "shacom",
        "chiyu": "chiyu", "集友": "chiyu", "集友銀行": "chiyu",
        "nanyangcommercial": "ncb", "ncb": "ncb",
        "南洋商業銀行": "ncb",
        "icbcasia": "icbcasia", "工銀亞洲": "icbcasia",
        "中國工商銀行亞洲": "icbcasia",
        "ccbasia": "ccbasia", "建銀亞洲": "ccbasia",
        "中國建設銀行亞洲": "ccbasia",
        "bankofcommunications": "bocom",
        "交通銀行": "bocom", "交銀香港": "bocom",
        "cmbwinglung": "winglung", "winglung": "winglung",
        "招商永隆銀行": "winglung", "永隆銀行": "winglung",
        "publicbank": "publicbank", "大眾銀行": "publicbank",
        "ocbc": "ocbc", "華僑銀行": "ocbc",
        "citibank": "citi", "citi": "citi", "花旗銀行": "citi",
        "livi": "livi", "livibank": "livi", "理慧銀行": "livi",
        "welab": "welab", "welabbank": "welab",
        "匯立銀行": "welab",
        "antbank": "antbank", "螞蟻銀行": "antbank",
        "fusionbank": "fusionbank", "富融銀行": "fusionbank",
        "paobank": "paobank", "平安壹賬通銀行": "paobank",
        "airstarbank": "airstar", "天星銀行": "airstar",
        "tapgo": "tapngo", "tapngo": "tapngo",
        "tapandgo": "tapngo",
        "拍住賞": "tapngo",
        "bocpay": "bocpay", "paypal": "paypal",
        "貝寶": "paypal"
    ]

    /// Round66 fuzz4：錢包證據要成詞——商戶名「Wallette／
    /// MyWallet」含 wallet 子串以前當錢包點卡證據，冇 sender
    /// 嗰陣同銀行通知當跨來源合併。英文 wallet／apple pay
    /// 要詞界（前後唔係英文字母），中文銀包／錢包照 contains。
    static func hasWalletEvidenceText(_ text: String) -> Bool {
        let haystack = LedgerSearch.normalized(text)
        if haystack.contains("銀包") || haystack.contains("錢包") {
            return true
        }
        let chars = Array(haystack)
        func containsWord(_ word: String) -> Bool {
            let needle = Array(word)
            guard needle.count <= chars.count else { return false }
            for start in 0...(chars.count - needle.count) {
                guard Array(chars[start..<(start + needle.count)]) == needle
                else { continue }
                let beforeOK = start == 0
                    || !(chars[start - 1].isASCII && chars[start - 1].isLetter)
                let end = start + needle.count
                let afterOK = end == chars.count
                    || !(chars[end].isASCII && chars[end].isLetter)
                if beforeOK && afterOK { return true }
            }
            return false
        }
        // Round77 fuzz5：Google Pay／Samsung Pay 都係錢包點卡
        // 證據（以前只有 Apple），連字號寫法 apple-pay／
        // google-pay 亦認。詞界照舊，Wallette 唔中。
        return containsWord("wallet")
            || containsWord("apple pay")
            || containsWord("apple-pay")
            || containsWord("applepay")
            || containsWord("google pay")
            || containsWord("google-pay")
            || containsWord("googlepay")
            || containsWord("samsung pay")
            || containsWord("samsung-pay")
    }

    /// Round66 fuzz4：系統備註標記要成段先算——用戶備註入面
    /// 寫「唔係定期交易自動產生嗰種／未已退款配對」以前
    /// contains 就中，嗰筆俾當自動產生／已配對，合併清掃
    /// 食錯、退款配對又俾擋。標記一律以「・」分段附加，
    /// 逐段 trim 後等值（或「標記：」開頭）先算。
    static func noteHasMarker(_ note: String, _ marker: String) -> Bool {
        // Round77 fuzz5：標記段身份比對——簡體寫法（已退款
        // 配对／定期交易自动产生）、夾零寬、尾隨句號
        // （已退款配對。）以前 exact 對唔上，退款重複配對、
        // 清掃認唔出已合併。逐段 identity folding＋剝尾隨
        // 標點先比；用戶否定句（唔係定期交易自動產生嗰種）
        // 成段唔等值、唔係標記開頭，照舊唔中。
        // Round183：其他工具／手改備註用「 | 」接段
        // （「旅行 | 定期交易自動產生：<hash>」）以前
        // 分段表冇 |，成段唔係標記開頭——isRecurring-
        // Generated 認唔出、合併 hash 回 nil，第二條
        // 同額訂閱照俾食咗。分段表加 |（四處同一把
        // 尺：標記／hash／合併搬段／去重）；否定句段
        // 唔係標記開頭照舊唔中。
        // Round187：其他工具／手改備註用 bullet／
        // 中點接段（「旅行 • 定期交易自動產生：<hash>」
        // ／「旅行·定期…」）以前分段表冇 •／·，成段
        // 唔係標記開頭——isRecurringGenerated 認唔出、
        // hash 回 nil，第二條同額訂閱照俾食咗（同
        // Round183 pipe 接段同一漏網）。分段表加
        // ·•（四處同一把尺）；否定句段照舊唔中。
        // Round191：其他工具／手改備註用頓號／全形
        // 逗號接段（「旅行、定期交易自動產生：<hash>」
        // ／「旅行，定期…」）以前分段表冇 、，，成段
        // 唔係標記開頭——isRecurringGenerated 認唔出、
        // hash 回 nil，第二條同額訂閱照俾食咗（同
        // Round183／187 接段同一漏網）。分段表加
        // 、，（四處同一把尺）；否定句段照舊唔中。
        // Round195：其他工具／手改備註用 em／en dash
        // 接段（「旅行 — 定期交易自動產生：<hash>」／
        // 「旅行–定期…」）以前分段表冇 —／–，成段唔係
        // 標記開頭——isRecurringGenerated 認唔出、hash
        // 回 nil，第二條同額訂閱照俾食咗（同 Round183／
        // 187／191 接段同一漏網）。分段表加 —–（四處
        // 同一把尺）；否定句段照舊唔中。半形連字號唔加
        // （日期／商戶名入面常見，唔拆）。
        // Round199：其他工具／手改備註用句號接段
        // （「旅行。定期交易自動產生：<hash>」）以前
        // 分段表冇 。，成段唔係標記開頭——
        // isRecurringGenerated 認唔出、hash 回 nil，
        // 第二條同額訂閱照俾食咗（同 Round183／187／
        // 191／195 接段同一漏網）。分段表加 。（四處
        // 同一把尺）；否定句段照舊唔中。
        // Round203：其他工具／手改備註用感嘆／問號
        // 接段（「旅行！定期交易自動產生：<hash>」／
        // 「旅行？定期…」）以前分段表冇 ！？，成段
        // 唔係標記開頭——isRecurringGenerated 認唔
        // 出、hash 回 nil，第二條同額訂閱照俾食咗
        // （同 Round199 句號接段同一漏網）。分段表
        // 加 ！？（四處同一把尺）；否定句段照舊唔中。
        // Round211：其他工具／手改備註用反斜線接段
        // （「旅行\定期交易自動產生：<hash>」／
        // 「旅行＼定期…」，Windows 工具轉手常見）以前
        // 分段表冇 \／＼，成段唔係標記開頭——
        // isRecurringGenerated 認唔出、hash 回 nil，
        // 第二條同額訂閱照俾食咗（同 Round207 斜線
        // 接段同一漏網）。分段表加 \＼（四處同一把
        // 尺）；否定句段照舊唔中。
        // Round207：其他工具／手改備註用斜線接段
        // （「旅行/定期交易自動產生：<hash>」／
        // 「旅行／定期…」）以前分段表冇 /／，成段唔係
        // 標記開頭——isRecurringGenerated 認唔出、hash
        // 回 nil，第二條同額訂閱照俾食咗（同 Round203
        // 感嘆／問號接段同一漏網）。分段表加 /／（四處
        // 同一把尺）；否定句段照舊唔中。
        // Round215：其他工具／手改備註用 & 接段
        // （「旅行 & 定期交易自動產生：<hash>」／
        // 「旅行＆定期…」）以前分段表冇 &／＆，成段
        // 唔係標記開頭——isRecurringGenerated 認唔
        // 出、hash 回 nil，第二條同額訂閱照俾食咗
        // （同 Round211 反斜線接段同一漏網）。分段
        // 表加 &＆（四處同一把尺）；否定句段照舊唔中。
        // Round219：其他工具／手改備註用方括號註解
        // 接段（「旅行【定期交易自動產生：<hash>】」）
        // 以前分段表冇【】，成段唔係標記開頭——
        // isRecurringGenerated 認唔出、hash 回 nil，
        // 第二條同額訂閱照俾食咗（同 Round215 &
        // 接段同一漏網）。分段表加【】（四處同一把
        // 尺）；否定句段照舊唔中。
        // Round223：其他工具／手改備註用引號註解
        // 接段（「旅行「定期交易自動產生：<hash>」」／
        // 『…』）以前分段表冇「」『』，成段唔係標記
        // 開頭——isRecurringGenerated 認唔出、hash
        // 回 nil，第二條同額訂閱照俾食咗（同 Round219
        // 方括號接段同一漏網）。分段表加「」『』（四處
        // 同一把尺）；否定句段照舊唔中。
        let markerKey = LedgerSearch.identityKey(marker)
        return note.components(
            separatedBy: CharacterSet(charactersIn: "・;；\n|·•、，—–。！？/／\\＼&＆【】「」『』"))
            .contains { segment in
                var key = LedgerSearch.identityKey(segment)
                while let last = key.last,
                      "。．.!！".contains(last) {
                    key.removeLast()
                }
                return key == markerKey
                    || key.hasPrefix(markerKey + "：")
                    || key.hasPrefix(markerKey + ":")
            }
    }

    /// Round7：捷徑欄位補商戶。次序：商戶 > 名稱 > Title > Subtitle，
    /// 但要擋走唔係商戶嘅候選——以前 Title=銀包／Wallet／HSBC 嗰陣
    /// 會直接變商戶名（needsReview 都唔標，信任「Wallet」仲會全部
    /// 自動確認），Subtitle 係商戶嗰陣反而唔用。金額樣嘅候選
    /// （Subtitle=HK$68）同 App 名相同嘅 Title 都唔算商戶。
    static func shortcutMerchant(
        merchant: String?, name: String?,
        title: String?, subtitle: String?, app: String?
    ) -> String {
        // Round53 fuzz3：身份比對跟 LedgerSearch（全形／簡繁／
        // 不可見字元 folding）。以前淨係 lowercased：「ＭＯＸ」
        // 「支付宝」「AlipayHK」Title 直接變商戶名入帳，仲
        // needsReview 都唔標；淨零寬字元嘅候選亦當真商戶。
        let appKey = app.map { LedgerSearch.identityKey($0) }
        // 明確商戶／名稱欄位信任用家接駁（759、7-11 呢類數字商戶名都收）；
        // Title／Subtitle 先要擋金額樣候選。
        let candidates: [(value: String?, explicit: Bool)] = [
            (merchant, true), (name, true), (title, false), (subtitle, false)
        ]
        for candidate in candidates {
            guard let raw = candidate.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { continue }
            let key = LedgerSearch.identityKey(raw)
            if key.isEmpty { continue }
            if let appKey = appKey, !appKey.isEmpty, key == appKey { continue }
            if nonMerchantShortcutNames.contains(key) { continue }
            // Round77 fuzz5：銀行／錢包全名寫法（Hang Seng
            // Bank／Standard Chartered Bank／Bank of China
            // (Hong Kong) Limited／Alipay HK）以前唔喺非商戶
            // 表入面，Title 直接變商戶名入帳。sender 別名
            // 身份認得嘅一律唔係商戶。
            if let senderKey = canonicalSenderKey(raw),
               knownSenderKeys.contains(senderKey) { continue }
            // Round66 fuzz4：以前運算子優先次序令 explicit 欄位
            // 完全唔受檢——商戶欄接錯變數傳入「HK$68」照變商戶名
            // 入帳；Title「HK$68 麥當勞」又因為含 hk$ 成行跳過，
            // 商戶明明喺度。改：帶貨幣標記嘅純金額樣候選任何欄位
            // 都跳（759 呢類裸數字商戶名照收）；非 explicit 欄位
            // 嘅裸金額樣（無字母）照舊跳；金額＋商戶名照收原樣。
            // Round77 fuzz5：外幣標記金額（US$68／USD68／¥1000／
            // €50／68蚊）以前只有港幣標記受檢，接錯變數傳入
            // 照變商戶名；explicit 欄位嘅小數金額（68.00）同
            // 負金額（-68）亦唔係商戶名（759 裸整數照收）。
            let currencyMarkers = [
                "hk$", "us$", "nt$", "s$", "a$", "c$", "nz$",
                "hkd", "usd", "eur", "gbp", "jpy", "cny", "rmb",
                "twd", "sgd", "aud", "cad", "nzd", "chf", "krw",
                "thb", "mop", "myr", "php", "vnd", "idr", "inr",
                "¥", "￥", "€", "£", "₩", "฿", "₹", "₱", "₫",
                "港幣", "港元", "美元", "歐元", "英鎊", "日圓",
                "日元", "人民幣", "台幣", "澳元", "韓元", "泰銖",
                "蚊", "元"
            ]
            let hasCurrencyMarker = currencyMarkers.contains {
                key.contains($0)
            } || key.hasPrefix("$")
            // 淨貨幣代碼／符號（HKD／USD／港幣／¥）唔係商戶名。
            if currencyMarkers.contains(key) || key == "$" {
                continue
            }
            let amountLike = BankMessageParser.parseAmountString(raw) != nil
                && raw.rangeOfCharacter(from: .letters) == nil
            let decimalOrSignedAmount = raw.contains(".")
                || raw.contains(",") || raw.hasPrefix("-")
                || raw.hasPrefix("+")
            if amountLike && (hasCurrencyMarker || !candidate.explicit
                || decimalOrSignedAmount) {
                continue
            }
            if hasCurrencyMarker
                && BankMessageParser.parseAmountString(raw) != nil {
                // 「HKD68／港幣68／US$68」呢類標記＋數字、字母
                // 淨係貨幣代碼，parseAmountString 認到金額但有
                // 字母，上面 amountLike 擋唔到。剝走貨幣字眼後
                // 冇字母先跳，「HK$68 麥當勞」有真商戶名照收；
                // 「元氣壽司」冇金額 parse 唔到，唔入呢度。
                var stripped = key
                for marker in currencyMarkers + ["$"] {
                    stripped = stripped.replacingOccurrences(
                        of: marker, with: "")
                }
                if stripped.rangeOfCharacter(from: .letters) == nil {
                    continue
                }
            }
            // Round90 fuzz6：商戶名封頂 60（同 Watch 入帳／
            // widget 快照同一把尺）。捷徑接錯變數將成段通知
            // 內文傳入商戶欄嗰陣，以前成段原文變商戶名入帳，
            // 通知／列表／學習規則全部塞爆；真商戶 descriptor
            // 唔會長過 60。
            return String(raw.prefix(60))
        }
        return BankMessageParser.unknownMerchant
    }

    private static let nonMerchantShortcutNames: Set<String> = [
        "銀包", "wallet", "apple pay", "applepay", "apple 銀包", "apple wallet",
        "八達通", "octopus", "octopus card", "mox", "mox bank",
        "hsbc", "hsbc hk", "匯豐", "匯豐銀行",
        "hang seng", "恒生", "恒生銀行", "bochk", "中銀", "中銀香港",
        "standard chartered", "渣打", "渣打銀行", "dbs", "星展", "星展銀行",
        "za bank", "眾安", "眾安銀行", "wechat", "wechat pay", "微信",
        "alipay", "alipayhk", "支付寶", "payme", "payme by hsbc",
        "信用卡", "credit card", "debit card", "銀行", "bank"
    ]

    /// Round77 fuzz5：canonicalSenderKey 認得嘅來源身份，
    /// 捷徑商戶候選撞中即係銀行／錢包名，唔係商戶。
    private static let knownSenderKeys: Set<String> = [
        "mox", "hsbc", "hangseng", "bochk", "scb", "dbs",
        "zabank", "wallet", "payme", "alipayhk", "wechatpay",
        "octopus",
        // Round102：同 senderAliases 新增銀行／錢包同步，
        // 唔係 Title 銀行名照變商戶名。
        "bea", "dahsing", "chonghing", "fubon", "shacom",
        "chiyu", "ncb", "icbcasia", "ccbasia", "bocom",
        "winglung", "publicbank", "ocbc", "citi", "livi",
        "welab", "antbank", "fusionbank", "paobank",
        "airstar", "tapngo", "bocpay", "paypal"
    ]

    private static func cleaned(_ value: String?) -> String? {
        guard let value = value else { return nil }
        // Round90 fuzz6：捷徑欄位封頂 20,000（同 parser 上限
        // 一致）。接錯變數傳入成份剪貼簿／訊息歷史嗰陣，
        // 以前原文成份存入 rawMessage、指紋種子逐字 folding，
        // 背景 App Intent 隨時俾系統殺；封頂後同一事件重觸發
        // 截出嚟嘅種子仍然一致，去重唔受影響。
        let trimmed = String(value.prefix(20_000))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Round53 fuzz3：淨不可見字元嘅欄位當冇填——以前當
        // 有內容，Title 淨零寬會令 combined 非空行 parser
        // 路徑、商戶變睇唔到嘅名、指紋種子亦唔同。
        if LedgerSearch.strippingInvisibleFormatCharacters(trimmed)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        return trimmed
    }

    static func parseShortcutDate(_ text: String?) -> Date? {
        guard let text = text else { return nil }
        let trimmedText = text.trimmingCharacters(
            in: .whitespacesAndNewlines)
        // Round53 fuzz3：年份封頂同其他日期入口一致——壞日期
        // 變數（9999 年）以前照入未來交易，待確認排序／
        // fingerprint 窗／merge 窗全部圍住未來日期轉。
        func plausibleYear(_ date: Date) -> Bool {
            let year = Calendar.current.component(.year, from: date)
            return (1900...2200).contains(year)
        }
        let isoFormatter = ISO8601DateFormatter()
        if let parsed = isoFormatter.date(from: trimmedText),
           plausibleYear(parsed) {
            return parsed
        }
        // Round90 fuzz6：帶毫秒嘅 ISO（捷徑日期變數轉
        // ISO8601 文字常見 .123Z／.123+08:00）以前預設
        // formatter 認唔到，跌落用而家時間，補登日期錯、
        // merge 窗對唔上銀行通知。
        isoFormatter.formatOptions = [
            .withInternetDateTime, .withFractionalSeconds
        ]
        if let parsed = isoFormatter.date(from: trimmedText),
           plausibleYear(parsed) {
            return parsed
        }
        // Round77 fuzz5：epoch 秒／毫秒純數字字串（捷徑日期
        // 變數轉 Unix 時間常見）以前 parse 唔到用而家時間，
        // 補登交易日期錯、merge 窗對唔上銀行通知。10 位秒、
        // 13 位毫秒先認，年份照封頂，唔好將金額／電話號碼
        // 當日期（位數唔啱就唔認）。
        if trimmedText.allSatisfy({ $0.isNumber && $0.isASCII }),
           (trimmedText.count == 10 || trimmedText.count == 13),
           let value = Double(trimmedText) {
            let epoch = trimmedText.count == 13 ? value / 1000 : value
            let parsed = Date(timeIntervalSince1970: epoch)
            if plausibleYear(parsed) { return parsed }
        }
        // Round90 fuzz6：epoch 秒帶小數（1797000000.5，捷徑
        // 日期轉數字常見）以前唔係純數字 parse 唔到。整數部
        // 10 位（秒）／13 位（毫秒）先認，同上面同一把尺，
        // 金額／電話號碼唔會誤中。
        let epochParts = trimmedText.split(
            separator: ".", omittingEmptySubsequences: false)
        if epochParts.count == 2,
           epochParts.allSatisfy({
               !$0.isEmpty && $0.allSatisfy {
                   $0.isNumber && $0.isASCII
               }
           }),
           epochParts[0].count == 10 || epochParts[0].count == 13,
           let value = Double(trimmedText) {
            let epoch = epochParts[0].count == 13
                ? value / 1000 : value
            let parsed = Date(timeIntervalSince1970: epoch)
            if plausibleYear(parsed) { return parsed }
        }
        // Round7：捷徑日期變數轉文字常見冇時區嘅 ISO（2026-12-13T01:00:00）
        // 同香港 dd/MM/yyyy，以前 parse 唔到就用而家時間，補登交易
        // 日期同待確認排序都錯晒。
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss.SSS",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd HH:mm",
            "dd/MM/yyyy HH:mm:ss",
            "dd/MM/yyyy HH:mm",
            // Round77 fuzz5：12 小時制同英文月份寫法（捷徑
            // 日期變數跟系統地區轉文字常見）以前 parse 唔到
            // 用而家時間。
            "dd/MM/yyyy h:mm a",
            "yyyy/MM/dd h:mm a",
            "d MMM yyyy HH:mm",
            "d MMM yyyy h:mm a",
            "MMM d, yyyy HH:mm",
            "MMM d, yyyy h:mm a",
            "d MMM yyyy",
            "MMM d, yyyy",
            "yyyy年M月d日 HH:mm",
            // Round90 fuzz6：香港地區捷徑日期轉文字係中文
            // 上午／下午（2026年12月13日 下午1:46、13/12/2026
            // 下午1:46），以前格式表只有英文 a，parse 唔到用
            // 而家時間；英文「at」寫法同逗號寫法、帶時區後綴
            // （+0800／+08:00）一併補。a 符號跟下面 zh_HK
            // locale pass 先認到中文。
            "yyyy年M月d日 a h:mm",
            "yyyy年M月d日 a h:mm:ss",
            "dd/MM/yyyy a h:mm",
            "yyyy/MM/dd a h:mm",
            "MMM d, yyyy 'at' h:mm a",
            "d MMM yyyy, HH:mm",
            // Round102 final fuzz：捷徑日期長格式帶星期
            // （Sunday, December 13, 2026／Sun, 13 Dec
            // 2026 13:46／2026年12月13日星期日 下午1:46）
            // 同中文時分（13時46分）以前 parse 唔到用而家
            // 時間，補登日期錯、merge 窗對唔上。星期同
            // 日期唔一致嗰陣 formatter 以日期為準，
            // numberGroups 守衛照擋滾月。
            "EEEE, MMMM d, yyyy",
            "EEEE, MMMM d, yyyy 'at' h:mm a",
            "EEE, d MMM yyyy HH:mm",
            "EEE, d MMM yyyy h:mm a",
            "yyyy年M月d日EEEE a h:mm",
            "yyyy年M月d日EEEE HH:mm",
            "yyyy年M月d日 H時m分",
            "yyyy年M月d日H時m分",
            "yyyy-MM-dd HH:mm:ss Z",
            "yyyy-MM-dd HH:mm:ss XXX",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd",
            "yyyy/MM/dd",
            "dd/MM/yyyy"
        ]
        // Round53 fuzz3：DateFormatter 會將唔存在嘅日期滾去
        // 下個月（2026-02-31 → 3 月 3 日、13/13/2026 →
        // 下一年 1 月），交易日期靜靜雞錯。parse 完用同一
        // format 寫返出嚟，數字組逐個對（容忍前導零差異）；
        // 對唔上當 parse 唔到，caller 用而家時間好過錯日期。
        func numberGroups(_ value: String) -> [Int] {
            value.split(whereSeparator: { !$0.isNumber })
                .compactMap { Int($0) }
        }
        // Round90 fuzz6：en_US_POSIX 認英文月份／AM-PM，
        // zh_HK 認中文上午／下午；兩 pass 都行同一格式表，
        // numberGroups 守衛照舊擋滾月／滾年。中文 a 符號
        // formatter 要「下午 1:46」有空格，捷徑文字常見
        // 「下午1:46」冇空格，先補空格先 parse（數字組
        // 比對照用原文，唔受影響）。
        let formatText = trimmedText
            .replacingOccurrences(of: "上午", with: "上午 ")
            .replacingOccurrences(of: "下午", with: "下午 ")
        for localeID in ["en_US_POSIX", "zh_HK"] {
            for format in formats {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: localeID)
                formatter.timeZone = TimeZone.current
                formatter.dateFormat = format
                formatter.isLenient = false
                if let parsed = formatter.date(from: formatText),
                   plausibleYear(parsed),
                   numberGroups(formatter.string(from: parsed))
                       == numberGroups(trimmedText) {
                    return parsed
                }
            }
        }
        return nil
    }

    @MainActor
    private static func insertPending(
        createdAt: Date,
        amountMinor: Int,
        currencyCode: String,
        direction: TransactionDirection,
        merchant: String,
        category: ExpenseCategory,
        cardLast4: String?,
        sender: String?,
        rawMessage: String?,
        fingerprint: String,
        legacyFingerprint: String? = nil,
        alternateFingerprints: [String] = [],
        needsReview: Bool,
        accountName: String,
        destinationAccount: String = "",
        hkdMinor: Int = 0
    ) -> ImportOutcome {
        let context = SharedModelContainer.shared.mainContext
        // v4.1.6：去重唔再排除垃圾桶——垃圾桶入面嘅紀錄都擋住重入。
        // OvernightD：只擋 24 小時窗內（見 CaptureFingerprintWindow）；
        // candidate 帶通知日期嗰陣同一事件重觸發差 0，照擋。
        // Round66 fuzz4：新種子指紋同舊種子 legacy 指紋一齊查，
        // 升級前入帳嗰筆俾同一事件重觸發照擋得住。
        let legacy = legacyFingerprint ?? fingerprint
        let descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate {
                $0.fingerprint == fingerprint || $0.fingerprint == legacy
            }
        )
        if let existing = try? context.fetch(descriptor),
           CaptureFingerprintWindow.blocksAny(existing, candidateCreatedAt: createdAt) {
            return .duplicate
        }
        // Round129：上一分鐘桶 alternate（見呼叫處）——
        // 只用 60 秒滑動窗，跨桶重觸發（相隔幾秒）擋，
        // 隔分幾鐘嘅真重複消費唔食。
        for alternate in alternateFingerprints
        where alternate != fingerprint && alternate != legacy {
            let alternateDescriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == alternate }
            )
            if let existing = try? context.fetch(alternateDescriptor),
               CaptureFingerprintWindow.blocksAny(
                   existing, candidateCreatedAt: createdAt,
                   windowSeconds: 60) {
                return .duplicate
            }
        }
        var finalCategory = category
        var finalAccount = accountName
        var customName = ""
        let _learnedOk194b = direction != .transfer
            && !["八達通", "octopus", "樂悠咭", "joyyou"].contains(merchant.lowercased())
        var _learnedConflict194b = false
        if !_learnedOk194b, let _l = FeatureStore.learned(for: merchant),
           ExpenseCategory(rawValue: _l.categoryRaw) != nil,
           ExpenseCategory(rawValue: _l.categoryRaw) != finalCategory {
            _learnedConflict194b = true
        }
        let _hidden194b = AccountBalanceCalculator.isHiddenAccount(finalAccount)
            || (!destinationAccount.isEmpty
                && AccountBalanceCalculator.isHiddenAccount(destinationAccount))
        if _learnedOk194b, let learned = FeatureStore.learned(for: merchant) {
            if let learnedCategory = ExpenseCategory(rawValue: learned.categoryRaw) {
                finalCategory = learnedCategory
            } else {
                customName = learned.categoryRaw
            }
            // 轉賬目的地已定（八達通增值）嗰陣，唔俾商戶規則
            // 將來源戶口改返做八達通。
            if destinationAccount.isEmpty {
                finalAccount = learned.accountName
            }
        }
        // OvernightD：同 importMessage 一致——「請核對」／非支出
        // 唔俾信任商戶／細額門檻繞過待確認。
        let autoConfirm = FeatureStore.shouldAutoConfirm(
            merchant: merchant,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            needsReview: needsReview || _learnedConflict194b || _hidden194b,
            direction: direction
        )
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: merchant,
            category: finalCategory,
            cardLast4: cardLast4,
            sender: sender,
            rawMessage: rawMessage,
            fingerprint: fingerprint,
            needsReview: (needsReview || _learnedConflict194b || _hidden194b) && !autoConfirm,
            source: .shortcut,
            status: autoConfirm ? .confirmed : .pending,
            accountName: finalAccount
        )
        transaction.hkdMinor = hkdMinor
        transaction.ledgerName = FeatureStore.currentLedger
        transaction.customCategoryName = customName
        transaction.destinationAccount = destinationAccount
        // OvernightD：自動確認計回贈（同手動確認一致），唔做商戶學習。
        if autoConfirm {
            transaction.cashbackMinor = CashbackHelper.cashbackMinor(for: transaction)
        }
        if let merged = mergeDuplicateIfNeeded(context: context, candidate: transaction) {
            return merged
        }
        applyRefundMatching(context: context, transaction: transaction)
        context.insert(transaction)
        do {
            try context.save()
        } catch {
            // Round21：同 importMessage 一致——rollback＋跟語言訊息。
            context.rollback()
            return .ignored(reason: UserFacingError.message(.save))
        }
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
        NotificationHelper.notifyCapture(transaction: transaction)
        // v4.1.7：規則認唔出分類嗰陣，背景問 AI 建議分類（只傳商戶名）。
        AICategorySuggester.classifyIfNeeded(transaction: transaction)
        let amountText = LedgerTransaction.format(amountMinor: amountMinor, currencyCode: currencyCode)
        let summary = "\(direction.localizedLabel) \(amountText)・\(merchant)（\(finalCategory.rawValue)）"
        return .inserted(summary: summary, needsReview: needsReview && !autoConfirm, autoConfirmed: autoConfirm)
    }
}

// MARK: - 重複合併 + 退款配對

extension TransactionImporter {
    /// Round90 fuzz6：訂閱合併嘅時間條件。同曆日照舊；
    /// 跨午夜但相隔唔過 2 小時都算同一筆——自動產生時間
    /// 係開 app 嗰刻（23:55 開 app 產生、銀行 00:05 先
    /// 扣款通知，或者掉轉），以前唔同曆日就唔行訂閱路徑，
    /// 商戶寫法又相同嗰陣其他路徑都唔合，變兩筆待確認。
    /// 2 小時窗唔會食到隔日第二筆同額扣款（嗰啲相隔
    /// 以日計）；DST 轉鐘嗰晚曆日得 23／25 小時，
    /// Calendar 同日判斷照舊正確，interval 用真實秒數。
    static func isSubscriptionMergeTiming(
        existing: Date, candidate: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard existing.timeIntervalSince1970.isFinite,
              candidate.timeIntervalSince1970.isFinite
        else { return false }
        if calendar.isDate(existing, inSameDayAs: candidate) {
            return true
        }
        return abs(existing.timeIntervalSince(candidate)) <= 7_200
    }

    /// 訂閱／定期規則自動產生嗰筆：指紋係 recurring-<rule id>-<週期>，
    /// 備註有「定期交易自動產生」。合併後保留嗰筆都會帶住備註標記，
    /// 同日再有銀行通知都認得出係同一筆訂閱扣款。
    static func isRecurringGenerated(_ transaction: LedgerTransaction) -> Bool {
        transaction.fingerprint.hasPrefix("recurring-")
            || noteHasMarker(transaction.note, "定期交易自動產生")
    }

    /// ContinuousRound7：真・自動產生嗰筆指紋係 recurring- 開頭；
    /// 銀行紀錄合併後只係備註帶住標記。分開兩者先分得清
    /// 「兩個同額訂閱各自產生」同「同一筆已經合併過一次」。
    static func hasRecurringFingerprint(_ transaction: LedgerTransaction) -> Bool {
        // Round77 fuzz5：指紋寫法變體（padded／大寫／夾零寬，
        // 損壞匯入）以前 exact hasPrefix 認唔出係自動產生，
        // 清掃唔掃、兩個訂閱仲可以俾 merge 路徑食一個。
        LedgerSearch.strippingInvisibleFormatCharacters(
            transaction.fingerprint)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("recurring-")
    }

    /// Round159：銀行 keeper 合併 generated candidate 之後，
    /// generated 嘅 recurring 指紋本身會隨 candidate 丟棄——
    /// 之後分唔開「產生器重跑同一規則」同「第二條同額同商戶
    /// 訂閱（第二條電話線）嘅 generated candidate」，兩者以前
    /// 一律行訂閱路徑俾 keeper 食咗，第二條線靜靜唔見
    /// （Round151／155 只擋 generated keeper 食銀行 candidate，
    /// 銀行 keeper 呢邊係對稱漏網）。合併嗰陣將 generated
    /// 指紋嘅穩定 hash 寫入備註標記段
    /// （「定期交易自動產生：<hash>」，noteHasMarker 前綴規則
    /// 照認、拆件清洗照剝走成段）；之後 candidate generated
    /// hash 相同先係重跑照合併，唔同就係另一條訂閱入待確認。
    /// 舊 keeper 冇 hash（升級前合併）維持舊行為：generated
    /// candidate 照合併（重跑唔變兩筆），唔估佢係邊條線。
    static func recurringFingerprintHash(
        _ fingerprint: String
    ) -> String {
        NotificationHelper.stableHashHex(
            LedgerSearch.strippingInvisibleFormatCharacters(
                fingerprint)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased())
    }

    static func mergedRecurringFingerprintHash(
        _ note: String
    ) -> String? {
        for segment in note.components(
            separatedBy: CharacterSet(charactersIn: "・;；\n|·•、，—–。！？/／\\＼&＆【】「」『』")) {
            // Round175：合併 hash 段變體（全形 hex／冒號、
            // 夾零寬、尾隨句號，其他工具／手改備註常見）
            // 以前 hash 驗證唔過回 nil——keeper 當冇 hash
            // 舊版，第二條同額訂閱 generated candidate
            // 照俾訂閱路徑食咗（Round159 修復俾變體繞過，
            // 同 noteHasMarker Round77 變體同一類）。先剝
            // 不可見＋全形摺疊，hash 尾隨標點剝走先驗。
            // Round179：合併 hash 簡體標記——noteHasMarker
            // 用 identityKey 認簡體「定期交易自动产生」
            // 做標記（isRecurringGenerated true），但呢度
            // 前綴 exact 繁體對唔上回 nil，keeper 當冇
            // hash 舊版，第二條同額訂閱照俾食咗；冒號前
            // 夾空格（手改常見）同理。成段行 identityKey
            // （簡繁／全形／零寬 folding 同 noteHasMarker
            // 一把尺）再壓走空白先對前綴；否定句成段
            // 唔係標記開頭，照舊唔中。
            let trimmed = LedgerSearch.identityKey(segment)
                .filter { !$0.isWhitespace }
            for separator in ["：", ":"] {
                let prefix = "定期交易自動產生" + separator
                if trimmed.hasPrefix(prefix) {
                    var hash = String(trimmed.dropFirst(
                        prefix.count))
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines)
                        .lowercased()
                    while let last = hash.last,
                          "。．.!！".contains(last) {
                        hash.removeLast()
                    }
                    if !hash.isEmpty,
                       hash.allSatisfy({
                           $0.isASCII
                               && ($0.isNumber
                                   || ("a"..."f").contains($0))
                       }) {
                        return hash
                    }
                }
            }
        }
        return nil
    }

    /// Round163：合併 keeper 唔好丟 loser 先有嘅欄位。
    /// 以前 mergeDuplicateIfNeeded 只補 cardLast4／sender／
    /// rawMessage／hkdMinor／destination，清掃路徑連
    /// hkdMinor／destination 都冇補——已確認 generated
    /// keeper 配銀行 loser 嗰陣，外幣原檔港幣金額跌返
    /// 估算匯率、用戶喺待確認補嘅標籤／AA 分帳／備註／
    /// AI 建議／收據相全部隨 loser 入垃圾桶唔見。
    /// 空欄先填、標籤 union（model 欄即刻寫，sidecar
    /// 回傳俾 caller save 成功先套用，save 失敗唔留手尾）；
    /// 兩邊都有保留 keeper。備註只搬用戶段，系統標記段
    /// （定期／已合併／退款配對）唔重複搬。
    @MainActor
    static func transferMergedFields(
        keeper: LedgerTransaction, loser: LedgerTransaction
    ) -> [String] {
        // Round167：keeper 欄位係空白字串／零寬（損壞匯入
        // 寫入，唔係 nil／空字串）以前當「已有值」——
        // cardLast4／sender／rawMessage 兩條合併路徑淨
        // check nil，splitInfo／AI 建議／目的地淨 check
        // isEmpty，loser 嗰份真值隨垃圾桶唔見，keeper
        // 留住睇唔到嘅空白。實質空白當空欄填 loser 值；
        // 收據相空 Data（0 byte）同理唔擋 loser 張相。
        func isBlankMergedField(_ value: String?) -> Bool {
            LedgerSearch.strippingInvisibleFormatCharacters(
                value ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
        }
        if isBlankMergedField(keeper.cardLast4),
           !isBlankMergedField(loser.cardLast4) {
            keeper.cardLast4 = loser.cardLast4
        }
        if isBlankMergedField(keeper.sender),
           !isBlankMergedField(loser.sender) {
            keeper.sender = loser.sender
        }
        if isBlankMergedField(keeper.rawMessage),
           !isBlankMergedField(loser.rawMessage) {
            keeper.rawMessage = loser.rawMessage
        }
        // Round171：keeper hkdMinor／cashbackMinor 係負數
        // （損壞匯入寫入，唔係 0=冇）以前 ==0 檢查當已有
        // 值，loser 真值隨垃圾桶唔見、keeper 留住負數
        // 毒統計（同 Round167 空白欄同一類）。非正數當
        // 空欄填 loser 正值；keeper 正值唔俾蓋走。
        if keeper.hkdMinor <= 0 && loser.hkdMinor > 0 {
            keeper.hkdMinor = loser.hkdMinor
        }
        if isBlankMergedField(keeper.destinationAccount)
            && !isBlankMergedField(loser.destinationAccount)
            && keeper.direction == .transfer {
            keeper.destinationAccount = loser.destinationAccount
        }
        if isBlankMergedField(keeper.splitInfo)
            && !isBlankMergedField(loser.splitInfo) {
            keeper.splitInfo = loser.splitInfo
        }
        if isBlankMergedField(keeper.aiSuggestedCategoryRaw)
            && !isBlankMergedField(loser.aiSuggestedCategoryRaw) {
            keeper.aiSuggestedCategoryRaw =
                loser.aiSuggestedCategoryRaw
        }
        if LedgerSearch.normalizedCustomCategoryName(
                keeper.customCategoryName).isEmpty {
            let loserCustom = LedgerSearch
                .normalizedCustomCategoryName(
                    loser.customCategoryName)
            if !loserCustom.isEmpty {
                keeper.customCategoryName = loserCustom
            }
        }
        if keeper.cashbackMinor <= 0
            && loser.cashbackMinor > 0 {
            keeper.cashbackMinor = loser.cashbackMinor
        }
        if (keeper.receiptPhotoData?.isEmpty ?? true)
            && !(loser.receiptPhotoData?.isEmpty ?? true) {
            keeper.receiptPhotoData = loser.receiptPhotoData
        }
        let markers = ["定期交易自動產生", "已合併重複通知",
                       "已退款配對", "退款配對"]
        // Round171：備註去重以前用 keeper.note.contains
        // 子串比——loser 用戶段「旅行」係 keeper 段
        // 「旅行團」嘅子串就當已存在，成段隨垃圾桶唔見。
        // 改逐段身份比（簡繁／大小寫變體都算同一段，
        // 唔重複搬）；keeper 備註實質空白（唔係空字串）
        // 亦唔好砌出「  ・段」。
        func keeperNoteHasSegment(_ segment: String) -> Bool {
            let key = LedgerSearch.identityKey(segment)
            return keeper.note.components(
                separatedBy: CharacterSet(
                    charactersIn: "・;；\n|·•、，—–。！？/／\\＼&＆【】「」『』"))
                .contains {
                    LedgerSearch.identityKey(
                        $0.trimmingCharacters(
                            in: .whitespacesAndNewlines)) == key
                }
        }
        for segment in loser.note.components(
            separatedBy: CharacterSet(charactersIn: "・;；\n|·•、，—–。！？/／\\＼&＆【】「」『』")) {
            let trimmed = segment.trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !markers.contains(where: {
                      noteHasMarker(trimmed, $0)
                  }),
                  !keeperNoteHasSegment(trimmed) else { continue }
            keeper.note = keeper.note.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty
                ? trimmed : keeper.note + "・" + trimmed
        }
        let mergedTags = TagStore.cleanedTags(
            BackupHelper.mergedTags(for: keeper)
                + BackupHelper.mergedTags(for: loser))
        if !mergedTags.isEmpty {
            keeper.tags = BackupHelper.encodeTags(mergedTags)
        }
        return mergedTags
    }

    /// 同一筆消費同時有點卡同通知，合併唔重複入。四條路徑：
    /// (1) 舊路徑（OvernightD 收窄）：金額／貨幣／方向相同、10 分鐘內，
    ///     要有商戶證據，仲要有「唔同來源」證據——sender 唔同、得
    ///     一邊有錢包證據、商戶 alias 寫法唔同（唔同通知管道先會
    ///     寫法唔同）、或者一邊未知／卡名商戶另一邊真商戶（互補
    ///     證據），而且唔可以係同一 sender。以前「商戶相近／同一
    ///     sender／同一卡尾號」本身就係強證據，同一 sender 隔幾分鐘
    ///     真・再買同一樣嘢（港鐵出入閘、幫同事買多支水）會俾食咗；
    ///     同商戶同金額同 sender 正正係真重複消費嘅樣，唔係重複
    ///     通知嘅證據。冇 sender 資訊又寫法完全相同嗰種，寧願入
    ///     多一筆待確認俾用戶忽略，都唔靜默食咗真交易。
    ///     「原文同一金額字串」唔再係證據：金額本身已保證相同，
    ///     唔同商戶同金額（百佳對惠康）會俾佢食咗一筆。
    /// (2) 跨來源路徑（Apple Pay 點卡＋銀行通知）：金額／貨幣相同、
    ///     30 分鐘內、來源唔同（sender 唔同，或者得一邊有錢包／
    ///     Apple Pay／銀包證據）、商戶相近或者一邊未知／卡名商戶；
    ///     方向可以係支出對唔肯定轉賬（銀行通知方向判唔準嗰種），
    ///     合併後保留已知商戶＋支出方向。
    /// (3) 八達通增值路徑：Wallet（Mox 卡）＋Mox（OCL*OCTOPUS 消費）
    ///     ＋八達通 app（增值 +HK$100）三個通知同一筆增值。兩邊都有
    ///     八達通增值證據、30 分鐘內、跨來源或者方向唔同（舊紀錄
    ///     可能係支出），合併成一筆信用卡 → 八達通轉賬；方向以
    ///     轉賬為準，唔俾支出嗰邊搶走。
    /// (4) 訂閱路徑：恰好一邊係定期規則自動產生、另一邊係銀行／捷徑
    ///     待確認（或已確認）紀錄，同一曆日、金額／貨幣／方向／帳本
    ///     相同、商戶正規化後相近（Hutchison Telecom 對
    ///     HUTCHISON TELECOMMUNICATIONS…／3HK／和記電訊都算），
    ///     相隔幾耐都合併——自動產生時間係開 app 嗰刻，銀行扣款通知
    ///     隨時隔幾個鐘先到，30 分鐘窗一定漏（Hutchison -148 兩筆
    ///     同日待確認就係咁嚟）。回贈 +148 係收入、方向唔同，唔會俾
    ///     呢條路徑食咗；兩邊都係自動產生（兩個同額訂閱）亦唔合併。
    /// 防重複消費被食：所有通知路徑都要跨來源／互補證據——同一
    /// sender 再買同一商戶同一金額（唔理隔幾耐、10 分鐘內都計），
    /// 唔合併（係真重複消費）。訂閱路徑只認真・自動產生指紋嗰邊，
    /// 合併後帶備註標記嘅 keeper 唔可以再食同日第二筆同額扣款。
    @MainActor
    static func mergeDuplicateIfNeeded(context: ModelContext, candidate: LedgerTransaction) -> ImportOutcome? {
        // Round53 fuzz3：零／負金額（損壞匯入／規則）唔合併——
        // 以前 legacy／跨來源／八達通路徑冇金額下限，零元
        // candidate 可以合併入同商戶零元紀錄兼升級狀態。
        guard candidate.amountMinor > 0 else { return nil }
        // Round77 fuzz5：candidate 日期 NaN／inf 嗰陣 interval
        // 係 NaN，"> 1800" 比較 false，30 分鐘窗守衛俾繞過，
        // cross-source／八達通路徑可以合併任何日期嘅同額
        // 紀錄。壞日期唔合併，入待確認俾用戶睇。
        guard candidate.createdAt.timeIntervalSince1970.isFinite
        else { return nil }
        // 用金額＋時間窗做 predicate 搜尋，唔好拎最新 50 筆再逐筆
        // 篩——忙嗰陣配對嗰筆會俾 50 筆更新嘅紀錄擠走，合併唔到變重複入帳。
        // 時間窗係 ±30 分鐘同 candidate 嗰個曆日嘅聯集：通知路徑用
        // ±30 分鐘，訂閱路徑要睇到同日任何時間嗰筆。
        // Round53：predicate 唔再 exact 比貨幣——「hkd」／
        // 「ＨＫＤ」／padded 寫法嘅舊紀錄以前 fetch 唔到，
        // 同一筆雙通知合併唔到變重複；貨幣改喺 loop 入面用
        // normalizedCode 比（金額 exact 已經夠窄）。
        let amountMinor = candidate.amountMinor
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: candidate.createdAt)
        let nextDayStart = calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? candidate.createdAt.addingTimeInterval(86_400)
        // Round90 fuzz6：fetch 窗放寬到 ±2 小時，跨午夜
        // 訂閱合併（isSubscriptionMergeTiming）先 fetch
        // 得到尋日 23:xx 嗰筆；通知路徑 interval 守衛
        // 照舊 30 分鐘，唔會因為 fetch 闊咗就合多咗。
        let windowStart = min(dayStart, candidate.createdAt.addingTimeInterval(-7_200))
        let windowEnd = max(nextDayStart, candidate.createdAt.addingTimeInterval(7_200))
        let descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate {
                $0.amountMinor == amountMinor
                    && $0.createdAt >= windowStart
                    && $0.createdAt <= windowEnd
            },
            sortBy: [SortDescriptor(\LedgerTransaction.createdAt, order: .reverse)]
        )
        guard let fetched = try? context.fetch(descriptor) else { return nil }
        // Round37：候選按同 candidate 嘅時間距離排（近行先），
        // 唔好跟 fetch 嘅新至舊次序揀第一筆合格就算——同金額
        // 同商戶有兩筆（10:00 待確認、10:29 已確認），10:02 嚟
        // 嘅重複通知係 10:00 嗰筆嘅，舊次序會合併入 10:29 嗰筆，
        // 10:00 嗰筆留低變重複待確認。距離相同先至待確認行先
        // （合併入待確認唔會靜默改已確認帳目），再用 fingerprint
        // 做穩定 tie-break。
        let recent = fetched.sorted { first, second in
            let firstInterval = abs(first.createdAt.timeIntervalSince(candidate.createdAt))
            let secondInterval = abs(second.createdAt.timeIntervalSince(candidate.createdAt))
            if firstInterval != secondInterval { return firstInterval < secondInterval }
            let firstPending = first.status == .pending && !first.isTrashed
            let secondPending = second.status == .pending && !second.isTrashed
            if firstPending != secondPending { return firstPending }
            return first.fingerprint < second.fingerprint
        }
        // 錢包證據：sender／商戶／戶口／原文任何一處提到錢包點卡。
        func hasWalletEvidence(_ transaction: LedgerTransaction) -> Bool {
            // Round53 fuzz3：haystack 跟 LedgerSearch folding
            // ——「ＷＡＬＬＥＴ」全形／「wal\u{200B}let」零寬／
            // 簡體「钱包」以前認唔出錢包證據，Wallet＋銀行
            // 雙通知合併唔到變重複待確認。
            return hasWalletEvidenceText([
                transaction.sender ?? "",
                transaction.merchant,
                transaction.accountName,
                transaction.rawMessage ?? ""
            ].joined(separator: " "))
        }
        // 唔肯定轉賬：方向係轉賬，但原文冇強轉賬字眼（轉賬成功／
        // 轉帳成功／轉入／還款／增值）。有強字眼嘅係真轉賬，唔可以
        // 同一筆同金額支出合併。
        // 八達通增值證據：商戶／sender／戶口／目的地／原文齊埋判斷，
        // 舊紀錄（方向誤判支出、目的地未填）都認得出。
        func isOctopusTopUpRecord(_ transaction: LedgerTransaction) -> Bool {
            // Round53 fuzz3：目的地身份 folding——「八達通 」
            // padded／「八达通」簡體／夾零寬以前認唔出係
            // 肯定轉賬，俾跨來源路徑當唔肯定轉賬同支出合併。
            if transaction.direction == .transfer
                && LedgerSearch.identityKey(transaction.destinationAccount)
                    == LedgerSearch.identityKey("八達通") {
                return true
            }
            let evidenceText = [
                transaction.sender ?? "",
                transaction.accountName,
                transaction.destinationAccount,
                transaction.rawMessage ?? ""
            ].joined(separator: " ")
            return BankMessageParser.isOctopusTopUp(
                merchant: transaction.merchant, message: evidenceText)
        }
        func isAmbiguousTransfer(_ transaction: LedgerTransaction) -> Bool {
            if transaction.direction != .transfer { return false }
            // 八達通增值係肯定轉賬，唔係唔肯定轉賬：唔可以俾
            // 跨來源路徑將佢同同金額支出（例如 Foodpanda）合併。
            if isOctopusTopUpRecord(transaction) { return false }
            // Round53 fuzz3：原文 folding 先比——簡體「转入／
            // 还款／增值」同英文強轉賬字眼以前認唔出，真轉賬
            // 俾當唔肯定轉賬同同金額支出合併食咗。
            let raw = LedgerSearch.normalized(transaction.rawMessage ?? "")
            let strongWording = [
                "轉賬成功", "轉帳成功", "轉入", "還款", "增值",
                "transfer successful", "transfer success",
                "repayment", "top-up successful", "top up successful"
            ]
            return !strongWording.contains { raw.contains($0) }
        }
        for existing in recent.filter({ !$0.isTrashed }) {
            // Round66 fuzz4：兩邊 fingerprint 都係空（損壞匯入）
            // 以前當同一筆跳過，永遠合併唔到變重複；空指紋唔係身份。
            if !existing.fingerprint.isEmpty
                && existing.fingerprint == candidate.fingerprint { continue }
            // 兩邊都係訂閱自動產生：係兩個同商戶同金額訂閱（例如兩個
            // Apple 68 蚊計劃同日產生），任何路徑都唔可以合併食咗一個。
            // ContinuousRound7 例外：一邊只係銀行紀錄合併後備註帶
            // 標記（指紋唔係 recurring-），另一邊係產生器再跑嘅
            // candidate（規則未推進／用戶改返到期日）——嗰個係
            // 同一筆，唔俾合併就會變返兩筆 Hutchison -148。
            let existingGenerated = isRecurringGenerated(existing)
            let candidateGenerated = isRecurringGenerated(candidate)
            if hasRecurringFingerprint(existing) && hasRecurringFingerprint(candidate) {
                continue
            }
            // 唔跨帳本合併：公司帳本嘅消費唔可以俾個人帳本同金額嗰筆食咗。
            if !FeatureStore.ledgerMatches(existing.ledgerName, candidate.ledgerName) { continue }
            if existing.amountMinor != candidate.amountMinor { continue }
            if CurrencyMinorUnits.normalizedCode(existing.currencyCode)
                != CurrencyMinorUnits.normalizedCode(candidate.currencyCode) { continue }
            // Round66 fuzz4：directionRaw 變體（"Expense"／"支出"／
            // padded，損壞匯入）computed direction 一樣係支出，
            // 以前 exact raw 比唔同就唔合併。跟 enum 比。
            let sameDirection = existing.direction == candidate.direction
            let expenseTransferPair = (existing.direction == .expense && candidate.direction == .transfer)
                || (existing.direction == .transfer && candidate.direction == .expense)
            if !sameDirection && !expenseTransferPair { continue }
            let interval = abs(existing.createdAt.timeIntervalSince(candidate.createdAt))
            // Round77 fuzz5：existing 壞日期同上，唔合併。
            if !interval.isFinite { continue }
            // Round53 fuzz3：未知／佔位商戶用 isRealMerchantName
            // 身份判斷，唔再 exact 比「未知商戶」——padded／
            // 簡體／夾零寬嘅未知寫法以前當已知商戶，similarKnown
            // 成立，兩筆未知消費跨來源合併食一筆。
            let existingRealMerchant =
                BankMessageParser.isRealMerchantName(existing.merchant)
            let candidateRealMerchant =
                BankMessageParser.isRealMerchantName(candidate.merchant)
            // 商戶證據：商戶相近（包括中英 alias，例如麥當勞對
            // MCDONALD'S HK），或者一邊係未知／卡名／付款方式名
            // （例如「未知商戶」「信用卡」「OCTOPUS」）商戶證據唔完整。
            // 兩邊都係已知但唔相近嘅商戶（百佳對惠康）就冇商戶證據，
            // 同一 sender／同一張卡／原文寫住同一金額都唔可以合併——
            // 嗰啲係兩筆真消費。純粹「其中一方係未知商戶」亦唔夠，
            // 仲要下面至少一項強證據，防兩筆未知商戶消費被食一筆。
            let similarKnownMerchant = existingRealMerchant
                && candidateRealMerchant
                && DuplicateDetector.merchantsSimilar(existing.merchant, candidate.merchant)
            let unknownOrCardMerchant = !existingRealMerchant
                || !candidateRealMerchant
            let merchantEvidence = similarKnownMerchant || unknownOrCardMerchant
            // 訂閱路徑（見上面 (4)）：恰好一邊係真・自動產生
            // （recurring- 指紋）＋同曆日＋同方向＋商戶真係相近
            // （未知／卡名商戶唔夠，唔好食咗同日同額嘅未知消費）。
            // OvernightD：以前備註帶「定期交易自動產生」標記嘅
            // keeper 都算自動產生嗰邊，合併完之後同日再有同額同
            // 商戶銀行通知（兩條電話線、兩個 Apple 計劃）會再俾
            // 食，連環食第三、第四筆。而家只認真指紋嗰邊：keeper
            // 對銀行通知唔再行訂閱路徑；產生器重跑（candidate 真
            // 指紋對 keeper 備註標記）仍然合併，唔會變返兩筆。
            // 唔受 30 分鐘窗限制；其他路徑照舊 30 分鐘。
            // Round151：generated keeper 本身已經合併過一次
            // （備註帶「已合併重複通知」、指紋仍係 recurring-）
            // 嗰陣，同日第二筆同額同商戶銀行扣款（第二條
            // 電話線）以前照行訂閱路徑俾食——SliceD 只擋咗
            // 銀行 keeper（指紋唔係 recurring-）嗰種，generated
            // keeper 漏咗。已經消耗咗一筆銀行通知嘅 generated
            // 唔可以再食；產生器重跑 candidate 對銀行 keeper
            // 照合併（candidate 係 recurring 嗰邊，唔受影響）。
            let alreadyMergedGeneratedKeeper =
                hasRecurringFingerprint(existing)
                && !hasRecurringFingerprint(candidate)
                && noteHasMarker(existing.note, "已合併重複通知")
            // Round155：alreadyMergedGeneratedKeeper 唔止
            // 訂閱路徑唔食——以前 legacy／跨來源／八達通
            // 路徑照行，第二條電話線扣款只要 sender 唔同
            // （第一筆銀行 app 通知、第二筆 Wallet／另一
            // 銀行 app）兼 30 分鐘內，照俾 crossSourceMerge
            // 食咗，同 Round151「已消耗一筆銀行通知嘅
            // generated 唔再食第二筆」意圖矛盾。keeper
            // 已經代表咗一筆付款，之後同額同商戶 candidate
            // 一律當另一筆真交易入待確認（寧入多一筆俾
            // 用戶忽略，都唔靜默食真扣款）；產生器重跑
            // candidate 對銀行 keeper 唔受影響（嗰邊
            // existing 唔係 recurring 指紋）。
            if alreadyMergedGeneratedKeeper { continue }
            // Round159：對稱漏網——銀行 keeper 已經合併過
            // generated（備註雙標記、指紋唔係 recurring-）
            // 之後，(a) 第二條訂閱嘅 generated candidate 照行
            // 訂閱路徑俾食；(b) 第二條線銀行扣款只要 sender
            // 唔同兼 30 分鐘內，照俾 crossSource 食。keeper
            // 已經代表 generated＋銀行兩個來源，之後任何
            // candidate 都係新一筆，唯獨產生器重跑同一規則
            // （hash 對得返，見 mergedRecurringFingerprintHash）
            // 先照合併；舊 keeper 冇 hash 嗰陣 generated
            // candidate 維持舊行為（重跑唔變兩筆），銀行
            // candidate 一律入待確認（同 Round155 取捨一致：
            // 寧入多一筆俾用戶忽略，唔靜默食真扣款）。
            let alreadyMergedBankKeeper =
                !hasRecurringFingerprint(existing)
                && noteHasMarker(existing.note, "定期交易自動產生")
                && noteHasMarker(existing.note, "已合併重複通知")
            if alreadyMergedBankKeeper {
                let recordedHash =
                    mergedRecurringFingerprintHash(existing.note)
                let isGeneratorRerun =
                    hasRecurringFingerprint(candidate)
                    && (recordedHash == nil
                        || recordedHash
                            == recurringFingerprintHash(
                                candidate.fingerprint))
                if !isGeneratorRerun { continue }
            }
            let subscriptionMerge = hasRecurringFingerprint(existing)
                    != hasRecurringFingerprint(candidate)
                && sameDirection
                && candidate.amountMinor > 0
                && similarKnownMerchant
                && isSubscriptionMergeTiming(
                    existing: existing.createdAt,
                    candidate: candidate.createdAt,
                    calendar: calendar)
            if interval > 1800 && !subscriptionMerge { continue }
            // sender 正規化（trim＋小寫）：「 Mox 」同「mox」係同一來源，
            // 唔可以因為空白／大小寫就當跨來源合併食咗真重複消費。
            // Round53 fuzz3：跟 LedgerSearch identity——「ＭＯＸ」
            // 全形／「mo\u{200B}x」零寬／「恒生银行」簡體以前
            // 同「Mox」／「恒生銀行」當唔同 sender，同一來源
            // 真重複消費俾跨來源路徑食咗；淨零寬 sender 以前
            // 亦當有 sender 同另一邊唔同。
            func normalizedSender(_ transaction: LedgerTransaction) -> String? {
                // Round66 fuzz4：別名寫法（Mox Bank／匯豐銀行／
                // 銀包）同正名同一來源，唔當跨來源。
                canonicalSenderKey(transaction.sender)
            }
            let existingSender = normalizedSender(existing)
            let candidateSender = normalizedSender(candidate)
            let sameSender = existingSender != nil && existingSender == candidateSender
            let bothSendersDiffer = existingSender != nil && candidateSender != nil
                && existingSender != candidateSender
            // 跨來源證據：sender 唔同，或者得一邊有錢包／Apple Pay／
            // 銀包證據（另一邊係銀行通知）。同一 sender 永遠唔算。
            let exactlyOneWalletSide = hasWalletEvidence(existing) != hasWalletEvidence(candidate)
            let crossSource = !sameSender && (bothSendersDiffer || exactlyOneWalletSide)
            // 舊路徑（10 分鐘、同方向，OvernightD 收窄）：要有商戶
            // 證據，仲要有唔同來源／互補證據，同一 sender 一律唔合：
            // - 跨來源（sender 唔同／一邊錢包證據）；或
            // - 商戶 alias 寫法唔同（麥當勞對 MCDONALD'S HK——同一
            //   管道重複消費寫法會一樣，寫法唔同先似兩個通知講同一筆，
            //   sender 缺失嗰陣先用得，同一 sender 唔計）；或
            // - 一邊未知／卡名商戶、另一邊真商戶（互補證據，同一
            //   sender 唔計：同一 app 連發兩筆，一筆認唔出商戶一筆
            //   認得出，較似兩筆真消費）。
            // 同商戶同金額同卡尾號本身唔再係證據。
            // Round53 fuzz3：寫法唔同要用正規化商戶比——
            // 「麥當勞」對「麥當勞\u{200B}」／全形標點變體
            // 正規化後相同，唔係 alias 證據；以前 lowercased
            // raw 唔同就當兩個管道，冇 sender 嗰陣真重複
            // 消費俾 legacy 路徑合併食咗。麥當勞對
            // MCDONALD'S 正規化後仍然唔同，照計證據。
            let merchantsDiffer =
                DuplicateDetector.normalizedMerchant(existing.merchant)
                != DuplicateDetector.normalizedMerchant(candidate.merchant)
            let aliasSpellingEvidence = similarKnownMerchant && merchantsDiffer && !sameSender
            let complementaryMerchantEvidence = unknownOrCardMerchant
                && existingRealMerchant != candidateRealMerchant
                && !sameSender
            // Round37：兩邊都唔係真商戶（未知＋未知、卡名＋未知）
            // 嗰陣，「sender 唔同」本身唔係同一筆嘅證據——支付寶
            // 未知消費同微信未知消費同金額、30 分鐘內係兩筆真消費，
            // 以前跨來源路徑會食咗一筆，用戶喺待確認都發現唔到。
            // 要再有強證據先合：同一張卡尾號（兩邊都有先計），
            // 或者得一邊有錢包點卡證據（Wallet 未知＋銀行未知
            // 先係經典同一筆雙通知）。八達通增值路徑唔受影響
            // （兩邊增值證據本身夠強），訂閱路徑一早要真商戶相近。
            let bothNonRealMerchant = !existingRealMerchant
                && !candidateRealMerchant
            // Round53 fuzz3：卡尾號身份比——舊紀錄「１２３４」
            // 全形／「••1234」遮罩／padded 同「1234」係同一
            // 張卡，以前 exact 對唔上，未知＋未知同卡雙通知
            // 合併唔到。抽 ASCII／全形數字尾四位先比。
            func normalizedCardLast4(_ value: String?) -> String? {
                guard let value = value else { return nil }
                let digits = LedgerSearch.normalized(value)
                    .filter { $0.isNumber && $0.isASCII }
                guard digits.count >= 4 else { return nil }
                return String(digits.suffix(4))
            }
            let existingCard = normalizedCardLast4(existing.cardLast4)
            let sameCardEvidence = existingCard != nil
                && existingCard == normalizedCardLast4(candidate.cardLast4)
            let nonRealMerchantEvidenceOK = !bothNonRealMerchant
                || sameCardEvidence || exactlyOneWalletSide
            let legacyMerge = interval <= 600 && sameDirection && merchantEvidence
                && nonRealMerchantEvidenceOK
                && (crossSource || aliasSpellingEvidence || complementaryMerchantEvidence)
            // 跨來源路徑（30 分鐘）：一定要跨來源，同一 sender 唔合併，
            // 防真重複消費被食。商戶要相近，或者一邊未知／卡名商戶。
            // 方向同方向，或者支出對唔肯定轉賬（有強轉賬字眼嘅真
            // 轉賬唔合併）。
            let ambiguousTransferPair = expenseTransferPair
                && (isAmbiguousTransfer(existing) || isAmbiguousTransfer(candidate))
            let crossSourceMerge = crossSource && merchantEvidence
                && nonRealMerchantEvidenceOK
                && (sameDirection || ambiguousTransferPair)
            // 八達通增值路徑：兩邊都有增值證據就合併，方向支出對
            // 轉賬都合併（Mox 寫「消費」嗰邊可能係舊嘅支出紀錄）。
            // 一定要跨來源或者方向唔同；OvernightD 移除「10 分鐘內
            // 無條件合併」——同一 sender 隔 8 分鐘再增值同一金額
            // （幫家人增值、自動增值後手動再增）係真第二次增值，
            // 以前俾 interval <= 600 食咗，同註解意圖矛盾。
            let octopusTopUpPair = isOctopusTopUpRecord(existing)
                && isOctopusTopUpRecord(candidate)
            // Round147：同一 sender 永遠唔合併呢條規則八達通
            // 路徑以前漏咗——同一 app 連發兩次增值、一筆判
            // 支出一筆判轉賬，靠 expenseTransferPair 就合併
            // 食咗第二次真增值。方向唔同只喺 sender 缺失／
            // 跨來源嗰陣先算證據。
            let octopusTopUpMerge = octopusTopUpPair
                && !sameSender
                && (crossSource || expenseTransferPair)
            if legacyMerge || crossSourceMerge || octopusTopUpMerge || subscriptionMerge {
                // Round37：合併前 existing 嘅核對標記先記低——下面
                // 商戶／方向升級會清走標記，但「繼承已確認」要跟
                // 合併前狀態判，唔好俾升級順手繞過核對（見
                // MergeConfirmPolicy）。
                let existingNeedsReviewBeforeMerge = existing.needsReview
                // 保留一筆：優先已知商戶＋支出方向；八達通增值例外，
                // 方向以轉賬為準（信用卡 → 八達通），支出嗰邊唔搶。
                var merchantUpgraded = false
                var directionUpgraded = false
                if octopusTopUpPair {
                    existing.merchant = "八達通"
                    existing.categoryRaw = ExpenseCategory.transport.rawValue
                    existing.directionRaw = TransactionDirection.transfer.rawValue
                    existing.destinationAccount = "八達通"
                    // Round53 fuzz3：資金戶口身份比——padded／
                    // 簡體「八达通」／淨零寬戶口以前當資金來源，
                    // 合併後變八達通轉去八達通自己／睇唔到戶口。
                    let fundingAccount = [existing.accountName, candidate.accountName]
                        .first {
                            let key = LedgerSearch.identityKey($0)
                            return !key.isEmpty
                                && key != LedgerSearch.identityKey("八達通")
                                && key != LedgerSearch.identityKey("現金")
                        }
                    existing.accountName = fundingAccount ?? "信用卡"
                    merchantUpgraded = true
                    directionUpgraded = true
                } else if !existingRealMerchant && candidateRealMerchant {
                    existing.merchant = candidate.merchant
                    existing.categoryRaw = candidate.categoryRaw
                    // Round16：candidate 全空格自訂名唔可以蓋走
                    // existing 好地地嘅自訂分類；padded 名 trim 先存。
                    let candidateCustom = LedgerSearch
                        .normalizedCustomCategoryName(candidate.customCategoryName)
                    if !candidateCustom.isEmpty {
                        existing.customCategoryName = candidateCustom
                    }
                    merchantUpgraded = true
                } else if !existingRealMerchant
                    && LedgerSearch.identityKey(candidate.merchant)
                        != LedgerSearch.identityKey(BankMessageParser.unknownMerchant)
                    && candidate.merchant.count > existing.merchant.count {
                    // 兩邊都唔係真商戶名（例如 OCTOPUS 對八達通）：留較長嗰個。
                    existing.merchant = candidate.merchant
                    merchantUpgraded = true
                } else if existing.category == .other && candidate.category != .other
                    && similarKnownMerchant {
                    existing.categoryRaw = candidate.categoryRaw
                    // Round102：分類升級嗰陣自訂名一齊跟，
                    // 唔係統計歸 candidate 分類、顯示名又
                    // 停喺舊自訂名，兩邊對唔上（商戶升級
                    // 路徑一早有跟，呢度漏咗）。
                    let candidateCustom = LedgerSearch
                        .normalizedCustomCategoryName(candidate.customCategoryName)
                    if !candidateCustom.isEmpty {
                        existing.customCategoryName = candidateCustom
                    }
                }
                // Round102：商戶由未知升級做真商戶嗰陣，
                // 戶口仲係泛稱（現金／信用卡／銀行，推斷
                // 唔到嗰種）而 candidate 有實名戶口就跟
                // candidate——以前合併保留現金戶口，結餘
                // 扣錯邊、candidate 嗰邊實名戶口又冇咗
                // 呢筆。兩邊都實名唔郁（保留 existing）。
                // Round227：泛稱戶口升級唔再綁 merchantUpgraded
                // ——兩邊都係真商戶相近（麥當勞對 MCDONALD'S）
                // 嗰陣商戶冇升級，keeper 戶口仲係推斷嘅現金／
                // 信用卡、candidate 有實名戶口（匯豐信用卡）
                // 以前照俾丟棄，結餘扣錯邊。泛稱→實名先跟，
                // 兩邊實名照舊保留 keeper；八達通路徑唔受影響。
                if !octopusTopUpPair {
                    // Round231：泛稱加戶口後綴寫法
                    // （現金戶口／銀行戶口／信用卡戶口／
                    // cash account，canonical 戶口表
                    // 一早映射做泛稱）以前唔喺表入面——
                    // keeper 係「銀行戶口」唔升級跟實名，
                    // candidate 係「銀行戶口」反而當實名
                    // 蓋走 keeper 現金，兩邊都錯。
                    let genericAccounts: Set<String> = [
                        "", "現金", "信用卡", "銀行",
                        "cash", "credit card", "bank",
                        "現金戶口", "銀行戶口", "信用卡戶口",
                        "現金帳戶", "銀行帳戶", "信用卡帳戶",
                        "cash account", "bank account",
                        "credit card account", "credit cards",
                        // Round239：泛稱戶口類型名
                        // （儲蓄／綜合／往來／活期／
                        // 定期戶口，canonical 後綴表
                        // 一早當類型後綴剝）以前唔喺
                        // 表——keeper 係「儲蓄戶口」
                        // 唔升級跟 candidate 實名
                        // 「匯豐儲蓄戶口」，candidate
                        // 係「儲蓄戶口」反而當實名蓋
                        // 走 keeper 現金，兩邊都錯。
                        "儲蓄戶口", "儲蓄帳戶", "綜合戶口",
                        "往來戶口", "活期戶口", "定期戶口",
                        "savings account",
                        "current account",
                        "checking account",
                        // Round243：其餘泛稱戶口
                        // 類型名（支票／外幣／
                        // 港元／美元／存款戶口，
                        // canonical 類型後綴表
                        // 一早有支票／外幣／港元
                        // ／美元；扣賬卡／借記卡
                        // ／預付卡／電子錢包／
                        // 錢包，非商戶表一早當
                        // 泛稱）以前唔喺表——
                        // keeper「支票戶口」唔
                        // 升級跟 candidate 實名
                        // 「匯豐支票戶口」，
                        // candidate「電子錢包」
                        // 反而當實名蓋走 keeper
                        // 現金，兩邊都錯。兩邊
                        // 實名照舊保留 keeper。
                        "支票戶口", "支票帳戶",
                        "支票賬戶", "外幣戶口",
                        "外幣帳戶", "港元戶口",
                        "港幣戶口", "美元戶口",
                        "存款戶口", "存款帳戶",
                        "扣賬卡", "扣帳卡",
                        "借記卡", "預付卡",
                        "電子錢包", "錢包",
                        "儲蓄", "活期", "定期",
                        "cheque account",
                        "deposit account",
                        "foreign currency account",
                        "debit card",
                        "prepaid card",
                        "e-wallet", "ewallet",
                        "wallet",
                        // Round247：其餘泛稱戶口
                        // 類型名（投資／證券／
                        // 按揭／貸款戶口、活期／
                        // 定期／儲蓄存款）以前唔
                        // 喺表——keeper「證券戶口」
                        // 唔升級跟實名，candidate
                        // 「投資戶口」反而當實名蓋
                        // 走 keeper 現金。兩邊實名
                        // 照舊保留 keeper。
                        "投資戶口", "投資帳戶",
                        "證券戶口", "證券帳戶",
                        "證券賬戶", "按揭戶口",
                        "貸款戶口", "貸款帳戶",
                        "活期存款", "定期存款",
                        "儲蓄存款",
                        "investment account",
                        "securities account",
                        "mortgage account",
                        "loan account", "savings",
                        "current", "cheque",
                        "checking", "deposit",
                        // Round251：其餘泛稱戶口類型名
                        // （強積金／退休／保險／基金／
                        // 股票／外匯／聯名戶口）以前唔
                        // 喺表——keeper「強積金戶口」唔
                        // 升級跟 candidate 實名，candidate
                        // 「保險戶口」反而當實名蓋走
                        // keeper 現金。兩邊實名照舊保留。
                        "強積金戶口", "強積金帳戶",
                        "強積金", "退休金戶口",
                        "退休戶口", "保險戶口",
                        "保險帳戶", "基金戶口",
                        "股票戶口", "外匯戶口",
                        "聯名戶口", "信託戶口",
                        "mpf account", "mpf",
                        "pension account",
                        "insurance account",
                        "fund account",
                        "brokerage account",
                        "trading account",
                        "margin account",
                        "joint account",
                        "trust account",
                        // Round255：其餘泛稱戶口變體
                        // （綜合／往來／活期／定期／
                        // 按揭／退休／基金／股票／
                        // 外匯／聯名／信託帳戶寫法、
                        // 簡體 folding 後强積金／综合
                        // 帳戶、個人／公司／學生／
                        // 數碼／期貨／期權／債券／
                        // 加密貨幣／港股美股戶口、
                        // 主卡／附屬卡／虛擬卡）以前
                        // 唔喺表——keeper 唔升級跟實名，
                        // candidate 反而當實名蓋走
                        // keeper 現金。兩邊實名保留。
                        "綜合帳戶", "綜合賬戶",
                        "往來帳戶", "活期帳戶",
                        "定期帳戶", "按揭帳戶",
                        "退休帳戶", "退休金帳戶",
                        "基金帳戶", "股票帳戶",
                        "外匯帳戶", "聯名帳戶",
                        "信託帳戶", "强積金帳戶",
                        "强積金戶口", "综合帳戶",
                        "个人帳戶", "個人戶口",
                        "個人帳戶", "公司戶口",
                        "公司帳戶", "企業戶口",
                        "學生戶口", "青年戶口",
                        "兒童戶口", "數碼戶口",
                        "網上戶口", "期貨戶口",
                        "期權戶口", "債券戶口",
                        "加密貨幣戶口", "港股戶口",
                        "美股戶口", "主卡", "附屬卡",
                        "虛擬卡", "personal account",
                        "business account",
                        "corporate account",
                        "student account",
                        "youth account",
                        "digital account",
                        "online account",
                        "futures account",
                        "options account",
                        "bond account",
                        "crypto account",
                        "virtual card",
                        "supplementary card",
                        "principal card",
                        // Round259：其餘泛稱戶口（禮品／
                        // 儲值／會員卡、積分／里數／
                        // 交通卡、帳戶寫法變體）以前唔
                        // 喺表——keeper 唔升級跟實名，
                        // candidate 反而當實名蓋走現金。
                        "禮品卡", "儲值卡", "會員卡",
                        "積分卡", "積分戶口", "積分帳戶",
                        "里數戶口", "里數帳戶", "交通卡",
                        "外幣帳戶", "港元帳戶", "港幣帳戶",
                        "美元帳戶", "企業帳戶", "學生帳戶",
                        "青年帳戶", "兒童帳戶", "數碼帳戶",
                        "網上帳戶", "gift card",
                        "stored value card",
                        "membership card",
                        "points account",
                        "miles account", "transit card"
                    ]
                    let existingKey = LedgerSearch
                        .identityKey(existing.accountName)
                    let candidateKey = LedgerSearch
                        .identityKey(candidate.accountName)
                    if genericAccounts.contains(existingKey),
                       !candidateKey.isEmpty,
                       !genericAccounts.contains(candidateKey) {
                        existing.accountName = candidate.accountName
                    }
                }
                if !octopusTopUpPair
                    && existing.direction == .transfer
                    && candidate.direction == .expense {
                    existing.directionRaw = TransactionDirection.expense.rawValue
                    directionUpgraded = true
                }
                if existing.cardLast4 == nil && candidate.cardLast4 != nil {
                    existing.cardLast4 = candidate.cardLast4
                }
                if existing.sender == nil && candidate.sender != nil {
                    existing.sender = candidate.sender
                }
                if existing.rawMessage == nil && candidate.rawMessage != nil {
                    existing.rawMessage = candidate.rawMessage
                }
                // Round129：合併唔好丟棄 candidate 先有嘅
                // 資料——外幣原檔港幣金額（keeper 冇就跟
                // candidate，唔好跌返估算匯率）、轉賬目的地
                // （keeper 空而 candidate 有，結餘唔好當
                // 轉出外部）。兩邊都有就保留 keeper。
                if existing.hkdMinor == 0 && candidate.hkdMinor > 0 {
                    existing.hkdMinor = candidate.hkdMinor
                }
                if existing.destinationAccount.isEmpty
                    && !candidate.destinationAccount.isEmpty
                    && existing.direction == .transfer {
                    existing.destinationAccount = candidate.destinationAccount
                }
                // Round163：candidate 先有嘅標籤／分帳／備註等
                // 一併搬入 keeper（見 transferMergedFields）；
                // sidecar 標籤 save 成功先寫。
                let mergedTagsToApply = transferMergedFields(
                    keeper: existing, loser: candidate)
                if subscriptionMerge && existingGenerated && !candidateGenerated {
                    // 保留嗰筆係自動產生，時間係開 app 嗰刻唔係扣款時間：
                    // 用返銀行通知嗰個時間；商戶／分類／戶口保留規則嗰套
                    // （用戶自己定嘅名好過銀行 descriptor）。
                    existing.createdAt = candidate.createdAt
                }
                // 合併後商戶／方向已經肯定，candidate 又冇待確認原因，
                // 就唔使再標待確認（狀態仍然係待確認隊列，唔受影響）。
                // 訂閱合併同理：金額＋商戶＋同日對上，身份已經肯定。
                if (merchantUpgraded || directionUpgraded || subscriptionMerge)
                    && !candidate.needsReview {
                    existing.needsReview = false
                }
                // 狀態繼承：任何一邊已確認（例如第二個通知俾信任商戶／
                // 金額門檻自動確認），保留嗰筆就已確認，唔使用戶再撳
                // 一次；待確認嗰邊唔可以將已確認嗰筆拉返去待確認。
                // OvernightD：candidate 自己標咗「請核對」嗰陣唔可以
                // 靠合併將 existing 升級做已確認兼清走核對標記——
                // 自動確認而家唔會產生呢種 candidate，但舊資料／其他
                // 路徑造出嚟嗰陣要守住，唔好俾合併變成繞過核對嘅後門。
                if MergeConfirmPolicy.canInheritConfirmed(
                    existingNeedsReview: existingNeedsReviewBeforeMerge,
                    candidateStatus: candidate.status,
                    candidateNeedsReview: candidate.needsReview) {
                    existing.status = .confirmed
                    existing.needsReview = false
                } else if existing.status == .confirmed
                    && !existingNeedsReviewBeforeMerge
                    && !candidate.needsReview {
                    existing.needsReview = false
                }
                // OvernightD：合併升級做已確認嗰陣補計回贈（candidate
                // 嗰邊計咗都會隨合併丟棄），同手動確認一致。
                if existing.status == .confirmed && existing.cashbackMinor == 0 {
                    existing.cashbackMinor = CashbackHelper.cashbackMinor(for: existing)
                }
                if subscriptionMerge && !noteHasMarker(existing.note, "定期交易自動產生") {
                    // 保留嗰筆係銀行紀錄嗰陣都帶住訂閱標記，俾清掃／
                    // 產生器重跑認得出已經合併過（OvernightD：標記本身
                    // 唔再令佢可以再食同日第二筆銀行通知）。
                    // Round159：candidate 係 generated 嗰陣標記段
                    // 帶埋佢指紋 hash，之後分得開重跑同第二條
                    // 訂閱（見 mergedRecurringFingerprintHash）；
                    // existing 本身係 generated 就唔使（指紋仲喺度）。
                    let marker = hasRecurringFingerprint(candidate)
                        && !hasRecurringFingerprint(existing)
                        ? "定期交易自動產生："
                            + recurringFingerprintHash(
                                candidate.fingerprint)
                        : "定期交易自動產生"
                    existing.note = existing.note.isEmpty
                        ? marker : existing.note + "・" + marker
                }
                if !noteHasMarker(existing.note, "已合併重複通知") {
                    existing.note = existing.note.isEmpty ? "已合併重複通知" : existing.note + "・已合併重複通知"
                }
                do {
                    try context.save()
                } catch {
                    // Round37：合併 save 失敗唔可以照回 duplicate——
                    // existing 嘅改動留喺 context，下一次任何 save
                    // 會靜靜雞提交，candidate 又俾當重複丟棄，兩邊
                    // 都唔啱。rollback 之後回 nil，caller 照入
                    // candidate 做待確認（寧入多一筆俾用戶忽略，
                    // 好過靜默食咗）；caller save 再失敗會照報錯。
                    context.rollback()
                    return nil
                }
                if !mergedTagsToApply.isEmpty {
                    TagStore.setTags(mergedTagsToApply, for: existing)
                }
                // Round9：合併可能將 pending 升級做已確認，預算總額即刻變——
                // 以前直接 return duplicate 唔 check，跨預算嗰刻漏彈。
                // 異常 fingerprint 去重，唔會因合併重彈。
                if existing.status == .confirmed {
                    NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: existing)
                }
                return .duplicate
            }
        }
        return nil
    }

    /// 清掃已經入咗帳嘅訂閱重複：自動產生嗰筆同銀行待確認嗰筆
    /// 同曆日、同金額／貨幣／方向／帳本、商戶正規化後相近，就合併
    /// 成一筆（Hutchison -148 自動產生＋銀行 -148 兩筆待確認嗰種，
    /// 修復之前已經入咗帳、mergeDuplicateIfNeeded 唔會再行到）。
    /// 保留邊筆：已確認贏待確認；同狀態保留銀行嗰筆（有原文／卡尾號）。
    /// 輸嗰筆入垃圾桶（可還原），唔直接刪。兩邊都已確認唔郁——
    /// 用戶可能真係有兩筆同額扣款，唔好自動改已確認帳目。
    /// 回贈 +148 係收入，方向唔同，唔會俾清掃掂到。
    /// 範圍：待確認嘅自動產生（幾舊都掃）＋近 92 日已確認嘅自動
    /// 產生（配同日仲係待確認嘅銀行紀錄）；再舊嘅已確認訂閱唔掃，
    /// 免得每次開 app 逐筆查成年歷史。
    @MainActor
    static func mergeExistingSubscriptionDuplicates(context: ModelContext) {
        let pendingRaw = TransactionStatus.pending.rawValue
        let recentCutoff = Date().addingTimeInterval(-92 * 86_400)
        let descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate {
                !$0.isTrashed
                    && ($0.statusRaw == pendingRaw || $0.createdAt >= recentCutoff)
            }
        )
        guard let fetched = try? context.fetch(descriptor) else { return }
        // OvernightD：清掃只由真・自動產生（recurring- 指紋）觸發。
        // 以前備註帶標記嘅 keeper 都係觸發者，同日第二筆同額同商戶
        // 銀行扣款會俾清掃合併入垃圾桶（連環食）。keeper 做對手
        // 仍然得（產生器重跑出嚟嘅真指紋 duplicate 配返 keeper）。
        // Round151：已經合併過銀行通知嘅 generated（備註
        // 帶「已合併重複通知」）唔再做清掃觸發者——以前
        // 同日第二筆同額銀行扣款會俾清掃配返佢，其中一筆
        // 掉垃圾桶食咗。產生器重跑 duplicate（備註淨係
        // 「定期交易自動產生」）照掃、照合併入銀行 keeper。
        let generatedRecords = fetched.filter {
            hasRecurringFingerprint($0)
                && !noteHasMarker($0.note, "已合併重複通知")
        }
        if generatedRecords.isEmpty { return }
        let calendar = Calendar.current
        var changed = false
        // Round66 fuzz4：同一次清掃入面，一筆銀行紀錄只可以做
        // 一次對手——兩個同額同商戶訂閱＋一筆銀行通知嗰陣，
        // 第一個 generated 合併完，第二個 generated 以前會再
        // 配返同一 keeper，將第二個訂閱都掉垃圾桶食咗。
        var consumedCounterparts: Set<ObjectIdentifier> = []
        // Round163：清掃標籤 sidecar 轉移等 save 成功先套用。
        var tagTransfers: [(LedgerTransaction, [String])] = []
        for generated in generatedRecords where !generated.isTrashed && generated.amountMinor > 0 {
            let amountMinor = generated.amountMinor
            let dayStart = calendar.startOfDay(for: generated.createdAt)
            let nextDayStart = calendar.date(byAdding: .day, value: 1, to: dayStart)
                ?? generated.createdAt.addingTimeInterval(86_400)
            // Round90 fuzz6：清掃同 merge 一把尺——跨午夜
            // 相隔唔過 2 小時都係同一筆（見
            // isSubscriptionMergeTiming），fetch 窗兩邊
            // 各放寬 2 小時，filter 再用 timing 條件收窄，
            // 唔會掃到隔日第二筆。
            let windowStart = min(
                dayStart, generated.createdAt.addingTimeInterval(-7_200))
            let windowEnd = max(
                nextDayStart, generated.createdAt.addingTimeInterval(7_200))
            // Round53 fuzz3：貨幣唔入 predicate exact 比，
            // filter 入面用 normalizedCode（同 merge 一致）。
            let sameDayDescriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate {
                    $0.amountMinor == amountMinor
                        && $0.createdAt >= windowStart
                        && $0.createdAt < windowEnd
                }
            )
            guard let sameDay = try? context.fetch(sameDayDescriptor) else { continue }
            let counterpart = sameDay
                .filter { other in
                    other !== generated
                        && !consumedCounterparts.contains(ObjectIdentifier(other))
                        && !other.isTrashed
                        // ContinuousRound7：generated 係真・自動產生
                        // 嗰陣，合併過嘅銀行紀錄（備註標記）都係
                        // 同一筆對手；generated 本身只係備註標記
                        // 嗰陣唔好將另一個同額訂閱嘅銀行紀錄當對手。
                        && (hasRecurringFingerprint(generated)
                            ? !hasRecurringFingerprint(other)
                            : !isRecurringGenerated(other))
                        && FeatureStore.ledgerMatches(other.ledgerName, generated.ledgerName)
                        && CurrencyMinorUnits.normalizedCode(other.currencyCode)
                            == CurrencyMinorUnits.normalizedCode(generated.currencyCode)
                        && other.direction == generated.direction
                        // Round53 fuzz3：未知／佔位商戶身份判斷，
                        // padded／簡體未知寫法唔再當真商戶配對。
                        && BankMessageParser.isRealMerchantName(other.merchant)
                        && BankMessageParser.isRealMerchantName(generated.merchant)
                        && DuplicateDetector.merchantsSimilar(other.merchant, generated.merchant)
                        && isSubscriptionMergeTiming(
                            existing: other.createdAt,
                            candidate: generated.createdAt,
                            calendar: calendar)
                        && !(other.status == .confirmed && generated.status == .confirmed)
                        // Round159：對手係已合併 generated 嘅
                        // 銀行 keeper（雙標記）嗰陣，hash 唔同
                        // 嘅 generated 係第二條訂閱，唔可以俾
                        // 清掃配返 keeper 掉垃圾桶；hash 相同
                        // （重跑 duplicate）／舊 keeper 冇 hash
                        // 照舊合併（見 mergeDuplicateIfNeeded）。
                        && !(noteHasMarker(other.note, "定期交易自動產生")
                            && noteHasMarker(other.note, "已合併重複通知")
                            && mergedRecurringFingerprintHash(other.note)
                                .map {
                                    $0 != recurringFingerprintHash(
                                        generated.fingerprint)
                                } ?? false)
                }
                .min {
                    let firstInterval = abs($0.createdAt.timeIntervalSince(generated.createdAt))
                    let secondInterval = abs($1.createdAt.timeIntervalSince(generated.createdAt))
                    if firstInterval != secondInterval {
                        return firstInterval < secondInterval
                    }
                    return $0.fingerprint < $1.fingerprint
                }
            guard let counterpart = counterpart else { continue }
            consumedCounterparts.insert(ObjectIdentifier(counterpart))
            consumedCounterparts.insert(ObjectIdentifier(generated))
            // 已確認贏；同狀態保留銀行嗰筆。
            let keeper = generated.status == .confirmed && counterpart.status != .confirmed
                ? generated : counterpart
            let loser = keeper === generated ? counterpart : generated
            if keeper.cardLast4 == nil && loser.cardLast4 != nil {
                keeper.cardLast4 = loser.cardLast4
            }
            if keeper.sender == nil && loser.sender != nil {
                keeper.sender = loser.sender
            }
            if keeper.rawMessage == nil && loser.rawMessage != nil {
                keeper.rawMessage = loser.rawMessage
            }
            // Round163：loser 先有嘅 hkdMinor／標籤／分帳／
            // 備註等搬入 keeper，唔好隨垃圾桶唔見。
            let mergedTags = transferMergedFields(
                keeper: keeper, loser: loser)
            if !mergedTags.isEmpty {
                tagTransfers.append((keeper, mergedTags))
            }
            if keeper === generated {
                // 保留自動產生嗰筆嗰陣，時間用返銀行扣款時間。
                keeper.createdAt = counterpart.createdAt
            }
            // Round53 fuzz3：唔再因為 loser 冇標記就清走
            // keeper 嘅「請核對」——keeper 標記可能係金額
            // 欄位唔一致嗰種，清掃合併唔代表疑點解咗
            // （同 round37 MergeConfirmPolicy 同一道理，
            // 清掃路徑漏咗）。keeper 本身冇標記就照舊冇。
            if loser.needsReview {
                keeper.needsReview = true
            }
            if !noteHasMarker(keeper.note, "定期交易自動產生") {
                // Round159：keeper 係銀行嗰筆嗰陣標記段帶
                // generated 指紋 hash（同 mergeDuplicateIfNeeded
                // 一把尺），之後第二條訂閱 generated 唔會俾
                // 清掃／merge 食咗；keeper 本身係 generated
                // 就唔使（指紋仲喺度）。
                let marker = keeper === generated
                    ? "定期交易自動產生"
                    : "定期交易自動產生："
                        + recurringFingerprintHash(
                            generated.fingerprint)
                keeper.note = keeper.note.isEmpty
                    ? marker : keeper.note + "・" + marker
            }
            if !noteHasMarker(keeper.note, "已合併重複通知") {
                keeper.note = keeper.note.isEmpty
                    ? "已合併重複通知" : keeper.note + "・已合併重複通知"
            }
            loser.moveToTrash()
            changed = true
        }
        if changed {
            do {
                try context.save()
                for (keeper, tags) in tagTransfers {
                    TagStore.setTags(tags, for: keeper)
                }
            } catch {
                // Round37：清掃 save 失敗要 rollback，唔好將
                // loser 掉垃圾桶／keeper 改動留喺 context 等
                // 下一次 save 靜靜雞提交；下次開 app 再清掃。
                context.rollback()
            }
        }
    }

    /// 退款配對：收入（退款）同之前同商戶同金額支出配對，備註標記。
    /// 商戶用 alias 相近判斷（莎莎對 SASA、麥當勞對 MCDONALD'S HK 都配到），
    /// 唔配垃圾桶、唔配未來嘅消費、未知商戶唔配，同一筆消費唔俾兩個
    /// 退款重複配對（配咗嘅消費備註標「已退款配對」）。
    /// 退款通知早過消費通知入帳嗰陣，消費入帳嗰陣補配對返。
    @MainActor
    static func applyRefundMatching(context: ModelContext, transaction: LedgerTransaction) {
        guard transaction.direction == .income || transaction.direction == .expense else { return }
        // Round53 fuzz3：零／負金額唔配對，免得損壞紀錄
        // 互相標「已退款配對」污染備註兼擋住真配對。
        guard transaction.amountMinor > 0 else { return }
        // Round77 fuzz5：壞日期唔配對，免得排序／未來守衛
        // 比較全部 false 嗰陣亂配。
        guard transaction.createdAt.timeIntervalSince1970.isFinite
        else { return }
        guard BankMessageParser.isRealMerchantName(transaction.merchant) else { return }
        // 用金額做 predicate，唔好拎最新 200 筆再篩——配對嗰筆
        // 會俾更新嘅紀錄擠走。貨幣改 normalizedCode 比
        // （Round53：hkd／全形寫法以前 fetch 唔到配唔到）。
        let amountMinor = transaction.amountMinor
        let descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate {
                $0.amountMinor == amountMinor
            },
            sortBy: [SortDescriptor(\LedgerTransaction.createdAt, order: .reverse)]
        )
        guard let fetchedAll = try? context.fetch(descriptor) else { return }
        // Round37：配對候選按時間距離排，唔好跟新至舊揀第一筆——
        // 退款之後 20 分鐘有一筆同商戶同金額新消費嗰陣，舊次序
        // 會將退款配去未來嗰筆（容許 +30 分鐘通知時差嘅守衛擋
        // 唔住），真正俾退款嗰筆舊消費反而冇標記，之後仲可以
        // 俾第二個退款再配。距離相同用 fingerprint 穩定排序。
        let all = fetchedAll.sorted { first, second in
            let firstInterval = abs(first.createdAt.timeIntervalSince(transaction.createdAt))
            let secondInterval = abs(second.createdAt.timeIntervalSince(transaction.createdAt))
            if firstInterval != secondInterval { return firstInterval < secondInterval }
            return first.fingerprint < second.fingerprint
        }
        // Round66 fuzz4：非退款收入（現金回贈／薪金／花紅／
        // 利息）同商戶同金額以前照配退款——Hutchison 回贈
        // +148 配咗 -148 消費，備註污染兼擋住之後真退款配對。
        // 原文／備註有呢啲字眼嘅收入唔做退款配對（兩邊分支）。
        func isNonRefundIncome(_ tx: LedgerTransaction) -> Bool {
            let haystack = LedgerSearch.normalized(
                (tx.rawMessage ?? "") + " " + tx.note + " " + tx.merchant)
            // Round77 fuzz5：英文／同義寫法（interest／cash
            // back／rebate／payroll／獎金／津貼）以前漏，
            // 銀行利息 +68 會配銀行收費 -68 當退款。
            let wording = [
                "回贈", "現金回贈", "cashback", "cash back",
                "cash-back", "rebate", "回扣", "薪金", "工資",
                // Round102：薪金同義詞同分類身份同一把尺
                // （薪酬／月薪／雙糧／佣金 round91 一早歸
                // 薪金）——以前呢度漏咗，月薪收入同同商戶
                // 同額支出配咗退款、擋住之後真退款配對。
                "薪酬", "月薪", "雙糧", "佣金", "commission",
                "出糧", "薪俸", "payroll", "wages", "花紅",
                "獎金", "獎賞", "津貼", "補貼", "bonus",
                "salary", "利息", "interest", "股息", "dividend",
                "reward"
            ]
            return wording.contains { haystack.contains($0) }
        }
        func merchantsMatch(_ first: String, _ second: String) -> Bool {
            BankMessageParser.isRealMerchantName(first)
                && BankMessageParser.isRealMerchantName(second)
                && DuplicateDetector.merchantsSimilar(first, second)
        }
        if transaction.direction == .income {
            if isNonRefundIncome(transaction) { return }
            for existing in all {
                if existing === transaction || existing.isTrashed { continue }
                if !FeatureStore.ledgerMatches(existing.ledgerName, transaction.ledgerName) { continue }
                if CurrencyMinorUnits.normalizedCode(existing.currencyCode)
                    != CurrencyMinorUnits.normalizedCode(transaction.currencyCode) { continue }
                guard existing.direction == .expense else { continue }
                if noteHasMarker(existing.note, "已退款配對") { continue }
                // 退款唔可以配未來嘅消費（容許通知時間差 30 分鐘）。
                guard existing.createdAt <= transaction.createdAt.addingTimeInterval(1800)
                else { continue }
                guard merchantsMatch(existing.merchant, transaction.merchant) else { continue }
                let label = "退款配對：" + existing.merchant
                transaction.note = transaction.note.isEmpty ? label : transaction.note + "・" + label
                existing.note = existing.note.isEmpty
                    ? "已退款配對" : existing.note + "・已退款配對"
                return
            }
        } else {
            // 消費後到：搵已入帳、未配對嘅退款補配對。
            if noteHasMarker(transaction.note, "已退款配對") { return }
            for existing in all {
                if existing === transaction || existing.isTrashed { continue }
                if !FeatureStore.ledgerMatches(existing.ledgerName, transaction.ledgerName) { continue }
                if CurrencyMinorUnits.normalizedCode(existing.currencyCode)
                    != CurrencyMinorUnits.normalizedCode(transaction.currencyCode) { continue }
                guard existing.direction == .income else { continue }
                if isNonRefundIncome(existing) { continue }
                if noteHasMarker(existing.note, "退款配對") { continue }
                guard existing.createdAt >= transaction.createdAt.addingTimeInterval(-1800)
                else { continue }
                guard merchantsMatch(existing.merchant, transaction.merchant) else { continue }
                let label = "退款配對：" + transaction.merchant
                existing.note = existing.note.isEmpty ? label : existing.note + "・" + label
                transaction.note = transaction.note.isEmpty
                    ? "已退款配對" : transaction.note + "・已退款配對"
                return
            }
        }
    }
}
