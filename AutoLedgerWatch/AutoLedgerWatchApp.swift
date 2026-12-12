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
    // Round18：跟 app 介面語言，唔再永遠中文。
    @State private var isEnglish = false
    @State private var amountText = ""
    @State private var message = ""
    // Round18：傳送中唔俾再撳，防連撳入兩筆。
    @State private var isSending = false
    // Round18：失敗重試用返同一 ID（金額／貨幣冇改先至），
    // phone 靠 ID 防重；改咗金額就係新一筆，俾新 ID。
    @State private var lastAttemptID = ""
    @State private var lastAttemptMinor = 0
    @State private var lastAttemptCurrency = ""

    private func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }

    private var currencyCode: String {
        let code = displayCurrency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        return code.isEmpty ? "HKD" : code
    }

    private var expenseText: String {
        if hideBalances { return "****" }
        // Round18：同 widget 一樣加千分位、貨幣代碼正規化
        // （以前 JPY 顯示「JPY 12800」、細階 jpy 會當兩位小數）。
        let code = currencyCode
        let zeroDecimal = code == "JPY" || code == "KRW"
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = zeroDecimal ? 0 : 2
        formatter.maximumFractionDigits = zeroDecimal ? 0 : 2
        let divisor = zeroDecimal ? 1.0 : 100.0
        let text = formatter.string(
            from: NSNumber(value: Double(todayExpenseMinor) / divisor)) ?? "0"
        return code + " " + text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label("Meowneys", systemImage: "wallet.pass.fill")
                    .foregroundStyle(Color(red: 0.0, green: 153.0 / 255.0, blue: 1.0))
                Text(t("今日支出", "Today's spending"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(expenseText)
                    .font(.title3)
                    .fontWeight(.bold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(isEnglish
                     ? "Pending: \(pendingCount)"
                     : "待確認 " + String(pendingCount) + " 筆")
                    .font(.caption)
                    .foregroundStyle(pendingCount > 0 ? .orange : .secondary)
                // Round18：金額欄標明貨幣——入嘅係顯示貨幣，
                // 傳去 iPhone 會用返嗰隻貨幣入帳，唔再寫死港幣。
                TextField(t("金額（\(currencyCode)）", "Amount (\(currencyCode))"),
                          text: $amountText)
                Button(t("快速記支出", "Quick expense")) {
                    sendExpense()
                }
                .disabled(isSending)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color(red: 0.0, green: 153.0 / 255.0, blue: 1.0))
                }
            }
            .padding()
        }
        .onAppear {
            WatchSessionHelper.shared.activate { expense, pending, hide, currency, english in
                todayExpenseMinor = expense
                pendingCount = pending
                hideBalances = hide
                displayCurrency = currency
                isEnglish = english
            }
        }
    }

    private func sendExpense() {
        // Round18：以前 Double(amountText) 直接 Int(amount * 100)——
        // 「inf」／超長數字會 crash、「1,000」同前後空格入唔到、
        // JPY／KRW 仲會乘多 100 倍再俾 phone 當港幣入帳。
        let cleaned = amountText
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let code = currencyCode
        let multiplier = (code == "JPY" || code == "KRW") ? 1.0 : 100.0
        guard let amount = Double(cleaned), amount.isFinite, amount > 0 else {
            message = t("入返金額先。", "Enter an amount first.")
            return
        }
        let scaled = (amount * multiplier).rounded()
        guard scaled.isFinite, scaled > 0, scaled <= 9_999_999_999 else {
            message = t("金額唔合理，檢查吓再入。", "That amount looks wrong — check and retry.")
            return
        }
        let amountMinor = Int(scaled)
        if lastAttemptID.isEmpty || lastAttemptMinor != amountMinor
            || lastAttemptCurrency != code {
            lastAttemptID = UUID().uuidString
            lastAttemptMinor = amountMinor
            lastAttemptCurrency = code
        }
        let attemptID = lastAttemptID
        isSending = true
        message = t("傳送中…", "Sending…")
        WatchSessionHelper.shared.sendExpense(
            amountMinor: amountMinor, currencyCode: code, expenseID: attemptID
        ) { result in
            isSending = false
            switch result {
            case .confirmed:
                lastAttemptID = ""
                // Round18：iPhone 回覆確認入咗待確認先清金額欄。
                message = t("已傳去 iPhone 待確認。", "Sent to iPhone for review.")
                amountText = ""
            case .queued:
                lastAttemptID = ""
                message = t("iPhone 暫時連唔到，已排隊傳送。",
                            "iPhone unreachable — queued to send.")
                amountText = ""
            case .failed:
                // 失敗保留金額俾用家重試，唔好扮成功。
                message = t("傳送失敗，金額保留咗，請再試。",
                            "Send failed — amount kept, please retry.")
            }
        }
    }
}

