import XCTest
@testable import AutoLedgerHK

/// Round51 compile sweep 修 Round50：機構品牌工
/// 資／收入／佣金／獎金同醫護工資俾醫療字眼判
/// 做醫療支出、睇醫生診金藥費補牙回贈同品牌回
/// 贈退回 looksLikeIncome 認唔到、買藥／買香水
/// 明講已付款賺回贈俾回贈詞判做收入、牙醫住院
/// 藥費待繳未清逾期／退款待收／津貼申請中提早
/// 入帳、CSV 回贈退回品牌裸名商用工資建議缺
/// 失、LocalAI 醫療回贈問法俾開支主題搶走、養
/// 和卓健問法認唔到窄主題、裸「卓健」抽唔到商
/// 戶。靜態掃描：括號平衡、suggestedMap 冇重複
/// key、冇重複 test 名。
final class Round51HKMedicalSweepTests: XCTestCase {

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

    // MARK: - 工資／收入／佣金／獎金歸薪金，唔俾醫療搶走

    func testMedicalWagesAndBrandIncome() {
        for merchant in ["養和工資", "養和收入",
                         "養和薪金", "養和佣金",
                         "養和獎金", "卓健工資",
                         "卓健收入", "卓健佣金",
                         "卓健獎金", "醫思工資",
                         "余仁生工資", "位元堂收入",
                         "龍豐工資", "眼鏡88工資",
                         "醫院薪金", "醫院佣金",
                         "診所薪金", "診所佣金",
                         "藥房工資", "藥房薪金",
                         "藥房佣金", "醫療工資",
                         "醫療收入", "醫療薪金",
                         "醫療佣金", "醫生佣金",
                         "護士佣金", "護士工資",
                         "牙醫工資", "牙醫佣金",
                         "中醫師工資", "中醫師收入",
                         "物理治療師工資", "藥劑師工資",
                         "視光師工資", "護理員工資",
                         "營養師工資", "治療師收入",
                         "資生堂佣金", "資生堂獎金",
                         "蘭蔻收入", "蘭蔻佣金",
                         "美容中心佣金", "美甲店薪金",
                         "髮型屋佣金"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .salary, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        // 商用營運開支照舊雜費，唔俾工資修法影響。
        for merchant in ["診所租金", "醫院租金",
                         "藥房租金", "診所人工",
                         "醫院人工", "藥房人工"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .misc, merchant)
        }
        // 診所收到診金入賬照舊醫療，唔變薪金。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "診所", message: "診金已入賬"),
            .medical)
    }

    // MARK: - 回贈／退回複合詞係收入，跟返開支分類

    func testMedicalRebateAndReturnCompounds() {
        let cases: [(String, ExpenseCategory)] = [
            ("睇醫生回贈", .medical),
            ("診金回贈", .medical),
            ("藥費回贈", .medical),
            ("補牙回贈", .medical),
            ("牙醫回贈", .medical),
            ("中醫回贈", .medical),
            ("體檢回贈", .medical),
            ("疫苗回贈", .medical),
            ("養和回贈", .medical),
            ("養和退回", .medical),
            ("卓健回贈", .medical),
            ("卓健退款", .medical),
            ("卓健退回", .medical),
            ("余仁生回贈", .medical),
            ("龍豐回贈", .medical),
            ("推拿退款", .medical),
            ("脊醫退款", .medical),
            ("洗牙退款", .medical),
            ("蘭蔻退回", .beauty),
            ("植村秀回贈", .beauty),
            ("歐萊雅回贈", .beauty),
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
            XCTAssertTrue(BankMessageParser.looksLikeIncome(merchant), merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
    }

    // MARK: - parse() 商戶複合詞抽取＋方向

    func testParseMedicalSweepCompounds() {
        let cases: [(String, Int, String, ExpenseCategory, TransactionDirection)] = [
            ("養和工資 HKD 60,000.00 已入賬",
             6000000, "養和", .salary, .income),
            ("護士工資 HKD 35,000.00 已入賬",
             3500000, "護士工資", .salary, .income),
            ("診金回贈 HKD 30.00 已入賬",
             3000, "診金回贈", .medical, .income),
            ("卓健回贈 HKD 50.00 已入賬",
             5000, "卓健回贈", .medical, .income),
            // 裸品牌名抽到商戶，唔跌做未知商戶。
            ("卓健 HKD 450.00 已扣賬",
             45000, "卓健", .medical, .expense),
            ("醫療補貼 HKD 1,000.00 已入賬",
             100000, "醫療補貼", .salary, .income),
            // 明講已付款賺回贈係買嘢支出，唔係收入。
            ("藥房買感冒藥回贈積分 HKD 68.00 已付款",
             6800, "藥房", .medical, .expense),
            ("Sephora買香水回贈積分 HKD 680.00 已付款",
             68000, "Sephora", .beauty, .expense),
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

    // MARK: - 待繳／未清／逾期／待收／申請中：錢未郁唔入帳

    func testMedicalNoticeGapsIgnored() {
        let ignored = [
            "牙醫待繳 HKD 480.00",
            "牙醫未清 HKD 480.00",
            "牙醫逾期 HKD 480.00",
            "補牙待繳 HKD 800.00",
            "住院待繳 HKD 8,800.00",
            "住院未清 HKD 8,800.00",
            "藥費未清 HKD 126.50",
            "藥費逾期 HKD 126.50",
            "體檢待繳 HKD 1,200.00",
            "中醫待繳 HKD 300.00",
            "門診待繳 HKD 380.00",
            "藥費退款待收 HKD 126.50",
            "牙醫退款待收 HKD 480.00",
            "住院退款待收 HKD 8,800.00",
            "體檢退款待收 HKD 1,200.00",
            "醫療津貼申請中 HKD 1,000.00",
            "待收醫療補貼 HKD 1,000.00",
            "牙醫預算 HKD 2,000.00",
            "體檢預算 HKD 2,000.00",
            "累計牙醫開支 HKD 3,000.00",
            "累計體檢開支 HKD 2,400.00",
        ]
        for message in ignored {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }

    // MARK: - CSV 回贈／退回／品牌／商用／工資分類建議

    func testCSVMedicalSweepSuggestions() {
        let sample = """
        \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-09-01 12:00,income,30.00,HKD,30.00,診金回贈,銀行,,,,,,,診金回贈
        2026-09-02 12:00,income,50.00,HKD,50.00,卓健回贈,銀行,,,,,,,卓健回贈
        2026-09-03 12:00,income,450.00,HKD,450.00,養和退回,銀行,,,,,,,養和退回
        2026-09-04 12:00,expense,8800.00,HKD,8800.00,養和,銀行,,,,,,,養和
        2026-09-05 12:00,expense,68.00,HKD,68.00,余仁生,銀行,,,,,,,余仁生
        2026-09-06 12:00,expense,40000.00,HKD,40000.00,醫院租金,銀行,,,,,,,醫院租金
        2026-09-07 12:00,income,60000.00,HKD,60000.00,養和工資,銀行,,,,,,,養和工資
        2026-09-08 12:00,income,35000.00,HKD,35000.00,護士工資,銀行,,,,,,,護士工資
        """
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 8)
        let expected: [ExpenseCategory] = [
            .medical, .medical, .medical, .medical,
            .medical, .misc, .salary, .salary
        ]
        for (row, category) in zip(rows, expected) {
            let resolved = ChingCSVImporter.resolveCategory(row: row, choices: [:])
            XCTAssertEqual(resolved.category, category, row.categoryName)
            XCTAssertEqual(resolved.customName, "", row.categoryName)
        }
    }

    // MARK: - LocalAI 回贈／養和問法唔俾開支主題搶走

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

    func testLocalAIMedicalSweepRouting() {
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
        func txn(_ merchant: String, _ amountMinor: Int,
                 _ direction: TransactionDirection,
                 _ category: ExpenseCategory) -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 5), amountMinor: amountMinor,
                currencyCode: "HKD", direction: direction,
                merchant: merchant, category: category,
                fingerprint: UUID().uuidString, source: .manual,
                status: .confirmed, accountName: "銀行", note: "")
        }
        let transactions = [
            txn("養和醫院", 88000, .expense, .medical),
            txn("卓健", 45000, .expense, .medical),
            txn("診金", 38000, .expense, .medical),
            txn("醫療回贈", 5000, .income, .medical),
            txn("診金回贈", 3000, .income, .medical),
            txn("睇醫生回贈", 2000, .income, .medical),
            txn("卓健回贈", 1000, .income, .medical),
            txn("養和工資", 6000000, .income, .salary),
            txn("太興", 6800, .expense, .dining),
        ]
        let now = date(2026, 12, 13)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 醫療退款主題總額 50＋30＋20＋10＝110，唔
        // 係開支。
        XCTAssertTrue(answer("今年醫療回贈幾多？").contains("HKD 110.00"),
                      "實際：\(answer("今年醫療回贈幾多？"))")
        XCTAssertTrue(answer("今年診金回贈幾多？").contains("HKD 110.00"),
                      "實際：\(answer("今年診金回贈幾多？"))")
        // 養和問法認到品牌窄主題：養和 880＋卓健
        // 450，唔包診金 380。
        XCTAssertTrue(answer("今年養和幾多？").contains("HKD 1,330.00"),
                      "實際：\(answer("今年養和幾多？"))")
        // 養和工資問法唔俾醫療開支主題搶走答
        // 1,330。
        XCTAssertFalse(answer("今年養和工資幾多？").contains("HKD 1,330.00"),
                       "實際：\(answer("今年養和工資幾多？"))")
    }
}
