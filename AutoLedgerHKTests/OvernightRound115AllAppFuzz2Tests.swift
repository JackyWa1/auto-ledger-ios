import XCTest
@testable import AutoLedgerHK

/// Overnight round115 — all-app fuzz2（本地，未 push）。
/// r111 之後剩餘角度：收據簡體幣名／晚上12點／至範圍／
/// 期限日、語音收到轉賬方向、統計分類同義詞、CSV／編輯器
/// 口語貨幣標記、AI 概數寫法、本機意圖聽日／下星期／
/// 下個月／明年、永亨／工銀／建行戶口身份。
/// Widget category identity 喺 harness 驗（唔喺 app
/// test target）。冇真 Gemini call。
final class OvernightRound115AllAppFuzz2Tests: XCTestCase {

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

    // MARK: Capture 簡體幣名／時間／期限日

    func testReceiptSimplifiedCurrencyNames() {
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "合计 500人民币"), "CNY")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500欧元"), "EUR")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500韩币"), "KRW")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500马币"), "MYR")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500澳门币"), "MOP")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500加元"), "CAD")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500日币"), "JPY")
        XCTAssertEqual(ReceiptOCRTextParser.detectCurrency(
            from: "TOTAL 500港币"), "HKD")
    }

    func testReceiptMidnightAndRangeAndDeadline() {
        let now = date(2026, 12, 15)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        // 「晚上12:30」係午夜 00:30，唔係正午。
        let midnight = ReceiptOCRTextParser.extractDate(
            from: "繳費期限 2026-12-20\n交易日期 2026-12-14 晚上12:30",
            now: now)
        XCTAssertEqual(
            midnight.map { calendar.component(.day, from: $0) }, 14)
        XCTAssertEqual(
            midnight.map { calendar.component(.hour, from: $0) }, 0)
        // 下午12:30 照舊正午。
        let noon = ReceiptOCRTextParser.extractDate(
            from: "2026-12-14 下午12:30", now: now)
        XCTAssertEqual(
            noon.map { calendar.component(.hour, from: $0) }, 12)
        // 營業時間「09:00至22:00」唔當交易時間，跌返正午。
        let range = ReceiptOCRTextParser.extractDate(
            from: "2026-12-14 營業時間 09:00至22:00", now: now)
        XCTAssertEqual(
            range.map { calendar.component(.hour, from: $0) }, 12)
        // Expiration date 唔當交易日。
        let expiry = ReceiptOCRTextParser.extractDate(
            from: "Expiration date: 2026-12-20\n2026-12-14",
            now: now)
        XCTAssertEqual(
            expiry.map { calendar.component(.day, from: $0) }, 14)
    }

    func testVoiceReceivedTransferDirection() {
        XCTAssertEqual(VoiceEntryParser.direction(
            from: "收到轉賬一千蚊"), .income)
        XCTAssertEqual(VoiceEntryParser.direction(
            from: "阿媽還錢俾我五百蚊"), .income)
        XCTAssertEqual(VoiceEntryParser.direction(
            from: "獎金五千蚊"), .income)
        XCTAssertEqual(VoiceEntryParser.direction(
            from: "俾獎金員工五千蚊"), .expense)
        XCTAssertEqual(VoiceEntryParser.direction(
            from: "轉賬俾阿媽一千蚊"), .transfer)
    }

    // MARK: Stats 分類同義詞

    func testCategorySynonymIdentity() {
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "超級市場"), .supermarket)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "便利商店"), .convenience)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "醫藥"), .medical)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "學費"), .education)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "化妝品"), .beauty)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "月費"), .subscription)
        // 分類預算同一把尺，唔好預算認唔到嗰類。
        XCTAssertEqual(CategoryBudgetStore.canonicalCategoryRaw(
            "超級市場"), "超市")
    }

    // MARK: Backup CSV／Editor 口語標記

    func testCSVSlangCurrencyTokens() {
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128美紙", currencyCode: "USD"), 12800)
        XCTAssertNil(ChingCSVImporter.minorUnits(
            "128美紙", currencyCode: "HKD"))
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128坡紙", currencyCode: "SGD"), 12800)
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128加幣", currencyCode: "CAD"), 12800)
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128澳門元", currencyCode: "MOP"), 12800)
        XCTAssertEqual(ChingCSVImporter.minorUnits(
            "128人仔", currencyCode: "CNY"), 12800)
    }

    func testEditorSlangCurrencyMarkers() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "60美紙", currencyCode: "USD"), 6000)
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "60美紙", currencyCode: "HKD"))
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "60加幣", currencyCode: "CAD"), 6000)
        XCTAssertNil(SplitCalculator.parseAmountMinor(
            "60加幣", currencyCode: "USD"))
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "60令吉", currencyCode: "MYR"), 6000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(
            "60澳門元", currencyCode: "MOP"), 6000)
    }

    // MARK: AI 概數／裸 dollars

    func testNumbersMatchApproximationRejected() {
        let local = "今個月支出 HKD 500.00"
        for ai in ["about HKD 500", "roughly 500",
                   "HKD 500 or so", "500-ish",
                   "約500蚊", "500蚊左右", "~500",
                   "500 dollars"] {
            XCTAssertFalse(
                AIChatView.numbersMatch(
                    aiText: ai, localAnswer: local), ai)
        }
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "HKD 500", localAnswer: local))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "500 Hong Kong dollars",
            localAnswer: local))
    }

    // MARK: 本機意圖未來期間

    func testFuturePeriodIntent() {
        let now = date(2026, 12, 15)
        let transactions = [
            txn(date(2026, 12, 15), amountMinor: 77700),
            txn(date(2026, 12, 16), amountMinor: 11100),
            txn(date(2026, 12, 17), amountMinor: 22200),
            // 下星期 12/21–12/27。
            txn(date(2026, 12, 22), amountMinor: 33300),
            txn(date(2027, 1, 10), amountMinor: 44400),
            txn(date(2027, 6, 10), amountMinor: 55500)
        ]
        let cases: [(String, String, String)] = [
            ("聽日使幾多", "111", "222"),
            ("後日使幾多", "222", "111"),
            ("下個星期使幾多", "333", "777"),
            ("下個月使幾多", "444", "777"),
            ("明年使幾多", "555", "444"),
            ("how much will i spend tomorrow", "111", "222"),
            ("how much will i spend next month", "444", "777")
        ]
        for (question, expected, unexpected) in cases {
            let answer = LocalAIAnswer.answer(
                question: question,
                transactions: transactions, now: now)
            XCTAssertTrue(answer.contains(expected),
                          "\(question): \(answer)")
            XCTAssertFalse(answer.contains(unexpected),
                           "\(question): \(answer)")
        }
    }

    // MARK: Accounts 永亨／工銀／建行

    func testWingHangIcbcCcbAccountIdentity() {
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "永亨銀行", "OCBC"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "華僑永亨", "華僑銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "工銀", "ICBC Asia"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "建行", "建銀亞洲"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "工銀", "建行"))
        XCTAssertTrue(AccountBalanceCalculator
            .accountSearchAliases(for: "OCBC")
            .contains("永亨銀行"))
    }
}
