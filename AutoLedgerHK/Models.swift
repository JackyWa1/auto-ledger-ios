import Foundation
import SwiftData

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
        TransactionDirection(rawValue: directionRaw) ?? .expense
    }

    var category: ExpenseCategory {
        ExpenseCategory(rawValue: categoryRaw) ?? .other
    }

    var source: TransactionSource {
        TransactionSource(rawValue: sourceRaw) ?? .manual
    }

    var status: TransactionStatus {
        get { TransactionStatus(rawValue: statusRaw) ?? .confirmed }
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
        let divisor = currencyCode == "JPY" ? 1.0 : 100.0
        return Double(amountMinor) / divisor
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
        let fractionDigits = currencyCode == "JPY" ? 0 : 2
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        let divisor = currencyCode == "JPY" ? 1.0 : 100.0
        let number = NSNumber(value: Double(amountMinor) / divisor)
        let amountText = formatter.string(from: number) ?? "\(amountMinor)"
        return "\(currencyCode) \(amountText)"
    }
}

// MARK: - 共用 ModelContainer

/// App UI 同 App Intent 共用同一個 SwiftData store。
/// App Intent 喺背景執行嗰陣，靠呢個 singleton 寫入同一個資料庫。
enum SharedModelContainer {
    static let shared: ModelContainer = {
        do {
            #if DEBUG
            // UI 截圖測試：in-memory store + 示範資料，唔掂真資料。
            if UITestSupport.isEnabled {
                let container = try ModelContainer(
                    for: LedgerTransaction.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
                MainActor.assumeIsolated {
                    UITestSupport.seed(into: container)
                }
                return container
            }
            #endif
            return try ModelContainer(for: LedgerTransaction.self)
        } catch {
            fatalError("無法建立 SwiftData 資料庫：\(error)")
        }
    }()
}

// MARK: - 匯入邏輯（去重 + 入帳）

enum ImportOutcome: Equatable {
    case inserted(summary: String, needsReview: Bool)
    case duplicate
    case ignored(reason: String)

    var dialogText: String {
        switch self {
        case .inserted(let summary, let needsReview):
            if AppLanguage.isEnglish {
                return needsReview ? "Added to pending (please check): \(summary)" : "Added to pending: \(summary)"
            }
            return needsReview ? "已加入待確認（請核對）：\(summary)" : "已加入待確認：\(summary)"
        case .duplicate:
            return AppLanguage.text("呢條訊息之前已經記過，唔重複入帳。", "This message was already recorded — not added again.")
        case .ignored(let reason):
            return AppLanguage.text("冇入帳：", "Not added: ") + reason + AppLanguage.text("。", ".")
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
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint }
            )
            if let existing = try? context.fetch(descriptor), !existing.isEmpty {
                return .duplicate
            }

            var finalCategory = parsed.category
            var finalAccount = BankMessageParser.inferAccountName(sender: sender, message: message)
            var customName = ""
            if let learned = FeatureStore.learned(for: parsed.merchant) {
                if let learnedCategory = ExpenseCategory(rawValue: learned.categoryRaw) {
                    finalCategory = learnedCategory
                } else {
                    customName = learned.categoryRaw
                }
                finalAccount = learned.accountName
            }
            let autoConfirm = FeatureStore.shouldAutoConfirm(
                merchant: parsed.merchant,
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode
            )
            let transaction = LedgerTransaction(
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode,
                direction: parsed.direction,
                merchant: parsed.merchant,
                category: finalCategory,
                cardLast4: parsed.cardLast4,
                sender: sender,
                rawMessage: message,
                fingerprint: parsed.fingerprint,
                needsReview: parsed.needsReview && !autoConfirm,
                source: source,
                status: autoConfirm ? .confirmed : .pending,
                accountName: finalAccount
            )
            transaction.ledgerName = FeatureStore.currentLedger
            transaction.customCategoryName = customName
            if let merged = TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: transaction) {
                return merged
            }
            TransactionImporter.applyRefundMatching(context: context, transaction: transaction)
            context.insert(transaction)
            do {
                try context.save()
            } catch {
                return .ignored(reason: "儲存失敗：\(error.localizedDescription)")
            }
            NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
            NotificationHelper.notifyCapture(transaction: transaction)
            // v4.1.7：規則認唔出分類嗰陣，背景問 AI 建議分類（只傳商戶名）。
            AICategorySuggester.classifyIfNeeded(transaction: transaction)

