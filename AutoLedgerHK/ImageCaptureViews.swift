import SwiftUI
import SwiftData
import PhotosUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - v4.1.16 見圖入帳 + 收據配對 + 疑似重複
//
// 見圖入帳：揀相／影相 → 經 RelayConfig 轉發俾 Gemini vision 辨識
// （同 AIChatView.geminiAnswer 同一條 relay：POST JSON、X-Relay-Secret header、
// candidates[0].content.parts[].text 回覆），回 JSON 草稿俾用戶改完先入待確認。
// Gemini 未解鎖（AIPinGate）嗰陣唔會上傳任何相片：照直講明，改用貼上文字
// （BankMessageParser 本機解析）或者手填，相片照樣可以貼住入帳。
// 收據配對：草稿同已確認交易同金額、±3 日、商戶相近嗰陣，可以揀貼相去
// 現有嗰筆，唔使開新交易。疑似重複：DuplicateDetector 純函數，俾列表 badge 用。

// MARK: - 疑似重複偵測（純函數，唔掂 SwiftData context）

enum DuplicateDetector {
    /// 商戶名正規化：細階、去音標、淨係留字母／數字（中文字係 letter，保留）。
    /// 「7-Eleven 」同「7 eleven」會變做同一個 key。
    static func normalizedMerchant(_ merchant: String) -> String {
        let folded = merchant.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        return String(folded.filter { $0.isLetter || $0.isNumber })
    }

    /// 中英商戶描述對照：銀行 descriptor（英文）同 app 通知（中文）
    /// 係同一商戶，唔對照就會 double handling。
    static func canonicalMerchant(_ normalized: String) -> String {
        let aliases: [String: String] = [
            "mcdonalds": "麥當勞", "mcdonaldshk": "麥當勞",
            "parknshop": "百佳", "parknshopsuperstore": "百佳",
            "wellcome": "惠康", "wellcomesupermarket": "惠康",
            "starbucks": "星巴克", "starbuckscoffee": "星巴克",
            "mtr": "港鐵", "mtrcorporation": "港鐵", "octopus": "八達通",
            "watsons": "屈臣氏", "mannings": "萬寧", "sasa": "莎莎",
            "fortress": "豐澤", "broadway": "百老匯",
            "cafedecoral": "大家樂", "fairwood": "大快活",
            "maxims": "美心", "yoshinoya": "吉野家",
            "tamjaisamgor": "譚仔", "tamjai": "譚仔",
            "yata": "一田", "taobao": "淘寶", "taobaocom": "淘寶", "uniqlo": "優衣庫",
            "ikea": "宜家家居", "ikeahongkong": "宜家家居", "circlek": "ok便利店",
            "seveneleven": "7eleven", "7eleven": "7eleven",
            "foodpanda": "foodpanda", "hktvmall": "hktvmall",
            "kfc": "肯德基", "pizzahut": "必勝客",
            "saizeriya": "薩莉亞", "sushiro": "壽司郎",
            "genkisushi": "元氣壽司", "aeon": "aeon",
            "citysuper": "citysuper", "marketplace": "marketplace",
            "decathlon": "迪卡儂", "eslite": "誠品",
            "disneyplus": "disney", "netflix": "netflix",
            "spotify": "spotify", "youtube": "youtube",
            "applecombill": "apple", "itunes": "apple",
            "google": "google", "ppgoogle": "google",
            "paypal": "paypal", "amazon": "amazon",
            "clp": "中電", "clppower": "中電", "oceanpark": "海洋公園",
            "sfexpress": "順豐速運", "netflixcom": "netflix", "hkelectric": "港燈",
            "towngas": "煤氣", "smartone": "數碼通",
            "csl": "csl", "3hk": "3香港", "hkt": "香港電訊",
            "hkbn": "香港寬頻", "kmb": "九巴", "citybus": "城巴",
            "uber": "uber", "deliveroo": "deliveroo", "keeta": "keeta"
        ]
        if let hit = aliases[normalized] { return hit }
        // descriptor 常有尾綴 hk/limited：剝走再查一次
        for suffix in ["hklimited", "limited", "hk"] where normalized.hasSuffix(suffix) {
            let trimmed = String(normalized.dropLast(suffix.count))
            if let hit = aliases[trimmed] { return hit }
        }
        return normalized
    }

    /// 商戶係咪相近：正規化後相同，或者一方包含另一方（短嗰邊至少 2 個字，
    /// 避免「茶」呢啲單字亂配）。任何一邊正規化後係空就唔算相近。
    static func merchantsSimilar(_ first: String, _ second: String) -> Bool {
        let a = normalizedMerchant(first)
        let b = normalizedMerchant(second)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        if canonicalMerchant(a) == canonicalMerchant(b) { return true }
        let shorter = a.count <= b.count ? a : b
        let longer = a.count <= b.count ? b : a
        return shorter.count >= 2 && longer.contains(shorter)
    }

