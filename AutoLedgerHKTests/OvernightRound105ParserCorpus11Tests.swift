import XCTest
@testable import AutoLedgerHK

/// Overnight round105 parser corpus11（本地，未 push）：
/// 公用事業賬單明細／八達通港鐵／外賣／電商／銀行收費
/// 利息／貸款按揭／強積金／保險保費／政府共 180 條合成
/// 訊息喺 Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r105-harness）。修咗：下期電費估算、八達
/// 通增值失敗、外賣送達時才付款／已接單預計送達、按揭
/// 供款將增加、強積金組合價值約／供款上限、寬免差餉
/// 上限將抵扣靜默入帳；電費預繳當收入、路由器按金已
/// 扣除當收入、數據增值包跌轉賬、外賣回贈已存入當支出、
/// 平台佣金從銷售款項扣除當薪金收入、還款罰息附加費跌
/// 轉賬、強積金供款已繳付／已存入強積金戶口當支出、
/// 強積金轉移新受託人當收入、水費排污費合共揀錯分項、
/// 外賣會員月費已自動扣除夾優惠當推廣忽略。
final class OvernightRound105ParserCorpus11Tests: XCTestCase {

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


    func testUtilitiesDetail() {
        assertCase("中電電費連燃料調整費合共 HKD 812.40，已透過自動轉賬扣除", .expense, "HKD", 81240) // UT01
        assertCase("水務署水費 HKD 132.60 及排污費 HKD 88.40，合共 HKD 221.00 已自動扣除", .expense, "HKD", 22100) // UT02
        assertCase("煤氣按金 HKD 600.00 已退回你的銀行戶口", .income, "HKD", 60000) // UT03
        assertCase("香港寬頻安裝費及首月月費 HKD 466.00 已付款成功", .expense, "HKD", 46600) // UT04
        assertCase("流動電話月費連漫遊收費 HKD 438.50 已由信用卡扣除", .expense, "HKD", 43850) // UT05
        assertCase("港燈電費補貼 HKD 300.00 已抵扣你的電力賬戶", .income, "HKD", 30000) // UT06
        assertCase("電費預繳 HKD 1,000.00 已存入你的電力賬戶，作日後抵扣", .transfer, "HKD", 100000) // UT07
        assertCase("寬頻服務多收月費，退款 HKD 168.00 已退回你的信用卡", .income, "HKD", 16800) // UT08
        assertCase("新開電費戶口按金 HKD 950.00 已繳付成功", .expense, "HKD", 95000) // UT09
        assertCase("煤氣爐維修及零件費 HKD 720.00 已付款，維修完成", .expense, "HKD", 72000) // UT10
        assertCase("Your electricity bill of HKD 654.20 has been paid successfully", .expense, "HKD", 65420) // UT11
        assertCase("Gas deposit refund HKD 600.00 credited to your bank account", .income, "HKD", 60000) // UT12
        assertCase("寬頻路由器按金 HKD 500.00 已扣除，退還設備時退回", .expense, "HKD", 50000) // UT13
        assertCase("家居電話月費 HKD 98.00 已自動扣除", .expense, "HKD", 9800) // UT14
        assertCase("停電賠償 HKD 200.00 已存入你的電力賬戶", .income, "HKD", 20000) // UT15
        assertCase("流動數據增值包 HKD 68.00 已付款成功，即時生效", .expense, "HKD", 6800) // UT16
        assertIgnored("中電通知：下期電費估算約 HKD 900.00，實際金額以賬單為準") // UT17
        assertIgnored("寬頻合約將於下月到期，續約月費 HKD 198.00，請回覆確認") // UT18
        assertIgnored("自動轉賬繳付電費 HKD 812.40 失敗，戶口結餘不足，未有扣除") // UT19
        assertIgnored("煤氣賬單已發出，金額 HKD 342.80，到期日為本月28日，請準時繳費") // UT20
    }

