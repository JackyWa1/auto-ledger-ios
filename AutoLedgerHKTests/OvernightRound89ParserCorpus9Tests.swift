import XCTest
@testable import AutoLedgerHK

/// Overnight round89 parser corpus9（本地，未 push）：公用事業
/// 電訊變體／交通營運商／政府收費學校／醫療／保險索償／退款
/// chargeback／跨境電子錢包增值／薪酬花紅強積金共 180 條合成
/// 訊息喺 Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r89-harness）。修咗：保險公司直接向醫院付款
/// （用戶毋須付款）同保費假期毋須繳付當支出、已向商戶提出
/// 退款申請等回覆當收入、電費車費將於下月調整同爭議款項調查
/// 進行中同薪金上調下期生效當交易入帳；英文 tunnel toll 已
/// 扣除跌做轉賬、學費雜費治療費轉賬至學校治療中心當自己
/// 轉賬、訂金已付款夾爽約不設退款當收入、爭議不成立暫時退款
/// 已扣除當轉賬、轉賬至內地親友當轉賬、學費已扣除夾助學金
/// 申請審批中當收入；probe 另修直接結算夾真索償存入／自付額
/// 已付款唔吞、退款申請已提交夾已退回唔吞、已成功繳付入
/// 明確完成表。儲值卡增值同電子錢包提現跟既有設計當轉賬。
final class OvernightRound89ParserCorpus9Tests: XCTestCase {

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


    func testUtilitiesTelecom() {
        assertCase("中電：暫繳電費 HKD 486.20 已透過自動轉賬扣除，下期按實際用量調整", .expense, "HKD", 48620) // UT01
        assertCase("港燈：電費 HKD 812.00，政府補貼已抵銷 HKD 300.00，實付 HKD 512.00 已扣除", .expense, "HKD", 51200) // UT02
        assertCase("中華煤氣：煤氣費連逾期附加費 HKD 342.70 已成功繳付", .expense, "HKD", 34270) // UT03
        assertCase("水務署：水費及排污費 HKD 176.40 已繳付，賬戶結餘 HKD 0.00", .expense, "HKD", 17640) // UT04
        assertCase("香港寬頻：搬遷服務費 HKD 380.00 已扣賬，寬頻月費另行收取", .expense, "HKD", 38000) // UT05
        assertCase("HKT：家居電話及寬頻月費 HKD 298.00 已自動扣除", .expense, "HKD", 29800) // UT06
        assertCase("3香港：5G月費 HKD 238.00 已扣賬，數據用量已重置", .expense, "HKD", 23800) // UT07
        assertCase("SmarTone：漫遊數據日費 HKD 88.00 已扣除，目的地日本", .expense, "HKD", 8800) // UT08
        assertCase("CSL：國際長途電話費 HKD 64.50 已於賬單扣除", .expense, "HKD", 6450) // UT09
        assertCase("中國移動香港：儲值卡增值 HKD 100.00 成功，餘額 HKD 132.60", .transfer, "HKD", 10000) // UT10
        assertCase("SoSIM：數據組合 HKD 33.00 已扣賬並已生效", .expense, "HKD", 3300) // UT11
        assertCase("有線寬頻：提前終止合約費用 HKD 720.00 已扣除", .expense, "HKD", 72000) // UT12
        assertCase("中電：重新接駁電力服務費 HKD 260.00 已繳付成功", .expense, "HKD", 26000) // UT13
        assertCase("港燈：電費按金 HKD 900.00 已退回你的銀行戶口", .income, "HKD", 90000) // UT14
        assertCase("煤氣公司：自動轉賬回贈 HKD 50.00 已存入你的煤氣賬戶", .income, "HKD", 5000) // UT15
        assertCase("水務署：多繳水費 HKD 120.30 已退回你的戶口", .income, "HKD", 12030) // UT16
        assertCase("香港寬頻：續約回贈 HKD 200.00 已存入你的寬頻賬戶", .income, "HKD", 20000) // UT17
        assertCase("Your electricity bill of HKD 623.10 has been paid by autopay", .expense, "HKD", 62310) // UT18
        assertCase("Mobile plan HKD 188.00 debited successfully, next bill date 2027-02-01", .expense, "HKD", 18800) // UT19
        assertCase("電費自動轉賬失敗後已改用信用卡繳付 HKD 540.80，付款成功", .expense, "HKD", 54080) // UT20
    }

