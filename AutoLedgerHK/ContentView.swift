import SwiftUI
import SwiftData
import LocalAuthentication

/// v4.1.196 啟動防彈：上次啟動未完成（開 app 即彈／
/// 啟動途中俾系統殺）就入安全模式——唔行啟動背景工作
/// （訂閱產生、卡提醒、Widget 快照、垃圾桶清理、Watch、
/// 通知授權），先俾用戶入到 app 匯出備份，再由用戶
/// 撳掣返正常模式。正常啟動完成（畫面出咗 3 秒）就清
/// 標記，唔會誤觸。數據唔會俾人刪。
enum StartupStage: String, CaseIterable, Identifiable {
    case ledgerUI, widgetQueue, trashCleanup, recurring
    case cardReminders, widgetSnapshot, watch, notifications
    var id: String { rawValue }
    func label(code: String) -> String {
        switch self {
        case .ledgerUI: return AppLanguage.text("只開帳目頁", "Ledger UI only", code: code)
        case .widgetQueue: return AppLanguage.text("Widget 排隊動作", "Widget queued actions", code: code)
        case .trashCleanup: return AppLanguage.text("垃圾桶清理", "Trash cleanup", code: code)
        case .recurring: return AppLanguage.text("定期交易產生", "Recurring generation", code: code)
        case .cardReminders: return AppLanguage.text("信用卡提醒", "Card reminders", code: code)
        case .widgetSnapshot: return AppLanguage.text("Widget 快照", "Widget snapshot", code: code)
        case .watch: return AppLanguage.text("Watch 連接", "Watch connection", code: code)
        case .notifications: return AppLanguage.text("通知授權", "Notification authorization", code: code)
        }
    }
}

enum StartupGuard {
    static let markerKey = "startupLaunchInProgress"
    static let safeModeKey = "startupSafeMode"
    static let diagnosticKey = "startupDiagnosticLedgerOnly"
    static let lastStartedKey = "startupLastStartedStage"
    static let lastCompletedKey = "startupLastCompletedStage"
    static let completedStagesKey = "startupCompletedStages"

    @discardableResult
    static func beginLaunch(
        defaults: UserDefaults = .standard
    ) -> Bool {
        let previousIncomplete = defaults.bool(forKey: markerKey)
        if !previousIncomplete {
            defaults.removeObject(forKey: lastStartedKey)
            defaults.removeObject(forKey: lastCompletedKey)
            defaults.removeObject(forKey: completedStagesKey)
        }
        defaults.set(true, forKey: markerKey)
        defaults.set(previousIncomplete, forKey: safeModeKey)
        defaults.set(false, forKey: diagnosticKey)
        defaults.synchronize()
        return previousIncomplete
    }

    static var isSafeMode: Bool {
        UserDefaults.standard.bool(forKey: safeModeKey)
    }
    static var isDiagnosticLedgerOnly: Bool {
        UserDefaults.standard.bool(forKey: diagnosticKey)
    }
    static var backgroundJobsSuppressed: Bool {
        isSafeMode || isDiagnosticLedgerOnly
    }
    static func setDiagnosticLedgerOnly(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: diagnosticKey)
        UserDefaults.standard.synchronize()
    }
    static var lastStartedStage: StartupStage? {
        UserDefaults.standard.string(forKey: lastStartedKey)
            .flatMap(StartupStage.init(rawValue:))
    }
    static var lastCompletedStage: StartupStage? {
        UserDefaults.standard.string(forKey: lastCompletedKey)
            .flatMap(StartupStage.init(rawValue:))
    }
    static var completedStages: [StartupStage] {
        (UserDefaults.standard.stringArray(forKey: completedStagesKey) ?? [])
            .compactMap(StartupStage.init(rawValue:))
    }
    static func recordStarted(_ stage: StartupStage) {
        UserDefaults.standard.set(stage.rawValue, forKey: lastStartedKey)
        UserDefaults.standard.synchronize()
    }
    static func recordCompleted(_ stage: StartupStage) {
        let defaults = UserDefaults.standard
        defaults.set(stage.rawValue, forKey: lastCompletedKey)
        var done = defaults.stringArray(forKey: completedStagesKey) ?? []
        if !done.contains(stage.rawValue) { done.append(stage.rawValue) }
        defaults.set(done, forKey: completedStagesKey)
        defaults.synchronize()
    }
    static func run(_ stage: StartupStage, _ work: () -> Void) {
        recordStarted(stage)
        work()
        recordCompleted(stage)
    }

    static func markLaunchCompleted(
        defaults: UserDefaults = .standard
    ) {
        defaults.set(false, forKey: markerKey)
        defaults.set(false, forKey: safeModeKey)
        defaults.set(false, forKey: diagnosticKey)
        defaults.synchronize()
    }
}

/// Round8：app 鎖純邏輯（方便 unit test）。
/// 以前解鎖一次之後成個 process 都唔再鎖，app 退到背景再返嚟
/// 唔使驗證，同設定頁「每次開 app 都要驗證」講法唔符。
enum AppLockPolicy {
    static func initialUnlocked(faceIDEnabled: Bool) -> Bool {
        !faceIDEnabled
    }

    /// 退到背景就重鎖；inactive（驗證彈窗／控制中心）唔鎖，
    /// 唔係驗證緊嗰陣自己鎖返自己、無限彈窗。
    static func shouldRelock(faceIDEnabled: Bool, isBackground: Bool) -> Bool {
        faceIDEnabled && isBackground
    }

    /// inactive 嗰陣遮住畫面，app switcher 快照唔好影到帳目。
    static func shouldCover(faceIDEnabled: Bool, isInactive: Bool) -> Bool {
        faceIDEnabled && isInactive
    }

    /// 驗證唔到（例如部機冇設定密碼）要 fail-closed 保持鎖定，
    /// 唔可以好似以前咁直接放行。
    static func unlockedAfterUnavailablePolicy() -> Bool {
        false
    }

    /// Overnight round70 fuzz3：開鎖之前要確認部機真係
    /// 驗證得到（有設定密碼）——以前無條件寫入開關，
    /// 冇密碼嘅機開咗之後下次開 app fail-closed 永遠
    /// 入唔到，要去 iOS 設定設密碼先救得返。驗證唔到
    /// 就唔俾開，開關彈返去關。
    static func canEnableLock(canEvaluatePolicy: Bool) -> Bool {
        canEvaluatePolicy
    }

    /// Overnight round70 fuzz3：關鎖係敏感設定變更，
    /// 要再驗證一次先俾關——以前撳一下就關，部機解鎖
    /// 狀態俾人攞住嗰陣可以靜靜雞拆走個鎖。驗證失敗
    /// ／取消就保持開住。
    static func shouldDisableLock(authenticated: Bool) -> Bool {
        authenticated
    }

    /// Overnight round3：部機生物辨識種類。以前鎖定畫面／設定
    /// 寫死 Face ID，Touch ID 機（例如 iPhone Duo）文案同圖示
    /// 同部機唔符。驗證本身用 .deviceOwnerAuthentication 一直
    /// 冇問題，呢度只係俾顯示跟返 biometryType。
    enum BiometryKind: Equatable {
        case faceID
        case touchID
        case none

        var symbolName: String {
            switch self {
            case .faceID: return "faceid"
            case .touchID: return "touchid"
            case .none: return "lock.fill"
            }
        }

        var zhName: String {
            switch self {
            case .faceID: return "Face ID"
            case .touchID: return "Touch ID"
            case .none: return "生物辨識"
            }
        }

        var enName: String {
            switch self {
            case .faceID: return "Face ID"
            case .touchID: return "Touch ID"
            case .none: return "Biometrics"
            }
        }
    }

    static func biometryKind(_ type: LABiometryType) -> BiometryKind {
        switch type {
        case .faceID: return .faceID
        case .touchID: return .touchID
        default: return .none
        }
    }

    /// 探測部機生物辨識種類（canEvaluatePolicy 之後 biometryType
    /// 先有效）。只探測、唔彈驗證框；冇生物辨識就回 .none，
    /// 顯示用中性「生物辨識／密碼」。
    static func currentBiometryKind() -> BiometryKind {
        let context = LAContext()
        var error: NSError? = nil
        _ = context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, error: &error)
        return biometryKind(context.biometryType)
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    // Round19：onboarding 閘門要知有冇任何交易（包括垃圾桶——
    // 用過 app 嘅人唔應該再見引導頁）。
    @Query private var allTransactions: [LedgerTransaction]
    // Round13：鎖定畫面 icon 跟 Dynamic Type 放大（以前固定 56pt）。
    @ScaledMetric(relativeTo: .largeTitle) private var lockIconSize: CGFloat = 56
    @State private var unlocked = AppLockPolicy.initialUnlocked(faceIDEnabled: FeatureStore.faceIDEnabled)
    @State private var authFailed = false
    @State private var authUnavailable = false
    @State private var authenticating = false
    @State private var selectedTab = 0
    @ObservedObject private var chatStore = AIChatStore.shared
    // v4.1.7：外觀設定（深色／淺色／跟隨系統）。
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("appLanguage") private var appLanguage = "system"
    // Round19：首次開啟引導頁完成標記。
    @AppStorage(OnboardingPolicy.completedKey) private var hasCompletedOnboarding = false
    // Widget 深連結目的地（AutoLedgerHKApp onOpenURL 白名單驗證後寫入）。
    @AppStorage("pendingDeepLinkDestination") private var pendingDeepLinkDestination = ""
    // Round31：深連結寫入時間，過期唔跳頁（見 DeepLinkPolicy.isFresh）。
    @AppStorage("pendingDeepLinkAt") private var pendingDeepLinkAt: Double = 0
    @State private var showingOnboarding = false
    @State private var didEvaluateOnboarding = false
    // v4.1.196：上次啟動未完成入安全模式。
    @State private var startupSafeMode = StartupGuard.isSafeMode
    @State private var showingSafeBackup = false
    @State private var showingSimpleLedger = false
    @State private var completedStages = StartupGuard.completedStages
    @Environment(\.modelContext) private var modelContext

    /// 外觀設定對應嘅 colorScheme：深色固定深色，淺色固定淺色，跟隨系統就由系統決定。
    private var preferredScheme: ColorScheme? {
        AppearancePolicy.preferredScheme(appearance: appearance)
    }

