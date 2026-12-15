import XCTest
@testable import AutoLedgerHK

/// Overnight round118 parser corpus14（本地，未 push）：
/// 住屋物業／網購零售外賣／娛樂活動票務／銀行貸款
/// 收費／強積金保險年金／政府稅務津貼／家庭人情
/// 夾錢／小生意平台／混合格式共 180 條合成訊息喺
/// Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r118-harness）。修咗：租金將上調請
/// 回覆續租、門票將開售票價、強積金預計回報約、
/// 預計稅款約、夾錢請求請確認／已取消、尚欠夾錢
/// 請盡快支付靜默入帳；已支付俾業主／朋友、家居
/// 清潔 PayMe 支付、進口關稅支付寶支付、直播打賞
/// 已扣除、逾期還款罰款、差餉寬減實際支付、兼職
/// 員工薪金轉數快支付、PayMe 俾咗朋友跌轉賬／當
/// 收入；定期存款本金到期存入、僱主強積金供款
/// 存入強積金戶口當收入；朋友夾錢存入戶口、客戶
/// 付款已存入當支出／轉賬；現金找續揀大鈔、已繳付
/// 夾預計稅款揀估算、港幣中文數字金額搵唔到金額。
/// 匯款匯出跟 prior rounds 設計係轉賬。KRW 零小數
/// 位，minor 等於面額。
final class OvernightRound118ParserCorpus14Tests: XCTestCase {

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


    func testHousingProperty() {
        assertCase("本月租金 HKD 16,800.00 已透過轉數快支付俾業主", .expense, "HKD", 1680000) // HO01
        assertCase("收到租客租金 HKD 16,800.00，已存入你的戶口", .income, "HKD", 1680000) // HO02
        assertCase("屋苑管理費 HKD 1,246.00 已自動扣除", .expense, "HKD", 124600) // HO03
        assertCase("差餉 HKD 2,850.00 已繳付成功", .expense, "HKD", 285000) // HO04
        assertCase("地租 HKD 1,120.00 已透過繳費靈支付", .expense, "HKD", 112000) // HO05
        assertCase("租約按金 HKD 33,600.00 已退回你的戶口", .income, "HKD", 3360000) // HO06
        assertCase("新租約訂金 HKD 16,800.00 已支付俾業主，尾數簽約時支付", .expense, "HKD", 1680000) // HO07
        assertCase("地產代理佣金 HKD 8,400.00 已付款成功", .expense, "HKD", 840000) // HO08
        assertCase("搬屋運輸費 HKD 3,600.00 已透過 PayMe 支付俾搬運公司", .expense, "HKD", 360000) // HO09
        assertCase("冷氣維修費 HKD 1,480.00 已付款成功", .expense, "HKD", 148000) // HO10
        assertCase("水費按金 HKD 400.00 已退回你的戶口", .income, "HKD", 40000) // HO11
        assertCase("電費按金 HKD 1,000.00 已繳付成功", .expense, "HKD", 100000) // HO12
        assertCase("家居清潔 HKD 680.00 已透過 PayMe 支付", .expense, "HKD", 68000) // HO13
        assertCase("租客賠償損壞傢俬 HKD 2,300.00，已存入你的戶口", .income, "HKD", 230000) // HO14
        assertCase("按揭每月供款 HKD 21,450.00 已自動扣除", .expense, "HKD", 2145000) // HO15
        assertCase("裝修尾數 HKD 48,000.00 已透過轉數快支付俾裝修公司", .expense, "HKD", 4800000) // HO16
        assertIgnored("業主通知：下期租金將上調至 HKD 18,000.00，請回覆是否續租") // HO17
        assertIgnored("裝修報價 HKD 128,000.00，報價有效期至月底，請確認") // HO18
        assertIgnored("管理費繳費提醒：本期 HKD 1,246.00，請於到期日前繳付") // HO19
        assertIgnored("物業估價報告：單位估值約 HKD 7,200,000.00，僅供參考") // HO20
    }

