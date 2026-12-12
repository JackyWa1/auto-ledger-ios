import XCTest
@testable import AutoLedgerHK

/// Round55：香港日常訂閱深挖（唔重複 Round7
/// 訂閱雷達偵測／Round48 串流嗰套：訂閱費自動
/// 續訂會員月費年費泛稱、串流影視音樂、雲端軟
/// 件 AI、遊戲會員、報紙雜誌電子書、創作者會
/// 員、訂閱退款、訂閱津貼平台工資）。分類按性
/// 質分，唔開新分類——訂閱費品牌一律訂閱、訂閱
/// 平台租金人工雜費、津貼平台工資薪金、退款跟
/// 返訂閱；健身會籍娛樂、寬頻電話家居、超市會
/// 員超市、龕位年費社交、律師會年費其他、校友
/// 會費教育、月捐慈善雜費、認購基金投資其他、
/// 廣告收益副業薪金、惠康崇光裸名照舊跟商戶。
/// 以前訂閱費／訂閱開支／自動續訂／Apple
/// Music／Google One／PS Plus／Game Pass／
/// 報紙訂閱全 repo 零命中（裸訂閱費未知商戶＋
/// 其他＋轉賬待確認）、訂閱費轉賬成功變自己戶
/// 口轉賬、訂閱預算免費試用即將續訂未付款提早
/// 入帳雙重計算、今年訂閱開支／Netflix 問法
/// LocalAI 認唔到主題。
final class Round55HKSubscriptionTests: XCTestCase {

    private var savedCustomCategories: [CustomCategory] = []
    private var savedDisplayCurrency: String?

