import SwiftUI
import SwiftData
import PhotosUI
import UIKit

// MARK: - 標籤儲存（LedgerTransaction 數據層未有 tags 欄位，
// 用 UserDefaults sidecar：allTags 存全部標籤，transactionTags 以 fingerprint 做 key，
// 唔改 model 欄位定義。日後數據層加咗 tags 欄位，可以直接改用佢。）

enum TagStore {
    static var allTags: [String] {
        get { UserDefaults.standard.stringArray(forKey: "allTags") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "allTags") }
    }

    // Round14：解碼快取（以原始 Data 驗證，外部直接寫 UserDefaults
    // 都唔會讀到舊值）。以前 tags(for:) 每行都 decode 成個 map——
    // 列表每行、搜尋／標籤篩選每筆都中一次，5000 筆 × 成個 map
    // 係 O(N × tags) 嘅隱形 O(N²)。
    private static let mapCacheLock = NSLock()
    // Round15：mapCacheLock 守住，標 nonisolated(unsafe) 俾 Swift 6
    // concurrency checking 唔好當佢係唔安全嘅 static mutable state。
    private nonisolated(unsafe) static var mapCache: (data: Data, value: [String: [String]])? = nil

    private static var map: [String: [String]] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "transactionTags") else {
                mapCacheLock.lock()
                mapCache = nil
                mapCacheLock.unlock()
                return [:]
            }
            mapCacheLock.lock()
            if let cached = mapCache, cached.data == data {
                let value = cached.value
                mapCacheLock.unlock()
                return value
            }
            mapCacheLock.unlock()
            let decoded = (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
            mapCacheLock.lock()
            mapCache = (data: data, value: decoded)
            mapCacheLock.unlock()
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "transactionTags")
                mapCacheLock.lock()
                mapCache = (data: data, value: newValue)
                mapCacheLock.unlock()
            }
        }
    }

    static func tags(for transaction: LedgerTransaction) -> [String] {
        map[transaction.fingerprint] ?? []
    }

    static func setTags(_ tags: [String], for transaction: LedgerTransaction) {
        var current = map
        if tags.isEmpty {
            current.removeValue(forKey: transaction.fingerprint)
        } else {
            current[transaction.fingerprint] = tags
        }
        map = current
        var all = allTags
        for tag in tags where !all.contains(tag) {
            all.append(tag)
        }
        allTags = all
    }

    static func removeTags(for transaction: LedgerTransaction) {
        var current = map
        current.removeValue(forKey: transaction.fingerprint)
        map = current
    }

    /// Round23：備份還原批量寫入標籤。UI 標籤存喺呢個 sidecar
    /// （transactionTags），唔係 LedgerTransaction.tags 欄——以前
    /// 備份只匯出後者（通常係空），還原完標籤全部唔見晒。
    /// 一次過寫 map，唔逐筆 setTags（嗰個每次重寫成個 map，
    /// 大帳本還原會變 O(N²)）。標籤只做 union：覆寫還原都唔刪
    /// 備份以外交易嘅標籤（覆寫本身都唔刪交易，一致）。
    static func applyRestoredTags(_ restored: [String: [String]],
                                  extraAllTags: [String]) {
        var current = map
        var all = allTags
        for tag in extraAllTags where !all.contains(tag) {
            all.append(tag)
        }
        for (fingerprint, tags) in restored {
            var merged = current[fingerprint] ?? []
            for tag in tags where !merged.contains(tag) {
                merged.append(tag)
            }
            if !merged.isEmpty {
                current[fingerprint] = merged
            }
            for tag in tags where !all.contains(tag) {
                all.append(tag)
            }
        }
        map = current
        allTags = all
    }
}

// MARK: - 收據相片儲存（LedgerTransaction 數據層未有 receiptPhotoData 欄位，
// 用 UserDefaults 以 fingerprint 做 key 存 JPEG 資料，唔改 model 欄位定義。）

enum ReceiptStore {
    private static func key(for transaction: LedgerTransaction) -> String {
        "receiptPhoto-" + transaction.fingerprint
    }

    static func data(for transaction: LedgerTransaction) -> Data? {
        UserDefaults.standard.data(forKey: key(for: transaction))
    }

    static func save(_ data: Data, for transaction: LedgerTransaction) {
        UserDefaults.standard.set(data, forKey: key(for: transaction))
    }