    var body: some View {
        ZStack {
            Group {
                if showingSimpleLedger {
                    simpleLedgerScreen
                } else if startupSafeMode {
                    startupSafeModeScreen
                } else if unlocked {
                    mainTabs
                } else {
                    lockScreen
                }
            }
            // Round8：inactive（app switcher／驗證彈窗）嗰陣遮住，
            // 快照唔會影到帳目金額。
            if AppLockPolicy.shouldCover(faceIDEnabled: FeatureStore.faceIDEnabled,
                                         isInactive: scenePhase == .inactive) {
                Theme.background.ignoresSafeArea()
            }
        }
        .keyboardDismissable()
        // Round17：主題本身係深啡底，內容永遠用深色 scheme。
        // 以前淺色／跟隨系統（系統淺色）會令所有用系統預設前景色
        // 嘅標籤（設定頁 Picker／Toggle／Label、表單欄位、section
        // header 等）變黑字 on 深啡卡，得 1.19:1，近乎睇唔到；
        // nav bar 標題同 tab bar 揀中色（accent on 淺底 2.69:1）
        // 一樣跌。內容固定深色之後，外觀設定照設定頁講法只影響
        // 系統介面（鍵盤、彈窗、選單跟 preferredColorScheme）。
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar, .tabBar)
        .preferredColorScheme(preferredScheme)
        .uiTestAXLarge()
        .sheet(isPresented: $showingOnboarding, onDismiss: {
            // Round19：引導頁關閉（完成／跳過／下拉）先標記完成，
            // 跟住先請求通知授權——唔好一開 app 未講用途就彈。
            hasCompletedOnboarding = true
            if FeatureStore.notificationsEnabled {
                NotificationHelper.requestAuthorization()
            }
            // Round31：引導頁開住嗰陣到嘅深連結等閂咗先消費，
            // 唔好同引導 sheet 撞、待確認 sheet 俾系統掉棄。
            consumePendingDeepLink()
        }) {
            OnboardingView()
        }
        .onAppear {
            if startupSafeMode {
                return
            }
            if !unlocked {
                authenticate()
            } else {
                evaluateOnboarding()
                consumePendingDeepLink()
            }
        }
        .task {
            // v4.1.196：畫面穩定出咗 3 秒先算啟動完成；
            // 期間 crash，下次開 app 入安全模式。
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if StartupGuard.isDiagnosticLedgerOnly {
                StartupGuard.recordCompleted(.ledgerUI)
            } else if !startupSafeMode {
                StartupGuard.markLaunchCompleted()
            }
        }
        .onChange(of: unlocked) { _, isUnlocked in
            // 鎖定畫面之上唔彈引導頁；解鎖之後先評估。
            if isUnlocked {
                evaluateOnboarding()
                consumePendingDeepLink()
            }
        }
        .onChange(of: pendingDeepLinkDestination) { _, _ in
            consumePendingDeepLink()
        }
        .onChange(of: hasCompletedOnboarding) { _, completed in
            // Overnight round12：重置資料清走完成標記之後，
            // 同一個 session 即刻當新用家再出引導頁（以前要
            // 等下次開 app）。標記完成（true）唔做嘢。
            if !completed
                && OnboardingPolicy.shouldShowAfterCompletionCleared(isUnlocked: unlocked) {
                didEvaluateOnboarding = true
                // Overnight round35：重置嘅確認對話框收起緊嗰陣
                // 同一刻彈 sheet，SwiftUI 可能掉棄個 sheet，引導
                // 頁要等下次開 app 先出（round12 已知未驗證）。
                // 延遲少少等對話框收完先彈；期間標記俾人改返
                // 完成（唔應該發生）就唔彈。
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    if !hasCompletedOnboarding && unlocked {
                        showingOnboarding = true
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if AppLockPolicy.shouldRelock(faceIDEnabled: FeatureStore.faceIDEnabled,
                                          isBackground: phase == .background) {
                unlocked = false
                authFailed = false
            } else if phase == .active && !unlocked {
                authenticate()
            }
        }
    }

    /// v4.1.197 安全模式：匯出備份＋分段啟動診斷。
    private var startupSafeModeScreen: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "shield.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(AppLanguage.text("安全模式", "Safe mode", code: appLanguage))
                        .font(.headline).foregroundStyle(Theme.text)
                    Text(AppLanguage.text(
                        "上次開啟未完成，帳目冇俾人刪。先匯出備份，再逐個試下面階段；邊個撳完彈，下次開返呢版會顯示嗰個階段。",
                        "The last launch did not finish. Your ledger was not deleted. Export a backup first, then try each stage below; if one crashes, this screen will name it next launch.",
                        code: appLanguage))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)
                    if let started = StartupGuard.lastStartedStage {
                        Text(AppLanguage.text(
                            "上次開始但未完成：\(started.label(code: appLanguage))",
                            "Last started, not completed: \(started.label(code: appLanguage))",
                            code: appLanguage))
                            .font(.subheadline.bold()).foregroundStyle(Theme.expense)
                            .multilineTextAlignment(.center)
                    }
                    if let done = StartupGuard.lastCompletedStage {
                        Text(AppLanguage.text(
                            "上次完成：\(done.label(code: appLanguage))",
                            "Last completed: \(done.label(code: appLanguage))",
                            code: appLanguage))
                            .font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                    Button(AppLanguage.text("匯出備份", "Export backup", code: appLanguage)) {
                        showingSafeBackup = true
                    }
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.accentFill).clipShape(Capsule())
                    Button(AppLanguage.text("簡化帳目頁（只顯示日期／商戶／金額）", "Simplified ledger (date / merchant / amount only)", code: appLanguage)) {
                        StartupGuard.recordStarted(.ledgerUI)
                        showingSimpleLedger = true
                    }
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.accentFill).clipShape(Capsule())
                    Button(stageButtonTitle(.ledgerUI)) { openLedgerOnly() }
                        .font(.headline).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.card).clipShape(Capsule())
                    ForEach(StartupStage.allCases.filter { $0 != .ledgerUI }) { stage in
                        Button(stageButtonTitle(stage)) { runStartupStage(stage) }
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.card).clipShape(Capsule())
                    }
                    Button(AppLanguage.text("返正常模式（全部啟動工作）", "Return to normal mode (all startup work)", code: appLanguage)) {
                        StartupGuard.markLaunchCompleted()
                        startupSafeMode = false
                        if unlocked {
                            evaluateOnboarding()
                            consumePendingDeepLink()
                        }
                    }
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.accentFill).clipShape(Capsule())
                }
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showingSafeBackup) {
            safeBackupSheet
        }
    }

    private var safeBackupSheet: some View {
            NavigationStack {
                List {
                    BackupExportSection(
                        transactions: allTransactions,
                        currentLedger: FeatureStore.currentLedger,
                        appLanguage: appLanguage)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(Theme.background)
                .navigationTitle(AppLanguage.text("匯出備份", "Export backup", code: appLanguage))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(AppLanguage.text("完成", "Done", code: appLanguage)) {
                            showingSafeBackup = false
                        }
                    }
                }
            }
    }

    /// v4.1.198 簡化帳目頁：繞過正常帳目頁所有複雜組件
    /// （banner、待確認卡、分類圖示、標籤、篩選、圖表），
    /// 只顯示日期／商戶／金額，頭 300 筆，每行用序號做
    /// identity，長文字截斷，壞日期顯示「日期異常」。
    /// 數據唔刪，撳「返安全模式」隨時返去。
    private var simpleLedgerScreen: some View {
        let sorted = allTransactions.sorted {
            let a = $0.createdAt.timeIntervalSinceReferenceDate
            let b = $1.createdAt.timeIntervalSinceReferenceDate
            return (a.isFinite ? a : 0) > (b.isFinite ? b : 0)
        }
        let rows = Array(sorted.prefix(300))
        return ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 10) {
                Text(AppLanguage.text("簡化帳目頁", "Simplified ledger", code: appLanguage))
                    .font(.headline).foregroundStyle(Theme.text)
                Text(AppLanguage.text(
                    "共 \(allTransactions.count) 筆，顯示最新 \(rows.count) 筆。數據冇俾人刪。",
                    "\(allTransactions.count) transactions, showing latest \(rows.count). Nothing was deleted.",
                    code: appLanguage))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button(AppLanguage.text("匯出備份", "Export backup", code: appLanguage)) {
                        showingSafeBackup = true
                    }
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.accentFill).clipShape(Capsule())
                    Button(AppLanguage.text("返安全模式", "Back to safe mode", code: appLanguage)) {
                        showingSimpleLedger = false
                    }
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.card).clipShape(Capsule())
                }
                List {
                    ForEach(Array(rows.enumerated()), id: \.offset) { pair in
                        let transaction = pair.element
                        HStack(spacing: 8) {
                            Text(simpleDateText(transaction.createdAt))
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                            Text(String(transaction.merchant.prefix(40)))
                                .foregroundStyle(Theme.text).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(LedgerTransaction.format(
                                amountMinor: transaction.amountMinor,
                                currencyCode: transaction.currencyCode))
                                .font(.subheadline).foregroundStyle(Theme.text)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showingSafeBackup) {
            safeBackupSheet
        }
        .task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if showingSimpleLedger {
                StartupGuard.recordCompleted(.ledgerUI)
                completedStages = StartupGuard.completedStages
            }
        }
    }

    private func simpleDateText(_ date: Date) -> String {
        let interval = date.timeIntervalSinceReferenceDate
        guard interval.isFinite else {
            return AppLanguage.text("日期異常", "Bad date", code: appLanguage)
        }
        let year = Calendar.current.component(.year, from: date)
        guard (1970...2100).contains(year) else {
            return AppLanguage.text("日期異常", "Bad date", code: appLanguage)
        }
        return LedgerFormat.dateText(date)
    }

    private func stageButtonTitle(_ stage: StartupStage) -> String {
        let done = completedStages.contains(stage)
        return (done ? "✓ " : "") + AppLanguage.text(
            "試：", "Try: ", code: appLanguage) + stage.label(code: appLanguage)
    }

    private func openLedgerOnly() {
        StartupGuard.recordStarted(.ledgerUI)
        StartupGuard.setDiagnosticLedgerOnly(true)
        startupSafeMode = false
        if unlocked {
            evaluateOnboarding()
            consumePendingDeepLink()
        }
    }

    private func runStartupStage(_ stage: StartupStage) {
        StartupGuard.run(stage) {
            switch stage {
            case .ledgerUI:
                break
            case .widgetQueue:
                WidgetSnapshot.applyQueuedWidgetActions()
            case .trashCleanup:
                TrashHelper.purgeExpired(context: modelContext)
            case .recurring:
                RecurringGenerator.generateDue(context: modelContext)
            case .cardReminders:
                NotificationHelper.refreshCardReminders()
            case .widgetSnapshot:
                WidgetSnapshot.update(transactions: allTransactions)
            case .watch:
                PhoneWatchSession.shared.activate()
            case .notifications:
                NotificationHelper.requestAuthorization()
            }
        }
        completedStages = StartupGuard.completedStages
    }

    private var lockScreen: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            // Round13：AX 大字級＋iPad 橫向（高度得 ~744pt）之下，
            // 長錯誤訊息＋大字會超出畫面，改做可捲動，解鎖掣永遠撳得到；
            // 內容矮過畫面嗰陣用 minHeight + Spacer 保持垂直置中。
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 16) {
                        Spacer(minLength: 24)
                        Image(systemName: AppLockPolicy.currentBiometryKind().symbolName)
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.system(size: lockIconSize))
                    .foregroundStyle(Theme.accent)
                Text(AppLanguage.text("Meowneys 已鎖定", "Meowneys is locked", code: appLanguage))
                    .font(.headline)
                     .foregroundStyle(Theme.text)
                if authFailed {
                    Text(AppLanguage.text("驗證唔成功，帳目未解鎖。請再試一次，或者用密碼解鎖。", "Verification didn't succeed — your ledger is still locked. Try again, or unlock with your passcode.", code: appLanguage))
                        .foregroundStyle(Theme.expense)
                }
                if authUnavailable {
                    Text(AppLanguage.text("部機未設定密碼，驗證唔到。請去 iOS 設定設定密碼，再返嚟解鎖。", "No device passcode is set, so verification is unavailable. Set a passcode in iOS Settings, then come back to unlock.", code: appLanguage))
                        .foregroundStyle(Theme.expense)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                Button(AppLanguage.text(
                    "用 \(AppLockPolicy.currentBiometryKind().zhName) / 密碼解鎖",
                    "Unlock with \(AppLockPolicy.currentBiometryKind().enName) / Passcode",
                    code: appLanguage)) {
                    authenticate()
                }
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Theme.accentFill)
                .clipShape(Capsule())
                .frame(minHeight: 44)
                        Spacer(minLength: 24)
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            }
        }
    }

    /// 消費 widget 深連結：切去對應 tab，pending 仲要開待確認
    /// 列表（經 deepLinkOpenPending 旗俾 LedgerView，佢未建立
    /// 嗰陣 onAppear 都接得返）。鎖定緊唔消費，保留目的地等
    /// 解鎖；唔合格目的地直接清走，唔好卡住之後嘅深連結。
    private func consumePendingDeepLink() {
        // Round31：引導頁開住唔消費（保留目的地，onDismiss
        // 再消費）；過期目的地直接清走，唔好隔日無啦啦跳頁。
        guard unlocked, !showingOnboarding,
              !pendingDeepLinkDestination.isEmpty else { return }
        let destination = pendingDeepLinkDestination
        let storedAt = pendingDeepLinkAt
        pendingDeepLinkDestination = ""
        pendingDeepLinkAt = 0
        guard DeepLinkPolicy.isFresh(storedAt: storedAt),
              let tab = DeepLinkPolicy.tabIndex(for: destination)
        else { return }
        selectedTab = tab
        if DeepLinkPolicy.opensPendingList(for: destination) {
            // Round43 fuzz：連時間戳一齊寫。以前呢支旗冇
            // 過期：其他 sheet 開住保留旗，用家喺 sheet 入面
            // 停好耐先閂，待確認列表隔好耐先無啦啦彈出嚟，
            // 同 widgetOpenAdd 嘅 15 分鐘新鮮度唔一致。
            // Round55 fuzz3：時間戳寫先、旗寫後（同上）。
            UserDefaults.standard.set(Date().timeIntervalSince1970,
                                      forKey: "deepLinkOpenPendingAt")
            UserDefaults.standard.set(true, forKey: "deepLinkOpenPending")
        }
        // Round31：summary／categories／recent 要同時重置
        // 對應頁去今個月，唔好淨切 tab 停喺舊月份。
        // Round55 fuzz3：reset 旗以前冇時間戳、冇過期——
        // 目的地消費咗但對應頁未建立／app 俾系統殺咗，
        // 隔日開 app 嗰頁 onAppear 會無啦啦重置月份／
        // 清搜尋。而家同 openPending 一致 15 分鐘過期，
        // 時間戳寫先、旗寫後。
        if DeepLinkPolicy.resetsStats(for: destination) {
            UserDefaults.standard.set(Date().timeIntervalSince1970,
                                      forKey: "deepLinkResetStatsAt")
            UserDefaults.standard.set(true, forKey: "deepLinkResetStats")
        }
        if DeepLinkPolicy.resetsLedger(for: destination) {
            UserDefaults.standard.set(Date().timeIntervalSince1970,
                                      forKey: "deepLinkResetLedgerAt")
            UserDefaults.standard.set(true, forKey: "deepLinkResetLedger")
        }
    }

    /// Round19：首次開啟評估。已有交易（舊用家升級）靜靜標記
    /// 完成、照舊請求通知授權；全新用家彈引導頁，通知授權
    /// 等引導頁關閉先請求（見 sheet onDismiss）。
    private func evaluateOnboarding() {
        guard !didEvaluateOnboarding else { return }
        didEvaluateOnboarding = true
        if OnboardingPolicy.shouldShow(hasCompleted: hasCompletedOnboarding,
                                       transactionCount: allTransactions.count) {
            showingOnboarding = true
        } else if !hasCompletedOnboarding {
            hasCompletedOnboarding = true
            if FeatureStore.notificationsEnabled {
                NotificationHelper.requestAuthorization()
            }
        }
    }

    private func authenticate() {
        // Round8：防重入（onAppear + 撳掣 + scenePhase active 同時觸發
        // 會彈幾個驗證框互相打架）。
        guard !authenticating else { return }
        let context = LAContext()
        var error: NSError? = nil
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            authenticating = true
            authUnavailable = false
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: AppLanguage.text("解鎖 Meowneys", "Unlock Meowneys")) { success, error in
                DispatchQueue.main.async {
                    authenticating = false
                    unlocked = success
                    // Round21：用戶自己取消驗證唔係失敗，唔出紅字。
                    let code = (error as? LAError)?.code.rawValue ?? 0
                    authFailed = !success && !UserFacingError.isAuthCancellation(code: code)
                }
            }
        } else {
            // Fail-closed：驗證唔到保持鎖定，唔再直接放行。
            unlocked = AppLockPolicy.unlockedAfterUnavailablePolicy()
            authUnavailable = true
        }
    }

    private var mainTabs: some View {
        TabView(selection: $selectedTab) {
            // Round140：widget 快照要全表（包垃圾桶）計
            // occurrence 編號池，LedgerView 自己嘅 query
            // 濾走垃圾桶，傳 ContentView 嗰份入去。
            LedgerView(widgetTransactions: allTransactions)
                .tabItem { Label(AppLanguage.text("帳目", "Ledger", code: appLanguage), systemImage: "list.bullet.rectangle.fill") }
                .tag(0)
            StatsView()
                .tabItem { Label(AppLanguage.text("統計", "Stats", code: appLanguage), systemImage: "chart.bar.fill") }
                .tag(1)
            AIInsightsView()
                .tabItem { Label("AI", systemImage: "sparkles") }
                .badge(chatStore.hasUnreadAnswer ? "●" : nil)
                .tag(2)
            AccountsView()
                .tabItem { Label(AppLanguage.text("戶口", "Accounts", code: appLanguage), systemImage: "wallet.pass.fill") }
                .tag(3)
            SettingsView()
                .tabItem { Label(AppLanguage.text("設定", "Settings", code: appLanguage), systemImage: "gearshape.fill") }
                .tag(4)
        }
        .tint(Theme.accent)
    }
}

