import XCTest
@testable import AutoLedgerHK

/// Round51：香港寵物深挖（Q-Pets 寵物國度
/// Whiskers N Paws 小佩 Petkit 愛護動物協會
/// SPCA 城大動物醫療中心等品牌機構、寵物開支
/// 毛孩貓主子貓咪狗狗、獸醫動物醫院寵物疫苗絕
/// 育晶片狗牌漁護署、寵物美容沖涼剪毛寄宿訓練
/// 保姆放狗、寵物糧貓糧狗糧魚糧貓砂貓樹牽繩寵
/// 物推車、寵物驅蟲跳蚤心絲蟲、寵物領養買貓買
/// 狗、寵物火化善終、寵物退款回贈、寵物店獸醫
/// 診所租金人工、寵物津貼獸醫薪金）。分類按性
/// 質分，唔開新分類——寵物毛孩貓糧獸醫美容寄宿
/// 同寵物店租金人工一律雜費（跟 Round18 慣例，
/// 唔污染人類醫療／美容）、寵物津貼獸醫寵物美
/// 容師薪金薪金、退款回贈跟返開支分類；寵物咖
/// 啡店貓 cafe 寵物餐廳餐飲、寵物保險跟保險輪
/// 次雜費、寵物美容課程教育、惠康 HKTVmall 裸
/// 名照舊跟商戶、carpet velvet 其他。以前毛孩
/// ／主子開支／絕育／狗牌／漁護署／貓砂盆／魚
/// 糧／倉鼠／寵物退款／寵物津貼／獸醫薪金全
/// repo 零命中（裸毛孩絕育未知商戶＋其他＋轉賬
/// 待確認）、裸寵物退款未知商戶、貓糧轉賬成功
/// 變自己戶口轉賬、寵物預算免費寵物美容貓糧未
/// 付款提早入帳雙重計算、寵物開支毛孩貓糧問法
/// LocalAI 認唔到主題。
final class Round51HKPetTests: XCTestCase {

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

    // MARK: - 寵物品牌服務用品雜費、營運雜費、津貼薪金

