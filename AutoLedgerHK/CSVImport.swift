import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Overnight round32：CSV 防公式注入前置單引號嘅加／剝共用邏輯
/// （匯出 CSVExporter.escape、Ching 匯入、月結單匯入三處）。
/// 以前三處各自寫、規則唔一致，round-trip 會食引號／加引號：
/// - 商戶本身係「'=SUM」匯出加多個引號變「''=SUM」，匯入剝除
///   判斷睇第二個字元係引號唔係公式符號，唔剝——每匯出匯入
///   一次就多一個引號。
/// - 商戶以「\r」開頭（「\rhello」）匯出誤判公式加引號，匯入
///   唔剝，一樣多個引號。
/// - 商戶以 NBSP／VT 等空白＋公式符號開頭匯出唔加引號，
///   Excel trim 走空白照行公式；NBSP 首尾 padding 匯出唔加
///   CSV 引號，匯入 trim 走唔見。
/// 統一規則：略過所有空白（連 NBSP／CR／LF／VT／FF）同前置
/// 單引號串之後係 = + - @ 就係公式型欄位，匯出加一個引號；
/// 匯入見到引號開頭兼剝走一個之後仍然係公式型（或者空白＋
/// 公式符號）就剝走嗰一個。純數字（-128.00）唔係公式。
enum CSVFieldGuard {
    static func isWhitespace(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy {
            CharacterSet.whitespacesAndNewlines.contains($0)
        }
    }

    /// Overnight round46：不可見／控制字元前綴（BOM、零寬、
    /// 雙向控制、軟連字號、C0 控制）Excel／Sheets 有機會
    /// 剝走之後照行公式，守衛要同空白一樣略過先判斷；
    /// 以前「\u{FEFF}=SUM」「\u{200B}=SUM」匯出唔加引號。
    static func isInvisiblePrefix(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            scalar.value <= 0x1F || scalar.value == 0x7F
                // Round251：C1 控制同 C0 一樣守衛。
                || (0x80...0x9F).contains(scalar.value)
                || scalar.value == 0x00AD || scalar.value == 0x180E
                || (0x200B...0x200F).contains(scalar.value)
                || scalar.value == 0x2060 || scalar.value == 0xFEFF
                // Round231：雙向控制／isolate／ALM／
                // annotation（U+202A–202E、2066–2069、
                // 061C、FFF9–FFFC）同變體選擇符喺公式
                // 符號之前，以前唔算不可見前綴，匯出唔加
                // 引號，試算表剝走照行公式（同 web
                // _csvCell／unformula 同步）。
                || (0x202A...0x202E).contains(scalar.value)
                || (0x2066...0x2069).contains(scalar.value)
                || scalar.value == 0x061C
                || (0xFFF9...0xFFFC).contains(scalar.value)
                || (0xFE00...0xFE0F).contains(scalar.value)
                // Round235：CGJ（034F）、蒙古文
                // FVS／分隔符（180B–180D／180F）、
                // 不可見運算符（2061–2064）、廢棄
                // 格式（206A–206F）喺公式符號之前
                // 以前唔算不可見前綴（通知／AI 消毒
                // 一早剝），匯出唔加引號、試算表剝
                // 走照行公式（同 web _csvCell／
                // unformula 同步）。
                || scalar.value == 0x034F
                || (0x180B...0x180D).contains(scalar.value)
                || scalar.value == 0x180F
                || (0x2061...0x2064).contains(scalar.value)
                || (0x206A...0x206F).contains(scalar.value)
                // Round243：Hangul／braille／Khmer
                // filler、tag／變體補充（身份不可見
                // 表 Round235 一早剝）喺公式符號之前
                // 以前唔算不可見前綴，匯出唔加引號、
                // 試算表剝走照行公式（同 web
                // _csvCell／unformula 同步）。
                || scalar.value == 0x115F
                || scalar.value == 0x1160
                || scalar.value == 0x3164
                || scalar.value == 0xFFA0
                || scalar.value == 0x2800
                || scalar.value == 0x17B4
                || scalar.value == 0x17B5
                || (0xE0000...0xE007F).contains(scalar.value)
                || (0xE0100...0xE01EF).contains(scalar.value)
                // Round247：specials（FFF0–FFF8）、
                // keycap（20E3）、shorthand／musical／
                // egyptian format controls（1BCA0–
                // 1BCA3／1D173–1D17A／13430–1343F）
                // 喺公式符號之前以前唔算不可見前綴，
                // 匯出唔加引號、試算表剝走照行公式
                // （同 web _csvCell／unformula 同步）。
                || (0xFFF0...0xFFF8).contains(scalar.value)
                || scalar.value == 0x20E3
                || (0x1BCA0...0x1BCA3).contains(scalar.value)
                || (0x1D173...0x1D17A).contains(scalar.value)
                || (0x13430...0x1343F).contains(scalar.value)
                // Round255：noncharacters（FDD0–FDEF／
                // FFFE／FFFF 及各 plane 尾）喺公式符號
                // 之前以前唔算不可見前綴，匯出唔加引號、
                // 試算表剝走照行公式（同 web 同步）。
                || (0xFDD0...0xFDEF).contains(scalar.value)
                || (scalar.value & 0xFFFE) == 0xFFFE
// Round259：其餘 Unicode Cf 格式字元
                // （0600–0605／06DD／070F／0890–0891／
                // 08E2／110BD／110CD）以前唔剝——sender
                // 夾呢啲字元同冇夾當唔同來源、真重複俾
                // 跨來源合併食咗，CSV 公式前綴同理。
                || (0x0600...0x0605).contains(scalar.value)
                || scalar.value == 0x06DD
                || scalar.value == 0x070F
                || (0x0890...0x0891).contains(scalar.value)
                || scalar.value == 0x08E2
                || scalar.value == 0x110BD
                || scalar.value == 0x110CD
        }
    }

    /// 略過空白、不可見前綴同單引號串之後，係咪公式符號開頭。
    static func isFormulaLike(_ value: String) -> Bool {
        var rest = value[...]
        while let first = rest.first,
              isWhitespace(first) || isInvisiblePrefix(first)
                || first == "'" {
            rest = rest.dropFirst()
        }
        guard let first = rest.first else { return false }
        // Round227：|／% 開頭同 =+-@ 一樣係試算表公式／
        // DDE 向量（Round151 起記錄要同 web 同步，今輪
        // 兩邊一齊加）；匯出加引號、匯入剝返一個，
        // round-trip 不變，純數字照舊唔加。
        return "=+-@|%".contains(first)
    }

    /// 匯出：公式型（純數字除外）加前置單引號。
    static func guarded(_ value: String) -> String {
        let isPlainNumber = value.range(
            of: "^[+-]?[0-9]+(\\.[0-9]+)?$",
            options: .regularExpression) != nil
        guard !isPlainNumber, isFormulaLike(value) else { return value }
        return "'" + value
    }

    /// 匯入：剝走匯出加嘅嗰一個前置單引號（用戶原本嘅保留）。
    static func strippingGuard(_ value: String) -> String {
        guard value.hasPrefix("'"), value.count > 1 else { return value }
        let rest = String(value.dropFirst())
        // 剝走之後係公式型（連引號串／空白開頭）先係我哋加嘅；
        // 「'普通商戶」唔剝。
        return isFormulaLike(rest) ? rest : value
    }
}

/// Overnight round32：金額文字正規化共用（Ching minorUnits、
/// 月結單 amountValue）。
/// - 歐洲小數逗號「128,50」／「1.234,56」以前逗號當千分位
///   剔走變 12850，金額大 100 倍。千分位組法要求逗號後三位
///   數字，逗號後一至兩位唔係合法千分位，係小數逗號。
/// - 全形數字「１２８．５０」（PDF 抽文／內地平台）以前認唔到
///   成行跳過，轉返半形先解析。
enum AmountTextNormalizer {
    static func normalized(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xFF10...0xFF19: // ０-９
                result.append(Character(
                    UnicodeScalar(scalar.value - 0xFF10 + 0x30)!))
            case 0xFF0C: result.append(",") // ，
            case 0xFF0E: result.append(".") // ．
            case 0xFF0D: result.append("-") // －
            case 0xFF0B: result.append("+") // ＋
            // Overnight round46：全形英文字母／＄／括號、數學
            // 減號、全形空格（PDF 抽文／內地平台常見）以前認
            // 唔到貨幣標記，成行跳過；轉返半形先解析。
            case 0xFF21...0xFF3A: // Ａ-Ｚ
                result.append(Character(
                    UnicodeScalar(scalar.value - 0xFF21 + 0x41)!))
            case 0xFF41...0xFF5A: // ａ-ｚ
                result.append(Character(
                    UnicodeScalar(scalar.value - 0xFF41 + 0x61)!))
            case 0xFF04: result.append("$") // ＄
            case 0xFF08: result.append("(") // （
            case 0xFF09: result.append(")") // ）
            case 0x2212: result.append("-") // −
            case 0x3000: result.append(" ") // 全形空格
            // Overnight round59：NBSP／窄空格／thin space
            // （PDF 抽文／歐洲銀行常見）轉普通空格——以前
            // 「128.50\u{00A0}DR」月結單 amountValue 認唔到
            // DR 方向兼成欄唔合格跳過、「HK$\u{00A0}128」
            // Ching 成行跳過。千分位組法照認普通空格，
            // 「1\u{00A0}234,50」行為不變。
            case 0x00A0, 0x2000...0x200A, 0x202F, 0x205F:
                result.append(" ")
            // Overnight round79 fuzz6：其他地區數字（阿拉伯
            // ١٢٨、波斯、泰文、天城文、孟加拉文，PDF／
            // 外國銀行月結單）以前認唔到成行跳過；阿拉伯
            // 小數／千分位分隔符一併轉。連字號變體做負號
            // （「–128」en dash 以前成欄唔合格）。
            case 0x0660...0x0669:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0660 + 0x30)!))
            case 0x06F0...0x06F9:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x06F0 + 0x30)!))
            case 0x0966...0x096F:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0966 + 0x30)!))
            case 0x09E6...0x09EF:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x09E6 + 0x30)!))
            case 0x0E50...0x0E59:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0E50 + 0x30)!))
// Round259：其餘地區數字（老撾／高棉／
            // 緬甸／藏文／蒙古文／印度各文／僧伽羅／
            // 數學／分段數字，MMK／KHR 金額日常寫法）
            // 以前認唔到——金額成行跳過／編號跌哨兵。
            case 0x0ED0...0x0ED9:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0ED0 + 0x30)!))
            case 0x17E0...0x17E9:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x17E0 + 0x30)!))
            case 0x1040...0x1049:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1040 + 0x30)!))
            case 0x0F20...0x0F29:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0F20 + 0x30)!))
            case 0x1810...0x1819:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1810 + 0x30)!))
            case 0x0A66...0x0A6F:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0A66 + 0x30)!))
            case 0x0AE6...0x0AEF:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0AE6 + 0x30)!))
            case 0x0B66...0x0B6F:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0B66 + 0x30)!))
            case 0x0BE6...0x0BEF:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0BE6 + 0x30)!))
            case 0x0C66...0x0C6F:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0C66 + 0x30)!))
            case 0x0CE6...0x0CEF:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0CE6 + 0x30)!))
            case 0x0DE6...0x0DEF:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x0DE6 + 0x30)!))
            case 0x1D7CE...0x1D7D7:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1D7CE + 0x30)!))
            case 0x1D7D8...0x1D7E1:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1D7D8 + 0x30)!))
            case 0x1D7E2...0x1D7EB:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1D7E2 + 0x30)!))
            case 0x1D7EC...0x1D7F5:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1D7EC + 0x30)!))
            case 0x1D7F6...0x1D7FF:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1D7F6 + 0x30)!))
            case 0x1FBF0...0x1FBF9:
                result.append(Character(
                    UnicodeScalar(scalar.value - 0x1FBF0 + 0x30)!))
            case 0x066B: result.append(".")
            case 0x066C: result.append(",")
            case 0x2010, 0x2011, 0x2012, 0x2013, 0x2014,
                 0x2043, 0xFE58, 0xFE63:
                result.append("-")
            default: result.unicodeScalars.append(scalar)
            }
        }
        // Overnight round79 fuzz6：底線千分位「1_234.50」
        // （程式／試算表匯出）以前成欄唔合格；只剔數字
        // 之間嘅底線，唔郁其他文字。
        var ununderscored = ""
        let characters = Array(result)
        for (index, character) in characters.enumerated() {
            if character == "_", index > 0,
               index + 1 < characters.count,
               characters[index - 1].isNumber,
               characters[index + 1].isNumber {
                continue
            }
            ununderscored.append(character)
        }
        return decimalCommaNormalized(
            groupedThousandsNormalized(ununderscored))
    }

    /// Overnight round46：空格／NBSP／窄空格／撇號千分位
    /// （「1 234,50」歐洲寫法、「1'234.50」瑞士寫法）以前
    /// 小數逗號正規化只睇第一個數字串「1」，之後呼叫方剔走
    /// 空格同逗號變 123450，大 100 倍；撇號寫法 Ching 仲
    /// 成行跳過。千分位組法要求每組三位，先轉做無分隔
    /// 寫法（小數逗號一併轉小數點）先交俾呼叫方。
    static func groupedThousandsNormalized(_ text: String) -> String {
        // Overnight round69 fuzz5：三位小數貨幣（KWD 等）
        // 歐洲寫法「1 234,567」小數部分三位，以前 pattern
        // 只認一至兩位，成串唔正規化，呼叫方剔走空格逗號
        // 變 1234567，大 1000 倍。
        let pattern = "[0-9]{1,3}([ '\u{00A0}\u{202F}\u{2009}]"
            + "[0-9]{3})+([.,][0-9]{1,3})?(?![0-9.,])"
        guard let range = text.range(
            of: pattern, options: .regularExpression) else {
            return text
        }
        var token = String(text[range])
        for separator in [" ", "\u{00A0}", "\u{202F}", "\u{2009}", "'"] {
            token = token.replacingOccurrences(of: separator, with: "")
        }
        token = token.replacingOccurrences(of: ",", with: ".")
        return text.replacingCharacters(in: range, with: token)
    }

    /// 將文字入面第一個數字串嘅小數逗號轉做小數點
    /// （「EUR 1.234,56」→「EUR 1234.56」）；千分位寫法
    /// （1,234.56／1,234）原樣保留俾呼叫方剔逗號。
    static func decimalCommaNormalized(_ text: String) -> String {
        guard let range = text.range(
            of: "[0-9][0-9.,]*", options: .regularExpression)
        else { return text }
        let token = String(text[range])
        // Overnight round69 fuzz5：「1.234,567」點分組已經
        // 證明逗號係小數點，三位小數（三位小數貨幣）照轉；
        // 以前唔轉，呼叫方剔逗號變「1.234567」細 1000 倍。
        // 冇點分組嘅「1,234」仍然係千分位，唔受影響。
        let european = "^[0-9]{1,3}(\\.[0-9]{3})+,[0-9]{1,3}$"
        let commaDecimal = "^[0-9]+(,[0-9]{3})*,[0-9]{1,2}$"
        let isEuropean = token.range(
            of: european, options: .regularExpression) != nil
        let isCommaDecimal = token.range(
            of: commaDecimal, options: .regularExpression) != nil
        guard isEuropean || isCommaDecimal,
              let lastComma = token.lastIndex(of: ",") else {
            return text
        }
        var converted = token
        converted.replaceSubrange(lastComma...lastComma, with: ".")
        let dotIndex = converted.lastIndex(of: ".")!
        let headRange = converted.startIndex..<dotIndex
        converted = converted
            .replacingOccurrences(of: isEuropean ? "." : ",",
                                  with: "",
                                  options: [],
                                  range: headRange)
        return text.replacingCharacters(in: range, with: converted)
    }
}

/// Overnight round46：匯入欄位長度上限，同備份還原
/// sanitizedBackupItem 一致。以前 CSV 一欄幾 MB 商戶名／
/// 備註原樣入庫，列表渲染同搜尋跟住卡死；截斷保留大部
/// 份內容，正常交易遠低過上限。
enum ImportFieldCap {
    static func capped(_ value: String, _ limit: Int) -> String {
        value.count <= limit ? value : String(value.prefix(limit))
    }
}

/// Overnight round69 fuzz5：匯入檔案文字解碼共用（CSV
/// decodeText、備份 decodeBackupFile）。round59 修咗
/// UTF-32 BOM CSV，但備份 UTF-32 另存仍然俾 UTF-16
/// 分支解做夾 NUL 亂碼（FF FE 00 00 開頭）或者成份
/// 拒絕（00 00 FE FF）；顯式 endian 另存（UTF-32BE／
/// UTF-16LE）通常冇 BOM，UTF-8 解碼又「成功」解做
/// 夾 NUL 亂碼，匯入 0 筆唔報錯。正常 CSV／JSON 唔會
/// 有 NUL byte，有就按 NUL 位置 pattern 推斷編碼。
enum ImportTextDecoder {
    /// BOM／NUL pattern 認到先回文字；認唔到回 nil，
    /// 呼叫方再試 UTF-8／Big5 等既有路徑。
    static func bomOrInferredText(from data: Data) -> String? {
        // UTF-32 BOM 要行先過 UTF-16（FF FE 00 00 同時
        // 符合 UTF-16LE BOM 前綴）。
        if data.starts(with: [0xFF, 0xFE, 0x00, 0x00])
            || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            return String(data: data, encoding: .utf32)
        }
        if data.starts(with: [0xFF, 0xFE])
            || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        guard let encoding = inferredEncoding(from: data) else {
            return nil
        }
        return String(data: data, encoding: encoding)
    }

    private static func inferredEncoding(
        from data: Data
    ) -> String.Encoding? {
        let sample = [UInt8](data.prefix(1024))
        guard sample.count >= 8, sample.contains(0) else {
            return nil
        }
        // UTF-32：每 4 byte 一組，BMP 字元高兩 byte 係 0。
        let groups = sample.count / 4
        if groups >= 2 {
            var littleEndian32 = 0
            var bigEndian32 = 0
            for group in 0..<groups {
                let base = group * 4
                if sample[base + 2] == 0 && sample[base + 3] == 0
                    && !(sample[base] == 0 && sample[base + 1] == 0) {
                    littleEndian32 += 1
                }
                if sample[base] == 0 && sample[base + 1] == 0
                    && !(sample[base + 2] == 0
                         && sample[base + 3] == 0) {
                    bigEndian32 += 1
                }
            }
            if littleEndian32 * 10 >= groups * 9 {
                return .utf32LittleEndian
            }
            if bigEndian32 * 10 >= groups * 9 {
                return .utf32BigEndian
            }
        }
        // UTF-16：NUL 淨係出現喺奇數位（LE，ASCII 字元
        // 高 byte）或者偶數位（BE）。中文高 byte 非零，
        // 唔會製造假 NUL；要求夠多 NUL 先推斷，唔好將
        // 偶然夾一個 NUL 嘅損壞 UTF-8 檔亂解。
        var zeroCount = 0
        var zerosAtOdd = true
        var zerosAtEven = true
        for (index, byte) in sample.enumerated() where byte == 0 {
            zeroCount += 1
            if index % 2 == 0 {
                zerosAtOdd = false
            } else {
                zerosAtEven = false
            }
        }
        guard zeroCount >= 4 else { return nil }
        if zerosAtOdd { return .utf16LittleEndian }
        if zerosAtEven { return .utf16BigEndian }
        return nil
    }
}

// MARK: - v4.1.11 從其他 App 匯入（Ching CSV）
// 網頁版 v4.1.11 已驗證行為嘅 app 版：揀檔 → 預覽 → 唔啱分類逐個問
// （加做新分類／對應去現有分類）→ 確認先入。飲食自動對餐飲唔使問。
// 外幣存原幣金額 + 原檔港幣金額（hkdMinor），總數用港幣，一仙不差。
// 轉賬入做轉賬型，唔計支出。重複（同一檔再入）全部跳過。

struct ChingCSVRow: Identifiable {
    var id: Int
    var date: Date
    var direction: TransactionDirection
    var amountMinor: Int
    var currencyCode: String
    var hkdMinor: Int
    var categoryName: String
    var accountName: String
    var destinationAccount: String
    var merchant: String
    var note: String
    var fingerprint: String
    /// Round8 以前用成行原文計嘅舊指紋；已匯入交易存嘅係呢個，
    /// 去重嗰陣新舊一齊查，升級後再入舊檔唔會重複。
    var legacyFingerprint: String = ""
    /// Overnight round32 以前 v2 canonical（欄位用「|」直接
    /// join）計嘅指紋；v3 改長度前綴防欄位含「|」時移位碰撞
    /// （商戶「a|b」備註「c」同商戶「a」備註「b|c」以前同
    /// 指紋，第二筆俾當重複唔見）。去重一齊查，舊版匯入過
    /// 嘅同一檔再入唔會重複。
    var previousFingerprint: String = ""
    /// Round126 以前 v2 指紋（previousFingerprint 而家
    /// 係 v3 原始欄位版）；去重四代一齊查。
    var olderFingerprint: String = ""
    /// Round163 以前 v2 指紋（previous 而家係 v4、
    /// older 係 v3）；去重五代一齊查，唔好升 v5 就
    /// 唔認舊庫 v2 筆再入同一檔變重複。
    var oldestFingerprint: String = ""
    /// Round167 以前 v2 指紋（previous 而家係 v5、
    /// older 係 v4、oldest 係 v3）；去重六代一齊查，
    /// 唔好升 v6 就唔認舊庫 v2 筆再入同一檔變重複。
    var ancientFingerprint: String = ""
    /// Round175 以前 v2 指紋（previous 而家係 v6、
    /// older 係 v5、oldest 係 v4、ancient 係 v3）；
    /// 去重七代一齊查，唔好升 v7 就唔認舊庫 v2 筆
    /// 再入同一檔變重複。
    var archaicFingerprint: String = ""

    /// 去重要查嘅全部指紋（新→舊，唔包空）。
    var allFingerprints: [String] {
        [fingerprint, previousFingerprint, olderFingerprint,
         oldestFingerprint, ancientFingerprint,
         archaicFingerprint, legacyFingerprint]
            .filter { !$0.isEmpty }
    }
}

struct ChingCSVPreview {
    var rows: [ChingCSVRow]
    var freshRows: [ChingCSVRow]
    var duplicateCount: Int
    var expenseCount: Int
    var incomeCount: Int
    var transferCount: Int
    var fromDate: Date?
    var toDate: Date?
    var accounts: [String]
    var newAccounts: [String]
    /// Meowneys 冇嘅分類（名稱 → 筆數），要逐個問用戶。
    var unmatchedCategories: [(name: String, count: Int)]
    /// Round7 import/export：日期／金額解析唔到而略過嘅行數。
    /// 以前壞行靜靜雞唔見，用戶以為成個檔入晒；預覽同完成
    /// 訊息都要報返出嚟。
    var skippedCount: Int = 0
}

