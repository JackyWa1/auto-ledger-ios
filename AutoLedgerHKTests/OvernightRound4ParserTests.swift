import XCTest
@testable import AutoLedgerHK

/// Overnight round4 parser fuzz 修復回歸測試（Part A 剩餘
/// P1/P2 + 新變體）：A6 花唄批核、A7 自動增值設定、A8 折合
/// 裸約／比例、A9 豁免、A10 未來派發、A11 零小數貨幣小數、
/// A12 後綴貨幣、A13 ¥ 語境、A14 手續費行先；新：基金贖回
/// 申請、保險索償申請已提交、定期存款將於到期。
final class OvernightRound4ParserTests: XCTestCase {

    private func assertIgnored(_ message: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        if case .transaction(let txn) = BankMessageParser.parse(message) {
            XCTFail("應該忽略「\(message)」，實際入帳 "
                    + "\(txn.currencyCode) \(txn.amountMinor)",
                    file: file, line: line)
        }
    }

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

    // MARK: - A6 花唄／借唄批核

    func testHuabeiApprovalIgnored() {
        assertIgnored("AlipayHK: 花唄額度已批核 HKD 10,000.00")
        assertIgnored("AlipayHK: 借唄額度已批核 HKD 10,000.00")
        // 簡體花呗經詞組正規化一樣認到。
        assertIgnored("AlipayHK: 花呗额度已批核 HKD 10,000.00")
        // 真付款完成照入帳。
        XCTAssertEqual(
            parsed("AlipayHK: 花唄付款成功 HKD 88.00，商戶：麥當勞")
                .amountMinor, 8800)
    }

    // MARK: - A7 自動增值設定

    func testAutoTopUpSetupIgnored() {
        assertIgnored("八達通自動增值已設定，每次增值 HKD 500.00")
        assertIgnored("PayMe自動增值已設定，增值金額 HKD 200.00")
        // 真增值成功照入帳。
        XCTAssertEqual(
            parsed("八達通自動增值成功 HKD 500.00").amountMinor, 50000)
    }

    // MARK: - A9 費用豁免

    func testWaivedChargesIgnored() {
        assertIgnored("HSBC: 閣下信用卡利息 HKD 123.45 已獲豁免")
        assertIgnored("HSBC: 手續費 HKD 50.00 已獲豁免")
        assertIgnored("HSBC: 信用卡年費 HKD 1,800.00 已獲豁免")
        // 真簽賬順帶提豁免，入簽賬嗰筆唔好成條吞。
        XCTAssertEqual(
            parsed("HSBC: 閣下於百佳簽賬 HKD 100.00，信用卡利息 HKD 10.00 已獲豁免")
                .amountMinor, 10000)
    }

    // MARK: - A10 未來派發／退回

    func testFuturePayoutIgnored() {
        assertIgnored("富途: 股息 HKD 500.00 將於1月15日派發")
        assertIgnored("HSBC: 退款 HKD 59.00 將於3日內退回信用卡")
        // 已入賬照入收入。
        let txn = parsed("股息 HKD 500.00 已入賬")
        XCTAssertEqual(txn.amountMinor, 50000)
        XCTAssertEqual(txn.direction, .income)
    }

    // MARK: - A12 後綴貨幣／蚊

    func testSuffixCurrencyAmounts() {
        let rp = parsed("簽賬 500,000 Rp，商戶：JAKARTA STORE")
        XCTAssertEqual(rp.currencyCode, "IDR")
        XCTAssertEqual(rp.amountMinor, 500000)
        let rm = parsed("簽賬 50.00 RM，商戶：KL STORE")
        XCTAssertEqual(rm.currencyCode, "MYR")
        XCTAssertEqual(rm.amountMinor, 5000)
        let hk = parsed("簽賬 100.00 HK$，商戶：百佳")
        XCTAssertEqual(hk.currencyCode, "HKD")
        XCTAssertEqual(hk.amountMinor, 10000)
        // 廣東話簡寫「100蚊」入帳但標待確認（貨幣假設）。
        let man = parsed("百佳 100蚊")
        XCTAssertEqual(man.currencyCode, "HKD")
        XCTAssertEqual(man.amountMinor, 10000)
        XCTAssertTrue(man.needsReview)
    }

    // MARK: - A13 ¥ 語境

