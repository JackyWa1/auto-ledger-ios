import XCTest
@testable import AutoLedgerHK

/// Round37：香港學校開支（家長俾學校嘅成套成本：
/// 學校雜費堂費特定用途費、直資私立國際學校學費、
/// 學校債券提名權資本費建校費、小一中一註冊留位
/// 學位申請、聯招毅進應用教育文憑、家教會校友會
/// 費、學校午膳訂飯校巴費、校鞋學生手冊、朗誦節
/// 音樂節校際比賽陸運會校隊樂團、模擬試公開試文
/// 憑試劍橋英語鋼琴樂理考試、成績表副本在學證明、
/// 學童牙科學生健康服務、暑期班升小一幼小銜接奧
/// 數寫作足球班、專科網上補習月費，學校債券／學
/// 費／留位費退款，學生津貼／上網費津貼／持續進
/// 修基金資助）。分類慣例：唔開新分類，學校開支同
/// 退款一律歸教育（跟 Round20 學費校服書簿一致），
/// 學生津貼類政府收入歸薪金（跟獎學金學生資助一
/// 致）；學校薪金係教師收入歸薪金、捐款俾學校照舊
/// 慈善雜費、學校飯堂照舊餐飲、補習收入照舊副業
/// 薪金、學生八達通照舊交通轉賬、學生簽證學歷認
/// 證照舊移民雜費、零售商戶買嘢照跟商戶表。以前
/// 嘅缺口：家教會費／校友會費／聯招／毅進／校鞋／
/// 朗誦節／陸運會／模擬試／暑期班／堂費／圖書費跌
/// 做其他＋未知商戶、學校債券俾債券投資表搶做其
/// 他、學童牙科俾牙科搶做醫療、學生津貼／上網費
/// 津貼／持續進修基金零命中商戶抽唔到、學校雜費
/// 轉賬成功變轉賬待確認、學校預算／學費未繳／學
/// 費減免額／累計學校開支提早入帳雙重計算。
final class Round37HKSchoolTests: XCTestCase {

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

    // MARK: - 學校開支／退款一律教育，津貼資助歸薪金

