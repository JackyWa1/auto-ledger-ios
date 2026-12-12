import XCTest
@testable import AutoLedgerHK

/// Round35：香港護老／長期護理（院舍月費按金宿位院舍券、
/// 社區照顧服務券自付額、日間照顧／暫託／喘息、護老者
/// 支援、居家安老／長期護理、認知障礙／腦退化訓練、
/// 輔具租借／護理床／氧氣機、樂齡家居改裝／扶手安裝，
/// 院舍按金退回／院舍費退款）。分類慣例：唔開新分類，
/// 護老開支同退款一律歸醫療（跟 Round19 護老院／陪診／
/// 平安鐘一致）；照顧者／護老者津貼照舊薪金、捐款俾
/// 院舍照舊慈善雜費、外傭照舊家居、樂悠咭照舊交通、
/// 零售商戶買護理床照跟商戶表。以前嘅缺口：護老用詞
/// 全 repo 零命中跌做其他＋未知商戶、院舍按金俾裸
/// 「按金」搬屋表搶做家居、東華三院院舍月費俾機構名
/// 搶做慈善雜費、院舍月費轉賬成功變轉賬待確認、護老
/// 預算／院舍報價／輪候宿位／累計護老開支提早入帳
/// 雙重計算。
final class Round35HKElderlyCareTests: XCTestCase {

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

    // MARK: - 護老開支／退款一律醫療

