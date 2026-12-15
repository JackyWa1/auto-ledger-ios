import XCTest
@testable import AutoLedgerHK

/// Overnight round122 parser corpus15（本地，未 push）：
/// 交通停車充電／醫療牙科眼鏡／教育考試／寵物／
/// 旅遊／數碼電訊訂閱／慈善社區／汽車電器／二手
/// 收藏共 180 條合成訊息喺 Linux 用真 parser
/// compile 跑過（harness 見 hidden_files/r122-harness）。
/// 修咗：充電預約預計費用約到場後付款、考試報名
/// 將於星期五截止、疫苗到期提醒請預約費用約、雲端
/// 儲存尚餘升級年費、以舊換新／收藏品估價約僅供
/// 參考、義工活動尚餘名額請報名靜默入帳；社區
/// 資助／義賣收入已存入、平台出售收入夾佣金已扣除
/// 當支出；買家退貨退款已退回買家戶口當收入。
/// probe 另修資助申請審核中尚未存入、出售收入
/// 尚未收到。JPY 零小數位，minor 等於面額。
final class OvernightRound122ParserCorpus15Tests: XCTestCase {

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


    func testTransportParkingEV() {
        assertCase("港鐵車費 HKD 14.50 已由八達通扣除", .expense, "HKD", 1450) // TR01
        assertCase("的士車資 HKD 86.00 已透過 PayMe 支付俾司機", .expense, "HKD", 8600) // TR02
        assertCase("巴士月票 HKD 780.00 已付款成功", .expense, "HKD", 78000) // TR03
        assertCase("停車場時租 HKD 96.00 已由信用卡扣除", .expense, "HKD", 9600) // TR04
        assertCase("停車場月租 HKD 3,200.00 已自動扣除", .expense, "HKD", 320000) // TR05
        assertCase("電動車充電費 HKD 142.60 已付款成功", .expense, "HKD", 14260) // TR06
        assertCase("隧道費 HKD 30.00 已透過易通行扣除", .expense, "HKD", 3000) // TR07
        assertCase("渡輪船票 HKD 58.00 已付款成功", .expense, "HKD", 5800) // TR08
        assertCase("機場快綫車票 HKD 115.00 已由信用卡扣除", .expense, "HKD", 11500) // TR09
        assertCase("八達通自動增值 HKD 250.00 已由信用卡轉賬", .transfer, "HKD", 25000) // TR10
        assertCase("交通津貼 HKD 312.40 已存入你的戶口", .income, "HKD", 31240) // TR11
        assertCase("停車場按金 HKD 1,000.00 已退回你的戶口", .income, "HKD", 100000) // TR12
        assertCase("的士車資退款 HKD 86.00 已退回你的電子錢包", .income, "HKD", 8600) // TR13
        assertCase("共享單車騎行費 HKD 18.00 已扣除，押金 HKD 200.00 未退", .expense, "HKD", 1800) // TR14
        assertCase("召車服務 HKD 124.00，優惠抵扣 HKD 20.00，實際支付 HKD 104.00 已扣除", .expense, "HKD", 10400) // TR15
        assertCase("跨境巴士車票 CNY 120.00 已透過微信支付扣除", .expense, "CNY", 12000) // TR16
        assertIgnored("停車場月租將於下月上調至 HKD 3,500.00，請回覆是否續租車位") // TR17
        assertIgnored("你的八達通結餘 HKD 63.50，自動增值上限 HKD 250.00") // TR18
        assertIgnored("電動車充電預約已確認，預計費用約 HKD 150.00，到場充電後付款") // TR19
        assertIgnored("隧道費月結單已發出，合共 HKD 420.00，請於到期日前繳付") // TR20
    }