    override func setUp() {
        super.setUp()
        savedCustomCategories = FeatureStore.customCategories
        FeatureStore.customCategories = []
        savedDisplayCurrency = UserDefaults.standard.string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        FeatureStore.customCategories = savedCustomCategories
        if let savedDisplayCurrency {
            UserDefaults.standard.set(savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func assertCategories(
        _ cases: [(String, ExpenseCategory)],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant, file: file, line: line)
        }
    }

    // MARK: - 訂閱開支按性質分、平台營運雜費、津貼薪金

    func testSubscriptionCategoriesByNature() {
        assertCategories([
            // 泛稱／自動續訂／會員月費年費：訂閱。
            ("訂閱開支", .subscription),
            ("訂閱支出", .subscription),
            ("訂閱費用", .subscription),
            ("訂閱費", .subscription),
            ("訂閱服務", .subscription),
            ("訂閱計劃", .subscription),
            ("月費訂閱", .subscription),
            ("年費訂閱", .subscription),
            ("會員訂閱", .subscription),
            ("會員月費", .subscription),
            ("會員年費", .subscription),
            ("自動續訂", .subscription),
            ("續訂費", .subscription),
            ("月費計劃", .subscription),
            // 串流影視音樂：訂閱。
            ("影視訂閱", .subscription),
            ("串流訂閱", .subscription),
            ("音樂訂閱", .subscription),
            ("電視訂閱", .subscription),
            ("有線電視", .subscription),
            ("寬頻電視", .subscription),
            ("Netflix", .subscription),
            ("Disney+", .subscription),
            ("HBO Max", .subscription),
            ("Now TV", .subscription),
            ("myTVSUPER", .subscription),
            ("Viu Premium", .subscription),
            ("Apple TV+", .subscription),
            ("Prime Video", .subscription),
            ("Amazon Prime", .subscription),
            ("YouTube Premium", .subscription),
            ("YouTube Music", .subscription),
            ("愛奇藝", .subscription),
            ("騰訊視頻", .subscription),
            ("Spotify", .subscription),
            ("Apple Music", .subscription),
            ("KKBOX", .subscription),
            ("JOOX", .subscription),
            // 雲端軟件 AI：訂閱。
            ("軟件訂閱", .subscription),
            ("雲端訂閱", .subscription),
            ("雲端儲存", .subscription),
            ("iCloud+", .subscription),
            ("iCloud", .subscription),
            ("Google One", .subscription),
            ("Dropbox", .subscription),
            ("OneDrive", .subscription),
            ("Microsoft 365", .subscription),
            ("Adobe", .subscription),
            ("Canva", .subscription),
            ("Notion", .subscription),
            ("ChatGPT", .subscription),
            ("Claude Pro", .subscription),
            ("NordVPN", .subscription),
            ("1Password", .subscription),
            // 遊戲會員／報紙雜誌／創作者：訂閱。
            ("遊戲訂閱", .subscription),
            ("遊戲會員", .subscription),
            ("PS Plus", .subscription),
            ("PlayStation Plus", .subscription),
            ("Xbox Game Pass", .subscription),
            ("Nintendo Switch Online", .subscription),
            ("報紙訂閱", .subscription),
            ("雜誌訂閱", .subscription),
            ("電子書訂閱", .subscription),
            ("明報訂閱", .subscription),
            ("經濟日報訂閱", .subscription),
            ("Kindle Unlimited", .subscription),
            ("Audible", .subscription),
            ("Patreon", .subscription),
            ("Twitch訂閱", .subscription),
            ("學習平台訂閱", .subscription),
            ("網課訂閱", .subscription),
            ("社交媒體訂閱", .subscription),
            ("subscription fee", .subscription),
            // 平台營運雜費。
            ("訂閱平台租金", .misc),
            ("訂閱平台人工", .misc),
            ("串流平台租金", .misc),
            ("軟件公司租金", .misc),
            // 退款跟返訂閱分類。
            ("訂閱退款", .subscription),
            ("訂閱退回", .subscription),
            ("訂閱回贈", .subscription),
            ("訂閱費退款", .subscription),
            ("自動續訂退款", .subscription),
            ("取消訂閱退款", .subscription),
            ("Netflix退款", .subscription),
            ("Spotify退款", .subscription),
            ("iCloud退款", .subscription),
            // 津貼／平台工資係收入，歸薪金。
            ("訂閱津貼", .salary),
            ("訂閱補貼", .salary),
            ("訂閱收入", .salary),
            ("頻道訂閱收入", .salary),
            ("Netflix工資", .salary),
            ("Netflix收入", .salary),
            ("串流平台工資", .salary),
            ("軟件公司工資", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 健身會籍娛樂、寬頻電話家居、超市會員超
            // 市、龕位年費社交、律師會年費其他、校友
            // 會費教育、同學會費社交、月捐雜費、認購
            // 基金其他、Netflix 股票其他、貓糧訂閱
            // 雜費、咖啡訂閱餐飲、美容訂閱美容、保險
            // 訂閱家居、惠康超市、HKTVmall 購物、陳
            // 大文其他、信用卡還款其他，全部唔俾訂閱
            // 搶走。
            ("健身月費", .entertainment),
            ("健身會籍", .entertainment),
            ("寬頻月費", .home),
            ("電話月費", .home),
            ("超市會員費", .supermarket),
            ("龕位年費", .social),
            ("律師會年費", .other),
            ("校友會費", .education),
            ("同學會費", .social),
            ("月捐", .misc),
            ("認購新股", .other),
            ("基金訂閱", .other),
            ("Netflix股票", .other),
            ("貓糧訂閱", .misc),
            ("咖啡訂閱", .dining),
            ("美容訂閱", .beauty),
            ("保險訂閱", .home),
            ("惠康", .supermarket),
            ("HKTVmall", .shopping),
            ("陳大文", .other),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買訂閱卡照歸超
        // 市、崇光買會員禮品照歸購物。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買訂閱卡 HKD 88.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "崇光",
                message: "崇光買會員禮品 HKD 388.00 已付款"),
            .shopping)
        // 供應商收入分類照跟性質：訂閱費入賬歸訂
        // 閱，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "訂閱費", message: "訂閱費 HKD 88.00 已入賬"),
            .subscription)
        // YouTube 廣告收益係副業收入，唔俾訂閱商
        // 戶名搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "YouTube",
                message: "YouTube 廣告收益 HKD 1,200.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("訂閱費 HKD 88.00 已扣賬", .subscription),
            ("自動續訂 HKD 98.00 已扣賬", .subscription),
            ("iCloud HKD 23.00 已付款", .subscription),
            ("訂閱退款 HKD 88.00 已入賬", .subscription),
            ("訂閱津貼 HKD 100.00 已入賬", .salary),
            ("訂閱平台租金 HKD 15,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["訂閱費", "Netflix", "iCloud", "自動續訂"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["訂閱退款", "陳大文", "訂閱津貼"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：訂閱費已入賬／存入／到帳
        // ／轉入唔係支出商戶，捷徑 fallback 唔可以
        // 當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "訂閱費" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("訂閱費" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("訂閱退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("訂閱津貼"))
        for title in ["訂閱費", "Netflix"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 訂閱費轉賬成功係外部收支，唔係強轉賬字
        // 眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "訂閱費 HKD 88.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "訂閱費",
            message: "訂閱費 HKD 88.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "訂閱退款",
            message: "訂閱退款 HKD 88.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseSubscriptionEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("訂閱費 HKD 88.00 已扣賬",
             8800, "訂閱費", .subscription, .expense),
            // 裸訂閱開支簡寫預設支出，唔係轉賬待確認。
            ("訂閱開支 HKD 500.00",
             50000, "訂閱開支", .subscription, .expense),
            ("自動續訂 HKD 98.00 已扣賬",
             9800, "自動續訂", .subscription, .expense),
            ("Netflix HKD 88.00 已付款",
             8800, "Netflix", .subscription, .expense),
            ("iCloud+ HKD 23.00 已扣賬",
             2300, "iCloud+", .subscription, .expense),
            ("YouTube Premium HKD 88.00 已付款",
             8800, "YouTube Premium", .subscription, .expense),
            ("ChatGPT HKD 156.00 已付款",
             15600, "ChatGPT", .subscription, .expense),
            // 訂閱費轉賬成功係俾平台，唔係自己戶口轉
            // 賬。
            ("訂閱費 HKD 88.00 轉賬成功",
             8800, "訂閱費", .subscription, .expense),
            // 訂閱登記簡寫入面嘅「登記」唔係推廣。
            ("訂閱登記 HKD 88.00",
             8800, "訂閱登記", .subscription, .expense),
            ("AlipayHK\n付款成功\n商戶：訂閱費\n金額：HK$88.00",
             8800, "訂閱費", .subscription, .expense),
            // 訂閱退款係收入，跟返訂閱分類。
            ("訂閱退款 HKD 88.00 已入賬",
             8800, "訂閱退款", .subscription, .income),
            ("訂閱退款 HKD 88.00",
             8800, "訂閱退款", .subscription, .income),
            ("取消訂閱退款 HKD 88.00 已入賬",
             8800, "取消訂閱退款", .subscription, .income),
            // 訂閱津貼係收入，唔係訂閱支出。
            ("訂閱津貼 HKD 100.00 已入賬",
             10000, "訂閱津貼", .salary, .income),
            // 平台收到訂閱費入賬／Netflix 存入係供應
            // 商收入。
            ("訂閱費 HKD 88.00 已入賬",
             8800, "訂閱費", .subscription, .income),
            ("Netflix HKD 88.00 存入",
             8800, "Netflix", .subscription, .income),
            // 平台營運雜費。
            ("訂閱平台租金 HKD 15,000.00 已付款",
             1500000, "訂閱平台租金", .misc, .expense),
            // 積分兌換訂閱照舊轉賬＋其他，唔俾訂閱搶
            // 做訂閱支出（跟 Round54 機票規格）。
            ("以積分兌換 HKD 100.00 訂閱",
             10000, "訂閱", .other, .transfer),
        ]
        for (message, amountMinor, merchant, category, direction) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, direction, message)
                XCTAssertEqual(parsed.merchant, merchant, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
    }

    // MARK: - 預算／免費試用／即將續訂／未付款：錢未郁唔入帳

    func testSubscriptionNoticesAndPromoIgnored() {
        let ignored = [
            "訂閱預算 HKD 500.00",
            "預計訂閱開支 HKD 500.00",
            "累計訂閱開支 HKD 3,000.00",
            "免費試用訂閱 HKD 88.00",
            "免費訂閱 HKD 88.00",
            "Netflix即將續訂 HKD 98.00",
            "訂閱到期 HKD 88.00",
            "訂閱未付款 HKD 88.00",
            "未付款訂閱 HKD 88.00",
            "訂閱津貼待領 HKD 100.00",
            "訂閱退款申請中 HKD 88.00",
            "訂閱待繳 HKD 88.00",
            "訂閱未清 HKD 88.00",
            "取消訂閱 HKD 88.00",
            "訂閱付款失敗：訂閱費 HKD 88.00 未能扣賬",
            // 真推廣照忽略，訂閱字眼唔可以做免死金牌。
            "訂閱優惠 HKD 88.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬訂閱費同訂閱預算，入帳訂
        // 閱費嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "訂閱費 HKD 88.00 已扣賬，訂閱預算 HKD 500.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 8800)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "訂閱費")
            XCTAssertEqual(parsed.category, .subscription)
        }
    }

    // MARK: - CSV 匯入：訂閱分類預設建議按性質分

    func testCSVSubscriptionCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,500.00,HKD,500.00,訂閱開支,銀行,,,,,,,訂閱開支
        2026-09-02 12:00,expense,88.00,HKD,88.00,訂閱費,銀行,,,,,,,訂閱費
        2026-09-03 12:00,expense,23.00,HKD,23.00,iCloud,銀行,,,,,,,iCloud
        2026-09-04 12:00,expense,78.00,HKD,78.00,Spotify,銀行,,,,,,,Spotify
        2026-09-05 12:00,income,88.00,HKD,88.00,訂閱退款,銀行,,,,,,,訂閱退款
        2026-09-06 12:00,expense,15000.00,HKD,15000.00,訂閱平台租金,銀行,,,,,,,訂閱平台租金
        2026-09-07 12:00,income,100.00,HKD,100.00,訂閱津貼,銀行,,,,,,,訂閱津貼
        2026-09-08 12:00,income,20000.00,HKD,20000.00,Netflix工資,銀行,,,,,,,Netflix工資
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .subscription, .subscription, .subscription, .subscription,
            .subscription, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「訂閱開支」分類：照用自訂，
        // 唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "訂閱開支", icon: "🔁", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "訂閱開支")
    }

