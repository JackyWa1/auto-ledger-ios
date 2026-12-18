import SwiftUI
import SwiftData
import PhotosUI
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - v4.1.16 見圖入帳 + 收據配對 + 疑似重複
//
// 見圖入帳：揀相／影相 → 經 RelayConfig 轉發俾 Gemini vision 辨識
// （同 AIChatView.geminiAnswer 同一條 relay：POST JSON、X-Relay-Secret header、
// candidates[0].content.parts[].text 回覆），回 JSON 草稿俾用戶改完先入待確認。
// Gemini 未解鎖（AIPinGate）嗰陣唔會上傳任何相片：照直講明，改用貼上文字
// （BankMessageParser 本機解析）或者手填，相片照樣可以貼住入帳。
// 收據配對：草稿同已確認交易同金額、±3 日、商戶相近嗰陣，可以揀貼相去
// 現有嗰筆，唔使開新交易。疑似重複：DuplicateDetector 純函數，俾列表 badge 用。

// MARK: - 疑似重複偵測（純函數，唔掂 SwiftData context）

enum DuplicateDetector {
    /// 商戶名正規化：細階、去音標、淨係留字母／數字（中文字係 letter，保留）。
    /// 「7-Eleven 」同「7 eleven」會變做同一個 key。
    /// Round53 fuzz3：未知商戶身份判斷。以前 trim 後 exact
    /// 比「未知商戶」：「未知商户」簡體／「未知商戶\u{200B}」
    /// 夾零寬／英文「Unknown merchant」全部當真商戶，
    /// 兩筆未知同金額互相出疑似重複 badge、收據配對排名
    /// 亦當已知商戶。正規化後比對，寫法變體一律認未知。
    static func isUnknownMerchant(_ merchant: String) -> Bool {
        // Round77 fuzz5：佔位名（收據消費／銀行轉賬／語音
        // 入帳／英文版）同未知商戶一樣唔係商戶證據——以前
        // 兩筆收據消費同金額互相出疑似重複 badge，收據
        // 配對排名亦當已知商戶。同 isRealMerchantName
        // 佔位表對齊。
        let key = normalizedMerchant(merchant)
        return key == normalizedMerchant(BankMessageParser.unknownMerchant)
            || [
                "unknownmerchant", "unknown", "未知", "不明",
                "收據消費", "receiptpurchase",
                "銀行轉賬", "banktransfer",
                "語音入帳", "voiceentry", "na", "none"
            ].contains(key)
    }

    static func normalizedMerchant(_ merchant: String) -> String {
        // Round37：跟 LedgerSearch 同一套 folding（簡體→繁體、
        // 異體統一）——以前呢度只做 case／diacritic／width，
        // 支付寶「麦当劳」同銀行「麥當勞」正規化後唔同 key，
        // 合併／疑似重複／退款配對全部認唔出係同一商戶，
        // 同一筆入兩次待確認都冇 badge。搜尋一早認得，呢度補返。
        let folded = LedgerSearch.normalized(merchant)
        return String(folded.filter { $0.isLetter || $0.isNumber })
    }

    /// 中英商戶描述對照：銀行 descriptor（英文）同 app 通知（中文）
    /// 係同一商戶，唔對照就會 double handling。
    /// Round14：alias 表只起一次。以前每次 canonicalMerchant 都重建
    /// 成個 dictionary，5000 筆逐筆查嗰陣係純浪費。
    private static let merchantAliases: [String: String] = [
            "mcdonalds": "麥當勞", "mcdonaldshk": "麥當勞",
        "parknshop": "百佳", "parknshopsuperstore": "百佳",
        "wellcome": "惠康", "wellcomesupermarket": "惠康",
        "starbucks": "星巴克", "starbuckscoffee": "星巴克",
        "mtr": "港鐵", "mtrcorporation": "港鐵", "octopus": "八達通",
        "watsons": "屈臣氏", "mannings": "萬寧", "sasa": "莎莎",
        "fortress": "豐澤", "broadway": "百老匯",
        "cafedecoral": "大家樂", "fairwood": "大快活",
        "maxims": "美心", "yoshinoya": "吉野家",
        "tamjaisamgor": "譚仔", "tamjai": "譚仔",
        "yata": "一田", "taobao": "淘寶", "taobaocom": "淘寶", "uniqlo": "優衣庫",
        "ikea": "宜家家居", "ikeahongkong": "宜家家居", "circlek": "ok便利店",
        "seveneleven": "7eleven", "7eleven": "7eleven",
        "foodpanda": "foodpanda", "hktvmall": "hktvmall",
        "kfc": "肯德基", "pizzahut": "必勝客",
        "saizeriya": "薩莉亞", "sushiro": "壽司郎",
        "genkisushi": "元氣壽司", "aeon": "aeon",
        "citysuper": "citysuper", "marketplace": "marketplace",
        "decathlon": "迪卡儂", "eslite": "誠品",
        "disneyplus": "disney", "netflix": "netflix",
        "spotify": "spotify", "youtube": "youtube",
        "applecombill": "apple", "itunes": "apple",
        "google": "google", "ppgoogle": "google",
        "paypal": "paypal", "amazon": "amazon",
        "clp": "中電", "clppower": "中電", "oceanpark": "海洋公園",
        "sfexpress": "順豐速運", "netflixcom": "netflix", "hkelectric": "港燈",
        "towngas": "煤氣", "smartone": "數碼通",
        "csl": "csl", "3hk": "3香港", "3supreme": "3香港",
        "hutchison": "3香港", "hutchisontelecom": "3香港",
        "hutchisontelecommunications": "3香港",
        "hutchisontelecommunicationshongkong": "3香港",
        "和記電訊": "3香港", "和記電訊香港": "3香港",
        "3香港和記電訊": "3香港", "hkt": "香港電訊",
        "hkbn": "香港寬頻", "kmb": "九巴", "citybus": "城巴",
        "uber": "uber", "deliveroo": "deliveroo", "keeta": "keeta",
        // Round77 fuzz5：常見中英 descriptor 對照以前漏——
        // 同一筆雙通知商戶寫法唔同，疑似重複 badge 唔出、
        // 合併 alias 證據唔成立。
        "muji": "無印良品", "sogo": "崇光",
        "donki": "驚安之殿堂", "dondondonki": "驚安之殿堂",
        "唐吉訶德": "驚安之殿堂",
        "759": "759阿信屋", "阿信屋": "759阿信屋",
        "ok": "ok便利店", "戶戶送": "deliveroo",
        "appleservices": "apple", "applecom": "apple",
        "itunescom": "apple", "googleplay": "google",
        "googleservices": "google", "spotifyab": "spotify",
        "youtubepremium": "youtube",
        "759store": "759阿信屋", "bestmart360": "優品360",
        "ajiichiban": "優之良品", "japanhomecentre": "日本城",
        "miniso": "名創優品", "matsukiyo": "松本清",
        "shell": "蜆殼油站", "cathaypacific": "國泰航空",
        "hktramways": "香港電車", "starferry": "天星小輪",
        "pricerite": "實惠家居",
        // v4.1.157 area B capture dedup：同一筆雙通知商戶
        // 寫法唔同（銀行英文 descriptor／app 中文名／中文
        // 長名）以前 canonical 唔同，疑似重複 badge 唔出、
        // 合併 alias 證據唔成立。補常見 HK 商戶對照。
        "譚仔三哥": "譚仔", "譚仔三哥米線": "譚仔",
        "7仔": "7eleven", "七仔": "7eleven",
        "麥當勞餐廳": "麥當勞", "星巴克咖啡": "星巴克",
        "屈臣氏藥房": "屈臣氏", "萬寧藥房": "萬寧",
        "豐澤電器": "豐澤", "百老匯電器": "百老匯",
        "大家樂餐廳": "大家樂", "大快活餐廳": "大快活",
        "美心西餅": "美心", "吉野家餐廳": "吉野家",
        "一田百貨": "一田", "香港電視": "hktvmall",
        "hktv": "hktvmall",
        "hongkongairlines": "香港航空",
        "hkexpress": "香港快運",
        "cathay": "國泰航空",
        "cathaypacificairways": "國泰航空",
        "carousell": "旋轉拍賣",
        "shopee": "蝦皮購物", "蝦皮": "蝦皮購物",
        "klook": "客路", "tripcom": "攜程",
        "攜程旅行": "攜程",
        // 中國移動香港 canonical 會剝走香港後綴變中國移動，
        // alias target 要對齊剝後形式先收斂到同一 key。
        "cmhk": "中國移動",
        "chinamobilehongkong": "中國移動",
        "中國移動香港": "中國移動",
        "貨拉拉": "gogovan", "順豐": "順豐速運",
        "hongkongpost": "香港郵政",
        "transportdepartment": "運輸署",
        "inlandrevenuedepartment": "稅務局"
    ]

    /// ContinuousRound8：搜尋用商戶別名字段。疑似重複一早認得
    /// "McDonald's" 同「麥當勞」係同一商戶，但帳目搜尋以前
    /// 打邊邊都搵唔到另一邊。回傳 canonical 名＋所有對應
    /// alias key（英文 descriptor 寫法），俾 LedgerSearch 入欄位。
    /// Overnight round27（10k 效能）：canonical → alias 欄位
    /// 反查表只起一次。以前搜尋逐筆掃成張 alias 表（~80 條）
    /// 先知邊啲 alias 對應呢個商戶，10k 筆搜尋即係 80 萬次
    /// 無謂比對。欄位集合同舊版一致（canonical＋所有對應
    /// alias＋target，去重；次序唔影響搜尋）。
    private static let aliasFieldsByCanonical: [String: [String]] = {
        var map: [String: [String]] = [:]
        for (alias, target) in merchantAliases {
            var fields = map[target] ?? [target]
            if !fields.contains(alias) { fields.append(alias) }
            map[target] = fields
        }
        return map
    }()

    static func searchAliasFields(for merchant: String) -> [String] {
        let normalized = normalizedMerchant(merchant)
        guard !normalized.isEmpty else { return [] }
        let canonical = canonicalMerchant(normalized)
        var fields = aliasFieldsByCanonical[canonical] ?? [canonical]
        // 舊版仲會包 alias == normalized 嗰條（canonical 經
        // 後綴剝走／hutchison 特例得出嗰陣，嗰條 alias 嘅
        // target 未必等於 canonical）。
        if let target = merchantAliases[normalized] {
            if !fields.contains(normalized) { fields.append(normalized) }
            if !fields.contains(target) { fields.append(target) }
        }
        return fields
    }

    static func canonicalMerchant(_ normalized: String) -> String {
        if let hit = merchantAliases[normalized] { return hit }
        // Hutchison Telecom 訂閱規則名對銀行 descriptor
        // （HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED 等
        // 長尾寫法）：hutchison 開頭／含「和記電訊」一律歸 3香港，
        // 唔好因為尾綴唔同就當兩個商戶、訂閱同銀行通知重複入帳。
        if normalized.hasPrefix("hutchison") || normalized.contains("和記電訊") {
            return "3香港"
        }
        // descriptor 常有尾綴 hk/limited：剝走再查一次
        // Round77 fuzz5：中文公司／超市後綴（麥當勞有限公司／
        // 百佳超市／惠康超級市場／麥當勞香港）以前 canonical
        // key 唔同，疑似重複 badge 唔出。逐層剝後綴再查表；
        // 查唔到都回剝後 key，唔同寫法收斂做同一個。剩返
        // 少過 2 字唔剝，免得「超市」本身變空、「大集團」
        // 變「大」亂配。
        var key = normalized
        let suffixes = [
            "hklimited", "有限公司", "超級市場", "limited",
            "corporation", "company", "holdings", "超市",
            "集團", "公司", "香港", "inc", "ltd", "hk"
        ]
        var stripped = true
        while stripped {
            stripped = false
            for suffix in suffixes where key.hasSuffix(suffix) {
                let remaining = String(key.dropLast(suffix.count))
                guard remaining.count >= 2 else { continue }
                key = remaining
                stripped = true
                if let hit = merchantAliases[key] { return hit }
                break
            }
        }
        return key
    }

