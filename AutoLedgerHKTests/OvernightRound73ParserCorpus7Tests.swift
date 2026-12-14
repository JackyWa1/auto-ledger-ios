import XCTest
@testable import AutoLedgerHK

/// Overnight round73 parser corpus7（本地，未 push）：飲食零售日常／
/// 美容健身娛樂遊戲／跨境匯款外幣海外簽賬／小生意專業服務／
/// 儲值會籍禮品卡共 180 條合成訊息喺 Linux 用真 parser compile
/// 跑過（harness 見 hidden_files/r73-harness）。修咗：菜單價目／
/// 訂座提醒人均消費／排隊叫號預計消費／門票即將開售票價／匯款
/// 申請待審批／客戶承諾付款未收到／套票剩餘堂數價值／課堂預約
/// 到場時付款當交易入帳，訂座按金健身月費已扣除夾下月將扣除、
/// 儲值卡充值成功夾積分到期俾守衛吞走；供應商貨款會計服務費
/// 印刷費版權授權費轉賬當自己轉賬、員工薪金發放至員工當收入、
/// 客戶退款退回客戶戶口當收入、轉贈儲值額俾朋友當轉賬、儲值卡
/// 充值當商戶支出、銀行本票購買當支出、自己外幣戶口存入由港幣
/// 戶口轉入當收入、匯款已成功匯出夾預計到賬當收入、匯款處理中
/// 已從戶口扣除被忽略兼方向錯；海外簽賬港幣結算揀錯外幣原額。
/// ATM 提款／現金提取跟 round30 BK16 設計鎖定當支出。
final class OvernightRound73ParserCorpus7Tests: XCTestCase {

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


    func testDiningRetail() {
        assertCase("茶餐廳消費 HKD 58.00 已透過八達通付款成功", .expense, "HKD", 5800) // FD01
        assertCase("譚仔三哥：付款成功 HKD 72.00，商戶：譚仔三哥米線", .expense, "HKD", 7200) // FD02
        assertCase("foodpanda 訂單已付款 HKD 186.50，餐廳：大快活", .expense, "HKD", 18650) // FD03
        assertCase("Deliveroo：你的訂單 HKD 243.00 已付款成功，食物準備中", .expense, "HKD", 24300) // FD04
        assertCase("Keeta 外賣訂單付款成功 HKD 128.80", .expense, "HKD", 12880) // FD05
        assertCase("惠康超級市場消費 HKD 342.60 已扣賬", .expense, "HKD", 34260) // FD06
        assertCase("百佳網上超市訂單已付款 HKD 518.00，送貨日期：明日", .expense, "HKD", 51800) // FD07
        assertCase("HKTVmall 訂單付款成功 HKD 689.00，訂單編號 H123456", .expense, "HKD", 68900) // FD08
        assertCase("街市買餸 PayMe 付款 HKD 150.00 已成功俾陳記菜檔", .expense, "HKD", 15000) // FD09
        assertCase("7-Eleven 消費 HKD 45.50 已付款成功", .expense, "HKD", 4550) // FD10
        assertCase("Circle K 便利店消費 HKD 32.00 已透過 AlipayHK 付款", .expense, "HKD", 3200) // FD11
        assertCase("星巴克咖啡 HKD 48.00 已扣賬，商戶：STARBUCKS", .expense, "HKD", 4800) // FD12
        assertCase("太平洋咖啡消費 HKD 42.00 付款成功", .expense, "HKD", 4200) // FD13
        assertCase("美心西餅消費 HKD 96.00 已付款成功", .expense, "HKD", 9600) // FD14
        assertCase("訂座按金 HKD 400.00 已扣除，餐廳：海景軒，訂座日期：星期六", .expense, "HKD", 40000) // FD15
        assertCase("預訂生日蛋糕訂金 HKD 200.00 已付款成功", .expense, "HKD", 20000) // FD16
        assertCase("生日蛋糕尾款 HKD 380.00 已扣賬，取餅時已付清", .expense, "HKD", 38000) // FD17
        assertCase("團購券已購買 HKD 298.00，火鍋二人餐，券號 G8821", .expense, "HKD", 29800) // FD18
        assertCase("餐廳退款 HKD 186.50 已退回你的信用卡，訂單已取消", .income, "HKD", 18650) // FD19
        assertCase("外賣訂單取消，退款 HKD 128.80 已退回你的戶口", .income, "HKD", 12880) // FD20
        assertCase("屈臣氏消費 HKD 215.00 已付款成功", .expense, "HKD", 21500) // FD21
        assertCase("萬寧消費 HKD 168.50 已扣賬", .expense, "HKD", 16850) // FD22
        assertCase("SaSa 化妝品消費 HKD 459.00 付款成功", .expense, "HKD", 45900) // FD23
        assertCase("UNIQLO 服裝消費 HKD 399.00 已扣賬", .expense, "HKD", 39900) // FD24
        assertCase("波鞋消費 HKD 899.00 已付款成功，商戶：NIKE 香港", .expense, "HKD", 89900) // FD25
        assertCase("眼鏡店配鏡 HKD 1,280.00 已付款成功，商戶：亮視點", .expense, "HKD", 128000) // FD26
        assertCase("誠品書店消費 HKD 246.00 已扣賬", .expense, "HKD", 24600) // FD27
        assertCase("文具店消費 HKD 87.50 付款成功", .expense, "HKD", 8750) // FD28
        assertCase("花店訂花 HKD 680.00 已付款成功，送貨日期：母親節", .expense, "HKD", 68000) // FD29
        assertCase("玩具反斗城消費 HKD 329.00 已扣賬", .expense, "HKD", 32900) // FD30
        assertCase("豐澤電器消費 HKD 2,499.00 已付款成功，商戶：FORTRESS", .expense, "HKD", 249900) // FD31
        assertCase("IKEA 家品消費 HKD 1,156.00 已扣賬", .expense, "HKD", 115600) // FD32
        assertCase("MUJI 無印良品消費 HKD 274.00 付款成功", .expense, "HKD", 27400) // FD33
        assertCase("Decathlon 運動用品消費 HKD 449.00 已付款成功", .expense, "HKD", 44900) // FD34
        assertCase("嬰兒用品消費 HKD 562.00 已扣賬，商戶：荷花親子", .expense, "HKD", 56200) // FD35
    }