    func testYenContextResolution() {
        let cny = parsed("HSBC: 簽賬 ¥910.00，商戶：SHENZHEN STORE，人民幣結算")
        XCTAssertEqual(cny.currencyCode, "CNY")
        XCTAssertEqual(cny.amountMinor, 91000)
        let jpy = parsed("HSBC: 簽賬 ¥12,800，商戶：TOKYO STORE，日圓結算")
        XCTAssertEqual(jpy.currencyCode, "JPY")
        XCTAssertEqual(jpy.amountMinor, 12800)
        // 冇語境保持日圓＋待確認。
        let bare = parsed("HSBC: 簽賬 ¥12,800，商戶：TOKYO STORE")
        XCTAssertEqual(bare.currencyCode, "JPY")
        XCTAssertTrue(bare.needsReview)
    }

    // MARK: - A11 零小數貨幣帶小數

    func testZeroDecimalFractionFlagged() {
        let frac = parsed("簽賬 JPY 12,800.50，商戶：TOKYO STORE")
        XCTAssertEqual(frac.currencyCode, "JPY")
        XCTAssertTrue(frac.needsReview)
        let whole = parsed("簽賬 JPY 12,800.00，商戶：TOKYO STORE")
        XCTAssertEqual(whole.amountMinor, 12800)
        XCTAssertFalse(whole.needsReview)
    }

    // MARK: - A14 手續費行先

    func testFeeFirstPicksSpendAmount() {
        XCTAssertEqual(
            parsed("HSBC: 外幣簽賬手續費 HKD 2.00，簽賬 HKD 100.00，商戶：APPLE")
                .amountMinor, 10000)
        // 純手續費訊息照入帳，唔俾降分吞咗。
        XCTAssertEqual(
            parsed("電匯手續費 HKD 150.00 已扣賬").amountMinor, 15000)
    }

    // MARK: - A8 折合等值

    func testEquivalentHKDGuards() {
        // 正常折合照存 hkdMinor。
        let ok = parsed("簽賬 JPY 12,800，折合 HKD 665.60，商戶：TOKYO STORE")
        XCTAssertEqual(ok.currencyCode, "JPY")
        XCTAssertEqual(ok.hkdMinor, 66560)
        // （約 …）貼住金額一樣係折合標籤。
        let approx = parsed("簽賬 JPY 12,800（約 HKD 665.60），商戶：TOKYO STORE")
        XCTAssertEqual(approx.hkdMinor, 66560)
        // 合約入面嘅「約」唔係折合，唔好存做 hkdMinor。
        let contract = parsed("簽賬 JPY 12,800，合約 HKD 665.60，商戶：TOKYO STORE")
        XCTAssertEqual(contract.hkdMinor, 0)
        // 折合打錯一位數（10 倍）唔靜默存入，標待確認。
        let typo = parsed("簽賬 JPY 12,800，折合 HKD 66,560.00，商戶：TOKYO STORE")
        XCTAssertEqual(typo.hkdMinor, 0)
        XCTAssertTrue(typo.needsReview)
    }

    // MARK: - 新變體：申請／定期到期

    func testApplicationAndMaturityNoticesIgnored() {
        assertIgnored("基金贖回申請已提交 HKD 20,000.00")
        assertIgnored("保險索償申請已提交 HKD 10,000.00")
        assertIgnored("定期存款 HKD 100,000.00 將於1月1日到期")
        // 完成 controls 照入帳。
        XCTAssertEqual(
            parsed("基金贖回成功 HKD 20,000.00 已入賬").amountMinor,
            2000000)
        XCTAssertEqual(
            parsed("保險賠償 HKD 10,000.00 已存入").amountMinor,
            1000000)
        XCTAssertEqual(
            parsed("定期利息 HKD 1,234.56 已入賬").amountMinor, 123456)
        // 信用卡將於到期唔誤殺同訊息真簽賬（既有行為）。
        XCTAssertEqual(
            parsed("閣下信用卡將於2027年12月到期，於百佳簽賬 HKD 100.00")
                .amountMinor, 10000)
    }

    // MARK: - 方向 controls（fuzz 對照）

    func testDirectionControls() {
        let payme = parsed("PayMe: 你收到 HKD 200.00，來自 CHAN TAI MAN")
        XCTAssertEqual(payme.direction, .income)
        XCTAssertEqual(payme.amountMinor, 20000)
        let fps = parsed("轉數快收款成功 HKD 12,000.00，付款人：CHAN TAI MAN")
        XCTAssertEqual(fps.direction, .income)
        let fpsOut = parsed("轉數快付款成功 HKD 12,000.00，收款人：CHAN TAI MAN")
        XCTAssertEqual(fpsOut.direction, .expense)
    }
}
