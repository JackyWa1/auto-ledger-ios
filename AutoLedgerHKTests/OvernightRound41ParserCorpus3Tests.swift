import XCTest
@testable import AutoLedgerHK

/// Overnight round41 parser corpus3（本地，未 push）：旅遊／網購／
/// 訂閱／退款拒付，繁體＋簡體＋英文共 187 條合成訊息喺 Linux
/// 用真 parser compile 跑過（harness 見 hidden_files/r41-harness）。
/// 修咗：行程提醒／入住先收費／訂單發貨簽收送達／出價／訂單
/// 取消未扣款／訂閱續期試用提醒同取消／未能收取／退款處理中
/// 待確認被拒批核未入賬／爭議申請調查中當支出收入靜默入帳
/// （真扣賬真退款雙重計算）、酒店租車按金已退回當支出、
/// 拒付撤銷商戶勝訴重新扣除跌轉賬、已扣除購買成功成功收取
/// 內購買冇支出方向詞跌轉賬、里數兌換機票稅費已扣除跌轉賬。
/// ¥ 統一 JPY＋待確認係既有設計，唔喺度改。
final class OvernightRound41ParserCorpus3Tests: XCTestCase {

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


    func testTravel() {
        assertCase("國泰航空：機票 HKD 3,280.00 付款成功，訂票編號 ABC123", .expense, "HKD", 328000) // TV01
        assertCase("香港快運：機票 HKD 1,188.00 已成功付款，行李額外收費 HKD 280.00 已扣除", .expense, "HKD", 118800) // TV02
        assertCase("香港航空：選位費 HKD 180.00 已從你的信用卡扣除", .expense, "HKD", 18000) // TV03
        assertCase("Trip.com：酒店訂單 HKD 2,450.00 付款成功，入住日期 2027-02-10", .expense, "HKD", 245000) // TV04
        assertCase("Agoda：你已付款 HKD 1,860.50 預訂酒店，確認編號 987654", .expense, "HKD", 186050) // TV05
        assertCase("Booking.com：住宿費用 HKD 3,120.00 已收取，謝謝", .expense, "HKD", 312000) // TV06
        assertCase("Klook：景點門票 HKD 560.00 購買成功", .expense, "HKD", 56000) // TV07
        assertCase("KKday：JR Pass HKD 1,540.00 付款成功", .expense, "HKD", 154000) // TV08
        assertCase("Airbnb：住宿費 HKD 2,980.00 已從你的信用卡收取", .expense, "HKD", 298000) // TV09
        assertCase("永安旅遊：旅行團團費 HKD 8,800.00 已成功繳付", .expense, "HKD", 880000) // TV10
        assertCase("旅遊保險保費 HKD 420.00 已扣除，保單即時生效", .expense, "HKD", 42000) // TV11
        assertCase("日本簽證申請費 HKD 320.00 已成功繳付", .expense, "HKD", 32000) // TV12
        assertCase("國泰航空：改期手續費 HKD 650.00 已扣除", .expense, "HKD", 65000) // TV13
        assertCase("酒店取消費 HKD 1,200.00 已從你的信用卡扣除", .expense, "HKD", 120000) // TV14
        assertCase("機場貴賓室通行證 HKD 380.00 購買成功", .expense, "HKD", 38000) // TV15
        assertCase("租車費用 HKD 1,450.00 已成功付款，按金另計", .expense, "HKD", 145000) // TV16
        assertCase("HSBC信用卡簽賬 JPY 45,000，商戶：東京酒店", .expense, "JPY", 45000) // TV17
        assertCase("里數兌換機票稅費 HKD 890.00 已扣除", .expense, "HKD", 89000) // TV18
        assertIgnored("國泰航空：你嘅航班將於明日出發，機票總額 HKD 3,280.00，祝旅途愉快") // TV19
        assertIgnored("Trip.com：酒店價格 HKD 2,450.00 起，立即預訂，優惠期有限") // TV20
        assertIgnored("Agoda：你的預訂已確認，總額 HKD 1,860.50 將於入住時收取") // TV21
        assertIgnored("Booking.com：免費取消期限將至，房價 HKD 3,120.00") // TV22
        assertIgnored("酒店預授權凍結 HKD 2,000.00 作按金，退房後解除") // TV23
        assertIgnored("租車公司：按金預授權 HKD 5,000.00 已凍結，尚未扣賬") // TV24
        assertIgnored("國泰航空：升艙優惠只需 HKD 1,500.00，立即升級，條款及細則適用") // TV25
        assertIgnored("Klook：門票低至 HKD 99.00，立即購買，數量有限") // TV26
        assertIgnored("香港快運：機票 HKD 388.00 起，限時優惠，立即訂票") // TV27
        assertIgnored("Airbnb：房東已接受預訂請求，總額 HKD 2,980.00 將於 24 小時內收取") // TV28
        assertIgnored("酒店：你的房間已預留，房價 HKD 1,680.00，請於入住時付款") // TV29
        assertIgnored("旅遊保險報價 HKD 420.00，立即投保，優惠期有限") // TV30
        assertCase("携程旅行：机票 ¥2,180.00 支付成功，订单号 CT12345", .expense, "CNY", 218000) // TV31（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("去哪儿：酒店订单 ¥1,260.00 已支付成功", .expense, "CNY", 126000) // TV32（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("飞猪旅行：门票 ¥299.00 购买成功", .expense, "CNY", 29900) // TV33（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertIgnored("携程：您的航班将于明日出发，票价 ¥2,180.00，祝旅途愉快") // TV34
        assertIgnored("酒店预授权冻结 ¥2,000.00 作为押金，退房后解除") // TV35
        assertCase("Cathay Pacific: Ticket HKD 4,560.00 payment successful", .expense, "HKD", 456000) // TV36
        assertCase("Expedia: Hotel charge HKD 2,760.00 charged to your card", .expense, "HKD", 276000) // TV37
        assertCase("Airbnb: You paid HKD 3,340.00 for your stay in Osaka", .expense, "HKD", 334000) // TV38
        assertIgnored("Booking.com: Your booking is confirmed. Total HKD 3,120.00 will be charged on arrival") // TV39
        assertIgnored("Agoda: Price alert — rooms from HKD 890.00. Book now, limited offer") // TV40
        assertIgnored("Hotel: A pre-authorisation hold of HKD 2,000.00 has been placed on your card") // TV41
        assertIgnored("Cathay Pacific: Your flight departs tomorrow. Ticket total HKD 4,560.00. Have a great trip") // TV42
        assertCase("Klook: Activity ticket HKD 430.00 purchased successfully", .expense, "HKD", 43000) // TV43
        assertCase("HK Express: Baggage fee HKD 320.00 has been charged to your card", .expense, "HKD", 32000) // TV44
    }

