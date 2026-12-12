import XCTest
@testable import AutoLedgerHK

/// Round20：香港學生開支（學費雜費／校服書簿／補習興趣班／
/// 考試報名／校巴午膳／大專宿舍影印／學生八達通／資助獎學金）。
/// 分類慣例：學校收嘅錢（學費／校服／書簿／校巴／午膳費／
/// 考試費／交流團／宿舍費）同補習興趣班一齊歸「教育」，唔開
/// 新分類；校園即食（學校飯堂／小食部）照舊餐飲；學生八達通
/// 係交通付款工具，增值係轉賬唔係消費；獎學金／助學金／
/// 學生資助／書簿津貼係收入，歸薪金（跟 Round19 福利金慣例）；
/// 零用錢同家用一樣歸家居水電。以前嘅缺口：小學／中學／
/// 校服／教科書／功課輔導／考試費／考評局／校巴／午膳費／
/// 學生宿舍／影印費全部跌做「其他」，學生八達通商戶名跌做
/// 其他，獎學金／學生資助入賬跌做其他。
final class Round20HKStudentExpensesTests: XCTestCase {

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

    // MARK: - 學校／學費雜費：歸教育

    func testSchoolsAndSchoolFeesAreEducation() {
        assertCategories([
            ("聖保羅學校", .education), ("小學", .education),
            ("中學", .education), ("幼兒園", .education),
            ("幼稚園", .education), ("國際學校", .education),
            ("書院", .education), ("專上學院", .education),
            ("職業訓練局", .education), ("大學", .education),
            ("學費", .education), ("幼稚園留位費", .education),
            ("入學申請費", .education), ("入學註冊費", .education),
            ("學分費", .education), ("實驗費", .education),
            ("學生保險", .education), ("學童保險", .education),
            ("學生證", .education), ("補領學生證", .education),
            ("學生貸款", .education), ("學貸", .education),
            ("SCHOOL FEE", .education), ("TUITION FEE", .education),
        ])
    }

    // MARK: - 校服／書簿文具／校巴午膳

    func testUniformBooksTransportMeals() {
        assertCategories([
            ("校服", .education), ("校服店", .education),
            ("體育服", .education), ("書包", .education),
            ("教科書", .education), ("參考書", .education),
            ("書簿費", .education), ("練習簿", .education),
            ("作業簿", .education), ("功課簿", .education),
            ("文具店", .education), ("書展", .education),
            ("校巴", .education), ("校巴月費", .education),
            ("校車", .education), ("保姆車", .education),
            ("學生接送服務", .education),
            ("午膳費", .education), ("膳食費", .education),
            ("課後託管", .education), ("學童託管", .education),
        ])
    }

    // MARK: - 補習／興趣班／考試

    func testTutoringClassesAndExams() {
        assertCategories([
            ("補習社", .education), ("英皇教育", .education),
            ("功課輔導", .education), ("功課班", .education),
            ("補習老師", .education), ("私人補習", .education),
            ("溫習班", .education), ("操卷班", .education),
            ("呈分試", .education), ("升中面試班", .education),
            ("英語班", .education), ("數學班", .education),
            ("普通話班", .education), ("編程班", .education),
            ("音樂班", .education), ("鋼琴班", .education),
            ("游泳班", .education), ("畫班", .education),
            ("芭蕾舞班", .education), ("跆拳道班", .education),
            ("興趣班", .education), ("電子學習", .education),
            ("考試費", .education), ("考試報名費", .education),
            ("考評局", .education), ("HKEAA", .education),
            ("HKDSE考試費", .education), ("IELTS", .education),
            ("TOEFL", .education), ("雅思考試", .education),
            ("TUTORIAL CENTRE", .education),
        ])
    }

    // MARK: - 學校活動／大專生活

    func testSchoolActivitiesAndCampusLife() {
        assertCategories([
            ("課外活動", .education), ("校外活動", .education),
            ("交流團", .education), ("遊學團", .education),
            ("考察團", .education), ("學校旅行", .education),
            ("畢業袍", .education), ("畢業相", .education),
            ("畢業禮", .education), ("謝師宴", .education),
            ("迎新營", .education), ("宿營", .education),
            ("學會費", .education), ("學生會費", .education),
            ("學生宿舍", .education), ("宿舍費", .education),
            ("宿費", .education), ("STUDENT HALL", .education),
            ("影印費", .education), ("列印費", .education),
            ("圖書館罰款", .education),
        ])
    }

