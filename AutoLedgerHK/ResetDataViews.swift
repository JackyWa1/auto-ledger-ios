import SwiftUI
import SwiftData
import UserNotifications
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 重置／清空全部本機資料。
/// 清除：所有交易（已確認、待確認、垃圾桶、收據）、自訂戶口／分類／標籤／帳本、
/// 訂閱／定期交易／信用卡規則、商戶學習、預算／目標、備註、提醒狀態及一般設定。
/// 保留：介面語言（避免重置後睇唔明）、Gemini 解鎖狀態及 PIN 鎖定狀態、
/// 許願區裝置 ID／已讚好紀錄（公開許願本身存喺伺服器，唔會刪除）。
enum DataResetter {
    static let preservedKeys: Set<String> = [
        "appLanguage",
        "aiPinFailedAttempts",
        "aiPinLockedUntil",
        "wishlistDeviceID",
        "wishlistLikedIDs"
    ]

    static let resetKeys: [String] = [
        WalletBankPairing.settingKey, WalletBankPairing.cacheKey, LedgerWidgetPrivacy.localScopeKey,
        "smartCheckV1", "smartCheckOpenAt", "warrantyOpenAt", MeowneysDailyDigest.reminderKey,
        "learnedMerchantMap", "allTags", "transactionTags", "cardAccountMap",
        "hideBalances", "displayCurrency", "overBudgetAlertsEnabled", "dateFormat",
        "showTransactionTime", "appearance", "notificationsEnabled",
        LedgerOptions.purchasePreview, LedgerOptions.reviewHints,
        LedgerOptions.pendingFilters, LedgerOptions.holdDuplicates, LedgerOptions.starryCats,
        "captureNotificationsEnabled", "featureTagsEnabled", "featureNotesEnabled",
        "featureDailyNotesEnabled", "featureCalendarEnabled", "featureBudgetEnabled",
        "featureSubscriptionsEnabled", "aiAutoClassifyEnabled", "openingBalances",
        // Area A audit：隱藏戶口／重置周期以前冇清——全重置
        // 之後 preset 戶口照舊隱藏、新數據照舊俾舊周期截斷。
        "hiddenAccounts", "accountResetSchedules",
        "customCategories", "customAccounts", "recurringRules", "recurringRuleFrequency",
        // v4.1.204 area C（5341）：全重置連已刪規則 tombstone
        // 一齊清，唔好重置後 merge 備份仲篩走規則。
        "deletedRecurringRuleIDs",
        "cardRules", "savingsGoals", "ledgerNames", "currentLedger", "faceIDEnabled",
        "autoConfirmThresholdHKD", "trustedMerchants", "anomalyThresholdHKD",
        "exchangeRates", "monthlyBudgetHKD", "categoryBudgetsHKD",
        "captureChecklistManualChecks",
        // Round131：通知授權快取以前冇清——重置後舊「已拒絕」狀態
        // 會令新用家引導之後嘅提醒判斷用返舊值。
        "notificationAuthorizationDeniedKnown",
        "notificationAuthorizationUnavailableKnown",
        "cardRepaymentRemindDays", "cardRepaymentRemindDaysList", "cardRepaymentPaidCycles",
        "cardReminderCatchUpNotified", "anomalyNotifiedFingerprints",
        "subscriptionRadarIgnoredKeys", "subscriptionReminderHiddenKeys",
        "subscriptionReminderEnabled", "subscriptionRuleExpiryDates",
        // Round19：重置後當新用家，首次開啟引導頁再顯示。
        OnboardingPolicy.completedKey,
        "wishlistNickname", "widgetTodayExpenseMinor", "widgetPendingCount",
        "widgetDisplayCurrency", "widgetHideBalances",
        "widgetSnapshotDay", "widgetLanguage",
        "widgetMonthExpenseMinor", "widgetBudgetMinor",
        "widgetRecentMerchant", "widgetRecentExpenseMinor",
        "widgetWeekExpenseMinor", "widgetPendingItemsJSON",
        "widgetRecentItemsJSON", "widgetCategoriesJSON",
        "widgetQueuedActionsJSON", "widgetPage", "widgetPendingIndex",
        "widgetOpenAdd", "widgetOpenAddAt", "pendingDeepLinkDestination",
        "pendingDeepLinkAt", "deepLinkOpenPending",
        "deepLinkOpenPendingAt",
        "deepLinkResetStats", "deepLinkResetLedger",
        // Round55 fuzz3：reset 旗時間戳一齊清。
        "deepLinkResetStatsAt", "deepLinkResetLedgerAt",
        // Round6：上次備份紀錄都要清——重置完仲話「上次備份 X 日前」
        // 會令用戶以為新數據有備份，唔再產生新備份。
        BackupExportRecord.lastBackupAtKey,
        BackupExportRecord.lastBackupScopeKey
    ]

