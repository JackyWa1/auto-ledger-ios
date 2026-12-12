import XCTest
@testable import AutoLedgerHK

/// Round13：語音／手動中文金額。
/// 口語省略位（「三百五」= 350、「千二」= 1200、「萬五」= 15000）、
/// 冇「蚊」裸金額、半／毫／角、廿／卅、大寫、全形、手動金額欄 fallback，
/// 同埋日期／量詞／電話號碼唔可以誤判做金額。全部合成文字。
final class Round13ChineseAmountTests: XCTestCase {

    private func amount(_ text: String) -> Int? {
        BankMessageParser.parseChineseAmount(text)
    }

    // MARK: - 任務例子＋口語省略位

    func testTaskExamples() {
        XCTAssertEqual(amount("一百二十蚊"), 12000)
        XCTAssertEqual(amount("三百五"), 35000)
        XCTAssertEqual(amount("千二"), 120000)
        XCTAssertEqual(amount("萬五"), 1500000)
    }

    func testColloquialAbbreviationWithUnit() {
        // 以前「三百五蚊」解做 305、「千二蚊」1002、「萬五蚊」10005，全部錯。
        XCTAssertEqual(amount("三百五蚊"), 35000)
        XCTAssertEqual(amount("千二蚊"), 120000)
        XCTAssertEqual(amount("萬五蚊"), 1500000)
        XCTAssertEqual(amount("一百二蚊"), 12000)
        XCTAssertEqual(amount("兩千五蚊"), 250000)
        XCTAssertEqual(amount("一萬二蚊"), 1200000)
        XCTAssertEqual(amount("三萬八蚊"), 3800000)
        XCTAssertEqual(amount("十萬五蚊"), 10500000)
        XCTAssertEqual(amount("二十萬五蚊"), 20500000)
        XCTAssertEqual(amount("一千二百三蚊"), 123000)
        XCTAssertEqual(amount("百五蚊"), 15000)
        XCTAssertEqual(amount("千五蚊"), 150000)
        XCTAssertEqual(amount("兩百五蚊"), 25000)
        XCTAssertEqual(amount("三百5蚊"), 35000)
        XCTAssertEqual(amount("一億二蚊"), 12000000000)
        XCTAssertEqual(amount("三百五點五蚊"), 35050)
    }

    func testStandardFormUnchanged() {
        // 寫明單位／零就照標準讀，唔可以俾省略位規則改咗。
        XCTAssertEqual(amount("三百零五蚊"), 30500)
        XCTAssertEqual(amount("一百二十五蚊"), 12500)
        XCTAssertEqual(amount("二十五蚊"), 2500)
        XCTAssertEqual(amount("十五蚊"), 1500)
        XCTAssertEqual(amount("一千零五蚊"), 100500)
        XCTAssertEqual(amount("六十蚊"), 6000)
        XCTAssertEqual(amount("一萬二千三百四十五蚊"), 1234500)
    }

    // MARK: - 裸金額（冇「蚊」）

    func testBareChineseAmounts() {
        XCTAssertEqual(amount("食飯三百五"), 35000)
        XCTAssertEqual(amount("食飯一百二十"), 12000)
        XCTAssertEqual(amount("搭車十二"), 1200)
        XCTAssertEqual(amount("食飯六十"), 6000)
        XCTAssertEqual(amount("千色店買三百五"), 35000)
        XCTAssertEqual(amount("食飯三百五,搭車"), 35000)
    }

    func testBareArabicAmounts() {
        // 手動欄 placeholder「食飯 60」以前解唔到金額，撳入帳會失敗。
        XCTAssertEqual(amount("食飯 60"), 6000)
        XCTAssertEqual(amount("食飯60.5"), 6050)
        XCTAssertEqual(amount("$60"), 6000)
        XCTAssertEqual(amount("HK$60.5"), 6050)
        XCTAssertEqual(amount("食飯 1,200"), 120000)
        XCTAssertEqual(amount("7-11買嘢60"), 6000)
        XCTAssertEqual(amount("2026年12月13日食飯60"), 6000)
    }

    func testThousandsCommaWithUnit() {
        // 以前「1,200蚊」俾逗號截斷解做 200。
        XCTAssertEqual(amount("1,200蚊"), 120000)
        XCTAssertEqual(amount("1,200.50蚊"), 120050)
        XCTAssertNil(amount("1,23蚊"))
        XCTAssertEqual(amount(",三百五蚊"), 35000)
    }