    func testOctopusMTR() {
        assertCase("八達通港鐵車費扣款 HKD 16.80，餘額 HKD 64.20", .expense, "HKD", 1680) // OC01
        assertCase("八達通自動增值 HKD 250.00 已由銀行戶口扣除，餘額 HKD 314.20", .transfer, "HKD", 25000) // OC02
        assertCase("公共交通費用補貼 HKD 88.40 已存入你的八達通", .income, "HKD", 8840) // OC03
        assertCase("港鐵全月通 HKD 655.00 已付款成功，即日生效", .expense, "HKD", 65500) // OC04
        assertCase("學生八達通續期費 HKD 20.00 已扣除", .expense, "HKD", 2000) // OC05
        assertCase("退回八達通按金及餘額合共 HKD 137.50，已存入你的銀行戶口", .income, "HKD", 13750) // OC06
        assertCase("巴士轉乘優惠後八達通扣款 HKD 4.50，餘額 HKD 59.70", .expense, "HKD", 450) // OC07
        assertCase("MTR fare HKD 12.50 deducted from your Octopus, balance HKD 47.20", .expense, "HKD", 1250) // OC08
        assertCase("八達通銀包轉賬 HKD 150.00 俾同事已成功", .expense, "HKD", 15000) // OC09
        assertCase("遺失八達通補領費 HKD 70.00 已付款成功", .expense, "HKD", 7000) // OC10
        assertCase("的士車費 HKD 92.00 已透過八達通支付", .expense, "HKD", 9200) // OC11
        assertCase("機場快綫車票 HKD 115.00 已付款成功", .expense, "HKD", 11500) // OC12
        assertCase("小巴車費八達通扣款 HKD 7.80，餘額 HKD 39.40", .expense, "HKD", 780) // OC13
        assertCase("八達通增值 HKD 100.00 成功，經轉數快付款", .transfer, "HKD", 10000) // OC14
        assertCase("港鐵車費回贈 HKD 25.00 已存入你的八達通", .income, "HKD", 2500) // OC15
        assertCase("渡輪船費 HKD 14.50 已由八達通扣除", .expense, "HKD", 1450) // OC16
        assertIgnored("八達通自動增值 HKD 250.00 失敗，未有從銀行戶口扣除") // OC17
        assertIgnored("港鐵通知：車費將於下月調整，成人票價加 HKD 0.50") // OC18
        assertIgnored("你的全月通將於3日後到期，續購價 HKD 655.00，請及時購買") // OC19
        assertIgnored("八達通餘額不足，現時餘額 HKD 2.30，請盡快增值") // OC20
    }

    func testFoodDelivery() {
        assertCase("foodpanda 訂單付款成功 HKD 186.00，餐點配送中", .expense, "HKD", 18600) // FD01
        assertCase("Deliveroo 訂單總額 HKD 242.50 已扣除，包括送餐費 HKD 25.00", .expense, "HKD", 24250) // FD02
        assertCase("Keeta 外賣付款 HKD 98.00 已成功，預計30分鐘送達", .expense, "HKD", 9800) // FD03
        assertCase("外賣少送一項，退款 HKD 45.00 已退回你的信用卡", .income, "HKD", 4500) // FD04
        assertCase("取消外賣訂單，退款 HKD 186.00 已退回原付款方式", .income, "HKD", 18600) // FD05
        assertCase("外賣會員月費 HKD 58.00 已自動扣除，免運費優惠生效", .expense, "HKD", 5800) // FD06
        assertCase("送餐員小費 HKD 20.00 已付款成功", .expense, "HKD", 2000) // FD07
        assertCase("Your food delivery order HKD 156.00 has been charged successfully", .expense, "HKD", 15600) // FD08
        assertCase("外賣優惠券抵扣後實付 HKD 72.00，已付款成功", .expense, "HKD", 7200) // FD09
        assertCase("外賣錢包增值 HKD 300.00 成功，餘額 HKD 358.00", .transfer, "HKD", 30000) // FD10
        assertCase("外賣平台回贈 HKD 30.00 已存入你的平台錢包", .income, "HKD", 3000) // FD11
        assertCase("美團外賣訂單 CNY 86.50 已付款成功", .expense, "CNY", 8650) // FD12
        assertCase("外賣訂單追加飲品 HKD 28.00 已扣除", .expense, "HKD", 2800) // FD13
        assertCase("餐廳外賣自取付款 HKD 88.00 已成功", .expense, "HKD", 8800) // FD14
        assertCase("外賣訂單遲送賠償券價值 HKD 50.00 已存入你的賬戶", .income, "HKD", 5000) // FD15
        assertCase("Deliveroo Plus 年費 HKD 588.00 已付款成功", .expense, "HKD", 58800) // FD16
        assertIgnored("你已預訂明日外賣，金額 HKD 210.00，送達時才付款") // FD17
        assertIgnored("外賣訂單已取消，未有收取 HKD 186.00") // FD18
        assertIgnored("餐廳已接單，訂單金額 HKD 156.00，預計45分鐘送達") // FD19
        assertIgnored("會員專享免運費優惠，訂單滿 HKD 120.00 即免送餐費，立即落單") // FD20
    }

