import XCTest
@testable import AutoLedgerHK

/// Overnight round110 parser corpus12 final（本地，未 push）：
/// 薪酬花紅自由工作／醫療牙科藥房／美容健身／餐飲超市
/// 實體零售／家居服務外傭／婚喪人情禮物／嬰幼兒長者
/// 照顧／法律專業服務／現金支票個人轉賬共 180 條合成
/// 訊息喺 Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r110-harness）。修咗：糧單已發出、花紅
/// 計劃合資格、覆診提醒診金約、牙科檢查將到期請預約、
/// 課程尚餘堂數續購價、健身月費將上調、家居清潔服務
/// 後付款、外傭合約將到期續約費、積分將到期可兌換、
/// 考試報名將截止、提款每日上限靜默入帳；英文
/// freelance payment received 跌轉賬、水喉維修／翻譯
/// 服務費轉數快支付跌轉賬、借俾朋友送出跌轉賬、朋友
/// 還款已收到跌轉賬；餐廳禮券抵扣實際扣除揀禮券額、
/// 醫療券抵扣實際支付當推廣、扣稅後實際存入當應繳。
final class OvernightRound110ParserCorpus12Tests: XCTestCase {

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


    func testSalaryFreelance() {
        assertCase("薪金 HKD 38,500.00 已存入你的戶口", .income, "HKD", 3850000) // SL01
        assertCase("花紅 HKD 20,000.00 已發放並存入你的戶口", .income, "HKD", 2000000) // SL02
        assertCase("銷售佣金 HKD 6,320.00 已存入你的戶口", .income, "HKD", 632000) // SL03
        assertCase("自由工作稿費 HKD 4,800.00 已收到，經轉數快入賬", .income, "HKD", 480000) // SL04
        assertCase("加班費 HKD 1,250.00 已連同薪金存入你的戶口", .income, "HKD", 125000) // SL05
        assertCase("交通津貼 HKD 800.00 已存入你的戶口", .income, "HKD", 80000) // SL06
        assertCase("出差費用報銷款項 HKD 1,430.00 已退回你的戶口", .income, "HKD", 143000) // SL07
        assertCase("兼職工資 HKD 3,600.00 已透過 PayMe 收到", .income, "HKD", 360000) // SL08
        assertCase("雙糧 HKD 38,500.00 已存入你的戶口", .income, "HKD", 3850000) // SL09
        assertCase("離職最後薪金及假期補償合共 HKD 45,200.00 已存入你的戶口", .income, "HKD", 4520000) // SL10
        assertCase("Salary HKD 52,000.00 credited to your account", .income, "HKD", 5200000) // SL11
        assertCase("Freelance payment USD 900.00 received via PayPal", .income, "USD", 90000) // SL12
        assertCase("佣金多付，HKD 1,100.00 已從下期薪金扣除", .expense, "HKD", 110000) // SL13
        assertCase("薪金預支 HKD 5,000.00 已存入你的戶口，將於下月薪金扣回", .income, "HKD", 500000) // SL14
        assertCase("花紅總額 HKD 20,000.00，扣稅後實際存入 HKD 18,400.00", .income, "HKD", 1840000) // SL15
        assertCase("介紹費 HKD 2,000.00 已存入你的戶口", .income, "HKD", 200000) // SL16
        assertIgnored("薪金將於本月28日存入，金額 HKD 38,500.00") // SL17
        assertIgnored("糧單已發出，本月薪金 HKD 38,500.00，請登入查閱") // SL18
        assertIgnored("花紅計劃通知：合資格員工最高可獲 HKD 30,000.00") // SL19
        assertIgnored("薪酬調整通知：下月起月薪上調 HKD 1,500.00") // SL20
    }

