import XCTest
@testable import AutoLedgerHK

/// v4.1.157 area B parser corpus + capture dedup（本地，未 push）：
/// 交通八達通汽車／公用事業電訊／餐飲超市／醫療寵物／
/// 教育家庭照顧／旅遊／工作收入生意／銀行錢包轉數快／
/// 混合金額陷阱共 180 條新合成 HK 訊息，Linux 用真
/// parser compile 跑過（harness 見 hidden_files/
/// r157b-harness，首跑 164/180，修後 180/180；probe
/// control 18/18；r118/r114/r110 回歸各 180/180）。
/// 修咗：全月通續購提醒、隧道費收費表將生效、停電補償
/// 將於下期抵扣、保險預先批核保障上限、取錄通知學費、
/// 行程提醒房價、股息宣派每股、發票已發出等待付款靜默
/// 入帳；工會會費從薪金扣除當收入、供應商貨款轉數快
/// 支付跌轉賬、信用卡／海外簽賬已入賬當收入／轉賬、
/// 消費已扣除夾現金回贈當收入；訂金已付夾尾數已扣除
/// 揀訂金、晚餐總額夾份額揀總額。儲值卡增值跟 prior
/// rounds 係轉賬。Capture dedup：補中英商戶 alias，
/// 同一筆雙通知寫法唔同都認到同一商戶。
final class V4157AreaBParserCorpusDedupTests: XCTestCase {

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


    func testTransportOctopusCar() {
        assertCase("八達通自動增值 HKD 250.00 已由信用卡扣除並存入八達通", .transfer, "HKD", 25000) // TR01
        assertCase("港鐵車費 HKD 14.50 已由八達通扣除，八達通餘額 HKD 386.20", .expense, "HKD", 1450) // TR02
        assertCase("九巴車費 HKD 9.80 已透過八達通扣除", .expense, "HKD", 980) // TR03
        assertCase("的士車費 HKD 87.00 已透過 PayMe 支付俾司機", .expense, "HKD", 8700) // TR04
        assertCase("停車場時租 HKD 46.00 已由八達通扣除", .expense, "HKD", 4600) // TR05
        assertCase("停車場月租 HKD 3,200.00 已透過轉數快支付", .expense, "HKD", 320000) // TR06
        assertCase("紅磡海底隧道費 HKD 20.00 已由自動繳費扣除", .expense, "HKD", 2000) // TR07
        assertCase("油站入油 HKD 612.40 已由信用卡扣除，獲 612 積分", .expense, "HKD", 61240) // TR08
        assertCase("電動車充電費 HKD 98.60 已付款成功", .expense, "HKD", 9860) // TR09
        assertCase("天星小輪船費 HKD 6.50 已由八達通扣除", .expense, "HKD", 650) // TR10
        assertCase("專線小巴車費 HKD 12.80 已透過八達通扣除", .expense, "HKD", 1280) // TR11
        assertCase("電車車費 HKD 3.00 已由八達通扣除", .expense, "HKD", 300) // TR12
        assertCase("跨境巴士車票 HKD 150.00 已付款成功", .expense, "HKD", 15000) // TR13
        assertCase("機場快綫車票 HKD 115.00 已由信用卡扣除", .expense, "HKD", 11500) // TR14
        assertCase("汽車保險保費 HKD 6,480.00 已付款成功", .expense, "HKD", 648000) // TR15
        assertCase("汽車維修費 HKD 2,860.00 已透過轉數快支付俾車房", .expense, "HKD", 286000) // TR16
        assertIgnored("港鐵通知：下月起成人車費將調整至 HKD 15.00，詳情請查閱") // TR17
        assertIgnored("全月通續購提醒：月票 HKD 655.00，請於到期前續購") // TR18
        assertIgnored("停車場推廣：時租低至 HKD 18.00，首兩小時免費，立即登記") // TR19
        assertIgnored("隧道費收費表：私家車每程 HKD 25.00，將於下月生效") // TR20
    }

