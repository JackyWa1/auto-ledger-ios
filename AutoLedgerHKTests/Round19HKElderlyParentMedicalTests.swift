import XCTest
@testable import AutoLedgerHK

/// Round19：香港長者／父母開支（護老照顧／公立醫療／輔具營養／
/// 醫療保險／樂悠咭／孝親家用／長者福利金）。
/// 分類慣例：長者照顧（護老院／陪診／平安鐘）同父母醫療一齊歸
/// 「醫療」，唔開新分類；醫療類保險（住院／危疾／自願醫保）歸
/// 醫療，一般保險（家居／人壽／保險公司名）照舊家居水電；
/// 樂悠咭係長者八達通，增值係轉賬唔係消費；孝親／供養父母同
/// 家用一樣歸家居水電；生果金／長生津／綜援係政府收入，歸薪金。
/// 以前嘅缺口：護老院／陪診／平安鐘／普通科門診／急症室／覆診／
/// 住院／驗血／身體檢查／職業治療／助聽器／輪椅全部跌做「其他」，
/// 成人尿片／營養奶粉俾超市「尿片／奶粉」搶走，住院保險俾家居
/// 「保險」搶走，樂悠咭增值當支出，生果金入賬跌做其他。
final class Round19HKElderlyParentMedicalTests: XCTestCase {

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

    // MARK: - 長者照顧服務：歸醫療

    func testElderlyCareServicesAreMedical() {
        assertCategories([
            ("護老院", .medical), ("松齡護老院", .medical),
            ("安老院", .medical), ("老人院", .medical),
            ("日間護理中心", .medical), ("長者日間護理中心", .medical),
            ("陪診服務", .medical), ("私家看護", .medical),
            ("上門護理服務", .medical), ("綜合家居照顧服務", .medical),
            ("長者中心", .medical), ("長者健康中心", .medical),
            ("平安鐘", .medical), ("長者安居協會", .medical),
            ("香港耆康老人福利會", .medical),
            ("長者膳食服務", .medical), ("送飯服務", .medical),
            ("護理中心", .medical), ("護理員", .medical),
            ("NURSING HOME", .medical), ("ELDERLY CARE CENTRE", .medical),
        ])
    }

    // MARK: - 公立醫療／檢查／復康／牙眼

    func testPublicMedicalCheckupRehab() {
        assertCategories([
            ("普通科門診", .medical), ("專科門診", .medical),
            ("急症室", .medical), ("覆診", .medical),
            ("住院費", .medical), ("手術費", .medical),
            ("配藥", .medical), ("驗血中心", .medical),
            ("身體檢查中心", .medical), ("健康檢查", .medical),
            ("磁力共振中心", .medical), ("超聲波檢查", .medical),
            ("大腸鏡檢查", .medical), ("職業治療中心", .medical),
            ("言語治療", .medical), ("復康中心", .medical),
            ("老人科", .medical), ("老年科門診", .medical),
            ("白內障手術", .medical), ("假牙", .medical),
            ("杜牙根", .medical), ("衞生署", .medical),
            ("醫管局", .medical), ("HA GO", .medical),
            ("疫苗注射", .medical), ("糖尿藥", .medical),
            ("HEALTH CHECK CENTRE", .medical),
            ("REHABILITATION CENTRE", .medical),
        ])
    }

    // MARK: - 輔具／營養／慢性病用品（唔俾超市搶走）

    func testAidsNutritionChronicCareSupplies() {
        assertCategories([
            ("助聽器中心", .medical), ("輪椅專門店", .medical),
            ("成人尿片", .medical), ("成人紙尿褲", .medical),
            ("營養奶粉", .medical), ("安素", .medical),
            ("ENSURE", .medical), ("加營素", .medical),
            ("營養補充品", .medical), ("血壓計", .medical),
            ("血糖試紙", .medical), ("助行器", .medical),
            ("拐杖", .medical), ("配眼鏡", .medical),
            ("老花眼鏡", .medical), ("驗眼中心", .medical),
            ("視光中心", .medical), ("保健品店", .medical),
            ("HEARING AID CENTRE", .medical),
            ("WHEELCHAIR SHOP", .medical),
        ])
    }

    // MARK: - 醫療保險／醫療券 vs 一般保險

