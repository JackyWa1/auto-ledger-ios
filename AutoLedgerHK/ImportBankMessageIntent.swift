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
        let outcome = await MainActor.run {
            TransactionImporter.importMessage(messageText, sender: senderText, source: .shortcut)
        }
        return .result(dialog: IntentDialog("\(outcome.dialogText)"))
    }
}

/// 令 Siri／捷徑搜尋搵到呢個動作。
/// 注意：message 係必填參數，經 Siri 觸發嗰陣系統會追問內容；
/// 自動化入面就由「捷徑輸入」直接傳入。
struct AutoLedgerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ImportBankMessageIntent(),
            phrases: ["用 \(.applicationName) 匯入銀行訊息"],
            shortTitle: "匯入銀行訊息",
            systemImageName: "text.badge.plus"
        )
    }
}