// MARK: - 帳目

struct LedgerView: View {
    // Round140：widget 快照專用全表（包垃圾桶，見
    // ContentView 傳入）。occurrence 編號池要包已忽略
    // 孖生筆先至同 widget performer／排隊匹配同一把
    // 尺；以前用 LedgerView 濾走垃圾桶嘅 query 計快照，
    // 忽略咗第 0 筆之後第 1 筆編號移位做 0，widget
    // 撳確認會對去垃圾桶嗰筆成個動作丟棄。
    var widgetTransactions: [LedgerTransaction] = []
    private var snapshotTransactions: [LedgerTransaction] {
        widgetTransactions.isEmpty
            ? transactions : widgetTransactions
    }
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var monthOffset = 0
    @State private var didAutoJumpMonth = false
    @State private var subTab = "每日"
    @State private var searchText = ""
    // v4.1.9：搜尋平時收埋，撳放大鏡先彈出。
    @State private var searchExpanded = false
    @FocusState private var searchFocused: Bool
    @State private var showingAdd = false
    @State private var showingImageCapture = false
    @State private var successToast: RecordSuccessToast? = nil
    @State private var showingPending = false
    @AppStorage("deepLinkOpenPending") private var deepLinkOpenPending = false
    // Round43 fuzz：deepLinkOpenPending 嘅寫入時間（過期唔彈）。
    @AppStorage("deepLinkOpenPendingAt") private var deepLinkOpenPendingAt: Double = 0
    // Round31：recent 深連結重置帳目頁去今個月（見 ContentView）。
    @AppStorage("deepLinkResetLedger") private var deepLinkResetLedger = false
    // Round55 fuzz3：reset 旗寫入時間（過期唔重置）。
    @AppStorage("deepLinkResetLedgerAt") private var deepLinkResetLedgerAt: Double = 0
    // Round31：引導未完成唔消費 widget 記帳旗（同引導 sheet 撞）。
    @AppStorage(OnboardingPolicy.completedKey)
    private var hasCompletedOnboarding = false
    // Round31：預算／匯率改咗要觸發 widget 快照簽名重算——
    // 以前呢兩個 key 冇 @AppStorage 喺 LedgerView，改預算
    // （預算分頁／提醒設定）或者匯率刷新之後，簽名唔重算、
    // onChange 唔觸發，widget／Watch 預算條同換算總額停喺
    // 舊數，要等下次開帳目頁先更新。
    @AppStorage("monthlyBudgetHKD") private var monthlyBudgetHKD: Double = 0
    @AppStorage("exchangeRates") private var exchangeRatesData = Data()
    @State private var showingTrashAllConfirm = false
    @State private var showingBatchConfirm = false
    @State private var editingTransaction: LedgerTransaction? = nil
    @State private var filterCategory = "全部"
    @State private var filterAccount = "全部"
    @State private var filterDirection = "全部"
    @State private var filterTag = "全部"
    @State private var jumpToDay: Date? = nil
    @State private var visibleRowLimit = 300
    @State private var currentLedger = FeatureStore.currentLedger
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    // v4.1.7：功能開關——關咗嘅分頁唔顯示（只係隱藏入口，資料同計算唔受影響）。
    @AppStorage("featureCalendarEnabled") private var featureCalendarEnabled = true
    @AppStorage("featureBudgetEnabled") private var featureBudgetEnabled = true
    @AppStorage("featureNotesEnabled") private var featureNotesEnabled = true
    @AppStorage("featureSubscriptionsEnabled") private var featureSubscriptionsEnabled = true
    @AppStorage("featureTagsEnabled") private var featureTagsEnabled = true

    private var subTabs: [String] {
        var tabs = ["每日"]
        if featureCalendarEnabled { tabs.append("日曆") }
        if featureBudgetEnabled { tabs.append("預算") }
        if featureNotesEnabled { tabs.append("備註") }
        if featureSubscriptionsEnabled { tabs.append("訂閱") }
        return tabs
    }

    /// 而家揀緊嘅分頁如果俾功能開關隱藏咗，就顯示每日（唔會空白頁）。
    private var effectiveSubTab: String {
        subTabs.contains(subTab) ? subTab : "每日"
    }

    private func subTabTitle(_ tab: String) -> String {
        switch tab {
        case "日曆":
            return AppLanguage.text("日曆", "Calendar", code: appLanguage)
        case "預算":
            return AppLanguage.text("預算", "Budget", code: appLanguage)
        case "備註":
            return AppLanguage.text("備註", "Notes", code: appLanguage)
        case "訂閱":
            return AppLanguage.text("訂閱", "Subscriptions", code: appLanguage)
        default:
            return AppLanguage.text("每日", "Daily", code: appLanguage)
        }
    }

    private var displayedMonth: Date {
        LedgerFormat.month(byAdding: monthOffset, to: Date())
    }

    /// Round135：月份導航上限 = 目前帳本最新交易月份（最少今
    /// 個月）。未來日期已確認交易以前去唔到嗰個月（見
    /// LedgerMonthNavigation）。
    private var maxMonthOffset: Int {
        LedgerMonthNavigation.maxMonthOffset(
            latestTransactionDate: ledgerTransactions
                .map { $0.createdAt }.max())
    }

    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    private var pendingTransactions: [LedgerTransaction] {
        // Round7：隊列 FIFO（最舊行先），預覽頭 2 筆唔會俾新交易
        // 不斷擠走舊待確認。見 PendingQueue。
        PendingQueue.ordered(ledgerTransactions)
    }

    /// 批次確認對象（唔使核對嗰啲）。待確認 section 嘅掣同
    /// List 層 dialog 共用同一份，唔好兩邊各計一次對唔上。
    private var batchConfirmablePending: [LedgerTransaction] {
        // Round136 效能：pendingTransactions 已經係
        // PendingQueue.ordered 嘅 FIFO 隊列，唔好再經
        // batchConfirmable 將成條隊列 filter＋sort 多次
        // （body 入面呢個 var 俾 count／dialog 重複讀）。
        // 結果同 batchConfirmable(pendingTransactions)
        // 一致：ordered 對已排序隊列係恆等（同日期同
        // 指紋嘅完全同分筆次序唔影響批次確認集合）。
        pendingTransactions.filter { !$0.needsReview }
    }