    func testTransportOperators() {
        assertCase("港鐵全月通 HKD 545.00 已付款成功，適用於指定車站", .expense, "HKD", 54500) // TR01
        assertCase("九巴月票 HKD 780.00 已扣賬，乘車次數不限", .expense, "HKD", 78000) // TR02
        assertCase("城巴機場快線車費 HKD 47.80 已由八達通扣除", .expense, "HKD", 4780) // TR03
        assertCase("電車車費 HKD 3.00 已扣除，餘額 HKD 86.50", .expense, "HKD", 300) // TR04
        assertCase("天星小輪船費 HKD 5.00 已由八達通扣除", .expense, "HKD", 500) // TR05
        assertCase("的士車費 HKD 132.00 已付款成功，司機：陳師傅", .expense, "HKD", 13200) // TR06
        assertCase("Uber 車費 HKD 168.40 已扣賬，行程已完成", .expense, "HKD", 16840) // TR07
        assertCase("易通行隧道費 HKD 25.00 已從賬戶扣除，車牌尾號 1234", .expense, "HKD", 2500) // TR08
        assertCase("停車場月租 HKD 3,200.00 已自動扣除", .expense, "HKD", 320000) // TR09
        assertCase("跨境巴士車票 HKD 150.00 已付款成功，香港至深圳灣", .expense, "HKD", 15000) // TR10
        assertCase("機場快綫車票 HKD 115.00 已扣賬", .expense, "HKD", 11500) // TR11
        assertCase("公共小巴車費 HKD 12.80 已由八達通扣除", .expense, "HKD", 1280) // TR12
        assertCase("公共交通費用補貼 HKD 286.40 已存入你的八達通", .income, "HKD", 28640) // TR13
        assertCase("港鐵車費回贈 HKD 45.60 已存入八達通賬戶", .income, "HKD", 4560) // TR14
        assertCase("八達通退卡按金及餘額 HKD 137.20 已退回你的銀行戶口", .income, "HKD", 13720) // TR15
        assertCase("九巴月票取消，部分退款 HKD 390.00 已退回信用卡", .income, "HKD", 39000) // TR16
        assertCase("的士司機多收款項 HKD 20.00 已退回你的戶口", .income, "HKD", 2000) // TR17
        assertCase("MTR monthly pass HKD 545.00 payment successful", .expense, "HKD", 54500) // TR18
        assertCase("Tunnel toll HKD 30.00 has been deducted from your account", .expense, "HKD", 3000) // TR19
        assertCase("渡輪月票 HKD 410.00 已付款，航班時間表已更新", .expense, "HKD", 41000) // TR20
    }

    func testGovernmentSchool() {
        assertCase("差餉及地租 HKD 2,450.00 已透過自動轉賬繳付", .expense, "HKD", 245000) // GS01
        assertCase("薪俸稅第一期 HKD 8,640.00 已成功繳付，稅務局收據已發出", .expense, "HKD", 864000) // GS02
        assertCase("退稅 HKD 3,218.00 已存入你的銀行戶口", .income, "HKD", 321800) // GS03
        assertCase("運輸署車輛牌照費 HKD 5,794.00 已繳付成功", .expense, "HKD", 579400) // GS04
        assertCase("入境事務處護照申請費 HKD 370.00 已付款成功", .expense, "HKD", 37000) // GS05
        assertCase("身份證補領費用 HKD 370.00 已扣賬", .expense, "HKD", 37000) // GS06
        assertCase("康文署羽毛球場租用費 HKD 59.00 已付款成功", .expense, "HKD", 5900) // GS07
        assertCase("公共屋邨租金 HKD 2,180.00 已透過自動轉賬扣除", .expense, "HKD", 218000) // GS08
        assertCase("學生資助處助學金 HKD 12,500.00 已存入你的戶口", .income, "HKD", 1250000) // GS09
        assertCase("中學學費 HKD 4,600.00 已自動轉賬扣除", .expense, "HKD", 460000) // GS10
        assertCase("書簿費及校服費 HKD 1,835.00 已付款成功", .expense, "HKD", 183500) // GS11
        assertCase("香港中學文憑考試費 HKD 3,054.00 已繳付", .expense, "HKD", 305400) // GS12
        assertCase("大學學費第一期 HKD 21,050.00 已扣賬", .expense, "HKD", 2105000) // GS13
        assertCase("持續進修基金資助 HKD 10,000.00 已存入你的戶口，課程已完成", .income, "HKD", 1000000) // GS14
        assertCase("幼稚園雜費 HKD 680.00 已轉賬至學校戶口", .expense, "HKD", 68000) // GS15
        assertCase("政府一次性生活津貼 HKD 2,500.00 已存入你的戶口", .income, "HKD", 250000) // GS16
        assertCase("商業登記費 HKD 2,200.00 已繳付成功", .expense, "HKD", 220000) // GS17
        assertCase("地政總署查冊費 HKD 100.00 已扣賬", .expense, "HKD", 10000) // GS18
        assertCase("Rates and government rent HKD 1,980.00 paid successfully", .expense, "HKD", 198000) // GS19
        assertCase("學校午膳費 HKD 520.00 已付款，餐單已更新", .expense, "HKD", 52000) // GS20
    }

