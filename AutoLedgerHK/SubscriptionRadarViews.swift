import SwiftUI
import Foundation

// MARK: - v4.1.16 訂閱雷達 + 香港訂閱目錄 + 定期規則編輯 + 細行提醒
//
// 整合方式（俾主頁接駁用）：
//   SubscriptionRadarView(transactions: transactions)   // 全頁：雷達／我的訂閱／目錄（摺疊）
//   SubscriptionReminderBannerView()                    // 細行提醒，嵌喺任何頁頂部
// 數據層沿用 FeatureStore.recurringRules（RecurringRule）；
// 週期存 frequencyRaw = "monthly" / "bimonthly"（每兩個月，中電式賬單）/
// "yearly"（舊 daily / weekly 規則照顯示照計）。
// Round 7：雷達識加價鏈（88→98）、雙月可變金額賬單、年費、試用轉付費、
// 取消後恢復、同商戶多個訂閱；確認加價候選會更新舊規則唔會加多條。
// 到期日（expiry）RecurringRule 冇欄位，用 UserDefaults sidecar 存（跟 rule id）。

// MARK: - 訂閱雷達計分（純邏輯，冇 UI、冇副作用）

enum SubscriptionRadar {

    enum Confidence: String, Equatable {
        case certain   // 肯定係訂閱
        case suspected // 疑似訂閱
    }

    /// 計分理由（顯示文字由 View 按語言翻譯，邏輯層唔綁語言）。
    enum Reason: String, Equatable {
        case monthlyGap          // 相隔約一個月 +40
        case bimonthlyGap        // 相隔約兩個月 +40
        case yearlyGap           // 相隔約一年 +40
        case similarDay          // 每月差唔多日子（≤2 日）+25
        case closeDay            // 日子接近（≤4 日）+15
        case sameAmount          // 金額一樣 +25
        case similarAmount       // 金額接近（≤5%）+15
        case subscriptionCategory // 訂閱／電訊分類 +20
        case billCategory         // 家居水電分類 +20
        case trialConverted       // 試用／優惠價轉正價
        case knownMerchant       // 已知訂閱商戶 +20
        case dailyCategory       // 日常分類 -25
        case threePlusRegular    // 3 筆或以上規律 +15
    }

    struct Evidence: Identifiable, Equatable {
        var date: Date
        var amountMinor: Int
        var currencyCode: String
        var categoryName: String
        /// Round51：同鏈兩筆證據同一秒同額同貨幣（雙扣／
        /// 匯入重覆）以前 id 撞，ForEach 當同一行少顯示一筆。
        var occurrence: Int = 0
        var id: String {
            "\(date.timeIntervalSince1970)-\(amountMinor)-\(currencyCode)-\(occurrence)"
        }
    }

    struct Candidate: Identifiable, Equatable {
        var merchant: String
        var normalizedMerchant: String
        var score: Int
        var confidence: Confidence
        var count: Int
        /// 最近一筆金額（原貨幣 minor units）。
        var amountMinor: Int
        var currencyCode: String
        var accountName: String
        var categoryName: String
        var averageGapDays: Int
        var lastDate: Date
        var nextExpectedDate: Date
        var priceUp: Bool
        /// 偵測到嘅週期："monthly" / "bimonthly" / "yearly"。
        var frequencyRaw: String = "monthly"
        /// Round75 fuzz4：原定扣款日。鏈尾係短月月尾嗰陣
        /// （1/31→2/28）lastDate 日子係夾咗嘅 28，淨跟佢
        /// 推下期會變 3/28、anchor 永久漂移做 28；detect
        /// 由證據鏈推斷真 anchor 存低，makeRule／applying
        /// 跟佢。nil = 舊呼叫／手砌候選，跟 lastDate 日子。
        var anchorDay: Int? = nil
        var reasons: [Reason]
        var evidence: [Evidence]
        // ContinuousRound7：同商戶同金額兩個訂閱（1 號＋26 號）以前
        // id 完全一樣，ForEach 會當同一行。id 加最近扣款日分開；
        // ignoreKey 維持舊格式，唔令已忽略嘅候選重新出現。
        var id: String {
            // Overnight round25：同商戶同金額同貨幣、最近扣款
            // 同一秒嘅兩個訂閱（唔同戶口／唔同證據鏈）以前 id
            // 完全一樣，ForEach 當同一行。加戶口同證據鏈頭
            // 日期分開；ignoreKey 維持舊格式唔變。
            normalizedMerchant + "|" + String(amountMinor) + "|" + currencyCode
                + "|" + String(Int(lastDate.timeIntervalSince1970))
                + "|" + accountName
                + "|" + String(Int((evidence.first?.date ?? lastDate)
                    .timeIntervalSince1970))
                + "|" + String(count)
        }
        /// 忽略記憶 key：商戶 + 金額。
        var ignoreKey: String { SubscriptionRadar.ignoreKey(normalizedMerchant: normalizedMerchant, amountMinor: amountMinor, currencyCode: currencyCode) }
        /// Round51 之前嘅 key（貨幣原樣）：padded／全形貨幣
        /// 以前存低嘅忽略記憶要照認，唔好更新後重現。
        var legacyIgnoreKey: String {
            normalizedMerchant + "|" + String(amountMinor) + "|" + currencyCode
        }
    }

    // MARK: 商戶正規化 / 已知商戶

    private static let merchantStopwords: Set<String> = ["com", "hk", "ltd", "limited", "inc", "co", "www", "http", "https"]