    /// 商戶係咪相近：正規化後相同，或者一方包含另一方（短嗰邊至少 2 個字，
    /// 避免「茶」呢啲單字亂配）。任何一邊正規化後係空就唔算相近。
    static func merchantsSimilar(_ first: String, _ second: String) -> Bool {
        let a = normalizedMerchant(first)
        let b = normalizedMerchant(second)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        if canonicalMerchant(a) == canonicalMerchant(b) { return true }
        let shorter = a.count <= b.count ? a : b
        let longer = a.count <= b.count ? b : a
        guard shorter.count >= 2, longer.contains(shorter) else { return false }
        // Round10：短 ASCII 名喺長名中間出現多數係巧合，唔係同一商戶
        // （「OK」唔係「BOOKSTORE」、「MTR」唔係「SMTRADING」）。
        // 包含關係要成立：短邊係長邊嘅開頭／結尾（百佳⊂百佳超市、
        // NETFLIX⊂netflixcom、OK⊂ok便利店），或者短邊夠長（≥4，
        // 例如茶餐廳⊂冰室茶餐廳有限公司），或者短邊有中文字
        // （中文兩字商戶名資訊量夠，例如超市⊂百佳超市集團）。
        // Round37：短 ASCII 名（<4）淨係開頭／結尾包含都唔夠——
        // 「HK」係「HKTVMALL」開頭、「ON」係「AMAZON」結尾、
        // 「GO」係「GOGOVAN」開頭，以前全部當同一商戶，合併／
        // 退款配對會食錯筆。短 ASCII 要成立：短邊本身係 alias
        // 表認得嘅商戶（MTR／KFC／CSL 嗰種，通常上面 canonical
        // 已經相等），或者長邊跟住嗰個字唔係 ASCII 字母數字
        // （「OK便利店」OK 後面係中文，係真包含）。
        let shorterIsShortASCII = shorter.count < 4
            && shorter.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if shorterIsShortASCII {
            // Round77 fuzz5：短 ASCII alias 喺長名中間出現
            // （OK⊂BOOKSTORE、MTR⊂SMTRADING）以前無條件
            // 當同一商戶，合併／退款會食錯筆；alias 要喺
            // 開頭或者結尾先算（MTR CORPORATION／HK MTR）。
            if merchantAliases[shorter] != nil {
                return longer.hasPrefix(shorter)
                    || longer.hasSuffix(shorter)
            }
            if longer.hasPrefix(shorter) {
                let next = longer.dropFirst(shorter.count).first
                return next.map { !$0.isASCII } ?? false
            }
            return false
        }
        if longer.hasPrefix(shorter) || longer.hasSuffix(shorter) { return true }
        // Round37：純 ASCII 短邊喺長名中間出現（MART⊂SMARTONE）
        // 多數係巧合，唔好因為夠 4 個字就當同一商戶；中文短邊
        // 中間包含（茶餐廳⊂冰室茶餐廳）先照舊成立。
        if shorter.allSatisfy({ $0.isASCII }) { return false }
        if shorter.count >= 4 { return true }
        return shorter.contains { $0.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF } }
    }

    /// 疑似重複：商戶 alias 正規化後相同（麥當勞對 MCDONALD'S HK 都算）
    /// + amountMinor 相同 + 日期相差唔過 1 日（24 小時）。
    /// 傳咗 currencyCode／direction 嗰陣要埋相同——退款收入、轉賬、
    /// 異幣同金額唔係重複消費，唔好出 badge。
    /// 排除垃圾桶、排除 excludingFingerprint 嗰筆（自己）。純函數，只睇傳入陣列。
    static func suspectedDuplicates(
        merchant: String,
        amountMinor: Int,
        date: Date,
        excludingFingerprint: String? = nil,
        currencyCode: String? = nil,
        direction: TransactionDirection? = nil,
        in transactions: [LedgerTransaction]
    ) -> [LedgerTransaction] {
        let normalized = normalizedMerchant(merchant)
        // Round10：「未知商戶」唔係商戶證據——兩筆未知同金額唔應該
        // 互相出疑似重複 badge（同空商戶一致，乜都唔回）。
        guard !normalized.isEmpty, amountMinor > 0,
              !isUnknownMerchant(merchant)
        else { return [] }
        let key = canonicalMerchant(normalized)
        var seenFingerprints: Set<String> = []
        return transactions.filter { candidate in
            if candidate.isTrashed { return false }
            // Round66 fuzz4：空 fingerprint 唔係身份——excluding
            // 係空嗰陣以前排除晒所有空指紋紀錄，badge 唔出。
            if let excludingFingerprint = excludingFingerprint,
               !excludingFingerprint.isEmpty,
               candidate.fingerprint == excludingFingerprint { return false }
            guard candidate.amountMinor == amountMinor else { return false }
            if let currencyCode = currencyCode,
               CurrencyMinorUnits.normalizedCode(candidate.currencyCode)
                   != CurrencyMinorUnits.normalizedCode(currencyCode) { return false }
            if let direction = direction,
               candidate.direction != direction { return false }
            // Round14：日期窗（平）行先，商戶正規化（貴：folding＋
            // canonical 查表）行後——同金額但相隔好耐嘅交易唔使正規化。
            guard abs(candidate.createdAt.timeIntervalSince(date)) <= 86_400 else { return false }
            guard !isUnknownMerchant(candidate.merchant),
                  canonicalMerchant(normalizedMerchant(candidate.merchant)) == key
            else { return false }
            // 同 fingerprint 重複出現（匯入異常／query 重複）只計一次，
            // 唔好 badge 數目同列表重複行。放最後：唔合格嗰筆唔會擋住
            // 之後同 fingerprint 嘅合格嗰筆。
            if candidate.fingerprint.isEmpty { return true }
            return seenFingerprints.insert(candidate.fingerprint).inserted
        }
    }

    /// 用一筆現有交易做基準搵疑似重複：排除自己（同一 object / 同 fingerprint），
    /// 貨幣同方向都要相同。
    /// ContinuousRound8：多帳本隔離——同一筆消費有意記入個人
    /// 同家庭兩個帳本，以前互相出「疑似重複」badge（呼叫方傳
    /// 全表入嚟），用戶以為入多咗。只同同一帳本嘅交易比。
    static func suspectedDuplicates(
        of transaction: LedgerTransaction,
        in transactions: [LedgerTransaction]
    ) -> [LedgerTransaction] {
        suspectedDuplicates(
            merchant: transaction.merchant,
            amountMinor: transaction.amountMinor,
            date: transaction.createdAt,
            excludingFingerprint: transaction.fingerprint,
            currencyCode: transaction.currencyCode,
            direction: transaction.direction,
            in: transactions
        ).filter {
            $0 !== transaction
                && FeatureStore.ledgerMatches($0.ledgerName,
                                              transaction.ledgerName)
        }
    }

    static func hasSuspectedDuplicate(
        of transaction: LedgerTransaction,
        in transactions: [LedgerTransaction]
    ) -> Bool {
        !suspectedDuplicates(of: transaction, in: transactions).isEmpty
    }

    /// Round14：批量版疑似重複計數，俾列表／待確認卡一次過計晒。
    /// 舊做法每行 DuplicateBadgeView 各自掃全表（5000 筆 × 每行一次
    /// O(N) = O(N²)，仲要每行各自 @Query 全表）。
    /// 呢度：先按 targets 需要嘅（金額＋貨幣＋方向）預篩候選，
    /// 只有可能配對嘅候選先做商戶正規化，再按
    /// （canonical 商戶＋金額＋貨幣＋方向）分組，組內排序＋滑動窗
    /// 計 ±1 日內唔同 fingerprint 嘅數目。結果同逐筆
    /// suspectedDuplicates(of:in:).count 完全一致（有測試對數，
    /// 包括同 fingerprint 重複行、未知商戶、垃圾桶、異幣／異方向）。
    /// 回傳以 ObjectIdentifier 做 key（同 fingerprint 唔同日期嘅行
    /// 計數可以唔同，唔可以用 fingerprint 做 key）。
    static func duplicateCounts(
        for targets: [LedgerTransaction],
        in transactions: [LedgerTransaction]
    ) -> [ObjectIdentifier: Int] {
        struct GroupKey: Hashable {
            var merchant: String
            var amountMinor: Int
            var currencyCode: String
            var directionRaw: String
            // ContinuousRound8：分組包帳本身份，唔同帳本同商戶
            // 同金額唔互相計疑似重複（同 suspectedDuplicates(of:) 一致）。
            var ledgerKey: String
        }
        struct Triple: Hashable {
            var amountMinor: Int
            var currencyCode: String
            var directionRaw: String
        }
        func groupKey(for transaction: LedgerTransaction) -> GroupKey? {
            let normalized = normalizedMerchant(transaction.merchant)
            guard !normalized.isEmpty, transaction.amountMinor > 0,
                  !isUnknownMerchant(transaction.merchant)
            else { return nil }
            return GroupKey(
                merchant: canonicalMerchant(normalized),
                amountMinor: transaction.amountMinor,
                currencyCode: CurrencyMinorUnits.normalizedCode(transaction.currencyCode),
                directionRaw: transaction.direction.rawValue,
                ledgerKey: FeatureStore.ledgerIdentityKey(
                    transaction.ledgerName)
            )
        }

        var result: [ObjectIdentifier: Int] = [:]
        var targetsByKey: [GroupKey: [LedgerTransaction]] = [:]
        var wantedTriples: Set<Triple> = []
        for target in targets {
            result[ObjectIdentifier(target)] = 0
            guard target.createdAt.timeIntervalSince1970.isFinite,
                  let key = groupKey(for: target) else { continue }
            targetsByKey[key, default: []].append(target)
            wantedTriples.insert(Triple(
                amountMinor: key.amountMinor,
                currencyCode: key.currencyCode,
                directionRaw: key.directionRaw
            ))
        }
        if targetsByKey.isEmpty { return result }

        let wantedAmounts = Set(wantedTriples.map { $0.amountMinor })
        var candidatesByKey: [GroupKey: [LedgerTransaction]] = [:]
        // Round77 fuzz5：NaN／inf 日期候選入滑動窗排序會令
        // 次序唔確定、計數亂；壞日期唔計疑似重複（同逐筆版
        // abs 差比較 false 唔中一致）。
        for candidate in transactions where !candidate.isTrashed
            && candidate.createdAt.timeIntervalSince1970.isFinite {
            // 平嘅預篩行先：金額（Int 比較）對唔上就跳過，唔使
            // uppercased／商戶正規化；金額對上先查貨幣＋方向。
            guard wantedAmounts.contains(candidate.amountMinor) else { continue }
            let triple = Triple(
                amountMinor: candidate.amountMinor,
                currencyCode: CurrencyMinorUnits.normalizedCode(candidate.currencyCode),
                directionRaw: candidate.direction.rawValue
            )
            guard wantedTriples.contains(triple),
                  let key = groupKey(for: candidate),
                  targetsByKey[key] != nil
            else { continue }
            candidatesByKey[key, default: []].append(candidate)
        }

        for (key, groupTargets) in targetsByKey {
            guard let candidates = candidatesByKey[key], !candidates.isEmpty else { continue }
            let sortedCandidates = candidates.sorted { $0.createdAt < $1.createdAt }
            let sortedTargets = groupTargets.sorted { $0.createdAt < $1.createdAt }
            // 滑動窗：[target-1日, target+1日] 內 fingerprint 嘅出現次數，
            // distinct 數減走自己嗰個 fingerprint（如果喺窗入面）。
            var fingerprintCounts: [String: Int] = [:]
            // Round66 fuzz4：空 fingerprint 嘅唔同紀錄以前共用
            // 一個 key，distinct 數少計；空指紋用 object 身份分開，
            // target 自己嗰筆照減得返。
            func countKey(_ tx: LedgerTransaction) -> String {
                tx.fingerprint.isEmpty
                    ? "empty:\(ObjectIdentifier(tx).hashValue)"
                    : tx.fingerprint
            }
            var left = 0
            var right = 0
            for target in sortedTargets {
                let windowStart = target.createdAt.addingTimeInterval(-86_400)
                let windowEnd = target.createdAt.addingTimeInterval(86_400)
                while right < sortedCandidates.count,
                      sortedCandidates[right].createdAt <= windowEnd {
                    fingerprintCounts[countKey(sortedCandidates[right]), default: 0] += 1
                    right += 1
                }
                while left < right,
                      sortedCandidates[left].createdAt < windowStart {
                    let fingerprint = countKey(sortedCandidates[left])
                    if let count = fingerprintCounts[fingerprint] {
                        if count <= 1 {
                            fingerprintCounts.removeValue(forKey: fingerprint)
                        } else {
                            fingerprintCounts[fingerprint] = count - 1
                        }
                    }
                    left += 1
                }
                var count = fingerprintCounts.count
                if fingerprintCounts[countKey(target)] != nil { count -= 1 }
                result[ObjectIdentifier(target)] = max(0, count)
            }
        }
        return result
    }

    /// 全表批量版：每筆交易嘅疑似重複數目（O(N log N)，唔係逐筆 O(N²)）。
    static func duplicateCounts(
        in transactions: [LedgerTransaction]
    ) -> [ObjectIdentifier: Int] {
        duplicateCounts(for: transactions, in: transactions)
    }
}

/// 疑似重複 badge：count <= 0 嗰陣乜都唔顯示，可以直接放喺交易行入面。
struct DuplicateBadgeView: View {
    var count: Int
    @AppStorage("appLanguage") private var appLanguage = "system"

    init(count: Int = 1) {
        self.count = count
    }

    init(transaction: LedgerTransaction, in transactions: [LedgerTransaction]) {
        self.count = DuplicateDetector.suspectedDuplicates(of: transaction, in: transactions).count
    }

    var body: some View {
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.caption2)
                Text(label)
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.expense)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.expense.opacity(0.16))
            .clipShape(Capsule())
            .accessibilityLabel(label)
        }
    }

    private var label: String {
        if count > 1 {
            return AppLanguage.text("疑似重複 ×\(count)", "Possible duplicate ×\(count)", code: appLanguage)
        }
        return AppLanguage.text("疑似重複", "Possible duplicate", code: appLanguage)
    }
}

// MARK: - 收據配對（純函數）

