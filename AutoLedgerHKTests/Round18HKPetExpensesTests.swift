import XCTest
@testable import AutoLedgerHK

/// Round18：香港寵物開支（獸醫／寵物美容／寄宿訓練／寵物糧食用品）。
/// 分類慣例跟 Round9／種子數據一致：寵物一律歸「雜費」，唔污染人類
/// 醫療／美容。以前嘅缺口：「寵物美容」俾美容表搶走、「動物醫院／
/// veterinary」跌入醫療、「pet food」全文跌入餐飲、「貓奶粉」跌入超市、
/// 「寵物的士」跌入交通、Whiskers N Paws／寵物國度／小佩 Petkit 等
/// 香港常見商戶認唔出、CSV「寵物」分類預設建議跌去購物。
final class Round18HKPetExpensesTests: XCTestCase {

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

    // MARK: - 獸醫：歸雜費，唔歸人類醫療

    func testVetMerchantsAreMiscNotMedical() {
        assertCategories([
            ("獸醫診所", .misc), ("寵物醫院", .misc), ("動物醫院", .misc),
            ("九龍動物醫院", .misc), ("動物診所", .misc),
            ("城大動物醫療中心", .misc), ("動物牙科", .misc),
            ("貓醫院", .misc), ("動物物理治療中心", .misc),
            ("愛護動物協會", .misc), ("SPCA", .misc), ("SPCA獸醫診所", .misc),
            ("CREATURE COMFORTS", .misc), ("PETS CENTRAL", .misc),
            ("THE ARK VETERINARY HOSPITAL", .misc),
            ("ACORN VETERINARY", .misc), ("ANIMAL CLINIC", .misc),
            ("VET CLINIC", .misc), ("VETERINARY CENTRE", .misc),
        ])
    }

    // MARK: - 寵物美容／寄宿／訓練／保險／接送

    func testPetGroomingBoardingTrainingInsuranceTaxi() {
        assertCategories([
            ("寵物美容", .misc), ("寵物美容店", .misc), ("寵物沖涼", .misc),
            ("寵物剪毛服務", .misc), ("剪毛服務", .misc), ("寵物造型", .misc),
            ("PET GROOMING", .misc), ("DOG GROOMING SALON", .misc),
            ("CAT GROOMING", .misc),
            ("寵物寄宿", .misc), ("寵物寄養", .misc), ("寵物酒店", .misc),
            ("寵物託管", .misc), ("PET BOARDING", .misc), ("PET HOTEL", .misc),
            ("DOGGY DAYCARE", .misc),
            ("寵物訓練", .misc), ("狗隻訓練", .misc), ("DOG TRAINING", .misc),
            ("寵物保險", .misc), ("PET INSURANCE", .misc),
            ("寵物的士", .misc), ("PET TAXI", .misc), ("寵物接送", .misc),
        ])
    }

    // MARK: - 寵物糧食／用品／香港連鎖

    func testPetFoodSuppliesAndHKChains() {
        assertCategories([
            ("Q-PETS", .misc), ("寵物店", .misc), ("寵物國度", .misc),
            ("寵物城", .misc), ("WHISKERS N PAWS", .misc),
            ("PETSORDER", .misc), ("PET SHOP", .misc), ("PET SUPPLIES", .misc),
            ("貓糧訂購", .misc), ("貓糧", .misc), ("狗糧", .misc),
            ("貓砂", .misc), ("豆腐貓砂", .misc), ("貓罐頭", .misc),
            ("主食罐", .misc), ("貓乾糧", .misc), ("濕糧", .misc),
            ("貓條", .misc), ("狗零食", .misc), ("狗尿墊", .misc),
            ("逗貓棒", .misc), ("貓抓板", .misc), ("貓爬架", .misc),
            ("貓奶粉", .misc), ("寵物玩具店", .misc),
            ("小佩", .misc), ("PETKIT", .misc), ("智能貓砂機", .misc),
            ("自動餵食器", .misc),
            ("ROYAL CANIN", .misc), ("ORIJEN", .misc), ("WHISKAS", .misc),
            ("PEDIGREE", .misc), ("偉嘉", .misc), ("PET FOOD STORE", .misc),
        ])
    }

