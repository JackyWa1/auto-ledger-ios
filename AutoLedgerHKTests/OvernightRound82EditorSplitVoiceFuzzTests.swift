import XCTest
@testable import AutoLedgerHK

/// Overnight round82：editor／split／voice fuzz4。
/// Round39／52／63 之後再攻：語音分數詞（one and a half／
/// quarter）、收據 TOTAL 純整數同 TOTAL RECEIVED 覆寫、
/// 英文月名日期、金額欄 EUR 逗號小數同中文貨幣標記唔相符、
/// Gemini 後備 key 俾空值擋住。
final class OvernightRound82EditorSplitVoiceFuzzTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    // MARK: - 語音金額分數詞

    func testVoiceFractionDollars() {
        // one and a half 以前俾 half a 尾巴食做 50 仙。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "lunch one and a half dollars"), 150)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "a dollar and a half"), 150)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "quarter dollar"), 25)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "five dollars and a quarter"), 525)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "three quarters of a dollar"), 75)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "5 dollars and a half"), 550)
        // point five 整數部分係零。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "point five dollars"), 50)
        // 舊講法照舊，商戶名唔剩分數詞。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "half a dollar"), 50)
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "lunch one and a half dollars", fallback: "x"),
            "lunch")
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "lunch a dollar and a half", fallback: "x"), "lunch")
    }

    func testVoiceDirectionNegationsFuzz4() {
        // non-transferable 含 transfer 以前判轉賬。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "non-transferable ticket sixty dollars"), .expense)
        // 中文退款否定以前俾退款判收入。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "退款政策六十蚊"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "不接受退款六十蚊"), .expense)
        // 真轉賬／真退款照舊。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "transfer sixty dollars"), .transfer)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "退款六十蚊"), .income)
    }

    // MARK: - 收據 OCR

    func testReceiptTotalPlainInteger() {
        // TOTAL 80 冇貨幣符號冇小數以前成筆抽唔到。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL 80")?.token, "80")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "商店\n總計 80")?.token, "80")
        // 件數唔係金額。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL ITEMS 3\nTOTAL 80")?.token, "80")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "商店\n總數 3件\n總計 80")?.token, "80")
    }

    func testReceiptTotalReceivedDoesNotOverride() {
        // 收款總額排喺真 TOTAL 後面以前覆寫。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL HK$80.00\nTOTAL RECEIVED HK$100.00")?
                .token, "80.00")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL 80\nTOTAL TENDERED 100")?.token, "80")
    }

    func testReceiptMerchantDocumentLines() {
        // 單據種類／副本行唔係商戶名。
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["TAX INVOICE", "ABC CAFE", "TOTAL 42.00"]),
            "ABC CAFE")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["CUSTOMER COPY", "ABC CAFE"]), "ABC CAFE")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["顧客副本", "茶餐廳", "總計 42.00"]), "茶餐廳")
    }

    func testReceiptCurrencyFuzz4() {
        // 英文幣名全寫同披索符號以前跌 HKD。
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(
                from: "US DOLLARS 59.00\nTOTAL 59.00"), "USD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "TOTAL ₱350"), "PHP")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(
                from: "TOTAL RM350.00"), "MYR")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL ₱350")?.token, "350")
    }

    func testReceiptEnglishMonthDateAndMidnight() {
        let now = date(2026, 12, 20)
        let named = ReceiptOCRTextParser.extractDate(
            from: "15 Dec 2026\nTOTAL HK$42", now: now)
        XCTAssertEqual(named.map { calendar.component(.month, from: $0) }, 12)
        XCTAssertEqual(named.map { calendar.component(.day, from: $0) }, 15)
        let usNamed = ReceiptOCRTextParser.extractDate(
            from: "Dec 15, 2026\nTOTAL HK$42", now: now)
        XCTAssertEqual(usNamed.map { calendar.component(.day, from: $0) }, 15)
        // 「15號」寫法同午夜時段。
        let chinese = ReceiptOCRTextParser.extractDate(
            from: "2026年12月15號 午夜12:30\n總計 42", now: now)
        XCTAssertEqual(chinese.map { calendar.component(.day, from: $0) }, 15)
        XCTAssertEqual(chinese.map { calendar.component(.hour, from: $0) }, 0)
    }

    // MARK: - 金額欄／分拆

    func testAmountFieldEuroCommaDecimal() {
        // EUR 欄歐洲寫法以前俾千分位組法拒絕。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("12,34", currencyCode: "EUR"),
            1234)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "1.234,56", currencyCode: "EUR"), 123_456)
        // HKD 12,34 照舊拒絕唔亂估。
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("12,34", currencyCode: "HKD"))
    }

    func testAmountFieldChineseMarkerMismatch() {
        // 60蚊貼入 USD 欄以前靜靜雞當美元。
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60蚊", currencyCode: "USD"))
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60蚊半", currencyCode: "USD"))
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60元", currencyCode: "EUR"))
        // 相符照收，日圓標記唔誤傷。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60蚊", currencyCode: "HKD"),
            6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60元", currencyCode: "HKD"),
            6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "1200日圓", currencyCode: "JPY"), 1200)
    }

    func testSanitizedInheritedNoteSeparatorVariants() {
        // 標記用逗號分隔帶冒號尾巴以前剩「，：日期」。
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote(
                "買餸，已退款配對：2026-12-10"), "買餸")
        // 標記排頭用；分隔以前丟埋用戶備註。
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote(
                "已退款配對：2026-12-10；買餸"), "買餸")
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote(
                "買餸，已退款配對：2026-12-10，牛奶"), "買餸，牛奶")
        // 用戶備註本身嘅逗號保留。
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote("買餸，牛奶"), "買餸，牛奶")
    }

    func testSplitValidationOverflowMessage() {
        // remaining 飽和 Int.min 嗰陣出錯誤訊息唔好 crash。
        let parts = [
            SplitCalculator.Part(
                merchant: "a", category: .other, amountMinor: Int.max),
            SplitCalculator.Part(
                merchant: "b", category: .other, amountMinor: 1)
        ]
        XCTAssertNotNil(
            SplitCalculator.validationError(
                totalMinor: -5, parts: parts, currencyCode: "HKD"))
    }

    // MARK: - Gemini 收據草稿

    func testGeminiFallbackKeysFuzz4() {
        // 第一個 key 空值唔好擋住後備 key（round63 漏咗呢四個）。
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":59,"direction":"","type":"expense"}"#)?
                .direction, .expense)
        XCTAssertNotNil(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":59,"date":"","transaction_date":"2026-12-10"}"#)?
                .date)
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":59,"account":"","payment_method":"現金"}"#)?
                .accountName, "現金")
    }

    func testGeminiDirectionAndCurrencyFuzz4() {
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":59,"direction":"salary"}"#)?
                .direction, .income)
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":59,"direction":"credit card"}"#)?
                .direction, .expense)
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":59,"direction":"credit"}"#)?
                .direction, .income)
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":59,"currency":"US dollars"}"#)?
                .currencyCode, "USD")
    }

    func testGeminiAmountBankSuffixes() {
        // 銀行 CR／DR 尾巴、尾隨負號、單位詞以前解唔到金額。
        let credit = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"59.00 CR"}"#)
        XCTAssertEqual(credit?.amountMinor, 5900)
        XCTAssertEqual(credit?.direction, .income)
        let debit = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"59.00 DR"}"#)
        XCTAssertEqual(debit?.amountMinor, 5900)
        XCTAssertEqual(debit?.direction, .expense)
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":"59.00-"}"#)?.direction, .income)
        XCTAssertEqual(
            GeminiReceiptParser.parse(
                #"{"merchant":"x","amount":"59 dollars"}"#)?.amountMinor,
            5900)
    }
}