    func testMedicalDentalPharmacy() {
        assertCase("診所診金連藥費 HKD 650.00 已付款成功", .expense, "HKD", 65000) // MD01
        assertCase("牙科洗牙 HKD 800.00 已由信用卡扣除", .expense, "HKD", 80000) // MD02
        assertCase("藥房購藥 HKD 236.50 已付款成功", .expense, "HKD", 23650) // MD03
        assertCase("醫院住院按金 HKD 10,000.00 已繳付成功", .expense, "HKD", 1000000) // MD04
        assertCase("醫療保險索償 HKD 4,200.00 已存入你的戶口", .income, "HKD", 420000) // MD05
        assertCase("驗眼配鏡 HKD 1,880.00 已付款成功", .expense, "HKD", 188000) // MD06
        assertCase("物理治療 HKD 900.00 已付款成功", .expense, "HKD", 90000) // MD07
        assertCase("中醫針灸 HKD 550.00 已透過八達通支付", .expense, "HKD", 55000) // MD08
        assertCase("體檢套餐 HKD 2,980.00 已付款成功", .expense, "HKD", 298000) // MD09
        assertCase("診金多收，退款 HKD 150.00 已退回你的信用卡", .income, "HKD", 15000) // MD10
        assertCase("Dental treatment HKD 2,400.00 charged to your card", .expense, "HKD", 240000) // MD11
        assertCase("藥物費用 HKD 480.00 已扣除，保險將全數賠償", .expense, "HKD", 48000) // MD12
        assertCase("急症室收費 HKD 180.00 已繳付成功", .expense, "HKD", 18000) // MD13
        assertCase("疫苗接種費 HKD 1,600.00 已付款成功", .expense, "HKD", 160000) // MD14
        assertCase("覆診費 HKD 400.00 及藥費 HKD 120.00，合共 HKD 520.00 已付款", .expense, "HKD", 52000) // MD15
        assertCase("私家醫院手術費 HKD 68,000.00 已由信用卡扣除", .expense, "HKD", 6800000) // MD16
        assertIgnored("覆診提醒：明日下午3時，診金約 HKD 600.00，請準時到診") // MD17
        assertIgnored("醫療保險索償審核中，申請金額 HKD 4,200.00") // MD18
        assertIgnored("體檢套餐推廣價 HKD 1,980.00，立即預約") // MD19
        assertIgnored("牙科檢查將到期，洗牙收費 HKD 800.00，請預約") // MD20
    }

    func testBeautyFitness() {
        assertCase("健身會籍月費 HKD 688.00 已自動扣除", .expense, "HKD", 68800) // BT01
        assertCase("美容療程 HKD 1,280.00 已付款成功", .expense, "HKD", 128000) // BT02
        assertCase("理髮 HKD 180.00 已透過 PayMe 支付", .expense, "HKD", 18000) // BT03
        assertCase("瑜伽課程 HKD 2,400.00 已付款成功，共10堂", .expense, "HKD", 240000) // BT04
        assertCase("按摩 HKD 480.00 已由信用卡扣除", .expense, "HKD", 48000) // BT05
        assertCase("美甲 HKD 380.00 已付款成功", .expense, "HKD", 38000) // BT06
        assertCase("健身會籍年費 HKD 7,200.00 已扣除，附送一個月免費會籍", .expense, "HKD", 720000) // BT07
        assertCase("美容院退款 HKD 900.00 已退回你的信用卡", .income, "HKD", 90000) // BT08
        assertCase("私人教練課 HKD 6,000.00 已付款成功", .expense, "HKD", 600000) // BT09
        assertCase("Gym membership HKD 588.00 charged to your card", .expense, "HKD", 58800) // BT10
        assertCase("護膚產品 HKD 760.00 已付款成功", .expense, "HKD", 76000) // BT11
        assertCase("健身會籍凍結費 HKD 100.00 已扣除", .expense, "HKD", 10000) // BT12
        assertCase("美容療程按金 HKD 500.00 已繳付，餘額 HKD 780.00 於療程當日支付", .expense, "HKD", 50000) // BT13
        assertCase("游泳池入場費 HKD 19.00 已由八達通扣除", .expense, "HKD", 1900) // BT14
        assertCase("跑步比賽報名費 HKD 450.00 已付款成功", .expense, "HKD", 45000) // BT15
        assertCase("健身會籍多收月費，退款 HKD 688.00 已存入你的戶口", .income, "HKD", 68800) // BT16
        assertIgnored("健身會籍將於下月自動續期，月費 HKD 688.00") // BT17
        assertIgnored("美容療程推廣：首試價 HKD 288.00，立即預約") // BT18
        assertIgnored("你的瑜伽課程尚餘3堂，續購價 HKD 2,400.00") // BT19
        assertIgnored("健身室通知：月費將上調至 HKD 748.00，下月生效") // BT20
    }

