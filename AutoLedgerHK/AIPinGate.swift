import SwiftUI
import CryptoKit

// MARK: - v4.1.8 Gemini 解鎖（固定 developer 密碼，入啱一次記住）
// 本機 AI 免費唔使密碼；密碼只係解鎖 Gemini 功能（雲端對話＋AI 自動分類）。
// 密碼固定，淨係 developer 知：冇得喺機上改、冇得重置——改密碼要 developer 出新 build。
// 密碼本身唔會出現喺 code 入面，只存佢嘅 SHA-256 hash（加固定 salt）。
// 解鎖狀態存 Keychain flag，入啱一次之後呢部機永遠記住。
// 舊版（v4.1.7）每部機自訂 PIN 嘅 Keychain override 一律忽略兼刪除。

enum AIPinStore {
    private static let service = "com.wong.autoledger.ai-pin"
    private static let legacyAccount = "ai-pin"
    private static let unlockedAccount = "gemini-unlocked"
    private static let attemptsKey = "aiPinFailedAttempts"
    private static let lockedUntilKey = "aiPinLockedUntil"

    /// 固定密碼嘅 SHA-256 hash（密碼 + salt），唔係密碼本身。
    private static let presetSalt = "AutoLedger-AI-PIN-v1"
    private static let presetHash = "e683f56e58f16d7044666d0c260ddb335c48b176af40ad56803cf12f70001817"

    private static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Keychain 解鎖 flag