    func testOnlineRetailDelivery() {
        assertCase("外賣訂單 HKD 186.00 已付款成功，預計三十分鐘送達", .expense, "HKD", 18600) // RT01
        assertCase("網購訂單 HKD 759.00 已由信用卡扣除，待出貨", .expense, "HKD", 75900) // RT02
        assertCase("退貨退款 HKD 759.00 已退回你的信用卡", .income, "HKD", 75900) // RT03
        assertCase("跨境網購運費 HKD 145.00 已付款成功", .expense, "HKD", 14500) // RT04
        assertCase("進口關稅 HKD 312.00 已透過支付寶支付", .expense, "HKD", 31200) // RT05
        assertCase("代購貨款 CNY 1,280.00 已透過微信支付扣除", .expense, "CNY", 128000) // RT06
        assertCase("預訂波鞋訂金 HKD 500.00 已付款，尾數取貨時支付", .expense, "HKD", 50000) // RT07
        assertCase("波鞋尾數 HKD 1,299.00 已付款成功", .expense, "HKD", 129900) // RT08
        assertCase("超市網購 HKD 642.50，運費 HKD 40.00，合共 HKD 682.50 已扣除", .expense, "HKD", 68250) // RT09
        assertCase("外賣平台退款 HKD 92.00 已存入你的電子錢包", .income, "HKD", 9200) // RT10
        assertCase("會員年費 HKD 288.00 已自動扣除", .expense, "HKD", 28800) // RT11
        assertCase("禮品包裝費 HKD 35.00 已付款成功", .expense, "HKD", 3500) // RT12
        assertCase("網購部分退款 HKD 120.00 已退回你的戶口", .income, "HKD", 12000) // RT13
        assertCase("速遞到付運費 HKD 68.00 已透過八達通扣除", .expense, "HKD", 6800) // RT14
        assertCase("海外網店 USD 64.99 charged to your card", .expense, "USD", 6499) // RT15
        assertCase("訂單優惠券抵扣 HKD 100.00，實際支付 HKD 559.00 已扣除", .expense, "HKD", 55900) // RT16
        assertIgnored("你的購物車尚有貨品總值 HKD 759.00，立即結賬享九折") // RT17
        assertIgnored("訂單已確認，貨到付款 HKD 186.00，請準備現金") // RT18
        assertIgnored("外賣推廣：滿 HKD 200.00 免運費，優惠碼已發送") // RT19
        assertIgnored("退貨申請已收到，退款 HKD 759.00 處理中，尚未退回") // RT20
    }

    func testEntertainmentTickets() {
        assertCase("戲票兩張 HKD 240.00 已付款成功", .expense, "HKD", 24000) // EN01
        assertCase("演唱會門票 HKD 1,760.00 已由信用卡扣除", .expense, "HKD", 176000) // EN02
        assertCase("主題樂園門票 HKD 1,398.00 已付款成功", .expense, "HKD", 139800) // EN03
        assertCase("展覽入場費 HKD 160.00 已透過八達通扣除", .expense, "HKD", 16000) // EN04
        assertCase("卡拉OK房費 HKD 580.00 已付款成功", .expense, "HKD", 58000) // EN05
        assertCase("桌遊店消費 HKD 320.00 已透過 PayMe 支付", .expense, "HKD", 32000) // EN06
        assertCase("足球賽門票 HKD 380.00 已付款成功", .expense, "HKD", 38000) // EN07
        assertCase("退票退款 HKD 880.00 已退回你的信用卡", .income, "HKD", 88000) // EN08
        assertCase("遊戲機 HKD 3,680.00 已由信用卡扣除", .expense, "HKD", 368000) // EN09
        assertCase("健身室月費 HKD 499.00 已自動扣除", .expense, "HKD", 49900) // EN10
        assertCase("瑜伽課程 HKD 1,600.00 已付款成功，共8堂", .expense, "HKD", 160000) // EN11
        assertCase("音樂會門票 HKD 960.00，訂票手續費 HKD 40.00，合共 HKD 1,000.00 已扣除", .expense, "HKD", 100000) // EN12
        assertCase("密室逃脫 HKD 780.00 已透過轉數快支付俾朋友代訂", .expense, "HKD", 78000) // EN13
        assertCase("串流直播打賞 HKD 200.00 已扣除", .expense, "HKD", 20000) // EN14
        assertCase("博物館年票 HKD 300.00 已付款成功", .expense, "HKD", 30000) // EN15
        assertCase("朋友代訂門票，你已透過 PayMe 支付 HKD 440.00 俾朋友", .expense, "HKD", 44000) // EN16
        assertIgnored("演唱會門票將於明日開售，票價 HKD 880.00 起") // EN17
        assertIgnored("門票抽籤已登記，如中籤將扣除 HKD 1,760.00") // EN18
        assertIgnored("健身室推廣：首月月費低至 HKD 99.00，立即登記") // EN19
        assertIgnored("你的瑜伽課程尚餘3堂，續購價 HKD 1,600.00") // EN20
    }

