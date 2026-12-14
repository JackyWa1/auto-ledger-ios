import XCTest
@testable import AutoLedgerHK

/// Overnight round65 parser corpus6（本地，未 push）：投資證券／
/// 平台自由工作收入／慈善禮金／汽車／寵物家居，繁體＋英文＋
/// 內地平台共 180 條合成訊息喺 Linux 用真 parser compile 跑過
/// （harness 見 hidden_files/r65-harness）。修咗：新股截止入場費／
/// 買賣訂單取消處理中／收益預估／捐款退稅證明／月捐將扣除／
/// 隧道費月結單／預約到場先俾當交易入帳；騎手報酬送餐收入／
/// 買家已付款／二手賣出／AdSense issued／affiliate commission
/// 方向反轉做支出、平台服務費佣金扣除當收入、義賣收入交通
/// 補助當支出、教會奉獻功德款外傭人工當轉賬、結婚禮金已收到
/// 當支出；加密貨幣買賣／債券到期贖回當收入支出（本金應轉賬）、
/// 內地平台 ¥ 當日圓金額縮 100 倍、外幣兌換扣除港幣揀錯外幣
/// 腿、積分兌換實付現金當轉賬、月捐已扣除成功俾未來扣賬吞。
final class OvernightRound65ParserCorpus6Tests: XCTestCase {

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


    func testInvestment() {
        assertCase("富途證券：買入股票 00700 已成交，成交金額 HKD 38,400.00，佣金 HKD 18.00", .transfer, "HKD", 3840000) // IV01
        assertCase("富途證券：賣出股票 09988 已成交，成交金額 HKD 21,750.00 已存入證券戶口", .transfer, "HKD", 2175000) // IV02
        assertCase("老虎證券：買入美股 AAPL 已成交，成交金額 USD 1,850.00", .transfer, "USD", 185000) // IV03
        assertCase("盈透證券：賣出美股 TSLA 已成交，成交金額 USD 2,340.50", .transfer, "USD", 234050) // IV04
        assertCase("HSBC：股息 HKD 1,260.00 已存入你的戶口（00005 滙豐控股）", .income, "HKD", 126000) // IV05
        assertCase("中銀香港：派息 HKD 845.20 已入賬，股票代號 00941", .income, "HKD", 84520) // IV06
        assertCase("Futu: Dividend USD 42.18 credited to your securities account", .income, "USD", 4218) // IV07
        assertCase("債券票息 HKD 2,500.00 已存入你的銀行戶口", .income, "HKD", 250000) // IV08
        assertCase("基金分派 HKD 618.35 已入賬，基金名稱：亞洲債券基金", .income, "HKD", 61835) // IV09
        assertCase("證券佣金 HKD 25.00 已從你的證券戶口扣除", .expense, "HKD", 2500) // IV10
        assertCase("股票印花稅 HKD 384.00 已扣除，交易編號 S12345", .expense, "HKD", 38400) // IV11
        assertCase("孖展利息 HKD 412.60 已從證券戶口扣除", .expense, "HKD", 41260) // IV12
        assertCase("證券平台費 HKD 15.00 已扣除", .expense, "HKD", 1500) // IV13
        assertCase("存倉費 HKD 100.00 已從你的證券戶口扣除", .expense, "HKD", 10000) // IV14
        assertCase("月供股票 HKD 5,000.00 已從銀行戶口扣除並買入 02800", .transfer, "HKD", 500000) // IV15
        assertCase("基金認購 HKD 20,000.00 已扣賬，基金名稱：環球股票基金", .transfer, "HKD", 2000000) // IV16
        assertCase("基金贖回 HKD 18,432.10 已存入你的銀行戶口", .transfer, "HKD", 1843210) // IV17
        assertCase("證券戶口入金 HKD 50,000.00 已完成，資金已到賬", .transfer, "HKD", 5000000) // IV18
        assertCase("證券戶口出金 HKD 30,000.00 已轉入你的銀行戶口", .transfer, "HKD", 3000000) // IV19
        assertCase("新股認購 HKD 15,150.00 已扣賬，股票代號 01234", .transfer, "HKD", 1515000) // IV20
        assertCase("新股退款 HKD 7,575.00 已退回你的銀行戶口，未獲配發部分", .transfer, "HKD", 757500) // IV21
        assertCase("定期存款 HKD 100,000.00 已開立，年利率 3.8%", .transfer, "HKD", 10000000) // IV22
        assertCase("定期存款到期，本金 HKD 100,000.00 已存入你的戶口，利息 HKD 1,900.00", .transfer, "HKD", 10000000) // IV23
        assertCase("定期存款利息 HKD 1,900.00 已入賬", .income, "HKD", 190000) // IV24
        assertCase("外幣兌換：已兌換 USD 1,000.00，扣除 HKD 7,812.00", .transfer, "HKD", 781200) // IV25
        assertCase("加密貨幣買入已成交，成交金額 HKD 8,000.00，幣種 BTC", .transfer, "HKD", 800000) // IV26
        assertCase("加密貨幣賣出已成交，成交金額 HKD 9,250.00 已存入戶口", .transfer, "HKD", 925000) // IV27
        assertCase("HashKey：買入 ETH 已成交，成交金額 HKD 6,400.00", .transfer, "HKD", 640000) // IV28
        assertCase("OSL：賣出 BTC 已成交，成交金額 HKD 12,800.00", .transfer, "HKD", 1280000) // IV29
        assertCase("強積金基金轉換已完成，轉換金額 HKD 85,000.00", .transfer, "HKD", 8500000) // IV30
        assertCase("綠色債券認購 HKD 10,000.00 已扣賬", .transfer, "HKD", 1000000) // IV31
        assertCase("債券到期贖回 HKD 50,000.00 已存入你的戶口", .transfer, "HKD", 5000000) // IV32
        assertCase("股票借貸利息收入 HKD 128.40 已入賬", .income, "HKD", 12840) // IV33
        assertCase("證券戶口結餘利息 HKD 36.75 已存入戶口", .income, "HKD", 3675) // IV34
        assertCase("Futu: Bought 100 shares of 00700, total amount HKD 38,400.00 settled", .transfer, "HKD", 3840000) // IV35
    }

