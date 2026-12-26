import SwiftUI
import SwiftData

// MARK: - v4.1.7 設定頁分組（跟 Ching v2.4.1 結構）
// 新分組頁全部放喺呢個檔案：付款擷取、一般、AI 及私隱、功能開關、標籤管理。
// 只係將現有功能重新分組，唔改月份計算、分類邏輯或者其他功能邏輯。

/// 設定分組頁共用外殼（Meowneys 深啡背景＋ insetGrouped List）。
private func settingsList<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
    ZStack {
        Theme.background.ignoresSafeArea()
        List { content() }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
    }
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
}

// MARK: - 付款擷取

struct PaymentCaptureView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    // 擷取時通知預設開；同 FeatureStore.captureNotificationsEnabled 同一個 key。
    @AppStorage("captureNotificationsEnabled") private var captureNotificationsEnabled = true
    // Overnight round3：測試掣要知總開關狀態，唔好靜默冇反應。
    @AppStorage("notificationsEnabled") private var notificationsEnabled = true
    @State private var showingShortcutSetup = false
    @State private var notificationDenied = false
    @State private var testFeedback = ""

    var body: some View {
        settingsList(title: AppLanguage.text("付款擷取", "Payment Capture", code: appLanguage)) {
            Section {
                Toggle(AppLanguage.text("擷取時通知", "Notify on capture", code: appLanguage), isOn: $captureNotificationsEnabled)
                    .onChange(of: captureNotificationsEnabled) { _, newValue in
                        // 喺設定頁開掣先要求系統授權（捷徑背景擷取唔彈授權框）；
                        // 之前拒絕咗就唔會再彈窗，改顯示下面去 iOS 設定嘅提示。
                        if newValue {
                            NotificationHelper.requestAuthorization { granted in
                                notificationDenied = !granted
                            }
                        }
                    }
                Text(AppLanguage.text("擷取交易後，通知會話你知係待確認定已入帳。開咗隱藏結餘或 Face ID，通知同捷徑提示只會顯示狀態。記得喺「一般」開啟通知，並允許 iOS 通知。", "Notifications show whether a transaction is pending or recorded. With Hide Balances or Face ID enabled, notifications and Shortcuts show only the status. Enable notifications in General and allow them in iOS.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button(AppLanguage.text("測試通知", "Test notification", code: appLanguage)) {
                    // Overnight round3：邊樣擋住就講邊樣，唔俾假訊號——
                    // 擷取／總開關關咗唔送、講明原因；授權被拒照講。
                    // Round24：開關關咗就唔好先彈系統授權框——
                    // 用戶撳測試只係想知點解冇通知，唔係想授權。
                    let switchOutcome = TestNotificationPolicy.outcome(
                        masterEnabled: notificationsEnabled,
                        captureEnabled: captureNotificationsEnabled,
                        authorized: true)
                    if switchOutcome != .send {
                        testFeedback = switchOutcome == .masterOff
                            ? AppLanguage.text(
                                "「一般」入面嘅「啟用通知」總開關關咗，測試通知冇送出，擷取通知亦唔會彈。開返總開關再試。",
                                "The master \"Enable notifications\" switch in General is off, so no test (or capture) notification was sent. Turn it on and try again.",
                                code: appLanguage)
                            : AppLanguage.text(
                                "「擷取時通知」關咗，測試通知冇送出——真擷取嗰陣亦唔會彈。開返上面個掣再試。",
                                "\"Notify on capture\" is off, so no test notification was sent — real captures won't notify either. Turn the switch above on and try again.",
                                code: appLanguage)
                        return
                    }
                    NotificationHelper.requestAuthorization { granted in
                        notificationDenied = !granted
                        switch TestNotificationPolicy.outcome(
                            masterEnabled: notificationsEnabled,
                            captureEnabled: captureNotificationsEnabled,
                            authorized: granted) {
                        case .send:
                            NotificationHelper.notify(
                                title: AppLanguage.text("已記錄待確認", "Recorded — pending confirmation", code: appLanguage),
                                // Overnight round17：隱藏結餘開住嗰陣
                                // 測試通知都遮金額，同真擷取一致，
                                // 唔好鎖屏留住金額樣式俾人誤會。
                                body: FeatureStore.hideBalances
                                    ? AppLanguage.text("支出 ****・測試商戶", "Expense **** · Test merchant", code: appLanguage)
                                    : AppLanguage.text("支出 HK$68.00・測試商戶", "Expense HK$68.00 · Test merchant", code: appLanguage),
                                identifier: "capture-test",
                                destination: "none")
                            testFeedback = AppLanguage.text(
                                "已送出測試通知。如果睇唔到 banner，拉落通知中心睇下。",
                                "Test notification sent. If no banner appears, check Notification Centre.",
                                code: appLanguage)
                        case .masterOff:
                            testFeedback = AppLanguage.text(
                                "「一般」入面嘅「啟用通知」總開關關咗，測試通知冇送出，擷取通知亦唔會彈。開返總開關再試。",
                                "The master \"Enable notifications\" switch in General is off, so no test (or capture) notification was sent. Turn it on and try again.",
                                code: appLanguage)
                        case .captureOff:
                            testFeedback = AppLanguage.text(
                                "「擷取時通知」關咗，測試通知冇送出——真擷取嗰陣亦唔會彈。開返上面個掣再試。",
                                "\"Notify on capture\" is off, so no test notification was sent — real captures won't notify either. Turn the switch above on and try again.",
                                code: appLanguage)
                        case .authorizationDenied:
                            testFeedback = AppLanguage.text(
                                "iOS 系統通知權限已被拒絕，測試通知送唔出。去 iOS 設定開啟通知再試。",
                                "iOS notification permission is denied, so the test notification can't be shown. Enable notifications in iOS Settings and try again.",
                                code: appLanguage)
                        }
                    }
                }
                .frame(minHeight: 44)
                if !testFeedback.isEmpty {
                    Text(testFeedback)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if notificationDenied {
                    Text(AppLanguage.text("iOS 系統通知權限已被拒絕，通知暫時彈唔到。", "iOS notification permission is denied, so notifications can't be shown.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.expense)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(AppLanguage.text("去 iOS 設定開啟通知", "Open iOS Settings to enable notifications", code: appLanguage)) {
                        NotificationHelper.openSystemSettings()
                    }
                    .frame(minHeight: 44)
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("規則", "Rules", code: appLanguage)) {
                NavigationLink {
                    LearnedMerchantsView()
                } label: {
                    Label(AppLanguage.text("商戶規則", "Merchant rules"), systemImage: "brain.head.profile")
                }
                NavigationLink {
                    CardRulesView()
                } label: {
                    Label(AppLanguage.text("卡片對應", "Card mapping"), systemImage: "creditcard.fill")
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("捷徑", "Shortcut", code: appLanguage)) {
                Button {
                    showingShortcutSetup = true
                } label: {
                    Label(AppLanguage.text("一鍵設定自動記帳捷徑", "One-tap auto-logging Shortcut setup"), systemImage: "bolt.fill")
                }
                NavigationLink {
                    SetupGuideView()
                } label: {
                    Label(AppLanguage.text("捷徑自動化設定指南", "Shortcut automation guide"), systemImage: "wand.and.stars")
                }
            }
            .listRowBackground(Theme.card)
        }
        .sheet(isPresented: $showingShortcutSetup) {
            ShortcutSetupView()
                .meowneysAppearance() // Overnight round35：跟外觀設定
        }
        .task {
            notificationDenied = await NotificationHelper.isAuthorizationDenied()
        }
    }
}

// MARK: - 一般

struct GeneralSettingsView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("dateFormat") private var dateFormat = "default"
    @AppStorage("showTransactionTime") private var showTransactionTime = true
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("notificationsEnabled") private var notificationsEnabled = true
    @State private var notificationDenied = false

    var body: some View {
        settingsList(title: AppLanguage.text("一般", "General", code: appLanguage)) {
            Section(AppLanguage.text("語言與日期", "Language & Date", code: appLanguage)) {
                Picker(AppLanguage.text("語言", "Language", code: appLanguage), selection: $appLanguage) {
                    Text(AppLanguage.text("跟隨系統", "Follow system", code: appLanguage)).tag("system")
                    Text("繁體中文").tag("zh-Hant")
                    Text("English").tag("en")
                }
                .onChange(of: appLanguage) { _, _ in
                    // Round6：已排卡提醒內文係舊語言，轉語言即刻重排。
                    NotificationHelper.refreshCardReminders()
                }
                Picker(AppLanguage.text("日期格式", "Date format", code: appLanguage), selection: $dateFormat) {
                    Text(AppLanguage.text("預設（跟語言）", "Default (follows language)", code: appLanguage)).tag("default")
                    Text("2026/12/11").tag("slash-ymd")
                    Text("11/12/2026").tag("slash-dmy")
                }
                Toggle(AppLanguage.text("顯示帳目時間", "Show transaction time", code: appLanguage), isOn: $showTransactionTime)
                Text(AppLanguage.text("關咗之後，帳目日期只顯示日唔顯示時間。", "When off, ledger dates show the day without the time."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("外觀", "Appearance", code: appLanguage)) {
                Picker(AppLanguage.text("外觀", "Appearance", code: appLanguage), selection: $appearance) {
                    Text(AppLanguage.text("深色", "Dark", code: appLanguage)).tag("dark")
                    Text(AppLanguage.text("淺色", "Light", code: appLanguage)).tag("light")
                    Text(AppLanguage.text("跟隨系統", "Follow system", code: appLanguage)).tag("system")
                }
                Text(AppLanguage.text("Meowneys 用深啡奶油主題；外觀主要影響系統介面（選單、鍵盤、彈窗）嘅深淺。", "Meowneys uses its dark brown and cream theme; appearance mainly affects system UI (menus, keyboard, alerts)."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("通知與顯示", "Notifications & Display", code: appLanguage)) {
                Toggle(AppLanguage.text("啟用通知", "Enable notifications", code: appLanguage), isOn: $notificationsEnabled)
                    .onChange(of: notificationsEnabled) { _, newValue in
                        if newValue {
                            // Overnight round35：等授權結果返嚟先更新
                            // 被拒提示——以前即刻查狀態，用戶未答
                            // 系統彈窗就查完，撳咗「唔允許」都唔出
                            // 去 iOS 設定嘅提示，要離開頁面再入先見。
                            NotificationHelper.requestAuthorization { granted in
                                notificationDenied = !granted
                            }
                        }
                        NotificationHelper.refreshCardReminders()
                    }
                if notificationsEnabled && notificationDenied {
                    // Round6：系統授權被拒嗰陣總開關開住都彈唔到，
                    // requestAuthorization 唔會再彈窗，要帶去 iOS 設定。
                    Text(AppLanguage.text("iOS 系統通知權限已被拒絕，通知暫時彈唔到。", "iOS notification permission is denied, so notifications can't be shown.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.expense)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(AppLanguage.text("去 iOS 設定開啟通知", "Open iOS Settings to enable notifications", code: appLanguage)) {
                        NotificationHelper.openSystemSettings()
                    }
                    .frame(minHeight: 44)
                }
                Text(AppLanguage.text("總開關：關咗就唔彈任何本機通知（擷取、預算、異常、還款、雙貓總結）。", "Master switch: when off, no local notifications are shown (capture, budget, anomaly, repayment and daily summary reminders)."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                DailyReminderToggle()
                Toggle(AppLanguage.text("隱藏結餘", "Hide balances", code: appLanguage), isOn: $hideBalances)
                    .onChange(of: hideBalances) { _, newValue in
                        // Round6：清走通知中心入面含金額嘅舊通知，
                        // 唔好鎖屏仲睇到開隱藏之前嘅金額。
                        if newValue {
                            NotificationHelper.clearDeliveredAmountNotifications()
                        }
                    }
                Text(AppLanguage.text("開咗之後，戶口頁結餘、帳目總計同統計金額會顯示「****」。", "When on, account balances, ledger totals and stats amounts show as \"****\"."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            // Round3：備份匯出（全部帳本／目前帳本＋上次備份提醒）。
            // BackupView 本體喺 FeatureViews，呢度俾多個入口，
            // 換機前唔使逐個帳本匯出。
            Section(AppLanguage.text("資料", "Data", code: appLanguage)) {
                NavigationLink {
                    BackupExportView()
                } label: {
                    Label(AppLanguage.text("備份匯出（全部帳本）", "Backup Export (All Ledgers)", code: appLanguage),
                          systemImage: "externaldrive.fill")
                }
                Text(AppLanguage.text("一次過匯出全部帳本做備份，入面會顯示上次產生備份嘅日期，超過 30 日會提醒。",
                                       "Export all ledgers in one backup file. Shows when you last created a backup and reminds you after 30 days.",
                                       code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
        .task {
            notificationDenied = await NotificationHelper.isAuthorizationDenied()
        }
        .onAppear {
            // Overnight round47：defaults 入面係變體寫法
            // （"EN"／"Light"／"slash_ymd"）嗰陣 Picker tag
            // 對唔上會空白；入頁即寫返正規值，顯示同實際
            // 行為一致。真怪值跌返預設 tag，一樣唔空白。
            appLanguage = SettingsValuePolicy.canonicalLanguage(appLanguage)
            appearance = SettingsValuePolicy.canonicalAppearance(appearance)
            dateFormat = SettingsValuePolicy.canonicalDateFormat(dateFormat)
        }
    }
}

// MARK: - AI 及私隱

struct AIPrivacyView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("aiAutoClassifyEnabled") private var aiAutoClassifyEnabled = true
    @ObservedObject private var pinGate = AIPinGate.shared

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    MeowneyHeader(title: t("AI 及私隱", "AI & Privacy"), showBack: true, onBack: { dismiss() }) {
                        EmptyView()
                    }
                    statusCard
                    if pinGate.unlocked {
                        unlockedCard
                    } else {
                        GeminiUnlockPadView(onUnlocked: { pinGate.unlock() })
                            .padding(16)
                            .background(Theme.card)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Theme.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    Text(t("本機 AI 免費使用，唔使密碼。Gemini 雲端對話經加密轉發（問題會傳去 Google），轉發失敗用返本機 AI。", "On-device AI is free and needs no PIN. Gemini cloud chat goes through an encrypted relay (questions are sent to Google); if the relay fails it falls back to on-device AI."))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(t("傳送內容講清楚：問帳目問題嗰陣，除咗問題本身，仲會附上本機計好嘅答案同近 6 個月帳目摘要（逐月總額、分類排行、卡結欠／還款日）；見圖入帳解鎖後會傳收據相片去 Gemini 辨識；AI 自動分類只傳商戶名。原始銀行訊息、卡號同銀行戶口結餘唔會傳送。", "Exactly what is sent: for ledger questions, your question plus the on-device answer and a summary of the last 6 months (monthly totals, category ranking, card balances and due dates); receipt recognition, once unlocked, sends the receipt photo to Gemini; AI auto-classification sends only the merchant name. Original bank messages, card numbers and bank account balances are never sent."))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            pinGate.refresh()
        }
    }

    private var statusCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(t("Gemini 功能", "Gemini features"))
                    .foregroundStyle(Theme.text)
                Spacer()
                if pinGate.unlocked {
                    Text(t("已解鎖", "Unlocked"))
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.income)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Theme.income.opacity(0.10))
                        .clipShape(Capsule())
                } else {
                    Text(t("未解鎖", "Locked"))
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accentLight)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Theme.accent.opacity(0.08))
                        .overlay(
                            Capsule()
                                .stroke(Theme.badgeStroke, lineWidth: 1)
                        )
                        .clipShape(Capsule())
                }
            }
            .frame(minHeight: 44)
            Divider()
                .background(Theme.border)
            Toggle(isOn: $aiAutoClassifyEnabled) {
                HStack(spacing: 8) {
                    Text(t("AI 自動商家分類", "AI auto merchant classification"))
                        .foregroundStyle(Theme.text)
                    Text(aiAutoClassifyEnabled ? t("開", "On") : t("關", "Off"))
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundStyle(aiAutoClassifyEnabled ? Theme.income : Theme.secondaryText)
                }
            }
            .frame(minHeight: 44)
            .onChange(of: aiAutoClassifyEnabled) { _, newValue in
                // Overnight round35：關閉即清 session 建議快取同
                // 進行中請求（round12 殘餘）——以前商戶名快取留
                // 到重置／殺 app 先走，關掣用戶以為即刻停晒。
                if !newValue {
                    AICategorySuggester.resetSessionState()
                }
            }
            Text(t("開咗之後，規則認唔出分類嘅新商戶會由 AI 建議分類（只會傳商戶名去 Google），建議喺待確認隊列等你確認先入帳。Gemini 未解鎖嗰陣唔會做自動分類。", "When on, new merchants the rules cannot classify will get an AI-suggested category (only the merchant name is sent to Google). The suggestion waits in the pending queue for you to confirm. Auto classification does not run while Gemini is locked."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 10)
        }
        .padding(.horizontal, 14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var unlockedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .foregroundStyle(Theme.income)
                Text(t("Gemini 已解鎖", "Gemini is unlocked"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
            }
            Text(t("呢部機已經記住解鎖，以後唔使再入密碼。", "This device remembers the unlock — you will not need to enter the PIN again."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}


// MARK: - 功能開關

struct FeatureSwitchesView: View {
    @AppStorage(LedgerOptions.starryCats) private var starryCats = false
    @AppStorage(LedgerOptions.purchasePreview) private var purchasePreview = false
    @AppStorage(LedgerOptions.reviewHints) private var reviewHints = false
    @AppStorage(LedgerOptions.pendingFilters) private var pendingFilters = false
    @AppStorage(LedgerOptions.holdDuplicates) private var holdDuplicates = false
    private func featureText(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("featureTagsEnabled") private var featureTagsEnabled = true
    @AppStorage("featureNotesEnabled") private var featureNotesEnabled = true
    @AppStorage("featureDailyNotesEnabled") private var featureDailyNotesEnabled = true
    @AppStorage("featureCalendarEnabled") private var featureCalendarEnabled = true
    @AppStorage("featureBudgetEnabled") private var featureBudgetEnabled = true
    @AppStorage("featureSubscriptionsEnabled") private var featureSubscriptionsEnabled = true

    var body: some View {
        settingsList(title: AppLanguage.text("功能開關", "Feature Switches", code: appLanguage)) {
            Section {
                Picker(featureText("帳目主題", "Ledger theme"), selection: $starryCats) {
                    Text(featureText("經典原版", "Classic")).tag(false)
                    Text(featureText("雙貓星夜", "Starry Cats")).tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("features.ledgerTheme")
                if starryCats {
                    StarryThemePreview()
                }
                Text(featureText("切換帳目首頁、待確認、預算同每日總結嘅外觀，帳目同統計保持不變。", "Change the look of your ledger, pending list, budget and daily summary. Your data stays the same."))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            } header: {
                Text(featureText("帳目主題", "Ledger theme"))
            }.listRowBackground(Theme.card)
            Section {
                Toggle(featureText("核對提示", "Review tips"), isOn: $reviewHints)
                    .accessibilityIdentifier("features.reviewHints")
                Text(featureText("喺「請核對」交易下方提示你要睇邊度，例如同額訂閱有冇重複扣款。", "See what to check on flagged transactions, such as a possible second subscription charge."))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Toggle(featureText("待確認篩選", "Pending filters"), isOn: $pendingFilters)
                    .accessibilityIdentifier("features.pendingFilters")
                Text(featureText("喺待確認清單揀「全部」、「請核對」或「疑似重複」。", "Filter pending transactions by review status or possible duplicates."))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Toggle(featureText("批次確認時略過疑似重複", "Hold duplicates for review"), isOn: $holdDuplicates)
                    .accessibilityIdentifier("features.holdDuplicates")
                Text(featureText("相同帳本、商戶、幣別、方向同金額嘅相近交易會留低逐筆核對，唔會自動合併或刪除。", "Keep similar transactions pending for individual review. This switch never merges or deletes them."))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            } header: {
                Text(featureText("進階核對", "Advanced review"))
            }.listRowBackground(Theme.card)
            Section {
                Toggle(AppLanguage.text("標籤", "Tags", code: appLanguage), isOn: $featureTagsEnabled)
                Text(AppLanguage.text("關咗會隱藏編輯器嘅標籤欄、帳目嘅標籤篩選同列表標籤、設定嘅標籤入口，搜尋亦唔再靠標籤命中。", "When off, the tag field in the editor, the tag filter and row tags in the ledger, and the Tags entry in Settings are hidden, and search no longer matches by tag."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Toggle(AppLanguage.text("備註", "Notes", code: appLanguage), isOn: $featureNotesEnabled)
                Text(AppLanguage.text("關咗會隱藏帳目嘅備註分頁（每月備註）。", "When off, the Notes tab in the ledger (monthly notes) is hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Toggle(AppLanguage.text("每日備註", "Daily notes", code: appLanguage), isOn: $featureDailyNotesEnabled)
                Text(AppLanguage.text("關咗會隱藏編輯器嘅備註欄同帳目列表嘅備註（嗰筆交易嗰日嘅備註）。", "When off, the note field in the transaction editor and notes in the ledger list are hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section {
                Toggle(AppLanguage.text("日曆", "Calendar", code: appLanguage), isOn: $featureCalendarEnabled)
                Text(AppLanguage.text("關咗會隱藏帳目嘅日曆分頁。", "When off, the Calendar tab in the ledger is hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Toggle(AppLanguage.text("預算", "Budget", code: appLanguage), isOn: $featureBudgetEnabled)
                Text(AppLanguage.text("關咗會隱藏帳目嘅預算分頁、統計嘅分類預算卡、AI 洞察嘅預算卡同 Widget 預算條，超支通知亦唔再彈。", "When off, the Budget tab, the category budget card in Stats, the budget card in AI Insights, the Widget budget bar, and over-budget notifications are hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if featureBudgetEnabled {
                    Toggle(featureText("購物試算", "Purchase preview"), isOn: $purchasePreview)
                        .accessibilityIdentifier("features.purchasePreview")
                    Text(featureText("喺預算頁輸入價錢，睇買完每日仲可以使幾多。唔會入帳或儲存價錢，隱藏金額時會收起。",
                                     "Try a price on the Budget tab to see the daily amount left. Nothing is saved. Unavailable when balances are hidden."))
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Toggle(AppLanguage.text("訂閱", "Subscriptions", code: appLanguage), isOn: $featureSubscriptionsEnabled)
                Text(AppLanguage.text("關咗會隱藏帳目嘅訂閱分頁、每日頁嘅扣款提醒同設定嘅定期交易入口；已設定嘅定期交易照常到期產生待確認；要停產生，先開返呢個掣，再喺訂閱頁逐條停用規則。", "When off, the Subscriptions tab, the charge reminder banner, and the recurring entry in Settings are hidden. Existing recurring rules still generate pending transactions when due — to stop them, turn this switch back on, then disable each rule in Subscriptions."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
    }
}

// MARK: - 標籤管理

struct TagsManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("appLanguage") private var appLanguage = "system"
    // Overnight round39：刪除要包埋垃圾桶入面嘅交易（以前 query
    // 排除咗，刪完標籤還原交易又帶返出嚟）；計數先至只計未刪。
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var tags: [String] = []
    @State private var deleteError = ""
    // Round135：改名狀態（撳標籤行彈 alert 改名）。
    @State private var renamingTag: String? = nil
    @State private var renameText = ""

    /// Round135：清單 = allTags ∪ 交易身上實際標籤（包垃圾桶）。
    /// 以前淨睇 allTags：還原 sidecar／匯入帶嚟、allTags 清單冇
    /// 嘅標籤篩得到、搜得到，但管理頁唔見，改唔到名刪唔走。
    private func refreshTags() {
        var names = TagStore.allTags
        for transaction in transactions {
            for tag in BackupHelper.mergedTags(for: transaction)
            where !names.contains(where: { TagStore.sameTag($0, tag) }) {
                names.append(tag)
            }
        }
        tags = TagStore.cleanedTags(names)
    }

    private func renameTag(_ tag: String, to newName: String) {
        // 同 deleteTag 一把尺：model 欄先改、save 成功先改
        // sidecar，唔好一邊改咗另一邊帶返舊名。
        guard !TagStore.cleanedTag(newName).isEmpty else { return }
        var changed = false
        for transaction in transactions where !transaction.tags.isEmpty {
            let updated = TagStore.renamingTag(
                tag, to: newName, inModelTags: transaction.tags)
            if updated != transaction.tags {
                transaction.tags = updated
                changed = true
            }
        }
        if changed {
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                deleteError = UserFacingError.message(
                    .save, code: appLanguage)
                return
            }
        }
        deleteError = ""
        TagStore.renameTag(
            tag, to: newName,
            fingerprints: transactions.map { $0.fingerprint })
        refreshTags()
    }

    private func tagCount(_ tag: String) -> Int {
        // Overnight round11：按標籤身份計（同篩選一致），
        // 以前 exact 相等，變體寫法嗰啲筆數唔入，顯示筆數
        // 同撳篩選出嚟嘅筆數對唔上。
        var count = 0
        for transaction in transactions where !transaction.isTrashed {
            // 同編輯頁／備份一致計 union（sidecar + model 欄），
            // 匯入標籤以前計數出 0 筆但篩選又篩得到。
            if BackupHelper.mergedTags(for: transaction)
                .contains(where: { TagStore.sameTag($0, tag) }) {
                count += 1
            }
        }
        return count
    }

    private func deleteTag(_ tag: String) {
        // Overnight round39：model tags 欄嗰份一齊剔（包垃圾桶），
        // save 成功先清 sidecar——以前只清 sidecar，備份
        // mergedTags 會將已刪標籤帶返出嚟還原。
        var changed = false
        for transaction in transactions where !transaction.tags.isEmpty {
            let stripped = TagStore.removingTag(
                tag, fromModelTags: transaction.tags)
            if stripped != transaction.tags {
                transaction.tags = stripped
                changed = true
            }
        }
        if changed {
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                deleteError = UserFacingError.message(
                    .save, code: appLanguage)
                return
            }
        }
        deleteError = ""
        TagStore.deleteTag(
            tag, fingerprints: transactions.map { $0.fingerprint })
        refreshTags()
    }

    var body: some View {
        settingsList(title: AppLanguage.text("標籤", "Tags", code: appLanguage)) {
            Section {
                // Overnight round35：文案同 TagStore.deleteTag 實際
                // 行為對齊——刪除會由全部交易度剔走嗰個標籤，
                // 以前寫「交易本身唔受影響」會誤導用戶以為淨係
                // 刪建議，滑動刪除又冇確認，刪咗先知冇得復原。
                Text(AppLanguage.text("標籤喺編輯交易嗰陣加入，用嚟篩選同搜尋。撳標籤可以改名（改做已有標籤名即係合併，全部交易一齊更新）。向左滑刪除標籤，會同時由全部交易度剔走呢個標籤（交易金額同其他內容唔受影響），而且冇得復原。", "Tags are added when editing a transaction, for filtering and search. Tap a tag to rename it (renaming to an existing tag merges them, updating every transaction). Swiping to delete a tag also removes it from every transaction (amounts and other details are unaffected), and it cannot be undone."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("全部標籤", "All Tags", code: appLanguage)) {
                if tags.isEmpty {
                    Text(AppLanguage.text("未有標籤。喺編輯交易嗰陣打字新增標籤。", "No tags yet. Add tags by typing in the transaction editor."))
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(tags, id: \.self) { tag in
                    Button {
                        renamingTag = tag
                        renameText = tag
                    } label: {
                        HStack {
                            // Round144：長標籤名優先，筆數唔好擠走個名
                            // （web 同行曾擠到 1px）；筆數縮放唔截斷。
                            Text("#" + DisplayNames.localized(tag))
                                .foregroundStyle(Theme.text)
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            Text(AppLanguage.text("\(tagCount(tag)) 筆", "\(tagCount(tag)) transactions", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Image(systemName: "pencil")
                                .accessibilityHidden(true)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppLanguage.text(
                        "改名標籤 \(tag)，\(tagCount(tag)) 筆",
                        "Rename tag \(tag), \(tagCount(tag)) transactions",
                        code: appLanguage))
                }
                .onDelete { offsets in
                    // Overnight round11：先拎晒要刪嘅名先刪——
                    // deleteTag 會更新 tags，多選刪除嗰陣逐個
                    // 用舊 index 拎新 array 會刪錯標籤甚至越界。
                    let names = offsets.map { tags[$0] }
                    for name in names {
                        deleteTag(name)
                    }
                }
            }
            .listRowBackground(Theme.card)
            if !deleteError.isEmpty {
                Section {
                    Text(deleteError)
                        .font(.caption)
                        .foregroundStyle(Theme.expense)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Theme.card)
            }
        }
        .onAppear {
            refreshTags()
        }
        .alert(AppLanguage.text("標籤改名", "Rename Tag",
                                code: appLanguage),
               isPresented: Binding(
                   get: { renamingTag != nil },
                   set: { if !$0 { renamingTag = nil } })) {
            TextField(AppLanguage.text("新標籤名", "New tag name",
                                       code: appLanguage),
                      text: $renameText)
            Button(AppLanguage.text("取消", "Cancel",
                                    code: appLanguage),
                   role: .cancel) {
                renamingTag = nil
            }
            Button(AppLanguage.text("儲存", "Save",
                                    code: appLanguage)) {
                if let tag = renamingTag {
                    renameTag(tag, to: renameText)
                }
                renamingTag = nil
            }
        } message: {
            Text(AppLanguage.text(
                "改做已有標籤名即係合併，全部交易（包垃圾桶）一齊更新。",
                "Renaming to an existing tag merges them, updating every transaction (including trash).",
                code: appLanguage))
        }
    }
}
