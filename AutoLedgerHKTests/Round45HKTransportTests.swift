import XCTest
@testable import AutoLedgerHK

/// Round45：香港日常交通（港鐵輕鐵機場快綫、九巴龍
/// 運城巴嶼巴、專線紅色綠色小巴、電車叮叮、天星小
/// 輪新渡輪珀麗灣街渡、的士飛的 Uber、機場跨境巴
/// 士港珠澳金巴、高鐵、穿梭接駁巴士、共享單車、車
/// 費交通費乘車通勤、港鐵全月通都會票九巴電車天星
/// 月票、車費月票退款、交通補貼車船津貼、司機收
/// 入）。分類慣例：唔開新分類，按性質分——日常交通
/// 車費月票一律交通、的士車租小巴租金車隊人工雜
/// 費、交通補貼車船津貼司機收入薪金、退款跟返交
/// 通；婚車校巴外傭交通費寵物的士救護車 Uber Eats
/// 照舊跟原本慣例，八達通增值照舊交通轉賬。以前嘅
/// 缺口：輕鐵／嶼巴／專線小巴／新渡輪／街渡／金巴
/// ／高鐵／飛的／穿梭巴士／交通補貼全 repo 零命
/// 中（裸輕鐵專線小巴未知商戶＋其他＋轉賬待確
/// 認）、車費交通費月票分類表冇（跌做其他）、裸車
/// 費退款變轉賬待確認、車費轉賬成功變自己戶口轉
/// 賬、車費預算免費乘車交通補貼未領取提早入帳雙重
/// 計算、車費港鐵巴士問法 LocalAI 認唔到、Uber
/// Eats 俾 uber 字眼搶做交通。
final class Round45HKTransportTests: XCTestCase {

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

    // MARK: - 日常交通按性質分類，補貼司機收入歸薪金