    func testDiningGroceryRetail() {
        assertCase("餐廳消費 HKD 486.00 已由信用卡扣除", .expense, "HKD", 48600) // DN01
        assertCase("超市購物 HKD 623.40 已付款成功", .expense, "HKD", 62340) // DN02
        assertCase("便利店消費 HKD 58.50 已透過八達通支付", .expense, "HKD", 5850) // DN03
        assertCase("咖啡店消費 HKD 42.00 已付款成功", .expense, "HKD", 4200) // DN04
        assertCase("街市買餸 HKD 210.00 已透過 PayMe 支付俾檔主", .expense, "HKD", 21000) // DN05
        assertCase("餐廳訂金 HKD 500.00 已扣除，將於結賬時抵扣", .expense, "HKD", 50000) // DN06
        assertCase("超市退款 HKD 89.90 已退回你的信用卡", .income, "HKD", 8990) // DN07
        assertCase("餐廳消費 HKD 1,200.00，已使用禮券 HKD 200.00，實際扣除 HKD 1,000.00", .expense, "HKD", 100000) // DN08
        assertCase("麵包店消費 HKD 36.00 已付款成功", .expense, "HKD", 3600) // DN09
        assertCase("Restaurant bill HKD 780.00 charged to your card", .expense, "HKD", 78000) // DN10
        assertCase("超市會員回贈 HKD 50.00 已存入你的戶口", .income, "HKD", 5000) // DN11
        assertCase("酒樓飲茶 HKD 368.00 已付款成功", .expense, "HKD", 36800) // DN12
        assertCase("便利店八達通增值 HKD 200.00 已付款成功", .transfer, "HKD", 20000) // DN13
        assertCase("餐廳賬單總額 HKD 550.00（包括小費 HKD 50.00）已扣除", .expense, "HKD", 55000) // DN14
        assertCase("藥妝店購物 HKD 315.00 已付款成功", .expense, "HKD", 31500) // DN15
        assertCase("超市訂單總額 HKD 685.00（包括送貨費 HKD 35.00）已扣除", .expense, "HKD", 68500) // DN16
        assertIgnored("餐廳訂座確認：今晚7時4位，訂金 HKD 500.00 將於到店時收取") // DN17
        assertIgnored("超市推廣：買滿 HKD 300.00 減 HKD 50.00") // DN18
        assertIgnored("你的餐廳禮券 HKD 200.00 將於本月底到期") // DN19
        assertIgnored("會員積分將到期，可兌換 HKD 80.00 現金券") // DN20
    }

