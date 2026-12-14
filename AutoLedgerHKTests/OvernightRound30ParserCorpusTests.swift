import XCTest
@testable import AutoLedgerHK

/// Overnight round30 parser HK corpus expansion 2（本地，未 push）：
/// 銀行／電訊／公用事業／交通／保險／稅務差餉，繁體＋簡體＋英文
/// 共 157 條合成訊息喺 Linux 用真 parser compile 跑過（harness
/// 見 hidden_files/r30-harness；巨型關鍵字表要機械轉 closure-append
/// 形式先過到 Linux swiftc solver timeout，語意不變）。
/// 修咗：賬單發出／到期／欠繳／續保提醒當已付入帳（多數冇待確認）、
/// 英文貸款批核當支出、最高罰款／預估車費／結餘不足請增值入帳、
/// 費用已扣除／轉賬俾人／轉賬至你的戶口／八達通扣款方向跌轉賬、
/// 税局 payment received 方向、簡體已缴纳唔認、金額夾喺動詞同
/// 「失敗」中間唔中失敗 guard、簽賬＋商戶標籤＋回贈尾巴當推廣、
/// 紅包待對方領取當支出。¥ 統一 JPY＋待確認、預付增值當轉賬、
/// 差餉＋地租雙金額揀第一個＋待確認係既有設計，唔喺度改。
final class OvernightRound30ParserCorpusTests: XCTestCase {