    func testEcommerce() {
        assertCase("HKTVmall：訂單 HKD 486.50 付款成功，訂單編號 H123456", .expense, "HKD", 48650) // EC01
        assertCase("淘寶：你已付款 ¥358.00，訂單已確認", .expense, "CNY", 35800) // EC02（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("拼多多：訂單 ¥89.90 支付成功", .expense, "CNY", 8990) // EC03（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("京東：訂單 ¥1,299.00 已支付成功", .expense, "CNY", 129900) // EC04（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("Amazon：訂單 USD 59.99 已從你的信用卡扣除", .expense, "USD", 5999) // EC05
        assertCase("eBay：你已付款 USD 120.00 購買商品", .expense, "USD", 12000) // EC06
        assertCase("Carousell：你已付款 HKD 650.00 俾賣家，交易成功", .expense, "HKD", 65000) // EC07
        assertCase("Zalora：訂單 HKD 799.00 付款成功", .expense, "HKD", 79900) // EC08
        assertCase("iHerb：訂單 HKD 412.30 已成功付款", .expense, "HKD", 41230) // EC09
        assertCase("屈臣氏網店：訂單 HKD 268.00 付款成功", .expense, "HKD", 26800) // EC10
        assertCase("豐澤網店：訂單 HKD 5,499.00 已成功付款，送貨日期 2027-01-20", .expense, "HKD", 549900) // EC11
        assertCase("Apple Store：訂單 HKD 8,999.00 已從你的信用卡扣除", .expense, "HKD", 899900) // EC12
        assertCase("小米香港：訂單 HKD 2,199.00 付款成功", .expense, "HKD", 219900) // EC13
        assertCase("順豐速運：運費 HKD 36.00 已成功付款", .expense, "HKD", 3600) // EC14
        assertCase("HKTVmall：運費 HKD 30.00 已扣除（訂單滿額免運費除外）", .expense, "HKD", 3000) // EC15
        assertCase("淘寶集運運費 ¥45.00 支付成功", .expense, "CNY", 4500) // EC16（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("ASOS：訂單 GBP 85.00 已從你的信用卡扣除", .expense, "GBP", 8500) // EC17
        assertCase("支付寶香港：你已付款 HKD 199.00 俾 HKTVmall", .expense, "HKD", 19900) // EC18
        assertIgnored("HKTVmall：你的訂單已發貨，訂單金額 HKD 486.50，預計明日送達") // EC19
        assertIgnored("淘寶：包裹已簽收，訂單金額 ¥358.00") // EC20
        assertIgnored("Amazon：你的包裹已送達，訂單總額 USD 59.99") // EC21
        assertIgnored("HKTVmall：購物車入面嘅商品總額 HKD 486.50，立即結賬") // EC22
        assertIgnored("豐澤：iPhone 低至 HKD 6,999.00，立即購買，優惠期有限，條款及細則適用") // EC23
        assertIgnored("Zalora：全場低至三折，滿 HKD 500.00 免運費，立即選購") // EC24
        assertIgnored("拼多多：你關注嘅商品減價至 ¥69.90，立即購買") // EC25
        assertIgnored("Carousell：買家出價 HKD 600.00，請回覆接受或拒絕") // EC26
        assertIgnored("京東：訂單已取消，金額 ¥1,299.00 未有扣款") // EC27
        assertIgnored("HKTVmall：訂單已取消，HKD 486.50 未有收取任何費用") // EC28
        assertIgnored("eBay：你嘅出價 USD 110.00 已被超越，立即加價") // EC29
        assertIgnored("順豐速運：包裹到付運費 HKD 36.00，請於取件時付款") // EC30
        assertCase("淘宝：您已付款 ¥258.00，订单确认成功", .expense, "CNY", 25800) // EC31（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("拼多多：订单 ¥49.90 支付成功，商家已发货", .expense, "CNY", 4990) // EC32（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("京东：订单 ¥899.00 已支付，等待发货", .expense, "CNY", 89900) // EC33（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("天猫：订单 ¥1,580.00 付款成功", .expense, "CNY", 158000) // EC34（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertIgnored("淘宝：您的包裹已签收，订单金额 ¥258.00") // EC35
        assertIgnored("拼多多：购物车商品总价 ¥49.90，立即结算") // EC36
        assertCase("Amazon: Order total USD 59.99 charged to your card", .expense, "USD", 5999) // EC37
        assertIgnored("Amazon: Your package has been delivered. Order total USD 59.99") // EC38
        assertCase("eBay: You paid USD 85.00 for your item", .expense, "USD", 8500) // EC39
        assertIgnored("HKTVmall: Your order HKD 486.50 has been shipped and will arrive tomorrow") // EC40
        assertIgnored("Zalora: Sale up to 70% off, free shipping over HKD 500.00. Shop now") // EC41
        assertIgnored("Carousell: A buyer offered HKD 600.00 for your item. Accept or decline") // EC42
    }

