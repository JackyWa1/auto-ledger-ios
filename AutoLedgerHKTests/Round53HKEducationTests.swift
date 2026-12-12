import XCTest
@testable import AutoLedgerHK

/// Round53：香港日常教育深挖（成人／持續進修／
/// 專業嗰套，唔重複 Round37 學校同 Round20 學
/// 生：教育進修培訓課程學習泛稱、網課網上遙距
/// 錄播直播一對一小組課程學習平台、語言課程語
/// 言班、專業證書文憑學位碩士博士大學課程、成
/// 人職業技能在職培訓、講座研討會、教材參考書
/// 練習冊題庫學習用品圖書證、考牌專業資格會計
/// 師地產保險證券導遊救生員急救安全考試、升學
/// 留學顧問海外升學暑期交流、導師費私人導師、
/// 培訓教育學習中心補習中心進修學院大專院校簡
/// 稱、課程培訓退款、培訓教育中心租金人工企業
/// 員工培訓、教育培訓津貼講師收入）。分類按性
/// 質分，唔開新分類——課程培訓進修教材講座一律
/// 教育、中心營運企業培訓雜費、津貼講師收入薪
/// 金、課程退款跟返教育；工作坊興趣堂娛樂、外
/// 傭培訓家居、學校飯堂餐飲、學生八達通交通、
/// 學歷認證雜費、捐款雜費、教育保險教育、健身
/// 月費娛樂、寵物訓練雜費、學習平台訂閱訂閱、
/// 惠康崇光裸名照舊跟商戶。以前網課／培訓費／
/// 進修費／教材／研討會／語言班／日文班／考牌
/// 費／升學顧問／Udemy／Coursera 全 repo 零
/// 命中（裸網課培訓費未知商戶＋其他＋轉賬待確
/// 認）、課程費轉賬成功變自己戶口轉賬、教育預
/// 算免費課程未付款提早入帳雙重計算、教育開支
/// 網課培訓問法 LocalAI 認唔到主題。
final class Round53HKEducationTests: XCTestCase {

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

    // MARK: - 教育開支教育、中心營運雜費、津貼薪金