enum ReceiptMatcher {
    /// 搵可以貼收據相嘅已確認交易：同金額（amountMinor + currencyCode）、
    /// 日期 ±3 日、商戶相近。草稿商戶係「未知商戶」／空嗰陣，金額＋日期已經
    /// 夠窄，照列出俾用戶自己揀（唔會自動貼）。排序：商戶完全相同行先，
    /// 跟住日期最接近行先。最多回 5 筆。
    static func matches(
        merchant: String,
        amountMinor: Int,
        currencyCode: String,
        date: Date,
        ledgerName: String? = nil,
        in transactions: [LedgerTransaction]
    ) -> [LedgerTransaction] {
        guard amountMinor > 0 else { return [] }
        let draftKey = DuplicateDetector.normalizedMerchant(merchant)
        let merchantUnknown = draftKey.isEmpty
            || DuplicateDetector.isUnknownMerchant(merchant)
        let candidates = transactions.filter { candidate in
            if candidate.isTrashed { return false }
            // 收據係消費憑證：退款收入／轉賬唔列做可貼相嘅交易。
            guard candidate.direction == .expense else { return false }
            guard candidate.status == .confirmed else { return false }
            // Round10：唔跨帳本配對——草稿入帳去當前帳本，貼相去另一個
            // 帳本嘅交易用戶喺列表又睇唔到帳本名，好易貼錯。
            if let ledgerName = ledgerName,
               !FeatureStore.ledgerMatches(candidate.ledgerName, ledgerName) { return false }
            guard candidate.amountMinor == amountMinor,
                  CurrencyMinorUnits.normalizedCode(candidate.currencyCode)
                      == CurrencyMinorUnits.normalizedCode(currencyCode) else { return false }
            guard abs(candidate.createdAt.timeIntervalSince(date)) <= 3 * 86_400 else { return false }
            if merchantUnknown { return true }
            if DuplicateDetector.isUnknownMerchant(candidate.merchant) {
                return true
            }
            return DuplicateDetector.merchantsSimilar(merchant, candidate.merchant)
        }
        // 排名：商戶完全相同 < 商戶相近 < 候選商戶未知（草稿已知嗰陣
        // 未知候選證據最弱，唔好因為日期近就排喺相近商戶前面）；
        // 同級入面未有收據相行先（貼新相優先過取代舊相），跟住日期
        // 最接近，最後 fingerprint 做穩定 tie-break，排序唔受輸入次序影響。
        func rank(_ candidate: LedgerTransaction) -> Int {
            if merchantUnknown { return 1 }
            if !draftKey.isEmpty,
               DuplicateDetector.normalizedMerchant(candidate.merchant) == draftKey { return 0 }
            if DuplicateDetector.isUnknownMerchant(candidate.merchant) { return 2 }
            return 1
        }
        let sorted = candidates.sorted { first, second in
            let firstRank = rank(first)
            let secondRank = rank(second)
            if firstRank != secondRank { return firstRank < secondRank }
            let firstHasPhoto = first.receiptPhotoData != nil
            let secondHasPhoto = second.receiptPhotoData != nil
            if firstHasPhoto != secondHasPhoto { return !firstHasPhoto }
            let firstDistance = abs(first.createdAt.timeIntervalSince(date))
            let secondDistance = abs(second.createdAt.timeIntervalSince(date))
            if firstDistance != secondDistance { return firstDistance < secondDistance }
            if first.createdAt != second.createdAt { return first.createdAt < second.createdAt }
            return first.fingerprint < second.fingerprint
        }
        // Round10：同 fingerprint 重複行只留排名最高嗰筆——列表用
        // fingerprint 做 ForEach id，重複 id 會令 SwiftUI 行為唔確定，
        // 用戶仲可能將同一張相貼兩次。
        var seenFingerprints: Set<String> = []
        // Round66 fuzz4：空 fingerprint 唔係同一筆，唔好 dedup
        // 走其他可貼相候選。
        let deduped = sorted.filter {
            $0.fingerprint.isEmpty
                || seenFingerprints.insert($0.fingerprint).inserted
        }
        return Array(deduped.prefix(5))
    }
}

// MARK: - Gemini vision 回覆解析（容錯）

struct ReceiptDraftFields {
    var merchant: String = ""
    var amountMinor: Int? = nil
    var currencyCode: String = "HKD"
    var category: ExpenseCategory? = nil
    var date: Date? = nil
    var accountName: String? = nil
    /// Round10：退款收據（負金額／direction=refund）唔再當支出草稿。
    var direction: TransactionDirection? = nil
}