    func testMedicalDentalOptical() {
        assertCase("普通科診金連藥費 HKD 420.00 已付款成功", .expense, "HKD", 42000) // MD01
        assertCase("牙科洗牙 HKD 680.00 已由信用卡扣除", .expense, "HKD", 68000) // MD02
        assertCase("眼鏡連鏡片 HKD 1,880.00 已付款成功", .expense, "HKD", 188000) // MD03
        assertCase("物理治療 HKD 750.00 已透過轉數快支付俾治療中心", .expense, "HKD", 75000) // MD04
        assertCase("化驗費 HKD 1,240.00 已付款成功", .expense, "HKD", 124000) // MD05
        assertCase("中醫診金 HKD 350.00，藥費 HKD 280.00，合共 HKD 630.00 已扣除", .expense, "HKD", 63000) // MD06
        assertCase("疫苗注射費 HKD 520.00 已付款成功", .expense, "HKD", 52000) // MD07
        assertCase("醫院住院按金 HKD 20,000.00 已由信用卡扣除", .expense, "HKD", 2000000) // MD08
        assertCase("醫療保險索償 HKD 3,860.00 已存入你的戶口", .income, "HKD", 386000) // MD09
        assertCase("診所退回多收診金 HKD 150.00 已退回你的戶口", .income, "HKD", 15000) // MD10
        assertCase("公司醫療報銷 HKD 920.00 已存入你的戶口", .income, "HKD", 92000) // MD11
        assertCase("牙科植牙訂金 HKD 5,000.00 已付款，尾數完成療程後支付", .expense, "HKD", 500000) // MD12
        assertCase("藥房購藥 HKD 236.50 已透過支付寶支付", .expense, "HKD", 23650) // MD13
        assertCase("隱形眼鏡 HKD 458.00 已付款成功", .expense, "HKD", 45800) // MD14
        assertCase("心理輔導費 HKD 900.00 已透過 PayMe 支付", .expense, "HKD", 90000) // MD15
        assertCase("海外醫療費 USD 210.00 charged to your card", .expense, "USD", 21000) // MD16
        assertIgnored("覆診提醒：明日下午三時，診金約 HKD 420.00，請準時到診") // MD17
        assertIgnored("牙科植牙報價 HKD 18,000.00，報價有效期十四日，請確認") // MD18
        assertIgnored("醫療券結餘 HKD 1,250.00，可用於指定診所") // MD19
        assertIgnored("保險預先批核已通過，住院保障上限 HKD 50,000.00，請出院時結算") // MD20
    }

    func testEducationExams() {
        assertCase("小學學費 HKD 4,850.00 已自動扣除", .expense, "HKD", 485000) // ED01
        assertCase("補習月費 HKD 1,600.00 已透過轉數快支付俾補習社", .expense, "HKD", 160000) // ED02
        assertCase("公開考試報名費 HKD 1,120.00 已付款成功", .expense, "HKD", 112000) // ED03
        assertCase("教科書 HKD 864.00 已由信用卡扣除", .expense, "HKD", 86400) // ED04
        assertCase("鋼琴課程 HKD 2,400.00 已付款成功，共8堂", .expense, "HKD", 240000) // ED05
        assertCase("語言考試費 HKD 2,150.00 已付款成功", .expense, "HKD", 215000) // ED06
        assertCase("大學宿舍費 HKD 6,300.00 已透過繳費靈支付", .expense, "HKD", 630000) // ED07
        assertCase("獎學金 HKD 10,000.00 已存入你的戶口", .income, "HKD", 1000000) // ED08
        assertCase("學費退款 HKD 2,425.00 已退回你的戶口", .income, "HKD", 242500) // ED09
        assertCase("補習社退回未上課堂費 HKD 400.00 已存入你的戶口", .income, "HKD", 40000) // ED10
        assertCase("兼職補習收入 HKD 3,200.00 已存入你的戶口", .income, "HKD", 320000) // ED11
        assertCase("興趣班材料費 HKD 180.00 已透過 PayMe 支付", .expense, "HKD", 18000) // ED12
        assertCase("校車費 HKD 980.00 已自動扣除", .expense, "HKD", 98000) // ED13
        assertCase("海外課程 USD 499.00 charged to your card", .expense, "USD", 49900) // ED14
        assertCase("考試改期手續費 HKD 320.00 已付款成功", .expense, "HKD", 32000) // ED15
        assertCase("學生八達通增值 HKD 200.00 已由銀行戶口轉賬", .transfer, "HKD", 20000) // ED16
        assertIgnored("學校取錄通知：全年學費 HKD 58,200.00，請回覆接受學位") // ED17
        assertIgnored("獎學金申請審核中，最高可獲 HKD 10,000.00，結果稍後公布") // ED18
        assertIgnored("補習課程尚餘4堂，續購價 HKD 1,600.00") // ED19
        assertIgnored("考試報名將於星期五截止，考試費 HKD 1,120.00，請盡快報名") // ED20
    }

