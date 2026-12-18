import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Continuous round 8：收據 OCR／見圖／語音入帳純邏輯
//
// 以前 OCR 金額／幣別／日期／轉賬偵測同語音商戶名都係 View 入面嘅
// private func，冇測試覆蓋，邊界情況逐個中招：
// (1) 點式日期「2026.12.13」俾金額 regex 拎做 $2026.12；
// (2) 「$59.5」一位小數讀做 $59；全形數字「＄１２３．４５」完全唔認；
// (3) 退款收據「-59.00」當正數支出；
// (4) 幣別用子字串對：「EUROPEAN BAKERY」中 EUR；
// (5) 日期拎第一個（到期日／有效期都照拎）、未來年份照入、
//     「03:30 PM」讀做凌晨 3:30、營業時間當交易時間；
// (6) 轉賬收款人「收款人：陳大文」拎下一行、「收款人 / 賬戶 LIAN」
//     商戶名連「賬戶」一齊入；
// (7) 商戶名盲拎第一行（地址／電話／「收據」都照入）；
// (8) 語音英文金額（sixty dollars）解唔到、商戶名剩「lunch dollars」、
//     出糧／退款語音一律當支出。
// 呢度抽做純函數俾 CaptureViews／ImageCaptureViews 用，逐項有回歸測試。

enum ReceiptOCRTextParser {

    struct Amount: Equatable {
        /// 正規化後嘅金額 token（半形、逗號千分位、小數點），
        /// 直接餵 SplitCalculator.parseAmountMinor。
        var token: String
        /// 負數／括號負數／退款標籤：係退款，唔係支出。
        var isRefund: Bool
    }

    /// 全形數字／標點轉半形，OCR 喺中文收據好常見
    /// （「＄１２３．４５」「總計：１００」）。
    static func normalizingFullWidth(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if (0xFF01...0xFF5E).contains(scalar.value),
               let converted = UnicodeScalar(scalar.value - 0xFEE0) {
                result.unicodeScalars.append(converted)
            } else if scalar.value == 0x3000 {
                result.append(" ")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    // MARK: 轉賬偵測

    /// 見到轉賬關鍵字判轉賬；收款人／Payee 後面嗰個名做對方名。
    /// 支援「收款人：陳大文」「收款人 / 賬戶 LIAN J」「Payee: John Chan」
    /// 同收款人獨佔一行、名喺下一行。
    static func detectTransfer(from text: String) -> (isTransfer: Bool, counterparty: String?) {
        let normalized = normalizingFullWidth(text)
        let lower = normalized.lowercased()
        let zhKeywords = ["轉賬", "轉帳", "转账", "即時轉賬", "轉數快", "收款人", "付款人"]
        let enKeywords = ["fund transfer", "payee", "payer", "fps transfer"]
        guard zhKeywords.contains(where: { normalized.contains($0) })
                || enKeywords.contains(where: { lower.contains($0) }) else {
            return (false, nil)
        }
        let lines = normalized.components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            let lineLower = line.lowercased()
            let marker: String?
            if line.contains("收款人") {
                marker = "收款人"
            } else if lineLower.contains("payee") {
                marker = "payee"
            } else {
                marker = nil
            }
            guard let marker = marker else { continue }
            guard let markerRange = line.range(
                of: marker, options: marker == "payee" ? .caseInsensitive : [])
            else { continue }
            let after = String(line[markerRange.upperBound...])
            if let name = cleanedCounterparty(after) {
                return (true, name)
            }
            if index + 1 < lines.count,
               let name = cleanedCounterparty(lines[index + 1], isNextLine: true) {
                return (true, name)
            }
            return (true, nil)
        }
        return (true, nil)
    }

    /// 清走分隔符同「賬戶／帳戶／戶口／account」呢啲標籤字，
    /// 剩低有字母先算名；尾隨長串戶口號碼斬走。
    private static func cleanedCounterparty(_ raw: String, isNextLine: Bool = false) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 冒號／斜線分隔：「：陳大文」「/ 賬戶 LIAN」。
        while let first = text.first, ":：/／-—·・ ".contains(first) {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        let labelWords = ["賬戶", "帳戶", "账户", "戶口", "戶名", "名稱", "name", "account", "a/c"]
        var stripped = true
        while stripped {
            stripped = false
            for word in labelWords {
                let hasPrefix = text.lowercased().hasPrefix(word)
                // 英文標籤要有詞界，唔好將「Namely」斬做「ly」。
                let boundaryOK: Bool
                if word.allSatisfy({ $0.isASCII }), text.count > word.count {
                    let next = text[text.index(text.startIndex, offsetBy: word.count)]
                    boundaryOK = !next.isLetter
                } else {
                    boundaryOK = true
                }
                if hasPrefix && boundaryOK {
                    text = String(text.dropFirst(word.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " :：/／-—·・"))
                    stripped = true
                }
            }
        }
        // 下一行如果係另一個標籤行（金額／日期／付款人…）唔係名。
        if isNextLine {
            let labelStarts = ["付款人", "轉賬", "轉帳", "金額", "日期", "時間", "參考", "編號",
                               "payer", "amount", "date", "reference"]
            let lower = text.lowercased()
            if labelStarts.contains(where: { text.hasPrefix($0) || lower.hasPrefix($0) }) {
                return nil
            }
        }
        // 尾隨 6 位以上數字串係戶口號碼，唔係名一部分。
        if let regex = try? NSRegularExpression(pattern: "\\s*[0-9][0-9 -]{5,}$") {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty, text.contains(where: { $0.isLetter }) else { return nil }
        return String(text.prefix(60))
    }

    // MARK: 商戶名候選

    /// 喺 OCR 行入面揀最似商戶名嗰行：跳過地址／電話／網址／日期／
    /// 金額標籤／「收據」「歡迎光臨」呢啲罐頭行，唔再盲拎第一行。
    static func merchantCandidate(lines: [String]) -> String? {
        let skipContains = ["地址", "電話", "熱線", "hotline",
                            "www.", "http", ".com", ".hk", "收據編號", "發票",
                            "歡迎", "謝謝", "多謝", "thank", "welcome",
                            "總計", "合計", "合共", "小計", "應付", "金額", "找續",
                            // Overnight round82 fuzz4：單據種類／副本行
                            // 以前當商戶名（TAX INVOICE／CUSTOMER COPY
                            // 排第一行嗰陣成筆商戶名錯）。
                            "tax invoice", "official receipt",
                            "sales receipt", "customer copy",
                            "merchant copy", "duplicate copy",
                            "顧客副本", "客戶副本", "商戶副本",
                            "收據副本", "副本", "重印",
                            // Overnight round94 fuzz5：單號／收銀／
                            // 枱號行以前當商戶名（排第一行嗰陣
                            // 成筆商戶名變「INVOICE NO: 678」）。
                            "收銀員", "枱號", "桌號", "單號",
                            "訂單編號", "receipt no", "invoice no",
                            "order no", "order #"]
        // Overnight round63：英文標籤字唔可以用裸子字串——
        // 「HOTEL ABC／STELLA BAKERY」含 tel、「TOTAL FITNESS」
        // 含 total，以前成行俾跳過，商戶名跌落下一行地址／罐頭。
        // 呢啲字要成個詞出現、而且行入面有數字／冒號（標籤行
        // 特徵）先跳過；冇數字嘅品牌名照收。
        let skipLabelWords = ["address", "tel", "total", "subtotal",
                              "amount due", "change",
                              // Overnight round94 fuzz5：標籤行
                              // （TABLE 12／CASHIER: AMY／BRANCH:
                              // CENTRAL）要有數字／冒號先跳過，
                              // 冇數字嘅品牌名照收。
                              "receipt", "invoice", "order", "table",
                              "cashier", "branch"]
        let skipExact: Set<String> = ["收據", "receipt", "invoice", "單據", "付款收據"]
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.count >= 2 else { continue }
            // Round133：分店／收銀／店舖編號行排第一以前當
            // 商戶名（「分店：銅鑼灣」成筆商戶名錯）。只擋
            // 行首標籤，品牌名夾住分店（「百佳（銅鑼灣
            // 分店）」）照收。
            if ["分店", "收銀", "收银", "店舖編號", "店铺编号",
                "分店編號", "分店编号"].contains(where: {
                    line.hasPrefix($0)
                }) { continue }
            let lower = line.lowercased()
            if skipExact.contains(lower) { continue }
            if skipContains.contains(where: { lower.contains($0) }) { continue }
            let hasDigitOrColon = line.contains(where: { $0.isNumber })
                || line.contains(":") || line.contains("：")
            if hasDigitOrColon, skipLabelWords.contains(where: { word in
                lower.range(of: "\\b" + word + "\\b",
                            options: .regularExpression) != nil
            }) { continue }
            // 純數字／標點／日期時間行唔係商戶。
            guard line.contains(where: { $0.isLetter }) else { continue }
            let digitCount = line.filter { $0.isNumber }.count
            let letterCount = line.filter { $0.isLetter }.count
            // 「7-ELEVEN」數字比例高但字母夠多，係品牌唔係編號行。
            if digitCount > 0, letterCount < 4,
               Double(digitCount) / Double(line.count) > 0.5 { continue }
            if extractDate(from: line) != nil, line.count <= 20 { continue }
            return String(line.prefix(60))
        }
        return nil
    }

    // MARK: 金額抽取

    // 標籤分三級：總額級（總計／實付／TOTAL DUE）行先，
    // 應付／TOTAL 次之，普通「金額」最後。以前一律揀最大，
    // 小計 100、折扣後總計 90 會入 100。
    private static let tier1Labels = ["轉賬金額", "轉帳金額", "转账金额", "交易金額",
                                      "總計", "总计", "合計", "合共", "應付總額", "应付总额",
                                      "實際應付", "实际应付", "實付", "实付", "付款總額", "退款金額", "退款總額",
                                      // Round133：退貨金額以前只中
                                      // tier3「金額」兼唔判退款。
                                      "退貨金額", "退货金额", "退貨總額",
                                      "grand total", "total due", "amount due", "balance due",
                                      "total amount", "refund amount", "refund total"]
    private static let tier2Labels = ["應付", "应付", "總額", "总额", "總數", "总数", "total"]
    private static let tier3Labels = ["金額", "金额", "amount", "付款", "payment"]
    private static let ignoreLineKeywords = ["參考編號", "編號", "賬戶", "帳戶", "账户",
                                             "轉賬編號", "電話", "卡號", "熱線", "reference",
                                             "account no", "card no", "tel"]
    // Round133：單價／數量／原價行以前後備掃描照揀最大，
    // 冇總額標籤嗰陣原價（折扣前）／單價當成筆消費。
    private static let fallbackIgnoreKeywords = ["小計", "小计", "稅項", "稅", "服務費", "折扣",
                                                 "單價", "单价", "數量", "数量", "原價", "原价",
                                                 "unit price", "original price",
                                                 "找續", "優惠", "積分", "實收", "收款", "餘額",
                                                 "subtotal", "tax", "vat", "service charge",
                                                 "discount", "change", "points", "balance",
                                                 "cash tendered", "qty", "quantity"]

    /// Overnight round52：退款行判斷要排除「non-refundable／
    /// no refund／不可退款」——以前總計行夾住呢啲字眼（酒店按金
    /// 收據好常見）成筆俾判做退款收入，方向反轉。
    private static func isRefundLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        let negated = ["non-refundable", "nonrefundable", "non refundable",
                       "no refund", "no-refund", "no refunds",
                       "not refundable", "refunds not accepted",
                       "refund not accepted", "not eligible for refund",
                       "refund unavailable", "refund policy",
                       "不可退款", "唔可以退款", "不設退款", "恕不退款",
                       "不接受退款", "退款不適用", "退款政策", "無退款",
                       "沒有退款", "冇退款",
                       // Round133：不可退貨同不可退款一樣唔係退款。
                       "不可退貨", "不可退货", "不設退貨", "不设退货",
                       "恕不退貨", "不接受退貨"]
        if negated.contains(where: { lower.contains($0) }) {
            // 同一行真係有退款金額標籤先算退款（「退款金額」唔會
            // 同不可退款同時出現喺總額行；出現就以金額標籤為準）。
            return lower.contains("退款金額") || lower.contains("退款總額")
                || lower.contains("refund amount") || lower.contains("refund total")
        }
        // Round133：退貨收據（「退貨金額 80」）以前當支出，
        // 方向反轉；退貨同退款一樣係錢返嚟。
        return line.contains("退款") || line.contains("退貨")
            || line.contains("退货") || lower.contains("refund")
    }

