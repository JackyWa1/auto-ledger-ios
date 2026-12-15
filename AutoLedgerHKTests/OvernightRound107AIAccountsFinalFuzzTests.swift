import XCTest
@testable import AutoLedgerHK

/// Overnight round107 — AI／accounts final fuzz（本地，未 push）。
/// r98（AI fuzz5）＋r99（accounts/search/settings fuzz5）
/// 之後剩餘變體：倍數／不等式／範圍作數、粵語文／仙／
/// 百幾蚊、美紙／人仔／加密貨幣貨幣互換、前日／大前日／
/// 前個月本機意圖、分類否定同義詞、理慧／匯立銀行中文名、
/// 錢包中英名、帶幣別戶口搜尋、篩選全部戶口／outgoing、
/// 英文貨幣單位搜尋、俚語遮罩、粵語 bool。冇真 Gemini call。
final class OvernightRound107AIAccountsFinalFuzzTests: XCTestCase {

    private let local = "今個月支出 HKD 500，收入 HKD 250，預算用咗 50%，共 5 筆，餘額 0"

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        return calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
    }

    private func txn(_ createdAt: Date, amountMinor: Int,
                     accountName: String = "現金",
                     currencyCode: String = "HKD",
                     direction: TransactionDirection = .expense,
                     fingerprint: String = UUID().uuidString)
        -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: currencyCode, direction: direction,
            merchant: "麥當勞", category: .dining,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: accountName)
    }

    // MARK: 本機意圖前日／大前日／前個月

    func testDayBeforeAndMonthBeforeLastIntent() {
        let now = date(2026, 12, 15)
        let transactions = [
            txn(date(2026, 10, 10), amountMinor: 11100),
            txn(date(2026, 11, 10), amountMinor: 12300),
            txn(date(2026, 12, 12), amountMinor: 2200),
            txn(date(2026, 12, 13), amountMinor: 3300),
            txn(date(2026, 12, 14), amountMinor: 7700),
            txn(date(2026, 12, 15), amountMinor: 99900)
        ]
        // 「前日」以前跌入今個月總額。
        let dayBefore = LocalAIAnswer.answer(
            question: "前日使咗幾多",
            transactions: transactions, now: now)
        XCTAssertTrue(dayBefore.contains("33"), dayBefore)
        XCTAssertFalse(dayBefore.contains("999"), dayBefore)
        // 「大前日」含「前日」子串，唔可以答前日數。
        let threeDays = LocalAIAnswer.answer(
            question: "大前日使咗幾多",
            transactions: transactions, now: now)
        XCTAssertTrue(threeDays.contains("22"), threeDays)
        XCTAssertFalse(threeDays.contains("33"), threeDays)
        // "day before yesterday" 以前俾 yesterday 分支搶走。
        let english = LocalAIAnswer.answer(
            question: "how much did i spend day before yesterday",
            transactions: transactions, now: now)
        XCTAssertTrue(english.contains("33"), english)
        // 「尋晚」係尋日範圍。
        let lastNight = LocalAIAnswer.answer(
            question: "尋晚使咗幾多",
            transactions: transactions, now: now)
        XCTAssertTrue(lastNight.contains("77"), lastNight)
        XCTAssertEqual(
            LocalAIAnswer.normalizedQuery("last night"), "yesterday")
        // 「前個月／前月」以前答今個月數。
        for question in ["前個月餐飲使咗幾多", "前月餐飲使咗幾多"] {
            let answer = LocalAIAnswer.answer(
                question: question,
                transactions: transactions, now: now)
            XCTAssertTrue(answer.contains("111"), answer)
            XCTAssertFalse(answer.contains("123"), answer)
        }
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(
            question: "前日使咗幾多"))
    }

    // MARK: numbersMatch 倍數／不等式／俚語／貨幣

    func testNumbersMatchFinalBypassesRejected() {
        for bad in ["使咗 500嘅兩倍", "使咗 500以上",
                    "使咗 at least 500", "使咗 500+",
                    "使咗 400~600", "使咗 400–600",
                    "使咗 500±50", "使咗 500 shares",
                    "使咗 500股", "使咗 五文", "使咗 廿文",
                    "使咗 五仙", "使咗 百幾蚊", "使咗 千幾蚊",
                    "使咗 幾蚊", "hundreds spent",
                    "使咗 five large", "使咗 5 large",
                    "使咗 500美紙", "使咗 500人仔",
                    "使咗 500 DOGE", "使咗 500 satoshi",
                    "使咗 500 ether"] {
            XCTAssertFalse(
                AIChatView.numbersMatch(aiText: bad, localAnswer: local),
                bad)
        }
        // 啱貨幣／啱數照過。
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "使咗 HKD 500", localAnswer: local))
        XCTAssertTrue(AIChatView.numbersMatch(
            aiText: "使咗 500港紙", localAnswer: local))
    }

    // MARK: 分類建議否定／同義詞

    func testParseSuggestionFinalNegationAndSynonyms() {
        for bad in ["唔算餐飲", "唔包括交通", "除咗購物",
                    "似係餐飲", "我估交通", "可能餐飲",
                    "多數係美容", "hardly dining",
                    "anything but dining"] {
            XCTAssertNil(
                AICategorySuggester.parseSuggestion(bad), bad)
        }
        XCTAssertEqual(
            AICategorySuggester.parseSuggestion("超級市場"),
            .supermarket)
        XCTAssertEqual(
            AICategorySuggester.parseSuggestion("便利商店"),
            .convenience)
        XCTAssertEqual(
            AICategorySuggester.parseSuggestion("學費"), .education)
        XCTAssertEqual(
            AICategorySuggester.parseSuggestion("healthcare"),
            .medical)
        XCTAssertEqual(
            AICategorySuggester.parseSuggestion("taxi"), .transport)
    }

    // MARK: 戶口身份／搜尋／篩選

    func testAccountIdentitySearchAndFilterFinalVariants() {
        // 理慧／匯立中文正式名以前同英文名拆身份。
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "理慧銀行", "livi bank"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "匯立銀行", "WeLab Bank"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "建行亞洲", "建銀亞洲"))
        // 錢包中英名合併身份。
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("Tap & Go"),
            "拍住賞")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("貝寶"),
            "PayPal")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("GPay"),
            "Google Pay")
        // 帶幣別後綴戶口身份分開，搜銀行名要中。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "HSBC外幣戶口", "HSBC"))
        func matches(_ query: String,
                     _ transaction: LedgerTransaction) -> Bool {
            LedgerSearch.matches(
                query: query,
                fields: LedgerSearch.fields(
                    for: transaction, tags: [], includeAmount: true))
        }
        XCTAssertTrue(matches(
            "匯豐", txn(date(2026, 12, 15), amountMinor: 34250,
                        accountName: "HSBC外幣戶口",
                        fingerprint: "r107-fx")))
        XCTAssertTrue(matches(
            "HSBC", txn(date(2026, 12, 15), amountMinor: 34250,
                        accountName: "匯豐美元戶口",
                        fingerprint: "r107-usd-acct")))
        // 英文貨幣單位搜尋跟幣別。
        let hkd = txn(date(2026, 12, 15), amountMinor: 34250,
                      fingerprint: "r107-hkd")
        XCTAssertTrue(matches("342.50 dollars", hkd))
        XCTAssertFalse(matches("342.50 yen", hkd))
        let jpy = txn(date(2026, 12, 15), amountMinor: 34250,
                      currencyCode: "JPY", fingerprint: "r107-jpy")
        XCTAssertTrue(matches("34250 yen", jpy))
        // 篩選全部戶口／outgoing 寫法以前篩到一筆都冇。
        let expense = txn(date(2026, 12, 15), amountMinor: 100,
                          fingerprint: "r107-expense")
        let transfer = txn(date(2026, 12, 15), amountMinor: 100,
                           direction: .transfer,
                           fingerprint: "r107-transfer")
        func count(category: String = "全部",
                   account: String = "全部",
                   direction: String = "全部") -> Int {
            LedgerFilter.apply(
                [expense, transfer], searchText: "",
                category: category, account: account,
                directionLabel: direction, tag: "全部",
                tagsFor: { _ in [] }, includeAmount: true).count
        }
        XCTAssertEqual(count(category: "全部類別"), 2)
        XCTAssertEqual(count(account: "所有戶口"), 2)
        XCTAssertEqual(count(direction: "outgoing"), 1)
        XCTAssertEqual(count(direction: "incoming"), 0)
        XCTAssertEqual(count(direction: "轉出"), 1)
    }

    // MARK: 遮罩俚語／英文貨幣前綴

    func testMaskedSlangAndEnglishCurrencyPrefix() {
        for text in ["總額 五舊水", "總額 廿皮", "總額 半皮",
                     "總額 500文", "總額 五仙",
                     "總額 dollars 500", "總額 yen 500",
                     "總額 500 yen"] {
            let masked = FeatureStore.maskedText(
                text, hideBalances: true)
            XCTAssertFalse(masked.unicodeScalars.contains {
                CharacterSet.decimalDigits.contains($0)
            }, "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("五"),
                           "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("廿"),
                           "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("半"),
                           "\(text) -> \(masked)")
        }
        for text in ["五舊水已扣賬", "半皮已扣賬", "五文已扣賬"] {
            let masked = FeatureStore.maskedRawMessageText(
                text, hideBalances: true)
            XCTAssertFalse(masked.contains("五"),
                           "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("半"),
                           "\(text) -> \(masked)")
        }
        // Control 照舊唔遮爛。
        XCTAssertEqual(FeatureStore.maskedText(
            "共 3 筆", hideBalances: true), "共 3 筆")
        XCTAssertEqual(FeatureStore.maskedRawMessageText(
            "一田百貨", hideBalances: true), "一田百貨")
    }

    // MARK: 設定 bool／語言／外觀／日期

    func testSettingsFinalVariants() {
        for value in ["唔係", "假", "關著"] {
            XCTAssertFalse(SettingsBoolPolicy.value(
                stored: value, failClosed: true), value)
        }
        for value in ["係", "真", "開著"] {
            XCTAssertTrue(SettingsBoolPolicy.value(
                stored: value, failClosed: true), value)
        }
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "中文繁體"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "darkmode"), "dark")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "night mode"), "dark")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "深色主題"), "dark")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "lightmode"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "跟系統"), "system")
        XCTAssertTrue(SettingsValuePolicy
            .isRecognizedAppearance("darkmode"))
        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat(
            "yyyy年M月d日"), "slash-ymd")
        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat(
            "d/M/yyyy"), "slash-dmy")
        XCTAssertTrue(SettingsValuePolicy
            .isRecognizedDateFormat("d/m/yyyy"))
        XCTAssertFalse(SettingsValuePolicy
            .isRecognizedDateFormat("mm/dd/yyyy"))
    }
}
