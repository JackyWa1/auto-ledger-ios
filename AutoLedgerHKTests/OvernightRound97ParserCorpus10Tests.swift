import XCTest
@testable import AutoLedgerHK

/// Overnight round97 parser corpus10（本地，未 push）：物業
/// 租金／泊車油費電動車充電／串流遊戲／慈善捐款／匯款
/// 外匯／證券股息／補習學費／寵物獸醫／旅遊機票酒店
/// 共 180 條合成訊息喺 Linux 用真 parser compile 跑過
/// （harness 見 hidden_files/r97-harness）。修咗：物業
/// 估價報告估值當轉賬、租約續期邀請新租金當租金支出、
/// 疫苗提醒請預約費用約當醫療支出靜默入帳；租金捐款
/// 轉賬至業主慈善機構當自己轉賬、地產代理佣金同證券
/// 交易佣金已扣除當薪金收入、英文 EV charging 已扣除
/// 同遊戲內購里數購買已付款當轉賬、退款已退回原付款
/// 方式當轉賬、匯款手續費已扣除當轉賬、電匯學費已
/// 成功匯出當支出、跨境匯款收款人已收到當收入。捐款
/// 收據跟 round31 設計忽略、外幣提款跟 BK16 設計支出、
/// JPY minor unit 係圓唔乘 100。
final class OvernightRound97ParserCorpus10Tests: XCTestCase {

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


    func testPropertyRent() {
        assertCase("租金 HKD 16,500.00 已轉賬至業主戶口，付款成功", .expense, "HKD", 1650000) // PR01
        assertCase("管理費 HKD 2,380.00 已轉賬至管理公司，付款成功", .expense, "HKD", 238000) // PR02
        assertCase("按揭供款 HKD 21,340.55 已於今日從戶口扣除", .expense, "HKD", 2134055) // PR03
        assertCase("租客租金 HKD 18,000.00 已存入你的戶口", .income, "HKD", 1800000) // PR04
        assertCase("租約按金 HKD 33,000.00 已退回你的銀行戶口", .income, "HKD", 3300000) // PR05
        assertCase("臨時買賣合約訂金 HKD 150,000.00 已付款，爽約不設退款", .expense, "HKD", 15000000) // PR06
        assertCase("地產代理佣金 HKD 82,500.00 已扣除，交易完成", .expense, "HKD", 8250000) // PR07
        assertCase("印花稅 HKD 225,000.00 已繳付成功", .expense, "HKD", 22500000) // PR08
        assertCase("律師費及雜費 HKD 12,800.00 已轉賬至律師行", .expense, "HKD", 1280000) // PR09
        assertCase("維修基金供款 HKD 4,600.00 已自動扣除", .expense, "HKD", 460000) // PR10
        assertCase("冷氣維修費 HKD 1,850.00 已付款成功，師傅已完成維修", .expense, "HKD", 185000) // PR11
        assertCase("業主退回多收管理費 HKD 620.00，已存入你的戶口", .income, "HKD", 62000) // PR12
        assertCase("Your rent of HKD 19,200.00 has been paid to the landlord", .expense, "HKD", 1920000) // PR13
        assertCase("Mortgage repayment HKD 17,980.30 debited successfully", .expense, "HKD", 1798030) // PR14
        assertCase("車位租金 HKD 3,800.00 已自動轉賬扣除", .expense, "HKD", 380000) // PR15
        assertCase("差餉及地租 HKD 3,120.00 已繳付，物業地址沙田", .expense, "HKD", 312000) // PR16
        assertIgnored("物業估價報告：你的單位估值約 HKD 6,800,000.00，僅供參考") // PR17
        assertIgnored("租約續期邀請：新租金每月 HKD 17,500.00，請於月底前回覆") // PR18
        assertIgnored("通知：租金將於下月起上調 HKD 800.00，新租約生效後收取") // PR19
        assertIgnored("按揭貸款申請已批核，貸款額 HKD 4,200,000.00，請安排提取") // PR20
    }