    func testBeautyFitnessEntertainment() {
        assertCase("髮型屋剪髮 HKD 280.00 已付款成功", .expense, "HKD", 28000) // BE01
        assertCase("染髮護理 HKD 880.00 已扣賬，商戶：Hair Salon", .expense, "HKD", 88000) // BE02
        assertCase("美甲服務 HKD 350.00 付款成功", .expense, "HKD", 35000) // BE03
        assertCase("美容院 facial 套票 HKD 3,880.00 已付款成功，共 10 次", .expense, "HKD", 388000) // BE04
        assertCase("按摩店消費 HKD 420.00 已扣賬", .expense, "HKD", 42000) // BE05
        assertCase("健身中心月費 HKD 699.00 已透過自動轉賬扣除", .expense, "HKD", 69900) // BE06
        assertCase("健身會籍年費 HKD 7,188.00 已扣賬", .expense, "HKD", 718800) // BE07
        assertCase("健身入會費 HKD 500.00 已付款成功", .expense, "HKD", 50000) // BE08
        assertCase("私人教練課堂費 HKD 6,000.00 已付款成功，共 10 堂", .expense, "HKD", 600000) // BE09
        assertCase("瑜伽課程月費 HKD 880.00 已自動轉賬扣除", .expense, "HKD", 88000) // BE10
        assertCase("普拉提課堂 HKD 450.00 付款成功", .expense, "HKD", 45000) // BE11
        assertCase("游泳池月票 HKD 300.00 已付款成功", .expense, "HKD", 30000) // BE12
        assertCase("羽毛球場租 HKD 120.00 已扣賬，康文署場地", .expense, "HKD", 12000) // BE13
        assertCase("網球場租 HKD 164.00 付款成功", .expense, "HKD", 16400) // BE14
        assertCase("高爾夫球練習場消費 HKD 260.00 已扣賬", .expense, "HKD", 26000) // BE15
        assertCase("保齡球館消費 HKD 180.00 已付款成功", .expense, "HKD", 18000) // BE16
        assertCase("KTV 唱歌消費 HKD 388.00 已扣賬", .expense, "HKD", 38800) // BE17
        assertCase("電影票 HKD 240.00 已付款成功，商戶：英皇戲院", .expense, "HKD", 24000) // BE18
        assertCase("演唱會門票 HKD 1,960.00 已扣賬，演出：紅館", .expense, "HKD", 196000) // BE19
        assertCase("話劇門票 HKD 760.00 付款成功", .expense, "HKD", 76000) // BE20
        assertCase("主題公園年票 HKD 1,399.00 已付款成功，商戶：海洋公園", .expense, "HKD", 139900) // BE21
        assertCase("博物館門票 HKD 60.00 已扣賬", .expense, "HKD", 6000) // BE22
        assertCase("展覽門票 HKD 180.00 付款成功，商戶：M+ 博物館", .expense, "HKD", 18000) // BE23
        assertCase("密室逃脫遊戲 HKD 1,080.00 已付款成功，共 4 人", .expense, "HKD", 108000) // BE24
        assertCase("桌遊 cafe 消費 HKD 320.00 已扣賬", .expense, "HKD", 32000) // BE25
        assertCase("Steam 遊戲購買 USD 29.99 已扣賬", .expense, "USD", 2999) // BE26
        assertCase("Nintendo eShop 購買遊戲 JPY 6,578 已扣賬", .expense, "JPY", 6578) // BE27
        assertCase("PlayStation Store 購買 HKD 468.00 已付款成功", .expense, "HKD", 46800) // BE28
        assertCase("App Store 內購 HKD 78.00 已扣賬，app：貓島大冒險", .expense, "HKD", 7800) // BE29
        assertCase("手遊課金 HKD 388.00 已付款成功，遊戲：星際戰線", .expense, "HKD", 38800) // BE30
        assertCase("扭蛋機消費 HKD 60.00 已透過八達通付款", .expense, "HKD", 6000) // BE31
        assertCase("盲盒購買 HKD 99.00 付款成功，商戶：POP MART", .expense, "HKD", 9900) // BE32
        assertCase("健身課程取消，退款 HKD 450.00 已退回你的戶口", .income, "HKD", 45000) // BE33
        assertCase("演唱會取消，門票退款 HKD 1,960.00 已退回信用卡", .income, "HKD", 196000) // BE34
        assertCase("劇本殺遊戲 HKD 1,200.00 已付款成功，共 6 人", .expense, "HKD", 120000) // BE35
    }