    static func extractAmount(from text: String, currencyCode: String = "HKD") -> Amount? {
        let normalized = normalizingFullWidth(text)
        let lines = normalized.components(separatedBy: .newlines)
        for labels in [tier1Labels, tier2Labels, tier3Labels] {
            var lastFound: Amount? = nil
            for line in lines {
                let lower = line.lowercased()
                if ignoreLineKeywords.contains(where: { lower.contains($0) }) { continue }
                // Overnight round63：「TOTAL SAVINGS／TOTAL TAX／
                // TOTAL DISCOUNT／總折扣」唔係應付總額——以前排喺
                // 真 TOTAL 後面嗰陣 lastFound 俾佢覆寫，入咗節省／
                // 稅額做成筆消費。
                let nonTotalPhrases = ["total savings", "total saving",
                                       "total discount", "total tax",
                                       "total points", "total items",
                                       "total qty", "total quantity",
                                       "total weight", "總節省", "總折扣",
                                       "總稅", "總積分", "總件數",
                                       // Overnight round82 fuzz4：
                                       // 收款／找續總額排喺真 TOTAL
                                       // 後面以前覆寫總額（俾咗幾多
                                       // 當消費幾多）。
                                       "total received", "total tendered",
                                       "total change", "total cash",
                                       "amount received",
                                       "amount tendered", "總收款",
                                       "收款總額", "總找續", "找續總額",
                                       // Overnight round103：付款
                                       // 方式行（PAYMENT METHOD:
                                       // VISA 1234／付款方式：信用
                                       // 卡 1234）以前俾 tier3
                                       // payment／付款食中，卡尾號
                                       // 當金額覆寫真總額。
                                       "payment method", "payment type",
                                       "paid by", "付款方式",
                                       "支付方式", "付款方法"]
                if nonTotalPhrases.contains(where: { lower.contains($0) }) {
                    continue
                }
                // 小計行唔好俾 tier2「total」食中（SUBTOTAL）。
                let isSubtotalLine = lower.contains("小計") || lower.contains("小计")
                    || lower.contains("subtotal")
                for label in labels {
                    let isEnglish = label.allSatisfy { $0.isASCII }
                    let searchText = isEnglish ? lower : line
                    guard let labelRange = searchText.range(of: label) else { continue }
                    if isSubtotalLine, label == "total" { continue }
                    if isEnglish {
                        // Overnight round103：英文標籤要成個詞
                        // （「TOTALLY BAKERY 500」入面嘅 total
                        // 以前當總額標籤，500 覆寫真金額）；而且
                        // 標籤後面要即刻係金額／貨幣／限定詞
                        // （「TOTAL FITNESS MEMBERSHIP 500」
                        // 係商戶名唔係總額行）。限定詞同貨幣
                        // 代碼照放行（TOTAL PRICE／AMOUNT
                        // PAID／TOTAL HKD 80）。
                        let beforeOK = labelRange.lowerBound == lower.startIndex
                            || !lower[lower.index(before: labelRange.lowerBound)].isLetter
                        let afterOK = labelRange.upperBound == lower.endIndex
                            || !lower[labelRange.upperBound].isLetter
                        guard beforeOK, afterOK else { continue }
                        let rest = lower[labelRange.upperBound...]
                            .trimmingCharacters(
                                in: CharacterSet(charactersIn: " :：-"))
                        if let first = rest.first, first.isLetter {
                            let word = String(rest.prefix(
                                while: { $0.isLetter }))
                            let qualifiers: Set<String> = [
                                "due", "amount", "price", "cost",
                                "payable", "paid", "received",
                                "charge", "charges", "owing",
                                "hkd", "usd", "cny", "jpy", "krw",
                                "thb", "eur", "gbp", "twd", "sgd",
                                "aud", "cad", "mop", "nzd", "chf",
                                "myr", "php", "idr", "vnd", "inr",
                                "aed", "rmb", "hk", "us", "nt"]
                            guard qualifiers.contains(word) else {
                                continue
                            }
                        }
                    }
                    var afterLabel = String(line[labelRange.upperBound...])
                    // 「總計 100 找續 20」：找續／實收之後唔係總額。
                    // Overnight round103：「TOTAL 80.00 POINTS
                    // EARNED 500／總計 80.00 積分 500」積分數
                    // 以前俾 amountNumber 揀最大當總額。
                    for cut in ["找續", "實收", "收款", "積分",
                                "change", "cash", "points"] {
                        if let cutRange = afterLabel.lowercased().range(of: cut) {
                            afterLabel = String(afterLabel[..<cutRange.lowerBound])
                        }
                    }
                    // Overnight round82 fuzz4：標籤行本身就係
                    // 金額證據——「TOTAL 80／總計 80」冇貨幣符號
                    // 冇小數以前成筆抽唔到金額。標籤行容許純整數
                    // （件數跟尾喺 amountNumber 擋），後備全篇掃描
                    // 照舊要貨幣標記，唔好拎地址門牌號碼當金額。
                    if let found = amountNumber(in: afterLabel,
                                                allowPlainInteger: true,
                                                currencyCode: currencyCode) {
                        var amount = found
                        if isRefundLine(line) {
                            amount.isRefund = true
                        }
                        lastFound = amount
                    }
                }
            }
            if let lastFound = lastFound { return lastFound }
        }
        // v4.1.202 百佳小計-only 收據：冇總計標籤嗰陣小計係總額，
        // 唔好跌去禮券／付款腿面額。
        for line in lines {
            let lower = line.lowercased()
            guard lower.contains("小計") || lower.contains("小计") || lower.contains("subtotal") else { continue }
            if lower.contains("禮券") || lower.contains("現金券") || lower.contains("voucher") { continue }
            if let found = amountNumber(in: line, allowPlainInteger: true, currencyCode: currencyCode) {
                return found
            }
        }
        // 後備：全篇似金額格式嘅數字揀最大，忽略小計／稅／折扣等行。
        var largest: Amount? = nil
        var largestValue = 0.0
        for line in lines {
            let lower = line.lowercased()
            if ignoreLineKeywords.contains(where: { lower.contains($0) }) { continue }
            if fallbackIgnoreKeywords.contains(where: { lower.contains($0) }) { continue }
            if let found = amountNumber(in: line,
                                        allowPlainInteger: lineHasCurrencyMarker(line),
                                        currencyCode: currencyCode),
               let value = amountValue(found.token), value > largestValue {
                largestValue = value
                var amount = found
                if isRefundLine(line) {
                    amount.isRefund = true
                }
                largest = amount
            }
        }
        return largest
    }

    private static let currencyMarkers = ["HKD", "HK$", "$", "¥", "€", "£", "₩", "원", "฿",
                                          "₱", "₹", "₫",
                                          "KRW", "THB", "TWD", "NT$", "SGD", "S$", "AUD", "A$",
                                          "MOP", "台幣", "港幣", "美元", "日圓", "韓元", "泰銖",
                                          "人民幣", "歐元", "英鎊", "澳門幣", "元"]

    private static func lineHasCurrencyMarker(_ line: String) -> Bool {
        currencyMarkers.contains(where: { line.contains($0) })
    }