    func testBankLoansFees() {
        assertCase("信用卡年費 HKD 1,800.00 已自動扣除", .expense, "HKD", 180000) // BN01
        assertCase("信用卡還款成功 HKD 12,450.00", .transfer, "HKD", 1245000) // BN02
        assertCase("私人貸款還款 HKD 4,320.00 已自動扣除", .expense, "HKD", 432000) // BN03
        assertCase("貸款利息 HKD 286.00 已從戶口扣除", .expense, "HKD", 28600) // BN04
        assertCase("逾期還款罰款 HKD 300.00 已扣除", .expense, "HKD", 30000) // BN05
        assertCase("匯款手續費 HKD 150.00 已扣除", .expense, "HKD", 15000) // BN06
        assertCase("支票退票手續費 HKD 150.00 已從戶口扣除", .expense, "HKD", 15000) // BN07
        assertCase("戶口月費 HKD 60.00 已自動扣除", .expense, "HKD", 6000) // BN08
        assertCase("定期存款利息 HKD 3,240.00 已存入你的戶口", .income, "HKD", 324000) // BN09
        assertCase("定期存款本金 HKD 200,000.00 已到期存入你的戶口", .transfer, "HKD", 20000000) // BN10
        assertCase("現金回贈 HKD 450.00 已存入你的信用卡戶口", .income, "HKD", 45000) // BN11
        assertCase("外幣匯款 USD 500.00 已成功匯出", .transfer, "USD", 50000) // BN12
        assertCase("收到海外匯款 USD 500.00，已存入你的戶口", .income, "USD", 50000) // BN13
        assertCase("櫃員機提款 HKD 3,000.00 已成功提取", .expense, "HKD", 300000) // BN14
        assertCase("現金存款 HKD 5,000.00 已存入你的戶口", .income, "HKD", 500000) // BN15
        assertCase("信用卡簽賬 HKD 2,340.00 已入賬，商戶：百貨公司", .expense, "HKD", 234000) // BN16
        assertIgnored("你已獲預先批核私人貸款額度高達 HKD 300,000.00，立即申請") // BN17
        assertIgnored("信用卡可用額度 HKD 86,000.00，結餘 HKD 12,450.00，請查閱") // BN18
        assertIgnored("貸款利率優惠將到期，年利率低至 2.88%，借 HKD 100,000.00 每月還款約 HKD 4,320.00") // BN19
        assertIgnored("預授權凍結金額 HKD 2,000.00 已預留，尚未正式扣除") // BN20
    }

