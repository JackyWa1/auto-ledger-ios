import XCTest
@testable import AutoLedgerHK

/// Round5：KRW／THB 一致性 + View 金額輸入 inf／超大貼上唔 crash。
/// KRW 零小數位（minor = 韓元本身），THB 兩位小數（minor = satang）。
final class Round5CurrencyAmountTests: XCTestCase {

    // MARK: - SplitCalculator.parseAmountMinor（各 View 統一入口）

    func testParseAmountMinorKRWZeroDecimal() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("45000", currencyCode: "KRW"), 45000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("45,000", currencyCode: "KRW"), 45000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(" 1200 ", currencyCode: "krw"), 1200)
    }

    func testParseAmountMinorTHBTwoDecimals() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("850.00", currencyCode: "THB"), 85000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("850.5", currencyCode: "THB"), 85050)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1,200", currencyCode: "THB"), 120000)
    }

    func testParseAmountMinorRejectsInfAndHuge() {
        XCTAssertNil(SplitCalculator.parseAmountMinor("inf", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("-inf", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("nan", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("1e30", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("999999999999999999999", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor(String(repeating: "9", count: 400), currencyCode: "KRW"))
    }

    func testAmountTextKRWTHB() {
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 45000, currencyCode: "KRW"), "45000")
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 85000, currencyCode: "THB"), "850.00")
        // 來回轉換唔變值
        for (minor, code) in [(45000, "KRW"), (85000, "THB"), (1200, "JPY"), (123450, "HKD")] {
            let text = SplitCalculator.amountText(amountMinor: minor, currencyCode: code)
            XCTAssertEqual(SplitCalculator.parseAmountMinor(text, currencyCode: code), minor)
        }
    }

    // MARK: - Ching CSV minorUnits

    func testCSVMinorUnitsKRWTHB() {
        XCTAssertEqual(ChingCSVImporter.minorUnits("45000", currencyCode: "KRW"), 45000)
        XCTAssertEqual(ChingCSVImporter.minorUnits("45,000", currencyCode: "krw"), 45000)
        XCTAssertEqual(ChingCSVImporter.minorUnits("850.00", currencyCode: "THB"), 85000)
        XCTAssertNil(ChingCSVImporter.minorUnits("inf", currencyCode: "HKD"))
        XCTAssertNil(ChingCSVImporter.minorUnits(String(repeating: "9", count: 100), currencyCode: "HKD"))
    }

    func testCSVParseKRWTHBRows() {
        let csv = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-10-24 12:00,expense,45000,KRW,247.50,餐飲,信用卡,,,,,,,首爾餐廳
        2026-10-25 12:00,expense,850.00,THB,195.50,餐飲,信用卡,,,,,,,曼谷餐廳
        """
        let rows = ChingCSVImporter.parse(text: csv)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.currencyCode == "KRW" }?.amountMinor, 45000)
        XCTAssertEqual(rows.first { $0.currencyCode == "THB" }?.amountMinor, 85000)
    }

    // MARK: - Gemini 收據解析（ImageCaptureViews）

    func testGeminiReceiptKRWTHB() {
        let krw = GeminiReceiptParser.parse(#"{"merchant":"首爾餐廳","amount":45000,"currency":"KRW"}"#)
        XCTAssertEqual(krw?.currencyCode, "KRW")
        XCTAssertEqual(krw?.amountMinor, 45000)

        let krwName = GeminiReceiptParser.parse(#"{"merchant":"首爾餐廳","amount":"45,000","currency":"韓元"}"#)
        XCTAssertEqual(krwName?.currencyCode, "KRW")
        XCTAssertEqual(krwName?.amountMinor, 45000)

        let thb = GeminiReceiptParser.parse(#"{"merchant":"曼谷餐廳","amount":850.00,"currency":"THB"}"#)
        XCTAssertEqual(thb?.currencyCode, "THB")
        XCTAssertEqual(thb?.amountMinor, 85000)

        let thbSymbol = GeminiReceiptParser.parse(#"{"merchant":"曼谷餐廳","amount":"850.00","currency":"฿"}"#)
        XCTAssertEqual(thbSymbol?.currencyCode, "THB")
        XCTAssertEqual(thbSymbol?.amountMinor, 85000)
    }

    func testGeminiReceiptHugeAmountDoesNotCrash() {
        let huge = GeminiReceiptParser.parse(#"{"merchant":"x","amount":1e30,"currency":"HKD"}"#)
        XCTAssertNil(huge?.amountMinor)
        let hugeText = GeminiReceiptParser.parse(#"{"merchant":"x","amount":"999999999999999999999","currency":"KRW"}"#)
        XCTAssertNil(hugeText?.amountMinor)
    }

    // MARK: - 訂閱草稿（SubscriptionRadarViews）

    func testSubscriptionDraftKRWTHB() {
        var draft = SubscriptionRuleDraft(name: "首爾服務", amountText: "45000", currencyCode: "KRW")
        XCTAssertEqual(draft.amountMinor, 45000)
        draft.amountText = "45,000"
        XCTAssertEqual(draft.amountMinor, 45000)
        draft.currencyCode = "THB"
        draft.amountText = "850.00"
        XCTAssertEqual(draft.amountMinor, 85000)
    }

    func testSubscriptionDraftRejectsInfAndHuge() {
        var draft = SubscriptionRuleDraft(name: "x", amountText: "inf", currencyCode: "HKD")
        XCTAssertNil(draft.amountMinor)
        XCTAssertFalse(draft.isValid)
        draft.amountText = String(repeating: "9", count: 100)
        XCTAssertNil(draft.amountMinor)
    }

    func testSubscriptionDraftFromRuleKRWTHB() {
        let krwRule = RecurringRule(merchant: "首爾服務", amountMinor: 45000, currencyCode: "KRW")
        let krwDraft = SubscriptionRuleDraft(rule: krwRule)
        XCTAssertEqual(krwDraft.amountText, "45000")
        XCTAssertEqual(krwDraft.amountMinor, 45000)

        let thbRule = RecurringRule(merchant: "曼谷服務", amountMinor: 85050, currencyCode: "THB")
        let thbDraft = SubscriptionRuleDraft(rule: thbRule)
        XCTAssertEqual(thbDraft.amountText, "850.50")
        XCTAssertEqual(thbDraft.amountMinor, 85050)
    }
}