    // MARK: - 學生交通／零用錢

    func testStudentTransportAndPocketMoney() {
        assertCategories([
            ("學生八達通", .transport),
            ("學生個人八達通", .transport),
            ("學生乘車", .transport), ("學生車費", .transport),
            ("STUDENT OCTOPUS", .transport),
            ("零用錢", .home),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 校園即食照舊餐飲，學校收嘅午膳費先歸教育。
            ("學校飯堂", .dining), ("小食部", .dining),
            ("茶餐廳", .dining),
            // 長者膳食照舊醫療，唔俾學生膳食費搶走。
            ("長者膳食服務", .medical), ("送飯服務", .medical),
            // 一般保險照舊家居，學生保險先歸教育。
            ("家居保險", .home), ("人壽保險", .home),
            // 寵物託管照舊雜費，學童託管先歸教育。
            ("寵物託管", .misc), ("寵物酒店", .misc),
            // 巴士公司照舊交通，校巴先歸教育。
            ("九巴", .transport), ("城巴", .transport),
            // 裸「學生」唔入表：資助歸薪金、八達通歸交通、
            // 宿舍歸教育，唔好一刀切。
            ("學生資助", .salary), ("獎學金", .salary),
            ("助學金", .salary), ("書簿津貼", .salary),
            ("車船津貼", .salary),
            // 書簿本身係教育開支，書簿津貼先係收入。
            ("書簿", .education),
            ("太陽眼鏡", .other), ("陳大文", .other),
            ("航班", .other),
        ])
        // 商戶名優先過全文：惠康買教科書都係超市，
        // 萬寧買文具都係購物（跟 Round18／19 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "惠康", message: "惠康 教科書 HKD 320.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(merchant: "萬寧", message: "萬寧 文具 HKD 45.00"),
            .shopping)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("校服 HKD 380.00", .education),
            ("教科書 HKD 1,200.00", .education),
            ("功課輔導 HKD 2,400.00", .education),
            ("考試費 HKD 3,000.00", .education),
            ("校巴月費 HKD 900.00", .education),
            ("午膳費 HKD 600.00", .education),
            ("學生宿舍費 HKD 8,000.00", .education),
            ("影印費 HKD 35.00", .education),
            ("畢業袍 HKD 450.00", .education),
            ("交流團 HKD 6,800.00", .education),
            ("學生保險 HKD 120.00", .education),
            ("學校飯堂 HKD 38.00", .dining),
            ("小食部 HKD 15.00", .dining),
            ("零用錢 HKD 500.00", .home),
            ("家居保險年費 HKD 3,600.00", .home),
            // 資助／獎學金係收入，歸薪金（排先過教育）。
            ("獎學金 HKD 10,000.00", .salary),
            ("助學金 HKD 5,000.00", .salary),
            ("學生資助 HKD 8,000.00", .salary),
            ("書簿津貼 HKD 4,000.00", .salary),
            ("車船津貼 HKD 900.00", .salary),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／學生八達通增值

