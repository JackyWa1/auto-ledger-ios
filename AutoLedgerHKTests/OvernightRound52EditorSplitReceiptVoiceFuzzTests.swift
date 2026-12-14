import XCTest
@testable import AutoLedgerHK

/// Overnight round52：editor／split／receipt／voice fuzz2。
/// Round39 之後再攻邊界：語音長英文金額截斷／文法、千分位、
/// 退稅方向；收據 non-refundable 退款誤判、空格百分比、
/// 三位小數貨幣、日期後置到期標籤、空格營業時間；金額欄
/// 空格千分位同數字垃圾；不可見字元商戶／標籤／AA 名；
/// Gemini 金額標記夾中間、科學記數法小數、壞收據相清洗。
final class OvernightRound52EditorSplitReceiptVoiceFuzzTests: XCTestCase {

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

    func testVoiceDirectionFuzz2() {
        // 退稅係真收入，唔好俾 income tax 支出講法搶走。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "income tax refund five thousand dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "退稅五千蚊"), .income)
        // 含 refund／salary 字眼嘅支出講法變體。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "non refundable deposit five hundred dollars"),
            .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "no-refund booking two hundred dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "refundable deposit one thousand dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "salary deduction three hundred dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "扣糧三百蚊"), .expense)
        // 轉俾／過數俾都係轉賬。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "轉俾阿媽一千蚊"), .transfer)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "過數俾阿爸五百蚊"), .transfer)
    }

    // MARK: - 語音英文金額

