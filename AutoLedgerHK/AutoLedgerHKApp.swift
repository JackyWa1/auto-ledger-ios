import SwiftUI
import SwiftData

@main
struct AutoLedgerHKApp: App {
    init() {
        PhoneWatchSession.shared.activate()
        NotificationHelper.requestAuthorization()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        // 同 App Intent 共用同一個 store，背景匯入嘅交易會即刻喺 UI 見到。
        .modelContainer(SharedModelContainer.shared)
    }
}