    func testRemittanceFX() {
        assertCase("Wise 匯款 HKD 15,000.00 已成功匯出至英國戶口", .transfer, "HKD", 1500000) // FX01
        assertCase("電匯手續費 HKD 180.00 已扣除，匯款至澳洲", .expense, "HKD", 18000) // FX02
        assertCase("收到海外匯款 USD 2,000.00 已入賬，匯款人：John Chan", .income, "USD", 200000) // FX03
        assertCase("收到匯款 EUR 1,500.00 已存入你的外幣戶口", .income, "EUR", 150000) // FX04
        assertCase("找換店兌換：已兌換 JPY 100,000，扣除 HKD 5,200.00", .transfer, "HKD", 520000) // FX05
        assertCase("外幣兌換：賣出 USD 500.00，存入 HKD 3,890.00 至你的戶口", .transfer, "HKD", 389000) // FX06
        assertCase("海外 ATM 提款 JPY 30,000 已從你的戶口扣除", .expense, "JPY", 30000) // FX07
        assertCase("海外 ATM 手續費 HKD 50.00 已扣除", .expense, "HKD", 5000) // FX08
        assertCase("HSBC 信用卡海外簽賬 KRW 85,000，商戶：首爾便利店", .expense, "KRW", 85000) // FX09
        assertCase("信用卡簽賬 THB 2,450.00，商戶：曼谷餐廳", .expense, "THB", 245000) // FX10
        assertCase("信用卡簽賬 TWD 3,680.00，商戶：台北夜市", .expense, "TWD", 368000) // FX11
        assertCase("信用卡簽賬 EUR 128.50，商戶：巴黎百貨公司", .expense, "EUR", 12850) // FX12
        assertCase("信用卡簽賬 GBP 86.20，商戶：倫敦書店", .expense, "GBP", 8620) // FX13
        assertCase("信用卡簽賬 AUD 215.00，商戶：悉尼超市", .expense, "AUD", 21500) // FX14
        assertCase("信用卡簽賬 SGD 96.80，商戶：新加坡食閣", .expense, "SGD", 9680) // FX15
        assertCase("信用卡簽賬 MYR 189.00，商戶：吉隆坡商場", .expense, "MYR", 18900) // FX16
        assertCase("信用卡簽賬 VND 850,000，商戶：胡志明市餐廳", .expense, "VND", 850000) // FX17
        assertCase("外幣簽賬手續費 HKD 23.40 已扣除", .expense, "HKD", 2340) // FX18
        assertCase("退稅退款 EUR 42.60 已退回你的信用卡，商戶：Global Blue", .income, "EUR", 4260) // FX19
        assertCase("海外商戶退款 JPY 12,800 已退回你的信用卡，商戶：東京酒店", .income, "JPY", 12800) // FX20
        assertCase("匯款失敗，款項 HKD 15,000.00 已退回你的戶口", .income, "HKD", 1500000) // FX21
        assertCase("匯款處理中，款項 HKD 20,000.00 已從你的戶口扣除，預計 2 個工作天到賬", .transfer, "HKD", 2000000) // FX22
        assertCase("外幣戶口利息 USD 18.42 已入賬", .income, "USD", 1842) // FX23
        assertCase("人民幣戶口存入 CNY 10,000.00 已完成，由港幣戶口轉入", .transfer, "CNY", 1000000) // FX24
        assertCase("跨境匯款至內地 CNY 5,000.00 已成功匯出", .transfer, "CNY", 500000) // FX25
        assertCase("收到內地匯款 CNY 8,000.00 已入賬", .income, "CNY", 800000) // FX26
        assertCase("Western Union 匯款 HKD 8,000.00 已成功匯出，手續費 HKD 95.00", .transfer, "HKD", 800000) // FX27
        assertCase("匯款手續費 HKD 95.00 已扣除，Western Union 交易", .expense, "HKD", 9500) // FX28
        assertCase("銀行本票購買 HKD 30,000.00 已從你的戶口扣除", .transfer, "HKD", 3000000) // FX29
        assertCase("外幣現金提取 USD 500.00 已完成，由外幣戶口扣除", .expense, "USD", 50000) // FX30
        assertCase("信用卡簽賬 JPY 45,800，商戶：大阪藥妝店，已選擇港幣結算 HKD 2,410.60", .expense, "HKD", 241060) // FX31
        assertCase("海外簽賬回贈 HKD 128.00 已存入你的信用卡戶口", .income, "HKD", 12800) // FX32
        assertCase("匯款至加拿大 CAD 3,000.00 已成功匯出", .transfer, "CAD", 300000) // FX33
        assertCase("收到加拿大匯款 CAD 2,500.00 已入賬", .income, "CAD", 250000) // FX34
        assertCase("找換店買入歐元：已兌換 EUR 800.00，扣除 HKD 6,760.00", .transfer, "HKD", 676000) // FX35
    }