    /// 搵似金額嘅數字。守衛：
    /// - 日期／時間碎片（2026.12.13、12:30、2026/12/11）唔當金額，
    ///   小數 token 都要守（以前淨係守純整數，點式日期中招）；
    /// - 百分比（10.00%）唔當金額；
    /// - 長串純數字（參考編號）唔當金額；
    /// - 一位小數（59.5）係金額，唔好截做 59；
    /// - EUR 歐洲格式 1.234,56／12,34 轉返小數點寫法；
    /// - 金額上限同 Gemini 路徑一致（minor ≤ 一萬億）。
    private static func amountNumber(
        in text: String,
        allowPlainInteger: Bool,
        currencyCode: String
    ) -> Amount? {
        // Overnight round52：三位小數貨幣（KWD／BHD／OMR）收據
        // 金額「12.345」以前 pattern 只食兩位小數、尾數守衛又拒絕，
        // 成筆抽唔到金額；小數位數跟 CurrencyMinorUnits。
        let fractionDigits = CurrencyMinorUnits.exponent(for: currencyCode)
        let fractionPattern = fractionDigits == 3 ? "[0-9]{1,3}" : "[0-9]{1,2}"
        // Overnight round63：空格／撇號千分位（歐洲／瑞士收據
        // 「1 234.50」「1'234.50」）以前只食尾段 234.50；
        // lookbehind 擋住由長數字串中間切入（「2026 123」唔好
        // 切做 026 123）。
        // Overnight round94 fuzz5：省略整數位嘅小數
        // （「TOTAL .50／$.50」）以前 pattern 要整數位先
        // 食，成筆抽唔到金額；補返 leading-dot 寫法。
        var pattern = "(?<![0-9.,])[0-9]{1,3}(?:[ '\u{2019}][0-9]{3})+(?:\\."
            + fractionPattern + ")?"
            + "|(?<![0-9.,])[0-9]{1,3}(?:,[0-9]{3})+(?:\\." + fractionPattern
            + ")?|(?<![0-9.,])[0-9]+\\." + fractionPattern
            + "|(?<![0-9.,])\\." + fractionPattern
        if currencyCode.uppercased() == "EUR" {
            pattern = "(?<![0-9.,])[0-9]{1,3}(?:[ '\u{2019}][0-9]{3})+(?:[.,][0-9]{1,2})?|(?<![0-9.,])[0-9]{1,3}(?:\\.[0-9]{3})+,[0-9]{1,2}(?![0-9])|(?<![0-9.,])[0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{1,2})?|(?<![0-9.,])[0-9]+,[0-9]{1,2}(?![0-9])|(?<![0-9.,])[0-9]+\\.[0-9]{1,2}|(?<![0-9.,])\\.[0-9]{1,2}"
        }
        if allowPlainInteger {
            pattern += "|(?<![0-9.,])[0-9]+"
        }
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var best: Amount? = nil
        var bestValue = 0.0
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            var token = String(text[matchRange])
            // 空格／撇號千分位剝走分隔符先計值同回傳 token。
            token = token.replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: "\u{2019}", with: "")
            // EUR 逗號小數：1.234,56 → 1234.56；12,34 → 12.34。
            if currencyCode.uppercased() == "EUR", token.contains(","),
               !token.contains(".") || token.range(of: ",")!.lowerBound > token.range(of: ".")!.lowerBound {
                if token.contains(".") {
                    token = token.replacingOccurrences(of: ".", with: "")
                }
                token = token.replacingOccurrences(of: ",", with: ".")
            }
            let isPlainInteger = !token.contains(",") && !token.contains(".")
            if isPlainInteger, token.count > 7 { continue }
            // Overnight round82 fuzz4：純整數跟件數單位
            // （「總數 3件／TOTAL 3 items」）係數量唔係金額，
            // 標籤行容許純整數之後唔好入錯做 $3。
            // Overnight round94 fuzz5：人數／時間／重量單位
            // （「總計 3人／TOTAL 2 hrs／TOTAL 80 kg」）以前
            // 照入做金額；小數跟單位（2.5 kg）一樣唔係金額。
            // 英文單位要成個詞，唔好誤傷「80 lunch」。
            do {
                let tail = text[matchRange.upperBound...]
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
                let chineseUnits = ["件", "項", "個", "人", "位", "張",
                                    "盒", "包", "瓶", "罐", "杯", "份",
                                    "套", "雙", "對", "隻", "條", "本",
                                    "名", "小時", "分鐘", "公斤", "公升"]
                let englishUnits = ["items", "item", "qty", "points",
                                    "pcs", "pax", "guests", "guest",
                                    "people", "persons", "person",
                                    "hrs", "hr", "hours", "hour",
                                    "mins", "min", "minutes", "minute",
                                    "kg", "g", "ml", "l", "litres",
                                    "liters", "litre", "liter"]
                // 「80人仔」係港幣俗稱，唔係 80 個人。
                if !tail.hasPrefix("人仔"),
                   chineseUnits.contains(where: { tail.hasPrefix($0) })
                    || englishUnits.contains(where: { unit in
                        tail == unit || tail.hasPrefix(unit + " ")
                            || tail.hasPrefix(unit + ",")
                            || tail.hasPrefix(unit + ")")
                    }) {
                    continue
                }
            }
            if isDateOrTimeFragment(around: matchRange, in: text) { continue }
            // 百分比唔係金額（「10.00 %」空格版以前漏咗，當金額入帳）。
            var percentIndex = matchRange.upperBound
            while percentIndex < text.endIndex, text[percentIndex] == " " {
                percentIndex = text.index(after: percentIndex)
            }
            if percentIndex < text.endIndex, text[percentIndex] == "%" {
                continue
            }
            guard let value = amountValue(token), value > 0 else { continue }
            // Overnight round2：倍數跟 CurrencyMinorUnits
            // （VND／IDR ×1、KWD／BHD／OMR ×1000），上限判斷
            // 先同入帳 minor 一致。
            let minorApprox = value
                * CurrencyMinorUnits.divisor(for: currencyCode)
            guard minorApprox <= 1_000_000_000_000 else { continue }
            if value > bestValue {
                bestValue = value
                best = Amount(token: token,
                              isRefund: isNegativeToken(around: matchRange, in: text))
            }
        }
        return best
    }

    /// token 前面（跳過空格同貨幣符號）係「-／−／(」或者後面係「)」，
    /// 係會計負數（退款），唔好當正數支出。
    private static func isNegativeToken(around range: Range<String.Index>, in text: String) -> Bool {
        var index = range.lowerBound
        while index > text.startIndex {
            let before = text[text.index(before: index)]
            if before == " " || before == "$" || before == "¥" || before == "€"
                || before == "£" || before == "₩" || before == "฿" {
                index = text.index(before: index)
                continue
            }
            if before == "-" || before == "−" || before == "(" { return true }
            break
        }
        if range.upperBound < text.endIndex, text[range.upperBound] == ")" {
            return true
        }
        // Overnight round94 fuzz5：會計尾隨負號
        // （「TOTAL 80.00-」）以前當正數支出，方向反轉；
        // Gemini 路徑 round82 已認，OCR 漏咗。負號後面
        // 黐住數字係範圍（80-90）唔算。
        if range.upperBound < text.endIndex,
           text[range.upperBound] == "-"
            || text[range.upperBound] == "−" {
            let afterDash = text.index(after: range.upperBound)
            if afterDash >= text.endIndex
                || !text[afterDash].isNumber {
                return true
            }
        }
        return false
    }

    private static func isDateOrTimeFragment(around range: Range<String.Index>, in text: String) -> Bool {
        if range.lowerBound > text.startIndex {
            let before = text[text.index(before: range.lowerBound)]
            if before == "/" || before == "-" || before == ":" || before == "月"
                || before == "." || before.isNumber {
                // 「-59.00」嘅負號唔係日期分隔：負號前面係空格／行首／貨幣符號
                // 先算負數；「2026-12」嘅連字號前面係數字，先係日期。
                if before == "-" {
                    let dashIndex = text.index(before: range.lowerBound)
                    if dashIndex == text.startIndex { return false }
                    let beforeDash = text[text.index(before: dashIndex)]
                    return beforeDash.isNumber
                }
                return true
            }
        }
        if range.upperBound < text.endIndex {
            let after = text[range.upperBound]
            if after == "/" || after == ":" || after == "年" || after == "月" || after == "日" {
                return true
            }
            if after == "-" {
                let afterDash = text.index(after: range.upperBound)
                if afterDash < text.endIndex, text[afterDash].isNumber { return true }
            }
            if after == "." {
                // 「2026.12.13」小數 token 後面仲有「.13」係日期；
                // 「$50.」句號後面冇數字唔算。
                let afterDot = text.index(after: range.upperBound)
                if afterDot < text.endIndex, text[afterDot].isNumber { return true }
            }
            if after.isNumber { return true }
        }
        return false
    }

    private static func amountValue(_ token: String) -> Double? {
        Double(token.replacingOccurrences(of: ",", with: ""))
    }

    // MARK: 幣別偵測

    /// ISO 代碼用成個 token 對（唔用子字串：「EUROPE」唔係 EUR、
    /// 「AUDI」唔係 AUD）；符號／中文名行先，NT$／S$／A$ 唔好俾
    /// 通用「$」搶走。認唔出預設 HKD（香港情境）。
    static func detectCurrency(from text: String) -> String {
        let normalized = normalizingFullWidth(text)
        let upper = normalized.uppercased()
        // Overnight round82 fuzz4：英文幣名全寫（US DOLLARS）
        // 以前 token 對唔上跌 HKD，金額幣別成筆錯。
        if upper.contains("US DOLLAR") || upper.contains("U.S. DOLLAR") {
            return "USD"
        }
        if upper.contains("HONG KONG DOLLAR") { return "HKD" }
        if upper.contains("SINGAPORE DOLLAR") { return "SGD" }
        if upper.contains("AUSTRALIAN DOLLAR") { return "AUD" }
        if upper.contains("CANADIAN DOLLAR") { return "CAD" }
        if upper.contains("NEW ZEALAND DOLLAR") { return "NZD" }
        if upper.contains("TAIWAN DOLLAR") { return "TWD" }
        if upper.contains("NT$") || normalized.contains("新台幣") || normalized.contains("台幣")
            || normalized.contains("臺幣") { return "TWD" }
        if upper.contains("HK$") || normalized.contains("港幣") || normalized.contains("港元") {
            return "HKD"
        }
        if upper.contains("US$") || normalized.contains("美元") || normalized.contains("美金") {
            return "USD"
        }
        // Overnight round63：CA$ 含 A$、AU$／NZ$ 以前認唔到跌
        // HKD、CN¥ 俾 ¥ 搶做 JPY——長標記要行先過短標記。
        if upper.contains("CA$") || upper.contains("C$") { return "CAD" }
        if upper.contains("NZ$") { return "NZD" }
        if upper.contains("AU$") { return "AUD" }
        if upper.contains("CN¥") || upper.contains("CN￥") { return "CNY" }
        if upper.contains("JP¥") || upper.contains("JP￥") { return "JPY" }
        if upper.contains("S$") || normalized.contains("新加坡") || normalized.contains("坡幣") {
            return "SGD"
        }
        if normalized.contains("澳門") { return "MOP" }
        if upper.contains("A$") || normalized.contains("澳元") || normalized.contains("澳幣") {
            return "AUD"
        }
        if normalized.contains("人民幣") || normalized.contains("人仔") { return "CNY" }
        // Overnight round111 final fuzz：口語貨幣名（美紙／
        // 坡紙／港紙，AI 貨幣檢查 round107 一早認）同令吉／
        // 瑞士法郎／紐元／加幣以前收據認唔到，成筆跌 HKD
        // 入錯貨幣。
        if normalized.contains("美紙") { return "USD" }
        if normalized.contains("坡紙") { return "SGD" }
        if normalized.contains("港紙") { return "HKD" }
        if normalized.contains("令吉") { return "MYR" }
        if normalized.contains("瑞士法郎") { return "CHF" }
        if normalized.contains("紐元") || normalized.contains("紐幣") {
            return "NZD"
        }
        if normalized.contains("加幣") { return "CAD" }
        // Overnight round115 fuzz2：簡體幣名（港币／人民币／
        // 欧元／英镑／韩元／泰铢／台币／纽元／马币／澳门币）
        // 同加元／日幣／韓幣以前認唔到跌 HKD，簡體收據成筆
        // 入錯貨幣（編輯器／CSV 標記表一早有簡體，OCR 漏咗）。
        if normalized.contains("港币") { return "HKD" }
        if normalized.contains("人民币") { return "CNY" }
        if normalized.contains("欧元") { return "EUR" }
        if normalized.contains("英镑") { return "GBP" }
        if normalized.contains("韩元") || normalized.contains("韩币")
            || normalized.contains("韓幣") { return "KRW" }
        if normalized.contains("泰铢") { return "THB" }
        if normalized.contains("台币") { return "TWD" }
        if normalized.contains("纽元") || normalized.contains("纽币") {
            return "NZD"
        }
        if normalized.contains("马币") || normalized.contains("馬幣") {
            return "MYR"
        }
        if normalized.contains("澳门") { return "MOP" }
        if normalized.contains("加元") { return "CAD" }
        if normalized.contains("日币") || normalized.contains("日幣")
            || normalized.contains("日圆") { return "JPY" }
        if normalized.contains("日圓") || normalized.contains("日元") || normalized.contains("円") {
            return "JPY"
        }
        if normalized.contains("韓元") || normalized.contains("韓圜") || normalized.contains("₩")
            || normalized.contains("원") { return "KRW" }
        if normalized.contains("泰銖") || normalized.contains("泰幣") || normalized.contains("฿") {
            return "THB"
        }
        if normalized.contains("歐元") || normalized.contains("€") { return "EUR" }
        if normalized.contains("英鎊") || normalized.contains("£") { return "GBP" }
        // Overnight round82 fuzz4：披索／盧比／越南盾符號
        // 以前認唔到跌 HKD（Gemini 路徑一早認得，OCR 漏咗）。
        if normalized.contains("₱") || normalized.contains("披索") {
            return "PHP"
        }
        if normalized.contains("₹") || normalized.contains("盧比") {
            return "INR"
        }
        if normalized.contains("₫") || normalized.contains("越南盾") {
            return "VND"
        }
        // Round133：KWD／BHD／OMR 以前唔喺表（Gemini 路徑
        // 一早有），三位小數收據跌 HKD、金額 token 仲俾
        // 兩位小數 pattern 拒絕，成筆抽唔到。
        let known: Set<String> = ["HKD", "CNY", "JPY", "KRW", "THB", "USD", "EUR", "GBP",
                                  "TWD", "SGD", "AUD", "CAD", "MOP", "NZD", "CHF", "MYR",
                                  "PHP", "IDR", "VND", "INR", "AED", "KWD", "BHD", "OMR"]
        let tokens = upper.components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        for token in tokens {
            if token == "RMB" { return "CNY" }
            // Overnight round82 fuzz4：RM／Rp 別名同英文幣名
            // （EURO／YEN／WON）以前跌 HKD，同 Gemini 一致。
            if token == "RM" { return "MYR" }
            if token == "RP" { return "IDR" }
            if known.contains(token) { return token }
        }
        for (index, token) in tokens.enumerated() {
            switch token {
            case "EURO", "EUROS": return "EUR"
            case "YEN": return "JPY"
            case "WON":
                // Overnight round103：「YOU WON 500 POINTS」
                // 係中獎唔係韓圜，以前成筆跌 KRW；WON 前面
                // 係 YOU 就跳過呢個 token（TOTAL 50000
                // WON 照認）。
                if index > 0, tokens[index - 1] == "YOU" {
                    continue
                }
                return "KRW"
            case "BAHT": return "THB"
            case "POUND", "POUNDS":
                // Overnight round103：「2 POUNDS OF APPLES」
                // 係重量唔係英鎊，以前成筆跌 GBP；POUNDS
                // 後面跟 OF 就跳過（TOTAL 50 POUNDS 照認）。
                if index + 1 < tokens.count,
                   tokens[index + 1] == "OF" {
                    continue
                }
                return "GBP"
            case "YUAN": return "CNY"
            default: break
            }
        }
        if normalized.contains("¥") { return "JPY" }
        if normalized.contains("$") { return "HKD" }
        return "HKD"
    }

    // MARK: 日期抽取

    /// 搵交易日期：跳過到期／有效／還款／生日嗰啲日期，驗證真係存在
    /// （2 月 30 日拒絕），範圍 2000 年至未來 7 日（誤讀年份唔入帳）。
    /// 時間優先拎日期同一行嗰個；AM/PM／上午下午正確換算；
    /// 營業時間範圍（09:00-22:00）唔當交易時間。
    static func extractDate(from text: String, now: Date = Date()) -> Date? {
        let normalized = normalizingFullWidth(text)
        // Overnight round82 fuzz4：英文月名日期（15 Dec 2026／
        // Dec 15, 2026，香港收據好常見）同「15號」寫法以前
        // 抽唔到日期，草稿跌返今日入錯日。
        // Overnight round94 fuzz5：序數日（15th Dec 2026）、
        // 月名縮寫點（Dec. 15, 2026）、連字號分隔
        // （15-Dec-2026）同冇「日」尾（2026年12月15）
        // 以前抽唔到日期跌返今日。
        let pattern = #"(20[0-9]{2})[-/.]([0-9]{1,2})[-/.]([0-9]{1,2})|([0-9]{1,2})[-/]([0-9]{1,2})[-/](20[0-9]{2})|(20[0-9]{2})年([0-9]{1,2})月([0-9]{1,2})[日號]?|([0-9]{1,2})(?:st|nd|rd|th)?[ -](jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?[ ,-]+(20[0-9]{2})|(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.? ([0-9]{1,2})(?:st|nd|rd|th)?,? (20[0-9]{2})|(?<![0-9])(20[0-9]{2})([0-9]{2})([0-9]{2})(?![0-9])|(?<![0-9])([0-9]{2})([0-9]{2})(20[0-9]{2})(?![0-9])"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: .caseInsensitive) else { return nil }
        let nsText = normalized as NSString
        let skipKeywords = ["到期", "還款", "繳費限期", "付款限期", "有效", "生日", "出生",
                            // Overnight round115 fuzz2：「繳費期限／
                            // 最後付款日」同 expiration date 以前
                            // 唔喺表，限期日俾拎咗做交易日。
                            "期限", "最後付款",
                            "due", "expiry", "expire", "expiration",
                            "valid", "birth", "編號", "卡號", "電話",
                            "reference", "card no"]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        for match in regex.matches(in: normalized,
                                   range: NSRange(location: 0, length: nsText.length)) {
            let contextStart = max(0, match.range.location - 24)
            let rawContext = nsText.substring(
                with: NSRange(location: contextStart,
                              length: match.range.location - contextStart))
            let context = (rawContext.components(
                separatedBy: CharacterSet(charactersIn: "，。;；\n")).last ?? "").lowercased()
            if skipKeywords.contains(where: { context.contains($0) }) { continue }
            // Overnight round52：日期黐住其他數字（「12026-12-15」
            // 編號、「2026-12-155」）唔係日期；標籤喺日期後面
            // （「2026-12-15 到期」）一樣要跳過，唔好拎到期日
            // 當交易日。後面只睇同一行剩低嘅字。
            if match.range.location > 0 {
                let before = nsText.substring(
                    with: NSRange(location: match.range.location - 1, length: 1))
                if before.rangeOfCharacter(from: .decimalDigits) != nil { continue }
            }
            let afterStart = match.range.location + match.range.length
            if afterStart < nsText.length {
                let after = nsText.substring(
                    with: NSRange(location: afterStart, length: 1))
                if after.rangeOfCharacter(from: .decimalDigits) != nil { continue }
                let lineEnd = nsText.lineRange(for: match.range)
                let tailLength = min(lineEnd.location + lineEnd.length - afterStart, 16)
                if tailLength > 0 {
                    let tail = nsText.substring(
                        with: NSRange(location: afterStart, length: tailLength))
                        .lowercased()
                    if skipKeywords.contains(where: { tail.contains($0) }) { continue }
                }
            }
            func group(_ index: Int) -> Int? {
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return nil }
                return Int(nsText.substring(with: range))
            }
            func monthGroup(_ index: Int) -> Int? {
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return nil }
                let name = nsText.substring(with: range).lowercased()
                let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4,
                              "may": 5, "jun": 6, "jul": 7, "aug": 8,
                              "sep": 9, "oct": 10, "nov": 11, "dec": 12]
                return months[String(name.prefix(3))]
            }
            let year: Int?
            let month: Int?
            let day: Int?
            if let y = group(1) {
                year = y; month = group(2); day = group(3)
            } else if let y = group(6) {
                // Overnight round63：美式 MM/DD/YYYY（12/15/2026）
                // 第二段 >12 嗰陣唔可能係月，交換返日月；兩段都
                // <=12 照香港日／月慣例，唔亂估。
                if let first = group(4), let second = group(5),
                   second > 12, first <= 12 {
                    month = first; day = second
                } else {
                    day = group(4); month = group(5)
                }
                year = y
            } else if let y = group(7) {
                year = y; month = group(8); day = group(9)
            } else if let y = group(12) {
                year = y; month = monthGroup(11); day = group(10)
            } else if let y = group(15) {
                year = y; month = monthGroup(13); day = group(14)
            } else if let y = group(16) {
                // v4.1.202 牛奶公司系 YYYYMMDD 無分隔符
                year = y; month = group(17); day = group(18)
            } else {
                // v4.1.202 DDMMYYYY 無分隔符（01112025）
                day = group(19); month = group(20); year = group(21)
            }
            guard let year = year, let month = month, let day = day,
                  (1...12).contains(month), (1...31).contains(day) else { continue }
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            components.hour = 12
            guard let baseDate = calendar.date(from: components) else { continue }
            let roundtrip = calendar.dateComponents([.year, .month, .day], from: baseDate)
            guard roundtrip.year == year, roundtrip.month == month,
                  roundtrip.day == day else { continue }
            guard baseDate >= Date(timeIntervalSince1970: 946_684_800),
                  baseDate <= now.addingTimeInterval(7 * 86_400) else { continue }
            // 時間：同一行優先，冇先睇全篇（跳過營業時間範圍）。
            let lineRange = nsText.lineRange(for: match.range)
            let sameLine = nsText.substring(with: lineRange)
            if let time = extractTime(from: sameLine)
                ?? extractTime(from: normalized) {
                var dated = calendar.dateComponents([.year, .month, .day], from: baseDate)
                dated.hour = time.hour
                dated.minute = time.minute
                if let withTime = calendar.date(from: dated) {
                    return withTime
                }
            }
            // 冇時間：用正午，唔好用午夜令日期喺時區換算時漂移一日。
            return baseDate
        }
        return nil
    }

    private static func extractTime(from text: String) -> (hour: Int, minute: Int)? {
        // Overnight round63：中文時段詞補齊（早上／中午／晚上／
        // 夜晚／凌晨）——以前「晚上8:30」讀做朝早 8:30。
        // Overnight round82 fuzz4：「午夜12:30」以前讀做中午。
        // Overnight round94 fuzz5：「3:30 p.m.」點分隔寫法
        // 以前 meridiem 對唔上，讀做凌晨 3:30。
        let pattern = #"(午夜|凌晨|早上|上午|中午|下午|晚上|夜晚|a\.m\.|p\.m\.|am|pm)?\s*([0-9]{1,2}):([0-5][0-9])(?::[0-5][0-9])?\s*(a\.m\.|p\.m\.|am|pm|午夜|凌晨|早上|上午|中午|下午|晚上|夜晚)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: .caseInsensitive) else { return nil }
        let nsText = text as NSString
        for match in regex.matches(in: text,
                                   range: NSRange(location: 0, length: nsText.length)) {
            // 營業時間範圍「09:00-22:00」第一個時間唔係交易時間；
            // 範圍第二個時間前面係「-」一樣跳過。Overnight
            // round52：「09:00 - 22:00」空格版以前兩邊都認唔到，
            // 收工時間俾拎咗做交易時間；跳過空格先判斷。
            var afterIndex = match.range.location + match.range.length
            while afterIndex < nsText.length,
                  nsText.substring(with: NSRange(location: afterIndex, length: 1)) == " " {
                afterIndex += 1
            }
            if afterIndex < nsText.length {
                let after = nsText.substring(with: NSRange(location: afterIndex, length: 1))
                // Overnight round115 fuzz2：「09:00至22:00／
                // 09:00～22:00」中文範圍以前唔跳過，開門
                // 時間俾拎咗做交易時間。
                if after == "-" || after == "~" || after == "–" || after == "—"
                    || after == "～" || after == "至" {
                    continue
                }
                // 「09:00 to 22:00」英文營業時間範圍。
                let tail = nsText.substring(from: afterIndex).lowercased()
                if tail.hasPrefix("to ")
                    || tail.hasPrefix("to\t") { continue }
            }
            var beforeIndex = match.range.location - 1
            while beforeIndex >= 0,
                  nsText.substring(with: NSRange(location: beforeIndex, length: 1)) == " " {
                beforeIndex -= 1
            }
            if beforeIndex >= 0 {
                let before = nsText.substring(
                    with: NSRange(location: beforeIndex, length: 1))
                if before == "-" || before == "~" || before == "–"
                    || before == "—" || before == "～"
                    || before == "至" { continue }
                // 範圍第二個時間前面係「to」一樣跳過。
                let headStart = max(0, beforeIndex - 2)
                let head = nsText.substring(
                    with: NSRange(location: headStart,
                                  length: beforeIndex - headStart + 1))
                    .lowercased()
                if head.hasSuffix(" to") || head == "to" { continue }
            }
            let contextStart = max(0, match.range.location - 12)
            let context = nsText.substring(
                with: NSRange(location: contextStart,
                              length: match.range.location - contextStart))
            if context.contains("營業") || context.lowercased().contains("opening") {
                continue
            }
            func groupText(_ index: Int) -> String? {
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return nil }
                return nsText.substring(with: range)
            }
            guard let hourText = groupText(2), var hour = Int(hourText),
                  let minuteText = groupText(3), let minute = Int(minuteText),
                  (0...23).contains(hour) else { continue }
            let meridiem = (groupText(1) ?? groupText(4) ?? "")
                .lowercased().replacingOccurrences(of: ".", with: "")
            if meridiem == "下午" || meridiem == "晚上" || meridiem == "夜晚"
                || meridiem == "中午" || meridiem == "pm" {
                if hour < 12 { hour += 12 }
                // Overnight round115 fuzz2：「晚上12:30／
                // 夜晚12:30」係午夜 00:30，以前同下午12點
                // 一樣留 12，入帳時間差 12 小時（下午／
                // 中午 12 點係正午，照舊）。
                else if meridiem == "晚上" || meridiem == "夜晚" {
                    hour = 0
                }
            } else if meridiem == "上午" || meridiem == "早上"
                        || meridiem == "凌晨" || meridiem == "午夜"
                        || meridiem == "am" {
                if hour == 12 { hour = 0 }
            }
            return (hour, minute)
        }
        // Round133：中文時分寫法（「下午3時30分／15時30分／
        // 下午3時半」）以前 pattern 要冒號先認，交易時間跌
        // 正午。冒號寫法搵唔到先試呢個，時段詞換算同上面一致；
        // 營業時間範圍（「9時至22時」）第一個時間跳過。
        let chinesePattern = #"(午夜|凌晨|早上|上午|中午|下午|晚上|夜晚)?\s*([0-9]{1,2})時(?:([0-5][0-9])分|(半))?"#
        if let chineseRegex = try? NSRegularExpression(
            pattern: chinesePattern) {
            for match in chineseRegex.matches(
                in: text,
                range: NSRange(location: 0, length: nsText.length)) {
                let afterStart = match.range.location + match.range.length
                if afterStart < nsText.length {
                    let after = nsText.substring(
                        with: NSRange(location: afterStart, length: 1))
                    if after == "至" || after == "-" || after == "~"
                        || after == "～" { continue }
                }
                // 範圍第二個時間（「9時至22時」嘅 22時）唔係
                // 交易時間，同冒號版一致跳過。
                if match.range.location > 0 {
                    let before = nsText.substring(
                        with: NSRange(
                            location: match.range.location - 1,
                            length: 1))
                    if before == "至" || before == "-" || before == "~"
                        || before == "～" { continue }
                }
                func chineseGroup(_ index: Int) -> String? {
                    let range = match.range(at: index)
                    guard range.location != NSNotFound else { return nil }
                    return nsText.substring(with: range)
                }
                guard let hourText = chineseGroup(2),
                      var hour = Int(hourText),
                      (0...23).contains(hour) else { continue }
                let minute = chineseGroup(4) != nil
                    ? 30 : (chineseGroup(3).flatMap(Int.init) ?? 0)
                let meridiem = chineseGroup(1) ?? ""
                if meridiem == "下午" || meridiem == "晚上"
                    || meridiem == "夜晚" || meridiem == "中午" {
                    if hour < 12 { hour += 12 }
                    else if meridiem == "晚上" || meridiem == "夜晚" {
                        hour = 0
                    }
                } else if meridiem == "上午" || meridiem == "早上"
                            || meridiem == "凌晨" || meridiem == "午夜" {
                    if hour == 12 { hour = 0 }
                }
                return (hour, minute)
            }
        }
        return nil
    }
}