    static func normalizedMerchant(_ merchant: String) -> String {
        // ContinuousRound7：全形英文／數字（ＮＥＴＦＬＩＸ、３ＨＫ）
        // 同重音字（café）以前同半形版本分開兩組，雷達串唔埋、
        // 已知商戶亦認唔出。先做寬度＋重音摺疊再正規化。
        // Round51：零寬夾雜「net\u{200B}flix」以前變
        // 「net flix」同 netflix 分兩組串唔埋、已知商戶認唔出；
        // 簡體「网易云」同繁體「網易雲」亦分兩組。剝不可見
        // 字元＋簡繁摺疊同 LedgerSearch 同一把尺。
        let lowered = LedgerSearch.normalized(
            LedgerSearch.strippingInvisibleFormatCharacters(merchant))
        var scalars: [UnicodeScalar] = []
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                scalars.append(scalar)
            } else {
                scalars.append(" ")
            }
        }
        var collapsed = String(String.UnicodeScalarView(scalars))
            .split(separator: " ")
            .map(String.init)
            .filter { !merchantStopwords.contains($0) }
        // Round75 fuzz4：銀行描述詞前綴／後綴同尾隨參考編號
        // 以前令同一商戶分組——「Autopay Netflix」／「Netflix」
        // 串唔埋、「Apple bill」同「Apple」分兩組、
        // 「Netflix 987654」每月編號唔同永遠串唔成鏈。
        // 只剝意思明確嘅描述詞；淨返描述詞本身就照舊保留
        // （generic 判斷會擋）。尾隨純數字 token 要 ≥6 位先
        // 當參考編號（「759」／「Route 66」唔郁）。
        let descriptorPrefixes: [[String]] = [
            ["autopay"], ["auto", "pay"], ["direct", "debit"],
            ["pos", "purchase"], ["credit", "card", "purchase"]
        ]
        // Round91 fuzz7：描述詞可以疊加（「POS purchase
        // autopay Netflix」／「Autopay direct debit
        // Netflix」）以前只剝第一組，剩低嗰組令同一商戶
        // 分組串唔埋；逐組剝到冇為止（淨返商戶本身先停）。
        var strippedPrefix = true
        while strippedPrefix {
            strippedPrefix = false
            for prefix in descriptorPrefixes
            where collapsed.count > prefix.count
                && Array(collapsed.prefix(prefix.count)) == prefix {
                collapsed.removeFirst(prefix.count)
                strippedPrefix = true
                break
            }
        }
        let chineseDescriptors: Set<String> = [
            "自動轉賬", "自動轉帳", "自動扣賬", "自動扣帳",
            "自動付款", "信用卡簽賬", "信用卡簽帳"
        ]
        while collapsed.count > 1,
              chineseDescriptors.contains(collapsed[0]) {
            collapsed.removeFirst()
        }
        while collapsed.count > 1,
              let last = collapsed.last,
              ["bill", "billing", "subscription", "subscriptions",
               "訂閱"].contains(last)
                || (last.count >= 6
                    && last.allSatisfy { $0.isNumber && $0.isASCII }) {
            collapsed.removeLast()
        }
        // Round91 fuzz7：「Netflix ref ABC123」每月參考
        // 編號唔同以前串唔成鏈（純數字 ≥6 位 round75
        // 已剝，字母數字混合要帶 ref 標籤先剝，唔好誤剝
        // 商戶名本身嘅型號 token）。
        while collapsed.count > 2,
              ["ref", "reference", "參考編號", "編號"]
                .contains(collapsed[collapsed.count - 2]) {
            collapsed.removeLast(2)
        }
        var joined = collapsed.joined(separator: " ")
        // 中文描述詞黐住商戶名冇空格（「自動轉賬中電」）。
        for prefix in chineseDescriptors
        where joined.hasPrefix(prefix) && joined.count > prefix.count {
            joined = String(joined.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespaces)
            break
        }
        // Round91 fuzz7：中文描述詞喺後面黐住（「中電
        // 自動轉賬」）以前同「中電」分兩組串唔埋。
        for suffix in chineseDescriptors
        where joined.hasSuffix(suffix) && joined.count > suffix.count {
            joined = String(joined.dropLast(suffix.count))
                .trimmingCharacters(in: .whitespaces)
            break
        }
        return joined
    }

    static func ignoreKey(normalizedMerchant: String, amountMinor: Int, currencyCode: String) -> String {
        // Round51：貨幣正規化——「 hkd 」／全形「ＨＫＤ」同
        // 「HKD」係同一個忽略記憶，唔好換寫法就重現候選。
        // 正常寫法 key 不變，舊忽略記憶照有效。
        normalizedMerchant + "|" + String(amountMinor) + "|"
            + CurrencyMinorUnits.normalizedCode(currencyCode)
    }

    static let knownMerchantKeywords: [String] = [
        "netflix", "spotify", "youtube", "icloud", "apple", "disney", "hbo",
        "prime video", "viu", "mytv", "kkbox", "joox", "chatgpt", "openai",
        "google one", "google ai", "microsoft", "adobe", "nintendo",
        "playstation", "xbox", "hutchison", "csl", "smartone", "smt",
        "3hk", "3supreme", "hkbn", "now tv", "now e", "hkt", "pccw",
        "netvigator", "i cable", "clp", "towngas", "hk electric",
        "hong kong electric", "pure fitness", "anytime fitness",
        "中電", "中華電力", "港燈", "電燈", "煤氣", "水務", "數碼通", "和記",
        "香港寬頻", "網上行", "有線", "健身", "管理費", "物業管理", "租金"
    ]

    /// Round14：已知商戶關鍵字預先正規化＋分詞一次。以前每次
    /// isKnownMerchant 都將 ~60 個關鍵字逐個 normalizedMerchant
    /// 一次，5000 筆逐筆查就係 30 萬次正規化。
    private struct KnownKeyword {
        var normalized: String
        var tokens: [String]
        var isCJK: Bool
    }

    private static let knownKeywords: [KnownKeyword] = knownMerchantKeywords.compactMap { keyword in
        let normalized = normalizedMerchant(keyword)
        if normalized.isEmpty { return nil }
        return KnownKeyword(
            normalized: normalized,
            tokens: normalized.split(separator: " ").map(String.init),
            isCJK: normalized.unicodeScalars.contains(where: { $0.value > 0x2FFF })
        )
    }

    static func isKnownMerchant(_ merchant: String) -> Bool {
        isKnownNormalizedMerchant(normalizedMerchant(merchant))
    }

    /// 已正規化商戶名版本：detect() 分組嗰陣已經有 normalized key，
    /// 唔使再正規化一次（同組商戶 normalized 相同，結果一樣）。
    static func isKnownNormalizedMerchant(_ normalized: String) -> Bool {
        if normalized.isEmpty { return false }
        let tokens = normalized.split(separator: " ").map(String.init)
        return knownKeywords.contains { keyword in
            // 中文關鍵字冇空格分詞，照用子字串（中電控股）。
            if keyword.isCJK {
                return normalized.contains(keyword.normalized)
            }
            // 英文關鍵字要成個詞對上，避免 "pineapple" 誤中 "apple"、
            // "now entertainment" 誤中 "now e"。
            let keywordTokens = keyword.tokens
            guard !keywordTokens.isEmpty, keywordTokens.count <= tokens.count else { return false }
            for start in 0...(tokens.count - keywordTokens.count) {
                if Array(tokens[start..<(start + keywordTokens.count)]) == keywordTokens {
                    return true
                }
            }
            return false
        }
    }

    /// 通用商戶名（八達通／支付寶等）唔當訂閱證據，避免日常消費誤判。
    private static let genericMerchants: Set<String> = ["消費", "鐵路", "巴士", "octopus", "八達通", "支付寶", "alipayhk", "alipay", "payme", "wechat pay", "未知商戶", "轉數快", "unknown", "unknown merchant", "merchant", "payment", "transaction", "bank transfer", "fps", "autopay", "direct debit"]

    private static func isGenericNormalizedMerchant(_ normalized: String) -> Bool {
        if normalized.isEmpty { return true }
        if genericMerchants.contains(normalized) { return true }
        // Round62 fuzz3：通用名變體以前漏走——「WeChatPay」
        // 一字過、「Pay Me」分開寫、「Octopus Card」、
        // 「支付寶HK」（正規化後黐埋一 token）、「未知商戶A」
        // 全部當真商戶串鏈，日常支付工具月月同額就誤報訂閱。
        // Round75 fuzz4：英文通用名／支付通道（Unknown
        // Merchant、轉數快、FPS、Bank Transfer）以前照串鏈，
        // 月月同額轉賬誤報訂閱。
        if ["八達通", "支付寶", "未知商戶", "轉數快"].contains(
            where: { normalized.hasPrefix($0) }) { return true }
        // Round91 fuzz7：「FPS transfer」／「Bank transfer
        // rent」／「Unknown payment」以前唔係通用名，月月
        // 同額轉賬照串鏈誤報訂閱（exact 通用名 round75
        // 已擋，帶後綴嗰種漏咗）。
        let genericPrefixes = [
            "octopus", "alipay", "alipayhk", "payme", "pay me",
            "wechat pay", "wechatpay", "unknown merchant",
            "unknown", "fps", "bank transfer"
        ]
        return genericPrefixes.contains {
            normalized == $0 || normalized.hasPrefix($0 + " ")
        }
    }

    /// 可變金額賬單（電費／煤氣／水費）：金額跟用量走，串鏈容忍要放寬，
    /// 而且唔好將用量波動當「加價」。只認公用事業商戶，唔認分類——
    /// 租金／管理費同屬家居水電分類，但金額固定，加租要照出 priceUp。
    /// Round14：關鍵字預先正規化一次（以前每筆交易將 10 個關鍵字
    /// 逐個 normalizedMerchant，detect 仲要成組逐筆掃）。
    private static let utilityKeywordsNormalized: [String] = [
        "中電", "中華電力", "港燈", "電燈", "煤氣", "水務",
        "clp", "towngas", "hk electric", "hong kong electric"
    ].map { normalizedMerchant($0) }

    static func isVariableBillMerchant(_ merchant: String) -> Bool {
        isVariableBillNormalizedMerchant(normalizedMerchant(merchant))
    }

    static func isVariableBillNormalizedMerchant(_ normalized: String) -> Bool {
        if normalized.isEmpty { return false }
        let tokens = normalized.split(separator: " ").map(String.init)
        return utilityKeywordsNormalized.contains { keyword in
            // Overnight round25：英文關鍵字要成個詞對上——
            // 以前子字串，"sclp store" 都當中電可變賬單，
            // 金額容忍放寬到 150% 又唔出加價提示。中文冇
            // 分詞，照用子字串（中電控股）。
            if keyword.unicodeScalars.contains(where: { $0.value > 0x2FFF }) {
                return normalized.contains(keyword)
            }
            let keywordTokens = keyword.split(separator: " ").map(String.init)
            guard !keywordTokens.isEmpty,
                  keywordTokens.count <= tokens.count else { return false }
            for start in 0...(tokens.count - keywordTokens.count) {
                if Array(tokens[start..<(start + keywordTokens.count)])
                    == keywordTokens {
                    return true
                }
            }
            return false
        }
    }

    private static func effectiveCategoryName(_ transaction: LedgerTransaction) -> String {
        // Round51：自訂名淨零寬以前當真分類，訂閱分類加分
        // 冇咗、候選分類仲顯示空白；同全 app 顯示分類統一。
        transaction.displayedCategoryName
    }

    /// 分類計分比對 key：trim＋剝不可見＋摺疊（大小寫／
    /// 全形／簡繁）。「 訂閱 」／「Subscription 」／「订阅」
    /// 以前 exact 對唔上 set，分類加分同日常扣分雙雙漏咗。
    private static func categoryScoreKey(_ name: String) -> String {
        LedgerSearch.normalized(
            LedgerSearch.strippingInvisibleFormatCharacters(name)
                .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 計分用港幣等值 minor units：匯入交易優先用原檔 hkdMinor。
    private static func hkdMinor(for transaction: LedgerTransaction) -> Int {
        // Round62：原額 0／負數但 hkdMinor 正數（損壞匯入）
        // 以前用 hkdMinor 當正價證據串鏈，證據金額同計分
        // 金額對唔上；原額唔係正數就唔信 hkdMinor。
        // Round75 fuzz4：港幣交易 hkdMinor 同原額唔相等、
        // 或者已知外幣 hkdMinor 同匯率換算差超過 20 倍
        // （CSV 港幣欄小數位寫錯 100 倍）以前照信，嗰筆
        // 同其他月份串唔埋、加價判斷全錯。唔合理就用返
        // 原額換算；未知貨幣冇匯率基準，照舊信原檔。
        if transaction.amountMinor > 0, transaction.hkdMinor > 0 {
            let code = CurrencyMinorUnits
                .normalizedCode(transaction.currencyCode)
            if code == "HKD" {
                if transaction.hkdMinor == transaction.amountMinor {
                    return transaction.hkdMinor
                }
            } else if FeatureStore.exchangeRates[code] != nil {
                let converted = FeatureStore.hkdEquivalent(
                    amountMinor: transaction.amountMinor,
                    currencyCode: transaction.currencyCode)
                if converted > 0 {
                    let ratio = Double(transaction.hkdMinor)
                        / Double(converted)
                    if ratio >= 0.05 && ratio <= 20 {
                        return transaction.hkdMinor
                    }
                }
            } else {
                return transaction.hkdMinor
            }
        }
        return FeatureStore.hkdEquivalent(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
    }

    // MARK: 偵測
    //
    // 計分：間隔貼近週期（月 25–35 日／雙月 55–70 日／年 355–375 日）+40；
    // 每月日子差 ≤2 +25（≤4 +15，年費改睇同 365 日差幾遠）；
    // 金額一樣 +25（≤5% +15）；分類 訂閱／電訊／家居水電 +20；已知商戶 +20；
    // 日常分類（餐飲／超市／交通／便利店）-25；≥3 筆規律 +15。
    // ≥85 肯定；55–84 疑似；≥3 筆規律且 ≥70 亦肯定。低過 55 唔提示。
    // 試用轉付費得一筆正價證據嗰陣封頂「疑似」，唔會扮肯定。
    //
    // 串鏈（Round 7 重寫）：每個商戶按月／雙月／年三種週期分別串鏈；
    // 每一步喺間隔窗入面揀「金額偏差 + 間隔偏差」成本最低嗰筆，
    // 唔係貪心攞最早嗰筆——咁同商戶兩個訂閱（68@1 號 + 78@26 號）
    // 唔會交叉串埋，而加價（88→98，+11%）又串得返（容忍放寬到 15%）。
    // 金額跳幅 >5% 嗰步要再驗：目標嗰筆如果自己有上一週期嘅同額系列
    // （即係另一個訂閱嘅扣款），唔准串入嚟扮加價。
    // 可變金額賬單（中電雙月、港燈月費）金額容忍放寬到 150%。
    // 試用／優惠價（≤正價 1/4，含 $0）轉正價可以串鏈，限已知商戶／訂閱分類。
    // 過期鏈唔出：鏈尾同該商戶最新一筆交易相隔超過一個週期窗，
    // 即係已經取消／俾新價取代（取消後只恢復咗一筆嗰陣唔好出舊鏈）。

    private struct PeriodSpec {
        var frequencyRaw: String
        var minGap: Int
        var maxGap: Int
        var idealGap: Int
        var idealMin: Int
        var idealMax: Int
    }

    private static let periodSpecs: [PeriodSpec] = [
        PeriodSpec(frequencyRaw: "monthly", minGap: 20, maxGap: 40, idealGap: 30, idealMin: 25, idealMax: 35),
        PeriodSpec(frequencyRaw: "bimonthly", minGap: 50, maxGap: 75, idealGap: 61, idealMin: 55, idealMax: 70),
        PeriodSpec(frequencyRaw: "yearly", minGap: 335, maxGap: 395, idealGap: 365, idealMin: 355, idealMax: 375)
    ]

    /// Round14：鏈只存 sorted 入面嘅 index，唔存交易物件陣列——
    /// 密集商戶（例如每日一筆、5000 筆）每種週期每筆做起點，
    /// 舊版每條鏈複製成串交易、重疊檢查仲要 accepted × chain
    /// 雙重 contains 線性掃，係 O(鏈數 × 鏈長²)。Index 版重疊
    /// 檢查用 union Set，O(鏈長)；gap 直接 dayNumbers 相減，
    /// 唔使 ObjectIdentifier 查表。
    private struct Chain {
        var indices: [Int]
        var spec: PeriodSpec
        var trialConverted: Bool
    }

    /// Round51：raw 狀態／方向變體（" Confirmed "／全形／
    /// 零寬夾雜，還原／匯入帶入）以前 exact 對唔上，成組
    /// 訂閱證據俾雷達漏走。認得變體先入，認唔到嘅值照舊
    /// 一律唔計（fail-safe 不變，唔經 computed getter fallback）。
    static func isConfirmedExpenseRaw(
        statusRaw: String, directionRaw: String
    ) -> Bool {
        func cleaned(_ raw: String) -> String {
            LedgerSearch.strippingInvisibleFormatCharacters(raw)
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }
        return cleaned(statusRaw) == TransactionStatus.confirmed.rawValue
            && RecurringRule.canonicalDirection(directionRaw) == .expense
    }

    static func detect(
        transactions: [LedgerTransaction],
        existingRules: [RecurringRule] = [],
        ignoredKeys: Set<String> = [],
        calendar: Calendar = .current,
        referenceDate: Date? = nil
    ) -> [Candidate] {
        // Round14：每筆只正規化一次——以前 filter 入面 isGenericMerchant
        // 正規化一次，分組再正規化第二次。
        var groups: [String: [LedgerTransaction]] = [:]
        // CI 修復（GH320）：直接睇 raw 欄位（source of truth），唔經
        // SwiftData @Model 嘅 computed status／direction getter——
        // 嗰兩個 getter 喺 raw 值唔認得嗰陣會 fallback 做
        // .confirmed／.expense，待確認／收入交易會漏入雷達。
        // raw 精確對上先入證據（fail-safe：唔認得嘅狀態一律唔計），
        // 垃圾桶同時睇 isTrashed 同 trashedAt，任何一個標咗都唔計。
        // Round137 效能：status／direction raw 組合同商戶名
        // 重複率極高，逐筆 folding／正規化係 cache-miss 嗰次
        // 嘅線性大頭。按原字串 cache，結果完全一致（generic
        // 判斷跟 normalized key 走，一併 cache 埋入唔入組）。
        var confirmedExpenseCache: [[String]: Bool] = [:]
        var merchantGroupKeyCache: [String: String?] = [:]
        for transaction in transactions {
            let rawPair = [transaction.statusRaw,
                           transaction.directionRaw]
            let isConfirmedExpense: Bool
            if let cached = confirmedExpenseCache[rawPair] {
                isConfirmedExpense = cached
            } else {
                isConfirmedExpense = Self.isConfirmedExpenseRaw(
                    statusRaw: transaction.statusRaw,
                    directionRaw: transaction.directionRaw)
                confirmedExpenseCache[rawPair] = isConfirmedExpense
            }
            guard isConfirmedExpense
                && !transaction.isTrashed
                && transaction.trashedAt == nil
                // Round62：負額（退款／回贈入支出方向）以前當
                // 試用證據串鏈（previousAmount <= 正價/4 成立），
                // 退款＋正價月月出現就誤報試用轉付費。$0 試用照入。
                && transaction.amountMinor >= 0 else { continue }
            let key: String?
            if let cached = merchantGroupKeyCache[transaction.merchant] {
                key = cached
            } else {
                let normalized = normalizedMerchant(transaction.merchant)
                key = (normalized.isEmpty
                    || isGenericNormalizedMerchant(normalized))
                    ? nil : normalized
                // updateValue：subscript 賦 nil 會刪 key，
                // generic 商戶要真係存低 nil 先唔使重正規化。
                merchantGroupKeyCache.updateValue(
                    key, forKey: transaction.merchant)
            }
            guard let key = key else { continue }
            groups[key, default: []].append(transaction)
        }

        var candidates: [Candidate] = []
        for (normalized, list) in groups {
            if list.count < 2 { continue }
            let sorted = list.sorted { $0.createdAt < $1.createdAt }
            let amounts = sorted.map { hkdMinor(for: $0) }
            // 同組商戶 normalized 相同，variableBill／knownMerchant
            // 成組計一次就夠（以前 variableBill 逐筆掃、每筆再將
            // 10 個公用事業關鍵字逐個正規化）。
            let variableBill = isVariableBillNormalizedMerchant(normalized)
            let knownMerchant = isKnownNormalizedMerchant(normalized)
            let categoryNamesByIndex = sorted.map { effectiveCategoryName($0) }
            // Round137 效能：分類 score key 成組預計一次。以前
            // 試用判斷喺串鏈內層迴圈逐對叫 categoryScoreKey
            // （剝不可見＋folding），密集商戶每 render 幾百萬
            // 次 folding；計分段亦逐條鏈重計。結果完全一致。
            let categoryScoreKeysByIndex = categoryNamesByIndex.map {
                categoryScoreKey($0)
            }
            guard let earliest = sorted.first else { continue }
            // 日數預先計一次（相對第一筆嘅曆日差），串鏈入面唔好逐對
            // 叫 dateComponents——商戶交易多嗰陣雷達頁會窒。
            let referenceDay = calendar.startOfDay(for: earliest.createdAt)
            let dayNumbers = sorted.map { transaction in
                calendar.dateComponents(
                    [.day],
                    from: referenceDay,
                    to: calendar.startOfDay(for: transaction.createdAt)
                ).day ?? 0
            }
            let latestDayNumber = dayNumbers.last ?? 0
            let daysOfMonth = sorted.map {
                calendar.component(.day, from: $0.createdAt)
            }

            // 串鏈：每種週期、每筆做起點。
            var chains: [Chain] = []
            for spec in periodSpecs {
                for startIndex in sorted.indices {
                    var chainIndices: [Int] = [startIndex]
                    var chainIndexSet: Set<Int> = [startIndex]
                    // 試用判斷要「成條鏈金額都 ≤ 正價/4」，等價於鏈入面
                    // 最大金額 ≤ 正價/4——維護 max，唔好每步 allSatisfy 掃鏈。
                    var chainMaxAmount = amounts[startIndex]
                    var trialConverted = false
                    while let lastIndex = chainIndices.last {
                        let previousAmount = amounts[lastIndex]
                        var best: (cost: Double, index: Int, isTrial: Bool)? = nil
                        var index = lastIndex + 1
                        while index < sorted.count {
                            let gap = dayNumbers[index] - dayNumbers[lastIndex]
                            if gap > spec.maxGap { break }
                            let amount = amounts[index]
                            if amount > 0 {
                                var deviation: Double? = nil
                                var isTrial = false
                                let trialEligible = spec.frequencyRaw == "monthly"
                                    && gap >= 5 && gap <= 40
                                    && previousAmount <= amount / 4
                                    && chainMaxAmount <= amount / 4
                                    && (knownMerchant
                                        || categoryScoreKeysByIndex[index] == "訂閱"
                                        || categoryScoreKeysByIndex[lastIndex] == "訂閱")
                                if trialEligible {
                                    // 試用轉正價：揀最早嗰筆正價（成本跟間隔走），
                                    // 唔好跳過首筆付費直接串第二筆。
                                    isTrial = true
                                    deviation = Double(gap) / 100.0
                                } else if gap >= spec.minGap && previousAmount > 0 {
                                    let ratio = abs(Double(amount) - Double(previousAmount)) / Double(previousAmount)
                                    if ratio <= (variableBill ? 1.5 : 0.15) {
                                        deviation = ratio
                                    }
                                }
                                if let deviation = deviation {
                                    var blocked = false
                                    // ContinuousRound7：鏈已經有 ≥2 筆、扣款
                                    // 日子定咗之後，下一步日子要接近上一筆
                                    // （≤4 日，月尾 28–31 互相當接近，同
                                    // ruleDayClose 一致）。以前 1 號鏈串到
                                    // 11/1 之後，11/26（同商戶第二個訂閱、
                                    // 同金額）gap 25 日喺窗入面就俾佢串埋，
                                    // 兩條鏈重疊淨返一個候選。用上一筆日子
                                    // 唔用鏈頭：7 日試用鏈頭日子任意，首筆
                                    // 正價之後先係真 anchor。試用步本身唔受守衛。
                                    if !isTrial, chainIndices.count >= 2,
                                       spec.frequencyRaw != "yearly" {
                                        let anchorDay = daysOfMonth[lastIndex]
                                        let candidateDay = daysOfMonth[index]
                                        if !(anchorDay >= 28 && candidateDay >= 28) {
                                            let rawDiff = abs(anchorDay - candidateDay)
                                            if min(rawDiff, 31 - rawDiff) > 4 {
                                                blocked = true
                                            }
                                        }
                                    }
                                    if !blocked && !isTrial && !variableBill && deviation > 0.05 {
                                        // 目標嗰筆自己有上一週期同額系列 → 係另一個
                                        // 訂閱嘅扣款，唔係呢條鏈加價。
                                        var earlier = index - 1
                                        while earlier >= 0 {
                                            let earlierGap = dayNumbers[index] - dayNumbers[earlier]
                                            if earlierGap > spec.maxGap { break }
                                            if earlierGap >= spec.minGap
                                                && !chainIndexSet.contains(earlier)
                                                && amounts[earlier] > 0
                                                && abs(Double(amount) - Double(amounts[earlier])) / Double(amounts[earlier]) <= 0.05 {
                                                blocked = true
                                                break
                                            }
                                            earlier -= 1
                                        }
                                    }
                                    if !blocked {
                                        let cost = deviation
                                            + 0.5 * abs(Double(gap - spec.idealGap)) / Double(spec.idealGap)
                                        if best == nil || cost < (best?.cost ?? .infinity) - 0.0000001 {
                                            best = (cost: cost, index: index, isTrial: isTrial)
                                        }
                                    }
                                }
                            }
                            index += 1
                        }
                        guard let chosen = best else { break }
                        chainIndices.append(chosen.index)
                        chainIndexSet.insert(chosen.index)
                        chainMaxAmount = max(chainMaxAmount, amounts[chosen.index])
                        trialConverted = trialConverted || chosen.isTrial
                    }
                    if chainIndices.count >= 2 {
                        chains.append(Chain(indices: chainIndices, spec: spec, trialConverted: trialConverted))
                    }
                }
            }
            if chains.isEmpty { continue }

            // 最新、最多筆嘅鏈優先；重疊鏈（子鏈／雙月子集／年費子集）同
            // 過期鏈（取消咗、俾新價取代）唔出。
            chains.sort { lhs, rhs in
                let lhsLast = lhs.indices.last.map { sorted[$0].createdAt } ?? .distantPast
                let rhsLast = rhs.indices.last.map { sorted[$0].createdAt } ?? .distantPast
                if lhsLast != rhsLast { return lhsLast > rhsLast }
                return lhs.indices.count > rhs.indices.count
            }
            var accepted: [Chain] = []
            var acceptedIndices: Set<Int> = []
            for chain in chains {
                guard let chainLastIndex = chain.indices.last else { continue }
                if latestDayNumber - dayNumbers[chainLastIndex] > chain.spec.maxGap { continue }
                if chain.indices.contains(where: { acceptedIndices.contains($0) }) { continue }
                accepted.append(chain)
                acceptedIndices.formUnion(chain.indices)
            }

            for chain in accepted {
                // Round62：過期鏈以前只同「該商戶最新一筆」比，
                // 唔同今日比——2020 年月費鏈喺 2026 年照出候選，
                // 確認後 nextDate 停喺 2020，產生器一次倒返
                // cap 120 期入待確認。傳入 referenceDate（生產
                // 路徑）嗰陣，鏈尾過咗兩個週期窗（月費 80 日、
                // 雙月 150 日、年費 790 日）當已取消唔出；鏈尾
                // 喺未來超過一個週期窗（未來日期匯入）同樣唔出，
                // 唔好未扣就提示確認。唔傳 referenceDate 嘅舊
                // 呼叫／固定日期測試行為不變。
                if let referenceDate = referenceDate,
                   let chainLastIndex = chain.indices.last {
                    let referenceDayNumber = calendar.dateComponents(
                        [.day], from: referenceDay,
                        to: calendar.startOfDay(for: referenceDate)
                    ).day ?? 0
                    let ageDays = referenceDayNumber
                        - dayNumbers[chainLastIndex]
                    if ageDays > chain.spec.maxGap * 2
                        || ageDays < -chain.spec.maxGap {
                        continue
                    }
                }
                let txns = chain.indices.map { sorted[$0] }
                guard let last = txns.last, txns.count >= 2,
                      let lastIndex = chain.indices.last,
                      // Round51：hkdMinor 正數但原額負數／零
                      // （損壞匯入）以前照出候選，確認後規則
                      // 金額 <= 0，產生器永遠跳過、總額唔計。
                      last.amountMinor > 0 else { continue }
                let previous = txns[txns.count - 2]
                let spec = chain.spec
                // Round14：金額用預計好嘅 amounts，唔好再 hkdMinor 換算。
                let lastAmount = amounts[lastIndex]
                let previousAmount = amounts[chain.indices[chain.indices.count - 2]]
                let lastStepTrial = chain.trialConverted && previousAmount <= lastAmount / 4

                var gaps: [Int] = []
                for position in 1..<chain.indices.count {
                    gaps.append(dayNumbers[chain.indices[position]]
                        - dayNumbers[chain.indices[position - 1]])
                }
                // 試用鏈嘅平均間隔只計正價對正價嗰啲；未有就用週期理想值。
                let effectiveGaps: [Int]
                if chain.trialConverted {
                    effectiveGaps = gaps.indices.filter { index in
                        amounts[chain.indices[index]] > lastAmount / 4
                            && amounts[chain.indices[index + 1]] > lastAmount / 4
                    }.map { gaps[$0] }
                } else {
                    effectiveGaps = gaps
                }
                let averageGap = effectiveGaps.isEmpty
                    ? spec.idealGap
                    : Int((Double(effectiveGaps.reduce(0, +)) / Double(effectiveGaps.count)).rounded())

                var score = 0
                var reasons: [Reason] = []

                if averageGap >= spec.idealMin && averageGap <= spec.idealMax {
                    score += 40
                    switch spec.frequencyRaw {
                    case "bimonthly": reasons.append(.bimonthlyGap)
                    case "yearly": reasons.append(.yearlyGap)
                    default: reasons.append(.monthlyGap)
                    }
                }

                if spec.frequencyRaw == "yearly" {
                    let deviation = abs((gaps.last ?? 365) - 365)
                    if deviation <= 7 {
                        score += 25
                        reasons.append(.similarDay)
                    } else if deviation <= 14 {
                        score += 15
                        reasons.append(.closeDay)
                    }
                } else {
                    let lastDay = calendar.component(.day, from: last.createdAt)
                    let previousDay = calendar.component(.day, from: previous.createdAt)
                    let rawDayDiff = abs(lastDay - previousDay)
                    // ContinuousRound7：月尾扣款（1/31→2/28→3/31）
                    // 兩邊都係月尾就當同一日子，唔好因為 31 對 28
                    // 差 3 日就扣咗 similarDay 分。
                    func isMonthEnd(_ date: Date) -> Bool {
                        let day = calendar.component(.day, from: date)
                        let days = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
                        return day == days
                    }
                    let dayDiff = (isMonthEnd(last.createdAt) && isMonthEnd(previous.createdAt))
                        ? 0 : min(rawDayDiff, 31 - rawDayDiff)
                    if dayDiff <= 2 {
                        score += 25
                        reasons.append(.similarDay)
                    } else if dayDiff <= 4 {
                        score += 15
                        reasons.append(.closeDay)
                    }
                }

                if lastStepTrial {
                    reasons.append(.trialConverted)
                } else if lastAmount == previousAmount && lastAmount > 0 {
                    score += 25
                    reasons.append(.sameAmount)
                } else if previousAmount > 0
                    && abs(Double(lastAmount) - Double(previousAmount)) / Double(previousAmount) <= 0.05 {
                    score += 15
                    reasons.append(.similarAmount)
                }

                // ContinuousRound7：自訂分類可以係英文名（Subscription／
                // Dining），以前只認中文 rawValue，英文分類冇加分、
                // 日常分類亦冇扣分，誤判兩邊都中。
                // Round137：用成組預計嘅 score key，唔逐條鏈重 folding。
                let loweredCategories = chain.indices.map {
                    categoryScoreKeysByIndex[$0]
                }
                let subscriptionCategories: Set<String> = [
                    // Round51：簡體「电讯／通讯」摺疊後係「電讯／通讯」
                    // （讯 唔喺簡繁表），post-normalization 寫法都要認。
                    "訂閱", "訂閱服務", "電訊", "通訊", "電讯", "通讯",
                    "subscription", "subscriptions",
                    "telecom", "telecommunications", "communication", "communications"
                ]
                let billCategories: Set<String> = [
                    "家居水電", "家居水電費", "水電煤",
                    "utilities", "utility", "home & utilities",
                    "utility bills"
                ]
                if loweredCategories.contains(where: { subscriptionCategories.contains($0) }) {
                    score += 20
                    reasons.append(.subscriptionCategory)
                } else if loweredCategories.contains(where: { billCategories.contains($0) }) {
                    score += 20
                    reasons.append(.billCategory)
                }
                if knownMerchant {
                    score += 20
                    reasons.append(.knownMerchant)
                }
                let dailyCategories: Set<String> = [
                    "餐飲", "飲食", "外食", "超市", "交通", "交通費",
                    "便利店",
                    "dining", "food", "restaurants", "groceries", "supermarket",
                    "transport", "transportation", "convenience", "convenience store"
                ]
                if loweredCategories.contains(where: { dailyCategories.contains($0) }) {
                    score -= 25
                    reasons.append(.dailyCategory)
                }
                if txns.count >= 3 {
                    score += 15
                    reasons.append(.threePlusRegular)
                }

                score = max(0, min(100, score))
                var confidence: Confidence
                if score >= 85 || (txns.count >= 3 && score >= 70) {
                    confidence = .certain
                } else if score >= 55 {
                    confidence = .suspected
                } else {
                    continue
                }
                // 試用轉付費、得一筆正價：證據未夠，封頂疑似。
                if lastStepTrial { confidence = .suspected }

                // ContinuousRound7：下次預計跟曆法週期推，唔好加平均
                // 間隔日數——15 號月費平均間隔 31 日會推到下月 16 號，
                // 確認成規則之後扣款日永久漂移；31 號月費更加會推
                // 入下下個月。anchor 保留最近扣款日（31→2/28→3/31）。
                // Round75 fuzz4：鏈尾係短月月尾嗰陣最近扣款日係
                // 夾咗嘅 28，淨跟佢推下期變 3/28、確認後 anchor
                // 永久漂移做 28（上面 comment 講嘅 3/31 其實做唔到）。
                // 鏈尾係月尾就由成條證據鏈最大日子推斷真 anchor
                // （1/31→2/28 推 31、閏年 2/29→2/28 推 29）。
                let lastDayOfMonth = calendar.component(
                    .day, from: last.createdAt)
                let daysInLastMonth = calendar.range(
                    of: .day, in: .month, for: last.createdAt)?.count ?? 31
                let inferredAnchorDay = lastDayOfMonth == daysInLastMonth
                    ? min(max(chain.indices.map { daysOfMonth[$0] }
                        .max() ?? lastDayOfMonth, 1), 31)
                    : lastDayOfMonth
                let nextDueDay = SubscriptionDueDate.advancedDate(
                    from: last.createdAt, frequencyRaw: spec.frequencyRaw,
                    anchorDay: inferredAnchorDay,
                    calendar: calendar)
                // Round75：唔好用 addingTimeInterval 加返時分秒——
                // 下期日子撞正 DST 春季跳鐘嗰日（23 小時日）嗰陣，
                // 23:30 扣款加 23.5 小時會去到翌日 00:30，
                // nextDate 日期錯一日。用曆法組件砌返同一時間。
                var nextComponents = calendar.dateComponents(
                    [.year, .month, .day], from: nextDueDay)
                let lastTime = calendar.dateComponents(
                    [.hour, .minute, .second], from: last.createdAt)
                nextComponents.hour = lastTime.hour
                nextComponents.minute = lastTime.minute
                nextComponents.second = lastTime.second
                let nextExpectedDate = calendar.date(
                    from: nextComponents) ?? nextDueDay

                let candidate = Candidate(
                    // Round62：商戶名 padded／零寬夾雜以前原樣
                    // 入候選同規則，畫面顯示怪名。
                    merchant: LedgerSearch
                        .strippingInvisibleFormatCharacters(last.merchant)
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines),
                    normalizedMerchant: normalized,
                    score: score,
                    confidence: confidence,
                    count: txns.count,
                    amountMinor: last.amountMinor,
                    currencyCode: last.currencyCode,
                    accountName: last.accountName,
                    categoryName: categoryNamesByIndex[lastIndex],
                    averageGapDays: averageGap,
                    lastDate: last.createdAt,
                    nextExpectedDate: nextExpectedDate,
                    priceUp: !lastStepTrial && !variableBill
                        && previousAmount > 0 && Double(lastAmount) > Double(previousAmount) * 1.02,
                    frequencyRaw: spec.frequencyRaw,
                    anchorDay: inferredAnchorDay,
                    reasons: reasons,
                    evidence: chain.indices.enumerated().map { occurrence, index in
                        Evidence(
                            date: sorted[index].createdAt,
                            amountMinor: sorted[index].amountMinor,
                            currencyCode: sorted[index].currencyCode,
                            categoryName: categoryNamesByIndex[index],
                            occurrence: occurrence
                        )
                    }
                )

                if ignoredKeys.contains(candidate.ignoreKey)
                    || ignoredKeys.contains(candidate.legacyIgnoreKey) {
                    continue
                }
                // 已有同商戶、同週期、金額接近（≤5%）嘅啟用規則就唔再提示；
                // 加價超過 5%（88→98）或者同商戶第二個訂閱要再出嚟俾用戶處理。
                // 可變金額賬單金額本身浮動，同週期規則存在就當已追蹤。
                // 停用咗嘅規則唔抑制——取消後恢復扣款要提示返。
                let alreadyTracked = existingRules.contains { rule in
                    // Round51：收入規則（薪金同商戶同額）／零金額
                    // 規則以前都抑制支出候選，訂閱永遠提示唔到；
                    // 產生器同總額都只認啟用支出正額規則。
                    guard rule.enabled, rule.isExpenseRule,
                          rule.amountMinor > 0 else { return false }
                    guard rule.normalizedFrequencyRaw == candidate.frequencyRaw else { return false }
                    guard sameMerchant(ruleMerchant: rule.merchant, normalizedMerchant: normalized) else { return false }
                    // ContinuousRound7：同商戶第二個訂閱日子唔同
                    // （68@1 號規則＋70@26 號候選，金額差 <5%）以前
                    // 俾金額接近抑制食咗，永遠提示唔到。扣款日接近
                    // 先當已追蹤；日子差好遠係另一個訂閱。
                    guard ruleDayClose(rule: rule, candidateDay: calendar.component(.day, from: candidate.lastDate),
                                       calendar: calendar) else { return false }
                    if variableBill { return true }
                    return amountClose(rule: rule, amountMinor: candidate.amountMinor,
                                       currencyCode: candidate.currencyCode, tolerance: 0.05)
                }
                if alreadyTracked { continue }

                candidates.append(candidate)
            }
        }

        return candidates.sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence == .certain }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.nextExpectedDate != rhs.nextExpectedDate {
                return lhs.nextExpectedDate < rhs.nextExpectedDate
            }
            // Round51：分組用 Dictionary，次序本身唔穩定；
            // 同分同日候選以前每次開頁次序可能唔同。
            if lhs.normalizedMerchant != rhs.normalizedMerchant {
                return lhs.normalizedMerchant < rhs.normalizedMerchant
            }
            return lhs.id < rhs.id
        }
    }

    // MARK: Round137 memoize（body 逐次 render 唔重跑 detect）
    //
    // 以前 SubscriptionRadarView.candidates 係 computed var，
    // body 每求值一次（撳摺疊／開關／出 message／切語言）
    // 就成個 detect 重跑：串鏈近似 O（商戶筆數²×週期窗），
    // 單商戶每日一筆 1,825 筆鏡像約 506 萬次內層迭代／render
    // （round136 量度）。而家跟 Stats SnapshotCache 同一模式：
    // key 對得上就回快取，key 計法係逐筆線性簽名，遠平過串鏈。
    //
    // Key 必須包齊 detect 全部輸入，包括隱藏嗰啲：
    // - 交易：LedgerStats.signature 包 createdAt／金額／
    //   hkdMinor／貨幣／方向／狀態／商戶／分類＋自訂分類／
    //   戶口／isTrashed／trashedAt（round137 補），同埋
    //   FeatureStore.exchangeRates（hkdMinor 換算用）。
    // - 規則：抑制判斷用嘅欄位（商戶／金額／貨幣／方向／
    //   頻率／dayOfMonth／enabled／nextDate／anchorDay）。
    // - ignoredKeys（排序後，Set 次序唔影響）。
    // - referenceDate 只影響「鏈尾過期」日差判斷，包到日
    //   就夠；nil 同有值分開（舊呼叫行為唔同）。
    // - calendar：identifier＋timeZone（startOfDay／日子
    //   組件跟佢走，旅行換時區要失效）。
    // Cache 唔係 thread-safe，同 Stats SnapshotCache 一樣
    // 只俾 View body（main thread）用。

    struct DetectionKey: Equatable {
        var transactionSignature: String
        var rulesSignature: String
        var ignoredSignature: String
        var referenceDay: Date?
        var calendarSignature: String
    }

    final class DetectionCache {
        var key: DetectionKey? = nil
        var value: [Candidate]? = nil
        /// 實際跑咗幾多次 detect（測試／診斷用）。
        var computeCount: Int = 0
    }

    /// 欄位長度前綴 FNV-1a（同 LedgerStats.signature 同一
    /// 把尺：欄位本身有分隔符都唔會邊界撞）。
    private static func fieldsSignature(_ fields: [String]) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for field in fields {
            var length = UInt64(field.utf8.count)
            for _ in 0..<8 {
                hash ^= length & 0xff
                hash = hash &* 0x100000001b3
                length >>= 8
            }
            for byte in field.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x100000001b3
            }
        }
        return String(hash, radix: 16)
    }

    static func detectionKey(
        transactions: [LedgerTransaction],
        existingRules: [RecurringRule] = [],
        ignoredKeys: Set<String> = [],
        calendar: Calendar = .current,
        referenceDate: Date? = nil
    ) -> DetectionKey {
        var ruleFields: [String] = []
        ruleFields.reserveCapacity(existingRules.count * 9 + 1)
        ruleFields.append("rules:\(existingRules.count)")
        for rule in existingRules {
            ruleFields.append(rule.merchant)
            ruleFields.append("\(rule.amountMinor)")
            ruleFields.append(rule.currencyCode)
            ruleFields.append(rule.directionRaw)
            ruleFields.append(rule.frequencyRaw)
            ruleFields.append("\(rule.dayOfMonth)")
            ruleFields.append(rule.enabled ? "1" : "0")
            ruleFields.append(rule.nextDate.map {
                "next:\($0.timeIntervalSince1970.bitPattern)"
            } ?? "next:nil")
            ruleFields.append(rule.anchorDay.map {
                "anchor:\($0)"
            } ?? "anchor:nil")
        }
        return DetectionKey(
            transactionSignature: LedgerStats.signature(
                transactions: transactions),
            rulesSignature: fieldsSignature(ruleFields),
            ignoredSignature: fieldsSignature(
                ["ignored:\(ignoredKeys.count)"]
                    + ignoredKeys.sorted()),
            referenceDay: referenceDate.map {
                calendar.startOfDay(for: $0)
            },
            calendarSignature: fieldsSignature([
                String(describing: calendar.identifier),
                calendar.timeZone.identifier,
                "\(calendar.firstWeekday)",
                "\(calendar.minimumDaysInFirstWeek)"
            ]))
    }

    /// Memoized detect：key 唔變回快取，任何輸入變咗先重跑。
    /// 結果同直接 detect 完全一致。
    static func detectCached(
        cache: DetectionCache,
        transactions: [LedgerTransaction],
        existingRules: [RecurringRule] = [],
        ignoredKeys: Set<String> = [],
        calendar: Calendar = .current,
        referenceDate: Date? = nil
    ) -> [Candidate] {
        let key = detectionKey(
            transactions: transactions,
            existingRules: existingRules,
            ignoredKeys: ignoredKeys,
            calendar: calendar,
            referenceDate: referenceDate)
        if cache.key == key, let cached = cache.value {
            return cached
        }
        let computed = detect(
            transactions: transactions,
            existingRules: existingRules,
            ignoredKeys: ignoredKeys,
            calendar: calendar,
            referenceDate: referenceDate)
        cache.key = key
        cache.value = computed
        cache.computeCount += 1
        return computed
    }

    /// 商戶名對唔對得上（正規化後相等，或者一邊係另一邊嘅前綴詞組，
    /// 例如規則「Netflix 標準」對交易「Netflix」）。
    static func sameMerchant(ruleMerchant: String, normalizedMerchant normalized: String) -> Bool {
        let ruleNormalized = normalizedMerchant(ruleMerchant)
        if ruleNormalized.isEmpty || normalized.isEmpty { return false }
        return ruleNormalized == normalized
            || ruleNormalized.hasPrefix(normalized + " ")
            || normalized.hasPrefix(ruleNormalized + " ")
    }

    /// 規則扣款日同候選扣款日係咪接近（≤4 日，月尾 28–31 互相
    /// 當接近）。分開同商戶兩個訂閱同已追蹤嗰個。
    static func ruleDayClose(rule: RecurringRule, candidateDay: Int, calendar: Calendar = .current) -> Bool {
        // 舊規則冇 nextDate／anchorDay、dayOfMonth 停喺預設 1：
        // 扣款日未知，唔好當真係 1 號扣款解除抑制／加多條規則。
        if rule.nextDate == nil && rule.anchorDay == nil && rule.dayOfMonth == 1 {
            return true
        }
        let ruleDay = SubscriptionDueDate.anchorDay(for: rule, calendar: calendar)
        if ruleDay >= 28 && candidateDay >= 28 { return true }
        let rawDiff = abs(ruleDay - candidateDay)
        return min(rawDiff, 31 - rawDiff) <= 4
    }

    /// 規則金額同指定金額係咪接近：同貨幣直接比原額（匯率波動唔當加價），
    /// 異貨幣先用港幣等值比。
    static func amountClose(rule: RecurringRule, amountMinor: Int, currencyCode: String, tolerance: Double) -> Bool {
        if CurrencyMinorUnits.normalizedCode(rule.currencyCode)
            == CurrencyMinorUnits.normalizedCode(currencyCode) {
            guard rule.amountMinor > 0 else { return amountMinor == rule.amountMinor }
            return abs(Double(amountMinor) - Double(rule.amountMinor)) / Double(rule.amountMinor) <= tolerance
        }
        let ruleAmount = FeatureStore.hkdEquivalent(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
        let amount = FeatureStore.hkdEquivalent(amountMinor: amountMinor, currencyCode: currencyCode)
        guard ruleAmount > 0 else { return false }
        return abs(Double(amount) - Double(ruleAmount)) / Double(ruleAmount) <= tolerance
    }

    /// Round75 fuzz4：候選貨幣／週期消毒。貨幣唔係三字字母
    /// 代碼（損壞匯入「HKDOLLAR」）以前原樣入規則，匯率同
    /// 小數位認唔到；未知週期以前原樣入規則，產生器當
    /// monthly 但草稿 Picker 同配對全部對唔上。兩樣都跌
    /// 返預設，同草稿 init 同一把尺。
    static func sanitizedCurrencyCode(_ raw: String) -> String {
        let code = CurrencyMinorUnits.normalizedCode(raw)
        return code.count == 3
            && code.unicodeScalars.allSatisfy {
                $0.value >= 65 && $0.value <= 90
            } ? code : "HKD"
    }

    static func sanitizedFrequencyRaw(_ raw: String) -> String {
        let canonical = RecurringRule.canonicalFrequencyRaw(raw)
        return ["daily", "weekly", "monthly", "bimonthly", "yearly"]
            .contains(canonical) ? canonical : "monthly"
    }

    /// 確認候選 → RecurringRule（週期跟偵測結果；日子 clamp 1–28 跟現有規則慣例）。
    static func makeRule(
        from candidate: Candidate, calendar: Calendar = .current,
        referenceDate: Date? = nil
    ) -> RecurringRule {
        // Round75：anchor 跟候選推斷值（月尾鏈 31），唔跟
        // 鏈尾夾咗嘅日子；冇推斷值先跟 lastDate。
        let anchor = min(max(candidate.anchorDay
            ?? calendar.component(.day, from: candidate.lastDate),
            1), 31)
        let day = min(anchor, 28)
        // Round51：候選分類／戶口 padded／淨零寬以前原樣入
        // 規則，顯示空白分類／睇唔到嘅戶口；貨幣寫法正規化。
        let category = LedgerSearch.normalizedCustomCategoryName(
            candidate.categoryName)
        let account = LedgerSearch.strippingInvisibleFormatCharacters(
            candidate.accountName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var rule = RecurringRule(
            merchant: candidate.merchant
                .trimmingCharacters(in: .whitespacesAndNewlines),
            amountMinor: candidate.amountMinor,
            currencyCode: sanitizedCurrencyCode(candidate.currencyCode),
            directionRaw: "expense",
            categoryRaw: category.isEmpty ? "訂閱" : category,
            accountName: account.isEmpty
                ? AccountBalanceCalculator.defaultAccountName(
                    preferred: "信用卡")
                : account,
            dayOfMonth: day
        )
        rule.frequencyRaw = sanitizedFrequencyRaw(candidate.frequencyRaw)
        rule.ledgerName = FeatureStore.currentLedger // v4.1.200
        rule.nextDate = candidate.nextExpectedDate
        // Round62：候選 nextExpected 已過（鏈尾舊、遲咗確認）
        // 以前原樣入規則，產生器將中間期數逐期倒返入待確認。
        // 生產路徑傳 referenceDate：跟 anchor 滾去未來第一期
        // （同 resumedRule 同一哲學，唔補產生確認之前嘅期）。
        if let referenceDate = referenceDate {
            rule.anchorDay = anchor
            rule.nextDate = SubscriptionDueDate.nextDueDate(
                for: rule, from: referenceDate, calendar: calendar)
        }
        // ContinuousRound7：保留 29–31 號 anchor，dayOfMonth clamp
        // 到 28 之後推下期唔好漂移。
        rule.anchorDay = anchor
        rule.enabled = true
        return rule
    }

    /// 確認候選入規則清單：加價／恢復扣款嗰陣更新返現有同商戶同週期規則
    /// （金額、下次日期、重新啟用），唔好加多一條重複規則兩邊一齊產生；
    /// 同商戶第二個訂閱（金額唔同、唔係加價證據）就照加新規則。
    /// 回傳新清單同有冇更新咗現有規則。
    static func applying(
        candidate: Candidate,
        to rules: [RecurringRule],
        calendar: Calendar = .current,
        referenceDate: Date? = nil
    ) -> (rules: [RecurringRule], updatedExisting: Bool) {
        // Round75 fuzz4：損壞候選（金額 ≤0／商戶淨零寬）
        // 以前照加一條永遠唔產生嘅規則、或者改走現有規則
        // 金額做負數。detect 本身有守衛，呢度再擋一次。
        guard candidate.amountMinor > 0,
              !LedgerSearch.strippingInvisibleFormatCharacters(
                candidate.merchant)
                .trimmingCharacters(
                    in: .whitespacesAndNewlines).isEmpty else {
            return (rules: rules, updatedExisting: false)
        }
        // ContinuousRound7：加價同減價都係同一條規則改價。以前
        // 只認加價證據，98→88 減價確認會加多一條 88 規則，
        // 舊 98 規則照產生，之後每月兩筆。
        let previousEvidence = candidate.evidence.dropLast().last
        // 可變金額賬單金額波動唔係改價證據，唔好用舊金額配規則。
        // Round62：上一筆證據貨幣同候選唔同（USD 10 → HKD 78）
        // 以前直接比 minor 數字，匯率差當改價證據，仲用候選
        // 貨幣去配舊規則金額——改價判斷用港幣等值，配規則
        // 用返證據自己嘅貨幣。
        let priceChanged = !isVariableBillNormalizedMerchant(candidate.normalizedMerchant)
            && (previousEvidence.map { previous in
            let previousHKD = FeatureStore.hkdEquivalent(
                amountMinor: previous.amountMinor,
                currencyCode: previous.currencyCode)
            let candidateHKD = FeatureStore.hkdEquivalent(
                amountMinor: candidate.amountMinor,
                currencyCode: candidate.currencyCode)
            return previousHKD > 0
                && abs(Double(candidateHKD) - Double(previousHKD))
                    / Double(previousHKD) > 0.05
        } ?? false)
        let candidateDay = calendar.component(.day, from: candidate.lastDate)
        let matches = rules.indices.filter { index in
            let rule = rules[index]
            // Round51：收入規則唔可以俾支出候選「更新」——
            // 以前確認訂閱會改走薪金規則金額／日期仲重新啟用，
            // 方向照係收入，之後每月生收入交易。
            guard rule.isExpenseRule else { return false }
            guard rule.normalizedFrequencyRaw
                    == sanitizedFrequencyRaw(
                        candidate.frequencyRaw) else { return false }
            guard sameMerchant(ruleMerchant: rule.merchant, normalizedMerchant: candidate.normalizedMerchant) else { return false }
            let amountMatches = amountClose(
                rule: rule, amountMinor: candidate.amountMinor,
                currencyCode: candidate.currencyCode, tolerance: 0.05)
            let previousMatches = priceChanged && (previousEvidence.map {
                amountClose(rule: rule, amountMinor: $0.amountMinor,
                            currencyCode: $0.currencyCode, tolerance: 0.05)
            } ?? false)
            guard amountMatches || previousMatches else { return false }
            // 日子接近先係同一訂閱；日子差好遠而金額接近係同商戶
            // 第二個訂閱，要加新規則唔好改走第一條。例外：證據
            // 顯示改價而且舊價對上規則——扣款日可能同時改咗，
            // 仍然係同一條規則。
            if ruleDayClose(rule: rule, candidateDay: candidateDay, calendar: calendar) {
                return true
            }
            return previousMatches && !amountMatches
        }
        let chosenIndex: Int?
        if matches.count <= 1 {
            chosenIndex = matches.first
        } else {
            // 多條同商戶規則：揀扣款日最接近嗰條（同額距離
            // 取先出現嗰條，結果穩定）；揀唔到就當新訂閱加。
            // Overnight round25：以前 first(where: dayClose)
            // 揀第一條「夠近」嘅，唔係最接近嗰條——1 號同
            // 3 號兩條規則、候選 4 號，會更新錯 1 號嗰條。
            func dayDistance(_ index: Int) -> Int {
                let ruleDay = SubscriptionDueDate.anchorDay(
                    for: rules[index], calendar: calendar)
                if ruleDay >= 28 && candidateDay >= 28 { return 0 }
                let rawDiff = abs(ruleDay - candidateDay)
                return min(rawDiff, 31 - rawDiff)
            }
            let closeMatches = matches.filter {
                ruleDayClose(rule: rules[$0], candidateDay: candidateDay,
                             calendar: calendar)
            }
            // 冇一條日子接近（多條都係改價證據配上）就唔估，
            // 當新訂閱加，同舊行為一致。
            chosenIndex = closeMatches.min {
                dayDistance($0) < dayDistance($1)
            }
        }
        var updated = rules
        if let index = chosenIndex {
            updated[index].amountMinor = candidate.amountMinor
            // Round62：更新路徑以前原樣寫候選貨幣（padded／
            // 全形），makeRule 新規則路徑就有正規化，兩邊唔一致。
            // Round75：貨幣消毒同 anchor 推斷同 makeRule 一致
            // （月尾鏈更新唔好將 anchor 31 改做 28）。
            updated[index].currencyCode = sanitizedCurrencyCode(
                candidate.currencyCode)
            let anchor = min(max(candidate.anchorDay ?? candidateDay,
                                 1), 31)
            updated[index].dayOfMonth = min(anchor, 28)
            updated[index].anchorDay = anchor
            updated[index].nextDate = candidate.nextExpectedDate
            if let referenceDate = referenceDate {
                // 同 makeRule：nextExpected 已過就滾去未來第一期，
                // 唔好重新啟用嗰陣倒返中間期數。
                updated[index].nextDate = SubscriptionDueDate.nextDueDate(
                    for: updated[index], from: referenceDate,
                    calendar: calendar)
            }
            updated[index].enabled = true
            return (rules: updated, updatedExisting: true)
        }
        updated.append(makeRule(
            from: candidate, calendar: calendar,
            referenceDate: referenceDate))
        return (rules: updated, updatedExisting: false)
    }
}

// MARK: - 本機儲存（忽略記憶／提醒隱藏／到期日 sidecar／提醒開關）

enum SubscriptionRadarStore {
    private static let ignoredKey = "subscriptionRadarIgnoredKeys"
    private static let hiddenReminderKey = "subscriptionReminderHiddenKeys"
    private static let expiryKey = "subscriptionRuleExpiryDates"
    static let reminderEnabledKey = "subscriptionReminderEnabled"

    static var ignoredKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: ignoredKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: ignoredKey) }
    }

    static func ignore(_ candidate: SubscriptionRadar.Candidate) {
        var keys = ignoredKeys
        keys.insert(candidate.ignoreKey)
        ignoredKeys = keys
    }

    static var hiddenReminderKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: hiddenReminderKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: hiddenReminderKey) }
    }

    static func hideReminder(key: String) {
        var keys = hiddenReminderKeys
        keys.insert(key)
        // Round6：順手清走過期 key，唔好無限增長。
        hiddenReminderKeys = SubscriptionReminderLogic.prunedHiddenKeys(keys)
    }

    /// 提醒開關預設開。
    static var reminderEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: reminderEnabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: reminderEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: reminderEnabledKey) }
    }

    /// Round137 效能：expiryDate(forRuleID:) 逐行叫，
    /// 以前每行都將成份 sidecar JSON decode 一次（規則
    /// 列表＋提醒 banner 每 render O（規則數×sidecar））。
    /// 以原始 Data 驗證快取（同 FeatureStore.exchangeRates
    /// 同一招）：Data 冇變先用快取，經 defaults 直接寫入
    /// （還原／測試）即刻失效，唔讀舊值。
    private static let expiryMapCacheLock = NSLock()
    private nonisolated(unsafe) static var expiryMapCache:
        (data: Data, value: [String: Double])? = nil

    /// Round23：internal 俾備份匯出／還原批量讀寫到期日 sidecar。
    static var expiryMap: [String: Double] {
        get {
            guard let data = UserDefaults.standard.data(forKey: expiryKey) else {
                expiryMapCacheLock.lock()
                expiryMapCache = nil
                expiryMapCacheLock.unlock()
                return [:]
            }
            expiryMapCacheLock.lock()
            if let cached = expiryMapCache, cached.data == data {
                let value = cached.value
                expiryMapCacheLock.unlock()
                return value
            }
            expiryMapCacheLock.unlock()
            let decoded = (try? JSONDecoder().decode(
                [String: Double].self, from: data)) ?? [:]
            expiryMapCacheLock.lock()
            expiryMapCache = (data: data, value: decoded)
            expiryMapCacheLock.unlock()
            return decoded
        }
        set {
            // Round62：一條 NaN／inf／天文數字到期日以前令成個
            // map JSON encode 失敗，全部到期日寫入靜靜消失
            // （舊 map 留低）。寫入前逐條消毒，合法嘅照寫。
            let sanitized = newValue.filter {
                $0.value.isFinite
                    && $0.value > -2_208_988_800
                    && $0.value < 253_402_300_800
            }
            if let data = try? JSONEncoder().encode(sanitized) {
                UserDefaults.standard.set(data, forKey: expiryKey)
            }
        }
    }

    static func expiryDate(forRuleID ruleID: String) -> Date? {
        guard let interval = expiryMap[ruleID] else { return nil }
        // Overnight round9：損壞備份可以寫入 NaN／inf／天文
        // 數字 epoch，Date 同 daysUntil 計出嚟嘅日數會變
        // 垃圾甚至溢出。合法到期日一定喺合理年份範圍入面，
        // 範圍外當冇設定到期日。
        guard interval.isFinite,
              interval > -2_208_988_800,      // 1900-01-01
              interval < 253_402_300_800 else { return nil }  // 9999-12-31
        return Date(timeIntervalSince1970: interval)
    }

    static func setExpiryDate(_ date: Date?, forRuleID ruleID: String) {
        var map = expiryMap
        if let date = date {
            map[ruleID] = date.timeIntervalSince1970
        } else {
            map.removeValue(forKey: ruleID)
        }
        expiryMap = map
    }
}