    func testGigPlatformIncome() {
        assertCase("foodpanda：送遞員收入 HKD 1,284.50 已存入你的銀行戶口", .income, "HKD", 128450) // GW01
        assertCase("Deliveroo：騎手報酬 HKD 986.00 已發放至你的戶口", .income, "HKD", 98600) // GW02
        assertCase("Uber Eats：送餐收入 HKD 742.30 已入賬", .income, "HKD", 74230) // GW03
        assertCase("Keeta：外賣員收入 HKD 1,150.00 已存入戶口", .income, "HKD", 115000) // GW04
        assertCase("Lalamove：司機收入 HKD 2,340.00 已發放", .income, "HKD", 234000) // GW05
        assertCase("GoGoX：送貨收入 HKD 1,875.60 已存入你的戶口", .income, "HKD", 187560) // GW06
        assertCase("Carousell：買家已付款 HKD 450.00，款項已存入你的戶口（二手相機）", .income, "HKD", 45000) // GW07
        assertCase("Carousell 賣出二手手機，收到款項 HKD 2,800.00 已入賬", .income, "HKD", 280000) // GW08
        assertCase("YouTube AdSense 收益 USD 128.44 已存入你的銀行戶口", .income, "USD", 12844) // GW09
        assertCase("Google AdSense: payment of USD 96.20 has been issued to your bank account", .income, "USD", 9620) // GW10
        assertCase("Patreon 創作者收入 USD 74.00 已發放至你的戶口", .income, "USD", 7400) // GW11
        assertCase("Twitch 實況收益 USD 58.30 已存入戶口", .income, "USD", 5830) // GW12
        assertCase("自由工作稿費 HKD 3,500.00 已存入你的戶口，客戶：ABC Media", .income, "HKD", 350000) // GW13
        assertCase("設計項目尾款 HKD 8,000.00 已入賬，發票編號 INV-88", .income, "HKD", 800000) // GW14
        assertCase("翻譯服務費 HKD 2,200.00 已收到並存入戶口", .income, "HKD", 220000) // GW15
        assertCase("攝影工作報酬 HKD 4,500.00 已存入你的銀行戶口", .income, "HKD", 450000) // GW16
        assertCase("補習導師收入 HKD 1,600.00 已入賬（私人補習）", .income, "HKD", 160000) // GW17
        assertCase("Airbnb 主人收款 HKD 3,240.00 已存入你的戶口", .income, "HKD", 324000) // GW18
        assertCase("Etsy shop payout USD 212.75 credited to your bank account", .income, "USD", 21275) // GW19
        assertCase("Shopify payout HKD 5,680.20 已存入你的戶口", .income, "HKD", 568020) // GW20
        assertCase("淘寶賣家貨款 ¥1,240.00 已入賬至支付寶", .income, "CNY", 124000) // GW21
        assertCase("閒魚賣出二手耳機，貨款 ¥380.00 已到賬", .income, "CNY", 38000) // GW22
        assertCase("小紅書創作者收益 ¥562.30 已存入錢包", .income, "CNY", 56230) // GW23
        assertCase("Bilibili 創作激勵 ¥218.00 已發放至你的賬戶", .income, "CNY", 21800) // GW24
        assertCase("平台服務費 HKD 86.00 已從你的騎手收入中扣除", .expense, "HKD", 8600) // GW25
        assertCase("Carousell 推廣費 HKD 38.00 已扣除", .expense, "HKD", 3800) // GW26
        assertCase("Etsy listing fee USD 4.80 charged to your card", .expense, "USD", 480) // GW27
        assertCase("自由工作平台佣金 USD 30.00 已扣除", .expense, "USD", 3000) // GW28
        assertCase("稿費預支 HKD 1,000.00 已存入你的戶口，完稿後扣回", .income, "HKD", 100000) // GW29
        assertCase("項目訂金 HKD 5,000.00 已收到，客戶已轉賬至你的戶口", .income, "HKD", 500000) // GW30
        assertCase("版稅收入 HKD 1,845.00 已入賬，書名：《貓島日記》", .income, "HKD", 184500) // GW31
        assertCase("歌曲串流版稅 USD 23.65 已存入戶口", .income, "USD", 2365) // GW32
        assertCase("聯盟行銷佣金 HKD 642.00 已發放至你的戶口", .income, "HKD", 64200) // GW33
        assertCase("Affiliate commission USD 88.00 paid into your account", .income, "USD", 8800) // GW34
        assertCase("二手賣出傢俬，買家已轉賬 HKD 900.00 至你的戶口", .income, "HKD", 90000) // GW35
    }