    func testPetCare() {
        assertCase("獸醫診金連藥費 HKD 860.00 已付款成功", .expense, "HKD", 86000) // PT01
        assertCase("貓糧 HKD 428.00 已由信用卡扣除", .expense, "HKD", 42800) // PT02
        assertCase("寵物美容 HKD 380.00 已透過 PayMe 支付", .expense, "HKD", 38000) // PT03
        assertCase("寵物寄養費 HKD 1,200.00 已付款成功", .expense, "HKD", 120000) // PT04
        assertCase("貓砂 HKD 156.00 已付款成功", .expense, "HKD", 15600) // PT05
        assertCase("寵物保險月費 HKD 189.00 已自動扣除", .expense, "HKD", 18900) // PT06
        assertCase("寵物疫苗 HKD 320.00 已付款成功", .expense, "HKD", 32000) // PT07
        assertCase("寵物保險索償 HKD 2,140.00 已存入你的戶口", .income, "HKD", 214000) // PT08
        assertCase("寵物店退款 HKD 428.00 已退回你的信用卡", .income, "HKD", 42800) // PT09
        assertCase("寄養按金 HKD 500.00 已退回你的戶口", .income, "HKD", 50000) // PT10
        assertCase("上門餵貓服務 HKD 600.00 已透過轉數快支付俾寵物保姆", .expense, "HKD", 60000) // PT11
        assertCase("狗隻訓練課程 HKD 2,800.00 已付款成功", .expense, "HKD", 280000) // PT12
        assertCase("寵物醫院手術訂金 HKD 8,000.00 已付款，尾數出院時支付", .expense, "HKD", 800000) // PT13
        assertCase("海外寵物用品 USD 74.50 charged to your card", .expense, "USD", 7450) // PT14
        assertCase("貓抓板 HKD 129.00，運費 HKD 30.00，合共 HKD 159.00 已扣除", .expense, "HKD", 15900) // PT15
        assertCase("朋友代買貓糧，你已透過 PayMe 支付 HKD 214.00 俾朋友", .expense, "HKD", 21400) // PT16
        assertIgnored("疫苗到期提醒：請預約接種，費用約 HKD 320.00") // PT17
        assertIgnored("寵物美容套票尚餘3次，續購價 HKD 1,140.00") // PT18
        assertIgnored("寵物保險將於下月到期，請續保，保費 HKD 2,268.00") // PT19
        assertIgnored("獸醫手術報價約 HKD 12,000.00，請確認是否進行") // PT20
    }

