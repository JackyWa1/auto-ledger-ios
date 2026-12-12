import XCTest
@testable import AutoLedgerHK

/// Round46：香港水電煤寬頻電話（中電中華電力、港
/// 燈香港電燈、煤氣公司香港中華煤氣、水務署、香
/// 港寬頻網上行香港電訊、數碼通 CSL 3香港中國移
/// 動香港、電費水費煤氣費水電費、寬頻費上網費電
/// 話費固網手提流動電話費手機月費、漫遊數據上台
/// 費、按金轉名、電費寬頻退款回贈按金退回、租客
/// 水電費、政府電費補貼電費紓緩、員工薪金）。分
/// 類慣例：唔開新分類，按性質分——水電煤寬頻電話
/// 一律家居水電、商舖水電電訊公司租金人工雜費、
/// 電費補貼員工薪金薪金、退款跟返家居水電；電動
/// 車充電交通、上網費津貼薪金、外傭電話費家居、
/// 水電工程家居、寬頻電視訂閱、煤氣爐購物照舊跟
/// 原本慣例。以前嘅缺口：香港電燈／中國移動／網
/// 上行／CSL／固網／水電費／上網費／手提電話費／
/// 漫遊費／電費補貼／電費回贈全 repo 零命中（裸
/// 中國移動香港網上行未知商戶＋其他＋轉賬待確
/// 認）、裸電費退款變轉賬待確認、電費轉賬成功變
/// 自己戶口轉賬、電費預算免費寬頻電費補貼未領取
/// 提早入帳雙重計算、電費寬頻問法 LocalAI 認唔
/// 到。
final class Round46HKUtilitiesTests: XCTestCase {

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

    // MARK: - 水電煤寬頻電話按性質分類，補貼員工薪金歸薪金