    func testCharityGifts() {
        assertCase("香港紅十字會：捐款 HKD 500.00 已成功扣除，感謝你的支持", .expense, "HKD", 50000) // CH01
        assertCase("無國界醫生每月捐款 HKD 300.00 已扣賬", .expense, "HKD", 30000) // CH02
        assertCase("樂施會捐款 HKD 1,000.00 已付款成功，收據編號 D123", .expense, "HKD", 100000) // CH03
        assertCase("宣明會助養兒童月捐 HKD 240.00 已自動轉賬扣除", .expense, "HKD", 24000) // CH04
        assertCase("慈善機構捐款 HKD 200.00 已從信用卡扣除", .expense, "HKD", 20000) // CH05
        assertCase("教會奉獻 HKD 800.00 已轉賬成功", .expense, "HKD", 80000) // CH06
        assertCase("寺廟香油錢 HKD 100.00 已付款", .expense, "HKD", 10000) // CH07
        assertCase("婚禮人情 HKD 1,000.00 已轉賬俾阿May", .expense, "HKD", 100000) // CH08
        assertCase("收到婚禮人情 HKD 2,000.00 已存入你的戶口", .income, "HKD", 200000) // CH09
        assertCase("帛金 HKD 500.00 已轉賬俾陳先生家人", .expense, "HKD", 50000) // CH10
        assertCase("滿月酒禮金 HKD 800.00 已付款成功", .expense, "HKD", 80000) // CH11
        assertCase("生日利是 HKD 200.00 已轉賬俾阿妹", .expense, "HKD", 20000) // CH12
        assertCase("收到利是 HKD 500.00 已存入你的 PayMe 賬戶", .income, "HKD", 50000) // CH13
        assertCase("PayMe：阿媽俾咗利是 HKD 1,000.00 你，款項已入賬", .income, "HKD", 100000) // CH14
        assertCase("公司派利是 HKD 100.00 已存入你的戶口", .income, "HKD", 10000) // CH15
        assertCase("結婚禮金 HKD 5,000.00 已收到並存入戶口", .income, "HKD", 500000) // CH16
        assertCase("百日宴禮物 HKD 688.00 已付款成功，商戶：玩具反斗城", .expense, "HKD", 68800) // CH17
        assertCase("慈善義賣收入 HKD 1,320.00 已存入你的戶口", .income, "HKD", 132000) // CH18
        assertCase("籌款活動捐款總額 HKD 8,500.00 已存入慈善戶口", .expense, "HKD", 850000) // CH19
        assertIgnored("捐款退稅證明已發出，捐款金額 HKD 3,000.00") // CH20
        assertIgnored("每月捐款將於下月1日扣除 HKD 300.00，請確保結餘充足") // CH21
        assertIgnored("感謝你登記成為月捐者，每月捐款 HKD 200.00 將於下期開始") // CH22
        assertCase("慈善晚宴門票 HKD 1,500.00 已付款成功", .expense, "HKD", 150000) // CH23
        assertCase("義工交通津貼 HKD 120.00 已存入你的戶口", .income, "HKD", 12000) // CH24
        assertCase("捐血中心：交通補助 HKD 50.00 已發放至你的八達通", .income, "HKD", 5000) // CH25
        assertCase("放生功德款 HKD 360.00 已轉賬成功", .expense, "HKD", 36000) // CH26
        assertCase("殯儀服務費 HKD 28,000.00 已繳付成功", .expense, "HKD", 2800000) // CH27
        assertCase("墓地管理費 HKD 1,200.00 已繳付", .expense, "HKD", 120000) // CH28
        assertCase("婚宴訂金 HKD 20,000.00 已付款成功，酒樓：海景軒", .expense, "HKD", 2000000) // CH29
        assertCase("婚紗攝影尾款 HKD 12,800.00 已扣賬", .expense, "HKD", 1280000) // CH30
    }