    func testEducationCategoriesByNature() {
        assertCategories([
            // 泛稱：教育。
            ("教育開支", .education),
            ("教育支出", .education),
            ("教育費用", .education),
            ("教育費", .education),
            ("進修開支", .education),
            ("進修費", .education),
            ("培訓開支", .education),
            ("培訓費", .education),
            ("課程開支", .education),
            ("課程費用", .education),
            ("課程費", .education),
            ("學習開支", .education),
            ("學習費", .education),
            ("讀書費", .education),
            ("課程登記", .education),
            ("培訓報名", .education),
            // 網課／平台：教育。
            ("網課", .education),
            ("網上課程", .education),
            ("線上課程", .education),
            ("遙距課程", .education),
            ("錄播課程", .education),
            ("直播課程", .education),
            ("一對一課程", .education),
            ("小組課程", .education),
            ("學習平台", .education),
            ("Udemy", .education),
            ("Coursera", .education),
            ("Skillshare", .education),
            ("MasterClass", .education),
            ("Duolingo", .education),
            // 語言：教育。
            ("語言課程", .education),
            ("語言班", .education),
            ("語言中心", .education),
            ("語言學校", .education),
            ("英文課程", .education),
            ("日文課程", .education),
            ("日文班", .education),
            ("韓文課程", .education),
            ("韓文班", .education),
            ("普通話課程", .education),
            ("廣東話班", .education),
            ("法文班", .education),
            ("德文班", .education),
            ("西班牙文班", .education),
            // 專業／學位／培訓：教育。
            ("專業課程", .education),
            ("專業考試", .education),
            ("證書課程", .education),
            ("文憑課程", .education),
            ("學位課程", .education),
            ("碩士課程", .education),
            ("博士課程", .education),
            ("大學課程", .education),
            ("成人教育", .education),
            ("職業培訓", .education),
            ("技能培訓", .education),
            ("在職培訓", .education),
            ("編程課程", .education),
            ("會計課程", .education),
            ("碩士學費", .education),
            ("博士學費", .education),
            ("持續進修課程", .education),
            ("進修課程", .education),
            ("培訓課程", .education),
            ("教育課程", .education),
            ("興趣班", .education),
            ("謝師宴", .education),
            // 講座／教材：教育。
            ("講座費", .education),
            ("講座", .education),
            ("研討會費", .education),
            ("研討會", .education),
            ("教材費", .education),
            ("教材", .education),
            ("書籍費", .education),
            ("參考書", .education),
            ("練習冊", .education),
            ("題庫", .education),
            ("模擬試卷", .education),
            ("學習用品", .education),
            ("圖書證", .education),
            ("借書證", .education),
            // 考牌／專業資格：教育。
            ("考牌費", .education),
            ("專業資格考試", .education),
            ("會計師考試", .education),
            ("HKICPA", .education),
            ("ACCA", .education),
            ("地產代理考試", .education),
            ("保險中介人考試", .education),
            ("證券考試", .education),
            ("導遊考試", .education),
            ("救生員考試", .education),
            ("急救證書", .education),
            ("急救課程", .education),
            ("安全主任課程", .education),
            ("公開考試", .education),
            // 升學／導師／機構：教育。
            ("升學顧問費", .education),
            ("升學顧問", .education),
            ("留學顧問費", .education),
            ("留學申請費", .education),
            ("海外升學", .education),
            ("暑期交流", .education),
            ("導師費", .education),
            ("私人導師", .education),
            ("培訓機構", .education),
            ("培訓中心", .education),
            ("教育機構", .education),
            ("教育中心", .education),
            ("學習中心", .education),
            ("補習中心", .education),
            ("補習社", .education),
            ("進修學院", .education),
            ("專業進修學校", .education),
            ("HKU SPACE", .education),
            ("職業訓練局", .education),
            ("VTC", .education),
            ("僱員再培訓", .education),
            ("港大", .education),
            ("中大", .education),
            ("科大", .education),
            ("理大", .education),
            ("城大", .education),
            ("浸大", .education),
            ("嶺大", .education),
            ("教大", .education),
            ("都會大學", .education),
            ("樹仁大學", .education),
            ("恒生大學", .education),
            ("education expense", .education),
            ("online course", .education),
            ("language course", .education),
            ("training fee", .education),
            ("course fee", .education),
            // 中心營運／企業培訓雜費。
            ("培訓中心租金", .misc),
            ("教育中心租金", .misc),
            ("補習中心租金", .misc),
            ("培訓中心人工", .misc),
            ("企業培訓費", .misc),
            ("員工培訓費", .misc),
            // 課程退款跟返開支分類。
            ("課程退款", .education),
            ("課程退回", .education),
            ("培訓退款", .education),
            ("教育退款", .education),
            ("進修退款", .education),
            ("網課退款", .education),
            ("教材退款", .education),
            ("講座退款", .education),
            ("研討會退款", .education),
            // 津貼／講師收入係收入，歸薪金。
            ("教育津貼", .salary),
            ("培訓津貼", .salary),
            ("進修津貼", .salary),
            ("教育補貼", .salary),
            ("培訓資助", .salary),
            ("講師收入", .salary),
            ("講師工資", .salary),
            ("教師收入", .salary),
            ("培訓機構工資", .salary),
            ("課程收入", .salary),
            ("講座收入", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 外傭培訓家居、工作坊興趣堂娛樂、學校飯
            // 堂餐飲、學生八達通交通、學歷認證雜費、
            // 捐款雜費、教育保險教育、健身月費娛樂、
            // 寵物訓練雜費、學習平台訂閱訂閱、惠康超
            // 市、HKTVmall 購物、陳大文其他、信用卡
            // 還款其他，全部唔俾教育搶走。
            ("外傭培訓費", .home),
            ("工作坊費", .entertainment),
            ("興趣堂費", .entertainment),
            ("學校飯堂", .dining),
            ("學生八達通", .transport),
            ("學歷認證", .misc),
            ("捐款俾學校", .misc),
            ("教育保險", .education),
            ("健身月費", .entertainment),
            ("寵物訓練", .misc),
            ("Duolingo訂閱", .subscription),
            ("惠康", .supermarket),
            ("HKTVmall", .shopping),
            ("陳大文", .other),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買教材照歸超市、崇
        // 光買學習用品照歸購物、誠品買參考書照歸教
        // 育、酒樓謝師宴按性質歸教育。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買教材 HKD 288.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "崇光",
                message: "崇光買學習用品 HKD 680.00 已付款"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品",
                message: "誠品買參考書 HKD 288.00 已付款"),
            .education)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "酒樓",
                message: "酒樓謝師宴 HKD 3,800.00 已付款"),
            .education)
        // 供應商收入分類照跟性質：課程費入賬歸教
        // 育，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "課程費", message: "課程費 HKD 680.00 已入賬"),
            .education)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("網課 HKD 680.00 已扣賬", .education),
            ("培訓費 HKD 3,000.00 已付款", .education),
            ("教材費 HKD 288.00 已付款", .education),
            ("課程退款 HKD 680.00 已入賬", .education),
            ("教育津貼 HKD 1,000.00 已入賬", .salary),
            ("培訓中心租金 HKD 8,000.00 已付款", .misc),
            ("惠康買教材 HKD 288.00 已付款", .supermarket),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["教育開支", "網課", "培訓費", "教材費", "語言課程"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["課程退款", "培訓退款",
                         "陳大文", "教育津貼"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：課程費已入賬／存入／到帳
        // ／轉入唔係支出商戶，捷徑 fallback 唔可以
        // 當支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "課程費" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("課程費" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("課程退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("教育津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("培訓津貼"))
        for title in ["網課", "培訓費", "教材費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 網課／培訓費轉賬成功係外部收支，唔係強轉
        // 賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "網課 HKD 680.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "培訓費 HKD 3,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "網課",
            message: "網課 HKD 680.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "課程退款",
            message: "課程退款 HKD 680.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseEducationEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("網課 HKD 680.00 已扣賬",
             68000, "網課", .education, .expense),
            // 裸教育開支簡寫預設支出，唔係轉賬待確認。
            ("教育開支 HKD 1,200.00",
             120000, "教育開支", .education, .expense),
            ("培訓費 HKD 3,000.00 已付款",
             300000, "培訓費", .education, .expense),
            ("進修費 HKD 5,000.00 已扣賬",
             500000, "進修費", .education, .expense),
            ("教材費 HKD 288.00 已付款",
             28800, "教材費", .education, .expense),
            ("語言課程 HKD 2,400.00 已扣賬",
             240000, "語言課程", .education, .expense),
            ("專業考試 HKD 1,800.00 已付款",
             180000, "專業考試", .education, .expense),
            // 網課轉賬成功係俾學習平台，唔係自己戶口
            // 轉賬。
            ("網課 HKD 680.00 轉賬成功",
             68000, "網課", .education, .expense),
            // 課程登記簡寫入面嘅「登記」唔係推廣。
            ("課程登記 HKD 300.00",
             30000, "課程登記", .education, .expense),
            ("AlipayHK\n付款成功\n商戶：網課\n金額：HK$680.00",
             68000, "網課", .education, .expense),
            ("Udemy HKD 680.00 已付款",
             68000, "Udemy", .education, .expense),
            // 課程／培訓退款係收入，跟返開支分類。
            ("課程退款 HKD 680.00 已入賬",
             68000, "課程退款", .education, .income),
            ("培訓退款 HKD 3,000.00",
             300000, "培訓退款", .education, .income),
            // 教育／培訓津貼係收入，唔係教育支出。
            ("教育津貼 HKD 1,000.00 已入賬",
             100000, "教育津貼", .salary, .income),
            ("培訓津貼 HKD 2,000.00",
             200000, "培訓津貼", .salary, .income),
            // 培訓中心收到課程費入賬／網課存入係供應
            // 商收入。
            ("課程費 HKD 680.00 已入賬",
             68000, "課程費", .education, .income),
            ("網課 HKD 680.00 存入",
             68000, "網課", .education, .income),
            // 中心營運／企業培訓雜費。
            ("培訓中心租金 HKD 8,000.00 已付款",
             800000, "培訓中心租金", .misc, .expense),
            ("企業培訓費 HKD 20,000.00 已付款",
             2000000, "企業培訓費", .misc, .expense),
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

    // MARK: - 預算／免費課程／課程未付款：錢未郁唔入帳

    func testEducationNoticesAndPromoIgnored() {
        let ignored = [
            "教育預算 HKD 5,000.00",
            "培訓預算 HKD 3,000.00",
            "預計教育開支 HKD 5,000.00",
            "累計教育開支 HKD 8,000.00",
            "免費課程 HKD 680.00",
            "教育積分 HKD 50.00",
            "課程未付款 HKD 680.00",
            "未付款課程 HKD 680.00",
            "教育津貼待領 HKD 1,000.00",
            "課程退款申請中 HKD 680.00",
            "課程待繳 HKD 680.00",
            "教育未清 HKD 1,200.00",
            "課程付款失敗：課程費 HKD 680.00 未能扣賬",
            // 真推廣照忽略，教育字眼唔可以做免死金牌。
            "課程優惠 HKD 680.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬課程費同教育預算，入帳課
        // 程費嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "課程費 HKD 680.00 已扣賬，教育預算 HKD 5,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 68000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "課程費")
            XCTAssertEqual(parsed.category, .education)
        }
    }

    // MARK: - CSV 匯入：教育分類預設建議按性質分

    func testCSVEducationCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,1200.00,HKD,1200.00,教育開支,銀行,,,,,,,教育開支
        2026-09-02 12:00,expense,680.00,HKD,680.00,網課,銀行,,,,,,,網課
        2026-09-03 12:00,expense,3000.00,HKD,3000.00,培訓費,銀行,,,,,,,培訓費
        2026-09-04 12:00,expense,288.00,HKD,288.00,教材費,銀行,,,,,,,教材費
        2026-09-05 12:00,income,680.00,HKD,680.00,課程退款,銀行,,,,,,,課程退款
        2026-09-06 12:00,expense,8000.00,HKD,8000.00,培訓中心租金,銀行,,,,,,,培訓中心租金
        2026-09-07 12:00,income,1000.00,HKD,1000.00,教育津貼,銀行,,,,,,,教育津貼
        2026-09-08 12:00,income,2000.00,HKD,2000.00,講師收入,銀行,,,,,,,講師收入
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .education, .education, .education, .education,
            .education, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「網課」分類：照用自訂，唔俾
        // 建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "網課", icon: "🎓", colorHex: "#2471A3")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[1], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "網課")
    }

    // MARK: - 統計：教育支出、課程退款收入、津貼唔計支出

    func testEducationStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(68000, "網課", .expense, .education),
            txn(300000, "培訓費", .expense, .education),
            txn(6800, "太興", .expense, .dining),
            txn(68000, "課程退款", .income, .education),
            txn(100000, "教育津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 168000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 374800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .education)
        XCTAssertEqual(categories.first?.total, 368000)
    }

    // MARK: - LocalAI：教育開支／課程退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年教育開
    /// 支 12,048（1 月教育開支 100＋12 月教育
    /// 200＋網課 680＋培訓費 3,000＋進修費
    /// 5,000＋語言課程 2,400＋教材費 288＋講座
    /// 費 380，待確認／未來日期唔計）；今年課程
    /// 退款 980、教育津貼 1,000。太興餐飲同社交
    /// 津貼（薪金）唔計入教育主題。
    func testLocalAIEducationTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "教育開支",
                    amountMinor: 10000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 5), merchant: "教育",
                    amountMinor: 20000, direction: .expense,
                    category: .education, note: "網課教材"),
            seedTxn(date(2026, 12, 6), merchant: "網課",
                    amountMinor: 68000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 7), merchant: "培訓費",
                    amountMinor: 300000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 8), merchant: "進修費",
                    amountMinor: 500000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 9), merchant: "語言課程",
                    amountMinor: 240000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 10), merchant: "教材費",
                    amountMinor: 28800, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 10), merchant: "講座費",
                    amountMinor: 38000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 11), merchant: "課程退款",
                    amountMinor: 68000, direction: .income,
                    category: .education),
            seedTxn(date(2026, 12, 12), merchant: "培訓退款",
                    amountMinor: 30000, direction: .income,
                    category: .education),
            seedTxn(date(2026, 12, 12), merchant: "教育津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 12), merchant: "網課",
                    amountMinor: 50000, direction: .expense,
                    category: .education, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "網課",
                    amountMinor: 50000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "社交津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 今年教育 100＋200＋680＋3,000＋5,000＋
        // 2,400＋288＋380＝12,048，8 筆。
        let expense = answer("今年教育開支幾多？")
        XCTAssertTrue(expense.contains("HKD 12,048.00") && expense.contains("8 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月教育使咗幾多？").contains("HKD 11,948.00"))
        // 明講種類只計嗰種，唔俾全部教育總額答非所
        // 問。網課窄關鍵字包備註網課教材嗰筆，合共
        // 880。
        XCTAssertTrue(answer("今年網課幾多？").contains("HKD 880.00"))
        XCTAssertTrue(answer("今年培訓幾多？").contains("HKD 3,000.00"))
        XCTAssertTrue(answer("今年進修幾多？").contains("HKD 5,000.00"))
        XCTAssertTrue(answer("今年語言課程幾多？").contains("HKD 2,400.00"))
        // 教材窄關鍵字包備註網課教材嗰筆，合共
        // 200＋288＝488。
        XCTAssertTrue(answer("今年教材幾多？").contains("HKD 488.00"))
        XCTAssertTrue(answer("今年講座幾多？").contains("HKD 380.00"))
        XCTAssertTrue(answer("今年課程退款幾多？").contains("HKD 980.00"))
        XCTAssertTrue(answer("今年教育津貼幾多？").contains("HKD 1,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年教育幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much education expense this year?")
                .contains("HKD 12,048.00"))
    }
}
