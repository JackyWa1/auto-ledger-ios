import XCTest
@testable import AutoLedgerHK

/// Overnight round49 parser corpus4（本地，未 push）：香港傳統
/// 銀行／虛擬銀行／電子錢包，繁體＋英文共 180 條合成訊息喺
/// Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r49-harness）。修咗：支票待兌現／轉賬匯款
/// 處理中待核實／待確認收款、貸款分期批核未存入、額度上限
/// 調整、收費利率調整預告、外幣匯率報價（拎 7.80 當金額）、
/// 可疑交易封卡／交易被拒、預定轉賬未執行、純結餘夾自動
/// 增值額當收入支出轉賬入帳；私人貸款每月還款跌信用卡
/// 轉賬、定期到期本金當收入、轉賬至銀行戶口俾 Fusion
/// 商戶名拗支出、繳費成功收款機構標籤拗收入、結單應繳
/// 還款成功俾純結餘判斷吞、預授權凍結結算後正式扣賬
/// 提早入帳。FPS／PayMe 收款係收入、外幣兌換揀港幣扣賬額
/// 當轉賬係既有設計，唔喺度改。
final class OvernightRound49ParserCorpus4Tests: XCTestCase {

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


    func testTraditionalBanks() {
        assertCase("信用卡尾號1234於惠康簽賬 HKD 128.50，已扣賬，結餘 HKD 20,000.00", .expense, "HKD", 12850) // BK01
        assertCase("恒生銀行：你的信用卡於7-Eleven消費 HK$45.00，交易成功", .expense, "HKD", 4500) // BK02
        assertCase("中銀香港：銀聯卡於深圳餐廳消費 CNY 288.00，折合 HKD 311.04，已扣賬", .expense, "CNY", 28800) // BK03
        assertCase("渣打銀行：Debit card purchase USD 59.99 at Amazon, account debited", .expense, "USD", 5999) // BK04
        assertCase("東亞銀行：信用卡簽賬 JPY 12,800，商戶：一蘭，交易已批核並已扣賬", .expense, "JPY", 12800) // BK05
        assertCase("DBS：Card ending 5678 spent HKD 320.00 at PARKnSHOP, transaction completed", .expense, "HKD", 32000) // BK06
        assertCase("花旗銀行：信用卡於Apple Store簽賬 HKD 7,999.00，已成功扣賬", .expense, "HKD", 799900) // BK07
        assertCase("工銀亞洲：你的賬戶已扣賬 HKD 1,200.00，繳付煤氣費成功", .expense, "HKD", 120000) // BK08
        assertCase("建銀亞洲：自動轉賬繳付電費 HKD 456.70 已扣賬", .expense, "HKD", 45670) // BK09
        assertCase("招商永隆：信用卡還款 HKD 8,000.00 已成功，款項已入信用卡戶口", .transfer, "HKD", 800000) // BK10
        assertCase("交銀香港：按揭還款 HKD 18,500.00 已從戶口扣除", .expense, "HKD", 1850000) // BK11
        assertCase("大新銀行：私人貸款每月還款 HKD 3,200.00 已扣賬", .expense, "HKD", 320000) // BK12
        assertCase("創興銀行：薪金 HKD 35,000.00 已入賬，僱主：ABC Limited", .income, "HKD", 3500000) // BK13
        assertCase("華僑銀行香港：轉數快收款 HKD 500.00 已入賬，付款人：陳大文", .income, "HKD", 50000) // BK14
        assertCase("大華銀行香港：轉數快轉帳 HKD 800.00 已成功，收款人：李小明", .transfer, "HKD", 80000) // BK15
        assertCase("滙豐：櫃員機提款 HKD 2,000.00 已扣賬，結餘 HKD 15,000.00", .expense, "HKD", 200000) // BK16
        assertCase("恒生：現金存款 HKD 5,000.00 已入賬，戶口結餘 HKD 25,000.00", .income, "HKD", 500000) // BK17
        assertCase("中銀香港：支票存入 HKD 10,000.00 已兌現並已入賬", .income, "HKD", 1000000) // BK18
        assertCase("渣打：活期利息 HKD 23.45 已入賬", .income, "HKD", 2345) // BK19
        assertCase("東亞：定期存款利息 HKD 1,250.00 已入賬", .income, "HKD", 125000) // BK20
        assertCase("DBS：戶口月費 HKD 50.00 已扣除", .expense, "HKD", 5000) // BK21
        assertCase("花旗：信用卡年費 HKD 1,800.00 已扣賬", .expense, "HKD", 180000) // BK22
        assertCase("工銀亞洲：電匯手續費 HKD 150.00 已扣除，匯款金額 HKD 20,000.00", .expense, "HKD", 15000) // BK23
        assertCase("建銀亞洲：外幣兌換成功，買入 USD 1,000.00，扣賬 HKD 7,800.00", .transfer, "HKD", 780000) // BK24
        assertCase("招商永隆：海外匯款 HKD 20,000.00 已成功匯出，收款人：John Chan", .transfer, "HKD", 2000000) // BK25
        assertCase("交銀香港：收到海外匯款 HKD 30,000.00 已入賬", .income, "HKD", 3000000) // BK26
        assertCase("大新：信用卡現金回贈 HKD 88.00 已入賬", .income, "HKD", 8800) // BK27
        assertCase("創興：開戶獎賞 HKD 500.00 已存入你的戶口", .income, "HKD", 50000) // BK28
        assertCase("滙豐 PayMe 增值：由銀行戶口轉賬 HKD 300.00 至 PayMe 已成功", .transfer, "HKD", 30000) // BK29
        assertCase("恒生：繳付差餉 HKD 2,400.00 已成功扣賬", .expense, "HKD", 240000) // BK30
        assertCase("中銀香港 BoC Pay 付款 HKD 66.00 成功，商戶：麥當勞", .expense, "HKD", 6600) // BK31
        assertCase("渣打：分期付款每月供款 HKD 999.00 已扣賬", .expense, "HKD", 99900) // BK32
        assertCase("東亞：基金認購 HKD 10,000.00 已扣賬，交易成功", .transfer, "HKD", 1000000) // BK33
        assertCase("DBS：股票買入成交 HKD 15,000.00 已扣賬", .transfer, "HKD", 1500000) // BK34
        assertCase("HSBC: Salary HKD 42,000.00 credited to your account", .income, "HKD", 4200000) // BK35
        assertCase("Hang Seng: Autopay HKD 299.00 debited for broadband bill", .expense, "HKD", 29900) // BK36
        assertCase("BOC HK: Credit card repayment HKD 5,600.00 received and posted", .transfer, "HKD", 560000) // BK37
        assertCase("Standard Chartered: Interest HKD 18.20 credited to your savings account", .income, "HKD", 1820) // BK38
        assertCase("BEA: ATM cash withdrawal HKD 1,000.00 debited from your account", .expense, "HKD", 100000) // BK39
        assertCase("ICBC Asia: FPS transfer HKD 600.00 sent successfully to May Lee", .transfer, "HKD", 60000) // BK40
    }

