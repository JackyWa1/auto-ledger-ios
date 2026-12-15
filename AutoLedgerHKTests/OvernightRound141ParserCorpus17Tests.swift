import XCTest
@testable import AutoLedgerHK

/// Round141 parser corpus17（本地，未 push，未 bump 版號）：
/// 新 HK 訊息 fuzz 68 條（金額陷阱／方向陷阱／未郁錢／
/// 完成偽裝／control），Linux 真 parser compile 跑過
/// （harness 見 hidden_files/r141-harness），web mirror
/// 同步 68/68。修咗：年費已扣除夾豁免退回將於下月入賬
/// 拗轉賬、酒店已預付夾入住時需付按金揀按金額、貸款
/// 已存入夾每月還款揀還款額兼拗轉賬、已退回按金俾租客
/// 拗收入、你已賠付俾對方跌轉賬、額度尚餘／每月還款
/// 將於下月開始／預約成功到場時繳付／機票價格下降立即
/// 預訂／股票指示待成交已取消／分期計劃申請中靜默入帳、
/// 結單 +HKD/-HKD 跌轉賬、酒店按金已扣除俾失敗字眼吞。
/// 外幣兌換當轉賬跟既定設計；web 九貨幣冇 MOP 係既有
/// 設計，corpus 用 EUR/GBP 代替。
final class OvernightRound141ParserCorpus17Tests: XCTestCase {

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


    func testAmountTraps() {
        assertCase("優惠券抵扣 HKD 50.00，實付 HKD 230.00 已由信用卡扣除", .expense, "HKD", 23000) // A01
        assertCase("商品 HKD 200.00，運費 HKD 30.00，合共 HKD 230.00 已付款", .expense, "HKD", 23000) // A02
        assertCase("餐飲 HKD 300.00，小費 HKD 30.00，合共 HKD 330.00 已由信用卡扣除", .expense, "HKD", 33000) // A03
        assertCase("你俾咗 HKD 500.00，消費 HKD 457.50，找續 HKD 42.50", .expense, "HKD", 45750) // A04
        assertCase("薪金 HKD 30,000.00 已入賬，強積金供款 HKD 1,500.00 已扣除", .income, "HKD", 3000000) // A05
        assertCase("股息 HKD 1,200.00 已存入你的戶口，股價 HKD 45.60", .income, "HKD", 120000) // A06
        assertCase("保費 HKD 1,200.00 已自動扣除，保額 HKD 1,000,000.00", .expense, "HKD", 120000) // A07
        assertCase("年費 HKD 1,800.00 已扣除，其後獲豁免退回 HKD 1,800.00 將於下月入賬", .expense, "HKD", 180000) // A08
        assertCase("機票 HKD 2,480.00 已付款，行李費用 HKD 300.00 將於機場收取", .expense, "HKD", 248000) // A09
        assertCase("酒店 HKD 1,600.00 已預付，入住時需付按金 HKD 1,000.00", .expense, "HKD", 160000) // A10
        assertCase("貸款 HKD 100,000.00 已存入你的戶口，每月還款 HKD 4,500.00", .income, "HKD", 10000000) // A11
        assertCase("兌換 USD 100.00，已從戶口扣除 HKD 782.00", .transfer, "HKD", 78200) // A12
    }

    func testDirectionTraps() {
        assertCase("你已收取租客按金 HKD 30,000.00", .income, "HKD", 3000000) // B01
        assertCase("已退回按金 HKD 30,000.00 俾租客", .expense, "HKD", 3000000) // B02
        assertCase("已代朋友付款 HKD 450.00", .expense, "HKD", 45000) // B03
        assertCase("代購收款 HKD 3,500.00 已存入你的戶口", .income, "HKD", 350000) // B04
        assertCase("積分兌換現金回贈 HKD 100.00 已入賬", .income, "HKD", 10000) // B05
        assertCase("退回多繳電費 HKD 320.00 已存入你的戶口", .income, "HKD", 32000) // B06
        assertCase("補繳稅款 HKD 4,200.00 已繳付", .expense, "HKD", 420000) // B07
        assertCase("違例泊車罰款 HKD 320.00 已繳付", .expense, "HKD", 32000) // B08
        assertCase("保險賠償 HKD 5,000.00 已賠付並存入你的戶口", .income, "HKD", 500000) // B09
        assertCase("你已賠付 HKD 5,000.00 俾對方", .expense, "HKD", 500000) // B10
        assertCase("紅包 HKD 500.00 已存入你的錢包", .income, "HKD", 50000) // B11
        assertCase("支票 HKD 8,000.00 已兌現並存入你的戶口", .income, "HKD", 800000) // B12
    }