    func testTransportCategoriesByNature() {
        assertCategories([
            // 營運商／品牌：交通。
            ("港鐵", .transport), ("輕鐵", .transport),
            ("機場快綫", .transport),
            ("九巴", .transport), ("龍運巴士", .transport),
            ("城巴", .transport), ("嶼巴", .transport),
            ("專線小巴", .transport),
            ("紅色小巴", .transport),
            ("綠色小巴", .transport),
            ("香港電車", .transport), ("叮叮", .transport),
            ("天星小輪", .transport),
            ("新渡輪", .transport),
            ("珀麗灣客運", .transport),
            ("街渡", .transport), ("渡輪", .transport),
            ("的士", .transport), ("飛的", .transport),
            ("機場巴士", .transport),
            ("跨境巴士", .transport),
            ("港珠澳金巴", .transport), ("金巴", .transport),
            ("高鐵", .transport),
            ("穿梭巴士", .transport),
            ("接駁巴士", .transport),
            ("共享單車", .transport),
            ("MTR", .transport), ("KMB", .transport),
            ("Citybus", .transport),
            ("Star Ferry", .transport),
            ("HKTaxi", .transport), ("Uber", .transport),
            ("minibus", .transport),
            // 車費泛稱／票證月票：交通。
            ("車費", .transport), ("交通費", .transport),
            ("乘車費", .transport), ("通勤費", .transport),
            ("交通開支", .transport),
            ("公共交通", .transport),
            ("港鐵全月通", .transport),
            ("全月通", .transport),
            ("港鐵都會票", .transport),
            ("都會票", .transport),
            ("港鐵日票", .transport),
            ("九巴月票", .transport),
            ("電車月票", .transport),
            ("天星小輪月票", .transport),
            ("月票", .transport),
            ("車票", .transport), ("船票", .transport),
            ("學生乘車", .transport),
            ("學生車費", .transport),
            ("長者乘車", .transport),
            ("復康巴士", .transport),
            ("transport expense", .transport),
            ("monthly pass", .transport),
            // 營運開支雜費。
            ("的士車租", .misc), ("的士租金", .misc),
            ("小巴租金", .misc), ("小巴牌照費", .misc),
            ("車隊租金", .misc),
            ("巴士公司人工", .misc),
            // 退款跟返開支分類交通。
            ("車費退款", .transport),
            ("月票退款", .transport),
            ("港鐵退款", .transport),
            ("的士退款", .transport),
            // 補貼／司機收入係收入，歸薪金唔歸交通。
            ("交通補貼", .salary),
            ("公共交通費用補貼", .salary),
            ("車船津貼", .salary),
            ("交通津貼", .salary),
            ("的士司機收入", .salary),
            ("巴士司機收入", .salary),
            ("小巴司機工資", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 婚車社交、校巴教育、外傭交通費家居、寵物
            // 的士雜費、救護車醫療、Uber Eats 餐飲、旅遊
            // 保險家居、信用卡還款，全部唔俾交通搶走。
            ("婚車", .social),
            ("校巴費", .education),
            ("外傭交通費", .home),
            ("寵物的士", .misc),
            ("救護車費", .medical),
            ("Uber Eats", .dining),
            ("旅遊保險", .home),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買嘢順便提港鐵站照歸
        // 超市、便利店買八達通照歸便利店、星巴克搭的
        // 士照歸餐飲。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買嘢去港鐵站 HKD 68.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "7-Eleven",
                message: "7-Eleven買八達通 HKD 150.00 已付款"),
            .convenience)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "星巴克",
                message: "星巴克搭的士 HKD 45.00 已付款"),
            .dining)
        // 車費退款跟返開支分類交通，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "車費退款",
                message: "車費退款 HKD 12.00 已入賬"),
            .transport)
        // 營運商收到車費入賬係供應商收入，分類照歸交
        // 通，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "車費", message: "車費 HKD 300.00 已入賬"),
            .transport)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("輕鐵 HKD 7.00 已扣賬", .transport),
            ("專線小巴 HKD 12.00 已付款", .transport),
            ("車費退款 HKD 12.00 已入賬", .transport),
            ("交通補貼 HKD 400.00 已入賬", .salary),
            ("月票 HKD 430.00 已付款", .transport),
            ("的士車租 HKD 5,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["輕鐵", "專線小巴", "車費", "月票"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["車費退款", "交通補貼",
                         "車船津貼", "陳大文", "的士司機收入"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：車費已入賬／存入／到帳／轉
        // 入唔係支出商戶，捷徑 fallback 唔可以當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "車費" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("車費" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("車費退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("交通補貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("的士司機收入"))
        for title in ["輕鐵", "車費", "月票"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 車費／月票退款轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "車費 HKD 12.50 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "車費退款 HKD 12.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "車費",
            message: "車費 HKD 12.50 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "車費退款",
            message: "車費退款 HKD 12.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseTransportEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("輕鐵 HKD 7.00 已扣賬",
             700, "輕鐵", .transport, .expense),
            // 裸小巴簡寫預設支出，唔係轉賬待確認。
            ("專線小巴 HKD 12.00",
             1200, "專線小巴", .transport, .expense),
            ("天星小輪 HKD 5.00 已付款",
             500, "天星小輪", .transport, .expense),
            ("新渡輪 HKD 28.10 已扣賬",
             2810, "新渡輪", .transport, .expense),
            ("金巴 HKD 65.00 已付款",
             6500, "金巴", .transport, .expense),
            ("高鐵車票 HKD 220.00 已付款",
             22000, "高鐵", .transport, .expense),
            ("車費 HKD 12.50",
             1250, "車費", .transport, .expense),
            ("交通費 HKD 800.00 已付款",
             80000, "交通費", .transport, .expense),
            // 車費／月票轉賬成功係俾營運商，唔係自己戶
            // 口轉賬。
            ("車費 HKD 12.50 轉賬成功",
             1250, "車費", .transport, .expense),
            ("月票 HKD 430.00 轉賬成功",
             43000, "月票", .transport, .expense),
            // 月票登記簡寫入面嘅「登記」唔係推廣。
            ("港鐵月票登記 HKD 430.00",
             43000, "港鐵", .transport, .expense),
            ("AlipayHK\n付款成功\n商戶：九巴\n金額：HK$9.80",
             980, "九巴", .transport, .expense),
            // 的士去醫院係車費交通，唔係醫療。
            ("的士去醫院 HKD 80.00 已付款",
             8000, "的士", .transport, .expense),
            // 車費／月票／品牌退款退回係收入，跟返交
            // 通。
            ("車費退款 HKD 12.00 已入賬",
             1200, "車費退款", .transport, .income),
            ("月票退款 HKD 430.00",
             43000, "月票退款", .transport, .income),
            ("港鐵退款 HKD 12.50 已入賬",
             1250, "港鐵退款", .transport, .income),
            // 交通補貼／司機收入係收入，唔係車費支出。
            ("交通補貼 HKD 400.00 已入賬",
             40000, "交通補貼", .salary, .income),
            ("的士司機收入 HKD 20,000.00 已入賬",
             2000000, "的士司機收入", .salary, .income),
            ("車船津貼 HKD 600.00 已入賬",
             60000, "車船津貼", .salary, .income),
            // 營運商收到車費入賬／存入係供應商收入。
            ("車費 HKD 300.00 已入賬",
             30000, "車費", .transport, .income),
            ("車費 HKD 300.00 存入",
             30000, "車費", .transport, .income),
            // 營運車租雜費。
            ("的士車租 HKD 5,000.00 已付款",
             500000, "的士車租", .misc, .expense),
            // 零售商戶順便提交通照跟商戶表；Uber Eats
            // 係外賣餐飲唔係的士交通。
            ("惠康買嘢去港鐵站 HKD 68.00 已付款",
             6800, "惠康", .supermarket, .expense),
            ("Uber Eats HKD 128.00 已付款",
             12800, "Uber", .dining, .expense),
            ("救護車費 HKD 300.00 已付款",
             30000, "救護車費", .medical, .expense),
            // 去港鐵站八達通增值照舊交通轉賬。
            ("八達通增值去港鐵站 HKD 200.00",
             20000, "八達通", .transport, .transfer),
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

    // MARK: - 預算／報價／未付／免費乘車／月票未用／補貼未領：錢未郁唔入帳

    func testTransportNoticesAndPromoIgnored() {
        let ignored = [
            "車費預算 HKD 1,000.00",
            "交通預算 HKD 1,000.00",
            "預計車費 HKD 1,000.00",
            "月票報價 HKD 430.00",
            "車費未付 HKD 12.50",
            "累計交通開支 HKD 12,000.00",
            "免費乘車 HKD 12.00",
            "月票未用 HKD 430.00",
            "乘車積分 HKD 50.00",
            "交通補貼未領取 HKD 400.00",
            "車費付款失敗：車費 HKD 12.50 未能扣賬",
            // 真推廣照忽略，車費字眼唔可以做免死金牌。
            "車費優惠 HKD 500.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬車費同車費預算，入帳車費嗰
        // 筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "車費 HKD 12.50 已扣賬，車費預算 HKD 1,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1250)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "車費")
            XCTAssertEqual(parsed.category, .transport)
        }
    }

    // MARK: - CSV 匯入：交通分類預設建議按性質分

    func testCSVTransportCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,12.50,HKD,12.50,車費,銀行,,,,,,,車費
        2026-09-02 12:00,expense,800.00,HKD,800.00,交通費,銀行,,,,,,,交通費
        2026-09-03 12:00,expense,430.00,HKD,430.00,月票,銀行,,,,,,,月票
        2026-09-04 12:00,expense,9.80,HKD,9.80,巴士,銀行,,,,,,,巴士
        2026-09-05 12:00,expense,78.00,HKD,78.00,的士,銀行,,,,,,,的士
        2026-09-06 12:00,income,12.00,HKD,12.00,車費退款,銀行,,,,,,,車費退款
        2026-09-07 12:00,expense,5000.00,HKD,5000.00,的士車租,銀行,,,,,,,的士車租
        2026-09-08 12:00,income,400.00,HKD,400.00,交通補貼,銀行,,,,,,,交通補貼
        2026-09-09 12:00,income,600.00,HKD,600.00,車船津貼,銀行,,,,,,,車船津貼
        2026-09-10 12:00,expense,12.50,HKD,12.50,港鐵,銀行,,,,,,,港鐵
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .transport, .transport, .transport,
            .transport, .transport, .transport,
            .misc, .salary, .salary, .transport
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「交通費」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "交通費", icon: "🚇", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[1], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "交通費")
    }

    // MARK: - 統計：交通支出、退款收入、補貼唔計支出

    func testTransportStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(1250, "港鐵", .expense, .transport),
            txn(980, "九巴", .expense, .transport),
            txn(6800, "太興", .expense, .dining),
            txn(1200, "車費退款", .income, .transport),
            txn(40000, "交通補貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 41200)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 9030)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .dining)
        XCTAssertEqual(categories.first?.total, 6800)
    }

    // MARK: - LocalAI：交通開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年交通開支
    /// 800（1 月港鐵 200＋12 月九巴 100＋的士 80＋港
    /// 鐵全月通 430 已計入港鐵月票……見下面逐筆：港
    /// 鐵 200＋九巴 100＋的士 80＋全月通 420＝800，
    /// 待確認／未來日期唔計）；今年車費退款 24。太興
    /// 餐飲同交通補貼（薪金）唔計入交通主題。
    func testLocalAITransportTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "港鐵",
                    amountMinor: 20000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 5), merchant: "九巴",
                    amountMinor: 10000, direction: .expense,
                    category: .transport, note: "巴士車費"),
            seedTxn(date(2026, 12, 6), merchant: "的士",
                    amountMinor: 8000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 7), merchant: "港鐵全月通",
                    amountMinor: 42000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 8), merchant: "車費退款",
                    amountMinor: 1200, direction: .income,
                    category: .transport),
            seedTxn(date(2026, 12, 9), merchant: "月票退款",
                    amountMinor: 1200, direction: .income,
                    category: .transport),
            seedTxn(date(2026, 12, 10), merchant: "港鐵",
                    amountMinor: 50000, direction: .expense,
                    category: .transport, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "港鐵",
                    amountMinor: 50000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "交通補貼",
                    amountMinor: 40000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年交通開支幾多？")
        XCTAssertTrue(expense.contains("HKD 800.00") && expense.contains("4 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月車費使咗幾多？").contains("HKD 600.00"))
        // 明講種類只計嗰種，唔俾全部交通總額答非所
        // 問。
        XCTAssertTrue(answer("今年港鐵幾多？").contains("HKD 620.00"))
        XCTAssertTrue(answer("今年巴士幾多？").contains("HKD 100.00"))
        XCTAssertTrue(answer("今年的士幾多？").contains("HKD 80.00"))
        XCTAssertTrue(answer("今年車費退款幾多？").contains("HKD 24.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年車費幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much transport expenses this year?")
                .contains("HKD 800.00"))
    }
}