    func testECommerce() {
        assertCase("HKTVmall 訂單 HKD 428.00 已付款成功，貨品配送中", .expense, "HKD", 42800) // EC01
        assertCase("淘寶訂單 CNY 359.00 已付款成功", .expense, "CNY", 35900) // EC02
        assertCase("拼多多訂單 CNY 68.90 已扣除", .expense, "CNY", 6890) // EC03
        assertCase("Amazon order USD 79.99 charged successfully", .expense, "USD", 7999) // EC04
        assertCase("順豐速運運費 HKD 52.00 已付款成功", .expense, "HKD", 5200) // EC05
        assertCase("網購退貨退款 HKD 428.00 已退回你的信用卡", .income, "HKD", 42800) // EC06
        assertCase("訂單部分退款 HKD 96.00 已退回原付款方式", .income, "HKD", 9600) // EC07
        assertCase("跨境網購關稅及清關費 HKD 137.40 已扣除", .expense, "HKD", 13740) // EC08
        assertCase("預購訂金 HKD 300.00 已付款，尾數出貨時收取", .expense, "HKD", 30000) // EC09
        assertCase("網購分期首期 HKD 499.00 已扣除，共分12期", .expense, "HKD", 49900) // EC10
        assertCase("Your online order HKD 659.00 has been charged and shipped", .expense, "HKD", 65900) // EC11
        assertCase("電商禮品卡增值 HKD 500.00 成功，餘額 HKD 620.00", .transfer, "HKD", 50000) // EC12
        assertCase("網店銷售款項 HKD 1,280.00 已存入你的銀行戶口", .income, "HKD", 128000) // EC13
        assertCase("平台銷售佣金 HKD 128.00 已從銷售款項扣除", .expense, "HKD", 12800) // EC14
        assertCase("網購運費退款 HKD 52.00 已退回你的錢包", .income, "HKD", 5200) // EC15
        assertCase("eBay purchase USD 45.50 paid successfully", .expense, "USD", 4550) // EC16
        assertIgnored("你的購物車有貨品合共 HKD 659.00，尚未結賬") // EC17
        assertIgnored("價格提示：你關注的貨品減至 HKD 499.00，立即購買") // EC18
        assertIgnored("訂單已發貨，金額 HKD 428.00，貨到付款時收取") // EC19
        assertIgnored("購物積分價值 HKD 80.00 將於本月底到期，請盡快使用") // EC20
    }

