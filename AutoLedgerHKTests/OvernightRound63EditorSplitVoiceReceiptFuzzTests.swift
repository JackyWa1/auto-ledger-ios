import XCTest
@testable import AutoLedgerHK

/// Overnight round63：editor／split／voice／receipt fuzz3。
/// Round39／52 之後再攻：語音 point 小數／half dollar／句尾裸仙位、
/// 退稅變體同轉賬淨講法；收據 TOTAL SAVINGS 覆寫總額、退款否定
/// 變體、空格／撇號千分位、HOTEL／TOTAL FITNESS 商戶誤跳、
/// CA$／NZ$／CN¥ 幣別、美式日期同中文時段詞；金額欄貨幣標記
/// 唔相符同撇號分組；Gemini 欄位後備 key、金額空格垃圾、credit／debit。
final class OvernightRound63EditorSplitVoiceReceiptFuzzTests: XCTestCase {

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

    // MARK: - 語音方向

    func testVoiceDirectionFuzz3() {
        // 退稅變體係真收入，唔好俾 income tax 支出講法搶走。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "refund of income tax five thousand dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "income tax rebate five thousand dollars"), .income)
        // 含 income／refund 字眼嘅支出講法。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "income protection insurance sixty dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "refunds not accepted deposit five hundred dollars"),
            .expense)
        // 明確收到錢。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "received payment sixty dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "花紅五千蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "回贈六十蚊"), .income)
        // 淨講轉賬／過數都係轉賬，手續費係支出。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "轉賬一千蚊"), .transfer)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "transfer sixty dollars"), .transfer)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "transfer fee sixty dollars"), .expense)
    }

    // MARK: - 語音金額

    func testVoicePointDecimalAndHalfDollar() {
        // point 小數以前只食尾段（five dollars = $5）。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "lunch one point five dollars"), 150)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "twelve point five zero dollars"), 1250)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "zero point five dollars"), 50)
        // half a dollar 以前食 a 做 $1。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "half a dollar"), 50)
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "lunch one point five dollars", fallback: "x"),
            "lunch")
    }

    func testVoiceDollarsBareCentsAtEnd() {
        // 句尾裸仙位以前唔見。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "lunch five dollars fifty"),
            550)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "lunch 5 dollars 50"), 550)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "five dollars and fifty"), 550)
        // 有 cents 單位照舊，商戶名數字唔食。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "five dollars fifty cents lunch"), 550)
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "lunch five dollars fifty", fallback: "x"), "lunch")
    }

    func testVoiceMerchantLeadingDigitBrand() {
        // 開頭數字黐中文係品牌名，唔好刪走數字。
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "759商店六十蚊", fallback: "x"), "759商店")
    }

    // MARK: - 收據 OCR

    func testReceiptTotalSavingsDoesNotOverrideTotal() {
        // TOTAL SAVINGS 排喺真 TOTAL 後面以前覆寫總額。
        let amount = ReceiptOCRTextParser.extractAmount(
            from: "SHOP\nTOTAL HK$80.00\nTOTAL SAVINGS HK$20.00")
        XCTAssertEqual(amount?.token, "80.00")
        let tax = ReceiptOCRTextParser.extractAmount(
            from: "SHOP\nTOTAL HK$80.00\nTOTAL TAX HK$5.00")
        XCTAssertEqual(tax?.token, "80.00")
        let chinese = ReceiptOCRTextParser.extractAmount(
            from: "商店\n總計 HK$80.00\n總折扣 HK$20.00")
        XCTAssertEqual(chinese?.token, "80.00")
    }

    func testReceiptRefundNegationVariants() {
        for line in ["總計 HK$500.00 refunds not accepted",
                     "總計 HK$500.00 不接受退款",
                     "總計 HK$500.00 退款政策"] {
            XCTAssertEqual(
                ReceiptOCRTextParser.extractAmount(from: "酒店\n" + line)?
                    .isRefund, false, line)
        }
        // 真退款照舊。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "百佳\n退款總額 HK$59.00")?.isRefund, true)
    }

    func testReceiptSpaceAndApostropheGrouping() {
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL HK$1 234.50")?.token, "1234.50")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL HK$1'234.50")?.token, "1234.50")
    }

    func testReceiptMerchantLabelSubstrings() {
        // HOTEL／STELLA 含 tel、TOTAL FITNESS 含 total，
        // 以前成行俾跳過。
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["HOTEL ABC", "總計 HK$500.00"]), "HOTEL ABC")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["STELLA BAKERY", "TOTAL HK$42.00"]),
            "STELLA BAKERY")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["TOTAL FITNESS", "TOTAL HK$500.00"]),
            "TOTAL FITNESS")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["7-ELEVEN", "TOTAL HK$42.00"]), "7-ELEVEN")
        // 真標籤行照跳。
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["TEL: 1234 5678", "ABC CAFE", "TOTAL HK$42.00"]),
            "ABC CAFE")
    }

    func testReceiptCurrencyLongMarkers() {
        // CA$ 含 A$ 以前當澳元，NZ$／AU$／CN¥ 認唔到。
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "TOTAL CA$350.00"),
            "CAD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "TOTAL NZ$350.00"),
            "NZD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "TOTAL AU$350.00"),
            "AUD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "TOTAL CN¥350.00"),
            "CNY")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "TOTAL JP¥3500"),
            "JPY")
    }

    func testReceiptUSDateAndChineseMeridiem() {
        let now = date(2026, 12, 20)
        // 美式 MM/DD/YYYY 第二段 >12 先交換。
        let us = ReceiptOCRTextParser.extractDate(
            from: "12/15/2026 晚上8:30\nTOTAL HK$42", now: now)
        XCTAssertEqual(us.map { calendar.component(.month, from: $0) }, 12)
        XCTAssertEqual(us.map { calendar.component(.day, from: $0) }, 15)
        XCTAssertEqual(us.map { calendar.component(.hour, from: $0) }, 20)
        // 香港日／月慣例唔亂估。
        let hk = ReceiptOCRTextParser.extractDate(
            from: "05/06/2026\nTOTAL HK$42", now: now)
        XCTAssertEqual(hk.map { calendar.component(.day, from: $0) }, 5)
        XCTAssertEqual(hk.map { calendar.component(.month, from: $0) }, 6)
        // 早上／中午時段詞。
        let morning = ReceiptOCRTextParser.extractDate(
            from: "2026-12-10 早上8:30\nTOTAL HK$42", now: now)
        XCTAssertEqual(
            morning.map { calendar.component(.hour, from: $0) }, 8)
        let noon = ReceiptOCRTextParser.extractDate(
            from: "2026-12-10 中午12:30\nTOTAL HK$42", now: now)
        XCTAssertEqual(noon.map { calendar.component(.hour, from: $0) }, 12)
        // 英文營業時間範圍唔當交易時間。
        let opening = ReceiptOCRTextParser.extractDate(
            from: "Opening 09:00 to 22:00\n2026-12-10\nTOTAL HK$42",
            now: now)
        XCTAssertEqual(
            opening.map { calendar.component(.hour, from: $0) }, 12)
    }

    // MARK: - Gemini 收據草稿

    func testGeminiFallbackKeys() {
        // amount 空字串唔好擋住 total，merchant 空唔好擋住 store。
        let fields = GeminiReceiptParser.parse(
            #"{"merchant":"","store":"ABC CAFE","amount":"","total":59}"#)
        XCTAssertEqual(fields?.merchant, "ABC CAFE")
        XCTAssertEqual(fields?.amountMinor, 5900)
        let boolAmount = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":true,"total":"42.50"}"#)
        XCTAssertEqual(boolAmount?.amountMinor, 4250)
    }

    func testGeminiAmountSpaceGarbageRejected() {
        // 空格垃圾以前剝走空格變另一個金額。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"12 34","currency":"HKD"}"#)?
            .amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"60 70","currency":"HKD"}"#)?
            .amountMinor)
        // 空格／撇號千分位照收。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1 234.50","currency":"HKD"}"#)?
            .amountMinor, 123_450)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1'234.50","currency":"HKD"}"#)?
            .amountMinor, 123_450)
    }

    func testGeminiDirectionAndCurrencyFuzz3() {
        // 退稅行先過 income tax 支出講法（同語音一致）。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"稅局","amount":5000,"direction":"income tax refund"}"#)?
            .direction, .income)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":60,"direction":"credit"}"#)?
            .direction, .income)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":60,"direction":"debit"}"#)?
            .direction, .expense)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":500,"direction":"refunds not accepted"}"#)?
            .direction, .expense)
        // CA$ 唔好當澳元，amount 標記推斷 NZ$。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":350,"currency":"CA$"}"#)?
            .currencyCode, "CAD")
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"NZ$350"}"#)?.currencyCode, "NZD")
        // Unknown Merchant 變體當冇商戶。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"Unknown Merchant","amount":88}"#)?.merchant, "")
    }

    func testGeminiDateFormatsFuzz3() {
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
        formatter.dateFormat = "MM/dd/yyyy"
        let usText = formatter.string(from: now)
        XCTAssertNotNil(GeminiReceiptParser.parse(
            "{\"merchant\":\"x\",\"amount\":42,\"date\":\"\(usText)\"}")?.date)
        formatter.dateFormat = "dd MMM yyyy"
        let namedText = formatter.string(from: now)
        XCTAssertNotNil(GeminiReceiptParser.parse(
            "{\"merchant\":\"x\",\"amount\":42,\"date\":\"\(namedText)\"}")?.date)
    }

    // MARK: - 金額欄／分拆／編輯器

    func testAmountFieldCurrencyMarkerAndApostrophe() {
        // 撇號千分位以前只食頭段變 $1。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("1'234.50", currencyCode: "HKD"),
            123_450)
        // 標記同欄位幣別相符照收，唔相符拒絕唔靜靜雞當港幣。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("HK$60", currencyCode: "HKD"),
            6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60 HKD", currencyCode: "HKD"),
            6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("US$60", currencyCode: "USD"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("US$60", currencyCode: "HKD"))
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("¥1200", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("¥1200", currencyCode: "JPY"),
            1200)
        // 分隔符垃圾唔好食頭一段。
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60~70", currencyCode: "HKD"))
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("(60)", currencyCode: "HKD"))
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("1'23", currencyCode: "HKD"))
        // 中文寫法照舊。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60蚊", currencyCode: "HKD"),
            6000)
    }

    func testSplitNamesAndTagSeparators() {
        XCTAssertEqual(
            SplitCalculator.parseSplitNames("阿媽 & 阿爸"),
            ["阿媽", "阿爸"])
        XCTAssertEqual(
            SplitCalculator.parseSplitNames("阿媽|阿爸・阿妹"),
            ["阿媽", "阿爸", "阿妹"])
        XCTAssertEqual(
            TagStore.normalizedTags(from: "旅行/日本|美食・工作"),
            ["旅行", "日本", "美食", "工作"])
    }

    func testSanitizedInheritedNoteMarkerTail() {
        // 標記帶冒號尾巴成段丟，唔好剩「：日期」做備註。
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote(
                "買餸・已退款配對：2026-12-10"),
            "買餸")
        XCTAssertEqual(
            SplitCalculator.sanitizedInheritedNote("買餸；定期交易自動產生"),
            "買餸")
    }

    func testParseDestinationVariants() {
        let simplified = TransactionEditorView.parseDestination(
            from: "  转入：现金・備註")
        XCTAssertEqual(simplified.destination, "现金")
        XCTAssertEqual(simplified.note, "備註")
        let longForm = TransactionEditorView.parseDestination(
            from: "轉入戶口：銀行；備註")
        XCTAssertEqual(longForm.destination, "銀行")
        XCTAssertEqual(longForm.note, "備註")
        let plain = TransactionEditorView.parseDestination(from: "普通備註")
        XCTAssertEqual(plain.destination, "")
        XCTAssertEqual(plain.note, "普通備註")
    }
}
