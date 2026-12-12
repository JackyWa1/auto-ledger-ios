import XCTest
@testable import AutoLedgerHK

/// Round42：香港成人興趣（陶藝／花藝／烹飪／烘焙／
/// 咖啡拉花／品酒工作坊、鋼琴結他小提琴音樂堂、繪畫
/// 書法舞蹈堂、圍棋棋藝會費、攝影模型手作編織木工園
/// 藝工作坊、露營營地行山團釣魚船潛水衝浪體驗、密室
/// 逃脫劇本殺桌遊 cafe 夾公仔、博物館展覽演奏會門
/// 票、通利琴行柏斯琴行毅成戶外等品牌、樂器相機模型
/// 釣具露營行山用品、導師認證課程、工作坊門票退款、
/// 導師收入興趣津貼）。分類慣例：唔開新分類，按性質
/// 分——工作坊堂費營地門票體驗一律娛樂、用品器材同
/// 琴行戶外攝影零售購物、導師認證課程教育、導師收入
/// 同興趣津貼薪金；兒童興趣班（鋼琴班／畫班／舞蹈
/// 班）照舊教育。以前嘅缺口：陶藝／花藝／烹飪／烘焙
/// ／露營／行山／桌遊／劇本殺／博物館門票／通利琴行
/// 全 repo 零命中（裸陶藝工作坊未知商戶＋其他＋轉賬
/// 待確認）、裸工作坊費冇方向覆寫、工作坊費轉賬成功
/// 變自己戶口轉賬、工作坊退款裸簡寫變轉賬待確認、結
/// 他帳篷俾活動字眼判錯、興趣預算報價免費工作坊提早
/// 入帳雙重計算。
final class Round42HKHobbyTests: XCTestCase {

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

    // MARK: - 興趣按性質分類，導師收入歸薪金

