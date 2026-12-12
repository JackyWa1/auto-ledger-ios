import XCTest
@testable import AutoLedgerHK

/// Round49：香港美容（Sephora 資生堂雅詩蘭黛蘭
/// 蔻植村秀歐萊雅美妝品牌、美容院美容療程
/// facial、剪髮洗剪吹染髮電髮焗油髮型屋髮廊、
/// 美甲修甲 gel 甲種睫毛紋眉霧眉、脫毛激光脫
/// 毛、化妝美妝護膚化妝品香水精華面膜、纖體瘦
/// 身水療足浴、醫美微整形肉毒桿菌皮秒激光水光
/// 針、紋身穿耳、美容套票預付套票、美容剪髮療
/// 程退款回贈、美容院髮廊租金人工、美容津貼美
/// 容師髮型師化妝師薪金）。分類按性質分，唔開
/// 新分類——美容院髮廊美甲 facial 脫毛醫美化
/// 妝品美容、美容院髮廊租金人工雜費、美容津貼
/// 美容師薪金薪金、退款回贈跟返開支分類；莎莎
/// 卓悅卡萊美屈臣氏萬寧 Chanel Dior 裸名照舊
/// 購物、寵物美容雜費、汽車美容交通、新娘化妝
/// 社交、遺體化妝社交、美容課程教育、洗頭水沐
/// 浴露超市、曼谷按摩其他、針灸皮膚科醫療。以
/// 前剪髮／染髮／美容療程／種睫毛／紋眉／激光
/// 脫毛／Sephora／資生堂／美容退款／美容津貼
/// 全 repo 零命中（裸剪髮 facial Sephora 未知
/// 商戶＋其他＋轉賬待確認）、裸美容退款未知商
/// 戶、剪髮轉賬成功變自己戶口轉賬、美容預算免
/// 費 facial 套票未付款提早入帳雙重計算、美容
/// 剪髮 facial 問法 LocalAI 認唔到。
final class Round49HKBeautyTests: XCTestCase {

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

    // MARK: - 美容品牌服務美容、營運雜費、津貼薪金