    func testUtilitiesTelecom() {
        assertCase("中電電費 HKD 843.20 已自動扣除，戶口結餘 HKD 18,204.55", .expense, "HKD", 84320) // UT01
        assertCase("港燈電費 HKD 512.70 已透過繳費靈支付", .expense, "HKD", 51270) // UT02
        assertCase("煤氣費 HKD 238.40 已自動扣除", .expense, "HKD", 23840) // UT03
        assertCase("水費及排污費合共 HKD 391.00 已繳付成功", .expense, "HKD", 39100) // UT04
        assertCase("家居寬頻月費 HKD 298.00 已由信用卡扣除", .expense, "HKD", 29800) // UT05
        assertCase("流動電話月費 HKD 168.00 已自動扣除，數據用量 42GB", .expense, "HKD", 16800) // UT06
        assertCase("外遊數據通行證 HKD 88.00 已付款成功，即日生效", .expense, "HKD", 8800) // UT07
        assertCase("預付卡增值 HKD 100.00 已透過支付寶香港支付", .transfer, "HKD", 10000) // UT08
        assertCase("iCloud 儲存空間月費 HKD 78.00 已由信用卡扣除", .expense, "HKD", 7800) // UT09
        assertCase("域名續期費 HKD 145.00 已付款成功", .expense, "HKD", 14500) // UT10
        assertCase("電費按金退款 HKD 600.00 已退回你的戶口", .income, "HKD", 60000) // UT11
        assertCase("寬頻安裝費 HKD 680.00 已付款成功", .expense, "HKD", 68000) // UT12
        assertCase("手機分期第 7 期 HKD 416.00 已由信用卡扣除，分期總額 HKD 9,984.00", .expense, "HKD", 41600) // UT13
        assertCase("電費逾期附加費 HKD 42.00 已從戶口扣除", .expense, "HKD", 4200) // UT14
        assertCase("寬頻重新接駁費 HKD 300.00 已付款成功", .expense, "HKD", 30000) // UT15
        assertCase("電費回贈 HKD 120.00 已存入你的戶口", .income, "HKD", 12000) // UT16
        assertIgnored("中電賬單已發出，本期電費 HKD 843.20，請於到期日前繳付") // UT17
        assertIgnored("預計下期電費約 HKD 900.00，實際金額以賬單為準") // UT18
        assertIgnored("寬頻升級優惠：月費低至 HKD 198.00，立即申請享免安裝費") // UT19
        assertIgnored("停電補償將於下期賬單抵扣 HKD 100.00，請留意賬單") // UT20
    }

    func testDiningGrocery() {
        assertCase("茶餐廳消費 HKD 68.00 已由信用卡扣除", .expense, "HKD", 6800) // DG01
        assertCase("百佳超級市場消費 HKD 436.50 已付款成功", .expense, "HKD", 43650) // DG02
        assertCase("街市買餸 HKD 215.00 已透過轉數快支付俾檔主", .expense, "HKD", 21500) // DG03
        assertCase("麵包店消費 HKD 54.00 已由八達通扣除", .expense, "HKD", 5400) // DG04
        assertCase("咖啡店消費 HKD 92.00 已透過 PayMe 支付", .expense, "HKD", 9200) // DG05
        assertCase("外賣訂單 HKD 164.00，送餐費 HKD 25.00，合共 HKD 189.00 已扣除", .expense, "HKD", 18900) // DG06
        assertCase("超市送貨訂單 HKD 728.00 已由信用卡扣除，免運費", .expense, "HKD", 72800) // DG07
        assertCase("餐廳訂枱訂金 HKD 500.00 已付款成功", .expense, "HKD", 50000) // DG08
        assertCase("酒樓宴會尾數 HKD 18,600.00 已透過轉數快支付", .expense, "HKD", 1860000) // DG09
        assertCase("火鍋店消費 HKD 856.00 已由信用卡扣除，另加一服務費已包括", .expense, "HKD", 85600) // DG10
        assertCase("壽司店消費 HKD 623.00 已付款成功", .expense, "HKD", 62300) // DG11
        assertCase("點心茶樓消費 HKD 312.00 已透過八達通扣除", .expense, "HKD", 31200) // DG12
        assertCase("便利店消費 HKD 47.50 已由八達通扣除", .expense, "HKD", 4750) // DG13
        assertCase("涼茶舖消費 HKD 38.00 已透過支付寶香港支付", .expense, "HKD", 3800) // DG14
        assertCase("生日蛋糕訂購 HKD 428.00 已付款成功", .expense, "HKD", 42800) // DG15
        assertCase("變壞食品退款 HKD 86.00 已退回你的信用卡", .income, "HKD", 8600) // DG16
        assertIgnored("餐廳新餐牌：招牌套餐 HKD 128.00 起，歡迎訂座") // DG17
        assertIgnored("訂座提醒：今晚七時四位，預計人均消費約 HKD 350.00") // DG18
        assertIgnored("超市推廣：買滿 HKD 300.00 送 HKD 50.00 現金券，優惠期至星期日") // DG19
        assertIgnored("外賣平台優惠：滿 HKD 150.00 減 HKD 40.00，立即落單") // DG20
    }