    func testMedical() {
        assertCase("醫院管理局急症室收費 HKD 180.00 已付款成功", .expense, "HKD", 18000) // MD01
        assertCase("私家診所診金連藥費 HKD 650.00 已扣賬", .expense, "HKD", 65000) // MD02
        assertCase("牙科洗牙及檢查費 HKD 800.00 已付款", .expense, "HKD", 80000) // MD03
        assertCase("物理治療費 HKD 900.00 已轉賬至治療中心戶口", .expense, "HKD", 90000) // MD04
        assertCase("中醫診金及中藥費 HKD 420.00 已付款成功", .expense, "HKD", 42000) // MD05
        assertCase("化驗所血液檢查費 HKD 1,280.00 已扣賬", .expense, "HKD", 128000) // MD06
        assertCase("磁力共振檢查費 HKD 4,800.00 已付款，報告稍後發出", .expense, "HKD", 480000) // MD07
        assertCase("疫苗接種費 HKD 780.00 已繳付成功", .expense, "HKD", 78000) // MD08
        assertCase("身體檢查套餐 HKD 2,980.00 已扣賬，預約已確認", .expense, "HKD", 298000) // MD09
        assertCase("長者醫療券已扣減 HKD 500.00，實付現金 HKD 150.00 已付款", .expense, "HKD", 15000) // MD10
        assertCase("診所預約訂金 HKD 300.00 已付款成功，爽約不設退款", .expense, "HKD", 30000) // MD11
        assertCase("醫院按金 HKD 20,000.00 已繳付，入院手續已辦妥", .expense, "HKD", 2000000) // MD12
        assertCase("醫院按金餘額 HKD 6,420.00 已退回你的信用卡", .income, "HKD", 642000) // MD13
        assertCase("藥房多收款項 HKD 85.00 已退回你的戶口", .income, "HKD", 8500) // MD14
        assertCase("Medical consultation fee HKD 700.00 paid successfully", .expense, "HKD", 70000) // MD15
        assertCase("眼科檢查費 HKD 1,100.00 已扣賬，配鏡費用另計", .expense, "HKD", 110000) // MD16
    }

