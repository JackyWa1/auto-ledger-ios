import XCTest
@testable import AutoLedgerHK

/// Overnight round114 parser corpus13（本地，未 push）：
/// 旅遊交通／教育／數碼電訊／寵物／汽車／投資外匯／
/// 慈善社區／電器電子分期／混合格式共 180 條合成訊息
/// 喺 Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r114-harness）。修咗：酒店預訂提醒到店
/// 支付、飛行里數將到期可兌換、停車場月租將上調、
/// 獎學金申請最高可獲審核中、寵物保險／延長保養／
/// 會籍將到期請續、投資組合價值約、分期計劃尚餘期數、
/// 外幣兌換申請處理中靜默入帳；電話費夾數據增值跌
/// 轉賬、外幣兌換／股票證券戶口存入提取／股息再投資
/// 當收入、宗教奉獻／PayMe 已支付俾同事／轉數快已
/// 送出俾房東／賬單實際支付跌轉賬。JPY 零小數位，
/// minor 等於面額。
final class OvernightRound114ParserCorpus13Tests: XCTestCase {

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


    func testTravelTransport() {
        assertCase("的士車費 HKD 96.00 已透過 PayMe 支付俾司機", .expense, "HKD", 9600) // TV01
        assertCase("網約車車費 HKD 142.50 已由信用卡扣除", .expense, "HKD", 14250) // TV02
        assertCase("渡輪船票 HKD 58.00 已由八達通扣除", .expense, "HKD", 5800) // TV03
        assertCase("停車場泊車費 HKD 210.00 已付款成功", .expense, "HKD", 21000) // TV04
        assertCase("隧道費 HKD 75.00 已自動扣除", .expense, "HKD", 7500) // TV05
        assertCase("機票 HKD 3,280.00，稅費 HKD 640.00，合共 HKD 3,920.00 已付款", .expense, "HKD", 392000) // TV06
        assertCase("酒店住宿 HKD 2,460.00 已由信用卡扣除", .expense, "HKD", 246000) // TV07
        assertCase("民宿住宿 USD 180.00 charged to your card", .expense, "USD", 18000) // TV08
        assertCase("旅遊數據卡 HKD 128.00 已付款成功", .expense, "HKD", 12800) // TV09
        assertCase("景點門票 HKD 716.00 已付款成功", .expense, "HKD", 71600) // TV10
        assertCase("行李寄艙費 HKD 450.00 已扣除", .expense, "HKD", 45000) // TV11
        assertCase("航班取消，機票退款 HKD 3,920.00 已退回你的信用卡", .income, "HKD", 392000) // TV12
        assertCase("航班延誤賠償 HKD 1,200.00 已存入你的戶口", .income, "HKD", 120000) // TV13
        assertCase("酒店按金 HKD 1,000.00 已退回你的信用卡", .income, "HKD", 100000) // TV14
        assertCase("海外租車 JPY 18,500 已由信用卡扣除", .expense, "JPY", 18500) // TV15
        assertCase("旅遊保險保費 HKD 386.00 已付款成功", .expense, "HKD", 38600) // TV16
        assertIgnored("機票推廣：來回大阪低至 HKD 1,888.00，立即訂購") // TV17
        assertIgnored("酒店預訂提醒：明日入住，房費約 HKD 2,460.00，到店支付") // TV18
        assertIgnored("你的飛行里數將到期，可兌換機票價值 HKD 900.00") // TV19
        assertIgnored("停車場月租將於下月上調至 HKD 3,800.00") // TV20
    }

