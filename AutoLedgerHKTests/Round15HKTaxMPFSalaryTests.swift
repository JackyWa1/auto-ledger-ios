import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round15：香港稅務／強積金／薪金場景（全部合成訊息，唔含個人資料）。
///
/// 修咗嘅缺口（每項有對應回歸）：
/// - 薪金用詞得「薪金／出糧／salary」：月薪／工資／PAYROLL／花紅／
///   雙糧／佣金／津貼入賬跌「其他」，淨係「出糧 HKD …」變轉賬，
///   捷徑金額 fallback title 係「月薪／花紅」更會當支出。
/// - 糧單三個金額（底薪／扣除強積金／實收）揀錯扣除額或者底薪，
///   唔係實收淨額。
/// - 繳稅／供款／薪金入賬「失敗」唔喺失敗表，照入帳；
///   「請於…前繳付」嘅稅單／管理費未俾就當支出；
///   「薪金將於月底存入」未到就當收入。
/// - 強積金受託人（宏利／積金易…）冇商戶標籤抽唔到商戶，筆筆待確認；
///   地租跌「其他」唔係家居水電。
/// - LocalAI 答唔到「今年交咗幾多稅／強積金供款幾多／今年薪金幾多」，
///   跌入今個月總支出；月薪問法答非所問。
/// - Ching CSV「工資」分類要逐個問、「稅務／強積金」預設對應去「購物」；
///   銀行月結單 PAYROLL／TRANSPORT ALLOWANCE 分類跌「其他／交通」。
final class Round15HKTaxMPFSalaryTests: XCTestCase {

    private struct Case {
        let message: String
        let amountMinor: Int
        let direction: TransactionDirection
        var merchant: String? = nil
        var category: ExpenseCategory? = nil
        var needsReview: Bool? = nil
    }

