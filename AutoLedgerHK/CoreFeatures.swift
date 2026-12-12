import Foundation
import SwiftData
import UserNotifications
import Security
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
    /// 頻率：daily / weekly / monthly。
    var frequencyRaw: String = "monthly"
    /// 下次到期日（daily / weekly 用；monthly 沿用 dayOfMonth，呢個可留空）。
    var nextDate: Date? = nil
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
        if transaction.direction != .expense { return 0 }
        var rule: CardRule? = nil
        if let last4 = transaction.cardLast4, !last4.isEmpty {
            rule = FeatureStore.cardRules.first { $0.last4 == last4 && !$0.last4.isEmpty }
            if rule == nil, let accountName = FeatureStore.accountName(forCardLast4: last4) {
                rule = FeatureStore.cardRules.first { $0.name == accountName }
            }
        }
        if rule == nil {
            rule = FeatureStore.cardRules.first { $0.name == transaction.accountName }
        }
        guard let cardRule = rule, cardRule.cashbackPercent > 0 else { return 0 }
        return Int((Double(transaction.amountMinor) * cardRule.cashbackPercent / 100.0).rounded())
    }
}

struct SavingsGoal: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var targetMinor: Int
    var savedMinor: Int = 0
}

// 舊版本儲存嘅 JSON 可能缺後加欄位（例如 RecurringRule.frequencyRaw、
// CardRule.last4）：synthesized Decodable 唔會用 property default，
// 缺一欄就成個 array 解碼失敗、規則全部消失。以下逐欄容錯。
extension CustomCategory {
    enum CodingKeys: String, CodingKey { case name, icon, colorHex }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "🐾"
        colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#748695"
    }
}

extension RecurringRule {
    enum CodingKeys: String, CodingKey {
        case id, merchant, amountMinor, currencyCode, directionRaw, categoryRaw
        case accountName, dayOfMonth, lastGeneratedMonth, enabled, frequencyRaw, nextDate
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        merchant = try container.decodeIfPresent(String.self, forKey: .merchant) ?? ""
        amountMinor = try container.decodeIfPresent(Int.self, forKey: .amountMinor) ?? 0
        currencyCode = try container.decodeIfPresent(String.self, forKey: .currencyCode) ?? "HKD"
        directionRaw = try container.decodeIfPresent(String.self, forKey: .directionRaw) ?? "expense"
        categoryRaw = try container.decodeIfPresent(String.self, forKey: .categoryRaw) ?? "訂閱"
        accountName = try container.decodeIfPresent(String.self, forKey: .accountName) ?? "信用卡"
        dayOfMonth = try container.decodeIfPresent(Int.self, forKey: .dayOfMonth) ?? 1
        lastGeneratedMonth = try container.decodeIfPresent(String.self, forKey: .lastGeneratedMonth) ?? ""
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        frequencyRaw = try container.decodeIfPresent(String.self, forKey: .frequencyRaw) ?? "monthly"
        nextDate = try container.decodeIfPresent(Date.self, forKey: .nextDate)
    }
}

extension CardRule {
    enum CodingKeys: String, CodingKey {
        case id, name, statementDay, dueDay, cashbackPercent, last4
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        statementDay = try container.decodeIfPresent(Int.self, forKey: .statementDay) ?? 1
        dueDay = try container.decodeIfPresent(Int.self, forKey: .dueDay) ?? 21
        cashbackPercent = try container.decodeIfPresent(Double.self, forKey: .cashbackPercent) ?? 0
        last4 = try container.decodeIfPresent(String.self, forKey: .last4) ?? ""
    }
}

extension SavingsGoal {
    enum CodingKeys: String, CodingKey { case id, name, targetMinor, savedMinor }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        targetMinor = try container.decodeIfPresent(Int.self, forKey: .targetMinor) ?? 0
        savedMinor = try container.decodeIfPresent(Int.self, forKey: .savedMinor) ?? 0
    }
}

enum FeatureStore {
    private static let defaults = UserDefaults.standard

    static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    // 分類學習：商戶（小寫）-> "分類|戶口"
    static var learnedMap: [String: String] {
        get { load([String: String].self, key: "learnedMerchantMap") ?? [:] }
        set { save(newValue, key: "learnedMerchantMap") }
    }

    static func learn(merchant: String, categoryRaw: String, accountName: String) {
        let key = merchant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.isEmpty || key == BankMessageParser.unknownMerchant.lowercased() { return }
        var map = learnedMap
        map[key] = categoryRaw + "|" + accountName
        learnedMap = map
    }

    static func learned(for merchant: String) -> (categoryRaw: String, accountName: String)? {
        let key = merchant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let value = learnedMap[key] else { return nil }
        let parts = value.components(separatedBy: "|")
        if parts.count == 2 {
            return (categoryRaw: parts[0], accountName: parts[1])
        }
        return nil
    }

    static func removeLearned(merchant: String) {
        let key = merchant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.isEmpty { return }
        var map = learnedMap
        map.removeValue(forKey: key)
        learnedMap = map
    }

