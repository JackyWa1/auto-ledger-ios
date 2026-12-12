import XCTest
@testable import AutoLedgerHK

/// Round38：香港喪禮開支（屋企人白事嘅成套成本：
/// 殯儀館靈堂守夜出殯、棺木壽衣遺體接送防腐化妝、
/// 火葬土葬墓地墓碑、骨灰龕位靈位牌位管理年費、
/// 花圈花牌帛金吉儀回禮、香燭紙紮祭品掃墓拜祭、
/// 打齋超度法事破地獄、喪宴纓紅宴解穢酒、死亡登
/// 記證副本火葬許可證、龕位墓地申請、生前殯儀計
/// 劃預繳、喪禮訂金尾款，收到帛金／殯儀費退款，
/// 殮葬費津貼）。分類慣例：唔開新分類，喪禮開支同
/// 收到帛金／退款一律歸社交（跟 Round25 婚禮／帛
/// 金人情一致，紅白事同屬社交），殮葬費津貼／恩恤
/// 金歸薪金；殯儀館薪金係員工收入歸薪金、捐款照舊
/// 慈善雜費、寵物火化照舊雜費、人壽保險照舊家居、
/// 遺囑律師費照舊其他、零售商戶買嘢照跟商戶表。
/// 以前嘅缺口：殯儀費／龕位費／花圈／打齋全 repo
/// 零命中跌做其他＋未知商戶、墓地管理費俾管理費搶
/// 做家居、靈位年費俾年費搶做訂閱、喪宴俾酒樓搶
/// 做餐飲、帛金轉賬成功變轉賬待確認、收到帛金／
/// 殮葬費津貼商戶抽唔到、喪禮預算／殯儀報價／殯儀
/// 費未繳／累計喪禮開支提早入帳雙重計算。
final class Round38HKFuneralTests: XCTestCase {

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

    // MARK: - 喪禮開支／收到帛金／退款一律社交，津貼歸薪金

