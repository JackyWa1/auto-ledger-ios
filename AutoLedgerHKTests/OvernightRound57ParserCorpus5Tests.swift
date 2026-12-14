import XCTest
@testable import AutoLedgerHK

/// Overnight round57 parser corpus5（本地，未 push）：政府公共／
/// 醫療／教育／物業租金／強積金薪酬福利，繁體＋英文共 180 條
/// 合成訊息喺 Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r57-harness）。修咗：津貼資格可獲未申請、消費券
/// 將獲發將派發、補貼可領取未領、寬減上限將抵扣、醫療券制度
/// 金額、課程招生月費、學費分期截止日、租金將調整、按金佣金
/// 報價式金額、報銷索償審核中、獎學金將發放當收入支出入帳；
/// 援助金／寬減抵扣／索償賠付／持續進修基金發放方向反轉做
/// 支出、強積金自願性自僱供款當支出（英文版當收入）、權益
/// 轉移當收入、業主扣起按金當收入；多金額揀錯（寬減＋實際
/// 繳付、按金扣除後餘額退回、薪金淨額夾供款、學生貸款夾未來
/// 每月還款）。強積金提取當轉賬係既有設計，唔喺度改。
final class OvernightRound57ParserCorpus5Tests: XCTestCase {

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


    func testGovernmentPublic() {
        assertCase("社會福利署：長者生活津貼 HKD 4,195.00 已存入你的銀行戶口", .income, "HKD", 419500) // GV01
        assertCase("社會福利署：高齡津貼（生果金）HKD 1,620.00 已入賬", .income, "HKD", 162000) // GV02
        assertCase("在職家庭津貼 HKD 2,100.00 已存入戶口，申請編號 WFA123", .income, "HKD", 210000) // GV03
        assertCase("學生資助處：學生資助 HKD 8,500.00 已發放並存入戶口", .income, "HKD", 850000) // GV04
        assertCase("公共交通費用補貼 HKD 312.40 已存入你的八達通", .income, "HKD", 31240) // GV05
        assertCase("政府電費補貼 HKD 1,000.00 已存入你的中電賬戶", .income, "HKD", 100000) // GV06
        assertCase("消費券計劃：第二期消費券 HKD 2,500.00 已發放至你的支付寶香港賬戶", .income, "HKD", 250000) // GV07
        assertCase("關愛基金：醫療援助金 HKD 15,000.00 已存入戶口", .income, "HKD", 1500000) // GV08
        assertCase("房屋署：公屋租金 HKD 2,850.00 已自動轉賬扣除", .expense, "HKD", 285000) // GV09
        assertCase("運輸署：車輛牌照續期費用 HKD 5,794.00 已繳付成功", .expense, "HKD", 579400) // GV10
        assertCase("入境事務處：特區護照申請費 HKD 370.00 已付款成功", .expense, "HKD", 37000) // GV11
        assertCase("康樂及文化事務署：羽毛球場租用費 HKD 59.00 已繳付", .expense, "HKD", 5900) // GV12
        assertCase("香港公共圖書館：逾期罰款 HKD 24.00 已繳付成功", .expense, "HKD", 2400) // GV13
        assertCase("香港郵政：郵寄包裹費用 HKD 86.50 已付款", .expense, "HKD", 8650) // GV14
        assertCase("司法機構：交通違例定額罰款 HKD 450.00 已繳付成功", .expense, "HKD", 45000) // GV15
        assertCase("食物環境衞生署：街市檔位租金 HKD 3,200.00 已繳付", .expense, "HKD", 320000) // GV16
        assertCase("水務署：水費按金 HKD 400.00 已繳付成功", .expense, "HKD", 40000) // GV17
        assertCase("差餉物業估價署：差餉寬減 HKD 1,500.00 已抵扣你的賬戶", .income, "HKD", 150000) // GV18
        assertCase("稅務局：退稅 HKD 6,320.00 已存入你的銀行戶口", .income, "HKD", 632000) // GV19
        assertCase("Social Welfare Department: Old Age Living Allowance HKD 4,195.00 credited to your account", .income, "HKD", 419500) // GV20
        assertCase("Transport Department: vehicle licence fee HKD 5,794.00 paid successfully", .expense, "HKD", 579400) // GV21
        assertCase("綜援金 HKD 7,850.00 已存入戶口，個案編號 CSSA88", .income, "HKD", 785000) // GV22
        assertCase("傷殘津貼 HKD 2,070.00 已入賬", .income, "HKD", 207000) // GV23
        assertCase("育兒津貼 HKD 20,000.00 已存入你的銀行戶口", .income, "HKD", 2000000) // GV24
        assertCase("政府派發的電子消費券 HKD 5,000.00 已存入 PayMe 賬戶", .income, "HKD", 500000) // GV25
    }