    func testUtilitiesCategoriesByNature() {
        assertCategories([
            // 供應商／品牌：家居水電。
            ("中電", .home), ("中華電力", .home),
            ("港燈", .home), ("香港電燈", .home),
            ("煤氣公司", .home),
            ("香港中華煤氣", .home),
            ("水務署", .home),
            ("香港寬頻", .home), ("網上行", .home),
            ("香港電訊", .home),
            ("數碼通", .home), ("CSL", .home),
            ("3香港", .home),
            ("中國移動香港", .home),
            ("有線寬頻", .home),
            ("CLP", .home), ("Towngas", .home),
            ("HKBN", .home), ("SmarTone", .home),
            // 開支泛稱／按金：家居水電。
            ("電費", .home), ("水費", .home),
            ("煤氣費", .home), ("水電費", .home),
            ("水電煤", .home),
            ("寬頻費", .home), ("寬頻月費", .home),
            ("上網費", .home), ("電話費", .home),
            ("固網電話費", .home),
            ("手提電話費", .home),
            ("流動電話費", .home),
            ("手機月費", .home), ("電話月費", .home),
            ("漫遊費", .home), ("數據費", .home),
            ("上台費", .home), ("電訊費", .home),
            ("電費按金", .home), ("寬頻按金", .home),
            ("utility bill", .home),
            ("broadband", .home),
            ("phone bill", .home),
            // 商用營運開支雜費。
            ("商舖水電費", .misc), ("公司水電費", .misc),
            ("寫字樓水電費", .misc),
            ("電訊舖租金", .misc),
            ("寬頻公司人工", .misc),
            // 退款／回贈／按金退回跟返家居水電。
            ("電費退款", .home),
            ("寬頻退款", .home),
            ("電話費退款", .home),
            ("中電退款", .home),
            ("電費回贈", .home),
            ("電費按金退回", .home),
            ("租客水電費", .home),
            // 補貼／員工薪金係收入，歸薪金唔歸家居。
            ("電費補貼", .salary),
            ("電費紓緩", .salary),
            ("上網費津貼", .salary),
            ("中電員工薪金", .salary),
            ("港燈薪金", .salary),
            ("水務署薪金", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 外傭電話費家居、電動車充電交通、now TV
            // 訂閱、家居保險家居、水電工程家居、信用卡
            // 還款，全部唔俾水電搶走。
            ("外傭電話費", .home),
            ("電動車充電", .transport),
            ("now TV", .subscription),
            ("家居保險", .home),
            ("水電工程", .home),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買嘢順便交電費照歸超
        // 市、豐澤買煤氣爐照歸購物。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買嘢交電費 HKD 68.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "豐澤",
                message: "豐澤買煤氣爐 HKD 3,980.00 已付款"),
            .shopping)
        // 電費退款跟返開支分類家居水電，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "電費退款",
                message: "電費退款 HKD 200.00 已入賬"),
            .home)
        // 供應商收到電費入賬係供應商收入，分類照歸家
        // 居水電，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "電費", message: "電費 HKD 300.00 已入賬"),
            .home)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("中國移動香港 HKD 188.00 已扣賬", .home),
            ("網上行 HKD 298.00 已付款", .home),
            ("電費退款 HKD 200.00 已入賬", .home),
            ("電費補貼 HKD 1,000.00 已入賬", .salary),
            ("寬頻月費 HKD 298.00 已付款", .home),
            ("商舖水電費 HKD 2,500.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["中國移動香港", "網上行", "電費", "寬頻月費"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["電費退款", "電費補貼",
                         "上網費津貼", "陳大文", "中電員工薪金"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：電費已入賬／存入／到帳／轉
        // 入唔係支出商戶，捷徑 fallback 唔可以當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "電費" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("電費" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("電費退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("電費補貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("中電員工薪金"))
        for title in ["中電", "電費", "寬頻"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 電費／寬頻退款轉賬成功係外部收支，唔係強轉
        // 賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "電費 HKD 456.78 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "電費退款 HKD 200.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "電費",
            message: "電費 HKD 456.78 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "電費退款",
            message: "電費退款 HKD 200.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseUtilitiesEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("中電 HKD 456.78 已扣賬",
             45678, "中電", .home, .expense),
            ("中國移動香港 HKD 188.00 已扣賬",
             18800, "中國移動香港", .home, .expense),
            // 裸網上行簡寫預設支出，唔係轉賬待確認。
            ("網上行 HKD 298.00",
             29800, "網上行", .home, .expense),
            ("水務署 HKD 320.50 已付款",
             32050, "水務署", .home, .expense),
            ("煤氣費 HKD 210.00",
             21000, "煤氣費", .home, .expense),
            ("手提電話費 HKD 188.00",
             18800, "手提電話費", .home, .expense),
            ("漫遊費 HKD 88.00 已扣賬",
             8800, "漫遊費", .home, .expense),
            // 寬頻轉賬成功係俾供應商，唔係自己戶口轉
            // 賬。
            ("寬頻月費 HKD 298.00 轉賬成功",
             29800, "寬頻月費", .home, .expense),
            // 寬頻登記簡寫入面嘅「登記」唔係推廣。
            ("寬頻登記 HKD 298.00",
             29800, "寬頻", .home, .expense),
            ("AlipayHK\n付款成功\n商戶：香港寬頻\n金額：HK$298.00",
             29800, "香港寬頻", .home, .expense),
            // 零售商戶順便提電費照跟商戶表；豐澤買煤氣
            // 爐係購物唔係煤氣費。
            ("惠康買嘢交電費 HKD 68.00 已付款",
             6800, "惠康", .supermarket, .expense),
            ("豐澤買煤氣爐 HKD 3,980.00 已付款",
             398000, "豐澤", .shopping, .expense),
            // 電費／寬頻／品牌退款退回係收入，跟返家居
            // 水電。
            ("電費退款 HKD 200.00 已入賬",
             20000, "電費退款", .home, .income),
            ("寬頻退款 HKD 298.00",
             29800, "寬頻退款", .home, .income),
            ("中電退款 HKD 150.00 已入賬",
             15000, "中電", .home, .income),
            ("電費按金退回 HKD 800.00 已入賬",
             80000, "電費按金退回", .home, .income),
            ("租客水電費 HKD 600.00 已入賬",
             60000, "租客水電費", .home, .income),
            // 電費補貼／員工薪金係收入，唔係電費支出。
            ("電費補貼 HKD 1,000.00 已入賬",
             100000, "電費補貼", .salary, .income),
            ("中電員工薪金 HKD 30,000.00 已入賬",
             3000000, "中電", .salary, .income),
            ("上網費津貼 HKD 1,600.00 已入賬",
             160000, "上網費津貼", .salary, .income),
            // 供應商收到電費入賬／存入係供應商收入。
            ("電費 HKD 300.00 已入賬",
             30000, "電費", .home, .income),
            ("電費 HKD 300.00 存入",
             30000, "電費", .home, .income),
            // 商用營運雜費。
            ("商舖水電費 HKD 2,500.00 已付款",
             250000, "商舖水電費", .misc, .expense),
            // 電動車充電照舊交通，唔俾電字眼搶做家居。
            ("電動車充電 HKD 120.00 已扣賬",
             12000, "電動車充電", .transport, .expense),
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

    // MARK: - 預算／報價／未付／免費寬頻／補貼未領：錢未郁唔入帳

    func testUtilitiesNoticesAndPromoIgnored() {
        let ignored = [
            "電費預算 HKD 1,000.00",
            "水電預算 HKD 1,000.00",
            "預計電費 HKD 1,000.00",
            "寬頻報價 HKD 298.00",
            "電費未付 HKD 456.78",
            "累計水電開支 HKD 12,000.00",
            "免費寬頻 HKD 298.00",
            "寬頻未用 HKD 298.00",
            "電費積分 HKD 50.00",
            "電費補貼未領取 HKD 1,000.00",
            "電費付款失敗：電費 HKD 456.78 未能扣賬",
            // 真推廣照忽略，電費字眼唔可以做免死金牌。
            "電費優惠 HKD 500.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬電費同電費預算，入帳電費嗰
        // 筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "電費 HKD 456.78 已扣賬，電費預算 HKD 1,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 45678)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "電費")
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 匯入：水電分類預設建議按性質分

    func testCSVUtilitiesCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,456.78,HKD,456.78,電費,銀行,,,,,,,電費
        2026-09-02 12:00,expense,800.00,HKD,800.00,水電費,銀行,,,,,,,水電費
        2026-09-03 12:00,expense,298.00,HKD,298.00,寬頻費,銀行,,,,,,,寬頻費
        2026-09-04 12:00,expense,188.00,HKD,188.00,電話費,銀行,,,,,,,電話費
        2026-09-05 12:00,expense,456.78,HKD,456.78,中電,銀行,,,,,,,中電
        2026-09-06 12:00,income,200.00,HKD,200.00,電費退款,銀行,,,,,,,電費退款
        2026-09-07 12:00,expense,2500.00,HKD,2500.00,商舖水電費,銀行,,,,,,,商舖水電費
        2026-09-08 12:00,income,1000.00,HKD,1000.00,電費補貼,銀行,,,,,,,電費補貼
        2026-09-09 12:00,income,1600.00,HKD,1600.00,上網費津貼,銀行,,,,,,,上網費津貼
        2026-09-10 12:00,expense,298.00,HKD,298.00,香港寬頻,銀行,,,,,,,香港寬頻
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .home, .home, .home,
            .home, .home, .home,
            .misc, .salary, .salary, .home
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「水電費」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "水電費", icon: "💡", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[1], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "水電費")
    }

    // MARK: - 統計：水電支出、退款收入、補貼唔計支出

    func testUtilitiesStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(45600, "中電", .expense, .home),
            txn(29800, "香港寬頻", .expense, .home),
            txn(6800, "太興", .expense, .dining),
            txn(20000, "電費退款", .income, .home),
            txn(100000, "電費補貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 120000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 82200)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 75400)
    }

    // MARK: - LocalAI：水電開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年水電開支
    /// 918（1 月中電 100＋12 月電費 200＋香港寬頻
    /// 298＋水務署 320，待確認／未來日期唔計）；今
    /// 年電費寬頻退款 80。太興餐飲同電費補貼（薪
    /// 金）唔計入水電主題。
    func testLocalAIUtilitiesTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "中電",
                    amountMinor: 10000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 5), merchant: "電費",
                    amountMinor: 20000, direction: .expense,
                    category: .home, note: "中電電費"),
            seedTxn(date(2026, 12, 6), merchant: "香港寬頻",
                    amountMinor: 29800, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 7), merchant: "水務署",
                    amountMinor: 32000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 8), merchant: "電費退款",
                    amountMinor: 5000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 9), merchant: "寬頻退款",
                    amountMinor: 3000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 10), merchant: "中電",
                    amountMinor: 50000, direction: .expense,
                    category: .home, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "中電",
                    amountMinor: 50000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "電費補貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年水電開支幾多？")
        XCTAssertTrue(expense.contains("HKD 918.00") && expense.contains("4 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月電費使咗幾多？").contains("HKD 200.00"))
        // 明講種類只計嗰種，唔俾全部水電總額答非所
        // 問。
        XCTAssertTrue(answer("今年電費幾多？").contains("HKD 300.00"))
        XCTAssertTrue(answer("今年寬頻幾多？").contains("HKD 298.00"))
        XCTAssertTrue(answer("今年水費幾多？").contains("HKD 320.00"))
        XCTAssertTrue(answer("今年電費退款幾多？").contains("HKD 80.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年電費幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much utilities expense this year?")
                .contains("HKD 918.00"))
    }
}
