import SwiftUI
import SwiftData

// MARK: - 新增 / 編輯交易

struct TransactionEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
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
            _note = State(initialValue: transaction.note)
            _customCategoryName = State(initialValue: transaction.customCategoryName)
        } else {
            _direction = State(initialValue: .expense)
            _date = State(initialValue: Date())
            _amountText = State(initialValue: "")
            _currencyCode = State(initialValue: "HKD")
            _category = State(initialValue: .other)
            _accountName = State(initialValue: "現金")
            _merchant = State(initialValue: "")
            _note = State(initialValue: "")
        }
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
                        TextField("說明（商戶）", text: $merchant)
                        TextField("備註", text: $note)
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
                            Button("刪除呢筆交易", role: .destructive) {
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
                CategoryGridView(selected: $category)
            }
            .confirmationDialog("確定刪除？", isPresented: $showingDeleteConfirm) {
                Button("刪除", role: .destructive) {
                    if let existing = transaction {
                        modelContext.delete(existing)
                        try? modelContext.save()
                    }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
        .preferredColorScheme(.dark)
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
        if let existing = transaction {
            existing.createdAt = date
            existing.amountMinor = minor
            existing.currencyCode = currencyCode
            existing.directionRaw = direction.rawValue
            existing.merchant = finalMerchant
            existing.categoryRaw = category.rawValue
            existing.accountName = accountName
            existing.note = note
            existing.status = .confirmed
            existing.needsReview = false
            existing.customCategoryName = customCategoryName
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
                note: note
            )
            newTransaction.ledgerName = FeatureStore.currentLedger
            newTransaction.customCategoryName = customCategoryName
            modelContext.insert(newTransaction)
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

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 16) {
                        ForEach(ExpenseCategory.allCases) { category in
                            Button {
                                selected = category
                                dismiss()
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: category.systemImageName)
                                        .font(.title3)
                                        .foregroundStyle(Theme.categoryColor(category))
                                        .frame(width: 52, height: 52)
                                        .background(
                                            selected == category
                                                ? Theme.categoryColor(category).opacity(0.35)
                                                : Theme.card
                                        )
                                        .clipShape(Circle())
                                        .overlay(
                                            Circle()
                                                .stroke(
                                                    selected == category ? Theme.categoryColor(category) : Color.clear,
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