    func testHomeServicesHelper() {
        assertCase("家居清潔 HKD 600.00 已付款成功", .expense, "HKD", 60000) // HS01
        assertCase("冷氣維修 HKD 1,450.00 已付款成功", .expense, "HKD", 145000) // HS02
        assertCase("水喉維修 HKD 800.00 已透過轉數快支付俾師傅", .expense, "HKD", 80000) // HS03
        assertCase("外傭薪金 HKD 4,990.00 已存入外傭戶口", .expense, "HKD", 499000) // HS04
        assertCase("外傭保險費 HKD 680.00 已付款成功", .expense, "HKD", 68000) // HS05
        assertCase("搬屋公司收費 HKD 3,800.00 已付款成功", .expense, "HKD", 380000) // HS06
        assertCase("家具訂金 HKD 2,000.00 已扣除，餘額 HKD 3,500.00 送貨時支付", .expense, "HKD", 200000) // HS07
        assertCase("裝修工程第二期 HKD 45,000.00 已轉賬俾承辦商", .expense, "HKD", 4500000) // HS08
        assertCase("開鎖服務 HKD 450.00 已付款成功", .expense, "HKD", 45000) // HS09
        assertCase("Home cleaning HKD 550.00 charged to your card", .expense, "HKD", 55000) // HS10
        assertCase("滅蟲服務 HKD 980.00 已付款成功", .expense, "HKD", 98000) // HS11
        assertCase("電器維修退款 HKD 300.00 已退回你的戶口", .income, "HKD", 30000) // HS12
        assertCase("家居用品 HKD 1,260.00 已由信用卡扣除", .expense, "HKD", 126000) // HS13
        assertCase("外傭中介費 HKD 12,000.00 已繳付成功", .expense, "HKD", 1200000) // HS14
        assertCase("冷氣清洗 HKD 700.00 已付款成功，附免費檢查優惠", .expense, "HKD", 70000) // HS15
        assertCase("傢俬送貨安裝費 HKD 250.00 已扣除", .expense, "HKD", 25000) // HS16
        assertIgnored("冷氣維修報價 HKD 1,450.00，請確認後安排上門") // HS17
        assertIgnored("家居清潔將於明日進行，收費 HKD 600.00，服務後付款") // HS18
        assertIgnored("裝修工程報價總額 HKD 180,000.00，有效期30日") // HS19
        assertIgnored("外傭合約將到期，續約中介費 HKD 6,000.00") // HS20
    }

    func testWeddingFuneralGifts() {
        assertCase("婚宴酒席訂金 HKD 20,000.00 已繳付成功", .expense, "HKD", 2000000) // WK01
        assertCase("人情禮金 HKD 1,000.00 已透過 PayMe 送出", .expense, "HKD", 100000) // WK02
        assertCase("收到結婚禮金 HKD 3,000.00 已存入你的戶口", .income, "HKD", 300000) // WK03
        assertCase("喪葬服務費 HKD 38,000.00 已付款成功", .expense, "HKD", 3800000) // WK04
        assertCase("花圈訂購 HKD 880.00 已付款成功", .expense, "HKD", 88000) // WK05
        assertCase("婚紗攝影 HKD 12,800.00 已由信用卡扣除", .expense, "HKD", 1280000) // WK06
        assertCase("生日禮物 HKD 650.00 已付款成功", .expense, "HKD", 65000) // WK07
        assertCase("紅包 HKD 500.00 已透過轉數快送出俾姪仔", .expense, "HKD", 50000) // WK08
        assertCase("收到利是 HKD 200.00 已存入你的電子錢包", .income, "HKD", 20000) // WK09
        assertCase("Wedding banquet deposit HKD 15,000.00 paid successfully", .expense, "HKD", 1500000) // WK10
        assertCase("酒席尾數 HKD 68,000.00 已轉賬俾酒樓", .expense, "HKD", 6800000) // WK11
        assertCase("帛金 HKD 500.00 已送出", .expense, "HKD", 50000) // WK12
        assertCase("婚戒 HKD 18,600.00 已付款成功", .expense, "HKD", 1860000) // WK13
        assertCase("禮物退貨退款 HKD 650.00 已退回你的信用卡", .income, "HKD", 65000) // WK14
        assertCase("滿月酒人情 HKD 800.00 已透過 PayMe 支付", .expense, "HKD", 80000) // WK15
        assertCase("殯儀館場地費 HKD 9,600.00 已繳付成功", .expense, "HKD", 960000) // WK16
        assertIgnored("婚宴場地報價：每席 HKD 12,888.00，請預約參觀") // WK17
        assertIgnored("婚紗攝影套餐推廣價 HKD 9,800.00，立即查詢") // WK18
        assertIgnored("酒席訂金 HKD 20,000.00 將於簽約時收取") // WK19
        assertIgnored("生日優惠：消費滿 HKD 1,000.00 減 HKD 100.00") // WK20
    }