    func testParkingFuelEV() {
        assertCase("停車場泊車費 HKD 96.00 已扣除，停泊3小時", .expense, "HKD", 9600) // PK01
        assertCase("停車場月租 HKD 3,450.00 已自動扣除", .expense, "HKD", 345000) // PK02
        assertCase("電動車充電費 HKD 142.60 已付款成功，充電完成", .expense, "HKD", 14260) // PK03
        assertCase("Tesla 超級充電 HKD 118.40 已扣賬", .expense, "HKD", 11840) // PK04
        assertCase("油站入油 HKD 650.00 已付款成功，汽油42公升", .expense, "HKD", 65000) // PK05
        assertCase("柴油費 HKD 520.00 已由信用卡扣除", .expense, "HKD", 52000) // PK06
        assertCase("充電錢包增值 HKD 300.00 成功，餘額 HKD 412.00", .transfer, "HKD", 30000) // PK07
        assertCase("油卡增值 HKD 1,000.00 成功，餘額 HKD 1,240.00", .transfer, "HKD", 100000) // PK08
        assertCase("入油回贈 HKD 65.00 已存入你的油卡賬戶", .income, "HKD", 6500) // PK09
        assertCase("停車場月租取消，退款 HKD 1,725.00 已退回信用卡", .income, "HKD", 172500) // PK10
        assertCase("違例泊車定額罰款 HKD 320.00 已繳付成功", .expense, "HKD", 32000) // PK11
        assertCase("洗車及打蠟 HKD 480.00 已付款成功", .expense, "HKD", 48000) // PK12
        assertCase("EV charging fee HKD 96.80 has been deducted from your account", .expense, "HKD", 9680) // PK13
        assertCase("Parking fee HKD 75.00 paid successfully, exit gate opened", .expense, "HKD", 7500) // PK14
        assertCase("充電服務費連停車費 HKD 210.00 已扣除", .expense, "HKD", 21000) // PK15
        assertCase("隧道費及泊車費 HKD 145.00 已從易通行賬戶扣除", .expense, "HKD", 14500) // PK16
        assertIgnored("通知：電動車充電收費將於下月調整，每度電加 HKD 0.50") // PK17
        assertIgnored("油價提示：汽油價格下調 HKD 0.30，優惠至星期日") // PK18
        assertIgnored("你有泊車優惠券面值 HKD 50.00 將於本月底到期，請盡快使用") // PK19
        assertIgnored("停車場月租 HKD 3,450.00 將於下月1日自動扣除，請確保餘額充足") // PK20
    }

    func testStreamingGames() {
        assertCase("Netflix 月費 HKD 93.00 已扣除，訂閱繼續有效", .expense, "HKD", 9300) // ST01
        assertCase("Disney+ 年費 HKD 918.00 已付款成功", .expense, "HKD", 91800) // ST02
        assertCase("Spotify Premium HKD 58.00 已自動扣除", .expense, "HKD", 5800) // ST03
        assertCase("YouTube Premium HKD 78.00 已扣賬", .expense, "HKD", 7800) // ST04
        assertCase("遊戲內購 HKD 388.00 已付款成功，寶石已到賬", .expense, "HKD", 38800) // ST05
        assertCase("PlayStation 遊戲 HKD 468.00 已扣除並已下載", .expense, "HKD", 46800) // ST06
        assertCase("Steam 錢包增值 HKD 400.00 成功，餘額 HKD 512.00", .transfer, "HKD", 40000) // ST07
        assertCase("Apple 帳戶增值 HKD 200.00 成功，餘額 HKD 260.00", .transfer, "HKD", 20000) // ST08
        assertCase("串流訂閱退款 HKD 93.00 已退回你的信用卡", .income, "HKD", 9300) // ST09
        assertCase("遊戲預購取消，退款 HKD 468.00 已退回原付款方式", .income, "HKD", 46800) // ST10
        assertCase("Now TV 月費 HKD 268.00 已自動扣除", .expense, "HKD", 26800) // ST11
        assertCase("電子書訂閱 HKD 88.00 已付款成功", .expense, "HKD", 8800) // ST12
        assertCase("Your Netflix subscription HKD 93.00 has been charged successfully", .expense, "HKD", 9300) // ST13
        assertCase("In-game purchase USD 9.99 charged successfully", .expense, "USD", 999) // ST14
        assertCase("雲端儲存月費 HKD 23.00 已扣除", .expense, "HKD", 2300) // ST15
        assertCase("健身應用程式年費 HKD 588.00 已付款成功", .expense, "HKD", 58800) // ST16
        assertIgnored("Netflix 通知：月費將於下個賬單周期調整至 HKD 108.00") // ST17
        assertIgnored("免費試用將於3日後結束，之後每月收費 HKD 78.00，可隨時取消") // ST18
        assertIgnored("訂閱已取消，下期將不會收取 HKD 58.00，服務至月底有效") // ST19
        assertIgnored("遊戲限時優惠：禮包原價 HKD 388.00，現價 HKD 194.00，立即購買") // ST20
    }