    func testHobbyCategoriesByNature() {
        assertCategories([
            // 工作坊／堂費／營地／門票／體驗：娛樂。
            ("興趣開支", .entertainment), ("興趣堂", .entertainment),
            ("興趣堂費", .entertainment), ("工作坊", .entertainment),
            ("工作坊費", .entertainment),
            ("陶藝工作坊", .entertainment), ("陶藝堂", .entertainment),
            ("花藝工作坊", .entertainment), ("插花堂", .entertainment),
            ("烹飪工作坊", .entertainment), ("烘焙工作坊", .entertainment),
            ("咖啡拉花堂", .entertainment), ("品酒會", .entertainment),
            ("鋼琴堂", .entertainment), ("鋼琴堂費", .entertainment),
            ("結他堂", .entertainment), ("小提琴堂", .entertainment),
            ("音樂堂", .entertainment), ("畫畫工作坊", .entertainment),
            ("書法堂", .entertainment), ("舞蹈堂", .entertainment),
            ("芭蕾舞堂", .entertainment), ("圍棋會費", .entertainment),
            ("棋藝會費", .entertainment), ("攝影工作坊", .entertainment),
            ("模型工作坊", .entertainment), ("手作工作坊", .entertainment),
            ("編織堂", .entertainment), ("木工工作坊", .entertainment),
            ("園藝工作坊", .entertainment),
            ("露營營地費", .entertainment), ("營地費", .entertainment),
            ("行山團費", .entertainment), ("釣魚船費", .entertainment),
            ("潛水體驗", .entertainment), ("衝浪體驗", .entertainment),
            ("密室逃脫", .entertainment), ("劇本殺", .entertainment),
            ("桌遊cafe", .entertainment), ("夾公仔", .entertainment),
            ("博物館門票", .entertainment), ("展覽門票", .entertainment),
            ("演奏會門票", .entertainment), ("演唱會門票", .entertainment),
            // 用品器材／琴行戶外品牌購物、導師課程教育。
            ("興趣用品", .shopping), ("樂器", .shopping),
            ("鋼琴", .shopping), ("結他", .shopping),
            ("小提琴", .shopping), ("相機", .shopping),
            ("鏡頭", .shopping), ("模型", .shopping),
            ("帳篷", .shopping), ("露營用品", .shopping),
            ("行山鞋", .shopping), ("魚竿", .shopping),
            ("畫具", .shopping), ("黑膠唱片", .shopping),
            ("耳機", .shopping), ("盆栽", .shopping),
            ("桌遊", .shopping), ("通利琴行", .shopping),
            ("柏斯琴行", .shopping), ("TOM LEE MUSIC", .shopping),
            ("毅成戶外", .shopping), ("PROTREK", .shopping),
            ("鋼琴導師課程", .education), ("樂理課程", .education),
            ("品酒課程", .education), ("咖啡師課程", .education),
            ("潛水證書課程", .education),
            // 退款跟返開支分類娛樂。
            ("工作坊退款", .entertainment),
            ("工作坊退回", .entertainment),
            ("興趣堂退款", .entertainment),
            ("營地費退款", .entertainment),
            ("門票退款", .entertainment),
            // 導師收入／興趣津貼係收入，歸薪金唔歸娛樂。
            ("興趣導師收入", .salary),
            ("鋼琴老師收入", .salary), ("教琴收入", .salary),
            ("工作坊收入", .salary), ("興趣津貼", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 兒童興趣班教育、婚禮攝影社交、樂器保險家
            // 居、零售商戶／信用卡還款，全部唔俾興趣搶
            // 走。
            ("興趣班", .education), ("鋼琴班", .education),
            ("畫班", .education), ("舞蹈班", .education),
            ("鋼琴考試", .education),
            ("婚禮攝影費", .social),
            ("樂器保險", .home), ("保費", .home),
            ("惠康", .supermarket), ("星巴克", .dining),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買帳篷照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買帳篷 HKD 199.00 已付款"),
            .supermarket)
        // 活動商戶買用品照歸娛樂，唔俾用品字眼搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "鋼琴堂",
                message: "鋼琴堂買鋼琴 HKD 28,000.00 已付款"),
            .entertainment)
        // 工作坊退款跟返開支分類娛樂，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "工作坊退款",
                message: "工作坊退款 HKD 680.00 已入賬"),
            .entertainment)
        // 工作坊收到堂費入賬係供應商收入，分類照歸娛
        // 樂，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "工作坊費", message: "工作坊費 HKD 680.00 已入賬"),
            .entertainment)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("陶藝工作坊 HKD 680.00 已扣賬", .entertainment),
            ("鋼琴堂 HKD 450.00 已付款", .entertainment),
            ("博物館門票 HKD 50.00 已付款", .entertainment),
            ("工作坊退款 HKD 680.00 已入賬", .entertainment),
            ("鋼琴老師收入 HKD 12,000.00 已入賬", .salary),
            ("結他 HKD 2,800.00 已付款", .shopping),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["陶藝工作坊", "鋼琴堂", "營地費", "通利琴行"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["工作坊退款", "鋼琴老師收入",
                         "興趣津貼", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：工作坊費已入賬／存入／到帳
        // ／轉入唔係支出商戶，捷徑 fallback 唔可以當支
        // 出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "工作坊費" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("工作坊費" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("工作坊退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("鋼琴老師收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("興趣津貼"))
        for title in ["陶藝工作坊", "鋼琴堂", "營地費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 工作坊費／退款轉賬成功係外部收支，唔係強轉
        // 賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "工作坊費 HKD 680.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "工作坊退款 HKD 680.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "工作坊費",
            message: "工作坊費 HKD 680.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "工作坊退款",
            message: "工作坊退款 HKD 680.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseHobbyEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("陶藝工作坊 HKD 680.00 已扣賬",
             68000, "陶藝工作坊", .entertainment, .expense),
            // 裸活動簡寫預設支出，唔係轉賬待確認。
            ("陶藝工作坊 HKD 680.00",
             68000, "陶藝工作坊", .entertainment, .expense),
            ("鋼琴堂 HKD 450.00 已付款",
             45000, "鋼琴堂", .entertainment, .expense),
            // 工作坊費轉賬成功係俾工作坊，唔係自己戶口
            // 轉賬。
            ("工作坊費 HKD 680.00 轉賬成功",
             68000, "工作坊費", .entertainment, .expense),
            ("露營營地費 HKD 300.00 轉賬成功",
             30000, "露營營地費", .entertainment, .expense),
            ("博物館門票 HKD 50.00 已付款",
             5000, "博物館門票", .entertainment, .expense),
            ("密室逃脫 HKD 280.00 已付款",
             28000, "密室逃脫", .entertainment, .expense),
            ("咖啡拉花堂 HKD 380.00 已付款",
             38000, "咖啡拉花堂", .entertainment, .expense),
            ("AlipayHK\n付款成功\n商戶：陶藝工作坊\n金額：HK$680.00",
             68000, "陶藝工作坊", .entertainment, .expense),
            // 工作坊／門票退款退回係收入，跟返娛樂。
            ("工作坊退款 HKD 680.00 已入賬",
             68000, "工作坊退款", .entertainment, .income),
            ("門票退款 HKD 50.00",
             5000, "門票退款", .entertainment, .income),
            ("工作坊退回 HKD 680.00 已入賬",
             68000, "工作坊退回", .entertainment, .income),
            // 導師收入／興趣津貼係收入，唔係堂費支出。
            ("鋼琴老師收入 HKD 12,000.00 已入賬",
             1200000, "鋼琴老師收入", .salary, .income),
            ("興趣津貼 HKD 500.00 已入賬",
             50000, "興趣津貼", .salary, .income),
            // 工作坊收到堂費入賬／存入係供應商收入。
            ("工作坊費 HKD 680.00 已入賬",
             68000, "工作坊費", .entertainment, .income),
            ("工作坊費 HKD 680.00 存入",
             68000, "工作坊費", .entertainment, .income),
            // 用品器材／琴行品牌係購物。
            ("結他 HKD 2,800.00 已付款",
             280000, "結他", .shopping, .expense),
            ("帳篷 HKD 1,200.00 已付款",
             120000, "帳篷", .shopping, .expense),
            ("通利琴行 HKD 3,800.00 已扣賬",
             380000, "通利琴行", .shopping, .expense),
            // 零售商戶買用品照跟商戶表。
            ("惠康買帳篷 HKD 199.00 已付款",
             19900, "惠康", .supermarket, .expense),
            ("迪卡儂買帳篷 HKD 899.00 已付款",
             89900, "迪卡儂", .shopping, .expense),
            // 兒童鋼琴班照舊教育，唔當成人興趣娛樂。
            ("鋼琴班 HKD 800.00 已付款",
             80000, "鋼琴班", .education, .expense),
            // 樂器保險照舊家居保險，唔當興趣娛樂。
            ("樂器保險 HKD 300.00 已付款",
             30000, "樂器保險", .home, .expense),
            // 導師課程教育。
            ("鋼琴導師課程 HKD 9,800.00 已付款",
             980000, "鋼琴導師課程", .education, .expense),
            // 去工作坊八達通增值照舊交通轉賬。
            ("去工作坊八達通增值 HKD 200.00",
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

    // MARK: - 預算／報價／未繳／抽籤／免費工作坊／推廣：錢未郁唔入帳

    func testHobbyNoticesAndPromoIgnored() {
        let ignored = [
            "興趣預算 HKD 6,000.00",
            "預計興趣費 HKD 6,000.00",
            "工作坊報價 HKD 680.00",
            "鋼琴堂報價 HKD 9,800.00",
            "工作坊未繳 HKD 680.00",
            "營地抽籤 HKD 300.00",
            "累計興趣開支 HKD 12,000.00",
            "免費工作坊 HKD 680.00",
            "免費興趣堂 HKD 450.00",
            "興趣付款失敗：工作坊費 HKD 680.00 未能扣賬",
            // 真推廣照忽略，興趣字眼唔可以做免死金牌。
            "興趣優惠 HKD 5,000.00，立即參加，條款及細則適用",
            // Round43 sweep：冇興趣名詞嘅通知複合詞入口。
            "預計堂費 HKD 450.00",
            "興趣總額 HKD 6,000.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬工作坊費同興趣預算，入帳工
        // 作坊費嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "工作坊費 HKD 680.00 已扣賬，興趣預算 HKD 6,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 68000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "工作坊費")
            XCTAssertEqual(parsed.category, .entertainment)
        }
    }

    // MARK: - CSV 匯入：興趣分類預設建議按性質分

    func testCSVHobbyCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,680.00,HKD,680.00,興趣,銀行,,,,,,,陶藝工作坊
        2026-09-02 12:00,expense,450.00,HKD,450.00,鋼琴堂,銀行,,,,,,,鋼琴堂
        2026-09-03 12:00,expense,300.00,HKD,300.00,露營,銀行,,,,,,,營地費
        2026-09-04 12:00,expense,50.00,HKD,50.00,博物館門票,銀行,,,,,,,博物館門票
        2026-09-05 12:00,expense,2800.00,HKD,2800.00,樂器,銀行,,,,,,,結他
        2026-09-06 12:00,expense,1200.00,HKD,1200.00,露營用品,銀行,,,,,,,帳篷
        2026-09-07 12:00,expense,9800.00,HKD,9800.00,鋼琴導師課程,銀行,,,,,,,導師課程
        2026-09-08 12:00,income,12000.00,HKD,12000.00,鋼琴老師收入,銀行,,,,,,,教琴收入
        2026-09-09 12:00,income,680.00,HKD,680.00,工作坊退款,銀行,,,,,,,工作坊退款
        2026-09-10 12:00,expense,800.00,HKD,800.00,興趣班,銀行,,,,,,,鋼琴班
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 10)
        let expected: [ExpenseCategory] = [
            .entertainment, .entertainment, .entertainment,
            .entertainment, .shopping, .shopping, .education,
            .salary, .entertainment, .education
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「興趣」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "興趣", icon: "🎨", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "興趣")
    }

    // MARK: - 統計：興趣支出、退款收入、導師收入唔計支出

    func testHobbyStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(68000, "陶藝工作坊", .expense, .entertainment),
            txn(45000, "鋼琴堂", .expense, .entertainment),
            txn(280000, "結他", .expense, .shopping),
            txn(68000, "工作坊退款", .income, .entertainment),
            txn(1200000, "鋼琴老師收入", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 1268000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 393000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .shopping)
        XCTAssertEqual(categories.first?.total, 280000)
    }

    // MARK: - LocalAI：興趣開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年興趣開支
    /// 1,760（1 月陶藝工作坊 680＋12 月鋼琴堂 450＋營
    /// 地費 300＋博物館門票 50＋密室逃脫 280，待確認／
    /// 未來日期唔計）；今年興趣退款 730。迪卡儂用品
    /// （購物）同鋼琴班（教育）唔計入興趣主題。
    func testLocalAIHobbyTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "陶藝工作坊",
                    amountMinor: 68000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 5), merchant: "鋼琴堂",
                    amountMinor: 45000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 6), merchant: "營地費",
                    amountMinor: 30000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 6), merchant: "博物館門票",
                    amountMinor: 5000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 7), merchant: "密室逃脫",
                    amountMinor: 28000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 8), merchant: "工作坊退款",
                    amountMinor: 68000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 9), merchant: "門票退款",
                    amountMinor: 5000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 10), merchant: "陶藝工作坊",
                    amountMinor: 50000, direction: .expense,
                    category: .entertainment, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "陶藝工作坊",
                    amountMinor: 50000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 1), merchant: "迪卡儂",
                    amountMinor: 89900, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 1), merchant: "鋼琴班",
                    amountMinor: 80000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 1), merchant: "鋼琴老師收入",
                    amountMinor: 1200000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年興趣開支幾多？")
        XCTAssertTrue(expense.contains("HKD 1,760.00") && expense.contains("5 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月興趣開支幾多？").contains("HKD 1,080.00"))
        // 明講種類只計嗰種，唔俾全部興趣總額答非所問。
        XCTAssertTrue(answer("今年工作坊幾多？").contains("HKD 680.00"))
        XCTAssertTrue(answer("今年鋼琴堂幾多？").contains("HKD 450.00"))
        XCTAssertTrue(answer("今年露營幾多？").contains("HKD 300.00"))
        XCTAssertTrue(answer("今年興趣退款幾多？").contains("HKD 730.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年興趣開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much hobby expenses this year?")
                .contains("HKD 1,760.00"))
    }
}
