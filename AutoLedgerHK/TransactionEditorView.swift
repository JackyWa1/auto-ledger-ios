import SwiftUI
import SwiftData
import PhotosUI
import UIKit

// MARK: - 標籤儲存（LedgerTransaction 數據層未有 tags 欄位，
// 用 UserDefaults sidecar：allTags 存全部標籤，transactionTags 以 fingerprint 做 key，
// 唔改 model 欄位定義。日後數據層加咗 tags 欄位，可以直接改用佢。）

enum TagStore {
    /// Overnight round11：標籤身份同搜尋／篩選同一套 folding
    /// （大小寫／全形／重音唔分，頭尾空白同開頭「#」唔算）。
    /// 以前寫入／刪除用 exact 相等：allTags 可以同時有
    /// 「Travel」同「travel」、「#旅行」同「旅行」，管理頁刪
    /// 一個另一個照出喺建議同篩選入面，計數又同篩選對唔上。
    static func cleanedTag(_ raw: String) -> String {
        var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while tag.hasPrefix("#") || tag.hasPrefix("＃") {
            tag = String(tag.dropFirst())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Overnight round26：內部連續空白／全形空格壓做一個空格，
        // 同戶口／帳本身份一致——「business  trip」同
        // 「business trip」以前係兩個標籤，篩選揀一個漏另一個。
        let collapsed = tag.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        // Overnight round52：淨不可見字元嘅標籤當冇標籤——以前
        // 會變一個睇唔到嘅 chip，身份仲同其他不可見標籤撞埋。
        // 有實質內容就原樣保留（emoji ZWJ 唔剝）。
        if LedgerSearch.strippingInvisibleFormatCharacters(collapsed)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ""
        }
        // Overnight round61 fuzz3：標籤名封頂 100 字（同備份
        // 還原 allTags 每項封 100 字一致）——以前交易標籤可以
        // 幾千字，allTags 還原嗰邊截到 100 字、交易嗰邊冇截，
        // 篩選選項同交易標籤身份對唔上；貼上成段文字做標籤
        // 仲會塞爆建議 chips。同一把尺截，兩邊身份一致。
        return String(collapsed.prefix(100))
    }

    /// 清洗＋按身份去重（保留第一次寫法同次序），空標籤剔走。
    static func cleanedTags(_ tags: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in tags {
            let tag = cleanedTag(raw)
            if !tag.isEmpty
                && seen.insert(LedgerSearch.normalized(tag)).inserted {
                result.append(tag)
            }
        }
        return result
    }

    static func sameTag(_ lhs: String, _ rhs: String) -> Bool {
        LedgerSearch.equal(cleanedTag(lhs), cleanedTag(rhs))
            && !cleanedTag(lhs).isEmpty
    }

    static var allTags: [String] {
        // 讀嗰陣清洗：舊數據／還原帶嚟嘅重複變體唔好令
        // 建議 chips 同管理頁 ForEach 出重複 id。
        get {
            cleanedTags(
                UserDefaults.standard.stringArray(forKey: "allTags") ?? [])
        }
        set { UserDefaults.standard.set(newValue, forKey: "allTags") }
    }

    // Round14：解碼快取（以原始 Data 驗證，外部直接寫 UserDefaults
    // 都唔會讀到舊值）。以前 tags(for:) 每行都 decode 成個 map——
    // 列表每行、搜尋／標籤篩選每筆都中一次，5000 筆 × 成個 map
    // 係 O(N × tags) 嘅隱形 O(N²)。
    private static let mapCacheLock = NSLock()
    // Round15：mapCacheLock 守住，標 nonisolated(unsafe) 俾 Swift 6
    // concurrency checking 唔好當佢係唔安全嘅 static mutable state。
    private nonisolated(unsafe) static var mapCache: (data: Data, value: [String: [String]])? = nil