    func testElderlyCareExpenseAndRefundMedical() {
        assertCategories([
            ("護老開支", .medical), ("護老費", .medical),
            ("長者照顧開支", .medical), ("長者照顧費", .medical),
            ("長者照顧服務", .medical),
            ("院舍", .medical), ("院舍月費", .medical),
            ("院舍費用", .medical), ("院舍按金", .medical),
            ("院舍宿位", .medical), ("院舍券", .medical),
            ("長者院舍", .medical), ("護養院", .medical),
            ("安老宿位", .medical), ("宿位費", .medical),
            ("安老服務", .medical), ("長者服務費", .medical),
            ("社區照顧服務券", .medical), ("社區照顧券", .medical),
            ("社區照顧服務", .medical), ("社區照顧", .medical),
            ("改善家居及社區照顧", .medical),
            ("綜合家居照顧", .medical),
            ("日間照顧中心", .medical), ("長者日間照顧", .medical),
            ("長者地區中心", .medical), ("長者鄰舍中心", .medical),
            ("暫託宿位", .medical), ("長者暫託", .medical),
            ("暫託服務", .medical), ("暫託費", .medical),
            ("喘息服務", .medical),
            ("護老者支援", .medical), ("照顧者支援", .medical),
            ("居家安老", .medical), ("長期護理", .medical),
            ("長期護理保險", .medical),
            ("認知障礙症", .medical), ("認知障礙", .medical),
            ("腦退化", .medical), ("記憶門診", .medical),
            ("認知訓練", .medical), ("柏金遜", .medical),
            ("吞嚥治療", .medical), ("護送服務", .medical),
            ("輔具租借", .medical), ("輪椅租借", .medical),
            ("護理床", .medical), ("醫療床", .medical),
            ("氧氣機", .medical), ("呼吸機", .medical),
            ("浴椅", .medical), ("便椅", .medical),
            ("防褥瘡床褥", .medical), ("造口用品", .medical),
            ("樂齡家居改裝", .medical), ("長者家居改裝", .medical),
            ("扶手安裝", .medical), ("長者扶手", .medical),
            ("院舍按金退回", .medical), ("院舍費退款", .medical),
            ("暫託費退款", .medical),
            ("RESIDENTIAL CARE HOME", .medical),
            ("CARE HOME", .medical), ("RESPITE CARE", .medical),
            ("COMMUNITY CARE VOUCHER", .medical),
            ("DEMENTIA CARE", .medical),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 津貼薪金、捐款慈善雜費、外傭家居、樂悠咭
            // 交通、零售商戶、一般按金搬屋，全部唔俾護老
            // 搶走。
            ("照顧者津貼", .salary), ("護老者津貼", .salary),
            ("外傭", .home), ("家傭", .home),
            ("樂悠咭", .transport), ("復康巴士", .transport),
            ("惠康", .supermarket), ("租金按金", .home),
            ("按金退回", .home), ("信用卡還款", .other),
            ("寵物醫院", .misc),
        ])
        // 商戶名優先過全文：惠康買護理床照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買護理床 HKD 3,000.00 已付款"),
            .supermarket)
        // 院舍按金唔俾裸「按金」搬屋表搶走，歸醫療。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "院舍按金",
                message: "院舍按金 HKD 20,000.00 已付款"),
            .medical)
        // 機構院舍月費唔俾機構名慈善表搶走，歸醫療；
        // 明講捐款先係慈善雜費。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "東華三院",
                message: "東華三院院舍月費 HKD 12,000.00 已扣賬"),
            .medical)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "東華三院",
                message: "東華三院安老院捐款 HKD 1,000.00 已扣賬"),
            .misc)
        // 院舍按金退回跟返開支分類醫療，唔變家居／薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "院舍按金退回",
                message: "院舍按金退回 HKD 20,000.00 已入賬"),
            .medical)
        // 暫託幼兒係育兒，唔當護老醫療。
        XCTAssertNotEqual(
            BankMessageParser.category(merchant: "暫託幼兒", message: ""),
            .medical)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("院舍月費 HKD 12,000.00 已付款", .medical),
            ("社區照顧券自付額 HKD 800.00 已付款", .medical),
            ("長者暫託 HKD 1,500.00 已付款", .medical),
            ("院舍按金退回 HKD 20,000.00 已入賬", .medical),
            ("照顧者津貼 HKD 3,000.00 已入賬", .salary),
            ("租金按金 HKD 30,000.00 已付款", .home),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 院舍月費／社區照顧券／暫託費係支出商戶；退款唔係。
        for merchant in ["院舍月費", "社區照顧券", "長者暫託", "護老開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["院舍按金退回", "院舍費退款", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("院舍按金退回"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("院舍費退款"))
        // 裸護老開支／院舍月費唔係收入，捷徑 fallback
        // 唔可以當收入。
        for title in ["護老開支", "院舍月費", "社區照顧券", "長者暫託"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 院舍月費／按金退回轉賬成功係外部收支，唔係強
        // 轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "院舍月費 HKD 12,000.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "院舍按金退回 HKD 20,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 護老收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "院舍月費",
            message: "院舍月費 HKD 12,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "院舍按金退回",
            message: "院舍按金退回 HKD 20,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseElderlyCareEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 院舍月費付款係醫療支出，商戶抽得到。
            ("院舍月費 HKD 12,000.00 已付款",
             1200000, "院舍月費", .medical, .expense),
            // 裸院舍簡寫預設支出，唔係轉賬待確認。
            ("院舍 HKD 12,000.00",
             1200000, "院舍", .medical, .expense),
            // 院舍月費轉賬成功係俾外人，唔係自己戶口轉賬。
            ("院舍月費 HKD 12,000.00 轉賬成功",
             1200000, "院舍月費", .medical, .expense),
            ("社區照顧券自付額 HKD 800.00 已付款",
             80000, "社區照顧券", .medical, .expense),
            ("長者暫託 HKD 1,500.00 已付款",
             150000, "長者暫託", .medical, .expense),
            // 機構院舍月費唔俾機構名搶做慈善雜費。
            ("東華三院院舍月費 HKD 12,000.00 已扣賬",
             1200000, "東華三院", .medical, .expense),
            // 院舍按金唔俾裸「按金」搶做搬屋家居。
            ("院舍按金 HKD 20,000.00 已付款",
             2000000, "院舍按金", .medical, .expense),
            ("認知障礙訓練 HKD 600.00 已付款",
             60000, "認知障礙", .medical, .expense),
            ("AlipayHK\n付款成功\n商戶：扶手安裝\n金額：HK$2,500.00",
             250000, "扶手安裝", .medical, .expense),
            // 院舍按金退回係收入，跟返醫療分類。
            ("院舍按金退回 HKD 20,000.00 已入賬",
             2000000, "院舍按金退回", .medical, .income),
            ("院舍按金退回 HKD 20,000.00",
             2000000, "院舍按金退回", .medical, .income),
            ("院舍費退款 HKD 3,000.00 已入賬",
             300000, "院舍費退款", .medical, .income),
            // 照顧者津貼照舊薪金收入，唔俾護老醫療搶走。
            ("照顧者津貼 HKD 3,000.00 已入賬",
             300000, "未知商戶", .salary, .income),
            // 捐款俾院舍照舊慈善雜費支出。
            ("捐款俾院舍 HKD 1,000.00 已扣賬",
             100000, "捐款", .misc, .expense),
            // 外傭照舊家居支出，唔係護老醫療。
            ("外傭月薪 HKD 5,000.00 已付款，商戶：外傭",
             500000, "外傭", .home, .expense),
            // 樂悠咭增值照舊交通轉賬。
            ("樂悠咭增值 HKD 200.00",
             20000, "樂悠咭", .transport, .transfer),
            // 零售商戶買護理床照跟商戶表。
            ("惠康買護理床 HKD 3,000.00 已付款",
             300000, "惠康", .supermarket, .expense),
            // 一般租金按金照舊搬屋家居。
            ("租金按金 HKD 30,000.00 已付款",
             3000000, "租金按金", .home, .expense),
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

    // MARK: - 預算／報價／輪候／評估／審批／累計／推廣：錢未郁唔入帳

    func testElderlyCareNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／報價／預計係未俾嘅錢。
            "護老預算 HKD 200,000.00",
            "院舍報價 HKD 12,000.00",
            "預計院舍費 HKD 12,000.00",
            // 輪候宿位／統一評估未俾未退。
            "輪候宿位 HKD 12,000.00",
            "安老服務統一評估結果 HKD 12,000.00",
            // 暫託申請審批中未俾。
            "暫託申請審批中 HKD 1,500.00",
            // 院舍月費未繳錢未郁。
            "院舍月費未繳 HKD 12,000.00",
            // 累計護老開支快照唔係交易。
            "累計護老開支 HKD 150,000.00",
            // 護老付款失敗錢未郁。
            "護老付款失敗：院舍月費 HKD 12,000.00 未能扣賬",
            // 真推廣照忽略，長者字眼唔可以做免死金牌。
            "長者咭優惠 HKD 100.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款院舍月費，入帳付款嗰筆
        // （明確完成字眼贏通知判斷）。
        switch BankMessageParser.parse(
            "護老預算 HKD 200,000.00，院舍月費 HKD 12,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 1200000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .medical)
        }
    }

    // MARK: - CSV 匯入：護老分類預設建議醫療

    func testCSVElderlyCareCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,12000.00,HKD,12000.00,院舍,銀行,,,,,,,院舍月費
        2026-12-02 12:00,expense,800.00,HKD,800.00,社區照顧,銀行,,,,,,,社區照顧券
        2026-12-03 12:00,expense,1500.00,HKD,1500.00,暫託,銀行,,,,,,,長者暫託
        2026-12-04 12:00,expense,600.00,HKD,600.00,認知障礙,銀行,,,,,,,認知訓練
        2026-12-05 12:00,income,20000.00,HKD,20000.00,院舍按金退回,銀行,,,,,,,院舍按金退回
        2026-12-06 12:00,expense,14300.00,HKD,14300.00,護老開支,銀行,,,,,,,護老開支
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .medical, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「院舍」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "院舍", icon: "🧓", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "院舍")
    }

    // MARK: - 統計：護老支出、院舍按金退回收入、津貼唔計支出

    func testElderlyCareStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(1200000, "院舍月費", .expense, .medical),
            txn(80000, "社區照顧券", .expense, .medical),
            txn(150000, "長者暫託", .expense, .medical),
            txn(2000000, "院舍按金退回", .income, .medical),
            txn(300000, "照顧者津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 2300000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 1430000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .medical)
        XCTAssertEqual(categories.first?.total, 1430000)
    }

    // MARK: - LocalAI：護老開支／院舍按金退回主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年護老開支
    /// 14,300（1 月院舍月費 12,000＋12 月社區照顧券
    /// 800＋長者暫託 1,500，待確認／未來日期唔計）；
    /// 今年院舍按金退回 20,000。寵物糧（雜費）／孝親費
    /// （家居）唔計入護老主題。
    func testLocalAIElderlyCareTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "院舍月費",
                    amountMinor: 1200000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 5), merchant: "社區照顧券",
                    amountMinor: 80000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 6), merchant: "長者暫託",
                    amountMinor: 150000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 7), merchant: "院舍按金退回",
                    amountMinor: 2000000, direction: .income,
                    category: .medical),
            seedTxn(date(2026, 12, 8), merchant: "院舍月費",
                    amountMinor: 50000, direction: .expense,
                    category: .medical, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "院舍月費",
                    amountMinor: 50000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 1), merchant: "寵物糧",
                    amountMinor: 50000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 1), merchant: "孝親費",
                    amountMinor: 300000, direction: .expense,
                    category: .home),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年護老開支幾多？")
        XCTAssertTrue(expense.contains("HKD 14,300.00") && expense.contains("3 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月護老開支幾多？").contains("HKD 2,300.00"))
        XCTAssertTrue(answer("今年院舍按金退回幾多？").contains("HKD 20,000.00"))
        // Round36 sweep：院舍按金退款問法入返退款主題。
        XCTAssertTrue(answer("今年院舍按金退款幾多？").contains("HKD 20,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年護老開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much elderly care expenses this year?")
                .contains("HKD 14,300.00"))
    }

    // MARK: - Round36 compile sweep 修 Round35

    func testRound36SweepFixes() {
        // 防褥瘡床褥含裸「床褥」裝修購物詞，分類要醫療
        // 唔係購物（category() 以前俾裝修預檢搶走）。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "防褥瘡床褥", message: ""),
            .medical)
        XCTAssertEqual(
            BankMessageParser.category(merchant: "扶手安裝", message: ""),
            .medical)
        // 護老者津貼已付款係津貼薪金，唔俾裸「護老」＋
        // 已付款搶做醫療支出。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "未知商戶",
                message: "護老者津貼 HKD 3,000.00 已付款"),
            .salary)
        // 院舍按金退回明講已付款（銀行俾返退款）係收入，
        // 唔係醫療支出。
        switch BankMessageParser.parse(
            "院舍按金退回 HKD 20,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 2000000)
            XCTAssertEqual(parsed.direction, .income)
            XCTAssertEqual(parsed.merchant, "院舍按金退回")
            XCTAssertEqual(parsed.category, .medical)
        }
        // CSV exact-key：護老費建議醫療、照顧者津貼薪金。
        let sample = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,5000.00,HKD,5000.00,護老費,銀行,,,,,,,護老費
        2026-12-02 12:00,income,3000.00,HKD,3000.00,照顧者津貼,銀行,,,,,,,照顧者津貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(
            ChingCSVImporter.resolveCategory(row: rows[0], choices: [:]).category,
            .medical)
        XCTAssertEqual(
            ChingCSVImporter.resolveCategory(row: rows[1], choices: [:]).category,
            .salary)
    }
}
