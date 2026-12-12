import XCTest
@testable import AutoLedgerHK

/// Round32：香港副業（二手轉賣／Carousell 賣出／代購團購／
/// 市集擺檔／手作寄賣／YouTube 廣告收益／直播打賞／補習
/// 教琴／寵物托管放狗／出租相機器材收入，入貨成本／檔租
/// 攤位費／寄賣佣金／順豐寄貨開支）。分類慣例：唔開新
/// 分類，副業收入同兼職收入一樣歸薪金，營運開支歸雜費
/// （跟 Round21）；Carousell 裸名買嘢照舊購物、補習費
/// 照舊教育、慈善義賣照舊雜費、賣出股票照舊轉賬。以前
/// 嘅缺口：副業用詞全 repo 零命中跌做其他＋未知商戶、
/// 裸副業變轉賬待確認、補習收入俾教育搶走、廣告收益俾
/// 訂閱搶走兼俾推廣判斷吞咗、入貨轉賬成功判自己戶口
/// 轉賬、收入目標／預計收益／上架售價提早入帳雙重計算。
final class Round32HKSideHustleTests: XCTestCase {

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

    // MARK: - 副業收入歸薪金、營運開支歸雜費

    func testSideHustleIncomeSalaryExpenseMisc() {
        assertCategories([
            ("副業收入", .salary), ("副業", .salary),
            ("二手轉賣收入", .salary), ("轉賣收入", .salary),
            ("轉售收入", .salary), ("賣出收入", .salary),
            ("代購收入", .salary), ("團購收入", .salary),
            ("市集收入", .salary), ("擺檔收入", .salary),
            ("手作收入", .salary), ("寄賣收入", .salary),
            ("廣告收益", .salary), ("頻道收益", .salary),
            ("直播打賞", .salary), ("補習收入", .salary),
            ("教琴收入", .salary), ("寵物托管收入", .salary),
            ("放狗收入", .salary), ("出租相機收入", .salary),
            ("副業開支", .misc), ("副業成本", .misc),
            ("入貨成本", .misc), ("入貨", .misc),
            ("檔租", .misc), ("市集檔租", .misc),
            ("攤位費", .misc), ("寄賣佣金", .misc),
            ("平台手續費", .misc), ("順豐寄貨", .misc),
            ("順豐速運", .misc), ("代購成本", .misc),
            ("團購成本", .misc), ("手作材料", .misc),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // Carousell 裸名買嘢購物、補習費教育、慈善義賣
            // 雜費、信用卡還款其他，全部照舊。
            ("Carousell", .shopping), ("旋轉拍賣", .shopping),
            ("補習社", .education), ("慈善義賣", .misc),
            ("信用卡還款", .other), ("惠康", .supermarket),
        ])
        // 賣出收入唔俾 Carousell 購物商戶名搶走，歸薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Carousell",
                message: "Carousell 賣出收入 HKD 500.00 已入賬"),
            .salary)
        // 廣告收益唔俾 YouTube 訂閱商戶名搶走，歸薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "YouTube",
                message: "YouTube 廣告收益 HKD 1,200.00 已入賬"),
            .salary)
        // 商戶名優先過全文：惠康買手作材料照歸超市、
        // 誠品買副業書照歸教育（跟 Round18–31 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買手作材料 HKD 100.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "副業書 HKD 180.00 已付款，商戶：誠品書店"),
            .education)
        // 入貨退款跟返開支分類雜費，唔變薪金收入分類。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "入貨成本", message: "入貨成本退款 HKD 1,000.00 已入賬"),
            .misc)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("副業收入 HKD 2,000.00 已入賬", .salary),
            ("補習收入 HKD 3,000.00 已入賬", .salary),
            ("廣告收益 HKD 1,200.00 已入賬", .salary),
            ("入貨成本 HKD 3,000.00 已付款", .misc),
            ("檔租 HKD 800.00 已扣賬", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 入貨／檔租係支出商戶；副業收入／廣告收益唔係。
        for merchant in ["入貨成本", "入貨", "檔租", "副業開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["副業收入", "廣告收益", "補習收入", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("副業收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("廣告收益"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("入貨退款"))
        // 裸入貨／檔租／副業開支唔係收入，捷徑 fallback
        // 唔可以當收入。
        for title in ["入貨成本", "檔租", "副業開支"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 副業收入／入貨轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "副業收入 HKD 2,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "入貨成本 HKD 3,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 副業收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "副業收入",
            message: "副業收入 HKD 2,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "入貨成本",
            message: "入貨成本 HKD 3,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseSideHustleEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 副業收入入賬係薪金收入，商戶抽得到。
            ("副業收入 HKD 2,000.00 已入賬",
             200000, "副業收入", .salary, .income),
            // 裸副業簡寫預設收入，唔係轉賬待確認。
            ("副業 HKD 1,500.00",
             150000, "副業", .salary, .income),
            // 買家轉賬成功係收入，唔係自己戶口轉賬。
            ("副業收入 HKD 2,000.00 轉賬成功",
             200000, "副業收入", .salary, .income),
            // Carousell 賣出收入唔俾購物搶走；裸名買嘢照舊購物。
            ("Carousell 賣出收入 HKD 500.00 已入賬",
             50000, "Carousell", .salary, .income),
            ("Carousell HKD 300.00 已付款",
             30000, "Carousell", .shopping, .expense),
            // 補習收入唔俾教育搶走。
            ("補習收入 HKD 3,000.00 已入賬",
             300000, "補習收入", .salary, .income),
            // 廣告收益簡寫唔俾推廣判斷吞咗；YouTube 廣告
            // 收益唔俾訂閱搶走。
            ("廣告收益 HKD 1,200.00",
             120000, "廣告收益", .salary, .income),
            ("YouTube 廣告收益 HKD 1,200.00 已入賬",
             120000, "廣告收益", .salary, .income),
            ("代購收入 HKD 900.00 已入賬",
             90000, "代購收入", .salary, .income),
            // 明細總收入／入貨成本／實收揀實收。
            ("副業收入明細：總收入 HKD 3,000.00，扣除入貨成本 HKD 1,000.00，實收 HKD 2,000.00 已入賬",
             200000, "副業收入", .salary, .income),
            // 入貨／檔租轉賬成功係雜費支出，唔係自己轉賬。
            ("入貨成本 HKD 3,000.00 轉賬成功",
             300000, "入貨成本", .misc, .expense),
            ("檔租 HKD 800.00",
             80000, "檔租", .misc, .expense),
            ("市集檔租 HKD 800.00 已付款",
             80000, "市集檔租", .misc, .expense),
            ("代購成本 HKD 700.00 已付款",
             70000, "代購成本", .misc, .expense),
            // 入貨退款係收入，跟返雜費分類。
            ("入貨成本退款 HKD 1,000.00 已入賬",
             100000, "入貨成本", .misc, .income),
            // 副業課程係教育支出，唔俾副業收入判斷吞咗。
            ("副業課程 HKD 4,800.00 已付款",
             480000, "副業", .education, .expense),
            // 慈善義賣照舊 Round31 雜費支出。
            ("慈善義賣 HKD 500.00 已付款",
             50000, "慈善義賣", .misc, .expense),
            // 賣出股票照舊 Round24 本金轉賬，唔係副業收入。
            ("賣出股票 HKD 50,000.00 已入賬",
             5000000, "賣出股票", .other, .transfer),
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

    // MARK: - 目標／預計／待收款／售價／累計／推廣：錢未郁唔入帳

    func testSideHustleNoticesAndPromoIgnored() {
        let ignored = [
            // 收入目標／預計收益係未收嘅錢。
            "副業收入目標 HKD 100,000.00",
            "預計廣告收益 HKD 5,000.00",
            "預計副業收入 HKD 5,000.00",
            // 待收款未到賬。
            "副業收入待收款 HKD 2,000.00",
            // 上架售價係標價，唔係賣出收款。
            "Carousell 上架售價 HKD 800.00",
            // 累計副業收入快照唔係交易。
            "累計副業收入 HKD 50,000.00",
            // 檔租未繳錢未郁。
            "檔租未繳 HKD 800.00",
            // 入貨扣款失敗錢未郁。
            "入貨失敗：入貨成本 HKD 3,000.00 未能扣賬",
            // 真推廣照忽略，副業字眼唔可以做免死金牌。
            "副業優惠 HKD 100.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫目標同已入賬本月收入，入帳本月嗰筆。
        switch BankMessageParser.parse(
            "副業收入目標 HKD 100,000.00，本月副業收入 HKD 2,000.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 200000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.category, .salary)
        }
    }

    // MARK: - CSV 匯入：副業分類預設建議薪金／雜費

    func testCSVSideHustleCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,income,2000.00,HKD,2000.00,副業,銀行,,,,,,,副業收入
        2026-12-02 12:00,income,1200.00,HKD,1200.00,廣告收益,銀行,,,,,,,廣告收益
        2026-12-03 12:00,income,3000.00,HKD,3000.00,補習收入,銀行,,,,,,,補習收入
        2026-12-04 12:00,expense,3000.00,HKD,3000.00,入貨,銀行,,,,,,,入貨成本
        2026-12-05 12:00,expense,800.00,HKD,800.00,檔租,銀行,,,,,,,檔租
        2026-12-06 12:00,expense,500.00,HKD,500.00,副業開支,銀行,,,,,,,副業開支
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        let expected: [ExpenseCategory] = [
            .salary, .salary, .salary, .misc, .misc, .misc
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「副業」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "副業", icon: "💼", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "副業")
    }

    // MARK: - 統計：副業收入、入貨檔租支出、轉賬唔計

    func testSideHustleStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(200000, "副業收入", .income, .salary),
            txn(120000, "廣告收益", .income, .salary),
            txn(300000, "入貨成本", .expense, .misc),
            txn(80000, "檔租", .expense, .misc),
            txn(100000, "副業儲蓄轉賬", .transfer, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 320000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 380000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .misc)
        XCTAssertEqual(categories.first?.total, 380000)
    }

    // MARK: - LocalAI：副業收入／副業開支主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年副業收入 4,200
    /// （1 月副業收入 1,000＋12 月副業收入 2,000＋廣告收益
    /// 1,200，待確認／未來日期唔計）；今年副業開支 3,800
    /// （入貨成本 3,000＋檔租 800）。正職薪金唔計入。
    func testLocalAISideHustleTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "副業收入",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 5), merchant: "副業收入",
                    amountMinor: 200000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 6), merchant: "廣告收益",
                    amountMinor: 120000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 7), merchant: "入貨成本",
                    amountMinor: 300000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 8), merchant: "檔租",
                    amountMinor: 80000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 10), merchant: "副業收入",
                    amountMinor: 50000, direction: .income,
                    category: .salary, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "副業收入",
                    amountMinor: 50000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let income = answer("今年副業收入幾多？")
        XCTAssertTrue(income.contains("HKD 4,200.00") && income.contains("3 筆"),
                      "實際：\(income)")
        XCTAssertTrue(answer("今個月副業收入幾多？").contains("HKD 3,200.00"))
        XCTAssertTrue(answer("今年副業開支幾多？").contains("HKD 3,800.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年副業收入幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much side hustle income this year?")
                .contains("HKD 4,200.00"))
    }
}
