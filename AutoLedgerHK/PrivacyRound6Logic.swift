import Foundation

// MARK: - Round6 私隱／安全審核純邏輯
//
// 1. Widget 深連結（meowneys://summary|pending|categories|recent）
//    以前 app 冇註冊 URL scheme、亦冇 onOpenURL handler：撳 widget
//    可能開唔到 app，就算將來註冊咗 scheme，任何 app 都可以射
//    meowneys://<任意 host> 入嚟。呢度做白名單驗證：scheme 同
//    host 都要完全相符先接受，query／path／userinfo／port 一律
//    唔俾帶入嚟（深連結只可以揀頁，唔可以帶參數做其他嘢）。
// 2. App switcher 快照遮蓋：以前 ContentView 只喺 Face ID 鎖
//    開咗先遮 inactive 畫面；淨開「隱藏結餘」、冇開 Face ID 嗰陣，
//    switcher 快照照樣影到帳目頁（商戶名、分類、未遮嘅欄位）。
//    遮蓋條件擴到 hideBalances；實作喺 AutoLedgerHKApp 頂層
//    overlay，唔掂 ContentView 既有鎖定邏輯。

enum DeepLinkPolicy {
    /// Widget 會射出嘅目的地（同 AutoLedgerWidget deepLink 一致）。
    static let allowedHosts: Set<String> = ["summary", "pending", "categories", "recent"]

    /// 驗證深連結，合格先回目的地 host，唔合格回 nil（靜靜忽略，
    /// 唔彈 error、唔做任何動作）。
    static func destination(for url: URL) -> String? {
        guard url.scheme?.lowercased() == "meowneys" else { return nil }
        // 唔俾帶 userinfo／port／query／fragment，path 只可以係空或「/」：
        // 目的地淨係 host 本身，杜絕 meowneys://pending?x=… 之類夾帶。
        guard url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil else { return nil }
        let path = url.path
        guard path.isEmpty || path == "/" else { return nil }
        guard let host = url.host?.lowercased(),
              allowedHosts.contains(host) else { return nil }
        return host
    }

    /// 目的地對應主 tab（ContentView：0 帳目、1 統計、2 AI、
    /// 3 戶口、4 設定）。summary／categories 去統計頁，
    /// pending／recent 去帳目頁；唔合格目的地回 nil。
    static func tabIndex(for destination: String) -> Int? {
        switch destination {
        case "summary", "categories":
            return 1
        case "pending", "recent":
            return 0
        default:
            return nil
        }
    }

    /// pending 目的地要喺帳目頁開埋待確認列表。
    static func opensPendingList(for destination: String) -> Bool {
        destination == "pending"
    }
}

enum PrivacyCoverPolicy {
    /// inactive／background 嗰陣要唔要遮住畫面（app switcher 快照）。
    /// Face ID 鎖開咗要遮（原有行為）；隱藏結餘開咗都要遮——用戶
    /// 明確唔想俾人睇到金額，快照唔可以成為後門。
    static func shouldCover(faceIDEnabled: Bool,
                            hideBalances: Bool,
                            isInactiveOrBackground: Bool) -> Bool {
        isInactiveOrBackground && (faceIDEnabled || hideBalances)
    }
}
