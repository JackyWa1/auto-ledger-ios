import XCTest
@testable import AutoLedgerHK

/// Overnight round94：editor／split／voice／receipt fuzz5。
/// Round82 之後再攻新角度：金額欄貨幣標記身份（₱／RM／
/// 臺幣／美金／全形符號／尾隨正）、收據 leading-dot 金額／
/// 尾隨負號／單位尾巴／單號商戶行／序數日期／p.m. 時間、
/// 語音俾花紅 vs 收到股息方向、分拆捨入總和、編輯器
/// 貨幣代碼身份。凍結頂欄儲存接線以靜態核對為準
/// （頂欄確認掣同底部儲存掣共用 save() 同 disabled 條件）。
final class OvernightRound94EditorSplitVoiceReceiptFuzzTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    // MARK: - 金額欄貨幣標記身份

    func testAmountFieldSymbolAndAliasMarkers() {
        // ₱／₹／₫ 以前金額欄認唔到，貼入 HKD 欄靜靜雞當港幣。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("₱350", currencyCode: "PHP"),
            35_000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("₱350", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("₹60", currencyCode: "INR"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("₹60", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "₫60000", currencyCode: "VND"), 60_000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor(
                "₫60000", currencyCode: "HKD"))
        // RM／Rp 別名以前連相符欄都拒絕。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("RM60", currencyCode: "MYR"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("RM60", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "Rp60000", currencyCode: "IDR"), 60_000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor(
                "Rp60000", currencyCode: "HKD"))
    }

    func testAmountFieldChineseNameVariants() {
        // 臺幣／美金／坡幣／澳幣／泰幣／韓圜／人仔以前
        // 跌落中文 fallback，唔理欄位幣別照入數。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60臺幣", currencyCode: "TWD"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60臺幣", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60美金", currencyCode: "USD"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60美金", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60坡幣", currencyCode: "SGD"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60坡幣", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60澳幣", currencyCode: "AUD"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60澳幣", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60泰幣", currencyCode: "THB"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60泰幣", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60韓圜", currencyCode: "KRW"),
            60)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60韓圜", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60人仔", currencyCode: "CNY"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("60人仔", currencyCode: "HKD"))
    }

    func testAmountFieldFullWidthAndTrailingZheng() {
        // 全形符號／字母以前唔正規化：＄60 入 EUR 欄照入、
        // ＨＫＤ６０ 成筆拒絕。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("＄60", currencyCode: "HKD"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("＄60", currencyCode: "EUR"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("￥60", currencyCode: "JPY"),
            60)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("￥60", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "ＨＫＤ６０", currencyCode: "HKD"), 6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor(
                "ＨＫＤ６０", currencyCode: "USD"))
        // 尾隨正令後綴標記對唔上，以前唔理欄位幣別照入。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "60港幣正", currencyCode: "HKD"), 6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor(
                "60港幣正", currencyCode: "USD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(
                "60美元正", currencyCode: "USD"), 6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor(
                "60美元正", currencyCode: "HKD"))
    }

    func testAmountFieldRoundingVariants() {
        // 小數位捨入跟貨幣：HKD 半仙進位、JPY 半圓進位、
        // KWD 三位小數、細到入唔到一仙就拒絕唔入零。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60.005", currencyCode: "HKD"),
            6001)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("100.5", currencyCode: "JPY"),
            101)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("1.2345", currencyCode: "KWD"),
            1235)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("0.001", currencyCode: "HKD"))
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor(".5", currencyCode: "HKD"), 50)
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("60.", currencyCode: "HKD"),
            6000)
    }

    // MARK: - 分拆捨入總和

    func testSplitRoundingSums() {
        // 平均分拆除唔盡總和必等於總額，餘數派頭幾項。
        XCTAssertEqual(
            SplitCalculator.equalSplit(totalMinor: 100, count: 3),
            [34, 33, 33])
        XCTAssertEqual(
            SplitCalculator.equalSplit(totalMinor: 1, count: 3),
            [1, 0, 0])
        XCTAssertEqual(
            SplitCalculator.equalSplit(totalMinor: -100, count: 3)
                .reduce(0, +), -100)
        // 按比例分最大餘數法：總和等於 total、唔出負數份。
        let shares = SplitCalculator.proportionalShares(
            total: 100, partMinors: [3333, 3333, 3334], totalMinor: 10_000)
        XCTAssertEqual(shares, [33, 33, 34])
        XCTAssertEqual(shares.reduce(0, +), 100)
        let tiny = SplitCalculator.proportionalShares(
            total: 1, partMinors: [1, 1, 1], totalMinor: 3)
        XCTAssertEqual(tiny.reduce(0, +), 1)
        XCTAssertTrue(tiny.allSatisfy { $0 >= 0 })
        // AA 自己嗰份包底餘數，朋友合共欠款啱數。
        let aa = SplitCalculator.aaSplit(totalMinor: 100, people: 3)
        XCTAssertEqual(aa?.sharesMinor, [34, 33, 33])
        XCTAssertEqual(aa?.ownShareMinor, 34)
        XCTAssertEqual(aa?.owedMinor, 66)
        XCTAssertEqual(
            SplitCalculator.aaSplit(totalMinor: 101, people: 2)?
                .sharesMinor, [51, 50])
    }

    // MARK: - 語音方向

    func testVoiceDirectionPaidVsReceived() {
        // 俾出去嘅花紅／利息係支出，以前 bonus／花紅判收入。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "paid bonus five thousand dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "俾花紅員工五千蚊"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "interest paid sixty dollars"), .expense)
        // 收到利息／股息／回贈／報銷係收入，以前當支出。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "interest received sixty dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "dividend received sixty dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收到股息六十蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "cashback received sixty dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "reimbursement received sixty dollars"), .income)
        // 轉賬手續費退款係收入，手續費本身照舊支出。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "transfer fee refund sixty dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "transfer fee sixty dollars"), .expense)
        // 真花紅收入照舊。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "收到花紅五千蚊"), .income)
    }

    // MARK: - 收據 OCR 金額

    func testReceiptLeadingDotAndTrailingMinus() {
        // 省略整數位小數以前成筆抽唔到。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL .50")?.token, ".50")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL $.50")?.token, ".50")
        // 會計尾隨負號係退款，唔係支出。
        let trailing = ReceiptOCRTextParser.extractAmount(
            from: "SHOP\nTOTAL 80.00-")
        XCTAssertEqual(trailing?.token, "80.00")
        XCTAssertEqual(trailing?.isRefund, true)
        // 普通總額照舊唔係退款。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL 80.00")?.isRefund, false)
    }

    func testReceiptUnitTailNotAmount() {
        // 人數／時間／重量單位跟尾係數量唔係金額。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\n總計 3人\n總計 80")?.token, "80")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL 2 hrs\nTOTAL 80")?.token, "80")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL 80 kg\nTOTAL 42.00")?.token, "42.00")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL 2.5 kg\nTOTAL 42.00")?.token, "42.00")
        // 「80人仔」係港幣俗稱照收；英文單位唔誤傷 lunch。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "商店\n總計 80人仔")?.token, "80")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "SHOP\nTOTAL 80 lunch")?.token, "80")
    }

    func testReceiptMerchantLabelLines() {
        // 單號／枱號／收銀／分店標籤行唔係商戶名。
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["INVOICE NO: 678", "ABC CAFE", "TOTAL 42.00"]),
            "ABC CAFE")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["RECEIPT NO. 12345", "ABC CAFE"]), "ABC CAFE")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["TABLE 12", "CASHIER: AMY", "ABC CAFE"]),
            "ABC CAFE")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["枱號 12", "茶餐廳"]), "茶餐廳")
        // 冇數字／冒號嘅品牌名照收。
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["TABLE", "TOTAL 42.00"]), "TABLE")
        XCTAssertEqual(
            ReceiptOCRTextParser.merchantCandidate(
                lines: ["7-ELEVEN", "TOTAL 42.00"]), "7-ELEVEN")
    }

    func testReceiptDateVariantsAndPM() {
        let now = date(2026, 12, 20)
        // 序數日／月名縮寫點／連字號／冇「日」尾以前抽唔到。
        for text in ["15th Dec 2026", "Dec. 15, 2026",
                     "15-Dec-2026", "2026年12月15"] {
            let extracted = ReceiptOCRTextParser.extractDate(
                from: text + "\nTOTAL HK$42", now: now)
            XCTAssertEqual(
                extracted.map { calendar.component(.month, from: $0) },
                12, text)
            XCTAssertEqual(
                extracted.map { calendar.component(.day, from: $0) },
                15, text)
        }
        // p.m. 點分隔寫法以前讀做凌晨。
        let pm = ReceiptOCRTextParser.extractDate(
            from: "2026-12-15 3:30 p.m.\nTOTAL HK$42", now: now)
        XCTAssertEqual(pm.map { calendar.component(.hour, from: $0) }, 15)
        let am = ReceiptOCRTextParser.extractDate(
            from: "2026-12-15 3:30 a.m.\nTOTAL HK$42", now: now)
        XCTAssertEqual(am.map { calendar.component(.hour, from: $0) }, 3)
    }

    // MARK: - 編輯器身份

    func testEditorCurrencyAndAccountIdentity() {
        // 貨幣代碼變體正規化同 picker 清單同一身份。
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode(" hkd "), "HKD")
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode("ＪＰＹ"), "JPY")
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode(""), "")
        // 金額欄欄位幣別寫法變體都認標記身份。
        XCTAssertEqual(
            SplitCalculator.parseAmountMinor("HK$60", currencyCode: "hkd"),
            6000)
        XCTAssertNil(
            SplitCalculator.parseAmountMinor("US$60", currencyCode: "hkd"))
        // 自轉賬別名身份照擋，目的地空係轉出外部照放行。
        XCTAssertTrue(
            TransactionEditorView.isSelfTransfer(
                direction: .transfer, source: "Cash", destination: "現金"))
        XCTAssertFalse(
            TransactionEditorView.isSelfTransfer(
                direction: .transfer, source: "現金", destination: ""))
        XCTAssertFalse(
            TransactionEditorView.isSelfTransfer(
                direction: .expense, source: "現金", destination: "現金"))
    }
}