    func testMedicalPet() {
        assertCase("診所診金連藥費合共 HKD 620.00 已付款成功", .expense, "HKD", 62000) // MD01
        assertCase("牙科洗牙費 HKD 780.00 已由信用卡扣除", .expense, "HKD", 78000) // MD02
        assertCase("物理治療費 HKD 850.00 已透過轉數快支付", .expense, "HKD", 85000) // MD03
        assertCase("中醫診金 HKD 450.00，藥費 HKD 280.00，合共 HKD 730.00 已支付", .expense, "HKD", 73000) // MD04
        assertCase("藥房購藥 HKD 236.00 已由八達通扣除", .expense, "HKD", 23600) // MD05
        assertCase("身體檢查套餐 HKD 2,880.00 已付款成功", .expense, "HKD", 288000) // MD06
        assertCase("流感疫苗接種費 HKD 320.00 已透過 PayMe 支付", .expense, "HKD", 32000) // MD07
        assertCase("配眼鏡費用 HKD 1,680.00 已由信用卡扣除", .expense, "HKD", 168000) // MD08
        assertCase("獸醫診金連藥費 HKD 1,240.00 已付款成功", .expense, "HKD", 124000) // MD09
        assertCase("寵物糧食訂購 HKD 589.00 已由信用卡扣除", .expense, "HKD", 58900) // MD10
        assertCase("寵物美容費 HKD 420.00 已透過轉數快支付", .expense, "HKD", 42000) // MD11
        assertCase("寵物寄宿費 HKD 1,350.00 已付款成功", .expense, "HKD", 135000) // MD12
        assertCase("醫療保險索償 HKD 4,200.00 已存入你的戶口", .income, "HKD", 420000) // MD13
        assertCase("公司醫療報銷 HKD 620.00 已存入你的戶口", .income, "HKD", 62000) // MD14
        assertCase("私家醫院入院按金 HKD 20,000.00 已由信用卡扣除", .expense, "HKD", 2000000) // MD15
        assertCase("救護車服務費 HKD 1,150.00 已付款成功", .expense, "HKD", 115000) // MD16
        assertIgnored("覆診提醒：明日上午十時，診金約 HKD 600.00，請準時到達") // MD17
        assertIgnored("保險預先批核：住院保障上限 HKD 80,000.00，請出院時結算") // MD18
        assertIgnored("疫苗接種提醒：寵物疫苗即將到期，接種費約 HKD 380.00，請預約") // MD19
        assertIgnored("寵物寄宿報價 HKD 1,350.00，報價有效期七天，請確認預訂") // MD20
    }

    func testEducationFamilyCare() {
        assertCase("學校學費 HKD 12,400.00 已自動扣除", .expense, "HKD", 1240000) // ED01
        assertCase("補習費 HKD 2,400.00 已透過轉數快支付俾補習社", .expense, "HKD", 240000) // ED02
        assertCase("公開考試報名費 HKD 2,860.00 已付款成功", .expense, "HKD", 286000) // ED03
        assertCase("教科書費用 HKD 1,126.00 已由信用卡扣除", .expense, "HKD", 112600) // ED04
        assertCase("校巴費 HKD 980.00 已自動扣除", .expense, "HKD", 98000) // ED05
        assertCase("學校午膳費 HKD 720.00 已透過繳費靈支付", .expense, "HKD", 72000) // ED06
        assertCase("校服費用 HKD 864.00 已付款成功", .expense, "HKD", 86400) // ED07
        assertCase("鋼琴課程月費 HKD 1,600.00 已透過轉數快支付", .expense, "HKD", 160000) // ED08
        assertCase("游泳課程費 HKD 1,280.00 已由信用卡扣除", .expense, "HKD", 128000) // ED09
        assertCase("幼稚園雜費 HKD 2,150.00 已付款成功", .expense, "HKD", 215000) // ED10
        assertCase("外傭薪金 HKD 4,990.00 已透過轉數快支付", .expense, "HKD", 499000) // ED11
        assertCase("外傭僱員再培訓徵款 HKD 9,600.00 已繳付成功", .expense, "HKD", 960000) // ED12
        assertCase("托兒服務月費 HKD 6,800.00 已自動扣除", .expense, "HKD", 680000) // ED13
        assertCase("安老院舍月費 HKD 18,500.00 已透過轉數快支付", .expense, "HKD", 1850000) // ED14
        assertCase("獎學金 HKD 10,000.00 已存入你的戶口", .income, "HKD", 1000000) // ED15
        assertCase("學生交通津貼 HKD 1,200.00 已存入你的戶口", .income, "HKD", 120000) // ED16
        assertIgnored("學校取錄通知：全年學費 HKD 62,000.00，請於限期前回覆接受學位") // ED17
        assertIgnored("課程簡介：文憑課程學費 HKD 48,000.00，現正招生，立即報名") // ED18
        assertIgnored("考試費繳費提醒：金額 HKD 2,860.00，請於截止日前繳付") // ED19
        assertIgnored("獎學金申請現正接受，最高可獲 HKD 20,000.00，審批中") // ED20
    }

