import XCTest
@testable import AutoLedgerHK

/// Round57：香港薪金深挖（唔重複 Round15 稅務強
/// 積金薪金嗰套：日薪時薪週薪、三糧、勤工獎全勤
/// 獎、職津在職家庭津貼傷殘津貼、離職補償工傷補
/// 償、年假假期薪酬、OT費、夜班輪班危險駐外制服
/// 洗衣電話津貼、英文 overtime/severance/double
/// pay、人工成本招聘費）。分類按性質分，唔開新分
/// 類——僱主／政府俾嘅收入一律薪金、僱主俾出去嘅
/// 人工成本招聘費一律雜費；強積金供款薪俸稅其他、
/// 外傭人工家居、兼職人工雜費、證券地產佣金投資
/// 家居、人工智能唔係人工、薪金貸款債務、惠康裸
/// 名照舊跟商戶。以前日薪時薪週薪三糧勤工獎全勤
/// 獎職津離職補償工傷補償 OT費同英文寫法入賬跌
/// 其他／轉賬待確認、裸薪金花紅冇商戶抽取、薪金
/// 轉賬成功變自己戶口轉賬、薪金預算未出糧加薪通
/// 知未收款提早入帳雙重計算、今年花紅／加班費／
/// 佣金問法 LocalAI 答薪金分類總額答非所問。
final class Round57HKSalaryTests: XCTestCase {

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

    // MARK: - 薪金花紅津貼補償薪金、人工成本招聘費雜費

