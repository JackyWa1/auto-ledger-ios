import XCTest
@testable import AutoLedgerHK

/// Overnight round2 audit：CurrencyMinorUnits 唯一定義要去到
/// 所有 app-target 除數位（CSV 匯入／匯出、SplitCalculator、
/// 訂閱草稿、Gemini 收據解析），唔再淨認 JPY／KRW——
/// VND／IDR 零小數、KWD／BHD／OMR 三小數，之前呢啲路徑
/// 會差 10–100 倍。Widget／Watch 嘅 minimal copy 冇 unit
/// test target，靠同 app 定義逐字對照（見各檔註解）。
final class OvernightRound2CurrencyDivisorTests: XCTestCase {

    // MARK: - SplitCalculator

    func testSplitCalculatorFractionDigitsFollowCurrencyMinorUnits() {
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "VND"), 0)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "idr"), 0)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "KWD"), 3)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "BHD"), 3)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "OMR"), 3)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "JPY"), 0)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "HKD"), 2)
    }

    func testSplitCalculatorParseAndAmountTextZeroAndThreeDecimals() {
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("100,000", currencyCode: "VND"),
            100_000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("10.125", currencyCode: "KWD"),
            10_125)
        XCTAssertEqual(
            SplitCalculator.amountText(amountMinor: 100_000, currencyCode: "VND"),
            "100000")
        XCTAssertEqual(
            SplitCalculator.amountText(amountMinor: 10_005, currencyCode: "KWD"),
            "10.005")
        XCTAssertEqual(
            SplitCalculator.amountText(amountMinor: 10_050, currencyCode: "KWD"),
            "10.050")
        // 來回轉換等值（以前 KWD amountText 用 %100，讀返差 10 倍）。
        for (minor, code) in [(100_000, "VND"), (10_005, "KWD"),
                              (1_234, "BHD"), (45_000, "KRW"),
                              (12_345, "HKD")] {
            let text = SplitCalculator.amountText(
                amountMinor: minor, currencyCode: code)
            XCTAssertEqual(
                SplitCalculator.parseAmountMinor(text, currencyCode: code),
                minor, "\(code) \(text)")
        }
    }

    func testSplitCalculatorChineseAmountScalesByExponent() {
        // parseChineseAmount 回兩位小數 minor：零位除 100、三位乘 10。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("三百五", currencyCode: "VND"), 350)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("三百五", currencyCode: "KWD"),
            350_000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("三百五", currencyCode: "HKD"),
            35_000)
    }

    func testSplitCalculatorConvertedAmountTextAcrossExponents() {
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "100.50", from: "HKD", to: "KWD"), "100.500")
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "100.500", from: "KWD", to: "HKD"), "100.50")
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "100.500", from: "KWD", to: "JPY"), "101")
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "100", from: "JPY", to: "KWD"), "100.000")
        // 既有 0↔2 行為不變。
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "100.50", from: "HKD", to: "JPY"), "101")
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "100", from: "JPY", to: "HKD"), "100.00")
    }

    // MARK: - CSV 匯入／匯出

    func testCSVImportMinorUnitsZeroAndThreeDecimals() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("100,000", currencyCode: "VND"),
            100_000)
        // 匯出零小數貨幣出「100000.00」，匯入要讀返 100000。
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("100000.00", currencyCode: "VND"),
            100_000)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("10.005", currencyCode: "KWD"),
            10_005)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("KWD10.005", currencyCode: "KWD"),
            10_005)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("VND100000", currencyCode: "VND"),
            100_000)
    }

    func testCSVExportFormatMinorThreeDecimals() {
        XCTAssertEqual(CSVExporter.formatMinor(10_005, divisor: 1000), "10.005")
        XCTAssertEqual(CSVExporter.formatMinor(10_050, divisor: 1000), "10.050")
        XCTAssertEqual(CSVExporter.formatMinor(5, divisor: 1000), "0.005")
        XCTAssertEqual(CSVExporter.formatMinor(-5, divisor: 1000), "-0.005")
        // 既有格式不變：divisor 1 出兩位小數、100 出兩位。
        XCTAssertEqual(CSVExporter.formatMinor(100_000, divisor: 1), "100000.00")
        XCTAssertEqual(CSVExporter.formatMinor(12_800, divisor: 100), "128.00")
    }

    // MARK: - 訂閱草稿

    func testSubscriptionDraftFromRuleZeroAndThreeDecimals() {
        let vndRule = RecurringRule(
            merchant: "河內服務", amountMinor: 100_000, currencyCode: "VND")
        let vndDraft = SubscriptionRuleDraft(rule: vndRule)
        XCTAssertEqual(vndDraft.amountText, "100000")
        XCTAssertEqual(vndDraft.amountMinor, 100_000)

        let kwdRule = RecurringRule(
            merchant: "科威特服務", amountMinor: 10_500, currencyCode: "KWD")
        let kwdDraft = SubscriptionRuleDraft(rule: kwdRule)
        XCTAssertEqual(kwdDraft.amountText, "10.500")
        XCTAssertEqual(kwdDraft.amountMinor, 10_500)

        // 整數金額剝走小數尾，維持既有欄格式。
        let kwdWhole = RecurringRule(
            merchant: "科威特服務", amountMinor: 10_000, currencyCode: "KWD")
        XCTAssertEqual(SubscriptionRuleDraft(rule: kwdWhole).amountText, "10")
    }

    // MARK: - Gemini 收據解析

    func testGeminiReceiptAmountZeroAndThreeDecimals() {
        // 三位小數：數字同字串路徑都要入到 10125 minor。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":10.125,"currency":"KWD"}"#)?.amountMinor,
            10_125)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"10.125","currency":"KWD"}"#)?.amountMinor,
            10_125)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":100000,"currency":"VND"}"#)?.amountMinor,
            100_000)
        // 零小數貨幣有非零小數：唔好四捨五入入帳。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"100000.50","currency":"VND"}"#)?.amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":100000.5,"currency":"VND"}"#)?.amountMinor)
        // 放寬 plain regex 到三位之後，HKD 三位小數仍然拒絕。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"59.005","currency":"HKD"}"#)?.amountMinor)
    }
}