    static let resetPrefixes = ["monthlyNote-", "receiptPhoto-", "budgetAlerted-"]

    static func isConfirmationValid(_ text: String) -> Bool {
        // Overnight round47 fuzz2：貼上嘅確認字可能夾不可見
        // 字元（BOM／零寬／雙向控制，複製自網頁／訊息常見），
        // 睇落係 RESET 但以前永遠撳唔到掣；剝走不可見字元
        // 先比較（確認係防手滑，唔係保安閘門，剝走唔弱化）。
        // 超長貼上（成段文字）直接拒，唔好每次打字都對成
        // 段嘢做 folding。清 空／reset please 照舊拒。
        guard text.unicodeScalars.count <= 64 else { return false }
        // Overnight round70 fuzz3：補 soft hyphen／Mongolian
        // vowel separator／變體選擇符（複製自網頁排版
        // 常見），同 round47 同一類貼上寫法。
        // Overnight round87 fuzz4：補 Arabic letter mark／
        // combining grapheme joiner／已棄用格式字元
        // （206A–206F）／interlinear annotation
        // （FFF9–FFFB），同 SettingsValuePolicy 同一把尺。
        let invisible: Set<Unicode.Scalar> = [
            "\u{00AD}", "\u{034F}", "\u{061C}", "\u{180E}",
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}",
            "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}",
            "\u{202D}", "\u{202E}", "\u{2060}", "\u{2066}",
            "\u{2067}", "\u{2068}", "\u{2069}", "\u{206A}",
            "\u{206B}", "\u{206C}", "\u{206D}", "\u{206E}",
            "\u{206F}", "\u{FE0E}", "\u{FE0F}", "\u{FEFF}",
            "\u{FFF9}", "\u{FFFA}", "\u{FFFB}"
        ]
        let cleaned = String(String.UnicodeScalarView(
            text.unicodeScalars.filter { !invisible.contains($0) }))
        // Overnight round12：全形「ＲＥＳＥＴ」／「ｒｅｓｅｔ」
        // （中文輸入法好易打到）以前唔認，用戶打啱都撳唔到掣。
        // width＋case folding 後先比較；「清空」唔受影響。
        let value = cleaned
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.widthInsensitive, .caseInsensitive],
                     locale: nil)
        return value == "清空" || value == "reset"
    }

    static func clearDefaults(_ defaults: UserDefaults = .standard) {
        for key in resetKeys where !preservedKeys.contains(key) {
            defaults.removeObject(forKey: key)
        }
        for key in defaults.dictionaryRepresentation().keys
        where resetPrefixes.contains(where: { key.hasPrefix($0) }) {
            defaults.removeObject(forKey: key)
        }
    }

    @MainActor
    static func resetAll(context: ModelContext, defaults: UserDefaults = .standard) throws {
        // Overnight round35：fetch／save 失敗要 rollback——以前
        // 刪除標記留喺 context 入面，重置報失敗之後，下一次
        // 任何 save（例如入一筆新交易）會順手提交晒啲刪除，
        // 用戶以為冇清到、實際遲啲無啦啦清晒。
        do {
            let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
            for transaction in transactions {
                context.delete(transaction)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        // Overnight round27：舊 sandbox store 副本（搬去 App
        // Group 之後留低）同損壞隔離檔入面仲有成份舊帳，
        // 重置要一齊刪，唔好「清空」完仲留一份喺裝置。
        SharedModelContainer.purgeStaleStoreFiles()
        try WarrantyLibrary.shared.erase()
        clearDefaults(defaults)
        if let groupDefaults = UserDefaults(suiteName: SharedModelContainer.appGroupID) {
            groupDefaults.removeObject(forKey: LedgerWidgetPrivacy.revisionKey)
            groupDefaults.removeObject(forKey: LedgerWidgetPrivacy.readyKey)
            DailyCatsPage.reset(groupDefaults)
            groupDefaults.removeObject(forKey: MeowneysDailyDigest.storageKey)
            groupDefaults.removeObject(forKey: MeowneysDailyDigest.restrictedKey)
            groupDefaults.set(0, forKey: "widgetTodayExpenseMinor")
            groupDefaults.set(0, forKey: "widgetPendingCount")
            groupDefaults.set("HKD", forKey: "widgetDisplayCurrency")
            groupDefaults.set(false, forKey: "widgetHideBalances")
            // Round18：快照日寫今日（唔係 widget 會當舊快照歸零，
            // 數字本身已經係 0 所以冇分別，但保持一致）；語言跟
            // 保留咗嘅 appLanguage，重置唔好將 widget 變返中文。
            groupDefaults.set(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970,
                              forKey: "widgetSnapshotDay")
            groupDefaults.set(AppLanguage.isEnglish ? "en" : "zh-Hant",
                              forKey: "widgetLanguage")
            groupDefaults.set(0, forKey: "widgetMonthExpenseMinor")
            groupDefaults.set(0, forKey: "widgetBudgetMinor")
            groupDefaults.set("", forKey: "widgetRecentMerchant")
            groupDefaults.set(0, forKey: "widgetRecentExpenseMinor")
            groupDefaults.set(0, forKey: "widgetWeekExpenseMinor")
            groupDefaults.set("[]", forKey: "widgetPendingItemsJSON")
            groupDefaults.set("[]", forKey: "widgetRecentItemsJSON")
            groupDefaults.set("[]", forKey: "widgetCategoriesJSON")
            groupDefaults.removeObject(forKey: "widgetQueuedActionsJSON")
            // Clear any unused appearance settings left by 4.1.212.
            groupDefaults.removeObject(forKey: "ledgerWidgetLook")
            groupDefaults.removeObject(forKey: "ledgerWidgetChoosingLook")
            groupDefaults.set(0, forKey: "widgetPage")
            groupDefaults.set(0, forKey: "widgetPendingIndex")
            groupDefaults.set(false, forKey: "widgetOpenAdd")
            groupDefaults.removeObject(forKey: "widgetOpenAddAt")
        }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        // Round8：已送達通知（入面有商戶／金額）都要清，唔係重置完
        // 通知中心仲睇到舊交易。
        center.removeAllDeliveredNotifications()
        // Round8：widget 即刻刷新、Watch 推零快照，唔好留舊今日支出。
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        PhoneWatchSession.shared.pushSnapshot(
            todayExpenseMinor: 0, pendingCount: 0,
            weekExpenseMinor: 0, monthExpenseMinor: 0, budgetMinor: 0)
        // Round8：AI 對話歷史同暫存匯出檔（備份 JSON／CSV，入面係全部
        // 交易）一齊清，唔好重置完仲喺機入面留一份。
        AIChatStore.shared.reset()
        // Overnight round12：session 記憶一齊清——AI 分類建議
        // 快取（商戶名）、FeatureStore／TagStore 解碼快取、
        // URL 快取（許願列表等網絡回覆）唔好重置完仲留喺機。
        AICategorySuggester.resetSessionState()
        FeatureStore.clearLoadCache()
        TagStore.clearMapCache()
        URLCache.shared.removeAllCachedResponses()
        for name in ["auto-ledger-backup.json", "auto-ledger-transactions.csv"] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: url)
        }
    }
}

