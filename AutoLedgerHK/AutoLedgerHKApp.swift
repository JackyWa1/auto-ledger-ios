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
            // Round9：總開關關咗就唔好開 app 彈授權框。
            if FeatureStore.notificationsEnabled {
                NotificationHelper.requestAuthorization()
            }
        }
        #else
        PhoneWatchSession.shared.activate()
        if FeatureStore.notificationsEnabled {
            NotificationHelper.requestAuthorization()
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        // 同 App Intent 共用同一個 store，背景匯入嘅交易會即刻喺 UI 見到。
        .modelContainer(SharedModelContainer.shared)
    }
}