// MARK: - 語音入帳解析

enum VoiceEntryParser {

    /// 方向：出糧／退款／收入語音唔再一律當支出；
    /// 「轉賬俾…／transfer to…」判轉賬（目的地留空俾用戶改）。
    static func direction(from transcript: String) -> TransactionDirection {
        let lower = transcript.lowercased()
        // Round133：未收到／未出糧係未發生嘅收入，以前俾
        // 收到退款／出糧／退稅判收入，金額方向成筆反轉。
        // 否定要行先過下面所有收入判斷（包括退稅）。
        let negatedIncome = ["未收到", "冇收到", "沒有收到", "没收到",
                             "未出糧", "未入賬", "未入帐", "尚未收到",
                             "not received", "haven't received",
                             "hasn't received", "have not received",
                             "no salary"]
        if negatedIncome.contains(where: { lower.contains($0) }) {
            return .expense
        }
        // Overnight round39：含收入字眼但實際係支出嘅講法行先——
        // 「income tax five thousand dollars」「salary tax」
        // 「non-refundable deposit」「收入稅／薪俸稅」以前俾
        // income／salary／refund／收入 substring 誤判做收入，
        // 金額方向成筆反轉。
        // Overnight round52：退稅係真收入，要行先過 income tax
        // 支出講法（「income tax refund」以前判支出）。
        // Overnight round63：「refund of income tax／income tax
        // rebate／tax rebate」同 tax refund 一樣係真收入，以前
        // 俾下面 income tax 支出講法搶走。
        if lower.contains("tax refund") || lower.contains("tax rebate")
            || lower.contains("refund of income tax")
            || transcript.contains("退稅")
            || transcript.contains("退税")
            // Overnight round94 fuzz5：轉賬手續費退款係收入，
            // 以前俾下面 transfer fee 支出判斷搶走。
            || lower.contains("transfer fee refund")
            || lower.contains("refund of transfer fee")
            || transcript.contains("轉賬手續費退款")
            || transcript.contains("退回轉賬手續費") {
            return .income
        }
        let expensePhrases = ["income tax", "salary tax", "non-refundable",
                              "nonrefundable", "non refundable", "no refund",
                              "no-refund", "not refundable",
                              "refundable deposit", "salary deduction",
                              "payroll deduction", "income deduction",
                              "income protection", "income insurance",
                              "refunds not accepted",
                              "not eligible for refund", "refund policy",
                              "收入稅", "薪俸稅", "入息稅", "不可退款",
                              "唔可以退款", "不設退款", "扣糧", "扣薪",
                              // Overnight round82 fuzz4：
                              // non-transferable 含 transfer 以前
                              // 判轉賬；中文退款否定（退款政策／
                              // 不接受退款）以前俾退款判收入。
                              "non-transferable", "non transferable",
                              "not transferable", "退款政策",
                              "不接受退款", "無退款", "冇退款",
                              // Overnight round94 fuzz5：俾出去嘅
                              // 花紅／利息係支出，以前 bonus／
                              // 花紅一律判收入，方向反轉。
                              "paid bonus", "paying bonus",
                              "bonus to staff", "interest paid",
                              "paid interest", "dividend tax",
                              "俾花紅", "派花紅", "出花紅俾",
                              "利息支出", "俾利息", "股息稅",
                              // Overnight round103：俾出去嘅
                              // 人工／花紅稅以前俾 salary／
                              // bonus 判收入，方向反轉。
                              // 「出糧俾我」係收到人工，唔入
                              // 呢張表（下面另行守衛）。
                              "paid salary", "salary paid",
                              "paid wages", "wages paid",
                              "bonus tax", "俾人工", "出人工俾",
                              "發薪俾員工", "花紅稅",
                              // Overnight round115 fuzz2：俾出去
                              // 嘅獎金係支出（下面獎金判收入）。
                              "俾獎金", "派獎金"]
        if expensePhrases.contains(where: { lower.contains($0) }) {
            return .expense
        }
        // Overnight round103：「出糧俾員工」係支出、「出糧
        // 俾我」係收入，唔可以淨睇出糧兩個字。
        if transcript.contains("出糧俾"),
           !transcript.contains("出糧俾我") {
            return .expense
        }
        // Overnight round63：明確收到錢嘅講法行先過轉賬字眼
        // （「received payment by transfer」係收入）。
        let receivedPhrases = ["received payment", "received money",
                               "got paid", "bonus", "收到款", "收到退款",
                               "收到人工", "花紅", "回贈", "利息收入",
                               "收到利息",
                               // Overnight round94 fuzz5：收到利息／
                               // 股息／回贈／報銷英文講法以前一律
                               // 當支出。
                               "interest received", "received interest",
                               "dividend received", "received dividend",
                               "cashback received", "received cashback",
                               "reimbursement received",
                               "received reimbursement",
                               "收到股息", "股息收入", "收到報銷",
                               "報銷到賬",
                               // Overnight round115 fuzz2：收到
                               // 轉賬／還錢俾我／獎金中獎以前俾
                               // 轉賬字眼搶走或者跌支出，方向反轉。
                               "收到轉賬", "收到轉帳", "收到過數",
                               "收到轉數快", "轉賬收到",
                               "transfer received",
                               "received transfer",
                               "還錢俾我", "還返錢俾我",
                               "paid me back", "pay me back",
                               "repaid me", "獎金", "中獎",
                               "中六合彩",
                               // Round133：收到租金／收租、轉數快
                               // 收到、過數俾我、退返錢／收返錢、
                               // 贏錢以前一律跌支出（過數俾我仲
                               // 俾轉賬字眼搶做轉賬）；簡體收到
                               // 转账／工资／奖金／花红以前認唔到。
                               "收到租金", "收租", "收到租",
                               "rent received", "received rent",
                               "轉數快收到",
                               "fps received", "received fps",
                               "過數俾我", "退返錢", "退返俾我",
                               "收返錢", "贏錢", "赢钱",
                               "收到转账", "转账收到", "收到工资",
                               "奖金", "花红", "中奖"]
        if receivedPhrases.contains(where: { lower.contains($0) }) {
            return .income
        }
        // 明確轉俾人行先過收入字眼：「轉賬俾阿媽，佢收到錢」
        // 係轉賬，唔係自己收入。Overnight round63：淨講
        // 「轉賬一千蚊／transfer sixty dollars」都係轉賬
        // （目的地留空俾用戶改），以前一律當支出；轉賬手續費
        // 係支出，上面 expensePhrases 冇包，呢度排除。
        if lower.contains("transfer fee") || transcript.contains("轉賬手續費")
            || transcript.contains("轉帳手續費") {
            return .expense
        }
        if transcript.contains("轉賬") || transcript.contains("轉帳")
            || transcript.contains("轉數快俾") || transcript.contains("轉俾")
            || transcript.contains("過數") || lower.contains("transfer")
            // Round133：簡體转账／转给以前跌支出。
            || transcript.contains("转账") || transcript.contains("转给") {
            return .transfer
        }
        // Round133：股息／dividend、cashback、reimbursement
        // 淨講名詞以前跌支出（dividend tax／股息稅上面
        // expensePhrases 已行先擋走）；簡體工资／退钱同補。
        let incomeKeywords = ["退款", "退錢", "退回", "出糧", "薪金", "工資", "收入",
                              "收到錢", "收錢", "入賬", "refund", "salary", "income",
                              "股息", "dividend", "cashback", "reimbursement",
                              "工资", "退钱", "入帐"]
        if incomeKeywords.contains(where: { lower.contains($0) }) {
            return .income
        }
        return .expense
    }