            let amountText = LedgerTransaction.format(
                amountMinor: parsed.amountMinor,
                currencyCode: parsed.currencyCode
            )
            let summary = "\(parsed.direction.localizedLabel) \(amountText)・\(parsed.merchant)（\(parsed.category.rawValue)）"
            return .inserted(summary: summary, needsReview: parsed.needsReview)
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
        if let providedDate = dateText {
            dateSeed = providedDate
        } else {
            let minuteBucket = Int(Date().timeIntervalSince1970 / 60)
            dateSeed = "minute-\(minuteBucket)"
        }
        let fingerprintSeed = [
            amountText ?? "",
            merchantText ?? "",
            cardText ?? "",
            nameText ?? "",
            appText ?? "",
            titleText ?? "",
            subtitleText ?? "",
            bodyText ?? "",
            dateSeed
        ].joined(separator: "|")
        let fingerprint = BankMessageParser.fingerprint(for: fingerprintSeed)

        // 1. 通知文字解析到交易：用 parser 結果，商戶／戶口可以用捷徑欄位補強。
        if !combined.isEmpty {
            switch BankMessageParser.parse(combined) {
            case .transaction(let parsed):
                var finalMerchant = parsed.merchant
                if finalMerchant == BankMessageParser.unknownMerchant {
                    finalMerchant = merchantText ?? nameText ?? titleText ?? BankMessageParser.unknownMerchant
                }
                let accountSeed = [appText ?? "", cardText ?? "", nameText ?? "", combined].joined(separator: " ")
                return insertPending(
                    createdAt: createdAt,
                    amountMinor: parsed.amountMinor,
                    currencyCode: parsed.currencyCode,
                    direction: parsed.direction,
                    merchant: finalMerchant,
                    category: parsed.category,
                    cardLast4: parsed.cardLast4 ?? cardText.flatMap { BankMessageParser.cardLast4(fromCardText: $0) },
                    sender: appText,
                    rawMessage: combined,
                    fingerprint: fingerprint,
                    needsReview: parsed.needsReview || finalMerchant == BankMessageParser.unknownMerchant,
                    accountName: BankMessageParser.inferAccountName(sender: appText, message: accountSeed)
                )
            case .ignored(let reason):
                // 驗證碼類通知唔好再用金額欄位兜底入帳。
                if amountText == nil {
                    return .ignored(reason: reason)
                }
            }
        }

        // 2. 錢包點卡等情況：用金額欄位直接入帳。
        guard let providedAmount = amountText,
              let parsedAmount = BankMessageParser.parseAmountString(providedAmount) else {
            return .ignored(reason: AppLanguage.text("搵唔到金額，請檢查捷徑有冇接駁金額或者通知內文", "No amount found — check whether the Shortcut passes the amount or the notification text"))
        }