    func testBankFeesInterest() {
        assertCase("戶口月費 HKD 50.00 已從你的戶口扣除", .expense, "HKD", 5000) // BF01
        assertCase("透支利息 HKD 186.35 已扣除", .expense, "HKD", 18635) // BF02
        assertCase("信用卡年費 HKD 1,800.00 已扣除", .expense, "HKD", 180000) // BF03
        assertCase("信用卡遲繳費 HKD 230.00 已扣除", .expense, "HKD", 23000) // BF04
        assertCase("存款利息 HKD 412.68 已存入你的儲蓄戶口", .income, "HKD", 41268) // BF05
        assertCase("定期存款利息 HKD 3,250.00 已入賬", .income, "HKD", 325000) // BF06
        assertCase("外幣兌換手續費 HKD 75.00 已扣除", .expense, "HKD", 7500) // BF07
        assertCase("電匯手續費 HKD 220.00 已從戶口扣除", .expense, "HKD", 22000) // BF08
        assertCase("支票簿費用 HKD 30.00 已扣除", .expense, "HKD", 3000) // BF09
        assertCase("現金回贈 HKD 286.00 已存入你的信用卡戶口", .income, "HKD", 28600) // BF10
        assertCase("多收戶口月費已退回 HKD 50.00，已存入你的戶口", .income, "HKD", 5000) // BF11
        assertCase("Service charge HKD 120.00 debited from your account", .expense, "HKD", 12000) // BF12
        assertCase("Interest HKD 518.20 credited to your savings account", .income, "HKD", 51820) // BF13
        assertCase("跨行提款手續費 HKD 15.00 已扣除", .expense, "HKD", 1500) // BF14
        assertCase("戶口管理費 HKD 100.00 已自動扣除", .expense, "HKD", 10000) // BF15
        assertCase("信用卡利息 HKD 642.90 已扣除", .expense, "HKD", 64290) // BF16
        assertIgnored("你的儲蓄戶口結餘為 HKD 128,450.00，利率為年息2.5厘") // BF17
        assertIgnored("通知：存款利率將於下月調整，定期年息高達3.8厘") // BF18
        assertIgnored("信用卡年費 HKD 1,800.00 將於下期賬單扣除") // BF19
        assertIgnored("你已獲預先批核信用卡，信用額高達 HKD 200,000.00，立即申請") // BF20
    }

    func testLoansMortgage() {
        assertCase("按揭每月供款 HKD 19,860.40 已自動扣除", .expense, "HKD", 1986040) // LN01
        assertCase("私人貸款每月還款 HKD 4,320.00 已扣除", .expense, "HKD", 432000) // LN02
        assertCase("提前還款罰息 HKD 2,500.00 已扣除", .expense, "HKD", 250000) // LN03
        assertCase("私人貸款款項 HKD 80,000.00 已存入你的戶口", .income, "HKD", 8000000) // LN04
        assertCase("學生貸款還款 HKD 1,680.00 已自動轉賬扣除", .expense, "HKD", 168000) // LN05
        assertCase("汽車貸款供款 HKD 5,940.00 已扣除", .expense, "HKD", 594000) // LN06
        assertCase("循環貸款利息 HKD 386.20 已扣除", .expense, "HKD", 38620) // LN07
        assertCase("按揭保險保費 HKD 1,240.00 已扣除", .expense, "HKD", 124000) // LN08
        assertCase("物業估價費 HKD 2,800.00 已付款成功", .expense, "HKD", 280000) // LN09
        assertCase("Mortgage repayment HKD 16,420.75 debited successfully", .expense, "HKD", 1642075) // LN10
        assertCase("Loan amount HKD 50,000.00 credited to your account", .income, "HKD", 5000000) // LN11
        assertCase("逾期還款附加費 HKD 350.00 已扣除", .expense, "HKD", 35000) // LN12
        assertCase("結清私人貸款餘額 HKD 23,460.00 已扣除，貸款已全數清還", .expense, "HKD", 2346000) // LN13
        assertCase("部分提前還款 HKD 50,000.00 已扣除，按揭餘額相應減少", .expense, "HKD", 5000000) // LN14
        assertCase("多扣貸款還款已退回 HKD 4,320.00，已存入你的戶口", .income, "HKD", 432000) // LN15
        assertCase("按揭供款利息部分 HKD 8,940.00 已扣除", .expense, "HKD", 894000) // LN16
        assertIgnored("按揭貸款申請已批核，貸款額 HKD 4,500,000.00，請安排提取") // LN17
        assertIgnored("貸款還款 HKD 4,320.00 將於下月1日自動扣除，請確保結餘充足") // LN18
        assertIgnored("按揭利率上調，每月供款將增加 HKD 620.00，下期生效") // LN19
        assertIgnored("你已獲預先批核私人貸款高達 HKD 300,000.00，立即申請") // LN20
    }

