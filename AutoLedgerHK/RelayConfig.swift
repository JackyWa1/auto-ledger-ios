import Foundation

// MARK: - v4.1.7 Gemini 轉發設定
// 轉發網址同 shared secret 唔會明文寫喺 code 入面：用 XOR + base64 混淆，
// 執行嗰陣先解返出嚟。呢個係防普通人拆開 IPA 直接睇到；
// 真正嘅關口係 Worker 嗰邊認 X-Relay-Secret，攞到條 URL 都用唔到。
// 絕對唔好將解出嚟嘅值寫入 log。

enum RelayConfig {
    private static let urlBlob = "zdHR1dafiorCwMjMy8yI18DJxNyLz8TGztyUnJaXkIvSytfOwNfWi8HA0w=="
    private static let urlKey: UInt8 = 0xA5
    private static let secretBlob = "CWgNZmZfbUx9bn1PRgp1THtdaVJ3Zmh9CkZ3BFlXRX8="
    private static let secretKey: UInt8 = 0x3C

    private static func decode(_ blob: String, key: UInt8) -> String? {
        guard let data = Data(base64Encoded: blob) else { return nil }
        let bytes = data.map { $0 ^ key }
        return String(bytes: bytes, encoding: .utf8)
    }

    /// Cloudflare Worker 轉發網址（已鎖定新加坡出口）。
    static var relayURL: URL? {
        guard let text = decode(urlBlob, key: urlKey) else { return nil }
        return URL(string: text)
    }

    /// Worker 驗證用嘅 shared secret，經 X-Relay-Secret header 傳送。
    static var relaySecret: String? {
        decode(secretBlob, key: secretKey)
    }
}
