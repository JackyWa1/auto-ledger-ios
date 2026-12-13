import XCTest
@testable import AutoLedgerHK

/// Round24：香港投資（港股／美股買賣、月供股票基金、新股
/// 認購退款、基金贖回、股息派息、債券票息、定期存款、
/// 證券佣金／存倉費／徵費／孖展利息）。
/// 分類慣例：唔開新分類——同強積金／稅務一樣全部歸「其他」。
/// 方向慣例（跟 Round16 外幣兌換）：買賣本金係資產搬移，
/// 當轉賬（銀行 ↔ 證券戶口／定期存款），唔入支出／收入統計；
/// 股息／利息係收入，證券費用係支出。
/// 以前嘅缺口：買入股票當支出、賣出當收入，成個月統計爆數；
/// 股息冇方向詞變轉賬待確認；證券佣金俾「佣金」判做薪金
/// 收入、基金管理費俾「管理費」判做家居、股票印花稅俾
/// 業主印花稅判做家居、孖展利息俾「利息」判做收入；成交
/// 明細揀佣金分拆唔揀應付總額；股價提示／未成交委託／
/// 派息預告／持倉市值提早入帳，真成交再入一次雙重計算。
final class Round24HKInvestmentTests: XCTestCase {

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

    // MARK: - 投資收入／費用／買賣：歸其他