    func testSubscriptions() {
        assertCase("Netflix：月費 HKD 93.00 已從你的信用卡扣除", .expense, "HKD", 9300) // SB01
        assertCase("Spotify Premium：月費 HKD 58.00 已成功收取", .expense, "HKD", 5800) // SB02
        assertCase("YouTube Premium：月費 HKD 78.00 已扣除", .expense, "HKD", 7800) // SB03
        assertCase("Apple：iCloud+ 月費 HKD 78.00 已從你的帳戶扣除", .expense, "HKD", 7800) // SB04
        assertCase("Google Play：訂閱費 HKD 45.00 已成功付款", .expense, "HKD", 4500) // SB05
        assertCase("ChatGPT Plus：月費 USD 20.00 已從你的信用卡扣除", .expense, "USD", 2000) // SB06
        assertCase("Disney+：年費 HKD 918.00 已成功收取", .expense, "HKD", 91800) // SB07
        assertCase("Viu Premium：月費 HKD 48.00 已扣除", .expense, "HKD", 4800) // SB08
        assertCase("Now TV：月費 HKD 380.00 已成功收取", .expense, "HKD", 38000) // SB09
        assertCase("健身中心月費 HKD 699.00 已透過自動轉賬扣除", .expense, "HKD", 69900) // SB10
        assertCase("網上報紙訂閱年費 HKD 498.00 已成功付款", .expense, "HKD", 49800) // SB11
        assertCase("Microsoft 365：年費 HKD 780.00 已從你的信用卡扣除", .expense, "HKD", 78000) // SB12
        assertCase("域名續期費 HKD 128.00 已成功付款", .expense, "HKD", 12800) // SB13
        assertCase("Adobe Creative Cloud：月費 HKD 468.00 已扣除", .expense, "HKD", 46800) // SB14
        assertCase("Apple：App 內購買 HKD 28.00 已從你的帳戶扣除", .expense, "HKD", 2800) // SB15
        assertCase("PlayStation Plus：年費 HKD 488.00 已成功收取", .expense, "HKD", 48800) // SB16
        assertIgnored("Netflix：你的訂閱將於 2027-01-20 續期，月費 HKD 93.00") // SB17
        assertIgnored("Spotify：免費試用將於明日結束，之後月費 HKD 58.00") // SB18
        assertIgnored("YouTube Premium：試用期結束後將收取 HKD 78.00，請確保付款方式有效") // SB19
        assertIgnored("Apple：iCloud+ 訂閱即將續期，費用 HKD 78.00") // SB20
        assertIgnored("Disney+：你的訂閱已取消，不會再收取 HKD 918.00 年費") // SB21
        assertIgnored("健身中心：會籍將於下月到期，續會月費 HKD 699.00") // SB22
        assertIgnored("ChatGPT Plus：訂閱優惠，首月只需 USD 10.00，立即訂閱") // SB23
        assertIgnored("Viu：Premium 月費低至 HKD 38.00，立即訂閱，優惠期有限") // SB24
        assertIgnored("Microsoft 365：你的訂閱將自動續期，年費 HKD 780.00") // SB25
        assertIgnored("域名即將到期，續期費 HKD 128.00，請盡快續期") // SB26
        assertIgnored("Netflix：付款失敗，月費 HKD 93.00 未能扣除，請更新付款方式") // SB27
        assertIgnored("Spotify：我們未能收取 HKD 58.00 月費，請檢查你的付款方式") // SB28
        assertCase("腾讯视频会员月费 ¥25.00 已自动扣除", .expense, "CNY", 2500) // SB29（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("哔哩哔哩大会员年费 ¥148.00 已支付成功", .expense, "CNY", 14800) // SB30（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("网易云音乐会员月费 ¥15.00 已扣除", .expense, "CNY", 1500) // SB31（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertIgnored("腾讯视频：您的会员将于明日到期，续费 ¥25.00") // SB32
        assertCase("Netflix: Your monthly fee HKD 93.00 has been charged to your card", .expense, "HKD", 9300) // SB33
        assertCase("Spotify: Premium HKD 58.00 charged successfully", .expense, "HKD", 5800) // SB34
        assertCase("Apple: iCloud+ HKD 78.00 billed to your account", .expense, "HKD", 7800) // SB35
        assertIgnored("Netflix: Your subscription will renew on 2027-01-20 for HKD 93.00") // SB36
        assertIgnored("Spotify: Your free trial ends tomorrow. After that, HKD 58.00 per month") // SB37
        assertIgnored("Disney+: Your subscription has been cancelled. No further charge of HKD 918.00 will be made") // SB38
        assertIgnored("YouTube Premium: Payment failed. We could not charge HKD 78.00") // SB39
        assertCase("ChatGPT Plus: Subscription USD 20.00 charged to your card", .expense, "USD", 2000) // SB40
    }