    func testTravel() {
        assertCase("國泰航空機票 HKD 4,286.00 已由信用卡扣除", .expense, "HKD", 428600) // TV01
        assertCase("酒店房費 HKD 2,940.00 已預付成功", .expense, "HKD", 294000) // TV02
        assertCase("酒店退房結賬 HKD 736.00 已由信用卡扣除", .expense, "HKD", 73600) // TV03
        assertCase("旅遊保險保費 HKD 486.00 已付款成功", .expense, "HKD", 48600) // TV04
        assertCase("寄艙行李費 HKD 520.00 已由信用卡扣除", .expense, "HKD", 52000) // TV05
        assertCase("旅行團團費 HKD 8,999.00 已付款成功", .expense, "HKD", 899900) // TV06
        assertCase("主題樂園門票兩張合共 HKD 1,398.00 已付款成功", .expense, "HKD", 139800) // TV07
        assertCase("高鐵車票 CNY 628.00 已透過微信支付扣除", .expense, "CNY", 62800) // TV08
        assertCase("澳門渡輪船票 MOP 175.00 已付款成功", .expense, "MOP", 17500) // TV09
        assertCase("日本酒店 JPY 32,400 已由信用卡扣除，折合 HKD 1,684.80", .expense, "JPY", 32400) // TV10
        assertCase("機票退款 HKD 3,920.00 已退回你的信用卡", .income, "HKD", 392000) // TV11
        assertCase("航班延誤賠償 HKD 1,500.00 已存入你的戶口", .income, "HKD", 150000) // TV12
        assertCase("簽證申請費 HKD 1,240.00 已付款成功", .expense, "HKD", 124000) // TV13
        assertCase("護照相片費用 HKD 120.00 已透過八達通扣除", .expense, "HKD", 12000) // TV14
        assertCase("機場貴賓室入場費 HKD 380.00 已由信用卡扣除", .expense, "HKD", 38000) // TV15
        assertCase("外幣兌換手續費 HKD 75.00 已從戶口扣除", .expense, "HKD", 7500) // TV16
        assertIgnored("機票價格提示：東京來回低至 HKD 2,180.00，立即預訂") // TV17
        assertIgnored("酒店預訂已確認，到店支付房費 HKD 2,940.00，請出示確認編號") // TV18
        assertIgnored("行程提醒：明日入住酒店，房價每晚 HKD 1,470.00，請準時辦理入住") // TV19
        assertIgnored("飛行里數將到期，可兌換機票價值約 HKD 1,800.00，請盡快兌換") // TV20
    }