enum ChingCSVImporter {
    /// 自動對應，唔使問用戶。
    static let autoMap: [String: String] = [
        "飲食": "餐飲",
        // Round15：薪金同義分類自動對應，唔使逐個問。
        "工資": "薪金", "工资": "薪金", "月薪": "薪金", "薪酬": "薪金",
        "花紅": "薪金", "雙糧": "薪金", "獎金": "薪金", "佣金": "薪金"
    ]
    /// Round136：autoMap 嘅身份 key 版（見 resolveCategory）。
    static let autoMapByIdentity: [String: String] = {
        var map: [String: String] = [:]
        for key in autoMap.keys.sorted() {
            let identity = LedgerSearch.identityKey(key)
            if map[identity] == nil { map[identity] = autoMap[key] }
        }
        return map
    }()
    /// 對應去現有分類嗰陣嘅預設建議。
    static let suggestedMap: [String: String] = [
        "拼多多💸": "購物", "拼多多": "購物", "服飾": "購物", "美容": "購物", "家居": "家居水電",
        // Round15：稅務／強積金以前冇建議，預覽預設對應去「購物」，
        // 用戶唔改就成批稅款／供款變購物支出。建議「其他」（用戶可改
        // 做新分類）；差餉／地租建議家居水電，同 parser 分類一致。
        "稅務": "其他", "稅款": "其他", "交稅": "其他", "薪俸稅": "其他",
        "強積金": "其他", "MPF": "其他", "mpf": "其他", "供款": "其他",
        "差餉": "家居水電", "地租": "家居水電",
        // Round18：寵物分類預設建議雜費（跟 parser 慣例），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「貓咪」分類嗰陣照用自訂。
        "寵物": "雜費", "貓咪": "雜費", "狗狗": "雜費", "獸醫": "雜費",
        "寵物美容": "雜費", "寵物用品": "雜費", "寵物食品": "雜費",
        "貓糧": "雜費", "狗糧": "雜費",
        // Round19：長者／父母醫療照顧分類預設建議醫療（跟
        // parser 慣例），孝親／家用建議家居水電，唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂分類照用自訂。
        "長者醫療": "醫療", "父母醫療": "醫療", "護老": "醫療",
        "安老": "醫療", "陪診": "醫療", "覆診": "醫療",
        "藥費": "醫療", "保健": "醫療", "醫療保險": "醫療",
        "孝親": "家居水電", "家用": "家居水電",
        // Round20：學生開支分類預設建議教育（跟 parser 慣例），
        // 零用錢建議家居水電、獎學金建議薪金，唔好跌去預覽
        // 預設嘅「購物」；用戶已有自訂分類照用自訂。
        "學費": "教育", "補習": "教育", "校服": "教育",
        "書簿": "教育", "子女教育": "教育", "學生開支": "教育",
        "興趣班": "教育", "考試費": "教育",
        "零用錢": "家居水電", "獎學金": "薪金", "助學金": "薪金",
        // Round21：自由工作／gig 分類預設建議（跟 parser 慣例）：
        // 收入建議薪金、營運開支建議雜費、利得稅建議其他、
        // 軟件訂閱建議訂閱，唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂分類照用自訂（suggestedMap 唔蓋過自訂）。
        "兼職收入": "薪金", "自由工作收入": "薪金", "自由工作": "薪金",
        "稿費": "薪金", "版稅": "薪金", "平台結算": "薪金",
        "車手收入": "薪金", "接案收入": "薪金",
        "商業登記": "雜費", "會計": "雜費", "審計": "雜費",
        "工作室": "雜費", "共享工作空間": "雜費", "平台抽佣": "雜費",
        "營運開支": "雜費", "生意開支": "雜費", "器材": "購物",
        "利得稅": "其他", "軟件訂閱": "訂閱",
        // Round22：車主養車分類預設建議交通（跟 parser 慣例），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「養車」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "汽車": "交通", "養車": "交通", "車主開支": "交通",
        "私家車": "交通", "停車": "交通", "泊車": "交通",
        "車位": "交通", "油費": "交通", "車保": "交通",
        "牌費": "交通", "隧道費": "交通", "汽車維修": "交通",
        "驗車": "交通", "洗車": "交通", "充電": "交通",
        // Round23：業主／按揭分類預設建議家居水電（跟 parser
        // 慣例），唔好跌去預覽預設嘅「購物」；用戶已有自訂
        // 「供樓」分類照用自訂（suggestedMap 唔蓋過自訂）。
        "按揭": "家居水電", "供樓": "家居水電", "樓按": "家居水電",
        "管理費": "家居水電", "物業管理": "家居水電",
        "家居保險": "家居水電", "火險": "家居水電",
        "裝修": "家居水電", "維修基金": "家居水電",
        "業主開支": "家居水電", "收租": "家居水電",
        "租金收入": "家居水電",
        // Round24：投資分類預設建議其他（跟 parser 慣例：
        // 股息／利息收入同證券費用都歸其他，買賣本金係轉賬），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「投資」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "投資": "其他", "股票": "其他", "股息": "其他",
        "派息": "其他", "基金": "其他", "債券": "其他",
        "證券": "其他", "定期存款": "其他", "利息收入": "其他",
        "投資收入": "其他", "投資開支": "其他", "證券佣金": "其他",
        // Round25：婚禮分類預設建議社交（跟 parser 慣例：
        // 婚宴酒席／婚紗攝影／過大禮／人情禮金都歸社交），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「結婚」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "結婚": "社交", "婚禮": "社交", "婚宴": "社交",
        "酒席": "社交", "人情": "社交", "禮金": "社交",
        "婚紗": "社交", "蜜月": "社交", "結婚開支": "社交",
        "婚禮開支": "社交",
        // Round26：育兒分類預設建議按性質分（跟 parser 慣例：
        // 消耗品超市、產檢兒科醫療、託嬰教育、陪月家居、
        // 滿月社交、用品購物、生育津貼薪金），唔好跌去預覽
        // 預設嘅「購物」；用戶已有自訂「育兒」分類照用自訂
        // （suggestedMap 唔蓋過自訂）。
        "育兒": "超市", "育兒開支": "超市", "寶寶開支": "超市",
        "嬰兒用品": "超市", "母嬰用品": "超市", "奶粉": "超市",
        "尿片": "超市", "產檢": "醫療", "分娩": "醫療",
        "兒科": "醫療", "託嬰": "教育", "育嬰": "教育",
        "幼兒教育": "教育", "陪月": "家居水電",
        "月子": "家居水電", "滿月": "社交", "百日宴": "社交",
        "嬰兒車": "購物", "童裝": "服飾", "生育津貼": "薪金",
        "育兒津貼": "薪金",
        // Round27：裝修分類預設建議按性質分（跟 parser
        // 慣例：工程服務家居水電、傢俬建材購物、津貼資助
        // 薪金；「裝修」本身 Round23 已建議家居水電），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「裝修」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "裝修開支": "家居水電", "翻新": "家居水電",
        "室內設計": "家居水電", "泥水": "家居水電",
        "油漆工程": "家居水電", "廚櫃": "家居水電",
        "衣櫃": "家居水電", "防水": "家居水電",
        "除甲醛": "家居水電", "入伙清潔": "家居水電",
        "傢俬": "購物", "家具": "購物", "窗簾": "購物",
        "燈飾": "購物", "建材": "購物", "五金": "購物",
        "裝修津貼": "薪金", "裝修資助": "薪金",
        // Round28：退休分類預設建議按性質分（跟 parser
        // 慣例：退休金／長俸／年金派發／長者津貼薪金、
        // 供款保費／安老按揭其他、歡送宴社交），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「退休」分類照
        // 用自訂（suggestedMap 唔蓋過自訂）。
        "退休金": "薪金", "長俸": "薪金", "年金": "薪金",
        "年金派發": "薪金", "退休收入": "薪金",
        "高齡津貼": "薪金", "長者生活津貼": "薪金",
        "生果金": "薪金",
        "退休": "其他", "退休儲蓄": "其他",
        "自願性供款": "其他", "可扣稅自願性供款": "其他",
        "年金保費": "其他", "退休保險": "其他",
        "安老按揭": "其他", "強積金提取": "其他",
        "退休歡送": "社交", "歡送宴": "社交",
        // Round29：緊急基金分類預設建議按性質分（跟 parser
        // 慣例：存入提取利息其他、緊急援助金薪金、捐款
        // 雜費），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「緊急基金」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "緊急基金": "其他", "應急基金": "其他",
        "緊急儲備": "其他", "應急儲備": "其他",
        "應急錢": "其他", "備用金": "其他",
        "緊急備用金": "其他", "儲蓄": "其他",
        "緊急援助金": "薪金", "緊急救濟金": "薪金",
        "緊急基金利息": "其他", "緊急基金捐款": "雜費",
        "慈善捐款": "雜費",
        // Round30：債務分類預設建議按性質分（跟 parser
        // 慣例：還卡數／貸款供款／財務費用其他、學生
        // 貸款還款教育），唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂「貸款」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "私人貸款": "其他", "個人貸款": "其他",
        "稅務貸款": "其他", "貸款還款": "其他",
        "貸款供款": "其他", "債務": "其他",
        "還債": "其他", "卡數": "其他",
        "信用卡還款": "其他", "還卡數": "其他",
        "分期付款": "其他", "分期": "其他",
        "財務費用": "其他", "循環利息": "其他",
        "遲繳費": "其他", "結餘轉戶": "其他",
        "學生貸款還款": "教育", "學貸還款": "教育",
        // Round31：慈善分類預設建議雜費（跟 parser 慣例：
        // 捐款／月捐／助養／機構捐款一律雜費；「慈善捐款」
        // Round29 已建議雜費），唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂「慈善」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "捐款": "雜費", "月捐": "雜費", "慈善": "雜費",
        "善款": "雜費", "捐贈": "雜費", "助養兒童": "雜費",
        "賑災": "雜費", "賣旗": "雜費", "公益金": "雜費",
        "可扣稅捐款": "雜費", "籌款": "雜費",
        // Round32：副業分類預設建議按方向分（跟 parser
        // 慣例：副業／轉賣／代購團購／廣告收益／補習收入
        // 薪金，入貨／檔租／寄賣雜費），唔好跌去預覽預設
        // 嘅「購物」；用戶已有自訂「副業」分類照用自訂
        // （suggestedMap 唔蓋過自訂）。
        "副業": "薪金", "副業收入": "薪金",
        "二手轉賣": "薪金", "轉賣收入": "薪金",
        "代購收入": "薪金", "團購收入": "薪金",
        "市集收入": "薪金", "擺檔收入": "薪金",
        "廣告收益": "薪金", "補習收入": "薪金",
        "寄賣收入": "薪金", "手作收入": "薪金",
        "副業開支": "雜費", "入貨": "雜費",
        "入貨成本": "雜費", "檔租": "雜費",
        "攤位費": "雜費", "寄賣": "雜費",
        // Round33：搬屋分類預設建議家居水電（跟 parser
        // 慣例：搬運／迷你倉／租金按金／交吉清潔／按金
        // 退回一律家居），唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂「搬屋」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "搬屋": "家居水電", "搬屋開支": "家居水電",
        "搬屋費": "家居水電", "搬運": "家居水電",
        "迷你倉": "家居水電", "倉租": "家居水電",
        "租倉": "家居水電", "租金按金": "家居水電",
        "上期按金": "家居水電", "兩按一上": "家居水電",
        "按金": "家居水電", "押金": "家居水電",
        "按金退回": "家居水電", "退租按金": "家居水電",
        "交吉清潔": "家居水電", "退租清潔": "家居水電",
        "棄置傢俬": "家居水電", "吊運": "家居水電",
        "寬頻搬遷": "家居水電", "轉名費": "家居水電",
        // Round34：移民分類預設建議雜費（跟 parser 慣例：
        // 簽證／護照／移民顧問／公證／簽證費退款一律
        // 雜費），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「移民」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。
        "移民": "雜費", "移民開支": "雜費",
        "移民費": "雜費", "移民顧問": "雜費",
        "移民律師": "雜費", "移民體檢": "雜費",
        "簽證": "雜費", "簽證費": "雜費",
        "工作簽證": "雜費", "學生簽證": "雜費",
        "配偶簽證": "雜費", "受養人簽證": "雜費",
        "醫療附加費": "雜費", "高才通": "雜費",
        "護照": "雜費", "護照續期": "雜費",
        "身份證": "雜費", "良民證": "雜費",
        "公證": "雜費", "簽證費退款": "雜費",
        // Round35 compile sweep 修 Round34：suggestedMap
        // 係 exact-key 對應，parser 認得嘅身份證補領／
        // 公證費／永居申請等分類名以前冇 key，匯入跌
        // 「其他」；移民／簽證津貼跟 parser 歸薪金。
        "移民申請": "雜費", "簽證申請": "雜費",
        "移民保險": "雜費", "永居申請": "雜費",
        "居留權申請": "雜費", "入境處收費": "雜費",
        "身份證補領": "雜費", "補領身份證": "雜費",
        "公證費": "雜費", "學歷認證": "雜費",
        "醫療附加費退款": "雜費", "移民費退款": "雜費",
        "移民津貼": "薪金", "簽證津貼": "薪金",
        // Round35：護老分類預設建議醫療（跟 parser 慣例：
        // 院舍／社區照顧／暫託／認知障礙／院舍按金退回
        // 一律醫療；「護老／安老」上面已建議醫療），唔好
        // 跌去預覽預設嘅「購物」；用戶已有自訂「院舍」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "院舍": "醫療", "院舍月費": "醫療",
        "院舍按金": "醫療", "院舍按金退回": "醫療",
        "社區照顧": "醫療", "社區照顧券": "醫療",
        "日間照顧": "醫療", "暫託": "醫療",
        "長者照顧": "醫療", "護老開支": "醫療",
        "認知障礙": "醫療", "護養院": "醫療",
        "長期護理": "醫療", "居家安老": "醫療",
        // Round36 compile sweep 修 Round35：suggestedMap
        // 係 exact-key 對應，parser 認得嘅護老費／院舍
        // 費用／暫託費／認知訓練／輔具等分類名以前冇
        // key，匯入跌「其他」；照顧者／護老者津貼跟
        // parser 歸薪金，唔俾護老醫療搶走。
        "護老費": "醫療", "長者照顧費": "醫療",
        "院舍費用": "醫療", "院舍費": "醫療",
        "院舍宿位": "醫療", "院舍券": "醫療",
        "長者院舍": "醫療", "安老宿位": "醫療",
        "宿位費": "醫療", "安老服務": "醫療",
        "長者服務費": "醫療", "社區照顧服務券": "醫療",
        "社區照顧服務": "醫療", "日間照顧中心": "醫療",
        "長者日間照顧": "醫療", "暫託宿位": "醫療",
        "長者暫託": "醫療", "暫託服務": "醫療",
        "暫託費": "醫療", "喘息服務": "醫療",
        "護老者支援": "醫療", "照顧者支援": "醫療",
        "認知障礙症": "醫療", "腦退化": "醫療",
        "認知訓練": "醫療", "輔具租借": "醫療",
        "護理床": "醫療", "氧氣機": "醫療",
        "防褥瘡床褥": "醫療", "樂齡家居改裝": "醫療",
        "扶手安裝": "醫療", "院舍費退款": "醫療",
        "暫託費退款": "醫療",
        "照顧者津貼": "薪金", "護老者津貼": "薪金",
        // Round36：外傭分類預設建議家居水電（跟 parser
        // 慣例：月薪／膳食津貼／中介費／保險／簽證費／
        // 機票／驗身／長期服務金／中介費退款一律家居），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「外傭」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "外傭": "家居水電", "家傭": "家居水電",
        "工人姐姐": "家居水電", "菲傭": "家居水電",
        "印傭": "家居水電",
        "外傭開支": "家居水電", "家傭開支": "家居水電",
        "外傭月薪": "家居水電", "家傭月薪": "家居水電",
        "外傭膳食津貼": "家居水電",
        "外傭中介費": "家居水電", "僱傭中心": "家居水電",
        "外傭保險": "家居水電", "家傭保險": "家居水電",
        "外傭簽證費": "家居水電", "外傭機票": "家居水電",
        "外傭驗身費": "家居水電",
        "外傭長期服務金": "家居水電",
        "外傭中介費退款": "家居水電",
        "外傭機票退款": "家居水電",
        "鐘點工": "家居水電", "鐘點清潔": "家居水電",
        // Round37 compile sweep 修 Round36：泰傭緬傭／
        // 家傭膳食津貼中介費／姐姐月薪／保險退款分類名
        // 以前跌去預覽預設「購物」。
        "泰傭": "家居水電", "緬傭": "家居水電",
        "家傭膳食津貼": "家居水電",
        "家傭中介費": "家居水電", "姐姐月薪": "家居水電",
        "鐘點傭工": "家居水電",
        "外傭保險退款": "家居水電",
        "家傭中介費退款": "家居水電",
        // Round37：學校分類預設建議按方向分（跟 parser
        // 慣例：學校雜費／債券／提名權／家教會／暑期班
        // 同退款一律教育，學生津貼／持續進修基金資助
        // 一律薪金），唔好跌去預覽預設嘅「購物」；用戶
        // 已有自訂「學校」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "學校": "教育", "學校開支": "教育",
        "學校雜費": "教育", "學校債券": "教育",
        "提名權": "教育", "家教會": "教育",
        "家教會費": "教育", "校友會費": "教育",
        "聯招": "教育", "毅進": "教育",
        "暑期班": "教育", "校鞋": "教育",
        "訂飯": "教育", "朗誦節": "教育",
        "校隊": "教育", "樂團": "教育",
        "模擬試": "教育", "公開試": "教育",
        "文憑試": "教育", "劍橋英語": "教育",
        "鋼琴考試": "教育", "學童牙科": "教育",
        "學生健康服務": "教育", "堂費": "教育",
        "圖書費": "教育", "學校活動": "教育",
        "直資學校": "教育", "私立學校": "教育",
        "國際學校": "教育", "小一註冊": "教育",
        "中一註冊": "教育", "學位申請": "教育",
        "學校繳費": "教育", "校園繳費": "教育",
        "特定用途費": "教育", "學校債券退款": "教育",
        "學費退款": "教育", "留位費退款": "教育",
        "校巴費": "教育", "午膳費退款": "教育",
        "學生津貼": "薪金", "上網費津貼": "薪金",
        "學費津貼": "薪金", "開學津貼": "薪金",
        "學童津貼": "薪金", "持續進修基金": "薪金",
        "持續進修基金資助": "薪金",
        // Round38 compile sweep 修 Round37：退回／退款
        // 複合分類名、訂飯費／暑期課程／校友會／學校
        // 保險按金、書簿車船津貼學生資助以前跌去預覽
        // 預設「購物」。
        "學校雜費退款": "教育", "學校雜費退回": "教育",
        "學費退回": "教育", "家教會費退款": "教育",
        "訂飯費": "教育", "暑期課程": "教育",
        "校友會": "教育", "學校保險": "教育",
        "學校按金": "教育", "提名權費": "教育",
        "學校活動費": "教育", "留位費退回": "教育",
        "校巴費退回": "教育",
        "書簿津貼": "薪金", "車船津貼": "薪金",
        "學生資助": "薪金",
        // Round38：喪禮分類預設建議按方向分（跟 parser
        // 慣例：殯儀費／龕位／墓地／花圈帛金同收到帛
        // 金／退款一律社交，殮葬費津貼／恩恤金一律薪
        // 金），唔好跌去預覽預設嘅「購物」；用戶已有自
        // 訂「喪禮」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。
        "喪禮": "社交", "喪禮開支": "社交",
        "白事": "社交", "白事開支": "社交",
        "殯儀": "社交", "殯儀費": "社交",
        "喪禮費": "社交", "殯葬費": "社交",
        "殮葬費": "社交", "喪葬費": "社交",
        "帛金": "社交", "收到帛金": "社交",
        "帛金收入": "社交", "花圈": "社交",
        "龕位": "社交", "龕位費": "社交",
        "骨灰龕": "社交", "墓地": "社交",
        "墓地費": "社交", "墓碑": "社交",
        "靈位": "社交", "香燭": "社交",
        "紙紮": "社交", "祭品": "社交",
        "打齋": "社交", "火葬費": "社交",
        "棺木": "社交", "壽衣": "社交",
        "喪宴": "社交", "纓紅宴": "社交",
        "喪禮訂金": "社交", "殯儀訂金": "社交",
        "殯儀費退款": "社交", "殯儀費退回": "社交",
        "喪禮費退款": "社交", "喪禮費退回": "社交",
        "龕位退款": "社交", "龕位退回": "社交",
        "墓地退款": "社交",
        "殮葬費津貼": "薪金", "喪葬津貼": "薪金",
        "殮葬補助": "薪金", "恩恤金": "薪金",
        "撫恤金": "薪金",
        // Round39 compile sweep 修 Round38：花圈費／骨
        // 灰龕位／靈位年費／墓地管理費／死亡登記費／
        // 打齋費／退款退回複合名／殮葬津貼補助等分類
        // 名以前跌去預覽預設「購物」。
        "花圈費": "社交", "骨灰龕位": "社交",
        "龕位年費": "社交", "靈位費": "社交",
        "靈位年費": "社交", "墓地管理費": "社交",
        "死亡登記費": "社交", "打齋費": "社交",
        "香燭費": "社交", "骨灰龕退款": "社交",
        "骨灰龕退回": "社交", "墓地退回": "社交",
        "靈位退款": "社交", "靈位退回": "社交",
        "帛金退款": "社交", "帛金退回": "社交",
        "長生店": "社交", "殯儀館": "社交",
        "守夜費": "社交", "出殯費": "社交",
        "火化費": "社交", "土葬費": "社交",
        "墓碑費": "社交", "牌位費": "社交",
        "吉儀": "社交", "解穢酒": "社交",
        "花牌費": "社交", "紙紮費": "社交",
        "祭品費": "社交", "法事費": "社交",
        "殮葬津貼": "薪金", "喪葬補助": "薪金",
        "喪假薪酬": "薪金",
        // Round39：法律分類預設建議其他（跟 parser 慣
        // 例：律師費／訴訟費／法庭罰款／調解仲裁同賠
        // 償金／和解金／退款一律其他，律師薪金一律薪
        // 金），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「法律」分類照用自訂（suggestedMap 唔蓋
        // 過自訂）。
        "法律": "其他", "法律開支": "其他",
        "法律費用": "其他", "律師": "其他",
        "律師費": "其他", "法律諮詢": "其他",
        "法律顧問": "其他", "訴訟": "其他",
        "訴訟費": "其他", "訟費": "其他",
        "法庭費": "其他", "法庭罰款": "其他",
        "罰款": "其他", "調解": "其他",
        "調解費": "其他", "仲裁": "其他",
        "仲裁費": "其他", "法援": "其他",
        "法援分擔費": "其他", "法律援助": "其他",
        "保釋金": "其他", "遺囑": "其他",
        "平安紙": "其他", "離婚律師費": "其他",
        "遺囑律師費": "其他", "賠償金": "其他",
        "和解金": "其他", "收到賠償金": "其他",
        "收到和解金": "其他", "律師費退款": "其他",
        "律師費退回": "其他", "保釋金退回": "其他",
        "收到遺產": "其他",
        "律師薪金": "薪金", "法律顧問收入": "薪金",
        // Round40 compile sweep 修 Round39：法律複合分
        // 類名以前跌去預覽預設「購物」；律師工資／收入
        // 複合名建議薪金，唔好俾其他建議蓋過。
        "法律諮詢費": "其他", "法律顧問費": "其他",
        "律師訂金": "其他", "律師尾款": "其他",
        "律師會年費": "其他", "出庭費": "其他",
        "聆訊費": "其他", "離婚訴訟費": "其他",
        "家事訴訟費": "其他", "遺囑費": "其他",
        "平安紙費": "其他", "持久授權書費": "其他",
        "遺產承辦費": "其他", "入稟費": "其他",
        "小額錢債審裁處": "其他", "勞資審裁處": "其他",
        "勞資審裁處費": "其他", "調解員費": "其他",
        "仲裁員費": "其他", "法援費": "其他",
        "法律援助費": "其他", "法律援助申請費": "其他",
        "破產呈請費": "其他", "清盤呈請費": "其他",
        "合約審閱費": "其他", "宣誓費": "其他",
        "律師樓": "其他", "支付賠償金": "其他",
        "支付和解金": "其他", "訟費補償": "其他",
        "遺產收入": "其他", "法援資助": "其他",
        "法庭費退款": "其他", "法庭費退回": "其他",
        "訴訟費退款": "其他", "訴訟費退回": "其他",
        "調解費退款": "其他", "調解費退回": "其他",
        "仲裁費退款": "其他", "仲裁費退回": "其他",
        "律師訂金退款": "其他", "律師訂金退回": "其他",
        "保釋金退款": "其他",
        "律師工資": "薪金", "律師人工": "薪金",
        "律師收入": "薪金", "律師費收入": "薪金",
        "法律服務收入": "薪金", "法律顧問費收入": "薪金",
        // Round40：保險分類預設建議按性質分（跟 parser
        // 慣例：一般／人壽／儲蓄／旅遊／意外／責任／勞
        // 工／家居火險家居水電、醫療危疾自願醫保醫療、
        // 車保交通、寵物移民雜費、學生教育、婚禮社交、
        // 年金 QDAP 其他、保險代理佣金薪金；家居保險／
        // 火險／醫療保險／車保／外傭保險／學校保險／年
        // 金保費／退休保險上面已建議），唔好跌去預覽預
        // 設嘅「購物」；用戶已有自訂「保險」分類照用自
        // 訂（suggestedMap 唔蓋過自訂）。
        "保險": "家居水電", "保險費": "家居水電",
        "保費": "家居水電", "人壽保險": "家居水電",
        "壽險": "家居水電", "儲蓄保險": "家居水電",
        "投資相連保險": "家居水電", "投連險": "家居水電",
        "意外保險": "家居水電", "旅遊保險": "家居水電",
        "責任保險": "家居水電", "勞工保險": "家居水電",
        "僱員補償保險": "家居水電",
        "團體保險": "家居水電", "商舖保險": "家居水電",
        "按揭保險": "家居水電", "大廈保險": "家居水電",
        "住宅保險": "家居水電", "搬屋保險": "家居水電",
        "法律保險": "家居水電",
        "保險賠償": "家居水電", "人壽保險賠償": "家居水電",
        "保費退款": "家居水電", "保費退回": "家居水電",
        "退保金": "家居水電", "滿期金": "家居水電",
        "保單紅利": "家居水電", "理賠金": "家居水電",
        "住院保險": "醫療", "危疾保險": "醫療",
        "自願醫保": "醫療", "VHIS": "醫療",
        "癌症保險": "醫療", "長期護理保險": "醫療",
        "生育保險": "醫療", "孕婦保險": "醫療",
        "團體醫療保險": "醫療", "醫保": "醫療",
        "危疾": "醫療", "醫療保險賠償": "醫療",
        "危疾賠償": "醫療",
        "汽車保險": "交通", "車輛保險": "交通",
        "車保賠償": "交通", "車保退款": "交通",
        "寵物保險": "雜費",
        "學生保險": "教育", "學童保險": "教育",
        "教育保險": "教育",
        "婚禮保險": "社交", "結婚保險": "社交",
        "QDAP": "其他", "扣稅年金": "其他",
        "延期年金": "其他", "合資格延期年金": "其他",
        "保險佣金": "薪金", "保險代理收入": "薪金",
        "保險經紀收入": "薪金", "保險公司薪金": "薪金",
        // Round41 compile sweep 修 Round40：保險複合分
        // 類名同保險工資收入建議（跟 parser 性質分類一
        // 致），以前跌去預覽預設「購物」／其他。
        "保險顧問費": "家居水電", "保險經紀費": "家居水電",
        "保險代理費": "家居水電", "續保費": "家居水電",
        "首期保費": "家居水電", "續期保費": "家居水電",
        "保費徵費": "家居水電", "退保退款": "家居水電",
        "理賠款": "家居水電", "保單派息": "家居水電",
        "生存金": "家居水電", "期滿金": "家居水電",
        "意外賠償": "家居水電",
        "家居保險退款": "家居水電", "家居保險退回": "家居水電",
        "旅遊保險退款": "家居水電", "旅遊保險退回": "家居水電",
        "人壽保險退款": "家居水電", "人壽保險退回": "家居水電",
        "意外保險退款": "家居水電", "意外保險退回": "家居水電",
        "住院賠償": "醫療", "醫療賠償": "醫療",
        "醫療保險退款": "醫療", "醫療保險退回": "醫療",
        "車保退回": "交通",
        "寵物保險賠償": "雜費", "寵物保險退款": "雜費",
        "寵物保險退回": "雜費",
        "學生保險退款": "教育", "學生保險退回": "教育",
        "學校保險退款": "教育", "學校保險退回": "教育",
        "保險工資": "薪金", "保險收入": "薪金",
        "保險員工薪金": "薪金", "理財顧問佣金": "薪金",
        // Round41：健身分類預設建議按性質分（跟 parser
        // 慣例：健身／瑜伽／普拉提／私人教練／康文署場
        // 地／賽事報名娛樂、用品購物、教練課程教育、運
        // 動治療醫療、教練收入同健身津貼薪金），唔好跌
        // 去預覽預設嘅「購物」；用戶已有自訂「健身」分
        // 類照用自訂（suggestedMap 唔蓋過自訂）。
        "健身": "娛樂", "健身開支": "娛樂",
        "健身月費": "娛樂", "健身年費": "娛樂",
        "健身會籍": "娛樂", "健身中心": "娛樂",
        "健身室": "娛樂", "瑜伽": "娛樂",
        "瑜珈": "娛樂", "瑜伽堂": "娛樂",
        "普拉提": "娛樂", "私人教練": "娛樂",
        "健身教練": "娛樂", "康文署": "娛樂",
        "體育館": "娛樂", "羽毛球場": "娛樂",
        "網球場": "娛樂", "游泳池": "娛樂",
        "馬拉松": "娛樂", "馬拉松報名": "娛樂",
        "運動": "娛樂", "運動開支": "娛樂",
        "健身退款": "娛樂", "健身月費退款": "娛樂",
        "會籍退款": "娛樂", "瑜伽退款": "娛樂",
        "場地租用退款": "娛樂",
        "健身用品": "購物", "運動用品": "購物",
        "瑜伽墊": "購物", "蛋白粉": "購物",
        "運動鞋": "購物",
        "健身教練課程": "教育", "瑜伽導師課程": "教育",
        "運動治療": "醫療",
        "健身教練收入": "薪金", "私人教練收入": "薪金",
        "瑜伽導師收入": "薪金", "教練收入": "薪金",
        "健身津貼": "薪金", "運動津貼": "薪金",
        // Round42 compile sweep 修 Round41：健身退回複
        // 合分類名建議娛樂（跟 parser 性質分類一致），
        // 以前跌去預覽預設「購物」／其他。
        "健身退回": "娛樂", "健身月費退回": "娛樂",
        "健身會籍退回": "娛樂", "會籍退回": "娛樂",
        "會費退回": "娛樂", "瑜伽退回": "娛樂",
        "瑜伽堂退回": "娛樂", "普拉提退回": "娛樂",
        "私人教練退回": "娛樂", "場地租用退回": "娛樂",
        "馬拉松報名退回": "娛樂",
        // Round42 compile sweep 修 Round41：健身退款複
        // 合分類名同場地用品課程治療薪金建議（跟 parser
        // 性質分類一致），以前跌去預覽預設「購物」。
        "健身年費退款": "娛樂", "普拉提退款": "娛樂",
        "私人教練退款": "娛樂", "康文署退款": "娛樂",
        "會費退款": "娛樂", "瑜伽堂退款": "娛樂",
        "場地租用": "娛樂", "健身堂費": "娛樂",
        "入會費": "娛樂", "會籍費": "娛樂",
        "續會費": "娛樂", "壁球場": "娛樂",
        "攀石": "娛樂", "泰拳": "娛樂",
        "保齡": "娛樂", "溜冰": "娛樂",
        "健身按金": "娛樂", "健身預繳": "娛樂",
        "啞鈴": "購物", "跑鞋": "購物",
        "泳衣": "購物",
        "普拉提導師課程": "教育",
        "兒童瑜伽班": "教育",
        "運動復康": "醫療",
        "健身工資": "薪金", "健身收入": "薪金",
        "教練佣金": "薪金",
        // Round42：興趣分類預設建議按性質分（跟 parser
        // 慣例：工作坊堂費營地門票體驗娛樂、樂器用品器
        // 材購物、導師認證課程教育、導師收入同興趣津貼
        // 薪金），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「興趣」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。兒童「興趣班」照舊教育，唔入呢度。
        "興趣": "娛樂", "興趣開支": "娛樂",
        "興趣堂": "娛樂", "興趣堂費": "娛樂",
        "工作坊": "娛樂", "工作坊費": "娛樂",
        "陶藝": "娛樂", "陶藝工作坊": "娛樂",
        "花藝": "娛樂", "烹飪": "娛樂",
        "烘焙": "娛樂", "鋼琴堂": "娛樂",
        "結他堂": "娛樂", "音樂堂": "娛樂",
        "舞蹈堂": "娛樂", "書法": "娛樂",
        "露營": "娛樂", "營地費": "娛樂",
        "行山": "娛樂", "釣魚": "娛樂",
        "潛水": "娛樂", "密室逃脫": "娛樂",
        "劇本殺": "娛樂", "博物館門票": "娛樂",
        "展覽門票": "娛樂", "演奏會門票": "娛樂",
        "工作坊退款": "娛樂", "工作坊退回": "娛樂",
        "興趣堂退款": "娛樂", "營地費退款": "娛樂",
        "門票退款": "娛樂", "門票退回": "娛樂",
        "興趣用品": "購物", "樂器": "購物",
        "鋼琴": "購物", "結他": "購物",
        "小提琴": "購物", "相機": "購物",
        "鏡頭": "購物", "模型": "購物",
        "帳篷": "購物", "露營用品": "購物",
        "行山鞋": "購物", "魚竿": "購物",
        "畫具": "購物", "黑膠唱片": "購物",
        "耳機": "購物", "盆栽": "購物",
        "桌遊": "購物",
        "鋼琴導師課程": "教育", "樂理課程": "教育",
        "品酒課程": "教育", "咖啡師課程": "教育",
        "興趣導師收入": "薪金", "鋼琴老師收入": "薪金",
        "教琴收入": "薪金", "工作坊收入": "薪金",
        "興趣津貼": "薪金",
        // Round43：餐飲分類預設建議按性質分（跟 parser
        // 慣例：茶餐廳大排檔點心糖水外賣火鍋咖啡手搖餐
        // 券到會餐飲、買餸食材超市、廚具餐具咖啡豆茶葉
        // 酒舖購物、烹飪班廚藝課程教育、壽宴生日宴社
        // 交、餐廳入貨食材入貨雜費、廚師收入餐飲津貼薪
        // 金），唔好跌去預覽預設嘅「購物」；用戶已有自
        // 訂「飲食」分類照用自訂（suggestedMap 唔蓋過自
        // 訂）。「飲食」本身 Round11 已自動對餐飲。
        "外食": "餐飲", "餐費": "餐飲", "伙食": "餐飲",
        "茶餐廳": "餐飲", "大排檔": "餐飲",
        "點心": "餐飲", "飲茶": "餐飲", "糖水": "餐飲",
        "甜品": "餐飲", "外賣": "餐飲", "火鍋": "餐飲",
        "燒肉": "餐飲", "壽司": "餐飲", "拉麵": "餐飲",
        "咖啡": "餐飲", "手搖": "餐飲", "奶茶": "餐飲",
        "麵包": "餐飲", "蛋糕": "餐飲", "盆菜": "餐飲",
        "到會": "餐飲", "餐券": "餐飲", "食券": "餐飲",
        "餐飲退款": "餐飲", "外賣退款": "餐飲",
        "買餸": "超市", "餸菜": "超市", "食材": "超市",
        "廚具": "購物", "餐具": "購物",
        "咖啡豆": "購物", "茶葉": "購物", "酒舖": "購物",
        "烹飪班": "教育", "廚藝課程": "教育",
        "壽宴": "社交", "生日宴": "社交",
        "餐廳入貨": "雜費", "食材入貨": "雜費",
        "餐廳收入": "薪金", "廚師收入": "薪金",
        "餐飲津貼": "薪金", "膳食津貼": "薪金",
        // Round44：買餸分類預設建議按性質分（跟 parser
        // 慣例：超市街市菜檔雜貨日用品食材一律超市、超
        // 市入貨街市檔租雜費、超市收入菜檔收入買餸津貼
        // 薪金），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「買餸」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。「超市」本身係分類名，唔使入表。
        "街市": "超市", "菜檔": "超市",
        "肉檔": "超市", "魚檔": "超市",
        "雜貨": "超市", "日用品": "超市",
        "蔬菜": "超市", "生果": "超市",
        "水果": "超市", "肉類": "超市",
        "海鮮": "超市", "超市開支": "超市",
        "買餸開支": "超市", "超市送貨費": "超市",
        "超市會員費": "超市", "超市禮券": "超市",
        "超市退款": "超市", "買餸退款": "超市",
        "超市入貨": "雜費", "街市檔租": "雜費",
        "超市租金": "雜費", "超市人工": "雜費",
        "超市收入": "薪金", "菜檔收入": "薪金",
        "買餸津貼": "薪金", "超市津貼": "薪金",
        // Round45：日常交通分類預設建議按性質分（跟
        // parser 慣例：港鐵巴士小巴電車渡輪的士車費月
        // 票一律交通、的士車租小巴租金雜費、交通補貼
        // 車船津貼司機收入薪金），唔好跌去預覽預設嘅
        // 「購物」；用戶已有自訂「交通費」分類照用自訂
        // （suggestedMap 唔蓋過自訂）。「交通」本身係
        // 分類名，唔使入表。
        "車費": "交通", "交通費": "交通",
        "乘車費": "交通", "通勤費": "交通",
        "港鐵": "交通", "輕鐵": "交通",
        "巴士": "交通", "小巴": "交通",
        "電車": "交通", "渡輪": "交通",
        "的士": "交通", "月票": "交通",
        "全月通": "交通", "都會票": "交通",
        "高鐵": "交通", "車費退款": "交通",
        "月票退款": "交通", "的士車租": "雜費",
        "小巴租金": "雜費", "交通補貼": "薪金",
        "交通津貼": "薪金",
        "的士司機收入": "薪金",
        "巴士司機收入": "薪金",
        // Round46 compile sweep 修 Round45：退回複合分
        // 類名、品牌退款、交通開支／專線小巴天星小輪
        // 車票船票建議交通，的士租金車隊租金雜費，司
        // 機工資港鐵工資乘車津貼薪金，唔好跌去「購物
        // ／其他」。
        "車費退回": "交通", "月票退回": "交通",
        "交通退回": "交通", "港鐵退款": "交通",
        "港鐵退回": "交通", "巴士退款": "交通",
        "的士退款": "交通", "全月通退款": "交通",
        "交通開支": "交通", "專線小巴": "交通",
        "天星小輪": "交通", "新渡輪": "交通",
        "金巴": "交通", "穿梭巴士": "交通",
        "車票": "交通", "船票": "交通",
        "的士租金": "雜費", "車隊租金": "雜費",
        "司機工資": "薪金", "港鐵工資": "薪金",
        "乘車津貼": "薪金",
        // Round46：水電煤寬頻電話分類預設建議按性質分
        // （跟 parser 慣例：中電港燈煤氣水務寬頻電話
        // 電費水費一律家居水電、商舖水電電訊公司租金
        // 人工雜費、電費補貼員工薪金薪金），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「水電費」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        // 「家居水電」本身係分類名，唔使入表。
        "電費": "家居水電", "水費": "家居水電",
        "煤氣費": "家居水電", "水電費": "家居水電",
        "水電煤": "家居水電", "寬頻費": "家居水電",
        "寬頻": "家居水電", "上網費": "家居水電",
        "電話費": "家居水電", "固網電話費": "家居水電",
        "手提電話費": "家居水電", "手機月費": "家居水電",
        "漫遊費": "家居水電", "中電": "家居水電",
        "港燈": "家居水電", "煤氣": "家居水電",
        "水務署": "家居水電", "香港寬頻": "家居水電",
        "網上行": "家居水電", "數碼通": "家居水電",
        "中國移動香港": "家居水電",
        "電費退款": "家居水電", "寬頻退款": "家居水電",
        "電費按金退回": "家居水電",
        "商舖水電費": "雜費", "公司水電費": "雜費",
        "電訊公司人工": "雜費",
        "電費補貼": "薪金", "電費紓緩": "薪金",
        "中電員工薪金": "薪金",
        // Round47 compile sweep 修 Round46：「上網費津
        // 貼」Round37 已入表，Round46 再加一次變
        // dictionary literal 重複 key，Swift 直接
        // compile error，刪走重複嗰個。順手補退回回
        // 贈／品牌全名／商用／工資收入分類建議，唔好
        // 跌去「購物／其他」。
        "電費退回": "家居水電", "水費退回": "家居水電",
        "煤氣費退回": "家居水電",
        "寬頻退回": "家居水電",
        "電話費退款": "家居水電",
        "電話費退回": "家居水電",
        "中電退款": "家居水電", "中電退回": "家居水電",
        "港燈退款": "家居水電",
        "水務署退款": "家居水電",
        "香港寬頻退款": "家居水電",
        "電費回贈": "家居水電", "寬頻回贈": "家居水電",
        "水費回贈": "家居水電",
        "香港電燈": "家居水電", "中華電力": "家居水電",
        "香港中華煤氣": "家居水電",
        "煤氣公司": "家居水電", "香港電訊": "家居水電",
        "中國移動": "家居水電", "有線寬頻": "家居水電",
        "寬頻月費": "家居水電",
        "流動電話費": "家居水電", "固網費": "家居水電",
        "數據費": "家居水電", "上台費": "家居水電",
        "轉台費": "家居水電", "電訊費": "家居水電",
        "水電煤費": "家居水電",
        "公用事業費": "家居水電",
        "電費按金": "家居水電", "寬頻按金": "家居水電",
        "租客水電費": "家居水電",
        "水電開支": "家居水電", "公用事業": "家居水電",
        "電話月費": "家居水電",
        "商舖電費": "雜費", "寫字樓水電費": "雜費",
        "店舖水電費": "雜費", "電訊舖租金": "雜費",
        "電話舖租金": "雜費", "寬頻公司租金": "雜費",
        "寬頻公司人工": "雜費", "電訊公司租金": "雜費",
        "中電工資": "薪金", "港燈工資": "薪金",
        "港燈薪金": "薪金", "水務署薪金": "薪金",
        "煤氣公司薪金": "薪金", "電訊公司薪金": "薪金",
        "香港寬頻薪金": "薪金", "數碼通薪金": "薪金",
        "水費補貼": "薪金", "寬頻補貼": "薪金",
        "電話費補貼": "薪金", "電費津貼": "薪金",
        "中電收入": "薪金", "寬頻收入": "薪金",
        // Round47：購物品零售分類預設建議按性質分（跟
        // parser 慣例：百貨商場網購電器傢俬一律購物、
        // 買衫衫褲鞋襪手袋服飾、化妝品護膚品香水美
        // 容、零售租金人工雜費、購物津貼售貨員薪金薪
        // 金），唔好跌去預覽預設嘅「購物」以外；用戶
        // 已有自訂「網購」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。「購物」本身係分類名，唔使入
        // 表；「服飾／美容」舊建議購物唔改，避免重複
        // key。
        "網購": "購物", "購物開支": "購物",
        "百貨": "購物", "百貨公司": "購物",
        "商場購物": "購物", "崇光": "購物",
        "連卡佛": "購物", "永安百貨": "購物",
        "千色店": "購物", "卓悅": "購物",
        "卡萊美": "購物", "淘寶": "購物",
        "天貓": "購物", "京東": "購物",
        "海港城": "購物", "太古廣場": "購物",
        "又一城": "購物", "朗豪坊": "購物",
        "電器": "購物", "家電": "購物",
        "電子產品": "購物", "手提電腦": "購物",
        "平板電腦": "購物", "智能手錶": "購物",
        "遊戲機": "購物", "雪櫃": "購物",
        "洗衣機": "購物", "冷氣機": "購物",
        "電視機": "購物", "梳化": "購物",
        "床單": "購物", "枕頭": "購物",
        "毛巾": "購物", "收納箱": "購物",
        "手信": "購物", "花束": "購物",
        "鮮花": "購物", "購物退款": "購物",
        "網購退款": "購物", "退貨退款": "購物",
        "退貨": "購物", "訂單退款": "購物",
        "買衫": "服飾", "衫褲鞋襪": "服飾",
        "衣物": "服飾", "衣服": "服飾",
        "外套": "服飾", "牛仔褲": "服飾",
        "連身裙": "服飾", "波鞋": "服飾",
        "皮鞋": "服飾", "高踭鞋": "服飾",
        "手袋": "服飾", "背囊": "服飾",
        "買衫退款": "服飾",
        "化妝品": "美容", "護膚品": "美容",
        "香水": "美容", "口紅": "美容",
        "粉底": "美容", "面膜": "美容",
        "防曬": "美容", "美容院": "美容",
        "理髮": "美容", "化妝品退款": "美容",
        "零售店租金": "雜費", "商舖租金": "雜費",
        "專櫃租金": "雜費", "商場租金": "雜費",
        "零售人工": "雜費",
        "購物津貼": "薪金", "服飾津貼": "薪金",
        "置裝津貼": "薪金", "售貨員薪金": "薪金",
        "店員薪金": "薪金", "零售員工薪金": "薪金",
        // Round48 compile sweep 修 Round47：回贈退回
        // ／品牌全名商場／商用人工／工資收入佣金獎
        // 金補貼分類建議缺失，唔好跌去「購物／其
        // 他」（跟 Round47 修水電 CSV 一樣；新 key
        // 已核對 suggestedMap 冇重複）。
        "購物回贈": "購物", "網購回贈": "購物",
        "淘寶回贈": "購物", "崇光回贈": "購物",
        "豐澤回贈": "購物", "莎莎回贈": "購物",
        "電器回贈": "購物", "退貨回贈": "購物",
        "訂單回贈": "購物", "買衫回贈": "服飾",
        "化妝品回贈": "美容",
        "網購退回": "購物", "購物退回": "購物",
        "退貨退回": "購物", "訂單退回": "購物",
        "商戶退回": "購物", "電器退回": "購物",
        "傢俬退回": "購物", "京東退回": "購物",
        "天貓退回": "購物", "拼多多退回": "購物",
        "宜家退回": "購物", "屈臣氏退回": "購物",
        "萬寧退回": "購物", "買衫退回": "服飾",
        "手袋退回": "服飾", "波鞋退回": "服飾",
        "服飾退回": "服飾", "化妝品退回": "美容",
        "永安": "購物", "先施": "購物",
        "裕華": "購物", "時代廣場": "購物",
        "希慎廣場": "購物", "德福廣場": "購物",
        "奧海城": "購物", "新城市廣場": "購物",
        "松本清": "購物", "中原電器": "購物",
        "電器幫": "購物", "衛訊": "購物",
        "優衣庫": "購物", "佐丹奴": "購物",
        "周大福": "購物", "六福": "購物",
        "周生生": "購物", "無印良品": "購物",
        "名創優品": "購物", "日本城": "購物",
        "實惠": "購物", "迪卡儂": "購物",
        "店舖人工": "雜費", "商場人工": "雜費",
        "專櫃人工": "雜費", "百貨公司人工": "雜費",
        "崇光工資": "薪金", "京東工資": "薪金",
        "淘寶工資": "薪金", "莎莎工資": "薪金",
        "豐澤工資": "薪金", "宜家工資": "薪金",
        "百貨公司工資": "薪金", "商場工資": "薪金",
        "零售工資": "薪金", "崇光收入": "薪金",
        "京東收入": "薪金", "淘寶收入": "薪金",
        "莎莎收入": "薪金", "豐澤收入": "薪金",
        "售貨員收入": "薪金", "店員收入": "薪金",
        "零售收入": "薪金", "售貨員佣金": "薪金",
        "店員佣金": "薪金", "零售佣金": "薪金",
        "崇光佣金": "薪金", "售貨員獎金": "薪金",
        "店員獎金": "薪金", "崇光獎金": "薪金",
        "購物補貼": "薪金", "服飾補貼": "薪金",
        // Round48：娛樂分類預設建議按性質分（跟
        // parser 慣例：戲院演唱會主題公園 KTV 機
        // 舖課金投注一律娛樂、串流影視音樂訂閱、周
        // 邊紀念品購物、娛樂場所租金人工雜費、娛樂
        // 津貼售票員薪金薪金），唔好跌去預覽預設嘅
        // 「購物」；用戶已有自訂「戲飛」分類照用自
        // 訂（suggestedMap 唔蓋過自訂）。「娛樂」本
        // 身係分類名，唔使入表；「門票退款」Round42
        // 已入表，唔重複加。
        "娛樂開支": "娛樂", "戲飛": "娛樂",
        "電影票": "娛樂", "睇戲": "娛樂",
        "演唱會": "娛樂", "音樂會": "娛樂",
        "音樂劇": "娛樂", "話劇": "娛樂",
        "舞台劇": "娛樂", "歌劇": "娛樂",
        "劇院": "娛樂", "主題公園": "娛樂",
        "迪士尼": "娛樂", "海洋公園": "娛樂",
        "城市售票網": "娛樂", "紅館": "娛樂",
        "唱K": "娛樂", "卡拉OK": "娛樂",
        "機舖": "娛樂", "課金": "娛樂",
        "遊戲課金": "娛樂", "打麻雀": "娛樂",
        "展覽": "娛樂", "博物館": "娛樂",
        "投注": "娛樂", "六合彩": "娛樂",
        "賽馬": "娛樂", "戲院退款": "娛樂",
        "演唱會退款": "娛樂", "中獎": "娛樂",
        "Netflix": "訂閱", "串流訂閱": "訂閱",
        "演唱會周邊": "購物", "紀念品": "購物",
        "戲院租金": "雜費", "戲院人工": "雜費",
        "娛樂津貼": "薪金", "售票員薪金": "薪金",
        // Round49 compile sweep 修 Round48：回贈退
        // 回／品牌全名／商用租金人工／工資收入補
        // 貼分類建議缺失，唔好跌去「購物／其他」
        // （跟 Round48 修購物 CSV 一樣；新 key 已
        // 核對 suggestedMap 冇重複）。
        "娛樂回贈": "娛樂", "戲飛回贈": "娛樂",
        "演唱會回贈": "娛樂", "門票回贈": "娛樂",
        "戲院回贈": "娛樂", "課金回贈": "娛樂",
        "Netflix回贈": "訂閱",
        "周邊回贈": "購物", "紀念品回贈": "購物",
        "戲飛退回": "娛樂", "戲院退回": "娛樂",
        "演唱會退回": "娛樂",
        "課金退回": "娛樂", "迪士尼退回": "娛樂",
        "Netflix退回": "訂閱",
        "周邊退款": "購物", "周邊退回": "購物",
        "紀念品退款": "購物", "紀念品退回": "購物",
        "英皇戲院": "娛樂", "嘉禾院線": "娛樂",
        "百老匯院線": "娛樂", "快達票": "娛樂",
        "KTV租金": "雜費", "機舖人工": "雜費",
        "英皇戲院工資": "薪金", "迪士尼工資": "薪金",
        "海洋公園工資": "薪金", "戲院工資": "薪金",
        "售票員收入": "薪金", "演員收入": "薪金",
        "娛樂補貼": "薪金",
        // Round49：美容分類預設建議按性質分（跟
        // parser 慣例：美容院髮廊美甲 facial 脫毛
        // 醫美化妝品一律美容、美容院髮廊租金人工雜
        // 費、美容津貼美容師薪金薪金），唔好跌去預
        // 覽預設嘅「購物」；用戶已有自訂「剪髮」分
        // 類照用自訂（suggestedMap 唔蓋過自訂）。
        // 「美容」舊建議購物唔改，避免重複 key；
        // 「化妝品／香水」Round47 已入表，唔重複加。
        "美容開支": "美容", "美容療程": "美容",
        "facial": "美容", "剪髮": "美容",
        "洗剪吹": "美容", "染髮": "美容",
        "電髮": "美容", "美甲": "美容",
        "脫毛": "美容", "激光脫毛": "美容",
        "種睫毛": "美容", "紋眉": "美容",
        "化妝": "美容", "美妝": "美容",
        "精華": "美容", "卸妝": "美容",
        "護膚": "美容", "醫美": "美容",
        "紋身": "美容", "美容套票": "美容",
        "纖體": "美容", "水療": "美容",
        "足浴": "美容", "Sephora": "美容",
        "資生堂": "美容", "雅詩蘭黛": "美容",
        "蘭蔻": "美容", "植村秀": "美容",
        "歐萊雅": "美容", "美容退款": "美容",
        "剪髮退款": "美容", "facial退款": "美容",
        "美容回贈": "美容",
        "美容院租金": "雜費", "髮廊租金": "雜費",
        "美容院人工": "雜費",
        "美容津貼": "薪金", "美容師薪金": "薪金",
        "髮型師薪金": "薪金", "化妝師薪金": "薪金",
        "美容師工資": "薪金", "美容補貼": "薪金",
        // Round50 compile sweep 修 Round49：回贈退
        // 回／品牌全名／商用租金人工／工資收入補貼
        // 分類建議缺失，唔好跌去「購物／其他」（跟
        // Round49 修娛樂 CSV 一樣；新 key 已核對
        // suggestedMap 冇重複）。
        "剪髮回贈": "美容", "facial回贈": "美容",
        "美甲回贈": "美容", "脫毛回贈": "美容",
        "香水回贈": "美容", "Sephora回贈": "美容",
        "Sephora退回": "美容",
        "資生堂回贈": "美容", "資生堂退回": "美容",
        "美容院退款": "美容", "髮廊退款": "美容",
        "醫美退款": "美容",
        "美甲店租金": "雜費", "美甲店人工": "雜費",
        "髮廊人工": "雜費",
        "資生堂工資": "薪金", "雅詩蘭黛工資": "薪金",
        "Sephora工資": "薪金", "Sephora收入": "薪金",
        "美容院工資": "薪金", "美容院收入": "薪金",
        "美甲師工資": "薪金", "美甲師收入": "薪金",
        "理髮師工資": "薪金",
        // Round50：醫療分類預設建議按性質分（跟
        // parser 慣例：醫院診所藥房睇醫生診金藥費牙
        // 醫中醫體檢疫苗一律醫療、診所藥房租金人工
        // 雜費、醫療津貼醫生護士薪金薪金），唔好跌
        // 去預覽預設嘅「購物」；用戶已有自訂「睇醫
        // 生」分類照用自訂（suggestedMap 唔蓋過自
        // 訂）。「藥費／保健／醫療保險」Round19 已
        // 入表，唔重複加。
        "醫療開支": "醫療", "醫療費": "醫療",
        "睇醫生": "醫療", "診金": "醫療",
        "門診": "醫療", "急症室": "醫療",
        "住院": "醫療", "手術費": "醫療",
        "牙醫": "醫療", "牙科": "醫療",
        "補牙": "醫療", "洗牙": "醫療",
        "中醫": "醫療", "針灸": "醫療",
        "推拿": "醫療", "脊醫": "醫療",
        "物理治療": "醫療", "驗身": "醫療",
        "身體檢查": "醫療", "體檢": "醫療",
        "抽血": "醫療", "化驗": "醫療",
        "疫苗": "醫療", "流感針": "醫療",
        "配眼鏡": "醫療", "隱形眼鏡": "醫療",
        "助聽器": "醫療", "輪椅": "醫療",
        "救護車": "醫療", "醫療券": "醫療",
        "藥房": "醫療", "診所": "醫療",
        "醫院": "醫療", "養和醫院": "醫療",
        "仁安醫院": "醫療", "卓健": "醫療",
        "醫思": "醫療", "醫療退款": "醫療",
        "診金退款": "醫療", "藥費退款": "醫療",
        "醫療回贈": "醫療",
        "診所租金": "雜費", "藥房租金": "雜費",
        "診所人工": "雜費",
        "醫療津貼": "薪金", "醫生薪金": "薪金",
        "護士薪金": "薪金", "醫療補貼": "薪金",
        // Round51 compile sweep 修 Round50：回贈退
        // 回／品牌裸名／商用租金人工／工資收入佣
        // 金分類建議缺失，唔好跌去「購物／其他」
        // （跟 Round50 修美容 CSV 一樣；新 key 已
        // 核對 suggestedMap 冇重複）。
        "睇醫生回贈": "醫療", "診金回贈": "醫療",
        "藥費回贈": "醫療", "補牙回贈": "醫療",
        "牙醫回贈": "醫療", "中醫回贈": "醫療",
        "體檢回贈": "醫療", "疫苗回贈": "醫療",
        "養和回贈": "醫療", "養和退回": "醫療",
        "養和退款": "醫療", "卓健回贈": "醫療",
        "卓健退款": "醫療", "卓健退回": "醫療",
        "推拿退款": "醫療", "脊醫退款": "醫療",
        "洗牙退款": "醫療", "醫療": "醫療",
        "養和": "醫療", "仁安": "醫療",
        "聖保祿": "醫療", "港怡": "醫療",
        "余仁生": "醫療", "位元堂": "醫療",
        "華潤堂": "醫療", "龍豐": "醫療",
        "眼鏡88": "醫療", "希瑪眼科": "醫療",
        "醫院租金": "雜費", "醫院人工": "雜費",
        "藥房人工": "雜費", "診所牌照": "雜費",
        "養和工資": "薪金", "養和收入": "薪金",
        "卓健工資": "薪金", "卓健收入": "薪金",
        "護士工資": "薪金", "牙醫工資": "薪金",
        "醫院薪金": "薪金", "診所薪金": "薪金",
        "藥房工資": "薪金", "醫生佣金": "薪金",
        "護士佣金": "薪金", "醫療工資": "薪金",
        "醫療收入": "薪金", "醫療薪金": "薪金",
        // Round51：寵物分類預設建議按性質分（跟
        // parser 慣例：寵物毛孩貓糧獸醫寵物美容寄宿
        // 一律雜費、寵物店獸醫診所租金人工雜費、寵
        // 物津貼獸醫薪金薪金），唔好跌去預覽預設嘅
        // 「購物」；用戶已有自訂「毛孩」分類照用自
        // 訂（suggestedMap 唔蓋過自訂）。「寵物／貓
        // 咪／狗狗／獸醫／寵物美容／貓糧／狗糧」
        // Round18 已入表，唔重複加。
        "寵物開支": "雜費", "毛孩": "雜費",
        "貓主子": "雜費", "主子開支": "雜費",
        "貓咪開支": "雜費", "狗狗開支": "雜費",
        "動物醫院": "雜費", "寵物醫療": "雜費",
        "寵物疫苗": "雜費", "貓疫苗": "雜費",
        "狗疫苗": "雜費", "絕育": "雜費",
        "狗牌": "雜費", "寵物牌照": "雜費",
        "漁護署": "雜費", "寵物沖涼": "雜費",
        "剪毛": "雜費", "寵物寄宿": "雜費",
        "寵物酒店": "雜費", "寵物託管": "雜費",
        "寵物保姆": "雜費", "放狗": "雜費",
        "寵物訓練": "雜費", "寵物的士": "雜費",
        "寵物店": "雜費", "寵物糧": "雜費",
        "寵物零食": "雜費", "寵物玩具": "雜費",
        "貓砂": "雜費", "貓樹": "雜費",
        "貓罐頭": "雜費", "魚糧": "雜費",
        "倉鼠": "雜費", "水族": "雜費",
        "魚缸": "雜費", "寵物驅蟲": "雜費",
        "跳蚤": "雜費", "心絲蟲": "雜費",
        "寵物領養": "雜費", "領養費": "雜費",
        "買貓": "雜費", "買狗": "雜費",
        "寵物火化": "雜費", "寵物善終": "雜費",
        "小佩": "雜費", "Q-PETS": "雜費",
        "Whiskers N Paws": "雜費",
        "寵物國度": "雜費", "愛護動物協會": "雜費",
        "SPCA": "雜費", "寵物退款": "雜費",
        "貓糧退款": "雜費", "獸醫退款": "雜費",
        "寵物回贈": "雜費", "貓糧回贈": "雜費",
        "寵物店租金": "雜費", "獸醫診所租金": "雜費",
        "寵物店人工": "雜費",
        "寵物津貼": "薪金", "獸醫薪金": "薪金",
        "獸醫工資": "薪金", "寵物美容師工資": "薪金",
        "寵物店工資": "薪金", "寵物店收入": "薪金",
        "寵物補貼": "薪金",
        // Round52 sweep 修 Round51：品牌工資收入、
        // 毛孩絕育回贈退回分類建議缺失，唔好跌去
        // 「購物／其他」（新 key 已核對 suggestedMap
        // 冇重複）。
        "寵物國度工資": "薪金", "寵物國度收入": "薪金",
        "愛護動物協會工資": "薪金", "SPCA工資": "薪金",
        "毛孩回贈": "雜費", "毛孩退回": "雜費",
        "絕育退款": "雜費", "絕育回贈": "雜費",
        "狗牌退款": "雜費", "貓砂回贈": "雜費",
        "小佩退回": "雜費", "寵物寄宿回贈": "雜費",
        // Round52 sweep 補：狗糧小佩回贈退回、品
        // 牌裸名、商用人工租金、小佩獸醫工資建議
        // 缺失（新 key 已核對 suggestedMap 冇重
        // 複）。
        "狗糧退款": "雜費", "狗糧回贈": "雜費",
        "狗糧退回": "雜費", "貓糧退回": "雜費",
        "獸醫回贈": "雜費", "寵物美容退款": "雜費",
        "小佩退款": "雜費", "小佩回贈": "雜費",
        "毛孩退款": "雜費", "寵物國度退款": "雜費",
        "寵物城": "雜費", "PetsOrder": "雜費",
        "PETKIT": "雜費", "城大動物醫療中心": "雜費",
        "Royal Canin": "雜費", "偉嘉": "雜費",
        "獸醫診所人工": "雜費",
        "寵物美容店租金": "雜費",
        "寵物美容店人工": "雜費",
        "小佩工資": "薪金", "小佩收入": "薪金",
        "小佩佣金": "薪金", "獸醫收入": "薪金",
        "獸醫佣金": "薪金",
        "寵物美容師薪金": "薪金",
        "寵物美容師收入": "薪金",
        "寵物保姆收入": "薪金", "放狗工資": "薪金",
        // Round52：社交分類預設建議按性質分（跟
        // parser 慣例：利是紅包聚會派對送禮夾錢團年
        // 飯一律社交、派對聚會場地租金人工雜費、社
        // 交津貼開工利是薪金），唔好跌去預覽預設嘅
        // 「購物」；用戶已有自訂「利是」分類照用自
        // 訂（suggestedMap 唔蓋過自訂）。「人情／禮
        // 金／賀禮／壽宴」既有輪次已入表，唔重複加。
        "社交開支": "社交", "社交支出": "社交",
        "社交費": "社交", "社交活動": "社交",
        "社交": "社交", "利是": "社交",
        "派利是": "社交", "利是錢": "社交",
        "紅包": "社交", "派紅包": "社交",
        "人情費": "社交", "喜酒": "社交",
        "飲喜酒": "社交", "聚會": "社交",
        "聚會費": "社交", "聚餐": "社交",
        "聚餐費": "社交", "朋友聚會": "社交",
        "同事聚餐": "社交", "同學聚會": "社交",
        "飯局": "社交", "派對": "社交",
        "派對費": "社交", "生日派對": "社交",
        "生日會": "社交", "慶生": "社交",
        "歡送會": "社交", "迎新會": "社交",
        "慶功宴": "社交", "散水宴": "社交",
        "團年飯": "社交", "開年飯": "社交",
        "春茗": "社交", "公司晚宴": "社交",
        "送禮": "社交", "送禮費": "社交",
        "生日禮物": "社交", "聖誕禮物": "社交",
        "交換禮物": "社交", "情人節禮物": "社交",
        "母親節禮物": "社交", "父親節禮物": "社交",
        "賀年禮盒": "社交", "送月餅": "社交",
        "慰問金": "社交", "探病慰問": "社交",
        "夾錢": "社交", "AA制": "社交",
        "請客": "社交", "請食飯": "社交",
        "同學會費": "社交", "同學會": "社交",
        "社團會費": "社交", "工會會費": "社交",
        "收利是": "社交", "收到利是": "社交",
        "利是收入": "社交", "逗利是": "社交",
        "收紅包": "社交", "紅包收入": "社交",
        "聚會退款": "社交", "派對退款": "社交",
        "送禮退款": "社交",
        "派對場地租金": "雜費", "聚會場地租金": "雜費",
        "派對公司租金": "雜費", "派對公司人工": "雜費",
        "社交津貼": "薪金", "社交補貼": "薪金",
        "開工利是": "薪金", "活動統籌薪金": "薪金",
        "派對公司工資": "薪金", "派對公司收入": "薪金",
        // Round53 sweep 修 Round52：回贈退回／統籌
        // 司儀工資分類建議缺失，唔好跌去「其他」
        // （新 key 已核對 suggestedMap 冇重複）。
        "利是回贈": "社交", "紅包回贈": "社交",
        "聚會回贈": "社交", "聚餐回贈": "社交",
        "派對回贈": "社交", "送禮回贈": "社交",
        "生日禮物退款": "社交",
        "生日禮物回贈": "社交",
        "團年飯回贈": "社交", "夾錢退款": "社交",
        "聚餐退款": "社交", "利是退回": "社交",
        "社交工資": "薪金", "社交佣金": "薪金",
        "派對公司獎金": "薪金",
        "派對統籌工資": "薪金",
        "活動統籌工資": "薪金",
        "活動統籌收入": "薪金",
        "活動司儀工資": "薪金",
        // Round61：節日／利是分類建議（送禮生日飯
        // 社交、僱主利是薪金、節日食品餐飲、年貨超
        // 市），跟 parser 慣例。
        "節日禮物": "社交", "節日禮盒": "社交",
        "節日送禮": "社交", "節日開支": "社交",
        "中秋禮盒": "社交", "中秋送禮": "社交",
        "端午禮盒": "社交", "新年禮盒": "社交",
        "賀年禮品": "社交", "賀年送禮": "社交",
        "拜年禮物": "社交", "送糭": "社交",
        "糭禮盒": "社交", "聖誕送禮": "社交",
        "利是封": "社交", "利是支出": "社交",
        "生日飯": "社交", "冬至飯": "社交",
        "中秋飯": "社交", "做冬": "社交",
        "節日禮物退款": "社交", "交換禮物退款": "社交",
        "生日飯退款": "社交", "花紅利是": "薪金",
        "利是花紅": "薪金", "收工利是": "薪金",
        "公司利是": "薪金", "老闆利是": "薪金",
        "僱主利是": "薪金", "開工紅包": "薪金",
        "月餅": "餐飲", "糭": "餐飲",
        "年糕": "餐飲", "湯圓": "餐飲",
        "聖誕大餐": "餐飲", "節日大餐": "餐飲",
        "生日蛋糕": "餐飲", "月餅退款": "餐飲",
        "生日蛋糕退款": "餐飲", "年貨": "超市",
        "賀年食品": "超市", "年貨退款": "超市",
        // Round62 sweep 修 Round61：parser 已有但
        // suggestedMap 缺嘅節日複合分類名（exact
        // match，缺咗跌其他；新 key 已核對冇重複）。
        "月餅禮盒": "社交", "送粽": "社交",
        "粽禮盒": "社交", "端午送禮": "社交",
        "節日支出": "社交", "派利是錢": "社交",
        "利是錢收入": "社交", "中秋禮盒退款": "社交",
        "賀年禮盒退款": "社交", "聖誕禮物退回": "社交",
        "花紅紅包": "薪金",
        "粽": "餐飲", "鹹肉糭": "餐飲",
        "豆沙糭": "餐飲", "糭退款": "餐飲",
        "年糕退款": "餐飲", "湯圓退款": "餐飲",
        "聖誕大餐退款": "餐飲", "聖誕自助餐": "餐飲",
        "除夕大餐": "餐飲", "情人節大餐": "餐飲",
        "母親節大餐": "餐飲", "父親節大餐": "餐飲",
        "中秋大餐": "餐飲",
        "辦年貨": "超市", "賀年食品退款": "超市",
        // Round62：便利店／藥妝分類建議（代繳家居、
        // 點數卡娛樂、藥房醫療、藥妝美容、便利店
        // 俗稱便利店、藥妝鏈購物），跟 parser 慣例。
        "便利店代繳": "家居水電", "代繳電費": "家居水電",
        "代繳水費": "家居水電", "代繳煤氣費": "家居水電",
        "遊戲點數卡": "娛樂", "點數卡": "娛樂",
        "遊戲點數": "娛樂", "萬寧藥房": "醫療",
        "屈臣氏藥房": "醫療", "藥房配藥": "醫療",
        "藥妝": "美容", "藥妝店": "美容",
        "7仔": "便利店", "OK便利店": "便利店",
        "CircleK": "便利店", "萬寧": "購物",
        "屈臣氏": "購物",
        // Round63：生活服務分類建議（洗衣／家居維修
        // 家居水電、寄件快遞雜費），跟 parser 慣例。
        "洗衣店": "家居水電", "乾洗": "家居水電",
        "自助洗衣": "家居水電", "洗衣": "家居水電",
        "熨衫": "家居水電", "家居維修": "家居水電",
        "鎖匠": "家居水電", "開鎖": "家居水電",
        "通渠": "家居水電", "洗冷氣": "家居水電",
        "快遞費": "雜費", "速遞費": "雜費",
        "寄件費": "雜費", "寄件": "雜費",
        "快遞": "雜費", "郵費": "雜費",
        "郵寄": "雜費", "香港郵政": "雜費",
        "順豐寄件": "雜費",
        // Round64：街坊維修小服務分類建議（修鞋改衫
        // 服飾、修錶手機電腦維修購物、曬相證件相雜
        // 費、電器維修清潔公司家居），跟 parser 慣例。
        "修鞋": "服飾", "補鞋": "服飾",
        "改衫": "服飾", "改褲": "服飾",
        "裁縫": "服飾", "修錶": "購物",
        "手機維修": "購物", "電腦維修": "購物",
        "曬相": "雜費", "證件相": "雜費",
        "電器維修": "家居水電", "清潔公司": "家居水電",
        // Round53：教育分類預設建議按性質分（跟
        // parser 慣例：教育開支網課培訓進修語言專
        // 業考試教材講座一律教育、培訓教育中心租金
        // 人工企業員工培訓雜費、教育津貼講師收入薪
        // 金），唔好跌去預覽預設嘅「購物」；用戶已
        // 有自訂「網課」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。「學費／補習／興趣班／考試
        // 費」既有輪次已入表，唔重複加（新 key 已核
        // 對 suggestedMap 冇重複）。
        "教育開支": "教育", "教育支出": "教育", "教育費用": "教育",
        "教育費": "教育", "進修開支": "教育", "進修費": "教育",
        "培訓開支": "教育", "培訓費": "教育", "課程開支": "教育",
        "課程費用": "教育", "課程費": "教育", "學習開支": "教育",
        "學習費": "教育", "讀書費": "教育", "網課": "教育",
        "網上課程": "教育", "線上課程": "教育", "遙距課程": "教育",
        "錄播課程": "教育", "直播課程": "教育", "一對一課程": "教育",
        "小組課程": "教育", "學習平台": "教育", "Udemy": "教育",
        "Coursera": "教育", "Skillshare": "教育", "MasterClass": "教育",
        "Duolingo": "教育", "語言課程": "教育", "語言班": "教育",
        "語言中心": "教育", "語言學校": "教育", "英文課程": "教育",
        "日文課程": "教育", "日文班": "教育", "韓文課程": "教育",
        "韓文班": "教育", "普通話課程": "教育", "廣東話班": "教育",
        "法文班": "教育", "德文班": "教育", "西班牙文班": "教育",
        "專業課程": "教育", "專業考試": "教育", "證書課程": "教育",
        "文憑課程": "教育", "學位課程": "教育", "碩士課程": "教育",
        "博士課程": "教育", "大學課程": "教育", "成人教育": "教育",
        "職業培訓": "教育", "技能培訓": "教育", "在職培訓": "教育",
        "編程課程": "教育", "會計課程": "教育", "碩士學費": "教育",
        "博士學費": "教育", "持續進修課程": "教育", "進修課程": "教育",
        "培訓課程": "教育", "教育課程": "教育", "講座費": "教育",
        "講座": "教育", "研討會費": "教育", "研討會": "教育",
        "教材費": "教育", "教材": "教育", "書籍費": "教育",
        "參考書": "教育", "練習冊": "教育", "題庫": "教育",
        "模擬試卷": "教育", "學習用品": "教育", "圖書證": "教育",
        "借書證": "教育", "考牌費": "教育", "專業資格考試": "教育",
        "會計師考試": "教育", "HKICPA": "教育", "ACCA": "教育",
        "地產代理考試": "教育", "保險中介人考試": "教育", "證券考試": "教育",
        "導遊考試": "教育", "救生員考試": "教育", "急救證書": "教育",
        "急救課程": "教育", "安全主任課程": "教育", "公開考試": "教育",
        "升學顧問費": "教育", "升學顧問": "教育", "留學顧問費": "教育",
        "留學顧問": "教育", "留學申請費": "教育", "海外升學": "教育",
        "暑期交流": "教育", "導師費": "教育", "私人導師": "教育",
        "培訓機構": "教育", "培訓中心": "教育", "教育機構": "教育",
        "教育中心": "教育", "學習中心": "教育", "補習中心": "教育",
        "補習社": "教育", "進修學院": "教育", "專業進修學校": "教育",
        "HKU SPACE": "教育", "職業訓練局": "教育", "VTC": "教育",
        "僱員再培訓": "教育", "再培訓課程": "教育", "港大": "教育",
        "中大": "教育", "科大": "教育", "理大": "教育",
        "城大": "教育", "浸大": "教育", "嶺大": "教育",
        "教大": "教育", "都會大學": "教育", "樹仁大學": "教育",
        "恒生大學": "教育", "珠海學院": "教育", "明愛專上學院": "教育",
        "課程退款": "教育", "課程退回": "教育", "培訓退款": "教育",
        "教育退款": "教育", "進修退款": "教育", "網課退款": "教育",
        "教材退款": "教育", "講座退款": "教育", "研討會退款": "教育",
        "培訓中心租金": "雜費", "教育中心租金": "雜費", "補習中心租金": "雜費",
        "培訓中心人工": "雜費", "教育中心人工": "雜費", "企業培訓費": "雜費",
        "員工培訓費": "雜費", "教育津貼": "薪金", "培訓津貼": "薪金",
        "進修津貼": "薪金", "教育補貼": "薪金", "培訓補貼": "薪金",
        "培訓資助": "薪金", "教育資助": "薪金", "講師收入": "薪金",
        "講師工資": "薪金", "教師收入": "薪金", "培訓機構工資": "薪金",
        "教育機構工資": "薪金", "課程收入": "薪金", "講座收入": "薪金",
        // Round54 sweep 修 Round53：教育回贈／工資
        // 佣金獎金分類建議缺失，唔好跌去「其他」
        // （新 key 已核對 suggestedMap 冇重複）。
        "課程回贈": "教育", "培訓回贈": "教育",
        "教育回贈": "教育", "網課回贈": "教育",
        "教材回贈": "教育", "講座回贈": "教育",
        "研討會回贈": "教育", "進修回贈": "教育",
        "學費回贈": "教育", "教育工資": "薪金",
        "教育佣金": "薪金", "教育獎金": "薪金",
        "培訓工資": "薪金", "培訓佣金": "薪金",
        "培訓獎金": "薪金", "講師佣金": "薪金",
        "講師獎金": "薪金", "教師工資": "薪金",
        "教師佣金": "薪金", "教師獎金": "薪金",
        "培訓機構佣金": "薪金", "培訓機構獎金": "薪金",
        "補習中心收入": "薪金", "課程佣金": "薪金",
        "課程獎金": "薪金", "講座佣金": "薪金",
        // Round54：旅行分類預設建議按性質分（跟
        // parser 慣例：機票航班航空公司高鐵船票交
        // 通、旅行開支酒店民宿旅行團景點郵輪娛
        // 樂、旅行社酒店租金人工企業出差雜費、旅
        // 遊出差津貼導遊收入薪金），唔好跌去預覽
        // 預設嘅「購物」；用戶已有自訂「旅行」分類
        // 照用自訂（suggestedMap 唔蓋過自訂）。
        // 「旅遊保險／簽證費／船票」既有輪次已入
        // 表，唔重複加（新 key 已核對 suggestedMap
        // 冇重複）。
        "機票費": "交通", "機票": "交通", "來回機票": "交通",
        "單程機票": "交通", "航班費": "交通", "機場稅": "交通",
        "燃油附加費": "交通", "行李費": "交通", "託運行李": "交通",
        "選座費": "交通", "航空公司": "交通", "國泰航空": "交通",
        "國泰": "交通", "Cathay Pacific": "交通",
        "香港快運": "交通", "HK Express": "交通",
        "大灣區航空": "交通", "長榮航空": "交通",
        "中華航空": "交通", "全日空": "交通", "日本航空": "交通",
        "韓亞航空": "交通", "大韓航空": "交通",
        "新加坡航空": "交通", "酷航": "交通", "亞洲航空": "交通",
        "AirAsia": "交通", "樂桃航空": "交通", "捷星": "交通",
        "Jetstar": "交通", "高鐵票": "交通", "高鐵車票": "交通",
        "港澳船票": "交通", "噴射飛航": "交通", "金光飛航": "交通",
        "機場巴士": "交通", "機場接送": "交通", "租車費": "交通",
        "自駕租車": "交通",
        "旅行開支": "娛樂", "旅行支出": "娛樂", "旅行費用": "娛樂",
        "旅行費": "娛樂", "旅遊開支": "娛樂", "旅遊支出": "娛樂",
        "旅遊費用": "娛樂", "旅遊費": "娛樂", "旅費": "娛樂",
        "去旅行": "娛樂", "旅行團費": "娛樂", "旅行團": "娛樂",
        "自由行": "娛樂", "機加酒": "娛樂", "旅遊套票": "娛樂",
        "酒店費": "娛樂", "酒店住宿": "娛樂", "酒店訂房": "娛樂",
        "酒店預訂": "娛樂", "酒店": "娛樂", "住宿費": "娛樂",
        "住宿": "娛樂", "訂房費": "娛樂", "訂房": "娛樂",
        "民宿費": "娛樂", "民宿": "娛樂", "青年旅舍": "娛樂",
        "度假村": "娛樂", "Airbnb": "娛樂", "Agoda": "娛樂",
        "Booking.com": "娛樂", "Expedia": "娛樂",
        "Trip.com": "娛樂", "Hotels.com": "娛樂",
        "Traveloka": "娛樂", "Klook": "娛樂", "KKday": "娛樂",
        "旅行社": "娛樂", "永安旅遊": "娛樂", "康泰旅行社": "娛樂",
        "美麗華旅遊": "娛樂", "縱橫遊": "娛樂", "東瀛遊": "娛樂",
        "新華旅遊": "娛樂", "中國旅行社": "娛樂", "中旅社": "娛樂",
        "導遊費": "娛樂", "領隊費": "娛樂", "景點門票": "娛樂",
        "旅遊景點": "娛樂", "郵輪費": "娛樂", "郵輪": "娛樂",
        "機票退款": "交通", "機票退回": "交通", "機票回贈": "交通",
        "航班退款": "交通", "高鐵票退款": "交通",
        "船票退款": "交通", "租車退款": "交通",
        "航班延誤賠償": "交通", "延誤賠償": "交通",
        "旅行退款": "娛樂", "旅行退回": "娛樂", "旅行回贈": "娛樂",
        "旅遊退款": "娛樂", "旅遊退回": "娛樂", "旅遊回贈": "娛樂",
        "旅行團退款": "娛樂", "旅行團退回": "娛樂",
        "酒店退款": "娛樂", "酒店退回": "娛樂", "酒店回贈": "娛樂",
        "住宿退款": "娛樂", "訂房退款": "娛樂", "民宿退款": "娛樂",
        "郵輪退款": "娛樂", "景點門票退款": "娛樂",
        "旅行社租金": "雜費", "旅行社人工": "雜費",
        "旅遊公司租金": "雜費", "旅遊公司人工": "雜費",
        "酒店租金": "雜費", "酒店人工": "雜費",
        "航空公司租金": "雜費", "航空公司人工": "雜費",
        "企業旅遊費": "雜費", "公司旅遊費": "雜費",
        "員工旅遊費": "雜費", "出差開支": "雜費", "出差費": "雜費",
        "差旅費": "雜費", "差旅開支": "雜費",
        "旅遊津貼": "薪金", "旅行津貼": "薪金", "出差津貼": "薪金",
        "差旅津貼": "薪金", "旅費津貼": "薪金",
        "旅遊補貼": "薪金", "旅行補貼": "薪金", "出差補貼": "薪金",
        "導遊收入": "薪金", "導遊工資": "薪金", "導遊佣金": "薪金",
        "導遊獎金": "薪金", "領隊收入": "薪金", "領隊工資": "薪金",
        "旅行社工資": "薪金", "旅行社收入": "薪金",
        "航空公司工資": "薪金", "航空公司收入": "薪金",
        "機師收入": "薪金", "機師工資": "薪金",
        "空中服務員工資": "薪金", "酒店工資": "薪金",
        "酒店獎金": "薪金",
        // Round55 sweep 修 Round54：旅行回贈退回
        // ／工資佣金獎金分類建議缺失，唔好跌去
        // 「其他」（新 key 已核對 suggestedMap
        // 冇重複）。
        "航班回贈": "交通", "航空公司回贈": "交通",
        "國泰回贈": "交通", "高鐵票回贈": "交通",
        "高鐵票退回": "交通", "船票回贈": "交通",
        "船票退回": "交通", "租車回贈": "交通",
        "旅行團回贈": "娛樂", "住宿回贈": "娛樂",
        "住宿退回": "娛樂", "訂房回贈": "娛樂",
        "訂房退回": "娛樂", "民宿回贈": "娛樂",
        "郵輪回贈": "娛樂", "景點門票回贈": "娛樂",
        "導遊費退款": "娛樂", "導遊費回贈": "娛樂",
        "自由行退款": "娛樂", "自由行回贈": "娛樂",
        "機加酒退款": "娛樂", "機加酒回贈": "娛樂",
        "Klook退款": "娛樂", "Klook回贈": "娛樂",
        "KKday退款": "娛樂", "KKday回贈": "娛樂",
        "Agoda退款": "娛樂", "Agoda回贈": "娛樂",
        "旅行工資": "薪金", "旅行佣金": "薪金",
        "旅行獎金": "薪金", "旅行收入": "薪金",
        "旅遊工資": "薪金", "旅遊佣金": "薪金",
        "旅遊獎金": "薪金", "旅遊收入": "薪金",
        "酒店佣金": "薪金", "航空公司佣金": "薪金",
        "航空公司獎金": "薪金", "國泰工資": "薪金",
        "國泰佣金": "薪金", "國泰獎金": "薪金",
        "旅行社獎金": "薪金", "旅遊公司佣金": "薪金",
        "旅遊公司獎金": "薪金", "領隊獎金": "薪金",
        "機師佣金": "薪金", "機師獎金": "薪金",
        "郵輪工資": "薪金", "Klook工資": "薪金",
        "Klook佣金": "薪金", "Agoda工資": "薪金",
        // Round55：訂閱分類預設建議按性質分（跟
        // parser 慣例：訂閱費串流影視音樂雲端軟件
        // AI 遊戲報紙雜誌一律訂閱、訂閱平台租金人
        // 工雜費、訂閱津貼平台工資薪金），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「訂閱」
        // 分類照用自訂（suggestedMap 唔蓋過自
        // 訂）。「Netflix／串流訂閱／軟件訂閱」既
        // 有輪次已入表，唔重複加（新 key 已核對
        // suggestedMap 冇重複）。
        "訂閱開支": "訂閱", "訂閱支出": "訂閱", "訂閱費用": "訂閱",
        "訂閱費": "訂閱", "訂閱服務": "訂閱", "訂閱計劃": "訂閱",
        "月費訂閱": "訂閱", "年費訂閱": "訂閱", "會員訂閱": "訂閱",
        "會員月費": "訂閱", "會員年費": "訂閱", "自動續訂": "訂閱",
        "續訂費": "訂閱", "月費計劃": "訂閱", "影視訂閱": "訂閱",
        "音樂訂閱": "訂閱", "電視訂閱": "訂閱", "有線電視": "訂閱",
        "寬頻電視": "訂閱", "雲端訂閱": "訂閱", "雲端儲存": "訂閱",
        "遊戲訂閱": "訂閱", "遊戲會員": "訂閱", "報紙訂閱": "訂閱",
        "雜誌訂閱": "訂閱", "電子書訂閱": "訂閱", "學習平台訂閱": "訂閱",
        "網課訂閱": "訂閱", "社交媒體訂閱": "訂閱", "訂閱": "訂閱",
        "Disney+": "訂閱", "HBO Max": "訂閱", "Now TV": "訂閱",
        "myTVSUPER": "訂閱", "Viu Premium": "訂閱", "Apple TV+": "訂閱",
        "Prime Video": "訂閱", "Amazon Prime": "訂閱", "YouTube Premium": "訂閱",
        "YouTube Music": "訂閱", "愛奇藝": "訂閱", "騰訊視頻": "訂閱",
        "Spotify": "訂閱", "Apple Music": "訂閱", "KKBOX": "訂閱",
        "JOOX": "訂閱", "iCloud+": "訂閱", "iCloud": "訂閱",
        "Google One": "訂閱", "Dropbox": "訂閱", "OneDrive": "訂閱",
        "Microsoft 365": "訂閱", "Adobe": "訂閱", "Canva": "訂閱",
        "Figma": "訂閱", "Notion": "訂閱", "ChatGPT": "訂閱",
        "OpenAI": "訂閱", "Claude Pro": "訂閱", "Google AI Pro": "訂閱",
        "NordVPN": "訂閱", "1Password": "訂閱", "PS Plus": "訂閱",
        "PlayStation Plus": "訂閱", "Xbox Game Pass": "訂閱", "Game Pass": "訂閱",
        "Nintendo Switch Online": "訂閱", "明報訂閱": "訂閱", "經濟日報訂閱": "訂閱",
        "Kindle Unlimited": "訂閱", "Audible": "訂閱", "Patreon": "訂閱",
        "Twitch訂閱": "訂閱", "訂閱退款": "訂閱", "訂閱退回": "訂閱",
        "訂閱回贈": "訂閱", "訂閱費退款": "訂閱", "自動續訂退款": "訂閱",
        "續訂退款": "訂閱", "取消訂閱退款": "訂閱", "Spotify退款": "訂閱",
        "Disney+退款": "訂閱", "iCloud退款": "訂閱", "YouTube Premium退款": "訂閱",
        "訂閱平台租金": "雜費", "訂閱平台人工": "雜費", "串流平台租金": "雜費",
        "串流平台人工": "雜費", "訂閱津貼": "薪金", "訂閱補貼": "薪金",
        "訂閱收入": "薪金", "頻道訂閱收入": "薪金", "Netflix工資": "薪金",
        "Netflix收入": "薪金", "串流平台工資": "薪金", "軟件公司工資": "薪金",
        // Round56：租金分類預設建議按性質分（跟
        // parser 慣例：住宅租金交租公屋劏房一律家居
        // 水電、寫字樓商用租金雜費、租金退款收租跟
        // 返家居、租金津貼薪金），唔好跌去預覽預設
        // 嘅「購物」；用戶已有自訂「租金開支」分類照
        // 用自訂（suggestedMap 唔蓋過自訂）。「收租／
        // 租金收入」既有輪次已入表，唔重複加（新 key
        // 已核對 suggestedMap 冇重複）。
        "租金開支": "家居水電", "租金支出": "家居水電",
        "租金費用": "家居水電", "交租": "家居水電",
        "房租": "家居水電", "月租": "家居水電",
        "租金": "家居水電", "租屋": "家居水電",
        "租樓": "家居水電", "住宅租金": "家居水電",
        "公屋租金": "家居水電", "劏房租金": "家居水電",
        "套房租金": "家居水電", "唐樓租金": "家居水電",
        "村屋租金": "家居水電", "合租租金": "家居水電",
        "分租租金": "家居水電", "每月租金": "家居水電",
        "預繳租金": "家居水電", "續租費": "家居水電",
        "租金連管理費": "家居水電",
        "房委會租金": "家居水電",
        "寫字樓租金": "雜費", "辦公室租金": "雜費",
        "商用租金": "雜費", "舖位租金": "雜費",
        "地舖租金": "雜費", "工廈租金": "雜費",
        "廠房租金": "雜費", "倉庫租金": "雜費",
        "租金退款": "家居水電", "租金退回": "家居水電",
        "租金回贈": "家居水電", "房租退款": "家居水電",
        "租客租金": "家居水電", "出租收入": "家居水電",
        "物業出租收入": "家居水電",
        "租金津貼": "薪金", "租金補貼": "薪金",
        "租屋津貼": "薪金", "住屋津貼": "薪金",
        "租金援助": "薪金", "地產代理工資": "薪金",
        "物業管理工資": "薪金",
        // Round57：薪金分類預設建議按性質分（跟
        // parser 慣例：日薪時薪三糧勤工獎職津離職補
        // 償一律薪金、人工成本招聘費雜費），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「薪金收
        // 入」分類照用自訂（suggestedMap 唔蓋過自
        // 訂）。「工資／月薪／花紅」既有輪次已入
        // autoMap，唔重複加（新 key 已核對
        // suggestedMap 冇重複）。
        "日薪": "薪金", "時薪": "薪金",
        "週薪": "薪金", "三糧": "薪金",
        "勤工獎": "薪金", "全勤獎": "薪金",
        "職津": "薪金", "在職家庭津貼": "薪金",
        "傷殘津貼": "薪金", "離職補償": "薪金",
        "工傷補償": "薪金", "年假薪酬": "薪金",
        "假期薪酬": "薪金", "OT費": "薪金",
        "加班費": "薪金", "遣散費": "薪金",
        "長期服務金": "薪金", "代通知金": "薪金",
        "預支薪金": "薪金", "薪金收入": "薪金",
        "工資收入": "薪金", "花紅收入": "薪金",
        "人工成本": "雜費", "薪金支出": "雜費",
        "工資支出": "雜費", "人工支出": "雜費",
        "員工人工": "雜費", "外判人工": "雜費",
        "招聘費": "雜費", "獵頭費": "雜費",
        // Round58 sweep 修 Round57：薪金／花紅回贈係
        // 銀行現金回贈歸其他，唔係薪金收入（跟
        // parser 分類守衛一致），唔好跌去預覽購物。
        "薪金回贈": "其他", "花紅回贈": "其他",
        "工資回贈": "其他", "出糧回贈": "其他",
        // Round58：信用卡分類預設建議一律其他（年
        // 費財務費用回贈預借現金自動還款），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「現金回
        // 贈」分類照用自訂，唔俾建議蓋過。信用卡還
        // 款還卡數分期付款財務費用循環利息遲繳費上
        // 面 Round30 已有，唔重複加鍵。
        "信用卡年費": "其他", "信用卡利息": "其他",
        "現金回贈": "其他", "簽賬回贈": "其他",
        "信用卡回贈": "其他", "預借現金": "其他",
        "現金透支": "其他", "自動還款": "其他",
        "全數找數": "其他", "簽帳消費": "其他",
        "碌卡消費": "其他", "年費退回": "其他",
        // Round59：銀行收費FPS入票利息回贈分類預設
        // 建議一律其他，唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂分類照用自訂，唔俾建議蓋過。
        "銀行收費": "其他", "戶口月費": "其他",
        "低結餘費": "其他", "跨行提款費": "其他",
        "電匯手續費": "其他", "支票簿費": "其他",
        "退票費": "其他", "外幣兌換差價": "其他",
        "轉數快轉帳": "其他", "轉數快轉賬": "其他",
        "入票": "其他", "支票存入": "其他",
        "活期利息": "其他", "定期利息": "其他",
        "存款利息": "其他",
        "銀行回贈": "其他", "開戶獎賞": "其他",
        // Round60 sweep：銀行收費／利息／回贈其餘
        // 複合詞分類名同樣建議其他，唔好跌去預覽購
        // 物（新 key 已核對 suggestedMap 冇重複；
        // 「利息收入」Round24 已有，唔重複加）。
        "銀行手續費": "其他", "帳戶月費": "其他",
        "賬戶月費": "其他", "戶口管理費": "其他",
        "低結餘收費": "其他", "結餘不足費": "其他",
        "跨行提款手續費": "其他", "提款手續費": "其他",
        "電匯費": "其他", "匯款手續費": "其他",
        "支票簿收費": "其他", "退票手續費": "其他",
        "兌換差價": "其他", "轉賬手續費": "其他",
        "轉帳手續費": "其他", "轉數快手續費": "其他",
        "支票入賬": "其他", "定期存款利息": "其他",
        "儲蓄利息": "其他", "到期利息": "其他",
        "開戶回贈": "其他", "迎新獎賞": "其他",
        "迎新回贈": "其他", "戶口回贈": "其他",
        "存款回贈": "其他", "出糧戶口獎賞": "其他",
        "戶口月費回贈": "其他", "手續費回贈": "其他",
        // Round60／61：電子錢包增值提現朋友轉帳／消
        // 費券錢包回贈／增值回贈手續費分類名建議其
        // 他，唔好跌去預覽購物（新 key 已核對
        // suggestedMap 冇重複）；八達通增值／車費回
        // 贈跟返交通。用戶已有自訂分類照用自訂。
        "AlipayHK增值": "其他", "PayMe增值": "其他",
        "WeChat Pay增值": "其他", "微信支付充值": "其他",
        "電子錢包增值": "其他", "錢包增值": "其他",
        "電子錢包充值": "其他", "電子錢包提現": "其他",
        "錢包提現": "其他", "AlipayHK提現": "其他",
        "PayMe轉帳俾朋友": "其他",
        "政府電子消費券": "其他", "電子消費券": "其他",
        "消費券": "其他", "錢包回贈": "其他",
        "電子錢包回贈": "其他", "回贈入錢包": "其他",
        "積分入錢包": "其他", "增值回贈": "其他",
        "錢包增值回贈": "其他", "增值手續費": "其他",
        "提現手續費": "其他", "八達通回贈": "其他",
        "八達通增值": "交通", "車費回贈": "交通"
    ]