    func testSmallBusiness() {
        assertCase("客戶發票收款 HKD 28,000.00 已入賬，發票編號 INV-2026-088", .income, "HKD", 2800000) // BZ01
        assertCase("POS 結算款項 HKD 12,450.60 已存入你的商戶戶口", .income, "HKD", 1245060) // BZ02
        assertCase("供應商貨款 HKD 18,600.00 已轉賬成功，收款人：ABC Trading", .expense, "HKD", 1860000) // BZ03
        assertCase("Meta 廣告費 HKD 1,250.00 已扣賬，廣告帳戶：貓島小店", .expense, "HKD", 125000) // BZ04
        assertCase("Google Ads 廣告費 HKD 980.40 已扣除", .expense, "HKD", 98040) // BZ05
        assertCase("網域名稱續費 USD 15.99 已扣賬，域名：meowshop.hk", .expense, "USD", 1599) // BZ06
        assertCase("網站主機費 HKD 588.00 已付款成功，年繳", .expense, "HKD", 58800) // BZ07
        assertCase("會計服務費 HKD 3,500.00 已轉賬成功", .expense, "HKD", 350000) // BZ08
        assertCase("核數費 HKD 12,000.00 已付款成功，會計師事務所：陳氏會計", .expense, "HKD", 1200000) // BZ09
        assertCase("律師諮詢費 HKD 4,500.00 已扣賬", .expense, "HKD", 450000) // BZ10
        assertCase("公司秘書服務年費 HKD 2,800.00 已付款成功", .expense, "HKD", 280000) // BZ11
        assertCase("辦公室租金 HKD 22,000.00 已自動轉賬扣除", .expense, "HKD", 2200000) // BZ12
        assertCase("租約按金 HKD 44,000.00 已轉賬至業主戶口，可退還", .transfer, "HKD", 4400000) // BZ13
        assertCase("員工薪金 HKD 85,000.00 已發放至 3 名員工戶口", .expense, "HKD", 8500000) // BZ14
        assertCase("兼職員工人工 HKD 6,400.00 已轉賬成功", .expense, "HKD", 640000) // BZ15
        assertCase("強積金僱主供款 HKD 4,250.00 已扣除", .expense, "HKD", 425000) // BZ16
        assertCase("商業保險保費 HKD 9,600.00 已扣賬，年繳", .expense, "HKD", 960000) // BZ17
        assertCase("展覽攤位費 HKD 15,000.00 已付款成功", .expense, "HKD", 1500000) // BZ18
        assertCase("印刷費 HKD 2,340.00 已轉賬成功，印刷廠：快印通", .expense, "HKD", 234000) // BZ19
        assertCase("包裝物料採購 HKD 1,680.00 已付款成功", .expense, "HKD", 168000) // BZ20
        assertCase("快遞寄件費 HKD 486.00 已扣除，商戶：順豐速運", .expense, "HKD", 48600) // BZ21
        assertCase("倉庫租金 HKD 9,800.00 已自動轉賬扣除", .expense, "HKD", 980000) // BZ22
        assertCase("設備維修費 HKD 3,200.00 已付款成功", .expense, "HKD", 320000) // BZ23
        assertCase("軟件授權年費 USD 299.00 已扣賬，軟件：DesignPro", .expense, "USD", 29900) // BZ24
        assertCase("員工培訓課程費 HKD 7,500.00 已付款成功", .expense, "HKD", 750000) // BZ25
        assertCase("招聘廣告費 HKD 1,888.00 已扣賬，平台：JobsDB", .expense, "HKD", 188800) // BZ26
        assertCase("客戶退款 HKD 2,400.00 已退回客戶戶口，訂單取消", .expense, "HKD", 240000) // BZ27
        assertCase("商戶結算手續費 HKD 186.70 已從結算款項扣除", .expense, "HKD", 18670) // BZ28
        assertCase("收到客戶訂金 HKD 10,000.00 已入賬，項目：網站設計", .income, "HKD", 1000000) // BZ29
        assertCase("項目尾款 HKD 15,000.00 已收到並存入戶口", .income, "HKD", 1500000) // BZ30
        assertCase("版權授權費 HKD 5,000.00 已轉賬成功", .expense, "HKD", 500000) // BZ31
        assertCase("翻譯外判費 HKD 3,800.00 已付款成功", .expense, "HKD", 380000) // BZ32
        assertCase("商業登記費 HKD 2,200.00 已繳付成功", .expense, "HKD", 220000) // BZ33
        assertCase("收到政府中小企資助 HKD 50,000.00 已存入你的戶口", .income, "HKD", 5000000) // BZ34
        assertCase("辦公室清潔服務月費 HKD 1,600.00 已自動轉賬扣除", .expense, "HKD", 160000) // BZ35
    }