    func testVirtualBanks() {
        assertCase("ZA Bank：你已於HKTVmall消費 HKD 238.00，ZA Card已扣賬", .expense, "HKD", 23800) // VB01
        assertCase("Mox：Mox Card於星巴克消費 HKD 52.00，交易成功，結餘 HKD 3,000.00", .expense, "HKD", 5200) // VB02
        assertCase("WeLab Bank：轉數快收款 HKD 1,000.00 已入賬", .income, "HKD", 100000) // VB03
        assertCase("livi bank：livi Debit Mastercard於惠康付款 HKD 156.30 已扣賬", .expense, "HKD", 15630) // VB04
        assertCase("天星銀行：活期利息 HKD 9.80 已入賬", .income, "HKD", 980) // VB05
        assertCase("螞蟻銀行：定期存款利息 HKD 620.00 已存入戶口", .income, "HKD", 62000) // VB06
        assertCase("Fusion Bank：轉賬 HKD 2,500.00 至恒生戶口已成功", .transfer, "HKD", 250000) // VB07
        assertCase("PAObank：薪金 HKD 28,000.00 已入賬", .income, "HKD", 2800000) // VB08
        assertCase("ZA Bank：現金回贈 HKD 25.00 已入賬至你的ZA戶口", .income, "HKD", 2500) // VB09
        assertCase("Mox：你已轉賬 HKD 400.00 俾阿May，轉數快已成功", .expense, "HKD", 40000) // VB10
        assertCase("WeLab：貸款還款 HKD 2,100.00 已自動扣賬", .expense, "HKD", 210000) // VB11
        assertCase("livi：繳付水費 HKD 180.50 付款成功，已扣賬", .expense, "HKD", 18050) // VB12
        assertCase("天星銀行：外幣兌換成功，買入 JPY 50,000，扣賬 HKD 2,600.00", .transfer, "HKD", 260000) // VB13
        assertCase("螞蟻銀行：AlipayHK付款 HKD 88.00 成功，商戶：7-Eleven", .expense, "HKD", 8800) // VB14
        assertCase("Fusion Bank: Card payment HKD 210.00 at Mannings completed", .expense, "HKD", 21000) // VB15
        assertCase("PAObank: FPS HKD 750.00 received and credited to your account", .income, "HKD", 75000) // VB16
        assertCase("ZA Bank：定期存款到期，本金 HKD 50,000.00 已入賬", .transfer, "HKD", 5000000) // VB17
        assertCase("Mox：開戶獎賞 HKD 200.00 已入賬", .income, "HKD", 20000) // VB18
        assertCase("WeLab Bank：信用卡還款 HKD 3,300.00 已成功", .transfer, "HKD", 330000) // VB19
        assertCase("livi bank：推薦獎賞 HKD 100.00 已存入你的戶口", .income, "HKD", 10000) // VB20
    }