    func testCharityDonations() {
        assertCase("每月捐款 HKD 300.00 已自動扣除，受惠機構：香港紅十字會", .expense, "HKD", 30000) // CH01
        assertCase("一次性捐款 HKD 1,000.00 已付款成功，謝謝你的支持", .expense, "HKD", 100000) // CH02
        assertCase("慈善晚宴門票 HKD 2,500.00 已扣除，收益撥捐兒童基金", .expense, "HKD", 250000) // CH03
        assertCase("義賣活動付款 HKD 450.00 已成功，款項全數捐出", .expense, "HKD", 45000) // CH04
        assertCase("捐款 HKD 500.00 已轉賬至慈善機構戶口", .expense, "HKD", 50000) // CH05
        assertCase("慈善機構退回重複捐款 HKD 300.00，已存入你的戶口", .income, "HKD", 30000) // CH06
        assertCase("籌款活動退款 HKD 200.00 已退回信用卡，活動取消", .income, "HKD", 20000) // CH07
        assertCase("助養兒童每月捐款 HKD 280.00 已扣除", .expense, "HKD", 28000) // CH08
        assertCase("災難救援捐款 HKD 800.00 已付款成功", .expense, "HKD", 80000) // CH09
        assertCase("慈善跑報名費 HKD 350.00 已扣除", .expense, "HKD", 35000) // CH10
        assertCase("Your monthly donation of HKD 250.00 has been charged successfully", .expense, "HKD", 25000) // CH11
        assertIgnored("捐款收據：已收到你的捐款 HKD 1,200.00，可作扣稅用途") // CH12
        assertCase("舊衣回收服務費 HKD 120.00 已付款成功", .expense, "HKD", 12000) // CH13
        assertCase("食物銀行捐贈物資運費 HKD 180.00 已扣除", .expense, "HKD", 18000) // CH14
        assertCase("慈善義工保險費 HKD 95.00 已付款成功", .expense, "HKD", 9500) // CH15
        assertCase("社區中心會員費 HKD 600.00 已扣除，收益支持長者服務", .expense, "HKD", 60000) // CH16
        assertIgnored("僱主配對捐款 HKD 1,000.00 已由公司直接捐出，你毋須付款") // CH17
        assertIgnored("捐款承諾已登記，每月 HKD 300.00 將於下月起開始扣除") // CH18
        assertIgnored("籌款目標 HKD 500,000.00 已達成八成，邀請你參與捐款") // CH19
        assertIgnored("慈善機構邀請：建議捐款金額 HKD 500.00，點擊連結了解詳情") // CH20
    }