    func testEducation() {
        assertCase("學校學費 HKD 18,500.00 已繳付成功", .expense, "HKD", 1850000) // ED01
        assertCase("補習費 HKD 2,400.00 已透過轉數快支付", .expense, "HKD", 240000) // ED02
        assertCase("公開考試報名費 HKD 3,120.00 已付款成功", .expense, "HKD", 312000) // ED03
        assertCase("教科書 HKD 864.00 已付款成功", .expense, "HKD", 86400) // ED04
        assertCase("校車費 HKD 1,150.00 已自動扣除", .expense, "HKD", 115000) // ED05
        assertCase("學校午膳費 HKD 980.00 已扣除", .expense, "HKD", 98000) // ED06
        assertCase("校服 HKD 620.00 已付款成功", .expense, "HKD", 62000) // ED07
        assertCase("文具 HKD 145.50 已由八達通扣除", .expense, "HKD", 14550) // ED08
        assertCase("網上課程 USD 49.00 charged to your card", .expense, "USD", 4900) // ED09
        assertCase("學費退款 HKD 4,600.00 已退回你的戶口", .income, "HKD", 460000) // ED10
        assertCase("獎學金 HKD 10,000.00 已存入你的戶口", .income, "HKD", 1000000) // ED11
        assertCase("學生交通津貼 HKD 600.00 已存入你的戶口", .income, "HKD", 60000) // ED12
        assertCase("興趣班學費 HKD 1,800.00 已付款成功，共8堂", .expense, "HKD", 180000) // ED13
        assertCase("補習費按金 HKD 500.00 已繳付，餘額 HKD 1,900.00 下月支付", .expense, "HKD", 50000) // ED14
        assertCase("書簿費 HKD 1,320.00 及雜費 HKD 280.00，合共 HKD 1,600.00 已繳付", .expense, "HKD", 160000) // ED15
        assertCase("持續進修課程費 HKD 6,800.00 已由信用卡扣除", .expense, "HKD", 680000) // ED16
        assertIgnored("學費繳費提醒：下期學費 HKD 18,500.00，請於月底前繳付") // ED17
        assertIgnored("補習班首試推廣價 HKD 99.00，立即報名") // ED18
        assertIgnored("你的課程尚餘4堂，續報價 HKD 1,800.00") // ED19
        assertIgnored("獎學金申請已收到，最高可獲 HKD 10,000.00，審核中") // ED20
    }

    func testDigitalTelecom() {
        assertCase("串流影視月費 HKD 93.00 已自動扣除", .expense, "HKD", 9300) // DG01
        assertCase("音樂串流月費 HKD 58.00 已扣除", .expense, "HKD", 5800) // DG02
        assertCase("雲端儲存月費 HKD 23.00 已由信用卡扣除", .expense, "HKD", 2300) // DG03
        assertCase("家居寬頻月費 HKD 298.00 已自動扣除", .expense, "HKD", 29800) // DG04
        assertCase("流動電話月費 HKD 188.00 已扣除", .expense, "HKD", 18800) // DG05
        assertCase("手機應用程式內購買 HKD 78.00 已付款成功", .expense, "HKD", 7800) // DG06
        assertCase("遊戲儲值 HKD 388.00 已付款成功", .expense, "HKD", 38800) // DG07
        assertCase("電子書 HKD 88.00 已扣除", .expense, "HKD", 8800) // DG08
        assertCase("VPN 年費 USD 59.88 charged to your card", .expense, "USD", 5988) // DG09
        assertCase("域名續期費 HKD 120.00 已扣除", .expense, "HKD", 12000) // DG10
        assertCase("軟件授權年費 HKD 1,488.00 已付款成功", .expense, "HKD", 148800) // DG11
        assertCase("串流服務多收月費，退款 HKD 93.00 已退回你的信用卡", .income, "HKD", 9300) // DG12
        assertCase("寬頻安裝費 HKD 680.00 已繳付成功", .expense, "HKD", 68000) // DG13
        assertCase("電話費 HKD 188.00，數據增值 HKD 48.00，合共 HKD 236.00 已扣除", .expense, "HKD", 23600) // DG14
        assertCase("網上訂閱年費 HKD 1,116.00 已自動扣除，附送一個月免費試用", .expense, "HKD", 111600) // DG15
        assertCase("雲端服務用量費 HKD 36.40 已扣除", .expense, "HKD", 3640) // DG16
        assertIgnored("你的串流訂閱將於下月自動續期，月費 HKD 93.00") // DG17
        assertIgnored("寬頻推廣：首12個月月費 HKD 198.00，立即申請") // DG18
        assertIgnored("電話月費將上調至 HKD 208.00，下月生效") // DG19
        assertIgnored("免費試用將結束，其後月費 HKD 58.00，請確認是否續訂") // DG20
    }