    static func remove(for transaction: LedgerTransaction) {
        UserDefaults.standard.removeObject(forKey: key(for: transaction))
    }
}

// MARK: - 新增 / 編輯交易

struct TransactionEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    // v4.1.7：功能開關——標籤／每日備註關咗就唔顯示對應輸入欄（資料唔受影響）。
    @AppStorage("featureTagsEnabled") private var featureTagsEnabled = true
    @AppStorage("featureDailyNotesEnabled") private var featureDailyNotesEnabled = true
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var allTransactions: [LedgerTransaction]

    var transaction: LedgerTransaction?

    @State private var direction: TransactionDirection
    @State private var date: Date
    @State private var amountText: String
    @State private var currencyCode: String
    @State private var category: ExpenseCategory
    @State private var accountName: String
    @State private var merchant: String
    @State private var note: String
    @State private var showingCategoryGrid = false
    @State private var customCategoryName = ""
    @State private var showingDeleteConfirm = false
    @State private var showingSplit = false
    @State private var tags: [String]
    @State private var tagInput = ""
    @State private var destinationAccount: String
    @State private var receiptItem: PhotosPickerItem? = nil
    @State private var receiptImage: UIImage? = nil
    @State private var receiptData: Data? = nil
    // Round21：儲存失敗訊息（以前 try? 吞咗照 dismiss，扮儲存咗）。
    @State private var saveError = ""

    private let currencies = ["HKD", "USD", "JPY", "KRW", "THB", "TWD", "CNY", "EUR", "GBP"]
    private let presetAccounts = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]

    init(transaction: LedgerTransaction?) {
        self.transaction = transaction
        if let transaction = transaction {
            _direction = State(initialValue: transaction.direction)
            _date = State(initialValue: transaction.createdAt)
            _amountText = State(initialValue: Self.amountText(transaction))
            _currencyCode = State(initialValue: transaction.currencyCode)
            _category = State(initialValue: transaction.category)
            _accountName = State(initialValue: transaction.accountName)
            _merchant = State(initialValue: transaction.merchant)
            // 轉賬嘅轉入戶口正式存喺 transaction.destinationAccount；
            // 舊資料如果係空，先試下由 note 開頭「轉入：XXX」parse 返出嚟做一次過渡。
            if transaction.destinationAccount.isEmpty {
                let parsedNote = Self.parseDestination(from: transaction.note)
                _note = State(initialValue: parsedNote.note)
                _destinationAccount = State(initialValue: parsedNote.destination)
            } else {
                _note = State(initialValue: transaction.note)
                _destinationAccount = State(initialValue: transaction.destinationAccount)
            }
            _customCategoryName = State(initialValue: transaction.customCategoryName)
            _tags = State(initialValue: TagStore.tags(for: transaction))
            let storedReceipt = ReceiptStore.data(for: transaction)
            _receiptData = State(initialValue: storedReceipt)
            _receiptImage = State(initialValue: storedReceipt.flatMap { UIImage(data: $0) })
        } else {
            _direction = State(initialValue: .expense)
            _date = State(initialValue: Date())
            _amountText = State(initialValue: "")
            _currencyCode = State(initialValue: "HKD")
            _category = State(initialValue: .other)
            _accountName = State(initialValue: "現金")
            _merchant = State(initialValue: "")
            _note = State(initialValue: "")
            _tags = State(initialValue: [])
            _destinationAccount = State(initialValue: "")
            _receiptData = State(initialValue: nil)
            _receiptImage = State(initialValue: nil)
        }
    }

    // note 開頭「轉入：XXX」拆做（轉入戶口，剩低備註），「・」係分隔符。
    private static func parseDestination(from note: String) -> (destination: String, note: String) {
        if note.hasPrefix("轉入：") {
            let after = String(note.dropFirst(3))
            let parts = after.components(separatedBy: "・")
            let destination = parts.first ?? ""
            let rest = parts.dropFirst().joined(separator: "・")
            return (destination: destination, note: rest)
        }
        return (destination: "", note: note)
    }

    private static func amountText(_ transaction: LedgerTransaction) -> String {
        // JPY／KRW 零小數位，THB 同其他貨幣一樣兩位（SplitCalculator 統一處理）。
        SplitCalculator.amountText(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
    }

    /// Picker 選項：現有交易貨幣唔喺清單（例如匯入嘅其他貨幣）都要顯示到，唔好空白。
    private var currencyOptions: [String] {
        currencies.contains(currencyCode) ? currencies : currencies + [currencyCode]
    }

    private var accountOptions: [String] {
        var options = presetAccounts
        // PerfRound4：Set 查 membership；以前 5000 筆交易逐筆
        // options.contains 線性掃（戶口多嗰陣 O(N×A)），次序／結果不變。
        var seen = Set(options)
        // v4.1.11：匯入／自訂戶口都要揀到（customAccounts + 交易出現過嘅戶口）。
        for name in UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
        where seen.insert(name).inserted {
            options.append(name)
        }
        for item in allTransactions {
            if seen.insert(item.accountName).inserted {
                options.append(item.accountName)
            }
            if !item.destinationAccount.isEmpty,
               seen.insert(item.destinationAccount).inserted {
                options.append(item.destinationAccount)
            }
        }
        if seen.insert(accountName).inserted {
            options.append(accountName)
        }
        return options
    }

    private var amountMinor: Int? {
        // 保留 Decimal 精確捨入（2.675 -> 268，Double 會變 267），
        // 但貼上 inf／超長數字要擋：超出 Int 範圍回 nil，唔好 intValue 溢出亂值。
        let cleaned = amountText.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let code = currencyCode.uppercased()
        guard let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else {
            // Round13：打中文金額（「三百五」「一百二十蚊」）都入到，同其他金額欄一致。
            guard !cleaned.hasPrefix("-"),
                  let chineseMinor = BankMessageParser.parseChineseAmount(amountText) else {
                return nil
            }
            if code == "JPY" || code == "KRW" {
                let minor = (chineseMinor + 50) / 100
                return minor > 0 ? minor : nil
            }
            return chineseMinor
        }
        let exponent = (code == "JPY" || code == "KRW") ? 0 : 2
        var scaled = value
        for _ in 0..<exponent {
            scaled *= 10
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard rounded > 0, rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    private var suggestedTags: [String] {
        TagStore.allTags.filter { !tags.contains($0) }
    }

    private func addTagsFromInput() {
        let parts = tagInput.components(separatedBy: ",")
        for part in parts {
            let tag = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tag.isEmpty && !tags.contains(tag) {
                tags.append(tag)
            }
        }
        tagInput = ""
    }

    // 備註只存純備註，轉入戶口另外存喺 transaction.destinationAccount，唔再加「轉入：」前綴。
    private var finalNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 轉入戶口選項：排除已經揀咗嘅轉出戶口，唔可以揀返同一個。
    private var destinationAccountOptions: [String] {
        accountOptions.filter { $0 != accountName }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                Form {
                    Section {
                        directionPicker
                    }
                    .listRowBackground(Theme.card)

                    Section {
                        DatePicker(AppLanguage.text("日期", "Date", code: appLanguage), selection: $date)
                        HStack {
                            Text(AppLanguage.text("金額", "Amount", code: appLanguage))
                            Spacer()
                            TextField("0.00", text: $amountText)
                                .keyboardType(.decimalPad)
                                .accessibilityLabel(AppLanguage.text("金額", "Amount", code: appLanguage))
                                .multilineTextAlignment(.trailing)
                                // Round13：固定 130pt 喺 AX 字級／細屏會擠壓
                                // 「金額」標籤同貨幣 picker，改上限可縮。
                                .frame(maxWidth: 150)
                            Picker(AppLanguage.text("貨幣", "Currency", code: appLanguage), selection: $currencyCode) {
                                ForEach(currencyOptions, id: \.self) { code in
                                    Text(code).tag(code)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }
                        Button {
                            showingCategoryGrid = true
                        } label: {
                            HStack {
                                Text(AppLanguage.text("分類", "Category", code: appLanguage))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                CategoryIconView(category: category, customCategoryName: customCategoryName, size: 28)
                                Text(customCategoryName.isEmpty ? category.localizedLabel : DisplayNames.localized(customCategoryName))
                                    .foregroundStyle(Theme.secondaryText)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityLabel(AppLanguage.text("分類，\(customCategoryName.isEmpty ? category.localizedLabel : DisplayNames.localized(customCategoryName))", "Category, \(customCategoryName.isEmpty ? category.localizedLabel : DisplayNames.localized(customCategoryName))", code: appLanguage))
                        .accessibilityHint(AppLanguage.text("撳入去揀分類", "Choose a category", code: appLanguage))
                        if !FeatureStore.customCategories.isEmpty {
                            Picker(AppLanguage.text("自訂分類", "Custom Category", code: appLanguage), selection: $customCategoryName) {
                                Text(AppLanguage.text("（用內置分類）", "(Use built-in category)", code: appLanguage)).tag("")
                                ForEach(FeatureStore.customCategories) { custom in
                                    Text(DisplayNames.localized(custom.name)).tag(custom.name)
                                }
                            }
                        }
                        Picker(AppLanguage.text("戶口", "Account", code: appLanguage), selection: $accountName) {
                            ForEach(accountOptions, id: \.self) { account in
                                Text(DisplayNames.localized(account)).tag(account)
                            }
                        }
                        if direction == .transfer {
                            Picker(AppLanguage.text("轉入戶口", "Transfer to", code: appLanguage), selection: $destinationAccount) {
                                Text(AppLanguage.text("（轉出至外部／未指定）", "(Out to external / unspecified)", code: appLanguage)).tag("")
                                ForEach(destinationAccountOptions, id: \.self) { account in
                                    Text(DisplayNames.localized(account)).tag(account)
                                }
                            }
                        }
                        TextField(AppLanguage.text("說明（商戶）", "Description (merchant)", code: appLanguage), text: $merchant)
                        // v4.1.7：每日備註開關關咗就唔顯示備註欄。
                        if featureDailyNotesEnabled {
                            TextField(AppLanguage.text("備註", "Notes", code: appLanguage), text: $note)
                        }
                    }
                    .listRowBackground(Theme.card)

                    // v4.1.7：標籤開關關咗就唔顯示標籤欄。
                    if featureTagsEnabled {
                        Section(AppLanguage.text("標籤", "Tags", code: appLanguage)) {
                        TextField(AppLanguage.text("打字新增標籤，逗號分隔", "Type to add tags, separated by commas", code: appLanguage), text: $tagInput)
                            .onSubmit {
                                addTagsFromInput()
                            }
                        if !tags.isEmpty {
                            tagChips
                        }
                        if !suggestedTags.isEmpty {
                            Text(AppLanguage.text("建議標籤", "Suggested tags", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            suggestedTagChips
                        }
                        }
                        .listRowBackground(Theme.card)
                    }

                    Section(AppLanguage.text("收據", "Receipt", code: appLanguage)) {
                        PhotosPicker(selection: $receiptItem, matching: .images) {
                            Label(receiptImage == nil ? AppLanguage.text("附上收據相片", "Attach receipt photo", code: appLanguage) : AppLanguage.text("更換收據相片", "Replace receipt photo", code: appLanguage), systemImage: "photo")
                        }
                        if let receiptImage = receiptImage {
                            Image(uiImage: receiptImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .accessibilityLabel(AppLanguage.text("已附上嘅收據相片", "Attached receipt photo", code: appLanguage))
                            Button(AppLanguage.text("移除收據相片", "Remove receipt photo", code: appLanguage), role: .destructive) {
                                self.receiptImage = nil
                                receiptData = nil
                                receiptItem = nil
                            }
                        } else {
                            Text(AppLanguage.text("收據相片只儲喺部機，唔會上傳。", "Receipt photos stay on this device and are never uploaded.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .listRowBackground(Theme.card)

                    if let existing = transaction, let raw = existing.rawMessage, !raw.isEmpty {
                        Section(AppLanguage.text("原始訊息", "Original message", code: appLanguage)) {
                            Text(raw)
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .listRowBackground(Theme.card)
                    }

                    Section {
                        Button {
                            save()
                        } label: {
                            Text(AppLanguage.text("儲存", "Save", code: appLanguage))
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .listRowBackground(Theme.directionColor(direction))
                        // Round17：白字 on 收入綠得 1.74:1、on 支出紅
                        // 3.30:1、on 轉賬藍 2.85:1；黑字分別 12.05／
                        // 6.37／7.36:1，同上面方向揀選器一致用黑字。
                        .foregroundStyle(.black)
                        .disabled(amountMinor == nil || (direction == .transfer && !destinationAccount.isEmpty && destinationAccount == accountName))
                        // Round21：儲存掣灰咗要講明點解，唔好俾用戶估。
                        if amountMinor == nil {
                            Text(AppLanguage.text("填大過 0 嘅金額先儲存到。", "Enter an amount greater than 0 to save.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        } else if direction == .transfer && !destinationAccount.isEmpty && destinationAccount == accountName {
                            Text(AppLanguage.text("轉入戶口唔可以同轉出戶口一樣，請揀過另一個戶口。", "The destination account can't be the same as the source — please choose a different account.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        if !saveError.isEmpty {
                            Text(saveError)
                                .font(.caption)
                                .foregroundStyle(Theme.expense)
                        }
                    }

                    if transaction != nil {
                        Section {
                            if let existing = transaction, existing.status == .confirmed {
                                Button(AppLanguage.text("移返待確認", "Move back to Pending", code: appLanguage)) {
                                    existing.status = .pending
                                    // Round6：儲存失敗唔好照 dismiss 扮成功。
                                    do {
                                        try modelContext.save()
                                        dismiss()
                                    } catch {
                                        modelContext.rollback()
                                        saveError = UserFacingError.message(.save, code: appLanguage)
                                    }
                                }
                            }
                            Button(AppLanguage.text("分拆交易", "Split transaction", code: appLanguage)) {
                                showingSplit = true
                            }
                            Button(AppLanguage.text("移去垃圾桶", "Move to Trash", code: appLanguage), role: .destructive) {
                                showingDeleteConfirm = true
                            }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .keyboardDismissable()
            .navigationTitle(transaction == nil ? AppLanguage.text("新增交易", "Add Transaction", code: appLanguage) : AppLanguage.text("編輯交易", "Edit Transaction", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) { dismiss() }
                }
            }
            .sheet(isPresented: $showingSplit) {
                if let existing = transaction {
                    SplitTransactionView(transaction: existing, onDone: { dismiss() })
                }
            }
            .sheet(isPresented: $showingCategoryGrid) {
                CategoryGridView(selected: $category, customSelected: $customCategoryName)
            }
            .onChange(of: receiptItem) { _, newValue in
                Task {
                    if let data = try? await newValue?.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        receiptImage = image
                        receiptData = data
                    }
                }
            }
            .confirmationDialog(AppLanguage.text("移去垃圾桶？", "Move to Trash?", code: appLanguage), isPresented: $showingDeleteConfirm) {
                Button(AppLanguage.text("移去垃圾桶", "Move to Trash", code: appLanguage), role: .destructive) {
                    if let existing = transaction {
                        existing.moveToTrash()
                        // Round6：儲存失敗留喺編輯頁出訊息，唔好扮刪咗。
                        do {
                            try modelContext.save()
                            dismiss()
                        } catch {
                            modelContext.rollback()
                            saveError = UserFacingError.message(.save, code: appLanguage)
                        }
                    } else {
                        dismiss()
                    }
                }
                Button(AppLanguage.text("取消", "Cancel", code: appLanguage), role: .cancel) {}
            } message: {
                Text(AppLanguage.text("唔會即刻刪除，喺設定 → 已刪除待確認留 3 日，3 日內可以還原。", "It won't be deleted right away. It stays in Settings → Deleted (Pending) for 3 days and can be restored within 3 days.", code: appLanguage))
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }

    private var tagChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(tags, id: \.self) { tag in
                Button {
                    tags.removeAll { $0 == tag }
                } label: {
                    HStack(spacing: 4) {
                        Text("#" + DisplayNames.localized(tag))
                        Image(systemName: "xmark")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .font(.caption2)
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Theme.accent.opacity(0.18))
                    .foregroundStyle(Theme.accent)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLanguage.text("移除標籤 #\(tag)", "Remove tag #\(DisplayNames.localized(tag))", code: appLanguage))
            }
        }
    }

    private var suggestedTagChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(suggestedTags, id: \.self) { tag in
                Button {
                    tags.append(tag)
                } label: {
                    Text("#" + DisplayNames.localized(tag))
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(Theme.cardLight)
                        .foregroundStyle(Theme.secondaryText)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLanguage.text("加入標籤 #\(tag)", "Add tag #\(DisplayNames.localized(tag))", code: appLanguage))
            }
        }
    }

    private var directionPicker: some View {
        HStack(spacing: 0) {
            directionButton(.income)
            directionButton(.expense)
            directionButton(.transfer)
        }
        .background(Theme.cardLight)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // 方向顯示文字跟語言；state 值保持 TransactionDirection（中文 key 唔變）。
    private func directionLabel(_ value: TransactionDirection) -> String {
        switch value {
        case .income: return AppLanguage.text("收入", "Income", code: appLanguage)
        case .expense: return AppLanguage.text("支出", "Expense", code: appLanguage)
        case .transfer: return AppLanguage.text("轉帳", "Transfer", code: appLanguage)
        }
    }

    private func directionButton(_ value: TransactionDirection) -> some View {
        Button {
            direction = value
        } label: {
            Text(directionLabel(value))
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 10)
                .background(direction == value ? Theme.directionColor(value) : Color.clear)
                .foregroundStyle(direction == value ? Color.black : Theme.secondaryText)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(direction == value ? [.isButton, .isSelected] : [.isButton])
    }

    private func save() {
        addTagsFromInput()
        guard let minor = amountMinor else {
            return
        }
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalMerchant = trimmedMerchant.isEmpty ? category.rawValue : trimmedMerchant
        let savedNote = finalNote
        // Round10：轉俾自己冇意思又會令結餘靜靜雞唔郁，儲存嗰陣擋走
        // （改戶口之後目的地可能同來源撞名，picker 排除咗都擋唔到舊 state）。
        if direction == .transfer && destinationAccount == accountName {
            return
        }
        let savedDestination = direction == .transfer ? destinationAccount : ""
        var savedTransaction: LedgerTransaction? = nil
        if let existing = transaction {
            savedTransaction = existing
            existing.createdAt = date
            // Round10：改咗金額／貨幣就清走匯入原檔港幣金額——以前留住，
            // convertedMinor 永遠用舊 hkdMinor，改完金額結餘／統計都唔變。
            // 金額貨幣冇改就保留，總數先同原檔一仙不差。
            if existing.amountMinor != minor
                || existing.currencyCode.uppercased() != currencyCode.uppercased() {
                existing.hkdMinor = 0
            }
            existing.amountMinor = minor
            existing.currencyCode = currencyCode
            existing.directionRaw = direction.rawValue
            existing.merchant = finalMerchant
            existing.categoryRaw = category.rawValue
            existing.accountName = accountName
            existing.note = savedNote
            existing.destinationAccount = savedDestination
            existing.customCategoryName = customCategoryName
            if direction == .expense && existing.status == .confirmed {
                existing.cashbackMinor = CashbackHelper.cashbackMinor(for: existing)
            }
            // Round21：標籤／收據係 UserDefaults sidecar，context
            // save 成功先寫（見下面），失敗 rollback 先至真係冇改過。
        } else {
            let newTransaction = LedgerTransaction(
                createdAt: date,
                amountMinor: minor,
                currencyCode: currencyCode,
                direction: direction,
                merchant: finalMerchant,
                category: category,
                fingerprint: "manual-" + UUID().uuidString,
                source: .manual,
                status: .confirmed,
                accountName: accountName,
                note: savedNote
            )
            newTransaction.ledgerName = FeatureStore.currentLedger
            newTransaction.customCategoryName = customCategoryName
            newTransaction.destinationAccount = savedDestination
            if direction == .expense {
                newTransaction.cashbackMinor = CashbackHelper.cashbackMinor(for: newTransaction)
            }
            modelContext.insert(newTransaction)
            savedTransaction = newTransaction
        }
        do {
            try modelContext.save()
        } catch {
            // Round21：以前儲存失敗照 dismiss，用戶以為入咗帳。
            // 而家 rollback、留喺編輯頁出訊息，輸入保留可再撳儲存
            // （新交易 rollback 咗 insert，重撳唔會入兩筆）。
            modelContext.rollback()
            saveError = UserFacingError.message(.save, code: appLanguage)
            return
        }
        saveError = ""
        if let savedTransaction {
            TagStore.setTags(tags, for: savedTransaction)
            if let data = receiptData {
                ReceiptStore.save(data, for: savedTransaction)
            } else if transaction != nil {
                ReceiptStore.remove(for: savedTransaction)
            }
        }
        let learnedCategory = customCategoryName.isEmpty ? category.rawValue : customCategoryName
        FeatureStore.learn(merchant: finalMerchant, categoryRaw: learnedCategory, accountName: accountName)
        // Round9：手動新增／編輯以前唔 check 預算／異常，
        // 手動入大額跨預算永遠唔彈。異常 fingerprint 去重，
        // 編輯同一筆唔會重彈；預算靠 alerted 狀態去重。
        if let savedTransaction {
            NotificationHelper.checkBudgetAndAnomaly(context: modelContext, newTransaction: savedTransaction)
        }
        dismiss()
    }
}

// MARK: - 分類格

struct CategoryGridView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Binding var selected: ExpenseCategory
    var customSelected: Binding<String>? = nil

    // 自訂分類 icon 如果係單個 emoji 就直接顯示文字，唔係就當 SF Symbol 顯示。
    private func isEmojiIcon(_ icon: String) -> Bool {
        icon.count == 1 && !icon.contains(".")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // A11y Round4：AX 字級 4 欄每格約 75pt（375pt），
                        // 分類名 caption 兩行都截斷；AX 改 2 欄。
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 16) {
                            ForEach(ExpenseCategory.allCases) { category in
                                Button {
                                    selected = category
                                    customSelected?.wrappedValue = ""
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        CategoryIconView(category: category, size: 52, showBackground: false)
                                            .background(
                                                selected == category && (customSelected?.wrappedValue ?? "").isEmpty
                                                    ? Theme.categoryColor(category).opacity(0.35)
                                                    : Theme.card
                                            )
                                            .clipShape(Circle())
                                            .overlay(
                                                Circle()
                                                    .stroke(
                                                        selected == category && (customSelected?.wrappedValue ?? "").isEmpty ? Theme.categoryColor(category) : Color.clear,
                                                        lineWidth: 2
                                                    )
                                            )
                                        Text(category.localizedLabel)
                                            .font(.caption)
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                            .minimumScaleFactor(0.8)
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected == category && (customSelected?.wrappedValue ?? "").isEmpty ? [.isButton, .isSelected] : [.isButton])
                            }
                        }
                        if !FeatureStore.customCategories.isEmpty {
                            Text(AppLanguage.text("自訂分類", "Custom Categories", code: appLanguage))
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            // A11y Round4：AX 字級 4 欄每格約 75pt（375pt），
                        // 分類名 caption 兩行都截斷；AX 改 2 欄。
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 16) {
                                ForEach(FeatureStore.customCategories) { custom in
                                    Button {
                                        customSelected?.wrappedValue = custom.name
                                        dismiss()
                                    } label: {
                                        VStack(spacing: 6) {
                                            if isEmojiIcon(custom.icon) {
                                                Text(custom.icon)
                                                    .font(.title3)
                                                    .frame(width: 52, height: 52)
                                                    .background(
                                                        (customSelected?.wrappedValue ?? "") == custom.name
                                                            ? Theme.accent.opacity(0.35)
                                                            : Theme.card
                                                    )
                                                    .clipShape(Circle())
                                            } else {
                                                Image(systemName: custom.icon)
                                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                                    .font(.title3)
                                                    .foregroundStyle(Theme.accent)
                                                    .frame(width: 52, height: 52)
                                                    .background(
                                                        (customSelected?.wrappedValue ?? "") == custom.name
                                                            ? Theme.accent.opacity(0.35)
                                                            : Theme.card
                                                    )
                                                    .clipShape(Circle())
                                            }
                                            Text(DisplayNames.localized(custom.name))
                                                .font(.caption)
                                                .foregroundStyle(Theme.text)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.center)
                                                .minimumScaleFactor(0.8)
                                                .frame(maxWidth: .infinity)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    // A11y Round4：自訂分類以前冇 selected trait，
                                    // VoiceOver 唔知揀緊邊個（內置分類一直有）。
                                    .accessibilityAddTraits((customSelected?.wrappedValue ?? "") == custom.name ? [.isButton, .isSelected] : [.isButton])
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(AppLanguage.text("揀分類", "Choose Category", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) { dismiss() }
                }
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }
}
