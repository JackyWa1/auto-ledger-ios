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
/// - AUD／NT$／KRW／THB 等外幣未支援：冇貨幣標記會被忽略，
///   「A$45」會誤讀做港幣；加幣種要連匯率表同 KRW 零小數位一齊做。
/// - 淘寶／拼多多「¥88」按現行設計當 JPY＋待確認，唔會按商戶推斷 CNY。
/// - 信用卡結單到期／結欠通知、櫃員機提款未有專門方向處理。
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
            Case(message: "花紅 HKD 10,000.00 已入賬", amountMinor: 1000000, direction: .income, merchant: "未知商戶", category: .other, needsReview: true),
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
            Case(message: "水務署繳費 HKD 145.20 已扣賬", amountMinor: 14520, direction: .expense, merchant: "水務", category: .home, needsReview: false),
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
            Case(message: "OK便利店扣賬 HK$18.00", amountMinor: 1800, direction: .expense, merchant: "便利店", category: .convenience, needsReview: false),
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
}

