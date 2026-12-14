import XCTest
@testable import AutoLedgerHK

/// Overnight round85 fuzz4：accounts／search。
/// 銀行中英全名（HSBC／匯豐銀行／Hang Seng Bank Limited）
/// 以前係唔同戶口結餘拆開、搜尋又搵唔到對邊寫法；
/// 金額搜尋標記唔跟幣別（JPY 搜 HK$／蚊都中、USD 搜
/// US$／美元又搵唔到）；地區數字搜尋／期初唔認；
/// 篩選「全部」／方向寫法變體篩到一筆都冇。
final class OvernightRound85AccountsSearchFuzz4Tests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency",
        "openingBalances", "exchangeRates"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.hideBalances = false
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.openingBalances = [:]
        UserDefaults.standard.removeObject(forKey: "exchangeRates")
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private func txn(fingerprint: String,
                     amountMinor: Int = 34_250,
                     currencyCode: String = "HKD",
                     direction: TransactionDirection = .expense,
                     accountName: String = "現金") -> LedgerTransaction {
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

    private var reference: Date {
        Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func matches(_ query: String,
                         _ transaction: LedgerTransaction) -> Bool {
        LedgerSearch.matches(
            query: query,
            fields: LedgerSearch.fields(
                for: transaction, tags: [], includeAmount: true))
    }

    func testBankFullNamesShareAccountIdentity() {
        let groups: [[String]] = [
            ["HSBC", "匯豐", "匯豐銀行", "滙豐銀行",
             "匯豐銀行有限公司",
             "The Hongkong and Shanghai Banking Corporation Limited"],
            ["Hang Seng", "Hang Seng Bank",
             "Hang Seng Bank Limited", "恒生", "恒生銀行"],
            ["BOCHK", "Bank of China (Hong Kong) Limited",
             "中銀", "中銀香港", "中國銀行（香港）有限公司"],
            ["Standard Chartered Bank (Hong Kong) Limited",
             "渣打", "渣打銀行"],
            ["ZA Bank", "ZA Bank Limited", "眾安", "眾安銀行"],
            ["Mox", "Mox Bank", "Mox Bank Limited"],
            ["DBS Bank (Hong Kong) Limited", "星展銀行"],
        ]
        for group in groups {
            for name in group {
                XCTAssertTrue(
                    AccountBalanceCalculator.matchesAccount(
                        name, group[0]),
                    "\(name) should match \(group[0])")
            }
        }
        // 信用卡同銀行係兩個戶口，唔好剝 card 後綴亂合併。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "恒生信用卡", "恒生銀行"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "Hang Seng Card", "Hang Seng Bank"))
        // 表外銀行唔亂合併：ABC Bank 唔等於 ABC。
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "ABC Bank", "ABC"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "HSBC", "恒生銀行"))
        // 顯示名保留用戶寫法，唔強制改做英文名。
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("匯豐銀行"),
            "匯豐銀行")
    }

    func testBankAliasBalancesMergeAndLookupByIdentity() {
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(fingerprint: "r85-hsbc", amountMinor: 10_000,
                    accountName: "HSBC"),
                txn(fingerprint: "r85-hsbc2", amountMinor: 5_000,
                    direction: .income, accountName: "滙豐銀行"),
            ],
            openingBalances: ["匯豐銀行有限公司": 100_000],
            referenceDate: reference)
        XCTAssertEqual(balances.count, 1)
        XCTAssertEqual(balances.first?.balanceMinor, 95_000)
        // 按身份查：顯示名係期初寫法，查 HSBC 都要查到。
        XCTAssertEqual(
            AccountBalanceCalculator.balanceMinor(
                forAccount: "HSBC",
                transactions: [
                    txn(fingerprint: "r85-hsbc3",
                        amountMinor: 10_000, accountName: "匯豐銀行")
                ],
                openingBalances: ["HSBC": 100_000],
                referenceDate: reference),
            90_000)
        // 搜尋中英別名對稱。
        let hsbc = txn(fingerprint: "r85-search",
                       accountName: "HSBC")
        XCTAssertTrue(matches("匯豐", hsbc))
        XCTAssertTrue(matches("滙豐銀行", hsbc))
        let hangseng = txn(fingerprint: "r85-search2",
                           accountName: "恒生銀行")
        XCTAssertTrue(matches("Hang Seng", hangseng))
        XCTAssertFalse(matches("匯豐", hangseng))
    }

    func testPresetAccountVariantNames() {
        let cases: [(String, String)] = [
            ("樂悠咭", "八達通"), ("JoyYou", "八達通"),
            ("Pay Me", "PayMe"), ("pay-me", "PayMe"),
            ("WeChat Pay HK", "WeChat Pay"),
            ("微信支付香港", "WeChat Pay"),
            ("支付寶HK", "AlipayHK"),
            ("現金戶口", "現金"), ("Cash Account", "現金"),
            ("銀行戶口", "銀行"), ("Bank Account", "銀行"),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(
                AccountBalanceCalculator.canonicalAccountName(raw),
                expected, raw)
        }
        // 新增戶口撞銀行別名要報已存在，唔好加多行。
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "匯豐銀行", customAccounts: ["HSBC"]),
            .customDuplicate("匯豐銀行"))
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(
                rawName: "\u{200B}", customAccounts: []),
            .empty)
    }

    func testAmountSearchMarkersFollowCurrency() {
        let jpy = txn(fingerprint: "r85-jpy", amountMinor: 1_000,
                      currencyCode: "JPY")
        XCTAssertTrue(matches("¥1000", jpy))
        XCTAssertTrue(matches("1000日圓", jpy))
        XCTAssertTrue(matches("日圓1000", jpy))
        XCTAssertFalse(matches("HK$1000", jpy))
        XCTAssertFalse(matches("1000蚊", jpy))
        XCTAssertFalse(matches("$1000", jpy))
        XCTAssertFalse(matches("1000元", jpy))

        let usd = txn(fingerprint: "r85-usd", currencyCode: "USD")
        XCTAssertTrue(matches("US$342.50", usd))
        XCTAssertTrue(matches("342.50美元", usd))
        XCTAssertTrue(matches("美元342.50", usd))
        XCTAssertTrue(matches("$342.50", usd))
        XCTAssertFalse(matches("HK$342.50", usd))
        XCTAssertFalse(matches("342.50蚊", usd))
        XCTAssertFalse(matches("342.50元", usd))

        let eur = txn(fingerprint: "r85-eur", currencyCode: "EUR")
        XCTAssertTrue(matches("€342.50", eur))
        XCTAssertTrue(matches("342.50歐元", eur))
        XCTAssertFalse(matches("$342.50", eur))
        XCTAssertFalse(matches("HK$342.50", eur))

        let hkd = txn(fingerprint: "r85-hkd")
        XCTAssertTrue(matches("HK$342.50", hkd))
        XCTAssertTrue(matches("342.50蚊", hkd))
        XCTAssertTrue(matches("342.50元", hkd))
        XCTAssertFalse(matches("US$342.50", hkd))
        XCTAssertFalse(matches("342.50美元", hkd))

        // 全形貨幣代碼以前港幣欄位出唔到、numeric 剝唔走。
        let fullWidth = txn(fingerprint: "r85-fw",
                            currencyCode: "ＨＫＤ")
        XCTAssertTrue(matches("HK$342.50", fullWidth))
        XCTAssertTrue(matches("342.50港幣", fullWidth))
        let lower = txn(fingerprint: "r85-lower",
                        currencyCode: "hkd")
        XCTAssertTrue(matches("342.50港幣", lower))
    }

    func testRegionalDigitsAndVariantCharacters() {
        let transaction = txn(fingerprint: "r85-regional")
        // 阿拉伯數字＋小數分隔符。
        XCTAssertTrue(matches("٣٤٢٫٥٠", transaction))
        XCTAssertTrue(LedgerSearch.equal("戶口٣", "戶口3"))
        XCTAssertTrue(LedgerSearch.equal("๓๔๒", "342"))
        XCTAssertEqual(
            OpeningBalanceParser.parseMinor("٥٬٠٠٠٫٥٠"), 500_050)
        XCTAssertEqual(
            OpeningBalanceParser.parseMinor("(٥٠٠٠)"), -500_000)
        // 香港異體字＋簡體財務字同一身份。
        let pairs: [(String, String)] = [
            ("滙豐銀行", "匯豐銀行"), ("樂悠咭", "樂悠卡"),
            ("赎回", "贖回"), ("咨询", "諮詢"),
            ("仓库", "倉庫"), ("运输", "運輸"),
            ("闲鱼", "閒魚"), ("花呗", "花唄"),
            ("差饷", "差餉"), ("爱心", "愛心"),
            ("書枱", "書檯"),
        ]
        for (lhs, rhs) in pairs {
            XCTAssertTrue(LedgerSearch.equal(lhs, rhs),
                          "\(lhs) should equal \(rhs)")
        }
        // sender 身份跟咭→卡 folding，唔好斷 round77。
        XCTAssertEqual(
            TransactionImporter.canonicalSenderKey("樂悠咭"),
            TransactionImporter.canonicalSenderKey("Octopus"))
    }

    func testFilterAllAndDirectionVariants() {
        let expense = txn(fingerprint: "r85-f1")
        let transfer = txn(fingerprint: "r85-f2",
                           direction: .transfer)
        func apply(category: String = "全部",
                   account: String = "全部",
                   direction: String = "全部",
                   tag: String = "全部") -> Int {
            LedgerFilter.apply(
                [expense, transfer], searchText: "",
                category: category, account: account,
                directionLabel: direction, tag: tag,
                tagsFor: { _ in [] },
                includeAmount: true).count
        }
        XCTAssertEqual(apply(category: " 全部 "), 2)
        XCTAssertEqual(apply(account: "All"), 2)
        XCTAssertEqual(apply(direction: ""), 2)
        XCTAssertEqual(apply(tag: "全部 "), 2)
        XCTAssertEqual(apply(direction: "轉賬"), 1)
        XCTAssertEqual(apply(direction: "Transfer"), 1)
        XCTAssertEqual(apply(direction: "expense"), 1)
        XCTAssertEqual(apply(direction: "支出 "), 1)
        XCTAssertFalse(LedgerFilter.isFiltering(
            searchText: "", category: "All", account: "全部 ",
            directionLabel: "", tag: "全部"))
        XCTAssertTrue(LedgerFilter.isFiltering(
            searchText: "", category: "全部", account: "全部",
            directionLabel: "Transfer", tag: "全部"))
        // 分詞：頓號分隔＋重複去重，千分位逗號唔切。
        XCTAssertEqual(
            LedgerSearch.tokens("麥當勞、餐飲 麥當勞"),
            ["麥當勞", "餐飲"])
        XCTAssertEqual(
            LedgerSearch.tokens("1,234.50"), ["1,234.50"])
        XCTAssertEqual(
            LedgerSearch.tokens("#旅行；日本"), ["旅行", "日本"])
    }

    func testLedgerNameCollapseAndBlankOpeningKey() {
        XCTAssertEqual(
            FeatureStore.normalizedLedgerName("家庭\n  帳\t本"),
            "家庭 帳 本")
        XCTAssertTrue(FeatureStore.ledgerMatches(
            "家庭\n帳", "家庭 帳"))
        // 淨零寬期初 key 同空 key 一樣跳過，唔入現金。
        let normalized = BackupHelper.normalizedOpeningBalances([
            "\u{200B}": 50_000, "": 10_000, "銀行": 20_000
        ])
        XCTAssertEqual(normalized, ["銀行": 20_000])
    }
}