    private static var map: [String: [String]] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "transactionTags") else {
                mapCacheLock.lock()
                mapCache = nil
                mapCacheLock.unlock()
                return [:]
            }
            mapCacheLock.lock()
            if let cached = mapCache, cached.data == data {
                let value = cached.value
                mapCacheLock.unlock()
                return value
            }
            mapCacheLock.unlock()
            let decoded = (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
            mapCacheLock.lock()
            mapCache = (data: data, value: decoded)
            mapCacheLock.unlock()
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "transactionTags")
                mapCacheLock.lock()
                mapCache = (data: data, value: newValue)
                mapCacheLock.unlock()
            }
        }
    }

    /// Overnight round12：重置資料嗰陣清走標籤 map 解碼快取
    /// （同 FeatureStore.clearLoadCache 同一理由：唔留已刪
    /// 數據嘅記憶體副本）。
    static func clearMapCache() {
        mapCacheLock.lock()
        mapCache = nil
        mapCacheLock.unlock()
    }

    /// Round8：標籤輸入正規化。以前只切半形逗號、唔剝「#」——
    /// 打「#旅行，日本、美食」會變一個叫「#旅行，日本、美食」嘅標籤，
    /// 顯示嗰陣仲加多個「#」變「##」。分隔符同 AA 名單一致：
    /// , ，、; ；換行；去重唔分大小寫，保留第一次寫法。
    static func normalizedTags(from input: String, existing: [String] = []) -> [String] {
        // Overnight round11：existing 同新輸入同一套清洗／身份
        // 去重（以前 existing 唔剝「#」、去重只 lowercased，
        // 「Ｔravel」同「Travel」會變兩個標籤）。
        var result = cleanedTags(existing)
        // Overnight round26：tab 都係分隔符（試算表貼上常見），
        // 以前成串「旅行\t日本」變一個標籤。
        // Overnight round63：斜線／直線／中點都係標籤分隔符
        // （「旅行/日本」以前變一個標籤）。
        let parts = input.components(separatedBy: CharacterSet(
            charactersIn: ",，、;；/／|｜・\n\t"))
        for tag in cleanedTags(parts)
        where !result.contains(where: { sameTag($0, tag) }) {
            result.append(tag)
        }
        // Overnight round61 fuzz3：每筆交易標籤封頂 100 個
        // （同 CSV／備份 decodeTags 一致）——編輯頁貼上幾千
        // 個標籤以前全入 sidecar＋allTags，之後每次開編輯頁
        // 建議篩選、帳目頁標籤選項逐個 folding 卡死。
        return Array(result.prefix(100))
    }

    static func tags(for transaction: LedgerTransaction) -> [String] {
        // 讀嗰陣清洗（還原 sidecar 可以帶重複／「#」前綴／空字串）。
        cleanedTags(map[transaction.fingerprint] ?? [])
    }

    /// Round136 效能：成份標籤 sidecar 讀一次俾批量路徑
    /// （篩選選項／搜尋 tagsFor 逐筆 call tags(for:) 嗰陣，
    /// map getter 每次都要同 defaults 原始 Data 做 memcmp
    /// 驗證快取——sidecar 有幾 MB、交易 50k 筆就係
    /// O(筆數 × sidecar 大小)）。snapshot 之後逐筆查
    /// dict＋清洗，結果同 tags(for:) 完全一致。
    static var snapshotMap: [String: [String]] { map }

    static func tags(
        for transaction: LedgerTransaction,
        in snapshot: [String: [String]]
    ) -> [String] {
        cleanedTags(snapshot[transaction.fingerprint] ?? [])
    }

    static func setTags(_ tags: [String], for transaction: LedgerTransaction) {
        // Overnight round61 fuzz3：同 normalizedTags／
        // decodeTags 一致封頂 100 個；allTags 封頂 10000
        // （同 applyRestoredTags 一致），交易標籤照存，
        // 只係唔再入建議清單。
        let cleaned = Array(cleanedTags(tags).prefix(100))
        var current = map
        if cleaned.isEmpty {
            current.removeValue(forKey: transaction.fingerprint)
        } else {
            current[transaction.fingerprint] = cleaned
        }
        map = current
        var all = allTags
        for tag in cleaned
        where all.count < 10_000
            && !all.contains(where: { sameTag($0, tag) }) {
            all.append(tag)
        }
        allTags = all
    }

    /// 管理頁刪標籤：一次過更新 map（以前逐筆 setTags 重寫成個
    /// map，O(N × map)），而且按身份刪——變體寫法一齊走，唔好
    /// 刪完仲喺建議／篩選選項度出現。allTags 同步剔走。
    static func deleteTag(_ tag: String, fingerprints: [String]) {
        let target = cleanedTag(tag)
        guard !target.isEmpty else { return }
        var current = map
        // Overnight round39：caller 只傳未入垃圾桶嘅交易指紋，
        // 垃圾桶入面／孤兒指紋嘅標籤以前刪唔走，還原交易或者
        // 備份 mergedTags 之後標籤又返嚟，同「由全部交易剔走」
        // 文案唔符。map 入面所有指紋一齊清。
        for fingerprint in Set(fingerprints).union(current.keys) {
            guard let existing = current[fingerprint] else { continue }
            let kept = cleanedTags(existing)
                .filter { !sameTag($0, target) }
            if kept.isEmpty {
                current.removeValue(forKey: fingerprint)
            } else {
                current[fingerprint] = kept
            }
        }
        map = current
        allTags = allTags.filter { !sameTag($0, target) }
    }

    /// Overnight round39：由 model tags 欄（JSON array 或者舊逗號
    /// 分隔）剔走一個標籤，剩低重新編碼。標籤管理刪除以前只清
    /// sidecar，model 欄嗰份喺備份 mergedTags 度復活。
    static func removingTag(_ tag: String, fromModelTags text: String) -> String {
        let kept = BackupHelper.decodeTags(text)
            .filter { !sameTag($0, tag) }
        return BackupHelper.encodeTags(kept)
    }

    /// Round135：標籤改名。以前管理頁只有刪除——打錯名要逐筆
    /// 編輯改，或者刪走再逐筆加返。按身份改（變體寫法一齊改）、
    /// map 所有指紋包垃圾桶／孤兒（同 deleteTag 一把尺，還原
    /// 唔帶返舊名）；改做已有標籤名即係合併，逐筆 cleanedTags
    /// 去重唔會出兩個。回傳清洗後新名，空名回 nil 唔改。
    @discardableResult
    static func renameTag(_ tag: String, to newName: String,
                          fingerprints: [String]) -> String? {
        let target = cleanedTag(tag)
        let renamed = cleanedTag(newName)
        guard !target.isEmpty, !renamed.isEmpty else { return nil }
        var current = map
        for fingerprint in Set(fingerprints).union(current.keys) {
            guard let existing = current[fingerprint] else { continue }
            let updated = cleanedTags(existing.map {
                sameTag($0, target) ? renamed : $0
            })
            if updated.isEmpty {
                current.removeValue(forKey: fingerprint)
            } else {
                current[fingerprint] = updated
            }
        }
        map = current
        allTags = cleanedTags(allTags.map {
            sameTag($0, target) ? renamed : $0
        })
        return renamed
    }

    /// Round135：model tags 欄嗰份一齊改名（同 removingTag
    /// 同一理由：淨改 sidecar，備份 mergedTags 會帶返舊名）。
    static func renamingTag(_ tag: String, to newName: String,
                            inModelTags text: String) -> String {
        let renamed = cleanedTag(newName)
        guard !renamed.isEmpty else { return text }
        let updated = BackupHelper.decodeTags(text).map {
            sameTag($0, tag) ? renamed : $0
        }
        return BackupHelper.encodeTags(updated)
    }

    static func removeTags(for transaction: LedgerTransaction) {
        var current = map
        current.removeValue(forKey: transaction.fingerprint)
        map = current
    }

    /// 覆寫還原批量清走指定指紋嘅標籤（之後 applyRestoredTags
    /// 寫入備份標籤，合共即係取代而唔係 union）。一次過寫 map，
    /// 唔逐筆 removeTags 重寫成個 map。
    static func clearTags(forFingerprints fingerprints: Set<String>) {
        guard !fingerprints.isEmpty else { return }
        var current = map
        for fingerprint in fingerprints {
            current.removeValue(forKey: fingerprint)
        }
        map = current
    }

    /// Round23：備份還原批量寫入標籤。UI 標籤存喺呢個 sidecar
    /// （transactionTags），唔係 LedgerTransaction.tags 欄——以前
    /// 備份只匯出後者（通常係空），還原完標籤全部唔見晒。
    /// 一次過寫 map，唔逐筆 setTags（嗰個每次重寫成個 map，
    /// 大帳本還原會變 O(N²)）。標籤只做 union：覆寫還原都唔刪
    /// 備份以外交易嘅標籤（覆寫本身都唔刪交易，一致）。
    static func applyRestoredTags(_ restored: [String: [String]],
                                  extraAllTags: [String]) {
        var current = map
        var all = allTags
        // Overnight round46：身份 Set 查表，唔好逐個標籤
        // 線性掃 allTags——損壞備份帶幾萬個標籤嗰陣係
        // O(n²) 卡死還原。allTags 本身封頂 10000。
        var allIdentities = Set(all.map {
            LedgerSearch.normalized(cleanedTag($0))
        })
        func appendToAll(_ tag: String) {
            guard all.count < 10_000,
                  allIdentities.insert(
                      LedgerSearch.normalized(cleanedTag(tag))).inserted
            else { return }
            all.append(tag)
        }
        for tag in cleanedTags(extraAllTags) {
            appendToAll(tag)
        }
        for (fingerprint, tags) in restored {
            // Overnight round11：union 按身份去重＋清洗，備份入面
            // 「#旅行」／「travel」變體唔好同現有標籤疊成兩個。
            let merged = cleanedTags(
                (current[fingerprint] ?? []) + tags)
            if !merged.isEmpty {
                current[fingerprint] = merged
            }
            for tag in merged {
                appendToAll(tag)
            }
        }
        map = current
        allTags = all
    }
}