    func testMedical() {
        assertCase("醫院管理局：專科門診診金 HKD 135.00 已繳付成功", .expense, "HKD", 13500) // MD01
        assertCase("威爾斯親王醫院：急症室收費 HKD 180.00 已付款", .expense, "HKD", 18000) // MD02
        assertCase("瑪麗醫院：住院費用 HKD 1,200.00 已繳付，病人編號 P123", .expense, "HKD", 120000) // MD03
        assertCase("養和醫院：住院按金 HKD 30,000.00 已繳付成功", .expense, "HKD", 3000000) // MD04
        assertCase("養和醫院：出院結算退款 HKD 8,420.00 已退回你的信用卡", .income, "HKD", 842000) // MD05
        assertCase("牙科診所：洗牙及檢查費用 HKD 650.00 已付款成功", .expense, "HKD", 65000) // MD06
        assertCase("中醫診所：診金連藥費 HKD 380.00 已繳付", .expense, "HKD", 38000) // MD07
        assertCase("物理治療中心：治療費用 HKD 800.00 已付款", .expense, "HKD", 80000) // MD08
        assertCase("眼鏡店：驗眼及配鏡費用 HKD 1,280.00 已付款成功", .expense, "HKD", 128000) // MD09
        assertCase("私家診所：流感疫苗接種費 HKD 280.00 已繳付", .expense, "HKD", 28000) // MD10
        assertCase("體檢中心：全身健康檢查 HKD 3,680.00 已付款成功", .expense, "HKD", 368000) // MD11
        assertCase("醫療保險索償 HKD 12,500.00 已賠付並存入你的戶口", .income, "HKD", 1250000) // MD12
        assertCase("住院保險賠償 HKD 45,000.00 已入賬", .income, "HKD", 4500000) // MD13
        assertCase("藥房購藥 HKD 96.50 已付款成功", .expense, "HKD", 9650) // MD14
        assertCase("寵物診所：貓隻絕育手術費 HKD 2,400.00 已繳付", .expense, "HKD", 240000) // MD15
        assertCase("心理輔導中心：輔導費用 HKD 900.00 已付款", .expense, "HKD", 90000) // MD16
        assertCase("Hong Kong Sanatorium: hospital deposit HKD 30,000.00 paid successfully", .expense, "HKD", 3000000) // MD17
        assertCase("Medical insurance claim HKD 9,800.00 has been paid into your account", .income, "HKD", 980000) // MD18
        assertCase("牙醫診所：植牙第一期費用 HKD 8,000.00 已扣賬", .expense, "HKD", 800000) // MD19
        assertCase("醫院管理局：藥費 HKD 45.00 已繳付成功", .expense, "HKD", 4500) // MD20
        assertCase("醫療券 HKD 500.00 已用於診所診金，餘額 HKD 1,500.00", .expense, "HKD", 50000) // MD21
        assertCase("長者醫療券戶口已扣減 HKD 300.00，診所：陳醫生診所", .expense, "HKD", 30000) // MD22
        assertCase("私家醫院：磁力共振檢查費 HKD 6,500.00 已付款", .expense, "HKD", 650000) // MD23
        assertCase("保險公司：門診索償退款 HKD 650.00 已存入戶口", .income, "HKD", 65000) // MD24
        assertCase("獸醫診所：狗狗疫苗及檢查 HKD 720.00 已付款成功", .expense, "HKD", 72000) // MD25
    }