    func testWorkIncomeBusiness() {
        assertCase("薪金 HKD 38,500.00 已存入你的戶口", .income, "HKD", 3850000) // WK01
        assertCase("年終花紅 HKD 42,000.00 已存入你的戶口", .income, "HKD", 4200000) // WK02
        assertCase("銷售佣金 HKD 6,750.00 已存入你的戶口", .income, "HKD", 675000) // WK03
        assertCase("加班津貼 HKD 2,340.00 已隨薪金存入你的戶口", .income, "HKD", 234000) // WK04
        assertCase("自由工作發票款項 HKD 16,800.00 已存入你的戶口", .income, "HKD", 1680000) // WK05
        assertCase("平台提現 HKD 9,420.00 已存入你的銀行戶口", .income, "HKD", 942000) // WK06
        assertCase("收到租客租金 HKD 17,500.00，已存入你的戶口", .income, "HKD", 1750000) // WK07
        assertCase("股票股息 HKD 3,186.00 已存入你的戶口", .income, "HKD", 318600) // WK08
        assertCase("存款利息 HKD 842.00 已存入你的戶口", .income, "HKD", 84200) // WK09
        assertCase("退稅 HKD 5,430.00 已存入你的戶口", .income, "HKD", 543000) // WK10
        assertCase("強積金自願性供款 HKD 2,000.00 已扣賬並存入強積金戶口", .transfer, "HKD", 200000) // WK11
        assertCase("工會會費 HKD 120.00 已從薪金扣除", .expense, "HKD", 12000) // WK12
        assertCase("專業學會年費 HKD 1,850.00 已付款成功", .expense, "HKD", 185000) // WK13
        assertCase("工作器材報銷 HKD 2,499.00 已存入你的戶口", .income, "HKD", 249900) // WK14
        assertCase("客戶應酬餐費 HKD 1,860.00 已由信用卡扣除", .expense, "HKD", 186000) // WK15
        assertCase("供應商貨款 HKD 24,600.00 已透過轉數快支付", .expense, "HKD", 2460000) // WK16
        assertIgnored("糧單已發出，請登入查閱本月薪金 HKD 38,500.00 明細") // WK17
        assertIgnored("花紅計劃：合資格員工最高可獲 HKD 50,000.00，詳情請查閱") // WK18
        assertIgnored("股息已宣派，每股 HKD 0.85，將於下月派付") // WK19
        assertIgnored("發票已發出，金額 HKD 16,800.00，等待客戶付款") // WK20
    }

    func testBankWalletFPS() {
        assertCase("轉數快已送出 HKD 1,200.00 俾朋友", .expense, "HKD", 120000) // BK01
        assertCase("轉數快收到 HKD 1,200.00，已存入你的戶口", .income, "HKD", 120000) // BK02
        assertCase("已由儲蓄戶口轉賬 HKD 10,000.00 至你的支票戶口", .transfer, "HKD", 1000000) // BK03
        assertCase("信用卡還款 HKD 9,860.00 已成功從戶口扣除", .transfer, "HKD", 986000) // BK04
        assertCase("私人貸款每月還款 HKD 3,945.00 已自動扣除", .expense, "HKD", 394500) // BK05
        assertCase("信用卡現金回贈 HKD 386.00 已存入你的信用卡戶口", .income, "HKD", 38600) // BK06
        assertCase("戶口服務月費 HKD 50.00 已從戶口扣除", .expense, "HKD", 5000) // BK07
        assertCase("支付寶香港付款 HKD 268.00 已成功扣除", .expense, "HKD", 26800) // BK08
        assertCase("微信支付付款 CNY 198.00 已成功扣除", .expense, "CNY", 19800) // BK09
        assertCase("拍住賞增值 HKD 500.00 已由銀行戶口扣除並存入拍住賞", .transfer, "HKD", 50000) // BK10
        assertCase("PayMe 收到朋友 HKD 450.00，已存入你的 PayMe 戶口", .income, "HKD", 45000) // BK11
        assertCase("PayMe 已支付 HKD 450.00 俾朋友", .expense, "HKD", 45000) // BK12
        assertCase("櫃員機提款 HKD 2,000.00 已成功提取，戶口結餘 HKD 26,540.00", .expense, "HKD", 200000) // BK13
        assertCase("現金存款 HKD 8,000.00 已存入你的戶口", .income, "HKD", 800000) // BK14
        assertCase("信用卡簽賬 HKD 1,299.00 已入賬，商戶：電器店，可用額度 HKD 48,701.00", .expense, "HKD", 129900) // BK15
        assertCase("支票存款 HKD 15,000.00 已入賬並存入你的戶口", .income, "HKD", 1500000) // BK16
        assertIgnored("驗證碼 483920，你正在登入網上銀行，切勿向任何人透露") // BK17
        assertIgnored("小心釣魚訊息：你的戶口將被凍結，立即點擊連結核實 HKD 10,000.00") // BK18
        assertIgnored("信用卡額度提升優惠：新額度高達 HKD 120,000.00，立即申請") // BK19
        assertIgnored("信用卡月結單已發出，最低還款額 HKD 986.00，請於到期日前還款") // BK20
    }