    func testRemittanceFX() {
        assertCase("跨境匯款 HKD 20,000.00 已成功匯出至收款人戶口", .transfer, "HKD", 2000000) // RM01
        assertCase("海外匯款 USD 3,000.00 已存入你的外幣戶口", .income, "USD", 300000) // RM02
        assertCase("收到海外親友匯款 HKD 15,000.00，已入賬", .income, "HKD", 1500000) // RM03
        assertCase("匯款手續費 HKD 120.00 已從戶口扣除", .expense, "HKD", 12000) // RM04
        assertCase("外幣兌換：買入 USD 2,000.00，兌換金額已扣除", .transfer, "USD", 200000) // RM05
        assertCase("外幣兌換：賣出 EUR 1,500.00，款項已存入港元戶口", .transfer, "EUR", 150000) // RM06
        assertCase("匯款退回 HKD 20,000.00 已存入你的戶口，收款資料有誤", .income, "HKD", 2000000) // RM07
        assertCase("電匯至英國大學學費 GBP 8,500.00 已成功匯出", .transfer, "GBP", 850000) // RM08
        assertCase("人民幣匯款 CNY 30,000.00 已成功匯出至內地戶口", .transfer, "CNY", 3000000) // RM09
        assertCase("外幣提款 USD 500.00 已成功，現金已提取", .expense, "USD", 50000) // RM10
        assertCase("匯款代理費 HKD 85.00 已扣除，匯款處理中", .expense, "HKD", 8500) // RM11
        assertCase("Your remittance of HKD 10,000.00 has been sent successfully", .transfer, "HKD", 1000000) // RM12
        assertCase("Incoming wire transfer USD 1,250.00 credited to your account", .income, "USD", 125000) // RM13
        assertCase("外幣兌換手續費 HKD 50.00 已扣除", .expense, "HKD", 5000) // RM14
        assertCase("跨境匯款至菲律賓 HKD 5,000.00 已成功，收款人已收到", .transfer, "HKD", 500000) // RM15
        assertCase("日圓兌換 JPY 100,000 已完成，款項已扣除", .transfer, "JPY", 100000) // RM16
        assertIgnored("匯率提示：美元兌港元匯率 7.81，兌換 USD 1,000.00 約需 HKD 7,810.00") // RM17
        assertIgnored("預約匯款已登記，HKD 20,000.00 將於明日匯出") // RM18
        assertIgnored("外幣兌換優惠：兌換滿 HKD 10,000.00 可享特惠匯率，立即兌換") // RM19
        assertIgnored("匯款申請已提交，HKD 8,000.00 待批核，尚未匯出") // RM20
    }

    func testSecuritiesDividends() {
        assertCase("股票買入成交 HKD 38,500.00 已扣賬，騰訊100股", .transfer, "HKD", 3850000) // SC01
        assertCase("股票賣出成交 HKD 42,300.00 已存入證券戶口", .transfer, "HKD", 4230000) // SC02
        assertCase("股息 HKD 2,860.00 已存入你的銀行戶口", .income, "HKD", 286000) // SC03
        assertCase("基金派息 HKD 1,240.50 已入賬", .income, "HKD", 124050) // SC04
        assertCase("基金認購 HKD 10,000.00 已扣賬，交易成功", .transfer, "HKD", 1000000) // SC05
        assertCase("基金贖回 HKD 12,480.00 已存入你的戶口", .transfer, "HKD", 1248000) // SC06
        assertCase("新股認購退款 HKD 15,000.00 已退回你的戶口", .transfer, "HKD", 1500000) // SC07
        assertCase("孖展利息 HKD 386.20 已從證券戶口扣除", .expense, "HKD", 38620) // SC08
        assertCase("證券交易佣金 HKD 128.00 已扣除", .expense, "HKD", 12800) // SC09
        assertCase("債券利息 HKD 3,750.00 已存入你的戶口", .income, "HKD", 375000) // SC10
        assertCase("定期存款利息 HKD 1,875.00 已入賬", .income, "HKD", 187500) // SC11
        assertCase("股票股息 USD 420.00 已存入外幣戶口", .income, "USD", 42000) // SC12
        assertCase("Dividend HKD 1,560.00 has been credited to your account", .income, "HKD", 156000) // SC13
        assertCase("證券戶口月費 HKD 50.00 已扣除", .expense, "HKD", 5000) // SC14
        assertCase("基金管理費 HKD 240.00 已從基金戶口扣除", .expense, "HKD", 24000) // SC15
        assertCase("供股認購 HKD 9,600.00 已扣賬，股份將於下週存入", .transfer, "HKD", 960000) // SC16
        assertIgnored("新股認購申請已提交，凍結資金 HKD 30,000.00，待抽籤結果") // SC17
        assertIgnored("證券戶口結餘 HKD 286,420.00，持倉市值已更新") // SC18
        assertIgnored("股價提示：騰訊股價升穿 HKD 400.00，你持有100股") // SC19
        assertIgnored("股息公布：每股派息 HKD 2.40，將於下月派發") // SC20
    }