enum GeminiReceiptParser {
    private static let knownCurrencies: Set<String> = [
        "HKD", "CNY", "JPY", "KRW", "THB", "USD", "EUR", "GBP",
        "TWD", "SGD", "AUD", "CAD", "MOP", "NZD", "CHF", "MYR",
        "PHP", "IDR", "VND", "INR", "AED", "KWD", "BHD", "OMR"
    ]
    private static let presetAccounts = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]
    /// 金額上限同 BankMessageParser.minorUnits 一致：minor 超過一萬億
    /// （港幣一百億以上）多數係誤讀，拒絕，唔好入一筆天文數字草稿。
    private static let maxAmountMinor = 1_000_000_000_000

    /// 容錯解析（Round10 加固）：```json 圍欄／前後解釋文字／多個
    /// object 入面用平衡括號（識字串內嘅 {} 同跳脫引號）逐個試，
    /// 第一個似收據嘅 object 為準；amount 可以係數字或者
    /// 「HK$1,234.50」字串（嚴格驗證，唔再抽走字母將「1e30」
    /// 讀做 130、「(59.00)」讀做正數）；currency 認多種外幣
    /// （TWD／SGD／AUD…唔再靜靜雞當港幣）；欄位長度有上限，
    /// 超大回覆只睇頭 256K。解析唔到成個 JSON 回 nil；個別欄位
    /// 唔啱就留空，唔好成筆失敗。
    static func parse(_ text: String) -> ReceiptDraftFields? {
        // 超大回覆（relay 異常／Gemini 失控輸出）唔好成份餵 JSON parser。
        let bounded = String(text.prefix(262_144))
        for candidate in jsonObjectCandidates(from: bounded) {
            guard let data = candidate.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  hasReceiptKey(object) else { continue }
            var fields = ReceiptDraftFields()
            // Overnight round63：第一個 key 係空字串／bool／壞值
            // 嗰陣要試埋後備 key——以前 amount="" 擋住 total=59，
            // merchant="" 擋住 store，成筆草稿冇金額／冇商戶。
            for key in ["merchant", "merchant_name", "merchantName",
                        "store", "shop", "payee"] {
                if let merchant = stringValue(object[key], maxLength: 120) {
                    fields.merchant = merchant
                    break
                }
            }
            var rawCurrency: String? = nil
            for key in ["currency", "currency_code", "currencyCode"] {
                if let currency = stringValue(object[key], maxLength: 32) {
                    rawCurrency = currency
                    break
                }
            }
            fields.currencyCode = normalizeCurrency(rawCurrency)
            let amountKeys = ["amount", "total", "total_amount",
                              "totalAmount", "price", "paid"]
            var rawAmount: Any? = nil
            for key in amountKeys {
                if let candidate = object[key], !(candidate is NSNull) {
                    rawAmount = candidate
                    break
                }
            }
            // Round8：currency 欄缺失但 amount 帶貨幣標記（"NT$350"）嗰陣
            // 用標記推斷幣別，唔好靜靜雞當港幣（貴四倍）。
            if rawCurrency == nil {
                for key in amountKeys {
                    if let amountText = object[key] as? String,
                       let inferred = currencyFromAmountMarker(amountText) {
                        fields.currencyCode = inferred
                        break
                    }
                }
            }
            var amount = amountMinor(from: rawAmount,
                                     currencyCode: fields.currencyCode)
            if amount == nil {
                for key in amountKeys {
                    if let candidate = amountMinor(
                        from: object[key],
                        currencyCode: fields.currencyCode) {
                        amount = candidate
                        break
                    }
                }
            }
            fields.amountMinor = amount?.minor
            // Overnight round82 fuzz4：direction／date／account／
            // category 第一個 key 係空／壞值嗰陣要試埋後備 key
            // （round63 修咗 merchant／amount／currency，呢四個
            // 漏咗——direction="" 擋住 type、date="" 擋住
            // transaction_date，草稿方向／日期靜靜雞跌預設）。
            for key in ["direction", "type"] {
                if let direction = directionValue(
                    stringValue(object[key], maxLength: 32)) {
                    fields.direction = direction
                    break
                }
            }
            if fields.direction == nil {
                fields.direction = amount?.impliedDirection
            }
            for key in ["category", "category_name", "categoryName"] {
                if let categoryText = stringValue(object[key], maxLength: 64),
                   let category = category(from: categoryText,
                                           merchant: fields.merchant) {
                    fields.category = category
                    break
                }
            }
            for key in ["date", "transaction_date", "transactionDate",
                        "datetime", "time"] {
                if let date = dateValue(object[key]) {
                    fields.date = date
                    break
                }
            }
            for key in ["account", "payment_method", "paymentMethod",
                        "payment"] {
                if let accountText = stringValue(object[key], maxLength: 60),
                   let account = normalizeAccount(accountText) {
                    fields.accountName = account
                    break
                }
            }
            return fields
        }
        return nil
    }

    private static func hasReceiptKey(_ object: [String: Any]) -> Bool {
        let keys = ["merchant", "merchant_name", "merchantName", "store", "shop", "payee",
                    "amount", "total", "total_amount", "totalAmount", "price", "paid",
                    "currency", "currency_code", "currencyCode", "category",
                    "category_name", "categoryName",
                    "date", "transaction_date", "transactionDate", "datetime", "time",
                    "account", "payment_method", "paymentMethod", "payment",
                    "direction", "type"]
        return keys.contains { object[$0] != nil }
    }

    /// 由每個「{」開始做平衡括號掃描（字串入面嘅括號唔計、跳脫
    /// 引號唔會提早結束字串），回傳候選 object 文字。以前拎第一個
    /// { 到最後一個 }，解釋文字入面有 {}、或者回兩個 object，
    /// 成份 JSON 就爆，成筆辨識失敗。巢狀太深（>32）／object 太大
    /// （>64K）嘅候選跳過，唔好俾畸形回覆拖冧 parser。
    private static func jsonObjectCandidates(from text: String) -> [String] {
        let chars = Array(text)
        var candidates: [String] = []
        var searchFrom = 0
        while searchFrom < chars.count, candidates.count < 8 {
            guard let start = chars[searchFrom...].firstIndex(of: "{") else { break }
            var depth = 0
            var inString = false
            var escaped = false
            var end: Int? = nil
            var index = start
            while index < chars.count {
                let char = chars[index]
                if inString {
                    if escaped {
                        escaped = false
                    } else if char == "\\" {
                        escaped = true
                    } else if char == "\"" {
                        inString = false
                    }
                } else if char == "\"" {
                    inString = true
                } else if char == "{" {
                    depth += 1
                    if depth > 32 { break }
                } else if char == "}" {
                    depth -= 1
                    if depth == 0 {
                        end = index
                        break
                    }
                }
                if index - start > 65_536 { break }
                index += 1
            }
            if let end = end {
                candidates.append(String(chars[start...end]))
            }
            searchFrom = start + 1
        }
        return candidates
    }

    /// 字串欄位正規化：去控制字元／換行（商戶名唔應該有換行，
    /// 亦防 prompt injection 式長文字塞入草稿）、壓縮空白、
    /// 截長度；「null／unknown／未知」一律當冇值。
    private static func stringValue(_ value: Any?, maxLength: Int) -> String? {
        guard let text = value as? String else { return nil }
        // Overnight round52：雙向控制／零寬字元唔係 whitespace
        // 都唔係 controlCharacters，以前淨不可見字元嘅商戶名
        // 照入草稿、夾 bidi 控制嘅名仲可以視覺上扮另一個名。
        // 剝走呢啲格式字元先摺疊空白（ZWJ／變體選擇符保留，
        // 組合 emoji 唔散開）。
        let withoutFormatControls = String(String.UnicodeScalarView(
            text.unicodeScalars.filter { scalar in
                !(0x200B...0x200C).contains(scalar.value)
                    && !(0x200E...0x200F).contains(scalar.value)
                    && !(0x202A...0x202E).contains(scalar.value)
                    && !(0x2066...0x2069).contains(scalar.value)
                    && scalar.value != 0xFEFF
            }))
        let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let collapsed = withoutFormatControls.components(separatedBy: separators)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let lower = collapsed.lowercased()
        // Overnight round63：「Unknown Merchant／未知商店」變體
        // 同純標點欄位以前照入草稿做商戶名。
        if collapsed.isEmpty
            || ["null", "nil", "none", "n/a", "unknown", "unknown merchant",
                "unknown store", "merchant unknown", "no merchant",
                "未知", "未知商戶", "未知商店", "不明"].contains(lower)
            || !collapsed.contains(where: { $0.isLetter || $0.isNumber }) {
            return nil
        }
        return String(collapsed.prefix(maxLength))
    }

    private static func directionValue(_ raw: String?) -> TransactionDirection? {
        guard let raw = raw else { return nil }
        let lower = raw.lowercased()
        // Overnight round63：退稅係真收入要行先過 income tax
        // 支出講法（同語音 parser 一致，Gemini 以前漏咗）；
        // credit／debit 係銀行方向寫法，照認。
        if lower.contains("tax refund") || lower.contains("tax rebate")
            || lower.contains("refund of income tax")
            || raw.contains("退稅") || raw.contains("退税") {
            return .income
        }
        let trimmedLower = lower.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if trimmedLower == "credit" { return .income }
        if trimmedLower == "debit" { return .expense }
        // Overnight round82 fuzz4：「credit card」係付款方式
        // 唔係收入、「debit card」係支出；以前兩樣都回 nil
        // 跌預設方向。
        if lower.contains("credit card") { return .expense }
        if trimmedLower.hasPrefix("debit") { return .expense }
        // Overnight round52：含 refund／income 字眼但係支出嘅
        // 講法行先（同語音 parser 一致）——「non-refundable」
        // 「refundable deposit」「income tax」以前俾 substring
        // 判做收入，草稿方向成筆反轉。
        let expensePhrases = ["non-refundable", "nonrefundable",
                              "non refundable", "no refund", "no-refund",
                              "not refundable", "refundable deposit",
                              "refunds not accepted",
                              "not eligible for refund", "refund policy",
                              "income protection", "income insurance",
                              "income tax", "salary tax",
                              "不可退款", "唔可以退款", "收入稅", "薪俸稅"]
        if expensePhrases.contains(where: { lower.contains($0) }) {
            return .expense
        }
        if lower.contains("refund") || lower.contains("income") || raw.contains("退款")
            || raw.contains("收入") || raw.contains("入賬") {
            return .income
        }
        // Overnight round82 fuzz4：direction="salary／bonus／
        // received"以前回 nil，草稿跌預設支出（語音 parser
        // 一早判收入，Gemini 漏咗）。
        if lower.contains("salary") || lower.contains("wages")
            || lower.contains("bonus") || lower.contains("received")
            || raw.contains("出糧") || raw.contains("薪金")
            || raw.contains("工資") || raw.contains("花紅")
            || raw.contains("回贈") {
            return .income
        }
        if lower.contains("transfer") || raw.contains("轉賬") || raw.contains("轉帳") {
            return .transfer
        }
        if lower.contains("expense") || lower.contains("spending") || lower.contains("purchase")
            || raw.contains("支出") || raw.contains("消費") {
            return .expense
        }
        return nil
    }

    private static func normalizeCurrency(_ raw: String?) -> String {
        guard let raw = raw else { return "HKD" }
        let upper = raw.uppercased()
        // Overnight round82 fuzz4：英文幣名全寫（US dollars）
        // 以前 token 對唔上跌 HKD。
        if upper.contains("US DOLLAR") || upper.contains("U.S. DOLLAR") {
            return "USD"
        }
        if upper.contains("HONG KONG DOLLAR") { return "HKD" }
        if upper.contains("SINGAPORE DOLLAR") { return "SGD" }
        if upper.contains("AUSTRALIAN DOLLAR") { return "AUD" }
        if upper.contains("CANADIAN DOLLAR") { return "CAD" }
        if upper.contains("NEW ZEALAND DOLLAR") { return "NZD" }
        if upper.contains("TAIWAN DOLLAR") { return "TWD" }
        // 特定符號／名稱行先，唔好俾通用「$／¥／元」搶走：
        // NT$ 係台幣唔係港幣、S$ 係坡幣、A$ 係澳元、澳門幣唔係澳元。
        if upper.contains("NT$") || raw.contains("新台幣") || raw.contains("台幣") || raw.contains("臺幣") { return "TWD" }
        // HK$／US$ 要喺 S$ 之前：US$ 入面有 S$，唔好當坡幣。
        if upper.contains("HK$") || raw.contains("港幣") || raw.contains("港元") || raw.contains("香港元") { return "HKD" }
        if upper.contains("US$") || raw.contains("美元") || raw.contains("美金") { return "USD" }
        // Overnight round63：CA$ 含 A$ 以前俾澳元搶走、AU$／
        // CN¥ 認唔到——長標記行先。
        if upper.contains("CA$") { return "CAD" }
        if upper.contains("NZ$") || raw.contains("紐元") || raw.contains("紐幣") { return "NZD" }
        if upper.contains("AU$") { return "AUD" }
        if upper.contains("CN¥") || upper.contains("CN￥") { return "CNY" }
        if upper.contains("JP¥") || upper.contains("JP￥") { return "JPY" }
        if upper.contains("S$") || raw.contains("新加坡") || raw.contains("坡幣") || raw.contains("星幣") { return "SGD" }
        if raw.contains("澳門") { return "MOP" }
        if upper.contains("A$") || raw.contains("澳元") || raw.contains("澳幣") { return "AUD" }
        if upper.contains("C$") || raw.contains("加元") || raw.contains("加幣") { return "CAD" }
        if raw.contains("人民幣") || raw.contains("人仔") { return "CNY" }
        if raw.contains("日圓") || raw.contains("日元") || raw.contains("日幣") || raw.contains("円") { return "JPY" }
        if raw.contains("韓元") || raw.contains("韓圜") || raw.contains("韓圓") || raw.contains("韓幣") { return "KRW" }
        if raw.contains("泰銖") || raw.contains("泰幣") { return "THB" }
        if raw.contains("歐元") || raw.contains("€") { return "EUR" }
        if raw.contains("英鎊") || raw.contains("£") { return "GBP" }
        if raw.contains("瑞士法郎") { return "CHF" }
        if raw.contains("馬幣") || raw.contains("馬來西亞") { return "MYR" }
        if raw.contains("披索") || raw.contains("₱") { return "PHP" }
        if raw.contains("印尼盾") { return "IDR" }
        if raw.contains("越南盾") || raw.contains("₫") { return "VND" }
        if raw.contains("盧比") || raw.contains("₹") { return "INR" }
        if raw.contains("迪拉姆") { return "AED" }
        if raw.contains("₩") { return "KRW" }
        if raw.contains("฿") { return "THB" }
        // ISO 代碼用成個 token 對（唔用子字串，唔好俾「EUROPE」中 EUR、
        // 「AUDI」中 AUD）；RMB／RM／Rp 係常用別名。
        let tokens = upper.components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        for token in tokens {
            if token == "RMB" { return "CNY" }
            if token == "RM" { return "MYR" }
            if token == "RP" { return "IDR" }
            if knownCurrencies.contains(token) { return token }
        }
        // 英文幣名同 ISO 代碼一樣用成個 token 對，唔用子字串：
        // 「EUROPE」唔係 euro、「wonder」唔係 won（CI v33）。
        for token in tokens {
            switch token {
            case "EURO", "EUROS": return "EUR"
            case "YEN": return "JPY"
            case "WON": return "KRW"
            case "BAHT": return "THB"
            case "POUND", "POUNDS": return "GBP"
            case "YUAN": return "CNY"
            default: break
            }
        }
        if raw.contains("¥") || raw.contains("￥") { return "JPY" }
        if raw == "$" || raw == "＄" { return "HKD" }
        // 認唔出但係三個英文字母（例如 KWD）：保留原代碼俾用戶核對，
        // 好過靜靜雞當港幣入錯數；幣別 picker 會照列出嚟。
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count == 3, trimmed.allSatisfy({ $0.isLetter && $0.isASCII }) {
            return trimmed.uppercased()
        }
        return "HKD"
    }

    /// amount 字串入面嘅貨幣標記推斷幣別（currency 欄缺失嗰陣用）。
    private static func currencyFromAmountMarker(_ text: String) -> String? {
        let upper = text.uppercased()
        // Overnight round82 fuzz4：同 normalizeCurrency 一致
        // 認英文幣名全寫同披索／盧比／越南盾符號。
        if upper.contains("US DOLLAR") { return "USD" }
        if upper.contains("HONG KONG DOLLAR") { return "HKD" }
        if upper.contains("SINGAPORE DOLLAR") { return "SGD" }
        if upper.contains("AUSTRALIAN DOLLAR") { return "AUD" }
        if upper.contains("CANADIAN DOLLAR") { return "CAD" }
        if upper.contains("NEW ZEALAND DOLLAR") { return "NZD" }
        if upper.contains("TAIWAN DOLLAR") { return "TWD" }
        if text.contains("₱") { return "PHP" }
        if text.contains("₹") { return "INR" }
        if text.contains("₫") { return "VND" }
        if upper.contains("NT$") || text.contains("台幣") || text.contains("新台幣") { return "TWD" }
        if upper.contains("HK$") || text.contains("港幣") || text.contains("港元") { return "HKD" }
        if upper.contains("US$") || text.contains("美元") { return "USD" }
        // Overnight round63：CA$／NZ$／AU$／C$／CN¥ 同
        // normalizeCurrency 一致，唔好推斷錯幣別。
        if upper.contains("CA$") || upper.contains("C$") { return "CAD" }
        if upper.contains("NZ$") { return "NZD" }
        if upper.contains("AU$") { return "AUD" }
        if upper.contains("CN¥") || upper.contains("CN￥") { return "CNY" }
        if upper.contains("JP¥") || upper.contains("JP￥") { return "JPY" }
        if upper.contains("S$") { return "SGD" }
        if upper.contains("A$") || text.contains("澳元") { return "AUD" }
        if text.contains("澳門") { return "MOP" }
        if text.contains("人民幣") { return "CNY" }
        if text.contains("日圓") || text.contains("日元") || text.contains("円") { return "JPY" }
        if text.contains("韓元") || text.contains("₩") { return "KRW" }
        if text.contains("泰銖") || text.contains("฿") { return "THB" }
        if text.contains("€") { return "EUR" }
        if text.contains("£") { return "GBP" }
        let tokens = upper.components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        for token in tokens where knownCurrencies.contains(token) {
            return token
        }
        if text.contains("¥") { return "JPY" }
        return nil
    }

    /// 金額解析。負數當退款（回絕對值＋impliedDirection=.income），
    /// 唔再當冇金額；bool 唔係金額（JSON true 以前會變 HK$1.00）。
    private static func amountMinor(
        from value: Any?,
        currencyCode: String
    ) -> (minor: Int, impliedDirection: TransactionDirection?)? {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let text = number.stringValue
            let isNegative = text.hasPrefix("-")
            // Round8：數字金額小數位同字串路徑一致——59.005 唔好
            // 四捨五入做 59.01，零小數貨幣有非零小數唔好入帳。
            // Overnight round2：小數位跟 CurrencyMinorUnits
            // （VND／IDR 零位、KWD／BHD／OMR 三位），以前 VND
            // 100000.50 會四捨五入入帳、KWD 10.125 會被拒。
            let unsigned = isNegative ? String(text.dropFirst()) : text
            if !unsigned.contains("e"), !unsigned.contains("E"),
               let dotIndex = unsigned.firstIndex(of: ".") {
                let fraction = unsigned[unsigned.index(after: dotIndex)...]
                let exponent = CurrencyMinorUnits.exponent(for: currencyCode)
                if exponent == 0 {
                    guard fraction.allSatisfy({ $0 == "0" }) else { return nil }
                } else {
                    guard fraction.count <= exponent else { return nil }
                }
            }
            // Overnight round52：科學記數法以前繞過小數位檢查，
            // 「5.9005e1」HKD 靜靜雞四捨五入做 59.01；換算做
            // minor 之後唔係整數就拒絕，同 plain 寫法一致。
            if unsigned.contains("e") || unsigned.contains("E") {
                guard isExactMinorValue(unsigned, currencyCode: currencyCode)
                else { return nil }
            }
            // 統一經 parseAmountMinor：超大數字（1e30）唔 crash、
            // 零小數位貨幣同其他入帳路徑一致。
            guard let minor = SplitCalculator.parseAmountMinor(
                isNegative ? String(text.dropFirst()) : text, currencyCode: currencyCode),
                minor <= maxAmountMinor else { return nil }
            return (minor, isNegative ? .income : nil)
        }
        if let text = value as? String {
            return amountMinor(fromText: text, currencyCode: currencyCode)
        }
        return nil
    }

    private static func amountMinor(
        fromText rawText: String,
        currencyCode: String
    ) -> (minor: Int, impliedDirection: TransactionDirection?)? {
        var text = normalizingDigits(rawText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 負號／括號負數可能喺貨幣標記前面（「-HK$59」
        // 「(HK$59)」），剝標記之前先拎走，唔好誤拒退款金額。
        var isNegative = false
        var forcedDirection: TransactionDirection? = nil
        // Overnight round82 fuzz4：銀行寫法尾巴「59.00 CR／
        // 59.00 DR」、尾隨負號「59.00-」、金額連單位詞
        // 「59 dollars」以前成筆金額解唔到。
        let upperText = text.uppercased()
        if upperText.hasSuffix(" CR") {
            isNegative = true
            text = String(text.dropLast(3))
                .trimmingCharacters(in: .whitespaces)
        } else if upperText.hasSuffix(" DR") {
            forcedDirection = .expense
            text = String(text.dropLast(3))
                .trimmingCharacters(in: .whitespaces)
        } else if text.hasSuffix("-") || text.hasSuffix("−") {
            isNegative = true
            text = String(text.dropLast())
                .trimmingCharacters(in: .whitespaces)
        }
        for unitWord in [" dollars", " dollar", " bucks", " buck"] {
            if text.lowercased().hasSuffix(unitWord) {
                text = String(text.dropLast(unitWord.count))
                    .trimmingCharacters(in: .whitespaces)
                break
            }
        }
        if text.hasPrefix("-") || text.hasPrefix("−") {
            isNegative = true
            text = String(text.dropFirst())
                .trimmingCharacters(in: .whitespaces)
        } else if text.hasPrefix("("), text.hasSuffix(")") {
            isNegative = true
            text = String(text.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespaces)
        }
        // 剝貨幣標記（長嘅行先），剩低必須係純數字寫法。
        let markers = ["HK$", "US$", "NT$", "NZ$", "CA$", "AU$",
                       "S$", "A$", "C$",
                       "HKD", "USD", "CNY", "RMB", "JPY", "KRW", "THB", "EUR", "GBP",
                       "TWD", "SGD", "AUD", "CAD", "MOP", "NZD", "CHF", "MYR",
                       "PHP", "IDR", "VND", "INR", "AED", "KWD", "BHD", "OMR",
                       "港幣", "港元", "人民幣", "日圓", "日元", "韓元", "韓圜",
                       "泰銖", "泰幣", "美元", "歐元", "英鎊", "新台幣", "台幣",
                       "澳門幣", "澳元", "加元", "新加坡元", "馬幣", "披索",
                       "$", "¥", "￥", "円", "₩", "฿", "€", "£", "₱", "₫", "₹", "元"]
        // Overnight round52：貨幣標記只剝頭尾，唔可以成串
        // replacingOccurrences——「12USD34」以前剝走中間 USD
        // 變 1234 照入帳，「1元2」變 12。夾喺數字中間嘅標記
        // 留低俾下面格式驗證拒絕。
        var strippedMarker = true
        while strippedMarker {
            strippedMarker = false
            text = text.trimmingCharacters(in: .whitespaces)
            for marker in markers {
                if text.lowercased().hasPrefix(marker.lowercased()) {
                    text = String(text.dropFirst(marker.count))
                    strippedMarker = true
                } else if text.lowercased().hasSuffix(marker.lowercased()) {
                    text = String(text.dropLast(marker.count))
                    strippedMarker = true
                }
            }
        }
        // Overnight round63：空格只可以係千分位分組——以前
        // 成串空格剝走，「12 34」變 1234、「60 70」變 6070
        // 照入帳。撇號千分位（1'234.50）照收，壞分組拒絕。
        text = text.replacingOccurrences(of: "\u{00A0}", with: " ")
        if text.contains(" ") {
            if matches(text, pattern: #"^[0-9]{1,3}(?: [0-9]{3})+(?:\.[0-9]{1,3})?$"#) {
                text = text.replacingOccurrences(of: " ", with: "")
            } else if matches(text, pattern: #"^[0-9]{1,3}(?: [0-9]{3})+,[0-9]{1,2}$"#) {
                text = text.replacingOccurrences(of: " ", with: "")
                    .replacingOccurrences(of: ",", with: ".")
            } else {
                return nil
            }
        }
        if text.contains("'") || text.contains("\u{2019}") {
            if matches(text, pattern: #"^[0-9]{1,3}(?:['’][0-9]{3})+(?:\.[0-9]{1,3})?$"#) {
                text = text.replacingOccurrences(of: "'", with: "")
                    .replacingOccurrences(of: "\u{2019}", with: "")
            } else {
                return nil
            }
        }
        guard !text.isEmpty, text.count <= 40 else { return nil }
        // 負號亦可能喺標記後面（「HK$-59」）；上面未拎過先拎，
        // 「--59」唔可以變負數入帳。成串唔符合下面任何合法
        // 格式就拒絕，唔抽走字母硬湊數字（「1e30」以前抽剩
        // 「130」、「12abc34」變 1234）。
        if !isNegative, text.hasPrefix("-") || text.hasPrefix("−") {
            isNegative = true
            text = String(text.dropFirst())
        } else if !isNegative, text.hasPrefix("("), text.hasSuffix(")") {
            isNegative = true
            text = String(text.dropFirst().dropLast())
        }
        // 歐洲格式：1.234,56（點千分位＋逗號小數）／12,34（逗號小數）。
        if matches(text, pattern: #"^[0-9]{1,3}(?:\.[0-9]{3})+,[0-9]{1,2}$"#) {
            text = text.replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: ".")
        } else if matches(text, pattern: #"^[0-9]+,[0-9]{1,2}$"#) {
            text = text.replacingOccurrences(of: ",", with: ".")
        }
        let isScientific = matches(text, pattern: #"^[0-9]+(?:\.[0-9]+)?[eE][+-]?[0-9]+$"#)
        // Overnight round2：plain 格式容許到三位小數俾 KWD／
        // BHD／OMR，之後再按 CurrencyMinorUnits 驗證實際位數
        // ——HKD「59.005」仍然拒絕，唔會因為放寬 regex 入帳。
        let isPlain = matches(
            text, pattern: #"^(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,3})?$"#)
        guard isScientific || isPlain else { return nil }
        // 零小數位貨幣（JPY／KRW／VND／IDR）有小數部分只接受
        // .0／.00，「¥1,200.50」唔好四捨五入做 1201 入帳；
        // 其餘貨幣小數位數唔可以超過該貨幣嘅 exponent。
        if !isScientific, let dotIndex = text.firstIndex(of: ".") {
            let fraction = text[text.index(after: dotIndex)...]
            let exponent = CurrencyMinorUnits.exponent(for: currencyCode)
            if exponent == 0 {
                guard fraction.allSatisfy({ $0 == "0" }) else { return nil }
            } else {
                guard fraction.count <= exponent else { return nil }
            }
        }
        // Overnight round52：科學記數法字串同數字路徑一致，
        // minor 唔係整數（「5.9005e1」HKD）就拒絕，唔四捨五入。
        if isScientific {
            guard isExactMinorValue(text, currencyCode: currencyCode)
            else { return nil }
        }
        guard let minor = SplitCalculator.parseAmountMinor(
            text.replacingOccurrences(of: ",", with: ""), currencyCode: currencyCode),
            minor <= maxAmountMinor else { return nil }
        return (minor, forcedDirection ?? (isNegative ? .income : nil))
    }

    /// 科學記數法金額換算做 minor units 之後係咪啱啱整數
    /// （Decimal 精確計，唔經 Double）。
    private static func isExactMinorValue(
        _ text: String, currencyCode: String
    ) -> Bool {
        guard let value = Decimal(
            string: text, locale: Locale(identifier: "en_US_POSIX")),
            !value.isNaN else { return false }
        var scaled = value
        for _ in 0..<CurrencyMinorUnits.exponent(for: currencyCode) {
            scaled *= 10
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return rounded == scaled
    }

    private static func matches(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return false }
        return match.range.location == 0 && match.range.length == range.length
    }

    /// 全形數字／標點同阿拉伯-印度數字轉半形 ASCII，唔好因為
    /// 「１２３．４５」個小數點被抽走變 12345。
    private static func normalizingDigits(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xFF01...0xFF5E:
                if let converted = UnicodeScalar(scalar.value - 0xFEE0) {
                    result.unicodeScalars.append(converted)
                }
            case 0x0660...0x0669:
                result.append(String(scalar.value - 0x0660))
            case 0x06F0...0x06F9:
                result.append(String(scalar.value - 0x06F0))
            case 0x066B:
                result.append(".")
            case 0x066C, 0x00A0:
                result.append(" ")
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func category(from raw: String, merchant: String) -> ExpenseCategory? {
        if let exact = ExpenseCategory(rawValue: raw) {
            return exact
        }
        // 簡體中文分類（Gemini 偶爾回簡體）：餐饮／购物／娱乐…
        let simplifiedMap: [String: ExpenseCategory] = [
            "餐饮": .dining, "饮食": .dining, "交通": .transport,
            "超市": .supermarket, "便利店": .convenience, "购物": .shopping,
            "娱乐": .entertainment, "医疗": .medical, "家居水电": .home,
            "家居": .home, "教育": .education, "杂费": .misc, "杂项": .misc,
            "宠物": .misc, "宠物美容": .misc,
            // Round19：長者照顧簡體分類歸醫療（跟 parser 慣例）。
            "长者医疗": .medical, "养老": .medical, "护老": .medical,
            // Round22：養車簡體分類歸交通（跟 parser 慣例）。
            "汽车": .transport, "养车": .transport, "车保": .transport,
            "牌费": .transport, "停车": .transport, "油费": .transport,
            // Round23：業主／按揭簡體分類歸家居水電（跟 parser 慣例）。
            "按揭": .home, "供楼": .home, "楼按": .home,
            "管理费": .home, "装修": .home, "家居保险": .home,
            "服饰": .clothing, "服装": .clothing, "订阅": .subscription,
            "社交": .social, "美容": .beauty, "工资": .salary, "薪金": .salary,
            "其他": .other
        ]
        if let mapped = simplifiedMap[raw] { return mapped }
        let lower = raw.lowercased()
        let englishMap: [(ExpenseCategory, [String])] = [
            // Round18：pet food／veterinary／grooming 歸雜費，
            // 唔好俾下面 dining 嘅 "food"／medical 嘅 "clinic" 搶走。
            (.misc, ["pet care", "pet food", "pets", "veterinary", "grooming"]),
            (.dining, ["dining", "food", "restaurant", "meal", "cafe", "coffee"]),
            // Round22：car insurance／parking／petrol 歸交通，唔好俾
            // 下面 home 嘅 "insurance" 搶走車保收據。
            (.transport, ["transport", "travel", "transit", "taxi", "bus", "train",
                          "car insurance", "car park", "parking", "petrol",
                          "fuel", "toll", "vehicle"]),
            (.supermarket, ["supermarket", "grocery", "groceries"]),
            (.convenience, ["convenience"]),
            (.shopping, ["shopping", "retail", "store"]),
            (.entertainment, ["entertainment", "movie", "game"]),
            (.medical, ["medical", "health", "clinic", "pharmacy"]),
            // Round23：mortgage／management fee／renovation 歸
            // 家居水電，唔好跌做其他（car insurance 喺上面交通行先）。
            (.home, ["home", "utilities", "utility", "rent",
                     "mortgage", "management fee", "renovation",
                     "property management"]),
            (.education, ["education", "school", "course", "tuition", "tutorial"]),
            (.clothing, ["clothing", "fashion", "apparel"]),
            (.subscription, ["subscription"]),
            (.social, ["social", "gift"]),
            (.beauty, ["beauty", "cosmetic"]),
            (.salary, ["salary", "income"]),
            (.misc, ["misc", "miscellaneous"]),
            (.other, ["other"])
        ]
        for (category, keywords) in englishMap where keywords.contains(where: { lower.contains($0) }) {
            return category
        }
        // 中文但唔係 raw value（例如「飲食」）：用返本機規則分類兜底。
        let ruled = BankMessageParser.category(merchant: merchant, message: raw)
        return ruled == .other && merchant.isEmpty ? nil : ruled
    }

    private static func dateValue(_ value: Any?) -> Date? {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            // Epoch 秒／毫秒（Gemini 偶爾回 timestamp 數字）。
            var seconds = number.doubleValue
            if seconds > 100_000_000_000 { seconds /= 1000 }
            guard seconds.isFinite else { return nil }
            return saneDate(Date(timeIntervalSince1970: seconds))
        }
        guard let text = stringValue(value, maxLength: 64) else { return nil }
        return parseDate(text)
    }

    /// 日期合理範圍：2000 年之前／未來超過 7 日嘅收據日期多數係
    /// 誤讀（9999-12-31、1970-01-01），當冇日期，草稿用今日俾用戶改，
    /// 唔好入一筆去到統計爆炸嘅年份。
    private static func saneDate(_ date: Date) -> Date? {
        let earliest = Date(timeIntervalSince1970: 946_684_800) // 2000-01-01 UTC
        let latest = Date().addingTimeInterval(7 * 86_400)
        guard date >= earliest, date <= latest else { return nil }
        return date
    }

    private static func parseDate(_ raw: String) -> Date? {
        let isoFormats: [ISO8601DateFormatter.Options] = [
            [.withInternetDateTime, .withFractionalSeconds],
            [.withInternetDateTime]
        ]
        for options in isoFormats {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: raw) {
                return saneDate(date)
            }
        }
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd HH:mm",
            "yyyy/MM/dd",
            "yyyy.MM.dd HH:mm",
            "yyyy.MM.dd",
            "yyyy年M月d日 HH:mm",
            "yyyy年M月d日",
            "yyyy-MM-dd",
            "yyyyMMdd",
            // 香港寫法日／月／年（外國收據 Gemini 偶爾照抄原格式）。
            "dd/MM/yyyy HH:mm",
            "dd/MM/yyyy",
            "dd-MM-yyyy",
            // Overnight round63：美式日期排喺香港日／月之後
            // （12/15/2026 先認到，05/06 照日／月），英文月名
            // 寫法（15 Dec 2026）一齊補。
            "MM/dd/yyyy HH:mm",
            "MM/dd/yyyy",
            "dd MMM yyyy HH:mm",
            "dd MMM yyyy",
            "MMM dd, yyyy",
            "yyyy-MM-dd'T'HH:mm:ss.SSS"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            formatter.dateFormat = format
            formatter.isLenient = false
            if let date = formatter.date(from: raw) {
                return saneDate(date)
            }
        }
        return nil
    }

    private static func normalizeAccount(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if presetAccounts.contains(trimmed) { return trimmed }
        let lower = trimmed.lowercased()
        if lower.contains("cash") || trimmed.contains("現金") { return "現金" }
        let inferred = BankMessageParser.inferAccountName(sender: nil, message: trimmed)
        // infer 唔出會回「現金」；原文唔係現金相關字眼就保留原文做自訂戶口名
        // （已喺 stringValue 截到 60 字，唔會塞爆戶口 picker）。
        if inferred != "現金" { return inferred }
        return trimmed
    }
}

