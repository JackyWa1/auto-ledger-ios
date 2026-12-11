import Foundation
import CryptoKit

// MARK: - 解析結果

/// 一筆成功解析嘅交易。金額以 minor units（例如港幣「分」）儲存，避免浮點誤差。
struct ParsedTransaction: Equatable {
    var amountMinor: Int
    var currencyCode: String
    var direction: TransactionDirection
    var merchant: String
    var category: ExpenseCategory
    var cardLast4: String?
    var needsReview: Bool
    var reviewReasons: [String]
    var fingerprint: String
}

enum BankMessageParseResult: Equatable {
    case transaction(ParsedTransaction)
    /// 訊息唔係交易（例如驗證碼、推廣、純結餘通知），唔入帳。
    case ignored(reason: String)
}

// MARK: - Parser

/// 純 Swift / Foundation 嘅銀行訊息 parser，方便單元測試同日後按銀行格式微調。
///
/// 設計原則：
/// - 寧願標記「待確認」，都唔好靜靜雞入錯數。
/// - 金額一定要有貨幣標記（HKD / HK$ / $ / 港幣 / USD …），避免捉到卡號、熱線電話、日期。
/// - 同一條訊息同時有交易金額同結餘時，優先揀交易關鍵字附近嘅金額。
enum BankMessageParser {

    static let unknownMerchant = "未知商戶"

    // MARK: 主入口

    static func parse(_ rawMessage: String) -> BankMessageParseResult {
        let message = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            return .ignored(reason: AppLanguage.text("訊息係空嘅", "The message is empty"))
        }
        let lower = message.lowercased()

        // 1. 驗證碼 / OTP：一律忽略，唔入帳、唔儲存內容去分析。
        if containsAny(lower, otpKeywords) {
            return .ignored(reason: AppLanguage.text("似係驗證碼訊息，已忽略", "Looks like a verification code message — ignored"))
        }

        let hasTransactionKeyword = containsAny(lower, expenseKeywords + incomeKeywords)

        // 2. 推廣訊息：如果冇交易關鍵字，當推廣忽略。
        if containsAny(lower, promotionKeywords), !hasTransactionKeyword {
            return .ignored(reason: AppLanguage.text("似係推廣訊息，已忽略", "Looks like a promotional message — ignored"))
        }

        // 3. 搵金額候選，揀最似交易金額嗰個。
        let candidates = amountCandidates(in: message)
        // 同分嗰陣揀最早出現嗰個（交易金額通常喺結餘之前）。
        var bestCandidate: AmountCandidate? = nil
        for candidate in candidates {
            if let current = bestCandidate {
                if candidate.score > current.score {
                    bestCandidate = candidate
                }
            } else {
                bestCandidate = candidate
            }
        }
        guard let best = bestCandidate else {
            return .ignored(reason: AppLanguage.text("搵唔到有貨幣標記嘅金額", "No amount with a currency marker found"))
        }

        // 純結餘通知：只有結餘金額、冇交易關鍵字。
        if !hasTransactionKeyword, best.score < 0 {
            return .ignored(reason: AppLanguage.text("似係純結餘通知，已忽略", "Looks like a balance-only notice — ignored"))
        }

        var reviewReasons: [String] = []

        // 4. 方向：支出 vs 收入／退款。
        var (direction, directionAmbiguous) = detectDirection(lower: lower)
        if directionAmbiguous {
            reviewReasons.append(AppLanguage.text("唔肯定係支出定收入", "Unsure whether this is spending or income"))
        }
        // 八達通增值 / top-up：係轉賬（由銀行戶口增值去八達通），唔好再當支出。
        let isOctopusTopUp = (lower.contains("增值") || lower.contains("top-up") || lower.contains("top up"))
            && (lower.contains("八達通") || lower.contains("octopus"))
        if isOctopusTopUp {
            direction = .transfer
        }
        if lower.contains("還款") || lower.contains("增值") {
            reviewReasons.append(AppLanguage.text("還款／增值可能係轉帳，唔係真支出", "Repayment / top-up may be a transfer, not real spending"))
        }

        // 5. 商戶 + 分類。
        let merchant = extractMerchant(from: message) ?? unknownMerchant
        if merchant == unknownMerchant {
            reviewReasons.append(AppLanguage.text("搵唔到商戶名稱", "Merchant name not found"))
        }
        let category = classify(merchant: merchant, messageLower: lower)

