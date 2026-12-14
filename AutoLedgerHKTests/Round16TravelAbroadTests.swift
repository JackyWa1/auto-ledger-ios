import XCTest
@testable import AutoLedgerHK

/// Round16：香港用戶去旅行（日／韓／泰／台）——外幣訊息解析、
/// 雙金額（外幣＋折合港幣）、兌換現金、酒店預授權、匯率後備、
/// 混合貨幣統計。以前：全形￥／원／บาท 認唔到、折合港幣冇抽做
/// 實際扣賬額（統計用估計匯率）、兌換日圓當支出同之後使錢雙重
/// 計算、預授權當支出同正式簽賬雙重計算、MYR 等貨幣冇後備匯率
/// 當 1.0、TWD 喺多個貨幣選擇器缺席。
final class Round16TravelAbroadTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = ["displayCurrency", "exchangeRates"]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.exchangeRates = [
            "HKD": 1.0, "JPY": 0.05, "KRW": 0.005, "THB": 0.25, "TWD": 0.25
        ]
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private func parsed(_ message: String,
                        file: StaticString = #filePath, line: UInt = #line) -> ParsedTransaction {
        switch BankMessageParser.parse(message) {
        case .transaction(let transaction):
            return transaction
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)", file: file, line: line)
            return ParsedTransaction(amountMinor: 0, currencyCode: "", direction: .expense,
                                     merchant: "", category: .other, cardLast4: nil,
                                     needsReview: true, reviewReasons: [], fingerprint: "")
        }
    }

    // MARK: - 當地貨幣寫法

    func testFullWidthYenSign() {
        let txn = parsed("信用卡簽賬 ￥12,800，商戶：一蘭")
        XCTAssertEqual(txn.currencyCode, "JPY")
        XCTAssertEqual(txn.amountMinor, 12800)
        XCTAssertEqual(txn.direction, .expense)
        XCTAssertTrue(txn.needsReview) // ￥ 有歧義，要確認
    }

    func testKoreanWonSuffix() {
        let txn = parsed("信用卡簽賬 45,000원，商戶：首爾餐廳")
        XCTAssertEqual(txn.currencyCode, "KRW")
        XCTAssertEqual(txn.amountMinor, 45000)
        XCTAssertEqual(txn.direction, .expense)
    }

    func testThaiBahtSuffix() {
        let txn = parsed("信用卡簽賬 850.00 บาท，商戶：曼谷餐廳")
        XCTAssertEqual(txn.currencyCode, "THB")
        XCTAssertEqual(txn.amountMinor, 85000)
        XCTAssertEqual(txn.direction, .expense)
    }

    func testTaiwanDollarNT() {
        let txn = parsed("信用卡簽賬 NT$1,200，商戶：台北夜市")
        XCTAssertEqual(txn.currencyCode, "TWD")
        XCTAssertEqual(txn.amountMinor, 120000)
        XCTAssertEqual(txn.direction, .expense)
    }

    func testParseAmountStringLocalForms() {
        XCTAssertEqual(BankMessageParser.parseAmountString("￥12,800")?.currencyCode, "JPY")
        XCTAssertEqual(BankMessageParser.parseAmountString("45,000원")?.amountMinor, 45000)
        XCTAssertEqual(BankMessageParser.parseAmountString("45,000원")?.currencyCode, "KRW")
        XCTAssertEqual(BankMessageParser.parseAmountString("850 บาท")?.amountMinor, 85000)
        XCTAssertEqual(BankMessageParser.parseAmountString("NT$1,200")?.currencyCode, "TWD")
        XCTAssertEqual(BankMessageParser.parseAmountString("NT$1,200")?.amountMinor, 120000)
    }

    func testOverseasATMWithdrawalTHB() {
        let txn = parsed("海外提款 THB 10,000.00")
        XCTAssertEqual(txn.currencyCode, "THB")
        XCTAssertEqual(txn.amountMinor, 1_000_000)
        XCTAssertEqual(txn.direction, .expense)
    }

    func testRefundKRWIsIncome() {
        let txn = parsed("退款 KRW 45,000 已入賬，商戶：首爾餐廳")
        XCTAssertEqual(txn.currencyCode, "KRW")
        XCTAssertEqual(txn.amountMinor, 45000)
        XCTAssertEqual(txn.direction, .income)
    }

    // MARK: - 雙金額：外幣＋折合港幣

    func testDualAmountCapturesActualHKD() {
        let txn = parsed("信用卡簽賬 JPY 12,800，折合 HKD 665.60，商戶：一蘭")
        XCTAssertEqual(txn.currencyCode, "JPY")
        XCTAssertEqual(txn.amountMinor, 12800)
        XCTAssertEqual(txn.hkdMinor, 66560)
        XCTAssertFalse(txn.reviewReasons.contains { $0.contains("多個") })
    }

    func testDualAmountTHBWithChineseHKDLabel() {
        let txn = parsed("海外簽賬 THB 850.00，折合港幣 195.50，商戶：曼谷餐廳")
        XCTAssertEqual(txn.currencyCode, "THB")
        XCTAssertEqual(txn.amountMinor, 85000)
        XCTAssertEqual(txn.hkdMinor, 19550)
    }

    func testApproxHKDOnlyIsNotIgnoredAsBalance() {
        let txn = parsed("信用卡簽賬（約 HKD 665.60），商戶：一蘭")
        XCTAssertEqual(txn.currencyCode, "HKD")
        XCTAssertEqual(txn.amountMinor, 66560)
        XCTAssertEqual(txn.direction, .expense)
    }

    func testBalanceHKDNotCapturedAsEquivalent() {
        let txn = parsed("信用卡簽賬 JPY 12,800，結餘約 HKD 50,000.00，商戶：一蘭")
        XCTAssertEqual(txn.currencyCode, "JPY")
        XCTAssertEqual(txn.amountMinor, 12800)
        XCTAssertEqual(txn.hkdMinor, 0)
    }

    // MARK: - 兌換現金／預授權（唔好同之後消費雙重計算）

    func testCurrencyExchangeIsTransferNotExpense() {
        let txn = parsed("兌換日圓 JPY 50,000，扣賬 HKD 2,600.00")
        XCTAssertEqual(txn.direction, .transfer)
        XCTAssertTrue(txn.needsReview)
    }

    func testPointsExchangeStillIncome() {
        let txn = parsed("積分兌換現金回贈 HKD 50.00 已入賬")
        XCTAssertEqual(txn.direction, .income)
        XCTAssertEqual(txn.amountMinor, 5000)
    }

    func testHotelPreauthIgnored() {
        if case .transaction(let txn) = BankMessageParser.parse("酒店預授權 THB 5,000.00，商戶：曼谷酒店") {
            XCTFail("預授權唔應該入帳：\(txn)")
        }
    }

    func testPreauthConvertedToFormalChargeParses() {
        let txn = parsed("預授權轉正式簽賬 THB 4,200.00，商戶：曼谷酒店")
        XCTAssertEqual(txn.currencyCode, "THB")
        XCTAssertEqual(txn.amountMinor, 420000)
        XCTAssertEqual(txn.direction, .expense)
    }

    // MARK: - 匯率後備（parser 認得嘅貨幣唔可以當 1.0）

    func testFallbackRatesForParserCurrencies() {
        FeatureStore.exchangeRates = [:]
        for code in ["JPY", "KRW", "THB", "TWD", "MYR", "PHP", "IDR", "VND", "INR", "AED"] {
            XCTAssertNotEqual(FeatureStore.exchangeRate(for: code), 1.0, code)
            XCTAssertGreaterThan(FeatureStore.exchangeRate(for: code), 0, code)
        }
        // MYR 100 ≈ HKD 185，唔係 HKD 100
        XCTAssertEqual(FeatureStore.hkdEquivalent(amountMinor: 10000, currencyCode: "MYR"), 18500)
        // VND 1,000,000 ≈ HKD 300。VND 零小數，parser 入帳
        // minor 就係 1,000,000 本身（Overnight Part C C1
        // 之前呢度用 100,000,000，係跟錯除 100 嘅舊約定）。
        XCTAssertEqual(FeatureStore.hkdEquivalent(amountMinor: 1_000_000, currencyCode: "VND"), 30000)
    }

    // MARK: - 混合貨幣統計

    private func expense(_ amountMinor: Int, _ code: String,
                         category: ExpenseCategory = .dining,
                         hkdMinor: Int = 0) -> LedgerTransaction {
        let txn = LedgerTransaction(amountMinor: amountMinor, currencyCode: code,
                                    direction: .expense, merchant: "旅行商戶",
                                    category: category, fingerprint: UUID().uuidString,
                                    source: .manual)
        txn.hkdMinor = hkdMinor
        return txn
    }

    func testMixedTripCurrenciesStatsTotal() {
        // JPY 12,800×0.05=640；KRW 45,000×0.005=225；
        // THB 850×0.25=212.50；TWD 1,200×0.25=300 → HKD 1,377.50
        let txns = [expense(12800, "JPY"), expense(45000, "KRW"),
                    expense(85000, "THB"), expense(120000, "TWD")]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 137750)
        let categories = LedgerStats.categoryTotals(txns, direction: .expense)
        XCTAssertEqual(categories.first?.total, 137750)
    }

    func testStatsUseActualHKDFromDualAmountMessage() {
        // 估計匯率計係 HKD 640，訊息寫明實際扣 HKD 665.60 就要用實際數
        let txns = [expense(12800, "JPY", hkdMinor: 66560)]
        XCTAssertEqual(LedgerStats.total(txns, direction: .expense), 66560)
    }

    func testDisplayCurrencyTWDAndJPY() {
        FeatureStore.displayCurrency = "TWD"
        // HKD 300 ÷ 0.25 = TWD 1,200
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 30000, currencyCode: "HKD"), 120000)
        FeatureStore.displayCurrency = "JPY"
        // THB 850 → HKD 212.50 → JPY 4,250（零小數位）
        XCTAssertEqual(FeatureStore.convertedMinor(amountMinor: 85000, currencyCode: "THB"), 4250)
    }
}
