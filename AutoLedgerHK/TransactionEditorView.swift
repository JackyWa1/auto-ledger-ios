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

    private static var map: [String: [String]] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "transactionTags") else { return [:] }
            return (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "transactionTags")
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
    @State private var tags: [String]
    @State private var tagInput = ""
    @State private var destinationAccount: String
    @State private var receiptItem: PhotosPickerItem? = nil
    @State private var receiptImage: UIImage? = nil
    @State private var receiptData: Data? = nil

    private let currencies = ["HKD", "USD", "JPY", "CNY", "EUR", "GBP"]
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
            // 轉賬嘅轉入戶口存喺 note 開頭「轉入：XXX」，編輯時拆返出嚟做 picker，唔好加新 model 欄位。
            let parsedNote = Self.parseDestination(from: transaction.note)
            _note = State(initialValue: parsedNote.note)
            _customCategoryName = State(initialValue: transaction.customCategoryName)
            _tags = State(initialValue: TagStore.tags(for: transaction))
            _destinationAccount = State(initialValue: parsedNote.destination)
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
        if transaction.currencyCode == "JPY" {
            return "\(transaction.amountMinor)"
        }
        return String(format: "%.2f", Double(transaction.amountMinor) / 100.0)
    }

    private var accountOptions: [String] {
        var options = presetAccounts
        for item in allTransactions {
            if !options.contains(item.accountName) {
                options.append(item.accountName)
            }
        }
        if !options.contains(accountName) {
            options.append(accountName)
        }
        return options
    }

    private var amountMinor: Int? {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "")
        guard let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else {
            return nil
        }
        if value <= 0 {
            return nil
        }
        let exponent = currencyCode == "JPY" ? 0 : 2
        var scaled = value
        for _ in 0..<exponent {
            scaled *= 10
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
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

    // 轉賬時轉入戶口寫入 note 開頭「轉入：XXX」，其他方向用返原本備註。
    private var finalNote: String {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if direction == .transfer && !destinationAccount.isEmpty {
            if trimmedNote.isEmpty {
                return "轉入：" + destinationAccount
            }
            return "轉入：" + destinationAccount + "・" + trimmedNote
        }
        return note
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
                        DatePicker("日期", selection: $date)
                        HStack {
                            Text("金額")
                            Spacer()
                            TextField("0.00", text: $amountText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 130)
                            Picker("貨幣", selection: $currencyCode) {
                                ForEach(currencies, id: \.self) { code in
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
                                Text("分類")
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: category.systemImageName)
                                    .foregroundStyle(Theme.categoryColor(category))
                                Text(category.rawValue)
                                    .foregroundStyle(Theme.secondaryText)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        if !FeatureStore.customCategories.isEmpty {
                            Picker("自訂分類", selection: $customCategoryName) {
                                Text("（用內置分類）").tag("")
                                ForEach(FeatureStore.customCategories) { custom in
                                    Text(custom.name).tag(custom.name)
                                }
                            }
                        }
                        Picker("戶口", selection: $accountName) {
                            ForEach(accountOptions, id: \.self) { account in
                                Text(account).tag(account)
                            }
                        }
                        if direction == .transfer {
                            Picker("轉入戶口", selection: $destinationAccount) {
                                Text("（未選擇）").tag("")
                                ForEach(accountOptions, id: \.self) { account in
                                    Text(account).tag(account)
                                }
                            }
                        }
                        TextField("說明（商戶）", text: $merchant)
                        TextField("備註", text: $note)
                    }
                    .listRowBackground(Theme.card)

                    Section("標籤") {
                        TextField("打字新增標籤，逗號分隔", text: $tagInput)
                            .onSubmit {
                                addTagsFromInput()
                            }
                        if !tags.isEmpty {
                            tagChips
                        }
                        if !suggestedTags.isEmpty {
                            Text("建議標籤")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            suggestedTagChips
                        }
                    }
                    .listRowBackground(Theme.card)

                    Section("收據") {
                        PhotosPicker(selection: $receiptItem, matching: .images) {
                            Label(receiptImage == nil ? "附上收據相片" : "更換收據相片", systemImage: "photo")
                        }
                        if let receiptImage = receiptImage {
                            Image(uiImage: receiptImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            Button("移除收據相片", role: .destructive) {
                                self.receiptImage = nil
                                receiptData = nil
                                receiptItem = nil
                            }
                        } else {
                            Text("收據相片只儲喺部機，唔會上傳。")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .listRowBackground(Theme.card)

                    if let existing = transaction, let raw = existing.rawMessage, !raw.isEmpty {
                        Section("原始訊息") {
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
                            Text("儲存")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .listRowBackground(Theme.directionColor(direction))
                        .foregroundStyle(.black)
                        .disabled(amountMinor == nil)
                    }

                    if transaction != nil {
                        Section {
                            Button("移去垃圾桶", role: .destructive) {
                                showingDeleteConfirm = true
                            }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(transaction == nil ? "新增交易" : "編輯交易")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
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
            .confirmationDialog("移去垃圾桶？", isPresented: $showingDeleteConfirm) {
                Button("移去垃圾桶", role: .destructive) {
                    if let existing = transaction {
                        existing.moveToTrash()
                        try? modelContext.save()
                    }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("唔會即刻刪除，喺設定 → 已刪除待確認留 3 日，3 日內可以還原。")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var tagChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(tags, id: \.self) { tag in
                Button {
                    tags.removeAll { $0 == tag }
                } label: {
                    HStack(spacing: 4) {
                        Text("#" + tag)
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.accent.opacity(0.18))
                    .foregroundStyle(Theme.accent)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var suggestedTagChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(suggestedTags, id: \.self) { tag in
                Button {
                    tags.append(tag)
                } label: {
                    Text("#" + tag)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.cardLight)
                        .foregroundStyle(Theme.secondaryText)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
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

    private func directionButton(_ value: TransactionDirection) -> some View {
        Button {
            direction = value
        } label: {
            Text(value.label)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(direction == value ? Theme.directionColor(value) : Color.clear)
                .foregroundStyle(direction == value ? Color.black : Theme.secondaryText)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard let minor = amountMinor else {
            return
        }
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalMerchant = trimmedMerchant.isEmpty ? category.rawValue : trimmedMerchant
        let savedNote = finalNote
        if let existing = transaction {
            existing.createdAt = date
            existing.amountMinor = minor
            existing.currencyCode = currencyCode
            existing.directionRaw = direction.rawValue
            existing.merchant = finalMerchant
            existing.categoryRaw = category.rawValue
            existing.accountName = accountName
            existing.note = savedNote
            existing.status = .confirmed
            existing.needsReview = false
            existing.customCategoryName = customCategoryName
            TagStore.setTags(tags, for: existing)
            if let data = receiptData {
                ReceiptStore.save(data, for: existing)
            } else {
                ReceiptStore.remove(for: existing)
            }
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
            modelContext.insert(newTransaction)
            TagStore.setTags(tags, for: newTransaction)
            if let data = receiptData {
                ReceiptStore.save(data, for: newTransaction)
            }
        }
        let learnedCategory = customCategoryName.isEmpty ? category.rawValue : customCategoryName
        FeatureStore.learn(merchant: finalMerchant, categoryRaw: learnedCategory, accountName: accountName)
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - 分類格

struct CategoryGridView: View {
    @Environment(\.dismiss) private var dismiss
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
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 16) {
                            ForEach(ExpenseCategory.allCases) { category in
                                Button {
                                    selected = category
                                    customSelected?.wrappedValue = ""
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: category.systemImageName)
                                            .font(.title3)
                                            .foregroundStyle(Theme.categoryColor(category))
                                            .frame(width: 52, height: 52)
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
                                        Text(category.rawValue)
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if !FeatureStore.customCategories.isEmpty {
                            Text("自訂分類")
                                .font(.headline)
                                .foregroundStyle(.white)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 16) {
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
                                            Text(custom.name)
                                                .font(.caption)
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("揀分類")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
