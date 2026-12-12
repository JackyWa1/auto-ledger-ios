import XCTest
@testable import AutoLedgerHK

/// Round50：香港醫療（養和仁安浸會聖保祿港怡中
/// 大威爾斯瑪麗伊利沙伯廣華等醫院、卓健醫思康
/// 健盈健尚至仁健柏立基診所集團、睇醫生診金藥
/// 費門診覆診急症住院手術、牙醫補牙剝牙洗牙箍
/// 牙植牙杜牙根智慧齒、中醫針灸推拿正骨脊醫拔
/// 罐刮痧、物理心理治療、眼科皮膚科婦科兒科耳
/// 鼻喉骨科、驗身體檢抽血化驗疫苗流感針、配眼
/// 鏡隱形眼鏡激光矯視助聽器輪椅、感冒藥退燒藥
/// 止痛藥抗生素、救護車醫療券、醫療退款回贈、
/// 診所藥房租金人工、醫療津貼醫生護士薪金）。
/// 分類按性質分，唔開新分類——醫院診所藥房睇醫
/// 生診金藥費牙醫中醫體檢疫苗醫療、診所藥房租
/// 金人工雜費、醫療津貼醫生護士薪金薪金、退款
/// 回贈跟返開支分類；萬寧屈臣氏莎莎裸名照舊購
/// 物、寵物醫療雜費、醫美美容、學童牙科教育、
/// 外傭醫療家居、移民體檢雜費、醫療保險跟保險
/// 輪次、無國界醫生捐款雜費、醫療課程教育、太
/// 陽眼鏡其他、曼谷按摩其他。以前睇醫生／診金
/// ／藥費／補牙／推拿／脊醫／驗身／養和／卓健
/// ／醫療退款／醫生薪金全 repo 零命中（裸睇醫
/// 生診金藥費未知商戶＋其他＋轉賬待確認）、裸
/// 醫療退款未知商戶、睇醫生轉賬成功變自己戶口
/// 轉賬、醫療預算免費體檢診金未付款提早入帳雙
/// 重計算、睇醫生診金藥費問法 LocalAI 認唔到。
final class Round50HKMedicalTests: XCTestCase {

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

    // MARK: - 醫療機構服務醫療、營運雜費、津貼薪金

