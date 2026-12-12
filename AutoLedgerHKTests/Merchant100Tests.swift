import XCTest
import SwiftData
@testable import AutoLedgerHK

/// 100 間香港常見商戶 × 10 種付款通知格式（全部模擬，id 已遮）。
/// 格式參考公開資料：恒生英文 txn approved、銀行簽賬 SMS、Mox app、
/// AlipayHK／PayMe／WeChat Pay HK 付款成功、八達通扣賬、Apple Wallet 點卡。
final class Merchant100Tests: XCTestCase {

    private let merchants: [(String, String)] = [
            ("麥當勞", "MCDONALD'S HK"),
            ("肯德基", "KFC HK"),
            ("大快活", "FAIRWOOD"),
            ("大家樂", "CAFE DE CORAL"),
            ("美心MX", "MAXIMS MX"),
            ("譚仔雲南米線", "TAMJAI YUNNAN"),
            ("吉野家", "YOSHINOYA HK"),
            ("翠華餐廳", "TSUI WAH"),
            ("星巴克", "STARBUCKS HK"),
            ("Foodpanda", "FOODPANDA HK"),
            ("惠康", "WELLCOME"),
            ("百佳", "PARKNSHOP"),
            ("MarketPlace", "MARKET PLACE"),
            ("Citysuper", "CITYSUPER"),
            ("AEON", "AEON HK"),
            ("一田百貨", "YATA"),
            ("驚安之殿堂", "DONKI HK"),
            ("759阿信屋", "759 STORE"),
            ("優品360", "BEST MART 360"),
            ("大生生活超市", "DS GROCERIES"),
            ("7-Eleven", "7-ELEVEN"),
            ("OK便利店", "CIRCLE K"),
            ("VanGO", "VANGO"),
            ("萬寧", "MANNINGS"),
            ("屈臣氏", "WATSONS"),
            ("莎莎", "SASA"),
            ("松本清", "MATSUKIYO HK"),
            ("優之良品", "AJI ICHIBAN"),
            ("日本城", "JAPAN HOME CENTRE"),
            ("名創優品", "MINISO HK"),
            ("港鐵", "MTR"),
            ("九巴", "KMB"),
            ("城巴", "CITYBUS"),
            ("香港電車", "HK TRAMWAYS"),
            ("天星小輪", "STAR FERRY"),
            ("Uber", "UBER TRIP"),
            ("的士", "HKTAXI"),
            ("蜆殼油站", "SHELL HK"),
            ("國泰航空", "CATHAY PACIFIC"),
            ("機場快綫", "AIRPORT EXPRESS"),
            ("HKTVmall", "HKTVMALL"),
            ("淘寶", "TAOBAO"),
            ("宜家家居", "IKEA HK"),
            ("優衣庫", "UNIQLO HK"),
            ("無印良品", "MUJI HK"),
            ("迪卡儂", "DECATHLON HK"),
            ("豐澤", "FORTRESS"),
            ("百老匯", "BROADWAY"),
            ("AppleStore", "APPLE STORE HK"),
            ("Amazon", "AMAZON"),
            ("仁安醫院", "UNION HOSPITAL"),
            ("港怡醫院", "GLENEAGLES HK"),
            ("卓健醫療", "QUALITY HEALTHCARE"),
            ("快達藥房", "FANDA PHARMACY"),
            ("余仁生", "EU YAN SANG"),
            ("位元堂", "WAI YUEN TONG"),
            ("維特健靈", "VITA GREEN"),
            ("醫思健康", "EC HEALTHCARE"),
            ("港安醫院", "HK ADVENTIST HOSPITAL"),
            ("牙科診所", "DENTAL CLINIC"),
            ("中電", "CLP POWER"),
            ("港燈", "HK ELECTRIC"),
            ("煤氣", "TOWNGAS"),
            ("水務署", "WATER SUPPLIES DEPT"),
            ("香港寬頻", "HKBN"),
            ("香港電訊", "HKT"),
            ("3香港", "3HK"),
            ("數碼通", "SMARTONE"),
            ("實惠家居", "PRICERITE"),
            ("物業管理費", "PROPERTY MANAGEMENT"),
            ("Netflix", "NETFLIX.COM"),
            ("DisneyPlus", "DISNEYPLUS"),
            ("Spotify", "SPOTIFY HK"),
            ("YouTubePremium", "GOOGLE YOUTUBE"),
            ("Apple服務", "APPLE.COM/BILL"),
            ("NowTV", "NOW TV"),
            ("Viu", "VIU PREMIUM"),
            ("OpenAI", "OPENAI"),
            ("Microsoft365", "MICROSOFT 365"),
            ("Adobe", "ADOBE"),
            ("MCL戲院", "MCL CINEMAS"),
            ("嘉禾院線", "GOLDEN HARVEST"),
            ("百老匯院線", "BROADWAY CIRCUIT"),
            ("英皇戲院", "EMPEROR CINEMAS"),
            ("海洋公園", "OCEAN PARK HK"),
            ("香港迪士尼樂園", "HK DISNEYLAND"),
            ("Klook", "KLOOK HK"),
            ("KKday", "KKDAY"),
            ("Steam", "STEAM PURCHASE"),
            ("PlayStation", "PLAYSTATION NETWORK"),
            ("順豐速運", "SF EXPRESS"),
            ("香港郵政", "HONGKONG POST"),
            ("DHL", "DHL HK"),
            ("寵物店", "Q-PETS"),
            ("Neway卡拉OK", "NEWAY KARAOKE"),
            ("通利琴行", "TOM LEE MUSIC"),
            ("洗衣店", "SUNSHINE LAUNDRY"),
            ("髮型屋", "HAIR SALON"),
            ("公文式", "KUMON HK"),
            ("稅務局", "IRD")
    ]