    func testEducation() {
        assertCase("小學學費 HKD 3,500.00 已自動轉賬扣除", .expense, "HKD", 350000) // ED01
        assertCase("幼稚園學費 HKD 1,800.00 已繳付成功", .expense, "HKD", 180000) // ED02
        assertCase("補習社：數學補習月費 HKD 1,600.00 已付款", .expense, "HKD", 160000) // ED03
        assertCase("鋼琴課程學費 HKD 2,200.00 已繳付成功", .expense, "HKD", 220000) // ED04
        assertCase("香港考試及評核局：文憑試考試費 HKD 3,284.00 已繳付", .expense, "HKD", 328400) // ED05
        assertCase("大學學費第一期 HKD 21,050.00 已繳付成功", .expense, "HKD", 2105000) // ED06
        assertCase("學生貸款還款 HKD 1,450.00 已自動轉賬扣除", .expense, "HKD", 145000) // ED07
        assertCase("書簿費 HKD 2,380.00 已付款成功", .expense, "HKD", 238000) // ED08
        assertCase("校車月費 HKD 950.00 已繳付", .expense, "HKD", 95000) // ED09
        assertCase("學校午膳費 HKD 620.00 已扣除", .expense, "HKD", 62000) // ED10
        assertCase("交流團按金 HKD 3,000.00 已繳付成功", .expense, "HKD", 300000) // ED11
        assertCase("學費退款 HKD 1,750.00 已退回你的銀行戶口", .income, "HKD", 175000) // ED12
        assertCase("獎學金 HKD 10,000.00 已發放並存入戶口", .income, "HKD", 1000000) // ED13
        assertCase("持續進修基金申領 HKD 12,000.00 已發放至你的戶口", .income, "HKD", 1200000) // ED14
        assertCase("託兒服務月費 HKD 4,500.00 已繳付成功", .expense, "HKD", 450000) // ED15
        assertCase("游泳課程學費 HKD 1,280.00 已付款", .expense, "HKD", 128000) // ED16
        assertCase("語言學校：日語課程費用 HKD 4,800.00 已繳付成功", .expense, "HKD", 480000) // ED17
        assertCase("University tuition fee HKD 21,050.00 paid successfully", .expense, "HKD", 2105000) // ED18
        assertCase("Scholarship HKD 20,000.00 has been credited to your account", .income, "HKD", 2000000) // ED19
        assertCase("幼稚園雜費 HKD 860.00 已繳付，學生編號 S456", .expense, "HKD", 86000) // ED20
        assertCase("興趣班材料費 HKD 350.00 已付款成功", .expense, "HKD", 35000) // ED21
        assertCase("學生資助貸款 HKD 30,000.00 已存入你的戶口", .income, "HKD", 3000000) // ED22
        assertCase("畢業袍租用按金 HKD 500.00 已繳付", .expense, "HKD", 50000) // ED23
        assertCase("畢業袍按金退回 HKD 500.00 已存入戶口", .income, "HKD", 50000) // ED24
        assertCase("網上課程費用 USD 49.00 已扣賬，商戶：Coursera", .expense, "USD", 4900) // ED25
    }

