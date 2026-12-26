import SwiftUI
import SwiftData

// MARK: - v4.1 偏好設定（FeatureStore extension，存 UserDefaults）

extension FeatureStore {
    /// 內置分類被自訂覆寫時，取自訂嘅 icon / color；冇覆寫就回 nil。
    static func customOverride(for category: ExpenseCategory) -> CustomCategory? {
        customCategories.first { $0.name == category.rawValue }
    }

    /// 戶口頁結餘顯示用：隱藏結餘開咗就顯示「****」，否則顯示金額（顯示貨幣）。
    /// 傳入嘅 amountMinor 已經係顯示貨幣 minor units（見 FeatureStore.convertedMinor）。
    static func maskedBalanceText(_ amountMinor: Int) -> String {
        hideBalances ? "****" : LedgerFormat.display(amountMinor)
    }

    /// 已拼好嘅金額文字（例如 AA 分帳 splitInfo 入面嘅「總額 HKD 1,000.00」）：
    /// 隱藏結餘開咗就將入面嘅貨幣金額全部換成「****」，其餘文字保留。
    /// 數字金額先用 maskedBalanceText 處理，呢度只係補返已經拼成字串嘅情況。
    static func maskedText(_ text: String) -> String {
        maskedText(text, hideBalances: hideBalances)
    }

    static func maskedText(_ text: String, hideBalances: Bool) -> String {
        guard hideBalances, !text.isEmpty else { return text }
        return maskPrivateText(text, using: amountPattern)
    }

    private static let amountPattern: NSRegularExpression? = {
        // Overnight round3：補返 HK$／$／¥ 等寫法（以前 HK$ 遮唔到）。
        // Overnight round27：貨幣清單以前漏 TWD／CAD／NZD／CHF
        // 等顯示貨幣，splitInfo 用嗰啲貨幣寫就原額照出；全形
        // 字母／數字（ＨＫＤ １２８．００，銀行訊息常見）、
        // 金額在前（128.00 HKD／128元）一樣漏。改為：任意三字
        // 貨幣代碼（半形／全形）或貨幣符號 + Unicode 數字，
        // 或者數字 + 元／蚊／圓／三字代碼。裸數字（筆數、日期）
        // 照舊唔遮，唔好將「共 3 筆」遮爛。
        // Overnight round47 fuzz2：splitInfo 可以由備份還原
        // 帶入任意寫法，以前漏遮——lowercase 貨幣碼
        // （hkd 128／128 hkd）、中文貨幣名（128港幣／港幣128／
        // 128美元）、円後綴、全形＄（＄128／HK＄128）、碼後
        // 負號（HKD-128）、歐式小數逗號（EUR 1.000,00 只遮到
        // ,00 之前，仙位漏出）。lowercase 只認已知貨幣碼清單，
        // 唔好將 "Dec 12" 呢類英文日期當金額遮爛；裸數字／
        // 日期照舊唔遮。
        // Overnight round70 fuzz3：新寫法以前漏遮——冒號／
        // tab／NBSP 分隔（HKD:\t128、HKD NBSP 128）、
        // HK $ 分開寫、RM／Rp／₹／₱ 前綴、撇號／底線／
        // 空格千分位（1'234／1_234／1 234 只遮到頭段，
        // 尾段照出）、Unicode 負號（−128）、英文 dollars
        // 後綴、中文數字金額（港幣一百二十八元）、會計
        // 尾負號（HKD128.50-）。空格千分位只認三位一組，
        // 唔好食埋「HKD 128 共 3 筆」嘅筆數。
        // Overnight round87 fuzz4：新漏網——中文數字＋貨幣
        // 後綴（ 一百二十八港幣／美元，以前淨認元／蚊後綴）、
        // 簡體貨幣名（港币／人民币，備份 splitInfo 帶入）、
        // 會計括號（HKD (128.50)／128.50 (HKD)）、科學
        // 記數尾巴（HKD 1.28e2 只遮到 e2 之前）、分數
        // 字元（128½ 剩 ½）、英文全寫後綴（128 Hong Kong
        // dollars）。指數尾巴要 e 直接貼數字，唔食 EUR。
        // Overnight round99 fuzz5：正式中文數字（壹佰貳拾
        // 捌，支票／合約寫法）同廿／卅以前成串漏遮；港紙／
        // 美紙口語貨幣名漏遮；金額範圍（HKD 100–200 只遮
        // 頭段、100-200 HKD 只遮尾段）；尾負號／括號後綴
        // （128.50- HKD、(128.50) HKD）；128 HK dollars；
        // 零寬字元分隔（HKD+ZWSP+128）；阿拉伯小數分隔符
        // （١٢٨٫٥٠ 只遮整數段）。範圍分隔符要黐住兩邊
        // 數字，唔食「HKD 128 - 共 3 筆」嘅筆數。
        let number = "\\p{Nd}(?:[\\p{Nd},，.．'’_\\u066B\\u066C]*\\p{Nd})?"
            + "(?:[\\p{Zs}]\\p{Nd}{3}(?:[.．]\\p{Nd}+)?)*"
            + "(?:[eE][+\\-−]?\\p{Nd}+)?[½¼¾⅓⅔⅛⅜⅝⅞]?"
        let rangeTail = "(?:[-–—~～]\\p{Nd}"
            + "(?:[\\p{Nd},，.．]*\\p{Nd})?)?"
        let rangeHead = "(?:\\p{Nd}"
            + "(?:[\\p{Nd},，.．]*\\p{Nd})?[-–—~～])?"
        let knownCodes = "(?i:hkd|usd|jpy|cny|rmb|eur|gbp|krw|thb|aud|cad|sgd|twd|mop|nzd|chf|myr|php|idr|vnd|inr|aed)"
        let chineseCurrency = "(?:港幣|港币|港元|港紙|美元|美金|美紙|日圓|日元|日幣|人民幣|人民币|英鎊|英镑|歐元|欧元|澳元|澳幣|澳币|加元|加幣|加币|紐元|纽元|紐幣|新加坡元|新幣|台幣|台币|泰銖|泰铢|韓元|韩元|円)"
        // Overnight round107 final fuzz：半皮／半蚊嘅
        // 「半」以前唔喺中文數字類，成串漏遮。
        let chineseNumber = "[零〇一二三四五六七八九十拾百佰千仟萬万億亿兩两点點壹貳參肆伍陸柒捌玖廿卅半]+"
        // 分隔符用單一字元類星號，唔好多段 \s* 疊住俾
        // 超長空白貼上觸發 backtracking 卡住列表渲染。
        let separator = "[\\s\\u00A0\\u200B-\\u200F\\u2060\\uFEFF:：=+＋\\-−－(（\\[]*"
        let gap = "[\\s\\u00A0\\u200B-\\u200F\\u2060\\uFEFF]*"
        // 貨幣標記（前綴／後綴共用）：碼、符號、中文名。
        // Combo fuzz 捉到：碼／符號＋中文數字（HKD 一百
        // 二十八）、中文數字＋碼／符號、數字＋HK$ 後綴
        // 以前全部漏，標記同金額寫法要任意配搭都遮。
        // Overnight round107 final fuzz：英文貨幣名
        // 前綴（dollars 500／yen 500／euros 500）以前
        // marker 唔認，金額照出。
        let englishCurrency = "(?i:dollars?|yen|won|baht|euros?|pounds?|yuan|ringgit|pesos?|rupees?)"
        let marker = "(?:HK ?[\\$＄]|NT ?[\\$＄]|US ?[\\$＄]|(?i:RM|Rp)|[A-Z]{3}|[Ａ-Ｚ]{3}|[ａ-ｚ]{3}|"
            + knownCodes + "|" + chineseCurrency
            + "|" + englishCurrency
            + "|[\\$＄¥￥£€₩฿₹₱₫₽])"
        // Overnight round107 final fuzz：粵語俚語金額
        // （五舊水／廿皮／半皮／500文／五仙）以前後綴
        // 表冇舊水／皮／文／仙，成串照出。
        let pattern = marker + separator + number + rangeTail + "-?"
            + "|" + marker + gap + chineseNumber
            + "(?:元|蚊|圓|円|文|仙|舊水|嚿水|皮)?"
            + "|" + chineseNumber + gap + "(?:"
            + chineseCurrency + "|元|蚊|圓|円|文|仙|舊水|嚿水|皮|"
            + "HK ?[\\$＄]|NT ?[\\$＄]|US ?[\\$＄]|"
            + "[\\$＄¥￥£€₩฿₹₱₫₽]|[A-Z]{3}(?![A-Z])|"
            + knownCodes + "(?![A-Za-z]))"
            + "|[(（]?" + rangeHead + number + "-?[)）]?"
            + gap + "[(（]?(?:"
            + chineseCurrency
            + "|元|蚊|圓|円|文|仙|舊水|嚿水|皮|HK ?[\\$＄]|NT ?[\\$＄]|US ?[\\$＄]"
            + "|" + englishCurrency
            + "|[\\$＄¥￥£€₩฿₹₱₫₽]|[A-Z]{3}(?![A-Z])|[Ａ-Ｚ]{3}|[ａ-ｚ]{3}|"
            + knownCodes + "(?![A-Za-z])"
            + "|(?i:(?:hong kong |hk |h\\.k\\. |us |u\\.s\\. |singapore |australian |canadian |new zealand )?dollars?|bucks)(?![A-Za-z]))"
        return try? NSRegularExpression(pattern: pattern)
    }()

    /// Overnight round3：原始訊息顯示遮罩。hideBalances 開咗嗰陣，
    /// 待確認卡／編輯頁嘅 rawMessage 以前原文照出，入面金額／
    /// 結餘／卡尾號俾隱藏結餘繞過。呢度將所有數字串（金額、
    /// 結餘、卡號、日期、驗證碼）一律換 ****，商戶等文字保留；
    /// 關咗隱藏就原文照出，唔影響核對。
    static func maskedRawMessageText(_ text: String) -> String {
        maskedRawMessageText(text, hideBalances: hideBalances)
    }