// MARK: - 到期日 / 每月等值計算

enum SubscriptionDueDate {

    /// ContinuousRound7：原定扣款日。anchorDay 有就跟佢，
    /// 冇就由 nextDate 推斷；舊規則 dayOfMonth clamp 咗做 28、
    /// nextDate 係 31 號嗰陣跟 nextDate，唔好俾 28 蓋過。
    /// GH331：明示 anchorDay 唔可以俾 nextDate 覆蓋——以前
    /// anchor 27 號、nextDate 12 月 30 號嗰陣回傳 30，推下期
    /// 變 1 月 30 號而唔係原定 1 月 27 號，扣款日永久漂移。
    /// 所有寫入 anchorDay 嘅路徑（雷達確認／編輯草稿／產生器）
    /// 存嘅都係真 anchor，legacy clamp 28 只出現喺 anchorDay
    /// 係 nil、dayOfMonth 停喺 28 嗰陣，嗰種先由 nextDate 推斷。
    static func anchorDay(for rule: RecurringRule, calendar: Calendar = .current) -> Int {
        if let stored = rule.anchorDay {
            return min(max(stored, 1), 31)
        }
        if let nextDate = rule.nextDate {
            return min(max(calendar.component(.day, from: nextDate), 1), 31)
        }
        return min(max(rule.dayOfMonth, 1), 31)
    }