struct ResetDataView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var confirmationText = ""
    @State private var acknowledgedBackup = false
    @State private var showingFinalConfirmation = false
    @State private var didReset = false
    @State private var errorText: String? = nil

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var canReset: Bool {
        acknowledgedBackup && DataResetter.isConfirmationValid(confirmationText)
    }

    var body: some View {
        List {
            Section {
                Label(t("建議先備份", "Back up first"), systemImage: "externaldrive.fill.badge.exclamationmark")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(t("重置會永久刪除呢部機嘅 Meowneys 資料，冇得復原。請先去「備份與還原」匯出備份，確認備份檔開得到先繼續。",
                       "Reset permanently deletes Meowneys data on this device and cannot be undone. Export a backup from Backup & restore first and make sure the file opens."))
                    .fixedSize(horizontal: false, vertical: true)
                NavigationLink {
                    BackupView()
                } label: {
                    Label(t("去備份與還原", "Go to Backup & restore"), systemImage: "externaldrive.fill")
                }
            }
            .listRowBackground(Theme.card)

            Section(t("會清除", "Will be cleared")) {
                Text(t("保養紀錄同另存嘅收據相片都會刪除。帳本備份唔包括呢啲資料，請另外保留正本。",
                       "Warranties and their receipt copies will be deleted. Keep originals separately as ledger backups exclude these records."))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Text(t("• 所有交易：已確認、待確認、垃圾桶、收據相片\n• 自訂戶口、分類、標籤、帳本及期初結餘\n• 訂閱、定期交易、信用卡／還款提醒規則\n• 商戶學習規則、卡尾號對應、信任商戶\n• 預算、儲蓄目標、備註及捷徑核對狀態\n• 一般設定會還原預設值",
                       "• All transactions: confirmed, pending, trash and receipt photos\n• Custom accounts, categories, tags, ledgers and opening balances\n• Subscriptions, recurring transactions and card/repayment rules\n• Merchant learning, card mappings and trusted merchants\n• Budgets, savings goals, notes and Shortcut checklist state\n• General settings return to defaults"))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(Theme.card)

            Section(t("會保留", "Will be kept")) {
                Text(t("介面語言、Gemini 解鎖狀態、許願區裝置 ID 同已讚好紀錄會保留；已公開送出嘅許願唔會刪除。",
                       "Interface language, Gemini unlock status, wishlist device ID and likes are kept. Wishes already submitted publicly are not deleted."))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(Theme.card)

            Section(t("雙重確認", "Double confirmation")) {
                Toggle(t("我已備份，或者確認唔需要備份", "I have backed up, or I confirm I do not need a backup"),
                       isOn: $acknowledgedBackup)
                    .accessibilityIdentifier("resetBackupAcknowledgement")
                Text(t("輸入「清空」或 RESET 先可以繼續。",
                       "Type RESET or 清空 to continue."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                TextField("RESET", text: $confirmationText)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("resetConfirmationField")
                    .accessibilityLabel(t("確認輸入欄", "Confirmation field"))
                    .accessibilityHint(t("輸入「清空」或 RESET 先可以繼續", "Type RESET or 清空 to continue"))
                Button(role: .destructive) {
                    showingFinalConfirmation = true
                } label: {
                    Label(t("重置並清空全部資料", "Reset and clear all data"), systemImage: "trash.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(!canReset)
                .accessibilityIdentifier("resetAllDataButton")
            }
            .listRowBackground(Theme.card)

            if didReset {
                Section {
                    Label(t("已重置，資料已清空，設定已還原預設。",
                            "Reset complete. Data cleared and settings restored to defaults."),
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("resetCompleteMessage")
                }
                .listRowBackground(Theme.card)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(t("重置／清空資料", "Reset / clear data"))
        .confirmationDialog(
            t("最後確認：真係永久清空全部資料？", "Final confirmation: permanently clear all data?"),
            isPresented: $showingFinalConfirmation,
            titleVisibility: .visible
        ) {
            Button(t("永久清空", "Permanently clear"), role: .destructive) {
                performReset()
            }
            Button(t("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(t("呢個動作冇得復原。", "This cannot be undone."))
        }
        .alert(t("重置失敗", "Reset failed"), isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button(t("好", "OK"), role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    @MainActor
    private func performReset() {
        // Overnight round35：第二次重置失敗唔好仲顯示上次
        // 「已重置」成功訊息，同錯誤 alert 自相矛盾。
        didReset = false
        do {
            try DataResetter.resetAll(context: modelContext)
            confirmationText = ""
            acknowledgedBackup = false
            didReset = true
        } catch {
            // Round21：唔出系統原文；講明可能只清咗一部份＋下一步。
            errorText = UserFacingError.message(.reset, code: appLanguage)
        }
    }
}