    func testInsuranceClaims() {
        assertCase("醫療保險索償 HKD 18,640.00 已存入你的銀行戶口", .income, "HKD", 1864000) // IN01
        assertCase("汽車保險索償賠償 HKD 42,000.00 已入賬", .income, "HKD", 4200000) // IN02
        assertCase("家居保險水浸索償 HKD 9,750.00 已存入戶口", .income, "HKD", 975000) // IN03
        assertCase("旅遊保險航班延誤賠償 HKD 1,200.00 已入賬", .income, "HKD", 120000) // IN04
        assertCase("人壽保險保費 HKD 3,860.00 已自動扣除", .expense, "HKD", 386000) // IN05
        assertCase("醫療保險保費 HKD 1,240.00 已扣賬，保單已續期", .expense, "HKD", 124000) // IN06
        assertCase("汽車保險保費 HKD 6,580.00 已付款成功，無索償折扣已計算", .expense, "HKD", 658000) // IN07
        assertCase("索償自付額 HKD 2,000.00 已從賠償中扣除後，賠償 HKD 8,000.00 已存入戶口", .income, "HKD", 800000) // IN08
        assertIgnored("保險公司已直接向醫院支付住院費 HKD 35,000.00，你毋須付款") // IN09
        assertCase("保單退保現金價值 HKD 86,400.00 已存入你的戶口", .income, "HKD", 8640000) // IN10
        assertCase("保單紅利 HKD 4,260.00 已存入你的銀行戶口", .income, "HKD", 426000) // IN11
        assertCase("多繳保費 HKD 620.00 已退回你的信用卡", .income, "HKD", 62000) // IN12
        assertCase("危疾保險索償 HKD 300,000.00 已入賬至你的戶口", .income, "HKD", 30000000) // IN13
        assertCase("寵物保險索償 HKD 3,480.00 已存入戶口，獸醫費用已核實", .income, "HKD", 348000) // IN14
        assertCase("Insurance claim of HKD 12,300.00 has been credited to your account", .income, "HKD", 1230000) // IN15
        assertIgnored("保費假期已生效，本月保費 HKD 1,240.00 毋須繳付") // IN16
    }

    func testRefundsChargebacks() {
        assertCase("商戶退款 HKD 1,299.00 已退回原付款信用卡", .income, "HKD", 129900) // RF01
        assertCase("部分退款 HKD 260.00 已退回你的戶口，訂單其餘貨品已送達", .income, "HKD", 26000) // RF02
        assertCase("退款 HKD 88.50 已存入你的電子錢包餘額", .income, "HKD", 8850) // RF03
        assertCase("爭議款項 HKD 2,450.00 已暫時存入你的戶口，調查進行中", .income, "HKD", 245000) // RF04
        assertCase("爭議不成立，暫時退款 HKD 2,450.00 已從你的戶口扣除", .expense, "HKD", 245000) // RF05
        assertCase("重複扣賬退款 HKD 599.00 已退回信用卡戶口", .income, "HKD", 59900) // RF06
        assertCase("訂閱服務退款 USD 15.99 已退回你的信用卡", .income, "USD", 1599) // RF07
        assertCase("機票退款扣除手續費後 HKD 3,842.00 已退回戶口", .income, "HKD", 384200) // RF08
        assertCase("酒店訂金 HKD 1,500.00 已退回你的信用卡，訂房已取消", .income, "HKD", 150000) // RF09
        assertCase("Chargeback credit USD 120.00 has been credited to your account", .income, "USD", 12000) // RF10
        assertCase("Refund of HKD 450.00 has been credited to your credit card", .income, "HKD", 45000) // RF11
        assertIgnored("退款申請已獲批核，HKD 780.00 將於7個工作天內退回戶口") // RF12
        assertIgnored("已向商戶提出退款申請，金額 HKD 780.00，等待商戶回覆") // RF13
        assertIgnored("退款處理中：HKD 320.00，預計5個工作天完成") // RF14
        assertIgnored("爭議交易調查中，金額 HKD 1,860.00，暫時未有款項存入或扣除") // RF15
        assertCase("向客戶退款 HKD 540.00 已轉賬至客戶戶口", .expense, "HKD", 54000) // RF16
        assertCase("退款被銀行退回，HKD 210.00 已重新存入你的戶口", .income, "HKD", 21000) // RF17
        assertCase("外幣退款 EUR 89.00 已退回你的信用卡，匯率差額另行計算", .income, "EUR", 8900) // RF18
        assertIgnored("退款失敗，HKD 430.00 未能退回商戶戶口，請重新處理") // RF19
        assertCase("押金 HKD 2,000.00 已退回你的銀行戶口，租約已完結", .income, "HKD", 200000) // RF20
    }