    func testRefunds() {
        assertCase("HKTVmall：退款 HKD 486.50 已退回你的信用卡戶口", .income, "HKD", 48650) // RF01
        assertCase("淘寶：退款 ¥358.00 已退回你的支付寶帳戶", .income, "CNY", 35800) // RF02（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("國泰航空：機票退款 HKD 2,980.00 已存入你的銀行戶口", .income, "HKD", 298000) // RF03
        assertCase("Agoda：酒店退款 HKD 1,860.50 已退回你的信用卡", .income, "HKD", 186050) // RF04
        assertCase("Netflix：月費退款 HKD 93.00 已退回你的信用卡戶口", .income, "HKD", 9300) // RF05
        assertCase("Apple：退款 HKD 28.00 已退回你的帳戶", .income, "HKD", 2800) // RF06
        assertCase("豐澤：退貨退款 HKD 5,499.00 已存入你的戶口", .income, "HKD", 549900) // RF07
        assertCase("酒店按金 HKD 2,000.00 已退回你的信用卡戶口", .income, "HKD", 200000) // RF08
        assertCase("租車按金 HKD 5,000.00 已退回你的銀行戶口", .income, "HKD", 500000) // RF09
        assertCase("HSBC：商戶退款 HKD 1,288.00 已入賬至你的信用卡戶口", .income, "HKD", 128800) // RF10
        assertCase("部分退款 HKD 150.00 已退回你的信用卡戶口（原訂單 HKD 486.50）", .income, "HKD", 15000) // RF11
        assertCase("機場稅退款 HKD 120.00 已存入你的戶口", .income, "HKD", 12000) // RF12
        assertCase("運費退款 HKD 36.00 已退回你的帳戶", .income, "HKD", 3600) // RF13
        assertCase("差價退款 HKD 80.00 已退回你的信用卡", .income, "HKD", 8000) // RF14
        assertIgnored("HKTVmall：退款 HKD 486.50 處理中，預計 5 個工作天內退回") // RF15
        assertIgnored("淘寶：退款申請已提交，金額 ¥358.00，等待商家處理") // RF16
        assertIgnored("國泰航空：退款申請已批核，HKD 2,980.00 將於 14 個工作天內退回") // RF17
        assertIgnored("Agoda：退款 HKD 1,860.50 正在處理，尚未退回你的信用卡") // RF18
        assertIgnored("豐澤：退貨申請已收到，退款 HKD 5,499.00 待確認") // RF19
        assertIgnored("商家已拒絕退款申請，金額 HKD 486.50") // RF20
        assertIgnored("退款失敗 HKD 486.50，請聯絡商戶跟進") // RF21
        assertIgnored("酒店：按金 HKD 2,000.00 將於退房後 7 天內退回") // RF22
        assertIgnored("點擊連結領取你的退款 HKD 486.50，逾期作廢") // RF23
        assertIgnored("你有一筆退款 HKD 999.00 待領取，立即點擊連結驗證帳戶") // RF24
        assertCase("淘宝：退款 ¥258.00 已退回您的支付宝账户", .income, "CNY", 25800) // RF25（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("拼多多：退款 ¥49.90 已原路退回", .income, "CNY", 4990) // RF26（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertCase("京东：退货退款 ¥899.00 已退回您的银行卡", .income, "CNY", 89900) // RF27（round65：內地平台 ¥ 係人民幣，舊 JPY 期望更正）
        assertIgnored("淘宝：退款申请已提交，金额 ¥258.00，等待商家处理") // RF28
        assertIgnored("商家已拒绝退款，金额 ¥258.00") // RF29
        assertCase("Amazon: Refund USD 59.99 credited to your card", .income, "USD", 5999) // RF30
        assertCase("Agoda: Refund HKD 1,860.50 has been credited to your card", .income, "HKD", 186050) // RF31
        assertCase("Netflix: Refund HKD 93.00 issued to your original payment method", .income, "HKD", 9300) // RF32
        assertIgnored("Amazon: Your refund USD 59.99 is being processed and will arrive in 5 days") // RF33
        assertIgnored("Booking.com: Refund HKD 3,120.00 approved. Please allow 14 days for it to appear") // RF34
        assertIgnored("Hotel: Your deposit HKD 2,000.00 will be refunded within 7 days") // RF35
    }