// MARK: - 收據相片儲存（舊版 UserDefaults sidecar，只保留讀取／清除
// 做遷移：新相一律縮圖後存 LedgerTransaction.receiptPhotoData。
// 以前編輯頁存原圖入 UserDefaults，ProRAW 幾十 MB 塞爆 defaults，
// 見圖入帳貼嘅相（model 欄位）喺編輯頁又睇唔到。）

enum ReceiptStore {
    private static func key(for fingerprint: String) -> String {
        "receiptPhoto-" + fingerprint
    }

    static func data(for transaction: LedgerTransaction) -> Data? {
        UserDefaults.standard.data(forKey: key(for: transaction.fingerprint))
    }

    static func save(_ data: Data, for transaction: LedgerTransaction) {
        UserDefaults.standard.set(data, forKey: key(for: transaction.fingerprint))
    }

    static func remove(for transaction: LedgerTransaction) {
        remove(fingerprint: transaction.fingerprint)
    }

    static func remove(fingerprint: String) {
        UserDefaults.standard.removeObject(forKey: key(for: fingerprint))
    }

    /// Overnight round52：舊 sidecar／損壞備份帶嚟嘅收據相
    /// 清洗——解唔到圖嘅 data 以前照存 model 欄，編輯頁
    /// receiptImage 係 nil 就冇移除掣，壞相永遠清唔走；
    /// 超 byte 政策上限嘅原圖（舊版存原圖入 defaults）重新
    /// 縮圖先保留，縮唔到就丟棄，唔好違反儲存政策傳落去。
    static func sanitizedReceiptData(_ data: Data?) -> Data? {
        guard let data, !data.isEmpty,
              let image = UIImage(data: data) else { return nil }
        if CaptureImagePolicy.isAcceptableByteCount(data.count) {
            return data
        }
        return ReceiptImageProcessor.jpegData(from: image)
    }
}

// MARK: - 新增 / 編輯交易