    func testBabyElderlyCare() {
        assertCase("奶粉尿片 HKD 890.00 已付款成功", .expense, "HKD", 89000) // BB01
        assertCase("托兒服務月費 HKD 3,200.00 已自動扣除", .expense, "HKD", 320000) // BB02
        assertCase("兒童興趣班 HKD 1,800.00 已付款成功", .expense, "HKD", 180000) // BB03
        assertCase("長者院舍月費 HKD 12,000.00 已轉賬俾院舍", .expense, "HKD", 1200000) // BB04
        assertCase("護老院按金 HKD 20,000.00 已繳付成功", .expense, "HKD", 2000000) // BB05
        assertCase("嬰兒用品 HKD 1,450.00 已由信用卡扣除", .expense, "HKD", 145000) // BB06
        assertCase("長者醫療券抵扣後實際支付 HKD 120.00（原價 HKD 320.00）", .expense, "HKD", 12000) // BB07
        assertCase("兒童疫苗 HKD 1,200.00 已付款成功", .expense, "HKD", 120000) // BB08
        assertCase("陪診服務 HKD 500.00 已透過轉數快支付", .expense, "HKD", 50000) // BB09
        assertCase("Baby formula HKD 420.00 charged to your card", .expense, "HKD", 42000) // BB10
        assertCase("幼兒教育學費 HKD 4,800.00 已自動扣除", .expense, "HKD", 480000) // BB11
        assertCase("長者津貼 HKD 4,060.00 已存入你的戶口", .income, "HKD", 406000) // BB12
        assertCase("托兒費退款 HKD 800.00 已退回你的戶口", .income, "HKD", 80000) // BB13
        assertCase("輪椅購買 HKD 3,600.00 已付款成功", .expense, "HKD", 360000) // BB14
        assertCase("嬰兒車 HKD 2,980.00 已付款成功，附免費贈品優惠", .expense, "HKD", 298000) // BB15
        assertCase("長者家居照顧服務 HKD 2,400.00 已扣除", .expense, "HKD", 240000) // BB16
        assertIgnored("托兒服務將於下月調整月費至 HKD 3,400.00") // BB17
        assertIgnored("兒童興趣班推廣：首堂免費，其後每堂 HKD 180.00") // BB18
        assertIgnored("長者醫療券餘額 HKD 1,500.00，將於年底到期") // BB19
        assertIgnored("嬰兒用品推廣：買滿 HKD 800.00 減 HKD 100.00") // BB20
    }