    func testFintechWallets() {
        assertCase("PayMe：你已付款 HKD 120.00 俾金華茶餐廳，付款成功", .expense, "HKD", 12000) // FT01
        assertCase("PayMe：你收到 HKD 300.00，付款人：阿May，款項已入PayMe戶口", .income, "HKD", 30000) // FT02
        assertCase("AlipayHK：付款成功 HKD 45.50，商戶：麥當勞，餘額 HKD 200.00", .expense, "HKD", 4550) // FT03
        assertCase("AlipayHK：退款 HKD 45.50 已退回你的AlipayHK餘額", .income, "HKD", 4550) // FT04
        assertCase("WeChat Pay HK：支付成功 HKD 68.00，商戶：惠康", .expense, "HKD", 6800) // FT05
        assertCase("微信支付：收款 HKD 500.00 已到賬，付款人：陳大文", .income, "HKD", 50000) // FT06
        assertCase("八達通：自動增值 HKD 250.00 已由信用卡扣賬，八達通餘額 HKD 300.00", .transfer, "HKD", 25000) // FT07
        assertCase("Octopus：港鐵車費 HKD 14.50 已扣除，餘額 HKD 85.50", .expense, "HKD", 1450) // FT08
        assertCase("Tap & Go：付款成功 HKD 99.00，商戶：屈臣氏", .expense, "HKD", 9900) // FT09
        assertCase("O! ePay：繳費成功 HKD 320.00，收款機構：中電", .expense, "HKD", 32000) // FT10
        assertCase("BoC Pay：轉數快轉賬 HKD 1,200.00 已成功，收款人：李小明", .transfer, "HKD", 120000) // FT11
        assertCase("PayMe：由PayMe提現 HKD 1,000.00 至銀行戶口已成功", .transfer, "HKD", 100000) // FT12
        assertCase("AlipayHK：增值 HKD 500.00 成功，已由銀行戶口扣賬", .transfer, "HKD", 50000) // FT13
        assertCase("WeChat Pay HK：繳付電費 HKD 410.20 付款成功", .expense, "HKD", 41020) // FT14
        assertCase("八達通銀包：轉賬 HKD 200.00 俾阿May已成功", .expense, "HKD", 20000) // FT15
        assertCase("Tap & Go：增值 HKD 300.00 已成功，餘額 HKD 450.00", .transfer, "HKD", 30000) // FT16
        assertCase("PayDollar：網上付款成功 HKD 1,288.00，商戶：豐澤", .expense, "HKD", 128800) // FT17
        assertCase("HK$ e-Wallet: Payment HKD 36.00 at Starbucks successful", .expense, "HKD", 3600) // FT18
        assertCase("支付寶香港：跨境付款 CNY 120.00 成功，折合 HKD 129.60，商戶：深圳便利店", .expense, "CNY", 12000) // FT19
        assertCase("PayMe：商戶退款 HKD 120.00 已退回PayMe戶口", .income, "HKD", 12000) // FT20
    }

