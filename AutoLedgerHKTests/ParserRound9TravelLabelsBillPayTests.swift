import XCTest
@testable import AutoLedgerHK

/// Parser round9 P1（2026-12-13 continuous test-fix）：
/// (1) 更多旅行貨幣 SEK/NOK/DKK/PLN/CZK/HUF/TRY/ZAR/
/// MXN/BRL/SAR/QAR/LKR/PKR/BDT/MMK/KHR/BND，VND/IDR
/// 零小數（以前 x100 bug），KWD/BHD/OMR 三位小數；
/// (2) CR/DR 後綴方向、金額：/Amount: 標籤無貨幣金額、
/// 括號退款；(3) 英文 Payee/Payer/Beneficiary/Remitter/
/// Received from/Sent to 標籤，SQ */PAYPAL */GOOGLE */
/// POS/EC/INTL descriptor 前綴剝走；(4) PPS/EPS/ATM
/// 繳費格式。每類都有 completed control，唔破壞
/// Mox／generic／FPS-UnionPay／GH326 既有行為。
final class ParserRound9TravelLabelsBillPayTests: XCTestCase {

    private var savedCustomCategories: [CustomCategory] = []
    private var savedDisplayCurrency: String?

    override func setUp() {
        super.setUp()
        savedCustomCategories = FeatureStore.customCategories
        FeatureStore.customCategories = []
        savedDisplayCurrency = UserDefaults.standard
            .string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        FeatureStore.customCategories = savedCustomCategories
        if let savedDisplayCurrency {
            UserDefaults.standard.set(
                savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func assertParsed(
        _ message: String, amountMinor: Int,
        direction: TransactionDirection,
        merchant: String? = nil,
        category: ExpenseCategory? = nil,
        currencyCode: String? = nil,
        needsReview: Bool? = nil,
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
            if let merchant {
                XCTAssertEqual(parsed.merchant, merchant, message,
                               file: file, line: line)
            }
            if let category {
                XCTAssertEqual(parsed.category, category, message,
                               file: file, line: line)
            }
            if let currencyCode {
                XCTAssertEqual(parsed.currencyCode, currencyCode,
                               message, file: file, line: line)
            }
            if let needsReview {
                XCTAssertEqual(parsed.needsReview, needsReview,
                               "\(message) reasons=\(parsed.reviewReasons)",
                               file: file, line: line)
            }
        }
    }

    private func assertIgnored(
        _ message: String,
        kind: BankMessageIgnoreKind? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let detailed = BankMessageParser.parseDetailed(message)
        guard case .ignored = detailed.result else {
            XCTFail("預期被忽略但入咗帳：\(message)",
                    file: file, line: line)
            return
        }
        if let kind {
            XCTAssertEqual(detailed.ignoreKind, kind, message,
                           file: file, line: line)
        }
    }

    // MARK: - (1) 旅行貨幣

    func testNewTravelCurrenciesBothOrders() {
        let codes = ["SEK", "NOK", "DKK", "PLN", "CZK", "HUF",
                     "TRY", "ZAR", "MXN", "BRL", "SAR", "QAR",
                     "LKR", "PKR", "BDT", "MMK", "KHR", "BND"]
        for code in codes {
            assertParsed(
                "簽賬 \(code) 100.00，商戶：IKEA",
                amountMinor: 10000, direction: .expense,
                merchant: "IKEA", currencyCode: code)
            assertParsed(
                "已扣賬 100.00 \(code)，商戶：IKEA",
                amountMinor: 10000, direction: .expense,
                merchant: "IKEA", currencyCode: code)
        }
        // 千分位＋小數照讀。
        assertParsed(
            "於IKEA簽賬 SEK 1,250.50",
            amountMinor: 125050, direction: .expense,
            merchant: "IKEA", category: .shopping,
            currencyCode: "SEK", needsReview: false)
        // TRY 係英文常用字：ENTRY 入面嘅子字串唔係
        // 土耳其里拉，真 HKD 金額照入。
        assertParsed(
            "entry fee HKD 100.00 已付款，商戶：健身中心",
            amountMinor: 10000, direction: .expense,
            currencyCode: "HKD")
        assertIgnored("ENTRY 100", kind: .noAmount)
    }

    func testZeroDecimalVNDIDRNotTimes100() {
        assertParsed(
            "簽賬 VND 150,000，商戶：咖啡店",
            amountMinor: 150000, direction: .expense,
            currencyCode: "VND")
        assertParsed(
            "簽賬 VND 150,000.00，商戶：咖啡店",
            amountMinor: 150000, direction: .expense,
            currencyCode: "VND")
        assertParsed(
            "已扣賬 50,000 IDR，商戶：咖啡店",
            amountMinor: 50000, direction: .expense,
            currencyCode: "IDR")
        // parseAmountString 同步零小數。
        XCTAssertEqual(
            BankMessageParser.parseAmountString("VND 150,000")?
                .amountMinor, 150000)
        XCTAssertEqual(
            BankMessageParser.parseAmountString("IDR 50,000")?
                .currencyCode, "IDR")
        // Control：JPY/KRW 零小數、HKD 兩位小數不變。
        assertParsed(
            "簽賬 JPY 12,800，商戶：東京酒店",
            amountMinor: 12800, direction: .expense,
            currencyCode: "JPY")
        assertParsed(
            "簽賬 HKD 128.00，商戶：百佳",
            amountMinor: 12800, direction: .expense,
            merchant: "百佳", currencyCode: "HKD")
    }

    func testThreeDecimalKWDBHDOMR() {
        assertParsed(
            "簽賬 KWD 12.345，商戶：IKEA",
            amountMinor: 12345, direction: .expense,
            merchant: "IKEA", currencyCode: "KWD")
        assertParsed(
            "簽賬 BHD 1.234，商戶：IKEA",
            amountMinor: 1234, direction: .expense,
            currencyCode: "BHD")
        assertParsed(
            "已扣賬 12.345 OMR，商戶：IKEA",
            amountMinor: 12345, direction: .expense,
            currencyCode: "OMR")
        // 1 位小數都係千分制：12.3 KWD = 12300。
        assertParsed(
            "簽賬 KWD 12.3，商戶：IKEA",
            amountMinor: 12300, direction: .expense,
            currencyCode: "KWD")
        XCTAssertEqual(
            BankMessageParser.parseAmountString("KWD 12.345")?
                .amountMinor, 12345)
        XCTAssertEqual(
            BankMessageParser.parseAmountString("SEK 100.50")?
                .currencyCode, "SEK")
        // Control：港幣三位小數照舊拒絕，唔截段誤讀。
        assertIgnored("已付款 HKD 100.123，商戶：百佳",
                      kind: .noAmount)
        XCTAssertNil(
            BankMessageParser.parseAmountString("HKD 100.123"))
        XCTAssertEqual(
            BankMessageParser.parseAmountString("ENTRY 100")?
                .currencyCode, "HKD")
    }

    // MARK: - (2) CR/DR、標籤金額、括號退款

    func testCRDRSuffixDirection() {
        assertParsed(
            "戶口入賬 HKD 25,000.00 CR，僱主：ABC公司",
            amountMinor: 2500000, direction: .income,
            merchant: "ABC公司", currencyCode: "HKD")
        assertParsed(
            "簽賬 HKD 128.00 DR，商戶：百佳",
            amountMinor: 12800, direction: .expense,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        // 金額在前寫法後綴一樣認。
        assertParsed(
            "128.00 HKD DR，商戶：百佳，已扣賬",
            amountMinor: 12800, direction: .expense,
            merchant: "百佳")
        // 裸結單金額＋後綴：假設港幣＋待確認。
        assertParsed(
            "SALARY 25,000.00 CR",
            amountMinor: 2500000, direction: .income,
            currencyCode: "HKD", needsReview: true)
        assertParsed(
            "POS WELLCOME 128.00 DR",
            amountMinor: 12800, direction: .expense,
            merchant: "WELLCOME", category: .supermarket,
            currencyCode: "HKD", needsReview: true)
        // Control：CREDIT／DRIVE 唔係後綴；結餘 CR
        // 唔搶交易金額；還款 DR 照舊轉賬唔變支出。
        assertIgnored("500 CREDIT", kind: .noAmount)
        assertParsed(
            "簽賬 HKD 128.00 DR，商戶：百佳，結餘 HKD 10,000.00 CR",
            amountMinor: 12800, direction: .expense,
            merchant: "百佳")
        assertParsed(
            "信用卡還款 HKD 5,000.00 DR，已扣賬",
            amountMinor: 500000, direction: .transfer)
        XCTAssertTrue(BankMessageParser.looksLikeIncome(
            "SALARY 25,000.00 CR"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome(
            "POS 128.00 DR"))
    }

    func testLabelledAmountWithoutCurrency() {
        assertParsed(
            "付款成功，商戶：百佳，金額：156.30",
            amountMinor: 15630, direction: .expense,
            merchant: "百佳", category: .supermarket,
            currencyCode: "HKD", needsReview: true)
        assertParsed(
            "Payment successful, Payee: CLP Power, Amount: 456.78",
            amountMinor: 45678, direction: .expense,
            merchant: "CLP Power", category: .home,
            currencyCode: "HKD", needsReview: true)
        assertParsed(
            "交易金額：500.00 已付款，商戶：百佳",
            amountMinor: 50000, direction: .expense,
            merchant: "百佳", needsReview: true)
        // Control：有貨幣標記照舊唔使待確認，標籤
        // 金額唔重複入候選。
        assertParsed(
            "付款成功，商戶：百佳，金額：HKD 156.30",
            amountMinor: 15630, direction: .expense,
            merchant: "百佳", needsReview: false)
        assertParsed(
            "金額：156.30 HKD，付款成功，商戶：百佳",
            amountMinor: 15630, direction: .expense,
            merchant: "百佳", needsReview: false)
        // Control：應繳／結餘／總額標籤唔係交易金額，
        // 失敗訊息唔俾標籤金額救返入帳。
        assertIgnored("應繳金額：500.00", kind: .failedOrDue)
        assertIgnored("結餘：1,000.00", kind: .noAmount)
        assertIgnored("Total Amount: 500.00", kind: .noAmount)
        assertIgnored("付款失敗，商戶：百佳，金額：156.30",
                      kind: .failedOrDue)
    }

    func testParenthesisedRefund() {
        assertParsed(
            "商戶：百佳 退款成功 (HKD 59.00)",
            amountMinor: 5900, direction: .income,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        assertParsed(
            "退款成功，商戶：百佳，(59.00)",
            amountMinor: 5900, direction: .income,
            merchant: "百佳", currencyCode: "HKD",
            needsReview: true)
        assertParsed(
            "Refund credited, merchant: ParknShop (59.00)",
            amountMinor: 5900, direction: .income,
            needsReview: true)
        // Control：冇退款字眼嘅括號金額唔入帳；原價
        // 括號唔搶實付額（GH326 行為不變）。
        assertIgnored("(59.00)", kind: .noAmount)
        assertParsed(
            "已付款 (HKD 59.00)，商戶：百佳",
            amountMinor: 5900, direction: .expense,
            merchant: "百佳")
        assertParsed(
            "已付款 HKD 160.00（原價 HKD 200.00），商戶：莎莎",
            amountMinor: 16000, direction: .expense,
            merchant: "莎莎", category: .shopping,
            needsReview: true)
    }

    // MARK: - (3) 英文標籤＋descriptor 前綴

    func testEnglishPartyLabels() {
        assertParsed(
            "Payment successful. Payee: CLP Power, Amount: HKD 456.78",
            amountMinor: 45678, direction: .expense,
            merchant: "CLP Power", category: .home,
            needsReview: false)
        assertParsed(
            "FPS received. Payer: Chan Tai Man, Amount: HKD 500.00",
            amountMinor: 50000, direction: .income,
            merchant: "Chan Tai Man", category: .other)
        assertParsed(
            "Beneficiary: Hong Kong Electric, HKD 320.50 debited",
            amountMinor: 32050, direction: .expense,
            merchant: "Hong Kong Electric", category: .home)
        assertParsed(
            "Remitter: ABC Company, HKD 25,000.00 credited",
            amountMinor: 2500000, direction: .income,
            merchant: "ABC Company")
        // GH333：動詞格式抽到未認得人名，保留名＋待確認。
        assertParsed(
            "Received from Mary Chan HKD 200.00",
            amountMinor: 20000, direction: .income,
            merchant: "Mary Chan", needsReview: true)
        assertParsed(
            "Sent to Peter Chan HKD 200.00",
            amountMinor: 20000, direction: .expense,
            merchant: "Peter Chan", needsReview: true)
        // Control：sent to your email 唔係商戶，純結餘
        // 通知照忽略；FPS 轉賬俾人照舊轉賬。
        assertIgnored(
            "Statement sent to your email, balance HKD 10,000.00",
            kind: .balanceOnly)
        assertParsed(
            "轉數快轉帳 HKD 500.00，收款人：陳大文",
            amountMinor: 50000, direction: .transfer)
    }

    func testDescriptorPrefixesStripped() {
        assertParsed(
            "SQ *BLUE BOTTLE HKD 58.00 debited",
            amountMinor: 5800, direction: .expense,
            merchant: "BLUE BOTTLE", category: .dining)
        assertParsed(
            "PAYPAL *NETFLIX HKD 78.00 debited",
            amountMinor: 7800, direction: .expense,
            merchant: "NETFLIX", category: .subscription)
        assertParsed(
            "GOOGLE *YouTube HKD 68.00 debited",
            amountMinor: 6800, direction: .expense,
            merchant: "YouTube", category: .subscription)
        assertParsed(
            "POS WELLCOME HKD 128.00 debited",
            amountMinor: 12800, direction: .expense,
            merchant: "WELLCOME", category: .supermarket)
        assertParsed(
            "EC AMAZON HKD 299.00 debited",
            amountMinor: 29900, direction: .expense,
            merchant: "AMAZON", category: .shopping)
        assertParsed(
            "INTL NETFLIX USD 15.49 debited",
            amountMinor: 1549, direction: .expense,
            merchant: "NETFLIX", currencyCode: "USD")
        // 連續前綴＋標籤入面嘅前綴＋尾隨參考編號。
        assertParsed(
            "INTL POS BLUE BOTTLE HKD 58.00 debited",
            amountMinor: 5800, direction: .expense,
            merchant: "BLUE BOTTLE")
        assertParsed(
            "商戶：SQ *Blue Bottle，付款成功 HKD 58.00",
            amountMinor: 5800, direction: .expense,
            merchant: "Blue Bottle")
        assertParsed(
            "SQ *BLUE BOTTLE 12345678 HKD 58.00 debited",
            amountMinor: 5800, direction: .expense,
            merchant: "BLUE BOTTLE")
        // Control：混合大小寫真名唔剝，PayPal 增值
        // 照舊轉賬唔俾 descriptor 搶做消費。
        assertParsed(
            "商戶：Pos Cafe，付款成功 HKD 58.00",
            amountMinor: 5800, direction: .expense,
            merchant: "Pos Cafe")
        assertParsed(
            "PayMe增值 HKD 200.00 已扣賬",
            amountMinor: 20000, direction: .transfer,
            merchant: "PayMe增值", category: .other)
    }

    // MARK: - (4) PPS/EPS/ATM 繳費

    func testPPSBillPayment() {
        assertParsed(
            "PPS繳費成功：中電 HKD 456.78",
            amountMinor: 45678, direction: .expense,
            merchant: "中電", category: .home,
            needsReview: false)
        assertParsed(
            "繳費靈繳費成功，收款機構：港燈，金額：HKD 320.50",
            amountMinor: 32050, direction: .expense,
            merchant: "港燈", category: .home)
        assertParsed(
            "PPS bill payment to CLP Power HKD 456.78 debited",
            amountMinor: 45678, direction: .expense,
            merchant: "CLP Power", category: .home)
        assertParsed(
            "繳費予中電 HKD 456.78，已扣賬",
            amountMinor: 45678, direction: .expense,
            merchant: "中電", category: .home)
    }

    func testEPSPayment() {
        assertParsed(
            "EPS付款成功 HKD 128.00，商戶：惠康",
            amountMinor: 12800, direction: .expense,
            merchant: "惠康", category: .supermarket)
        assertParsed(
            "易辦事 EPS 付款 HKD 89.50 於萬寧，已扣賬",
            amountMinor: 8950, direction: .expense,
            merchant: "萬寧", category: .shopping)
    }

    func testATMBillPayment() {
        assertParsed(
            "ATM繳費成功 HKD 320.50，收款機構：煤氣公司",
            amountMinor: 32050, direction: .expense,
            merchant: "煤氣公司", category: .home)
        assertParsed(
            "ATM bill payment: HK Electric HKD 320.50 debited",
            amountMinor: 32050, direction: .expense,
            merchant: "HK Electric", category: .home)
        assertParsed(
            "櫃員機繳費成功：水務署 HKD 145.20",
            amountMinor: 14520, direction: .expense,
            merchant: "水務署", category: .home,
            needsReview: false)
    }

    func testBillPaymentChannelControls() {
        // 服務公告／上限／失敗：忽略，唔入帳。
        assertIgnored("PPS服務暫停，繳費上限 HKD 10,000.00",
                      kind: .failedOrDue)
        assertIgnored("EPS付款失敗 HKD 128.00，商戶：惠康",
                      kind: .failedOrDue)
        assertIgnored("ATM提款上限 HKD 20,000.00，櫃員機服務暫停",
                      kind: .failedOrDue)
        // Completed control：公告之後真繳費照入；
        // PPS 還信用卡照舊轉賬，唔變支出。
        assertParsed(
            "PPS繳費成功：中電 HKD 456.78，結餘 HKD 10,000.00",
            amountMinor: 45678, direction: .expense,
            merchant: "中電", category: .home)
        assertParsed(
            "PPS信用卡還款 HKD 5,000.00 已扣賬",
            amountMinor: 500000, direction: .transfer)
        // steps 入面嘅 eps 子字串唔係易辦事渠道。
        assertParsed(
            "Steps maintenance reward HKD 100.00 credited",
            amountMinor: 10000, direction: .income)
    }

    // MARK: - Regression controls（Mox／FPS-UnionPay／GH326）

    func testExistingBehaviourUnchanged() {
        // Mox Hutchison 1% CashBack 消費唔當回贈收入。
        assertParsed(
            "交易已完成並可賺取現金回贈 你已在Hutchison Telecom消費HKD148.00，可獲1% CashBack",
            amountMinor: 14800, direction: .expense,
            merchant: "Hutchison Telecom", category: .home)
        // FPS x 銀聯二維碼商戶付款照舊支出，公告照忽略。
        assertParsed(
            "轉數快x銀聯二維碼支付成功 HKD 128.00，商戶：金華茶餐廳",
            amountMinor: 12800, direction: .expense,
            merchant: "金華茶餐廳", category: .dining)
        assertIgnored(
            "轉數快x銀聯二維碼支付將於12月14日推出，每筆上限 HK$8,000，每日上限 HK$10,000",
            kind: .failedOrDue)
        // GH326：現金回贈第二金額待確認、部分退款照舊。
        assertParsed(
            "閣下信用卡於百佳簽賬 HKD 100.00，現金回贈 HKD 5.00",
            amountMinor: 10000, direction: .expense,
            merchant: "百佳", category: .supermarket,
            needsReview: true)
        assertParsed(
            "部分退款 HKD 30.00，商戶：百佳，原交易 HKD 100.00",
            amountMinor: 3000, direction: .income,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        // Generic：普通簽賬＋結餘揀交易金額。
        assertParsed(
            "閣下信用卡於百佳簽賬 HKD 342.50，結餘 HKD 12,345.00",
            amountMinor: 34250, direction: .expense,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
    }
}
