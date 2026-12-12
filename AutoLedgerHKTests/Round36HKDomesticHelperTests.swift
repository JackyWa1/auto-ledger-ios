import XCTest
@testable import AutoLedgerHK

/// Round36：香港外籍家庭傭工（外傭／家傭／工人姐姐月薪
/// 人工、膳食／伙食津貼、僱傭中心中介費、外傭保險、
/// 外傭簽證費、回鄉／來港機票、驗身醫療費、合約認證、
/// 長期服務金／遣散費／代通知金／年假補償、利是花紅、
/// 鐘點工，中介費／保險／機票退款）。分類慣例：唔開新
/// 分類，外傭開支同退款一律歸家居水電（跟既有外傭／
/// 家傭／工人姐姐家居一致）；自己份糧／膳食津貼／長期
/// 服務金照舊薪金、自己簽證費照舊移民雜費、院舍照舊
/// 醫療、陪月照舊家居（育兒）、捐款照舊慈善雜費、零售
/// 商戶買嘢照跟商戶表。以前嘅缺口：外傭月薪／膳食津貼／
/// 長期服務金俾薪金表搶做自己收入、外傭簽證費俾移民表
/// 搶做雜費、菲傭／印傭／僱傭中心／外傭保險／機票／
/// 驗身等用詞跌做其他＋未知商戶、外傭月薪轉賬成功變
/// 轉賬待確認、外傭預算／中介報價／簽證審批／累計外傭
/// 開支提早入帳雙重計算。
final class Round36HKDomesticHelperTests: XCTestCase {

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

    // MARK: - 外傭開支／退款一律家居水電

