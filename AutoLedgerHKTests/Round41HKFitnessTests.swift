import XCTest
@testable import AutoLedgerHK

/// Round41：香港健身運動（Pure Fitness／Pure Yoga／
/// 舒適堡／Anytime／24/7／GO24／F45 等品牌月費年費會
/// 籍、瑜伽普拉提堂費、私人教練、康文署 SmartPLAY 場
/// 地租用游泳池羽毛球網球、馬拉松越野跑賽事報名、攀
/// 石泰拳保齡桌球溜冰、健身用品瑜伽墊蛋白粉、教練課
/// 程、運動治療、會籍堂費退款、教練收入健身津貼）。
/// 分類慣例：唔開新分類，按性質分——健身瑜伽普拉提教
/// 練場地賽事一律娛樂（跟健身中心／體育館既有慣
/// 例）、用品購物、教練認證課程教育、運動治療醫
/// 療、教練收入同健身津貼薪金。以前嘅缺口：品牌名／
/// 瑜伽／普拉提／康文署／場地租用／馬拉松報名全
/// repo 零命中（裸 Pure Yoga 未知商戶＋其他＋轉賬待
/// 確認）、裸健身冇方向覆寫、月費轉賬成功變自己戶口
/// 轉賬、會籍退款裸簡寫變轉賬待確認、瑜伽墊俾瑜伽判
/// 做娛樂、健身預算報價免費試玩提早入帳雙重計算。
final class Round41HKFitnessTests: XCTestCase {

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

    // MARK: - 健身按性質分類，教練收入歸薪金