    /// Round10：Widget／Watch 快照簽名。以前只喺 onAppear／切帳本／
    /// 交易筆數變嗰陣更新——確認待確認、編輯金額、開隱藏結餘、
    /// 轉顯示貨幣筆數都唔變，widget 繼續顯示舊數（甚至未遮罩金額）。
    private var widgetSignature: String {
        // Round18：語言都要入簽名——轉英文模式 widget／Watch
        // 標籤要即刻跟，唔好等下一次數字變。
        // Overnight round14：簽名算法搬去 WidgetSnapshot.signature
        // （可測），待確認／最近／分類全欄位入簽名，編輯待確認
        // 金額／商戶／請核對標記先會觸發快照刷新。
        // Round31：引用預算／匯率 @AppStorage，佢哋一變就
        // 令 LedgerView 失效重算簽名（簽名本身包換算後預算
        // 同總額，數真係變先觸發 update）。
        _ = monthlyBudgetHKD
        _ = exchangeRatesData
        return WidgetSnapshot.signature(
            transactions: snapshotTransactions,
            hideBalances: hideBalances,
            displayCurrency: displayCurrency,
            currentLedger: currentLedger,
            appLanguage: appLanguage)
    }

    private var monthConfirmed: [LedgerTransaction] {
        LedgerStats.confirmed(ledgerTransactions, in: displayedMonth)
    }

    private var monthIncome: Int {
        LedgerStats.total(monthConfirmed, direction: .income)
    }

    private var monthExpense: Int {
        LedgerStats.total(monthConfirmed, direction: .expense)
    }

    private struct DayGroup: Identifiable {
        var day: Date
        var items: [LedgerTransaction]
        var id: Date { day }
        // Round146 fuzz：Double 累計、最後先飽和（同
        // LedgerStats.doubleTotal 一把尺）——飽和 Int 逐筆加
        // 次序依賴，大量封頂額加同額退款排邊度，每日總額
        // 就差成筆 cap，同月總額對唔上。
        var expenseTotal: Int {
            var sum = 0.0
            for item in items where item.direction == .expense {
                sum += Double(FeatureStore.convertedMinor(for: item))
            }
            return FeatureStore.saturatingInt(fromDouble: sum)
        }
        var incomeTotal: Int {
            var sum = 0.0
            for item in items where item.direction == .income {
                sum += Double(FeatureStore.convertedMinor(for: item))
            }
            return FeatureStore.saturatingInt(fromDouble: sum)
        }
    }

    /// Round25：搜尋／篩選係咪生效緊（淨係空格嘅搜尋唔算）。
    private var isFiltering: Bool {
        LedgerFilter.isFiltering(
            searchText: searchText, category: filterCategory,
            account: filterAccount, directionLabel: filterDirection,
            tag: filterTag)
    }

    /// Round25：戶口篩選選項。以前 filterAccount 有狀態、有套用、
    /// 有清除，但篩選選單根本冇戶口 Picker——永遠係「全部」。
    private var filterAccountOptions: [String] {
        // Overnight round42：按戶口身份去重，同篩選配對
        // （matchesAccount）同一把尺——以前用 LedgerSearch
        // .equal，preset「現金」同匯入「Cash」出兩行，
        // 篩邊行結果都一樣。現行篩選寫法保留俾 picker 對位。
        var names = AccountBalanceCalculator.presetAccounts
        names += UserDefaults.standard
            .stringArray(forKey: "customAccounts") ?? []
        for transaction in ledgerTransactions {
            names.append(transaction.accountName)
            // Overnight round11：目的地只計轉賬——支出留低嘅舊
            // 目的地唔好變篩選選項（篩落去一筆都冇，見 LedgerFilter）。
            if transaction.direction == .transfer {
                names.append(transaction.destinationAccount)
            }
        }
        if filterAccount != "全部" {
            names.append(filterAccount)
        }
        return AccountBalanceCalculator.deduplicatedAccountOptions(
            names,
            preservingExact: filterAccount == "全部"
                ? [] : [filterAccount])
    }

    /// ContinuousRound8：篩選後嘅本月已確認交易，列表／日曆／
    /// 摘要總額共用同一集合。以前摘要永遠係全月總額、日曆格
    /// 永遠未篩選，篩咗分類之後三處數字互相對唔上，用戶唔知
    /// 邊個先係篩選結果。預算分頁唔用呢個（預算要同全月實際
    /// 支出比，篩選唔可以令預算睇落未超支）。
    private var filteredMonthConfirmed: [LedgerTransaction] {
        // Round25：篩選／搜尋統一經 LedgerFilter（自訂分類搜得到、
        // 中英名都中、多詞／全形／重音 folding、轉賬目的地戶口）。
        // 金額可搜尋，但隱藏結餘嗰陣唔俾用金額探邊筆係邊個數。
        LedgerFilter.apply(
            monthConfirmed,
            searchText: searchText, category: filterCategory,
            account: filterAccount, directionLabel: filterDirection,
            tag: filterTag,
            // Round136：sidecar snapshot 讀一次，唔好逐筆
            // tags(for:) memcmp 成份 defaults Data。
            tagsFor: { [snapshot = TagStore.snapshotMap] transaction in
                FeatureVisibilityPolicy.searchableTags(
                    tags: TagStore.tags(for: transaction, in: snapshot),
                    tagsEnabled: featureTagsEnabled)
            },
            includeAmount: !hideBalances)
    }

    /// 摘要行顯示嘅收入／支出：每日／日曆分頁篩選緊嗰陣跟
    /// 篩選結果，唔好列表得返幾筆、摘要仲係全月數。
    private var summaryIncome: Int {
        isFiltering && (effectiveSubTab == "每日" || effectiveSubTab == "日曆")
            ? LedgerStats.total(filteredMonthConfirmed, direction: .income)
            : monthIncome
    }

    private var summaryExpense: Int {
        isFiltering && (effectiveSubTab == "每日" || effectiveSubTab == "日曆")
            ? LedgerStats.total(filteredMonthConfirmed, direction: .expense)
            : monthExpense
    }

    /// ContinuousRound8：分類篩選選項包埋交易實際顯示緊、但
    /// 唔喺內置／自訂清單嘅分類（刪咗自訂分類、匯入／還原帶嚟
    /// 嘅分類名）——以前嗰啲交易搜得到但篩唔到。
    private var filterCategoryOptions: [String] {
        // Round136 效能：身份 Set 合併（見 LedgerFilterOptions），
        // 唔好逐筆對 options 逐個 equal folding；顯示分類名
        // 按 (自訂名, categoryRaw) cache。
        var observed = FeatureStore.customCategories.map { $0.name }
        var displayedCache: [String: String] = [:]
        for transaction in ledgerTransactions {
            let cacheKey = transaction.customCategoryName
                + "\u{1}" + transaction.categoryRaw
            let displayed: String
            if let cached = displayedCache[cacheKey] {
                displayed = cached
            } else {
                displayed = LedgerSearch.displayedCategory(
                    customCategoryName: transaction.customCategoryName,
                    categoryRaw: transaction.categoryRaw)
                displayedCache[cacheKey] = displayed
            }
            observed.append(displayed)
        }
        return LedgerFilterOptions.merged(
            base: ExpenseCategory.allCases.map { $0.rawValue },
            observed: observed,
            current: filterCategory == "全部" ? nil : filterCategory)
    }

    /// 標籤篩選選項同理：交易身上有、但 allTags 清單冇嘅標籤
    /// （還原 sidecar／舊數據）都要篩得到。
    private var filterTagOptions: [String] {
        // Round136 效能：sidecar snapshot 讀一次＋身份 Set
        // 合併（見 TagStore.snapshotMap／LedgerFilterOptions）。
        let snapshot = TagStore.snapshotMap
        var observed: [String] = []
        if !snapshot.isEmpty {
            for transaction in ledgerTransactions {
                observed.append(contentsOf: TagStore.tags(
                    for: transaction, in: snapshot))
            }
        }
        return LedgerFilterOptions.merged(
            base: TagStore.allTags,
            observed: observed,
            current: filterTag == "全部" ? nil : filterTag)
    }

    private var dayGroups: [DayGroup] {
        let filtered = filteredMonthConfirmed
        // Round14：日→index 查表，唔好每筆 firstIndex 線性掃 groups
        // （一個月 5000 筆 × 31 日）。次序同舊版一致：items 跟
        // filtered 原次序，groups 最後按日倒序。
        var groups: [DayGroup] = []
        var indexByDay: [Date: Int] = [:]
        for transaction in filtered {
            let day = Calendar.current.startOfDay(for: transaction.createdAt)
            if let index = indexByDay[day] {
                groups[index].items.append(transaction)
            } else {
                indexByDay[day] = groups.count
                groups.append(DayGroup(day: day, items: [transaction]))
            }
        }
        groups.sort { $0.day > $1.day }
        return groups
    }

    // 跳去嗰日：就算嗰日冇交易，都要顯示一個空 group，唔好無反應。
    // Round25：搜尋／篩選緊就唔好加空 group——以前日曆跳日之後
    // 搜尋冇結果，畫面淨係出「呢日未有已確認交易」，遮住
    // noMatches 提示同「清除搜尋同篩選」掣，用戶以為搜尋壞咗。
    private var visibleDayGroups: [DayGroup] {
        var groups = dayGroups
        if let target = jumpToDay, !isFiltering {
            let day = Calendar.current.startOfDay(for: target)
            if !groups.contains(where: { $0.day == day }) {
                groups.append(DayGroup(day: day, items: []))
                groups.sort { $0.day > $1.day }
            }
        }
        return groups
    }

    /// v4.1.198 防彈渲染：每行 identity 加出現序號，
    /// 重複 persistentModelID／孖生筆都唔會令 List diff
    /// 撞 identity；數據唔刪、唔去重，只係顯示層唯一化。
    private struct DisplayRow: Identifiable {
        var id: String
        var transaction: LedgerTransaction
    }

    private func displayRows(for group: DayGroup) -> [DisplayRow] {
        var seen: [String: Int] = [:]
        return group.items.map { transaction in
            let base = "\(transaction.persistentModelID)"
            let occurrence = seen[base, default: 0]
            seen[base] = occurrence + 1
            return DisplayRow(
                id: "\(base)#\(occurrence)", transaction: transaction)
        }
    }

    /// v4.1.198：初次渲染封頂 300 行，撳「顯示更多」先加，
    /// 避免大量交易一開頁就全量 layout 俾 watchdog 殺。
    private var cappedDayGroups: [DayGroup] {
        var remaining = visibleRowLimit
        var result: [DayGroup] = []
        for group in visibleDayGroups {
            if remaining <= 0 { break }
            if group.items.count <= remaining {
                result.append(group)
                remaining -= group.items.count
            } else {
                result.append(DayGroup(
                    day: group.day,
                    items: Array(group.items.prefix(remaining))))
                remaining = 0
            }
        }
        return result
    }

    private var hasMoreRows: Bool {
        visibleDayGroups.reduce(0) { $0 + $1.items.count } > visibleRowLimit
    }

    /// Round19：每日列表空狀態分類（見 LedgerEmptyStateKind）。
    private var ledgerEmptyKind: LedgerEmptyStateKind {
        LedgerEmptyStateKind.decide(
            hasAnyTransaction: !transactions.isEmpty,
            hasPending: !pendingTransactions.isEmpty,
            isFiltering: isFiltering
        )
    }

    private var ledgerEmptyText: String {
        switch ledgerEmptyKind {
        case .firstRun:
            return AppLanguage.text("未有任何交易。撳右下角 + 手動新增，或者去「設定 → 自動記帳」設定捷徑，之後交易通知會自動入待確認。",
                                    "No transactions yet. Tap + at the bottom right to add one manually, or set up the Shortcut in Settings → Auto Logging so transaction notifications enter pending confirmation automatically.",
                                    code: appLanguage)
        case .noMatches:
            // Round25：搜尋／篩選只睇緊顯示緊嗰個月，要講明——
            // 以前用戶搵上個月嘅交易會以為俾人刪咗。
            return AppLanguage.text("呢個月搵唔到符合搜尋／篩選嘅已確認交易。撳上面月份箭嘴可以睇其他月份，或者清除搜尋同篩選。",
                                    "No confirmed transactions match your search or filters this month. Use the month arrows above to check other months, or clear the search and filters.",
                                    code: appLanguage)
        case .pendingOnly:
            return AppLanguage.text("呢個月未有已確認交易。上面嘅待確認交易撳 ✓ 確認之後，就會喺呢度列出並計入統計。",
                                    "No confirmed transactions this month yet. Confirm the pending transactions above with ✓ and they will appear here and count in stats.",
                                    code: appLanguage)
        case .monthEmpty:
            return AppLanguage.text("呢個月未有已確認交易。撳右下角 + 新增，或者撳上面月份箭嘴睇其他月份。",
                                    "No confirmed transactions this month. Tap + at the bottom right to add one, or use the month arrows above to view other months.",
                                    code: appLanguage)
        }
    }

