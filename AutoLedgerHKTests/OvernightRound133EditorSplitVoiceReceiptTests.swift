import XCTest
@testable import AutoLedgerHK

/// Round133：editor／split／voice／receipt audit+fix。
/// - 金額欄：簡體幣名標記把關、雙標記貼上、同小數位切
///   貨幣帶舊標記重寫。
/// - 分拆：總和不變式（equalSplit／proportionalShares／
///   aaSplit／validation）。
/// - 語音方向：未收到否定、收到租金／轉數快收到／退返錢、
///   簡體转账／工资、股息／dividend。
/// - 收據：分店／收銀商戶行、退貨退款、原價／單價後備
///   忽略、KWD 幣別、中文時分時間。
/// - 凍結頂欄：AA 分帳加 toolbar 入帳（同表單掣同一
///   動作／disabled 條件）；編輯器／分拆／收據 OCR／語音
///   頂欄儲存靜態核對一致，View 層冇 unit test。
final class OvernightRound133EditorSplitVoiceReceiptTests: XCTestCase {

    // MARK: - 金額欄標記

    func testAmountFieldSimplifiedCurrencyMarkers() {
        // 簡體幣名以前冇標記把關：「60港币」貼入 USD 欄
        // 跌落中文 fallback 靜靜雞當美金。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60港币", currencyCode: "HKD"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60港币", currencyCode: "USD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("人民币60", currencyCode: "CNY"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("人民币60", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60欧元", currencyCode: "EUR"),
            6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60澳门币", currencyCode: "MOP"),
            6000)
        // 「60韩元」以前貼入 KRW 欄俾元字守衛拒絕，啱欄入唔到。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60韩元", currencyCode: "KRW"),
            60)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60韩元", currencyCode: "HKD"))
    }

    func testAmountFieldDoubleMarkers() {
        // 雙標記貼上以前只剝第一個，剩低嗰個令成筆拒絕。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "HK$60 HKD", currencyCode: "HKD"), 6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "$60 HKD", currencyCode: "HKD"), 6000)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "港幣$60", currencyCode: "HKD"), 6000)
        // 雙標記有一個唔相符照拒絕，唔好剝走當冇事。
        XCTAssertNil(
            SplitCalculator.parseAmountMinor(
                "HK$60 USD", currencyCode: "HKD"))
        XCTAssertNil(
            SplitCalculator.parseAmountMinor(
                "HK$60 USD", currencyCode: "USD"))
    }

    func testConvertedAmountTextSameExponentMarker() {
        // 同小數位切貨幣帶舊標記以前文字唔郁，儲存掣灰咗。
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "60蚊", from: "HKD", to: "USD"), "60.00")
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "60港幣", from: "HKD", to: "CNY"), "60.00")
        // 純數字新幣別解得到，唔郁用戶輸入。
        XCTAssertNil(
            SplitCalculator.convertedAmountText(
                "60", from: "HKD", to: "USD"))
        XCTAssertNil(
            SplitCalculator.convertedAmountText(
                "abc", from: "HKD", to: "USD"))
        // 異小數位舊行為不變。
        XCTAssertEqual(
            SplitCalculator.convertedAmountText(
                "60.50", from: "HKD", to: "JPY"), "61")
    }

    // MARK: - 分拆總和

    func testSplitSumsInvariants() {
        XCTAssertEqual(
            SplitCalculator.equalSplit(totalMinor: 100, count: 3),
            [34, 33, 33])
        XCTAssertEqual(
            SplitCalculator.equalSplit(totalMinor: -100, count: 3)
                .reduce(0, +), -100)
        let shares = SplitCalculator.proportionalShares(
            total: 1, partMinors: [1, 1, 1], totalMinor: 3)
        XCTAssertEqual(shares.reduce(0, +), 1)
        XCTAssertTrue(shares.allSatisfy { $0 >= 0 })
        let aa = SplitCalculator.aaSplit(totalMinor: 10_000, people: 3)
        XCTAssertEqual(aa?.sharesMinor.reduce(0, +), 10_000)
        XCTAssertEqual(aa?.ownShareMinor, 3334)
        XCTAssertEqual(aa?.owedMinor, 6666)
        let parts = [
            SplitCalculator.Part(
                merchant: "甲", category: .dining, amountMinor: 6000),
            SplitCalculator.Part(
                merchant: "乙", category: .transport, amountMinor: 4000)
        ]
        XCTAssertTrue(SplitCalculator.isValid(
            totalMinor: 10_000, parts: parts, currencyCode: "HKD"))
        XCTAssertFalse(SplitCalculator.isValid(
            totalMinor: 10_001, parts: parts, currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.remainingMinor(
                totalMinor: 10_001, parts: parts), 1)
    }

    // MARK: - 語音方向

    func testVoiceDirectionNegatedIncome() {
        // 未收到／未出糧以前判收入，方向成筆反轉。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "未收到退款五百蚊"),
            .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "未出糧三萬蚊"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "未收到退稅一千蚊"),
            .expense)
        // 真收到照判收入，唔好誤傷。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收到退款五百蚊"), .income)
    }

    func testVoiceDirectionReceivedVariants() {
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收到租金八千蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收租八千蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "轉數快收到一千蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "過數俾我一千蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "退返錢俾我五百蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收返錢五百蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "贏錢五百蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "rent received eight thousand dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "dividend five hundred dollars"), .income)
        // 股息稅係支出，唔好俾股息收入搶走。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "股息稅五百蚊"), .expense)
    }

    func testVoiceDirectionSimplified() {
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收到转账一千元"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "转账给妈妈一千元"), .transfer)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收到工资三万元"), .income)
    }

    // MARK: - 收據商戶／總額／退款

    func testReceiptMerchantBranchAndCashierLines() {
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["分店：銅鑼灣", "百佳超級市場"]),
            "百佳超級市場")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["收銀：AMY", "惠康超級市場"]),
            "惠康超級市場")
        // 品牌名夾住分店照收，唔好成行跳過。
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["百佳（銅鑼灣分店）"]),
            "百佳（銅鑼灣分店）")
    }

    func testReceiptReturnRefundAndFallbackIgnores() {
        let returned = ReceiptOCRTextParser.extractAmount(
            from: "百佳\n退貨金額 80.00")
        XCTAssertEqual(returned?.token, "80.00")
        XCTAssertEqual(returned?.isRefund, true)
        // 不可退貨唔係退款，總計照支出。
        let nonReturnable = ReceiptOCRTextParser.extractAmount(
            from: "不可退貨\n總計 80.00")
        XCTAssertEqual(nonReturnable?.token, "80.00")
        XCTAssertEqual(nonReturnable?.isRefund, false)
        // 後備掃描：原價／單價唔好當成筆消費。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "原價 100.00\nITEM 80.00")?.token, "80.00")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "單價 25.00\nITEM 80.00")?.token, "80.00")
    }

    func testReceiptKuwaitiDinar() {
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(
                from: "TOTAL KWD 12.345"), "KWD")
        let extracted = ReceiptOCRTextParser.extractAmount(
            from: "TOTAL KWD 12.345", currencyCode: "KWD")
        XCTAssertEqual(extracted?.token, "12.345")
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "12.345", currencyCode: "KWD"), 12_345)
    }

    func testReceiptChineseTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
        var nowComponents = DateComponents()
        nowComponents.year = 2026
        nowComponents.month = 12
        nowComponents.day = 16
        nowComponents.hour = 12
        let now = calendar.date(from: nowComponents) ?? Date()
        func hourMinute(_ text: String) -> [Int]? {
            guard let date = ReceiptOCRTextParser.extractDate(
                from: text, now: now) else { return nil }
            let parts = calendar.dateComponents(
                [.hour, .minute], from: date)
            return [parts.hour ?? -1, parts.minute ?? -1]
        }
        XCTAssertEqual(
            hourMinute("2026-12-15 下午3時30分"), [15, 30])
        XCTAssertEqual(
            hourMinute("2026-12-15 15時30分"), [15, 30])
        XCTAssertEqual(
            hourMinute("2026-12-15 下午3時半"), [15, 30])
        // 營業時間範圍唔當交易時間，跌正午。
        XCTAssertEqual(
            hourMinute("2026-12-15\n營業時間 9時至22時"), [12, 0])
    }
}