    func testVoiceLongEnglishAmountNotTruncated() {
        // 以前最多掃 6 個數字詞，截剩尾段變 $1,456。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "rent one hundred twenty three thousand "
                    + "four hundred fifty six dollars"),
            12_345_600)
        // 仙位六個詞以前掃唔到 cents 單位。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "coffee twelve dollars "
                    + "one hundred and twenty three cents"),
            1323)
    }

    func testVoiceEnglishNumberGrammar() {
        // 辨識重複／聽錯嘅序列唔好靜靜雞加埋入錯數。
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch twenty twenty dollars"))
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch one one dollars"))
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch hundred hundred dollars"))
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch thousand thousand dollars"))
        // 合法講法照舊。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "lunch one hundred and twenty dollars"), 12_000)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "lunch eleven hundred dollars"), 110_000)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "lunch a hundred dollars"), 10_000)
    }

    func testVoiceArabicGroupingAndDecimalGuard() {
        // 千分位以前只食尾段。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "rent 1,234 dollars"),
            123_400)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "rent 1,234.50 dollars"),
            123_450)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "candy 1,234 cents"), 1234)
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "rent 1,234 dollars", fallback: "Voice entry"),
            "rent")
        // 三位小數／壞分組唔好食尾段變大數。
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch 12.345 dollars"))
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch 12,34 dollars"))
    }

    func testVoiceMerchantInvisibleFallback() {
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "\u{200B}\u{200B} sixty dollars",
                fallback: "Voice entry"),
            "Voice entry")
    }

    // MARK: - 收據 OCR

    func testReceiptNonRefundableNotRefund() {
        let deposit = ReceiptOCRTextParser.extractAmount(
            from: "酒店\n按金 non-refundable\n總計 HK$500.00")
        XCTAssertEqual(deposit?.token, "500.00")
        XCTAssertEqual(deposit?.isRefund, false)
        let sameLine = ReceiptOCRTextParser.extractAmount(
            from: "酒店\n總計 HK$500.00 non-refundable deposit")
        XCTAssertEqual(sameLine?.isRefund, false)
        // 真退款照舊。
        let refund = ReceiptOCRTextParser.extractAmount(
            from: "百佳\n退款總額 HK$59.00")
        XCTAssertEqual(refund?.isRefund, true)
    }

    func testReceiptPercentWithSpaceAndThreeDecimalCurrency() {
        XCTAssertNil(ReceiptOCRTextParser.extractAmount(
            from: "商店\n全場 10.00 % OFF"))
        // KWD 三位小數以前成筆抽唔到。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "Shop\nTOTAL KWD 12.345", currencyCode: "KWD")?.token,
            "12.345")
    }

    func testReceiptDateTrailingExpiryAndDigitBoundary() {
        let now = date(2026, 12, 13)
        // 到期標籤喺日期後面都要跳過，拎後面真交易日。
        let trailing = ReceiptOCRTextParser.extractDate(
            from: "2026-12-20 到期\n交易日期 2026-12-10\n總計 HK$100",
            now: now)
        XCTAssertEqual(
            trailing.map { calendar.component(.day, from: $0) }, 10)
        // 編號黐住數字唔係日期。
        XCTAssertNil(ReceiptOCRTextParser.extractDate(
            from: "編號 12026-12-10\n總計 HK$100", now: now))
        XCTAssertNil(ReceiptOCRTextParser.extractDate(
            from: "編號 2026-12-105\n總計 HK$100", now: now))
    }

    func testReceiptOpeningHoursWithSpaces() {
        let now = date(2026, 12, 13)
        // 空格版營業時間範圍以前拎收工時間做交易時間。
        let opening = ReceiptOCRTextParser.extractDate(
            from: "營業時間 09:00 - 22:00\n2026-12-10\n總計 HK$42",
            now: now)
        XCTAssertEqual(
            opening.map { calendar.component(.hour, from: $0) }, 12)
    }

    // MARK: - Gemini 收據草稿

    func testGeminiAmountMarkerInMiddleRejected() {
        // 標記夾喺數字中間以前剝走變另一個金額。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"12USD34","currency":"USD"}"#)?
            .amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1元2","currency":"HKD"}"#)?
            .amountMinor)
        // 頭尾標記、負號喺標記前後照收。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"HK$1,234.50 HKD"}"#)?.amountMinor,
            123_450)
        let refund = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"-HK$59.00"}"#)
        XCTAssertEqual(refund?.amountMinor, 5900)
        XCTAssertEqual(refund?.direction, .income)
        let bracket = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"(HK$59.00)"}"#)
        XCTAssertEqual(bracket?.amountMinor, 5900)
        XCTAssertEqual(bracket?.direction, .income)
    }

    func testGeminiScientificAmountFractionGuard() {
        // 科學記數法以前繞過小數位檢查四捨五入。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"5.9005e1","currency":"HKD"}"#)?
            .amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":5.9005e1,"currency":"HKD"}"#)?
            .amountMinor)
        // 換算啱啱整數照收。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"5.9e1","currency":"HKD"}"#)?
            .amountMinor, 5900)
    }

    func testGeminiDirectionAndInvisibleMerchant() {
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"酒店","amount":500,"direction":"non-refundable deposit"}"#)?
            .direction, .expense)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"稅局","amount":5000,"direction":"income tax"}"#)?
            .direction, .expense)
        // 淨不可見字元商戶當冇商戶。
        XCTAssertEqual(GeminiReceiptParser.parse(
            "{\"merchant\":\"\\u200b\\u200b\",\"amount\":88}")?.merchant, "")
    }

    // MARK: - 金額欄／分拆／編輯器

    func testAmountFieldSpaceGroupingAndGarbage() {
        // 空格千分位以前只食頭段變 $1。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("1 234.50", currencyCode: "HKD"),
            123_450)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("1 234,50", currencyCode: "HKD"),
            123_450)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "12\u{00A0}345.00", currencyCode: "HKD"),
            1_234_500)
        // 數字垃圾唔好食頭一段。
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "12 34", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "1_234", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "12/34", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "60 lunch", currencyCode: "HKD"))
        // 中文單位寫法照舊。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60 蚊", currencyCode: "HKD"),
            6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("三百五", currencyCode: "HKD"),
            35_000)
    }

    func testSplitInvisibleMerchantAndNames() {
        let parts = [
            SplitCalculator.Part(
                merchant: "\u{200B}", category: .dining, amountMinor: 5000),
            SplitCalculator.Part(
                merchant: "乙", category: .dining, amountMinor: 5000)
        ]
        XCTAssertNotNil(SplitCalculator.validationError(
            totalMinor: 10_000, parts: parts, currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseSplitNames("阿媽、\u{200B}、阿爸"),
            ["阿媽", "阿爸"])
    }

    func testTagInvisibleOnlyDropped() {
        XCTAssertEqual(TagStore.cleanedTag("\u{200B}\u{FEFF}"), "")
        XCTAssertEqual(
            TagStore.cleanedTags(["旅行", "\u{200B}", "工作"]),
            ["旅行", "工作"])
        // 有實質內容照保留。
        XCTAssertEqual(TagStore.cleanedTag(" 旅行 "), "旅行")
    }

    func testSanitizedReceiptDataDropsCorrupt() {
        XCTAssertNil(ReceiptStore.sanitizedReceiptData(nil))
        XCTAssertNil(ReceiptStore.sanitizedReceiptData(Data()))
        XCTAssertNil(ReceiptStore.sanitizedReceiptData(
            Data([0x00, 0x01, 0x02, 0x03])))
    }
}