struct TransactionEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    // v4.1.7：功能開關——標籤／每日備註關咗就唔顯示對應輸入欄（資料唔受影響）。
    @AppStorage("featureTagsEnabled") private var featureTagsEnabled = true
    @AppStorage("featureDailyNotesEnabled") private var featureDailyNotesEnabled = true
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var allTransactions: [LedgerTransaction]

    var transaction: LedgerTransaction?

    @State private var direction: TransactionDirection
    @State private var date: Date
    @State private var amountText: String
    @State private var currencyCode: String
    @State private var category: ExpenseCategory
    @State private var accountName: String
    @State private var ledgerName: String
    @State private var merchant: String
    @State private var note: String
    @State private var showingCategoryGrid = false
    @State private var customCategoryName = ""
    @State private var showingDeleteConfirm = false
    @State private var showingSplit = false
    @State private var tags: [String]
    @State private var tagInput = ""
    @State private var destinationAccount: String
    @State private var receiptItem: PhotosPickerItem? = nil
    @State private var receiptImage: UIImage? = nil
    @State private var receiptData: Data? = nil
    @State private var receiptError = ""
    @State private var receiptLoadGeneration = 0
    // Overnight round39：收據相 load 緊嗰陣唔俾儲存——以前揀完相
    // 即撳儲存會存舊相／冇相，load 完先 set state 落已收起嘅頁，
    // 用戶以為貼咗相其實冇。
    @State private var receiptLoading = false
    // Round21：儲存失敗訊息（以前 try? 吞咗照 dismiss，扮儲存咗）。
    @State private var saveError = ""

    private let currencies = ["HKD", "USD", "JPY", "KRW", "THB", "TWD", "CNY", "EUR", "GBP"]
    private let presetAccounts = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]

    init(transaction: LedgerTransaction?) {
        self.transaction = transaction
        if let transaction = transaction {
            _direction = State(initialValue: transaction.direction)
            _date = State(initialValue: transaction.createdAt)
            _amountText = State(initialValue: Self.amountText(transaction))
            // Overnight round94 fuzz5：匯入貨幣代碼寫法變體
            // （「hkd／ HKD ／ＨＫＤ」）以前原樣做 picker
            // selection，同清單 HKD 唔同身份出多一行、儲存
            // 寫返變體。入編輯頁先正規化，空值當 HKD。
            let normalizedCurrency = CurrencyMinorUnits
                .normalizedCode(transaction.currencyCode)
            _currencyCode = State(
                initialValue: normalizedCurrency.isEmpty
                    ? "HKD" : normalizedCurrency)
            _category = State(initialValue: transaction.category)
            _accountName = State(initialValue: transaction.accountName)
            _ledgerName = State(initialValue: FeatureStore.normalizedLedgerName(transaction.ledgerName).isEmpty ? FeatureStore.currentLedger : FeatureStore.normalizedLedgerName(transaction.ledgerName))
            _merchant = State(initialValue: transaction.merchant)
            // 轉賬嘅轉入戶口正式存喺 transaction.destinationAccount；
            // 舊資料如果係空，先試下由 note 開頭「轉入：XXX」parse 返出嚟做一次過渡。
            let draft = TransactionImporter.SubscriptionNote(transaction.note).editable
            if transaction.destinationAccount.isEmpty {
                let parsedNote = Self.parseDestination(from: draft)
                _note = State(initialValue: parsedNote.note)
                _destinationAccount = State(initialValue: parsedNote.destination)
            } else {
                _note = State(initialValue: draft)
                _destinationAccount = State(initialValue: transaction.destinationAccount)
            }
            _customCategoryName = State(initialValue: LedgerSearch.normalizedCustomCategoryName(transaction.customCategoryName))
            // Overnight round39：匯入／舊數據嘅標籤可能只喺
            // transaction.tags 欄（sidecar 冇），以前編輯頁顯示
            // 冇標籤，刪唔到之餘備份 mergedTags 仲會帶返出嚟。
            // 同備份匯出同一套 union 顯示，儲存嗰陣清 model 欄。
            _tags = State(initialValue: BackupHelper.mergedTags(for: transaction))
            // model 欄位（見圖入帳貼嘅相）優先，舊 UserDefaults 後備。
            let storedReceipt = ReceiptStore.sanitizedReceiptData(
                transaction.receiptPhotoData
                    ?? ReceiptStore.data(for: transaction))
            _receiptData = State(initialValue: storedReceipt)
            _receiptImage = State(initialValue: storedReceipt.flatMap { UIImage(data: $0) })
        } else {
            _direction = State(initialValue: .expense)
            _date = State(initialValue: Date())
            _amountText = State(initialValue: "")
            _currencyCode = State(initialValue: "HKD")
            _category = State(initialValue: .other)
            // Round123 fuzz：現金隱藏咗嗰陣新交易唔好照預設
            // 入現金（入完戶口頁／淨資產唔見）；揀第一個
            // 未隱藏 preset。編輯現有交易照用原戶口。
            _accountName = State(
                initialValue: AccountBalanceCalculator
                    .defaultAccountName())
            _ledgerName = State(initialValue: FeatureStore.currentLedger)
            _merchant = State(initialValue: "")
            _note = State(initialValue: "")
            _tags = State(initialValue: [])
            _destinationAccount = State(initialValue: "")
            _receiptData = State(initialValue: nil)
            _receiptImage = State(initialValue: nil)
        }
    }

    /// Round16：自訂分類名正規化（trim、全空格當冇）＋顯示名。
    /// 以前全空格自訂名令分類行／VoiceOver 讀空白、picker 出
    /// 「（已刪除分類）   」、冇填商戶嗰陣商戶名變全空格、
    /// 學習規則俾 learn() 成條丟棄、儲存仲原樣寫返入庫。
    private var normalizedCustomCategoryName: String {
        LedgerSearch.normalizedCustomCategoryName(customCategoryName)
    }

    private var displayedCategoryName: String {
        LedgerSearch.displayedCategory(
            customCategoryName: customCategoryName,
            categoryRaw: category.rawValue)
    }

    // note 開頭「轉入：XXX」拆做（轉入戶口，剩低備註），「・」係分隔符。
    static func parseDestination(from note: String) -> (destination: String, note: String) {
        // Overnight round52：半形冒號「轉入:現金」同目的地前後
        // 空格（「轉入： 現金 ・備註」）以前 parse 唔到／目的地
        // 帶空格，picker 對唔上 tag、儲存寫入帶空格戶口名。
        // Overnight round63：開頭空格、簡體「转入：」、長寫法
        // 「轉入戶口：」同；／換行分隔以前都 parse 唔到，
        // 目的地留喺備註、轉入戶口變空，結餘計錯戶口。
        let trimmedNote = note.trimmingCharacters(
            in: .whitespacesAndNewlines)
        let prefixes = ["轉入戶口：", "轉入戶口:", "轉入帳戶：", "轉入帳戶:",
                        "轉入賬戶：", "轉入賬戶:", "转入账户：", "转入账户:",
                        "轉入：", "轉入:", "转入：", "转入:"]
        for prefix in prefixes where trimmedNote.hasPrefix(prefix) {
            let after = String(trimmedNote.dropFirst(prefix.count))
            let parts = after.components(
                separatedBy: CharacterSet(charactersIn: "・；;\n"))
            let destination = (parts.first ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = parts.dropFirst().joined(separator: "・")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (destination: destination, note: rest)
        }
        return (destination: "", note: note)
    }

    private static func amountText(_ transaction: LedgerTransaction) -> String {
        // JPY／KRW 零小數位，THB 同其他貨幣一樣兩位（SplitCalculator 統一處理）。
        SplitCalculator.amountText(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
    }

    /// Picker 選項：現有交易貨幣唔喺清單（例如匯入嘅其他貨幣）都要顯示到，唔好空白。
    private var currencyOptions: [String] {
        currencies.contains(currencyCode) ? currencies : currencies + [currencyCode]
    }

    private var accountOptions: [String] {
        // v4.1.11：匯入／自訂戶口都要揀到（customAccounts +
        // 交易出現過嘅戶口）。Overnight round42：按戶口身份
        // 去重（現金／Cash、Mox／mox 唔再出兩行），但現值
        // 寫法保留俾 picker tag 對位；實質空白名唔入選項。
        var names = presetAccounts
        names += UserDefaults.standard
            .stringArray(forKey: "customAccounts") ?? []
        for item in allTransactions {
            names.append(item.accountName)
            names.append(item.destinationAccount)
        }
        names.append(accountName)
        names.append(destinationAccount)
        // Area A audit：隱藏戶口唔入 picker（現值除外，見
        // deduplicatedAccountOptions）——新增交易唔應該揀到
        // 隱藏戶口入帳之後喺戶口頁唔見。
        return AccountBalanceCalculator.deduplicatedAccountOptions(
            names,
            preservingExact: [accountName, destinationAccount],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    private var amountMinor: Int? {
        // Round8：同分拆／AA／其他金額欄共用 SplitCalculator
        // （Decimal 精確捨入、千分位組法、中文金額 fallback），
        // 唔再自己一套解析出唔同答案。
        SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode)
    }

    private var suggestedTags: [String] {
        // 按身份排除：已揀「travel」唔好再建議「Travel」，
        // 撳落去會變同一標籤兩個寫法。
        TagStore.allTags.filter { suggestion in
            !tags.contains(where: { TagStore.sameTag($0, suggestion) })
        }
    }

    private func addTagsFromInput() {
        tags = TagStore.normalizedTags(from: tagInput, existing: tags)
        tagInput = ""
    }

    // 備註只存純備註，轉入戶口另外存喺 transaction.destinationAccount，唔再加「轉入：」前綴。
    private var finalNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Round8：轉俾自己先係非法；目的地空＝轉出至外部，
    /// 來源都係空嗰陣唔可以當撞名擋儲存。掣灰／訊息／save 共用。
    static func isSelfTransfer(direction: TransactionDirection,
                               source: String, destination: String) -> Bool {
        // Overnight round10：別名／大小寫／全形都係同一戶口
        // （Cash→現金、Mox→mox 以前 exact 相等擋唔到，儲存咗
        // 結餘淨額零，用戶以為轉走咗）。空來源結餘當現金計，
        // 所以空→現金都係自己轉俾自己；目的地空先係轉出外部。
        guard direction == .transfer,
              !AccountBalanceCalculator
                .isBlankAccountName(destination) else {
            return false
        }
        let effectiveSource = AccountBalanceCalculator
            .isBlankAccountName(source) ? "現金" : source
        return AccountBalanceCalculator.matchesAccount(
            effectiveSource, destination)
    }

    private var isSelfTransfer: Bool {
        Self.isSelfTransfer(direction: direction, source: accountName,
                            destination: destinationAccount)
    }

    /// 轉入戶口選項：排除已經揀咗嘅轉出戶口，唔可以揀返同一個。
    private var destinationAccountOptions: [String] {
        // Overnight round10：別名寫法都排除，唔好俾揀 Cash
        // 轉去現金呢種自己轉俾自己；空來源當現金，一併排除。
        let effectiveSource = AccountBalanceCalculator
            .isBlankAccountName(accountName) ? "現金" : accountName
        return accountOptions.filter {
            !AccountBalanceCalculator.matchesAccount($0, effectiveSource)
        }
    }

    private var amountField: some View {
        TextField("0.00", text: $amountText)
            .keyboardType(.decimalPad)
            .accessibilityLabel(AppLanguage.text("金額", "Amount", code: appLanguage))
            .multilineTextAlignment(.trailing)
            // Round13：固定 130pt 喺 AX 字級／細屏會擠壓
            // 「金額」標籤同貨幣 picker，改上限可縮。
            .frame(minWidth: 90, maxWidth: 150)
    }

    private var currencyPicker: some View {
        Picker(AppLanguage.text("貨幣", "Currency", code: appLanguage), selection: $currencyCode) {
            ForEach(currencyOptions, id: \.self) { code in
                Text(code).tag(code)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                Form {
                    Section {
                        directionPicker
                    }
                    .listRowBackground(Theme.card)

                    Section {
                        DatePicker(AppLanguage.text("日期", "Date", code: appLanguage), selection: $date)
                        // Round8：375pt＋AX 字級嗰陣標籤＋金額框＋貨幣
                        // picker 一行唔夠位會擠壓截斷，唔夠就分兩行。
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(AppLanguage.text("金額", "Amount", code: appLanguage))
                                    .lineLimit(1)
                                Spacer()
                                amountField
                                currencyPicker
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text(AppLanguage.text("金額", "Amount", code: appLanguage))
                                HStack {
                                    amountField
                                    Spacer()
                                    currencyPicker
                                }
                            }
                        }
                        if let existing = transaction {
                            // v4.1.126（Wong）：入得嚟編輯待確認就係想入帳，
                            // 儲存即確認入帳，唔使再撳多步。
                            Text(existing.status == .pending
                                 ? AppLanguage.text("狀態：待確認（撳右上角「確認入帳」即儲存並入帳）", "Status: Pending (tap Confirm at top right to save and book it)", code: appLanguage)
                                 : AppLanguage.text("狀態：已確認", "Status: Confirmed", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            showingCategoryGrid = true
                        } label: {
                            HStack {
                                Text(AppLanguage.text("分類", "Category", code: appLanguage))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                CategoryIconView(category: category, customCategoryName: customCategoryName, size: 28)
                                Text(DisplayNames.localized(displayedCategoryName))
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.trailing)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityLabel(AppLanguage.text("分類，\(DisplayNames.localized(displayedCategoryName))", "Category, \(DisplayNames.localized(displayedCategoryName))", code: appLanguage))
                        .accessibilityHint(AppLanguage.text("撳入去揀分類", "Choose a category", code: appLanguage))
                        if !FeatureStore.customCategories.isEmpty || !normalizedCustomCategoryName.isEmpty {
                            Picker(AppLanguage.text("自訂分類", "Custom Category", code: appLanguage), selection: $customCategoryName) {
                                Text(AppLanguage.text("（用內置分類）", "(Use built-in category)", code: appLanguage)).tag("")
                                // Round8：自訂分類已刪除／改名嗰陣，舊名
                                // 都要顯示到（以前 picker 空白、儲存照保留舊名）。
                                if !normalizedCustomCategoryName.isEmpty,
                                   !FeatureStore.customCategories.contains(where: {
                                       LedgerSearch.normalizedCustomCategoryName($0.name)
                                           == normalizedCustomCategoryName
                                   }) {
                                    Text(AppLanguage.text("（已刪除分類）", "(Deleted category) ", code: appLanguage) + DisplayNames.localized(normalizedCustomCategoryName))
                                        .tag(customCategoryName)
                                }
                                // Round16：清單名 padded 都用 trim 後做 tag，
                                // 同正規化咗嘅 selection 對返；全空格名
                                // 唔出空白選項（tag 會同內置嗰行撞）。
                                ForEach(FeatureStore.customCategories.filter {
                                    !LedgerSearch.normalizedCustomCategoryName($0.name).isEmpty
                                }) { custom in
                                    Text(DisplayNames.localized(
                                        LedgerSearch.normalizedCustomCategoryName(custom.name)))
                                        .tag(LedgerSearch.normalizedCustomCategoryName(custom.name))
                                }
                            }
                        }
                        Picker(AppLanguage.text("帳本", "Ledger", code: appLanguage), selection: $ledgerName) {
                            ForEach(FeatureStore.ledgers, id: \.self) { name in
                                Text(name).tag(name)
                            }
                            if !FeatureStore.ledgers.contains(ledgerName) {
                                Text(ledgerName).tag(ledgerName)
                            }
                        }
                        Picker(AppLanguage.text("戶口", "Account", code: appLanguage), selection: $accountName) {
                            // Round8：匯入交易戶口可以係空，顯示「未指定」
                            // 而唔係空白行；揀返真戶口先改值。
                            if accountName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(AppLanguage.text("（未指定）", "(Unspecified)", code: appLanguage)).tag(accountName)
                            }
                            ForEach(accountOptions, id: \.self) { account in
                                Text(DisplayNames.localized(account)).tag(account)
                            }
                        }
                        if direction == .transfer {
                            Picker(AppLanguage.text("轉入戶口", "Transfer to", code: appLanguage), selection: $destinationAccount) {
                                Text(AppLanguage.text("（轉出至外部／未指定）", "(Out to external / unspecified)", code: appLanguage)).tag("")
                                // Round8：改轉出戶口撞正轉入嗰陣，現值要
                                // 顯示到（儲存已擋＋有訊息），唔好 picker 空白。
                                if isSelfTransfer {
                                    Text(DisplayNames.localized(destinationAccount)).tag(destinationAccount)
                                }
                                ForEach(destinationAccountOptions, id: \.self) { account in
                                    Text(DisplayNames.localized(account)).tag(account)
                                }
                            }
                        }
                        TextField(AppLanguage.text("說明（商戶）", "Description (merchant)", code: appLanguage), text: $merchant)
                        // v4.1.7：每日備註開關關咗就唔顯示備註欄。
                        if featureDailyNotesEnabled {
                            TextField(AppLanguage.text("備註", "Notes", code: appLanguage), text: $note)
                            if let transaction {
                                let matches = TransactionImporter.SubscriptionNote(transaction.note)
                                if matches.paired {
                                    Label(AppLanguage.text("已配對訂閱", "Subscription matched", code: appLanguage),
                                          systemImage: "link")
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                        .accessibilityIdentifier("editor.subscriptionMatched")
                                }
                                if matches.ridePaired {
                                    Label(AppLanguage.text("八達通拍卡與通知已配對", "Octopus tap and notice matched", code: appLanguage),
                                          systemImage: "tram.fill")
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                        .accessibilityIdentifier("editor.rideMatched")
                                }
                                if matches.walletPaired {
                                    let message = matches.amountOnly
                                        ? AppLanguage.text("銀包同額配對，請核對商戶", "Amount matched. Check merchant", code: appLanguage)
                                        : AppLanguage.text("銀包與銀行已配對", "Wallet and bank matched", code: appLanguage)
                                    Label(message, systemImage: "creditcard")
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                        .accessibilityIdentifier("editor.walletMatched")
                                }
                            }
                        }
                    }
                    .listRowBackground(Theme.card)

                    // v4.1.7：標籤開關關咗就唔顯示標籤欄。
                    if featureTagsEnabled {
                        Section(AppLanguage.text("標籤", "Tags", code: appLanguage)) {
                        TextField(AppLanguage.text("打字新增標籤，逗號分隔", "Type to add tags, separated by commas", code: appLanguage), text: $tagInput)
                            .onSubmit {
                                addTagsFromInput()
                            }
                        if !tags.isEmpty {
                            tagChips
                        }
                        if !suggestedTags.isEmpty {
                            Text(AppLanguage.text("建議標籤", "Suggested tags", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            suggestedTagChips
                        }
                        }
                        .listRowBackground(Theme.card)
                    }

                    Section(AppLanguage.text("收據", "Receipt", code: appLanguage)) {
                        PhotosPicker(selection: $receiptItem, matching: .images) {
                            Label(receiptImage == nil ? AppLanguage.text("附上收據相片", "Attach receipt photo", code: appLanguage) : AppLanguage.text("更換收據相片", "Replace receipt photo", code: appLanguage), systemImage: "photo")
                        }
                        if let receiptImage = receiptImage {
                            Image(uiImage: receiptImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .accessibilityLabel(AppLanguage.text("已附上嘅收據相片", "Attached receipt photo", code: appLanguage))
                            Button(AppLanguage.text("移除收據相片", "Remove receipt photo", code: appLanguage), role: .destructive) {
                                // Overnight round39：load 緊嗰張作廢，
                                // 唔好移除完佢 load 完又復活。
                                receiptLoadGeneration += 1
                                receiptLoading = false
                                receiptError = ""
                                self.receiptImage = nil
                                receiptData = nil
                                receiptItem = nil
                            }
                        } else {
                            Text(AppLanguage.text("喺呢度附上嘅收據相片只儲喺部機，唔會上傳。", "Receipt photos attached here stay on this device and are not uploaded.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        NavigationLink {
                            WarrantyEditView(merchant: merchant, date: date, photo: receiptData)
                        } label: {
                            Label(AppLanguage.text("另存為保養紀錄", "Save a warranty separately", code: appLanguage),
                                  systemImage: "calendar.badge.clock")
                        }
                        .disabled(receiptLoading)
                        .accessibilityIdentifier("transaction.warranty")
                        if !receiptError.isEmpty {
                            Text(receiptError)
                                .font(.caption)
                                .foregroundStyle(Theme.expense)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .listRowBackground(Theme.card)

                    if let existing = transaction, let raw = existing.rawMessage, !raw.isEmpty {
                        Section(AppLanguage.text("原始訊息", "Original message", code: appLanguage)) {
                            // Overnight round3：隱藏結餘開咗遮原文數字，
                            // 唔好俾 rawMessage 繞過（金額欄本身係編輯用，照出）。
                            Text(FeatureStore.maskedRawMessageText(raw))
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .listRowBackground(Theme.card)
                    }

                    Section {
                        Button {
                            save()
                        } label: {
                            Text(transaction?.status == .pending
                                 ? AppLanguage.text("確認入帳", "Confirm & Book", code: appLanguage)
                                 : AppLanguage.text("儲存", "Save", code: appLanguage))
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .listRowBackground(Theme.directionColor(direction))
                        // Round17：白字 on 收入綠得 1.74:1、on 支出紅
                        // 3.30:1、on 轉賬藍 2.85:1；黑字分別 12.05／
                        // 6.37／7.36:1，同上面方向揀選器一致用黑字。
                        .foregroundStyle(.black)
                        .disabled(amountMinor == nil || isSelfTransfer || receiptLoading)
                        // Round21：儲存掣灰咗要講明點解，唔好俾用戶估。
                        if amountMinor == nil {
                            Text(AppLanguage.text("填大過 0 嘅金額先儲存到。", "Enter an amount greater than 0 to save.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        } else if isSelfTransfer {
                            Text(AppLanguage.text("轉入戶口唔可以同轉出戶口一樣，請揀過另一個戶口。", "The destination account can't be the same as the source — please choose a different account.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        if !saveError.isEmpty {
                            Text(saveError)
                                .font(.caption)
                                .foregroundStyle(Theme.expense)
                        }
                    }

                    if transaction != nil {
                        Section {
                            if let existing = transaction, existing.status == .confirmed {
                                Button(AppLanguage.text("移返待確認", "Move back to Pending", code: appLanguage)) {
                                    existing.status = .pending
                                    // Round6：儲存失敗唔好照 dismiss 扮成功。
                                    do {
                                        try modelContext.save()
                                        dismiss()
                                    } catch {
                                        modelContext.rollback()
                                        saveError = UserFacingError.message(.save, code: appLanguage)
                                    }
                                }
                            }
                            Button(AppLanguage.text("分拆交易", "Split transaction", code: appLanguage)) {
                                showingSplit = true
                            }
                            Button(AppLanguage.text("移去垃圾桶", "Move to Trash", code: appLanguage), role: .destructive) {
                                showingDeleteConfirm = true
                            }
                            // Round8：移返待確認／分拆用已儲存內容，
                            // 未撳儲存嘅修改唔會帶過去，講明先。
                            Text(AppLanguage.text("移返待確認／分拆會用已儲存嘅內容；未儲存嘅修改唔會保留。", "Move back to Pending / Split use the saved transaction — unsaved edits won't be kept.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .keyboardDismissable()
            .navigationTitle(transaction == nil ? AppLanguage.text("新增交易", "Add Transaction", code: appLanguage) : AppLanguage.text("編輯交易", "Edit Transaction", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) { dismiss() }
                }
                // v4.1.126（Wong）：頂欄凍結（navigation bar 唔跟內容碌），
                // 右上角確認掣碌到落底都撳到；待確認儲存即入帳。
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        Text(transaction?.status == .pending
                             ? AppLanguage.text("確認入帳", "Confirm", code: appLanguage)
                             : AppLanguage.text("儲存", "Save", code: appLanguage))
                            .font(.headline)
                    }
                    .disabled(amountMinor == nil || isSelfTransfer || receiptLoading)
                    .accessibilityIdentifier("editorConfirmButton")
                }
            }
            .sheet(isPresented: $showingSplit) {
                if let existing = transaction {
                    SplitTransactionView(transaction: existing, onDone: { dismiss() })
                }
            }
            .sheet(isPresented: $showingCategoryGrid) {
                CategoryGridView(selected: $category, customSelected: $customCategoryName)
            }
            .onChange(of: currencyCode) { oldCode, newCode in
                // Round8：HKD 100.50 切 JPY 以前文字唔變、儲存靜靜雞
                // 四捨五入做 101 而用戶唔知；而家即刻按新小數位重寫。
                if let converted = SplitCalculator.convertedAmountText(amountText, from: oldCode, to: newCode) {
                    amountText = converted
                }
            }
            .onChange(of: receiptItem) { _, newValue in
                guard let newValue = newValue else { return }
                receiptLoadGeneration += 1
                let generation = receiptLoadGeneration
                receiptLoading = true
                Task { @MainActor in
                    // 縮圖＋byte 封頂先存，唔好原圖塞爆儲存；
                    // 讀唔到要出訊息，唔好靜靜雞保留舊相扮換咗。
                    guard let data = try? await newValue.loadTransferable(type: Data.self),
                          data.count <= 64 * 1024 * 1024,
                          let image = UIImage(data: data),
                          let jpeg = ReceiptImageProcessor.jpegData(from: image) else {
                        if generation == receiptLoadGeneration {
                            receiptLoading = false
                            receiptError = AppLanguage.text("讀唔到呢張相，收據相冇更換。請揀過另一張。", "Couldn't read that photo — the receipt photo was not changed. Please choose another one.", code: appLanguage)
                        }
                        return
                    }
                    guard generation == receiptLoadGeneration else { return }
                    receiptLoading = false
                    receiptError = ""
                    receiptData = jpeg
                    receiptImage = UIImage(data: jpeg)
                }
            }
            .confirmationDialog(AppLanguage.text("移去垃圾桶？", "Move to Trash?", code: appLanguage), isPresented: $showingDeleteConfirm) {
                Button(AppLanguage.text("移去垃圾桶", "Move to Trash", code: appLanguage), role: .destructive) {
                    if let existing = transaction {
                        existing.moveToTrash()
                        // Round6：儲存失敗留喺編輯頁出訊息，唔好扮刪咗。
                        do {
                            try modelContext.save()
                            dismiss()
                        } catch {
                            modelContext.rollback()
                            saveError = UserFacingError.message(.save, code: appLanguage)
                        }
                    } else {
                        dismiss()
                    }
                }
                Button(AppLanguage.text("取消", "Cancel", code: appLanguage), role: .cancel) {}
            } message: {
                Text(AppLanguage.text("唔會即刻刪除，喺設定 → 已刪除待確認留 3 日，3 日內可以還原。", "It won't be deleted right away. It stays in Settings → Deleted (Pending) for 3 days and can be restored within 3 days.", code: appLanguage))
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }

    private var tagChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(tags, id: \.self) { tag in
                Button {
                    tags.removeAll { $0 == tag }
                } label: {
                    HStack(spacing: 4) {
                        Text("#" + DisplayNames.localized(tag))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Image(systemName: "xmark")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .font(.caption2)
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Theme.accent.opacity(0.18))
                    .foregroundStyle(Theme.accent)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLanguage.text("移除標籤 #\(tag)", "Remove tag #\(DisplayNames.localized(tag))", code: appLanguage))
            }
        }
    }

    private var suggestedTagChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(suggestedTags, id: \.self) { tag in
                Button {
                    tags.append(tag)
                } label: {
                    Text("#" + DisplayNames.localized(tag))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(Theme.cardLight)
                        .foregroundStyle(Theme.secondaryText)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLanguage.text("加入標籤 #\(tag)", "Add tag #\(DisplayNames.localized(tag))", code: appLanguage))
            }
        }
    }

    private var directionPicker: some View {
        HStack(spacing: 0) {
            directionButton(.income)
            directionButton(.expense)
            directionButton(.transfer)
        }
        .background(Theme.cardLight)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // 方向顯示文字跟語言；state 值保持 TransactionDirection（中文 key 唔變）。
    private func directionLabel(_ value: TransactionDirection) -> String {
        switch value {
        case .income: return AppLanguage.text("收入", "Income", code: appLanguage)
        case .expense: return AppLanguage.text("支出", "Expense", code: appLanguage)
        case .transfer: return AppLanguage.text("轉帳", "Transfer", code: appLanguage)
        }
    }

    private func directionButton(_ value: TransactionDirection) -> some View {
        Button {
            direction = value
        } label: {
            Text(directionLabel(value))
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 10)
                .background(direction == value ? Theme.directionColor(value) : Color.clear)
                .foregroundStyle(direction == value ? Color.black : Theme.secondaryText)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(direction == value ? [.isButton, .isSelected] : [.isButton])
    }

    private func save() {
        addTagsFromInput()
        guard let minor = amountMinor else {
            return
        }
        // Overnight round52：淨不可見字元嘅商戶名當冇填，用
        // 分類名做說明，唔好存一筆睇唔到名、仲學埋做規則。
        let rawTrimmedMerchant = merchant
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMerchant = LedgerSearch
            .strippingInvisibleFormatCharacters(rawTrimmedMerchant)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "" : rawTrimmedMerchant
        // Round8：冇填商戶嗰陣用緊自訂分類就用自訂名做說明，
        // 唔好顯示返底層內置分類名同用戶揀嘅唔同。
        let finalMerchant = trimmedMerchant.isEmpty
            ? displayedCategoryName
            : trimmedMerchant
        let savedNote = finalNote
        // Round10：轉俾自己冇意思又會令結餘靜靜雞唔郁，儲存嗰陣擋走
        // （改戶口之後目的地可能同來源撞名，picker 排除咗都擋唔到舊 state）。
        // Round8：目的地空＝轉出至外部，唔係「同來源一樣」——
        // 以前來源戶口都係空嗰陣兩邊相等，儲存掣冇灰但撳落去
        // 靜靜雞冇反應。只擋非空而且撞名。
        if isSelfTransfer {
            saveError = AppLanguage.text("轉入戶口唔可以同轉出戶口一樣，請揀過另一個戶口。", "The destination account can't be the same as the source — please choose a different account.", code: appLanguage)
            return
        }
        let savedDestination = direction == .transfer ? destinationAccount : ""
        var savedTransaction: LedgerTransaction? = nil
        if let existing = transaction {
            savedTransaction = existing
            existing.createdAt = date
            // Round10：改咗金額／貨幣就清走匯入原檔港幣金額——以前留住，
            // convertedMinor 永遠用舊 hkdMinor，改完金額結餘／統計都唔變。
            // 金額貨幣冇改就保留，總數先同原檔一仙不差。
            if existing.amountMinor != minor
                || existing.currencyCode.uppercased() != currencyCode.uppercased() {
                existing.hkdMinor = 0
            }
            existing.amountMinor = minor
            existing.currencyCode = currencyCode
            existing.directionRaw = direction.rawValue
            existing.merchant = finalMerchant
            existing.categoryRaw = category.rawValue
            existing.accountName = accountName
            existing.ledgerName = ledgerName // v4.1.200 move between ledgers
            existing.note = TransactionImporter.SubscriptionNote(existing.note).saving(savedNote)
            existing.destinationAccount = savedDestination
            existing.customCategoryName = normalizedCustomCategoryName
            // Overnight round39：標籤真相係 TagStore sidecar（下面
            // setTags）；model tags 欄清走，唔好俾已移除嘅匯入標籤
            // 喺備份 mergedTags 度復活。
            existing.tags = ""
            // Round8：方向改走支出（收入／轉帳）要清回贈——以前
            // 留住舊 cashbackMinor，回贈總數照計一筆唔係支出嘅交易。
            // 待確認支出都重算，確認嗰陣再算一次結果一致。
            existing.cashbackMinor = direction == .expense
                ? CashbackHelper.cashbackMinor(for: existing) : 0
            // v4.1.126（Wong）：待確認編輯儲存即確認入帳，
            // 同逐筆確認一致清 needsReview；save 失敗 rollback 返待確認。
            if existing.status == .pending {
                existing.status = .confirmed
                existing.needsReview = false
            }
            // Round21：標籤／收據係 UserDefaults sidecar，context
            // save 成功先寫（見下面），失敗 rollback 先至真係冇改過。
        } else {
            let newTransaction = LedgerTransaction(
                createdAt: date,
                amountMinor: minor,
                currencyCode: currencyCode,
                direction: direction,
                merchant: finalMerchant,
                category: category,
                fingerprint: "manual-" + UUID().uuidString,
                source: .manual,
                status: .confirmed,
                accountName: accountName,
                note: savedNote
            )
            newTransaction.ledgerName = ledgerName
            newTransaction.customCategoryName = normalizedCustomCategoryName
            newTransaction.destinationAccount = savedDestination
            if direction == .expense {
                newTransaction.cashbackMinor = CashbackHelper.cashbackMinor(for: newTransaction)
            }
            modelContext.insert(newTransaction)
            savedTransaction = newTransaction
        }
        // 收據相存 model 欄位（跟交易一齊 save／rollback），
        // 唔再寫 UserDefaults sidecar。
        savedTransaction?.receiptPhotoData = receiptData
        do {
            try modelContext.save()
        } catch {
            // Round21：以前儲存失敗照 dismiss，用戶以為入咗帳。
            // 而家 rollback、留喺編輯頁出訊息，輸入保留可再撳儲存
            // （新交易 rollback 咗 insert，重撳唔會入兩筆）。
            modelContext.rollback()
            saveError = UserFacingError.message(.save, code: appLanguage)
            return
        }
        saveError = ""
        if let savedTransaction {
            TagStore.setTags(tags, for: savedTransaction)
            // 舊 sidecar 清走，避免同 model 欄位雙份儲存／舊相復活。
            ReceiptStore.remove(for: savedTransaction)
        }
        // Round8：只學用戶真係填嘅商戶、而且唔係轉帳——以前冇填
        // 商戶會學「餐飲→餐飲」、轉帳對手會學做消費分類，污染規則。
        if !trimmedMerchant.isEmpty && direction != .transfer {
            let learnedCategory = displayedCategoryName
            FeatureStore.learn(merchant: finalMerchant, categoryRaw: learnedCategory, accountName: accountName)
        }
        // Round9：手動新增／編輯以前唔 check 預算／異常，
        // 手動入大額跨預算永遠唔彈。異常 fingerprint 去重，
        // 編輯同一筆唔會重彈；預算靠 alerted 狀態去重。
        if let savedTransaction {
            NotificationHelper.checkBudgetAndAnomaly(context: modelContext, newTransaction: savedTransaction)
        }
        dismiss()
    }
}

// MARK: - 分類格

struct CategoryGridView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Binding var selected: ExpenseCategory
    var customSelected: Binding<String>? = nil

    /// Round16：全空格自訂名當冇揀自訂分類，內置分類照出
    /// selected 高亮／trait（以前兩邊都唔係 selected）。
    private var hasCustomSelection: Bool {
        !LedgerSearch.normalizedCustomCategoryName(
            customSelected?.wrappedValue ?? "").isEmpty
    }

    // 自訂分類 icon 如果係單個 emoji 就直接顯示文字，唔係就當 SF Symbol 顯示。
    private func isEmojiIcon(_ icon: String) -> Bool {
        icon.count == 1 && !icon.contains(".")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // A11y Round4：AX 字級 4 欄每格約 75pt（375pt），
                        // 分類名 caption 兩行都截斷；AX 改 2 欄。
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 16) {
                            ForEach(ExpenseCategory.allCases) { category in
                                Button {
                                    selected = category
                                    customSelected?.wrappedValue = ""
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        CategoryIconView(category: category, size: 52, showBackground: false)
                                            .background(
                                                selected == category && !hasCustomSelection
                                                    ? Theme.categoryColor(category).opacity(0.35)
                                                    : Theme.card
                                            )
                                            .clipShape(Circle())
                                            .overlay(
                                                Circle()
                                                    .stroke(
                                                        selected == category && !hasCustomSelection ? Theme.categoryColor(category) : Color.clear,
                                                        lineWidth: 2
                                                    )
                                            )
                                        Text(category.localizedLabel)
                                            .font(.caption)
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                            .minimumScaleFactor(0.8)
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected == category && !hasCustomSelection ? [.isButton, .isSelected] : [.isButton])
                            }
                        }
                        if !FeatureStore.customCategories.isEmpty {
                            Text(AppLanguage.text("自訂分類", "Custom Categories", code: appLanguage))
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            // A11y Round4：AX 字級 4 欄每格約 75pt（375pt），
                        // 分類名 caption 兩行都截斷；AX 改 2 欄。
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 16) {
                                ForEach(FeatureStore.customCategories.filter {
                                    !LedgerSearch.normalizedCustomCategoryName($0.name).isEmpty
                                }) { custom in
                                    Button {
                                        customSelected?.wrappedValue =
                                            LedgerSearch.normalizedCustomCategoryName(custom.name)
                                        dismiss()
                                    } label: {
                                        VStack(spacing: 6) {
                                            if isEmojiIcon(custom.icon) {
                                                Text(custom.icon)
                                                    .font(.title3)
                                                    .frame(width: 52, height: 52)
                                                    .background(
                                                        LedgerSearch.normalizedCustomCategoryName(customSelected?.wrappedValue ?? "") == LedgerSearch.normalizedCustomCategoryName(custom.name)
                                                            ? Theme.accent.opacity(0.35)
                                                            : Theme.card
                                                    )
                                                    .clipShape(Circle())
                                            } else {
                                                Image(systemName: custom.icon)
                                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                                    .font(.title3)
                                                    .foregroundStyle(Theme.accent)
                                                    .frame(width: 52, height: 52)
                                                    .background(
                                                        LedgerSearch.normalizedCustomCategoryName(customSelected?.wrappedValue ?? "") == LedgerSearch.normalizedCustomCategoryName(custom.name)
                                                            ? Theme.accent.opacity(0.35)
                                                            : Theme.card
                                                    )
                                                    .clipShape(Circle())
                                            }
                                            Text(DisplayNames.localized(
                                                LedgerSearch.normalizedCustomCategoryName(custom.name)))
                                                .font(.caption)
                                                .foregroundStyle(Theme.text)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.center)
                                                .minimumScaleFactor(0.8)
                                                .frame(maxWidth: .infinity)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    // A11y Round4：自訂分類以前冇 selected trait，
                                    // VoiceOver 唔知揀緊邊個（內置分類一直有）。
                                    .accessibilityAddTraits(LedgerSearch.normalizedCustomCategoryName(customSelected?.wrappedValue ?? "") == LedgerSearch.normalizedCustomCategoryName(custom.name) ? [.isButton, .isSelected] : [.isButton])
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(AppLanguage.text("揀分類", "Choose Category", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) { dismiss() }
                }
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }
}
