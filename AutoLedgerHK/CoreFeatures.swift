import Foundation
import SwiftData
import UserNotifications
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
}

struct SavingsGoal: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var targetMinor: Int
    var savedMinor: Int = 0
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

    static func hkdEquivalent(amountMinor: Int, currencyCode: String) -> Int {
        if currencyCode == "HKD" { return amountMinor }
        let rate = exchangeRates[currencyCode] ?? 1.0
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
        let displayRate = exchangeRates[display] ?? 1.0
        if displayRate <= 0 { return hkdMinor }
        let displayMajor = Double(hkdMinor) / 100.0 / displayRate
        let multiplier = display == "JPY" ? 1.0 : 100.0
        return Int((displayMajor * multiplier).rounded())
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
        for card in FeatureStore.cardRules {
            scheduleMonthly(
                identifier: "card-due-" + card.id,
                title: AppLanguage.text("信用卡還款提醒", "Credit card payment reminder"),
                body: card.name + AppLanguage.text(" 還款日係每月 ", " payment due on day ") + String(card.dueDay) + AppLanguage.text(" 號，記得還款。", " each month. Don't forget to pay."),
                day: card.dueDay
            )
            scheduleMonthly(
                identifier: "card-statement-" + card.id,
                title: AppLanguage.text("信用卡截數提醒", "Credit card statement reminder"),
                body: card.name + AppLanguage.text(" 今日截數，留意今期結欠。", " statement closes today — check this month's balance."),
                day: card.statementDay
            )
        }
    }

    @MainActor
    static func checkBudgetAndAnomaly(context: ModelContext, newTransaction: LedgerTransaction) {
        if newTransaction.direction == .expense && newTransaction.currencyCode == "HKD" {
            let amountHKD = Double(newTransaction.amountMinor) / 100.0
            if amountHKD >= FeatureStore.anomalyThresholdHKD {
                notify(
                    title: AppLanguage.text("異常消費提醒", "Unusual spending alert"),
                    body: newTransaction.merchant + AppLanguage.text(" 支出 ", " spent ") + LedgerFormat.hkd(newTransaction.amountMinor) + AppLanguage.text("，請核對。", " — please check."),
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
        let budgetMinor = Int(budgetHKD * 100.0)
        let key = "budgetAlerted-" + LedgerFormat.monthKey(month)
        let alerted = UserDefaults.standard.integer(forKey: key)
        if expense >= budgetMinor && alerted < 2 {
            notify(title: AppLanguage.text("預算超支提醒", "Budget exceeded"), body: AppLanguage.text("今個月支出已超出預算 ", "This month's spending has exceeded your budget ") + LedgerFormat.hkd(budgetMinor) + AppLanguage.text("。", "."), identifier: key + "-100")
            UserDefaults.standard.set(2, forKey: key)
        } else if Double(expense) >= Double(budgetMinor) * 0.8 && alerted < 1 {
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
            } else {
                if rule.lastGeneratedMonth == monthKey { continue }
                if today < rule.dayOfMonth { continue }
                isDue = true
                nextDue = rule.nextDate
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
            rules[index].lastGeneratedMonth = monthKey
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
    /// 收據相片唔入 JSON backup：CodingKeys 刻意唔包佢，encode / decode 都會略過。
    var receiptPhotoData: Data? = nil

    private enum CodingKeys: String, CodingKey {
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
}

enum BackupHelper {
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
            ledgers: FeatureStore.ledgers
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(backup)
    }

    @MainActor
    static func restore(data: Data, context: ModelContext) -> String {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(LedgerBackupFile.self, from: data) else {
            return AppLanguage.text("檔案格式唔啱，唔係本 app 嘅備份檔。", "File format doesn't match — this isn't a backup file from this app.")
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
            transaction.receiptPhotoData = item.receiptPhotoData
            context.insert(transaction)
            inserted += 1
        }
        FeatureStore.openingBalances = backup.openingBalances
        FeatureStore.customCategories = backup.customCategories
        FeatureStore.recurringRules = backup.recurringRules
        FeatureStore.cardRules = backup.cardRules
        FeatureStore.savingsGoals = backup.savingsGoals
        if !backup.ledgers.isEmpty {
            FeatureStore.ledgers = backup.ledgers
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
        var inserted = 0
        var skipped = 0
        for line in lines {
            let fields = splitCSVLine(line)
            if fields.count < 2 { skipped += 1; continue }
            let joined = fields.joined(separator: " ")
            if joined.contains("日期") && joined.contains("金額") { continue }
            if joined.lowercased().contains("date") && joined.lowercased().contains("amount") { continue }
            guard let parsed = parseStatementLine(fields: fields) else {
                skipped += 1
                continue
            }
            let fingerprint = BankMessageParser.fingerprint(for: "statement|" + line)
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint }
            )
            let existing = (try? context.fetch(descriptor)) ?? []
            if !existing.isEmpty { skipped += 1; continue }
            let transaction = LedgerTransaction(
                createdAt: parsed.date,
                amountMinor: parsed.amountMinor,
                currencyCode: "HKD",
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

    private static func splitCSVLine(_ line: String) -> [String] {
        if line.contains(",") {
            return line.components(separatedBy: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\t")) }
        }
        return line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
    }

    private struct ParsedLine {
        var date: Date
        var merchant: String
        var amountMinor: Int
        var direction: TransactionDirection
    }

    private static func parseStatementLine(fields: [String]) -> ParsedLine? {
        var date: Date? = nil
        var amount: Double? = nil
        var merchantParts: [String] = []
        // v4.1.4：CSV 匯入有日期欄就用嗰個日期（唔再預設今日）；常見格式都試埋，
        // 包括帶時間嘅日期，解析到先當係日期欄，解析唔到先當商戶／金額。
        let dateFormats = ["yyyy-MM-dd", "yyyy/MM/dd", "dd/MM/yyyy", "MM/dd/yyyy", "yyyy年M月d日", "dd-MM-yyyy", "yyyy.MM.dd", "d/M/yyyy", "yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy/MM/dd HH:mm", "yyyy/MM/dd HH:mm:ss", "dd-MMM-yyyy", "d MMM yyyy"]
        for field in fields {
            if date == nil {
                var matched = false
                for format in dateFormats {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = format
                    if let value = formatter.date(from: field) {
                        date = value
                        matched = true
                        break
                    }
                }
                if matched { continue }
            }
            let cleaned = field.replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "HK$", with: "")
                .replacingOccurrences(of: "HKD", with: "")
                .replacingOccurrences(of: "$", with: "")
                .trimmingCharacters(in: .whitespaces)
            if let value = Double(cleaned), cleaned.contains(".") || abs(value) >= 1 {
                if amount == nil || abs(value) > abs(amount ?? 0) {
                    amount = value
                    continue
                }
            }
            if !field.isEmpty {
                merchantParts.append(field)
            }
        }
        guard let finalDate = date, let finalAmount = amount, finalAmount != 0 else {
            return nil
        }
        let merchant = merchantParts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return ParsedLine(
            date: finalDate,
            merchant: merchant.isEmpty ? "月結單交易" : merchant,
            amountMinor: Int((abs(finalAmount) * 100.0).rounded()),
            direction: finalAmount < 0 ? .expense : .income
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

        for category in ExpenseCategory.allCases {
            let matchesChinese = query.contains(category.rawValue)
            let matchesEnglish = englishKeywords(for: category).contains { query.contains($0) }
            if matchesChinese || matchesEnglish {
                let total = spending
                    .filter { $0.category == category && $0.direction == .expense }
                    .reduce(0) { $0 + FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
                let count = spending.filter { $0.category == category }.count
                if en {
                    return monthLabel + " spending on \"" + category.rawValue + "\" is " + FeatureStore.maskedBalanceText(total) + ", " + String(count) + " transactions."
                }
                return monthLabel + "「" + category.rawValue + "」支出 " + FeatureStore.maskedBalanceText(total) + "，共 " + String(count) + " 筆。"
            }
        }
        for custom in FeatureStore.customCategories where query.contains(custom.name.lowercased()) {
            let total = spending
                .filter { $0.customCategoryName == custom.name && $0.direction == .expense }
                .reduce(0) { $0 + FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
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
                .max { FeatureStore.convertedMinor(amountMinor: $0.amountMinor, currencyCode: $0.currencyCode) < FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
            if let biggest = biggest {
                let amount = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: biggest.amountMinor, currencyCode: biggest.currencyCode))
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
                return monthLabel + " has no spending records."
            }
            return monthLabel + "未有支出紀錄。"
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
        if query.contains("今日") || query.contains("今天") || query.contains("today") {
            let today = Calendar.current.startOfDay(for: Date())
            // v4.1.4：唔再只計 HKD，全部貨幣換算做顯示貨幣先加總。
            let total = transactions
                .filter { $0.status == .confirmed && $0.direction == .expense && $0.createdAt >= today }
                .reduce(0) { $0 + FeatureStore.convertedMinor(amountMinor: $1.amountMinor, currencyCode: $1.currencyCode) }
            if en {
                return "Today's spending is " + FeatureStore.maskedBalanceText(total) + "."
            }
            return "今日支出 " + FeatureStore.maskedBalanceText(total) + "。"
        }
        if query.contains("商戶") || query.contains("邊間") || query.contains("merchant") || query.contains("which store") || query.contains("which shop") {
            var totals: [String: Int] = [:]
            for transaction in spending where transaction.direction == .expense {
                totals[transaction.merchant, default: 0] += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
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
            balances[account] = opening
        }
        for transaction in transactions where transaction.status == .confirmed && transaction.direction != .transfer {
            let converted = FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
            let signed = transaction.direction == .income ? converted : -converted
            balances[transaction.accountName, default: 0] += signed
        }

        let budgetHKD = UserDefaults.standard.double(forKey: "monthlyBudgetHKD")
        let budgetMinor = Int(budgetHKD * 100.0)
        let thisExpense = thisMonthSummary["expenseMinor"] as? Int ?? 0
        let budgetUsageRate: Double = budgetMinor > 0 ? Double(thisExpense) / Double(budgetMinor) : 0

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
            merchantMap[transaction.merchant, default: 0] += transaction.amountMinor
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