// MARK: - 貼上文字日期抽取（純函數）

/// 貼上銀行訊息入面嘅完整日期（連年份）：以前貼上解析一律用今日做
/// 交易日期，貼舊訊息會入錯日，收據配對（±3 日）同疑似重複（±1 日）
/// 亦跟住錯。只認有年份嘅日期；到期日／還款日／有效期前面嘅日期
/// 唔係交易日期，跳過；未來超過 2 日／2000 年之前唔用。
enum PastedTextDateParser {
    static func extractDate(from text: String, now: Date = Date()) -> Date? {
        let pattern = #"(20[0-9]{2})[-/.]([0-9]{1,2})[-/.]([0-9]{1,2})(?:[ T]([0-9]{1,2}):([0-9]{2}))?|([0-9]{1,2})/([0-9]{1,2})/(20[0-9]{2})(?:[ T]([0-9]{1,2}):([0-9]{2}))?|(20[0-9]{2})年([0-9]{1,2})月([0-9]{1,2})日(?:\s*([0-9]{1,2}):([0-9]{2}))?|(?<![0-9])(20[0-9]{2})([0-9]{2})([0-9]{2})(?![0-9])|(?<![0-9])([0-9]{2})([0-9]{2})(20[0-9]{2})(?![0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        let skipKeywords = ["到期", "還款日", "繳費限期", "付款限期", "有效期", "生日",
                            "due", "expiry", "expire", "valid until"]
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let contextStart = max(0, match.range.location - 24)
            // 只睇同一個分句（上一個，。;；換行之後）嘅 context：
            // 「還款到期日 12-20，於 12-10 簽賬」嘅到期唔應該
            // 誤傷後面嗰個真交易日期。
            let rawContext = nsText.substring(
                with: NSRange(location: contextStart, length: match.range.location - contextStart))
            let context = (rawContext.components(
                separatedBy: CharacterSet(charactersIn: "，。;；\n")).last ?? "").lowercased()
            if skipKeywords.contains(where: { context.contains($0) }) { continue }
            func group(_ index: Int) -> Int? {
                guard index < match.numberOfRanges else { return nil }
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return nil }
                return Int(nsText.substring(with: range))
            }
            let year: Int?
            let month: Int?
            let day: Int?
            let hour: Int
            let minute: Int
            if let y = group(1) {
                year = y; month = group(2); day = group(3)
                hour = group(4) ?? 12; minute = group(5) ?? 0
            } else if let y = group(8) {
                day = group(6); month = group(7); year = y
                hour = group(9) ?? 12; minute = group(10) ?? 0
            } else if let y = group(11) {
                year = y; month = group(12); day = group(13)
                hour = group(14) ?? 12; minute = group(15) ?? 0
            } else if let y = group(16) {
                year = y; month = group(17); day = group(18)
                hour = 12; minute = 0
            } else if let y = group(21) {
                day = group(19); month = group(20); year = y
                hour = 12; minute = 0
            } else {
                continue
            }
            guard let year = year, let month = month, let day = day,
                  (1...12).contains(month), (1...31).contains(day),
                  (0...23).contains(hour), (0...59).contains(minute) else { continue }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            components.hour = hour
            components.minute = minute
            guard let date = calendar.date(from: components) else { continue }
            // Calendar 會將 2 月 30 日滾去 3 月：roundtrip 驗證拒絕。
            let roundtrip = calendar.dateComponents([.year, .month, .day], from: date)
            guard roundtrip.year == year, roundtrip.month == month, roundtrip.day == day else { continue }
            guard date >= Date(timeIntervalSince1970: 946_684_800),
                  date <= now.addingTimeInterval(2 * 86_400) else { continue }
            return date
        }
        return nil
    }
}