    func testCrossBorderEWallet() {
        assertCase("微信支付內地錢包增值 CNY 500.00 成功，已由香港銀行戶口扣賬", .transfer, "CNY", 50000) // XB01
        assertCase("支付寶內地賬戶充值 CNY 1,000.00 成功", .transfer, "CNY", 100000) // XB02
        assertCase("八達通錢包增值 HKD 400.00 已成功，銀行戶口已扣賬", .transfer, "HKD", 40000) // XB03
        assertCase("Tap & Go 增值 HKD 300.00 已成功，餘額 HKD 512.30", .transfer, "HKD", 30000) // XB04
        assertCase("PayMe 增值 HKD 250.00 已成功，由銀行戶口轉入", .transfer, "HKD", 25000) // XB05
        assertCase("AlipayHK 增值 HKD 600.00 成功，已由銀行戶口扣賬", .transfer, "HKD", 60000) // XB06
        assertCase("跨境匯款至內地 CNY 5,000.00 已成功匯出", .transfer, "CNY", 500000) // XB07
        assertCase("收到內地匯款 CNY 8,000.00 已入賬", .income, "CNY", 800000) // XB08
        assertCase("收到海外匯款 USD 2,000.00 已存入你的外幣戶口", .income, "USD", 200000) // XB09
        assertCase("外幣兌換成功，買入 USD 1,000.00，扣賬 HKD 7,812.50", .transfer, "HKD", 781250) // XB10
        assertCase("外幣兌換成功，賣出 JPY 50,000，存入 HKD 2,560.00 至你的戶口", .transfer, "HKD", 256000) // XB11
        assertCase("內地商戶付款 CNY 268.00 已扣賬，商戶：深圳餐廳", .expense, "CNY", 26800) // XB12
        assertCase("澳門商戶付款 MOP 320.00 已扣賬", .expense, "MOP", 32000) // XB13
        assertCase("跨境匯款手續費 HKD 80.00 已扣除，匯款金額 CNY 5,000.00", .expense, "HKD", 8000) // XB14
        assertCase("電子錢包提現 HKD 1,200.00 已存入你的銀行戶口", .transfer, "HKD", 120000) // XB15
        assertCase("錢包餘額提現至銀行戶口 HKD 850.00 已成功", .transfer, "HKD", 85000) // XB16
        assertCase("Top-up of HKD 200.00 to your e-wallet was successful", .transfer, "HKD", 20000) // XB17
        assertIgnored("內地錢包增值失敗，CNY 500.00 未有扣除") // XB18
        assertCase("匯款已退回，CNY 3,000.00 已重新存入你的戶口", .income, "CNY", 300000) // XB19
        assertCase("轉賬至內地親友 CNY 2,000.00 已成功，收款人：媽媽", .expense, "CNY", 200000) // XB20
    }

    func testSalaryBonusMPF() {
        assertCase("薪金淨額 HKD 33,500.00 已存入你的戶口，強積金供款 HKD 1,500.00 已扣除", .income, "HKD", 3350000) // SL01
        assertCase("年終花紅 HKD 45,000.00 已入賬，僱主：ABC Limited", .income, "HKD", 4500000) // SL02
        assertCase("佣金 HKD 12,680.00 已存入你的戶口", .income, "HKD", 1268000) // SL03
        assertCase("加班津貼 HKD 3,240.00 已入賬", .income, "HKD", 324000) // SL04
        assertCase("交通津貼 HKD 1,500.00 已存入戶口，連同本月薪金發放", .income, "HKD", 150000) // SL05
        assertCase("遣散費 HKD 96,000.00 已存入你的銀行戶口", .income, "HKD", 9600000) // SL06
        assertCase("長期服務金 HKD 128,000.00 已入賬", .income, "HKD", 12800000) // SL07
        assertCase("預支薪金 HKD 10,000.00 已存入你的戶口，下月薪金將扣除", .income, "HKD", 1000000) // SL08
        assertCase("僱主強積金供款 HKD 1,500.00 已存入你的強積金戶口", .income, "HKD", 150000) // SL09
        assertCase("強積金僱員供款 HKD 1,500.00 已從薪金扣除並存入強積金戶口", .transfer, "HKD", 150000) // SL10
        assertCase("強積金自願性供款 HKD 3,000.00 已扣賬並存入強積金戶口", .transfer, "HKD", 300000) // SL11
        assertCase("提取強積金 HKD 120,000.00 已存入你的銀行戶口", .transfer, "HKD", 12000000) // SL12
        assertCase("強積金權益轉移 HKD 210,000.00 已轉入新受託人戶口", .transfer, "HKD", 21000000) // SL13
        assertCase("自由工作者服務費 HKD 18,000.00 已存入你的戶口，發票已結清", .income, "HKD", 1800000) // SL14
        assertCase("董事袍金 HKD 60,000.00 已入賬", .income, "HKD", 6000000) // SL15
        assertCase("員工薪金 HKD 85,000.00 已發放至3名員工戶口", .expense, "HKD", 8500000) // SL16
        assertCase("Salary HKD 38,000.00 has been credited to your account", .income, "HKD", 3800000) // SL17
        assertCase("Bonus HKD 25,000.00 credited to your account", .income, "HKD", 2500000) // SL18
        assertCase("雙糧 HKD 35,000.00 已存入你的戶口", .income, "HKD", 3500000) // SL19
        assertCase("薪金 HKD 35,000.00 已入賬，強積金供款 HKD 1,500.00 已扣除", .income, "HKD", 3500000) // SL20
    }