    func testTuitionTutoring() {
        assertCase("補習月費 HKD 1,600.00 已轉賬至補習社，付款成功", .expense, "HKD", 160000) // TU01
        assertCase("鋼琴課程學費 HKD 2,400.00 已付款成功", .expense, "HKD", 240000) // TU02
        assertCase("大學學費分期 HKD 12,100.00 已自動扣除", .expense, "HKD", 1210000) // TU03
        assertCase("國際學校學費 HKD 68,000.00 已轉賬至學校戶口", .expense, "HKD", 6800000) // TU04
        assertCase("考試報名費 HKD 2,150.00 已扣除", .expense, "HKD", 215000) // TU05
        assertCase("教材及書簿費 HKD 1,380.00 已付款成功", .expense, "HKD", 138000) // TU06
        assertCase("退學退費 HKD 8,400.00 已退回你的銀行戶口", .income, "HKD", 840000) // TU07
        assertCase("獎學金 HKD 20,000.00 已存入你的戶口", .income, "HKD", 2000000) // TU08
        assertCase("學生資助津貼 HKD 5,600.00 已入賬", .income, "HKD", 560000) // TU09
        assertCase("網上課程費用 USD 199.00 已付款成功", .expense, "USD", 19900) // TU10
        assertCase("語言課程學費 HKD 4,800.00 已扣除，課程下週開始", .expense, "HKD", 480000) // TU11
        assertCase("補習社退回多收學費 HKD 800.00，已存入你的戶口", .income, "HKD", 80000) // TU12
        assertCase("Tuition fee HKD 9,600.00 has been paid successfully", .expense, "HKD", 960000) // TU13
        assertCase("幼稚園雜費 HKD 2,850.00 已轉賬至幼稚園", .expense, "HKD", 285000) // TU14
        assertCase("游泳班學費 HKD 1,200.00 已付款成功", .expense, "HKD", 120000) // TU15
        assertCase("學生貸款還款 HKD 2,340.00 已自動扣除", .expense, "HKD", 234000) // TU16
        assertIgnored("課程報名已預留學位，學費 HKD 4,800.00 請於開課前繳付") // TU17
        assertIgnored("通知：下學年學費將上調 HKD 1,200.00，詳情稍後公布") // TU18
        assertIgnored("免費試堂價值 HKD 400.00，名額有限，立即登記") // TU19
        assertIgnored("助學金申請已獲批核，HKD 5,600.00 將於下月存入戶口") // TU20
    }

