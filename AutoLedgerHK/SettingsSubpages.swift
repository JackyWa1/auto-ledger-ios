import SwiftUI
import SwiftData

// MARK: - v4.1.7 設定頁分組（跟 Ching v2.4.1 結構）
// 新分組頁全部放喺呢個檔案：付款擷取、一般、AI 及私隱、功能開關、標籤管理。
// 只係將現有功能重新分組，唔改月份計算、分類邏輯或者其他功能邏輯。

/// 設定分組頁共用外殼（深綠背景＋ insetGrouped List）。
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
    @AppStorage("captureNotificationsEnabled") private var captureNotificationsEnabled = true
    @State private var showingShortcutSetup = false

    var body: some View {
        settingsList(title: AppLanguage.text("付款擷取", "Payment Capture", code: appLanguage)) {
            Section {
                Toggle(AppLanguage.text("擷取時通知", "Notify on capture", code: appLanguage), isOn: $captureNotificationsEnabled)
                Text(AppLanguage.text("交易入待確認嗰陣彈「已記帳待確認」通知；轉賬會提示「轉賬，請確認」。", "Shows a \"Recorded — pending confirmation\" notification when a transaction enters the pending queue; transfers show \"Transfer — please confirm\"."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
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

    var body: some View {
        settingsList(title: AppLanguage.text("一般", "General", code: appLanguage)) {
            Section(AppLanguage.text("語言與日期", "Language & Date", code: appLanguage)) {
                Picker(AppLanguage.text("語言", "Language", code: appLanguage), selection: $appLanguage) {
                    Text(AppLanguage.text("跟隨系統", "Follow system", code: appLanguage)).tag("system")
                    Text("繁體中文").tag("zh-Hant")
                    Text("English").tag("en")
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
                Text(AppLanguage.text("記帳 App 用深綠主題；外觀主要影響系統介面（選單、鍵盤、彈窗）嘅深淺。", "The ledger app uses its dark-green theme; appearance mainly affects system UI (menus, keyboard, alerts)."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("通知與顯示", "Notifications & Display", code: appLanguage)) {
                Toggle(AppLanguage.text("啟用通知", "Enable notifications", code: appLanguage), isOn: $notificationsEnabled)
                    .onChange(of: notificationsEnabled) { _, newValue in
                        if newValue {
                            NotificationHelper.requestAuthorization()
                        }
                    }
                Text(AppLanguage.text("總開關：關咗就唔彈任何本機通知（擷取、預算、異常、還款提醒）。", "Master switch: when off, no local notifications are shown (capture, budget, anomaly, repayment reminders)."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Toggle(AppLanguage.text("隱藏結餘", "Hide balances", code: appLanguage), isOn: $hideBalances)
                Text(AppLanguage.text("開咗之後，戶口頁結餘、帳目總計同統計金額會顯示「****」。", "When on, account balances, ledger totals and stats amounts show as \"****\"."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
    }
}

// MARK: - AI 及私隱

struct AIPrivacyView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("aiAutoClassifyEnabled") private var aiAutoClassifyEnabled = true
    @State private var showingPinChange = false
    @State private var showingPinSetup = false
    @State private var pinResetMessage = ""

    var body: some View {
        settingsList(title: AppLanguage.text("AI 及私隱", "AI & Privacy", code: appLanguage)) {
            Section(AppLanguage.text("AI 自動商家分類", "AI Auto Merchant Classification", code: appLanguage)) {
                Toggle(AppLanguage.text("AI 自動商家分類", "AI auto merchant classification", code: appLanguage), isOn: $aiAutoClassifyEnabled)
                Text(AppLanguage.text("開咗之後，規則認唔出分類嘅新商戶會由 AI 建議分類（只會傳商戶名去 Google），建議喺待確認隊列等你確認先入帳。", "When on, new merchants the rules cannot classify will get an AI-suggested category (only the merchant name is sent to Google). The suggestion waits in the pending queue for you to confirm."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Text(AppLanguage.text("AI 對話經加密轉發問 Gemini 雲端（問題會傳去 Google），轉發失敗用返本機 AI。", "AI chat answers via Gemini in the cloud through an encrypted relay (questions are sent to Google); if the relay fails it falls back to on-device AI."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("AI 密碼", "AI PIN", code: appLanguage)) {
                if AIPinStore.hasOverride {
                    Text(AppLanguage.text("已設定自訂密碼。每次入 AI 頁都要輸入密碼。", "A custom PIN is set. You will need to enter it every time you open the AI page."))
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                } else {
                    Text(AppLanguage.text("AI 已用預設密碼保護，只有知道密碼嘅人先開到。每次入 AI 頁都要輸入密碼。", "AI is protected by a preset PIN. Only people who know the PIN can open it. You will need to enter it every time you open the AI page."))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Button(AppLanguage.text("更改 AI 密碼", "Change AI PIN", code: appLanguage)) {
                    showingPinChange = true
                }
                Button(AppLanguage.text("唔記得密碼", "Forgot PIN", code: appLanguage)) {
                    AIPinStore.resetWithBiometrics { success in
                        if success {
                            pinResetMessage = AppLanguage.text("舊密碼已清除，請設定新密碼。", "Old PIN cleared. Please set a new one.", code: appLanguage)
                            showingPinSetup = true
                        } else {
                            pinResetMessage = AppLanguage.text("驗證失敗，請再試。", "Verification failed. Please try again.", code: appLanguage)
                        }
                    }
                }
                if !pinResetMessage.isEmpty {
                    Text(pinResetMessage)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
        }
        .sheet(isPresented: $showingPinChange) {
            AIPinChangeSheet(onDone: { showingPinChange = false })
        }
        .sheet(isPresented: $showingPinSetup) {
            AIPinSetupSheet(onDone: { showingPinSetup = false })
        }
    }
}

// MARK: - 功能開關

struct FeatureSwitchesView: View {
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
                Text(AppLanguage.text("關閉後只會隱藏入口，資料和計算不會改變，隨時可以再開啟。", "Turning a feature off only hides its entry point. Your data and calculations stay the same, and you can turn it back on anytime.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section {
                Toggle(AppLanguage.text("標籤", "Tags", code: appLanguage), isOn: $featureTagsEnabled)
                Text(AppLanguage.text("關咗會隱藏編輯器嘅標籤欄同帳目嘅標籤篩選。", "When off, the tag field in the editor and the tag filter in the ledger are hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Toggle(AppLanguage.text("備註", "Notes", code: appLanguage), isOn: $featureNotesEnabled)
                Text(AppLanguage.text("關咗會隱藏帳目嘅備註分頁（每月備註）。", "When off, the Notes tab in the ledger (monthly notes) is hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Toggle(AppLanguage.text("每日備註", "Daily notes", code: appLanguage), isOn: $featureDailyNotesEnabled)
                Text(AppLanguage.text("關咗會隱藏編輯器嘅備註欄（嗰筆交易嗰日嘅備註）。", "When off, the note field in the transaction editor (the note for that transaction's day) is hidden."))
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
                Text(AppLanguage.text("關咗會隱藏帳目嘅預算分頁。", "When off, the Budget tab in the ledger is hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Toggle(AppLanguage.text("訂閱", "Subscriptions", code: appLanguage), isOn: $featureSubscriptionsEnabled)
                Text(AppLanguage.text("關咗會隱藏帳目嘅訂閱分頁。", "When off, the Subscriptions tab in the ledger is hidden."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
    }
}

// MARK: - 標籤管理

struct TagsManagementView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var tags: [String] = []

    private func tagCount(_ tag: String) -> Int {
        var count = 0
        for transaction in transactions where TagStore.tags(for: transaction).contains(tag) {
            count += 1
        }
        return count
    }

    private func deleteTag(_ tag: String) {
        for transaction in transactions where TagStore.tags(for: transaction).contains(tag) {
            TagStore.setTags(TagStore.tags(for: transaction).filter { $0 != tag }, for: transaction)
        }
        TagStore.allTags = TagStore.allTags.filter { $0 != tag }
        tags = TagStore.allTags
    }

    var body: some View {
        settingsList(title: AppLanguage.text("標籤", "Tags", code: appLanguage)) {
            Section {
                Text(AppLanguage.text("標籤喺編輯交易嗰陣加入，用嚟篩選同搜尋。刪咗嘅標籤唔會再出現喺建議入面，交易本身唔受影響。", "Tags are added when editing a transaction, for filtering and search. A deleted tag won't appear in suggestions anymore; the transactions themselves are unaffected."))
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
                    HStack {
                        Text("#" + tag)
                            .foregroundStyle(.white)
                        Spacer()
                        Text(AppLanguage.text("\(tagCount(tag)) 筆", "\(tagCount(tag)) transactions", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        deleteTag(tags[index])
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            tags = TagStore.allTags
        }
    }
}
