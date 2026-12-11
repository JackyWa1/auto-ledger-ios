import SwiftUI
import SwiftData

// MARK: - v4.1 偏好設定（FeatureStore extension，存 UserDefaults）

extension FeatureStore {
    /// 內置分類被自訂覆寫時，取自訂嘅 icon / color；冇覆寫就回 nil。
    static func customOverride(for category: ExpenseCategory) -> CustomCategory? {
        customCategories.first { $0.name == category.rawValue }
    }

    /// 戶口頁結餘顯示用：隱藏結餘開咗就顯示「****」，否則顯示金額（顯示貨幣）。
    /// 傳入嘅 amountMinor 已經係顯示貨幣 minor units（見 FeatureStore.convertedMinor）。
    static func maskedBalanceText(_ amountMinor: Int) -> String {
        hideBalances ? "****" : LedgerFormat.display(amountMinor)
    }

    /// 已拼好嘅金額文字（例如 AA 分帳 splitInfo 入面嘅「總額 HKD 1,000.00」）：
    /// 隱藏結餘開咗就將入面嘅貨幣金額全部換成「****」，其餘文字保留。
    /// 數字金額先用 maskedBalanceText 處理，呢度只係補返已經拼成字串嘅情況。
    static func maskedText(_ text: String) -> String {
        if !hideBalances { return text }
        let pattern = "(HKD|USD|JPY|CNY|EUR|GBP) [0-9,]+(\\.[0-9]{2})?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "****")
    }

    static func displayColor(for category: ExpenseCategory) -> Color {
        if let override = customOverride(for: category) {
            return Color(hex: override.colorHex)
        }
        return Theme.categoryColor(category)
    }
}

enum CSVExportRange: String, CaseIterable, Identifiable {
    case thisMonth
    case lastMonth
    case last30Days
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .thisMonth: return "本月"
        case .lastMonth: return "上個月"
        case .last30Days: return "最近30日"
        case .custom: return "自訂日期"
        }
    }
}

// MARK: - 設定

struct SettingsView: View {
@Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order:.reverse)
private var transactions: [LedgerTransaction]

@State private var exportURL: URL? = nil
@State private var showingShortcutSetup = false
@State private var hideBalances = false
@State private var displayCurrency = "HKD"
@State private var appLanguage = "system"
@State private var overBudgetAlertsEnabled = true
@State private var exportRange: CSVExportRange = .thisMonth
@State private var customExportStart = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
@State private var customExportEnd = Date()
@State private var showExportPreview = false

private func t(_ zh: String, _ en: String) -> String {
AppLanguage.text(zh, en, code: appLanguage)
}

