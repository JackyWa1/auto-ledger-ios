import SwiftUI
import SwiftData

struct ContentView: View {
    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("總覽", systemImage: "chart.pie.fill")}
            TransactionListView()
                .tabItem { Label("交易", systemImage: "list.bullet")}
            PasteTestView()
                .tabItem { Label("匯入測試", systemImage: "doc.on.clipboard")}
            SetupGuideView()
                .tabItem { Label("設定指南", systemImage: "wand.and.stars")}
        }
    }
}

// MARK: - 共用小工具

private func isInCurrentMonth(_ date: Date) -> Bool {
    Calendar.current.isDate(date, equalTo: Date(), toGranularity:.month)
}

private func monthTitle() -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_HK")
    formatter.dateFormat = "yyyy年M月"
    return formatter.string(from: Date())
}

private func dateText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_HK")
    formatter.dateFormat = "M月d日 HH:mm"
    return formatter.string(from: date)
}

// MARK: - 總覽

struct DashboardView: View {
    @Query(sort: \LedgerTransaction.createdAt, order:.reverse)
    private var transactions: [LedgerTransaction]
    @State private var showingAdd = false

    private var monthTransactions: [LedgerTransaction] {
        transactions.filter { isInCurrentMonth($0.createdAt)}
    }

    /// 本月港幣總額（外幣唔混入，另行提示）。
    private func monthTotal(direction: TransactionDirection) -> Int {
        monthTransactions
            .filter { $0.direction == direction && $0.currencyCode == "HKD"}
            .reduce(0) { $0 + $1.amountMinor}
    }

    private var foreignCount: Int {
        monthTransactions.filter { $0.currencyCode != "HKD"}.count
    }

    private var reviewCount: Int {
        transactions.filter { $0.needsReview}.count
    }

    private struct CategoryTotal: Identifiable {
        var category: ExpenseCategory
        var totalMinor: Int
        var id: ExpenseCategory { category }
    }

    private var categoryTotals: [CategoryTotal] {
        var totals: [ExpenseCategory: Int] = [:]
        for transaction in monthTransactions
        where transaction.direction == .expense && transaction.currencyCode == "HKD" {
            totals[transaction.category, default: 0] += transaction.amountMinor
        }
        return totals
            .map { CategoryTotal(category: $0.key, totalMinor: $0.value) }
            .sorted { $0.totalMinor > $1.totalMinor}
    }

    var body: some View {
        NavigationStack {
            List {
                Section("\(monthTitle())（港幣）") {
                    HStack {
                        Label("支出", systemImage: "arrow.up.circle.fill")
                            .foregroundStyle(.red)
                        Spacer()
                        Text(LedgerTransaction.format(amountMinor: monthTotal(direction:.expense), currencyCode: "HKD"))
                            .font(.headline)
                    }
                    HStack {
                        Label("收入", systemImage: "arrow.down.circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Text(LedgerTransaction.format(amountMinor: monthTotal(direction:.income), currencyCode: "HKD"))
                            .font(.headline)
                    }
                    if foreignCount > 0 {
                        Text("另有 \(foreignCount) 筆外幣交易，未計入上面總額。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if reviewCount > 0 {
                        Label("有 \(reviewCount) 筆交易待確認", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section("本月支出分類") {
                    if categoryTotals.isEmpty {
                        Text("今個月仲未有港幣支出紀錄。")
                            .foregroundStyle(.secondary)
                    } else {
                        let maxTotal = categoryTotals.first?.totalMinor ?? 1
                        ForEach(categoryTotals) { item in
                            VStack(alignment:.leading, spacing: 6) {
                                HStack {
                                    Label(item.category.rawValue, systemImage: item.category.systemImageName)
                                    Spacer()
                                    Text(LedgerTransaction.format(amountMinor: item.totalMinor, currencyCode: "HKD"))
                                        .foregroundStyle(.secondary)
                                }
                                GeometryReader { geometry in
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color.accentColor)
                                        .frame(
                                    width: geometry.size.width * CGFloat(item.totalMinor) / CGFloat(max(maxTotal, 1)),
                                    height: 8
                                )
                                }
                                    .frame(height: 8)
                            }
                                .padding(.vertical, 2)
                        }
                    }
                }

                Section("最近交易") {
                    if transactions.isEmpty {
                        Text("未有交易。去「匯入測試」貼一條範例訊息試下，或者跟「設定指南」設定自動化。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(transactions.prefix(5))) { transaction in
                            TransactionRow(transaction: transaction)
                        }
                    }
                }
            }
                .navigationTitle("自動記帳")
                .toolbar {
                Button {
                    showingAdd = true
                } label: {
                    Label("手動新增", systemImage: "plus")
                }
            }
                .sheet(isPresented: $showingAdd) {
                ManualAddView()
            }
        }
    }
}

// MARK: - 交易列表

struct TransactionRow: View {
    let transaction: LedgerTransaction

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: transaction.category.systemImageName)
                .frame(width: 28)
                .foregroundStyle(Color.accentColor)
            VStack(alignment:.leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(transaction.merchant)
                        .font(.body)
                    if transaction.needsReview {
                        Text("待確認")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2))
                            .clipShape(Capsule())
                    }
                }
                Text(detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(transaction.formattedAmount)
                .font(.headline)
                .foregroundStyle(transaction.direction == .expense ? Color.primary : Color.green)
        }
    }