    private func scrollToJump(_ proxy: ScrollViewProxy) {
        if let target = jumpToDay {
            let day = Calendar.current.startOfDay(for: target)
            withAnimation {
                proxy.scrollTo(day, anchor: .top)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    ledgerHeader
                    subTabBar
                    summaryRow
                    content
                }
                // Round13：iPad 內容封頂置中（FAB 照舊貼畫面右下角）。
                .readableContentWidth()
                // FAB 半透明浮喺內容上面，內容用盡至 TabBar，唔留空白帶。
                addButton
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            // GH333：鍵盤 toolbar 要掛喺 NavigationStack 入面先出到
            // 「完成」掣；ContentView 外層嗰個入唔到 tab 入面，搜尋
            // 鍵盤冇得收，之後撳篩選／月份俾鍵盤同版面捲動干擾。
            .keyboardDismissable()
            .onAppear {
                currentLedger = FeatureStore.currentLedger
                if !didAutoJumpMonth {
                    didAutoJumpMonth = true
                    if monthConfirmed.isEmpty {
                        if let latest = ledgerTransactions.filter({ $0.status == .confirmed }).max(by: { $0.createdAt < $1.createdAt }) {
                            monthOffset = LedgerFormat.monthsBetween(Date(), latest.createdAt) // Round135：最新已確認係未來月份照跳過去，唔再夾返今個月令嗰筆睇唔到
                        }
                    }
                }
                consumeDeepLinkResetLedger()
                consumeDeepLinkOpenPending()
                consumeWidgetOpenAdd()
                // v4.1.196：啟動背景工作延遲到第一幀之後，
                // 安全模式跳過，唔好一開 app 就 crash loop。
                if !StartupGuard.backgroundJobsSuppressed {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        guard !StartupGuard.backgroundJobsSuppressed else { return }
                        StartupGuard.run(.widgetQueue) { WidgetSnapshot.applyQueuedWidgetActions() }
                        StartupGuard.run(.trashCleanup) { TrashHelper.purgeExpired(context: modelContext) }
                        StartupGuard.run(.recurring) { RecurringGenerator.generateDue(context: modelContext) }
                        StartupGuard.run(.cardReminders) { NotificationHelper.refreshCardReminders() }
                        StartupGuard.run(.widgetSnapshot) { WidgetSnapshot.update(transactions: snapshotTransactions) }
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if !StartupGuard.backgroundJobsSuppressed {
                        StartupGuard.run(.widgetQueue) { WidgetSnapshot.applyQueuedWidgetActions() }
                    }
                    consumeDeepLinkResetLedger()
                    consumeDeepLinkOpenPending()
                    consumeWidgetOpenAdd()
                    // Overnight round17：返前景都要重排卡提醒——
                    // app 留喺記憶體過夜入咗提醒窗口、或者去 iOS
                    // 設定開返通知權限返嚟，onAppear 唔會再行，
                    // catch-up 補排同授權旗標更新以前要等下次冷啟動。
                    // Round134：定期產生同理——app 留喺記憶體跨過
                    // 到期日／月尾返前景，onAppear 唔再行，以前要
                    // 切 tab 先補產生嗰期（指紋＋推進保證冇重複）。
                    if !StartupGuard.backgroundJobsSuppressed {
                        StartupGuard.run(.recurring) { RecurringGenerator.generateDue(context: modelContext) }
                        StartupGuard.run(.cardReminders) { NotificationHelper.refreshCardReminders() }
                        StartupGuard.run(.widgetSnapshot) { WidgetSnapshot.update(transactions: snapshotTransactions) }
                    }
                }
            }
            .onChange(of: monthOffset) { _, _ in
                jumpToDay = nil
                visibleRowLimit = 300
            }
            .onChange(of: searchText) { _, _ in visibleRowLimit = 300 }
            .onChange(of: filterCategory) { _, _ in visibleRowLimit = 300 }
            .onChange(of: filterAccount) { _, _ in visibleRowLimit = 300 }
            .onChange(of: filterTag) { _, _ in visibleRowLimit = 300 }
            .onChange(of: filterDirection) { _, _ in visibleRowLimit = 300 }
            // Round135：睇緊未來月份嗰陣刪走最新交易／切帳本，
            // 上限縮咗要夾返，唔好停喺冇數據又返唔到今個月嘅
            // 未來月份（下個月掣停用、要逐個月撳返轉頭）。
            .onChange(of: maxMonthOffset) { _, newMax in
                monthOffset = LedgerMonthNavigation.clamped(
                    monthOffset, maxOffset: newMax)
            }
            .onChange(of: deepLinkOpenPending) { _, _ in
                consumeDeepLinkOpenPending()
            }
            .onChange(of: deepLinkResetLedger) { _, _ in
                consumeDeepLinkResetLedger()
            }
            .onChange(of: hasCompletedOnboarding) { _, completed in
                // Round31：引導完成先消費保留咗嘅 widget 記帳旗。
                if completed { consumeWidgetOpenAdd() }
            }
            // Round25：標籤功能關咗，標籤篩選入口會消失——生效緊嘅
            // 標籤篩選要一齊清，唔好留一個睇唔到又改唔到嘅篩選
            // 靜靜雞收埋啲交易。
            .onChange(of: featureTagsEnabled) { _, enabled in
                if !enabled { filterTag = "全部" }
            }
            .onChange(of: currentLedger) { _, newValue in
                FeatureStore.currentLedger = newValue
                if !StartupGuard.backgroundJobsSuppressed {
                    WidgetSnapshot.update(transactions: snapshotTransactions)
                }
            }
            // Round18：唔再另外聽 transactions.count——影響快照嘅
            // 變化（今日支出／待確認／遮罩／貨幣／帳本／語言）
            // 全部入咗 widgetSignature，以前兩邊一齊觸發，
            // 每次入帳 reload widget＋推 Watch 兩次。
            .onChange(of: widgetSignature) { _, _ in
                if !StartupGuard.backgroundJobsSuppressed {
                    WidgetSnapshot.update(transactions: snapshotTransactions)
                }
            }
            // Round31：sheet 閂咗先消費保留咗嘅深連結／widget
            // 記帳旗——以前撞 sheet 嗰陣 showingPending／
            // showingAdd 照 set true，系統掉棄第二個 sheet，
            // 旗又清咗，撳 widget／通知好似冇反應。
            .sheet(isPresented: $showingAdd, onDismiss: {
                consumeDeepLinkOpenPending()
            }) {
                TransactionEditorView(transaction: nil)
            }
            .sheet(isPresented: $showingImageCapture, onDismiss: {
                consumeDeepLinkOpenPending()
                consumeWidgetOpenAdd()
            }) {
                ImageCaptureView(onSaved: { successToast = .custom(AppLanguage.text("已入待確認", "Added to pending", code: appLanguage)) }, isPresentedAsSheet: true)
            }
            .recordSuccessToast($successToast)
            .sheet(isPresented: $showingPending, onDismiss: {
                consumeWidgetOpenAdd()
            }) {
                PendingTransactionsView(transactions: pendingTransactions)
            }
            .sheet(item: $editingTransaction, onDismiss: {
                consumeDeepLinkOpenPending()
                consumeWidgetOpenAdd()
            }) { transaction in
                TransactionEditorView(transaction: transaction)
            }
        }
    }


    /// Widget 深連結 meowneys://pending：開待確認列表。
    /// Round31：其他 sheet 開住嗰陣保留旗，等 sheet 閂咗
    /// （onDismiss）先開，唔好俾系統掉棄又清旗。
    /// Round43 fuzz：(1) 待確認列表本身已經開住嗰陣撳通知
    /// ／widget，目的地已經達到，要即刻清旗——以前旗保留
    /// 到下一次其他 sheet 閂先消費，列表會遲好耐先再彈；
    /// (2) 旗過咗 15 分鐘（sheet 開住好耐）清走唔彈，
    /// 同 widgetOpenAdd 一致。冇時間戳（舊版留低）當過期。
    private func consumeDeepLinkOpenPending() {
        guard deepLinkOpenPending else { return }
        if showingPending {
            deepLinkOpenPending = false
            deepLinkOpenPendingAt = 0
            return
        }
        guard !showingAdd, !showingImageCapture,
              editingTransaction == nil else { return }
        let storedAt = deepLinkOpenPendingAt
        deepLinkOpenPending = false
        deepLinkOpenPendingAt = 0
        guard DeepLinkPolicy.isFresh(storedAt: storedAt) else { return }
        showingPending = true
    }

    /// Round31：recent 深連結——返今個月每日列表、清搜尋，
    /// 最近交易先真係見得到（以前停喺舊月份／搜尋結果）。
    private func consumeDeepLinkResetLedger() {
        guard deepLinkResetLedger else { return }
        let storedAt = deepLinkResetLedgerAt
        deepLinkResetLedger = false
        deepLinkResetLedgerAt = 0
        guard DeepLinkPolicy.isFresh(storedAt: storedAt) else { return }
        didAutoJumpMonth = true
        monthOffset = 0
        subTab = "每日"
        searchText = ""
        searchExpanded = false
        jumpToDay = nil
    }

    /// Round31：widget「＋記帳」旗。以前淨係 bool、冇時間：
    /// 鎖定緊撳完放棄、或者同其他 sheet 撞，旗清咗又冇開，
    /// 或者隔日開 app 無啦啦彈記帳。而家要新鮮（15 分鐘內，
    /// widget 連時間戳一齊寫）先開；引導未完成／其他 sheet
    /// 開住就保留，等完成／閂 sheet 先消費。
    private func consumeWidgetOpenAdd() {
        guard let group = UserDefaults(
            suiteName: SharedModelContainer.appGroupID),
              group.bool(forKey: "widgetOpenAdd") else { return }
        guard hasCompletedOnboarding, !showingPending,
              !showingImageCapture, editingTransaction == nil
        else { return }
        let storedAt = group.double(forKey: "widgetOpenAddAt")
        group.set(false, forKey: "widgetOpenAdd")
        group.removeObject(forKey: "widgetOpenAddAt")
        guard DeepLinkPolicy.isFresh(storedAt: storedAt) else { return }
        // Round140：app 停喺其他 tab（設定／統計）嗰陣
        // 撳 widget ＋記帳，sheet 掛喺未揀中嘅帳目 tab
        // 度唔會即刻出，旗又清咗，好似冇反應。經內部
        // "ledger" 目的地切返帳目 tab（唔入 allowedHosts，
        // 外部 URL 射唔入，見 DeepLinkPolicy.tabIndex）。
        UserDefaults.standard.set(Date().timeIntervalSince1970,
                                  forKey: "pendingDeepLinkAt")
        UserDefaults.standard.set("ledger",
                                  forKey: "pendingDeepLinkDestination")
        showingAdd = true
    }