    /// ContinuousRound7：停用咗嘅規則重新啟用——下次到期推去
    /// 未來第一期（今日到期就今日），停用期間唔補產生。以前
    /// 列表開關直接翻 enabled，nextDate 停喺幾個月前，產生器
    /// 會將停用期間逐期倒返入待確認；訂閱編輯頁儲存就會推去
    /// 未來，兩個入口行為唔一致。
    static func resumedRule(
        _ rule: RecurringRule, from reference: Date = Date(), calendar: Calendar = .current
    ) -> RecurringRule {
        var resumed = rule
        resumed.enabled = true
        resumed.anchorDay = anchorDay(for: rule, calendar: calendar)
        resumed.nextDate = nextDueDate(for: rule, from: reference, calendar: calendar)
        return resumed
    }

    /// v4.1.204 area C（5133／4935）：週期長短排序，轉短週期
    /// 先要重計到期日（見 cycleSwitchNextDate）。
    static func frequencyRank(_ raw: String) -> Int {
        switch RecurringRule.canonicalFrequencyRaw(raw) {
        case "daily": return 1
        case "weekly": return 2
        case "bimonthly": return 4
        case "yearly": return 5
        default: return 3 // monthly／未知
        }
    }

    /// v4.1.204 area C（5133／4935）：年費轉月費（或任何長週期
    /// 轉短週期）而下次扣款日冇改過嗰陣，草稿日期係舊週期到期
    /// 日（年費最遠 12 個月後），照存 nextDate 會令規則死寂到
    /// 嗰日先再產生——用戶以為轉咗月費，其實成年冇扣款提醒。
    /// 跟 anchor 日子重計新週期下一期：月／雙月＝今個月 anchor
    /// 日（過咗推一期）、週＝下一個同 weekday、日＝今日。唔係
    /// 轉短週期就回 nil，呼叫方照用草稿日期（用戶改過日期亦
    /// 唔行呢度，makeRule 把關）。
    static func cycleSwitchNextDate(
        existing: RecurringRule, newFrequencyRaw: String,
        from reference: Date = Date(), calendar: Calendar = .current
    ) -> Date? {
        let newFrequency = RecurringRule.canonicalFrequencyRaw(newFrequencyRaw)
        guard frequencyRank(newFrequency)
                < frequencyRank(existing.normalizedFrequencyRaw)
        else { return nil }
        let today = calendar.startOfDay(for: reference)
        let anchor = anchorDay(for: existing, calendar: calendar)
        switch newFrequency {
        case "daily":
            return today
        case "weekly":
            let targetWeekday = existing.nextDate.map {
                calendar.component(.weekday, from: $0)
            } ?? calendar.component(.weekday, from: today)
            let delta = (targetWeekday
                - calendar.component(.weekday, from: today) + 7) % 7
            return calendar.date(
                byAdding: .day, value: delta, to: today) ?? today
        default: // monthly / bimonthly
            let components = calendar.dateComponents(
                [.year, .month], from: reference)
            var date = clampedDate(
                year: components.year ?? 2000,
                month: components.month ?? 1,
                day: anchor, calendar: calendar) ?? today
            if date < today {
                date = advancedDate(
                    from: date, frequencyRaw: newFrequency,
                    anchorDay: anchor, calendar: calendar)
            }
            return date
        }
    }

    /// advancedDate 嘅逆運算：由一個到期日退返上一期，anchor
    /// 日子夾月尾（3 月 31 退 2 月 28，再退 1 月 31）。
    static func previousDate(
        from date: Date, frequencyRaw: String,
        anchorDay: Int? = nil, calendar: Calendar = .current
    ) -> Date {
        let start = calendar.startOfDay(for: date)
        let anchor = anchorDay
            ?? calendar.component(.day, from: start)
        let components = calendar.dateComponents(
            [.year, .month], from: start)
        let year = components.year ?? 2000
        let month = components.month ?? 1
        switch RecurringRule.canonicalFrequencyRaw(frequencyRaw) {
        case "daily":
            return calendar.date(byAdding: .day, value: -1, to: start) ?? start
        case "weekly":
            return calendar.date(byAdding: .day, value: -7, to: start) ?? start
        case "yearly":
            return clampedDate(
                year: year - 1, month: month,
                day: anchor, calendar: calendar) ?? start
        case "bimonthly":
            var prevYear = year
            var prevMonth = month - 2
            if prevMonth < 1 { prevMonth += 12; prevYear -= 1 }
            return clampedDate(
                year: prevYear, month: prevMonth,
                day: anchor, calendar: calendar) ?? start
        default: // monthly
            var prevYear = year
            var prevMonth = month - 1
            if prevMonth < 1 { prevMonth = 12; prevYear -= 1 }
            return clampedDate(
                year: prevYear, month: prevMonth,
                day: anchor, calendar: calendar) ?? start
        }
    }

