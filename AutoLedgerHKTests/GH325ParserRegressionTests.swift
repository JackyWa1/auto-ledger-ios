import XCTest
@testable import AutoLedgerHK

/// GH325 regression：泛稱收入／退款字眼唔係商戶名
/// （薪金／花紅／現金回贈／積分兌換現金回贈冇僱主
/// ／商戶名嗰陣商戶係未知商戶＋待確認）、部分退款
/// 唔好搶走真商戶、可用信用額快照加真簽賬要照入
/// 支出唔好成條忽略。
final class GH325ParserRegressionTests: XCTestCase {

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
        merchant: String,
        category: ExpenseCategory,
        needsReview: Bool,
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
            XCTAssertEqual(parsed.merchant, merchant, message,
                           file: file, line: line)
            XCTAssertEqual(parsed.category, category, message,
                           file: file, line: line)
            XCTAssertEqual(parsed.needsReview, needsReview, message,
                           file: file, line: line)
        }
    }

    // MARK: - 泛稱商戶 → 未知商戶＋待確認

    func testGenericMerchantPhrasesAreUnknownMerchant() {
        assertParsed(
            "HSBC：薪金 HKD 28,500.00 已存入閣下戶口，結餘 HKD 45,000.00",
            amountMinor: 2850000, direction: .income,
            merchant: "未知商戶", category: .salary,
            needsReview: true)
        assertParsed(
            "薪金 HKD 30,000.00 已入賬",
            amountMinor: 3000000, direction: .income,
            merchant: "未知商戶", category: .salary,
            needsReview: true)
        assertParsed(
            "花紅 HKD 10,000.00 已入賬",
            amountMinor: 1000000, direction: .income,
            merchant: "未知商戶", category: .salary,
            needsReview: true)
        assertParsed(
            "現金回贈 HKD 20.00 已入賬至信用卡",
            amountMinor: 2000, direction: .income,
            merchant: "未知商戶", category: .other,
            needsReview: true)
        assertParsed(
            "信用卡現金回贈 HKD 88.00 已入賬",
            amountMinor: 8800, direction: .income,
            merchant: "未知商戶", category: .other,
            needsReview: true)
        assertParsed(
            "積分兌換現金回贈 HKD 50.00 已入賬",
            amountMinor: 5000, direction: .income,
            merchant: "未知商戶", category: .other,
            needsReview: true)
        // 標籤寫住泛稱一樣唔算有商戶名。
        assertParsed(
            "AlipayHK\n收款成功\n商戶：薪金\n金額：HK$30,000.00",
            amountMinor: 3000000, direction: .income,
            merchant: "未知商戶", category: .salary,
            needsReview: true)
    }

    func testRealEmployerOrMerchantStillWins() {
        // 有僱主標籤嗰陣商戶係僱主名，唔使待確認。
        assertParsed(
            "僱主：ABC有限公司\n薪金入賬 HKD 31,000.00",
            amountMinor: 3100000, direction: .income,
            merchant: "ABC有限公司", category: .salary,
            needsReview: false)
    }

    // MARK: - 部分退款唔搶真商戶

    func testPartialRefundKeepsRealMerchant() {
        assertParsed(
            "部分退款 HKD 30.00，商戶：百佳，原交易 HKD 100.00",
            amountMinor: 3000, direction: .income,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        assertParsed(
            "部分退款 HKD 30.00 商戶：百佳",
            amountMinor: 3000, direction: .income,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        assertParsed(
            "商戶：百佳 部分退款 HKD 30.00",
            amountMinor: 3000, direction: .income,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        // 冇商戶名嘅部分退款跌做未知商戶＋待確認，
        // 唔好用「部分退款」扮商戶。
        assertParsed(
            "部分退款 HKD 30.00 已入賬",
            amountMinor: 3000, direction: .income,
            merchant: "未知商戶", category: .other,
            needsReview: true)
    }

    // MARK: - 可用信用額＋真簽賬照入支出

    func testAvailableCreditWithRealSpendParses() {
        assertParsed(
            "可用信用額 HKD 20,000.00，閣下於百佳簽賬 HKD 342.50",
            amountMinor: 34250, direction: .expense,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        assertParsed(
            "閣下於百佳簽賬 HKD 342.50，可用信用額 HKD 20,000.00",
            amountMinor: 34250, direction: .expense,
            merchant: "百佳", category: .supermarket,
            needsReview: false)
        assertParsed(
            "Available credit HKD 20,000.00. Card ending 4321 charged HKD 88.00 at WATSONS",
            amountMinor: 8800, direction: .expense,
            merchant: "WATSONS", category: .shopping,
            needsReview: false)
    }

    func testPureAvailableCreditNoticeStillIgnored() {
        for message in [
            "閣下信用卡可用信用額 HKD 20,000.00",
            "可用信用額 HKD 80,000.00",
            "信用額度已提升至 HKD 100,000.00",
            "Available credit: HKD 20,000.00 on card ending 4321",
        ] {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)")
                continue
            }
        }
    }
}