    func testPets() {
        assertCase("獸醫診金連藥費 HKD 920.00 已付款成功", .expense, "HKD", 92000) // PT01
        assertCase("貓糧 HKD 486.00 已付款成功", .expense, "HKD", 48600) // PT02
        assertCase("寵物美容 HKD 380.00 已透過 PayMe 支付", .expense, "HKD", 38000) // PT03
        assertCase("寵物寄宿 HKD 1,200.00 已付款成功", .expense, "HKD", 120000) // PT04
        assertCase("寵物保險保費 HKD 2,880.00 已自動扣除", .expense, "HKD", 288000) // PT05
        assertCase("貓砂 HKD 198.00 已付款成功", .expense, "HKD", 19800) // PT06
        assertCase("寵物疫苗 HKD 650.00 已扣除", .expense, "HKD", 65000) // PT07
        assertCase("寵物保險索償 HKD 3,400.00 已存入你的戶口", .income, "HKD", 340000) // PT08
        assertCase("寵物食品退款 HKD 486.00 已退回你的信用卡", .income, "HKD", 48600) // PT09
        assertCase("寵物玩具 HKD 129.00 已付款成功", .expense, "HKD", 12900) // PT10
        assertCase("貓咪絕育手術費 HKD 2,600.00 已由信用卡扣除", .expense, "HKD", 260000) // PT11
        assertCase("寵物的士車費 HKD 180.00 已透過 PayMe 支付俾司機", .expense, "HKD", 18000) // PT12
        assertCase("自動餵食器 HKD 899.00 已付款成功", .expense, "HKD", 89900) // PT13
        assertCase("寵物店消費 HKD 730.00，會員折扣 HKD 73.00，實際支付 HKD 657.00", .expense, "HKD", 65700) // PT14
        assertCase("獸醫檢查費 HKD 600.00 及化驗費 HKD 850.00，合共 HKD 1,450.00 已付款", .expense, "HKD", 145000) // PT15
        assertCase("Pet grooming HKD 420.00 charged to your card", .expense, "HKD", 42000) // PT16
        assertIgnored("寵物疫苗提醒：下月到期，疫苗費約 HKD 650.00，請預約") // PT17
        assertIgnored("寵物食品推廣：買滿 HKD 500.00 減 HKD 80.00，立即選購") // PT18
        assertIgnored("你的寵物保險將到期，續保保費 HKD 2,880.00，請續保") // PT19
        assertIgnored("寵物寄宿報價 HKD 1,200.00，未確認預訂") // PT20
    }

    func testCarDriving() {
        assertCase("入油 HKD 620.00 已由信用卡扣除", .expense, "HKD", 62000) // CR01
        assertCase("電動車充電費 HKD 96.50 已扣除", .expense, "HKD", 9650) // CR02
        assertCase("停車場月租 HKD 3,500.00 已自動扣除", .expense, "HKD", 350000) // CR03
        assertCase("汽車維修 HKD 4,280.00 已付款成功", .expense, "HKD", 428000) // CR04
        assertCase("車輛牌照費 HKD 5,794.00 已繳付成功", .expense, "HKD", 579400) // CR05
        assertCase("汽車保險保費 HKD 8,600.00 已付款成功", .expense, "HKD", 860000) // CR06
        assertCase("洗車 HKD 150.00 已透過 PayMe 支付", .expense, "HKD", 15000) // CR07
        assertCase("違例泊車罰款 HKD 320.00 已繳付成功", .expense, "HKD", 32000) // CR08
        assertCase("輪胎更換 HKD 3,600.00 已由信用卡扣除", .expense, "HKD", 360000) // CR09
        assertCase("汽車保養 HKD 1,980.00 已付款成功", .expense, "HKD", 198000) // CR10
        assertCase("停車場按金 HKD 1,000.00 已退回你的戶口", .income, "HKD", 100000) // CR11
        assertCase("汽車保險索償 HKD 12,000.00 已存入你的戶口", .income, "HKD", 1200000) // CR12
        assertCase("隧道費 HKD 75.00 及泊車費 HKD 120.00，合共 HKD 195.00 已扣除", .expense, "HKD", 19500) // CR13
        assertCase("租車費 HKD 1,480.00 已付款成功", .expense, "HKD", 148000) // CR14
        assertCase("車用配件 HKD 459.00 已付款成功", .expense, "HKD", 45900) // CR15
        assertCase("Fuel HKD 540.00 charged to your card", .expense, "HKD", 54000) // CR16
        assertIgnored("汽車保險將到期，續保保費 HKD 8,600.00，請續保") // CR17
        assertIgnored("維修報價 HKD 4,280.00，未確認維修") // CR18
        assertIgnored("停車場月租繳費提醒：本月月租 HKD 3,500.00，請於5日前繳付") // CR19
        assertIgnored("入油推廣：每公升減 HKD 3.00，立即入油") // CR20
    }