    /// 自訂分類改名同步：交易 customCategoryName + 商戶學習規則一齊改，持久化。
    static func renameCustomCategory(from oldName: String, to newName: String, context: ModelContext) {
        guard !oldName.isEmpty, oldName != newName else { return }
        let descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { $0.customCategoryName == oldName }
        )
        if let rows = try? context.fetch(descriptor) {
            for row in rows { row.customCategoryName = newName }
            try? context.save()
        }
        var map = learnedMap
        for (key, value) in map where value.hasPrefix(oldName + "|") {
            map[key] = newName + String(value.dropFirst(oldName.count))
        }
        learnedMap = map
    }

    // 交易用過嘅 tag 集合（UserDefaults stringArray）。
    static var allTags: [String] {
        get { defaults.stringArray(forKey: "allTags") ?? [] }
        set { defaults.set(newValue, forKey: "allTags") }
    }

    static func recordTags(_ tags: String) {
        let newTags = tags.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if newTags.isEmpty { return }
        var existing = allTags
        for tag in newTags where !existing.contains(tag) {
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
        get { defaults.bool(forKey: "hideBalances") }
        set { defaults.set(newValue, forKey: "hideBalances") }
    }

    static var displayCurrency: String {
        get { defaults.string(forKey: "displayCurrency") ?? "HKD" }
        set { defaults.set(newValue, forKey: "displayCurrency") }
    }

    static var appLanguage: String {
        get {
            let stored = defaults.string(forKey: "appLanguage") ?? "system"
            return stored == "跟隨系統" ? "system" : stored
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

    /// 擷取時通知：交易入待確認嗰陣彈唔彈「已記帳待確認」通知。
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

    static var ledgers: [String] {
        get {
            let stored = defaults.stringArray(forKey: "ledgerNames") ?? []
            return stored.isEmpty ? ["個人"] : stored
        }
        set { defaults.set(newValue, forKey: "ledgerNames") }
    }

    static var currentLedger: String {
        get { defaults.string(forKey: "currentLedger") ?? "個人" }
        set { defaults.set(newValue, forKey: "currentLedger") }
    }

    static var faceIDEnabled: Bool {
        get { defaults.bool(forKey: "faceIDEnabled") }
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

    static func shouldAutoConfirm(merchant: String, amountMinor: Int, currencyCode: String) -> Bool {
        let trusted = trustedMerchants.map { $0.lowercased() }
        if trusted.contains(merchant.lowercased()) { return true }
        let threshold = autoConfirmThresholdHKD
        if threshold > 0 && currencyCode == "HKD" && Double(amountMinor) / 100.0 <= threshold {
            return true
        }
        return false
    }

    // 異常消費門檻（港幣元，預設 5000）
    static var anomalyThresholdHKD: Double {
        get {
            let value = defaults.double(forKey: "anomalyThresholdHKD")
            return value > 0 ? value : 5000
        }
        set { defaults.set(newValue, forKey: "anomalyThresholdHKD") }
    }

    // 匯率：1 單位外幣 = 幾多港幣（離線預設，可更新/手改）
    static var exchangeRates: [String: Double] {
        get {
            let fallback: [String: Double] = ["HKD": 1.0, "USD": 7.8, "JPY": 0.052, "CNY": 1.08, "EUR": 8.5, "GBP": 10.0]
            return load([String: Double].self, key: "exchangeRates") ?? fallback
        }
        set { save(newValue, key: "exchangeRates") }
    }

    // v4.1.6：靜態後備匯率（匯率表缺某貨幣嗰陣用，唔再當 1.0）。
    // 1 單位外幣 = 幾多港幣。
    static let fallbackExchangeRates: [String: Double] = ["HKD": 1.0, "USD": 7.8, "JPY": 0.052, "CNY": 1.08, "EUR": 8.5, "GBP": 10.0]

    static func exchangeRate(for currencyCode: String) -> Double {
        if currencyCode == "HKD" { return 1.0 }
        return exchangeRates[currencyCode] ?? fallbackExchangeRates[currencyCode] ?? 1.0
    }

    static func hkdEquivalent(amountMinor: Int, currencyCode: String) -> Int {
        if currencyCode == "HKD" { return amountMinor }
        let rate = exchangeRate(for: currencyCode)
        let divisor = currencyCode == "JPY" ? 1.0 : 100.0
        return Int((Double(amountMinor) / divisor * rate * 100.0).rounded())
    }

    /// v4.1.3：將一筆交易換算做用戶揀咗嘅顯示貨幣（minor units）。
    /// 先經港幣（匯率表：1 單位外幣 = 幾多港幣），再除以顯示貨幣嘅匯率。
    /// JPY 顯示貨幣冇小數位，其餘用分。
    static func convertedMinor(amountMinor: Int, currencyCode: String) -> Int {
        let display = displayCurrency
        let hkdMinor = hkdEquivalent(amountMinor: amountMinor, currencyCode: currencyCode)
        if display == "HKD" { return hkdMinor }
        let displayRate = exchangeRate(for: display)
        if displayRate <= 0 { return hkdMinor }
        let displayMajor = Double(hkdMinor) / 100.0 / displayRate
        let multiplier = display == "JPY" ? 1.0 : 100.0
        return Int((displayMajor * multiplier).rounded())
    }

    /// v4.1.11：一筆交易嘅顯示貨幣金額。匯入交易有原檔港幣金額（hkdMinor > 0）
    /// 就用佢做基準，唔用匯率表重算，總數先同原檔一仙不差。
    static func convertedMinor(for transaction: LedgerTransaction) -> Int {
        if transaction.hkdMinor > 0 {
            return convertedMinor(amountMinor: transaction.hkdMinor, currencyCode: "HKD")
        }
        return convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
    }

    /// 換算後金額文字（顯示貨幣），例如 JPY 交易揀 HKD 顯示就係「HKD 52.00」。
    static func convertedText(amountMinor: Int, currencyCode: String) -> String {
        LedgerTransaction.format(amountMinor: convertedMinor(amountMinor: amountMinor, currencyCode: currencyCode), currencyCode: displayCurrency)
    }

    static func refreshExchangeRates() async -> Bool {
        guard let url = URL(string: "https://api.frankfurter.app/latest?from=HKD&to=USD,JPY,CNY,EUR,GBP") else {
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

// MARK: - v4.1.5 語言：全 app 繁體中文 + English；所有用戶可見字串經 AppLanguage.text 切換

enum AppLanguage {
    /// "system" / "跟隨系統" / 空字串 = 跟系統語言（英文系統用英文，其餘用中文）。
    static func isEnglish(code: String) -> Bool {
        if code == "en" { return true }
        if code == "zh-Hant" { return false }
        return Locale.current.language.languageCode?.identifier == "en"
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

/// Preset values are stored in Chinese for compatibility; translate only for display.
enum DisplayNames {
    static func localized(_ value: String) -> String {
        guard AppLanguage.isEnglish else { return value }
        let map = [
            "現金":"Cash","八達通":"Octopus","信用卡":"Credit Card","銀行":"Bank","儲蓄戶口":"Savings Account","恒生信用卡":"Hang Seng Credit Card",
            "日常":"Daily","工作":"Work","朋友":"Friends","健康":"Health","固定支出":"Fixed Expenses","旅行":"Travel","貓咪":"Cats","出差":"Business Trip","公司":"Company",
            "個人":"Personal","學生":"Student","雙人":"Duo","基本":"Basic","標準":"Standard","高級":"Premium","個人／家庭共享":"Individual / Family Sharing","個人（年費平均）":"Individual (yearly avg.)","家庭（年費平均）":"Family (yearly avg.)","升級":"Upgrade","每月賬單":"Monthly bill","全月通":"Monthly Pass","40日40程":"40 Days / 40 Trips","30日月票":"30-Day Pass","月票":"Monthly Pass","約":"approx.","中電":"CLP","港燈":"HK Electric","煤氣公司":"Towngas","水務署":"Water Supplies Dept","HKT 網上行":"HKT Netvigator","港鐵全月通":"MTR Monthly Pass","港鐵都會票":"MTR City Saver","九巴月票":"KMB Monthly Pass","香港電車月票":"Tram Monthly Pass","天星小輪月票":"Star Ferry Monthly Pass","健身":"Fitness","電訊":"Telecom","起":"from","家庭":"Family","未知商戶":"Unknown Merchant","餐飲":"Dining","交通":"Transport","超市":"Supermarket","便利店":"Convenience","購物":"Shopping","娛樂":"Entertainment","醫療":"Medical","家居水電":"Home & Utilities","教育":"Education","雜費":"Miscellaneous","服飾":"Clothing","訂閱":"Subscriptions","社交":"Social","美容":"Beauty","薪金":"Salary","其他":"Other"
        ]
        return map[value] ?? value
    }
}

// MARK: - 本機通知

enum NotificationHelper {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    static func notify(title: String, body: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// 交易寫入待確認隊列（或自動確認入帳）後即時彈通知。
    /// 標題：轉賬時「轉賬，請確認」，其餘「已記帳待確認」；已自動確認入帳嗰陣內文講「已入帳」。
    /// 內文：「{方向} {金額}・{商戶}」。
    /// 只喺授權狀態未決定嗰陣先 requestAuthorization，唔會重複彈授權。
    static func notifyCapture(transaction: LedgerTransaction) {
        // v4.1.7：啟用通知／擷取時通知關咗就唔彈。
        guard FeatureStore.notificationsEnabled && FeatureStore.captureNotificationsEnabled else { return }
        let amountText = LedgerTransaction.format(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        let title = transaction.direction == .transfer ? AppLanguage.text("轉賬，請確認", "Transfer — please confirm") : AppLanguage.text("已記帳待確認", "Recorded — pending confirmation")
        let detail = transaction.direction.localizedLabel + " " + amountText + "・" + transaction.merchant
        let body = transaction.status == .confirmed ? AppLanguage.text("已入帳 ", "Recorded ") + detail : detail
        let request = makeCaptureRequest(transaction: transaction, title: title, body: body)
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in
                    UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
                }
            } else {
                UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
            }
        }
    }

    private static func makeCaptureRequest(transaction: LedgerTransaction, title: String, body: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        return UNNotificationRequest(identifier: "capture-" + transaction.fingerprint, content: content, trigger: nil)
    }

    static func scheduleMonthly(identifier: String, title: String, body: String, day: Int) {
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

    static func refreshCardReminders() {
        let center = UNUserNotificationCenter.current()
        // 先清走所有舊卡通知（包括已刪卡、改咗提前日數、已還今期、總開關關閉），
        // 再按最新計劃重排，避免 stale 通知。
        center.getPendingNotificationRequests { requests in
            let stale = requests.map(\.identifier).filter {
                $0.hasPrefix("card-due-") || $0.hasPrefix("card-statement-")
            }
            if !stale.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: stale)
            }
            guard FeatureStore.notificationsEnabled else { return }
            for card in FeatureStore.cardRules {
                for item in CardRepaymentHelper.notificationPlan(rule: card) {
                    let content = UNMutableNotificationContent()
                    content.sound = .default
                    if item.isStatement {
                        content.title = AppLanguage.text("信用卡截數提醒", "Credit card statement reminder")
                        content.body = card.name + AppLanguage.text(" 今日截數，留意今期結欠。", " statement closes today — check this month's balance.")
                    } else {
                        content.title = AppLanguage.text("信用卡還款提醒", "Credit card payment reminder")
                        let days = CardRepaymentHelper.remindDays(for: card)
                        content.body = days == 0
                            ? card.name + AppLanguage.text(" 今日還款到期，記得還款。", " payment is due today. Don't forget to pay.")
                            : card.name + AppLanguage.text(" 仲有 \(days) 日還款到期，記得還款。", " payment is due in \(days) day(s). Don't forget to pay.")
                    }
                    let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireDate)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                    center.add(UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger), withCompletionHandler: nil)
                }
            }
        }
    }

    @MainActor
    static func checkBudgetAndAnomaly(context: ModelContext, newTransaction: LedgerTransaction) {
        // v4.1.7：啟用通知關咗就唔做預算／異常提醒。
        if !FeatureStore.notificationsEnabled { return }
        // v4.1.6：異常提醒唔再只睇 HKD，任何貨幣都先換算做港幣先同門檻比。
        if newTransaction.direction == .expense {
            let amountHKDMinor = FeatureStore.hkdEquivalent(amountMinor: newTransaction.amountMinor, currencyCode: newTransaction.currencyCode)
            let amountHKD = Double(amountHKDMinor) / 100.0
            if amountHKD >= FeatureStore.anomalyThresholdHKD {
                notify(
                    title: AppLanguage.text("異常消費提醒", "Unusual spending alert"),
                    body: newTransaction.merchant + AppLanguage.text(" 支出 ", " spent ") + LedgerFormat.hkd(amountHKDMinor) + AppLanguage.text("，請核對。", " — please check."),
                    identifier: "anomaly-" + newTransaction.fingerprint
                )
            }
        }
        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        if budgetHKD <= 0 { return }
        if !FeatureStore.overBudgetAlertsEnabled { return }
        let descriptor = FetchDescriptor<LedgerTransaction>()
        guard let all = try? context.fetch(descriptor) else { return }
        let month = LedgerFormat.month(byAdding: 0, to: Date())
        let confirmed = LedgerStats.confirmed(all, in: month)
        let expense = LedgerStats.total(confirmed, direction: .expense)
        // v4.1.6：LedgerStats.total 已經係顯示貨幣，預算（HKD 計）要先換算做顯示貨幣先比較。
        let budgetMinor = Int(budgetHKD * 100.0)
        let budgetDisplayMinor = FeatureStore.convertedMinor(amountMinor: budgetMinor, currencyCode: "HKD")
        // 提醒狀態 key 包含預算值（顯示貨幣 minor），用戶改預算之後同一月可以再提醒。
        let key = "budgetAlerted-" + LedgerFormat.monthKey(month) + "-" + String(budgetDisplayMinor)
        let alerted = UserDefaults.standard.integer(forKey: key)
        if expense >= budgetDisplayMinor && alerted < 2 {
            notify(title: AppLanguage.text("預算超支提醒", "Budget exceeded"), body: AppLanguage.text("今個月支出已超出預算 ", "This month's spending has exceeded your budget ") + FeatureStore.maskedBalanceText(budgetDisplayMinor) + AppLanguage.text("。", "."), identifier: key + "-100")
            UserDefaults.standard.set(2, forKey: key)
        } else if Double(expense) >= Double(budgetDisplayMinor) * 0.8 && alerted < 1 {
            notify(title: AppLanguage.text("預算提醒", "Budget reminder"), body: AppLanguage.text("今個月支出已用預算 80% 以上。", "This month's spending has used over 80% of your budget."), identifier: key + "-80")
            UserDefaults.standard.set(1, forKey: key)
        }
    }
}

// MARK: - 定期交易自動產生

enum RecurringGenerator {
    @MainActor
    static func generateDue(context: ModelContext) {
        var rules = FeatureStore.recurringRules
        if rules.isEmpty { return }
        let now = Date()
        let monthKey = LedgerFormat.monthKey(now)
        let today = Calendar.current.component(.day, from: now)
        var changed = false
        for index in rules.indices {
            let rule = rules[index]
            if !rule.enabled { continue }
            // 按 frequency 判斷到期：
            // monthly 沿用 dayOfMonth；weekly 每 7 日；daily 每日。
            // daily / weekly 用 nextDate（有就跟 nextDate，冇就即刻到期並設下次）。
            let frequency = rule.frequencyRaw.lowercased()
            var isDue = false
            var nextDue: Date? = nil
            var fingerprintSuffix = monthKey
            if frequency == "daily" {
                if let nextDate = rule.nextDate {
                    isDue = now >= nextDate
                    nextDue = Calendar.current.date(byAdding: .day, value: 1, to: nextDate)
                } else {
                    isDue = true
                    nextDue = Calendar.current.date(byAdding: .day, value: 1, to: now)
                }
                fingerprintSuffix = dayKey(now)
            } else if frequency == "weekly" {
                if let nextDate = rule.nextDate {
                    isDue = now >= nextDate
                    nextDue = Calendar.current.date(byAdding: .day, value: 7, to: nextDate)
                } else {
                    isDue = true
                    nextDue = Calendar.current.date(byAdding: .day, value: 7, to: now)
                }
                fingerprintSuffix = dayKey(now)
            } else if frequency == "yearly" {
                // v4.1.16：年費訂閱——跟 nextDate 到期先產生，下次加一年。
                if let nextDate = rule.nextDate {
                    isDue = now >= nextDate
                    nextDue = Calendar.current.date(byAdding: .year, value: 1, to: nextDate)
                } else if today >= rule.dayOfMonth {
                    isDue = true
                    nextDue = Calendar.current.date(byAdding: .year, value: 1, to: now)
                }
                fingerprintSuffix = String(Calendar.current.component(.year, from: now))
                if rule.lastGeneratedMonth == fingerprintSuffix { continue }
            } else {
                if rule.lastGeneratedMonth == monthKey { continue }
                if let nextDate = rule.nextDate {
                    // 訂閱規則有明確下次到期日：未到期唔產生。
                    // 否則新訂閱（下月先到期、dayOfMonth 已過）會即刻
                    // 誤產生一筆入待確認，到期嗰月又再產生多筆。
                    if now < Calendar.current.startOfDay(for: nextDate) { continue }
                    isDue = true
                    nextDue = Calendar.current.date(byAdding: .month, value: 1, to: nextDate)
                } else {
                    if today < rule.dayOfMonth { continue }
                    isDue = true
                    nextDue = nil
                }
                fingerprintSuffix = monthKey
            }
            if !isDue { continue }
            let fingerprint = "recurring-" + rule.id + "-" + fingerprintSuffix
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint }
            )
            let existing = (try? context.fetch(descriptor)) ?? []
            if existing.isEmpty {
                let transaction = LedgerTransaction(
                    createdAt: now,
                    amountMinor: rule.amountMinor,
                    currencyCode: rule.currencyCode,
                    direction: TransactionDirection(rawValue: rule.directionRaw) ?? .expense,
                    merchant: rule.merchant,
                    category: ExpenseCategory(rawValue: rule.categoryRaw) ?? .subscription,
                    fingerprint: fingerprint,
                    source: .manual,
                    status: .pending,
                    accountName: rule.accountName,
                    note: "定期交易自動產生"
                )
                context.insert(transaction)
            }
            rules[index].lastGeneratedMonth = frequency == "yearly" ? fingerprintSuffix : monthKey
            rules[index].nextDate = nextDue
            changed = true
        }
        if changed {
            FeatureStore.recurringRules = rules
            try? context.save()
        }
    }

    private static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - 備份 / 還原 / 共享（檔案）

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
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        amountMinor = try container.decode(Int.self, forKey: .amountMinor)
        currencyCode = try container.decodeIfPresent(String.self, forKey: .currencyCode) ?? "HKD"
        directionRaw = try container.decodeIfPresent(String.self, forKey: .directionRaw) ?? "expense"
        merchant = try container.decodeIfPresent(String.self, forKey: .merchant) ?? ""
        categoryRaw = try container.decodeIfPresent(String.self, forKey: .categoryRaw) ?? "其他"
        cardLast4 = try container.decodeIfPresent(String.self, forKey: .cardLast4)
        sender = try container.decodeIfPresent(String.self, forKey: .sender)
        rawMessage = try container.decodeIfPresent(String.self, forKey: .rawMessage)
        fingerprint = try container.decodeIfPresent(String.self, forKey: .fingerprint) ?? UUID().uuidString
        needsReview = try container.decodeIfPresent(Bool.self, forKey: .needsReview) ?? false
        sourceRaw = try container.decodeIfPresent(String.self, forKey: .sourceRaw) ?? "manual"
        statusRaw = try container.decodeIfPresent(String.self, forKey: .statusRaw) ?? "confirmed"
        accountName = try container.decodeIfPresent(String.self, forKey: .accountName) ?? "現金"
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        ledgerName = try container.decodeIfPresent(String.self, forKey: .ledgerName) ?? "個人"
        customCategoryName = try container.decodeIfPresent(String.self, forKey: .customCategoryName) ?? ""
        splitInfo = try container.decodeIfPresent(String.self, forKey: .splitInfo) ?? ""
        cashbackMinor = try container.decodeIfPresent(Int.self, forKey: .cashbackMinor) ?? 0
        tags = try container.decodeIfPresent(String.self, forKey: .tags) ?? ""
        destinationAccount = try container.decodeIfPresent(String.self, forKey: .destinationAccount) ?? ""
        hkdMinor = try container.decodeIfPresent(Int.self, forKey: .hkdMinor)
        isTrashed = try container.decodeIfPresent(Bool.self, forKey: .isTrashed) ?? false
        trashedAt = try container.decodeIfPresent(Date.self, forKey: .trashedAt)
        aiSuggestedCategoryRaw = try container.decodeIfPresent(String.self, forKey: .aiSuggestedCategoryRaw) ?? ""
        receiptPhotoData = nil
    }
}

extension LedgerBackupFile {
    enum CodingKeys: String, CodingKey {
        case version, exportedAt, transactions, openingBalances
        case customCategories, recurringRules, cardRules, savingsGoals, ledgers
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date(timeIntervalSince1970: 0)
        transactions = try container.decodeIfPresent([TransactionBackup].self, forKey: .transactions) ?? []
        openingBalances = try container.decodeIfPresent([String: Int].self, forKey: .openingBalances) ?? [:]
        customCategories = try container.decodeIfPresent([CustomCategory].self, forKey: .customCategories) ?? []
        recurringRules = try container.decodeIfPresent([RecurringRule].self, forKey: .recurringRules) ?? []
        cardRules = try container.decodeIfPresent([CardRule].self, forKey: .cardRules) ?? []
        savingsGoals = try container.decodeIfPresent([SavingsGoal].self, forKey: .savingsGoals) ?? []
        ledgers = try container.decodeIfPresent([String].self, forKey: .ledgers) ?? []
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
}

/// v4.1.6：還原模式。merge = 交易去重插入、設定只合併唔覆寫；
/// overwrite = 而家嘅行為（設定無條件覆寫）。
enum BackupRestoreMode {
    case merge
    case overwrite
}

enum BackupHelper {
    /// 而家支援嘅最高備份檔版本；版本大過呢個就唔還原。
    static let supportedBackupVersion = 4
    static func makeBackupData(transactions: [LedgerTransaction]) -> Data? {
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
                rawMessage: transaction.rawMessage,
                fingerprint: transaction.fingerprint,
                needsReview: transaction.needsReview,
                sourceRaw: transaction.sourceRaw,
                statusRaw: transaction.statusRaw,
                accountName: transaction.accountName,
                note: transaction.note,
                ledgerName: transaction.ledgerName,
                customCategoryName: transaction.customCategoryName,
                splitInfo: transaction.splitInfo,
                cashbackMinor: transaction.cashbackMinor,
                tags: transaction.tags,
                destinationAccount: transaction.destinationAccount,
                hkdMinor: transaction.hkdMinor,
                isTrashed: transaction.isTrashed,
                trashedAt: transaction.trashedAt,
                aiSuggestedCategoryRaw: transaction.aiSuggestedCategoryRaw,
                receiptPhotoData: nil
            )
        }
        let backup = LedgerBackupFile(
            transactions: items,
            openingBalances: FeatureStore.openingBalances,
            customCategories: FeatureStore.customCategories,
            recurringRules: FeatureStore.recurringRules,
            cardRules: FeatureStore.cardRules,
            savingsGoals: FeatureStore.savingsGoals,
            ledgers: FeatureStore.ledgers,
            customAccounts: UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(backup)
    }

    @MainActor
    static func restore(data: Data, context: ModelContext, mode: BackupRestoreMode) -> String {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(LedgerBackupFile.self, from: data) else {
            return AppLanguage.text("檔案格式唔啱，唔係本 app 嘅備份檔。", "File format doesn't match — this isn't a backup file from this app.")
        }
        // v4.1.6：還原前檢查版本，太新就唔還原。
        if backup.version > supportedBackupVersion {
            return AppLanguage.text(
                "備份檔版本太新（v" + String(backup.version) + "），呢個版本 app 唔支援，請更新 app 再試。",
                "Backup file version is too new (v" + String(backup.version) + ") — this app version doesn't support it. Please update the app and try again."
            )
        }
        let descriptor = FetchDescriptor<LedgerTransaction>()
        let existing = (try? context.fetch(descriptor)) ?? []
        var known = Set(existing.map { $0.fingerprint })
        var inserted = 0
        for item in backup.transactions {
            if known.contains(item.fingerprint) { continue }
            known.insert(item.fingerprint)
            let transaction = LedgerTransaction(
                createdAt: item.createdAt,
                amountMinor: item.amountMinor,
                currencyCode: item.currencyCode,
                direction: TransactionDirection(rawValue: item.directionRaw) ?? .expense,
                merchant: item.merchant,
                category: ExpenseCategory(rawValue: item.categoryRaw) ?? .other,
                cardLast4: item.cardLast4,
                sender: item.sender,
                rawMessage: item.rawMessage,
                fingerprint: item.fingerprint,
                needsReview: item.needsReview,
                source: TransactionSource(rawValue: item.sourceRaw) ?? .manual,
                status: TransactionStatus(rawValue: item.statusRaw) ?? .confirmed,
                accountName: item.accountName,
                note: item.note
            )
            transaction.ledgerName = item.ledgerName
            transaction.customCategoryName = item.customCategoryName
            transaction.splitInfo = item.splitInfo
            transaction.cashbackMinor = item.cashbackMinor
            transaction.tags = item.tags
            transaction.destinationAccount = item.destinationAccount
            transaction.hkdMinor = item.hkdMinor ?? 0
            transaction.isTrashed = item.isTrashed
            transaction.trashedAt = item.trashedAt
            transaction.aiSuggestedCategoryRaw = item.aiSuggestedCategoryRaw
            transaction.receiptPhotoData = item.receiptPhotoData
            context.insert(transaction)
            inserted += 1
        }
        switch mode {
        case .overwrite:
            FeatureStore.openingBalances = backup.openingBalances
            FeatureStore.customCategories = backup.customCategories
            FeatureStore.recurringRules = backup.recurringRules
            FeatureStore.cardRules = backup.cardRules
            FeatureStore.savingsGoals = backup.savingsGoals
            if !backup.ledgers.isEmpty {
                FeatureStore.ledgers = backup.ledgers
            }
            UserDefaults.standard.set(backup.customAccounts ?? [], forKey: "customAccounts")
        case .merge:
            // 設定唔覆寫，只合併：期初結餘按戶口逐個補，已有嘅戶口唔覆寫。
            var openingBalances = FeatureStore.openingBalances
            for (account, balance) in backup.openingBalances where openingBalances[account] == nil {
                openingBalances[account] = balance
            }
            FeatureStore.openingBalances = openingBalances
            // 自訂分類／定期規則／卡規則／儲蓄目標按 id 去重合併，已有 id 唔覆寫。
            var customCategories = FeatureStore.customCategories
            for item in backup.customCategories where !customCategories.contains(where: { $0.id == item.id }) {
                customCategories.append(item)
            }
            FeatureStore.customCategories = customCategories
            var recurringRules = FeatureStore.recurringRules
            for item in backup.recurringRules where !recurringRules.contains(where: { $0.id == item.id }) {
                recurringRules.append(item)
            }
            FeatureStore.recurringRules = recurringRules
            var cardRules = FeatureStore.cardRules
            for item in backup.cardRules where !cardRules.contains(where: { $0.id == item.id }) {
                cardRules.append(item)
            }
            FeatureStore.cardRules = cardRules
            var savingsGoals = FeatureStore.savingsGoals
            for item in backup.savingsGoals where !savingsGoals.contains(where: { $0.id == item.id }) {
                savingsGoals.append(item)
            }
            FeatureStore.savingsGoals = savingsGoals
            // 帳本取兩邊 union（保留原有次序，新帳本追加喺後面）。
            var ledgers = FeatureStore.ledgers
            for ledger in backup.ledgers where !ledgers.contains(ledger) {
                ledgers.append(ledger)
            }
            FeatureStore.ledgers = ledgers
            var accounts = UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
            for account in backup.customAccounts ?? [] where !accounts.contains(account) {
                accounts.append(account)
            }
            UserDefaults.standard.set(accounts, forKey: "customAccounts")
        }
        try? context.save()
        if AppLanguage.isEnglish {
            return "Restore done: added " + String(inserted) + " transactions (duplicates skipped)."
        }
        return "還原完成：新增 " + String(inserted) + " 筆交易（重複嘅已略過）。"
    }
}

// MARK: - CSV / 月結單匯入

enum StatementImporter {
    @MainActor
    static func importCSV(text: String, context: ModelContext, ledgerName: String) -> String {
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if lines.isEmpty { return AppLanguage.text("檔案係空嘅。", "The file is empty.") }
        // v4.1.6：第一行如果係 header（欄名），按欄名對應，唔再靠啟發式估。
        var header: CSVHeader? = nil
        var startIndex = 0
        if let detected = CSVHeader(from: splitCSVLine(lines[0])), detected.matchedCount >= 2 {
            header = detected
            startIndex = 1
        }
        var inserted = 0
        var skipped = 0
        var duplicates = 0
        if startIndex >= lines.count {
            return AppLanguage.text("檔案得表頭，冇交易行。", "The file only has a header, no transaction rows.")
        }
        for line in lines[startIndex...] {
            let fields = splitCSVLine(line)
            if fields.count < 2 { skipped += 1; continue }
            // PDF 內文可能每頁重複 header 行，見到就略過。
            if let repeated = CSVHeader(from: fields), repeated.matchedCount >= 2 { continue }
            guard let parsed = parseStatementLine(fields: fields, header: header) else {
                skipped += 1
                continue
            }
            let fingerprint = BankMessageParser.fingerprint(for: "statement|" + line)
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint }
            )
            let existing = (try? context.fetch(descriptor)) ?? []
            if !existing.isEmpty { skipped += 1; duplicates += 1; continue }
            let transaction = LedgerTransaction(
                createdAt: parsed.date,
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode,
                direction: parsed.direction,
                merchant: parsed.merchant,
                category: BankMessageParser.category(merchant: parsed.merchant, message: parsed.merchant),
                rawMessage: line,
                fingerprint: fingerprint,
                source: .manual,
                status: .pending,
                accountName: "銀行",
                note: "月結單匯入"
            )
            transaction.ledgerName = ledgerName
            context.insert(transaction)
            inserted += 1
        }
        try? context.save()
        // v4.1.13：檔案選擇器放寬咗（冇副檔名都揀得），揀錯檔要講清楚，
        // 唔好淨係報「新增 0 筆」令人以為匯入咗。全重複就唔當錯。
        if inserted == 0 && duplicates == 0 {
            return AppLanguage.text("認唔到交易行，呢個檔案可能唔係 Ching / 銀行 CSV，或者格式唔支援。冇匯入任何數據。", "No transaction rows recognised — this file may not be a Ching / bank CSV, or its format isn't supported. Nothing was imported.")
        }
        if AppLanguage.isEnglish {
            return "Import done: added " + String(inserted) + " transactions to pending, skipped " + String(skipped) + " lines."
        }
        return "匯入完成：新增 " + String(inserted) + " 筆入待確認，略過 " + String(skipped) + " 行。"
    }

    @MainActor
    static func importPDF(url: URL, context: ModelContext, ledgerName: String) -> String {
        #if canImport(PDFKit)
        guard let document = PDFDocument(url: url) else {
            return AppLanguage.text("開唔到呢個 PDF。", "Couldn't open this PDF.")
        }
        var text = ""
        for index in 0..<document.pageCount {
            if let page = document.page(at: index), let pageText = page.string {
                text += pageText + "\n"
            }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return AppLanguage.text("PDF 抽唔到文字（可能係掃描圖片），請改用 CSV。", "No text found in the PDF (it may be a scanned image) — please use CSV instead.")
        }
        return importCSV(text: text, context: context, ledgerName: ledgerName)
        #else
        return AppLanguage.text("呢個平台唔支援 PDF 匯入。", "PDF import isn't supported on this platform.")
        #endif
    }

    /// v4.1.6：真正 CSV 解析：支援引號內逗號（"百佳, 超市" 唔切開）同引號轉義（"" 代表一個引號）。
    private static func splitCSVLine(_ line: String) -> [String] {
        if line.contains(",") {
            var fields: [String] = []
            var current = ""
            var inQuotes = false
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
                    inQuotes.toggle()
                    index = next
                    continue
                }
                if char == "," && !inQuotes {
                    fields.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                    index = line.index(after: index)
                    continue
                }
                current.append(char)
                index = line.index(after: index)
            }
            fields.append(current.trimmingCharacters(in: .whitespaces))
            return fields
        }
        return line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
    }

    /// CSV header 欄位對應（日期／商戶／金額／貨幣／方向）。
    private struct CSVHeader {
        var date: Int? = nil
        var merchant: Int? = nil
        var amount: Int? = nil
        var currency: Int? = nil
        var direction: Int? = nil

        var matchedCount: Int {
            [date, merchant, amount, currency, direction].compactMap { $0 }.count
        }

        init?(from fields: [String]) {
            for (index, field) in fields.enumerated() {
                let lower = field.lowercased().trimmingCharacters(in: .whitespaces)
                if date == nil && (lower.contains("date") || lower.contains("日期") || lower.contains("交易日")) {
                    date = index
                } else if merchant == nil && (lower.contains("merchant") || lower.contains("商戶") || lower.contains("商店") || lower.contains("名稱") || lower.contains("description") || lower.contains("描述") || lower.contains("摘要")) {
                    merchant = index
                } else if amount == nil && (lower.contains("amount") || lower.contains("金額")) {
                    amount = index
                } else if currency == nil && (lower.contains("currency") || lower.contains("貨幣") || lower.contains("幣別") || lower.contains("幣種")) {
                    currency = index
                } else if direction == nil && (lower.contains("direction") || lower.contains("方向") || lower.contains("dr/cr") || lower.contains("借貸") || lower.contains("收支") || lower.contains("type") || lower.contains("類型")) {
                    direction = index
                }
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
    }

    /// 由欄位文字認貨幣；認唔到回 nil（呼叫方預設 HKD）。
    /// ¥ → JPY、元 → HKD（要先認其他貨幣，唔好俾「元」搶走美元／日圓）。
    private static func currencyCode(from text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("hkd") || lower.contains("hk$") || lower.contains("港幣") || lower.contains("港元") { return "HKD" }
        if lower.contains("usd") || lower.contains("us$") || lower.contains("美元") || lower.contains("美金") { return "USD" }
        if lower.contains("jpy") || lower.contains("日圓") || lower.contains("日元") || lower.contains("日幣") { return "JPY" }
        if lower.contains("cny") || lower.contains("rmb") || lower.contains("人民幣") { return "CNY" }
        if lower.contains("eur") || lower.contains("歐元") { return "EUR" }
        if lower.contains("gbp") || lower.contains("英鎊") { return "GBP" }
        if lower.contains("¥") { return "JPY" }
        if lower.contains("元") { return "HKD" }
        return nil
    }

    /// 解析一個金額欄位：支援括號負數「(1,234.50)」、千分位逗號、貨幣標記。
    /// 連續 8 位以上純數字（戶口號／參考編號）唔當金額，回 nil。
    /// 回傳已帶正負號嘅數值、有冇貨幣標記、有冇小數兩位。
    private static func amountValue(from field: String) -> (value: Double, hasCurrencyMarker: Bool, hasTwoDecimals: Bool)? {
        var text = field.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        var negative = false
        if text.hasPrefix("(") && text.hasSuffix(")") {
            negative = true
            text = String(text.dropFirst().dropLast())
        }
        let hasCurrencyMarker = currencyCode(from: text) != nil || text.contains("$") || text.contains("¥")
        let digitsOnly = text.filter { $0.isNumber }
        let cleanedCheck = text
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")
        if digitsOnly.count >= 8 && cleanedCheck.allSatisfy({ $0.isNumber }) {
            return nil
        }
        let numeric = text.filter { "0123456789.-".contains($0) }
        // 超長數字會變 inf／超出 Int 範圍，之後 Int() 轉換會 crash，喺呢度擋。
        guard let value = Double(numeric), value.isFinite, abs(value) < 1_000_000_000_000,
              numeric.contains(where: { $0.isNumber }) else { return nil }
        let hasTwoDecimals: Bool = {
            guard let dot = numeric.lastIndex(of: ".") else { return false }
            return numeric.distance(from: dot, to: numeric.endIndex) == 3
        }()
        return (value: negative ? -value : value, hasCurrencyMarker: hasCurrencyMarker, hasTwoDecimals: hasTwoDecimals)
    }

    /// 方向欄位文字：DR → 支出、CR → 收入；其餘回 nil（再按正負號判斷）。
    private static func directionHint(from field: String) -> TransactionDirection? {
        let lower = field.lowercased().trimmingCharacters(in: .whitespaces)
        if lower == "dr" || lower == "debit" || lower == "借方" || lower == "支出" { return .expense }
        if lower == "cr" || lower == "credit" || lower == "貸方" || lower == "收入" { return .income }
        return nil
    }

    private static let statementDateFormats = ["yyyy-MM-dd", "yyyy/MM/dd", "dd/MM/yyyy", "MM/dd/yyyy", "yyyy年M月d日", "dd-MM-yyyy", "yyyy.MM.dd", "d/M/yyyy", "yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy/MM/dd HH:mm", "yyyy/MM/dd HH:mm:ss", "dd-MMM-yyyy", "d MMM yyyy"]

    private static func dateValue(from field: String) -> Date? {
        for format in statementDateFormats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let value = formatter.date(from: field) { return value }
        }
        return nil
    }

    private static func amountMinor(for value: Double, currencyCode: String) -> Int {
        // JPY 冇小數位，minor 就係日圓本身；其餘貨幣用分。
        if currencyCode == "JPY" { return Int(abs(value).rounded()) }
        return Int((abs(value) * 100.0).rounded())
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
        guard let amountIndex = header.amount, amountIndex < fields.count,
              let amount = amountValue(from: fields[amountIndex]), amount.value != 0 else {
            return nil
        }
        var detectedCurrency = "HKD"
        if let currencyIndex = header.currency, currencyIndex < fields.count,
           let found = currencyCode(from: fields[currencyIndex]) {
            detectedCurrency = found
        } else if let found = currencyCode(from: fields[amountIndex]) {
            detectedCurrency = found
        }
        var direction: TransactionDirection? = nil
        if let directionIndex = header.direction, directionIndex < fields.count {
            direction = directionHint(from: fields[directionIndex])
        }
        let finalDirection = direction ?? (amount.value < 0 ? .expense : .income)
        var merchant = ""
        if let merchantIndex = header.merchant, merchantIndex < fields.count {
            merchant = fields[merchantIndex]
        } else {
            let skip = Set([header.date, header.amount, header.currency, header.direction].compactMap { $0 })
            merchant = fields.enumerated().filter { !skip.contains($0.offset) }.map { $0.element }.joined(separator: " ")
        }
        return ParsedLine(
            date: date,
            merchant: merchant.trimmingCharacters(in: .whitespaces).isEmpty ? AppLanguage.text("月結單交易", "Statement transaction") : merchant.trimmingCharacters(in: .whitespaces),
            amountMinor: amountMinor(for: amount.value, currencyCode: detectedCurrency),
            currencyCode: detectedCurrency,
            direction: finalDirection
        )
    }

    private static func parseHeuristicLine(fields: [String]) -> ParsedLine? {
        var date: Date? = nil
        var dateIndex: Int? = nil
        var bestAmount: (value: Double, hasCurrencyMarker: Bool, hasTwoDecimals: Bool)? = nil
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
            if let candidate = amountValue(from: field) {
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
        if let amountIndex = amountIndex, let found = currencyCode(from: fields[amountIndex]) {
            detectedCurrency = found
        } else if let found = currencyCode(from: fields.joined(separator: " ")) {
            detectedCurrency = found
        }
        let finalDirection = direction ?? (finalAmount.value < 0 ? .expense : .income)
        var merchantParts: [String] = []
        for (index, field) in fields.enumerated() {
            if index == dateIndex || index == amountIndex || index == directionIndex { continue }
            // 純貨幣標記欄（例如 "HKD"）同其他數字欄（例如結餘）唔係商戶名。
            if currencyCode(from: field) != nil && amountValue(from: field) == nil { continue }
            if amountValue(from: field) != nil { continue }
            if !field.isEmpty {
                merchantParts.append(field)
            }
        }
        let merchant = merchantParts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return ParsedLine(
            date: finalDate,
            merchant: merchant.isEmpty ? AppLanguage.text("月結單交易", "Statement transaction") : merchant,
            amountMinor: amountMinor(for: finalAmount.value, currencyCode: detectedCurrency),
            currencyCode: detectedCurrency,
            direction: finalDirection
        )
    }
}

// MARK: - AI 本機問答（A 方案）

enum LocalAIAnswer {
    /// v4.1.5：分類英文關鍵字（用嚟認英文問題；顯示嗰陣分類名照原樣，唔翻譯）。
    private static func englishKeywords(for category: ExpenseCategory) -> [String] {
        switch category {
        case .dining: return ["dining", "food", "eat", "restaurant", "meal"]
        case .transport: return ["transport", "travel", "taxi", "mtr", "bus"]
        case .supermarket: return ["supermarket", "grocery", "groceries"]
        case .convenience: return ["convenience", "7-eleven", "circle k"]
        case .shopping: return ["shopping"]
        case .entertainment: return ["entertainment", "movie", "cinema"]
        case .medical: return ["medical", "doctor", "health", "clinic"]
        case .home: return ["home", "utilities", "rent", "electricity"]
        case .education: return ["education", "school", "course"]
        case .misc: return ["misc"]
        case .clothing: return ["clothing", "clothes"]
        case .subscription: return ["subscription"]
        case .social: return ["social"]
        case .beauty: return ["beauty", "salon"]
        case .salary: return ["salary"]
        case .other: return ["other"]
        }
    }

    /// v4.1.6：問題入面提到嘅內置分類（中文名或英文關鍵字），冇就回 nil。
    private static func matchedCategory(in query: String) -> ExpenseCategory? {
        for category in ExpenseCategory.allCases {
            let matchesChinese = query.contains(category.rawValue)
            let matchesEnglish = englishKeywords(for: category).contains { query.contains($0) }
            if matchesChinese || matchesEnglish { return category }
        }
        return nil
    }

    /// v4.1.6：問題入面提到嘅自訂分類，冇就回 nil。
    private static func matchedCustomCategory(in query: String) -> CustomCategory? {
        FeatureStore.customCategories.first { query.contains($0.name.lowercased()) }
    }

    /// v4.1.7：判斷問題係唔係記帳問題（用嚟決定 Gemini 提示模式同數字驗證）。
    /// 條件同 answer() 嘅分支一致，另外加通用記帳意圖關鍵字；
    /// 「今日」單獨唔計（例如「今日天氣點」唔係記帳問題）。
    static func isLedgerQuestion(question: String) -> Bool {
        let query = question.lowercased()
        if query.contains("比上個月") || query.contains("上個月多幾多") || query.contains("同上個月比") || query.contains("compared to last month") || query.contains("vs last month") { return true }
        if query.contains("淨資產") || query.contains("net worth") || query.contains("net assets") { return true }
        if query.contains("邊日") || query.contains("which day") { return true }
        if query.contains("訂閱") || query.contains("subscription") { return true }
        if query.contains("待確認") || query.contains("pending") { return true }
        if query.contains("預算") || query.contains("budget") { return true }
        if query.contains("最大一筆") || query.contains("單筆最大") || query.contains("biggest") || query.contains("largest single") { return true }
        if (query.contains("邊") && (query.contains("多") || query.contains("最大"))) || query.contains("most spent") || query.contains("biggest categor") { return true }
        if query.contains("where") && (query.contains("spend") || query.contains("spent") || query.contains("most")) { return true }
        if query.contains("收入") || query.contains("賺") || query.contains("出糧") || query.contains("income") || query.contains("salary") || query.contains("earn") { return true }
        if query.contains("儲") || query.contains("save") || query.contains("saving") { return true }
        if query.contains("商戶") || query.contains("邊間") || query.contains("merchant") || query.contains("which store") || query.contains("which shop") { return true }
        if query.contains("仲可以洗") || query.contains("可以洗幾多") || query.contains("how much left") || query.contains("how much can i spend") || query.contains("remaining budget") { return true }
        for category in ExpenseCategory.allCases {
            if query.contains(category.rawValue) { return true }
            if englishKeywords(for: category).contains(where: { query.contains($0) }) { return true }
        }
        for custom in FeatureStore.customCategories where query.contains(custom.name.lowercased()) { return true }
        // 通用記帳意圖：問支出／消費／使錢（例如「今個月使咗幾多」）。
        if query.contains("使咗幾多") || query.contains("使幾多") || query.contains("用咗幾多") || query.contains("洗咗幾多") || query.contains("花咗幾多") || query.contains("支出") || query.contains("消費") || query.contains("spend") || query.contains("spent") || query.contains("spending") || query.contains("帳目") || query.contains("ledger") { return true }
        // v4.1.8：今個月／呢個月／本月 × 使咗／用咗／洗咗／花咗 × 幾多。
        if (query.contains("今個月") || query.contains("呢個月") || query.contains("本月")) && (query.contains("使") || query.contains("用") || query.contains("洗") || query.contains("花")) && query.contains("幾多") { return true }
        if (query.contains("今日") || query.contains("今天") || query.contains("today")) && (query.contains("使") || query.contains("洗") || query.contains("支出") || query.contains("消費") || query.contains("spend") || query.contains("spent")) { return true }
        return false
    }

    static func answer(question: String, transactions: [LedgerTransaction]) -> String {
        let query = question.lowercased()
        let en = AppLanguage.isEnglish
        let monthOffset = query.contains("上個月") || query.contains("last month") ? -1 : 0
        let month = LedgerFormat.month(byAdding: monthOffset, to: Date())
        let monthLabel = monthOffset == 0 ? (en ? "This month" : "今個月") : (en ? "Last month" : "上個月")
        let monthLabelLower = monthOffset == 0 ? (en ? "this month" : "今個月") : (en ? "last month" : "上個月")
        let confirmed = LedgerStats.confirmed(transactions, in: month)
        // 轉賬唔計入支出／收入；八達通增值類交易（merchant 含 Octopus / 八達通 + direction transfer）
        // 亦係轉賬，已經喺呢度一併過濾。
        let spending = confirmed.filter { $0.direction != .transfer }
        let expense = LedgerStats.total(spending, direction: .expense)
        let income = LedgerStats.total(spending, direction: .income)

        // v4.1.6：先判斷時間範圍再判斷分類，唔好俾分類 loop 搶先答錯月份。
        // (a) 今日分支：如果同時提到某分類，就只計今日嗰個分類嘅支出。
        if query.contains("今日") || query.contains("今天") || query.contains("today") {
            let today = Calendar.current.startOfDay(for: Date())
            let todayExpense = transactions.filter { $0.status == .confirmed && !$0.isTrashed && $0.direction == .expense && $0.createdAt >= today }
            if let category = matchedCategory(in: query) {
                let total = todayExpense
                    .filter { $0.category == category }
                    .reduce(0) { $0 + FeatureStore.convertedMinor(for: $1) }
                if en {
                    return "Today's spending on \"" + category.localizedLabel + "\" is " + FeatureStore.maskedBalanceText(total) + "."
                }
                return "今日「" + category.rawValue + "」支出 " + FeatureStore.maskedBalanceText(total) + "。"
            }
            if let custom = matchedCustomCategory(in: query) {
                let total = todayExpense
                    .filter { $0.customCategoryName == custom.name }
                    .reduce(0) { $0 + FeatureStore.convertedMinor(for: $1) }
                if en {
                    return "Today's spending on \"" + custom.name + "\" is " + FeatureStore.maskedBalanceText(total) + "."
                }
                return "今日「" + custom.name + "」支出 " + FeatureStore.maskedBalanceText(total) + "。"
            }
            let total = todayExpense
                .reduce(0) { $0 + FeatureStore.convertedMinor(for: $1) }
            if en {
                return "Today's spending is " + FeatureStore.maskedBalanceText(total) + "."
            }
            return "今日支出 " + FeatureStore.maskedBalanceText(total) + "。"
        }
        // (b) 比較分支：今個月同上個月總支出對比（差幾多、升定跌幾多 %）加升得最多嘅分類。
        if query.contains("比上個月") || query.contains("上個月多幾多") || query.contains("同上個月比") || query.contains("compared to last month") || query.contains("vs last month") {
            let thisMonth = LedgerFormat.month(byAdding: 0, to: Date())
            let lastMonth = LedgerFormat.month(byAdding: -1, to: Date())
            let current = LedgerStats.confirmed(transactions, in: thisMonth).filter { $0.direction != .transfer }
            let previous = LedgerStats.confirmed(transactions, in: lastMonth).filter { $0.direction != .transfer }
            let currentExpense = LedgerStats.total(current, direction: .expense)
            let previousExpense = LedgerStats.total(previous, direction: .expense)
            let diff = currentExpense - previousExpense
            let percent = previousExpense > 0 ? Double(diff) / Double(previousExpense) * 100.0 : 0
            var answer: String
            if diff > 0 {
                if en {
                    answer = String(format: "This month's spending is %@, last month's was %@ — up %@ (+%.1f%%).", FeatureStore.maskedBalanceText(currentExpense), FeatureStore.maskedBalanceText(previousExpense), FeatureStore.maskedBalanceText(diff), percent)
                } else {
                    answer = String(format: "今個月支出 %@，上個月 %@，多咗 %@（升咗 %.1f%%）。", FeatureStore.maskedBalanceText(currentExpense), FeatureStore.maskedBalanceText(previousExpense), FeatureStore.maskedBalanceText(diff), percent)
                }
            } else if diff < 0 {
                if en {
                    answer = String(format: "This month's spending is %@, last month's was %@ — down %@ (-%.1f%%).", FeatureStore.maskedBalanceText(currentExpense), FeatureStore.maskedBalanceText(previousExpense), FeatureStore.maskedBalanceText(-diff), -percent)
                } else {
                    answer = String(format: "今個月支出 %@，上個月 %@，少咗 %@（跌咗 %.1f%%）。", FeatureStore.maskedBalanceText(currentExpense), FeatureStore.maskedBalanceText(previousExpense), FeatureStore.maskedBalanceText(-diff), -percent)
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
                let increase = item.total - previousTotal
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

        // v4.1.8 (c) 淨資產：期初結餘＋全部已確認交易（轉賬雙邊），同戶口頁同一套算法。
        if query.contains("淨資產") || query.contains("net worth") || query.contains("net assets") {
            var netAssets = 0
            for (_, opening) in FeatureStore.openingBalances {
                netAssets += FeatureStore.convertedMinor(amountMinor: opening, currencyCode: "HKD")
            }
            for transaction in transactions where transaction.status == .confirmed && !transaction.isTrashed {
                let converted = FeatureStore.convertedMinor(for: transaction)
                if transaction.direction == .income {
                    netAssets += converted
                } else if transaction.direction == .expense {
                    netAssets -= converted
                }
            }
            if en {
                return "Your net assets are " + FeatureStore.maskedBalanceText(netAssets) + " (opening balances plus confirmed transactions)."
            }
            return "你嘅淨資產係 " + FeatureStore.maskedBalanceText(netAssets) + "（期初結餘加已確認交易推算）。"
        }
        // v4.1.8 (d) 邊日使最多：今個月逐日支出加總，揀最高嗰日。
        if query.contains("邊日") || query.contains("which day") {
            var dailyTotals: [Date: Int] = [:]
            for transaction in spending where transaction.direction == .expense {
                let day = Calendar.current.startOfDay(for: transaction.createdAt)
                dailyTotals[day, default: 0] += FeatureStore.convertedMinor(for: transaction)
            }
            if let topDay = dailyTotals.max(by: { $0.value < $1.value }) {
                if en {
                    return "Your highest-spending day " + monthLabelLower + " was " + LedgerFormat.dateTimeText(topDay.key) + ", " + FeatureStore.maskedBalanceText(topDay.value) + "."
                }
                return monthLabel + "使最多嗰日係 " + LedgerFormat.dateTimeText(topDay.key) + "，支出 " + FeatureStore.maskedBalanceText(topDay.value) + "。"
            }
            if en {
                return monthLabel + " has no spending records yet, highest day " + FeatureStore.maskedBalanceText(0) + "."
            }
            return monthLabel + "未有支出紀錄，使最多嗰日支出 " + FeatureStore.maskedBalanceText(0) + "。"
        }
        // v4.1.8 (e) 訂閱每月幾多：定期規則換算做每月總額＋今個月訂閱分類實際支出。
        if query.contains("訂閱") || query.contains("subscription") {
            // 每月等值共用計算（yearly ÷12），唔好將年費當月費。
            let monthlyRuleTotal = SubscriptionDueDate.monthlyTotalMinor(rules: FeatureStore.recurringRules)
            let subscriptionSpent = spending
                .filter { $0.category == .subscription && $0.direction == .expense }
                .reduce(0) { $0 + FeatureStore.convertedMinor(for: $1) }
            if en {
                return "Subscriptions cost about " + FeatureStore.maskedBalanceText(monthlyRuleTotal) + " per month (recurring rules), and you have spent " + FeatureStore.maskedBalanceText(subscriptionSpent) + " on subscriptions " + monthLabelLower + "."
            }
            return "訂閱每月約 " + FeatureStore.maskedBalanceText(monthlyRuleTotal) + "（定期規則計），" + monthLabel + "訂閱實際支出 " + FeatureStore.maskedBalanceText(subscriptionSpent) + "。"
        }
        // v4.1.8 (f) 預算仲剩幾多：預算減今個月支出，超支就講超咗幾多。
        if (query.contains("預算") || query.contains("budget")) && (query.contains("剩") || query.contains("remaining") || query.contains("left")) {
            let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
            if budgetHKD <= 0 {
                if en {
                    return "You haven't set a monthly budget yet. Spending " + monthLabelLower + " is " + FeatureStore.maskedBalanceText(expense) + ". You can set a budget in Ledger → Budget."
                }
                return "你未設定每月預算，" + monthLabel + "支出 " + FeatureStore.maskedBalanceText(expense) + "。可以喺帳目 → 預算設定。"
            }
            let budgetDisplayMinor = FeatureStore.convertedMinor(amountMinor: Int(budgetHKD * 100.0), currencyCode: "HKD")
            let remaining = budgetDisplayMinor - expense
            if remaining >= 0 {
                if en {
                    return "Budget remaining " + monthLabelLower + ": " + FeatureStore.maskedBalanceText(remaining) + " (budget " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + ", spent " + FeatureStore.maskedBalanceText(expense) + ")."
                }
                return monthLabel + "預算仲剩 " + FeatureStore.maskedBalanceText(remaining) + "（預算 " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + "，已支出 " + FeatureStore.maskedBalanceText(expense) + "）。"
            }
            if en {
                return "You are over budget by " + FeatureStore.maskedBalanceText(-remaining) + " " + monthLabelLower + " (budget " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + ", spent " + FeatureStore.maskedBalanceText(expense) + ")."
            }
            return monthLabel + "預算已超支 " + FeatureStore.maskedBalanceText(-remaining) + "（預算 " + FeatureStore.maskedBalanceText(budgetDisplayMinor) + "，已支出 " + FeatureStore.maskedBalanceText(expense) + "）。"
        }
        // v4.1.8 (g) 邊間商戶使最多（要喺「邊度使最多」分類分支之前判斷）。
        if query.contains("商戶") || query.contains("邊間") || query.contains("merchant") || query.contains("which store") || query.contains("which shop") {
            var merchantTotals: [String: Int] = [:]
            for transaction in spending where transaction.direction == .expense {
                merchantTotals[transaction.merchant, default: 0] += FeatureStore.convertedMinor(for: transaction)
            }
            if let topMerchant = merchantTotals.max(by: { $0.value < $1.value }) {
                if en {
                    return "The merchant you spent most on " + monthLabelLower + " is \"" + topMerchant.key + "\" " + FeatureStore.maskedBalanceText(topMerchant.value) + "."
                }
                return monthLabel + "使最多嘅商戶係「" + topMerchant.key + "」" + FeatureStore.maskedBalanceText(topMerchant.value) + "。"
            }
            if en {
                return monthLabel + " has no spending records yet, top merchant " + FeatureStore.maskedBalanceText(0) + "."
            }
            return monthLabel + "未有支出紀錄，使最多嘅商戶支出 " + FeatureStore.maskedBalanceText(0) + "。"
        }
        // v4.1.8 (h) 今個月總支出同義詞：今個月／呢個月／本月 × 使咗／用咗／洗咗／花咗 × 幾多
        // （冇提到分類先入呢度，提到分類就由下面分類分支答）。
        let mentionsMonth = query.contains("今個月") || query.contains("呢個月") || query.contains("本月") || query.contains("this month")
        let mentionsSpendingVerb = query.contains("使") || query.contains("用") || query.contains("洗") || query.contains("花") || query.contains("spent") || query.contains("spend")
        if mentionsMonth && mentionsSpendingVerb && (query.contains("幾多") || query.contains("how much")) && matchedCategory(in: query) == nil && matchedCustomCategory(in: query) == nil {
            if en {
                return monthLabel + " spending is " + FeatureStore.maskedBalanceText(expense) + ", income " + FeatureStore.maskedBalanceText(income) + "."
            }
            return monthLabel + "支出 " + FeatureStore.maskedBalanceText(expense) + "，收入 " + FeatureStore.maskedBalanceText(income) + "。"
        }

        for category in ExpenseCategory.allCases {
            let matchesChinese = query.contains(category.rawValue)
            let matchesEnglish = englishKeywords(for: category).contains { query.contains($0) }
            if matchesChinese || matchesEnglish {
                let total = spending
                    .filter { $0.category == category && $0.direction == .expense }
                    .reduce(0) { $0 + FeatureStore.convertedMinor(for: $1) }
                let count = spending.filter { $0.category == category && $0.direction == .expense }.count
                if en {
                    return monthLabel + " spending on \"" + category.localizedLabel + "\" is " + FeatureStore.maskedBalanceText(total) + ", " + String(count) + " transactions."
                }
                return monthLabel + "「" + category.rawValue + "」支出 " + FeatureStore.maskedBalanceText(total) + "，共 " + String(count) + " 筆。"
            }
        }
        for custom in FeatureStore.customCategories where query.contains(custom.name.lowercased()) {
            let total = spending
                .filter { $0.customCategoryName == custom.name && $0.direction == .expense }
                .reduce(0) { $0 + FeatureStore.convertedMinor(for: $1) }
            if en {
                return monthLabel + " spending on \"" + custom.name + "\" is " + FeatureStore.maskedBalanceText(total) + "."
            }
            return monthLabel + "「" + custom.name + "」支出 " + FeatureStore.maskedBalanceText(total) + "。"
        }
        if query.contains("待確認") || query.contains("pending") {
            let pending = transactions.filter { $0.status == .pending }.count
            if en {
                return "You have " + String(pending) + " pending transactions."
            }
            return "而家有 " + String(pending) + " 筆待確認交易。"
        }
        if query.contains("預算") || query.contains("budget") {
            let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
            if budgetHKD <= 0 {
                if en {
                    return "You haven't set a monthly budget yet. You can set it in Ledger → Budget."
                }
                return "你未設定每月預算，可以喺帳目 → 預算設定。"
            }
            let budgetMinor = Int(budgetHKD * 100.0)
            let budgetDisplayMinor = FeatureStore.convertedMinor(amountMinor: budgetMinor, currencyCode: "HKD")
            let percent = budgetDisplayMinor > 0 ? Double(expense) / Double(budgetDisplayMinor) * 100.0 : 0
            if en {
                return String(format: "%@ spending %@, budget %@, %.1f%% used.", monthLabel, FeatureStore.maskedBalanceText(expense), FeatureStore.maskedBalanceText(budgetDisplayMinor), percent)
            }
            return String(format: "%@支出 %@，預算 %@，已用 %.1f%%。", monthLabel, FeatureStore.maskedBalanceText(expense), FeatureStore.maskedBalanceText(budgetDisplayMinor), percent)
        }
        // v4.1.4：問「最大一筆／最大一筆消費」答單筆最大支出交易（商戶＋金額＋日期），
        // 轉賬已經喺 spending 過濾咗；同 StatsViews.swift biggestExpense 同一套邏輯（只計支出、按換算後金額比）。
        // 放喺通用「邊度使最多」分支之前，免得「最大一筆」被當成分類總額答。
        if query.contains("最大一筆") || query.contains("單筆最大") || query.contains("biggest") || query.contains("largest single") {
            let biggest = spending
                .filter { $0.direction == .expense }
                .max { FeatureStore.convertedMinor(for: $0) < FeatureStore.convertedMinor(for: $1) }
            if let biggest = biggest {
                let amount = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: biggest))
                if en {
                    return monthLabel + "'s biggest expense is \"" + biggest.merchant + "\" " + amount + " (" + LedgerFormat.dateTimeText(biggest.createdAt) + ")."
                }
                return monthLabel + "最大一筆消費係「" + biggest.merchant + "」" + amount + "（" + LedgerFormat.dateTimeText(biggest.createdAt) + "）。"
            }
            if en {
                return monthLabel + " has no spending records."
            }
            return monthLabel + "未有支出紀錄。"
        }
        if (query.contains("邊") && (query.contains("多") || query.contains("最大"))) || query.contains("where") || query.contains("most spent") || query.contains("biggest categor") {
            let totals = LedgerStats.categoryTotals(spending, direction: .expense)
            if let top = totals.first {
                // v4.1.4：呢度答嘅係分類總額，寫明「今個月總額」，同洞察卡「比上個月多咗」分清楚。
                if en {
                    return monthLabel + " top spending category is \"" + top.category.rawValue + "\", total " + FeatureStore.maskedBalanceText(top.total) + "."
                }
                return monthLabel + "使最多嘅分類係「" + top.category.rawValue + "」，" + monthLabel + "總額 " + FeatureStore.maskedBalanceText(top.total) + "。"
            }
            if en {
                return monthLabel + " has no spending records yet, top category " + FeatureStore.maskedBalanceText(0) + "."
            }
            return monthLabel + "未有支出紀錄，使最多嘅分類總額 " + FeatureStore.maskedBalanceText(0) + "。"
        }
        if query.contains("收入") || query.contains("賺") || query.contains("出糧") || query.contains("income") || query.contains("salary") || query.contains("earn") {
            if en {
                return monthLabel + " income " + FeatureStore.maskedBalanceText(income) + ", spending " + FeatureStore.maskedBalanceText(expense) + ", balance " + FeatureStore.maskedBalanceText(income - expense) + "."
            }
            return monthLabel + "收入 " + FeatureStore.maskedBalanceText(income) + "，支出 " + FeatureStore.maskedBalanceText(expense) + "，結餘 " + FeatureStore.maskedBalanceText(income - expense) + "。"
        }
        if query.contains("儲") || query.contains("save") || query.contains("saving") {
            if income <= 0 {
                if en {
                    return monthLabel + " has no income records, so I can't calculate a savings rate."
                }
                return monthLabel + "未有收入紀錄，計唔到儲蓄率。"
            }
            let rate = Double(income - expense) / Double(income) * 100.0
            if en {
                return String(format: "%@ savings rate is about %.1f%% (income %@, spending %@).", monthLabel, rate, FeatureStore.maskedBalanceText(income), FeatureStore.maskedBalanceText(expense))
            }
            return String(format: "%@儲蓄率約 %.1f%%（收入 %@，支出 %@）。", monthLabel, rate, FeatureStore.maskedBalanceText(income), FeatureStore.maskedBalanceText(expense))
        }
        if query.contains("商戶") || query.contains("邊間") || query.contains("merchant") || query.contains("which store") || query.contains("which shop") {
            var totals: [String: Int] = [:]
            for transaction in spending where transaction.direction == .expense {
                totals[transaction.merchant, default: 0] += FeatureStore.convertedMinor(for: transaction)
            }
            let sorted = totals.sorted { $0.value > $1.value }
            if let top = sorted.first {
                if en {
                    return "The merchant you spent most on " + monthLabelLower + " is \"" + top.key + "\" " + FeatureStore.maskedBalanceText(top.value) + "."
                }
                return monthLabel + "使最多嘅商戶係「" + top.key + "」" + FeatureStore.maskedBalanceText(top.value) + "。"
            }
            if en {
                return monthLabel + " has no spending records."
            }
            return monthLabel + "未有支出紀錄。"
        }
        if en {
            return monthLabel + " spending " + FeatureStore.maskedBalanceText(expense) + ", income " + FeatureStore.maskedBalanceText(income) + ". You can ask me: how much did I spend on dining this month, where did I spend the most, how much of my budget have I used, how much did I spend today?"
        }
        return monthLabel + "支出 " + FeatureStore.maskedBalanceText(expense) + "，收入 " + FeatureStore.maskedBalanceText(income) + "。你可以問我：今個月食飯使咗幾多、邊度使最多、預算用咗幾多、今日使咗幾多。"
    }

    /// 俾 AI 摘要用嘅結構化 JSON 字串：今個月 / 上個月分類總數、商戶總數、
    /// 最近 35 筆、戶口結餘、預算使用率。轉賬唔計入支出。
    /// 最近 35 筆只含日期 / 分類 / 商戶 / 金額，唔含 rawMessage、卡尾號、姓名。
    static func aiSummaryJSON(transactions: [LedgerTransaction]) -> String {
        let thisMonth = LedgerFormat.month(byAdding: 0, to: Date())
        let lastMonth = LedgerFormat.month(byAdding: -1, to: Date())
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
                    "category": transaction.customCategoryName.isEmpty ? transaction.categoryRaw : transaction.customCategoryName,
                    "merchant": transaction.merchant,
                    "amountMinor": transaction.amountMinor,
                    "currencyCode": transaction.currencyCode,
                    "direction": transaction.directionRaw
                ]
            }

        var balances: [String: Int] = [:]
        for (account, opening) in FeatureStore.openingBalances {
            // v4.1.6：期初結餘係 HKD 原值，要換算做顯示貨幣先加落已換算嘅交易金額度。
            balances[account] = FeatureStore.convertedMinor(amountMinor: opening, currencyCode: "HKD")
        }
        for transaction in transactions where transaction.status == .confirmed && !transaction.isTrashed && transaction.direction != .transfer {
            let converted = FeatureStore.convertedMinor(for: transaction)
            let signed = transaction.direction == .income ? converted : -converted
            balances[transaction.accountName, default: 0] += signed
        }
        // v4.1.6：已確認轉賬雙邊入賬（同戶口頁一致），目的地為空嘅舊數據跳過。
        for transaction in transactions where transaction.status == .confirmed && !transaction.isTrashed && transaction.direction == .transfer && !transaction.destinationAccount.isEmpty {
            let converted = FeatureStore.convertedMinor(for: transaction)
            balances[transaction.accountName, default: 0] -= converted
            balances[transaction.destinationAccount, default: 0] += converted
        }

        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        let budgetMinor = Int(budgetHKD * 100.0)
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
        var merchantMap: [String: Int] = [:]
        for transaction in spending where transaction.direction == .expense {
            // v4.1.6：唔同貨幣唔可以直接加原值，先換算做顯示貨幣先加總。
            merchantMap[transaction.merchant, default: 0] += FeatureStore.convertedMinor(for: transaction)
        }
        var merchantTotals: [[String: Any]] = []
        for (merchant, total) in merchantMap.sorted(by: { $0.value > $1.value }) {
            merchantTotals.append(["merchant": merchant, "totalMinor": total])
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

#if canImport(WatchConnectivity)
import WatchConnectivity

final class PhoneWatchSession: NSObject, WCSessionDelegate {
    static let shared = PhoneWatchSession()

    func activate() {
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func pushSnapshot(todayExpenseMinor: Int, pendingCount: Int) {
        if WCSession.default.activationState != .activated { return }
        try? WCSession.default.updateApplicationContext([
            "widgetTodayExpenseMinor": todayExpenseMinor,
            "widgetPendingCount": pendingCount
        ])
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(payload: message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handle(payload: userInfo)
    }

    private func handle(payload: [String: Any]) {
        guard let amountMinor = payload["watchExpenseMinor"] as? Int, amountMinor > 0 else { return }
        let merchant = payload["watchMerchant"] as? String ?? "Apple Watch"
        DispatchQueue.main.async {
            let context = SharedModelContainer.shared.mainContext
            let transaction = LedgerTransaction(
                amountMinor: amountMinor,
                currencyCode: "HKD",
                direction: .expense,
                merchant: merchant,
                category: .other,
                fingerprint: "watch-" + UUID().uuidString,
                source: .manual,
                status: .pending,
                accountName: "現金",
                note: "Apple Watch 快速記帳"
            )
            transaction.ledgerName = FeatureStore.currentLedger
            context.insert(transaction)
            try? context.save()
        }
    }
}
#endif