    func testMixedTraps() {
        assertCase("原價 HKD 1,280.00，折扣 HKD 320.00，實際支付 HKD 960.00 已扣除", .expense, "HKD", 96000) // MX01
        assertCase("小計 HKD 600.00，加一服務費 HKD 60.00，合共 HKD 660.00 已付款", .expense, "HKD", 66000) // MX02
        assertCase("訂金 HKD 2,000.00 已付，今次支付尾數 HKD 6,000.00 已扣除", .expense, "HKD", 600000) // MX03
        assertCase("分期付款第 3 期 HKD 833.00 已扣除，總額 HKD 9,996.00 共12期", .expense, "HKD", 83300) // MX04
        assertCase("積分抵扣 HKD 200.00，實際支付 HKD 599.00 已由信用卡扣除", .expense, "HKD", 59900) // MX05
        assertCase("消費 HKD 2,000.00 已扣除，享 5% 現金回贈，最高回贈 HKD 500.00", .expense, "HKD", 200000) // MX06
        assertCase("信用卡簽賬 HKD 746.00 已入賬，戶口結餘 HKD 12,480.00", .expense, "HKD", 74600) // MX07
        assertCase("海外簽賬 USD 120.00 已入賬，匯率 7.82，折合 HKD 938.40", .expense, "USD", 12000) // MX08
        assertCase("部分退款 HKD 240.00 已退回你的信用卡，原交易 HKD 960.00", .income, "HKD", 24000) // MX09
        assertCase("晚餐總額 HKD 1,440.00，四人夾錢，你已支付你的份額 HKD 360.00 俾朋友", .expense, "HKD", 36000) // MX10
        assertCase("貸款還款本金 HKD 3,600.00，利息 HKD 345.00，合共 HKD 3,945.00 已扣除", .expense, "HKD", 394500) // MX11
        assertCase("港幣一千二百元已透過轉數快支付俾業主", .expense, "HKD", 120000) // MX12
        assertCase("ＨＫＤ ３８６．００ 已付款成功，商戶：書店", .expense, "HKD", 38600) // MX13
        assertCase("支付宝香港付款 HKD 156.00 已成功扣除", .expense, "HKD", 15600) // MX14
        assertCase("Card transaction HKD 529.00 has been charged to your card ending 4321", .expense, "HKD", 52900) // MX15
        assertCase("信用卡退款 -HKD 529.00 已入賬", .income, "HKD", 52900) // MX16
        assertIgnored("裝修報價 HKD 96,000.00，請確認後安排施工") // MX17
        assertIgnored("預計維修費約 HKD 2,800.00，實際收費以檢查結果為準") // MX18
        assertIgnored("預授權 HKD 1,500.00 已凍結，尚未正式扣除") // MX19
        assertIgnored("付款失敗 HKD 529.00，未有扣除任何金額，請重試") // MX20
    }

    func testCompletedControlsNotSwallowed() {
        assertCase("全月通續購 HKD 655.00 已由八達通扣除，續購提醒已完成", .expense, "HKD", 65500) // P01
        assertCase("隧道費 HKD 25.00 已自動扣除，收費表將於下月更新", .expense, "HKD", 2500) // P02
        assertCase("停電補償 HKD 100.00 已存入你的戶口，下期賬單抵扣安排取消", .income, "HKD", 10000) // P03
        assertCase("保險索償 HKD 6,800.00 已存入你的戶口，預先批核上限 HKD 80,000.00", .income, "HKD", 680000) // P04
        assertCase("學費 HKD 62,000.00 已繳付成功，取錄通知已回覆接受學位", .expense, "HKD", 6200000) // P05
        assertCase("酒店房費 HKD 2,940.00 已由信用卡扣除，行程提醒：明日辦理入住", .expense, "HKD", 294000) // P06
        assertCase("股息 HKD 3,186.00 已派付並存入你的戶口，每股 HKD 0.85", .income, "HKD", 318600) // P07
        assertCase("發票款項 HKD 16,800.00 已存入你的戶口，發票已發出等待客戶付款記錄已更新", .income, "HKD", 1680000) // P08
        assertCase("強積金僱員供款 HKD 1,500.00 已從薪金扣除並存入強積金戶口", .transfer, "HKD", 150000) // P09
        assertCase("供應商退款 HKD 1,200.00 已退回你的戶口", .income, "HKD", 120000) // P10
        assertCase("信用卡簽賬退款 HKD 529.00 已入賬，商戶：電器店", .income, "HKD", 52900) // P11
        assertCase("現金回贈 HKD 386.00 已存入你的信用卡戶口", .income, "HKD", 38600) // P12
        assertCase("信用卡還款 HKD 9,860.00 已成功扣除，本期簽賬 HKD 9,860.00", .transfer, "HKD", 986000) // P13
        assertCase("訂金 HKD 1,000.00 及尾數 HKD 4,000.00，合共 HKD 5,000.00 已付款", .expense, "HKD", 500000) // P14
        assertCase("晚餐總額 HKD 1,440.00 已由信用卡扣除", .expense, "HKD", 144000) // P15
        assertCase("薪金 HKD 38,500.00 已存入你的戶口，工會會費 HKD 120.00 已從薪金扣除", .income, "HKD", 3850000) // P16
        assertIgnored("全月通續購提醒：月票 HKD 655.00，請於到期前續購") // P17
        assertIgnored("股息已宣派，每股 HKD 0.85，將於下月派付") // P18
    }