    /// 刪走舊版自訂 PIN override（v4.1.8 起唔再認，只認固定密碼）。
    static func deleteLegacyOverride() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: legacyAccount
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// 呢部機係咪已經解鎖咗 Gemini（Keychain flag，記住 forever）。
    static var isGeminiUnlocked: Bool {
        deleteLegacyOverride()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: unlockedAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject? = nil
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return false }
        return String(data: data, encoding: .utf8) == "1"
    }

    /// 寫入解鎖 flag（入啱密碼之後呼叫，之後唔使再入）。
    static func markGeminiUnlocked() {
        deleteLegacyOverride()
        guard let data = "1".data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: unlockedAccount
        ]
        // Round14：解鎖 flag 只屬呢部機，唔跟加密備份搬去另一部機。
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    // MARK: - 入錯鎖定（5 次錯鎖 1 分鐘；計數同鎖定期限放 UserDefaults，唔係敏感資料）

    static var failedAttempts: Int {
        // Overnight round9：計數封喺 0...100——損壞 defaults
        // 寫負數嗰陣，以前要錯多好多次先鎖到；寫天文數字
        // 嗰陣 +1 仲可以溢出。
        get { min(max(UserDefaults.standard.integer(forKey: attemptsKey), 0), 100) }
        set {
            UserDefaults.standard.set(
                min(max(newValue, 0), 100), forKey: attemptsKey)
        }
    }

    static var lockedUntil: Date? {
        get {
            let value = UserDefaults.standard.double(forKey: lockedUntilKey)
            // NaN／inf／天文數字 epoch 當冇鎖定，唔好俾
            // lockRemainingSeconds 嘅 Int() 轉換 crash。
            guard value > 0, value.isFinite,
                  value < 253_402_300_800 else { return nil }
            // Overnight round25：鎖定本身只係 60 秒。lockedUntil
            // 遠過而家一小時以上（改過系統時間／損壞 defaults）
            // 以前顯示封頂 3600 秒但實際鎖到天荒地老，入啱
            // 密碼都解唔到。異常未來值當冇鎖定——改系統時間
            // 本身已經可以繞過 epoch 鎖定，唔會弱化保安。
            guard value <= Date().timeIntervalSince1970 + 3600 else {
                return nil
            }
            return Date(timeIntervalSince1970: value)
        }
        set { UserDefaults.standard.set(newValue?.timeIntervalSince1970 ?? 0, forKey: lockedUntilKey) }
    }

    static var lockRemainingSeconds: Int {
        guard let until = lockedUntil else { return 0 }
        // 鎖定本身只係 60 秒；剩餘秒數封頂一小時，異常
        // lockedUntil 唔可以令 Int() 溢出或者顯示天文數字。
        let remaining = until.timeIntervalSinceNow.rounded(.up)
        guard remaining.isFinite, remaining > 0 else { return 0 }
        return Int(min(remaining, 3600))
    }

    static var isLocked: Bool { lockRemainingSeconds > 0 }

    /// 驗證固定密碼（只對 baked hash）。啱就清計數回 true；
    /// 錯就加計數，滿 5 次鎖 1 分鐘，回 false。
    static func verify(_ input: String) -> Bool {
        // Round14：鎖定期內一律拒絕（唔再淨靠 UI disable），
        // 而且唔加計數，免得鎖定期被無限延長。
        guard !isLocked else { return false }
        // Round14：constant-time 比較，唔俾 timing 逐字估 hash。
        // Overnight round74：超長 input 唔成份 hash
        // （PIN pad 上限 6 位，>128 byte 永遠唔係啱密碼，
        // 照計一次失敗）；以前貼上幾 MB 文字逐次 hash。
        let candidateInput = input.utf8.count <= 128 ? input : ""
        let candidate = Array(sha256Hex(candidateInput + presetSalt).utf8)
        let expected = Array(presetHash.utf8)
        var diff: UInt8 = candidate.count == expected.count ? 0 : 1
        for index in 0 ..< min(candidate.count, expected.count) {
            diff |= candidate[index] ^ expected[index]
        }
        if diff == 0 {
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
}

// MARK: - Gemini 解鎖狀態（Keychain flag 持久化，唔再每次入頁上鎖）

final class AIPinGate: ObservableObject {
    static let shared = AIPinGate()
    @Published var unlocked: Bool
    private init() {
        unlocked = AIPinStore.isGeminiUnlocked
    }
    /// 入啱密碼之後呼叫：寫 Keychain flag，之後呢部機永遠記住。
    func unlock() {
        AIPinStore.markGeminiUnlocked()
        unlocked = true
    }
    /// 由 Keychain 重新讀解鎖狀態（例如設定頁解鎖完返 AI 頁）。
    func refresh() {
        unlocked = AIPinStore.isGeminiUnlocked
    }
}

// MARK: - Gemini 解鎖 PIN pad（AI 及私隱頁用，唔係彈窗）

struct GeminiUnlockPadView: View {
    var onUnlocked: () -> Void
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var pin = ""
    @State private var errorText = ""
    @State private var remaining = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(t("輸入 developer 密碼解鎖 Gemini\n入啱一次記住，以後唔使再入", "Enter the developer PIN to unlock Gemini\nEnter it once and this device will remember it"))
                .font(.subheadline)
                .foregroundStyle(Theme.heroCaption)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            dotsRow
            if AIPinStore.isLocked {
                Text(t("已鎖定，請 \(remaining) 秒後再試。", "Locked. Try again in \(remaining) seconds."))
                    .font(.caption)
                    .foregroundStyle(Theme.expense)
            } else if !errorText.isEmpty {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(Theme.expense)
            }
            padGrid
            Button {
                submit()
            } label: {
                Text(t("解鎖 Gemini", "Unlock Gemini"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(pin.isEmpty || AIPinStore.isLocked ? Theme.cardLight : Theme.accentFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(pin.isEmpty || AIPinStore.isLocked)
            Text(t("密碼固定，淨係 developer 知，冇得改冇得重置", "The PIN is fixed and known only to the developer. It cannot be changed or reset."))
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        // Round13：iPad 上 PIN pad 唔好拉到成千 pt 闊，封頂 420pt 置中；
        // 手機闊度未到上限，版面不變。
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
        .onAppear {
            remaining = AIPinStore.lockRemainingSeconds
        }
        .onReceive(timer) { _ in
            remaining = AIPinStore.lockRemainingSeconds
        }
    }

    private var dotsRow: some View {
        HStack(spacing: 12) {
            ForEach(0 ..< 6, id: \.self) { index in
                Circle()
                    .fill(index < pin.count ? Theme.accent : Color.clear)
                    .overlay(
                        Circle()
                            .stroke(Theme.accent, lineWidth: 1.5)
                    )
                    .frame(width: 12, height: 12)
            }
        }
        .padding(.vertical, 4)
        // Round16：圓點以前 VoiceOver 完全讀唔到入咗幾多位（唔讀內容，只讀位數）。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("已輸入 \(pin.count) 位，共 6 位", "\(pin.count) of 6 digits entered"))
    }

    private var padGrid: some View {
        VStack(spacing: 8) {
            padRow(["1", "2", "3"])
            padRow(["4", "5", "6"])
            padRow(["7", "8", "9"])
            HStack(spacing: 8) {
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 52)
                padKey("0")
                Button {
                    if !pin.isEmpty {
                        pin.removeLast()
                    }
                } label: {
                    Image(systemName: "delete.left")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.title3)
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.card)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Theme.border, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("刪除一位", "Delete digit"))
                .disabled(AIPinStore.isLocked)
            }
        }
    }

    private func padRow(_ keys: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(keys, id: \.self) { key in
                padKey(key)
            }
        }
    }

    private func padKey(_ key: String) -> some View {
        Button {
            if pin.count < 6 {
                pin += key
            }
        } label: {
            Text(key)
                .font(.title3)
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Theme.border, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(AIPinStore.isLocked)
    }

    private func submit() {
        if AIPinStore.verify(pin) {
            pin = ""
            errorText = ""
            onUnlocked()
        } else if AIPinStore.isLocked {
            errorText = ""
            remaining = AIPinStore.lockRemainingSeconds
            pin = ""
        } else {
            let left = max(0, 5 - AIPinStore.failedAttempts)
            errorText = UserFacingError.pinAttemptsMessage(left: left, code: appLanguage)
            pin = ""
        }
    }
}