    private func message(index: Int, merchant: String, descriptor: String, amount: String) -> (String, String) {
        switch index % 10 {
        case 0: return ("【模擬】HSBC：閣下信用卡(尾1234)於\(merchant)簽賬 HKD \(amount)，可用額度 HKD 20,000.00", merchant)
        case 1: return ("【模擬】Hang Seng: Your txn of HKD\(amount) at \(descriptor) on 12/12/2026 by Hang Seng Credit Card with the last 4 digits 1234 was approved.", descriptor)
        case 2: return ("【模擬】中銀香港：閣下信用卡尾號1234於\(merchant)消費港幣\(amount)元，結餘港幣8,888.00元", merchant)
        case 3: return ("Mox\n你喺\(merchant)消費咗 HKD \(amount)", merchant)
        case 4: return ("AlipayHK\n付款成功\n商戶：\(merchant)\n金額：HK$\(amount)\n支付寶餘額 HK$500.00", merchant)
        case 5: return ("PayMe\n你已向\(merchant)付款 HK$\(amount)", merchant)
        case 6: return ("微信支付\n支付成功\n商戶全稱：\(merchant)\n支付金額 HK$\(amount)", merchant)
        case 7: return ("八達通\n於\(merchant)扣賬 HK$\(amount)，新餘額 HK$123.40", merchant)
        case 8: return ("銀包\n\(merchant)\nHK$\(amount)\nMox •••• 1234", merchant)
        default: return ("【模擬】Your card ending 1234 was charged HKD \(amount) at \(descriptor). Available balance HKD 9,999.00", descriptor)
        }
    }

