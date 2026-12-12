import XCTest
@testable import AutoLedgerHK

/// Round9 parser HK merchants expand 2（全部合成訊息，唔含個人資料）。
/// 覆蓋：茶餐廳／冰室／燒味／粉麵／壽司／韓燒／火鍋／咖啡／手搖 → 餐飲；
/// 超市 → 超市；藥房 → 醫療（萬寧／屈臣氏維持購物）；電器／傢俬／運動／
/// 玩具 → 購物；書店 → 教育；寵物 → 雜費；戲院／KTV／健身 → 娛樂；
/// 美容／理髮 → 美容；診所／牙醫／中醫／物理治療 → 醫療。
/// 分類取捨跟現有慣例：種子數據誠品書店＝教育、寵物店＝雜費、藥房＝醫療、
/// IKEA＝購物；健身用品店＝購物（唔用裸「健身」做娛樂關鍵字）。
final class Round9HKMerchantsExpand2Tests: XCTestCase {

    private func assertCategories(
        _ cases: [(String, ExpenseCategory)],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for (merchant, expected) in cases {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                expected, merchant, file: file, line: line)
        }
    }

    // MARK: - 餐飲：茶餐廳／冰室／燒味／粉麵

    func testDiningChaChaanTengBingSuttSiuMeiNoodles() {
        assertCategories([
            ("翠華餐廳", .dining), ("TSUI WAH", .dining), ("蘭芳園", .dining),
            ("華嫂冰室", .dining), ("紅茶冰室", .dining), ("敏華冰廳", .dining),
            ("牛奶冰室", .dining), ("澳洲牛奶公司", .dining), ("檀島咖啡餅店", .dining),
            ("金華冰廳", .dining), ("冰室", .dining), ("茶餐廳", .dining),
            ("棋哥燒鵝", .dining), ("鏞記酒家", .dining), ("再興燒臘飯店", .dining),
            ("龍邦燒味", .dining), ("大班燒味", .dining), ("燒味飯", .dining),
            ("南記粉麵", .dining), ("雲桂香米線", .dining), ("譚仔三哥", .dining),
            ("麥奀雲吞麵", .dining), ("池記雲吞", .dining), ("何洪記", .dining),
            ("沾仔記", .dining), ("車仔麵", .dining), ("牛腩麵", .dining),
            ("粉麵店", .dining), ("肯德基", .dining),
        ])
    }

    // MARK: - 餐飲：壽司／韓燒／火鍋／咖啡／手搖

    func testDiningSushiKoreanBBQHotpotCoffeeBubbleTea() {
        assertCategories([
            ("壽司郎", .dining), ("SUSHIRO HK", .dining), ("板前壽司", .dining),
            ("千兩", .dining), ("SEN-RYO", .dining), ("德美壽司", .dining),
            ("元氣壽司", .dining), ("爭鮮迴轉壽司", .dining), ("刺身專門店", .dining),
            ("炑八韓烤", .dining), ("喜來稀肉", .dining), ("牛角", .dining),
            ("GYU-KAKU", .dining), ("濟州燒肉食堂", .dining), ("韓燒店", .dining),
            ("串燒店", .dining),
            ("牛大人火鍋", .dining), ("海底撈", .dining), ("HAIDILAO", .dining),
            ("湊湊火鍋", .dining), ("一鍋堂", .dining), ("雞煲店", .dining),
            ("打邊爐", .dining), ("麻辣燙", .dining),
            ("NOC COFFEE", .dining), ("% ARABICA", .dining), ("BLUE BOTTLE COFFEE", .dining),
            ("COSTA COFFEE", .dining), ("咖啡店", .dining), ("咖啡室", .dining),
            ("貢茶", .dining), ("GONG CHA", .dining), ("天仁茗茶", .dining),
            ("吃茶三千", .dining), ("老虎堂", .dining), ("TIGER SUGAR", .dining),
            ("鹿角巷", .dining), ("THE ALLEY", .dining), ("喜茶", .dining),
            ("HEYTEA", .dining), ("奈雪的茶", .dining), ("一芳水果茶", .dining),
            ("春水堂", .dining), ("迷客夏", .dining), ("珍煮丹", .dining),
            ("手搖飲品店", .dining), ("珍珠奶茶店", .dining), ("BUBBLE TEA", .dining),
        ])
    }

    // MARK: - 零售：超市／藥房／電器／傢俬／運動／書店／玩具／寵物

    func testRetailSupermarketPharmacyElectricalFurnitureSportsBooksToysPets() {
        assertCategories([
            ("佳寶食品超級市場", .supermarket), ("U購SELECT", .supermarket),
            ("U SELECT", .supermarket), ("華潤萬家", .supermarket),
            ("VANGUARD", .supermarket), ("優品360", .supermarket),
            ("759阿信屋", .supermarket), ("永旺超級市場", .supermarket),
            ("雜貨店", .supermarket), ("超市", .supermarket), ("驚安之殿堂", .supermarket),
            // 藥房泛稱／中藥保健鏈 → 醫療；個人護理鏈維持購物。
            ("快達藥房", .medical), ("龍豐藥房", .medical), ("華潤堂", .medical),
            ("余仁生", .medical), ("EU YAN SANG", .medical), ("位元堂", .medical),
            ("維特健靈", .medical), ("FANDA PHARMACY", .medical),
            ("萬寧", .shopping), ("MANNINGS", .shopping),
            ("屈臣氏", .shopping), ("WATSONS", .shopping),
            ("蘇寧電器", .shopping), ("SUNING", .shopping), ("中原電器", .shopping),
            ("衛訊", .shopping), ("小米之家", .shopping), ("電器行", .shopping),
            ("宜家家居", .shopping), ("IKEA HK", .shopping), ("實惠家居", .shopping),
            ("PRICERITE", .shopping), ("傢俬店", .shopping), ("家具店", .shopping),
            ("FURNITURE SHOP", .shopping),
            ("迪卡儂", .shopping), ("DECATHLON HK", .shopping),
            ("運動用品店", .shopping), ("體育用品公司", .shopping),
            ("GIGASPORTS", .shopping), ("運動家", .shopping),
            ("NIKE HK", .shopping), ("ADIDAS HK", .shopping),
            ("誠品書店", .education), ("ESLITE", .education),
            ("商務印書館", .education), ("三聯書店", .education),
            ("中華書局", .education), ("大眾書局", .education),
            ("BOOKSTORE", .education), ("文具店", .education),
            ("玩具反斗城", .shopping), ("TOYS R US", .shopping),
            ("樂高專門店", .shopping), ("LEGO STORE", .shopping),
            ("玩具店", .shopping), ("模型店", .shopping),
            ("松本清", .shopping), ("日本城", .shopping), ("名創優品", .shopping),
            ("優衣庫", .shopping), ("無印良品", .shopping), ("優之良品", .shopping),
            ("寵物店", .misc), ("Q-PETS", .misc), ("PET SHOP", .misc),
            ("寵物用品店", .misc), ("獸醫診所", .misc), ("寵物醫院", .misc),
        ])
    }

    // MARK: - 娛樂／美容：戲院／KTV／健身／美容／理髮

    func testEntertainmentBeautyCinemaKTVGymSalon() {
        assertCategories([
            ("MCL戲院", .entertainment), ("MCL CINEMAS", .entertainment),
            ("百老匯院線", .entertainment), ("BROADWAY CIRCUIT", .entertainment),
            ("英皇戲院", .entertainment), ("EMPEROR CINEMAS", .entertainment),
            ("嘉禾院線", .entertainment), ("電影院", .entertainment),
            ("NEWAY卡拉OK", .entertainment), ("NEWAY KARAOKE", .entertainment),
            ("RED MR", .entertainment), ("KTV", .entertainment),
            ("舒適堡健身中心", .entertainment), ("PHYSICAL FITNESS", .entertainment),
            ("PURE FITNESS", .entertainment), ("ANYTIME FITNESS", .entertainment),
            ("GO24 FITNESS", .entertainment), ("健身室月費", .entertainment),
            ("健身年費", .entertainment), ("體育館", .entertainment),
            ("美容院", .beauty), ("美容中心", .beauty), ("醫學美容", .beauty),
            ("美甲店", .beauty), ("NAIL SALON", .beauty), ("髮型屋", .beauty),
            ("HAIR SALON", .beauty), ("理髮店", .beauty), ("髮廊", .beauty),
            ("BARBER SHOP", .beauty), ("化妝品店", .beauty), ("護膚中心", .beauty),
        ])
    }

    // MARK: - 醫療：診所／牙醫／中醫／物理治療

    func testMedicalClinicDentalChineseMedicinePhysio() {
        assertCategories([
            ("卓健醫療", .medical), ("QUALITY HEALTHCARE", .medical),
            ("醫思健康", .medical), ("EC HEALTHCARE", .medical),
            ("仁安醫院", .medical), ("UNION HOSPITAL", .medical),
            ("普通科診所", .medical), ("專科中心", .medical), ("眼科中心", .medical),
            ("康健牙科診所", .medical), ("明心牙醫診所", .medical),
            ("DENTAL CLINIC", .medical), ("箍牙中心", .medical),
            ("仁濟中醫", .medical), ("頤和中醫診所", .medical),
            ("中醫師", .medical), ("針灸中心", .medical), ("跌打醫館", .medical),
            ("物理治療中心", .medical), ("PHYSICAL THERAPY CENTRE", .medical),
            ("PHYSIOTHERAPY", .medical), ("心理治療中心", .medical),
        ])
    }

    // MARK: - 優先次序／唔好誤判

    func testCategoryPrecedenceAndNegatives() {
        assertCategories([
            // 百老匯電器 vs 百老匯院線（中英文都要分得開）。
            ("百老匯", .shopping), ("BROADWAY", .shopping),
            ("百老匯院線", .entertainment), ("BROADWAY CIRCUIT", .entertainment),
            // 英皇教育唔係英皇戲院。
            ("英皇教育", .education), ("英皇戲院", .entertainment),
            // 健身用品係購物，健身中心先係娛樂。
            ("健身用品店", .shopping), ("健身中心", .entertainment),
            // 寵物醫院歸雜費，人類醫院歸醫療。
            ("寵物醫院", .misc), ("仁安醫院", .medical),
            // PHYSICAL FITNESS（舒適堡）vs PHYSICAL THERAPY（物理治療）。
            ("PHYSICAL FITNESS", .entertainment),
            ("PHYSICAL THERAPY", .medical),
            // 冇用裸「商店／茶／健身」做關鍵字，唔好亂估。
            ("東京商店", .other), ("陳大文", .other),
        ])
        // 家居保險（未知商戶＋全文）維持家居水電，唔俾傢俬購物搶走。
        XCTAssertEqual(
            BankMessageParser.category(merchant: "未知商戶", message: "家居保險年費付款成功 HKD 3,600.00"),
            .home)
        // 未知商戶靠全文泛稱分類（商戶表搵唔到先行全文規則）。
        XCTAssertEqual(BankMessageParser.category(merchant: "未知商戶", message: "火鍋 HKD 500.00"), .dining)
        XCTAssertEqual(BankMessageParser.category(merchant: "未知商戶", message: "KTV HKD 280.00"), .entertainment)
        XCTAssertEqual(BankMessageParser.category(merchant: "未知商戶", message: "美容 HKD 680.00"), .beauty)
        XCTAssertEqual(BankMessageParser.category(merchant: "未知商戶", message: "物理治療 HKD 600.00"), .medical)
        XCTAssertEqual(BankMessageParser.category(merchant: "未知商戶", message: "書店 HKD 268.00"), .education)
        XCTAssertEqual(BankMessageParser.category(merchant: "未知商戶", message: "寵物 HKD 96.00"), .misc)
        XCTAssertEqual(BankMessageParser.category(merchant: "未知商戶", message: "傢俬 HKD 899.00"), .shopping)
    }

    // MARK: - 已知消費商戶（方向唔肯定當支出，唔當轉賬）

    func testNewMerchantsAreKnownExpenseMerchants() {
        for merchant in ["華嫂冰室", "棋哥燒鵝", "南記粉麵", "壽司郎", "炑八韓烤",
                         "牛大人火鍋", "貢茶", "佳寶食品超級市場", "龍豐藥房",
                         "蘇寧電器", "實惠家居", "迪卡儂", "誠品書店",
                         "玩具反斗城", "寵物店", "MCL戲院", "NEWAY卡拉OK",
                         "舒適堡健身中心", "美容院", "髮型屋", "卓健醫療",
                         "明心牙醫診所", "頤和中醫診所", "物理治療中心"] {
            XCTAssertTrue(
                BankMessageParser.isKnownExpenseMerchant(merchant: merchant, message: ""),
                merchant)
        }
        XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(merchant: "陳大文", message: ""))
    }

    // MARK: - parse() 端到端（每組至少一條，格式跟真通知寫法）

    func testParseExpandedMerchantsEndToEnd() {
        let cases: [(String, Int, String, ExpenseCategory)] = [
            ("HSBC：閣下信用卡（尾號4321）於華嫂冰室簽賬 HKD 62.00", 6200, "華嫂冰室", .dining),
            ("AlipayHK\n付款成功\n商戶：棋哥燒鵝\n金額：HK$128.00", 12800, "棋哥燒鵝", .dining),
            ("Mox\n你喺南記粉麵消費咗 HKD 58.00", 5800, "南記粉麵", .dining),
            ("八達通於壽司郎扣賬 HK$186.00，餘額 HK$88.00", 18600, "壽司郎", .dining),
            ("HSBC：閣下信用卡（尾號4321）於炑八韓烤簽賬 HKD 420.00", 42000, "炑八韓烤", .dining),
            ("PayMe\n你已向牛大人火鍋付款 HK$398.00", 39800, "牛大人火鍋", .dining),
            ("微信支付\n支付成功\n商戶全稱：NOC COFFEE\n支付金額 HK$45.00", 4500, "NOC COFFEE", .dining),
            ("轉賬 HKD 32.00，商戶：貢茶", 3200, "貢茶", .dining),
            ("中銀香港：閣下信用卡尾號9876於佳寶食品超級市場消費港幣213.60元，結餘港幣8,888.00元", 21360, "佳寶食品超級市場", .supermarket),
            ("HSBC：閣下信用卡（尾號4321）於龍豐藥房簽賬 HKD 88.00", 8800, "龍豐藥房", .medical),
            ("HSBC：閣下信用卡（尾號4321）於蘇寧電器簽賬 HKD 1,299.00", 129900, "蘇寧電器", .shopping),
            ("AlipayHK\n付款成功\n商戶：實惠家居\n金額：HK$899.00", 89900, "實惠家居", .shopping),
            ("Mox\n你喺迪卡儂消費咗 HKD 299.00", 29900, "迪卡儂", .shopping),
            ("HSBC：閣下信用卡（尾號4321）於誠品書店簽賬 HKD 268.00", 26800, "誠品書店", .education),
            ("PayMe\n你已向玩具反斗城付款 HK$359.00", 35900, "玩具反斗城", .shopping),
            ("微信支付\n支付成功\n商戶全稱：Q-PETS\n支付金額 HK$96.00", 9600, "Q-PETS", .misc),
            ("恒生銀行：閣下於MCL戲院付款 HKD 95.00", 9500, "MCL戲院", .entertainment),
            ("HSBC：閣下信用卡（尾號4321）於Neway卡拉OK簽賬 HKD 280.00", 28000, "Neway卡拉OK", .entertainment),
            ("AlipayHK\n付款成功\n商戶：舒適堡健身中心\n金額：HK$480.00", 48000, "舒適堡健身中心", .entertainment),
            ("Mox\n你喺美容院消費咗 HKD 680.00", 68000, "美容院", .beauty),
            ("八達通於髮型屋扣賬 HK$220.00，餘額 HK$88.00", 22000, "髮型屋", .beauty),
            ("HSBC：閣下信用卡（尾號4321）於卓健醫療診所簽賬 HKD 350.00", 35000, "卓健醫療診所", .medical),
            ("PayMe\n你已向明心牙醫診所付款 HK$800.00", 80000, "明心牙醫診所", .medical),
            ("中醫診所付款 HKD 350.00，商戶：頤和中醫", 35000, "頤和中醫", .medical),
            ("HSBC：閣下信用卡（尾號4321）於物理治療中心簽賬 HKD 600.00", 60000, "物理治療中心", .medical),
            ("Your card ending 4321 was charged HKD 120.00 at BROADWAY CIRCUIT.", 12000, "BROADWAY CIRCUIT", .entertainment),
            ("Your card ending 4321 was charged HKD 220.00 at HAIR SALON.", 22000, "HAIR SALON", .beauty),
            // 冇方向詞＋已知消費商戶：當支出唔當轉賬（靠 knownMerchants 抽商戶）。
            ("牛大人 HKD 420.00", 42000, "牛大人", .dining),
            ("壽司郎 HKD 186.00", 18600, "壽司郎", .dining),
        ]
        for (message, amountMinor, merchant, category) in cases {
            switch BankMessageParser.parse(message) {
            case .ignored(let reason):
                XCTFail("預期成功解析但被忽略（\(reason)）：\(message)")
            case .transaction(let parsed):
                XCTAssertEqual(parsed.amountMinor, amountMinor, message)
                XCTAssertEqual(parsed.direction, .expense, message)
                XCTAssertEqual(parsed.merchant, merchant, message)
                XCTAssertEqual(parsed.category, category, message)
            }
        }
    }
}