    func testInvestmentFx() {
        assertCase("買入股票 HKD 50,250.00 已扣賬", .transfer, "HKD", 5025000) // IV01
        assertCase("賣出股票 HKD 61,000.00 已存入你的戶口", .transfer, "HKD", 6100000) // IV02
        assertCase("股息 HKD 2,340.00 已存入你的戶口", .income, "HKD", 234000) // IV03
        assertCase("基金認購 HKD 20,000.00 已扣賬", .transfer, "HKD", 2000000) // IV04
        assertCase("基金贖回 HKD 23,500.00 已存入你的戶口", .transfer, "HKD", 2350000) // IV05
        assertCase("定期存款利息 HKD 1,860.00 已存入你的戶口", .income, "HKD", 186000) // IV06
        assertCase("證券佣金 HKD 100.00 已扣除", .expense, "HKD", 10000) // IV07
        assertCase("已兌換 HKD 5,000.00 為日圓，存入你的外幣戶口", .transfer, "HKD", 500000) // IV08
        assertCase("外幣兌換 HKD 10,000.00 已完成，存入你的美元戶口", .transfer, "HKD", 1000000) // IV09
        assertCase("債券利息 HKD 3,200.00 已存入你的戶口", .income, "HKD", 320000) // IV10
        assertCase("買入基金 HKD 10,000.00，認購費 HKD 100.00，合共 HKD 10,100.00 已扣賬", .transfer, "HKD", 1010000) // IV11
        assertCase("股票戶口存入 HKD 30,000.00 已完成", .transfer, "HKD", 3000000) // IV12
        assertCase("證券戶口提取 HKD 15,000.00 已存入你的銀行戶口", .transfer, "HKD", 1500000) // IV13
        assertCase("股息再投資 HKD 2,340.00 已完成", .transfer, "HKD", 234000) // IV14
        assertCase("投資戶口管理費 HKD 150.00 已扣除", .expense, "HKD", 15000) // IV15
        assertCase("Dividend USD 320.00 credited to your account", .income, "USD", 32000) // IV16
        assertIgnored("你的投資組合價值約 HKD 402,000.00，請登入查閱") // IV17
        assertIgnored("新股認購將截止，入場費 HKD 15,000.00，立即認購") // IV18
        assertIgnored("股票買入訂單處理中，金額 HKD 50,250.00") // IV19
        assertIgnored("預估股息 HKD 2,340.00，將於下月派發") // IV20
    }

    func testCharityCommunity() {
        assertCase("慈善捐款 HKD 500.00 已透過轉數快送出", .expense, "HKD", 50000) // CH01
        assertCase("月捐 HKD 300.00 已自動扣除", .expense, "HKD", 30000) // CH02
        assertCase("賣旗捐款 HKD 100.00 已透過 PayMe 支付", .expense, "HKD", 10000) // CH03
        assertCase("助養兒童捐款 HKD 280.00 已扣除", .expense, "HKD", 28000) // CH04
        assertCase("宗教奉獻 HKD 1,000.00 已透過轉數快送出", .expense, "HKD", 100000) // CH05
        assertCase("慈善晚宴門票 HKD 2,000.00 已付款成功", .expense, "HKD", 200000) // CH06
        assertCase("捐款退款 HKD 500.00 已退回你的戶口", .income, "HKD", 50000) // CH07
        assertCase("籌款活動收到捐款 HKD 8,600.00 已存入你的戶口", .income, "HKD", 860000) // CH08
        assertCase("校友會會費 HKD 200.00 已繳付成功", .expense, "HKD", 20000) // CH09
        assertCase("社區中心課程費 HKD 450.00 已付款成功", .expense, "HKD", 45000) // CH10
        assertCase("義工活動交通費報銷 HKD 86.00 已退回你的戶口", .income, "HKD", 8600) // CH11
        assertCase("慈善義賣 HKD 640.00 已付款成功", .expense, "HKD", 64000) // CH12
        assertCase("捐款 HKD 1,000.00，行政費 HKD 20.00，合共 HKD 1,020.00 已扣除", .expense, "HKD", 102000) // CH13
        assertCase("Donation HKD 800.00 charged to your card", .expense, "HKD", 80000) // CH14
        assertCase("食物銀行捐贈 HKD 360.00 已透過轉數快送出", .expense, "HKD", 36000) // CH15
        assertCase("環保團體會費 HKD 240.00 已自動扣除", .expense, "HKD", 24000) // CH16
        assertIgnored("月捐將於下月開始，金額 HKD 300.00") // CH17
        assertIgnored("捐款退稅證明已發出，去年捐款總額 HKD 6,000.00，請查閱") // CH18
        assertIgnored("慈善籌款目標 HKD 100,000.00，立即捐款支持") // CH19
        assertIgnored("你的會籍將到期，續會費 HKD 240.00，請續會") // CH20
    }

