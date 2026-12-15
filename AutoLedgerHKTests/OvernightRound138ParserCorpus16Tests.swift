import XCTest
@testable import AutoLedgerHK

/// Overnight round138 parser corpus16（本地，未 push）：
/// 金額陷阱／方向陷阱／未郁錢／完成偽裝共 40 條合成
/// HK 訊息，Linux 真 parser compile 跑過（harness 見
/// hidden_files/r138-harness），web mirror 同步 40/40。
/// 修咗：折後實付已由信用卡扣除俾推廣吞、車費已扣除
/// 夾自動增值上限俾 eDDA 守衛吞／拗增值轉賬、分期
/// 總額贏首期、聚餐合共贏你嗰份、平台出售收入夾佣金
/// 已扣除揀佣金額、朋友還款存入錢包拗信用卡轉賬、
/// 轉賬金額待處理預計到賬當收入。DCC 港幣結算入
/// HKD 392.50 跟 round73 既定規則。JPY 零小數位。
final class OvernightRound138ParserCorpus16Tests: XCTestCase {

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
        assertCase("惠康超市簽賬 HKD 286.40 已扣除，信用卡可用額度 HKD 48,713.60", .expense, "HKD", 28640) // A01
        assertCase("PayMe 付款成功 HKD 120.00 俾茶餐廳，錢包結餘 HKD 1,880.00", .expense, "HKD", 12000) // A02
        assertCase("原價 HKD 1,299.00，折後實付 HKD 899.00 已由信用卡扣除", .expense, "HKD", 89900) // A03
        assertCase("分期購物總額 HKD 12,000.00，首期 HKD 1,000.00 已扣除，其餘分11期", .expense, "HKD", 100000) // A04
        assertCase("海外簽賬 USD 50.00，港幣結算 HKD 392.50 已扣賬", .expense, "HKD", 39250) // A05
        assertCase("聚餐合共 HKD 960.00，你嗰份 HKD 240.00 已透過轉數快支付", .expense, "HKD", 24000) // A06
        assertCase("訂金 HKD 500.00 已付款，尾數 HKD 2,500.00 完成後支付", .expense, "HKD", 50000) // A07
        assertCase("簽賬 HKD 2,000.00 已扣除，獲現金回贈 HKD 40.00 將於下月入賬", .expense, "HKD", 200000) // A08
        assertCase("八達通車費 HKD 15.50 已扣除，餘額 HKD 234.50，自動增值上限 HKD 250.00", .expense, "HKD", 1550) // A09
        assertCase("退款 HKD 180.00 已退回信用卡，原簽賬 HKD 1,800.00", .income, "HKD", 18000) // A10
    }

    func testDirectionTraps() {
        assertCase("買家退貨，你已退款 HKD 650.00 退回買家戶口", .expense, "HKD", 65000) // B01
        assertCase("租金收入 HKD 15,000.00 已存入你的戶口", .income, "HKD", 1500000) // B02
        assertCase("外傭人工 HKD 4,990.00 已透過轉數快支付", .expense, "HKD", 499000) // B03
        assertCase("公司報銷 HKD 920.00 已存入你的戶口，之前墊付 HKD 920.00", .income, "HKD", 92000) // B04
        assertCase("平台出售收入 HKD 3,200.00 已存入，平台佣金 HKD 160.00 已扣除", .income, "HKD", 320000) // B05
        assertCase("爭議不成立，暫時退款 HKD 780.00 已從你的戶口扣除", .expense, "HKD", 78000) // B06
        assertCase("信用卡利息 HKD 312.45 已扣賬", .expense, "HKD", 31245) // B07
        assertCase("存款利息 HKD 128.60 已入賬", .income, "HKD", 12860) // B08
        assertCase("稅務局退稅 HKD 2,340.00 已存入你的戶口", .income, "HKD", 234000) // B09
        assertCase("朋友還款 HKD 500.00 已透過 PayMe 存入你的錢包", .income, "HKD", 50000) // B10
    }

    func testMoneyNotMoved() {
        assertIgnored("裝修報價 HKD 88,000.00，報價有效期7日，請確認後付訂金") // C01
        assertIgnored("信用卡結單應繳 HKD 6,432.10，最低還款額 HKD 320.00，請於到期日前繳付") // C02
        assertIgnored("酒店預授權凍結 HKD 2,000.00，退房後解除") // C03
        assertIgnored("轉賬 HKD 5,000.00 待處理，預計明日到賬") // C04
        assertIgnored("付款 HKD 399.00 失敗，戶口未有扣賬，請重試") // C05
        assertIgnored("自動轉賬將於明日扣除管理費 HKD 1,850.00") // C06
        assertIgnored("你符合貸款資格，最高可借 HKD 200,000.00，立即申請") // C07
        assertIgnored("免費試用將於3日後結束，之後月費 HKD 78.00") // C08
        assertIgnored("機票價格提示：台北來回 HKD 1,280.00 起，立即預訂") // C09
        assertIgnored("驗證碼 483920，你正進行 HKD 9,999.00 轉賬，請勿透露") // C10
    }

    func testCompletedDisguised() {
        assertCase("HSBC: HKD 456.00 debited from your account for PARKnSHOP purchase", .expense, "HKD", 45600) // D01
        assertCase("支付宝付款成功 CNY 88.00，商户：深圳地铁", .expense, "CNY", 8800) // D02
        assertCase("轉數快收款成功 HKD 1,200.00，已存入你的戶口", .income, "HKD", 120000) // D03
        assertCase("八達通增值 HKD 300.00 成功，已由信用卡轉賬", .transfer, "HKD", 30000) // D04
        assertCase("信用卡還款 HKD 6,432.10 已成功繳付", .transfer, "HKD", 643210) // D05
        assertCase("東京藥妝店簽賬 JPY 8,450 已由信用卡扣除", .expense, "JPY", 8450) // D06
        assertCase("由儲蓄戶口轉賬 HKD 10,000.00 至自己投資戶口成功", .transfer, "HKD", 1000000) // D07
        assertCase("Mox: cashback HKD 66.00 credited to your account", .income, "HKD", 6600) // D08
        assertCase("結單交易：15/12 惠康 HKD 286.40 DR", .expense, "HKD", 28640) // D09
        assertCase("結單交易：16/12 薪金 HKD 28,000.00 CR", .income, "HKD", 2800000) // D10
    }
}