    /// 金額：中文／阿拉伯金額經 BankMessageParser；英文講法
    /// （sixty dollars／twelve dollars fifty cents／fifty cents）
    /// 喺度補。含有 dollar／cent／buck 嗰陣英文解析行先，
    /// 唔好俾裸阿拉伯數字拎走「12 dollars 50 cents」嘅 12 就算。
    static func amountMinor(from transcript: String) -> Int? {
        let lower = transcript.lowercased()
        if lower.contains("dollar") || lower.contains("cent") || lower.contains("buck") {
            if let english = englishAmountMinor(from: lower) {
                return english
            }
        }
        // Overnight round111 final fuzz：粵語「五文／六十文」
        // （文＝蚊）以前中文金額 parser 唔認文單位，語音入帳
        // 抽唔到金額；「60文」就靠裸數字誤打誤撞。數字後面嘅
        // 文先轉做蚊再解（「三文治」嘅文後面跟治、文化嘅文
        // 前面唔係數字，唔受影響）。
        var normalized = transcript
        if let regex = try? NSRegularExpression(
            pattern: "([0-9零〇一二兩三四五六七八九十百千萬億廿卅半])"
                + "文(?![治化字])") {
            normalized = regex.stringByReplacingMatches(
                in: normalized,
                range: NSRange(normalized.startIndex...,
                               in: normalized),
                withTemplate: "$1蚊")
        }
        return BankMessageParser.parseChineseAmount(normalized)
    }