    func testBeautyCategoriesByNature() {
        assertCategories([
            // 美妝品牌：美容。
            ("Sephora", .beauty),
            ("資生堂", .beauty),
            ("Shiseido", .beauty),
            ("SK-II", .beauty),
            ("雅詩蘭黛", .beauty),
            ("蘭蔻", .beauty),
            ("植村秀", .beauty),
            ("歐萊雅", .beauty),
            ("妮維雅", .beauty),
            ("Olay", .beauty),
            ("曼秀雷敦", .beauty),
            ("Innisfree", .beauty),
            ("Laneige", .beauty),
            ("雪花秀", .beauty),
            ("契爾氏", .beauty),
            ("嬌韻詩", .beauty),
            ("倩碧", .beauty),
            ("NARS", .beauty),
            ("3CE", .beauty),
            ("Canmake", .beauty),
            ("Dior Beauty", .beauty),
            ("Chanel Beauty", .beauty),
            ("MAC Cosmetics", .beauty),
            // 開支泛稱／服務：美容。
            ("美容", .beauty),
            ("美容開支", .beauty),
            ("美容院", .beauty),
            ("美容療程", .beauty),
            ("美容套票", .beauty),
            ("預付套票", .beauty),
            ("facial", .beauty),
            ("做facial", .beauty),
            ("面部護理", .beauty),
            ("剪髮", .beauty),
            ("洗剪吹", .beauty),
            ("染髮", .beauty),
            ("電髮", .beauty),
            ("焗油", .beauty),
            ("髮型屋", .beauty),
            ("髮廊", .beauty),
            ("理髮店", .beauty),
            ("美甲", .beauty),
            ("修甲", .beauty),
            ("gel甲", .beauty),
            ("種睫毛", .beauty),
            ("美睫", .beauty),
            ("紋眉", .beauty),
            ("霧眉", .beauty),
            ("脫毛", .beauty),
            ("激光脫毛", .beauty),
            ("化妝", .beauty),
            ("美妝", .beauty),
            ("護膚", .beauty),
            ("化妝品", .beauty),
            ("護膚品", .beauty),
            ("香水", .beauty),
            ("精華", .beauty),
            ("精華液", .beauty),
            ("面膜", .beauty),
            ("口紅", .beauty),
            ("粉底", .beauty),
            ("防曬", .beauty),
            ("卸妝", .beauty),
            ("潔面", .beauty),
            ("纖體", .beauty),
            ("瘦身", .beauty),
            ("水療", .beauty),
            ("足浴", .beauty),
            ("醫美", .beauty),
            ("醫學美容", .beauty),
            ("微整形", .beauty),
            ("肉毒桿菌", .beauty),
            ("皮秒激光", .beauty),
            ("水光針", .beauty),
            ("植髮", .beauty),
            ("紋身", .beauty),
            ("穿耳", .beauty),
            ("beauty", .beauty),
            ("haircut", .beauty),
            ("manicure", .beauty),
            // 美容場所營運開支雜費。
            ("美容院租金", .misc),
            ("髮廊租金", .misc),
            ("美甲店租金", .misc),
            ("美容院人工", .misc),
            ("髮廊人工", .misc),
            ("美容牌照", .misc),
            // 退款／回贈跟返開支分類。
            ("美容退款", .beauty),
            ("剪髮退款", .beauty),
            ("facial退款", .beauty),
            ("美容療程退款", .beauty),
            ("脫毛退款", .beauty),
            ("美甲退款", .beauty),
            ("化妝品退款", .beauty),
            ("香水退款", .beauty),
            ("Sephora退款", .beauty),
            ("美容回贈", .beauty),
            ("剪髮退回", .beauty),
            // 津貼／員工薪金係收入，歸薪金唔歸美容。
            ("美容津貼", .salary),
            ("美容師薪金", .salary),
            ("髮型師薪金", .salary),
            ("化妝師薪金", .salary),
            ("美甲師薪金", .salary),
            ("美容師工資", .salary),
            ("美容院工資", .salary),
            ("美容師收入", .salary),
            ("化妝師佣金", .salary),
            ("美容補貼", .salary),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 莎莎卓悅卡萊美屈臣氏萬寧裸名購物、
            // Chanel Dior 裸名購物、寵物美容雜費、汽
            // 車美容交通、新娘化妝社交、遺體化妝社
            // 交、美容課程化妝班教育、洗頭水沐浴露超
            // 市、曼谷按摩其他、針灸皮膚科醫療、校服
            // 教育、信用卡還款，全部唔俾美容搶走。
            ("莎莎", .shopping),
            ("卓悅", .shopping),
            ("卡萊美", .shopping),
            ("屈臣氏", .shopping),
            ("萬寧", .shopping),
            ("Chanel", .shopping),
            ("Dior", .shopping),
            ("寵物美容", .misc),
            ("汽車美容", .transport),
            ("新娘化妝", .social),
            ("遺體化妝費", .social),
            ("美容課程", .education),
            ("化妝班", .education),
            ("洗頭水", .supermarket),
            ("沐浴露", .supermarket),
            ("曼谷按摩", .other),
            ("針灸", .medical),
            ("皮膚科", .medical),
            ("校服", .education),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買面膜照歸超市、莎
        // 莎買精華按性質歸美容、莎莎買手袋按性質歸
        // 服飾、Sephora 買手袋按性質歸服飾。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康",
                message: "惠康買面膜 HKD 99.00 已付款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "莎莎",
                message: "莎莎買精華 HKD 380.00 已付款"),
            .beauty)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "莎莎",
                message: "莎莎買手袋 HKD 1,299.00 已付款"),
            .clothing)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "Sephora",
                message: "Sephora買手袋 HKD 1,299.00 已付款"),
            .clothing)
        // 美容退款跟返開支分類美容，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "美容退款",
                message: "美容退款 HKD 680.00 已入賬"),
            .beauty)
        // 美容院收到美容入賬係供應商收入，分類照歸
        // 美容，唔俾入賬字眼變薪金。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "美容", message: "美容 HKD 680.00 已入賬"),
            .beauty)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("剪髮 HKD 220.00 已扣賬", .beauty),
            ("facial HKD 680.00 已付款", .beauty),
            ("Sephora HKD 680.00 已扣賬", .beauty),
            ("激光脫毛 HKD 1,200.00 已付款", .beauty),
            ("美容退款 HKD 680.00 已入賬", .beauty),
            ("美容津貼 HKD 500.00 已入賬", .salary),
            ("莎莎買精華 HKD 380.00 已付款", .beauty),
            ("美容院租金 HKD 30,000.00 已付款", .misc),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        for merchant in ["剪髮", "facial", "Sephora", "美容療程"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["美容退款", "美容津貼",
                         "陳大文", "美容師薪金"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        // 供應商收入守衛：美容已入賬／存入／到帳／
        // 轉入唔係支出商戶，捷徑 fallback 唔可以當
        // 支出。
        for suffix in ["已入賬", "入賬", "存入", "到帳", "轉入"] {
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: "美容" + suffix, message: ""), suffix)
            XCTAssertTrue(
                BankMessageParser.looksLikeIncome("美容" + suffix), suffix)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("美容退款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("美容津貼"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("美容師薪金"))
        for title in ["剪髮", "facial", "Sephora"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 剪髮／美容退款轉賬成功係外部收支，唔係強
        // 轉賬字眼；信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "剪髮 HKD 220.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "美容退款 HKD 680.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "剪髮",
            message: "剪髮 HKD 220.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "美容退款",
            message: "美容退款 HKD 680.00 轉賬成功"))
    }

    // MARK: - parse() 端到端

    func testParseBeautyEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("剪髮 HKD 220.00 已扣賬",
             22000, "剪髮", .beauty, .expense),
            // 裸 facial 簡寫預設支出，唔係轉賬待確認。
            ("facial HKD 680.00",
             68000, "facial", .beauty, .expense),
            ("美容療程 HKD 1,280.00 已付款",
             128000, "美容療程", .beauty, .expense),
            ("Sephora HKD 680.00 已扣賬",
             68000, "Sephora", .beauty, .expense),
            ("資生堂 HKD 880.00 已付款",
             88000, "資生堂", .beauty, .expense),
            ("染髮 HKD 580.00",
             58000, "染髮", .beauty, .expense),
            ("美甲 HKD 380.00 已付款",
             38000, "美甲", .beauty, .expense),
            ("激光脫毛 HKD 1,200.00 已扣賬",
             120000, "激光脫毛", .beauty, .expense),
            ("種睫毛 HKD 480.00 已付款",
             48000, "種睫毛", .beauty, .expense),
            ("紋眉 HKD 2,800.00 已付款",
             280000, "紋眉", .beauty, .expense),
            ("醫美 HKD 3,800.00 已扣賬",
             380000, "醫美", .beauty, .expense),
            ("美容套票 HKD 5,000.00 已付款",
             500000, "美容套票", .beauty, .expense),
            // 剪髮轉賬成功係俾髮廊，唔係自己戶口轉賬。
            ("剪髮 HKD 220.00 轉賬成功",
             22000, "剪髮", .beauty, .expense),
            // 會員登記簡寫入面嘅「登記」唔係推廣。
            ("美容院會員登記 HKD 500.00",
             50000, "美容院", .beauty, .expense),
            ("AlipayHK\n付款成功\n商戶：美容院\n金額：HK$680.00",
             68000, "美容院", .beauty, .expense),
            // 莎莎買精華按性質歸美容，商戶照抽莎莎。
            ("莎莎買精華 HKD 380.00 已付款",
             38000, "莎莎", .beauty, .expense),
            ("化妝品 HKD 680.00 已付款",
             68000, "化妝品", .beauty, .expense),
            // 美容／剪髮／facial 退款同回贈係收入，跟
            // 返開支分類。
            ("美容退款 HKD 680.00 已入賬",
             68000, "美容退款", .beauty, .income),
            ("剪髮退款 HKD 220.00",
             22000, "剪髮退款", .beauty, .income),
            ("facial退款 HKD 680.00 已入賬",
             68000, "facial退款", .beauty, .income),
            ("美容回贈 HKD 50.00 已入賬",
             5000, "美容回贈", .beauty, .income),
            // 美容津貼／美容師薪金係收入，唔係美容支
            // 出。
            ("美容津貼 HKD 500.00 已入賬",
             50000, "美容津貼", .salary, .income),
            ("美容師薪金 HKD 18,000.00 已入賬",
             1800000, "美容師薪金", .salary, .income),
            // 美容院收到美容入賬／存入係供應商收入。
            ("美容 HKD 680.00 已入賬",
             68000, "美容", .beauty, .income),
            ("美容療程 HKD 1,280.00 存入",
             128000, "美容療程", .beauty, .income),
            // 美容場所營運雜費。
            ("美容院租金 HKD 30,000.00 已付款",
             3000000, "美容院租金", .misc, .expense),
            ("髮廊租金 HKD 25,000.00 已付款",
             2500000, "髮廊租金", .misc, .expense),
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

    // MARK: - 預算／免費 facial／套票未付款：錢未郁唔入帳

    func testBeautyNoticesAndPromoIgnored() {
        let ignored = [
            "美容預算 HKD 2,000.00",
            "剪髮預算 HKD 500.00",
            "預計美容開支 HKD 2,000.00",
            "累計美容開支 HKD 8,000.00",
            "免費facial HKD 680.00",
            "美容積分 HKD 50.00",
            "套票未付款 HKD 5,000.00",
            "未付款套票 HKD 5,000.00",
            "待收美容退款 HKD 680.00",
            "美容退款申請中 HKD 680.00",
            "美容津貼待領 HKD 500.00",
            "剪髮待繳 HKD 220.00",
            "美容未清 HKD 680.00",
            "剪髮付款失敗：剪髮 HKD 220.00 未能扣賬",
            // 真推廣照忽略，美容字眼唔可以做免死金牌。
            "美容院優惠 HKD 680.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫已扣賬剪髮同美容預算，入帳剪髮
        // 嗰筆，唔揀預算爆數。
        switch BankMessageParser.parse(
            "剪髮 HKD 220.00 已扣賬，美容預算 HKD 2,000.00") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 22000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.merchant, "剪髮")
            XCTAssertEqual(parsed.category, .beauty)
        }
    }

    // MARK: - CSV 匯入：美容分類預設建議按性質分

    func testCSVBeautyCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,expense,220.00,HKD,220.00,剪髮,銀行,,,,,,,剪髮
        2026-09-02 12:00,expense,680.00,HKD,680.00,facial,銀行,,,,,,,facial
        2026-09-03 12:00,expense,680.00,HKD,680.00,Sephora,銀行,,,,,,,Sephora
        2026-09-04 12:00,expense,1200.00,HKD,1200.00,激光脫毛,銀行,,,,,,,激光脫毛
        2026-09-05 12:00,expense,3800.00,HKD,3800.00,醫美,銀行,,,,,,,醫美
        2026-09-06 12:00,income,680.00,HKD,680.00,美容退款,銀行,,,,,,,美容退款
        2026-09-07 12:00,expense,30000.00,HKD,30000.00,美容院租金,銀行,,,,,,,美容院租金
        2026-09-08 12:00,income,500.00,HKD,500.00,美容津貼,銀行,,,,,,,美容津貼
        2026-09-09 12:00,income,18000.00,HKD,18000.00,美容師薪金,銀行,,,,,,,美容師薪金
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 9)
        let expected: [ExpenseCategory] = [
            .beauty, .beauty, .beauty, .beauty,
            .beauty, .beauty, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「剪髮」分類：照用自訂，唔俾建
        // 議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "剪髮", icon: "💇", colorHex: "#0099FF")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[0], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "剪髮")
    }

    // MARK: - 統計：美容支出、退款收入、津貼唔計支出

    func testBeautyStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(22000, "剪髮", .expense, .beauty),
            txn(68000, "facial", .expense, .beauty),
            txn(6800, "太興", .expense, .dining),
            txn(22000, "剪髮退款", .income, .beauty),
            txn(50000, "美容津貼", .income, .salary),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 72000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 96800)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .beauty)
        XCTAssertEqual(categories.first?.total, 90000)
    }

    // MARK: - LocalAI：美容開支／退款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年美容開支
    /// 2,780（1 月剪髮 100＋12 月美容 200＋剪髮
    /// 220＋facial 680＋美甲 380＋激光脫毛 1,200，
    /// 待確認／未來日期唔計）；今年美容退款 80。太
    /// 興餐飲同美容津貼（薪金）唔計入美容主題。
    func testLocalAIBeautyTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "剪髮",
                    amountMinor: 10000, direction: .expense,
                    category: .beauty),
            seedTxn(date(2026, 12, 5), merchant: "美容",
                    amountMinor: 20000, direction: .expense,
                    category: .beauty, note: "美容院美容"),
            seedTxn(date(2026, 12, 6), merchant: "剪髮",
                    amountMinor: 22000, direction: .expense,
                    category: .beauty),
            seedTxn(date(2026, 12, 7), merchant: "facial",
                    amountMinor: 68000, direction: .expense,
                    category: .beauty),
            seedTxn(date(2026, 12, 8), merchant: "美甲",
                    amountMinor: 38000, direction: .expense,
                    category: .beauty),
            seedTxn(date(2026, 12, 9), merchant: "激光脫毛",
                    amountMinor: 120000, direction: .expense,
                    category: .beauty),
            seedTxn(date(2026, 12, 10), merchant: "美容退款",
                    amountMinor: 5000, direction: .income,
                    category: .beauty),
            seedTxn(date(2026, 12, 11), merchant: "剪髮退款",
                    amountMinor: 3000, direction: .income,
                    category: .beauty),
            seedTxn(date(2026, 12, 12), merchant: "美容院",
                    amountMinor: 50000, direction: .expense,
                    category: .beauty, status: .pending),
            seedTxn(date(2027, 1, 5), merchant: "美容院",
                    amountMinor: 50000, direction: .expense,
                    category: .beauty),
            seedTxn(date(2026, 12, 1), merchant: "太興",
                    amountMinor: 6800, direction: .expense,
                    category: .dining),
            seedTxn(date(2026, 12, 1), merchant: "美容津貼",
                    amountMinor: 100000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let expense = answer("今年美容開支幾多？")
        XCTAssertTrue(expense.contains("HKD 2,780.00") && expense.contains("6 筆"),
                      "實際：\(expense)")
        XCTAssertTrue(answer("今個月美容使咗幾多？").contains("HKD 2,680.00"))
        // 明講種類只計嗰種，唔俾全部美容總額答非所
        // 問。facial 窄關鍵字包美容院備註嗰筆 200，
        // 合共 880。
        XCTAssertTrue(answer("今年剪髮幾多？").contains("HKD 320.00"))
        XCTAssertTrue(answer("今年facial幾多？").contains("HKD 880.00"))
        XCTAssertTrue(answer("今年美甲幾多？").contains("HKD 380.00"))
        XCTAssertTrue(answer("今年脫毛幾多？").contains("HKD 1,200.00"))
        XCTAssertTrue(answer("今年美容退款幾多？").contains("HKD 80.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年美容幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much beauty expense this year?")
                .contains("HKD 2,780.00"))
    }
}