    func testPropertyRent() {
        assertCase("已繳付租金 HKD 15,000.00 予業主，租約編號 T789", .expense, "HKD", 1500000) // PR01
        assertCase("物業管理費 HKD 2,350.00 已自動轉賬扣除", .expense, "HKD", 235000) // PR02
        assertCase("租屋按金 HKD 30,000.00 已繳付成功", .expense, "HKD", 3000000) // PR03
        assertCase("業主退回租屋按金 HKD 28,500.00 已存入戶口", .income, "HKD", 2850000) // PR04
        assertCase("租約印花稅 HKD 450.00 已繳付成功", .expense, "HKD", 45000) // PR05
        assertCase("地產代理佣金 HKD 7,500.00 已付款", .expense, "HKD", 750000) // PR06
        assertCase("冷氣維修費 HKD 1,200.00 已付款成功", .expense, "HKD", 120000) // PR07
        assertCase("搬屋公司費用 HKD 4,800.00 已繳付", .expense, "HKD", 480000) // PR08
        assertCase("迷你倉月費 HKD 680.00 已自動扣賬", .expense, "HKD", 68000) // PR09
        assertCase("停車位月租 HKD 3,500.00 已繳付成功", .expense, "HKD", 350000) // PR10
        assertCase("收到租客租金 HKD 16,000.00 已入賬", .income, "HKD", 1600000) // PR11
        assertCase("水務署按金退回 HKD 400.00 已存入戶口", .income, "HKD", 40000) // PR12
        assertCase("煤氣按金退回 HKD 600.00 已入賬", .income, "HKD", 60000) // PR13
        assertCase("家居清潔服務費 HKD 550.00 已付款成功", .expense, "HKD", 55000) // PR14
        assertCase("通渠維修費 HKD 900.00 已繳付", .expense, "HKD", 90000) // PR15
        assertCase("Rent HKD 15,000.00 paid to landlord successfully", .expense, "HKD", 1500000) // PR16
        assertCase("Management fee HKD 2,350.00 debited by autopay", .expense, "HKD", 235000) // PR17
        assertCase("Rental deposit refund HKD 30,000.00 credited to your account", .income, "HKD", 3000000) // PR18
        assertCase("大廈維修基金供款 HKD 5,000.00 已繳付成功", .expense, "HKD", 500000) // PR19
        assertCase("家居保險保費 HKD 1,980.00 已扣賬", .expense, "HKD", 198000) // PR20
        assertCase("鎖匠開鎖費用 HKD 450.00 已付款", .expense, "HKD", 45000) // PR21
        assertCase("窗簾訂造費用 HKD 3,200.00 已繳付成功", .expense, "HKD", 320000) // PR22
        assertCase("業主扣起按金 HKD 1,500.00 作清潔費，餘額已退回", .expense, "HKD", 150000) // PR23
        assertCase("短期租約租金 HKD 8,000.00 已付款，租期一個月", .expense, "HKD", 800000) // PR24
        assertCase("停車場月票 HKD 2,800.00 已繳付成功", .expense, "HKD", 280000) // PR25
    }

    func testMPFSalaryBenefits() {
        assertCase("強積金僱員供款 HKD 1,500.00 已從薪金扣除並存入強積金戶口", .transfer, "HKD", 150000) // MP01
        assertCase("強積金自願性供款 HKD 3,000.00 已扣賬並存入強積金戶口", .transfer, "HKD", 300000) // MP02
        assertCase("提取強積金 HKD 120,000.00 已存入你的銀行戶口", .transfer, "HKD", 12000000) // MP03
        assertCase("年終花紅 HKD 45,000.00 已入賬，僱主：ABC Limited", .income, "HKD", 4500000) // MP04
        assertCase("雙糧 HKD 35,000.00 已存入戶口", .income, "HKD", 3500000) // MP05
        assertCase("銷售佣金 HKD 8,640.00 已入賬", .income, "HKD", 864000) // MP06
        assertCase("加班費 HKD 2,310.00 已存入你的戶口", .income, "HKD", 231000) // MP07
        assertCase("僱主交通津貼 HKD 800.00 已入賬", .income, "HKD", 80000) // MP08
        assertCase("醫療津貼報銷 HKD 1,250.00 已存入戶口", .income, "HKD", 125000) // MP09
        assertCase("離職遣散費 HKD 68,000.00 已存入你的銀行戶口", .income, "HKD", 6800000) // MP10
        assertCase("長期服務金 HKD 95,000.00 已入賬", .income, "HKD", 9500000) // MP11
        assertCase("產假薪酬 HKD 28,000.00 已存入戶口", .income, "HKD", 2800000) // MP12
        assertCase("工傷賠償 HKD 35,500.00 已存入你的戶口", .income, "HKD", 3550000) // MP13
        assertCase("退休金 HKD 12,000.00 已入賬", .income, "HKD", 1200000) // MP14
        assertCase("MPF contribution HKD 1,500.00 deducted from salary and paid to your MPF account", .transfer, "HKD", 150000) // MP15
        assertCase("Bonus HKD 45,000.00 credited to your account", .income, "HKD", 4500000) // MP16
        assertCase("強積金基金轉換成功，轉換金額 HKD 80,000.00", .transfer, "HKD", 8000000) // MP17
        assertCase("僱主強積金供款 HKD 1,500.00 已存入你的強積金戶口", .income, "HKD", 150000) // MP18
        assertCase("薪金 HKD 35,000.00 已入賬，強積金供款 HKD 1,500.00 已扣除", .income, "HKD", 3500000) // MP19
        assertCase("代通知金 HKD 17,500.00 已存入戶口", .income, "HKD", 1750000) // MP20
        assertCase("年假薪酬 HKD 4,200.00 已入賬", .income, "HKD", 420000) // MP21
        assertCase("出差津貼 HKD 3,600.00 已存入你的戶口", .income, "HKD", 360000) // MP22
        assertCase("子女教育津貼 HKD 6,000.00 已入賬，僱主：ABC Limited", .income, "HKD", 600000) // MP23
        assertCase("強積金權益轉移 HKD 210,000.00 已轉入新受託人戶口", .transfer, "HKD", 21000000) // MP24
        assertCase("自僱強積金供款 HKD 2,500.00 已扣賬", .transfer, "HKD", 250000) // MP25
    }