    func testChargebacks() {
        assertCase("HSBC：爭議交易退款 HKD 1,288.00 已入賬至你的信用卡戶口", .income, "HKD", 128800) // CB01
        assertCase("渣打銀行：拒付成功，HKD 2,340.50 已退回你的信用卡戶口", .income, "HKD", 234050) // CB02
        assertCase("花旗銀行：沖正 HKD 899.00 已入賬至你的戶口", .income, "HKD", 89900) // CB03
        assertCase("HSBC：拒付撤銷，HKD 1,288.00 已重新從你的信用卡扣除", .expense, "HKD", 128800) // CB04
        assertCase("渣打銀行：爭議調查完成，商戶勝訴，HKD 2,340.50 已重新扣賬", .expense, "HKD", 234050) // CB05
        assertIgnored("HSBC：你的爭議申請已收到，金額 HKD 1,288.00，調查需時約 60 天") // CB06
        assertIgnored("花旗銀行：交易爭議處理中，金額 HKD 899.00，尚未有結果") // CB07
        assertIgnored("HSBC：臨時退款 HKD 1,288.00 處理中，調查完成後確認") // CB08
        assertIgnored("渣打銀行：拒付申請已被拒絕，金額 HKD 2,340.50 維持原簽賬") // CB09
        assertIgnored("HSBC：如你不認得簽賬 HKD 1,288.00，請致電我們提出爭議") // CB10
        assertCase("HSBC: Chargeback credit HKD 1,288.00 has been credited to your card account", .income, "HKD", 128800) // CB11
        assertCase("Citibank: Dispute resolved in your favour. HKD 899.00 credited to your account", .income, "HKD", 89900) // CB12
        assertCase("HSBC: Chargeback reversed. HKD 1,288.00 has been re-debited from your card", .expense, "HKD", 128800) // CB13
        assertIgnored("HSBC: We received your dispute for HKD 1,288.00. Investigation may take 60 days") // CB14
        assertIgnored("Citibank: Your chargeback claim HKD 899.00 is under review") // CB15
        assertIgnored("HSBC: Provisional credit HKD 1,288.00 is being processed pending investigation") // CB16
    }