    func testSalaryCategoriesByNature() {
        assertCategories([
            // 泛稱／糧期寫法／花紅獎金：薪金。
            ("薪金", .salary),
            ("工資", .salary),
            ("出糧", .salary),
            ("月薪", .salary),
            ("日薪", .salary),
            ("時薪", .salary),
            ("週薪", .salary),
            ("雙糧", .salary),
            ("三糧", .salary),
            ("花紅", .salary),
            ("年終花紅", .salary),
            ("表現花紅", .salary),
            ("獎金", .salary),
            ("績效獎金", .salary),
            ("佣金", .salary),
            ("底薪", .salary),
            ("基本薪金", .salary),
            ("薪酬", .salary),
            ("勤工獎", .salary),
            ("全勤獎", .salary),
            ("加班費", .salary),
            ("OT費", .salary),
            // 津貼／政府資助：薪金。
            ("夜班津貼", .salary),
            ("輪班津貼", .salary),
            ("危險津貼", .salary),
            ("駐外津貼", .salary),
            ("制服津貼", .salary),
            ("洗衣津貼", .salary),
            ("電話津貼", .salary),
            ("在職家庭津貼", .salary),
            ("職津", .salary),
            ("傷殘津貼", .salary),
            ("交通津貼", .salary),
            ("膳食津貼", .salary),
            ("房屋津貼", .salary),
            // 離職／假期／病假補償：薪金。
            ("遣散費", .salary),
            ("長期服務金", .salary),
            ("代通知金", .salary),
            ("離職補償", .salary),
            ("工傷補償", .salary),
            ("年假薪酬", .salary),
            ("假期薪酬", .salary),
            ("病假津貼", .salary),
            ("預支薪金", .salary),
            ("薪金收入", .salary),
            ("工資收入", .salary),
            ("花紅收入", .salary),
            // 英文寫法：薪金。
            ("salary", .salary),
            ("payroll", .salary),
            ("overtime pay", .salary),
            ("severance pay", .salary),
            ("double pay", .salary),
            ("sick pay", .salary),
            ("holiday pay", .salary),
            // 僱主俾出去：雜費。
            ("人工成本", .misc),
            ("薪金支出", .misc),
            ("工資支出", .misc),
            ("人工支出", .misc),
            ("員工人工", .misc),
            ("外判人工", .misc),
            ("招聘費", .misc),
            ("獵頭費", .misc),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 強積金薪俸稅其他、外傭人工家居、兼職人
            // 工雜費、地產佣金家居、惠康超市、陳大文
            // 其他、信用卡還款其他，全部唔俾薪金搶
            // 走。
            ("強積金供款", .other),
            ("薪俸稅", .other),
            ("外傭人工", .home),
            ("姐姐人工", .home),
            ("兼職人工", .misc),
            ("地產佣金", .home),
            ("惠康", .supermarket),
            ("陳大文", .other),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買薪金用品照歸超
        // 市、崇光買花紅禮品照歸購物。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買薪金用品 HKD 88.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "崇光",
                message: "崇光買花紅禮品 HKD 388.00 已付款"),
            .shopping)
        // 僱主俾錢分類跟性質：花紅已付款歸雜費，
        // 唔變收入分類。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "花紅", message: "花紅 HKD 20,000.00 已付款"),
            .misc)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("薪金 HKD 30,000.00 已入賬", .salary),
            ("日薪 HKD 800.00 已入賬", .salary),
            ("三糧 HKD 30,000.00 已入賬", .salary),
            ("職津 HKD 1,000.00 已入賬", .salary),
            ("離職補償 HKD 50,000.00 已入賬", .salary),
            ("人工成本 HKD 100,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["人工成本", "薪金支出", "招聘費", "獵頭費"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["薪金", "花紅", "日薪", "職津", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for title in ["薪金", "花紅", "日薪", "時薪", "三糧",
                      "勤工獎", "全勤獎", "職津", "離職補償",
                      "工傷補償", "OT費"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        for title in ["人工成本", "薪金支出", "招聘費",
                      "強積金供款", "薪俸稅"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 出糧轉賬成功係僱主俾自己，唔係強轉賬字
        // 眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "薪金 HKD 30,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "薪金",
            message: "薪金 HKD 30,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "人工成本",
            message: "人工成本 HKD 100,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseSalaryEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("薪金 HKD 30,000.00 已入賬",
             3000000, "未知商戶", .salary, .income),
            // 裸出糧簡寫預設收入，唔係轉賬；GH327：
            // 出糧係泛稱唔係僱主名，商戶未知＋待確認
            // （跟 Round15 規格）。
            ("出糧 HKD 30,000.00",
             3000000, "未知商戶", .salary, .income),
            // 薪金轉賬成功係僱主出糧，唔係自己戶口轉
            // 賬。
            ("薪金 HKD 30,000.00 轉賬成功",
             3000000, "未知商戶", .salary, .income),
            ("日薪 HKD 800.00 已入賬",
             80000, "日薪", .salary, .income),
            ("三糧 HKD 30,000.00 已入賬",
             3000000, "三糧", .salary, .income),
            ("勤工獎 HKD 500.00 已入賬",
             50000, "勤工獎", .salary, .income),
            ("職津 HKD 1,000.00 已入賬",
             100000, "職津", .salary, .income),
            ("離職補償 HKD 50,000.00 已入賬",
             5000000, "離職補償", .salary, .income),
            ("工傷補償 HKD 20,000.00 已入賬",
             2000000, "工傷補償", .salary, .income),
            ("AlipayHK\n收款成功\n商戶：薪金\n金額：HK$30,000.00",
             3000000, "未知商戶", .salary, .income),
            // 人工成本係僱主支出，歸雜費。
            ("人工成本 HKD 100,000.00 已付款",
             10000000, "人工成本", .misc, .expense),
            ("招聘費 HKD 10,000.00 已付款",
             1000000, "招聘費", .misc, .expense),
            // 明細同時寫薪金入賬同強積金供款，入賬薪
            // 金嗰筆，唔揀供款。
            ("薪金 HKD 30,000.00 已入賬，強積金供款 HKD 1,500.00",
             3000000, "未知商戶", .salary, .income),
            // 糧單實收贏底薪加班費（Round15 規格）；
            // GH327：基本薪金／加班費係泛稱，商戶未知。
            ("基本薪金 HKD 28,000.00，加班費 HKD 2,000.00，實收 HKD 30,000.00 已入賬",
             3000000, "未知商戶", .salary, .income),
            // 轉賬俾個人、備註裸薪金照舊轉賬（跟租金
            // 規格）。
            ("轉賬成功 HKD 30,000.00，收款人：陳大文，備註：薪金",
             3000000, "陳大文", .salary, .transfer),
            // 積分兌換薪金照舊轉賬＋其他，唔俾薪金搶
            // 做收入（跟 Round56 租金規格）。
            ("以積分兌換 HKD 100.00 薪金",
             10000, "未知商戶", .other, .transfer),
            ("overtime pay HKD 2,000.00 credited",
             200000, "未知商戶", .salary, .income),
            ("severance pay HKD 50,000.00 credited",
             5000000, "未知商戶", .salary, .income),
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

    // MARK: - 預算／未出糧／加薪通知／未收款：錢未郁唔入帳

    func testSalaryNoticesAndPromoIgnored() {
        let ignored = [
            "薪金預算 HKD 30,000.00",
            "預計薪金 HKD 30,000.00",
            "累計薪金 HKD 360,000.00",
            "未出糧 HKD 30,000.00",
            "薪金待領 HKD 30,000.00",
            "待收薪金 HKD 30,000.00",
            "欠薪 HKD 30,000.00",
            "加薪通知 HKD 2,000.00",
            "減薪通知 HKD 2,000.00",
            "花紅通知 HKD 20,000.00",
            "出糧日 HKD 30,000.00",
            "薪金申請中 HKD 30,000.00",
            "薪金入賬失敗 HKD 30,000.00",
            // 真推廣照忽略，薪金字眼唔可以做免死金
            // 牌。
            "薪金優惠 HKD 30,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已入賬薪金同薪金預算，入賬薪金
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "薪金 HKD 30,000.00 已入賬，薪金預算 HKD 35,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 3000000)
            XCTAssertEqual(parsed.direction, .income)
            // GH325/GH327：薪金係泛稱唔係僱主名。
            XCTAssertEqual(parsed.merchant, "未知商戶")
            XCTAssertEqual(parsed.category, .salary)
        }
    }

    // MARK: - CSV 匯入：薪金分類預設建議按性質分

    func testCSVSalaryCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,800.00,HKD,800.00,日薪,銀行,,,,,,,日薪
        2026-09-02 12:00,income,30000.00,HKD,30000.00,三糧,銀行,,,,,,,三糧
        2026-09-03 12:00,income,500.00,HKD,500.00,勤工獎,銀行,,,,,,,勤工獎
        2026-09-04 12:00,income,1000.00,HKD,1000.00,職津,銀行,,,,,,,職津
        2026-09-05 12:00,income,50000.00,HKD,50000.00,離職補償,銀行,,,,,,,離職補償
        2026-09-06 12:00,expense,100000.00,HKD,100000.00,人工成本,銀行,,,,,,,人工成本
        2026-09-07 12:00,expense,10000.00,HKD,10000.00,招聘費,銀行,,,,,,,招聘費
        2026-09-08 12:00,income,30000.00,HKD,30000.00,薪金收入,銀行,,,,,,,薪金收入
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .salary, .salary, .salary, .salary,
            .salary, .misc, .misc, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「薪金收入」分類：照用自訂，
        // 唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "薪金收入", icon: "💰", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[7], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "薪金收入")
    }

