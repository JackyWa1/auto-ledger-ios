import SwiftUI
import SwiftData
import UserNotifications

@main
struct AutoLedgerHKApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("faceIDEnabled") private var faceIDEnabled = false
    // Overnight round27：資料庫損壞復原通知只彈一次（開 app
    // 嗰陣 SharedModelContainer 已經決定好條復原路）。
    @State private var showRecoveryNotice: Bool = {
        _ = SharedModelContainer.shared
        return SharedModelContainer.recoveryNotice != nil
    }()

    init() {
        // v4.1.196：上次啟動未完成就安全模式，跳過 Watch／
        // 通知授權等啟動工作，先入到 app。
        let startupSafeMode = StartupGuard.beginLaunch()
        // Overnight round87 fuzz4：私隱 bool 變體寫法
        // （"是"/"on"/數字）寫返真 Bool，令 @AppStorage
        // 讀者（隱私遮蓋、列表金額、設定開關）同
        // FeatureStore fail-closed getter 一致，唔好
        // 一邊遮一邊出。
        SettingsBoolPolicy.normalize(
            defaults: .standard, key: "hideBalances")
        SettingsBoolPolicy.normalize(
            defaults: .standard, key: "faceIDEnabled")
        // v4.1.126：前景都彈 banner（冇 delegate 前景唔顯示）。
        UNUserNotificationCenter.current().delegate = ForegroundNotificationDelegate.shared
        #if DEBUG
        if UITestSupport.isEnabled {
            // 截圖測試：固定設定，唔彈通知授權框遮住畫面。
            UITestSupport.prepareDefaults()
            StartupGuard.markLaunchCompleted()
        } else if !startupSafeMode {
            StartupGuard.run(.watch) { PhoneWatchSession.shared.activate() }
            StartupGuard.run(.notifications) { Self.requestNotificationsIfOnboarded() }
        }
        #else
        if !startupSafeMode {
            // v4.1.196：延遲少少先啟動 Watch／通知，唔好
            // 同冷啟動第一幀爭資源／撞 crash。
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !StartupGuard.backgroundJobsSuppressed else { return }
                StartupGuard.run(.watch) { PhoneWatchSession.shared.activate() }
                StartupGuard.run(.notifications) { Self.requestNotificationsIfOnboarded() }
            }
        }
        #endif
    }

    /// Round9：總開關關咗就唔好開 app 彈授權框。
    /// Round19：全新用家（未完成 onboarding）唔喺啟動嗰陣彈，
    /// 等引導頁講清楚用途、關閉之後先由 ContentView 請求。
    private static func requestNotificationsIfOnboarded() {
        let hasCompleted = UserDefaults.standard.bool(forKey: OnboardingPolicy.completedKey)
        if FeatureStore.notificationsEnabled
            && OnboardingPolicy.shouldRequestNotificationsOnLaunch(hasCompleted: hasCompleted) {
            NotificationHelper.requestAuthorization()
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                // Round6：inactive／background 遮蓋擴到「隱藏結餘」
                // （以前淨 Face ID 鎖開咗先遮，ContentView 入面嗰層
                // 照舊，呢層係頂層兜底）。app switcher 快照影唔到帳目。
                if PrivacyCoverPolicy.shouldCover(
                    faceIDEnabled: faceIDEnabled,
                    hideBalances: hideBalances,
                    isInactiveOrBackground: scenePhase != .active) {
                    Theme.background.ignoresSafeArea()
                }
            }
            .onOpenURL { url in
                // Round6：widget 深連結白名單驗證（meowneys://
                // summary|pending|categories|recent，scheme 喺
                // project.yml info properties 註冊）。唔合格靜靜
                // 忽略；合格先記低目的地，ContentView 消費切頁
                // （鎖定緊保留，解鎖先切）。
                guard let destination = DeepLinkPolicy.destination(for: url) else { return }
                // Round31：連時間戳一齊寫，過期唔跳頁（見 DeepLinkPolicy.isFresh）。
                // Round55 fuzz3：時間戳寫先、目的地寫後，唔好
                // onChange 喺兩次寫入之間讀到舊時間戳當過期。
                UserDefaults.standard.set(Date().timeIntervalSince1970,
                                          forKey: "pendingDeepLinkAt")
                UserDefaults.standard.set(destination, forKey: "pendingDeepLinkDestination")
            }
            .alert(
                AppLanguage.text("資料庫復原", "Database recovery"),
                isPresented: $showRecoveryNotice
            ) {
                Button(AppLanguage.text("知道", "OK"), role: .cancel) {}
            } message: {
                Text(SharedModelContainer.recoveryNotice ?? "")
            }
        }
        // 同 App Intent 共用同一個 store，背景匯入嘅交易會即刻喺 UI 見到。
        .modelContainer(SharedModelContainer.shared)
    }
}