    // v4.1.9：緊湊頁首——logo＋搜尋／篩選一行、標題＋月份一行，
    // 搜尋平時收埋撳放大鏡先彈出，主體佔返六七成畫面。
    private var ledgerHeader: some View {
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                MeowneyWordmark()
                Spacer(minLength: 8)
                Button {
                    withAnimation {
                        searchExpanded = true
                    }
                    searchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(searchText.isEmpty ? Theme.secondaryText : Theme.accent)
                        .frame(width: 36, height: 36)
                        .background(Theme.card)
                        .overlay(
                            Circle()
                                .stroke(Theme.border, lineWidth: 1)
                        )
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLanguage.text("搜尋交易", "Search transactions", code: appLanguage))
                Button {
                    showingImageCapture = true
                } label: {
                    Image(systemName: "camera.viewfinder")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 36, height: 36)
                        .background(Theme.card)
                        .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLanguage.text("見圖入帳", "Scan image to log", code: appLanguage))
                filterMenu
            }
            if searchExpanded {
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .foregroundStyle(Theme.secondaryText)
                        TextField(AppLanguage.text("搜尋商戶、備註、戶口、分類、標籤、金額", "Search merchant, note, account, category, tag, amount", code: appLanguage), text: $searchText)
                            .font(.subheadline)
                            .foregroundStyle(Theme.text)
                            .focused($searchFocused)
                            .submitLabel(.search)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .foregroundStyle(Theme.secondaryText)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(AppLanguage.text("清除搜尋", "Clear search", code: appLanguage))
                        }
                    }
                    .padding(.horizontal, 11)
                    .frame(minHeight: 40)
                    .background(Theme.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                        searchText = ""
                        searchFocused = false
                        withAnimation {
                            searchExpanded = false
                        }
                    }
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
                }
            }
            HStack(alignment: .center, spacing: 8) {
                Text(AppLanguage.text("帳目", "Ledger", code: appLanguage) + AppLanguage.text("・", " · ", code: appLanguage) + DisplayNames.localized(currentLedger))
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                compactMonthSwitcher
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var compactMonthSwitcher: some View {
        HStack(spacing: 2) {
            Button {
                monthOffset -= 1
            } label: {
                Image(systemName: "chevron.left")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLanguage.text("上個月", "Previous month", code: appLanguage))
            // GH346：統計頁都有「上個月／下個月」掣，label query
            // firstMatch 可能揀中隱藏分頁嗰粒；identifier 鎖定帳目頁首。
            .accessibilityIdentifier("ledgerPreviousMonth")
            Text(LedgerFormat.monthTitle(displayedMonth))
                .font(.subheadline)
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Button {
                monthOffset += 1
            } label: {
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLanguage.text("下個月", "Next month", code: appLanguage))
            .accessibilityIdentifier("ledgerNextMonth")
            .disabled(monthOffset >= maxMonthOffset)
            .opacity(monthOffset >= maxMonthOffset ? 0.3 : 1.0)
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 4)
        .background(Theme.card)
        .clipShape(Capsule())
    }

    private var filterMenu: some View {
            Menu {
                // GH353：清除篩選放 menu 頂——以前喺 5 個 Picker
                // 下面，menu 要碌到底先撳到，UI test 靠 label 查
                // descendants 又認唔到 menu 開咗，成串月份／待確認
                // cascade（run353 overnight-ledger）。放頂兼加
                // identifier，用戶唔使碌、test 直接鎖定嗰粒掣。
                Button(AppLanguage.text("清除篩選", "Clear Filters", code: appLanguage)) {
                    filterCategory = "全部"
                    filterAccount = "全部"
                    filterDirection = "全部"
                    filterTag = "全部"
                    searchText = ""
                }
                .accessibilityIdentifier("ledgerClearFiltersButton")
                Picker(AppLanguage.text("帳本", "Ledger", code: appLanguage), selection: $currentLedger) {
                    ForEach(FeatureStore.ledgers, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
                Picker(AppLanguage.text("分類篩選", "Category Filter", code: appLanguage), selection: $filterCategory) {
                    Text(AppLanguage.text("全部", "All", code: appLanguage)).tag("全部")
                    ForEach(filterCategoryOptions, id: \.self) { name in
                        Text(ExpenseCategory(rawValue: name)?.localizedLabel
                            ?? DisplayNames.localized(name)).tag(name)
                    }
                }
                // Round25：補返戶口篩選入口（狀態一直有，選單一直冇）。
                Picker(AppLanguage.text("戶口篩選", "Account Filter", code: appLanguage), selection: $filterAccount) {
                    Text(AppLanguage.text("全部", "All", code: appLanguage)).tag("全部")
                    ForEach(filterAccountOptions, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
                // v4.1.7：標籤功能關咗就唔顯示標籤篩選。
                if featureTagsEnabled {
                    Picker(AppLanguage.text("標籤篩選", "Tag Filter", code: appLanguage), selection: $filterTag) {
                        Text(AppLanguage.text("全部", "All", code: appLanguage)).tag("全部")
                        ForEach(filterTagOptions, id: \.self) { tag in
                            Text(DisplayNames.localized(tag)).tag(tag)
                        }
                    }
                }
                Picker(AppLanguage.text("方向篩選", "Direction Filter", code: appLanguage), selection: $filterDirection) {
                    Text(AppLanguage.text("全部", "All", code: appLanguage)).tag("全部")
                    Text(AppLanguage.text("支出", "Expense", code: appLanguage)).tag("支出")
                    Text(AppLanguage.text("收入", "Income", code: appLanguage)).tag("收入")
                    Text(AppLanguage.text("轉帳", "Transfer", code: appLanguage)).tag("轉帳")
                }
            } label: {
                // Round25：篩選／搜尋生效緊要有指示——以前圖示永遠
                // 灰色，用戶唔記得開咗篩選會以為交易唔見晒（搜尋
                // 圖示一早有 accent，篩選冇，唔一致）。
                Image(systemName: "line.3.horizontal.decrease")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(isFiltering ? Theme.accent : Theme.secondaryText)
                        .frame(width: 36, height: 36)
                        .background(Theme.card)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(isFiltering ? Theme.accent : Theme.border, lineWidth: 1)
                        )
                        .overlay(alignment: .topTrailing) {
                            if isFiltering {
                                Circle()
                                    .fill(Theme.accent)
                                    .frame(width: 8, height: 8)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
            }
            .accessibilityLabel(isFiltering
                ? AppLanguage.text("篩選（生效中）", "Filter (active)", code: appLanguage)
                : AppLanguage.text("篩選", "Filter", code: appLanguage))
            // GH346：生效中 label 會變，identifier 不變，UI test
            // 唔使靠 label 猜邊個狀態。
            .accessibilityIdentifier("ledgerFilterButton")
    }

    private var subTabBar: some View {
        // A11y Round4：AX 字級下 5 個分頁喺 375pt 每個得約 69pt，
        // 中文兩字／英文 Subscriptions 都會截斷。AX 改橫向捲動，
        // 每格最少 96pt；一般字級照舊平均分滿一行。
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.horizontal, showsIndicators: false) {
                    subTabRow
                }
            } else {
                subTabRow
            }
        }
        .padding(.horizontal, Theme.pageMargin)
        .padding(.top, 2)
    }

    private var subTabRow: some View {
        HStack(spacing: 0) {
            ForEach(subTabs, id: \.self) { tab in
                Button {
                    subTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Text(subTabTitle(tab))
                            .font(.subheadline)
                            .lineLimit(1)
                            // v4.1.7：英文分頁名（例如 Subscriptions）自動縮細，等 5 個一行顯示到，唔斷兩行。
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(subTab == tab ? Theme.accent : Theme.secondaryText)
                        Rectangle()
                            .fill(subTab == tab ? Theme.accent : Color.clear)
                            .frame(height: 2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? 96 : nil)
                    .contentShape(Rectangle())
                }
                // Round16：揀緊邊個子分頁以前淨係靠顏色／底線。
                .accessibilityAddTraits(subTab == tab ? [.isButton, .isSelected] : [.isButton])
            }
        }
    }

    // v4.1.9：一條緊湊 strip，金額一行過唔斷行（唔寫貨幣前綴，數值照舊）。
    private var summaryRow: some View {
        // Round13：AX 字級下三格金額橫排會互相截斷，改疊直三行，
        // 金額完整顯示；一般字級照舊三格橫排。
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            summaryCell(title: AppLanguage.text("收入", "Income", code: appLanguage), amount: summaryIncome, color: Theme.income)
            summaryCell(title: AppLanguage.text("支出", "Expenses", code: appLanguage), amount: summaryExpense, color: Theme.expense)
            summaryCell(title: AppLanguage.text("總計", "Net", code: appLanguage), amount: FeatureStore.saturatingSubtractMinor(summaryIncome, summaryExpense), color: Theme.text)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, Theme.pageMargin)
        .padding(.vertical, 6)
    }

    private func summaryCell(title: String, amount: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
            Text(hideBalances ? "****" : stripAmountText(amount))
                .font(.subheadline)
                .fontWeight(.bold)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hideBalances
            ? title + AppLanguage.text("，金額已隱藏", ", amount hidden", code: appLanguage)
            : title + " " + stripAmountText(amount))
    }

    private func stripAmountText(_ amount: Int) -> String {
        let full = LedgerFormat.display(amount)
        let prefix = FeatureStore.displayCurrency + " "
        if full.hasPrefix(prefix) {
            return String(full.dropFirst(prefix.count))
        }
        let negativePrefix = "-" + prefix
        if full.hasPrefix(negativePrefix) {
            return "-" + String(full.dropFirst(negativePrefix.count))
        }
        return full
    }

    @ViewBuilder
    private var content: some View {
        if effectiveSubTab == "日曆" {
            CalendarMonthView(month: displayedMonth, transactions: filteredMonthConfirmed, onSelectDay: { date in
                subTab = "每日"
                jumpToDay = Calendar.current.startOfDay(for: date)
            })
        } else if effectiveSubTab == "預算" {
            ScrollView {
                VStack(spacing: 14) {
                    BudgetDayWeekMonthCardView(transactions: ledgerTransactions)
                    BudgetView(month: displayedMonth, monthExpense: monthExpense, transactions: monthConfirmed)
                }
                .padding(.horizontal, Theme.pageMargin)
            }
        } else if effectiveSubTab == "備註" {
            MonthlyNoteView(month: displayedMonth)
        } else if effectiveSubTab == "訂閱" {
            SubscriptionRadarView(transactions: ledgerTransactions)
        } else {
            dailyList
        }
    }

    /// 待確認卡（dailyList 入面）拆做 section 入面逐行獨立 List row（標題／每筆預覽／
    /// 批次掣／查看全部＋垃圾桶），唔再係一整行超高複合 VStack。
    /// 以前成張卡（內含 ForEach、AnyLayout、dialog）塞喺一個 cell：
    /// 高度隨批次掣有冇、重複徽章、AI 建議行變嚟變去，List 嘅
    /// cell 高度快取同重用對唔上，捲動嗰陣卡同下面日子行重疊、
    /// 出重影甚至重複行。逐行之後每行高度正常、identity 穩定，
    /// insetGrouped 本身俾 section 圓角卡底，視覺同以前一致
    /// （cardLight 底、左右 12pt 內距、行距合共 10pt）。
    private var dailyList: some View {
        ScrollViewReader { proxy in
            List {
                // v4.1.17：冇還款／訂閱提醒就唔好出空 section（之前空行＋section
                // spacing 撐出 summary 同待確認之間一大截空白）。
                // insetGrouped 本身已有 16pt section inset，row insets 左右要 0，
                // 唔係會疊加變 32pt，同 summary／列表卡唔對齊。
                if !FeatureStore.cardRules.isEmpty || (featureSubscriptionsEnabled && !FeatureStore.recurringRules.isEmpty) {
                    Section {
                        VStack(spacing: 6) {
                            CardRepaymentBannerView()
                            // Round7：訂閱功能關咗，扣款提醒 banner 都要收埋
                            // （以前只藏分頁，每日頁照彈提醒）。
                            if FeatureVisibilityPolicy.showsSubscriptionBanner(subscriptionsEnabled: featureSubscriptionsEnabled) {
                                SubscriptionReminderBannerView()
                            }
                        }
                        // 穩定 identity：條件 section 出現／消失嗰陣，
                        // List diff 唔好將呢行同下面待確認／日子行撈亂
                        // （cell 重用錯配會出重影／重複行）。
                        .id("daily-banners")
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                }
                if !pendingTransactions.isEmpty {
                    Section {
                        HStack {
                            Label(AppLanguage.text("待確認交易", "Pending Transactions", code: appLanguage), systemImage: "clock.badge.exclamationmark")
                                .font(.headline)
                                .foregroundStyle(.orange)
                                // GH346：設定行同名，identifier 鎖定帳目待確認標題。
                                .accessibilityIdentifier("pendingTransactionsHeader")
                            Spacer()
                            Text(AppLanguage.text("\(pendingTransactions.count) 筆", "\(pendingTransactions.count) pending", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .id("pending-header")
                        .listRowBackground(Theme.cardLight)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 5, trailing: 12))
                        // Round14：疑似重複數目喺呢度一次過批量計（只篩同預覽
                        // 嗰兩筆同金額／貨幣／方向嘅候選），唔好每行 PendingRowView
                        // 各自 @Query 全表再 O(N) 掃一次。
                        let previewPending = Array(pendingTransactions.prefix(2))
                        let duplicateCounts = DuplicateDetector.duplicateCounts(
                            for: previewPending, in: transactions)
                        ForEach(previewPending) { transaction in
                            PendingRowView(
                                transaction: transaction,
                                duplicateCount: duplicateCounts[ObjectIdentifier(transaction)] ?? 0,
                                onSkip: { trashTransaction(transaction) },
                                onEdit: { editingTransaction = transaction },
                                onConfirm: { confirmTransaction(transaction) }
                            )
                            // 預覽行 identity 加 pending 前綴：確認之後同一筆會
                            // 入下面日子 section，唔加前綴 List 會當佢係同一行
                            // 搬位動畫，捲動中確認容易出重影。
                            .id("pending-preview-\(transaction.persistentModelID)")
                            .listRowBackground(Theme.cardLight)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                        }
                        // Logic round2：批次確認唔使核對嗰啲（needsReview == false）。
                        // 有幾多筆就顯示幾多；全部都要核對嗰陣唔出掣，唔好俾
                        // 用家以為撳咗會確認埋「請核對」嗰啲。先彈確認對話框講明
                        // 範圍先郁，唔係一撳即入帳。dialog 本身掛喺 List 層
                        // （見 dailyList），唔掛喺呢行入面。
                        if !batchConfirmablePending.isEmpty {
                            Button {
                                showingBatchConfirm = true
                            } label: {
                                Text(AppLanguage.text("確認全部唔使核對（\(batchConfirmablePending.count) 筆）", "Confirm all not needing review (\(batchConfirmablePending.count))", code: appLanguage))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .padding(.horizontal, 8)
                                    .background(Theme.accentFill)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                            .id("pending-batch-confirm")
                            .listRowBackground(Theme.cardLight)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                        }
                        // v4.1.2：兩個掣繼續放同一行，但各自係獨立大掣（44pt 高、加 padding、
                        // 背景 + 邊框、.buttonStyle(.plain) + .contentShape），撳位完全分開，
                        // 一撳唔會同時觸發隔籬嗰個。「全部移去垃圾桶」要確認先至郁
                        // （dialog 掛喺 List 層）。
                        // Round13：AX 字級下兩個掣橫排文字會擠到截斷，改疊直。
                        let pendingLayout = dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(spacing: 12))
                            : AnyLayout(HStackLayout(spacing: 12))
                        pendingLayout {
                            Button {
                                showingPending = true
                            } label: {
                                Text(pendingTransactions.count > 2 ? AppLanguage.text("仲有 \(pendingTransactions.count - 2) 筆，查看全部", "\(pendingTransactions.count - 2) more — View All", code: appLanguage) : AppLanguage.text("查看全部", "View All", code: appLanguage))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    // A11y Round4：accent 字 on accent 0.15 tint / cardLight
                                    // 得 4.33:1，改 accentLight（6.64:1）。
                                    .foregroundStyle(Theme.accentLight)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .padding(.horizontal, 8)
                                    .background(Theme.accent.opacity(0.15))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(Theme.accent, lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityIdentifier("pendingViewAllButton")
                            Button(role: .destructive) {
                                showingTrashAllConfirm = true
                            } label: {
                                Text(AppLanguage.text("全部移去垃圾桶", "Move All to Trash", code: appLanguage))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    // A11y Round4：系統紅 on 紅 0.12 tint / cardLight 得 4.00:1。
                                    .foregroundStyle(Theme.expenseLight)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .padding(.horizontal, 8)
                                    .background(Color.red.opacity(0.12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(Color.red.opacity(0.6), lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityIdentifier("pendingTrashAllButton")
                        }
                        .id("pending-actions")
                        .listRowBackground(Theme.cardLight)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 12, trailing: 12))
                    }
                }
                if visibleDayGroups.isEmpty {
                    Section {
                        // Round19：空狀態分四種講法。以前搜尋／篩選
                        // 冇結果、得待確認、第一次用全部共用一句
                        // 「等銀行訊息」——未設定捷徑根本唔會入，
                        // 篩選緊嗰陣叫人新增亦講錯重點。
                        VStack(alignment: .leading, spacing: 10) {
                            Text(ledgerEmptyText)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            if ledgerEmptyKind == .noMatches {
                                Button(AppLanguage.text("清除搜尋同篩選", "Clear search and filters", code: appLanguage)) {
                                    searchText = ""
                                    filterCategory = "全部"
                                    filterAccount = "全部"
                                    filterDirection = "全部"
                                    filterTag = "全部"
                                }
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.accent)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .buttonStyle(.plain)
                            }
                        }
                        .id("daily-empty")
                    }
                    .listRowBackground(Theme.card)
                }
                ForEach(cappedDayGroups) { group in
                    Section {
                        if group.items.isEmpty {
                            Text(AppLanguage.text("呢日未有已確認交易。", "No confirmed transactions on this day.", code: appLanguage))
                                .foregroundStyle(Theme.secondaryText)
                                .listRowBackground(Theme.card)
                        }
                        ForEach(displayRows(for: group)) { row in
                            let transaction = row.transaction
                            TransactionRowView(transaction: transaction)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    editingTransaction = transaction
                                }
                                // Round16：onTapGesture 行 VoiceOver 以前唔知撳得，
                                // 商戶／詳情／金額仲要分三站讀。合併成一個 button。
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                // GH341：combine 之後 label 係「商戶, 分類・
                                // 戶口・時間, 金額」，UI test 用 exact 商戶名
                                // 永遠搵唔到行（盲碌燒晒碌數 cascade）。
                                // 俾穩定 identifier，VoiceOver label 不變。
                                .accessibilityIdentifier("transactionRow-\(transaction.merchant)")
                                .accessibilityHint(AppLanguage.text("撳入去編輯呢筆交易", "Edits this transaction", code: appLanguage))
                                .listRowBackground(Theme.card)
                                .listRowInsets(EdgeInsets(top: 4, leading: Theme.pageMargin, bottom: 4, trailing: Theme.pageMargin))
                        }
                        .onDelete { offsets in
                            deleteItems(group.items, at: offsets)
                        }
                    } header: {
                        dayHeader(group)
                    }
                    .id(group.day)
                }
                if hasMoreRows {
                    Section {
                        Button(AppLanguage.text("顯示更多", "Show more", code: appLanguage)) {
                            visibleRowLimit += 300
                        }
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .id("daily-show-more")
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(10)
            .scrollContentBackground(.hidden)
            // FAB（46pt＋底距 16）浮喺列表上面：透明 scroll 底 inset，
            // 捲到尾嗰陣最後一行唔會俾 FAB 遮住；內容照樣捲到 FAB 底下，
            // 唔留固定空白帶。
            .contentMargins(.bottom, 78, for: .scrollContent)
            // 批次確認／全部移去垃圾桶嘅 dialog 掛喺 List 層，唔好掛喺
            // 待確認行入面：presentation modifier 喺可重用 cell 入面，
            // 捲動重用嗰陣會令 cell 內容殘留／重影。
            // GH346：兩個 confirmationDialog 掛同一 view，SwiftUI
            // 只會呈現其中一個（另一個撳咗冇反應，run346 全部移去
            // 垃圾桶／垃圾桶永久刪除 dialog 冇出現實證）。合併做
            // 一個 dialog，標題／掣／訊息按邊個 flag 開咗切換。
            .confirmationDialog(
                showingTrashAllConfirm
                    ? AppLanguage.text("全部移去垃圾桶？", "Move all to Trash?", code: appLanguage)
                    : AppLanguage.text("批次確認 \(batchConfirmablePending.count) 筆？", "Confirm \(batchConfirmablePending.count) transactions?", code: appLanguage),
                isPresented: Binding(
                    get: { showingBatchConfirm || showingTrashAllConfirm },
                    set: { if !$0 { showingBatchConfirm = false; showingTrashAllConfirm = false } }
                )
            ) {
                if showingTrashAllConfirm {
                    Button(AppLanguage.text("全部移去垃圾桶", "Move All to Trash", code: appLanguage), role: .destructive) {
                        trashAllPending()
                    }
                } else {
                    Button(AppLanguage.text("確認 \(batchConfirmablePending.count) 筆", "Confirm \(batchConfirmablePending.count)", code: appLanguage)) {
                        confirmBatch(batchConfirmablePending)
                    }
                }
                Button(AppLanguage.text("取消", "Cancel", code: appLanguage), role: .cancel) {}
            } message: {
                if showingTrashAllConfirm {
                    Text(AppLanguage.text("全部待確認交易會移去垃圾桶，3 日內可以喺設定還原。", "All pending transactions will be moved to Trash. You can restore them in Settings within 3 days.", code: appLanguage))
                } else {
                    Text(AppLanguage.text("只會確認冇標「請核對」嘅待確認交易；標咗請核對嘅會留低逐筆睇。如果同一筆消費同時有點卡同通知兩個觸發入咗兩筆，批次確認之前請先檢查有冇重複。", "Only pending transactions not flagged \"Please check\" will be confirmed; flagged ones stay for individual review. If one purchase entered twice via both a card tap and a notification trigger, check for duplicates before batch-confirming.", code: appLanguage))
                }
            }
            .onAppear {
                scrollToJump(proxy)
            }
            .onChange(of: jumpToDay) { _, _ in
                scrollToJump(proxy)
            }
        }
    }

    private func dayHeader(_ group: DayGroup) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(Calendar.current.component(.day, from: group.day))")
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(Theme.text)
            Text(LedgerFormat.dayTitle(group.day))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer()
            if group.incomeTotal > 0 {
                Text(hideBalances ? "****" : "+" + LedgerFormat.display(group.incomeTotal))
                    .font(.caption)
                    .foregroundStyle(Theme.income)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if group.expenseTotal > 0 {
                Text(hideBalances ? "****" : "-" + LedgerFormat.display(group.expenseTotal))
                    .font(.caption)
                    .foregroundStyle(Theme.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .textCase(nil)
    }

    private var addButton: some View {
        Button {
            showingAdd = true
        } label: {
            // v4.1.10：46pt 半透明藍，底下內容透得見；絕對冇黑邊，
            // 淨係 1pt 淺藍半透明幼邊定圓形，冇深色陰影光暈。
            Image(systemName: "plus")
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .font(.headline)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(Theme.accent.opacity(0.35))
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.35), lineWidth: 1)
                )
        }
        .padding(.trailing, Theme.pageMargin)
        .padding(.bottom, 16)
        .accessibilityIdentifier("addTransactionButton")
        .accessibilityLabel(AppLanguage.text("新增交易", "Add transaction", code: appLanguage))
        .accessibilityHint(AppLanguage.text("開新增交易表格", "Opens the add transaction form", code: appLanguage))
    }

    /// 確認前嘅狀態改動（未儲存）。商戶學習等儲存成功先做——
    /// 以前 learn 喺 save 之前，save 失敗 rollback 咗交易，
    /// 學咗嘅規則卻留低，下一筆同商戶會跟錯分類。
    private func prepareConfirmation(_ transaction: LedgerTransaction) {
        transaction.status = .confirmed
        transaction.needsReview = false
        transaction.cashbackMinor = CashbackHelper.cashbackMinor(for: transaction)
    }

    private func learnConfirmed(_ transaction: LedgerTransaction) {
        // Round24：轉賬唔學（見 ConfirmLearningPolicy）。
        guard ConfirmLearningPolicy.shouldLearn(
            direction: transaction.direction) else { return }
        // Round16：全空格自訂名以前令 learn() 成條規則丟棄。
        let learnedCategory = transaction.displayedCategoryName
        FeatureStore.learn(merchant: transaction.merchant, categoryRaw: learnedCategory, accountName: transaction.accountName)
    }

    private func confirmTransaction(_ transaction: LedgerTransaction) {
        // Round37：連撳／widget 已確認／已略過入垃圾桶嗰筆
        // 唔好再確認一次（再學規則、再計回贈、垃圾桶筆變
        // 已確認）。批次確認一早有同類再篩，逐筆補返。
        guard PendingQueue.canConfirm(
            status: transaction.status, isTrashed: transaction.isTrashed)
        else { return }
        prepareConfirmation(transaction)
        do {
            try modelContext.save()
        } catch {
            // Round21：儲存失敗唔好彈「記錄成功」；rollback 令
            // 呢筆返去待確認，用戶可以再撳確認。
            modelContext.rollback()
            successToast = .failure(UserFacingError.message(.save, code: appLanguage))
            return
        }
        learnConfirmed(transaction)
        // Round9：pending 嗰陣預算總額未計呢筆，確認先係真正入帳——
        // 以前確認唔 check，跨 80%／超支要等下一筆匯入先彈（或者永遠唔彈）。
        // 異常有 fingerprint 去重，匯入嗰陣彈過就唔會重彈。
        NotificationHelper.checkBudgetAndAnomaly(context: modelContext, newTransaction: transaction)
        successToast = .custom(AppLanguage.text("記錄成功", "Recorded", code: appLanguage))
    }

    /// Logic round2：批次確認（呼叫方已經用
    /// PendingQueue.batchConfirmable 篩走 needsReview）。
    /// 全部一齊改狀態、一次過儲存：儲存失敗成批 rollback
    /// 返去待確認，唔會確認一半；商戶學習同預算／異常檢查
    /// 儲存成功先逐筆做，同逐筆確認一致。
    private func confirmBatch(_ transactions: [LedgerTransaction]) {
        // 對話框開住嗰陣狀態可能變咗（例如另一處確認／掉垃圾桶），
        // 執行嗰刻再篩一次，只確認仍然待確認、未掉垃圾桶、
        // 唔使核對嘅。
        let targets = PendingQueue.batchConfirmable(transactions)
        guard !targets.isEmpty else { return }
        for transaction in targets {
            prepareConfirmation(transaction)
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            successToast = .failure(UserFacingError.message(.save, code: appLanguage))
            return
        }
        for transaction in targets {
            learnConfirmed(transaction)
            NotificationHelper.checkBudgetAndAnomaly(context: modelContext, newTransaction: transaction)
        }
        successToast = .custom(AppLanguage.text("已確認 \(targets.count) 筆", "Confirmed \(targets.count) transactions", code: appLanguage))
    }

    /// Round37：掉垃圾桶 save 失敗要 rollback＋出訊息。以前
    /// try? 吞咗失敗，改動留喺 context，下一次任何 save 靜靜雞
    /// 提交，用戶見到嗰筆仲喺度、之後又無端端唔見。確認路徑
    /// 一早咁做，垃圾桶路徑補返一致。
    private func saveTrashOrReport() {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            successToast = .failure(UserFacingError.message(.save, code: appLanguage))
        }
    }

    /// 全部待確認移去垃圾桶：執行嗰刻再篩一次（dialog 開住
    /// 期間可能有筆俾 widget 確認咗，唔好連已確認嗰筆都掉）。
    private func trashAllPending() {
        let targets = PendingQueue.ordered(pendingTransactions)
        guard !targets.isEmpty else { return }
        for transaction in targets {
            transaction.moveToTrash()
        }
        saveTrashOrReport()
    }

    /// 刪除唔係真刪：移去垃圾桶，設定 → 已刪除待確認可以喺 3 日內還原。
    /// 只限仍然待確認嗰筆：已確認嗰筆唔俾舊待確認行嘅略過掣掉走。
    private func trashTransaction(_ transaction: LedgerTransaction) {
        guard PendingQueue.canConfirm(
            status: transaction.status, isTrashed: transaction.isTrashed)
        else { return }
        transaction.moveToTrash()
        saveTrashOrReport()
    }

    private func deleteItems(_ items: [LedgerTransaction], at offsets: IndexSet) {
        // offsets 可能超出而家 items 範圍（列表啱啱變咗）：
        // 逐個驗界，唔好 index out of range crash。
        var changed = false
        for index in offsets where items.indices.contains(index) {
            if !items[index].isTrashed {
                items[index].moveToTrash()
                changed = true
            }
        }
        if changed { saveTrashOrReport() }
    }
}

// MARK: - 交易行

struct TransactionRowView: View {
    var transaction: LedgerTransaction
    @AppStorage("hideBalances") private var hideBalances = false
    // Round7：第二行跟返設定——時間／標籤／備註開關以前喺呢行唔生效。
    @AppStorage("showTransactionTime") private var showTransactionTime = true
    @AppStorage("featureTagsEnabled") private var featureTagsEnabled = true
    @AppStorage("featureDailyNotesEnabled") private var featureDailyNotesEnabled = true

    /// v4.1.4：主金額換算做顯示貨幣再經 maskedBalanceText 顯示，
    /// 隱藏結餘開咗就變「****」；原本貨幣金額改放喺 ≈ 細字。
    private var maskedAmountText: String {
        let converted = FeatureStore.convertedMinor(for: transaction)
        let signed = transaction.direction == .expense ? -converted : converted
        return FeatureStore.maskedBalanceText(signed)
    }

    var body: some View {
        HStack(spacing: 12) {
            CategoryIconView(category: transaction.category, customCategoryName: transaction.customCategoryName)
            VStack(alignment: .leading, spacing: 2) {
                // Round131：商戶名入面嘅金額字樣（HKD 777）hide 時遮，同 web maskedFreeText 一致
                Text(FeatureStore.maskedText(transaction.merchant))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(FeatureStore.maskedText(String(detailText.prefix(160)))) // Round131：備註/標籤入面金額字樣一齊遮；v4.1.198 長備註截斷防 layout 爆
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(maskedAmountText)
                    .font(.headline)
                    .foregroundStyle(Theme.directionColor(transaction.direction))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(2)
                if transaction.currencyCode != FeatureStore.displayCurrency {
                    Text(hideBalances ? "****" : "≈ " + LedgerTransaction.format(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode))
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var detailText: String {
        TransactionDetailPolicy.parts(
            category: DisplayNames.localized(transaction.displayedCategoryName),
            account: DisplayNames.localized(transaction.accountName),
            timeText: LedgerFormat.timeText(transaction.createdAt),
            showTime: showTransactionTime,
            tags: TagStore.tags(for: transaction).map { "#" + DisplayNames.localized($0) },
            showTags: featureTagsEnabled,
            note: transaction.note,
            showNote: featureDailyNotesEnabled
        ).joined(separator: "・")
    }
}

// MARK: - 待確認行（帳目卡內）

struct PendingRowView: View {
    var transaction: LedgerTransaction
    /// Round14：由父 view 批量計好傳入（DuplicateDetector.duplicateCounts），
    /// 本行唔再自己 @Query 全表逐筆掃。
    var duplicateCount: Int = 0
    var onSkip: () -> Void
    var onEdit: () -> Void
    var onConfirm: () -> Void
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// v4.1.4：同 TransactionRowView 一樣，主金額經 maskedBalanceText 顯示。
    private var maskedAmountText: String {
        let converted = FeatureStore.convertedMinor(for: transaction)
        let signed = transaction.direction == .expense ? -converted : converted
        return FeatureStore.maskedBalanceText(signed)
    }

    // v4.1.9：兩行式——第一行 icon＋商戶（成行闊）＋金額；
    // 第二行戶口・時間＋三個細掣集中右邊（視覺 30pt，撳位 44pt）。
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                CategoryIconView(category: transaction.category, customCategoryName: transaction.customCategoryName, size: 34)
                Text(FeatureStore.maskedText(transaction.merchant)) // Round131
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(maskedAmountText)
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundStyle(Theme.directionColor(transaction.direction))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if transaction.currencyCode != FeatureStore.displayCurrency {
                        Text(hideBalances ? "****" : "≈ " + LedgerTransaction.format(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode))
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            // Round148：同主金額一樣俾縮放，大額外幣換算行
                            // 唔好截斷／擠走商戶名（web 同步修 .amt .conv）。
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            // A11y Round4：AX 字級下戶口・日期同三個 44pt 掣橫排，
            // 375pt 左邊得約 126pt，日期截到睇唔到；AX 改疊直，
            // 掣去下一行靠右，文字俾足成行闊。
            let detailLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            detailLayout {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(DisplayNames.localized(transaction.accountName))・\(LedgerFormat.dateTimeText(transaction.createdAt))")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    DuplicateBadgeView(count: duplicateCount)
                    if !transaction.aiSuggestedCategoryRaw.isEmpty {
                        Text(AppLanguage.text("AI 建議：\(transaction.aiSuggestedCategoryRaw)", "AI suggestion: \(DisplayNames.localized(transaction.aiSuggestedCategoryRaw))", code: appLanguage))
                            .font(.caption2)
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    if dynamicTypeSize.isAccessibilitySize {
                        Spacer(minLength: 0)
                    }
                    pendingButton(systemName: "xmark", color: Theme.expense, label: AppLanguage.text("略過 \(transaction.merchant)", "Skip \(transaction.merchant)", code: appLanguage), identifier: "pendingSkip-\(transaction.merchant)", action: onSkip)
                    pendingButton(systemName: "pencil", color: .orange, label: AppLanguage.text("編輯 \(transaction.merchant)", "Edit \(transaction.merchant)", code: appLanguage), identifier: "pendingEdit-\(transaction.merchant)", action: onEdit)
                    pendingButton(systemName: "checkmark", color: Theme.accent, label: AppLanguage.text("確認 \(transaction.merchant)", "Confirm \(transaction.merchant)", code: appLanguage), identifier: "pendingConfirm-\(transaction.merchant)", action: onConfirm)
                }
            }
            .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 43)
        }
        .padding(.vertical, 2)
    }

    private func pendingButton(systemName: String, color: Color, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: systemName)
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.14))
                .clipShape(Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        // GH346：同名商戶／其他分頁同 label 唔會揀錯掣。
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Round13 UI test 大字級（DEBUG only，正式版完全唔行）

#if DEBUG
private extension View {
    @ViewBuilder
    func uiTestAXLarge() -> some View {
        if UITestSupport.isAXLarge {
            self.dynamicTypeSize(.accessibility3)
        } else {
            self
        }
    }
}
#else
private extension View {
    func uiTestAXLarge() -> some View {
        self
    }
}
#endif