    // MARK: - 統計：薪金收入、人工成本支出唔計收入

    func testSalaryStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(3000000, "薪金", .income, .salary),
            txn(2000000, "花紅", .income, .salary),
            txn(6800, "太興", .expense, .dining),
            txn(10000000, "人工成本", .expense, .misc),
            txn(100000, "職津", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 5100000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 10006800)
        let categories = LedgerStats.categoryTotals(txns, direction: .income)
        XCTAssertEqual(categories.first?.category, .salary)
        XCTAssertEqual(categories.first?.total, 5100000)
    }

    // MARK: - LocalAI：花紅／加班費／佣金窄主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年薪金分
    /// 類收入 153,800（1 月薪金 30,000＋12 月薪金
    /// 30,000＋花紅 20,000＋雙糧 30,000＋三糧
    /// 30,000＋獎金 5,000＋加班費 2,000＋佣金
    /// 5,000＋職津 1,000＋日薪 800＋太興餐飲唔計；
    /// 待確認／未來日期唔計）。花紅窄主題
    /// 20,000＋30,000＋30,000＋5,000＝85,000。
    func testLocalAISalaryTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 5), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 6), merchant: "花紅",
                    amountMinor: 2000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 7), merchant: "雙糧",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 8), merchant: "三糧",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 9), merchant: "獎金",
                    amountMinor: 500000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 10), merchant: "加班費",
                    amountMinor: 200000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 10), merchant: "佣金",
                    amountMinor: 500000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 11), merchant: "職津",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 11), merchant: "日薪",
                    amountMinor: 80000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 12), merchant: "花紅",
                    amountMinor: 9999900, direction: .income,
                    category: .salary, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "薪金",
                    amountMinor: 9999900, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "人工成本",
                    amountMinor: 10000000, direction: .expense,
                    category: .misc),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 今年花紅窄主題 85,000，4 筆，唔係薪金分類
        // 總額。
        let bonus = answer("今年花紅幾多？")
        XCTAssertTrue(bonus.contains("HKD 85,000.00") && bonus.contains("4 筆"),
                      "實際：\(bonus)")
        XCTAssertTrue(answer("今個月花紅幾多？").contains("HKD 85,000.00"))
        XCTAssertTrue(answer("今年加班費幾多？").contains("HKD 2,000.00"))
        XCTAssertTrue(answer("今年佣金幾多？").contains("HKD 5,000.00"))
        // 今年薪金分類總額照舊包晒。
        XCTAssertTrue(answer("今年薪金幾多？").contains("HKD 153,800.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年花紅幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much bonus this year?")
                .contains("HKD 85,000.00"))
    }

    // MARK: - Round58 sweep 修 Round57：回贈／通知／品牌工資

    func testRound58SweepCashbackNoticeBrandWages() {
        // 品牌＋薪金工資複合詞係員工收入，唔俾裸品牌
        // 判做買餸／餐飲／交通／購物支出。
        assertCategories([
            ("惠康薪金", .salary),
            ("百佳工資", .salary),
            ("麥當勞工資", .salary),
            ("星巴克薪金", .salary),
            ("九巴工資", .salary),
            ("港鐵薪金", .salary),
            ("屈臣氏工資", .salary),
            ("便利店工資", .salary),
            // 薪金／花紅回贈係銀行現金回贈歸其他。
            ("薪金回贈", .other),
            ("花紅回贈", .other),
            // 人工成本／招聘費回贈係支出退回跟雜費。
            ("招聘費回贈", .misc),
        ])
        for merchant in ["惠康薪金", "麥當勞工資", "九巴工資"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("招聘費回贈"))
        // 薪金回贈入賬係其他收入；招聘費回贈係雜費收入。
        let cases: [(String, Int, ExpenseCategory, TransactionDirection)] = [
            ("薪金回贈 HKD 500.00 已入賬", 50000, .other, .income),
            ("花紅回贈 HKD 500.00 已入賬", 50000, .other, .income),
            ("招聘費回贈 HKD 1,000.00 已入賬", 100000, .misc, .income),
            ("惠康薪金 HKD 18,000.00 已入賬", 1800000, .salary, .income),
            ("麥當勞工資 HKD 15,000.00 轉賬成功", 1500000, .salary, .income),
        ]
        for (message, amountMinor, category, direction) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, direction, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
        // 薪金／出糧通知未收款唔入帳；明講已入賬照入。
        for message in ["薪金通知 HKD 30,000.00",
                        "工資通知 HKD 30,000.00",
                        "出糧通知 HKD 30,000.00",
                        "雙糧通知 HKD 30,000.00"] {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        switch BankMessageParser.parse("薪金通知 HKD 30,000.00 已入賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 3000000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.category, .salary)
        }
    }
}