    func testMpfInsuranceAnnuity() {
        assertCase("強積金僱員供款 HKD 1,500.00 已從薪金扣除並存入強積金戶口", .transfer, "HKD", 150000) // MP01
        assertCase("強積金自願性供款 HKD 3,000.00 已扣賬並存入強積金戶口", .transfer, "HKD", 300000) // MP02
        assertCase("強積金基金轉換 HKD 50,000.00 已完成", .transfer, "HKD", 5000000) // MP03
        assertCase("強積金提取 HKD 120,000.00 已存入你的銀行戶口", .transfer, "HKD", 12000000) // MP04
        assertCase("醫療保險保費 HKD 8,640.00 已自動扣除", .expense, "HKD", 864000) // MP05
        assertCase("人壽保險保費 HKD 12,000.00 已付款成功", .expense, "HKD", 1200000) // MP06
        assertCase("保險索償 HKD 6,800.00 已存入你的戶口", .income, "HKD", 680000) // MP07
        assertCase("退保金額 HKD 45,000.00 已存入你的戶口", .income, "HKD", 4500000) // MP08
        assertCase("年金每月派發 HKD 5,000.00 已存入你的戶口", .income, "HKD", 500000) // MP09
        assertCase("年金保費 HKD 100,000.00 已付款成功", .expense, "HKD", 10000000) // MP10
        assertCase("家居保險保費 HKD 1,280.00 已由信用卡扣除", .expense, "HKD", 128000) // MP11
        assertCase("旅遊保險索償 HKD 2,460.00 已賠付存入你的戶口", .income, "HKD", 246000) // MP12
        assertCase("強積金供款退款 HKD 1,500.00 已退回你的銀行戶口", .income, "HKD", 150000) // MP13
        assertCase("保險保費多收退款 HKD 720.00 已退回你的戶口", .income, "HKD", 72000) // MP14
        assertCase("危疾保險保費 HKD 15,600.00 已自動扣除", .expense, "HKD", 1560000) // MP15
        assertCase("僱主強積金供款 HKD 1,500.00 已存入你的強積金戶口", .transfer, "HKD", 150000) // MP16
        assertIgnored("你的強積金組合價值約 HKD 386,000.00，僅供參考，請登入查閱") // MP17
        assertIgnored("醫療保險將到期，續保保費 HKD 9,120.00，請盡快續保") // MP18
        assertIgnored("強積金預計回報約 HKD 12,000.00，實際金額以結單為準") // MP19
        assertIgnored("保險計劃推廣：首年保費低至 HKD 1,280.00，立即投保") // MP20
    }

    func testGovernmentTaxAllowances() {
        assertCase("薪俸稅 HKD 18,420.00 已繳付成功", .expense, "HKD", 1842000) // GV01
        assertCase("退稅 HKD 3,260.00 已存入你的戶口", .income, "HKD", 326000) // GV02
        assertCase("違例泊車罰款 HKD 320.00 已繳付成功", .expense, "HKD", 32000) // GV03
        assertCase("車輛牌照費 HKD 5,794.00 已付款成功", .expense, "HKD", 579400) // GV04
        assertCase("公屋租金 HKD 2,460.00 已自動扣除", .expense, "HKD", 246000) // GV05
        assertCase("長者生活津貼 HKD 4,195.00 已存入你的戶口", .income, "HKD", 419500) // GV06
        assertCase("學生資助 HKD 6,800.00 已存入你的戶口", .income, "HKD", 680000) // GV07
        assertCase("交通津貼 HKD 400.00 已存入你的戶口", .income, "HKD", 40000) // GV08
        assertCase("消費券 HKD 2,000.00 已存入你的八達通", .income, "HKD", 200000) // GV09
        assertCase("差餉寬減 HKD 1,000.00 已抵扣本期差餉，實際支付 HKD 1,850.00 已扣除", .expense, "HKD", 185000) // GV10
        assertCase("商業登記費 HKD 2,200.00 已繳付成功", .expense, "HKD", 220000) // GV11
        assertCase("護照申請費 HKD 370.00 已付款成功", .expense, "HKD", 37000) // GV12
        assertCase("法庭罰款 HKD 1,500.00 已繳付成功", .expense, "HKD", 150000) // GV13
        assertCase("政府資助 HKD 10,000.00 已存入你的戶口", .income, "HKD", 1000000) // GV14
        assertCase("水費 HKD 286.00 已自動扣除", .expense, "HKD", 28600) // GV15
        assertCase("排污費 HKD 142.00 已繳付成功", .expense, "HKD", 14200) // GV16
        assertIgnored("預計本年度稅款約 HKD 18,420.00，實際金額以評稅通知書為準") // GV17
        assertIgnored("津貼申請已收到，最高可獲 HKD 4,195.00，審批中") // GV18
        assertIgnored("消費券將於下月派發，金額 HKD 2,000.00，請留意登記") // GV19
        assertIgnored("差餉繳費提醒：本期 HKD 2,850.00，請於到期日前繳付") // GV20
    }