        let finalMerchant = merchantText ?? nameText ?? titleText ?? BankMessageParser.unknownMerchant
        let directionText = [nameText ?? "", titleText ?? "", subtitleText ?? "", bodyText ?? ""].joined(separator: " ")
        // v4.1.6：先檢查轉賬字眼（增值／還款／轉賬／轉帳／top-up／transfer），
        // 有就方向 .transfer，避免八達通增值／信用卡還款被當成支出；冇先至用收入判斷。
        let lowerDirectionText = directionText.lowercased()
        let isTransfer = lowerDirectionText.contains("增值")
            || lowerDirectionText.contains("還款")
            || lowerDirectionText.contains("轉賬")
            || lowerDirectionText.contains("轉帳")
            || lowerDirectionText.contains("top-up")
            || lowerDirectionText.contains("top up")
            || lowerDirectionText.contains("transfer")
        let direction: TransactionDirection = isTransfer ? .transfer : (BankMessageParser.looksLikeIncome(directionText) ? .income : .expense)
        let accountSeed = [appText ?? "", cardText ?? "", nameText ?? "", finalMerchant].joined(separator: " ")
        let rawParts = [combined, cardText ?? ""].filter { !$0.isEmpty }
        return insertPending(
            createdAt: createdAt,
            amountMinor: parsedAmount.amountMinor,
            currencyCode: parsedAmount.currencyCode,
            direction: direction,
            merchant: finalMerchant,
            category: BankMessageParser.category(merchant: finalMerchant, message: directionText),
            cardLast4: cardText.flatMap { BankMessageParser.cardLast4(fromCardText: $0) },
            sender: appText,
            rawMessage: rawParts.isEmpty ? nil : rawParts.joined(separator: "\n"),
            fingerprint: fingerprint,
            needsReview: finalMerchant == BankMessageParser.unknownMerchant,
            accountName: BankMessageParser.inferAccountName(sender: appText, message: accountSeed)
        )
    }

    private static func cleaned(_ value: String?) -> String? {
        guard let value = value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseShortcutDate(_ text: String?) -> Date? {
        guard let text = text else { return nil }
        let isoFormatter = ISO8601DateFormatter()
        if let parsed = isoFormatter.date(from: text) {
            return parsed
        }
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd HH:mm",
            "yyyy年M月d日 HH:mm",
            "yyyy-MM-dd"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone.current
            formatter.dateFormat = format
            if let parsed = formatter.date(from: text) {
                return parsed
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
        needsReview: Bool,
        accountName: String
    ) -> ImportOutcome {
        let context = SharedModelContainer.shared.mainContext
        // v4.1.6：去重唔再排除垃圾桶——垃圾桶入面嘅紀錄都擋住重入。
        let descriptor = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { $0.fingerprint == fingerprint }
        )
        if let existing = try? context.fetch(descriptor), !existing.isEmpty {
            return .duplicate
        }
        var finalCategory = category
        var finalAccount = accountName
        var customName = ""
        if let learned = FeatureStore.learned(for: merchant) {
            if let learnedCategory = ExpenseCategory(rawValue: learned.categoryRaw) {
                finalCategory = learnedCategory
            } else {
                customName = learned.categoryRaw
            }
            finalAccount = learned.accountName
        }
        let autoConfirm = FeatureStore.shouldAutoConfirm(
            merchant: merchant,
            amountMinor: amountMinor,
            currencyCode: currencyCode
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
            needsReview: needsReview && !autoConfirm,
            source: .shortcut,
            status: autoConfirm ? .confirmed : .pending,
            accountName: finalAccount
        )
        transaction.ledgerName = FeatureStore.currentLedger
        transaction.customCategoryName = customName
        if let merged = mergeDuplicateIfNeeded(context: context, candidate: transaction) {
            return merged
        }
        applyRefundMatching(context: context, transaction: transaction)
        context.insert(transaction)
        do {
            try context.save()
        } catch {
            return .ignored(reason: "儲存失敗：\(error.localizedDescription)")
        }
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
        NotificationHelper.notifyCapture(transaction: transaction)
        // v4.1.7：規則認唔出分類嗰陣，背景問 AI 建議分類（只傳商戶名）。
        AICategorySuggester.classifyIfNeeded(transaction: transaction)
        let amountText = LedgerTransaction.format(amountMinor: amountMinor, currencyCode: currencyCode)
        let summary = "\(direction.localizedLabel) \(amountText)・\(merchant)（\(finalCategory.rawValue)）"
        return .inserted(summary: summary, needsReview: needsReview)
    }
}

// MARK: - 重複合併 + 退款配對