    func testStoredValueMembership() {
        assertCase("咖啡店儲值卡充值 HKD 300.00 成功，已由信用卡扣賬", .transfer, "HKD", 30000) // SM01
        assertCase("儲值卡消費 HKD 48.00 已扣除，餘額 HKD 252.00", .expense, "HKD", 4800) // SM02
        assertCase("購買禮品卡 HKD 500.00 已付款成功，送俾阿May", .expense, "HKD", 50000) // SM03
        assertCase("收到禮品卡 HKD 500.00 已存入你的帳戶，來自公司福利", .income, "HKD", 50000) // SM04
        assertCase("預付卡自動增值 HKD 200.00 已成功，餘額 HKD 380.00", .transfer, "HKD", 20000) // SM05
        assertCase("儲值卡退款 HKD 252.00 已退回你的銀行戶口", .income, "HKD", 25200) // SM06
        assertCase("轉贈儲值額 HKD 200.00 俾朋友已成功", .expense, "HKD", 20000) // SM07
        assertCase("會籍年費 HKD 1,200.00 已扣除，商會會籍", .expense, "HKD", 120000) // SM08
        assertCase("預付套票購買 HKD 2,000.00 已付款成功，洗車套票 10 次", .expense, "HKD", 200000) // SM09
        assertCase("現金券已使用，實付 HKD 150.00 已扣賬，商戶：惠康", .expense, "HKD", 15000) // SM10
        assertCase("積分兌換購物，實付現金 HKD 88.00 已付款成功", .expense, "HKD", 8800) // SM11
        assertCase("禮品卡消費 HKD 320.00 已扣除，餘額 HKD 180.00", .expense, "HKD", 32000) // SM12
        assertCase("超市儲值卡充值 HKD 1,000.00 成功，已由銀行戶口扣賬", .transfer, "HKD", 100000) // SM13
        assertCase("書店會員續會費 HKD 180.00 已扣賬", .expense, "HKD", 18000) // SM14
        assertCase("收到現金券 HKD 100.00 已存入你的帳戶，商戶：百佳", .income, "HKD", 10000) // SM15
    }