    func test100MerchantsParseAsExpense() {
        XCTAssertEqual(merchants.count, 100)
        var failures: [String] = []
        for (index, pair) in merchants.enumerated() {
            let amountMinor = 1000 + index * 137
            let amount = String(format: "%.2f", Double(amountMinor) / 100)
            let (text, expectedMerchant) = message(index: index, merchant: pair.0, descriptor: pair.1, amount: amount)
            switch BankMessageParser.parse(text) {
            case .ignored(let reason):
                failures.append("#\(index + 1) \(pair.0) ignored: \(reason) | \(text.replacingOccurrences(of: "\n", with: "/"))")
            case .transaction(let parsed):
                if parsed.amountMinor != amountMinor || parsed.direction != .expense
                    || parsed.merchant != expectedMerchant {
                    failures.append("#\(index + 1) \(pair.0) got \(parsed.amountMinor) \(parsed.direction) \(parsed.merchant) want \(amountMinor) expense \(expectedMerchant) | \(text.replacingOccurrences(of: "\n", with: "/"))")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: " ;; "))
    }

    // MARK: - Double handling：同一筆兩個通知只入一筆

    @MainActor
    private func context() throws -> (ModelContainer, ModelContext) {
        let c = try ModelContainer(for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return (c, c.mainContext)
    }

    @MainActor
    private func txn(_ date: Date, _ merchant: String, _ amount: Int,
                     sender: String, raw: String, direction: TransactionDirection = .expense) -> LedgerTransaction {
        LedgerTransaction(createdAt: date, amountMinor: amount, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: .other,
            sender: sender, rawMessage: raw, fingerprint: UUID().uuidString,
            source: .shortcut, status: .pending, accountName: "信用卡")
    }

    @MainActor
    func testDoubleHandlingPairsMerge() throws {
        // (先入通知商戶/sender, 後入通知商戶/sender)：Apple Pay+銀行、Alipay+銀行、
        // PayMe+HSBC、WeChat+Mox、中英 descriptor 對照。
        let pairs: [(String, String, String, String)] = [
            ("麥當勞", "銀包", "MCDONALD'S HK", "HSBC"),
            ("百佳", "AlipayHK", "PARKNSHOP", "中銀香港"),
            ("惠康", "PayMe", "WELLCOME", "HSBC"),
            ("星巴克", "WeChat Pay", "STARBUCKS HK", "Mox"),
            ("屈臣氏", "銀包", "WATSONS", "恒生"),
            ("萬寧", "AlipayHK", "MANNINGS", "BOCHK"),
            ("大家樂", "PayMe", "CAFE DE CORAL", "HSBC"),
            ("大快活", "WeChat Pay", "FAIRWOOD", "Mox"),
            ("港鐵", "八達通", "MTR", "Mox"),
            ("Foodpanda", "銀包", "FOODPANDA HK", "HSBC"),
            ("Netflix", "銀包", "NETFLIX.COM", "恒生"),
            ("淘寶", "AlipayHK", "TAOBAO", "中銀香港"),
            ("豐澤", "PayMe", "FORTRESS", "HSBC"),
            ("中電", "AlipayHK", "CLP POWER", "BOCHK"),
            ("順豐速運", "WeChat Pay", "SF EXPRESS", "Mox"),
            ("7-Eleven", "八達通", "7-ELEVEN", "銀包"),
            ("吉野家", "銀包", "YOSHINOYA HK", "HSBC"),
            ("莎莎", "AlipayHK", "SASA", "恒生"),
            ("宜家家居", "PayMe", "IKEA HK", "HSBC"),
            ("海洋公園", "WeChat Pay", "OCEAN PARK HK", "Mox")
        ]
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        for (index, pair) in pairs.enumerated() {
            let (container, ctx) = try context()
            defer { _ = container }
            let amount = 5000 + index * 111
            let existing = txn(base, pair.0, amount, sender: pair.1,
                               raw: "\(pair.1) \(pair.0) HKD \(amount)")
            ctx.insert(existing)
            try ctx.save()
            let candidate = txn(base.addingTimeInterval(180), pair.2, amount,
                                sender: pair.3, raw: "\(pair.3) \(pair.2) HKD \(amount)")
            XCTAssertEqual(
                TransactionImporter.mergeDuplicateIfNeeded(context: ctx, candidate: candidate),
                .duplicate, "pair \(index + 1) \(pair.0)/\(pair.2) 應該合併")
        }
    }

    @MainActor
    func testDoubleHandlingNegativesDoNotMerge() throws {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        // 同 sender 20 分鐘後同商戶同金額 = 真重複消費，唔食。
        do {
            let (container, ctx) = try context(); defer { _ = container }
            ctx.insert(txn(base, "麥當勞", 6800, sender: "HSBC", raw: "HSBC 麥當勞"))
            try ctx.save()
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: ctx,
                candidate: txn(base.addingTimeInterval(1200), "MCDONALD'S HK", 6800,
                               sender: "HSBC", raw: "HSBC MCDONALD'S")))
        }
        // 唔同商戶同金額跨來源，唔合併。
        do {
            let (container, ctx) = try context(); defer { _ = container }
            ctx.insert(txn(base, "麥當勞", 6800, sender: "銀包", raw: "銀包 麥當勞"))
            try ctx.save()
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: ctx,
                candidate: txn(base.addingTimeInterval(180), "STARBUCKS HK", 6800,
                               sender: "HSBC", raw: "HSBC STARBUCKS")))
        }
        // 百老匯電器 vs 百老匯院線唔係同一商戶（alias 唔可以亂配）。
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("百老匯", "BROADWAY CIRCUIT"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("百佳", "PARKNSHOP"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("麥當勞", "MCDONALD'S HK"))
    }
}