    func testCarOwnership() {
        assertCase("Shell 油站入油 HKD 620.50 已付款成功", .expense, "HKD", 62050) // CA01
        assertCase("中石化加油 HKD 540.00 已扣賬", .expense, "HKD", 54000) // CA02
        assertCase("停車場月租 HKD 3,200.00 已自動轉賬扣除", .expense, "HKD", 320000) // CA03
        assertCase("時租停車費 HKD 96.00 已扣除，停車場：海港城", .expense, "HKD", 9600) // CA04
        assertCase("易通行隧道費 HKD 25.00 已從戶口扣除", .expense, "HKD", 2500) // CA05
        assertCase("汽車維修費 HKD 4,850.00 已付款成功，車房：明記汽車", .expense, "HKD", 485000) // CA06
        assertCase("換偈油及檢查 HKD 1,280.00 已付款", .expense, "HKD", 128000) // CA07
        assertCase("輪胎更換 HKD 3,600.00 已扣賬", .expense, "HKD", 360000) // CA08
        assertCase("汽車保險保費 HKD 8,920.00 已繳付成功", .expense, "HKD", 892000) // CA09
        assertCase("車輛牌照續期 HKD 5,794.00 已繳付", .expense, "HKD", 579400) // CA10
        assertCase("驗車費用 HKD 585.00 已付款成功", .expense, "HKD", 58500) // CA11
        assertCase("Tesla 超級充電 HKD 142.60 已扣除", .expense, "HKD", 14260) // CA12
        assertCase("電動車充電費 HKD 88.00 已付款，商戶：中電充電站", .expense, "HKD", 8800) // CA13
        assertCase("洗車服務 HKD 180.00 已付款成功", .expense, "HKD", 18000) // CA14
        assertCase("汽車美容鍍膜 HKD 2,800.00 已扣賬", .expense, "HKD", 280000) // CA15
        assertCase("拖車服務費 HKD 650.00 已付款", .expense, "HKD", 65000) // CA16
        assertCase("交通違例罰款 HKD 450.00 已繳付成功", .expense, "HKD", 45000) // CA17
        assertCase("違例泊車定額罰款 HKD 320.00 已繳付", .expense, "HKD", 32000) // CA18
        assertCase("汽車貸款供款 HKD 6,420.00 已自動轉賬扣除", .expense, "HKD", 642000) // CA19
        assertCase("買車訂金 HKD 10,000.00 已付款成功，車行：豐田陳列室", .expense, "HKD", 1000000) // CA20
        assertCase("賣車收入 HKD 85,000.00 已存入你的戶口，買家已轉賬", .income, "HKD", 8500000) // CA21
        assertCase("汽車保險索償賠付 HKD 12,300.00 已存入你的戶口", .income, "HKD", 1230000) // CA22
        assertCase("車保無索償折扣退款 HKD 890.00 已退回你的信用卡", .income, "HKD", 89000) // CA23
        assertCase("泊車優惠回贈 HKD 60.00 已存入你的戶口", .income, "HKD", 6000) // CA24
        assertCase("油站積分兌換現金券 HKD 100.00 已存入你的賬戶", .income, "HKD", 10000) // CA25
        assertCase("租車費用 HKD 1,450.00 已付款成功，租車公司：Hertz", .expense, "HKD", 145000) // CA26
        assertIgnored("租車按金 HKD 5,000.00 已預授權凍結") // CA27
        assertCase("租車按金退回 HKD 5,000.00 已退回你的信用卡", .income, "HKD", 500000) // CA28
        assertIgnored("隧道費月結單金額 HKD 750.00，到期日為本月28日") // CA29
        assertIgnored("汽車保險續保保費 HKD 9,340.00 將於下月到期，請及時續保") // CA30
    }