    func testFuneralExpenseAndIncomeSocialAllowanceSalary() {
        assertCategories([
            ("喪禮開支", .social), ("白事開支", .social),
            ("殯葬開支", .social), ("喪禮費", .social),
            ("殯儀費", .social), ("殯儀館費", .social),
            ("殯葬費", .social), ("殮葬費", .social),
            ("喪葬費", .social), ("帛事費", .social),
            ("喪禮訂金", .social), ("殯儀訂金", .social),
            ("龕位訂金", .social), ("墓地訂金", .social),
            ("喪禮尾款", .social), ("殯儀尾款", .social),
            ("生前殯儀契約", .social), ("預繳殯儀費", .social),
            ("殯儀計劃", .social), ("殯儀館", .social),
            ("殯儀公司", .social), ("長生店", .social),
            ("靈堂租用", .social), ("守夜場地費", .social),
            ("告別式場地費", .social), ("追思會場地費", .social),
            ("棺木費", .social), ("棺木", .social),
            ("壽衣", .social), ("遺體接送費", .social),
            ("遺體防腐費", .social), ("遺體化妝費", .social),
            ("入殮費", .social), ("出殯費", .social),
            ("守夜費", .social),
            ("火葬費", .social), ("火化費", .social),
            ("土葬費", .social), ("墓地費", .social),
            ("墓碑費", .social), ("墓地管理費", .social),
            ("骨灰龕位", .social), ("骨灰龕", .social),
            ("龕位費", .social), ("龕位年費", .social),
            ("骨灰位費", .social), ("骨灰盅", .social),
            ("靈位費", .social), ("靈位年費", .social),
            ("牌位費", .social), ("祖先牌位", .social),
            ("花圈費", .social), ("花圈", .social),
            ("帛金", .social), ("吉儀", .social),
            ("喪禮回禮", .social), ("香燭", .social),
            ("紙紮", .social), ("祭品", .social),
            ("拜祭用品", .social), ("掃墓祭品", .social),
            ("打齋費", .social), ("打齋", .social),
            ("超度法事", .social), ("破地獄", .social),
            ("喪宴", .social), ("纓紅宴", .social),
            ("解穢酒", .social),
            ("死亡登記費", .social), ("死亡證副本費", .social),
            ("龕位申請費", .social), ("墓地申請費", .social),
            ("喪禮", .social), ("葬禮", .social),
            ("FUNERAL FEE", .social),
            ("CREMATION FEE", .social),
            ("CONDOLENCE MONEY", .social),
            // 收到帛金／退款跟返社交，唔變薪金。
            ("收到帛金", .social), ("帛金收入", .social),
            ("殯儀費退款", .social), ("殯儀費退回", .social),
            ("喪禮費退款", .social), ("龕位退款", .social),
            ("墓地退款", .social), ("骨灰龕退款", .social),
            // 津貼恩恤係收入，歸薪金唔歸社交。
            ("殮葬費津貼", .salary), ("喪葬津貼", .salary),
            ("殮葬補助", .salary), ("恩恤金", .salary),
            ("撫恤金", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 殯儀館薪金係員工收入、捐款慈善、寵物火化
            // 雜費、人壽保險家居、遺囑律師費其他、零售
            // 商戶、信用卡還款，全部唔俾喪禮開支搶走。
            ("殯儀館薪金", .salary), ("喪假薪酬", .salary),
            ("寵物火化", .misc), ("寵物善終", .misc),
            ("人壽保險", .home), ("遺囑律師費", .other),
            ("惠康", .supermarket), ("信用卡還款", .other),
            ("家居保險", .home),
            // 墓地管理費唔俾管理費搶做家居，歸社交。
            ("墓地管理費", .social),
            // 裸管理費照舊家居，墓地管理費先歸社交。
            ("管理費", .home),
        ])
        // 商戶名優先過全文：惠康買香燭照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買香燭 HKD 60.00 已付款"),
            .supermarket)
        // 殮葬費津貼唔俾殮葬費社交表搶走，歸薪金；裸
        // 殮葬費先係社交開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "殮葬費津貼",
                message: "殮葬費津貼 HKD 16,000.00 已入賬"),
            .salary)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "殮葬費", message: "殮葬費 HKD 30,000.00 已付款"),
            .social)
        // 殯儀費退款跟返開支分類社交，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "殯儀費退款",
                message: "殯儀費退款 HKD 2,000.00 已入賬"),
            .social)
        // 捐款係慈善雜費，唔當喪禮開支。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "東華三院",
                message: "捐款 HKD 1,000.00 已扣賬"),
            .misc)
        // 殯儀館收到殯儀費入賬係供應商收入，分類照歸
        // 社交，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "殯儀費",
                message: "殯儀費 HKD 30,000.00 已入賬"),
            .social)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("殯儀費 HKD 30,000.00 已付款", .social),
            ("龕位費 HKD 30,000.00 已付款", .social),
            ("帛金 HKD 500.00 轉賬成功", .social),
            ("花圈費 HKD 800.00 已付款", .social),
            ("收到帛金 HKD 5,000.00 已入賬", .social),
            ("殯儀費退款 HKD 2,000.00 已入賬", .social),
            ("殮葬費津貼 HKD 16,000.00 已入賬", .salary),
            ("殯儀館薪金 HKD 18,000.00 已入賬", .salary),
            ("寵物火化費 HKD 1,500.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 殯儀費／龕位費／帛金係支出商戶；收到帛金／
        // 退款／津貼／殯儀館薪金唔係。
        for merchant in ["殯儀費", "龕位費", "帛金", "喪禮開支"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["收到帛金", "殯儀費退款", "殮葬費津貼",
                         "殯儀館薪金", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商／家屬收入守衛：殯儀費已入賬／帛金收到
        // 唔係支出商戶，捷徑 fallback 唔可以當支出。
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "殯儀費已入賬", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("殯儀費已入賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("收到帛金"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("殯儀費退回"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("殮葬費津貼"))
        // 裸殯儀費／龕位費／帛金唔係收入。
        for title in ["喪禮開支", "殯儀費", "龕位費", "帛金"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 帛金／殯儀費轉賬成功係外部收支，唔係強轉賬
        // 字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "帛金 HKD 500.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "殯儀費 HKD 30,000.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 喪禮收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "殯儀費",
            message: "殯儀費 HKD 30,000.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "收到帛金",
            message: "收到帛金 HKD 5,000.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseFuneralEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 殯儀費付款係社交支出，商戶抽得到。
            ("殯儀費 HKD 30,000.00 已付款",
             3000000, "殯儀費", .social, .expense),
            // 裸喪禮簡寫預設支出，唔係轉賬待確認；裸
            // 「喪禮」唔入 knownMerchants，商戶維持未知。
            ("喪禮 HKD 50,000.00",
             5000000, "未知商戶", .social, .expense),
            // 帛金轉賬成功係俾家屬，唔係自己戶口轉賬。
            ("帛金 HKD 500.00 轉賬成功",
             50000, "帛金", .social, .expense),
            ("龕位費 HKD 30,000.00 已付款",
             3000000, "龕位費", .social, .expense),
            ("AlipayHK\n付款成功\n商戶：花圈費\n金額：HK$800.00",
             80000, "花圈費", .social, .expense),
            ("死亡登記費 HKD 140.00 已付款",
             14000, "死亡登記費", .social, .expense),
            ("龕位申請費 HKD 1,000.00 已付款",
             100000, "龕位申請費", .social, .expense),
            // 墓地管理費唔俾管理費搶做家居。
            ("墓地管理費 HKD 2,000.00 已付款",
             200000, "墓地管理費", .social, .expense),
            ("喪宴 HKD 12,000.00 已付款",
             1200000, "喪宴", .social, .expense),
            // 收到帛金／殯儀費退款係收入，跟返社交。
            ("收到帛金 HKD 5,000.00 已入賬",
             500000, "收到帛金", .social, .income),
            ("帛金 HKD 500.00 已入賬",
             50000, "帛金", .social, .income),
            ("殯儀費退款 HKD 2,000.00 已入賬",
             200000, "殯儀費退款", .social, .income),
            ("殯儀費退回 HKD 2,000.00 已入賬",
             200000, "殯儀費退回", .social, .income),
            // 殮葬費津貼係政府收入，歸薪金。
            ("殮葬費津貼 HKD 16,000.00 已入賬",
             1600000, "殮葬費津貼", .salary, .income),
            // 殯儀館薪金／恩恤金係收入，唔係喪禮開支。
            ("殯儀館薪金 HKD 18,000.00 已入賬",
             1800000, "殯儀館薪金", .salary, .income),
            ("恩恤金 HKD 10,000.00 已入賬",
             1000000, "恩恤金", .salary, .income),
            // 捐款照舊慈善雜費支出。
            ("捐款 HKD 1,000.00 已扣賬",
             100000, "捐款", .misc, .expense),
            // 零售商戶買香燭照跟商戶表。
            ("惠康買香燭 HKD 60.00 已付款",
             6000, "惠康", .supermarket, .expense),
            // 寵物火化照舊雜費，唔當屋企人喪禮。
            ("寵物火化費 HKD 1,500.00 已付款",
             150000, "寵物", .misc, .expense),
            // 人壽保險保費照舊家居；Round40 起「人壽保險」
            // 入咗已知商戶表，抽到商戶唔再係未知商戶。
            ("人壽保險保費 HKD 2,000.00 已扣賬",
             200000, "人壽保險", .home, .expense),
            // 掃墓八達通增值照舊交通轉賬。
            ("掃墓八達通增值 HKD 200.00",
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

    // MARK: - 預算／報價／未繳／審批／累計／推廣：錢未郁唔入帳

    func testFuneralNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／預計係未俾嘅錢。
            "喪禮預算 HKD 80,000.00",
            "預計殯儀費 HKD 60,000.00",
            // 殯儀報價係未俾嘅錢。
            "殯儀報價 HKD 45,000.00",
            // 殮葬費津貼申請審批中未收。
            "殮葬費津貼申請審批中 HKD 16,000.00",
            "殮葬費津貼申請中 HKD 16,000.00",
            // 殯儀費未繳錢未郁。
            "殯儀費未繳 HKD 30,000.00",
            "花圈費未繳 HKD 800.00",
            // 累計喪禮開支快照唔係交易。
            "累計喪禮開支 HKD 90,000.00",
            // 殯儀付款失敗錢未郁。
            "殯儀付款失敗：殯儀費 HKD 30,000.00 未能扣賬",
            // 真推廣照忽略，喪禮字眼唔可以做免死金牌。
            "殯儀優惠 HKD 5,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫預算同已付款殯儀費，入帳付款嗰筆
        // （明確完成字眼贏通知判斷）。
        switch BankMessageParser.parse(
            "喪禮預算 HKD 80,000.00，殯儀費 HKD 30,000.00 已付款") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 3000000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .social)
        }
        // 明細寫喪禮總額同實付訂金，入帳實付嗰筆，唔
        // 揀總額雙重計算。
        switch BankMessageParser.parse(
            "喪禮總額 HKD 80,000.00，實付喪禮訂金 HKD 20,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 2000000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .social)
        }
    }

    // MARK: - CSV 匯入：喪禮分類預設建議社交，津貼建議薪金

    func testCSVFuneralCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,30000.00,HKD,30000.00,喪禮,銀行,,,,,,,殯儀費
        2026-09-02 12:00,expense,500.00,HKD,500.00,帛金,銀行,,,,,,,帛金
        2026-09-03 12:00,expense,30000.00,HKD,30000.00,龕位費,銀行,,,,,,,龕位費
        2026-09-04 12:00,income,5000.00,HKD,5000.00,收到帛金,銀行,,,,,,,收到帛金
        2026-09-05 12:00,income,2000.00,HKD,2000.00,殯儀費退回,銀行,,,,,,,殯儀費退回
        2026-09-06 12:00,income,16000.00,HKD,16000.00,殮葬費津貼,銀行,,,,,,,殮葬費津貼
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        let expected: [ExpenseCategory] = [
            .social, .social, .social, .social, .social, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「喪禮」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "喪禮", icon: "🕯️", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "喪禮")
    }

    // MARK: - 統計：喪禮支出、收到帛金收入、津貼唔計支出

    func testFuneralStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(3000000, "殯儀費", .expense, .social),
            txn(50000, "帛金", .expense, .social),
            txn(80000, "花圈費", .expense, .social),
            txn(500000, "收到帛金", .income, .social),
            txn(1600000, "殮葬費津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 2100000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 3130000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .social)
        XCTAssertEqual(categories.first?.total, 3130000)
    }

    // MARK: - LocalAI：喪禮開支／收到帛金／殮葬費津貼主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年喪禮開支
    /// 51,300（1 月殯儀訂金 20,000＋12 月殯儀費
    /// 30,000＋帛金 500＋花圈費 800，待確認／未來日
    /// 期唔計）；今年收到帛金 5,000、殮葬費津貼
    /// 16,000。人情／婚宴（社交）唔計入喪禮主題。
    func testLocalAIFuneralTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "殯儀訂金",
                    amountMinor: 2000000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 5), merchant: "殯儀費",
                    amountMinor: 3000000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 6), merchant: "帛金",
                    amountMinor: 50000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 7), merchant: "花圈費",
                    amountMinor: 80000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 8), merchant: "收到帛金",
                    amountMinor: 500000, direction: .income,
                    category: .social),
            seedTxn(date(2026, 12, 9), merchant: "殮葬費津貼",
                    amountMinor: 1600000, direction: .income,
                    category: .salary),
            seedTxn(date(2026, 12, 10), merchant: "殯儀費",
                    amountMinor: 50000, direction: .expense,
                    category: .social, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "殯儀費",
                    amountMinor: 50000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 1), merchant: "人情",
                    amountMinor: 100000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 1), merchant: "婚宴",
                    amountMinor: 200000, direction: .expense,
                    category: .social),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年喪禮開支幾多？")
        XCTAssertTrue(expense.contains("HKD 51,300.00") && expense.contains("4 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月喪禮開支幾多？").contains("HKD 31,300.00"))
        XCTAssertTrue(answer("今年收到帛金幾多？").contains("HKD 5,000.00"))
        XCTAssertTrue(answer("今年殮葬費津貼幾多？").contains("HKD 16,000.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年喪禮開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much funeral expenses this year?")
                .contains("HKD 51,300.00"))
    }
}