    func testInvestmentMerchantsAreOther() {
        assertCategories([
            ("股息", .other), ("派息", .other),
            ("債券利息", .other), ("定期存款利息", .other),
            ("證券佣金", .other), ("存倉費", .other),
            ("孖展利息", .other), ("基金管理費", .other),
            ("股票印花稅", .other), ("交易徵費", .other),
            ("買入股票", .other), ("賣出股票", .other),
            ("月供股票", .other), ("月供基金", .other),
            ("認購新股", .other), ("新股退款", .other),
            ("贖回基金", .other), ("定期存款", .other),
            ("富途證券", .other), ("moomoo", .other),
            ("老虎證券", .other), ("盈透證券", .other),
            ("iBond", .other), ("綠色債券", .other),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 地產佣金／物業管理費／買樓印花稅照歸家居，
            // 唔俾投資費用關鍵字搶走。
            ("地產佣金", .home), ("物業管理費", .home),
            ("印花稅", .home), ("按揭利息", .home),
            // 維修基金／香港按揭證券唔係投資，照歸家居。
            ("維修基金", .home), ("香港按揭證券", .home),
            // 裸佣金照舊薪金收入分類，房屋津貼照歸薪金。
            ("佣金", .salary), ("房屋津貼", .salary),
            // 老虎堂係奶茶店唔係老虎證券；誠品書店照歸教育。
            ("老虎堂", .dining), ("誠品書店", .education),
            ("惠康", .supermarket), ("汽車保險", .transport),
        ])
        // 商戶係證券行嗰陣，全文佣金歸其他唔歸薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "富途證券",
                message: "證券佣金 HKD 25.00 已扣賬，商戶：富途證券"),
            .other)
        // 商戶名優先過全文：惠康訊息提股票都係超市，
        // 誠品買股票書都係教育（跟 Round18–23 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康 股票 HKD 300.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "股票書 HKD 200.00 已付款，商戶：誠品書店"),
            .education)
    }

    // MARK: - 訂閱商戶優先過投資預檢（etf 子串誤中 regression）

    func testSubscriptionMerchantBeatsInvestmentPrecheck() {
        // netflix 本身含 etf 子串：以前投資預檢將 Wallet／
        // 簽賬 Netflix US$19.99 搶做「其他」，要還原訂閱。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "NETFLIX.COM",
                message: "Wallet\nNETFLIX.COM\nUS$19.99\nMox •••• 9876"),
            .subscription)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Netflix", message: "簽賬 US$19.99，商戶：Netflix"),
            .subscription)
        // 未知商戶靠全文：netflix 入面嘅 etf 唔算投資關鍵字，
        // 全文訂閱規則照中。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "未知商戶",
                message: "Wallet NETFLIX.COM US$19.99"),
            .subscription)
        // 訂閱商戶優先只壓過投資預檢嘅泛投資字眼；明確投資
        // 交易（買入股票）照歸「其他」。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Netflix 股票", message: "Netflix 股票 US$19.99"),
            .subscription)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Netflix 股票",
                message: "買入股票 Netflix HKD 10,000.00 已扣賬"),
            .other)
        // 獨立出現嘅 ETF 照歸「其他」，唔俾邊界判斷誤殺。
        assertCategories([
            ("ETF", .other), ("盈富ETF", .other),
        ])
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "未知商戶", message: "ETF基金 HKD 1,000.00 已扣賬"),
            .other)
        // 端到端：Wallet Netflix US$19.99 係訂閱支出。
        switch BankMessageParser.parse(
            "Wallet\nNETFLIX.COM\nUS$19.99\nMox •••• 9876") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1999)
            XCTAssertEqual(parsed.currencyCode, "USD")
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "NETFLIX.COM")
            XCTAssertEqual(parsed.category, .subscription)
        }
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("股息 HKD 500.00 已入賬", .other),
            ("證券佣金 HKD 25.00 已扣賬", .other),
            ("買入股票 HKD 10,000.00 已扣賬", .other),
            ("汽車保險 HKD 8,000.00 已繳付", .transport),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 投資費用係支出商戶；股息／買賣本金唔係。
        for merchant in ["證券佣金", "存倉費"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        for merchant in ["股息", "買入股票", "賣出股票", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("股息"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("定期存款利息"))
        // 證券佣金有「佣金」、孖展利息有「利息」、新股退款有
        // 「退款」，都唔係收入，捷徑 fallback 唔可以當收入。
        for title in ["證券佣金", "孖展利息", "新股退款", "買入股票"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 買賣本金係強轉賬字眼，股息唔係，信用卡還款照舊係。
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("買入股票 HKD 10,000.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("賣出股票 HKD 20,000.00"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("股息 HKD 500.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("信用卡還款 HKD 5,000.00"))
        // 投資轉賬填銀行 ↔ 證券戶口／定期存款，股息唔填。
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "買入股票", message: "買入股票 HKD 10,000.00 已扣賬")?.source,
            "銀行")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "買入股票", message: "買入股票 HKD 10,000.00 已扣賬")?.destination,
            "證券戶口")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "賣出股票", message: "賣出股票 HKD 20,000.00 已入賬")?.source,
            "證券戶口")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "賣出股票", message: "賣出股票 HKD 20,000.00 已入賬")?.destination,
            "銀行")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "定期存款", message: "開立定期存款 HKD 100,000.00 已扣賬")?.destination,
            "定期存款")
        XCTAssertEqual(BankMessageParser.transferAccounts(
            merchant: "定期存款", message: "定期存款到期本金 HKD 100,000.00 已入賬")?.source,
            "定期存款")
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "股息", message: "股息 HKD 500.00 已入賬"))
    }

    // MARK: - parse() 端到端

    func testParseInvestmentEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 買入本金係轉賬唔係支出，賣出本金係轉賬唔係收入。
            ("買入股票 HKD 10,000.00 已扣賬",
             1000000, "買入股票", .other, .transfer),
            ("賣出股票 HKD 20,000.00 已入賬",
             2000000, "賣出股票", .other, .transfer),
            ("月供股票 HKD 3,000.00 已扣賬",
             300000, "月供股票", .other, .transfer),
            // 新股認購凍結資金係轉賬，未中籤退款都係轉賬唔係收入。
            ("認購新股 HKD 10,000.00 已凍結",
             1000000, "認購新股", .other, .transfer),
            ("新股退款 HKD 6,500.00 已入賬",
             650000, "新股退款", .other, .transfer),
            ("贖回基金 HKD 50,000.00 已入賬",
             5000000, "贖回基金", .other, .transfer),
            ("開立定期存款 HKD 100,000.00 已扣賬",
             10000000, "定期存款", .other, .transfer),
            // 股息／利息係收入，冇方向詞嘅簡寫都係。
            ("股息 HKD 500.00 已入賬",
             50000, "股息", .other, .income),
            ("股息 HKD 500.00",
             50000, "股息", .other, .income),
            ("富途證券：股息 HKD 500.00 已入賬",
             50000, "富途證券", .other, .income),
            ("定期存款利息 HKD 1,200.00 已入賬",
             120000, "定期存款", .other, .income),
            ("Dividend HKD 500.00 credited, merchant: moomoo",
             50000, "moomoo", .other, .income),
            // 證券費用係支出，唔俾佣金／利息收入字眼搶走。
            ("證券佣金 HKD 25.00 已扣賬",
             2500, "證券佣金", .other, .expense),
            ("存倉費 HKD 100.00",
             10000, "存倉費", .other, .expense),
            ("孖展利息 HKD 300.00 已扣賬",
             30000, "孖展利息", .other, .expense),
            // 成交明細本金／佣金／印花稅／應付總額揀應付總額。
            ("買入股票 HKD 10,000.00，佣金 HKD 25.00，印花稅 HKD 100.00，應付總額 HKD 10,125.00 已扣賬",
             1012500, "買入股票", .other, .transfer),
            // 賣出明細成交金額／扣除佣金／實收揀實收。
            ("賣出股票成交金額 HKD 20,000.00，扣除佣金 HKD 25.00，實收 HKD 19,975.00 已入賬",
             1997500, "賣出股票", .other, .transfer),
            // 派息明細每股派息／派息總額揀派息總額。
            ("每股派息 HKD 0.50，派息總額 HKD 500.00 已入賬",
             50000, "派息", .other, .income),
            // 定期到期本金／利息／本息總額揀本息總額，成筆轉賬。
            ("定期存款到期：本金 HKD 100,000.00，利息 HKD 1,200.00，本息總額 HKD 101,200.00 已入賬",
             10120000, "定期存款", .other, .transfer),
            // 股票書係教育消費，唔俾買股票判斷吞咗。
            ("股票書 HKD 200.00 已付款，商戶：誠品書店",
             20000, "誠品書店", .education, .expense),
            // 強積金基金轉換照舊轉賬待確認，唔入投資判斷。
            ("強積金基金轉換 HKD 50,000.00 已完成",
             5000000, "未知商戶", .other, .transfer),
            // 信用卡還款照舊轉賬，唔俾投資例外影響。
            ("HSBC信用卡還款 HKD 5,000.00 已扣賬",
             500000, "未知商戶", .other, .transfer),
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

    // MARK: - 提示／未成交／預告／推廣：錢未郁唔入帳

    func testInvestmentNoticesAndPromoIgnored() {
        let ignored = [
            "股價提示：騰訊控股到達 HKD 320.00",
            "買入委託 HKD 10,000.00 未成交",
            "派息預告：股息 HKD 500.00，派息日為下月",
            "追繳保證金通知：請存入 HKD 20,000.00",
            "持倉市值 HKD 500,000.00",
            "認購新股 HKD 10,000.00 認購失敗",
            // 真推廣照忽略，證券字眼唔可以做免死金牌。
            "開戶優惠：證券佣金全免，立即申請，條款及細則適用，優惠高達 HKD 1,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 已入賬嘅股息順帶提派息日都照入，唔俾預告判斷吞咗。
        switch BankMessageParser.parse("股息 HKD 500.00 已入賬，派息日為今日") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 50000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.category, .other)
        }
        // 部分成交係真交易，照入轉賬。
        switch BankMessageParser.parse("買入股票部分成交 HKD 5,000.00 已扣賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .transfer)
            XCTAssertEqual(parsed.category, .other)
        }
    }

    // MARK: - CSV 匯入：投資分類預設建議

    func testCSVInvestmentCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,income,500.00,HKD,500.00,股息,銀行,,,,,,,股息
        2026-12-02 12:00,expense,25.00,HKD,25.00,證券佣金,銀行,,,,,,,富途證券
        2026-12-03 12:00,income,1200.00,HKD,1200.00,定期存款,銀行,,,,,,,定期存款利息
        2026-12-04 12:00,expense,100.00,HKD,100.00,投資開支,銀行,,,,,,,存倉費
        2026-12-05 12:00,income,800.00,HKD,800.00,債券,銀行,,,,,,,票息
        2026-12-06 12:00,expense,3000.00,HKD,3000.00,基金,銀行,,,,,,,月供基金
        2026-12-07 12:00,income,500.00,HKD,500.00,投資,銀行,,,,,,,股息
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 7)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .other, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「投資」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "投資", icon: "📈", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[6], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "投資")
    }

    // MARK: - 統計：買賣本金唔入支出／收入

    func testInvestmentStatsExcludePrincipal() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: .other, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(1000000, "買入股票", .transfer),
            txn(2000000, "賣出股票", .transfer),
            txn(50000, "股息", .income),
            txn(120000, "定期存款", .income),
            txn(2500, "證券佣金", .expense),
            txn(10000, "存倉費", .expense),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 170000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 12500)
        let categories = LedgerStats.categoryTotals(txns, direction: .income)
        XCTAssertEqual(categories.first?.category, .other)
        XCTAssertEqual(categories.first?.total, 170000)
    }

    // MARK: - LocalAI：股息收入／投資開支主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年股息／投資收入
    /// 1,700（1 月股息 500＋12 月定期存款利息 1,200，薪金／
    /// 待確認股息／未來日期股息唔計入今年）；今年投資開支
    /// 425（1 月孖展利息 300＋12 月證券佣金 25＋存倉費 100，
    /// 買入股票轉賬唔計）。
    func testLocalAIInvestmentTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "股息",
                    amountMinor: 50000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "定期存款",
                    amountMinor: 120000, direction: .income,
                    category: .other, note: "定期存款利息"),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 6), merchant: "股息",
                    amountMinor: 99900, direction: .income,
                    category: .other, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "股息",
                    amountMinor: 88800, direction: .income,
                    category: .other),
            seedTxn(date(2026, 1, 15), merchant: "孖展利息",
                    amountMinor: 30000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 3), merchant: "證券佣金",
                    amountMinor: 2500, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 4), merchant: "存倉費",
                    amountMinor: 10000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 2), merchant: "買入股票",
                    amountMinor: 1000000, direction: .transfer,
                    category: .other),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let income = answer("今年股息收入幾多？")
        XCTAssertTrue(income.contains("HKD 1,700.00") && income.contains("2 筆"),
                      "實際：\(income)")
        let expense = answer("今年投資開支幾多？")
        XCTAssertTrue(expense.contains("HKD 425.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        // GH346：月份主題總額同今年一樣唔計未來日期（GH343
        // 慈善／副業 pattern）——今個月只計定期存款利息 1,200，
        // 12 月 20 日股息 888 未到唔計。
        let month = answer("今個月股息收入幾多？")
        XCTAssertTrue(month.contains("HKD 1,200.00") && month.contains("1 筆"),
                      "實際：\(month)")
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年股息收入幾多？"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年投資開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much dividend income this year?").contains("HKD 1,700.00"))
    }
}