    func testNoticesIgnored() {
        assertIgnored("社會福利署：你符合長者生活津貼申請資格，每月可獲 HKD 4,195.00，請遞交申請") // NT01
        assertIgnored("長者生活津貼申請已獲批核，首期款項 HKD 4,195.00 將於下月存入戶口") // NT02
        assertIgnored("消費券登記成功，你將獲發 HKD 5,000.00 消費券，發放日期稍後公布") // NT03
        assertIgnored("你尚有消費券餘額 HKD 1,230.00，將於本月尾到期，請盡快使用") // NT04
        assertIgnored("公共交通費用補貼：你本月可領取補貼 HKD 312.40，請於下月16日起領取") // NT05
        assertIgnored("房屋署：公屋租金 HKD 2,850.00 將於下月1日自動轉賬扣除，請確保戶口有足夠結餘") // NT06
        assertIgnored("運輸署：車輛牌照將於下月到期，續期費用 HKD 5,794.00，請盡快辦理") // NT07
        assertIgnored("司法機構：你有一張交通違例定額罰款通知書，罰款 HKD 450.00，請於21日內繳付") // NT08
        assertIgnored("差餉寬減上限為 HKD 1,500.00，將於下一期差餉賬單抵扣") // NT09
        assertIgnored("學生資助申請已獲批核，資助額 HKD 8,500.00 將於兩星期內發放") // NT10
        assertIgnored("醫院管理局：你已預約專科門診，診金 HKD 135.00 請於到診時繳付") // NT11
        assertIgnored("養和醫院：住院按金為 HKD 30,000.00，請於入院時繳付") // NT12
        assertIgnored("醫療保險索償已收到，索償金額 HKD 12,500.00，現正審核中") // NT13
        assertIgnored("醫療保險索償已獲批核，賠償 HKD 12,500.00 將於5個工作天內存入戶口") // NT14
        assertIgnored("醫療券餘額 HKD 2,000.00，將於今年年底到期") // NT15
        assertIgnored("牙科診所報價：植牙費用約 HKD 18,000.00，歡迎預約諮詢") // NT16
        assertIgnored("體檢中心優惠：全身健康檢查原價 HKD 3,680.00，現只需 HKD 1,980.00") // NT17
        assertIgnored("小學學費 HKD 3,500.00 將於下月5日自動轉賬扣除") // NT18
        assertIgnored("你獲頒獎學金 HKD 10,000.00，頒獎典禮將於下月舉行，款項稍後發放") // NT19
        assertIgnored("持續進修基金：你尚有可申領餘額 HKD 13,000.00") // NT20
        assertIgnored("學生貸款申請已獲批核，貸款額 HKD 30,000.00 將於下月存入戶口") // NT21
        assertIgnored("補習社：新學期數學補習月費 HKD 1,600.00，現正招生") // NT22
        assertIgnored("業主通知：租金將於下月起調整至 HKD 16,500.00，請確認續約") // NT23
        assertIgnored("物業管理費 HKD 2,350.00 已到期，請於本月10日前繳付") // NT24
        assertIgnored("租屋按金為兩個月租金共 HKD 30,000.00，簽約時繳付") // NT25
        assertIgnored("地產代理：佣金為一個月租金一半，即 HKD 7,500.00，成交後收取") // NT26
        assertIgnored("迷你倉月費將於下月調整至 HKD 720.00") // NT27
        assertIgnored("強積金戶口結餘 HKD 385,420.00，基金單位價格已更新") // NT28
        assertIgnored("提取強積金申請已獲批核，款項 HKD 120,000.00 將於10個工作天內存入戶口") // NT29
        assertIgnored("公司宣布本年度花紅相當於一個月薪金，約 HKD 35,000.00，將於下月發放") // NT30
        assertIgnored("醫療津貼報銷申請已提交，金額 HKD 1,250.00，待人事部批核") // NT31
        assertIgnored("強積金供款將於出糧日從薪金扣除 HKD 1,500.00") // NT32
        assertIgnored("Your MPF account balance is HKD 385,420.00") // NT33
        assertIgnored("Scholarship application approved: HKD 20,000.00 will be disbursed next month") // NT34
        assertIgnored("Rent will increase to HKD 16,500.00 from next month") // NT35
        assertIgnored("Medical claim received: HKD 9,800.00, under review") // NT36
        assertIgnored("政府宣布將派發電子消費券 HKD 5,000.00，詳情稍後公布") // NT37
        assertIgnored("長者醫療券每年金額為 HKD 2,000.00，合資格長者可使用") // NT38
        assertIgnored("大學學費分期：第二期 HKD 21,050.00 截止日期為下月15日") // NT39
        assertIgnored("停車位月租 HKD 3,500.00 尚欠繳，請盡快繳付以免暫停使用") // NT40
    }