    func testNoticesAndControls() {
        assertIgnored("中電：你的電費賬單金額為 HKD 642.30，到期日 2027-01-08，請準時繳費") // NT01
        assertIgnored("港燈：電費將於下月調整，預計每月多付 HKD 38.00") // NT02
        assertIgnored("香港寬頻：自動轉賬將於3日後扣除月費 HKD 168.00") // NT03
        assertIgnored("3香港：你的月費計劃將於下月續期，月費 HKD 238.00") // NT04
        assertIgnored("港鐵：車費將於下月調整，成人單程最高加 HKD 0.50") // NT05
        assertIgnored("九巴月票即將到期，續購月票需 HKD 780.00") // NT06
        assertIgnored("稅務局：薪俸稅評稅通知，應繳稅款 HKD 8,640.00，請於限期前繳付") // NT07
        assertIgnored("學校學費單已發出，金額 HKD 4,600.00，請於月底前繳付") // NT08
        assertIgnored("私家醫院手術報價 HKD 85,000.00，實際收費視乎情況而定") // NT09
        assertIgnored("醫療保險續期通知，來年保費 HKD 14,880.00，請於到期日前繳付") // NT10
        assertIgnored("索償申請已獲批核，賠償 HKD 18,640.00 將於10個工作天內存入戶口") // NT11
        assertIgnored("索償申請不獲批核，索償金額 HKD 5,000.00，未有賠償發放") // NT12
        assertIgnored("退款將於5個工作天內退回你的信用卡，金額 HKD 450.00") // NT13
        assertIgnored("爭議款項 HKD 1,860.00 調查進行中，結果將另行通知") // NT14
        assertIgnored("電子錢包增值失敗，HKD 500.00 未有扣除，請重試") // NT15
        assertIgnored("外幣兌換匯率提示：兌換 HKD 10,000.00 約得 USD 1,282.00") // NT16
        assertIgnored("公司宣布下月起薪金上調 HKD 2,000.00，調整將於下期薪金生效") // NT17
        assertIgnored("強積金戶口結餘 HKD 385,420.00，基金單位價格已更新") // NT18
        assertIgnored("你符合公共交通費用補貼資格，最高可獲 HKD 400.00，請登記領取") // NT19
        assertIgnored("政府津貼申請已獲批核，HKD 2,500.00 將於下月存入戶口") // NT20
        assertCase("電費 HKD 540.80 已成功繳付，下期賬單預計 HKD 600.00", .expense, "HKD", 54080) // NT21
        assertCase("醫療索償 HKD 9,200.00 已存入戶口，保單將於下月到期", .income, "HKD", 920000) // NT22
        assertCase("退款 HKD 450.00 已退回信用卡，爭議個案已結案", .income, "HKD", 45000) // NT23
        assertCase("薪金 HKD 36,000.00 已入賬，強積金結餘 HKD 385,420.00", .income, "HKD", 3600000) // NT24
        assertCase("八達通增值 HKD 250.00 已成功，餘額不足提示已取消", .transfer, "HKD", 25000) // NT25
        assertCase("差餉 HKD 2,450.00 已繳付成功，下期差餉將另行通知", .expense, "HKD", 245000) // NT26
        assertCase("學費 HKD 4,600.00 已扣除，助學金申請審批中", .expense, "HKD", 460000) // NT27
        assertCase("診金 HKD 650.00 已付款，保險索償申請稍後提交", .expense, "HKD", 65000) // NT28
    }
}
