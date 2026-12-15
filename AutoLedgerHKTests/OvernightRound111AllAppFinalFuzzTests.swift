import XCTest
@testable import AutoLedgerHK

/// Overnight round111 — all-app final fuzz（本地，未 push）。
/// r102–107 之後剩餘角度：收據口語貨幣名、語音「五文」、
/// 統計柱 T／P 級、CSV 蚊／文／仙／毫尾、編輯器文／仙／
/// 毫單位、AI 不等式／範圍／倍數英文寫法、本機意圖
/// 上上個月／前個星期／前年、恆生異體字身份。
/// Widget／Watch budgetLeft overflow 喺 harness 驗
/// （唔喺 app test target）。冇真 Gemini call。
final class OvernightRound111AllAppFinalFuzzTests: XCTestCase {

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        return calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
    }

    private func txn(_ createdAt: Date, amountMinor: Int)
        -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense,
            merchant: "麥當勞", category: .dining,
            fingerprint: UUID().uuidString, source: .manual,
            status: .confirmed, accountName: "現金")
    }

    // MARK: Capture 收據貨幣／語音文

    func testReceiptSlangCurrencyNames() {
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500美紙"), "USD")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500坡紙"), "SGD")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500港紙"), "HKD")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500令吉"), "MYR")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500瑞士法郎"), "CHF")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500紐元"), "NZD")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500加幣"), "CAD")
    }

    func testVoiceManUnitAmountAndMerchant() {
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "食飯五文"), 500)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "食飯六十文"), 6000)
        // 「三文治」嘅文唔係金額單位，唔可以抽做三蚊。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "三文治五文"), 500)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "文化中心使咗六十文"), 6000)
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "食飯五文", fallback: "其他"), "食飯")
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "食飯60文", fallback: "其他"), "食飯")
    }

    // MARK: Stats 柱頂 T／P 級

    func testCompactAmountTrillionQuadrillionTiers() {
        XCTAssertEqual(StatsChartMath.compactAmount(
            totalMinor: 100_000_000_000_000,
            displayCurrency: "HKD"), "$1T")
        XCTAssertEqual(StatsChartMath.compactAmount(
            totalMinor: 100_000_000_000_000_000,
            displayCurrency: "HKD"), "$1P")
        XCTAssertEqual(StatsChartMath.compactAmount(
            totalMinor: -100_000_000_000_000,
            displayCurrency: "HKD"), "-$1T")
        // 既有級別不變。
        XCTAssertEqual(StatsChartMath.compactAmount(
            totalMinor: 150_000_000,
            displayCurrency: "HKD"), "$1.5M")
    }

    // MARK: Backup／CSV 蚊文仙毫

    func testCSVManCentUnits() {
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128蚊", currencyCode: "HKD"), 12800)
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128文", currencyCode: "HKD"), 12800)
        XCTAssertNil(ChingCSVImporter.minorUnits(
            "128蚊", currencyCode: "USD"))
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128仙", currencyCode: "HKD"), 128)
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128毫", currencyCode: "HKD"), 1280)
        XCTAssertNil(ChingCSVImporter.minorUnits(
            "128仙", currencyCode: "USD"))
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128圓", currencyCode: "HKD"), 12800)
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128元", currencyCode: "MOP"), 12800)
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128.50", currencyCode: "HKD"), 12850)
    }

    // MARK: Editor 文／仙／毫

    func testEditorManCentUnits() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "五文", currencyCode: "HKD"), 500)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "六十文", currencyCode: "HKD"), 6000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "60文", currencyCode: "HKD"), 6000)
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "60文", currencyCode: "USD"))
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "60仙", currencyCode: "HKD"), 60)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "六十仙", currencyCode: "HKD"), 60)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "十二毫", currencyCode: "HKD"), 120)
        // 單字仙位照舊行 fallback；蚊加仙位唔俾截走。
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "五仙", currencyCode: "HKD"), 5)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "5蚊50仙", currencyCode: "HKD"), 550)
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "五分", currencyCode: "USD"))
    }

    // MARK: AI numbersMatch 不等式／範圍／倍數

    func testNumbersMatchInequalityRangeMultiplierRejected() {
        let local = "今個月支出 HKD 500，收入 HKD 250，"
            + "預算用咗 50%，共 5 筆，餘額 0"
        for bad in ["使咗 over 500", "使咗 under 500",
                    "使咗 up to 500", "使咗 500 or more",
                    "使咗 400 to 600",
                    "使咗 between 400 and 600",
                    "使咗 超過500", "使咗 最多500",
                    "使咗 至少500", "使咗 500嘅一半",
                    "使咗 double 500", "使咗 twice 500",
                    "使咗 500 doubled", "使咗 half of 500",
                    "使咗 500 greenbacks",
                    "使咗 500 loonies",
                    "使咗 a quarter of a million",
                    "使咗 three quarters of a million",
                    "使咗 five greenbacks"] {
            XCTAssertFalse(
                AIChatView.numbersMatch(
                    aiText: bad, localAnswer: local), bad)
        }
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "使咗 HKD 500", localAnswer: local))
    }

    // MARK: 本機意圖上上個月／前個星期／前年

    func testMonthWeekYearBeforeLastIntent() {
        let now = date(2026, 12, 15)
        let transactions = [
            txn(date(2024, 6, 10), amountMinor: 11100),
            txn(date(2025, 6, 10), amountMinor: 22200),
            txn(date(2026, 10, 10), amountMinor: 33300),
            txn(date(2026, 11, 10), amountMinor: 44400),
            // 2026-12-15 星期二：上星期 12/7–12/13，
            // 前個星期 11/30–12/6。
            txn(date(2026, 12, 2), amountMinor: 55500),
            txn(date(2026, 12, 9), amountMinor: 66600),
            txn(date(2026, 12, 15), amountMinor: 77700)
        ]
        let monthBeforeLast = LocalAIAnswer.answer(
            question: "上上個月使咗幾多",
            transactions: transactions, now: now)
        XCTAssertTrue(
            monthBeforeLast.contains("333"), monthBeforeLast)
        XCTAssertFalse(
            monthBeforeLast.contains("444"), monthBeforeLast)
        for question in ["前個星期使咗幾多", "上上星期使咗幾多",
                         "how much did i spend week before last"] {
            let answer = LocalAIAnswer.answer(
                question: question,
                transactions: transactions, now: now)
            XCTAssertTrue(answer.contains("555"), answer)
            XCTAssertFalse(answer.contains("666"), answer)
        }
        for question in ["前年使咗幾多", "上上年使咗幾多",
                         "how much did i spend year before last"] {
            let answer = LocalAIAnswer.answer(
                question: question,
                transactions: transactions, now: now)
            XCTAssertTrue(answer.contains("111"), answer)
            XCTAssertFalse(answer.contains("222"), answer)
        }
    }

    // MARK: Accounts 恆生異體／簡體園啟

    func testHangSengVariantAndSimplifiedFolding() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "恆生銀行", "恒生"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "恆生", "Hang Seng"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "恆生", "匯豐"))
        XCTAssertTrue(LedgerSearch.equal("幼儿园", "幼兒園"))
        XCTAssertTrue(LedgerSearch.equal("开启", "開啟"))
    }
}
