import Foundation

// MARK: - Round6 私隱／安全審核純邏輯
//
// 1. Widget 深連結（meowneys://summary|pending|categories|recent|smartcheck）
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
    /// Widget 會射出嘅目的地（同 AutoLedgerWidget deepLink 一致）；
    /// "accounts" 淨係通知（卡提醒）用，widget 唔會射。
    static let allowedHosts: Set<String> = [
        "summary", "pending", "categories", "recent", "accounts", "smartcheck"
    ]

    /// Round31：深連結／widget 記帳旗嘅有效期。以前目的地同
    /// widgetOpenAdd 冇時間戳：鎖定緊撳 widget、之後放棄解鎖，
    /// 第二日正常開 app 都會無啦啦跳頁／彈記帳 sheet。15 分鐘
    /// 足夠解鎖＋睇引導頁；冇時間戳（舊版留低）當過期，唔跳。
    /// 容許 60 秒時鐘偏差（裝置改時間唔好即刻失效）。
    static let freshnessWindow: TimeInterval = 900

    static func isFresh(storedAt: TimeInterval, now: Date = Date()) -> Bool {
        guard storedAt > 0 else { return false }
        let age = now.timeIntervalSince1970 - storedAt
        return age >= -60 && age <= freshnessWindow
    }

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
              allowedHosts.contains(host) || LedgerSwipePage(route: host) != nil else { return nil }
        return host
    }

    /// 目的地對應主 tab（ContentView：0 帳目、1 統計、2 AI、
    /// 3 戶口、4 設定）。summary／categories 去統計頁，
    /// pending／recent 去帳目頁；唔合格目的地回 nil。
    static func tabIndex(for destination: String) -> Int? {
        // Round71 fuzz4：目的地變體（" Pending "／全形，損壞
        // defaults／舊版寫入）同 notificationDestination 同一
        // 把尺——以前呢度 exact 對唔上回 nil，ContentView
        // 消費嗰陣成個目的地靜靜丟棄，撳通知冇反應。
        switch normalizedToken(destination) {
        case "summary", "categories":
            return 1
        // Round140："ledger" 係 app 內部目的地（widget
        // ＋記帳切返帳目 tab 用），唔入 allowedHosts——
        // 外部 meowneys://ledger 同通知 userInfo 照舊拒，
        // 唔俾其他 app 射入嚟跳頁。
        case "pending", "recent", "ledger", "smartcheck":
            return 0
        case "accounts":
            return 3
        case "warranty":
            return 4
        default:
            return nil
        }
    }

    /// pending 目的地要喺帳目頁開埋待確認列表。
    static func opensPendingList(for destination: String) -> Bool {
        normalizedToken(destination) == "pending"
    }

    /// Round31：summary／categories 講緊今個月，統計頁要返
    /// 今個月＋月粒度＋支出方向——以前淨係切 tab，用家之前
    /// 睇緊舊月份／收入方向，撳 widget 落去見到嘅數同 widget
    /// 完全對唔上，以為 widget 計錯。
    static func resetsStats(for destination: String) -> Bool {
        let normalized = normalizedToken(destination)
        return normalized == "summary" || normalized == "categories"
    }

    /// Round31：recent 講緊最近交易，帳目頁要返今個月每日
    /// 列表（清搜尋），唔好停喺舊月份／搜尋結果。
    static func resetsLedger(for destination: String) -> Bool {
        normalizedToken(destination) == "recent"
    }

    /// Round31：撳通知去邊。以前 delegate 冇 didReceive，
    /// 撳「已記錄待確認」淨係開 app 停喺上次嗰頁，唔開待確認
    /// 列表。userInfo 目的地（新通知寫入）優先，冇就按
    /// identifier 前綴推斷（更新前已送達嘅舊通知都去得啱）；
    /// 測試通知唔跳頁。回傳一律白名單內目的地或者 nil。
    /// Round55 fuzz3：目的地／identifier 變體正規化（剝不可見
    /// 格式字元＋全形摺疊＋trim＋小寫，同 round51／52 其他
    /// raw 值同一把尺）。以前 userInfo 寫 " Pending "／
    /// "ＰＥＮＤＩＮＧ" 認唔到跌返 identifier 推斷（可能去錯
    /// 頁），哨兵 " none " 更加繞過 round43 嘅「唔跳」約定
    /// 照跳去待確認；" capture-test "／"CAPTURE-TEST" 亦
    /// 繞過測試通知唔跳頁。identifier 只用嚟對前綴，摺疊
    /// 唔影響 fingerprint 本身嘅身份用途。
    static func normalizedToken(_ value: String) -> String {
        // Round95 fuzz6：內部空白（NBSP／thin space 夾喺
        // "capture\u{00A0}-…"／"pend\u{00A0}ing" 中間）以前
        // trim 唔走，前綴／目的地對唔上——撳通知冇反應、
        // 前景分開關同金額通知清理一齊漏。呢啲 token／
        // identifier 前綴本身唔會有空白，一律剝走（同
        // CurrencyMinorUnits.normalizedCode 一把尺）。
        String(String.UnicodeScalarView(
            LedgerSearch.strippingInvisibleFormatCharacters(value)
                .folding(options: [.widthInsensitive], locale: nil)
                .unicodeScalars.filter {
                    !CharacterSet.whitespacesAndNewlines.contains($0)
                }))
            .lowercased()
    }

    static func notificationDestination(
        identifier: String, userInfoDestination: String?
    ) -> String? {
        // Round43 fuzz：測試通知永遠唔跳頁——就算 userInfo
        // 誤寫咗目的地都唔跟；明確指定 "none"（失敗 toast
        // 嘅哨兵值，同 resolvedDestination 同一約定）係
        // 「唔跳」，唔可以跌返去 identifier 推斷跳頁。
        // Round55 fuzz3：兩邊都先正規化先比較（見上）。
        let normalizedIdentifier = normalizedToken(identifier)
        if normalizedIdentifier == "capture-test" { return nil }
        if let userInfoDestination {
            let normalized = normalizedToken(userInfoDestination)
            if normalized == "none" { return nil }
            if allowedHosts.contains(normalized) {
                return normalized
            }
        }
        // App-generated reminders only. Keep external URL hosts unchanged.
        if normalizedIdentifier.hasPrefix(ReceiptWarranty.prefix),
           UUID(uuidString: String(normalizedIdentifier.dropFirst(ReceiptWarranty.prefix.count))) != nil {
            return "warranty"
        }
        if normalizedIdentifier.hasPrefix("capture-") { return "pending" }
        if normalizedIdentifier.hasPrefix("record-success-") { return "recent" }
        if normalizedIdentifier.hasPrefix("anomaly-") { return "recent" }
        if normalizedIdentifier.hasPrefix("budgetalerted-") { return "summary" }
        if normalizedIdentifier.hasPrefix("card-due-")
            || normalizedIdentifier.hasPrefix("card-statement-") {
            return "accounts"
        }
        return nil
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