    func testFamilySocialSplitting() {
        assertCase("派利是 HKD 2,000.00 已透過 PayMe 支付俾家人", .expense, "HKD", 200000) // FM01
        assertCase("收到利是 HKD 1,500.00，已存入你的戶口", .income, "HKD", 150000) // FM02
        assertCase("飯局夾錢 HKD 280.00 已透過 PayMe 支付俾朋友", .expense, "HKD", 28000) // FM03
        assertCase("朋友夾錢 HKD 280.00 已透過 PayMe 存入你的戶口", .income, "HKD", 28000) // FM04
        assertCase("婚宴人情 HKD 1,000.00 已透過轉數快支付俾新人", .expense, "HKD", 100000) // FM05
        assertCase("收到婚宴人情 HKD 8,600.00，已存入你的戶口", .income, "HKD", 860000) // FM06
        assertCase("滿月酒人情 HKD 500.00 已透過 PayMe 支付", .expense, "HKD", 50000) // FM07
        assertCase("探病果籃 HKD 480.00 已付款成功", .expense, "HKD", 48000) // FM08
        assertCase("代付餐費後，朋友已退回 HKD 360.00 存入你的戶口", .income, "HKD", 36000) // FM09
        assertCase("生日禮物 HKD 899.00 已由信用卡扣除", .expense, "HKD", 89900) // FM10
        assertCase("母親節花束 HKD 680.00 已付款成功", .expense, "HKD", 68000) // FM11
        assertCase("家用 HKD 8,000.00 已透過轉數快支付俾母親", .expense, "HKD", 800000) // FM12
        assertCase("收到家用 HKD 8,000.00，已存入你的戶口", .income, "HKD", 800000) // FM13
        assertCase("旅行夾錢 HKD 3,200.00 已透過轉數快支付俾朋友", .expense, "HKD", 320000) // FM14
        assertCase("朋友退回旅行夾錢餘額 HKD 420.00，已存入你的戶口", .income, "HKD", 42000) // FM15
        assertCase("團年飯圍菜訂金 HKD 1,000.00 已付款成功", .expense, "HKD", 100000) // FM16
        assertIgnored("朋友向你發出夾錢請求 HKD 280.00，請確認付款") // FM17
        assertIgnored("利是封推廣：買滿 HKD 200.00 送利是封一包") // FM18
        assertIgnored("婚宴場地報價 HKD 188,000.00，另加一服務費，請確認") // FM19
        assertIgnored("你尚欠朋友夾錢 HKD 280.00，請盡快支付") // FM20
    }