    /// header 欄位正規化：剝 BOM、trim 空白/換行、轉細楷。
    /// 真檔係 BOM + CRLF；BOM 黏住 Date 或自成一行都處理到。
    static func normalizedHeaderFields(
        _ line: String, delimiter: Character = ","
    ) -> [String] {
        splitCSVLine(line, delimiter: delimiter).map { field in
            // Overnight round59：header 俾 Excel／其他工具
            // 改過寫法都要認得——全形英文字母／括號
            // （「Ａｍｏｕｎｔ （ＨＫＤ）」）、冇空格
            // （「Amount(HKD)」）、零寬字元夾雜、連續空格，
            // 以前 exact 對唔上「amount (hkd)」成份檔跌去
            // 月結單匯入，分類／戶口對應全失。
            let folded = LedgerSearch
                .strippingInvisibleFormatCharacters(field)
                .folding(options: [.widthInsensitive], locale: nil)
                .lowercased()
                .replacingOccurrences(of: "(", with: " (")
            let normalized = folded
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            // Overnight round79 fuzz6：中文 header 嘅 Ching
            // 匯出（繁／簡：日期／類型／金額（港幣）／
            // 分类／账户…）以前認唔到 Ching 格式，跌去
            // 月結單匯入變待確認、分類對應全失。對返英文
            // canonical 欄名，parse 流程不變。
            let chineseHeaders: [String: String] = [
                "日期": "date", "類型": "type", "类型": "type",
                "金額": "amount", "金额": "amount",
                "金額 (港幣)": "amount (hkd)",
                "金额 (港币)": "amount (hkd)",
                "金額 (hkd)": "amount (hkd)",
                "金额 (hkd)": "amount (hkd)",
                "貨幣": "currency", "货币": "currency",
                "幣別": "currency", "币别": "currency",
                "分類": "category", "分类": "category",
                "戶口": "account", "户口": "account",
                "帳戶": "account", "账户": "account",
                "賬戶": "account",
                "轉入戶口": "to account",
                "转入户口": "to account",
                "轉入帳戶": "to account",
                "转入账户": "to account",
                "備註": "note", "备注": "note",
                "描述": "description", "商戶": "description",
                "商户": "description"
            ]
            return chineseHeaders[normalized] ?? normalized
        }
    }