extension TransactionImporter {
    /// 同一筆消費同時有點卡同通知：金額/貨幣/方向相同、商戶相近、10 分鐘內，合併唔重複入。
    @MainActor
    static func mergeDuplicateIfNeeded(context: ModelContext, candidate: LedgerTransaction) -> ImportOutcome? {
        let descriptor = FetchDescriptor<LedgerTransaction>(
            sortBy: [SortDescriptor(\LedgerTransaction.createdAt, order: .reverse)]
        )
        guard let recent = try? context.fetch(descriptor) else { return nil }
        for existing in recent.filter({ !$0.isTrashed }).prefix(50) {
            if existing.fingerprint == candidate.fingerprint { continue }
            if existing.amountMinor != candidate.amountMinor { continue }
            if existing.currencyCode != candidate.currencyCode { continue }
            if existing.directionRaw != candidate.directionRaw { continue }
            let interval = abs(existing.createdAt.timeIntervalSince(candidate.createdAt))
            if interval > 600 { continue }
            let sameMerchant = existing.merchant.lowercased() == candidate.merchant.lowercased()
            let unknownMerchant = existing.merchant == BankMessageParser.unknownMerchant
                || candidate.merchant == BankMessageParser.unknownMerchant
            // v4.1.6：純粹「其中一方係未知商戶」唔再係合併條件，否則兩筆唔同嘅
            // $50 未知商戶消費會被食一筆。第一條路徑要同時有至少一項強證據：
            // (a) 同商戶而且唔係未知商戶；(b) 同一 sender；(c) 同一卡尾號；
            // (d) 兩邊 rawMessage 都包含同一金額字串。
            let sameKnownMerchant = sameMerchant && !unknownMerchant
            let sameSender = existing.sender != nil && candidate.sender != nil
                && existing.sender?.lowercased() == candidate.sender?.lowercased()
            let sameCardLast4 = existing.cardLast4 != nil && candidate.cardLast4 != nil
                && existing.cardLast4 == candidate.cardLast4
            let mergeAmountText = String(format: "%.2f", candidate.amountMajor)
            let mergeFormattedAmountText = LedgerTransaction.format(amountMinor: candidate.amountMinor, currencyCode: candidate.currencyCode)
            let sameAmountStringForMerge = [existing.rawMessage, candidate.rawMessage].allSatisfy { raw in
                guard let raw = raw else { return false }
                return raw.contains(mergeAmountText) || raw.contains(mergeFormattedAmountText)
            }
            if sameKnownMerchant || sameSender || sameCardLast4 || sameAmountStringForMerge {
                if existing.merchant == BankMessageParser.unknownMerchant
                    && candidate.merchant != BankMessageParser.unknownMerchant {
                    existing.merchant = candidate.merchant
                }
                if !existing.note.contains("已合併重複通知") {
                    existing.note = existing.note.isEmpty ? "已合併重複通知" : existing.note + "・已合併重複通知"
                }
                try? context.save()
                return .duplicate
            }
            // 跨 app 重複通知：金額 + 貨幣 + 方向相同、10 分鐘內、來源 app 唔同、
            // 商戶唔同（例如 Mox 通知商戶係 "OCTOPUS"，八達通通知商戶係 "八達通"）。
            // 條件：其中一方商戶係八達通 / OCTOPUS / 未知商戶，
            // 或者兩邊 rawMessage 都包含同一金額字串。
            let sendersDiffer = existing.sender?.lowercased() != candidate.sender?.lowercased()
                && (existing.sender != nil || candidate.sender != nil)
            let merchantsDiffer = existing.merchant.lowercased() != candidate.merchant.lowercased()
            if sendersDiffer && merchantsDiffer {
                let octopusInvolved = [existing.merchant, candidate.merchant].contains { name in
                    let lowerName = name.lowercased()
                    return lowerName.contains("octopus") || name.contains("八達通")
                        || name == BankMessageParser.unknownMerchant
                }
                let amountText = String(format: "%.2f", candidate.amountMajor)
                let formattedAmountText = LedgerTransaction.format(amountMinor: candidate.amountMinor, currencyCode: candidate.currencyCode)
                let sameAmountString = [existing.rawMessage, candidate.rawMessage].allSatisfy { raw in
                    guard let raw = raw else { return false }
                    return raw.contains(amountText) || raw.contains(formattedAmountText)
                }
                if octopusInvolved || sameAmountString {
                    if candidate.merchant != BankMessageParser.unknownMerchant
                        && candidate.merchant.count > existing.merchant.count {
                        existing.merchant = candidate.merchant
                    }
                    if !existing.note.contains("已合併重複通知") {
                        existing.note = existing.note.isEmpty ? "已合併重複通知" : existing.note + "・已合併重複通知"
                    }
                    try? context.save()
                    return .duplicate
                }
            }
        }
        return nil
    }

    /// 退款配對：收入交易同之前同商戶同金額支出配對，備註標記。
    @MainActor
    static func applyRefundMatching(context: ModelContext, transaction: LedgerTransaction) {
        if transaction.direction != .income { return }
        let descriptor = FetchDescriptor<LedgerTransaction>(
            sortBy: [SortDescriptor(\LedgerTransaction.createdAt, order: .reverse)]
        )
        guard let all = try? context.fetch(descriptor) else { return }
        for existing in all.prefix(200) {
            if existing.direction == .expense
                && existing.amountMinor == transaction.amountMinor
                && existing.currencyCode == transaction.currencyCode
                && existing.merchant.lowercased() == transaction.merchant.lowercased() {
                let label = "退款配對：" + existing.merchant
                transaction.note = transaction.note.isEmpty ? label : transaction.note + "・" + label
                return
            }
        }
    }
}
