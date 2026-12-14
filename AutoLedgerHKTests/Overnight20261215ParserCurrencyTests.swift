import XCTest
@testable import AutoLedgerHK

/// Overnight 2026-12-15 slice A：Part A A1（HKD .50 讀做
/// HK$50）、A2（真簽賬＋回贈／條款尾巴俾推廣守衛吞咗）、
/// Part C C1（VND／IDR／KWD 等貨幣小數位除數唔一致、
/// 21 種貨幣冇後備匯率跌落 1.0）。全部合成訊息。
final class Overnight20261215ParserCurrencyTests: XCTestCase {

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
        // 空匯率表：exchangeRate 跌落 fallbackExchangeRates，
        // 唔受用戶／之前測試儲存嘅匯率影響。
        FeatureStore.exchangeRates = [:]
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
                        file: StaticString = #filePath,
                        line: UInt = #line) -> ParsedTransaction {
        switch BankMessageParser.parse(message) {
        case .transaction(let transaction):
            return transaction
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)",
                    file: file, line: line)
            return ParsedTransaction(
                amountMinor: 0, currencyCode: "", direction: .expense,
                merchant: "", category: .other, cardLast4: nil,
                needsReview: true, reviewReasons: [], fingerprint: "")
        }
    }

    private func assertIgnored(_ message: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        if case .transaction(let txn) = BankMessageParser.parse(message) {
            XCTFail("應該忽略「\(message)」，實際入帳 "
                    + "\(txn.currencyCode) \(txn.amountMinor)",
                    file: file, line: line)
        }
    }

    // MARK: - A1：子單位金額 .50 唔可以讀做 50

    func testSubUnitAmountAfterCurrency() {
        let txn = parsed("HSBC: 信用卡簽賬 HKD .50，商戶：百佳")
        XCTAssertEqual(txn.amountMinor, 50)
        XCTAssertEqual(txn.currencyCode, "HKD")
        XCTAssertEqual(txn.direction, .expense)
        XCTAssertEqual(txn.merchant, "百佳")

        XCTAssertEqual(parsed("簽賬 $.50，商戶：百佳").amountMinor, 50)
        XCTAssertEqual(parsed("簽賬 HKD .5，商戶：百佳").amountMinor, 50)
        XCTAssertEqual(parsed("簽賬 HKD .05，商戶：百佳").amountMinor, 5)
        XCTAssertEqual(parsed("簽賬 HKD 0.50，商戶：百佳").amountMinor, 50)
        // 負號子單位退款：金額取絕對值，方向收入。
        let refund = parsed("退款 HKD -.50 已退回信用卡")
        XCTAssertEqual(refund.amountMinor, 50)
        XCTAssertEqual(refund.direction, .income)
        // 金額在前、標籤金額、括號退款同一約定。
        XCTAssertEqual(parsed("你已在百佳消費 .50港元").amountMinor, 50)
        XCTAssertEqual(
            parsed("付款成功，金額：.50，商戶：百佳").amountMinor, 50)
        let parenRefund = parsed("退款成功（.50）")
        XCTAssertEqual(parenRefund.amountMinor, 50)
        XCTAssertEqual(parenRefund.direction, .income)
        // 三小數貨幣子單位：KWD .500 = 500 minor，唔係 50。
        let kwd = parsed("簽賬 KWD .500，商戶：IKEA")
        XCTAssertEqual(kwd.amountMinor, 500)
        XCTAssertEqual(kwd.currencyCode, "KWD")
        XCTAssertEqual(
            parsed("已扣賬 .500 KWD，商戶：IKEA").amountMinor, 500)
    }

    func testSubUnitMalformedAmountsRejected() {
        // 港幣三位小數、逗號開頭都係畸形，唔可以截段讀做 50。
        assertIgnored("HSBC: 信用卡簽賬 HKD .500，商戶：百佳")
        assertIgnored("HSBC: 信用卡簽賬 HKD ,50，商戶：百佳")
        assertIgnored("HSBC: 信用卡簽賬 HKD 100.123，商戶：百佳")
    }

    func testParseAmountStringSubUnit() {
        XCTAssertEqual(BankMessageParser.parseAmountString(".50")?
            .amountMinor, 50)
        XCTAssertEqual(BankMessageParser.parseAmountString("HKD .50")?
            .amountMinor, 50)
        XCTAssertEqual(BankMessageParser.parseAmountString("$.50")?
            .amountMinor, 50)
        XCTAssertEqual(BankMessageParser.parseAmountString("-.50")?
            .amountMinor, 50)
        XCTAssertEqual(BankMessageParser.parseAmountString(".5")?
            .amountMinor, 50)
        XCTAssertEqual(BankMessageParser.parseAmountString("0.50")?
            .amountMinor, 50)
        let kwd = BankMessageParser.parseAmountString("KWD .500")
        XCTAssertEqual(kwd?.amountMinor, 500)
        XCTAssertEqual(kwd?.currencyCode, "KWD")
        // 畸形：三位小數港幣、逗號開頭、雙小數點。
        XCTAssertNil(BankMessageParser.parseAmountString(".500"))
        XCTAssertNil(BankMessageParser.parseAmountString("HKD ,50"))
        XCTAssertNil(BankMessageParser.parseAmountString(".50.60"))
        XCTAssertNil(BankMessageParser.parseAmountString("..50"))
    }

    // MARK: - A2：真簽賬＋回贈／條款尾巴唔可以當推廣吞咗

    func testRealSpendWithCashbackAndTermsTailImports() {
        let txn = parsed(
            "HSBC: 閣下於百佳簽賬 HKD 100.00，享5%現金回贈，條款及細則適用")
        XCTAssertEqual(txn.amountMinor, 10000)
        XCTAssertEqual(txn.currencyCode, "HKD")
        XCTAssertEqual(txn.direction, .expense)
        XCTAssertEqual(txn.merchant, "百佳")

        // 既有 Keeta 真簽賬加埋條款 footer 都照入。
        let keeta = parsed(
            "閣下信用卡(尾1234)於 Keeta 簽賬 HKD 110.00，"
            + "可享現金回贈，條款及細則適用")
        XCTAssertEqual(keeta.amountMinor, 11000)
        XCTAssertEqual(keeta.direction, .expense)

        let spend = parsed(
            "你已在百佳消費 HKD 100.00，享現金回贈，條款及細則適用")
        XCTAssertEqual(spend.amountMinor, 10000)
        XCTAssertEqual(spend.direction, .expense)
    }

    func testThresholdPromoWithTermsStillIgnored() {
        // 門檻／登記參加推廣句式唔豁免，照舊忽略。
        assertIgnored(
            "Mox：於 麥當勞 簽賬滿 HKD180 回贈 HKD30，"
            + "須登記參加推廣，條款及細則約束。")
        assertIgnored(
            "消費滿 HKD500 賺 HKD50 現金回贈，立即登記參加優惠，"
            + "用信用卡簽賬即享！受條款約束。")
        assertIgnored(
            "立即登記：於指定商戶消費滿 $200 回贈 $20，"
            + "參加優惠後簽賬，借定唔借？還得到先好借！")
        assertIgnored(
            "[銀行推廣] Foodpanda 消費滿 HKD150 賺 HKD30 回贈，"
            + "立即參加，優惠受條款及細則約束。")
        // 命令式登記尾巴：就算寫法似真簽賬都當推廣。
        assertIgnored(
            "立即登記：於百佳簽賬 HKD 100.00 享5%現金回贈，"
            + "條款及細則適用")
    }

    // MARK: - C1：貨幣小數位除數同 parser 約定一致

    func testCurrencyMinorUnitsExponents() {
        for code in ["JPY", "KRW", "VND", "IDR"] {
            XCTAssertEqual(CurrencyMinorUnits.exponent(for: code), 0, code)
            XCTAssertEqual(CurrencyMinorUnits.divisor(for: code), 1.0, code)
        }
        for code in ["KWD", "BHD", "OMR"] {
            XCTAssertEqual(CurrencyMinorUnits.exponent(for: code), 3, code)
            XCTAssertEqual(
                CurrencyMinorUnits.divisor(for: code), 1000.0, code)
        }
        for code in ["HKD", "USD", "CNY", "SEK", "KHR"] {
            XCTAssertEqual(CurrencyMinorUnits.exponent(for: code), 2, code)
            XCTAssertEqual(
                CurrencyMinorUnits.divisor(for: code), 100.0, code)
        }
        // 大小寫／空白正規化。
        XCTAssertEqual(CurrencyMinorUnits.exponent(for: " vnd "), 0)
        XCTAssertEqual(CurrencyMinorUnits.exponent(for: "kwd"), 3)
    }

    func testHkdEquivalentZeroAndThreeDecimalCurrencies() {
        // VND 100,000（minor = 100,000）× 0.00030 ≈ HK$30。
        // 以前除 100 得 HK$0.30，少 100 倍。
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 100_000, currencyCode: "VND"), 3000)
        // IDR 1,000,000 × 0.00048 ≈ HK$480。
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 1_000_000, currencyCode: "IDR"), 48000)
        // KWD 10.000（minor = 10,000）× 25.5 ≈ HK$255。
        // 以前冇匯率當 1.0 又除 100，得 HK$100。
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 10_000, currencyCode: "KWD"), 25500)
        // BHD 1.234 × 20.7 ≈ HK$25.54；OMR 12.345 × 20.3
        // ≈ HK$250.60。
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 1234, currencyCode: "BHD"), 2554)
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 12345, currencyCode: "OMR"), 25060)
        // 既有零小數／兩小數唔受影響。
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 12800, currencyCode: "JPY"), 66560)
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 10000, currencyCode: "USD"), 78000)
    }

    func testParsedForeignSpendHkdEquivalentEndToEnd() {
        let vnd = parsed("簽賬 VND 100,000，商戶：咖啡店")
        XCTAssertEqual(vnd.amountMinor, 100_000)
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: vnd.amountMinor,
            currencyCode: vnd.currencyCode), 3000)

        let kwd = parsed("簽賬 KWD 10.000，商戶：IKEA")
        XCTAssertEqual(kwd.amountMinor, 10_000)
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: kwd.amountMinor,
            currencyCode: kwd.currencyCode), 25500)
    }

    func testFormatZeroAndThreeDecimalCurrencies() {
        XCTAssertEqual(LedgerTransaction.format(
            amountMinor: 100_000, currencyCode: "VND"), "VND 100,000")
        XCTAssertEqual(LedgerTransaction.format(
            amountMinor: 1_000_000, currencyCode: "IDR"),
            "IDR 1,000,000")
        XCTAssertEqual(LedgerTransaction.format(
            amountMinor: 10_000, currencyCode: "KWD"), "KWD 10.000")
        XCTAssertEqual(LedgerTransaction.format(
            amountMinor: 1234, currencyCode: "BHD"), "BHD 1.234")
        XCTAssertEqual(LedgerTransaction.format(
            amountMinor: 12800, currencyCode: "JPY"), "JPY 12,800")
        XCTAssertEqual(LedgerTransaction.format(
            amountMinor: 12345, currencyCode: "HKD"), "HKD 123.45")

        let vnd = LedgerTransaction(
            amountMinor: 100_000, currencyCode: "VND",
            direction: .expense, merchant: "咖啡店",
            category: .dining, fingerprint: UUID().uuidString,
            source: .manual)
        XCTAssertEqual(vnd.amountMajor, 100_000, accuracy: 0.001)
        let kwd = LedgerTransaction(
            amountMinor: 10_000, currencyCode: "KWD",
            direction: .expense, merchant: "IKEA",
            category: .shopping, fingerprint: UUID().uuidString,
            source: .manual)
        XCTAssertEqual(kwd.amountMajor, 10, accuracy: 0.001)
    }

    func testConvertedMinorDisplayZeroAndThreeDecimal() {
        // 顯示貨幣 VND（零小數）：HK$30 ≈ VND 100,000。
        FeatureStore.displayCurrency = "VND"
        XCTAssertEqual(FeatureStore.convertedMinor(
            amountMinor: 3000, currencyCode: "HKD"), 100_000)
        // 顯示貨幣 KWD（三小數）：HK$255 ≈ KWD 10.000，
        // minor = 10,000，唔係 1,000。
        FeatureStore.displayCurrency = "KWD"
        XCTAssertEqual(FeatureStore.convertedMinor(
            amountMinor: 25500, currencyCode: "HKD"), 10_000)
    }

    // MARK: - C1：後備匯率齊全，唔再跌落 1.0

    func testFallbackRatesCoverAllParserCurrencies() {
        let parserCurrencies = [
            "HKD", "USD", "JPY", "CNY", "EUR", "GBP", "KRW",
            "THB", "TWD", "SGD", "AUD", "MOP", "CAD", "NZD",
            "CHF", "MYR", "PHP", "IDR", "VND", "INR", "AED",
            "SEK", "NOK", "DKK", "PLN", "CZK", "HUF", "TRY",
            "ZAR", "MXN", "BRL", "SAR", "QAR", "LKR", "PKR",
            "BDT", "MMK", "KHR", "BND", "KWD", "BHD", "OMR"
        ]
        for code in parserCurrencies {
            let rate = FeatureStore.fallbackExchangeRates[code]
            XCTAssertNotNil(rate, code)
            XCTAssertGreaterThan(rate ?? 0, 0, code)
            if code != "HKD" {
                XCTAssertNotEqual(
                    FeatureStore.exchangeRate(for: code), 1.0, code)
            }
        }
        // 約數量級 sanity（唔鎖死具體約數，匯率會郁）：
        // KWD 係最貴貨幣之一、SEK 細過 1 港幣、KHR 極細。
        XCTAssertTrue((15.0...35.0).contains(
            FeatureStore.exchangeRate(for: "KWD")))
        XCTAssertTrue((0.4...1.2).contains(
            FeatureStore.exchangeRate(for: "SEK")))
        XCTAssertLessThan(FeatureStore.exchangeRate(for: "KHR"), 0.01)
        // SEK 100 ≈ HK$75，唔係以前當 HK$100。
        XCTAssertEqual(FeatureStore.hkdEquivalent(
            amountMinor: 10000, currencyCode: "SEK"), 7500)
    }
}