    func testMPF() {
        assertCase("強積金僱員供款 HKD 1,500.00 已從薪金扣除並存入強積金戶口", .transfer, "HKD", 150000) // MP01
        assertCase("強積金自願性供款 HKD 2,000.00 已扣賬並存入強積金戶口", .transfer, "HKD", 200000) // MP02
        assertCase("提取強積金 HKD 95,000.00 已存入你的銀行戶口", .transfer, "HKD", 9500000) // MP03
        assertCase("強積金基金轉換成功，轉換金額 HKD 60,000.00", .transfer, "HKD", 6000000) // MP04
        assertCase("強積金可扣稅自願性供款 HKD 5,000.00 已扣除並存入強積金戶口", .transfer, "HKD", 500000) // MP05
        assertCase("強積金戶口轉移完成，轉移金額 HKD 210,000.00 已存入新受託人戶口", .transfer, "HKD", 21000000) // MP06
        assertCase("強積金供款 HKD 1,500.00 已成功繳付", .transfer, "HKD", 150000) // MP07
        assertCase("MPF contribution HKD 1,500.00 deducted and paid into your MPF account", .transfer, "HKD", 150000) // MP08
        assertCase("強積金行政費 HKD 85.00 已從強積金戶口扣除", .expense, "HKD", 8500) // MP09
        assertCase("強積金基金管理費 HKD 212.40 已扣除", .expense, "HKD", 21240) // MP10
        assertCase("自僱人士強積金供款 HKD 3,000.00 已付款成功", .transfer, "HKD", 300000) // MP11
        assertCase("強積金特別自願性供款 HKD 10,000.00 已存入強積金戶口", .transfer, "HKD", 1000000) // MP12
        assertCase("提取強積金申請已批核，款項 HKD 95,000.00 已存入戶口", .transfer, "HKD", 9500000) // MP13
        assertCase("強積金供款退款 HKD 1,500.00 已退回你的銀行戶口", .income, "HKD", 150000) // MP14
        assertCase("MPF fund switch completed, amount HKD 45,000.00", .transfer, "HKD", 4500000) // MP15
        assertCase("強積金每月供款 HKD 1,500.00 已自動扣除", .transfer, "HKD", 150000) // MP16
        assertIgnored("強積金戶口結餘 HKD 385,420.00，基金單位價格已更新") // MP17
        assertIgnored("提取強積金申請已獲批核，款項 HKD 95,000.00 將於10個工作天內存入") // MP18
        assertIgnored("強積金基金表現提示：你的組合價值約 HKD 402,000.00，僅供參考") // MP19
        assertIgnored("通知：強積金供款上限為每月 HKD 1,500.00，請留意") // MP20
    }

