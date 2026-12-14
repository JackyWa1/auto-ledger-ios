import XCTest
@testable import AutoLedgerHK

/// Overnight round21 parser fuzz 擴充（本地，未 push）：
/// 新 HK corpus 132 條（八達通／港鐵／FPS／PayMe／
/// AlipayHK／微信／Mox／HSBC／中銀／恒生、退款回贈
/// 推廣 OTP、CNY/JPY/VND/KWD、.50、千分位逗號）喺
/// Linux 用真 parser compile 跑過。唯一真 bug：VND／IDR
/// 本地點千分位（1.500.000）以前成條搵唔到金額被忽略，
/// 而家格式 G/G2 認到；其餘 fail 係既有設計（零小數
/// 貨幣帶小數標待確認、股票買入當轉賬、定期本息分拆
/// 只入本金轉賬），喺度鎖定行為唔好靜靜雞變。
final class OvernightRound21ParserFuzzTests: XCTestCase {

    private func parsed(_ message: String,
                        file: StaticString = #filePath,
                        line: UInt = #line) -> ParsedTransaction {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            return txn
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)",
                    file: file, line: line)
            return ParsedTransaction(
                amountMinor: -1, currencyCode: "", direction: .expense,
                merchant: "", category: .other, cardLast4: nil,
                needsReview: true, reviewReasons: [], fingerprint: "",
                accountName: "", destinationAccount: "", hkdMinor: 0)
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

    // MARK: - Round21 fix：VND／IDR 點千分位

    func testDotThousandsVNDIDR() {
        let vnd = parsed("簽賬 VND 1.500.000，商戶：河內酒店")
        XCTAssertEqual(vnd.amountMinor, 1_500_000)
        XCTAssertEqual(vnd.currencyCode, "VND")
        XCTAssertEqual(vnd.direction, .expense)
        // 點千分位唔係小數，唔應該標歧義待確認。
        XCTAssertFalse(vnd.needsReview)

        XCTAssertEqual(
            parsed("簽賬 250.000 VND，商戶：咖啡店").amountMinor,
            250_000)
        XCTAssertEqual(
            parsed("簽賬 Rp 250.000，商戶：峇里餐廳").amountMinor,
            250_000)
        XCTAssertEqual(
            parsed("簽賬 IDR 1.250.500，商戶：峇里酒店")
                .currencyCode, "IDR")
        XCTAssertEqual(
            parsed("簽賬 ₫85.000，商戶：咖啡店").amountMinor,
            85_000)
        // 逗號千分位照舊。
        XCTAssertEqual(
            parsed("簽賬 VND 1,500,000，商戶：河內酒店")
                .amountMinor, 1_500_000)
        // parseAmountString 同一約定。
        XCTAssertEqual(
            BankMessageParser.parseAmountString("VND 1.500.000")?
                .amountMinor, 1_500_000)
        XCTAssertEqual(
            BankMessageParser.parseAmountString("IDR 250.000")?
                .amountMinor, 250_000)
    }

    func testDotThousandsControlsNotRelaxed() {
        // JPY／港幣點係小數點，唔可以讀做千分位。
        assertIgnored("簽賬 JPY 12.800，商戶：便利店")
        assertIgnored("簽賬 HKD 1.500.000，商戶：百佳")
        // 畸形點分組（每組唔係 3 位）成個拒絕，唔截段。
        assertIgnored("簽賬 VND 1.50.000，商戶：咖啡店")
        XCTAssertNil(
            BankMessageParser.parseAmountString("VND 1.50.000"))
        // VND 真小數照舊入帳但標待確認（round4 A11）。
        let decimal = parsed("簽賬 VND 100.50，商戶：咖啡店")
        XCTAssertEqual(decimal.amountMinor, 101)
        XCTAssertTrue(decimal.needsReview)
    }

    // MARK: - 前修復驗證：.50／回贈尾巴

    func testPreviousFixesStillHold() {
        XCTAssertEqual(
            parsed("HSBC: 信用卡簽賬 HKD .50，商戶：百佳")
                .amountMinor, 50)
        XCTAssertEqual(
            parsed("簽賬 KWD .500，商戶：IKEA").amountMinor, 500)
        let cashbackTail = parsed(
            "HSBC信用卡簽賬 HKD 1,288.00，商戶：Apple Store，"
            + "已獲回贈 HKD 25.76。條款及細則適用。")
        XCTAssertEqual(cashbackTail.amountMinor, 128_800)
        XCTAssertEqual(cashbackTail.direction, .expense)
        let mox = parsed(
            "Mox Card 簽賬 HKD 148.00，商戶：HKTVmall，"
            + "賺取 1% 現金回贈 HKD 1.48")
        XCTAssertEqual(mox.amountMinor, 14_800)
        XCTAssertEqual(mox.direction, .expense)
    }

    // MARK: - 新 corpus 代表案例

    func testOctopusMTR() {
        let fare = parsed("八達通：你已於港鐵站扣款 HK$12.50，餘額 HK$87.30")
        XCTAssertEqual(fare.amountMinor, 1_250)
        XCTAssertEqual(fare.direction, .expense)
        let topUp = parsed("八達通自動增值成功：增值金額 HK$250.00，餘額 HK$337.30")
        XCTAssertEqual(topUp.amountMinor, 25_000)
        XCTAssertEqual(topUp.direction, .transfer)
        assertIgnored("八達通餘額不足，現時餘額 HK$3.20，請盡快增值")
        let subsidy = parsed("八達通交通津貼 HK$42.60 已存入你嘅八達通")
        XCTAssertEqual(subsidy.amountMinor, 4_260)
        XCTAssertEqual(subsidy.direction, .income)
    }

    func testFPSPayMeWallets() {
        XCTAssertEqual(
            parsed("轉數快：你收到 HK$1,000.00，付款人：李小明，已存入戶口")
                .direction, .income)
        assertIgnored("轉數快付款請求：陳大文要求你支付 HK$300.00，請於3日內確認")
        assertIgnored("轉數快轉賬 HK$10,000.00 失敗，戶口結餘不足")
        XCTAssertEqual(
            parsed("PayMe：阿May 俾咗 HK$120.00 你，已存入 PayMe 戶口")
                .direction, .income)
        assertIgnored("PayMe 優惠：消費滿 HK$100 即減 HK$20，優惠期至月底，條款及細則適用")
        XCTAssertEqual(
            parsed("支付寶香港：付款成功 HK$45.50，商戶：大家樂")
                .amountMinor, 4_550)
        XCTAssertEqual(
            parsed("微信紅包：你收到 HK$88.00 紅包，已存入零錢")
                .direction, .income)
        assertIgnored("微信支付：你向好友發出 HK$200.00 紅包，待對方領取")
    }

    func testBanksRefundPromoOTP() {
        XCTAssertEqual(
            parsed("Mox：薪金 HKD 28,000.00 已存入你的戶口")
                .direction, .income)
        assertIgnored("HSBC: 信用卡最低還款額 HKD 250.00，到期日 2026-12-28，請準時還款")
        assertIgnored("HSBC: 一次性密碼 739201，於3分鐘內有效，切勿透露")
        XCTAssertEqual(
            parsed("中銀香港：賬戶扣款 HKD 1,200.00，商戶：中電")
                .amountMinor, 120_000)
        assertIgnored("恒生銀行：你的賬戶結餘為 HKD 66,888.00")
        let refund = parsed("信用卡退款 HKD 299.00 已退回你的信用卡戶口，商戶：Zalora")
        XCTAssertEqual(refund.amountMinor, 29_900)
        XCTAssertEqual(refund.direction, .income)
        assertIgnored("簽賬回贈推廣：簽賬滿 HKD 5,000 可獲 HKD 500 回贈，立即登記，優惠期有限，條款及細則適用")
        assertIgnored("驗證碼 112233：你正在進行 HKD 2,000.00 網上付款，請輸入驗證碼確認")
        assertIgnored("你的戶口已被凍結，請點擊連結驗證身份並支付 HKD 100 解凍費")
    }

    func testCurrencyAmountsAndCommas() {
        XCTAssertEqual(
            parsed("簽賬 CNY 1,288.50，商戶：淘寶").amountMinor,
            128_850)
        let jpy = parsed("簽賬 JPY 12,800，商戶：Bic Camera，折合 HKD 665.60")
        XCTAssertEqual(jpy.amountMinor, 12_800)
        XCTAssertEqual(jpy.hkdMinor, 66_560)
        XCTAssertEqual(
            parsed("簽賬 KWD 12.345，商戶：機場免稅店")
                .amountMinor, 12_345)
        XCTAssertEqual(
            parsed("簽賬 HKD 1,234,567.89，商戶：珠寶行")
                .amountMinor, 123_456_789)
        // 畸形逗號分組成個拒絕，唔截段誤讀。
        assertIgnored("簽賬 HKD 12,34.50，商戶：百佳")
        assertIgnored("簽賬 HKD 1,23,456.00，商戶：百佳")
        XCTAssertEqual(
            parsed("簽賬 HKD .99，商戶：百佳").amountMinor, 99)
    }
}