    func testSmallBusinessPlatform() {
        assertCase("平台銷售收入 HKD 12,680.00 已存入你的戶口", .income, "HKD", 1268000) // WK01
        assertCase("平台佣金 HKD 1,268.00 已從銷售收入扣除", .expense, "HKD", 126800) // WK02
        assertCase("廣告費 HKD 2,400.00 已由信用卡扣除", .expense, "HKD", 240000) // WK03
        assertCase("入貨成本 HKD 8,900.00 已透過轉數快支付俾供應商", .expense, "HKD", 890000) // WK04
        assertCase("客戶付款 HKD 15,000.00 已存入你的戶口", .income, "HKD", 1500000) // WK05
        assertCase("客戶退款 HKD 1,200.00 已退回客戶戶口並從你的戶口扣除", .expense, "HKD", 120000) // WK06
        assertCase("店舖租金 HKD 28,000.00 已透過轉數快支付俾業主", .expense, "HKD", 2800000) // WK07
        assertCase("兼職員工薪金 HKD 6,400.00 已透過轉數快支付", .expense, "HKD", 640000) // WK08
        assertCase("送貨運費 HKD 960.00 已付款成功", .expense, "HKD", 96000) // WK09
        assertCase("包裝物料 HKD 540.00 已付款成功", .expense, "HKD", 54000) // WK10
        assertCase("外賣平台結算 HKD 9,860.00 已存入你的戶口", .income, "HKD", 986000) // WK11
        assertCase("平台服務費 HKD 986.00 已自動扣除", .expense, "HKD", 98600) // WK12
        assertCase("自由工作收入 HKD 18,000.00 已存入你的戶口", .income, "HKD", 1800000) // WK13
        assertCase("軟件訂閱 HKD 780.00 已由信用卡扣除", .expense, "HKD", 78000) // WK14
        assertCase("會計服務費 HKD 3,600.00 已付款成功", .expense, "HKD", 360000) // WK15
        assertCase("收到客戶訂金 HKD 5,000.00，已存入你的戶口", .income, "HKD", 500000) // WK16
        assertIgnored("平台預計結算 HKD 9,860.00，將於三個工作天後存入") // WK17
        assertIgnored("客戶已承諾付款 HKD 15,000.00，尚未收到") // WK18
        assertIgnored("廣告推廣：投放 HKD 2,400.00 可觸及更多客戶，立即開始") // WK19
        assertIgnored("供應商報價 HKD 8,900.00，有效期七天，請確認訂單") // WK20
    }

    func testMixedFormats() {
        assertCase("ＨＫＤ ６８０．００ 已付款成功，商戶：書店", .expense, "HKD", 68000) // MX01
        assertCase("HK$1,280.00 已由信用卡扣除", .expense, "HKD", 128000) // MX02
        assertCase("$500.00 已透過 PayMe 支付俾朋友", .expense, "HKD", 50000) // MX03
        assertCase("港幣五百元已付款成功", .expense, "HKD", 50000) // MX04
        assertCase("500蚊已透過 PayMe 俾咗朋友", .expense, "HKD", 50000) // MX05
        assertCase("澳門消費 MOP 860.00 已由信用卡扣除", .expense, "MOP", 86000) // MX06
        assertCase("台灣網購 TWD 2,400.00 已由信用卡扣除", .expense, "TWD", 240000) // MX07
        assertCase("韓國網購 KRW 85,000 已由信用卡扣除", .expense, "KRW", 85000) // MX08
        assertCase("原價 HKD 1,000.00，折扣 HKD 200.00，實際支付 HKD 800.00 已扣除", .expense, "HKD", 80000) // MX09
        assertCase("現金付款 HKD 500.00，找續 HKD 120.00，消費 HKD 380.00 已完成", .expense, "HKD", 38000) // MX10
        assertCase("兩人夾錢，每人 HKD 240.00，你已支付 HKD 240.00 俾朋友", .expense, "HKD", 24000) // MX11
        assertCase("訂金 HKD 1,000.00 及尾數 HKD 4,000.00，合共 HKD 5,000.00 已付款", .expense, "HKD", 500000) // MX12
        assertCase("Card payment USD 42.50 has been charged to your card", .expense, "USD", 4250) // MX13
        assertCase("Refund HKD 640.00 has been credited to your account", .income, "HKD", 64000) // MX14
        assertCase("轉數快已送出 HKD 2,500.00 俾房東", .expense, "HKD", 250000) // MX15
        assertCase("轉數快收到 HKD 2,500.00，已存入你的戶口", .income, "HKD", 250000) // MX16
        assertIgnored("你的積分將到期，可兌換現金券價值 HKD 300.00") // MX17
        assertIgnored("付款待確認：HKD 680.00，請在應用程式內確認") // MX18
        assertIgnored("轉賬失敗 HKD 2,500.00，未有扣除任何金額") // MX19
        assertIgnored("可用額度 HKD 50,000.00，積分結餘 12,000 分，請查閱") // MX20
    }
}