    /// Capture dedup：銀行英文 descriptor／app 中文名／
    /// 中文長名係同一商戶，canonical 要收斂做同一個 key，
    /// 疑似重複 badge 同合併 alias 證據先成立。
    func testCaptureDedupMerchantAliases() {
        let pairs: [(String, String)] = [
            ("譚仔三哥", "TamJai SamGor"),
            ("譚仔三哥米線", "譚仔"),
            ("7仔", "7-Eleven"),
            ("七仔", "SEVEN ELEVEN"),
            ("麥當勞餐廳", "McDonald's"),
            ("星巴克咖啡", "Starbucks Coffee"),
            ("屈臣氏藥房", "Watsons"),
            ("萬寧藥房", "Mannings"),
            ("豐澤電器", "Fortress"),
            ("百老匯電器", "Broadway"),
            ("大家樂餐廳", "Cafe de Coral"),
            ("美心西餅", "Maxim's"),
            ("一田百貨", "Yata"),
            ("香港電視", "HKTVmall"),
            ("香港航空", "Hong Kong Airlines"),
            ("香港快運", "HK Express"),
            ("國泰航空", "Cathay"),
            ("旋轉拍賣", "Carousell"),
            ("蝦皮購物", "Shopee"),
            ("客路", "Klook"),
            ("攜程旅行", "Trip.com"),
            ("中國移動香港", "CMHK"),
            ("貨拉拉", "GoGoVan"),
            ("順豐速運", "SF Express"),
            ("香港郵政", "Hong Kong Post"),
            ("運輸署", "Transport Department"),
            ("稅務局", "Inland Revenue Department"),
        ]
        for (first, second) in pairs {
            XCTAssertEqual(
                DuplicateDetector.canonicalMerchant(
                    DuplicateDetector.normalizedMerchant(first)),
                DuplicateDetector.canonicalMerchant(
                    DuplicateDetector.normalizedMerchant(second)),
                "\(first) vs \(second)")
            XCTAssertTrue(
                DuplicateDetector.merchantsSimilar(first, second),
                "\(first) vs \(second)")
        }
        // 唔同商戶唔好亂配。
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("譚仔三哥", "麥當勞"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("7仔", "OK便利店"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("香港航空", "國泰航空"))
    }

    /// Capture dedup：同一條訊息全形／簡體／零寬字元
    /// 變體 fingerprint 要相同，exact 去重先擋到重複入帳。
    func testCaptureDedupFingerprintVariants() {
        let base = "信用卡簽賬 HKD 529.00 已入賬，商戶：電器店"
        XCTAssertEqual(BankMessageParser.fingerprint(for: base),
                       BankMessageParser.fingerprint(
                           for: "信用卡簽賬 ＨＫＤ ５２９．００ 已入賬，商戶：電器店"))
        XCTAssertEqual(BankMessageParser.fingerprint(for: base),
                       BankMessageParser.fingerprint(
                           for: "信用卡签账 HKD 529.00 已入账，商戶：電器店"))
        XCTAssertEqual(BankMessageParser.fingerprint(for: base),
                       BankMessageParser.fingerprint(
                           for: "信用卡簽賬\u{200B} HKD 529.00 已入賬，商戶：電器店"))
        XCTAssertNotEqual(BankMessageParser.fingerprint(for: base),
                          BankMessageParser.fingerprint(
                              for: "信用卡簽賬 HKD 530.00 已入賬，商戶：電器店"))
    }
}