    func testMedicalInsuranceAndVouchers() {
        assertCategories([
            ("醫療保險", .medical), ("住院保險", .medical),
            ("危疾保險", .medical), ("自願醫保", .medical),
            ("長者醫療券", .medical), ("醫療券", .medical),
            // 一般保險照舊家居水電，唔受醫療保險表影響。
            ("家居保險", .home), ("人壽保險", .home),
            ("宏利保險", .home),
        ])
    }

    // MARK: - 長者交通／孝親家用

    func testElderlyTransportAndFilialSupport() {
        assertCategories([
            ("樂悠咭", .transport), ("JOYYOU CARD", .transport),
            ("復康巴士", .transport), ("長者乘車", .transport),
            ("兩蚊乘車", .transport),
            ("孝親費", .home), ("父母家用", .home),
            ("阿媽家用", .home), ("供養父母", .home),
            ("贍養費", .home),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 美容護理歸美容，唔俾長者護理表搶走。
            ("美容護理中心", .beauty), ("美容院", .beauty),
            // 嬰兒用品照舊超市，成人用品先歸醫療。
            ("尿片", .supermarket), ("奶粉", .supermarket),
            ("惠康", .supermarket), ("萬寧", .shopping),
            // 長者飯堂係餐飲，送飯服務先係照顧（醫療）。
            ("長者飯堂", .dining), ("茶餐廳", .dining),
            // 寵物照舊雜費，唔污染人類醫療。
            ("寵物醫院", .misc), ("獸醫診所", .misc),
            // 裸眼鏡唔入表：太陽眼鏡唔當醫療。
            ("太陽眼鏡", .other), ("陳大文", .other),
        ])
        // 商戶名優先過全文：惠康買營養奶粉都係超市，
        // 萬寧買成人尿片都係購物（跟 Round18 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "惠康", message: "惠康 營養奶粉 HKD 220.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(merchant: "萬寧", message: "萬寧 成人尿片 HKD 180.00"),
            .shopping)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("護老院月費 HKD 12,000.00", .medical),
            ("成人尿片 HKD 180.00", .medical),
            ("營養奶粉 HKD 220.00", .medical),
            ("住院保險保費 HKD 850.00", .medical),
            ("陪診服務 HKD 600.00", .medical),
            ("覆診 HKD 180.00", .medical),
            ("身體檢查 HKD 1,500.00", .medical),
            ("平安鐘月費 HKD 100.00", .medical),
            ("奶粉 HKD 180.00", .supermarket),
            ("尿片 HKD 90.00", .supermarket),
            ("家居保險年費 HKD 3,600.00", .home),
            ("長者飯堂 HKD 25.00", .dining),
            ("孝親費 HKD 3,000.00", .home),
            // 長者福利金／津貼係收入，歸薪金（津貼排先過醫療）。
            ("生果金 HKD 1,640.00", .salary),
            ("長生津 HKD 4,195.00", .salary),
            ("照顧者津貼 HKD 3,000.00", .salary),
            ("醫療津貼 HKD 500.00", .salary),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／樂悠咭增值