    /// v4.1.204 area C（5341）：備份還原帶入嘅規則唔好一次過
    /// 補產生洪水。以前還原唔經 resumedRule，nextDate／
    /// lastGeneratedMonth 停喺備份時刻，舊 3 年月費備份一開
    /// app 就倒約 36 筆待確認（產生器 cap 120 期）。還原嗰陣
    /// 將到期推前到最多補最近 3 期（今期＋之前兩期）：指紋擋
    /// 到嘅期唔重入、真係漏咗嘅最近期數照補，更舊嘅當已處理
    /// 唔追溯。停用規則唔郁（重新啟用 resumedRule 會滾去未來
    /// 第一期，唔補停用期）；未到期規則原封不動。
    static func cappingRestoredBacklog(
        _ rule: RecurringRule, from reference: Date = Date(),
        calendar: Calendar = .current
    ) -> RecurringRule {
        guard rule.enabled else { return rule }
        var capped = rule
        let today = calendar.startOfDay(for: reference)
        let frequency = rule.normalizedFrequencyRaw
        let anchor = anchorDay(for: rule, calendar: calendar)
        if let nextDate = rule.nextDate {
            let start = calendar.startOfDay(for: nextDate)
            guard start < today else { return rule }
            let due = nextDueDate(
                for: rule, from: reference, calendar: calendar)
            let backTwo = previousDate(
                from: previousDate(
                    from: due, frequencyRaw: frequency,
                    anchorDay: anchor, calendar: calendar),
                frequencyRaw: frequency,
                anchorDay: anchor, calendar: calendar)
            // backTwo 唔遲過原 nextDate＝本身已經 <= 3 期，唔郁。
            if backTwo > start {
                capped.nextDate = backTwo
                capped.anchorDay = anchor
            }
            return capped
        }
        // legacy 冇 nextDate：跟 lastGeneratedMonth／年份封頂。
        let components = calendar.dateComponents(
            [.year, .month], from: reference)
        let currentYear = components.year ?? 2000
        let currentMonth = components.month ?? 1
        switch frequency {
        case "monthly", "bimonthly":
            let step = frequency == "bimonthly" ? 2 : 1
            guard let last = parseLastGeneratedMonth(
                rule.lastGeneratedMonth) else { return rule }
            let floorTotal = currentYear * 12 + (currentMonth - 1)
                - 3 * step
            let lastTotal = last.year * 12 + (last.month - 1)
            if lastTotal < floorTotal {
                let floorYear = floorTotal / 12
                let floorMonth = floorTotal % 12 + 1
                capped.lastGeneratedMonth = String(
                    format: "%04d-%02d", floorYear, floorMonth)
            }
        case "yearly":
            if let lastYear = parseLastGeneratedYear(
                rule.lastGeneratedMonth),
               lastYear < currentYear - 3 {
                capped.lastGeneratedMonth = String(currentYear - 3)
            }
        default:
            break // daily／weekly 冇 nextDate 只產生今日一期
        }
        return capped
    }

    /// v4.1.204 area C（5341）：「已扣嗰期」守衛商戶比對——銀行
    /// 寫 Netflix.com／www.netflix.com，規則寫 Netflix，以前
    /// LedgerSearch.equal 全等對唔上，forecast remaining 雙計。
    /// 剝 www.／域名尾綴再全等或空格前綴，同 web
    /// _subMerchantMatch 一把尺。
    static func chargeGuardMerchantMatches(
        _ lhs: String, _ rhs: String
    ) -> Bool {
        func norm(_ value: String) -> String {
            var key = LedgerSearch.normalized(
                value.trimmingCharacters(
                    in: .whitespacesAndNewlines))
            if key.hasPrefix("https://") {
                key = String(key.dropFirst(8))
            } else if key.hasPrefix("http://") {
                key = String(key.dropFirst(7))
            }
            if key.hasPrefix("www.") {
                key = String(key.dropFirst(4))
            }
            let suffixes = [
                ".com.hk", ".com", ".hk", ".net", ".org", ".io",
                ".co", ".app", ".tv", ".me", ".info", ".biz",
                ".cc", ".ai", ".cloud", ".store", ".online",
                ".site", ".live", ".video", ".music"
            ]
            for suffix in suffixes where key.hasSuffix(suffix) {
                key = String(key.dropLast(suffix.count))
                break
            }
            while let last = key.last,
                  " .-_/".contains(last) {
                key.removeLast()
            }
            return key.trimmingCharacters(
                in: .whitespacesAndNewlines)
        }
        let a = norm(lhs)
        let b = norm(rhs)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || a.hasPrefix(b + " ") || b.hasPrefix(a + " ")
    }