    private func assertCase(_ message: String, _ direction: TransactionDirection,
                            _ currency: String, _ amountMinor: Int,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            XCTAssertEqual(txn.direction, direction, message, file: file, line: line)
            XCTAssertEqual(txn.currencyCode, currency, message, file: file, line: line)
            XCTAssertEqual(txn.amountMinor, amountMinor, message, file: file, line: line)
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)", file: file, line: line)
        }
    }

    private func assertIgnored(_ message: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        if case .transaction(let txn) = BankMessageParser.parse(message) {
            XCTFail("應該忽略「\(message)」，實際入帳 "
                    + "\(txn.currencyCode) \(txn.amountMinor) \(txn.direction)",
                    file: file, line: line)
        }
    }


    func testBanksTraditionalSimplifiedEnglish() {
        assertCase("渣打銀行：自動轉賬扣款 HKD 1,250.00（管理費），交易成功", .expense, "HKD", 125000)
        assertCase("星展銀行：薪金 HKD 45,000.00 已存入你的戶口", .income, "HKD", 4500000)
        assertCase("眾安銀行：你已轉賬 HKD 800.00 俾阿強，交易成功", .expense, "HKD", 80000)
        assertCase("螞蟻銀行：轉賬 HKD 1,500.00 至你的戶口已完成", .income, "HKD", 150000)
        assertCase("HSBC：支票存入 HKD 20,000.00 已入賬", .income, "HKD", 2000000)
        assertCase("HSBC：戶口服務月費 HKD 60.00 已扣除", .expense, "HKD", 6000)
        assertIgnored("星展銀行：你的月結單已備妥，結欠 HKD 12,345.67")
        assertIgnored("恒生銀行：按揭貸款申請已批核，貸款額 HKD 4,500,000.00")
        assertCase("中国银行：您的账户已存入工资 HKD 38,000.00", .income, "HKD", 3800000)
        assertCase("建设银行：自动扣款 HKD 2,500.00（房贷还款）成功", .expense, "HKD", 250000)
        assertCase("Standard Chartered: Salary HKD 52,000.00 credited to your account", .income, "HKD", 5200000)
        assertCase("BEA: Monthly account fee HKD 50.00 has been debited from your account", .expense, "HKD", 5000)
        assertIgnored("ZA Bank: Your loan application is approved. Loan amount HKD 200,000.00")
        assertCase("轉賬 HKD 500.00 俾自己戶口成功", .transfer, "HKD", 50000)
        assertCase("你已轉賬 HKD 500.00 至你的戶口", .transfer, "HKD", 50000)
        assertCase("HSBC: 信用卡還款 HKD 8,000.00 已扣除", .transfer, "HKD", 800000)
        assertCase("ZA Bank: Loan repayment HKD 5,432.10 debited from your account", .expense, "HKD", 543210)
    }

    func testTelecomUtilitiesBillDueVsPaid() {
        assertCase("CSL：你的流動電話月費 HKD 298.00 已透過自動轉賬扣除", .expense, "HKD", 29800)
        assertIgnored("1O1O：賬單已發出，金額 HKD 468.00，到期日 2027-01-10，請準時繳費")
        assertCase("數碼通：月費 HKD 248.00 已成功扣除，謝謝", .expense, "HKD", 24800)
        assertCase("香港寬頻：寬頻月費 HKD 168.00 已自動扣除", .expense, "HKD", 16800)
        assertCase("數碼通：按金 HKD 500.00 已退回你的信用卡戶口", .income, "HKD", 50000)
        assertCase("中国移动：话费充值成功 ¥100.00，余额 ¥86.50", .expense, "CNY", 10000) // round65：內地 ¥ 係人民幣
        assertCase("SmarTone: Your monthly fee HKD 328.00 has been debited via autopay", .expense, "HKD", 32800)
        assertIgnored("HKBN: Broadband bill HKD 188.00 is due on 2027-01-15. Please pay on time.")
        assertCase("中電：電費 HKD 642.30 已透過自動轉賬扣除", .expense, "HKD", 64230)
        assertIgnored("港燈：你的電費賬單金額為 HKD 518.60，到期日 2027-01-08")
        assertCase("港燈：電費 HKD 518.60 已成功繳付，謝謝", .expense, "HKD", 51860)
        assertIgnored("中華煤氣：賬單已發出，金額 HKD 310.20，請準時繳費")
        assertCase("水務署：水費及排污費 HKD 145.80 已透過自動轉賬扣除", .expense, "HKD", 14580)
        assertIgnored("水務署：你的水費賬單為 HKD 98.50，到期繳款日 2027-01-20")
        assertCase("中電：電費補貼 HKD 1,000.00 已存入你的電力賬戶", .income, "HKD", 100000)
        assertCase("CLP: Electricity bill HKD 720.10 has been paid via autopay", .expense, "HKD", 72010)
        assertIgnored("HK Electric: Your bill of HKD 456.70 is due on 2027-01-09")
        assertCase("港燈：電費賬單 HKD 518.60 已扣除，到期日 2027-01-08", .expense, "HKD", 51860)
        assertCase("HKBN: Broadband bill HKD 188.00 paid via autopay, due 2027-01-15", .expense, "HKD", 18800)
    }

    func testTransportInsuranceTaxRates() {
        assertCase("港鐵：車費 HKD 15.50 已由八達通扣除，餘額 HKD 92.00", .expense, "HKD", 1550)
        assertCase("Uber：行程費用 HKD 142.00 已從你的信用卡扣除", .expense, "HKD", 14200)
        assertCase("易通行：隧道費 HKD 30.00 已自動扣除", .expense, "HKD", 3000)
        assertCase("國泰航空：機票 HKD 3,280.00 付款成功，訂票編號 ABC123", .expense, "HKD", 328000)
        assertCase("八達通：公共交通費用補貼 HKD 66.20 已存入你的八達通", .income, "HKD", 6620)
        assertIgnored("Uber：預估車費 HKD 120.00 至 HKD 150.00，確認行程後收取")
        assertIgnored("易通行：你的賬戶結餘不足，請增值 HKD 200.00 以繳付隧道費")
        assertCase("MTR: Fare HKD 12.90 deducted from your Octopus", .expense, "HKD", 1290)
        assertCase("保誠保險：保費 HKD 2,850.00 已透過自動轉賬扣除", .expense, "HKD", 285000)
        assertCase("友邦保險：索償款項 HKD 18,500.00 已存入你的銀行戶口", .income, "HKD", 1850000)
        assertIgnored("保誠保險：你的保單將於下月續期，保費 HKD 2,850.00，請確保戶口結餘充足")
        assertIgnored("宏利：保單已失效，欠繳保費 HKD 1,240.60，請盡快繳付以恢復保障")
        assertCase("Prudential: Premium HKD 3,120.00 has been debited via autopay", .expense, "HKD", 312000)
        assertCase("Manulife: Claim payment HKD 9,800.00 credited to your bank account", .income, "HKD", 980000)
        assertIgnored("AIA: Your policy renewal premium is HKD 2,450.00, due on 2027-02-01")
        assertCase("保誠保險：保費 HKD 2,850.00 已扣除，保單續期成功", .expense, "HKD", 285000)
        assertCase("稅務局：薪俸稅 HKD 24,860.00 已成功繳付，謝謝", .expense, "HKD", 2486000)
        assertIgnored("稅務局：你的薪俸稅評稅通知書已發出，應繳稅款 HKD 24,860.00")
        assertCase("稅務局：退稅 HKD 3,215.00 已存入你的銀行戶口", .income, "HKD", 321500)
        assertCase("差餉物業估價署：差餉 HKD 2,480.00 已成功繳付", .expense, "HKD", 248000)
        assertIgnored("差餉物業估價署：差餉及地租賬單金額 HKD 3,720.00，到期日 2027-01-31")
        assertIgnored("稅務局提醒：請於限期前提交報稅表，逾期最高罰款 HKD 10,000.00")
        assertCase("税务局：个人所得税 ¥8,640.00 已缴纳成功", .expense, "CNY", 864000) // round65：內地 ¥ 係人民幣
        assertCase("Inland Revenue Department: Salaries tax HKD 31,520.00 payment received. Thank you.", .expense, "HKD", 3152000)
        assertCase("Rating and Valuation Department: Rates HKD 2,640.00 paid successfully", .expense, "HKD", 264000)
        assertIgnored("RVD: Your rates and government rent bill is HKD 3,960.00, due 2027-01-31")
        assertIgnored("IRD: Your tax return is due soon. Maximum penalty HKD 10,000.00 for late filing.")
    }

    func testRound21ClearBugRegressions() {
        // r21 corpus 遺留清楚 bug（今輪一齊修）：
        assertCase("HSBC信用卡簽賬 HKD 1,288.00，商戶：Apple Store，已獲回贈 HKD 25.76。條款及細則適用。", .expense, "HKD", 128800)
        assertCase("八達通扣款 HK$0.50（轉乘優惠後），餘額 HK$10.00", .expense, "HKD", 50)
        assertIgnored("轉數快轉賬 HK$10,000.00 失敗，戶口結餘不足")
        assertIgnored("微信支付：你向好友發出 HK$200.00 紅包，待對方領取")
        assertCase("PayMe 分賬：你已俾 HK$75.00 阿May（晚飯分賬）", .expense, "HKD", 7500)
    }
}
