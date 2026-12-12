import XCTest
@testable import AutoLedgerHK

/// Round40：香港保險（友邦／宏利／保誠／永明／富衛／
/// 安盛等品牌保費、人壽儲蓄投連、醫療住院危疾自願醫
/// 保、意外旅遊、家居火險按揭、車保寵物學生外傭、責
/// 任勞工僱員補償、團體商舖、年金 QDAP，保險賠償／
/// 理賠／保費退款／退保金／滿期金／保單紅利、保險代
/// 理佣金）。分類慣例：唔開新分類，按性質分——一般／
/// 人壽／儲蓄／投連／旅遊／意外／責任／勞工／家居火
/// 險按揭一律家居水電（跟一般保險既有慣例）、醫療危
/// 疾自願醫保醫療、車保交通、寵物移民雜費、學生教
/// 育、婚禮社交、年金 QDAP 其他、代理佣金薪金。以前
/// 嘅缺口：品牌名全 repo 零命中（裸友邦未知商戶＋其
/// 他＋轉賬待確認、MANULIFE 抽唔到商戶）、壽險醫保
/// 危疾裸簡寫同旅遊意外責任勞工保險冇方向覆寫、保費
/// 轉賬成功變自己戶口轉賬、保險賠償退保滿期紅利裸簡
/// 寫變轉賬待確認、保額／現金價值快照當支出爆數、保
/// 費預算報價未繳索償金額提早入帳雙重計算。
final class Round40HKInsuranceTests: XCTestCase {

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

    // MARK: - 保險按性質分類，代理佣金歸薪金