    // MARK: - 統計：訂閱支出、訂閱退款收入、津貼唔計支出

    func testSubscriptionStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(8800, "Netflix", .expense, .subscription),
            txn(2300, "iCloud", .expense, .subscription),
            txn(6800, "太興", .expense, .dining),
            txn(5000, "訂閱退款", .income, .subscription),
            txn(10000, "訂閱津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 15000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 17900)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .subscription)
        XCTAssertEqual(categories.first?.total, 11100)
    }

    // MARK: - LocalAI：訂閱開支／訂閱退款主題總額

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    private func seedTxn(_ createdAt: Date, merchant: String,
                         amountMinor: Int,
                         direction: TransactionDirection,
                         category: ExpenseCategory,
                         status: TransactionStatus = .confirmed,
                         note: String = "") -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual, status: status,
            accountName: "銀行", note: note)
    }

    /// 合成帳本（「今日」2026-12-13）：今年訂閱
    /// 開支 696（1 月訂閱開支 100＋12 月訂閱
    /// 200＋Netflix 88＋Spotify 78＋iCloud
    /// 23＋串流訂閱 108＋軟件訂閱 99，待確認／
    /// 未來日期唔計）；今年訂閱退款 138、訂閱津
    /// 貼 100。太興餐飲同社交津貼（薪金）唔計入
    /// 訂閱主題。
    func testLocalAISubscriptionTopicTotals() {
        let savedLanguage = FeatureStore.appLanguage
        let savedCurrency = FeatureStore.displayCurrency
        let savedHide = FeatureStore.hideBalances
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.hideBalances = false
        defer {
            FeatureStore.appLanguage = savedLanguage
            FeatureStore.displayCurrency = savedCurrency
            FeatureStore.hideBalances = savedHide
        }
        let transactions = [
            seedTxn(date(2026, 1, 10), merchant: "訂閱開支",
                    amountMinor: 10000, direction: .expense,
                    category: .subscription),
            seedTxn(date(2026, 12, 5), merchant: "訂閱",
                    amountMinor: 20000, direction: .expense,
                    category: .subscription, note: "Netflix"),
            seedTxn(date(2026, 12, 6), merchant: "Netflix",
                    amountMinor: 8800, direction: .expense,
                    category: .subscription),
            seedTxn(date(2026, 12, 7), merchant: "Spotify",
                    amountMinor: 7800, direction: .expense,
                    category: .subscription),
            seedTxn(date(2026, 12, 8), merchant: "iCloud",
                    amountMinor: 2300, direction: .expense,
                    category: .subscription),
            seedTxn(date(2026, 12, 9), merchant: "串流訂閱",
                    amountMinor: 10800, direction: .expense,
                    category: .subscription),
            seedTxn(date(2026, 12, 10), merchant: "軟件訂閱",
                    amountMinor: 9900, direction: .expense,
                    category: .subscription),
            seedTxn(date(2026, 12, 11), merchant: "訂閱退款",
                    amountMinor: 8800, direction: .income,
                    category: .subscription),
            seedTxn(date(2026, 12, 12), merchant: "Netflix退款",
                    amountMinor: 5000, direction: .income,
                    category: .subscription),
            seedTxn(date(2026, 12, 12), merchant: "訂閱津貼",
                    amountMinor: 10000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 12), merchant: "Netflix",
                    amountMinor: 50000, direction: .expense,
                    category: .subscription, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "Netflix",
                    amountMinor: 50000, direction: .expense,
                    category: .subscription),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "社交津貼",
                    amountMinor: 10000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 今年訂閱 100＋200＋88＋78＋23＋108＋99
        // ＝696，7 筆。
        let expense = answer("今年訂閱開支幾多？")
        XCTAssertTrue(expense.contains("HKD 696.00") && expense.contains("7 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月訂閱開支幾多？").contains("HKD 596.00"))
        // 明講種類只計嗰種，唔俾全部訂閱總額答非所
        // 問。Netflix 窄關鍵字包備註 Netflix 嗰
        // 筆，合共 288；影視窄關鍵字包備註嗰筆，
        // 合共 200＋88＋108＝396。
        XCTAssertTrue(answer("今年Netflix幾多？").contains("HKD 288.00"))
        XCTAssertTrue(answer("今年影視訂閱幾多？").contains("HKD 396.00"))
        XCTAssertTrue(answer("今年音樂訂閱幾多？").contains("HKD 78.00"))
        XCTAssertTrue(answer("今年iCloud幾多？").contains("HKD 23.00"))
        XCTAssertTrue(answer("今年訂閱退款幾多？").contains("HKD 138.00"))
        XCTAssertTrue(answer("今年訂閱津貼幾多？").contains("HKD 100.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年訂閱幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much subscription expense this year?")
                .contains("HKD 696.00"))
    }
}
