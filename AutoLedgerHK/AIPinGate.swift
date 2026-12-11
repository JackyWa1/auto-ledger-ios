import SwiftUI
import LocalAuthentication
import CryptoKit

// MARK: - v4.1.7 AI 密碼鎖
// AI 功能只得機主用：4–6 位數字 PIN，存 iOS Keychain，唔經 UserDefaults。
// 每次撳入 AI 頁都要重新入 PIN（唔設「前景期間解鎖一次有效」）；
// 退到背景會再上鎖；入錯 5 次鎖 1 分鐘；
// 唔記得 PIN 用 Face ID／電話密碼重置（只限機主）。
//
// v4.1.7 改版：PIN 預設寫入 App（因為個 IPA 會派俾幾個人裝，
// 收件人唔知密碼就用唔到 AI）。PIN 本身唔會出現喺 code 入面，
// 只存佢嘅 SHA-256 hash（加固定 salt）；設定頁改 PIN 嗰陣，
// 新 PIN 存喺每部機自己嘅 Keychain（覆蓋預設值，唔影響已經派出去嗰啲 IPA）。

enum AIPinStore {
    private static let service = "com.wong.autoledger.ai-pin"
    private static let account = "ai-pin"
    private static let attemptsKey = "aiPinFailedAttempts"
    private static let lockedUntilKey = "aiPinLockedUntil"

    /// 預設 PIN 嘅 SHA-256 hash（PIN + salt），唔係 PIN 本身。
    private static let presetSalt = "AutoLedger-AI-PIN-v1"
    private static let presetHash = "e683f56e58f16d7044666d0c260ddb335c48b176af40ad56803cf12f70001817"

    /// 每部機自己改過嘅 PIN（Keychain）；冇改過就用預設值。
    private static var keychainPin: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject? = nil
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        let pin = String(data: data, encoding: .utf8) ?? ""
        return pin.isEmpty ? nil : pin
    }

    /// 呢部機有冇改過自訂 PIN。
    static var hasOverride: Bool { keychainPin != nil }

    private static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func save(_ pin: String) {
        guard let data = pin.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            SecItemAdd(addQuery as CFDictionary, nil)
        }
        failedAttempts = 0
        lockedUntil = nil
    }

    /// 清除呢部機改過嘅自訂 PIN，回復用預設值。
    static func clearOverride() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        failedAttempts = 0
        lockedUntil = nil
    }

    static func isValid(pin: String) -> Bool {
        pin.count >= 4 && pin.count <= 6 && pin.allSatisfy({ $0.isNumber })
    }

    // MARK: - 入錯鎖定（5 次錯鎖 1 分鐘；計數同鎖定期限放 UserDefaults，唔係敏感資料）
    static var failedAttempts: Int {
        get { UserDefaults.standard.integer(forKey: attemptsKey) }
        set { UserDefaults.standard.set(newValue, forKey: attemptsKey) }
    }

    static var lockedUntil: Date? {
        get {
            let value = UserDefaults.standard.double(forKey: lockedUntilKey)
            return value > 0 ? Date(timeIntervalSince1970: value) : nil
        }
        set { UserDefaults.standard.set(newValue?.timeIntervalSince1970 ?? 0, forKey: lockedUntilKey) }
    }

    static var lockRemainingSeconds: Int {
        guard let until = lockedUntil else { return 0 }
        return max(0, Int(until.timeIntervalSinceNow.rounded(.up)))
    }

    static var isLocked: Bool { lockRemainingSeconds > 0 }

    /// 驗證 PIN。改過自訂 PIN 嗰陣對 Keychain；冇改過就對預設值嘅 hash。
    /// 啱就清計數回 true；錯就加計數，滿 5 次鎖 1 分鐘，回 false。
    static func verify(_ input: String) -> Bool {
        let matched: Bool
        if let override = keychainPin, !override.isEmpty {
            matched = (input == override)
        } else {
            matched = (sha256Hex(input + presetSalt) == presetHash)
        }
        if matched {
            failedAttempts = 0
            lockedUntil = nil
            return true
        }
        failedAttempts += 1
        if failedAttempts >= 5 {
            lockedUntil = Date().addingTimeInterval(60)
            failedAttempts = 0
        }
        return false
    }

    /// 唔記得 PIN：用 Face ID／電話密碼驗證機主身份，成功先清除自訂 PIN。
    /// 清除之後要重新設定新 PIN（存 Keychain），唔會自動回復用預設值入 AI 頁。
    static func resetWithBiometrics(completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError? = nil
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(false)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: AppLanguage.text("驗證機主身份以清除 AI 密碼", "Verify you are the device owner to clear the AI PIN")) { success, _ in
            DispatchQueue.main.async {
                if success { clearOverride() }
                completion(success)
            }
        }
    }
}

// MARK: - AI 解鎖狀態（只喺今次前景有效，唔持久化）
// 每次撳入 AI 頁、每次退到背景，都會重新上鎖。

final class AIPinGate: ObservableObject {
    static let shared = AIPinGate()
    @Published var unlocked = false
    private init() {}
    func lock() { unlocked = false }
    func unlock() { unlocked = true }
}

