import XCTest
@testable import AutoLedgerHK

/// Round226：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round222/218）。Web 修 canonicalCurrency
/// SGD／AUD／MOP／VND 符號同中文名跌 HKD、
/// minorFactor／toMinor／toMajor／fmt 壞型別、
/// markCardPaid 非陣列 txns push throw、訂閱／備註
/// 表單 null 項・字串容器・壞表單值 throw。Swift 同族：
/// CurrencyMinorUnits.normalizedCode 以前唔認符號形
/// 存檔貨幣（S$／A$／MOP$／₫，匯入正規化一早認、
/// 直入換算漏咗），匯率跌 1.0 佔位、VND 小數位跌
/// 兩位，結餘／統計差成倍；同 web 一把尺認返代碼，
/// 真未知照舊原樣保留。
final class OvernightRound226AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    func testNormalizedCodeSymbolAliases() {
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("S$"), "SGD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("SGD$"), "SGD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("A$"), "AUD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("AUD$"), "AUD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("MOP$"), "MOP")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("₫"), "VND")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("VND₫"), "VND")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("HK$"), "HKD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("US$"), "USD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("NT$"), "TWD")
        // 正常代碼同真未知不變。
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("HKD"), "HKD")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("jpy"), "JPY")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode("XXX"), "XXX")
        XCTAssertEqual(
            CurrencyMinorUnits.normalizedCode(""), "")
    }

    func testSymbolCurrencyConversionMatchesCode() {
        XCTAssertEqual(
            CurrencyMinorUnits.exponent(for: "₫"), 0)
        XCTAssertEqual(
            FeatureStore.hkdEquivalent(
                amountMinor: 17200, currencyCode: "S$"),
            FeatureStore.hkdEquivalent(
                amountMinor: 17200, currencyCode: "SGD"))
        XCTAssertEqual(
            FeatureStore.hkdEquivalent(
                amountMinor: 333300, currencyCode: "₫"),
            FeatureStore.hkdEquivalent(
                amountMinor: 333300, currencyCode: "VND"))
        XCTAssertEqual(
            FeatureStore.hkdEquivalent(
                amountMinor: 10000, currencyCode: "MOP$"),
            FeatureStore.hkdEquivalent(
                amountMinor: 10000, currencyCode: "MOP"))
    }
}