    func testControls() {
        assertCase("長者生活津貼申請已獲批核，首期 HKD 4,195.00 已存入戶口", .income, "HKD", 419500) // CT01
        assertCase("消費券 HKD 2,500.00 已發放並存入你的賬戶，餘額 HKD 2,500.00", .income, "HKD", 250000) // CT02
        assertCase("醫療保險索償已獲批核，賠償 HKD 12,500.00 已存入戶口", .income, "HKD", 1250000) // CT03
        assertCase("獎學金頒獎後，款項 HKD 10,000.00 已發放至戶口", .income, "HKD", 1000000) // CT04
        assertCase("租金調整後首月租金 HKD 16,500.00 已繳付成功", .expense, "HKD", 1650000) // CT05
        assertCase("提取強積金已獲批核，款項 HKD 120,000.00 已存入戶口", .transfer, "HKD", 12000000) // CT06
        assertCase("花紅已發放，HKD 35,000.00 已入賬", .income, "HKD", 3500000) // CT07
        assertCase("公屋租金 HKD 2,850.00 已於今日自動轉賬扣除，結餘 HKD 9,000.00", .expense, "HKD", 285000) // CT08
        assertCase("學費分期第二期 HKD 21,050.00 已繳付成功", .expense, "HKD", 2105000) // CT09
        assertCase("停車位月租欠繳款項 HKD 3,500.00 已繳付成功", .expense, "HKD", 350000) // CT10
        assertCase("差餉寬減 HKD 1,500.00 已抵扣，實際繳付差餉 HKD 900.00 已扣賬", .expense, "HKD", 90000) // CT11
        assertCase("醫療券已扣減 HKD 500.00，另繳付現金診金 HKD 200.00 已付款", .expense, "HKD", 20000) // CT12
        assertCase("按金 HKD 30,000.00 扣除清潔費 HKD 1,500.00 後，餘額 HKD 28,500.00 已退回戶口", .income, "HKD", 2850000) // CT13
        assertCase("強積金供款 HKD 1,500.00 已扣除，薪金淨額 HKD 33,500.00 已入賬", .income, "HKD", 3350000) // CT14
        assertCase("學生貸款 HKD 30,000.00 已發放並存入戶口，每月還款 HKD 1,450.00 下月開始", .income, "HKD", 3000000) // CT15
    }
}