    private static let ones: [String: Int] = [
        "a": 1, "an": 1, "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18,
        "nineteen": 19
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90
    ]

    /// 英文數字詞序列嘅值（one hundred and twenty／sixty five／
    /// two thousand）。唔係數字詞回 nil。
    private static func englishNumberValue(_ words: [String]) -> Int? {
        guard !words.isEmpty else { return nil }
        var total = 0
        var current = 0
        var sawNumber = false
        // Overnight round52：文法驗證。以前任何數字詞序列都照加：
        // 「twenty twenty dollars」變 40、「one one」變 2、
        // 「hundred hundred」變 10000、「thousand thousand」變
        // 2000——辨識聽錯／重複嗰陣靜靜雞入錯金額，而家回 nil
        // 等用戶改講法。每組（千／百萬之間）入面 ones／tens／
        // hundred 各最多一次（hundred 之後 ones／tens 可以再嚟
        // 一次：「one hundred twenty three」）；大單位要嚴格
        // 遞減（billion > million > thousand）。
        var onesSeen = false
        var tensSeen = false
        var hundredSeen = false
        var lastBigScale = Int.max
        for word in words {
            if word == "and" { continue }
            if let value = ones[word] {
                if onesSeen { return nil }
                onesSeen = true
                current += value
                sawNumber = true
            } else if let value = tens[word] {
                if tensSeen || onesSeen { return nil }
                tensSeen = true
                current += value
                sawNumber = true
            } else if word == "hundred" {
                if hundredSeen { return nil }
                hundredSeen = true
                onesSeen = false
                tensSeen = false
                current = max(current, 1) * 100
                sawNumber = true
            } else if word == "thousand" || word == "million"
                        || word == "billion" {
                let scale = word == "thousand" ? 1_000
                    : word == "million" ? 1_000_000 : 1_000_000_000
                if scale >= lastBigScale { return nil }
                lastBigScale = scale
                total += max(current, 1) * scale
                current = 0
                onesSeen = false
                tensSeen = false
                hundredSeen = false
                sawNumber = true
            } else {
                return nil
            }
        }
        guard sawNumber else { return nil }
        return total + current
    }