    static func maskedRawMessageText(_ text: String,
                                     hideBalances: Bool) -> String {
        guard hideBalances, !text.isEmpty else { return text }
        return maskPrivateText(text, using: rawPattern)
    }

    private static let rawPattern: NSRegularExpression? = {
        // Overnight round27：以前只認 ASCII 數字——全形數字
        // （１２８．００、結餘 ５，０００，銀行訊息常見寫法）
        // 同中文數字金額（港幣一百二十八元）全部繞過遮罩。
        // 改認所有 Unicode 十進位數字＋全形分隔符；中文數字
        // 只遮帶元／蚊／圓／円後綴嘅金額串，唔好遮爛「一田」
        // 呢類商戶名。
        // Overnight round70 fuzz3：中文數字帶貨幣前綴但冇
        // 後綴（港幣一百二十八 已扣賬）以前繞過遮罩；
        // 前綴本身已經講明係金額，成串一齊遮。
        // Overnight round87 fuzz4：簡體貨幣前綴（港币一百
        // 二十八）、中文數字＋貨幣後綴（一百二十八港幣）、
        // 中文小數後綴（一百二十八点五元——以前後綴串
        // 唔包点，只遮到「五」，成個整數照出）以前繞過。
        // Overnight round99 fuzz5：正式中文數字（壹佰貳拾
        // 捌）／廿蚊／港紙前綴同步補齊，同 maskedText
        // 同一把尺。
        let chineseCurrency = "(?:港幣|港币|港元|港紙|美元|美金|美紙|日圓|日元|日幣|人民幣|人民币|英鎊|英镑|歐元|欧元|澳元|澳幣|澳币|加元|加幣|加币|紐元|纽元|紐幣|新加坡元|新幣|台幣|台币|泰銖|泰铢|韓元|韩元)"
        // Overnight round107 final fuzz：俚語金額
        // （五舊水／廿皮／半皮／五文／五仙）原始訊息
        // 同步補齊，同 maskedText 同一把尺。
        let chineseNumber = "[零〇一二三四五六七八九十拾百佰千仟萬万億亿兩两点點壹貳參肆伍陸柒捌玖廿卅半]+"
        let pattern = "\\p{Nd}[\\p{Nd},，]*(?:[.．]\\p{Nd}+)?"
            + "|" + chineseCurrency
            + "\\s*" + chineseNumber
            + "(?:\\s*(?:元|蚊|圓|円|文|仙|舊水|嚿水|皮))?"
            + "|" + chineseNumber
            + "(?=\\s*(?:" + chineseCurrency + "|元|蚊|圓|円|文|仙|舊水|嚿水|皮))"
        return try? NSRegularExpression(pattern: pattern)
    }()

    private static let amountDigits = CharacterSet.decimalDigits.union(
        CharacterSet(charactersIn: "零〇一二三四五六七八九十拾百佰千仟萬万億亿兩两点點壹貳參肆伍陸柒捌玖廿卅半"))

    // Compile once per process. Bound work for untrusted pasted/imported text
    // before the currency suffix pattern can backtrack over a long number.
    private static func maskPrivateText(_ text: String, using regex: NSRegularExpression?) -> String {
        guard let regex, text.utf8.count <= 8_192 else { return "****" }
        if text.utf8.count > 64 {
            var digits = 0
            for scalar in text.unicodeScalars where amountDigits.contains(scalar) {
                digits += 1
                if digits > 64 { return "****" }
            }
        }
        let plain = LedgerSearch.strippingInvisibleFormatCharacters(text)
        let range = NSRange(location: 0, length: plain.utf16.count)
        if range.length == text.utf16.count {
            return regex.stringByReplacingMatches(in: plain, range: range, withTemplate: "****")
        }
        // Direction marks can split the currency or decimal digits. Map the
        // matches back to the original so unrelated joined emoji stay intact.
        let matches = regex.matches(in: plain, range: range)
        guard !matches.isEmpty else { return text }
        var offsets: [Int] = []
        var index = 0
        for scalar in text.unicodeScalars {
            let end = index + scalar.utf16.count
            if !LedgerSearch.isInvisibleFormatScalar(scalar) {
                offsets.append(contentsOf: index..<end)
            }
            index = end
        }
        // A joiner can belong to the same grapheme as the digit before it.
        // Copy UTF-16 spans directly, never round a match to Character indices.
        let units = Array(text.utf16)
        var result = [UInt16]()
        var cursor = 0
        for match in matches {
            guard match.range.length > 0, NSMaxRange(match.range) <= offsets.count else { return "****" }
            let first = offsets[match.range.location]
            let last = offsets[NSMaxRange(match.range) - 1]
            guard cursor <= first, last < units.count else { return "****" }
            result.append(contentsOf: units[cursor..<first])
            result.append(contentsOf: "****".utf16)
            cursor = last + 1
        }
        result.append(contentsOf: units[cursor...])
        return String(decoding: result, as: UTF16.self)
    }

    static func displayColor(for category: ExpenseCategory) -> Color {
        if let override = customOverride(for: category) {
            return Color(hex: override.colorHex)
        }
        return Theme.categoryColor(category)
    }
}

enum CSVExportRange: String, CaseIterable, Identifiable {
    case thisMonth
    case lastMonth
    case last30Days
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .thisMonth: return AppLanguage.text("本月", "This month")
        case .lastMonth: return AppLanguage.text("上個月", "Last month")
        case .last30Days: return AppLanguage.text("最近30日", "Last 30 days")
        case .custom: return AppLanguage.text("自訂日期", "Custom dates")
        }
    }
}

/// Round23：CSV 匯出邏輯抽出嚟做純函數，俾測試直接驗證
/// 欄位完整性／跳脫／範圍邊界，唔使經 SwiftUI view。
enum CSVExporter {
    /// 範圍篩選。以前「本月」只設下限，未來月份預先入嘅交易
    /// （例如下個月定期）會混入本月 CSV，總數對唔上統計頁；
    /// 「最近30日」同樣包晒所有未來交易。兩者都要設上限：
    /// 本月到下月一號之前，最近30日到聽日零時之前（包今日
    /// 稍後時間嘅交易，唔包聽日打後）。
    static func filtered(_ transactions: [LedgerTransaction],
                         range: CSVExportRange,
                         now: Date = Date(),
                         customStart: Date,
                         customEnd: Date,
                         calendar: Calendar = .current) -> [LedgerTransaction] {
        switch range {
        case .thisMonth:
            let start = LedgerFormat.startOfMonth(now)
            let end = LedgerFormat.month(byAdding: 1, to: now)
            return transactions.filter { $0.createdAt >= start && $0.createdAt < end }
        case .lastMonth:
            let thisStart = LedgerFormat.startOfMonth(now)
            let lastStart = LedgerFormat.month(byAdding: -1, to: now)
            return transactions.filter {
                $0.createdAt >= lastStart && $0.createdAt < thisStart
            }
        case .last30Days:
            // Overnight round5 (Part C C13)：「最近30日」係 30 個
            // 曆日連今日，以前由而家時刻減 30 日，30 日前朝早嘅
            // 交易下晝匯出會跌出範圍。
            let start = calendar.date(
                byAdding: .day, value: -29,
                to: calendar.startOfDay(for: now)) ?? now
            let end = calendar.date(
                byAdding: .day, value: 1,
                to: calendar.startOfDay(for: now)) ?? now
            return transactions.filter { $0.createdAt >= start && $0.createdAt < end }
        case .custom:
            let start = calendar.startOfDay(for: customStart)
            let end = calendar.date(
                byAdding: .day, value: 1,
                to: calendar.startOfDay(for: customEnd)) ?? customEnd
            return transactions.filter { $0.createdAt >= start && $0.createdAt < end }
        }
    }

    /// CSV 全文。Round23 補欄（加喺尾，唔郁既有欄序，舊試算表
    /// 公式唔受影響）：自訂分類、轉入戶口、標籤、回贈、港幣
    /// 金額、寄件人、需要核對——以前呢啲欄匯出會靜靜雞唔見，
    /// 自訂分類交易喺 CSV 只剩「其他」、轉賬冇目的地、標籤全失。
    /// 開頭加 UTF-8 BOM，Excel 開中文 CSV 先唔會亂碼（匯入嗰邊
    /// 一直有剝 BOM，round-trip 安全）。
    /// Round7：minor units 精確格式化，唔經 Double——大金額
    /// （minor 超過 2^53）Double 會靜靜雞差幾仙，負數亦照出。
    /// 零小數貨幣（JPY／KRW／VND／IDR）divisor 1 都出兩位小數，
    /// 維持既有欄格式（匯入嗰邊按 CurrencyMinorUnits 讀返，
    /// 「100000.00」VND 仍然係 100000 minor，round-trip 安全）。
    /// Overnight round2：divisor 1000（KWD／BHD／OMR 三位小數）
    /// 小數部分要補足三位——以前 fraction 5 只補一個 0 出
    /// 「.05」，匯入讀返會變 50 minor，差 10 倍。
    static func formatMinor(_ minor: Int, divisor: Int) -> String {
        let sign = minor < 0 ? "-" : ""
        let magnitude = minor.magnitude
        if divisor <= 1 {
            return sign + String(magnitude) + ".00"
        }
        let major = magnitude / UInt(divisor)
        let fraction = magnitude % UInt(divisor)
        // divisor 係 10 嘅冪（100／1000）：小數位數 = 位數 - 1。
        let fractionDigits = String(divisor).count - 1
        var fractionText = String(fraction)
        while fractionText.count < fractionDigits {
            fractionText = "0" + fractionText
        }
        return sign + String(major) + "." + fractionText
    }