enum WatchSendResult {
    case confirmed
    case queued
    case failed
}

final class WatchSessionHelper: NSObject, WCSessionDelegate {
    static let shared = WatchSessionHelper()
    private var onUpdate: ((Int, Int, Bool, String, Bool) -> Void)? = nil

    func activate(onUpdate: @escaping (Int, Int, Bool, String, Bool) -> Void) {
        self.onUpdate = onUpdate
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        // Round18：session 一早啟動完嗰陣 activate() 唔會再觸發
        // activationDidComplete，畫面會停喺 0 直到下一次推送；
        // 即刻用最後收到嘅 context 更新一次。
        if WCSession.default.activationState == .activated {
            deliver(context: WCSession.default.receivedApplicationContext)
        }
    }

    func sendExpense(amountMinor: Int, currencyCode: String, expenseID: String,
                     completion: @escaping (WatchSendResult) -> Void) {
        // Round18：每筆俾個 ID，phone 用嚟防重——即時傳送失敗
        // 轉排隊、或者回覆唔見咗用家重撳，同一 ID 只入一次。
        let payload: [String: Any] = [
            "watchExpenseMinor": amountMinor,
            "watchCurrency": currencyCode,
            "watchMerchant": "Apple Watch",
            "watchExpenseID": expenseID
        ]
        guard WCSession.isSupported() else {
            DispatchQueue.main.async { completion(.failed) }
            return
        }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: { reply in
                DispatchQueue.main.async {
                    completion((reply["ok"] as? Bool) == true ? .confirmed : .failed)
                }
            }, errorHandler: { _ in
                // 即時傳送失敗就轉排隊（transferUserInfo 會持久保存，
                // iPhone 返嚟自動送），唔好直接唔見咗筆帳。
                WCSession.default.transferUserInfo(payload)
                DispatchQueue.main.async { completion(.queued) }
            })
        } else {
            WCSession.default.transferUserInfo(payload)
            DispatchQueue.main.async { completion(.queued) }
        }
    }

    private func deliver(context: [String: Any]) {
        var expense = context["widgetTodayExpenseMinor"] as? Int ?? 0
        // Round18：快照唔係今日就唔好將尋日支出當今日顯示
        // （同 widget／WidgetSnapshot.displayedTodayExpenseMinor 一致）。
        let snapshotDay = context["widgetSnapshotDay"] as? Double
        if let snapshotDay = snapshotDay, snapshotDay > 0,
           Calendar.current.isDate(Date(timeIntervalSince1970: snapshotDay),
                                   inSameDayAs: Date()) {
            // 今日快照，照用
        } else {
            expense = 0
        }
        let pending = max(0, context["widgetPendingCount"] as? Int ?? 0)
        let hide = context["widgetHideBalances"] as? Bool ?? false
        let currency = context["widgetDisplayCurrency"] as? String ?? "HKD"
        let english = (context["widgetLanguage"] as? String) == "en"
        DispatchQueue.main.async {
            self.onUpdate?(expense, pending, hide, currency, english)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        deliver(context: session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        deliver(context: applicationContext)
    }
}