    func testNoticesIgnored() {
        assertIgnored("你的戶口結餘為 HKD 20,000.00，截至今日上午9時") // NT01
        assertIgnored("恒生銀行：你的信用卡結單已備妥，本期應繳 HKD 5,600.00，到期日12月28日") // NT02
        assertIgnored("中銀香港：最低還款額 HKD 280.00，請於到期日前還款") // NT03
        assertIgnored("渣打：你的信用卡信用額度已提升至 HKD 80,000.00，即時生效") // NT04
        assertIgnored("東亞銀行：你已獲預先批核私人貸款高達 HKD 300,000.00，立即申請") // NT05
        assertIgnored("DBS：按揭貸款申請已批核，貸款額 HKD 4,000,000.00，請聯絡我們安排提取") // NT06
        assertIgnored("花旗：你的新信用卡已寄出，信用額度 HKD 50,000.00，收到後請啟動") // NT07
        assertIgnored("工銀亞洲：信用卡即將於2027年1月到期，新卡將於到期前寄出，額度 HKD 30,000.00") // NT08
        assertIgnored("建銀亞洲：你的戶口已成功開立，迎新獎賞高達 HKD 800.00，條款及細則適用") // NT09
        assertIgnored("招商永隆：定期存款利率優惠，年利率高達3.8%，存款額 HKD 100,000.00 起") // NT10
        assertIgnored("交銀香港：你的定期存款 HKD 100,000.00 將於1月15日到期，請選擇續期安排") // NT11
        assertIgnored("大新銀行：支票存入 HKD 10,000.00 正在處理，待兌現後入賬") // NT12
        assertIgnored("創興銀行：轉數快轉賬 HKD 800.00 正在處理，預計稍後完成") // NT13
        assertIgnored("華僑銀行：預定轉賬 HKD 2,000.00 將於12月20日執行，收款人：陳大文") // NT14
        assertIgnored("大華銀行：常行指示已設立，每月轉賬 HKD 5,000.00 至儲蓄戶口") // NT15
        assertIgnored("滙豐：自動轉賬授權已設立，商戶每月最多扣賬 HKD 1,000.00") // NT16
        assertIgnored("恒生：eDDA授權已成功設立，每日扣賬上限 HKD 10,000.00") // NT17
        assertIgnored("中銀香港：你的信用卡交易 HKD 999.00 已被拒絕，原因：信用額度不足") // NT18
        assertIgnored("渣打：付款 HKD 450.00 失敗，戶口結餘不足，請存入款項後重試") // NT19
        assertIgnored("東亞：自動轉賬 HKD 320.00 扣賬失敗，原因：結餘不足") // NT20
        assertIgnored("DBS：你的信用卡已被暫時凍結，如需解凍請致電熱線，信用額度 HKD 60,000.00") // NT21
        assertIgnored("花旗：偵測到可疑交易 HKD 9,999.00，卡片已被封鎖，請即聯絡我們確認") // NT22
        assertIgnored("工銀亞洲：驗證碼 123456，你正在登入網上銀行，切勿向任何人透露") // NT23
        assertIgnored("建銀亞洲：一次性密碼 654321，用於確認付款 HKD 1,200.00，5分鐘內有效") // NT24
        assertIgnored("招商永隆：你已成功登入手機銀行，如非本人操作請即聯絡我們") // NT25
        assertIgnored("交銀香港：你的登入密碼已成功更改，如非本人操作請即聯絡我們") // NT26
        assertIgnored("大新：通訊地址已更新，如非本人操作請即聯絡我們") // NT27
        assertIgnored("創興：電子結單已備妥，請登入網上銀行查閱，本期結餘 HKD 12,345.00") // NT28
        assertIgnored("滙豐：獎賞積分 12,500分將於12月31日到期，價值高達 HKD 125.00，快啲兌換") // NT29
        assertIgnored("恒生：用恒生信用卡簽賬滿 HKD 5,000.00 可享額外回贈，優惠期至12月31日") // NT30
        assertIgnored("中銀香港：推薦朋友開戶，每位可獲 HKD 300.00 獎賞，條款及細則適用") // NT31
        assertIgnored("渣打：存款利率將於1月1日起調整，港幣活期年利率改為0.25%") // NT32
        assertIgnored("東亞：銀行收費將於2月1日起調整，戶口月費改為 HKD 60.00，詳情請參閱通知") // NT33
        assertIgnored("DBS：系統維護通知，轉數快服務將於星期日凌晨暫停，每日上限 HKD 10,000.00 不變") // NT34
        assertIgnored("花旗：你的信用卡還款到期日為12月28日，應繳金額 HKD 4,200.00，請準時還款") // NT35
        assertIgnored("工銀亞洲：貸款還款 HKD 3,200.00 將於12月20日自動扣賬，請確保戶口有足夠結餘") // NT36
        assertIgnored("建銀亞洲：按揭每月供款 HKD 18,500.00 將於下月1日扣除") // NT37
        assertIgnored("招商永隆：你申請的信用卡已批核，信用額度 HKD 40,000.00，卡片將於7個工作天寄出") // NT38
        assertIgnored("交銀香港：你的支票簿申請已受理，將寄往通訊地址，支票簿費 HKD 50.00 將於稍後扣除") // NT39
        assertIgnored("大新銀行：外幣兌換匯率提示，美元兌港幣7.80，兌換 HKD 10,000.00 約得 USD 1,282.00") // NT40
        assertIgnored("ZA Bank：你的ZA戶口結餘為 HKD 3,500.00") // NT41
        assertIgnored("Mox：邀請朋友開戶，雙方各賺 HKD 100.00，條款及細則適用") // NT42
        assertIgnored("WeLab Bank：你已獲批核貸款 HKD 50,000.00，確認後款項將存入戶口") // NT43
        assertIgnored("livi bank：livi PayLater額度已批核 HKD 20,000.00，購物時可選分期") // NT44
        assertIgnored("天星銀行：定期存款年利率高達4.0%，HKD 10,000.00 起存，立即開立") // NT45
        assertIgnored("螞蟻銀行：你的戶口已開立成功，迎新獎賞 HKD 200.00 將於合資格後存入") // NT46
        assertIgnored("Fusion Bank：轉數快每日轉賬上限已調整為 HKD 20,000.00") // NT47
        assertIgnored("PAObank：系統升級通知，手機銀行將於今晚凌晨暫停服務") // NT48
        assertIgnored("ZA Bank：ZA Card交易 HKD 500.00 已被拒絕，結餘不足") // NT49
        assertIgnored("Mox：你的Mox Card已被凍結，如非本人操作請即聯絡我們") // NT50
        assertIgnored("PayMe：阿May請求你付款 HKD 300.00，請於3天內確認") // NT51
        assertIgnored("PayMe：你向阿May發出 HKD 300.00 收款請求，待對方付款") // NT52
        assertIgnored("AlipayHK：你有 HKD 20.00 紅包待領取，12月31日前領取有效") // NT53
        assertIgnored("AlipayHK：付款 HKD 88.00 失敗，餘額不足，請增值後重試") // NT54
        assertIgnored("WeChat Pay HK：朋友向你轉賬 HKD 500.00，待你確認收款") // NT55
        assertIgnored("八達通：你的八達通餘額為 HKD 85.50，自動增值額 HKD 250.00") // NT56
        assertIgnored("八達通：自動增值授權已設立，每次增值 HKD 250.00") // NT57
        assertIgnored("Tap & Go：你的Tap & Go餘額為 HKD 450.00，請及時增值") // NT58
        assertIgnored("O! ePay：賬單已備妥，應繳 HKD 320.00，到期日12月28日") // NT59
        assertIgnored("BoC Pay：BoC Pay迎新獎賞高達 HKD 100.00，條款及細則適用，立即下載") // NT60
        assertIgnored("HSBC: Your credit limit has been increased to HKD 100,000.00") // NT61
        assertIgnored("Hang Seng: Your statement is ready. Amount due HKD 5,600.00 by 28 Dec") // NT62
        assertIgnored("BOC HK: Scheduled transfer HKD 2,000.00 will be executed on 20 Dec") // NT63
        assertIgnored("DBS: Card transaction HKD 999.00 declined due to insufficient funds") // NT64
        assertIgnored("Mox: Your balance is HKD 3,000.00 as of today") // NT65
        assertIgnored("ZA Bank: Loan pre-approved up to HKD 200,000.00. Apply now, terms apply") // NT66
        assertIgnored("PayMe: May requested HKD 300.00 from you. Tap to pay") // NT67
        assertIgnored("AlipayHK: You have a HKD 20.00 coupon expiring on 31 Dec. Shop now") // NT68
        assertIgnored("滙豐：預授權凍結 HKD 1,000.00，酒店按金，結算後正式扣賬") // NT69
        assertIgnored("恒生：信用卡預授權 HKD 500.00 已作廢，凍結額度已釋放") // NT70
        assertIgnored("中銀香港：退款 HKD 288.00 處理中，預計7個工作天退回戶口") // NT71
        assertIgnored("渣打：爭議交易 HKD 1,288.00 調查中，我們會於完成後通知你") // NT72
        assertIgnored("東亞：你的戶口將於12月31日收取戶口月費 HKD 50.00") // NT73
        assertIgnored("DBS：信用卡年費 HKD 1,800.00 將於下期結單收取") // NT74
        assertIgnored("花旗：分期計劃已批核，每月供款 HKD 999.00，共12期，首期下月扣除") // NT75
        assertIgnored("工銀亞洲：你已成功申請支票簿，費用 HKD 50.00 將於寄出後扣除") // NT76
        assertIgnored("建銀亞洲：匯款 HKD 20,000.00 正在處理，預計2個工作天到賬") // NT77
        assertIgnored("招商永隆：收到匯款通知 HKD 30,000.00，待核實後入賬") // NT78
        assertIgnored("交銀香港：定期存款開立指示已收到，HKD 100,000.00 將於明天扣除") // NT79
        assertIgnored("大新：基金認購申請已提交，HKD 10,000.00 將於確認後扣賬") // NT80
    }