    static func csvText(transactions: [LedgerTransaction]) -> String {
        // Round7 效能：預留容量逐行 append，唔好砌 lines array
        // 再 joined（大檔多一份成份字串副本）。
        // 指紋／是否已刪除加喺最尾（唔郁既有欄序）：冇指紋欄嗰陣
        // 匯出再匯入同一部機，匯入指紋由成行欄位砌，同原交易
        // 指紋永遠唔同，50 筆變 100 筆；有指紋欄就按身份去重，
        // 狀態由待確認變已確認再匯出匯入都唔會重複。
        var text = "\u{FEFF}日期,狀態,方向,金額,貨幣,商戶,分類,戶口,備註,卡尾號,來源,帳本,分帳,自訂分類,轉入戶口,標籤,回贈,港幣金額,寄件人,需要核對,指紋,是否已刪除"
        text.reserveCapacity(256 + transactions.count * 160)
        let formatter = ISO8601DateFormatter()
        for transaction in transactions {
            // Overnight round69 fuzz5：貨幣變體（全形
            // 「ＵＳＤ」、內部空格「US D」、符號「us$」）
            // 以前原樣匯出，再匯入認唔到跌 HKD，金額同
            // 貨幣全錯；匯出先正規化（未知代碼照保留）。
            let code = ChingCSVImporter
                .normalizedCurrencyCode(transaction.currencyCode)
            // Overnight round2：除數跟 CurrencyMinorUnits（VND／
            // IDR 零位、KWD／BHD／OMR 三位），唔再淨認 JPY／KRW。
            let divisor = Int(CurrencyMinorUnits.divisor(for: code))
            let fields = [
                formatter.string(from: transaction.createdAt),
                transaction.status.label,
                transaction.direction.label,
                formatMinor(transaction.amountMinor, divisor: divisor),
                code,
                transaction.merchant,
                transaction.categoryRaw,
                transaction.accountName,
                transaction.note,
                transaction.cardLast4 ?? "",
                transaction.source.label,
                transaction.ledgerName,
                transaction.splitInfo,
                // Overnight round18：自訂分類 trim／全空格當冇，
                // 非轉賬唔好將舊目的地值匯出去再匯入變幽靈歸屬
                // （同 Ching／月結單匯入、備份還原一致）。
                LedgerSearch.normalizedCustomCategoryName(
                    transaction.customCategoryName),
                transaction.direction == .transfer
                    ? transaction.destinationAccount : "",
                // Overnight round5 (Part C C11)：JSON 編碼，標籤
                // 含 ";"／"," 匯入唔拆爛（舊 ";" 格式匯入照讀）。
                BackupHelper.encodeTags(
                    BackupHelper.mergedTags(for: transaction)),
                formatMinor(transaction.cashbackMinor, divisor: divisor),
                // Round7：負港幣金額（退款調整）以前俾 >0 判斷
                // 靜靜雞變空欄；非零就出。
                transaction.hkdMinor != 0
                    ? formatMinor(transaction.hkdMinor, divisor: 100)
                    : "",
                transaction.sender ?? "",
                transaction.needsReview ? "是" : "否",
                // Overnight round79 fuzz6：指紋首尾空白匯出
                // trim，唔好再匯入俾 sanitizedExported-
                // Fingerprint trim 完同原交易對唔上變重複。
                transaction.fingerprint.trimmingCharacters(
                    in: .whitespacesAndNewlines),
                transaction.isTrashed ? "是" : "否"
            ]
            text += "\n" + fields.map(escape).joined(separator: ",")
        }
        return text
    }

