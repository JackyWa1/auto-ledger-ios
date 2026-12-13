import XCTest
@testable import AutoLedgerHK

/// GH326 regression：ParserRound5FPSUnionPayTests /
/// HKOvernightParserTests 五組失敗。
/// (1) payment 入面嘅 payme 子字串唔係 PayMe 錢包；
/// (2) 水務署商戶 canonical 名保留「署」；
/// (3) 支付寶增值泛稱唔係商戶名；
/// (4) HKTVmall退回係退款收入；
/// (5) 原價／現金回贈第二金額要待確認，原價額唔好
/// 搶走實付額。
final class GH326ParserRegressionTests: XCTestCase {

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

    private func assertParsed(
        _ message: String, amountMinor: Int,
        direction: TransactionDirection,
        merchant: String? = nil,
        category: ExpenseCategory? = nil,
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
            if let needsReview {
                XCTAssertEqual(parsed.needsReview, needsReview,
                               "\(message) reasons=\(parsed.reviewReasons)",
                               file: file, line: line)
            }
        }
    }

    // MARK: - (1) payment 唔係 PayMe

    func testPaymentSubstringIsNotPayMe() {
        // 原失敗：Mastercard debit 直接扣銀行戶口，
        // 唔好俾 payment 入面嘅 payme 搶做 PayMe。
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: nil,
                message: "Mastercard debit card payment HKD 80.00 at Wellcome, debited from account"),
            "銀行")
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: nil,
                message: "Card payments HKD 80.00 debited from account"),
            "銀行")
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: nil,
                message: "Payment top-up HKD 500.00 已扣賬"),
            "現金")
        // 商戶名入面有 payment 一樣係真商戶名。
        XCTAssertTrue(BankMessageParser.isRealMerchantName("Payment Gateway Ltd"))
    }

    func testRealPayMeStillRecognised() {
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: "PayMe", message: "付款 HKD 100"),
            "PayMe")
        // 中文緊貼照認：payme增值／增值至payme。
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: nil, message: "PayMe增值 HKD 200.00"),
            "PayMe")
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: nil, message: "增值至PayMe HKD 200.00"),
            "PayMe")
        let topUp = BankMessageParser.transferAccounts(
            merchant: "PayMe增值", message: "PayMe增值 HKD 200.00")
        XCTAssertEqual(topUp?.destination, "PayMe")
        assertParsed(
            "PayMe\n你已向大快活付款 HK$52.00",
            amountMinor: 5200, direction: .expense,
            merchant: "大快活", category: .dining,
            needsReview: false)
    }

    // MARK: - (2) 水務署 canonical 商戶名

    func testWaterSuppliesMerchantKeepsDepartmentSuffix() {
        assertParsed(
            "水務署繳費 HKD 145.20 已扣賬",
            amountMinor: 14520, direction: .expense,
            merchant: "水務署", category: .home,
            needsReview: false)
        // Round46 既有寫法同一個 canonical 名。
        assertParsed(
            "水務署 HKD 320.50 已付款",
            amountMinor: 32050, direction: .expense,
            merchant: "水務署", category: .home)
    }

    // MARK: - (3) 支付寶增值泛稱唔係商戶

    func testAlipayTopUpGenericPhraseIsUnknownMerchant() {
        assertParsed(
            "支付寶增值 HKD 500.00，已由銀行戶口扣賬",
            amountMinor: 50000, direction: .transfer,
            merchant: "未知商戶", category: .other,
            needsReview: true)
        // Control：Round60 裸簡寫英文品牌增值照舊係
        // 商戶名，唔俾泛稱表誤傷。
        assertParsed(
            "AlipayHK增值 HKD 500.00",
            amountMinor: 50000, direction: .transfer,
            merchant: "AlipayHK增值", category: .other)
        assertParsed(
            "PayMe增值 HKD 200.00 已扣賬",
            amountMinor: 20000, direction: .transfer,
            merchant: "PayMe增值", category: .other)
    }

    // MARK: - (4) 品牌退回係退款收入

    func testBrandReturnIsIncome() {
        assertParsed(
            "HKTVmall退回 HKD 150.00 至閣下戶口",
            amountMinor: 15000, direction: .income,
            merchant: "HKTVmall", category: .shopping,
            needsReview: false)
        // 英文品牌＋退回同理。
        assertParsed(
            "Amazon退回 HKD 150.00 至閣下戶口",
            amountMinor: 15000, direction: .income,
            merchant: "Amazon", category: .shopping)
        // Control：品牌付款照舊支出、退款照舊收入。
        assertParsed(
            "HKTVmall付款成功 HKD 299.00，結餘 HKD 1,000.00",
            amountMinor: 29900, direction: .expense,
            merchant: "HKTVmall", category: .shopping,
            needsReview: false)
        assertParsed(
            "商戶：HKTVmall 已退款 HKD 299.00 入閣下信用卡",
            amountMinor: 29900, direction: .income,
            merchant: "HKTVmall", category: .shopping,
            needsReview: false)
    }

    // MARK: - (5) 原價／現金回贈第二金額待確認

    func testCashbackSecondAmountNeedsReview() {
        assertParsed(
            "閣下信用卡於百佳簽賬 HKD 100.00，現金回贈 HKD 5.00",
            amountMinor: 10000, direction: .expense,
            merchant: "百佳", category: .supermarket,
            needsReview: true)
    }

    func testOriginalPriceDoesNotStealPaidAmount() {
        assertParsed(
            "已付款 HKD 160.00（原價 HKD 200.00），商戶：莎莎",
            amountMinor: 16000, direction: .expense,
            merchant: "莎莎", category: .shopping,
            needsReview: true)
    }

    func testMultiAmountControlsUnchanged() {
        // Mox Hutchison：1% CashBack 冇第二個貨幣
        // 金額，消費額照舊支出，唔當回贈收入。
        assertParsed(
            "交易已完成並可賺取現金回贈 你已在Hutchison Telecom消費HKD148.00，可獲1% CashBack",
            amountMinor: 14800, direction: .expense,
            merchant: "Hutchison Telecom", category: .home)
        // 部分退款：原交易金額唔觸發原價／回贈守衛，
        // 照舊唔使待確認。
        assertParsed(
            "部分退款 HKD 30.00，商戶：百佳，原交易 HKD 100.00",
            amountMinor: 3000, direction: .income,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        // 明講實付嘅三金額明細主金額已標明，唔使待確認。
        assertParsed(
            "Shell 加油：原價 HKD 600.00，折扣 HKD 60.00，實付 HKD 540.00 已扣賬",
            amountMinor: 54000, direction: .expense,
            merchant: "Shell", category: .transport,
            needsReview: false)
        // 單一現金回贈入賬照舊收入＋未知商戶待確認。
        assertParsed(
            "現金回贈 HKD 20.00 已入賬至信用卡",
            amountMinor: 2000, direction: .income,
            merchant: "未知商戶", category: .other,
            needsReview: true)
        // 真交易帶優惠字眼但冇第二金額：唔使待確認。
        assertParsed(
            "麥當勞付款成功 HKD 68.00，已享買一送一優惠",
            amountMinor: 6800, direction: .expense,
            merchant: "麥當勞", category: .dining,
            needsReview: false)
    }
}
