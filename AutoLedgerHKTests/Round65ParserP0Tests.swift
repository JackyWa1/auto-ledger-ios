import XCTest
@testable import AutoLedgerHK

/// Round65 parser P0 round2：簡體中文正規化／香港用詞映射、
/// 付款請求／待收款忽略、雙向短訊授權忽略、eDDA／常行指示
/// 設立取消忽略（真扣賬照入）、BNPL 先買後付批核忽略
/// （真付款／還款照入）。每類都有 completed control，唔好
/// 淨係驗忽略、誤殺真交易都唔知。
final class Round65ParserP0Tests: XCTestCase {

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

    // MARK: - helpers

    private func assertIgnored(_ messages: [String],
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        for message in messages {
            let detailed = BankMessageParser.parseDetailed(message)
            guard case .ignored = detailed.result else {
                XCTFail("預期被忽略但入咗帳：\(message)",
                        file: file, line: line)
                continue
            }
            // Hard ignore：捷徑金額欄位 fallback 都唔可以救返入帳。
            XCTAssertEqual(detailed.ignoreKind?.blocksAmountFallback, true,
                           message, file: file, line: line)
        }
    }

    private func assertParsed(
        _ message: String, amountMinor: Int,
        direction: TransactionDirection,
        currencyCode: String = "HKD",
        merchant: String? = nil,
        category: ExpenseCategory? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        switch BankMessageParser.parse(message) {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）：\(message)",
                    file: file, line: line)
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, amountMinor, message,
                           file: file, line: line)
            XCTAssertEqual(parsed.direction, direction, message,
                           file: file, line: line)
            XCTAssertEqual(parsed.currencyCode, currencyCode, message,
                           file: file, line: line)
            if let merchant {
                XCTAssertEqual(parsed.merchant, merchant, message,
                               file: file, line: line)
            }
            if let category {
                XCTAssertEqual(parsed.category, category, message,
                               file: file, line: line)
            }
        }
    }

    // MARK: - 簡體中文正規化：parse() 端到端

    func testSimplifiedChineseParseEndToEnd() {
        // 银行卡消费／余额：消費金額贏餘額，商戶分類照繁體表。
        assertParsed(
            "阁下信用卡（尾号4321）于星巴克消费 HKD 58.00，可用额度 HKD 20,000.00",
            amountMinor: 5800, direction: .expense,
            merchant: "星巴克", category: .dining)
        // 工资入账／雇主：跟繁體「工資入賬，僱主：」同一結果。
        assertParsed(
            "工资入账 HKD 28,500.00，雇主：ABC有限公司",
            amountMinor: 2850000, direction: .income,
            merchant: "ABC有限公司", category: .salary)
        // 支付宝付款成功／商户／麦当劳／账户余额。
        assertParsed(
            "支付宝付款成功 CNY 45.00，商户：麦当劳，账户余额 CNY 500.00",
            amountMinor: 4500, direction: .expense, currencyCode: "CNY",
            merchant: "麥當勞", category: .dining)
        // 微信支付收款成功：收入，唔拎余额當金額。
        assertParsed(
            "微信支付收款成功 CNY 200.00，余额 CNY 1,200.00",
            amountMinor: 20000, direction: .income, currencyCode: "CNY")
        // 转账成功向张三：強轉賬字眼，唔當支出／收入。
        assertParsed(
            "转账成功：向张三转账 CNY 1,000.00",
            amountMinor: 100000, direction: .transfer, currencyCode: "CNY")
        // 既有簡體薪金寫法照舊收入（Round15），正規化唔好整壞。
        assertParsed(
            "工资到账 HKD 28,500.00",
            amountMinor: 2850000, direction: .income, category: .salary)
    }

    // MARK: - 簡體中文正規化：分類／收入／轉賬／金額／fingerprint

    func testSimplifiedChineseHelpers() {
        let categories: [(String, ExpenseCategory)] = [
            ("药店", .medical),      // 药店 → 藥房
            ("理发店", .beauty),     // 理发 → 理髮
            ("冰箱", .shopping),     // 冰箱 → 雪櫃
            ("空调", .shopping),     // 空调 → 冷氣機
            ("餐厅", .dining),       // 餐厅 → 餐廳
            ("学费", .education),    // 学费 → 學費
            ("机票", .transport),    // 机票 → 機票
        ]
        for (merchant, expected) in categories {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant)
        }
        XCTAssertTrue(BankMessageParser.looksLikeIncome("工资入账"))
        XCTAssertTrue(BankMessageParser.looksLikeIncome("退款到账"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("银行卡消费"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("转账成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("付款请求"))
        XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
            merchant: "麦当劳", message: ""))
        XCTAssertEqual(BankMessageParser.inferAccountName(
            sender: "支付宝", message: "付款成功 CNY 45.00"), "AlipayHK")
        XCTAssertTrue(BankMessageParser.isWalletNotification(
            "银包\n星巴克\nHKD 58.00"))
        XCTAssertTrue(BankMessageParser.isOctopusTopUp(
            merchant: "八达通", message: "八达通自动增值 HKD 250.00"))
        // 人民币／港币貨幣名、两万五千元中文金額。
        let rmb = BankMessageParser.parseAmountString("人民币88.00")
        XCTAssertEqual(rmb?.amountMinor, 8800)
        XCTAssertEqual(rmb?.currencyCode, "CNY")
        let hkd = BankMessageParser.parseAmountString("港币123.45")
        XCTAssertEqual(hkd?.amountMinor, 12345)
        XCTAssertEqual(hkd?.currencyCode, "HKD")
        XCTAssertEqual(BankMessageParser.parseChineseAmount("两万五千元"),
                       2_500_000)
        // 簡繁同一條訊息同一個 fingerprint，唔好各入一次帳；
        // 歧義字唔亂轉：皇后唔變皇後、乾洗照舊。
        XCTAssertEqual(
            BankMessageParser.fingerprint(for: "转账成功 CNY 100.00"),
            BankMessageParser.fingerprint(for: "轉賬成功 CNY 100.00"))
        XCTAssertEqual(
            BankMessageParser.fingerprint(for: "理发店 HKD 80.00"),
            BankMessageParser.fingerprint(for: "理髮店 HKD 80.00"))
        XCTAssertNotEqual(
            BankMessageParser.fingerprint(for: "皇后大道"),
            BankMessageParser.fingerprint(for: "皇後大道"))
        assertParsed("乾洗 HKD 120.00", amountMinor: 12000,
                     direction: .expense, merchant: "乾洗",
                     category: .home)
    }

    // MARK: - 付款請求／待收款：忽略，completed control 照入

    func testPaymentRequestAndPendingReceiptIgnored() {
        assertIgnored([
            "PayMe：陳大文向你發出付款請求 HKD 500.00，請於三日內付款",
            "你已向陳大文發出收款請求 HKD 500.00，等待對方付款",
            "FPS payment request: Chan Tai Man has requested HKD 500.00 from you. Please pay before expiry.",
            "You received a money request for HKD 320.00 from Mary. Open the app to pay.",
            // 簡體付款请求正規化後一樣忽略。
            "支付宝付款请求：张三请求你付款 CNY 200.00",
            "待收款 HKD 2,000.00，客戶尚未付款",
            "收款處理中 HKD 2,000.00，預計明日入賬",
            "Pending receipt: HKD 2,000.00 is awaiting receipt",
            "支票待兌現 HKD 10,000.00",
            "付款請求已逾期 HKD 500.00",
        ])
        // Completed controls：請求已完成／待收款已入賬真錢郁咗。
        assertParsed(
            "付款請求已完成：陳大文 HKD 500.00 已付款，商戶：陳大文",
            amountMinor: 50000, direction: .expense, merchant: "陳大文")
        assertParsed(
            "待收款已入賬 HKD 2,000.00，商戶：ABC有限公司",
            amountMinor: 200000, direction: .income, merchant: "ABC有限公司")
        assertParsed(
            "Payment request completed: HKD 500.00 paid successfully to Chan Tai Man",
            amountMinor: 50000, direction: .expense)
        assertParsed(
            "Pending receipt credited successfully: HKD 2,000.00 has been credited to your account",
            amountMinor: 200000, direction: .income)
    }

    // MARK: - 雙向短訊授權：忽略，completed control 照入

    func testTwoWaySMSAuthorisationIgnored() {
        assertIgnored([
            "HSBC：請回覆Y確認交易，信用卡付款 HKD 1,200.00，商戶：Apple Store。如非本人操作請致電本行。",
            "請回覆「是」確認付款 HKD 500.00，逾時交易將被拒絕",
            "回覆1確認，2取消：轉賬 HKD 10,000.00 至陳大文",
            "Please reply YES to authorise payment of HKD 1,200.00 to Apple Store within 5 minutes.",
            "Two-way SMS: reply Y to confirm this transaction HKD 800.00, otherwise it will be declined.",
            // 簡體回复确认正規化後一樣忽略。
            "请回复Y确认交易，付款 CNY 300.00",
        ])
        // Completed controls：回覆確認後真付款成功照入。
        assertParsed(
            "你已回覆確認，付款成功 HKD 1,200.00，商戶：Apple Store",
            amountMinor: 120000, direction: .expense, merchant: "Apple Store")
        assertParsed(
            "Reply YES received. Payment successful HKD 1,200.00 to Apple Store",
            amountMinor: 120000, direction: .expense)
    }

    // MARK: - eDDA／常行指示設立取消：忽略，真扣賬照入

    func testDirectDebitInstructionLifecycleIgnored() {
        assertIgnored([
            "eDDA電子直接扣賬授權已成功設立，收款人：中電，每月扣賬上限 HKD 5,000.00",
            "你已取消eDDA授權，收款人：中電，每月上限 HKD 5,000.00，之後不會再扣賬",
            "常行指示已設立：每月1日轉賬 HKD 10,000.00 至陳大文",
            "常行指示已取消：每月轉賬 HKD 10,000.00 至陳大文將停止",
            "Standing instruction set up: HKD 10,000.00 will be transferred monthly to Chan Tai Man",
            "Direct debit authorisation cancelled. Monthly limit HKD 5,000.00 for CLP Power.",
            "自動轉賬授權已更改，每月上限 HKD 8,000.00，收款人：煤氣公司",
            // 簡體电子直接扣账授权设立正規化後一樣忽略。
            "电子直接扣账授权已设立，每月上限 CNY 5,000.00",
        ])
        // Completed controls：真扣賬／真轉賬完成照入，唔俾
        // 設立取消判斷吞咗（金額係扣賬額，唔係上限）。
        assertParsed(
            "eDDA扣賬成功：中電 HKD 456.78 已扣賬",
            amountMinor: 45678, direction: .expense,
            merchant: "中電", category: .home)
        assertParsed(
            "常行指示轉賬成功 HKD 10,000.00 至陳大文",
            amountMinor: 1000000, direction: .transfer)
        assertParsed(
            "eDDA direct debit successful: HKD 456.78 was debited, merchant: CLP Power",
            amountMinor: 45678, direction: .expense)
        // 既有自動轉賬繳費照舊，唔俾生命週期守衛誤殺。
        assertParsed(
            "自動轉賬繳費：中電 HKD 456.78 已扣賬",
            amountMinor: 45678, direction: .expense,
            merchant: "中電", category: .home)
    }

    // MARK: - BNPL 批核：忽略，真付款／還款照入

    func testBNPLApprovalIgnored() {
        assertIgnored([
            "Atome先買後付申請已批核，信用額度 HKD 10,000.00",
            // was approved 係批核唔係付款完成，唔可以放行。
            "Klarna: your pay later application was approved. Credit limit HKD 20,000.00",
            "你嘅先享後付額度已批出，可用額度 HKD 8,000.00",
            "Afterpay pre-approved limit HKD 5,000.00. Shop now and pay in 4 instalments.",
            // 簡體先买后付批准正規化後一樣忽略。
            "先买后付申请已批准，信用额度 CNY 10,000.00",
        ])
        // Completed controls：真付款（順帶提可用額度都揀付款額）、
        // 分期還款、批核後首期還款真扣賬照入。
        assertParsed(
            "Atome付款成功 HKD 1,200.00，商戶：豐澤，可用額度 HKD 8,800.00",
            amountMinor: 120000, direction: .expense, merchant: "豐澤")
        assertParsed(
            "Atome分期還款成功 HKD 300.00 已扣賬",
            amountMinor: 30000, direction: .expense, category: .other)
        assertParsed(
            "Klarna payment successful HKD 900.00, merchant: IKEA",
            amountMinor: 90000, direction: .expense, merchant: "IKEA")
        assertParsed(
            "Atome已批核後首期還款 HKD 300.00 已扣賬",
            amountMinor: 30000, direction: .expense)
        // 冇 BNPL 主體嘅分期付款照舊支出，唔俾批核守衛誤殺。
        assertParsed(
            "分期付款 HKD 1,000.00 已扣賬",
            amountMinor: 100000, direction: .expense,
            merchant: "分期付款", category: .other)
    }

    // MARK: - 既有行為照舊（唔好俾新守衛／正規化整壞）

    func testExistingBehaviourUnchanged() {
        // 繁體簽賬＋可用額度照揀簽賬額。
        assertParsed(
            "HSBC：閣下信用卡（尾號4321）於星巴克簽賬 HKD 58.00，可用額度 HKD 20,000.00",
            amountMinor: 5800, direction: .expense,
            merchant: "星巴克", category: .dining)
        // 純額度／預授權照舊忽略。
        assertIgnored([
            "閣下信用卡可用額度 HKD 20,000.00",
            "酒店預授權 THB 5,000.00，商戶：曼谷酒店",
        ])
    }
}
