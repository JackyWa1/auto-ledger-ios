import XCTest
@testable import AutoLedgerHK

/// Round39：香港法律開支（律師樓諮詢顧問、出庭聆訊、
/// 離婚家事訴訟、遺囑平安紙持久授權書遺產承辦、小額
/// 錢債勞資土地審裁處、法庭罰款、調解仲裁、法援分擔
/// 費、保釋金、破產清盤呈請、律師訂金尾款，收到賠償
/// 金／和解金／訟費補償、律師費退款、保釋金退回、收
/// 到遺產）。分類慣例：唔開新分類，法律開支同賠償金
/// 退款一律歸其他（跟律師費／離婚律師費／遺囑律師費
/// 既有慣例），律師薪金歸薪金；買樓律師費照舊家居、
/// 移民律師費照舊雜費、證婚律師費照舊社交、公證費照
/// 舊雜費、定額罰款照舊交通、圖書館罰款照舊教育、保
/// 險賠償照舊家居／醫療、贍養費照舊家居、法律課程照
/// 舊教育、零售商戶買嘢照跟商戶表。以前嘅缺口：訴訟
/// 費／法庭費／調解費／法援分擔費全 repo 零命中跌做
/// 其他＋未知商戶、法律顧問費俾顧問費搶做薪金／雜
/// 費、律師費轉賬成功變轉賬待確認、賠償金／和解金商
/// 戶抽唔到、法律預算／律師報價／律師費未繳／索償金
/// 額／累計法律開支提早入帳雙重計算。
final class Round39HKLegalTests: XCTestCase {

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

    // MARK: - 法律開支／賠償金／退款一律其他，律師薪金歸薪金

