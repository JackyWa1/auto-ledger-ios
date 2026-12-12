import XCTest
@testable import AutoLedgerHK

/// Round34：香港移民（移民外國 BN(O)／加拿大／澳洲簽證費、
/// 醫療附加費 IHS、移民顧問律師、移民體檢、良民證、公證
/// 翻譯；來港高才通／優才／專才／受養人簽證、永居申請；
/// 特區護照續期、身份證補領、入境處收費，簽證費／醫療
/// 附加費退款）。分類慣例：唔開新分類，移民開支同退款
/// 一律歸雜費；移民津貼照舊薪金、雅思照舊教育、強積金
/// 永久離港提取照舊資產轉賬、零售商戶買護照套照跟商戶
/// 表。以前嘅缺口：移民用詞全 repo 零命中跌做其他＋未知
/// 商戶、簽證費轉賬成功變轉賬待確認、移民顧問費俾「顧問
/// 費」搶做薪金、移民體檢跌做醫療、移民預算／投資額要求
/// ／申請審批提早入帳雙重計算。另修 parse() 2b 括號：
/// 通知判斷以前唔受明確完成字眼豁免，明細同時寫預算／
/// 目標同已付款會俾吞（Round31–33 明細測試一併受惠）。
final class Round34HKImmigrationTests: XCTestCase {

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

    // MARK: - 移民開支／退款一律雜費

