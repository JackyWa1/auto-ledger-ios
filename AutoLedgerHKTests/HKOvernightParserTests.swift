import XCTest
@testable import AutoLedgerHK

/// Overnight partition A：parser 廣覆蓋測試（全部合成訊息，唔含個人資料）。
/// 覆蓋 HSBC／恒生／中銀／Mox／ZA／渣打／DBS／AEON、AlipayHK／PayMe／
/// WeChat／八達通／Apple Wallet、推廣／OTP、退款、薪金、租金轉賬、
/// 賬單（中電／港燈／煤氣／水務／寬頻）、交通、餐飲／超市／便利店、
/// 淘寶／拼多多／HKTVmall、重複通知格式、外幣、負數／退款。
/// 每條期望值按 BankMessageParser 嘅規則逐條推導（金額計分、方向最近詞、
/// 商戶抽取、分類表），唔係照抄 parser 輸出。
///
/// 已知疑似缺口（未喺度 assert，避免將 bug 鎖死，待 parent 決定）：
/// - AUD／NT$ 等外幣未支援：冇貨幣標記會被忽略，
///   「A$45」會誤讀做港幣。KRW／THB 已喺 Round3 支援
///   （KRW 零小數位，Models／CoreFeatures 匯率同步）。
/// - 淘寶／拼多多「¥88」round65 起按內地平台語境當 CNY
///   （舊 JPY 期望已更正）；裸 ¥ 冇語境照舊 JPY＋待確認。
/// - 櫃員機提款未有專門方向處理；結單／賬單「應繳」通知同
///   付款失敗／退票通知 Round3 起忽略（錢未郁過）。
/// - Round4 adversarial：零／超大（minor > 一萬億）／畸形逗號／三位小數
///   金額拒絕，唔拎結餘頂替；最低還款／結單備妥／未來扣賬／OTP 授權／
///   釣魚點擊連結忽略（明確完成字眼贏）；金額計分改最近關鍵字贏；
///   全形英數字正規化；卡尾號支援尾四位／last 4 digits／xxxx- 遮罩，
///   「Card HKD 1234」金額唔再誤當尾號。日期本身唔解析，舊／未來日期
///   嘅已完成交易照常入帳，未來扣賬通知先忽略。
final class HKOvernightParserTests: XCTestCase {

    private struct Case {
        let message: String
        let amountMinor: Int
        var currencyCode: String = "HKD"
        let direction: TransactionDirection
        var merchant: String? = nil
        var category: ExpenseCategory? = nil
        var needsReview: Bool? = nil
        var cardLast4: String? = nil
    }