    func testLegalExpenseAndIncomeOtherSalary() {
        assertCategories([
            ("法律開支", .other), ("法律費用", .other),
            ("法律費", .other), ("律師費", .other),
            ("律師樓費", .other), ("法律諮詢費", .other),
            ("法律顧問費", .other), ("事務律師費", .other),
            ("大律師費", .other), ("出庭費", .other),
            ("聆訊費", .other), ("律師訂金", .other),
            ("律師尾款", .other), ("律師會年費", .other),
            ("離婚律師費", .other), ("離婚訴訟費", .other),
            ("家事訴訟費", .other), ("遺囑律師費", .other),
            ("遺囑費", .other), ("平安紙費", .other),
            ("持久授權書費", .other), ("遺產承辦費", .other),
            ("訴訟費", .other), ("訟費", .other),
            ("法庭費", .other), ("入稟費", .other),
            ("小額錢債審裁處", .other),
            ("勞資審裁處費", .other),
            ("法庭罰款", .other), ("罰款", .other),
            ("調解費", .other), ("仲裁費", .other),
            ("支付和解金", .other), ("支付賠償金", .other),
            ("法援分擔費", .other),
            ("法律援助分擔費", .other),
            ("法律援助申請費", .other),
            ("保釋金", .other), ("破產呈請費", .other),
            ("合約審閱費", .other), ("宣誓費", .other),
            ("律師樓", .other),
            ("LEGAL FEE", .other),
            ("COURT FEE", .other),
            ("MEDIATION FEE", .other),
            // 賠償金／和解金／退款跟返其他，唔變薪金。
            ("賠償金", .other), ("收到賠償金", .other),
            ("和解金", .other), ("收到和解金", .other),
            ("訟費補償", .other), ("收回訟費", .other),
            ("律師費退款", .other), ("律師費退回", .other),
            ("法庭費退款", .other), ("保釋金退回", .other),
            ("收到遺產", .other), ("遺產收入", .other),
            // 律師薪金係員工／接案收入，歸薪金唔歸其他。
            ("律師薪金", .salary), ("律師工資", .salary),
            ("法律顧問收入", .salary),
            ("律師費收入", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 買樓／移民／證婚律師費、公證、交通教育罰
            // 款、保險賠償、贍養費、法律課程、零售商戶、
            // 信用卡還款，全部唔俾法律開支搶走。
            ("買樓律師費", .home), ("移民律師費", .misc),
            ("證婚律師費", .social), ("公證費", .misc),
            ("外傭合約公證", .home),
            ("定額罰款", .transport),
            ("交通罰款", .transport),
            ("圖書館罰款", .education),
            ("保險賠償", .home),
            ("醫療保險賠償", .medical),
            ("贍養費", .home), ("法律課程", .education),
            ("惠康", .supermarket), ("信用卡還款", .other),
            ("家居保險", .home),
        ])
        // 商戶名優先過全文：惠康買法律書照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買法律書 HKD 200.00 已付款"),
            .supermarket)
        // 律師薪金唔俾律師費其他表搶走，歸薪金；裸律
        // 師費先係其他開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "律師薪金",
                message: "律師薪金 HKD 60,000.00 已入賬"),
            .salary)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "律師費", message: "律師費 HKD 20,000.00 已付款"),
            .other)
        // 律師費退款跟返開支分類其他，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "律師費退款",
                message: "律師費退款 HKD 2,000.00 已入賬"),
            .other)
        // 捐款係慈善雜費，唔當法律開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "東華三院",
                message: "捐款 HKD 1,000.00 已扣賬"),
            .misc)
        // 律師樓收到律師費入賬係供應商收入，分類照歸
        // 其他，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "律師費",
                message: "律師費 HKD 20,000.00 已入賬"),
            .other)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("律師費 HKD 20,000.00 已付款", .other),
            ("訴訟費 HKD 5,000.00 已付款", .other),
            ("法庭罰款 HKD 3,000.00 已繳付", .other),
            ("賠償金 HKD 50,000.00 已入賬", .other),
            ("律師費退款 HKD 2,000.00 已入賬", .other),
            ("律師薪金 HKD 60,000.00 已入賬", .salary),
            ("定額罰款 HKD 320.00 已繳付", .transport),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 律師費／訴訟費／法庭費係支出商戶；賠償金／退
        // 款／律師薪金唔係。
        for merchant in ["律師費", "訴訟費", "法庭費", "法律開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["賠償金", "和解金", "律師費退款",
                         "律師薪金", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：律師費已入賬唔係支出商戶，捷
        // 徑 fallback 唔可以當支出。
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "律師費已入賬", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("律師費已入賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("律師費入賬"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "律師費入賬", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("賠償金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("律師費退回"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保釋金退回"))
        // 裸律師費／訴訟費／法律顧問費唔係收入。
        for title in ["法律開支", "律師費", "訴訟費", "法律顧問費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 律師費／賠償金轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "律師費 HKD 20,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "賠償金 HKD 50,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 法律收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "律師費",
            message: "律師費 HKD 20,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "賠償金",
            message: "賠償金 HKD 50,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseLegalEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 律師費付款係其他支出，商戶抽得到。
            ("律師費 HKD 20,000.00 已付款",
             2000000, "律師費", .other, .expense),
            // 裸法律簡寫預設支出，唔係轉賬待確認；裸
            // 「法律」唔入 knownMerchants，商戶維持未知。
            ("法律 HKD 20,000.00",
             2000000, "未知商戶", .other, .expense),
            // 律師費轉賬成功係俾律師樓，唔係自己戶口轉賬。
            ("律師費 HKD 20,000.00 轉賬成功",
             2000000, "律師費", .other, .expense),
            ("訴訟費 HKD 5,000.00 已付款",
             500000, "訴訟費", .other, .expense),
            ("AlipayHK\n付款成功\n商戶：調解費\n金額：HK$3,000.00",
             300000, "調解費", .other, .expense),
            ("法庭罰款 HKD 3,000.00 已繳付",
             300000, "法庭罰款", .other, .expense),
            ("法律援助申請費 HKD 1,000.00 已付款",
             100000, "法律援助申請費", .other, .expense),
            // 賠償金／和解金係收入，跟返其他。
            ("賠償金 HKD 50,000.00 已入賬",
             5000000, "賠償金", .other, .income),
            ("和解金 HKD 30,000.00",
             3000000, "和解金", .other, .income),
            // 支付賠償金係俾出去，唔俾裸「賠償金」搶做收入。
            ("支付賠償金 HKD 10,000.00 已付款",
             1000000, "支付賠償金", .other, .expense),
            ("律師費退款 HKD 2,000.00 已入賬",
             200000, "律師費退款", .other, .income),
            ("保釋金退回 HKD 10,000.00 已入賬",
             1000000, "保釋金退回", .other, .income),
            // 律師樓收到律師費入賬係供應商收入。
            ("律師費 HKD 20,000.00 已入賬",
             2000000, "律師費", .other, .income),
            ("律師費 HKD 20,000.00 入賬",
             2000000, "律師費", .other, .income),
            // 律師薪金係收入，唔係法律開支。
            ("律師薪金 HKD 60,000.00 已入賬",
             6000000, "律師薪金", .salary, .income),
            // 買樓／移民／證婚律師費照跟各自分類。
            ("買樓律師費 HKD 12,000.00 已付款",
             1200000, "買樓律師費", .home, .expense),
            ("移民律師費 HKD 15,000.00 已付款",
             1500000, "移民律師費", .misc, .expense),
            ("證婚律師費 HKD 8,000.00 已付款",
             800000, "證婚律師費", .social, .expense),
            // 定額罰款照舊交通，唔當法庭罰款。
            ("定額罰款 HKD 320.00 已繳付",
             32000, "定額罰款", .transport, .expense),
            // 零售商戶買法律書照跟商戶表。
            ("惠康買法律書 HKD 200.00 已付款",
             20000, "惠康", .supermarket, .expense),
            // 醫療保險賠償照舊醫療收入，唔當法律賠償金。
            ("醫療保險賠償 HKD 5,000.00 已入賬，商戶：醫療保險賠償",
             500000, "醫療保險賠償", .medical, .income),
            // 去法庭八達通增值照舊交通轉賬。
            ("去法庭八達通增值 HKD 200.00",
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

    // MARK: - 預算／報價／未繳／審批／索償／累計／推廣：錢未郁唔入帳

    func testLegalNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／預計係未俾嘅錢。
            "法律預算 HKD 100,000.00",
            "預計律師費 HKD 50,000.00",
            // 律師報價係未俾嘅錢。
            "律師報價 HKD 30,000.00",
            // 法援申請審批中未批。
            "法援申請審批中 HKD 10,000.00",
            "法律援助申請中 HKD 10,000.00",
            // 律師費／調解費未繳錢未郁。
            "律師費未繳 HKD 20,000.00",
            "調解費未繳 HKD 3,000.00",
            // 索償金額係追討緊嘅數，唔係已收賠償金。
            "索償金額 HKD 500,000.00",
            // 累計法律開支快照唔係交易。
            "累計法律開支 HKD 80,000.00",
            // 律師付款失敗錢未郁。
            "律師付款失敗：律師費 HKD 20,000.00 未能扣賬",
            // 真推廣照忽略，法律字眼唔可以做免死金牌。
            "律師優惠 HKD 5,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款律師費，入帳付款嗰筆
        // （明確完成字眼贏通知判斷）。
        switch BankMessageParser.parse(
            "法律預算 HKD 100,000.00，律師費 HKD 20,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 2000000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .other)
        }
        // 明細寫法律總額同實付訂金，入帳實付嗰筆，唔
        // 揀總額雙重計算。
        switch BankMessageParser.parse(
            "法律總額 HKD 100,000.00，實付律師訂金 HKD 20,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 2000000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .other)
        }
    }

    // MARK: - CSV 匯入：法律分類預設建議其他，律師薪金建議薪金

    func testCSVLegalCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,20000.00,HKD,20000.00,法律,銀行,,,,,,,律師費
        2026-09-02 12:00,expense,20000.00,HKD,20000.00,律師費,銀行,,,,,,,律師費
        2026-09-03 12:00,expense,5000.00,HKD,5000.00,訴訟費,銀行,,,,,,,訴訟費
        2026-09-04 12:00,income,50000.00,HKD,50000.00,賠償金,銀行,,,,,,,賠償金
        2026-09-05 12:00,income,2000.00,HKD,2000.00,律師費退回,銀行,,,,,,,律師費退回
        2026-09-06 12:00,income,60000.00,HKD,60000.00,律師薪金,銀行,,,,,,,律師薪金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        let expected: [ExpenseCategory] = [
            .other, .other, .other, .other, .other, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「法律」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "法律", icon: "⚖️", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "法律")
    }

    // MARK: - 統計：法律支出、賠償金收入、律師薪金唔計支出

    func testLegalStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(2000000, "律師費", .expense, .other),
            txn(500000, "訴訟費", .expense, .other),
            txn(300000, "調解費", .expense, .other),
            txn(5000000, "賠償金", .income, .other),
            txn(6000000, "律師薪金", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 11000000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 2800000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .other)
        XCTAssertEqual(categories.first?.total, 2800000)
    }

    // MARK: - LocalAI：法律開支／賠償金主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年法律開支
    /// 38,000（1 月律師訂金 10,000＋12 月律師費
    /// 20,000＋訴訟費 5,000＋調解費 3,000，待確認／
    /// 未來日期唔計）；今年賠償金連律師費退款 52,000。
    /// 稅款（其他）唔計入法律主題。
    func testLocalAILegalTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "律師訂金",
                    amountMinor: 1000000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 5), merchant: "律師費",
                    amountMinor: 2000000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 6), merchant: "訴訟費",
                    amountMinor: 500000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 7), merchant: "調解費",
                    amountMinor: 300000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "賠償金",
                    amountMinor: 5000000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 9), merchant: "律師費退款",
                    amountMinor: 200000, direction: .income,
                    category: .other),
            seedTxn(date(2026, 12, 10), merchant: "律師費",
                    amountMinor: 50000, direction: .expense,
                    category: .other, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "律師費",
                    amountMinor: 50000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "稅款",
                    amountMinor: 800000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年法律開支幾多？")
        XCTAssertTrue(expense.contains("HKD 38,000.00") && expense.contains("4 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月法律開支幾多？").contains("HKD 28,000.00"))
        XCTAssertTrue(answer("今年賠償金幾多？").contains("HKD 52,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年法律開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much legal expenses this year?")
                .contains("HKD 38,000.00"))
    }
}
