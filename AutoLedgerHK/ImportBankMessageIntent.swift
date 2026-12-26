import AppIntents
import Foundation

/// 俾 iOS「捷徑」自動化呼叫嘅 App Intent。
///
/// 用法：捷徑 → 自動化 → 訊息（篩選銀行寄件人／關鍵字）→ 立即執行 →
/// 加入「匯入銀行訊息」動作 → 訊息內容揀「捷徑輸入」（Shortcut Input）。
struct ImportBankMessageIntent: AppIntent {
    static let title: LocalizedStringResource = "匯入銀行訊息"
    static let description = IntentDescription("解析銀行交易訊息，自動記入帳本。驗證碼同推廣訊息會被忽略。")
    /// 背景執行，唔好彈開 app 打擾用家。
    static let openAppWhenRun: Bool = false

    @Parameter(title: "訊息內容")
    var message: String

    @Parameter(title: "寄件人")
    var sender: String?

    static var parameterSummary: some ParameterSummary {
        Summary("匯入銀行訊息：\(\.$message)") {
            \.$sender
        }
    }

    init() {}

    init(message: String, sender: String? = nil) {
        self.message = message
        self.sender = sender
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let messageText = message
        let senderText = sender
        let outcome = await MainActor.run { () -> ImportOutcome in
            let result = TransactionImporter.importMessage(messageText, sender: senderText, source: .shortcut)
            // Round18：背景匯入完即刷新 widget／Watch 快照——以前
            // 要等用家開 app，widget 待確認數先更新。
            WidgetSnapshot.refreshFromStore()
            return result
        }
        // Let the off-main daily scan finish before iOS suspends the intent.
        await DailyCheckCenter.shared.waitForRefresh()
        return .result(dialog: IntentDialog("\(outcome.shortcutDialogText)"))
    }
}

/// 令 Siri／捷徑搜尋搵到呢個動作。
/// 注意：message 係必填參數，經 Siri 觸發嗰陣系統會追問內容；
/// 自動化入面就由「捷徑輸入」直接傳入。
/// 俾「通知」同「錢包點卡」自動化呼叫嘅 App Intent，參數全部可選。
///
/// 通知自動化接駁：Body = 內文、Title = 標題、App = App 名稱。
/// 錢包點卡自動化接駁：金額 = 數量／金額、商戶 = 商戶、卡或票證 = 卡或票證。
/// 交易會入「待確認」隊列，唔會彈開 app。
struct RecordTransactionIntent: AppIntent {
    static let title: LocalizedStringResource = "記錄交易"
    static let description = IntentDescription("將通知或者錢包點卡嘅交易記入帳本待確認隊列。參數全部可選，捷徑接駁邊啲變數就用邊啲。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "金額", default: "")
    var amount: String

    @Parameter(title: "商戶", default: "")
    var merchant: String

    @Parameter(title: "卡或票證", default: "")
    var card: String

    @Parameter(title: "名稱", default: "")
    var name: String

    @Parameter(title: "App", default: "")
    var app: String

    @Parameter(title: "Title", default: "")
    var notificationTitle: String

    @Parameter(title: "Subtitle", default: "")
    var subtitle: String

    @Parameter(title: "Body", default: "")
    var body: String

    @Parameter(title: "日期", default: "")
    var date: String

    static var parameterSummary: some ParameterSummary {
        Summary("記錄交易") {
            \.$amount
            \.$merchant
            \.$card
            \.$name
            \.$app
            \.$notificationTitle
            \.$subtitle
            \.$body
            \.$date
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let amountText = amount
        let merchantText = merchant
        let cardText = card
        let nameText = name
        let appText = app
        let titleText = notificationTitle
        let subtitleText = subtitle
        let bodyText = body
        let dateText = date
        let outcome = await MainActor.run { () -> ImportOutcome in
            let result = TransactionImporter.importShortcutTransaction(
                amount: amountText,
                merchant: merchantText,
                card: cardText,
                name: nameText,
                app: appText,
                title: titleText,
                subtitle: subtitleText,
                body: bodyText,
                date: dateText
            )
            // Round18：同上，背景入帳即刷新 widget／Watch。
            WidgetSnapshot.refreshFromStore()
            return result
        }
        // Let the off-main daily scan finish before iOS suspends the intent.
        await DailyCheckCenter.shared.waitForRefresh()
        return .result(dialog: IntentDialog("\(outcome.shortcutDialogText)"))
    }
}

struct AutoLedgerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ImportBankMessageIntent(),
            phrases: ["用 \(.applicationName) 匯入銀行訊息"],
            shortTitle: "匯入銀行訊息",
            systemImageName: "text.badge.plus"
        )
        AppShortcut(
            intent: RecordTransactionIntent(),
            phrases: ["用 \(.applicationName) 記錄交易"],
            shortTitle: "記錄交易",
            systemImageName: "bolt.badge.plus"
        )
    }
}