    func testMoneyNotMoved() {
        assertIgnored("信用卡額度尚餘 HKD 20,000.00，可即時使用") // C01
        assertIgnored("你的積分可兌換 HKD 120.00 現金券，請於到期前兌換") // C02
        assertIgnored("貸款每月還款 HKD 4,500.00，將於下月開始") // C03
        assertIgnored("租金 HKD 15,000.00 將於每月1日自動扣除") // C04
        assertIgnored("預約成功，到場時繳付 HKD 600.00") // C05
        assertIgnored("訂單已確認，貨到付款 HKD 350.00") // C06
        assertIgnored("支票 HKD 8,000.00 待兌現，預計3個工作天入賬") // C07
        assertIgnored("退款 HKD 200.00 已批核，將於7日內退回信用卡") // C08
        assertIgnored("保費 HKD 1,200.00 將於下週自動扣除，請確保戶口有足夠結餘") // C09
        assertIgnored("機票價格下降至 HKD 980.00，立即預訂") // C10
        assertIgnored("戶口結餘 HKD 52,340.10") // C11
        assertIgnored("八達通餘額 HKD 123.40，請及時增值") // C12
        assertIgnored("強積金結餘 HKD 450,000.00，僅供參考") // C13
        assertIgnored("股票買入指示已提交：匯豐100股，每股 HKD 68.50，待成交") // C14
        assertIgnored("賣出指示已取消，預計金額 HKD 6,850.00") // C15
        assertIgnored("分期計劃申請中，購物金額 HKD 9,600.00，待批核") // C16
    }

    func testCompletedDisguised() {
        assertCase("[HSBC] Purchase HKD123.45 at WATSONS on 15DEC, card ending 4321", .expense, "HKD", 12345) // D01
        assertCase("PayMe: You received HKD 250.00 from Chan Tai Man", .income, "HKD", 25000) // D02
        assertCase("PayMe: You paid HKD 85.00 to Starbucks", .expense, "HKD", 8500) // D03
        assertCase("轉數快轉賬 HKD 3,000.00 俾業主成功", .expense, "HKD", 300000) // D04
        assertCase("WeChat Pay HK 付款 HKD 56.00 成功，商戶：麥當勞", .expense, "HKD", 5600) // D05
        assertCase("AlipayHK 已付款 HKD 38.50，商戶：7-Eleven，餘額 HKD 210.00", .expense, "HKD", 3850) // D06
        assertCase("八達通：港鐵車費 -$13.20，餘額 $221.30", .expense, "HKD", 1320) // D07
        assertCase("結單交易：15/12 電費 -HKD 456.78", .expense, "HKD", 45678) // D08
        assertCase("結單交易：15/12 轉賬 +HKD 2,000.00", .income, "HKD", 200000) // D09
        assertCase("深圳消費 ¥128.00 已由信用卡扣除", .expense, "CNY", 12800) // D10
        assertCase("巴黎消費 EUR 60.00 已由信用卡扣除", .expense, "EUR", 6000) // D11
        assertCase("台北消費 TWD 1,200 已由信用卡扣除", .expense, "TWD", 120000) // D12
        assertCase("曼谷消費 THB 850.00 已由信用卡扣除", .expense, "THB", 85000) // D13
        assertCase("首爾消費 KRW 45,000 已由信用卡扣除", .expense, "KRW", 45000) // D14
        assertCase("港幣五百元已存入你的戶口", .income, "HKD", 50000) // D15
        assertCase("免費試用結束，月費 HKD 98.00 已扣除", .expense, "HKD", 9800) // D16
    }

    func testControls() {
        assertCase("惠康簽賬 HKD 286.40 已扣除，信用卡額度尚餘 HKD 20,000.00", .expense, "HKD", 28640) // E01
        assertCase("預約成功，按金 HKD 200.00 已付款，尾數到場時繳付", .expense, "HKD", 20000) // E02
        assertCase("股票買入已成交，成交金額 HKD 6,850.00 已從戶口扣除", .transfer, "HKD", 685000) // E03
        assertCase("分期計劃首期 HKD 800.00 已扣除，購物金額 HKD 9,600.00", .expense, "HKD", 80000) // E04
        assertCase("機票 HKD 980.00 已付款成功", .expense, "HKD", 98000) // E05
        assertCase("貸款還款 HKD 4,500.00 已扣除", .expense, "HKD", 450000) // E06
        assertCase("年費 HKD 1,800.00 已扣除", .expense, "HKD", 180000) // E07
        assertCase("按金 HKD 30,000.00 已退回你的戶口", .income, "HKD", 3000000) // E08
        assertCase("酒店按金 HKD 1,000.00 已扣除", .expense, "HKD", 100000) // E09
        assertCase("結單交易：15/12 轉賬 -HKD 2,000.00", .expense, "HKD", 200000) // E10
        assertCase("倫敦消費 GBP 45.00 已付款成功", .expense, "GBP", 4500) // E11
        assertCase("賣出股票已成交，款項 HKD 6,850.00 已存入你的戶口", .transfer, "HKD", 685000) // E12
    }
}