    func testPetCategoriesByNature() {
        assertCategories([
            // 品牌／機構：雜費。
            ("Q-PETS", .misc),
            ("寵物國度", .misc),
            ("寵物城", .misc),
            ("Whiskers N Paws", .misc),
            ("PetsOrder", .misc),
            ("小佩", .misc),
            ("PETKIT", .misc),
            ("愛護動物協會", .misc),
            ("SPCA", .misc),
            ("城大動物醫療中心", .misc),
            ("Creature Comforts", .misc),
            ("Pets Central", .misc),
            ("Royal Canin", .misc),
            ("Orijen", .misc),
            ("Whiskas", .misc),
            ("偉嘉", .misc),
            ("漁護署", .misc),
            // 開支泛稱／服務：雜費。
            ("寵物開支", .misc),
            ("寵物", .misc),
            ("毛孩", .misc),
            ("毛孩開支", .misc),
            ("貓主子", .misc),
            ("主子開支", .misc),
            ("貓咪", .misc),
            ("貓咪開支", .misc),
            ("狗狗", .misc),
            ("狗狗開支", .misc),
            ("獸醫", .misc),
            ("獸醫診所", .misc),
            ("動物醫院", .misc),
            ("動物診所", .misc),
            ("貓醫院", .misc),
            ("寵物醫療", .misc),
            ("寵物診金", .misc),
            ("寵物藥費", .misc),
            ("寵物疫苗", .misc),
            ("貓疫苗", .misc),
            ("狗疫苗", .misc),
            ("寵物體檢", .misc),
            ("寵物手術", .misc),
            ("寵物絕育", .misc),
            ("絕育", .misc),
            ("寵物晶片", .misc),
            ("狗牌", .misc),
            ("寵物牌照", .misc),
            ("寵物美容", .misc),
            ("寵物沖涼", .misc),
            ("貓沖涼", .misc),
            ("狗沖涼", .misc),
            ("剪毛", .misc),
            ("寵物寄宿", .misc),
            ("寵物寄養", .misc),
            ("寵物酒店", .misc),
            ("寵物託管", .misc),
            ("寵物保姆", .misc),
            ("放狗", .misc),
            ("寵物訓練", .misc),
            ("狗隻訓練", .misc),
            ("寵物的士", .misc),
            ("寵物接送", .misc),
            ("寵物托運", .misc),
            ("寵物店", .misc),
            ("寵物糧", .misc),
            ("寵物食品", .misc),
            ("寵物用品", .misc),
            ("寵物零食", .misc),
            ("寵物玩具", .misc),
            ("寵物推車", .misc),
            ("寵物背包", .misc),
            ("寵物攝影", .misc),
            ("寵物蛋糕", .misc),
            ("寵物展", .misc),
            ("貓糧", .misc),
            ("狗糧", .misc),
            ("魚糧", .misc),
            ("鳥糧", .misc),
            ("兔糧", .misc),
            ("龜糧", .misc),
            ("倉鼠", .misc),
            ("貓砂", .misc),
            ("貓砂盆", .misc),
            ("貓樹", .misc),
            ("貓爬架", .misc),
            ("貓罐頭", .misc),
            ("貓條", .misc),
            ("牽繩", .misc),
            ("狗帶", .misc),
            ("寵物項圈", .misc),
            ("智能貓砂機", .misc),
            ("自動餵食器", .misc),
            ("水族", .misc),
            ("魚缸", .misc),
            ("寵物驅蟲", .misc),
            ("跳蚤", .misc),
            ("心絲蟲", .misc),
            ("杜蟲", .misc),
            ("寵物保健", .misc),
            ("寵物領養", .misc),
            ("領養費", .misc),
            ("買貓", .misc),
            ("買狗", .misc),
            ("寵物火化", .misc),
            ("寵物善終", .misc),
            ("pet shop", .misc),
            ("pet food", .misc),
            ("pet grooming", .misc),
            ("pet boarding", .misc),
            ("pet taxi", .misc),
            ("veterinary", .misc),
            // 寵物場所營運開支雜費。
            ("寵物店租金", .misc),
            ("獸醫診所租金", .misc),
            ("寵物美容店租金", .misc),
            ("寵物店人工", .misc),
            ("獸醫診所人工", .misc),
            ("寵物店牌照", .misc),
            // 退款／回贈跟返開支分類。
            ("寵物退款", .misc),
            ("貓糧退款", .misc),
            ("狗糧退款", .misc),
            ("獸醫退款", .misc),
            ("寵物美容退款", .misc),
            ("寵物回贈", .misc),
            ("貓糧回贈", .misc),
            ("貓糧退回", .misc),
            ("小佩退款", .misc),
            // 津貼／員工薪金係收入，歸薪金唔歸雜費。
            ("寵物津貼", .salary),
            ("寵物補貼", .salary),
            ("獸醫薪金", .salary),
            ("獸醫工資", .salary),
            ("獸醫收入", .salary),
            ("獸醫佣金", .salary),
            ("寵物美容師薪金", .salary),
            ("寵物美容師工資", .salary),
            ("寵物店薪金", .salary),
            ("寵物店工資", .salary),
            ("寵物店收入", .salary),
            ("寵物保姆收入", .salary),
            ("放狗工資", .salary),
            ("小佩工資", .salary),
            ("小佩收入", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 寵物咖啡店貓 cafe 寵物餐廳餐飲、寵物保
            // 險賠償雜費、家居保險家居、美容院美容、
            // 人類醫院醫療、寵物美容課程教育、惠康超
            // 市、HKTVmall 購物、太陽眼鏡其他、裸
            // carpet velvet 其他、信用卡還款，全部唔
            // 俾寵物搶走。
            ("寵物咖啡店", .dining),
            ("貓CAFE", .dining),
            ("寵物餐廳", .dining),
            ("寵物保險", .misc),
            ("寵物保險賠償", .misc),
            ("家居保險", .home),
            ("美容院", .beauty),
            ("仁安醫院", .medical),
            ("牙醫診所", .medical),
            ("寵物美容課程", .education),
            ("獸醫課程", .education),
            ("惠康", .supermarket),
            ("HKTVmall", .shopping),
            ("太陽眼鏡", .other),
            ("VELVET", .other),
            ("CARPET", .other),
            ("陳大文", .other),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買貓糧照歸超市、
        // 麥當勞寵物友善照歸餐飲、小佩買貓砂按性
        // 質歸雜費。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買貓糧 HKD 96.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "麥當勞",
                message: "麥當勞 寵物友善 HKD 68.00"),
            .dining)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "小佩",
                message: "小佩買貓砂 HKD 120.00 已付款"),
            .misc)
        // 寵物退款跟返開支分類雜費，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "寵物退款",
                message: "寵物退款 HKD 200.00 已入賬"),
            .misc)
        // 寵物店收到寵物入賬係供應商收入，分類照
        // 歸雜費，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "寵物", message: "寵物 HKD 680.00 已入賬"),
            .misc)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("毛孩 HKD 680.00 已扣賬", .misc),
            ("絕育 HKD 2,800.00 已付款", .misc),
            ("狗牌 HKD 80.00 已付款", .misc),
            ("貓糧 HKD 180.00 已扣賬", .misc),
            ("寵物退款 HKD 200.00 已入賬", .misc),
            ("寵物津貼 HKD 1,000.00 已入賬", .salary),
            ("寵物店租金 HKD 30,000.00 已付款", .misc),
            ("寵物咖啡店 HKD 120.00 已付款", .dining),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["毛孩", "貓糧", "獸醫", "絕育", "寵物開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["寵物退款", "寵物津貼",
                         "陳大文", "獸醫薪金"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：寵物已入賬／存入／到帳／
        // 轉入唔係支出商戶，捷徑 fallback 唔可以當
        // 支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "寵物" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("寵物" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("寵物退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("寵物津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("獸醫薪金"))
        for title in ["毛孩", "貓糧", "獸醫"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 貓糧／寵物退款轉賬成功係外部收支，唔係
        // 強轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "貓糧 HKD 180.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "寵物退款 HKD 200.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "貓糧",
            message: "貓糧 HKD 180.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "寵物退款",
            message: "寵物退款 HKD 200.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParsePetEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("毛孩 HKD 680.00 已扣賬",
             68000, "毛孩", .misc, .expense),
            // 裸寵物開支簡寫預設支出，唔係轉賬待確認。
            ("寵物開支 HKD 1,200.00",
             120000, "寵物開支", .misc, .expense),
            ("貓糧 HKD 180.00",
             18000, "貓糧", .misc, .expense),
            ("獸醫 HKD 850.00 已付款",
             85000, "獸醫", .misc, .expense),
            ("絕育 HKD 2,800.00 已扣賬",
             280000, "絕育", .misc, .expense),
            ("狗牌 HKD 80.00 已付款",
             8000, "狗牌", .misc, .expense),
            ("寵物美容 HKD 380.00 已付款",
             38000, "寵物美容", .misc, .expense),
            ("寵物寄宿 HKD 600.00 已扣賬",
             60000, "寵物寄宿", .misc, .expense),
            ("小佩 HKD 899.00 已扣賬",
             89900, "小佩", .misc, .expense),
            ("Q-PETS HKD 268.00 已付款",
             26800, "Q-PETS", .misc, .expense),
            // 貓糧轉賬成功係俾寵物店，唔係自己戶口轉賬。
            ("貓糧 HKD 180.00 轉賬成功",
             18000, "貓糧", .misc, .expense),
            // 會員登記簡寫入面嘅「登記」唔係推廣。
            ("寵物會員登記 HKD 500.00",
             50000, "寵物", .misc, .expense),
            ("AlipayHK\n付款成功\n商戶：寵物店\n金額：HK$268.00",
             26800, "寵物店", .misc, .expense),
            // 寵物店買貓糧歸雜費，商戶照抽寵物店。
            ("寵物店買貓糧 HKD 180.00 已付款",
             18000, "寵物店", .misc, .expense),
            // 寵物／貓糧退款同回贈係收入，跟返開支
            // 分類。
            ("寵物退款 HKD 200.00 已入賬",
             20000, "寵物退款", .misc, .income),
            ("貓糧退款 HKD 180.00",
             18000, "貓糧退款", .misc, .income),
            ("貓糧回贈 HKD 30.00 已入賬",
             3000, "貓糧回贈", .misc, .income),
            // 寵物津貼／獸醫薪金係收入，唔係寵物支出。
            ("寵物津貼 HKD 1,000.00 已入賬",
             100000, "寵物津貼", .salary, .income),
            ("獸醫薪金 HKD 60,000.00 已入賬",
             6000000, "獸醫薪金", .salary, .income),
            // 寵物店收到寵物入賬／貓糧存入係供應商
            // 收入。
            ("寵物 HKD 680.00 已入賬",
             68000, "寵物", .misc, .income),
            ("貓糧 HKD 180.00 存入",
             18000, "貓糧", .misc, .income),
            // 寵物場所營運雜費。
            ("寵物店租金 HKD 30,000.00 已付款",
             3000000, "寵物店租金", .misc, .expense),
            ("獸醫診所租金 HKD 40,000.00 已付款",
             4000000, "獸醫診所租金", .misc, .expense),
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

    // MARK: - 預算／免費寵物美容／貓糧未付款：錢未郁唔入帳

    func testPetNoticesAndPromoIgnored() {
        let ignored = [
            "寵物預算 HKD 2,000.00",
            "貓糧預算 HKD 500.00",
            "預計寵物開支 HKD 2,000.00",
            "累計寵物開支 HKD 6,000.00",
            "免費寵物美容 HKD 380.00",
            "寵物積分 HKD 50.00",
            "貓糧未付款 HKD 180.00",
            "未付款貓糧 HKD 180.00",
            "待收寵物退款 HKD 200.00",
            "寵物退款申請中 HKD 200.00",
            "寵物津貼待領 HKD 1,000.00",
            "貓糧待繳 HKD 180.00",
            "寵物未清 HKD 680.00",
            "貓糧付款失敗：貓糧 HKD 180.00 未能扣賬",
            // 真推廣照忽略，寵物字眼唔可以做免死金牌。
            "寵物店優惠 HKD 380.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬貓糧同寵物預算，入帳貓糧
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "貓糧 HKD 180.00 已扣賬，寵物預算 HKD 2,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 18000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "貓糧")
            XCTAssertEqual(parsed.category, .misc)
        }
    }

    // MARK: - CSV 匯入：寵物分類預設建議按性質分

    func testCSVPetCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,680.00,HKD,680.00,毛孩,銀行,,,,,,,毛孩
        2026-09-02 12:00,expense,2800.00,HKD,2800.00,絕育,銀行,,,,,,,絕育
        2026-09-03 12:00,expense,180.00,HKD,180.00,貓砂,銀行,,,,,,,貓砂
        2026-09-04 12:00,expense,899.00,HKD,899.00,小佩,銀行,,,,,,,小佩
        2026-09-05 12:00,income,200.00,HKD,200.00,寵物退款,銀行,,,,,,,寵物退款
        2026-09-06 12:00,expense,30000.00,HKD,30000.00,寵物店租金,銀行,,,,,,,寵物店租金
        2026-09-07 12:00,income,1000.00,HKD,1000.00,寵物津貼,銀行,,,,,,,寵物津貼
        2026-09-08 12:00,income,60000.00,HKD,60000.00,獸醫薪金,銀行,,,,,,,獸醫薪金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .misc, .misc, .misc, .misc,
            .misc, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「毛孩」分類：照用自訂，唔俾
        // 建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "毛孩", icon: "🐱", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "毛孩")
    }

    // MARK: - 統計：寵物支出、退款收入、津貼唔計支出

    func testPetStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(68000, "毛孩", .expense, .misc),
            txn(18000, "貓糧", .expense, .misc),
            txn(6800, "太興", .expense, .dining),
            txn(20000, "寵物退款", .income, .misc),
            txn(100000, "寵物津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 120000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 92800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .misc)
        XCTAssertEqual(categories.first?.total, 86000)
    }

    // MARK: - LocalAI：寵物開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年寵物開
    /// 支 3,497（1 月毛孩 100＋12 月寵物 200＋貓
    /// 糧 180＋獸醫 850＋寵物美容 380＋寵物寄宿
    /// 600＋小佩 899＋寵物保險 288，待確認／未來
    /// 日期唔計）；今年寵物退款 80。太興餐飲同寵物
    /// 津貼（薪金）唔計入寵物主題。
    func testLocalAIPetTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "毛孩",
                    amountMinor: 10000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 5), merchant: "寵物",
                    amountMinor: 20000, direction: .expense,
                    category: .misc, note: "貓糧訂購"),
            seedTxn(date(2026, 12, 6), merchant: "貓糧",
                    amountMinor: 18000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 7), merchant: "獸醫",
                    amountMinor: 85000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 8), merchant: "寵物美容",
                    amountMinor: 38000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 9), merchant: "寵物寄宿",
                    amountMinor: 60000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 10), merchant: "小佩",
                    amountMinor: 89900, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 10), merchant: "寵物保險",
                    amountMinor: 28800, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 11), merchant: "寵物退款",
                    amountMinor: 5000, direction: .income,
                    category: .misc),
            seedTxn(date(2026, 12, 12), merchant: "貓糧回贈",
                    amountMinor: 3000, direction: .income,
                    category: .misc),
            seedTxn(date(2026, 12, 12), merchant: "寵物店",
                    amountMinor: 50000, direction: .expense,
                    category: .misc, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "寵物店",
                    amountMinor: 50000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "寵物津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年寵物開支幾多？")
        XCTAssertTrue(expense.contains("HKD 3,497.00") && expense.contains("8 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月寵物使咗幾多？").contains("HKD 3,397.00"))
        // 明講種類只計嗰種，唔俾全部寵物總額答非所
        // 問。貓糧窄關鍵字包備註貓糧訂購嗰筆，合共
        // 380。
        XCTAssertTrue(answer("今年貓糧幾多？").contains("HKD 380.00"))
        XCTAssertTrue(answer("今年獸醫幾多？").contains("HKD 850.00"))
        XCTAssertTrue(answer("今年寵物美容幾多？").contains("HKD 380.00"))
        XCTAssertTrue(answer("今年寵物寄宿幾多？").contains("HKD 600.00"))
        XCTAssertTrue(answer("今年小佩幾多？").contains("HKD 899.00"))
        XCTAssertTrue(answer("今年寵物退款幾多？").contains("HKD 80.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年寵物幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much pet expense this year?")
                .contains("HKD 3,497.00"))
    }
}