    /// 係咪 Ching 匯出格式（header 有 Date/Type/Amount (HKD)/Category/Account）。
    /// 用第一行非空行做 header（同 parse 一致），唔好用 .first：
    /// BOM/前導空行會令 .first 係空字串，誤判唔係 Ching 格式。
    static func isChingCSV(text: String) -> Bool {
        // Round7：同銀行 CSV 一樣，header 前可能有匯出說明／
        // 戶口資料行；喺頭 10 行非空行入面搵 header，唔好淨係
        // 睇第一行就跌去月結單匯入（分類／戶口／轉賬全失）。
        let candidates = text.components(separatedBy: .newlines)
            .filter { !$0.replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .prefix(10)
        // Overnight round32：Ching 檔俾 Excel 另存做 tab／
        // 分號分隔都要認到，唔好跌去月結單匯入變待確認＋
        // 分類對應全失。
        return candidates.contains { line in
            ([",", "\t", ";", "|"] as [Character]).contains { delimiter in
                let fields = normalizedHeaderFields(
                    line, delimiter: delimiter)
                return fields.contains("date") && fields.contains("type")
                    && fields.contains("amount (hkd)")
                    && fields.contains("category")
                    && fields.contains("account")
            }
        }
    }

    /// 解析成行。解析唔到嘅行跳過。純函數，方便 unit test。
    static func parse(text: String) -> [ChingCSVRow] {
        parseDetailed(text: text).rows
    }

    /// Round7：連壞行數一齊回傳，預覽／完成訊息要報俾用戶知
    /// 有幾行因為日期／金額格式唔啱而略過，唔好靜靜雞唔見。
    static func parseDetailed(
        text: String,
        maxRows: Int = StatementImporter.maxImportRows
    ) -> (rows: [ChingCSVRow], skippedCount: Int) {
        // Overnight round46：同月結單匯入／備份還原同一
        // 48MB 上限，損壞／揀錯嘅巨檔唔好成份切行入記憶體。
        // UI 嗰邊揀檔嗰陣已先擋並出訊息，呢度係兜底。
        guard text.utf8.count <= StatementImporter.maxImportDataBytes else {
            return (rows: [], skippedCount: 0)
        }
        var clean = text
        if clean.hasPrefix("\u{FEFF}") {
            clean = String(clean.dropFirst())
        }
        // Round64：引號入面嘅換行（備註／商戶多行）唔切開，
        // 同月結單匯入一致；以前逐行切會將一筆拆做兩筆壞行。
        let lines = splitCSVRecords(clean)
            .filter { !$0.replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // Round7：header 可以唔係第一行（匯出說明行喺前），
        // 喺頭 10 行搵，同 isChingCSV 一致。
        var headerIndex: Int? = nil
        var header: [String] = []
        // Overnight round32：分隔符跟 header 定，成份檔一致；
        // tab／分號檔商戶名入面嘅逗號唔係欄分隔。
        var delimiter: Character = ","
        for index in 0..<min(lines.count, 10) {
            for candidate: Character in [",", "\t", ";", "|"] {
                let fields = normalizedHeaderFields(
                    lines[index], delimiter: candidate)
                if fields.contains("date") && fields.contains("type")
                    && fields.contains("amount (hkd)")
                    && fields.contains("category")
                    && fields.contains("account") {
                    headerIndex = index
                    header = fields
                    delimiter = candidate
                    break
                }
            }
            if headerIndex != nil { break }
        }
        guard let headerIndex = headerIndex else {
            return (rows: [], skippedCount: lines.count)
        }
        guard lines.count > headerIndex + 1 else {
            return (rows: [], skippedCount: 0)
        }
        func column(_ name: String) -> Int? { header.firstIndex(of: name) }
        guard let dateCol = column("date"), let typeCol = column("type"),
              let hkdCol = column("amount (hkd)"), let categoryCol = column("category"),
              let accountCol = column("account") else {
            return (rows: [], skippedCount: lines.count - headerIndex - 1)
        }
        // Round7：冇 Amount／Currency 欄嘅變體（得 Amount (HKD)）
        // 以前成個檔 parse 出 0 行；用港幣欄做金額、貨幣當 HKD。
        let amountCol = column("amount") ?? hkdCol
        let currencyCol = column("currency")
        let toAccountCol = column("to account")
        let noteCol = column("note")
        let descriptionCol = column("description")

        var rows: [ChingCSVRow] = []
        var skippedCount = 0
        // Round143 fuzz：行數封頂（同月結單匯入
        // maxImportRows 一把尺）——48MB 細行檔以前
        // 逐行解析幾百萬行卡死預覽。超額行計入
        // skippedCount，預覽會報俾用戶知，唔靜靜截斷。
        let dataLines = lines.dropFirst(headerIndex + 1)
        if dataLines.count > maxRows {
            skippedCount += dataLines.count - maxRows
        }
        for (offset, line) in dataLines
            .prefix(maxRows)
            .enumerated() {
            let fields = splitCSVLine(line, delimiter: delimiter)
            func field(_ index: Int?,
                       preservingPadding: Bool = false) -> String {
                guard let index = index, index < fields.count else { return "" }
                // Overnight round18：Description／Note 引號入面嘅
                // 首尾空白係用戶內容，唔 trim（同自己匯出 CSV
                // round-trip 一致）；其他欄（分類／戶口／日期）
                // 照 trim 做正規化。
                let value = preservingPadding
                    ? fields[index]
                    : fields[index]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                // Round7／overnight round32：匯出防公式注入加嘅
                // 前置單引號再匯入剝返一個（共用 CSVFieldGuard，
                // 同匯出規則一致，用戶原本嘅引號保留）。
                return CSVFieldGuard.strippingGuard(value)
            }
            // 冇 Amount 欄嗰陣金額係港幣欄，貨幣唔可以跟 Currency 欄。
            let currencyCode = column("amount") == nil
                ? "HKD" : normalizedCurrencyCode(field(currencyCol))
            guard let date = parseDate(field(dateCol)),
                  let amountMinor = minorUnits(field(amountCol), currencyCode: currencyCode) else {
                skippedCount += 1
                continue
            }
            let hkdMinor = minorUnits(field(hkdCol), currencyCode: "HKD") ?? 0
            // P1: unknown currency with no HKD equivalent would convert
            // at a placeholder 1.0 rate; skip instead of guessing.
            // Known = fallback rate table + normalised extra codes.
            let knownCurrencyCodes = Set(FeatureStore.fallbackExchangeRates.keys)
                .union(["RUB", "UAH", "KZT", "AZN", "GEL", "AMD", "LAK", "MNT"])
            if !knownCurrencyCodes.contains(currencyCode), hkdMinor == 0 {
                skippedCount += 1
                continue
            }
            let direction: TransactionDirection
            // Round64：中文 Type（收入／轉賬／轉帳）都要認，
            // 以前全部跌做支出，收入變支出、轉賬變支出。
            // Overnight round32：refund／credit／debit 等同義
            // 寫法認埋；認唔到嘅非空 Type（損壞／打錯字）計
            // 壞行跳過，唔好靜靜雞當支出將收入翻轉。空 Type
            // 維持舊行為當支出（部份變體匯出支出行唔寫 Type）。
            // Overnight round69 fuzz5：Type 變體（全形
            // 「Ｉｎｃｏｍｅ」、簡體「转帐」、零寬夾雜、
            // 尾隨標點「Income.」、複數）以前認唔到計壞行
            // 跳過，收入／轉賬成筆唔見。清洗同方向正規化
            // 同一把尺；真未知寫法照舊計壞行唔估。
            // Overnight round93 fuzz7：Type「In／Out」同
            // 括號限定（收入（退款））以前認唔到計壞行，
            // 成筆唔見；補齊同 canonicalDirection／月結單
            // directionHint 同一把尺（括號壓走先對）。
            let typeKey = LedgerSearch
                .strippingInvisibleFormatCharacters(field(typeCol))
                .folding(options: [.widthInsensitive], locale: nil)
                .lowercased()
                .filter {
                    !$0.isWhitespace && $0 != "." && $0 != "。"
                        && $0 != "-" && $0 != "_" && $0 != "/"
                        && $0 != "(" && $0 != ")"
                        && $0 != "（" && $0 != "）"
                }
            switch typeKey {
            case "income", "incomes", "收入", "credit", "cr", "in",
                 "refund", "refunds", "退款", "收入退款",
                 "salary", "salaries", "wages", "interest", "dividend",
                 "dividends", "bonus", "cashback", "rebate",
                 "薪金", "工資", "工资", "利息", "股息", "獎金",
                 "奖金", "入賬", "入帳", "回贈", "回赠",
                 "deposit", "deposits", "存入", "存款":
                direction = .income
            case "transfer", "transfers", "轉賬", "轉帳",
                 "转帐", "转账", "轉入", "转入", "轉出", "转出":
                direction = .transfer
            case "expense", "expenses", "支出", "debit", "dr", "out",
                 "withdrawal", "withdrawals", "提款", "支取",
                 "支出退款", "":
                direction = .expense
            default:
                skippedCount += 1
                continue
            }
            let description = field(descriptionCol, preservingPadding: true)
            let note = field(noteCol, preservingPadding: true)
            let categoryName = field(categoryCol)
            let merchant: String
            if !description.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty {
                merchant = description
            } else if !note.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty {
                merchant = note
            } else if direction == .transfer {
                merchant = AppLanguage.text("轉賬", "Transfer")
            } else {
                merchant = categoryName.isEmpty ? AppLanguage.text("未知商戶", "Unknown merchant") : categoryName
            }
            let accountName = field(accountCol).isEmpty ? "現金" : field(accountCol)
            // Overnight round10：目的地只對轉賬有意思。收入／
            // 支出行帶住轉入戶口舊值（其他 app 匯出常見）以前
            // 照存，戶口詳情／篩選會當筆交易屬於目的地戶口，
            // 但結餘冇計。指紋照用原始欄值，舊版匯入過嘅同一
            // 檔再匯入仍然去到重。
            let rawDestination = field(toAccountCol)
            let destination = direction == .transfer ? rawDestination : ""
            // Round8：指紋用正規化欄位（引號有無、128.0 vs 128.00、
            // 欄位次序唔同、日期秒數有無都撞得返），唔再用成行原文；
            // 舊原文指紋保留做 legacyFingerprint，去重一齊查。
            // Round147：引號欄入面嘅換行俾 Excel 另存會由
            // LF 變 CRLF（或者掉轉），指紋以前照原文計，
            // 同一份檔換個換行寫法再匯入就成筆重複。指紋
            // 欄位先將 CRLF／CR 統一做 LF（儲存內容不變）。
            func normalizedNewlines(_ value: String) -> String {
                value.replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
            }
            let canonicalFields = [
                String(Int(date.timeIntervalSince1970)),
                direction.rawValue,
                String(amountMinor),
                currencyCode,
                String(hkdMinor),
                categoryName,
                accountName,
                rawDestination,
                // 指紋用 trim 版：舊版匯入存嘅係 trim 後商戶／
                // 備註，padding 唔可以令同一檔再入變新交易。
                normalizedNewlines(merchant)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                normalizedNewlines(note)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            ]
            // Overnight round32：v3 欄位加長度前綴，欄位本身
            // 含「|」唔會移位同另一筆撞指紋。
            let canonical = canonicalFields
                .map { String($0.count) + ":" + $0 }
                .joined(separator: "|")
            // Round126：v4 指紋欄位先 canonical——分類
            // 變體（Dining／餐饮／餐飲）、戶口別名（Cash／
            // 現金）、商戶大小寫／全形／簡繁變體以前指紋
            // 唔同，同一檔換個寫法再匯入變雙份。v3／v2／
            // 原文指紋保留做 legacy 去重查舊庫。
            let canonicalCategory = LedgerStats
                .categoryIdentityMatch(raw: categoryName)?
                .rawValue
                ?? LedgerSearch.identityKey(
                    LedgerSearch.normalizedCustomCategoryName(
                        categoryName))
            let identityFields = [
                canonicalFields[0], canonicalFields[1],
                canonicalFields[2], canonicalFields[3],
                canonicalFields[4], canonicalCategory,
                AccountBalanceCalculator.accountIdentityKey(
                    accountName),
                rawDestination.trimmingCharacters(
                    in: .whitespacesAndNewlines).isEmpty
                    ? ""
                    : AccountBalanceCalculator.accountIdentityKey(
                        rawDestination),
                LedgerSearch.identityKey(
                    merchant.trimmingCharacters(
                        in: .whitespacesAndNewlines)),
                canonicalFields[9]
            ]
            // Round163：v5 備註欄都行 identityKey——v4
            // 分類／戶口／目的地／商戶全部身份 folding，
            // 唯獨備註用原文（canonicalFields[9]），同一
            // 檔備註簡體變繁體／大小寫／全形變體（銀行
            // 改版／Excel 轉換）再匯入就成筆重複。v4／
            // v3／v2／原文指紋保留做 previous／older／
            // oldest／legacy，舊庫照擋再匯入。
            var v5Fields = identityFields
            v5Fields[9] = LedgerSearch.identityKey(
                canonicalFields[9])
            // Round167：v6 日期欄帶小數秒嗰陣計 epoch
            // 毫秒——v5 日期淨計 epoch 秒（Int 截斷），
            // 同一秒 .100 同 .900 兩筆真交易（ISO 小數秒
            // 匯出）指紋撞埋，第二筆俾當重複靜靜食咗，
            // 同月結單 v4 毫秒同一把尺。整秒日期維持
            // 秒 part，舊檔寫法照撞得返；v5／v4／v3／v2／
            // 原文保留做 previous／older／oldest／
            // ancient／legacy 六代一齊查舊庫。
            var v6Fields = v5Fields
            let epoch = date.timeIntervalSince1970
            if epoch != epoch.rounded() {
                v6Fields[0] = "ms:"
                    + String(Int((epoch * 1000).rounded()))
            }
            // Round175：v7 商戶欄換行統一——canonicalFields
            // 商戶一早行 normalizedNewlines（Round147），
            // 但 identityFields 商戶用原文 trim 後 identityKey，
            // 引號內多行商戶俾 Excel 另存 CRLF↔LF 之後
            // v6 指紋唔同，同一檔再匯入成筆重複（備註欄
            // v5 一早用 canonicalFields 統一咗，商戶漏咗）。
            // v7 商戶用 canonicalFields[8]（已統一換行）
            // 再 identityKey；v6／v5／v4／v3／v2／原文
            // 保留做 previous／older／oldest／ancient／
            // archaic／legacy 七代一齊查舊庫。
            var v7Fields = v6Fields
            v7Fields[8] = LedgerSearch.identityKey(
                canonicalFields[8])
            let fingerprint = BankMessageParser.fingerprint(
                for: "ching-csv-v7|" + v7Fields
                    .map { String($0.count) + ":" + $0 }
                    .joined(separator: "|"))
            let previousFingerprint = BankMessageParser.fingerprint(
                for: "ching-csv-v6|" + v6Fields
                    .map { String($0.count) + ":" + $0 }
                    .joined(separator: "|"))
            let olderFingerprint = BankMessageParser.fingerprint(
                for: "ching-csv-v5|" + v5Fields
                    .map { String($0.count) + ":" + $0 }
                    .joined(separator: "|"))
            let oldestFingerprint = BankMessageParser.fingerprint(
                for: "ching-csv-v4|" + identityFields
                    .map { String($0.count) + ":" + $0 }
                    .joined(separator: "|"))
            let ancientFingerprint = BankMessageParser.fingerprint(
                for: "ching-csv-v3|" + canonical)
            let archaicFingerprint = BankMessageParser.fingerprint(
                for: "ching-csv-v2|"
                    + canonicalFields.joined(separator: "|"))
            let legacyFingerprint = BankMessageParser.fingerprint(for: "ching-csv|" + line)
            rows.append(ChingCSVRow(
                id: offset,
                date: date,
                direction: direction,
                amountMinor: amountMinor,
                currencyCode: currencyCode,
                hkdMinor: hkdMinor,
                categoryName: ImportFieldCap.capped(categoryName, 200),
                accountName: ImportFieldCap.capped(accountName, 200),
                destinationAccount: ImportFieldCap.capped(destination, 200),
                merchant: ImportFieldCap.capped(merchant, 500),
                note: ImportFieldCap.capped(note, 4000),
                fingerprint: fingerprint,
                legacyFingerprint: legacyFingerprint,
                previousFingerprint: previousFingerprint,
                olderFingerprint: olderFingerprint,
                oldestFingerprint: oldestFingerprint,
                ancientFingerprint: ancientFingerprint,
                archaicFingerprint: archaicFingerprint
            ))
        }
        return (rows: rows, skippedCount: skippedCount)
    }

    /// Round7：貨幣欄寫法正規化——符號（HK$／¥／€）同中文名
    /// （港幣／日圓）都要認到，以前原樣存入做 currencyCode，
    /// 顯示／換算全部認唔到。空欄當 HKD（Ching 本地交易慣例）。
    static func normalizedCurrencyCode(_ text: String) -> String {
        // Overnight round59：貨幣欄封頂＋剝不可見／內部
        // 空格——損壞檔一欄幾千字以前原樣存入做
        // currencyCode，顯示／換算／指紋跟住膨脹（備份
        // 還原嗰邊一早封 16，Ching 漏咗）。未知三字母
        // 代碼照保留（round46 產品決定唔改）。
        let trimmed = String(LedgerSearch
            .strippingInvisibleFormatCharacters(text)
            .folding(options: [.widthInsensitive], locale: nil)
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .uppercased()
            .prefix(16))
        switch trimmed {
        case "", "HK$", "HKD", "港幣", "港元", "$": return "HKD"
        case "US$", "USD", "美元", "美金": return "USD"
        case "¥", "JPY", "日圓", "日元", "日幣": return "JPY"
        case "RMB", "CNY", "人民幣": return "CNY"
        case "€", "EUR", "歐元": return "EUR"
        case "£", "GBP", "英鎊": return "GBP"
        case "₩", "KRW", "韓元", "韓圓", "韓圜": return "KRW"
        case "฿", "THB", "泰銖": return "THB"
        case "MOP", "澳門幣": return "MOP"
        case "AUD", "澳元": return "AUD"
        case "CAD", "加元": return "CAD"
        case "SGD", "新加坡元": return "SGD"
        case "TWD", "NT$", "新台幣", "台幣": return "TWD"
        // Overnight round69 fuzz5：貨幣欄帶符號尾巴／
        // 前綴（「CNY¥」「USD$」「$USD」）以前原樣存入
        // 做 currencyCode，換算／小數位全部認唔到；抽
        // 已知代碼 token 認返。未知代碼照保留（round46
        // 決定），唔亂估。
        case "HK", "元": return "HKD"
        case "US": return "USD"
        case "円": return "JPY"
        // Overnight round79 fuzz6：常見貨幣縮寫／符號／
        // 簡體名／英文名以前原樣存入做 currencyCode，
        // 換算同小數位全部認唔到（S$／A$／RM 係星馬澳
        // 月結單日常寫法，港幣簡體「港币」同理）。
        case "S$", "新加坡幣", "坡币": return "SGD"
        case "A$", "澳幣", "澳币": return "AUD"
        case "C$", "加幣", "加币": return "CAD"
        case "NZ$", "紐元", "紐幣", "纽元", "纽币": return "NZD"
        case "RM", "令吉", "馬來西亞令吉",
             "马来西亚令吉", "馬幣", "马币": return "MYR"
        case "₹", "盧比", "卢比", "印度盧比": return "INR"
        // Round183：₫／Rp 貨幣寫法（parser／月結單
        // 一早認，Ching 貨幣欄同 Watch 符號貨幣經
        // 呢度正規化以前認唔到）——Ching「₫」原樣
        // 存做 currencyCode 換算認唔到，Watch「₫」
        // 成份 payload 拒絕入唔到帳。trimmed 已
        // uppercased，Rp 寫做 RP。
        case "₫", "越南盾": return "VND"
        case "RP", "印尼盾": return "IDR"
        case "₱", "菲律賓比索", "菲律宾比索": return "PHP"
        // Round187：₺／里拉貨幣寫法（AI／月結單一早
        // 認，Ching 貨幣欄同 Watch 符號貨幣經呢度
        // 正規化以前認唔到）——Ching「₺」原樣存做
        // currencyCode 換算認唔到，Watch「₺」成份
        // payload 拒絕入唔到帳。真未知照舊保留／拒。
        case "₺", "土耳其里拉", "里拉": return "TRY"
        // Round191：zł／Kč 貨幣寫法（AI／月結單一早
        // 認，Ching 貨幣欄同 Watch 符號貨幣經呢度
        // 正規化以前認唔到）——Ching「zł」原樣存做
        // currencyCode 換算認唔到，Watch「zł」成份
        // payload 拒絕入唔到帳。trimmed 已
        // uppercased，zł／Kč 寫做 ZŁ／KČ。淨「克朗」
        // 唔認（多國克朗，唔估）；真未知照舊保留／拒。
        case "ZŁ", "茲羅提", "兹罗提": return "PLN"
        case "KČ", "捷克克朗": return "CZK"
        // Round195：Ft／福林貨幣寫法（AI／月結單一早
        // 認，Ching 貨幣欄同 Watch 符號貨幣經呢度
        // 正規化以前認唔到）——Ching「Ft」原樣存做
        // currencyCode 換算認唔到，Watch「Ft」成份
        // payload 拒絕入唔到帳。trimmed 已 uppercased，
        // Ft／forint 寫做 FT／FORINT；真未知照舊保留／拒。
        case "FT", "福林", "匈牙利福林",
             "FORINT", "FORINTS": return "HUF"
        // Round199：R$／雷亞爾貨幣寫法（AI／月結
        // 單一早認，Ching 貨幣欄同 Watch 符號貨幣
        // 經呢度正規化以前認唔到）——Ching「R$」
        // 原樣存做 currencyCode 換算認唔到，Watch
        // 「R$」成份 payload 拒絕入唔到帳。真未知
        // 照舊保留／拒，字串金額照舊拒（Round43）。
        case "R$", "雷亞爾", "巴西雷亞爾",
             "REAL", "REAIS": return "BRL"
        // Round203：R／蘭特貨幣寫法（AI／月結單一早
        // 認，Ching 貨幣欄同 Watch 符號貨幣經呢度
        // 正規化以前認唔到）——Ching「R」原樣存做
        // currencyCode 換算認唔到，Watch「R」成份
        // payload 拒絕入唔到帳。trimmed 已
        // uppercased，rand 寫做 RAND；真未知照舊
        // 保留／拒，字串金額照舊拒（Round43）。
        case "R", "蘭特", "南非蘭特",
             "RAND", "RANDS": return "ZAR"
        // Round207：迪拉姆貨幣寫法（parser／月結單／
        // AI 一早認，Ching 貨幣欄同 Watch 符號貨幣經
        // 呢度正規化以前認唔到）——Ching「迪拉姆」原樣
        // 存做 currencyCode 換算認唔到，Watch「迪拉姆」
        // 成份 payload 拒絕入唔到帳。DIRHAM 一早認；
        // 真未知照舊保留／拒，字串金額照舊拒
        // （Round43）。
        case "迪拉姆", "阿聯酋迪拉姆",
             "阿联酋迪拉姆": return "AED"
        // Round211：៛／瑞爾貨幣寫法（AI／月結單一早
        // 認，Ching 貨幣欄同 Watch 符號貨幣經呢度
        // 正規化以前認唔到）——Ching「៛」原樣存做
        // currencyCode 換算認唔到，Watch「៛」成份
        // payload 拒絕入唔到帳。trimmed 已
        // uppercased，riel 寫做 RIEL；真未知照舊
        // 保留／拒，字串金額照舊拒（Round43）。
        case "៛", "瑞爾", "柬埔寨瑞爾",
             "RIEL", "RIELS": return "KHR"
        // Round215：৳／塔卡貨幣寫法（AI／月結單一早
        // 認，Ching 貨幣欄同 Watch 符號貨幣經呢度
        // 正規化以前認唔到）——Ching「৳」原樣存做
        // currencyCode 換算認唔到，Watch「৳」成份
        // payload 拒絕入唔到帳。trimmed 已
        // uppercased，taka 寫做 TAKA；真未知照舊
        // 保留／拒，字串金額照舊拒（Round43）。
        case "৳", "塔卡", "孟加拉塔卡",
             "TAKA", "TAKAS": return "BDT"
        // Round219：緬元／kyat 貨幣寫法（AI／月結
        // 單一早認，Ching 貨幣欄同 Watch 符號貨幣
        // 經呢度正規化以前認唔到）——Ching「緬元」
        // 原樣存做 currencyCode 換算認唔到，Watch
        // 「kyat」成份 payload 拒絕入唔到帳。trimmed
        // 已 uppercased，kyat 寫做 KYAT；真未知照舊
        // 保留／拒，字串金額照舊拒（Round43）。
        case "緬元", "緬甸元", "緬幣",
             "KYAT", "KYATS": return "MMK"
        // Round223：汶萊元／brunei dollar 貨幣寫法
        // （AI／月結單一早認，Ching 貨幣欄同 Watch
        // 符號貨幣經呢度正規化以前認唔到）——Ching
        // 「汶萊元」原樣存做 currencyCode 換算認唔
        // 到，Watch「brunei dollar」成份 payload
        // 拒絕入唔到帳。trimmed 已 uppercased＋去空
        // 格，brunei dollar 寫做 BRUNEIDOLLAR；真
        // 未知照舊保留／拒，字串金額照舊拒
        // （Round43）。
        case "汶萊元", "文萊元", "汶萊幣", "汶幣",
             "BRUNEIDOLLAR", "BRUNEIDOLLARS":
            return "BND"
        // Round227：斯里蘭卡／巴基斯坦盧比長名貨幣
        // 寫法（後備匯率一早有 LKR／PKR，淨「盧比」
        // 一早當 INR）——Ching「斯里蘭卡盧比」以前
        // 原樣存做 currencyCode 換算認唔到，Watch
        // 同寫法成份 payload 拒絕。trimmed 已
        // uppercased＋去空格，英文長名寫做
        // SRILANKARUPEE；淨盧比照舊 INR，真未知
        // 照舊保留／拒，字串金額照舊拒（Round43）。
        case "斯里蘭卡盧比", "斯里兰卡卢比",
             "SRILANKARUPEE", "SRILANKARUPEES":
            return "LKR"
        case "巴基斯坦盧比", "巴基斯坦卢比",
             "PAKISTANRUPEE", "PAKISTANRUPEES":
            return "PKR"
        // Round235：其餘支援貨幣長名（瑞典／挪威／
        // 丹麥克朗、科威特／巴林第納爾、阿曼／
        // 沙特／卡塔爾里亞爾、墨西哥比索，後備
        // 匯率一早有 SEK／NOK／DKK／KWD／BHD／
        // OMR／SAR／QAR／MXN）以前原樣存做
        // currencyCode 換算認唔到，Watch 同寫法
        // 成份 payload 拒絕。trimmed 已 uppercased
        // ＋去空格，英文長名寫做 SWEDISHKRONA；
        // 淨「克朗／第納爾／里亞爾／比索」多國
        // 共用照舊唔估，真未知照舊保留／拒。
        case "瑞典克朗", "SWEDISHKRONA",
             "SWEDISHKRONAS": return "SEK"
        case "挪威克朗", "NORWEGIANKRONE",
             "NORWEGIANKRONER": return "NOK"
        case "丹麥克朗", "丹麦克朗", "DANISHKRONE",
             "DANISHKRONER": return "DKK"
        case "科威特第納爾", "科威特第纳尔",
             "KUWAITIDINAR", "KUWAITIDINARS":
            return "KWD"
        case "巴林第納爾", "巴林第纳尔",
             "BAHRAINIDINAR", "BAHRAINIDINARS":
            return "BHD"
        case "阿曼里亞爾", "阿曼里亚尔",
             "OMANIRIAL", "OMANIRIALS": return "OMR"
        case "沙特里亞爾", "沙地里亞爾",
             "沙特里亚尔", "SAUDIRIYAL",
             "SAUDIRIYALS": return "SAR"
        case "卡塔爾里亞爾", "卡塔尔里亚尔",
             "QATARIRIYAL", "QATARIRIYALS":
            return "QAR"
        case "墨西哥比索", "MEXICANPESO",
             "MEXICANPESOS": return "MXN"
        // Round259：港人口語貨幣名（歐羅／英磅／
        // 澳紙／加紙／紐紙／台紙／美鈔／日紙／
        // 韓紙＋簡體寫法，AI 守衛 Round130 一早
        // 認）＋其餘貨幣符號（₽／₴／₸／₼／₾／
        // ֏／₭／₮，AI 符號表一早認）以前存檔／
        // 快照寫呢啲形認唔到——Widget／Watch 跌
        // HKD、Watch context 成份拒收。真未知照舊。
        case "歐羅", "欧罗": return "EUR"
        case "英磅": return "GBP"
        case "澳紙", "澳纸": return "AUD"
        case "加紙", "加纸": return "CAD"
        case "紐紙", "纽纸": return "NZD"
        case "台紙", "台纸": return "TWD"
        case "美鈔", "美钞", "美纸": return "USD"
        case "日紙", "日纸": return "JPY"
        case "韓紙", "韩纸": return "KRW"
        case "港纸": return "HKD"
        case "₽": return "RUB"
        case "₴": return "UAH"
        case "₸": return "KZT"
        case "₼": return "AZN"
        case "₾": return "GEL"
        case "֏": return "AMD"
        case "₭": return "LAK"
        case "₮": return "MNT"
        // Round239：其餘支援貨幣英文長名（澳元／
        // 加元／新加坡元／紐元／菲律賓比索／
        // 印尼盾／越南盾／印度盧比，AI／收據
        // detectCurrency 一早認 australian／
        // canadian／singapore／new zealand
        // dollar）以前原樣存做 currencyCode
        // 換算認唔到，Watch 同寫法成份 payload
        // 拒絕。trimmed 已 uppercased＋去空格，
        // 英文長名寫做 AUSTRALIANDOLLAR；淨
        // 「比索／盾」多國共用照舊唔估，真未知
        // 照舊保留／拒，字串金額照舊拒。
        case "AUSTRALIANDOLLAR",
             "AUSTRALIANDOLLARS": return "AUD"
        case "CANADIANDOLLAR",
             "CANADIANDOLLARS": return "CAD"
        case "SINGAPOREDOLLAR",
             "SINGAPOREDOLLARS": return "SGD"
        case "NEWZEALANDDOLLAR",
             "NEWZEALANDDOLLARS": return "NZD"
        case "PHILIPPINEPESO",
             "PHILIPPINEPESOS": return "PHP"
        case "INDONESIANRUPIAH", "RUPIAH",
             "RUPIAHS": return "IDR"
        case "VIETNAMESEDONG": return "VND"
        case "INDIANRUPEE",
             "INDIANRUPEES": return "INR"
        // Round243：其餘支援貨幣英文長名
        // （polish zloty／czech koruna／
        // hungarian forint／turkish lira／
        // south african rand／brazilian
        // real／cambodian riel／swiss
        // franc／taiwan dollar／malaysian
        // ringgit／thai baht／south korean
        // won／japanese yen／chinese yuan／
        // british pound／hong kong dollar／
        // macanese pataca／bangladeshi
        // taka／myanmar kyat／uae dirham，
        // 後備匯率一早有）以前原樣存做
        // currencyCode 換算認唔到，Watch
        // 同寫法成份 payload 拒絕。trimmed
        // 已 uppercased＋去空格＋封 16，
        // 超 16 嘅複數截到單數照認；淨
        // 「克朗／里拉」以外多國共用名
        // 照舊唔估（里拉／福林一早認）。
        case "波蘭茲羅提", "波兰兹罗提",
             "POLISHZLOTY", "POLISHZLOTYS":
            return "PLN"
        case "CZECHKORUNA", "CZECHKORUNAS":
            return "CZK"
        case "HUNGARIANFORINT",
             "HUNGARIANFORINTS": return "HUF"
        case "TURKISHLIRA", "TURKISHLIRAS":
            return "TRY"
        case "SOUTHAFRICANRAND": return "ZAR"
        case "BRAZILIANREAL",
             "BRAZILIANREAIS": return "BRL"
        case "CAMBODIANRIEL",
             "CAMBODIANRIELS": return "KHR"
        case "SWISSFRANC", "SWISSFRANCS":
            return "CHF"
        case "TAIWANDOLLAR", "TAIWANDOLLARS":
            return "TWD"
        case "MALAYSIANRINGGIT": return "MYR"
        case "THAIBAHT", "THAIBAHTS": return "THB" // Round247 複數
        case "SOUTHKOREANWON",
             "SOUTHKOREANWONS": return "KRW"
        case "JAPANESEYEN", "JAPANESEYENS": return "JPY"
        case "CHINESEYUAN", "CHINESEYUANS": return "CNY"
        case "BRITISHPOUND", "BRITISHPOUNDS",
             "POUNDSTERLING": return "GBP"
        case "HONGKONGDOLLAR",
             "HONGKONGDOLLARS": return "HKD"
        case "MACANESEPATACA",
             "MACANESEPATACAS": return "MOP"
        case "BANGLADESHITAKA",
             "BANGLADESHITAKAS": return "BDT"
        case "MYANMARKYAT", "MYANMARKYATS":
            return "MMK"
        case "UAEDIRHAM", "UAEDIRHAMS":
            return "AED"
        case "港币": return "HKD"
        case "人民币": return "CNY"
        case "欧元": return "EUR"
        case "英镑": return "GBP"
        case "韩元", "韩圆", "韓幣", "韩币": return "KRW"
        case "泰铢", "泰幣", "泰币": return "THB"
        case "澳门币", "澳門元", "澳门元": return "MOP"
        case "新台币", "台币": return "TWD"
        case "瑞士法郎", "法郎": return "CHF"
        case "HKDOLLAR", "HKDOLLARS": return "HKD"
        case "USDOLLAR", "USDOLLARS": return "USD"
        case "YEN", "YENS": return "JPY"
        case "EURO", "EUROS": return "EUR"
        case "WON", "WONS": return "KRW"
        case "BAHT", "BAHTS": return "THB"
        case "RINGGIT", "RINGGITS": return "MYR"
        case "RUPEE", "RUPEES": return "INR"
        case "DIRHAM", "DIRHAMS": return "AED"
        case "FRANC", "FRANCS": return "CHF"
        // Round251：短英文貨幣名（renminbi／yuan／
        // zloty／koruna／lira／dong／pataca／
        // pounds sterling，AI／收據 detectCurrency
        // 一早認 renminbi／yuan／pataca／dong／
        // zloty／lira）以前原樣存做 currencyCode
        // 換算認唔到，Watch 同寫法成份拒收；淨
        // 「克朗／比索／第納爾／里亞爾」多國
        // 共用照舊唔估（lira 跟中文里拉當 TRY）。
        case "RENMINBI", "YUAN", "YUANS": return "CNY"
        case "ZLOTY", "ZLOTYS": return "PLN"
        case "KORUNA", "KORUNAS": return "CZK"
        case "LIRA", "LIRAS": return "TRY"
        case "DONG": return "VND"
        case "PATACA", "PATACAS": return "MOP"
        case "POUNDSSTERLING": return "GBP"
        // Round255：中文長名／口語貨幣名（澳大利亞元／
        // 澳洲元／加拿大元／新西蘭元／印度尼西亞盾／
        // 港紙／美紙／坡紙／人仔／臺幣／新加坡币／
        // 簡體長名）以前原樣存做 currencyCode 換算
        // 認唔到，Watch 同寫法成份拒收；金額標記／
        // normalizedCode 一早認部分。真未知照舊保留。
        case "澳大利亞元", "澳大利亚元", "澳洲元":
            return "AUD"
        case "加拿大元": return "CAD"
        case "新西蘭元", "新西兰元": return "NZD"
        case "印度尼西亞盾", "印度尼西亚盾":
            return "IDR"
        case "印度卢比": return "INR"
        case "南非兰特": return "ZAR"
        case "巴西雷亚尔": return "BRL"
        case "柬埔寨瑞尔": return "KHR"
        case "缅甸元": return "MMK"
        case "汶莱元", "文莱元": return "BND"
        case "港紙": return "HKD"
        case "美紙": return "USD"
        case "坡紙", "新加坡币": return "SGD"
        case "人仔": return "CNY"
        case "臺幣": return "TWD"
        default:
            let knownCodes: Set<String> = [
                "HKD", "USD", "JPY", "CNY", "EUR", "GBP", "KRW",
                "THB", "MOP", "AUD", "CAD", "SGD", "TWD", "NZD",
                "CHF", "MYR", "PHP", "IDR", "VND", "INR", "AED",
                "KWD", "BHD", "OMR", "SEK", "NOK", "DKK", "PLN",
                "CZK", "HUF", "TRY", "ZAR", "MXN", "BRL", "SAR",
                "QAR", "LKR", "PKR", "BDT", "MMK", "KHR", "BND"
            ]
            let tokens = trimmed
                .components(separatedBy: CharacterSet.letters.inverted)
                .filter { !$0.isEmpty }
            for token in tokens {
                if token == "RMB" { return "CNY" }
                if knownCodes.contains(token) { return token }
            }
            return trimmed
        }
    }

    /// 預覽：去重、戶口、唔啱分類。existingFingerprints 包括垃圾桶入面嘅。
    static func preview(
        rows: [ChingCSVRow],
        existingFingerprints: Set<String>,
        knownAccounts: [String],
        knownCategoryNames: Set<String>,
        existingFingerprintCounts: [String: Int]? = nil,
        skippedCount: Int = 0
    ) -> ChingCSVPreview {
        // Round7 multiset 去重：同一檔入面兩筆完全相同嘅真交易
        // （同分鐘買兩杯咖啡、增值兩次）以前第二筆俾當重複
        // 靜靜雞唔見。俾咗現有筆數就逐筆扣：檔有 2 筆、庫有
        // 0 筆入晒 2 筆；再入同一檔庫有 2 筆就跳晒 2 筆；
        // 庫得 1 筆就入返 1 筆。冇俾 counts（舊呼叫方）維持
        // 以前 Set 語義：同檔相同行第二筆判重複。
        var fresh: [ChingCSVRow] = []
        var duplicates = 0
        // Round159：現有指紋索引 key 跟備份清洗同一把尺——
        // 庫入面舊交易指紋夾零寬／padded 以前 exact key 對
        // 唔上 Ching 行乾淨指紋，同一檔再匯入成筆重複
        // （月結單／備份還原同一漏網，Ching 呢邊補返）。
        // caller 傳 exact key 照收，呢度合併清洗後筆數。
        let cleanedCounts = existingFingerprintCounts.map { counts in
            var cleaned: [String: Int] = [:]
            for (fingerprint, count) in counts {
                let key = BackupHelper.cleanedBackupFingerprint(
                    fingerprint)
                if !key.isEmpty {
                    cleaned[key, default: 0] += count
                }
            }
            return cleaned
        }
        if var remaining = cleanedCounts {
            for row in rows {
                // 新舊指紋任何一個有剩餘筆數都當重複（舊版匯入
                // 存嘅係舊指紋），扣一筆。
                if let matched = row.allFingerprints.first(where: {
                    (remaining[$0] ?? 0) > 0
                }) {
                    remaining[matched, default: 0] -= 1
                    duplicates += 1
                } else {
                    fresh.append(row)
                }
            }
        } else {
            var seen = Set(existingFingerprints.map {
                BackupHelper.cleanedBackupFingerprint($0)
            }.filter { !$0.isEmpty })
            for row in rows {
                if row.allFingerprints.contains(where: {
                    seen.contains($0)
                }) {
                    duplicates += 1
                } else {
                    seen.formUnion(row.allFingerprints)
                    fresh.append(row)
                }
            }
        }
        // Overnight round10：戶口身份去重（Cash／現金／mox／Mox
        // 係同一戶口）。以前 exact 去重，匯入會將別名寫法加做
        // 自訂戶口，戶口 picker 出重複行、預覽報「新增戶口」
        // 其實係 preset。保留第一次出現嘅寫法。
        var accounts: [String] = []
        var accountIdentities: Set<String> = []
        // Round136 效能：戶口／分類名重複率極高，identity
        // folding 按原字串 cache——50k 行匯入預覽以前逐行
        // folding 同一個戶口名兩次（來源＋目的地）。
        var accountIdentityCache: [String: String] = [:]
        func accountIdentity(_ name: String) -> String {
            if let cached = accountIdentityCache[name] {
                return cached
            }
            let key = AccountBalanceCalculator
                .accountIdentityKey(name)
            accountIdentityCache[name] = key
            return key
        }
        for row in fresh {
            if accountIdentities.insert(
                accountIdentity(row.accountName)).inserted {
                accounts.append(row.accountName)
            }
            if !row.destinationAccount.isEmpty
                && accountIdentities.insert(
                    accountIdentity(row.destinationAccount)).inserted {
                accounts.append(row.destinationAccount)
            }
        }
        let knownIdentities = Set(knownAccounts.map {
            AccountBalanceCalculator.accountIdentityKey($0)
        })
        let newAccounts = accounts.filter {
            !knownIdentities.contains(
                AccountBalanceCalculator.accountIdentityKey($0))
        }
        var unmatchedCounts: [String: Int] = [:]
        var unmatchedOrder: [String] = []
        // Overnight round69 fuzz5：分類身份變體（簡體
        // 「餐饮」、英文「Dining」、padded／零寬）以前
        // exact 對唔上，預覽逐個問用戶、預設對應去購物，
        // 統計／預算嗰邊明明認得係餐飲。身份認到（內置／
        // autoMap／已知自訂）就唔使問。
        let knownCategoryIdentities = Set(
            knownCategoryNames.map { LedgerSearch.identityKey($0) })
        let autoMapIdentities = Set(
            autoMap.keys.map { LedgerSearch.identityKey($0) })
        var categoryIdentityCache: [String: String] = [:]
        var categoryMatchCache: [String: Bool] = [:]
        for row in fresh where row.direction != .transfer {
            let name = row.categoryName
            let identity: String
            if let cached = categoryIdentityCache[name] {
                identity = cached
            } else {
                identity = LedgerSearch.identityKey(name)
                categoryIdentityCache[name] = identity
            }
            let identityMatched: Bool
            if let cached = categoryMatchCache[name] {
                identityMatched = cached
            } else {
                identityMatched = LedgerStats
                    .categoryIdentityMatch(raw: name) != nil
                categoryMatchCache[name] = identityMatched
            }
            if name.isEmpty || autoMap[name] != nil
                || knownCategoryNames.contains(name)
                || autoMapIdentities.contains(identity)
                || knownCategoryIdentities.contains(identity)
                || identityMatched {
                continue
            }
            if unmatchedCounts[name] == nil { unmatchedOrder.append(name) }
            unmatchedCounts[name, default: 0] += 1
        }
        let dates = fresh.map { $0.date }
        return ChingCSVPreview(
            rows: rows,
            freshRows: fresh,
            duplicateCount: duplicates,
            expenseCount: fresh.filter { $0.direction == .expense }.count,
            incomeCount: fresh.filter { $0.direction == .income }.count,
            transferCount: fresh.filter { $0.direction == .transfer }.count,
            fromDate: dates.min(),
            toDate: dates.max(),
            accounts: accounts,
            newAccounts: newAccounts,
            unmatchedCategories: unmatchedOrder.map { (name: $0, count: unmatchedCounts[$0] ?? 0) },
            skippedCount: skippedCount
        )
    }

    /// 用戶對每個唔啱分類嘅決定。
    enum CategoryChoice: Equatable {
        case addNew
        case mapTo(String)
    }

    /// 確認匯入：入已確認交易，新增戶口記入 customAccounts，新分類記入 customCategories。
    @MainActor
    static func performImport(
        preview: ChingCSVPreview,
        choices: [String: CategoryChoice],
        context: ModelContext,
        ledgerName: String
    ) -> Int {
        // Overnight round18：讀唔到現有交易唔可以當「冇交易」
        // 照入——去重索引係空嘅，成份檔會重複入帳（同備份
        // 還原 Round6 一致）。回 -1，UI 出儲存失敗訊息。
        guard let existing = try? context.fetch(
            FetchDescriptor<LedgerTransaction>()) else {
            return -1
        }
        // Round7：同 preview 一樣 multiset 扣筆數，唔好將同一檔
        // 入面第二筆相同真交易當重複；確認兩次嗰陣庫入面筆數
        // 已經夠，照樣全部跳過。
        var remaining: [String: Int] = [:]
        for transaction in existing {
            // Round159：同 preview 一把尺，索引 key 清洗
            // （見 preview），變體指紋舊筆照擋再匯入。
            let key = BackupHelper.cleanedBackupFingerprint(
                transaction.fingerprint)
            if !key.isEmpty {
                remaining[key, default: 0] += 1
            }
        }
        // 帳本名正規化：padding 帳本名入嘅交易會變孤兒。
        let normalizedLedger = FeatureStore.normalizedLedgerName(ledgerName)
        let resolvedLedgerName = normalizedLedger.isEmpty
            ? "個人" : normalizedLedger
        var inserted = 0
        // Round136 效能：resolveCategory 結果只跟方向＋分類名
        // （choices 成次匯入固定），按名 cache。以前逐行掃
        // autoMap 身份＋customCategories（上限 2000）逐個
        // identityKey folding，50k 行×自訂分類多嗰陣係
        // 千萬級 folding。結果同逐行解析完全一致。
        var resolvedCache: [String: (category: ExpenseCategory, customName: String)] = [:]
        for row in preview.freshRows {
            if let matched = row.allFingerprints.first(where: {
                (remaining[$0] ?? 0) > 0
            }) {
                remaining[matched, default: 0] -= 1
                continue
            }
            let resolveKey = row.direction.rawValue
                + "|" + row.categoryName
            let resolved: (category: ExpenseCategory, customName: String)
            if let cached = resolvedCache[resolveKey] {
                resolved = cached
            } else {
                resolved = resolveCategory(row: row, choices: choices)
                resolvedCache[resolveKey] = resolved
            }
            let transaction = LedgerTransaction(
                createdAt: row.date,
                amountMinor: row.amountMinor,
                currencyCode: row.currencyCode,
                direction: row.direction,
                merchant: row.merchant,
                category: resolved.category,
                fingerprint: row.fingerprint,
                source: .csvImport,
                status: .confirmed,
                accountName: row.accountName,
                note: row.note
            )
            transaction.hkdMinor = row.hkdMinor
            transaction.destinationAccount = row.destinationAccount
            transaction.ledgerName = resolvedLedgerName
            transaction.customCategoryName = resolved.customName
            context.insert(transaction)
            inserted += 1
        }
        do {
            try context.save()
        } catch {
            // Round21：儲存失敗回 -1（唔係 0——0 係全重複），
            // rollback 已 insert 交易，UI 要出儲存失敗訊息，
            // 唔好報「新增 0 筆」令人以為匯入咗。
            context.rollback()
            return -1
        }
        // Overnight round18：新分類／新戶口等交易 save 成功先
        // 寫入設定。以前 save 之前就寫，save 失敗回 -1 但
        // 分類／戶口已經註冊咗，設定頁多咗啲冇交易用嘅名。
        // resolveCategory 唔靠呢度先寫：addNew 選擇本身已經
        // 回自訂名，已有自訂分類一早喺清單入面。
        var customCategories = FeatureStore.customCategories
        for (name, choice) in choices where choice == .addNew {
            // Overnight round69 fuzz5：自訂分類／戶口清單
            // 封頂 2000，同備份還原 normalized 清單一致；
            // 以前損壞檔幾萬個新名成份寫入 UserDefaults，
            // 設定頁／picker 跟住卡死。
            if customCategories.count >= 2000 { break }
            if !customCategories.contains(where: { $0.name == name }) {
                customCategories.append(CustomCategory(
                    name: name,
                    icon: emojiIcon(from: name),
                    colorHex: "#748695"
                ))
            }
        }
        FeatureStore.customCategories = customCategories

        var customAccounts = UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
        for name in preview.newAccounts
        where !customAccounts.contains(where: {
            AccountBalanceCalculator.matchesAccount($0, name)
        }) && !AccountBalanceCalculator.presetAccounts.contains(where: {
            AccountBalanceCalculator.matchesAccount($0, name)
        }) {
            if customAccounts.count >= 2000 { break }
            customAccounts.append(name)
        }
        UserDefaults.standard.set(customAccounts, forKey: "customAccounts")
        return inserted
    }

    /// 分類解析：轉賬固定其他＋自訂名轉賬；飲食→餐飲；已知分類照用；
    /// 用戶揀加新分類就用自訂名；對應就用揀咗嘅現有分類。
    static func resolveCategory(
        row: ChingCSVRow,
        choices: [String: CategoryChoice]
    ) -> (category: ExpenseCategory, customName: String) {
        if row.direction == .transfer {
            return (.other, "轉賬")
        }
        let name = row.categoryName
        if name.isEmpty {
            return (.other, "")
        }
        if let mapped = autoMap[name], let category = ExpenseCategory(rawValue: mapped) {
            return (category, "")
        }
        // Overnight round69 fuzz5：身份變體同 preview
        // 一致——autoMap 簡體鍵（「工资」→薪金）、內置
        // 分類簡體／英文寫法、自訂分類變體（用返現有
        // 自訂名寫法，唔好拆多個分類）。
        let identity = LedgerSearch.identityKey(name)
        // Round136：autoMap 身份表預先計好（static），唔好
        // 逐行逐鍵 folding；鍵按排序入表，身份撞鍵嗰陣
        // 結果確定（以前跟 Dictionary 迭代次序隨機）。
        if let mapped = autoMapByIdentity[identity],
           let category = ExpenseCategory(rawValue: mapped) {
            return (category, "")
        }
        if let category = LedgerStats.categoryIdentityMatch(raw: name) {
            return (category, "")
        }
        if let custom = FeatureStore.customCategories.first(where: {
            LedgerSearch.identityKey($0.name) == identity
        }) {
            return (.other, custom.name)
        }
        switch choices[name] {
        case .addNew:
            return (.other, name)
        case .mapTo(let target):
            if let category = ExpenseCategory(rawValue: target) {
                return (category, "")
            }
            return (.other, target)
        case nil:
            // 用戶未揀（唔應該發生，UI 會俾預設）：跟建議對應，冇建議就其他。
            if let suggested = suggestedMap[name], let category = ExpenseCategory(rawValue: suggested) {
                return (category, "")
            }
            return (.other, "")
        }
    }

    static func emojiIcon(from name: String) -> String {
        for character in name where character.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
            return String(character)
        }
        return "🐾"
    }

    /// 金額文字 → minor units（小數位跟 CurrencyMinorUnits：
    /// JPY／KRW／VND／IDR 零位、KWD／BHD／OMR 三位、其餘兩位）。
    /// 支援千分位逗號。
    static func minorUnits(_ text: String, currencyCode: String) -> Int? {
        // Round64：金額欄帶 HK$／$／空格、或者負號（銀行寫法
        // "-128.00" 支出）都要入到；方向由 Type 欄決定，
        // 金額取絕對值，同月結單匯入一致。
        // Overnight round32：全形數字／小數逗號先正規化
        // （「128,50」唔好變 12850、「１２８」唔好成行跳過）。
        var cleaned = AmountTextNormalizer.normalized(
            text.trimmingCharacters(in: .whitespacesAndNewlines))
        // Round7：會計括號負數「(128.00)」、尾隨負號「128.00-」、
        // 舊匯出防公式前置引號「'-128.00」都要入到（方向由
        // Type 欄決定，金額取絕對值）。
        if cleaned.hasPrefix("'") { cleaned = String(cleaned.dropFirst()) }
        if cleaned.hasPrefix("(") && cleaned.hasSuffix(")") && cleaned.count > 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        if cleaned.hasSuffix("-") && cleaned.count > 1 {
            cleaned = String(cleaned.dropLast())
        }
        // Overnight round103：尾隨正／整（「128港幣正／
        // 128元整」）以前後綴標記對唔上成行計壞行，金額欄
        // round94 已認、CSV 漏咗。剝走之後標記貨幣把關
        // 照舊（128美元正＋Currency HKD 照拒）。
        if (cleaned.hasSuffix("正") || cleaned.hasSuffix("整"))
            && cleaned.count > 1 {
            cleaned = String(cleaned.dropLast())
        }
        cleaned = cleaned.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespaces)
        // Overnight round111 final fuzz：仙／分／毫／角／毛
        // 尾（「128仙」＝HKD 1.28、「128毫」＝12.80）以前
        // numeric pattern 唔合格成行跳過。只認港幣／澳門幣
        // （仙位貨幣），其他貨幣欄寫仙位係矛盾，拒絕唔估。
        var centDivisor = 1
        if let last = cleaned.last,
           "仙分毫角毛".contains(last), cleaned.count > 1 {
            let code = currencyCode
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            guard code == "HKD" || code == "MOP" else {
                return nil
            }
            centDivisor = (last == "仙" || last == "分") ? 100 : 10
            cleaned = String(cleaned.dropLast())
        }
        // 「-HK$128」負號喺貨幣標記前，先剝負號再剝標記。
        // Overnight round32：符號只准一個——「--128」／「+-128」
        // 係損壞寫法，以前剝兩次照入帳，方向金額都估。
        var signStripped = false
        if cleaned.hasPrefix("-") || cleaned.hasPrefix("+") {
            cleaned = String(cleaned.dropFirst())
            signStripped = true
        }
        // 貨幣標記前綴／後綴（HKD128、¥1000、128元）剝走；
        // 大小楷唔拘。用 uppercased 對照，drop 返原文長度。
        // Overnight round32：NT$／MOP$ 前綴以前認唔到成行
        // 跳過（台幣金額欄好常見 NT$ 寫法）。
        // Overnight round69 fuzz5：標記貨幣同 Currency 欄
        // 唔符（Amount 寫 US$128、Currency 寫 HKD，或者
        // Amount (HKD) 欄寫 US$1000）以前照剝標記當欄
        // 貨幣入帳，金額靜靜雞錯貨幣。明確標記唔符就
        // 拒絕嗰欄（行計壞行／港幣欄跌返換算），同
        // round63 金額欄固定幣別同一把尺；「$」歧義唔
        // 判、「¥」認 JPY／CNY、「元」認 HKD／CNY／TWD。
        // 中文標記前綴（「港幣128」）以前剝唔到成行跳過，
        // 一併認埋。
        let currencyTokens: [(token: String, codes: Set<String>?)] = [
            // Round251：HK/US dollar 標記排 HKD／USD
            // 代碼之前，唔好剝剩「OLLARS」成行壞行。
            ("HKDOLLARS", ["HKD"]), ("HKDOLLAR", ["HKD"]),
            ("USDOLLARS", ["USD"]), ("USDOLLAR", ["USD"]),
            ("HK$", ["HKD"]), ("US$", ["USD"]), ("NT$", ["TWD"]),
            ("MOP$", ["MOP"]), ("HKD", ["HKD"]), ("USD", ["USD"]),
            ("JPY", ["JPY"]), ("CNY", ["CNY"]), ("RMB", ["CNY"]),
            ("EUR", ["EUR"]), ("GBP", ["GBP"]), ("KRW", ["KRW"]),
            ("THB", ["THB"]), ("MOP", ["MOP"]), ("AUD", ["AUD"]),
            ("CAD", ["CAD"]), ("SGD", ["SGD"]), ("TWD", ["TWD"]),
            ("VND", ["VND"]), ("IDR", ["IDR"]), ("KWD", ["KWD"]),
            ("BHD", ["BHD"]), ("OMR", ["OMR"]),
            // Overnight round79 fuzz6：其餘匯率表貨幣代碼
            // 做金額標記（NZD128／CHF128／MYR128…）以前
            // 剝唔到，numeric pattern 唔合格成行跳過；
            // S$／A$／C$／NZ$／RM／₹／₱ 同簡體名同理。
            // 次序要喺 "$" 之前，唔好俾歧義 $ 食咗尾。
            ("NZD", ["NZD"]), ("CHF", ["CHF"]),
            ("MYR", ["MYR"]), ("PHP", ["PHP"]),
            ("INR", ["INR"]), ("AED", ["AED"]),
            ("SEK", ["SEK"]), ("NOK", ["NOK"]),
            ("DKK", ["DKK"]), ("PLN", ["PLN"]),
            ("CZK", ["CZK"]), ("HUF", ["HUF"]),
            ("TRY", ["TRY"]), ("ZAR", ["ZAR"]),
            ("MXN", ["MXN"]), ("BRL", ["BRL"]),
            ("SAR", ["SAR"]), ("QAR", ["QAR"]),
            ("LKR", ["LKR"]), ("PKR", ["PKR"]),
            ("BDT", ["BDT"]), ("MMK", ["MMK"]),
            ("KHR", ["KHR"]), ("BND", ["BND"]),
            ("NZ$", ["NZD"]), ("S$", ["SGD"]),
            ("A$", ["AUD"]), ("C$", ["CAD"]),
            ("RM", ["MYR"]), ("₹", ["INR"]),
            ("₱", ["PHP"]),
            ("港币", ["HKD"]), ("人民币", ["CNY"]),
            ("欧元", ["EUR"]), ("英镑", ["GBP"]),
            ("韩元", ["KRW"]), ("泰铢", ["THB"]),
            ("澳门币", ["MOP"]), ("新台币", ["TWD"]),
            ("台币", ["TWD"]), ("令吉", ["MYR"]),
            ("紐元", ["NZD"]), ("纽元", ["NZD"]),
            ("瑞士法郎", ["CHF"]),
            ("港幣", ["HKD"]), ("港元", ["HKD"]),
            ("美元", ["USD"]), ("美金", ["USD"]),
            ("日圓", ["JPY"]), ("日元", ["JPY"]), ("日幣", ["JPY"]),
            ("人民幣", ["CNY"]), ("歐元", ["EUR"]),
            ("英鎊", ["GBP"]), ("韓元", ["KRW"]),
            ("泰銖", ["THB"]), ("澳門幣", ["MOP"]),
            ("澳元", ["AUD"]), ("加元", ["CAD"]),
            ("新加坡元", ["SGD"]), ("新台幣", ["TWD"]),
            ("台幣", ["TWD"]),
            // Overnight round115 fuzz2：口語／簡稱標記
            // （美紙／坡紙／港紙／加幣／紐幣／澳幣／
            // 韓幣／泰幣／馬幣／新加坡幣／澳門元／
            // 人仔／臺幣／韓圜）以前剝唔到成行計壞行，
            // 收據 detectCurrency 同編輯器一早認得。
            ("港紙", ["HKD"]), ("美紙", ["USD"]),
            ("坡紙", ["SGD"]), ("加幣", ["CAD"]),
            ("紐幣", ["NZD"]), ("澳幣", ["AUD"]),
            ("韓幣", ["KRW"]), ("韓圜", ["KRW"]),
            ("泰幣", ["THB"]), ("馬幣", ["MYR"]),
            ("新加坡幣", ["SGD"]),
            ("澳門元", ["MOP"]), ("人仔", ["CNY"]),
            ("臺幣", ["TWD"]),
            // Round239：金額標記表跟返貨幣欄／
            // 月結單（Round183–235 嘅 ₫／Rp／₺／
            // zł／Kč／Ft／R$／៛／৳ 符號同長名）
            // ——以前 Currency 欄寫 VND、金額寫
            // 「₫100,000」剝唔到標記成行計壞行，
            // 「瑞典克朗128」同理，貨幣欄認得但
            // 金額欄認唔到。長名排短名（元／
            // 盧比）之前，R$／RP／RM 排淨 R
            // 之前；標記貨幣唔符照舊拒絕成行。
            ("斯里蘭卡盧比", ["LKR"]),
            ("斯里兰卡卢比", ["LKR"]),
            ("巴基斯坦盧比", ["PKR"]),
            ("巴基斯坦卢比", ["PKR"]),
            ("印度盧比", ["INR"]), ("盧比", ["INR"]),
            ("卢比", ["INR"]),
            ("菲律賓比索", ["PHP"]),
            ("菲律宾比索", ["PHP"]),
            ("瑞典克朗", ["SEK"]), ("挪威克朗", ["NOK"]),
            ("丹麥克朗", ["DKK"]), ("丹麦克朗", ["DKK"]),
            ("捷克克朗", ["CZK"]),
            ("科威特第納爾", ["KWD"]),
            ("科威特第纳尔", ["KWD"]),
            ("巴林第納爾", ["BHD"]),
            ("巴林第纳尔", ["BHD"]),
            ("阿曼里亞爾", ["OMR"]),
            ("阿曼里亚尔", ["OMR"]),
            ("沙特里亞爾", ["SAR"]),
            ("沙地里亞爾", ["SAR"]),
            ("沙特里亚尔", ["SAR"]),
            ("卡塔爾里亞爾", ["QAR"]),
            ("卡塔尔里亚尔", ["QAR"]),
            ("墨西哥比索", ["MXN"]),
            ("柬埔寨瑞爾", ["KHR"]), ("瑞爾", ["KHR"]),
            ("孟加拉塔卡", ["BDT"]), ("塔卡", ["BDT"]),
            ("阿聯酋迪拉姆", ["AED"]),
            ("阿联酋迪拉姆", ["AED"]), ("迪拉姆", ["AED"]),
            ("匈牙利福林", ["HUF"]), ("福林", ["HUF"]),
            ("巴西雷亞爾", ["BRL"]), ("雷亞爾", ["BRL"]),
            ("南非蘭特", ["ZAR"]), ("蘭特", ["ZAR"]),
            ("土耳其里拉", ["TRY"]), ("里拉", ["TRY"]),
            // Round255：長名標記排短名之前＋中文長名／
            // 簡體長名（波蘭茲羅提後綴以前俾茲羅提先
            // 剝剩「波蘭」成行壞行；澳大利亞元／
            // 馬來西亞令吉／韓圓／坡幣／新加坡币等
            // 以前剝唔到／俾元尾剝剩國名拒絕）。
            // 標記唔符照舊拒。
            ("波蘭茲羅提", ["PLN"]),
            ("波兰兹罗提", ["PLN"]),
            ("澳大利亞元", ["AUD"]),
            ("澳大利亚元", ["AUD"]), ("澳洲元", ["AUD"]),
            ("加拿大元", ["CAD"]),
            ("新西蘭元", ["NZD"]), ("新西兰元", ["NZD"]),
            ("印度尼西亞盾", ["IDR"]),
            ("印度尼西亚盾", ["IDR"]),
            ("印度卢比", ["INR"]),
            ("馬來西亞令吉", ["MYR"]),
            ("马来西亚令吉", ["MYR"]),
            ("南非兰特", ["ZAR"]),
            ("巴西雷亚尔", ["BRL"]),
            ("柬埔寨瑞尔", ["KHR"]),
            ("缅甸元", ["MMK"]),
            ("汶莱元", ["BND"]), ("文莱元", ["BND"]),
            ("韓圓", ["KRW"]), ("韩圆", ["KRW"]),
            ("坡幣", ["SGD"]), ("新加坡币", ["SGD"]),
            ("茲羅提", ["PLN"]), ("兹罗提", ["PLN"]),
            ("越南盾", ["VND"]), ("印尼盾", ["IDR"]),
            ("緬甸元", ["MMK"]), ("緬元", ["MMK"]),
            ("緬幣", ["MMK"]),
            ("汶萊元", ["BND"]), ("文萊元", ["BND"]),
            ("汶萊幣", ["BND"]), ("汶幣", ["BND"]),
            ("SWEDISHKRONAS", ["SEK"]),
            ("SWEDISHKRONA", ["SEK"]),
            ("NORWEGIANKRONER", ["NOK"]),
            ("NORWEGIANKRONE", ["NOK"]),
            ("DANISHKRONER", ["DKK"]),
            ("DANISHKRONE", ["DKK"]),
            ("KUWAITIDINARS", ["KWD"]),
            ("KUWAITIDINAR", ["KWD"]),
            ("BAHRAINIDINARS", ["BHD"]),
            ("BAHRAINIDINAR", ["BHD"]),
            ("OMANIRIALS", ["OMR"]), ("OMANIRIAL", ["OMR"]),
            ("SAUDIRIYALS", ["SAR"]), ("SAUDIRIYAL", ["SAR"]),
            ("QATARIRIYALS", ["QAR"]),
            ("QATARIRIYAL", ["QAR"]),
            ("MEXICANPESOS", ["MXN"]),
            ("MEXICANPESO", ["MXN"]),
            // Round259：口語名／其餘符號標記同貨幣欄對齊。
            ("歐羅", ["EUR"]),
            ("欧罗", ["EUR"]),
            ("英磅", ["GBP"]),
            ("澳紙", ["AUD"]),
            ("澳纸", ["AUD"]),
            ("加紙", ["CAD"]),
            ("加纸", ["CAD"]),
            ("紐紙", ["NZD"]),
            ("纽纸", ["NZD"]),
            ("台紙", ["TWD"]),
            ("台纸", ["TWD"]),
            ("美鈔", ["USD"]),
            ("美钞", ["USD"]),
            ("美纸", ["USD"]),
            ("日紙", ["JPY"]),
            ("日纸", ["JPY"]),
            ("韓紙", ["KRW"]),
            ("韩纸", ["KRW"]),
            ("港纸", ["HKD"]),
            ("₽", ["RUB"]),
            ("₴", ["UAH"]),
            ("₸", ["KZT"]),
            ("₼", ["AZN"]),
            ("₾", ["GEL"]),
            ("֏", ["AMD"]),
            ("₭", ["LAK"]),
            ("₮", ["MNT"]),
            ("AUSTRALIANDOLLARS", ["AUD"]),
            ("AUSTRALIANDOLLAR", ["AUD"]),
            ("CANADIANDOLLARS", ["CAD"]),
            ("CANADIANDOLLAR", ["CAD"]),
            ("SINGAPOREDOLLARS", ["SGD"]),
            ("SINGAPOREDOLLAR", ["SGD"]),
            ("NEWZEALANDDOLLARS", ["NZD"]),
            ("NEWZEALANDDOLLAR", ["NZD"]),
            ("PHILIPPINEPESOS", ["PHP"]),
            ("PHILIPPINEPESO", ["PHP"]),
            ("INDONESIANRUPIAH", ["IDR"]),
            ("RUPIAH", ["IDR"]),
            ("VIETNAMESEDONG", ["VND"]),
            ("INDIANRUPEES", ["INR"]),
            ("INDIANRUPEE", ["INR"]),
            ("SRILANKARUPEES", ["LKR"]),
            ("SRILANKARUPEE", ["LKR"]),
            ("PAKISTANRUPEES", ["PKR"]),
            ("PAKISTANRUPEE", ["PKR"]),
            ("BRUNEIDOLLARS", ["BND"]),
            ("BRUNEIDOLLAR", ["BND"]),
            // Round243：金額標記表跟返貨幣欄
            // 其餘英文長名（見上）——以前
            // Currency PLN、金額寫「Polish
            // zloty 128」剝唔到標記成行計
            // 壞行，貨幣欄認得但金額欄認
            // 唔到。長名排淨 R／短名之前；
            // 標記貨幣唔符照舊拒絕成行。
            ("波蘭茲羅提", ["PLN"]),
            ("波兰兹罗提", ["PLN"]),
            ("POLISHZLOTYS", ["PLN"]),
            ("POLISHZLOTY", ["PLN"]),
            ("CZECHKORUNAS", ["CZK"]),
            ("CZECHKORUNA", ["CZK"]),
            ("HUNGARIANFORINTS", ["HUF"]),
            ("HUNGARIANFORINT", ["HUF"]),
            ("TURKISHLIRAS", ["TRY"]),
            ("TURKISHLIRA", ["TRY"]),
            ("SOUTHAFRICANRANDS", ["ZAR"]),
            ("SOUTHAFRICANRAND", ["ZAR"]),
            ("BRAZILIANREAIS", ["BRL"]),
            ("BRAZILIANREAL", ["BRL"]),
            ("CAMBODIANRIELS", ["KHR"]),
            ("CAMBODIANRIEL", ["KHR"]),
            ("SWISSFRANCS", ["CHF"]),
            ("SWISSFRANC", ["CHF"]),
            ("TAIWANDOLLARS", ["TWD"]),
            ("TAIWANDOLLAR", ["TWD"]),
            ("MALAYSIANRINGGITS", ["MYR"]),
            ("MALAYSIANRINGGIT", ["MYR"]),
            ("THAIBAHTS", ["THB"]),
            ("THAIBAHT", ["THB"]), // Round247 複數標記
            ("SOUTHKOREANWONS", ["KRW"]),
            ("SOUTHKOREANWON", ["KRW"]),
            ("JAPANESEYENS", ["JPY"]),
            ("JAPANESEYEN", ["JPY"]),
            ("CHINESEYUANS", ["CNY"]),
            ("CHINESEYUAN", ["CNY"]),
            ("BRITISHPOUNDS", ["GBP"]),
            ("BRITISHPOUND", ["GBP"]),
            ("POUNDSTERLING", ["GBP"]),
            ("HONGKONGDOLLARS", ["HKD"]),
            ("HONGKONGDOLLAR", ["HKD"]),
            ("MACANESEPATACAS", ["MOP"]),
            ("MACANESEPATACA", ["MOP"]),
            ("BANGLADESHITAKAS", ["BDT"]),
            ("BANGLADESHITAKA", ["BDT"]),
            ("MYANMARKYATS", ["MMK"]),
            ("MYANMARKYAT", ["MMK"]),
            ("UAEDIRHAMS", ["AED"]),
            ("UAEDIRHAM", ["AED"]),
            ("DIRHAMS", ["AED"]), ("DIRHAM", ["AED"]),
            // Round247：短名標記（yen／won／baht／
            // ringgit／euro／franc，貨幣欄一早認）
            // 以前金額欄剝唔到成行計壞行；複數排
            // 單數之前，標記唔符照舊拒。
            ("YENS", ["JPY"]), ("YEN", ["JPY"]),
            ("WONS", ["KRW"]), ("WON", ["KRW"]),
            ("BAHTS", ["THB"]), ("BAHT", ["THB"]),
            ("RINGGITS", ["MYR"]),
            ("RINGGIT", ["MYR"]),
            ("EUROS", ["EUR"]), ("EURO", ["EUR"]),
            ("FRANCS", ["CHF"]), ("FRANC", ["CHF"]),
            ("RIELS", ["KHR"]), ("RIEL", ["KHR"]),
            ("TAKAS", ["BDT"]), ("TAKA", ["BDT"]),
            ("KYATS", ["MMK"]), ("KYAT", ["MMK"]),
            // Round251：短英文／簡體標記（forint／
            // real／rand／rupee／renminbi／yuan／
            // zloty／koruna／lira／dong／pataca，
            // 貨幣欄一早認）以前金額欄剝唔到成行
            // 計壞行；簡體澳门元／韩币／泰币／
            // 日圆／澳币等同理。複數排單數之前，
            // 標記唔符照舊拒。
            ("FORINTS", ["HUF"]), ("FORINT", ["HUF"]),
            ("REAIS", ["BRL"]), ("REAL", ["BRL"]),
            ("RANDS", ["ZAR"]), ("RAND", ["ZAR"]),
            ("RUPEES", ["INR"]), ("RUPEE", ["INR"]),
            ("RENMINBI", ["CNY"]),
            ("YUANS", ["CNY"]), ("YUAN", ["CNY"]),
            ("ZLOTYS", ["PLN"]), ("ZLOTY", ["PLN"]),
            ("KORUNAS", ["CZK"]), ("KORUNA", ["CZK"]),
            ("LIRAS", ["TRY"]), ("LIRA", ["TRY"]),
            ("DONG", ["VND"]),
            ("PATACAS", ["MOP"]), ("PATACA", ["MOP"]),
            ("POUNDSSTERLING", ["GBP"]),
            ("澳门元", ["MOP"]), ("韩币", ["KRW"]),
            ("泰币", ["THB"]), ("日圆", ["JPY"]),
            ("日币", ["JPY"]), ("澳币", ["AUD"]),
            ("加币", ["CAD"]), ("纽币", ["NZD"]),
            ("马币", ["MYR"]), ("新加坡币", ["SGD"]),
            ("₫", ["VND"]), ("₺", ["TRY"]),
            ("៛", ["KHR"]), ("৳", ["BDT"]),
            ("ZŁ", ["PLN"]), ("KČ", ["CZK"]),
            ("FT", ["HUF"]), ("R$", ["BRL"]),
            ("RP", ["IDR"]), ("R", ["ZAR"]),
            ("¥", ["JPY", "CNY"]), ("€", ["EUR"]), ("£", ["GBP"]),
            ("₩", ["KRW"]), ("฿", ["THB"]),
            // Overnight round111 final fuzz：「128蚊／128文」
            // 以前冇標記認，成行計壞行（編輯器一早認蚊）；
            // 「128圓」港幣／人民幣／澳門幣寫法同「128元」
            // 澳門幣以前俾貨幣把關拒絕，同編輯器元／圓
            // 認 HKD／CNY／TWD／MOP 唔一致。
            ("圓", ["HKD", "CNY", "TWD", "MOP", "JPY"]),
            ("円", ["JPY"]),
            ("元", ["HKD", "CNY", "TWD", "MOP"]),
            ("蚊", ["HKD"]), ("文", ["HKD"]), ("$", nil)
        ]
        let expectedCode = currencyCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        var markerCodes: Set<String>? = nil
        for entry in currencyTokens {
            if cleaned.uppercased().hasPrefix(entry.token) {
                cleaned = String(cleaned.dropFirst(entry.token.count))
                markerCodes = entry.codes
                break
            }
        }
        for entry in currencyTokens {
            if cleaned.uppercased().hasSuffix(entry.token) {
                cleaned = String(cleaned.dropLast(entry.token.count))
                if let suffixCodes = entry.codes {
                    // 前後標記互相矛盾（HK$128USD）都拒絕。
                    if let prefixCodes = markerCodes,
                       prefixCodes.isDisjoint(with: suffixCodes) {
                        return nil
                    }
                    markerCodes = markerCodes.map {
                        $0.intersection(suffixCodes)
                    } ?? suffixCodes
                }
                break
            }
        }
        if let markerCodes = markerCodes,
           !markerCodes.contains(expectedCode) {
            return nil
        }
        // Overnight round79 fuzz6：「HK$(128.00)」括號喺
        // 貨幣標記之後，以前剝完標記剩「(128.00)」唔
        // 合格成行跳過（「(HK$128)」一早認到）。
        if cleaned.hasPrefix("(") && cleaned.hasSuffix(")")
            && cleaned.count > 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        if cleaned.hasPrefix("-") || cleaned.hasPrefix("+") {
            // 貨幣標記後嘅符號（HK$-128）先剝；標記前已經
            // 剝過又再有符號（--128）係損壞，唔入。
            guard !signStripped else { return nil }
            cleaned = String(cleaned.dropFirst())
        }
        // Round7：Decimal(string:) 會食前綴（「128abc」→128、
        // 「12.34.56」→12.34），壞金額唔可以靜靜雞變啱數入帳；
        // 成個欄位必須係純數字寫法先收。
        let numericPattern = "^[0-9]+(\\.[0-9]*)?([eE][+-]?[0-9]+)?$|^\\.[0-9]+$"
        guard cleaned.range(of: numericPattern,
                            options: .regularExpression) != nil else {
            return nil
        }
        guard let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else {
            return nil
        }
        // Overnight round2：唔再淨認 JPY／KRW——VND／IDR 零位、
        // KWD／BHD／OMR 三位同 parser／顯示共用 CurrencyMinorUnits，
        // 以前 VND 匯入會乘多 100 倍、KWD 會少一位小數。
        let exponent = CurrencyMinorUnits.exponent(for: currencyCode)
        var scaled = value
        for _ in 0..<exponent { scaled *= 10 }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        if centDivisor > 1 {
            // 仙／毫尾：上面 scaled 係「128仙」當 128 元
            // 計嘅 minor，除返單位倍數先係真 minor。
            var centRounded = Decimal()
            var divided = rounded / Decimal(centDivisor)
            NSDecimalRound(&centRounded, &divided, 0, .plain)
            rounded = centRounded
        }
        // 超出 Int 範圍嘅金額 intValue 會溢出亂值，寧願跳過嗰行。
        // Overnight round59：上限同備份還原／換算封頂一致
        // （maxConvertedMinor）——以前 Ching 金額可以去到
        // Int.max minor，入庫之後統計／顯示全部飽和，
        // 同一筆經備份還原又俾夾細，兩邊唔一致。
        guard rounded > 0,
              rounded <= Decimal(FeatureStore.maxConvertedMinor)
        else { return nil }
        let result = NSDecimalNumber(decimal: rounded).intValue
        return result > 0 ? result : nil
    }