    func testPetHomeServices() {
        assertCase("寵物美容 HKD 480.00 已付款成功，店舖：毛孩美容院", .expense, "HKD", 48000) // PH01
        assertCase("寵物寄養費 HKD 1,200.00 已繳付，三晚住宿", .expense, "HKD", 120000) // PH02
        assertCase("貓糧訂購 HKD 386.00 已付款成功，商戶：Petkit 官方店", .expense, "HKD", 38600) // PH03
        assertCase("貓砂 HKD 128.00 已扣賬", .expense, "HKD", 12800) // PH04
        assertCase("寵物保險保費 HKD 2,160.00 已繳付成功", .expense, "HKD", 216000) // PH05
        assertCase("寵物保險索償賠付 HKD 3,400.00 已存入你的戶口", .income, "HKD", 340000) // PH06
        assertCase("上門餵貓服務 HKD 300.00 已轉賬俾阿Ken", .expense, "HKD", 30000) // PH07
        assertCase("家居清潔服務 HKD 680.00 已付款成功", .expense, "HKD", 68000) // PH08
        assertCase("冷氣清洗 HKD 900.00 已付款，兩部冷氣", .expense, "HKD", 90000) // PH09
        assertCase("水喉維修 HKD 750.00 已轉賬俾師傅", .expense, "HKD", 75000) // PH10
        assertCase("電工維修費 HKD 600.00 已付款成功", .expense, "HKD", 60000) // PH11
        assertCase("鎖匠開鎖費 HKD 450.00 已付款", .expense, "HKD", 45000) // PH12
        assertCase("滅蟲服務 HKD 1,100.00 已扣賬", .expense, "HKD", 110000) // PH13
        assertCase("裝修訂金 HKD 30,000.00 已轉賬成功，承辦商：明記裝修", .expense, "HKD", 3000000) // PH14
        assertCase("裝修尾款 HKD 45,000.00 已付款成功", .expense, "HKD", 4500000) // PH15
        assertCase("傢俬訂造 HKD 18,600.00 已扣賬", .expense, "HKD", 1860000) // PH16
        assertCase("搬屋公司費用 HKD 3,800.00 已付款成功", .expense, "HKD", 380000) // PH17
        assertCase("迷你倉月租 HKD 890.00 已自動轉賬扣除", .expense, "HKD", 89000) // PH18
        assertCase("外傭人工 HKD 4,990.00 已轉賬至姐姐戶口", .expense, "HKD", 499000) // PH19
        assertCase("外傭保險保費 HKD 1,450.00 已繳付", .expense, "HKD", 145000) // PH20
        assertCase("鐘點清潔阿姨費用 HKD 320.00 已轉賬成功", .expense, "HKD", 32000) // PH21
        assertCase("園藝服務 HKD 550.00 已付款", .expense, "HKD", 55000) // PH22
        assertCase("家居保險索償賠付 HKD 6,700.00 已入賬", .income, "HKD", 670000) // PH23
        assertCase("裝修公司退款 HKD 2,000.00 已退回你的戶口，未用物料", .income, "HKD", 200000) // PH24
        assertCase("寵物店會員積分兌換 HKD 50.00 已扣減購物金額，實付 HKD 236.00", .expense, "HKD", 23600) // PH25
    }