    private func check(_ cases: [Case], file: StaticString = #filePath, line: UInt = #line) {
        for testCase in cases {
            switch BankMessageParser.parse(testCase.message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(testCase.message)", file: file, line: line)
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, testCase.amountMinor, testCase.message, file: file, line: line)
                XCTAssertEqual(parsed.currencyCode, testCase.currencyCode, testCase.message, file: file, line: line)
                XCTAssertEqual(parsed.direction, testCase.direction, testCase.message, file: file, line: line)
                if let merchant = testCase.merchant {
                    XCTAssertEqual(parsed.merchant, merchant, testCase.message, file: file, line: line)
                }
                if let category = testCase.category {
                    XCTAssertEqual(parsed.category, category, testCase.message, file: file, line: line)
                }
                if let needsReview = testCase.needsReview {
                    XCTAssertEqual(parsed.needsReview, needsReview, "\(testCase.message) reasons=\(parsed.reviewReasons)", file: file, line: line)
                }
                if let cardLast4 = testCase.cardLast4 {
                    XCTAssertEqual(parsed.cardLast4, cardLast4, testCase.message, file: file, line: line)
                }
            }
        }
    }

    private func checkIgnored(_ messages: [String], file: StaticString = #filePath, line: UInt = #line) {
        for message in messages {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("預期被忽略但入咗帳：\(message)", file: file, line: line)
                continue
            }
        }
    }


    // MARK: - 銀行信用卡訊息：HSBC／恒生／中銀／Mox／ZA／渣打／DBS／AEON

    func testBankCardMessages() {
        check([
            Case(message: "HSBC：閣下信用卡（尾號4321）於星巴克簽賬 HKD 58.00，可用額度 HKD 20,000.00", amountMinor: 5800, direction: .expense, merchant: "星巴克", category: .dining, needsReview: false, cardLast4: "4321"),
            Case(message: "Hang Seng: Your txn of HKD186.40 at PARKNSHOP on 12/12/2026 by card ending 1234 was approved.", amountMinor: 18640, direction: .expense, merchant: "PARKNSHOP", category: .supermarket, needsReview: false, cardLast4: "1234"),
            Case(message: "中銀香港：信用卡尾號9876於惠康消費港幣213.60元，結餘港幣8,888.00元", amountMinor: 21360, direction: .expense, merchant: "惠康", category: .supermarket, needsReview: false, cardLast4: "9876"),
            Case(message: "Mox\n你喺譚仔雲南米線消費咗 HKD 62.00", amountMinor: 6200, direction: .expense, merchant: "譚仔雲南米線", category: .dining, needsReview: false),
            Case(message: "ZA Bank：你已付款 HKD 45.00，商戶：麥當勞", amountMinor: 4500, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false),
            Case(message: "Standard Chartered: Card ending 2468 was charged HKD 320.00 at WATSONS. Available balance HKD 9,000.00", amountMinor: 32000, direction: .expense, merchant: "WATSONS", category: .shopping, needsReview: false, cardLast4: "2468"),
            Case(message: "DBS：閣下信用卡尾號1357於豐澤簽賬 HKD 1,299.00，結餘 HKD 8,000.00", amountMinor: 129900, direction: .expense, merchant: "豐澤", category: .shopping, needsReview: false, cardLast4: "1357"),
            Case(message: "AEON信用卡：於AEON簽賬 HKD 210.50", amountMinor: 21050, direction: .expense, merchant: "AEON", category: .supermarket, needsReview: false),
            Case(message: "渣打銀行：閣下信用卡於百老匯院線簽賬 HKD 120.00", amountMinor: 12000, direction: .expense, merchant: "百老匯院線", category: .entertainment, needsReview: false),
            Case(message: "恒生銀行：閣下於MCL戲院付款 HKD 95.00", amountMinor: 9500, direction: .expense, merchant: "MCL戲院", category: .entertainment, needsReview: false),
        ])
    }

    // MARK: - AlipayHK／PayMe／WeChat／八達通／Apple Wallet

    func testWalletAndPaymentAppMessages() {
        check([
            Case(message: "AlipayHK\n付款成功\n商戶：百佳\n金額：HK$156.30\n支付寶餘額 HK$500.00", amountMinor: 15630, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "PayMe\n你已向大快活付款 HK$52.00", amountMinor: 5200, direction: .expense, merchant: "大快活", category: .dining, needsReview: false),
            Case(message: "微信支付\n支付成功\n商戶全稱：星巴克\n支付金額 HK$38.00", amountMinor: 3800, direction: .expense, merchant: "星巴克", category: .dining, needsReview: false),
            Case(message: "微信支付\n支付成功\n商戶：拼多多\n支付金額 人民幣 66.80", amountMinor: 6680, currencyCode: "CNY", direction: .expense, merchant: "拼多多", category: .shopping, needsReview: false),
            Case(message: "八達通於7-Eleven扣賬 HK$23.50，餘額 HK$76.50", amountMinor: 2350, direction: .expense, merchant: "7-Eleven", category: .convenience, needsReview: false),
            Case(message: "銀包\n麥當勞\nHK$68.00\nMox •••• 1234", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false, cardLast4: "1234"),
            Case(message: "Wallet\nNETFLIX.COM\nUSD 19.99\nMox •••• 9876", amountMinor: 1999, currencyCode: "USD", direction: .expense, merchant: "NETFLIX.COM", category: .subscription, needsReview: false, cardLast4: "9876"),
            Case(message: "銀包\n譚仔雲南米線\nHK$58.00\nHSBC •••• 4321", amountMinor: 5800, direction: .expense, merchant: "譚仔雲南米線", category: .dining, needsReview: false, cardLast4: "4321"),
            Case(message: "Apple Pay\n惠康\nHK$88.20\n恒生 •••• 2468", amountMinor: 8820, direction: .expense, merchant: "惠康", category: .supermarket, needsReview: false, cardLast4: "2468"),
        ])
    }

    // MARK: - 薪金／轉數快收款／租金／花紅／利息／回贈入賬

    func testIncomeSalaryRentAndFPS() {
        check([
            Case(message: "HSBC：薪金 HKD 28,500.00 已存入閣下戶口，結餘 HKD 45,000.00", amountMinor: 2850000, direction: .income, merchant: "未知商戶", category: .salary, needsReview: true),
            Case(message: "僱主：ABC有限公司\n薪金入賬 HKD 31,000.00", amountMinor: 3100000, direction: .income, merchant: "ABC有限公司", category: .salary, needsReview: false),
            Case(message: "轉數快收款 HKD 500.00，付款人：陳大文", amountMinor: 50000, direction: .income, merchant: "陳大文", category: .other, needsReview: false),
            Case(message: "你已透過轉數快收到 HKD 1,200.00，付款人：李小明", amountMinor: 120000, direction: .income, merchant: "李小明", category: .other, needsReview: false),
            Case(message: "PayMe\n陳大文已向你付款 HK$200.00", amountMinor: 20000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "陳大文俾咗你 HK$200.00", amountMinor: 20000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "收到租金 HKD 8,500.00，付款人：租客陳大文", amountMinor: 850000, direction: .income, merchant: "租客陳大文", category: .home, needsReview: false),
            Case(message: "轉賬成功 HKD 8,500.00，收款人：陳大文，備註：租金", amountMinor: 850000, direction: .transfer, merchant: "陳大文", category: .home, needsReview: false),
            Case(message: "花紅 HKD 10,000.00 已入賬", amountMinor: 1000000, direction: .income, merchant: "未知商戶", category: .salary, needsReview: true), // Round15：花紅係薪金分類，唔再跌「其他」
            Case(message: "利息入賬 HKD 12.34", amountMinor: 1234, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "現金回贈 HKD 20.00 已入賬至信用卡", amountMinor: 2000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
        ])
    }

    // MARK: - 退款／退回／負數金額

    func testRefundsAndNegativeAmounts() {
        check([
            Case(message: "商戶：HKTVmall 已退款 HKD 299.00 入閣下信用卡", amountMinor: 29900, direction: .income, merchant: "HKTVmall", category: .shopping, needsReview: false),
            Case(message: "HKTVmall退回 HKD 150.00 至閣下戶口", amountMinor: 15000, direction: .income, merchant: "HKTVmall", category: .shopping, needsReview: false),
            Case(message: "退款 HKD -59.00，商戶：莎莎", amountMinor: 5900, direction: .income, merchant: "莎莎", category: .shopping, needsReview: false),
            Case(message: "AlipayHK退款成功 HK$-66.00，商戶：麥當勞", amountMinor: 6600, direction: .income, merchant: "麥當勞", category: .dining, needsReview: false),
            Case(message: "銀包\n麥當勞\n-HK$68.00\nMox •••• 1234", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false, cardLast4: "1234"),
            Case(message: "Deliveroo退款 HKD 132.00", amountMinor: 13200, direction: .income, merchant: "Deliveroo", category: .dining, needsReview: false),
            Case(message: "退款成功 HKD 45.90，已退回支付寶餘額，商戶：拼多多", amountMinor: 4590, direction: .income, merchant: "拼多多", category: .shopping, needsReview: false),
        ])
    }

    // MARK: - 賬單：中電／港燈／煤氣／水務／寬頻／電話費／管理費

    func testUtilityAndHouseholdBills() {
        check([
            Case(message: "自動轉賬繳費：中電 HKD 456.78 已扣賬", amountMinor: 45678, direction: .expense, merchant: "中電", category: .home, needsReview: false),
            Case(message: "港燈電費繳費成功 HKD 320.10", amountMinor: 32010, direction: .expense, merchant: "港燈", category: .home, needsReview: false),
            Case(message: "煤氣費自動扣賬 HKD 188.60，商戶：煤氣", amountMinor: 18860, direction: .expense, merchant: "煤氣", category: .home, needsReview: false),
            // GH326：商戶 canonical 名係「水務署」（跟
            // Round46「水務署 HKD 320.50 已付款」同稅務局
            // 保留「署」一致），唔係簡稱「水務」。
            Case(message: "水務署繳費 HKD 145.20 已扣賬", amountMinor: 14520, direction: .expense, merchant: "水務署", category: .home, needsReview: false),
            Case(message: "繳費成功 HKD 298.00，商戶：香港寬頻", amountMinor: 29800, direction: .expense, merchant: "香港寬頻", category: .home, needsReview: false),
            Case(message: "電話費自動扣賬 HKD 168.00，商戶：數碼通", amountMinor: 16800, direction: .expense, merchant: "數碼通", category: .home, needsReview: false),
            Case(message: "管理費付款成功 HKD 1,850.00，商戶：物業管理公司", amountMinor: 185000, direction: .expense, merchant: "物業管理公司", category: .home, needsReview: false),
            Case(message: "CLP POWER autopay: HKD 512.30 was charged to your card ending 4321", amountMinor: 51230, direction: .expense, merchant: "CLP POWER", category: .home, needsReview: false, cardLast4: "4321"),
            Case(message: "TOWNGAS payment HKD 201.40", amountMinor: 20140, direction: .expense, merchant: "TOWNGAS", category: .home, needsReview: false),
        ])
    }

    // MARK: - 交通：港鐵／巴士／的士／Uber／停車場／隧道／油站

    func testTransportMessages() {
        check([
            Case(message: "八達通於港鐵站扣賬 HK$12.50，餘額 HK$88.00", amountMinor: 1250, direction: .expense, merchant: "港鐵站", category: .transport, needsReview: false),
            Case(message: "九巴車費扣賬 HK$9.80，八達通餘額 HK$50.00", amountMinor: 980, direction: .expense, merchant: "九巴", category: .transport, needsReview: false),
            Case(message: "的士車費付款 HK$78.00", amountMinor: 7800, direction: .expense, merchant: "的士", category: .transport, needsReview: false),
            Case(message: "Uber 行程付款成功 HKD 86.50", amountMinor: 8650, direction: .expense, merchant: "Uber", category: .transport, needsReview: false),
            Case(message: "CITYBUS fare paid HKD 11.80", amountMinor: 1180, direction: .expense, merchant: "CITYBUS", category: .transport, needsReview: false),
            Case(message: "停車場付款成功 HKD 45.00", amountMinor: 4500, direction: .expense, merchant: "停車場", category: .transport, needsReview: false),
            Case(message: "隧道費自動扣賬 HKD 30.00，商戶：香港仔隧道", amountMinor: 3000, direction: .expense, merchant: "香港仔隧道", category: .transport, needsReview: false),
            Case(message: "於蜆殼油站簽賬 HKD 500.00", amountMinor: 50000, direction: .expense, merchant: "蜆殼油站", category: .transport, needsReview: false),
        ])
    }

    // MARK: - 餐飲／超市／便利店／外賣平台

    func testDiningSupermarketConvenience() {
        check([
            Case(message: "於翠華茶餐廳付款 HKD 58.00", amountMinor: 5800, direction: .expense, merchant: "翠華茶餐廳", category: .dining, needsReview: false),
            Case(message: "一田百貨簽賬 HKD 388.00", amountMinor: 38800, direction: .expense, merchant: "一田", category: .supermarket, needsReview: false),
            Case(message: "759阿信屋付款 HKD 36.50", amountMinor: 3650, direction: .expense, merchant: "759", category: .supermarket, needsReview: false),
            Case(message: "Circle K 付款 HK$18.00", amountMinor: 1800, direction: .expense, merchant: "Circle K", category: .convenience, needsReview: false),
            Case(message: "OK便利店扣賬 HK$18.00", amountMinor: 1800, direction: .expense, merchant: "OK便利店", category: .convenience, needsReview: false),
            Case(message: "Foodpanda HKD 128.00", amountMinor: 12800, direction: .expense, merchant: "Foodpanda", category: .dining, needsReview: false),
            Case(message: "轉賬 HKD 96.00，商戶：Keeta", amountMinor: 9600, direction: .expense, merchant: "Keeta", category: .dining, needsReview: false),
            Case(message: "大家樂付款成功 HKD 49.00，已享會員優惠", amountMinor: 4900, direction: .expense, merchant: "大家樂", category: .dining, needsReview: false),
        ])
    }

    // MARK: - 網購：淘寶／拼多多／HKTVmall／Amazon／Uniqlo

    func testOnlineShoppingMessages() {
        check([
            Case(message: "支付寶付款成功，商戶：淘寶，金額：人民幣 88.50", amountMinor: 8850, currencyCode: "CNY", direction: .expense, merchant: "淘寶", category: .shopping, needsReview: false),
            Case(message: "AlipayHK付款成功 HKD 199.00，商戶：淘寶", amountMinor: 19900, direction: .expense, merchant: "淘寶", category: .shopping, needsReview: false),
            Case(message: "拼多多付款成功 HKD 45.90", amountMinor: 4590, direction: .expense, merchant: "拼多多", category: .shopping, needsReview: false),
            Case(message: "HKTVmall付款成功 HKD 299.00，結餘 HKD 1,000.00", amountMinor: 29900, direction: .expense, merchant: "HKTVmall", category: .shopping, needsReview: false),
            Case(message: "Your card ending 4321 was charged USD 49.99 at AMAZON.COM", amountMinor: 4999, currencyCode: "USD", direction: .expense, merchant: "AMAZON", category: .shopping, needsReview: false, cardLast4: "4321"),
            Case(message: "UNIQLO HK 簽賬 HKD 299.00", amountMinor: 29900, direction: .expense, merchant: "Uniqlo", category: .shopping, needsReview: false),
        ])
    }

    // MARK: - 外幣同金額格式

    func testForeignCurrencyAndAmountFormats() {
        check([
            Case(message: "閣下於東京一蘭簽賬 JPY 1,850", amountMinor: 1850, currencyCode: "JPY", direction: .expense, merchant: "東京一蘭", category: .dining, needsReview: false),
            Case(message: "於深圳餐廳消費人民幣 120.00", amountMinor: 12000, currencyCode: "CNY", direction: .expense, merchant: "深圳餐廳", category: .dining, needsReview: false),
            Case(message: "Card ending 4321 charged EUR 25.50 at CAFE PARIS", amountMinor: 2550, currencyCode: "EUR", direction: .expense, merchant: "CAFE PARIS", category: .dining, needsReview: false, cardLast4: "4321"),
            Case(message: "Card ending 4321 charged GBP 18.00 at TESCO", amountMinor: 1800, currencyCode: "GBP", direction: .expense, merchant: "TESCO", category: .supermarket, needsReview: false, cardLast4: "4321"),
            Case(message: "簽賬 ¥1,200，商戶：東京商店", amountMinor: 1200, currencyCode: "JPY", direction: .expense, merchant: "東京商店", category: .other, needsReview: true),
            Case(message: "付款 88元，商戶：茶餐廳", amountMinor: 8800, direction: .expense, merchant: "茶餐廳", category: .dining, needsReview: true),
            Case(message: "簽賬 US$19.99，商戶：Netflix", amountMinor: 1999, currencyCode: "USD", direction: .expense, merchant: "Netflix", category: .subscription, needsReview: false),
            Case(message: "於百佳付款 ＄88.20", amountMinor: 8820, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "簽賬 HKD 500，商戶：豐澤", amountMinor: 50000, direction: .expense, merchant: "豐澤", category: .shopping, needsReview: false),
            Case(message: "付款 HK$12.5，商戶：港鐵", amountMinor: 1250, direction: .expense, merchant: "港鐵", category: .transport, needsReview: false),
            Case(message: "轉賬成功 HKD 1,234,567.89，收款人：陳大文", amountMinor: 123456789, direction: .transfer, merchant: "陳大文", category: .other, needsReview: false),
        ])
    }

    // MARK: - 轉賬／信用卡還款／八達通同銀包增值

    func testTransfersRepaymentsAndTopUps() {
        check([
            Case(message: "HSBC信用卡還款 HKD 5,000.00 已扣賬", amountMinor: 500000, direction: .transfer, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "AEON信用卡還款 HKD 2,300.00", amountMinor: 230000, direction: .transfer, merchant: "AEON", needsReview: true),
            Case(message: "八達通自動增值 HKD 250.00，已由信用卡扣賬", amountMinor: 25000, direction: .transfer, merchant: "八達通", category: .transport, needsReview: true),
            Case(message: "銀包\nOctopus\nHK$250.00\nMox •••• 1234", amountMinor: 25000, direction: .transfer, merchant: "八達通", category: .transport, needsReview: false, cardLast4: "1234"),
            Case(message: "OCL*OCTOPUS HKD 250.00 簽賬", amountMinor: 25000, direction: .transfer, merchant: "八達通", category: .transport, needsReview: false),
            Case(message: "支付寶增值 HKD 500.00，已由銀行戶口扣賬", amountMinor: 50000, direction: .transfer, merchant: "未知商戶", category: .other, needsReview: true),
        ])
    }

    // MARK: - 真交易帶推廣字眼／相近金額對照組

    func testRealTransactionsWithPromoWording() {
        check([
            Case(message: "已付款 HKD 160.00（原價 HKD 200.00），商戶：莎莎", amountMinor: 16000, direction: .expense, merchant: "莎莎", category: .shopping, needsReview: true),
            Case(message: "麥當勞付款成功 HKD 68.00，已享買一送一優惠", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false),
            Case(message: "閣下信用卡於百佳簽賬 HKD 100.00，現金回贈 HKD 5.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: true),
        ])
    }

    // MARK: - 推廣／OTP／純結餘：必須忽略

    func testIgnoredPromoOTPAndBalanceOnly() {
        checkIgnored([
            "Your verification code is 654321. Do not share it with anyone.",
            "保安編碼：123456，5分鐘內有效，切勿向任何人透露。",
            "中銀香港動態密碼 876543，請勿向任何人透露",
            "渣打貸款優惠：借 HKD 100,000，實際年利率低至2.5%，立即申請，借定唔借？還得到先好借！",
            "惠康買一送一：精選洗衣液 $59.90，數量有限，售完即止",
            "莎莎全場半價，精選香水 $299 起，親臨門市選購",
            "保險推廣：首年保費 HKD 1,200，迎新禮遇價值高達 HKD 500，立即登記，條款及細則適用",
            "AEON信用卡迎新獎賞高達 HKD 800，立即申請，登記參加抽獎，借定唔借？還得到先好借！",
            "HSBC: Your available balance is HKD 12,345.67",
            "閣下信用卡可用額度 HKD 20,000.00",
            "閣下於百佳消費 342.50",
            "限時優惠 $88，詳情 bit.ly/abc123，查詢：1000 取消：2000",
            " ",
        ])
    }

    // MARK: - 重複通知格式：同一筆兩個格式，金額／方向／商戶一致

    func testSameTransactionTwoFormats() {
        // Apple Pay 點卡 + 銀行簽賬 SMS 係同一筆，兩邊都要解析到同一金額。
        check([
            Case(message: "銀包\n麥當勞\nHK$68.00\nMox •••• 1234", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining),
            Case(message: "HSBC：閣下信用卡於麥當勞簽賬 HKD 68.00", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining),
            Case(message: "AlipayHK付款成功 HKD 156.30，商戶：百佳", amountMinor: 15630, direction: .expense, merchant: "百佳", category: .supermarket),
            Case(message: "中銀香港：信用卡尾號9876於百佳消費港幣156.30元", amountMinor: 15630, direction: .expense, merchant: "百佳", category: .supermarket, cardLast4: "9876"),
        ])
    }

    func testFingerprintWhitespaceAndCase() {
        XCTAssertEqual(
            BankMessageParser.fingerprint(for: "HSBC 簽賬 HKD 100.00"),
            BankMessageParser.fingerprint(for: "hsbc  簽賬\nHKD 100.00"))
        XCTAssertNotEqual(
            BankMessageParser.fingerprint(for: "HSBC 簽賬 HKD 100.00"),
            BankMessageParser.fingerprint(for: "HSBC 簽賬 HKD 100.01"))
    }

    // MARK: - 戶口推斷：更多銀行

    func testInferAccountNameMoreBanks() {
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "渣打銀行", message: "簽賬 HKD 100"), "銀行")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "DBS", message: "charged HKD 100"), "銀行")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "星展銀行", message: "簽賬 HKD 100"), "銀行")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "東亞銀行", message: "簽賬 HKD 100"), "銀行")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "ZA Bank", message: "付款 HKD 100"), "銀行")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "AEON信用卡", message: "簽賬 HKD 100"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "美國運通", message: "簽賬 HKD 100"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "PayMe", message: "付款 HKD 100"), "PayMe")
        // 八達通增值來源係信用卡，唔係八達通本身。
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "八達通", message: "增值 HKD 250"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "八達通", message: "扣賬 HK$12.50"), "八達通")
    }

    // MARK: - 輔助函數

    func testParseAmountStringMoreCurrencies() {
        XCTAssertEqual(BankMessageParser.parseAmountString("HKD -59.00")?.amountMinor, 5900)
        XCTAssertEqual(BankMessageParser.parseAmountString("-HK$68.00")?.amountMinor, 6800)
        XCTAssertEqual(BankMessageParser.parseAmountString("人民幣88.50")?.currencyCode, "CNY")
        XCTAssertEqual(BankMessageParser.parseAmountString("人民幣88.50")?.amountMinor, 8850)
        XCTAssertEqual(BankMessageParser.parseAmountString("£18.00")?.currencyCode, "GBP")
        XCTAssertEqual(BankMessageParser.parseAmountString("€25.50")?.currencyCode, "EUR")
    }

    func testOctopusAndTransferHelpers() {
        XCTAssertTrue(BankMessageParser.isOctopusTopUp(merchant: "OCL*OCTOPUS", message: "簽賬 HKD 250"))
        XCTAssertFalse(BankMessageParser.isOctopusTopUp(merchant: "麥當勞", message: "八達通付款 HKD 68"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("轉賬成功 HKD 100"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording("八達通增值 HKD 250"))
        // 淨係「轉賬」兩個字唔算強轉賬字眼（銀行通知寫法可以係付款）。
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording("轉賬 HKD 96.00，商戶：Keeta"))
    }

    func testCategoryHelpersEnglishDescriptors() {
        XCTAssertEqual(BankMessageParser.category(merchant: "WATSONS", message: ""), .shopping)
        XCTAssertEqual(BankMessageParser.category(merchant: "拼多多", message: ""), .shopping)
        XCTAssertEqual(BankMessageParser.category(merchant: "CLP POWER", message: ""), .home)
        XCTAssertEqual(BankMessageParser.category(merchant: "百老匯院線", message: ""), .entertainment)
        XCTAssertEqual(BankMessageParser.category(merchant: "APPLE.COM/BILL", message: ""), .subscription)
        XCTAssertTrue(BankMessageParser.looksLikeIncome("轉數快收款 HKD 500"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("繳費 HKD 100"))
    }
    // MARK: - Round3：轉數快 FPS（轉出／商戶付款／英文收款／電話代理）

    func testFPSRound3() {
        check([
            Case(message: "轉數快轉賬成功 HKD 300.00，收款人：陳大文", amountMinor: 30000, direction: .transfer, merchant: "陳大文", category: .other, needsReview: false),
            Case(message: "轉數快付款成功 HKD 45.00，商戶：茶餐廳", amountMinor: 4500, direction: .expense, merchant: "茶餐廳", category: .dining, needsReview: false),
            // ParserRound9 起 received from 抽到付款人；
            // 未認得嘅人名保留＋待確認，唔好自動入帳。
            Case(message: "FPS: HKD 500.00 received from CHAN TAI MAN", amountMinor: 50000, direction: .income, merchant: "CHAN TAI MAN", category: .other, needsReview: true),
            // 付款人係電話號碼：唔當商戶名，收入＋待確認。
            Case(message: "轉數快收款 HKD 200.00，付款人：9123 4567", amountMinor: 20000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
        ])
        checkIgnored([
            "轉數快登記成功，電話號碼已綁定",
        ])
    }

    // MARK: - Round3：支票（存入／付款／開出／退票）

    func testChequeRound3() {
        check([
            Case(message: "支票存入 HKD 10,000.00，結餘 HKD 25,000.00", amountMinor: 1000000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "支票付款 HKD 5,000.00，收款人：陳大文", amountMinor: 500000, direction: .expense, merchant: "陳大文", category: .other, needsReview: false),
            Case(message: "已開出支票 HKD 5,000.00，收款人：陳大文", amountMinor: 500000, direction: .expense, merchant: "陳大文", category: .other, needsReview: false),
        ])
        // 退票即係錢冇郁過，唔入帳。
        checkIgnored([
            "支票退票 HKD 5,000.00，請聯絡本行",
        ])
    }

    // MARK: - Round3：自動轉賬 autopay 賬單（成功／失敗／應繳通知）

    func testAutopayBillsRound3() {
        check([
            Case(message: "自動轉賬繳費：香港寬頻 HKD 298.00 已扣賬", amountMinor: 29800, direction: .expense, merchant: "香港寬頻", category: .home, needsReview: false),
            Case(message: "Autopay: HKD 298.00 paid to HKBN", amountMinor: 29800, direction: .expense, merchant: "HKBN", category: .home, needsReview: false),
        ])
        // 失敗同應繳都係未俾嘅錢：忽略，唔好當支出。
        checkIgnored([
            "自動轉賬失敗：中電 HKD 456.78 未能扣賬，請確保戶口有足夠結餘",
            "中電賬單：本期應繳 HKD 456.78，到期日 2026-12-20",
            "信用卡結單：本期應繳 HKD 5,000.00，到期日 2026-12-25",
        ])
    }

    // MARK: - Round3：保險保費／學費

    func testInsuranceAndTuitionRound3() {
        check([
            Case(message: "保費自動扣賬 HKD 1,250.00，商戶：宏利保險", amountMinor: 125000, direction: .expense, merchant: "宏利保險", category: .home, needsReview: false),
            // Round23 起「家居保險」入咗已知商戶表（同幼稚園／牙醫
            // 泛稱一樣）：抽到商戶＋分類家居＋付款成功，唔使待確認。
            Case(message: "家居保險年費付款成功 HKD 3,600.00", amountMinor: 360000, direction: .expense, merchant: "家居保險", category: .home, needsReview: false),
            // Round40 起保險品牌入咗已知商戶表：MANULIFE
            // 抽到商戶＋分類家居＋charged，唔使待確認。
            Case(message: "MANULIFE INSURANCE premium HKD 1,250.00 was charged", amountMinor: 125000, direction: .expense, merchant: "Manulife", category: .home, needsReview: false),
            Case(message: "學費自動扣賬 HKD 4,500.00，商戶：聖保羅學校", amountMinor: 450000, direction: .expense, merchant: "聖保羅學校", category: .education, needsReview: false),
            Case(message: "補習社付款 HKD 1,800.00，商戶：英皇教育", amountMinor: 180000, direction: .expense, merchant: "英皇教育", category: .education, needsReview: false),
            Case(message: "幼稚園學費付款成功 HKD 3,200.00", amountMinor: 320000, direction: .expense, merchant: "幼稚園", category: .education, needsReview: false),
        ])
    }

    // MARK: - Round3：醫療／牙醫

    func testMedicalDentalRound3() {
        check([
            Case(message: "於康健牙科診所付款 HKD 1,200.00", amountMinor: 120000, direction: .expense, merchant: "康健牙科診所", category: .medical, needsReview: false),
            Case(message: "醫院繳費 HKD 200.00，商戶：威爾斯親王醫院", amountMinor: 20000, direction: .expense, merchant: "威爾斯親王醫院", category: .medical, needsReview: false),
            Case(message: "DENTAL CLINIC charged HKD 900.00", amountMinor: 90000, direction: .expense, merchant: "未知商戶", category: .medical, needsReview: true),
            Case(message: "中醫診所付款 HKD 350.00，商戶：仁濟中醫", amountMinor: 35000, direction: .expense, merchant: "仁濟中醫", category: .medical, needsReview: false),
            Case(message: "牙醫付款 HKD 800.00", amountMinor: 80000, direction: .expense, merchant: "牙醫", category: .medical, needsReview: false),
        ])
    }

    // MARK: - Round3：旅行外幣 JPY／KRW／THB（KRW 零小數位、雙幣約額；Round54 酒店分類由其他改娛樂）

    func testTravelForeignCurrencyRound3() {
        check([
            Case(message: "於東京酒店簽賬 JPY 28,500", amountMinor: 28500, currencyCode: "JPY", direction: .expense, merchant: "東京酒店", category: .entertainment, needsReview: false),
            Case(message: "於首爾餐廳簽賬 KRW 45,000", amountMinor: 45000, currencyCode: "KRW", direction: .expense, merchant: "首爾餐廳", category: .dining, needsReview: false),
            Case(message: "韓元 15,000 付款，商戶：首爾便利店", amountMinor: 15000, currencyCode: "KRW", direction: .expense, merchant: "首爾便利店", category: .convenience, needsReview: false),
            Case(message: "簽賬 ₩32,000，商戶：明洞商店", amountMinor: 32000, currencyCode: "KRW", direction: .expense, merchant: "明洞商店", category: .other, needsReview: false),
            Case(message: "於曼谷餐廳簽賬 THB 850.00", amountMinor: 85000, currencyCode: "THB", direction: .expense, merchant: "曼谷餐廳", category: .dining, needsReview: false),
            Case(message: "泰銖 1,200.00 付款，商戶：曼谷酒店", amountMinor: 120000, currencyCode: "THB", direction: .expense, merchant: "曼谷酒店", category: .entertainment, needsReview: false),
            Case(message: "簽賬 ฿450.00，商戶：曼谷按摩", amountMinor: 45000, currencyCode: "THB", direction: .expense, merchant: "曼谷按摩", category: .other, needsReview: false),
            Case(message: "酒店退款 JPY 5,000，商戶：東京酒店", amountMinor: 5000, currencyCode: "JPY", direction: .income, merchant: "東京酒店", category: .entertainment, needsReview: false),
            // 雙幣 SMS：「（約 HKD …）」係換算額，唔好搶原幣金額。
            Case(message: "簽賬 KRW 45,000（約 HKD 250.00），商戶：首爾餐廳", amountMinor: 45000, currencyCode: "KRW", direction: .expense, merchant: "首爾餐廳", category: .dining, needsReview: false),
            Case(message: "簽賬 JPY 10,000（約 HKD 520.00），商戶：東京商店", amountMinor: 10000, currencyCode: "JPY", direction: .expense, merchant: "東京商店", category: .other, needsReview: false),
        ])
        XCTAssertEqual(BankMessageParser.parseAmountString("KRW 45,000")?.amountMinor, 45000)
        XCTAssertEqual(BankMessageParser.parseAmountString("KRW 45,000")?.currencyCode, "KRW")
        XCTAssertEqual(BankMessageParser.parseAmountString("泰銖850.00")?.amountMinor, 85000)
        XCTAssertEqual(BankMessageParser.parseAmountString("泰銖850.00")?.currencyCode, "THB")
    }

    // MARK: - Round3：部分退款／現金回贈入賬／積分兌換

    func testPartialRefundCashbackPointsRound3() {
        check([
            // 原交易金額唔好同退款額爭，唔使待確認。
            Case(message: "部分退款 HKD 30.00，商戶：百佳，原交易 HKD 100.00", amountMinor: 3000, direction: .income, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "AlipayHK部分退款成功 HK$25.50，商戶：淘寶", amountMinor: 2550, direction: .income, merchant: "淘寶", category: .shopping, needsReview: false),
            Case(message: "信用卡現金回贈 HKD 88.00 已入賬", amountMinor: 8800, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "積分兌換現金回贈 HKD 50.00 已入賬", amountMinor: 5000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            // 淨係兌換、冇入賬字眼：方向唔肯定，轉賬＋待確認俾用戶揀。
            Case(message: "以積分兌換 HKD 100.00 機票", amountMinor: 10000, direction: .transfer, merchant: "機票", category: .other, needsReview: true),
        ])
    }

    // MARK: - Round3：強積金供款／稅局繳稅／差餉／管理費

    func testMPFTaxRatesManagementFeeRound3() {
        check([
            Case(message: "強積金供款 HKD 1,500.00 已扣賬，商戶：宏利強積金", amountMinor: 150000, direction: .expense, merchant: "宏利強積金", category: .other, needsReview: false),
            Case(message: "強積金供款入賬 HKD 1,500.00", amountMinor: 150000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "稅務局繳稅 HKD 8,200.00 已扣賬", amountMinor: 820000, direction: .expense, merchant: "稅務局", category: .other, needsReview: false),
            Case(message: "繳稅成功 HKD 8,200.00，商戶：稅務局", amountMinor: 820000, direction: .expense, merchant: "稅務局", category: .other, needsReview: false),
            Case(message: "退稅 HKD 1,200.00 已入賬", amountMinor: 120000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
            Case(message: "差餉繳費成功 HKD 1,234.00，商戶：差餉物業估價署", amountMinor: 123400, direction: .expense, merchant: "差餉物業估價署", category: .home, needsReview: false),
            Case(message: "自動轉賬繳付差餉 HKD 987.00", amountMinor: 98700, direction: .expense, merchant: "差餉", category: .home, needsReview: false),
            Case(message: "管理費自動轉賬扣賬 HKD 2,100.00，商戶：啟勝管理", amountMinor: 210000, direction: .expense, merchant: "啟勝管理", category: .home, needsReview: false),
            // paid to 抽到管理公司名；未認得商戶保留＋
            // 待確認（已知商戶 paid to HKBN 唔使核對）。
            Case(message: "Management fee autopay HKD 1,850.00 paid to CITYBASE", amountMinor: 185000, direction: .expense, merchant: "CITYBASE", category: .home, needsReview: true),
        ])
    }

    // MARK: - Round3：停車場／隧道費

    func testParkingAndTunnelRound3() {
        check([
            Case(message: "於IFC停車場付款 HKD 96.00", amountMinor: 9600, direction: .expense, merchant: "IFC停車場", category: .transport, needsReview: false),
            Case(message: "停車場月租自動扣賬 HKD 3,200.00，商戶：領展停車場", amountMinor: 320000, direction: .expense, merchant: "領展停車場", category: .transport, needsReview: false),
            Case(message: "易通行隧道費扣賬 HKD 25.00，商戶：西區海底隧道", amountMinor: 2500, direction: .expense, merchant: "西區海底隧道", category: .transport, needsReview: false),
            Case(message: "HKeToll: HKD 30.00 was charged for tunnel toll", amountMinor: 3000, direction: .expense, merchant: "未知商戶", category: .transport, needsReview: true),
            Case(message: "WILSON PARKING HKD 45.00 charged", amountMinor: 4500, direction: .expense, merchant: "未知商戶", category: .transport, needsReview: true),
        ])
    }

    // MARK: - Round3：街市／茶餐廳現金訊息格式

    func testWetMarketChaChaanCashRound3() {
        check([
            // 用戶自己打嘅現金短訊：已知商戶類別＋金額，唔使待確認。
            Case(message: "街市買餸 $86", amountMinor: 8600, direction: .expense, merchant: "街市", category: .supermarket, needsReview: false),
            Case(message: "茶餐廳午餐 $58 現金", amountMinor: 5800, direction: .expense, merchant: "茶餐廳", category: .dining, needsReview: false),
            Case(message: "現金付款 HKD 120.00，商戶：街市菜檔", amountMinor: 12000, direction: .expense, merchant: "街市菜檔", category: .supermarket, needsReview: false),
            Case(message: "轉數快付款 HKD 52.00，收款人：金華茶餐廳", amountMinor: 5200, direction: .expense, merchant: "金華茶餐廳", category: .dining, needsReview: false),
        ])
    }
    // MARK: - Round4 adversarial：金額逗號／零／負數／超大／畸形／全形

    func testAdversarialAmountsRound4() {
        check([
            Case(message: "閣下於豐澤簽賬 HKD 12,345，結餘 HKD 50,000.00", amountMinor: 1234500, direction: .expense, merchant: "豐澤", category: .shopping, needsReview: false),
            Case(message: "閣下於豐澤簽賬 HKD 9,999,999.99", amountMinor: 999999999, direction: .expense, merchant: "豐澤", category: .shopping, needsReview: false),
            Case(message: "付款 HKD 0.01，商戶：港鐵", amountMinor: 1, direction: .expense, merchant: "港鐵", category: .transport, needsReview: false),
            // Unicode minus（U+2212）同負號喺貨幣前面，金額照取絕對值。
            Case(message: "退款 HKD \u{2212}59.00，商戶：莎莎", amountMinor: 5900, direction: .income, merchant: "莎莎", category: .shopping, needsReview: false),
            Case(message: "退款成功 -HKD 68.00，商戶：麥當勞", amountMinor: 6800, direction: .income, merchant: "麥當勞", category: .dining, needsReview: false),
            // 全形英數字／冒號／小數點正規化後照常解析。
            Case(message: "ＨＳＢＣ：閣下於百佳簽賬 ＨＫＤ ３４２．５０", amountMinor: 34250, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
        ])
        checkIgnored([
            // 零金額唔入帳；零交易＋結餘唔可以拎結餘頂替入帳。
            "閣下於百佳簽賬 HKD 0.00",
            "閣下於百佳簽賬 HKD 0.00，結餘 HKD 100.00",
            // 超大金額拒絕；超大交易＋結餘同樣唔拎結餘頂替。
            "閣下於豐澤簽賬 HKD 999,999,999,999.99",
            "閣下於豐澤簽賬 HKD 999,999,999,999.99，結餘 HKD 100.00",
            // 畸形千分位／三位小數唔好截斷誤讀做細金額。
            "閣下於百佳簽賬 HKD 1,23.45",
            "閣下於百佳簽賬 1,23港元",
            "閣下於百佳簽賬 HKD 100.123",
        ])
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 1,23"))
        // 畸形千分位一律成個拒絕，唔截段誤讀做 123／23 等金額。
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 12,34"))
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 1,2345"))
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 12,34,567"))
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 1,23.45"))
        XCTAssertNil(BankMessageParser.parseAmountString("1,23"))
        // 合法千分位／冇逗號金額唔受影響。
        XCTAssertEqual(BankMessageParser.parseAmountString("HKD 1,234")?.amountMinor, 123400)
        XCTAssertEqual(BankMessageParser.parseAmountString("HKD 12,345.67")?.amountMinor, 1234567)
        XCTAssertEqual(BankMessageParser.parseAmountString("HKD 1234.50")?.amountMinor, 123450)
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 100.123"))
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 999,999,999,999.99"))
        XCTAssertEqual(BankMessageParser.parseAmountString("ＨＫＤ ６８．００")?.amountMinor, 6800)
        XCTAssertEqual(BankMessageParser.parseAmountString("HKD 0.01")?.amountMinor, 1)
    }

    // MARK: - Round4 adversarial：日期舊／未來／到期日／未來扣賬

    func testAdversarialDatesRound4() {
        check([
            // 日期本身唔解析：舊日期／未來日期嘅已完成交易照常入帳。
            Case(message: "2020-01-01 閣下於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "2027-12-31 閣下於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "12月12日於麥當勞付款 HKD 68.00", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false),
            // 「信用卡將於…到期」唔係未來扣賬，唔誤殺同一訊息嘅真簽賬。
            Case(message: "閣下信用卡將於2027年12月到期，於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "信用卡有效期至 12/28，閣下於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
        ])
        // 到期日 12/28 唔係卡尾號。
        if case .transaction(let parsed) = BankMessageParser.parse("信用卡有效期至 12/28，閣下於百佳簽賬 HKD 100.00") {
            XCTAssertNil(parsed.cardLast4)
        } else {
            XCTFail("到期日訊息應該照常解析")
        }
        checkIgnored([
            // 未來扣賬通知：錢未扣，唔入帳。
            "中電將於2027-01-01扣賬 HKD 456.78",
            "預定扣賬：香港寬頻 HKD 298.00，日期2027-01-01",
            "Autopay: HKD 298.00 will be debited on 2027-01-01",
        ])
    }

    // MARK: - Round4 adversarial：中英混雜／emoji／換行／tab

    func testMixedLanguageEmojiLineBreaksRound4() {
        check([
            Case(message: "HSBC Alert: 閣下 card ending 4321 charged HKD 88.00 at 惠康", amountMinor: 8800, direction: .expense, merchant: "惠康", category: .supermarket, needsReview: false, cardLast4: "4321"),
            Case(message: "Mox: You spent HKD 62.00 at 譚仔雲南米線", amountMinor: 6200, direction: .expense, merchant: "譚仔", category: .dining, needsReview: false),
            Case(message: "付款成功 Payment successful\n商戶 Merchant: 麥當勞 McDonald's, 金額 Amount: HKD 68.00", amountMinor: 6800, direction: .expense, category: .dining, needsReview: false),
            // Emoji 夾喺貨幣同金額之間、商戶前後，唔好斷金額／商戶。
            Case(message: "🍔麥當勞付款成功 HKD💰68.00🎉", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false),
            Case(message: "付款成功\n商戶：🍔麥當勞\n金額：HKD 68.00", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false),
            // CRLF＋商戶／金額分行。
            Case(message: "付款成功\r\n商戶：\r\n百佳\r\n金額：\r\nHKD\r\n156.30", amountMinor: 15630, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "閣下於惠康\t付款\tHKD\t88.20", amountMinor: 8820, direction: .expense, merchant: "惠康", category: .supermarket, needsReview: false),
            // 錢包標題帶 emoji＋未知商戶：照樣認到錢包通知方向。
            Case(message: "📱銀包\nABC商店\nHK$68.00\nMox •••• 1234", amountMinor: 6800, direction: .expense, merchant: "ABC商店", category: .other, needsReview: false, cardLast4: "1234"),
            Case(message: "\n\n銀包\n\n麥當勞\n\nHK$68.00\n\nMox •••• 1234", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false, cardLast4: "1234"),
        ])
    }

    // MARK: - Round4 adversarial：卡尾號格式變化

    func testCardTailVariationsRound4() {
        check([
            Case(message: "閣下信用卡尾四位4321於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false, cardLast4: "4321"),
            Case(message: "Card last 4 digits: 4321 charged HKD 88.00 at WATSONS", amountMinor: 8800, direction: .expense, merchant: "WATSONS", category: .shopping, needsReview: false, cardLast4: "4321"),
            Case(message: "閣下信用卡 xxxx-xxxx-xxxx-4321 於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false, cardLast4: "4321"),
            Case(message: "閣下信用卡 **** **** **** 4321 於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false, cardLast4: "4321"),
            Case(message: "卡號：4321，閣下於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false, cardLast4: "4321"),
        ])
        // 「Card HKD 1234」嘅 1234 係金額，唔係卡尾號。
        if case .transaction(let parsed) = BankMessageParser.parse("Card charged HKD 1234 at WATSONS") {
            XCTAssertEqual(parsed.amountMinor, 123400)
            XCTAssertNil(parsed.cardLast4)
        } else {
            XCTFail("Card charged 訊息應該照常解析")
        }
        XCTAssertEqual(BankMessageParser.cardLast4(fromCardText: "尾四位 4321"), "4321")
        XCTAssertEqual(BankMessageParser.cardLast4(fromCardText: "xxxx-4321"), "4321")
    }

    // MARK: - Round4 adversarial：結餘＋交易金額／可用信用額

    func testBalanceAndAvailableCreditRound4() {
        check([
            // 結餘喺前、交易喺後：揀交易金額，唔使待確認。
            Case(message: "結餘 HKD 12,345.67，閣下於百佳簽賬 HKD 342.50", amountMinor: 34250, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            Case(message: "Available credit HKD 20,000.00. Card ending 4321 charged HKD 88.00 at WATSONS", amountMinor: 8800, direction: .expense, merchant: "WATSONS", category: .shopping, needsReview: false, cardLast4: "4321"),
            Case(message: "可用信用額 HKD 20,000.00，閣下於百佳簽賬 HKD 342.50", amountMinor: 34250, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            // 結餘＋可用額度兩個都喺後面，照揀交易金額。
            Case(message: "閣下於百佳簽賬 HKD 342.50，結餘 HKD 12,345.67，可用額度 HKD 20,000.00", amountMinor: 34250, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            // 交易金額同結餘同額，唔算相近金額爭議。
            Case(message: "閣下於百佳簽賬 HKD 100.00，結餘 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
            // 負結餘＋交易：揀交易金額，唔揀結餘絕對值。
            Case(message: "結餘 HKD -500.00，閣下於百佳簽賬 HKD 100.00", amountMinor: 10000, direction: .expense, merchant: "百佳", category: .supermarket, needsReview: false),
        ])
        checkIgnored([
            // 純可用額／結欠通知，冇交易，唔入帳。
            "閣下信用卡可用信用額 HKD 20,000.00",
            "Available credit: HKD 20,000.00 on card ending 4321",
            "信用額度 HKD 50,000.00，可用額度 HKD 20,000.00",
            "閣下信用卡結欠 HKD 5,000.00",
            "Outstanding balance HKD 5,000.00",
        ])
    }

    // MARK: - Round4 adversarial：最低還款／結單備妥

    func testMinimumPaymentAndStatementRound4() {
        checkIgnored([
            "信用卡結單：最低還款額 HKD 500.00，到期日2027-01-01",
            "最低付款額 HKD 250.00，請於到期日前繳付",
            "Minimum payment due: HKD 250.00 by 2027-01-01",
            "Your statement is ready. Total amount due HKD 5,000.00. Minimum payment due HKD 250.00.",
            "結單已備妥，本期簽賬總額 HKD 5,000.00",
            "電子結單已發出：結餘 HKD 5,000.00",
            "Statement ready: HKD 5,000.00 due on 2027-01-01",
        ])
        check([
            // 真還款完成＋順帶提最低還款額：揀還款金額，轉賬＋待確認。
            Case(message: "信用卡還款成功 HKD 5,000.00，最低還款額 HKD 500.00", amountMinor: 500000, direction: .transfer, merchant: "未知商戶", category: .other, needsReview: true),
            // 結單訊息入面有明確已付款：照常解析付款金額。
            Case(message: "結單已備妥，閣下已付款 HKD 5,000.00", amountMinor: 500000, direction: .expense, merchant: "未知商戶", category: .other, needsReview: true),
        ])
    }

    // MARK: - Round4 adversarial：OTP 帶金額樣數字

    func testOTPAmountLikeRound4() {
        checkIgnored([
            "驗證碼：123456，金額 HKD 500.00，切勿向任何人透露",
            "驗證碼 123456，你正在付款 HKD 500.00，商戶：百佳",
            "Your OTP is 654321 to authorize payment of HKD 1,200.00. Do not share it.",
            "保安編碼 500000，用於確認付款 HKD 500.00",
            "Your verification code is 500000.",
        ])
    }

    // MARK: - Round4 adversarial：釣魚／詐騙 vs 真銀行提示

    func testScamPhishingRound4() {
        checkIgnored([
            "【HSBC】你的戶口已被凍結，立即點擊連結驗證身份，否則扣款 HKD 500.00",
            "你有一筆退款 HKD 500.00 待領取，點擊連結領取",
            "HSBC: Your account has been suspended. Verify your account via the link to avoid a charge of HKD 500.00.",
            "銀行通知：信用卡被盜用消費 HKD 9,999.00，請點擊以下連結確認交易 http://example.invalid",
            "你的戶口已被停用，請重新登入連結 http://example.invalid，結餘 HKD 5,000.00",
        ])
        check([
            // 真銀行盜用提示（致電、冇點擊連結）照常入帳俾用戶核對。
            Case(message: "HSBC: Card ending 4321 charged HKD 999.00 at UNKNOWNSTORE. If this was not you, call 2233 3000.", amountMinor: 99900, direction: .expense, merchant: "UNKNOWNSTORE", category: .other, needsReview: false, cardLast4: "4321"),
            // 真收據有明確完成字眼，就算提點擊連結睇詳情都照常入帳。
            Case(message: "付款成功 HKD 68.00，商戶：麥當勞，詳情點擊連結查看", amountMinor: 6800, direction: .expense, merchant: "麥當勞", category: .dining, needsReview: false),
        ])
    }
}