    func testKnownExpenseMerchantsAndJoyYouTopUp() {
        for merchant in ["護老院", "平安鐘", "陪診服務", "助聽器中心",
                         "成人尿片", "覆診", "孝親費", "長者中心"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 生果金係收入唔係消費商戶；人名照舊唔係。
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "生果金", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "陳大文", message: ""))
        // 樂悠咭增值＝八達通增值轉賬；用樂悠咭俾錢唔係增值。
        XCTAssertTrue(BankMessageParser.isOctopusTopUp(
            merchant: "樂悠咭", message: "樂悠咭增值 HKD 200.00"))
        XCTAssertFalse(BankMessageParser.isOctopusTopUp(
            merchant: "麥當勞", message: "用樂悠咭於麥當勞付款 HKD 68.00"))
        XCTAssertEqual(
            BankMessageParser.transferAccounts(
                merchant: "樂悠咭", message: "樂悠咭增值 HKD 200.00")?.destination,
            "八達通")
        // 樂悠咭係付款方式唔係真商戶名（AI 分類唔使問）。
        XCTAssertFalse(BankMessageParser.isRealMerchantName("樂悠咭"))
        XCTAssertTrue(BankMessageParser.isRealMerchantName("護老院"))
    }

    // MARK: - parse() 端到端

    func testParseElderlyExpensesEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("HSBC：閣下信用卡（尾號4321）於護老院簽賬 HKD 12,000.00",
             1200000, "護老院", .medical, .expense),
            ("AlipayHK\n付款成功\n商戶：平安鐘\n金額：HK$100.00",
             10000, "平安鐘", .medical, .expense),
            ("PayMe\n你已向陪診服務付款 HK$600.00",
             60000, "陪診服務", .medical, .expense),
            ("Mox\n你喺普通科門診消費咗 HKD 180.00",
             18000, "普通科門診", .medical, .expense),
            // 冇方向詞＋已知長者商戶：當支出唔當轉賬。
            ("覆診 HKD 180.00", 18000, "覆診", .medical, .expense),
            ("阿媽覆診 HKD 180.00", 18000, "覆診", .medical, .expense),
            ("孝親費 HKD 3,000.00", 300000, "孝親費", .home, .expense),
            // 樂悠咭增值係轉賬（交通），唔係支出。
            ("樂悠咭增值 HKD 200.00", 20000, "樂悠咭", .transport, .transfer),
            // 用樂悠咭俾錢照舊支出＋餐飲，唔當增值。
            ("用樂悠咭於麥當勞付款 HKD 68.00",
             6800, "麥當勞", .dining, .expense),
            // 保險公司名本身認唔出，靠全文「住院保險」分類。
            ("住院保險自動扣賬 HKD 850.00，商戶：宏利",
             85000, "宏利", .medical, .expense),
            // 長者福利金入賬係收入，歸薪金。生果金唔喺商戶
            // 抽取表，維持未知商戶；長者生活津貼自 Round28
            // 起入咗 knownMerchants（同高齡津貼一樣），裸訊息
            // 都抽到做商戶，唔再係未知商戶。
            ("生果金 HKD 1,640.00 已入賬",
             164000, "未知商戶", .salary, .income),
            ("長者生活津貼 HKD 4,195.00 已入賬",
             419500, "長者生活津貼", .salary, .income),
            // 醫療保險賠償係收入，分類仍然醫療。
            ("醫療保險賠償 HKD 5,000.00 已入賬，商戶：醫療保險賠償",
             500000, "醫療保險賠償", .medical, .income),
            // 護老院退款係收入，分類仍然醫療。
            ("護老院退款 HKD 1,000.00 已入賬，商戶：護老院",
             100000, "護老院", .medical, .income),
            ("Your card ending 4321 was charged HKD 800.00 at ELDERLY CARE CENTRE.",
             80000, "ELDERLY CARE CENTRE", .medical, .expense),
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

    // MARK: - CSV 匯入：長者醫療／孝親分類預設建議

    func testCSVElderlyCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-10-18 12:00,expense,12000.00,HKD,12000.00,長者醫療,信用卡,,,,,,,護老院
        2026-10-19 12:00,expense,600.00,HKD,600.00,陪診,信用卡,,,,,,,陪診服務
        2026-10-20 12:00,expense,180.00,HKD,180.00,藥費,現金,,,,,,,配藥
        2026-10-21 12:00,expense,3000.00,HKD,3000.00,孝親,PayMe,,,,,,,孝親費
        2026-10-22 12:00,expense,5000.00,HKD,5000.00,家用,銀行,,,,,,,父母家用
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 5)
        let expected: [ExpenseCategory] = [.medical, .medical, .medical, .home, .home]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「長者醫療」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "長者醫療", icon: "🧓", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "長者醫療")
    }

    // MARK: - 統計：父母醫療集中喺醫療，孝親另外計家居

    func testElderlyExpensesStatsGroupUnderMedical() {
        func expense(_ amountMinor: Int, _ merchant: String,
                     _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: .expense, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        // 護老院 12,000 + 陪診 600 + 成人尿片 180 = 醫療 12,780；
        // 孝親 3,000 歸家居，唔入醫療總額。
        let txns = [
            expense(1200000, "護老院", .medical),
            expense(60000, "陪診服務", .medical),
            expense(18000, "成人尿片", .medical),
            expense(300000, "孝親費", .home),
        ]
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .medical)
        XCTAssertEqual(categories.first?.total, 1278000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 1578000)
    }
}