    func testInsuranceCategoriesByNature() {
        assertCategories([
            // 一般／人壽／儲蓄／投連／旅遊／意外／責任／
            // 勞工／家居火險按揭：家居水電。
            ("保險", .home), ("保費", .home),
            ("保險費", .home), ("人壽保險", .home),
            ("壽險", .home), ("儲蓄保險", .home),
            ("投資相連保險", .home), ("投連險", .home),
            ("意外保險", .home), ("旅遊保險", .home),
            ("家居保險", .home), ("火險", .home),
            ("按揭保險", .home), ("責任保險", .home),
            ("第三者責任保險", .home),
            ("勞工保險", .home),
            ("僱員補償保險", .home),
            ("團體保險", .home), ("商舖保險", .home),
            // 品牌名裸簡寫歸家居；醫療品牌歸醫療。
            ("友邦", .home), ("宏利", .home),
            ("保誠", .home), ("永明", .home),
            ("富衛", .home), ("安盛", .home),
            ("蘇黎世", .home), ("滙豐人壽", .home),
            ("恒生保險", .home), ("中國人壽", .home),
            ("平安保險", .home), ("保泰", .home),
            ("眾安保險", .home),
            ("AIA", .home), ("MANULIFE", .home),
            ("PRUDENTIAL", .home), ("SUN LIFE", .home),
            ("FWD", .home), ("AXA", .home),
            ("BOWTIE", .home), ("ONEDEGREE", .home),
            ("保柏", .medical), ("藍十字", .medical),
            ("信諾", .medical), ("BUPA", .medical),
            // 醫療／住院／危疾／自願醫保：醫療。
            ("醫療保險", .medical), ("住院保險", .medical),
            ("危疾保險", .medical), ("自願醫保", .medical),
            ("VHIS", .medical), ("醫保", .medical),
            ("危疾", .medical), ("癌症保險", .medical),
            ("長期護理保險", .medical),
            ("生育保險", .medical),
            ("團體醫療保險", .medical),
            // 車保交通、寵物移民雜費、學生教育、婚禮社交、
            // 年金 QDAP 其他。
            ("車保", .transport), ("汽車保險", .transport),
            ("第三者保險", .transport),
            ("寵物保險", .misc), ("移民保險", .misc),
            ("學生保險", .education),
            ("學校保險", .education),
            ("教育保險", .education),
            ("婚禮保險", .social),
            ("年金保費", .other), ("退休保險", .other),
            ("QDAP", .other), ("扣稅年金", .other),
            ("合資格延期年金", .other),
            // 賠償／退款／退保滿期紅利跟返性質分類。
            ("保險賠償", .home),
            ("人壽保險賠償", .home),
            ("保費退款", .home), ("退保金", .home),
            ("滿期金", .home), ("保單紅利", .home),
            ("醫療保險賠償", .medical),
            ("危疾賠償", .medical),
            ("車保退款", .transport),
            ("寵物保險賠償", .misc),
            // 保險代理佣金係收入，歸薪金唔歸家居。
            ("保險佣金", .salary),
            ("保險代理收入", .salary),
            ("保險公司薪金", .salary),
            ("理財顧問佣金", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 強積金／投資／保險課程／保險津貼／平安紙鐘／
            // 眾安銀行／零售商戶／信用卡還款／定額罰款，
            // 全部唔俾保險搶走。
            ("宏利強積金", .other),
            ("宏利基金認購", .other),
            ("保險課程", .education),
            ("保險津貼", .salary),
            ("平安紙", .other), ("平安鐘", .medical),
            ("眾安銀行", .other),
            ("惠康", .supermarket),
            ("信用卡還款", .other),
            ("定額罰款", .transport),
            ("法律課程", .education),
            // 法庭登記費／遺囑認證費係法律開支，歸其他
            // 唔歸保險家居。
            ("法庭登記費", .other),
            ("遺囑認證費", .other),
        ])
        // 商戶名優先過全文：惠康買保險書照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買保險書 HKD 200.00 已付款"),
            .supermarket)
        // 醫療保險商戶係保險公司，唔俾品牌名家居搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "宏利",
                message: "醫療保險保費 HKD 850.00 已扣賬，商戶：宏利"),
            .medical)
        // 保費退款跟返開支分類家居，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "保費退款",
                message: "保費退款 HKD 2,000.00 已入賬"),
            .home)
        // 保險公司收到保費入賬係供應商收入，分類照歸
        // 家居，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "保費", message: "保費 HKD 1,200.00 已入賬"),
            .home)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("保費 HKD 1,200.00 已扣賬", .home),
            ("醫療保險 HKD 850.00 已扣賬", .medical),
            ("旅遊保險 HKD 300.00 已付款", .home),
            ("保險賠償 HKD 50,000.00 已入賬", .home),
            ("保費退款 HKD 2,000.00 已入賬", .home),
            ("保險佣金 HKD 10,000.00 已入賬", .salary),
            ("車保 HKD 8,000.00 已繳付", .transport),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 保費／品牌／人壽醫療保險係支出商戶；賠償／退
        // 款／退保金／代理佣金唔係。
        for merchant in ["保費", "友邦", "AIA", "人壽保險", "醫療保險"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["保險賠償", "保費退款", "退保金",
                         "保險佣金", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：保費已入賬唔係支出商戶，捷徑
        // fallback 唔可以當支出。
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "保費已入賬", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保費已入賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保費入賬"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "保費入賬", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保險賠償"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保費退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("退保金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("保險佣金"))
        // 裸保費／品牌／醫療保險唔係收入。
        for title in ["保費", "友邦", "醫療保險"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 保費／保險賠償轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "保費 HKD 1,200.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "保險賠償 HKD 50,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 保險收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "保費",
            message: "保費 HKD 1,200.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "保險賠償",
            message: "保險賠償 HKD 50,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseInsuranceEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 品牌保費付款係家居支出，商戶抽得到。
            ("友邦保費 HKD 1,200.00 已扣賬",
             120000, "友邦", .home, .expense),
            // 裸品牌簡寫預設支出，唔係轉賬待確認。
            ("友邦 HKD 1,200.00",
             120000, "友邦", .home, .expense),
            ("AIA HKD 1,200.00 已扣賬",
             120000, "AIA", .home, .expense),
            // 保費轉賬成功係俾保險公司，唔係自己戶口轉賬。
            ("保費 HKD 1,250.00 轉賬成功",
             125000, "保費", .home, .expense),
            ("人壽保險保費 HKD 2,000.00 已扣賬",
             200000, "人壽保險", .home, .expense),
            // 醫療保險商戶係保險公司，歸醫療唔歸家居。
            ("醫療保險保費 HKD 850.00 已扣賬，商戶：宏利",
             85000, "宏利", .medical, .expense),
            ("自願醫保 HKD 500.00 已扣賬",
             50000, "自願醫保", .medical, .expense),
            ("危疾保險 HKD 800.00",
             80000, "危疾保險", .medical, .expense),
            ("旅遊保險 HKD 300.00 已付款",
             30000, "旅遊保險", .home, .expense),
            ("意外保險 HKD 200.00 已付款",
             20000, "意外保險", .home, .expense),
            ("儲蓄保險 HKD 5,000.00 已扣賬",
             500000, "儲蓄保險", .home, .expense),
            ("投連險 HKD 5,000.00 已扣賬",
             500000, "投連險", .home, .expense),
            // 年金 QDAP 保費歸其他，唔俾保費判家居。
            ("QDAP保費 HKD 5,000.00 已扣賬",
             500000, "QDAP", .other, .expense),
            ("合資格延期年金保費 HKD 5,000.00 已扣賬",
             500000, "合資格延期年金", .other, .expense),
            ("AlipayHK\n付款成功\n商戶：旅遊保險\n金額：HK$300.00",
             30000, "旅遊保險", .home, .expense),
            // 保險賠償／退款／退保滿期紅利係收入，跟返性質。
            ("保險賠償 HKD 50,000.00 已入賬",
             5000000, "保險賠償", .home, .income),
            ("保險賠償 HKD 50,000.00",
             5000000, "保險賠償", .home, .income),
            ("醫療保險賠償 HKD 5,000.00 已入賬",
             500000, "醫療保險賠償", .medical, .income),
            ("保費退款 HKD 2,000.00 已入賬",
             200000, "保費退款", .home, .income),
            ("退保金 HKD 100,000.00 已入賬",
             10000000, "退保金", .home, .income),
            ("滿期金 HKD 200,000.00 已入賬",
             20000000, "滿期金", .home, .income),
            ("保單紅利 HKD 3,000.00 已入賬",
             300000, "保單紅利", .home, .income),
            ("車保退款 HKD 1,000.00 已入賬",
             100000, "車保退款", .transport, .income),
            ("寵物保險賠償 HKD 2,000.00 已入賬",
             200000, "寵物保險賠償", .misc, .income),
            // 保險代理佣金係收入，唔係保費支出。
            ("保險佣金 HKD 10,000.00 已入賬",
             1000000, "保險佣金", .salary, .income),
            ("保險經紀佣金 HKD 10,000.00 已入賬",
             1000000, "保險經紀佣金", .salary, .income),
            // 保險公司收到保費入賬係供應商收入。
            ("保費 HKD 1,200.00 已入賬",
             120000, "保費", .home, .income),
            ("保費 HKD 1,200.00 入賬",
             120000, "保費", .home, .income),
            // 強積金供款照舊其他，唔俾品牌名判家居保險。
            ("宏利強積金供款 HKD 1,500.00 已扣賬",
             150000, "宏利強積金", .other, .expense),
            // 平安紙／法庭登記費係法律開支，唔當保險。
            ("平安紙 HKD 3,000.00 已付款",
             300000, "平安紙", .other, .expense),
            ("法庭登記費 HKD 1,000.00 已付款",
             100000, "法庭登記費", .other, .expense),
            // 零售商戶買保險書照跟商戶表。
            ("惠康買保險書 HKD 200.00 已付款",
             20000, "惠康", .supermarket, .expense),
            // 去旅行八達通增值照舊交通轉賬。
            ("去旅行八達通增值 HKD 200.00",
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

    // MARK: - 預算／報價／未繳／審批／保額／累計／推廣：錢未郁唔入帳

    func testInsuranceNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／預計／報價係未俾嘅錢。
            "保險預算 HKD 20,000.00",
            "保費預算 HKD 12,000.00",
            "預計保費 HKD 12,000.00",
            "保險報價 HKD 12,000.00",
            "保費報價 HKD 12,000.00",
            // 保費未繳／續保通知錢未郁。
            "保費未繳 HKD 1,200.00",
            "保險費未付 HKD 1,200.00",
            "續保通知：保費 HKD 8,000.00 請繳付",
            // 投保核保／索償理賠審批中未批。
            "投保申請審批中 HKD 1,200.00",
            "核保中：保費 HKD 1,200.00",
            "索償申請審批中 HKD 50,000.00",
            "理賠審批中 HKD 50,000.00",
            // 索償／理賠金額係追討緊嘅數，唔係已收賠償。
            "索償金額 HKD 50,000.00",
            "理賠金額 HKD 50,000.00",
            // 保額／保障額／現金退保價值係快照，唔係交易。
            "保額 HKD 1,000,000.00",
            "保障額 HKD 1,000,000.00",
            "現金價值 HKD 100,000.00",
            "退保價值 HKD 100,000.00",
            // 累計保費／預計紅利快照唔係交易。
            "累計保費 HKD 60,000.00",
            "預計紅利 HKD 3,000.00",
            // 保費付款失敗錢未郁。
            "保險付款失敗：保費 HKD 1,200.00 未能扣賬",
            // 真推廣照忽略，保險字眼唔可以做免死金牌。
            "保險優惠 HKD 5,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫保額同已扣賬保費，入帳保費嗰筆，唔
        // 揀保額爆數。
        switch BankMessageParser.parse(
            "保額 HKD 1,000,000.00，保費 HKD 2,000.00 已扣賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 200000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "保費")
            XCTAssertEqual(parsed.category, .home)
        }
        // 明細寫保費總額同實付保費，入帳實付嗰筆，唔揀
        // 總額雙重計算。
        switch BankMessageParser.parse(
            "保費總額 HKD 100,000.00，實付保費 HKD 2,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 200000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .home)
        }
    }

    // MARK: - CSV 匯入：保險分類預設建議按性質分

    func testCSVInsuranceCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,1200.00,HKD,1200.00,保險,銀行,,,,,,,友邦保費
        2026-09-02 12:00,expense,2000.00,HKD,2000.00,人壽保險,銀行,,,,,,,人壽保險
        2026-09-03 12:00,expense,850.00,HKD,850.00,醫療保險,銀行,,,,,,,醫療保險
        2026-09-04 12:00,expense,500.00,HKD,500.00,自願醫保,銀行,,,,,,,自願醫保
        2026-09-05 12:00,expense,8000.00,HKD,8000.00,車保,銀行,,,,,,,車保
        2026-09-06 12:00,expense,288.00,HKD,288.00,寵物保險,銀行,,,,,,,寵物保險
        2026-09-07 12:00,expense,120.00,HKD,120.00,學生保險,銀行,,,,,,,學生保險
        2026-09-08 12:00,income,50000.00,HKD,50000.00,保險賠償,銀行,,,,,,,保險賠償
        2026-09-09 12:00,income,2000.00,HKD,2000.00,保費退款,銀行,,,,,,,保費退款
        2026-09-10 12:00,expense,5000.00,HKD,5000.00,QDAP,銀行,,,,,,,QDAP保費
        2026-09-11 12:00,income,10000.00,HKD,10000.00,保險佣金,銀行,,,,,,,保險佣金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 11)
        let expected: [ExpenseCategory] = [
            .home, .home, .medical, .medical, .transport,
            .misc, .education, .home, .home, .other, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「保險」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "保險", icon: "🛡️", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "保險")
    }

    // MARK: - 統計：保費支出、賠償收入、代理佣金唔計支出

    func testInsuranceStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(120000, "友邦保費", .expense, .home),
            txn(85000, "醫療保險保費", .expense, .medical),
            txn(800000, "車保", .expense, .transport),
            txn(5000000, "保險賠償", .income, .home),
            txn(1000000, "保險佣金", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 6000000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 1005000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .transport)
        XCTAssertEqual(categories.first?.total, 800000)
    }

    // MARK: - LocalAI：保險開支／賠償主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年保險開支
    /// 27,738（1 月人壽保險保費 10,000＋12 月自願醫保
    /// 850＋家居保險 3,600＋車保 8,000＋寵物保險 288＋
    /// 年金保費 5,000，待確認／未來日期唔計）；今年保
    /// 險賠償連保費退款 57,000。強積金供款（其他）同稅
    /// 款唔計入保險主題。
    func testLocalAIInsuranceTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "人壽保險保費",
                    amountMinor: 1000000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 5), merchant: "自願醫保",
                    amountMinor: 85000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 6), merchant: "家居保險",
                    amountMinor: 360000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 6), merchant: "車保",
                    amountMinor: 800000, direction: .expense,
                    category: .transport),
            seedTxn(date(2026, 12, 7), merchant: "寵物保險",
                    amountMinor: 28800, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 7), merchant: "年金保費",
                    amountMinor: 500000, direction: .expense,
                    category: .other),
            seedTxn(date(2026, 12, 8), merchant: "保險賠償",
                    amountMinor: 5000000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 9), merchant: "醫療保險賠償",
                    amountMinor: 500000, direction: .income,
                    category: .medical),
            seedTxn(date(2026, 12, 9), merchant: "保費退款",
                    amountMinor: 200000, direction: .income,
                    category: .home),
            seedTxn(date(2026, 12, 10), merchant: "保費",
                    amountMinor: 50000, direction: .expense,
                    category: .home, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "保費",
                    amountMinor: 50000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "宏利強積金供款",
                    amountMinor: 150000, direction: .expense,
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
        let expense = answer("今年保險開支幾多？")
        XCTAssertTrue(expense.contains("HKD 27,738.00") && expense.contains("6 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月保險開支幾多？").contains("HKD 17,738.00"))
        // 明講種類只計嗰種，唔俾全部保險總額答非所問。
        XCTAssertTrue(answer("今年醫療保險幾多？").contains("HKD 850.00"))
        XCTAssertTrue(answer("今年自願醫保扣稅幾多？").contains("HKD 850.00"))
        XCTAssertTrue(answer("今年車保幾多？").contains("HKD 8,000.00"))
        XCTAssertTrue(answer("今年保險賠償幾多？").contains("HKD 57,000.00"))
        XCTAssertTrue(answer("今年理賠幾多？").contains("HKD 57,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年保險開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much insurance expenses this year?")
                .contains("HKD 27,738.00"))
    }
}