        // 6. 其他不確定因素。
        if best.currencyAmbiguous {
            reviewReasons.append(AppLanguage.text("貨幣符號有歧義（例如 ¥ / 元）", "Currency symbol is ambiguous (e.g. ¥ / 元)"))
        }
        let rivalCandidates = candidates.filter { $0.range != best.range && $0.score >= best.score - 10 && $0.amountMinor != best.amountMinor }
        if !rivalCandidates.isEmpty {
            reviewReasons.append(AppLanguage.text("訊息入面有多個相近金額", "Multiple similar amounts in the message"))
        }
        if best.score <= 0 {
            reviewReasons.append(AppLanguage.text("金額附近冇交易關鍵字", "No transaction keyword near the amount"))
        }

        let parsed = ParsedTransaction(
            amountMinor: best.amountMinor,
            currencyCode: best.currencyCode,
            direction: direction,
            merchant: merchant,
            category: category,
            cardLast4: extractCardLast4(from: message),
            needsReview: !reviewReasons.isEmpty,
            reviewReasons: reviewReasons,
            fingerprint: fingerprint(for: message)
        )
        return .transaction(parsed)
    }

    /// 由寄件人／訊息內容推斷戶口名稱，俾待確認卡顯示戶口 chip。
    static func inferAccountName(sender: String?, message: String) -> String {
        let haystack = ((sender ?? "") + " " + message).lowercased()
        if haystack.contains("八達通") || haystack.contains("octopus") {
            return "八達通"
        }
        if haystack.contains("mox") {
            return "信用卡"
        }
        if haystack.contains("wechat") || haystack.contains("微信") {
            return "WeChat Pay"
        }
        if haystack.contains("alipay") || haystack.contains("支付寶") {
            return "AlipayHK"
        }
        if haystack.contains("payme") {
            return "PayMe"
        }
        if haystack.contains("信用卡") || haystack.contains("credit card") {
            return "信用卡"
        }
        if haystack.contains("bochk") || haystack.contains("中銀") || haystack.contains("恒生") || haystack.contains("hang seng") || haystack.contains("hsbc") || haystack.contains("匯豐") {
            return "銀行"
        }
        if haystack.contains("銀包") || haystack.contains("wallet") || haystack.contains("apple pay") {
            return "信用卡"
        }
        if haystack.contains("銀行") || haystack.contains("bank") || haystack.contains("戶口") || haystack.contains("帳戶") {
            return "銀行"
        }
        return "現金"
    }

    /// 正規化訊息後做 SHA256，用嚟防止同一條訊息重複入帳。
    static func fingerprint(for message: String) -> String {
        let normalized = message
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 解析捷徑傳入嘅金額字串，例如 "HK$12.50"、"HKD 342.50"、"¥88.00"、"12.5"。
    /// 冇貨幣標記嗰陣預設港幣（錢包點卡自動化傳入嘅通常係純數字）。
    /// ¥ 喺呢度當人民幣（微信／支付寶情境）；訊息內文入面嘅 ¥ 仍然跟 parse() 嘅規則。
    static func parseAmountString(_ raw: String) -> (amountMinor: Int, currencyCode: String)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let upper = text.uppercased()
        var currencyCode = "HKD"
        if upper.contains("CNY") || upper.contains("RMB") || text.contains("人民幣") || text.contains("¥") || text.contains("￥") {
            currencyCode = "CNY"
        } else if upper.contains("USD") || upper.contains("US$") || text.contains("美元") {
            currencyCode = "USD"
        } else if upper.contains("JPY") || text.contains("日圓") || text.contains("日元") || text.contains("円") {
            currencyCode = "JPY"
        } else if upper.contains("EUR") || text.contains("€") || text.contains("歐元") {
            currencyCode = "EUR"
        } else if upper.contains("GBP") || text.contains("£") || text.contains("英鎊") {
            currencyCode = "GBP"
        } else if upper.contains("HKD") || upper.contains("HK$") || text.contains("港幣") || text.contains("港元") || text.contains("元") {
            // 「港幣 123.45」「123.45 港元」「123 元」：香港情境預設港幣。
            currencyCode = "HKD"
        }
        // 抽出第一個數字（容許千分位逗號同小數點），負號當支出金額嘅絕對值。
        let nsText = text as NSString
        let pattern = "[0-9]{1,3}(?:,[0-9]{3})*(?:\\.[0-9]{1,2})?|[0-9]+(?:\\.[0-9]{1,2})?"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let fullRange = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: text, range: fullRange) else { return nil }
        let amountToken = nsText.substring(with: match.range)
        guard let amountMinor = minorUnits(amountToken: amountToken, currencyCode: currencyCode) else { return nil }
        guard amountMinor > 0 else { return nil }
        return (amountMinor: amountMinor, currencyCode: currencyCode)
    }

    /// 俾捷徑直接入帳用：按商戶名同附加文字推斷分類。
    static func category(merchant: String, message: String) -> ExpenseCategory {
        return classify(merchant: merchant, messageLower: message.lowercased())
    }

    /// 俾捷徑直接入帳用：文字係咪似收入（收款／退款／入賬）。
    static func looksLikeIncome(_ text: String) -> Bool {
        let lower = text.lowercased()
        return containsAny(lower, incomeKeywords)
    }

    /// 由卡或票證字串抽尾四位數字（例如 "八達通 •••• 1234"）。
    static func cardLast4(fromCardText cardText: String) -> String? {
        if let extracted = extractCardLast4(from: cardText) {
            return extracted
        }
        let digits = cardText.filter { $0.isNumber }
        guard digits.count >= 4 else { return nil }
        return String(digits.suffix(4))
    }

    // MARK: - 金額抽取

    private struct AmountCandidate {
        var amountMinor: Int
        var currencyCode: String
        var currencyAmbiguous: Bool
        var range: NSRange
        var score: Int
    }

    private static func amountCandidates(in message: String) -> [AmountCandidate] {
        let nsMessage = message as NSString
        var candidates: [AmountCandidate] = []

        // 格式 A：貨幣在前，例如 HKD 342.50 / HK$12.5 / $88 / ¥1,200 / 港幣 123.45
        let patternA = #"(HKD|HK\$|港幣|港元|USD|US\$|JPY|CNY|RMB|人民幣|EUR|GBP|£|€|¥|円|\$)\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)"#
        // 格式 B：金額在前，例如 342.50港元 / 1,200日圓 / 88元 / 123.45 港元
        let patternB = #"([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)\s*(港元|港幣|人民幣|日圓|日元|円|美元|歐元|英鎊|HKD|USD|JPY|CNY|RMB|EUR|GBP|元)"#

        collect(pattern: patternA, currencyGroup: 1, amountGroup: 2, in: nsMessage, into: &candidates)
        collect(pattern: patternB, currencyGroup: 2, amountGroup: 1, in: nsMessage, into: &candidates)

        // 去重：範圍重疊嘅候選只留第一個（格式 A 優先）。
        var deduped: [AmountCandidate] = []
        for candidate in candidates where candidate.amountMinor > 0 {
            if deduped.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) {
                continue
            }
            deduped.append(candidate)
        }
        return deduped
    }

    private static func collect(
        pattern: String,
        currencyGroup: Int,
        amountGroup: Int,
        in nsMessage: NSString,
        into candidates: inout [AmountCandidate]
    ) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
        let fullRange = NSRange(location: 0, length: nsMessage.length)
        for match in regex.matches(in: nsMessage as String, range: fullRange) {
            guard match.numberOfRanges > max(currencyGroup, amountGroup) else { continue }
            let currencyToken = nsMessage.substring(with: match.range(at: currencyGroup))
            let amountToken = nsMessage.substring(with: match.range(at: amountGroup))
            let (currencyCode, ambiguous) = normalizeCurrency(currencyToken)
            guard let amountMinor = minorUnits(amountToken: amountToken, currencyCode: currencyCode) else { continue }
            let score = scoreCandidate(range: match.range, in: nsMessage)
            candidates.append(AmountCandidate(
                amountMinor: amountMinor,
                currencyCode: currencyCode,
                currencyAmbiguous: ambiguous,
                range: match.range,
                score: score
            ))
        }
    }

    /// 計分：交易關鍵字附近加分，結餘關鍵字附近扣分。
    private static func scoreCandidate(range: NSRange, in nsMessage: NSString) -> Int {
        let beforeStart = max(0, range.location - 40)
        let before = nsMessage.substring(with: NSRange(location: beforeStart, length: range.location - beforeStart)).lowercased()
        let afterStart = range.location + range.length
        let afterLength = min(20, nsMessage.length - afterStart)
        let after = afterLength > 0
            ? nsMessage.substring(with: NSRange(location: afterStart, length: afterLength)).lowercased()
            : ""

        var score = 0
        if containsAny(before, transactionAmountKeywords) { score += 50 }
        if containsAny(after, transactionAmountKeywords) { score += 15 }
        if containsAny(before, balanceKeywords) { score -= 80 }
        if containsAny(after, balanceKeywords) { score -= 20 }
        // 越早出現越似交易金額（結餘通常喺後面），輕微加分做 tie-break。
        score += max(0, 10 - range.location / 20)
        return score
    }

    private static func normalizeCurrency(_ token: String) -> (code: String, ambiguous: Bool) {
        switch token.uppercased() {
        case "HKD", "HK$", "港幣", "港元", "$":
            // 香港情境下，單獨「$」預設當港幣。
            return ("HKD", false)
        case "USD", "US$", "美元":
            return ("USD", false)
        case "JPY", "日圓", "日元", "円":
            return ("JPY", false)
        case "CNY", "RMB", "人民幣":
            return ("CNY", false)
        case "EUR", "€", "歐元":
            return ("EUR", false)
        case "GBP", "£", "英鎊":
            return ("GBP", false)
        case "¥":
            // ¥ 可以係日圓或者人民幣，預設日圓但標記待確認。
            return ("JPY", true)
        case "元":
            // 「元」可以係港元／人民幣，香港情境預設港幣但標記待確認。
            return ("HKD", true)
        default:
            return ("HKD", true)
        }
    }

    private static func minorUnits(amountToken: String, currencyCode: String) -> Int? {
        let cleaned = amountToken.replacingOccurrences(of: ",", with: "")
        guard let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        // 日圓冇小數位，其他貨幣以 100 為進制。
        let exponent = currencyCode == "JPY" ? 0 : 2
        var scaled = value
        for _ in 0..<exponent { scaled *= 10 }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    // MARK: - 方向

    private static func detectDirection(lower: String) -> (direction: TransactionDirection, ambiguous: Bool) {
        let incomeHits = incomeKeywords.filter { lower.contains($0) }.count
        let expenseHits = expenseKeywords.filter { lower.contains($0) }.count
        if incomeHits > expenseHits {
            return (.income, false)
        }
        if expenseHits > incomeHits {
            return (.expense, false)
        }
        // 冇關鍵字或者打和：預設支出（銀行訊息大多數係簽賬），但標記待確認。
        return (.expense, true)
    }

    // MARK: - 商戶

    private static func extractMerchant(from message: String) -> String? {
        let nsMessage = message as NSString
        let patterns = [
            #"(?:商戶名稱|商戶|merchant)\s*[:：]?\s*([^\n,，。;；]+?)(?:\s+(?:已退款|已|簽賬|消費|付款|退款|HKD|HK\$|\$)|[，。;；]|$)"#,
            #"(?:\bat\b|@)\s*([A-Za-z0-9][A-Za-z0-9 .&'\-]{1,40}?)(?:\s+on\s|\s+for\s|[.,;]|$)"#,
            #"(?:於|在)\s*([^\s,，。;；:：]{2,30}?)(?:簽賬|消費|付款|購物|扣賬|扣款|交易)"#,
            #"(?:付款予|轉賬予|轉帳予|收款人|向)\s*([^\s,，。;；]{2,30}?)(?:付款|轉賬|轉帳|HKD|HK\$|\$|,|。|$)"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let fullRange = NSRange(location: 0, length: nsMessage.length)
            for match in regex.matches(in: message, range: fullRange) {
                guard match.numberOfRanges > 1 else { continue }
                let raw = nsMessage.substring(with: match.range(at: 1))
                if let cleaned = cleanMerchant(raw) {
                    return cleaned
                }
            }
        }
        // 後備：訊息入面出現已知商戶名。
        let lower = message.lowercased()
        for known in knownMerchants where lower.contains(known.lowercased()) {
            return known
        }
        return nil
    }

    private static func cleanMerchant(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r,，。;；:：-"))
        // 去走尾隨嘅日期／時間字眼。
        for suffix in ["於", "在", "on", "at"] where text.lowercased().hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        guard text.count >= 2, text.count <= 40 else { return nil }
        let lower = text.lowercased()
        // 包含銀行／戶口字眼或者長數字串，多數唔係商戶名。
        let banned = ["信用卡", "戶口", "帳戶", "賬戶", "結餘", "餘額", "hkd", "hk$", "閣下", "本行", "銀行"]
        if banned.contains(where: { lower.contains($0) }) { return nil }
        if text.range(of: #"[0-9]{4,}"#, options: .regularExpression) != nil { return nil }
        return text
    }

    // MARK: - 卡尾號

    private static func extractCardLast4(from message: String) -> String? {
        let nsMessage = message as NSString
        let patterns = [
            #"(?:尾號|尾号|尾)\s*[:：]?\s*([0-9]{4})\b"#,
            #"(?:card|信用卡|卡號|卡号)\D{0,12}([0-9]{4})\b"#,
            #"(?:ending(?:\s+in)?)\s*([0-9]{4})\b"#,
            #"[*＊xX]{2,}\s*([0-9]{4})\b"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let fullRange = NSRange(location: 0, length: nsMessage.length)
            if let match = regex.firstMatch(in: message, range: fullRange), match.numberOfRanges > 1 {
                return nsMessage.substring(with: match.range(at: 1))
            }
        }
        return nil
    }

    // MARK: - 分類

    private static func classify(merchant: String, messageLower: String) -> ExpenseCategory {
        let haystack = (merchant + " " + messageLower).lowercased()
        // 次序重要：超市／交通要喺購物之前判斷。
        let rules: [(ExpenseCategory, [String])] = [
            (.subscription, ["netflix", "spotify", "youtube premium", "icloud", "訂閱", "月費計劃"]),
            (.salary, ["薪金", "出糧", "salary"]),
            (.supermarket, ["百佳", "惠康", "超市", "supermarket", "marketplace", "market place", "一田", "aeon", "759", "大生", "city'super", "citysuper"]),
            (.transport, ["mtr", "港鐵", "八達通", "octopus", "巴士", "九巴", "城巴", "的士", "taxi", "uber", "停車", "泊車", "隧道", "油站", "加油", "petrol", "小巴", "電車", "渡輪", "天星"]),
            (.dining, ["餐廳", "茶餐廳", "酒樓", "麥當勞", "mcdonald", "starbucks", "星巴克", "咖啡", "coffee", "cafe", "foodpanda", "deliveroo", "keeta", "壽司", "拉麵", "restaurant", "麵包", "bakery", "快餐", "外賣", "kfc", "pizza", "大家樂", "大快活", "美心", "food"]),
            (.medical, ["醫院", "診所", "藥房", "醫生", "牙科", "clinic", "hospital", "pharmacy", "醫療", "中醫"]),
            (.home, ["中電", "港燈", "煤氣", "水務", "電費", "水費", "煤氣費", "寬頻", "broadband", "電話費", "管理費", "租金", "家居", "ikea", "傢俬"]),
            (.entertainment, ["netflix", "spotify", "戲院", "cinema", "電影", "steam", "playstation", "nintendo", "迪士尼", "海洋公園", "youtube", "apple.com/bill", "itunes", "遊戲"]),
            (.shopping, ["莎莎", "萬寧", "屈臣氏", "amazon", "taobao", "淘寶", "hktvmall", "hk tv mall", "zalora", "uniqlo", "zara", "購物", "百貨", "apple store", "豐澤", "百老匯", "電器"])
        ]
        for (category, keywords) in rules where containsAny(haystack, keywords) {
            return category
        }
        return .other
    }

    // MARK: - 關鍵字表

    private static func containsAny(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { text.contains($0) }
    }

    private static let otpKeywords = [
        "驗證碼", "一次性密碼", "保安編碼", "動態密碼", "otp",
        "one-time password", "one time password", "verification code",
        "切勿向任何人透露", "do not share"
    ]

    private static let promotionKeywords = [
        "推廣", "優惠", "迎新獎賞", "立即申請", "promotion", "offer",
        "現金回贈高達", "抽獎"
    ]

    private static let expenseKeywords = [
        "簽賬", "消費", "付款", "扣賬", "扣款", "支出", "購物", "繳費",
        "轉出", "提款", "還款", "增值", "交易",
        "purchase", "spent", "debited", "paid", "charged", "withdrawal", "payment"
    ]

    private static let incomeKeywords = [
        "存入", "入賬", "入帳", "收到", "收款", "退款", "退回", "轉入",
        "薪金", "出糧", "利息",
        "credited", "received", "refund", "deposited", "salary"
    ]

    /// 金額附近出現呢啲字，代表嗰個金額係交易金額。
    private static let transactionAmountKeywords = [
        "簽賬", "消費", "付款", "扣賬", "扣款", "支出", "交易金額", "金額",
        "存入", "入賬", "入帳", "收到", "退款", "繳費", "轉賬", "轉帳",
        "purchase", "spent", "debited", "paid", "charged", "credited",
        "received", "refund", "amount", "payment"
    ]

    /// 金額附近出現呢啲字，代表嗰個金額係結餘，唔好揀。
    private static let balanceKeywords = [
        "結餘", "餘額", "可用額度", "可用結餘", "可用餘額", "信用額度",
        "balance", "available"
    ]

    private static let knownMerchants = [
        "百佳", "惠康", "MTR", "港鐵", "八達通", "Octopus",
        "麥當勞", "Starbucks", "星巴克", "7-Eleven", "Circle K",
        "莎莎", "萬寧", "屈臣氏", "Amazon", "Netflix", "Spotify",
        "Foodpanda", "Deliveroo", "Keeta", "Uber", "HKTVmall",
        "大家樂", "大快活", "美心", "IKEA", "Uniqlo", "淘寶"
    ]
}