    func testTravel() {
        assertCase("機票 HKD 3,842.00 已由信用卡扣除", .expense, "HKD", 384200) // TV01
        assertCase("酒店房費 HKD 2,360.00 已付款成功", .expense, "HKD", 236000) // TV02
        assertCase("旅遊保險 HKD 286.00 已付款成功", .expense, "HKD", 28600) // TV03
        assertCase("簽證申請費 HKD 640.00 已透過繳費靈支付", .expense, "HKD", 64000) // TV04
        assertCase("數據漫遊日費 HKD 68.00 已自動扣除", .expense, "HKD", 6800) // TV05
        assertCase("行李寄艙費 HKD 420.00 已付款成功", .expense, "HKD", 42000) // TV06
        assertCase("機票退款 HKD 3,842.00 已退回你的信用卡", .income, "HKD", 384200) // TV07
        assertCase("酒店按金 HKD 1,000.00 已退回你的戶口", .income, "HKD", 100000) // TV08
        assertCase("旅遊保險索償 HKD 1,580.00 已存入你的戶口", .income, "HKD", 158000) // TV09
        assertCase("航空公司延誤賠償 HKD 600.00 已存入你的戶口", .income, "HKD", 60000) // TV10
        assertCase("日本酒店 JPY 48,000 charged to your card", .expense, "JPY", 48000) // TV11
        assertCase("高鐵車票 CNY 538.00 已透過微信支付扣除", .expense, "CNY", 53800) // TV12
        assertCase("旅行團訂金 HKD 2,000.00 已付款，尾數出發前支付", .expense, "HKD", 200000) // TV13
        assertCase("機場貴賓室 HKD 380.00 已付款成功", .expense, "HKD", 38000) // TV14
        assertCase("外幣兌換：已由港幣戶口轉賬 HKD 5,000.00 至外幣戶口", .transfer, "HKD", 500000) // TV15
        assertCase("朋友代訂機票，你已透過轉數快支付 HKD 1,921.00 俾朋友", .expense, "HKD", 192100) // TV16
        assertIgnored("酒店預訂提醒：明日入住，房費每晚 HKD 1,180.00，到店支付") // TV17
        assertIgnored("飛行里數 12,500 將於月底到期，可兌換機票價值 HKD 1,250.00") // TV18
        assertIgnored("機票價格提示：台北來回低至 HKD 1,288.00，立即訂購") // TV19
        assertIgnored("旅遊保險索償申請已收到，索償 HKD 1,580.00 審核中") // TV20
    }

    func testDigitalTelecomSubscriptions() {
        assertCase("流動電話月費 HKD 198.00 已自動扣除", .expense, "HKD", 19800) // DG01
        assertCase("家居寬頻月費 HKD 298.00 已自動扣除", .expense, "HKD", 29800) // DG02
        assertCase("雲端儲存年費 HKD 228.00 已由信用卡扣除", .expense, "HKD", 22800) // DG03
        assertCase("串流影視月費 HKD 93.00 已扣除", .expense, "HKD", 9300) // DG04
        assertCase("音樂串流月費 HKD 58.00 已扣除", .expense, "HKD", 5800) // DG05
        assertCase("軟件訂閱 USD 20.00 charged to your card", .expense, "USD", 2000) // DG06
        assertCase("手機維修費 HKD 1,480.00 已付款成功", .expense, "HKD", 148000) // DG07
        assertCase("電訊商退回多收月費 HKD 198.00 已退回你的戶口", .income, "HKD", 19800) // DG08
        assertCase("舊手機回收款 HKD 2,300.00 已存入你的戶口", .income, "HKD", 230000) // DG09
        assertCase("應用程式退款 HKD 68.00 已退回你的信用卡", .income, "HKD", 6800) // DG10
        assertCase("預付電話卡增值 HKD 100.00 已由銀行戶口轉賬", .transfer, "HKD", 10000) // DG11
        assertCase("域名續期費 USD 16.99 charged to your card", .expense, "USD", 1699) // DG12
        assertCase("人工智能訂閱 HKD 156.00 已扣除", .expense, "HKD", 15600) // DG13
        assertCase("電子書 HKD 88.00 已付款成功", .expense, "HKD", 8800) // DG14
        assertCase("遊戲內購 HKD 78.00 已扣除", .expense, "HKD", 7800) // DG15
        assertCase("寬頻安裝費 HKD 680.00 已付款成功", .expense, "HKD", 68000) // DG16
        assertIgnored("串流影視免費試用將於三日後結束，之後月費 HKD 93.00") // DG17
        assertIgnored("電話月費將於下月上調至 HKD 228.00，下期生效") // DG18
        assertIgnored("你的雲端儲存尚餘 2GB，升級年費 HKD 228.00") // DG19
        assertIgnored("手機以舊換新估價約 HKD 2,300.00，僅供參考") // DG20
    }