    func testSchoolExpenseAndRefundEducationAllowanceSalary() {
        assertCategories([
            ("學校開支", .education), ("學校雜費", .education),
            ("學校費", .education), ("學費雜費", .education),
            ("學校繳費", .education), ("校園繳費", .education),
            ("學校活動費", .education), ("學校冷氣費", .education),
            ("特定用途費", .education), ("堂費", .education),
            ("圖書費", .education), ("學校保險", .education),
            ("學校債券", .education), ("學校資本債券", .education),
            ("學校提名權", .education), ("提名權費", .education),
            ("學校資本費", .education), ("建校費", .education),
            ("校舍發展費", .education), ("學校按金", .education),
            ("小一註冊費", .education), ("中一註冊費", .education),
            ("入學報名費", .education), ("學位申請費", .education),
            ("叩門費", .education), ("學校留位費", .education),
            ("直資學校", .education), ("私立學校", .education),
            ("國際學校", .education), ("寄宿學校", .education),
            ("聯招申請費", .education), ("毅進文憑", .education),
            ("應用教育文憑", .education), ("副學士學費", .education),
            ("持續進修課程費", .education),
            ("學校午膳費", .education), ("訂飯費", .education),
            ("校巴費", .education), ("校車費", .education),
            ("校鞋", .education), ("校褸", .education),
            ("學生手冊", .education), ("家課冊", .education),
            ("通告費", .education), ("書簿費", .education),
            ("家教會費", .education), ("家長教師會費", .education),
            ("校友會費", .education),
            ("朗誦節", .education), ("音樂節", .education),
            ("校際比賽", .education), ("陸運會", .education),
            ("水運會", .education), ("校隊費", .education),
            ("樂團費", .education), ("合唱團費", .education),
            ("學校樂器", .education),
            ("模擬試", .education), ("公開試", .education),
            ("文憑試", .education), ("劍橋英語", .education),
            ("ABRSM", .education), ("鋼琴考試", .education),
            ("樂理考試", .education),
            ("成績表副本", .education), ("在學證明", .education),
            ("畢業證書費", .education),
            ("學童牙科", .education), ("學生健康服務", .education),
            ("學校疫苗", .education), ("學校牙科", .education),
            ("暑期班", .education), ("暑期課程", .education),
            ("升小一預備班", .education), ("幼小銜接", .education),
            ("奧數班", .education), ("寫作班", .education),
            ("拼音班", .education), ("足球班", .education),
            ("籃球班", .education), ("圍棋班", .education),
            ("書法班", .education), ("戲劇班", .education),
            ("專科補習", .education), ("網上補習", .education),
            ("補習月費", .education), ("一對一補習", .education),
            ("學校債券退款", .education), ("提名權退款", .education),
            ("學校按金退回", .education), ("學費退款", .education),
            ("學校雜費退款", .education), ("留位費退款", .education),
            ("校巴費退款", .education), ("午膳費退款", .education),
            ("SCHOOL FEE", .education),
            ("SCHOOL DEBENTURE", .education),
            ("NOMINATION RIGHT", .education),
            ("PTA FEE", .education),
            // 津貼資助係政府收入，歸薪金唔歸教育。
            ("學生津貼", .salary), ("學童津貼", .salary),
            ("開學津貼", .salary), ("上網費津貼", .salary),
            ("書簿津貼", .salary), ("車船津貼", .salary),
            ("學費津貼", .salary), ("學生資助", .salary),
            ("獎學金", .salary), ("助學金", .salary),
            ("持續進修基金資助", .salary),
            ("持續進修基金發還", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 學校薪金係教師收入、捐款慈善、飯堂餐飲、
            // 補習收入副業、學生八達通交通、學生簽證／
            // 學歷認證移民、零售商戶、信用卡還款，全部
            // 唔俾學校開支搶走。
            ("學校薪金", .salary), ("教師薪金", .salary),
            ("學校月薪", .salary), ("補習收入", .salary),
            ("捐款俾學校", .misc), ("學校飯堂", .dining),
            ("小食部", .dining), ("學生八達通", .transport),
            ("學生簽證", .misc), ("學歷認證", .misc),
            ("惠康", .supermarket), ("信用卡還款", .other),
            ("寵物醫院", .misc), ("家居保險", .home),
            // 裸牙科照舊醫療，學校／學童牙科先歸教育。
            ("牙科", .medical),
            // 裸債券照舊投資其他，學校債券先歸教育。
            ("債券", .other),
        ])
        // 商戶名優先過全文：惠康買校鞋照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買校鞋 HKD 300.00 已付款"),
            .supermarket)
        // 學校債券唔俾債券投資表搶做其他，歸教育。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "學校債券",
                message: "學校債券 HKD 500,000.00 已付款"),
            .education)
        // 學費津貼唔俾學費教育表搶走，歸薪金；裸學費
        // 先係教育開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "學費津貼",
                message: "學費津貼 HKD 2,500.00 已入賬"),
            .salary)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "學費", message: "學費 HKD 4,500.00 已付款"),
            .education)
        // 持續進修基金資助唔俾基金搶做投資，歸薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "持續進修基金資助",
                message: "持續進修基金資助 HKD 10,000.00 已入賬"),
            .salary)
        // 學校債券退款跟返開支分類教育，唔變薪金／投資。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "學校債券退款",
                message: "學校債券退款 HKD 500,000.00 已入賬"),
            .education)
        // 捐款俾學校係慈善雜費，唔當學校開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "東華三院",
                message: "捐款俾學校 HKD 1,000.00 已扣賬"),
            .misc)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("學校雜費 HKD 800.00 已付款", .education),
            ("學校債券 HKD 500,000.00 已付款", .education),
            ("家教會費 HKD 100.00 已付款", .education),
            ("訂飯費 HKD 600.00 已付款", .education),
            ("暑期班 HKD 2,800.00 已付款", .education),
            ("學校債券退款 HKD 500,000.00 已入賬", .education),
            ("學生津貼 HKD 2,500.00 已入賬", .salary),
            ("持續進修基金資助 HKD 10,000.00 已入賬", .salary),
            ("學校薪金 HKD 35,000.00 已入賬", .salary),
            ("學校飯堂 HKD 38.00 已付款", .dining),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 學校雜費／債券／家教會費係支出商戶；退款／
        // 津貼／學校薪金唔係。
        for merchant in ["學校雜費", "學校債券", "家教會費", "學校開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["學校債券退款", "學生津貼", "學校薪金", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("學校債券退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("學生津貼"))
        // 裸學校雜費／債券／家教會費唔係收入，捷徑
        // fallback 唔可以當投資收入。
        for title in ["學校開支", "學校雜費", "學校債券",
                      "家教會費", "暑期班"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 學校雜費／債券退款轉賬成功係外部收支，唔係強
        // 轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "學校雜費 HKD 800.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "學校債券退款 HKD 500,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 學校收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "學校雜費",
            message: "學校雜費 HKD 800.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "學校債券退款",
            message: "學校債券退款 HKD 500,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseSchoolEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 學校雜費付款係教育支出，商戶抽得到。
            ("學校雜費 HKD 800.00 已付款",
             80000, "學校雜費", .education, .expense),
            // 裸學校簡寫預設支出，唔係轉賬待確認；裸
            // 「學校」唔入 knownMerchants，商戶維持未知。
            ("學校 HKD 4,500.00",
             450000, "未知商戶", .education, .expense),
            // 學校債券轉賬成功係俾學校，唔係投資買入，
            // 亦唔係自己戶口轉賬。
            ("學校債券 HKD 500,000.00 轉賬成功",
             50000000, "學校債券", .education, .expense),
            ("家教會費 HKD 100.00 已付款",
             10000, "家教會費", .education, .expense),
            ("訂飯費 HKD 600.00 已付款",
             60000, "訂飯費", .education, .expense),
            ("AlipayHK\n付款成功\n商戶：暑期班\n金額：HK$2,800.00",
             280000, "暑期班", .education, .expense),
            ("小一註冊費 HKD 1,570.00 已付款",
             157000, "小一註冊費", .education, .expense),
            ("聯招申請費 HKD 450.00 已付款",
             45000, "聯招申請費", .education, .expense),
            ("朗誦節報名費 HKD 150.00 已付款",
             15000, "朗誦節報名費", .education, .expense),
            // 學童牙科唔俾牙科搶做醫療。
            ("學童牙科保健費 HKD 50.00 已付款",
             5000, "學童牙科保健費", .education, .expense),
            // 學校債券／學費退款係收入，跟返教育分類。
            ("學校債券退款 HKD 500,000.00 已入賬",
             50000000, "學校債券退款", .education, .income),
            ("學費退款 HKD 1,000.00",
             100000, "學費退款", .education, .income),
            // 學生津貼／上網費津貼／持續進修基金資助係
            // 政府收入，歸薪金。
            ("學生津貼 HKD 2,500.00 已入賬",
             250000, "學生津貼", .salary, .income),
            ("上網費津貼 HKD 1,600.00 已入賬",
             160000, "上網費津貼", .salary, .income),
            ("持續進修基金資助 HKD 10,000.00 已入賬",
             1000000, "持續進修基金資助", .salary, .income),
            // 學校薪金係教師收入，唔係家長教育開支。
            ("學校薪金 HKD 35,000.00 已入賬",
             3500000, "學校薪金", .salary, .income),
            // 補習收入照舊副業薪金。
            ("補習收入 HKD 2,000.00 已入賬",
             200000, "補習收入", .salary, .income),
            // 捐款俾學校照舊慈善雜費支出。
            ("捐款俾學校 HKD 1,000.00 已扣賬",
             100000, "捐款", .misc, .expense),
            // 學校飯堂照舊校園即食餐飲。
            ("學校飯堂 HKD 38.00 已付款",
             3800, "未知商戶", .dining, .expense),
            // 零售商戶買校鞋照跟商戶表。
            ("惠康買校鞋 HKD 300.00 已付款",
             30000, "惠康", .supermarket, .expense),
            // 學生八達通增值照舊交通轉賬。
            ("學生八達通增值 HKD 200.00",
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

    // MARK: - 預算／未繳／審批／減免／累計／推廣：錢未郁唔入帳

    func testSchoolNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／預計係未俾嘅錢。
            "學校預算 HKD 100,000.00",
            "預計學費 HKD 50,000.00",
            // 入學／學生津貼申請審批中未俾未收。
            "入學申請審批中 HKD 1,570.00",
            "學生津貼申請審批中 HKD 2,500.00",
            // 學費未繳錢未郁。
            "學費未繳 HKD 4,500.00",
            "學校雜費未繳 HKD 800.00",
            // 學費減免額係減免唔係現金入賬。
            "學費減免 HKD 5,000.00",
            // 累計學校開支快照唔係交易。
            "累計學校開支 HKD 60,000.00",
            // 學校付款失敗錢未郁。
            "學校付款失敗：學校雜費 HKD 800.00 未能扣賬",
            // 真推廣照忽略，學校字眼唔可以做免死金牌。
            "補習社優惠 HKD 1,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款學校雜費，入帳付款嗰筆
        // （明確完成字眼贏通知判斷）。
        switch BankMessageParser.parse(
            "學校預算 HKD 100,000.00，學校雜費 HKD 800.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 80000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .education)
        }
    }

    // MARK: - CSV 匯入：學校分類預設建議教育，津貼建議薪金

    func testCSVSchoolCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,4500.00,HKD,4500.00,學校,銀行,,,,,,,學費
        2026-09-02 12:00,expense,800.00,HKD,800.00,學校雜費,銀行,,,,,,,學校雜費
        2026-09-03 12:00,expense,500000.00,HKD,500000.00,學校債券,銀行,,,,,,,學校債券
        2026-09-04 12:00,expense,100.00,HKD,100.00,家教會費,銀行,,,,,,,家教會費
        2026-09-05 12:00,income,2500.00,HKD,2500.00,學生津貼,銀行,,,,,,,學生津貼
        2026-09-06 12:00,income,10000.00,HKD,10000.00,持續進修基金資助,銀行,,,,,,,持續進修基金資助
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        let expected: [ExpenseCategory] = [
            .education, .education, .education, .education, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「學校」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "學校", icon: "🎒", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "學校")
    }

    // MARK: - 統計：學校支出、債券退款收入、學生津貼唔計支出

    func testSchoolStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(80000, "學校雜費", .expense, .education),
            txn(10000, "家教會費", .expense, .education),
            txn(60000, "訂飯費", .expense, .education),
            txn(50000000, "學校債券退款", .income, .education),
            txn(250000, "學生津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 50250000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 150000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .education)
        XCTAssertEqual(categories.first?.total, 150000)
    }

    // MARK: - LocalAI：學校開支／債券退款／學生津貼主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年學校開支
    /// 51,500（1 月學校債券 50,000＋12 月雜費 800＋
    /// 家教會費 100＋訂飯費 600，待確認／未來日期唔
    /// 計）；今年學校債券退款 50,000、學生津貼 2,500。
    /// 補習社（教育）／學校飯堂（餐飲）唔計入學校主題。
    func testLocalAISchoolTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "學校債券",
                    amountMinor: 5000000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 5), merchant: "學校雜費",
                    amountMinor: 80000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 6), merchant: "家教會費",
                    amountMinor: 10000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 7), merchant: "訂飯費",
                    amountMinor: 60000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 8), merchant: "學校債券退款",
                    amountMinor: 5000000, direction: .income,
                    category: .education),
            seedTxn(date(2026, 12, 9), merchant: "學生津貼",
                    amountMinor: 250000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 10), merchant: "學校雜費",
                    amountMinor: 50000, direction: .expense,
                    category: .education, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "學校雜費",
                    amountMinor: 50000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 1), merchant: "補習社",
                    amountMinor: 180000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 1), merchant: "學校飯堂",
                    amountMinor: 3800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年學校開支幾多？")
        XCTAssertTrue(expense.contains("HKD 51,500.00") && expense.contains("4 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月學校開支幾多？").contains("HKD 1,500.00"))
        XCTAssertTrue(answer("今年學校債券退款幾多？").contains("HKD 50,000.00"))
        XCTAssertTrue(answer("今年學生津貼幾多？").contains("HKD 2,500.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年學校開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much school expenses this year?")
                .contains("HKD 51,500.00"))
    }
}