// MARK: - 見圖入帳主畫面

struct ImageCaptureView: View {
    /// 入帳／貼相成功之後通知上層（例如收起 sheet）。可選。
    var onSaved: (() -> Void)? = nil
    /// v4.1.127：sheet 呈現嗰陣自己包 NavigationStack，先有凍結頂欄
    /// （取消左上／入帳右上）；設定推入嗰陣已經喺 stack 入面，唔好巢狀包，
    /// 保留系統返回掣，右上入帳照出。
    var isPresentedAsSheet = false

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @ObservedObject private var pinGate = AIPinGate.shared
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var batchProgress = ""
    @State private var batchResults: [String] = []
    @State private var showCamera = false
    @State private var imageJPEGData: Data? = nil
    @State private var isRecognizing = false
    @State private var hasDraft = false
    @State private var statusMessage = ""
    @State private var errorMessage = ""

    // 草稿欄位（全部可改，改完先入待確認）
    @State private var merchant = ""
    @State private var amountText = ""
    @State private var currencyCode = "HKD"
    @State private var category: ExpenseCategory = .other
    // Round123 fuzz：現金隱藏咗就預設第一個未隱藏戶口，
    // 唔好手填草稿入完隱藏戶口唔見。
    @State private var accountName = AccountBalanceCalculator
        .defaultAccountName()
    @State private var direction: TransactionDirection = .expense
    @State private var draftDate = Date()
    @State private var note = ""
    @State private var rawMessageText: String? = nil
    // Round10：貼上文字草稿保留原訊息指紋＋轉賬目的地——以前入帳用
    // 隨機 UUID，同一條訊息貼兩次入兩筆；八達通增值目的地亦會唔見。
    @State private var draftFingerprint: String? = nil
    @State private var draftDestinationAccount = ""