    func testCharityCommunity() {
        assertCase("慈善捐款 HKD 500.00 已透過轉數快支付俾慈善機構", .expense, "HKD", 50000) // CH01
        assertCase("月捐 HKD 200.00 已自動扣除", .expense, "HKD", 20000) // CH02
        assertCase("賣旗捐款 HKD 100.00 已透過 PayMe 支付", .expense, "HKD", 10000) // CH03
        assertCase("社區中心活動費 HKD 150.00 已付款成功", .expense, "HKD", 15000) // CH04
        assertCase("宗教團體奉獻 HKD 1,000.00 已透過轉數快支付", .expense, "HKD", 100000) // CH05
        assertCase("義工活動交通費報銷 HKD 86.00 已存入你的戶口", .income, "HKD", 8600) // CH06
        assertCase("慈善機構退回重複捐款 HKD 500.00 已退回你的戶口", .income, "HKD", 50000) // CH07
        assertCase("社區食物銀行資助 HKD 800.00 已存入你的戶口", .income, "HKD", 80000) // CH08
        assertCase("籌款晚宴門票 HKD 1,280.00 已付款成功", .expense, "HKD", 128000) // CH09
        assertCase("廟宇香油錢 HKD 300.00 已透過八達通扣除", .expense, "HKD", 30000) // CH10
        assertCase("街坊福利會會費 HKD 120.00 已付款成功", .expense, "HKD", 12000) // CH11
        assertCase("災害救援捐款 USD 50.00 charged to your card", .expense, "USD", 5000) // CH12
        assertCase("慈善跑報名費 HKD 350.00 已付款成功", .expense, "HKD", 35000) // CH13
        assertCase("義賣貨品收入 HKD 2,460.00 已存入你的戶口", .income, "HKD", 246000) // CH14
        assertCase("代朋友捐款，你已透過 PayMe 支付 HKD 250.00 俾朋友", .expense, "HKD", 25000) // CH15
        assertCase("社區中心按金 HKD 500.00 已退回你的戶口", .income, "HKD", 50000) // CH16
        assertIgnored("月捐將於下月開始扣除 HKD 200.00，如需更改請聯絡我們") // CH17
        assertIgnored("捐款收據已發出，捐款 HKD 500.00 可申請退稅") // CH18
        assertIgnored("慈善機構呼籲捐款，目標籌得 HKD 1,000,000.00，請支持") // CH19
        assertIgnored("義工活動尚餘5個名額，活動費 HKD 150.00，請報名") // CH20
    }