    private var detailText: String {
        var parts = [transaction.category.rawValue, dateText(transaction.createdAt), transaction.source.label]
        if let cardLast4 = transaction.cardLast4 {
            parts.append("卡尾 \(cardLast4)")
        }
        return parts.joined(separator: "・")
    }
}

struct TransactionListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \LedgerTransaction.createdAt, order:.reverse)
    private var transactions: [LedgerTransaction]
    @State private var showingAdd = false
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            List {
                if transactions.isEmpty {
                    Text("未有交易紀錄。")
                        .foregroundStyle(.secondary)
                }
                ForEach(transactions) { transaction in
                    TransactionRow(transaction: transaction)
                }
                    .onDelete(perform: delete)
            }
                .navigationTitle("交易")
                .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("分享 CSV", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button {
                            exportURL = makeCSVFile()
                        } label: {
                            Label("匯出 CSV", systemImage: "square.and.arrow.up")
                        }
                            .disabled(transactions.isEmpty)
                    }
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button {
                        showingAdd = true
                    } label: {
                        Label("手動新增", systemImage: "plus")
                    }
                }
            }
                .sheet(isPresented: $showingAdd) {
                ManualAddView()
            }
                .onChange(of: transactions.count) { _, _ in
                // 交易有變，舊 CSV 作廢，要重新產生。
                exportURL = nil
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(transactions[index])
        }
        try? modelContext.save()
    }

    private func makeCSVFile() -> URL? {
        var lines = ["日期,方向,金額,貨幣,商戶,分類,卡尾號,來源,待確認"]
        let formatter = ISO8601DateFormatter()
        for transaction in transactions {
            let fields = [
            formatter.string(from: transaction.createdAt),
            transaction.direction.label,
            String(format: "%.2f", transaction.amountMajor),
            transaction.currencyCode,
            transaction.merchant,
            transaction.category.rawValue,
            transaction.cardLast4 ?? "",
            transaction.source.label,
            transaction.needsReview ? "是" : "否"
        ]
            lines.append(fields.map(csvEscape).joined(separator: ","))
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("auto-ledger-transactions.csv")
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding:.utf8)
            return url
        } catch {
            return nil
        }
    }

    private func csvEscape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }
}

// MARK: - 手動新增