    func testNoticesAndControls() {
        assertIgnored("富途證券：00700 股價到達 HKD 385.00，你設定嘅到價提示已觸發") // NT01
        assertIgnored("證券戶口結餘為 HKD 128,450.00，購買力 HKD 64,000.00") // NT02
        assertIgnored("新股認購將於明日截止，入場費 HKD 15,150.00") // NT03
        assertIgnored("股息將於下月15日派發，每股派息 HKD 1.26") // NT04
        assertIgnored("你的買入訂單 HKD 38,400.00 已取消，未有成交") // NT05
        assertIgnored("賣出訂單處理中，預計金額 HKD 21,750.00") // NT06
        assertIgnored("基金淨值更新：每單位 HKD 12.3456，持有單位 1,000") // NT07
        assertIgnored("加密貨幣價格提示：BTC 已升至 USD 97,000.00") // NT08
        assertIgnored("定期存款年利率高達 4.2%，存入 HKD 100,000.00 可享優惠") // NT09
        assertIgnored("foodpanda：你今個星期已完成 42 張訂單，預計收入 HKD 1,284.50 將於星期五發放") // NT10
        assertIgnored("Carousell：買家出價 HKD 400.00 購買你的二手相機，等待你回覆") // NT11
        assertIgnored("YouTube 收益預估 USD 128.44，實際金額以月底結算為準") // NT12
        assertIgnored("自由工作平台：客戶已批核你的報價 HKD 8,000.00，請開始工作") // NT13
        assertIgnored("慈善機構：捐款 HKD 500.00 失敗，信用卡未能扣賬") // NT14
        assertIgnored("汽車保險報價：全年保費 HKD 8,920.00，立即投保享九折") // NT15
        assertIgnored("驗車預約已確認，驗車費用 HKD 585.00 於到場時繳付") // NT16
        assertIgnored("寵物美容預約已確認，收費 HKD 480.00 於完成服務後付款") // NT17
        assertIgnored("裝修報價總額 HKD 180,000.00，有效期至本月底") // NT18
        assertIgnored("停車場月租將於下月調整至 HKD 3,400.00") // NT19
        assertIgnored("易通行戶口結餘不足，請增值 HKD 200.00 以繳付隧道費") // NT20
        assertCase("股息 HKD 1,260.00 已派發並存入戶口（原定派發日今日）", .income, "HKD", 126000) // NT21
        assertCase("foodpanda 預計收入已結算，實際發放 HKD 1,284.50 已存入戶口", .income, "HKD", 128450) // NT22
        assertCase("每月捐款 HKD 300.00 已扣除成功，下期將於下月1日扣除", .expense, "HKD", 30000) // NT23
        assertCase("汽車保險保費 HKD 8,920.00 已繳付，續保完成", .expense, "HKD", 892000) // NT24
        assertCase("買入股票已成交 HKD 38,400.00，訂單取消提示不適用於已成交部分", .transfer, "HKD", 3840000) // NT25
    }
}
