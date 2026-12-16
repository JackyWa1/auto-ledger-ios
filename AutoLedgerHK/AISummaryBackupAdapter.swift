import Foundation
import SwiftData
import SwiftUI

// MARK: - Round3 AI 摘要 context adapter + 備份匯出 UI
//
// 純邏輯喺 AISummaryBackupLogic.swift；呢度負責將 SwiftData 交易／
// 卡規則投影做 value type，同埋備份匯出 section。
//
// 檔案協調：BackupView 本體喺 FeatureViews.swift（Round3 分類預算
// 同步改緊嗰個檔），所以匯出 section 做成獨立 view，經
// SettingsSubpages.swift（一般設定 → 資料）入；之後合併嗰陣可以
// 將 BackupExportSection 直接搬入 BackupView 取代舊嘅產生掣，
// 邏輯唔使改。

enum AISummaryContextAdapter {
    /// 目前帳本交易 → 近 6 個月摘要 context（俾 Gemini／Apple
    /// Intelligence prompt 用）。transactions 應該已經係目前帳本
    /// 篩選好嘅（AIChatView／統計頁都係咁傳）；卡結欠經
    /// CardRepaymentHelper 計，佢內部再按目前帳本隔離。
    /// 金額經 maskedBalanceText：隱藏結餘開咗就全部「****」。
    static func summaryContext(transactions: [LedgerTransaction],
                               languageCode: String,
                               reference: Date = Date()) -> String {
        // P1 privacy: hidden-account subscription entries and hidden
        // cards never enter the AI summary context sent to Gemini.
        let entries = transactions.filter { transaction in
            !(LedgerStats.categoryIdentityMatch(raw: transaction.categoryRaw)
                == .subscription
              && AccountBalanceCalculator.isHiddenAccount(
                    AccountBalanceCalculator.isBlankAccountName(
                        transaction.accountName)
                        ? "現金" : transaction.accountName))
        }.map { transaction in
            AISummaryEntry(
                date: transaction.createdAt,
                direction: {
                    switch transaction.direction {
                    case .expense: return .expense
                    case .income: return .income
                    case .transfer: return .transfer
                    }
                }(),
                category: transaction.categoryRaw,
                subcategory: transaction.customCategoryName,
                amountMinor: FeatureStore.convertedMinor(for: transaction),
                isConfirmed: transaction.status == .confirmed,
                isTrashed: transaction.isTrashed)
        }
        let cards = FeatureStore.cardRules.filter {
            !AccountBalanceCalculator.isHiddenAccount($0.name)
        }.map { rule in
            let dueDate = CardRepaymentHelper.relevantDueDate(
                for: rule, reference: reference)
            return AISummaryCard(
                name: rule.name,
                balanceMinor: CardRepaymentHelper.balanceMinor(
                    rule: rule, transactions: transactions, reference: reference),
                dueDate: dueDate,
                daysUntilDue: CardRepaymentHelper.daysUntilDue(
                    for: rule, reference: reference),
                isPaid: CardRepaymentHelper.isPaid(rule: rule, dueDate: dueDate))
        }
        return AISummaryContextBuilder.build(
            entries: entries,
            cards: cards,
            reference: reference,
            isEnglish: AppLanguage.isEnglish(code: languageCode),
            amountText: { FeatureStore.maskedBalanceText($0) })
    }
}

// MARK: - 備份匯出（目前帳本／全部帳本 + 上次備份提醒）

/// 備份匯出 section：揀範圍（目前帳本／全部帳本）→ 產生 → 分享；
/// 顯示上次產生備份日期，超過 30 日（或者從未）就出提醒。
/// transactions 要包全部帳本＋垃圾桶（同 BackupView 嘅 @Query 一致，
/// 刪除先同步到）；目前帳本範圍喺呢度按 currentLedger 篩。
struct BackupExportSection: View {
    var transactions: [LedgerTransaction]
    var currentLedger: String
    var appLanguage: String

    @State private var scope: BackupExportScope = .allLedgers
    @State private var exportURL: URL? = nil
    @State private var message = ""
    @State private var lastBackup: (date: Date, scope: BackupExportScope?)? =
        BackupExportRecord.lastBackup()

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var scopedTransactions: [LedgerTransaction] {
        switch scope {
        case .currentLedger:
            return transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
        case .allLedgers:
            return transactions
        }
    }