    private static func englishAmountMinor(from lower: String) -> Int? {
        // Overnight round63：「5 dollars 50」句尾裸仙位（冇講
        // cents）係常見省略，以前只入 $5 唔見 50 仙。只認句尾，
        // 唔好食商戶名入面嘅數字。
        let bareCentsPattern = #"(?<![0-9.,])([0-9]+(?:\.[0-9]{1,2})?)\s*(?:dollars?|bucks?)\s+([0-9]{1,2})\s*$"#
        if let regex = try? NSRegularExpression(pattern: bareCentsPattern),
           let match = regex.firstMatch(
               in: lower,
               range: NSRange(location: 0, length: (lower as NSString).length)) {
            let nsText = lower as NSString
            let dollarsRange = match.range(at: 1)
            let centsRange = match.range(at: 2)
            if dollarsRange.location != NSNotFound,
               centsRange.location != NSNotFound,
               let dollars = Double(nsText.substring(with: dollarsRange)),
               let cents = Int(nsText.substring(with: centsRange)),
               dollars.isFinite, dollars <= 1e15 {
                let minor = Int((dollars * 100).rounded()) + cents
                return minor > 0 ? minor : nil
            }
        }
        // Overnight round82 fuzz4：「5 dollars and a half」
        // 以前阿拉伯 pattern 食「5 dollars」就回 500，唔見半蚊。
        let arabicFractionPattern = #"(?<![0-9.,])([0-9]+(?:\.[0-9]{1,2})?)\s*(?:dollars?|bucks?)\s+and\s+(?:a\s+)?(half|quarter)\s*$"#
        if let regex = try? NSRegularExpression(pattern: arabicFractionPattern),
           let match = regex.firstMatch(
               in: lower,
               range: NSRange(location: 0, length: (lower as NSString).length)) {
            let nsText = lower as NSString
            let dollarsRange = match.range(at: 1)
            let fractionRange = match.range(at: 2)
            if dollarsRange.location != NSNotFound,
               fractionRange.location != NSNotFound,
               let dollars = Double(nsText.substring(with: dollarsRange)),
               dollars.isFinite, dollars <= 1e15 {
                let fraction = nsText.substring(with: fractionRange)
                let minor = Int((dollars * 100).rounded())
                    + (fraction == "half" ? 50 : 25)
                return minor > 0 ? minor : nil
            }
        }
        // 阿拉伯數字寫法：12 dollars 50 cents／12.50 dollars／50 cents。
        // Overnight round39：cents 唔限兩位——「150 cents」以前
        // pattern 只食尾「50 cents」，金額靜靜雞少 100 仙。
        // Overnight round52：千分位「1,234 dollars」以前只食尾
        // 「234 dollars」少一千；小數三位「12.345 dollars」以前
        // 食「345 dollars」變天文數字。分組寫法照收，數字前面
        // 黐住數字／逗號／小數點嘅尾巴唔當新金額。
        let arabicPattern = #"(?<![0-9.,])([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)\s*(?:dollars?|bucks?)(?:\s*(?:and\s*)?([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s*cents?)?|(?<![0-9.,])([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s*cents?"#
        if let regex = try? NSRegularExpression(pattern: arabicPattern),
           let match = regex.firstMatch(
               in: lower, range: NSRange(location: 0, length: (lower as NSString).length)) {
            let nsText = lower as NSString
            func group(_ index: Int) -> String? {
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return nil }
                return nsText.substring(with: range)
            }
            if let dollarsText = group(1),
               let dollars = Double(dollarsText.replacingOccurrences(of: ",", with: "")) {
                // Overnight round39：超長數字（手動輸入貼上）以前
                // Int(dollars * 100) 溢出 crash；封頂回 nil，
                // 等用戶改，唔好入一筆天文數字。
                guard dollars.isFinite, dollars <= 1e15 else { return nil }
                var minor = Int((dollars * 100).rounded())
                if let centsText = group(2),
                   let cents = Int(centsText.replacingOccurrences(of: ",", with: "")),
                   cents <= 100_000_000 {
                    minor += cents
                }
                return minor > 0 ? minor : nil
            }
            if let centsText = group(3),
               let cents = Int(centsText.replacingOccurrences(of: ",", with: "")),
               cents > 0, cents <= 100_000_000_000 {
                return cents
            }
        }
        // 數字詞寫法：sixty five dollars (and) fifty cents。
        let words = lower
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        guard let unitIndex = words.firstIndex(where: {
            $0 == "dollar" || $0 == "dollars" || $0 == "buck" || $0 == "bucks"
                || $0 == "cent" || $0 == "cents"
        }) else { return nil }
        // Overnight round63：「half a dollar」以前食 a 做 $1；
        // 「one point five dollars」以前掃描停喺 point，只食
        // five 做 $5（應係 $1.50）。point 後面逐位數字詞
        // （point five zero = .50），唔係逐位就回 nil 等改講法。
        if words[unitIndex].hasPrefix("dollar") || words[unitIndex].hasPrefix("buck") {
            let beforeUnit = Array(words[..<unitIndex])
            if beforeUnit.suffix(2) == ["half", "a"]
                || beforeUnit.last == "half" && beforeUnit.count == 1 {
                return 50
            }
            // Overnight round82 fuzz4：「one and a half dollars」
            // 以前俾上面 half a 尾巴食做 50 仙、「a dollar and
            // a half」唔見半蚊、「quarter dollar」解唔到、
            // 「three quarters of a dollar」食 a 做 $1。分數詞
            // 係金額一部分，唔好靜靜雞唔見／入錯。
            if beforeUnit.suffix(3) == ["quarters", "of", "a"]
                || beforeUnit.suffix(3) == ["quarter", "of", "a"] {
                let head = Array(beforeUnit.dropLast(3))
                var headStart = head.count
                while headStart > 0, head.count - headStart < 4 {
                    let word = head[headStart - 1]
                    if ones[word] != nil || tens[word] != nil {
                        headStart -= 1
                    } else {
                        break
                    }
                }
                if headStart < head.count,
                   let count = englishNumberValue(
                       Array(head[headStart...])),
                   count > 0, count <= 3 {
                    return count * 25
                }
                return nil
            }
            if let lastWord = beforeUnit.last,
               lastWord == "half" || lastWord == "quarter" {
                let fractionMinor = lastWord == "half" ? 50 : 25
                var head = Array(beforeUnit.dropLast())
                if head.suffix(2) == ["and", "a"] {
                    head = Array(head.dropLast(2))
                } else if head.last == "and" || head.last == "a" {
                    head = Array(head.dropLast())
                }
                var headStart = head.count
                while headStart > 0, head.count - headStart < 14 {
                    let word = head[headStart - 1]
                    if ones[word] != nil || tens[word] != nil
                        || word == "hundred" || word == "thousand"
                        || word == "million" || word == "billion"
                        || word == "and" {
                        headStart -= 1
                    } else {
                        break
                    }
                }
                if headStart == head.count {
                    // 「lunch half dollar／quarter dollar」：
                    // 前面冇整數部分，分數本身就係金額。
                    return fractionMinor
                }
                guard let dollars = englishNumberValue(
                    Array(head[headStart...])) else { return nil }
                let minor = dollars * 100 + fractionMinor
                return minor > 0 ? minor : nil
            }
            if let pointIndex = beforeUnit.lastIndex(of: "point") {
                let integerWords = Array(beforeUnit[..<pointIndex])
                let fractionWords = Array(beforeUnit[(pointIndex + 1)...])
                let digitWords: [String: Int] = [
                    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4,
                    "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9
                ]
                guard (1...2).contains(fractionWords.count),
                      fractionWords.allSatisfy({ digitWords[$0] != nil })
                else { return nil }
                var integerStart = integerWords.count
                while integerStart > 0,
                      integerWords.count - integerStart < 14 {
                    let word = integerWords[integerStart - 1]
                    if ones[word] != nil || tens[word] != nil
                        || word == "hundred" || word == "thousand"
                        || word == "million" || word == "billion"
                        || word == "and" {
                        integerStart -= 1
                    } else {
                        break
                    }
                }
                // Overnight round82 fuzz4：「point five dollars」
                // 整數部分係零，以前回 nil 成筆入唔到。
                let dollars: Int
                if integerStart == integerWords.count {
                    dollars = 0
                } else if let value = englishNumberValue(
                    Array(integerWords[integerStart...])) {
                    dollars = value
                } else {
                    return nil
                }
                var cents = 0
                for (offset, word) in fractionWords.enumerated() {
                    let digit = digitWords[word] ?? 0
                    cents += offset == 0 ? digit * 10 : digit
                }
                let minor = dollars * 100 + cents
                return minor > 0 ? minor : nil
            }
        }
        // unit 前面連續嘅數字詞係金額。Overnight round52：
        // 以前最多 6 個詞，「one hundred twenty three thousand
        // four hundred fifty six dollars」截剩尾段變 $1,456；
        // 放寬到 14 個（billion 級完整講法都夠），文法驗證
        // 喺 englishNumberValue 把關，唔會亂食商戶名數字詞。
        var start = unitIndex
        while start > 0, unitIndex - start < 14 {
            let word = words[start - 1]
            if ones[word] != nil || tens[word] != nil
                || word == "hundred" || word == "thousand"
                || word == "million" || word == "billion" || word == "and" {
                start -= 1
            } else {
                break
            }
        }
        guard start < unitIndex,
              let value = englishNumberValue(Array(words[start..<unitIndex])) else {
            return nil
        }
        let unit = words[unitIndex]
        if unit == "cent" || unit == "cents" {
            // Overnight round39：「one hundred cents」= 100 仙，
            // 以前 value >= 100 一律回 nil，成句入唔到帳。
            return value > 0 ? value : nil
        }
        var minor = value * 100
        // Overnight round82 fuzz4：「a dollar and a half／
        // five dollars and a quarter」句尾分數以前唔見。
        let tailWords = Array(words[(unitIndex + 1)...])
        if tailWords == ["and", "a", "half"] || tailWords == ["and", "half"] {
            return minor + 50
        }
        if tailWords == ["and", "a", "quarter"]
            || tailWords == ["and", "quarter"] {
            return minor + 25
        }
        // 後面可選「(and) fifty cents」。
        var cursor = unitIndex + 1
        if cursor < words.count, words[cursor] == "and" { cursor += 1 }
        var centsEnd = cursor
        // Overnight round39：cents 數字詞包埋 hundred（「twelve
        // dollars one hundred cents」），唔好淨係食到 one 就停。
        // Overnight round52：「one hundred and twenty three
        // cents」六個詞以前掃唔到 cents 單位，仙位靜靜雞唔見。
        while centsEnd < words.count, centsEnd - cursor < 8 {
            let word = words[centsEnd]
            if ones[word] != nil || tens[word] != nil
                || word == "hundred" || word == "and" {
                centsEnd += 1
            } else {
                break
            }
        }
        if centsEnd > cursor, centsEnd < words.count,
           words[centsEnd] == "cent" || words[centsEnd] == "cents",
           let cents = englishNumberValue(Array(words[cursor..<centsEnd])) {
            minor += cents
        } else if centsEnd == words.count, centsEnd > cursor,
                  let cents = englishNumberValue(
                    Array(words[cursor..<centsEnd])),
                  (1...99).contains(cents) {
            // Overnight round63：「five dollars fifty」句尾裸
            // 仙位（冇講 cents）以前唔見 50 仙；只認句尾兼
            // 1–99，唔好食商戶名數字詞。
            minor += cents
        }
        return minor > 0 ? minor : nil
    }

    /// 由逐字稿抽商戶名：刪走金額部分（中文／阿拉伯／英文講法），
    /// 剩低 trim 完就係商戶名；剩低係空或者只剩數字用 fallback。
    /// 裸金額 pattern 要有數字黐住單位，「百佳」「萬寧」「十字牌」
    /// 呢啲單字單位商戶名唔會誤刪；「7-11」入面嘅數字唔刪。
    static func merchantName(from transcript: String, fallback: String) -> String {
        var cleaned = transcript
        cleaned = removingMatches(
            pattern: "[一二兩三四五六七八九零壹貳參肆伍陸柒捌玖十拾百佰千仟萬億廿卅點幾]+[蚊元圓文毫仙角毛分](?:半)?|半[蚊元圓文]",
            from: cleaned)
        cleaned = removingMatches(
            pattern: "(?:[一二兩三四五六七八九零壹貳參肆伍陸柒捌玖]+[十拾百佰千仟萬億廿卅][一二兩三四五六七八九零壹貳參肆伍陸柒捌玖十拾百佰千仟萬億廿卅]*|[十拾百佰千仟萬億廿卅][一二兩三四五六七八九零壹貳參肆伍陸柒捌玖]+)",
            from: cleaned)
        cleaned = removingMatches(
            pattern: "\\$\\s*[0-9][0-9,]*(?:\\.[0-9]{1,2})?|[0-9][0-9,]*(?:\\.[0-9]{1,2})?\\s*(?:蚊|文|元|圓|毫|仙|HKD|HK\\$)",
            from: cleaned)
        // 英文金額講法連單位一齊刪，唔好剩「lunch dollars」。
        let numberWords = "a|an|zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|billion|and"
        // Overnight round63：point 小數／half a dollar／句尾裸
        // 仙位都要連金額一齊刪，唔好剩「lunch point five」。
        // Overnight round82 fuzz4：one and a half／quarter／
        // three quarters of a dollar／a dollar and a half
        // 同樣連金額刪，唔好剩「lunch one and a」做商戶名。
        cleaned = removingMatches(
            pattern: "(?i)(?:(?:\(numberWords))[ -]+)+quarters?[ -]+of[ -]+a[ -]+(?:dollars?|bucks?)|(?:(?:\(numberWords))[ -]+)*(?:and[ -]+)?(?:a[ -]+)?(?:half|quarter)[ -]+(?:dollars?|bucks?)|(?:(?:\(numberWords))[ -]+)+(?:dollars?|bucks?)[ -]+and[ -]+(?:a[ -]+)?(?:half|quarter)\\b|[0-9]+(?:\\.[0-9]{1,2})?[ -]+(?:dollars?|bucks?)[ -]+and[ -]+(?:a[ -]+)?(?:half|quarter)\\b",
            from: cleaned)
        cleaned = removingMatches(
            pattern: "(?i)(?:(?:\(numberWords))[ -]+)?point[ -]+(?:(?:\(numberWords))[ -]+)+(?:dollars?|bucks?)|half[ -]+(?:a[ -]+)?(?:dollars?|bucks?)|(?:(?:\(numberWords))[ -]+)+(?:dollars?|bucks?)[ -]+(?:(?:\(numberWords))[ -]+)*(?:\(numberWords))\\s*$|[0-9]+(?:\\.[0-9]{1,2})?\\s*(?:dollars?|bucks?)\\s+[0-9]{1,2}\\s*$",
            from: cleaned)
        cleaned = removingMatches(
            pattern: "(?i)(?:(?:\(numberWords))[ -]+)+(?:dollars?|bucks?)(?:\\s*(?:and\\s*)?(?:(?:\(numberWords))[ -]+)+(?:cents?))?|(?:(?:\(numberWords))[ -]+)+(?:cents?)|(?<![0-9.,])[0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{1,2})?\\s*(?:dollars?|bucks?)(?:\\s*(?:and\\s*)?[0-9,]+\\s*cents?)?|(?<![0-9.,])[0-9]+(?:\\.[0-9]{1,2})?\\s*(?:dollars?|bucks?)(?:\\s*(?:and\\s*)?[0-9,]+\\s*cents?)?|(?<![0-9.,])[0-9,]+\\s*cents?",
            from: cleaned)
        // 「paid sixty dollars for lunch」刪完剩「paid for lunch」，
        // 動詞前綴一齊清走。
        cleaned = removingMatches(pattern: "(?i)^\\s*(?:paid|spent)\\s+(?:for\\s+)?", from: cleaned)
        cleaned = removingBareNumbers(from: cleaned)
        let trimmed = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "，,。"))
        // Overnight round52：淨不可見字元嘅逐字稿唔係商戶名，
        // 用 fallback，唔好入一筆睇唔到名嘅交易。
        if trimmed.isEmpty || trimmed.allSatisfy({ $0.isNumber })
            || LedgerSearch.strippingInvisibleFormatCharacters(trimmed)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fallback
        }
        return trimmed
    }

    private static func removingMatches(pattern: String, from text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range,
                                              withTemplate: "")
    }

    /// 刪走剩低嘅純阿拉伯數字（「食飯 60」嘅 60），但唔刪連字符
    /// 商戶名入面嘅數字（「7-11」），亦唔刪黐住英文字母嘅數字。
    private static func removingBareNumbers(from text: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "[0-9][0-9,]*(?:\\.[0-9]{1,2})?") else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var result = ""
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let beforeOK = matchRange.lowerBound == text.startIndex
                || !isAsciiLetterOrHyphen(text[text.index(before: matchRange.lowerBound)])
            var afterOK = matchRange.upperBound == text.endIndex
                || !isAsciiLetterOrHyphen(text[matchRange.upperBound])
            // Overnight round63：開頭數字黐中文係品牌名
            // （「759商店」「7仔」），以前刪走數字剩「商店」。
            if matchRange.lowerBound == text.startIndex,
               matchRange.upperBound < text.endIndex {
                let next = text[matchRange.upperBound]
                if next.unicodeScalars.contains(where: {
                    (0x4E00...0x9FFF).contains($0.value)
                }) {
                    afterOK = false
                }
            }
            result += text[cursor..<matchRange.lowerBound]
            if !(beforeOK && afterOK) {
                result += text[matchRange]
            }
            cursor = matchRange.upperBound
        }
        result += text[cursor...]
        return result
    }

    private static func isAsciiLetterOrHyphen(_ character: Character) -> Bool {
        character == "-" || ("a" <= character && character <= "z")
            || ("A" <= character && character <= "Z")
    }
}