    private func check(_ cases: [Case], file: StaticString = #filePath, line: UInt = #line) {
        for testCase in cases {
            switch BankMessageParser.parse(testCase.message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(testCase.message)", file: file, line: line)
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, testCase.amountMinor, testCase.message, file: file, line: line)
                XCTAssertEqual(parsed.direction, testCase.direction, testCase.message, file: file, line: line)
                if let merchant = testCase.merchant {
                    XCTAssertEqual(parsed.merchant, merchant, testCase.message, file: file, line: line)
                }
                if let category = testCase.category {
                    XCTAssertEqual(parsed.category, category, testCase.message, file: file, line: line)
                }
                if let needsReview = testCase.needsReview {
                    XCTAssertEqual(parsed.needsReview, needsReview,
                                   "\(testCase.message) reasons=\(parsed.reviewReasons)", file: file, line: line)
                }
            }
        }
    }

    private func checkIgnored(_ messages: [String], file: StaticString = #filePath, line: UInt = #line) {
        for message in messages {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)", file: file, line: line)
                continue
            }
        }
    }

    // MARK: - 薪金用詞：月薪／工資／PAYROLL／花紅／雙糧／佣金／津貼

    func testSalaryVocabularyIncomeAndCategory() {
        check([
            // 淨係出糧字眼、冇入賬詞：以前方向唔肯定變轉賬＋待確認。
            Case(message: "出糧 HKD 30,000.00", amountMinor: 3000000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "月薪 HKD 30,000.00 已存入戶口，結餘 HKD 45,000.00",
                 amountMinor: 3000000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "PAYROLL HKD 30,000.00 credited to your account",
                 amountMinor: 3000000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "工資入賬 HKD 28,500.00，僱主：ABC有限公司",
                 amountMinor: 2850000, direction: .income,
                 merchant: "ABC有限公司", category: .salary, needsReview: false),
            Case(message: "工资到账 HKD 28,500.00", amountMinor: 2850000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "雙糧 HKD 30,000.00 已入賬", amountMinor: 3000000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "年終獎金 HKD 20,000.00 已入賬", amountMinor: 2000000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "佣金 HKD 5,000.00 已存入", amountMinor: 500000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            // 交通津貼係僱主收入，唔可以因為「交通」變交通分類。
            Case(message: "交通津貼 HKD 400.00 已入賬", amountMinor: 40000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "加班費 HKD 2,000.00 已入賬", amountMinor: 200000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "遣散費 HKD 60,000.00 已存入戶口", amountMinor: 6000000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
        ])
    }

    /// 捷徑金額 fallback：title 係薪金用詞要當收入，強積金供款／繳稅照舊支出。
    func testShortcutAmountFallbackIncomeTitles() {
        for title in ["月薪", "工資", "花紅", "雙糧", "PAYROLL", "退稅"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
        }
        for title in ["強積金供款", "稅務局繳稅", "MPF供款"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
    }

    // MARK: - 糧單：底薪／扣除／實收揀實收淨額

    func testPayslipNetPayWinsOverGrossAndDeduction() {
        check([
            Case(message: "僱主：ABC有限公司\n基本薪金 HKD 30,000.00，扣除強積金供款 HKD 1,500.00，實收 HKD 28,500.00 已存入戶口",
                 amountMinor: 2850000, direction: .income,
                 merchant: "ABC有限公司", category: .salary, needsReview: false),
            // 實收喺前、供款喺後：以前供款金額計分高過實收，揀錯 1,500。
            Case(message: "實收薪金 HKD 28,500.00 已存入，強積金供款 HKD 1,500.00",
                 amountMinor: 2850000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
            // 扣除薪俸稅版本同理。
            Case(message: "基本薪金 HKD 30,000.00，扣除薪俸稅 HKD 2,000.00，實收 HKD 28,000.00 已存入戶口",
                 amountMinor: 2800000, direction: .income,
                 merchant: "未知商戶", category: .salary, needsReview: true),
        ])
    }

    // MARK: - 未來／失敗／推廣：錢未郁唔入帳

    func testFutureFailedAndPromoSalaryTaxMPFIgnored() {
        checkIgnored([
            "薪金 HKD 30,000.00 將於月底存入戶口",
            "花紅將於下月發放 HKD 10,000.00",
            "強積金供款 HKD 1,500.00 將於月底扣賬",
            "暫繳稅 HKD 4,100.00 將於2027年1月扣賬",
            "Salary HKD 30,000.00 will be credited on 31 Dec",
            "薪金入賬失敗 HKD 30,000.00",
            "強積金供款失敗 HKD 1,500.00",
            "MPF contribution failed HKD 1,500.00",
            "自動轉賬繳稅失敗 HKD 8,200.00",
            "退稅入賬失敗 HKD 1,200.00",
            // 稅單／賬單繳付期限通知：未俾，唔係支出。
            "稅務局通知：薪俸稅 HKD 8,200.00，請於2027年1月10日前繳付",
            "管理費 HKD 2,100.00，請於月底前繳付",
            // 出糧戶口推廣：存入薪金先有回贈，唔係已入賬。
            "出糧戶口迎新優惠：存入薪金 HKD 30,000.00 可獲現金回贈，立即登記，條款及細則適用",
        ])
        // 已繳付就照入，唔俾同一訊息嘅下期期限字眼吞咗。
        check([
            Case(message: "管理費 HKD 2,100.00 已繳付，請於下月到期日前繳付下期",
                 amountMinor: 210000, direction: .expense,
                 merchant: "未知商戶", category: .home, needsReview: true),
        ])
    }

    // MARK: - 強積金：受託人商戶／自願性供款／基金轉換／結餘陷阱

    func testMPFScenarios() {
        check([
            // 冇商戶標籤都抽到受託人，唔使待確認。
            Case(message: "宏利強積金供款 HKD 1,500.00 已扣賬",
                 amountMinor: 150000, direction: .expense,
                 merchant: "宏利強積金", category: .other, needsReview: false),
            Case(message: "積金易供款 HKD 1,500.00 已扣賬",
                 amountMinor: 150000, direction: .expense,
                 merchant: "積金易", category: .other, needsReview: false),
            Case(message: "自願性供款 HKD 3,000.00 已扣賬，商戶：宏利強積金",
                 amountMinor: 300000, direction: .expense,
                 merchant: "宏利強積金", category: .other, needsReview: false),
            Case(message: "可扣稅自願性供款 HKD 60,000.00 已扣賬，商戶：永明強積金",
                 amountMinor: 6000000, direction: .expense,
                 merchant: "永明強積金", category: .other, needsReview: false),
            // 基金轉換唔係收入／支出：轉賬＋待確認俾用戶揀。
            Case(message: "強積金基金轉換 HKD 50,000.00 已完成",
                 amountMinor: 5000000, direction: .transfer,
                 merchant: "未知商戶", category: .other, needsReview: true),
            // 戶口結餘唔可以搶供款金額；供款入 MPF 戶口維持待確認。
            Case(message: "強積金戶口結餘 HKD 250,000.00，本月供款 HKD 1,500.00 已入賬",
                 amountMinor: 150000, direction: .income,
                 merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "僱主強積金供款 HKD 1,500.00 已入賬",
                 amountMinor: 150000, direction: .income,
                 merchant: "未知商戶", category: .other, needsReview: true),
        ])
    }

    // MARK: - 稅務：薪俸稅／暫繳稅／分期／退稅／差餉地租

    func testTaxScenarios() {
        check([
            Case(message: "薪俸稅 HKD 8,200.00 已扣賬，商戶：稅務局",
                 amountMinor: 820000, direction: .expense,
                 merchant: "稅務局", category: .other, needsReview: false),
            Case(message: "暫繳稅 HKD 4,100.00 已扣賬，商戶：稅務局",
                 amountMinor: 410000, direction: .expense,
                 merchant: "稅務局", category: .other, needsReview: false),
            Case(message: "分期繳稅第一期 HKD 4,100.00 已扣賬，商戶：稅務局",
                 amountMinor: 410000, direction: .expense,
                 merchant: "稅務局", category: .other, needsReview: false),
            // 淨係退稅字眼都係收入方向，唔變轉賬。
            Case(message: "退稅 HKD 1,200.00", amountMinor: 120000, direction: .income,
                 merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "稅務局退稅 HKD 1,200.00 已存入戶口",
                 amountMinor: 120000, direction: .income,
                 merchant: "稅務局", category: .other, needsReview: false),
            Case(message: "Salaries tax HKD 8,200.00 was debited, merchant: IRD",
                 amountMinor: 820000, direction: .expense,
                 merchant: "IRD", category: .other, needsReview: false),
            Case(message: "Tax refund HKD 1,200.00 credited",
                 amountMinor: 120000, direction: .income,
                 merchant: "未知商戶", category: .other, needsReview: true),
            // 地租同差餉一樣係家居水電。
            Case(message: "地租繳費成功 HKD 500.00，商戶：地政總署",
                 amountMinor: 50000, direction: .expense,
                 merchant: "地政總署", category: .home, needsReview: false),
            Case(message: "差餉及地租 HKD 1,234.00 已扣賬，商戶：差餉物業估價署",
                 amountMinor: 123400, direction: .expense,
                 merchant: "差餉物業估價署", category: .home, needsReview: false),
        ])
    }

    // MARK: - 銀行月結單 CSV：PAYROLL／MPF／IRD／津貼分類

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        super.tearDown()
    }

    @MainActor
    func testStatementCSVPayrollMPFTaxAllowanceCategories() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        retainedContainers.append(container)
        retainedContexts.append(container.mainContext)
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-03,PAYROLL ABC LIMITED,,28500.00,48500.00
        2026-12-04,MPF CONTRIBUTION MANULIFE,1500.00,,47000.00
        2026-12-05,IRD TAX PAYMENT,4100.00,,42900.00
        2026-12-06,TRANSPORT ALLOWANCE,,400.00,43300.00
        2026-12-07,地租,500.00,,42800.00
        """
        _ = StatementImporter.importCSV(text: text, context: container.mainContext, ledgerName: "個人")
        let rows = try container.mainContext.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 5)
        let payroll = rows.first { $0.merchant.contains("PAYROLL") }
        XCTAssertEqual(payroll?.direction, .income)
        XCTAssertEqual(payroll?.category, .salary)
        let mpf = rows.first { $0.merchant.contains("MPF") }
        XCTAssertEqual(mpf?.direction, .expense)
        XCTAssertEqual(mpf?.category, .other)
        let tax = rows.first { $0.merchant.contains("IRD") }
        XCTAssertEqual(tax?.direction, .expense)
        XCTAssertEqual(tax?.category, .other)
        let allowance = rows.first { $0.merchant.contains("ALLOWANCE") }
        XCTAssertEqual(allowance?.direction, .income)
        XCTAssertEqual(allowance?.category, .salary)
        let rent = rows.first { $0.merchant == "地租" }
        XCTAssertEqual(rent?.direction, .expense)
        XCTAssertEqual(rent?.category, .home)
    }

    // MARK: - Ching CSV：工資自動對薪金，稅務／強積金唔預設購物

    func testChingCSVSalaryTaxMPFCategoryMapping() {
        let savedCustom = FeatureStore.customCategories
        FeatureStore.customCategories = []
        defer { FeatureStore.customCategories = savedCustom }
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
        2026-12-03 09:00,income,28500.00,HKD,28500.00,工資,銀行,,,,,,,出糧
        2026-12-05 09:00,expense,4100.00,HKD,4100.00,稅務,銀行,,,,,,,薪俸稅
        2026-12-04 09:00,expense,1500.00,HKD,1500.00,強積金,銀行,,,,,,,供款
        2026-12-07 09:00,expense,1234.00,HKD,1234.00,差餉,銀行,,,,,,,差餉及地租
        """
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 4)
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [], knownAccounts: ["銀行"],
            knownCategoryNames: Set(ExpenseCategory.allCases.map { $0.rawValue }))
        // 工資自動對薪金唔使問；其餘三個要問但有合理建議。
        XCTAssertEqual(preview.unmatchedCategories.map { $0.name }, ["稅務", "強積金", "差餉"])
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: rows[0], choices: [:]).category, .salary)
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: rows[1], choices: [:]).category, .other)
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: rows[2], choices: [:]).category, .other)
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: rows[3], choices: [:]).category, .home)
    }

    // MARK: - LocalAI：稅／MPF／薪金主題總額（今年＋今個月）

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

    private func txn(_ createdAt: Date, merchant: String, amountMinor: Int,
                     direction: TransactionDirection = .expense,
                     category: ExpenseCategory = .other,
                     status: TransactionStatus = .confirmed,
                     note: String = "", trashed: Bool = false) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: UUID().uuidString, source: .manual, status: status,
            accountName: "銀行", note: note)
        transaction.isTrashed = trashed
        return transaction
    }

    /// 合成帳本（「今日」2026-12-13）：今年交稅 12,300、MPF 供款 3,000、
    /// 薪金（計到今日）87,000；退稅／僱主供款收入、待確認、垃圾桶、的士（taxi）
    /// 全部唔可以污染主題總額。
    private func seed() -> [LedgerTransaction] {
        [
            txn(date(2026, 1, 10), merchant: "稅務局", amountMinor: 820000, note: "薪俸稅"),
            txn(date(2026, 12, 5), merchant: "稅務局", amountMinor: 410000, note: "分期繳稅"),
            txn(date(2026, 12, 6), merchant: "稅務局", amountMinor: 120000,
                direction: .income, note: "退稅"),
            txn(date(2026, 12, 7), merchant: "的士", amountMinor: 7800,
                category: .transport, note: "taxi"),
            txn(date(2026, 11, 4), merchant: "宏利強積金", amountMinor: 150000, note: "供款"),
            txn(date(2026, 12, 4), merchant: "宏利強積金", amountMinor: 150000, note: "供款"),
            txn(date(2026, 12, 4), merchant: "宏利強積金", amountMinor: 150000,
                direction: .income, note: "僱主供款"),
            txn(date(2026, 12, 4), merchant: "宏利強積金", amountMinor: 150000,
                status: .pending, note: "供款"),
            txn(date(2026, 12, 4), merchant: "宏利強積金", amountMinor: 150000,
                note: "供款", trashed: true),
            txn(date(2026, 1, 31), merchant: "ABC有限公司", amountMinor: 2850000,
                direction: .income, category: .salary),
            txn(date(2026, 11, 30), merchant: "ABC有限公司", amountMinor: 3000000,
                direction: .income, category: .salary),
            txn(date(2026, 12, 3), merchant: "ABC有限公司", amountMinor: 2850000,
                direction: .income, category: .salary),
            txn(date(2026, 12, 20), merchant: "ABC有限公司", amountMinor: 2000000,
                direction: .income, category: .salary, note: "花紅"),
            txn(date(2026, 12, 8), merchant: "差餉物業估價署", amountMinor: 123400,
                category: .home, note: "差餉及地租"),
        ]
    }

    func testLocalAITaxMPFSalaryTopicTotals() {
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
        let now = date(2026, 12, 13)
        let transactions = seed()
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        // 今年交稅：8,200 + 4,100 = 12,300（退稅收入、的士 taxi 唔計）
        let taxYear = answer("今年交咗幾多稅？")
        XCTAssertTrue(taxYear.contains("HKD 12,300.00") && taxYear.contains("2 筆"),
                      "實際：\(taxYear)")
        XCTAssertTrue(answer("今個月交咗幾多稅？").contains("HKD 4,100.00"))
        // 今年 MPF：11 月 + 12 月供款 3,000（僱主收入／待確認／垃圾桶唔計）
        let mpfYear = answer("今年強積金供款幾多？")
        XCTAssertTrue(mpfYear.contains("HKD 3,000.00") && mpfYear.contains("2 筆"),
                      "實際：\(mpfYear)")
        XCTAssertTrue(answer("今個月強積金供款幾多？").contains("HKD 1,500.00"))
        // 今年薪金：28,500 + 30,000 + 28,500 = 87,000
        // （12 月 20 號花紅係未來日期，今年總額唔計）
        let salaryYear = answer("今年薪金總共幾多？")
        XCTAssertTrue(salaryYear.contains("HKD 87,000.00"), "實際：\(salaryYear)")
        // 月薪問法：今個月薪金分類收入（28,500 + 未來花紅 20,000，
        // 月份範圍跟既有分類分支行為）
        let monthly = answer("今個月月薪幾多？")
        XCTAssertTrue(monthly.contains("收入 HKD 48,500.00"), "實際：\(monthly)")
        // 差餉主題
        XCTAssertTrue(answer("今年差餉幾多？").contains("HKD 1,234.00"))
        // 主題最大一筆只睇主題，唔答成個月最大支出（交稅 4,100）
        let biggestMPF = answer("今個月強積金最大一筆係咩？")
        XCTAssertTrue(biggestMPF.contains("宏利強積金")
                      && biggestMPF.contains("HKD 1,500.00"), "實際：\(biggestMPF)")
        for question in ["今年交咗幾多稅？", "今年強積金供款幾多？",
                         "今年薪金總共幾多？", "今個月月薪幾多？"] {
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), question)
        }
        // 英文問法
        FeatureStore.appLanguage = "en"
        XCTAssertTrue(answer("How much tax did I pay this year?").contains("HKD 12,300.00"))
        XCTAssertTrue(answer("How much MPF did I contribute this year?").contains("HKD 3,000.00"))
    }

    /// 今年主題總額唔計未來日期交易。
    func testLocalAITopicYearExcludesFuture() {
        let savedLanguage = FeatureStore.appLanguage
        FeatureStore.appLanguage = "zh-Hant"
        defer { FeatureStore.appLanguage = savedLanguage }
        let transactions = [
            txn(date(2026, 12, 1), merchant: "稅務局", amountMinor: 10000, note: "薪俸稅"),
            txn(date(2026, 12, 20), merchant: "稅務局", amountMinor: 999900, note: "薪俸稅"),
        ]
        let answer = LocalAIAnswer.answer(
            question: "今年交咗幾多稅？", transactions: transactions, now: date(2026, 12, 13))
        XCTAssertTrue(answer.contains("HKD 100.00") && answer.contains("1 筆"),
                      "實際：\(answer)")
    }
}