    func testNoticesAndControls() {
        assertIgnored("餐廳菜單更新：二人套餐 HKD 688.00，歡迎訂座") // NT01
        assertIgnored("訂座提醒：你已預訂星期六晚上 7 時 4 位，人均消費約 HKD 350.00") // NT02
        assertIgnored("排隊叫號：你的號碼 A128 前面仲有 5 枱，預計消費 HKD 300.00") // NT03
        assertIgnored("優惠券即將到期：HKD 50.00 現金券將於 3 日後到期，快啲使用") // NT04
        assertIgnored("健身中心免費試堂邀請，月費計劃 HKD 699.00，立即登記") // NT05
        assertIgnored("瑜伽課堂預約已確認，明日上午 10 時，請到場時付款 HKD 450.00") // NT06
        assertIgnored("演唱會門票即將開售，票價 HKD 980.00 起，敬請留意") // NT07
        assertIgnored("匯率到價提示：USD/HKD 已達 7.82，你設定嘅提示價已觸發，匯款 HKD 10,000.00 約兌 USD 1,278.00") // NT08
        assertIgnored("匯款申請已提交，金額 HKD 20,000.00，待銀行審批後處理") // NT09
        assertIgnored("你的外幣戶口結餘為 USD 3,450.20，詳情請登入網上銀行") // NT10
        assertIgnored("報價單已發出：網站設計服務 HKD 38,000.00，有效期 14 日") // NT11
        assertIgnored("發票到期提醒：發票 INV-099 金額 HKD 12,000.00 將於 7 日後到期，請提醒客戶付款") // NT12
        assertIgnored("客戶承諾下星期付款 HKD 28,000.00，款項尚未收到") // NT13
        assertIgnored("你的儲值卡餘額為 HKD 252.00，充值滿 HKD 300.00 送 HKD 30.00") // NT14
        assertIgnored("會員積分結餘 12,800 分，相當於 HKD 128.00，將於年底到期") // NT15
        assertIgnored("套票剩餘堂數通知：你仲有 3 堂私人教練課，價值 HKD 1,800.00") // NT16
        assertIgnored("禮品卡即將到期：餘額 HKD 180.00 將於 30 日後到期，請盡快使用") // NT17
        assertIgnored("會員續會提醒：年費 HKD 1,200.00 將於下月自動扣除") // NT18
        assertCase("訂座按金 HKD 400.00 已扣除，訂座提醒將於用餐前一日發出", .expense, "HKD", 40000) // NT19
        assertCase("健身中心月費 HKD 699.00 已扣除，下月月費將於 1 日自動扣除", .expense, "HKD", 69900) // NT20
        assertCase("匯款 HKD 20,000.00 已成功匯出，預計 2 個工作天到賬，匯率提示已關閉", .transfer, "HKD", 2000000) // NT21
        assertCase("客戶款項 HKD 28,000.00 已入賬，另一張發票 INV-100 將於下星期到期", .income, "HKD", 2800000) // NT22
        assertCase("儲值卡充值 HKD 300.00 成功，餘額 HKD 552.00，積分將於年底到期", .transfer, "HKD", 30000) // NT23
        assertCase("演唱會門票 HKD 980.00 已付款成功，公開發售門票即將售罄", .expense, "HKD", 98000) // NT24
        assertCase("外賣訂單 HKD 156.00 已付款成功，優惠券 HKD 20.00 已使用", .expense, "HKD", 15600) // NT25
    }
}