    func testMedicalCategoriesByNature() {
        assertCategories([
            // 醫院／診所集團／中藥鏈：醫療。
            ("養和醫院", .medical),
            ("仁安醫院", .medical),
            ("浸會醫院", .medical),
            ("聖保祿醫院", .medical),
            ("聖德肋撒醫院", .medical),
            ("港怡醫院", .medical),
            ("中大醫院", .medical),
            ("威爾斯親王醫院", .medical),
            ("瑪麗醫院", .medical),
            ("伊利沙伯醫院", .medical),
            ("屯門醫院", .medical),
            ("將軍澳醫院", .medical),
            ("廣華醫院", .medical),
            ("東區醫院", .medical),
            ("律敦治醫院", .medical),
            ("博愛醫院", .medical),
            ("仁濟醫院", .medical),
            ("明愛醫院", .medical),
            ("東華醫院", .medical),
            ("卓健", .medical),
            ("醫思", .medical),
            ("康健醫療", .medical),
            ("盈健", .medical),
            ("尚至", .medical),
            ("仁健", .medical),
            ("柏立基", .medical),
            ("希瑪眼科", .medical),
            ("眼鏡88", .medical),
            ("余仁生", .medical),
            ("位元堂", .medical),
            ("華潤堂", .medical),
            ("龍豐", .medical),
            // 開支泛稱／服務：醫療。
            ("醫療", .medical),
            ("醫療開支", .medical),
            ("醫療費", .medical),
            ("睇醫生", .medical),
            ("診金", .medical),
            ("藥費", .medical),
            ("門診", .medical),
            ("覆診", .medical),
            ("急症室", .medical),
            ("住院", .medical),
            ("手術費", .medical),
            ("牙醫", .medical),
            ("補牙", .medical),
            ("剝牙", .medical),
            ("洗牙", .medical),
            ("箍牙", .medical),
            ("植牙", .medical),
            ("杜牙根", .medical),
            ("智慧齒", .medical),
            ("中醫", .medical),
            ("針灸", .medical),
            ("推拿", .medical),
            ("正骨", .medical),
            ("脊醫", .medical),
            ("拔罐", .medical),
            ("刮痧", .medical),
            ("物理治療", .medical),
            ("心理輔導", .medical),
            ("眼科", .medical),
            ("皮膚科", .medical),
            ("婦科", .medical),
            ("兒科", .medical),
            ("耳鼻喉科", .medical),
            ("骨科", .medical),
            ("驗身", .medical),
            ("體檢", .medical),
            ("身體檢查", .medical),
            ("抽血", .medical),
            ("化驗", .medical),
            ("X光", .medical),
            ("磁力共振", .medical),
            ("超聲波", .medical),
            ("疫苗", .medical),
            ("流感針", .medical),
            ("打針", .medical),
            ("配眼鏡", .medical),
            ("隱形眼鏡", .medical),
            ("激光矯視", .medical),
            ("助聽器", .medical),
            ("輪椅", .medical),
            ("感冒藥", .medical),
            ("退燒藥", .medical),
            ("止痛藥", .medical),
            ("抗生素", .medical),
            ("眼藥水", .medical),
            ("活絡油", .medical),
            ("維他命", .medical),
            ("保健品", .medical),
            ("營養師", .medical),
            ("救護車", .medical),
            ("醫療券", .medical),
            ("診所", .medical),
            ("醫院", .medical),
            ("藥房", .medical),
            ("普通科", .medical),
            ("專科醫生", .medical),
            ("家庭醫生", .medical),
            ("medical", .medical),
            ("dental", .medical),
            ("clinic", .medical),
            ("hospital", .medical),
            ("pharmacy", .medical),
            ("physio", .medical),
            // 醫療場所營運開支雜費。
            ("診所租金", .misc),
            ("醫院租金", .misc),
            ("藥房租金", .misc),
            ("診所人工", .misc),
            ("醫院人工", .misc),
            ("診所牌照", .misc),
            // 退款／回贈跟返開支分類。
            ("醫療退款", .medical),
            ("診金退款", .medical),
            ("藥費退款", .medical),
            ("住院退款", .medical),
            ("手術退款", .medical),
            ("牙科退款", .medical),
            ("中醫退款", .medical),
            ("體檢退款", .medical),
            ("醫療回贈", .medical),
            ("診金退回", .medical),
            // 津貼／員工薪金係收入，歸薪金唔歸醫療。
            ("醫療津貼", .salary),
            ("醫生薪金", .salary),
            ("護士薪金", .salary),
            ("牙醫薪金", .salary),
            ("中醫師薪金", .salary),
            ("物理治療師薪金", .salary),
            ("藥劑師薪金", .salary),
            ("醫院工資", .salary),
            ("診所工資", .salary),
            ("醫生收入", .salary),
            ("護士收入", .salary),
            ("醫療補貼", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 莎莎萬寧屈臣氏裸名購物、寵物醫療動物醫
            // 院獸醫雜費、醫美皮膚護理美容、學童牙科
            // 學生健康教育、外傭醫療驗身家居、移民體
            // 檢醫療附加費雜費、醫療保險跟保險輪次醫
            // 療、無國界醫生捐款雜費、醫療護理課程急
            // 救班教育、太陽眼鏡其他、曼谷按摩其他、
            // 護老院陪診產檢嬰兒疫苗醫療、校服教育、
            // 信用卡還款，全部唔俾醫療搶走。
            ("莎莎", .shopping),
            ("萬寧", .shopping),
            ("屈臣氏", .shopping),
            ("寵物醫療", .misc),
            ("動物醫院", .misc),
            ("獸醫診所", .misc),
            ("醫美", .beauty),
            ("皮膚護理", .beauty),
            ("學童牙科", .education),
            ("學生健康服務", .education),
            ("外傭醫療費", .home),
            ("外傭驗身費", .home),
            ("移民體檢", .misc),
            ("醫療附加費", .misc),
            ("醫療保險", .medical),
            ("醫療保險賠償", .medical),
            ("無國界醫生", .misc),
            ("醫療課程", .education),
            ("護理課程", .education),
            ("急救班", .education),
            ("太陽眼鏡", .other),
            ("曼谷按摩", .other),
            ("護老院", .medical),
            ("陪診", .medical),
            ("產檢", .medical),
            ("嬰兒疫苗", .medical),
            ("校服", .education),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買維他命照歸超市、
        // 萬寧買感冒藥按既有規格歸購物、莎莎買精華
        // 按性質歸美容、藥房買感冒藥歸醫療。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買維他命 HKD 99.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "萬寧",
                message: "萬寧買感冒藥 HKD 68.00 已付款"),
            .shopping)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "莎莎",
                message: "莎莎買精華 HKD 380.00 已付款"),
            .beauty)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "藥房",
                message: "藥房買感冒藥 HKD 68.00 已付款"),
            .medical)
        // 醫療退款跟返開支分類醫療，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "醫療退款",
                message: "醫療退款 HKD 450.00 已入賬"),
            .medical)
        // 診所收到醫療入賬係供應商收入，分類照歸
        // 醫療，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "醫療", message: "醫療 HKD 450.00 已入賬"),
            .medical)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("睇醫生 HKD 450.00 已扣賬", .medical),
            ("診金 HKD 380.00 已付款", .medical),
            ("藥費 HKD 126.50 已扣賬", .medical),
            ("補牙 HKD 800.00 已付款", .medical),
            ("推拿 HKD 350.00 已付款", .medical),
            ("醫療退款 HKD 450.00 已入賬", .medical),
            ("醫療津貼 HKD 1,000.00 已入賬", .salary),
            ("診所租金 HKD 40,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["睇醫生", "診金", "藥費", "牙醫", "養和醫院"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["醫療退款", "醫療津貼",
                         "陳大文", "醫生薪金"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：醫療已入賬／存入／到帳／
        // 轉入唔係支出商戶，捷徑 fallback 唔可以當
        // 支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "醫療" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("醫療" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("醫療退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("醫療津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("醫生薪金"))
        for title in ["睇醫生", "診金", "藥費"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 睇醫生／醫療退款轉賬成功係外部收支，唔係
        // 強轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "睇醫生 HKD 450.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "醫療退款 HKD 450.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "睇醫生",
            message: "睇醫生 HKD 450.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "醫療退款",
            message: "醫療退款 HKD 450.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseMedicalEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("睇醫生 HKD 450.00 已扣賬",
             45000, "睇醫生", .medical, .expense),
            // 裸診金簡寫預設支出，唔係轉賬待確認。
            ("診金 HKD 380.00",
             38000, "診金", .medical, .expense),
            ("藥費 HKD 126.50 已付款",
             12650, "藥費", .medical, .expense),
            ("補牙 HKD 800.00 已付款",
             80000, "補牙", .medical, .expense),
            ("推拿 HKD 350.00",
             35000, "推拿", .medical, .expense),
            ("脊醫 HKD 600.00 已扣賬",
             60000, "脊醫", .medical, .expense),
            ("養和醫院 HKD 8,800.00 已付款",
             880000, "養和醫院", .medical, .expense),
            ("卓健 HKD 450.00 已扣賬",
             45000, "卓健", .medical, .expense),
            ("牙醫 HKD 480.00 已付款",
             48000, "牙醫", .medical, .expense),
            ("中醫 HKD 300.00",
             30000, "中醫", .medical, .expense),
            ("體檢 HKD 1,200.00 已付款",
             120000, "體檢", .medical, .expense),
            ("疫苗 HKD 280.00 已扣賬",
             28000, "疫苗", .medical, .expense),
            ("流感針 HKD 250.00 已付款",
             25000, "流感針", .medical, .expense),
            ("配眼鏡 HKD 1,800.00 已付款",
             180000, "配眼鏡", .medical, .expense),
            ("救護車費 HKD 300.00 已付款",
             30000, "救護車費", .medical, .expense),
            // 睇醫生轉賬成功係俾診所，唔係自己戶口轉賬。
            ("睇醫生 HKD 450.00 轉賬成功",
             45000, "睇醫生", .medical, .expense),
            // 會員登記簡寫入面嘅「登記」唔係推廣。
            ("診所會員登記 HKD 500.00",
             50000, "診所", .medical, .expense),
            ("AlipayHK\n付款成功\n商戶：診所\n金額：HK$450.00",
             45000, "診所", .medical, .expense),
            // 藥房買感冒藥歸醫療，商戶照抽藥房。
            ("藥房買感冒藥 HKD 68.00 已付款",
             6800, "藥房", .medical, .expense),
            // 醫療／診金／藥費退款同回贈係收入，跟返
            // 開支分類。
            ("醫療退款 HKD 450.00 已入賬",
             45000, "醫療退款", .medical, .income),
            ("診金退款 HKD 380.00",
             38000, "診金退款", .medical, .income),
            ("藥費退款 HKD 126.50 已入賬",
             12650, "藥費退款", .medical, .income),
            ("醫療回贈 HKD 50.00 已入賬",
             5000, "醫療回贈", .medical, .income),
            // 醫療津貼／醫生薪金係收入，唔係醫療支出。
            ("醫療津貼 HKD 1,000.00 已入賬",
             100000, "醫療津貼", .salary, .income),
            ("醫生薪金 HKD 80,000.00 已入賬",
             8000000, "醫生薪金", .salary, .income),
            // 診所收到醫療入賬／診金存入係供應商收入。
            ("醫療 HKD 450.00 已入賬",
             45000, "醫療", .medical, .income),
            ("診金 HKD 380.00 存入",
             38000, "診金", .medical, .income),
            // 醫療場所營運雜費。
            ("診所租金 HKD 40,000.00 已付款",
             4000000, "診所租金", .misc, .expense),
            ("藥房租金 HKD 35,000.00 已付款",
             3500000, "藥房租金", .misc, .expense),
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

    // MARK: - 預算／免費體檢／診金未付款：錢未郁唔入帳

    func testMedicalNoticesAndPromoIgnored() {
        let ignored = [
            "醫療預算 HKD 5,000.00",
            "診金預算 HKD 1,000.00",
            "預計醫療開支 HKD 5,000.00",
            "累計醫療開支 HKD 12,000.00",
            "免費體檢 HKD 1,200.00",
            "醫療積分 HKD 50.00",
            "診金未付款 HKD 380.00",
            "未付款診金 HKD 380.00",
            "待收醫療退款 HKD 450.00",
            "醫療退款申請中 HKD 450.00",
            "醫療津貼待領 HKD 1,000.00",
            "診金待繳 HKD 380.00",
            "醫療未清 HKD 450.00",
            "診金付款失敗：診金 HKD 380.00 未能扣賬",
            // 真推廣照忽略，醫療字眼唔可以做免死金牌。
            "診所優惠 HKD 450.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬診金同醫療預算，入帳診金
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "診金 HKD 380.00 已扣賬，醫療預算 HKD 5,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 38000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "診金")
            XCTAssertEqual(parsed.category, .medical)
        }
    }

    // MARK: - CSV 匯入：醫療分類預設建議按性質分

    func testCSVMedicalCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,450.00,HKD,450.00,睇醫生,銀行,,,,,,,睇醫生
        2026-09-02 12:00,expense,380.00,HKD,380.00,診金,銀行,,,,,,,診金
        2026-09-03 12:00,expense,126.50,HKD,126.50,藥費,銀行,,,,,,,藥費
        2026-09-04 12:00,expense,800.00,HKD,800.00,補牙,銀行,,,,,,,補牙
        2026-09-05 12:00,expense,350.00,HKD,350.00,推拿,銀行,,,,,,,推拿
        2026-09-06 12:00,income,450.00,HKD,450.00,醫療退款,銀行,,,,,,,醫療退款
        2026-09-07 12:00,expense,40000.00,HKD,40000.00,診所租金,銀行,,,,,,,診所租金
        2026-09-08 12:00,income,1000.00,HKD,1000.00,醫療津貼,銀行,,,,,,,醫療津貼
        2026-09-09 12:00,income,80000.00,HKD,80000.00,醫生薪金,銀行,,,,,,,醫生薪金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 9)
        let expected: [ExpenseCategory] = [
            .medical, .medical, .medical, .medical,
            .medical, .medical, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「睇醫生」分類：照用自訂，唔俾
        // 建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "睇醫生", icon: "🩺", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "睇醫生")
    }

    // MARK: - 統計：醫療支出、退款收入、津貼唔計支出

    func testMedicalStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(45000, "睇醫生", .expense, .medical),
            txn(38000, "診金", .expense, .medical),
            txn(6800, "太興", .expense, .dining),
            txn(45000, "醫療退款", .income, .medical),
            txn(100000, "醫療津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 145000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 89800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .medical)
        XCTAssertEqual(categories.first?.total, 83000)
    }

    // MARK: - LocalAI：醫療開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年醫療開支
    /// 2,760（1 月睇醫生 100＋12 月醫療 200＋診金
    /// 380＋藥費 100＋牙醫 480＋中醫 300＋體檢
    /// 1,200，待確認／未來日期唔計）；今年醫療退款
    /// 80。太興餐飲同醫療津貼（薪金）唔計入醫療主
    /// 題。
    func testLocalAIMedicalTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "睇醫生",
                    amountMinor: 10000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 5), merchant: "醫療",
                    amountMinor: 20000, direction: .expense,
                    category: .medical, note: "診所醫療"),
            seedTxn(date(2026, 12, 6), merchant: "診金",
                    amountMinor: 38000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 7), merchant: "藥費",
                    amountMinor: 10000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 8), merchant: "牙醫",
                    amountMinor: 48000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 9), merchant: "中醫",
                    amountMinor: 30000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 10), merchant: "體檢",
                    amountMinor: 120000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 11), merchant: "醫療退款",
                    amountMinor: 5000, direction: .income,
                    category: .medical),
            seedTxn(date(2026, 12, 12), merchant: "診金退款",
                    amountMinor: 3000, direction: .income,
                    category: .medical),
            seedTxn(date(2026, 12, 12), merchant: "診所",
                    amountMinor: 50000, direction: .expense,
                    category: .medical, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "診所",
                    amountMinor: 50000, direction: .expense,
                    category: .medical),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "醫療津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年醫療開支幾多？")
        XCTAssertTrue(expense.contains("HKD 2,760.00") && expense.contains("7 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月醫療使咗幾多？").contains("HKD 2,660.00"))
        // 明講種類只計嗰種，唔俾全部醫療總額答非所
        // 問。睇醫生窄關鍵字包診金嗰筆，合共 480。
        XCTAssertTrue(answer("今年睇醫生幾多？").contains("HKD 480.00"))
        XCTAssertTrue(answer("今年牙醫幾多？").contains("HKD 480.00"))
        XCTAssertTrue(answer("今年中醫幾多？").contains("HKD 300.00"))
        XCTAssertTrue(answer("今年體檢幾多？").contains("HKD 1,200.00"))
        XCTAssertTrue(answer("今年藥費幾多？").contains("HKD 100.00"))
        XCTAssertTrue(answer("今年醫療退款幾多？").contains("HKD 80.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年醫療幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much medical expense this year?")
                .contains("HKD 2,760.00"))
    }
}