// MARK: - AI 上鎖畫面（AI 頁未解鎖嗰陣顯示）
struct AIPinLockView: View {
    var onEnterPin: () -> Void
    @AppStorage("appLanguage") private var appLanguage = "system"

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 56))
                .foregroundStyle(Theme.accent)
            Text(t("AI 功能已上鎖", "AI is locked"))
                .font(.headline)
                .foregroundStyle(.white)
            Text(t("請輸入 AI 密碼先可以用 AI 對話同洞察。", "Enter your AI PIN to use AI chat and insights."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            Button(t("輸入密碼", "Enter PIN")) {
                onEnterPin()
            }
            .font(.headline)
            .foregroundStyle(.black)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(Theme.accent)
            .clipShape(Capsule())
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - AI 密碼表單（入 PIN／設定 PIN）

enum AIPinSheet: Identifiable {
    case entry
    case setup

    var id: Int {
        switch self {
        case .entry: return 0
        case .setup: return 1
        }
    }
}

struct AIPinEntrySheet: View {
    var onUnlocked: () -> Void
    var onReset: () -> Void
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var pin = ""
    @State private var errorText = ""
    @State private var remaining = 0
    @State private var resetMessage = ""
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(t("輸入 4–6 位 AI 密碼", "Enter your 4–6 digit AI PIN"), text: $pin)
                        .keyboardType(.numberPad)
                        .disabled(AIPinStore.isLocked)
                    if AIPinStore.isLocked {
                        Text(t("已鎖定，請 \(remaining) 秒後再試。", "Locked. Try again in \(remaining) seconds."))
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                    } else if !errorText.isEmpty {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                    }
                }
                Section {
                    Button(t("解鎖", "Unlock")) {
                        submit()
                    }
                    .disabled(pin.isEmpty || AIPinStore.isLocked)
                    Button(t("唔記得密碼", "Forgot PIN")) {
                        AIPinStore.resetWithBiometrics { success in
                            if success {
                                resetMessage = t("舊密碼已清除，請重新設定。", "Old PIN cleared. Please set a new one.")
                                onReset()
                            } else {
                                errorText = t("驗證失敗，請再試。", "Verification failed. Please try again.")
                            }
                        }
                    }
                }
                if !resetMessage.isEmpty {
                    Text(resetMessage)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .navigationTitle(t("AI 密碼", "AI PIN"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                remaining = AIPinStore.lockRemainingSeconds
            }
            .onReceive(timer) { _ in
                remaining = AIPinStore.lockRemainingSeconds
            }
        }
    }

    private func submit() {
        if AIPinStore.verify(pin) {
            onUnlocked()
        } else if AIPinStore.isLocked {
            errorText = ""
            remaining = AIPinStore.lockRemainingSeconds
        } else {
            let left = max(0, 5 - AIPinStore.failedAttempts)
            errorText = t("密碼唔啱，仲有 \(left) 次機會。", "Wrong PIN. \(left) attempts left.")
        }
        pin = ""
    }
}

struct AIPinSetupSheet: View {
    var onDone: () -> Void
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var pin = ""
    @State private var confirm = ""
    @State private var errorText = ""

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(t("新密碼（4–6 位數字）", "New PIN (4–6 digits)"), text: $pin)
                        .keyboardType(.numberPad)
                    SecureField(t("再輸入一次確認", "Confirm your new PIN"), text: $confirm)
                        .keyboardType(.numberPad)
                    if !errorText.isEmpty {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                    }
                }
                Section {
                    Button(t("儲存密碼", "Save PIN")) {
                        save()
                    }
                    .disabled(pin.isEmpty || confirm.isEmpty)
                }
                Text(t("設定之後，每次入 AI 頁都要輸入密碼。密碼只存喺呢部機嘅 Keychain，唔會上傳。", "After setting it, you will need to enter the PIN every time you open the AI page. The PIN is stored only in this device's Keychain and is never uploaded."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .navigationTitle(t("設定 AI 密碼", "Set AI PIN"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func save() {
        guard AIPinStore.isValid(pin: pin) else {
            errorText = t("密碼要係 4–6 位數字。", "The PIN must be 4–6 digits.")
            return
        }
        guard pin == confirm else {
            errorText = t("兩次輸入唔一致，請再試。", "The two entries do not match. Please try again.")
            return
        }
        AIPinStore.save(pin)
        onDone()
    }
}

struct AIPinChangeSheet: View {
    var onDone: () -> Void
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var current = ""
    @State private var pin = ""
    @State private var confirm = ""
    @State private var errorText = ""

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(t("而家嘅密碼", "Current PIN"), text: $current)
                        .keyboardType(.numberPad)
                        .disabled(AIPinStore.isLocked)
                    SecureField(t("新密碼（4–6 位數字）", "New PIN (4–6 digits)"), text: $pin)
                        .keyboardType(.numberPad)
                        .disabled(AIPinStore.isLocked)
                    SecureField(t("再輸入一次確認", "Confirm your new PIN"), text: $confirm)
                        .keyboardType(.numberPad)
                        .disabled(AIPinStore.isLocked)
                    if AIPinStore.isLocked {
                        Text(t("已鎖定，請稍後再試。", "Locked. Please try again later."))
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                    } else if !errorText.isEmpty {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                    }
                }
                Section {
                    Button(t("儲存新密碼", "Save new PIN")) {
                        save()
                    }
                    .disabled(current.isEmpty || pin.isEmpty || confirm.isEmpty || AIPinStore.isLocked)
                }
            }
            .navigationTitle(t("更改 AI 密碼", "Change AI PIN"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func save() {
        guard AIPinStore.verify(current) else {
            if AIPinStore.isLocked {
                errorText = ""
            } else {
                let left = max(0, 5 - AIPinStore.failedAttempts)
                errorText = t("而家嘅密碼唔啱，仲有 \(left) 次機會。", "Current PIN is wrong. \(left) attempts left.")
            }
            return
        }
        guard AIPinStore.isValid(pin: pin) else {
            errorText = t("新密碼要係 4–6 位數字。", "The new PIN must be 4–6 digits.")
            return
        }
        guard pin == confirm else {
            errorText = t("兩次輸入唔一致，請再試。", "The two entries do not match. Please try again.")
            return
        }
        AIPinStore.save(pin)
        onDone()
    }
}