    func testVehicleAppliance() {
        assertCase("汽車保險年費 HKD 6,840.00 已由信用卡扣除", .expense, "HKD", 684000) // AU01
        assertCase("車輛牌照費 HKD 5,794.00 已透過繳費靈支付", .expense, "HKD", 579400) // AU02
        assertCase("汽車維修費 HKD 4,280.00 已付款成功", .expense, "HKD", 428000) // AU03
        assertCase("入油 HKD 620.00 已由信用卡扣除", .expense, "HKD", 62000) // AU04
        assertCase("洗車費 HKD 180.00 已透過 PayMe 支付", .expense, "HKD", 18000) // AU05
        assertCase("雪櫃維修費 HKD 950.00 已付款成功", .expense, "HKD", 95000) // AU06
        assertCase("冷氣機清洗 HKD 680.00 已透過轉數快支付俾師傅", .expense, "HKD", 68000) // AU07
        assertCase("洗衣機 HKD 4,599.00 已由信用卡扣除", .expense, "HKD", 459900) // AU08
        assertCase("汽車保險索償 HKD 12,600.00 已存入你的戶口", .income, "HKD", 1260000) // AU09
        assertCase("舊車出售款 HKD 68,000.00 已存入你的戶口", .income, "HKD", 6800000) // AU10
        assertCase("電器延長保養退款 HKD 899.00 已退回你的信用卡", .income, "HKD", 89900) // AU11
        assertCase("汽車按揭供款 HKD 5,420.00 已自動扣除", .expense, "HKD", 542000) // AU12
        assertCase("驗車費 HKD 585.00 已付款成功", .expense, "HKD", 58500) // AU13
        assertCase("家居電器分期首期 HKD 383.25 已扣除，共12期", .expense, "HKD", 38325) // AU14
        assertCase("師傅上門檢查費 HKD 300.00 已付款，維修報價稍後提供", .expense, "HKD", 30000) // AU15
        assertCase("朋友代付洗車費，你已透過 PayMe 支付 HKD 90.00 俾朋友", .expense, "HKD", 9000) // AU16
        assertIgnored("汽車維修報價 HKD 4,280.00，請確認是否維修") // AU17
        assertIgnored("電器延長保養將於下月到期，請續保，保費 HKD 899.00") // AU18
        assertIgnored("汽車保險續保提醒：保費 HKD 6,840.00，請於到期日前繳付") // AU19
        assertIgnored("分期計劃尚餘11期，每期 HKD 383.25") // AU20
    }

    func testSecondhandCollectibles() {
        assertCase("二手相機 HKD 4,800.00 已透過轉數快支付俾賣家", .expense, "HKD", 480000) // SH01
        assertCase("二手波鞋出售收入 HKD 650.00 已存入你的戶口", .income, "HKD", 65000) // SH02
        assertCase("平台出售手錶收入 HKD 8,200.00，平台佣金 HKD 410.00 已扣除", .income, "HKD", 820000) // SH03
        assertCase("收藏卡 HKD 1,350.00 已付款成功", .expense, "HKD", 135000) // SH04
        assertCase("模型訂金 HKD 300.00 已付款，尾數到貨時支付", .expense, "HKD", 30000) // SH05
        assertCase("拍賣落槌價 HKD 12,000.00，買家佣金 HKD 1,800.00，合共 HKD 13,800.00 已扣除", .expense, "HKD", 1380000) // SH06
        assertCase("二手傢俬出售收入 HKD 1,900.00 已存入你的戶口", .income, "HKD", 190000) // SH07
        assertCase("買家退貨退款 HKD 650.00 已退回買家戶口", .expense, "HKD", 65000) // SH08
        assertCase("興趣班材料 HKD 260.00 已透過 PayMe 支付", .expense, "HKD", 26000) // SH09
        assertCase("攝影器材租借按金 HKD 2,000.00 已退回你的戶口", .income, "HKD", 200000) // SH10
        assertCase("樂器維修費 HKD 720.00 已付款成功", .expense, "HKD", 72000) // SH11
        assertCase("海外收藏品 USD 145.00 charged to your card", .expense, "USD", 14500) // SH12
        assertCase("平台結算收入 HKD 3,460.00 已存入你的戶口", .income, "HKD", 346000) // SH13
        assertCase("二手平台推廣費 HKD 98.00 已扣除", .expense, "HKD", 9800) // SH14
        assertCase("朋友夾買模型，你已透過 PayMe 支付 HKD 450.00 俾朋友", .expense, "HKD", 45000) // SH15
        assertCase("買家已付款 HKD 980.00，款項已存入你的電子錢包", .income, "HKD", 98000) // SH16
        assertIgnored("你的出價 HKD 12,000.00 已被超越，請提高出價") // SH17
        assertIgnored("收藏品估價約 HKD 15,000.00，僅供參考") // SH18
        assertIgnored("買家承諾付款 HKD 980.00，尚未收到款項") // SH19
        assertIgnored("二手相機放售中，售價 HKD 4,800.00，有意請聯絡") // SH20
    }
}