    func testImmigrationExpenseAndRefundMisc() {
        assertCategories([
            ("移民", .misc), ("移民費", .misc),
            ("移民開支", .misc), ("移民顧問費", .misc),
            ("移民律師費", .misc), ("移民申請費", .misc),
            ("移民體檢", .misc), ("移民保險", .misc),
            ("英國移民", .misc), ("加拿大移民", .misc),
            ("簽證", .misc), ("簽證費", .misc),
            ("簽證申請費", .misc), ("工作簽證", .misc),
            ("學生簽證", .misc), ("配偶簽證", .misc),
            ("受養人簽證", .misc), ("探親簽證", .misc),
            ("電子簽證", .misc), ("簽證續期", .misc),
            ("醫療附加費", .misc),
            ("高才通申請", .misc), ("優才計劃", .misc),
            ("專才計劃", .misc), ("永居申請", .misc),
            ("居留權申請", .misc), ("入境處收費", .misc),
            ("護照", .misc), ("護照續期", .misc),
            ("特區護照", .misc), ("身份證補領", .misc),
            ("補領身份證", .misc), ("良民證", .misc),
            ("無犯罪紀錄證明", .misc), ("公證費", .misc),
            ("文件公證", .misc), ("學歷認證費", .misc),
            ("簽證費退款", .misc), ("醫療附加費退款", .misc),
            ("移民費退款", .misc), ("移民顧問費退款", .misc),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 移民津貼薪金、雅思教育、強積金提取其他、
            // 一般體檢醫療、零售商戶照舊，全部唔俾移民搶走。
            ("移民津貼", .salary), ("雅思考試", .education),
            ("IELTS", .education), ("強積金提取", .other),
            ("身體檢查", .medical), ("惠康", .supermarket),
            ("補習社", .education), ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買護照套照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買護照套 HKD 50.00"),
            .supermarket)
        // 移民體檢唔俾體檢醫療搶走，歸雜費。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "移民體檢",
                message: "移民體檢 HKD 3,000.00 已付款"),
            .misc)
        // 簽證費退款跟返開支分類雜費，唔變薪金收入分類。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "簽證費退款",
                message: "簽證費退款 HKD 15,000.00 已入賬"),
            .misc)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("簽證費 HKD 15,000.00 已付款", .misc),
            ("移民顧問費 HKD 30,000.00 已扣賬", .misc),
            ("護照續期 HKD 370.00 已付款", .misc),
            ("簽證費退款 HKD 15,000.00 已入賬", .misc),
            ("高才通申請 HKD 230.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 簽證費／移民顧問費／護照續期係支出商戶；退款唔係。
        for merchant in ["簽證費", "移民顧問費", "護照續期", "良民證"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["簽證費退款", "醫療附加費退款",
                         "移民顧問費退款", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("簽證費退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("醫療附加費退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("移民顧問費退款"))
        // 裸簽證費／移民顧問費唔係收入，捷徑 fallback
        // 唔可以當收入（移民顧問費有「顧問費」字眼）。
        for title in ["簽證費", "移民顧問費", "護照續期", "移民費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 簽證費／退款轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "簽證費 HKD 15,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "簽證費退款 HKD 15,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 移民收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "簽證費",
            message: "簽證費 HKD 15,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "簽證費退款",
            message: "簽證費退款 HKD 15,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseImmigrationEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 簽證費付款係雜費支出，商戶抽得到。
            ("簽證費 HKD 15,000.00 已付款",
             1500000, "簽證費", .misc, .expense),
            // 裸移民簡寫預設支出，唔係轉賬待確認。
            ("移民 HKD 15,000.00",
             1500000, "移民", .misc, .expense),
            // 簽證費轉賬成功係俾外人，唔係自己戶口轉賬。
            ("簽證費 HKD 15,000.00 轉賬成功",
             1500000, "簽證費", .misc, .expense),
            // 移民顧問費唔俾「顧問費」自由工作字眼搶走。
            ("移民顧問費 HKD 30,000.00 已扣賬",
             3000000, "移民顧問費", .misc, .expense),
            ("醫療附加費 HKD 40,000.00 已付款",
             4000000, "醫療附加費", .misc, .expense),
            ("護照續期 HKD 370.00 已付款",
             37000, "護照續期", .misc, .expense),
            ("高才通申請 HKD 230.00 已付款",
             23000, "高才通申請", .misc, .expense),
            // 移民體檢唔俾體檢醫療搶走。
            ("移民體檢 HKD 3,000.00 已付款",
             300000, "移民體檢", .misc, .expense),
            ("良民證 HKD 225.00",
             22500, "良民證", .misc, .expense),
            ("公證費 HKD 1,500.00 已付款",
             150000, "公證費", .misc, .expense),
            ("補領身份證 HKD 370.00 已付款",
             37000, "補領身份證", .misc, .expense),
            // 簽證費退款係收入，跟返雜費分類。
            ("簽證費退款 HKD 15,000.00 已入賬",
             1500000, "簽證費退款", .misc, .income),
            ("簽證費退款 HKD 15,000.00",
             1500000, "簽證費退款", .misc, .income),
            ("醫療附加費退款 HKD 40,000.00 已入賬",
             4000000, "醫療附加費退款", .misc, .income),
            // Round35 sweep：移民顧問費退款係收入雜費，
            // 商戶抽全名，唔俾供應商收入守衛拗做薪金。
            ("移民顧問費退款 HKD 30,000.00 已入賬",
             3000000, "移民顧問費退款", .misc, .income),
            // 移民津貼照舊薪金收入，唔俾移民雜費搶走。
            ("移民津貼 HKD 50,000.00 已入賬",
             5000000, "移民", .salary, .income),
            // 雅思照舊 Round20 教育支出，唔係移民開支。
            ("雅思考試 HKD 2,200.00 已付款",
             220000, "考試費", .education, .expense),
            // 強積金永久離港提取照舊 Round28 資產轉賬，
            // 唔俾移民覆寫做雜費收入。
            ("強積金提取（永久離港） HKD 500,000.00 已入賬",
             50000000, "強積金提取", .other, .transfer),
            // 零售商戶買護照套照跟商戶表。
            ("惠康買護照套 HKD 50.00 已付款",
             5000, "惠康", .supermarket, .expense),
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

    // MARK: - 預算／報價／審批／投資額要求／累計／推廣：錢未郁唔入帳

    func testImmigrationNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／報價／預計係未俾嘅錢。
            "移民預算 HKD 500,000.00",
            "移民報價 HKD 80,000.00",
            "預計移民費 HKD 80,000.00",
            // 簽證申請審批中未俾未退。
            "簽證申請審批中 HKD 15,000.00",
            // 投資移民投資額／資金證明係要求快照，唔係支出。
            "投資移民投資額要求 HKD 30,000,000.00",
            "資金證明要求 HKD 500,000.00",
            // 簽證費未繳錢未郁。
            "簽證費未繳 HKD 15,000.00",
            // 累計移民開支快照唔係交易。
            "累計移民開支 HKD 200,000.00",
            // 移民付款失敗錢未郁。
            "移民付款失敗：簽證費 HKD 15,000.00 未能扣賬",
            // 真推廣照忽略，移民字眼唔可以做免死金牌。
            "移民優惠 HKD 100.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款簽證費，入帳付款嗰筆
        // （parse 2b 括號修復後，明確完成字眼贏通知判斷）。
        switch BankMessageParser.parse(
            "移民預算 HKD 500,000.00，簽證費 HKD 15,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1500000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .misc)
        }
    }

    // MARK: - CSV 匯入：移民分類預設建議雜費

    func testCSVImmigrationCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,15000.00,HKD,15000.00,移民,銀行,,,,,,,簽證費
        2026-12-02 12:00,expense,30000.00,HKD,30000.00,移民顧問,銀行,,,,,,,移民顧問費
        2026-12-03 12:00,expense,370.00,HKD,370.00,護照續期,銀行,,,,,,,護照續期
        2026-12-04 12:00,income,15000.00,HKD,15000.00,簽證費退款,銀行,,,,,,,簽證費退款
        2026-12-05 12:00,expense,3000.00,HKD,3000.00,移民體檢,銀行,,,,,,,移民體檢
        2026-12-06 12:00,expense,230.00,HKD,230.00,高才通,銀行,,,,,,,高才通申請
        2026-12-07 12:00,expense,370.00,HKD,370.00,身份證補領,銀行,,,,,,,補領身份證
        2026-12-08 12:00,expense,1500.00,HKD,1500.00,公證費,銀行,,,,,,,文件公證
        2026-12-09 12:00,income,50000.00,HKD,50000.00,移民津貼,銀行,,,,,,,移民津貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 9)
        // Round35 sweep：身份證補領／公證費 exact-key
        // 補返雜費，移民津貼跟 parser 歸薪金唔係雜費。
        let expected: [ExpenseCategory] = [
            .misc, .misc, .misc, .misc, .misc, .misc,
            .misc, .misc, .salary,
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「移民」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "移民", icon: "✈️", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "移民")
    }

    // MARK: - 統計：移民支出、簽證費退款收入、轉賬唔計

    func testImmigrationStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(1500000, "簽證費", .expense, .misc),
            txn(3000000, "移民顧問費", .expense, .misc),
            txn(1500000, "簽證費退款", .income, .misc),
            txn(50000000, "強積金提取", .transfer, .other),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 1500000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 4500000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .misc)
        XCTAssertEqual(categories.first?.total, 4500000)
    }

    // MARK: - LocalAI：移民開支／簽證費退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年移民開支
    /// 45,370（1 月簽證費 15,000＋12 月移民顧問費 30,000
    /// ＋護照續期 370，待確認／未來日期唔計）；今年退
    /// 款主題 15,370（簽證費退款 15,000＋護照費退款
    /// 370）。寵物糧（雜費）唔計入移民主題。
    func testLocalAIImmigrationTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "簽證費",
                    amountMinor: 1500000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 5), merchant: "移民顧問費",
                    amountMinor: 3000000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 6), merchant: "護照續期",
                    amountMinor: 37000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 7), merchant: "簽證費退款",
                    amountMinor: 1500000, direction: .income,
                    category: .misc),
            seedTxn(date(2026, 12, 9), merchant: "護照費退款",
                    amountMinor: 37000, direction: .income,
                    category: .misc),
            seedTxn(date(2026, 12, 8), merchant: "簽證費",
                    amountMinor: 50000, direction: .expense,
                    category: .misc, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "簽證費",
                    amountMinor: 50000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 1), merchant: "寵物糧",
                    amountMinor: 50000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年移民開支幾多？")
        XCTAssertTrue(expense.contains("HKD 45,370.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月移民開支幾多？").contains("HKD 30,370.00"))
        // 退款主題合併計：簽證費退款 15,000＋護照費
        // 退款 370＝15,370。
        XCTAssertTrue(answer("今年簽證費退款幾多？").contains("HKD 15,370.00"))
        // Round35 sweep：護照費退款入退款主題（唔係
        // 移民開支），護照費／高才通問法入移民主題。
        XCTAssertTrue(answer("今年護照費退款幾多？").contains("HKD 15,370.00"))
        XCTAssertTrue(answer("今年護照費幾多？").contains("HKD 45,370.00"))
        XCTAssertTrue(answer("今年高才通幾多？").contains("HKD 45,370.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年移民開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much immigration expenses this year?")
                .contains("HKD 45,370.00"))
    }
}
