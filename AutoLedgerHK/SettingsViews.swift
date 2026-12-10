import SwiftUI
import SwiftData

// MARK: - 設定

struct SettingsView: View {
@Query(sort: \LedgerTransaction.createdAt, order:.reverse)
private var transactions: [LedgerTransaction]

@State private var exportURL: URL? = nil

var body: some View {
NavigationStack {
ZStack {
Theme.background.ignoresSafeArea()
List {
Section("自動記帳") {
NavigationLink {
SetupGuideView()
} label: {
Label("捷徑自動化設定指南", systemImage: "wand.and.stars")
}
NavigationLink {
PasteTestView()
} label: {
Label("貼上訊息測試匯入", systemImage: "doc.on.clipboard")
}
NavigationLink {
PendingTransactionsView()
} label: {
Label("待確認交易", systemImage: "clock.badge.exclamationmark")
}
}
.listRowBackground(Theme.card)

Section("記帳") {
NavigationLink {
CategoryListView()
} label: {
Label("分類", systemImage: "square.grid.2x2.fill")
}
NavigationLink {
SubscriptionListView(transactions: transactions)
.background(Theme.background)
.navigationTitle("定期交易")
} label: {
Label("定期交易 / 訂閱", systemImage: "repeat.circle.fill")
}
}
.listRowBackground(Theme.card)

Section("資料") {
if let exportURL = exportURL {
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
Text("共 \(transactions.count) 筆交易（包括待確認）。資料只儲喺部機，建議定期匯出 CSV 備份。")
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
.listRowBackground(Theme.card)

Section("關於") {
HStack {
Text("版本")
Spacer()
Text("2.0")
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
.navigationTitle("設定")
.navigationBarTitleDisplayMode(.inline)
.onChange(of: transactions.count) { _, _ in
exportURL = nil
}
}
}

private func makeCSVFile() -> URL? {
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

// MARK: - 分類列表

struct CategoryListView: View {
var body: some View {
ZStack {
Theme.background.ignoresSafeArea()
List {
ForEach(ExpenseCategory.allCases) { category in
HStack(spacing: 12) {
Image(systemName: category.systemImageName)
.foregroundStyle(Theme.categoryColor(category))
.frame(width: 34, height: 34)
.background(Theme.categoryColor(category).opacity(0.16))
.clipShape(Circle())
Text(category.rawValue)
.foregroundStyle(.white)
}
.listRowBackground(Theme.card)
}
}
.listStyle(.insetGrouped)
.scrollContentBackground(.hidden)
}
.navigationTitle("分類")
.navigationBarTitleDisplayMode(.inline)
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