    func testDomesticHelperExpenseAndRefundHome() {
        assertCategories([
            ("外傭開支", .home), ("外傭費", .home),
            ("家傭開支", .home), ("家傭費", .home),
            ("工人姐姐開支", .home),
            ("外傭", .home), ("家傭", .home),
            ("工人姐姐", .home), ("菲傭", .home),
            ("印傭", .home), ("泰傭", .home),
            ("外籍家庭傭工", .home), ("家庭傭工", .home),
            ("外傭月薪", .home), ("外傭薪金", .home),
            ("外傭工資", .home), ("外傭人工", .home),
            ("家傭月薪", .home), ("姐姐月薪", .home),
            ("姐姐人工", .home), ("傭工薪金", .home),
            ("外傭膳食津貼", .home), ("家傭膳食津貼", .home),
            ("外傭伙食津貼", .home), ("工人姐姐膳食", .home),
            ("外傭膳食費", .home),
            ("外傭中介費", .home), ("家傭中介費", .home),
            ("外傭中介", .home), ("僱傭中心", .home),
            ("傭工中介費", .home),
            ("外傭保險", .home), ("家傭保險", .home),
            ("傭工保險", .home), ("工人姐姐保險", .home),
            ("外傭簽證費", .home), ("家傭簽證費", .home),
            ("外傭工作簽證", .home), ("傭工簽證", .home),
            ("外傭機票", .home), ("家傭機票", .home),
            ("工人姐姐機票", .home), ("姐姐機票", .home),
            ("外傭回鄉機票", .home), ("外傭來港機票", .home),
            ("外傭驗身費", .home), ("外傭醫療費", .home),
            ("家傭驗身", .home), ("姐姐驗身費", .home),
            ("外傭合約認證", .home), ("外傭合約公證", .home),
            ("外傭長期服務金", .home), ("家傭長期服務金", .home),
            ("外傭遣散費", .home), ("外傭代通知金", .home),
            ("外傭年假補償", .home), ("姐姐假期補償", .home),
            ("外傭利是", .home), ("姐姐花紅", .home),
            ("僱員再培訓徵款", .home), ("外傭徵款", .home),
            ("鐘點工", .home), ("鐘點傭工", .home),
            ("外傭中介費退款", .home), ("家傭中介費退款", .home),
            ("外傭保險退款", .home), ("外傭機票退款", .home),
            ("外傭簽證費退款", .home), ("外傭費退款", .home),
            ("DOMESTIC HELPER", .home),
            ("FOREIGN DOMESTIC HELPER", .home),
            ("HELPER SALARY", .home),
            ("DOMESTIC HELPER INSURANCE", .home),
            ("MAID AGENCY", .home),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 自己份糧／津貼／長期服務金薪金、自己簽證費
            // 移民雜費、院舍醫療、陪月家居、零售商戶、
            // 信用卡還款，全部唔俾外傭搶走。
            ("月薪", .salary), ("膳食津貼", .salary),
            ("長期服務金", .salary), ("遣散費", .salary),
            ("照顧者津貼", .salary),
            ("簽證費", .misc), ("院舍月費", .medical),
            ("陪月費", .home), ("惠康", .supermarket),
            ("信用卡還款", .other), ("寵物醫院", .misc),
        ])
        // 商戶名優先過全文：惠康買外傭膳食照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買外傭膳食 HKD 300.00 已付款"),
            .supermarket)
        // 外傭月薪唔俾「月薪」薪金表搶走，歸家居。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "外傭月薪",
                message: "外傭月薪 HKD 5,000.00 已付款"),
            .home)
        // 外傭膳食津貼唔俾「津貼」薪金表搶走，歸家居；
        // 裸膳食津貼（自己嗰份）先係薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "外傭膳食津貼",
                message: "外傭膳食津貼 HKD 1,200.00 已付款"),
            .home)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "膳食津貼",
                message: "膳食津貼 HKD 1,200.00 已入賬"),
            .salary)
        // 外傭簽證費唔俾移民表搶走，歸家居；自己簽證費
        // 先係移民雜費。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "外傭簽證費",
                message: "外傭簽證費 HKD 230.00 已付款"),
            .home)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "簽證費",
                message: "簽證費 HKD 15,000.00 已付款"),
            .misc)
        // 外傭中介費退款跟返開支分類家居，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "外傭中介費退款",
                message: "外傭中介費退款 HKD 5,000.00 已入賬"),
            .home)
        // 捐款俾外傭係慈善雜費，唔當外傭開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "東華三院",
                message: "捐款俾外傭 HKD 1,000.00 已扣賬"),
            .misc)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("外傭月薪 HKD 5,000.00 已付款", .home),
            ("外傭膳食津貼 HKD 1,200.00 已付款", .home),
            ("外傭簽證費 HKD 230.00 已付款", .home),
            ("外傭中介費退款 HKD 5,000.00 已入賬", .home),
            ("膳食津貼 HKD 1,200.00 已入賬", .salary),
            ("簽證費 HKD 15,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 外傭月薪／中介費／保險係支出商戶；退款唔係。
        for merchant in ["外傭月薪", "外傭中介費", "外傭保險", "外傭開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["外傭中介費退款", "外傭機票退款", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("外傭中介費退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("外傭機票退款"))
        // 裸外傭月薪／膳食津貼／長期服務金唔係收入，捷徑
        // fallback 唔可以當自己份糧。
        for title in ["外傭開支", "外傭月薪", "外傭膳食津貼",
                      "外傭長期服務金", "僱傭中心"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 外傭月薪／中介費退款轉賬成功係外部收支，唔係強
        // 轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "外傭月薪 HKD 5,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "外傭中介費退款 HKD 5,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 外傭收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "外傭月薪",
            message: "外傭月薪 HKD 5,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "外傭中介費退款",
            message: "外傭中介費退款 HKD 5,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseDomesticHelperEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 外傭月薪付款係家居支出，唔係自己收入，商戶
            // 抽得到。
            ("外傭月薪 HKD 5,000.00 已付款",
             500000, "外傭月薪", .home, .expense),
            // 裸外傭簡寫預設支出，唔係轉賬待確認。
            ("外傭 HKD 5,000.00",
             500000, "外傭", .home, .expense),
            // 外傭月薪轉賬成功係俾外人，唔係自己戶口轉賬。
            ("外傭月薪 HKD 5,000.00 轉賬成功",
             500000, "外傭月薪", .home, .expense),
            // 膳食津貼俾姐姐係支出，唔俾「津貼」判收入。
            ("外傭膳食津貼 HKD 1,200.00 已付款",
             120000, "外傭膳食津貼", .home, .expense),
            ("外傭中介費 HKD 15,000.00 已付款，商戶：僱傭中心",
             1500000, "僱傭中心", .home, .expense),
            ("外傭保險 HKD 800.00 已扣賬",
             80000, "外傭保險", .home, .expense),
            // 外傭簽證費唔俾移民表搶做雜費。
            ("外傭簽證費 HKD 230.00 已付款",
             23000, "外傭簽證費", .home, .expense),
            ("工人姐姐機票 HKD 2,500.00 已付款",
             250000, "工人姐姐機票", .home, .expense),
            // 俾姐姐嘅長期服務金係支出，唔係自己收到嗰筆。
            ("外傭長期服務金 HKD 30,000.00 已付款",
             3000000, "外傭長期服務金", .home, .expense),
            ("AlipayHK\n付款成功\n商戶：外傭驗身費\n金額：HK$600.00",
             60000, "外傭驗身費", .home, .expense),
            // 中介費退款係收入，跟返家居分類。
            ("外傭中介費退款 HKD 5,000.00 已入賬",
             500000, "外傭中介費退款", .home, .income),
            ("外傭中介費退款 HKD 5,000.00",
             500000, "外傭中介費退款", .home, .income),
            ("外傭機票退款 HKD 2,500.00 已入賬",
             250000, "外傭機票退款", .home, .income),
            // 自己份糧／膳食津貼／長期服務金照舊薪金收入。
            ("薪金 HKD 30,000.00 已入賬",
             3000000, "未知商戶", .salary, .income),
            ("膳食津貼 HKD 1,200.00 已入賬",
             120000, "未知商戶", .salary, .income),
            ("長期服務金 HKD 60,000.00 已存入戶口",
             6000000, "未知商戶", .salary, .income),
            // 自己簽證費照舊移民雜費支出。
            ("簽證費 HKD 15,000.00 已付款",
             1500000, "簽證費", .misc, .expense),
            // 陪月照舊育兒家居支出，唔俾外傭搶走分類方向。
            ("陪月費 HKD 25,000.00 轉賬成功",
             2500000, "陪月費", .home, .expense),
            // 院舍月費照舊護老醫療支出。
            ("院舍月費 HKD 12,000.00 已付款",
             1200000, "院舍月費", .medical, .expense),
            // 零售商戶買外傭膳食照跟商戶表。
            ("惠康買外傭膳食 HKD 300.00 已付款",
             30000, "惠康", .supermarket, .expense),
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

    // MARK: - 預算／報價／審批／未到埗／累計／推廣：錢未郁唔入帳

    func testDomesticHelperNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／報價／預計係未俾嘅錢。
            "外傭預算 HKD 80,000.00",
            "外傭中介報價 HKD 15,000.00",
            "預計外傭開支 HKD 80,000.00",
            // 簽證申請審批中未俾。
            "外傭簽證申請審批中 HKD 230.00",
            // 姐姐未到埗，中介費未俾。
            "外傭未到埗 HKD 15,000.00",
            // 外傭月薪未付錢未郁。
            "外傭月薪未付 HKD 5,000.00",
            // 累計外傭開支快照唔係交易。
            "累計外傭開支 HKD 60,000.00",
            // 外傭付款失敗錢未郁。
            "外傭付款失敗：外傭月薪 HKD 5,000.00 未能扣賬",
            // 真推廣照忽略，外傭字眼唔可以做免死金牌。
            "外傭中介優惠 HKD 1,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款外傭月薪，入帳付款嗰筆
        // （明確完成字眼贏通知判斷）。
        switch BankMessageParser.parse(
            "外傭預算 HKD 80,000.00，外傭月薪 HKD 5,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 500000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 匯入：外傭分類預設建議家居水電

    func testCSVDomesticHelperCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,5000.00,HKD,5000.00,外傭,銀行,,,,,,,外傭月薪
        2026-12-02 12:00,expense,1200.00,HKD,1200.00,外傭膳食津貼,銀行,,,,,,,外傭膳食津貼
        2026-12-03 12:00,expense,15000.00,HKD,15000.00,外傭中介費,銀行,,,,,,,外傭中介費
        2026-12-04 12:00,expense,800.00,HKD,800.00,外傭保險,銀行,,,,,,,外傭保險
        2026-12-05 12:00,income,5000.00,HKD,5000.00,外傭中介費退款,銀行,,,,,,,外傭中介費退款
        2026-12-06 12:00,expense,27000.00,HKD,27000.00,外傭開支,銀行,,,,,,,外傭開支
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .home, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「外傭」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "外傭", icon: "🧹", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "外傭")
    }

    // MARK: - 統計：外傭支出、中介費退款收入、自己份糧唔計支出

    func testDomesticHelperStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(500000, "外傭月薪", .expense, .home),
            txn(120000, "外傭膳食津貼", .expense, .home),
            txn(1500000, "外傭中介費", .expense, .home),
            txn(500000, "外傭中介費退款", .income, .home),
            txn(3000000, "薪金", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 3500000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 2120000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 2120000)
    }

    // MARK: - LocalAI：外傭開支／中介費退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年外傭開支
    /// 21,200（1 月中介費 15,000＋12 月月薪 5,000＋
    /// 膳食津貼 1,200，待確認／未來日期唔計）；今年
    /// 外傭中介費退款 5,000。陪月費（家居）／院舍月費
    /// （醫療）唔計入外傭主題。
    func testLocalAIDomesticHelperTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "外傭中介費",
                    amountMinor: 1500000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 5), merchant: "外傭月薪",
                    amountMinor: 500000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 6), merchant: "外傭膳食津貼",
                    amountMinor: 120000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 7), merchant: "外傭中介費退款",
                    amountMinor: 500000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 8), merchant: "外傭月薪",
                    amountMinor: 50000, direction: .expense,
                    category: .home, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "外傭月薪",
                    amountMinor: 50000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "陪月費",
                    amountMinor: 2500000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "院舍月費",
                    amountMinor: 1200000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年外傭開支幾多？")
        XCTAssertTrue(expense.contains("HKD 21,200.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月外傭開支幾多？").contains("HKD 6,200.00"))
        XCTAssertTrue(answer("今年外傭中介費退款幾多？").contains("HKD 5,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年外傭開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much domestic helper expenses this year?")
                .contains("HKD 21,200.00"))
    }
}