    // 貼上文字後備（未解鎖／辨識失敗嗰陣用），預設收埋
    // Round8：揀相／辨識競態代號，慢嗰張唔好覆蓋新嗰張。
    @State private var loadGeneration = 0
    @State private var showPasteForm = false
    @State private var pastedText = ""
    @State private var showMoreFields = false

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var draftAmountMinor: Int? {
        // 經 parseAmountMinor 擋 inf／超長數字貼上；KRW 零小數位。
        SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode)
    }

    private var receiptMatches: [LedgerTransaction] {
        // 退款／轉賬草稿唔好配對去支出交易貼相（配對只列已確認支出）。
        guard hasDraft, imageJPEGData != nil, direction == .expense,
              let amountMinor = draftAmountMinor else { return [] }
        return ReceiptMatcher.matches(
            merchant: merchant,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            date: draftDate,
            ledgerName: FeatureStore.currentLedger,
            in: transactions
        )
    }

    private var suspectedDuplicateCount: Int {
        guard hasDraft, let amountMinor = draftAmountMinor else { return 0 }
        // Round10：要埋幣別＋方向＋帳本——USD 100 草稿唔應該因為有
        // HKD 100 支出／退款收入／另一個帳本嘅紀錄就出重複警告。
        return DuplicateDetector.suspectedDuplicates(
            merchant: merchant,
            amountMinor: amountMinor,
            date: draftDate,
            currencyCode: currencyCode,
            direction: direction,
            in: FeatureStore.inCurrentLedger(transactions)
        ).count
    }

    private var accountOptions: [String] {
        // Round123 fuzz：按身份去重＋隱藏戶口唔入 picker，
        // 同交易編輯器同一把尺；草稿現值（辨識／貼上訊息
        // 指明嘅戶口）就算隱藏都保留，唔好 picker 變空白
        // 或者靜靜改去第二個戶口。
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts
                + transactions.map { $0.accountName }
                + [accountName],
            preservingExact: [accountName],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    private var currencyOptions: [String] {
        var options = ["HKD", "CNY", "JPY", "KRW", "THB", "USD", "EUR", "GBP",
                       "TWD", "SGD", "AUD", "CAD", "MOP", "NZD", "CHF", "MYR",
                       "PHP", "IDR", "VND", "INR", "AED"]
        if !options.contains(currencyCode) {
            options.append(currencyCode)
        }
        return options
    }

    var body: some View {
        if isPresentedAsSheet {
            NavigationStack { content }
        } else {
            content
        }
    }

    private var content: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Form {
                photoSection
                if !pinGate.unlocked {
                    lockedSection
                }
                if hasDraft {
                    draftSection
                    if !receiptMatches.isEmpty {
                        receiptMatchSection
                    }
                }
                pasteSection
                if !statusMessage.isEmpty || !errorMessage.isEmpty {
                    Section {
                        if !statusMessage.isEmpty {
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundStyle(Theme.income)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !errorMessage.isEmpty {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(Theme.expense)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .tint(Theme.accent)
        }
        // GH333/334：貼上文字欄鍵盤以前冇「完成」toolbar（ContentView
        // 外層嗰個入唔到 sheet），鍵盤遮住「本機解析做草稿」掣，
        // 用戶／UI test 撳落去都係撳中鍵盤，解析永遠唔發生。
        .keyboardDismissable()
        .navigationTitle(t("見圖入帳", "Scan to log"))
        .navigationBarTitleDisplayMode(.inline)
        // v4.1.127：凍結頂欄——碌到收據配對／貼上文字嗰陣，
        // 取消同入帳都喺頂欄撳到，唔使碌返上草稿 section。
        // 入帳掣冇草稿／金額唔啱／辨識緊就 disabled，同表單入面嗰粒一致。
        .toolbar {
            if isPresentedAsSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    saveNewTransaction()
                } label: {
                    Text(t("入帳", "Save")).font(.headline)
                }
                .disabled(!hasDraft || draftAmountMinor == nil || isRecognizing)
                .accessibilityLabel(t("入帳（待確認）", "Save (pending)"))
            }
        }
        .onAppear {
            pinGate.refresh()
            if !pinGate.unlocked {
                showPasteForm = true
            }
        }
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task { @MainActor in
                if newItems.count == 1, let only = newItems.first {
                    await loadPickedPhoto(only)
                } else {
                    await processBatchPhotos(Array(newItems.prefix(10)))
                }
            }
        }
        .onChange(of: currencyCode) { oldCode, newCode in
            // Overnight round39：同編輯頁／收據 OCR 一致，切貨幣
            // 按新小數位重寫草稿金額——以前 JPY 45000 草稿切
            // HKD 變 HKD 45000.00，入帳差 100 倍。辨識／貼上
            // 套用嗰陣 amountText 之後會俾新金額覆寫，唔受影響。
            if let converted = SplitCalculator.convertedAmountText(
                amountText, from: oldCode, to: newCode) {
                amountText = converted
            }
        }
        #if canImport(UIKit)
        .sheet(isPresented: $showCamera) {
            CameraImagePicker { image in
                Task { @MainActor in
                    await handlePickedImage(image)
                }
            }
            .ignoresSafeArea()
        }
        #endif
    }

    // MARK: 揀相／影相

    private var photoSection: some View {
        Section(t("收據／付款截圖", "Receipt / payment screenshot")) {
            if let imageJPEGData = imageJPEGData,
               let uiImage = UIImage(data: imageJPEGData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel(t("已揀嘅收據相片", "Selected receipt photo"))
            }
            PhotosPicker(selection: $pickerItems, maxSelectionCount: 10, matching: .images) {
                Label(
                    imageJPEGData == nil
                        ? t("揀相片（可批次揀最多 10 張）", "Choose photos (batch, up to 10)")
                        : t("換相／批次揀最多 10 張", "Choose another / batch up to 10"),
                    systemImage: "photo.on.rectangle"
                )
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(isRecognizing)
            #if canImport(UIKit)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    // Round8：相機權限已拒絕就唔好開黑屏相機，
                    // 講明去設定開或者改用揀相。
                    if CameraPermissionAction.action(
                        for: AVCaptureDevice.authorizationStatus(for: .video))
                        == .showDeniedMessage {
                        errorMessage = t("冇相機權限，影唔到相。請去系統設定開啟相機權限，或者用上面揀相片。",
                                         "No camera permission. Enable camera access in System Settings, or choose a photo above instead.")
                    } else {
                        showCamera = true
                    }
                } label: {
                    Label(t("影相", "Take a photo"), systemImage: "camera")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(isRecognizing)
            }
            #endif
            if !batchProgress.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(batchProgress).font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            ForEach(batchResults, id: \.self) { line in
                Text(line).font(.caption).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isRecognizing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(t("Gemini 辨識緊…", "Gemini is reading the image…"))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            } else if imageJPEGData != nil, pinGate.unlocked {
                Button {
                    Task { @MainActor in
                        await recognizeCurrentImage()
                    }
                } label: {
                    Label(t("重新辨識", "Recognise again"), systemImage: "sparkles")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
            Text(pinGate.unlocked
                ? t("相片會經轉發傳去 Gemini 辨識商戶、金額、日期；辨識結果只係草稿，核對修改完先入待確認，相片會貼住嗰筆交易。",
                    "The photo is sent via the relay to Gemini to read the merchant, amount and date. The result is only a draft — check and edit it before saving to pending; the photo stays attached to that transaction.")
                : t("未解鎖 Gemini 嗰陣唔會上傳相片：可以照揀相貼住手填，或者用下面貼上文字。",
                    "While Gemini is locked, no photo is uploaded: you can still attach a photo and fill the fields in yourself, or paste text below."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 未解鎖提示

    private var lockedSection: some View {
        Section {
            Label(
                t("Gemini 未解鎖，見圖辨識用唔到", "Gemini is locked — image recognition is unavailable"),
                systemImage: "lock.fill"
            )
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            Text(t("去「設定 → AI 及私隱」入 developer 密碼解鎖之後，先可以用 Gemini 睇圖入帳。未解鎖期間可以用下面貼上銀行訊息文字，本機解析，唔上傳。",
                   "Unlock Gemini in Settings → AI & Privacy with the developer PIN to use image recognition. Until then, paste a bank message below — it is parsed on-device, nothing is uploaded."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 草稿（可修改）

    private var draftSection: some View {
        Section(t("草稿（核對／修改後入待確認）", "Draft (check / edit, then save to pending)")) {
            if suspectedDuplicateCount > 0 {
                HStack(spacing: 8) {
                    DuplicateBadgeView(count: suspectedDuplicateCount)
                    Text(t("同商戶同金額、±1 日內已經有紀錄，可能係同一筆，入帳前睇清楚。",
                           "Same merchant and amount within ±1 day already exists — this may be the same purchase. Check before saving."))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            TextField(t("商戶", "Merchant"), text: $merchant)
                .foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                TextField(t("金額", "Amount"), text: $amountText)
                    .keyboardType(.decimalPad)
                    .foregroundStyle(Theme.text)
                Picker(t("幣別", "Currency"), selection: $currencyCode) {
                    ForEach(currencyOptions, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Picker(t("分類", "Category"), selection: $category) {
                ForEach(ExpenseCategory.allCases) { item in
                    Text(item.localizedLabel).tag(item) // Round16：英文模式唔好顯示／讀中文分類名
                }
            }
            Picker(t("戶口", "Account"), selection: $accountName) {
                ForEach(accountOptions, id: \.self) { name in
                    Text(DisplayNames.localized(name)).tag(name)
                }
            }
            DatePicker(
                t("交易日期", "Transaction date"),
                selection: $draftDate,
                displayedComponents: [.date, .hourAndMinute]
            )
            DisclosureGroup(isExpanded: $showMoreFields) {
                Picker(t("類型", "Type"), selection: $direction) {
                    ForEach(TransactionDirection.allCases) { item in
                        Text(item.localizedLabel).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                TextField(t("備註", "Note"), text: $note)
                    .foregroundStyle(Theme.text)
            } label: {
                Text(t("更多（類型／備註）", "More (type / note)"))
                    .foregroundStyle(Theme.text)
            }
            Button {
                saveNewTransaction()
            } label: {
                Text(t("入帳（待確認）", "Save (pending)"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(draftAmountMinor == nil || isRecognizing ? Theme.cardLight : Theme.accentFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(draftAmountMinor == nil || isRecognizing)
            if draftAmountMinor == nil {
                Text(t("要填啱金額先入到帳。", "Enter a valid amount to save."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 收據配對

    private var receiptMatchSection: some View {
        Section(t("收據配對：可能係同一筆", "Receipt match: may be the same purchase")) {
            Text(t("以下已確認交易同金額、±3 日內、商戶相近。可以貼相去現有嗰筆，唔使開新交易；唔係同一筆就照上面入新帳。",
                   "These confirmed transactions have the same amount within ±3 days and a similar merchant. Attach the photo to the existing one instead of creating a new transaction — or save as new above if it is a different purchase."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(receiptMatches, id: \.fingerprint) { match in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(match.merchant)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.text)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: match)))
                            .font(.subheadline)
                            .foregroundStyle(match.direction == .income ? Theme.income : Theme.expense)
                            .lineLimit(1)
                    }
                    Text(LedgerFormat.dateTimeText(match.createdAt)
                        + "・" + DisplayNames.localized(match.accountName)
                        + "・" + DisplayNames.localized(match.categoryRaw)
                        + (match.receiptPhotoData == nil
                            ? ""
                            : t("・已有收據相", "・already has a receipt photo")))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        attachPhoto(to: match)
                    } label: {
                        Label(
                            match.receiptPhotoData == nil
                                ? t("貼相去呢筆", "Attach photo to this one")
                                : t("用呢張相取代佢嘅收據相", "Replace its receipt photo with this one"),
                            systemImage: "paperclip"
                        )
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .disabled(isRecognizing)
                }
                .padding(.vertical, 2)
            }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: 貼上文字後備

    private var pasteSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showPasteForm) {
                TextEditor(text: $pastedText)
                    .frame(minHeight: 88)
                    .foregroundStyle(Theme.text)
                    .scrollContentBackground(.hidden)
                    .background(Theme.cardLight)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel(t("貼上銀行訊息文字", "Paste bank message text"))
                Button {
                    parsePastedText()
                } label: {
                    Label(t("本機解析做草稿", "Parse on-device into a draft"), systemImage: "text.magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text(t("貼銀行／付款 app 嘅訊息文字，本機解析商戶同金額，唔上傳。解析結果同樣係草稿，核對完先入待確認。",
                       "Paste a bank / payment app message; merchant and amount are parsed on-device, nothing is uploaded. The result is a draft to check before saving to pending."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Label(t("貼上文字入帳", "Log from pasted text"), systemImage: "doc.on.clipboard")
                    .foregroundStyle(Theme.text)
            }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - 相片處理


    // v4.1.201 批次揀相：逐張辨識、逐張入待確認；失敗標明唔阻其他；
    // 同商戶同金額同分鐘（CaptureSaveGuard 簽名）對現有交易＋本批去重。
    @MainActor
    private func processBatchPhotos(_ items: [PhotosPickerItem]) async {
        loadGeneration += 1
        let generation = loadGeneration
        batchResults = []
        errorMessage = ""; statusMessage = ""; hasDraft = false
        guard pinGate.unlocked else {
            batchResults = items.indices.map { i in
                t("第 \(i + 1)/\(items.count) 張：Gemini 未解鎖，冇上傳、冇入帳。",
                  "Photo \(i + 1)/\(items.count): Gemini locked — not uploaded, not saved.")
            }
            return
        }
        isRecognizing = true
        defer { if generation == loadGeneration { isRecognizing = false; batchProgress = "" } }
        var seen = Set(FeatureStore.inCurrentLedger(transactions)
            .filter { !$0.isTrashed }
            .map { CaptureSaveGuard.signature(merchant: $0.merchant, amountMinor: $0.amountMinor, currencyCode: $0.currencyCode, date: $0.createdAt, direction: $0.direction) })
        var seenImages = Set<Data>()
        var saved = 0
        for (index, item) in items.enumerated() {
            guard generation == loadGeneration else { return }
            batchProgress = t("批次辨識緊 \(index + 1)/\(items.count)…",
                              "Batch reading \(index + 1)/\(items.count)…")
            let label = t("第 \(index + 1)/\(items.count) 張", "Photo \(index + 1)/\(items.count)")
            guard let data = try? await item.loadTransferable(type: Data.self),
                  data.count <= 64 * 1024 * 1024,
                  let image = UIImage(data: data),
                  let jpeg = Self.downscaledJPEGData(from: image) else {
                batchResults.append(label + t("：讀唔到相片，跳過。", ": couldn't read photo, skipped."))
                continue
            }
            if seenImages.contains(jpeg) {
                batchResults.append(label + t("：同批入面重複相片，跳過。", ": duplicate photo in this batch, skipped."))
                continue
            }
            seenImages.insert(jpeg)
            imageJPEGData = jpeg
            let outcome = await Self.geminiVisionReply(jpegData: jpeg)
            guard generation == loadGeneration else { return }
            guard case .success(let replyText) = outcome,
                  let fields = GeminiReceiptParser.parse(replyText),
                  !fields.isEmptyDraft,
                  let amountMinor = fields.amountMinor, amountMinor > 0 else {
                batchResults.append(label + t("：辨識失敗／抽唔到金額，跳過（其他照處理）。",
                                              ": recognition failed / no amount, skipped (others continue)."))
                continue
            }
            let direction = fields.direction ?? .expense
            let date = fields.date ?? Date()
            let merchantName = fields.merchant.isEmpty ? BankMessageParser.unknownMerchant : fields.merchant
            let signature = CaptureSaveGuard.signature(merchant: merchantName, amountMinor: amountMinor, currencyCode: fields.currencyCode, date: date, direction: direction)
            if seen.contains(signature) {
                batchResults.append(label + t("：疑似重複（同商戶同金額），跳過冇入帳。",
                                              ": likely duplicate (same merchant and amount), skipped."))
                continue
            }
            let transaction = LedgerTransaction(
                createdAt: date, amountMinor: amountMinor, currencyCode: fields.currencyCode,
                direction: direction, merchant: merchantName,
                category: fields.category ?? BankMessageParser.category(merchant: merchantName, message: ""),
                rawMessage: nil, fingerprint: UUID().uuidString, needsReview: true,
                source: .manual, status: .pending,
                accountName: fields.accountName ?? AccountBalanceCalculator.defaultAccountName(),
                note: t("見圖入帳（批次）", "From photo (batch)"), receiptPhotoData: jpeg)
            transaction.ledgerName = FeatureStore.currentLedger
            modelContext.insert(transaction)
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                batchResults.append(label + t("：儲存失敗，跳過。", ": save failed, skipped."))
                continue
            }
            seen.insert(signature)
            saved += 1
            batchResults.append(label + "：✓ " + merchantName + " "
                + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: fields.currencyCode))
                + t(" 已入待確認", " added to pending"))
        }
        batchProgress = ""
        statusMessage = t("批次完成：\(saved)/\(items.count) 張已入待確認，失敗／重複見上面逐張結果。",
                          "Batch done: \(saved)/\(items.count) added to pending; failures/duplicates listed above.")
        if saved > 0 { onSaved?() }
    }

    @MainActor
    private func loadPickedPhoto(_ item: PhotosPickerItem) async {
        loadGeneration += 1
        let generation = loadGeneration
        // 超大原檔（例如 ProRAW／超長截圖）唔好成份解碼塞爆記憶體。
        guard let data = try? await item.loadTransferable(type: Data.self),
              data.count <= 64 * 1024 * 1024,
              let image = UIImage(data: data) else {
            if generation == loadGeneration {
                errorMessage = t("讀唔到相片，請揀過另一張。", "Couldn't read that photo — please choose another one.")
            }
            return
        }
        // load 期間用戶揀咗另一張：呢張作廢。
        guard generation == loadGeneration else { return }
        await handlePickedImage(image)
    }

    @MainActor
    private func handlePickedImage(_ image: UIImage) async {
        loadGeneration += 1
        errorMessage = ""
        statusMessage = ""
        guard let jpeg = Self.downscaledJPEGData(from: image) else {
            errorMessage = t("處理唔到呢張相，請揀過另一張。", "Couldn't process that photo — please choose another one.")
            return
        }
        imageJPEGData = jpeg
        if pinGate.unlocked {
            await recognizeCurrentImage()
        } else {
            // 未解鎖：唔上傳。開一張空白草稿俾用戶手填，相片照貼。
            if !hasDraft {
                resetDraftFields(noteText: t("見圖入帳（手填）", "From photo (filled in manually)"))
            }
            hasDraft = true
            statusMessage = t("Gemini 未解鎖，冇上傳相片。請手填下面欄位，或者用貼上文字解析。",
                              "Gemini is locked, so the photo was not uploaded. Fill in the fields below, or parse pasted text instead.")
        }
    }

    /// 縮圖＋JPEG byte 封頂經 CaptureImagePolicy／ReceiptImageProcessor
    /// （renderer scale=1 真像素、長收據按像素總量縮、修正方向）。
    /// 以前 renderer 冇 set scale，@3x 機「1600」變 4800px 儲存爆大。
    private static func downscaledJPEGData(from image: UIImage) -> Data? {
        ReceiptImageProcessor.jpegData(from: image)
    }

    // MARK: - Gemini vision（經 relay，格式跟 AIChatView.geminiAnswer）

    @MainActor
    private func recognizeCurrentImage() async {
        guard pinGate.unlocked else {
            errorMessage = t("Gemini 未解鎖，唔會上傳相片辨識。", "Gemini is locked — the photo will not be uploaded for recognition.")
            return
        }
        guard let jpeg = imageJPEGData else { return }
        let generation = loadGeneration
        isRecognizing = true
        errorMessage = ""
        statusMessage = ""
        defer { if generation == loadGeneration { isRecognizing = false } }

        let outcome = await Self.geminiVisionReply(jpegData: jpeg)
        // 辨識期間用戶換咗相：舊結果作廢，唔好套落新相度。
        guard generation == loadGeneration, imageJPEGData == jpeg else { return }
        switch outcome {
        case .success(let replyText):
            guard let fields = GeminiReceiptParser.parse(replyText),
                  !fields.isEmptyDraft else {
                // Gemini 回咗但乜都抽唔到：唔好標籤做「辨識完成」。
                openManualDraftIfNeeded()
                errorMessage = t("Gemini 睇唔清呢張相，抽唔到商戶同金額。相片已保留，可以影清楚啲再撳「重新辨識」，或者手填下面欄位。",
                                 "Gemini couldn't make out a merchant or amount from this photo. The photo is kept — try a clearer photo and tap Recognise again, or fill in the fields below.")
                showPasteForm = true
                return
            }
            applyDraft(fields)
            statusMessage = t("辨識完成，請核對商戶、金額、幣別、分類、戶口同日期先入帳。",
                              "Recognition done — please check the merchant, amount, currency, category, account and date before saving.")
        case .blocked:
            openManualDraftIfNeeded()
            errorMessage = t("呢張相俾辨識服務擋咗，冇辨識到。相片已保留，可以裁剪到淨係收據部分再試，或者手填下面欄位。",
                             "The recognition service blocked this image, so nothing was read. The photo is kept — try cropping to just the receipt, or fill in the fields below.")
            showPasteForm = true
        case .httpError(let statusCode):
            openManualDraftIfNeeded()
            if statusCode == 0 {
                errorMessage = t("冇網絡或者連接逾時，相片冇上傳成功。相片已保留，連返網再撳「重新辨識」，或者手填下面欄位。",
                                 "No network or the connection timed out, so the photo wasn't uploaded. The photo is kept — reconnect and tap Recognise again, or fill in the fields below.")
            } else if statusCode == 429 {
                errorMessage = t("Gemini 配額／流量暫時用滿，辨識唔到。相片已保留，遲啲再撳「重新辨識」，或者手填下面欄位。",
                                 "Gemini quota / rate limit reached, so the image wasn't read. The photo is kept — tap Recognise again later, or fill in the fields below.")
            } else if statusCode == 401 || statusCode == 403 {
                errorMessage = t("辨識服務授權失敗，冇上傳成功。相片已保留，可以手填下面欄位，或者貼上文字解析。",
                                 "Recognition service authorisation failed, so nothing was read. The photo is kept — fill in the fields below, or parse pasted text instead.")
            } else {
                errorMessage = t("Gemini 服務暫時出錯（\(statusCode)），辨識唔到。相片已保留，可以撳「重新辨識」，或者手填下面欄位。",
                                 "Gemini service error (\(statusCode)) — the image wasn't read. The photo is kept — tap Recognise again, or fill in the fields below.")
            }
            showPasteForm = true
        case .empty, .malformed:
            openManualDraftIfNeeded()
            errorMessage = t("Gemini 冇回覆到可用結果。相片已保留，可以撳「重新辨識」，或者手填下面欄位。",
                             "Gemini returned no usable result. The photo is kept — tap Recognise again, or fill in the fields below.")
            showPasteForm = true
        }
    }

    private func openManualDraftIfNeeded() {
        if !hasDraft {
            resetDraftFields(noteText: t("見圖入帳（手填）", "From photo (filled in manually)"))
            hasDraft = true
        }
    }

    /// 同 AIChatView.geminiAnswer 一樣經 RelayConfig 轉發：
    /// POST {contents:[{parts:[{text},{inline_data:{mime_type,data}}]}]}，
    /// header X-Relay-Secret，回覆 candidates[0].content.parts[].text。
    /// 任何失敗回 nil。絕對唔好將 secret 或者解出嚟嘅網址寫入 log。
    private static func geminiVisionReply(jpegData: Data) async -> GeminiVisionResponseParser.Outcome {
        guard let url = RelayConfig.relayURL, let secret = RelayConfig.relaySecret else { return .malformed }
        let categoryList = ExpenseCategory.allCases.map { $0.rawValue }.joined(separator: "、")
        let prompt = "你係香港記帳助手。睇呢張收據／付款截圖，抽取一筆交易資料，只回一個 JSON object，唔好加任何解釋或者 markdown 圍欄。格式："
            + "{\"merchant\":\"商戶名\",\"amount\":123.45,\"currency\":\"HKD\",\"category\":\"餐飲\",\"date\":\"2026-12-12 13:30\",\"account\":\"信用卡\"}。"
            + "規則：amount 係實付總額（唔係小計，唔好加貨幣符號，純數字，退款用負數）；currency 用 ISO 代碼（HKD／CNY／JPY／KRW／THB／USD／EUR／GBP／TWD／SGD／AUD／CAD／MOP／NZD／CHF／MYR／PHP／IDR／VND／INR／AED），睇唔出用 HKD；"
            + "category 只可以係以下其中一個：" + categoryList + "；"
            + "date 用 yyyy-MM-dd HH:mm，睇唔出時間就用 yyyy-MM-dd，完全睇唔出用 null；"
            + "account 係付款方式（現金／八達通／信用卡／銀行／WeChat Pay／AlipayHK／PayMe），睇唔出用 null；"
            + "merchant 睇唔出用 null。唔好作冇喺圖入面出現嘅數字。"
        // Round6：回覆只需要一小段 JSON，輸出封頂，唔好無上限燒 quota。
        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt],
                        ["inline_data": ["mime_type": "image/jpeg", "data": jpegData.base64EncodedString()]]
                    ]
                ]
            ],
            "generationConfig": ["maxOutputTokens": 512, "temperature": 0]
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return .malformed }
        var request = URLRequest(url: url)
        // 圖片辨識慢過純文字對話（嗰邊 15 秒），呢度俾 30 秒。
        request.timeoutInterval = 30
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(secret, forHTTPHeaderField: "X-Relay-Secret")
        request.httpBody = bodyData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            return GeminiVisionResponseParser.parse(data: data, statusCode: statusCode)
        } catch {
            // 網絡層失敗（冇網／逾時）：用 0 做 httpError，
            // View 會標籤做服務出錯並保留相片俾手填／重試。
            return .httpError(0)
        }
    }

    // MARK: - 草稿套用／貼上文字

    private func resetDraftFields(noteText: String) {
        merchant = ""
        amountText = ""
        currencyCode = "HKD"
        category = .other
        accountName = AccountBalanceCalculator.defaultAccountName()
        direction = .expense
        draftDate = Date()
        note = noteText
        rawMessageText = nil
        draftFingerprint = nil
        draftDestinationAccount = ""
    }

    private func applyDraft(_ fields: ReceiptDraftFields) {
        merchant = fields.merchant
        currencyCode = fields.currencyCode
        if let amountMinor = fields.amountMinor {
            amountText = Self.amountText(amountMinor: amountMinor, currencyCode: fields.currencyCode)
        } else {
            amountText = ""
        }
        category = fields.category
            ?? (fields.merchant.isEmpty
                ? .other
                : BankMessageParser.category(merchant: fields.merchant, message: ""))
        accountName = fields.accountName
            ?? AccountBalanceCalculator.defaultAccountName()
        direction = fields.direction ?? .expense
        draftDate = fields.date ?? Date()
        note = t("見圖入帳", "From photo")
        rawMessageText = nil
        draftFingerprint = nil
        draftDestinationAccount = ""
        hasDraft = true
    }

    private static func amountText(amountMinor: Int, currencyCode: String) -> String {
        SplitCalculator.amountText(amountMinor: amountMinor, currencyCode: currencyCode)
    }

    private func parsePastedText() {
        let text = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        errorMessage = ""
        statusMessage = ""
        switch BankMessageParser.parse(text) {
        case .ignored(let reason):
            errorMessage = t("解析唔到交易：", "Couldn't parse a transaction: ") + reason
                + t("。可以改下文字再試，或者揀相／手填。", ". Edit the text and try again, or use a photo / fill in manually.")
        case .transaction(let parsed):
            merchant = parsed.merchant
            currencyCode = parsed.currencyCode
            amountText = Self.amountText(amountMinor: parsed.amountMinor, currencyCode: parsed.currencyCode)
            category = parsed.category
            // parser 已定嘅來源戶口（八達通增值＝信用卡）優先過全文推斷；
            // 目的地（八達通）要保留，唔好入一筆冇目的地嘅轉賬。
            accountName = parsed.accountName.isEmpty
                ? BankMessageParser.inferAccountName(sender: nil, message: text)
                : parsed.accountName
            direction = parsed.direction
            draftDate = PastedTextDateParser.extractDate(from: text) ?? Date()
            note = t("貼上文字入帳", "From pasted text")
            rawMessageText = text
            draftFingerprint = parsed.fingerprint
            draftDestinationAccount = parsed.destinationAccount
            hasDraft = true
            if parsed.needsReview, !parsed.reviewReasons.isEmpty {
                statusMessage = t("解析完成，請核對先入帳（", "Parsed — please check before saving (")
                    + parsed.reviewReasons.joined(separator: "；") + "）"
            } else {
                statusMessage = t("解析完成，請核對先入帳。", "Parsed — please check before saving.")
            }
        }
    }

    // MARK: - 入帳／貼相

    private func saveNewTransaction() {
        guard let amountMinor = draftAmountMinor else {
            errorMessage = t("金額唔啱，請填啱金額先入帳。", "Invalid amount — please enter a valid amount first.")
            return
        }
        // 貼上文字草稿用原訊息指紋去重（同 TransactionImporter 一致，
        // 垃圾桶入面嗰筆都擋）：同一條訊息貼兩次唔入兩筆。
        if let draftFingerprint = draftFingerprint,
           transactions.contains(where: { $0.fingerprint == draftFingerprint }) {
            errorMessage = t("呢條訊息之前已經匯入過，冇重複入帳。",
                             "This message was already imported — not saved again.")
            return
        }
        let finalMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let transaction = LedgerTransaction(
            createdAt: draftDate,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: finalMerchant.isEmpty ? BankMessageParser.unknownMerchant : finalMerchant,
            category: category,
            rawMessage: rawMessageText,
            fingerprint: draftFingerprint ?? UUID().uuidString,
            needsReview: true,
            source: .manual,
            status: .pending,
            accountName: accountName.isEmpty
                ? AccountBalanceCalculator.defaultAccountName()
                : accountName,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            receiptPhotoData: imageJPEGData
        )
        transaction.ledgerName = FeatureStore.currentLedger
        transaction.destinationAccount = direction == .transfer ? draftDestinationAccount : ""
        modelContext.insert(transaction)
        do {
            try modelContext.save()
        } catch {
            // 儲存失敗要 rollback：唔好留低已 insert 嘅交易喺 context，
            // 用戶再撳入帳會變兩筆，之後任何一次 save 就一齊入晒。
            modelContext.rollback()
            errorMessage = UserFacingError.message(.save, code: appLanguage)
            return
        }
        let masked = FeatureStore.maskedBalanceText(
            FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: currencyCode)
        )
        let directionLabel = direction.localizedLabel
        resetAfterSave()
        statusMessage = t("已入待確認隊列：", "Added to pending queue: ")
            + directionLabel + " " + masked + t("。", ".")
        onSaved?()
    }

    private func attachPhoto(to match: LedgerTransaction) {
        guard let jpeg = imageJPEGData else { return }
        // 草稿開住期間交易可能俾人刪咗／改咗狀態：貼之前再驗一次。
        guard !match.isTrashed, match.status == .confirmed,
              match.direction == .expense,
              FeatureStore.ledgerMatches(match.ledgerName, FeatureStore.currentLedger) else {
            errorMessage = t("呢筆交易已經唔可以配對，請重新揀過。",
                             "That transaction can no longer be matched — please choose again.")
            return
        }
        let replacing = match.receiptPhotoData != nil
        match.receiptPhotoData = jpeg
        let label = t("收據相已配對", "Receipt photo attached")
        // 中英標籤都 check，轉咗語言再貼相唔好重複加標籤。
        if !match.note.contains("收據相已配對"),
           !match.note.contains("Receipt photo attached") {
            match.note = match.note.isEmpty ? label : match.note + "・" + label
        }
        do {
            try modelContext.save()
        } catch {
            // rollback 埋相片同備註改動，唔好口講失敗、之後 save 又生效。
            modelContext.rollback()
            errorMessage = UserFacingError.message(.save, code: appLanguage)
            return
        }
        let merchantName = match.merchant
        let masked = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(for: match))
        resetAfterSave()
        statusMessage = replacing
            ? t("已取代「\(merchantName)」\(masked) 嗰筆嘅收據相，冇開新交易。",
                "Replaced the receipt photo on \"\(merchantName)\" \(masked) — no new transaction created.")
            : t("已將收據相貼去「\(merchantName)」\(masked) 嗰筆，冇開新交易。",
                "Receipt photo attached to \"\(merchantName)\" \(masked) — no new transaction created.")
        onSaved?()
    }

    private func resetAfterSave() {
        pickerItems = []
        imageJPEGData = nil
        hasDraft = false
        errorMessage = ""
        pastedText = ""
        resetDraftFields(noteText: "")
    }
}

// MARK: - 相機（UIImagePickerController representable）

#if canImport(UIKit)
private struct CameraImagePicker: UIViewControllerRepresentable {
    var onImagePicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onImagePicked: onImagePicked, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onImagePicked: (UIImage) -> Void
        private let dismiss: () -> Void

        init(onImagePicked: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onImagePicked = onImagePicked
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            dismiss()
            if let image = info[.originalImage] as? UIImage {
                onImagePicked(image)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}
#endif