    func testControls() {
        assertCase("滙豐：信用額度提升後首筆簽賬 HKD 128.00 已扣賬，商戶：惠康", .expense, "HKD", 12800) // CT01
        assertCase("恒生：結單應繳 HKD 5,600.00 已全數還款成功，款項已入信用卡戶口", .transfer, "HKD", 560000) // CT02
        assertCase("中銀香港：支票 HKD 10,000.00 待兌現後已兌現並已入賬", .income, "HKD", 1000000) // CT03
        assertCase("渣打：預定轉賬 HKD 2,000.00 已於今日執行並已成功轉出，收款人：陳大文", .expense, "HKD", 200000) // CT04
        assertCase("東亞：戶口月費 HKD 50.00 已於今日收取並已扣除", .expense, "HKD", 5000) // CT05
        assertCase("DBS：信用卡年費 HKD 1,800.00 已於本期結單收取並已扣賬", .expense, "HKD", 180000) // CT06
        assertCase("花旗：分期首期供款 HKD 999.00 已扣賬", .expense, "HKD", 99900) // CT07
        assertCase("ZA Bank：貸款 HKD 50,000.00 已存入你的ZA戶口", .income, "HKD", 5000000) // CT08
        assertCase("Mox：邀請獎賞 HKD 100.00 已入賬至你的Mox戶口", .income, "HKD", 10000) // CT09
        assertCase("PayMe：阿May的付款請求 HKD 300.00 你已付款成功", .expense, "HKD", 30000) // CT10
        assertCase("AlipayHK：紅包 HKD 20.00 已領取並已存入餘額", .income, "HKD", 2000) // CT11
        assertCase("八達通：自動增值 HKD 250.00 已成功，信用卡已扣賬", .transfer, "HKD", 25000) // CT12
        assertCase("滙豐：酒店預授權結算，正式簽賬 HKD 1,000.00 已扣賬", .expense, "HKD", 100000) // CT13
        assertCase("恒生：退款 HKD 288.00 處理完成，已退回你的戶口", .income, "HKD", 28800) // CT14
        assertCase("中銀香港：匯款 HKD 20,000.00 已成功匯出，收款人：John Chan", .transfer, "HKD", 2000000) // CT15
        assertCase("渣打：基金認購 HKD 10,000.00 已確認並已扣賬", .transfer, "HKD", 1000000) // CT16
        assertCase("WeLab Bank：貸款款項 HKD 50,000.00 已存入戶口", .income, "HKD", 5000000) // CT17
        assertCase("livi bank：PayLater分期首期 HKD 500.00 已扣賬", .expense, "HKD", 50000) // CT18
        assertCase("HSBC: Scheduled transfer HKD 2,000.00 executed and sent successfully", .transfer, "HKD", 200000) // CT19
        assertCase("Mox: Referral reward HKD 100.00 credited to your account", .income, "HKD", 10000) // CT20
    }
}