    /// 疑似重複：商戶 alias 正規化後相同（麥當勞對 MCDONALD'S HK 都算）
    /// + amountMinor 相同 + 日期相差唔過 1 日（24 小時）。
    /// 傳咗 currencyCode／direction 嗰陣要埋相同——退款收入、轉賬、
    /// 異幣同金額唔係重複消費，唔好出 badge。
    /// 排除垃圾桶、排除 excludingFingerprint 嗰筆（自己）。純函數，只睇傳入陣列。
    static func suspectedDuplicates(
        merchant: String,
        amountMinor: Int,
        date: Date,
        excludingFingerprint: String? = nil,
        currencyCode: String? = nil,
        direction: TransactionDirection? = nil,
        in transactions: [LedgerTransaction]
    ) -> [LedgerTransaction] {
        let normalized = normalizedMerchant(merchant)
        guard !normalized.isEmpty, amountMinor > 0 else { return [] }
        let key = canonicalMerchant(normalized)
        return transactions.filter { candidate in
            if candidate.isTrashed { return false }
            if let excludingFingerprint = excludingFingerprint,
               candidate.fingerprint == excludingFingerprint { return false }
            guard candidate.amountMinor == amountMinor else { return false }
            if let currencyCode = currencyCode,
               candidate.currencyCode != currencyCode { return false }
            if let direction = direction,
               candidate.direction != direction { return false }
            guard canonicalMerchant(normalizedMerchant(candidate.merchant)) == key
            else { return false }
            return abs(candidate.createdAt.timeIntervalSince(date)) <= 86_400
        }
    }

    /// 用一筆現有交易做基準搵疑似重複：排除自己（同一 object / 同 fingerprint），
    /// 貨幣同方向都要相同。
    static func suspectedDuplicates(
        of transaction: LedgerTransaction,
        in transactions: [LedgerTransaction]
    ) -> [LedgerTransaction] {
        suspectedDuplicates(
            merchant: transaction.merchant,
            amountMinor: transaction.amountMinor,
            date: transaction.createdAt,
            excludingFingerprint: transaction.fingerprint,
            currencyCode: transaction.currencyCode,
            direction: transaction.direction,
            in: transactions
        ).filter { $0 !== transaction }
    }

    static func hasSuspectedDuplicate(
        of transaction: LedgerTransaction,
        in transactions: [LedgerTransaction]
    ) -> Bool {
        !suspectedDuplicates(of: transaction, in: transactions).isEmpty
    }
}

/// 疑似重複 badge：count <= 0 嗰陣乜都唔顯示，可以直接放喺交易行入面。
struct DuplicateBadgeView: View {
    var count: Int
    @AppStorage("appLanguage") private var appLanguage = "system"

    init(count: Int = 1) {
        self.count = count
    }

    init(transaction: LedgerTransaction, in transactions: [LedgerTransaction]) {
        self.count = DuplicateDetector.suspectedDuplicates(of: transaction, in: transactions).count
    }

    var body: some View {
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                Text(label)
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.expense)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.expense.opacity(0.16))
            .clipShape(Capsule())
            .accessibilityLabel(label)
        }
    }

    private var label: String {
        if count > 1 {
            return AppLanguage.text("疑似重複 ×\(count)", "Possible duplicate ×\(count)", code: appLanguage)
        }
        return AppLanguage.text("疑似重複", "Possible duplicate", code: appLanguage)
    }
}

// MARK: - 收據配對（純函數）

enum ReceiptMatcher {
    /// 搵可以貼收據相嘅已確認交易：同金額（amountMinor + currencyCode）、
    /// 日期 ±3 日、商戶相近。草稿商戶係「未知商戶」／空嗰陣，金額＋日期已經
    /// 夠窄，照列出俾用戶自己揀（唔會自動貼）。排序：商戶完全相同行先，
    /// 跟住日期最接近行先。最多回 5 筆。
    static func matches(
        merchant: String,
        amountMinor: Int,
        currencyCode: String,
        date: Date,
        in transactions: [LedgerTransaction]
    ) -> [LedgerTransaction] {
        guard amountMinor > 0 else { return [] }
        let draftKey = DuplicateDetector.normalizedMerchant(merchant)
        let merchantUnknown = draftKey.isEmpty
            || merchant.trimmingCharacters(in: .whitespacesAndNewlines) == BankMessageParser.unknownMerchant
        let candidates = transactions.filter { candidate in
            if candidate.isTrashed { return false }
            // 收據係消費憑證：退款收入／轉賬唔列做可貼相嘅交易。
            guard candidate.direction == .expense else { return false }
            guard candidate.status == .confirmed else { return false }
            guard candidate.amountMinor == amountMinor,
                  candidate.currencyCode == currencyCode else { return false }
            guard abs(candidate.createdAt.timeIntervalSince(date)) <= 3 * 86_400 else { return false }
            if merchantUnknown { return true }
            if candidate.merchant.trimmingCharacters(in: .whitespacesAndNewlines) == BankMessageParser.unknownMerchant {
                return true
            }
            return DuplicateDetector.merchantsSimilar(merchant, candidate.merchant)
        }
        let sorted = candidates.sorted { first, second in
            let firstExact = !draftKey.isEmpty
                && DuplicateDetector.normalizedMerchant(first.merchant) == draftKey
            let secondExact = !draftKey.isEmpty
                && DuplicateDetector.normalizedMerchant(second.merchant) == draftKey
            if firstExact != secondExact { return firstExact }
            return abs(first.createdAt.timeIntervalSince(date))
                < abs(second.createdAt.timeIntervalSince(date))
        }
        return Array(sorted.prefix(5))
    }
}

