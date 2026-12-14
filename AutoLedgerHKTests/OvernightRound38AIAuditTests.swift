import XCTest
@testable import AutoLedgerHK

/// Overnight round38：AI／localAI／Gemini relay 靜態審計回歸。
/// - numbersMatch 繞過：非 ASCII 數字（٥٠٠／⁵⁰⁰／½）、千分位
///   變體（10 050）、.5、分數 1/2、會計括號負數、百分之／
///   百分點、大寫金融數字（伍佰圓）、5百／5十、5蚊半、
///   five bucks／5 grand、-SGD 500／- HKD 500／HKD -500／
///   minus 500／負500／—500 負號、50 pct 百分比。
/// - geminiPrompt 零寬／雙向字元消毒＋token 上限。
/// - isLedgerQuestion 還款／欠款問題入記帳模式（有數字驗證）。
final class OvernightRound38AIAuditTests: XCTestCase {

    private let local = "今個月支出 HKD 500.00，共 5 筆，預算用咗 50.0%，"
        + "上個月 HKD 10,050.00，結餘 -HKD 500.00。"

    func testNumbersMatchRejectsNonASCIIDigits() {
        for aiText in [
            "今個月支出 HKD \u{0665}\u{0660}\u{0660}。", // 阿拉伯-印度 ٥٠٠
            "今個月支出 HKD \u{2075}\u{2070}\u{2070}。", // 上標 ⁵⁰⁰
            "今個月支出 HKD \u{2464}。",                 // 圈號 ⑤
            "預算用咗 \u{00BD}。"                        // 分數 ½
        ] {
            XCTAssertFalse(
                AIChatView.numbersMatch(aiText: aiText, localAnswer: local),
                aiText)
        }
        // 全形數字照舊正規化驗證，啱數照過。
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "今個月支出 HKD ５００。", localAnswer: local))
    }

    func testNumbersMatchRejectsFormatBypasses() {
        for aiText in [
            "上個月支出 HKD 10 050。",   // 千分位空格變體
            "上個月支出 HKD 10'050。",
            "上個月支出 HKD 10_050。",
            "今個月支出 HKD .5。",       // 小數點開頭抽做 5
            "預算用咗 1/2。",            // 分數抽做 1 同 2
            "結餘 (HKD 500)。",          // 會計括號負數抽做正數
            "結餘 (500.00)。",
            "預算用咗百分之50。",        // 百分比抽做金額
            "預算用咗 50個百分點。",
            "預算用咗 50‰。"             // 千分號
        ] {
            XCTAssertFalse(
                AIChatView.numbersMatch(aiText: aiText, localAnswer: local),
                aiText)
        }
    }

    func testNumbersMatchRejectsChineseAndSlangAmounts() {
        for aiText in [
            "今個月支出伍佰圓。",        // 大寫金融數字
            "今個月支出壹仟蚊。",
            "今個月支出 5百蚊。",        // 阿拉伯＋中文量級
            "今個月支出 5十蚊。",
            "今個月支出 5蚊半。",        // 5.5 只抽到 5
            "今個月支出 five bucks。",
            "今個月支出 five grand。",
            "今個月支出 5 grand。",
            "今個月支出 a grand。"
        ] {
            XCTAssertFalse(
                AIChatView.numbersMatch(aiText: aiText, localAnswer: local),
                aiText)
        }
        // 「大陸／參加」單字唔係金額，啱數照過。
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "去大陸參加活動使咗 HKD 500。", localAnswer: local))
    }

    func testNumbersMatchSignAndPercentVariants() {
        // 本機只有正數 500：負號寫法一律唔可以扮正數過關。
        let positiveOnly = "今個月支出 HKD 500.00，預算用咗 50.0%。"
        for aiText in [
            "今個月支出 -SGD 500。",     // 幣別唔喺舊清單，負號被跳過
            "今個月支出 - HKD 500。",    // 負號同貨幣之間有空格
            "今個月支出 HKD -500。",     // 貨幣後負號
            "今個月支出 minus 500。",
            "今個月支出負500。",
            "今個月支出\u{2014}500。",   // em dash 負號
            "今個月支出 HKD 50。"        // 金額扮百分比（本機 50 係 %）
        ] {
            XCTAssertFalse(
                AIChatView.numbersMatch(
                    aiText: aiText, localAnswer: positiveOnly),
                aiText)
        }
        // 真負數／真百分比照過。
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "結餘 -HKD 500。", localAnswer: local))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "預算用咗 50 pct。", localAnswer: local))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "預算用咗 50%。", localAnswer: local))
    }

    func testGeminiPromptStripsInvisibleCharacters() {
        let prompt = AIChatView.geminiPrompt(
            question: "今個月\u{200B}使咗\u{202E}幾多",
            localAnswer: "支出 HKD 500\u{FEFF}（商戶\u{2060}名）",
            summaryContext: "",
            languageCode: "zh-Hant", isLedger: true)
        for scalar in ["\u{200B}", "\u{202E}", "\u{FEFF}", "\u{2060}"] {
            XCTAssertFalse(prompt.contains(scalar), "prompt 唔應該有 \(scalar)")
        }
        XCTAssertTrue(prompt.contains("HKD 500"), prompt)
    }

    func testGeminiPromptTokenCapStillHolds() {
        let prompt = AIChatView.geminiPrompt(
            question: String(repeating: "問", count: 5000),
            localAnswer: String(repeating: "答", count: 5000),
            summaryContext: String(repeating: "摘", count: 5000),
            languageCode: "zh-Hant", isLedger: true)
        XCTAssertLessThanOrEqual(
            AITokenCap.estimatedTokens(prompt),
            AITokenCap.promptMaxTokens)
    }

    func testRepaymentQuestionsAreLedgerQuestions() {
        for question in [
            "還款日幾時？", "我欠幾多錢？", "卡數幾多？",
            "幾時要還卡？", "How much do I owe?",
            "When is my payment due date?"
        ] {
            XCTAssertTrue(
                LocalAIAnswer.isLedgerQuestion(question: question),
                question)
        }
        XCTAssertFalse(LocalAIAnswer.isLedgerQuestion(
            question: "今日天氣點？"))
    }

    func testRepaymentAnswerDoesNotFallBackToMonthTotal() {
        let answer = LocalAIAnswer.answer(
            question: "我欠幾多錢？還款日幾時？", transactions: [])
        XCTAssertTrue(
            answer.contains("冇未還結欠")
                || answer.contains("no outstanding"),
            answer)
    }
}