    // MARK: - 優先次序／唔好誤判（人類服務照舊）

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 人類美容／醫療唔受寵物表影響。
            ("美容院", .beauty), ("HAIR SALON", .beauty),
            ("GROOMING SALON", .beauty),
            ("仁安醫院", .medical), ("UNION HOSPITAL", .medical),
            ("牙醫診所", .medical), ("物理治療中心", .medical),
            // 寵物咖啡店／貓 cafe 係人類餐飲，餐飲排先。
            ("寵物咖啡店", .dining), ("貓CAFE", .dining),
            // 商戶優先：超市／網購平台買貓糧都跟商戶分類。
            ("惠康", .supermarket), ("HKTVmall", .shopping),
            ("玩具反斗城", .shopping),
            // 一般交通／嬰兒用品照舊。
            ("的士", .transport), ("奶粉", .supermarket),
            ("尿片", .supermarket),
            // 家居保險歸家居水電，寵物保險先歸雜費。
            ("家居保險", .home),
            // 唔用裸 pet／vet：carpet／velvet 唔可以誤中寵物。
            ("VELVET", .other), ("CARPET", .other), ("陳大文", .other),
        ])
        // 商戶名優先過全文：惠康買貓糧都係超市。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "惠康", message: "惠康 貓糧 HKD 96.00"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(merchant: "麥當勞", message: "麥當勞 寵物友善 HKD 68.00"),
            .dining)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("動物醫院 HKD 1,200.00", .misc),
            ("寵物美容 HKD 380.00", .misc),
            ("pet food HKD 180.00", .misc),
            ("貓奶粉 HKD 120.00", .misc),
            ("寵物的士 HKD 150.00", .misc),
            ("寵物保險月費 HKD 288.00", .misc),
            ("貓糧 HKD 180.00", .misc),
            ("美容 HKD 680.00", .beauty),
            ("醫院 HKD 800.00", .medical),
            ("petrol HKD 500.00", .transport),
            ("家居保險年費 HKD 3,600.00", .home),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶（方向唔肯定當支出，唔當轉賬）

    func testPetMerchantsAreKnownExpenseMerchants() {
        for merchant in ["動物醫院", "寵物美容店", "愛護動物協會", "SPCA",
                         "WHISKERS N PAWS", "寵物國度", "貓糧訂購", "小佩",
                         "PET GROOMING", "PET BOARDING"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "陳大文", message: ""))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "VELVET", message: ""))
    }

    // MARK: - parse() 端到端

    func testParsePetExpensesEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("HSBC：閣下信用卡（尾號4321）於動物醫院簽賬 HKD 1,200.00",
             120000, "動物醫院", .misc, .expense),
            ("AlipayHK\n付款成功\n商戶：寵物美容店\n金額：HK$380.00",
             38000, "寵物美容店", .misc, .expense),
            ("微信支付\n支付成功\n商戶全稱：Whiskers N Paws\n支付金額 HK$268.00",
             26800, "Whiskers N Paws", .misc, .expense),
            ("Mox\n你喺城大動物醫療中心消費咗 HKD 1,500.00",
             150000, "城大動物醫療中心", .misc, .expense),
            ("PayMe\n你已向愛護動物協會付款 HK$680.00",
             68000, "愛護動物協會", .misc, .expense),
            ("AlipayHK\n付款成功\n商戶：小佩旗艦店\n金額：HK$899.00",
             89900, "小佩旗艦店", .misc, .expense),
            // 保險公司名本身認唔出，靠全文「寵物保險」分類。
            ("寵物保險自動扣賬 HKD 288.00，商戶：OneDegree",
             28800, "OneDegree", .misc, .expense),
            // 冇方向詞＋已知寵物商戶：當支出唔當轉賬。
            ("貓糧訂購 HKD 180.00", 18000, "貓糧訂購", .misc, .expense),
            ("SPCA HKD 680.00", 68000, "SPCA", .misc, .expense),
            ("寵物美容 HKD 380.00", 38000, "寵物美容", .misc, .expense),
            // 獸醫退款係收入，分類仍然雜費。
            ("獸醫診所退款 HKD 200.00 已入賬，商戶：獸醫診所",
             20000, "獸醫診所", .misc, .income),
            ("Your card ending 4321 was charged HKD 950.00 at THE ARK VETERINARY HOSPITAL.",
             95000, "THE ARK VETERINARY HOSPITAL", .misc, .expense),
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

    // MARK: - CSV 匯入：寵物分類預設建議雜費

    func testCSVPetCategorySuggestedMisc() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-10-18 12:00,expense,680.00,HKD,680.00,獸醫,信用卡,,,,,,,獸醫診所
        2026-10-19 12:00,expense,380.00,HKD,380.00,寵物美容,信用卡,,,,,,,寵物美容店
        2026-10-20 12:00,expense,180.00,HKD,180.00,貓咪,信用卡,,,,,,,貓糧訂購
        2026-10-21 12:00,expense,96.00,HKD,96.00,寵物,PayMe,,,,,,,寵物店
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 4)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .misc, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「貓咪」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "貓咪", icon: "🐱", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[2], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "貓咪")
    }

    // MARK: - 統計：寵物開支集中喺雜費

    func testPetExpensesStatsGroupUnderMisc() {
        func expense(_ amountMinor: Int, _ merchant: String,
                     _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: .expense, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        // 獸醫 1,200 + 美容 380 + 貓糧 180×2 = 雜費 1,940；餐飲另外計。
        let txns = [
            expense(120000, "動物醫院", .misc),
            expense(38000, "寵物美容店", .misc),
            expense(18000, "貓糧訂購", .misc),
            expense(18000, "貓糧訂購", .misc),
            expense(6800, "茶餐廳", .dining),
        ]
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .misc)
        XCTAssertEqual(categories.first?.total, 194000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 200800)
    }
}