    static func escape(_ field: String) -> String {
        // Round14：防 CSV formula injection——商戶／備註以 = + - @
        // 開頭嗰陣 Excel／Sheets 會當公式行；加前置單引號令佢
        // 當純文字。Round23：前置空白／tab 之後先係公式符號都
        // 要擋（Excel 會 trim 走空白照行公式）；淨係含 \r 冇 \n
        // 嘅欄都要加引號，唔係部份 parser 會當佢係換行斷行。
        // Overnight round32：防公式引號同匯入剝除共用
        // CSVFieldGuard——以前匯出／匯入規則唔一致：「'=SUM」
        // 匯出變「''=SUM」匯入唔剝（每 round-trip 多個引號）、
        // 「\rhello」誤加引號、NBSP＋公式符號唔加引號俾
        // Excel trim 走空白照行公式。
        let value = CSVFieldGuard.guarded(field)
        // Round7／round32：首尾空白（連 NBSP／VT／全形空格）
        // 都要加引號，唔係匯入嗰邊 trim 走，商戶／備註首尾
        // 空白 round-trip 唔見。
        let hasEdgeWhitespace = value.first.map(
            CSVFieldGuard.isWhitespace) == true
            || value.last.map(CSVFieldGuard.isWhitespace) == true
        // Overnight round59：欄內控制字元／行分隔符
        // （VT／FF／NEL／U+2028／U+2029／其他 C0）都要
        // 加引號——部份試算表／parser 會當佢哋係換行，
        // 冇引號嗰陣一筆交易俾切做兩行、欄位全錯位。
        let hasControlOrLineSeparator = value.unicodeScalars
            .contains {
                ($0.value < 0x20 && $0.value != 0x09)
                    || $0.value == 0x7F || $0.value == 0x85
                    || $0.value == 0x2028 || $0.value == 0x2029
            }
        if value.contains(",") || value.contains("\"")
            || value.contains("\n") || value.contains("\r")
            || hasEdgeWhitespace || hasControlOrLineSeparator {
            return "\"" + value.replacingOccurrences(
                of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    /// Overnight round18：匯出預覽 top 分類／戶口。以前分類
    /// 淨計 categoryRaw，自訂分類交易全部塌做「其他」，
    /// 預覽同 CSV 實際內容對唔上；戶口空白／padding 照出
    /// 空白行。同數嗰陣按名排序，預覽次序唔好次次唔同
    /// （Dictionary 迭代次序唔保證）。
    static func topCategories(
        _ transactions: [LedgerTransaction], limit: Int = 3
    ) -> [(name: String, count: Int)] {
        topItems(names: transactions.map { transaction in
            let custom = LedgerSearch.normalizedCustomCategoryName(
                transaction.customCategoryName)
            if !custom.isEmpty { return custom }
            let raw = transaction.categoryRaw
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? "其他" : raw
        }, limit: limit)
    }

    static func topAccounts(
        _ transactions: [LedgerTransaction], limit: Int = 3
    ) -> [(name: String, count: Int)] {
        topItems(names: transactions.map { transaction in
            let name = transaction.accountName
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "現金" : name
        }, limit: limit)
    }

    private static func topItems(
        names: [String], limit: Int
    ) -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for name in names { counts[name, default: 0] += 1 }
        return counts
            .sorted {
                $0.value != $1.value
                    ? $0.value > $1.value : $0.key < $1.key
            }
            .prefix(max(0, limit))
            .map { (name: $0.key, count: $0.value) }
    }
}

// MARK: - 設定

struct SettingsView: View {
@Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order:.reverse)
private var transactions: [LedgerTransaction]

@State private var exportURL: URL? = nil
@State private var showingShortcutSetup = false
@State private var showingAccounts = false
@AppStorage("warrantyOpenAt") private var warrantyOpenAt = 0.0
@State private var showingWarranties = false
@AppStorage(WalletBankPairing.settingKey) private var walletBankPairing = false
@AppStorage("appLanguage") private var appLanguage = "system"
// Round7：標籤／訂閱功能關咗，設定頁對應入口一齊收埋。
@AppStorage("featureTagsEnabled") private var featureTagsEnabled = true
@AppStorage("featureSubscriptionsEnabled") private var featureSubscriptionsEnabled = true
@State private var exportRange: CSVExportRange = .thisMonth
@State private var customExportStart = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
@State private var customExportEnd = Date()
@State private var showExportPreview = false
@ObservedObject private var pinGate = AIPinGate.shared

private func t(_ zh: String, _ en: String) -> String {
AppLanguage.text(zh, en, code: appLanguage)
}

var body: some View {
NavigationStack {
ZStack {
Theme.background.ignoresSafeArea()
List {
Section {
MeowneyHeader(title: t("設定", "Settings")) {
EmptyView()
}
}
.listRowBackground(Color.clear)
.listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
Section {
HStack(spacing: 12) {
MeowneyLogoAvatar(size: 40)
VStack(alignment: .leading, spacing: 2) {
Text("Meowneys")
.font(.headline)
.foregroundStyle(Theme.text)
Text(t("雙貓理財伴侶", "Your two-cat finance companion"))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
Spacer()
}
.frame(minHeight: 44)
}
.listRowBackground(Theme.card)
Section(t("自動記帳", "Auto Logging")) {
Button {
showingShortcutSetup = true
} label: {
HStack(spacing: 10) {
Image(systemName: "bolt.fill")
    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
.font(.headline)
VStack(alignment: .leading, spacing: 2) {
Text(t("一鍵設定自動記帳捷徑", "One-tap auto-logging Shortcut setup"))
.font(.headline)
.lineLimit(2)
.fixedSize(horizontal: false, vertical: true)
Text(t("通知同錢包點卡自動入待確認，撳入去跟住設定", "Notifications and card taps auto-enter the pending queue"))
.font(.caption)
.lineLimit(2)
.fixedSize(horizontal: false, vertical: true)
}
Spacer()
Image(systemName: "chevron.right")
    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
.font(.caption)
}
.foregroundStyle(.white)
.frame(maxWidth: .infinity, alignment: .leading)
.padding(.vertical, 10)
.padding(.horizontal, 12)
.background(Theme.accentFill)
.clipShape(RoundedRectangle(cornerRadius: 12))
}
.buttonStyle(.plain)
Toggle(isOn: $walletBankPairing) {
    VStack(alignment: .leading, spacing: 4) {
        Label(t("10 秒智能合併", "10-second pairing"), systemImage: "rectangle.on.rectangle")
        Text(t("同一帳本嘅銀包同銀行通知，10 秒內同幣同額嘅支出會配成一筆。商戶名唔同都可能合併，連續同額付款請核對。", "Pair Wallet and bank expenses in the same ledger within 10 seconds if the currency and amount match. Check consecutive payments, even with different merchants."))
            .font(.footnote).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
    }
}
.accessibilityIdentifier("settings.walletBankPairing")
NavigationLink {
SmartCheckView()
} label: {
Label(t("智能查錯", "Smart Check"), systemImage: "checkmark.shield")
}
.accessibilityIdentifier("settings.smartCheck")
NavigationLink {
DailySummaryPage()
} label: {
Label(t("雙貓每日總結", "Daily cat summary"), systemImage: "sun.max.fill")
}
.accessibilityIdentifier("settings.dailySummary")
NavigationLink {
DailyWidgetGuide()
} label: {
Label(t("主畫面小工具 Widget", "Home Screen widget"), systemImage: "rectangle.grid.2x2")
}
.accessibilityIdentifier("settings.dailyWidget")
NavigationLink {
CaptureChecklistView()
} label: {
Label(t("捷徑設定核對", "Shortcut setup checklist"), systemImage: "checklist")
}
NavigationLink {
ImageCaptureView()
} label: {
Label(t("見圖入帳", "Scan image to log"), systemImage: "camera.viewfinder")
}
Button {
showingWarranties = true
} label: {
HStack {
Label(t("收據保養提醒", "Receipt warranties"), systemImage: "calendar.badge.clock")
Spacer()
Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.secondaryText)
}
}
.accessibilityIdentifier("settings.warranties")
NavigationLink {
ScrollView {
CardRepaymentReminderView()
.padding(16)
}
.background(Theme.background)
.navigationTitle(t("信用卡還款提醒", "Card repayment reminders"))
} label: {
Label(t("信用卡還款提醒", "Card repayment reminders"), systemImage: "creditcard.trianglebadge.exclamationmark")
}
NavigationLink {
PaymentCaptureView()
} label: {
Label(t("付款擷取", "Payment Capture"), systemImage: "creditcard.fill")
}
NavigationLink {
PendingTransactionsView(transactions: FeatureStore.inCurrentLedger(transactions))
} label: {
Label(t("待確認交易", "Pending transactions"), systemImage: "clock.badge.exclamationmark")
}
}
.listRowBackground(Theme.card)

Section(t("記帳", "Ledger")) {
NavigationLink {
CategoryListView()
} label: {
Label(t("分類", "Categories"), systemImage: "square.grid.2x2.fill")
}
if FeatureVisibilityPolicy.showsTagsEntry(tagsEnabled: featureTagsEnabled) {
NavigationLink {
TagsManagementView()
} label: {
Label(t("標籤", "Tags"), systemImage: "tag.fill")
}
}
if FeatureVisibilityPolicy.showsRecurringEntry(subscriptionsEnabled: featureSubscriptionsEnabled) {
NavigationLink {
RecurringRulesView()
} label: {
Label(t("定期交易", "Recurring transactions"), systemImage: "repeat.circle.fill")
}
}
Button {
showingAccounts = true
} label: {
Label(t("戶口分組", "Account groups"), systemImage: "wallet.pass.fill")
}
NavigationLink {
CurrencyView()
} label: {
Label(t("貨幣", "Currency"), systemImage: "dollarsign.arrow.circlepath")
}
}
.listRowBackground(Theme.card)

Section(t("顯示與功能", "Display & Features")) {
NavigationLink {
GeneralSettingsView()
} label: {
Label(t("一般", "General"), systemImage: "gearshape.fill")
}
NavigationLink {
FeatureSwitchesView()
} label: {
Label(t("功能開關", "Feature switches"), systemImage: "switch.2")
}
.accessibilityIdentifier("settings.featureSwitches")
NavigationLink {
AlertSettingsView()
} label: {
Label(t("預算提示", "Budget alerts"), systemImage: "bell.badge.fill")
}
NavigationLink {
AIPrivacyView()
} label: {
HStack(spacing: 10) {
Label(t("AI 及私隱", "AI & Privacy"), systemImage: "lock.shield.fill")
Spacer()
if !pinGate.unlocked {
GeminiLockedBadge(text: t("未解鎖 Gemini", "Gemini locked"))
}
}
.frame(minHeight: 44)
}
}
.listRowBackground(Theme.card)


Section(t("資料", "Data")) {
NavigationLink {
BackupView()
} label: {
Label(t("備份與還原", "Backup & restore"), systemImage: "externaldrive.fill")
}
NavigationLink {
StatementImportView()
} label: {
Label(t("從其他 App 匯入", "Import from other apps"), systemImage: "square.and.arrow.down")
}
NavigationLink {
TrashView()
} label: {
Label(t("垃圾桶", "Trash"), systemImage: "trash")
}
NavigationLink {
ResetDataView()
} label: {
Label(t("重置／清空資料", "Reset / clear data"), systemImage: "arrow.counterclockwise.circle.fill")
.foregroundStyle(.red)
}
.accessibilityIdentifier("resetDataEntry")
Text(t("刪咗嘅待確認交易會喺垃圾桶只保留 3 日，3 日內可以還原，過期自動永久刪除。", "Deleted pending transactions stay in Trash for 3 days and can be restored within that time."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
.lineLimit(3)
.fixedSize(horizontal: false, vertical: true)
Picker(t("匯出範圍", "Export range"), selection: $exportRange) {
ForEach(CSVExportRange.allCases) { range in
Text(range.label).tag(range)
}
}
if exportRange == .custom {
DatePicker(t("由", "From"), selection: $customExportStart, displayedComponents: .date)
DatePicker(t("至", "To"), selection: $customExportEnd, displayedComponents: .date)
if Calendar.current.startOfDay(for: customExportStart) > Calendar.current.startOfDay(for: customExportEnd) {
Text(t("「由」日期遲過「至」日期，呢個範圍冇交易可以匯出。", "The From date is after the To date, so this range has nothing to export."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
}
}
if let exportURL = exportURL {
ShareLink(item: exportURL) {
Label(t("分享 CSV", "Share CSV"), systemImage: "square.and.arrow.up")
}
} else {
Button {
exportURL = makeCSVFile(transactions: exportFilteredTransactions)
} label: {
Label(t("匯出 CSV（\(exportFilteredTransactions.count) 筆）", "Export CSV (\(exportFilteredTransactions.count) transactions)"), systemImage: "square.and.arrow.up")
}
.disabled(transactions.isEmpty || exportFilteredTransactions.isEmpty)
}
DisclosureGroup(t("匯出預覽（共 \(exportFilteredTransactions.count) 筆）", "Export preview (\(exportFilteredTransactions.count) transactions)"), isExpanded: $showExportPreview) {
Text(t("預覽：共 \(exportFilteredTransactions.count) 筆交易。", "Preview: \(exportFilteredTransactions.count) transactions in total."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
.lineLimit(2)
.fixedSize(horizontal: false, vertical: true)
ForEach(Array(exportTopCategories.enumerated()), id: \.offset) { pair in
Text(t("分類第 \(pair.offset + 1) 名：\(DisplayNames.localized(pair.element.name))（\(pair.element.count) 筆）", "Category #\(pair.offset + 1): \(DisplayNames.localized(pair.element.name)) (\(pair.element.count))"))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
.lineLimit(2)
.fixedSize(horizontal: false, vertical: true)
}
ForEach(Array(exportTopAccounts.enumerated()), id: \.offset) { pair in
Text(t("付款方式第 \(pair.offset + 1) 名：\(DisplayNames.localized(pair.element.name))（\(pair.element.count) 筆）", "Payment method #\(pair.offset + 1): \(DisplayNames.localized(pair.element.name)) (\(pair.element.count))"))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
.lineLimit(2)
.fixedSize(horizontal: false, vertical: true)
}
Text(t("共 \(transactions.count) 筆交易（包括待確認，唔包垃圾桶；CSV 包全部帳本，帳本欄有寫明）。帳目資料儲喺部機，建議定期匯出 CSV 備份。", "\(transactions.count) transactions in total (including pending, excluding Trash; the CSV covers all ledgers — see the ledger column). Your ledger is stored on this device — export a CSV backup regularly."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
.lineLimit(3)
.fixedSize(horizontal: false, vertical: true)
}
}
.listRowBackground(Theme.card)

Section(t("全部功能", "All Features")) {
NavigationLink {
FeatureCenterView()
} label: {
Label(t("功能中心（OCR/語音/AI/備份/共享等）", "Feature Centre (OCR / Voice / AI / Backup / Sharing)"), systemImage: "square.grid.3x3.fill")
}
}
.listRowBackground(Theme.card)

Section(t("許願意見區", "Wishlist & Feedback")) {
Text(t("公開收集：所有人睇到。唔好填個人資料、卡號、結餘或交易截圖。", "Public: everyone can see submissions. Do not include personal data, card numbers, balances, or transaction screenshots."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
.fixedSize(horizontal: false, vertical: true)
NavigationLink {
WishlistView()
} label: {
Label(t("提許願／睇意見", "Make a wish / view feedback"), systemImage: "sparkles")
}
.accessibilityIdentifier("wishlistEntry")
}
.listRowBackground(Theme.card)

Section(t("關於", "About")) {
HStack {
Text(t("版本", "Version"))
.lineLimit(1)
Spacer()
Text("Meowneys " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "4.1.11"))
.foregroundStyle(Theme.secondaryText)
.lineLimit(1)
.minimumScaleFactor(0.8)
}
Text(t("Meowneys：銀行訊息經 iOS 捷徑自動化入待確認隊列，你撳 ✓ 先正式入帳。帳目資料儲喺你部 iPhone；只有你主動用 Gemini、許願等連網功能嗰陣，先會傳送該功能需要嘅資料。", "Meowneys: bank messages enter the pending queue via iOS Shortcut automations — tap ✓ to confirm them into your ledger. Your ledger is stored on your iPhone; data is only sent when you choose to use online features such as Gemini or Wishlist, and only what that feature needs."))
.font(.caption)
.foregroundStyle(Theme.secondaryText)
// Overnight round12：私隱文案加長咗，唔好 lineLimit 截斷英文版。
.fixedSize(horizontal: false, vertical: true)
}
.listRowBackground(Theme.card)
}
.listStyle(.insetGrouped)
.scrollContentBackground(.hidden)
// Round13：iPad 設定列表封頂置中。
.readableContentWidth()
}
.navigationTitle("")
.toolbar(.hidden, for: .navigationBar)
.navigationDestination(isPresented: $showingWarranties) {
WarrantyListView()
}
.onChange(of: warrantyOpenAt, initial: true) { _, time in
guard time > 0 else { return }
warrantyOpenAt = 0
if DeepLinkPolicy.isFresh(storedAt: time) { showingWarranties = true }
}
.onAppear {
pinGate.refresh()
// Round23：交易編輯（金額／商戶改咗但筆數冇變）唔會觸發
// onChange(count)，舊 CSV 會俾人分享出去。返入設定頁就
// 失效已產生嘅匯出檔，迫重新產生先分享到最新內容。
exportURL = nil
}
.sheet(isPresented: $showingShortcutSetup) {
ShortcutSetupView()
.meowneysAppearance() // Overnight round35：跟外觀設定
}
.sheet(isPresented: $showingAccounts) {
AccountsView(showsCloseButton: true)
.meowneysAppearance() // Overnight round35：跟外觀設定
}
.onChange(of: transactions.count) { _, _ in
exportURL = nil
}
// Round8：改匯出範圍／自訂日期都要失效舊檔，唔好分享咗舊範圍嘅 CSV。
.onChange(of: exportRange) { _, _ in
exportURL = nil
}
.onChange(of: customExportStart) { _, _ in
exportURL = nil
}
.onChange(of: customExportEnd) { _, _ in
exportURL = nil
}
}
}

private var exportFilteredTransactions: [LedgerTransaction] {
CSVExporter.filtered(transactions, range: exportRange,
customStart: customExportStart, customEnd: customExportEnd)
}

private struct ExportTopItem {
var name: String
var count: Int
}

private var exportTopCategories: [ExportTopItem] {
CSVExporter.topCategories(exportFilteredTransactions)
.map { ExportTopItem(name: $0.name, count: $0.count) }
}

private var exportTopAccounts: [ExportTopItem] {
CSVExporter.topAccounts(exportFilteredTransactions)
.map { ExportTopItem(name: $0.name, count: $0.count) }
}

private func makeCSVFile(transactions: [LedgerTransaction]) -> URL? {
let url = FileManager.default.temporaryDirectory
.appendingPathComponent("auto-ledger-transactions.csv")
do {
try Data(CSVExporter.csvText(transactions: transactions).utf8).write(to: url, options: [.atomic, .completeFileProtection])
return url
} catch {
return nil
}
}
}

// MARK: - 分類列表

struct CategoryPaletteOption {
    var name: String
    var hex: String
}

enum CategoryEditorPalette {
    static let emojis = ["🍜", "🚇", "🛒", "🛍️", "🎬", "💊", "🏠", "📚", "👔", "💄", "🎁", "✈️", "🐶", "⚽", "🎮", "💰"]
    static var colors: [CategoryPaletteOption] {
        [
            CategoryPaletteOption(name: AppLanguage.text("綠色", "Green"), hex: "2ED573"),
            CategoryPaletteOption(name: AppLanguage.text("紅色", "Red"), hex: "FF4757"),
            CategoryPaletteOption(name: AppLanguage.text("藍色", "Blue"), hex: "1E90FF"),
            CategoryPaletteOption(name: AppLanguage.text("橙色", "Orange"), hex: "FFA502"),
            CategoryPaletteOption(name: AppLanguage.text("紫色", "Purple"), hex: "A55EEA"),
            CategoryPaletteOption(name: AppLanguage.text("粉紅", "Pink"), hex: "FF6B81"),
            CategoryPaletteOption(name: AppLanguage.text("黃色", "Yellow"), hex: "FFD32A"),
            CategoryPaletteOption(name: AppLanguage.text("青色", "Teal"), hex: "2BCBBA"),
            CategoryPaletteOption(name: AppLanguage.text("灰色", "Grey"), hex: "8395A7")
        ]
    }
}

/// Overnight round35：分類儲存守衛（純邏輯，兩個分類頁共用）。
/// 以前改名撞現有分類名會靜靜雞刪走嗰個分類、交易合併埋
/// 一齊；改內置分類名會變成一個新自訂分類，內置分類圖示
/// 覆寫消失、交易仲指住舊名，同「改名」講法唔符。
enum CategorySavePolicy {
    enum Decision: Equatable {
        case allow
        case duplicateName
        case builtInRename
    }

    static func decision(oldName: String?,
                         savedName: String,
                         existingNames: [String],
                         builtInNames: Set<String>) -> Decision {
        if let oldName, builtInNames.contains(oldName), savedName != oldName {
            return .builtInRename
        }
        // 改緊嗰個本身唔算重名（改圖示／顏色照存）。
        let isDuplicate = existingNames.contains {
            $0 != oldName && LedgerSearch.equal($0, savedName)
        }
        return isDuplicate ? .duplicateName : .allow
    }
}

struct CustomCategoryEditor: View {
    var onSave: (CustomCategory) -> Void
    /// 內置分類只可以換圖示／顏色，名稱鎖定（見 CategorySavePolicy）。
    var nameLocked: Bool = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }
    @State private var name: String
    @State private var icon: String
    @State private var colorHex: String
    // v4.1.8：自訂圖示輸入——打 emoji 或文字，攞第一個字元（grapheme cluster）做圖示；
    // 空就用返而家揀緊嘅圖示。
    @State private var customIconText = ""

    private var effectiveIcon: String {
        let trimmed = customIconText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first {
            return String(first)
        }
        return icon.isEmpty ? "🏷️" : icon
    }

    init(initialName: String, initialIcon: String, initialColorHex: String, nameLocked: Bool = false, onSave: @escaping (CustomCategory) -> Void) {
        self.onSave = onSave
        self.nameLocked = nameLocked
        _name = State(initialValue: initialName)
        _icon = State(initialValue: initialIcon)
        _colorHex = State(initialValue: initialColorHex)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                MeowneyHeader(title: t("編輯分類", "Edit category"), showBack: true, onBack: { dismiss() }) {
                    Button(t("儲存", "Save")) {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        if !trimmed.isEmpty {
                            onSave(CustomCategory(name: trimmed, icon: effectiveIcon, colorHex: colorHex))
                            dismiss()
                        }
                    }
                    .font(.headline)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                Form {
                    Section(t("名稱", "Name")) {
                        TextField(t("分類名", "Category name"), text: $name)
                            .disabled(nameLocked)
                        if nameLocked {
                            Text(t("內置分類唔可以改名，只可以換圖示同顏色。想要自己嘅名，可以新增自訂分類。", "Built-in categories can't be renamed — only their icon and colour can change. Add a custom category if you want your own name."))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section(t("自訂圖示（打 emoji 或文字，攞第一個字）", "Custom icon (type an emoji or text — first character is used)")) {
                        TextField(t("例如 🍜 或者 食", "e.g. 🍜 or a letter"), text: $customIconText)
                            .font(.title3)
                            .frame(minHeight: 44)
                        Text(t("打咗嘢就用第一個字做圖示；留空就用下面揀嘅圖示。儲存後全 App 用呢個圖示。", "If you type something, its first character becomes the icon. Leave it empty to use the icon picked below. After saving, the whole app uses this icon."))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Theme.card)
                    Section(t("圖示（撳一個 emoji）", "Icon (tap an emoji)")) {
                        // Round13：固定 8 欄喺 375pt 闊每格得 ~38pt，撳位
                        // 細過 44pt，AX 字級 emoji 仲會凸出。改 adaptive，
                        // 每格最少 44pt，窄屏自動變少欄。
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                            ForEach(CategoryEditorPalette.emojis, id: \.self) { emoji in
                                Button {
                                    icon = emoji
                                    customIconText = ""
                                } label: {
                                    Text(emoji)
                                        .font(.title2)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .padding(.vertical, 6)
                                        .background(effectiveIcon == emoji ? Theme.accent.opacity(0.3) : Theme.cardLight)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(t("圖示 \(emoji)", "Icon \(emoji)"))
                                .accessibilityAddTraits(effectiveIcon == emoji ? [.isButton, .isSelected] : [.isButton])
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section(t("顏色", "Colour")) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                            ForEach(CategoryEditorPalette.colors, id: \.hex) { option in
                                Button {
                                    colorHex = option.hex
                                } label: {
                                    VStack(spacing: 4) {
                                        Circle()
                                            .fill(Color(hex: option.hex))
                                            .frame(width: 36, height: 36)
                                            .overlay(
                                                Circle()
                                                    .stroke(colorHex == option.hex ? Color.white : Color.clear, lineWidth: 3)
                                            )
                                        Text(option.name)
                                            .font(.caption)
                                            .foregroundStyle(Theme.text)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(colorHex == option.hex ? Theme.cardLight : Color.clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(colorHex == option.hex ? [.isButton, .isSelected] : [.isButton])
                            }
                        }
                        Text(t("顏色係分類圖示嘅顏色，唔係文字顏色。", "This is the colour of the category icon, not the text colour."))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Theme.card)
                    Section(t("即時預覽", "Live preview")) {
                        HStack(spacing: 12) {
                            Text(effectiveIcon)
                                .font(.largeTitle)
                                .frame(minWidth: 44, minHeight: 44)
                                .background(Color(hex: colorHex).opacity(0.16))
                                .clipShape(Circle())
                            Circle()
                                .fill(Color(hex: colorHex))
                                .frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name.isEmpty ? t("分類名", "Category name") : name)
                                    .foregroundStyle(Theme.text)
                                Text(t("儲存後全 App 用呢個圖示", "After saving, the whole app uses this icon"))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section {
                        Button(t("儲存", "Save")) {
                            let trimmed = name.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty {
                                onSave(CustomCategory(name: trimmed, icon: effectiveIcon, colorHex: colorHex))
                                dismiss()
                            }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .listRowBackground(Theme.card)
                }
                .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

struct CategoryListView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var overrides: [CustomCategory] = []
    @State private var showingEditor = false
    @State private var editingOldName: String? = nil
    @State private var editingName = ""
    @State private var editingIcon = "🏷️"
    @State private var editingColorHex = "2ED573"
    @State private var saveError: String? = nil

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var customOnly: [CustomCategory] {
        let builtInNames = Set(ExpenseCategory.allCases.map { $0.rawValue })
        return overrides.filter { !builtInNames.contains($0.name) }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            List {
                Section(t("內置分類（撳入去換圖示、改顏色）", "Built-in categories (tap to change icon or colour)")) {
                    ForEach(ExpenseCategory.allCases) { category in
                        Button {
                            openEditor(oldName: category.rawValue, name: category.rawValue, icon: FeatureStore.customOverride(for: category)?.icon ?? "🏷️", colorHex: FeatureStore.customOverride(for: category)?.colorHex ?? "2ED573")
                        } label: {
                            HStack(spacing: 12) {
                                if let override = FeatureStore.customOverride(for: category) {
                                    Text(override.icon)
                                        .font(.title2)
                                        .frame(width: 34, height: 34)
                                        .background(Color(hex: override.colorHex).opacity(0.16))
                                        .clipShape(Circle())
                                } else {
                                    Image(systemName: category.systemImageName)
                                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                        .foregroundStyle(Theme.categoryColor(category))
                                        .frame(width: 34, height: 34)
                                        .background(Theme.categoryColor(category).opacity(0.16))
                                        .clipShape(Circle())
                                }
                                Text(category.localizedLabel)
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.card)
                    }
                }
                Section(t("自訂分類", "Custom categories")) {
                    if customOnly.isEmpty {
                        Text(t("未有自訂分類。", "No custom categories yet."))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(customOnly) { category in
                        Button {
                            openEditor(oldName: category.name, name: category.name, icon: category.icon, colorHex: category.colorHex)
                        } label: {
                            HStack(spacing: 12) {
                                Text(category.icon)
                                    .font(.title2)
                                    .frame(width: 34, height: 34)
                                    .background(Color(hex: category.colorHex).opacity(0.16))
                                    .clipShape(Circle())
                                Text(DisplayNames.localized(category.name))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.card)
                    }
                    .onDelete { offsets in
                        var updated = FeatureStore.customCategories
                        for index in offsets {
                            updated.removeAll { $0.name == customOnly[index].name }
                        }
                        FeatureStore.customCategories = updated
                        overrides = updated
                    }
                }
                Section {
                    Button(t("新增自訂分類", "Add custom category")) {
                        openEditor(oldName: nil, name: "", icon: "🏷️", colorHex: "2ED573")
                    }
                    .foregroundStyle(Theme.accent)
                    // GH346：掣喺長 List 底，identifier 直接查 frame
                    // 決定碌向，唔使三種 query scan 猜位置。
                    .accessibilityIdentifier("addCustomCategoryButton")
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(t("分類", "Categories"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingEditor) {
            CustomCategoryEditor(
                initialName: editingName,
                initialIcon: editingIcon,
                initialColorHex: editingColorHex,
                nameLocked: editingOldName.map { ExpenseCategory(rawValue: $0) != nil } ?? false
            ) { saved in
                saveEdited(saved)
            }
            .meowneysAppearance() // Overnight round35：跟外觀設定
        }
        .alert(t("儲存唔到", "Couldn't save"), isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button(t("好", "OK"), role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
        .onAppear {
            overrides = FeatureStore.customCategories
        }
    }

    private func openEditor(oldName: String?, name: String, icon: String, colorHex: String) {
        editingOldName = oldName
        editingName = name
        editingIcon = icon
        editingColorHex = colorHex
        showingEditor = true
    }

    private func saveEdited(_ saved: CustomCategory) {
        // Overnight round35：重名／內置改名先擋，唔好靜靜雞
        // 合併分類或者整唔見內置圖示覆寫（見 CategorySavePolicy）。
        let previous = FeatureStore.customCategories
        switch CategorySavePolicy.decision(
            oldName: editingOldName,
            savedName: saved.name,
            existingNames: previous.map(\.name),
            builtInNames: Set(ExpenseCategory.allCases.map(\.rawValue))) {
        case .duplicateName:
            saveError = t("已經有一個叫「\(saved.name)」嘅分類，請改另一個名。", "A category named \"\(saved.name)\" already exists. Please choose another name.")
            return
        case .builtInRename:
            saveError = t("內置分類唔可以改名，只可以換圖示同顏色。", "Built-in categories can't be renamed — only their icon and colour can change.")
            return
        case .allow:
            break
        }
        var updated = previous
        if let oldName = editingOldName {
            updated.removeAll { $0.name == oldName }
        }
        updated.removeAll { $0.name == saved.name }
        updated.append(saved)
        FeatureStore.customCategories = updated
        overrides = updated
        if let oldName = editingOldName, oldName != saved.name,
           ExpenseCategory(rawValue: oldName) == nil,
           !FeatureStore.renameCustomCategory(from: oldName, to: saved.name, context: modelContext) {
            // Overnight round35：同 FeatureViews 版本一致，交易
            // 改名儲存失敗要還原分類清單＋出訊息——以前呢度
            // 唔理回傳值，清單改咗名、交易仲係舊名，兩邊分叉。
            FeatureStore.customCategories = previous
            overrides = previous
            saveError = UserFacingError.message(.save, code: appLanguage)
        }
    }
}

// MARK: - 設定指南

struct SetupGuideView: View {
@AppStorage("appLanguage") private var appLanguage = "system"

private func t(_ zh: String, _ en: String) -> String {
AppLanguage.text(zh, en, code: appLanguage)
}

var body: some View {
ZStack {
Theme.background.ignoresSafeArea()
List {
Section(t("設定自動記帳（做一次就得）", "Set up auto-logging (one-time setup)")) {
step(1, t("開 iPhone 內置「捷徑」app。iOS 27：去「資料庫 → 自動化」撳「＋」（見到「描述捷徑」畫面就撳「編輯」）；iOS 26 或之前：去底部「自動化」分頁撳右上角「＋」。", "Open the built-in Shortcuts app. On iOS 27 go to \"Library → Automation\" and tap \"+\" (tap \"Edit\" if you see the \"Describe a Shortcut\" screen); on iOS 26 or earlier go to the \"Automation\" tab at the bottom and tap \"+\" at the top right."))
step(2, t("揀「訊息」觸發（iOS 27 要先喺編輯畫面撳「自動化」，先見到觸發清單）。", "Choose the \"Messages\" trigger (on iOS 27, tap \"Automation\" in the editor first to see the trigger list)."))
step(3, t("寄件人揀你銀行發訊息嘅號碼／名稱；或者喺「訊息包含」填一個交易訊息先有嘅字眼，例如「簽賬」或者卡尾號。", "For sender, pick the number / name your bank sends messages from; or under \"Message contains\", enter a word that only appears in transaction messages, e.g. \"簽賬\" or the card's last 4 digits."))
step(4, t("唔好要佢問先執行：iOS 27 撳觸發步驟右邊箭咀，關「執行前確認」（Confirm Before Run），再撳 ⓘ →「私隱」開「鎖定時允許執行」（Allow Running When Locked）；iOS 26 或之前揀「立即執行」，唔好揀「執行前詢問」。", "Don't make it ask first: on iOS 27 tap the arrow beside the trigger step and turn off \"Confirm Before Run\", then tap ⓘ → \"Privacy\" and turn on \"Allow Running When Locked\"; on iOS 26 or earlier choose \"Run Immediately\", not \"Ask Before Running\"."))
step(5, t("加動作：iOS 27 直接喺觸發步驟下面搜尋並加入本 app 嘅「匯入銀行訊息」動作；iOS 26 或之前撳「下一步」→「新增空白捷徑」再加。", "Add the action: on iOS 27 search below the trigger step and add this app's \"Import Bank Message\" action; on iOS 26 or earlier tap \"Next\" → \"New Blank Automation\" first, then add it."))
step(6, t("撳動作入面嘅「訊息內容」欄位，揀「捷徑輸入」（Shortcut Input）。呢步最重要，唔揀就冇訊息內容傳入。「寄件人」欄位如果有寄件人變數可以接埋（幫手認戶口），冇就留空，唔好填自己電話號碼。", "Tap the action's \"Message Content\" field and choose \"Shortcut Input\". This step matters most — without it, no message content is passed in. If a sender variable is available, connect it to the \"Sender\" field too (it helps identify the account); otherwise leave it blank — don't type your own phone number."))
step(7, t("完成儲存。之後每次收到符合條件嘅銀行訊息，就會自動入「待確認交易」，你撳 ✓ 先正式入帳。", "Save it. From then on, every matching bank message goes into Pending Transactions automatically, and you tap ✓ to confirm it into your ledger."))
}
.listRowBackground(Theme.card)

Section(t("要留意", "Things to note")) {
Label(t("只會處理設定好之後新收到嘅訊息，舊訊息唔會自動補入。", "Only messages received after setup are processed — older messages are not imported retroactively."), systemImage: "clock.arrow.circlepath")
Label(t("銀行 app 嘅 push 通知唔等於 SMS，呢個自動化只睇到「訊息」app 入面嘅訊息。", "A bank app's push notifications are not SMS — this automation only sees messages in the Messages app."), systemImage: "bell.slash")
Label(t("驗證碼同推廣訊息會被忽略；自動匯入嘅交易會先入待確認隊列。", "Verification codes and promotional messages are ignored; auto-imported transactions go to the pending queue first."), systemImage: "checkmark.shield")
Label(t("銀包同銀行通知可能重複。可喺「設定 → 自動記帳」開啟「10 秒智能合併」。同額但唔同商戶亦可能配對，請核對。只用一個來源可以減少誤配。", "Wallet and bank alerts can overlap. Enable 10-second pairing in Settings → Auto Logging if needed. Check same-price purchases at different merchants, or use one source to reduce false matches."), systemImage: "exclamationmark.triangle.fill")
Label(t("銀行訊息原文只儲喺你部 iPhone，自動記帳本身唔會上傳去任何伺服器（AI 自動分類開咗兼解鎖 Gemini 嗰陣，只會傳商戶名去建議分類）。", "The original bank messages stay on your iPhone — auto-logging itself uploads nothing to any server. (With AI auto-classification on and Gemini unlocked, only the merchant name is sent to suggest a category.)"), systemImage: "lock.fill")
}
.listRowBackground(Theme.card)

Section(t("測試方法", "How to test")) {
Text(t("去「設定 → 貼上訊息測試匯入」，貼一條銀行訊息（記得遮住卡號同結餘先好分享俾人睇），即刻知 parser 啱唔啱。", "Go to \"Settings → Paste message to test import\", paste a bank message (remember to hide card numbers and balances before sharing it with anyone), and you'll see right away whether the parser reads it correctly."))
}
.listRowBackground(Theme.card)
}
.listStyle(.insetGrouped)
.scrollContentBackground(.hidden)
}
.navigationTitle(t("設定指南", "Setup guide"))
.navigationBarTitleDisplayMode(.inline)
}

private func step(_ number: Int, _ text: String) -> some View {
HStack(alignment:.top, spacing: 12) {
Text("\(number)")
.font(.headline)
.foregroundStyle(.white)
.frame(width: 26, height: 26)
.background(Theme.accentFill)
.clipShape(Circle())
Text(text)
.foregroundStyle(Theme.text)
}
.padding(.vertical, 2)
}
}

// MARK: - 貼上訊息測試匯入

struct PasteTestView: View {
@AppStorage("appLanguage") private var appLanguage = "system"
@State private var messageText = ""
@State private var senderText = ""
@State private var resultText: String? = nil

private func t(_ zh: String, _ en: String) -> String {
AppLanguage.text(zh, en, code: appLanguage)
}

private struct SampleMessage: Identifiable {
var title: String
var message: String
var id: String { title}
}

private let samples: [SampleMessage] = [
SampleMessage(title: AppLanguage.text("超市簽賬（合成）", "Supermarket spend (sample)"), message: "閣下信用卡(尾1234)於百佳簽賬 HKD 342.50，結餘 HKD 12,345.67"),
SampleMessage(title: AppLanguage.text("薪金入賬（合成）", "Salary received (sample)"), message: "閣下戶口已存入薪金 HKD 25,000.00，結餘 HKD 40,000.00"),
SampleMessage(title: AppLanguage.text("港鐵扣賬（合成）", "MTR deduction (sample)"), message: "八達通於港鐵站扣賬 HK$12.50"),
SampleMessage(title: AppLanguage.text("驗證碼（應忽略）", "Verification code (should be ignored)"), message: "你的一次性密碼是 123456，切勿向任何人透露。")
]

var body: some View {
ZStack {
Theme.background.ignoresSafeArea()
Form {
Section(t("貼上銀行訊息測試", "Paste a bank message to test")) {
Text(t("唔使等真 SMS，而家就可以貼一條訊息入嚟。匯入後會去「待確認交易」隊列。", "No need to wait for a real SMS — paste a message here now. Imported items go to the pending queue."))
.font(.footnote)
.foregroundStyle(Theme.secondaryText)
// v4.1.6 D2：解析只喺用戶撳「匯入呢條訊息」嗰陣跑一次 importPastedMessage()。
// 呢個 view 入面冇任何打字期間觸發解析嘅路徑：TextEditor / TextField 冇
// onChange 解析、冇 onSubmit 解析，範例掣只係填文字唔解析。
// 下面嘅 onChange 只係打字嗰陣清空舊 resultText，等舊結果唔會令人誤會係新解析。
TextEditor(text: $messageText)
.scrollContentBackground(.hidden)
.frame(minHeight: 110)
.onChange(of: messageText) { _, _ in
resultText = nil
}
TextField(t("寄件人（可選）", "Sender (optional)"), text: $senderText)
Button(t("匯入呢條訊息", "Import this message")) {
importPastedMessage()
}
.disabled(messageText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
if let resultText = resultText {
Text(resultText)
.font(.footnote)
.foregroundStyle(Theme.accent)
}
}
.listRowBackground(Theme.card)

Section(t("合成範例（撳一下填入）", "Sample messages (tap to fill in)")) {
ForEach(samples) { sample in
Button(sample.title) {
messageText = sample.message
resultText = nil
}
}
}
.listRowBackground(Theme.card)
}
.scrollContentBackground(.hidden)
}
.navigationTitle(t("匯入測試", "Import test"))
.navigationBarTitleDisplayMode(.inline)
}

private func importPastedMessage() {
let message = messageText
let sender = senderText.trimmingCharacters(in:.whitespacesAndNewlines)
Task { @MainActor in
let outcome = TransactionImporter.importMessage(
message,
sender: sender.isEmpty ? nil : sender,
source:.pasteTest
)
resultText = outcome.dialogText
}
}
}

// MARK: - 一鍵設定自動記帳捷徑

struct ShortcutSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var openFailed = false
    @State private var showShortcutMissing = false

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                List {
                    Section {
                        if let shortcutURL = ShortcutFileHelper.bundledShortcutURL() {
                            ShareLink(item: shortcutURL) {
                                HStack(spacing: 10) {
                                    Image(systemName: "square.and.arrow.down.fill")
                                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                        .font(.headline)
                                    Text(t("加入完整版捷徑（一撳加入）", "Add the full Shortcut (one tap)"))
                                        .font(.headline)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                        .font(.caption)
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 12)
                                .background(Theme.accentFill)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                showShortcutMissing = true
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "square.and.arrow.down.fill")
                                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                        .font(.headline)
                                    Text(t("加入完整版捷徑（一撳加入）", "Add the full Shortcut (one tap)"))
                                        .font(.headline)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                        .font(.caption)
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 12)
                                .background(Theme.accentFill)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                        if showShortcutMissing {
                            Text(t("捷徑檔案未包含喺呢個版本，請去對話下載。", "The Shortcut file isn't included in this build — please download it from the chat."))
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section {
                        Button {
                            openShortcutsApp()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bolt.fill")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .font(.headline)
                                Text(t("開啟捷徑 App 建立自動化", "Open the Shortcuts app to create automations"))
                                    .font(.headline)
                                Spacer()
                                Image(systemName: "arrow.up.forward.app")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 12)
                            .background(Theme.accentFill)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        if openFailed {
                            Text(t("開唔到捷徑 App，請自己去主畫面開「捷徑」，再跟下面步驟做。", "Couldn't open the Shortcuts app. Please open \"Shortcuts\" from your Home Screen and follow the steps below."))
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Text(t("iOS 唔俾其他 app 直接幫你建立自動化，所以要喺捷徑 App 入面撳幾下。設定一次就得，之後交易會自動入「待確認」，你撳 ✓ 先正式入帳。", "iOS doesn't let other apps create automations directly, so you'll need a few taps in the Shortcuts app. It's a one-time setup — afterwards transactions enter the pending queue automatically, and you tap ✓ to confirm them into your ledger."))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .listRowBackground(Theme.card)

                    Section(t("圖文教學（跟住紅圈撳）", "Picture guide (follow the red circles)")) {
                        Text(t("先撳上面「加入完整版捷徑」，錢包點卡同銀行通知兩個觸發已經預設好，唔使自己加。跟住下面六格圖逐格做就得。（圖中文字係中文，英文步驟寫喺每格下面。）", "First tap \"Add the full Shortcut\" above — the wallet-tap and bank-notification triggers are already set up inside it. Then follow the six pictures below. (Picture text is Chinese; English steps are written under each picture.)"))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                        guideImage(1, t("長按 Meowneys，撳「編輯」入去設定。", "Long-press Meowneys, then tap Edit."))
                        guideImage(2, t("兩個觸發已預設好，撳紅圈逐個展開。", "Both triggers are pre-set — tap the red circles to expand each one."))
                        guideImage(3, t("展開「點一下任何卡」。", "Expand \"Tap any card\"."))
                        guideImage(4, t("「已啟用」開到綠色，「通知」保持關閉。", "Turn Enabled on (green); keep Notify off."))
                        guideImage(5, t("通知觸發一樣咁開：已啟用開、通知關。", "Do the same for the notification trigger: Enabled on, Notify off."))
                        guideImage(6, t("去自動化清單，Meowneys 兩行都係綠色就完成。", "In the Automation list, both Meowneys rows green means done."))
                    }
                    .listRowBackground(Theme.card)

                    Section(t("手動設定（後備）一：通知（AlipayHK／Mox／WeChat 等）", "Manual setup (fallback) 1: Notifications (AlipayHK / Mox / WeChat etc.)")) {
                        stepRow(1, t("開「捷徑」。iOS 27：去「資料庫 → 自動化」撳「＋」（見到「描述捷徑」畫面就撳「編輯」）；iOS 26 或之前：底部「自動化」→ 右上角「＋」。", "Open \"Shortcuts\". On iOS 27 go to \"Library → Automation\" and tap \"+\" (tap \"Edit\" if you see the \"Describe a Shortcut\" screen); on iOS 26 or earlier use \"Automation\" at the bottom → \"+\" at the top right."))
                        stepRow(2, t("揀「通知」（如果搵唔到，代表你部機 iOS 版本未有呢個觸發，改用下面錢包點卡或者訊息自動化）。", "Choose \"Notifications\" (if you can't find it, your iOS version doesn't have this trigger — use the wallet card-tap or Messages automation below instead)."))
                        stepRow(3, t("App 預選名單：AlipayHK、WeChat、PayMe、八達通、支付寶、銀包、Mox、ZA Bank、HSBC、恒生、BOCHK、渣打、DBS、訊息、拼多多、淘寶。你冇裝嘅 app 唔使理，唔會觸發，亦唔影響其他 app。可以再加標題／內文包含「付款」或者「簽賬」嘅篩選，篩走推廣通知。", "Pre-selected apps: AlipayHK, WeChat, PayMe, Octopus, Alipay, Wallet, Mox, ZA Bank, HSBC, Hang Seng, BOCHK, Standard Chartered, DBS, Messages, Pinduoduo, Taobao. Apps you haven't installed can be ignored — they won't trigger and won't affect other apps. You can also add a title/body filter containing \"付款\" or \"簽賬\" to weed out promo notifications."))
                        stepRow(4, t("唔好要佢問先執行：iOS 27 撳觸發步驟右邊箭咀，關「執行前確認」（Confirm Before Run），再撳 ⓘ →「私隱」開「鎖定時允許執行」（Allow Running When Locked）；iOS 26 或之前揀「立即執行」，唔好揀「執行前詢問」。", "Don't make it ask first: on iOS 27 tap the arrow beside the trigger step and turn off \"Confirm Before Run\", then tap ⓘ → \"Privacy\" and turn on \"Allow Running When Locked\"; on iOS 26 or earlier choose \"Run Immediately\", not \"Ask Before Running\"."))
                        stepRow(5, t("加動作：iOS 27 直接喺觸發步驟下面搜尋「記錄交易」，加入本 app 嘅「記錄交易」動作；iOS 26 或之前撳「下一步」→「新增空白捷徑」再加。", "Add the action: on iOS 27 search below the trigger step for \"Record Transaction\" and add this app's action; on iOS 26 or earlier tap \"Next\" → \"New Blank Automation\" first, then add it."))
                        stepRow(6, t("接欄位：「Body」→ 揀「內文」（必須，金額同商戶喺入面解析）；「Title」→「標題」、「Subtitle」→「副標題」、「App」→「App 名稱」建議接埋，幫手認商戶同戶口。「金額／商戶／卡或票證／名稱／日期」留空——接錯變數（例如金額接咗結餘）會同內文唔一致，嗰筆會標「請核對」。", "Connect the fields: \"Body\" → \"Body\" (required — amount and merchant are parsed from it); \"Title\" → \"Title\", \"Subtitle\" → \"Subtitle\" and \"App\" → \"App name\" are recommended, as they help identify the merchant and account. Leave \"Amount / Merchant / Card / Name / Date\" blank — connecting the wrong variable (e.g. the balance as the amount) disagrees with the body text and flags that transaction \"Please check\"."))
                        stepRow(7, t("完成儲存。之後嗰個 app 一出交易通知，就會自動入待確認隊列。", "Save it. From then on, whenever that app shows a transaction notification, it goes into the pending queue automatically."))
                    }
                    .listRowBackground(Theme.card)

                    Section(t("手動設定（後備）二：錢包點卡（八達通／Apple Pay）", "Manual setup (fallback) 2: Wallet card tap (Octopus / Apple Pay)")) {
                        stepRow(1, t("開「捷徑」。iOS 27：去「資料庫 → 自動化」撳「＋」（見到「描述捷徑」畫面就撳「編輯」）；iOS 26 或之前：底部「自動化」→ 右上角「＋」。", "Open \"Shortcuts\". On iOS 27 go to \"Library → Automation\" and tap \"+\" (tap \"Edit\" if you see the \"Describe a Shortcut\" screen); on iOS 26 or earlier use \"Automation\" at the bottom → \"+\" at the top right."))
                        stepRow(2, t("揀「錢包」，再揀「點一下任何卡」（或者揀指定嗰張八達通／信用卡）。", "Choose \"Wallet\", then \"Tap any card\" (or pick a specific Octopus / credit card)."))
                        stepRow(3, t("唔好要佢問先執行：iOS 27 撳觸發步驟右邊箭咀，關「執行前確認」（Confirm Before Run），再撳 ⓘ →「私隱」開「鎖定時允許執行」（Allow Running When Locked）；iOS 26 或之前揀「立即執行」，唔好揀「執行前詢問」。", "Don't make it ask first: on iOS 27 tap the arrow beside the trigger step and turn off \"Confirm Before Run\", then tap ⓘ → \"Privacy\" and turn on \"Allow Running When Locked\"; on iOS 26 or earlier choose \"Run Immediately\", not \"Ask Before Running\"."))
                        stepRow(4, t("加動作：iOS 27 直接喺觸發步驟下面搜尋「記錄交易」，加入本 app 嘅「記錄交易」動作；iOS 26 或之前撳「下一步」→「新增空白捷徑」再加。", "Add the action: on iOS 27 search below the trigger step for \"Record Transaction\" and add this app's action; on iOS 26 or earlier tap \"Next\" → \"New Blank Automation\" first, then add it."))
                        stepRow(5, t("接欄位：「金額」→ 揀「數量／金額」（必須）；「商戶」→「商戶」、「卡或票證」→「卡或票證」建議接埋，幫手認商戶同邊張卡／八達通增值。「Title／Subtitle／Body／App／名稱／日期」留空就得。", "Connect the fields: \"Amount\" → \"Amount\" (required); \"Merchant\" → \"Merchant\" and \"Card\" → \"Card or pass\" are recommended, as they help identify the merchant and which card / Octopus top-up it is. Leave \"Title / Subtitle / Body / App / Name / Date\" blank."))
                        stepRow(6, t("完成儲存。之後每次拍卡／Apple Pay 付款，就會自動入待確認隊列。", "Save it. From then on, every card tap / Apple Pay payment goes into the pending queue automatically."))
                    }
                    .listRowBackground(Theme.card)

                    Section(t("要留意", "Things to note")) {
                        Label(t("自動化只會處理設定好之後嘅新通知／新交易，舊嘅唔會補入。", "Automations only handle new notifications / transactions after setup — older ones are not imported."), systemImage: "clock.arrow.circlepath")
                        Label(t("驗證碼通知會被忽略；唔肯定嘅交易會標記「請核對」。", "Verification-code notifications are ignored; uncertain transactions are flagged \"Please check\"."), systemImage: "checkmark.shield")
                        Label(t("iOS 27 自動化會同步去你其他裝置，但去到嗰邊預設係關閉嘅；換機或者同步之後，要喺「捷徑 → 資料庫 → 自動化」重新開返，同埋確認「執行前確認」係關。", "On iOS 27 automations sync to your other devices but arrive switched off; after switching phones or syncing, turn them back on under \"Shortcuts → Library → Automation\" and check \"Confirm Before Run\" is off."), systemImage: "arrow.triangle.2.circlepath")
                        Label(t("銀行 SMS 亦可以用「訊息」自動化加「匯入銀行訊息」動作，詳情睇設定指南。", "Bank SMS can also use a \"Messages\" automation with the \"Import Bank Message\" action — see the setup guide for details."), systemImage: "message.fill")
Label(t("銀包同銀行通知可能重複。可喺「設定 → 自動記帳」開啟「10 秒智能合併」。同額但唔同商戶亦可能配對，請核對。只用一個來源可以減少誤配。", "Wallet and bank alerts can overlap. Enable 10-second pairing in Settings → Auto Logging if needed. Check same-price purchases at different merchants, or use one source to reduce false matches."), systemImage: "exclamationmark.triangle.fill")
                        Label(t("銀行訊息原文只儲喺你部 iPhone，自動記帳本身唔會上傳去任何伺服器（AI 自動分類開咗兼解鎖 Gemini 嗰陣，只會傳商戶名去建議分類）。", "The original bank messages stay on your iPhone — auto-logging itself uploads nothing to any server. (With AI auto-classification on and Gemini unlocked, only the merchant name is sent to suggest a category.)"), systemImage: "lock.fill")
                    }
                    .listRowBackground(Theme.card)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(t("一鍵設定自動記帳", "One-tap auto-logging setup"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("完成", "Done")) {
                        dismiss()
                    }
                }
            }
        }
    }

    private func openShortcutsApp() {
        guard let url = URL(string: "shortcuts://") else {
            openFailed = true
            return
        }
        openURL(url) { accepted in
            if !accepted {
                openFailed = true
            }
        }
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Theme.accentFill)
                .clipShape(Circle())
            Text(text)
                .foregroundStyle(Theme.text)
        }
        .padding(.vertical, 2)
    }

    private func guideImage(_ step: Int, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image("GuideStep\(step)")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(caption)
            Text(caption)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 完整版捷徑（base64 內嵌，二進制檔唔可以直接經 GitHub 上載）

enum ShortcutFileHelper {
    static func bundledShortcutURL() -> URL? {
        guard let b64URL = Bundle.main.url(forResource: "ShortcutData", withExtension: "b64"),
              let b64 = try? String(contentsOf: b64URL, encoding: .utf8),
              let data = Data(base64Encoded: b64.filter { !$0.isWhitespace }) else {
            return nil
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Meowneys.shortcut") // v4.1.127：內嵌 v2 捷徑（Wallet trigger），檔名跟返 Meowneys
        do {
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }
}
