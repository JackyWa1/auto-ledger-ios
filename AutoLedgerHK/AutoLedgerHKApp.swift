import SwiftUI
import SwiftData

@main
struct AutoLedgerHKApp: App {
    init() {
        #if DEBUG
        if UITestSupport.isEnabled {
            // 截圖測試：固定設定，唔彈通知授權框遮住畫面。
            UITestSupport.prepareDefaults()
        } else {
            PhoneWatchSession.shared.activate()
            Self.requestNotificationsIfOnboarded()
        }
        #else
        PhoneWatchSession.shared.activate()
        Self.requestNotificationsIfOnboarded()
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
            ContentView()
        }
        // 同 App Intent 共用同一個 store，背景匯入嘅交易會即刻喺 UI 見到。
        .modelContainer(SharedModelContainer.shared)
    }
}