    /// Round7：formatter 建立好貴，大檔逐行逐格式建立會好慢；
    /// 預先建立一次重用（匯入係 @MainActor 流程，唔會並行用）。
    private static let dateFormatters: [(format: String, formatter: DateFormatter)] = {
        // Overnight round18：補 dd/MM/yyyy 秒數、ISO 小數秒
        // （冇時區）、dd-MM-yyyy、yyyy.MM.dd 變體，同月結單
        // 匯入認到嘅寫法對齊，唔好同一種日期喺 Ching 流程
        // 變壞行、月結單流程入到。
        // Overnight round46：月份名格式行先（同月結單匯入
        // 一致，唔俾 yyyy-MM-dd 將「02-Dec-26」食錯日），
        // 補 yyyy年M月d日／dd.MM.yyyy／yyyyMMdd——以前同一
        // 種日期月結單流程入到、Ching 流程變壞行。
        // Overnight round79 fuzz6：星期前綴／全月份名
        // （Monday, December 1, 2026）、AM/PM 時間、
        // 兩位年份（01/12/26）同美式 MM/dd（12/31/2026，
        // 排 dd/MM 之後靠回讀驗證分，香港寫法優先）
        // 以前全部計壞行跳過。
        let formats = ["EEEE, MMMM d, yyyy", "EEE, dd MMM yyyy",
                       "dd-MMM-yyyy", "d MMM yyyy", "dd MMM yyyy",
                       "MMM d, yyyy", "MMMM d, yyyy",
                       "dd-MMM-yy", "d MMM yy",
                       "yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd",
                       "yyyy-MM-dd h:mm:ss a", "yyyy-MM-dd h:mm a",
                       "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss",
                       "yyyy-MM-dd'T'HH:mm:ss.SSS",
                       "yyyy-MM-dd'T'HH:mm:ssXXXXX",
                       "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
                       "yyyy/MM/dd HH:mm", "yyyy/MM/dd HH:mm:ss", "yyyy/MM/dd",
                       "yyyy.MM.dd HH:mm", "yyyy.MM.dd",
                       "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm",
                       "dd/MM/yyyy h:mm:ss a", "dd/MM/yyyy h:mm a",
                       "dd/MM/yyyy",
                       "dd-MM-yyyy HH:mm", "dd-MM-yyyy",
                       "dd.MM.yyyy HH:mm", "dd.MM.yyyy",
                       "dd/MM/yy", "dd-MM-yy", "dd.MM.yy",
                       "MM/dd/yyyy", "MM/dd/yy",
                       "yyyy年M月d日 HH:mm", "yyyy年M月d日", "yyyyMMdd"]
        return formats.map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            formatter.dateFormat = format
            return (format: format, formatter: formatter)
        }
    }()

    static func parseDate(_ text: String) -> Date? {
        // Round64：ISO "T" 分隔都要認；解析完回讀年月日對返原文，
        // 唔俾寬鬆解析將 2026-02-31 靜靜雞變 3 月 3 號入帳。
        // Round7：加 ISO 時區（自己匯出嘅 ...Z）、yyyy/MM/dd、
        // 香港 dd/MM/yyyy；回讀驗證跟格式次序對年月日。
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        for (format, formatter) in dateFormatters {
            if let date = formatter.date(from: trimmed) {
                let components = calendar.dateComponents(
                    [.year, .month, .day], from: date)
                guard let year = components.year,
                      (1900...2100).contains(year) else { continue }
                let datePart = trimmed
                    .split(whereSeparator: { $0 == " " || $0 == "T" })
                    .first.map(String.init) ?? trimmed
                // Overnight round46：數字組抽取涵蓋年月日／
                // 月份名／yyyyMMdd 寫法，回讀驗證唔好淨係認
                // -／／. 分隔——「2026年2月31日」寬鬆解析變
                // 3 月 3 號要擋、「31-Feb-2026」同理。
                // 月份名寫法日期本身有空格（「Dec 2, 2026」），
                // 數字組要由成個欄位抽，唔可以淨睇第一截。
                let numbers = (format.contains("MMM") ? trimmed : datePart)
                    .components(
                        separatedBy: CharacterSet.decimalDigits.inverted)
                    .filter { !$0.isEmpty }.compactMap { Int($0) }
                // 帶時區嘅 ISO 日期唔做回讀驗證：UTC 日期同
                // 香港日期可以差一日（凌晨交易），驗證會誤殺。
                if !format.contains("XXXXX") {
                    if format.contains("MMM") {
                        // 「01-Dec-2026」／「Dec 1, 2026」數字組
                        // 都係 [日, 年]。
                        guard numbers.count >= 2,
                              numbers[0] == components.day,
                              (format.contains("yyyy")
                                  ? numbers[1] == components.year
                                  : numbers[1] == (components.year ?? 0) % 100)
                        else { continue }
                    } else if format == "yyyyMMdd"
                                || (numbers.count == 1
                                    && datePart.count == 8
                                    && datePart.allSatisfy({ $0.isNumber })) {
                        // 八位純數字唔俾 yyyy-MM-dd 寬鬆解析
                        // 食咗（20260231 變 3 月 3 號），一律
                        // 按 yyyyMMdd 回讀驗證。
                        guard datePart.count == 8,
                              let tokenYear = Int(datePart.prefix(4)),
                              let tokenMonth = Int(
                                  datePart.dropFirst(4).prefix(2)),
                              let tokenDay = Int(datePart.suffix(2)),
                              tokenYear == components.year,
                              tokenMonth == components.month,
                              tokenDay == components.day
                        else { continue }
                    } else if numbers.count == 3 {
                        // Overnight round79 fuzz6：MM/dd 寫法
                        // 次序唔同、yy 兩位年份對年份尾兩位，
                        // 唔好回讀驗證誤殺啱啱加嘅格式。
                        let expected: (year: Int, month: Int, day: Int)
                        if format.hasPrefix("yyyy") {
                            expected = (numbers[0], numbers[1], numbers[2])
                        } else if format.hasPrefix("MM") {
                            expected = (numbers[2], numbers[0], numbers[1])
                        } else {
                            expected = (numbers[2], numbers[1], numbers[0])
                        }
                        let expectedYear = format.contains("yyyy")
                            ? expected.year
                            : (components.year ?? 0) / 100 * 100
                                + expected.year
                        if components.year != expectedYear
                            || components.month != expected.month
                            || components.day != expected.day {
                            continue
                        }
                    }
                }
                return date
            }
        }
        return nil
    }

    /// Round64：按 CSV record 切行（引號內換行唔切、"" 轉義），
    /// 引號唔成對就退返逐行切，唔好黏埋之後所有行。
    /// Round7：引號淨係喺欄位開頭先係 CSV 引號；商戶名入面嘅
    /// 吋號（12" 螢幕）或者引文（買咗"特價"）以前會 toggle
    /// inQuotes，之後嘅逗號／換行全部唔切，成行黏埋變壞行。
    static func splitCSVRecords(_ text: String) -> [String] {
        var records: [String] = []
        var current = ""
        var inQuotes = false
        var atFieldStart = true
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char == "\"" {
                let next = text.index(after: index)
                if inQuotes && next < text.endIndex && text[next] == "\"" {
                    current.append(char)
                    current.append(text[next])
                    index = text.index(after: next)
                    continue
                }
                if inQuotes || atFieldStart {
                    inQuotes.toggle()
                    atFieldStart = false
                    current.append(char)
                    index = next
                    continue
                }
                // 欄位中間嘅引號係普通文字。
                current.append(char)
                index = next
                continue
            }
            // Swift 將 "\r\n" 當一個 Character（grapheme cluster），
            // 唔加呢個比較，CRLF 檔成份黏埋一行、parse 出 0 行。
            if (char == "\n" || char == "\r" || char == "\r\n") && !inQuotes {
                records.append(current)
                current = ""
                atFieldStart = true
                index = text.index(after: index)
                continue
            }
            // Overnight round32：tab／分號分隔檔欄首引號一樣
            // 係 CSV 引號，唔好引號內換行俾切開。
            // Overnight round79 fuzz6：直線分隔（pipe）檔
            // 欄首引號一樣係 CSV 引號。
            if (char == "," || char == ";" || char == "\t"
                || char == "|") && !inQuotes {
                atFieldStart = true
            } else if char != "\u{FEFF}"
                        && !char.unicodeScalars.allSatisfy({
                            CharacterSet.whitespaces.contains($0)
                        }) {
                // Round147：BOM／NBSP 喺引號欄之前（Excel
                // BOM＋引號 header）以前令 atFieldStart 跌
                // false，引號變普通文字，header 認唔到。
                // Round231：其他 unicode 空白（em space
                // U+2003／全形空格 U+3000，PDF／試算表
                // 轉手）同理，以前淨認 space／tab／NBSP，
                // 引號欄俾當普通文字、欄內逗號照切壞行
                // （web parseCSV 用 \s 一早認晒）。
                atFieldStart = false
            }
            current.append(char)
            index = text.index(after: index)
        }
        if inQuotes {
            return text.components(separatedBy: .newlines)
        }
        records.append(current)
        return records
    }

    /// CSV 一行解析：引號內逗號唔切、"" 轉義、BOM 喺 parse() 已剝。
    /// Round7：同 splitCSVRecords 一樣，引號淨係欄首先特殊，
    /// 欄中吋號／引文照字面保留，之後嘅逗號照切。
    /// Overnight round18：引號入面嘅首尾空白係內容，唔 trim
    /// （以前逐欄 trim，匯出特登加引號保住嘅「 惠康 」再匯入
    /// 靜靜雞冇咗空白）；引號外嘅空白先係格式空白，照剔。
    static func splitCSVLine(
        _ line: String, delimiter: Character = ","
    ) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var atFieldStart = true
        var fieldWasQuoted = false
        var afterClosingQuote = false
        var pendingSpaces = ""
        func finishField() -> String {
            fieldWasQuoted
                ? current
                : current.trimmingCharacters(in: .whitespaces)
        }
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if character == "\"" {
                let next = line.index(after: index)
                if inQuotes && next < line.endIndex && line[next] == "\"" {
                    current.append("\"")
                    index = line.index(after: next)
                    continue
                }
                if inQuotes {
                    inQuotes = false
                    afterClosingQuote = true
                    index = next
                    continue
                }
                if atFieldStart {
                    // 開引號前嘅空白係格式空白，唔入內容。
                    current = ""
                    inQuotes = true
                    fieldWasQuoted = true
                    atFieldStart = false
                    index = next
                    continue
                }
                current.append(character)
                index = next
                continue
            }
            if character == delimiter && !inQuotes {
                fields.append(finishField())
                current = ""
                atFieldStart = true
                fieldWasQuoted = false
                afterClosingQuote = false
                pendingSpaces = ""
                index = line.index(after: index)
                continue
            }
            if afterClosingQuote
                && character.unicodeScalars.allSatisfy({
                    CharacterSet.whitespaces.contains($0)
                }) {
                // Round231：閉引號後 unicode 空白同
                // space／tab 一把尺（見 splitCSVRecords）。
                // 閉引號後空白：欄尾就係格式空白（丟棄），
                // 之後仲有文字就係內容一部分（"abc" def）。
                pendingSpaces.append(character)
                index = line.index(after: index)
                continue
            }
            if character != "\u{FEFF}"
                && !character.unicodeScalars.allSatisfy({
                    CharacterSet.whitespaces.contains($0)
                }) {
                // Round147：BOM／NBSP 唔好食走欄首引號身份
                // （同 splitCSVRecords 一把尺）。
                // Round231：unicode 空白同理。
                atFieldStart = false
                if afterClosingQuote {
                    current += pendingSpaces
                    pendingSpaces = ""
                    afterClosingQuote = false
                }
            }
            current.append(character)
            index = line.index(after: index)
        }
        fields.append(finishField())
        return fields
    }
}