    func testAppliancesInstallments() {
        assertCase("雪櫃 HKD 6,999.00 已由信用卡扣除", .expense, "HKD", 699900) // AP01
        assertCase("洗衣機 HKD 4,580.00 已付款成功", .expense, "HKD", 458000) // AP02
        assertCase("電視機 HKD 8,999.00 已付款成功", .expense, "HKD", 899900) // AP03
        assertCase("冷氣機 HKD 7,280.00 已由信用卡扣除", .expense, "HKD", 728000) // AP04
        assertCase("手提電腦 HKD 11,499.00 已付款成功", .expense, "HKD", 1149900) // AP05
        assertCase("新手機 HKD 8,999.00，舊機回收 HKD 2,000.00，實際支付 HKD 6,999.00", .expense, "HKD", 699900) // AP06
        assertCase("手機分期首期 HKD 500.00 已扣除，總額 HKD 6,000.00 分12期", .expense, "HKD", 50000) // AP07
        assertCase("電器維修 HKD 850.00 已付款成功", .expense, "HKD", 85000) // AP08
        assertCase("延長保養費 HKD 1,299.00 已扣除", .expense, "HKD", 129900) // AP09
        assertCase("耳機退款 HKD 1,899.00 已退回你的信用卡", .income, "HKD", 189900) // AP10
        assertCase("平板電腦 HKD 5,299.00 已付款成功", .expense, "HKD", 529900) // AP11
        assertCase("空氣清新機 HKD 2,480.00 已付款成功", .expense, "HKD", 248000) // AP12
        assertCase("電器回贈 HKD 500.00 已存入你的戶口", .income, "HKD", 50000) // AP13
        assertCase("傢俬 HKD 12,600.00，訂金 HKD 3,000.00 已繳付，餘額送貨時支付", .expense, "HKD", 300000) // AP14
        assertCase("電腦配件 HKD 1,240.00，折扣 HKD 124.00，實際扣除 HKD 1,116.00", .expense, "HKD", 111600) // AP15
        assertCase("Laptop USD 1,299.00 charged to your card", .expense, "USD", 129900) // AP16
        assertIgnored("電器推廣：雪櫃低至 HKD 5,999.00，立即選購") // AP17
        assertIgnored("你的分期計劃尚餘6期，每期 HKD 500.00") // AP18
        assertIgnored("維修報價 HKD 850.00，未確認維修") // AP19
        assertIgnored("延長保養將到期，續保費 HKD 1,299.00，請續保") // AP20
    }

    func testMixedFormats() {
        assertCase("信用卡尾號1234於超市消費 HKD 432.10", .expense, "HKD", 43210) // MX01
        assertCase("你的戶口已扣除 HKD 298.00，商戶：寬頻公司", .expense, "HKD", 29800) // MX02
        assertCase("PayMe 收到 HKD 250.00，來自朋友夾錢", .income, "HKD", 25000) // MX03
        assertCase("PayMe 已支付 HKD 180.00 俾同事", .expense, "HKD", 18000) // MX04
        assertCase("支付寶香港付款成功 HKD 66.00，商戶：便利店", .expense, "HKD", 6600) // MX05
        assertCase("微信支付付款成功 HKD 128.00，商戶：餐廳", .expense, "HKD", 12800) // MX06
        assertCase("轉數快已送出 HKD 1,500.00 俾房東", .expense, "HKD", 150000) // MX07
        assertCase("轉數快收到 HKD 1,500.00，來自室友分租", .income, "HKD", 150000) // MX08
        assertCase("信用卡回贈 HKD 186.00 已存入你的戶口", .income, "HKD", 18600) // MX09
        assertCase("消費 HKD 1,000.00，部分退款 HKD 300.00 已退回你的信用卡", .income, "HKD", 30000) // MX10
        assertCase("賬單 HKD 880.00，優惠券抵扣 HKD 100.00，實際支付 HKD 780.00", .expense, "HKD", 78000) // MX11
        assertCase("禮品卡餘額 HKD 200.00，消費 HKD 350.00，實際扣除 HKD 150.00", .expense, "HKD", 15000) // MX12
        assertCase("八達通自動增值 HKD 250.00 已由信用卡扣除", .transfer, "HKD", 25000) // MX13
        assertCase("電子錢包增值 HKD 500.00 已由銀行戶口扣除", .transfer, "HKD", 50000) // MX14
        assertCase("自己戶口之間轉賬 HKD 20,000.00 已完成", .transfer, "HKD", 2000000) // MX15
        assertCase("Card payment USD 42.50 at coffee shop", .expense, "USD", 4250) // MX16
        assertIgnored("你的信用卡可用額度 HKD 80,000.00，請登入查閱") // MX17
        assertIgnored("轉賬失敗 HKD 1,500.00，未有扣除任何款項") // MX18
        assertIgnored("付款待確認 HKD 880.00，請核實後確認") // MX19
        assertIgnored("優惠券將到期，面值 HKD 100.00，立即使用") // MX20
    }
}