struct ManualAddView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var amountText = ""
    @State private var merchant = ""
    @State private var direction: TransactionDirection = .expense
    @State private var category: ExpenseCategory = .other
    @State private var currencyCode = "HKD"

    private let currencies = ["HKD", "USD", "JPY", "CNY", "EUR", "GBP"]

    private var amountMinor: Int? {
        guard let value = Decimal(string: amountText.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")),
        value > 0 else { return nil}
        let exponent = currencyCode == "JPY" ? 0 : 2
        var scaled = value
        for _ in 0..<exponent { scaled *= 10}
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0,.plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("金額") {
                    Picker("方向", selection: $direction) {
                        ForEach(TransactionDirection.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                        .pickerStyle(.segmented)
                    TextField("金額，例如 52.00", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("貨幣", selection: $currencyCode) {
                        ForEach(currencies, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                }
                Section("詳情") {
                    TextField("商戶／備註", text: $merchant)
                    Picker("分類", selection: $category) {
                        ForEach(ExpenseCategory.allCases) { item in
                            Label(item.rawValue, systemImage: item.systemImageName).tag(item)
                        }
                    }
                }
            }
                .navigationTitle("手動新增")
                .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("取消") { dismiss()}
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("儲存") { save()}
                        .disabled(amountMinor == nil)
                }
            }
        }
    }

    private func save() {
        guard let amountMinor else { return}
        let trimmedMerchant = merchant.trimmingCharacters(in:.whitespacesAndNewlines)
        let transaction = LedgerTransaction(
        amountMinor: amountMinor,
        currencyCode: currencyCode,
        direction: direction,
        merchant: trimmedMerchant.isEmpty ? "手動新增" : trimmedMerchant,
        category: category,
        fingerprint: "manual-\(UUID().uuidString)",
        source:.manual
    )
        modelContext.insert(transaction)
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - 貼上訊息測試匯入

struct PasteTestView: View {
    @State private var messageText = ""
    @State private var senderText = ""
    @State private var resultText: String?

    /// 合成範例，唔係真實銀行訊息。
    private struct SampleMessage: Identifiable {
        var title: String
        var message: String
        var id: String { title }
    }

    private let samples: [SampleMessage] = [
    SampleMessage(title: "超市簽賬（合成）", message: "【合成範例】閣下信用卡(尾1234)於百佳簽賬 HKD 342.50，結餘 HKD 12,345.67"),
    SampleMessage(title: "薪金入賬（合成）", message: "【合成範例】閣下戶口已存入薪金 HKD 25,000.00，結餘 HKD 40,000.00"),
    SampleMessage(title: "港鐵扣賬（合成）", message: "【合成範例】八達通於港鐵站扣賬 HK$12.50"),
    SampleMessage(title: "驗證碼（應忽略）", message: "【合成範例】你的一次性密碼是 123456，切勿向任何人透露。")
]

    var body: some View {
        NavigationStack {
            Form {
                Section("貼上銀行訊息測試") {
                    Text("唔使等真 SMS，而家就可以貼一條訊息入嚟，睇 parser 抽唔抽得啱金額、商戶同分類。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $messageText)
                        .frame(minHeight: 110)
                    TextField("寄件人（可選）", text: $senderText)
                    Button("匯入呢條訊息") {
                        let sender = senderText.trimmingCharacters(in:.whitespacesAndNewlines)
                        let outcome = TransactionImporter.importMessage(
                        messageText,
                        sender: sender.isEmpty ? nil : sender,
                        source:.pasteTest
                    )
                        resultText = outcome.dialogText
                    }
                        .disabled(messageText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    if let resultText {
                        Text(resultText)
                            .font(.footnote)
                    }
                }

                Section("合成範例（撳一下填入）") {
                    ForEach(samples) { sample in
                        Button(sample.title) {
                            messageText = sample.message
                            resultText = nil
                        }
                    }
                }
            }
                .navigationTitle("匯入測試")
        }
    }
}

// MARK: - 設定指南

struct SetupGuideView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("設定自動記帳（做一次就得）") {
                    step(1, "開 iPhone 內置「捷徑」app，去底部「自動化」分頁。")
                    step(2, "撳右上角「＋」，揀「訊息」。")
                    step(3, "寄件人揀你銀行發訊息嘅號碼／名稱；或者喺「訊息包含」填一個交易訊息先有嘅字眼，例如「簽賬」或者卡尾號。")
                    step(4, "揀「立即執行」，唔好揀「執行前詢問」，咁先會全自動。")
                    step(5, "撳「下一步」→「新增空白捷徑」，搜尋並加入本 app 嘅「匯入銀行訊息」動作。")
                    step(6, "撳動作入面嘅「訊息內容」欄位，揀「捷徑輸入」（Shortcut Input）。呢步最重要，唔揀就冇訊息內容傳入。")
                    step(7, "完成儲存。之後每次收到符合條件嘅銀行訊息，就會自動記帳。")
                }
                Section("要留意") {
                    Label("只會處理設定好之後新收到嘅訊息，舊訊息唔會自動補入。", systemImage: "clock.arrow.circlepath")
                    Label("銀行 app 嘅 push 通知唔等於 SMS，呢個自動化只睇到「訊息」app 入面嘅訊息。", systemImage: "bell.slash")
                    Label("驗證碼同推廣訊息會被忽略；唔肯定嘅交易會標記「待確認」。", systemImage: "checkmark.shield")
                    Label("所有資料只儲喺你部 iPhone，唔會上傳去任何伺服器。", systemImage: "lock.fill")
                }
                Section("測試方法") {
                    Text("去「匯入測試」分頁，貼一條銀行訊息（記得遮住卡號同結餘先好分享俾人睇），即刻知 parser 啱唔啱。")
                }
            }
                .navigationTitle("設定指南")
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment:.top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .frame(width: 26, height: 26)
                .background(Color.accentColor.opacity(0.15))
                .clipShape(Circle())
            Text(text)
        }
            .padding(.vertical, 2)
    }
}