    /// 下次到期日：monthly / bimonthly / yearly 跟 nextDate 向前滾
    /// （冇 nextDate 就用 anchorDay／dayOfMonth 計，短月夾到月尾）；
    /// daily / weekly 跟 nextDate 以 1 / 7 日向前滾。
    static func nextDueDate(for rule: RecurringRule, from reference: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: reference)
        let frequency = rule.normalizedFrequencyRaw
        let anchor = anchorDay(for: rule, calendar: calendar)
        switch frequency {
        case "daily", "weekly":
            let step = frequency == "daily" ? 1 : 7
            var date = calendar.startOfDay(for: rule.nextDate ?? reference)
            if date < today {
                // Overnight round9：由今日向前計，唔好用
                // jumps * step 由異常舊嘅 nextDate 加起
                // （乘法溢出風險）。
                // Round75 fuzz4：elapsed 啱啱整除嗰陣今日就係
                // 到期日，以前推去 today + step 跳過今日嗰期
                // ——weekly 規則今日到期提醒唔出、預測唔計、
                // 重新啟用跳過今日，同 monthly「今日到期保留
                // 今日」同 resumedRule 約定打架；daily 更加
                // 永遠跳過今日。整除就回今日。
                let elapsed = calendar.dateComponents([.day], from: date, to: today).day ?? 0
                let remainder = elapsed % step
                date = remainder == 0 ? today : (calendar.date(
                    byAdding: .day, value: step - remainder,
                    to: today) ?? today)
            }
            return date
        case "yearly":
            if let nextDate = rule.nextDate {
                // 保留原定月／日向前滾：2 月 29 號年費喺非閏年係 2 月 28，
                // 到閏年要返去 29，唔好逐年加一年漂移走。
                return rolledForward(
                    from: calendar.startOfDay(for: nextDate),
                    frequencyRaw: frequency, anchorDay: anchor,
                    today: today, calendar: calendar)
            }
            // 冇 nextDate：今個月 anchor 日（31 號喺短月夾月尾，
            // 以前一律 clamp 28，1 月都顯示 28 號到期）。
            let components = calendar.dateComponents([.year, .month], from: reference)
            var date = clampedDate(
                year: components.year ?? 2000, month: components.month ?? 1,
                day: anchor, calendar: calendar) ?? today
            if date < today {
                date = advancedDate(from: date, frequencyRaw: "yearly",
                                    anchorDay: anchor, calendar: calendar)
            }
            return date
        default: // monthly / bimonthly（未知頻率當 monthly）
            if let nextDate = rule.nextDate {
                // 保留原定日子向前滾：1 月 31 號到期，2 月夾到月尾，
                // 3 月要返去 31，唔好逐月加一個月漂移做 28／29 號。
                return rolledForward(
                    from: calendar.startOfDay(for: nextDate),
                    frequencyRaw: frequency, anchorDay: anchor,
                    today: today, calendar: calendar)
            }
            let components = calendar.dateComponents([.year, .month], from: reference)
            var date = clampedDate(
                year: components.year ?? 2000, month: components.month ?? 1,
                day: anchor, calendar: calendar) ?? today
            if date < today {
                date = advancedDate(from: date, frequencyRaw: frequency,
                                    anchorDay: anchor, calendar: calendar)
            }
            return date
        }
    }

    /// 由過去到期日向前滾到今日或之後第一期（anchor 夾月尾）。
    /// Round51：以前逐期行上限 10,000 次，nextDate 異常舊
    /// （月費 833 年前／年費一萬年前，損壞備份）滾唔到今日，
    /// 回傳仲係過去——重新啟用規則（resumedRule）之後產生器
    /// 將停用期倒返 120 筆入待確認，提醒／列表下次日期亦
    /// 顯示古董日。先用月份差跳去接近今日嗰期（留一期
    /// 餘裕俾日子夾月尾），再逐期行最多幾步，結果同逐期
    /// 滾完全一致（今日到期嗰期唔跳過）。
    private static func rolledForward(
        from start: Date, frequencyRaw: String, anchorDay: Int,
        today: Date, calendar: Calendar
    ) -> Date {
        var date = start
        guard date < today else { return date }
        let stepMonths: Int
        switch RecurringRule.canonicalFrequencyRaw(frequencyRaw) {
        case "bimonthly": stepMonths = 2
        case "yearly": stepMonths = 12
        default: stepMonths = 1
        }
        let from = calendar.dateComponents([.year, .month], from: date)
        let to = calendar.dateComponents([.year, .month], from: today)
        if let fromYear = from.year, let fromMonth = from.month,
           let toYear = to.year, let toMonth = to.month {
            let monthDiff = (toYear - fromYear) * 12 + (toMonth - fromMonth)
            let jumpPeriods = monthDiff / stepMonths - 1
            if jumpPeriods > 0 {
                let totalMonths = fromYear * 12 + (fromMonth - 1)
                    + jumpPeriods * stepMonths
                if let jumped = clampedDate(
                    year: totalMonths / 12,
                    month: totalMonths % 12 + 1,
                    day: anchorDay, calendar: calendar) {
                    date = jumped
                }
            }
        }
        var iterations = 0
        while date < today && iterations < 10_000 {
            let next = advancedDate(
                from: date, frequencyRaw: frequencyRaw,
                anchorDay: anchorDay, calendar: calendar)
            // 日曆異常回退（advanced 唔前進）唔好空轉一萬次。
            guard next > date else { break }
            date = next
            iterations += 1
        }
        return date
    }

    /// 指定年／月／日，日子超出當月日數就夾到月尾。
    private static func clampedDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        var first = DateComponents()
        first.year = year
        first.month = month
        first.day = 1
        guard let monthStart = calendar.date(from: first) else { return nil }
        let daysInMonth = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 28
        var target = DateComponents()
        target.year = year
        target.month = month
        target.day = min(max(day, 1), daysInMonth)
        return calendar.date(from: target)
    }

    /// 由一個到期日推去下一個週期，保留 anchor 日子（1 月 31 號月費
    /// 下次係 2 月 28，再下次返 3 月 31；2 月 29 號年費非閏年 2 月 28、
    /// 閏年返 29）。RecurringGenerator 同 nextDueDate 共用，唔好用
    /// date(byAdding: .month) 逐次加，日子會漂移走。
    static func advancedDate(
        from date: Date,
        frequencyRaw: String,
        anchorDay: Int? = nil,
        calendar: Calendar = .current
    ) -> Date {
        let start = calendar.startOfDay(for: date)
        let anchor = anchorDay ?? calendar.component(.day, from: start)
        let normalizedFrequency = RecurringRule.canonicalFrequencyRaw(
            frequencyRaw)
        let components = calendar.dateComponents([.year, .month], from: start)
        let year = components.year ?? 2000
        let month = components.month ?? 1
        switch normalizedFrequency {
        case "daily":
            return calendar.date(byAdding: .day, value: 1, to: start) ?? start
        case "weekly":
            return calendar.date(byAdding: .day, value: 7, to: start) ?? start
        case "yearly":
            return clampedDate(year: year + 1, month: month, day: anchor, calendar: calendar) ?? start
        case "bimonthly":
            var nextYear = year
            var nextMonth = month + 2
            if nextMonth > 12 { nextMonth -= 12; nextYear += 1 }
            return clampedDate(year: nextYear, month: nextMonth, day: anchor, calendar: calendar) ?? start
        default: // monthly
            var nextYear = year
            var nextMonth = month + 1
            if nextMonth > 12 { nextMonth = 1; nextYear += 1 }
            return clampedDate(year: nextYear, month: nextMonth, day: anchor, calendar: calendar) ?? start
        }
    }

    static func daysUntil(_ date: Date, from reference: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: reference),
            to: calendar.startOfDay(for: date)
        ).day ?? 0
    }

    /// 每月等值（顯示貨幣 minor units）：yearly ÷12、bimonthly ÷2、
    /// weekly ×52÷12、daily ×365÷12（Overnight round5 Part C
    /// C12：以前 ×30，一年少計 5 日，約差 1.4%）。
    static func monthlyEquivalentMinor(for rule: RecurringRule) -> Int {
        // Round102：零／負額規則產生器一律跳過、每月
        // 總額一早唔計，但逐條「每月約」以前照出負數，
        // 同總額對唔上。非正額等值係 0，同一把尺。
        guard rule.amountMinor > 0 else { return 0 }
        let converted = FeatureStore.convertedMinor(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
        switch rule.normalizedFrequencyRaw {
        case "bimonthly":
            return Int((Double(converted) / 2.0).rounded())
        case "yearly":
            return Int((Double(converted) / 12.0).rounded())
        case "weekly":
            return Int((Double(converted) * 52.0 / 12.0).rounded())
        case "daily":
            return Int((Double(converted) * 365.0 / 12.0).rounded())
        default:
            return converted
        }
    }

    static func monthlyTotalMinor(rules: [RecurringRule]) -> Int {
        // Overnight round9：規則數量／金額異常（損壞備份）嗰陣
        // 逐條 += 可以溢出 crash 訂閱頁／LocalAI／預測。
        // Overnight round45：金額 <= 0 嘅規則產生器一律跳過，
        // 以前負數規則照入每月等值，訂閱總額俾佢拉低甚至變負，
        // 同實際會扣嘅錢對唔上。總額同產生器同一把尺。
        rules.filter { $0.enabled && $0.isExpenseRule && $0.amountMinor > 0 }
            .reduce(0) {
                FeatureStore.saturatingAddMinor(
                    $0, monthlyEquivalentMinor(for: $1))
            }
    }

    /// Overnight round45：今個月仲未到期嘅定期金額（現金流口徑，
    /// 顯示貨幣 minor units）。預測以前將「每月等值」成份加落
    /// 今月已支上面：今個月已經扣咗嗰期雙重計算，年費又每個月
    /// 攤分入預測（Part C C7，round34 記錄未修）。而家逐條規則
    /// 由下次到期日起，數今個月內仲有幾多期未到期，逐期全額計
    /// （年費到期嗰個月計全額、唔到期嗰個月計 0；daily／weekly
    /// 計埋月內每一期）。到期日已過嗰期產生器已經出咗待確認
    /// 交易，唔喺度重覆計（待確認本身唔入預測已支，同其他
    /// 待確認一致）。legacy 冇 nextDate 嘅 monthly／bimonthly／
    /// yearly 靠 lastGeneratedMonth 判斷今期產生咗未／今個月
    /// 係咪到期月，同 RecurringGenerator 同一把尺。
    static func remainingThisMonthMinor(
        rules: [RecurringRule],
        direction: TransactionDirection,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        FeatureStore.saturatingInt(fromDouble:
            remainingThisMonthDoubleMinor(
                rules: rules, direction: direction,
                referenceDate: referenceDate,
                calendar: calendar))
    }

    /// Round91 fuzz7：未飽和版——預測將未到期定期加落
    /// 今月已支嗰陣，飽和 Int 先加再同平均比大小，真額
    /// 超過 Int.max 嗰陣預測俾夾細（同 round78 統計／
    /// 預算 Double 累計同一類，預測漏咗）。
    static func remainingThisMonthDoubleMinor(
        rules: [RecurringRule],
        direction: TransactionDirection,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Double {
        let today = calendar.startOfDay(for: referenceDate)
        let monthComponents = calendar.dateComponents(
            [.year, .month], from: referenceDate)
        guard let year = monthComponents.year,
              let month = monthComponents.month,
              let monthStart = calendar.date(from: monthComponents),
              let nextMonthStart = calendar.date(
                byAdding: .month, value: 1, to: monthStart)
        else { return 0 }
        var total = 0.0
        for rule in rules where rule.enabled
            && rule.amountMinor > 0
            && rule.normalizedDirection == direction {
            if rule.nextDate == nil,
               legacyRuleNotDueThisMonth(
                   rule, year: year, month: month) {
                continue
            }
            var due = nextDueDate(
                for: rule, from: referenceDate, calendar: calendar)
            // nextDueDate 保證 >= 今日；異常日曆回退嗰陣唔好
            // 將已到期嗰期當未扣重覆計。
            guard due >= today else { continue }
            let converted = FeatureStore.convertedMinor(
                amountMinor: rule.amountMinor,
                currencyCode: rule.currencyCode)
            var iterations = 0
            while due < nextMonthStart && iterations < 400 {
                total += Double(converted)
                let next = advancedDate(
                    from: due,
                    frequencyRaw: rule.normalizedFrequencyRaw,
                    anchorDay: anchorDay(for: rule, calendar: calendar),
                    calendar: calendar)
                guard next > due else { break }
                due = next
                iterations += 1
            }
        }
        return total
    }

    /// Round75 fuzz4：lastGeneratedMonth 共用解析（產生器同
    /// remainingThisMonth 同一把尺）。以前淨認 padded
    /// 「2026-12」——全形「２０２６-１２」、斜線「2026/12」、
    /// 緊湊「202612」、連日「2026-12-15」全部當冇記錄，
    /// 漏期補唔返、預測雙重計算。年份封頂 1900–2200
    /// （損壞值唔好令 addMonths 溢出），月份 1–12 先認。
    static func parseLastGeneratedMonth(
        _ raw: String
    ) -> (year: Int, month: Int)? {
        let cleaned = LedgerSearch
            .strippingInvisibleFormatCharacters(raw)
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(
            whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." })
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        let year: Int?
        let month: Int?
        if parts.count == 1, parts[0].count == 6,
           parts[0].allSatisfy({ $0.isNumber && $0.isASCII }) {
            year = Int(parts[0].prefix(4))
            month = Int(parts[0].suffix(2))
        } else if parts.count == 2 || parts.count == 3 {
            year = Int(parts[0])
            month = Int(parts[1])
        } else {
            return nil
        }
        guard let year = year, let month = month,
              (1900...2200).contains(year),
              (1...12).contains(month) else { return nil }
        return (year: year, month: month)
    }

    /// yearly legacy lastGeneratedMonth 存年份（或者月格式
    /// 留低）：抽年份，全形寫法一樣認。
    static func parseLastGeneratedYear(_ raw: String) -> Int? {
        if let parsed = parseLastGeneratedMonth(raw) {
            return parsed.year
        }
        let cleaned = LedgerSearch
            .strippingInvisibleFormatCharacters(raw)
            .folding(options: [.widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 4,
              let year = Int(cleaned.prefix(4)),
              (1900...2200).contains(year) else { return nil }
        return year
    }

    /// legacy 冇 nextDate 規則：今期已經產生咗、或者今個月
    /// 根本唔係到期月（bimonthly 隔月），回 true 唔計入
    /// 今個月未扣。冇 lastGeneratedMonth（新規則）當今期未產生，
    /// 跟 nextDueDate 嘅今個月到期日計，同產生器一致。
    private static func legacyRuleNotDueThisMonth(
        _ rule: RecurringRule, year: Int, month: Int
    ) -> Bool {
        switch rule.normalizedFrequencyRaw {
        case "yearly":
            // yearly legacy lastGeneratedMonth 存年份。
            // Round51：padded／月格式（2026-12）以前當冇記錄，
            // 今年已產生嗰期又計入今個月未扣，預測雙重計算。
            // Round75：全形／斜線／緊湊寫法同產生器共用解析。
            if let lastYear = parseLastGeneratedYear(
                rule.lastGeneratedMonth) {
                return lastYear >= year
            }
            return false
        case "daily", "weekly":
            return false
        default:
            // monthly／bimonthly／未知頻率（產生器當 monthly）。
            guard let last = parseLastGeneratedMonth(
                rule.lastGeneratedMonth) else { return false }
            let monthDiff = (year - last.year) * 12
                + (month - last.month)
            if monthDiff <= 0 { return true }
            // bimonthly 到期月係上次產生之後每兩個月，
            // 奇數月差嗰個月唔到期（產生器由 last+2 開始行）。
            if rule.normalizedFrequencyRaw == "bimonthly",
               monthDiff % 2 != 0 {
                return true
            }
            return false
        }
    }

    /// Overnight round9：定期產生器用——到期日異常舊嗰陣跳去
    /// 最近 cap 期範圍嘅第一期，唔好逐期行幾千年。due 已經
    /// 喺 cap 期之內（或者未到期）就原封不動回傳；跳躍之後
    /// 由回傳日期到今日嘅期數 <= cap + 1，產生器逐期行都
    /// 有界。日子跟 anchorDay 夾月尾，同 advancedDate 一致。
    static func skippingOverduePeriods(
        from due: Date,
        frequencyRaw: String,
        anchorDay: Int,
        cap: Int,
        today: Date,
        calendar: Calendar = .current
    ) -> Date {
        let start = calendar.startOfDay(for: due)
        let todayStart = calendar.startOfDay(for: today)
        guard start <= todayStart, cap > 0 else { return start }
        let stepMonths: Int
        switch RecurringRule.canonicalFrequencyRaw(frequencyRaw) {
        case "bimonthly": stepMonths = 2
        case "yearly": stepMonths = 12
        default: stepMonths = 1
        }
        let dueComponents = calendar.dateComponents([.year, .month], from: start)
        let todayComponents = calendar.dateComponents([.year, .month], from: todayStart)
        guard let dueYear = dueComponents.year, let dueMonth = dueComponents.month,
              let todayYear = todayComponents.year,
              let todayMonth = todayComponents.month else { return start }
        let monthDiff = (todayYear - dueYear) * 12 + (todayMonth - dueMonth)
        // 已過期數約 monthDiff / stepMonths；未超 cap 唔使跳。
        guard monthDiff / stepMonths >= cap else { return start }
        let jumpPeriods = monthDiff / stepMonths - cap + 1
        let targetTotalMonths = dueYear * 12 + (dueMonth - 1)
            + jumpPeriods * stepMonths
        let targetYear = targetTotalMonths / 12
        let targetMonth = targetTotalMonths % 12 + 1
        return clampedDate(
            year: targetYear, month: targetMonth,
            day: anchorDay, calendar: calendar) ?? start
    }
}

// MARK: - 香港常用訂閱目錄（2026-12 參考價，撳計劃填入表格，金額可改）

enum HKSubscriptionCatalog {

    enum Category: String, CaseIterable, Identifiable {
        case video = "影視"
        case music = "音樂"
        case cloud = "雲端"
        case games = "遊戲"
        case ai = "AI"
        case utilities = "家居賬單"
        case transport = "交通月票"

        var id: String { rawValue }

        var englishLabel: String {
            switch self {
            case .video: return "Video"
            case .music: return "Music"
            case .cloud: return "Cloud"
            case .games: return "Games"
            case .ai: return "AI"
            case .utilities: return "Utilities"
            case .transport: return "Transport passes"
            }
        }

        /// 填入表格時嘅帳目分類。
        var ledgerCategoryName: String {
            switch self {
            case .utilities: return "家居水電"
            case .transport: return "交通"
            default: return "訂閱"
            }
        }
    }

    struct Plan: Identifiable, Equatable {
        var name: String
        /// 港幣月費；nil = 金額自己填（家居賬單）。
        var priceHKD: Double?
        /// 週期："monthly" / "bimonthly"（中電住宅電費每兩個月一張單）/ "yearly"。
        var cycleRaw: String = "monthly"
        var people: Int = 1
        /// 價錢後綴，例如「起」「約」。
        var priceSuffix: String = ""
        var id: String { name }
    }

    struct Entry: Identifiable, Equatable {
        var name: String
        var systemImage: String
        var category: Category
        var aliases: String = ""
        var plans: [Plan]
        var id: String { name }
    }

    static let priceNoteZh = "參考價（2026-12），撳計劃即填入，金額可以改；家居賬單金額自己填。"
    static let priceNoteEn = "Reference prices (Dec 2026). Tap a plan to prefill; amounts stay editable. Utility bills: enter your own amount."

    static let entries: [Entry] = [
        // 影視
        Entry(name: "YouTube Premium", systemImage: "play.rectangle.fill", category: .video, aliases: "youtube premium lite", plans: [
            Plan(name: "Lite", priceHKD: 48),
            Plan(name: "個人", priceHKD: 88),
            Plan(name: "學生", priceHKD: 58),
            Plan(name: "雙人", priceHKD: 128, people: 2),
            Plan(name: "家庭", priceHKD: 208, people: 6)
        ]),
        Entry(name: "Netflix", systemImage: "film.fill", category: .video, aliases: "netflix", plans: [
            Plan(name: "基本", priceHKD: 78),
            Plan(name: "標準", priceHKD: 98, people: 2),
            Plan(name: "高級", priceHKD: 118, people: 4)
        ]),
        Entry(name: "Disney+", systemImage: "sparkles.tv.fill", category: .video, aliases: "disney plus", plans: [
            Plan(name: "標準", priceHKD: 88, people: 2),
            Plan(name: "高級", priceHKD: 108, people: 4)
        ]),
        Entry(name: "Apple TV", systemImage: "appletv.fill", category: .video, aliases: "apple tv+", plans: [
            Plan(name: "個人／家庭共享", priceHKD: 68, people: 6)
        ]),
        // 音樂
        Entry(name: "Spotify Premium", systemImage: "music.note", category: .music, aliases: "spotify", plans: [
            Plan(name: "個人", priceHKD: 78)
        ]),
        Entry(name: "Apple Music", systemImage: "music.note.list", category: .music, aliases: "apple music", plans: [
            Plan(name: "個人", priceHKD: 78),
            Plan(name: "學生", priceHKD: 48),
            Plan(name: "家庭", priceHKD: 128, people: 6)
        ]),
        // 雲端
        Entry(name: "iCloud+", systemImage: "icloud.fill", category: .cloud, aliases: "icloud apple storage 雲端儲存", plans: [
            Plan(name: "50GB", priceHKD: 8, people: 6),
            Plan(name: "200GB", priceHKD: 23, people: 6),
            Plan(name: "2TB", priceHKD: 68, people: 6)
        ]),
        Entry(name: "Google One", systemImage: "externaldrive.fill", category: .cloud, aliases: "google one storage 雲端儲存", plans: [
            Plan(name: "100GB", priceHKD: 15, people: 6),
            Plan(name: "200GB", priceHKD: 23, people: 6),
            Plan(name: "2TB", priceHKD: 79, people: 6)
        ]),
        Entry(name: "Microsoft 365", systemImage: "doc.fill", category: .cloud, aliases: "microsoft office 365", plans: [
            Plan(name: "個人", priceHKD: 78),
            Plan(name: "家庭", priceHKD: 102, people: 6)
        ]),
        // 遊戲
        Entry(name: "Nintendo Switch Online", systemImage: "gamecontroller.fill", category: .games, aliases: "nintendo switch online", plans: [
            Plan(name: "個人（年費平均）", priceHKD: 13),
            Plan(name: "家庭（年費平均）", priceHKD: 25, people: 8)
        ]),
        Entry(name: "PS Plus", systemImage: "playstation.logo", category: .games, aliases: "playstation plus psn", plans: [
            Plan(name: "基本", priceHKD: 70),
            Plan(name: "升級", priceHKD: 105),
            Plan(name: "高級", priceHKD: 125)
        ]),
        Entry(name: "Xbox Game Pass", systemImage: "xbox.logo", category: .games, aliases: "xbox game pass", plans: [
            Plan(name: "Ultimate", priceHKD: 120)
        ]),
        // AI
        Entry(name: "ChatGPT Plus", systemImage: "brain.head.profile", category: .ai, aliases: "chatgpt openai plus 人工智能", plans: [
            Plan(name: "Plus", priceHKD: 156, priceSuffix: "約")
        ]),
        Entry(name: "Google AI Pro", systemImage: "sparkles", category: .ai, aliases: "google ai pro gemini 人工智能", plans: [
            Plan(name: "AI Pro", priceHKD: 156, people: 6, priceSuffix: "約")
        ]),
        // 家居賬單（金額自填，分類 家居水電）
        Entry(name: "中電", systemImage: "bolt.fill", category: .utilities, aliases: "clp 電力 電費", plans: [
            Plan(name: "每兩個月賬單", priceHKD: nil, cycleRaw: "bimonthly")
        ]),
        Entry(name: "港燈", systemImage: "lightbulb.fill", category: .utilities, aliases: "hk electric 電力 電費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "煤氣公司", systemImage: "flame.fill", category: .utilities, aliases: "towngas 煤氣 煤氣費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "水務署", systemImage: "drop.fill", category: .utilities, aliases: "wsd 水費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "HKT 網上行", systemImage: "wifi", category: .utilities, aliases: "netvigator 寬頻 pccw hkt 上網費 寬頻費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "CSL", systemImage: "antenna.radiowaves.left.and.right", category: .utilities, aliases: "csl 流動電話 電話費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "SmarTone", systemImage: "antenna.radiowaves.left.and.right", category: .utilities, aliases: "smartone 數碼通 流動電話 電話費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "3HK", systemImage: "antenna.radiowaves.left.and.right", category: .utilities, aliases: "3hk hutchison 和記 流動電話 電話費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        Entry(name: "HKBN", systemImage: "wifi", category: .utilities, aliases: "hkbn 香港寬頻 上網費 寬頻費", plans: [
            Plan(name: "每月賬單", priceHKD: nil)
        ]),
        // 交通月票（分類 交通）
        Entry(name: "港鐵全月通", systemImage: "tram.fill", category: .transport, aliases: "mtr monthly pass 全月通 地鐵", plans: [
            Plan(name: "全月通", priceHKD: 430, priceSuffix: "起")
        ]),
        Entry(name: "港鐵都會票", systemImage: "ticket.fill", category: .transport, aliases: "mtr city saver 都會票 地鐵", plans: [
            Plan(name: "40日40程", priceHKD: 460)
        ]),
        Entry(name: "九巴月票", systemImage: "bus.fill", category: .transport, aliases: "kmb 九巴 龍運 月票 巴士", plans: [
            Plan(name: "30日月票", priceHKD: 834)
        ]),
        Entry(name: "香港電車月票", systemImage: "tram.fill", category: .transport, aliases: "tramways 電車 叮叮 月票", plans: [
            Plan(name: "月票", priceHKD: 260)
        ]),
        Entry(name: "天星小輪月票", systemImage: "ferry.fill", category: .transport, aliases: "star ferry 天星小輪 月票", plans: [
            Plan(name: "月票", priceHKD: 190)
        ])
    ]

    static func filtered(searchText: String, category: Category?) -> [Entry] {
        entries.filter { entry in
            if let category = category, entry.category != category { return false }
            // Round25：同帳目搜尋同一套（多詞 AND／全形／重音），
            // 欄位補英文分類名、帳目分類、服務／計劃英文名——以前
            // 英文介面照畫面打 "Utilities"／"Standard" 都搵唔到，
            // 「標準 netflix」詞序調轉亦搵唔到。
            var fields = [
                entry.name, DisplayNames.english(entry.name), entry.aliases,
                entry.category.rawValue, entry.category.englishLabel,
                entry.category.ledgerCategoryName,
                DisplayNames.english(entry.category.ledgerCategoryName),
            ]
            for plan in entry.plans {
                fields.append(plan.name)
                fields.append(DisplayNames.english(plan.name))
            }
            return LedgerSearch.matches(query: searchText, fields: fields)
        }
    }
}

// MARK: - 新增／編輯表格草稿

struct SubscriptionRuleDraft: Identifiable, Equatable {
    /// 現有規則 id；新增時係新 UUID（儲存時先寫入規則）。
    var id: String
    var isNew: Bool
    var name: String
    var amountText: String
    var currencyCode: String
    /// "monthly" / "bimonthly" / "yearly"（編輯舊 daily / weekly 規則時保留原值，
    /// 表格俾揀月／雙月／年，用戶唔改週期就唔會被改走——見編輯頁週期 Picker）。
    var cycleRaw: String
    var nextDate: Date
    var accountName: String
    var categoryName: String
    var expiryEnabled: Bool
    var expiryDate: Date
    var enabled: Bool

    init(
        id: String = UUID().uuidString,
        isNew: Bool = true,
        name: String = "",
        amountText: String = "",
        currencyCode: String = "HKD",
        cycleRaw: String = "monthly",
        nextDate: Date = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date(),
        accountName: String = AccountBalanceCalculator
            .defaultAccountName(preferred: "信用卡"),
        categoryName: String = "訂閱",
        expiryEnabled: Bool = false,
        expiryDate: Date = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date(),
        enabled: Bool = true
    ) {
        self.id = id
        self.isNew = isNew
        self.name = name
        self.amountText = amountText
        // Round51：週期／貨幣變體入草稿先正規化，Picker tag
        // 對得上唔會空白（「每年」／全形貨幣以前對唔上）。
        self.currencyCode = CurrencyMinorUnits.normalizedCode(currencyCode)
            .isEmpty ? "HKD" : CurrencyMinorUnits.normalizedCode(currencyCode)
        let canonicalCycle = RecurringRule.canonicalFrequencyRaw(cycleRaw)
        self.cycleRaw = ["daily", "weekly", "monthly", "bimonthly", "yearly"]
            .contains(canonicalCycle) ? canonicalCycle : "monthly"
        self.nextDate = nextDate
        self.accountName = accountName
        self.categoryName = categoryName
        self.expiryEnabled = expiryEnabled
        self.expiryDate = expiryDate
        self.enabled = enabled
    }

    init(rule: RecurringRule) {
        // Overnight round2：小數位跟 CurrencyMinorUnits（經
        // SplitCalculator.amountText 整數砌字，唔經 Double——
        // 超大 minor 轉 Double 再 Int() 會溢出 crash，KWD 三位
        // 小數以前亦只出兩位）。整數金額剝走「.00」／「.000」
        // 維持既有欄格式（85000 THB 出「850」、85050 出「850.50」）。
        var text = SplitCalculator.amountText(
            amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
        if text.hasSuffix(".000") {
            text = String(text.dropLast(4))
        } else if text.hasSuffix(".00") {
            text = String(text.dropLast(3))
        }
        let expiry = SubscriptionRadarStore.expiryDate(forRuleID: rule.id)
        self.init(
            id: rule.id,
            isNew: false,
            name: rule.merchant,
            amountText: text,
            currencyCode: rule.currencyCode,
            cycleRaw: rule.normalizedFrequencyRaw,
            nextDate: SubscriptionDueDate.nextDueDate(for: rule),
            accountName: rule.accountName,
            categoryName: rule.categoryRaw,
            expiryEnabled: expiry != nil,
            expiryDate: expiry ?? (Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()),
            enabled: rule.enabled
        )
    }

    /// 目錄計劃填入：家居賬單／交通月票用服務名，其他加計劃名。
    init(catalogEntry: HKSubscriptionCatalog.Entry, plan: HKSubscriptionCatalog.Plan) {
        let useServiceNameOnly = catalogEntry.category == .utilities || catalogEntry.category == .transport
        let amountText: String
        if let price = plan.priceHKD {
            amountText = price == price.rounded() ? String(Int(price)) : String(format: "%.2f", price)
        } else {
            amountText = ""
        }
        let preferredAccount: String
        switch catalogEntry.category {
        case .utilities: preferredAccount = "銀行"
        case .transport: preferredAccount = "八達通"
        default: preferredAccount = "信用卡"
        }
        // Round126：目錄預設戶口隱藏咗就揀未隱藏 preset。
        let account = AccountBalanceCalculator
            .defaultAccountName(preferred: preferredAccount)
        self.init(
            name: useServiceNameOnly ? catalogEntry.name : catalogEntry.name + " " + plan.name,
            amountText: amountText,
            currencyCode: "HKD",
            cycleRaw: plan.cycleRaw,
            accountName: account,
            categoryName: catalogEntry.category.ledgerCategoryName
        )
    }

    var amountMinor: Int? {
        // 統一經 parseAmountMinor：擋 "inf"／超長數字貼上，KRW 零小數位、THB 兩位。
        SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode)
    }

    var isValid: Bool {
        // Round51：淨零寬名稱以前撳得到儲存，建一條睇唔到
        // 名嘅規則。
        !LedgerSearch.strippingInvisibleFormatCharacters(name)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            // Round102：金額 0 以前 parse 到、isValid
            // 照過，存咗一條永遠唔產生嘅規則，用戶以為
            // 設定好咗。定期金額要正數先俾儲存。
            && (amountMinor ?? 0) > 0
    }

    /// 草稿 → RecurringRule。existing 傳入時保留 lastGeneratedMonth 等未編輯欄位。
    func makeRule(
        existing: RecurringRule? = nil, calendar: Calendar = .current,
        referenceDate: Date? = nil
    ) -> RecurringRule? {
        guard let amountMinor = amountMinor, amountMinor > 0
        else { return nil }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if LedgerSearch.strippingInvisibleFormatCharacters(trimmedName)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        var rule = existing ?? RecurringRule(merchant: trimmedName, amountMinor: amountMinor)
        rule.id = id
        rule.merchant = trimmedName
        rule.amountMinor = amountMinor
        rule.currencyCode = CurrencyMinorUnits.normalizedCode(currencyCode)
            .isEmpty ? "HKD" : CurrencyMinorUnits.normalizedCode(currencyCode)
        // ContinuousRound7：編輯現有規則唔好改方向——收入定期
        // 規則（薪金）喺訂閱頁撳開儲存，以前會俾寫死做 expense。
        // 新規則先預設支出。
        if existing == nil {
            rule.directionRaw = "expense"
            rule.ledgerName = FeatureStore.currentLedger // v4.1.200
        }
        // Round51：分類／戶口淨零寬／padded 以前原樣入規則。
        let cleanCategory = LedgerSearch.normalizedCustomCategoryName(
            categoryName)
        rule.categoryRaw = cleanCategory.isEmpty ? "訂閱" : cleanCategory
        let cleanAccount = LedgerSearch.strippingInvisibleFormatCharacters(
            accountName).trimmingCharacters(in: .whitespacesAndNewlines)
        rule.accountName = cleanAccount.isEmpty
            ? AccountBalanceCalculator.defaultAccountName(
                preferred: "信用卡")
            : cleanAccount
        rule.dayOfMonth = min(max(calendar.component(.day, from: nextDate), 1), 28)
        // ContinuousRound7：下次日期冇改過就保留原 anchor
        // （草稿日期可能係夾咗嘅 2 月 28，原定係 31 號）；
        // 用戶改咗日期就跟新日期做 anchor。
        if let existing = existing,
           calendar.startOfDay(for: nextDate)
               == SubscriptionDueDate.nextDueDate(for: existing, calendar: calendar) {
            rule.anchorDay = SubscriptionDueDate.anchorDay(for: existing, calendar: calendar)
        } else {
            rule.anchorDay = min(max(calendar.component(.day, from: nextDate), 1), 31)
        }
        rule.enabled = enabled
        rule.frequencyRaw = RecurringRule.canonicalFrequencyRaw(cycleRaw)
        rule.nextDate = calendar.startOfDay(for: nextDate)
        // v4.1.204 area C（5133／4935）：長週期轉短週期（年→月
        // 為主）而下次扣款日冇改過（等於草稿開出嚟嘅舊週期到期
        // 日）嗰陣，照存會死寂到舊到期日先再扣。跟 anchor 重計
        // 新週期下一期；用戶改過日期就尊重佢嘅輸入。
        if let existing = existing,
           calendar.startOfDay(for: nextDate)
               == SubscriptionDueDate.nextDueDate(
                   for: existing, calendar: calendar),
           let switched = SubscriptionDueDate.cycleSwitchNextDate(
               existing: existing, newFrequencyRaw: cycleRaw,
               from: referenceDate ?? Date(), calendar: calendar) {
            rule.nextDate = switched
            rule.anchorDay = SubscriptionDueDate.anchorDay(
                for: existing, calendar: calendar)
            rule.dayOfMonth = min(max(
                calendar.component(.day, from: switched), 1), 28)
        }
        // Round62：「下次扣款日」揀咗過去日子（例如尋日啱啱
        // 扣完）以前原樣儲存，產生器即刻倒返中間期數入待
        // 確認。生產路徑傳 referenceDate：啟用中規則跟 anchor
        // 滾去今日或未來第一期；停用規則唔郁（重新啟用嗰陣
        // resumedRule 會滾）。今日到期照保留今日。
        if let referenceDate = referenceDate, rule.enabled {
            rule.nextDate = SubscriptionDueDate.nextDueDate(
                for: rule, from: referenceDate, calendar: calendar)
        }
        return rule
    }
}

// MARK: - 新增／編輯 sheet（到期日等次要欄位摺疊喺「更多設定」）

struct SubscriptionRuleEditorView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.dismiss) private var dismiss

    @State private var draft: SubscriptionRuleDraft
    @State private var showingMore = false
    @State private var showingDeleteConfirm = false

    var accountOptions: [String]
    var categoryOptions: [String]
    var onSave: (SubscriptionRuleDraft) -> Void
    var onDelete: ((SubscriptionRuleDraft) -> Void)?

    init(
        draft: SubscriptionRuleDraft,
        accountOptions: [String],
        categoryOptions: [String],
        onSave: @escaping (SubscriptionRuleDraft) -> Void,
        onDelete: ((SubscriptionRuleDraft) -> Void)? = nil
    ) {
        _draft = State(initialValue: draft)
        self.accountOptions = accountOptions
        self.categoryOptions = categoryOptions
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    /// 貨幣選項同其他入帳頁一致（含 KRW／THB）；舊規則貨幣唔喺清單都要顯示到。
    private var currencyOptions: [String] {
        let options = ["HKD", "CNY", "JPY", "KRW", "THB", "TWD", "USD", "EUR", "GBP"]
        return options.contains(draft.currencyCode) ? options : options + [draft.currencyCode]
    }

    private var accounts: [String] {
        accountOptions.contains(draft.accountName) ? accountOptions : accountOptions + [draft.accountName]
    }

    private var categories: [String] {
        categoryOptions.contains(draft.categoryName) ? categoryOptions : categoryOptions + [draft.categoryName]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("基本", "Basics")) {
                    TextField(t("名稱，例如 Netflix 標準", "Name, e.g. Netflix Standard"), text: $draft.name)
                    HStack(spacing: 8) {
                        TextField(t("金額", "Amount"), text: $draft.amountText)
                            .keyboardType(.decimalPad)
                        Picker(t("貨幣", "Currency"), selection: $draft.currencyCode) {
                            ForEach(currencyOptions, id: \.self) { code in
                                Text(code).tag(code)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                    if draft.amountText.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(t("家居賬單金額自己填返。", "Enter your own amount for utility bills."))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Picker(t("週期", "Cycle"), selection: $draft.cycleRaw) {
                        Text(t("每月", "Monthly")).tag("monthly")
                        Text(t("每兩個月", "Bimonthly")).tag("bimonthly")
                        Text(t("每年", "Yearly")).tag("yearly")
                        if draft.cycleRaw == "daily" {
                            Text(t("每日（舊規則）", "Daily (existing)")).tag("daily")
                        }
                        if draft.cycleRaw == "weekly" {
                            Text(t("每週（舊規則）", "Weekly (existing)")).tag("weekly")
                        }
                    }
                    .pickerStyle(.segmented)
                    DatePicker(t("下次扣款日", "Next charge date"), selection: $draft.nextDate, displayedComponents: .date)
                    if draft.cycleRaw == "yearly" || draft.cycleRaw == "bimonthly", let amountMinor = draft.amountMinor {
                        Text(t("每月等值約 ", "Monthly equivalent ≈ ")
                            + FeatureStore.maskedBalanceText(
                                Int((Double(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: draft.currencyCode)) / (draft.cycleRaw == "yearly" ? 12.0 : 2.0)).rounded())
                            ))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .listRowBackground(Theme.card)

                Section(t("戶口與分類", "Account & category")) {
                    Picker(t("戶口", "Account"), selection: $draft.accountName) {
                        ForEach(accounts, id: \.self) { name in
                            Text(DisplayNames.localized(name)).tag(name)
                        }
                    }
                    Picker(t("分類", "Category"), selection: $draft.categoryName) {
                        ForEach(categories, id: \.self) { name in
                            Text(DisplayNames.localized(name)).tag(name)
                        }
                    }
                }
                .listRowBackground(Theme.card)

                Section {
                    DisclosureGroup(t("更多設定", "More options"), isExpanded: $showingMore) {
                        Toggle(t("設到期日（試用／合約完）", "Set expiry date (trial / contract end)"), isOn: $draft.expiryEnabled)
                        if draft.expiryEnabled {
                            DatePicker(t("到期日", "Expiry date"), selection: $draft.expiryDate, displayedComponents: .date)
                        }
                        Toggle(t("啟用（自動產生待確認）", "Enabled (auto-create pending)"), isOn: $draft.enabled)
                    }
                }
                .listRowBackground(Theme.card)

                if !draft.isNew, onDelete != nil {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label(t("刪除呢個訂閱", "Delete this subscription"), systemImage: "trash")
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(draft.isNew ? t("新增訂閱", "Add subscription") : t("編輯訂閱", "Edit subscription"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("儲存", "Save")) {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
            .confirmationDialog(
                t("刪除「\(draft.name)」？", "Delete \"\(draft.name)\"?"),
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button(t("刪除", "Delete"), role: .destructive) {
                    onDelete?(draft)
                    dismiss()
                }
                Button(t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(t("規則會刪除，已經入帳嘅交易唔受影響。", "The rule will be removed. Recorded transactions are not affected."))
            }
        }
        .meowneysAppearance() // Round7：跟外觀設定，唔硬寫深色
    }
}

// MARK: - 訂閱目錄（搜尋 + 分類篩選；撳計劃填入新增表格）

struct SubscriptionCatalogView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var searchText = ""
    @State private var selectedCategory: HKSubscriptionCatalog.Category? = nil

    var onPick: (HKSubscriptionCatalog.Entry, HKSubscriptionCatalog.Plan) -> Void

    init(onPick: @escaping (HKSubscriptionCatalog.Entry, HKSubscriptionCatalog.Plan) -> Void) {
        self.onPick = onPick
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var filteredEntries: [HKSubscriptionCatalog.Entry] {
        HKSubscriptionCatalog.filtered(searchText: searchText, category: selectedCategory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t(HKSubscriptionCatalog.priceNoteZh, HKSubscriptionCatalog.priceNoteEn))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .foregroundStyle(Theme.secondaryText)
                TextField(t("搜尋服務…", "Search services…"), text: $searchText)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .foregroundStyle(Theme.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("清除搜尋", "Clear search"))
                }
            }
            .padding(.horizontal, 10)
            .background(Theme.cardLight)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    categoryChip(title: t("全部", "All"), identifier: "catalogCategoryChip-all",
                                 isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(HKSubscriptionCatalog.Category.allCases) { category in
                        categoryChip(
                            title: t(category.rawValue, category.englishLabel),
                            identifier: "catalogCategoryChip-\(category.rawValue)",
                            isSelected: selectedCategory == category
                        ) {
                            selectedCategory = category
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            if filteredEntries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("搵唔到，試吓其他關鍵字。", "No matches. Try another keyword."))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    // Round25：分類篩選＋搜尋一齊收窄嗰陣，俾個掣
                    // 一次過清晒，唔使用戶自己逐樣還原。
                    Button(t("清除搜尋同分類", "Clear search and category")) {
                        searchText = ""
                        selectedCategory = nil
                    }
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], alignment: .leading, spacing: 10) {
                    ForEach(filteredEntries) { entry in
                        entryCard(entry)
                    }
                }
            }
        }
    }

    private func categoryChip(title: String, identifier: String, isSelected: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .fontWeight(isSelected ? .bold : .regular)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(isSelected ? Theme.accent.opacity(0.22) : Theme.cardLight)
                .foregroundStyle(isSelected ? Theme.accentLight : Theme.text)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(isSelected ? Theme.accent : Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        // Round16：揀咗邊個分類淨係靠顏色，VoiceOver 要有 selected trait。
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        // GH353：chip label 同目錄卡分類文字同名（音樂），
        // UI test 靠 label firstMatch 可能揀錯／等 isSelected
        // 等到超時（run353 stats-accounts 1312）；identifier
        // 鎖定 chip 本身，label 照舊驗文字。
        .accessibilityIdentifier(identifier)
    }

    private func entryCard(_ entry: HKSubscriptionCatalog.Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: entry.systemImage)
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.accent.opacity(0.14))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(DisplayNames.localized(entry.name))
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(t(entry.category.rawValue, entry.category.englishLabel))
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            ForEach(entry.plans) { plan in
                Button {
                    onPick(entry, plan)
                } label: {
                    HStack(spacing: 8) {
                        Text(DisplayNames.localized(plan.name))
                            .font(.caption)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Text(planPriceText(plan))
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Theme.cardLight)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
    }

    private func planPriceText(_ plan: HKSubscriptionCatalog.Plan) -> String {
        guard let price = plan.priceHKD else {
            return t("自填金額／月", "Your amount/mo")
        }
        let priceText = price == price.rounded() ? String(Int(price)) : String(format: "%.2f", price)
        var text = plan.priceSuffix == "約"
            ? t("約HK$", "≈HK$") + priceText + t("／月", "/mo")
            : "HK$" + priceText + plan.priceSuffix + t("／月", "/mo")
        if plan.people > 1 {
            text += t("・每人約 $", " · ≈$") + String(format: "%.1f", price / Double(plan.people))
        }
        return text
    }
}

// MARK: - 細行提醒 banner（3 日內到期，一行；✕ 隱藏嗰一次；有總開關）

/// Round9：訂閱提醒係 app 內 banner（唔係本機通知，設計如此，
/// 見提醒開關說明文字），邏輯抽出嚟做純函數可測：
/// - key 分 expiry／due 同貨幣：以前同日同額嘅到期同扣款撞 key，
///   撳 ✕ 隱藏到期會連扣款提醒都隱藏埋；舊 key 仍然認，唔會更新後重現。
/// - 到期日過咗 3 日內仍然提示（試用完咗先開 app 都知），
///   以前 expiryDays < 0 直接唔顯示，過期提示永遠睇唔到。
/// - daily 規則唔提示：每日扣款永遠喺 3 日窗口入面，
///   banner 會日日出現、✕ 隱藏完第二日又嚟，變永久 nag。
/// - 停用／收入規則唔提示（刪除規則即刻冇，唔使取消排程）。
enum SubscriptionReminderLogic {
    struct Item: Identifiable, Equatable {
        var rule: RecurringRule
        var date: Date
        var days: Int
        var isExpiry: Bool
        var key: String
        var id: String { key }
    }

    static func reminderKey(rule: RecurringRule, date: Date, isExpiry: Bool, calendar: Calendar = .current) -> String {
        // Overnight round17：padded 貨幣（" hkd "，還原／匯入）
        // 以前同 "HKD" 係唔同 key，隱藏咗嘅提醒會重現。
        // Round62：全形「ＨＫＤ」／零寬夾雜 trim+upper 認唔到，
        // 同 ignoreKey（round51）一樣經 normalizedCode。
        rule.id + "|" + (isExpiry ? "expiry" : "due") + "|" + dayKey(date, calendar: calendar)
            + "|" + String(rule.amountMinor) + "|"
            + CurrencyMinorUnits.normalizedCode(rule.currencyCode)
    }

    /// Round62 之前嘅 key（貨幣 trim+upper 原樣）：全形貨幣
    /// 嗰陣隱藏咗嘅提醒要照認，唔好更新後重現。
    static func variantReminderKey(rule: RecurringRule, date: Date, isExpiry: Bool, calendar: Calendar = .current) -> String {
        rule.id + "|" + (isExpiry ? "expiry" : "due") + "|" + dayKey(date, calendar: calendar)
            + "|" + String(rule.amountMinor) + "|"
            + rule.currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// Round9 之前嘅 key 格式，淨係用嚟認返用戶已經隱藏咗嘅提醒。
    static func legacyReminderKey(rule: RecurringRule, date: Date, calendar: Calendar = .current) -> String {
        rule.id + "|" + dayKey(date, calendar: calendar) + "|" + String(rule.amountMinor)
    }

    /// Round6：隱藏 key 入面有提醒日期，過咗 40 日已經冇去重用途
    /// （嗰期提醒唔會再出現），清走免 UserDefaults 無限增長。
    /// 解析唔到日期嘅保留（寧願唔重現已隱藏提醒）。
    static func prunedHiddenKeys(_ keys: Set<String>,
                                 reference: Date = Date(),
                                 calendar: Calendar = .current) -> Set<String> {
        let cutoff = calendar.date(byAdding: .day, value: -40,
                                   to: calendar.startOfDay(for: reference)) ?? reference
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return keys.filter { key in
            // Round51：DateFormatter 寬鬆解析「2026-02-31」
            // 會滾去 3 月 3 日，修剪判斷用錯日子；回讀字串
            // 對唔上就當解析唔到（保留 key，寧願唔重現）。
            let date = key.split(separator: "|")
                .compactMap { segment -> Date? in
                    let text = String(segment)
                    guard let parsed = formatter.date(from: text),
                          formatter.string(from: parsed) == text
                    else { return nil }
                    return parsed
                }
                .first
            guard let date = date else { return true }
            return date >= cutoff
        }
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func items(rules: [RecurringRule],
                      hiddenKeys: Set<String>,
                      expiryDate: (String) -> Date?,
                      reference: Date = Date(),
                      calendar: Calendar = .current,
                      hiddenAccounts: [String] = FeatureStore.hiddenAccounts) -> [Item] {
        var result: [Item] = []
        for rule in rules where rule.enabled && rule.isExpenseRule
            // Round134：隱藏戶口嘅訂閱唔出帳目頁提醒 banner
            // （同 round126 隱藏卡唔出還款 banner／通知一致）；
            // 產生同總額照舊（統計一早包隱藏戶口交易）。
            // 空戶口名產生器跌信用卡，呢度同一把尺。
            && !AccountBalanceCalculator.isHiddenAccount(
                LedgerSearch.strippingInvisibleFormatCharacters(rule.accountName)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "信用卡" : rule.accountName,
                hiddenAccounts: hiddenAccounts)
            // Round51：零／負金額同淨零寬商戶規則產生器跳過、
            // 總額唔計，提醒以前照出空白／零元 banner。
            && rule.amountMinor > 0
            && !LedgerSearch.strippingInvisibleFormatCharacters(rule.merchant)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            // Overnight round17：padded " Daily " 以前認唔到，
            // 每日規則照日日 nag（direction 早已 trim，頻率漏咗）。
            // Round51：「每日」／全形寫法同樣唔 nag。
            && rule.normalizedFrequencyRaw != "daily" {
            let dueDate = SubscriptionDueDate.nextDueDate(for: rule, from: reference, calendar: calendar)
            let dueDays = SubscriptionDueDate.daysUntil(dueDate, from: reference, calendar: calendar)
            let expiry = expiryDate(rule.id)
            let expiryDays = expiry.map { SubscriptionDueDate.daysUntil($0, from: reference, calendar: calendar) }
            // 候選先篩走已隱藏，先揀優先嗰項：隱藏咗扣款提醒嗰陣，
            // 同期到期提醒要浮返出嚟，唔可以俾優先分支連帶遮埋。
            func visible(_ item: Item) -> Bool {
                !hiddenKeys.contains(item.key)
                    && !hiddenKeys.contains(legacyReminderKey(rule: rule, date: item.date, calendar: calendar))
                    && !hiddenKeys.contains(variantReminderKey(
                        rule: rule, date: item.date,
                        isExpiry: item.isExpiry, calendar: calendar))
            }
            var expiryItem: Item? = nil
            if let expiry = expiry, let expiryDays = expiryDays,
               expiryDays >= -3 && expiryDays <= 3 {
                let candidate = Item(rule: rule, date: expiry, days: expiryDays, isExpiry: true,
                                     key: reminderKey(rule: rule, date: expiry, isExpiry: true, calendar: calendar))
                if visible(candidate) { expiryItem = candidate }
            }
            var dueItem: Item? = nil
            if dueDays >= 0 && dueDays <= 3 {
                let candidate = Item(rule: rule, date: dueDate, days: dueDays, isExpiry: false,
                                     key: reminderKey(rule: rule, date: dueDate, isExpiry: false, calendar: calendar))
                if visible(candidate) { dueItem = candidate }
            }
            // 到期（試用／合約完）：已過期優先提示；未過期但扣款都喺
            // 窗口入面就提示扣款（同以前一致）。
            if let expiryItem = expiryItem, expiryItem.days < 0 || dueItem == nil {
                result.append(expiryItem)
            } else if let dueItem = dueItem {
                result.append(dueItem)
            }
        }
        // Round62：重複 rule id（損壞還原）以前出兩行同 key
        // 提醒，ForEach id 撞、✕ 隱藏一齊消失又一齊重現。
        var seenKeys: Set<String> = []
        let deduped = result.filter { seenKeys.insert($0.key).inserted }
        return deduped.sorted {
            if $0.days != $1.days { return $0.days < $1.days }
            if $0.isExpiry != $1.isExpiry { return $0.isExpiry }
            if $0.rule.merchant != $1.rule.merchant {
                return $0.rule.merchant < $1.rule.merchant
            }
            return $0.key < $1.key
        }
    }
}

struct SubscriptionReminderBannerView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage(SubscriptionRadarStore.reminderEnabledKey) private var reminderEnabled = true
    @State private var loadedRules: [RecurringRule] = []
    @State private var hiddenKeys: Set<String> = []

    /// 傳入 rules 就用傳入嘅；唔傳就自己讀 FeatureStore.recurringRules。
    var rules: [RecurringRule]?

    init(rules: [RecurringRule]? = nil) {
        self.rules = rules
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var dueItems: [SubscriptionReminderLogic.Item] {
        SubscriptionReminderLogic.items(
            rules: rules ?? loadedRules,
            hiddenKeys: hiddenKeys,
            expiryDate: { SubscriptionRadarStore.expiryDate(forRuleID: $0) })
    }

    var body: some View {
        Group {
            if reminderEnabled, let item = dueItems.first {
                HStack(spacing: 6) {
                    Image(systemName: "bell.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.expense)
                        .accessibilityHidden(true)
                    Text(bannerText(item))
                        .font(.caption)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        SubscriptionRadarStore.hideReminder(key: item.key)
                        hiddenKeys = SubscriptionRadarStore.hiddenReminderKeys
                    } label: {
                        Image(systemName: "xmark")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("隱藏 \(item.rule.merchant) 提醒", "Hide the \(item.rule.merchant) reminder"))
                }
                .padding(.leading, 10)
                .padding(.vertical, 2)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    HStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.expense)
                            .frame(width: 3)
                        Spacer()
                    }
                )
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
            }
        }
        .onAppear {
            loadedRules = FeatureStore.recurringRules
            let pruned = SubscriptionReminderLogic.prunedHiddenKeys(
                SubscriptionRadarStore.hiddenReminderKeys)
            if pruned != SubscriptionRadarStore.hiddenReminderKeys {
                SubscriptionRadarStore.hiddenReminderKeys = pruned
            }
            hiddenKeys = pruned
        }
    }

    private func bannerText(_ item: SubscriptionReminderLogic.Item) -> String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish(code: appLanguage) {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMM d"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "M月d日"
        }
        // Round9：已過期到期日寫明「已到期／x 日前」，唔再當今日。
        let when = item.days < 0
            ? t("\(-item.days) 日前", "\(-item.days)d ago")
            : (item.days == 0 ? t("今日", "today") : t("\(item.days) 日後", "in \(item.days)d"))
        let action = item.isExpiry
            ? (item.days < 0 ? t("已到期", "ended") : t("即將到期", "ending soon"))
            : t("即將扣款", "charging soon")
        let amount = FeatureStore.maskedBalanceText(
            FeatureStore.convertedMinor(amountMinor: item.rule.amountMinor, currencyCode: item.rule.currencyCode)
        )
        var text = item.rule.merchant + " " + action + " " + formatter.string(from: item.date)
            + "（" + when + "）・" + amount
        let others = dueItems.count - 1
        if others > 0 {
            text += t("・另有 \(others) 個", " · +\(others) more")
        }
        return text
    }
}

// MARK: - 訂閱雷達全頁（雷達候選／我的訂閱／目錄摺疊／提醒開關）

struct SubscriptionRadarView: View {
    var transactions: [LedgerTransaction]

    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage(SubscriptionRadarStore.reminderEnabledKey) private var reminderEnabled = true
    @State private var rules: [RecurringRule] = []
    @State private var ignoredKeys: Set<String> = []
    @State private var draft: SubscriptionRuleDraft? = nil
    @State private var showingCatalog = false
    @State private var message = ""
    // Round137：雷達偵測 memoize（同 Stats SnapshotCache
    // 同一模式）。body 因摺疊／開關／message 重求值嗰陣
    // 唔再成個 detect 重跑；交易／規則／忽略／日子變咗
    // key 自然失效。
    @State private var detectionCache =
        SubscriptionRadar.DetectionCache()

    init(transactions: [LedgerTransaction] = []) {
        self.transactions = transactions
    }

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var candidates: [SubscriptionRadar.Candidate] {
        SubscriptionRadar.detectCached(
            cache: detectionCache,
            transactions: transactions,
            existingRules: rules,
            ignoredKeys: ignoredKeys,
            referenceDate: Date()
        )
    }

    private var accountOptions: [String] {
        // Round126：訂閱 picker 唔出隱藏戶口（同定期／
        // 交易編輯器同一把尺）；編輯緊嗰條規則現值就算
        // 隱藏，editor 嗰邊會補返現值唔變空白。
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts
                + transactions.map { $0.accountName }
                + rules.map { $0.accountName },
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    private var categoryOptions: [String] {
        var options = ExpenseCategory.allCases.map { $0.rawValue }
        for custom in FeatureStore.customCategories where !options.contains(custom.name) {
            options.append(custom.name)
        }
        return options
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                summaryCard
                SubscriptionReminderBannerView(rules: rules)
                radarSection
                mySubscriptionsSection
                catalogSection
                reminderToggleRow
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .onAppear { reload() }
        .sheet(item: $draft) { currentDraft in
            SubscriptionRuleEditorView(
                draft: currentDraft,
                accountOptions: accountOptions,
                categoryOptions: categoryOptions,
                onSave: { savedDraft in saveDraft(savedDraft) },
                onDelete: currentDraft.isNew ? nil : { deletedDraft in deleteDraft(deletedDraft) }
            )
        }
    }

    private func reload() {
        rules = FeatureStore.recurringRules
        ignoredKeys = SubscriptionRadarStore.ignoredKeys
    }

    // MARK: 總覽

    private var summaryCard: some View {
        let monthlyTotal = SubscriptionDueDate.monthlyTotalMinor(rules: rules)
        // Round51：零／負金額規則唔入總額，啟用數以前照計，
        // 「3 個啟用中」同每月共對唔上。
        let enabledCount = rules.filter {
            $0.enabled && $0.isExpenseRule && $0.amountMinor > 0
        }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(t("訂閱每月共", "Subscriptions per month"))
                .font(.caption)
                .foregroundStyle(Theme.heroCaption)
            Text(FeatureStore.maskedBalanceText(monthlyTotal))
                .font(.title)
                .fontWeight(.bold)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(t("\(enabledCount) 個啟用中・年費除 12、雙月賬單除 2 計入每月等值",
                   "\(enabledCount) active · yearly ÷12, bimonthly bills ÷2 in monthly equivalent"))
                .font(.caption)
                .foregroundStyle(Theme.heroCaption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: 雷達候選

    private var radarSection: some View {
        let detected = candidates
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: t("訂閱雷達（自動偵測）", "Subscription radar (auto-detected)"),
                systemImage: "dot.radiowaves.left.and.right"
            )
            if detected.isEmpty {
                Text(t("未偵測到定期扣款（計分制：相隔約一個月／兩個月／一年、日子同金額接近先提示）。",
                       "No recurring charges detected (scoring: ~monthly / bimonthly / yearly gap, similar day and amount)."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(detected) { candidate in
                    candidateCard(candidate)
                }
            }
        }
    }

    private func candidateCard(_ candidate: SubscriptionRadar.Candidate) -> some View {
        let isCertain = candidate.confidence == .certain
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.merchant)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text((isCertain ? t("肯定係訂閱", "Likely subscription") : t("疑似訂閱", "Possible subscription"))
                        + "・" + t("\(candidate.score) 分", "\(candidate.score) pts")
                        + "・" + t("\(candidate.count) 筆", "\(candidate.count) charges"))
                        .font(.caption)
                        .foregroundStyle(isCertain ? Theme.accent : Theme.heroCaption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Text(FeatureStore.maskedBalanceText(
                    FeatureStore.convertedMinor(amountMinor: candidate.amountMinor, currencyCode: candidate.currencyCode)
                ))
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.expense)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }

            Text(t("下次預計 ", "Next expected ") + dateText(candidate.nextExpectedDate)
                + "・" + cycleLabel(candidate.frequencyRaw)
                + t("・約每 \(candidate.averageGapDays) 日", " · every ~\(candidate.averageGapDays) days")
                + (candidate.priceUp ? t("・已加價", " · price up") : ""))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if !candidate.reasons.isEmpty {
                Text(candidate.reasons.map { reasonText($0) }.joined(separator: "、"))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DisclosureGroup(t("證據（\(candidate.evidence.count) 筆）", "Evidence (\(candidate.evidence.count))")) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(candidate.evidence) { item in
                        HStack(spacing: 8) {
                            Text(dateText(item.date))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Text(DisplayNames.localized(item.categoryName))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(FeatureStore.maskedBalanceText(
                                FeatureStore.convertedMinor(amountMinor: item.amountMinor, currencyCode: item.currencyCode)
                            ))
                            .font(.caption)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)
            .foregroundStyle(Theme.accent)

            HStack(spacing: 10) {
                Button {
                    confirmCandidate(candidate)
                } label: {
                    Label(isCertain ? t("加入訂閱", "Add as subscription") : t("係訂閱，加入", "Yes, add"),
                          systemImage: "plus.circle.fill")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Theme.accent.opacity(0.18))
                        .foregroundStyle(Theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                Button {
                    SubscriptionRadarStore.ignore(candidate)
                    ignoredKeys = SubscriptionRadarStore.ignoredKeys
                    message = t("已忽略，唔再提示：\(candidate.merchant)",
                                "Ignored, will not suggest again: \(candidate.merchant)")
                } label: {
                    Text(t("忽略", "Ignore"))
                        .font(.caption)
                        .frame(minWidth: 72, minHeight: 44)
                        .background(Theme.cardLight)
                        .foregroundStyle(Theme.secondaryText)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
    }

    private func confirmCandidate(_ candidate: SubscriptionRadar.Candidate) {
        // 加價／恢復扣款：更新返現有規則，唔好加多一條重複產生。
        let result = SubscriptionRadar.applying(candidate: candidate, to: FeatureStore.recurringRules, referenceDate: Date())
        FeatureStore.recurringRules = result.rules
        rules = result.rules
        if result.updatedExisting {
            message = t("已更新訂閱：\(candidate.merchant)（\(cycleLabel(candidate.frequencyRaw))）",
                        "Updated subscription: \(candidate.merchant) (\(cycleLabel(candidate.frequencyRaw)))")
        } else {
            message = t("已加入訂閱：\(candidate.merchant)（\(cycleLabel(candidate.frequencyRaw))）",
                        "Added subscription: \(candidate.merchant) (\(cycleLabel(candidate.frequencyRaw)))")
        }
    }

    private func cycleLabel(_ frequencyRaw: String) -> String {
        switch RecurringRule.canonicalFrequencyRaw(frequencyRaw) {
        case "bimonthly": return t("每兩個月", "Every 2 months")
        case "yearly": return t("每年", "Yearly")
        case "weekly": return t("每週", "Weekly")
        case "daily": return t("每日", "Daily")
        default: return t("每月", "Monthly")
        }
    }

    private func reasonText(_ reason: SubscriptionRadar.Reason) -> String {
        switch reason {
        case .monthlyGap: return t("相隔約一個月", "~monthly gap")
        case .bimonthlyGap: return t("相隔約兩個月", "~bimonthly gap")
        case .yearlyGap: return t("相隔約一年", "~yearly gap")
        case .similarDay: return t("每月差唔多日子", "similar day monthly")
        case .closeDay: return t("日子接近", "close day")
        case .sameAmount: return t("金額一樣", "same amount")
        case .similarAmount: return t("金額接近", "similar amount")
        case .subscriptionCategory: return t("訂閱／電訊分類", "subscription/telecom category")
        case .billCategory: return t("家居賬單分類", "utility bill category")
        case .trialConverted: return t("試用轉付費", "trial converted to paid")
        case .knownMerchant: return t("已知訂閱商戶", "known subscription merchant")
        case .dailyCategory: return t("日常分類扣分", "daily category penalty")
        case .threePlusRegular: return t("3 筆或以上規律", "3+ regular charges")
        }
    }

    // MARK: 我的訂閱（撳行編輯，刪除喺編輯頁確認）

    private var mySubscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                sectionHeader(title: t("我的訂閱", "My subscriptions"), systemImage: "repeat.circle.fill")
                Spacer(minLength: 4)
                Button {
                    draft = SubscriptionRuleDraft()
                } label: {
                    Label(t("新增", "Add"), systemImage: "plus")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Theme.accent.opacity(0.18))
                        .foregroundStyle(Theme.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            if rules.isEmpty {
                Text(t("未有訂閱規則。撳「新增」，或者喺下面目錄揀計劃填入。",
                       "No subscription rules yet. Tap Add, or pick a plan from the catalog below."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(rules) { rule in
                    ruleRow(rule)
                }
            }
        }
    }

    private func ruleRow(_ rule: RecurringRule) -> some View {
        let dueDate = SubscriptionDueDate.nextDueDate(for: rule)
        let expiry = SubscriptionRadarStore.expiryDate(forRuleID: rule.id)
        return Button {
            draft = SubscriptionRuleDraft(rule: rule)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "repeat.circle.fill")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .foregroundStyle(rule.enabled ? Theme.accent : Theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(Theme.accent.opacity(0.14))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.merchant)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(rule.enabled ? Theme.text : Theme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(cycleText(rule) + "・" + t("下次 ", "Next ") + dateText(dueDate)
                        + "・" + DisplayNames.localized(rule.categoryRaw)
                        + "・" + DisplayNames.localized(rule.accountName)
                        + (rule.enabled ? "" : t("・已停用", " · disabled"))
                        + (expiry.map { t("・到期 ", " · ends ") + dateText($0) } ?? ""))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(FeatureStore.maskedBalanceText(
                        FeatureStore.convertedMinor(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)
                    ))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    if rule.normalizedFrequencyRaw == "yearly" || rule.normalizedFrequencyRaw == "bimonthly" {
                        Text(t("每月約 ", "≈") + FeatureStore.maskedBalanceText(SubscriptionDueDate.monthlyEquivalentMinor(for: rule)) + t("／月", "/mo"))
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.top, 4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func cycleText(_ rule: RecurringRule) -> String {
        switch rule.normalizedFrequencyRaw {
        case "bimonthly": return t("每兩個月", "Every 2 months")
        case "yearly": return t("每年", "Yearly")
        case "weekly": return t("每週", "Weekly")
        case "daily": return t("每日", "Daily")
        default: return t("每月", "Monthly")
        }
    }

    // MARK: 目錄（摺疊）

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $showingCatalog) {
                SubscriptionCatalogView { entry, plan in
                    draft = SubscriptionRuleDraft(catalogEntry: entry, plan: plan)
                }
                .padding(.top, 10)
            } label: {
                sectionHeader(title: t("香港常用訂閱目錄", "Popular HK subscriptions"), systemImage: "list.bullet.rectangle.fill")
            }
            .padding(12)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
        }
    }

    private var reminderToggleRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.fill")
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("扣款提醒", "Charge reminders"))
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
                Text(t("到期前 3 日喺頁頂細行提示，可撳 ✕ 隱藏嗰一次。",
                       "One-line banner at the top within 3 days of a charge; tap ✕ to hide that instance."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            // Round16：空 label Toggle VoiceOver 淨係讀「開關」。
            Toggle(t("扣款提醒", "Charge reminders"), isOn: $reminderEnabled)
                .labelsHidden()
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
    }

    private func sectionHeader(title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func dateText(_ date: Date) -> String {
        // Round7：跟「日期格式」設定，唔再硬寫跟語言格式。
        LedgerFormat.dateText(date)
    }

    // MARK: 儲存／刪除

    private func saveDraft(_ savedDraft: SubscriptionRuleDraft) {
        var updated = FeatureStore.recurringRules
        let existing = updated.first { $0.id == savedDraft.id }
        guard let rule = savedDraft.makeRule(existing: existing, referenceDate: Date()) else { return }
        if let index = updated.firstIndex(where: { $0.id == rule.id }) {
            updated[index] = rule
        } else {
            updated.append(rule)
        }
        FeatureStore.recurringRules = updated
        // v4.1.204 area C（5341）：儲存（包括重新建立）清走同 id
        // 嘅刪除 tombstone，唔好俾舊刪除記錄擋返新規則。
        FeatureStore.clearDeletedRecurringRuleIDs([rule.id])
        SubscriptionRadarStore.setExpiryDate(
            savedDraft.expiryEnabled ? Calendar.current.startOfDay(for: savedDraft.expiryDate) : nil,
            forRuleID: rule.id
        )
        rules = updated
        message = t("已儲存：\(rule.merchant)", "Saved: \(rule.merchant)")
    }

    private func deleteDraft(_ deletedDraft: SubscriptionRuleDraft) {
        var updated = FeatureStore.recurringRules
        updated.removeAll { $0.id == deletedDraft.id }
        FeatureStore.recurringRules = updated
        SubscriptionRadarStore.setExpiryDate(nil, forRuleID: deletedDraft.id)
        // ContinuousRound7：頻率 sidecar 一齊清，同其他刪除入口一致。
        RecurringFrequencyStore.removeFrequency(
            for: RecurringRule(id: deletedDraft.id, merchant: deletedDraft.name, amountMinor: 0))
        // v4.1.204 area C（5341）：留 tombstone，merge 舊備份
        // 唔好復活已刪規則。
        FeatureStore.recordDeletedRecurringRule(id: deletedDraft.id)
        rules = updated
        message = t("已刪除：\(deletedDraft.name)", "Deleted: \(deletedDraft.name)")
    }
}