    func testInsurancePremiums() {
        assertCase("醫療保險保費 HKD 1,386.00 已自動扣除", .expense, "HKD", 138600) // IN01
        assertCase("人壽保險年繳保費 HKD 12,480.00 已付款成功", .expense, "HKD", 1248000) // IN02
        assertCase("家居保險保費 HKD 1,680.00 已扣除，保單即時生效", .expense, "HKD", 168000) // IN03
        assertCase("旅遊保險保費 HKD 386.00 已付款成功", .expense, "HKD", 38600) // IN04
        assertCase("汽車保險保費 HKD 6,420.00 已扣除", .expense, "HKD", 642000) // IN05
        assertCase("寵物保險保費 HKD 312.00 已自動扣除", .expense, "HKD", 31200) // IN06
        assertCase("保險索償賠償 HKD 8,500.00 已存入你的銀行戶口", .income, "HKD", 850000) // IN07
        assertCase("退保退回保費 HKD 4,260.00 已存入你的戶口", .income, "HKD", 426000) // IN08
        assertCase("保單紅利 HKD 2,150.00 已存入你的銀行戶口", .income, "HKD", 215000) // IN09
        assertCase("Your insurance premium HKD 1,386.00 has been deducted successfully", .expense, "HKD", 138600) // IN10
        assertCase("Insurance claim payout HKD 12,000.00 credited to your account", .income, "HKD", 1200000) // IN11
        assertCase("自願醫保保費 HKD 428.00 已成功收取", .expense, "HKD", 42800) // IN12
        assertCase("危疾保險保費 HKD 2,940.00 已扣除", .expense, "HKD", 294000) // IN13
        assertCase("保險保費分期首期 HKD 1,040.00 已扣除", .expense, "HKD", 104000) // IN14
        assertCase("多收保費退款 HKD 312.00 已退回你的信用卡", .income, "HKD", 31200) // IN15
        assertCase("保單貸款利息 HKD 486.00 已扣除", .expense, "HKD", 48600) // IN16
        assertIgnored("保單將於下月續期，保費 HKD 1,386.00，請確保戶口結餘充足") // IN17
        assertIgnored("投保優惠：首年保費低至 HKD 99.00，立即投保，條款及細則適用") // IN18
        assertIgnored("保險索償申請已收到，索償金額 HKD 8,500.00，審核中") // IN19
        assertIgnored("保費假期期間毋須繳付保費 HKD 1,386.00，保障維持不變") // IN20
    }

    func testGovernment() {
        assertCase("薪俸稅 HKD 18,640.00 已繳付成功", .expense, "HKD", 1864000) // GV01
        assertCase("差餉及地租合共 HKD 3,480.00 已透過自動轉賬扣除", .expense, "HKD", 348000) // GV02
        assertCase("車輛牌照費 HKD 5,794.00 已付款成功", .expense, "HKD", 579400) // GV03
        assertCase("退稅 HKD 6,280.00 已存入你的銀行戶口", .income, "HKD", 628000) // GV04
        assertCase("政府消費券 HKD 2,000.00 已存入你的電子錢包", .income, "HKD", 200000) // GV05
        assertCase("違例泊車定額罰款 HKD 320.00 已繳付成功", .expense, "HKD", 32000) // GV06
        assertCase("護照申請費 HKD 370.00 已付款成功", .expense, "HKD", 37000) // GV07
        assertCase("商業登記費 HKD 2,200.00 已繳付成功", .expense, "HKD", 220000) // GV08
        assertCase("差餉寬減 HKD 1,500.00 已抵扣你的差餉賬戶", .income, "HKD", 150000) // GV09
        assertCase("Rates and government rent HKD 3,480.00 paid successfully", .expense, "HKD", 348000) // GV10
        assertCase("Tax refund HKD 6,280.00 credited to your bank account", .income, "HKD", 628000) // GV11
        assertCase("逾期繳稅附加費 HKD 932.00 已扣除", .expense, "HKD", 93200) // GV12
        assertCase("法庭罰款 HKD 2,000.00 已繳付成功", .expense, "HKD", 200000) // GV13
        assertCase("政府長者津貼 HKD 4,060.00 已存入你的戶口", .income, "HKD", 406000) // GV14
        assertCase("水費按金退回 HKD 400.00 已入賬", .income, "HKD", 40000) // GV15
        assertCase("印花稅 HKD 96,000.00 已繳付成功", .expense, "HKD", 9600000) // GV16
        assertIgnored("稅務局評稅通知：應繳薪俸稅 HKD 18,640.00，請於到期日前繳付") // GV17
        assertIgnored("差餉賬單金額 HKD 3,480.00，到期日為本月31日") // GV18
        assertIgnored("你符合申請交通津貼資格，每月最高可獲 HKD 400.00，請提交申請") // GV19
        assertIgnored("政府寬免差餉上限 HKD 1,500.00，將於下期賬單抵扣") // GV20
    }
}
