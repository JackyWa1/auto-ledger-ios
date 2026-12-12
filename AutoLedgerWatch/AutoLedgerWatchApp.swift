import SwiftUI
import WatchConnectivity

@main
struct AutoLedgerWatchApp: App {
    var body: some Scene {
        WindowGroup {
            WatchContentView()
        }
    }
}

struct WatchContentView: View {
    @State private var todayExpenseMinor = 0
    @State private var pendingCount = 0
    // Round8：跟 iPhone 嘅隱藏結餘同顯示貨幣，唔再永遠顯示真金額。
    @State private var hideBalances = false
    @State private var displayCurrency = "HKD"
    @State private var amountText = ""
    @State private var message = ""

    private var expenseText: String {
        if hideBalances { return "****" }
        if displayCurrency == "JPY" || displayCurrency == "KRW" {
            return displayCurrency + " " + String(todayExpenseMinor)
        }
        return displayCurrency + " " + String(format: "%.2f", Double(todayExpenseMinor) / 100.0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label("Meowneys", systemImage: "wallet.pass.fill")
                    .foregroundStyle(Color(red: 0.0, green: 153.0 / 255.0, blue: 1.0))
                Text("今日支出")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(expenseText)
                    .font(.title3)
                    .fontWeight(.bold)
                Text("待確認 " + String(pendingCount) + " 筆")
                    .font(.caption)
                    .foregroundStyle(.orange)
                TextField("金額", text: $amountText)
                Button("快速記支出") {
                    sendExpense()
                }
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color(red: 0.0, green: 153.0 / 255.0, blue: 1.0))
                }
            }
            .padding()
        }
        .onAppear {
            WatchSessionHelper.shared.activate { expense, pending, hide, currency in
                todayExpenseMinor = expense
                pendingCount = pending
                hideBalances = hide
                displayCurrency = currency
            }
        }
    }

    private func sendExpense() {
        guard let amount = Double(amountText), amount > 0 else {
            message = "入返金額先。"
            return
        }
        WatchSessionHelper.shared.sendExpense(amountMinor: Int((amount * 100.0).rounded()))
        message = "已傳去 iPhone 待確認。"
        amountText = ""
    }
}

final class WatchSessionHelper: NSObject, WCSessionDelegate {
    static let shared = WatchSessionHelper()
    private var onUpdate: ((Int, Int, Bool, String) -> Void)? = nil

    func activate(onUpdate: @escaping (Int, Int, Bool, String) -> Void) {
        self.onUpdate = onUpdate
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func sendExpense(amountMinor: Int) {
        let payload: [String: Any] = ["watchExpenseMinor": amountMinor, "watchMerchant": "Apple Watch"]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        let expense = context["widgetTodayExpenseMinor"] as? Int ?? 0
        let pending = context["widgetPendingCount"] as? Int ?? 0
        let hide = context["widgetHideBalances"] as? Bool ?? false
        let currency = context["widgetDisplayCurrency"] as? String ?? "HKD"
        DispatchQueue.main.async {
            self.onUpdate?(expense, pending, hide, currency)
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let expense = applicationContext["widgetTodayExpenseMinor"] as? Int ?? 0
        let pending = applicationContext["widgetPendingCount"] as? Int ?? 0
        let hide = applicationContext["widgetHideBalances"] as? Bool ?? false
        let currency = applicationContext["widgetDisplayCurrency"] as? String ?? "HKD"
        DispatchQueue.main.async {
            self.onUpdate?(expense, pending, hide, currency)
        }
    }
}