    // MARK: - 半／毫／角／廿卅／大寫／全形

    func testHalfAndFractionUnits() {
        XCTAssertEqual(amount("半蚊"), 50)
        XCTAssertEqual(amount("十二蚊半"), 1250)
        XCTAssertEqual(amount("三蚊半"), 350)
        XCTAssertEqual(amount("十二元五角"), 1250)
        XCTAssertEqual(amount("十二元五角三分"), 1253)
        XCTAssertEqual(amount("五毫"), 50)
        XCTAssertEqual(amount("五仙"), 5)
    }

    func testCantoneseAndFormalNumerals() {
        XCTAssertEqual(amount("廿蚊"), 2000)
        XCTAssertEqual(amount("廿五蚊"), 2500)
        XCTAssertEqual(amount("卅蚊"), 3000)
        XCTAssertEqual(amount("一百廿五蚊"), 12500)
        XCTAssertEqual(amount("食飯廿"), 2000)
        XCTAssertEqual(amount("壹佰貳拾圓"), 12000)
        XCTAssertEqual(amount("拾圓"), 1000)
        XCTAssertEqual(amount("１２０蚊"), 12000)
        XCTAssertEqual(amount("１２０"), 12000)
    }

    // MARK: - 唔可以誤判

    func testVagueAndNonAmountsRejected() {
        XCTAssertNil(amount("幾百蚊"))
        XCTAssertNil(amount("幾十蚊"))
        XCTAssertNil(amount("十幾蚊"))
        XCTAssertNil(amount("廿幾蚊"))
        XCTAssertNil(amount("一個人食飯"))
        XCTAssertNil(amount("買三件衫"))
        XCTAssertNil(amount("三月十五"))
        XCTAssertNil(amount("十五號"))
        XCTAssertNil(amount("兩個人"))
        XCTAssertNil(amount("一百個人"))
        XCTAssertNil(amount("萬寧買嘢"))
        XCTAssertNil(amount("百佳"))
        XCTAssertNil(amount("十字牌"))
        XCTAssertNil(amount("買咗3件衫"))
        XCTAssertNil(amount("91234567"))
        XCTAssertNil(amount("20% off"))
        XCTAssertNil(amount("三點半"))
        XCTAssertNil(amount("三百五毫"))
        XCTAssertNil(amount(""))
        XCTAssertNil(amount("冇金額"))
        XCTAssertNil(amount("零蚊"))
    }

    func testMalformedAndOverflowRejected() {
        XCTAssertNil(amount("一百百蚊"))
        XCTAssertNil(amount("三五蚊"))
        XCTAssertNil(amount("一億億億蚊"))
        XCTAssertNil(amount("999999999999999999蚊"))
        XCTAssertEqual(amount("二萬億蚊"), 200000000000000)
        // 幾百蚊跳過，後面實數照入。
        XCTAssertEqual(amount("幾百蚊嘅衫三百五蚊"), 35000)
    }

    // MARK: - 手動金額欄 fallback（SplitCalculator.parseAmountMinor）

    func testManualAmountFieldChineseFallback() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("三百五", currencyCode: "HKD"), 35000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("一百二十蚊", currencyCode: "HKD"), 12000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("千二", currencyCode: "HKD"), 120000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("萬五", currencyCode: "HKD"), 1500000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("60蚊", currencyCode: "HKD"), 6000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("十二蚊半", currencyCode: "HKD"), 1250)
        // JPY／KRW 無小數：中文金額除返 100。
        XCTAssertEqual(SplitCalculator.parseAmountMinor("三百五", currencyCode: "JPY"), 350)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("萬五", currencyCode: "KRW"), 15000)
    }

    func testManualAmountFieldExistingBehaviourKept() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1,234.50", currencyCode: "HKD"), 123450)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1200", currencyCode: "JPY"), 1200)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1e3", currencyCode: "HKD"), 100000)
        XCTAssertNil(SplitCalculator.parseAmountMinor("0", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("-50", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("-三百五", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("abc", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("inf", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("99999999999999999999999", currencyCode: "HKD"))
    }
}