    func testPetsVet() {
        assertCase("獸醫診金及藥費 HKD 1,280.00 已付款成功", .expense, "HKD", 128000) // PT01
        assertCase("貓隻絕育手術費 HKD 2,600.00 已扣除", .expense, "HKD", 260000) // PT02
        assertCase("寵物美容及沖涼 HKD 480.00 已付款成功", .expense, "HKD", 48000) // PT03
        assertCase("寵物保險保費 HKD 3,680.00 已自動扣除", .expense, "HKD", 368000) // PT04
        assertCase("寵物保險索償 HKD 4,250.00 已存入你的戶口", .income, "HKD", 425000) // PT05
        assertCase("寵物寄宿訂金 HKD 900.00 已付款，取消不設退款", .expense, "HKD", 90000) // PT06
        assertCase("寵物食品訂閱 HKD 560.00 已扣除，已安排送貨", .expense, "HKD", 56000) // PT07
        assertCase("領養費及晶片費 HKD 1,100.00 已付款成功", .expense, "HKD", 110000) // PT08
        assertCase("寵物牙科治療 HKD 3,900.00 已轉賬至獸醫診所", .expense, "HKD", 390000) // PT09
        assertCase("獸醫診所退回多收費用 HKD 260.00，已存入你的戶口", .income, "HKD", 26000) // PT10
        assertCase("狗隻訓練課程 HKD 3,200.00 已付款成功", .expense, "HKD", 320000) // PT11
        assertCase("寵物用品 HKD 735.50 已扣除，訂單已確認", .expense, "HKD", 73550) // PT12
        assertCase("Vet consultation HKD 850.00 paid successfully", .expense, "HKD", 85000) // PT13
        assertCase("寵物醫療檢查 HKD 1,650.00 已付款，報告稍後發出", .expense, "HKD", 165000) // PT14
        assertCase("貓砂及糧食 HKD 620.00 已自動扣除，定期訂購", .expense, "HKD", 62000) // PT15
        assertCase("寵物寄宿尾數 HKD 1,800.00 已付款成功，貓隻已接回", .expense, "HKD", 180000) // PT16
        assertIgnored("疫苗提醒：你的貓隻疫苗將到期，檢查費用約 HKD 720.00，請預約") // PT17
        assertIgnored("寵物保險續期通知，來年保費 HKD 3,980.00，請於到期日前繳付") // PT18
        assertIgnored("寵物寄宿預約已確認，費用 HKD 2,700.00 請於入住時付款") // PT19
        assertIgnored("寵物美容套票價值 HKD 2,400.00，限時優惠立即購買") // PT20
    }

    func testTravelNotices() {
        assertCase("機票 HKD 3,480.00 付款成功，訂票編號 XYZ789", .expense, "HKD", 348000) // TV01
        assertCase("酒店訂單 HKD 2,860.00 付款成功，入住日期下月", .expense, "HKD", 286000) // TV02
        assertCase("航班延誤賠償 HKD 2,400.00 已存入你的戶口", .income, "HKD", 240000) // TV03
        assertCase("行李遺失賠償 HKD 4,800.00 已入賬", .income, "HKD", 480000) // TV04
        assertCase("額外行李費 HKD 560.00 已扣除", .expense, "HKD", 56000) // TV05
        assertCase("選位費 HKD 320.00 已付款成功", .expense, "HKD", 32000) // TV06
        assertCase("酒店度假村費 USD 120.00 已從信用卡扣除", .expense, "USD", 12000) // TV07
        assertCase("東京酒店簽賬 JPY 68,000 已扣除", .expense, "JPY", 68000) // TV08
        assertCase("Airbnb 房東收入 HKD 6,420.00 已存入你的戶口", .income, "HKD", 642000) // TV09
        assertCase("機票部分退款 HKD 1,150.00 已退回信用卡", .income, "HKD", 115000) // TV10
        assertCase("旅遊 eSIM HKD 128.00 已付款成功，已啟用", .expense, "HKD", 12800) // TV11
        assertCase("簽證申請費 HKD 1,240.00 已扣除", .expense, "HKD", 124000) // TV12
        assertCase("機場貴賓室通行證 HKD 480.00 已付款成功", .expense, "HKD", 48000) // TV13
        assertCase("里數購買 HKD 2,750.00 已扣除，里數已入賬", .expense, "HKD", 275000) // TV14
        assertCase("酒店取消費 HKD 1,430.00 已從信用卡扣除", .expense, "HKD", 143000) // TV15
        assertCase("Flight ticket USD 642.00 charged successfully", .expense, "USD", 64200) // TV16
        assertIgnored("航班將於明日出發，機票總額 HKD 3,480.00，請提前辦理登機") // TV17
        assertIgnored("酒店預訂已確認，房價 HKD 2,860.00 請於入住時付款") // TV18
        assertIgnored("機票價格提示：你關注的航線現價 HKD 2,980.00，立即訂票") // TV19
        assertIgnored("里數將於月底到期，價值約 HKD 1,500.00，請盡快兌換") // TV20
    }
}