    func testKnownExpenseMerchantsAndStudentOctopusTopUp() {
        for merchant in ["校服", "教科書", "補習社", "功課輔導",
                         "考評局", "校巴", "午膳費", "學生宿舍",
                         "考試費", "零用錢"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 獎學金／學生資助係收入唔係消費商戶；人名照舊唔係。
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "獎學金", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "學生資助", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "陳大文", message: ""))
        // 學生八達通增值＝八達通增值轉賬；用學生八達通俾錢唔係增值。
        XCTAssertTrue(BankMessageParser.isOctopusTopUp(
            merchant: "學生八達通", message: "學生八達通增值 HKD 200.00"))
        XCTAssertFalse(BankMessageParser.isOctopusTopUp(
            merchant: "麥當勞", message: "用學生八達通於麥當勞付款 HKD 42.00"))
        XCTAssertEqual(
            BankMessageParser.transferAccounts(
                merchant: "學生八達通", message: "學生八達通增值 HKD 200.00")?.destination,
            "八達通")
        // 學生八達通係付款方式唔係真商戶名（AI 分類唔使問）。
        XCTAssertFalse(BankMessageParser.isRealMerchantName("學生八達通"))
        XCTAssertTrue(BankMessageParser.isRealMerchantName("校服店"))
    }

    // MARK: - parse() 端到端

    func testParseStudentExpensesEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("HSBC：閣下信用卡（尾號4321）於英皇教育簽賬 HKD 1,800.00",
             180000, "英皇教育", .education, .expense),
            ("AlipayHK\n付款成功\n商戶：校服店\n金額：HK$380.00",
             38000, "校服店", .education, .expense),
            ("PayMe\n你已向補習老師付款 HK$500.00",
             50000, "補習老師", .education, .expense),
            ("Mox\n你喺誠品書店消費咗 HKD 320.00",
             32000, "誠品書店", .education, .expense),
            // 冇方向詞＋已知學生商戶：當支出唔當轉賬。
            ("校服 HKD 380.00", 38000, "校服", .education, .expense),
            ("阿女校服 HKD 380.00", 38000, "校服", .education, .expense),
            ("教科書 HKD 1,200.00", 120000, "教科書", .education, .expense),
            ("校巴月費 HKD 900.00", 90000, "校巴", .education, .expense),
            ("午膳費 HKD 600.00", 60000, "午膳費", .education, .expense),
            ("幼稚園留位費 HKD 1,570.00",
             157000, "幼稚園", .education, .expense),
            ("考評局 HKDSE考試費付款成功 HKD 3,000.00",
             300000, "考評局", .education, .expense),
            ("交流團付款成功 HKD 6,800.00，商戶：學校交流團",
             680000, "學校交流團", .education, .expense),
            ("零用錢 HKD 500.00", 50000, "零用錢", .home, .expense),
            // 學生八達通增值係轉賬（交通），唔係支出。
            ("學生八達通增值 HKD 200.00",
             20000, "八達通", .transport, .transfer),
            // 用學生八達通俾錢照舊支出＋餐飲，唔當增值。
            ("用學生八達通於麥當勞付款 HKD 42.00",
             4200, "麥當勞", .dining, .expense),
            // 獎學金／資助入賬係收入，歸薪金。
            ("獎學金 HKD 10,000.00 已入賬",
             1000000, "未知商戶", .salary, .income),
            ("書簿津貼 HKD 4,000.00 已入賬",
             400000, "未知商戶", .salary, .income),
            ("學生資助 HKD 8,000.00 已入賬，商戶：學生資助",
             800000, "學生資助", .salary, .income),
            // 學費退款係收入，分類仍然教育。
            ("學費退款 HKD 1,000.00 已入賬，商戶：聖保羅學校",
             100000, "聖保羅學校", .education, .income),
            ("Your card ending 4321 was charged HKD 2,500.00 at TUTORIAL CENTRE.",
             250000, "TUTORIAL CENTRE", .education, .expense),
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

    // MARK: - CSV 匯入：學生開支分類預設建議

    func testCSVStudentCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,4500.00,HKD,4500.00,學費,信用卡,,,,,,,聖保羅學校
        2026-09-02 12:00,expense,1800.00,HKD,1800.00,補習,信用卡,,,,,,,補習社
        2026-09-03 12:00,expense,380.00,HKD,380.00,校服,現金,,,,,,,校服店
        2026-09-04 12:00,expense,1200.00,HKD,1200.00,子女教育,信用卡,,,,,,,教科書
        2026-09-05 12:00,expense,500.00,HKD,500.00,零用錢,PayMe,,,,,,,零用錢
        2026-09-06 12:00,income,10000.00,HKD,10000.00,獎學金,銀行,,,,,,,獎學金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        let expected: [ExpenseCategory] = [
            .education, .education, .education, .education, .home, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「子女教育」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "子女教育", icon: "🎒", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[3], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "子女教育")
    }

    // MARK: - 統計：學生開支集中喺教育，零用錢另外計家居

    func testStudentExpensesStatsGroupUnderEducation() {
        func expense(_ amountMinor: Int, _ merchant: String,
                     _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: .expense, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        // 學費 4,500 + 補習 1,800 + 校服 380 = 教育 6,680；
        // 零用錢 500 歸家居，唔入教育總額。
        let txns = [
            expense(450000, "聖保羅學校", .education),
            expense(180000, "補習社", .education),
            expense(38000, "校服店", .education),
            expense(50000, "零用錢", .home),
        ]
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .education)
        XCTAssertEqual(categories.first?.total, 668000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 718000)
    }
}