    func testControls() {
        assertCase("Netflix：訂閱續期成功，月費 HKD 93.00 已扣除", .expense, "HKD", 9300) // CT01
        assertCase("HKTVmall：訂單已發貨，訂單 HKD 486.50 已成功付款", .expense, "HKD", 48650) // CT02
        assertCase("國泰航空：航班明日出發，改期費 HKD 650.00 已扣除", .expense, "HKD", 65000) // CT03
        assertCase("退款處理完成，HKD 486.50 已退回你的信用卡戶口", .income, "HKD", 48650) // CT04
        assertCase("爭議調查完成，退款 HKD 1,288.00 已入賬", .income, "HKD", 128800) // CT05
        assertCase("酒店退房完成，按金 HKD 2,000.00 已退回你的信用卡", .income, "HKD", 200000) // CT06
        assertCase("試用期結束，首月月費 HKD 58.00 已成功收取", .expense, "HKD", 5800) // CT07
        assertCase("訂閱已取消，最後一期月費 HKD 93.00 已扣除", .expense, "HKD", 9300) // CT08
        assertCase("包裹已簽收，貨到付款 HKD 486.50 已成功付款", .expense, "HKD", 48650) // CT09
        assertCase("預授權解除後正式簽賬 HKD 1,680.00 已扣除（酒店房費）", .expense, "HKD", 168000) // CT10
    }
}