// MARK: - 入帳去重守衛（雙擊／重掃同一張）

/// 入帳成功後記住嗰筆嘅簽名；欄位冇改過就唔俾再入同一筆
/// （以前 OCR／語音入帳掣入完照撳得，雙擊就兩筆）。
/// 用戶改咗任何欄位（真係第二筆）簽名唔同，照入得。
struct CaptureSaveGuard: Equatable {
    // Round37：記住入過嘅全部簽名，唔好淨係記最後一筆——
    // 入 A、改欄位入 B、改返 A 再撳入帳，舊版已經唔記得 A，
    // 同一張收據入第二次待確認。頁面停留期間入幾多筆都擋得住
    // （真係第二筆改日期／金額簽名就唔同，照入得）。
    private(set) var savedSignatures: Set<String> = []

    static func signature(merchant: String, amountMinor: Int, currencyCode: String,
                          date: Date, direction: TransactionDirection) -> String {
        // Round66 fuzz4：負時間（1970 前收據日期）Int 截斷向零，
        // -30 秒同 +30 秒同一個 minute bucket 撞簽名；改 floor。
        // NaN／inf 日期以前 Int() 直接 crash，封頂處理。
        let epoch = date.timeIntervalSince1970
        // Round77 fuzz5：NaN／inf 日期以前 minute 跌 0，同
        // 1970 年嗰分鐘嘅同商戶同金額簽名撞，入過 1970
        // 嗰筆之後壞日期嗰筆俾守衛擋（反之亦然）。壞日期
        // 用獨立 token，唔同任何真分鐘撞。
        let minute = epoch.isFinite
            ? String(Int(min(max((epoch / 60).rounded(.down),
                          -9_000_000_000_000_000),
                      9_000_000_000_000_000)))
            : (epoch.isNaN ? "nan" : (epoch > 0 ? "inf" : "-inf"))
        // Round37：商戶用 DuplicateDetector 正規化（簡繁／全形／
        // 標點／空白摺疊）——「麥當勞」入完改做「麦当劳 」或者
        // 「ＭｃＤｏｎａｌｄ＇ｓ」唔應該當新一筆繞過守衛。
        // 正規化後係空（純標點商戶名）先退返 trim＋小寫原字串，
        // 唔好唔同標點名全部撞同一個簽名。
        let normalized = DuplicateDetector.normalizedMerchant(merchant)
        // Round66 fuzz4：商戶 alias canonical——「麥當勞」入完
        // 改做「McDonald's」以前簽名唔同，同一張收據入第二次；
        // 空商戶同入帳時補嘅佔位名（收據消費／銀行轉賬／語音
        // 入帳）係同一筆，簽名要一致，唔好補名就繞過守衛。
        let placeholderKeys: Set<String> = [
            "收據消費", "receiptpurchase", "銀行轉賬", "banktransfer",
            "語音入帳", "voiceentry", "未知商戶", "unknownmerchant",
            // Round77 fuzz5：未知寫法變體同空商戶同一簽名，
            // 補名唔繞過守衛。
            "unknown", "未知", "不明"
        ]
        let merchantKey: String
        if normalized.isEmpty {
            merchantKey = merchant
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        } else if placeholderKeys.contains(normalized) {
            merchantKey = ""
        } else {
            merchantKey = DuplicateDetector.canonicalMerchant(normalized)
        }
        return [merchantKey,
                String(amountMinor),
                // 全形／零寬貨幣寫法同正規碼同一簽名。
                CurrencyMinorUnits.normalizedCode(currencyCode),
                minute, direction.rawValue].joined(separator: "|")
    }

    func alreadySaved(_ signature: String) -> Bool {
        savedSignatures.contains(signature)
    }

    mutating func markSaved(_ signature: String) {
        savedSignatures.insert(signature)
    }

    mutating func reset() {
        savedSignatures.removeAll()
    }
}

// MARK: - 收據相片尺寸／儲存政策

/// 相片儲存上限：以前縮圖 renderer 冇 set scale=1，@3x 機
/// 「1600」變 4800px，儲存同上傳都爆大；編輯頁更加存原圖入
/// UserDefaults（ProRAW 幾十 MB）。而家統一：像素總量封頂
/// （長收據唔會因為最長邊封頂壓到睇唔清），JPEG byte 封頂。
enum CaptureImagePolicy {
    static let maxPixels = 3_000_000
    static let maxDimension = 6_000
    static let maxStoredBytes = 1_500_000
    static let qualitySteps: [Double] = [0.8, 0.65, 0.5, 0.35]

    static func targetSize(width: Int, height: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (0, 0) }
        // Overnight round39：width * height 用 Int 乘，超大尺寸
        // （損壞／偽造圖片 metadata）可以溢出 crash；用 Double 計。
        let pixelScale = (Double(maxPixels)
            / (Double(width) * Double(height))).squareRoot()
        let dimensionScale = Double(maxDimension) / Double(max(width, height))
        let scale = min(1.0, pixelScale, dimensionScale)
        if scale >= 1.0 { return (width, height) }
        return (max(1, Int((Double(width) * scale).rounded())),
                max(1, Int((Double(height) * scale).rounded())))
    }

    static func isAcceptableByteCount(_ count: Int) -> Bool {
        count > 0 && count <= maxStoredBytes
    }
}

#if canImport(UIKit)
enum ReceiptImageProcessor {
    /// 縮到政策尺寸（renderer scale=1，真像素唔係 point）、
    /// 修正方向、JPEG 逐級降質到 byte 封頂；仲超就再縮一半。
    static func jpegData(from image: UIImage) -> Data? {
        // image.size 係 point（已計 orientation）；乘 scale 先係像素。
        let pixelWidth = Int((image.size.width * image.scale).rounded())
        let pixelHeight = Int((image.size.height * image.scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        var target = CaptureImagePolicy.targetSize(width: pixelWidth, height: pixelHeight)
        for _ in 0..<6 {
            let targetSize = CGSize(width: target.width, height: target.height)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
            let resized = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            var smallest: Data? = nil
            for quality in CaptureImagePolicy.qualitySteps {
                guard let data = resized.jpegData(compressionQuality: CGFloat(quality))
                else { continue }
                if CaptureImagePolicy.isAcceptableByteCount(data.count) {
                    return data
                }
                smallest = data
            }
            // Overnight round39：以前闊或高任何一邊 <= 400 就照回
            // smallest，就算仲超 byte 封頂——長收據（200×3000）
            // 嘈雜圖可以回一份 >1.5MB 嘅相，違反儲存政策。
            // 兩邊都細先至接受；唔係繼續縮，縮到尾都超就回 nil
            // 等 caller 出「揀過另一張」，唔好靜靜雞存大相。
            if target.width <= 400 && target.height <= 400 {
                return smallest.flatMap {
                    CaptureImagePolicy.isAcceptableByteCount($0.count)
                        ? $0 : nil
                }
            }
            target = (max(1, target.width / 2), max(1, target.height / 2))
        }
        return nil
    }
}
#endif

// MARK: - Gemini vision 回覆分類（錯誤標籤）

/// 以前所有失敗（冇網絡／401／429 配額／500／內容被擋／空回覆）
/// 一律講「可能冇網絡或者服務忙」，用戶唔知下一步做乜。
/// 而家分開類，View 按類俾 zh/en 訊息。
enum GeminiVisionResponseParser {
    enum Outcome: Equatable {
        case success(String)
        case httpError(Int)
        case blocked
        case empty
        case malformed
    }

    static func parse(data: Data, statusCode: Int) -> Outcome {
        guard statusCode == 200 else { return .httpError(statusCode) }
        guard data.count <= 1_048_576,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .malformed }
        if let feedback = json["promptFeedback"] as? [String: Any],
           feedback["blockReason"] != nil {
            return .blocked
        }
        guard let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first else {
            return .empty
        }
        if let finishReason = first["finishReason"] as? String,
           ["SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT"].contains(finishReason) {
            return .blocked
        }
        guard let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return .empty
        }
        let text = parts.compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .empty : .success(text)
    }
}

extension ReceiptDraftFields {
    /// Gemini 回咗 JSON 但乜欄位都冇（merchant/amount 都 null）：
    /// 唔好標籤做「辨識完成」，要當辨識失敗俾用戶手填／重試。
    var isEmptyDraft: Bool {
        merchant.isEmpty && amountMinor == nil && category == nil
            && date == nil && accountName == nil
    }
}

// MARK: - 相機權限流程

enum CameraPermissionAction: Equatable {
    /// 已授權或者未問過（系統會彈授權框）：照開相機。
    case presentCamera
    /// 已拒絕／受限制：唔好開黑屏相機，講明去設定開或者揀相。
    case showDeniedMessage
}

#if canImport(AVFoundation)
extension CameraPermissionAction {
    static func action(for status: AVAuthorizationStatus) -> CameraPermissionAction {
        switch status {
        case .authorized, .notDetermined:
            return .presentCamera
        case .denied, .restricted:
            return .showDeniedMessage
        @unknown default:
            return .showDeniedMessage
        }
    }
}
#endif