    func testFitnessCategoriesByNature() {
        assertCategories([
            // 健身／瑜伽／普拉提／教練／場地／賽事：娛樂。
            ("健身", .entertainment), ("健身月費", .entertainment),
            ("健身年費", .entertainment), ("健身中心", .entertainment),
            ("健身室", .entertainment), ("健身會籍", .entertainment),
            ("舒適堡", .entertainment), ("體育館", .entertainment),
            ("PURE FITNESS", .entertainment),
            ("PURE YOGA", .entertainment),
            ("PHYSICAL FITNESS", .entertainment),
            ("ANYTIME FITNESS", .entertainment),
            ("24/7 FITNESS", .entertainment),
            ("GO24 FITNESS", .entertainment),
            ("FITNESS FIRST", .entertainment),
            ("F45", .entertainment), ("CROSSFIT", .entertainment),
            ("瑜伽", .entertainment), ("瑜伽堂", .entertainment),
            ("瑜伽月費", .entertainment), ("普拉提", .entertainment),
            ("普拉提堂", .entertainment),
            ("私人教練", .entertainment),
            ("私人教練費", .entertainment),
            ("健身教練費", .entertainment),
            ("康文署", .entertainment), ("SMARTPLAY", .entertainment),
            ("羽毛球場", .entertainment), ("網球場", .entertainment),
            ("壁球場", .entertainment),
            ("游泳池門票", .entertainment),
            ("馬拉松報名", .entertainment),
            ("渣打馬拉松", .entertainment),
            ("攀石場", .entertainment), ("泰拳館", .entertainment),
            ("保齡球場", .entertainment), ("溜冰場", .entertainment),
            ("運動開支", .entertainment),
            // 用品購物、教練課程教育、運動治療醫療。
            ("健身用品店", .shopping), ("健身用品", .shopping),
            ("瑜伽墊", .shopping), ("蛋白粉", .shopping),
            ("運動鞋", .shopping), ("迪卡儂", .shopping),
            ("NIKE HK", .shopping),
            ("健身教練課程", .education),
            ("瑜伽導師課程", .education),
            ("運動治療", .medical), ("物理治療", .medical),
            ("PHYSICAL THERAPY", .medical),
            // 退款跟返開支分類娛樂。
            ("健身月費退款", .entertainment),
            ("會籍退款", .entertainment),
            ("瑜伽退款", .entertainment),
            ("場地租用退款", .entertainment),
            // 教練收入／健身津貼係收入，歸薪金唔歸娛樂。
            ("健身教練收入", .salary),
            ("私人教練收入", .salary),
            ("瑜伽導師收入", .salary),
            ("健身津貼", .salary), ("運動津貼", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 兒童興趣班教育、健身保險家居、零售商戶／信
            // 用卡還款／定額罰款，全部唔俾健身搶走。
            ("游泳班", .education), ("足球班", .education),
            ("健身保險", .home), ("保費", .home),
            ("惠康", .supermarket),
            ("信用卡還款", .other),
            ("定額罰款", .transport),
            ("保險課程", .education),
        ])
        // 商戶名優先過全文：惠康買瑜伽墊照歸超市。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "惠康買瑜伽墊 HKD 199.00 已付款"),
            .supermarket)
        // 健身品牌商戶買用品照歸娛樂，唔俾用品字眼搶走。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Pure Fitness",
                message: "Pure Fitness 買瑜伽墊 HKD 199.00 已付款"),
            .entertainment)
        // 月費退款跟返開支分類娛樂，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "健身月費退款",
                message: "健身月費退款 HKD 480.00 已入賬"),
            .entertainment)
        // 健身中心收到月費入賬係供應商收入，分類照歸
        // 娛樂，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "健身月費", message: "健身月費 HKD 480.00 已入賬"),
            .entertainment)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("健身月費 HKD 480.00 已扣賬", .entertainment),
            ("瑜伽堂 HKD 250.00 已付款", .entertainment),
            ("康文署羽毛球場 HKD 59.00 已付款", .entertainment),
            ("健身月費退款 HKD 480.00 已入賬", .entertainment),
            ("健身教練收入 HKD 8,000.00 已入賬", .salary),
            ("瑜伽墊 HKD 199.00 已付款", .shopping),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 月費／品牌／瑜伽堂／康文署係支出商戶；退款／
        // 教練收入／健身津貼唔係。
        for merchant in ["健身月費", "Pure Yoga", "瑜伽堂", "康文署"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["健身月費退款", "健身教練收入",
                         "健身津貼", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：月費已入賬唔係支出商戶，捷徑
        // fallback 唔可以當支出。
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "健身月費已入賬", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("健身月費已入賬"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("健身月費入賬"))
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
            merchant: "健身月費入賬", message: ""))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("健身月費退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("健身教練收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("健身津貼"))
        // 裸月費／品牌／瑜伽堂唔係收入。
        for title in ["健身月費", "Pure Yoga", "瑜伽堂"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 月費／退款轉賬成功係外部收支，唔係強轉賬字
        // 眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "健身月費 HKD 480.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "健身月費退款 HKD 480.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 健身收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "健身月費",
            message: "健身月費 HKD 480.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "健身月費退款",
            message: "健身月費退款 HKD 480.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseFitnessEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 品牌月費付款係娛樂支出，商戶抽得到。
            ("Pure Yoga HKD 800.00 已扣賬",
             80000, "Pure Yoga", .entertainment, .expense),
            // 裸品牌簡寫預設支出，唔係轉賬待確認。
            ("Pure Yoga HKD 800.00",
             80000, "Pure Yoga", .entertainment, .expense),
            ("舒適堡 HKD 480.00 已扣賬",
             48000, "舒適堡", .entertainment, .expense),
            // 月費轉賬成功係俾健身中心，唔係自己戶口轉賬。
            ("健身月費 HKD 480.00 轉賬成功",
             48000, "健身月費", .entertainment, .expense),
            ("瑜伽堂 HKD 250.00 已付款",
             25000, "瑜伽堂", .entertainment, .expense),
            ("普拉提堂 HKD 350.00 已扣賬",
             35000, "普拉提堂", .entertainment, .expense),
            ("私人教練費 HKD 600.00 轉賬成功",
             60000, "私人教練費", .entertainment, .expense),
            // 康文署場地租用／游泳池入場係娛樂支出。
            ("康文署羽毛球場 HKD 59.00 已付款",
             5900, "康文署", .entertainment, .expense),
            ("SmartPLAY 網球場 HKD 42.00 已付款",
             4200, "SmartPLAY", .entertainment, .expense),
            ("游泳池入場費 HKD 19.00 已付款",
             1900, "游泳池入場費", .entertainment, .expense),
            // 賽事報名係娛樂支出，唔係推廣參加字眼。
            ("馬拉松報名費 HKD 450.00 已付款",
             45000, "馬拉松報名費", .entertainment, .expense),
            ("渣打馬拉松 HKD 450.00 已付款",
             45000, "渣打馬拉松", .entertainment, .expense),
            ("健身試堂 HKD 100.00 已付款",
             10000, "健身試堂", .entertainment, .expense),
            ("AlipayHK\n付款成功\n商戶：Pure Fitness\n金額：HK$680.00",
             68000, "Pure Fitness", .entertainment, .expense),
            // 會籍／堂費退款係收入，跟返娛樂。
            ("健身月費退款 HKD 480.00 已入賬",
             48000, "健身月費退款", .entertainment, .income),
            ("會籍退款 HKD 1,000.00",
             100000, "會籍退款", .entertainment, .income),
            ("瑜伽退款 HKD 250.00 已入賬",
             25000, "瑜伽退款", .entertainment, .income),
            // 教練收入／健身津貼係收入，唔係教練費支出。
            ("健身教練收入 HKD 8,000.00 已入賬",
             800000, "健身教練收入", .salary, .income),
            ("健身津貼 HKD 500.00 已入賬",
             50000, "健身津貼", .salary, .income),
            // 健身中心收到月費入賬係供應商收入。
            ("健身月費 HKD 480.00 已入賬",
             48000, "健身月費", .entertainment, .income),
            ("健身月費 HKD 480.00 入賬",
             48000, "健身月費", .entertainment, .income),
            // 用品係購物，唔俾瑜伽／健身字眼判娛樂。
            ("瑜伽墊 HKD 199.00 已付款",
             19900, "瑜伽墊", .shopping, .expense),
            ("健身用品店 HKD 299.00 已付款",
             29900, "健身用品", .shopping, .expense),
            // 零售商戶買用品照跟商戶表。
            ("惠康買瑜伽墊 HKD 199.00 已付款",
             19900, "惠康", .supermarket, .expense),
            ("迪卡儂買瑜伽墊 HKD 199.00 已付款",
             19900, "迪卡儂", .shopping, .expense),
            // 兒童游泳班照舊教育，唔當健身娛樂。
            ("游泳班 HKD 800.00 已付款",
             80000, "游泳班", .education, .expense),
            // 健身保險照舊家居保險，唔當健身娛樂。
            ("健身保險 HKD 300.00 已付款",
             30000, "健身保險", .home, .expense),
            // 運動治療醫療、教練課程教育。
            ("運動治療 HKD 500.00 已付款",
             50000, "運動治療", .medical, .expense),
            ("健身教練課程 HKD 12,000.00 已付款",
             1200000, "健身教練課程", .education, .expense),
            // 去健身八達通增值照舊交通轉賬。
            ("去健身八達通增值 HKD 200.00",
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

    // MARK: - 預算／報價／未繳／續會／抽籤／免費試玩／推廣：錢未郁唔入帳

    func testFitnessNoticesAndPromoIgnored() {
        let ignored = [
            // 預算／預計／報價係未俾嘅錢。
            "健身預算 HKD 6,000.00",
            "運動預算 HKD 6,000.00",
            "預計健身費 HKD 6,000.00",
            "健身報價 HKD 12,000.00",
            "會籍報價 HKD 12,000.00",
            // 月費未繳／續會通知錢未郁。
            "健身月費未繳 HKD 480.00",
            "會費未繳 HKD 480.00",
            "續會通知：健身月費 HKD 480.00 請繳付",
            "會籍到期：健身會籍 HKD 480.00",
            // 馬拉松抽籤未付款，唔係報名費支出。
            "馬拉松抽籤 HKD 450.00",
            // 累計健身開支係快照，唔係交易。
            "累計健身開支 HKD 12,000.00",
            // 免費試玩／試堂冇俾錢，唔入帳。
            "健身免費試玩 HKD 480.00",
            "免費試堂 HKD 250.00",
            // 健身付款失敗錢未郁。
            "健身付款失敗：健身月費 HKD 480.00 未能扣賬",
            // 真推廣照忽略，健身字眼唔可以做免死金牌。
            "健身優惠 HKD 5,000.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬月費同健身預算，入帳月費嗰
        // 筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "健身月費 HKD 480.00 已扣賬，健身預算 HKD 6,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 48000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "健身月費")
            XCTAssertEqual(parsed.category, .entertainment)
        }
    }

    // MARK: - CSV 匯入：健身分類預設建議按性質分

    func testCSVFitnessCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,480.00,HKD,480.00,健身,銀行,,,,,,,健身月費
        2026-09-02 12:00,expense,250.00,HKD,250.00,瑜伽,銀行,,,,,,,瑜伽堂
        2026-09-03 12:00,expense,350.00,HKD,350.00,普拉提,銀行,,,,,,,普拉提堂
        2026-09-04 12:00,expense,600.00,HKD,600.00,私人教練,銀行,,,,,,,私人教練費
        2026-09-05 12:00,expense,59.00,HKD,59.00,康文署,銀行,,,,,,,羽毛球場
        2026-09-06 12:00,expense,450.00,HKD,450.00,馬拉松報名,銀行,,,,,,,馬拉松報名費
        2026-09-07 12:00,expense,199.00,HKD,199.00,健身用品,銀行,,,,,,,瑜伽墊
        2026-09-08 12:00,expense,299.00,HKD,299.00,蛋白粉,銀行,,,,,,,蛋白粉
        2026-09-09 12:00,expense,12000.00,HKD,12000.00,健身教練課程,銀行,,,,,,,教練課程
        2026-09-10 12:00,expense,500.00,HKD,500.00,運動治療,銀行,,,,,,,運動治療
        2026-09-11 12:00,income,8000.00,HKD,8000.00,健身教練收入,銀行,,,,,,,教練收入
        2026-09-12 12:00,income,480.00,HKD,480.00,健身月費退款,銀行,,,,,,,月費退款
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 12)
        let expected: [ExpenseCategory] = [
            .entertainment, .entertainment, .entertainment,
            .entertainment, .entertainment, .entertainment,
            .shopping, .shopping, .education, .medical,
            .salary, .entertainment
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「健身」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "健身", icon: "🏋️", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "健身")
    }

    // MARK: - 統計：健身支出、退款收入、教練收入唔計支出

    func testFitnessStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(48000, "健身月費", .expense, .entertainment),
            txn(25000, "瑜伽堂", .expense, .entertainment),
            txn(19900, "瑜伽墊", .expense, .shopping),
            txn(48000, "健身月費退款", .income, .entertainment),
            txn(800000, "健身教練收入", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 848000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 92900)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .entertainment)
        XCTAssertEqual(categories.first?.total, 73000)
    }

    // MARK: - LocalAI：健身開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年健身開支
    /// 6,639（1 月健身年費 4,800＋12 月健身月費 480＋
    /// 瑜伽堂 250＋康文署羽毛球場 59＋馬拉松報名 450＋
    /// 私人教練費 600，待確認／未來日期唔計）；今年健
    /// 身退款 730。迪卡儂用品（購物）同游泳班（教育）
    /// 唔計入健身主題。
    func testLocalAIFitnessTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "健身年費",
                    amountMinor: 480000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 5), merchant: "健身月費",
                    amountMinor: 48000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 6), merchant: "瑜伽堂",
                    amountMinor: 25000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 6), merchant: "康文署羽毛球場",
                    amountMinor: 5900, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 7), merchant: "馬拉松報名",
                    amountMinor: 45000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 7), merchant: "私人教練費",
                    amountMinor: 60000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 8), merchant: "健身月費退款",
                    amountMinor: 48000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 9), merchant: "瑜伽退款",
                    amountMinor: 25000, direction: .income,
                    category: .entertainment),
            seedTxn(date(2026, 12, 10), merchant: "健身月費",
                    amountMinor: 50000, direction: .expense,
                    category: .entertainment, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "健身月費",
                    amountMinor: 50000, direction: .expense,
                    category: .entertainment),
            seedTxn(date(2026, 12, 1), merchant: "迪卡儂",
                    amountMinor: 19900, direction: .expense,
                    category: .shopping),
            seedTxn(date(2026, 12, 1), merchant: "游泳班",
                    amountMinor: 80000, direction: .expense,
                    category: .education),
            seedTxn(date(2026, 12, 1), merchant: "健身教練收入",
                    amountMinor: 800000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年健身開支幾多？")
        XCTAssertTrue(expense.contains("HKD 6,639.00") && expense.contains("6 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月健身開支幾多？").contains("HKD 1,839.00"))
        // 明講種類只計嗰種，唔俾全部健身總額答非所問。
        XCTAssertTrue(answer("今年瑜伽幾多？").contains("HKD 250.00"))
        XCTAssertTrue(answer("今年康文署幾多？").contains("HKD 59.00"))
        XCTAssertTrue(answer("今年馬拉松幾多？").contains("HKD 450.00"))
        XCTAssertTrue(answer("今年健身退款幾多？").contains("HKD 730.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年健身開支幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much gym expenses this year?")
                .contains("HKD 6,639.00"))
    }
}
