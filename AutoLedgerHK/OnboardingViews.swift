import SwiftUI

// MARK: - Round19：首次開啟 onboarding
//
// 以前第一次開 app 直接跌入空帳目頁，冇任何引導：核心功能
// （捷徑自動記帳）要自己去設定搵，通知授權仲喺未講清楚用途
// 之前就彈。空狀態文字叫用家「等銀行訊息自動入待確認」，
// 但未設定捷徑根本唔會有訊息入嚟，誤導。
//
// 而家：未完成 onboarding + 完全冇交易先顯示一次過引導頁
// （可跳過）；已有資料嘅舊用家升級唔會見到（ContentView
// 見到有資料會靜靜標記完成）。通知授權延後到引導頁關閉
// 之後先請求。重置資料會清走完成標記，重置後當新用家。

enum OnboardingPolicy {
    static let completedKey = "hasCompletedOnboarding"

    /// 顯示引導頁嘅條件：未完成過 + 一筆交易都冇。
    /// 有資料（舊用家升級／已開始用）永遠唔彈。
    static func shouldShow(hasCompleted: Bool, transactionCount: Int) -> Bool {
        // Overnight round47 fuzz2：負數 count（損壞狀態）當零
        // 處理，唔好跌去「已有資料」分支靜靜標記完成、永遠
        // 唔出引導頁。
        !hasCompleted && transactionCount <= 0
    }

    /// 開 app 嗰陣可唔可以即刻請求通知授權：完成咗引導
    /// （或者已有資料，ContentView 會標記完成）先得。
    /// 全新用家要等引導頁講清楚、關閉之後先請求。
    static func shouldRequestNotificationsOnLaunch(hasCompleted: Bool) -> Bool {
        hasCompleted
    }

    /// Overnight round12：完成標記由 true 變 false 只會係重置
    /// 資料（當新用家）。ContentView 嘅 didEvaluateOnboarding
    /// 喺同一個 session 已經用咗，唔另外處理嘅話引導頁要
    /// 等下次開 app 先出，同「重置後當新用家」講法唔符。
    /// 解鎖狀態先彈（鎖定畫面之上唔彈引導頁）。
    static func shouldShowAfterCompletionCleared(isUnlocked: Bool) -> Bool {
        isUnlocked
    }
}

/// 帳目每日列表空狀態分類。以前所有情況共用一句
/// 「呢個月未有已確認交易…等銀行訊息」，搜尋／篩選冇結果、
/// 得待確認、第一次用全部講錯。
enum LedgerEmptyStateKind: Equatable {
    /// 完全冇交易（首次使用／重置後）。
    case firstRun
    /// 搜尋或者篩選緊，冇符合結果。
    case noMatches
    /// 呢個月未有已確認，但有待確認等緊確認。
    case pendingOnly
    /// 呢個月真係冇已確認交易（其他月份可能有）。
    case monthEmpty

    static func decide(hasAnyTransaction: Bool,
                       hasPending: Bool,
                       isFiltering: Bool) -> LedgerEmptyStateKind {
        // 篩選緊嗰陣最重要係講明「搵唔到」，唔好叫人新增交易。
        if isFiltering { return .noMatches }
        if !hasAnyTransaction { return .firstRun }
        if hasPending { return .pendingOnly }
        return .monthEmpty
    }
}

struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var showingShortcutSetup = false

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                // AX 大字級／細屏都要捲得到，底部掣永遠撳得到。
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        MeowneyWordmark()
                        Text(t("歡迎使用 Meowneys", "Welcome to Meowneys"))
                            .font(.title2)
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(t("銀行／支付通知自動入帳，你撳 ✓ 先正式入帳。帳目資料儲喺你部 iPhone；只有你主動用 Gemini、許願等連網功能嗰陣，先會傳送該功能需要嘅資料。",
                               "Bank and payment notifications log themselves — you tap ✓ to confirm. Your ledger is stored on your iPhone; data is only sent when you choose to use online features such as Gemini or Wishlist, and only what that feature needs."))
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        stepCard(
                            number: 1,
                            icon: "bolt.fill",
                            title: t("設定自動記帳（做一次就得）", "Set up auto-logging (one time)"),
                            detail: t("跟住捷徑設定加入自動化，之後交易通知會自動入「待確認」隊列。未設定之前，唔會有交易自動入嚟。",
                                      "Add the Shortcut automations and transaction notifications will enter the pending queue automatically. Until this is set up, nothing arrives on its own.")
                        )
                        stepCard(
                            number: 2,
                            icon: "checkmark.circle.fill",
                            title: t("待確認先入帳", "Pending first, then confirmed"),
                            detail: t("自動入嚟嘅交易會先放喺帳目頁頂嘅「待確認」，你核對金額同分類，撳 ✓ 先計入統計同戶口結餘。",
                                      "Auto-logged transactions wait at the top of the Ledger tab. Check the amount and category, then tap ✓ to count them in stats and balances.")
                        )
                        stepCard(
                            number: 3,
                            icon: "plus.circle.fill",
                            title: t("手動入帳都得", "Manual entry works too"),
                            detail: t("撳右下角 + 可以手動新增；撳相機圖示可以影收據入帳。戶口期初結餘喺「戶口」頁設定。",
                                      "Tap + at the bottom right to add manually, or the camera icon to scan a receipt. Set opening balances on the Accounts tab.")
                        )

                        Button {
                            showingShortcutSetup = true
                        } label: {
                            Text(t("設定自動記帳捷徑", "Set up the auto-logging Shortcut"))
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.vertical, 6)
                                .background(Theme.accentFill)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("onboardingShortcutSetupButton")

                        Button {
                            dismiss()
                        } label: {
                            Text(t("遲啲先，開始用", "Later — start using the app"))
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.accent)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("onboardingSkipButton")

                        Text(t("之後隨時可以喺「設定 → 自動記帳」再設定。",
                               "You can set this up any time later in Settings → Auto Logging."))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        // Overnight round35：關閉引導頁之後會請求通知
                        // 授權，以前成頁冇提通知，用戶唔知個系統彈窗
                        // 點解出現、通知有咩用，好易直接拒絕。
                        // Overnight round47：跳過／下拉關閉一樣會
                        // 請求授權（sheet onDismiss），文案唔好淨
                        // 講「撳完成」，唔係跳過嘅用戶照樣俾彈窗
                        // 嚇親。
                        Text(t("關閉呢頁之後，iOS 會問你允唔允許通知：允許咗，交易入待確認、預算同還款到期嗰陣先會提醒你。唔允許都用到，之後可以喺「設定 → 一般」再開。",
                               "After you close this page, iOS will ask about notifications: allowing them lets Meowneys remind you about pending transactions, budgets and card due dates. The app works without them, and you can turn them on later in Settings → General."))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .readableContentWidth()
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("完成", "Done")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("onboardingDoneButton")
                }
            }
            .sheet(isPresented: $showingShortcutSetup) {
                ShortcutSetupView()
                    .meowneysAppearance() // Overnight round35：跟外觀設定
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }

    private func stepCard(number: Int, icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .accessibilityHidden(true) // 裝飾圖示，唔好讀 symbol 名
                .font(.headline)
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accent.opacity(0.16))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("\(number). \(title)")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
