import XCTest
@testable import AutoLedgerHK

/// Overnight round74 — AI／localAI fuzz3（本地，未 push）。
/// 冇真 Gemini call：全部係本機純邏輯（numbersMatch／
/// parseSuggestion／消毒／摘要／LocalAI 正規化）。
final class OvernightRound74AILocalFuzz3Tests: XCTestCase {

    private let local = "今個月支出 HKD 500，收入 HKD 250，預算用咗 50%，共 5 筆，餘額 0"

    // MARK: numbersMatch 貨幣符號／別名

    func testCurrencySymbolsAndAliasesRejected() {
        for bad in ["使咗 €500", "使咗 £500", "使咗 500 yen",
                    "使咗 500日幣", "使咗 500 ringgit"] {
            XCTAssertFalse(
                AIChatView.numbersMatch(aiText: bad, localAnswer: local), bad)
        }
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "使咗 €500", localAnswer: "支出 €500"))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "今個月支出 HKD 500，共 5 筆", localAnswer: local))
    }

    // MARK: numbersMatch 算式／拆數字／量級縮寫

    func testArithmeticAndSplitDigitsRejected() {
        for bad in ["合共 250+250", "合共 250*2", "合共 1000÷2",
                    "比例 1⁄2", "使咗 5 0 0", "使咗 5.0.0",
                    "使咗 500·50", "使咗 5m", "使咗 5bn",
                    "結餘 [500]", "使咗 500 DR", "使咗 5OO",
                    "使咗 2x250"] {
            XCTAssertFalse(
                AIChatView.numbersMatch(aiText: bad, localAnswer: local), bad)
        }
    }

    // MARK: numbersMatch 毛／拼寫／羅馬／連字號負號／p.c.

    func testMoreAmountWritingsRejected() {
        for bad in ["使咗五毛", "使咗 5毛", "使咗 five zero zero",
                    "使咗 a fiver", "使咗 D dollars",
                    "使咗 \u{2011}500"] {
            XCTAssertFalse(
                AIChatView.numbersMatch(aiText: bad, localAnswer: local), bad)
        }
        // p.c. 係百分比，唔可以同金額互換。
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: "用咗 50 p.c.", localAnswer: "支出 HKD 50"))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "預算用咗 50%", localAnswer: local))
    }

    func testNumbersMatchScalarCap() {
        let stacked = String(
            repeating: "a\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}"
                + "\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}",
            count: 2000)
        XCTAssertFalse(AIChatView.numbersMatch(
            aiText: stacked, localAnswer: local))
    }

    // MARK: parseSuggestion 否定／不確定／別名

    func testParseSuggestionNegationVariants() {
        for bad in ["並非餐飲", "唔屬交通", "與餐飲無關", "唔推薦購物",
                    "切勿揀美容", "不适合餐飲", "唔肯定，餐飲",
                    "未知，餐飲", "non-dining", "no dining"] {
            XCTAssertNil(AICategorySuggester.parseSuggestion(bad), bad)
        }
    }

    func testParseSuggestionAliases() {
        XCTAssertEqual(AICategorySuggester.parseSuggestion("餐饮"), .dining)
        XCTAssertEqual(AICategorySuggester.parseSuggestion("购物"), .shopping)
        XCTAssertEqual(AICategorySuggester.parseSuggestion("Dining"), .dining)
        XCTAssertEqual(
            AICategorySuggester.parseSuggestion("transportation"), .transport)
        XCTAssertEqual(AICategorySuggester.parseSuggestion("餐飲？"), .dining)
        XCTAssertNil(AICategorySuggester.parseSuggestion("餐飲同交通"))
    }

    // MARK: 商戶消毒

    func testSanitizedMerchantSpacesAndNFC() {
        XCTAssertEqual(
            AICategorySuggester.sanitizedMerchant("ABC\u{00A0}\u{2003}DEF"),
            "ABC DEF")
        XCTAssertEqual(
            AICategorySuggester.sanitizedMerchant("Cafe\u{0301}"),
            AICategorySuggester.sanitizedMerchant("Café"))
        XCTAssertEqual(
            AICategorySuggester.sanitizedMerchant("『ABC』\"DEF\""), "ABCDEF")
    }

    // MARK: 摘要名稱／卡日數

    func testSummaryNameUnicodeSpacesAndDaysClamp() {
        XCTAssertEqual(
            AISummaryContextBuilder.sanitizedName("卡\u{2003}\u{205F}名"),
            "卡 名")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let reference = Date(timeIntervalSince1970: 1_765_000_000)
        let summary = AISummaryContextBuilder.build(
            entries: [],
            cards: [AISummaryCard(
                name: "卡", balanceMinor: 10000, dueDate: reference,
                daysUntilDue: Int.max, isPaid: false)],
            reference: reference, calendar: calendar, isEnglish: false,
            amountText: { String($0) })
        XCTAssertTrue(summary.contains("3650"), summary)
        XCTAssertFalse(summary.contains("9223372036854775807"), summary)
    }

    // MARK: LocalAI 正規化／簡體記帳意圖

    func testLocalAINormalizedQuery() {
        XCTAssertEqual(
            LocalAIAnswer.normalizedQuery("今\u{200B}個月使咗幾多"),
            "今個月使咗幾多")
        XCTAssertEqual(
            LocalAIAnswer.normalizedQuery("ＨＯＷ ＭＵＣＨ"), "how much")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "今\u{200B}個月使咗幾多"))
    }

    func testSimplifiedLedgerQuestions() {
        for question in ["这个月花了多少钱", "余额多少",
                         "有几多待确认", "信用卡欠了多少"] {
            XCTAssertTrue(
                LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        XCTAssertFalse(LocalAIAnswer.isLedgerQuestion(
            question: "今日天氣點樣"))
    }
}