var body: some View {
NavigationStack {
ZStack {
Theme.background.ignoresSafeArea()
List {
Section(t("自動記帳", "Auto Logging")) {
Button {
showingShortcutSetup = true
} label: {
HStack(spacing: 10) {
Image(systemName: "bolt.fill")
.font(.headline)
VStack(alignment: .leading, spacing: 2) {
Text(t("一鍵設定自動記帳捷徑", "One-tap auto-logging Shortcut setup"))
.font(.headline)
Text(t("通知同錢包點卡自動入待確認，撳入去跟住設定", "Notifications and card taps auto-enter the pending queue"))
.font(.caption)
}
Spacer()
Image(systemName: "chevron.right")
.font(.caption)
}
.foregroundStyle(.black)
.frame(maxWidth: .infinity, alignment: .leading)
.padding(.vertical, 10)
.padding(.horizontal, 12)
.background(Theme.accent)
.clipShape(RoundedRectangle(cornerRadius: 12))
}
.buttonStyle(.plain)
NavigationLink {
SetupGuideView()
} label: {
Label(t("捷徑自動化設定指南", "Shortcut automation guide"), systemImage: "wand.and.stars")
}
NavigationLink {
PasteTestView()
} label: {
Label(t("貼上訊息測試匯入", "Paste message to test import"), systemImage: "doc.on.clipboard")
}
NavigationLink {
PendingTransactionsView(transactions: transactions.filter { $0.status == .pending && $0.ledgerName == FeatureStore.currentLedger })
} label: {
Label(t("待確認交易", "Pending transactions"), systemImage: "clock.badge.exclamationmark")
}
NavigationLink {
TrashView()
} label: {
 Label(t("已刪除待確認", "Deleted pending"), systemImage: "trash")
}
Text(t("刪咗嘅待確認交易會喺呢度只保留 3 日，3 日內可以還原，過期自動永久刪除。", "Deleted pending transactions stay here for 3 days and can be restored within that time."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
.listRowBackground(Theme.card)

Section(t("全部功能", "All Features")) {
NavigationLink {
FeatureCenterView()
} label: {
Label(t("功能中心（OCR/語音/AI/備份/共享等）", "Feature Centre (OCR / Voice / AI / Backup / Sharing)"), systemImage: "square.grid.3x3.fill")
}
}
.listRowBackground(Theme.card)

Section(t("顯示 / 偏好", "Display")) {
Toggle(t("隱藏結餘", "Hide balances"), isOn: $hideBalances)
Text(t("開咗之後，戶口頁結餘、帳目總計同統計金額會顯示「****」。", "When on, account balances, ledger totals and stats amounts show as \"****\"."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
Picker(t("顯示貨幣", "Display currency"), selection: $displayCurrency) {
ForEach(["HKD", "USD", "JPY", "CNY", "EUR", "GBP"], id: \.self) { code in
Text(code).tag(code)
}
}
Picker(t("語言", "Language"), selection: $appLanguage) {
Text("跟隨系統").tag("system")
Text("繁體中文").tag("zh-Hant")
Text("English").tag("en")
}
Toggle(t("超支提醒", "Over-budget alerts"), isOn: $overBudgetAlertsEnabled)
Text(t("開咗先會喺超出預算嗰陣彈本機通知。", "Only alerts you on-device when you go over budget."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
.listRowBackground(Theme.card)

Section(t("記帳", "Ledger")) {
NavigationLink {
CategoryListView()
} label: {
Label(t("分類", "Categories"), systemImage: "square.grid.2x2.fill")
}
NavigationLink {
SubscriptionListView(transactions: transactions)
.background(Theme.background)
.navigationTitle("定期交易")
} label: {
Label(t("定期交易 / 訂閱", "Recurring / Subscriptions"), systemImage: "repeat.circle.fill")
}
}
.listRowBackground(Theme.card)

Section(t("資料", "Data")) {
Picker(t("匯出範圍", "Export range"), selection: $exportRange) {
ForEach(CSVExportRange.allCases) { range in
Text(range.label).tag(range)
}
}
if exportRange == .custom {
DatePicker("由", selection: $customExportStart, displayedComponents: .date)
DatePicker("至", selection: $customExportEnd, displayedComponents: .date)
}
if let exportURL = exportURL {
ShareLink(item: exportURL) {
Label("分享 CSV", systemImage: "square.and.arrow.up")
}
} else {
Button {
exportURL = makeCSVFile(transactions: exportFilteredTransactions)
} label: {
Label("匯出 CSV（\(exportFilteredTransactions.count) 筆）", systemImage: "square.and.arrow.up")
}
.disabled(transactions.isEmpty || exportFilteredTransactions.isEmpty)
}
DisclosureGroup(t("匯出預覽（共 \(exportFilteredTransactions.count) 筆）", "Export preview (\(exportFilteredTransactions.count) transactions)"), isExpanded: $showExportPreview) {
Text("預覽：共 \(exportFilteredTransactions.count) 筆交易。")
.font(.caption)
.foregroundStyle(Theme.secondaryText)
ForEach(Array(exportTopCategories.enumerated()), id: \.offset) { pair in
Text("分類第 \(pair.offset + 1) 名：\(pair.element.name)（\(pair.element.count) 筆）")
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
ForEach(Array(exportTopAccounts.enumerated()), id: \.offset) { pair in
Text("付款方式第 \(pair.offset + 1) 名：\(pair.element.name)（\(pair.element.count) 筆）")
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
Text("共 \(transactions.count) 筆交易（包括待確認）。資料只儲喺部機，建議定期匯出 CSV 備份。")
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
}
.listRowBackground(Theme.card)

Section(t("關於", "About")) {
HStack {
Text(t("版本", "Version"))
Spacer()
Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "4.1.4")
.foregroundStyle(Theme.secondaryText)
}
Text("自動記帳：銀行訊息經 iOS 捷徑自動化入待確認隊列，你撳 ✓ 先正式入帳。所有資料只儲喺你部 iPhone，唔會上傳。")
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
.listRowBackground(Theme.card)
}
.listStyle(.insetGrouped)
.scrollContentBackground(.hidden)
}
.navigationTitle(t("設定", "Settings"))
.navigationBarTitleDisplayMode(.inline)
.sheet(isPresented: $showingShortcutSetup) {
ShortcutSetupView()
}
.onAppear {
hideBalances = FeatureStore.hideBalances
displayCurrency = FeatureStore.displayCurrency
appLanguage = FeatureStore.appLanguage
overBudgetAlertsEnabled = FeatureStore.overBudgetAlertsEnabled
}
.onChange(of: hideBalances) { _, newValue in
FeatureStore.hideBalances = newValue
}
.onChange(of: displayCurrency) { _, newValue in
FeatureStore.displayCurrency = newValue
}
.onChange(of: appLanguage) { _, newValue in
FeatureStore.appLanguage = newValue
}
.onChange(of: overBudgetAlertsEnabled) { _, newValue in
FeatureStore.overBudgetAlertsEnabled = newValue
}
.onChange(of: transactions.count) { _, _ in
exportURL = nil
}
}
}

private var exportFilteredTransactions: [LedgerTransaction] {
let calendar = Calendar.current
let now = Date()
switch exportRange {
case .thisMonth:
let start = LedgerFormat.startOfMonth(now)
return transactions.filter { $0.createdAt >= start }
case .lastMonth:
let thisStart = LedgerFormat.startOfMonth(now)
let lastStart = LedgerFormat.month(byAdding: -1, to: now)
return transactions.filter { $0.createdAt >= lastStart && $0.createdAt < thisStart }
case .last30Days:
let start = calendar.date(byAdding: .day, value: -30, to: now) ?? now
return transactions.filter { $0.createdAt >= start }
case .custom:
let start = calendar.startOfDay(for: customExportStart)
let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: customExportEnd)) ?? customExportEnd
return transactions.filter { $0.createdAt >= start && $0.createdAt < end }
}
}

private struct ExportTopItem {
var name: String
var count: Int
}

private var exportTopCategories: [ExportTopItem] {
var counts: [String: Int] = [:]
for transaction in exportFilteredTransactions {
counts[transaction.categoryRaw, default: 0] += 1
}
return counts.sorted { $0.value > $1.value }.prefix(3).map { ExportTopItem(name: $0.key, count: $0.value) }
}

private var exportTopAccounts: [ExportTopItem] {
var counts: [String: Int] = [:]
for transaction in exportFilteredTransactions {
counts[transaction.accountName, default: 0] += 1
}
return counts.sorted { $0.value > $1.value }.prefix(3).map { ExportTopItem(name: $0.key, count: $0.value) }
}

private func makeCSVFile(transactions: [LedgerTransaction]) -> URL? {
var lines = ["日期,狀態,方向,金額,貨幣,商戶,分類,戶口,備註,卡尾號,來源"]
let formatter = ISO8601DateFormatter()
for transaction in transactions {
let fields = [
formatter.string(from: transaction.createdAt),
transaction.status.label,
transaction.direction.label,
String(format: "%.2f", transaction.amountMajor),
transaction.currencyCode,
transaction.merchant,
transaction.categoryRaw,
transaction.accountName,
transaction.note,
transaction.cardLast4 ?? "",
transaction.source.label
]
lines.append(fields.map(csvEscape).joined(separator: ","))
}
let url = FileManager.default.temporaryDirectory
.appendingPathComponent("auto-ledger-transactions.csv")
do {
try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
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

// MARK: - 分類列表

struct CategoryPaletteOption {
    var name: String
    var hex: String
}

enum CategoryEditorPalette {
    static let emojis = ["🍜", "🚇", "🛒", "🛍️", "🎬", "💊", "🏠", "📚", "👔", "💄", "🎁", "✈️", "🐶", "⚽", "🎮", "💰"]
    static let colors: [CategoryPaletteOption] = [
        CategoryPaletteOption(name: "綠色", hex: "2ED573"),
        CategoryPaletteOption(name: "紅色", hex: "FF4757"),
        CategoryPaletteOption(name: "藍色", hex: "1E90FF"),
        CategoryPaletteOption(name: "橙色", hex: "FFA502"),
        CategoryPaletteOption(name: "紫色", hex: "A55EEA"),
        CategoryPaletteOption(name: "粉紅", hex: "FF6B81"),
        CategoryPaletteOption(name: "黃色", hex: "FFD32A"),
        CategoryPaletteOption(name: "青色", hex: "2BCBBA"),
        CategoryPaletteOption(name: "灰色", hex: "8395A7")
    ]
}

struct CustomCategoryEditor: View {
    var onSave: (CustomCategory) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var icon: String
    @State private var colorHex: String

    init(initialName: String, initialIcon: String, initialColorHex: String, onSave: @escaping (CustomCategory) -> Void) {
        self.onSave = onSave
        _name = State(initialValue: initialName)
        _icon = State(initialValue: initialIcon)
        _colorHex = State(initialValue: initialColorHex)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                Form {
                    Section("名稱") {
                        TextField("分類名", text: $name)
                    }
                    .listRowBackground(Theme.card)
                    Section("圖示（撳一個 emoji）") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                            ForEach(CategoryEditorPalette.emojis, id: \.self) { emoji in
                                Button {
                                    icon = emoji
                                } label: {
                                    Text(emoji)
                                        .font(.title2)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(icon == emoji ? Theme.accent.opacity(0.3) : Theme.cardLight)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section("顏色") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                            ForEach(CategoryEditorPalette.colors, id: \.hex) { option in
                                Button {
                                    colorHex = option.hex
                                } label: {
                                    VStack(spacing: 4) {
                                        Circle()
                                            .fill(Color(hex: option.hex))
                                            .frame(width: 36, height: 36)
                                            .overlay(
                                                Circle()
                                                    .stroke(colorHex == option.hex ? Color.white : Color.clear, lineWidth: 3)
                                            )
                                        Text(option.name)
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(colorHex == option.hex ? Theme.cardLight : Color.clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Text("顏色係分類圖示嘅顏色，唔係文字顏色。")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Theme.card)
                    Section("即時預覽") {
                        HStack(spacing: 12) {
                            Text(icon.isEmpty ? "🏷️" : icon)
                                .font(.largeTitle)
                                .frame(width: 44, height: 44)
                                .background(Color(hex: colorHex).opacity(0.16))
                                .clipShape(Circle())
                            Circle()
                                .fill(Color(hex: colorHex))
                                .frame(width: 20, height: 20)
                            Text(name.isEmpty ? "分類名" : name)
                                .foregroundStyle(.white)
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section {
                        Button("儲存") {
                            let trimmed = name.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty {
                                onSave(CustomCategory(name: trimmed, icon: icon.isEmpty ? "🏷️" : icon, colorHex: colorHex))
                                dismiss()
                            }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .listRowBackground(Theme.card)
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("編輯分類")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
            }
        }
    }
}

struct CategoryListView: View {
    @State private var overrides: [CustomCategory] = []
    @State private var showingEditor = false
    @State private var editingOldName: String? = nil
    @State private var editingName = ""
    @State private var editingIcon = "🏷️"
    @State private var editingColorHex = "2ED573"

    private var customOnly: [CustomCategory] {
        let builtInNames = Set(ExpenseCategory.allCases.map { $0.rawValue })
        return overrides.filter { !builtInNames.contains($0.name) }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            List {
                Section("內置分類（撳入去改名、換圖示、改顏色）") {
                    ForEach(ExpenseCategory.allCases) { category in
                        Button {
                            openEditor(oldName: category.rawValue, name: category.rawValue, icon: FeatureStore.customOverride(for: category)?.icon ?? "🏷️", colorHex: FeatureStore.customOverride(for: category)?.colorHex ?? "2ED573")
                        } label: {
                            HStack(spacing: 12) {
                                if let override = FeatureStore.customOverride(for: category) {
                                    Text(override.icon)
                                        .font(.title2)
                                        .frame(width: 34, height: 34)
                                        .background(Color(hex: override.colorHex).opacity(0.16))
                                        .clipShape(Circle())
                                } else {
                                    Image(systemName: category.systemImageName)
                                        .foregroundStyle(Theme.categoryColor(category))
                                        .frame(width: 34, height: 34)
                                        .background(Theme.categoryColor(category).opacity(0.16))
                                        .clipShape(Circle())
                                }
                                Text(category.rawValue)
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.card)
                    }
                }
                Section("自訂分類") {
                    if customOnly.isEmpty {
                        Text("未有自訂分類。")
                            .foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(customOnly) { category in
                        Button {
                            openEditor(oldName: category.name, name: category.name, icon: category.icon, colorHex: category.colorHex)
                        } label: {
                            HStack(spacing: 12) {
                                Text(category.icon)
                                    .font(.title2)
                                    .frame(width: 34, height: 34)
                                    .background(Color(hex: category.colorHex).opacity(0.16))
                                    .clipShape(Circle())
                                Text(category.name)
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.card)
                    }
                    .onDelete { offsets in
                        var updated = FeatureStore.customCategories
                        for index in offsets {
                            updated.removeAll { $0.name == customOnly[index].name }
                        }
                        FeatureStore.customCategories = updated
                        overrides = updated
                    }
                }
                Section {
                    Button("新增自訂分類") {
                        openEditor(oldName: nil, name: "", icon: "🏷️", colorHex: "2ED573")
                    }
                    .foregroundStyle(Theme.accent)
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("分類")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingEditor) {
            CustomCategoryEditor(initialName: editingName, initialIcon: editingIcon, initialColorHex: editingColorHex) { saved in
                saveEdited(saved)
            }
        }
        .onAppear {
            overrides = FeatureStore.customCategories
        }
    }

    private func openEditor(oldName: String?, name: String, icon: String, colorHex: String) {
        editingOldName = oldName
        editingName = name
        editingIcon = icon
        editingColorHex = colorHex
        showingEditor = true
    }

    private func saveEdited(_ saved: CustomCategory) {
        var updated = FeatureStore.customCategories
        if let oldName = editingOldName {
            updated.removeAll { $0.name == oldName }
        }
        updated.removeAll { $0.name == saved.name }
        updated.append(saved)
        FeatureStore.customCategories = updated
        overrides = updated
    }
}

// MARK: - 設定指南

struct SetupGuideView: View {
var body: some View {
ZStack {
Theme.background.ignoresSafeArea()
List {
Section("設定自動記帳（做一次就得）") {
step(1, "開 iPhone 內置「捷徑」app，去底部「自動化」分頁。")
step(2, "撳右上角「＋」，揀「訊息」。")
step(3, "寄件人揀你銀行發訊息嘅號碼／名稱；或者喺「訊息包含」填一個交易訊息先有嘅字眼，例如「簽賬」或者卡尾號。")
step(4, "揀「立即執行」，唔好揀「執行前詢問」，咁先會全自動。")
step(5, "撳「下一步」→「新增空白捷徑」，搜尋並加入本 app 嘅「匯入銀行訊息」動作。")
step(6, "撳動作入面嘅「訊息內容」欄位，揀「捷徑輸入」（Shortcut Input）。呢步最重要，唔揀就冇訊息內容傳入。")
step(7, "完成儲存。之後每次收到符合條件嘅銀行訊息，就會自動入「待確認交易」，你撳 ✓ 先正式入帳。")
}
.listRowBackground(Theme.card)

Section("要留意") {
Label("只會處理設定好之後新收到嘅訊息，舊訊息唔會自動補入。", systemImage: "clock.arrow.circlepath")
Label("銀行 app 嘅 push 通知唔等於 SMS，呢個自動化只睇到「訊息」app 入面嘅訊息。", systemImage: "bell.slash")
Label("驗證碼同推廣訊息會被忽略；自動匯入嘅交易會先入待確認隊列。", systemImage: "checkmark.shield")
Label("所有資料只儲喺你部 iPhone，唔會上傳去任何伺服器。", systemImage: "lock.fill")
}
.listRowBackground(Theme.card)

Section("測試方法") {
Text("去「設定 → 貼上訊息測試匯入」，貼一條銀行訊息（記得遮住卡號同結餘先好分享俾人睇），即刻知 parser 啱唔啱。")
}
.listRowBackground(Theme.card)
}
.listStyle(.insetGrouped)
.scrollContentBackground(.hidden)
}
.navigationTitle("設定指南")
.navigationBarTitleDisplayMode(.inline)
}

private func step(_ number: Int, _ text: String) -> some View {
HStack(alignment:.top, spacing: 12) {
Text("\(number)")
.font(.headline)
.foregroundStyle(.black)
.frame(width: 26, height: 26)
.background(Theme.accent)
.clipShape(Circle())
Text(text)
.foregroundStyle(.white)
}
.padding(.vertical, 2)
}
}

// MARK: - 貼上訊息測試匯入

struct PasteTestView: View {
@State private var messageText = ""
@State private var senderText = ""
@State private var resultText: String? = nil

private struct SampleMessage: Identifiable {
var title: String
var message: String
var id: String { title}
}

private let samples: [SampleMessage] = [
SampleMessage(title: "超市簽賬（合成）", message: "閣下信用卡(尾1234)於百佳簽賬 HKD 342.50，結餘 HKD 12,345.67"),
SampleMessage(title: "薪金入賬（合成）", message: "閣下戶口已存入薪金 HKD 25,000.00，結餘 HKD 40,000.00"),
SampleMessage(title: "港鐵扣賬（合成）", message: "八達通於港鐵站扣賬 HK$12.50"),
SampleMessage(title: "驗證碼（應忽略）", message: "你的一次性密碼是 123456，切勿向任何人透露。")
]

var body: some View {
ZStack {
Theme.background.ignoresSafeArea()
Form {
Section("貼上銀行訊息測試") {
Text("唔使等真 SMS，而家就可以貼一條訊息入嚟。匯入後會去「待確認交易」隊列。")
.font(.footnote)
.foregroundStyle(Theme.secondaryText)
TextEditor(text: $messageText)
.scrollContentBackground(.hidden)
.frame(minHeight: 110)
TextField("寄件人（可選）", text: $senderText)
Button("匯入呢條訊息") {
importPastedMessage()
}
.disabled(messageText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
if let resultText = resultText {
Text(resultText)
.font(.footnote)
.foregroundStyle(Theme.accent)
}
}
.listRowBackground(Theme.card)

Section("合成範例（撳一下填入）") {
ForEach(samples) { sample in
Button(sample.title) {
messageText = sample.message
resultText = nil
}
}
}
.listRowBackground(Theme.card)
}
.scrollContentBackground(.hidden)
}
.navigationTitle("匯入測試")
.navigationBarTitleDisplayMode(.inline)
}

private func importPastedMessage() {
let message = messageText
let sender = senderText.trimmingCharacters(in:.whitespacesAndNewlines)
Task { @MainActor in
let outcome = TransactionImporter.importMessage(
message,
sender: sender.isEmpty ? nil : sender,
source:.pasteTest
)
resultText = outcome.dialogText
}
}
}

// MARK: - 一鍵設定自動記帳捷徑

struct ShortcutSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var openFailed = false
    @State private var showShortcutMissing = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                List {
                    Section {
                        if let shortcutURL = ShortcutFileHelper.bundledShortcutURL() {
                            ShareLink(item: shortcutURL) {
                                HStack(spacing: 10) {
                                    Image(systemName: "square.and.arrow.down.fill")
                                        .font(.headline)
                                    Text("加入完整版捷徑（一撳加入）")
                                        .font(.headline)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                }
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 12)
                                .background(Theme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                showShortcutMissing = true
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "square.and.arrow.down.fill")
                                        .font(.headline)
                                    Text("加入完整版捷徑（一撳加入）")
                                        .font(.headline)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                }
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 12)
                                .background(Theme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                        if showShortcutMissing {
                            Text("捷徑檔案未包含喺呢個版本，請去對話下載。")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section {
                        Button {
                            openShortcutsApp()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bolt.fill")
                                    .font(.headline)
                                Text("開啟捷徑 App 建立自動化")
                                    .font(.headline)
                                Spacer()
                                Image(systemName: "arrow.up.forward.app")
                            }
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 12)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        if openFailed {
                            Text("開唔到捷徑 App，請自己去主畫面開「捷徑」，再跟下面步驟做。")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Text("iOS 唔俾其他 app 直接幫你建立自動化，所以要喺捷徑 App 入面撳幾下。設定一次就得，之後交易會自動入「待確認」，你撳 ✓ 先正式入帳。")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Theme.card)

                    Section("自動化一：通知（AlipayHK／Mox／WeChat 等）") {
                        stepRow(1, "開「捷徑」→ 底部「自動化」→ 右上角「＋」。")
                        stepRow(2, "揀「通知」（如果搵唔到，代表你部機 iOS 版本未有呢個觸發，改用下面錢包點卡或者訊息自動化）。")
                        stepRow(3, "App 預選名單：AlipayHK、WeChat、PayMe、八達通、支付寶、銀包、Mox、ZA Bank、HSBC、恒生、BOCHK、渣打、DBS、訊息、拼多多、淘寶。你冇裝嘅 app 唔使理，唔會觸發，亦唔影響其他 app。")
                        stepRow(4, "揀「立即執行」，唔好揀「執行前詢問」。")
                        stepRow(5, "撳「下一步」→「新增空白捷徑」，搜尋「記錄交易」，加入本 app 嘅「記錄交易」動作。")
                        stepRow(6, "只接一個欄位：撳「Body」→ 揀「內文」。其他欄位全部唔使填，留空就得。")
                        stepRow(7, "完成儲存。之後嗰個 app 一出交易通知，就會自動入待確認隊列。")
                    }
                    .listRowBackground(Theme.card)

                    Section("自動化二：錢包點卡（八達通／Apple Pay）") {
                        stepRow(1, "開「捷徑」→ 底部「自動化」→ 右上角「＋」。")
                        stepRow(2, "揀「錢包」，再揀「點一下任何卡」（或者揀指定嗰張八達通／信用卡）。")
                        stepRow(3, "揀「立即執行」，唔好揀「執行前詢問」。")
                        stepRow(4, "撳「下一步」→「新增空白捷徑」，搜尋「記錄交易」，加入本 app 嘅「記錄交易」動作。")
                        stepRow(5, "只接一個欄位：撳「金額」→ 揀「數量／金額」。其他欄位全部唔使填，留空就得。")
                        stepRow(6, "完成儲存。之後每次拍卡／Apple Pay 付款，就會自動入待確認隊列。")
                    }
                    .listRowBackground(Theme.card)

                    Section("要留意") {
                        Label("自動化只會處理設定好之後嘅新通知／新交易，舊嘅唔會補入。", systemImage: "clock.arrow.circlepath")
                        Label("驗證碼通知會被忽略；唔肯定嘅交易會標記「請核對」。", systemImage: "checkmark.shield")
                        Label("銀行 SMS 亦可以用「訊息」自動化加「匯入銀行訊息」動作，詳情睇設定指南。", systemImage: "message.fill")
                        Label("所有資料只儲喺你部 iPhone，唔會上傳去任何伺服器。", systemImage: "lock.fill")
                    }
                    .listRowBackground(Theme.card)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("一鍵設定自動記帳")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func openShortcutsApp() {
        guard let url = URL(string: "shortcuts://") else {
            openFailed = true
            return
        }
        openURL(url) { accepted in
            if !accepted {
                openFailed = true
            }
        }
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .foregroundStyle(.black)
                .frame(width: 26, height: 26)
                .background(Theme.accent)
                .clipShape(Circle())
            Text(text)
                .foregroundStyle(.white)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 完整版捷徑（base64 內嵌，二進制檔唔可以直接經 GitHub 上載）

enum ShortcutFileHelper {
    static func bundledShortcutURL() -> URL? {
        guard let b64URL = Bundle.main.url(forResource: "ShortcutData", withExtension: "b64"),
              let b64 = try? String(contentsOf: b64URL, encoding: .utf8),
              let data = Data(base64Encoded: b64.filter { !$0.isWhitespace }) else {
            return nil
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("記錄到自動記帳-完整版.shortcut")
        do {
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }
}
