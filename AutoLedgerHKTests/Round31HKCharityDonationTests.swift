import XCTest
@testable import AutoLedgerHK

/// Round31：香港慈善捐款（公益金／紅十字會／樂施會／
/// 宣明會月捐、助養兒童、賣旗、賑災、步行籌款、慈善
/// 晚宴義賣、可扣稅捐款、收到捐款／籌款收入）。分類
/// 慣例：唔開新分類，捐款支出／收到捐款收入一律歸
/// 雜費（跟種子慈善捐款／CSV 慣例）；機構醫院／學校／
/// 安老院／二手店按性質分醫療／教育／購物。以前嘅
/// 缺口：機構名全 repo 零命中跌做其他＋未知商戶、裸
/// 機構名變轉賬待確認、捐款轉賬成功判自己戶口轉賬、
/// 籌款目標／勸捐／累計捐款／收據提早入帳雙重計算。
final class Round31HKCharityDonationTests: XCTestCase {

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

    // MARK: - 慈善收支歸雜費

    func testCharityMerchantsMisc() {
        assertCategories([
            ("公益金", .misc), ("香港紅十字會", .misc),
            ("樂施會", .misc), ("世界宣明會", .misc),
            ("無國界醫生", .misc), ("救世軍", .misc),
            ("保良局", .misc), ("東華三院", .misc),
            ("仁愛堂", .misc), ("奧比斯", .misc),
            ("綠色和平", .misc), ("惜食堂", .misc),
            ("慈善捐款", .misc), ("月捐", .misc),
            ("捐款", .misc), ("助養兒童", .misc),
            ("賣旗捐款", .misc), ("賑災捐款", .misc),
            ("可扣稅捐款", .misc), ("步行籌款", .misc),
            ("慈善晚宴", .misc), ("慈善義賣", .misc),
            ("收到捐款", .misc), ("籌款收入", .misc),
            ("Oxfam", .misc), ("World Vision", .misc),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testPrecedenceAndNegatives() {
        assertCategories([
            // 機構醫院／學校／安老院／二手店按性質分，
            // 唔俾機構名搶做捐款。
            ("明愛醫院", .medical), ("東華三院安老院", .medical),
            ("保良局幼稚園學費", .education),
            ("救世軍二手店", .shopping),
            // 惠康／誠品照舊、帛金照舊社交、緊急基金捐款
            // 照舊雜費（Round29）、信用卡還款照舊其他。
            ("惠康", .supermarket), ("誠品書店", .education),
            ("帛金", .social), ("緊急基金捐款", .misc),
            ("信用卡還款", .other),
        ])
        // 商戶名優先過全文：惠康買嘢順便提捐款照歸超市、
        // 誠品買慈善書照歸教育（跟 Round18–30 慣例）。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "惠康", message: "買嘢 HKD 200.00 已付款，商戶：惠康，順便提捐款"),
            .supermarket)
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "誠品書店", message: "慈善書 HKD 180.00 已付款，商戶：誠品書店"),
            .education)
        // 明確捐款字眼贏機構性質：東華三院安老院捐款係捐款。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "東華三院", message: "東華三院安老院捐款 HKD 1,000.00 已扣賬"),
            .misc)
        // 捐款顧問費收入係自由工作收入，唔係捐款支出。
        XCTAssertEqual(
            BankMessageParser.category(
                merchant: "捐款顧問費收入",
                message: "捐款顧問費收入 HKD 8,000.00 已入賬"),
            .salary)
    }

    // MARK: - 未知商戶靠全文分類

    func testUnknownMerchantFullTextFallback() {
        let cases: [(String, ExpenseCategory)] = [
            ("公益金月捐 HKD 200.00 已扣賬", .misc),
            ("助養兒童 HKD 270.00 已扣賬", .misc),
            ("可扣稅捐款 HKD 10,000.00 已扣賬", .misc),
            ("收到捐款 HKD 5,000.00 已入賬", .misc),
            ("明愛醫院醫療費 HKD 800.00 已付款", .medical),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: "未知商戶", message: message),
                expected, message)
        }
    }

    // MARK: - 已知消費商戶／收入／轉賬判斷（捷徑 fallback 共用）

    func testKnownExpenseMerchantsIncomeAndTransferWording() {
        // 捐款／機構商戶係支出商戶；收到捐款唔係。
        for merchant in ["公益金", "樂施會", "慈善捐款",
                         "月捐", "助養兒童"] {
            XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        for merchant in ["收到捐款", "籌款收入", "陳大文"] {
            XCTAssertFalse(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("收到捐款"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("籌款收入"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("捐款退款"))
        // 裸捐款／月捐／機構名唔係收入，捷徑 fallback
        // 唔可以當收入。
        for title in ["慈善捐款", "公益金月捐", "助養兒童",
                      "可扣稅捐款"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        // 捐款轉賬成功係俾外人嘅錢，唔係強轉賬字眼；
        // 信用卡還款照舊係。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "慈善捐款 HKD 500.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "公益金月捐 HKD 200.00 轉賬成功"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "信用卡還款 HKD 5,000.00"))
        // 慈善收支唔填轉賬目的地。
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "慈善捐款",
            message: "慈善捐款 HKD 500.00 轉賬成功"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "收到捐款",
            message: "收到捐款 HKD 5,000.00 已入賬"))
    }

    // MARK: - parse() 端到端

    func testParseCharityEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            // 月捐扣賬係雜費支出，機構名抽得到商戶。
            ("公益金月捐 HKD 200.00 已扣賬",
             20000, "公益金", .misc, .expense),
            // 裸機構名簡寫預設捐款支出，唔係轉賬待確認。
            ("樂施會 HKD 300.00",
             30000, "樂施會", .misc, .expense),
            // 捐款轉賬成功係支出，唔係自己戶口轉賬。
            ("慈善捐款 HKD 500.00 轉賬成功",
             50000, "慈善捐款", .misc, .expense),
            ("捐款 HKD 100.00",
             10000, "捐款", .misc, .expense),
            ("世界宣明會助養兒童 HKD 270.00 已扣賬",
             27000, "世界宣明會", .misc, .expense),
            ("賣旗捐款 HKD 50.00 已付款",
             5000, "賣旗捐款", .misc, .expense),
            // 可扣稅捐款係捐款支出，唔係交稅。
            ("可扣稅捐款 HKD 10,000.00 已扣賬",
             1000000, "可扣稅捐款", .misc, .expense),
            // 明細本月／累計揀本月捐款，唔揀累計總額。
            ("捐款明細：本月捐款 HKD 200.00 已扣賬，累計捐款 HKD 5,000.00",
             20000, "捐款", .misc, .expense),
            // 機構多謝收妥確認係已俾嘅錢，唔係收入。
            ("多謝捐款 HKD 500.00，商戶：香港紅十字會，已收妥",
             50000, "香港紅十字會", .misc, .expense),
            // 收到捐款／籌款收入係收入，跟返雜費分類。
            ("收到捐款 HKD 5,000.00 已入賬",
             500000, "收到捐款", .misc, .income),
            ("籌款收入 HKD 20,000.00 已入賬",
             2000000, "籌款收入", .misc, .income),
            // 捐款退款係收入。
            ("捐款退款 HKD 200.00 已入賬",
             20000, "捐款退款", .misc, .income),
            ("Charity donation HKD 500.00 debited, merchant: Oxfam",
             50000, "Oxfam", .misc, .expense),
            // 機構醫院／學校按性質分，唔俾慈善判斷吞咗。
            ("明愛醫院 HKD 800.00 已付款",
             80000, "明愛醫院", .medical, .expense),
            ("保良局幼稚園學費 HKD 3,000.00 已繳付",
             300000, "保良局幼稚園", .education, .expense),
            // 緊急基金捐款照舊 Round29 雜費支出。
            ("緊急基金捐款 HKD 500.00 轉賬成功",
             50000, "緊急基金捐款", .misc, .expense),
            // 零售商戶優先：惠康買嘢順便提捐款照歸超市支出。
            ("買嘢 HKD 200.00 已付款，商戶：惠康，順便提捐款",
             20000, "惠康", .supermarket, .expense),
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

    // MARK: - 目標／勸捐／累計／收據／配對／推廣：錢未郁唔入帳

    func testCharityNoticesAndPromoIgnored() {
        let ignored = [
            // 籌款目標／勸捐呼籲係未捐嘅錢。
            "籌款目標 HKD 1,000,000.00",
            "公益金呼籲捐款 HKD 100.00，請捐款支持",
            // 累計捐款快照唔係交易。
            "累計捐款 HKD 5,000.00",
            // 捐款收據係已入過帳嘅證明，唔好重複入。
            "捐款收據 HKD 500.00 已發出",
            // 配對捐款係僱主／機構嘅錢，唔係自己支出。
            "配對捐款 HKD 500.00 已確認",
            // 設立月捐登記首期未扣，唔提早入帳。
            "設立月捐 HKD 200.00，每月自動轉賬",
            // 物資捐贈估值唔係現金交易。
            "捐贈物資價值 HKD 1,000.00",
            // 扣稅上限係稅務資訊，唔係捐款。
            "捐款扣稅上限 HKD 100,000.00",
            // 月捐扣款失敗錢未郁。
            "月捐失敗：公益金 HKD 200.00 未能扣賬",
            // 真推廣照忽略，慈善字眼唔可以做免死金牌。
            "公益金優惠 HKD 100.00，立即參加，條款及細則適用",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
        // 明細同時寫目標同已扣賬本月捐款，入帳本月嗰筆。
        switch BankMessageParser.parse(
            "籌款目標 HKD 1,000,000.00，本月捐款 HKD 200.00 已扣賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 20000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .misc)
        }
        // 設立月捐後首期真扣賬照入，唔俾登記判斷吞咗。
        switch BankMessageParser.parse(
            "設立月捐後首期公益金月捐 HKD 200.00 已扣賬") {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）")
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, 20000)
            XCTAssertEqual(parsed.direction, .expense)
            XCTAssertEqual(parsed.category, .misc)
        }
    }

    // MARK: - CSV 匯入：慈善分類預設建議雜費

    func testCSVCharityCategorySuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-01 12:00,expense,200.00,HKD,200.00,捐款,銀行,,,,,,,公益金月捐
        2026-12-02 12:00,expense,300.00,HKD,300.00,月捐,信用卡,,,,,,,樂施會
        2026-12-03 12:00,expense,270.00,HKD,270.00,助養兒童,銀行,,,,,,,助養兒童
        2026-12-04 12:00,expense,10000.00,HKD,10000.00,可扣稅捐款,銀行,,,,,,,可扣稅捐款
        2026-12-05 12:00,expense,500.00,HKD,500.00,慈善,銀行,,,,,,,慈善捐款
        2026-12-06 12:00,income,5000.00,HKD,5000.00,籌款,銀行,,,,,,,收到捐款
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        for row in rows {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, .misc, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
        // 用戶已有自訂「慈善」分類：照用自訂，唔俾建議蓋過。
        FeatureStore.customCategories = [
            CustomCategory(name: "慈善", icon: "❤️", colorHex: "#748695")
        ]
        let custom = ChingCSVImporter.resolveCategory(row: rows[4], choices: [:])
        XCTAssertEqual(custom.category, .other)
        XCTAssertEqual(custom.customName, "慈善")
    }

    // MARK: - 統計：捐款支出、收到捐款收入、轉賬唔計

    func testCharityStats() {
        func txn(_ amountMinor: Int, _ merchant: String,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(amountMinor: amountMinor, currencyCode: "HKD",
                              direction: direction, merchant: merchant,
                              category: category, fingerprint: UUID().uuidString,
                              source: .manual)
        }
        let txns = [
            txn(20000, "公益金", .expense, .misc),
            txn(27000, "助養兒童", .expense, .misc),
            txn(500000, "收到捐款", .income, .misc),
            txn(100000, "慈善基金轉賬", .transfer, .misc),
        ]
        XCTAssertEqual(LedgerStats.total(txns, direction: .income), 500000)
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 47000)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.category, .misc)
        XCTAssertEqual(categories.first?.total, 47000)
    }

    // MARK: - LocalAI：捐款／收到捐款主題總額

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

    /// 合成帳本（「今日」2026-12-13）：今年捐款 770
    /// （1 月公益金 200＋12 月樂施會 300＋助養兒童 270，
    /// 待確認／未來日期／收到捐款唔計）；收到捐款 5,000。
    /// 正職薪金唔計入。
    func testLocalAICharityTopicTotals() {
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
            seedTxn(date(2026, 1, 10), merchant: "公益金月捐",
                    amountMinor: 20000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 5), merchant: "樂施會捐款",
                    amountMinor: 30000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 6), merchant: "助養兒童",
                    amountMinor: 27000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 10), merchant: "慈善捐款",
                    amountMinor: 50000, direction: .expense,
                    category: .misc, status: .pending),
            seedTxn(date(2026, 12, 20), merchant: "慈善捐款",
                    amountMinor: 50000, direction: .expense,
                    category: .misc),
            seedTxn(date(2026, 12, 7), merchant: "收到捐款",
                    amountMinor: 500000, direction: .income,
                    category: .misc),
            seedTxn(date(2026, 12, 1), merchant: "薪金",
                    amountMinor: 3000000, direction: .income,
                    category: .salary),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        let donations = answer("今年捐款幾多？")
        XCTAssertTrue(donations.contains("HKD 770.00") && donations.contains("3 筆"),
                      "實際：\(donations)")
        XCTAssertTrue(answer("今個月捐款幾多？").contains("HKD 570.00"))
        XCTAssertTrue(answer("今年收到捐款幾多？").contains("HKD 5,000.00"))
        // 可扣稅捐款問法答捐款總額，唔俾稅務主題搶走。
        XCTAssertTrue(answer("今年可扣稅捐款幾多？").contains("HKD 770.00"))
        XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: "今年捐款幾多？"))
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(
            answer("How much charity donations this year?")
                .contains("HKD 770.00"))
    }
}