// MARK: - Gemini vision 回覆解析（容錯）

struct ReceiptDraftFields {
    var merchant: String = ""
    var amountMinor: Int? = nil
    var currencyCode: String = "HKD"
    var category: ExpenseCategory? = nil
    var date: Date? = nil
    var accountName: String? = nil
}

enum GeminiReceiptParser {
    private static let knownCurrencies = ["HKD", "CNY", "JPY", "KRW", "THB", "USD", "EUR", "GBP"]
    private static let presetAccounts = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]

    /// 容錯解析：剝 ```json 圍欄、拎第一個 { 到最後一個 }、
    /// amount 可以係數字或者「HK$1,234.50」字串、currency 可以係符號、
    /// category 可以係中文 raw value 或者英文、date 多種格式。
    /// 解析唔到成個 JSON 回 nil；個別欄位唔啱就留空，唔好成筆失敗。
    static func parse(_ text: String) -> ReceiptDraftFields? {
        guard let jsonText = extractJSONObject(from: text),
              let data = jsonText.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var fields = ReceiptDraftFields()
        if let merchant = stringValue(object["merchant"]) {
            fields.merchant = merchant
        }
        fields.currencyCode = normalizeCurrency(stringValue(object["currency"]))
        fields.amountMinor = amountMinor(from: object["amount"], currencyCode: fields.currencyCode)
        if let categoryText = stringValue(object["category"]) {
            fields.category = category(from: categoryText, merchant: fields.merchant)
        }
        if let dateText = stringValue(object["date"]) {
            fields.date = parseDate(dateText)
        }
        if let accountText = stringValue(object["account"]) {
            fields.accountName = normalizeAccount(accountText)
        }
        return fields
    }

    private static func extractJSONObject(from text: String) -> String? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```JSON", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        return String(cleaned[start...end])
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "null" { return nil }
        return trimmed
    }

    private static func normalizeCurrency(_ raw: String?) -> String {
        guard let raw = raw else { return "HKD" }
        let upper = raw.uppercased()
        for code in knownCurrencies where upper.contains(code) {
            return code
        }
        if raw.contains("港") || upper.contains("HK$") || raw == "$" { return "HKD" }
        if raw.contains("人民幣") || upper.contains("RMB") { return "CNY" }
        if raw.contains("日圓") || raw.contains("日元") || raw.contains("円") || raw.contains("¥") { return "JPY" }
        if raw.contains("韓元") || raw.contains("韓圜") || raw.contains("₩") { return "KRW" }
        if raw.contains("泰銖") || raw.contains("泰幣") || raw.contains("฿") { return "THB" }
        if raw.contains("美元") || upper.contains("US$") { return "USD" }
        if raw.contains("歐元") || raw.contains("€") { return "EUR" }
        if raw.contains("英鎊") || raw.contains("£") { return "GBP" }
        return "HKD"
    }

    private static func amountMinor(from value: Any?, currencyCode: String) -> Int? {
        // 統一經 parseAmountMinor：Gemini 回超大數字（1e30）唔好令 Int() crash，
        // KRW／JPY 零小數位、THB 兩位同其他入帳路徑一致。
        if let number = value as? NSNumber {
            return SplitCalculator.parseAmountMinor(number.stringValue, currencyCode: currencyCode)
        }
        if let text = value as? String {
            let cleaned = text.filter { $0.isNumber || $0 == "." || $0 == "-" }
            return SplitCalculator.parseAmountMinor(cleaned, currencyCode: currencyCode)
        }
        return nil
    }

    private static func category(from raw: String, merchant: String) -> ExpenseCategory? {
        if let exact = ExpenseCategory(rawValue: raw) {
            return exact
        }
        let lower = raw.lowercased()
        let englishMap: [(ExpenseCategory, [String])] = [
            (.dining, ["dining", "food", "restaurant", "meal", "cafe", "coffee"]),
            (.transport, ["transport", "travel", "transit", "taxi", "bus", "train"]),
            (.supermarket, ["supermarket", "grocery", "groceries"]),
            (.convenience, ["convenience"]),
            (.shopping, ["shopping", "retail", "store"]),
            (.entertainment, ["entertainment", "movie", "game"]),
            (.medical, ["medical", "health", "clinic", "pharmacy"]),
            (.home, ["home", "utilities", "utility", "rent"]),
            (.education, ["education", "school", "course"]),
            (.clothing, ["clothing", "fashion", "apparel"]),
            (.subscription, ["subscription"]),
            (.social, ["social", "gift"]),
            (.beauty, ["beauty", "cosmetic"]),
            (.salary, ["salary", "income"]),
            (.misc, ["misc", "miscellaneous"]),
            (.other, ["other"])
        ]
        for (category, keywords) in englishMap where keywords.contains(where: { lower.contains($0) }) {
            return category
        }
        // 中文但唔係 raw value（例如「飲食」）：用返本機規則分類兜底。
        let ruled = BankMessageParser.category(merchant: merchant, message: raw)
        return ruled == .other && merchant.isEmpty ? nil : ruled
    }

    private static func parseDate(_ raw: String) -> Date? {
        let isoFormatter = ISO8601DateFormatter()
        if let date = isoFormatter.date(from: raw) {
            return date
        }
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd HH:mm",
            "yyyy/MM/dd",
            "yyyy年M月d日 HH:mm",
            "yyyy年M月d日",
            "yyyy-MM-dd"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return date
            }
        }
        return nil
    }

    private static func normalizeAccount(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if presetAccounts.contains(trimmed) { return trimmed }
        let lower = trimmed.lowercased()
        if lower == "cash" { return "現金" }
        let inferred = BankMessageParser.inferAccountName(sender: nil, message: trimmed)
        // infer 唔出會回「現金」；原文唔係現金相關字眼就保留原文做自訂戶口名。
        if inferred != "現金" { return inferred }
        return trimmed
    }
}

// MARK: - 見圖入帳主畫面

struct ImageCaptureView: View {
    /// 入帳／貼相成功之後通知上層（例如收起 sheet）。可選。
    var onSaved: (() -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @AppStorage("appLanguage") private var appLanguage = "system"
    @ObservedObject private var pinGate = AIPinGate.shared
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var showCamera = false
    @State private var imageJPEGData: Data? = nil
    @State private var isRecognizing = false
    @State private var hasDraft = false
    @State private var statusMessage = ""
    @State private var errorMessage = ""

    // 草稿欄位（全部可改，改完先入待確認）
    @State private var merchant = ""
    @State private var amountText = ""
    @State private var currencyCode = "HKD"
    @State private var category: ExpenseCategory = .other
    @State private var accountName = "現金"
    @State private var direction: TransactionDirection = .expense
    @State private var draftDate = Date()
    @State private var note = ""
    @State private var rawMessageText: String? = nil

    // 貼上文字後備（未解鎖／辨識失敗嗰陣用），預設收埋
    @State private var showPasteForm = false
    @State private var pastedText = ""
    @State private var showMoreFields = false

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var draftAmountMinor: Int? {
        // 經 parseAmountMinor 擋 inf／超長數字貼上；KRW 零小數位。
        SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode)
    }

    private var receiptMatches: [LedgerTransaction] {
        guard hasDraft, imageJPEGData != nil, let amountMinor = draftAmountMinor else { return [] }
        return ReceiptMatcher.matches(
            merchant: merchant,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            date: draftDate,
            in: transactions
        )
    }

    private var suspectedDuplicateCount: Int {
        guard hasDraft, let amountMinor = draftAmountMinor else { return 0 }
        return DuplicateDetector.suspectedDuplicates(
            merchant: merchant,
            amountMinor: amountMinor,
            date: draftDate,
            in: transactions
        ).count
    }

    private var accountOptions: [String] {
        var options = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]
        for transaction in transactions where !options.contains(transaction.accountName) {
            options.append(transaction.accountName)
        }
        if !accountName.isEmpty, !options.contains(accountName) {
            options.append(accountName)
        }
        return options
    }

    private var currencyOptions: [String] {
        var options = ["HKD", "CNY", "JPY", "KRW", "THB", "USD", "EUR", "GBP"]
        if !options.contains(currencyCode) {
            options.append(currencyCode)
        }
        return options
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Form {
                photoSection
                if !pinGate.unlocked {
                    lockedSection
                }
                if hasDraft {
                    draftSection
                    if !receiptMatches.isEmpty {
                        receiptMatchSection
                    }
                }
                pasteSection
                if !statusMessage.isEmpty || !errorMessage.isEmpty {
                    Section {
                        if !statusMessage.isEmpty {
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundStyle(Theme.income)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !errorMessage.isEmpty {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(Theme.expense)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .tint(Theme.accent)
        }
        .navigationTitle(t("見圖入帳", "Scan to log"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            pinGate.refresh()
            if !pinGate.unlocked {
                showPasteForm = true
            }
        }
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem = newItem else { return }
            Task { @MainActor in
                await loadPickedPhoto(newItem)
            }
        }
        #if canImport(UIKit)
        .sheet(isPresented: $showCamera) {
            CameraImagePicker { image in
                Task { @MainActor in
                    await handlePickedImage(image)
                }
            }
            .ignoresSafeArea()
        }
        #endif
    }

    // MARK: 揀相／影相

    private var photoSection: some View {
        Section(t("收據／付款截圖", "Receipt / payment screenshot")) {
            if let imageJPEGData = imageJPEGData,
               let uiImage = UIImage(data: imageJPEGData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel(t("已揀嘅收據相片", "Selected receipt photo"))
            }
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label(
                    imageJPEGData == nil
                        ? t("揀相片", "Choose a photo")
                        : t("換一張相", "Choose another photo"),
                    systemImage: "photo.on.rectangle"
                )
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(isRecognizing)
            #if canImport(UIKit)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    showCamera = true
                } label: {
                    Label(t("影相", "Take a photo"), systemImage: "camera")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(isRecognizing)
            }
            #endif
            if isRecognizing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(t("Gemini 辨識緊…", "Gemini is reading the image…"))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            } else if imageJPEGData != nil, pinGate.unlocked {
                Button {
                    Task { @MainActor in
                        await recognizeCurrentImage()
                    }
                } label: {
                    Label(t("重新辨識", "Recognise again"), systemImage: "sparkles")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
            Text(pinGate.unlocked
                ? t("相片會經轉發傳去 Gemini 辨識商戶、金額、日期；辨識結果只係草稿，核對修改完先入待確認，相片會貼住嗰筆交易。",
                    "The photo is sent via the relay to Gemini to read the merchant, amount and date. The result is only a draft — check and edit it before saving to pending; the photo stays attached to that transaction.")
                : t("未解鎖 Gemini 嗰陣唔會上傳相片：可以照揀相貼住手填，或者用下面貼上文字。",
                    "While Gemini is locked, no photo is uploaded: you can still attach a photo and fill the fields in yourself, or paste text below."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 未解鎖提示

    private var lockedSection: some View {
        Section {
            Label(
                t("Gemini 未解鎖，見圖辨識用唔到", "Gemini is locked — image recognition is unavailable"),
                systemImage: "lock.fill"
            )
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            Text(t("去「設定 → AI 及私隱」入 developer 密碼解鎖之後，先可以用 Gemini 睇圖入帳。未解鎖期間可以用下面貼上銀行訊息文字，本機解析，唔上傳。",
                   "Unlock Gemini in Settings → AI & Privacy with the developer PIN to use image recognition. Until then, paste a bank message below — it is parsed on-device, nothing is uploaded."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 草稿（可修改）

    private var draftSection: some View {
        Section(t("草稿（核對／修改後入待確認）", "Draft (check / edit, then save to pending)")) {
            if suspectedDuplicateCount > 0 {
                HStack(spacing: 8) {
                    DuplicateBadgeView(count: suspectedDuplicateCount)
                    Text(t("同商戶同金額、±1 日內已經有紀錄，可能係同一筆，入帳前睇清楚。",
                           "Same merchant and amount within ±1 day already exists — this may be the same purchase. Check before saving."))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            TextField(t("商戶", "Merchant"), text: $merchant)
                .foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                TextField(t("金額", "Amount"), text: $amountText)
                    .keyboardType(.decimalPad)
                    .foregroundStyle(Theme.text)
                Picker(t("幣別", "Currency"), selection: $currencyCode) {
                    ForEach(currencyOptions, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Picker(t("分類", "Category"), selection: $category) {
                ForEach(ExpenseCategory.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            Picker(t("戶口", "Account"), selection: $accountName) {
                ForEach(accountOptions, id: \.self) { name in
                    Text(DisplayNames.localized(name)).tag(name)
                }
            }
            DatePicker(
                t("交易日期", "Transaction date"),
                selection: $draftDate,
                displayedComponents: [.date, .hourAndMinute]
            )
            DisclosureGroup(isExpanded: $showMoreFields) {
                Picker(t("類型", "Type"), selection: $direction) {
                    ForEach(TransactionDirection.allCases) { item in
                        Text(item.localizedLabel).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                TextField(t("備註", "Note"), text: $note)
                    .foregroundStyle(Theme.text)
            } label: {
                Text(t("更多（類型／備註）", "More (type / note)"))
                    .foregroundStyle(Theme.text)
            }
            Button {
                saveNewTransaction()
            } label: {
                Text(t("入帳（待確認）", "Save (pending)"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(draftAmountMinor == nil || isRecognizing ? Theme.cardLight : Theme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(draftAmountMinor == nil || isRecognizing)
            if draftAmountMinor == nil {
                Text(t("要填啱金額先入到帳。", "Enter a valid amount to save."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 收據配對

    private var receiptMatchSection: some View {
        Section(t("收據配對：可能係同一筆", "Receipt match: may be the same purchase")) {
            Text(t("以下已確認交易同金額、±3 日內、商戶相近。可以貼相去現有嗰筆，唔使開新交易；唔係同一筆就照上面入新帳。",
                   "These confirmed transactions have the same amount within ±3 days and a similar merchant. Attach the photo to the existing one instead of creating a new transaction — or save as new above if it is a different purchase."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(receiptMatches, id: \.fingerprint) { match in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(match.merchant)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.text)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: match)))
                            .font(.subheadline)
                            .foregroundStyle(match.direction == .income ? Theme.income : Theme.expense)
                            .lineLimit(1)
                    }
                    Text(LedgerFormat.dateTimeText(match.createdAt)
                        + "・" + match.accountName
                        + "・" + match.categoryRaw
                        + (match.receiptPhotoData == nil
                            ? ""
                            : t("・已有收據相", "・already has a receipt photo")))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        attachPhoto(to: match)
                    } label: {
                        Label(
                            match.receiptPhotoData == nil
                                ? t("貼相去呢筆", "Attach photo to this one")
                                : t("用呢張相取代佢嘅收據相", "Replace its receipt photo with this one"),
                            systemImage: "paperclip"
                        )
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .disabled(isRecognizing)
                }
                .padding(.vertical, 2)
            }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 貼上文字後備

    private var pasteSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showPasteForm) {
                TextEditor(text: $pastedText)
                    .frame(minHeight: 88)
                    .foregroundStyle(Theme.text)
                    .scrollContentBackground(.hidden)
                    .background(Theme.cardLight)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel(t("貼上銀行訊息文字", "Paste bank message text"))
                Button {
                    parsePastedText()
                } label: {
                    Label(t("本機解析做草稿", "Parse on-device into a draft"), systemImage: "text.magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text(t("貼銀行／付款 app 嘅訊息文字，本機解析商戶同金額，唔上傳。解析結果同樣係草稿，核對完先入待確認。",
                       "Paste a bank / payment app message; merchant and amount are parsed on-device, nothing is uploaded. The result is a draft to check before saving to pending."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Label(t("貼上文字入帳", "Log from pasted text"), systemImage: "doc.on.clipboard")
                    .foregroundStyle(Theme.text)
            }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - 相片處理

    @MainActor
    private func loadPickedPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            errorMessage = t("讀唔到相片，請揀過另一張。", "Couldn't read that photo — please choose another one.")
            return
        }
        await handlePickedImage(image)
    }

    @MainActor
    private func handlePickedImage(_ image: UIImage) async {
        errorMessage = ""
        statusMessage = ""
        guard let jpeg = Self.downscaledJPEGData(from: image) else {
            errorMessage = t("處理唔到呢張相，請揀過另一張。", "Couldn't process that photo — please choose another one.")
            return
        }
        imageJPEGData = jpeg
        if pinGate.unlocked {
            await recognizeCurrentImage()
        } else {
            // 未解鎖：唔上傳。開一張空白草稿俾用戶手填，相片照貼。
            if !hasDraft {
                resetDraftFields(noteText: t("見圖入帳（手填）", "From photo (filled in manually)"))
            }
            hasDraft = true
            statusMessage = t("Gemini 未解鎖，冇上傳相片。請手填下面欄位，或者用貼上文字解析。",
                              "Gemini is locked, so the photo was not uploaded. Fill in the fields below, or parse pasted text instead.")
        }
    }

    /// 縮到最長邊 1600px、JPEG 0.8：上傳快啲，儲存又唔會太大張，
    /// 收據文字仍然睇得清。順便修正相片方向（renderer 會跟 orientation 畫）。
    private static func downscaledJPEGData(from image: UIImage) -> Data? {
        let maxDimension: CGFloat = 1600
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(size.width, size.height))
        if scale >= 1.0 {
            return image.jpegData(compressionQuality: 0.8)
        }
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }

    // MARK: - Gemini vision（經 relay，格式跟 AIChatView.geminiAnswer）

    @MainActor
    private func recognizeCurrentImage() async {
        guard pinGate.unlocked else {
            errorMessage = t("Gemini 未解鎖，唔會上傳相片辨識。", "Gemini is locked — the photo will not be uploaded for recognition.")
            return
        }
        guard let jpeg = imageJPEGData else { return }
        isRecognizing = true
        errorMessage = ""
        statusMessage = ""
        defer { isRecognizing = false }

        guard let replyText = await Self.geminiVisionReply(jpegData: jpeg) else {
            if !hasDraft {
                resetDraftFields(noteText: t("見圖入帳（手填）", "From photo (filled in manually)"))
                hasDraft = true
            }
            errorMessage = t("Gemini 辨識唔到（可能冇網絡或者服務忙）。相片已保留，可以手填下面欄位、撳「重新辨識」，或者貼上文字解析。",
                             "Gemini couldn't read the image (network or service issue). The photo is kept — fill in the fields below, tap Recognise again, or parse pasted text.")
            showPasteForm = true
            return
        }
        guard let fields = GeminiReceiptParser.parse(replyText) else {
            if !hasDraft {
                resetDraftFields(noteText: t("見圖入帳（手填）", "From photo (filled in manually)"))
                hasDraft = true
            }
            errorMessage = t("Gemini 回覆解析唔到。相片已保留，可以手填下面欄位，或者撳「重新辨識」。",
                             "Couldn't parse Gemini's reply. The photo is kept — fill in the fields below, or tap Recognise again.")
            return
        }
        applyDraft(fields)
        statusMessage = t("辨識完成，請核對商戶、金額、幣別、分類、戶口同日期先入帳。",
                          "Recognition done — please check the merchant, amount, currency, category, account and date before saving.")
    }

    /// 同 AIChatView.geminiAnswer 一樣經 RelayConfig 轉發：
    /// POST {contents:[{parts:[{text},{inline_data:{mime_type,data}}]}]}，
    /// header X-Relay-Secret，回覆 candidates[0].content.parts[].text。
    /// 任何失敗回 nil。絕對唔好將 secret 或者解出嚟嘅網址寫入 log。
    private static func geminiVisionReply(jpegData: Data) async -> String? {
        guard let url = RelayConfig.relayURL, let secret = RelayConfig.relaySecret else { return nil }
        let categoryList = ExpenseCategory.allCases.map { $0.rawValue }.joined(separator: "、")
        let prompt = "你係香港記帳助手。睇呢張收據／付款截圖，抽取一筆交易資料，只回一個 JSON object，唔好加任何解釋或者 markdown 圍欄。格式："
            + "{\"merchant\":\"商戶名\",\"amount\":123.45,\"currency\":\"HKD\",\"category\":\"餐飲\",\"date\":\"2026-12-12 13:30\",\"account\":\"信用卡\"}。"
            + "規則：amount 係實付總額（唔係小計，唔好加貨幣符號，純數字）；currency 用 ISO 代碼（HKD／CNY／JPY／USD／EUR／GBP），睇唔出用 HKD；"
            + "category 只可以係以下其中一個：" + categoryList + "；"
            + "date 用 yyyy-MM-dd HH:mm，睇唔出時間就用 yyyy-MM-dd，完全睇唔出用 null；"
            + "account 係付款方式（現金／八達通／信用卡／銀行／WeChat Pay／AlipayHK／PayMe），睇唔出用 null；"
            + "merchant 睇唔出用 null。唔好作冇喺圖入面出現嘅數字。"
        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt],
                        ["inline_data": ["mime_type": "image/jpeg", "data": jpegData.base64EncodedString()]]
                    ]
                ]
            ]
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        // 圖片辨識慢過純文字對話（嗰邊 15 秒），呢度俾 30 秒。
        request.timeoutInterval = 30
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(secret, forHTTPHeaderField: "X-Relay-Secret")
        request.httpBody = bodyData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else { return nil }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let firstCandidate = candidates.first,
                  let content = firstCandidate["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { return nil }
            let text = parts.compactMap { $0["text"] as? String }.joined()
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        } catch {
            return nil
        }
    }

    // MARK: - 草稿套用／貼上文字

    private func resetDraftFields(noteText: String) {
        merchant = ""
        amountText = ""
        currencyCode = "HKD"
        category = .other
        accountName = "現金"
        direction = .expense
        draftDate = Date()
        note = noteText
        rawMessageText = nil
    }

    private func applyDraft(_ fields: ReceiptDraftFields) {
        merchant = fields.merchant
        currencyCode = fields.currencyCode
        if let amountMinor = fields.amountMinor {
            amountText = Self.amountText(amountMinor: amountMinor, currencyCode: fields.currencyCode)
        } else {
            amountText = ""
        }
        category = fields.category
            ?? (fields.merchant.isEmpty
                ? .other
                : BankMessageParser.category(merchant: fields.merchant, message: ""))
        accountName = fields.accountName ?? "現金"
        direction = .expense
        draftDate = fields.date ?? Date()
        note = t("見圖入帳", "From photo")
        rawMessageText = nil
        hasDraft = true
    }

    private static func amountText(amountMinor: Int, currencyCode: String) -> String {
        SplitCalculator.amountText(amountMinor: amountMinor, currencyCode: currencyCode)
    }

    private func parsePastedText() {
        let text = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        errorMessage = ""
        statusMessage = ""
        switch BankMessageParser.parse(text) {
        case .ignored(let reason):
            errorMessage = t("解析唔到交易：", "Couldn't parse a transaction: ") + reason
                + t("。可以改下文字再試，或者揀相／手填。", ". Edit the text and try again, or use a photo / fill in manually.")
        case .transaction(let parsed):
            merchant = parsed.merchant
            currencyCode = parsed.currencyCode
            amountText = Self.amountText(amountMinor: parsed.amountMinor, currencyCode: parsed.currencyCode)
            category = parsed.category
            accountName = BankMessageParser.inferAccountName(sender: nil, message: text)
            direction = parsed.direction
            draftDate = Date()
            note = t("貼上文字入帳", "From pasted text")
            rawMessageText = text
            hasDraft = true
            statusMessage = parsed.needsReview
                ? t("解析完成（有啲位唔肯定），請核對先入帳。", "Parsed (some fields are uncertain) — please check before saving.")
                : t("解析完成，請核對先入帳。", "Parsed — please check before saving.")
        }
    }

    // MARK: - 入帳／貼相

    private func saveNewTransaction() {
        guard let amountMinor = draftAmountMinor else {
            errorMessage = t("金額唔啱，請填啱金額先入帳。", "Invalid amount — please enter a valid amount first.")
            return
        }
        let finalMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let transaction = LedgerTransaction(
            createdAt: draftDate,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: finalMerchant.isEmpty ? BankMessageParser.unknownMerchant : finalMerchant,
            category: category,
            rawMessage: rawMessageText,
            fingerprint: UUID().uuidString,
            needsReview: true,
            source: .manual,
            status: .pending,
            accountName: accountName.isEmpty ? "現金" : accountName,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            receiptPhotoData: imageJPEGData
        )
        transaction.ledgerName = FeatureStore.currentLedger
        modelContext.insert(transaction)
        do {
            try modelContext.save()
        } catch {
            errorMessage = t("儲存失敗：", "Save failed: ") + error.localizedDescription
            return
        }
        let masked = FeatureStore.maskedBalanceText(
            FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: currencyCode)
        )
        let directionLabel = direction.localizedLabel
        resetAfterSave()
        statusMessage = t("已入待確認隊列：", "Added to pending queue: ")
            + directionLabel + " " + masked + t("。", ".")
        onSaved?()
    }

    private func attachPhoto(to match: LedgerTransaction) {
        guard let jpeg = imageJPEGData else { return }
        let replacing = match.receiptPhotoData != nil
        match.receiptPhotoData = jpeg
        let label = t("收據相已配對", "Receipt photo attached")
        if !match.note.contains(label) {
            match.note = match.note.isEmpty ? label : match.note + "・" + label
        }
        do {
            try modelContext.save()
        } catch {
            errorMessage = t("儲存失敗：", "Save failed: ") + error.localizedDescription
            return
        }
        let merchantName = match.merchant
        let masked = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: match))
        resetAfterSave()
        statusMessage = replacing
            ? t("已取代「\(merchantName)」\(masked) 嗰筆嘅收據相，冇開新交易。",
                "Replaced the receipt photo on \"\(merchantName)\" \(masked) — no new transaction created.")
            : t("已將收據相貼去「\(merchantName)」\(masked) 嗰筆，冇開新交易。",
                "Receipt photo attached to \"\(merchantName)\" \(masked) — no new transaction created.")
        onSaved?()
    }

    private func resetAfterSave() {
        pickerItem = nil
        imageJPEGData = nil
        hasDraft = false
        errorMessage = ""
        pastedText = ""
        resetDraftFields(noteText: "")
    }
}

// MARK: - 相機（UIImagePickerController representable）

#if canImport(UIKit)
private struct CameraImagePicker: UIViewControllerRepresentable {
    var onImagePicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onImagePicked: onImagePicked, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onImagePicked: (UIImage) -> Void
        private let dismiss: () -> Void

        init(onImagePicked: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onImagePicked = onImagePicked
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            dismiss()
            if let image = info[.originalImage] as? UIImage {
                onImagePicked(image)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}
#endif