    func testLegalProfessional() {
        assertCase("律師費 HKD 15,000.00 已轉賬俾律師樓", .expense, "HKD", 1500000) // LG01
        assertCase("會計師報稅服務費 HKD 3,500.00 已付款成功", .expense, "HKD", 350000) // LG02
        assertCase("樓宇買賣律師費及雜費合共 HKD 18,600.00 已扣除", .expense, "HKD", 1860000) // LG03
        assertCase("公證費 HKD 1,200.00 已繳付成功", .expense, "HKD", 120000) // LG04
        assertCase("專業資格考試費 HKD 2,800.00 已付款成功", .expense, "HKD", 280000) // LG05
        assertCase("專業學會會員年費 HKD 1,900.00 已自動扣除", .expense, "HKD", 190000) // LG06
        assertCase("律師費退款 HKD 2,000.00 已退回你的戶口", .income, "HKD", 200000) // LG07
        assertCase("翻譯服務費 HKD 1,600.00 已透過轉數快支付", .expense, "HKD", 160000) // LG08
        assertCase("顧問服務費 HKD 8,000.00 已由信用卡扣除", .expense, "HKD", 800000) // LG09
        assertCase("Legal fees HKD 12,000.00 paid successfully", .expense, "HKD", 1200000) // LG10
        assertCase("遺囑訂立服務費 HKD 5,000.00 已付款成功", .expense, "HKD", 500000) // LG11
        assertCase("審計費 HKD 25,000.00 已轉賬俾會計師樓", .expense, "HKD", 2500000) // LG12
        assertCase("專業培訓課程 HKD 6,800.00 已付款成功，享早鳥優惠", .expense, "HKD", 680000) // LG13
        assertCase("法庭費用 HKD 1,045.00 已繳付成功", .expense, "HKD", 104500) // LG14
        assertCase("商標註冊費 HKD 2,000.00 已扣除", .expense, "HKD", 200000) // LG15
        assertCase("收到顧問費 HKD 9,500.00 已存入你的戶口", .income, "HKD", 950000) // LG16
        assertIgnored("律師費報價 HKD 15,000.00，請確認委聘") // LG17
        assertIgnored("專業學會年費 HKD 1,900.00 將於下月自動扣除") // LG18
        assertIgnored("考試報名將截止，考試費 HKD 2,800.00") // LG19
        assertIgnored("培訓課程推廣價 HKD 5,800.00，名額有限") // LG20
    }

    func testCashChequePersonal() {
        assertCase("櫃員機提款 HKD 3,000.00 已扣賬，結餘 HKD 18,000.00", .expense, "HKD", 300000) // CS01
        assertCase("現金存款 HKD 5,000.00 已入賬", .income, "HKD", 500000) // CS02
        assertCase("支票存入 HKD 12,000.00 已兌現並入賬", .income, "HKD", 1200000) // CS03
        assertCase("支票付款 HKD 8,000.00 已從你的戶口扣除", .expense, "HKD", 800000) // CS04
        assertCase("轉數快轉賬 HKD 600.00 俾朋友已成功", .expense, "HKD", 60000) // CS05
        assertCase("收到轉數快 HKD 600.00，朋友夾錢飯錢已入賬", .income, "HKD", 60000) // CS06
        assertCase("PayMe 付款 HKD 250.00 俾同事已成功", .expense, "HKD", 25000) // CS07
        assertCase("收到 PayMe HKD 250.00 已存入你的錢包", .income, "HKD", 25000) // CS08
        assertCase("退票費用 HKD 150.00 已扣除", .expense, "HKD", 15000) // CS09
        assertCase("ATM withdrawal HKD 2,000.00 deducted from your account", .expense, "HKD", 200000) // CS10
        assertCase("Cash deposit HKD 4,000.00 credited to your account", .income, "HKD", 400000) // CS11
        assertCase("自己戶口轉賬 HKD 20,000.00 已由儲蓄戶口轉至往來戶口", .transfer, "HKD", 2000000) // CS12
        assertCase("定期存款到期，本金 HKD 100,000.00 已存入你的儲蓄戶口", .transfer, "HKD", 10000000) // CS13
        assertCase("定期存款 HKD 100,000.00 已由往來戶口扣除並存入定期戶口", .transfer, "HKD", 10000000) // CS14
        assertCase("借俾朋友 HKD 2,000.00 已透過轉數快送出", .expense, "HKD", 200000) // CS15
        assertCase("朋友還款 HKD 2,000.00 已收到並入賬", .income, "HKD", 200000) // CS16
        assertIgnored("支票存入 HKD 12,000.00 正在處理，待兌現後入賬") // CS17
        assertIgnored("轉數快轉賬 HKD 600.00 失敗，未有扣除") // CS18
        assertIgnored("定期存款將於下月到期，本金 HKD 100,000.00") // CS19
        assertIgnored("櫃員機提款上限通知：每日上限 HKD 20,000.00") // CS20
    }
}
