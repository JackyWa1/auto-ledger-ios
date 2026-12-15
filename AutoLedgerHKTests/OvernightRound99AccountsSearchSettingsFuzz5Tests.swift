import XCTest
@testable import AutoLedgerHK

/// Overnight round99 fuzz5：accounts／search／settings-privacy。
/// 前輪 round85（accounts/search fuzz4）＋round87
/// （settings/privacy fuzz4）之後嘅新變體：簡體華僑／螞蟻
/// 銀行名、preset 戶口／錢包後綴、帶類型後綴戶口搜尋別名、
/// 全形標點分詞、港紙金額搜尋、篩選所有／扣賬／#標籤／
/// 英文分類、正式中文數字＋範圍＋港紙遮罩、私隱 bool
/// 明確關閉寫法、語言括號尾巴／外觀連字號／日期中文 pattern。
final class OvernightRound99AccountsSearchSettingsFuzz5Tests:
    XCTestCase {

    private func txn(fingerprint: String,
                     amountMinor: Int = 34_250,
                     currencyCode: String = "HKD",
                     direction: TransactionDirection = .expense,
                     accountName: String = "現金")
        -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            amountMinor: amountMinor, currencyCode: currencyCode,
            direction: direction, merchant: "麥當勞",
            category: .dining, fingerprint: fingerprint,
            source: .manual, status: .confirmed,
            accountName: accountName)
        transaction.ledgerName = "個人"
        return transaction
    }

    private func matches(_ query: String,
                         _ transaction: LedgerTransaction) -> Bool {
        LedgerSearch.matches(
            query: query,
            fields: LedgerSearch.fields(
                for: transaction, tags: [], includeAmount: true))
    }

    func testSimplifiedBankNamesAndPresetSuffixes() {
        // 華僑／螞蟻簡體名以前唔 folding，同繁體拆身份。
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "华侨银行", "華僑銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "蚂蚁银行", "螞蟻銀行"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "The HSBC", "匯豐銀行"))
        // preset 加戶口／帳戶／錢包後綴以前變多個戶口。
        for (raw, expected) in [
            ("PayMe戶口", "PayMe"), ("支付寶帳戶", "AlipayHK"),
            ("微信錢包", "WeChat Pay"), ("信用卡戶口", "信用卡"),
            ("八達通戶口", "八達通"), ("Credit Cards", "信用卡")
        ] {
            XCTAssertEqual(
                AccountBalanceCalculator
                    .canonicalAccountName(raw), expected, raw)
        }
        // 銀行卡照舊唔合併入銀行。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "銀行卡", "銀行"))
    }

    func testTypedAccountSearchAliasesKeepIdentity() {
        // 帶類型後綴身份分開（結餘唔合併），搜尋打銀行名要中。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "HSBC 儲蓄戶口", "HSBC"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "匯豐信用卡", "匯豐銀行"))
        XCTAssertTrue(matches(
            "匯豐", txn(fingerprint: "r99-savings",
                        accountName: "HSBC 儲蓄戶口")))
        XCTAssertTrue(matches(
            "HSBC", txn(fingerprint: "r99-card",
                        accountName: "匯豐信用卡")))
        XCTAssertTrue(matches(
            "恒生", txn(fingerprint: "r99-integrated",
                        accountName: "恒生綜合戶口")))
    }

    func testSearchSeparatorsAndSlangCurrency() {
        let hkd = txn(fingerprint: "r99-hkd")
        for query in ["麥當勞，餐飲", "麥當勞。餐飲",
                      "麥當勞·餐飲", "港紙342.50", "342.50港紙"] {
            XCTAssertTrue(matches(query, hkd), query)
        }
        // 半形逗號千分位、商戶名 & 照舊唔切。
        XCTAssertEqual(LedgerSearch.tokens("1,234.50"),
                       ["1,234.50"])
        XCTAssertEqual(LedgerSearch.tokens("H&M"), ["h&m"])
        let usd = txn(fingerprint: "r99-usd", currencyCode: "USD")
        XCTAssertTrue(matches("美紙342.50", usd))
        XCTAssertFalse(matches("港紙342.50", usd))
    }

    func testFilterAllDirectionTagAndEnglishCategory() {
        let expense = txn(fingerprint: "r99-expense")
        let transfer = txn(fingerprint: "r99-transfer",
                           direction: .transfer)
        func count(category: String = "全部",
                   account: String = "全部",
                   direction: String = "全部",
                   tag: String = "全部",
                   tags: [String] = []) -> Int {
            LedgerFilter.apply(
                [expense, transfer], searchText: "",
                category: category, account: account,
                directionLabel: direction, tag: tag,
                tagsFor: { _ in tags },
                includeAmount: true).count
        }
        XCTAssertEqual(count(category: "所有"), 2)
        XCTAssertEqual(count(category: "All categories"), 2)
        XCTAssertEqual(count(account: "不限"), 2)
        XCTAssertEqual(count(direction: "扣賬"), 1)
        XCTAssertEqual(count(direction: "入賬"), 0)
        XCTAssertEqual(count(tag: "#旅行", tags: ["旅行"]), 2)
        XCTAssertEqual(count(tag: "＃旅行", tags: ["旅行"]), 2)
        // 英文分類名篩選（英文介面／還原狀態）。
        XCTAssertEqual(count(category: "Dining"), 2)
        XCTAssertEqual(count(category: "餐飲"), 2)
    }

    func testMaskedFormalNumeralsRangeAndSlang() {
        func assertNoLeak(_ text: String) {
            let masked = FeatureStore.maskedText(
                text, hideBalances: true)
            XCTAssertFalse(masked.unicodeScalars.contains {
                CharacterSet.decimalDigits.contains($0)
            }, "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("壹"),
                           "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("廿"),
                           "\(text) -> \(masked)")
        }
        for text in ["總額 港幣壹佰貳拾捌元", "總額 壹佰貳拾捌港幣",
                     "總額 廿蚊", "總額 廿八蚊", "總額 128港紙",
                     "總額 港紙128", "總額 HKD 100–200",
                     "總額 HKD 100~200", "總額 100-200 HKD",
                     "總額 128.50- HKD", "總額 (128.50) HKD",
                     "總額 128 HK dollars",
                     "總額 HKD\u{200B}128",
                     "總額 HKD ١٢٨٫٥٠"] {
            assertNoLeak(text)
        }
        // Control 照舊唔遮爛；範圍唔食筆數。
        XCTAssertEqual(FeatureStore.maskedText(
            "共 3 筆", hideBalances: true), "共 3 筆")
        XCTAssertEqual(FeatureStore.maskedText(
            "Dec 12, 2026", hideBalances: true), "Dec 12, 2026")
        XCTAssertTrue(FeatureStore.maskedText(
            "HKD 128 - 共 3 筆", hideBalances: true).contains("3"))
    }

    func testMaskedRawFormalNumeralsAndSlang() {
        for text in ["港幣壹佰貳拾捌元已扣賬",
                     "壹佰貳拾捌港幣已扣賬",
                     "廿八蚊已扣賬", "港紙128已扣賬"] {
            let masked = FeatureStore.maskedRawMessageText(
                text, hideBalances: true)
            XCTAssertFalse(masked.contains("壹"),
                           "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("廿"),
                           "\(text) -> \(masked)")
            XCTAssertFalse(masked.unicodeScalars.contains {
                CharacterSet.decimalDigits.contains($0)
            }, "\(text) -> \(masked)")
        }
        XCTAssertEqual(FeatureStore.maskedRawMessageText(
            "一田百貨", hideBalances: true), "一田百貨")
    }

    func testPrivacyBoolExplicitOffWritings() {
        // 明確關閉寫法以前 fail-closed 當開住。
        for value in ["disable", "n", "f", "停用", "✗",
                      "0.0", "00"] {
            XCTAssertFalse(SettingsBoolPolicy.value(
                stored: value, failClosed: true), value)
        }
        for value in ["enable", "y", "t", "啟用", "開啓",
                      "✓", "2", "t\u{200B}rue"] {
            XCTAssertTrue(SettingsBoolPolicy.value(
                stored: value, failClosed: true), value)
        }
        // 真怪值照舊 fail-closed，冇 key 照舊預設關。
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: "garbage", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: nil, failClosed: true))
    }

    func testSettingsValueNewWritings() {
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "English (US)"), "en")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "Cantonese (Hong Kong)"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "繁體中文（香港）"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "light-mode"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "dark-mode"), "dark")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "夜間模式"), "dark")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "日間模式"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "跟隨系統外觀"), "system")
        XCTAssertTrue(SettingsValuePolicy
            .isRecognizedAppearance("light-mode"))
        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat(
            "yyyy年MM月dd日"), "slash-ymd")
        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat(
            "dd/MM/yy"), "slash-dmy")
        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat(
            "slashYMD"), "slash-ymd")
        XCTAssertFalse(SettingsValuePolicy
            .isRecognizedDateFormat("mm/dd/yyyy"))
    }
}
