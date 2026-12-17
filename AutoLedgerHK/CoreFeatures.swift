import Foundation
import SwiftData
import UserNotifications
import Security
#if canImport(UIKit)
import UIKit
#endif
#if canImport(PDFKit)
import PDFKit
#endif

// MARK: - v4 共用設定儲存（UserDefaults + JSON）

struct CustomCategory: Codable, Identifiable, Equatable {
    var name: String
    var icon: String
    var colorHex: String
    var id: String { name }
}

struct RecurringRule: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var merchant: String
    var amountMinor: Int
    var currencyCode: String = "HKD"
    var directionRaw: String = "expense"
    var categoryRaw: String = "訂閱"
    var accountName: String = "信用卡"
    var dayOfMonth: Int = 1
    var lastGeneratedMonth: String = ""
    var enabled: Bool = true
    /// 頻率：daily / weekly / monthly / bimonthly（每兩個月）/ yearly。
    var frequencyRaw: String = "monthly"
    /// 下次到期日（有就跟佢判斷到期同推下一個週期；monthly 冇就沿用 dayOfMonth）。
    var nextDate: Date? = nil
    /// ContinuousRound7：原定扣款日（29–31 號月尾／2 月 29 號年費）。
    /// dayOfMonth 歷史上 clamp 到 28、nextDate 夾到 2 月 28 之後，
    /// 冇呢欄就推唔返 3 月 31／閏年 2 月 29，日子永久漂移做 28。
    /// 舊 JSON／舊備份冇呢欄照解碼（nil = 由 nextDate／dayOfMonth 推斷）。
    var anchorDay: Int? = nil

    /// Overnight round5 (Part C C12)：備份／手改 JSON 可能寫
    /// "Expense"／" Income "，以前 monthlyTotal 同提醒用 exact
    /// "expense" 判斷，呢啲規則唔計入訂閱總額；產生器又將認唔到
    /// 嘅 direction 一律當支出，"Income" 規則會生支出交易。
    /// 統一正規化：trim＋小寫；認唔到先跌返支出（舊行為）。
    /// Overnight round51 fuzz2：方向／頻率變體一律經呢度正規化。
    /// 以前只 trim＋小寫，備份／手改 JSON 寫全形「ＹＥＡＲＬＹ」、
    /// 零寬夾雜「year\u{200B}ly」、中文「每年」、同義詞
    /// 「annual」／「bi-monthly」全部認唔到跌做 monthly——
    /// 年費變月月產生、每月等值唔除 12；方向寫「收入」／
    /// 全形「ＩＮＣＯＭＥ」就跌做支出，薪金規則生支出交易。
    /// 頻率 sidecar 本身存中文（每日／每週／每月／每兩個月／
    /// 每年），嗰種寫法入咗 frequencyRaw 都要認得，唔可以
    /// 顯示係每年、產生器當每月。未知值回清洗後原字串，
    /// 呼叫方照舊跌返 monthly／expense 預設。
    static func canonicalFrequencyRaw(_ raw: String) -> String {
        let cleaned = LedgerSearch.strippingInvisibleFormatCharacters(raw)
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        // Round62 fuzz3：尾隨標點（"monthly."／"每月。"）、
        // 數字寫法（每2個月）、「月付／年付」以前認唔到跌
        // monthly——年付規則月月產生。compact 剝標點再對照。
        // Round75 fuzz4：「12 months／every 12 months／1 year」
        // 以前一樣跌 monthly（年費月月產生）、「monthly:」／
        // 「（每月）」括號冒號寫法認唔到；一併補 once a …／
        // per annum／every other month／每一年。
        let compact = cleaned.filter {
            !$0.isWhitespace && $0 != "-" && $0 != "_"
                && $0 != "." && $0 != "。" && $0 != "/" && $0 != "／"
                && $0 != ":" && $0 != "：" && $0 != ";" && $0 != "；"
                && $0 != "," && $0 != "，" && $0 != "(" && $0 != ")"
                && $0 != "（" && $0 != "）"
        }
        // Round91 fuzz7：「每週一次／每日一次／每兩個月
        // 一次」以前認唔到跌 monthly（週費變月費產生、
        // 每月等值唔乘 52/12）；once per …／each …／
        // 按週／按月／週繳／月繳同理。隔日／隔週冇對應
        // 頻率，照舊跌 monthly（產品決定，唔估）。
        switch compact {
        case "daily", "day", "everyday", "perday", "onceaday",
             "onceperday", "eachday",
             "每日", "每天", "日日", "每日一次", "每天一次",
             "每一天", "按日", "日繳", "日付":
            return "daily"
        case "weekly", "week", "everyweek", "perweek", "onceaweek",
             "onceperweek", "eachweek",
             "每週", "每星期", "每礼拜", "每禮拜",
             "週付", "周付", "每1星期", "每一星期",
             "每週一次", "每周一次", "每星期一次",
             "按週", "按周", "週繳", "周繳":
            return "weekly"
        case "monthly", "month", "everymonth", "permonth", "onceamonth",
             "oncepermonth", "eachmonth",
             "1month", "every1month", "每月", "每个月", "每個月",
             "月付", "月費", "月费", "每1個月", "每一個月", "每1个月", "每一个月",
             "月月", "每月一次", "每個月一次", "按月", "月繳":
            return "monthly"
        case "bimonthly", "every2months", "everytwomonths", "2months",
             "everyothermonth", "onceper2months",
             "每兩個月", "每两个月", "每两個月", "雙月", "双月", "隔月",
             "每2個月", "每2个月", "每二個月", "每兩月", "每两月",
             "每兩個月一次", "每兩月一次":
            return "bimonthly"
        case "yearly", "annual", "annually", "year", "everyyear", "peryear",
             "perannum", "onceayear", "onceperyear", "eachyear",
             "1year", "every1year",
             "12months", "every12months",
             "每年", "年費", "年费", "年付", "每12個月", "每12个月",
             "每年一次", "一年一次", "每一年", "每1年", "年年",
             "每一年一次", "按年", "年繳":
            return "yearly"
        default:
            return cleaned
        }
    }

    static func canonicalDirection(
        _ raw: String
    ) -> TransactionDirection? {
        let cleaned = LedgerSearch.strippingInvisibleFormatCharacters(raw)
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        // Round62：尾隨標點／複數／「開支」以前認唔到跌支出，
        // 「incomes」薪金規則生支出交易。
        // Round75 fuzz4：「transfers」以前跌支出（轉賬規則生
        // 支出交易）、「income:」冒號寫法認唔到；補 outflow／
        // inflow／spending 同標點剝除（同頻率同一把尺）。
        let compact = cleaned.filter {
            !$0.isWhitespace && $0 != "-" && $0 != "_"
                && $0 != "." && $0 != "。" && $0 != "/" && $0 != "／"
                && $0 != ":" && $0 != "：" && $0 != ";" && $0 != "；"
                && $0 != "," && $0 != "，" && $0 != "(" && $0 != ")"
                && $0 != "（" && $0 != "）"
        }
        // Round91 fuzz7：credit／收款／入賬以前跌支出
        // （CSV Type 一早認 credit=收入，directionRaw
        // 原樣帶入嗰陣交易方向 getter 同 CSV 對唔上，
        // 薪金規則生支出交易）；debit／付款／扣賬／
        // 提款明確支出，存入明確收入。
        // Overnight round93 fuzz7：In／Out 以前認唔到——
        // 備份 directionRaw「in」跌支出（收入翻轉）、
        // Ching Type「In／Out」計壞行、月結單 Direction
        // 「Out」跌返金額正負估變收入。括號限定寫法
        // （收入（退款）壓走括號變「收入退款」）同理。
        switch compact {
        case "expense", "expenses", "spending", "outflow", "outflows",
             "debit", "debits", "dr", "out",
             "支出", "消費", "消费", "開支", "开支",
             "付款", "扣賬", "扣帳", "提款", "支取",
             "支出退款":
            return .expense
        case "income", "incomes", "inflow", "inflows",
             "credit", "credits", "cr", "in",
             "收入", "收款", "入賬", "入帳", "進賬", "進帳",
             "存入", "存款", "收入退款":
            return .income
        case "transfer", "transfers", "轉帳", "轉賬", "转账", "轉帐":
            return .transfer
        default:
            return nil
        }
    }

    var normalizedDirection: TransactionDirection {
        Self.canonicalDirection(directionRaw) ?? .expense
    }
    var isExpenseRule: Bool { normalizedDirection == .expense }
    /// Overnight round25：頻率同方向一樣要 trim＋小寫——備份／
    /// 手改 JSON 寫 " Yearly " 以前產生器／到期日／每月等值
    /// 全部認唔到跌做 monthly，年費變月月產生（提醒分支
    /// round17 修咗 padded daily，其他路徑漏咗）。
    /// Round51 再補全形／零寬／中文／同義詞（見上）。
    var normalizedFrequencyRaw: String {
        Self.canonicalFrequencyRaw(frequencyRaw)
    }
}

struct CardRule: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var statementDay: Int = 1
    var dueDay: Int = 21
    var cashbackPercent: Double = 0
    /// 卡尾號（俾回贈配對用：交易嘅 cardLast4 對上呢個先用呢張卡）。
    var last4: String = ""
}

/// v4.1.6：回贈共用計算（ContentView / TransactionEditorView 共用同一套規則）。
/// 規則：非支出回 0；搵卡次序：(1) 交易 cardLast4 對上 CardRule.last4；
/// (2) cardAccountMap[cardLast4] 查到嘅戶口名對上 CardRule.name；
/// (3) 交易 accountName 對上 CardRule.name。搵唔到或者回贈率 <= 0 就回 0。
enum CashbackHelper {
    static func cashbackMinor(for transaction: LedgerTransaction) -> Int {
        if transaction.direction != .expense || transaction.amountMinor <= 0 { return 0 }
        var rule: CardRule? = nil
        if let last4 = transaction.cardLast4, !last4.isEmpty {
            rule = FeatureStore.cardRules.first { $0.last4 == last4 && !$0.last4.isEmpty }
            if rule == nil, let accountName = FeatureStore.accountName(forCardLast4: last4) {
                rule = FeatureStore.cardRules.first { AccountBalanceCalculator.matchesAccount($0.name, accountName) }
            }
        }
        if rule == nil {
            // ContinuousRound8：卡名大小寫變體（規則「mox」／交易「Mox」）都要對到回贈。
            rule = FeatureStore.cardRules.first { AccountBalanceCalculator.matchesAccount($0.name, transaction.accountName) }
        }
        guard let cardRule = rule, cardRule.cashbackPercent > 0,
              cardRule.cashbackPercent.isFinite else { return 0 }
        // 回贈以交易原貨幣 minor units 計（顯示嗰陣先換算）；
        // 異常大嘅回贈率唔可以令 Int 轉換溢出 crash。
        let cashback = (Double(transaction.amountMinor) * cardRule.cashbackPercent / 100.0).rounded()
        guard cashback.isFinite, cashback < 9_000_000_000_000_000_000.0 else { return 0 }
        return Int(cashback)
    }
}

struct SavingsGoal: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var targetMinor: Int
    var savedMinor: Int = 0

    /// 進度 0...1：目標 <= 0 或者已存負數（舊資料）都夾返去合法範圍，
    /// 存過頭就停喺 1，唔俾 ProgressView 收到負數／大過 1 嘅值。
    var progressFraction: Double {
        guard targetMinor > 0, savedMinor > 0 else { return 0 }
        return min(Double(savedMinor) / Double(targetMinor), 1.0)
    }

    /// 仲差幾多先達標（minor units，唔會負數）。
    /// Overnight round59：損壞備份 target=Int.max、
    /// saved=Int.min 嗰陣普通減法 overflow crash；
    /// 飽和減法（同 FeatureStore 總額一致）。
    var remainingMinor: Int {
        max(FeatureStore.saturatingSubtractMinor(
            targetMinor, savedMinor), 0)
    }

    var isCompleted: Bool {
        targetMinor > 0 && savedMinor >= targetMinor
    }
}

// 舊版本儲存嘅 JSON 可能缺後加欄位（例如 RecurringRule.frequencyRaw、
// CardRule.last4）：synthesized Decodable 唔會用 property default，
// 缺一欄就成個 array 解碼失敗、規則全部消失。以下逐欄容錯。
extension CustomCategory {
    enum CodingKeys: String, CodingKey { case name, icon, colorHex }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Overnight round79 fuzz6：型別寫法唔同（name 數字
        // 等）以前成份備份拒絕，同 RecurringRule round75
        // 同一把尺（見 BackupFlexibleString）。
        name = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .name)?.value ?? ""
        icon = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .icon)?.value ?? "🐾"
        colorHex = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .colorHex)?.value
            ?? "#748695"
    }
}

extension RecurringRule {
    enum CodingKeys: String, CodingKey {
        case id, merchant, amountMinor, currencyCode, directionRaw, categoryRaw
        case accountName, dayOfMonth, lastGeneratedMonth, enabled, frequencyRaw, nextDate, anchorDay
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Round75 fuzz4：其他工具／手改 JSON 將欄位寫成另一種
        // 型別（amountMinor "9800"／9800.0、enabled "false"／0、
        // dayOfMonth "15"、lastGeneratedMonth 202612、nextDate
        // ISO 字串入 UserDefaults）以前一欄型別唔啱成個 array
        // 解碼失敗，全部定期規則消失／成份備份拒絕。同 round59／69
        // 交易金額一致：整數值寫法照收，非整數／垃圾型別照舊
        // throw，唔估數。
        func present(_ key: CodingKeys) -> Bool {
            container.contains(key)
                && !((try? container.decodeNil(forKey: key)) ?? false)
        }
        func corrupted(_ key: CodingKeys) -> DecodingError {
            DecodingError.dataCorruptedError(
                forKey: key, in: container,
                debugDescription: "Invalid RecurringRule field type")
        }
        func stringValue(
            _ key: CodingKeys, default fallback: String
        ) throws -> String {
            guard present(key) else { return fallback }
            if let value = (try? container.decodeIfPresent(
                String.self, forKey: key)) ?? nil { return value }
            if let value = (try? container.decodeIfPresent(
                Int.self, forKey: key)) ?? nil { return String(value) }
            if let value = (try? container.decodeIfPresent(
                Double.self, forKey: key)) ?? nil,
               value.isFinite, value == value.rounded(),
               value >= Double(Int.min), value < Double(Int.max) {
                return String(Int(value))
            }
            throw corrupted(key)
        }
        func intValue(
            _ key: CodingKeys, default fallback: Int
        ) throws -> Int {
            guard present(key) else { return fallback }
            if let value = (try? container.decodeIfPresent(
                Int.self, forKey: key)) ?? nil { return value }
            if let value = (try? container.decodeIfPresent(
                Double.self, forKey: key)) ?? nil,
               value.isFinite, value == value.rounded(),
               value >= Double(Int.min), value < Double(Int.max) {
                return Int(value)
            }
            if let text = (try? container.decodeIfPresent(
                String.self, forKey: key)) ?? nil {
                let cleaned = LedgerSearch
                    .strippingInvisibleFormatCharacters(text)
                    .folding(options: [.widthInsensitive], locale: nil)
                    .filter { !$0.isWhitespace && $0 != "," && $0 != "，" }
                if let value = Int(cleaned) { return value }
                if let value = Double(cleaned), value.isFinite,
                   value == value.rounded(),
                   value >= Double(Int.min), value < Double(Int.max) {
                    return Int(value)
                }
            }
            throw corrupted(key)
        }
        func boolValue(
            _ key: CodingKeys, default fallback: Bool
        ) throws -> Bool {
            guard present(key) else { return fallback }
            if let value = (try? container.decodeIfPresent(
                Bool.self, forKey: key)) ?? nil { return value }
            if let value = (try? container.decodeIfPresent(
                Int.self, forKey: key)) ?? nil {
                if value == 0 { return false }
                if value == 1 { return true }
                throw corrupted(key)
            }
            if let text = (try? container.decodeIfPresent(
                String.self, forKey: key)) ?? nil {
                let cleaned = LedgerSearch
                    .strippingInvisibleFormatCharacters(text)
                    .folding(options: [.widthInsensitive], locale: nil)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                switch cleaned {
                case "true", "yes", "on", "1", "啟用", "启用", "開", "开":
                    return true
                case "false", "no", "off", "0", "停用", "關", "关":
                    return false
                default:
                    throw corrupted(key)
                }
            }
            throw corrupted(key)
        }
        id = try stringValue(.id, default: UUID().uuidString)
        merchant = try stringValue(.merchant, default: "")
        amountMinor = try intValue(.amountMinor, default: 0)
        currencyCode = try stringValue(.currencyCode, default: "HKD")
        directionRaw = try stringValue(.directionRaw, default: "expense")
        categoryRaw = try stringValue(.categoryRaw, default: "訂閱")
        accountName = try stringValue(.accountName, default: "信用卡")
        dayOfMonth = try intValue(.dayOfMonth, default: 1)
        lastGeneratedMonth = try stringValue(
            .lastGeneratedMonth, default: "")
        enabled = try boolValue(.enabled, default: true)
        frequencyRaw = try stringValue(.frequencyRaw, default: "monthly")
        if present(.nextDate) {
            if let value = (try? container.decodeIfPresent(
                Date.self, forKey: .nextDate)) ?? nil {
                nextDate = value
            } else if let text = (try? container.decodeIfPresent(
                String.self, forKey: .nextDate)) ?? nil {
                let trimmed = text.trimmingCharacters(
                    in: .whitespacesAndNewlines)
                let fractional = ISO8601DateFormatter()
                fractional.formatOptions = [
                    .withInternetDateTime, .withFractionalSeconds]
                let plain = ISO8601DateFormatter()
                plain.formatOptions = [.withInternetDateTime]
                if let date = fractional.date(from: trimmed)
                    ?? plain.date(from: trimmed) {
                    nextDate = date
                } else if trimmed.count >= 10,
                          let epoch = Double(trimmed), epoch.isFinite {
                    // epoch 秒／毫秒字串（10 位以上先認，唔同
                    // yyyyMMdd 八位日期混淆）。
                    let seconds = epoch >= 100_000_000_000
                        ? epoch / 1000 : epoch
                    guard seconds >= 0, seconds <= 4_102_444_800 else {
                        throw corrupted(.nextDate)
                    }
                    nextDate = Date(timeIntervalSince1970: seconds)
                } else {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.timeZone = TimeZone(
                        identifier: "Asia/Hong_Kong")
                    formatter.dateFormat = "yyyy-MM-dd"
                    formatter.isLenient = false
                    guard let date = formatter.date(from: trimmed),
                          formatter.string(from: date) == trimmed else {
                        throw corrupted(.nextDate)
                    }
                    nextDate = date
                }
            } else {
                throw corrupted(.nextDate)
            }
        } else {
            nextDate = nil
        }
        anchorDay = present(.anchorDay)
            ? try intValue(.anchorDay, default: 1) : nil
    }
}

extension CardRule {
    enum CodingKeys: String, CodingKey {
        case id, name, statementDay, dueDay, cashbackPercent, last4
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Overnight round79 fuzz6：卡規則型別變體
        // （statementDay "15"、cashbackPercent "1.5%"、
        // last4 1234 數字、id 數字）以前一欄唔啱成份
        // 備份拒絕／全部卡規則消失；整數／數值寫法照
        // 收，垃圾型別照舊 throw 唔估。
        id = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .id)?.value
            ?? UUID().uuidString
        name = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .name)?.value ?? ""
        statementDay = try container.decodeIfPresent(
            BackupFlexibleMinor.self, forKey: .statementDay)?.value ?? 1
        dueDay = try container.decodeIfPresent(
            BackupFlexibleMinor.self, forKey: .dueDay)?.value ?? 21
        cashbackPercent = try container.decodeIfPresent(
            BackupFlexibleDouble.self, forKey: .cashbackPercent)?.value ?? 0
        last4 = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .last4)?.value ?? ""
    }
}

extension SavingsGoal {
    enum CodingKeys: String, CodingKey { case id, name, targetMinor, savedMinor }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Overnight round79 fuzz6：儲蓄目標金額字串整數
        // （"100000"）以前成份備份拒絕，同交易金額一致。
        id = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .id)?.value
            ?? UUID().uuidString
        name = try container.decodeIfPresent(
            BackupFlexibleString.self, forKey: .name)?.value ?? ""
        targetMinor = try container.decodeIfPresent(
            BackupFlexibleMinor.self, forKey: .targetMinor)?.value ?? 0
        savedMinor = try container.decodeIfPresent(
            BackupFlexibleMinor.self, forKey: .savedMinor)?.value ?? 0
    }
}

enum FeatureStore {
    private static let defaults = UserDefaults.standard

    // Round14：load 解碼快取。以前每次讀 customCategories／
    // exchangeRates／cardRules／recurringRules 都由 UserDefaults
    // 拎 Data 再 JSON decode 一次——而呢啲係逐行（CategoryIconView）、
    // 逐筆換算（convertedMinor 非 HKD 顯示）、逐次回贈配對咁讀，
    // 5000 筆就係 5000 次 decode。快取以原始 Data 做驗證：
    // Data 冇變先用快取（memcmp 平過 decode 好多），所以經
    // UserDefaults 直接寫入（備份還原、測試 tearDown）都唔會讀到舊值。
    private static let loadCacheLock = NSLock()
    // Round15：loadCacheLock 守住，標 nonisolated(unsafe) 俾 Swift 6
    // concurrency checking 唔好當佢係唔安全嘅 static mutable state。
    private nonisolated(unsafe) static var loadCache: [String: (data: Data, value: Any)] = [:]

    static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else {
            loadCacheLock.lock()
            loadCache.removeValue(forKey: key)
            loadCacheLock.unlock()
            return nil
        }
        loadCacheLock.lock()
        if let cached = loadCache[key], cached.data == data,
           let value = cached.value as? T {
            loadCacheLock.unlock()
            return value
        }
        loadCacheLock.unlock()
        guard let decoded = try? JSONDecoder().decode(type, from: data) else {
            return nil
        }
        loadCacheLock.lock()
        loadCache[key] = (data: data, value: decoded)
        loadCacheLock.unlock()
        return decoded
    }

    /// Overnight round12：重置資料嗰陣清走解碼快取。快取以
    /// Data 驗證、唔會讀到舊值，但入面仲留住自訂分類／商戶
    /// 學習等已刪除數據嘅記憶體副本，清走先算真係清空。
    static func clearLoadCache() {
        loadCacheLock.lock()
        loadCache.removeAll()
        mergedRatesCache = nil
        loadCacheLock.unlock()
    }

    static func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
            loadCacheLock.lock()
            loadCache[key] = (data: data, value: value)
            loadCacheLock.unlock()
        }
    }

    // 分類學習：商戶（小寫）-> "分類|戶口"
    static var learnedMap: [String: String] {
        get { load([String: String].self, key: "learnedMerchantMap") ?? [:] }
        set { save(newValue, key: "learnedMerchantMap") }
    }

    /// Round37：商戶學習身份 key 跟 LedgerSearch 同一套
    /// folding（簡繁／全形／大小寫／重音）——以前淨係小寫，
    /// 確認「麦当劳」學咗規則，之後「麥當勞」／「ＭＴＲ」
    /// 對「MTR」查唔返，每次入待確認都要再改分類。舊儲存
    /// key（小寫原樣）喺 learned()／removeLearned() 照認，
    /// 唔會因為改 key 唔見舊規則。
    static func merchantIdentityKey(_ merchant: String) -> String {
        LedgerSearch.identityKey(merchant)
    }

    static func learn(merchant: String, categoryRaw: String, accountName: String) {
        let key = merchantIdentityKey(merchant)
        let category = categoryRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        // 空分類／空戶口唔可以覆寫咗原本好地地嘅規則。
        // Round6 AI audit：分類名含「|」會令 learned() 切錯
        // （分類／戶口互換），唔好寫入壞規則覆寫舊規則。
        if key.isEmpty || category.isEmpty || account.isEmpty
            || category.contains("|")
            || key == merchantIdentityKey(BankMessageParser.unknownMerchant) { return }
        var map = learnedMap
        // 同一商戶嘅舊寫法 key（簡體／全形）一齊清走，唔好
        // 留低兩條規則之後查邊條跟邊條。
        for oldKey in map.keys where oldKey != key
            && merchantIdentityKey(oldKey) == key {
            map.removeValue(forKey: oldKey)
        }
        map[key] = category + "|" + account
        learnedMap = map
    }

    static func learned(for merchant: String) -> (categoryRaw: String, accountName: String)? {
        let key = merchantIdentityKey(merchant)
        let map = learnedMap
        // 新 key 行先；舊版小寫 key／簡體 key 做 fallback。
        let value = map[key] ?? map.first {
            merchantIdentityKey($0.key) == key
        }?.value
        guard let value = value else { return nil }
        // 只切第一個分隔符：戶口名本身有「|」都唔會令成條規則失效。
        let parts = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (categoryRaw: String(parts[0]), accountName: String(parts[1]))
    }

    static func removeLearned(merchant: String) {
        let key = merchantIdentityKey(merchant)
        if key.isEmpty { return }
        var map = learnedMap
        // 新舊寫法 key 一齊刪，唔好刪咗繁體嗰條、簡體嗰條
        // 之後又查得返出嚟。
        for oldKey in map.keys where merchantIdentityKey(oldKey) == key {
            map.removeValue(forKey: oldKey)
        }
        learnedMap = map
    }

    /// 自訂分類改名同步：交易 customCategoryName + 商戶學習規則一齊改，持久化。
    /// Round6：回傳成功與否，caller 失敗嗰陣要還原分類清單＋出訊息，
    /// 唔好清單改咗名、交易仲係舊名。
    /// v4.1.195：別名分叉——以前只改 customCategoryName
    /// exact 相等嗰啲交易同 learnedMap 前綴，categoryRaw
    /// 寫住舊自訂名（匯入）、訂閱規則 categoryRaw、分類
    /// 預算舊 key、垃圾桶交易（custom 名變體寫法）全部留
    /// 舊名，改完名同一個分類拆兩邊。而家一併遷移：
    /// (1) customCategoryName 身份相等（連垃圾桶）；
    /// (2) 冇自訂名但 categoryRaw 身份相等舊名嘅交易
    ///     （只限舊名唔係內置分類別名——「飲食」嗰啲係
    ///     餐飲別名，唔可以俾自訂改名搶走）；
    /// (3) 商戶學習規則分類段身份相等；
    /// (4) 訂閱規則 categoryRaw（同 (2) 同一守衛）；
    /// (5) 分類預算原始 key（同 (2) 同一守衛）。
    @discardableResult
    static func renameCustomCategory(from oldName: String, to newName: String, context: ModelContext) -> Bool {
        guard !oldName.isEmpty, oldName != newName else { return true }
        let oldIsBuiltInAlias = LedgerStats
            .categoryIdentityMatch(raw: oldName) != nil
        // 全表 fetch 再身份比對：predicate exact 捉唔到
        // padded／大小寫／全形變體寫法。改名係低頻操作，
        // 全表掃一次可接受；垃圾桶交易一併包埋，還原返
        // 出嚟唔好變返舊名。
        guard let rows = try? context.fetch(
            FetchDescriptor<LedgerTransaction>()) else {
            return false
        }
        for row in rows {
            let custom = LedgerSearch
                .normalizedCustomCategoryName(
                    row.customCategoryName)
            if !custom.isEmpty,
               LedgerSearch.equal(custom, oldName) {
                row.customCategoryName = newName
            } else if custom.isEmpty, !oldIsBuiltInAlias,
                      LedgerSearch.equal(
                        row.categoryRaw, oldName) {
                // categoryRaw 寫住自訂名（匯入路徑）：補返
                // customCategoryName 做新名，categoryRaw
                // 保留做統計歸屬（同其他自訂交易一致）。
                row.customCategoryName = newName
            }
        }
        // Round6：交易改名 save 成功先更新商戶學習規則；以前
        // save 失敗都照改規則，兩邊指住唔同分類名。
        do {
            try context.save()
        } catch {
            context.rollback()
            return false
        }
        var map = learnedMap
        for (key, value) in map {
            // value 係「分類|戶口」；分類段身份相等先改，
            // 變體寫法（padded／大小寫）以前前綴對唔上漏改。
            let parts = value.split(
                separator: "|", maxSplits: 1,
                omittingEmptySubsequences: false)
            guard parts.count == 2,
                  LedgerSearch.equal(String(parts[0]), oldName)
            else { continue }
            map[key] = newName + "|" + String(parts[1])
        }
        learnedMap = map
        if !oldIsBuiltInAlias {
            var rules = recurringRules
            var rulesChanged = false
            for index in rules.indices
            where LedgerSearch.equal(
                rules[index].categoryRaw, oldName) {
                rules[index].categoryRaw = newName
                rulesChanged = true
            }
            if rulesChanged {
                recurringRules = rules
            }
            CategoryBudgetStore.renameBudgetKey(
                from: oldName, to: newName)
        }
        return true
    }

    // 交易用過嘅 tag 集合（UserDefaults stringArray）。
    static var allTags: [String] {
        get { defaults.stringArray(forKey: "allTags") ?? [] }
        set { defaults.set(newValue, forKey: "allTags") }
    }

    static func recordTags(_ tags: String) {
        // Overnight round11：同 TagStore 同一套清洗／分隔符／
        // 身份去重（以前只切半形逗號、exact 去重，「#旅行，日本」
        // 會入一個怪標籤入 allTags，建議同篩選都對唔上）。
        let newTags = TagStore.normalizedTags(from: tags)
        if newTags.isEmpty { return }
        var existing = TagStore.cleanedTags(allTags)
        // Overnight round61 fuzz3：allTags 封頂 10000（同
        // applyRestoredTags／setTags 一致）。
        for tag in newTags
        where existing.count < 10_000
            && !existing.contains(where: { TagStore.sameTag($0, tag) }) {
            existing.append(tag)
        }
        allTags = existing.sorted()
    }

    // 卡尾號 last4 → 戶口名。
    static var cardAccountMap: [String: String] {
        get { load([String: String].self, key: "cardAccountMap") ?? [:] }
        set { save(newValue, key: "cardAccountMap") }
    }

    static func accountName(forCardLast4 last4: String?) -> String? {
        guard let last4 = last4 else { return nil }
        return cardAccountMap[last4]
    }

    static var hideBalances: Bool {
        // Overnight round87 fuzz4：型別變體（"是"/"on"）
        // 以前 bool(forKey:) 回 false，開咗隱藏都照出金額；
        // 認得照認、認唔到 fail-closed 當開住（見
        // SettingsBoolPolicy，Widget round83 同一把尺）。
        get {
            SettingsBoolPolicy.value(
                stored: defaults.object(forKey: "hideBalances"),
                failClosed: true)
        }
        set { defaults.set(newValue, forKey: "hideBalances") }
    }

    static var displayCurrency: String {
        // Round10：正規化大小寫／空白——備份或舊設定寫咗 "jpy" 嗰陣，
        // 換算用大寫認到零小數位，但格式化用原字串會當兩位小數，
        // 同一筆錢喺唔同畫面差 100 倍。
        get {
            // Round8：逐筆換算都讀呢度，已正規化就唔砌新字串。
            let raw = defaults.string(forKey: "displayCurrency")
                ?? "HKD"
            // Overnight round87 fuzz4：符號／中文寫法
            // （HK$／港幣／S$，手寫 defaults／舊設定）
            // 以前原樣回傳，換算認唔到跌 1.0、Picker 空白，
            // 同備份還原 round79 嘅正規化唔一致；經同一把
            // 尺認返。三字大寫代碼係常態，快路徑直回。
            if raw.count == 3,
               raw.unicodeScalars.allSatisfy({
                   $0.value >= 65 && $0.value <= 90
               }) {
                // Round95 fuzz6：唔支援嘅三字母代碼（XXX，
                // 損壞 defaults／手寫設定）以前快路徑原樣
                // 回傳——換算匯率跌 1.0 當港幣金額、app
                // 標 XXX、widget 白名單跌 HKD、Watch
                // context 驗證（sanitized != 原碼）成份拒，
                // Watch 永遠唔更新。同備份還原／widget／
                // Watch 白名單一把尺：冇匯率跌 HKD。
                return fallbackExchangeRates[raw] != nil
                    ? raw : "HKD"
            }
            let stored = ChingCSVImporter
                .normalizedCurrencyCode(raw)
            return fallbackExchangeRates[stored] != nil
                ? stored : "HKD"
        }
        set {
            let normalized = ChingCSVImporter
                .normalizedCurrencyCode(newValue)
            defaults.set(
                fallbackExchangeRates[normalized] != nil
                    ? normalized : "HKD",
                forKey: "displayCurrency")
        }
    }

    static var appLanguage: String {
        get {
            // Overnight round47：變體（"EN"／"en-US"／"zh_Hant"／
            // "跟隨系統"）正規化做 Picker tag 寫法先回傳，唔好
            // 非 view 消費者同設定頁各睇一個版本。
            SettingsValuePolicy.canonicalLanguage(
                defaults.string(forKey: "appLanguage") ?? "system")
        }
        set { defaults.set(newValue, forKey: "appLanguage") }
    }

    static var overBudgetAlertsEnabled: Bool {
        get {
            if defaults.object(forKey: "overBudgetAlertsEnabled") == nil { return true }
            return defaults.bool(forKey: "overBudgetAlertsEnabled")
        }
        set { defaults.set(newValue, forKey: "overBudgetAlertsEnabled") }
    }

    // v4.1.7：一般設定——日期格式（default = 跟語言預設：中文 2026年12月11日／英文 Dec 11, 2026；
    // slash-ymd = 2026/12/11；slash-dmy = 11/12/2026）、顯示帳目時間、外觀、啟用通知。
    static var dateFormat: String {
        get { defaults.string(forKey: "dateFormat") ?? "default" }
        set { defaults.set(newValue, forKey: "dateFormat") }
    }

    static var showTransactionTime: Bool {
        get {
            if defaults.object(forKey: "showTransactionTime") == nil { return true }
            return defaults.bool(forKey: "showTransactionTime")
        }
        set { defaults.set(newValue, forKey: "showTransactionTime") }
    }

    /// 外觀：dark = 深色（預設，App Meowneys 深啡主題）、light = 淺色、system = 跟隨系統。
    /// App 介面本身用 Meowneys 深啡主題，呢個設定主要控制系統介面（選單／鍵盤／彈窗）嘅深淺。
    static var appearance: String {
        get { defaults.string(forKey: "appearance") ?? "dark" }
        set { defaults.set(newValue, forKey: "appearance") }
    }

    /// 啟用通知：總開關，關咗就唔彈任何本機通知（擷取／預算／異常／還款提醒）。
    static var notificationsEnabled: Bool {
        get {
            if defaults.object(forKey: "notificationsEnabled") == nil { return true }
            return defaults.bool(forKey: "notificationsEnabled")
        }
        set { defaults.set(newValue, forKey: "notificationsEnabled") }
    }

    /// 擷取時通知（預設開）：交易入待確認嗰陣彈唔彈「已記錄待確認」本機通知。
    static var captureNotificationsEnabled: Bool {
        get {
            if defaults.object(forKey: "captureNotificationsEnabled") == nil { return true }
            return defaults.bool(forKey: "captureNotificationsEnabled")
        }
        set { defaults.set(newValue, forKey: "captureNotificationsEnabled") }
    }

    // v4.1.7：功能開關——預設全開。關咗只係隱藏入口（帳目頁分頁／編輯器欄位），
    // 資料同計算唔受影響，隨時開返。
    static var featureTagsEnabled: Bool {
        get {
            if defaults.object(forKey: "featureTagsEnabled") == nil { return true }
            return defaults.bool(forKey: "featureTagsEnabled")
        }
        set { defaults.set(newValue, forKey: "featureTagsEnabled") }
    }

    static var featureNotesEnabled: Bool {
        get {
            if defaults.object(forKey: "featureNotesEnabled") == nil { return true }
            return defaults.bool(forKey: "featureNotesEnabled")
        }
        set { defaults.set(newValue, forKey: "featureNotesEnabled") }
    }

    /// 每日備註：交易編輯器入面嘅備註欄（嗰筆交易嗰日嘅備註）。
    static var featureDailyNotesEnabled: Bool {
        get {
            if defaults.object(forKey: "featureDailyNotesEnabled") == nil { return true }
            return defaults.bool(forKey: "featureDailyNotesEnabled")
        }
        set { defaults.set(newValue, forKey: "featureDailyNotesEnabled") }
    }

    static var featureCalendarEnabled: Bool {
        get {
            if defaults.object(forKey: "featureCalendarEnabled") == nil { return true }
            return defaults.bool(forKey: "featureCalendarEnabled")
        }
        set { defaults.set(newValue, forKey: "featureCalendarEnabled") }
    }

    static var featureBudgetEnabled: Bool {
        get {
            if defaults.object(forKey: "featureBudgetEnabled") == nil { return true }
            return defaults.bool(forKey: "featureBudgetEnabled")
        }
        set { defaults.set(newValue, forKey: "featureBudgetEnabled") }
    }

    static var featureSubscriptionsEnabled: Bool {
        get {
            if defaults.object(forKey: "featureSubscriptionsEnabled") == nil { return true }
            return defaults.bool(forKey: "featureSubscriptionsEnabled")
        }
        set { defaults.set(newValue, forKey: "featureSubscriptionsEnabled") }
    }

    // v4.1.7：AI 自動商家分類開關，預設開。關咗就用返規則分類＋待確認，唔問 AI。
    static var aiAutoClassifyEnabled: Bool {
        get {
            if defaults.object(forKey: "aiAutoClassifyEnabled") == nil { return true }
            return defaults.bool(forKey: "aiAutoClassifyEnabled")
        }
        set { defaults.set(newValue, forKey: "aiAutoClassifyEnabled") }
    }

    // 戶口期初結餘（minor units）
    static var openingBalances: [String: Int] {
        get { load([String: Int].self, key: "openingBalances") ?? [:] }
        set { save(newValue, key: "openingBalances") }
    }
    // 戶口重置：daily/monthly/yearly，結餘由周期開始計，交易保留
    static var accountResetSchedules: [String: String] {
        get { load([String: String].self, key: "accountResetSchedules") ?? [:] }
        set { save(newValue, key: "accountResetSchedules") }
    }
    static var hiddenAccounts: [String] {
        get { defaults.stringArray(forKey: "hiddenAccounts") ?? [] }
        set { defaults.set(newValue, forKey: "hiddenAccounts") }
    }

    static var customCategories: [CustomCategory] {
        get { load([CustomCategory].self, key: "customCategories") ?? [] }
        set { save(newValue, key: "customCategories") }
    }

    static var recurringRules: [RecurringRule] {
        get { load([RecurringRule].self, key: "recurringRules") ?? [] }
        set { save(newValue, key: "recurringRules") }
    }

    static var cardRules: [CardRule] {
        get { load([CardRule].self, key: "cardRules") ?? [] }
        set { save(newValue, key: "cardRules") }
    }

    static var savingsGoals: [SavingsGoal] {
        get { load([SavingsGoal].self, key: "savingsGoals") ?? [] }
        set { save(newValue, key: "savingsGoals") }
    }

    /// Round17：帳本名正規化。以前原樣儲存：備份／貼上帶嚟嘅
    /// 「 家庭 」「家庭　」（全形空格）同「家庭」係三個唔同帳本，
    /// 交易入咗其中一個、帳目頁睇緊另一個，成個家庭帳本「唔見咗」；
    /// 重複名仲令 Picker／ForEach 嘅 id 撞名。
    static func normalizedLedgerName(_ name: String) -> String {
        // Overnight round42：零寬／雙向控制字元唔係 whitespace，
        // trim 唔走——「\u{200B}家庭」以前係另一個帳本、淨零寬
        // 字元嘅名仲入到清單變睇唔到嘅帳本。寫入前剝走。
        // Overnight round85 fuzz4：內部連續空白／換行／tab
        // 壓做一個空格（同戶口名 canonical 一把尺）——
        // 貼上「家庭\n帳」以前顯示名帶換行、picker 兩行，
        // 身份又同「家庭 帳」一樣，清單寫法同交易寫法
        // 永遠對唔上眼。
        LedgerSearch.strippingInvisibleFormatCharacters(name)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// ContinuousRound8：帳本身份 key。LedgersView 新增嗰陣一早
    /// 大小寫唔敏感去重（「Family」／「family」唔俾加第二個），
    /// 但備份還原／currentLedger setter／normalizedLedgers 以前
    /// 只 exact 去重——屋企人部機帳本叫「family」、自己叫
    /// 「Family」，合併完變兩個帳本，交易入咗另一個就喺帳目／
    /// 統計／戶口全部睇唔到。全形（Ｆａｍｉｌｙ）、重音、內部
    /// 連續空白同樣係同一帳本。顯示名保留第一次出現嗰個寫法。
    static func ledgerIdentityKey(_ name: String) -> String {
        // Overnight round26：同搜尋同一套 folding（連簡繁）——
        // 屋企人部機帳本叫「个人」、自己叫「個人」係同一帳本，
        // 以前合併完變兩個，交易入咗另一個就全部睇唔到。
        LedgerSearch.normalized(
            normalizedLedgerName(name)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " "))
    }

    /// 兩個帳本名係咪同一帳本（身份比對，唔係字串相等）。
    /// 空名唔係任何帳本，唔可以同空名「相等」令無帳本交易
    /// 亂入目前帳本。
    static func ledgerMatches(_ lhs: String, _ rhs: String) -> Bool {
        // 快路徑：絕大部份交易帳本名同清單寫法 exact 相同，
        // 唔使逐筆 folding（列表／統計逐筆 call）。
        if lhs == rhs {
            // Round8：唔好逐筆 trim 砌新字串先知係咪空名。
            // Overnight round48 audit：淨不可見格式字元唔係
            // whitespace，以前快路徑當有實質內容——兩個淨零寬
            // 帳本名「相等」，同上面空名約定打架（round42 修咗
            // matchesAccount，呢度漏咗）。剝走先判斷。
            return LedgerSearch
                .strippingInvisibleFormatCharacters(lhs)
                .unicodeScalars.contains {
                    !CharacterSet.whitespacesAndNewlines.contains($0)
                }
        }
        let left = ledgerIdentityKey(lhs)
        return !left.isEmpty && left == ledgerIdentityKey(rhs)
    }

    /// 喺清單入面搵返同一帳本嘅顯示寫法（冇就 nil）。
    static func canonicalLedgerName(_ name: String,
                                    among ledgers: [String]) -> String? {
        ledgers.first { ledgerMatches($0, name) }
    }

    /// Round8 效能：篩目前帳本交易。currentLedger getter 要讀
    /// defaults＋正規化清單＋身份比對，以前寫喺 filter closure
    /// 入面逐筆重讀（5000 筆 = 5000 次），而家讀一次。
    static func inCurrentLedger(
        _ transactions: [LedgerTransaction]
    ) -> [LedgerTransaction] {
        let current = currentLedger
        return transactions.filter { ledgerMatches($0.ledgerName, current) }
    }

    /// trim、去空、按身份去重（保留第一次出現嘅寫法同次序）；
    /// 全部空就返預設「個人」。
    static func normalizedLedgers(_ names: [String]) -> [String] {
        var result: [String] = []
        var seenKeys: Set<String> = []
        // Round136 效能：備份還原會傳入每筆交易嘅 ledgerName
        // （50k 個幾乎全部相同），以前逐個 normalized＋folding。
        // 按原字串 cache (trimmed, key)，結果同次序不變。
        var nameCache: [String: (trimmed: String, key: String)] = [:]
        for name in names {
            // Overnight round46：帳本清單封頂 200——損壞備份
            // 幾萬個帳本名以前成份入清單，帳本切換 UI 同逐名
            // 身份 folding 一齊卡死。正常用戶遠低過上限。
            if result.count >= 200 { break }
            let trimmed: String
            let key: String
            if let cached = nameCache[name] {
                trimmed = cached.trimmed
                key = cached.key
            } else {
                trimmed = normalizedLedgerName(name)
                key = ledgerIdentityKey(trimmed)
                nameCache[name] = (trimmed, key)
            }
            if !key.isEmpty && seenKeys.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result.isEmpty ? ["個人"] : result
    }

    static var ledgers: [String] {
        get {
            let stored = defaults.stringArray(forKey: "ledgerNames") ?? []
            let normalized = normalizedLedgers(stored)
            // 舊資料有空白／重複名就寫返正規化版本，@AppStorage
            // 直接讀 defaults 嘅版面都唔會再見到舊值。
            if normalized != stored {
                defaults.set(normalized, forKey: "ledgerNames")
            }
            return normalized
        }
        set { defaults.set(normalizedLedgers(newValue), forKey: "ledgerNames") }
    }

    static var currentLedger: String {
        get {
            let stored = normalizedLedgerName(defaults.string(forKey: "currentLedger") ?? "")
            let available = ledgers
            // ContinuousRound8：按身份對返清單寫法——儲存值係
            // 「family」／「 Family 」、清單係「Family」都係同一
            // 帳本，寫返清單寫法，@AppStorage 版面先對得上交易。
            if let canonical = canonicalLedgerName(stored, among: available) {
                if defaults.string(forKey: "currentLedger") != canonical {
                    defaults.set(canonical, forKey: "currentLedger")
                }
                return canonical
            }
            // Round17：幽靈帳本修復——目前帳本唔喺清單入面（刪咗帳本、
            // 還原舊備份、defaults 損壞）嗰陣，以前所有版面空白、
            // 新交易入咗睇唔到嘅帳本。切去第一個帳本並寫返 defaults。
            let fallback = available[0]
            defaults.set(fallback, forKey: "currentLedger")
            return fallback
        }
        set {
            let name = normalizedLedgerName(newValue)
            guard !name.isEmpty else { return }
            // ContinuousRound8：清單已有同一帳本嘅另一種寫法就
            // 用返清單寫法，唔好加多個大小寫變體帳本出嚟。
            if let canonical = canonicalLedgerName(name, among: ledgers) {
                defaults.set(canonical, forKey: "currentLedger")
                return
            }
            // 切去未入清單嘅帳本就自動補入清單，唔好製造幽靈帳本。
            ledgers = ledgers + [name]
            defaults.set(name, forKey: "currentLedger")
        }
    }

    static var faceIDEnabled: Bool {
        // Overnight round87 fuzz4：同 hideBalances——型別
        // 變體以前回 false，開咗鎖都唔鎖；認唔到
        // fail-closed 當開住（驗證唔到嗰陣鎖定畫面有
        // 密碼後備同說明，唔會入唔到）。
        get {
            SettingsBoolPolicy.value(
                stored: defaults.object(forKey: "faceIDEnabled"),
                failClosed: true)
        }
        set { defaults.set(newValue, forKey: "faceIDEnabled") }
    }

    // 自動確認：金額門檻（港幣元，0 = 關閉）+ 信任商戶
    static var autoConfirmThresholdHKD: Double {
        get { defaults.double(forKey: "autoConfirmThresholdHKD") }
        set { defaults.set(newValue, forKey: "autoConfirmThresholdHKD") }
    }

    static var trustedMerchants: [String] {
        get { defaults.stringArray(forKey: "trustedMerchants") ?? [] }
        set { defaults.set(newValue, forKey: "trustedMerchants") }
    }

    /// OvernightD：擷取路徑專用守衛版。parser 標咗「請核對」
    /// （needsReview）或者方向唔係支出（收入／轉賬——退款、增值、
    /// 還款判錯方向嗰種）一律唔自動確認，信任商戶同細額門檻都
    /// 唔可以繞過待確認隊列。以前只睇商戶／金額，可疑解析會
    /// 靜默直接入帳。
    static func shouldAutoConfirm(
        merchant: String,
        amountMinor: Int,
        currencyCode: String,
        needsReview: Bool,
        direction: TransactionDirection
    ) -> Bool {
        guard !needsReview, direction == .expense else { return false }
        return shouldAutoConfirm(
            merchant: merchant, amountMinor: amountMinor, currencyCode: currencyCode)
    }

    /// Round24：信任商戶新增正規化。以前設定頁 exact contains
    /// 去重，「MTR」同「mtr」入到兩條、ForEach id 重複；「未知
    /// 商戶」入到清單但永遠唔生效（shouldAutoConfirm 擋走），
    /// 用戶以為開咗。回 nil = 唔好加（空白／未知／已存在變體）。
    static func normalizedTrustedMerchant(
        _ raw: String, existing: [String]
    ) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Round37：身份比對跟學習規則同一套 folding——
        // 「ＭＴＲ」同「MTR」、「麦当劳」同「麥當勞」係同一
        // 商戶，唔好入到兩條信任規則、或者加咗簡體名之後
        // 繁體通知永遠唔自動確認。
        guard !name.isEmpty,
              merchantIdentityKey(name)
                != merchantIdentityKey(BankMessageParser.unknownMerchant)
        else { return nil }
        let key = merchantIdentityKey(name)
        guard !existing.contains(where: {
            merchantIdentityKey($0) == key
        }) else { return nil }
        return name
    }

    /// Round24：門檻顯示文字保留仙位。以前 %.0f，設咗 50.50
    /// 重開頁面顯示 51，唔改直接撳儲存就變 51。
    static func autoConfirmThresholdText(_ thresholdHKD: Double) -> String {
        guard thresholdHKD > 0, thresholdHKD.isFinite else { return "0" }
        var text = String(format: "%.2f", thresholdHKD)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func shouldAutoConfirm(merchant: String, amountMinor: Int, currencyCode: String) -> Bool {
        // Round90 fuzz6：零／負金額唔自動確認——以前信任
        // 商戶路徑冇金額下限，損壞匯入／接錯變數嘅 0 元
        // 支出都靜靜入帳（門檻路徑一早有 amountMinor > 0）。
        guard amountMinor > 0 else { return false }
        let merchantKey = merchantIdentityKey(merchant)
        let trusted = trustedMerchants
            .map { merchantIdentityKey($0) }
            .filter { !$0.isEmpty }
        // Round7：「未知商戶」唔可以做信任商戶——唔係所有認唔出商戶嘅
        // 交易都會無條件自動確認，待確認隊列形同虛設。
        if !merchantKey.isEmpty,
           merchantKey != merchantIdentityKey(BankMessageParser.unknownMerchant),
           trusted.contains(merchantKey) { return true }
        let threshold = autoConfirmThresholdHKD
        guard threshold > 0, threshold.isFinite else { return false }
        // Round90 fuzz6：唔識嘅貨幣代碼（損壞備份 XXX 之類）
        // 匯率跌落 1.0 佔位，門檻比較等於估——估細咗就
        // 靜靜自動確認一筆實際大額。貨幣唔喺匯率表（後備
        // ＋用戶儲存）入面就唔行門檻路徑，入待確認俾用戶睇；
        // 信任商戶路徑唔受影響（用戶自己揀嘅商戶）。
        let code = CurrencyMinorUnits.normalizedCode(currencyCode)
        guard code == "HKD" || exchangeRates[code] != nil
        else { return false }
        // 門檻以港幣計：外幣先折合港幣先比較（同異常提醒一致），
        // 唔再係外幣細額永遠入待確認。啱啱等於門檻都自動確認。
        // Round90 fuzz6：門檻由 minor/100 存入 Double，
        // 0.29*100 = 28.999…，啱啱 HK$0.29 以前俾浮點
        // 誤差擋走唔自動確認（19.99／1.15 同理）。加相對
        // epsilon 容忍表示誤差，唔用 rounded() 免得
        // sub-cent 門檻（0.006）俾 round 上一仙放行。
        let hkdMinor = hkdEquivalent(amountMinor: amountMinor, currencyCode: currencyCode)
        let thresholdMinor = threshold * 100.0
        return Double(hkdMinor)
            <= thresholdMinor + max(1e-9, thresholdMinor * 1e-12)
    }

    // 異常消費門檻（港幣元，預設 5000）
    static var anomalyThresholdHKD: Double {
        get {
            let value = defaults.double(forKey: "anomalyThresholdHKD")
            // Overnight round47 fuzz2：inf 以前過到 >0 檢查，
            // 異常提醒永遠唔觸發（同 autoConfirm 嘅 isFinite
            // 守衛不一致）；NaN／負數／inf 一律跌返預設 5000。
            return value > 0 && value.isFinite ? value : 5000
        }
        set { defaults.set(newValue, forKey: "anomalyThresholdHKD") }
    }

    // 匯率：1 單位外幣 = 幾多港幣（離線預設，可更新/手改）
    // Round8 效能：合併後匯率表快取。exchangeRate(for:) 逐筆
    // 外幣換算都讀 exchangeRates，以前每次重新合併成份表
    // （~40 條逐條 trim＋uppercased）。以原始儲存 Data 做
    // 驗證（同 loadCache 同一招）：Data 冇變先用快取，經
    // defaults 直接寫入（還原／測試）即刻失效，唔讀舊值。
    private nonisolated(unsafe) static var mergedRatesCache:
        (data: Data, value: [String: Double])? = nil

    static var exchangeRates: [String: Double] {
        get {
            // Overnight round5 (Part C C11)：儲存表可能係部份表
            // （合併還原一份只有部份貨幣嘅備份、舊版只存更新過
            // 嘅貨幣）。以前成份回傳部份表，貨幣頁缺欄顯示
            // 0.0000、備份再匯出又將部份表傳開去。改為 fallback
            // 做底、儲存值覆蓋，永遠回完整表；備份匯出讀嘅係
            // 原始儲存值（load），唔受影響。
            guard let data = defaults.data(forKey: "exchangeRates") else {
                loadCacheLock.lock()
                mergedRatesCache = nil
                loadCacheLock.unlock()
                return fallbackExchangeRates
            }
            loadCacheLock.lock()
            if let cached = mergedRatesCache, cached.data == data {
                let value = cached.value
                loadCacheLock.unlock()
                return value
            }
            loadCacheLock.unlock()
            guard let stored = load([String: Double].self,
                                    key: "exchangeRates") else {
                return fallbackExchangeRates
            }
            var merged = fallbackExchangeRates
            // Overnight round22：同一貨幣大小寫／空白變體 key
            // （"usd"＋"USD"）以前跟 Dictionary 迭代次序隨機
            // 邊個贏，同一份儲存表每次啟動可以計出唔同總額。
            // 變體 key 先（排序定序）、正規寫法最後，永遠以
            // 正規寫法為準。
            let validStored = stored.filter { $0.value > 0 && $0.value.isFinite }
            for code in validStored.keys.sorted()
            where CurrencyMinorUnits.normalizedCode(code) != code {
                merged[CurrencyMinorUnits.normalizedCode(code)] =
                    validStored[code]
            }
            for code in validStored.keys.sorted()
            where CurrencyMinorUnits.normalizedCode(code) == code {
                merged[code] = validStored[code]
            }
            loadCacheLock.lock()
            mergedRatesCache = (data: data, value: merged)
            loadCacheLock.unlock()
            return merged
        }
        set { save(newValue, key: "exchangeRates") }
    }

    // v4.1.6：靜態後備匯率（匯率表缺某貨幣嗰陣用，唔再當 1.0）。
    // 1 單位外幣 = 幾多港幣。Round10 補齊月結單 CSV 認得嘅貨幣
    // （AUD／CAD／SGD／TWD／MOP／NZD／CHF）：以前呢啲貨幣冇匯率
    // 就當 1.0，AUD 100 入帳變 HKD 100，淨資產差成倍。
    static let fallbackExchangeRates: [String: Double] = [
        "HKD": 1.0, "USD": 7.8, "JPY": 0.052, "CNY": 1.08, "EUR": 8.5,
        "GBP": 10.0, "KRW": 0.0055, "THB": 0.23, "AUD": 5.0, "CAD": 5.6,
        "SGD": 5.8, "TWD": 0.25, "MOP": 0.97, "NZD": 4.6, "CHF": 8.8,
        // Round16：parser 認得但以前冇後備匯率嘅貨幣會當 1.0——
        // MYR 100 入帳變 HKD 100（實際約 185），統計成倍錯。
        "MYR": 1.85, "PHP": 0.135, "IDR": 0.00048, "VND": 0.00030,
        "INR": 0.092, "AED": 2.12,
        // Overnight 2026-12-15 Part C C1：parser 認得嘅其餘
        // 21 種貨幣以前冇後備匯率，exchangeRate 跌落 ?? 1.0，
        // KWD 10 當 HK$100（實際約 HK$255）、SEK 100 當
        // HK$100（實際約 HK$75）。以下係約數（1 單位 = 幾多
        // 港幣，按 USD/HKD 約 7.8 推算），離線估算用；用戶
        // 更新／手改匯率之後以儲存值為準。BND 同 SGD 等值
        // 掛鈎，用返 SGD 嗰個約數；MMK 用官方價約數。
        "KWD": 25.5, "BHD": 20.7, "OMR": 20.3,
        "SEK": 0.75, "NOK": 0.76, "DKK": 1.14, "PLN": 2.0,
        "CZK": 0.37, "HUF": 0.022, "TRY": 0.20, "ZAR": 0.43,
        "MXN": 0.41, "BRL": 1.44, "SAR": 2.08, "QAR": 2.14,
        "LKR": 0.026, "PKR": 0.028, "BDT": 0.064,
        "MMK": 0.0037, "KHR": 0.0020, "BND": 5.8
    ]

    static func exchangeRate(for currencyCode: String) -> Double {
        // Round64：備份／匯入嘅貨幣代碼可能帶空白（" jpy "），
        // 唔 trim 會認唔到匯率表當 1.0，統計成倍錯。
        let code = CurrencyMinorUnits.normalizedCode(currencyCode)
        if code == "HKD" { return 1.0 }
        // 儲存匯率異常（0／負數／inf）唔可以令外幣金額變 0 或者負數，用返後備匯率。
        if let stored = exchangeRates[code], stored > 0, stored.isFinite {
            return stored
        }
        // parser 認得嘅貨幣全部有後備約數（見上）；真係唔識
        // 嘅代碼（損壞備份嘅 "XXX" 之類）冇合理約數可俾，
        // 先至跌落 1.0 佔位，唔好令金額變 0 或者 crash。
        return fallbackExchangeRates[code] ?? 1.0
    }

    /// Round64：換算結果封頂（HK$1 兆 minor），損壞備份嘅
    /// Int.max 金額唔可以令 Int(Double) 溢出 crash 統計頁。
    static let maxConvertedMinor = 100_000_000_000_000
    static func clampedMinor(_ value: Double) -> Int {
        // Round146 fuzz：±inf 係飽和唔係無效（同 saturatingInt
        // 一把尺）——手改／損壞匯率極大（外幣折港幣溢出 inf）
        // 或者顯示貨幣匯率極細（除完溢出 inf）嗰陣以前回 0，
        // 成筆外幣交易喺結餘／統計／淨資產靜靜消失；NaN 先回 0。
        if value == .infinity { return maxConvertedMinor }
        if value == -.infinity { return -maxConvertedMinor }
        guard value.isFinite else { return 0 }
        return Int(min(Double(maxConvertedMinor),
                       max(-Double(maxConvertedMinor), value.rounded())))
    }

    /// Round8 資料完整性：金額總額飽和加法。逐筆換算封頂
    /// maxConvertedMinor（1e14），但總額以前用 += 直接加——
    /// 損壞備份還原出嚟嘅大額交易夠多（約 9 萬筆封頂額）
    /// 就 Int overflow crash 統計／帳目頁。飽和喺 Int.max／
    /// Int.min，正常金額結果同 += 完全一樣。
    static func saturatingAddMinor(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard overflow else { return sum }
        return rhs > 0 ? Int.max : Int.min
    }

    /// Overnight round9：飽和減法（同 saturatingAddMinor 一對）。
    /// 總額飽和咗之後再做差額／取負（比較分支 diff、負債
    /// -balance、預算剩額）以前用普通 -／一元負號，Int.max
    /// 減負數或者 -Int.min 直接 overflow crash。正常金額
    /// 結果同普通減法完全一樣。
    static func saturatingSubtractMinor(_ lhs: Int, _ rhs: Int) -> Int {
        let (difference, overflow) = lhs.subtractingReportingOverflow(rhs)
        guard overflow else { return difference }
        return rhs < 0 ? Int.max : Int.min
    }

    /// Overnight round22：Double → Int 飽和轉換（四捨五入）。
    /// 注意 Double(Int.max) 本身係 2^63，Int(min(Double(Int.max),
    /// x)) 喺 x 夠大嗰陣仍然 overflow crash——要先同
    /// Double(Int.max) 比較、夠大直接回 Int.max。平均數／
    /// 預算推算嗰啲 Double 除法結果一律經呢度。
    static func saturatingInt(fromDouble value: Double) -> Int {
        // v4.1.157 area C：±inf 係飽和唔係無效——未飽和
        // Double 總額加到溢出 inf 嗰陣以前回 0，統計／
        // 預測總額無啦啦變零；NaN 先至回 0。
        if value == .infinity { return Int.max }
        if value == -.infinity { return Int.min }
        guard value.isFinite else { return 0 }
        let rounded = value.rounded()
        if rounded >= Double(Int.max) { return Int.max }
        if rounded <= Double(Int.min) { return Int.min }
        return Int(rounded)
    }

    static func hkdEquivalent(amountMinor: Int, currencyCode: String) -> Int {
        let code = CurrencyMinorUnits.normalizedCode(currencyCode)
        if code == "HKD" {
            return min(maxConvertedMinor, max(-maxConvertedMinor, amountMinor))
        }
        let rate = exchangeRate(for: code)
        // Overnight Part C C1：除數跟 CurrencyMinorUnits
        // （VND／IDR 零小數除 1、KWD／BHD／OMR 三小數
        // 除 1000），同 parser 入帳約定一致；以前 VND／IDR
        // 除 100 折合少 100 倍，KWD 除 100 折合多 10 倍。
        let divisor = CurrencyMinorUnits.divisor(for: code)
        return clampedMinor(Double(amountMinor) / divisor * rate * 100.0)
    }

    /// v4.1.3：將一筆交易換算做用戶揀咗嘅顯示貨幣（minor units）。
    /// 先經港幣（匯率表：1 單位外幣 = 幾多港幣），再除以顯示貨幣嘅匯率。
    /// 顯示貨幣 minor 倍數跟 CurrencyMinorUnits（JPY／KRW／
    /// VND／IDR 乘 1、KWD／BHD／OMR 乘 1000、其餘乘 100）。
    static func convertedMinor(amountMinor: Int, currencyCode: String) -> Int {
        let display = displayCurrency
        // Overnight round22：顯示貨幣同交易貨幣一樣就係原額，
        // 唔好經港幣兜一圈再四捨五入兩次——以前顯示 KRW 嗰陣
        // ₩1 變 ₩2、顯示 VND／IDR／THB 細額直接變 0，統計
        // 同原額對唔上。封頂同 hkdEquivalent 一致。
        if CurrencyMinorUnits.normalizedCode(currencyCode) == display {
            return min(maxConvertedMinor,
                       max(-maxConvertedMinor, amountMinor))
        }
        let hkdMinor = hkdEquivalent(amountMinor: amountMinor, currencyCode: currencyCode)
        if display == "HKD" { return hkdMinor }
        let displayRate = exchangeRate(for: display)
        if displayRate <= 0 { return hkdMinor }
        let displayMajor = Double(hkdMinor) / 100.0 / displayRate
        let multiplier = CurrencyMinorUnits.divisor(for: display)
        return clampedMinor(displayMajor * multiplier)
    }

    /// v4.1.11：一筆交易嘅顯示貨幣金額。匯入交易有原檔港幣金額（hkdMinor > 0）
    /// 就用佢做基準，唔用匯率表重算，總數先同原檔一仙不差。
    static func convertedMinor(for transaction: LedgerTransaction) -> Int {
        // Round91 fuzz7：負額退款（amountMinor 負、原檔
        // hkdMinor 同樣負，CSV 退款行）以前 hkdMinor > 0
        // 唔成立，跌返匯率估算，統計同原檔差一截（正額
        // 嗰邊一仙不差、退款嗰邊估算）。符號對得上先信
        // 原檔；符號相反／原額零係損壞數據，照舊唔信
        // （同雷達 hkdMinor 守衛同一把尺）。
        if transaction.amountMinor != 0,
           transaction.hkdMinor != 0,
           (transaction.amountMinor > 0)
               == (transaction.hkdMinor > 0) {
            return convertedMinor(amountMinor: transaction.hkdMinor, currencyCode: "HKD")
        }
        return convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
    }

    /// Round7 統計審核：每月預算（港幣元，Double 儲存）→ minor units
    /// 唯一算法。以前五處各寫一套：BudgetCalculator／LocalAI 四捨五入，
    /// 預算頁／AI 洞察／widget 快照／超支提醒截尾——預算 0.29 元
    /// （29.999… 仙）嗰邊計 28 仙、呢邊 29 仙，同一預算唔同畫面差一仙，
    /// 進度／剩額／提醒門檻全部對唔上。NaN／inf／負數當未設定，
    /// 天文數字封頂，唔可以令 Int() 溢出 crash。
    static func budgetMinor(hkd: Double) -> Int {
        guard hkd > 0, hkd.isFinite else { return 0 }
        return Int(min((hkd * 100.0).rounded(), Double(maxConvertedMinor)))
    }

    /// 每月預算換算做顯示貨幣 minor units（同支出總額同一貨幣先比較）。
    static func budgetDisplayMinor(hkd: Double) -> Int {
        convertedMinor(amountMinor: budgetMinor(hkd: hkd), currencyCode: "HKD")
    }

    /// 換算後金額文字（顯示貨幣），例如 JPY 交易揀 HKD 顯示就係「HKD 52.00」。
    static func convertedText(amountMinor: Int, currencyCode: String) -> String {
        LedgerTransaction.format(amountMinor: convertedMinor(amountMinor: amountMinor, currencyCode: currencyCode), currencyCode: displayCurrency)
    }

    static func refreshExchangeRates() async -> Bool {
        // Overnight Part C C1：補返 frankfurter（ECB 來源）支援
        // 嘅 SEK／NOK／DKK／PLN／CZK／HUF／TRY／ZAR／MXN／
        // BRL，唔好永遠停喺後備約數。TWD／MOP／VND／AED／
        // KWD 等 ECB 冇嘅貨幣唔可以加入嚟（成個請求會失敗），
        // 繼續用後備約數／用戶手改值。
        guard let url = URL(string: "https://api.frankfurter.app/latest?from=HKD&to=USD,JPY,CNY,EUR,GBP,KRW,THB,AUD,CAD,SGD,NZD,CHF,MYR,PHP,IDR,INR,SEK,NOK,DKK,PLN,CZK,HUF,TRY,ZAR,MXN,BRL") else {
            return false
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            struct Response: Decodable {
                var rates: [String: Double]
            }
            let decoded = try JSONDecoder().decode(Response.self, from: data)
            var rates = exchangeRates
            rates["HKD"] = 1.0
            for (code, perHKD) in decoded.rates where perHKD > 0 {
                rates[code] = 1.0 / perHKD
            }
            exchangeRates = rates
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Round10 戶口結餘（唯一算法：戶口頁／LocalAI／AI 摘要共用）

/// 以前三處各寫一套：戶口頁只列 preset＋自訂＋交易出現過嘅戶口，
/// 期初結餘有、但未有交易又唔係自訂嘅戶口（例如還原備份入嚟嘅）
/// 喺戶口頁消失、淨資產少計，LocalAI 卻計埋，兩邊對唔上。
/// 呢度統一：期初戶口一定出現；戶口名 trim＋已知別名合併
/// （" Cash "／"payme"／"Octopus" 同 preset 係同一戶口）；
/// 空戶口名當現金（模型預設）；只計已確認、非垃圾桶交易；
/// 轉賬來源減、目的加，目的未指定（空）= 轉出至外部，來源照減
/// （以前成筆跳過，轉賬去俾人／還款確認咗結餘都唔郁，淨資產虛高）；
/// 自己轉俾自己淨額零。金額係顯示貨幣 minor units，
/// 期初結餘以港幣儲存、換算一次；交易逐筆換算（同統計一致）。
/// 呼叫方負責先篩目前帳本（同戶口頁／AI 對話現有做法一致）。
/// Logic round2：未來日期嘅已確認交易（預先入定嘅定期支出／
/// 預約轉賬）唔入「現時」結餘——referenceDate 之後嘅一律排除，
/// 到嗰日先自動計入；唔係今日結餘俾未發生嘅交易拉低／拉高。
/// 邊界：createdAt == referenceDate 當已發生，照計。
enum AccountBalanceCalculator {
    struct Balance: Identifiable, Equatable {
        var name: String
        var balanceMinor: Int
        /// Round158 fuzz：未飽和結餘（排序／總資產／淨值用）。
        /// balanceMinor 飽和到 Int.max 之後，兩戶口真額差一倍
        /// 都同值，排序跟名唔跟真額；總數飽和逐個加又次序
        /// 依賴（Int.max+Int.max 飽和再加 Int.min 出 -1，
        /// 調轉次序出 Int.max-1）。
        var doubleBalanceMinor: Double? = nil
        var effectiveDoubleBalance: Double {
            doubleBalanceMinor ?? Double(balanceMinor)
        }
        var id: String { name }
    }

    static let presetAccounts = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]

    private static let aliases: [String: String] = [
        "cash": "現金", "octopus": "八達通", "credit card": "信用卡",
        "creditcard": "信用卡", "bank": "銀行", "wechat": "WeChat Pay",
        "wechatpay": "WeChat Pay", "alipay": "AlipayHK", "alipayhk": "AlipayHK",
        "payme": "PayMe",
        // Round64：匯入／備份常見寫法，唔合併會變兩個戶口分開計。
        "alipay hk": "AlipayHK", "we chat pay": "WeChat Pay",
        "octopus card": "八達通", "credit-card": "信用卡",
        // Overnight round26：中文寫法同英文別名對稱（key 經
        // LedgerSearch.normalized，簡體「八达通卡」都入到）。
        "八達通卡": "八達通",
        // Overnight round61 fuzz3：香港電子錢包中文產品名。
        // parser 一早將「微信支付／支付寶」訊息映射做
        // WeChat Pay／AlipayHK 入帳，但用戶手動新增／匯入
        // 寫中文名嗰陣 canonical 認唔到，變多個戶口結餘
        // 拆開、篩選揀 preset 漏咗中文名嗰啲筆。key 經
        // normalized，簡體「支付宝香港」都入到。
        "微信支付": "WeChat Pay", "微信": "WeChat Pay",
        "支付寶": "AlipayHK", "支付寶香港": "AlipayHK",
        "payme by hsbc": "PayMe",
        "wechat-pay": "WeChat Pay", "alipay-hk": "AlipayHK",
        // Overnight round85 fuzz4：preset 寫法變體以前變
        // 多個戶口——樂悠咭（key 經咭→卡 folding）／
        // JoyYou 同 parser 八達通入帳拆開、Pay Me／
        // WeChat Pay HK（app 正式名）同 preset 拆開、
        // 現金戶口／銀行戶口同泛稱 preset 拆開。
        "樂悠卡": "八達通", "joyyou": "八達通",
        "joy you": "八達通",
        "pay me": "PayMe", "pay-me": "PayMe",
        "wechat pay hk": "WeChat Pay",
        "微信支付香港": "WeChat Pay",
        "支付寶hk": "AlipayHK",
        "現金戶口": "現金", "cash account": "現金",
        "銀行戶口": "銀行", "bank account": "銀行",
        // Overnight round99 fuzz5：電子錢包／preset 加
        // 戶口／帳戶／錢包後綴（PayMe戶口、支付寶帳戶、
        // 微信錢包、信用卡戶口、八達通戶口）以前變多個
        // 戶口結餘拆開，同現金戶口／銀行戶口同一把尺。
        // 銀行卡／現金錢包唔合併（卡同戶口、銀包實物同
        // 現金可能係刻意分開）。
        "payme戶口": "PayMe", "payme帳戶": "PayMe",
        "payme錢包": "PayMe",
        "支付寶帳戶": "AlipayHK", "支付寶錢包": "AlipayHK",
        "alipayhk錢包": "AlipayHK",
        "微信錢包": "WeChat Pay", "微信支付錢包": "WeChat Pay",
        "wechat pay錢包": "WeChat Pay",
        "信用卡戶口": "信用卡", "credit cards": "信用卡",
        "八達通戶口": "八達通",
        // Overnight round107 final fuzz：香港常用錢包
        // 中英名以前拆身份（拍住賞／Tap & Go、貝寶／
        // PayPal、Apple Pay／Apple Wallet、GPay／
        // Google Pay），結餘／篩選分開計。
        "拍住賞": "拍住賞", "tap & go": "拍住賞",
        "tap and go": "拍住賞", "tapngo": "拍住賞",
        "tap&go": "拍住賞",
        "貝寶": "PayPal", "paypal": "PayPal",
        "apple pay": "Apple Pay",
        "apple wallet": "Apple Pay",
        "apple錢包": "Apple Pay",
        "gpay": "Google Pay", "google pay": "Google Pay",
        "google wallet": "Google Pay"
    ]

    /// Overnight round85 fuzz4：銀行戶口中英全名身份。
    /// sender 身份 round77 一早認得 HSBC＝匯豐銀行＝
    /// Hang Seng Bank Limited，但戶口身份冇——手動加
    /// 「匯豐銀行」、匯入「HSBC」、月結單「The Hongkong
    /// and Shanghai Banking Corporation Limited」係
    /// 三個戶口，結餘／期初／篩選全部拆開。只認成個名
    /// 等值（compact 後查表＋公司後綴逐層剝），唔剝
    /// card／信用卡後綴——恒生信用卡同恒生銀行照舊係
    /// 兩個戶口。顯示名保留用戶寫法，只合併身份。
    private static let bankIdentityAliases: [String: String] = [
        "hsbc": "hsbc", "匯豐": "hsbc", "匯豐銀行": "hsbc",
        "thehongkongandshanghaibankingcorporation": "hsbc",
        "hongkongandshanghaibankingcorporation": "hsbc",
        "hangseng": "hangseng", "恒生": "hangseng",
        "恒生銀行": "hangseng",
        "bochk": "bochk", "bankofchina": "bochk",
        "中銀": "bochk", "中銀香港": "bochk",
        "中國銀行": "bochk", "中國銀行香港": "bochk",
        "standardchartered": "scb", "scb": "scb",
        "渣打": "scb", "渣打銀行": "scb",
        "dbs": "dbs", "星展": "dbs", "星展銀行": "dbs",
        "za": "zabank", "zabank": "zabank",
        "眾安": "zabank", "眾安銀行": "zabank",
        "mox": "mox", "moxbank": "mox",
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
        "livi": "livi", "livibank": "livi",
        // Overnight round107 final fuzz：livi／WeLab
        // 中文正式名（理慧銀行／匯立銀行）以前認唔到，
        // 同英文名拆身份；建行亞洲／交銀／招商永隆／
        // 上海商業／南洋商業簡稱同理。
        // Overnight round115 fuzz2：華僑永亨（永亨／
        // Wing Hang）以前同 OCBC 拆身份；工銀／ICBC、
        // 建行／CCB 簡稱同工銀亞洲／建銀亞洲拆開，
        // 結餘／篩選分開計。
        "華僑永亨": "ocbc", "華僑永亨銀行": "ocbc",
        "永亨": "ocbc", "永亨銀行": "ocbc",
        "winghang": "ocbc", "ocbcwinghang": "ocbc",
        "工銀": "icbcasia", "icbc": "icbcasia",
        "建行": "ccbasia", "ccb": "ccbasia",
        "理慧銀行": "livi", "理慧": "livi",
        "匯立銀行": "welab", "匯立": "welab",
        "建行亞洲": "ccbasia", "交銀": "bocom",
        "招商永隆": "winglung",
        "上海商業": "shacom", "南洋商業": "ncb",
        "welab": "welab", "welabbank": "welab",
        "antbank": "antbank", "螞蟻銀行": "antbank",
        "fusionbank": "fusionbank", "富融銀行": "fusionbank",
        "paobank": "paobank", "平安壹賬通銀行": "paobank",
        "airstarbank": "airstar", "天星銀行": "airstar",
        // Overnight round238 fuzz：web 一早認、app 漏咗嘅
        // 全名／簡稱以前拆身份——Chiyu Banking
        // Corporation／ICBC Asia／CCB Asia／Ping An
        // OneConnect 英文全名，螞蟻／富融／天星／大眾／
        // 集友／南洋／花旗／永隆簡稱（web canonical
        // 跌返簡稱本身、app 只認「…銀行」全名）。
        // 平安壹帳通要用帳：identityKey 將賬 folding
        // 做帳，舊 key「平安壹賬通銀行」永遠查唔中，
        // PAO Bank 同中文名一直係兩個戶口。
        "chiyubankingcorporation": "chiyu",
        "chiyubanking": "chiyu",
        "industrialandcommercialbankofchinaasia": "icbcasia",
        "chinaconstructionbankasia": "ccbasia",
        "pinganoneconnectbank": "paobank",
        "平安壹帳通銀行": "paobank",
        "平安壹帳通": "paobank",
        "螞蟻": "antbank", "富融": "fusionbank",
        // Overnight round250 fuzz：Oversea-Chinese
        // Banking Corporation (Hong Kong) Limited
        // 以前剝完後綴剩 overseachinesebanking
        // 查唔到表，同 OCBC 拆身份（web 別名拼錯
        // overseas 一齊修）；卡照分開。
        "overseachinesebanking": "ocbc",
        "天星": "airstar", "大眾": "publicbank",
        "集友": "chiyu", "南洋": "ncb",
        "花旗": "citi", "永隆": "winglung",
        // Overnight round254 fuzz：簡稱身份 web/app
        // 唔齊——BOCOM／Airstar／華僑／建銀／
        // Nanyang web 認、app 拆身份；PAO／PAOB
        // 兩邊都漏（web 同步補 scb／ncb／pao，
        // app 一早認 scb／ncb）；卡照分開。
        "bocom": "bocom", "airstar": "airstar",
        "華僑": "ocbc", "建銀": "ccbasia",
        "nanyang": "ncb", "pao": "paobank",
        "paob": "paobank",
        // Overnight round258 fuzz：中信銀行（國際）
        // ／CNCBI 以前唔喺身份表（web 同步補），
        // 同本體拆身份；卡照分開。
        "cncbi": "cncbi",
        "chinaciticbankinternational": "cncbi",
        "中信國際": "cncbi", "中信銀行國際": "cncbi"
    ]

    /// 銀行身份 key（認唔到回 nil）。公司後綴逐層剝再
    /// 查表；bank／銀行後綴只喺剝完查到表先算，免得
    /// 「ABC Bank」同「ABC」亂合併。
    private static func bankIdentityKey(
        forCanonicalName name: String
    ) -> String? {
        var compact = String(LedgerSearch.identityKey(name)
            .filter { $0.isLetter || $0.isNumber })
        if let hit = bankIdentityAliases[compact] {
            return hit
        }
        // Overnight round99 fuzz5：「The HSBC」呢類帶冠詞
        // 寫法以前認唔到；剝 the 後查到表先算，唔亂合併。
        if compact.hasPrefix("the"),
           let hit = bankIdentityAliases[
               String(compact.dropFirst(3))] {
            return hit
        }
        let corporateSuffixes = [
            // Overnight round238 fuzz：股份有限公司要
            // 行先過有限公司，唔係恒生銀行股份有限
            // 公司剝剩「恒生銀行股份」查唔到表，
            // 同恒生拆身份（web 同步修）。
            "股份有限公司", "有限公司", "limited",
            "corporation", "company",
            "hongkong", "香港", "ltd", "hk"
        ]
        var stripped = true
        while stripped {
            stripped = false
            for suffix in corporateSuffixes
            where compact.hasSuffix(suffix) {
                let remaining = String(
                    compact.dropLast(suffix.count))
                let minimum = suffix == "hk" ? 3 : 2
                guard remaining.count >= minimum else {
                    continue
                }
                compact = remaining
                stripped = true
                if let hit = bankIdentityAliases[compact] {
                    return hit
                }
                // Overnight round246 fuzz：The Bank of
                // East Asia, Limited／The Shanghai
                // Commercial Bank Limited 剝完公司後綴
                // 剩 the… 查唔到表，同本體拆身份
                // （web 認到）；剝 the 後查到表先算。
                if compact.hasPrefix("the"),
                   let hit = bankIdentityAliases[
                       String(compact.dropFirst(3))] {
                    return hit
                }
                break
            }
        }
        for suffix in ["bank", "銀行"]
        where compact.hasSuffix(suffix) {
            let remaining = String(
                compact.dropLast(suffix.count))
            if let hit = bankIdentityAliases[remaining] {
                return hit
            }
            // Round246：The … Bank 剝 bank 後剩
            // the… 同上，剝 the 查到表先算。
            if remaining.hasPrefix("the"),
               let hit = bankIdentityAliases[
                   String(remaining.dropFirst(3))] {
                return hit
            }
        }
        return nil
    }

    /// 搜尋用銀行別名欄位：存 HSBC 打「匯豐」都要中，
    /// 同結餘身份同一把尺。認唔到回空。
    static func accountSearchAliases(
        for raw: String
    ) -> [String] {
        // Overnight round99 fuzz5：戶口名帶帳戶類型後綴
        // （HSBC 儲蓄戶口、匯豐信用卡、恒生綜合戶口）身份
        // 照舊同銀行本體分開（結餘唔合併），但搜尋打
        // 「匯豐」以前搵唔到呢啲筆——搜尋別名剝類型後綴
        // 再查銀行，身份唔受影響。
        func searchIdentity() -> String? {
            let canonical = canonicalAccountName(raw)
            if let hit = bankIdentityKey(
                forCanonicalName: canonical) {
                return hit
            }
            var compact = String(
                LedgerSearch.identityKey(canonical)
                    .filter { $0.isLetter || $0.isNumber })
            let typeSuffixes = [
                "儲蓄戶口", "綜合戶口", "往來戶口", "活期戶口",
                "定期戶口", "支票戶口", "信用卡", "儲蓄",
                "活期", "定期", "戶口", "帳戶",
                "savingsaccount", "currentaccount",
                "creditcard", "savings", "account",
                // Overnight round107 final fuzz：帶幣別／
                // 卡後綴戶口（HSBC外幣戶口、匯豐美元
                // 戶口、恒生港元戶口、匯豐卡）以前剝完
                // 戶口剩返幣別，搜銀行名搵唔到；逐層剝
                // 到銀行本體先算，身份照舊分開。
                "外幣戶口", "港元戶口", "美元戶口",
                "外幣", "港元", "港幣", "美元", "人民幣",
                "日圓", "英鎊", "卡"
            ]
            var stripped = true
            while stripped {
                stripped = false
                for suffix in typeSuffixes
                where compact.hasSuffix(suffix) {
                    let remaining = String(
                        compact.dropLast(suffix.count))
                    guard remaining.count >= 2 else { continue }
                    compact = remaining
                    stripped = true
                    if let hit = bankIdentityKey(
                        forCanonicalName: compact) {
                        return hit
                    }
                    break
                }
            }
            return nil
        }
        guard let identity = searchIdentity() else { return [] }
        switch identity {
        case "hsbc":
            return ["HSBC", "匯豐", "匯豐銀行", "滙豐銀行"]
        case "hangseng":
            return ["Hang Seng", "Hang Seng Bank", "恒生", "恒生銀行"]
        case "bochk":
            return ["BOCHK", "Bank of China", "中銀", "中銀香港", "中國銀行"]
        case "scb":
            return ["Standard Chartered", "SCB", "渣打", "渣打銀行"]
        case "dbs":
            return ["DBS", "星展", "星展銀行"]
        case "zabank":
            return ["ZA Bank", "眾安", "眾安銀行"]
        case "mox":
            return ["Mox", "Mox Bank"]
        case "bea":
            return ["Bank of East Asia", "BEA", "東亞銀行"]
        case "dahsing":
            return ["Dah Sing Bank", "大新銀行"]
        case "chonghing":
            return ["Chong Hing Bank", "創興銀行"]
        case "fubon":
            return ["Fubon Bank", "富邦銀行"]
        case "shacom":
            return ["Shanghai Commercial Bank", "上海商業銀行"]
        case "chiyu":
            return ["Chiyu Bank", "集友銀行"]
        case "ncb":
            return ["Nanyang Commercial Bank", "南洋商業銀行"]
        case "icbcasia":
            return ["ICBC Asia", "ICBC", "工銀亞洲", "工銀"]
        case "ccbasia":
            return ["CCB Asia", "CCB", "建銀亞洲", "建行亞洲", "建行"]
        case "bocom":
            return ["Bank of Communications", "交通銀行", "交銀香港"]
        case "winglung":
            return ["CMB Wing Lung Bank", "招商永隆銀行", "永隆銀行"]
        case "publicbank":
            return ["Public Bank", "大眾銀行"]
        case "ocbc":
            return ["OCBC", "華僑銀行", "華僑永亨銀行", "永亨銀行"]
        case "citi":
            return ["Citibank", "Citi", "花旗銀行"]
        case "livi":
            return ["livi bank", "livi", "理慧銀行", "理慧"]
        case "welab":
            return ["WeLab Bank", "WeLab", "匯立銀行", "匯立"]
        case "antbank":
            return ["Ant Bank", "螞蟻銀行"]
        case "fusionbank":
            return ["Fusion Bank", "富融銀行"]
        case "paobank":
            return ["PAObank", "平安壹賬通銀行"]
        case "airstar":
            return ["Airstar Bank", "天星銀行"]
        default:
            return []
        }
    }

    /// 戶口名正規化：trim、空當現金、已知英文別名／大小寫合併做 preset 名。
    /// 自訂戶口名原樣保留（只 trim），唔亂合併唔同嘅自訂戶口。
    static func canonicalAccountName(_ raw: String) -> String {
        // Round64：內部連續空白／全形空白壓做一個空格，
        // "WeChat  Pay" 同 preset 係同一戶口。
        // Overnight round42：先剝不可見格式字元（貼上黐住嘅
        // 零寬空格等），「現金\u{200B}」先認得返 preset、
        // 淨零寬字元嘅名當空（現金），唔好變睇唔到嘅戶口。
        let trimmed = LedgerSearch
            .strippingInvisibleFormatCharacters(raw)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
        if trimmed.isEmpty { return "現金" }
        if presetAccounts.contains(trimmed) { return trimmed }
        // ContinuousRound8：全形／重音寫法（Ｃａｓｈ／ＰａｙＭｅ）
        // 以前 lowercased 認唔到別名，變多個戶口分開計。
        // Overnight round26：連簡繁——「现金／银行／八达通」
        // （內地匯入／簡體備份）以前變多個戶口同 preset 分開計，
        // 搜尋搵到但結餘拆開。key 同搜尋同一套 normalized。
        let key = LedgerSearch.normalized(trimmed)
        if let alias = aliases[key] { return alias }
        if let preset = presetAccounts.first(where: {
            LedgerSearch.normalized($0) == key
        }) {
            return preset
        }
        return trimmed
    }

    /// ContinuousRound8：戶口身份 key。自訂戶口以前原樣保留
    /// 大小寫做 dict key：「Mox」／「mox」／「ＭＯＸ」／「HSBC」／
    /// 「hsbc」喺結餘／期初／卡結欠分開計，但搜尋／戶口篩選
    /// （LedgerSearch.equal 有 folding）又當同一戶口——篩出嚟
    /// 嘅交易總額同戶口頁邊一行都對唔上。身份一律 folding，
    /// 顯示名保留 knownAccounts／第一次出現嘅寫法。
    static func accountIdentityKey(_ raw: String) -> String {
        // Overnight round26：自訂戶口簡繁變體（「汇丰」／「匯豐」）
        // 同一身份，同搜尋／篩選一致；顯示名保留原寫法。
        let name = canonicalAccountName(raw)
        // Overnight round85 fuzz4：銀行中英全名同一身份
        // （HSBC／匯豐銀行／滙豐銀行有限公司），加前綴
        // 免得同自訂戶口字面名撞 key。
        if let bank = bankIdentityKey(forCanonicalName: name) {
            return "\u{1}bank:" + bank
        }
        return LedgerSearch.normalized(name)
    }

    /// Overnight round42：戶口名係咪實質空白（空／全空格／
    /// 淨不可見格式字元）。目的地實質空白 = 轉出外部、
    /// 來源實質空白 = 現金，兩邊都要用同一把尺，唔好
    /// 零寬字元目的地喺結餘當現金、喺篩選當外部。
    static func isBlankAccountName(_ raw: String) -> Bool {
        LedgerSearch.strippingInvisibleFormatCharacters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }

    /// 兩個戶口名係咪同一戶口（別名＋大小寫／全形／重音 folding）。
    /// 空目的地唔係現金戶口：呼叫方要先分開處理空字串，
    /// 呢度空對空都唔當相等，免轉賬目的地誤配。
    static func matchesAccount(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs {
            return !isBlankAccountName(lhs)
        }
        if isBlankAccountName(lhs) || isBlankAccountName(rhs) {
            return false
        }
        return accountIdentityKey(lhs) == accountIdentityKey(rhs)
    }

    /// Overnight round42：戶口選項按身份去重（preset「現金」
    /// 同匯入「Cash」／自訂「mox」同交易「Mox」以前 exact
    /// 去重，picker／篩選選單出兩行同一戶口，揀邊行結果
    /// 一樣但用戶以為係兩個戶口）。保留第一次出現寫法；
    /// preservingExact 入面嘅現值寫法就算身份重複都保留，
    /// 唔係 picker 嘅 tag 對唔上選項會變空白。實質空白
    /// 名唔入選項（轉入 picker 會有兩個 tag "" 撞 id）。
    static func deduplicatedAccountOptions(
        _ names: [String],
        preservingExact: Set<String> = [],
        hiddenAccounts: [String] = []
    ) -> [String] {
        // Area A audit：隱藏戶口唔再出現喺新增／編輯 picker
        // （唔係隱藏完照揀到入新交易，入咗又喺戶口頁／淨資產
        // 唔見，似唔見咗錢）；現值（編輯緊嗰筆嘅戶口／目的地）
        // 就算隱藏都保留，唔好 picker tag 對唔上變空白。
        let hiddenKeys = Set(hiddenAccounts
            .filter { !isBlankAccountName($0) }
            .map { accountIdentityKey($0) })
        var result: [String] = []
        var seenKeys: Set<String> = []
        var seenExact: Set<String> = []
        // 交易戶口名重複率好高，identity key 按原字串 cache，
        // 唔好逐筆 folding（5000 筆編輯頁開啟）。
        var keyCache: [String: String] = [:]
        for name in names where !isBlankAccountName(name) {
            if seenExact.contains(name) { continue }
            let key: String
            if let cached = keyCache[name] {
                key = cached
            } else {
                key = accountIdentityKey(name)
                keyCache[name] = key
            }
            if hiddenKeys.contains(key)
                && !preservingExact.contains(name) {
                continue
            }
            if seenKeys.insert(key).inserted
                || preservingExact.contains(name) {
                result.append(name)
                seenExact.insert(name)
            }
        }
        return result
    }

    /// Area A audit：重置周期值正規化。UI 只寫 daily／monthly／
    /// yearly，但備份／手改存檔可以帶 "Daily"／" monthly "／
    /// 「每月」——以前 exact 對唔上就靜靜當唔重置，結餘同用戶
    /// 設定對唔上。認唔到／none 回 nil（唔重置）。
    static func normalizedResetSchedule(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let key = LedgerSearch
            .strippingInvisibleFormatCharacters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.widthInsensitive, .caseInsensitive],
                     locale: nil)
        switch key {
        // Round123 fuzz：每一天／每個月／每个月／每一年
        // （其他 app 匯出／手改備份常見寫法）以前認唔到，
        // 靜靜當唔重置，同 "Daily" 變體同一類問題。
        case "daily", "day", "每日", "每天", "每一天", "日":
            return "daily"
        case "monthly", "month", "每月", "每個月", "每个月", "月":
            return "monthly"
        case "yearly", "annual", "annually", "year", "每年",
             "每一年", "年":
            return "yearly"
        default: return nil
        }
    }

    /// 某戶口生效嘅重置周期（按身份查，唔係 exact key）：
    /// 存檔 key 寫「Cash」／「mox」嗰陣，詳情頁以前 exact
    /// 查唔到顯示「唔重置」，撳儲存又清唔走別名 key，改極
    /// 都仲重置。同一身份多個 key 嗰陣定序揀（同 balances 一致）：
    /// key 本身係正規名嘅優先，其次 key 排序第一個。
    static func resetSchedule(
        forAccount account: String,
        in schedules: [String: String]
    ) -> String? {
        let key = accountIdentityKey(account)
        let matches = schedules.filter {
            !isBlankAccountName($0.key)
                && accountIdentityKey($0.key) == key
                && normalizedResetSchedule($0.value) != nil
        }
        // 同 balances() 預計嗰套定序完全一致：key 本身係
        // 正規名嘅優先，其次 key 排序第一個——詳情頁顯示
        // 嘅周期先係結餘實際用緊嗰個。
        let ordered = matches.keys.sorted {
            let leftPriority = $0 == canonicalAccountName($0) ? 0 : 1
            let rightPriority = $1 == canonicalAccountName($1) ? 0 : 1
            if leftPriority != rightPriority {
                return leftPriority < rightPriority
            }
            return $0 < $1
        }
        guard let firstKey = ordered.first else { return nil }
        return normalizedResetSchedule(matches[firstKey])
    }

    /// 寫入重置周期：清走同一身份嘅別名 key 再寫正規名
    /// （同 updatedOpeningBalances 一把尺）；schedule 認唔到
    /// ／none 就清走晒＝唔重置，唔留舊別名 key 繼續生效。
    static func updatedResetSchedules(
        _ schedules: [String: String],
        account: String, schedule: String?
    ) -> [String: String] {
        let key = accountIdentityKey(account)
        // Round123 fuzz：實質空白 key 永遠唔生效（balances／
        // resetSchedule 都跳過），以前寫入嗰陣仲保留住，
        // 匯出備份又原樣帶走，永遠清唔走嘅死設定。寫入
        // 順手清走，同備份匯入清洗同一把尺。
        var result = schedules.filter {
            !isBlankAccountName($0.key)
                && accountIdentityKey($0.key) != key
        }
        if let normalized = normalizedResetSchedule(schedule) {
            result[canonicalAccountName(account)] = normalized
        }
        return result
    }

    /// 隱藏清單正規化：去實質空白（空名身份係現金，損壞
    /// 存檔一個 "" 就會無啦啦隱藏現金、恢復行仲係空白名）、
    /// 按身份去重保留第一次寫法（重複行喺 SwiftUI ForEach
    /// id 撞、恢復撳一次清唔晒別名寫法）。
    static func normalizedHiddenAccounts(
        _ accounts: [String]
    ) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for name in accounts where !isBlankAccountName(name) {
            if seen.insert(accountIdentityKey(name)).inserted {
                result.append(name)
            }
        }
        return result
    }

    /// Round123 fuzz：重置周期表正規化（備份匯入／匯出共用，
    /// 以前匯入有一套清洗、匯出原樣寫出，損壞存檔嘅
    /// "weekly"／空白 key／別名重複照入備份檔）。只收認得
    /// 嘅值並正規化；同一身份別名 key 定序去重，正規名
    /// key 贏別名、兩個都係別名就排序第一個贏，同
    /// balances／resetSchedule 同一把尺。
    static func normalizedResetSchedules(
        _ schedules: [String: String]
    ) -> [String: String] {
        var cleaned: [String: String] = [:]
        for account in schedules.keys.sorted() {
            guard !isBlankAccountName(account),
                  let schedule = normalizedResetSchedule(
                    schedules[account])
            else { continue }
            let name = canonicalAccountName(account)
            let identity = accountIdentityKey(name)
            let existingIsCanonical = cleaned.keys.contains {
                accountIdentityKey($0) == identity
                    && $0 == canonicalAccountName($0)
            }
            if account == name {
                for key in cleaned.keys.filter({
                    accountIdentityKey($0) == identity
                }) {
                    cleaned.removeValue(forKey: key)
                }
                cleaned[name] = schedule
            } else if !existingIsCanonical,
                      !cleaned.keys.contains(where: {
                          accountIdentityKey($0) == identity
                      }) {
                cleaned[account] = schedule
            }
        }
        return cleaned
    }

    /// 戶口係咪隱藏咗（按身份，空白隱藏項唔算——空名
    /// 身份係現金，損壞存檔唔好隱藏現金）。
    static func isHiddenAccount(
        _ account: String,
        hiddenAccounts: [String] = FeatureStore.hiddenAccounts
    ) -> Bool {
        guard !isBlankAccountName(account) else { return false }
        let key = accountIdentityKey(account)
        return hiddenAccounts.contains {
            !isBlankAccountName($0)
                && accountIdentityKey($0) == key
        }
    }

    /// Round123 fuzz：新增交易／規則嘅預設戶口。以前各
    /// 入口硬寫「現金」（定期／卡對應硬寫「信用卡」），
    /// 用戶隱藏咗嗰個戶口之後，新交易照預設入隱藏戶口，
    /// 入完喺戶口頁／淨資產唔見，似唔見咗錢。預設優先
    /// 用 preferred，隱藏咗就揀第一個未隱藏嘅 preset；
    /// 全部 preset 都隱藏就照用 preferred（冇得揀，
    /// picker preservingExact 會保留現值唔變空白）。
    static func defaultAccountName(
        hiddenAccounts: [String] = FeatureStore.hiddenAccounts,
        preferred: String = "現金"
    ) -> String {
        // Round142 fuzz：preferred 實質空白（損壞規則／舊存檔）
        // 以前原樣回空白做預設戶口，新交易入咗空白戶口、
        // picker 又冇空白選項變空白格；別名寫法（Cash）就
        // 同 preset 正規名重複出兩行。先 canonical（空白＝
        // 現金，同 balances 一把尺）先判斷隱藏同回傳。
        let preferred = canonicalAccountName(preferred)
        if !isHiddenAccount(preferred,
                            hiddenAccounts: hiddenAccounts) {
            return preferred
        }
        return presetAccounts.first {
            !isHiddenAccount($0, hiddenAccounts: hiddenAccounts)
        } ?? preferred
    }

    /// Round126：信用卡還款轉賬來源。以前固定「現金」——
    /// 現金隱藏咗照扣隱藏戶口，卡名本身係現金就自己轉
    /// 自己。揀第一個未隱藏、又唔係張卡本身嘅 preset
    /// （現金優先）；全部 preset 隱藏／撞名先跌返
    /// defaultAccountName（冇得揀，caller 再驗唔好自轉）。
    static func repaymentSourceAccountName(
        cardName: String,
        hiddenAccounts: [String] = FeatureStore.hiddenAccounts
    ) -> String {
        presetAccounts.first {
            !isHiddenAccount($0, hiddenAccounts: hiddenAccounts)
                && !matchesAccount($0, cardName)
        } ?? defaultAccountName(hiddenAccounts: hiddenAccounts)
    }

    static func resetPeriodStart(schedule: String, referenceDate: Date, calendar: Calendar = .current) -> Date? {
        // Round214 fuzz：referenceDate 非有限（NaN／inf）以前
        // daily 回 NaN 起點、monthly／yearly 回 nil 令重置
        // 戶口靜靜變唔重置；同 web 錨點／TrendCalculator
        // .windowStart round210 一把尺，壞值跌今日。
        let referenceDate = referenceDate
            .timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        switch normalizedResetSchedule(schedule) {
        case "daily": return calendar.startOfDay(for: referenceDate)
        case "monthly": return calendar.date(from: calendar.dateComponents([.year, .month], from: referenceDate))
        case "yearly": return calendar.date(from: calendar.dateComponents([.year], from: referenceDate))
        default: return nil
        }
    }
    static func balances(
        transactions: [LedgerTransaction],
        openingBalances: [String: Int] = FeatureStore.openingBalances,
        knownAccounts: [String] = [],
        referenceDate: Date = Date(),
        resetSchedules: [String: String] = FeatureStore.accountResetSchedules,
        hiddenAccounts: [String] = FeatureStore.hiddenAccounts,
        calendar: Calendar = .current
    ) -> [Balance] {
        // Round214 fuzz：referenceDate 非有限以前
        // createdAt <= NaN 全 false，全部交易跌出結餘
        // （淨資產靜靜得返期初）；壞值跌今日，同
        // resetPeriodStart 一把尺。
        let referenceDate = referenceDate
            .timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        // ContinuousRound8：totals 以身份 key 入帳，顯示名另表
        // 登記。登記優先序：knownAccounts（preset＋自訂清單，
        // 用戶自己入嘅寫法）＞期初 key（排序後第一個，唔受
        // Dictionary 次序影響）＞交易第一次出現嘅寫法。
        // Round126/128：Double 累計、最後先飽和做 Int。
        // 以前逐筆飽和 Int 加減係次序依賴：封頂額入帳
        // 之後同額退款排尾，結餘少成筆 cap；排頭就啱。
        var totals: [String: Double] = [:]
        var displayNames: [String: String] = [:]
        // Round136 效能：戶口名重複率極高，register 以前逐筆
        // canonical＋identity folding（50k 筆開戶口頁／LocalAI
        // 查結餘就係 50k 次 folding）。按原字串 cache key；
        // displayNames 登記次序同舊版一致（第一次出現先登記，
        // cache 命中嗰陣嗰個 key 一早登記咗）。
        var registerCache: [String: String] = [:]
        func register(_ raw: String) -> String {
            if let cached = registerCache[raw] { return cached }
            let name = canonicalAccountName(raw)
            let key = accountIdentityKey(name)
            if displayNames[key] == nil { displayNames[key] = name }
            registerCache[raw] = key
            return key
        }
        for account in knownAccounts {
            let key = register(account)
            if totals[key] == nil { totals[key] = 0 }
        }
        // 期初：同一戶口唔同寫法嘅 key 先以港幣加總、換算一次，
        // 唔好逐個 key 換算再加（捨入會差一仙）。
        // Round162 fuzz：alias 期初逐格飽和加係次序依賴——
        // [cap, cap, -cap] 逐格夾出 0、調轉次序出 cap，
        // 同 round158 totals 一類漏網。逐格封頂、Double
        // 加總、最後先夾返 ±maxConvertedMinor。
        var openingHKDDouble: [String: Double] = [:]
        for account in openingBalances.keys.sorted() {
            let key = register(account)
            // Overnight round5 (Part C C11)：損壞備份兩個 alias
            // key 各 Int.max，以前 += 直接溢出 crash 戶口頁。
            let capped = min(FeatureStore.maxConvertedMinor,
                             max(-FeatureStore.maxConvertedMinor,
                                 openingBalances[account] ?? 0))
            openingHKDDouble[key, default: 0] += Double(capped)
        }
        let openingHKD: [String: Int] = openingHKDDouble
            .mapValues {
                Int(min(Double(FeatureStore.maxConvertedMinor),
                        max(-Double(
                            FeatureStore.maxConvertedMinor), $0)))
            }
        for (key, opening) in openingHKD {
            // Overnight round9：結餘加總飽和，唔好俾損壞備份嘅
            // 大額交易逐筆 += 溢出 crash（逐筆換算封頂 1e14，
            // 但筆數夠多照樣爆 Int）。
            totals[key, default: 0] += Double(
                FeatureStore.convertedMinor(
                    amountMinor: opening, currencyCode: "HKD"))
        }
        // Area A audit：重置周期起點按身份預先計一次。以前
        // 逐筆交易逐邊 first(where:) 掃成個 schedules dict，
        // 仲逐個 key 做 accountIdentityKey folding——5000 筆
        // 交易開戶口頁就係幾萬次 folding。同 resetSchedule
        // 同一把尺定序（正規名 key 優先、其次排序），同一
        // 身份別名 key 寫唔同周期唔再跟 Dictionary 次序隨機。
        var resetStartByKey: [String: Date] = [:]
        var resetKeyPriority: [String: Int] = [:]
        for account in resetSchedules.keys.sorted() {
            guard !isBlankAccountName(account),
                  let schedule = normalizedResetSchedule(
                    resetSchedules[account]),
                  let start = resetPeriodStart(
                    schedule: schedule,
                    referenceDate: referenceDate,
                    calendar: calendar)
            else { continue }
            let key = accountIdentityKey(account)
            let priority = account == canonicalAccountName(account)
                ? 0 : 1
            if let existing = resetKeyPriority[key],
               existing <= priority {
                continue
            }
            resetKeyPriority[key] = priority
            resetStartByKey[key] = start
            // Round126：有重置周期嘅戶口就算今期未有交易、
            // 唔喺 known／期初清單，都要出 $0 行，唔好成行唔見。
            _ = register(account)
            if totals[key] == nil { totals[key] = 0 }
        }
        for transaction in transactions
        where transaction.status == .confirmed && !transaction.isTrashed
            && transaction.createdAt <= referenceDate {
            let converted = Double(
                FeatureStore.convertedMinor(for: transaction))
            let source = register(transaction.accountName)
            // Round126：交易全部喺重置周期之前（pre-period）
            // 嘅戶口都要出 $0 行，唔好因為 include 全 false
            // 成行消失（known／期初冇佢嗰陣）。
            if totals[source] == nil { totals[source] = 0 }
            func include(_ key: String) -> Bool {
                guard let start = resetStartByKey[key] else {
                    return true
                }
                // 邊界：周期第一刻（00:00:00）嗰筆計入新周期，
                // 前一秒嗰筆唔計（舊交易保留，唔入結餘）。
                return transaction.createdAt >= start
            }
            switch transaction.direction {
            case .income:
                if include(source) { totals[source, default: 0] += converted }
            case .expense:
                if include(source) { totals[source, default: 0] -= converted }
            case .transfer:
                let destinationRaw = transaction.destinationAccount
                if isBlankAccountName(destinationRaw) {
                    // 未指定目的地 = 錢離開咗已追蹤戶口（轉俾人／外部還款）。
                    if include(source) { totals[source, default: 0] -= converted }
                } else {
                    let destination = register(destinationRaw)
                    if totals[destination] == nil {
                        totals[destination] = 0
                    }
                    if destination != source {
                        if include(source) { totals[source, default: 0] -= converted }
                        if include(destination) { totals[destination, default: 0] += converted }
                    }
                }
            }
        }
        // 實質空白隱藏項唔算（空名身份係現金，見
        // normalizedHiddenAccounts）——損壞存檔唔好隱藏現金。
        let hiddenKeys = Set(hiddenAccounts
            .filter { !isBlankAccountName($0) }
            .map { accountIdentityKey($0) })
        return totals.filter { !hiddenKeys.contains($0.key) }
            .map { Balance(
                name: displayNames[$0.key] ?? $0.key,
                balanceMinor: FeatureStore.saturatingInt(
                    fromDouble: $0.value),
                doubleBalanceMinor: $0.value) }
            .sorted {
                if $0.effectiveDoubleBalance
                    != $1.effectiveDoubleBalance {
                    return $0.effectiveDoubleBalance
                        > $1.effectiveDoubleBalance
                }
                return $0.name < $1.name
            }
    }

    /// 某戶口期初結餘（港幣 minor）：別名 key（"Cash"／"現金 "）一齊加總，
    /// 同 balances() 嘅合併一致，編輯頁顯示嘅數先係實際用緊嗰個。
    static func openingMinor(
        forAccount account: String,
        openingBalances: [String: Int] = FeatureStore.openingBalances
    ) -> Int {
        // ContinuousRound8：大小寫／全形變體 key 一齊加總，
        // 同 balances() 身份合併一致。
        // 空 key 當現金（同 balances() register 一致），所以用
        // 身份 key 直接比，唔用 matchesAccount 嘅空字串守衛。
        let key = accountIdentityKey(account)
        // Round162 fuzz：同 balances() 一把尺——逐格封頂、
        // Double 加總、最後先夾。以前逐格飽和加兼跟
        // Dictionary 次序，[cap, cap, -cap] 結果隨機。
        let doubleSum = openingBalances.reduce(0.0) { sum, entry in
            guard accountIdentityKey(entry.key) == key else { return sum }
            let capped = min(FeatureStore.maxConvertedMinor,
                             max(-FeatureStore.maxConvertedMinor, entry.value))
            return sum + Double(capped)
        }
        return Int(min(Double(FeatureStore.maxConvertedMinor),
                       max(-Double(FeatureStore.maxConvertedMinor),
                           doubleSum)))
    }

    /// 寫入期初結餘：清走同一戶口嘅別名 key 再寫正規名，
    /// 唔係新舊 key 一齊俾 balances() 加總變雙計。
    static func updatedOpeningBalances(
        _ openingBalances: [String: Int], account: String, minor: Int
    ) -> [String: Int] {
        let name = canonicalAccountName(account)
        let key = accountIdentityKey(account)
        var result = openingBalances.filter { accountIdentityKey($0.key) != key }
        result[name] = minor
        return result
    }

    static func balanceMap(
        transactions: [LedgerTransaction],
        openingBalances: [String: Int] = FeatureStore.openingBalances,
        knownAccounts: [String] = [],
        referenceDate: Date = Date()
    ) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: balances(
            transactions: transactions,
            openingBalances: openingBalances,
            knownAccounts: knownAccounts,
            referenceDate: referenceDate
        ).map { ($0.name, $0.balanceMinor) })
    }

    /// Overnight round85 fuzz4：按戶口身份查結餘。balanceMap
    /// 用顯示名做 key——期初寫 HSBC、交易寫匯豐銀行嗰陣
    /// 顯示名係 HSBC，攞「匯豐銀行」查表以前查唔到回 0，
    /// LocalAI 答錯結餘。身份比對先啱。
    static func balanceMinor(
        forAccount account: String,
        transactions: [LedgerTransaction],
        openingBalances: [String: Int] = FeatureStore.openingBalances,
        knownAccounts: [String] = [],
        referenceDate: Date = Date(),
        resetSchedules: [String: String] = FeatureStore.accountResetSchedules,
        calendar: Calendar = .current
    ) -> Int {
        // Area A audit：指名查某個戶口（LocalAI「PayMe 結餘
        // 幾多」）要答真結餘——以前 balances() 預設篩走隱藏
        // 戶口，查隱藏戶口永遠答 $0，似啲錢唔見咗。隱藏只係
        // 唔入戶口頁清單／淨資產合計，指名問照答（重置周期
        // 照跟，同戶口頁結餘同一把尺）。
        balances(transactions: transactions,
                 openingBalances: openingBalances,
                 knownAccounts: knownAccounts,
                 referenceDate: referenceDate,
                 resetSchedules: resetSchedules,
                 hiddenAccounts: [],
                 calendar: calendar)
            // Round142 fuzz：指名查空白戶口以前 matchesAccount
            // 空白守衛令佢永遠答 $0，但 balances／openingMinor
            // 空白一律當現金，兩邊對唔上。查之前先 canonical
            // （空白＝現金、Cash＝現金），同結餘入帳同一把尺。
            .first {
                matchesAccount(
                    $0.name, canonicalAccountName(account))
            }?
            .balanceMinor ?? 0
    }

    static func netAssets(
        transactions: [LedgerTransaction],
        openingBalances: [String: Int] = FeatureStore.openingBalances,
        referenceDate: Date = Date()
    ) -> Int {
        totals(balances: balances(
            transactions: transactions,
            openingBalances: openingBalances,
            referenceDate: referenceDate)).netMinor
    }

    /// Overnight round10：戶口頁總資產／負債／淨值飽和加總。
    /// 以前 view 自己 reduce 普通加法＋一元負號，損壞備份令
    /// 個別結餘去到 Int 極端嗰陣戶口頁一開就 overflow crash，
    /// 同 LocalAI 已經飽和嘅版本亦對唔上。正常數值結果不變。
    static func totals(balances: [Balance])
        -> (netMinor: Int, assetsMinor: Int, liabilitiesMinor: Int) {
        // Round158 fuzz：Double 累計、最後先飽和（同 round78
        // 統計／round146 結餘一把尺）——飽和 Int 逐個加次序
        // 依賴：[Int.max, Int.max, Int.min] 出 -1，調轉次序
        // 出 Int.max-1，戶口頁淨值跟排序次序跳。
        var net = 0.0
        var assets = 0.0
        var liabilities = 0.0
        for balance in balances {
            // Round190 fuzz：結餘損壞成 ±inf 並存嗰陣 net
            // inf + (-inf) = NaN，saturatingInt 出 0，但
            // assets／liabilities 各自飽和 Int.max，淨值同
            // 兩邊對唔上。同 CategoryBudgets round178 一把
            // 尺：只夾 ±inf 到 ±Int.max 量級，有限大額照留。
            let rawValue = balance.effectiveDoubleBalance
            guard !rawValue.isNaN else { continue }
            let value: Double
            if rawValue == .infinity {
                value = Double(Int.max)
            } else if rawValue == -.infinity {
                value = -Double(Int.max)
            } else {
                value = rawValue
            }
            net += value
            if value > 0 {
                assets += value
            } else if value < 0 {
                liabilities += -value
            }
        }
        return (
            FeatureStore.saturatingInt(fromDouble: net),
            FeatureStore.saturatingInt(fromDouble: assets),
            FeatureStore.saturatingInt(fromDouble: liabilities))
    }

    /// Overnight round10：交易係咪屬於呢個戶口（詳情列表用）。
    /// 收入／支出只認來源戶口——以前目的地欄有舊值（匯入／
    /// 還原帶入嚟、方向改過之後未清）嗰陣，筆交易會出現喺
    /// 目的地戶口詳情，仲顯示做嗰個戶口嘅支出／收入，但結餘
    /// 根本冇計佢，詳情同結餘對唔上。轉賬先認來源＋目的地。
    /// 空來源當現金（同 balances 一致）；空目的地唔係任何戶口。
    static func belongsToAccount(
        _ transaction: LedgerTransaction, account: String
    ) -> Bool {
        let source = isBlankAccountName(transaction.accountName)
            ? "現金" : transaction.accountName
        if matchesAccount(source, account) { return true }
        return transaction.direction == .transfer
            && matchesAccount(transaction.destinationAccount, account)
    }

    /// 呢個戶口角度嘅有號金額（轉入加、轉出／支出減、收入加），
    /// 同 balances() 嘅入帳方向一致；唔屬於呢個戶口回 0。
    static func signedMinor(
        for transaction: LedgerTransaction, account: String
    ) -> Int {
        let converted = FeatureStore.convertedMinor(for: transaction)
        let source = isBlankAccountName(transaction.accountName)
            ? "現金" : transaction.accountName
        let sourceMatches = matchesAccount(source, account)
        switch transaction.direction {
        case .income:
            return sourceMatches ? converted : 0
        case .expense:
            return sourceMatches
                ? FeatureStore.saturatingSubtractMinor(0, converted) : 0
        case .transfer:
            let destinationMatches = matchesAccount(
                transaction.destinationAccount, account)
            if destinationMatches && !sourceMatches { return converted }
            if sourceMatches && !destinationMatches {
                return FeatureStore.saturatingSubtractMinor(0, converted)
            }
            return 0
        }
    }
}

/// Round10：期初結餘輸入解析（港幣 minor units，可負數）。
/// 回 nil = 唔合法，呼叫方唔可以當 0 儲存——以前打錯字（"abc"／
/// 貼上 "(5,000)" 會計負數格式）會靜靜雞將期初結餘清零。
/// 空字串回 0（用戶主動清空）。支援 +／-／−／– 前綴、
/// "(1,234.50)" 括號負數、HK$／$ 前綴、千分位逗號。
enum OpeningBalanceParser {
    static func parseMinor(_ text: String) -> Int? {
        // Overnight round10：全形寫法（（５，０００）／－5000／
        // ＨＫ＄888）先 width-fold 做半形。以前全形括號負數
        // 認唔到，跌落中文金額 fallback 食咗入面個正數，
        // 欠款期初結餘靜靜雞變正資產；全形負號就回 nil 儲唔到。
        // Overnight round85 fuzz4：地區數字（٥٬٠٠٠٫٥٠）
        // 以前回 nil 儲唔到，同搜尋／CSV／Watch 一把尺。
        var trimmed = LedgerSearch.normalizingRegionalDigits(
            LedgerSearch
                .strippingInvisibleFormatCharacters(text)
                .folding(options: [.widthInsensitive], locale: nil))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        var negative = false
        var signSeen = false
        var parenSeen = false
        var currencySeen = false
        // 符號／貨幣／括號可以唔同次序出現（-HK$5、HK$-5、
        // (HK$5)、HK$(5)），逐層剝；每種只准一次，括號負數
        // 再加負號（(-5)／-(5)）係雙重否定，唔合法，唔好估。
        for _ in 0..<4 {
            trimmed = trimmed.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("(") && trimmed.hasSuffix(")")
                && trimmed.count >= 2 {
                // Overnight round42：括號已經係負數標記，前面
                // 有任何符號（+(5) 以前照收做負數、-(5) 就拒）
                // 都係雙重標記，唔好估用戶想要正定負。
                if parenSeen || signSeen { return nil }
                parenSeen = true
                negative = true
                trimmed = String(trimmed.dropFirst().dropLast())
                continue
            }
            if let first = trimmed.first, "-−–+".contains(first) {
                // 括號入面再加符號（(+5)／(-5)）同樣雙重標記。
                if signSeen || parenSeen { return nil }
                signSeen = true
                if first != "+" {
                    if negative { return nil }
                    negative = true
                }
                trimmed = String(trimmed.dropFirst())
                continue
            }
            var strippedCurrency = false
            if !currencySeen {
                for prefix in ["HK$", "hk$", "Hk$", "hK$", "$"]
                where trimmed.hasPrefix(prefix) {
                    currencySeen = true
                    strippedCurrency = true
                    trimmed = String(trimmed.dropFirst(prefix.count))
                    break
                }
            }
            if strippedCurrency { continue }
            break
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        // 銀行月結單尾負號（"5,000-"）以前回 nil；而家認做負數，
        // 但唔可以同前面嘅負號／括號疊加。
        if trimmed.hasSuffix("-") || trimmed.hasSuffix("−") {
            if negative || signSeen { return nil }
            negative = true
            trimmed = String(trimmed.dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 剩低括號（"(5)-"／"5)"）唔好跌落中文金額 fallback 猜。
        if trimmed.contains("(") || trimmed.contains(")") { return nil }
        if trimmed == "0" || trimmed == "0.0" || trimmed == "0.00" {
            return 0
        }
        guard let minor = SplitCalculator.parseAmountMinor(trimmed, currencyCode: "HKD") else {
            return nil
        }
        // Overnight round42：超過結餘封頂（maxConvertedMinor）
        // 以前照儲存，balances() 用嗰陣夾到封頂、編輯頁顯示
        // 封頂值，再儲存就靜靜雞截斷用戶入嘅數。入嗰陣就
        // 拒絕出錯誤訊息，等用戶改返合理金額。
        guard minor <= FeatureStore.maxConvertedMinor else {
            return nil
        }
        return negative ? -minor : minor
    }
}

// MARK: - 現金流預測（純邏輯）

/// 預測：過去 3 個月平均收入／支出（冇交易嘅月份當 0，照除 3）
/// 做底，今個月已確認金額加今個月仲未到期嘅定期全額做另一邊，
/// 取較大嗰邊推算月尾。recurringMonthlyMinor 仍然係每月等值
/// （年費攤分，顯示用）；預測本身用 remainingRecurring*Minor
/// 現金流口徑——Overnight round45 以前將每月等值成份加落已支，
/// 今個月扣咗嗰期雙重計算、年費唔到期嗰個月都攤入預測，
/// 定期收入又完全唔計，月尾結餘兩邊都偏。
/// 金額全部係顯示貨幣 minor units；只計指定帳本嘅已確認交易。
enum ForecastCalculator {
    struct Summary: Equatable {
        var averageIncomeMinor: Int
        var averageExpenseMinor: Int
        var recurringMonthlyMinor: Int
        /// 今個月仲未到期嘅定期支出全額（逐期計，唔攤分）。
        var remainingRecurringExpenseMinor: Int = 0
        /// 今個月仲未到期嘅定期收入全額（例如未出糧）。
        var remainingRecurringIncomeMinor: Int = 0
        var currentIncomeMinor: Int
        var currentExpenseMinor: Int
        var predictedExpenseMinor: Int
        var predictedBalanceMinor: Int
        /// v4.1.195：現時結餘（期初＋已確認到今日，同戶口頁
        /// 淨資產同一把尺：隱藏戶口唔入、未來已確認未計）。
        /// predictedBalance 以呢個做底加今個月剩餘現金流，
        /// 以前淨係預測收入減預測支出，結餘大嘅用戶月尾
        /// 預測同實際戶口差成個現結餘。
        var currentBalanceMinor: Int = 0
        /// 已到期／今個月內到期嘅待確認收入／支出（未入
        /// 現結餘，確認咗就會郁結餘，所以入預測）。
        var duePendingIncomeMinor: Int = 0
        var duePendingExpenseMinor: Int = 0
    }

    /// 樣本平均（截尾，同舊整數除法一致；Double 加總避飽和）。
    static func averageMinor(samples: [Int]) -> Int {
        averageMinor(doubleSamples: samples.map { Double($0) })
    }

    /// Round91 fuzz7：未飽和樣本平均——每月總額本身
    /// 飽和咗先入樣本嗰陣，三個月真額各 2×Int.max，
    /// 平均俾夾到 Int.max，預測同月尾結餘跟住錯
    /// （round58 修咗樣本加總，樣本本身漏咗）。
    static func averageMinor(doubleSamples: [Double]) -> Int {
        FeatureStore.saturatingInt(
            fromDouble: doubleAverageMinor(
                doubleSamples: doubleSamples))
    }

    static func doubleAverageMinor(
        doubleSamples: [Double]
    ) -> Double {
        guard !doubleSamples.isEmpty else { return 0 }
        // Round194 fuzz：一個 NaN 樣本（損壞 caller）以前
        // 毒晒成個平均回 0，其餘月份有數都預測變零；
        // 同 TrendCalculator round186 一把尺 NaN 樣本當 0，
        // 樣本數不變，±inf 照舊保留俾下面飽和處理。
        // Round198 fuzz：+inf 同 -inf 樣本並存以前加總
        // NaN、逐個除再加都 NaN，平均回 0，有限樣本
        // 救唔返（round194 修 NaN 樣本、±inf 相抵
        // 漏咗）。±inf 成對相抵（樣本數不變），淨低
        // 單邊 inf 照回 ±inf 飽和（round158/194
        // 期望不變）；夾 Int.max 量級再除會令單邊
        // inf 平均得返一半，唔用嗰把尺。
        let positiveInfCount = doubleSamples.filter {
            $0 == .infinity
        }.count
        let negativeInfCount = doubleSamples.filter {
            $0 == -.infinity
        }.count
        if positiveInfCount > negativeInfCount {
            return .infinity
        }
        if negativeInfCount > positiveInfCount {
            return -.infinity
        }
        let samples = doubleSamples.map {
            $0.isNaN || $0.isInfinite ? 0.0 : $0
        }
        let count = Double(samples.count)
        let sum = samples.reduce(0.0, +)
        // v4.1.157 area C：樣本加總溢出 inf（幾個月真額
        // 各接近 Double 上限）以前平均回 0，預測跟住
        // 變零；溢出嗰陣逐個先除再加，平均照計到。
        let mean = sum.isFinite
            ? sum / count
            : samples.reduce(0.0) { $0 + $1 / count }
        // Round158 fuzz：樣本係 +inf（損壞 caller）以前平均回 0、
        // 預測變零；inf 照留俾 saturatingInt 夾 Int.max，NaN
        // （+inf 同 -inf 相抵）先回 0。
        return mean.isNaN ? 0 : mean.rounded(.towardZero)
    }

    /// 預測嗰邊取較大：平均 vs 今月已計＋未到期定期，
    /// 全程未飽和 Double 先比（飽和 Int 比大小嗰陣
    /// 兩邊都 Int.max 就揀錯邊、結餘差額俾夾走）。
    static func doublePredictedMinor(
        average: Double, current: Double, remaining: Double
    ) -> Double {
        // Round158 fuzz：NaN 邊以前 max() 跟參數次序回 NaN，
        // 預測／結餘成個變 NaN 再飽和做 0；NaN 邊當冇數，
        // 另一邊照計，兩邊都 NaN 先回 0。
        // Round162 fuzz：兩邊真係 -inf（損壞 caller）以前
        // 俾哨兵值食咗回 0，預測變零唔係飽和 Int.min；
        // 分開記 NaN，兩邊都 NaN 先回 0。
        // Round194 fuzz：current／remaining 其中一邊 NaN
        // 以前成邊 currentTotal 變 NaN 俾當冇數，已知嗰邊
        // （例如未到期定期全額）都救唔返；NaN 組件當 0，
        // 另一組件照計，兩邊全 NaN 先至跟下面回 0。
        let currentTotal = (current.isNaN ? 0 : current)
            + (remaining.isNaN ? 0 : remaining)
        if average.isNaN && current.isNaN
            && remaining.isNaN { return 0 }
        let averageSide = average.isNaN
            ? -Double.infinity : average
        let currentSide = currentTotal.isNaN
            ? -Double.infinity : currentTotal
        // （currentTotal 得返 +inf 同 -inf 相抵先會 NaN，
        // 同 round162 兩邊 -inf 語意一致。）
        return max(averageSide, currentSide)
    }

    static func summary(transactions: [LedgerTransaction],
                        recurringRules: [RecurringRule],
                        ledgerName: String,
                        referenceDate: Date = Date()) -> Summary {
        // Round218 fuzz：referenceDate 非有限以前月份樣本
        // 經 startOfMonth round210 跌今月、remaining 嗰邊
        // components nil 回 0，預測兩邊錨唔同一個「今日」
        // 未到期定期靜靜消失；入口統一跌今日（同
        // BudgetCalculator round214 一把尺）。
        let referenceDate = referenceDate
            .timeIntervalSinceReferenceDate.isFinite
            ? referenceDate : Date()
        let ledgerTransactions = LedgerStats.inLedger(transactions, ledgerName: ledgerName)
        // v4.1.195：隱藏戶口交易唔入預測樣本／今月／待確認
        // （訂閱規則一早經 isHiddenAccountRule 排除，交易呢邊
        // 漏咗——隱藏卡嘅支出照推高預測，戶口頁淨資產又冇佢，
        // 兩邊對唔上）。空白戶口當現金（同 balances 一把尺），
        // 現金隱藏咗嗰陣空白戶口交易一樣排除。
        let visibleTransactions = ledgerTransactions.filter {
            !AccountBalanceCalculator.isHiddenAccount(
                AccountBalanceCalculator
                    .canonicalAccountName($0.accountName))
        }
        // v4.1.195：現結餘同戶口頁同一把尺——balances()
        // 期初＋已確認到今日、隱藏戶口唔入合計、未來已確認
        // 未計、重置周期照跟。傳入未篩隱藏嘅帳本交易，
        // balances() 自己排除隱藏戶口總額（轉去隱藏戶口
        // 來源照扣，同戶口頁一致）。
        let doubleCurrentBalance = AccountBalanceCalculator
            .balances(transactions: ledgerTransactions,
                      referenceDate: referenceDate)
            .reduce(0.0) { sum, balance in
                let value = balance.effectiveDoubleBalance
                guard !value.isNaN else { return sum }
                let clamped = value.isInfinite
                    ? (value > 0 ? Double(Int.max)
                                 : -Double(Int.max))
                    : value
                return sum + clamped
            }
        // Round91 fuzz7：樣本／今月／未到期定期全程
        // 未飽和 Double——以前每月總額先飽和 Int 再入
        // 樣本平均、預測兩邊飽和先比大小、結餘飽和先
        // 做差額，真額超過 Int.max 嗰陣平均／預測／
        // 結餘全部俾夾細（round78 統計／預算已修，
        // 預測漏咗）。顯示欄先 saturatingInt 夾返。
        var incomeSamples: [Double] = []
        var expenseSamples: [Double] = []
        for offset in [-3, -2, -1] {
            let month = LedgerFormat.month(byAdding: offset, to: referenceDate)
            let confirmed = LedgerStats.confirmed(visibleTransactions, in: month)
            incomeSamples.append(LedgerStats.doubleTotal(confirmed, direction: .income))
            expenseSamples.append(LedgerStats.doubleTotal(confirmed, direction: .expense))
        }
        let doubleAverageIncome = doubleAverageMinor(
            doubleSamples: incomeSamples)
        let doubleAverageExpense = doubleAverageMinor(
            doubleSamples: expenseSamples)
        let recurringTotal = SubscriptionDueDate.monthlyTotalMinor(rules: recurringRules)
        let doubleRemainingExpense = SubscriptionDueDate
            .remainingThisMonthDoubleMinor(
                rules: recurringRules, direction: .expense,
                referenceDate: referenceDate)
        let doubleRemainingIncome = SubscriptionDueDate
            .remainingThisMonthDoubleMinor(
                rules: recurringRules, direction: .income,
                referenceDate: referenceDate)
        let currentMonth = LedgerFormat.month(byAdding: 0, to: referenceDate)
        // P1: future-dated confirmed rows are not yet spent; remaining
        // recurring already accounts for upcoming charges, counting
        // both double-counts and lets a future row hijack forecast.
        let current = LedgerStats.confirmed(visibleTransactions, in: currentMonth)
            .filter { $0.createdAt <= referenceDate }
        let doubleCurrentExpense = LedgerStats.doubleTotal(
            current, direction: .expense)
        let doubleCurrentIncome = LedgerStats.doubleTotal(
            current, direction: .income)
        // v4.1.195：到期待確認入預測。定期產生器出咗嘅
        // 待確認（到期日已過）同今個月內到期嘅待確認，
        // 確認咗就會郁現結餘；以前成份唔計，月尾預測
        // 漏咗已經排隊等確認嗰啲錢。remaining 只數下次
        // 到期（>= 今日）嗰啲期，同已產生待確認唔重疊，
        // 唔會雙計。轉賬待確認淨額視乎目的地（空＝轉出
        // 外部、隱藏目的地唔入淨資產），唔估，唔入呢度。
        // 下個月先到期嘅待確認唔入今個月預測。
        let nextMonthStart = LedgerFormat.month(
            byAdding: 1, to: referenceDate)
        var doubleDuePendingIncome = 0.0
        var doubleDuePendingExpense = 0.0
        for transaction in visibleTransactions
        where transaction.status == .pending
            && !transaction.isTrashed
            && transaction.createdAt < nextMonthStart {
            let converted = Double(
                FeatureStore.convertedMinor(for: transaction))
            switch transaction.direction {
            case .income:
                doubleDuePendingIncome += converted
            case .expense:
                doubleDuePendingExpense += converted
            case .transfer:
                break
            }
        }
        let doublePredictedExpense = doublePredictedMinor(
            average: doubleAverageExpense,
            current: doubleCurrentExpense,
            remaining: doubleRemainingExpense
                + doubleDuePendingExpense)
        let doublePredictedIncome = doublePredictedMinor(
            average: doubleAverageIncome,
            current: doubleCurrentIncome,
            remaining: doubleRemainingIncome
                + doubleDuePendingIncome)
        // v4.1.195：月尾結餘＝現結餘＋今個月剩餘預測
        // 現金流（預測總額減已入帳嗰部份）。以前淨係
        // 預測收入減預測支出，係「今個月淨流」唔係結餘，
        // 用戶有十萬結餘都顯示月尾得返幾千。
        let doublePredictedBalance = doubleCurrentBalance
            + (doublePredictedIncome - doubleCurrentIncome)
            - (doublePredictedExpense - doubleCurrentExpense)
        return Summary(
            averageIncomeMinor: FeatureStore.saturatingInt(
                fromDouble: doubleAverageIncome),
            averageExpenseMinor: FeatureStore.saturatingInt(
                fromDouble: doubleAverageExpense),
            recurringMonthlyMinor: recurringTotal,
            remainingRecurringExpenseMinor: FeatureStore
                .saturatingInt(fromDouble: doubleRemainingExpense),
            remainingRecurringIncomeMinor: FeatureStore
                .saturatingInt(fromDouble: doubleRemainingIncome),
            currentIncomeMinor: FeatureStore.saturatingInt(
                fromDouble: doubleCurrentIncome),
            currentExpenseMinor: FeatureStore.saturatingInt(
                fromDouble: doubleCurrentExpense),
            predictedExpenseMinor: FeatureStore.saturatingInt(
                fromDouble: doublePredictedExpense),
            predictedBalanceMinor: FeatureStore.saturatingInt(
                fromDouble: doublePredictedBalance),
            currentBalanceMinor: FeatureStore.saturatingInt(
                fromDouble: doubleCurrentBalance),
            duePendingIncomeMinor: FeatureStore.saturatingInt(
                fromDouble: doubleDuePendingIncome),
            duePendingExpenseMinor: FeatureStore.saturatingInt(
                fromDouble: doubleDuePendingExpense)
        )
    }
}

// MARK: - v4.1.5 語言：全 app 繁體中文 + English；所有用戶可見字串經 AppLanguage.text 切換

enum AppLanguage {
    /// "system" / "跟隨系統" / 空字串 = 跟系統語言（英文系統用英文，其餘用中文）。
    static func isEnglish(code: String) -> Bool {
        // Overnight round47：@AppStorage 原始值直入呢度，變體
        // （"EN"／" zh-Hant "）以前認唔到跌去系統語言——英文
        // 系統揀繁中都出英文。正規化先判；system／怪值跟系統。
        switch SettingsValuePolicy.canonicalLanguage(code) {
        case "en": return true
        case "zh-Hant": return false
        default:
            return Locale.current.language.languageCode?.identifier == "en"
        }
    }

    static var isEnglish: Bool {
        isEnglish(code: FeatureStore.appLanguage)
    }

    static func text(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }

    static func text(_ zh: String, _ en: String, code: String) -> String {
        isEnglish(code: code) ? en : zh
    }
}

/// Round21：用戶睇到嘅錯誤訊息統一出口。以前多處直接拼
/// 系統錯誤原文——系統語言同 app 語言唔一致嗰陣
/// 會出睇唔明嘅原文，仲可能帶技術細節／路徑，而且淨係講
/// 「失敗」唔講有冇入帳、下一步做乜。而家每種失敗都講明：
/// 發生咩事、咩冇做到（冇入帳／冇匯入）、下一步點做，
/// 並跟 app 語言。用戶自己取消（揀檔撳取消、Face ID 取消）
/// 唔係錯誤，唔出訊息。
enum UserFacingError {
    enum Kind {
        case save
        case importFile
        case importSave
        case importRead
        case restoreSave
        case restoreRead
        case backupCreate
        case reset
        case recognition
        case recording
        case fileRead
    }

    static func message(_ kind: Kind, code: String? = nil) -> String {
        let pair: (zh: String, en: String)
        switch kind {
        case .save:
            pair = ("儲存唔到，今次改動未入帳。請檢查手機儲存空間，再試一次。",
                    "Couldn't save — this change was not recorded. Check your phone's storage and try again.")
        case .importFile:
            pair = ("匯入唔到，冇加入任何數據。請確認檔案完整、可以開啟，再揀過一次。",
                    "Couldn't import — nothing was added. Make sure the file is complete and can be opened, then choose it again.")
        case .importSave:
            pair = ("匯入儲存唔到，交易冇加入。請檢查手機儲存空間，再匯入一次；重複交易會自動略過。",
                    "The import couldn't be saved — no transactions were added. Check your phone's storage and import again; duplicates are skipped automatically.")
        case .importRead:
            // Overnight round18：讀唔到現有帳目就停低匯入，
            // 唔好當冇交易照入令成份檔重複入帳。
            pair = ("讀唔到現有帳目，冇匯入任何數據（怕重複入帳）。請重新開 app，再匯入一次。",
                    "Couldn't read your current ledger, so nothing was imported (to avoid duplicate transactions). Reopen the app and import again.")
        case .restoreSave:
            // Round6：交易先 save 成功先套用設定，失敗嗰陣設定未改變。
            pair = ("還原儲存唔到：交易冇入帳，設定亦未改變。請檢查手機儲存空間，再還原一次；重複交易會自動略過。",
                    "The restore couldn't be saved: no transactions were added and settings were not changed. Check your phone's storage and restore again; duplicates are skipped automatically.")
        case .restoreRead:
            pair = ("讀唔到現有帳目，冇還原任何數據（怕重複入帳）。請重新開 app，再還原一次。",
                    "Couldn't read your current ledger, so nothing was restored (to avoid duplicate transactions). Reopen the app and restore again.")
        case .backupCreate:
            pair = ("產生唔到備份檔，冇分享任何檔案。請檢查手機儲存空間，再試一次。",
                    "Couldn't create the backup file — nothing was shared. Check your phone's storage and try again.")
        case .reset:
            pair = ("重置未完成，資料可能只清走咗一部份。請重新開 app 檢查清楚，先再試一次。",
                    "The reset didn't finish — data may only be partly cleared. Reopen the app and check before trying again.")
        case .recognition:
            pair = ("辨識唔到呢張相，冇入帳。請揀一張清楚啲嘅相，或者手填下面欄位。",
                    "Couldn't recognise that photo — nothing was recorded. Choose a clearer photo, or fill in the fields below.")
        case .recording:
            pair = ("開唔到錄音，冇錄到任何內容。請檢查咪高峰／語音辨識權限，或者喺下面手動輸入。",
                    "Couldn't start recording — nothing was recorded. Check microphone / speech-recognition permission, or type it in below.")
        case .fileRead:
            pair = ("讀唔到呢個檔案，冇匯入任何數據。請確認檔案完整，再揀過一次。",
                    "Couldn't read that file — nothing was imported. Make sure the file is complete, then choose it again.")
        }
        if let code {
            return AppLanguage.text(pair.zh, pair.en, code: code)
        }
        return AppLanguage.text(pair.zh, pair.en)
    }

    /// 取消回 nil（唔出訊息）；其他錯誤回上面嘅可行動訊息，
    /// 永遠唔拼系統原文。
    static func message(for error: Error, kind: Kind, code: String? = nil) -> String? {
        isCancellation(error) ? nil : message(kind, code: code)
    }

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        // 揀檔器取消：NSCocoaErrorDomain / NSUserCancelledError (3072)。
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
    }

    /// Face ID／密碼驗證俾用戶自己取消（LAError userCancel -2、
    /// systemCancel -4、appCancel -9）唔係「驗證失敗」，
    /// 唔好出紅字嚇人；真失敗（-1 等）先出。
    static func isAuthCancellation(code: Int) -> Bool {
        code == -2 || code == -4 || code == -9
    }

    /// PIN 剩餘機會：英文單數唔好寫「1 attempts」。
    static func pinAttemptsMessage(left: Int, code: String) -> String {
        AppLanguage.text(
            "密碼唔啱，仲有 \(left) 次機會。",
            left == 1 ? "Wrong PIN. 1 attempt left." : "Wrong PIN. \(left) attempts left.",
            code: code)
    }
}

/// Preset values are stored in Chinese for compatibility; translate only for display.
enum DisplayNames {
    static func localized(_ value: String) -> String {
        // Overnight round17：還原／匯入嘅 padded 名（" 信用卡 "）
        // 以前對唔到英文 map，通知／banner 出返中文 padded 名；
        // 顯示前 trim，未知自訂名都唔好帶住頭尾空白。
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AppLanguage.isEnglish else { return trimmed }
        return english(trimmed)
    }

    /// Round25：唔理介面語言都俾英文名——搜尋要中英兩邊都搵到
    /// （英文介面打「餐飲」、中文介面打 "Dining" 都應該中）。
    static func english(_ value: String) -> String {
        if let hit = Self.englishMap[value] { return hit }
        // Overnight round26：簡體／padded 寫法（「现金」／「 現金 」）
        // 以前對唔到 map，英文介面出返簡體名、搜尋英文名亦中唔到。
        let key = LedgerSearch.normalized(
            value.trimmingCharacters(in: .whitespacesAndNewlines))
        return englishByNormalizedChinese[key] ?? value
    }

    private static let englishByNormalizedChinese: [String: String] = {
        var result: [String: String] = [:]
        for (zh, en) in englishMap {
            let key = LedgerSearch.normalized(zh)
            if result[key] == nil { result[key] = en }
        }
        return result
    }()

    /// ContinuousRound8：反向中英對照。戶口／分類存咗英文寫法
    /// （匯入嘅 "Octopus"／"Dining"）嗰陣，以前搜尋欄位得英文，
    /// 打「八達通」／「餐飲」搵唔到；存中文嗰陣就兩邊都中，
    /// 行為唔對稱。大小寫／全形唔敏感咁對返中文名。
    static func chinese(_ value: String) -> String {
        let key = LedgerSearch.normalized(
            value.trimmingCharacters(in: .whitespacesAndNewlines))
        return chineseByFoldedEnglish[key] ?? value
    }

    /// 反向對照表只起一次：搜尋逐筆交易 call chinese()，
    /// 唔可以每次掃成個 map 再逐個 folding。
    private static let chineseByFoldedEnglish: [String: String] = {
        var result: [String: String] = [:]
        for (zh, en) in englishMap {
            let key = en.folding(
                options: [.caseInsensitive, .diacriticInsensitive,
                          .widthInsensitive], locale: nil)
            if result[key] == nil { result[key] = zh }
        }
        return result
    }()

    private static let englishMap: [String: String] = [
            "現金":"Cash","八達通":"Octopus","信用卡":"Credit Card","銀行":"Bank","儲蓄戶口":"Savings Account","恒生信用卡":"Hang Seng Credit Card",
            "日常":"Daily","工作":"Work","朋友":"Friends","健康":"Health","固定支出":"Fixed Expenses","旅行":"Travel","貓咪":"Cats","出差":"Business Trip","公司":"Company",
            "個人":"Personal","學生":"Student","雙人":"Duo","基本":"Basic","標準":"Standard","高級":"Premium","個人／家庭共享":"Individual / Family Sharing","個人（年費平均）":"Individual (yearly avg.)","家庭（年費平均）":"Family (yearly avg.)","升級":"Upgrade","每月賬單":"Monthly bill","每兩個月賬單":"Bimonthly bill","每兩個月":"Every 2 months","全月通":"Monthly Pass","40日40程":"40 Days / 40 Trips","30日月票":"30-Day Pass","月票":"Monthly Pass","約":"approx.","中電":"CLP","港燈":"HK Electric","煤氣公司":"Towngas","水務署":"Water Supplies Dept","HKT 網上行":"HKT Netvigator","港鐵全月通":"MTR Monthly Pass","港鐵都會票":"MTR City Saver","九巴月票":"KMB Monthly Pass","香港電車月票":"Tram Monthly Pass","天星小輪月票":"Star Ferry Monthly Pass","健身":"Fitness","電訊":"Telecom","起":"from","家庭":"Family","未知商戶":"Unknown Merchant","餐飲":"Dining","交通":"Transport","超市":"Supermarket","便利店":"Convenience","購物":"Shopping","娛樂":"Entertainment","醫療":"Medical","家居水電":"Home & Utilities","教育":"Education","雜費":"Miscellaneous","服飾":"Clothing","訂閱":"Subscriptions","社交":"Social","美容":"Beauty","薪金":"Salary","其他":"Other"
    ]
}

// MARK: - 本機通知

/// v4.1.126：前景通知 delegate。冇 delegate 嗰陣，app 開住
/// （前景）收到本機通知 iOS 唔會彈 banner，用家會以為冇通知。
/// 設定喺 AutoLedgerHKApp.init，成個 app 共用一個。
final class ForegroundNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotificationDelegate()
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Round55 fuzz3：以前無條件 banner＋sound——用戶喺
        // app 關咗通知總開關之後，之前排咗嘅卡提醒到時喺
        // 前景照彈照響；provisional（靜默授權）亦俾 banner
        // ＋sound 繞過靜默約定。而家總開關關閉／provisional
        // 只入通知中心列表，唔彈唔響。
        let settings = await center.notificationSettings()
        // Round71 fuzz4：分開關都要跟（見
        // foregroundPresentationOptions(identifier:)）——
        // 關咗擷取通知／預算提醒之後，之前排咗嘅嗰類通知
        // 喺前景照彈照響，用家以為開關冇用。
        return NotificationHelper.foregroundPresentationOptions(
            notificationsEnabled: FeatureStore.notificationsEnabled,
            captureEnabled: FeatureStore.captureNotificationsEnabled,
            budgetAlertsAllowed: FeatureVisibilityPolicy
                .budgetAlertsAllowed(
                    budgetEnabled: FeatureStore.featureBudgetEnabled,
                    overBudgetAlertsEnabled:
                        FeatureStore.overBudgetAlertsEnabled),
            identifier: notification.request.identifier,
            status: settings.authorizationStatus)
    }

    /// Round31：撳通知要去對應頁（待確認通知開待確認列表、
    /// 預算去統計、卡提醒去戶口）。以前冇 didReceive，撳完
    /// 淨係開 app 停喺上次嗰頁。目的地經白名單驗證先寫入
    /// pendingDeepLinkDestination，ContentView 解鎖後消費
    /// （鎖定緊保留，唔會喺鎖定畫面之上跳頁）。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier
                == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        guard let destination = DeepLinkPolicy.notificationDestination(
            identifier: request.identifier,
            userInfoDestination: request.content
                .userInfo["meowneysDestination"] as? String)
        else { return }
        // Round55 fuzz3：時間戳寫先、目的地寫後。以前次序
        // 相反，ContentView 嘅 @AppStorage onChange 若喺兩次
        // 寫入之間觸發，會讀到舊時間戳（0／過期）將啱啱撳嘅
        // 通知目的地當過期清走，撳完冇反應。
        UserDefaults.standard.set(Date().timeIntervalSince1970,
                                  forKey: "pendingDeepLinkAt")
        UserDefaults.standard.set(destination,
                                  forKey: "pendingDeepLinkDestination")
    }
}

enum NotificationHelper {
    /// Round6：系統授權被拒之後，requestAuthorization 唔會再彈窗，
    /// UI 要改為帶用戶去 iOS 設定，唔可以撳完冇反應扮已開啟。
    enum AuthorizationAction: Equatable {
        case none
        case request
        case openSettings
    }

    static func authorizationAction(status: UNAuthorizationStatus) -> AuthorizationAction {
        switch status {
        case .notDetermined:
            return .request
        case .denied:
            return .openSettings
        case .authorized, .provisional, .ephemeral:
            return .none
        @unknown default:
            return .none
        }
    }

    /// 最近一次已知系統授權係咪被拒（request／refresh／擷取時更新）。
    /// 預算／異常去重 marker 唔可以喺明知彈唔到嗰陣消耗咗：
    /// 用戶之後去 iOS 設定開返通知，同一月／同一筆要仲提醒到。
    /// 預設 false（未查過就照舊行為，唔擋通知）。
    /// Round43 fuzz：改做 UserDefaults 持久化。以前係 process
    /// 內 static，背景 App Intent 擷取係全新 process、static
    /// 歸零做 false——就算前景一早知授權被拒／未決定，背景
    /// checkBudgetAndAnomaly 照樣消耗預算／異常去重 marker，
    /// 開返授權都唔再提醒（round31 殘餘 4）。持久化之後
    /// 背景 process 讀得返上次已知狀態；授權批咗嗰陣
    /// request／refresh 會寫返 false。UserDefaults 讀寫
    /// thread-safe，背景 queue 寫、主線程讀都得。
    static var lastKnownAuthorizationDenied: Bool {
        get {
            UserDefaults.standard.bool(
                forKey: "notificationAuthorizationDeniedKnown")
        }
        set {
            UserDefaults.standard.set(
                newValue, forKey: "notificationAuthorizationDeniedKnown")
        }
    }

    /// Overnight round17：最近一次已知系統授權係咪「而家彈唔到」
    /// （被拒、未決定或者未知狀態）。未決定嗰陣即時通知同
    /// catch-up 補排一樣送唔到，唔可以消耗去重 marker——
    /// 以前只擋 denied，用戶未答授權框／未被問過嗰陣彈嘅
    /// 預算／異常／卡補排會靜靜消失，開返授權都唔再提醒。
    /// 預設 false（未查過就照舊行為，唔擋通知）。
    /// Round43：同上持久化，背景 process 唔好歸零。
    static var lastKnownAuthorizationUnavailable: Bool {
        get {
            UserDefaults.standard.bool(
                forKey: "notificationAuthorizationUnavailableKnown")
        }
        set {
            UserDefaults.standard.set(
                newValue,
                forKey: "notificationAuthorizationUnavailableKnown")
        }
    }

    /// 只可以喺用家睇得到嘅場合呼叫（開 app／引導頁關閉／設定頁開掣）；
    /// App Intent 背景擷取唔可以呼叫呢度彈授權框（見 notifyCapture）。
    static func requestAuthorization(completion: ((Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            lastKnownAuthorizationDenied = !granted
            lastKnownAuthorizationUnavailable = !granted
            if let completion {
                DispatchQueue.main.async { completion(granted) }
            }
            if granted {
                // Overnight round17：授權啱啱批咗即刻重排卡提醒。
                // 設定頁開掣嗰陣 refresh 同授權框同時出發，refresh
                // 見到未決定會跳過 catch-up（唔消耗 marker）；冇呢步
                // 要等下次開 app 先補排到，用戶以為開咗都冇提醒。
                DispatchQueue.main.async { refreshCardReminders() }
            }
        }
    }

    /// 而家排即時／補排通知送唔送到：只有系統已授權
    /// （包括 provisional／ephemeral）先送到。未決定／被拒／
    /// 未知狀態一律送唔到，唔可以消耗去重 marker。
    /// 未來日期嘅 calendar 提醒唔受影響（開返授權就送達）。
    static func canDeliverImmediately(status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined, .denied:
            return false
        @unknown default:
            return false
        }
    }

    /// 擷取通知可唔可以排：同 canDeliverImmediately 一樣，
    /// 未決定／被拒唔排、唔彈授權框——授權只喺開 app、
    /// 引導頁或者設定頁開掣嗰陣要求。
    static func canScheduleCaptureNotification(status: UNAuthorizationStatus) -> Bool {
        canDeliverImmediately(status: status)
    }

    /// Round55 fuzz3：前景收到通知點呈現（純邏輯，可測）。
    /// 總開關關閉或者 provisional 靜默授權：只入列表，
    /// 唔彈 banner、唔響；其餘已授權狀態照舊彈＋響。
    static func foregroundPresentationOptions(
        notificationsEnabled: Bool,
        status: UNAuthorizationStatus
    ) -> UNNotificationPresentationOptions {
        foregroundPresentationOptions(
            notificationsEnabled: notificationsEnabled,
            captureEnabled: true, budgetAlertsAllowed: true,
            identifier: "", status: status)
    }

    /// Round71 fuzz4：前景呈現跟埋分開關。以前淨睇總開關
    /// ＋provisional——用戶關咗「擷取時通知」或者預算提醒
    /// （功能／超支開關）之後，之前已經排咗／送達緊嘅嗰類
    /// 通知喺前景照彈 banner 照響。嗰類只入列表；異常／
    /// 卡提醒冇分開關，照舊跟總開關。denied／notDetermined
    /// 本來就唔會呈現，純邏輯一樣只入列表唔扮彈到。
    static func foregroundPresentationOptions(
        notificationsEnabled: Bool,
        captureEnabled: Bool,
        budgetAlertsAllowed: Bool,
        identifier: String,
        status: UNAuthorizationStatus
    ) -> UNNotificationPresentationOptions {
        guard notificationsEnabled,
              canDeliverImmediately(status: status),
              status != .provisional else {
            return [.list]
        }
        let normalized = DeepLinkPolicy.normalizedToken(identifier)
        if !captureEnabled,
           normalized.hasPrefix("capture-")
            || normalized.hasPrefix("record-success-") {
            return [.list]
        }
        if !budgetAlertsAllowed,
           normalized.hasPrefix("budgetalerted-") {
            return [.list]
        }
        return [.banner, .list, .sound]
    }

    static func isAuthorizationDenied() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let denied = settings.authorizationStatus == .denied
        lastKnownAuthorizationDenied = denied
        lastKnownAuthorizationUnavailable = !canDeliverImmediately(
            status: settings.authorizationStatus)
        return denied
    }

    static func openSystemSettings() {
        #if canImport(UIKit)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
        #endif
    }

    /// 內文可能含金額嘅已送達通知（擷取／異常／預算／記錄成功）。
    /// 用戶開「隱藏結餘」嗰陣要清走，唔係鎖屏通知中心仲留住舊金額；
    /// 卡提醒內文冇金額，唔清。
    static func isAmountBearingIdentifier(_ identifier: String) -> Bool {
        // Round55 fuzz3：identifier 變體（大小寫／padded／
        // 全形）以前對唔上前綴，開「隱藏結餘」嗰陣清唔走
        // 已送達嘅金額通知，鎖屏仲留住舊金額。
        let normalized = DeepLinkPolicy.normalizedToken(identifier)
        return normalized.hasPrefix("capture-")
            || normalized.hasPrefix("anomaly-")
            || normalized.hasPrefix("budgetalerted-")
            || normalized.hasPrefix("record-success-")
    }

    static func clearDeliveredAmountNotifications() {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let stale = delivered.map { $0.request.identifier }
                .filter { isAmountBearingIdentifier($0) }
            if !stale.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: stale)
            }
        }
    }

    /// 通知入面嘅商戶名：trim 頭尾空白，空白商戶（捷徑／還原
    /// 寫入）用「未知商戶」頂上，唔好出「支出 HK$68.00・」。
    /// Round55 fuzz3：通知顯示名清洗。淨不可見字元嘅商戶／
    /// 卡名以前 trim 完唔空，通知出「支出 HK$68.00・」後面
    /// 睇唔到名；商戶名夾換行／雙向控制字元仲可以喺通知
    /// 內文偽造多一行（例如假金額行）。而家：剝雙向控制、
    /// 換行等空白摺做一個空格，實質空白回 nil 俾 caller
    /// 用 fallback 名。ZWJ／變體選擇符保留（emoji 商戶名
    /// 唔拆散）。
    static func sanitizedDisplayName(_ raw: String) -> String? {
        let withoutBidi = String(String.UnicodeScalarView(
            raw.unicodeScalars.filter { scalar in
                !(0x202A...0x202E).contains(scalar.value)
                    && !(0x2066...0x2069).contains(scalar.value)
                    && scalar.value != 0x200E
                    && scalar.value != 0x200F
                    // Round191：通知顯示名阿拉伯字母標記
                    // （U+061C，同 200E／200F 一樣係
                    // 雙向控制字元）以前唔剝——淨 ALM 嘅
                    // 商戶 trim 完唔空，通知出「支出
                    // HK$68.00・」後面睇唔到名，夾喺名
                    // 入面仲可以重排通知內文偽造金額行。
                    && scalar.value != 0x061C
                    // Round195：通知顯示名廢棄格式字元
                    // （U+206A–206F，AI 消毒一早剝）以前
                    // 唔剝——淨呢啲字元嘅商戶實質空白檢查
                    // 亦唔包，通知出睇唔到名，夾喺名入面
                    // 仲可以影響雙向排版偽造金額行。剝走
                    // 206A–206F，淨廢棄字元行 fallback 名；
                    // 正常商戶名不變。
                    && !(0x206A...0x206F).contains(scalar.value)
                    // Round199：通知顯示名 combining
                    // grapheme joiner（U+034F，AI 消毒
                    // 一早剝）以前唔剝——淨 CGJ 嘅商戶
                    // 實質空白檢查亦唔包，通知出「支出
                    // HK$68.00・」後面睇唔到名。剝走
                    // 034F，淨 CGJ 行 fallback 名；
                    // 正常商戶名不變。
                    && scalar.value != 0x034F
                    // Round203：通知顯示名蒙古文元音分隔
                    // 符（U+180E，AI 消毒一早剝）以前唔
                    // 剝——淨 U+180E 嘅商戶實質空白檢查
                    // 亦唔包，通知出「支出 HK$68.00・」
                    // 後面睇唔到名。剝走 180E，淨呢個字
                    // 元行 fallback 名；正常商戶名不變。
                    && scalar.value != 0x180E
                    // Round207：通知顯示名蒙古文自由變體
                    // 選擇符（U+180B–180D／180F，AI 消毒
                    // 一早剝）以前唔剝——淨 FVS 嘅商戶
                    // 實質空白檢查亦唔包，通知出「支出
                    // HK$68.00・」後面睇唔到名。剝走
                    // 180B–180D／180F，淨 FVS 行 fallback
                    // 名；正常商戶名不變。
                    && !(0x180B...0x180D)
                        .contains(scalar.value)
                    && scalar.value != 0x180F
                    // Round211：通知顯示名 word joiner／
                    // 不可見運算符（U+2060–2064，AI 消毒
                    // 一早剝、實質空白檢查亦包）以前夾喺
                    // 名入面唔剝——collapsed 原樣帶住，
                    // 可以黏住通知內文影響斷行／排版。
                    // 剝走 2060–2064，淨呢啲字元照舊
                    // fallback，正常商戶名不變。
                    && !(0x2060...0x2064)
                        .contains(scalar.value)
                    // Round215：通知顯示名零寬空格／
                    // BOM／soft hyphen（U+200B／FEFF／
                    // 00AD，實質空白檢查一早包、AI 消毒
                    // 一早剝）以前夾喺名入面唔剝——
                    // collapsed 原樣帶住，soft hyphen
                    // 斷行嗰陣仲會出個假連字號。剝走
                    // 三者，淨呢啲字元照舊 fallback；
                    // ZWJ／ZWNJ 保留（emoji／阿拉伯文
                    // 商戶名唔拆散，Round55 設計）。
                    && scalar.value != 0x200B
                    && scalar.value != 0xFEFF
                    && scalar.value != 0x00AD
                    // Round219：通知顯示名 Hangul filler
                    // ／braille blank／Khmer inherent
                    // （U+115F／1160／3164／FFA0／2800／
                    // 17B4／17B5，AI 消毒一早剝）以前唔
                    // 剝，實質空白檢查亦唔包——淨 filler
                    // 嘅商戶通知出「支出 HK$68.00・」後面
                    // 睇唔到名，夾喺名入面原樣帶住。剝走
                    // 七者，淨 filler 行 fallback；正常
                    // 商戶名不變，ZWJ 照舊保留。
                    && scalar.value != 0x115F
                    && scalar.value != 0x1160
                    && scalar.value != 0x3164
                    && scalar.value != 0xFFA0
                    && scalar.value != 0x2800
                    && scalar.value != 0x17B4
                    && scalar.value != 0x17B5
                    // Round223：通知顯示名 interlinear
                    // annotation／object replacement
                    // （U+FFF9–FFFC，AI 消毒一早剝 FFFC）
                    // 以前唔剝，實質空白檢查亦唔包——淨
                    // annotation 嘅商戶通知出睇唔到名，夾
                    // 喺名入面原樣帶住。剝走四者，淨呢啲
                    // 字元行 fallback；ZWJ 照舊保留。
                    && !(0xFFF9...0xFFFC)
                        .contains(scalar.value)
                    // Round251：通知顯示名 specials／
                    // keycap／format controls／C1
                    // （身份表同 CSV 守衛一早剝）以前
                    // 夾喺名入面原樣帶住、淨呢啲字元
                    // 實質空白檢查靠身份表先 fallback。
                    && !(0xFFF0...0xFFF8)
                        .contains(scalar.value)
                    && scalar.value != 0x20E3
                    && !(0x1BCA0...0x1BCA3)
                        .contains(scalar.value)
                    && !(0x1D173...0x1D17A)
                        .contains(scalar.value)
                    && !(0x13430...0x1343F)
                        .contains(scalar.value)
                    && !(0x80...0x9F)
                        .contains(scalar.value)
                    // Round255：noncharacters 同身份表對齊，
                    // 夾喺名入面原樣帶住、淨呢啲字元靠
                    // 身份表先 fallback。
                    && !(0xFDD0...0xFDEF)
                        .contains(scalar.value)
                    && (scalar.value & 0xFFFE) != 0xFFFE
                    // Round259：其餘 Cf 格式字元同身份表對齊
                    && !(0x0600...0x0605).contains(scalar.value)
                    && scalar.value != 0x06DD
                    && scalar.value != 0x070F
                    && !(0x0890...0x0891).contains(scalar.value)
                    && scalar.value != 0x08E2
                    && scalar.value != 0x110BD
                    && scalar.value != 0x110CD
            }))
        let collapsed = withoutBidi
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let substantive = LedgerSearch
            .strippingInvisibleFormatCharacters(collapsed)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return substantive.isEmpty ? nil : collapsed
    }

    static func displayMerchant(_ merchant: String) -> String {
        sanitizedDisplayName(merchant)
            ?? AppLanguage.text("未知商戶", "Unknown merchant")
    }

    /// 卡名顯示（通知／banner／設定行共用）：跟語言、trim，
    /// 空白卡名用「信用卡／Credit card」頂上。
    static func displayCardName(_ cardName: String) -> String {
        let localized = DisplayNames.localized(cardName)
        return sanitizedDisplayName(localized)
            ?? AppLanguage.text("信用卡", "Credit card")
    }

    /// 卡提醒內文（純文字，可測）：英文單數唔寫「1 day(s)」。
    /// Overnight round17：卡名 trim，空白卡名（還原／舊數據）
    /// 用「信用卡／Credit card」頂上，唔好出「 仲有 1 日…」。
    static func cardReminderBody(cardName: String, isStatement: Bool, daysBeforeDue: Int) -> String {
        // Round55 fuzz3：同 displayCardName 同一把尺（淨
        // 不可見／夾換行嘅卡名唔好原樣入通知內文）。
        let name = sanitizedDisplayName(cardName)
            ?? AppLanguage.text("信用卡", "Credit card")
        if isStatement {
            return name + AppLanguage.text(" 今日截數，留意今期結欠。", " statement closes today — check this month's balance.")
        }
        if daysBeforeDue <= 0 {
            return name + AppLanguage.text(" 今日還款到期，記得還款。", " payment is due today. Don't forget to pay.")
        }
        if daysBeforeDue == 1 {
            return name + AppLanguage.text(" 仲有 1 日還款到期，記得還款。", " payment is due in 1 day. Don't forget to pay.")
        }
        return name + AppLanguage.text(" 仲有 \(daysBeforeDue) 日還款到期，記得還款。", " payment is due in \(daysBeforeDue) days. Don't forget to pay.")
    }

    /// Round31：通知分組（通知中心摺埋同類，唔好擷取／預算／
    /// 卡提醒溝埋一堆）＋撳入目的地解析（純邏輯，可測）。
    static func threadIdentifier(for identifier: String) -> String {
        // Round55 fuzz3：identifier 變體同目的地／清理同一把尺。
        let normalized = DeepLinkPolicy.normalizedToken(identifier)
        if normalized.hasPrefix("capture-")
            || normalized.hasPrefix("record-success-") {
            return "meowneys-capture"
        }
        if normalized.hasPrefix("budgetalerted-") {
            return "meowneys-budget"
        }
        if normalized.hasPrefix("anomaly-") { return "meowneys-anomaly" }
        if isCardReminderIdentifier(identifier) { return "meowneys-card" }
        return "meowneys-general"
    }

    /// caller 指定目的地優先；指定咗但唔喺白名單（例如失敗
    /// toast 傳 "none"）就唔跳頁，唔好跌返去 identifier 推斷。
    static func resolvedDestination(
        identifier: String, destination: String?
    ) -> String? {
        if let destination {
            // Round55 fuzz3：caller 傳 " Pending "／全形寫法
            // 以前跌做唔跳頁，同 notificationDestination 嘅
            // 正規化唔一致；" none " 變體照舊唔跳。
            let normalized = DeepLinkPolicy.normalizedToken(destination)
            return DeepLinkPolicy.allowedHosts.contains(normalized)
                ? normalized : nil
        }
        return DeepLinkPolicy.notificationDestination(
            identifier: identifier, userInfoDestination: nil)
    }

    static func notify(title: String, body: String, identifier: String,
                       destination: String? = nil) {
        // Round9：總開關喺呢度兜底，唔靠每個 caller 記得 check。
        guard FeatureStore.notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = threadIdentifier(for: identifier)
        if let resolved = resolvedDestination(
            identifier: identifier, destination: destination) {
            content.userInfo = ["meowneysDestination": resolved]
        }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// Round7：擷取通知文字。以前標題一律「待確認／請確認」，
    /// 自動確認入帳咗都照講請確認，同內文「已入帳」自相矛盾。
    static func captureNotificationText(transaction: LedgerTransaction) -> (title: String, body: String) {
        // Round8：通知會喺鎖屏顯示，隱藏結餘開咗就遮金額（同預算通知一致）。
        // 港幣寫 HK$（例：已記錄待確認／支出 HK$68.00・麥當勞），
        // 其他貨幣保留代碼；通知嘅 app 名同 icon 由 iOS 自動帶上。
        let formatted = LedgerTransaction.format(
            amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        let amountText = FeatureStore.hideBalances
            ? "****"
            : (formatted.hasPrefix("HKD ")
                ? "HK$" + String(formatted.dropFirst("HKD ".count))
                : formatted)
        // P1: lock-screen notification — hideBalances masks merchant too.
        let detail = transaction.direction.localizedLabel + " " + amountText + "・"
            + (FeatureStore.hideBalances ? "****" : displayMerchant(transaction.merchant))
        if transaction.status == .confirmed {
            let title = transaction.direction == .transfer
                ? AppLanguage.text("轉賬已入帳", "Transfer recorded")
                : AppLanguage.text("已自動確認入帳", "Auto-confirmed and recorded")
            return (title, AppLanguage.text("已入帳 ", "Recorded ") + detail)
        }
        let title = transaction.direction == .transfer
            ? AppLanguage.text("轉賬，請確認", "Transfer — please confirm")
            : AppLanguage.text("已記錄待確認", "Recorded — pending confirmation")
        return (title, detail)
    }

    /// 交易寫入待確認隊列（或自動確認入帳）後即時排本機通知
    /// （trigger = nil，iOS 自動帶 Meowneys 名同 icon；唔係 push，
    /// 唔經任何伺服器）。呼叫點包括 RecordTransactionIntent 背景擷取，
    /// 所以呢度永遠唔 requestAuthorization：系統未授權
    /// （未決定／被拒）就靜靜唔排，唔喺背景彈授權框。
    /// 授權要求只喺開 app、引導頁關閉、設定頁開通知掣嗰陣做。
    static func notifyCapture(transaction: LedgerTransaction) {
        // v4.1.7：啟用通知（總開關）／擷取時通知（預設開）關咗就唔彈。
        guard FeatureStore.notificationsEnabled && FeatureStore.captureNotificationsEnabled else { return }
        let (title, body) = captureNotificationText(transaction: transaction)
        let request = makeCaptureRequest(transaction: transaction, title: title, body: body)
        // v4.1.126 修復：唔好先 async getNotificationSettings 先 add。
        // App Intent perform() 一 return，系統可以即刻 suspend／kill
        // 背景 process，callback 未行到通知就冇咗（真機擷取唔彈）。
        // 直接 add：未授權嗰陣 iOS 會靜靜拒絕，唔會彈授權框；
        // 已授權就即刻入系統通知中心，process 死都照彈。
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// Round24：擷取通知 identifier 要分得開同 fingerprint 嘅
    /// 新交易（24 小時窗外相同文字真重複消費、split 第一件）——
    /// 以前淨係 fingerprint，新通知會取代通知中心入面舊嗰條、
    /// 唔再彈 banner，用戶以為冇擷取到。加交易時間（秒）做
    /// 身份；同一事件重觸發俾 fingerprint 去重擋住，唔會重彈。
    /// Round55 fuzz3：交易日期異常極端（損壞還原寫入
    /// 1e19 秒之類）以前 `Int(timeIntervalSince1970)`
    /// 直接 overflow crash，擷取／異常檢查成個 process
    /// 死。夾入 Int 範圍先砌 identifier／去重身份；
    /// 正常日期完全不變。
    static func clampedEpochSeconds(_ date: Date) -> Int {
        let seconds = date.timeIntervalSince1970
        guard seconds.isFinite else { return 0 }
        if seconds >= Double(Int.max) { return Int.max }
        if seconds <= Double(Int.min) { return Int.min }
        return Int(seconds)
    }

    /// Round129：通知身份嘅時間部分。同 fingerprint 同一秒
    /// 兩筆真交易（round126 occurrence 嗰種）以前 identifier
    /// 一樣，第二條通知取代第一條唔彈 banner、異常 marker
    /// 又當已提醒唔再彈。帶毫秒分辨；整秒日期維持舊格式
    /// （舊 marker／identifier 照對得上），極端／壞日期
    /// 跟 clampedEpochSeconds 夾值。
    static func epochIdentityComponent(_ date: Date) -> String {
        let seconds = date.timeIntervalSince1970
        let whole = clampedEpochSeconds(date)
        guard seconds.isFinite,
              seconds < Double(Int.max),
              seconds > Double(Int.min) else {
            return String(whole)
        }
        // Round143 fuzz：負 epoch（1970 前交易）以前用
        // trunc 整秒＋絕對毫秒，-0.5 秒同 +0.5 秒都砌出
        // "0-500" 碰撞——同 fingerprint 兩筆通知／異常
        // marker 當同一筆。負數改 floor 整秒（-0.5 →
        // "-1-500"），正數／整秒格式完全不變，舊
        // identifier／marker 照對得上。
        // Round179：通知身份微秒——同一毫秒入面
        // .1004 同 .1009 兩筆真交易（批量匯入小數秒
        // 日期）以前毫秒截斷砌同一身份，第二條通知
        // 取代第一條、異常 marker 當已提醒，同
        // Round167／171 小數秒截斷同一漏網。唔係整
        // 毫秒先加微秒段（"us" 後綴分開毫秒格式）；
        // 整毫秒／整秒格式完全不變，舊 marker 照對。
        let floored = seconds.rounded(.down)
        let microseconds = Int(
            ((seconds - floored) * 1_000_000).rounded())
        if microseconds >= 1_000_000 {
            // 小數部分四捨五入到成秒：用下一整秒身份，
            // 唔好同截斷整秒嗰筆撞。
            return String(Int(floored) + 1)
        }
        guard microseconds > 0 else {
            return String(seconds < 0
                ? Int(floored) : whole)
        }
        let base = seconds < 0 ? Int(floored) : whole
        // Round187：通知身份納秒——同一微秒入面
        // .1000006 同 .1000009 兩筆真交易（批量匯入
        // 納秒級日期）以前微秒四捨五入砌同一身份，
        // 第二條通知取代第一條、異常 marker 當已
        // 提醒，同 Round179 微秒同一漏網再深一層。
        // 距最近微秒 >150ns 先加納秒段（「ns」後綴
        // 分開微秒格式；150ns 容忍 epoch Double 本身
        // 約 ±119ns 表示誤差，整毫秒／整微秒格式
        // 完全不變，舊 marker 照對）。
        let nanoseconds = Int(
            ((seconds - floored) * 1_000_000_000).rounded())
        if abs(nanoseconds - microseconds * 1000) > 150 {
            return String(base) + "-"
                + String(nanoseconds) + "ns"
        }
        if microseconds % 1000 == 0 {
            return String(base) + "-"
                + String(microseconds / 1000)
        }
        return String(base) + "-"
            + String(microseconds) + "us"
    }

    /// Round95 fuzz6：穩定 hash（FNV-1a 64-bit，唔用
    /// Swift Hasher——嗰個每 process 隨機 seed，重試砌
    /// 唔返同一身份）。
    static func stableHashHex(_ value: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    /// Round95 fuzz6：通知 identifier 入面嘅 fingerprint
    /// 部分。正常 fingerprint（hash／UUID）原樣，舊
    /// identifier 不變；超長（備份還原幾千字）／夾空白
    /// 換行雙向控制嘅以前原樣砌入 identifier，系統可能
    /// 拒收成條通知、清理／路由前綴亦對唔上。而家用
    /// 穩定 hash 代替，同一筆重試砌返同一 identifier。
    static func identifierComponent(
        fingerprint: String
    ) -> String {
        // Round183：通知 fingerprint 清洗——同一筆
        // fingerprint 帶首尾空白／夾零寬（損壞還原
        // 寫入，備份／Widget 身份一早清洗同一把尺）
        // 以前行 hash、乾淨版原樣，兩種寫法砌出唔同
        // identifier／異常 marker：重觸發重彈 banner、
        // 異常重複提醒。先剝不可見＋trim，清洗後
        // 安全就用清洗版（同乾淨版同一身份）；正常
        // fingerprint 完全不變，舊 identifier 照對。
        let cleanedFingerprint = LedgerSearch
            .strippingInvisibleFormatCharacters(fingerprint)
            .trimmingCharacters(
                in: .whitespacesAndNewlines)
        // Round120：Xcode 27 Swift 將 `unsafe` 做咗關鍵字
        // （CI #389 CoreFeatures:2853 Expected expression
        // after 'unsafe'），變量改名，邏輯不變。
        let hasUnsafeScalars = cleanedFingerprint
            .unicodeScalars.contains {
            CharacterSet.whitespacesAndNewlines.contains($0)
                || CharacterSet.controlCharacters.contains($0)
                || (0x200B...0x200F).contains($0.value)
                || (0x202A...0x202E).contains($0.value)
                || (0x2066...0x2069).contains($0.value)
                || $0.value == 0xFEFF || $0.value == 0x00AD
        }
        guard cleanedFingerprint.count > 128
                || hasUnsafeScalars else {
            return cleanedFingerprint
        }
        return "fp-" + stableHashHex(cleanedFingerprint)
    }

    static func captureNotificationIdentifier(
        fingerprint: String, createdAt: Date
    ) -> String {
        "capture-" + identifierComponent(fingerprint: fingerprint)
            + "-" + epochIdentityComponent(createdAt)
    }

    /// Round140：交易級通知身份。同 fingerprint 同一毫秒
    /// 兩筆真交易（批量匯入 createdAt 完全一樣、商戶／
    /// 金額唔同）以前 identifier 一樣（毫秒分辨唔到），
    /// 第二條通知取代第一條唔彈 banner，異常 marker
    /// 當已提醒。加穩定欄位 hash 分辨；同一筆重試欄位
    /// 不變砌返同一身份。狀態／請核對／垃圾桶唔入
    /// hash——確認前後重觸發要係同一條通知。
    static func transactionIdentityComponent(
        _ transaction: LedgerTransaction
    ) -> String {
        let fields = [
            transaction.merchant,
            String(transaction.amountMinor),
            String(transaction.hkdMinor),
            transaction.currencyCode,
            transaction.directionRaw,
            transaction.accountName,
            transaction.destinationAccount,
            transaction.categoryRaw,
            transaction.customCategoryName,
            transaction.ledgerName,
            transaction.note,
            transaction.sourceRaw,
            // Round171：可選欄 nil 同空字串以前 ?? "" 砌埋
            // 同一身份——同 fingerprint 同毫秒、淨差
            // cardLast4／sender／rawMessage 係 nil 定 ""
            // 嘅兩筆真交易通知互相取代、異常 marker 當
            // 已提醒。nil 加專屬標記同真空字串分開；
            // hash 值再變，舊 marker 最多再提醒一次。
            transaction.cardLast4.map { "v:" + $0 } ?? "\u{0}nil",
            transaction.sender.map { "v:" + $0 } ?? "\u{0}nil",
            transaction.splitInfo,
            String(transaction.cashbackMinor),
            // Round155：tags 欄以前唔入身份——同
            // fingerprint 同毫秒、其他欄全同、淨係標籤
            // 唔同嘅兩筆真交易（CSV／備份匯入孖生筆）
            // 通知互相取代、異常 marker 當已提醒。
            // hash 值再變，舊 marker 最多再提醒一次
            // （同 Round140／151 改身份取捨）。
            transaction.tags,
            // Round159：aiSuggestedCategoryRaw 以前唔入
            // 身份——同 fingerprint 同毫秒、其他欄全同、
            // 淨係 AI 建議分類唔同嘅兩筆真交易（分類同
            // 係「其他」、建議一個餐飲一個交通）通知互相
            // 取代、異常 marker 當已提醒，同 Round155
            // tags 同一類漏網。hash 值再變，舊 marker
            // 最多再提醒一次（同 Round140／151／155 取捨）。
            transaction.aiSuggestedCategoryRaw,
            // Round163：rawMessage／收據相以前唔入身份——
            // 同 fingerprint 同毫秒、其他欄全同、淨係原文
            // （結餘行唔同）或者有冇收據相唔同嘅兩筆真
            // 交易通知互相取代、異常 marker 當已提醒，
            // 同 Round155 tags／Round159 AI 建議同一類
            // 漏網。收據只計 byte 數唔 hash 成張相（身份
            // 喺預算檢查逐筆計，hash 1.5MB 太貴）；hash
            // 值再變，舊 marker 最多再提醒一次。
            transaction.rawMessage.map { "v:" + $0 }
                ?? "\u{0}nil",
            // Round167：收據淨計 byte 數以前令同大小、
            // 內容唔同嘅兩張收據孖生筆身份撞埋（第二條
            // 通知取代第一條）。頭尾各抽 4KB 做穩定
            // hash（唔 hash 成張 1.5MB，身份逐筆計都
            // 有界），同大小唔同相分得開；hash 值再變，
            // 舊異常 marker 最多再提醒一次。
            receiptIdentityComponent(
                transaction.receiptPhotoData)
        ]
        // Round151：欄位逐個加長度前綴先 hash——以前用
        // \u{1} 直駁，商戶／備註夾住 \u{1} 嗰陣欄位邊界
        // 可以移位（商戶「a\u{1}b」+金額欄對商戶「a」+
        // 下一欄「b\u{1}…」砌出同一串），同 fingerprint
        // 同毫秒兩筆真交易通知互相取代、異常 marker 當
        // 已提醒。長度前綴同備份衍生指紋同一把尺；hash
        // 值全變，舊異常 marker 對唔上嗰筆最多再提醒
        // 一次（同 Round140 改身份取捨）。
        return stableHashHex(fields
            .map { String($0.count) + ":" + $0 }
            .joined(separator: "|"))
    }

    /// Round167：收據身份（byte 數＋頭尾抽樣 hash）。
    /// Round171：大過 8KB 嘅收據淨差中段（總額行喺相
    /// 中間）以前頭尾抽樣睇唔到，同大小孖生筆身份
    /// 撞埋；加中段 4KB 抽樣，身份逐筆計仍然有界。
    /// 細相（≤8KB）抽樣不變，舊 marker 照對得返。
    /// Round175：大收據抽樣加四分位——頭／中／尾三窗
    /// 之間四分一同四分三位置（20KB 相第 5KB／14KB，
    /// 明細行常見位置）淨差嗰陣仍然睇唔到，同大小
    /// 孖生筆身份撞埋、第二條通知取代第一條。改五窗
    /// （0／1/4／1/2／3/4／尾，各 4KB，逐筆仍然有界）；
    /// hash 值再變，舊異常 marker 最多再提醒一次。
    static func receiptIdentityComponent(
        _ data: Data?
    ) -> String {
        guard let data, !data.isEmpty else {
            return String(data?.count ?? -1)
        }
        var sample = data.prefix(4096) + data.suffix(4096)
        if data.count > 8192 {
            // Round175：四分位五窗（見上）。
            let span = data.count - 4096
            sample = Data()
            for numerator in 0...4 {
                let start = span * numerator / 4
                sample += data.dropFirst(start).prefix(4096)
            }
        }
        return String(data.count) + "-"
            + stableHashHex(sample.map {
                String(format: "%02x", $0)
            }.joined())
    }

    static func captureNotificationIdentifier(
        transaction: LedgerTransaction
    ) -> String {
        captureNotificationIdentifier(
            fingerprint: transaction.fingerprint,
            createdAt: transaction.createdAt)
            + "-" + transactionIdentityComponent(transaction)
    }

    static func anomalyIdentity(
        transaction: LedgerTransaction
    ) -> String {
        anomalyIdentity(
            fingerprint: transaction.fingerprint,
            createdAt: transaction.createdAt)
            + "|" + transactionIdentityComponent(transaction)
    }

    /// Round24：異常提醒去重身份同上——以前淨係 fingerprint，
    /// 同一文字嘅大額消費隔幾日再嚟永遠唔再提醒。舊 marker
    /// （淨 fingerprint）唔再 match，新身份第一次會提醒一次。
    static func anomalyIdentity(
        fingerprint: String, createdAt: Date
    ) -> String {
        // Round95 fuzz6：同 capture identifier 一把尺
        // （超長／不安全 fingerprint 用穩定 hash，唔好
        // marker 同 identifier 各自膨脹）。
        identifierComponent(fingerprint: fingerprint)
            + "|" + epochIdentityComponent(createdAt)
    }

    private static func makeCaptureRequest(transaction: LedgerTransaction, title: String, body: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = threadIdentifier(for: "capture-")
        // Round31：待確認撳入開待確認列表；已自動確認入帳
        // 撳入去帳目最近，唔好開一個冇嗰筆嘅待確認列表。
        content.userInfo = ["meowneysDestination":
            transaction.status == .pending ? "pending" : "recent"]
        return UNNotificationRequest(
            // Round140：交易級身份（見上），同毫秒孖生筆
            // 唔互相取代。
            identifier: captureNotificationIdentifier(
                transaction: transaction),
            content: content, trigger: nil)
    }

    static func scheduleMonthly(identifier: String, title: String, body: String, day: Int) {
        // Round9：暫時冇 caller；保留 API 但總開關關閉唔可以排，
        // 唔係將來有人接上就會繞過用戶設定。
        guard FeatureStore.notificationsEnabled else { return }
        var components = DateComponents()
        components.day = min(max(day, 1), 28)
        components.hour = 9
        components.minute = 0
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// 卡提醒 identifier 前綴（pending／delivered 清理共用，純邏輯可測）。
    static func isCardReminderIdentifier(_ identifier: String) -> Bool {
        let normalized = DeepLinkPolicy.normalizedToken(identifier)
        return normalized.hasPrefix("card-due-")
            || normalized.hasPrefix("card-statement-")
    }

    /// 已送達但唔再有效嘅卡提醒（已還／已刪卡／總開關關閉／週期已過）：
    /// 唔清嘅話通知中心仲留住叫用戶還已還嘅卡。keep 入面嘅保留
    /// （現行計劃 + 已補排 catch-up，唔好開 app 就刪走啱啱彈嘅提醒）。
    static func staleDeliveredCardIdentifiers(delivered: [String], keep: Set<String>) -> [String] {
        delivered.filter { isCardReminderIdentifier($0) && !keep.contains($0) }
    }

    static func refreshCardReminders() {
        let center = UNUserNotificationCenter.current()
        // 先清走所有舊卡通知（包括已刪卡、改咗提前日數、已還今期、總開關關閉），
        // 再按最新計劃重排，避免 stale 通知。狀態喺 callback 入面先讀，
        // 連續 refresh 嗰陣後到嘅 callback 讀到最新狀態，唔會用舊計劃覆蓋。
        center.getNotificationSettings { settings in
            // Overnight round17：未決定同被拒一樣，而家彈唔到
            // catch-up，唔排唔消耗 marker（見
            // lastKnownAuthorizationUnavailable）。
            let authorizationUnavailable = !canDeliverImmediately(
                status: settings.authorizationStatus)
            lastKnownAuthorizationDenied = settings.authorizationStatus == .denied
            lastKnownAuthorizationUnavailable = authorizationUnavailable
            center.getPendingNotificationRequests { requests in
                let stale = requests.map(\.identifier).filter { isCardReminderIdentifier($0) }
                if !stale.isEmpty {
                    center.removePendingNotificationRequests(withIdentifiers: stale)
                }
                let enabled = FeatureStore.notificationsEnabled
                // 跨卡去重：備份還原可能有重複 id 嘅卡規則，同一 identifier
                // 只排一次（UN 本身會取代同 id pending，但內文邊張卡名唔確定）。
                var seen = Set<String>()
                var desired: [(card: CardRule, item: CardRepaymentHelper.NotificationPlanItem)] = []
                if enabled {
                    // Round126：隱藏卡唔排還款通知，同
                    // banner 唔顯示一致；恢復先再排。
                    for card in FeatureStore.cardRules where
                        !AccountBalanceCalculator.isHiddenAccount(
                            card.name) {
                        for item in CardRepaymentHelper.notificationPlan(rule: card)
                        where seen.insert(item.identifier).inserted {
                            // Round6：授權被拒嗰陣唔排 catch-up、唔消耗
                            // marker；用戶開返通知後下次 refresh 補排得返。
                            // 未來 calendar 提醒照排，開返授權就送達。
                            // Round17：未決定（授權框未答）同理。
                            if authorizationUnavailable && item.isCatchUp { continue }
                            desired.append((card: card, item: item))
                        }
                    }
                    // Round6：按觸發時間排先加，pending 64 個上限嗰陣
                    // 最接近嘅提醒優先入到，唔俾遠期週期霸位。
                    desired.sort { $0.item.fireDate < $1.item.fireDate }
                }
                // 已送達 stale 清理：總開關關閉就全部清；開住就保留仍然有效
                // 嘅週期（包括已補排 catch-up），已還／已刪卡／已過期就清走，
                // 唔好俾 catch-up marker 保住已還卡嘅已送達提醒。
                var currentIdentifiers: Set<String> = []
                for card in FeatureStore.cardRules where
                    !AccountBalanceCalculator.isHiddenAccount(
                        card.name) {
                    for item in CardRepaymentHelper.notificationPlan(rule: card, ignoringCatchUpMarkers: true) {
                        currentIdentifiers.insert(item.identifier)
                    }
                }
                let keepDelivered: Set<String> = enabled ? currentIdentifiers : []
                if enabled {
                    let pruned = CardRepaymentHelper.prunedCatchUpIdentifiers(
                        CardRepaymentHelper.catchUpNotifiedIdentifiers, reference: Date())
                    if pruned != CardRepaymentHelper.catchUpNotifiedIdentifiers {
                        CardRepaymentHelper.catchUpNotifiedIdentifiers = pruned
                    }
                } else {
                    // 停用取消咗 pending／已送達，現行週期 marker 一齊清，
                    // 重新開啟嗰陣 catch-up 補排得返。
                    let remaining = CardRepaymentHelper.catchUpMarkersAfterDisable(
                        markers: CardRepaymentHelper.catchUpNotifiedIdentifiers,
                        currentIdentifiers: currentIdentifiers)
                    if remaining != CardRepaymentHelper.catchUpNotifiedIdentifiers {
                        CardRepaymentHelper.catchUpNotifiedIdentifiers = remaining
                    }
                }
                center.getDeliveredNotifications { delivered in
                    let staleDelivered = staleDeliveredCardIdentifiers(
                        delivered: delivered.map { $0.request.identifier },
                        keep: keepDelivered)
                    if !staleDelivered.isEmpty {
                        center.removeDeliveredNotifications(withIdentifiers: staleDelivered)
                    }
                }
                for (card, item) in desired {
                    let content = UNMutableNotificationContent()
                    content.sound = .default
                    content.threadIdentifier = threadIdentifier(
                        for: item.identifier)
                    content.userInfo = ["meowneysDestination": "accounts"]
                    // Round6：卡名跟介面語言（英文介面唔再出「信用卡」），
                    // 內文經 cardReminderBody（單數 day、實際剩餘日數）。
                    content.title = item.isStatement
                        ? AppLanguage.text("信用卡截數提醒", "Credit card statement reminder")
                        : AppLanguage.text("信用卡還款提醒", "Credit card payment reminder")
                    content.body = cardReminderBody(
                        cardName: DisplayNames.localized(card.name),
                        isStatement: item.isStatement,
                        daysBeforeDue: item.daysBeforeDue)
                    let trigger: UNNotificationTrigger
                    if item.isCatchUp {
                        // +60 秒用 interval trigger；calendar components 會截走秒數，
                        // 接近分鐘尾嗰陣變相即刻彈。
                        trigger = UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false)
                    } else {
                        // 唔綁 timeZone：跟裝置當地牆鐘 9 點（香港冇 DST；
                        // 旅行嗰陣跟當地時間，唔係香港時間半夜彈）。
                        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireDate)
                        trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                    }
                    center.add(UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger)) { error in
                        // 補排排成功先記 marker；排唔到（例如未授權）下次 refresh 再試。
                        if error == nil && item.isCatchUp {
                            CardRepaymentHelper.markCatchUpNotified(identifier: item.identifier)
                        }
                    }
                }
            }
        }
    }

    /// 異常大額判定（純邏輯）：只睇支出；外幣折合港幣，
    /// 匯入交易有原檔港幣金額就用佢，唔用匯率估算誤報。
    /// 啱啱達到門檻都提醒。
    static func isAnomalousExpense(_ transaction: LedgerTransaction,
                                   thresholdHKD: Double = FeatureStore.anomalyThresholdHKD) -> Bool {
        guard transaction.direction == .expense, !transaction.isTrashed,
              transaction.amountMinor > 0, thresholdHKD > 0, thresholdHKD.isFinite else {
            return false
        }
        let amountHKDMinor = transaction.hkdMinor > 0
            ? transaction.hkdMinor
            : FeatureStore.hkdEquivalent(amountMinor: transaction.amountMinor,
                                         currencyCode: transaction.currencyCode)
        return Double(amountHKDMinor) >= thresholdHKD * 100.0
    }

    // MARK: 預算／異常去重（純邏輯）

    /// Round9：提醒狀態 key。以前只含月份＋顯示貨幣預算值：
    /// (1) 唔分帳本——帳本 A 彈咗 80%，帳本 B 同月超支都唔彈；
    /// (2) 轉顯示貨幣／匯率更新令顯示值變，同一月重彈。
    /// 而家用月份＋帳本（base64 免分隔符撞名）＋港幣預算值，
    /// 改預算金額仍然可以再提醒（原設計）。
    static func budgetAlertKey(monthKey: String, ledgerName: String, budgetHKDMinor: Int) -> String {
        // Overnight round67 fuzz5：帳本按身份入 key（同分類預算
        // alertKey 一致）——「Family／family 」同一帳本，exact
        // 入 key 會換寫法就重彈同一提醒。中文帳本名 identity
        // 不變，舊 marker 照用；英文名更新後最多重彈一次。
        let ledgerPart = Data(
            LedgerSearch.identityKey(ledgerName).utf8)
            .base64EncodedString()
        return "budgetAlerted-" + monthKey + "-" + ledgerPart + "-" + String(budgetHKDMinor)
    }

    /// Round143 fuzz：預算 marker key 含月份，舊月份
    /// marker 永遠唔會再查（checkBudgetAndAnomaly 只查
    /// 今個月），以前淨係重置資料先清——每月每帳本每
    /// 預算值（改預算又一條）無限累積落 defaults。
    /// 揀出月份早過今個月嘅 budgetAlerted- key 清走；
    /// 今個月／未來月份（改鐘）／認唔到月份格式嘅保留。
    /// 總預算（budgetAlerted-yyyy-MM-…）同分類預算
    /// （budgetAlerted-cat-yyyy-MM-…）兩種格式都認。
    static func staleBudgetAlertKeys(
        _ keys: [String], currentMonthKey: String
    ) -> [String] {
        keys.filter { key in
            guard key.hasPrefix("budgetAlerted-") else {
                return false
            }
            var rest = String(key.dropFirst(
                "budgetAlerted-".count))
            if rest.hasPrefix("cat-") {
                rest = String(rest.dropFirst("cat-".count))
            }
            guard rest.count >= 7 else { return false }
            let monthPart = String(rest.prefix(7))
            let chars = Array(monthPart)
            guard chars[4] == "-",
                  chars.enumerated().allSatisfy({
                      $0.offset == 4 || $0.element.isNumber
                  }) else { return false }
            return monthPart < currentMonthKey
        }
    }

    /// 0 = 唔彈、1 = 80%、2 = 超支。已彈過高級別唔降級重彈；
    /// 預算顯示值 <= 0（極細預算換算捨入做 0）唔彈，免 expense>=0 誤報超支。
    static func budgetAlertLevel(expenseMinor: Int, budgetDisplayMinor: Int, alreadyAlerted: Int) -> Int {
        guard budgetDisplayMinor > 0, expenseMinor > 0 else { return 0 }
        if expenseMinor >= budgetDisplayMinor { return alreadyAlerted < 2 ? 2 : 0 }
        if Double(expenseMinor) >= Double(budgetDisplayMinor) * 0.8 {
            return alreadyAlerted < 1 ? 1 : 0
        }
        return 0
    }

    /// Round9：異常提醒每筆交易只彈一次。以前靠 identifier 相同，
    /// 但已送達通知俾用戶清走之後，確認／編輯嗰筆又會再彈。
    static let anomalyNotifiedKey = "anomalyNotifiedFingerprints"

    static func appendingAnomalyFingerprint(_ fingerprint: String, to notified: [String], cap: Int = 200) -> [String] {
        // Round129：舊 marker 清單可能有重複／空字串（損壞
        // 還原），以前原樣保留，重複項霸住 cap 位令真
        // marker 提早淘汰、同一筆異常再彈。去重（保留
        // 最後一次位置）＋清走空項先計 cap；已存在嘅
        // fingerprint 移到尾刷新新鮮度。
        var seen: Set<String> = []
        var updated: [String] = []
        for item in notified.reversed()
        where !item.isEmpty && item != fingerprint
            && seen.insert(item).inserted {
            updated.append(item)
        }
        updated.reverse()
        if !fingerprint.isEmpty {
            updated.append(fingerprint)
        }
        if updated.count > max(cap, 1) {
            updated.removeFirst(updated.count - max(cap, 1))
        }
        return updated
    }

    @MainActor
    static func checkBudgetAndAnomaly(context: ModelContext, newTransaction: LedgerTransaction) {
        // v4.1.7：啟用通知關咗就唔做預算／異常提醒。
        if !FeatureStore.notificationsEnabled { return }
        // Round6：明知系統授權被拒就唔消耗去重 marker（見
        // lastKnownAuthorizationDenied），開返通知後仲提醒到。
        // Round17：未決定／未知狀態一樣彈唔到，一樣唔消耗。
        if lastKnownAuthorizationDenied || lastKnownAuthorizationUnavailable { return }
        // v4.1.6：異常提醒唔再只睇 HKD，任何貨幣都先換算做港幣先同門檻比。
        let anomalyNotified = UserDefaults.standard.stringArray(forKey: anomalyNotifiedKey) ?? []
        // Round140：交易級身份，同毫秒孖生大額筆各自提醒。
        let anomalyID = anomalyIdentity(
            transaction: newTransaction)
        if isAnomalousExpense(newTransaction) && !anomalyNotified.contains(anomalyID) {
            UserDefaults.standard.set(
                appendingAnomalyFingerprint(anomalyID, to: anomalyNotified),
                forKey: anomalyNotifiedKey)
            let amountHKDMinor = newTransaction.hkdMinor > 0
                ? newTransaction.hkdMinor
                : FeatureStore.hkdEquivalent(amountMinor: newTransaction.amountMinor,
                                             currencyCode: newTransaction.currencyCode)
            notify(
                title: AppLanguage.text("異常消費提醒", "Unusual spending alert"),
                body: (FeatureStore.hideBalances ? "****" : displayMerchant(newTransaction.merchant)) + AppLanguage.text(" 支出 ", " spent ") + (FeatureStore.hideBalances ? "****" : LedgerFormat.hkd(amountHKDMinor)) + AppLanguage.text("，請核對。", " — please check."),
                identifier: "anomaly-" + anomalyID
            )
        }
        // Round7：預算功能本身關咗都唔彈超支通知（以前只睇提醒開關，
        // 用戶關咗預算照收預算通知）。異常提醒喺上面，唔受影響。
        if !FeatureVisibilityPolicy.budgetAlertsAllowed(
            budgetEnabled: FeatureStore.featureBudgetEnabled,
            overBudgetAlertsEnabled: FeatureStore.overBudgetAlertsEnabled) { return }
        // Overnight round17：預算提醒講緊今個月，觸發交易唔係
        // 今個月（確認上月待確認、編輯舊交易、未來日期）就唔好
        // 彈兼消耗今月 marker——嗰筆冇改變今月總額，彈出嚟
        // 只會令人以為啱啱嗰筆令佢超支。異常提醒喺上面，
        // 唔受呢個月份閘門影響。
        let month = LedgerFormat.month(byAdding: 0, to: Date())
        guard LedgerFormat.isSameMonth(newTransaction.createdAt, as: month),
              newTransaction.createdAt <= Date() else { return }
        // Round143 fuzz：順手清走舊月份預算 marker
        // （見 staleBudgetAlertKeys），唔好無限累積。
        for staleKey in staleBudgetAlertKeys(
            Array(UserDefaults.standard
                .dictionaryRepresentation().keys),
            currentMonthKey: LedgerFormat.monthKey(month)) {
            UserDefaults.standard.removeObject(forKey: staleKey)
        }
        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        let hasMonthlyBudget = budgetHKD > 0 && budgetHKD.isFinite
        // Round3：分類預算同總預算獨立——冇設總預算都要查分類。
        let categoryBudgets = CategoryBudgetStore.budgets()
        if !hasMonthlyBudget && categoryBudgets.isEmpty { return }
        let descriptor = FetchDescriptor<LedgerTransaction>()
        guard let all = try? context.fetch(descriptor) else { return }
        // Round9：預算計交易所屬帳本，唔係目前顯示緊嘅帳本——
        // 確認／編輯其他帳本交易嗰陣，唔好攞目前帳本總額誤報／漏報。
        let ledgerName = newTransaction.ledgerName.isEmpty
            ? FeatureStore.currentLedger
            : newTransaction.ledgerName
        let confirmed = LedgerStats.confirmed(
            LedgerStats.inLedger(all, ledgerName: ledgerName), in: month)
            .filter { $0.createdAt <= Date() }
        if hasMonthlyBudget {
            let expense = LedgerStats.total(confirmed, direction: .expense)
            // v4.1.6：LedgerStats.total 已經係顯示貨幣，預算（HKD 計）要先換算做顯示貨幣先比較。
            let budgetMinor = FeatureStore.budgetMinor(hkd: budgetHKD)
            let budgetDisplayMinor = FeatureStore.convertedMinor(amountMinor: budgetMinor, currencyCode: "HKD")
            let key = budgetAlertKey(monthKey: LedgerFormat.monthKey(month),
                                     ledgerName: ledgerName,
                                     budgetHKDMinor: budgetMinor)
            let alerted = UserDefaults.standard.integer(forKey: key)
            let level = budgetAlertLevel(expenseMinor: expense,
                                         budgetDisplayMinor: budgetDisplayMinor,
                                         alreadyAlerted: alerted)
            if level == 2 {
                notify(title: AppLanguage.text("預算超支提醒", "Budget exceeded"), body: AppLanguage.text("今個月支出已超出預算 ", "This month's spending has exceeded your budget ") + FeatureStore.maskedBalanceText(budgetDisplayMinor) + AppLanguage.text("。", "."), identifier: key + "-100")
                UserDefaults.standard.set(2, forKey: key)
            } else if level == 1 {
                notify(title: AppLanguage.text("預算提醒", "Budget reminder"), body: AppLanguage.text("今個月支出已用預算 80% 以上。", "This month's spending has used over 80% of your budget."), identifier: key + "-80")
                UserDefaults.standard.set(1, forKey: key)
            }
        }
        // Round3：分類預算 80%／超支提醒。全部已設預算分類一齊查
        // （編輯交易改分類／金額會影響舊分類，唔只新嗰類）；
        // 每類每月每帳本每預算值只彈一次，靠 alertKey 去重。
        if !categoryBudgets.isEmpty {
            var totalsByRaw: [String: Int] = [:]
            var doubleTotalsByRaw: [String: Double] = [:]
            for item in LedgerStats.categoryTotals(confirmed, direction: .expense) {
                totalsByRaw[item.category.rawValue] = item.total
                // Round78 fuzz6：未飽和總額一齊傳，percent／
                // 排序跟真額（提醒門檻本身飽和值已夠判）。
                doubleTotalsByRaw[item.category.rawValue] =
                    item.effectiveDoubleTotal
            }
            let statuses = CategoryBudgetStore.statuses(
                totalsByRaw: totalsByRaw,
                budgets: categoryBudgets,
                convert: { FeatureStore.convertedMinor(amountMinor: $0, currencyCode: "HKD") },
                doubleTotalsByRaw: doubleTotalsByRaw)
            for status in statuses where status.level > 0 {
                let key = CategoryBudgetStore.alertKey(
                    monthKey: LedgerFormat.monthKey(month),
                    ledgerName: ledgerName,
                    categoryRaw: status.category.rawValue,
                    budgetHKDMinor: CategoryBudgetStore.budgetMinor(
                        hkd: categoryBudgets[status.category.rawValue] ?? 0))
                let alerted = UserDefaults.standard.integer(forKey: key)
                let level = budgetAlertLevel(
                    expenseMinor: status.spentMinor,
                    budgetDisplayMinor: status.budgetDisplayMinor,
                    alreadyAlerted: alerted)
                let name = status.category.localizedLabel
                if level == 2 {
                    notify(title: AppLanguage.text("分類預算超支提醒", "Category budget exceeded"),
                           body: AppLanguage.text("今個月「\(name)」支出已超出分類預算 ", "This month's \(name) spending has exceeded its category budget ")
                               + FeatureStore.maskedBalanceText(status.budgetDisplayMinor)
                               + AppLanguage.text("。", "."),
                           identifier: key + "-100")
                    UserDefaults.standard.set(2, forKey: key)
                } else if level == 1 {
                    notify(title: AppLanguage.text("分類預算提醒", "Category budget reminder"),
                           body: AppLanguage.text("今個月「\(name)」支出已用分類預算 80% 以上。", "This month's \(name) spending has used over 80% of its category budget."),
                           identifier: key + "-80")
                    UserDefaults.standard.set(1, forKey: key)
                }
            }
        }
    }
}

// MARK: - 定期交易自動產生

enum RecurringGenerator {
    /// ContinuousRound7 重寫到期產生：
    /// - 漏咗幾多期一次過補齊（以前只產生一筆再推一期，monthly／
    ///   yearly 仲俾 lastGeneratedMonth 擋住，漏期永遠追唔返，
    ///   1 月 31 號到期 2 月先開 app，2 月嗰期會俾指紋月份食咗）。
    /// - 指紋跟「到期嗰期」唔跟開 app 嗰日；交易日期跟到期日
    ///   （到期係尋日／今日先用而家時間，俾銀行同日／翌日通知
    ///   照合併到，Hutchison -148 路徑不變）。
    /// - 29–31 號／2 月 29 號用 anchorDay 推進，唔漂移做 28 號。
    /// - 安全上限：規則日期異常舊（備份還原／停用好耐）唔好一次
    ///   倒幾千筆入待確認；只補最近上限期數，之後跳去未來週期。
    @MainActor
    static func generateDue(context: ModelContext) {
        // 先清掃已經入咗帳嘅訂閱重複（自動產生＋銀行待確認同日同額
        // 同商戶，例如 Hutchison -148 兩筆）：就算規則已經刪咗／
        // 今期已經產生過，都要合併返做一筆。
        TransactionImporter.mergeExistingSubscriptionDuplicates(context: context)
        var rules = FeatureStore.recurringRules
        if rules.isEmpty { return }
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var changed = false
        var seenRuleIDs = Set<String>()
        var totalGenerated = 0

        for index in rules.indices {
            let rule = rules[index]
            // v4.1.197 防彈：重複 rule ID 只行第一條，唔好
            // 損壞備份倒出幾倍交易／無限推進。
            if !rule.id.isEmpty {
                if seenRuleIDs.contains(rule.id) { continue }
                seenRuleIDs.insert(rule.id)
            }
            if totalGenerated >= 500 { break }
            // Round51：淨零寬／格式字元商戶名 trim 完唔空，
            // 以前照產生一筆睇唔到商戶名嘅待確認。
            guard rule.enabled, rule.amountMinor > 0,
                  rule.amountMinor <= 100_000_000_000,
                  !LedgerSearch.strippingInvisibleFormatCharacters(rule.merchant)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            let rawFrequency = rule.normalizedFrequencyRaw
            let frequency = ["daily", "weekly", "monthly", "bimonthly", "yearly"]
                .contains(rawFrequency) ? rawFrequency : "monthly"
            let anchor = SubscriptionDueDate.anchorDay(for: rule, calendar: calendar)
            if let nextDate = rule.nextDate {
                let year = calendar.component(.year, from: nextDate)
                if year < 1970 || year > 2100 { continue }
            }
            let cap: Int
            switch frequency {
            case "daily": cap = 366
            case "weekly": cap = 104
            default: cap = 120
            }

            var periods: [(due: Date, suffix: String)] = []
            var finalNextDate: Date? = rule.nextDate
            var finalLastGenerated = rule.lastGeneratedMonth

            if frequency == "daily" || frequency == "weekly" {
                let step = frequency == "daily" ? 1 : 7
                if let nextDate = rule.nextDate {
                    // 到期日以曆日計：舊規則 nextDate 可能帶住建立嗰陣
                    // 嘅時間（下午 3 點），唔好要等到嗰個鐘先產生，
                    // 提醒頁一早已經顯示今日到期。
                    var due = calendar.startOfDay(for: nextDate)
                    if due <= today {
                        let elapsed = calendar.dateComponents([.day], from: due, to: today).day ?? 0
                        let totalDue = elapsed / step + 1
                        if totalDue > cap {
                            // Overnight round9：由今日倒數計最近
                            // cap 期嘅第一期，唔好用
                            // (totalDue - cap) * step——nextDate
                            // 異常舊（損壞備份）嗰陣乘法可以溢出。
                            // 到期日序列係 due + k*step，最後一期
                            // 係 today - (elapsed % step)。
                            let lastDue = calendar.date(
                                byAdding: .day, value: -(elapsed % step),
                                to: today) ?? today
                            due = calendar.date(
                                byAdding: .day, value: -(cap - 1) * step,
                                to: lastDue) ?? due
                        }
                        var guardIterations = 0
                        while due <= today && guardIterations < cap + 5 {
                            periods.append((due: due, suffix: dayKey(due, calendar: calendar)))
                            guard let next = calendar.date(byAdding: .day, value: step, to: due),
                                  next > due
                            else { break }
                            due = next
                            guardIterations += 1
                        }
                    }
                    finalNextDate = due
                } else {
                    periods.append((due: today, suffix: dayKey(today, calendar: calendar)))
                    finalNextDate = calendar.date(byAdding: .day, value: step, to: today)
                }
                if let last = periods.last {
                    finalLastGenerated = LedgerFormat.monthKey(last.due)
                }
            } else if let nextDate = rule.nextDate {
                // Overnight round9：nextDate 異常舊（例如還原出
                // 千年前日期）以前逐期行到 10,000 次上限就停，
                // 產生嘅係最舊嗰批、finalNextDate 仲係過去，
                // 之後每次開 app 再倒多 120 筆古董交易。先跳去
                // 最近 cap 期範圍，先至逐期產生（同 daily／
                // weekly 嘅上限哲學一致：只補最近期數）。
                var due = SubscriptionDueDate.skippingOverduePeriods(
                    from: calendar.startOfDay(for: nextDate),
                    frequencyRaw: frequency, anchorDay: anchor,
                    cap: cap, today: today, calendar: calendar)
                var iterations = 0
                while due <= today && iterations < 10_000 {
                    let suffix = frequency == "yearly"
                        ? String(calendar.component(.year, from: due))
                        : LedgerFormat.monthKey(due)
                    periods.append((due: due, suffix: suffix))
                    due = SubscriptionDueDate.advancedDate(
                        from: due, frequencyRaw: frequency,
                        anchorDay: anchor, calendar: calendar)
                    iterations += 1
                }
                if periods.count > cap {
                    periods.removeFirst(periods.count - cap)
                }
                finalNextDate = due
                if let last = periods.last {
                    finalLastGenerated = last.suffix
                }
            } else if frequency == "monthly" || frequency == "bimonthly" {
                // 冇 nextDate：跟 dayOfMonth／anchorDay；lastGeneratedMonth
                // 記住上次產生到邊個月，唔開 app 漏咗嘅月份補返。
                // 冇 lastGeneratedMonth（新規則）只產生今期，唔好
                // 追溯到規則建立之前。29–31 號喺短月夾到月尾照到期，
                // 以前 today >= 31 喺 2 月永遠唔成立，成個月唔見咗。
                let stepMonths = frequency == "bimonthly" ? 2 : 1
                let current = calendar.dateComponents([.year, .month], from: now)
                let currentYear = current.year ?? 2000
                let currentMonth = current.month ?? 1
                var start = (year: currentYear, month: currentMonth)
                if let last = parseMonthKey(rule.lastGeneratedMonth) {
                    if last.year > currentYear
                        || (last.year == currentYear && last.month >= currentMonth) {
                        continue
                    }
                    start = addMonths(last, stepMonths)
                    // 上限：太舊就由最近 cap 期開始，唔倒成年歷史。
                    let earliest = addMonths(
                        (year: currentYear, month: currentMonth), -(cap - 1) * stepMonths)
                    if start.year < earliest.year
                        || (start.year == earliest.year && start.month < earliest.month) {
                        start = earliest
                    }
                }
                var cursor = start
                var nextCycleDue: Date? = nil
                var guardIterations = 0
                while guardIterations < cap + 5
                    && (cursor.year < currentYear
                    || (cursor.year == currentYear && cursor.month <= currentMonth)) {
                    guardIterations += 1
                    guard let due = clampedDate(
                        year: cursor.year, month: cursor.month,
                        anchorDay: anchor, calendar: calendar) else { break }
                    if due <= today {
                        periods.append((due: due, suffix: LedgerFormat.monthKey(due)))
                    } else {
                        nextCycleDue = due
                        break
                    }
                    cursor = addMonths(cursor, stepMonths)
                }
                if periods.isEmpty { continue }
                if let last = periods.last {
                    finalLastGenerated = last.suffix
                    if frequency == "bimonthly" {
                        // 雙月冇 nextDate 產生後轉入 nextDate 模式，
                        // 之後奇偶月跟到期日走，唔靠 lastGeneratedMonth。
                        finalNextDate = nextCycleDue ?? SubscriptionDueDate.advancedDate(
                            from: last.due, frequencyRaw: "bimonthly",
                            anchorDay: anchor, calendar: calendar)
                    } else {
                        finalNextDate = nil
                    }
                }
            } else {
                // yearly 冇 nextDate（舊規則）：冇月份欄位，沿用
                // 「今個月 anchor 日」做到期日；lastGeneratedMonth
                // 存年份，漏咗嘅年份補返。
                let currentYear = calendar.component(.year, from: now)
                let currentMonth = calendar.component(.month, from: now)
                var startYear = currentYear
                // Round51：padded「 2026 」／月格式「2026-12」
                // （頻率由月改年留低）以前 count != 4 當冇記錄，
                // 今年嗰期再產生一次（指紋擋插入但規則照推進）。
                // Round75：全形「２０２６」／「2026/12」同樣認
                // （同 remainingThisMonth 共用一把尺）。
                if let lastYear = SubscriptionDueDate
                    .parseLastGeneratedYear(rule.lastGeneratedMonth) {
                    if lastYear >= currentYear { continue }
                    startYear = max(lastYear + 1, currentYear - (cap - 1))
                }
                var nextCycleDue: Date? = nil
                for year in startYear...currentYear {
                    guard let due = clampedDate(
                        year: year, month: currentMonth,
                        anchorDay: anchor, calendar: calendar) else { break }
                    if due <= today {
                        periods.append((due: due, suffix: String(year)))
                    } else {
                        nextCycleDue = due
                        break
                    }
                }
                if periods.isEmpty { continue }
                if let last = periods.last {
                    finalLastGenerated = last.suffix
                    finalNextDate = nextCycleDue ?? SubscriptionDueDate.advancedDate(
                        from: last.due, frequencyRaw: "yearly",
                        anchorDay: anchor, calendar: calendar)
                }
            }

            if periods.isEmpty { continue }
            totalGenerated += periods.count
            for period in periods {
                let fingerprint = "recurring-" + rule.id + "-" + period.suffix
                let descriptor = FetchDescriptor<LedgerTransaction>(
                    predicate: #Predicate { $0.fingerprint == fingerprint }
                )
                let existing = (try? context.fetch(descriptor)) ?? []
                // 舊版指紋用開 app 嗰個月：1 月期 2 月先產生，指紋寫
                // 2 月，嗰筆日期早過 2 月到期日。嗰種舊紀錄唔可以
                // 擋住今期產生（寧願同指紋多一筆，唔好漏一期）。
                let periodFloor = calendar.startOfDay(for: period.due)
                    .addingTimeInterval(-86_400)
                if existing.contains(where: { $0.createdAt >= periodFloor }) {
                    continue
                }
                // Round62：分類變體（padded「 餐飲 」／英文
                // "Dining"／簡體「餐饮」）以前 exact 對唔上，
                // 跌做訂閱仲將「餐飲」存做自訂分類名，統計同
                // 預算歸屬對唔上。同 CategoryBudgetStore 同一
                // 把尺（再加薪金，收入規則要用）；真自訂名照舊。
                // Round102：薪金別名（工資／月薪／payroll，
                // round91 分類身份一早認得）以前 canonical
                // 俾預算守衛擋走、呢度又只認「薪金」正名，
                // 收入規則跌做訂閱＋自訂名「工資」，統計
                // 同分類總額對唔上。跟分類身份同一把尺。
                let canonicalCategory = CategoryBudgetStore
                    .canonicalCategoryRaw(rule.categoryRaw)
                    ?? (LedgerStats.categoryIdentityMatch(
                            raw: rule.categoryRaw) == .salary
                        ? ExpenseCategory.salary.rawValue : nil)
                let builtinCategory = canonicalCategory.flatMap {
                    ExpenseCategory(rawValue: $0)
                }
                let normalizedCurrency = CurrencyMinorUnits
                    .normalizedCode(rule.currencyCode)
                let transaction = LedgerTransaction(
                    createdAt: candidateDate(due: period.due, now: now, calendar: calendar),
                    amountMinor: rule.amountMinor,
                    currencyCode: normalizedCurrency.isEmpty
                        ? "HKD" : normalizedCurrency,
                    direction: rule.normalizedDirection,
                    merchant: LedgerSearch
                        .strippingInvisibleFormatCharacters(rule.merchant)
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines),
                    // 自訂分類（電訊／寵物等）唔係內置 rawValue：
                    // 以前一律跌做「訂閱」唔見咗用戶揀嘅分類。
                    category: builtinCategory ?? .subscription,
                    fingerprint: fingerprint,
                    source: .manual,
                    status: .pending,
                    // Round51：戶口名淨零寬／空白（還原）以前原樣
                    // 入交易，變一個睇唔到嘅戶口；同空名一樣跌信用卡。
                    accountName: LedgerSearch.strippingInvisibleFormatCharacters(rule.accountName)
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "信用卡"
                        : rule.accountName.trimmingCharacters(
                            in: .whitespacesAndNewlines),
                    note: "定期交易自動產生"
                )
                // Round16：規則分類全空格（還原）唔當自訂分類，
                // padded 名 trim 先存，同顯示／篩選對返。
                let ruleCustomCategory = LedgerSearch
                    .normalizedCustomCategoryName(rule.categoryRaw)
                if builtinCategory == nil, !ruleCustomCategory.isEmpty {
                    transaction.customCategoryName = ruleCustomCategory
                }
                // 定期交易入目前帳本，唔好跌返去預設「個人」帳本唔見咗。
                transaction.ledgerName = FeatureStore.currentLedger
                // 銀行通知可能已經先入咗待確認（同日同額同商戶）：
                // 行一次合併判斷，合併到就唔好再插多一筆自動產生
                // （以前直接 insert，Hutchison -148 就係咁變兩筆）。
                // 補漏期嗰陣 candidate 日期係到期日，嗰日嘅銀行紀錄
                // 照合併到。規則照樣推進到下個週期。
                if TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: transaction) == nil {
                    context.insert(transaction)
                }
            }
            rules[index].lastGeneratedMonth = finalLastGenerated
            rules[index].nextDate = finalNextDate
            rules[index].anchorDay = anchor
            changed = true
        }
        if changed {
            // Round6：先 save 產生咗嘅交易，成功先將規則推進到
            // 下個週期。以前規則先寫入 UserDefaults，save 失敗
            // 嗰筆定期交易唔見咗、規則又唔會再產生嗰個月。
            do {
                try context.save()
                FeatureStore.recurringRules = rules
            } catch {
                context.rollback()
            }
        }
    }

    /// 交易日期：到期係尋日／今日就用而家時間（銀行通知可能
    /// 翌日先到，同日合併窗要對得上）；更舊嘅漏期用返到期日
    /// （加而家嘅時分秒，排序唔會全部擠喺午夜）。
    private static func candidateDate(due: Date, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        if due >= calendar.date(byAdding: .day, value: -1, to: today) ?? today {
            return now
        }
        var components = calendar.dateComponents([.year, .month, .day], from: due)
        let time = calendar.dateComponents([.hour, .minute, .second], from: now)
        components.hour = time.hour
        components.minute = time.minute
        components.second = time.second
        return calendar.date(from: components) ?? due
    }

    private static func clampedDate(
        year: Int, month: Int, anchorDay: Int, calendar: Calendar
    ) -> Date? {
        var first = DateComponents()
        first.year = year
        first.month = month
        first.day = 1
        guard let monthStart = calendar.date(from: first) else { return nil }
        let daysInMonth = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 28
        var target = DateComponents()
        target.year = year
        target.month = month
        target.day = min(max(anchorDay, 1), daysInMonth)
        return calendar.date(from: target)
    }

    private static func parseMonthKey(_ key: String) -> (year: Int, month: Int)? {
        // Round51：padded「 2026-12 」以前 Int(" 2026") 失敗
        // 當新規則，漏期補唔返、今期又可能重覆產生。
        // Round75：同 remainingThisMonth 共用解析（全形／
        // 斜線／202612／2026-12-15 寫法以前當新規則）。
        SubscriptionDueDate.parseLastGeneratedMonth(key)
    }

    private static func addMonths(
        _ value: (year: Int, month: Int), _ delta: Int
    ) -> (year: Int, month: Int) {
        let total = value.year * 12 + (value.month - 1) + delta
        return (year: total / 12, month: total % 12 + 1)
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - 備份 / 還原 / 共享（檔案）

/// Overnight round69 fuzz5：備份整數欄容忍其他工具寫法
/// （12800.0／"12800"），同 round59 交易金額一致；
/// 非整數／非數字照舊 throw，成份拒絕唔估數。以前
/// openingBalances 一格寫成字串成份備份解碼失敗，
/// 交易都還原唔到。
/// Overnight round79 fuzz6：備份欄位型別容錯共用
/// （交易／卡規則／儲蓄目標／自訂分類／偏好設定）。
/// 其他工具／手改 JSON 將 bool 寫成 "true"／1、字串
/// 寫成數字（cardLast4 1234、fingerprint 數字）、
/// 數值寫成字串（cashbackPercent "1.5%"、預算
/// "1000"）以前一欄唔啱成份備份拒絕，或者成嚿偏好
/// 設定 lossy 丟棄。認得嘅寫法照收，垃圾型別／未知
/// bool 字串照舊 throw，唔估值（同 round59／69／75
/// 口徑一致）。
private struct BackupFlexibleString: Decodable {
    var value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            value = text
            return
        }
        // Round231：字串欄寫成 bool／小數（試算表轉手
        // merchant true／12.5、cardLast4 1234.5）以前
        // 一欄唔啱成份備份拒絕，交易全部還原唔到；
        // web normalize 一早照收做文字。bool／有限
        // 小數寫法無歧義，照字面轉文字；物件／陣列
        // 照舊 throw 唔估。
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
            in: container,
            debugDescription: "Non-string backup field")
    }
}

private struct BackupFlexibleBool: Decodable {
    var value: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            value = bool
            return
        }
        if let int = try? container.decode(Int.self) {
            if int == 0 { value = false; return }
            if int == 1 { value = true; return }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Non-boolean backup field")
        }
        // Round179：備份 bool 試算表寫法——其他工具經
        // 試算表轉手將 bool 寫成 1.0／0.0（數字）以前
        // Int 解唔到、成份備份拒絕、交易全部還原唔到，
        // 同 BackupFlexibleMinor 認 12800.0 唔一致。
        // 啱啱 0／1 先收，其他數值照舊 throw 唔估。
        if let double = try? container.decode(Double.self) {
            if double == 0 { value = false; return }
            if double == 1 { value = true; return }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Non-boolean backup field")
        }
        if let text = try? container.decode(String.self) {
            let cleaned = LedgerSearch
                .strippingInvisibleFormatCharacters(text)
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch cleaned {
            // Round179：同上，字串版試算表寫法
            // （"1.0"／"y"／"✓" 對 "0.0"／"n"／"✗"）
            // 以前認唔到成份拒絕；未知字串照舊 throw。
            // Round247：bool 字串跟返
            // SettingsBoolPolicy（enable／t／
            // 開啟／係／真／開住 對 disable／
            // f／×／關閉／唔係／假／閂）——
            // 以前備份寫「enabled」成份拒絕、
            // Widget needsReview 寫「disabled」
            // 當要核對；未知照舊 throw。
            case "true", "yes", "on", "1", "1.0", "y",
                 "✓", "✔", "是", "有",
                 "啟用", "启用", "開", "开",
                 "enabled", "enable", "active", "activate", "activated", "t", "開啟", // Round259：還原 Round255 註解食咗嘅表尾
                 "开启", "開啓", "係", "真",
                 "開著", "开着", "開咗", "開住":
                value = true
                return
            case "false", "no", "off", "0", "0.0", "n",
                 "✗", "✘", "否", "冇", "無",
                 "停用", "關", "关",
                 "disabled", "disable", "inactive", "deactivate", "deactivated", "f", "×",
                 "關閉", "关闭", "唔係", "假",
                 "關著", "关着", "閂", "熄",
                 "閂咗", "關住", "关住":
                value = false
                return
            default:
                break
            }
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Non-boolean backup field")
    }
}

private struct BackupFlexibleDouble: Decodable {
    var value: Double

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let double = try? container.decode(Double.self),
           double.isFinite {
            value = double
            return
        }
        if let text = try? container.decode(String.self) {
            // Round199：數字欄地區數字（阿拉伯
            // 「١٫٤٤」／波斯／泰文，月結單
            // amountValue 一早經 AmountTextNormalizer
            // 認）以前 Double 解唔到，匯率／預算欄
            // lossy 丟棄還原唔到。先正規化地區數字／
            // 阿拉伯小數千分位先解；垃圾照舊 throw
            // （同 BackupFlexibleMinor 一把尺）。
            var cleaned = AmountTextNormalizer.normalized(
                LedgerSearch
                .strippingInvisibleFormatCharacters(text)
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines))
            // Round207：小數欄 unicode 負號／尾隨負號
            // （"−1,280.50"／"1,280.50-"，試算表／
            // 月結單會計格式；整數欄 BackupFlexibleMinor
            // Round187 一早認）以前 Double 解唔到，預算／
            // 匯率／回贈率欄 lossy 丟棄還原唔到。unicode
            // 負號摺做 ASCII、尾隨負號當負數（同 Minor
            // 同一把尺）；雙尾隨負號 "1280.50--" 照舊
            // throw 唔估。
            cleaned = cleaned.replacingOccurrences(
                of: "\u{2212}", with: "-")
            if cleaned.hasSuffix("%") {
                cleaned = String(cleaned.dropLast())
                    .trimmingCharacters(in: .whitespaces)
            }
            // Round211：小數欄 DR／CR 尾標（"1,280.50
            // DR"／"68.50CR"，試算表／月結單會計格式；
            // 月結單 amountValue 一早認 DR=支出／
            // CR=收入）以前 Double 解唔到，預算／匯率／
            // 回贈率欄 lossy 丟棄還原唔到。DR 當負數、
            // CR 當正數剝走尾標（前面要係數字／括號，
            // "1280.50DRAGON" 唔誤中照舊 throw）。
            // Round215：小數欄帶點 DR.／CR. 尾標
            // （"1,280.50 DR."／"68.50CR."，月結單
            // amountValue 一早認帶點寫法）以前尾標
            // 表得冇點版，Double 解唔到 lossy 丟棄。
            // 帶點版排冇點版之前剝，前面要數字／
            // 括號同一把尺，英文字尾巴照舊 throw。
            // Round223：小數欄 DEBIT／CREDIT 全字
            // 前後綴（"DEBIT 1,280.50"／"68.50
            // CREDIT"，試算表／月結單方向欄一早認
            // 全字）以前淨認 DR／CR 縮寫，Double 解
            // 唔到 lossy 丟棄還原唔到。全字入同一
            // marker 表，前面／後面要數字／括號同一
            // 把尺，"CREDITCARD"／"DEBITS" 唔誤中
            // 照舊 throw。
            var debitNegative = false
            var debitMarkerStripped = false
            for marker in ["DR.", "CR.", "DEBIT", "CREDIT", "DR", "CR"]
            where cleaned.uppercased().hasSuffix(marker) {
                let body = String(
                    cleaned.dropLast(marker.count))
                    .trimmingCharacters(in: .whitespaces)
                if let last = body.last,
                   last.isNumber || last == ")" {
                    debitNegative = marker.hasPrefix("DR")
                        || marker == "DEBIT"
                    debitMarkerStripped = true
                    cleaned = body
                }
                break
            }
            // Round219：小數欄 DR／CR 前綴
            // （"DR 1,280.50"／"CR.68.50"，試算表／
            // 月結單會計格式；月結單 amountValue
            // 一早認前綴）以前淨認尾標，Double 解
            // 唔到，預算／匯率／回贈率欄 lossy 丟棄
            // 還原唔到。DR 當負數、CR 當正數剝走
            // 前綴（後面要數字／括號／正負號／貨幣
            // 標記，"DRAGON" 唔誤中照舊 throw）；
            // 已剝尾標唔再剝前綴（同月結單一把尺）。
            if !debitMarkerStripped {
                for marker in ["DR.", "CR.", "DEBIT", "CREDIT", "DR", "CR"]
                where cleaned.uppercased()
                    .hasPrefix(marker) {
                    let body = String(
                        cleaned.dropFirst(marker.count))
                        .trimmingCharacters(in: .whitespaces)
                    let bodyUpper = body.uppercased()
                    if let first = body.first,
                       first.isNumber || first == "("
                           || first == "-" || first == "+"
                           || first == "$" || first == "¥"
                           || first == "€" || first == "£"
                           || bodyUpper.hasPrefix("HK$")
                           || bodyUpper.hasPrefix("US$")
                           || bodyUpper.hasPrefix("HKD")
                           || bodyUpper.hasPrefix("USD") {
                        debitNegative =
                            marker.hasPrefix("DR")
                            || marker == "DEBIT"
                        cleaned = body
                    }
                    break
                }
            }
            // Round203：小數欄會計括號負數＋貨幣標記
            // 喺括號外面（"HK$(1,280.50)"／
            // "(1,280.50)元"，試算表格式；整數欄
            // BackupFlexibleMinor Round183／195 一早
            // 認）以前 Double 解唔到，預算／匯率／
            // 回贈率欄 lossy 丟棄還原唔到。剝括號同
            // 貨幣前後綴（同 Minor 同一把尺）先解，
            // 括號當負數；雙括號 "HK$((1,280.50))"
            // 照舊 throw 唔估。
            var parenthesizedNegative = false
            if cleaned.hasPrefix("(")
                && cleaned.hasSuffix(")")
                && cleaned.count > 2 {
                parenthesizedNegative = true
                cleaned = String(cleaned.dropFirst()
                    .dropLast())
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
            }
            // Round239：數字欄貨幣標記跟返
            // Ching／月結單（S$／A$／MOP$／
            // R$／RM／Rp／₫／₺／zł／Kč／៛／
            // ৳／₹／₱／₩／฿）——以前試算表
            // 轉手 amountMinor 寫「S$12,800」
            // ／「₫100000」解唔到，成份備份
            // 拒絕／欄位 lossy 丟棄，HK$ 一早
            // 認。淨 R／FT 歧義照舊唔剝。
            // Round243：數字欄中文貨幣前綴
            // （「港幣12,800」／「澳元12,800」
            // ／「新加坡元12,800」，試算表
            // 轉手常見；Ching 金額標記一早
            // 認中文前綴，備份後綴 Round239
            // 一早認）以前前綴表淨符號／
            // 代碼，解唔到成份備份拒絕／
            // 欄位 lossy 丟棄。長名排短名
            // （元）之前，垃圾照舊 throw。
            for prefix in [// Round255：中文長名／口語前綴排短名之前
                           "澳大利亞元", "澳大利亚元", "澳洲元",
                           "加拿大元", "新西蘭元",
                           "新西兰元", "印度尼西亞盾",
                           "印度尼西亚盾", "馬來西亞令吉",
                           "马来西亚令吉", "波蘭茲羅提",
                           "波兰兹罗提", "韓圓", "韩圆",
                           "坡幣", "新加坡币", "港紙",
                           "美紙", "坡紙", "人仔", "臺幣",
                           "斯里蘭卡盧比",
                           "巴基斯坦盧比", "印度盧比",
                           "菲律賓比索", "柬埔寨瑞爾",
                           "孟加拉塔卡", "阿聯酋迪拉姆",
                           "匈牙利福林", "巴西雷亞爾",
                           "南非蘭特", "土耳其里拉",
                           "瑞典克朗", "挪威克朗",
                           "丹麥克朗", "丹麦克朗",
                           "捷克克朗", "科威特第納爾",
                           "巴林第納爾", "阿曼里亞爾",
                           "沙特里亞爾", "卡塔爾里亞爾",
                           "墨西哥比索", "新加坡元",
                           "新加坡幣", "澳門幣",
                           "澳門元", "新台幣", "新台币",
                           "越南盾", "印尼盾", "緬甸元",
                           "汶萊元", "文萊元",
                           "瑞士法郎", "人民幣",
                           "人民币", "瑞爾", "塔卡",
                           "迪拉姆", "福林", "雷亞爾",
                           "蘭特", "里拉", "茲羅提",
                           "盧比", "卢比", "緬元",
                           "緬幣", "汶幣", "澳元",
                           "加元", "紐元", "美元",
                           "美金", "日圓", "日元",
                           "日幣", "歐元", "欧元",
                           "英鎊", "英镑", "韓元",
                           "韩元", "泰銖", "泰铢",
                           "台幣", "台币", "令吉",
                           "港幣", "港币", "港元",
                           // Round247：簡體貨幣名前綴
                           // （澳门币／缅甸元／瑞尔等，
                           // Ching 貨幣欄一早認）以前
                           // 解唔到成份拒絕／lossy 丟棄。
                           "斯里兰卡卢比", "巴基斯坦卢比",
                           "印度卢比", "菲律宾比索",
                           "柬埔寨瑞尔", "孟加拉塔卡",
                           "阿联酋迪拉姆", "匈牙利福林",
                           "巴西雷亚尔", "南非兰特",
                           "土耳其里拉", "捷克克朗",
                           "科威特第纳尔", "巴林第纳尔",
                           "阿曼里亚尔", "沙特里亚尔",
                           "卡塔尔里亚尔", "墨西哥比索",
                           "澳门币", "澳门元",
                           "缅甸元", "汶莱元",
                           "文莱元", "瑞尔", "雷亚尔",
                           "兰特", "兹罗提", "缅元",
                           "缅币", "汶币", "纽元",
                           "日圆", "韩币", "泰币",
                           "元"] {
                if cleaned.uppercased()
                    .hasPrefix(prefix) {
                    cleaned = String(cleaned
                        .dropFirst(prefix.count))
                    break
                }
            }
            // Round247：數字欄貨幣代碼前綴
            // （AUD／EUR／JPY 等支援代碼，
            // Ching 金額標記一早認）以前淨認
            // HKD／USD，試算表轉手「AUD12,800」
            // 解唔到成份拒絕／lossy 丟棄。
            // Round251：數字欄英文短貨幣名前綴
            // （renminbi／yen／won／baht／euro／
            // forint／real／rand 等，Ching 金額
            // 標記一早認）以前「YEN12800」解唔到
            // 成份拒絕／lossy 丟棄；HK/US dollar
            // 排 HKD／USD 代碼之前唔好剝剩尾巴。
            for prefix in [// Round255：英文長名前綴（Australian dollars 等，Ching 金額標記一早認）
                           "AUSTRALIAN DOLLARS", "AUSTRALIAN DOLLAR",
                           "AUSTRALIANDOLLARS",
                           "AUSTRALIANDOLLAR",
                           "HONG KONG DOLLARS",
                           "HONG KONG DOLLAR",
                           "HONGKONGDOLLARS",
                           "HONGKONGDOLLAR",
                           "CANADIAN DOLLARS",
                           "CANADIAN DOLLAR",
                           "CANADIANDOLLARS",
                           "CANADIANDOLLAR",
                           "SINGAPORE DOLLARS",
                           "SINGAPORE DOLLAR",
                           "SINGAPOREDOLLARS",
                           "SINGAPOREDOLLAR",
                           "NEW ZEALAND DOLLARS",
                           "NEW ZEALAND DOLLAR",
                           "NEWZEALANDDOLLARS",
                           "NEWZEALANDDOLLAR",
                           "TAIWAN DOLLARS", "TAIWAN DOLLAR",
                           "TAIWANDOLLARS", "TAIWANDOLLAR",
                           "SOUTH KOREAN WONS",
                           "SOUTH KOREAN WON",
                           "SOUTHKOREANWONS",
                           "SOUTHKOREANWON",
                           "JAPANESE YENS", "JAPANESE YEN",
                           "JAPANESEYENS", "JAPANESEYEN",
                           "CHINESE YUANS", "CHINESE YUAN",
                           "CHINESEYUANS", "CHINESEYUAN",
                           "THAI BAHTS", "THAI BAHT",
                           "THAIBAHTS", "THAIBAHT",
                           "BRITISH POUNDS", "BRITISH POUND",
                           "BRITISHPOUNDS", "BRITISHPOUND",
                           "MACANESE PATACAS",
                           "MACANESE PATACA",
                           "MACANESEPATACAS",
                           "MACANESEPATACA",
                           "VIETNAMESE DONG",
                           "VIETNAMESEDONG",
                           "POLISH ZLOTYS", "POLISH ZLOTY",
                           "POLISHZLOTYS", "POLISHZLOTY",
                           "CZECH KORUNAS", "CZECH KORUNA",
                           "CZECHKORUNAS", "CZECHKORUNA",
                           "HUNGARIAN FORINTS",
                           "HUNGARIAN FORINT",
                           "HUNGARIANFORINTS",
                           "HUNGARIANFORINT",
                           "TURKISH LIRAS", "TURKISH LIRA",
                           "TURKISHLIRAS", "TURKISHLIRA",
                           "SOUTH AFRICAN RANDS",
                           "SOUTH AFRICAN RAND",
                           "SOUTHAFRICANRANDS",
                           "SOUTHAFRICANRAND",
                           "BRAZILIAN REAIS",
                           "BRAZILIAN REAL",
                           "BRAZILIANREAIS", "BRAZILIANREAL",
                           "CAMBODIAN RIELS",
                           "CAMBODIAN RIEL",
                           "CAMBODIANRIELS", "CAMBODIANRIEL",
                           "SWISS FRANCS", "SWISS FRANC",
                           "SWISSFRANCS", "SWISSFRANC",
                           "MALAYSIAN RINGGITS",
                           "MALAYSIAN RINGGIT",
                           "MALAYSIANRINGGITS",
                           "MALAYSIANRINGGIT",
                           "PHILIPPINE PESOS",
                           "PHILIPPINE PESO",
                           "PHILIPPINEPESOS",
                           "PHILIPPINEPESO",
                           "INDONESIAN RUPIAH",
                           "INDONESIANRUPIAH", "RUPIAHS",
                           "RUPIAH", "INDIAN RUPEES",
                           "INDIAN RUPEE", "INDIANRUPEES",
                           "INDIANRUPEE", "UAE DIRHAMS",
                           "UAE DIRHAM", "UAEDIRHAMS",
                           "UAEDIRHAM", "BANGLADESHI TAKAS",
                           "BANGLADESHI TAKA",
                           "BANGLADESHITAKAS",
                           "BANGLADESHITAKA",
                           "MYANMAR KYATS", "MYANMAR KYAT",
                           "MYANMARKYATS", "MYANMARKYAT",
                           "BRUNEI DOLLARS", "BRUNEI DOLLAR",
                           "BRUNEIDOLLARS", "BRUNEIDOLLAR",
                           "SRI LANKA RUPEES",
                           "SRI LANKA RUPEE",
                           "SRILANKARUPEES", "SRILANKARUPEE",
                           "PAKISTAN RUPEES",
                           "PAKISTAN RUPEE",
                           "PAKISTANRUPEES", "PAKISTANRUPEE",
                           "SWEDISH KRONAS", "SWEDISH KRONA",
                           "SWEDISHKRONAS", "SWEDISHKRONA",
                           "NORWEGIAN KRONER",
                           "NORWEGIAN KRONE",
                           "NORWEGIANKRONER",
                           "NORWEGIANKRONE",
                           "DANISH KRONER", "DANISH KRONE",
                           "DANISHKRONER", "DANISHKRONE",
                           "KUWAITI DINARS", "KUWAITI DINAR",
                           "KUWAITIDINARS", "KUWAITIDINAR",
                           "BAHRAINI DINARS",
                           "BAHRAINI DINAR",
                           "BAHRAINIDINARS", "BAHRAINIDINAR",
                           "OMANI RIALS", "OMANI RIAL",
                           "OMANIRIALS", "OMANIRIAL",
                           "SAUDI RIYALS", "SAUDI RIYAL",
                           "SAUDIRIYALS", "SAUDIRIYAL",
                           "QATARI RIYALS", "QATARI RIYAL",
                           "QATARIRIYALS", "QATARIRIYAL",
                           "MEXICAN PESOS", "MEXICAN PESO",
                           "MEXICANPESOS", "MEXICANPESO",
                           // Round259：口語名／其餘符號前後綴。
                           "歐羅", "欧罗", "英磅", "澳紙",
                           "澳纸", "加紙", "加纸", "紐紙",
                           "纽纸", "台紙", "台纸", "美鈔",
                           "美钞", "美纸", "日紙", "日纸",
                           "韓紙", "韩纸", "港纸", "₽",
                           "₴", "₸", "₼", "₾", "֏", "₭", "₮",
                           "RENMINBI", "HKDOLLARS", "HKDOLLAR",
                           "USDOLLARS", "USDOLLAR",
                           "YUANS", "YUAN", "YENS", "YEN",
                           "WONS", "WON", "BAHTS", "BAHT",
                           "EUROS", "EURO", "FRANCS",
                           "FRANC", "RINGGITS", "RINGGIT",
                           "RUPEES", "RUPEE", "DIRHAMS",
                           "DIRHAM", "FORINTS", "FORINT",
                           "REAIS", "REAL", "RANDS", "RAND",
                           "RIELS", "RIEL", "TAKAS", "TAKA",
                           "KYATS", "KYAT", "ZLOTYS",
                           "ZLOTY", "KORUNAS", "KORUNA",
                           "LIRAS", "LIRA", "DONG",
                           "PATACAS", "PATACA",
                           "POUNDSSTERLING", "POUNDS STERLING",
                           "HK DOLLARS", "HK DOLLAR",
                           "US DOLLARS", "US DOLLAR", "HK$", "US$", "NT$",
                           "MOP$", "NZ$", "S$", "A$",
                           "C$", "R$", "HKD", "USD",
                           "AUD", "EUR", "JPY", "CNY",
                           "GBP", "KRW", "THB", "TWD",
                           "SGD", "MOP", "VND", "CAD",
                           "NZD", "CHF", "MYR", "PHP",
                           "IDR", "INR", "AED", "KWD",
                           "BHD", "OMR", "SEK", "NOK",
                           "DKK", "PLN", "CZK", "HUF",
                           "TRY", "ZAR", "MXN", "BRL",
                           "SAR", "QAR", "LKR", "PKR",
                           "BDT", "MMK", "KHR", "BND",
                           "RMB", "RM", "RP",
                           "$", "¥", "€",
                           "£", "₫", "₺", "ZŁ", "KČ",
                           "៛", "৳", "₹", "₱", "₩",
                           "฿"] {
                if cleaned.uppercased().hasPrefix(prefix) {
                    cleaned = String(cleaned.dropFirst(prefix.count))
                    break
                }
            }
            // Round239：數字欄貨幣後綴跟返
            // 前綴（澳元／新加坡元／越南盾／
            // 里拉／福林／雷亞爾／蘭特／
            // 迪拉姆／瑞爾／塔卡／緬元／
            // 汶萊元／盧比／符號形）——以前
            // 「12,800澳元」解唔到，長名排
            // 淨「元」之前唔好剝剩國名。
            // Round243：數字欄中文貨幣後綴
            // 補返美元／日圓／歐元／英鎊／
            // 韓元／泰銖／台幣／令吉／
            // 瑞士法郎／人民幣／克朗／
            // 第納爾／里亞爾／比索長名
            // ——以前「12,800美元」解唔到，
            // 同前綴／Ching 唔一致；長名
            // 排淨「元」之前。
            for suffix in [// Round255：長名後綴排短名之前（12,800 Australian dollars／澳大利亞元）
                           "澳大利亞元", "澳大利亚元", "澳洲元",
                           "加拿大元", "新西蘭元",
                           "新西兰元", "印度尼西亞盾",
                           "印度尼西亚盾", "馬來西亞令吉",
                           "马来西亚令吉", "波蘭茲羅提",
                           "波兰兹罗提", "韓圓", "韩圆",
                           "坡幣", "新加坡币", "港紙",
                           "美紙", "坡紙", "人仔", "臺幣",
                           "AUSTRALIAN DOLLARS", "AUSTRALIAN DOLLAR",
                           "AUSTRALIANDOLLARS",
                           "AUSTRALIANDOLLAR",
                           "HONG KONG DOLLARS",
                           "HONG KONG DOLLAR",
                           "HONGKONGDOLLARS",
                           "HONGKONGDOLLAR",
                           "CANADIAN DOLLARS",
                           "CANADIAN DOLLAR",
                           "CANADIANDOLLARS",
                           "CANADIANDOLLAR",
                           "SINGAPORE DOLLARS",
                           "SINGAPORE DOLLAR",
                           "SINGAPOREDOLLARS",
                           "SINGAPOREDOLLAR",
                           "NEW ZEALAND DOLLARS",
                           "NEW ZEALAND DOLLAR",
                           "NEWZEALANDDOLLARS",
                           "NEWZEALANDDOLLAR",
                           "TAIWAN DOLLARS", "TAIWAN DOLLAR",
                           "TAIWANDOLLARS", "TAIWANDOLLAR",
                           "SOUTH KOREAN WONS",
                           "SOUTH KOREAN WON",
                           "SOUTHKOREANWONS",
                           "SOUTHKOREANWON",
                           "JAPANESE YENS", "JAPANESE YEN",
                           "JAPANESEYENS", "JAPANESEYEN",
                           "CHINESE YUANS", "CHINESE YUAN",
                           "CHINESEYUANS", "CHINESEYUAN",
                           "THAI BAHTS", "THAI BAHT",
                           "THAIBAHTS", "THAIBAHT",
                           "BRITISH POUNDS", "BRITISH POUND",
                           "BRITISHPOUNDS", "BRITISHPOUND",
                           "MACANESE PATACAS",
                           "MACANESE PATACA",
                           "MACANESEPATACAS",
                           "MACANESEPATACA",
                           "VIETNAMESE DONG",
                           "VIETNAMESEDONG",
                           "POLISH ZLOTYS", "POLISH ZLOTY",
                           "POLISHZLOTYS", "POLISHZLOTY",
                           "CZECH KORUNAS", "CZECH KORUNA",
                           "CZECHKORUNAS", "CZECHKORUNA",
                           "HUNGARIAN FORINTS",
                           "HUNGARIAN FORINT",
                           "HUNGARIANFORINTS",
                           "HUNGARIANFORINT",
                           "TURKISH LIRAS", "TURKISH LIRA",
                           "TURKISHLIRAS", "TURKISHLIRA",
                           "SOUTH AFRICAN RANDS",
                           "SOUTH AFRICAN RAND",
                           "SOUTHAFRICANRANDS",
                           "SOUTHAFRICANRAND",
                           "BRAZILIAN REAIS",
                           "BRAZILIAN REAL",
                           "BRAZILIANREAIS", "BRAZILIANREAL",
                           "CAMBODIAN RIELS",
                           "CAMBODIAN RIEL",
                           "CAMBODIANRIELS", "CAMBODIANRIEL",
                           "SWISS FRANCS", "SWISS FRANC",
                           "SWISSFRANCS", "SWISSFRANC",
                           "MALAYSIAN RINGGITS",
                           "MALAYSIAN RINGGIT",
                           "MALAYSIANRINGGITS",
                           "MALAYSIANRINGGIT",
                           "PHILIPPINE PESOS",
                           "PHILIPPINE PESO",
                           "PHILIPPINEPESOS",
                           "PHILIPPINEPESO",
                           "INDONESIAN RUPIAH",
                           "INDONESIANRUPIAH", "RUPIAHS",
                           "RUPIAH", "INDIAN RUPEES",
                           "INDIAN RUPEE", "INDIANRUPEES",
                           "INDIANRUPEE", "UAE DIRHAMS",
                           "UAE DIRHAM", "UAEDIRHAMS",
                           "UAEDIRHAM", "BANGLADESHI TAKAS",
                           "BANGLADESHI TAKA",
                           "BANGLADESHITAKAS",
                           "BANGLADESHITAKA",
                           "MYANMAR KYATS", "MYANMAR KYAT",
                           "MYANMARKYATS", "MYANMARKYAT",
                           "BRUNEI DOLLARS", "BRUNEI DOLLAR",
                           "BRUNEIDOLLARS", "BRUNEIDOLLAR",
                           "SRI LANKA RUPEES",
                           "SRI LANKA RUPEE",
                           "SRILANKARUPEES", "SRILANKARUPEE",
                           "PAKISTAN RUPEES",
                           "PAKISTAN RUPEE",
                           "PAKISTANRUPEES", "PAKISTANRUPEE",
                           "SWEDISH KRONAS", "SWEDISH KRONA",
                           "SWEDISHKRONAS", "SWEDISHKRONA",
                           "NORWEGIAN KRONER",
                           "NORWEGIAN KRONE",
                           "NORWEGIANKRONER",
                           "NORWEGIANKRONE",
                           "DANISH KRONER", "DANISH KRONE",
                           "DANISHKRONER", "DANISHKRONE",
                           "KUWAITI DINARS", "KUWAITI DINAR",
                           "KUWAITIDINARS", "KUWAITIDINAR",
                           "BAHRAINI DINARS",
                           "BAHRAINI DINAR",
                           "BAHRAINIDINARS", "BAHRAINIDINAR",
                           "OMANI RIALS", "OMANI RIAL",
                           "OMANIRIALS", "OMANIRIAL",
                           "SAUDI RIYALS", "SAUDI RIYAL",
                           "SAUDIRIYALS", "SAUDIRIYAL",
                           "QATARI RIYALS", "QATARI RIYAL",
                           "QATARIRIYALS", "QATARIRIYAL",
                           "MEXICAN PESOS", "MEXICAN PESO",
                           "MEXICANPESOS", "MEXICANPESO",
                           // Round259：口語名／其餘符號前後綴。
                           "歐羅", "欧罗", "英磅", "澳紙",
                           "澳纸", "加紙", "加纸", "紐紙",
                           "纽纸", "台紙", "台纸", "美鈔",
                           "美钞", "美纸", "日紙", "日纸",
                           "韓紙", "韩纸", "港纸", "₽",
                           "₴", "₸", "₼", "₾", "֏", "₭", "₮",
                           "瑞典克朗", "挪威克朗",
                           "丹麥克朗", "丹麦克朗",
                           "捷克克朗", "科威特第納爾",
                           "巴林第納爾", "阿曼里亞爾",
                           "沙特里亞爾", "卡塔爾里亞爾",
                           "墨西哥比索", "瑞士法郎",
                           // Round247：簡體貨幣名後綴
                           // 同前綴一把尺，排淨「元」前。
                           "斯里兰卡卢比", "巴基斯坦卢比",
                           "印度卢比", "菲律宾比索",
                           "柬埔寨瑞尔", "孟加拉塔卡",
                           "阿联酋迪拉姆", "匈牙利福林",
                           "巴西雷亚尔", "南非兰特",
                           "土耳其里拉", "捷克克朗",
                           "科威特第纳尔", "巴林第纳尔",
                           "阿曼里亚尔", "沙特里亚尔",
                           "卡塔尔里亚尔", "墨西哥比索",
                           "澳门币", "澳门元",
                           "缅甸元", "汶莱元",
                           "文莱元", "瑞尔", "雷亚尔",
                           "兰特", "兹罗提", "缅元",
                           "缅币", "汶币", "纽元",
                           "日圆", "韩币", "泰币",
                           "人民幣", "人民币",
                           "美元", "美金", "日圓",
                           "日元", "日幣", "歐元",
                           "欧元", "英鎊", "英镑",
                           "韓元", "韩元", "泰銖",
                           "泰铢", "台幣", "台币",
                           "令吉", "斯里蘭卡盧比",
                           "巴基斯坦盧比", "印度盧比",
                           "菲律賓比索", "柬埔寨瑞爾",
                           "孟加拉塔卡", "阿聯酋迪拉姆",
                           "匈牙利福林", "巴西雷亞爾",
                           "南非蘭特", "土耳其里拉",
                           "新加坡元", "新加坡幣",
                           "澳門幣", "澳門元", "新台幣", "新台币",
                           "越南盾", "印尼盾", "緬甸元",
                           "汶萊元", "文萊元", "瑞爾",
                           "塔卡", "迪拉姆", "福林",
                           "雷亞爾", "蘭特", "里拉",
                           "茲羅提", "盧比", "卢比",
                           "緬元", "緬幣", "汶幣",
                           "澳元", "加元", "紐元",
                           "港幣", "港币", "港元",
                           "HKD", "USD", "AUD", "EUR", "JPY", "CNY",
                           "GBP", "KRW", "THB", "TWD",
                           "SGD", "MOP", "VND", "CAD",
                           "NZD", "CHF", "MYR", "PHP",
                           "IDR", "INR", "AED", "KWD",
                           "BHD", "OMR", "SEK", "NOK",
                           "DKK", "PLN", "CZK", "HUF",
                           "TRY", "ZAR", "MXN", "BRL",
                           "SAR", "QAR", "LKR", "PKR",
                           "BDT", "MMK", "KHR", "BND",
                           "RMB", "RENMINBI", "HKDOLLARS", "HKDOLLAR",
                           "USDOLLARS", "USDOLLAR",
                           "YUANS", "YUAN", "YENS", "YEN",
                           "WONS", "WON", "BAHTS", "BAHT",
                           "EUROS", "EURO", "FRANCS",
                           "FRANC", "RINGGITS", "RINGGIT",
                           "RUPEES", "RUPEE", "DIRHAMS",
                           "DIRHAM", "FORINTS", "FORINT",
                           "REAIS", "REAL", "RANDS", "RAND",
                           "RIELS", "RIEL", "TAKAS", "TAKA",
                           "KYATS", "KYAT", "ZLOTYS",
                           "ZLOTY", "KORUNAS", "KORUNA",
                           "LIRAS", "LIRA", "DONG",
                           "PATACAS", "PATACA",
                           "POUNDSSTERLING", "POUNDS STERLING",
                           "HK DOLLARS", "HK DOLLAR",
                           "US DOLLARS", "US DOLLAR", 
                           "MOP$", "NZ$",
                           "HK$", "US$", "NT$", "S$",
                           "A$", "C$", "R$",
                           // Round251：數字欄貨幣後綴
                           // 補返 RM／Rp／zł／Kč／$
                           // （前綴一早認）以前
                           // 「12800RM」解唔到成份拒絕
                           // ／lossy 丟棄；$ 排 HK$ 等
                           // 之後唔好淨剝尾符號。
                           "RM", "RP", "ZŁ", "KČ", "$",
                           "₫", "₺",
                           "៛", "৳", "₹", "₱", "₩",
                           "฿", "€", "£", "¥", "元"] {
                if cleaned.uppercased().hasSuffix(suffix) {
                    cleaned = String(cleaned
                        .dropLast(suffix.count))
                    break
                }
            }
            cleaned = cleaned.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if cleaned.hasPrefix("(")
                && cleaned.hasSuffix(")")
                && cleaned.count > 2 {
                parenthesizedNegative = true
                cleaned = String(cleaned.dropFirst()
                    .dropLast())
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
            }
            // Round191：數字欄撇號／底線千分位
            // （"12'800.5"，瑞士／試算表寫法；月結單
            // amountValue 一早剝撇號）以前 Double 解
            // 唔到，預算／匯率欄 lossy 丟棄還原唔到。
            // 淨剝夾喺數字之間嘅撇號／底線，垃圾照舊
            // throw 唔估（同 BackupFlexibleMinor 一把尺）。
            cleaned = cleaned.replacingOccurrences(
                of: "(?<=\\d)['’_](?=\\d)", with: "",
                options: .regularExpression)
            cleaned = cleaned.filter {
                !$0.isWhitespace && $0 != "," && $0 != "，"
            }
            // Round207：尾隨負號（見上）。
            var trailingNegative = false
            if cleaned.hasSuffix("-"), cleaned.count > 1 {
                trailingNegative = true
                cleaned = String(cleaned.dropLast())
            }
            if let double = Double(cleaned), double.isFinite {
                value = parenthesizedNegative
                    || trailingNegative || debitNegative
                    ? -abs(double) : double
                return
            }
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Non-numeric backup field")
    }
}

private struct BackupFlexibleMinor: Decodable {
    var value: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
            return
        }
        if let double = try? container.decode(Double.self),
           double.isFinite, double == double.rounded(),
           double >= Double(Int.min), double < Double(Int.max) {
            value = Int(double)
            return
        }
        if let text = try? container.decode(String.self) {
            // Round175：整數欄字串全形數字／千分位／夾
            // 零寬（"１２，８００"／"12,800"，其他工具
            // 匯出常見；定期規則嗰邊一早認千分位）以前
            // Int／Double 都解唔到，成份備份拒絕、交易
            // 全部還原唔到，同 BackupFlexibleDouble
            // 清洗唔一致。剝不可見＋全形摺疊＋去千分位
            // 同空白先解；非整數照舊 throw 唔估數。
            // Round183：整數欄字串貨幣標記／括號負數
            // （"HK$12,800"／"12,800元"／"(1,280)"，
            // 試算表會計格式轉手常見；月結單 amountValue
            // 一早認括號負數同貨幣標記）以前 Int／
            // Double 都解唔到，成份備份拒絕、交易全部
            // 還原唔到。剝貨幣前後綴、括號當負數先解；
            // 非整數（"(12.5)"）／垃圾照舊 throw。
            // Round187：整數欄字串尾隨負號／unicode 負號
            // （"1,280-"／"−1,280"，試算表／月結單
            // 會計格式；月結單 amountValue 一早認尾隨
            // 負號）以前 Int／Double 都解唔到，成份
            // 備份拒絕、交易全部還原唔到。unicode 負號
            // 摺做 ASCII、尾隨負號當負數；雙尾隨負號
            // （"1280--"）照舊 throw 唔估。
            // Round199：整數欄地區數字（阿拉伯
            // 「١٢٬٨٠٠」／波斯／泰文，月結單
            // amountValue 一早經 AmountTextNormalizer
            // 認）以前 Int／Double 都解唔到，成份
            // 備份拒絕、交易全部還原唔到。先正規化
            // 地區數字／阿拉伯小數千分位先解；
            // 非整數（「١٢٫٥」）照舊 throw 唔估。
            var cleaned = AmountTextNormalizer.normalized(
                LedgerSearch
                .strippingInvisibleFormatCharacters(text)
                .folding(options: [.widthInsensitive],
                         locale: nil)
                .trimmingCharacters(
                    in: .whitespacesAndNewlines))
            cleaned = cleaned.replacingOccurrences(
                of: "\u{2212}", with: "-")
            // Round211：整數欄 DR／CR 尾標（"12,800
            // DR"／"6800CR"，同 BackupFlexibleDouble
            // 一把尺；月結單 amountValue 一早認）以前
            // Int／Double 都解唔到，成份備份拒絕、交易
            // 全部還原唔到。DR 當負數、CR 當正數剝走
            // 尾標（前面要係數字／括號，唔誤中英文字）。
            // Round215：整數欄帶點 DR.／CR. 尾標
            // （"12,800 DR."／"6800CR."，同
            // BackupFlexibleDouble 一把尺）以前尾標
            // 表得冇點版，成份備份拒絕。帶點版排
            // 冇點版之前剝，唔誤中英文字。
            // Round223：整數欄 DEBIT／CREDIT 全字
            // 前後綴（"DEBIT 12,800"／"6800 CREDIT"，
            // 同 BackupFlexibleDouble 一把尺）以前淨
            // 認 DR／CR 縮寫，成份備份拒絕、交易全部
            // 還原唔到。全字入同一 marker 表，唔誤中
            // 英文字尾巴。
            var debitNegative = false
            var debitMarkerStripped = false
            for marker in ["DR.", "CR.", "DEBIT", "CREDIT", "DR", "CR"]
            where cleaned.uppercased().hasSuffix(marker) {
                let body = String(
                    cleaned.dropLast(marker.count))
                    .trimmingCharacters(in: .whitespaces)
                if let last = body.last,
                   last.isNumber || last == ")" {
                    debitNegative = marker.hasPrefix("DR")
                        || marker == "DEBIT"
                    debitMarkerStripped = true
                    cleaned = body
                }
                break
            }
            // Round219：整數欄 DR／CR 前綴
            // （"DR 12,800"／"CR.6800"，同
            // BackupFlexibleDouble 一把尺；月結單
            // amountValue 一早認前綴）以前淨認尾標，
            // 成份備份拒絕、交易全部還原唔到。DR 當
            // 負數、CR 當正數剝走前綴，唔誤中英文
            // 字；已剝尾標唔再剝前綴。
            if !debitMarkerStripped {
                for marker in ["DR.", "CR.", "DEBIT", "CREDIT", "DR", "CR"]
                where cleaned.uppercased()
                    .hasPrefix(marker) {
                    let body = String(
                        cleaned.dropFirst(marker.count))
                        .trimmingCharacters(in: .whitespaces)
                    let bodyUpper = body.uppercased()
                    if let first = body.first,
                       first.isNumber || first == "("
                           || first == "-" || first == "+"
                           || first == "$" || first == "¥"
                           || first == "€" || first == "£"
                           || bodyUpper.hasPrefix("HK$")
                           || bodyUpper.hasPrefix("US$")
                           || bodyUpper.hasPrefix("HKD")
                           || bodyUpper.hasPrefix("USD") {
                        debitNegative =
                            marker.hasPrefix("DR")
                            || marker == "DEBIT"
                        cleaned = body
                    }
                    break
                }
            }
            // Round191：數字欄撇號／底線千分位
            // （"12'800"／"12_800"，瑞士寫法／其他工具
            // 數字字面值；月結單 amountValue 一早剝
            // 撇號）以前 Int／Double 都解唔到，成份
            // 備份拒絕、交易全部還原唔到。淨剝夾喺
            // 數字之間嘅撇號／底線；"12__800"／
            // "'12800" 照舊 throw 唔估。
            cleaned = cleaned.replacingOccurrences(
                of: "(?<=\\d)['’_](?=\\d)", with: "",
                options: .regularExpression)
            var parenthesizedNegative = false
            var trailingNegative = false
            if cleaned.hasPrefix("(")
                && cleaned.hasSuffix(")")
                && cleaned.count > 2 {
                parenthesizedNegative = true
                cleaned = String(cleaned.dropFirst()
                    .dropLast())
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
            }
            // Round239：數字欄貨幣標記跟返
            // Ching／月結單（S$／A$／MOP$／
            // R$／RM／Rp／₫／₺／zł／Kč／៛／
            // ৳／₹／₱／₩／฿）——以前試算表
            // 轉手 amountMinor 寫「S$12,800」
            // ／「₫100000」解唔到，成份備份
            // 拒絕／欄位 lossy 丟棄，HK$ 一早
            // 認。淨 R／FT 歧義照舊唔剝。
            // Round243：數字欄中文貨幣前綴
            // （「港幣12,800」／「澳元12,800」
            // ／「新加坡元12,800」，試算表
            // 轉手常見；Ching 金額標記一早
            // 認中文前綴，備份後綴 Round239
            // 一早認）以前前綴表淨符號／
            // 代碼，解唔到成份備份拒絕／
            // 欄位 lossy 丟棄。長名排短名
            // （元）之前，垃圾照舊 throw。
            for prefix in [// Round255：中文長名／口語前綴排短名之前
                           "澳大利亞元", "澳大利亚元", "澳洲元",
                           "加拿大元", "新西蘭元",
                           "新西兰元", "印度尼西亞盾",
                           "印度尼西亚盾", "馬來西亞令吉",
                           "马来西亚令吉", "波蘭茲羅提",
                           "波兰兹罗提", "韓圓", "韩圆",
                           "坡幣", "新加坡币", "港紙",
                           "美紙", "坡紙", "人仔", "臺幣",
                           "斯里蘭卡盧比",
                           "巴基斯坦盧比", "印度盧比",
                           "菲律賓比索", "柬埔寨瑞爾",
                           "孟加拉塔卡", "阿聯酋迪拉姆",
                           "匈牙利福林", "巴西雷亞爾",
                           "南非蘭特", "土耳其里拉",
                           "瑞典克朗", "挪威克朗",
                           "丹麥克朗", "丹麦克朗",
                           "捷克克朗", "科威特第納爾",
                           "巴林第納爾", "阿曼里亞爾",
                           "沙特里亞爾", "卡塔爾里亞爾",
                           "墨西哥比索", "新加坡元",
                           "新加坡幣", "澳門幣",
                           "澳門元", "新台幣", "新台币",
                           "越南盾", "印尼盾", "緬甸元",
                           "汶萊元", "文萊元",
                           "瑞士法郎", "人民幣",
                           "人民币", "瑞爾", "塔卡",
                           "迪拉姆", "福林", "雷亞爾",
                           "蘭特", "里拉", "茲羅提",
                           "盧比", "卢比", "緬元",
                           "緬幣", "汶幣", "澳元",
                           "加元", "紐元", "美元",
                           "美金", "日圓", "日元",
                           "日幣", "歐元", "欧元",
                           "英鎊", "英镑", "韓元",
                           "韩元", "泰銖", "泰铢",
                           "台幣", "台币", "令吉",
                           "港幣", "港币", "港元",
                           // Round247：簡體貨幣名前綴
                           // （澳门币／缅甸元／瑞尔等，
                           // Ching 貨幣欄一早認）以前
                           // 解唔到成份拒絕／lossy 丟棄。
                           "斯里兰卡卢比", "巴基斯坦卢比",
                           "印度卢比", "菲律宾比索",
                           "柬埔寨瑞尔", "孟加拉塔卡",
                           "阿联酋迪拉姆", "匈牙利福林",
                           "巴西雷亚尔", "南非兰特",
                           "土耳其里拉", "捷克克朗",
                           "科威特第纳尔", "巴林第纳尔",
                           "阿曼里亚尔", "沙特里亚尔",
                           "卡塔尔里亚尔", "墨西哥比索",
                           "澳门币", "澳门元",
                           "缅甸元", "汶莱元",
                           "文莱元", "瑞尔", "雷亚尔",
                           "兰特", "兹罗提", "缅元",
                           "缅币", "汶币", "纽元",
                           "日圆", "韩币", "泰币",
                           "元"] {
                if cleaned.uppercased()
                    .hasPrefix(prefix) {
                    cleaned = String(cleaned
                        .dropFirst(prefix.count))
                    break
                }
            }
            // Round247：數字欄貨幣代碼前綴
            // （AUD／EUR／JPY 等支援代碼，
            // Ching 金額標記一早認）以前淨認
            // HKD／USD，試算表轉手「AUD12,800」
            // 解唔到成份拒絕／lossy 丟棄。
            // Round251：數字欄英文短貨幣名前綴
            // （renminbi／yen／won／baht／euro／
            // forint／real／rand 等，Ching 金額
            // 標記一早認）以前「YEN12800」解唔到
            // 成份拒絕／lossy 丟棄；HK/US dollar
            // 排 HKD／USD 代碼之前唔好剝剩尾巴。
            for prefix in [// Round255：英文長名前綴（Australian dollars 等，Ching 金額標記一早認）
                           "AUSTRALIAN DOLLARS", "AUSTRALIAN DOLLAR",
                           "AUSTRALIANDOLLARS",
                           "AUSTRALIANDOLLAR",
                           "HONG KONG DOLLARS",
                           "HONG KONG DOLLAR",
                           "HONGKONGDOLLARS",
                           "HONGKONGDOLLAR",
                           "CANADIAN DOLLARS",
                           "CANADIAN DOLLAR",
                           "CANADIANDOLLARS",
                           "CANADIANDOLLAR",
                           "SINGAPORE DOLLARS",
                           "SINGAPORE DOLLAR",
                           "SINGAPOREDOLLARS",
                           "SINGAPOREDOLLAR",
                           "NEW ZEALAND DOLLARS",
                           "NEW ZEALAND DOLLAR",
                           "NEWZEALANDDOLLARS",
                           "NEWZEALANDDOLLAR",
                           "TAIWAN DOLLARS", "TAIWAN DOLLAR",
                           "TAIWANDOLLARS", "TAIWANDOLLAR",
                           "SOUTH KOREAN WONS",
                           "SOUTH KOREAN WON",
                           "SOUTHKOREANWONS",
                           "SOUTHKOREANWON",
                           "JAPANESE YENS", "JAPANESE YEN",
                           "JAPANESEYENS", "JAPANESEYEN",
                           "CHINESE YUANS", "CHINESE YUAN",
                           "CHINESEYUANS", "CHINESEYUAN",
                           "THAI BAHTS", "THAI BAHT",
                           "THAIBAHTS", "THAIBAHT",
                           "BRITISH POUNDS", "BRITISH POUND",
                           "BRITISHPOUNDS", "BRITISHPOUND",
                           "MACANESE PATACAS",
                           "MACANESE PATACA",
                           "MACANESEPATACAS",
                           "MACANESEPATACA",
                           "VIETNAMESE DONG",
                           "VIETNAMESEDONG",
                           "POLISH ZLOTYS", "POLISH ZLOTY",
                           "POLISHZLOTYS", "POLISHZLOTY",
                           "CZECH KORUNAS", "CZECH KORUNA",
                           "CZECHKORUNAS", "CZECHKORUNA",
                           "HUNGARIAN FORINTS",
                           "HUNGARIAN FORINT",
                           "HUNGARIANFORINTS",
                           "HUNGARIANFORINT",
                           "TURKISH LIRAS", "TURKISH LIRA",
                           "TURKISHLIRAS", "TURKISHLIRA",
                           "SOUTH AFRICAN RANDS",
                           "SOUTH AFRICAN RAND",
                           "SOUTHAFRICANRANDS",
                           "SOUTHAFRICANRAND",
                           "BRAZILIAN REAIS",
                           "BRAZILIAN REAL",
                           "BRAZILIANREAIS", "BRAZILIANREAL",
                           "CAMBODIAN RIELS",
                           "CAMBODIAN RIEL",
                           "CAMBODIANRIELS", "CAMBODIANRIEL",
                           "SWISS FRANCS", "SWISS FRANC",
                           "SWISSFRANCS", "SWISSFRANC",
                           "MALAYSIAN RINGGITS",
                           "MALAYSIAN RINGGIT",
                           "MALAYSIANRINGGITS",
                           "MALAYSIANRINGGIT",
                           "PHILIPPINE PESOS",
                           "PHILIPPINE PESO",
                           "PHILIPPINEPESOS",
                           "PHILIPPINEPESO",
                           "INDONESIAN RUPIAH",
                           "INDONESIANRUPIAH", "RUPIAHS",
                           "RUPIAH", "INDIAN RUPEES",
                           "INDIAN RUPEE", "INDIANRUPEES",
                           "INDIANRUPEE", "UAE DIRHAMS",
                           "UAE DIRHAM", "UAEDIRHAMS",
                           "UAEDIRHAM", "BANGLADESHI TAKAS",
                           "BANGLADESHI TAKA",
                           "BANGLADESHITAKAS",
                           "BANGLADESHITAKA",
                           "MYANMAR KYATS", "MYANMAR KYAT",
                           "MYANMARKYATS", "MYANMARKYAT",
                           "BRUNEI DOLLARS", "BRUNEI DOLLAR",
                           "BRUNEIDOLLARS", "BRUNEIDOLLAR",
                           "SRI LANKA RUPEES",
                           "SRI LANKA RUPEE",
                           "SRILANKARUPEES", "SRILANKARUPEE",
                           "PAKISTAN RUPEES",
                           "PAKISTAN RUPEE",
                           "PAKISTANRUPEES", "PAKISTANRUPEE",
                           "SWEDISH KRONAS", "SWEDISH KRONA",
                           "SWEDISHKRONAS", "SWEDISHKRONA",
                           "NORWEGIAN KRONER",
                           "NORWEGIAN KRONE",
                           "NORWEGIANKRONER",
                           "NORWEGIANKRONE",
                           "DANISH KRONER", "DANISH KRONE",
                           "DANISHKRONER", "DANISHKRONE",
                           "KUWAITI DINARS", "KUWAITI DINAR",
                           "KUWAITIDINARS", "KUWAITIDINAR",
                           "BAHRAINI DINARS",
                           "BAHRAINI DINAR",
                           "BAHRAINIDINARS", "BAHRAINIDINAR",
                           "OMANI RIALS", "OMANI RIAL",
                           "OMANIRIALS", "OMANIRIAL",
                           "SAUDI RIYALS", "SAUDI RIYAL",
                           "SAUDIRIYALS", "SAUDIRIYAL",
                           "QATARI RIYALS", "QATARI RIYAL",
                           "QATARIRIYALS", "QATARIRIYAL",
                           "MEXICAN PESOS", "MEXICAN PESO",
                           "MEXICANPESOS", "MEXICANPESO",
                           // Round259：口語名／其餘符號前後綴。
                           "歐羅", "欧罗", "英磅", "澳紙",
                           "澳纸", "加紙", "加纸", "紐紙",
                           "纽纸", "台紙", "台纸", "美鈔",
                           "美钞", "美纸", "日紙", "日纸",
                           "韓紙", "韩纸", "港纸", "₽",
                           "₴", "₸", "₼", "₾", "֏", "₭", "₮",
                           "RENMINBI", "HKDOLLARS", "HKDOLLAR",
                           "USDOLLARS", "USDOLLAR",
                           "YUANS", "YUAN", "YENS", "YEN",
                           "WONS", "WON", "BAHTS", "BAHT",
                           "EUROS", "EURO", "FRANCS",
                           "FRANC", "RINGGITS", "RINGGIT",
                           "RUPEES", "RUPEE", "DIRHAMS",
                           "DIRHAM", "FORINTS", "FORINT",
                           "REAIS", "REAL", "RANDS", "RAND",
                           "RIELS", "RIEL", "TAKAS", "TAKA",
                           "KYATS", "KYAT", "ZLOTYS",
                           "ZLOTY", "KORUNAS", "KORUNA",
                           "LIRAS", "LIRA", "DONG",
                           "PATACAS", "PATACA",
                           "POUNDSSTERLING", "POUNDS STERLING",
                           "HK DOLLARS", "HK DOLLAR",
                           "US DOLLARS", "US DOLLAR", "HK$", "US$", "NT$",
                           "MOP$", "NZ$", "S$", "A$",
                           "C$", "R$", "HKD", "USD",
                           "AUD", "EUR", "JPY", "CNY",
                           "GBP", "KRW", "THB", "TWD",
                           "SGD", "MOP", "VND", "CAD",
                           "NZD", "CHF", "MYR", "PHP",
                           "IDR", "INR", "AED", "KWD",
                           "BHD", "OMR", "SEK", "NOK",
                           "DKK", "PLN", "CZK", "HUF",
                           "TRY", "ZAR", "MXN", "BRL",
                           "SAR", "QAR", "LKR", "PKR",
                           "BDT", "MMK", "KHR", "BND",
                           "RMB", "RM", "RP",
                           "$", "¥", "€",
                           "£", "₫", "₺", "ZŁ", "KČ",
                           "៛", "৳", "₹", "₱", "₩",
                           "฿"] {
                if cleaned.uppercased()
                    .hasPrefix(prefix) {
                    cleaned = String(cleaned
                        .dropFirst(prefix.count))
                    break
                }
            }
            // Round239：數字欄貨幣後綴跟返
            // 前綴（澳元／新加坡元／越南盾／
            // 里拉／福林／雷亞爾／蘭特／
            // 迪拉姆／瑞爾／塔卡／緬元／
            // 汶萊元／盧比／符號形）——以前
            // 「12,800澳元」解唔到，長名排
            // 淨「元」之前唔好剝剩國名。
            // Round243：數字欄中文貨幣後綴
            // 補返美元／日圓／歐元／英鎊／
            // 韓元／泰銖／台幣／令吉／
            // 瑞士法郎／人民幣／克朗／
            // 第納爾／里亞爾／比索長名
            // ——以前「12,800美元」解唔到，
            // 同前綴／Ching 唔一致；長名
            // 排淨「元」之前。
            for suffix in [// Round255：長名後綴排短名之前（12,800 Australian dollars／澳大利亞元）
                           "澳大利亞元", "澳大利亚元", "澳洲元",
                           "加拿大元", "新西蘭元",
                           "新西兰元", "印度尼西亞盾",
                           "印度尼西亚盾", "馬來西亞令吉",
                           "马来西亚令吉", "波蘭茲羅提",
                           "波兰兹罗提", "韓圓", "韩圆",
                           "坡幣", "新加坡币", "港紙",
                           "美紙", "坡紙", "人仔", "臺幣",
                           "AUSTRALIAN DOLLARS", "AUSTRALIAN DOLLAR",
                           "AUSTRALIANDOLLARS",
                           "AUSTRALIANDOLLAR",
                           "HONG KONG DOLLARS",
                           "HONG KONG DOLLAR",
                           "HONGKONGDOLLARS",
                           "HONGKONGDOLLAR",
                           "CANADIAN DOLLARS",
                           "CANADIAN DOLLAR",
                           "CANADIANDOLLARS",
                           "CANADIANDOLLAR",
                           "SINGAPORE DOLLARS",
                           "SINGAPORE DOLLAR",
                           "SINGAPOREDOLLARS",
                           "SINGAPOREDOLLAR",
                           "NEW ZEALAND DOLLARS",
                           "NEW ZEALAND DOLLAR",
                           "NEWZEALANDDOLLARS",
                           "NEWZEALANDDOLLAR",
                           "TAIWAN DOLLARS", "TAIWAN DOLLAR",
                           "TAIWANDOLLARS", "TAIWANDOLLAR",
                           "SOUTH KOREAN WONS",
                           "SOUTH KOREAN WON",
                           "SOUTHKOREANWONS",
                           "SOUTHKOREANWON",
                           "JAPANESE YENS", "JAPANESE YEN",
                           "JAPANESEYENS", "JAPANESEYEN",
                           "CHINESE YUANS", "CHINESE YUAN",
                           "CHINESEYUANS", "CHINESEYUAN",
                           "THAI BAHTS", "THAI BAHT",
                           "THAIBAHTS", "THAIBAHT",
                           "BRITISH POUNDS", "BRITISH POUND",
                           "BRITISHPOUNDS", "BRITISHPOUND",
                           "MACANESE PATACAS",
                           "MACANESE PATACA",
                           "MACANESEPATACAS",
                           "MACANESEPATACA",
                           "VIETNAMESE DONG",
                           "VIETNAMESEDONG",
                           "POLISH ZLOTYS", "POLISH ZLOTY",
                           "POLISHZLOTYS", "POLISHZLOTY",
                           "CZECH KORUNAS", "CZECH KORUNA",
                           "CZECHKORUNAS", "CZECHKORUNA",
                           "HUNGARIAN FORINTS",
                           "HUNGARIAN FORINT",
                           "HUNGARIANFORINTS",
                           "HUNGARIANFORINT",
                           "TURKISH LIRAS", "TURKISH LIRA",
                           "TURKISHLIRAS", "TURKISHLIRA",
                           "SOUTH AFRICAN RANDS",
                           "SOUTH AFRICAN RAND",
                           "SOUTHAFRICANRANDS",
                           "SOUTHAFRICANRAND",
                           "BRAZILIAN REAIS",
                           "BRAZILIAN REAL",
                           "BRAZILIANREAIS", "BRAZILIANREAL",
                           "CAMBODIAN RIELS",
                           "CAMBODIAN RIEL",
                           "CAMBODIANRIELS", "CAMBODIANRIEL",
                           "SWISS FRANCS", "SWISS FRANC",
                           "SWISSFRANCS", "SWISSFRANC",
                           "MALAYSIAN RINGGITS",
                           "MALAYSIAN RINGGIT",
                           "MALAYSIANRINGGITS",
                           "MALAYSIANRINGGIT",
                           "PHILIPPINE PESOS",
                           "PHILIPPINE PESO",
                           "PHILIPPINEPESOS",
                           "PHILIPPINEPESO",
                           "INDONESIAN RUPIAH",
                           "INDONESIANRUPIAH", "RUPIAHS",
                           "RUPIAH", "INDIAN RUPEES",
                           "INDIAN RUPEE", "INDIANRUPEES",
                           "INDIANRUPEE", "UAE DIRHAMS",
                           "UAE DIRHAM", "UAEDIRHAMS",
                           "UAEDIRHAM", "BANGLADESHI TAKAS",
                           "BANGLADESHI TAKA",
                           "BANGLADESHITAKAS",
                           "BANGLADESHITAKA",
                           "MYANMAR KYATS", "MYANMAR KYAT",
                           "MYANMARKYATS", "MYANMARKYAT",
                           "BRUNEI DOLLARS", "BRUNEI DOLLAR",
                           "BRUNEIDOLLARS", "BRUNEIDOLLAR",
                           "SRI LANKA RUPEES",
                           "SRI LANKA RUPEE",
                           "SRILANKARUPEES", "SRILANKARUPEE",
                           "PAKISTAN RUPEES",
                           "PAKISTAN RUPEE",
                           "PAKISTANRUPEES", "PAKISTANRUPEE",
                           "SWEDISH KRONAS", "SWEDISH KRONA",
                           "SWEDISHKRONAS", "SWEDISHKRONA",
                           "NORWEGIAN KRONER",
                           "NORWEGIAN KRONE",
                           "NORWEGIANKRONER",
                           "NORWEGIANKRONE",
                           "DANISH KRONER", "DANISH KRONE",
                           "DANISHKRONER", "DANISHKRONE",
                           "KUWAITI DINARS", "KUWAITI DINAR",
                           "KUWAITIDINARS", "KUWAITIDINAR",
                           "BAHRAINI DINARS",
                           "BAHRAINI DINAR",
                           "BAHRAINIDINARS", "BAHRAINIDINAR",
                           "OMANI RIALS", "OMANI RIAL",
                           "OMANIRIALS", "OMANIRIAL",
                           "SAUDI RIYALS", "SAUDI RIYAL",
                           "SAUDIRIYALS", "SAUDIRIYAL",
                           "QATARI RIYALS", "QATARI RIYAL",
                           "QATARIRIYALS", "QATARIRIYAL",
                           "MEXICAN PESOS", "MEXICAN PESO",
                           "MEXICANPESOS", "MEXICANPESO",
                           // Round259：口語名／其餘符號前後綴。
                           "歐羅", "欧罗", "英磅", "澳紙",
                           "澳纸", "加紙", "加纸", "紐紙",
                           "纽纸", "台紙", "台纸", "美鈔",
                           "美钞", "美纸", "日紙", "日纸",
                           "韓紙", "韩纸", "港纸", "₽",
                           "₴", "₸", "₼", "₾", "֏", "₭", "₮",
                           "瑞典克朗", "挪威克朗",
                           "丹麥克朗", "丹麦克朗",
                           "捷克克朗", "科威特第納爾",
                           "巴林第納爾", "阿曼里亞爾",
                           "沙特里亞爾", "卡塔爾里亞爾",
                           "墨西哥比索", "瑞士法郎",
                           // Round247：簡體貨幣名後綴
                           // 同前綴一把尺，排淨「元」前。
                           "斯里兰卡卢比", "巴基斯坦卢比",
                           "印度卢比", "菲律宾比索",
                           "柬埔寨瑞尔", "孟加拉塔卡",
                           "阿联酋迪拉姆", "匈牙利福林",
                           "巴西雷亚尔", "南非兰特",
                           "土耳其里拉", "捷克克朗",
                           "科威特第纳尔", "巴林第纳尔",
                           "阿曼里亚尔", "沙特里亚尔",
                           "卡塔尔里亚尔", "墨西哥比索",
                           "澳门币", "澳门元",
                           "缅甸元", "汶莱元",
                           "文莱元", "瑞尔", "雷亚尔",
                           "兰特", "兹罗提", "缅元",
                           "缅币", "汶币", "纽元",
                           "日圆", "韩币", "泰币",
                           "人民幣", "人民币",
                           "美元", "美金", "日圓",
                           "日元", "日幣", "歐元",
                           "欧元", "英鎊", "英镑",
                           "韓元", "韩元", "泰銖",
                           "泰铢", "台幣", "台币",
                           "令吉", "斯里蘭卡盧比",
                           "巴基斯坦盧比", "印度盧比",
                           "菲律賓比索", "柬埔寨瑞爾",
                           "孟加拉塔卡", "阿聯酋迪拉姆",
                           "匈牙利福林", "巴西雷亞爾",
                           "南非蘭特", "土耳其里拉",
                           "新加坡元", "新加坡幣",
                           "澳門幣", "澳門元", "新台幣", "新台币",
                           "越南盾", "印尼盾", "緬甸元",
                           "汶萊元", "文萊元", "瑞爾",
                           "塔卡", "迪拉姆", "福林",
                           "雷亞爾", "蘭特", "里拉",
                           "茲羅提", "盧比", "卢比",
                           "緬元", "緬幣", "汶幣",
                           "澳元", "加元", "紐元",
                           "港幣", "港币", "港元",
                           "HKD", "USD", "AUD", "EUR", "JPY", "CNY",
                           "GBP", "KRW", "THB", "TWD",
                           "SGD", "MOP", "VND", "CAD",
                           "NZD", "CHF", "MYR", "PHP",
                           "IDR", "INR", "AED", "KWD",
                           "BHD", "OMR", "SEK", "NOK",
                           "DKK", "PLN", "CZK", "HUF",
                           "TRY", "ZAR", "MXN", "BRL",
                           "SAR", "QAR", "LKR", "PKR",
                           "BDT", "MMK", "KHR", "BND",
                           "RMB", "RENMINBI", "HKDOLLARS", "HKDOLLAR",
                           "USDOLLARS", "USDOLLAR",
                           "YUANS", "YUAN", "YENS", "YEN",
                           "WONS", "WON", "BAHTS", "BAHT",
                           "EUROS", "EURO", "FRANCS",
                           "FRANC", "RINGGITS", "RINGGIT",
                           "RUPEES", "RUPEE", "DIRHAMS",
                           "DIRHAM", "FORINTS", "FORINT",
                           "REAIS", "REAL", "RANDS", "RAND",
                           "RIELS", "RIEL", "TAKAS", "TAKA",
                           "KYATS", "KYAT", "ZLOTYS",
                           "ZLOTY", "KORUNAS", "KORUNA",
                           "LIRAS", "LIRA", "DONG",
                           "PATACAS", "PATACA",
                           "POUNDSSTERLING", "POUNDS STERLING",
                           "HK DOLLARS", "HK DOLLAR",
                           "US DOLLARS", "US DOLLAR", 
                           "MOP$", "NZ$",
                           "HK$", "US$", "NT$", "S$",
                           "A$", "C$", "R$",
                           // Round251：數字欄貨幣後綴
                           // 補返 RM／Rp／zł／Kč／$
                           // （前綴一早認）以前
                           // 「12800RM」解唔到成份拒絕
                           // ／lossy 丟棄；$ 排 HK$ 等
                           // 之後唔好淨剝尾符號。
                           "RM", "RP", "ZŁ", "KČ", "$",
                           "₫", "₺",
                           "៛", "৳", "₹", "₱", "₩",
                           "฿", "€", "£", "¥", "元"] {
                if cleaned.uppercased()
                    .hasSuffix(suffix) {
                    cleaned = String(cleaned
                        .dropLast(suffix.count))
                    break
                }
            }
            // Round195：貨幣標記喺括號外面嘅會計負數
            // （"HK$(12,800)"／"(1,280)元"，試算表格式；
            // 月結單 amountValue 一早認 HK$(128)）以前
            // 括號檢查喺剝貨幣標記之前，剝完剩 "(12,800)"
            // Int／Double 都解唔到，成份備份拒絕、交易
            // 全部還原唔到。剝完前後綴再驗一次括號；
            // 雙括號／非整數照舊 throw 唔估。
            cleaned = cleaned.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if cleaned.hasPrefix("(")
                && cleaned.hasSuffix(")")
                && cleaned.count > 2 {
                parenthesizedNegative = true
                cleaned = String(cleaned.dropFirst()
                    .dropLast())
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
            }
            var trimmed = cleaned.filter {
                !$0.isWhitespace && $0 != ","
                    && $0 != "，"
            }
            // Round187：尾隨負號（見上）。
            if trimmed.hasSuffix("-"), trimmed.count > 1 {
                trailingNegative = true
                trimmed = String(trimmed.dropLast())
            }
            if let int = Int(trimmed) {
                value = parenthesizedNegative
                    || trailingNegative || debitNegative
                    ? -abs(int) : int
                return
            }
            if let double = Double(trimmed),
               double.isFinite, double == double.rounded(),
               double >= Double(Int.min),
               double < Double(Int.max) {
                let intValue = Int(double)
                value = parenthesizedNegative
                    || trailingNegative || debitNegative
                    ? -abs(intValue) : intValue
                return
            }
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Non-integer minor amount")
    }
}

struct TransactionBackup: Codable {
    var createdAt: Date
    var amountMinor: Int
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
    var statusRaw: String
    var accountName: String
    var note: String
    var ledgerName: String
    var customCategoryName: String
    var splitInfo: String
    var cashbackMinor: Int
    var tags: String = ""
    /// v4.1.6：轉賬目的地戶口（Models.swift 嘅 LedgerTransaction.destinationAccount）。
    var destinationAccount: String = ""
    /// v4.1.11：匯入原檔港幣金額，舊備份冇呢欄就當 0。
    var hkdMinor: Int? = nil
    var isTrashed: Bool = false
    var trashedAt: Date? = nil
    /// AI 分類建議（舊備份冇呢欄就當空）。
    var aiSuggestedCategoryRaw: String = ""
    /// 收據相片唔入 JSON backup：CodingKeys 刻意唔包佢，encode / decode 都會略過。
    var receiptPhotoData: Data? = nil

    enum CodingKeys: String, CodingKey {
        case createdAt
        case amountMinor
        case currencyCode
        case directionRaw
        case merchant
        case categoryRaw
        case cardLast4
        case sender
        case rawMessage
        case fingerprint
        case needsReview
        case sourceRaw
        case statusRaw
        case accountName
        case note
        case ledgerName
        case customCategoryName
        case splitInfo
        case cashbackMinor
        case tags
        case destinationAccount
        case hkdMinor
        case isTrashed
        case trashedAt
        case aiSuggestedCategoryRaw
    }
}

// 舊備份缺後加欄位（tags／destinationAccount／isTrashed 等）都要還原到：
// synthesized Decodable 唔用 property default，缺一欄成個檔解碼失敗。
extension TransactionBackup {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Overnight round59：其他工具／手改 JSON 將金額
        // 寫成 12800.0（Double）以前 Int 解碼失敗成份
        // 備份拒絕；整數值 Double 照收，非整數／超範圍
        // 照舊拒絕，唔估數。
        func decodeMinor(_ key: CodingKeys) throws -> Int? {
            // Overnight round69 fuzz5：字串整數（"12800"）
            // 同 12800.0 一樣照收（BackupFlexibleMinor）；
            // 非整數照舊 throw 成份拒絕。
            try container.decodeIfPresent(
                BackupFlexibleMinor.self, forKey: key)?.value
        }
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        guard let decodedAmount = try decodeMinor(.amountMinor) else {
            throw DecodingError.keyNotFound(
                CodingKeys.amountMinor,
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "amountMinor missing"))
        }
        amountMinor = decodedAmount
        // Overnight round79 fuzz6：字串欄寫成數字
        // （cardLast4 1234 最常見）、bool 寫成
        // "true"／1／「是」、tags 寫成 JSON array
        // （["旅行"]，唔係編碼字串）以前一欄唔啱成份
        // 備份拒絕，交易全部還原唔到。
        func decodeText(_ key: CodingKeys) throws -> String? {
            try container.decodeIfPresent(
                BackupFlexibleString.self, forKey: key)?.value
        }
        func decodeBool(_ key: CodingKeys) throws -> Bool? {
            try container.decodeIfPresent(
                BackupFlexibleBool.self, forKey: key)?.value
        }
        currencyCode = try decodeText(.currencyCode) ?? "HKD"
        directionRaw = try decodeText(.directionRaw) ?? "expense"
        merchant = try decodeText(.merchant) ?? ""
        categoryRaw = try decodeText(.categoryRaw) ?? "其他"
        cardLast4 = try decodeText(.cardLast4)
        sender = try decodeText(.sender)
        rawMessage = try decodeText(.rawMessage)
        // Round163：fingerprint 欄缺失／null 以前俾隨機
        // UUID——同一份備份還原兩次，嗰筆每次都係新身份
        // 重複入帳（空字串一早行 Round147 內容衍生指紋，
        // 缺欄反而漏咗）。缺欄當空，衍生身份同一把尺，
        // 再還原 multiset 照擋、標籤掛得返。
        fingerprint = try decodeText(.fingerprint) ?? ""
        needsReview = try decodeBool(.needsReview) ?? false
        sourceRaw = try decodeText(.sourceRaw) ?? "manual"
        statusRaw = try decodeText(.statusRaw) ?? "confirmed"
        accountName = try decodeText(.accountName) ?? "現金"
        note = try decodeText(.note) ?? ""
        ledgerName = try decodeText(.ledgerName) ?? "個人"
        customCategoryName = try decodeText(.customCategoryName) ?? ""
        splitInfo = try decodeText(.splitInfo) ?? ""
        cashbackMinor = try decodeMinor(.cashbackMinor) ?? 0
        if let tagText = try? decodeText(.tags) {
            tags = tagText ?? ""
        } else if let tagList = try container.decodeIfPresent(
            [BackupFlexibleString].self, forKey: .tags) {
            let values = tagList.map { $0.value }
            tags = (try? JSONEncoder().encode(values)).flatMap {
                String(data: $0, encoding: .utf8)
            } ?? ""
        } else {
            tags = ""
        }
        destinationAccount = try decodeText(.destinationAccount) ?? ""
        hkdMinor = try decodeMinor(.hkdMinor)
        isTrashed = try decodeBool(.isTrashed) ?? false
        // Round167：trashedAt 只係垃圾桶保留期資訊——
        // 寫爛咗（其他工具寫 bool／垃圾字串）以前
        // decodeIfPresent throw，成份備份拒絕、交易
        // 全部還原唔到，同 exportedAt lossy 同一道理。
        // 解唔到當冇時間，還原嗰邊 isTrashed 嗰筆會用
        // 還原時刻起計保留期，唔會即刻俾永久刪除。
        trashedAt = (try? container.decodeIfPresent(
            Date.self, forKey: .trashedAt)) ?? nil
        aiSuggestedCategoryRaw = try decodeText(.aiSuggestedCategoryRaw) ?? ""
        receiptPhotoData = nil
    }
}

/// Round23：偏好設定（顯示／通知／功能開關）。全部 optional：
/// 舊備份冇呢嚿就 nil，還原唔掂現有設定。只喺覆寫還原套用——
/// 合併（家庭共享）唔應該改埋對方部機嘅顯示同通知偏好。
/// 刻意唔包 faceIDEnabled（保安設定唔可以俾匯入檔案靜靜雞開）
/// 同 appLanguage（合併／覆寫都唔好突然轉走介面語言）。
struct BackupPreferences: Codable, Equatable {
    var displayCurrency: String? = nil
    var hideBalances: Bool? = nil
    var dateFormat: String? = nil
    var showTransactionTime: Bool? = nil
    var appearance: String? = nil
    var notificationsEnabled: Bool? = nil
    var captureNotificationsEnabled: Bool? = nil
    var overBudgetAlertsEnabled: Bool? = nil
    var featureTagsEnabled: Bool? = nil
    var featureNotesEnabled: Bool? = nil
    var featureDailyNotesEnabled: Bool? = nil
    var featureCalendarEnabled: Bool? = nil
    var featureBudgetEnabled: Bool? = nil
    var featureSubscriptionsEnabled: Bool? = nil
    var aiAutoClassifyEnabled: Bool? = nil
    var subscriptionReminderEnabled: Bool? = nil
    /// Round3：每月分類預算（分類 rawValue → 港幣）。nil = 未儲存過
    /// ／舊備份，還原唔掂；空 dict = 用戶清空咗，覆寫還原照清。
    var categoryBudgetsHKD: [String: Double]? = nil

    enum CodingKeys: String, CodingKey {
        case displayCurrency, hideBalances, dateFormat
        case showTransactionTime, appearance
        case notificationsEnabled, captureNotificationsEnabled
        case overBudgetAlertsEnabled, featureTagsEnabled
        case featureNotesEnabled, featureDailyNotesEnabled
        case featureCalendarEnabled, featureBudgetEnabled
        case featureSubscriptionsEnabled, aiAutoClassifyEnabled
        case subscriptionReminderEnabled, categoryBudgetsHKD
    }

    static func current() -> BackupPreferences {
        BackupPreferences(
            displayCurrency: FeatureStore.displayCurrency,
            hideBalances: FeatureStore.hideBalances,
            dateFormat: FeatureStore.dateFormat,
            showTransactionTime: FeatureStore.showTransactionTime,
            appearance: FeatureStore.appearance,
            notificationsEnabled: FeatureStore.notificationsEnabled,
            captureNotificationsEnabled: FeatureStore.captureNotificationsEnabled,
            overBudgetAlertsEnabled: FeatureStore.overBudgetAlertsEnabled,
            featureTagsEnabled: FeatureStore.featureTagsEnabled,
            featureNotesEnabled: FeatureStore.featureNotesEnabled,
            featureDailyNotesEnabled: FeatureStore.featureDailyNotesEnabled,
            featureCalendarEnabled: FeatureStore.featureCalendarEnabled,
            featureBudgetEnabled: FeatureStore.featureBudgetEnabled,
            featureSubscriptionsEnabled: FeatureStore.featureSubscriptionsEnabled,
            aiAutoClassifyEnabled: FeatureStore.aiAutoClassifyEnabled,
            subscriptionReminderEnabled: SubscriptionRadarStore.reminderEnabled,
            categoryBudgetsHKD: CategoryBudgetStore.storedBudgets())
    }

    /// 覆寫還原套用。字串值做白名單，唔俾損壞／偽造備份寫入
    /// Picker 認唔到嘅值令設定頁空白。
    func apply() {
        // Round64：顯示貨幣做白名單＋正規化，唔俾損壞備份寫入
        // "XXX"／" jpy " 令 Picker 空白、換算當 1.0。
        if let displayCurrency = displayCurrency {
            // Overnight round79 fuzz6：顯示貨幣變體
            // （全形「ＪＰＹ」／「HK$」／「港幣」／
            // 「S$」）以前白名單對唔上靜靜雞丟棄，還原
            // 完顯示貨幣唔跟備份；經 Ching 正規化先查
            // 白名單，未知代碼照舊丟棄保留現值。
            let code = ChingCSVImporter
                .normalizedCurrencyCode(displayCurrency)
            if FeatureStore.fallbackExchangeRates[code] != nil {
                FeatureStore.displayCurrency = code
            }
        }
        if let hideBalances = hideBalances {
            FeatureStore.hideBalances = hideBalances
            // Round140：還原開「隱藏結餘」同設定頁開掣
            // 同一把尺——清走通知中心含金額嘅舊通知。
            // 以前淨係設定頁 toggle 清，備份還原開咗
            // 隱藏，鎖屏仲留住還原前嘅金額通知。
            if hideBalances {
                NotificationHelper
                    .clearDeliveredAmountNotifications()
            }
        }
        if let dateFormat = dateFormat,
           SettingsValuePolicy.isRecognizedDateFormat(dateFormat) {
            // Overnight round47：變體（"slash_ymd"／" SLASH-DMY "）
            // 正規化照套用，同 displayCurrency 一致；以前靜靜
            // 丟棄，還原完日期格式無啦啦唔跟備份。真怪值照舊
            // 白名單丟棄，唔好覆寫現有設定做 default。
            FeatureStore.dateFormat =
                SettingsValuePolicy.canonicalDateFormat(dateFormat)
        }
        if let showTransactionTime = showTransactionTime {
            FeatureStore.showTransactionTime = showTransactionTime
        }
        if let appearance = appearance,
           SettingsValuePolicy.isRecognizedAppearance(appearance) {
            // Overnight round47：同上，"Light" 變體照套用，
            // 真怪值白名單丟棄保留現有外觀。
            FeatureStore.appearance =
                SettingsValuePolicy.canonicalAppearance(appearance)
        }
        if let notificationsEnabled = notificationsEnabled {
            FeatureStore.notificationsEnabled = notificationsEnabled
        }
        if let captureNotificationsEnabled = captureNotificationsEnabled {
            FeatureStore.captureNotificationsEnabled = captureNotificationsEnabled
        }
        if let overBudgetAlertsEnabled = overBudgetAlertsEnabled {
            FeatureStore.overBudgetAlertsEnabled = overBudgetAlertsEnabled
        }
        if let featureTagsEnabled = featureTagsEnabled {
            FeatureStore.featureTagsEnabled = featureTagsEnabled
        }
        if let featureNotesEnabled = featureNotesEnabled {
            FeatureStore.featureNotesEnabled = featureNotesEnabled
        }
        if let featureDailyNotesEnabled = featureDailyNotesEnabled {
            FeatureStore.featureDailyNotesEnabled = featureDailyNotesEnabled
        }
        if let featureCalendarEnabled = featureCalendarEnabled {
            FeatureStore.featureCalendarEnabled = featureCalendarEnabled
        }
        if let featureBudgetEnabled = featureBudgetEnabled {
            FeatureStore.featureBudgetEnabled = featureBudgetEnabled
        }
        if let featureSubscriptionsEnabled = featureSubscriptionsEnabled {
            FeatureStore.featureSubscriptionsEnabled = featureSubscriptionsEnabled
        }
        if let aiAutoClassifyEnabled = aiAutoClassifyEnabled {
            FeatureStore.aiAutoClassifyEnabled = aiAutoClassifyEnabled
        }
        if let subscriptionReminderEnabled = subscriptionReminderEnabled {
            SubscriptionRadarStore.reminderEnabled = subscriptionReminderEnabled
        }
        if let categoryBudgetsHKD = categoryBudgetsHKD {
            // save 內部消毒：未知分類／負數／inf 丟棄，封頂。
            CategoryBudgetStore.save(categoryBudgetsHKD)
        }
    }
}

// Overnight round79 fuzz6：偏好設定一欄型別寫法唔同
// （hideBalances "true"、categoryBudgets 值 "1000"）
// 以前成嚿 preferences lossy 丟棄，全部偏好還原唔到。
// Round143 fuzz：逐欄 lossy——一欄垃圾值（hideBalances
// "maybe"、categoryBudgets 一格 true）以前仍然 throw，
// 成嚿 preferences 俾 LedgerBackupFile 嘅 lossy 丟棄，
// 其他好欄（顯示貨幣／功能開關）一齊還原唔到。而家
// 壞欄當冇寫（還原唔掂現有值），好欄照還原；
// categoryBudgets 逐格丟壞值。hideBalances 有寫但
// 解唔到就 fail-closed 當 true（同 widget snapshotBool
// 一把尺：遮唔遮唔肯定嗰陣遮住先，唔好還原完金額
// 無啦啦現返身）。
extension BackupPreferences {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            (try? container.decodeIfPresent(
                BackupFlexibleString.self, forKey: key))??.value
        }
        func bool(_ key: CodingKeys) -> Bool? {
            (try? container.decodeIfPresent(
                BackupFlexibleBool.self, forKey: key))??.value
        }
        displayCurrency = text(.displayCurrency)
        if let decoded = bool(.hideBalances) {
            hideBalances = decoded
        } else if container.contains(.hideBalances),
                  (try? container.decodeNil(
                    forKey: .hideBalances)) != true {
            hideBalances = true
        } else {
            hideBalances = nil
        }
        dateFormat = text(.dateFormat)
        showTransactionTime = bool(.showTransactionTime)
        appearance = text(.appearance)
        notificationsEnabled = bool(.notificationsEnabled)
        captureNotificationsEnabled = bool(
            .captureNotificationsEnabled)
        overBudgetAlertsEnabled = bool(
            .overBudgetAlertsEnabled)
        featureTagsEnabled = bool(.featureTagsEnabled)
        featureNotesEnabled = bool(.featureNotesEnabled)
        featureDailyNotesEnabled = bool(
            .featureDailyNotesEnabled)
        featureCalendarEnabled = bool(.featureCalendarEnabled)
        featureBudgetEnabled = bool(.featureBudgetEnabled)
        featureSubscriptionsEnabled = bool(
            .featureSubscriptionsEnabled)
        aiAutoClassifyEnabled = bool(.aiAutoClassifyEnabled)
        subscriptionReminderEnabled = bool(
            .subscriptionReminderEnabled)
        categoryBudgetsHKD = (try? container.decodeIfPresent(
            [String: BackupLossyFlexibleDouble].self,
            forKey: .categoryBudgetsHKD))??.compactMapValues {
                $0.value
            }
    }
}

/// Round143 fuzz：categoryBudgets 逐格 lossy 包裝——
// 一格垃圾值唔好令成個 dict（連成嚿 preferences）
// 解碼失敗。
private struct BackupLossyFlexibleDouble: Decodable {
    var value: Double?

    init(from decoder: Decoder) throws {
        value = try? BackupFlexibleDouble(from: decoder).value
    }
}

extension LedgerBackupFile {
    enum CodingKeys: String, CodingKey {
        case version, exportedAt, transactions, openingBalances
        case customCategories, recurringRules, cardRules, savingsGoals, ledgers
        // Round8：customAccounts 以前唔喺 CodingKeys，encode/decode 都略過，
        // 還原永遠攞唔返自訂戶口，overwrite 仲會將現有戶口清成空陣列。
        case customAccounts
        // Round23：以下全部要入 CodingKeys，唔係 encode 會靜靜雞略過
        // （Round8 customAccounts 同一類 bug）。
        case learnedMerchantMap, cardAccountMap, allTags
        case monthlyBudgetHKD, monthlyNotes
        case trustedMerchants, autoConfirmThresholdHKD, anomalyThresholdHKD
        case exchangeRates
        case subscriptionIgnoredKeys, subscriptionHiddenReminderKeys
        case subscriptionExpiryDates, cardRemindDays, cardRemindDaysList, cardPaidCycles
        case recurringRuleFrequency, preferences
        // Area A audit：隱藏戶口／結餘重置周期以前唔喺
        // CodingKeys，備份還原完隱藏嘅戶口全部現返身、
        // 重置設定唔見晒，淨資產即刻變另一個數。
        case hiddenAccounts, accountResetSchedules
        // Round139：匯出範圍。舊備份冇呢欄 = 完整備份
        // （allLedgers 語意照舊）；currentLedger = 單帳本
        // 共享檔，還原嗰陣設定只合併唔覆寫（見 restore）。
        case exportScope
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Overnight round59：exportedAt 只係資訊欄、還原
        // 唔用——寫爛咗（其他工具格式）以前成份備份
        // 解碼失敗，交易都還原唔到。Round23 可選設定
        // 欄同理：一欄型別寫錯（例如 monthlyBudgetHKD
        // 寫成字串）當冇嗰欄（還原保留現有值），唔好
        // 成份拒絕。核心欄（transactions／規則清單等）
        // 照舊嚴格，寫錯成份拒絕唔清設定。
        func lossy<T: Decodable>(
            _ type: T.Type, _ key: CodingKeys) -> T? {
            (try? container.decodeIfPresent(type, forKey: key)) ?? nil
        }
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        exportedAt = lossy(Date.self, .exportedAt)
            ?? Date(timeIntervalSince1970: 0)
        transactions = try container.decodeIfPresent([TransactionBackup].self, forKey: .transactions) ?? []
        // Overnight round69 fuzz5：期初結餘整數寫法容忍
        // 12800.0／"12800"（同交易金額一致），一格寫法
        // 唔同唔好成份備份拒絕；非整數照舊 throw。
        // v4.1.157 area C：記低核心欄實際有冇出現（見
        // presentCoreFields）——缺欄／null 同真空值分開，
        // 覆寫還原缺欄保留現有，唔成份清走。
        let decodedOpeningBalances = try container.decodeIfPresent(
            [String: BackupFlexibleMinor].self,
            forKey: .openingBalances)?
            .mapValues { $0.value }
        openingBalances = decodedOpeningBalances ?? [:]
        let decodedCustomCategories = try container
            .decodeIfPresent([CustomCategory].self,
                             forKey: .customCategories)
        customCategories = decodedCustomCategories ?? []
        let decodedRecurringRules = try container
            .decodeIfPresent([RecurringRule].self,
                             forKey: .recurringRules)
        recurringRules = decodedRecurringRules ?? []
        let decodedCardRules = try container
            .decodeIfPresent([CardRule].self, forKey: .cardRules)
        cardRules = decodedCardRules ?? []
        let decodedSavingsGoals = try container
            .decodeIfPresent([SavingsGoal].self,
                             forKey: .savingsGoals)
        savingsGoals = decodedSavingsGoals ?? []
        presentCoreFields = []
        if decodedOpeningBalances != nil {
            presentCoreFields.insert("openingBalances")
        }
        if decodedCustomCategories != nil {
            presentCoreFields.insert("customCategories")
        }
        if decodedRecurringRules != nil {
            presentCoreFields.insert("recurringRules")
        }
        if decodedCardRules != nil {
            presentCoreFields.insert("cardRules")
        }
        if decodedSavingsGoals != nil {
            presentCoreFields.insert("savingsGoals")
        }
        // Overnight round79 fuzz6：清單／對應表元素型別
        // 變體（ledgers [123]、預算 "1000"、匯率 "7.8"、
        // 提醒日數 "3"）以前成份拒絕或者成欄 lossy
        // 丟棄；同交易欄同一把尺。
        ledgers = try container.decodeIfPresent(
            [BackupFlexibleString].self, forKey: .ledgers)?
            .map { $0.value } ?? []
        // 舊備份冇 customAccounts 就保持 nil，overwrite 嗰陣唔好清走現有戶口。
        customAccounts = lossy(
            [BackupFlexibleString].self, .customAccounts)?
            .map { $0.value }
        // Round23：新欄位全部 decodeIfPresent，舊備份冇就 nil，
        // 還原嗰陣保留現有值，唔清走。
        learnedMerchantMap = lossy(
            [String: BackupFlexibleString].self,
            .learnedMerchantMap)?.mapValues { $0.value }
        cardAccountMap = lossy(
            [String: BackupFlexibleString].self,
            .cardAccountMap)?.mapValues { $0.value }
        allTags = lossy([BackupFlexibleString].self, .allTags)?
            .map { $0.value }
        monthlyBudgetHKD = lossy(
            BackupFlexibleDouble.self, .monthlyBudgetHKD)?.value
        monthlyNotes = lossy(
            [String: BackupFlexibleString].self,
            .monthlyNotes)?.mapValues { $0.value }
        trustedMerchants = lossy(
            [BackupFlexibleString].self, .trustedMerchants)?
            .map { $0.value }
        autoConfirmThresholdHKD = lossy(
            BackupFlexibleDouble.self,
            .autoConfirmThresholdHKD)?.value
        anomalyThresholdHKD = lossy(
            BackupFlexibleDouble.self,
            .anomalyThresholdHKD)?.value
        exchangeRates = lossy(
            [String: BackupFlexibleDouble].self,
            .exchangeRates)?.mapValues { $0.value }
        subscriptionIgnoredKeys = lossy(
            [BackupFlexibleString].self,
            .subscriptionIgnoredKeys)?.map { $0.value }
        subscriptionHiddenReminderKeys = lossy(
            [BackupFlexibleString].self,
            .subscriptionHiddenReminderKeys)?.map { $0.value }
        subscriptionExpiryDates = lossy(
            [String: BackupFlexibleDouble].self,
            .subscriptionExpiryDates)?.mapValues { $0.value }
        cardRemindDays = lossy(
            [String: BackupFlexibleMinor].self,
            .cardRemindDays)?.mapValues { $0.value }
        // Round6：多提醒日數 sidecar，舊備份冇就 nil（fallback 舊單值）。
        cardRemindDaysList = lossy(
            [String: [BackupFlexibleMinor]].self,
            .cardRemindDaysList)?.mapValues {
                $0.map { $0.value }
            }
        cardPaidCycles = lossy(
            [BackupFlexibleString].self, .cardPaidCycles)?
            .map { $0.value }
        recurringRuleFrequency = lossy(
            [String: BackupFlexibleString].self,
            .recurringRuleFrequency)?.mapValues { $0.value }
        preferences = lossy(BackupPreferences.self, .preferences)
        // 舊備份冇呢兩欄就 nil，還原保留現有值唔清走。
        hiddenAccounts = lossy(
            [BackupFlexibleString].self, .hiddenAccounts)?
            .map { $0.value }
        accountResetSchedules = lossy(
            [String: BackupFlexibleString].self,
            .accountResetSchedules)?.mapValues { $0.value }
        exportScope = lossy(
            BackupFlexibleString.self, .exportScope)?.value
    }
}

struct LedgerBackupFile: Codable {
    var version: Int = 4
    var exportedAt: Date = Date()
    var transactions: [TransactionBackup]
    var openingBalances: [String: Int]
    var customCategories: [CustomCategory]
    var recurringRules: [RecurringRule]
    var cardRules: [CardRule]
    var savingsGoals: [SavingsGoal]
    var ledgers: [String]
    var customAccounts: [String]? = nil
    // Round23 匯出完整性：以下全部係用戶自己建立／調校嘅數據，
    // 以前備份冇包，換機還原會唔見晒（商戶學習規則、卡戶口對應、
    // 標籤清單、月預算、每月備註、信任商戶、自訂匯率、訂閱／
    // 還款提醒 sidecar、偏好設定）。全部 optional：舊備份冇呢啲
    // 欄就 nil，還原保留現有值；新備份俾舊版 app 讀，舊 decoder
    // 忽略未知欄位照還原核心數據，所以唔使升 version。
    var learnedMerchantMap: [String: String]? = nil
    var cardAccountMap: [String: String]? = nil
    var allTags: [String]? = nil
    var monthlyBudgetHKD: Double? = nil
    /// 每月備註：key 係 yyyy-MM（UserDefaults monthlyNote-* 嘅尾段）。
    var monthlyNotes: [String: String]? = nil
    var trustedMerchants: [String]? = nil
    var autoConfirmThresholdHKD: Double? = nil
    var anomalyThresholdHKD: Double? = nil
    /// 只匯出用戶儲存過嘅匯率表；未儲存過就 nil，唔將後備匯率
    /// 寫死入備份令還原後匯率永遠停喺匯出嗰日。
    var exchangeRates: [String: Double]? = nil
    var subscriptionIgnoredKeys: [String]? = nil
    var subscriptionHiddenReminderKeys: [String]? = nil
    var subscriptionExpiryDates: [String: Double]? = nil
    var cardRemindDays: [String: Int]? = nil
    /// Round6：每張卡多個提前提醒日數。舊版 app 讀新備份會忽略
    /// 呢欄，照用 cardRemindDays（最早提醒）還原，唔使升 version。
    var cardRemindDaysList: [String: [Int]]? = nil
    var cardPaidCycles: [String]? = nil
    var recurringRuleFrequency: [String: String]? = nil
    var preferences: BackupPreferences? = nil
    /// Area A audit：隱藏戶口清單＋每戶口結餘重置周期
    /// （daily／monthly／yearly）。Optional 同 Round23
    /// 新欄同一語意：舊備份 nil 保留現有，新備份俾舊版
    /// app 讀會忽略未知欄，唔使升 version。
    var hiddenAccounts: [String]? = nil
    var accountResetSchedules: [String: String]? = nil
    /// Round139：匯出範圍（BackupExportScope rawValue）。
    /// nil = 舊版備份，當完整備份處理，語意不變；
    /// "currentLedger" = 單帳本共享檔——匯出嗰陣全局設定
    /// 已剝走，還原嗰陣就算檔案夾帶全局設定（偽造／舊工具
    /// 寫入）都忽略，設定只合併唔覆寫，唔可以俾一份
    /// 共享檔清走接收者嘅期初結餘／規則／預算／備註。
    /// 舊版 app 讀新備份會忽略未知欄，照還原交易，唔使
    /// 升 version。
    var exportScope: String? = nil

    /// 係咪單帳本共享檔。容忍手改／其他工具嘅寫法變體
    /// （大小寫、連字號、singleLedger）；認唔到嘅值當
    /// 完整備份（舊語意），唔估。
    var isSingleLedgerScope: Bool {
        guard let exportScope = exportScope else { return false }
        let compact = exportScope
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .filter { $0.isLetter }
        return compact == "currentledger"
            || compact == "singleledger"
    }
    /// v4.1.157 area C：核心設定欄（期初結餘／自訂分類／
    /// 定期規則／卡規則／儲蓄目標）喺備份檔入面實際有
    /// 冇出現。呢幾欄非 optional，缺欄解碼跌返空值，
    /// 以前同「用戶真係清空咗」分唔開，舊版／手改備份
    /// 覆寫還原會將現有設定成份清走（同 customAccounts
    /// ／Round23 新欄「冇欄保留現有」唔一致）。唔入
    /// CodingKeys，唔會寫入備份檔；程式砌嘅備份預設
    /// 空 set，還原路徑只經 decode，唔受影響。
    var presentCoreFields: Set<String> = []
}

/// v4.1.6：還原模式。merge = 交易去重插入＋單調同步（確認／
/// 刪除／分帳）、設定只合併唔覆寫；overwrite = 設定無條件覆寫，
/// 同指紋交易全欄用備份值取代（編輯／取消刪除／退回待確認都
/// 同步），但備份以外嘅交易唔刪——單帳本備份覆寫唔可以刪走
/// 其他帳本嘅交易。
enum BackupRestoreMode {
    case merge
    case overwrite
}

struct BackupPreview194 {
    var transactionCount: Int
    var trashedCount: Int
    var exportedAt: Date?
    var version: Int
    var isSingleLedgerScope: Bool
}

enum BackupHelper {
    /// v4.1.194 (r687)：還原確認前先驗證＋預覽。exportedAt
    /// 解唔到跌 epoch 0 當未知日期，唔好顯示 1970。單帳本檔
    /// 筆數跟還原實際範圍（宣告帳本）計。
    static func preview(data: Data) -> BackupPreview194? {
        guard let backup = decodeBackupFile(data: data),
              backup.version >= 1,
              backup.version <= supportedBackupVersion,
              backup.transactions.count <= maxBackupTransactions else {
            return nil
        }
        var items = backup.transactions
        if backup.isSingleLedgerScope {
            let declared = backup.ledgers.filter {
                !FeatureStore.normalizedLedgerName($0).isEmpty
            }
            items = items.filter { item in
                declared.contains {
                    FeatureStore.ledgerMatches(item.ledgerName, $0)
                }
            }
        }
        let exported = backup.exportedAt.timeIntervalSince1970 > 0
            ? backup.exportedAt : nil
        return BackupPreview194(
            transactionCount: items.count,
            trashedCount: items.filter { $0.isTrashed }.count,
            exportedAt: exported,
            version: backup.version,
            isSingleLedgerScope: backup.isSingleLedgerScope)
    }

    private static var preRestoreUndoURL: URL? {
        guard let dir = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = dir.appendingPathComponent("Meowneys", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("pre-restore-undo.json")
    }

    static var hasPreRestoreUndo: Bool {
        guard let url = preRestoreUndoURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 還原前存全量快照做 undo。寫唔到就 return false，
    /// caller 取消還原（fail-closed）。
    @MainActor
    static func savePreRestoreUndo(context: ModelContext) -> Bool {
        guard let url = preRestoreUndoURL,
              let existing = try? context.fetch(
                FetchDescriptor<LedgerTransaction>()),
              let data = makeBackupData(
                transactions: existing, scope: .allLedgers) else {
            return false
        }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            return false
        }
    }

    /// 用還原前快照覆寫還原，並將目前狀態換入 undo 位。
    /// 注意：壞還原新插入、快照冇嘅交易唔會自動刪（覆寫
    /// 語意唔刪備份外交易），訊息會講明。
    @MainActor
    static func restorePreRestoreUndo(context: ModelContext) -> String {
        guard let url = preRestoreUndoURL,
              let data = try? Data(contentsOf: url) else {
            return AppLanguage.text(
                "冇還原前快照可以復原。",
                "There is no pre-restore snapshot to undo to.")
        }
        let current = (try? context.fetch(
            FetchDescriptor<LedgerTransaction>())).flatMap {
            makeBackupData(transactions: $0, scope: .allLedgers)
        }
        let result = restore(data: data, context: context, mode: .overwrite)
        if let current = current {
            try? current.write(
                to: url, options: [.atomic, .completeFileProtection])
        }
        return result + AppLanguage.text(
            "（已用還原前快照覆寫設定同相同交易；之前還原新加入、快照冇嘅交易唔會自動刪，請自行檢查。）",
            " (Settings and matching transactions were overwritten from the pre-restore snapshot; transactions newly added by the earlier restore are not auto-deleted — please check.)")
    }

    /// 而家支援嘅最高備份檔版本；版本大過呢個就唔還原。
    static let supportedBackupVersion = 4
    /// Overnight round27：備份檔大小／筆數上限。以前揀咩檔
    /// 都成份讀入記憶體再 JSON decode——損壞／偽造嘅幾百 MB
    /// 檔案（或者壓縮炸彈式重複交易）會令 app OOM／長時間
    /// 卡死喺還原。48MB 約等於 10 萬筆 pretty-print 交易，
    /// 遠超正常帳本；筆數再封 20 萬，擋 compact JSON 塞
    /// 幾十萬筆細交易入嚟逐筆 insert 凍結主線程。
    static let maxBackupDataBytes = 48 * 1024 * 1024
    static let maxBackupTransactions = 200_000
    /// ledgerNames 非 nil 嗰陣只寫嗰啲帳本名入備份檔。Round17：
    /// BackupView 匯出嘅係目前帳本交易，以前卻寫晒全部帳本名，
    /// 將家庭帳本傳俾屋企人嗰陣連「生意」「個人」等帳本名都洩漏埋。
    /// Round139：scope 決定檔案內容邊界。allLedgers（預設，
    /// 完整備份語意不變）包晒全部設定；currentLedger 係
    /// 俾屋企人嘅單帳本共享檔——以前淨係篩交易同帳本名，
    /// 期初結餘（全部戶口）、每月備註、月預算、信任商戶、
    /// 商戶學習規則、卡規則連尾號、儲蓄目標、訂閱 sidecar、
    /// 偏好設定全部照入檔，洩漏其他帳本以外嘅全局數據，
    /// 對方合併仲會 union 入自己部機（信任商戶／隱藏戶口／
    /// 已還款周期一齊過），揀覆寫更加成份設定俾人取代。
    /// 而家單帳本檔只留：該帳本交易（連垃圾桶）、帳本名、
    /// 交易實際用到嘅自訂分類定義／標籤／自訂戶口名
    /// （名本身已經喺交易入面，唔係額外洩漏）；其餘全局
    /// 設定全部剝走，exportScope 寫明 currentLedger，
    /// 接收端還原再強制設定只合併（見 restore）。
    static func makeBackupData(transactions: [LedgerTransaction],
                               ledgerNames: [String]? = nil,
                               scope: BackupExportScope = .allLedgers) -> Data? {
        let items = transactions.map { transaction in
            TransactionBackup(
                createdAt: transaction.createdAt,
                amountMinor: transaction.amountMinor,
                currencyCode: transaction.currencyCode,
                directionRaw: transaction.directionRaw,
                merchant: transaction.merchant,
                categoryRaw: transaction.categoryRaw,
                cardLast4: transaction.cardLast4,
                sender: transaction.sender,
                // Round14：原始銀行訊息只儲喺部機（Models.swift 承諾），
                // 唔入可分享嘅備份檔——入面可能有結餘／卡資料。
                // 舊備份有 rawMessage 照樣解到、還原到（decode 保留）。
                rawMessage: nil,
                fingerprint: transaction.fingerprint,
                needsReview: transaction.needsReview,
                sourceRaw: transaction.sourceRaw,
                statusRaw: transaction.statusRaw,
                accountName: transaction.accountName,
                note: transaction.note,
                // Round17：匯出正規化帳本名，舊交易嘅「 家庭 」唔好
                // 傳去屋企人部機變另一個帳本。
                ledgerName: {
                    let name = FeatureStore.normalizedLedgerName(transaction.ledgerName)
                    return name.isEmpty ? "個人" : name
                }(),
                // Overnight round18：自訂分類正規化、非轉賬唔帶
                // 舊目的地值出備份（同 CSV 匯出一致）。
                customCategoryName: LedgerSearch
                    .normalizedCustomCategoryName(
                        transaction.customCategoryName),
                splitInfo: transaction.splitInfo,
                cashbackMinor: transaction.cashbackMinor,
                // Round23：UI 標籤存喺 TagStore sidecar，唔係
                // transaction.tags 欄（嗰欄通常係空）。兩邊 union
                // 先匯出，唔係還原完標籤全部唔見晒。
                tags: BackupHelper.encodeTags(BackupHelper.mergedTags(for: transaction)),
                destinationAccount: transaction.direction == .transfer
                    ? transaction.destinationAccount : "",
                hkdMinor: transaction.hkdMinor,
                isTrashed: transaction.isTrashed,
                trashedAt: transaction.trashedAt,
                aiSuggestedCategoryRaw: transaction.aiSuggestedCategoryRaw,
                receiptPhotoData: nil
            )
        }
        let defaults = UserDefaults.standard
        var backup = LedgerBackupFile(
            transactions: items,
            openingBalances: FeatureStore.openingBalances,
            customCategories: FeatureStore.customCategories,
            recurringRules: FeatureStore.recurringRules,
            cardRules: FeatureStore.cardRules,
            savingsGoals: FeatureStore.savingsGoals,
            ledgers: ledgerNames.map { FeatureStore.normalizedLedgers($0) }
                ?? FeatureStore.ledgers,
            customAccounts: defaults.stringArray(forKey: "customAccounts") ?? [],
            // Round23：補齊以前漏匯出嘅用戶數據（見 LedgerBackupFile）。
            learnedMerchantMap: FeatureStore.learnedMap,
            cardAccountMap: FeatureStore.cardAccountMap,
            allTags: TagStore.allTags,
            monthlyBudgetHKD: defaults.object(forKey: "monthlyBudgetHKD") == nil
                ? nil : defaults.double(forKey: "monthlyBudgetHKD"),
            monthlyNotes: currentMonthlyNotes(),
            trustedMerchants: FeatureStore.trustedMerchants,
            autoConfirmThresholdHKD: defaults.object(forKey: "autoConfirmThresholdHKD") == nil
                ? nil : FeatureStore.autoConfirmThresholdHKD,
            anomalyThresholdHKD: defaults.object(forKey: "anomalyThresholdHKD") == nil
                ? nil : FeatureStore.anomalyThresholdHKD,
            exchangeRates: FeatureStore.load([String: Double].self, key: "exchangeRates"),
            subscriptionIgnoredKeys: Array(SubscriptionRadarStore.ignoredKeys).sorted(),
            subscriptionHiddenReminderKeys: Array(SubscriptionRadarStore.hiddenReminderKeys).sorted(),
            subscriptionExpiryDates: SubscriptionRadarStore.expiryMap,
            cardRemindDays: CardRepaymentHelper.remindDaysByRuleID,
            cardRemindDaysList: CardRepaymentHelper.remindDaysListByRuleID,
            cardPaidCycles: Array(CardRepaymentHelper.paidCycleKeys).sorted(),
            recurringRuleFrequency: RecurringFrequencyStore.map,
            preferences: BackupPreferences.current(),
            hiddenAccounts: AccountBalanceCalculator
                .normalizedHiddenAccounts(FeatureStore.hiddenAccounts),
            // Round123 fuzz：匯出同匯入同一把尺正規化——
            // 以前隱藏清單匯出有清洗、重置周期原樣寫出，
            // 損壞存檔嘅 "weekly"／空白 key／別名重複
            // 照入備份檔，還原嗰陣先俾清洗丟棄，備份檔
            // 內容同實際生效設定對唔上。
            accountResetSchedules: AccountBalanceCalculator
                .normalizedResetSchedules(
                    FeatureStore.accountResetSchedules)
        )
        backup.exportScope = scope.rawValue
        if scope == .currentLedger {
            // 交易再按宣告帳本篩一次：caller 篩漏（傳咗全部
            // 交易入嚟）都唔可以將其他帳本交易寫入共享檔。
            let declared = ledgerNames.map {
                FeatureStore.normalizedLedgers($0)
            } ?? FeatureStore.normalizedLedgers(
                items.map { $0.ledgerName })
            backup.transactions = items.filter { item in
                declared.contains {
                    FeatureStore.ledgerMatches(item.ledgerName, $0)
                }
            }
            backup.ledgers = declared
            // 只留交易實際引用嘅定義，身份比對同還原／搜尋
            // 同一把尺（大小寫／全形變體係同一個）。
            let usedCategories = Set(backup.transactions.map {
                LedgerSearch.identityKey(
                    LedgerSearch.normalizedCustomCategoryName(
                        $0.customCategoryName))
            }.filter { !$0.isEmpty })
            backup.customCategories = backup.customCategories.filter {
                usedCategories.contains(LedgerSearch.identityKey(
                    LedgerSearch.normalizedCustomCategoryName($0.name)))
            }
            var usedTags: [String] = []
            var seenTagKeys: Set<String> = []
            for item in backup.transactions {
                for tag in BackupHelper.decodeTags(item.tags)
                where seenTagKeys.insert(
                    LedgerSearch.identityKey(tag)).inserted {
                    usedTags.append(tag)
                }
            }
            backup.allTags = usedTags
            let usedAccounts = Set(backup.transactions.flatMap {
                [$0.accountName, $0.destinationAccount]
            }.map {
                AccountBalanceCalculator.accountIdentityKey($0)
            }.filter { !$0.isEmpty })
            backup.customAccounts = (backup.customAccounts ?? [])
                .filter {
                    usedAccounts.contains(
                        AccountBalanceCalculator
                            .accountIdentityKey($0))
                }
            // 全局設定全部剝走：呢啲數據冇帳本欄位，唔可以
            // 按帳本篩，包埋就係成份洩漏＋污染接收者設定。
            backup.openingBalances = [:]
            backup.recurringRules = []
            backup.cardRules = []
            backup.savingsGoals = []
            backup.learnedMerchantMap = nil
            backup.cardAccountMap = nil
            backup.monthlyBudgetHKD = nil
            backup.monthlyNotes = nil
            backup.trustedMerchants = nil
            backup.autoConfirmThresholdHKD = nil
            backup.anomalyThresholdHKD = nil
            backup.exchangeRates = nil
            backup.subscriptionIgnoredKeys = nil
            backup.subscriptionHiddenReminderKeys = nil
            backup.subscriptionExpiryDates = nil
            backup.cardRemindDays = nil
            backup.cardRemindDaysList = nil
            backup.cardPaidCycles = nil
            backup.recurringRuleFrequency = nil
            backup.preferences = nil
            backup.hiddenAccounts = nil
            backup.accountResetSchedules = nil
        }
        return encodeBackupData(backup)
    }

    /// Round143 fuzz：prettyPrinted 令大帳本備份膨脹
    /// 超過還原 48MB 上限——自己匯出嘅備份還原唔返。
    /// 超限就改 compact 編碼（舊版 app 照讀到），
    /// 盡量壓入上限之內；compact 仍然超限都照出
    /// （數據唔可以靜靜雞唔見，起碼檔案完整）。
    static func encodeBackupData(
        _ backup: LedgerBackupFile,
        maxBytes: Int = maxBackupDataBytes
    ) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let pretty = try? encoder.encode(backup) else {
            return nil
        }
        if pretty.count <= maxBytes { return pretty }
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(backup)) ?? pretty
    }

    /// 交易標籤 union：TagStore sidecar（UI 實際儲存）+ 交易 tags 欄
    /// （舊數據／匯入），trim、去空、去重，保留次序。
    /// Overnight round5 (Part C C11)：標籤本身可以含逗號／分號
    /// （「出差,公司」），以前備份用 ","、CSV 用 ";" 直接 join，
    /// 還原／匯入 split 會拆爛做兩個標籤。改用 JSON array 字串
    /// 編碼（備份 tags 欄、CSV 標籤欄、transaction.tags 欄共用）；
    /// 解碼先試 JSON，唔係先按舊分隔符 split，舊檔照讀。
    static func encodeTags(_ tags: [String]) -> String {
        // Overnight round11：同 TagStore 同一清洗／身份去重，
        // 匯出唔好帶「#旅行」＋「旅行」兩個變體出去。
        let cleaned = TagStore.cleanedTags(tags)
        if cleaned.isEmpty { return "" }
        guard let data = try? JSONEncoder().encode(cleaned),
              let text = String(data: data, encoding: .utf8) else {
            return cleaned.joined(separator: ",")
        }
        return text
    }

    static func decodeTags(_ text: String,
                           legacySeparator: String = ",") -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Overnight round61 fuzz3：每筆標籤封頂 100 個（同
        // CSV 匯入 prefix(100) 一致）——損壞備份一筆帶幾千
        // 個標籤以前全入 sidecar／篩選選項，建議 chips 同
        // filterTagOptions 逐行 folding 卡死。
        if trimmed.hasPrefix("[") {
            if let data = trimmed.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(
                   [String].self, from: data) {
                return Array(TagStore.cleanedTags(decoded).prefix(100))
            }
            // 損壞 JSON array（混咗數字／null）：以前跌落
            // legacy 切分，變「[123」「\"旅行\"」「null」一堆
            // 垃圾標籤入庫。拯救入面嘅字串元素，其餘丟棄。
            if let data = trimmed.data(using: .utf8),
               let raw = try? JSONSerialization.jsonObject(with: data),
               let array = raw as? [Any] {
                return Array(TagStore.cleanedTags(
                    array.compactMap { $0 as? String }).prefix(100))
            }
            // 括號包住嘅 legacy 清單「[旅行,工作]」（其他
            // app 匯出）：剝括號再按 legacy 分隔，唔好變
            // 「[旅行」「工作]」兩個怪標籤。標籤本身含括號
            // 嘅正常數據係 JSON 編碼，上面已解到，唔受影響。
            if trimmed.hasSuffix("]"), trimmed.count >= 2 {
                return Array(TagStore.cleanedTags(
                    String(trimmed.dropFirst().dropLast())
                        .components(separatedBy: legacySeparator))
                    .prefix(100))
            }
        }
        return Array(TagStore.cleanedTags(
            text.components(separatedBy: legacySeparator)).prefix(100))
    }

    static func mergedTags(for transaction: LedgerTransaction) -> [String] {
        TagStore.cleanedTags(
            TagStore.tags(for: transaction) + decodeTags(transaction.tags))
    }

    /// 每月備註現況：UserDefaults monthlyNote-yyyy-MM，空備註唔匯出
    /// （覆寫還原會清走冇備註嘅月份，空值唔使佔位）。
    static func currentMonthlyNotes(
        defaults: UserDefaults = .standard) -> [String: String] {
        var notes: [String: String] = [:]
        for (key, value) in defaults.dictionaryRepresentation()
        where key.hasPrefix("monthlyNote-") {
            guard let text = value as? String, !text.isEmpty else { continue }
            notes[String(key.dropFirst("monthlyNote-".count))] = text
        }
        return notes
    }

    /// monthlyNotes key 格式驗證（yyyy-MM），唔俾偽造備份寫入
    /// 任意 UserDefaults key（尾段點都只會入 monthlyNote- 前綴，
    /// 呢度再收窄到合法月份）。
    static func isValidMonthlyNoteKey(_ key: String) -> Bool {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              let month = Int(parts[1]), (1...12).contains(month) else {
            return false
        }
        return parts[0].allSatisfy { $0.isNumber }
    }

    /// Overnight round18：還原清單消毒。備份（尤其人手改過／
    /// 舊版匯出）可以帶空白／padding／重複名：自訂分類清單
    /// 以前原樣入庫，設定頁出空白行、picker 重複 id；自訂
    /// 戶口帶 preset 別名（Cash）令戶口 picker 重複行；
    /// 規則清單同 id 重複令定期交易生兩次、還款提醒重複。
    /// 統一：trim、去空、按身份去重保留第一次。
    static func normalizedCustomCategories(
        _ categories: [CustomCategory]
    ) -> [CustomCategory] {
        var result: [CustomCategory] = []
        var seen: Set<String> = []
        for category in categories {
            // Overnight round46：清單封頂，損壞備份幾萬項唔好
            // 成份入 UserDefaults 同設定頁（下同）。
            if result.count >= 2000 { break }
            let name = LedgerSearch.normalizedCustomCategoryName(
                category.name)
            guard !name.isEmpty, seen.insert(name).inserted else {
                continue
            }
            // Overnight round59：icon／colorHex 封頂——損壞
            // 備份一欄幾 MB 以前原樣入 UserDefaults，
            // 設定頁／picker 每行渲染跟住卡。
            let icon = String(category.icon
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(16))
            let color = String(category.colorHex
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(32))
            result.append(CustomCategory(
                name: name,
                icon: icon.isEmpty ? "🐾" : icon,
                colorHex: color.isEmpty ? "#748695" : color))
        }
        return result
    }

    static func normalizedCustomAccounts(
        _ accounts: [String]
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for account in accounts {
            if result.count >= 2000 { break }
            let name = account
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // 淨不可見字元嘅名實質空白，唔好 canonical 做
            // 「現金」入自訂清單。
            guard !AccountBalanceCalculator
                .isBlankAccountName(name) else { continue }
            // preset 戶口（連 Cash 等別名）唔入自訂清單，
            // 唔係 picker 出兩行同一戶口。
            guard !AccountBalanceCalculator.presetAccounts.contains(
                where: {
                    AccountBalanceCalculator.matchesAccount($0, name)
                }) else { continue }
            let key = AccountBalanceCalculator.accountIdentityKey(name)
            if seen.insert(key).inserted {
                // Overnight round42：存 canonical 寫法（剝不可見
                // 字元、壓連續空白），同新增戶口路徑一致，唔好
                // 還原完清單留住睇唔到嘅字元做顯示名。
                result.append(AccountBalanceCalculator
                    .canonicalAccountName(name))
            }
        }
        return result
    }

    /// 期初結餘：key 正規化做 canonical 戶口名、別名重複
    /// （現金＋Cash）只留一個（以前覆寫還原原樣入庫，結餘
    /// 雙計）、金額封頂同交易一致。key 排序先處理，邊個
    /// 別名贏唔好跟 Dictionary 迭代次序隨機。
    static func normalizedOpeningBalances(
        _ balances: [String: Int]
    ) -> [String: Int] {
        var result: [String: Int] = [:]
        var seen: Set<String> = []
        for account in balances.keys.sorted() {
            if result.count >= 2000 { break }
            // Overnight round85 fuzz4：淨零寬字元 key 同空
            // key 一樣跳過——以前 canonical 做現金入期初，
            // 空 key 就跳過，同一種損壞寫法兩個結果。
            guard let balance = balances[account],
                  !AccountBalanceCalculator
                      .isBlankAccountName(account)
            else { continue }
            let name = AccountBalanceCalculator
                .canonicalAccountName(account)
            let key = AccountBalanceCalculator.accountIdentityKey(name)
            guard seen.insert(key).inserted else { continue }
            result[name] = max(-FeatureStore.maxConvertedMinor,
                               min(FeatureStore.maxConvertedMinor,
                                   balance))
        }
        return result
    }

    /// 規則清單按 id 去重保留第一次；空白 id 俾新 UUID
    /// （唔好幾條唔同規則因為 id 都係空就塌做一條）。
    static func normalizedRuleList<T>(
        _ items: [T],
        id: KeyPath<T, String>,
        setID: (inout T, String) -> Void
    ) -> [T] {
        var result: [T] = []
        var seen: Set<String> = []
        for var item in items {
            if result.count >= 2000 { break }
            var itemID = item[keyPath: id]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if itemID.isEmpty {
                itemID = UUID().uuidString
                setID(&item, itemID)
            } else if itemID != item[keyPath: id] {
                setID(&item, itemID)
            }
            if seen.insert(itemID).inserted {
                result.append(item)
            }
        }
        return result
    }

    /// Overnight round59：規則／卡／目標數值同字串消毒。
    /// 以前還原只按 id 去重——損壞備份 recurring amount
    /// Int.max、dayOfMonth 99、goal target Int.max／
    /// saved Int.min（remainingMinor 減法 overflow）、
    /// card cashback 1e308、merchant 幾 MB 全部原樣
    /// 入庫，產生器／統計／設定頁跟住出事。金額夾同
    /// 交易一致（maxConvertedMinor），日子夾 1...31
    /// （editor 本身夾 1...28，31 係 anchor 合法值），
    /// 字串上限同交易欄一致。
    static func normalizedRecurringRules(
        _ rules: [RecurringRule]
    ) -> [RecurringRule] {
        normalizedRuleList(rules, id: \.id) { $0.id = $1 }
            .map { rule in
                var rule = rule
                rule.merchant = ImportFieldCap.capped(
                    rule.merchant, 500)
                rule.amountMinor = min(
                    FeatureStore.maxConvertedMinor,
                    max(0, rule.amountMinor))
                rule.currencyCode = ImportFieldCap.capped(
                    rule.currencyCode, 16)
                rule.directionRaw = ImportFieldCap.capped(
                    rule.directionRaw, 32)
                rule.categoryRaw = ImportFieldCap.capped(
                    rule.categoryRaw, 200)
                rule.accountName = ImportFieldCap.capped(
                    rule.accountName, 200)
                rule.dayOfMonth = min(max(rule.dayOfMonth, 1), 31)
                rule.lastGeneratedMonth = ImportFieldCap.capped(
                    rule.lastGeneratedMonth, 16)
                rule.frequencyRaw = ImportFieldCap.capped(
                    rule.frequencyRaw, 32)
                if let anchorDay = rule.anchorDay {
                    rule.anchorDay = min(max(anchorDay, 1), 31)
                }
                if let nextDate = rule.nextDate {
                    let floor = Date(timeIntervalSince1970: 0)
                    let ceiling = Date().addingTimeInterval(
                        5 * 365.25 * 86_400)
                    rule.nextDate = min(max(nextDate, floor), ceiling)
                }
                return rule
            }
    }

    static func normalizedCardRules(
        _ rules: [CardRule]
    ) -> [CardRule] {
        normalizedRuleList(rules, id: \.id) { $0.id = $1 }
            .map { rule in
                var rule = rule
                rule.name = ImportFieldCap.capped(rule.name, 200)
                rule.statementDay = min(max(rule.statementDay, 1), 31)
                rule.dueDay = min(max(rule.dueDay, 1), 31)
                rule.cashbackPercent = rule.cashbackPercent.isFinite
                    ? min(max(rule.cashbackPercent, 0), 100) : 0
                rule.last4 = ImportFieldCap.capped(rule.last4, 32)
                return rule
            }
    }

    static func normalizedSavingsGoals(
        _ goals: [SavingsGoal]
    ) -> [SavingsGoal] {
        normalizedRuleList(goals, id: \.id) { $0.id = $1 }
            .map { goal in
                var goal = goal
                goal.name = ImportFieldCap.capped(goal.name, 200)
                goal.targetMinor = min(
                    FeatureStore.maxConvertedMinor,
                    max(0, goal.targetMinor))
                goal.savedMinor = min(
                    FeatureStore.maxConvertedMinor,
                    max(0, goal.savedMinor))
                return goal
            }
    }

    /// 目的地戶口只對轉賬有意思（同 Ching／月結單匯入一致）：
    /// 非轉賬帶住舊值還原，戶口詳情／篩選會誤認歸屬。
    static func restoredDestinationAccount(
        direction: TransactionDirection, raw: String
    ) -> String {
        direction == .transfer
            ? raw.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
    }

    /// 備份解碼：日期接受 ISO8601 有／冇小數秒。匯出維持
    /// 冇小數秒格式（舊版 app 都讀得返），但其他工具／將來
    /// 版本寫嘅小數秒備份唔好成份解碼失敗。
    static func decodeBackupFile(data: Data) -> LedgerBackupFile? {
        guard data.count <= maxBackupDataBytes else { return nil }
        // Overnight round59：備份俾 Windows 記事本／其他
        // 工具另存做 UTF-8 BOM 或者 UTF-16 嗰陣照還原
        // 到，唔好報格式唔啱（CSV 匯入一早認 BOM／
        // UTF-16，備份漏咗）。轉返 UTF-8 先行下面門檻。
        var data = data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            data = data.dropFirst(3)
        } else if let text = ImportTextDecoder
                    .bomOrInferredText(from: data) {
            // Overnight round69 fuzz5：UTF-32（連冇 BOM
            // 嘅顯式 endian）另存以前俾 UTF-16 分支解做
            // 亂碼或者成份拒絕；同 CSV 共用推斷解碼。
            guard let utf8 = text.data(using: .utf8),
                  utf8.count <= maxBackupDataBytes else {
                return nil
            }
            data = utf8
        }
        // Overnight round32：LedgerBackupFile 全部欄位都係
        // decodeIfPresent＋預設值，任意 JSON object（例如揀錯
        // 咗第二個 app 嘅設定檔 {"hello":"world"}）都解碼做
        // 空備份——覆寫還原會將期初結餘／自訂分類／規則全部
        // 清空，先發現揀錯檔已經太遲。真備份（任何版本）
        // 匯出嗰陣一定有 version 同 transactions 兩欄，冇就
        // 當唔係備份檔拒絕，唔還原任何數據。
        // Overnight round46：version 要係整數，唔係淨係有欄
        // 就得——{"version":null,"transactions":[]} 以前
        // decodeIfPresent 跌返預設 1，照樣解做空備份，覆寫
        // 還原清走全部設定；true／"4" 同理係損壞檔。
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let versionNumber = dictionary["version"] as? NSNumber,
              CFGetTypeID(versionNumber) != CFBooleanGetTypeID(),
              versionNumber.doubleValue
                == versionNumber.doubleValue.rounded(),
              dictionary["transactions"] is [Any] else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime,
                                    .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        // Overnight round46：日期容忍其他工具／手改備份嘅
        // 寫法——淨日期「2026-12-01」、冇時區時間（當香港
        // 時間）、epoch 秒數以前成份備份解碼失敗。寬鬆
        // 解析要回讀年月日，唔俾 2026-02-31 變 3 月 3 號。
        // Overnight round79 fuzz6：香港 dd/MM/yyyy、
        // ISO 時區前有空格、epoch 秒／毫秒寫成字串
        // 以前成份備份解碼失敗。回讀驗證要跟格式次序
        // （dd/MM 數字組係 [日,月,年]，唔係 [年,月,日]）。
        let fallbackFormatters:
            [(format: String, formatter: DateFormatter)] = [
            "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm", "yyyy-MM-dd",
            // Overnight round69 fuzz5：斜線日期／冇秒數
            // ISO 帶時區／小數秒冇時區，以前成份備份
            // 解碼失敗（Ching／月結單匯入一早認斜線）。
            "yyyy/MM/dd HH:mm:ss", "yyyy/MM/dd HH:mm",
            "yyyy/MM/dd", "yyyy-MM-dd'T'HH:mmXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss XXX",
            "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm",
            "dd/MM/yyyy", "dd-MM-yyyy",
            // Round227：備份日期香港 dd-MM-yyyy 帶時間／
            // dd.MM.yyyy／兩位年（dd/MM/yy、dd-MM-yy、
            // dd.MM.yy）寫法（Widget 排隊 Round211-223、
            // 月結單一早認）以前格式表冇，成份備份解碼
            // 失敗還原唔到。香港日行先＋回讀驗證（yy
            // 年份回讀比 %100，31.02.26 唔變 3 月）。
            "dd-MM-yyyy HH:mm:ss", "dd-MM-yyyy HH:mm",
            "dd.MM.yyyy HH:mm:ss", "dd.MM.yyyy HH:mm",
            "dd.MM.yyyy",
            "dd/MM/yy HH:mm:ss", "dd/MM/yy HH:mm",
            "dd/MM/yy",
            "dd-MM-yy HH:mm:ss", "dd-MM-yy HH:mm",
            "dd-MM-yy",
            "dd.MM.yy HH:mm:ss", "dd.MM.yy HH:mm",
            "dd.MM.yy",
            // Round235：備份日期 yyyy.MM.dd／
            // yyyy年M月d日／yyyyMMdd 寫法（Ching／
            // 月結單一早認）以前格式表冇，成份備份
            // 解碼失敗還原唔到。yyyyMMdd 回讀按
            // 八位拆年月日（見下），20260231 照
            // 舊拒。
            "yyyy.MM.dd HH:mm:ss", "yyyy.MM.dd HH:mm",
            "yyyy.MM.dd",
            "yyyy年M月d日 HH:mm:ss", "yyyy年M月d日 HH:mm",
            "yyyy年M月d日", "yyyyMMdd"
        ].map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            formatter.dateFormat = format
            formatter.isLenient = false
            return (format: format, formatter: formatter)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                // Overnight round93 fuzz7：ISO8601DateFormatter
                // 對溢出日期好寬鬆——「2026-02-30T00:00:00Z」
                // 靜靜雞變 3 月 2 號、「24:00」變翌日、
                // 「+08:60」照收，交易月份／統計全錯；淨日期
                // 路徑一早有回讀驗證拒絕，ISO 路徑漏咗。
                // 接受 ISO 解析之前先驗年月日時分秒同
                // 時區偏移係真曆法值，唔合格跌去下面
                // fallback（回讀驗證同樣拒絕）再 throw。
                func isoComponentsAreReal(_ text: String) -> Bool {
                    let trimmed = text.trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    let pattern = "^([0-9]{4})-([0-9]{2})-([0-9]{2})"
                        + "[T ]([0-9]{2}):([0-9]{2})"
                        + "(?::([0-9]{2})(?:\\.[0-9]+)?)?"
                        + "(Z|[+-][0-9]{2}:?[0-9]{2})?$"
                    guard let regex = try? NSRegularExpression(
                            pattern: pattern),
                          let match = regex.firstMatch(
                            in: trimmed,
                            range: NSRange(
                                trimmed.startIndex...,
                                in: trimmed)) else {
                        return true
                    }
                    func group(_ index: Int) -> Int? {
                        let range = match.range(at: index)
                        guard range.location != NSNotFound,
                              let swiftRange = Range(
                                range, in: trimmed) else {
                            return nil
                        }
                        return Int(trimmed[swiftRange])
                    }
                    guard let year = group(1), let month = group(2),
                          let day = group(3), let hour = group(4),
                          let minute = group(5) else {
                        return false
                    }
                    let second = group(6) ?? 0
                    guard (1...12).contains(month), day >= 1,
                          hour <= 23, minute <= 59,
                          second <= 59 else {
                        return false
                    }
                    let leap = year % 4 == 0
                        && (year % 100 != 0 || year % 400 == 0)
                    let daysInMonth = [31, leap ? 29 : 28, 31, 30,
                                       31, 30, 31, 31, 30, 31, 30,
                                       31][month - 1]
                    guard day <= daysInMonth else { return false }
                    let offsetRange = match.range(at: 7)
                    if offsetRange.location != NSNotFound,
                       let swiftRange = Range(
                        offsetRange, in: trimmed) {
                        let offset = trimmed[swiftRange]
                            .filter { $0.isNumber }
                        if offset.count == 4 {
                            let offsetHour = Int(offset.prefix(2)) ?? 99
                            let offsetMinute = Int(offset.suffix(2)) ?? 99
                            guard offsetHour <= 14,
                                  offsetMinute <= 59 else {
                                return false
                            }
                        }
                    }
                    return true
                }
                if isoComponentsAreReal(text),
                   let date = fractional.date(from: text)
                    ?? plain.date(from: text) {
                    return date
                }
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(
                    identifier: "Asia/Hong_Kong") ?? .current
                let numbers = text.components(
                    separatedBy: CharacterSet.decimalDigits.inverted)
                    .filter { !$0.isEmpty }.compactMap { Int($0) }
                // 帶時區寫法唔做香港日期回讀：UTC 日期同
                // 香港日期可以差一日（同 Ching／月結單
                // XXXXX 格式一致）。
                let hasTimezone = text.hasSuffix("Z")
                    || text.range(
                        of: "[+-][0-9]{2}:?[0-9]{2}$",
                        options: .regularExpression) != nil
                for (format, formatter) in fallbackFormatters {
                    guard let date = formatter.date(from: text)
                    else { continue }
                    if hasTimezone { return date }
                    let components = calendar.dateComponents(
                        [.year, .month, .day], from: date)
                    // Round235：yyyyMMdd 數字組得一個
                    // 八位數，回讀拆年月日先比，唔好
                    // 永遠對唔上跌去 throw；壞日期
                    // （20260231）formatter 變 3 月
                    // 回讀唔同照舊拒。
                    if format == "yyyyMMdd",
                       numbers.count == 1,
                       numbers[0] >= 10_000_000 {
                        let packed = numbers[0]
                        if components.year == packed / 10_000,
                           components.month
                               == (packed / 100) % 100,
                           components.day == packed % 100 {
                            return date
                        }
                        continue
                    }
                    if numbers.count >= 3 {
                        let expected = format.hasPrefix("dd")
                            ? (numbers[2], numbers[1], numbers[0])
                            : (numbers[0], numbers[1], numbers[2])
                        // Round227：yy 兩位年回讀比 %100
                        // （26 對 2026），唔好永遠對唔上
                        // 跌去 throw；yyyy 照舊全年比。
                        let yearMatches = format.contains("yyyy")
                            ? components.year == expected.0
                            : components.year.map { $0 % 100 }
                                == expected.0
                        if yearMatches,
                           components.month == expected.1,
                           components.day == expected.2 {
                            return date
                        }
                    }
                }
                // Overnight round79 fuzz6：epoch 寫成字串
                // （"1767225600"／毫秒）照數字 epoch 同一
                // 把尺；10 位以上先認，唔同 yyyyMMdd 混淆。
                let trimmedText = text.trimmingCharacters(
                    in: .whitespacesAndNewlines)
                if trimmedText.count >= 10,
                   let epoch = Double(trimmedText),
                   epoch.isFinite {
                    let seconds = epoch >= 100_000_000_000
                        ? epoch / 1000 : epoch
                    if seconds >= 0,
                       seconds <= 4_102_444_800 {
                        return Date(
                            timeIntervalSince1970: seconds)
                    }
                }
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO8601 date: " + text)
            }
            let epoch = try container.decode(Double.self)
            // Overnight round69 fuzz5：其他工具寫 epoch
            // 毫秒（1.7e12）以前超出秒數上限成份拒絕；
            // 毫秒範圍同秒數範圍唔重疊，先至咁判。
            let seconds = epoch >= 100_000_000_000
                ? epoch / 1000 : epoch
            guard seconds.isFinite, seconds >= 0,
                  seconds <= 4_102_444_800 else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid epoch date")
            }
            return Date(timeIntervalSince1970: seconds)
        }
        return try? decoder.decode(LedgerBackupFile.self, from: data)
    }

    /// Round23：還原新欄位。語意同既有設定一致——
    /// 覆寫：備份有值（非 nil）就取代，舊備份冇欄就保留現有；
    /// 合併：dict 只補缺 key、清單取 union、純量只喺現時未設定
    /// 嗰陣先填，偏好設定完全唔掂（家庭共享唔改對方部機偏好）。
    /// 數值做有限／非負驗證，唔俾損壞備份寫入 inf／負預算。
    static func applyRestoredSettings(_ backup: LedgerBackupFile,
                                      mode: BackupRestoreMode) {
        // Overnight round46：設定清單／對應表封頂——損壞
        // 備份可以帶幾十萬個信任商戶／學習規則／訂閱 key，
        // 以前成份寫入 UserDefaults，之後每次讀取／比對都
        // 跟住慢。按 key 排序截斷，結果唔跟 Dictionary
        // 迭代次序隨機；正常用戶遠低過上限。
        var backup = backup
        func cappedList(_ list: [String]?, _ limit: Int) -> [String]? {
            list.map { Array($0.prefix(limit)) }
        }
        func cappedDict<V>(_ dict: [String: V]?,
                           _ limit: Int) -> [String: V]? {
            guard let dict = dict, dict.count > limit else { return dict }
            return Dictionary(uniqueKeysWithValues:
                dict.keys.sorted().prefix(limit).map { ($0, dict[$0]!) })
        }
        backup.learnedMerchantMap = cappedDict(
            backup.learnedMerchantMap, 20_000)
        backup.cardAccountMap = cappedDict(backup.cardAccountMap, 5_000)
        backup.monthlyNotes = cappedDict(backup.monthlyNotes, 2_400)
        backup.trustedMerchants = cappedList(backup.trustedMerchants, 5_000)
        backup.exchangeRates = cappedDict(backup.exchangeRates, 500)
        backup.subscriptionIgnoredKeys = cappedList(
            backup.subscriptionIgnoredKeys, 5_000)
        backup.subscriptionHiddenReminderKeys = cappedList(
            backup.subscriptionHiddenReminderKeys, 5_000)
        backup.subscriptionExpiryDates = cappedDict(
            backup.subscriptionExpiryDates, 5_000)
        backup.cardRemindDays = cappedDict(backup.cardRemindDays, 1_000)
        backup.cardRemindDaysList = cappedDict(
            backup.cardRemindDaysList, 1_000)
        backup.cardPaidCycles = cappedList(backup.cardPaidCycles, 5_000)
        backup.recurringRuleFrequency = cappedDict(
            backup.recurringRuleFrequency, 1_000)
        backup.hiddenAccounts = cappedList(backup.hiddenAccounts, 1_000)
        backup.accountResetSchedules = cappedDict(
            backup.accountResetSchedules, 1_000)
        // Overnight round59：round46 只封數量、冇封每項
        // 長度——損壞備份 5000 個幾 MB 信任商戶／學習
        // 規則 value 照樣成份寫入 UserDefaults。字串
        // 上限同交易欄一致（商戶 500、分類／戶口 200、
        // 備註 4000、key／指紋 512）；數值夾合理範圍
        // （預算／門檻唔過 HK$1 兆、匯率 1e-6...1e6、
        // 到期 epoch 1970...2100 同備份日期一致）。
        func cappedStrings(
            _ dict: [String: String]?,
            keyLimit: Int, valueLimit: Int
        ) -> [String: String]? {
            dict.map { source in
                Dictionary(source.map {
                    (ImportFieldCap.capped($0.key, keyLimit),
                     ImportFieldCap.capped($0.value, valueLimit))
                }, uniquingKeysWith: { first, _ in first })
            }
        }
        func cappedItems(
            _ list: [String]?, _ limit: Int) -> [String]? {
            list.map { $0.map { ImportFieldCap.capped($0, limit) } }
        }
        backup.learnedMerchantMap = cappedStrings(
            backup.learnedMerchantMap, keyLimit: 500, valueLimit: 200)
        backup.cardAccountMap = cappedStrings(
            backup.cardAccountMap, keyLimit: 32, valueLimit: 200)
        backup.monthlyNotes = cappedStrings(
            backup.monthlyNotes, keyLimit: 16, valueLimit: 4000)
        backup.trustedMerchants = cappedItems(
            backup.trustedMerchants, 500)
        backup.subscriptionIgnoredKeys = cappedItems(
            backup.subscriptionIgnoredKeys, 512)
        backup.subscriptionHiddenReminderKeys = cappedItems(
            backup.subscriptionHiddenReminderKeys, 512)
        backup.cardPaidCycles = cappedItems(
            backup.cardPaidCycles, 512)
        backup.recurringRuleFrequency = cappedStrings(
            backup.recurringRuleFrequency, keyLimit: 200, valueLimit: 32)
        backup.hiddenAccounts = cappedItems(backup.hiddenAccounts, 200)
        backup.accountResetSchedules = cappedStrings(
            backup.accountResetSchedules, keyLimit: 200, valueLimit: 32)
        backup.allTags = cappedItems(backup.allTags, 100)
        if let rates = backup.exchangeRates {
            backup.exchangeRates = rates.filter {
                $0.value.isFinite
                    && $0.value >= 0.000_001 && $0.value <= 1_000_000
            }
        }
        if let expiry = backup.subscriptionExpiryDates {
            backup.subscriptionExpiryDates = expiry.filter {
                $0.value.isFinite
                    && $0.value >= 0 && $0.value <= 4_102_444_800
            }
        }
        let defaults = UserDefaults.standard
        func validAmount(_ value: Double?) -> Double? {
            guard let value = value, value.isFinite, value >= 0,
                  value <= 1_000_000_000_000 else { return nil }
            return value
        }
        func mergedDict<V>(_ current: [String: V],
                           _ incoming: [String: V]?) -> [String: V] {
            guard let incoming = incoming else { return current }
            var result = current
            for (key, value) in incoming where result[key] == nil {
                result[key] = value
            }
            return result
        }
        func unionList(_ current: [String], _ incoming: [String]?) -> [String] {
            guard let incoming = incoming else { return current }
            // Overnight round27：Set 查表，唔好逐項 contains
            // 線性掃（損壞備份帶幾萬個標籤／信任商戶就係 O(n²)）。
            // 次序同舊版一致：現有先、入嚟嘅按原次序追加。
            var seen = Set(current)
            var result = current
            for item in incoming where seen.insert(item).inserted {
                result.append(item)
            }
            return result
        }
        // 每月備註先驗證 key 格式同非空，兩種模式共用。
        let incomingNotes = (backup.monthlyNotes ?? [:]).filter {
            isValidMonthlyNoteKey($0.key) && !$0.value.isEmpty
        }
        // 匯率只收正數有限值，貨幣代碼正規化大寫。
        var incomingRates: [String: Double]? = nil
        if let rates = backup.exchangeRates {
            var cleaned: [String: Double] = [:]
            // Overnight round22：同 exchangeRates getter 一致，
            // 大小寫變體 key 定序處理、正規寫法贏，唔好跟
            // Dictionary 次序隨機揀匯率還原。
            let validRates = rates.filter { $0.value > 0 && $0.value.isFinite }
            for code in validRates.keys.sorted() {
                let normalized = CurrencyMinorUnits.normalizedCode(code)
                if !normalized.isEmpty, normalized != code {
                    cleaned[normalized] = validRates[code]
                }
            }
            for code in validRates.keys.sorted() {
                let normalized = CurrencyMinorUnits.normalizedCode(code)
                if !normalized.isEmpty, normalized == code {
                    cleaned[normalized] = validRates[code]
                }
            }
            incomingRates = cleaned.isEmpty ? nil : cleaned
        }
        let incomingExpiry = backup.subscriptionExpiryDates?.filter {
            $0.value.isFinite
        }
        // Area A audit：隱藏清單去空白／身份去重；重置周期
        // 只收認得嘅值並正規化、同一身份別名 key 定序去重
        // （同 balances 一把尺），損壞備份唔好寫入 "weekly"
        // 之類永遠唔生效又清唔走嘅設定。
        let incomingHidden = backup.hiddenAccounts.map {
            AccountBalanceCalculator.normalizedHiddenAccounts($0)
        }
        // Round123 fuzz：清洗邏輯抽去 normalizedResetSchedules，
        // 匯入／匯出共用同一把尺，唔再兩邊各寫一套。
        let incomingResetSchedules = backup.accountResetSchedules.map {
            AccountBalanceCalculator.normalizedResetSchedules($0)
        }
        switch mode {
        case .overwrite:
            if let map = backup.learnedMerchantMap {
                FeatureStore.learnedMap = map
            }
            if let map = backup.cardAccountMap {
                FeatureStore.cardAccountMap = map
            }
            if let budget = validAmount(backup.monthlyBudgetHKD) {
                defaults.set(budget, forKey: "monthlyBudgetHKD")
            }
            if backup.monthlyNotes != nil {
                for key in defaults.dictionaryRepresentation().keys
                where key.hasPrefix("monthlyNote-") {
                    defaults.removeObject(forKey: key)
                }
                for (month, text) in incomingNotes {
                    defaults.set(text, forKey: "monthlyNote-" + month)
                }
            }
            if let trusted = backup.trustedMerchants {
                FeatureStore.trustedMerchants = trusted
            }
            if let threshold = validAmount(backup.autoConfirmThresholdHKD) {
                FeatureStore.autoConfirmThresholdHKD = threshold
            }
            if let threshold = validAmount(backup.anomalyThresholdHKD),
               threshold > 0 {
                FeatureStore.anomalyThresholdHKD = threshold
            }
            if let rates = incomingRates {
                FeatureStore.exchangeRates = rates
            }
            if let keys = backup.subscriptionIgnoredKeys {
                SubscriptionRadarStore.ignoredKeys = Set(keys)
            }
            if let keys = backup.subscriptionHiddenReminderKeys {
                SubscriptionRadarStore.hiddenReminderKeys = Set(keys)
            }
            if let expiry = incomingExpiry {
                SubscriptionRadarStore.expiryMap = expiry
            }
            if let days = backup.cardRemindDays {
                CardRepaymentHelper.remindDaysByRuleID = days
            }
            if let list = backup.cardRemindDaysList {
                CardRepaymentHelper.remindDaysListByRuleID = list
            } else if backup.cardRemindDays != nil {
                // 舊備份得單值：清走現有 sidecar，唔好俾舊多值
                // 遮住還原咗嘅單值設定。
                CardRepaymentHelper.remindDaysListByRuleID = [:]
            }
            if let cycles = backup.cardPaidCycles {
                CardRepaymentHelper.paidCycleKeys = Set(cycles)
            }
            if let frequency = backup.recurringRuleFrequency {
                RecurringFrequencyStore.map = frequency
            }
            if let hidden = incomingHidden {
                FeatureStore.hiddenAccounts = hidden
            }
            if let schedules = incomingResetSchedules {
                FeatureStore.accountResetSchedules = schedules
            }
            backup.preferences?.apply()
        case .merge:
            FeatureStore.learnedMap = mergedDict(
                FeatureStore.learnedMap, backup.learnedMerchantMap)
            FeatureStore.cardAccountMap = mergedDict(
                FeatureStore.cardAccountMap, backup.cardAccountMap)
            if defaults.object(forKey: "monthlyBudgetHKD") == nil,
               let budget = validAmount(backup.monthlyBudgetHKD) {
                defaults.set(budget, forKey: "monthlyBudgetHKD")
            }
            for (month, text) in incomingNotes
            where defaults.string(forKey: "monthlyNote-" + month) == nil {
                defaults.set(text, forKey: "monthlyNote-" + month)
            }
            FeatureStore.trustedMerchants = unionList(
                FeatureStore.trustedMerchants, backup.trustedMerchants)
            if defaults.object(forKey: "autoConfirmThresholdHKD") == nil,
               let threshold = validAmount(backup.autoConfirmThresholdHKD) {
                FeatureStore.autoConfirmThresholdHKD = threshold
            }
            if defaults.object(forKey: "anomalyThresholdHKD") == nil,
               let threshold = validAmount(backup.anomalyThresholdHKD),
               threshold > 0 {
                FeatureStore.anomalyThresholdHKD = threshold
            }
            if let rates = incomingRates {
                // 現時未儲存匯率表就成份填入；有就只補缺貨幣，
                // 唔覆寫用戶自己調校過嘅匯率。
                let stored = FeatureStore.load(
                    [String: Double].self, key: "exchangeRates")
                FeatureStore.exchangeRates = mergedDict(stored ?? [:], rates)
            }
            SubscriptionRadarStore.ignoredKeys = Set(unionList(
                Array(SubscriptionRadarStore.ignoredKeys),
                backup.subscriptionIgnoredKeys))
            SubscriptionRadarStore.hiddenReminderKeys = Set(unionList(
                Array(SubscriptionRadarStore.hiddenReminderKeys),
                backup.subscriptionHiddenReminderKeys))
            SubscriptionRadarStore.expiryMap = mergedDict(
                SubscriptionRadarStore.expiryMap, incomingExpiry)
            CardRepaymentHelper.remindDaysByRuleID = mergedDict(
                CardRepaymentHelper.remindDaysByRuleID, backup.cardRemindDays)
            // 合併現有設定優先：現有單值／多值都唔俾入嚟嘅多值遮住，
            // 只補完全未設定過嘅卡。
            if let incomingList = backup.cardRemindDaysList {
                var mergedList = CardRepaymentHelper.remindDaysListByRuleID
                for (id, days) in incomingList
                where mergedList[id] == nil
                    && CardRepaymentHelper.remindDaysByRuleID[id] == nil {
                    mergedList[id] = days
                }
                CardRepaymentHelper.remindDaysListByRuleID = mergedList
            }
            CardRepaymentHelper.paidCycleKeys = Set(unionList(
                Array(CardRepaymentHelper.paidCycleKeys), backup.cardPaidCycles))
            RecurringFrequencyStore.map = mergedDict(
                RecurringFrequencyStore.map, backup.recurringRuleFrequency)
            // 合併：隱藏清單 union（身份去重）；重置周期只補
            // 本地未設定過嘅戶口，唔覆寫本地揀咗嘅周期。
            FeatureStore.hiddenAccounts = AccountBalanceCalculator
                .normalizedHiddenAccounts(unionList(
                    FeatureStore.hiddenAccounts, incomingHidden))
            if let schedules = incomingResetSchedules {
                var merged = FeatureStore.accountResetSchedules
                for (account, schedule) in schedules
                where AccountBalanceCalculator.resetSchedule(
                    forAccount: account, in: merged) == nil {
                    merged = AccountBalanceCalculator
                        .updatedResetSchedules(
                            merged, account: account,
                            schedule: schedule)
                }
                FeatureStore.accountResetSchedules = merged
            }
            // 偏好設定合併唔套用（見 BackupPreferences）。
        }
    }

    /// 覆寫還原：同指紋交易全欄用備份值取代，回傳有冇改動。
    /// 以前覆寫同合併一樣只做單向更新，金額／商戶／分類／日期／
    /// 戶口／備註改咗、取消刪除、退回待確認全部唔生效，用戶以為
    /// 還原到備份嗰刻其實冇。rawMessage／收據相片唔入備份，
    /// 本地嗰份保留，唔俾 nil 洗走；損壞備份嘅未知 enum 值
    /// 保留現值，唔亂估。
    private static func applyOverwrite(
        _ item: TransactionBackup,
        to current: LedgerTransaction,
        ledgerDisplayNames: [String]
    ) -> Bool {
        var current = current
        var changed = false
        func assign<T: Equatable>(
            _ keyPath: WritableKeyPath<LedgerTransaction, T>, _ value: T
        ) {
            if current[keyPath: keyPath] != value {
                current[keyPath: keyPath] = value
                changed = true
            }
        }
        assign(\.createdAt, item.createdAt)
        // P1: preserve sign — negative refund must stay negative
        // (abs() flipped it into a positive expense on restore).
        assign(\.amountMinor, min(FeatureStore.maxConvertedMinor,
            max(-FeatureStore.maxConvertedMinor, item.amountMinor)))
        let cleanCurrency = item.currencyCode
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        assign(\.currencyCode, cleanCurrency.isEmpty ? "HKD" : cleanCurrency)
        if TransactionDirection(rawValue: item.directionRaw) != nil {
            assign(\.directionRaw, item.directionRaw)
        }
        assign(\.merchant, item.merchant)
        if ExpenseCategory(rawValue: item.categoryRaw) != nil {
            assign(\.categoryRaw, item.categoryRaw)
        }
        assign(\.cardLast4, item.cardLast4)
        assign(\.sender, item.sender)
        if let rawMessage = item.rawMessage {
            assign(\.rawMessage, rawMessage as String?)
        }
        assign(\.needsReview, item.needsReview)
        if TransactionSource(rawValue: item.sourceRaw) != nil {
            assign(\.sourceRaw, item.sourceRaw)
        }
        if TransactionStatus(rawValue: item.statusRaw) != nil {
            assign(\.statusRaw, item.statusRaw)
        }
        assign(\.accountName, item.accountName)
        assign(\.note, item.note)
        let itemLedger = FeatureStore.normalizedLedgerName(item.ledgerName)
        assign(\.ledgerName, itemLedger.isEmpty
            ? "個人"
            : (FeatureStore.canonicalLedgerName(
                itemLedger, among: ledgerDisplayNames) ?? itemLedger))
        // Round16：自訂分類名同帳本名一樣 trim 先入庫，全空格
        // 當冇自訂分類，唔好還原完顯示空白分類。
        assign(\.customCategoryName,
               LedgerSearch.normalizedCustomCategoryName(item.customCategoryName))
        assign(\.splitInfo, item.splitInfo)
        assign(\.cashbackMinor,
               min(FeatureStore.maxConvertedMinor, max(0, item.cashbackMinor)))
        assign(\.tags, item.tags)
        // Overnight round18：方向上面已經套用（未知值保留現值），
        // 目的地按生效方向決定，非轉賬清走舊值。
        assign(\.destinationAccount,
               restoredDestinationAccount(
                   direction: current.direction,
                   raw: item.destinationAccount))
        assign(\.hkdMinor,
               min(FeatureStore.maxConvertedMinor, max(-FeatureStore.maxConvertedMinor, item.hkdMinor ?? 0)))
        assign(\.isTrashed, item.isTrashed)
        // 未刪但有 trashedAt 係矛盾狀態，清走；已刪冇時間就用
        // 備份時間／而家，保留期唔好一還原就到期俾永久刪除。
        assign(\.trashedAt, item.isTrashed
            ? (item.trashedAt ?? current.trashedAt ?? Date()) : nil)
        assign(\.aiSuggestedCategoryRaw, item.aiSuggestedCategoryRaw)
        return changed
    }

    /// Overnight round27：逐筆消毒備份交易嘅字串長度同日期。
    /// 以前 merchant／note／rawMessage 等欄位原樣入庫——損壞
    /// 備份一筆帶幾 MB 商戶名就塞爆資料庫、列表逐行渲染
    /// 卡死，widget 快照同搜尋欄位跟住膨脹；日期寫到公元
    /// 9999 年會令月份跳轉／統計去到荒謬範圍。截斷保留大部
    /// 份內容（正常交易遠低過上限），日期夾喺 1970 至
    /// 五年後（預約／定期未來交易夠用）。
    /// Round147：備份交易嘅還原身份。指紋空白／缺失以前
    /// 逐筆俾新 UUID——同一份備份還原兩次，空指紋交易
    /// 每次都當新筆重複入帳（孖生筆 2→4），標籤 sidecar
    /// 亦冇 key 掛。改用內容衍生嘅穩定指紋：同一份檔
    /// 再還原 multiset 扣數照擋（孖生筆第一入兩筆、
    /// 第二次兩筆都對得返），標籤掛得返。欄位逐個加
    /// 長度前綴防移位碰撞；編輯過內容就係新身份（冇
    /// 原指紋本來就分唔開，唔估）。
    static func restoredFingerprint(
        for item: TransactionBackup
    ) -> String {
        derivedRestoredFingerprint(for: item, legacy: false)
    }

    /// Round171：舊版衍生指紋（日期淨計 epoch 秒），
    /// 還原去重做後備查舊庫用，見 restore。
    static func legacyRestoredFingerprint(
        for item: TransactionBackup
    ) -> String {
        derivedRestoredFingerprint(for: item, legacy: true)
    }

    private static func derivedRestoredFingerprint(
        for item: TransactionBackup, legacy: Bool
    ) -> String {
        let trimmed = item.fingerprint
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        // Round171：衍生指紋日期以前淨計 epoch 秒（Int
        // 截斷）——空指紋備份同一秒 .100 同 .900 兩筆
        // 真交易衍生同一身份，multiset 第二筆俾當重複
        // 食咗（同 Round167 Ching v6 同一漏網，備份呢邊
        // 補返）。非整秒計 epoch 毫秒；整秒維持秒 part，
        // 舊衍生身份照撞得返。舊版已入庫嘅小數秒筆
        // 存嘅係秒版身份，restore 用 legacy 後備查，
        // 配對成功 canonicalize 做新身份，唔會重複入。
        let epoch = item.createdAt.timeIntervalSince1970
        let datePart = !legacy && epoch != epoch.rounded()
            ? "ms:" + String(Int((epoch * 1000).rounded()))
            : String(Int(epoch))
        let fields = [
            datePart,
            String(item.amountMinor),
            item.currencyCode,
            item.directionRaw,
            item.merchant,
            item.categoryRaw,
            item.accountName,
            item.destinationAccount,
            item.ledgerName,
            item.note,
            item.statusRaw,
            item.isTrashed ? "trashed" : "live",
            item.customCategoryName,
            item.splitInfo
        ]
        return "backup-derived-" + BankMessageParser.fingerprint(
            for: fields
                .map { String($0.count) + ":" + $0 }
                .joined(separator: "|"))
    }

    /// Round155：備份指紋身份清洗（唯一算法）。
    /// sanitizedBackupItem 同 restore 嘅現有庫索引共用
    /// ——以前索引 key 淨 trim，庫入面舊交易指紋夾零寬
    /// （「a\u{200B}bc」）或者超長（>512）嗰陣，備份嗰邊
    /// 清洗做「abc」／backup-long- hash，索引對唔上，
    /// 同一筆還原變新增重複（覆寫模式仲入多一筆唔覆寫
    /// 原筆）。兩邊同一把尺先對得返。
    static func cleanedBackupFingerprint(_ raw: String) -> String {
        let cleaned = LedgerSearch
            .strippingInvisibleFormatCharacters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.count <= 512
            ? cleaned
            : "backup-long-" + NotificationHelper.stableHashHex(
                cleaned)
    }

    static func sanitizedBackupItem(
        _ item: TransactionBackup, reference: Date = Date()
    ) -> TransactionBackup {
        var item = item
        func capped(_ value: String, _ limit: Int) -> String {
            value.count <= limit ? value : String(value.prefix(limit))
        }
        item.merchant = capped(item.merchant, 500)
        item.note = capped(item.note, 4000)
        item.splitInfo = capped(item.splitInfo, 4000)
        item.tags = capped(item.tags, 4000)
        // Overnight round79 fuzz6：指紋首尾空白以前原樣
        // 入庫，同原交易（無空白）指紋對唔上，還原變
        // 重複新增、標籤 sidecar 掛錯 key。身份欄 trim
        // 先封頂（商戶／備註 padding 係內容，唔郁）。
        // Round151：(1) 夾零寬／不可見字元嘅指紋變體
        // （「a\u{200B}bc」對「abc」）以前 trim 唔走，
        // 同一筆還原變兩筆；淨不可見指紋以前當真身份
        // 入庫，唔行 Round147 衍生身份。而家同其他身份
        // 清洗同一把尺，淨不可見變空、行衍生指紋。
        // (2) 超過 512 字嘅指紋以前直接截斷——兩筆只係
        // 512 字之後唔同嘅真交易撞埋同一身份，第二筆
        // 俾當重複跳過（覆寫模式仲會覆寫錯筆）。超長
        // 改用全字串穩定 hash 做身份，唔同就唔同、同一
        // 份檔再還原對得返自己。注意：舊版已截斷入庫
        // 嘅超長指紋對唔上新 hash，升級後第一次還原嗰
        // 啲筆可能入多一次（同 Round147 空指紋取捨）。
        // Round155：清洗算法抽做 cleanedBackupFingerprint，
        // restore 索引共用同一把尺（見上）。
        item.fingerprint = cleanedBackupFingerprint(
            item.fingerprint)
        // Overnight round69 fuzz5：enum／貨幣／分類變體
        // 正規化——手改／其他工具備份寫 directionRaw
        // 「Income」／「收入」、statusRaw「已確認」、
        // currencyCode「ＵＳＤ」／「US D」／「us$」、
        // categoryRaw「餐饮」／「Dining」以前 exact
        // 對唔上，收入跌支出、已確認跌待確認（合併
        // 單調同步都唔生效）、貨幣換算認唔到、分類
        // 跌其他。認到先改 canonical，未知原樣保留
        // （overwrite 保留現值語意唔變）。
        item.currencyCode = ChingCSVImporter
            .normalizedCurrencyCode(item.currencyCode)
        // v4.1.195：未知貨幣（冇匯率表、又冇原檔港幣額）
        // 以前原樣入庫，換算跌 1.0 佔位匯率靜靜當港幣計
        // （CSV 匯入一早跳過呢種行，備份漏咗）。備份唔丟
        // 交易、唔改做 HKD 估數：保留原貨幣代碼，標
        // needsReview 等用戶核對／改貨幣。有 hkdMinor
        // 原檔額就照用嗰個數，唔使標。已知清單同 CSV
        // 匯入同一把尺（fallback 匯率表＋額外代碼）。
        // exchangeRates getter 已合併 fallback＋用戶儲存表，
        // 用戶自己加咗匯率嘅貨幣唔算未知。逐筆查表，唔砌
        // Set（20 萬筆備份唔好逐筆重砌已知清單）。
        let extraKnownCurrencies: Set<String> = [
            "RUB", "UAH", "KZT", "AZN", "GEL", "AMD", "LAK", "MNT"
        ]
        if !item.currencyCode.isEmpty,
           FeatureStore.exchangeRates[item.currencyCode] == nil,
           !extraKnownCurrencies.contains(item.currencyCode),
           (item.hkdMinor ?? 0) == 0 {
            item.needsReview = true
        }
        item.directionRaw = RecurringRule
            .canonicalDirection(item.directionRaw)?.rawValue
            ?? capped(item.directionRaw, 32)
        item.categoryRaw = LedgerStats
            .categoryIdentityMatch(raw: item.categoryRaw)?.rawValue
            ?? capped(item.categoryRaw, 200)
        item.customCategoryName = capped(item.customCategoryName, 200)
        item.aiSuggestedCategoryRaw = LedgerStats
            .categoryIdentityMatch(raw: item.aiSuggestedCategoryRaw)?
            .rawValue
            ?? capped(item.aiSuggestedCategoryRaw, 200)
        item.accountName = capped(item.accountName, 200)
        item.destinationAccount = capped(item.destinationAccount, 200)
        item.ledgerName = capped(item.ledgerName, 200)
        func compactKey(_ raw: String) -> String {
            LedgerSearch.strippingInvisibleFormatCharacters(raw)
                .folding(options: [.widthInsensitive], locale: nil)
                .lowercased()
                .filter {
                    !$0.isWhitespace && $0 != "-" && $0 != "_"
                        && $0 != "." && $0 != "。"
                }
        }
        switch compactKey(item.sourceRaw) {
        case "shortcut", "捷徑自動匯入", "捷径自动导入":
            item.sourceRaw = TransactionSource.shortcut.rawValue
        case "pastetest", "貼上測試", "贴上测试":
            item.sourceRaw = TransactionSource.pasteTest.rawValue
        case "csvimport", "csv匯入", "csv导入":
            item.sourceRaw = TransactionSource.csvImport.rawValue
        case "manual", "手動新增", "手动新增":
            item.sourceRaw = TransactionSource.manual.rawValue
        default:
            item.sourceRaw = capped(item.sourceRaw, 32)
        }
        switch compactKey(item.statusRaw) {
        case "confirmed", "confirm", "已確認", "已确认":
            item.statusRaw = TransactionStatus.confirmed.rawValue
        case "pending", "待確認", "待确认":
            item.statusRaw = TransactionStatus.pending.rawValue
        default:
            item.statusRaw = capped(item.statusRaw, 32)
        }
        // Round136 資料完整性：收據相封頂同 app 儲存政策一致
        // （CaptureImagePolicy.maxStoredBytes 1.5MB）。匯出本身
        // 唔帶相；損壞／手改備份一筆帶幾十 MB blob 以前照入庫，
        // 之後每次 @Query fault 都拖住。超限成張丟棄（唔截斷
        // 做爛圖），交易本身照還原。
        if let photo = item.receiptPhotoData,
           !CaptureImagePolicy.isAcceptableByteCount(photo.count) {
            item.receiptPhotoData = nil
        }
        item.cardLast4 = item.cardLast4.map { capped($0, 32) }
        item.sender = item.sender.map { capped($0, 200) }
        item.rawMessage = item.rawMessage.map { capped($0, 4000) }
        let floor = Date(timeIntervalSince1970: 0)
        let ceiling = reference.addingTimeInterval(5 * 365.25 * 86_400)
        item.createdAt = min(max(item.createdAt, floor), ceiling)
        if let trashedAt = item.trashedAt {
            item.trashedAt = min(max(trashedAt, floor), ceiling)
        }
        return item
    }

    @MainActor
    static func restore(data: Data, context: ModelContext, mode: BackupRestoreMode) -> String {
        if data.count > maxBackupDataBytes {
            return AppLanguage.text(
                "備份檔太大（超過 48MB），唔似正常 Meowneys 備份，冇還原任何數據。請揀返 Meowneys 匯出嘅備份檔。",
                "This backup file is too large (over 48 MB) and does not look like a normal Meowneys backup, so nothing was restored. Please choose a backup exported from Meowneys.")
        }
        guard var backup = decodeBackupFile(data: data) else {
            return AppLanguage.text("檔案格式唔啱，唔係本 app 嘅備份檔，冇還原任何數據。請揀返 Meowneys 匯出嘅備份檔。", "File format doesn't match — this isn't a backup file from this app, so nothing was restored. Please choose a backup exported from Meowneys.")
        }
        if backup.transactions.count > maxBackupTransactions {
            return AppLanguage.text(
                "備份檔交易筆數異常（超過 20 萬筆），冇還原任何數據。請揀返 Meowneys 匯出嘅備份檔。",
                "This backup contains an abnormal number of transactions (over 200,000), so nothing was restored. Please choose a backup exported from Meowneys.")
        }
        // v4.1.6：還原前檢查版本，太新就唔還原。
        // Round64：版本 0／負數係損壞檔，唔好當舊版照還原。
        // Round143 fuzz：版本檢查提早到逐筆消毒之前
        // （唔支援嘅檔唔使白做 20 萬筆清洗）；版本 <1
        // 係損壞檔，唔好再誤報「版本太新」叫用戶更新 app。
        if backup.version < 1 {
            return AppLanguage.text(
                "備份檔版本唔啱（v" + String(backup.version) + "），唔似正常 Meowneys 備份，冇還原任何數據。請揀返 Meowneys 匯出嘅備份檔。",
                "This backup has an invalid version (v" + String(backup.version) + ") and does not look like a normal Meowneys backup, so nothing was restored. Please choose a backup exported from Meowneys."
            )
        }
        if backup.version > supportedBackupVersion {
            return AppLanguage.text(
                "備份檔版本太新（v" + String(backup.version) + "），呢個版本 app 唔支援，請更新 app 再試。",
                "Backup file version is too new (v" + String(backup.version) + ") — this app version doesn't support it. Please update the app and try again."
            )
        }
        backup.transactions = backup.transactions.map {
            sanitizedBackupItem($0)
        }
        // Round139：單帳本共享檔嘅接收端邊界。匯出嗰邊已經
        // 剝走全局設定，但接收者唔可以淨係信檔案內容：
        // (1) 用戶揀「覆寫」都只可以覆寫交易編輯，設定強制
        //     合併——唔係一份家庭帳本檔會清走接收者嘅期初
        //     結餘／定期規則／卡／目標／預算／每月備註／偏好，
        //     帳本清單仲會縮到得返共享嗰個。
        // (2) 檔案夾帶嘅全局設定（偽造／舊工具寫入／手改加返）
        //     一律忽略，唔 union 入接收者（信任商戶、隱藏
        //     戶口、已還款周期、學習規則呢啲合併都會污染）。
        // (3) 交易只收宣告帳本嗰啲，唔屬於宣告帳本嘅略過，
        //     唔好俾「單帳本」檔夾帶其他帳本交易入嚟。
        // (4) 自訂分類／標籤／自訂戶口只留交易實際引用嘅，
        //     同匯出邊界同一把尺。
        // 冇 exportScope 嘅舊檔當完整備份，語意不變。
        var settingsMode = mode
        var droppedOutOfScope = 0
        if backup.isSingleLedgerScope {
            settingsMode = .merge
            let declaredLedgers = backup.ledgers.filter {
                !FeatureStore.normalizedLedgerName($0).isEmpty
            }
            // Round147：宣告帳本清單係空（手改／偽造檔）以前
            // 跳過篩選，成份檔所有帳本交易照入——單帳本邊界
            // 形同虛設。冇宣告就冇交易屬於宣告範圍，全部
            // 略過並照報略過筆數（正常匯出一定有宣告帳本）。
            let beforeCount = backup.transactions.count
            backup.transactions = backup.transactions.filter {
                item in
                declaredLedgers.contains {
                    FeatureStore.ledgerMatches(
                        item.ledgerName, $0)
                }
            }
            droppedOutOfScope = beforeCount
                - backup.transactions.count
            backup.openingBalances = [:]
            backup.recurringRules = []
            backup.cardRules = []
            backup.savingsGoals = []
            backup.learnedMerchantMap = nil
            backup.cardAccountMap = nil
            backup.monthlyBudgetHKD = nil
            backup.monthlyNotes = nil
            backup.trustedMerchants = nil
            backup.autoConfirmThresholdHKD = nil
            backup.anomalyThresholdHKD = nil
            backup.exchangeRates = nil
            backup.subscriptionIgnoredKeys = nil
            backup.subscriptionHiddenReminderKeys = nil
            backup.subscriptionExpiryDates = nil
            backup.cardRemindDays = nil
            backup.cardRemindDaysList = nil
            backup.cardPaidCycles = nil
            backup.recurringRuleFrequency = nil
            backup.preferences = nil
            backup.hiddenAccounts = nil
            backup.accountResetSchedules = nil
            let usedCategories = Set(backup.transactions.map {
                LedgerSearch.identityKey(
                    LedgerSearch.normalizedCustomCategoryName(
                        $0.customCategoryName))
            }.filter { !$0.isEmpty })
            backup.customCategories = backup.customCategories
                .filter {
                    usedCategories.contains(LedgerSearch.identityKey(
                        LedgerSearch.normalizedCustomCategoryName(
                            $0.name)))
                }
            let usedTagKeys = Set(backup.transactions.flatMap {
                BackupHelper.decodeTags($0.tags)
            }.map { LedgerSearch.identityKey($0) })
            backup.allTags = (backup.allTags ?? []).filter {
                usedTagKeys.contains(LedgerSearch.identityKey($0))
            }
            let usedAccounts = Set(backup.transactions.flatMap {
                [$0.accountName, $0.destinationAccount]
            }.map {
                AccountBalanceCalculator.accountIdentityKey($0)
            }.filter { !$0.isEmpty })
            backup.customAccounts = backup.customAccounts?.filter {
                usedAccounts.contains(
                    AccountBalanceCalculator.accountIdentityKey($0))
            }
        }
        let descriptor = FetchDescriptor<LedgerTransaction>()
        // Round6：讀唔到現有交易唔可以當「冇交易」照還原——
        // 去重索引係空嘅，成份備份會重複入帳。寧願成個還原停低。
        guard let existing = try? context.fetch(descriptor) else {
            return UserFacingError.message(.restoreRead)
        }
        // Round126：multiset 索引——同一 fingerprint 兩筆
        // 真交易（同分鐘買兩杯咖啡）備份還原要 2→2。
        // 以前一 fingerprint 一筆索引，備份第二筆當重複
        // 跳過變 2→1；庫有 1 筆、備份 2 筆要補返 1 筆，
        // 再還原同一份就兩筆都對得返唔再加。
        var byFingerprint: [String: [LedgerTransaction]] = [:]
        // Round64：空指紋唔入索引——以前全部空指紋交易撞埋一齊，
        // 備份入面得第一筆入到，其餘靜靜雞當重複跳過。
        for transaction in existing {
            // Overnight round79 fuzz6：索引 key trim，舊庫
            // 指紋帶空白都同備份（已 trim）對得返。
            // Round155：key 跟備份清洗同一把尺（剝不可見
            // ＋超長 hash，見 cleanedBackupFingerprint），
            // 唔係舊庫夾零寬／超長指紋嗰筆還原對唔上、
            // 變新增重複。
            let key = cleanedBackupFingerprint(
                transaction.fingerprint)
            if !key.isEmpty {
                byFingerprint[key, default: []].append(transaction)
            }
        }
        // ContinuousRound8：帳本清單先按身份去重計好，插入交易
        // 嗰陣對返同一帳本嘅顯示寫法——備份「family」合併入
        // 本地「Family」唔好變第二個帳本，交易亦唔好入咗
        // 清單冇嘅寫法變孤兒。覆寫模式以備份清單為準。
        let backupLedgerNames = backup.ledgers
            + backup.transactions.map { $0.ledgerName }
        // 全部空名就保持空清單（覆寫模式唔清走現有帳本清單），
        // normalizedLedgers 嘅「個人」fallback 唔可以用喺呢度。
        let backupLedgers = backupLedgerNames.allSatisfy {
            FeatureStore.normalizedLedgerName($0).isEmpty
        } ? [] : FeatureStore.normalizedLedgers(backupLedgerNames)
        // Round139：單帳本檔 settingsMode 強制 merge，顯示
        // 寫法都要包埋本地帳本，唔好將共享交易改名入孤兒帳本。
        let ledgerDisplayNames = settingsMode == .merge
            ? FeatureStore.normalizedLedgers(FeatureStore.ledgers + backupLedgers)
            : backupLedgers
        var inserted = 0
        var updated = 0
        // Round136 效能：multiset queue 用 index pointer 消費，
        // 唔好 removeFirst——同 fingerprint 幾萬筆（損壞備份／
        // 大量同額同分鐘匯入）以前係 O(n²) 搬陣列。
        var consumedByFingerprint: [String: Int] = [:]
        // 帳本顯示寫法按原名 cache：canonicalLedgerName 逐筆
        // 對成份清單（≤200）做身份 folding，50k 筆同帳本
        // 以前係 50k×清單次 folding。
        var ledgerNameCache: [String: String] = [:]
        for item in backup.transactions {
            // Round64：空／空白指紋唔互相撞；Round147 改
            // 內容衍生穩定指紋（見 restoredFingerprint），
            // 同一份備份再還原唔重複入帳。
            // 金額消毒（負數取絕對值、封頂），唔俾損壞備份毒統計。
            let itemFingerprint = restoredFingerprint(for: item)
            // Round171：新衍生身份查唔到先查舊秒版身份
            // （舊版入庫嘅小數秒空指紋筆），配對成功下面
            // canonicalize 做新身份；兩代各自 multiset
            // 扣數，小數秒孖生筆唔會俾舊身份食埋一筆。
            let legacyFingerprint = legacyRestoredFingerprint(
                for: item)
            let matchedFingerprint = [itemFingerprint,
                                      legacyFingerprint]
                .first {
                    (consumedByFingerprint[$0] ?? 0)
                        < (byFingerprint[$0]?.count ?? 0)
                }
            if let matchedFingerprint,
               let queue = byFingerprint[matchedFingerprint] {
                let consumed = consumedByFingerprint[
                    matchedFingerprint] ?? 0
                consumedByFingerprint[matchedFingerprint] =
                    consumed + 1
                let current = queue[consumed]
                // Round159：配對到嘅舊筆指紋可能係變體寫法
                // （夾零寬／padded／超長原文，Round155 索引
                // 清洗先對得返）——以前還原完儲存指紋照舊
                // 變體，標籤 sidecar 用備份清洗版做 key
                // 掛唔返嗰筆（TagStore exact 查指紋）、之後
                // CSV／capture exact 去重亦對唔上。配對成功
                // 就 canonicalize 做備份嗰個身份，標籤同
                // 之後所有 exact 路徑同一把尺。
                let fingerprintCanonicalized =
                    current.fingerprint != itemFingerprint
                if fingerprintCanonicalized {
                    current.fingerprint = itemFingerprint
                }
                if mode == .overwrite {
                    // 覆寫：同指紋全欄同步備份編輯（見 applyOverwrite）。
                    // 備份以外嘅交易唔刪，單帳本備份唔會誤刪其他帳本。
                    if applyOverwrite(item, to: current,
                                      ledgerDisplayNames: ledgerDisplayNames)
                        || fingerprintCanonicalized {
                        updated += 1
                    }
                    continue
                }
                // Round17 家庭共享單調同步：以前指紋撞就成筆跳過，
                // 屋企人喺另一部機確認咗待確認、刪咗重複買餸、補咗
                // AA 分帳資料，合併返嚟全部唔生效，共享帳本永遠係舊版。
                // 冇 updatedAt 唔可以 last-write-wins（舊備份會還原
                // 走新修改），只套用唔會遺失資訊嘅單向更新：
                // 待確認→已確認、未刪→已刪、AA 資料空→有。
                var changed = fingerprintCanonicalized
                if current.status == .pending,
                   TransactionStatus(rawValue: item.statusRaw) == .confirmed {
                    current.status = .confirmed
                    current.needsReview = false
                    changed = true
                }
                if item.isTrashed && !current.isTrashed {
                    current.isTrashed = true
                    current.trashedAt = item.trashedAt ?? Date()
                    changed = true
                }
                if current.splitInfo.isEmpty && !item.splitInfo.isEmpty {
                    current.splitInfo = item.splitInfo
                    changed = true
                }
                if changed { updated += 1 }
                continue
            }
            let cleanCurrency = item.currencyCode
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let transaction = LedgerTransaction(
                createdAt: item.createdAt,
                amountMinor: min(FeatureStore.maxConvertedMinor, max(-FeatureStore.maxConvertedMinor, item.amountMinor)),
                currencyCode: cleanCurrency.isEmpty ? "HKD" : cleanCurrency,
                direction: TransactionDirection(rawValue: item.directionRaw) ?? .expense,
                merchant: item.merchant,
                category: ExpenseCategory(rawValue: item.categoryRaw) ?? .other,
                cardLast4: item.cardLast4,
                sender: item.sender,
                rawMessage: item.rawMessage,
                fingerprint: itemFingerprint,
                needsReview: item.needsReview,
                source: TransactionSource(rawValue: item.sourceRaw) ?? .manual,
                status: TransactionStatus(rawValue: item.statusRaw) ?? .confirmed,
                accountName: item.accountName,
                note: item.note
            )
            // Round17：交易所屬帳本名要 trim（以前原樣入庫，
            // 「 家庭 」嘅交易入咗清單冇嘅帳本變孤兒）；空名當「個人」。
            // ContinuousRound8：再對返同一帳本嘅顯示寫法
            // （大小寫／全形變體合併，見 ledgerDisplayNames）。
            if let cachedLedger = ledgerNameCache[item.ledgerName] {
                transaction.ledgerName = cachedLedger
            } else {
                let itemLedger = FeatureStore
                    .normalizedLedgerName(item.ledgerName)
                let resolvedLedger = itemLedger.isEmpty
                    ? "個人"
                    : (FeatureStore.canonicalLedgerName(
                        itemLedger, among: ledgerDisplayNames)
                        ?? itemLedger)
                ledgerNameCache[item.ledgerName] = resolvedLedger
                transaction.ledgerName = resolvedLedger
            }
            transaction.customCategoryName = LedgerSearch.normalizedCustomCategoryName(item.customCategoryName)
            transaction.splitInfo = item.splitInfo
            transaction.cashbackMinor = min(FeatureStore.maxConvertedMinor, max(0, item.cashbackMinor))
            transaction.tags = item.tags
            transaction.destinationAccount = restoredDestinationAccount(
                direction: transaction.direction,
                raw: item.destinationAccount)
            transaction.hkdMinor = min(FeatureStore.maxConvertedMinor, max(-FeatureStore.maxConvertedMinor, item.hkdMinor ?? 0))
            transaction.isTrashed = item.isTrashed
            // Round6：isTrashed 但 trashedAt 係 nil（舊備份）以前
            // 一還原就俾 TrashHelper 當「刪咗好耐」即刻永久刪除；
            // 保留期由還原嗰刻起計。未刪但有 trashedAt 係矛盾狀態
            // （部份統計當已刪、垃圾桶又睇唔到），一併清走。
            transaction.trashedAt = item.isTrashed ? (item.trashedAt ?? Date()) : nil
            transaction.aiSuggestedCategoryRaw = item.aiSuggestedCategoryRaw
            transaction.receiptPhotoData = item.receiptPhotoData
            context.insert(transaction)
            // 新插入嗰筆唔入 consumable queue：備份入面
            // 第二筆同指紋要照入（2→2），唔好同啱啱插入
            // 嗰筆自己撞自己。
            inserted += 1
        }
        // Round6：交易先 save，成功先套用設定／標籤 sidecar。
        // 以前設定（覆寫模式會清走現有設定）寫晒入 UserDefaults
        // 先 save，save 失敗 rollback 得返交易，設定已經冇咗。
        do {
            try context.save()
        } catch {
            context.rollback()
            return UserFacingError.message(.restoreSave)
        }
        // Round8：backupLedgers 已喺插入交易之前按身份去重計好
        // （見上）；備份交易所屬帳本一定要入到帳本清單。
        // Round139：設定跟 settingsMode（單帳本檔強制合併），
        // 交易覆寫編輯照用戶揀嘅 mode，上面已套用。
        switch settingsMode {
        case .overwrite:
            // Overnight round18：覆寫都經消毒（見 sanitizers）。
            // v4.1.157 area C：備份檔冇嗰欄（舊版／手改）
            // 保留現有，唔好當真空值成份清走（見
            // presentCoreFields）；欄有出現（包括真空）
            // 照覆寫。
            if backup.presentCoreFields.contains("openingBalances") {
                FeatureStore.openingBalances =
                    normalizedOpeningBalances(backup.openingBalances)
            }
            if backup.presentCoreFields.contains("customCategories") {
                FeatureStore.customCategories =
                    normalizedCustomCategories(backup.customCategories)
            }
            if backup.presentCoreFields.contains("recurringRules") {
                FeatureStore.recurringRules =
                    normalizedRecurringRules(backup.recurringRules)
            }
            if backup.presentCoreFields.contains("cardRules") {
                FeatureStore.cardRules =
                    normalizedCardRules(backup.cardRules)
            }
            if backup.presentCoreFields.contains("savingsGoals") {
                FeatureStore.savingsGoals =
                    normalizedSavingsGoals(backup.savingsGoals)
            }
            if !backupLedgers.isEmpty {
                // v4.1.157 area C：備份係逐帳本匯出，覆寫
                // 以前成份帳本清單換做備份嗰一個，其他
                // 帳本交易冇刪但帳本名冇咗，變孤兒入唔返
                // （同「備份以外交易唔刪」承諾矛盾）。仲有
                // 交易（連垃圾桶）嘅帳本保留入清單；冇
                // 交易又唔喺備份嘅空帳本照覆寫清走。
                let transactionLedgerNames =
                    ((try? context.fetch(descriptor)) ?? existing)
                    .map { $0.ledgerName }
                let finalLedgers = FeatureStore.normalizedLedgers(
                    backupLedgers + transactionLedgerNames)
                FeatureStore.ledgers = finalLedgers
                // 目前帳本唔喺新清單入面就切去第一個，唔好指向唔存在嘅帳本
                // （帳目頁會空白、新交易入咗幽靈帳本）。
                if FeatureStore.canonicalLedgerName(
                    FeatureStore.currentLedger, among: finalLedgers) == nil {
                    FeatureStore.currentLedger = finalLedgers[0]
                }
            }
            // 舊備份冇 customAccounts（nil）就保留現有戶口，唔清走。
            if let customAccounts = backup.customAccounts {
                UserDefaults.standard.set(
                    normalizedCustomAccounts(customAccounts),
                    forKey: "customAccounts")
            }
        case .merge:
            // 設定唔覆寫，只合併：期初結餘按戶口逐個補，已有嘅戶口唔覆寫。
            // Round10：按正規化戶口名判斷——現有「現金」同備份「Cash」
            // 係同一戶口，唔可以兩個 key 一齊入變雙計。
            var openingBalances = normalizedOpeningBalances(
                FeatureStore.openingBalances)
            // Overnight round93 fuzz7：合併以前直接迭代備份
            // 原始 dict——同一戶口別名重複（Cash＋現金）
            // 邊個贏跟 Dictionary 次序隨機，同覆寫模式
            // （經 normalizedOpeningBalances 排序）揀唔同
            // 值。先正規化去重，兩邊同一把尺。
            for (account, balance) in normalizedOpeningBalances(
                backup.openingBalances)
            where !account.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty {
                let name = AccountBalanceCalculator.canonicalAccountName(account)
                // ContinuousRound8：大小寫變體（本地「Mox」／備份
                // 「mox」）係同一戶口，唔可以兩個 key 雙計期初。
                let exists = openingBalances.keys.contains {
                    AccountBalanceCalculator.accountIdentityKey($0)
                        == AccountBalanceCalculator.accountIdentityKey(account)
                }
                if !exists {
                    openingBalances[name] = max(
                        -FeatureStore.maxConvertedMinor,
                        min(FeatureStore.maxConvertedMinor, balance))
                }
            }
            FeatureStore.openingBalances = openingBalances
            // 自訂分類／定期規則／卡規則／儲蓄目標合併：現有
            // 優先（已有 id／名唔覆寫），兩邊一齊經消毒去重，
            // 現有清單入面嘅空白／重複一併清走。
            FeatureStore.customCategories = normalizedCustomCategories(
                FeatureStore.customCategories + backup.customCategories)
            FeatureStore.recurringRules = normalizedRecurringRules(
                FeatureStore.recurringRules + backup.recurringRules)
            FeatureStore.cardRules = normalizedCardRules(
                FeatureStore.cardRules + backup.cardRules)
            FeatureStore.savingsGoals = normalizedSavingsGoals(
                FeatureStore.savingsGoals + backup.savingsGoals)
            // 帳本取兩邊 union（保留原有次序，新帳本追加喺後面；
            // backupLedgers 已包埋交易所屬帳本）。
            // ContinuousRound8：union 按帳本身份去重，保留本地寫法。
            FeatureStore.ledgers = FeatureStore.normalizedLedgers(
                FeatureStore.ledgers + backupLedgers)
            UserDefaults.standard.set(
                normalizedCustomAccounts(
                    (UserDefaults.standard.stringArray(
                        forKey: "customAccounts") ?? [])
                        + (backup.customAccounts ?? [])),
                forKey: "customAccounts")
        }
        // Round23：補齊設定還原（商戶規則／預算／備註／匯率／
        // 提醒 sidecar／偏好），同標籤 sidecar 批量 union。
        // 標籤唔經 transaction.tags 欄顯示，唔寫返 TagStore
        // 還原完喺 UI 會唔見晒（匯出嗰邊已 union 兩邊）。
        applyRestoredSettings(backup, mode: settingsMode)
        var restoredTags: [String: [String]] = [:]
        for item in backup.transactions {
            let tags = BackupHelper.decodeTags(item.tags)
            // Round147：空指紋交易用衍生指紋做 key（同還原
            // 入庫嗰個一致），標籤掛得返，唔再靜靜唔見。
            if !tags.isEmpty {
                let tagKey = restoredFingerprint(for: item)
                // Round6：同一指紋喺備份出現兩次（標籤唔同）取 union，
                // 以前後者覆寫前者，部份標籤靜靜雞唔見。
                var merged = restoredTags[tagKey] ?? []
                for tag in tags where !merged.contains(tag) {
                    merged.append(tag)
                }
                restoredTags[tagKey] = merged
            }
        }
        if mode == .overwrite {
            // 覆寫：備份交易嘅標籤用備份取代，唔做 union——
            // 以前刪走嘅標籤還原舊備份會復活。備份以外交易嘅
            // 標籤唔掂。
            let backupFingerprints = Set(backup.transactions.map {
                restoredFingerprint(for: $0)
            })
            TagStore.clearTags(forFingerprints: backupFingerprints)
        }
        TagStore.applyRestoredTags(
            restoredTags,
            // Overnight round59：allTags 每項封 100 字
            // （同 applyRestoredSettings 一致），損壞備份
            // 幾 MB 標籤唔好入 sidecar／建議 chips。
            extraAllTags: Array((backup.allTags ?? []).prefix(5_000))
                .map { ImportFieldCap.capped($0, 100) })
        // 交易已喺套用設定之前 save 成功（見上），呢度唔使再 save。
        // Round9：還原會覆寫／合併卡規則，以前冇 refresh——
        // overwrite 刪走嘅卡仲有 pending 還款提醒、新增嘅卡又冇提醒，
        // 要等下次入帳目頁先修正。還原完即刻按新卡清單重排（順便清已送達 stale）。
        NotificationHelper.refreshCardReminders()
        // Round139：單帳本檔夾帶嘅其他帳本交易略過咗要講明，
        // 唔好靜靜雞唔見筆數令用戶以為還原漏咗。
        let droppedNote = droppedOutOfScope > 0
            ? (AppLanguage.isEnglish
                ? " Skipped " + String(droppedOutOfScope)
                    + " transaction(s) outside the declared ledger."
                : "已略過 " + String(droppedOutOfScope)
                    + " 筆唔屬於宣告帳本嘅交易。")
            : ""
        if AppLanguage.isEnglish {
            return "Restore done: added " + String(inserted)
                + " transactions (duplicates skipped)"
                + (updated > 0
                    ? (mode == .overwrite
                        ? ", overwrote " + String(updated) + " transactions with the backup's edits"
                        : ", synced " + String(updated) + " updates (confirmed/deleted/split)")
                    : "")
                + "." + droppedNote
        }
        return "還原完成：新增 " + String(inserted) + " 筆交易（重複嘅已略過）"
            + (updated > 0
                ? (mode == .overwrite
                    ? "，覆寫咗 " + String(updated) + " 筆交易嘅編輯"
                    : "，同步咗 " + String(updated) + " 筆更新（確認／刪除／分帳）")
                : "")
            + "。" + droppedNote
    }
}

// MARK: - CSV / 月結單匯入

enum StatementImporter {
    /// Overnight round46：CSV／PDF 匯入檔案大小上限，同
    /// 備份還原一致。以前揀咩檔都成份讀入記憶體再切行
    /// 解析——揀錯幾百 MB 檔（或者損壞檔）會 OOM／長時間
    /// 卡死，備份嗰邊 round27 已封頂，CSV 呢邊漏咗。
    static let maxImportDataBytes = 48 * 1024 * 1024

    /// Round143 fuzz：匯入行數上限，同備份交易筆數
    /// 上限一致。48MB 入面可以塞幾百萬行細行，逐行
    /// 解析／插入以前冇上限，損壞／偽造檔會長時間
    /// 卡死；正常月結單／Ching 匯出遠低過呢個數。
    static let maxImportRows = 200_000

    /// Round7：檔案文字解碼。香港銀行舊 CSV 好多係 Big5、
    /// 內地平台係 GB18030，以前淨係試 UTF-8／UTF-16，Big5 檔
    /// 直接報「讀唔到檔案」。UTF-16 淨係有 BOM 先試，唔好將
    /// Big5 bytes 亂解做 UTF-16 亂碼。
    static func decodeText(data: Data) -> String? {
        // Overnight round59：UTF-32 BOM（FF FE 00 00／
        // 00 00 FE FF）要行先——以前俾 UTF-16 分支食咗
        // 解做夾 NUL 亂碼，成份檔匯入 0 筆又唔報錯。
        // Overnight round69 fuzz5：顯式 endian 另存冇
        // BOM（UTF-32BE／UTF-16LE）以前 UTF-8 解碼
        // 「成功」解做夾 NUL 亂碼；共用 NUL pattern
        // 推斷（ImportTextDecoder），備份同一把尺。
        if let decoded = ImportTextDecoder
            .bomOrInferredText(from: data) {
            return decoded
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let big5 = String.Encoding(rawValue:
            CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)))
        if let decoded = String(data: data, encoding: big5) {
            return decoded
        }
        let gb18030 = String.Encoding(rawValue:
            CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let decoded = String(data: data, encoding: gb18030) {
            return decoded
        }
        // Overnight round79 fuzz6：西歐銀行 CSV 用
        // Windows-1252（é／£／€ 單 byte）以前 UTF-8／
        // Big5／GB 全部解唔到就報讀唔到檔案；放最後
        // 做 fallback，唔影響中文檔解碼次序。
        return String(data: data, encoding: .windowsCP1252)
    }

    @MainActor
    static func importCSV(text: String, context: ModelContext, ledgerName: String) -> String {
        if text.utf8.count > maxImportDataBytes {
            return AppLanguage.text(
                "檔案太大（超過 48MB），唔似正常月結單，冇匯入任何數據。請揀返銀行／Ching 匯出嘅 CSV 或者文字型 PDF。",
                "This file is too large (over 48 MB) and does not look like a normal statement, so nothing was imported. Please choose a bank / Ching CSV export or a text-based PDF.")
        }
        var cleanText = text
        if cleanText.hasPrefix("\u{FEFF}") { cleanText = String(cleanText.dropFirst()) }
        let lines = splitCSVRecords(cleanText).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if lines.isEmpty { return AppLanguage.text("檔案係空嘅，冇匯入任何數據。請揀返有交易紀錄嘅 CSV／PDF。", "The file is empty — nothing was imported. Please choose a CSV / PDF that contains transactions.") }
        // Round143 fuzz：行數封頂（見 maxImportRows）——
        // 月結單匯入係直接入帳冇預覽，超限成份拒絕，
        // 唔好靜靜雞截斷一半入帳。
        if lines.count > maxImportRows + 10 {
            return AppLanguage.text(
                "檔案行數異常（超過 20 萬行），唔似正常月結單，冇匯入任何數據。請揀返銀行／Ching 匯出嘅 CSV 或者文字型 PDF。",
                "This file has an abnormal number of rows (over 200,000) and does not look like a normal statement, so nothing was imported. Please choose a bank / Ching CSV export or a text-based PDF.")
        }
        // Round6：銀行 CSV（匯豐／恒生／中銀）成日喺 header 前有戶口資料行
        // （Account Number／Statement Period…），header 唔一定係第一行；
        // 喺頭 10 行入面搵真正 header，之前嘅行當 preamble 跳過。
        // header 必須有日期欄，兼日期欄個值唔係真日期（唔好將
        // 「Statement Date,2026-12-31」呢啲資料行誤認做 header）。
        var header: CSVHeader? = nil
        var headerIsWhitespace = false
        // Overnight round32：分隔符跟 header 定，數據行唔好
        // 逐行估——tab／分號檔商戶名有兩個逗號，以前逐行
        // 計數會揀咗逗號做分隔符，成行欄位錯位變壞行。
        var headerDelimiter: Character? = nil
        var startIndex = 0
        for index in 0..<min(lines.count, 10) {
            let fields = splitCSVLine(lines[index])
            if let detected = CSVHeader(from: fields), detected.matchedCount >= 2,
               let dateIndex = detected.date, dateIndex < fields.count,
               dateValue(from: fields[dateIndex]) == nil {
                header = detected
                // PDF 抽文 header 行冇分隔符，數據行都係空白
                // 分隔（商戶名入面嘅逗號唔係欄分隔）。
                headerIsWhitespace = !lines[index].contains(",")
                    && !lines[index].contains("\t")
                    && !lines[index].contains(";")
                    && !lines[index].contains("|")
                headerDelimiter = headerIsWhitespace
                    ? nil : detectedDelimiter(in: lines[index])
                startIndex = index + 1
                break
            }
        }
        var inserted = 0
        var pendingInserted = 0
        var skipped = 0
        var duplicates = 0
        // Round7 效能＋去重：以前逐行用 predicate fetch 查指紋，
        // 大檔（幾千行）就係幾千次 DB 查詢。一次過預載現有
        // 指紋筆數，逐行 multiset 扣數——同一檔兩筆完全相同
        // 嘅真交易（冇結餘欄分）兩筆都入，再入同一檔兩筆都跳。
        var remainingFingerprints: [String: Int] = [:]
        // Overnight round18：讀唔到現有交易唔可以當「冇交易」
        // 照入——去重索引係空嘅，成份月結單會重複入帳
        // （同備份還原 Round6、Ching 匯入一致）。
        guard let existingTransactions = try? context.fetch(
            FetchDescriptor<LedgerTransaction>()) else {
            return UserFacingError.message(.importRead)
        }
        // Round159：索引 key 跟備份清洗同一把尺——庫入面
        // 舊交易指紋夾零寬／padded（損壞匯入／舊備份還原）
        // 以前 exact key 對唔上 CSV 乾淨指紋，同一檔再匯入
        // 成筆重複（備份還原 Round155 修咗，月結單漏咗）。
        // 實際儲存指紋另排 queue：標籤 sidecar 要掛返嗰筆
        // 真指紋（TagStore exact 查），唔好掛清洗版掛唔到。
        var remainingActualFingerprints: [String: [String]] = [:]
        var consumedActualFingerprints: [String: Int] = [:]
        for transaction in existingTransactions {
            let key = BackupHelper.cleanedBackupFingerprint(
                transaction.fingerprint)
            guard !key.isEmpty else { continue }
            remainingFingerprints[key, default: 0] += 1
            remainingActualFingerprints[key, default: []]
                .append(transaction.fingerprint)
        }
        if startIndex >= lines.count {
            return AppLanguage.text("檔案得表頭，冇交易行，冇匯入任何數據。請確認揀啱月份嘅月結單再試。", "The file only has a header and no transaction rows — nothing was imported. Check you picked the right month's statement and try again.")
        }
        // 自己匯出 CSV 嘅標籤要寫入 TagStore sidecar（UI／搜尋／
        // 編輯器讀嗰度，唔係 transaction.tags 欄）；帳本欄出現嘅
        // 新帳本要入帳本清單，唔係多帳本 CSV 還原塌成一個帳本。
        // 兩樣都等 save 成功先套用，save 失敗 rollback 唔留手尾。
        var importedTags: [String: [String]] = [:]
        var importedLedgerNames: [String] = []
        // Round126：匯出指紋都跟 multiset——兩筆同指紋
        // 真交易匯出再匯入要 2→2（以前 area C 同檔第
        // 二筆當複製行跳過變 2→1）。庫入面已有幾多筆
        // 就扣幾多，再入同一檔唔會變 4 筆。
        for line in lines[startIndex...] {
            let fields = splitCSVLine(
                line, forcedDelimiter: headerDelimiter)
            if fields.count < 2 { skipped += 1; continue }
            // PDF 內文可能每頁重複 header 行，見到就略過。日期欄係真日期
            // 嘅係資料行，唔可以因為商戶名有「amount/type」字眼就跳過。
            if let repeated = CSVHeader(from: fields), repeated.matchedCount >= 2,
               let repeatedDate = repeated.date, repeatedDate < fields.count,
               dateValue(from: fields[repeatedDate]) == nil { continue }
            // Round7 PDF：PDF 抽出嚟嘅行冇逗號／tab，欄位係用
            // 空白切嘅，商戶多一個字成行欄位就錯位——照 header
            // 欄序讀會將結餘當 Credit 欄，支出變巨額收入。空白
            // 行改行啟發式：剔走最後一個金額（結餘欄），方向
            // 睇 DR/CR／正負號，冇提示預設支出（月結單大部份
            // 係支出，入待確認俾用戶核對）。
            let parsed: ParsedLine?
            if header != nil && (headerIsWhitespace
                || (!line.contains(",") && !line.contains("\t")
                    && !line.contains(";")
                    && !line.contains("|"))) {
                var heuristicFields = headerIsWhitespace
                    ? line.components(separatedBy: .whitespaces)
                        .filter { !$0.isEmpty }
                    : fields
                if header?.balance != nil {
                    let amountIndexes = heuristicFields.indices.filter {
                        amountValue(from: heuristicFields[$0]) != nil
                    }
                    if amountIndexes.count >= 2, let last = amountIndexes.last {
                        heuristicFields.remove(at: last)
                    }
                }
                parsed = parseHeuristicLine(
                    fields: heuristicFields, defaultDirection: .expense)
            } else {
                parsed = parseStatementLine(fields: fields, header: header)
            }
            guard let parsed = parsed else {
                skipped += 1
                continue
            }
            // Round6：指紋用正規化欄位（引號有無、128.0 vs 128.00、
            // 日期格式唔同都撞得返），但保留結餘欄數值去分同一日
            // 同金額嘅兩筆真交易。舊版原文指紋一併查，升級後再入
            // 舊檔唔會重複。
            // 自己匯出嘅 CSV 有指紋欄：按身份去重兼保留原指紋入庫，
            // 匯出再匯入同一部機唔會全數重複，狀態改咗（待確認→
            // 已確認）再匯出匯入都撞得返。指紋欄唔合格（空白／
            // 超長／有空白字元）就當冇，跌返月結單指紋。
            // Overnight round32：v2 指紋欄位加長度前綴防「|」
            // 移位碰撞；舊版指紋一齊查，升級後再入同一檔
            // 唔會重複。parts 只計一次出兩個指紋。
            let statementFingerprints = statementFingerprints(fields: fields)
            let statementFingerprintValue = statementFingerprints.current
            // Round151：v2（previous）同 v1（legacy）一齊查
            // 舊庫，升級後再入同一檔唔重複。
            // Round155：v4 做 current，v3／v2／v1 全部
            // 照查舊庫（previous／older／legacy）。
            // Round171：v5 做 current，v4／v3／v2／v1 全部
            // 照查舊庫（previous／older／oldest／legacy），
            // 升 v5 唔會唔認舊筆再入同一檔變重複。
            // Round179：v6 做 current，v5／v4／v3／v2／v1
            // 全部照查舊庫（previous／older／oldest／
            // ancient／legacy），升 v6 唔會唔認舊筆再入
            // 同一檔變重複。
            let previousStatementFingerprint = statementFingerprints.previous
            let olderStatementFingerprint = statementFingerprints.older
            let oldestStatementFingerprint = statementFingerprints.oldest
            let ancientStatementFingerprint = statementFingerprints.ancient
            let legacyStatementFingerprint = statementFingerprints.legacy
            let legacyFingerprint = BankMessageParser.fingerprint(for: "statement|" + line)
            let exportedFingerprint = sanitizedExportedFingerprint(parsed.fingerprint)
            let fingerprint = exportedFingerprint ?? statementFingerprintValue
            // 去重查邊個指紋撞中，標籤就掛去嗰個指紋（舊版
            // 月結單指紋入庫嘅交易都掛得返）。
            var duplicateFingerprint: String? = nil
            if (remainingFingerprints[fingerprint] ?? 0) > 0 {
                duplicateFingerprint = fingerprint
            } else if (remainingFingerprints[statementFingerprintValue] ?? 0) > 0 {
                // 指紋欄俾人改過／舊版匯入用月結單指紋入咗庫。
                duplicateFingerprint = statementFingerprintValue
            } else if (remainingFingerprints[previousStatementFingerprint] ?? 0) > 0 {
                duplicateFingerprint = previousStatementFingerprint
            } else if (remainingFingerprints[olderStatementFingerprint] ?? 0) > 0 {
                duplicateFingerprint = olderStatementFingerprint
            } else if (remainingFingerprints[oldestStatementFingerprint] ?? 0) > 0 {
                duplicateFingerprint = oldestStatementFingerprint
            } else if (remainingFingerprints[ancientStatementFingerprint] ?? 0) > 0 {
                duplicateFingerprint = ancientStatementFingerprint
            } else if (remainingFingerprints[legacyStatementFingerprint] ?? 0) > 0 {
                duplicateFingerprint = legacyStatementFingerprint
            } else if (remainingFingerprints[legacyFingerprint] ?? 0) > 0 {
                duplicateFingerprint = legacyFingerprint
            }
            // 標籤收集（連重複行都收集）：原交易可能係銀行訊息
            // 入帳冇標籤，CSV 有標籤嗰陣 union 入去，唔好因為
            // 去重跳過就唔見。save 成功先寫 sidecar。
            let rowTags = BackupHelper.decodeTags(parsed.tags)
            if !rowTags.isEmpty {
                // Round159：重複行標籤掛返庫入面嗰筆嘅實際
                // 指紋（可能係變體寫法，見索引清洗），唔好
                // 掛清洗版 key 令標籤喺 UI 唔見。
                var tagKey = duplicateFingerprint ?? fingerprint
                if let duplicateFingerprint,
                   let actualQueue = remainingActualFingerprints[
                       duplicateFingerprint] {
                    let consumed = consumedActualFingerprints[
                        duplicateFingerprint] ?? 0
                    if consumed < actualQueue.count {
                        tagKey = actualQueue[consumed]
                    }
                }
                var merged = importedTags[tagKey] ?? []
                for tag in rowTags where !merged.contains(tag) {
                    merged.append(tag)
                }
                importedTags[tagKey] = merged
            }
            if let duplicateFingerprint = duplicateFingerprint {
                // 同檔重複身份嗰種冇消耗庫入面筆數，唔好扣到負數。
                if (remainingFingerprints[duplicateFingerprint] ?? 0) > 0 {
                    remainingFingerprints[duplicateFingerprint,
                                          default: 0] -= 1
                    consumedActualFingerprints[duplicateFingerprint,
                                               default: 0] += 1
                }
                duplicates += 1
                continue
            }
            // Round7 round-trip：自己匯出嘅 CSV 有分類／自訂分類
            // 欄就照用，冇先用商戶名估；戶口／備註／狀態／轉入
            // 戶口／標籤／回贈等欄一併保留，唔好匯出再匯入唔見晒。
            // Overnight round69 fuzz5：分類欄身份變體
            // （簡體「餐饮」／英文「Dining」）以前 exact
            // 對唔上跌去商戶估分類，估錯就入錯類；身份
            // 認到先用，認唔到照舊商戶估／自訂其他。
            let resolvedCategory = LedgerStats
                .categoryIdentityMatch(raw: parsed.categoryName)
                ?? (parsed.customCategoryName.isEmpty
                    ? BankMessageParser.category(
                        merchant: parsed.merchant, message: parsed.merchant)
                    : .other)
            let transaction = LedgerTransaction(
                createdAt: parsed.date,
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode,
                direction: parsed.direction,
                merchant: parsed.merchant,
                category: resolvedCategory,
                cardLast4: parsed.cardLast4,
                sender: parsed.sender,
                // Overnight round46：原始行封頂，同備份還原
                // rawMessage 上限一致，唔好一欄幾 MB 入庫。
                rawMessage: ImportFieldCap.capped(line, 4000),
                fingerprint: fingerprint,
                needsReview: parsed.needsReview,
                source: parsed.source,
                status: parsed.status,
                accountName: parsed.accountName,
                note: parsed.note,
                tags: parsed.tags
            )
            // 帳本欄有值就入嗰個帳本（全部帳本 CSV 還原唔塌成
            // 一個），對返清單同一帳本嘅顯示寫法；冇欄先用
            // caller 揀嘅帳本（銀行月結單）。
            let parsedLedger = FeatureStore.normalizedLedgerName(parsed.ledgerName)
            if parsedLedger.isEmpty {
                // caller 帳本名都正規化，padding 名唔好製造孤兒帳本。
                let fallbackLedger = FeatureStore
                    .normalizedLedgerName(ledgerName)
                transaction.ledgerName = fallbackLedger.isEmpty
                    ? "個人" : fallbackLedger
            } else {
                transaction.ledgerName = FeatureStore.canonicalLedgerName(
                    parsedLedger, among: FeatureStore.ledgers) ?? parsedLedger
                if !importedLedgerNames.contains(where: {
                    FeatureStore.ledgerMatches($0, parsedLedger)
                }) {
                    importedLedgerNames.append(parsedLedger)
                }
            }
            transaction.hkdMinor = parsed.hkdMinor
            transaction.destinationAccount = parsed.destinationAccount
            transaction.customCategoryName = LedgerSearch
                .normalizedCustomCategoryName(parsed.customCategoryName)
            transaction.splitInfo = parsed.splitInfo
            transaction.cashbackMinor = parsed.cashbackMinor
            if parsed.isTrashed {
                transaction.isTrashed = true
                transaction.trashedAt = Date()
            }
            context.insert(transaction)
            inserted += 1
            if parsed.status == .pending { pendingInserted += 1 }
        }
        do {
            try context.save()
        } catch {
            // Round21：儲存失敗唔好報「匯入完成」，rollback 埋
            // 已 insert 嘅行，唔好下次 save 靜靜雞一齊入晒。
            context.rollback()
            return UserFacingError.message(.importSave)
        }
        // save 成功先寫標籤 sidecar 同新帳本入清單（見上）。
        if !importedTags.isEmpty {
            TagStore.applyRestoredTags(importedTags, extraAllTags: [])
        }
        if !importedLedgerNames.isEmpty {
            FeatureStore.ledgers = FeatureStore.normalizedLedgers(
                FeatureStore.ledgers + importedLedgerNames)
        }
        // v4.1.13：檔案選擇器放寬咗（冇副檔名都揀得），揀錯檔要講清楚，
        // 唔好淨係報「新增 0 筆」令人以為匯入咗。全重複就唔當錯。
        if inserted == 0 && duplicates == 0 {
            return AppLanguage.text("認唔到交易行，呢個檔案可能唔係 Ching / 銀行 CSV，或者格式唔支援。冇匯入任何數據。", "No transaction rows recognised — this file may not be a Ching / bank CSV, or its format isn't supported. Nothing was imported.")
        }
        // Round7：完成訊息分開報重複同認唔到嘅行數，以前撈埋
        // 一個「略過 X 行」，用戶分唔到係重複定壞行唔見咗。
        if AppLanguage.isEnglish {
            return "Import done: added " + String(inserted)
                + " transactions, skipped " + String(duplicates)
                + " duplicates, skipped " + String(skipped)
                + " unrecognised lines."
        }
        let destinationText = pendingInserted == inserted && inserted > 0
            ? " 筆入待確認" : " 筆"
        return "匯入完成：新增 " + String(inserted) + destinationText + "，重複 "
            + String(duplicates) + " 筆已跳過，認唔到 " + String(skipped)
            + " 行已略過。"
    }

    @MainActor
    static func importPDF(url: URL, context: ModelContext, ledgerName: String) -> String {
        #if canImport(PDFKit)
        guard let document = PDFDocument(url: url) else {
            return AppLanguage.text("開唔到呢個 PDF，冇匯入任何數據。請確認檔案完整，或者改用 CSV。", "Couldn't open this PDF — nothing was imported. Make sure the file is complete, or use CSV instead.")
        }
        var text = ""
        var extractedCount = 0
        for index in 0..<document.pageCount {
            if let page = document.page(at: index), let pageText = page.string {
                // Overnight round59：PDF 檔本身封咗 48MB，
                // 但壓縮文字抽出嚟可以大好多倍——以前成份
                // 砌完先俾 importCSV 擋，砌嘅過程已經 OOM／
                // 卡死。抽到上限就停並報太大。
                extractedCount += pageText.count + 1
                if extractedCount > maxImportDataBytes {
                    return AppLanguage.text(
                        "PDF 文字太多（超過 48MB），唔似正常月結單，冇匯入任何數據。請改用銀行／Ching 匯出嘅 CSV。",
                        "This PDF contains too much text (over 48 MB) and does not look like a normal statement, so nothing was imported. Please use a bank / Ching CSV export instead.")
                }
                text += pageText + "\n"
            }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return AppLanguage.text("PDF 抽唔到文字（可能係掃描圖片），冇匯入任何數據。請改用 CSV，或者用相片辨識入帳。", "No text found in the PDF (it may be a scanned image) — nothing was imported. Please use CSV instead, or record it from a photo.")
        }
        return importCSV(text: text, context: context, ledgerName: ledgerName)
        #else
        return AppLanguage.text("呢個平台唔支援 PDF 匯入。", "PDF import isn't supported on this platform.")
        #endif
    }

    /// Round6：按 CSV record 切行，引號入面嘅換行（商戶／備註多行）
    /// 唔切開。引號唔成對（例如商戶名有吋號）就退返逐行切，
    /// 唔好將之後嘅行全部黏埋一齊。
    /// Round7：引號淨係喺欄位開頭先特殊，欄中吋號（12" 螢幕）
    /// ／引文唔再 toggle inQuotes 黏埋之後嘅行。
    private static func splitCSVRecords(_ text: String) -> [String] {
        var records: [String] = []
        var current = ""
        var inQuotes = false
        var atFieldStart = true
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char == "\"" {
                let next = text.index(after: index)
                if inQuotes && next < text.endIndex && text[next] == "\"" {
                    current.append(char)
                    current.append(text[next])
                    index = text.index(after: next)
                    continue
                }
                if inQuotes || atFieldStart {
                    inQuotes.toggle()
                    atFieldStart = false
                    current.append(char)
                    index = next
                    continue
                }
                current.append(char)
                index = next
                continue
            }
            // Swift 將 "\r\n" 當一個 Character，唔加呢個比較
            // CRLF 月結單會成份黏埋一行、匯入 0 筆。
            if (char == "\n" || char == "\r" || char == "\r\n") && !inQuotes {
                records.append(current)
                current = ""
                atFieldStart = true
                index = text.index(after: index)
                continue
            }
            if (char == "," || char == ";" || char == "\t"
                || char == "|") && !inQuotes {
                atFieldStart = true
            } else if char != " " && char != "\t"
                        && char != "\u{FEFF}" && char != "\u{00A0}" {
                // tab 之後嘅引號都係欄首引號（以前 tab 當內容，
                // 引號入面換行會俾切開）。Round147：BOM／NBSP
                // 同理，Excel BOM＋引號 header 唔好認唔到。
                atFieldStart = false
            }
            current.append(char)
            index = text.index(after: index)
        }
        if inQuotes {
            return text.components(separatedBy: .newlines)
        }
        records.append(current)
        return records
    }

    /// Round6：重複匯入指紋。欄位正規化：日期統一 yyyy-MM-dd、
    /// 金額統一兩位小數（連 DR/CR）、文字細楷兼壓縮空白、尾隨空欄剔走。
    /// 結餘等其他欄照保留數值，同一日同金額買兩次（結餘唔同）
    /// 唔會俾誤判重複。
    /// Round7：指紋日期 formatter 重用，唔好逐欄建立。
    private static let fingerprintDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func statementFingerprints(
        fields: [String]
    ) -> (current: String, previous: String, older: String,
          oldest: String, ancient: String, legacy: String) {
        // Round151 v3：(1) 文字欄用 identityKey 正規化
        // （簡繁／全形／零寬／重音 folding，同 Ching v4
        // 指紋一把尺）——以前淨 lowercased，同一檔商戶
        // 寫法由簡體變繁體（銀行改版／Excel 轉換）再匯入
        // 就成筆重複。(2) 金額用三位小數——以前 %.2f，
        // 三位小數貨幣（KWD 12.345 對 12.346）／結餘欄
        // 第三位唔同嘅兩筆撞同一指紋。v2／v1 舊指紋
        // 照計做 previous／legacy，去重查舊庫用，升級後
        // 再入同一檔唔重複；新入帳存 v3。
        // Round155 v4：(1) 日期欄帶時間嗰陣 v3 淨計到日
        // ——同日同商戶同金額、朝早同下晝兩筆真交易
        // （冇結餘欄分）指紋撞埋，先入朝早嗰筆之後下晝
        // 嗰筆俾當重複靜靜食咗。v4 非午夜時間計 epoch
        // 毫秒；午夜／淨日期維持日 part，兩種寫法照撞
        // 得返。(2) 金額 %.6f——四位小數以上（匯率／
        // 結餘欄 12.34561 對 12.34562）以前 %.3f 撞。
        // v3／v2／v1 照計做 previous／older／legacy
        // 查舊庫；代價係 v4 入庫後同一檔改做淨日期寫法
        // 再入會多一筆待確認（寧入多，唔靜默食真交易，
        // 同 Ching 指紋計 epoch 秒同一把尺）。
        // Round171 v5：金額欄貨幣標記入指紋——v4 金額
        // part 淨計數值＋DR/CR，「USD 100.00」同
        // 「HKD 100.00」同日同商戶兩筆真交易指紋撞埋，
        // 第二筆俾當重複靜靜食咗（解析嗰邊貨幣明明
        // 分得開）。v5 金額 part 加正規化貨幣代碼
        // （HK$／HKD 同一碼、裸 $ 當 HKD 同解析預設
        // 一致、¥ 當 JPY）；冇標記維持 v4 part。
        // v4／v3／v2／v1 照計做 previous／older／
        // oldest／legacy 查舊庫。
        // Round179：月結單 v6——€／£／₩／฿／₹／₱ 符號
        // 金額（同 SEK／NZD 等 amountValue 認得嘅貨幣
        // 代碼）以前 isAmountLikeField token 表冇，
        // 指紋行文字 part：「€100.00」同「€100.0」同一
        // 檔換寫法再匯入成筆重複；currencyCode 亦唔認
        // €／£／₩／฿，解析嗰邊金額跌做 HKD。v6 金額
        // part 跟 amountValue 同一把尺正規化＋符號貨幣
        // 後綴；v5 part 用舊 token 表計（舊庫照擋再
        // 匯入），v4／v3／v2／v1 照計查舊庫。
        var pairs = fields.map {
            field -> (v2: String, v3: String, v4: String,
                      v5: String, v6: String) in
            let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
            if let date = dateValue(from: trimmed) {
                let part = "d:" + fingerprintDateFormatter.string(from: date)
                var hkCalendar = Calendar(identifier: .gregorian)
                hkCalendar.timeZone = TimeZone(
                    identifier: "Asia/Hong_Kong") ?? .current
                let time = hkCalendar.dateComponents(
                    [.hour, .minute, .second, .nanosecond],
                    from: date)
                let isMidnight = time.hour == 0
                    && time.minute == 0 && time.second == 0
                    && (time.nanosecond ?? 0) == 0
                let v4Part = isMidnight
                    ? part
                    : "dt:" + String(Int(
                        (date.timeIntervalSince1970 * 1000)
                            .rounded()))
                return (part, part, v4Part, v4Part, v4Part)
            }
            let old = trimmed.lowercased()
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let new = LedgerSearch.identityKey(trimmed)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if isAmountLikeField(trimmed), let amount = amountValue(from: trimmed) {
                let hintSuffix = amount.directionHint.map {
                    $0 == .expense ? "dr" : "cr"
                } ?? ""
                let v4Amount = "a:" + String(
                    format: "%.6f", amount.value) + hintSuffix
                let currencySuffix = currencyCode(from: trimmed)
                    .map { ":" + $0 }
                    ?? (trimmed.contains("$") ? ":HKD" : "")
                // Round179：舊 token 表唔認嘅金額欄，舊
                // 世代 part 係文字 part，照舊計俾舊庫對。
                guard isAmountLikeField(trimmed, legacy: true)
                else {
                    return (old, new, new, new,
                            v4Amount + currencySuffix)
                }
                return (
                    "a:" + String(format: "%.2f", amount.value) + hintSuffix,
                    "a:" + String(format: "%.3f", amount.value) + hintSuffix,
                    v4Amount,
                    v4Amount + currencySuffix,
                    v4Amount + currencySuffix)
            }
            return (old, new, new, new, new)
        }
        while pairs.last?.v2 == "" && pairs.last?.v3 == ""
            && pairs.last?.v4 == "" && pairs.last?.v5 == ""
            && pairs.last?.v6 == "" {
            pairs.removeLast()
        }
        // Overnight round32：欄位加長度前綴，商戶／備註含
        // 「|」唔會移位同另一筆撞指紋（「a|b」+「c」vs
        // 「a」+「b|c」以前同指紋，第二筆俾當重複唔見）；
        // legacy 係舊版 join 指紋，去重查舊庫用。
        func canonical(_ parts: [String]) -> String {
            parts.map { String($0.count) + ":" + $0 }
                .joined(separator: "|")
        }
        let oldParts = pairs.map { $0.v2 }
        return (
            current: BankMessageParser.fingerprint(
                for: "statement-v6|" + canonical(pairs.map { $0.v6 })),
            previous: BankMessageParser.fingerprint(
                for: "statement-v5|" + canonical(pairs.map { $0.v5 })),
            older: BankMessageParser.fingerprint(
                for: "statement-v4|" + canonical(pairs.map { $0.v4 })),
            oldest: BankMessageParser.fingerprint(
                for: "statement-v3|" + canonical(pairs.map { $0.v3 })),
            ancient: BankMessageParser.fingerprint(
                for: "statement-v2|" + canonical(oldParts)),
            legacy: BankMessageParser.fingerprint(
                for: "statement|" + oldParts.joined(separator: "|")))
    }

    /// 成個欄位係咪純金額寫法（貨幣標記／DR/CR／千分位以外冇其他文字），
    /// 先可以喺指紋入面正規化，唔好將「Shop 123」變成金額。
    private static func isAmountLikeField(
        _ field: String, legacy: Bool = false
    ) -> Bool {
        var text = field.uppercased()
        // Round179：token 表跟 amountValue 同一把尺
        // （€／£／₩／฿／₹／₱ 符號＋SEK／NZD 等代碼
        // ＋中文貨幣名）；legacy 係 v5 以前舊表，計舊
        // 世代指紋 part 用，唔好改。
        let tokens = legacy
            ? ["HKD", "USD", "JPY", "CNY", "RMB", "EUR", "GBP", "KRW",
               "THB", "AUD", "CAD", "SGD", "TWD", "MOP", "HK$", "US$", "NT$",
               "$", "¥", "DR", "CR", ",", " ", "(", ")"]
            : ["HKD", "USD", "JPY", "CNY", "RMB", "EUR", "GBP",
               "KRW", "THB", "AUD", "CAD", "SGD", "TWD", "MOP",
               "NZD", "CHF", "MYR", "PHP", "IDR", "VND", "INR",
               "AED", "KWD", "BHD", "OMR", "SEK", "NOK", "DKK",
               "PLN", "CZK", "HUF", "TRY", "ZAR", "MXN", "BRL",
               "SAR", "QAR", "LKR", "PKR", "BDT", "MMK", "KHR",
               "BND",
               // Round239：英文長名 token（見
               // currencyCode），排淨 R 之前，
               // 唔好剝走 AUSTRALIAN 嘅 R 成欄
               // 唔合格。
               "AUSTRALIAN DOLLARS", "AUSTRALIAN DOLLAR",
               "CANADIAN DOLLARS", "CANADIAN DOLLAR",
               "SINGAPORE DOLLARS", "SINGAPORE DOLLAR",
               "NEW ZEALAND DOLLARS",
               "NEW ZEALAND DOLLAR",
               "PHILIPPINE PESOS", "PHILIPPINE PESO",
               "INDONESIAN RUPIAH", "RUPIAH",
               "VIETNAMESE DONG",
               "INDIAN RUPEES", "INDIAN RUPEE",
               // Round243：其餘英文長名
               // token（見 currencyCode），
               // 排淨 R 之前唔好剝爛長名。
               "POLISH ZLOTYS", "POLISH ZLOTY",
               "CZECH KORUNAS", "CZECH KORUNA",
               "HUNGARIAN FORINTS",
               "HUNGARIAN FORINT", "FORINTS",
               "FORINT", "TURKISH LIRAS",
               "TURKISH LIRA",
               "SOUTH AFRICAN RANDS",
               "SOUTH AFRICAN RAND",
               "BRAZILIAN REAIS",
               "BRAZILIAN REAL",
               "CAMBODIAN RIELS",
               "CAMBODIAN RIEL",
               "SWISS FRANCS", "SWISS FRANC",
               "TAIWAN DOLLARS",
               "TAIWAN DOLLAR",
               "MALAYSIAN RINGGITS", "MALAYSIAN RINGGIT",
               "THAI BAHTS", "THAI BAHT", "SOUTH KOREAN WONS", "SOUTH KOREAN WON",
               "JAPANESE YENS", "JAPANESE YEN", "CHINESE YUANS", "CHINESE YUAN",
               "BRITISH POUNDS",
               "BRITISH POUND",
               "POUND STERLING",
               "HONG KONG DOLLARS",
               "HONG KONG DOLLAR",
               "MACANESE PATACAS",
               "MACANESE PATACA",
               "BANGLADESHI TAKAS",
               "BANGLADESHI TAKA",
               "MYANMAR KYATS", "MYANMAR KYAT",
               "波蘭茲羅提", "波兰兹罗提",
               "HK$", "US$", "NT$", "MOP$", "NZ$",
               "S$", "A$", "C$", "RM", "$", "¥", "€", "£",
               "₩", "฿", "₹", "₱", "₫", "₺", "RP", "ZŁ", "KČ", "FT",
               "茲羅提", "兹罗提", "捷克克朗", "里拉",
               "匈牙利福林", "福林", "R$",
               "巴西雷亞爾", "雷亞爾",
               "港幣", "港币", "港元",
               "日圓", "日元", "人民幣", "人民币",
               "歐元", "欧元", "英鎊", "英镑", "韓元", "韩元",
               "泰銖", "泰铢", "澳門幣", "澳门币", "澳元",
               "加元", "新加坡元", "新台幣", "新台币",
               "台幣", "台币", "令吉", "紐元", "纽元",
               // Round219：緬元／kyat（見
               // currencyCode）；要排「元」之前，
               // 唔好剝剩「緬」成欄唔合格。
               "緬甸元", "緬元", "緬幣", "KYATS", "KYAT",
               // Round223：汶萊元／brunei dollar（見
               // currencyCode）；排「元」之前，唔好剝
               // 剩「汶萊」成欄唔合格。
               "汶萊元", "文萊元", "汶萊幣", "汶幣",
               "BRUNEI DOLLARS", "BRUNEI DOLLAR",
               // Round227：斯里蘭卡／巴基斯坦盧比
               // 長名排淨「盧比」之前，唔好剝剩國名
               // 成欄唔合格；淨盧比 token 一併補
               // （currencyCode 一早認 INR，金額欄
               // 以前成欄唔合格）。
               "斯里蘭卡盧比", "斯里兰卡卢比",
               "SRI LANKA RUPEES", "SRI LANKA RUPEE",
               "巴基斯坦盧比", "巴基斯坦卢比",
               "PAKISTAN RUPEES", "PAKISTAN RUPEE",
               "印度盧比", "盧比", "卢比",
               // Round235：長名貨幣 token（見
               // currencyCode），唔加成欄唔合格。
               "瑞典克朗", "SWEDISH KRONAS",
               "SWEDISH KRONA", "挪威克朗",
               "NORWEGIAN KRONER", "NORWEGIAN KRONE",
               "丹麥克朗", "丹麦克朗",
               "DANISH KRONER", "DANISH KRONE",
               "科威特第納爾", "科威特第纳尔",
               "KUWAITI DINARS", "KUWAITI DINAR",
               "巴林第納爾", "巴林第纳尔",
               "BAHRAINI DINARS", "BAHRAINI DINAR",
               "阿曼里亞爾", "阿曼里亚尔",
               "OMANI RIALS", "OMANI RIAL",
               "沙特里亞爾", "沙地里亞爾",
               "沙特里亚尔", "SAUDI RIYALS",
               "SAUDI RIYAL", "卡塔爾里亞爾",
               "卡塔尔里亚尔", "QATARI RIYALS",
               "QATARI RIYAL", "墨西哥比索",
               "MEXICAN PESOS", "MEXICAN PESO",
               "元", "圓", "円", "DR", "CR", ",", " ", "'",
               // Round203：R／蘭特（見 currencyCode）；
               // "R" 排 DR／CR 之後，唔好剝走 DR128
               // 嘅 R 令方向金額唔合格。
               "(", ")", "南非蘭特", "蘭特", "R",
               // Round207：迪拉姆（見 currencyCode）。
               "阿聯酋迪拉姆", "迪拉姆", "DIRHAMS",
               "DIRHAM",
               // Round211：៛／瑞爾（見 currencyCode）；
               // 長名排短名之前。
               "៛", "柬埔寨瑞爾", "瑞爾", "RIELS",
               "RIEL",
               // Round215：৳／塔卡（見 currencyCode）；
               // 長名排短名之前。
               "৳", "孟加拉塔卡", "塔卡", "TAKAS",
               "TAKA"]
        for token in tokens {
            text = text.replacingOccurrences(of: token, with: "")
        }
        return !text.isEmpty && text.allSatisfy { "0123456789.-+".contains($0) }
            && text.contains(where: { $0.isNumber })
    }

    /// v4.1.6：真正 CSV 解析：支援引號內逗號（"百佳, 超市" 唔切開）同引號轉義（"" 代表一個引號）。
    /// Round7：分隔符按引號外出現次數揀（逗號／tab／分號）——
    /// tab 檔商戶名有逗號以前會俾逗號切散；分號分隔（歐洲銀行）
    /// 以前成行當空白切。引號淨係欄首先特殊，欄中吋號照字面。
    /// Overnight round32：由 header 行定分隔符，數據行跟
    /// header，唔逐行估（商戶名逗號多過 tab 嗰陣逐行估
    /// 會揀錯分隔符成行錯位）。
    private static func detectedDelimiter(in line: String) -> Character? {
        func countOutsideQuotes(_ delimiter: Character) -> Int {
            var count = 0
            var inQuotes = false
            var atFieldStart = true
            var index = line.startIndex
            while index < line.endIndex {
                let char = line[index]
                if char == "\"" {
                    let next = line.index(after: index)
                    if inQuotes && next < line.endIndex && line[next] == "\"" {
                        index = line.index(after: next)
                        continue
                    }
                    if inQuotes || atFieldStart {
                        inQuotes.toggle()
                        atFieldStart = false
                    }
                    index = next
                    continue
                }
                if !inQuotes && char == delimiter { count += 1 }
                if !inQuotes && (char == "," || char == ";"
                    || char == "\t" || char == "|") {
                    atFieldStart = true
                } else if char != " " && char != "\t"
                            && char != "\u{FEFF}"
                            && char != "\u{00A0}" {
                    atFieldStart = false
                }
                index = line.index(after: index)
            }
            return count
        }
        let commaCount = countOutsideQuotes(",")
        let tabCount = countOutsideQuotes("\t")
        let semicolonCount = countOutsideQuotes(";")
        // Overnight round79 fuzz6：直線分隔（pipe）月結單
        // 以前跌去空白切，成份檔匯入 0 筆；pipe 多過
        // 逗號先揀，商戶名入面嘅 pipe 唔會搶逗號檔。
        let pipeCount = countOutsideQuotes("|")
        if tabCount > commaCount && tabCount >= semicolonCount
            && tabCount >= pipeCount {
            return "\t"
        } else if pipeCount >= 1 && pipeCount > commaCount
                    && pipeCount >= semicolonCount {
            return "|"
        } else if semicolonCount >= 1 && semicolonCount > commaCount {
            // Overnight round46：兩欄分號檔（Date;Amount）
            // 得一個分號，以前要求 >=2 跌去空白切，成份檔
            // 匯入 0 筆。分號多過逗號先揀分號，逗號檔商戶
            // 名入面嘅分號唔會搶。
            return ";"
        } else if commaCount > 0 {
            return ","
        } else if tabCount > 0 {
            return "\t"
        }
        return nil
    }

    private static func splitCSVLine(
        _ line: String, forcedDelimiter: Character? = nil
    ) -> [String] {
        guard let delimiter = forcedDelimiter
                ?? detectedDelimiter(in: line) else {
            return line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        }
        // Overnight round18：引號入面嘅首尾空白係內容，唔 trim
        // （以前逐欄 trim，匯出特登加引號保住嘅「 惠康 」再
        // 匯入靜靜雞冇咗空白）；引號外空白先係格式空白。
        // tab 之後嘅引號都係欄首引號。
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var atFieldStart = true
        var fieldWasQuoted = false
        var afterClosingQuote = false
        var pendingSpaces = ""
        func finishField() -> String {
            fieldWasQuoted
                ? current
                : current.trimmingCharacters(in: .whitespaces)
        }
        var index = line.startIndex
        while index < line.endIndex {
            let char = line[index]
            if char == "\"" {
                let next = line.index(after: index)
                if inQuotes && next < line.endIndex && line[next] == "\"" {
                    current.append("\"")
                    index = line.index(after: next)
                    continue
                }
                if inQuotes {
                    inQuotes = false
                    afterClosingQuote = true
                    index = next
                    continue
                }
                if atFieldStart {
                    current = ""
                    inQuotes = true
                    fieldWasQuoted = true
                    atFieldStart = false
                    index = next
                    continue
                }
                current.append(char)
                index = next
                continue
            }
            if char == delimiter && !inQuotes {
                fields.append(finishField())
                current = ""
                atFieldStart = true
                fieldWasQuoted = false
                afterClosingQuote = false
                pendingSpaces = ""
                index = line.index(after: index)
                continue
            }
            if afterClosingQuote && (char == " " || char == "\t") {
                pendingSpaces.append(char)
                index = line.index(after: index)
                continue
            }
            if char != " " && char != "\t"
                && char != "\u{FEFF}" && char != "\u{00A0}" {
                // Round147：BOM／NBSP 唔好食走欄首引號身份。
                atFieldStart = false
                if afterClosingQuote {
                    current += pendingSpaces
                    pendingSpaces = ""
                    afterClosingQuote = false
                }
            }
            current.append(char)
            index = line.index(after: index)
        }
        fields.append(finishField())
        return fields
    }

    /// CSV header 欄位對應（日期／商戶／金額／貨幣／方向）。
    /// Round6 香港銀行月結單變體：
    /// - 匯豐 Debit/Credit/Balance、恒生 Withdrawal/Deposit（提款／存款）、
    ///   中銀 支出／存入：金額分兩欄，邊欄有數就係邊個方向。
    /// - Balance／結餘／餘額欄永遠唔係交易金額（「結餘金額」都唔係），
    ///   唔好俾佢搶 Amount 位。
    /// - 外幣行 Original Amount + Amount (HKD)：原幣做主金額，
    ///   港幣欄入 hkdMinor；得 Amount (JPY) 呢種欄名就由欄名認貨幣。
    /// - Posting/Value Date 同 Transaction Date 並存時用交易日。
    private struct CSVHeader {
        var date: Int? = nil
        var merchant: Int? = nil
        var amount: Int? = nil
        var hkdAmount: Int? = nil
        var debit: Int? = nil
        var credit: Int? = nil
        var balance: Int? = nil
        var currency: Int? = nil
        var direction: Int? = nil
        // Round7 round-trip：自己匯出 CSV 嘅其餘欄（戶口／分類／
        // 備註／狀態／轉入戶口／標籤／回贈／寄件人／需要核對／
        // 卡尾號／分帳）再匯入嗰陣保留，唔好唔見晒。
        var account: Int? = nil
        var category: Int? = nil
        var customCategory: Int? = nil
        var destination: Int? = nil
        var note: Int? = nil
        var status: Int? = nil
        var tags: Int? = nil
        var cashback: Int? = nil
        var sender: Int? = nil
        var needsReview: Int? = nil
        var cardLast4: Int? = nil
        var splitInfo: Int? = nil
        // 自己匯出 CSV 嘅帳本／指紋／來源／是否已刪除欄：
        // 以前匯入全部忽略，帳本塌成一個、再匯入全數重複。
        var ledger: Int? = nil
        var fingerprint: Int? = nil
        var source: Int? = nil
        var trashed: Int? = nil
        /// 主金額欄名帶嘅貨幣（例如「Amount (JPY)」），冇貨幣欄嗰陣用。
        var amountCurrencyCode: String? = nil
        /// Debit/Credit 欄名帶嘅貨幣（例如「Debit (USD)」）。
        var debitCreditCurrencyCode: String? = nil
        private var dateIsPosting = false

        var matchedCount: Int {
            [date, merchant, amount, debit, credit, balance, currency, direction,
             account, category, destination, note, status, ledger, fingerprint]
                .compactMap { $0 }.count
        }

        init?(from fields: [String]) {
            var amountCandidates: [(index: Int, currency: String?, isFeeLike: Bool)] = []
            for (index, field) in fields.enumerated() {
                // Overnight round59：全形英文字母／零寬字元
                // header（「Ｄａｔｅ」「Amo\u{200B}unt」）
                // 以前 contains 對唔上，成份檔跌去啟發式
                // 解析，Debit/Credit 分欄全失。
                let lower = LedgerSearch
                    .strippingInvisibleFormatCharacters(field)
                    .folding(options: [.widthInsensitive],
                             locale: nil)
                    .lowercased()
                    .trimmingCharacters(in: .whitespaces)
                if lower.isEmpty { continue }
                // Overnight round69 fuzz5：「Available
                // Credit」／「Credit Score」／「Line of
                // Credit」／「可用貸方額度」係額度／評分
                // 欄唔係交易金額——以前搶咗 credit 位，
                // 可用額度當巨額收入入帳（round59 只擋
                // card／limit）。「Available Credit
                // Amount」跌落 amount 分支同理要擋；
                // 「Debit Card Amount」照認 amount。
                let isLimitLikeColumn = lower.contains("limit")
                    || lower.contains("available")
                    || lower.contains("score")
                    || lower.contains("credit line")
                    || lower.contains("line of credit")
                    || lower.contains("可用")
                    || lower.contains("額度")
                    || lower.contains("额度")
                    || lower.contains("評分")
                    || lower.contains("评分")
                if lower.contains("balance") || lower.contains("結餘") || lower.contains("餘額")
                    || lower.contains("结余") || lower.contains("余额") {
                    if balance == nil { balance = index }
                } else if lower.contains("dr/cr") || lower.contains("debit/credit")
                            || lower.contains("借貸") || lower.contains("借贷") {
                    if direction == nil { direction = index }
                } else if (lower.contains("debit") || lower.contains("withdrawal")
                            || lower.contains("提款") || lower.contains("支取")
                            || lower.contains("借方") || lower.hasPrefix("支出")
                            // Overnight round79 fuzz6：英式銀行
                            // Money Out／Paid Out／Outflow 欄
                            // 以前唔係 debit 位，金額欄搵唔到
                            // 成份檔跳過。
                            || lower.contains("money out")
                            || lower.contains("paid out")
                            || lower.contains("outflow")
                            || lower.contains("outgoing"))
                            // Overnight round59：「Debit Card」
                            // ／「Debit Card Last 4」係卡欄唔係
                            // 借方金額欄——以前搶咗 debit 位，
                            // 真 Amount 欄俾分欄優先序壓住，
                            // 卡尾號當金額入帳。「Credit
                            // Limit」同理唔係貸方金額。
                            && !lower.contains("card")
                            && !isLimitLikeColumn {
                    if debit == nil {
                        debit = index
                        debitCreditCurrencyCode = StatementImporter.currencyCode(from: field)
                    }
                } else if (lower.contains("deposit") || lower.contains("存款")
                            || lower.contains("存入") || lower.contains("貸方")
                            || lower.contains("贷方")
                            || lower.hasPrefix("收入")
                            || lower.contains("money in")
                            || lower.contains("paid in")
                            || lower.contains("inflow")
                            || lower.contains("incoming")
                            || lower.contains("credit"))
                            && !lower.contains("card")
                            && !isLimitLikeColumn {
                    if credit == nil {
                        credit = index
                        if debitCreditCurrencyCode == nil {
                            debitCreditCurrencyCode = StatementImporter.currencyCode(from: field)
                        }
                    }
                } else if lower.contains("date") || lower.contains("日期")
                            || lower.contains("交易日") {
                    // Overnight round79 fuzz6：Statement／
                    // Booking／Due Date 排喺 Transaction
                    // Date 之前以前搶咗日期位，成份檔交易
                    // 全部入咗月結單日／到期日。
                    let isPosting = lower.contains("posting") || lower.contains("value")
                        || lower.contains("statement")
                        || lower.contains("booking")
                        || lower.contains("due")
                        || lower.contains("expiry")
                        || lower.contains("closing")
                        || lower.contains("opening")
                        || lower.contains("記賬") || lower.contains("入賬")
                        || lower.contains("记账") || lower.contains("入账")
                        || lower.contains("結算") || lower.contains("结算")
                    if date == nil {
                        date = index
                        dateIsPosting = isPosting
                    } else if dateIsPosting && !isPosting {
                        date = index
                        dateIsPosting = false
                    }
                } else if lower.contains("轉入戶口") || lower.contains("转入户口")
                            || lower.contains("轉入帳戶") || lower.contains("转入账户")
                            || lower.contains("to account")
                            || lower.contains("destination") {
                    if destination == nil { destination = index }
                } else if lower.contains("自訂分類") || lower.contains("自订分类")
                            || lower.contains("自定义分类")
                            || lower.contains("custom category") {
                    if customCategory == nil { customCategory = index }
                } else if lower.contains("分類") || lower.contains("分类")
                            || lower.contains("category") {
                    if category == nil { category = index }
                } else if lower.contains("帳本") || lower.contains("账本")
                            || lower == "ledger" {
                    if ledger == nil { ledger = index }
                } else if lower.contains("指紋") || lower.contains("指纹")
                            || lower == "fingerprint" {
                    if fingerprint == nil { fingerprint = index }
                } else if lower.contains("來源") || lower.contains("来源")
                            || lower == "source" {
                    if source == nil { source = index }
                } else if lower.contains("已刪除") || lower.contains("已删除")
                            || lower == "trashed"
                            || lower == "deleted" || lower == "is trashed" {
                    if trashed == nil { trashed = index }
                } else if lower.contains("戶口") || lower.contains("户口")
                            || lower.contains("帳戶") || lower.contains("账户")
                            || lower.contains("賬戶") || lower == "account" {
                    if account == nil { account = index }
                } else if lower.contains("備註") || lower.contains("备注")
                            || lower == "note"
                            || lower.contains("remarks") {
                    if note == nil { note = index }
                } else if lower.contains("狀態") || lower.contains("状态")
                            || lower == "status" {
                    if status == nil { status = index }
                } else if lower.contains("標籤") || lower.contains("标签")
                            || lower == "tags" {
                    if tags == nil { tags = index }
                } else if lower.contains("回贈") || lower.contains("回赠")
                            || lower.contains("cashback") {
                    if cashback == nil { cashback = index }
                } else if lower.contains("寄件人") || lower == "sender" {
                    if sender == nil { sender = index }
                } else if lower.contains("需要核對") || lower.contains("需要核对")
                            || lower.contains("needs review") {
                    if needsReview == nil { needsReview = index }
                } else if lower.contains("卡尾號") || lower.contains("卡尾号")
                            || lower.contains("card last") {
                    if cardLast4 == nil { cardLast4 = index }
                } else if lower.contains("分帳") || lower.contains("分账")
                            || lower == "split" {
                    if splitInfo == nil { splitInfo = index }
                } else if lower.contains("merchant") || lower.contains("description")
                            || lower.contains("details") || lower.contains("particulars")
                            || lower.contains("narrative") || lower.contains("商戶")
                            || lower.contains("商户")
                            || lower.contains("商店") || lower.contains("名稱")
                            || lower.contains("名称")
                            || lower.contains("描述") || lower.contains("摘要")
                            || lower.contains("詳情") || lower.contains("详情")
                            || lower.contains("明細") || lower.contains("明细") {
                    if merchant == nil { merchant = index }
                } else if (lower.contains("amount") || lower.contains("金額")
                            || lower.contains("金额"))
                            && !isLimitLikeColumn {
                    // Overnight round79 fuzz6：Fee／Tax／
                    // Tip Amount 排喺真 Amount 之前以前
                    // 搶主金額位，手續費當交易金額入帳；
                    // 標記 fee-like，有其他金額欄嗰陣唔揀
                    // 佢，得佢一欄嗰陣照用（唔好成份跳過）。
                    let isFeeLike = lower.contains("fee")
                        || lower.contains("tax")
                        || lower.contains("tip")
                        || lower.contains("discount")
                        || lower.contains("surcharge")
                        || lower.contains("commission")
                        || lower.contains("手續費")
                        || lower.contains("手续费")
                        || lower.contains("稅費")
                        || lower.contains("税费")
                        || lower.contains("小費")
                        || lower.contains("小费")
                        || lower.contains("折扣")
                        || lower.contains("佣金")
                    amountCandidates.append(
                        (index: index,
                         currency: StatementImporter.currencyCode(from: field),
                         isFeeLike: isFeeLike))
                } else if lower.contains("currency") || lower.contains("貨幣")
                            || lower.contains("货币")
                            || lower.contains("幣別") || lower.contains("币别")
                            || lower.contains("幣種") || lower.contains("币种") {
                    if currency == nil { currency = index }
                } else if lower.contains("direction") || lower.contains("方向")
                            || lower.contains("收支") || lower.contains("type")
                            || lower.contains("類型") || lower.contains("类型") {
                    if direction == nil { direction = index }
                }
            }
            // 主金額：優先非港幣標籤嗰欄（外幣原額），港幣標籤欄做 hkdAmount；
            // 得一欄 Amount (HKD) 就佢係主金額。
            let preferredCandidates = amountCandidates.contains {
                !$0.isFeeLike
            } ? amountCandidates.filter { !$0.isFeeLike }
                : amountCandidates
            if let primary = preferredCandidates.first(where: { $0.currency != "HKD" })
                ?? preferredCandidates.first {
                amount = primary.index
                amountCurrencyCode = primary.currency
                hkdAmount = preferredCandidates.first {
                    $0.index != primary.index && $0.currency == "HKD"
                }?.index
            }
            if matchedCount == 0 { return nil }
        }
    }

    private struct ParsedLine {
        var date: Date
        var merchant: String
        var amountMinor: Int
        var currencyCode: String
        var direction: TransactionDirection
        /// 原檔港幣金額（外幣行嘅 Amount (HKD) 欄；港幣行等於 amountMinor）。
        var hkdMinor: Int = 0
        // Round7 round-trip 欄；銀行月結單冇呢啲欄就用預設值
        // （入待確認、戶口「銀行」、備註「月結單匯入」）。
        var accountName: String = "銀行"
        var note: String = "月結單匯入"
        var status: TransactionStatus = .pending
        var categoryName: String = ""
        var customCategoryName: String = ""
        var destinationAccount: String = ""
        var tags: String = ""
        var cashbackMinor: Int = 0
        var sender: String? = nil
        var needsReview: Bool = false
        var cardLast4: String? = nil
        var splitInfo: String = ""
        var ledgerName: String = ""
        var fingerprint: String = ""
        var source: TransactionSource = .manual
        var isTrashed: Bool = false
    }

    /// 匯出指紋欄消毒：空白／超長／含空白字元當冇指紋欄，
    /// 跌返月結單指紋，唔俾損壞 CSV 寫入古怪身份。
    static func sanitizedExportedFingerprint(_ raw: String) -> String? {
        // Round159：指紋欄夾零寬／不可見字元以前原樣入庫
        // （唔係 whitespace，守衛擋唔到）——同庫入面乾淨
        // 版對唔上，匯出再匯入成筆重複，標籤 key 亦掛錯。
        // 跟備份清洗同一把尺（剝不可見＋trim）先驗長度／
        // 內部空白；淨不可見變空當冇指紋欄，跌返月結單
        // 指紋。超長清洗版唔行 backup-long hash（匯出指紋
        // 上限 256，超咗當唔合格照舊）。
        let trimmed = LedgerSearch
            .strippingInvisibleFormatCharacters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 256,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        else { return nil }
        return trimmed
    }

    /// 來源欄文字（匯出寫中文 label）對返 TransactionSource；
    /// 認唔到／冇欄就 manual（既有行為）。
    private static func sourceValue(from field: String) -> TransactionSource {
        // Overnight round69 fuzz5：來源欄變體（全形、
        // 簡體、冇空格「CSV匯入」）以前認唔到跌 manual。
        let key = LedgerSearch
            .strippingInvisibleFormatCharacters(field)
            .folding(options: [.widthInsensitive], locale: nil)
            .lowercased()
            .filter {
                !$0.isWhitespace && $0 != "-" && $0 != "_"
            }
        switch key {
        case "捷徑自動匯入", "捷径自动导入", "shortcut",
             "shortcutautoimport":
            return .shortcut
        case "貼上測試", "贴上测试", "pastetest":
            return .pasteTest
        case "csv匯入", "csv导入", "csvimport":
            return .csvImport
        default:
            return .manual
        }
    }

    /// 由欄位文字認貨幣；認唔到回 nil（呼叫方預設 HKD）。
    /// ¥ → JPY、元 → HKD（要先認其他貨幣，唔好俾「元」搶走美元／日圓）。
    private static func currencyCode(from text: String) -> String? {
        let lower = text.lowercased()
        // Overnight round79 fuzz6：簡體貨幣名同 S$／
        // A$／C$／NZ$／RM／₹／₱ 縮寫以前認唔到，金額
        // 跌做 HKD（S$128 變港幣 128）。
        if lower.contains("hk$") || lower.contains("港幣") || lower.contains("港币")
            || lower.contains("港元") { return "HKD" }
        if lower.contains("us$") || lower.contains("美元") || lower.contains("美金") { return "USD" }
        if lower.contains("日圓") || lower.contains("日元") || lower.contains("日幣")
            || lower.contains("日币") { return "JPY" }
        if lower.contains("人民幣") || lower.contains("人民币")
            || lower.contains("人仔") { return "CNY" }
        if lower.contains("歐元") || lower.contains("欧元") { return "EUR" }
        if lower.contains("英鎊") || lower.contains("英镑") { return "GBP" }
        if lower.contains("韓元") || lower.contains("韩元") || lower.contains("韓圓")
            || lower.contains("韓幣") || lower.contains("韩币") { return "KRW" }
        if lower.contains("泰銖") || lower.contains("泰铢") || lower.contains("泰幣")
            || lower.contains("泰币") { return "THB" }
        if lower.contains("澳門幣") || lower.contains("澳门币") || lower.contains("澳門元")
            || lower.contains("澳门元") { return "MOP" }
        // Round239：英文長名（australian／
        // canadian／singapore／new zealand
        // dollar、philippine peso、indonesian
        // rupiah、vietnamese dong、indian
        // rupee，AI／收據一早認）以前月結單
        // 金額欄解析跌做 HKD（amountCheck 仲
        // 會成欄唔合格）、指紋貨幣後綴又冇，
        // 金額差幾倍。淨「比索／盾」多國共用
        // 照舊唔估；v6 金額 part 已正規化＋
        // 貨幣後綴，唔使升世代，v5 舊 token
        // 表不變，舊庫照擋再匯入。
        if lower.contains("australian dollar") {
            return "AUD"
        }
        if lower.contains("canadian dollar") {
            return "CAD"
        }
        if lower.contains("singapore dollar") {
            return "SGD"
        }
        if lower.contains("new zealand dollar") {
            return "NZD"
        }
        if lower.contains("philippine peso") {
            return "PHP"
        }
        if lower.contains("indonesian rupiah")
            || lower.contains("rupiah") {
            return "IDR"
        }
        if lower.contains("vietnamese dong") {
            return "VND"
        }
        if lower.contains("indian rupee") {
            return "INR"
        }
        if lower.contains("澳元") || lower.contains("澳幣") || lower.contains("澳币")
            || lower.contains("a$") { return "AUD" }
        if lower.contains("加元") || lower.contains("加幣") || lower.contains("加币")
            || lower.contains("c$") { return "CAD" }
        if lower.contains("新加坡元") || lower.contains("坡幣") || lower.contains("坡币")
            || lower.contains("星幣") || lower.contains("s$") { return "SGD" }
        if lower.contains("新台幣") || lower.contains("新台币") || lower.contains("台幣")
            || lower.contains("台币") || lower.contains("nt$") { return "TWD" }
        if lower.contains("紐元") || lower.contains("纽元") || lower.contains("紐幣")
            || lower.contains("纽币") || lower.contains("nz$") { return "NZD" }
        if lower.contains("瑞士法郎") { return "CHF" }
        if lower.contains("令吉") || lower.contains("馬幣")
            || lower.contains("马币") { return "MYR" }
        // Round179：€／£／₩／฿ 符號以前認唔到——
        // 「€100」金額欄解析跌做 HKD、指紋貨幣後綴
        // 又冇，同 Ching normalizedCurrencyCode 唔
        // 一致（嗰邊一早認符號）。
        if lower.contains("€") { return "EUR" }
        if lower.contains("£") { return "GBP" }
        if lower.contains("₩") { return "KRW" }
        if lower.contains("฿") { return "THB" }
        // Round227：斯里蘭卡／巴基斯坦盧比長名
        // 以前俾下面淨「盧比」當 INR（後備匯率一早
        // 有 LKR／PKR，金額差幾倍）；長名要排淨
        // 盧比之前認。淨盧比照舊 INR（多國共用
        // 唔估嗰陣維持既有約定）；v6 已正規化＋
        // 貨幣後綴唔使升世代，v5 舊 token 表不變。
        if lower.contains("斯里蘭卡盧比")
            || lower.contains("斯里兰卡卢比")
            || lower.contains("sri lanka rupee") {
            return "LKR"
        }
        if lower.contains("巴基斯坦盧比")
            || lower.contains("巴基斯坦卢比")
            || lower.contains("pakistan rupee") {
            return "PKR"
        }
        if lower.contains("₹") || lower.contains("盧比")
            || lower.contains("卢比") { return "INR" }
        if lower.contains("₱") || lower.contains("菲律賓比索")
            || lower.contains("菲律宾比索") { return "PHP" }
        // Round183：₫／Rp 符號以前認唔到——parser
        // 一早認 ₫=VND／Rp=IDR，月結單「₫100,000」
        // 金額欄解析跌做 HKD、指紋貨幣後綴又冇，
        // 金額差幾百倍。Rp 要貼住數字／空格先算，
        // 商戶名入面嘅 RP 唔誤中（同 RM 同一把尺）。
        if lower.contains("₫")
            || lower.contains("越南盾") { return "VND" }
        if lower.contains("印尼盾") { return "IDR" }
        // Round187：₺／里拉符號以前認唔到——AI 嗰邊
        // 一早認 ₺=TRY，月結單「₺100.00」金額欄解析
        // 跌做 HKD（amountCheck 仲會成欄唔合格）、
        // 指紋貨幣後綴又冇，金額差成倍。v6 金額 part
        // 已正規化＋貨幣後綴，唔使升世代；v5 舊 token
        // 表不變，舊庫照擋再匯入。
        if lower.contains("₺") || lower.contains("里拉") {
            return "TRY"
        }
        // Round191：zł／Kč 符號以前認唔到——AI 嗰邊
        // 一早認 zł=PLN／Kč=CZK，月結單「zł100.00」
        // ／「100 Kč」金額欄解析跌做 HKD（amountCheck
        // 仲會成欄唔合格）、指紋貨幣後綴又冇，金額
        // 差幾倍。v6 金額 part 已正規化＋貨幣後綴，
        // 唔使升世代；v5 舊 token 表不變，舊庫照擋
        // 再匯入。淨「克朗」唔認（SEK／NOK／DKK／
        // CZK 都有克朗，唔估）。
        if lower.contains("zł") || lower.contains("茲羅提")
            || lower.contains("兹罗提") { return "PLN" }
        if lower.contains("kč")
            || lower.contains("捷克克朗") { return "CZK" }
        // Round195：Ft／福林符號以前認唔到——AI 一早認
        // forint=HUF，月結單「Ft1000.00」／「1000 Ft」
        // 金額欄解析跌做 HKD（amountCheck 仲會成欄唔
        // 合格）、指紋貨幣後綴又冇，金額差幾十倍。Ft
        // 要貼住數字／空格先算（同 Rp／RM 同一把尺），
        // 商戶名 FTSE 唔誤中；v6 金額 part 已正規化＋
        // 貨幣後綴，唔使升世代，v5 舊 token 表不變，
        // 舊庫照擋再匯入。
        if lower.contains("福林") { return "HUF" }
        let trimmedUpper = text.trimmingCharacters(
            in: .whitespacesAndNewlines).uppercased()
        if trimmedUpper == "FT"
            || (trimmedUpper.hasPrefix("FT")
                && trimmedUpper.dropFirst(2).first.map {
                    $0.isNumber || $0 == " "
                } == true)
            || (trimmedUpper.hasSuffix("FT")
                && trimmedUpper.dropLast(2).last.map {
                    $0.isNumber || $0 == " "
                } == true) {
            return "HUF"
        }
        // Round199：R$／雷亞爾符號以前認唔到——
        // AI 一早認 real=BRL，月結單「R$100.00」
        // 金額欄解析跌做 HKD（amountCheck 仲會成
        // 欄唔合格，$ 後綴指紋仲當 HKD）、指紋
        // 貨幣後綴又冇，金額差幾倍。v6 金額 part
        // 已正規化＋貨幣後綴，唔使升世代；v5 舊
        // token 表不變，舊庫照擋再匯入。
        if lower.contains("r$")
            || lower.contains("雷亞爾") { return "BRL" }
        // Round203：R／蘭特符號以前認唔到——AI 一早
        // 認 rand=ZAR，月結單「R100.00」／
        // 「南非蘭特50」金額欄解析跌做 HKD
        // （amountCheck 仲會成欄唔合格）、指紋貨幣
        // 後綴又冇，金額差幾倍。R 要貼住數字／空格
        // 先算（同 Ft／Rp 同一把尺，R$ 上面已先認
        // BRL，RP／RM 跟住唔誤中）；v6 金額 part
        // 已正規化＋貨幣後綴，唔使升世代；v5 舊
        // token 表不變，舊庫照擋再匯入。
        if lower.contains("蘭特") { return "ZAR" }
        // Round207：迪拉姆符號金額以前認唔到——parser
        // 一早認迪拉姆=AED、AI 一早認 dirham，月結單
        // 「迪拉姆100.00」金額欄解析跌做 HKD
        // （amountCheck 仲會成欄唔合格）、指紋貨幣後綴
        // 又冇，金額差幾倍。v6 金額 part 已正規化＋
        // 貨幣後綴，唔使升世代；v5 舊 token 表不變，
        // 舊庫照擋再匯入。
        if lower.contains("迪拉姆")
            || lower.contains("dirham") { return "AED" }
        // Round211：៛／瑞爾符號金額以前認唔到——AI
        // 一早認 riel=KHR、後備匯率一早有 KHR，月結
        // 單「៛10000」／「瑞爾10000」金額欄解析跌做
        // HKD（amountCheck 仲會成欄唔合格）、指紋貨幣
        // 後綴又冇，金額差幾百倍。v6 金額 part 已
        // 正規化＋貨幣後綴，唔使升世代；v5 舊 token
        // 表不變，舊庫照擋再匯入。
        if lower.contains("៛") || lower.contains("瑞爾")
            || lower.contains("riel") { return "KHR" }
        // Round215：৳／塔卡符號金額以前認唔到——AI
        // 一早認 taka=BDT、後備匯率一早有 BDT，月結
        // 單「৳100.00」／「塔卡100.00」金額欄解析跌
        // 做 HKD（amountCheck 仲會成欄唔合格）、指紋
        // 貨幣後綴又冇，金額差十幾倍。taka 要成字
        // 先算，Takashimaya 唔誤中；v6 金額 part 已
        // 正規化＋貨幣後綴，唔使升世代，v5 舊 token
        // 表不變，舊庫照擋再匯入。
        if lower.contains("৳") || lower.contains("塔卡")
            || lower.range(
                of: "(?<![a-z])takas?(?![a-z])",
                options: .regularExpression) != nil {
            return "BDT"
        }
        // Round219：緬元／kyat 符號金額以前認唔到
        // ——AI 一早認 kyat=MMK、後備匯率一早有
        // MMK，月結單「緬元10000」／「kyat10000」
        // 金額欄解析跌做 HKD（「緬元」仲俾下面
        // 「元」當港幣，amountCheck 成欄唔合格）、
        // 指紋貨幣後綴又冇，金額差幾百倍。kyat 要
        // 成字先算，Kyatshop 唔誤中；v6 金額 part
        // 已正規化＋貨幣後綴，唔使升世代，v5 舊
        // token 表不變，舊庫照擋再匯入。
        if lower.contains("緬元")
            || lower.contains("緬甸元")
            || lower.contains("緬幣")
            || lower.range(
                of: "(?<![a-z])kyats?(?![a-z])",
                options: .regularExpression) != nil {
            return "MMK"
        }
        // Round223：汶萊元／brunei dollar 符號金額
        // 以前認唔到——AI 一早認 brunei dollar=BND、
        // 後備匯率一早有 BND，月結單「汶萊元100.00」
        // 金額欄解析跌做 HKD（「汶萊元」仲俾下面
        // 「元」當港幣，amountCheck 成欄唔合格）、
        // 指紋貨幣後綴又冇，金額差幾倍。v6 金額
        // part 已正規化＋貨幣後綴，唔使升世代，v5
        // 舊 token 表不變，舊庫照擋再匯入。
        if lower.contains("汶萊元")
            || lower.contains("文萊元")
            || lower.contains("汶萊幣")
            || lower.contains("汶幣")
            || lower.contains("brunei dollar") {
            return "BND"
        }
        // Round235：其餘支援貨幣長名（瑞典／挪威／
        // 丹麥克朗、科威特／巴林第納爾、阿曼／
        // 沙特／卡塔爾里亞爾、墨西哥比索，後備
        // 匯率一早有 SEK／NOK／DKK／KWD／BHD／
        // OMR／SAR／QAR／MXN）以前月結單金額欄
        // 解析跌做 HKD（amountCheck 仲會成欄唔
        // 合格）、指紋貨幣後綴又冇，金額差幾倍。
        // 淨「克朗／第納爾／里亞爾／比索」多國
        // 共用照舊唔估；v6 金額 part 已正規化＋
        // 貨幣後綴，唔使升世代，v5 舊 token 表
        // 不變，舊庫照擋再匯入。
        if lower.contains("瑞典克朗")
            || lower.contains("swedish krona") {
            return "SEK"
        }
        if lower.contains("挪威克朗")
            || lower.contains("norwegian krone") {
            return "NOK"
        }
        if lower.contains("丹麥克朗")
            || lower.contains("丹麦克朗")
            || lower.contains("danish krone") {
            return "DKK"
        }
        if lower.contains("科威特第納爾")
            || lower.contains("科威特第纳尔")
            || lower.contains("kuwaiti dinar") {
            return "KWD"
        }
        if lower.contains("巴林第納爾")
            || lower.contains("巴林第纳尔")
            || lower.contains("bahraini dinar") {
            return "BHD"
        }
        if lower.contains("阿曼里亞爾")
            || lower.contains("阿曼里亚尔")
            || lower.contains("omani rial") {
            return "OMR"
        }
        if lower.contains("沙特里亞爾")
            || lower.contains("沙地里亞爾")
            || lower.contains("沙特里亚尔")
            || lower.contains("saudi riyal") {
            return "SAR"
        }
        if lower.contains("卡塔爾里亞爾")
            || lower.contains("卡塔尔里亚尔")
            || lower.contains("qatari riyal") {
            return "QAR"
        }
        if lower.contains("墨西哥比索")
            || lower.contains("mexican peso") {
            return "MXN"
        }
        // Round243：其餘支援貨幣英文長名
        // （polish zloty／czech koruna／
        // hungarian forint／turkish lira／
        // south african rand／brazilian
        // real／cambodian riel／swiss
        // franc／taiwan dollar／malaysian
        // ringgit／thai baht／south
        // korean won／japanese yen／
        // chinese yuan／british pound／
        // hong kong dollar／macanese
        // pataca／bangladeshi taka／
        // myanmar kyat，後備匯率一早有）
        // 以前月結單金額欄解析跌做 HKD
        // （amountCheck 成欄唔合格）、
        // 指紋貨幣後綴又冇，金額差幾倍。
        // v6 已正規化＋貨幣後綴唔使升
        // 世代，v5 舊 token 表不變。
        if lower.contains("polish zloty")
            || lower.contains("波蘭茲羅提") {
            return "PLN"
        }
        if lower.contains("czech koruna") {
            return "CZK"
        }
        if lower.contains("hungarian forint")
            || lower.contains("forint") {
            return "HUF"
        }
        if lower.contains("turkish lira") {
            return "TRY"
        }
        if lower.contains("south african rand") {
            return "ZAR"
        }
        if lower.contains("brazilian real")
            || lower.contains("brazilian reais") {
            return "BRL"
        }
        if lower.contains("cambodian riel") {
            return "KHR"
        }
        if lower.contains("swiss franc") {
            return "CHF"
        }
        if lower.contains("taiwan dollar") {
            return "TWD"
        }
        if lower.contains("malaysian ringgit") {
            return "MYR"
        }
        if lower.contains("thai baht") {
            return "THB"
        }
        if lower.contains("south korean won") {
            return "KRW"
        }
        if lower.contains("japanese yen") {
            return "JPY"
        }
        if lower.contains("chinese yuan") {
            return "CNY"
        }
        if lower.contains("british pound")
            || lower.contains("pound sterling") {
            return "GBP"
        }
        if lower.contains("hong kong dollar") {
            return "HKD"
        }
        if lower.contains("macanese pataca") {
            return "MOP"
        }
        if lower.contains("bangladeshi taka") {
            return "BDT"
        }
        if lower.contains("myanmar kyat") {
            return "MMK"
        }
        if trimmedUpper == "R"
            || (trimmedUpper.hasPrefix("R")
                && trimmedUpper.dropFirst(1).first.map {
                    $0.isNumber || $0 == " "
                } == true)
            || (trimmedUpper.hasSuffix("R")
                && trimmedUpper.dropLast(1).last.map {
                    $0.isNumber || $0 == " "
                } == true) {
            return "ZAR"
        }
        if trimmedUpper == "RP"
            || (trimmedUpper.hasPrefix("RP")
                && trimmedUpper.dropFirst(2).first.map {
                    $0.isNumber || $0 == " "
                } == true)
            || (trimmedUpper.hasSuffix("RP")
                && trimmedUpper.dropLast(2).last.map {
                    $0.isNumber || $0 == " "
                } == true) {
            return "IDR"
        }
        if trimmedUpper == "RM"
            || (trimmedUpper.hasPrefix("RM")
                && trimmedUpper.dropFirst(2).first.map {
                    $0.isNumber || $0 == " "
                } == true)
            || (trimmedUpper.hasSuffix("RM")
                && trimmedUpper.dropLast(2).last.map {
                    $0.isNumber || $0 == " "
                } == true) {
            return "MYR"
        }
        // Round6：貨幣欄就咁寫「KRW/THB/AUD…」都要認到（之前得
        // HKD/USD/JPY/CNY/EUR/GBP 子字串，KRW 行會當咗港幣）。
        // 用成個 token 對，唔好俾商戶名入面嘅 AUDI 之類誤中。
        // Overnight round22：認得嘅貨幣跟匯率後備表（唯一清單）
        // ——以前得 15 種，自己匯出嘅 VND／KWD／MYR 等 27 種
        // 貨幣再匯入認唔到跌做 HKD，VND 100,000 變 HKD
        // 100,000.00（10,000,000 minor），金額同貨幣全錯。
        let knownCodes = Set(FeatureStore.fallbackExchangeRates.keys)
        let tokens = text.uppercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        for token in tokens {
            if token == "RMB" { return "CNY" }
            if knownCodes.contains(token) { return token }
        }
        if lower.contains("¥") { return "JPY" }
        if lower.contains("元") { return "HKD" }
        return nil
    }

    /// 解析一個金額欄位：支援括號負數「(1,234.50)」、千分位逗號、貨幣標記。
    /// 連續 8 位以上純數字（戶口號／參考編號）唔當金額，回 nil。
    /// 回傳已帶正負號嘅數值、有冇貨幣標記、有冇小數兩位。
    private static func amountValue(from field: String) -> (value: Double, hasCurrencyMarker: Bool, hasTwoDecimals: Bool, directionHint: TransactionDirection?)? {
        // Overnight round32：全形數字／歐洲小數逗號正規化
        // （「128,50」以前變 12850 大 100 倍）。
        var text = AmountTextNormalizer.normalized(
            field.trimmingCharacters(in: .whitespaces))
        if text.isEmpty { return nil }
        // Round6：匯豐等金額欄寫「128.00 DR／30,000.00 CR」，DR/CR
        // 係方向，唔剝走會當正數收入。尾隨負號「128.00-」同樣係支出。
        var hint: TransactionDirection? = nil
        let upper = text.uppercased()
        // Overnight round69 fuzz5：DR/CR 寫法變體——
        // 前綴冇空格「CR128.00」、帶點「128.00 Dr.」／
        // 「Cr.128.00」以前認唔到方向兼成欄唔合格跳過。
        // 前綴後面要係數字／貨幣／括號先算，商戶名
        // 「DRAGON」唔會誤中；尾隨前面要係數字／空格／
        // 括號，同舊規則一致。
        let suffixMarkers = ["DR.", "CR.", "DR", "CR"]
        var strippedMarker = false
        for marker in suffixMarkers where upper.hasSuffix(marker) {
            let before = upper.dropLast(marker.count).last
            if before == nil || before == " " || before == "."
                || before == ")" || (before?.isNumber ?? false) {
                hint = marker.hasPrefix("DR") ? .expense : .income
                text = String(text.dropLast(marker.count))
                    .trimmingCharacters(in: .whitespaces)
                strippedMarker = true
            }
            break
        }
        if !strippedMarker {
            for marker in suffixMarkers where upper.hasPrefix(marker) {
                let after = upper.dropFirst(marker.count).first
                if after == nil || after == " "
                    || after == "$" || after == "¥"
                    || after == "(" || after == "-" || after == "+"
                    || (after?.isNumber ?? false) {
                    hint = marker.hasPrefix("DR")
                        ? .expense : .income
                    text = String(text.dropFirst(marker.count))
                        .trimmingCharacters(in: .whitespaces)
                }
                break
            }
        }
        var negative = false
        if text.hasPrefix("(") && text.hasSuffix(")") {
            negative = true
            text = String(text.dropFirst().dropLast())
        } else if text.hasSuffix(")"),
                  let parenIndex = text.firstIndex(of: "("),
                  text.filter({ $0 == "(" }).count == 1,
                  !text[..<parenIndex].contains(
                    where: { $0.isNumber }) {
            // Overnight round79 fuzz6：「HK$(128.00)」
            // 括號喺貨幣標記之後以前唔當負數，支出變
            // 收入（Ching 同步修）。
            negative = true
            text = String(text[..<parenIndex])
                + String(text[text.index(after: parenIndex)..<text.index(before: text.endIndex)])
        }
        if text.hasSuffix("-") && text.count > 1 {
            negative = true
            text = String(text.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        let hasCurrencyMarker = currencyCode(from: text) != nil || text.contains("$") || text.contains("¥")
        // Round7：成個欄位必須係金額寫法——以前淨係抽數字，
        // 「惠康128」「Shop 123」都變金額 128，啟發式解析會將
        // 商戶欄當金額入帳。字母只准係貨幣標記。
        var amountCheck = text.uppercased()
        for token in ["HKD", "USD", "JPY", "CNY", "RMB", "EUR", "GBP",
                      "KRW", "THB", "AUD", "CAD", "SGD", "TWD", "MOP",
                      "NZD", "CHF", "MYR", "PHP", "IDR", "VND", "INR",
                      "AED", "KWD", "BHD", "OMR", "SEK", "NOK", "DKK",
                      "PLN", "CZK", "HUF", "TRY", "ZAR", "MXN", "BRL",
                      "SAR", "QAR", "LKR", "PKR", "BDT", "MMK", "KHR",
                      "BND",
                      // Round239：英文長名 token
                      // （見 currencyCode），排淨
                      // R 之前，唔加成欄唔合格。
                      "AUSTRALIAN DOLLARS",
                      "AUSTRALIAN DOLLAR",
                      "CANADIAN DOLLARS",
                      "CANADIAN DOLLAR",
                      "SINGAPORE DOLLARS",
                      "SINGAPORE DOLLAR",
                      "NEW ZEALAND DOLLARS",
                      "NEW ZEALAND DOLLAR",
                      "PHILIPPINE PESOS",
                      "PHILIPPINE PESO",
                      "INDONESIAN RUPIAH", "RUPIAH",
                      "VIETNAMESE DONG",
                      "INDIAN RUPEES", "INDIAN RUPEE",
                      // Round243：其餘英文長名
                      // token（見 currencyCode），
                      // 排淨 R 之前唔好剝爛長名。
                      "POLISH ZLOTYS", "POLISH ZLOTY",
                      "CZECH KORUNAS", "CZECH KORUNA",
                      "HUNGARIAN FORINTS",
                      "HUNGARIAN FORINT", "FORINTS",
                      "FORINT", "TURKISH LIRAS",
                      "TURKISH LIRA",
                      "SOUTH AFRICAN RANDS",
                      "SOUTH AFRICAN RAND",
                      "BRAZILIAN REAIS",
                      "BRAZILIAN REAL",
                      "CAMBODIAN RIELS",
                      "CAMBODIAN RIEL",
                      "SWISS FRANCS", "SWISS FRANC",
                      "TAIWAN DOLLARS",
                      "TAIWAN DOLLAR",
                      "MALAYSIAN RINGGITS", "MALAYSIAN RINGGIT",
                      "THAI BAHTS", "THAI BAHT", "SOUTH KOREAN WONS", "SOUTH KOREAN WON",
                      "JAPANESE YENS", "JAPANESE YEN", "CHINESE YUANS", "CHINESE YUAN",
                      "BRITISH POUNDS",
                      "BRITISH POUND",
                      "POUND STERLING",
                      "HONG KONG DOLLARS",
                      "HONG KONG DOLLAR",
                      "MACANESE PATACAS",
                      "MACANESE PATACA",
                      "BANGLADESHI TAKAS",
                      "BANGLADESHI TAKA",
                      "MYANMAR KYATS", "MYANMAR KYAT",
                      "波蘭茲羅提", "波兰兹罗提",
                      "HK$", "US$", "NT$", "MOP$", "NZ$",
                      "S$", "A$", "C$", "RM", "$", "¥", "€", "£",
                      "₩", "฿", "₹", "₱", "₫", "₺", "RP", "ZŁ", "KČ", "FT",
                      "茲羅提", "兹罗提", "捷克克朗", "里拉",
                      "匈牙利福林", "福林", "R$",
                      "巴西雷亞爾", "雷亞爾",
                      // Round203：R／蘭特（見上）；R$ 排
                      // R 之前，唔好將 R$100 剝剩 $100。
                      "南非蘭特", "蘭特", "R",
                      // Round207：迪拉姆（見上）；長名
                      // 排短名之前，唔好剝剩「阿聯酋」。
                      "阿聯酋迪拉姆", "迪拉姆", "DIRHAMS",
                      "DIRHAM",
                      // Round211：៛／瑞爾（見上）。
                      "៛", "柬埔寨瑞爾", "瑞爾", "RIELS",
                      "RIEL",
                      // Round215：৳／塔卡（見上）。
                      "৳", "孟加拉塔卡", "塔卡", "TAKAS",
                      "TAKA",
                      "港幣", "港币", "港元",
                      "日圓", "日元", "人民幣", "人民币",
                      "歐元", "欧元", "英鎊", "英镑", "韓元", "韩元",
                      "泰銖", "泰铢", "澳門幣", "澳门币", "澳元",
                      "加元", "新加坡元", "新台幣", "新台币",
                      "台幣", "台币", "令吉", "紐元", "纽元",
                      // Round219：緬元／kyat（見上）；
                      // 排「元」之前，唔好剝剩「緬」。
                      "緬甸元", "緬元", "緬幣", "KYATS",
                      "KYAT",
                      // Round223：汶萊元／brunei
                      // dollar（見上）；排「元」之前，
                      // 唔好剝剩「汶萊」。
                      "汶萊元", "文萊元", "汶萊幣", "汶幣",
                      "BRUNEI DOLLARS", "BRUNEI DOLLAR",
                      // Round227：同上，長名排淨
                      // 「盧比」之前。
                      "斯里蘭卡盧比", "斯里兰卡卢比",
                      "SRI LANKA RUPEES",
                      "SRI LANKA RUPEE",
                      "巴基斯坦盧比", "巴基斯坦卢比",
                      "PAKISTAN RUPEES",
                      "PAKISTAN RUPEE",
                      "印度盧比", "盧比", "卢比",
                      // Round235：長名貨幣 token
                      // （見 currencyCode），唔加
                      // 成欄唔合格跳過。
                      "瑞典克朗", "SWEDISH KRONAS",
                      "SWEDISH KRONA", "挪威克朗",
                      "NORWEGIAN KRONER",
                      "NORWEGIAN KRONE", "丹麥克朗",
                      "丹麦克朗", "DANISH KRONER",
                      "DANISH KRONE", "科威特第納爾",
                      "科威特第纳尔",
                      "KUWAITI DINARS", "KUWAITI DINAR",
                      "巴林第納爾", "巴林第纳尔",
                      "BAHRAINI DINARS",
                      "BAHRAINI DINAR", "阿曼里亞爾",
                      "阿曼里亚尔", "OMANI RIALS",
                      "OMANI RIAL", "沙特里亞爾",
                      "沙地里亞爾", "沙特里亚尔",
                      "SAUDI RIYALS", "SAUDI RIYAL",
                      "卡塔爾里亞爾", "卡塔尔里亚尔",
                      "QATARI RIYALS", "QATARI RIYAL",
                      "墨西哥比索", "MEXICAN PESOS",
                      "MEXICAN PESO",
                      "元", "圓", "円", ",", " ", "'"] {
            amountCheck = amountCheck.replacingOccurrences(of: token, with: "")
        }
        // Overnight round79 fuzz6：科學記數法
        // 「1.28E+02」（試算表匯出大／細金額）以前
        // E 唔合格成欄跳過，抽數字仲會變 1.2802。
        // 成欄要係合法數字寫法先收，同 Ching 一致。
        guard !amountCheck.isEmpty,
              amountCheck.range(
                of: "^[+-]?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)"
                    + "([eE][+-]?[0-9]+)?$",
                options: .regularExpression) != nil
        else { return nil }
        let digitsOnly = text.filter { $0.isNumber }
        let cleanedCheck = text
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")
        if digitsOnly.count >= 8 && cleanedCheck.allSatisfy({ $0.isNumber }) {
            return nil
        }
        let numeric = amountCheck
        // 超長數字會變 inf／超出 Int 範圍，之後 Int() 轉換會 crash，喺呢度擋。
        guard let value = Double(numeric), value.isFinite, abs(value) < 1_000_000_000_000,
              numeric.contains(where: { $0.isNumber }) else { return nil }
        let hasTwoDecimals: Bool = {
            let mantissa = numeric.split(
                whereSeparator: { $0 == "e" || $0 == "E" })
                .first.map(String.init) ?? numeric
            guard let dot = mantissa.lastIndex(of: ".")
            else { return false }
            return mantissa.distance(
                from: dot, to: mantissa.endIndex) == 3
        }()
        return (value: negative ? -value : value, hasCurrencyMarker: hasCurrencyMarker, hasTwoDecimals: hasTwoDecimals, directionHint: hint)
    }

    /// 方向欄位文字：DR → 支出、CR → 收入；其餘回 nil（再按正負號判斷）。
    /// Round6 補銀行 Type 欄常見寫法：Purchase/Withdrawal/提取、
    /// Refund/Deposit/存入、Dr./Cr.。「Payment」唔估（還卡定繳費兩睇）。
    private static func directionHint(from field: String) -> TransactionDirection? {
        // Overnight round69 fuzz5：方向欄變體（全形
        // 「Ｄｅｂｉｔ」、零寬、尾隨標點「Debit.」、
        // 簡體「转帐」、複數）以前認唔到，方向跌返
        // 金額正負號估，收入／轉賬翻轉。清洗同 Ching
        // Type 同一把尺（money out／in 壓走空格）。
        let lower = LedgerSearch
            .strippingInvisibleFormatCharacters(field)
            .folding(options: [.widthInsensitive], locale: nil)
            .lowercased()
            .filter {
                !$0.isWhitespace && $0 != "." && $0 != "。"
                    && $0 != "-" && $0 != "_" && $0 != "/"
            }
        // Overnight round93 fuzz7：Direction「Out」以前
        // 認唔到，金額正數跌做收入（支出翻轉）；In／Out
        // 同括號限定（收入（退款）→「收入退款」，括號
        // 要一併壓走先對得上）補齊，同 canonicalDirection
        // 同一把尺。
        let compact = lower.filter {
            $0 != "(" && $0 != ")" && $0 != "（" && $0 != "）"
        }
        let expenseWords: Set<String> = [
            "dr", "debit", "withdrawal", "withdrawals",
            "purchase", "purchases", "expense", "expenses",
            "moneyout", "out", "借方", "借", "支出", "提款", "提取",
            "支取", "扣款", "出賬", "出帳", "支出退款"
        ]
        let incomeWords: Set<String> = [
            "cr", "credit", "deposit", "deposits", "refund",
            "refunds", "income", "incomes", "moneyin", "in",
            "salary", "salaries", "wages", "interest", "dividend",
            "dividends", "bonus", "cashback", "rebate",
            "貸方", "贷方", "貸", "贷", "收入", "存款", "存入",
            "入款", "入賬", "入帳", "收入退款", "薪金", "工資",
            "工资", "利息", "股息", "獎金", "奖金", "回贈", "回赠"
        ]
        if expenseWords.contains(compact) { return .expense }
        if incomeWords.contains(compact) { return .income }
        // Round7：自己匯出嘅方向欄寫「轉帳」，以前認唔到跌做
        // 收入（金額正數），轉賬再匯入變收入。
        // Round147：轉入／轉出（Ching Type 一早認得）以前
        // 月結單方向欄認唔到，金額正數跌做收入，轉賬變
        // 收入入統計。
        let transferWords: Set<String> = [
            "transfer", "transfers", "轉賬", "轉帳", "转帐", "转账",
            "轉入", "转入", "轉出", "转出"
        ]
        if transferWords.contains(compact) { return .transfer }
        return nil
    }

    /// 結餘結轉行（承上結餘／BALANCE BROUGHT FORWARD）唔係交易，
    /// 就算金額欄有數都唔入，唔好將期初結餘當收入。
    private static func isBalanceForwardRow(_ merchant: String) -> Bool {
        let lower = merchant.lowercased()
        let markers = ["brought forward", "carried forward", "opening balance",
                       "closing balance", "承上結餘", "承前結餘", "上期結餘",
                       "期初結餘", "期末結餘", "結轉結餘"]
        return markers.contains { lower.contains($0) }
    }

    /// 月結單日期格式，次序即優先序（v37 CI 三紅根源）：
    /// 1. 月份名（MMM）行先。DateFormatter 解析好寬鬆：舊次序
    ///    yyyy-MM-dd 會將「02-Dec-26」食做 yyyy=02、MM=Dec、dd=26，
    ///    日變 26 號；「04 Dec 26」同理。唔係 dd/MM vs MM/dd 歧義。
    /// 2. 年行先嘅 ISO 寫法。
    /// 3. 香港日／月／年（dd/MM、dd-MM、dd.MM）：03/12/2026 係
    ///    12 月 3 號，唔可以俾美式 MM/dd 搶。
    /// 4. 美式 MM/dd、MM-dd 只做 fallback：12/31/2026 日／月解唔通
    ///    （31 做唔到月份）先輪到佢，兩邊都 ≤12 嗰陣永遠用香港解法。
    private static let statementDateFormats = [
        // Overnight round79 fuzz6：星期前綴／全月份名
        // 以前認唔到成行跳過（Ching 同步補）。
        "EEEE, MMMM d, yyyy", "EEE, dd MMM yyyy",
        "dd-MMM-yyyy", "d MMM yyyy", "dd MMM yyyy", "MMM d, yyyy",
        "MMMM d, yyyy",
        "dd-MMM-yy", "d MMM yy", "dd MMM yy",
        // Round7：自己匯出嘅 ISO8601（...T...Z）要認得返，
        // 唔係匯出再匯入成行俾當壞行跳過。
        "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm",
        "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm",
        "yyyy/MM/dd HH:mm:ss", "yyyy/MM/dd HH:mm",
        "yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd", "yyyy年M月d日", "yyyyMMdd",
        // Overnight round79 fuzz6：dd/MM 帶時間／AM-PM
        // 以前得日期格式，寬鬆解析食咗日期掉咗時間，
        // 或者成行跳過；datetime 排 date-only 之前。
        "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm",
        "dd/MM/yyyy h:mm:ss a", "dd/MM/yyyy h:mm a",
        "yyyy-MM-dd h:mm:ss a", "yyyy-MM-dd h:mm a",
        "dd-MM-yyyy HH:mm", "dd.MM.yyyy HH:mm",
        "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "dd.MM.yyyy",
        "dd/MM/yy", "d/M/yy", "dd-MM-yy", "dd.MM.yy",
        "MM/dd/yyyy", "MM-dd-yyyy", "MM/dd/yy", "MM-dd-yy"
    ]

    /// Round7：formatter 預先建立重用。大檔逐行逐格式建立
    /// DateFormatter（每行試十幾個格式）係匯入最慢嘅一環。
    /// 匯入係 @MainActor 流程，唔會並行用同一 formatter。
    private static let statementDateFormatters:
        [(format: String, formatter: DateFormatter)] =
        statementDateFormats.map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            // 月結單日期以香港時間解讀，唔好跟裝置時區走樣一日。
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            formatter.dateFormat = format
            return (format: format, formatter: formatter)
        }

    private static func dateValue(from field: String) -> Date? {
        let trimmed = field.trimmingCharacters(in: .whitespaces)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        for (format, formatter) in statementDateFormatters {
            // yyyy 格式要真係有四位年份先試：寬鬆解析會將兩位年份
            // （03/12/26 嘅 26、02-Dec-26 嘅 02）當 yyyy 食咗，
            // 年份變公元 26／2 年或者日月倒轉，之後 yy 格式永遠
            // 輪唔到。呢度啲格式年份一係喺開頭一係喺結尾。
            if format.contains("yyyy") {
                let yearToken = format.hasPrefix("yyyy")
                    ? trimmed.prefix(4) : trimmed.suffix(4)
                if yearToken.count < 4 || !yearToken.allSatisfy({ $0.isNumber }) {
                    continue
                }
            }
            guard let value = formatter.date(from: trimmed) else { continue }
            // 兜底：寬鬆解析出嚟嘅年份唔合理（例如兩位數當咗
            // 四位年）就唔收，繼續試下一個格式，唔好入錯日期。
            let components = calendar.dateComponents(
                [.year, .month, .day], from: value)
            guard let year = components.year,
                  (1900...2100).contains(year) else { continue }
            // Round7：回讀驗證年月日對返原文。寬鬆解析會將
            // 31/02/2026 變 3 月 3 號、02/13 用 dd/MM 食做
            // 出年 1 月，靜靜雞入錯日期；對唔返就試下一個格式
            // （02/13 之後輪到美式 MM/dd），全部唔啱就當壞行。
            // 帶時區 ISO 唔驗證：UTC 日期同香港日期可以差一日。
            if !format.contains("XXXXX"),
               !dateComponentsMatch(field: trimmed, format: format,
                                    components: components) {
                continue
            }
            return value
        }
        return nil
    }

    /// 原文數字同解析出嚟嘅年月日係咪對得返（按格式次序）。
    private static func dateComponentsMatch(
        field: String, format: String, components: DateComponents
    ) -> Bool {
        guard let year = components.year, let month = components.month,
              let day = components.day else { return false }
        func yearMatches(_ token: Int) -> Bool {
            format.contains("yyyy") ? token == year : token == year % 100
        }
        if format.contains("MMM") {
            let numbers = field.components(
                separatedBy: CharacterSet.decimalDigits.inverted)
                .filter { !$0.isEmpty }.compactMap { Int($0) }
            guard numbers.count >= 2 else { return true }
            return numbers[0] == day && yearMatches(numbers[1])
        }
        // Overnight round46：八位純數字唔俾排前面嘅
        // yyyy-MM-dd 寬鬆解析食咗（20260231 變 3 月 3 號），
        // 一律按 yyyyMMdd 回讀驗證。
        if format == "yyyyMMdd"
            || (field.count == 8 && field.allSatisfy({ $0.isNumber })) {
            guard field.count == 8,
                  let tokenYear = Int(field.prefix(4)),
                  let tokenMonth = Int(field.dropFirst(4).prefix(2)),
                  let tokenDay = Int(field.suffix(2)) else { return true }
            return tokenYear == year && tokenMonth == month && tokenDay == day
        }
        let datePart = field.split(whereSeparator: { $0 == " " || $0 == "T" })
            .first.map(String.init) ?? field
        let numbers = datePart.components(
            separatedBy: CharacterSet.decimalDigits.inverted)
            .filter { !$0.isEmpty }.compactMap { Int($0) }
        guard numbers.count == 3 else { return true }
        if format.hasPrefix("yyyy") {
            return yearMatches(numbers[0]) && numbers[1] == month
                && numbers[2] == day
        }
        if format.hasPrefix("MM") {
            return numbers[0] == month && numbers[1] == day
                && yearMatches(numbers[2])
        }
        return numbers[0] == day && numbers[1] == month
            && yearMatches(numbers[2])
    }

    private static func amountMinor(for value: Double, currencyCode: String) -> Int {
        // Overnight Part C C1：倍數跟 CurrencyMinorUnits
        // （JPY／KRW／VND／IDR 零小數、KWD／BHD／OMR
        // 三小數），月結單入帳同 parser 約定一致，唔好
        // VND 100,000 入到 10,000,000 minor 同訊息入帳差
        // 100 倍。currencyCode 嚟自 statementCurrencyCode，
        // 已正規化大寫。
        let multiplier = CurrencyMinorUnits.divisor(for: currencyCode)
        // Overnight round32：經 Decimal 四捨五入，唔好 Double
        // 二進制誤差食咗半仙——「1.005」Double 乘 100 係
        // 100.4999…，以前入 100 minor，Ching 匯入（Decimal）
        // 入 101，同一金額兩個流程差一仙。String(value) 係
        // 最短往返表示，還原到原文小數。
        if let decimal = Decimal(
            string: String(abs(value)),
            locale: Locale(identifier: "en_US_POSIX")) {
            var scaled = decimal * Decimal(multiplier)
            var rounded = Decimal()
            NSDecimalRound(&rounded, &scaled, 0, .plain)
            if rounded <= Decimal(FeatureStore.maxConvertedMinor) {
                return NSDecimalNumber(decimal: rounded).intValue
            }
            // Overnight round59：三位小數貨幣（KWD）金額
            // 接近 amountValue 上限嗰陣 minor 去到 1e15，
            // 超過換算封頂；夾返 maxConvertedMinor，同
            // Ching／備份一致，唔好跌落下面 Int 轉換。
            return FeatureStore.maxConvertedMinor
        }
        return min(FeatureStore.maxConvertedMinor,
                   Int((abs(value) * multiplier).rounded()))
    }

    private static func parseStatementLine(fields: [String], header: CSVHeader?) -> ParsedLine? {
        if let header = header {
            return parseHeaderLine(fields: fields, header: header)
        }
        return parseHeuristicLine(fields: fields)
    }

    private static func parseHeaderLine(fields: [String], header: CSVHeader) -> ParsedLine? {
        guard let dateIndex = header.date, dateIndex < fields.count,
              let date = dateValue(from: fields[dateIndex]) else {
            return nil
        }
        func textField(_ index: Int?,
                       preservingPadding: Bool = false) -> String {
            guard let index = index, index < fields.count else { return "" }
            // Overnight round18：商戶／備註／分帳引號入面嘅
            // 首尾空白係用戶內容，唔 trim（自己匯出 round-trip）；
            // 其他欄照 trim 做正規化。防公式引號剝除照做。
            let value = preservingPadding
                ? fields[index]
                : fields[index]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            // Round7／overnight round32：匯出防公式注入前置
            // 單引號再匯入剝返一個（共用 CSVFieldGuard，同
            // 匯出規則一致；「''=SUM」剝到「'=SUM」，用戶
            // 原本個引號保留，唔會每 round-trip 多一個）。
            return CSVFieldGuard.strippingGuard(value)
        }
        var merchant = ""
        if let merchantIndex = header.merchant, merchantIndex < fields.count {
            merchant = textField(merchantIndex, preservingPadding: true)
        } else if header.note != nil {
            // 得備註欄做描述嘅銀行檔：備註就係商戶名。
            merchant = textField(header.note, preservingPadding: true)
        } else {
            let skip = Set([header.date, header.amount, header.hkdAmount, header.debit,
                            header.credit, header.balance, header.currency,
                            header.direction, header.account, header.category,
                            header.customCategory, header.destination, header.note,
                            header.status, header.tags, header.cashback,
                            header.sender, header.needsReview, header.cardLast4,
                            header.splitInfo, header.ledger, header.fingerprint,
                            header.source, header.trashed].compactMap { $0 })
            merchant = fields.enumerated()
                .filter { !skip.contains($0.offset) && amountValue(from: $0.element) == nil }
                .map { $0.element }
                .joined(separator: " ")
        }
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if isBalanceForwardRow(trimmedMerchant) { return nil }

        func fieldValue(_ index: Int?) -> (value: Double, hasCurrencyMarker: Bool, hasTwoDecimals: Bool, directionHint: TransactionDirection?)? {
            guard let index = index, index < fields.count,
                  let parsed = amountValue(from: fields[index]), parsed.value != 0 else {
                return nil
            }
            return parsed
        }

        // 金額來源優先序：Debit/Credit 分欄 > 單一 Amount 欄。
        // 結餘欄永遠唔用；兩欄都空（例如結轉行得結餘有數）就跳過。
        var amount: (value: Double, hasCurrencyMarker: Bool, hasTwoDecimals: Bool, directionHint: TransactionDirection?)?
        var columnDirection: TransactionDirection? = nil
        var amountFieldIndex: Int? = nil
        let debitValue = fieldValue(header.debit)
        let creditValue = fieldValue(header.credit)
        if debitValue != nil || creditValue != nil {
            let net = abs(creditValue?.value ?? 0) - abs(debitValue?.value ?? 0)
            if net == 0 { return nil }
            amount = (value: net, hasCurrencyMarker: false, hasTwoDecimals: true, directionHint: nil)
            columnDirection = net < 0 ? .expense : .income
            amountFieldIndex = debitValue != nil ? header.debit : header.credit
        } else if let single = fieldValue(header.amount) {
            amount = single
            amountFieldIndex = header.amount
        }
        guard let finalAmount = amount else { return nil }

        // P1: an explicit currency column we cannot recognise must not
        // silently become HKD. Reject the row (counted as skipped).
        if let currencyIndex = header.currency, currencyIndex < fields.count {
            let rawCurrency = fields[currencyIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawCurrency.isEmpty,
               currencyCode(from: rawCurrency) == nil {
                return nil
            }
        }
        var detectedCurrency = "HKD"
        if let currencyIndex = header.currency, currencyIndex < fields.count,
           let found = currencyCode(from: fields[currencyIndex]) {
            detectedCurrency = found
        } else if let amountFieldIndex = amountFieldIndex,
                  let found = currencyCode(from: fields[amountFieldIndex]) {
            detectedCurrency = found
        } else if debitValue != nil || creditValue != nil,
                  let found = header.debitCreditCurrencyCode {
            detectedCurrency = found
        } else if let found = header.amountCurrencyCode {
            detectedCurrency = found
        }

        var direction: TransactionDirection? = columnDirection
        if direction == nil, let directionIndex = header.direction,
           directionIndex < fields.count {
            direction = directionHint(from: fields[directionIndex])
        }
        if direction == nil { direction = finalAmount.directionHint }
        let finalDirection = direction ?? (finalAmount.value < 0 ? .expense : .income)
        let minor = amountMinor(for: finalAmount.value, currencyCode: detectedCurrency)
        var hkdMinor = detectedCurrency == "HKD" ? minor : 0
        if let hkdValue = fieldValue(header.hkdAmount) {
            hkdMinor = amountMinor(for: hkdValue.value, currencyCode: "HKD")
        }
        // Round7 round-trip 欄：有欄先用欄值，冇欄用預設
        // （待確認／銀行／月結單匯入）。狀態欄寫已確認先入
        // 已確認，銀行月結單冇狀態欄照入待確認。
        let accountName = textField(header.account)
        // Overnight round69 fuzz5：狀態欄變體（全形
        // Confirmed、簡體已确认）以前認唔到跌待確認，
        // 已確認交易匯入變待確認唔入統計。
        let statusText = LedgerSearch
            .strippingInvisibleFormatCharacters(
                textField(header.status))
            .folding(options: [.widthInsensitive], locale: nil)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // P1: cancelled/failed/void/declined/reversed rows never moved
        // money — skip them outright instead of importing as pending
        // that could later be confirmed. Hold/authorized/processing
        // stay pending via the status mapping below (not confirmed).
        let compactStatus = statusText.filter { !$0.isWhitespace }
        let deadStatusMarkers = [
            "cancelled", "canceled", "cancel", "failed", "failure",
            "void", "voided", "declined", "reversed", "reversal",
            "chargeback", "已取消", "取消", "失敗", "失败", "作廢",
            "作废", "退回", "沖正", "冲正", "拒付"
        ]
        if deadStatusMarkers.contains(where: { compactStatus.contains($0) }) {
            return nil
        }
        let cashbackValue = header.cashback.flatMap { index -> Double? in
            guard index < fields.count else { return nil }
            return amountValue(from: fields[index])?.value
        }
        // Overnight round59：回贈唔可以負數（備份還原一
        // 早夾 >=0，月結單匯入漏咗）——負回贈入庫會令
        // 回贈總數倒扣、匯出再經備份還原又變 0。
        // Overnight round69 fuzz5：amountMinor 內部取
        // 絕對值，round59 寫法其實將 -5.00 變 +500
        // 入庫（嗰輪 test 期望 0 係紅嘅）；負值真夾 0。
        let cashbackMinor = cashbackValue.map { value in
            value > 0
                ? amountMinor(for: value,
                              currencyCode: detectedCurrency)
                : 0
        } ?? 0
        let senderText = textField(header.sender)
        let cardText = textField(header.cardLast4)
        let reviewText = textField(header.needsReview).lowercased()
        return ParsedLine(
            date: date,
            merchant: trimmedMerchant.isEmpty
                ? AppLanguage.text("月結單交易", "Statement transaction")
                : ImportFieldCap.capped(merchant, 500),
            amountMinor: minor,
            currencyCode: detectedCurrency,
            direction: finalDirection,
            hkdMinor: hkdMinor,
            accountName: accountName.isEmpty
                ? "銀行" : ImportFieldCap.capped(accountName, 200),
            note: header.note != nil
                ? ImportFieldCap.capped(
                    textField(header.note, preservingPadding: true), 4000)
                : "月結單匯入",
            status: (statusText == "已確認"
                     || statusText == "已确认"
                     || statusText == "confirmed")
                ? .confirmed : .pending,
            categoryName: ImportFieldCap.capped(
                textField(header.category), 200),
            customCategoryName: ImportFieldCap.capped(
                textField(header.customCategory), 200),
            // Overnight round10：非轉賬唔存目的地舊值（同
            // Ching CSV 一致），唔好令戶口詳情／篩選誤認歸屬。
            destinationAccount: finalDirection == .transfer
                ? ImportFieldCap.capped(textField(header.destination), 200)
                : "",
            // 標籤欄：新匯出係 JSON array（標籤含 ";"／"," 都唔
            // 拆爛），舊匯出／Ching 用 ";" 分隔，decodeTags 兩邊
            // 都讀；入庫統一 JSON 編碼。
            tags: BackupHelper.encodeTags(Array(BackupHelper.decodeTags(
                textField(header.tags), legacySeparator: ";").prefix(100))),
            cashbackMinor: cashbackMinor,
            sender: senderText.isEmpty
                ? nil : ImportFieldCap.capped(senderText, 200),
            needsReview: reviewText == "是" || reviewText == "yes"
                || reviewText == "true",
            cardLast4: cardText.isEmpty
                ? nil : ImportFieldCap.capped(cardText, 32),
            splitInfo: ImportFieldCap.capped(
                textField(header.splitInfo, preservingPadding: true), 4000),
            ledgerName: ImportFieldCap.capped(textField(header.ledger), 200),
            fingerprint: ImportFieldCap.capped(
                textField(header.fingerprint), 512),
            source: sourceValue(from: textField(header.source)),
            isTrashed: ["是", "yes", "true", "1"].contains(
                textField(header.trashed).lowercased())
        )
    }

    private static func parseHeuristicLine(
        fields: [String], defaultDirection: TransactionDirection? = nil
    ) -> ParsedLine? {
        // Round7 效能：金額／貨幣逐欄預先計一次，唔好喺商戶
        // 拼湊迴圈入面每欄重複計兩三次（大檔好慢）。
        let amountValues = fields.map { amountValue(from: $0) }
        let currencyCodes = fields.map { currencyCode(from: $0) }
        var date: Date? = nil
        var dateIndex: Int? = nil
        var bestAmount: (value: Double, hasCurrencyMarker: Bool, hasTwoDecimals: Bool, directionHint: TransactionDirection?)? = nil
        var bestScore = -1
        var amountIndex: Int? = nil
        var direction: TransactionDirection? = nil
        var directionIndex: Int? = nil
        for (index, field) in fields.enumerated() {
            if date == nil, let value = dateValue(from: field) {
                date = value
                dateIndex = index
                continue
            }
            if direction == nil, let hint = directionHint(from: field) {
                direction = hint
                directionIndex = index
                continue
            }
            if let candidate = amountValues[index] {
                // 唔再揀「絕對值最大」：優先有貨幣標記／小數兩位嘅數字，同分揀最早出現嗰個。
                let score = (candidate.hasCurrencyMarker ? 2 : 0) + (candidate.hasTwoDecimals ? 1 : 0)
                if score > bestScore {
                    bestScore = score
                    bestAmount = candidate
                    amountIndex = index
                }
            }
        }
        guard let finalDate = date, let finalAmount = bestAmount, finalAmount.value != 0 else {
            return nil
        }
        var detectedCurrency = "HKD"
        if let amountIndex = amountIndex, let found = currencyCodes[amountIndex] {
            detectedCurrency = found
        } else if let found = currencyCode(from: fields.joined(separator: " ")) {
            detectedCurrency = found
        }
        let finalDirection = direction ?? finalAmount.directionHint
            ?? defaultDirection
            ?? (finalAmount.value < 0 ? .expense : .income)
        var merchantParts: [String] = []
        for (index, field) in fields.enumerated() {
            if index == dateIndex || index == amountIndex || index == directionIndex { continue }
            // 純貨幣標記欄（例如 "HKD"）同其他數字欄（例如結餘）唔係商戶名。
            if currencyCodes[index] != nil && amountValues[index] == nil { continue }
            if amountValues[index] != nil { continue }
            if !field.isEmpty {
                merchantParts.append(field)
            }
        }
        let merchant = merchantParts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if isBalanceForwardRow(merchant) { return nil }
        let minor = amountMinor(for: finalAmount.value, currencyCode: detectedCurrency)
        return ParsedLine(
            date: finalDate,
            merchant: merchant.isEmpty
                ? AppLanguage.text("月結單交易", "Statement transaction")
                : ImportFieldCap.capped(merchant, 500),
            amountMinor: minor,
            currencyCode: detectedCurrency,
            direction: finalDirection,
            hkdMinor: detectedCurrency == "HKD" ? minor : 0
        )
    }
}

// MARK: - AI 本機問答（A 方案）

enum LocalAIAnswer {
    /// v4.1.5：分類英文關鍵字（用嚟認英文問題；顯示嗰陣分類名照原樣，唔翻譯）。
    private static func englishKeywords(for category: ExpenseCategory) -> [String] {
        switch category {
        case .dining: return ["dining", "food", "eat", "eating", "restaurant", "meal"]
        // Round22：養車開支歸交通，英文問 car／parking／petrol 都認到。
        case .transport: return ["transport", "travel", "taxi", "mtr", "bus",
                                 "car", "parking", "petrol", "toll"]
        case .supermarket: return ["supermarket", "grocery", "groceries"]
        case .convenience: return ["convenience", "7-eleven", "circle k"]
        case .shopping: return ["shopping"]
        case .entertainment: return ["entertainment", "movie", "cinema", "gym", "fitness", "yoga", "pilates"]
        // Round19：長者照顧歸醫療，英文問 elderly／nursing 都認到。
        case .medical: return ["medical", "doctor", "health", "clinic", "hospital", "pharmacy", "elderly", "nursing"]
        // Round23：業主開支歸家居水電，英文問 mortgage 都認到。
        case .home: return ["home", "utilities", "rent", "electricity",
                            "mortgage"]
        // Round20：學生開支歸教育，英文問 tuition／tutorial 都認到。
        case .education: return ["education", "school", "course", "tuition", "tutorial", "student"]
        case .misc: return ["misc"]
        case .clothing: return ["clothing", "clothes"]
        case .subscription: return ["subscription"]
        case .social: return ["social"]
        case .beauty: return ["beauty", "salon"]
        case .salary: return ["salary"]
        case .other: return ["other"]
        }
    }

    /// Round 5：英文關鍵字要成個字對上（容許複數 s/es），唔可以子字串亂中：
    /// 「current」唔係 rent、「weather/great」唔係 eat、「business」唔係 bus、
    /// 「learn」唔係 earn。中文關鍵字冇字界概念，照舊用 contains。
    private static func containsEnglish(_ query: String, _ keyword: String) -> Bool {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: keyword) + "(s|es)?\\b"
        return query.range(of: pattern, options: .regularExpression) != nil
    }

    private static func containsAnyEnglish(_ query: String, _ keywords: [String]) -> Bool {
        keywords.contains { containsEnglish(query, $0) }
    }

    /// Overnight round74：問題正規化先做關鍵字掃描——
    /// 零寬／雙向字元夾喺「今\u{200B}個月」以前令
    /// contains 全部對唔上，記帳問題跌入一般模式
    /// （冇摘要、冇數字驗證）或者俾公開用戶當無關
    /// 拒絕；全形英文（ｈｏｗ ｍｕｃｈ）一樣認唔到。
    /// scalar 封頂防 combining 疊字繞過 grapheme 上限。
    static func normalizedQuery(_ question: String) -> String {
        let capped = String(String.UnicodeScalarView(
            question.unicodeScalars.prefix(2000)))
        let stripped = String(capped.unicodeScalars.filter { scalar in
            !(0x200B...0x200F).contains(scalar.value)
                && !(0x202A...0x202E).contains(scalar.value)
                && !(0x2060...0x2069).contains(scalar.value)
                && scalar.value != 0xFEFF
                && scalar.value != 0x00AD
                && scalar.value != 0x061C
                && scalar.value != 0x180E
                // Overnight round86 fuzz4：變體選擇符／tag
                // 字元／combining grapheme joiner／Hangul
                // filler 以前夾喺「今個月」中間一樣令
                // contains 對唔上，記帳問題跌入一般模式。
                && !(0xFE00...0xFE0F).contains(scalar.value)
                && !(0xE0100...0xE01EF).contains(scalar.value)
                && !(0xE0000...0xE007F).contains(scalar.value)
                && scalar.value != 0x034F
                && scalar.value != 0x115F && scalar.value != 0x1160
                && scalar.value != 0x3164 && scalar.value != 0xFFA0
                && scalar.value != 0x17B4 && scalar.value != 0x17B5
                // Overnight round98 fuzz5：deprecated format／
                // Mongolian FVS／specials／keycap 夾喺關鍵字
                // 中間一樣令 contains 對唔上。
                && !(0x206A...0x206F).contains(scalar.value)
                && !(0x180B...0x180D).contains(scalar.value)
                && scalar.value != 0x180F
                && !(0xFFF0...0xFFF8).contains(scalar.value)
                && scalar.value != 0xFFFC && scalar.value != 0x20E3
        }.map { Character($0) })
        // Overnight round86 fuzz4（round74 殘餘）：簡體問法
        // 以前淨係入記帳模式，本機分支逐句認繁體／粵語，
        // 「上个月餐饮花了多少钱／余额多少／待确认几笔」
        // 跌入今個月總額答非所問，未解鎖用戶冇 Gemini
        // 兜底。用返搜尋同一套 LedgerSearch folding
        // （簡繁／全形／重音／大小寫），再將簡體／普通話
        // 問法詞組映射做本機分支認得嘅粵語寫法；商戶／
        // 戶口／自訂分類名嗰邊同樣 folding 先比（見下），
        // 簡體名唔會因為問題摺咗繁體就對唔上。
        var folded = LedgerSearch.normalized(stripped)
        for (phrase, replacement) in [
            ("這個月", "今個月"), ("這星期", "今個星期"),
            ("這周", "今周"), ("多少錢", "幾多錢"),
            ("花了多少", "花咗幾多"), ("用了多少", "用咗幾多"),
            ("消費了多少", "消費咗幾多"), ("欠了多少", "欠幾多"),
            ("花了", "花咗"), ("用了", "用咗"),
            ("消費了", "消費咗"), ("吃飯", "食飯"),
            ("哪個", "邊個"), ("哪裡", "邊度"),
            ("哪里", "邊度"), ("哪間", "邊間"),
            ("什麼時候", "幾時"), ("幾錢", "幾多錢"),
            ("多少", "幾多"),
            // Overnight round98 fuzz5：粵語時間講法——
            // 「琴日／噚日」以前跌入今個月總額、「今個
            // 禮拜」認唔到星期範圍、「今朝／今晚」唔算
            // 今日。映射做本機分支認得嘅寫法。
            ("琴日", "尋日"), ("噚日", "尋日"),
            ("禮拜", "星期"), ("今朝", "今日"),
            ("今晚", "今日"),
            // Overnight round107 final fuzz：「尋晚／昨晚」
            // 以前唔算尋日、「前晚」唔算前日、"last
            // night" 認唔到，跌入今個月總額答非所問。
            ("尋晚", "尋日"), ("昨晚", "尋日"),
            ("前晚", "前日"), ("last night", "yesterday")
        ] where folded.contains(phrase) {
            folded = folded.replacingOccurrences(
                of: phrase, with: replacement)
        }
        // Overnight round98 fuzz5：「上月餐飲幾多」以前
        // monthOffset 只認「上個月」，答咗今個月數。
        // 簡寫月份補返「個」（已經有「個」就唔好重複）。
        for (shorthand, full) in [("上月", "上個月"),
                                  ("今月", "今個月"),
                                  ("呢月", "呢個月"),
                                  // Round107：「前月」簡寫
                                  // 同理補「個」。
                                  ("前月", "前個月"),
                                  // Round115：「下月」簡寫同理。
                                  ("下月", "下個月")]
        where folded.contains(shorthand)
            && !folded.contains(full) {
            folded = folded.replacingOccurrences(
                of: shorthand, with: full)
        }
        // Overnight round98 fuzz5：emoji 問法（「今個月
        // 🍔使咗幾多／🚇幾多錢」）以前認唔到分類，
        // 跌入總額。常見分類 emoji 映射做分類名，
        // 💸 當支出意圖。
        for (emoji, word) in [
            ("🍔", "餐飲"), ("🍕", "餐飲"), ("🍜", "餐飲"),
            ("🍣", "餐飲"), ("🍚", "餐飲"), ("🍱", "餐飲"),
            ("☕", "餐飲"), ("🧋", "餐飲"), ("🍺", "餐飲"),
            ("🚇", "交通"), ("🚌", "交通"), ("🚕", "交通"),
            ("🚗", "交通"), ("⛽", "交通"), ("🛒", "超市"),
            ("💊", "醫療"), ("🏥", "醫療"), ("👕", "服飾"),
            ("👗", "服飾"), ("👟", "服飾"), ("🎬", "娛樂"),
            ("🎮", "娛樂"), ("📚", "教育"), ("🎓", "教育"),
            ("💄", "美容"), ("💸", "支出")
        ] where folded.contains(emoji) {
            folded = folded.replacingOccurrences(
                of: emoji, with: word)
        }
        return folded
    }

    /// v4.1.6：問題入面提到嘅內置分類（中文名或英文關鍵字），冇就回 nil。
    private static func matchedCategory(in query: String) -> ExpenseCategory? {
        // Round15：月薪／工資／花紅／payroll 問法同「薪金」一樣係薪金分類，
        // 以前跌入今個月支出／收入總額答非所問。「出糧」唔入呢度：
        // 「今個月出糧幾多」既有行為係答總收入，唔改。
        if query.contains("月薪") || query.contains("工資") || query.contains("工资")
            || query.contains("薪酬") || query.contains("花紅") || query.contains("雙糧")
            // Round57：日薪時薪週薪三糧勤工獎全勤獎職
            // 津加班費問法同薪金一樣係薪金分類，唔好跌
            // 入今個月支出／收入總額答非所問。
            || query.contains("日薪") || query.contains("時薪")
            || query.contains("週薪") || query.contains("三糧")
            || query.contains("勤工獎") || query.contains("全勤獎")
            || query.contains("職津") || query.contains("加班費")
            // Round21：兼職／自由工作收入同薪金一樣係薪金分類。
            || query.contains("兼職收入") || query.contains("自由工作收入")
            || query.contains("稿費") || query.contains("版稅")
            || containsAnyEnglish(query, ["payroll", "bonus", "wages"]) {
            return .salary
        }
        for category in ExpenseCategory.allCases {
            let matchesChinese = query.contains(category.rawValue)
            let matchesEnglish = englishKeywords(for: category).contains { containsEnglish(query, $0) }
            if matchesChinese || matchesEnglish { return category }
        }
        return nil
    }

    /// v4.1.6：問題入面提到嘅自訂分類，冇就回 nil。
    private static func matchedCustomCategory(in query: String) -> CustomCategory? {
        // Overnight round9：空名／全空格自訂分類（舊 JSON 缺 name
        // 解碼做 ""、損壞備份）以前 query.contains("") 永遠真，
        // 每條問題都當問緊嗰個分類，總額仲會計埋所有
        // customCategoryName == "" 嘅交易。空名唔當分類；
        // 名前後空格 trim 先配對（「 寵物 」問「寵物」要認到）。
        FeatureStore.customCategories.first { category in
            // Overnight round86 fuzz4：問題已經簡繁 folding，
            // 自訂分類名（可能存簡體「宠物」）都要 folding
            // 先比，唔係問簡體名反而對唔上。
            let name = LedgerSearch.normalized(category.name
                .trimmingCharacters(in: .whitespacesAndNewlines))
            return !name.isEmpty && query.contains(name)
        }
    }

    // MARK: - Round15 稅務／強積金／差餉主題問題

    /// 稅／MPF 冇專屬分類（入「其他」＋商戶名），分類分支答唔到
    /// 「今年交咗幾多稅」「強積金供款幾多」，以前跌入今個月總支出。
    /// 主題按商戶／備註／自訂分類關鍵字配對；薪金主題只喺問「今年」
    /// 嗰陣先入（月薪金問題交返分類分支）。
    private struct TopicQuestion {
        var labelZh: String
        var labelEn: String
        var direction: TransactionDirection
        var chineseKeywords: [String]
        // CI355：明講種類嘅窄主題只用窄關鍵字表（表入面
        // 已包 netflix／foodpanda 等英文商戶名，substring
        // 配對照中）；唔好再用闊 englishKeywords，唔係問
        // 點心會計埋 Foodpanda、問 Netflix 會計埋
        // Spotify／iCloud，窄主題形同虛設。
        var narrowOnly: Bool = false
        var englishKeywords: [String]
        var salaryCategoryOnly: Bool = false
        // Round60 sweep：主題配對排除字眼（花紅主題
        // 唔計 welcome bonus 銀行獎賞）。
        var excludeKeywords: [String] = []
    }

    private static func matchedTopicQuestion(in query: String) -> TopicQuestion? {
        // 「強積金結餘幾多」問戶口結餘，唔係供款總額，交返結餘分支。
        if query.contains("結餘") || query.contains("餘額") || query.contains("balance") {
            return nil
        }
        let asksYear = query.contains("今年") || query.contains("this year")
        // Round28：退休主題——強積金提取係轉賬、供款保費係
        // 其他支出、退休金／年金派發係薪金收入，三邊分開
        // 計，唔好俾強積金供款主題（提取查詢）／稅務主題
        // （可扣稅自願性供款）／薪金分類總額（包正職）
        // 答非所問。排喺強積金／稅務之前：明講提取／供款
        // 保費／退休金先入呢度，「強積金供款幾多」照答
        // 強積金主題、「退休金交稅幾多」照答稅（守衛）。
        let asksRetirementTransfer = query.contains("強積金提取")
            || query.contains("強積金整合") || query.contains("公積金提取")
            || query.contains("退休金提取")
            || query.contains("mpf withdrawal")
            || query.contains("mpf consolidation")
        if asksRetirementTransfer {
            return TopicQuestion(labelZh: "強積金提取",
                                 labelEn: "MPF withdrawal",
                                 direction: .transfer,
                                 chineseKeywords: ["強積金提取",
                                                   "強積金整合",
                                                   "公積金提取",
                                                   "職業退休計劃提取",
                                                   "退休金提取"],
                                 englishKeywords: ["mpf withdrawal",
                                                   "mpf consolidation"])
        }
        let asksRetirementExpense = query.contains("自願性供款")
            || query.contains("退休儲蓄") || query.contains("退休金供款")
            || query.contains("公積金供款") || query.contains("年金保費")
            || query.contains("退休保險")
            || containsEnglish(query, "tvc")
            || query.contains("annuity premium")
            || query.contains("retirement savings")
        if asksRetirementExpense {
            return TopicQuestion(labelZh: "退休儲蓄供款",
                                 labelEn: "retirement savings contributions",
                                 direction: .expense,
                                 chineseKeywords: ["自願性供款",
                                                   "退休儲蓄",
                                                   "退休金供款",
                                                   "公積金供款",
                                                   "年金保費",
                                                   "退休保險"],
                                 englishKeywords: ["tvc",
                                                   "annuity premium",
                                                   "retirement savings"])
        }
        let asksRetirementIncome = (query.contains("退休收入")
            || query.contains("退休金") || query.contains("長俸")
            || query.contains("年金派發") || query.contains("每月年金")
            || query.contains("香港年金") || query.contains("年金")
            || query.contains("安老按揭月入")
            || containsEnglish(query, "pension")
            || containsEnglish(query, "annuity"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksRetirementIncome {
            return TopicQuestion(labelZh: "退休收入",
                                 labelEn: "retirement income",
                                 direction: .income,
                                 chineseKeywords: ["退休金", "長俸",
                                                   "年金派發", "每月年金",
                                                   "香港年金", "年金收入",
                                                   "安老按揭", "高齡津貼",
                                                   "長者生活津貼",
                                                   "生果金"],
                                 englishKeywords: ["pension", "annuity"])
        }
        // Round29：緊急基金主題——存入同提取都係轉賬但
        // 要分開計，唔好俾「其他」分類總額（包稅／強積金）
        // 答非所問；緊急援助金係薪金收入、基金利息係其他
        // 收入，一樣分開。排喺強積金／稅務之前：明講緊急
        // 基金先入呢度，「緊急基金交稅幾多」照答稅（守衛
        // 喺援助／存入查詢度加稅字排除）。
        let asksEmergencyWithdrawal = query.contains("緊急基金提取")
            || query.contains("提取緊急基金") || query.contains("動用緊急基金")
            || query.contains("應急基金提取") || query.contains("提取應急錢")
            || query.contains("動用應急錢") || query.contains("備用金提取")
            || query.contains("emergency fund withdrawal")
        if asksEmergencyWithdrawal {
            return TopicQuestion(labelZh: "緊急基金提取",
                                 labelEn: "emergency fund withdrawals",
                                 direction: .transfer,
                                 chineseKeywords: ["緊急基金提取",
                                                   "提取緊急基金",
                                                   "動用緊急基金",
                                                   "應急基金提取",
                                                   "提取應急基金",
                                                   "緊急儲備提取",
                                                   "提取應急錢",
                                                   "動用應急錢",
                                                   "備用金提取",
                                                   "提取備用金"],
                                 englishKeywords: ["emergency fund withdrawal"])
        }
        let asksEmergencyAid = query.contains("緊急援助")
            || query.contains("緊急救濟") || query.contains("災後援助")
            || query.contains("emergency relief")
            || query.contains("emergency assistance")
        if asksEmergencyAid {
            return TopicQuestion(labelZh: "緊急援助金",
                                 labelEn: "emergency relief payments",
                                 direction: .income,
                                 chineseKeywords: ["緊急援助金",
                                                   "緊急救濟金",
                                                   "緊急生活援助金",
                                                   "災後援助金",
                                                   "關愛基金援助金"],
                                 englishKeywords: ["emergency relief",
                                                   "emergency assistance"])
        }
        let asksEmergencyInterest = query.contains("緊急基金利息")
            || query.contains("應急基金利息")
            || query.contains("emergency fund interest")
        if asksEmergencyInterest {
            return TopicQuestion(labelZh: "緊急基金利息",
                                 labelEn: "emergency fund interest",
                                 direction: .income,
                                 chineseKeywords: ["緊急基金利息",
                                                   "應急基金利息",
                                                   "緊急儲備利息",
                                                   "備用金利息"],
                                 englishKeywords: ["emergency fund interest"])
        }
        let asksEmergencyDeposit = (query.contains("緊急基金")
            || query.contains("應急基金") || query.contains("緊急儲備")
            || query.contains("應急儲備") || query.contains("應急錢")
            || query.contains("備用金")
            || query.contains("emergency fund")
            || query.contains("rainy day fund"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksEmergencyDeposit {
            return TopicQuestion(labelZh: "緊急基金存入",
                                 labelEn: "emergency fund deposits",
                                 direction: .transfer,
                                 chineseKeywords: ["存入緊急基金",
                                                   "撥入緊急基金",
                                                   "緊急基金存入",
                                                   "存入應急基金",
                                                   "應急基金存入",
                                                   "存入緊急儲備",
                                                   "緊急儲備存入",
                                                   "存入應急儲備",
                                                   "存入應急錢",
                                                   "存入備用金",
                                                   "備用金存入",
                                                   "緊急基金儲蓄",
                                                   "緊急基金供款",
                                                   "每月緊急基金"],
                                 englishKeywords: ["emergency fund deposit",
                                                   "emergency fund contribution",
                                                   "rainy day fund deposit"])
        }
        // Round30：債務主題——還卡數係轉賬、貸款供款／
        // 財務費用係其他支出，三邊分開計，唔好俾「其他」
        // 分類總額（包稅／強積金）或者稅務主題（稅務
        // 貸款還款有「稅」字）答非所問。排喺強積金／
        // 稅務之前：明講卡數／貸款還款／財務費用先入
        // 呢度，「貸款交稅幾多」照答稅（守衛）。
        let asksCardRepayment = (query.contains("還卡數")
            || query.contains("找卡數") || query.contains("卡數還款")
            || query.contains("信用卡還款")
            || query.contains("credit card repayment")
            || query.contains("card repayment"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksCardRepayment {
            return TopicQuestion(labelZh: "還卡數",
                                 labelEn: "credit card repayments",
                                 direction: .transfer,
                                 chineseKeywords: ["還卡數",
                                                   "找卡數",
                                                   "繳付卡數",
                                                   "清還卡數",
                                                   "卡數還款",
                                                   "信用卡還款",
                                                   "信用卡找數"],
                                 englishKeywords: ["credit card repayment",
                                                   "card repayment"])
        }
        let asksDebtFee = query.contains("財務費用")
            || query.contains("循環利息") || query.contains("遲繳費")
            || query.contains("貸款利息")
            || query.contains("finance charge")
            || query.contains("late payment fee")
        if asksDebtFee {
            return TopicQuestion(labelZh: "財務費用",
                                 labelEn: "finance charges",
                                 direction: .expense,
                                 chineseKeywords: ["財務費用",
                                                   "循環利息",
                                                   "現金透支利息",
                                                   "遲繳費",
                                                   "逾期還款費",
                                                   "貸款利息",
                                                   "分期手續費"],
                                 englishKeywords: ["finance charge",
                                                   "late payment fee",
                                                   "late fee"])
        }
        let asksLoanRepayment = (query.contains("貸款還款")
            || query.contains("貸款供款") || query.contains("還債")
            || query.contains("債務償還") || query.contains("分期付款")
            || query.contains("loan repayment")
            || query.contains("debt repayment"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksLoanRepayment {
            return TopicQuestion(labelZh: "貸款還款",
                                 labelEn: "loan repayments",
                                 direction: .expense,
                                 chineseKeywords: ["私人貸款還款",
                                                   "私人貸款供款",
                                                   "個人貸款還款",
                                                   "稅務貸款還款",
                                                   "稅務貸款供款",
                                                   "學生貸款還款",
                                                   "財務公司還款",
                                                   "結餘轉戶還款",
                                                   "貸款還款",
                                                   "貸款供款",
                                                   "債務償還",
                                                   "還債",
                                                   "分期付款",
                                                   "分期供款"],
                                 englishKeywords: ["loan repayment",
                                                   "debt repayment",
                                                   "installment payment"])
        }
        // Round31：慈善主題——捐款支出跨雜費（包寵物等），
        // 收到捐款收入分開計，唔好俾雜費分類總額答非所問；
        // 「可扣稅捐款幾多」係問捐款總額做扣稅，唔好俾稅務
        // 主題（關鍵字「稅」包可扣稅捐款商戶）搶走。排喺
        // 強積金／稅務之前：「捐款交稅幾多」照答稅（守衛）。
        let asksCharityIncome = query.contains("收到捐款")
            || query.contains("捐款收入") || query.contains("籌款收入")
            || query.contains("善款收入")
            || query.contains("donation income")
            || query.contains("donations received")
        if asksCharityIncome {
            return TopicQuestion(labelZh: "收到捐款",
                                 labelEn: "donations received",
                                 direction: .income,
                                 chineseKeywords: ["收到捐款",
                                                   "捐款收入",
                                                   "籌款收入",
                                                   "善款收入",
                                                   "收到善款"],
                                 englishKeywords: ["donation income",
                                                   "donations received"])
        }
        let asksCharityExpense = (query.contains("捐款")
            || query.contains("月捐") || query.contains("助養")
            || query.contains("慈善") || query.contains("善款")
            || query.contains("賣旗") || query.contains("賑災")
            || query.contains("公益金") || query.contains("樂施會")
            || query.contains("宣明會") || query.contains("紅十字會")
            || query.contains("無國界醫生")
            || query.contains("charity donation")
            || query.contains("monthly donation")
            || containsEnglish(query, "donation")
            || containsEnglish(query, "donations"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksCharityExpense {
            return TopicQuestion(labelZh: "慈善捐款",
                                 labelEn: "charity donations",
                                 direction: .expense,
                                 chineseKeywords: ["捐款", "月捐",
                                                   "助養", "慈善",
                                                   "善款", "賣旗",
                                                   "賑災", "公益金",
                                                   "樂施會", "宣明會",
                                                   "紅十字會",
                                                   "無國界醫生",
                                                   "救世軍", "保良局",
                                                   "東華三院", "仁愛堂",
                                                   "奧比斯", "綠色和平",
                                                   "惜食堂"],
                                 englishKeywords: ["donation",
                                                   "donations",
                                                   "oxfam",
                                                   "world vision",
                                                   "red cross",
                                                   "community chest"])
        }
        // Round40：保險主題——保費開支跨家居／醫療／交
        // 通／雜費／教育／其他，分類總額答唔到；保險賠
        // 償／理賠／保費退款／退保滿期紅利同開支分開
        // 計。排喺稅務之前：「自願醫保扣稅幾多／QDAP
        // 扣稅幾多」係問保費總額做扣稅，唔好俾稅務主題
        // 搶走；「保險交稅幾多」照答稅（守衛）。排喺退
        // 休／慈善之後：年金保費照答退休主題、捐款照答
        // 慈善主題。明講保險種類（醫療／人壽／家居／旅
        // 遊／車保／寵物／學生／外傭／意外／儲蓄）嗰陣
        // 只計嗰種，唔俾全部保險總額答非所問。主題按商
        // 戶／備註關鍵字配對，唔用品牌名做關鍵字（宏利
        // 強積金供款唔計入保險開支）。
        let asksInsuranceIncome = (query.contains("保險賠償")
            || query.contains("理賠") || query.contains("保費退款")
            || query.contains("保費退回") || query.contains("退保")
            || query.contains("滿期金") || query.contains("保單紅利")
            // Round41 compile sweep 修 Round40：車保／醫
            // 療保險退回、期滿生存金、保單派息、住院醫療
            // 意外賠償、索償問法以前唔入保險賠償主題。
            || query.contains("車保退回")
            || query.contains("醫療保險退回")
            || query.contains("醫療保險退款")
            || query.contains("寵物保險賠償")
            || query.contains("期滿金") || query.contains("生存金")
            || query.contains("保單派息")
            || query.contains("住院賠償")
            || query.contains("醫療賠償")
            || query.contains("意外賠償")
            || query.contains("索償")
            || query.contains("insurance claim")
            || query.contains("insurance payout")
            || query.contains("premium refund"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksInsuranceIncome {
            return TopicQuestion(labelZh: "保險賠償",
                                 labelEn: "insurance payouts",
                                 direction: .income,
                                 chineseKeywords: ["保險賠償",
                                                   "保險賠付",
                                                   "理賠",
                                                   "索償賠付",
                                                   "危疾賠償",
                                                   "住院賠償",
                                                   "醫療賠償",
                                                   "意外賠償",
                                                   "車保賠償",
                                                   "車保退款",
                                                   "保費退款",
                                                   "保費退回",
                                                   "保險費退款",
                                                   "退保金",
                                                   "退保退款",
                                                   "滿期金",
                                                   "期滿金",
                                                   "生存金",
                                                   "保單紅利",
                                                   "保險紅利",
                                                   // Round41：退回
                                                   // 複合詞同保單派
                                                   // 息商戶以前唔計
                                                   // 入賠償總額。
                                                   "車保退回",
                                                   "醫療保險退款",
                                                   "醫療保險退回",
                                                   "寵物保險賠償",
                                                   "寵物保險退款",
                                                   "寵物保險退回",
                                                   "家居保險退款",
                                                   "旅遊保險退款",
                                                   "人壽保險退款",
                                                   "意外保險退款",
                                                   "學生保險退款",
                                                   "保單派息",
                                                   "理賠款"],
                                 englishKeywords: ["insurance claim",
                                                   "insurance payout",
                                                   "premium refund",
                                                   "maturity benefit",
                                                   "policy dividend"])
        }
        let asksInsuranceExpense = (query.contains("保險開支")
            || query.contains("保險支出") || query.contains("保險費")
            || query.contains("保險幾多") || query.contains("保費")
            || query.contains("壽險") || query.contains("醫保")
            || query.contains("自願醫保") || query.contains("危疾")
            || query.contains("醫療保險") || query.contains("人壽保險")
            || query.contains("家居保險") || query.contains("旅遊保險")
            || query.contains("意外保險") || query.contains("車保")
            || query.contains("寵物保險") || query.contains("學生保險")
            || query.contains("學校保險") || query.contains("外傭保險")
            || query.contains("家傭保險") || query.contains("火險")
            || query.contains("責任保險") || query.contains("勞工保險")
            || query.contains("儲蓄保險") || query.contains("投連險")
            || query.contains("扣稅年金")
            // Round41 compile sweep 修 Round40：保險顧問
            // 經紀代理費、法律手機移民婚禮保險問法以前唔
            // 入保險開支主題。
            || query.contains("保險顧問費")
            || query.contains("保險經紀費")
            || query.contains("保險代理費")
            || query.contains("法律保險")
            || query.contains("手機保險")
            || query.contains("移民保險")
            || query.contains("婚禮保險")
            || query.contains("團體保險")
            || query.contains("商舖保險")
            || query.contains("insurance expense")
            || query.contains("insurance cost")
            || containsEnglish(query, "premium")
            || containsEnglish(query, "vhis")
            || containsEnglish(query, "qdap"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksInsuranceExpense {
            // 明講種類就只計嗰種；冇明講先計全部保險。
            let narrowKeywords: [String]?
            if query.contains("醫療保險") || query.contains("住院保險")
                || query.contains("危疾") || query.contains("自願醫保")
                || containsEnglish(query, "vhis") {
                narrowKeywords = ["醫療保險", "住院保險",
                                  "危疾保險", "自願醫保",
                                  "癌症保險", "長期護理保險",
                                  "團體醫療保險", "醫保", "危疾"]
            } else if query.contains("人壽") || query.contains("壽險") {
                narrowKeywords = ["人壽保險", "壽險",
                                  "終身壽險", "定期壽險"]
            } else if query.contains("家居保險") || query.contains("火險") {
                narrowKeywords = ["家居保險", "住宅保險", "火險"]
            } else if query.contains("旅遊保險") {
                narrowKeywords = ["旅遊保險"]
            } else if query.contains("車保")
                || query.contains("汽車保險") {
                narrowKeywords = ["車保", "汽車保險",
                                  "車輛保險", "私家車保險"]
            } else if query.contains("寵物保險") {
                narrowKeywords = ["寵物保險"]
            } else if query.contains("學生保險")
                || query.contains("學校保險") {
                narrowKeywords = ["學生保險", "學校保險",
                                  "學童保險"]
            } else if query.contains("外傭保險")
                || query.contains("家傭保險") {
                narrowKeywords = ["外傭保險", "家傭保險",
                                  "傭工保險"]
            } else if query.contains("意外保險") {
                narrowKeywords = ["意外保險"]
            } else if query.contains("儲蓄保險") {
                narrowKeywords = ["儲蓄保險", "儲蓄壽險"]
            } else if query.contains("投連險")
                || query.contains("投資相連") {
                narrowKeywords = ["投資相連保險", "投連險"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "保險開支",
                                 labelEn: "insurance expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "保險", "保費", "壽險",
                                     "醫保", "危疾", "車保",
                                     "火險", "人壽", "續保"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["insurance",
                                                   "premium",
                                                   "vhis", "qdap",
                                                   "ilas"])
        }
        // Round41：健身主題——健身開支跨娛樂／購物／教
        // 育／醫療，分類總額答唔到；會籍／堂費退款同開
        // 支分開計，教練收入唔計入開支。排喺保險之後、
        // 稅務之前：「健身交稅幾多」照答稅（守衛）。明
        // 講種類（瑜伽／普拉提／私人教練／康文署場地／
        // 馬拉松）嗰陣只計嗰種，唔俾全部健身總額答非所
        // 問。主題按商戶／備註關鍵字配對，唔用裸「運動」
        // 做關鍵字（運動鞋購物唔計入健身開支）。
        // Round42 compile sweep 修 Round41：健身月費退
        // 款／普拉提退款／私人教練退款等複合問法以前唔
        // 入退款主題，俾健身開支主題搶走答支出總額。
        let asksFitnessRefund = (query.contains("健身退款")
            || query.contains("健身月費退款")
            || query.contains("健身年費退款")
            || query.contains("健身會籍退款")
            || query.contains("會籍退款")
            || query.contains("會費退款")
            || query.contains("瑜伽退款")
            || query.contains("瑜伽堂退款")
            || query.contains("普拉提退款")
            || query.contains("私人教練退款")
            || query.contains("教練費退款")
            || query.contains("場地租用退款")
            || query.contains("馬拉松報名退款")
            || query.contains("康文署退款")
            || query.contains("健身退回")
            || query.contains("健身月費退回")
            || query.contains("健身年費退回")
            || query.contains("會籍退回")
            || query.contains("會費退回")
            || query.contains("瑜伽退回")
            || query.contains("瑜伽堂退回")
            || query.contains("普拉提退回")
            || query.contains("私人教練退回")
            || query.contains("場地租用退回")
            || query.contains("馬拉松報名退回")
            || query.contains("康文署退回")
            || query.contains("gym refund")
            || query.contains("fitness refund"))
            && !query.contains("交稅") && !query.contains("稅款")
            // CI355：家教會／學校／同學會會費退款係
            // 學校社交，唔俾健身「會費退款」搶走。
            && !query.contains("家教會")
            && !query.contains("學校")
            && !query.contains("同學會")
        if asksFitnessRefund {
            return TopicQuestion(labelZh: "健身退款",
                                 labelEn: "gym refunds",
                                 direction: .income,
                                 chineseKeywords: ["健身退款",
                                                   "健身月費退款",
                                                   "健身年費退款",
                                                   "健身會籍退款",
                                                   "會籍退款",
                                                   "會費退款",
                                                   "瑜伽退款",
                                                   "瑜伽堂退款",
                                                   "普拉提退款",
                                                   "私人教練退款",
                                                   "場地租用退款",
                                                   "馬拉松報名退款",
                                                   "康文署退款",
                                                   // Round42 sweep
                                                   // 修 Round41：
                                                   // 退回寫法以前
                                                   // 唔計入健身退
                                                   // 款主題。
                                                   "健身退回",
                                                   "健身月費退回",
                                                   "會籍退回",
                                                   "會費退回",
                                                   "瑜伽退回",
                                                   "瑜伽堂退回",
                                                   "普拉提退回",
                                                   "私人教練退回",
                                                   "場地租用退回",
                                                   "馬拉松報名退回",
                                                   "健身年費退回",
                                                   "健身會籍退回",
                                                   "入會費退款",
                                                   "入會費退回",
                                                   "教練費退款",
                                                   "教練費退回",
                                                   "羽毛球場退款",
                                                   "羽毛球場退回",
                                                   "網球場退款",
                                                   "網球場退回",
                                                   "康文署退回",
                                                   "賽事報名退款",
                                                   "賽事報名退回"],
                                 englishKeywords: ["gym refund",
                                                   "fitness refund",
                                                   "membership refund"])
        }
        let asksFitnessExpense = (query.contains("健身開支")
            || query.contains("健身支出") || query.contains("健身費")
            || query.contains("健身月費") || query.contains("健身年費")
            || query.contains("健身幾多") || query.contains("健身")
            || query.contains("瑜伽") || query.contains("瑜珈")
            || query.contains("普拉提") || query.contains("私人教練")
            || query.contains("康文署") || query.contains("羽毛球場")
            || query.contains("網球場") || query.contains("馬拉松")
            || query.contains("場地租用") || query.contains("游泳池")
            || query.contains("保齡") || query.contains("溜冰")
            || query.contains("攀石") || query.contains("泰拳")
            || query.contains("運動開支") || query.contains("運動支出")
            || query.contains("gym expense")
            || query.contains("fitness expense")
            || query.contains("fitness cost")
            || containsEnglish(query, "gym")
            || containsEnglish(query, "yoga")
            || containsEnglish(query, "pilates"))
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("教練收入") && !query.contains("健身津貼")
            // Round42 compile sweep：瑜伽導師收入／健身
            // 工資係收入，唔好俾瑜伽／健身字眼搶做開支。
            && !query.contains("導師收入")
            && !query.contains("健身收入")
            && !query.contains("健身工資")
        if asksFitnessExpense {
            // 明講種類就只計嗰種；冇明講先計全部健身。
            let narrowKeywords: [String]?
            if query.contains("瑜伽") || query.contains("瑜珈")
                || containsEnglish(query, "yoga") {
                narrowKeywords = ["瑜伽", "瑜珈", "yoga"]
            } else if query.contains("普拉提")
                || containsEnglish(query, "pilates") {
                narrowKeywords = ["普拉提", "pilates"]
            } else if query.contains("私人教練")
                || query.contains("健身教練") {
                narrowKeywords = ["私人教練", "健身教練",
                                  "personal trainer"]
            } else if query.contains("康文署")
                || query.contains("羽毛球場")
                || query.contains("網球場")
                || query.contains("場地租用")
                || query.contains("游泳池") {
                narrowKeywords = ["康文署", "smartplay",
                                  "羽毛球場", "網球場",
                                  "壁球場", "體育館",
                                  "游泳池", "泳池",
                                  "場地租用"]
            } else if query.contains("馬拉松") {
                narrowKeywords = ["馬拉松", "渣馬",
                                  "越野跑", "marathon"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "健身開支",
                                 labelEn: "fitness expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "健身", "瑜伽", "瑜珈",
                                     "普拉提", "私人教練",
                                     "康文署", "smartplay",
                                     "體育館", "羽毛球場",
                                     "網球場", "壁球場",
                                     "游泳池", "泳池門票",
                                     "馬拉松", "攀石", "泰拳",
                                     "舒適堡",
                                     // Round42 sweep：會籍
                                     // 費／場地租用／保齡溜
                                     // 冰／賽事報名商戶以前
                                     // 唔計入健身開支總額。
                                     "會籍", "會籍費",
                                     "入會費", "續會費",
                                     "場地租用", "保齡",
                                     "溜冰", "桌球",
                                     "劍擊", "跆拳道",
                                     "抱石", "越野跑",
                                     "渣馬", "賽事報名"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["gym",
                                                   "fitness",
                                                   "yoga",
                                                   "pilates",
                                                   "personal trainer",
                                                   "marathon",
                                                   "f45", "go24",
                                                   "crossfit"])
        }
        // Round42：興趣主題——興趣開支跨娛樂／購物／教
        // 育，分類總額答唔到；工作坊／門票退款同開支分
        // 開計，導師收入唔計入開支。排喺健身之後、稅務
        // 之前：「興趣交稅幾多」照答稅（守衛）。明講種
        // 類（工作坊／鋼琴堂／露營／門票）嗰陣只計嗰
        // 種，唔俾全部興趣總額答非所問。主題按商戶／備
        // 註關鍵字配對，唔用裸「興趣班」做關鍵字（兒童
        // 興趣班教育唔計入成人興趣開支）。
        let asksHobbyRefund = (query.contains("工作坊退款")
            || query.contains("工作坊退回")
            || query.contains("興趣退款")
            || query.contains("興趣堂退款")
            || query.contains("營地費退款")
            || query.contains("門票退款")
            || query.contains("門票退回")
            || query.contains("workshop refund")
            || query.contains("hobby refund"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksHobbyRefund {
            return TopicQuestion(labelZh: "興趣退款",
                                 labelEn: "hobby refunds",
                                 direction: .income,
                                 chineseKeywords: ["工作坊退款",
                                                   "工作坊退回",
                                                   "興趣退款",
                                                   "興趣堂退款",
                                                   "陶藝工作坊退款",
                                                   "鋼琴堂退款",
                                                   "營地費退款",
                                                   "營地費退回",
                                                   "門票退款",
                                                   "門票退回",
                                                   "博物館門票退款",
                                                   "展覽門票退款"],
                                 englishKeywords: ["workshop refund",
                                                   "hobby refund"])
        }
        let asksHobbyExpense = (query.contains("興趣開支")
            || query.contains("興趣支出") || query.contains("興趣費")
            || query.contains("興趣堂") || query.contains("興趣幾多")
            || query.contains("工作坊") || query.contains("陶藝")
            || query.contains("鋼琴堂") || query.contains("結他堂")
            || query.contains("露營") || query.contains("營地費")
            || query.contains("行山團") || query.contains("密室逃脫")
            || query.contains("劇本殺") || query.contains("博物館門票")
            || query.contains("hobby expense")
            || query.contains("hobby cost")
            || query.contains("workshop expense")
            || containsEnglish(query, "hobby"))
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("導師收入") && !query.contains("興趣津貼")
            && !query.contains("興趣班")
        if asksHobbyExpense {
            let narrowKeywords: [String]?
            if query.contains("工作坊") || query.contains("陶藝") {
                narrowKeywords = ["工作坊", "陶藝"]
            } else if query.contains("鋼琴堂")
                || query.contains("結他堂") {
                narrowKeywords = ["鋼琴堂", "結他堂",
                                  "piano lesson",
                                  "guitar lesson"]
            } else if query.contains("露營")
                || query.contains("營地費") {
                narrowKeywords = ["露營", "營地費",
                                  "camping", "glamping"]
            } else if query.contains("博物館門票")
                || query.contains("門票") {
                narrowKeywords = ["博物館門票", "展覽門票",
                                  "演奏會門票", "音樂會門票",
                                  "演唱會門票", "門票"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "興趣開支",
                                 labelEn: "hobby expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "興趣開支", "興趣堂",
                                     "工作坊", "陶藝",
                                     "花藝", "烹飪工作坊",
                                     "烘焙工作坊", "鋼琴堂",
                                     "結他堂", "音樂堂",
                                     "舞蹈堂", "書法堂",
                                     "露營", "營地費",
                                     "行山團", "釣魚船費",
                                     "潛水體驗", "密室逃脫",
                                     "劇本殺", "夾公仔",
                                     "博物館門票", "展覽門票",
                                     "演奏會門票"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["hobby",
                                                   "workshop",
                                                   "piano lesson",
                                                   "escape room",
                                                   "camping"])
        }
        // Round43：餐飲主題——飲食／外食／食飯／餐費問
        // 法以前認唔到分類（分類名係「餐飲」），跌入今
        // 個月總支出答非所問；餐飲／外賣退款同開支分開
        // 計，廚師收入餐飲津貼唔計入開支。排喺興趣之
        // 後、強積金稅務之前：「餐飲交稅幾多」照答稅
        // （守衛）。明講種類（外賣／午餐／咖啡／火鍋／
        // 點心／糖水／手搖）嗰陣只計嗰種，唔俾全部餐飲
        // 總額答非所問。主題按商戶／備註關鍵字配對，唔
        // 用裸「酒／茶／飯」做關鍵字（酒牌雜費、茶葉購
        // 物唔計入餐飲開支）。
        let asksDiningRefund = (query.contains("餐飲退款")
            || query.contains("餐飲退回")
            || query.contains("餐費退款")
            || query.contains("外賣退款")
            || query.contains("外賣退回")
            || query.contains("餐廳退款")
            // Round62 sweep：節日食品退款問法收入，
            // 唔俾下面餐飲開支主題（月餅／生日蛋糕
            // 字眼）搶走計支出。
            || query.contains("月餅退款")
            || query.contains("糭退款")
            || query.contains("年糕退款")
            || query.contains("湯圓退款")
            || query.contains("聖誕大餐退款")
            || query.contains("生日蛋糕退款")
            || query.contains("dining refund")
            || query.contains("restaurant refund")
            || query.contains("takeaway refund"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksDiningRefund {
            return TopicQuestion(labelZh: "餐飲退款",
                                 labelEn: "dining refunds",
                                 direction: .income,
                                 chineseKeywords: ["餐飲退款",
                                                   "餐飲退回",
                                                   "餐費退款",
                                                   "餐費退回",
                                                   "外賣退款",
                                                   "外賣退回",
                                                   "餐廳退款",
                                                   "餐廳退回",
                                                   "訂枱訂金退款",
                                                   "餐券退款",
                                                   "月餅退款",
                                                   "糭退款",
                                                   "年糕退款",
                                                   "湯圓退款",
                                                   "聖誕大餐退款",
                                                   "生日蛋糕退款",
                                                   "到會退款"],
                                 englishKeywords: ["dining refund",
                                                   "restaurant refund",
                                                   "takeaway refund",
                                                   "meal refund"])
        }
        let asksDiningExpense = (query.contains("餐飲開支")
            || query.contains("餐飲支出")
            || query.contains("飲食開支")
            || query.contains("飲食支出")
            || query.contains("外食") || query.contains("食飯")
            || query.contains("餐費") || query.contains("伙食")
            || query.contains("外賣") || query.contains("午餐")
            || query.contains("晚餐") || query.contains("早餐")
            || query.contains("宵夜") || query.contains("下午茶")
            || query.contains("茶餐廳") || query.contains("大排檔")
            || query.contains("點心") || query.contains("飲茶")
            || query.contains("火鍋") || query.contains("打邊爐")
            || query.contains("咖啡") || query.contains("手搖")
            || query.contains("奶茶") || query.contains("糖水")
            || query.contains("甜品") || query.contains("盆菜")
            // Round61：節日食品／生日蛋糕問法餐飲
            // （送月餅／月餅禮盒送禮社交，守衛排除）。
            || query.contains("月餅") || query.contains("糭")
            || query.contains("粽")
            || query.contains("湯圓") || query.contains("年糕")
            || query.contains("聖誕大餐")
            || query.contains("生日蛋糕")
            || query.contains("dining expense")
            || query.contains("food expense")
            || query.contains("eating out")
            || containsEnglish(query, "takeaway")
            || containsEnglish(query, "lunch")
            || containsEnglish(query, "dinner")
            || containsEnglish(query, "breakfast")
            || containsEnglish(query, "coffee")
            || containsEnglish(query, "hotpot"))
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("廚師收入")
            && !query.contains("餐廳收入")
            && !query.contains("餐飲津貼")
            && !query.contains("膳食津貼")
            && !query.contains("烹飪班")
            && !query.contains("咖啡拉花")
            && !query.contains("咖啡師課程")
            && !query.contains("送月餅")
            && !query.contains("月餅禮盒")
            && !query.contains("送糭")
            && !query.contains("送粽")
            && !query.contains("糭禮盒")
            && !query.contains("粽禮盒")
        if asksDiningExpense {
            let narrowKeywords: [String]?
            if query.contains("外賣")
                || containsEnglish(query, "takeaway") {
                narrowKeywords = ["外賣", "foodpanda",
                                  "deliveroo", "keeta"]
            } else if query.contains("午餐")
                || containsEnglish(query, "lunch") {
                narrowKeywords = ["午餐", "lunch"]
            } else if query.contains("晚餐")
                || containsEnglish(query, "dinner") {
                narrowKeywords = ["晚餐", "dinner"]
            } else if query.contains("早餐")
                || containsEnglish(query, "breakfast") {
                narrowKeywords = ["早餐", "breakfast"]
            } else if query.contains("咖啡")
                || containsEnglish(query, "coffee") {
                narrowKeywords = ["咖啡", "星巴克",
                                  "starbucks", "coffee",
                                  "pacific coffee"]
            } else if query.contains("火鍋")
                || query.contains("打邊爐")
                || containsEnglish(query, "hotpot") {
                narrowKeywords = ["火鍋", "打邊爐",
                                  "邊爐", "海底撈",
                                  "牛大人", "hotpot"]
            } else if query.contains("點心")
                || query.contains("飲茶") {
                narrowKeywords = ["點心", "飲茶",
                                  "添好運", "一點心",
                                  "茶樓", "酒樓"]
            } else if query.contains("月餅") {
                // CI355：節日食品按單品窄主題，問月餅唔
                // 計糭、問糭唔計月餅（以前一籃節日食品
                // 全計，兩個問題同一個總額）。
                narrowKeywords = ["月餅"]
            } else if query.contains("糭")
                || query.contains("粽") {
                narrowKeywords = ["糭", "粽"]
            } else if query.contains("湯圓") {
                narrowKeywords = ["湯圓"]
            } else if query.contains("年糕") {
                narrowKeywords = ["年糕"]
            } else if query.contains("聖誕大餐") {
                narrowKeywords = ["聖誕大餐"]
            } else if query.contains("生日蛋糕") {
                narrowKeywords = ["生日蛋糕"]
            } else if query.contains("糖水")
                || query.contains("甜品") {
                narrowKeywords = ["糖水", "甜品",
                                  "許留山", "鮮芋仙",
                                  "佳佳甜品"]
            } else if query.contains("手搖")
                || query.contains("奶茶") {
                narrowKeywords = ["手搖", "奶茶",
                                  "珍珠奶茶", "貢茶",
                                  "喜茶", "天仁茗茶"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "餐飲開支",
                                 labelEn: "dining expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "餐飲", "飲食", "外食",
                                     "餐費", "伙食", "茶餐廳",
                                     "大排檔", "點心", "飲茶",
                                     "糖水", "甜品", "外賣",
                                     "火鍋", "燒肉", "壽司",
                                     "拉麵", "咖啡", "手搖",
                                     "奶茶", "麵包", "蛋糕",
                                     "盆菜", "到會", "餐券",
                                     "太興", "敏華", "添好運",
                                     "鼎泰豐", "利苑", "稻香",
                                     "麥當勞", "大家樂",
                                     "大快活", "譚仔", "星巴克",
                                     "翠華", "蘭芳園", "冰室",
                                     "酒樓", "餐廳", "燒味",
                                     "粉麵", "米線", "快餐",
                                     "飯堂", "早餐", "午餐",
                                     "晚餐", "宵夜", "下午茶"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["dining",
                                                   "food",
                                                   "restaurant",
                                                   "cafe",
                                                   "coffee",
                                                   "foodpanda",
                                                   "deliveroo",
                                                   "keeta",
                                                   "takeaway",
                                                   "lunch",
                                                   "dinner"],
                                 // Round62 sweep：送禮商戶
                                 // 含月餅／糭字眼都係社交，
                                 // 唔計入自己食餐飲總額。
                                 excludeKeywords: ["送月餅",
                                                   "月餅禮盒",
                                                   "送糭", "送粽",
                                                   "糭禮盒",
                                                   "粽禮盒"])
        }
        // Round44：買餸主題——買餸／街市／雜貨問法以
        // 前認唔到分類（分類名係「超市」），跌入今個月
        // 總支出答非所問；超市／買餸退款同開支分開計，
        // 超市收入買餸津貼唔計入開支。排喺餐飲之後、強
        // 積金稅務之前：「買餸交稅幾多」照答稅（守
        // 衛）。明講渠道種類（街市／百佳惠康／蔬菜生果
        // 肉類海鮮）嗰陣只計嗰種，唔俾全部買餸總額答非
        // 所問。主題按商戶／備註關鍵字配對，唔用裸
        // 「蛋／米／油」做關鍵字（蛋撻餐飲、米線餐飲、
        // 油站交通唔計入買餸開支）。
        let asksGroceryRefund = (query.contains("超市退款")
            || query.contains("超市退回")
            || query.contains("買餸退款")
            || query.contains("買餸退回")
            || query.contains("街市退款")
            || query.contains("年貨退款")
            || query.contains("賀年食品退款")
            || query.contains("grocery refund")
            || query.contains("supermarket refund"))
            && !query.contains("交稅") && !query.contains("稅款")
        if asksGroceryRefund {
            return TopicQuestion(labelZh: "超市退款",
                                 labelEn: "grocery refunds",
                                 direction: .income,
                                 chineseKeywords: ["超市退款",
                                                   "超市退回",
                                                   "買餸退款",
                                                   "買餸退回",
                                                   "百佳退款",
                                                   "惠康退款",
                                                   "街市退款",
                                                   "年貨退款",
                                                   "賀年食品退款",
                                                   "菜檔退款"],
                                 englishKeywords: ["grocery refund",
                                                   "supermarket refund",
                                                   "wet market refund"])
        }
        let asksGroceryExpense = (query.contains("買餸")
            || query.contains("超市開支")
            || query.contains("超市支出")
            || query.contains("超市購物")
            || query.contains("街市")
            || query.contains("菜檔")
            || query.contains("雜貨")
            || query.contains("日用品")
            || query.contains("蔬菜")
            || query.contains("生果")
            || query.contains("水果")
            || query.contains("肉類")
            || query.contains("海鮮")
            || query.contains("年貨")
            || query.contains("百佳")
            || query.contains("惠康")
            || query.contains("grocery expense")
            || query.contains("groceries expense")
            || query.contains("supermarket expense")
            || query.contains("wet market")
            || containsEnglish(query, "grocery")
            || containsEnglish(query, "groceries")
            || containsEnglish(query, "supermarket"))
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("超市收入")
            && !query.contains("菜檔收入")
            && !query.contains("買餸津貼")
            && !query.contains("超市津貼")
            && !query.contains("生果金")
        if asksGroceryExpense {
            let narrowKeywords: [String]?
            if query.contains("街市") || query.contains("菜檔")
                || query.contains("wet market") {
                narrowKeywords = ["街市", "菜檔", "肉檔",
                                  "魚檔", "海鮮檔",
                                  "生果檔", "wet market"]
            } else if query.contains("年貨") {
                narrowKeywords = ["年貨", "賀年食品"]
            } else if query.contains("百佳") {
                narrowKeywords = ["百佳", "parknshop"]
            } else if query.contains("惠康") {
                narrowKeywords = ["惠康", "wellcome"]
            } else if query.contains("蔬菜")
                || query.contains("生果")
                || query.contains("水果") {
                narrowKeywords = ["蔬菜", "青菜", "生果",
                                  "水果", "菜檔", "生果檔"]
            } else if query.contains("肉類")
                || query.contains("海鮮") {
                narrowKeywords = ["肉類", "豬肉", "牛肉",
                                  "雞肉", "肉檔", "海鮮",
                                  "鮮魚", "魚檔", "海鮮檔"]
            } else {
                narrowKeywords = nil
            }
            // GH333：明講百佳／惠康係商戶專問，標籤要
            // 講返間商戶（「喺「惠康」支出」），唔好用
            // 買餸開支總稱答商戶問題；配對範圍不變。
            let groceryLabelZh = query.contains("惠康")
                ? "喺「惠康」支出"
                : (query.contains("百佳")
                    ? "喺「百佳」支出" : "買餸開支")
            let groceryLabelEn = query.contains("惠康")
                ? "spending at \"Wellcome\""
                : (query.contains("百佳")
                    ? "spending at \"ParknShop\""
                    : "grocery expenses")
            return TopicQuestion(labelZh: groceryLabelZh,
                                 labelEn: groceryLabelEn,
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "買餸", "餸菜", "食材",
                                     "超市", "街市", "菜檔",
                                     "肉檔", "魚檔", "雜貨",
                                     "日用品", "蔬菜", "生果",
                                     "水果", "肉類", "海鮮",
                                     "百佳", "惠康", "一田",
                                     "佳寶", "大生", "家興",
                                     "優品360", "阿信屋",
                                     "驚安之殿堂", "士多"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["grocery",
                                                   "groceries",
                                                   "supermarket",
                                                   "wet market",
                                                   "parknshop",
                                                   "wellcome",
                                                   "fusion",
                                                   "pandamart",
                                                   "ztore"])
        }
        // Round45：交通主題——車費／港鐵／巴士／的士／
        // 月票問法以前認唔到分類（分類名係「交通」），
        // 跌入今個月總支出答非所問；車費／月票退款同開
        // 支分開計，交通補貼司機收入唔計入開支。排喺買
        // 餸之後、強積金稅務之前：「交通交稅幾多」照答
        // 稅（守衛）。明講種類（港鐵／巴士／的士／月票
        // ／渡輪）嗰陣只計嗰種，唔俾全部交通總額答非所
        // 問。主題按商戶／備註關鍵字配對，唔用裸「車」
        // 做關鍵字（婚車社交、校巴教育、停車養車唔計入
        // 日常交通開支；養車問法照舊跟 Round22 主題）。
        // Round46 compile sweep 修 Round45：月票退回／
        // 港鐵巴士的士退款退回問法以前俾開支主題搶走
        // （含月票／港鐵字眼），退款要先判收入主題。
        // Round47 compile sweep 修 Round46：巴士退回／
        // 小巴電車九巴高鐵退款退回／車費回贈問法以前
        // 俾交通開支主題搶走。改用陣列 contains，唔好
        // 再拉長 || 鏈加重 type-check 負擔。
        let asksTransportRefund = [
            "車費退款", "車費退回", "月票退款", "月票退回",
            "港鐵退款", "港鐵退回", "巴士退款", "巴士退回",
            "的士退款", "的士退回", "全月通退款",
            "全月通退回", "都會票退款", "都會票退回",
            "車票退款", "車票退回", "船票退款", "船票退回",
            "渡輪退款", "渡輪退回", "交通退款", "交通退回",
            "小巴退款", "小巴退回", "電車退款", "電車退回",
            "九巴退款", "九巴退回", "高鐵退款", "高鐵退回",
            "天星小輪退款", "車費回贈", "乘車回贈",
            // Round55 sweep：高鐵票船票退款回贈問法
            // 以前俾交通開支主題搶走（含高鐵字眼）。
            "高鐵票退款", "高鐵票退回", "高鐵票回贈",
            "船票回贈", "港澳船票退款",
            "mtr refund", "bus refund", "taxi refund",
            "fare refund", "transport refund",
            "monthly pass refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksTransportRefund {
            return TopicQuestion(labelZh: "車費退款",
                                 labelEn: "fare refunds",
                                 direction: .income,
                                 chineseKeywords: ["車費退款",
                                                   "車費退回",
                                                   "月票退款",
                                                   "月票退回",
                                                   "交通退款",
                                                   "港鐵退款",
                                                   "港鐵退回",
                                                   "巴士退款",
                                                   "的士退款",
                                                   "全月通退款",
                                                   "都會票退款",
                                                   "車票退款",
                                                   "船票退款",
                                                   "渡輪退款",
                                                   "巴士退回",
                                                   "的士退回",
                                                   "全月通退回",
                                                   "都會票退回",
                                                   "車票退回",
                                                   "船票退回",
                                                   "渡輪退回",
                                                   "交通退回",
                                                   "小巴退款",
                                                   "小巴退回",
                                                   "電車退款",
                                                   "電車退回",
                                                   "九巴退款",
                                                   "九巴退回",
                                                   "高鐵退款",
                                                   "高鐵退回",
                                                   "天星小輪退款",
                                                   "車費回贈",
                                                   "乘車回贈",
                                                   "高鐵票退款",
                                                   "高鐵票退回",
                                                   "高鐵票回贈",
                                                   "船票回贈"],
                                 englishKeywords: ["fare refund",
                                                   "transport refund",
                                                   "mtr refund",
                                                   "bus refund",
                                                   "taxi refund",
                                                   "monthly pass refund"])
        }
        let asksTransportExpense = (query.contains("交通開支")
            || query.contains("交通支出")
            || query.contains("交通費")
            || query.contains("車費")
            || query.contains("港鐵")
            || query.contains("輕鐵")
            || query.contains("巴士")
            || query.contains("小巴")
            || query.contains("電車")
            || query.contains("渡輪")
            || query.contains("天星小輪")
            || query.contains("的士")
            || query.contains("月票")
            || query.contains("全月通")
            || query.contains("都會票")
            || query.contains("乘車")
            || query.contains("通勤")
            || query.contains("高鐵")
            || query.contains("transport expense")
            || query.contains("fare expense")
            || query.contains("monthly pass")
            || containsEnglish(query, "mtr")
            || containsEnglish(query, "bus")
            || containsEnglish(query, "taxi")
            || containsEnglish(query, "ferry")
            || containsEnglish(query, "fare"))
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("交通補貼")
            && !query.contains("車船津貼")
            && !query.contains("交通津貼")
            && !query.contains("司機收入")
            && !query.contains("校巴")
            && !query.contains("婚車")
        if asksTransportExpense {
            let narrowKeywords: [String]?
            if query.contains("港鐵") || query.contains("輕鐵")
                || containsEnglish(query, "mtr") {
                narrowKeywords = ["港鐵", "輕鐵", "mtr",
                                  "全月通", "都會票"]
            } else if query.contains("巴士")
                || query.contains("小巴")
                || containsEnglish(query, "bus") {
                narrowKeywords = ["巴士", "小巴", "九巴",
                                  "城巴", "龍運", "嶼巴",
                                  "kmb", "citybus"]
            } else if query.contains("的士")
                || containsEnglish(query, "taxi") {
                narrowKeywords = ["的士", "飛的", "hktaxi",
                                  "uber", "taxi"]
            } else if query.contains("月票")
                || query.contains("全月通")
                || query.contains("都會票")
                || query.contains("monthly pass") {
                narrowKeywords = ["月票", "全月通",
                                  "都會票", "monthly pass"]
            } else if query.contains("渡輪")
                || query.contains("天星小輪")
                || containsEnglish(query, "ferry") {
                narrowKeywords = ["渡輪", "天星小輪",
                                  "新渡輪", "街渡",
                                  "star ferry", "ferry"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "交通開支",
                                 labelEn: "transport expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "交通", "車費", "交通費",
                                     "乘車", "通勤", "港鐵",
                                     "輕鐵", "巴士", "小巴",
                                     "電車", "渡輪", "的士",
                                     "月票", "全月通", "都會票",
                                     "九巴", "城巴", "龍運",
                                     "天星小輪", "高鐵", "金巴",
                                     "穿梭巴士", "接駁巴士"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["transport",
                                                   "fare",
                                                   "mtr", "bus",
                                                   "taxi", "ferry",
                                                   "monthly pass",
                                                   "kmb", "uber"])
        }
        // Round46：水電煤寬頻電話主題——電費／水費／
        // 煤氣費／寬頻／電話費問法以前認唔到分類（分
        // 類名係「家居水電」，包管理費差餉家傭），跌
        // 入今個月總支出答非所問；電費／寬頻退款同開
        // 支分開計，電費補貼上網費津貼唔計入開支。排
        // 喺交通之後、強積金稅務之前：「電費交稅幾
        // 多」照答稅（守衛）。明講種類（電費／水費／
        // 煤氣／寬頻／電話費）嗰陣只計嗰種，唔俾全部
        // 水電總額答非所問。主題按商戶／備註關鍵字配
        // 對，唔用裸「電」做關鍵字（電動車充電交通、
        // 煤氣爐購物唔計入水電開支）。
        // Round47 compile sweep 修 Round46：水費退回／
        // 煤氣費退回／寬頻退回／品牌退款／電費回贈問
        // 法以前俾水電開支主題搶走（含水費／寬頻字
        // 眼），退款要先判收入主題。改用陣列 contains。
        let asksUtilitiesRefund = [
            "電費退款", "電費退回", "水費退款", "水費退回",
            "煤氣費退款", "煤氣費退回", "寬頻退款",
            "寬頻退回", "電話費退款", "電話費退回",
            "中電退款", "中電退回", "港燈退款", "港燈退回",
            "水務署退款", "香港寬頻退款",
            "電費按金退回", "寬頻按金退回",
            "電費回贈", "寬頻回贈", "水費回贈",
            "electricity refund", "broadband refund",
            "utility refund", "utilities refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksUtilitiesRefund {
            return TopicQuestion(labelZh: "電費退款",
                                 labelEn: "utility refunds",
                                 direction: .income,
                                 chineseKeywords: ["電費退款",
                                                   "電費退回",
                                                   "水費退款",
                                                   "煤氣費退款",
                                                   "寬頻退款",
                                                   "電話費退款",
                                                   "中電退款",
                                                   "港燈退款",
                                                   "電費按金退回",
                                                   "寬頻按金退回",
                                                   "水費退回",
                                                   "煤氣費退回",
                                                   "寬頻退回",
                                                   "電話費退回",
                                                   "中電退回",
                                                   "港燈退回",
                                                   "水務署退款",
                                                   "香港寬頻退款",
                                                   "電費回贈",
                                                   "寬頻回贈",
                                                   "水費回贈"],
                                 englishKeywords: ["electricity refund",
                                                   "broadband refund",
                                                   "utility refund"])
        }
        // Round47 sweep：煤氣／中華電力／香港電燈／香
        // 港電訊／固網手提流動電話／漫遊數據電訊費／
        // 公用事業／utilities 問法以前認唔到主題。
        let asksUtilitiesExpense = [
            "水電開支", "水電費", "水電煤", "電費", "水費",
            "煤氣費", "煤氣", "寬頻", "上網費", "電話費",
            "手機月費", "中電", "港燈", "水務署",
            "香港寬頻", "網上行", "數碼通", "中國移動",
            "中華電力", "香港電燈", "香港電訊", "有線寬頻",
            "固網", "手提電話", "流動電話", "漫遊費",
            "數據費", "電訊費", "公用事業",
            "utility expense", "utilities expense",
            "electricity bill", "water bill", "broadband",
            "phone bill", "utilities", "utility",
            "electricity"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("電費補貼")
            && !query.contains("電費紓緩")
            && !query.contains("上網費津貼")
            && !query.contains("電動車充電")
            && !query.contains("充電樁")
            && !query.contains("煤氣爐")
            && !query.contains("寬頻電視")
        if asksUtilitiesExpense {
            let narrowKeywords: [String]?
            if query.contains("電費") || query.contains("中電")
                || query.contains("港燈")
                || query.contains("electricity") {
                narrowKeywords = ["電費", "中電", "港燈",
                                  "中華電力", "香港電燈",
                                  "clp", "hk electric"]
            } else if query.contains("水費")
                || query.contains("水務署")
                || query.contains("water bill") {
                narrowKeywords = ["水費", "水務署", "水務",
                                  "water supplies"]
            } else if query.contains("煤氣") {
                narrowKeywords = ["煤氣費", "煤氣", "towngas"]
            } else if query.contains("寬頻")
                || query.contains("上網費")
                || query.contains("網上行")
                || query.contains("有線寬頻")
                || query.contains("broadband") {
                narrowKeywords = ["寬頻", "上網費",
                                  "香港寬頻", "網上行",
                                  "hkbn", "netvigator",
                                  "broadband"]
            } else if query.contains("電話費")
                || query.contains("手機月費")
                || query.contains("數碼通")
                || query.contains("中國移動")
                || query.contains("固網")
                || query.contains("手提電話")
                || query.contains("流動電話")
                || query.contains("漫遊費")
                || query.contains("數據費")
                || query.contains("電訊費")
                || query.contains("香港電訊")
                || query.contains("phone bill") {
                narrowKeywords = ["電話費", "手機月費",
                                  "固網電話費", "數碼通",
                                  "中國移動", "smartone",
                                  "csl", "cmhk", "漫遊費",
                                  "數據費", "電訊費",
                                  "香港電訊"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "水電開支",
                                 labelEn: "utility expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "水電", "電費", "水費",
                                     "煤氣費", "煤氣", "寬頻",
                                     "上網費", "電話費",
                                     "手機月費", "中電", "港燈",
                                     "水務署", "香港寬頻",
                                     "網上行", "數碼通",
                                     "中國移動", "香港電訊",
                                     "中華電力", "香港電燈",
                                     "煤氣公司", "香港中華煤氣",
                                     "有線寬頻", "固網電話費",
                                     "漫遊費", "數據費",
                                     "電訊費"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["utilities",
                                                   "utility",
                                                   "electricity",
                                                   "broadband",
                                                   "towngas",
                                                   "hkbn",
                                                   "smartone"])
        }
        // Round47：購物品零售主題——購物／網購／買衫
        // ／化妝品／電器問法以前認唔到分類（分類名係
        // 「購物」，但買衫歸服飾、化妝品歸美容），跌
        // 入今個月總支出答非所問；購物／退貨退款同開
        // 支分開計，購物津貼售貨員薪金唔計入開支。排
        // 喺水電之後、強積金稅務之前：「購物交稅幾
        // 多」照答稅（守衛）；超市購物排喺買餸主題之
        // 前，唔俾呢度搶走。明講種類（網購／服飾／電
        // 器／化妝品／百貨商場）嗰陣只計嗰種，唔俾全
        // 部購物總額答非所問。主題按商戶／備註關鍵字
        // 配對，唔用裸「銀包」做關鍵字（付款方式唔係
        // 購物商戶）。
        // Round48 compile sweep 修 Round47：網購退回
        // ／品牌退款退回／購物回贈／買衫化妝品電器退
        // 款問法以前俾購物開支主題搶走（含購物／網購
        // ／崇光字眼），退款要先判收入主題。改用陣列
        // contains，唔好再拉長 || 鏈加重 type-check。
        let asksShoppingRefund = [
            "購物退款", "購物退回", "網購退款",
            "網購退回", "退貨退款", "退貨退回",
            "淘寶退款", "天貓退款", "京東退款",
            "拼多多退款", "崇光退款", "豐澤退款",
            "莎莎退款", "屈臣氏退款", "萬寧退款",
            "宜家退款", "訂單退款", "商戶退款",
            "買衫退款", "化妝品退款", "電器退款",
            "購物回贈", "網購回贈", "淘寶回贈",
            "崇光回贈", "買衫退回", "化妝品退回",
            "電器退回", "shopping refund",
            "online shopping refund", "return refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksShoppingRefund {
            return TopicQuestion(labelZh: "購物退款",
                                 labelEn: "shopping refunds",
                                 direction: .income,
                                 chineseKeywords: ["購物退款",
                                                   "購物退回",
                                                   "網購退款",
                                                   "退貨退款",
                                                   "淘寶退款",
                                                   "崇光退款",
                                                   "豐澤退款",
                                                   "莎莎退款",
                                                   "訂單退款",
                                                   "網購退回",
                                                   "退貨退回",
                                                   "天貓退款",
                                                   "京東退款",
                                                   "拼多多退款",
                                                   "屈臣氏退款",
                                                   "萬寧退款",
                                                   "宜家退款",
                                                   "商戶退款",
                                                   "買衫退款",
                                                   "化妝品退款",
                                                   "電器退款",
                                                   "購物回贈",
                                                   "網購回贈",
                                                   "淘寶回贈",
                                                   "崇光回贈",
                                                   "買衫退回",
                                                   "化妝品退回",
                                                   "電器退回",
                                                   "退貨"],
                                 englishKeywords: ["shopping refund",
                                                   "online shopping refund",
                                                   "return refund"])
        }
        // Round48 sweep：天貓／宜家／屈臣氏／萬寧／
        // 卓悅／連卡佛／海港城問法以前認唔到主題；
        // 購物補貼／品牌工資收入／售貨員收入問法唔
        // 好俾開支主題搶走。改用陣列 contains。
        let asksShoppingExpense = ([
            "購物", "網購", "買嘢", "買衫", "服飾",
            "化妝品", "護膚品", "香水", "電器",
            "傢俬", "百貨", "商場購物", "崇光",
            "豐澤", "莎莎", "淘寶", "拼多多",
            "京東", "天貓", "宜家", "屈臣氏",
            "萬寧", "卓悅", "連卡佛", "海港城",
            "太古廣場", "無印", "迪卡儂", "周大福",
            "shopping expense", "online shopping"
        ].contains { query.contains($0) }
            || containsEnglish(query, "shopping")
            || containsEnglish(query, "clothing")
            || containsEnglish(query, "clothes"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "購物津貼", "服飾津貼", "售貨員薪金",
                "店員薪金", "購物補貼", "服飾補貼",
                "崇光工資", "京東工資", "崇光收入",
                "京東收入", "售貨員收入", "店員收入",
                "零售收入", "超市購物", "買餸"
            ].contains { query.contains($0) }
        if asksShoppingExpense {
            let narrowKeywords: [String]?
            if query.contains("網購")
                || query.contains("淘寶")
                || query.contains("拼多多")
                || query.contains("京東")
                || query.contains("online shopping") {
                narrowKeywords = ["網購", "淘寶", "拼多多",
                                  "京東", "天貓",
                                  "hktvmall", "amazon",
                                  "shein"]
            } else if query.contains("服飾")
                || query.contains("買衫")
                || containsEnglish(query, "clothing")
                || containsEnglish(query, "clothes") {
                narrowKeywords = ["服飾", "買衫", "衫褲鞋襪",
                                  "波鞋", "手袋",
                                  "uniqlo", "zara"]
            } else if query.contains("化妝品")
                || query.contains("護膚品")
                || query.contains("香水") {
                narrowKeywords = ["化妝品", "護膚品",
                                  "香水", "莎莎", "卓悅",
                                  "卡萊美"]
            } else if query.contains("電器") {
                narrowKeywords = ["電器", "豐澤", "百老匯",
                                  "蘇寧", "雪櫃", "洗衣機",
                                  "冷氣機", "電視機"]
            } else if query.contains("百貨")
                || query.contains("商場購物")
                || query.contains("崇光") {
                narrowKeywords = ["崇光", "連卡佛", "永安百貨",
                                  "先施", "裕華", "千色店",
                                  "海港城", "太古廣場",
                                  "又一城", "朗豪坊"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "購物開支",
                                 labelEn: "shopping expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "購物", "網購", "買嘢",
                                     "買衫", "服飾", "化妝品",
                                     "護膚品", "電器", "傢俬",
                                     "百貨", "崇光", "連卡佛",
                                     "千色店", "卓悅", "莎莎",
                                     "屈臣氏", "萬寧", "豐澤",
                                     "百老匯", "蘇寧", "淘寶",
                                     "拼多多", "京東", "天貓",
                                     "宜家", "實惠", "日本城",
                                     "無印良品", "迪卡儂",
                                     "海港城", "太古廣場",
                                     "又一城", "朗豪坊"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["shopping",
                                                   "online shopping",
                                                   "hktvmall",
                                                   "amazon",
                                                   "ikea", "uniqlo",
                                                   "zara", "sogo",
                                                   "watsons",
                                                   "mannings"])
        }

        // Round48：娛樂主題——娛樂／戲飛／演唱會／
        // 主題公園／唱 K／課金問法以前認唔到主題
        // （分類名係「娛樂」，但串流歸訂閱、周邊歸
        // 購物），跌入今個月總支出答非所問；戲院演
        // 唱會退款中獎同開支分開計，娛樂津貼售票員
        // 薪金唔計入開支。排喺購物之後、強積金稅務
        // 之前：「娛樂交稅幾多」照答稅（守衛）；健
        // 身興趣主題排喺前面，健身娛樂／興趣娛樂唔
        // 俾呢度搶走。明講種類（戲院／演唱會／主題
        // 公園／KTV／課金）嗰陣只計嗰種，唔俾全部
        // 娛樂總額答非所問。主題按商戶／備註關鍵字
        // 配對，唔用裸「票」做關鍵字（車票交通唔計
        // 入娛樂開支）。
        // Round49 compile sweep 修 Round48：娛樂回
        // 贈／戲飛退回／品牌退款問法以前俾娛樂開
        // 支主題搶走（含娛樂／戲飛字眼），退款要先
        // 判收入主題。改用陣列 contains，唔好再拉
        // 長 || 鏈加重 type-check。
        let asksEntertainmentRefund = [
            "娛樂退款", "娛樂退回", "戲院退款",
            "戲飛退款", "演唱會退款", "門票退款",
            "主題公園退款", "迪士尼退款", "課金退款",
            "娛樂回贈", "戲飛回贈", "演唱會回贈",
            "門票回贈", "戲院回贈", "課金回贈",
            "戲飛退回", "戲院退回", "演唱會退回",
            "門票退回", "課金退回", "中獎", "派彩",
            // Round55 sweep：Klook／KKday 回贈問法
            // 以前俾旅行開支主題搶走。
            "klook回贈", "kkday回贈",
            "klook退款", "kkday退款",
            "entertainment refund", "concert refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksEntertainmentRefund {
            return TopicQuestion(labelZh: "娛樂退款",
                                 labelEn: "entertainment refunds",
                                 direction: .income,
                                 chineseKeywords: ["娛樂退款",
                                                   "戲院退款",
                                                   "戲飛退款",
                                                   "演唱會退款",
                                                   "門票退款",
                                                   "主題公園退款",
                                                   "迪士尼退款",
                                                   "海洋公園退款",
                                                   "課金退款",
                                                   "娛樂回贈",
                                                   "戲飛回贈",
                                                   "演唱會回贈",
                                                   "門票回贈",
                                                   "戲院回贈",
                                                   "課金回贈",
                                                   "戲飛退回",
                                                   "戲院退回",
                                                   "演唱會退回",
                                                   "門票退回",
                                                   "課金退回",
                                                   "中獎獎金",
                                                   "派彩",
                                                   "klook回贈",
                                                   "kkday回贈",
                                                   "klook退款",
                                                   "kkday退款"],
                                 englishKeywords: ["entertainment refund",
                                                   "concert refund",
                                                   "movie ticket refund"])
        }
        // Round49 sweep：英皇戲院／嘉禾／城市售票
        // 網／紅館問法以前認唔到主題（觸發表冇裸
        // 「戲院」）；娛樂補貼／品牌工資收入／售票
        // 員收入問法唔好俾開支主題搶走。改用陣列
        // contains。
        let asksEntertainmentExpense = ([
            "娛樂", "戲飛", "電影票", "睇戲", "戲院",
            "演唱會", "音樂會", "音樂劇", "話劇",
            "主題公園", "迪士尼", "海洋公園", "唱k",
            "卡拉ok", "機舖", "課金", "打麻雀",
            "英皇戲院", "嘉禾", "城市售票網", "紅館",
            "entertainment expense"
        ].contains { query.contains($0) }
            || containsEnglish(query, "entertainment")
            || containsEnglish(query, "concert")
            || containsEnglish(query, "karaoke"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "娛樂津貼", "售票員薪金", "娛樂補貼",
                "英皇戲院工資", "迪士尼工資",
                "售票員收入", "演員收入", "健身", "興趣"
            ].contains { query.contains($0) }
        if asksEntertainmentExpense {
            let narrowKeywords: [String]?
            if query.contains("戲飛")
                || query.contains("電影票")
                || query.contains("睇戲")
                || query.contains("戲院") {
                narrowKeywords = ["戲飛", "電影票",
                                  "戲院", "睇戲",
                                  "英皇戲院", "嘉禾",
                                  "百老匯院線", "mcl"]
            } else if query.contains("演唱會")
                || query.contains("音樂會")
                || query.contains("音樂劇")
                || containsEnglish(query, "concert") {
                narrowKeywords = ["演唱會", "音樂會",
                                  "音樂劇", "話劇",
                                  "紅館", "城市售票網",
                                  "快達票"]
            } else if query.contains("主題公園")
                || query.contains("迪士尼")
                || query.contains("海洋公園") {
                narrowKeywords = ["主題公園", "迪士尼",
                                  "海洋公園", "樂園年票",
                                  "水上樂園"]
            } else if query.contains("唱k")
                || query.contains("卡拉ok")
                || containsEnglish(query, "karaoke") {
                narrowKeywords = ["唱k", "卡拉ok",
                                  "neway", "red mr",
                                  "ktv"]
            } else if query.contains("課金")
                || query.contains("機舖") {
                narrowKeywords = ["課金", "機舖",
                                  "遊戲中心", "steam",
                                  "playstation"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "娛樂開支",
                                 labelEn: "entertainment expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "娛樂", "戲飛", "電影票",
                                     "戲院", "演唱會",
                                     "音樂會", "音樂劇",
                                     "話劇", "主題公園",
                                     "迪士尼", "海洋公園",
                                     "唱k", "卡拉ok",
                                     "機舖", "課金",
                                     "打麻雀", "城市售票網",
                                     "紅館", "英皇戲院",
                                     "嘉禾", "百老匯院線"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["entertainment",
                                                   "concert",
                                                   "karaoke",
                                                   "cinema",
                                                   "theme park",
                                                   "steam"])
        }
        // Round49：美容主題——美容／剪髮／facial／
        // 美甲／脫毛問法以前認唔到主題（分類名係
        // 「美容」，但莎莎裸名歸購物、化妝品問法俾
        // 購物主題先判），跌入今個月總支出答非所
        // 問；美容剪髮退款回贈同開支分開計，美容津
        // 貼美容師薪金唔計入開支。排喺娛樂之後、強
        // 積金稅務之前：「美容交稅幾多」照答稅（守
        // 衛）；寵物美容／汽車美容／新娘化妝唔俾呢
        // 度搶走。明講種類（剪髮／facial／美甲／脫
        // 毛）嗰陣只計嗰種，唔俾全部美容總額答非所
        // 問。主題按商戶／備註關鍵字配對。
        let asksBeautyRefund = [
            "美容退款", "美容退回", "剪髮退款",
            "facial退款", "美容療程退款", "脫毛退款",
            "美甲退款", "美容回贈", "剪髮退回",
            // Round50 compile sweep 修 Round49：剪髮
            // facial 美甲脫毛香水回贈、品牌回贈退回、
            // 美容院髮廊醫美退款問法以前俾開支主題搶
            // 走。
            "剪髮回贈", "facial回贈", "美甲回贈",
            "脫毛回贈", "香水回贈", "sephora回贈",
            "sephora退回", "資生堂回贈",
            "美容院退款", "髮廊退款", "醫美退款",
            "化妝品回贈",
            "beauty refund", "haircut refund",
            "facial refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksBeautyRefund {
            return TopicQuestion(labelZh: "美容退款",
                                 labelEn: "beauty refunds",
                                 direction: .income,
                                 chineseKeywords: ["美容退款",
                                                   "美容退回",
                                                   "剪髮退款",
                                                   "facial退款",
                                                   "美容療程退款",
                                                   "脫毛退款",
                                                   "美甲退款",
                                                   "美容回贈",
                                                   "剪髮退回",
                                                   "剪髮回贈",
                                                   "facial回贈",
                                                   "美甲回贈",
                                                   "脫毛回贈",
                                                   "香水回贈",
                                                   "sephora回贈",
                                                   "sephora退回",
                                                   "資生堂回贈",
                                                   "美容院退款",
                                                   "髮廊退款",
                                                   "醫美退款",
                                                   "化妝品回贈",
                                                   "化妝品退款"],
                                 englishKeywords: ["beauty refund",
                                                   "haircut refund",
                                                   "facial refund"])
        }
        let asksBeautyExpense = ([
            "美容", "剪髮", "洗剪吹", "染髮", "電髮",
            "facial", "美甲", "脫毛", "種睫毛",
            "紋眉", "美容院", "髮型屋", "髮廊",
            "理髮", "醫美", "sephora", "資生堂",
            "beauty expense"
        ].contains { query.contains($0) }
            || containsEnglish(query, "beauty")
            || containsEnglish(query, "haircut")
            || containsEnglish(query, "facial")
            || containsEnglish(query, "manicure"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "美容津貼", "美容補貼", "美容師薪金",
                "髮型師薪金", "化妝師薪金",
                "美容師工資", "美容師收入",
                // Round50 sweep：品牌／場所／美甲師理
                // 髮師工資收入問法唔俾美容開支主題搶
                // 走。
                "資生堂工資", "資生堂收入",
                "雅詩蘭黛工資", "sephora工資",
                "sephora收入", "美甲師工資",
                "理髮師工資", "美容院工資",
                "美容院收入", "髮廊工資",
                // Round51 sweep：品牌佣金獎金／場所
                // 工資收入問法唔俾美容開支主題搶走。
                "資生堂薪金", "資生堂佣金",
                "資生堂獎金", "sephora薪金",
                "sephora佣金", "sephora獎金",
                "美甲師佣金", "美甲師獎金",
                "理髮師收入", "美容院佣金",
                "美容院獎金", "髮廊收入",
                "髮廊佣金", "髮廊獎金",
                "美容中心工資", "美容中心收入",
                "美甲店工資", "美甲店收入",
                "髮型屋工資", "髮型屋收入",
                "寵物美容", "汽車美容", "新娘化妝",
                "婚禮", "課程", "化妝班"
            ].contains { query.contains($0) }
        if asksBeautyExpense {
            let narrowKeywords: [String]?
            if query.contains("剪髮")
                || query.contains("洗剪吹")
                || query.contains("染髮")
                || query.contains("電髮")
                || query.contains("髮型")
                || containsEnglish(query, "haircut") {
                narrowKeywords = ["剪髮", "洗剪吹",
                                  "染髮", "電髮",
                                  "髮型屋", "髮廊",
                                  "理髮"]
            } else if query.contains("facial")
                || query.contains("美容療程")
                || containsEnglish(query, "facial") {
                narrowKeywords = ["facial", "美容療程",
                                  "美容院", "面部護理"]
            } else if query.contains("美甲")
                || query.contains("種睫毛")
                || query.contains("紋眉")
                || containsEnglish(query, "manicure") {
                narrowKeywords = ["美甲", "修甲",
                                  "種睫毛", "美睫",
                                  "紋眉", "霧眉"]
            } else if query.contains("脫毛") {
                narrowKeywords = ["脫毛", "激光脫毛",
                                  "冰點脫毛"]
            } else if query.contains("sephora")
                || query.contains("資生堂")
                || query.contains("雅詩蘭黛") {
                // Round50 sweep：明講品牌只計品牌商
                // 戶，唔俾全部美容總額答非所問（跟英
                // 皇戲院問法一樣）。
                narrowKeywords = ["sephora", "資生堂",
                                  "雅詩蘭黛", "蘭蔻",
                                  "植村秀", "歐萊雅"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "美容開支",
                                 labelEn: "beauty expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "美容", "剪髮", "染髮",
                                     "facial", "美甲",
                                     "脫毛", "美容院",
                                     "髮型屋", "髮廊",
                                     "化妝品", "護膚品",
                                     "香水", "精華",
                                     "sephora", "資生堂",
                                     "醫美", "種睫毛",
                                     "紋眉"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["beauty",
                                                   "haircut",
                                                   "facial",
                                                   "manicure",
                                                   "salon",
                                                   "sephora"])
        }
        // Round50：醫療主題——睇醫生／診金／藥費／
        // 牙醫／中醫／體檢問法以前認唔到主題（分類
        // 名係「醫療」，但睇醫生藥費問法跌入今個月
        // 總支出答非所問）；醫療診金退款回贈同開支
        // 分開計，醫療津貼醫生護士薪金唔計入開支。
        // 排喺美容之後、強積金稅務之前：「醫療交稅
        // 幾多」照答稅（守衛）；醫療保險問法俾保險
        // 主題先判，寵物醫療／醫美／護老院舍／外傭
        // 醫療／移民體檢／學童牙科唔俾呢度搶走。明
        // 講種類（牙醫／中醫／體檢／藥費／睇醫生）
        // 嗰陣只計嗰種，唔俾全部醫療總額答非所問。
        // 主題按商戶／備註關鍵字配對。
        let asksMedicalRefund = [
            "醫療退款", "醫療退回", "診金退款",
            "藥費退款", "住院退款", "手術退款",
            "牙科退款", "中醫退款", "體檢退款",
            "醫療回贈", "診金退回",
            // Round51 compile sweep 修 Round50：睇
            // 醫生診金藥費牙醫中醫體檢疫苗回贈、機
            // 構品牌回贈退款問法以前俾開支主題搶
            // 走。
            "睇醫生回贈", "診金回贈", "藥費回贈",
            "牙醫回贈", "牙醫退款", "補牙回贈",
            "補牙退款", "中醫回贈", "體檢回贈",
            "疫苗回贈", "養和回贈", "養和退款",
            "卓健回贈", "卓健退款", "醫院退款",
            "醫院回贈", "診所退款", "診所回贈",
            "藥房退款", "藥房回贈", "推拿退款",
            "洗牙退款",
            "medical refund", "clinic refund",
            "dental refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksMedicalRefund {
            return TopicQuestion(labelZh: "醫療退款",
                                 labelEn: "medical refunds",
                                 direction: .income,
                                 chineseKeywords: ["醫療退款",
                                                   "醫療退回",
                                                   "診金退款",
                                                   "藥費退款",
                                                   "住院退款",
                                                   "手術退款",
                                                   "牙科退款",
                                                   "中醫退款",
                                                   "體檢退款",
                                                   "醫療回贈",
                                                   "診金退回",
                                                   "睇醫生回贈",
                                                   "診金回贈",
                                                   "藥費回贈",
                                                   "牙醫回贈",
                                                   "牙醫退款",
                                                   "補牙回贈",
                                                   "補牙退款",
                                                   "中醫回贈",
                                                   "體檢回贈",
                                                   "疫苗回贈",
                                                   "養和回贈",
                                                   "養和退款",
                                                   "卓健回贈",
                                                   "卓健退款",
                                                   "醫院退款",
                                                   "醫院回贈",
                                                   "診所退款",
                                                   "診所回贈",
                                                   "藥房退款",
                                                   "藥房回贈",
                                                   "推拿退款",
                                                   "洗牙退款"],
                                 englishKeywords: ["medical refund",
                                                   "clinic refund",
                                                   "dental refund"])
        }
        let asksMedicalExpense = ([
            "醫療", "睇醫生", "看醫生", "診金", "藥費",
            "門診", "覆診", "急症室", "住院", "手術費",
            "牙醫", "牙科", "補牙", "洗牙", "中醫",
            "針灸", "推拿", "脊醫", "物理治療",
            "驗身", "體檢", "身體檢查", "抽血",
            "疫苗", "流感針", "配眼鏡", "診所",
            "醫院", "藥房", "養和", "卓健",
            // Round51 sweep：仁安醫思余仁生等品牌
            // 問法以前認唔到主題。
            "仁安", "醫思", "余仁生", "位元堂",
            "港怡", "聖保祿",
            "medical expense"
        ].contains { query.contains($0) }
            || containsEnglish(query, "medical")
            || containsEnglish(query, "doctor")
            || containsEnglish(query, "clinic")
            || containsEnglish(query, "dental")
            || containsEnglish(query, "pharmacy"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "醫療津貼", "醫療補貼", "醫生薪金",
                "護士薪金",
                // Round51 sweep：品牌／場所／醫護工
                // 資收入佣金問法唔俾醫療開支主題搶
                // 走。
                "養和工資", "養和收入", "卓健工資",
                "卓健收入", "醫生收入", "護士工資",
                "護士收入", "牙醫工資", "牙醫薪金",
                "醫院工資", "醫院收入", "診所工資",
                "診所收入", "藥房工資", "藥房收入",
                "醫療工資", "醫療收入", "醫療薪金",
                "醫生佣金", "護士佣金", "余仁生工資",
                "醫療保險", "寵物醫療",
                "動物醫院", "醫美", "美容", "護老",
                "院舍", "外傭醫療", "移民體檢",
                "學童牙科", "課程", "捐款"
            ].contains { query.contains($0) }
        if asksMedicalExpense {
            let narrowKeywords: [String]?
            if query.contains("牙醫")
                || query.contains("牙科")
                || query.contains("補牙")
                || query.contains("洗牙")
                || containsEnglish(query, "dental") {
                narrowKeywords = ["牙醫", "牙科",
                                  "補牙", "洗牙",
                                  "剝牙", "箍牙",
                                  "植牙", "杜牙根"]
            } else if query.contains("中醫")
                || query.contains("針灸")
                || query.contains("推拿")
                || query.contains("脊醫") {
                narrowKeywords = ["中醫", "針灸",
                                  "推拿", "脊醫",
                                  "正骨", "拔罐",
                                  "刮痧", "跌打"]
            } else if query.contains("體檢")
                || query.contains("驗身")
                || query.contains("身體檢查")
                || query.contains("抽血") {
                narrowKeywords = ["體檢", "驗身",
                                  "身體檢查", "抽血",
                                  "驗血", "化驗",
                                  "健康檢查"]
            } else if query.contains("藥費")
                || query.contains("藥房")
                || containsEnglish(query, "pharmacy") {
                narrowKeywords = ["藥費", "藥房",
                                  "感冒藥", "配藥",
                                  "處方藥", "藥物"]
            } else if query.contains("睇醫生")
                || query.contains("診金")
                || query.contains("門診")
                || query.contains("覆診") {
                narrowKeywords = ["睇醫生", "診金",
                                  "門診", "覆診",
                                  "診症", "普通科",
                                  "專科醫生"]
            } else if query.contains("養和")
                || query.contains("卓健")
                || query.contains("仁安")
                || query.contains("醫思")
                || query.contains("余仁生") {
                // Round51 sweep：明講機構品牌只計品
                // 牌商戶，唔俾全部醫療總額答非所問
                // （跟 Sephora 問法一樣）。
                narrowKeywords = ["養和", "卓健",
                                  "仁安", "醫思",
                                  "余仁生", "位元堂",
                                  "港怡", "聖保祿"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "醫療開支",
                                 labelEn: "medical expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "醫療", "睇醫生", "診金",
                                     "藥費", "門診", "覆診",
                                     "急症室", "住院", "牙醫",
                                     "牙科", "中醫", "針灸",
                                     "推拿", "物理治療",
                                     "體檢", "驗身", "疫苗",
                                     "診所", "醫院", "藥房",
                                     "養和", "卓健", "配眼鏡"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["medical",
                                                   "doctor",
                                                   "clinic",
                                                   "dental",
                                                   "pharmacy",
                                                   "hospital"])
        }
        // Round51：寵物主題——寵物開支／毛孩／貓
        // 糧／獸醫／寵物美容問法以前認唔到主題（分
        // 類名係「雜費」，包捐款入貨等），跌入今個
        // 月總支出答非所問；寵物貓糧退款回贈同開支
        // 分開計，寵物津貼獸醫薪金唔計入開支。排喺
        // 醫療之後、強積金稅務之前：「寵物交稅幾
        // 多」照答稅（守衛）；寵物保險問法俾保險主
        // 題先判，寵物咖啡店貓 cafe 寵物餐廳（餐
        // 飲）、寵物美容課程（教育）唔俾呢度搶走。
        // 明講種類（貓糧／獸醫／寵物美容／寄宿）嗰
        // 陣只計嗰種，唔俾全部寵物總額答非所問。主
        // 題按商戶／備註關鍵字配對。
        let asksPetRefund = [
            "寵物退款", "寵物退回", "貓糧退款",
            "狗糧退款", "獸醫退款", "寵物美容退款",
            "寵物回贈", "貓糧回贈", "貓糧退回",
            "獸醫回贈", "寵物店退款", "小佩退款",
            // Round52 sweep：毛孩絕育狗牌貓砂回贈退
            // 回問法以前俾開支主題搶走。
            "毛孩退款", "毛孩回贈", "毛孩退回",
            "絕育退款", "絕育回贈", "狗牌退款",
            "貓砂退款", "貓砂回贈", "小佩退回",
            "寵物寄宿退款", "寵物寄宿回贈",
            // Round52 sweep 補：狗糧小佩寵物美容回
            // 贈問法以前俾開支主題搶走。
            "狗糧回贈", "狗糧退回", "小佩回贈",
            "寵物美容回贈", "獸醫退回",
            "寵物店回贈",
            "pet refund", "vet refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksPetRefund {
            return TopicQuestion(labelZh: "寵物退款",
                                 labelEn: "pet refunds",
                                 direction: .income,
                                 chineseKeywords: ["寵物退款",
                                                   "寵物退回",
                                                   "貓糧退款",
                                                   "狗糧退款",
                                                   "獸醫退款",
                                                   "寵物美容退款",
                                                   "寵物回贈",
                                                   "貓糧回贈",
                                                   "貓糧退回",
                                                   "獸醫回贈",
                                                   "寵物店退款",
                                                   "小佩退款",
                                                   "毛孩退款",
                                                   "毛孩回贈",
                                                   "毛孩退回",
                                                   "絕育退款",
                                                   "絕育回贈",
                                                   "狗牌退款",
                                                   "貓砂退款",
                                                   "貓砂回贈",
                                                   "小佩退回",
                                                   "寵物寄宿退款",
                                                   "寵物寄宿回贈",
                                                   "狗糧回贈",
                                                   "狗糧退回",
                                                   "小佩回贈",
                                                   "寵物美容回贈",
                                                   "獸醫退回",
                                                   "寵物店回贈"],
                                 englishKeywords: ["pet refund",
                                                   "vet refund"])
        }
        let asksPetExpense = ([
            "寵物", "毛孩", "貓主子", "主子開支",
            "貓咪", "狗狗", "獸醫", "動物醫院",
            "貓糧", "狗糧", "貓砂", "絕育",
            "狗牌", "寵物美容", "寵物寄宿",
            "寵物酒店", "寵物訓練", "寵物的士",
            "小佩", "petkit", "q-pets",
            // Round52 sweep：寵物國度／愛護動物協會
            // 問法以前認唔到主題。
            "寵物國度", "愛護動物協會", "spca",
            "pet expense"
        ].contains { query.contains($0) }
            || containsEnglish(query, "pet")
            || containsEnglish(query, "vet"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "寵物津貼", "寵物補貼", "獸醫薪金",
                "獸醫工資", "寵物保險", "寵物咖啡",
                "貓cafe", "貓 cafe", "寵物餐廳",
                "課程", "捐款", "寵物美容師工資",
                "寵物店工資", "寵物店收入",
                // Round52 sweep：品牌機構工資收入問法
                // 唔俾寵物開支主題搶走。
                "寵物國度工資", "寵物國度收入",
                "愛護動物協會工資", "spca工資",
                "小佩工資", "小佩收入",
                "獸醫收入", "獸醫佣金",
                // Round52 sweep 補：品牌角色佣金獎金
                // 問法唔俾寵物開支主題搶走。
                "小佩佣金", "獸醫獎金",
                "寵物美容師薪金", "寵物美容師收入",
                "寵物美容師佣金", "寵物店薪金",
                "寵物店佣金", "寵物店獎金",
                "寵物國度佣金", "寵物國度獎金",
                "q-pets工資", "放狗工資",
                "寵物保姆收入"
            ].contains { query.contains($0) }
        if asksPetExpense {
            let narrowKeywords: [String]?
            if query.contains("貓糧")
                || query.contains("狗糧")
                || query.contains("寵物糧")
                || query.contains("貓砂") {
                narrowKeywords = ["貓糧", "狗糧",
                                  "寵物糧", "貓砂",
                                  "貓罐頭", "寵物食品",
                                  "寵物零食"]
            } else if query.contains("獸醫")
                || query.contains("動物醫院")
                || query.contains("寵物醫療")
                || query.contains("絕育")
                || containsEnglish(query, "vet") {
                narrowKeywords = ["獸醫", "動物醫院",
                                  "動物診所", "寵物醫療",
                                  "寵物疫苗", "絕育",
                                  "spca", "愛護動物協會"]
            } else if query.contains("寵物美容")
                || query.contains("寵物沖涼")
                || query.contains("剪毛") {
                narrowKeywords = ["寵物美容",
                                  "寵物沖涼", "剪毛",
                                  "貓沖涼", "狗沖涼"]
            } else if query.contains("寵物寄宿")
                || query.contains("寵物酒店")
                || query.contains("寵物託管") {
                narrowKeywords = ["寵物寄宿",
                                  "寵物寄養", "寵物酒店",
                                  "寵物託管", "寵物保姆"]
            } else if query.contains("小佩")
                || query.contains("petkit")
                || query.contains("q-pets")
                || query.contains("寵物國度")
                || query.contains("愛護動物協會") {
                narrowKeywords = ["小佩", "petkit",
                                  "q-pets", "寵物國度",
                                  "whiskers n paws",
                                  "愛護動物協會", "spca"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "寵物開支",
                                 labelEn: "pet expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "寵物", "毛孩", "貓主子",
                                     "貓咪", "狗狗", "獸醫",
                                     "動物醫院", "貓糧",
                                     "狗糧", "貓砂", "絕育",
                                     "寵物美容", "寵物寄宿",
                                     "寵物酒店", "寵物訓練",
                                     "寵物的士", "小佩",
                                     "寵物店", "愛護動物協會",
                                     "spca"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["pet",
                                                   "vet",
                                                   "petkit",
                                                   "q-pets"])
        }
        // Round52：社交主題——社交開支／利是／聚會
        // ／派對／送禮／夾錢問法以前認唔到主題（分
        // 類名係「社交」，但利是聚會問法跌入今個月
        // 總支出答非所問）；收利是收紅包聚會退款同
        // 開支分開計，社交津貼開工利是唔計入開支。
        // 排喺寵物之後、強積金稅務之前：「社交交稅
        // 幾多」照答稅（守衛）；婚禮人情禮金帛金喪
        // 禮滿月百日宴謝師宴退休歡送（既有主題）、
        // 外傭利是（家居）、校友會費（教育）、慈善
        // 晚宴捐款（雜費）唔俾呢度搶走。明講種類
        // （利是／聚會／送禮／團年飯）嗰陣只計嗰
        // 種，唔俾全部社交總額答非所問。主題按商戶
        // ／備註關鍵字配對。
        let asksSocialIncome = [
            "收利是", "收到利是", "利是收入",
            "逗利是", "收紅包", "收到紅包",
            "紅包收入", "收到賀禮", "賀禮收入",
            "聚會退款", "聚餐退款", "派對退款",
            "送禮退款", "利是退回",
            // Round53 sweep：利是聚會派對送禮回贈問
            // 法以前俾社交開支主題搶走。
            "利是回贈", "紅包回贈", "聚會回贈",
            "聚餐回贈", "派對回贈", "送禮回贈",
            "生日禮物退款", "生日禮物回贈",
            "團年飯回贈", "夾錢退款",
            // Round61：節日送禮退款問法收入社交。
            "節日禮物退款", "交換禮物退款",
            "生日飯退款", "中秋禮盒退款",
            // Round62 sweep：賀年／月餅糭禮盒送禮退
            // 款問法收入，唔俾社交開支主題搶走。
            "賀年禮盒退款", "聖誕禮物退回",
            "送糭退款", "月餅禮盒退款",
            "糭禮盒退款",
            "lai see received", "red packet received"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksSocialIncome {
            return TopicQuestion(labelZh: "收利是",
                                 labelEn: "lai see received",
                                 direction: .income,
                                 chineseKeywords: ["收利是",
                                                   "收到利是",
                                                   "利是收入",
                                                   "逗利是",
                                                   "收紅包",
                                                   "收到紅包",
                                                   "紅包收入",
                                                   "收到賀禮",
                                                   "賀禮收入",
                                                   "聚會退款",
                                                   "聚餐退款",
                                                   "派對退款",
                                                   "送禮退款",
                                                   "利是退回",
                                                   "利是回贈",
                                                   "紅包回贈",
                                                   "聚會回贈",
                                                   "聚餐回贈",
                                                   "派對回贈",
                                                   "送禮回贈",
                                                   "生日禮物退款",
                                                   "生日禮物回贈",
                                                   "團年飯回贈",
                                                   "節日禮物退款",
                                                   "交換禮物退款",
                                                   "生日飯退款",
                                                   "中秋禮盒退款",
                                                   "賀年禮盒退款",
                                                   "聖誕禮物退回",
                                                   "送糭退款",
                                                   "月餅禮盒退款",
                                                   "糭禮盒退款",
                                                   "夾錢退款"],
                                 englishKeywords: ["lai see received",
                                                   "red packet received"])
        }
        let asksSocialExpense = ([
            "社交", "利是", "紅包", "聚會",
            "聚餐", "派對", "送禮", "生日禮物",
            "聖誕禮物", "團年飯", "開年飯",
            // Round61：節日送禮／生日飯問法社交。
            "節日禮物", "節日禮盒", "生日飯",
            "交換禮物", "中秋禮盒", "賀年禮品",
            "利是封", "冬至飯",
            // Round62 sweep：送月餅糭／禮盒／端午新
            // 年拜年賀年禮盒／中秋飯做冬問法以前餐
            // 飲守衛排除後社交又認唔到，跌總支出。
            "送月餅", "月餅禮盒", "送糭", "送粽",
            "糭禮盒", "粽禮盒", "端午禮盒",
            "新年禮盒", "拜年禮物", "賀年禮盒",
            "中秋飯", "做冬",
            "夾錢", "飯局", "慶功宴", "春茗",
            "喜酒", "人情費", "同學會",
            "social expense", "lai see",
            "red packet"
        ].contains { query.contains($0) }
            || containsEnglish(query, "social")
            || containsEnglish(query, "gathering"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "社交津貼", "社交補貼", "開工利是",
                // Round61：僱主利是薪金，唔計社交支出。
                "花紅利是", "利是花紅", "收工利是",
                "公司利是", "老闆利是", "僱主利是",
                "開工紅包", "花紅紅包",
                "活動統籌薪金", "派對公司工資",
                "派對公司收入", "婚禮", "婚宴",
                // Round53 sweep：社交工資／派對公司獎
                // 金／統籌工資問法唔俾社交開支主題搶
                // 走。
                "社交工資", "社交佣金", "社交獎金",
                "派對公司獎金", "派對統籌工資",
                "派對統籌收入", "聚會統籌工資",
                "活動統籌獎金", "活動司儀工資",
                "禮金", "人情收入", "收到人情",
                "帛金", "喪禮", "殯儀", "滿月",
                "百日宴", "謝師宴", "退休",
                "歡送宴", "外傭利是", "家傭利是",
                "校友會", "課程", "捐款", "慈善",
                "社交媒體", "寵物派對"
            ].contains { query.contains($0) }
        if asksSocialExpense {
            let narrowKeywords: [String]?
            if query.contains("利是")
                || query.contains("紅包")
                || query.contains("lai see")
                || query.contains("red packet") {
                narrowKeywords = ["利是", "紅包",
                                  "派利是", "派紅包",
                                  "人情費"]
            } else if query.contains("聚會")
                || query.contains("聚餐")
                || query.contains("派對")
                || query.contains("飯局")
                || containsEnglish(query, "gathering") {
                narrowKeywords = ["聚會", "聚餐",
                                  "派對", "飯局",
                                  "生日會", "慶功宴",
                                  "歡送會", "迎新會"]
            } else if query.contains("送月餅")
                || query.contains("月餅禮盒") {
                // CI355：送禮按單品窄主題，問送月餅唔計
                // 糭禮盒、問糭禮盒唔計送月餅。
                narrowKeywords = ["送月餅", "月餅禮盒"]
            } else if query.contains("糭禮盒")
                || query.contains("粽禮盒")
                || query.contains("送糭")
                || query.contains("送粽") {
                narrowKeywords = ["糭禮盒", "粽禮盒",
                                  "送糭", "送粽"]
            } else if query.contains("賀年禮盒") {
                narrowKeywords = ["賀年禮盒", "賀年禮品"]
            } else if query.contains("送禮")
                || query.contains("禮物")
                || query.contains("賀年禮盒")
                || query.contains("節日禮盒")
                || query.contains("中秋禮盒")
                || query.contains("賀年禮品")
                || query.contains("送月餅")
                || query.contains("月餅禮盒")
                || query.contains("送糭")
                || query.contains("送粽")
                || query.contains("糭禮盒")
                || query.contains("粽禮盒")
                || query.contains("端午禮盒")
                || query.contains("新年禮盒")
                || query.contains("拜年禮物") {
                narrowKeywords = ["送禮", "生日禮物",
                                  "聖誕禮物", "交換禮物",
                                  "情人節禮物",
                                  "母親節禮物",
                                  "父親節禮物",
                                  "節日禮物", "節日禮盒",
                                  "中秋禮盒", "端午禮盒",
                                  "新年禮盒", "賀年禮品",
                                  "送糭", "送粽",
                                  "糭禮盒", "粽禮盒",
                                  "月餅禮盒", "拜年禮物",
                                  "賀年禮盒", "送月餅"]
            } else if query.contains("生日飯")
                || query.contains("冬至飯")
                || query.contains("中秋飯")
                || query.contains("做冬") {
                // Round61：生日飯／節日飯局窄主題。
                narrowKeywords = ["生日飯", "冬至飯",
                                  "中秋飯", "做冬",
                                  "團年飯", "開年飯"]
            } else if query.contains("團年飯")
                || query.contains("開年飯")
                || query.contains("春茗") {
                narrowKeywords = ["團年飯", "開年飯",
                                  "團年宴", "開年宴",
                                  "春茗", "公司晚宴"]
            } else if query.contains("夾錢")
                || query.contains("aa制") {
                narrowKeywords = ["夾錢", "aa制",
                                  "夾份", "請客"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "社交開支",
                                 labelEn: "social expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "社交", "利是", "紅包",
                                     "聚會", "聚餐", "派對",
                                     "送禮", "生日禮物",
                                     "團年飯", "開年飯",
                                     "夾錢", "飯局",
                                     "慶功宴", "春茗",
                                     "喜酒", "人情費",
                                     "同學會"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["social",
                                                   "lai see",
                                                   "red packet",
                                                   "gathering"])
        }
        // Round53：教育主題——教育開支／網課／培
        // 訓／進修／語言課程／專業考試／教材／講座
        // 問法以前認唔到主題（分類名係「教育」，但
        // 網課培訓問法跌入今個月總支出答非所問）；
        // 課程培訓退款、教育培訓津貼同開支分開計，
        // 教育津貼講師收入唔計入開支。排喺社交之
        // 後、強積金稅務之前：「教育交稅幾多」照答
        // 稅（守衛）；學校開支學費（學校主題）、工
        // 作坊興趣堂（娛樂）、外傭培訓（家居）、託
        // 嬰育兒、捐款慈善、教育基金儲蓄、訂閱唔俾
        // 呢度搶走。明講種類（網課／培訓／進修／語
        // 言／教材／講座）嗰陣只計嗰種，唔俾全部教
        // 育總額答非所問。主題按商戶／備註關鍵字配
        // 對。
        let asksEducationIncome = [
            "課程退款", "課程退回", "課程回贈",
            "培訓退款", "培訓退回", "教育退款",
            "教育退回", "進修退款", "網課退款",
            "網課退回", "教材退款", "講座退款",
            "研討會退款",
            // Round54 sweep：網課教材講座進修回贈問
            // 法以前俾教育開支主題搶走。
            "網課回贈", "教材回贈", "講座回贈",
            "研討會回贈", "進修回贈", "學費回贈",
            "education refund",
            "course refund", "training refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksEducationIncome {
            return TopicQuestion(labelZh: "課程退款",
                                 labelEn: "course refunds",
                                 direction: .income,
                                 chineseKeywords: ["課程退款",
                                                   "課程退回",
                                                   "課程回贈",
                                                   "培訓退款",
                                                   "培訓退回",
                                                   "教育退款",
                                                   "教育退回",
                                                   "進修退款",
                                                   "網課退款",
                                                   "網課退回",
                                                   "教材退款",
                                                   "講座退款",
                                                   "研討會退款",
                                                   "網課回贈",
                                                   "教材回贈",
                                                   "講座回贈",
                                                   "研討會回贈",
                                                   "進修回贈",
                                                   "學費回贈"],
                                 englishKeywords: ["education refund",
                                                   "course refund",
                                                   "training refund"])
        }
        let asksEducationAllowance = [
            "教育津貼", "培訓津貼", "進修津貼",
            "教育補貼", "培訓補貼", "培訓資助",
            "教育資助", "再培訓津貼", "學習津貼",
            "education allowance",
            "training allowance"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksEducationAllowance {
            return TopicQuestion(labelZh: "教育津貼",
                                 labelEn: "education allowances",
                                 direction: .income,
                                 chineseKeywords: ["教育津貼",
                                                   "培訓津貼",
                                                   "進修津貼",
                                                   "教育補貼",
                                                   "培訓補貼",
                                                   "培訓資助",
                                                   "教育資助",
                                                   "再培訓津貼",
                                                   "學習津貼"],
                                 englishKeywords: ["education allowance",
                                                   "training allowance",
                                                   "training subsidy"])
        }
        let asksEducationExpense = ([
            "教育", "進修", "培訓", "網課",
            "課程費", "課程開支", "語言課程",
            "語言班", "日文班", "韓文班",
            "專業考試", "考牌", "教材", "講座",
            "研討會", "升學顧問", "留學",
            "謝師宴", "udemy", "coursera",
            "duolingo", "education expense",
            "training expense", "online course",
            "language course", "course fee"
        ].contains { query.contains($0) }
            || containsEnglish(query, "education")
            || containsEnglish(query, "training"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "教育津貼", "培訓津貼", "進修津貼",
                "教育補貼", "培訓資助", "講師收入",
                "講師工資", "教師收入", "課程收入",
                // Round54 sweep：教育培訓講師工資佣金
                // 獎金問法唔俾教育開支主題搶走。
                "教育工資", "教育佣金", "教育獎金",
                "培訓工資", "培訓佣金", "培訓獎金",
                "講師佣金", "講師獎金", "教師工資",
                "教師佣金", "教師獎金",
                "學校開支", "學校支出", "學校雜費",
                "學費幾多", "學校幾多", "家教會",
                "校友會", "工作坊", "興趣堂",
                "外傭", "家傭", "託嬰", "育兒",
                "嬰兒", "捐款", "慈善", "教育基金",
                "教育儲蓄", "持續進修基金", "訂閱",
                "社交", "婚禮", "寵物"
            ].contains { query.contains($0) }
        if asksEducationExpense {
            let narrowKeywords: [String]?
            if query.contains("網課")
                || query.contains("網上課程")
                || query.contains("線上課程")
                || query.contains("udemy")
                || query.contains("coursera")
                || query.contains("online course") {
                narrowKeywords = ["網課", "網上課程",
                                  "線上課程", "遙距課程",
                                  "學習平台", "udemy",
                                  "coursera", "duolingo"]
            } else if query.contains("培訓")
                || query.contains("training") {
                narrowKeywords = ["培訓費", "培訓開支",
                                  "培訓課程", "職業培訓",
                                  "技能培訓", "在職培訓",
                                  "培訓中心", "培訓機構"]
            } else if query.contains("進修") {
                narrowKeywords = ["進修費", "進修開支",
                                  "進修課程", "持續進修課程",
                                  "進修學院"]
            } else if query.contains("語言")
                || query.contains("日文")
                || query.contains("韓文")
                || query.contains("language course") {
                narrowKeywords = ["語言課程", "語言班",
                                  "語言中心", "英文課程",
                                  "日文課程", "日文班",
                                  "韓文課程", "韓文班",
                                  "普通話課程", "廣東話班"]
            } else if query.contains("教材")
                || query.contains("參考書")
                || query.contains("學習用品") {
                narrowKeywords = ["教材費", "教材",
                                  "參考書", "練習冊",
                                  "題庫", "學習用品",
                                  "書籍費"]
            } else if query.contains("講座")
                || query.contains("研討會") {
                narrowKeywords = ["講座費", "講座",
                                  "研討會費", "研討會",
                                  "學術研討會"]
            } else if query.contains("專業考試")
                || query.contains("考牌") {
                narrowKeywords = ["專業考試", "考牌費",
                                  "會計師考試", "hkicpa",
                                  "acca", "地產代理考試",
                                  "保險中介人考試",
                                  "證券考試", "導遊考試",
                                  "救生員考試", "急救證書"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "教育開支",
                                 labelEn: "education expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "教育", "課程", "培訓",
                                     "進修", "網課", "學費",
                                     "學校", "補習", "教材",
                                     "書店", "誠品", "文具",
                                     "考試", "語言", "講座",
                                     "研討會", "大學", "學院",
                                     "幼稚園", "興趣班",
                                     "校服", "書簿", "校巴",
                                     "午膳費", "謝師宴",
                                     "參考書", "學習用品"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["education",
                                                   "training",
                                                   "course",
                                                   "tuition",
                                                   "tutorial",
                                                   "udemy",
                                                   "coursera",
                                                   "duolingo"])
        }
        // Round54：旅行主題——旅行開支／機票／酒
        // 店／旅行團／景點問法以前認唔到主題（分類
        // 按性質分交通娛樂，分類總額答唔到成個旅
        // 行）；機票酒店旅行團退款、旅遊出差津貼同
        // 開支分開計，旅遊津貼導遊收入唔計入開支。
        // 排喺教育之後、強積金稅務之前：「旅行交稅
        // 幾多」照答稅（守衛）；旅遊保險（保險主
        // 題排先）、學校旅行遊學（教育）、蜜月婚宴
        // （社交）、外傭機票（家居）、寵物酒店（寵
        // 物主題排先）、簽證護照（移民）、漫遊費
        // （水電）唔俾呢度搶走。明講種類（機票／酒
        // 店／旅行團／景點）嗰陣只計嗰種，唔俾全部
        // 旅行總額答非所問。主題按商戶／備註關鍵字
        // 配對。
        let asksTravelIncome = [
            "機票退款", "機票退回", "機票回贈",
            "航班退款", "酒店退款", "酒店退回",
            "酒店回贈", "旅行團退款", "旅行團退回",
            "旅行退款", "旅遊退款", "住宿退款",
            "訂房退款", "郵輪退款", "延誤賠償",
            // Round55 sweep：旅行團住宿訂房郵輪景點
            // 自由行回贈問法以前俾旅行開支主題搶走。
            "旅行團回贈", "住宿回贈", "住宿退回",
            "訂房回贈", "訂房退回", "民宿回贈",
            "郵輪回贈", "郵輪退回", "景點回贈",
            "景點門票回贈", "導遊費回贈",
            "自由行回贈", "機加酒回贈",
            "航班回贈", "租車回贈",
            "flight refund", "hotel refund",
            "travel refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksTravelIncome {
            return TopicQuestion(labelZh: "旅行退款",
                                 labelEn: "travel refunds",
                                 direction: .income,
                                 chineseKeywords: ["機票退款",
                                                   "機票退回",
                                                   "機票回贈",
                                                   "航班退款",
                                                   "酒店退款",
                                                   "酒店退回",
                                                   "酒店回贈",
                                                   "旅行團退款",
                                                   "旅行團退回",
                                                   "旅行退款",
                                                   "旅遊退款",
                                                   "住宿退款",
                                                   "訂房退款",
                                                   "郵輪退款",
                                                   "延誤賠償",
                                                   "旅行團回贈",
                                                   "住宿回贈",
                                                   "住宿退回",
                                                   "訂房回贈",
                                                   "訂房退回",
                                                   "民宿回贈",
                                                   "郵輪回贈",
                                                   "郵輪退回",
                                                   "景點回贈",
                                                   "景點門票回贈",
                                                   "導遊費回贈",
                                                   "自由行回贈",
                                                   "機加酒回贈",
                                                   "航班回贈",
                                                   "租車回贈"],
                                 englishKeywords: ["flight refund",
                                                   "hotel refund",
                                                   "travel refund"])
        }
        let asksTravelAllowance = [
            "旅遊津貼", "旅行津貼", "出差津貼",
            "差旅津貼", "旅費津貼", "旅遊補貼",
            "旅行補貼", "出差補貼",
            "travel allowance"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksTravelAllowance {
            return TopicQuestion(labelZh: "旅遊津貼",
                                 labelEn: "travel allowances",
                                 direction: .income,
                                 chineseKeywords: ["旅遊津貼",
                                                   "旅行津貼",
                                                   "出差津貼",
                                                   "差旅津貼",
                                                   "旅費津貼",
                                                   "旅遊補貼",
                                                   "旅行補貼",
                                                   "出差補貼"],
                                 englishKeywords: ["travel allowance"])
        }
        let asksTravelExpense = ([
            "旅行", "旅遊", "旅費", "機票",
            "酒店費", "酒店住宿", "酒店", "住宿費",
            "旅行團", "自由行", "民宿",
            "景點門票", "景點", "郵輪", "導遊費",
            "國泰航空", "香港快運", "klook",
            "kkday", "agoda", "airbnb",
            "expedia", "trip.com",
            "travel expense", "flight ticket",
            "hotel fee", "tour fee"
        ].contains { query.contains($0) }
            || containsEnglish(query, "travel")
            || containsEnglish(query, "flight")
            || containsEnglish(query, "hotel"))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "旅遊津貼", "旅行津貼", "出差津貼",
                "差旅津貼", "導遊收入", "導遊工資",
                "領隊工資", "旅行社工資",
                // Round55 sweep：旅行旅遊酒店旅行社
                // 工資佣金獎金問法唔俾旅行開支主題搶
                // 走。
                "旅行工資", "旅行佣金", "旅行獎金",
                "旅遊工資", "旅遊佣金", "旅遊獎金",
                "酒店工資", "酒店佣金", "酒店獎金",
                "旅行社佣金", "旅行社獎金",
                "旅行社收入", "旅遊公司佣金",
                "國泰工資", "klook工資",
                "klook佣金", "導遊佣金",
                "導遊獎金", "領隊佣金",
                "領隊獎金",
                "旅遊保險", "學校旅行", "遊學",
                "交流團", "蜜月", "婚宴", "婚禮",
                "外傭", "家傭", "寵物酒店",
                "簽證", "護照", "移民", "漫遊",
                "訂閱", "社交", "課程", "培訓"
            ].contains { query.contains($0) }
        if asksTravelExpense {
            let narrowKeywords: [String]?
            if query.contains("機票")
                || query.contains("航班")
                || query.contains("國泰")
                || query.contains("香港快運")
                || query.contains("flight") {
                narrowKeywords = ["機票", "航班費",
                                  "航空公司", "國泰航空",
                                  "國泰", "香港快運",
                                  "hk express", "行李費",
                                  "選座費", "機場稅"]
            } else if query.contains("酒店")
                || query.contains("住宿")
                || query.contains("民宿")
                || query.contains("訂房")
                || query.contains("hotel")
                || query.contains("airbnb")
                || query.contains("agoda") {
                narrowKeywords = ["酒店費", "酒店住宿",
                                  "酒店", "住宿費",
                                  "住宿", "訂房",
                                  "民宿", "airbnb",
                                  "agoda", "booking.com"]
            } else if query.contains("旅行團")
                || query.contains("自由行")
                || query.contains("機加酒") {
                narrowKeywords = ["旅行團費", "旅行團",
                                  "自由行", "機加酒",
                                  "旅遊套票", "旅行社"]
            } else if query.contains("景點")
                || query.contains("郵輪")
                || query.contains("klook")
                || query.contains("kkday") {
                narrowKeywords = ["景點門票", "旅遊景點",
                                  "郵輪費", "郵輪",
                                  "klook", "kkday",
                                  "主題樂園門票"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "旅行開支",
                                 labelEn: "travel expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "旅行", "旅遊", "旅費",
                                     "機票", "酒店", "住宿",
                                     "民宿", "旅行團",
                                     "自由行", "景點",
                                     "郵輪", "導遊費",
                                     "國泰", "香港快運",
                                     "klook", "kkday",
                                     "agoda", "airbnb",
                                     "expedia", "trip.com",
                                     "旅行社", "航空公司"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["travel",
                                                   "flight",
                                                   "hotel",
                                                   "airbnb",
                                                   "agoda",
                                                   "klook",
                                                   "expedia"])
        }
        // Round55：訂閱主題——訂閱開支／Netflix／
        // Spotify／iCloud／串流／軟件訂閱問法以前
        // 認唔到主題（分類名係「訂閱」，但品牌問法
        // 跌入今個月總支出、今年訂閱開支俾定期規則
        // 分支答每月等值答非所問）；訂閱退款、訂閱
        // 津貼同開支分開計，訂閱津貼平台工資唔計入
        // 開支。排喺旅行之後、強積金稅務之前：「訂
        // 閱交稅幾多」照答稅（守衛）；健身會籍（健
        // 身主題排先）、寬頻電話（水電主題排先）、
        // 超市會員（買餸主題排先）、月捐認購廣告收
        // 益唔俾呢度搶走。明講種類（Netflix／影視
        // ／音樂／雲端軟件／遊戲）嗰陣只計嗰種，唔
        // 俾全部訂閱總額答非所問。主題按商戶／備註
        // 關鍵字配對。「訂閱每月幾多／訂閱總數」照
        // 舊俾定期規則分支答（isSubscriptionQuestion
        // 守衛），唔入呢度。
        let asksSubscriptionIncome = [
            "訂閱退款", "訂閱退回", "訂閱回贈",
            "訂閱費退款", "自動續訂退款", "續訂退款",
            "取消訂閱退款", "串流訂閱退款",
            "netflix退款", "netflix回贈",
            "spotify退款", "icloud退款",
            "subscription refund"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksSubscriptionIncome {
            return TopicQuestion(labelZh: "訂閱退款",
                                 labelEn: "subscription refunds",
                                 direction: .income,
                                 chineseKeywords: ["訂閱退款",
                                                   "訂閱退回",
                                                   "訂閱回贈",
                                                   "訂閱費退款",
                                                   "自動續訂退款",
                                                   "續訂退款",
                                                   "取消訂閱退款",
                                                   "串流訂閱退款",
                                                   "netflix退款",
                                                   "netflix回贈",
                                                   "spotify退款",
                                                   "icloud退款"],
                                 englishKeywords: ["subscription refund"])
        }
        let asksSubscriptionAllowance = [
            "訂閱津貼", "訂閱補貼", "串流津貼",
            "subscription allowance"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksSubscriptionAllowance {
            return TopicQuestion(labelZh: "訂閱津貼",
                                 labelEn: "subscription allowances",
                                 direction: .income,
                                 chineseKeywords: ["訂閱津貼",
                                                   "訂閱補貼",
                                                   "串流津貼"],
                                 englishKeywords: ["subscription allowance"])
        }
        let asksSubscriptionExpense = ([
            "訂閱開支", "訂閱支出", "訂閱費",
            "自動續訂", "續訂費", "會員月費",
            "會員年費", "串流訂閱", "影視訂閱",
            "音樂訂閱", "軟件訂閱", "雲端訂閱",
            "遊戲訂閱", "報紙訂閱", "雜誌訂閱",
            "netflix", "spotify", "disney+",
            "icloud", "youtube premium",
            "apple music", "now tv", "mytvsuper",
            "hbo max", "prime video", "kkbox",
            "joox", "google one", "microsoft 365",
            "chatgpt", "notion", "canva",
            "dropbox", "adobe", "patreon",
            "ps plus", "game pass",
            "subscription expense",
            "streaming subscription"
        ].contains { query.contains($0) }
            || (query.contains("訂閱")
                && (query.contains("今年")
                    || query.contains("去年")
                    || query.contains("使咗")
                    || query.contains("用咗"))))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "訂閱津貼", "訂閱補貼", "訂閱收入",
                "訂閱工資", "訂閱佣金", "netflix工資",
                "netflix收入", "廣告收益", "健身",
                "寬頻", "電話費", "超市會員",
                "月捐", "認購", "股票", "基金",
                "學校", "外傭", "寵物", "課程",
                "訂閱每月", "訂閱總數", "幾多個訂閱"
            ].contains { query.contains($0) }
        if asksSubscriptionExpense {
            let narrowKeywords: [String]?
            if query.contains("netflix") {
                narrowKeywords = ["netflix"]
            } else if query.contains("spotify")
                || query.contains("apple music")
                || query.contains("kkbox")
                || query.contains("joox")
                || query.contains("音樂訂閱") {
                narrowKeywords = ["spotify",
                                  "apple music",
                                  "kkbox", "joox",
                                  "音樂訂閱", "音樂串流",
                                  "youtube music"]
            } else if query.contains("icloud")
                || query.contains("google one")
                || query.contains("dropbox")
                || query.contains("雲端") {
                narrowKeywords = ["icloud",
                                  "google one",
                                  "dropbox", "onedrive",
                                  "雲端訂閱", "雲端儲存"]
            } else if query.contains("影視")
                || query.contains("串流")
                || query.contains("disney")
                || query.contains("now tv")
                || query.contains("mytvsuper")
                || query.contains("hbo")
                || query.contains("prime video")
                || query.contains("youtube premium") {
                narrowKeywords = ["netflix", "disney+",
                                  "now tv", "mytvsuper",
                                  "hbo max",
                                  "prime video",
                                  "youtube premium",
                                  "影視訂閱", "串流訂閱",
                                  "電視訂閱", "有線電視"]
            } else if query.contains("軟件")
                || query.contains("chatgpt")
                || query.contains("notion")
                || query.contains("canva")
                || query.contains("microsoft")
                || query.contains("adobe") {
                narrowKeywords = ["軟件訂閱", "軟件月費",
                                  "chatgpt", "notion",
                                  "canva", "figma",
                                  "microsoft 365",
                                  "adobe", "openai"]
            } else if query.contains("遊戲")
                || query.contains("ps plus")
                || query.contains("game pass") {
                narrowKeywords = ["遊戲訂閱", "遊戲會員",
                                  "ps plus",
                                  "playstation plus",
                                  "game pass",
                                  "switch online"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "訂閱開支",
                                 labelEn: "subscription expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "訂閱", "自動續訂",
                                     "續訂費", "會員月費",
                                     "會員年費", "netflix",
                                     "spotify", "disney+",
                                     "icloud",
                                     "youtube premium",
                                     "apple music",
                                     "now tv", "mytvsuper",
                                     "串流", "軟件訂閱",
                                     "雲端", "chatgpt",
                                     "notion", "canva",
                                     "microsoft 365",
                                     "google one",
                                     "patreon", "ps plus",
                                     "game pass",
                                     "報紙訂閱", "雜誌訂閱"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["subscription",
                                                   "netflix",
                                                   "spotify",
                                                   "icloud",
                                                   "streaming"])
        }
        // Round56：租金主題——租金開支／交租／公屋
        // 租金／劏房租金問法以前認唔到主題（分類名係
        // 「家居水電」，租金問法跌入今個月總支出答非
        // 所問）；租金退款收租、租金津貼同開支分開
        // 計，租金津貼唔計入開支。排喺訂閱之後、強積
        // 金差餉稅務之前：「租金交稅幾多」照答稅（守
        // 衛）；供樓按揭（業主主題）、按金迷你倉（搬
        // 屋主題）、車位租車（交通）、學生宿舍（教
        // 育）、場地租用（健身）、商舖租金（雜費）唔
        // 俾呢度搶走。明講種類（公屋／劏房／合租）嗰
        // 陣只計嗰種，唔俾全部租金總額答非所問。主題
        // 按商戶／備註關鍵字配對。
        let asksRentIncome = [
            "租金退款", "租金退回", "租金回贈",
            "房租退款", "收租", "租金收入",
            "租客租金", "出租收入", "物業出租收入",
            "rent refund", "rental income"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksRentIncome {
            return TopicQuestion(labelZh: "租金退款／收租",
                                 labelEn: "rent refunds / rental income",
                                 direction: .income,
                                 chineseKeywords: ["租金退款",
                                                   "租金退回",
                                                   "租金回贈",
                                                   "房租退款",
                                                   "收租",
                                                   "租金收入",
                                                   "租客租金",
                                                   "出租收入",
                                                   "物業出租收入"],
                                 englishKeywords: ["rent refund",
                                                   "rental income"])
        }
        let asksRentAllowance = [
            "租金津貼", "租金補貼", "租屋津貼",
            "房屋津貼", "住屋津貼", "租金援助",
            "rent allowance", "housing allowance"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksRentAllowance {
            return TopicQuestion(labelZh: "租金津貼",
                                 labelEn: "rent allowances",
                                 direction: .income,
                                 chineseKeywords: ["租金津貼",
                                                   "租金補貼",
                                                   "租屋津貼",
                                                   "房屋津貼",
                                                   "住屋津貼",
                                                   "租金援助"],
                                 englishKeywords: ["rent allowance",
                                                   "housing allowance"])
        }
        let asksRentExpense = ([
            "租金開支", "租金支出", "租金費用",
            "交租", "房租", "月租", "租屋",
            "租樓", "住宅租金", "公屋租金",
            "劏房租金", "套房租金", "唐樓租金",
            "村屋租金", "合租租金", "分租租金",
            "每月租金", "預繳租金", "續租費",
            "rent expense", "monthly rent",
            "house rent"
        ].contains { query.contains($0) }
            || (query.contains("租金")
                && (query.contains("今年")
                    || query.contains("去年")
                    || query.contains("今個月")
                    || query.contains("使咗")
                    || query.contains("用咗"))))
            && !query.contains("交稅") && !query.contains("稅款")
            && ![
                "租金津貼", "租金補貼", "租金收入",
                "租金退款", "收租", "供樓", "按揭",
                "按金", "迷你倉", "倉租", "車位",
                "租車", "學生宿舍", "宿舍", "場地租用",
                "商舖租金", "寫字樓租金", "辦公室租金",
                "酒店租金", "餐廳租金", "檔租",
                "工作室租金", "訂閱", "差餉", "地租",
                "管理費", "地產佣金", "股票",
                "基金", "認購", "保險", "捐款"
            ].contains { query.contains($0) }
        if asksRentExpense {
            let narrowKeywords: [String]?
            if query.contains("公屋")
                || query.contains("房委會")
                || query.contains("房協") {
                narrowKeywords = ["公屋租金",
                                  "公屋月租",
                                  "房委會租金",
                                  "房協租金",
                                  "簡約公屋租金"]
            } else if query.contains("劏房")
                || query.contains("套房")
                || query.contains("板間房")
                || query.contains("床位") {
                narrowKeywords = ["劏房租金",
                                  "劏房租",
                                  "套房租金",
                                  "板間房租金",
                                  "床位租金"]
            } else if query.contains("合租")
                || query.contains("分租")
                || query.contains("夾租") {
                narrowKeywords = ["合租租金",
                                  "分租租金",
                                  "夾租租金"]
            } else {
                narrowKeywords = nil
            }
            return TopicQuestion(labelZh: "租金開支",
                                 labelEn: "rent expenses",
                                 direction: .expense,
                                 chineseKeywords: narrowKeywords ?? [
                                     "租金", "交租",
                                     "房租", "月租",
                                     "租屋", "租樓",
                                     "住宅租金",
                                     "公屋租金",
                                     "劏房租金",
                                     "套房租金",
                                     "唐樓租金",
                                     "村屋租金",
                                     "合租租金",
                                     "分租租金",
                                     "每月租金",
                                     "預繳租金",
                                     "續租費",
                                     "房委會租金"],
                                 narrowOnly: narrowKeywords != nil,
                                 englishKeywords: ["rent expense",
                                                   "monthly rent",
                                                   "house rent"])
        }
        // Round57：薪金窄主題——花紅雙糧／加班費／
        // 佣金問法以前認唔到主題（分類名係「薪金」，
        // 花紅問法跌入薪金分類總額包埋月薪答非所
        // 問）；同月薪分開計。排喺租金之後、強積金差
        // 餉稅務之前：「花紅交稅幾多」照答稅（守
        // 衛）；講師酒店保險佣金（各主題窄問法排喺前
        // 面）、地產證券佣金（家居投資）、姐姐花紅
        // （外傭主題）唔俾呢度搶走。主題按商戶／備註
        // 關鍵字配對。
        // Round61：開工／花紅利是窄主題——僱主俾嘅
        // 利是係薪金收入，同派利是社交支出、收利是
        // 社交收入分開計（社交主題已排除呢啲字眼）。
        let asksEmployerLaiSee = [
            "開工利是", "花紅利是", "利是花紅",
            "收工利是", "公司利是", "老闆利是",
            "僱主利是", "開工紅包", "花紅紅包"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("外傭") && !query.contains("姐姐")
        if asksEmployerLaiSee {
            // 明講邊種僱主利是只計嗰種，唔包埋其他。
            let employerKeywords = [
                "開工利是", "花紅利是", "利是花紅",
                "收工利是", "公司利是", "老闆利是",
                "僱主利是", "開工紅包", "花紅紅包"
            ].filter { query.contains($0) }
            return TopicQuestion(labelZh: "開工利是",
                                 labelEn: "employer lai see",
                                 direction: .income,
                                 chineseKeywords: employerKeywords,
                                 englishKeywords: ["employer lai see"])
        }
        let asksBonus = [
            "花紅", "雙糧", "三糧", "獎金",
            "勤工獎", "全勤獎", "bonus",
            "double pay"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
            && !query.contains("姐姐") && !query.contains("外傭")
            // Round60 sweep：welcome bonus／account
            // opening bonus 係銀行開戶獎賞歸其他，唔
            // 俾 bonus 花紅主題搶走（銀行主題認返）。
            && !query.contains("welcome bonus")
            && !query.contains("account opening bonus")
        if asksBonus {
            return TopicQuestion(labelZh: "花紅／獎金",
                                 labelEn: "bonuses",
                                 direction: .income,
                                 chineseKeywords: ["花紅",
                                                   "雙糧",
                                                   "三糧",
                                                   "獎金",
                                                   "勤工獎",
                                                   "全勤獎"],
                                 englishKeywords: ["bonus",
                                                   "double pay"],
                                 excludeKeywords: ["welcome bonus",
                                                   "account opening bonus"])
        }
        let asksOvertime = [
            "加班費", "ot費", "overtime"
        ].contains { query.contains($0) }
            && !query.contains("交稅") && !query.contains("稅款")
        if asksOvertime {
            return TopicQuestion(labelZh: "加班費",
                                 labelEn: "overtime pay",
                                 direction: .income,
                                 chineseKeywords: ["加班費",
                                                   "ot費"],
                                 englishKeywords: ["overtime"])
        }
        let asksCommission = query.contains("佣金")
            && !query.contains("交稅") && !query.contains("稅款")
            && !["地產佣金", "證券佣金", "股票佣金",
                 "保險佣金", "講師佣金", "酒店佣金",
                 "寄賣佣金", "平台抽佣"].contains {
                query.contains($0)
            }
        if asksCommission {
            return TopicQuestion(labelZh: "佣金",
                                 labelEn: "commission",
                                 direction: .income,
                                 chineseKeywords: ["佣金"],
                                 englishKeywords: ["commission"])
        }
        // Round58：信用卡窄主題——現金回贈／信用卡
        // 年費財務費用問法以前認唔到主題（分類名係
        // 「其他」，跌入其他分類總額包埋稅務強積金
        // 答非所問）；回贈收入同年費費用支出分開計。
        // 排喺薪金窄主題之後、強積金之前。主題按商
        // 戶／備註關鍵字配對。
        let asksCashback = [
            "現金回贈", "簽賬回贈", "簽帳回贈",
            "信用卡回贈", "cashback", "cash back"
        ].contains { query.contains($0) }
        if asksCashback {
            return TopicQuestion(labelZh: "現金回贈",
                                 labelEn: "cashback",
                                 direction: .income,
                                 chineseKeywords: ["現金回贈",
                                                   "簽賬回贈",
                                                   "簽帳回贈",
                                                   "信用卡回贈"],
                                 englishKeywords: ["cashback",
                                                   "cash back"])
        }
        let asksCardFee = [
            "信用卡年費", "財務費用", "遲繳費",
            "循環利息", "信用卡利息", "annual fee"
        ].contains { query.contains($0) }
        if asksCardFee {
            return TopicQuestion(labelZh: "信用卡年費／財務費用",
                                 labelEn: "credit card fees",
                                 direction: .expense,
                                 chineseKeywords: ["信用卡年費",
                                                   "財務費用",
                                                   "遲繳費",
                                                   "循環利息",
                                                   "信用卡利息"],
                                 englishKeywords: ["annual fee"])
        }
        // Round59：銀行窄主題——銀行收費／利息收入
        // 問法以前認唔到主題（分類名係「其他」，跌入
        // 其他分類總額包埋稅務強積金答非所問）；收費
        // 支出同利息回贈收入分開計。排喺信用卡窄主
        // 題之後、強積金之前。
        // Round60 sweep：問法同商戶配對要跟返
        // parser 收費表，唔好銀行手續費／轉賬手續
        // 費／外幣兌換差價問唔到或者漏計。
        let asksBankFee = [
            "銀行收費", "銀行手續費", "戶口月費",
            "帳戶月費", "低結餘費", "跨行提款費",
            "提款手續費", "電匯手續費", "匯款手續費",
            "支票簿費", "退票費", "轉賬手續費",
            "轉帳手續費", "轉數快手續費", "外幣兌換差價",
            "bank fee", "bank charge", "service charge"
        ].contains { query.contains($0) }
        if asksBankFee {
            return TopicQuestion(labelZh: "銀行收費",
                                 labelEn: "bank fees",
                                 direction: .expense,
                                 chineseKeywords: ["銀行收費",
                                                   "銀行手續費",
                                                   "戶口月費",
                                                   "帳戶月費",
                                                   "賬戶月費",
                                                   "戶口管理費",
                                                   "低結餘費",
                                                   "低結餘收費",
                                                   "結餘不足費",
                                                   "跨行提款費",
                                                   "提款手續費",
                                                   "電匯手續費",
                                                   "電匯費",
                                                   "匯款手續費",
                                                   "支票簿費",
                                                   "支票簿收費",
                                                   "支票手續費",
                                                   "退票費",
                                                   "退票手續費",
                                                   "轉賬手續費",
                                                   "轉帳手續費",
                                                   "轉數快手續費",
                                                   "增值手續費",
                                                   "提現手續費",
                                                   "外幣兌換差價",
                                                   "兌換差價"],
                                 englishKeywords: ["bank fee",
                                                   "bank charge",
                                                   "service charge"])
        }
        // Round60 sweep：定期存款利息／迎新獎賞／
        // 出糧戶口獎賞／welcome bonus 同樣係銀行
        // 利息回贈收入，問法同配對一齊補返（定期存
        // 款利息唔含「定期利息」子串，以前漏計）。
        // CI355：明講 welcome bonus／迎新獎賞只計嗰
        // 種，唔俾利息回贈總額答非所問。
        let asksWelcomeBonus = query.contains("welcome bonus")
            || query.contains("迎新獎賞")
            || query.contains("迎新回贈")
        if asksWelcomeBonus {
            // CI356：welcome bonus 問法只計 welcome bonus
            // 商戶，唔包迎新獎賞嗰筆（反之亦然）。
            let welcomeKeywords = query.contains("welcome bonus")
                && !query.contains("迎新")
                ? ["welcome bonus"]
                : ["迎新獎賞", "迎新回贈"]
            return TopicQuestion(labelZh: "迎新獎賞",
                                 labelEn: "welcome bonus",
                                 direction: .income,
                                 chineseKeywords: welcomeKeywords,
                                 narrowOnly: true,
                                 englishKeywords: ["welcome bonus"])
        }
        let asksBankInterest = [
            "利息收入", "活期利息", "定期利息",
            "定期存款利息", "存款利息", "儲蓄利息",
            "到期利息", "銀行回贈", "開戶獎賞",
            "開戶回贈", "迎新獎賞", "迎新回贈",
            "戶口回贈", "存款回贈", "出糧戶口獎賞",
            "手續費回贈", "戶口月費回贈",
            "interest income", "welcome bonus",
            "account opening bonus"
        ].contains { query.contains($0) }
        if asksBankInterest {
            return TopicQuestion(labelZh: "利息收入／銀行回贈",
                                 labelEn: "interest / bank rewards",
                                 direction: .income,
                                 chineseKeywords: ["利息收入",
                                                   "活期利息",
                                                   "定期利息",
                                                   "定期存款利息",
                                                   "存款利息",
                                                   "儲蓄利息",
                                                   "到期利息",
                                                   "銀行回贈",
                                                   "開戶獎賞",
                                                   "開戶回贈",
                                                   "迎新獎賞",
                                                   "迎新回贈",
                                                   "戶口回贈",
                                                   "存款回贈",
                                                   "出糧戶口獎賞",
                                                   "手續費回贈",
                                                   "戶口月費回贈"],
                                 englishKeywords: ["interest income",
                                                   "welcome bonus",
                                                   "account opening bonus"])
        }
        // Round60：電子錢包窄主題——錢包增值（轉賬）
        // 同消費券錢包回贈（收入）問法以前認唔到主題
        // （分類名係「其他」，跌入其他分類總額答非所
        // 問）；增值唔計支出、消費券唔計薪金，分開計。
        // 排喺銀行窄主題之後、強積金之前。
        // Round61 sweep：自動增值／微信支付充值／支
        // 付寶增值問法以前認唔到主題。
        let asksEWalletTopUp = [
            "電子錢包增值", "錢包增值", "八達通增值",
            "八達通自動增值", "自動增值",
            "alipayhk增值", "payme增值", "錢包充值",
            "電子錢包充值", "微信支付充值", "微信支付增值",
            "支付寶增值", "wechat pay增值",
            "e-wallet top-up", "wallet top-up"
        ].contains { query.contains($0) }
        if asksEWalletTopUp {
            return TopicQuestion(labelZh: "電子錢包增值",
                                 labelEn: "e-wallet top-ups",
                                 direction: .transfer,
                                 chineseKeywords: ["電子錢包增值",
                                                   "錢包增值",
                                                   "八達通增值",
                                                   "自動增值",
                                                   "alipayhk增值",
                                                   "payme增值",
                                                   "wechat pay增值",
                                                   "微信支付增值",
                                                   "微信支付充值",
                                                   "支付寶增值",
                                                   "電子錢包充值",
                                                   "錢包充值"],
                                 englishKeywords: ["e-wallet top-up",
                                                   "wallet top-up"])
        }
        let asksVoucher = [
            "消費券", "錢包回贈", "電子錢包回贈",
            "回贈入錢包", "增值回贈", "充值回贈",
            "consumption voucher"
        ].contains { query.contains($0) }
        if asksVoucher {
            return TopicQuestion(labelZh: "消費券／錢包回贈",
                                 labelEn: "consumption vouchers / wallet cashback",
                                 direction: .income,
                                 chineseKeywords: ["消費券",
                                                   "錢包回贈",
                                                   "電子錢包回贈",
                                                   "回贈入錢包",
                                                   "增值回贈",
                                                   "充值回贈",
                                                   "積分入錢包"],
                                 englishKeywords: ["consumption voucher"])
        }
        if query.contains("強積金") || query.contains("積金易")
            || containsEnglish(query, "mpf") {
            return TopicQuestion(labelZh: "強積金供款", labelEn: "MPF contributions",
                                 direction: .expense,
                                 chineseKeywords: ["強積金", "積金易"],
                                 englishKeywords: ["mpf"])
        }
        if query.contains("差餉") || query.contains("地租")
            || containsEnglish(query, "rates") {
            return TopicQuestion(labelZh: "差餉／地租", labelEn: "rates / government rent",
                                 direction: .expense,
                                 chineseKeywords: ["差餉", "地租"],
                                 englishKeywords: ["rates"])
        }
        if query.contains("稅") || containsEnglish(query, "tax") {
            // 英文 tax 要成個字對上，唔好俾 taxi 商戶／備註污染稅務總額。
            return TopicQuestion(labelZh: "交稅", labelEn: "tax paid",
                                 direction: .expense,
                                 chineseKeywords: ["稅"],
                                 englishKeywords: ["tax", "ird"])
        }
        // Round21：自由工作／gig 主題——收入同營運開支分開計，
        // 唔好俾薪金分類總額（包正職）或者雜費總額（包寵物等）
        // 答非所問。排喺稅務之後：「自由工作交稅幾多」照答稅。
        // 主題按商戶／備註關鍵字配對，待確認／垃圾桶由分支篩走。
        // v44：英文 "business expenses" 單獨出現唔入呢個主題——
        // Round5 字界陷阱規格係 business≠bus，泛問今個月支出
        // 要答全月總額，唔可以俾主題分支搶走答生意開支 HKD 0。
        // 英文要明講 freelance／gig 先算營運開支主題；中文
        // 「生意開支」等明確講法照舊入主題（Round21 測試）。
        // Round32：副業主題——副業收入（轉賣／代購團購／
        // 市集／廣告收益／補習收入）同副業開支（入貨／檔租）
        // 分開計，唔好俾薪金分類總額（包正職）或者雜費總額
        // （包寵物等）答非所問。排喺稅務之後：「副業交稅
        // 幾多」照答稅；排喺自由工作主題之前，副業問法唔俾
        // 兼職主題搶走。
        let asksSideHustleExpense = query.contains("副業開支")
            || query.contains("副業支出") || query.contains("副業成本")
            || query.contains("入貨成本") || query.contains("檔租")
            || query.contains("side hustle expense")
        if asksSideHustleExpense {
            return TopicQuestion(labelZh: "副業開支",
                                 labelEn: "side hustle expenses",
                                 direction: .expense,
                                 chineseKeywords: ["副業開支",
                                                   "副業支出",
                                                   "副業成本",
                                                   "入貨", "檔租",
                                                   "攤位費", "寄賣佣金",
                                                   "平台手續費",
                                                   "順豐寄貨",
                                                   "手作材料"],
                                 englishKeywords: ["side hustle expense"])
        }
        let asksSideHustleIncome = query.contains("副業")
            || query.contains("轉賣收入") || query.contains("代購收入")
            || query.contains("團購收入") || query.contains("市集收入")
            || query.contains("廣告收益") || query.contains("補習收入")
            || query.contains("side hustle")
        if asksSideHustleIncome {
            return TopicQuestion(labelZh: "副業收入",
                                 labelEn: "side hustle income",
                                 direction: .income,
                                 chineseKeywords: ["副業收入",
                                                   "二手轉賣收入",
                                                   "轉賣收入",
                                                   "轉售收入",
                                                   "賣出收入",
                                                   "代購收入",
                                                   "團購收入",
                                                   "市集收入",
                                                   "擺檔收入",
                                                   "手作收入",
                                                   "寄賣收入",
                                                   "廣告收益",
                                                   "頻道收益",
                                                   "直播打賞",
                                                   "補習收入",
                                                   "教琴收入",
                                                   "寵物托管收入",
                                                   "放狗收入",
                                                   "出租相機收入"],
                                 englishKeywords: ["side hustle income",
                                                   "resale income",
                                                   "ad revenue"])
        }
        // Round35：護老主題——護老開支（院舍月費／社區
        // 照顧券／暫託／陪診／平安鐘）同院舍按金退回
        // 分開計，唔好俾醫療分類總額（包自己睇醫生／
        // 藥費）答非所問。排喺稅務之後：「護老交稅幾多」
        // 照答稅；院舍按金退回查詢排先，唔俾護老開支
        // 主題搶走；排喺搬屋主題之前，明講院舍嘅按金
        // 退回唔俾搬屋按金退回主題（查「按金退回」）搶走。
        let asksElderlyCareRefund = query.contains("院舍按金退回")
            || query.contains("院舍費退款") || query.contains("院舍退款")
            || query.contains("暫託費退款")
            // Round36 compile sweep 修 Round35：院舍按金
            // 退款／退回院舍按金問法以前入唔到退款主題，
            // 跌去搬屋按金退回／總支出答非所問。
            || query.contains("院舍按金退款")
            || query.contains("退回院舍按金")
            || query.contains("care home refund")
        if asksElderlyCareRefund {
            return TopicQuestion(labelZh: "院舍按金退回",
                                 labelEn: "care home deposit refunds",
                                 direction: .income,
                                 chineseKeywords: ["院舍按金退回",
                                                   "退回院舍按金",
                                                   "院舍按金退款",
                                                   "院舍費退款",
                                                   "院舍退款",
                                                   "暫託費退款"],
                                 englishKeywords: ["care home deposit refund",
                                                   "residential care refund"])
        }
        let asksElderlyCareExpense = query.contains("護老開支")
            || query.contains("護老支出") || query.contains("護老費")
            || query.contains("長者照顧開支")
            || query.contains("院舍開支") || query.contains("院舍月費")
            || query.contains("社區照顧") || query.contains("暫託費")
            // Round36 compile sweep 修 Round35：長者照顧
            // 費／院舍費／長者暫託問法以前入唔到護老主題。
            || query.contains("長者照顧費") || query.contains("院舍費")
            || query.contains("長者暫託")
            || query.contains("elderly care expense")
            || query.contains("elderly care cost")
            || query.contains("care home fee")
        if asksElderlyCareExpense {
            return TopicQuestion(labelZh: "護老開支",
                                 labelEn: "elderly care expenses",
                                 direction: .expense,
                                 chineseKeywords: ["院舍", "護老",
                                                   "長者照顧",
                                                   "社區照顧",
                                                   "暫託", "喘息服務",
                                                   "護養院", "認知障礙",
                                                   "腦退化", "陪診",
                                                   "平安鐘", "安老院",
                                                   "護老院", "長者中心",
                                                   "長期護理",
                                                   // Round36 sweep：
                                                   // 輔具／護理床／
                                                   // 扶手安裝商戶
                                                   // 以前唔計入護老
                                                   // 主題總額。
                                                   "輔具", "護理床",
                                                   "氧氣機", "扶手安裝",
                                                   "日間照顧", "安老服務",
                                                   "居家安老"],
                                 englishKeywords: ["elderly care",
                                                   "residential care",
                                                   "care home",
                                                   "respite care",
                                                   "community care"])
        }
        // Round36：外傭主題——外傭開支（月薪／膳食津貼／
        // 中介費／保險／簽證費／機票）同中介費退款分開
        // 計，唔好俾家居水電分類總額（包電費／寬頻／陪月）
        // 答非所問。排喺稅務之後：「外傭交稅幾多」照答稅；
        // 退款查詢排先，唔俾外傭開支主題搶走；排喺移民
        // 主題之前，明講外傭嘅簽證費退款唔俾簽證費退款
        // 主題搶走。
        let asksDomesticHelperRefund = query.contains("外傭中介費退款")
            || query.contains("外傭機票退款")
            || query.contains("外傭保險退款")
            || query.contains("外傭簽證費退款")
            || query.contains("外傭費退款")
            // Round37 compile sweep 修 Round36：家傭／僱傭
            // 中心退款問法以前入唔到退款主題。
            || query.contains("家傭中介費退款")
            || query.contains("僱傭中心退款")
            || query.contains("家傭機票退款")
            || query.contains("家傭保險退款")
            || query.contains("家傭簽證費退款")
            || query.contains("家傭費退款")
            || query.contains("外傭中介費退回")
            || query.contains("domestic helper refund")
            || query.contains("helper agency refund")
        if asksDomesticHelperRefund {
            return TopicQuestion(labelZh: "外傭中介費退款",
                                 labelEn: "domestic helper refunds",
                                 direction: .income,
                                 chineseKeywords: ["外傭中介費退款",
                                                   "家傭中介費退款",
                                                   "僱傭中心退款",
                                                   "外傭機票退款",
                                                   "外傭保險退款",
                                                   "外傭簽證費退款",
                                                   "外傭費退款",
                                                   "外傭中介費退回",
                                                   "家傭中介費退回",
                                                   "外傭機票退回",
                                                   "外傭保險退回"],
                                 englishKeywords: ["domestic helper refund",
                                                   "helper agency refund"])
        }
        let asksDomesticHelperExpense = query.contains("外傭開支")
            || query.contains("外傭支出") || query.contains("外傭費")
            || query.contains("家傭開支")
            || query.contains("工人姐姐開支")
            || query.contains("外傭月薪") || query.contains("姐姐月薪")
            || query.contains("外傭幾多") || query.contains("家傭幾多")
            || query.contains("僱傭中心")
            // Round37 compile sweep 修 Round36：中介費／
            // 保險／機票／簽證費／膳食津貼／家傭月薪／
            // 菲傭印傭鐘點工問法以前入唔到外傭主題，
            // 簽證費仲俾移民主題搶走連自己簽證費一齊計。
            || query.contains("外傭中介費")
            || query.contains("外傭保險")
            || query.contains("外傭機票")
            || query.contains("外傭簽證費")
            || query.contains("外傭膳食津貼")
            || query.contains("外傭長期服務金")
            || query.contains("家傭月薪")
            || query.contains("家傭費")
            || query.contains("菲傭") || query.contains("印傭")
            || query.contains("工人姐姐")
            || query.contains("鐘點工")
            || query.contains("domestic helper expense")
            || query.contains("domestic helper cost")
            || query.contains("helper salary")
        if asksDomesticHelperExpense {
            return TopicQuestion(labelZh: "外傭開支",
                                 labelEn: "domestic helper expenses",
                                 direction: .expense,
                                 chineseKeywords: ["外傭", "家傭",
                                                   "工人姐姐", "菲傭",
                                                   "印傭", "泰傭", "緬傭",
                                                   "僱傭中心", "傭工",
                                                   "鐘點工", "鐘點清潔",
                                                   "姐姐月薪",
                                                   "姐姐人工", "姐姐機票",
                                                   "姐姐花紅"],
                                 englishKeywords: ["domestic helper",
                                                   "helper salary",
                                                   "maid agency"])
        }
        // Round37：學校主題——學校開支（雜費／債券／
        // 家教會／訂飯／校巴費）同學校債券退款、學生
        // 津貼分開計，唔好俾教育分類總額（包補習社／
        // 誠品書店）或者薪金總額答非所問。排喺稅務之
        // 後：「學校交稅幾多」照答稅；退款／津貼查詢
        // 排先，唔俾學校開支主題搶走。
        let asksSchoolRefund = query.contains("學校債券退款")
            || query.contains("學費退款")
            || query.contains("留位費退款")
            || query.contains("校巴費退款")
            || query.contains("午膳費退款")
            || query.contains("學校退款")
            // Round38 compile sweep 修 Round37：家教會費／
            // 訂飯費／提名權退款同退回寫法以前俾學校開支
            // 主題搶走（計支出唔計退款），學校按金退回俾
            // 搬屋按金退回主題搶走。
            || query.contains("家教會費退款")
            || query.contains("家教會費退回")
            || query.contains("訂飯費退款")
            || query.contains("訂飯費退回")
            || query.contains("提名權退款")
            || query.contains("提名權退回")
            || query.contains("學校按金退回")
            || query.contains("學校按金退款")
            || query.contains("學校雜費退款")
            || query.contains("學校雜費退回")
            || query.contains("學費退回")
            || query.contains("留位費退回")
            || query.contains("校巴費退回")
            || query.contains("午膳費退回")
            || query.contains("暑期班退款")
            || query.contains("暑期班退回")
            || query.contains("補習費退款")
            || query.contains("school refund")
            || query.contains("tuition refund")
        if asksSchoolRefund {
            return TopicQuestion(labelZh: "學校債券退款",
                                 labelEn: "school refunds",
                                 direction: .income,
                                 chineseKeywords: ["學校債券退款",
                                                   "提名權退款",
                                                   "學校按金退回",
                                                   "學費退款",
                                                   "學校雜費退款",
                                                   "留位費退款",
                                                   "校巴費退款",
                                                   "午膳費退款",
                                                   "訂飯費退款",
                                                   "學校退款",
                                                   "家教會費退款",
                                                   "家教會費退回",
                                                   "訂飯費退回",
                                                   "提名權退回",
                                                   "學校按金退款",
                                                   "學校雜費退回",
                                                   "學費退回",
                                                   "留位費退回",
                                                   "校巴費退回",
                                                   "午膳費退回",
                                                   "暑期班退款",
                                                   "暑期班退回",
                                                   "補習費退款"],
                                 englishKeywords: ["school refund",
                                                   "tuition refund",
                                                   "debenture refund"])
        }
        let asksSchoolAllowance = query.contains("學生津貼")
            || query.contains("上網費津貼")
            || query.contains("書簿津貼")
            || query.contains("車船津貼")
            || query.contains("學費津貼")
            || query.contains("持續進修基金")
            || query.contains("獎學金")
            // Round38 compile sweep 修 Round37：開學／學童
            // 津貼、學生資助、助學金問法以前入唔到津貼主題。
            || query.contains("開學津貼")
            || query.contains("學童津貼")
            || query.contains("學生資助")
            || query.contains("助學金")
            || query.contains("student allowance")
            || query.contains("scholarship")
        if asksSchoolAllowance {
            return TopicQuestion(labelZh: "學生津貼",
                                 labelEn: "student allowances",
                                 direction: .income,
                                 chineseKeywords: ["學生津貼",
                                                   "學童津貼",
                                                   "開學津貼",
                                                   "上網費津貼",
                                                   "書簿津貼",
                                                   "車船津貼",
                                                   "學費津貼",
                                                   "學生資助",
                                                   "獎學金",
                                                   "助學金",
                                                   "持續進修基金資助",
                                                   "持續進修基金發還"],
                                 englishKeywords: ["student allowance",
                                                   "student grant",
                                                   "scholarship"])
        }
        let asksSchoolExpense = query.contains("學校開支")
            || query.contains("學校支出")
            || query.contains("學校雜費")
            || query.contains("學校費")
            || query.contains("學費幾多")
            || query.contains("學校幾多")
            || query.contains("家教會費")
            || query.contains("學校債券")
            || query.contains("提名權")
            || query.contains("校巴費")
            || query.contains("訂飯費")
            // Round38 compile sweep 修 Round37：暑期班／
            // 校友會費／聯招／朗誦節／模擬試／學童牙科／
            // 堂費圖書費問法以前入唔到學校主題。
            || query.contains("暑期班")
            || query.contains("校友會費")
            || query.contains("聯招")
            || query.contains("朗誦節")
            || query.contains("模擬試")
            || query.contains("學童牙科")
            || query.contains("堂費")
            || query.contains("圖書費")
            || query.contains("特定用途費")
            || query.contains("校鞋")
            || query.contains("學生手冊")
            || query.contains("school expense")
            || query.contains("school cost")
            || query.contains("tuition fee")
        if asksSchoolExpense {
            return TopicQuestion(labelZh: "學校開支",
                                 labelEn: "school expenses",
                                 direction: .expense,
                                 chineseKeywords: ["學校開支",
                                                   "學校雜費",
                                                   "學校債券",
                                                   "提名權",
                                                   "家教會",
                                                   "家長教師會",
                                                   "校友會費",
                                                   "學費",
                                                   "留位費",
                                                   "小一註冊",
                                                   "中一註冊",
                                                   "學位申請",
                                                   "聯招",
                                                   "毅進",
                                                   "應用教育文憑",
                                                   "校服",
                                                   "教科書",
                                                   "書簿",
                                                   "校巴",
                                                   "午膳費",
                                                   "訂飯",
                                                   "校鞋",
                                                   "學生手冊",
                                                   "朗誦節",
                                                   "音樂節",
                                                   "校際比賽",
                                                   "陸運會",
                                                   "水運會",
                                                   "校隊",
                                                   "樂團",
                                                   "合唱團",
                                                   "模擬試",
                                                   "公開試",
                                                   "文憑試",
                                                   "劍橋英語",
                                                   "鋼琴考試",
                                                   "樂理考試",
                                                   "成績表副本",
                                                   "在學證明",
                                                   "學童牙科",
                                                   "學生健康服務",
                                                   "暑期班",
                                                   "升小一",
                                                   "幼小銜接",
                                                   "奧數班",
                                                   "寫作班",
                                                   "足球班",
                                                   "堂費",
                                                   "圖書費",
                                                   "特定用途費",
                                                   "學校冷氣費",
                                                   "學校活動費",
                                                   "學校繳費",
                                                   "校園繳費",
                                                   "直資學校",
                                                   "私立學校",
                                                   "國際學校",
                                                   "幼稚園",
                                                   "小學",
                                                   "中學"],
                                 englishKeywords: ["school expense",
                                                   "school fees",
                                                   "tuition",
                                                   "school debenture"])
        }
        // Round38：喪禮主題——喪禮開支（殯儀費／龕位／
        // 墓地／花圈帛金）同收到帛金／殯儀費退款、殮
        // 葬費津貼分開計，唔好俾社交分類總額（包利是／
        // 人情婚禮）或者薪金總額答非所問。排喺稅務之
        // 後：「喪禮交稅幾多」照答稅；收到帛金／津貼查
        // 詢排先，唔俾喪禮開支主題搶走。
        let asksFuneralIncome = query.contains("收到帛金")
            || query.contains("帛金收入")
            || query.contains("殯儀費退款")
            || query.contains("殯儀費退回")
            || query.contains("喪禮退款")
            || query.contains("喪禮費退款")
            || query.contains("龕位退款")
            || query.contains("墓地退款")
            // Round39 compile sweep：退回寫法／骨灰龕退
            // 款／收帛金／帛金退回問法以前跌去社交分類
            // 總額答非所問。
            || query.contains("喪禮費退回")
            || query.contains("龕位退回")
            || query.contains("墓地退回")
            || query.contains("骨灰龕退款")
            || query.contains("骨灰龕退回")
            || query.contains("收帛金")
            || query.contains("帛金退回")
            || query.contains("帛金退款")
            || query.contains("funeral refund")
            || query.contains("condolence money")
        if asksFuneralIncome {
            return TopicQuestion(labelZh: "收到帛金",
                                 labelEn: "condolence money received",
                                 direction: .income,
                                 chineseKeywords: ["收到帛金",
                                                   "帛金收入",
                                                   "殯儀費退款",
                                                   "殯儀費退回",
                                                   "喪禮費退款",
                                                   "喪禮費退回",
                                                   "喪禮退款",
                                                   "龕位退款",
                                                   "龕位退回",
                                                   "墓地退款",
                                                   "墓地退回",
                                                   "骨灰龕退款",
                                                   "骨灰龕退回",
                                                   "靈位退款",
                                                   "靈位退回",
                                                   "花圈退款",
                                                   "花圈退回",
                                                   "收帛金",
                                                   "帛金退回",
                                                   "帛金退款"],
                                 englishKeywords: ["funeral refund",
                                                   "condolence money"])
        }
        let asksFuneralAllowance = query.contains("殮葬費津貼")
            || query.contains("喪葬津貼")
            || query.contains("殮葬補助")
            || query.contains("恩恤金")
            || query.contains("撫恤金")
            // Round39 compile sweep：殮葬津貼（冇費字）
            // ／喪葬補助／綜援殮葬費問法以前跌去薪金總額。
            || query.contains("殮葬津貼")
            || query.contains("喪葬補助")
            || query.contains("殮葬費補助")
            || query.contains("綜援殮葬費")
            || query.contains("burial grant")
            || query.contains("funeral grant")
        if asksFuneralAllowance {
            return TopicQuestion(labelZh: "殮葬費津貼",
                                 labelEn: "burial grants",
                                 direction: .income,
                                 chineseKeywords: ["殮葬費津貼",
                                                   "喪葬津貼",
                                                   "殮葬津貼",
                                                   "殮葬補助",
                                                   "喪葬補助",
                                                   "殮葬費補助",
                                                   "綜援殮葬費",
                                                   "恩恤金",
                                                   "撫恤金"],
                                 englishKeywords: ["burial grant",
                                                   "funeral grant"])
        }
        let asksFuneralExpense = query.contains("喪禮開支")
            || query.contains("喪禮支出")
            || query.contains("喪事開支")
            || query.contains("白事開支")
            || query.contains("殯葬開支")
            || query.contains("殯儀開支")
            || query.contains("殯儀費")
            || query.contains("喪禮費")
            || query.contains("帛金幾多")
            || query.contains("龕位費")
            || query.contains("墓地費")
            || query.contains("花圈費")
            || query.contains("喪禮幾多")
            // Round39 compile sweep：花圈／龕位／墓地／
            // 打齋／喪宴／帛金開支／殯儀／白事裸問法以
            // 前跌去社交分類總額答非所問（退款／津貼查
            // 詢排先，唔俾呢度搶走）。
            || query.contains("花圈幾多")
            || query.contains("龕位幾多")
            || query.contains("墓地幾多")
            || query.contains("打齋幾多")
            || query.contains("喪宴幾多")
            || query.contains("帛金開支")
            || query.contains("殯儀幾多")
            || query.contains("白事幾多")
            || query.contains("funeral expense")
            || query.contains("funeral cost")
            || query.contains("funeral")
        if asksFuneralExpense {
            return TopicQuestion(labelZh: "喪禮開支",
                                 labelEn: "funeral expenses",
                                 direction: .expense,
                                 chineseKeywords: ["喪禮",
                                                   "殯儀",
                                                   "殯葬",
                                                   "白事",
                                                   "帛事",
                                                   "帛金",
                                                   "龕位",
                                                   "骨灰",
                                                   "墓地",
                                                   "墓碑",
                                                   "靈位",
                                                   "花圈",
                                                   "香燭",
                                                   "紙紮",
                                                   "打齋",
                                                   "火葬",
                                                   "棺木",
                                                   "壽衣",
                                                   "纓紅宴",
                                                   "解穢酒",
                                                   "祭品",
                                                   "拜祭",
                                                   "掃墓",
                                                   "死亡登記",
                                                   // Round39：喪宴／
                                                   // 吉儀／守夜出殯
                                                   // 等商戶以前唔計
                                                   // 入喪禮主題總額。
                                                   "喪宴",
                                                   "吉儀",
                                                   "守夜",
                                                   "出殯",
                                                   "入殮",
                                                   "棺材",
                                                   "長生店",
                                                   "死亡證",
                                                   "花牌",
                                                   "法事",
                                                   "破地獄",
                                                   "超度",
                                                   "遺體",
                                                   "告別式",
                                                   "追思會"],
                                 englishKeywords: ["funeral expense",
                                                   "funeral",
                                                   "cremation",
                                                   "condolence"])
        }

        // Round39：法律主題——法律開支（律師費／訴訟費／
        // 法庭罰款／調解仲裁）同賠償金／和解金／律師費
        // 退款分開計，唔好俾其他分類總額（包稅務投資）
        // 答非所問。排喺稅務之後：「法律交稅幾多」照答
        // 稅；賠償金／退款查詢排先，唔俾法律開支主題搶
        // 走。
        let asksLegalIncome = query.contains("賠償金")
            || query.contains("和解金")
            || query.contains("訟費補償")
            || query.contains("律師費退款")
            || query.contains("律師費退回")
            || query.contains("保釋金退回")
            || query.contains("收到遺產")
            // Round40 compile sweep：退回／退款複合問法
            // 以前跌去法律開支主題答錯方向總額，保釋金退
            // 款／法援資助／遺產收入問法跌去其他分類總額。
            || query.contains("法庭費退回")
            || query.contains("訴訟費退回")
            || query.contains("調解費退回")
            || query.contains("仲裁費退回")
            || query.contains("法律費用退回")
            || query.contains("法律顧問費退款")
            || query.contains("法律顧問費退回")
            || query.contains("律師訂金退款")
            || query.contains("律師訂金退回")
            || query.contains("保釋金退款")
            || query.contains("法援資助")
            || query.contains("法律援助資助")
            || query.contains("遺產收入")
            || query.contains("收到遺贈")
            || query.contains("遺贈收入")
            || query.contains("compensation received")
            || query.contains("settlement received")
            || query.contains("legal fee refund")
        if asksLegalIncome {
            return TopicQuestion(labelZh: "賠償金",
                                 labelEn: "compensation received",
                                 direction: .income,
                                 chineseKeywords: ["賠償金",
                                                   "和解金",
                                                   "訟費補償",
                                                   "收回訟費",
                                                   "律師費退款",
                                                   "律師費退回",
                                                   "法律費用退款",
                                                   "法庭費退款",
                                                   "保釋金退回",
                                                   "保釋金退款",
                                                   "收到遺產",
                                                   "遺產收入",
                                                   "法援資助",
                                                   // Round40：
                                                   // 退回複合
                                                   // 商戶計入
                                                   // 賠償金主題。
                                                   "法庭費退回",
                                                   "訴訟費退回",
                                                   "調解費退回",
                                                   "仲裁費退回",
                                                   "法律費用退回",
                                                   "法律顧問費退款",
                                                   "法律顧問費退回",
                                                   "律師訂金退款",
                                                   "律師訂金退回",
                                                   "法律援助資助",
                                                   "收到遺贈",
                                                   "遺贈收入"],
                                 englishKeywords: ["compensation",
                                                   "settlement received",
                                                   "legal fee refund"])
        }
        let asksLegalExpense = query.contains("法律開支")
            || query.contains("法律支出")
            || query.contains("法律費用")
            || query.contains("律師費")
            || query.contains("訴訟費")
            || query.contains("法庭費")
            || query.contains("法庭罰款")
            || query.contains("調解費")
            || query.contains("仲裁費")
            || query.contains("法援分擔費")
            || query.contains("法律幾多")
            || query.contains("律師幾多")
            // Round40 compile sweep：法律諮詢顧問／出庭
            // 聆訊／遺囑平安紙／保釋金／律師訂金尾款等問
            // 法以前跌去其他分類總額答非所問（賠償金／退
            // 回查詢排先，唔俾呢度搶走）。
            || query.contains("法律諮詢")
            || query.contains("法律顧問費")
            || query.contains("出庭費")
            || query.contains("聆訊費")
            || query.contains("律師訂金")
            || query.contains("律師尾款")
            || query.contains("遺囑費")
            || query.contains("平安紙")
            || query.contains("保釋金")
            || query.contains("入稟費")
            || query.contains("小額錢債")
            || query.contains("勞資審裁")
            || query.contains("宣誓費")
            || query.contains("破產呈請")
            || query.contains("清盤呈請")
            || query.contains("合約審閱費")
            || query.contains("法援費")
            || query.contains("法律援助")
            || query.contains("律師會年費")
            || query.contains("調解員費")
            || query.contains("仲裁員費")
            || query.contains("傳票費")
            || query.contains("legal expense")
            || query.contains("legal cost")
            || query.contains("lawyer fee")
            || query.contains("court fee")
        if asksLegalExpense {
            return TopicQuestion(labelZh: "法律開支",
                                 labelEn: "legal expenses",
                                 direction: .expense,
                                 chineseKeywords: ["法律開支",
                                                   "法律費用",
                                                   "法律費",
                                                   "法律諮詢",
                                                   "法律顧問費",
                                                   "律師費",
                                                   "律師樓",
                                                   "律師訂金",
                                                   "律師尾款",
                                                   "訴訟費",
                                                   "訟費",
                                                   "法庭費",
                                                   "法庭罰款",
                                                   "入稟費",
                                                   "小額錢債",
                                                   "勞資審裁",
                                                   "調解費",
                                                   "仲裁費",
                                                   "法援分擔費",
                                                   "法律援助費",
                                                   "保釋金",
                                                   "遺囑費",
                                                   "平安紙",
                                                   "持久授權書",
                                                   "遺產承辦",
                                                   "破產呈請",
                                                   "宣誓費",
                                                   "支付賠償金",
                                                   "支付和解金",
                                                   // Round40：
                                                   // 出庭聆訊／
                                                   // 審裁處／調
                                                   // 解仲裁員等
                                                   // 商戶計入法
                                                   // 律主題。
                                                   "出庭費",
                                                   "聆訊費",
                                                   "律師會年費",
                                                   "律師會費",
                                                   "授權書費",
                                                   "遺產管理費",
                                                   "土地審裁處",
                                                   "家事法庭",
                                                   "法院費",
                                                   "傳票費",
                                                   "調解員費",
                                                   "仲裁員費",
                                                   "法援費",
                                                   "法律援助申請費",
                                                   "保釋擔保金",
                                                   "清盤呈請",
                                                   "合約審閱費",
                                                   "監誓費",
                                                   "聲明書費",
                                                   "法律顧問"],
                                 englishKeywords: ["legal expense",
                                                   "legal fee",
                                                   "lawyer fee",
                                                   "court fee",
                                                   "litigation"])
        }
        // Round33：搬屋主題——搬屋開支（搬運／迷你倉／租金
        // 按金／地產佣金／交吉清潔）同按金退回分開計，唔好
        // 俾家居水電分類總額（包電費／寬頻／家用）答非所問。
        // 排喺稅務之後：「搬屋交稅幾多」照答稅；按金退回
        // 查詢排先，唔俾搬屋開支主題搶走。
        let asksDepositRefund = query.contains("按金退回")
            || query.contains("退回按金") || query.contains("退租按金")
            || query.contains("押金退回") || query.contains("退回押金")
            || query.contains("deposit refund")
        if asksDepositRefund {
            return TopicQuestion(labelZh: "按金退回",
                                 labelEn: "deposit refunds",
                                 direction: .income,
                                 chineseKeywords: ["按金退回",
                                                   "退回按金",
                                                   "退租按金",
                                                   "押金退回",
                                                   "退回押金",
                                                   "收到租客按金"],
                                 englishKeywords: ["deposit refund",
                                                   "deposit returned"])
        }
        let asksMovingExpense = query.contains("搬屋開支")
            || query.contains("搬屋支出") || query.contains("搬屋費")
            || query.contains("搬運費") || query.contains("迷你倉")
            || query.contains("倉租") || query.contains("搬屋幾多")
            || query.contains("moving expense")
            || query.contains("moving cost")
            || query.contains("storage rent")
        if asksMovingExpense {
            return TopicQuestion(labelZh: "搬屋開支",
                                 labelEn: "moving expenses",
                                 direction: .expense,
                                 chineseKeywords: ["搬屋", "搬運",
                                                   "迷你倉", "倉租",
                                                   "租倉", "租金按金",
                                                   "上期按金",
                                                   "兩按一上",
                                                   "地產佣金",
                                                   "交吉清潔",
                                                   "退租清潔",
                                                   "棄置傢俬",
                                                   "吊運", "搬屋紙箱",
                                                   "寬頻搬遷",
                                                   "轉名費",
                                                   "開戶按金",
                                                   "打釐印"],
                                 englishKeywords: ["moving expense",
                                                   "moving company",
                                                   "mini storage",
                                                   "rental deposit"])
        }
        // Round34：移民主題——移民開支（簽證費／移民顧問／
        // 護照續期／公證／移民體檢）同簽證費退款分開計，
        // 唔好俾雜費分類總額（包寵物／捐款／入貨）答非
        // 所問。排喺稅務之後：「移民交稅幾多」照答稅；
        // 簽證費退款查詢排先，唔俾移民開支主題搶走。
        let asksVisaRefund = query.contains("簽證費退款")
            || query.contains("簽證退款") || query.contains("醫療附加費退款")
            || query.contains("移民費退款")
            // Round35 compile sweep 修 Round34：護照費／
            // 移民顧問費退款以前跌入下面移民開支主題，
            // 方向答反。
            || query.contains("護照費退款")
            || query.contains("移民顧問費退款")
            || query.contains("visa refund")
        if asksVisaRefund {
            return TopicQuestion(labelZh: "簽證費退款",
                                 labelEn: "visa fee refunds",
                                 direction: .income,
                                 chineseKeywords: ["簽證費退款",
                                                   "簽證退款",
                                                   "醫療附加費退款",
                                                   "移民費退款",
                                                   "護照費退款",
                                                   "移民顧問費退款",
                                                   "退回簽證費"],
                                 englishKeywords: ["visa refund",
                                                   "visa fee refund"])
        }
        let asksImmigrationExpense = query.contains("移民開支")
            || query.contains("移民支出") || query.contains("移民費")
            || query.contains("簽證費") || query.contains("移民顧問")
            || query.contains("護照續期") || query.contains("移民幾多")
            // Round35 compile sweep 修 Round34：護照費／
            // 公證費／移民體檢／良民證／高才通問法以前
            // 入唔到移民主題，跌去總支出答非所問。
            || query.contains("護照費") || query.contains("公證費")
            || query.contains("移民體檢") || query.contains("良民證")
            || query.contains("高才通")
            || query.contains("immigration expense")
            || query.contains("immigration cost")
            || query.contains("visa fee")
        if asksImmigrationExpense {
            return TopicQuestion(labelZh: "移民開支",
                                 labelEn: "immigration expenses",
                                 direction: .expense,
                                 chineseKeywords: ["移民", "簽證",
                                                   "護照", "身份證",
                                                   "良民證", "公證",
                                                   "高才通", "優才計劃",
                                                   "專才計劃",
                                                   "醫療附加費",
                                                   "入境處收費",
                                                   "學歷認證"],
                                 englishKeywords: ["immigration",
                                                   "visa fee",
                                                   "passport renewal"])
        }
        let asksBusinessExpense = query.contains("生意開支")
            || query.contains("營運開支") || query.contains("自由工作開支")
            || query.contains("自由工作支出") || query.contains("兼職開支")
            || query.contains("兼職人工")
            || query.contains("freelance expense")
            || (query.contains("business expense")
                && containsAnyEnglish(query, ["freelance", "gig"]))
        if asksBusinessExpense {
            return TopicQuestion(labelZh: "生意開支", labelEn: "business expenses",
                                 direction: .expense,
                                 chineseKeywords: ["商業登記", "會計師", "會計服務",
                                                   "審計", "平台抽佣", "抽佣",
                                                   "共享工作空間", "工作室租金",
                                                   "外判", "兼職人工", "廣告費",
                                                   "推廣費", "包裝物料", "寄貨費"],
                                 englishKeywords: ["coworking", "upwork", "fiverr"])
        }
        let asksFreelanceIncome = query.contains("自由工作")
            || query.contains("兼職") || query.contains("稿費")
            || query.contains("版稅") || query.contains("接案")
            || query.contains("車手收入") || query.contains("平台結算")
            || containsAnyEnglish(query, ["freelance", "gig", "royalty"])
        if asksFreelanceIncome {
            return TopicQuestion(labelZh: "自由工作收入", labelEn: "freelance income",
                                 direction: .income,
                                 chineseKeywords: ["兼職收入", "自由工作", "稿費",
                                                   "版稅", "接案", "車手收入",
                                                   "送遞員收入", "平台結算",
                                                   "設計費", "顧問費", "尾款"],
                                 englishKeywords: ["freelance", "gig", "royalty",
                                                   "upwork", "fiverr", "payout"])
        }
        // Round22：養車主題——唔好俾交通分類總額（包港鐵／巴士／
        // 的士）答非所問。排喺稅務之後：「養車交稅幾多」照答稅。
        // 主題按商戶／備註關鍵字配對，待確認／垃圾桶由分支篩走。
        let asksCarExpense = query.contains("養車")
            || query.contains("汽車開支") || query.contains("汽車支出")
            || query.contains("車主開支") || query.contains("私家車開支")
            || query.contains("car expense") || query.contains("car cost")
        if asksCarExpense {
            return TopicQuestion(labelZh: "養車開支", labelEn: "car expenses",
                                 direction: .expense,
                                 chineseKeywords: ["停車", "泊車", "車位",
                                                   "隧道", "易通行", "油站",
                                                   "加油", "入油", "油費",
                                                   "充電樁", "電動車充電",
                                                   "牌費", "車保", "汽車保險",
                                                   "驗車", "車房", "洗車",
                                                   "汽車美容", "輪胎", "車胎",
                                                   "罰單", "違例泊車",
                                                   "定額罰款", "拖車", "租車",
                                                   "車貸", "供車", "運輸署",
                                                   "中石化"],
                                 englishKeywords: ["shell", "caltex", "esso",
                                                   "sinopec", "tesla",
                                                   "parking", "petrol",
                                                   "toll", "supercharger"])
        }
        // Round27：裝修主題——裝修開支跨家居水電（工程）
        // 同購物（傢俬建材），分類總額答唔到；裝修津貼
        // 同裝修開支分開計。排喺供樓主題之前：明講「裝修
        // 開支」唔好俾供樓主題（關鍵字包「裝修」）搶走；
        // 排喺稅務之後：「裝修交稅幾多」照答稅。主題按
        // 商戶／備註關鍵字配對，方向篩走另一邊。
        let asksRenovationExpense = query.contains("裝修開支")
            || query.contains("裝修支出") || query.contains("裝修費幾多")
            || query.contains("翻新開支") || query.contains("翻新支出")
            || query.contains("renovation expense")
            || query.contains("renovation cost")
        if asksRenovationExpense {
            return TopicQuestion(labelZh: "裝修開支",
                                 labelEn: "renovation expenses",
                                 direction: .expense,
                                 chineseKeywords: ["裝修", "翻新",
                                                   "室內設計", "泥水",
                                                   "油漆", "木工",
                                                   "水電工程", "防水",
                                                   "廚櫃", "衣櫃",
                                                   "冷氣安裝", "除甲醛",
                                                   "入伙清潔", "窗簾",
                                                   "燈飾", "建材",
                                                   "傢俬", "家具"],
                                 englishKeywords: ["renovation",
                                                   "interior design"])
        }
        let asksRenovationIncome = query.contains("裝修津貼")
            || query.contains("裝修資助") || query.contains("維修津貼")
            || query.contains("renovation subsidy")
            || query.contains("renovation grant")
        if asksRenovationIncome {
            return TopicQuestion(labelZh: "裝修津貼",
                                 labelEn: "renovation subsidy",
                                 direction: .income,
                                 chineseKeywords: ["裝修津貼",
                                                   "裝修資助",
                                                   "樓宇維修津貼",
                                                   "維修津貼"],
                                 englishKeywords: ["renovation subsidy",
                                                   "renovation grant"])
        }
        // Round23：供樓／業主主題——唔好俾家居水電分類總額
        // （包電費／寬頻／家用）答非所問。排喺稅務／差餉之後：
        // 「供樓交稅幾多」照答稅、「差餉幾多」照答差餉主題。
        // 主題按商戶／備註關鍵字配對，待確認／垃圾桶由分支篩走。
        let asksMortgageExpense = query.contains("供樓")
            || query.contains("按揭") || query.contains("樓按")
            || query.contains("業主開支") || query.contains("物業開支")
            || query.contains("mortgage")
        if asksMortgageExpense {
            return TopicQuestion(labelZh: "供樓開支", labelEn: "mortgage expenses",
                                 direction: .expense,
                                 chineseKeywords: ["供樓", "按揭", "樓按",
                                                   "管理費", "物業管理",
                                                   "火險", "家居保險",
                                                   "維修基金", "業主立案法團",
                                                   "大廈維修", "強制驗樓",
                                                   "裝修", "地產佣金",
                                                   "印花稅"],
                                 englishKeywords: ["mortgage", "hkmc"])
        }
        // Round24：投資主題——股息／利息收入同證券費用分開計，
        // 唔好俾「其他」分類總額（包稅／強積金）答非所問；買賣
        // 本金係轉賬，分支本身唔計。排喺稅務之後：「股息稅幾多」
        // 照答稅。主題按商戶／備註關鍵字配對。
        let asksInvestmentExpense = query.contains("投資開支")
            || query.contains("投資支出") || query.contains("證券費用")
            || query.contains("股票費用") || query.contains("投資費用")
            || query.contains("investment expense")
            || query.contains("investment fee")
        if asksInvestmentExpense {
            return TopicQuestion(labelZh: "投資開支", labelEn: "investment expenses",
                                 direction: .expense,
                                 chineseKeywords: ["證券佣金", "股票佣金",
                                                   "交易佣金", "存倉費",
                                                   "託管費", "交易徵費",
                                                   "徵費", "孖展利息",
                                                   "融資利息", "基金管理費",
                                                   "證券平台費", "轉倉費",
                                                   "投資費用"],
                                 englishKeywords: ["commission", "custody",
                                                   "margin interest",
                                                   "platform fee"])
        }
        let asksInvestmentIncome = query.contains("股息")
            || query.contains("派息") || query.contains("收息")
            || query.contains("投資收入") || query.contains("利息收入")
            || containsAnyEnglish(query, ["dividend", "dividends"])
            || query.contains("investment income")
        if asksInvestmentIncome {
            return TopicQuestion(labelZh: "股息／投資收入",
                                 labelEn: "dividend / investment income",
                                 direction: .income,
                                 chineseKeywords: ["股息", "派息", "收息",
                                                   "債券利息", "票息",
                                                   "基金分派", "定期存款利息",
                                                   "存款利息", "利息收入",
                                                   "投資收入"],
                                 englishKeywords: ["dividend", "dividends",
                                                   "interest income"])
        }
        // Round25：婚禮主題——結婚開支同禮金收入分開計，唔好
        // 俾「社交」分類總額（包利是／帛金）答非所問。排喺
        // 稅務之後：「結婚交稅幾多」照答稅。主題按商戶／備註
        // 關鍵字配對，方向篩走另一邊（俾人情唔計入禮金收入）。
        let asksWeddingExpense = query.contains("結婚開支")
            || query.contains("婚禮開支") || query.contains("婚宴開支")
            || query.contains("結婚支出") || query.contains("婚禮支出")
            || query.contains("人情開支") || query.contains("人情支出")
            || query.contains("禮金開支")
            || query.contains("wedding expense")
            || query.contains("wedding cost")
        if asksWeddingExpense {
            return TopicQuestion(labelZh: "結婚開支", labelEn: "wedding expenses",
                                 direction: .expense,
                                 chineseKeywords: ["婚宴", "酒席", "喜宴",
                                                   "婚禮", "結婚", "婚紗",
                                                   "婚戒", "對戒", "求婚",
                                                   "訂婚", "過大禮", "聘禮",
                                                   "嫁妝", "龍鳳鐲", "喜帖",
                                                   "喜餅", "回禮", "婚攝",
                                                   "新娘化妝", "姊妹裙",
                                                   "婚車", "證婚", "蜜月",
                                                   "人情", "禮金", "賀禮"],
                                 englishKeywords: ["wedding", "bridal",
                                                   "honeymoon"])
        }
        let asksWeddingIncome = query.contains("禮金收入")
            || query.contains("人情收入") || query.contains("收到禮金")
            || query.contains("收到人情") || query.contains("禮金幾多")
            || query.contains("wedding gift")
        if asksWeddingIncome {
            return TopicQuestion(labelZh: "禮金收入", labelEn: "wedding gift income",
                                 direction: .income,
                                 chineseKeywords: ["禮金", "人情", "賀禮"],
                                 englishKeywords: ["wedding gift"])
        }
        // Round26：育兒主題——育兒開支跨超市／醫療／教育／
        // 家居／社交／購物，分類總額答唔到；生育津貼同
        // 育兒開支分開計。排喺稅務之後：「育兒交稅幾多」
        // 照答稅。主題按商戶／備註關鍵字配對，方向篩走
        // 另一邊（津貼唔計入開支）。
        let asksBabyExpense = query.contains("育兒開支")
            || query.contains("育兒支出") || query.contains("寶寶開支")
            || query.contains("嬰兒開支") || query.contains("bb開支")
            || query.contains("養bb") || query.contains("養寶寶")
            || query.contains("baby expense")
            || query.contains("baby cost")
        if asksBabyExpense {
            return TopicQuestion(labelZh: "育兒開支", labelEn: "baby expenses",
                                 direction: .expense,
                                 chineseKeywords: ["奶粉", "尿片", "尿褲",
                                                   "嬰兒用品", "母嬰用品",
                                                   "嬰兒車", "安全座椅",
                                                   "童裝", "產檢", "分娩",
                                                   "母嬰健康院", "嬰兒疫苗",
                                                   "託嬰", "育嬰園",
                                                   "幼兒中心", "陪月",
                                                   "月子中心", "百日宴",
                                                   "滿月酒", "出生登記"],
                                 englishKeywords: ["baby", "diaper",
                                                   "playgroup",
                                                   "mothercare"])
        }
        let asksBabyIncome = query.contains("生育津貼")
            || query.contains("育兒津貼") || query.contains("兒童津貼")
            || query.contains("新生嬰兒獎勵金")
            || query.contains("maternity allowance")
            || query.contains("child allowance")
        if asksBabyIncome {
            return TopicQuestion(labelZh: "生育津貼",
                                 labelEn: "maternity / child allowance",
                                 direction: .income,
                                 chineseKeywords: ["生育津貼", "育兒津貼",
                                                   "兒童津貼",
                                                   "新生嬰兒獎勵金",
                                                   "產假薪酬"],
                                 englishKeywords: ["maternity allowance",
                                                   "child allowance"])
        }
        if asksYear && (query.contains("薪金") || query.contains("出糧")
            || query.contains("月薪") || query.contains("工資")
            || containsAnyEnglish(query, ["salary", "payroll"])) {
            return TopicQuestion(labelZh: "薪金", labelEn: "salary",
                                 direction: .income,
                                 chineseKeywords: [], englishKeywords: [],
                                 salaryCategoryOnly: true)
        }
        return nil
    }

    private static func topicMatches(_ transaction: LedgerTransaction,
                                     topic: TopicQuestion) -> Bool {
        if topic.salaryCategoryOnly {
            return transaction.category == .salary
        }
        let haystack = (transaction.merchant + " " + transaction.note + " "
            + transaction.customCategoryName).lowercased()
        if topic.excludeKeywords.contains(where: { haystack.contains($0) }) {
            return false
        }
        if topic.chineseKeywords.contains(where: { haystack.contains($0) }) {
            return true
        }
        if topic.narrowOnly { return false }
        return topic.englishKeywords.contains { containsEnglish(haystack, $0) }
    }

    // MARK: - Round 5 意圖判斷（isLedgerQuestion 同 answer 共用，唔好兩邊唔一致）

    private static func isComparisonQuestion(_ query: String) -> Bool {
        if query.contains("同上個月比") || query.contains("比上個月") || query.contains("比起上個月")
            || query.contains("同上個月差") || query.contains("上個月比較")
            || query.contains("上個月多幾多") || query.contains("上個月少幾多") { return true }
        if query.contains("比較") && query.contains("上個月") { return true }
        if containsAnyEnglish(query, ["compare", "compared", "comparison"])
            && query.contains("last month") { return true }
        return query.contains("vs last month") || query.contains("versus last month")
            || query.contains("than last month")
    }

    private static func isNetAssetsQuestion(_ query: String) -> Bool {
        query.contains("淨資產") || query.contains("資產淨值") || query.contains("總資產")
            || query.contains("net worth") || query.contains("net assets")
            || query.contains("total assets")
    }

    /// Round10：戶口結餘問題（「八達通仲有幾多」「信用卡欠幾多」
    /// "octopus balance"）。以前呢啲問題跌入今個月支出分支，
    /// 答非所問。回傳正規化戶口名；要同時提到戶口同結餘／欠款字眼，
    /// 「八達通使咗幾多」唔入呢度（嗰個係支出問題）。
    private static func matchedAccountBalanceQuestion(
        _ query: String, transactions: [LedgerTransaction]
    ) -> String? {
        // Overnight round98 fuzz5：「八達通剩返幾多／
        // what's left in my octopus」以前冇結餘字眼，
        // 跌入支出分支答非所問。
        let balanceWords = ["結餘", "餘額", "仲有幾多", "仲剩幾多", "欠幾多",
                            "欠款", "剩返幾多", "仲剩", "balance", "owed",
                            "how much is in", "how much do i owe",
                            "left in", "how much is left"]
        guard balanceWords.contains(where: { query.contains($0) }) else { return nil }
        var candidates: [String] = AccountBalanceCalculator.presetAccounts
        for account in FeatureStore.openingBalances.keys
        where !candidates.contains(AccountBalanceCalculator.canonicalAccountName(account)) {
            candidates.append(AccountBalanceCalculator.canonicalAccountName(account))
        }
        for transaction in transactions {
            for raw in [transaction.accountName, transaction.destinationAccount]
            where !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let name = AccountBalanceCalculator.canonicalAccountName(raw)
                if !candidates.contains(name) { candidates.append(name) }
            }
        }
        // 英文別名對應 preset 戶口。
        let englishAliases: [(String, String)] = [
            ("octopus", "八達通"), ("credit card", "信用卡"), ("cash", "現金"),
            ("bank", "銀行"), ("wechat", "WeChat Pay"), ("alipay", "AlipayHK"),
            ("payme", "PayMe")
        ]
        for (alias, account) in englishAliases where query.contains(alias) {
            return account
        }
        // 長名優先（「恒生信用卡」唔好俾「信用卡」搶先）。
        // Overnight round86 fuzz4：候選戶口名同問題同一套
        // folding（簡體戶口名／全形英文以前對唔上摺好嘅問題）。
        return candidates
            .sorted { $0.count > $1.count }
            .first { query.contains(LedgerSearch.normalized($0)) }
    }

    private static func isPendingQuestion(_ query: String) -> Bool {
        query.contains("待確認") || query.contains("未確認") || containsEnglish(query, "pending")
    }

    private static func isBudgetRemainingQuestion(_ query: String) -> Bool {
        // 「預算仲可以洗幾多」「仲可以洗幾多」冇「剩」字都要答剩額，唔好只答已用百分比。
        if query.contains("仲可以洗") || query.contains("可以洗幾多")
            || query.contains("仲有幾多可以洗") || query.contains("仲剩幾多") { return true }
        if (query.contains("how much can i") && containsEnglish(query, "spend"))
            || query.contains("how much left")
            || query.contains("remaining budget") || query.contains("budget left") { return true }
        let mentionsBudget = query.contains("預算") || containsEnglish(query, "budget")
        let mentionsRemaining = query.contains("剩") || containsEnglish(query, "remaining")
            || containsEnglish(query, "left")
        return mentionsBudget && mentionsRemaining
    }

    private static func isBudgetQuestion(_ query: String) -> Bool {
        query.contains("預算") || containsEnglish(query, "budget") || isBudgetRemainingQuestion(query)
    }

    private static func isSubscriptionQuestion(_ query: String) -> Bool {
        // Round55：今年／訂閱開支總額問法交返訂閱主
        // 題計實際交易，唔俾定期規則每月等值答非所
        // 問；訂閱每月／總數／幾多個照舊入呢度。
        if (query.contains("今年") || query.contains("去年")
            || query.contains("訂閱開支") || query.contains("訂閱支出")
            || query.contains("訂閱退款") || query.contains("訂閱津貼")
            || query.contains("subscription expense")
            || query.contains("subscription refund")),
           !query.contains("每月"), !query.contains("總數"),
           !query.contains("幾多個") {
            return false
        }
        return query.contains("訂閱") || containsEnglish(query, "subscription")
    }

    private static func isBiggestQuestion(_ query: String) -> Bool {
        // 「biggest category」問分類總額，唔係單筆，交返俾分類排行分支。
        if query.contains("categor") { return false }
        if query.contains("最大一筆") || query.contains("最大嗰筆")
            || query.contains("單筆最大") || query.contains("最貴一筆")
            || query.contains("最貴嗰筆") { return true }
        return containsAnyEnglish(query, ["biggest", "largest"])
    }

    private static func isMerchantQuestion(_ query: String) -> Bool {
        if query.contains("商戶") || query.contains("邊間") || query.contains("排行") { return true }
        return containsEnglish(query, "merchant") || containsEnglish(query, "ranking")
            || query.contains("which store") || query.contains("which shop")
            || query.contains("top merchant")
    }

    private static func isMerchantRankingQuestion(_ query: String) -> Bool {
        query.contains("排行") || query.contains("邊啲商戶") || query.contains("頭幾名")
            || containsEnglish(query, "ranking") || query.contains("top merchant")
    }

    private static func isTopCategoryQuestion(_ query: String) -> Bool {
        if query.contains("邊個分類") || query.contains("邊度使最多") || query.contains("邊度洗最多")
            || query.contains("最大分類") { return true }
        // Overnight round86 fuzz4：「邊樣最貴／使最多係邊樣／
        // where did my money go」以前跌入今個月總額。
        if query.contains("邊樣最貴") || query.contains("邊個最貴")
            || query.contains("使最多") || query.contains("洗最多")
            || query.contains("花最多") || query.contains("用最多")
            || query.contains("where did my money go")
            || query.contains("where does my money go") { return true }
        // Overnight round98 fuzz5：「邊度洗得最多／邊樣
        // 嘢最貴／啲錢去咗邊／where's my money gone」
        // 以前跌入今個月總額。
        if query.contains("洗得最多") || query.contains("使得最多")
            || query.contains("花得最多") || query.contains("用得最多")
            || query.contains("邊樣嘢最貴") || query.contains("邊樣野最貴")
            || query.contains("錢去咗邊") || query.contains("錢去左邊")
            || query.contains("money gone") || query.contains("money went") {
            return true
        }
        if query.contains("邊") && (query.contains("多") || query.contains("最大")) { return true }
        if query.contains("which category") || query.contains("biggest categor")
            || query.contains("largest categor") || query.contains("spent most")
            || query.contains("spend most") || query.contains("most spent") { return true }
        return containsEnglish(query, "where")
            && containsAnyEnglish(query, ["spend", "spent", "most"])
    }

    private static func isIncomeQuestion(_ query: String) -> Bool {
        if query.contains("收入") || query.contains("賺") || query.contains("出糧")
            || query.contains("薪金") || query.contains("月薪") || query.contains("工資")
            || query.contains("薪酬") || query.contains("花紅") || query.contains("雙糧")
            // Round58 sweep 修 Round57：同 matchedCategory
            // 配對——日薪三糧勤工獎職津加班費問法係收入
            // 方向（商戶／最大一筆分支唔好當支出查）。
            || query.contains("日薪") || query.contains("時薪")
            || query.contains("週薪") || query.contains("三糧")
            || query.contains("勤工獎") || query.contains("全勤獎")
            || query.contains("職津") || query.contains("加班費")
            // Round59 sweep 修 Round58：同現金回贈窄主
            // 題配對——現金回贈／簽賬回贈／cashback 問
            // 法係收入方向（商戶排行分支唔好當支出查；
            // 主題總額本身排喺前面，唔受影響）。
            || query.contains("現金回贈") || query.contains("簽賬回贈")
            || query.contains("簽帳回贈") || query.contains("信用卡回贈") {
            return true
        }
        return containsAnyEnglish(query, ["income", "salary", "earn", "payroll", "bonus",
                                          "cashback"])
    }

    private static func isSavingsQuestion(_ query: String) -> Bool {
        // 「八達通儲值」係增值，唔係儲蓄率。
        if query.contains("儲") && !query.contains("儲值") { return true }
        return containsAnyEnglish(query, ["save", "saving"])
    }

    private static func isTodayQuestion(_ query: String) -> Bool {
        query.contains("今日") || query.contains("今天") || containsEnglish(query, "today")
    }

    // MARK: - Round6 AI audit：明確時間範圍（尋日／星期／年）
    // 以前只有今日／今個月／上個月：問「今個星期使咗幾多」
    // 「尋日使咗幾多」「今年交通使咗幾多」一律跌入今個月
    // 總額，標籤同數字都錯。星期跟統計頁週粒度（星期一至
    // 星期日全週，含週內未來已確認交易，同統計頁一致）；
    // 今年跟主題分支（年初至今日，未來唔計）。
    private struct PeriodScope {
        var start: Date
        var end: Date
        var labelZh: String
        var labelEn: String
        var labelLowerEn: String
    }

    /// Overnight round130 AI guard：指定日期／月份／星期幾
    /// 範圍。日期唔合法（2月30日）回 nil 跌返既有分支，
    /// 唔作日期。裸月份要夾金額意圖，唔好俾「11月到期」
    /// 呢類講法收窄範圍。
    private static func specificDatePeriod(
        in query: String, calendar: Calendar, todayStart: Date
    ) -> PeriodScope? {
        let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                          "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        func dayScope(year: Int, month: Int, day: Int) -> PeriodScope? {
            guard (1...12).contains(month), (1...31).contains(day),
                  let start = calendar.date(from: DateComponents(
                      year: year, month: month, day: day)),
                  calendar.component(.month, from: start) == month,
                  calendar.component(.day, from: start) == day,
                  let end = calendar.date(
                      byAdding: .day, value: 1, to: start)
            else { return nil }
            let labelEn = monthNames[month - 1] + " " + String(day)
            return PeriodScope(
                start: start, end: end,
                labelZh: String(month) + "月" + String(day) + "日",
                labelEn: labelEn, labelLowerEn: labelEn)
        }
        func monthScope(year: Int, month: Int) -> PeriodScope? {
            guard (1...12).contains(month),
                  let start = calendar.date(from: DateComponents(
                      year: year, month: month, day: 1)),
                  let end = calendar.date(
                      byAdding: .month, value: 1, to: start)
            else { return nil }
            let labelEn = monthNames[month - 1] + " " + String(year)
            return PeriodScope(
                start: start, end: end,
                labelZh: String(year) + "年" + String(month) + "月",
                labelEn: labelEn, labelLowerEn: labelEn)
        }
        func firstMatch(_ pattern: String) -> [Int]? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(
                      in: query,
                      range: NSRange(query.startIndex..., in: query))
            else { return nil }
            var values: [Int] = []
            for index in 1..<match.numberOfRanges {
                guard let range = Range(match.range(at: index), in: query),
                      let value = Int(query[range]) else { return nil }
                values.append(value)
            }
            return values
        }
        let thisYear = calendar.component(.year, from: todayStart)
        let thisMonth = calendar.component(.month, from: todayStart)
        // yyyy年M月D日／號
        if let v = firstMatch(#"([0-9]{4})年([0-9]{1,2})月([0-9]{1,2})[日號]"#) {
            return dayScope(year: v[0], month: v[1], day: v[2])
        }
        // 上個月／今個月／下個月 D號（要排裸 M月D日之前，
        // 「上個月15號」冇 M月D 寫法，唔會撞）。
        for (phrase, offset) in [("上上個月", -2), ("前個月", -2),
                                 ("上個月", -1), ("今個月", 0),
                                 ("呢個月", 0), ("下個月", 1)] {
            if let v = firstMatch(
                phrase + #"([0-9]{1,2})[日號]"#),
               let base = calendar.date(
                   byAdding: .month, value: offset, to: todayStart) {
                return dayScope(
                    year: calendar.component(.year, from: base),
                    month: calendar.component(.month, from: base),
                    day: v[0])
            }
        }
        // M月D日／號（今年；唔好俾 yyyy年 嗰條搶先之後
        // 再中一次——上面已經 return）。
        if let v = firstMatch(#"(?<![0-9年])([0-9]{1,2})月([0-9]{1,2})[日號]"#) {
            return dayScope(year: thisYear, month: v[0], day: v[1])
        }
        // yyyy年M月（冇日子）
        if let v = firstMatch(#"([0-9]{4})年([0-9]{1,2})月(?![0-9])"#) {
            return monthScope(year: v[0], month: v[1])
        }
        // 星期幾：每星期／星期一至五 係規律／範圍，唔入。
        let weekdayWords: [(String, Int)] = [
            ("星期一", 2), ("星期二", 3), ("星期三", 4),
            ("星期四", 5), ("星期五", 6), ("星期六", 7),
            ("星期日", 1), ("星期天", 1),
            ("monday", 2), ("tuesday", 3), ("wednesday", 4),
            ("thursday", 5), ("friday", 6), ("saturday", 7),
            ("sunday", 1)
        ]
        let mentioned = weekdayWords.filter { query.contains($0.0) }
        if mentioned.count == 1, !query.contains("每"),
           !query.contains("至"),
           let target = mentioned.first?.1 {
            let todayWeekday = calendar.component(
                .weekday, from: todayStart)
            let monday = calendar.date(
                byAdding: .day, value: -((todayWeekday + 5) % 7),
                to: todayStart) ?? todayStart
            let dayOffset = (target + 5) % 7
            let start: Date
            if query.contains("上上星期") || query.contains("前個星期") {
                start = calendar.date(
                    byAdding: .day, value: dayOffset - 14,
                    to: monday) ?? monday
            } else if query.contains("上星期")
                        || query.contains("上個星期")
                        || query.contains("last week") {
                start = calendar.date(
                    byAdding: .day, value: dayOffset - 7,
                    to: monday) ?? monday
            } else if query.contains("下星期")
                        || query.contains("下個星期")
                        || query.contains("next week") {
                start = calendar.date(
                    byAdding: .day, value: dayOffset + 7,
                    to: monday) ?? monday
            } else if query.contains("今個星期")
                        || query.contains("呢個星期")
                        || query.contains("本星期")
                        || query.contains("this week") {
                start = calendar.date(
                    byAdding: .day, value: dayOffset,
                    to: monday) ?? monday
            } else {
                // 冇講邊個星期：最近一次（包括今日）。
                let delta = (todayWeekday - target + 7) % 7
                start = calendar.date(
                    byAdding: .day, value: -delta,
                    to: todayStart) ?? todayStart
            }
            return dayScope(
                year: calendar.component(.year, from: start),
                month: calendar.component(.month, from: start),
                day: calendar.component(.day, from: start))
        }
        let asksAmount = query.contains("幾多")
            || query.contains("使") || query.contains("洗")
            || query.contains("花") || query.contains("支出")
            || query.contains("how much")
            || containsAnyEnglish(query, ["spend", "spent", "expense"])
        // 裸 D號（今個月嗰日）。
        if asksAmount,
           let v = firstMatch(#"(?<![0-9月])([0-9]{1,2})號"#) {
            return dayScope(year: thisYear, month: thisMonth, day: v[0])
        }
        // 裸 M月（「11月使咗幾多」）：未來月份當去年嗰個
        // 月（1月問12月係舊年12月，唔係嚟緊12月）。
        if asksAmount,
           let v = firstMatch(#"(?<![0-9年月個])([0-9]{1,2})月(?![0-9])"#),
           (1...12).contains(v[0]) {
            return monthScope(
                year: v[0] > thisMonth ? thisYear - 1 : thisYear,
                month: v[0])
        }
        return nil
    }

    private static func explicitPeriod(in query: String, now: Date) -> PeriodScope? {
        // 同時講明月份就以月份為準（範圍較窄），唔好俾
        // 「今年今個月…」嘅今年搶走今個月範圍。
        let mentionsMonth = query.contains("今個月") || query.contains("呢個月")
            || query.contains("本月") || query.contains("上個月")
            // Overnight round111 final fuzz：前個月／上上個月
            // 都係月份範圍，唔好俾星期／今年分支搶走。
            || query.contains("前個月") || query.contains("上上個月")
            || query.contains("month before last")
            // Overnight round115 fuzz2：「下個月／next
            // month」都係月份範圍，唔好俾星期／今年搶走。
            || query.contains("下個月")
            || query.contains("next month")
            || query.contains("this month") || query.contains("last month")
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        // Overnight round130 AI guard：指定日期／月份／
        // 星期幾（「12月1日使咗幾多」「11月使咗幾多」
        // 「星期一使咗幾多」「上個月15號」）以前冇明確
        // 範圍，跌入今個月總額，標籤同數字都錯。指定
        // 日期最窄，要排喺月份／星期範圍之前；標籤寫
        // 明實際日期，星期幾取最近一次（包括今日）。
        if let specific = specificDatePeriod(
            in: query, calendar: calendar, todayStart: todayStart) {
            return specific
        }
        // Overnight round107 final fuzz：「前日／大前日」
        // 以前冇明確範圍，跌入今個月總額；"day before
        // yesterday" 仲俾 yesterday 分支搶咗答尋日數。
        // 大前日含「前日」子串，要排最前。
        if query.contains("大前日") {
            let start = calendar.date(byAdding: .day, value: -3, to: todayStart) ?? todayStart
            let end = calendar.date(byAdding: .day, value: -2, to: todayStart) ?? todayStart
            return PeriodScope(start: start, end: end,
                               labelZh: "大前日", labelEn: "Three days ago",
                               labelLowerEn: "three days ago")
        }
        if query.contains("前日") || query.contains("day before yesterday") {
            let start = calendar.date(byAdding: .day, value: -2, to: todayStart) ?? todayStart
            let end = calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
            return PeriodScope(start: start, end: end,
                               labelZh: "前日", labelEn: "Day before yesterday",
                               labelLowerEn: "the day before yesterday")
        }
        if query.contains("尋日") || query.contains("昨日") || query.contains("昨天")
            || containsEnglish(query, "yesterday") {
            let start = calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
            return PeriodScope(start: start, end: todayStart,
                               labelZh: "尋日", labelEn: "Yesterday",
                               labelLowerEn: "yesterday")
        }
        if isTodayQuestion(query) {
            return PeriodScope(start: todayStart, end: tomorrowStart,
                               labelZh: "今日", labelEn: "Today",
                               labelLowerEn: "today")
        }
        // Overnight round115 fuzz2：「聽日／後日使幾多」
        // 以前冇明確範圍跌入今個月總額，預約／定期交易
        // 明明有數都答錯標籤同數字。
        if query.contains("後日") || query.contains("後天")
            || query.contains("day after tomorrow") {
            let start = calendar.date(byAdding: .day, value: 2, to: todayStart) ?? todayStart
            let end = calendar.date(byAdding: .day, value: 3, to: todayStart) ?? todayStart
            return PeriodScope(start: start, end: end,
                               labelZh: "後日",
                               labelEn: "Day after tomorrow",
                               labelLowerEn: "the day after tomorrow")
        }
        if query.contains("聽日") || query.contains("明日")
            || query.contains("明天")
            || containsEnglish(query, "tomorrow") {
            let end = calendar.date(byAdding: .day, value: 2, to: todayStart) ?? todayStart
            return PeriodScope(start: tomorrowStart, end: end,
                               labelZh: "聽日", labelEn: "Tomorrow",
                               labelLowerEn: "tomorrow")
        }
        if mentionsMonth { return nil }
        let weekday = calendar.component(.weekday, from: todayStart)
        let monday = calendar.date(byAdding: .day, value: -((weekday + 5) % 7),
                                   to: todayStart) ?? todayStart
        // Overnight round111 final fuzz：「前個星期／
        // 上上星期／week before last」以前含「上星期」
        // 子串，答咗上星期數。要排喺上星期之前。
        if query.contains("前個星期") || query.contains("前星期")
            || query.contains("上上個星期")
            || query.contains("上上星期")
            || query.contains("week before last") {
            let start = calendar.date(byAdding: .day, value: -14, to: monday) ?? monday
            let end = calendar.date(byAdding: .day, value: -7, to: monday) ?? monday
            return PeriodScope(start: start, end: end,
                               labelZh: "前個星期",
                               labelEn: "Week before last",
                               labelLowerEn: "the week before last")
        }
        if query.contains("上個星期") || query.contains("上星期")
            || query.contains("上週") || query.contains("上周")
            || query.contains("last week") {
            let start = calendar.date(byAdding: .day, value: -7, to: monday) ?? monday
            return PeriodScope(start: start, end: monday,
                               labelZh: "上個星期", labelEn: "Last week",
                               labelLowerEn: "last week")
        }
        if query.contains("今個星期") || query.contains("呢個星期")
            || query.contains("本星期") || query.contains("今週")
            || query.contains("今周") || query.contains("本週")
            || query.contains("本周") || query.contains("this week") {
            let end = calendar.date(byAdding: .day, value: 7, to: monday) ?? monday
            return PeriodScope(start: monday, end: end,
                               labelZh: "今個星期", labelEn: "This week",
                               labelLowerEn: "this week")
        }
        // Overnight round115 fuzz2：「下個星期」同理
        // 以前跌入今個月總額。
        if query.contains("下個星期") || query.contains("下星期")
            || query.contains("下週") || query.contains("下周")
            || query.contains("next week") {
            let start = calendar.date(byAdding: .day, value: 7, to: monday) ?? monday
            let end = calendar.date(byAdding: .day, value: 14, to: monday) ?? monday
            return PeriodScope(start: start, end: end,
                               labelZh: "下個星期", labelEn: "Next week",
                               labelLowerEn: "next week")
        }
        let year = calendar.component(.year, from: now)
        // Overnight round111 final fuzz：「前年／上上年／
        // year before last」以前「上上年」含「上年」子串
        // 答咗去年數、「前年」就跌入今個月。要排去年之前。
        if query.contains("前年") || query.contains("上上年")
            || query.contains("year before last") {
            let start = calendar.date(from: DateComponents(year: year - 2, month: 1, day: 1)) ?? todayStart
            let end = calendar.date(from: DateComponents(year: year - 1, month: 1, day: 1)) ?? todayStart
            return PeriodScope(start: start, end: end,
                               labelZh: "前年",
                               labelEn: "Year before last",
                               labelLowerEn: "the year before last")
        }
        if query.contains("去年") || query.contains("上年")
            || query.contains("last year") {
            let start = calendar.date(from: DateComponents(year: year - 1, month: 1, day: 1)) ?? todayStart
            let end = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? todayStart
            return PeriodScope(start: start, end: end,
                               labelZh: "去年", labelEn: "Last year",
                               labelLowerEn: "last year")
        }
        if query.contains("今年") || query.contains("本年")
            || query.contains("this year") {
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? todayStart
            return PeriodScope(start: start, end: tomorrowStart,
                               labelZh: "今年", labelEn: "This year",
                               labelLowerEn: "this year")
        }
        // Overnight round115 fuzz2：「明年／下年」同理。
        if query.contains("明年") || query.contains("下年")
            || query.contains("next year") {
            let start = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) ?? todayStart
            let end = calendar.date(from: DateComponents(year: year + 2, month: 1, day: 1)) ?? todayStart
            return PeriodScope(start: start, end: end,
                               labelZh: "明年", labelEn: "Next year",
                               labelLowerEn: "next year")
        }
        return nil
    }

    /// Round6：通用結餘問題（「我戶口結餘幾多」「結餘幾多」）。
    /// 回傳 (isGeneric, unknownName)：明講咗一個認唔到嘅戶口名
    /// （「恒生結餘幾多」但冇呢個戶口）就回 unknownName，
    /// 唔好攞淨資產冒充嗰個戶口嘅結餘。
    private static func genericBalanceQuestion(
        _ query: String
    ) -> (isGeneric: Bool, unknownName: String?) {
        // 預算／還款／轉戶唔係問戶口結餘，交返各自嘅分支。
        if query.contains("預算") || containsEnglish(query, "budget")
            || query.contains("還款") || query.contains("轉戶")
            || query.contains("貸款") {
            return (false, nil)
        }
        if query.contains("my balance") || query.contains("account balance")
            || query.contains("total balance") || query.contains("balance in total")
            // Overnight round86 fuzz4：英文通用結餘問法。
            || query.contains("how much money do i have")
            || query.contains("how much money have i got")
            // Overnight round98 fuzz5：粵語通用結餘問法
            // 「我仲有幾多錢／剩返幾多錢」以前唔入結餘
            // 分支，跌入今個月總支出答非所問（預算／
            // 還款上面已經擋咗，戶口名分支排喺前面）。
            || query.contains("仲有幾多錢")
            || query.contains("仲剩幾多錢")
            || query.contains("剩返幾多錢")
            || query.contains("荷包仲有幾多") {
            return (true, nil)
        }
        for word in ["結餘", "餘額"] where query.contains(word) {
            guard let range = query.range(of: word) else { continue }
            var prefix = String(query[..<range.lowerBound])
            for filler in ["請問", "想知", "而家", "依家", "目前", "我嘅", "我的",
                           "我", "戶口", "賬戶", "帳戶", "賬號", "帳號", "總"] {
                prefix = prefix.replacingOccurrences(of: filler, with: "")
            }
            prefix = prefix.trimmingCharacters(
                in: CharacterSet.whitespacesAndNewlines
                    .union(CharacterSet(charactersIn: "？?。，,：:")))
            if prefix.isEmpty { return (true, nil) }
            return (false, prefix)
        }
        return (false, nil)
    }

    /// v4.1.7：判斷問題係唔係記帳問題（用嚟決定 Gemini 提示模式同數字驗證）。
    /// 條件同 answer() 嘅分支一致，另外加通用記帳意圖關鍵字；
    /// 「今日」單獨唔計（例如「今日天氣點」唔係記帳問題）。
    static func isLedgerQuestion(question: String) -> Bool {
        // Overnight round25：問題長度封頂先做關鍵字／regex
        // 掃描——貼上幾萬字以前成段逐個關鍵字掃，UI 窒。
        // 正常問題遠短過 2000 字，行為不變。
        // Overnight round74：正規化（零寬／全形／scalar）。
        let query = normalizedQuery(question)
        if isComparisonQuestion(query) { return true }
        if isNetAssetsQuestion(query) { return true }
        // Round10：戶口結餘／欠款問題係記帳問題（自訂戶口名呢度認唔到，
        // 但 preset／英文別名＋結餘字眼已經覆蓋大部分）。
        if matchedAccountBalanceQuestion(query, transactions: []) != nil { return true }
        // Round6：通用／未知戶口結餘都係記帳問題，唔好俾公開
        // 用戶嗰邊當無關問題拒絕、或者俾 Gemini 一般模式亂答。
        if query.contains("結餘") || query.contains("餘額")
            || containsEnglish(query, "balance")
            || query.contains("how much money do i have")
            || query.contains("how much money have i got") { return true }
        if query.contains("邊日") || query.contains("which day") { return true }
        // Overnight round38：還款／欠款問題（「還款日幾時」
        // 「我欠幾多錢」「卡數幾多」）以前冇戶口名就唔算
        // 記帳問題，跌入一般模式——Gemini 冇摘要、冇數字
        // 驗證咁答還款數字，未解鎖就俾人當無關問題拒絕。
        // 摘要入面有卡結欠／還款日，入記帳模式先答得準。
        if query.contains("還款") || query.contains("欠款")
            || query.contains("欠幾多") || query.contains("卡數")
            || query.contains("還卡") || query.contains("找卡數")
            || query.contains("how much do i owe")
            || query.contains("payment due")
            || query.contains("due date") { return true }
        if isSubscriptionQuestion(query) { return true }
        if isPendingQuestion(query) { return true }
        if isBudgetQuestion(query) { return true }
        if isBiggestQuestion(query) { return true }
        if isTopCategoryQuestion(query) { return true }
        if isIncomeQuestion(query) { return true }
        if isSavingsQuestion(query) { return true }
        if isMerchantQuestion(query) { return true }
        if matchedTopicQuestion(in: query) != nil { return true }
        if matchedCategory(in: query) != nil { return true }
        if matchedCustomCategory(in: query) != nil { return true }
        // 通用記帳意圖：問支出／消費／使錢（例如「今個月使咗幾多」）。
        if query.contains("使咗幾多") || query.contains("使幾多") || query.contains("用咗幾多") || query.contains("洗咗幾多") || query.contains("花咗幾多") || query.contains("支出") || query.contains("消費") || query.contains("帳目") || query.contains("ledger") { return true }
        // Overnight round86 fuzz4：「今個月開支幾多／花費
        // 幾多／記帳」以前冇月份＋使／花組合就唔算記帳
        // 問題，未解鎖俾人當無關拒絕。
        if query.contains("開支") || query.contains("花費")
            || query.contains("記帳") || query.contains("記賬") {
            return true
        }
        // Overnight round98 fuzz5：粵語／英文俚語意圖
        // 「今個月洗大咗幾多／我仲有幾多錢／how much
        // did i blow」以前唔算記帳問題，未解鎖俾人當
        // 無關拒絕、解鎖就入一般模式冇數字驗證。
        if query.contains("洗大") || query.contains("使大")
            || query.contains("仲有幾多錢")
            || query.contains("仲剩幾多錢")
            || query.contains("剩返幾多錢")
            || query.contains("how much did i blow")
            || query.contains("how much have i blown") {
            return true
        }
        if containsAnyEnglish(query, ["spend", "spent", "spending", "expense"]) { return true }
        // v4.1.8：今個月／呢個月／本月 × 使咗／用咗／洗咗／花咗 × 幾多。
        if (query.contains("今個月") || query.contains("呢個月") || query.contains("本月")) && (query.contains("使") || query.contains("用") || query.contains("洗") || query.contains("花")) && query.contains("幾多") { return true }
        if isTodayQuestion(query) && (query.contains("使") || query.contains("洗") || query.contains("支出") || query.contains("消費") || containsAnyEnglish(query, ["spend", "spent", "expense"])) { return true }
        // Round6：尋日／星期／年 × 使錢意圖都係記帳問題。
        let mentionsPeriod = query.contains("尋日") || query.contains("昨日")
            || query.contains("前日")
            || query.contains("昨天") || containsEnglish(query, "yesterday")
            || query.contains("星期") || query.contains("今週") || query.contains("上週")
            || query.contains("本週") || query.contains("今年") || query.contains("去年")
            || query.contains("this week") || query.contains("last week")
            || query.contains("this year") || query.contains("last year")
        if mentionsPeriod && (query.contains("使") || query.contains("洗")
            || query.contains("用咗") || query.contains("花咗")
            || query.contains("支出") || query.contains("消費")
            || query.contains("收入") || query.contains("幾多")
            || containsAnyEnglish(query, ["spend", "spent", "expense", "income"])) {
            return true
        }
        // Overnight round74：簡體記帳問法（「这个月花了
        // 多少钱／余额多少／待确认几笔」）以前認唔到，
        // 跌入一般模式冇摘要冇數字驗證，或者俾公開
        // 用戶當無關問題拒絕。入記帳模式先至答得準；
        // 本機答案分支未逐句認簡體，靠摘要＋驗證兜底。
        if query.contains("多少钱") || query.contains("花了多少")
            || query.contains("用了多少") || query.contains("消费了")
            || query.contains("这个月") || query.contains("上个月")
            || query.contains("余额") || query.contains("还款")
            || query.contains("预算") || query.contains("待确认")
            || query.contains("订阅") || query.contains("餐饮")
            || query.contains("购物") || query.contains("娱乐")
            || query.contains("医疗") || query.contains("杂费")
            || query.contains("记账") || query.contains("账目")
            || query.contains("欠了多少") || query.contains("信用卡欠") {
            return true
        }
        return false
    }

    /// Round 5：`now` 可注入，俾測試用固定日期（預設而家，caller 唔使改）。
    static func answer(question: String, transactions: [LedgerTransaction], now: Date = Date()) -> String {
        // Overnight round74：同 isLedgerQuestion 同一把
        // 正規化尺，零寬／全形問題唔好跌入總額分支。
        let query = normalizedQuery(question)
        let en = AppLanguage.isEnglish
        // Overnight round107 final fuzz：「前個月」以前
        // monthOffset 跌 0，答咗今個月數標籤都錯。
        // Overnight round111 final fuzz：「上上個月」含
        // 「上個月」子串，以前 offset -1 答咗上個月數。
        // Overnight round115 fuzz2：「下個月」以前
        // offset 跌 0 答咗今個月數。
        let monthOffset = query.contains("前個月")
            || query.contains("上上個月")
            || query.contains("month before last") ? -2
            : (query.contains("上個月") || query.contains("last month") ? -1
               : (query.contains("下個月")
                  || query.contains("next month") ? 1 : 0))
        let month = LedgerFormat.month(byAdding: monthOffset, to: now)
        let monthLabel = monthOffset == 0 ? (en ? "This month" : "今個月")
            : (monthOffset == -1 ? (en ? "Last month" : "上個月")
               : (monthOffset == 1 ? (en ? "Next month" : "下個月")
                  : (en ? "Month before last" : "前個月")))
        let monthLabelLower = monthOffset == 0 ? (en ? "this month" : "今個月")
            : (monthOffset == -1 ? (en ? "last month" : "上個月")
               : (monthOffset == 1 ? (en ? "next month" : "下個月")
                  : (en ? "the month before last" : "前個月")))
        let confirmed = LedgerStats.confirmed(transactions, in: month)
        // 轉賬唔計入支出／收入；八達通增值類交易（merchant 含 Octopus / 八達通 + direction transfer）
        // 亦係轉賬，已經喺呢度一併過濾。退款係收入方向：唔扣支出總額，入收入。
        let spending = confirmed.filter { $0.direction != .transfer }
        let expense = LedgerStats.total(spending, direction: .expense)
        let income = LedgerStats.total(spending, direction: .income)
        // Round 5：提到「今日」就將分類／商戶／最大一筆／分類排行收窄到今日，
        // 而且要有上界——聽日（未來日期）嘅交易唔可以當今日支出。
        // Round6：尋日／今個星期／上個星期／今年／去年一樣收窄，
        // 範圍可以跨月，所以由全部交易篩，唔可以淨係喺今個月
        // 嗰池入面篩（月初問尋日／上星期會漏咗上個月嗰幾日）。
        let period = explicitPeriod(in: query, now: now)
        let scopedConfirmed: [LedgerTransaction]
        if let period = period {
            scopedConfirmed = transactions.filter {
                $0.status == .confirmed && !$0.isTrashed
                    && $0.createdAt >= period.start && $0.createdAt < period.end
            }
        } else {
            scopedConfirmed = confirmed
        }
        let scoped = scopedConfirmed.filter { $0.direction != .transfer }
        let scopeLabel = period.map { en ? $0.labelEn : $0.labelZh } ?? monthLabel
        let scopeLabelLower = period.map { en ? $0.labelLowerEn : $0.labelZh } ?? monthLabelLower
        let scopedExpense = LedgerStats.total(scoped, direction: .expense)
        let scopedIncome = LedgerStats.total(scoped, direction: .income)
        let asksIncome = isIncomeQuestion(query)

        // (a) 比較分支：今個月同上個月總支出對比（差幾多、升定跌幾多 %）加升得最多嘅分類。
        if isComparisonQuestion(query) {
            let thisMonth = LedgerFormat.month(byAdding: 0, to: now)
            let lastMonth = LedgerFormat.month(byAdding: -1, to: now)
            let current = LedgerStats.confirmed(transactions, in: thisMonth).filter { $0.direction != .transfer }
            let previous = LedgerStats.confirmed(transactions, in: lastMonth).filter { $0.direction != .transfer }
            let currentExpense = LedgerStats.total(current, direction: .expense)
            let previousExpense = LedgerStats.total(previous, direction: .expense)
            let diff = FeatureStore.saturatingSubtractMinor(currentExpense, previousExpense)
            var answer: String
            if diff > 0 && previousExpense > 0 {
                // Round6：隱藏結餘嗰陣百分比都要遮（同統計頁一致），
                // 唔係金額遮咗、升跌幅照樣洩露相對金額。
                let percentText = FeatureStore.hideBalances ? "****"
                    : String(format: "%.1f", Double(diff) / Double(previousExpense) * 100.0)
                if en {
                    answer = "This month's spending is " + FeatureStore.maskedBalanceText(currentExpense) + ", last month's was " + FeatureStore.maskedBalanceText(previousExpense) + " — up " + FeatureStore.maskedBalanceText(diff) + " (+" + percentText + "%)."
                } else {
                    answer = "今個月支出 " + FeatureStore.maskedBalanceText(currentExpense) + "，上個月 " + FeatureStore.maskedBalanceText(previousExpense) + "，多咗 " + FeatureStore.maskedBalanceText(diff) + "（升咗 " + percentText + "%）。"
                }
            } else if diff > 0 {
                // Round 5：上個月冇支出，百分比冇意義，唔好答「+0.0%」。
                if en {
                    answer = "This month's spending is " + FeatureStore.maskedBalanceText(currentExpense) + ", and there was no spending last month — up " + FeatureStore.maskedBalanceText(diff) + "."
                } else {
                    answer = "今個月支出 " + FeatureStore.maskedBalanceText(currentExpense) + "，上個月未有支出，多咗 " + FeatureStore.maskedBalanceText(diff) + "。"
                }
            } else if diff < 0 {
                let percentText = FeatureStore.hideBalances ? "****"
                    : String(format: "%.1f", Double(FeatureStore.saturatingSubtractMinor(0, diff)) / Double(previousExpense) * 100.0)
                if en {
                    answer = "This month's spending is " + FeatureStore.maskedBalanceText(currentExpense) + ", last month's was " + FeatureStore.maskedBalanceText(previousExpense) + " — down " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(0, diff)) + " (-" + percentText + "%)."
                } else {
                    answer = "今個月支出 " + FeatureStore.maskedBalanceText(currentExpense) + "，上個月 " + FeatureStore.maskedBalanceText(previousExpense) + "，少咗 " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(0, diff)) + "（跌咗 " + percentText + "%）。"
                }
            } else {
                if en {
                    answer = "This month's spending is " + FeatureStore.maskedBalanceText(currentExpense) + ", the same as last month."
                } else {
                    answer = "今個月支出 " + FeatureStore.maskedBalanceText(currentExpense) + "，同上個月一樣。"
                }
            }
            let currentTotals = LedgerStats.categoryTotals(current, direction: .expense)
            let previousTotals = LedgerStats.categoryTotals(previous, direction: .expense)
            var topIncrease: (category: ExpenseCategory, increase: Int)? = nil
            for item in currentTotals {
                let previousTotal = previousTotals.first { $0.category == item.category }?.total ?? 0
                let increase = FeatureStore.saturatingSubtractMinor(item.total, previousTotal)
                if increase > 0 && (topIncrease == nil || increase > topIncrease!.increase) {
                    topIncrease = (category: item.category, increase: increase)
                }
            }
            if let top = topIncrease {
                if en {
                    answer += " The category up most is \"" + top.category.localizedLabel + "\", up " + FeatureStore.maskedBalanceText(top.increase) + " vs last month."
                } else {
                    answer += "升得最多嘅分類係「" + top.category.rawValue + "」，比上個月多咗 " + FeatureStore.maskedBalanceText(top.increase) + "。"
                }
            }
            return answer
        }

        // (b) 淨資產／戶口結餘：Round10 改用 AccountBalanceCalculator，
        // 同戶口頁／AI 摘要完全同一套（期初戶口、別名合併、未指定
        // 目的地轉賬照扣來源）。以前呢度自己加總，轉賬一律當淨額零，
        // 同戶口頁可以差一筆轉出外部嘅錢。
        if isNetAssetsQuestion(query) {
            let balances = AccountBalanceCalculator.balances(transactions: transactions, referenceDate: now)
            // Round158 fuzz：同戶口頁 totals() 一把尺（未飽和
            // Double 加總），唔好飽和逐個加次序依賴。
            let balanceTotals = AccountBalanceCalculator.totals(
                balances: balances)
            let netAssets = balanceTotals.netMinor
            if query.contains("總資產") || query.contains("total assets") {
                let assets = balanceTotals.assetsMinor
                let liabilities = balanceTotals.liabilitiesMinor
                if en {
                    return "Total assets " + FeatureStore.maskedBalanceText(assets)
                        + ", liabilities " + FeatureStore.maskedBalanceText(liabilities)
                        + ", net assets " + FeatureStore.maskedBalanceText(netAssets) + "."
                }
                return "總資產 " + FeatureStore.maskedBalanceText(assets)
                    + "，負債 " + FeatureStore.maskedBalanceText(liabilities)
                    + "，淨資產 " + FeatureStore.maskedBalanceText(netAssets) + "。"
            }
            if en {
                return "Your net assets are " + FeatureStore.maskedBalanceText(netAssets) + " (opening balances plus confirmed transactions)."
            }
            return "你嘅淨資產係 " + FeatureStore.maskedBalanceText(netAssets) + "（期初結餘加已確認交易推算）。"
        }
        if let account = matchedAccountBalanceQuestion(query, transactions: transactions) {
            // Overnight round85：按身份查，唔好用顯示名查表
            // （匯豐銀行查唔到 HSBC 顯示行回 0）。
            let balance = AccountBalanceCalculator.balanceMinor(
                forAccount: account, transactions: transactions,
                referenceDate: now)
            let displayName = en ? DisplayNames.localized(account) : account
            if balance < 0 {
                if en {
                    return displayName + " balance is " + FeatureStore.maskedBalanceText(balance)
                        + " — you owe " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(0, balance)) + "."
                }
                return displayName + "結餘 " + FeatureStore.maskedBalanceText(balance)
                    + "，即係欠款 " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(0, balance)) + "。"
            }
            if en {
                return displayName + " balance is " + FeatureStore.maskedBalanceText(balance) + "."
            }
            return displayName + "結餘 " + FeatureStore.maskedBalanceText(balance) + "。"
        }

        // (b2) Round6 通用結餘：「我戶口結餘幾多」答淨資產；
        // 明講認唔到嘅戶口名就照直講冇呢個戶口，唔好攞今個月
        // 支出／淨資產冒充。以前呢啲問題跌入今個月總額分支。
        let genericBalance = genericBalanceQuestion(query)
        if genericBalance.isGeneric || genericBalance.unknownName != nil {
            if let unknown = genericBalance.unknownName {
                if en {
                    return "I don't have an account named \"" + unknown + "\" in your ledger, so I can't tell its balance. Ask me for your net assets, or check the account name in Accounts."
                }
                return "帳目入面冇「" + unknown + "」呢個戶口，答唔到佢嘅結餘。你可以問我淨資產，或者喺戶口頁核對戶口名。"
            }
            let balances = AccountBalanceCalculator.balances(transactions: transactions, referenceDate: now)
            let balanceTotals = AccountBalanceCalculator.totals(
                balances: balances)
            let netAssets = balanceTotals.netMinor
            let liabilities = balanceTotals.liabilitiesMinor
            if en {
                return "Your total balance (net assets) is " + FeatureStore.maskedBalanceText(netAssets)
                    + (liabilities > 0 ? ", with liabilities of " + FeatureStore.maskedBalanceText(liabilities) : "") + "."
            }
            return "你嘅總結餘（淨資產）係 " + FeatureStore.maskedBalanceText(netAssets)
                + (liabilities > 0 ? "，其中負債 " + FeatureStore.maskedBalanceText(liabilities) : "") + "。"
        }

        // (b3) Overnight round38 還款／欠款：答負債總額（負結餘
        // 戶口合計，同淨資產分支同一套），還款日指去還款提醒
        // （本機問答冇卡規則到期日數據，唔作日期）。觸發要窄：
        // 「今年還卡數開支幾多」係主題總額問題，交返後面分支。
        if query.contains("還款日") || query.contains("到期日")
            || query.contains("欠幾多") || query.contains("欠款幾多")
            || query.contains("卡數幾多") || query.contains("還款幾多")
            || query.contains("幾時還")
            || query.contains("how much do i owe")
            || query.contains("payment due")
            || query.contains("due date") {
            let balances = AccountBalanceCalculator.balances(
                transactions: transactions, referenceDate: now)
            let liabilities = AccountBalanceCalculator.totals(
                balances: balances).liabilitiesMinor
            if en {
                return liabilities > 0
                    ? "You currently owe " + FeatureStore.maskedBalanceText(liabilities) + " in total (negative account balances). For exact due dates, check the credit card repayment reminders."
                    : "You have no outstanding balances right now. For due dates, check the credit card repayment reminders."
            }
            return liabilities > 0
                ? "你而家合共欠款 " + FeatureStore.maskedBalanceText(liabilities) + "（負結餘戶口合計）。確實還款日請睇信用卡還款提醒。"
                : "你而家冇未還結欠。還款日請睇信用卡還款提醒。"
        }

        // (b4) Overnight round130 AI guard：外幣問法
        // （「今個月使咗幾多美元」「用日圓計幾多」）以前
        // 靜靜答顯示貨幣總額，標籤冇講明唔係嗰種貨幣，
        // 用戶以為係美元數。本機唔做即時匯率換算，照直
        // 講明以顯示貨幣計，數字照俾。結餘／還款分支排
        // 喺前面，「美元戶口結餘」唔入呢度。
        let foreignCurrencyWords: [(String, String, String)] = [
            ("美元", "USD", "US dollars"), ("美金", "USD", "US dollars"),
            ("美紙", "USD", "US dollars"), ("日圓", "JPY", "Japanese yen"),
            ("日元", "JPY", "Japanese yen"), ("歐元", "EUR", "euros"),
            ("歐羅", "EUR", "euros"), ("英鎊", "GBP", "British pounds"),
            ("人民幣", "CNY", "renminbi"), ("人仔", "CNY", "renminbi"),
            ("韓元", "KRW", "Korean won"), ("泰銖", "THB", "Thai baht"),
            ("台幣", "TWD", "Taiwan dollars"),
            ("澳元", "AUD", "Australian dollars"),
            ("加元", "CAD", "Canadian dollars")
        ]
        let foreignCodes = ["USD", "JPY", "EUR", "GBP", "CNY", "KRW",
                            "THB", "TWD", "AUD", "CAD", "SGD", "MOP"]
            .filter { $0 != FeatureStore.displayCurrency }
        let askedForeign = foreignCurrencyWords.first {
            $0.1 != FeatureStore.displayCurrency && query.contains($0.0)
        } ?? foreignCodes.first {
            containsEnglish(query, $0.lowercased())
        }.map { code in
            (code, code, code)
        }
        if let askedForeign = askedForeign,
           query.contains("幾多") || query.contains("how much")
            || query.contains("使") || query.contains("洗")
            || query.contains("支出") || query.contains("消費")
            || containsAnyEnglish(
                query, ["spend", "spent", "spending", "expense"]) {
            let direction: TransactionDirection =
                asksIncome ? .income : .expense
            let category = matchedCategory(in: query)
            let pool = scoped.filter {
                $0.direction == direction
                    && (category == nil || $0.category == category)
            }
            let total = pool.reduce(0) {
                FeatureStore.saturatingAddMinor(
                    $0, FeatureStore.convertedMinor(for: $1))
            }
            if en {
                return scopeLabel + " " + (direction == .income
                        ? "income" : "spending")
                    + (category.map {
                        " on \"" + $0.localizedLabel + "\""
                    } ?? "")
                    + " is " + FeatureStore.maskedBalanceText(total)
                    + " in your display currency ("
                    + FeatureStore.displayCurrency
                    + "). I can't convert it to " + askedForeign.2
                    + " on-device, so this is not a "
                    + askedForeign.1 + " figure."
            }
            return scopeLabel + (category.map {
                    "「" + $0.rawValue + "」"
                } ?? "")
                + (direction == .income ? "收入 " : "支出 ")
                + FeatureStore.maskedBalanceText(total)
                + "，呢個係以顯示貨幣（" + FeatureStore.displayCurrency
                + "）計嘅數，本機唔識換算做" + askedForeign.0
                + "，唔好當係" + askedForeign.1 + "金額。"
        }

        // (c) 待確認：Round 5 修正——垃圾桶入面嘅待確認唔計（以前會計埋）。
        // 放喺今日／分類分支之前，「今日有幾多待確認」唔好答咗今日支出。
        if isPendingQuestion(query) {
            let pending = transactions.filter { $0.status == .pending && !$0.isTrashed }.count
            if en {
                return "You have " + String(pending) + " pending transactions."
            }
            return "而家有 " + String(pending) + " 筆待確認交易。"
        }

        // (d) 預算：問剩額（包括「仲可以洗幾多」）答剩額，其餘答已用百分比。
        if isBudgetQuestion(query) {
            let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
            // Round6：NaN／inf／天文數字預算唔可以令 Int() 溢出 crash；
            // 四捨五入同 BudgetCalculator 一致（以前截尾差一仙）。
            if !(budgetHKD > 0) || !budgetHKD.isFinite {
                if en {
                    return "You haven't set a monthly budget yet. Spending " + monthLabelLower + " is " + FeatureStore.maskedBalanceText(expense) + ". You can set a budget in Ledger → Budget."
                }
                return "你未設定每月預算，" + monthLabel + "支出 " + FeatureStore.maskedBalanceText(expense) + "。可以喺帳目 → 預算設定。"
            }
            let budgetDisplayMinor = FeatureStore.budgetDisplayMinor(hkd: budgetHKD)
            if isBudgetRemainingQuestion(query) {
                let remaining = FeatureStore.saturatingSubtractMinor(budgetDisplayMinor, expense)
                if remaining >= 0 {
                    if en {
                        return "Budget remaining " + monthLabelLower + ": " + FeatureStore.maskedBalanceText(remaining) + " (budget " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + ", spent " + FeatureStore.maskedBalanceText(expense) + ")."
                    }
                    return monthLabel + "預算仲剩 " + FeatureStore.maskedBalanceText(remaining) + "（預算 " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + "，已支出 " + FeatureStore.maskedBalanceText(expense) + "）。"
                }
                if en {
                    return "You are over budget by " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(0, remaining)) + " " + monthLabelLower + " (budget " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + ", spent " + FeatureStore.maskedBalanceText(expense) + ")."
                }
                return monthLabel + "預算已超支 " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(0, remaining)) + "（預算 " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + "，已支出 " + FeatureStore.maskedBalanceText(expense) + "）。"
            }
            let percent = budgetDisplayMinor > 0 ? Double(expense) / Double(budgetDisplayMinor) * 100.0 : 0
            let percentText = FeatureStore.hideBalances ? "****"
                : String(format: "%.1f", percent)
            if en {
                return monthLabel + " spending " + FeatureStore.maskedBalanceText(expense) + ", budget " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + ", " + percentText + "% used."
            }
            return monthLabel + "支出 " + FeatureStore.maskedBalanceText(expense) + "，預算 " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + "，已用 " + percentText + "%。"
        }

        // (e) 訂閱：每月等值總額＋今個月實際支出＋總數（Round 5 補返「訂閱總數」）。
        // 總數同總額用同一套集合：啟用中嘅支出定期規則（年費 ÷12、週費換算，
        // 停用同收入規則唔計），唔好將年費當月費。
        if isSubscriptionQuestion(query) {
            let monthlyRuleTotal = SubscriptionDueDate.monthlyTotalMinor(rules: FeatureStore.recurringRules)
            let ruleCount = FeatureStore.recurringRules.filter {
                $0.enabled && $0.isExpenseRule
                    && !SubscriptionDueDate.isHiddenAccountRule($0)
            }.count
            let subscriptionSpent = scoped
                .filter { $0.category == .subscription && $0.direction == .expense
                    && !AccountBalanceCalculator.isHiddenAccount(
                        AccountBalanceCalculator.isBlankAccountName($0.accountName)
                            ? "現金" : $0.accountName) }
                .reduce(0) {
                    FeatureStore.saturatingAddMinor($0, FeatureStore.convertedMinor(for: $1))
                }
            // Overnight round25：實際支出跟 scoped（今日／今個
            // 星期／尋日），標籤以前寫死今個月，數字同標籤唔同
            // 範圍。冇明確時間嗰陣 scopeLabel 就係今個月。
            if en {
                return "Subscriptions cost about " + FeatureStore.maskedBalanceText(monthlyRuleTotal) + " per month (recurring rules), " + String(ruleCount) + " subscriptions in total, and you have spent " + FeatureStore.maskedBalanceText(subscriptionSpent) + " on subscriptions " + scopeLabelLower + "."
            }
            return "訂閱每月約 " + FeatureStore.maskedBalanceText(monthlyRuleTotal) + "（定期規則計），共 " + String(ruleCount) + " 個訂閱，" + scopeLabel + "訂閱實際支出 " + FeatureStore.maskedBalanceText(subscriptionSpent) + "。"
        }

        // (f) 最大一筆：要喺商戶／分類分支之前判斷，「邊間商戶最大一筆」
        // 「餐飲最大一筆」都係問單筆，唔係總額。提到分類就只睇嗰個分類，
        // 提到收入／薪金就睇收入方向，提到今日就只睇今日。
        if isBiggestQuestion(query) {
            let category = matchedCategory(in: query)
            // Round15：「強積金最大一筆／交稅最大一筆」只睇嗰個主題，
            // 唔好答成個月最大一筆支出。
            let topic = matchedTopicQuestion(in: query)
                .flatMap { $0.salaryCategoryOnly ? nil : $0 }
            let direction: TransactionDirection = topic?.direction
                ?? ((asksIncome || category == .salary) ? .income : .expense)
            // Overnight round25：scoped 已剔走轉賬，轉賬主題
            // （強積金提取／還卡數）最大一筆以前永遠空池答
            // 「未有紀錄」。轉賬方向要用 scopedConfirmed。
            let biggestPool = direction == .transfer ? scopedConfirmed : scoped
            let candidates = biggestPool.filter {
                $0.direction == direction && (category == nil || $0.category == category)
                    && (topic == nil || topicMatches($0, topic: topic!))
            }
            // 同額取最早嗰筆，結果穩定，唔受 fetch 次序影響。
            let biggest = candidates.sorted {
                let left = FeatureStore.convertedMinor(for: $0)
                let right = FeatureStore.convertedMinor(for: $1)
                if left != right { return left > right }
                return $0.createdAt < $1.createdAt
            }.first
            if let biggest = biggest {
                let amount = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: biggest))
                if en {
                    return scopeLabel + "'s biggest " + (direction == .income ? "income" : direction == .transfer ? "transfer" : "expense") + " is \"" + biggest.merchant + "\" " + amount + " (" + LedgerFormat.dateTimeText(biggest.createdAt) + ")."
                }
                return scopeLabel + "最大一筆" + (direction == .income ? "收入" : direction == .transfer ? "轉賬" : "消費") + "係「" + biggest.merchant + "」" + amount + "（" + LedgerFormat.dateTimeText(biggest.createdAt) + "）。"
            }
            if en {
                return scopeLabel + " has no " + (direction == .income ? "income" : direction == .transfer ? "transfer" : "spending") + " records."
            }
            return scopeLabel + "未有" + (direction == .income ? "收入" : direction == .transfer ? "轉賬" : "支出") + "紀錄。"
        }

        // (g) 商戶：邊間使最多答第一名；問排行就列頭五名。
        // 用 MerchantRankingCalculator 共用規則：商戶名 trim 後合併
        //（「惠康 」同「惠康」同一間）、空名當未命名、同額按名排、退款唔扣支出排行。
        if isMerchantQuestion(query) {
            let category = matchedCategory(in: query)
            let direction: TransactionDirection = asksIncome ? .income : .expense
            let pool = category == nil ? scoped : scoped.filter { $0.category == category }
            let ranking = MerchantRankingCalculator.ranking(
                transactions: pool, direction: direction, limit: 5)
            if ranking.isEmpty {
                if en {
                    return scopeLabel + " has no " + (direction == .income ? "income" : "spending") + " records yet, top merchant " + FeatureStore.maskedBalanceText(0) + "."
                }
                return scopeLabel + "未有" + (direction == .income ? "收入" : "支出") + "紀錄，使最多嘅商戶支出 " + FeatureStore.maskedBalanceText(0) + "。"
            }
            if isMerchantRankingQuestion(query) {
                let lines = ranking.enumerated().map { index, entry in
                    String(index + 1) + ". " + entry.merchant + " " + FeatureStore.maskedBalanceText(entry.totalMinor)
                }
                if en {
                    return "Top merchants " + scopeLabelLower + ": " + lines.joined(separator: "; ") + "."
                }
                return scopeLabel + "商戶排行：" + lines.joined(separator: "；") + "。"
            }
            let top = ranking[0]
            if en {
                return "The merchant you " + (direction == .income ? "received most from " : "spent most on ") + scopeLabelLower + " is \"" + top.merchant + "\" " + FeatureStore.maskedBalanceText(top.totalMinor) + "."
            }
            return scopeLabel + (direction == .income ? "收入最多嘅商戶係「" : "使最多嘅商戶係「") + top.merchant + "」" + FeatureStore.maskedBalanceText(top.totalMinor) + "。"
        }

        // (h) 邊日使最多：逐日支出加總，揀最高嗰日（同額取最早嗰日）。
        if query.contains("邊日") || query.contains("which day") {
            var dailyTotals: [Date: Int] = [:]
            for transaction in scoped where transaction.direction == .expense {
                let day = Calendar.current.startOfDay(for: transaction.createdAt)
                dailyTotals[day] = FeatureStore.saturatingAddMinor(
                    dailyTotals[day, default: 0],
                    FeatureStore.convertedMinor(for: transaction))
            }
            let topDay = dailyTotals.sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.key < $1.key
            }.first
            if let topDay = topDay {
                if en {
                    return "Your highest-spending day " + scopeLabelLower + " was " + LedgerFormat.dateTimeText(topDay.key) + ", " + FeatureStore.maskedBalanceText(topDay.value) + "."
                }
                return scopeLabel + "使最多嗰日係 " + LedgerFormat.dateTimeText(topDay.key) + "，支出 " + FeatureStore.maskedBalanceText(topDay.value) + "。"
            }
            if en {
                return scopeLabel + " has no spending records yet, highest day " + FeatureStore.maskedBalanceText(0) + "."
            }
            return scopeLabel + "未有支出紀錄，使最多嗰日支出 " + FeatureStore.maskedBalanceText(0) + "。"
        }

        // (h2) Round15 稅務／強積金／差餉主題總額：問「今年」就計今年
        // （唔計未來日期），問今個月／上個月跟返月份範圍，冇講時間就
        // 跟今個月（同其他分支一致）。待確認／垃圾桶唔計，轉賬只喺
        // 主題本身係轉賬嗰陣計（Round28 強積金提取）；
        // 退稅係收入方向，唔扣交稅總額。
        if let topic = matchedTopicQuestion(in: query) {
            // Round6：明確時間範圍（尋日／星期／今年／去年）用
            // scopedConfirmed，唔再淨係識今年同今個月——以前
            // 「今個星期交稅幾多」答今個月交稅總額。
            let pool: [LedgerTransaction]
            let topicScopeZh: String
            let topicScopeEn: String
            if period != nil {
                pool = scopedConfirmed.filter {
                    topic.direction == .transfer || $0.direction != .transfer
                }
                topicScopeZh = scopeLabel
                topicScopeEn = scopeLabelLower
            } else {
                // GH343：今個月主題總額唔計未來日期交易
                // （同今年 explicitPeriod 上界一致）——
                // confirmed(in: month) 包埋月內未來日子，
                // 「今個月副業收入／捐款幾多」會多計一筆
                // 未到嘅錢。上個月全月已過，照計全月；
                // 通用今個月總額／預算包未來嘅既有規格
                // 唔受影響，呢度只收窄主題分支。
                let monthPool = topic.direction == .transfer
                    ? confirmed : spending
                if monthOffset == 0 {
                    let calendar = Calendar.current
                    let tomorrowStart = calendar.date(
                        byAdding: .day, value: 1,
                        to: calendar.startOfDay(for: now)) ?? now
                    pool = monthPool.filter {
                        $0.createdAt < tomorrowStart
                    }
                } else {
                    pool = monthPool
                }
                topicScopeZh = monthLabel
                topicScopeEn = monthLabelLower
            }
            let matches = pool.filter {
                $0.direction == topic.direction && topicMatches($0, topic: topic)
            }
            let total = matches.reduce(0) {
                FeatureStore.saturatingAddMinor($0, FeatureStore.convertedMinor(for: $1))
            }
            if en {
                return topicScopeEn.prefix(1).uppercased() + String(topicScopeEn.dropFirst())
                    + " " + topic.labelEn + " is "
                    + FeatureStore.maskedBalanceText(total) + ", "
                    + String(matches.count) + " transactions."
            }
            return topicScopeZh + topic.labelZh + " "
                + FeatureStore.maskedBalanceText(total) + "，共 "
                + String(matches.count) + " 筆。"
        }

        // (h3) Round6 商戶／戶口專問：「惠康使咗幾多」
        // 「信用卡使咗幾多」「how much did I spend at Wellcome」。
        // 以前一律跌入今個月總額，數字同問題完全無關。商戶名
        // 要喺交易入面出現過先認（唔作商戶）；戶口名跟結餘
        // 分支同一套候選＋別名。排行／最大一筆／結餘問題已經
        // 喺上面處理，唔入呢度；還款問題交返主題分支。
        let asksAmountIntent = query.contains("幾多") || query.contains("how much")
            || query.contains("使咗") || query.contains("洗咗")
            || query.contains("花咗") || query.contains("支出")
            || containsAnyEnglish(query, ["spend", "spent", "spending", "expense", "income"])
        if asksAmountIntent && !query.contains("還款") && !query.contains("還卡數")
            && !query.contains("增值") && !query.contains("轉賬")
            && !query.contains("轉帳") && !query.contains("top up")
            && !containsEnglish(query, "transfer") {
            let direction: TransactionDirection = asksIncome ? .income : .expense
            let category = matchedCategory(in: query)
            // 戶口候選（preset＋期初＋交易出現過＋英文別名）。
            var accountCandidates: [String] = AccountBalanceCalculator.presetAccounts
            for account in FeatureStore.openingBalances.keys {
                let name = AccountBalanceCalculator.canonicalAccountName(account)
                if !accountCandidates.contains(name) { accountCandidates.append(name) }
            }
            for transaction in transactions {
                let name = AccountBalanceCalculator.canonicalAccountName(transaction.accountName)
                if !accountCandidates.contains(name) { accountCandidates.append(name) }
            }
            let englishAliases: [(String, String)] = [
                ("octopus", "八達通"), ("credit card", "信用卡"), ("cash", "現金"),
                ("bank", "銀行"), ("wechat", "WeChat Pay"), ("alipay", "AlipayHK"),
                ("payme", "PayMe")
            ]
            var matchedAccount: String? = nil
            var matchedAccountLength = 0
            for (alias, account) in englishAliases where query.contains(alias) {
                if alias.count > matchedAccountLength {
                    matchedAccount = account
                    matchedAccountLength = alias.count
                }
            }
            // Overnight round26：戶口／商戶名同問題都經簡繁 folding
            // 先比——問「现金使咗几多」以前對唔上「現金」戶口、
            // 問「麦当劳」對唔上「麥當勞」商戶，跌入全月總額。
            let normalizedQuery = LedgerSearch.normalized(query)
            for account in accountCandidates
            where normalizedQuery.contains(LedgerSearch.normalized(account)) {
                if account.count > matchedAccountLength {
                    matchedAccount = account
                    matchedAccountLength = account.count
                }
            }
            // 商戶候選：交易入面出現過嘅商戶名（trim＋小寫合併，
            // 長名優先；未知商戶／分類名本身唔當商戶問）。
            var merchantNames: [String: String] = [:]
            for transaction in transactions where !transaction.isTrashed {
                let name = transaction.merchant
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let key = LedgerSearch.normalized(name)
                if name.count >= 2,
                   key != LedgerSearch.normalized(BankMessageParser.unknownMerchant),
                   ExpenseCategory(rawValue: name) == nil,
                   merchantNames[key] == nil {
                    merchantNames[key] = name
                }
            }
            let matchedMerchant = merchantNames
                .filter { normalizedQuery.contains($0.key) }
                .sorted { $0.key.count > $1.key.count }
                .first
            // 商戶名長過戶口名先當商戶問（「現金兌換」唔好俾
            // 「現金」戶口搶走）；同長／戶口較長就當戶口問。
            if let merchant = matchedMerchant,
               merchant.key.count > matchedAccountLength {
                let matches = scoped.filter {
                    $0.direction == direction
                        && LedgerSearch.normalized(
                            $0.merchant.trimmingCharacters(
                                in: .whitespacesAndNewlines)) == merchant.key
                        && (category == nil || $0.category == category)
                }
                let total = matches.reduce(0) {
                    FeatureStore.saturatingAddMinor($0, FeatureStore.convertedMinor(for: $1))
                }
                if en {
                    return scopeLabel + " " + (direction == .income ? "income from" : "spending at")
                        + " \"" + merchant.value + "\" is "
                        + FeatureStore.maskedBalanceText(total) + ", "
                        + String(matches.count) + " transactions."
                }
                return scopeLabel + "喺「" + merchant.value + "」"
                    + (direction == .income ? "收入 " : "支出 ")
                    + FeatureStore.maskedBalanceText(total) + "，共 "
                    + String(matches.count) + " 筆。"
            }
            if let account = matchedAccount {
                let matches = scoped.filter {
                    $0.direction == direction
                        && AccountBalanceCalculator.matchesAccount($0.accountName, account)
                        && (category == nil || $0.category == category)
                }
                let total = matches.reduce(0) {
                    FeatureStore.saturatingAddMinor($0, FeatureStore.convertedMinor(for: $1))
                }
                let displayName = en ? DisplayNames.localized(account) : account
                if en {
                    return scopeLabel + " " + (direction == .income ? "income into" : "spending on")
                        + " " + displayName + " is "
                        + FeatureStore.maskedBalanceText(total) + ", "
                        + String(matches.count) + " transactions."
                }
                return scopeLabel + "用「" + displayName + "」"
                    + (direction == .income ? "收入 " : "支出 ")
                    + FeatureStore.maskedBalanceText(total) + "，共 "
                    + String(matches.count) + " 筆。"
            }
        }

        // (h4) Overnight round130 AI guard：否定／排除分類
        // （「唔計餐飲使咗幾多」「除咗交通之外幾多」
        // "excluding dining"）以前 matchedCategory 照中，
        // 答返嗰個分類總額，意思完全相反。而家答範圍
        // 總額減嗰個分類，標籤寫明唔計邊個。
        let excludesCategory = query.contains("唔計")
            || query.contains("唔包括") || query.contains("不包括")
            || query.contains("除咗") || query.contains("除了")
            || query.contains("撇除")
            || containsAnyEnglish(
                query, ["excluding", "except", "without"])
        if excludesCategory,
           let excluded = matchedCategory(in: query) {
            let direction: TransactionDirection =
                asksIncome ? .income : .expense
            let pool = scoped.filter {
                $0.direction == direction && $0.category != excluded
            }
            let total = pool.reduce(0) {
                FeatureStore.saturatingAddMinor(
                    $0, FeatureStore.convertedMinor(for: $1))
            }
            if en {
                return scopeLabel + " " + (direction == .income
                        ? "income" : "spending")
                    + " excluding \"" + excluded.localizedLabel
                    + "\" is " + FeatureStore.maskedBalanceText(total)
                    + ", " + String(pool.count) + " transactions."
            }
            return scopeLabel + "唔計「" + excluded.rawValue + "」"
                + (direction == .income ? "收入 " : "支出 ")
                + FeatureStore.maskedBalanceText(total)
                + "，共 " + String(pool.count) + " 筆。"
        }

        // (i) 今個月／上個月總支出同義詞（冇提到分類先入呢度，提到分類由下面答；
        // 問收入就交俾收入分支，唔好俾「使」字搶走）。
        let mentionsMonth = query.contains("今個月") || query.contains("呢個月") || query.contains("本月")
            || query.contains("上個月") || query.contains("this month") || query.contains("last month")
        let mentionsSpendingVerb = query.contains("使") || query.contains("用") || query.contains("洗")
            || query.contains("花") || query.contains("支出") || query.contains("消費")
            || containsAnyEnglish(query, ["spent", "spend", "spending", "expense"])
        let asksAmount = query.contains("幾多") || query.contains("how much")
            || query.contains("支出") || query.contains("消費")
            || containsAnyEnglish(query, ["spending", "expense"])
        if mentionsMonth && mentionsSpendingVerb && asksAmount && !isTopCategoryQuestion(query)
            && !asksIncome && matchedCategory(in: query) == nil && matchedCustomCategory(in: query) == nil {
            if en {
                return monthLabel + " spending is " + FeatureStore.maskedBalanceText(expense) + ", income " + FeatureStore.maskedBalanceText(income) + "."
            }
            return monthLabel + "支出 " + FeatureStore.maskedBalanceText(expense) + "，收入 " + FeatureStore.maskedBalanceText(income) + "。"
        }

        // (j) 分類總額：薪金分類本身係收入，唔可以答「薪金支出 0」；
        // 提到收入就計嗰個分類嘅收入（例如餐飲退款）。
        if let category = matchedCategory(in: query) {
            let direction: TransactionDirection = (asksIncome || category == .salary) ? .income : .expense
            let matches = scoped.filter { $0.category == category && $0.direction == direction }
            let total = matches.reduce(0) {
                FeatureStore.saturatingAddMinor($0, FeatureStore.convertedMinor(for: $1))
            }
            if en {
                return scopeLabel + " " + (direction == .income ? "income from" : "spending on") + " \"" + category.localizedLabel + "\" is " + FeatureStore.maskedBalanceText(total) + ", " + String(matches.count) + " transactions."
            }
            return scopeLabel + "「" + category.rawValue + "」" + (direction == .income ? "收入 " : "支出 ") + FeatureStore.maskedBalanceText(total) + "，共 " + String(matches.count) + " 筆。"
        }
        if let custom = matchedCustomCategory(in: query) {
            let direction: TransactionDirection = asksIncome ? .income : .expense
            // Round16：交易自訂名 padded（還原／匯入）以前 exact
            // match 唔中清單名，問嗰個分類答 0；兩邊 trim 先比。
            let customName = LedgerSearch.normalizedCustomCategoryName(custom.name)
            let total = scoped
                .filter {
                    LedgerSearch.normalizedCustomCategoryName($0.customCategoryName)
                        == customName && $0.direction == direction
                }
                .reduce(0) {
                    FeatureStore.saturatingAddMinor($0, FeatureStore.convertedMinor(for: $1))
                }
            if en {
                return scopeLabel + " " + (direction == .income ? "income from" : "spending on") + " \"" + custom.name + "\" is " + FeatureStore.maskedBalanceText(total) + "."
            }
            return scopeLabel + "「" + custom.name + "」" + (direction == .income ? "收入 " : "支出 ") + FeatureStore.maskedBalanceText(total) + "。"
        }

        // (k) 邊度使最多：分類總額排行第一（答明係總額，同最大一筆分清楚）。
        // 英文答案用 localizedLabel，唔好漏中文分類名。
        if isTopCategoryQuestion(query) {
            let totals = LedgerStats.categoryTotals(scoped, direction: .expense)
            if let top = totals.first {
                if en {
                    return scopeLabel + " top spending category is \"" + top.category.localizedLabel + "\", total " + FeatureStore.maskedBalanceText(top.total) + "."
                }
                return scopeLabel + "使最多嘅分類係「" + top.category.rawValue + "」，" + scopeLabel + "總額 " + FeatureStore.maskedBalanceText(top.total) + "。"
            }
            if en {
                return scopeLabel + " has no spending records yet, top category " + FeatureStore.maskedBalanceText(0) + "."
            }
            return scopeLabel + "未有支出紀錄，使最多嘅分類總額 " + FeatureStore.maskedBalanceText(0) + "。"
        }

        // (l) 明確時間範圍總額（今日／尋日／星期／年；分類／
        // 商戶／最大一筆已經喺上面收窄咗範圍）。
        if period != nil && !asksIncome {
            if en {
                return scopeLabel + " spending is " + FeatureStore.maskedBalanceText(scopedExpense)
                    + ", income " + FeatureStore.maskedBalanceText(scopedIncome) + "."
            }
            return scopeLabel + "支出 " + FeatureStore.maskedBalanceText(scopedExpense)
                + "，收入 " + FeatureStore.maskedBalanceText(scopedIncome) + "。"
        }

        // (m) 收入：跟範圍（今日／今個月／上個月），連支出同結餘一齊答。
        if asksIncome {
            if en {
                return scopeLabel + " income " + FeatureStore.maskedBalanceText(scopedIncome) + ", spending " + FeatureStore.maskedBalanceText(scopedExpense) + ", balance " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(scopedIncome, scopedExpense)) + "."
            }
            return scopeLabel + "收入 " + FeatureStore.maskedBalanceText(scopedIncome) + "，支出 " + FeatureStore.maskedBalanceText(scopedExpense) + "，結餘 " + FeatureStore.maskedBalanceText(FeatureStore.saturatingSubtractMinor(scopedIncome, scopedExpense)) + "。"
        }

        // (n) 儲蓄率（跟範圍：冇講時間就今個月，講咗今年／
        // 星期就計嗰段，唔好標籤今年、數字今個月）。
        if isSavingsQuestion(query) {
            if scopedIncome <= 0 {
                if en {
                    return scopeLabel + " has no income records, so I can't calculate a savings rate."
                }
                return scopeLabel + "未有收入紀錄，計唔到儲蓄率。"
            }
            let rate = Double(FeatureStore.saturatingSubtractMinor(scopedIncome, scopedExpense)) / Double(scopedIncome) * 100.0
            let rateText = FeatureStore.hideBalances ? "****"
                : String(format: "%.1f", rate)
            if en {
                return scopeLabel + " savings rate is about " + rateText + "% (income "
                    + FeatureStore.maskedBalanceText(scopedIncome) + ", spending "
                    + FeatureStore.maskedBalanceText(scopedExpense) + ")."
            }
            return scopeLabel + "儲蓄率約 " + rateText + "%（收入 "
                + FeatureStore.maskedBalanceText(scopedIncome) + "，支出 "
                + FeatureStore.maskedBalanceText(scopedExpense) + "）。"
        }

        if en {
            return monthLabel + " spending " + FeatureStore.maskedBalanceText(expense) + ", income " + FeatureStore.maskedBalanceText(income) + ". You can ask me: how much did I spend on dining this month, where did I spend the most, how much of my budget have I used, how much did I spend today?"
        }
        return monthLabel + "支出 " + FeatureStore.maskedBalanceText(expense) + "，收入 " + FeatureStore.maskedBalanceText(income) + "。你可以問我：今個月食飯使咗幾多、邊度使最多、預算用咗幾多、今日使咗幾多。"
    }

    /// 俾 AI 摘要用嘅結構化 JSON 字串：今個月 / 上個月分類總數、商戶總數、
    /// 最近 35 筆、戶口結餘、預算使用率。轉賬唔計入支出。
    /// 最近 35 筆只含日期 / 分類 / 商戶 / 金額 / 狀態，唔含 rawMessage、
    /// 卡尾號、姓名。Round12：最近清單含待確認交易，必須標明 status，
    /// 唔可以俾 AI 當已確認入帳（月總數同結餘都只計已確認）。
    static func aiSummaryJSON(transactions: [LedgerTransaction],
                              referenceDate: Date = Date()) -> String {
        let thisMonth = LedgerFormat.month(byAdding: 0, to: referenceDate)
        let lastMonth = LedgerFormat.month(byAdding: -1, to: referenceDate)
        let thisMonthSummary = monthSummary(transactions: transactions, month: thisMonth)
        let lastMonthSummary = monthSummary(transactions: transactions, month: lastMonth)

        let isoFormatter = ISO8601DateFormatter()
        let recent = transactions
            .filter { !$0.isTrashed }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(35)
            .map { transaction -> [String: Any] in
                return [
                    "date": isoFormatter.string(from: transaction.createdAt),
                    // Round16：全空格自訂名以前俾 AI 摘要空白分類。
                    // Overnight round130 AI guard：商戶／分類名
                    // 嚟自銀行訊息 raw，以前原封入 JSON——換行
                    // ／引號／假標題可以夾指示文字俾讀 JSON
                    // 嘅模型。用返摘要同一把消毒尺。
                    "category": AISummaryContextBuilder.sanitizedName(
                        transaction.displayedCategoryName),
                    "merchant": AISummaryContextBuilder.sanitizedName(
                        transaction.merchant),
                    "amountMinor": transaction.amountMinor,
                    "currencyCode": transaction.currencyCode,
                    "direction": transaction.directionRaw,
                    "status": transaction.statusRaw
                ]
            }

        // Round10：同戶口頁／LocalAI 共用 AccountBalanceCalculator。
        let balances = AccountBalanceCalculator.balanceMap(transactions: transactions, referenceDate: referenceDate)

        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        // Round6：同預算分支一致——NaN／inf 當未設定，唔好 crash。
        let budgetMinor = FeatureStore.budgetMinor(hkd: budgetHKD)
        let thisExpense = thisMonthSummary["expenseMinor"] as? Int ?? 0
        // v4.1.6：thisExpense 係顯示貨幣，budgetMinor 係 HKD，要先換算做顯示貨幣先計比率。
        let budgetDisplayMinor = FeatureStore.convertedMinor(amountMinor: budgetMinor, currencyCode: "HKD")
        let budgetUsageRate: Double = budgetDisplayMinor > 0 ? Double(thisExpense) / Double(budgetDisplayMinor) : 0

        let summary: [String: Any] = [
            "thisMonth": thisMonthSummary,
            "lastMonth": lastMonthSummary,
            "recentTransactions": Array(recent),
            "accountBalances": balances,
            "budgetMinor": budgetMinor,
            "budgetUsageRate": budgetUsageRate
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    private static func monthSummary(transactions: [LedgerTransaction], month: Date) -> [String: Any] {
        let confirmed = LedgerStats.confirmed(transactions, in: month)
        // 轉賬唔計入支出；八達通增值（direction transfer）亦已排除。
        let spending = confirmed.filter { $0.direction != .transfer }
        var categoryTotals: [[String: Any]] = []
        for item in LedgerStats.categoryTotals(spending, direction: .expense) {
            categoryTotals.append(["category": item.category.rawValue, "totalMinor": item.total])
        }
        // Round 8：用共用 MerchantRankingCalculator（換算顯示貨幣、trim＋
        // 大小寫合併、同額定序），同統計頁／AI 排行一致。
        var merchantTotals: [[String: Any]] = []
        for entry in MerchantRankingCalculator.ranking(
            transactions: spending, direction: .expense, limit: Int.max) {
            // Overnight round130 AI guard：同上，商戶名
            // 入 AI JSON 前消毒。
            merchantTotals.append([
                "merchant": AISummaryContextBuilder.sanitizedName(
                    entry.merchant),
                "totalMinor": entry.totalMinor])
        }
        return [
            "month": LedgerFormat.monthKey(month),
            "expenseMinor": LedgerStats.total(spending, direction: .expense),
            "incomeMinor": LedgerStats.total(spending, direction: .income),
            "categoryTotals": categoryTotals,
            "merchantTotals": merchantTotals
        ]
    }
}

// MARK: - Apple Watch 同步（iPhone 端）

/// Round18：Watch 快速記帳 payload 純解析（可測）。
/// 以前 phone 端寫死 HKD：Watch 顯示貨幣係 JPY／KRW 嗰陣，
/// 用家照畫面貨幣入 1000，入帳變 HKD 1,000.00，差成廿倍。
/// 而家 Watch 傳返貨幣，phone 只收顯示貨幣清單入面嘅代碼，
/// 其他（舊版 Watch 冇傳、損壞 payload）一律當 HKD。
/// 金額要有上限、商戶要 trim＋截長、每筆要有 ID 做 fingerprint
/// 防重（傳送失敗重試唔會入兩筆）。
struct WatchExpensePayload: Equatable {
    var amountMinor: Int
    var currencyCode: String
    var merchant: String
    var fingerprint: String

    /// Round71 fuzz4：以前寫死顯示貨幣 picker 嗰 9 種——
    /// 但備份還原可以將顯示貨幣寫做後備匯率表入面任何一種
    /// （AUD／SGD／VND…，apply() 白名單跟匯率表），Watch
    /// 畫面照出嗰種貨幣俾用家入數，傳返嚟 phone 靜靜當
    /// HKD 入帳，金額成倍錯。白名單跟後備匯率表同步
    /// （有匯率先收；XXX 嗰啲冇匯率照舊跌 HKD）。
    static let supportedCurrencies: Set<String> =
        Set(FeatureStore.fallbackExchangeRates.keys)
    /// minor units 上限（HKD 約一億、JPY／KRW 約一百億），
    /// 擋損壞 payload 令之後加總溢出。
    static let maxAmountMinor = 9_999_999_999

    static func parse(_ payload: [String: Any]) -> WatchExpensePayload? {
        // Round43 fuzz：WCSession payload 係 plist 型別，Bool
        // 到 phone 係 NSNumber(bool)，`as? Int` 會成功 cast
        // 做 1——損壞／偽造 payload 傳 true 就入到一仙支出。
        // Round55 fuzz3：實測 Double 68.0／Float／
        // NSDecimalNumber 嘅 `as? Int` 一樣成功 cast（得
        // 68.5 先 nil），round43 以為 Double cast 唔到係
        // 錯嘅。而家 objCType 白名單只收整數型別（Watch
        // 傳 Int 係 "q"；"c" 係 Bool／Int8 一律拒），
        // Double／Float／Decimal／Bool 全部拒，唔靜靜
        // 將浮點金額截做整數入帳。
        if let number = payload["watchExpenseMinor"] as? NSNumber {
            let integerTypes: Set<String> = [
                "s", "i", "l", "q", "S", "I", "L", "Q"
            ]
            guard integerTypes.contains(
                String(cString: number.objCType)) else { return nil }
        }
        guard let amountMinor = payload["watchExpenseMinor"] as? Int,
              amountMinor > 0, amountMinor <= maxAmountMinor else { return nil }
        // Round95 fuzz6：貨幣欄存在但型別唔啱（數字／
        // Bool）以前 as? String 失敗靜靜當 HKD——Watch
        // 畫面係 JPY 嗰陣金額差成廿倍。缺欄（舊版）先
        // 當 HKD；型別錯成份拒，Watch 保留金額重試。
        if let currencyValue = payload["watchCurrency"],
           !(currencyValue is String) {
            return nil
        }
        // Round55 fuzz3：貨幣變體（全形「ＪＰＹ」／零寬夾雜）
        // 以前認唔到靜靜當 HKD 入帳，金額差成廿倍；用
        // CurrencyMinorUnits.normalizedCode 同全 app 同一把尺。
        // Round155：貨幣欄有值但認唔到（損壞／偽造
        // payload 寫「JPX」）以前靜靜當 HKD——Watch
        // 畫面照 JPY 入數，入帳變 HKD 差成廿倍，同上面
        // 型別錯成份拒同一道理。缺欄／空字串（舊版）
        // 先當 HKD；有值認唔到回 nil，Watch 保留金額。
        // Round163：貨幣欄存在但淨係空白／零寬（損壞
        // payload）以前正規化變空、跌返 HKD 靜靜入帳——
        // Watch 畫面係 JPY 嗰陣金額差成廿倍，同「JPX」
        // 認唔到成份拒同一道理。缺欄／真空字串（舊版）
        // 先當 HKD。
        let rawCurrencyText = payload["watchCurrency"] as? String
        let rawCurrency = CurrencyMinorUnits.normalizedCode(
            rawCurrencyText ?? "HKD")
        if let rawCurrencyText, !rawCurrencyText.isEmpty,
           rawCurrency.isEmpty {
            return nil
        }
        // Round179：Watch 貨幣符號寫法（"HK$"／"¥"／
        // "€"／"S$"／「港幣」，其他工具轉手／顯示貨幣
        // 寫成符號）以前 normalizedCode 認唔到做代碼，
        // 成份 payload 拒絕、Watch 金額入唔到帳；月結
        // 單／Ching／備份一早認符號。代碼認唔到先經
        // Ching 正規化再查白名單；真未知（"JPX"）照舊
        // 成份拒，唔靜靜當 HKD。
        let symbolCurrency = ChingCSVImporter
            .normalizedCurrencyCode(rawCurrencyText ?? "")
        let resolvedCurrency = supportedCurrencies
            .contains(rawCurrency)
            ? rawCurrency : symbolCurrency
        if !rawCurrency.isEmpty,
           !supportedCurrencies.contains(resolvedCurrency) {
            return nil
        }
        let currencyCode = supportedCurrencies.contains(resolvedCurrency) ? resolvedCurrency : "HKD"
        // Round155：商戶欄存在但型別唔啱（數字／Bool）
        // 以前 as? String 失敗靜靜用「Apple Watch」入帳，
        // 同貨幣型別錯成份拒唔一致；缺欄先用預設名。
        if let merchantValue = payload["watchMerchant"],
           !(merchantValue is String) {
            return nil
        }
        // Round55 fuzz3：淨不可見商戶以前原樣入帳（睇唔到
        // 名嘅待確認），夾換行／雙向控制亦原樣存；同通知
        // 顯示名同一把清洗，實質空白用返 "Apple Watch"。
        // Round167：商戶封頂 60 以前令頭 60 字相同、
        // 之後先唔同嘅兩個商戶（同 ID 碰撞／改名重試）
        // 截到一模一樣，isRetryMatch 當真重試回
        // duplicate，第二筆靜靜唔見。封頂跟匯入商戶
        // 上限 500，正常 Watch 商戶名遠低過，防重
        // 身份唔再俾截斷食走尾段。
        let sanitizedMerchant = NotificationHelper
            .sanitizedDisplayName(
                payload["watchMerchant"] as? String ?? "")
        let merchant = sanitizedMerchant
            .map { String($0.prefix(500)) } ?? "Apple Watch"
        // Round55 fuzz3：ID 夾零寬／全形（複製貼上常見）
        // 以前驗證失敗，每次重試都俾新 UUID 做 fingerprint，
        // phone 防重失效、同一筆入兩次。而家先剝不可見＋
        // 全形摺疊，同一 ID 每次砌出同一 fingerprint。
        let rawID = LedgerSearch.strippingInvisibleFormatCharacters(
            payload["watchExpenseID"] as? String ?? "")
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let validID = !rawID.isEmpty && rawID.count <= 64
            && rawID.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        // Round175：Watch ID 係 UUID 變體寫法（"{...}"／
        // "urn:uuid:..."／連字號前後夾空格，複製貼上／
        // 其他工具轉手常見）以前 validID 唔過，行穩定
        // hash 砌另一條 fingerprint——同一筆重試換個
        // 寫法就入第二筆，防重失效（同 Round71 UUID
        // 大小寫變體同一類）。認得係 UUID 變體就
        // canonical 做大階 uuidString，同正常寫法同一
        // fingerprint；非 UUID 變體照舊行 hash。
        let uuidVariantID: String? = {
            var text = rawID
            if text.lowercased().hasPrefix("urn:uuid:") {
                text = String(text.dropFirst("urn:uuid:".count))
            }
            if text.hasPrefix("{"), text.hasSuffix("}") {
                text = String(text.dropFirst().dropLast())
            }
            text = text.filter { !$0.isWhitespace }
            return UUID(uuidString: text)?.uuidString
        }()
        // Round71 fuzz4：UUID 大小寫變體（全形摺疊／複製
        // 貼上變細階）以前砌出唔同 fingerprint，同一筆
        // 重試入兩次。認得係 UUID 就 canonical 做大階
        // uuidString；非 UUID ID 大小寫照舊分開（可能係
        // 真係唔同 ID）。
        // Round95 fuzz6：ID 存在但唔合格（太長／有符號／
        // 型別唔啱）以前每次俾新 UUID——回覆唔見咗重試
        // 就入第二筆，防重失效。而家用穩定 hash 砌
        // deterministic ID，同一 payload 重試對得返
        // 自己；真係冇 ID（舊版／空字串）先俾新 UUID，
        // 唔好唔同筆共用同一空 ID 互相食咗。
        let canonicalID: String
        if let uuidVariantID {
            canonicalID = uuidVariantID
        } else if validID {
            canonicalID = UUID(uuidString: rawID)?.uuidString
                ?? rawID
        } else if rawID.isEmpty,
                  payload["watchExpenseID"] == nil
                    || (payload["watchExpenseID"] as? String) == "" {
            // Round163：ID 存在但淨係空白／零寬以前同缺欄
            // 一樣每次俾新 UUID——回覆唔見咗重試就入第二
            // 筆，防重失效。真缺欄／真空字串（舊版）先俾
            // 新 UUID；空白 ID 行下面穩定 hash，同一
            // payload 重試對得返自己。
            canonicalID = UUID().uuidString
        } else {
            canonicalID = "id-" + NotificationHelper
                .stableHashHex(rawID.isEmpty
                    ? String(describing:
                        payload["watchExpenseID"] ?? "")
                    : rawID)
        }
        // Round171：商戶超過 500 字嗰陣顯示名截到 500，
        // 頭 500 字相同、尾段先唔同嘅兩個商戶（同 ID
        // 碰撞／改名重試）截完一模一樣，isRetryMatch
        // 當真重試回 duplicate，第二筆靜靜唔見（同
        // Round167 60 字截斷同一漏網，500 封頂之後
        // 仍然存在）。超長商戶嘅 fingerprint 加全名
        // 身份 hash：同一全名重試砌返同一 fingerprint
        // 照去重，尾段唔同就係另一筆入新帳；正常長度
        // fingerprint 不變，舊筆照對得返。
        var fingerprint = "watch-" + canonicalID
        if let sanitizedMerchant,
           sanitizedMerchant.count > 500 {
            fingerprint += "-m" + NotificationHelper
                .stableHashHex(LedgerSearch.identityKey(
                    sanitizedMerchant))
        }
        return WatchExpensePayload(amountMinor: amountMinor, currencyCode: currencyCode,
                                   merchant: merchant, fingerprint: fingerprint)
    }

    /// Round83 fuzz5：同一 ID 但金額／貨幣唔同嘅入帳
    /// 候選 fingerprint。以前 handle 見到同 fingerprint
    /// 就回 duplicate 成功——ID 碰撞／損壞重試帶住
    /// 唔同金額嗰筆靜靜唔見，Watch 仲清埋金額欄。
    /// 而家同額同幣先係真重試（duplicate）；唔同就
    /// 用 deterministic 衍生 fingerprint 入新一筆，
    /// 嗰筆重試又對得返自己。
    static func candidateFingerprints(
        base: String, amountMinor: Int, currencyCode: String
    ) -> [String] {
        let derived = base + "-" + String(amountMinor)
            + "-" + currencyCode.lowercased()
        return [base, derived, derived + "-2", derived + "-3"]
    }

    /// Round95 fuzz6：同 ID 同額同幣但商戶唔同嘅候選
    /// （round90 商戶身份之後嘅漏網）。以前得 base＋
    /// derived＋-2＋-3 四個位：第五個唔同商戶全部候選
    /// 俾人佔晒又唔係重試，handle 回 ok:false，Watch
    /// 保留金額點重試都入唔到。而家後面加商戶身份
    /// hash 衍生候選（舊候選次序不變，舊筆照對得返），
    /// 同一商戶重試砌返同一組、對得返自己。
    static func candidateFingerprints(
        base: String, amountMinor: Int, currencyCode: String,
        merchant: String
    ) -> [String] {
        var candidates = candidateFingerprints(
            base: base, amountMinor: amountMinor,
            currencyCode: currencyCode)
        let merchantDerived = candidates[1] + "-m"
            + NotificationHelper.stableHashHex(
                LedgerSearch.identityKey(merchant))
        candidates.append(merchantDerived)
        for suffix in 2...8 {
            candidates.append(merchantDerived + "-\(suffix)")
        }
        return candidates
    }

    /// Round90 fuzz6：同 ID 嗰筆係咪真・重試。以前淨比
    /// 金額＋貨幣——同 ID 同額但商戶唔同（ID 碰撞／Watch
    /// 改咗商戶再傳）都回 duplicate 成功，第二筆靜靜唔見。
    /// 商戶身份（identity folding，簡繁／大小寫／零寬）
    /// 都要對得上先係重試；對唔上就用衍生 fingerprint
    /// 入新一筆，重試嗰陣逐個候選對返自己商戶。
    static func isRetryMatch(
        existingAmountMinor: Int,
        existingCurrencyCode: String,
        existingMerchant: String,
        amountMinor: Int,
        currencyCode: String,
        merchant: String
    ) -> Bool {
        existingAmountMinor == amountMinor
            && CurrencyMinorUnits.normalizedCode(
                existingCurrencyCode) == currencyCode
            && LedgerSearch.identityKey(existingMerchant)
                == LedgerSearch.identityKey(merchant)
    }
}

#if canImport(WatchConnectivity)
import WatchConnectivity

final class PhoneWatchSession: NSObject, WCSessionDelegate {
    static let shared = PhoneWatchSession()

    // Round18：未啟動完成就推快照，以前直接 return 掉咗嗰份，
    // Watch 要等下一次數字變先更新（開 app 嗰陣 ContentView
    // onAppear 好多時早過 WCSession activation 完成）。
    // 而家留住最新一份，activation 完成即補推。
    private let lock = NSLock()
    private var pendingContext: [String: Any]? = nil
    private var pendingGeneration = 0

    func activate() {
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func pushSnapshot(todayExpenseMinor: Int, pendingCount: Int,
                      weekExpenseMinor: Int, monthExpenseMinor: Int,
                      budgetMinor: Int) {
        // Round8：Watch 都要跟隱藏結餘同顯示貨幣，唔可以淨係推金額
        // （以前 Watch 永遠顯示真金額，仲假設港幣兩位小數）。
        // Round18：加快照日同語言，Watch 跨午夜唔好顯示尋日支出、
        // 英文模式唔好出中文標籤。
        // Overnight round14：本週／本月／預算由 caller 顯式傳入，
        // 以前喺度偷讀 standard defaults 嘅 widget 快照值，靠
        // caller 先寫 standard 先推嘅次序先啱；重置嗰陣靠
        // clearDefaults 刪走先讀到 0。次序一變 Watch 就收到舊數。
        let context: [String: Any] = [
            "widgetTodayExpenseMinor": todayExpenseMinor,
            "widgetPendingCount": pendingCount,
            "widgetHideBalances": FeatureStore.hideBalances,
            "widgetDisplayCurrency": FeatureStore.displayCurrency,
            "widgetSnapshotDay": Calendar.current.startOfDay(for: Date()).timeIntervalSince1970,
            "widgetLanguage": AppLanguage.isEnglish ? "en" : "zh-Hant",
            "widgetWeekExpenseMinor": weekExpenseMinor,
            "widgetMonthExpenseMinor": monthExpenseMinor,
            "widgetBudgetMinor": budgetMinor
        ]
        lock.lock()
        pendingContext = context
        pendingGeneration += 1
        lock.unlock()
        flushPendingContext()
    }

    private func flushPendingContext() {
        guard WCSession.isSupported(),
              WCSession.default.activationState == .activated else { return }
        lock.lock()
        let context = pendingContext
        let generation = pendingGeneration
        lock.unlock()
        guard let context = context else { return }
        do {
            try WCSession.default.updateApplicationContext(context)
            lock.lock()
            // 推緊嗰陣有更新嘅快照入嚟就唔好清走新嗰份
            // （淨係遮罩／貨幣／語言唔同都算新一份）。
            if pendingGeneration == generation {
                pendingContext = nil
            }
            lock.unlock()
        } catch {
            // 未配對／Watch app 未裝會 throw；留住最新一份，
            // 下次 push 或者 activation 完成再試，唔好掉。
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        flushPendingContext()
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(payload: message, reply: nil)
    }

    // Round18：Watch 要等 phone 確認入咗帳先顯示成功——以前
    // sendMessage 冇 errorHandler，傳送失敗都照顯示「已傳去」，
    // 金額欄仲清埋，筆帳靜靜雞唔見咗。
    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        handle(payload: message, reply: replyHandler)
    }

    // Round20：唔好俾 delegate method 預設參數——ObjC protocol
    // witness 簽名要同 WCSessionDelegate 完全一致，預設值冇用
    // （系統呼叫嗰陣一定傳 userInfo）又增加簽名唔對風險。
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handle(payload: userInfo, reply: nil)
    }

    private func handle(payload: [String: Any], reply: (([String: Any]) -> Void)?) {
        guard let expense = WatchExpensePayload.parse(payload) else {
            reply?(["ok": false])
            return
        }
        DispatchQueue.main.async {
            let context = SharedModelContainer.shared.mainContext
            // Round18：同一 ID 重試（回覆唔見咗再撳）唔入第二筆。
            // Round83 fuzz5：同 ID 同額同幣先係重試；
            // 同 ID 唔同金額／貨幣係另一筆，用衍生
            // fingerprint 入帳（見 candidateFingerprints），
            // 唔好回 duplicate 靜靜丟棄。
            var fingerprint: String? = nil
            for candidate in WatchExpensePayload
                .candidateFingerprints(
                    base: expense.fingerprint,
                    amountMinor: expense.amountMinor,
                    currencyCode: expense.currencyCode,
                    merchant: expense.merchant) {
                let descriptor = FetchDescriptor<LedgerTransaction>(
                    predicate: #Predicate {
                        $0.fingerprint == candidate
                    }
                )
                // Round151：候選指紋 fetch 失敗唔可以當
                // 「冇呢筆」照入——以前跌做空陣列，同一 ID
                // 重試（回覆唔見咗）喺 fetch 暫時失敗嗰陣
                // 入多一筆，防重失效。讀唔到就回失敗，
                // Watch 保留金額用同一 ID 重試。
                guard let existing = try? context.fetch(descriptor)
                else {
                    reply?(["ok": false])
                    return
                }
                if existing.isEmpty {
                    fingerprint = candidate
                    break
                }
                if existing.contains(where: {
                    WatchExpensePayload.isRetryMatch(
                        existingAmountMinor: $0.amountMinor,
                        existingCurrencyCode: $0.currencyCode,
                        existingMerchant: $0.merchant,
                        amountMinor: expense.amountMinor,
                        currencyCode: expense.currencyCode,
                        merchant: expense.merchant)
                }) {
                    reply?(["ok": true, "duplicate": true])
                    return
                }
            }
            guard let fingerprint else {
                reply?(["ok": false])
                return
            }
            let transaction = LedgerTransaction(
                amountMinor: expense.amountMinor,
                currencyCode: expense.currencyCode,
                direction: .expense,
                merchant: expense.merchant,
                category: .other,
                fingerprint: fingerprint,
                source: .manual,
                status: .pending,
                accountName: AccountBalanceCalculator.defaultAccountName(),
                note: "Apple Watch 快速記帳"
            )
            transaction.ledgerName = FeatureStore.currentLedger
            context.insert(transaction)
            do {
                try context.save()
            } catch {
                context.delete(transaction)
                reply?(["ok": false])
                return
            }
            // Round18：入帳即刷新 widget／Watch 待確認數，
            // 唔使等用家開 app 先更新。（呢度已經喺 main queue）
            MainActor.assumeIsolated { WidgetSnapshot.refreshFromStore() }
            reply?(["ok": true])
        }
    }
}
#endif