    var body: some View {
        Section(t("備份匯出", "Backup export")) {
            Picker(t("匯出範圍", "Export scope"), selection: $scope) {
                Text(t("全部帳本", "All ledgers")).tag(BackupExportScope.allLedgers)
                Text(t("目前帳本", "Current ledger")).tag(BackupExportScope.currentLedger)
            }
            .pickerStyle(.segmented)
            .onChange(of: scope) { _, _ in
                // 換咗範圍，舊檔即刻失效，唔好分享錯範圍嘅備份。
                exportURL = nil
                message = ""
            }

            if let exportURL = exportURL {
                ShareLink(item: exportURL) {
                    Label(t("分享備份檔", "Share Backup File"),
                          systemImage: "square.and.arrow.up")
                }
            } else {
                Button(t("產生備份檔", "Create Backup File")) {
                    exportURL = makeBackupFile()
                    message = exportURL == nil
                        ? UserFacingError.message(.backupCreate, code: appLanguage)
                        : ""
                    if exportURL != nil {
                        lastBackup = BackupExportRecord.lastBackup()
                    }
                }
            }

            lastBackupRow

            Text(scope == .allLedgers
                ? t("全部帳本備份包含所有帳本嘅全部交易（包括垃圾桶）、期初結餘、自訂分類、定期規則、卡、目標、商戶學習規則、標籤、月預算、每月備註、信任商戶、自訂匯率、提醒設定同偏好設定（原始銀行訊息同收據相片唔入備份）。換機／重裝用呢份就一次過還原晒；但入面有晒所有帳本，傳俾屋企人共享之前諗清楚。備份檔係明文 JSON，任何人開到就睇到全部帳目，唔好亂傳。存去檔案／iCloud Drive 就得。",
                    "The all-ledgers backup includes every transaction from all ledgers (including Trash), opening balances, custom categories, recurring rules, cards, goals, learned merchant rules, tags, monthly budget, monthly notes, trusted merchants, custom exchange rates, reminder settings and preferences (raw bank messages and receipt photos are excluded). Use it to restore everything at once on a new phone — but it contains all your ledgers, so think before sharing it with family. The backup file is plain-text JSON — anyone who opens it can read the whole ledger, so do not share it carelessly. Save it to Files or iCloud Drive.")
                : t("目前帳本備份只包「\(currentLedger)」嘅交易（包括垃圾桶，等屋企人合併嗰陣刪除都會同步；其他帳本唔包，帳本名都唔會洩漏），加埋呢啲交易用到嘅自訂分類、標籤同自訂戶口名。期初結餘、定期規則、卡、目標、商戶學習規則、月預算、每月備註、信任商戶、匯率、提醒同偏好設定呢啲全局設定唔入單帳本檔，屋企人匯入嗰陣亦唔會俾呢份檔覆寫佢哋嘅設定（原始銀行訊息同收據相片唔入備份）。備份檔係明文 JSON，唔好亂傳。",
                    "The current-ledger backup only includes transactions from \"\(currentLedger)\" (including Trash, so deletions sync when family merge it; other ledgers and their names are not included), plus the custom categories, tags and custom account names those transactions use. Global settings — opening balances, recurring rules, cards, goals, learned merchant rules, monthly budget and notes, trusted merchants, exchange rates, reminders and preferences — are not in a single-ledger file, and importing it will not overwrite the recipient's settings (raw bank messages and receipt photos are excluded). The backup file is plain-text JSON — do not share it carelessly."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)

            if !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
            }
        }
        .listRowBackground(Theme.card)
        .onAppear {
            // 入返呢版就失效舊檔（編輯咗交易筆數唔變都唔會觸發
            // onChange，舊備份唔可以俾人分享出去），同 BackupView 一致。
            exportURL = nil
            lastBackup = BackupExportRecord.lastBackup()
        }
        .onChange(of: transactions.count) { _, _ in
            exportURL = nil
        }
        .onChange(of: currentLedger) { _, _ in
            exportURL = nil
        }
    }

    @ViewBuilder
    private var lastBackupRow: some View {
        let status = BackupReminderPolicy.status(lastBackup: lastBackup?.date)
        switch status {
        case .never:
            Label(t("未產生過備份檔，建議而家產生一份存去檔案／iCloud Drive。",
                    "No backup file created yet — create one now and save it to Files or iCloud Drive."),
                  systemImage: "externaldrive.fill.badge.exclamationmark")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .due(let daysAgo):
            Label(t("上次產生備份係 \(daysAgo) 日前（\(lastBackupDateText)），超過 \(BackupReminderPolicy.thresholdDays) 日，建議再產生一份。",
                    "Last backup was created \(daysAgo) day(s) ago (\(lastBackupDateText)) — over \(BackupReminderPolicy.thresholdDays) days. Create a fresh one."),
                  systemImage: "externaldrive.fill.badge.exclamationmark")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .ok(let daysAgo):
            Label(t("上次產生備份：\(lastBackupDateText)（\(daysAgo) 日前\(lastBackupScopeText)）",
                    "Last backup created: \(lastBackupDateText) (\(daysAgo) day(s) ago\(lastBackupScopeText))"),
                  systemImage: "externaldrive.fill.badge.checkmark")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lastBackupDateText: String {
        guard let date = lastBackup?.date else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.isEnglish(code: appLanguage)
            ? "en_US" : "zh_HK")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private var lastBackupScopeText: String {
        switch lastBackup?.scope {
        case .allLedgers:
            return t("・全部帳本", " · all ledgers")
        case .currentLedger:
            return t("・目前帳本", " · current ledger")
        case nil:
            return ""
        }
    }

    private func makeBackupFile() -> URL? {
        let ledgerNames = BackupExportPlanner.ledgerNames(
            scope: scope,
            currentLedger: currentLedger,
            storedLedgers: FeatureStore.ledgers,
            transactionLedgerNames: transactions.map(\.ledgerName))
        guard let data = BackupHelper.makeBackupData(
            transactions: scopedTransactions,
            ledgerNames: ledgerNames,
            scope: scope) else { return nil }
        // 同 BackupView 用同一個暫存檔名：重置資料嗰陣 DataResetter
        // 會清走佢，唔會留一份全帳本備份喺暫存區。
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("auto-ledger-backup.json")
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            // ShareLink 冇完成回呼，紀錄「產生」時間（文案照咁寫）。
            BackupExportRecord.record(scope: scope)
            return url
        } catch {
            return nil
        }
    }
}

/// 獨立備份匯出頁（一般設定 → 資料 → 備份匯出）。
struct BackupExportView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    // 包垃圾桶：刪除要同步去還原嗰部機，同 BackupView 一致。
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            List {
                BackupExportSection(transactions: transactions,
                                    currentLedger: currentLedger,
                                    appLanguage: appLanguage)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(AppLanguage.text("備份匯出", "Backup Export", code: appLanguage))
        .navigationBarTitleDisplayMode(.inline)
    }
}