// MARK: - 匯入預覽畫面

struct ChingCSVImportPreviewView: View {
    var preview: ChingCSVPreview
    var onConfirm: ([String: ChingCSVImporter.CategoryChoice]) -> Void
    var onCancel: () -> Void

    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var choices: [String: ChingCSVImporter.CategoryChoice] = [:]

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var existingCategoryNames: [String] {
        ExpenseCategory.allCases.map { $0.rawValue }
            + FeatureStore.customCategories.map { $0.name }
    }

    private var summaryText: String {
        var text = t("共 ", "Total ") + String(preview.freshRows.count)
        text += t(" 筆新交易（支出 ", " new transactions (expense ") + String(preview.expenseCount)
        text += t("、收入 ", ", income ") + String(preview.incomeCount)
        text += t("、轉賬 ", ", transfer ") + String(preview.transferCount) + t("）", ")")
        return text
    }

    @ViewBuilder
    private var summarySection: some View {
        Section(t("預覽", "Preview")) {
            Text(summaryText)
            if preview.duplicateCount > 0 {
                Text(t("重複 ", "Duplicates skipped: ") + String(preview.duplicateCount) + t(" 筆會跳過", ""))
                    .foregroundStyle(Theme.secondaryText)
            }
            if preview.skippedCount > 0 {
                Text(t("認唔到 ", "Unrecognised rows skipped: ") + String(preview.skippedCount) + t(" 行會略過（日期／金額格式唔啱）", " (bad date / amount format)"))
                    .foregroundStyle(Theme.secondaryText)
            }
            if let from = preview.fromDate, let to = preview.toDate {
                Text(t("日期：", "Dates: ") + Self.dateText(from) + " → " + Self.dateText(to))
            }
            Text(t("戶口：", "Accounts: ") + preview.accounts.joined(separator: "、"))
            if !preview.newAccounts.isEmpty {
                Text(t("會新增戶口：", "New accounts: ") + preview.newAccounts.joined(separator: "、"))
                    .foregroundStyle(Theme.secondaryText)
            }
            Text(t("飲食會自動對應去餐飲。", "飲食 auto-maps to 餐飲."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .listRowBackground(Theme.card)
    }

    @ViewBuilder
    private var unmatchedSection: some View {
        if !preview.unmatchedCategories.isEmpty {
            Section(t("呢啲分類 Meowneys 冇，點處理？", "These categories don't exist in Meowneys — what to do?")) {
                ForEach(preview.unmatchedCategories, id: \.name) { item in
                    categoryChoiceRow(item)
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    @ViewBuilder
    private func categoryChoiceRow(_ item: (name: String, count: Int)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name + t("（", " (") + String(item.count) + t(" 筆）", " transactions)"))
                .font(.headline)
            Picker(t("處理方式", "Action"), selection: choiceBinding(for: item.name)) {
                Text(t("加做新分類", "Add as new category")).tag("new")
                Text(t("對應去現有分類", "Map to existing category")).tag("map")
            }
            .pickerStyle(.segmented)
            if case .mapTo = choices[item.name] {
                Picker(t("對應去", "Map to"), selection: mapTargetBinding(for: item.name)) {
                    ForEach(existingCategoryNames, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var actionSection: some View {
        Section {
            Button(t("確認匯入", "Confirm import")) {
                onConfirm(choices)
            }
            .fontWeight(.semibold)
            .disabled(preview.freshRows.isEmpty)
            Button(t("取消", "Cancel"), role: .cancel) {
                onCancel()
            }
        }
        .listRowBackground(Theme.card)
    }

    var body: some View {
        NavigationStack {
            List {
                summarySection
                unmatchedSection
                actionSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(t("匯入預覽", "Import preview"))
            .navigationBarTitleDisplayMode(.inline)
            // v4.1.127：凍結頂欄確認／取消——未對應分類多嗰陣唔使
            // 碌到列表最底先確認到；底部 actionSection 保留。
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onConfirm(choices)
                    } label: {
                        Text(t("確認匯入", "Confirm import")).font(.headline)
                    }
                    .disabled(preview.freshRows.isEmpty)
                }
            }
            .onAppear {
                for item in preview.unmatchedCategories where choices[item.name] == nil {
                    let suggested = ChingCSVImporter.suggestedMap[item.name] ?? "購物"
                    choices[item.name] = .mapTo(suggested)
                }
            }
        }
        .keyboardDismissable()
    }

    private func choiceBinding(for name: String) -> Binding<String> {
        Binding(
            get: {
                if case .addNew = choices[name] { return "new" }
                return "map"
            },
            set: { value in
                if value == "new" {
                    choices[name] = .addNew
                } else {
                    let suggested = ChingCSVImporter.suggestedMap[name] ?? "購物"
                    choices[name] = .mapTo(suggested)
                }
            }
        )
    }

    private func mapTargetBinding(for name: String) -> Binding<String> {
        Binding(
            get: {
                if case .mapTo(let target) = choices[name] { return target }
                return ChingCSVImporter.suggestedMap[name] ?? "購物"
            },
            set: { value in
                choices[name] = .mapTo(value)
            }
        )
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
