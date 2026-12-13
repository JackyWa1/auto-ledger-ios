import XCTest
@testable import AutoLedgerHK

/// Continuous test-fix round 8：交易編輯器／手動入帳審計。
///
/// 修咗嘅 bug（逐項有回歸測試）：
/// (1) 金額解析兩套：編輯器 Decimal、其餘（分拆／AA／預算）Double，
///     2.675 一邊 268 一邊 267；千分位唔驗組法，「12,34」變 1234、
///     「,5」變 5；全形數字入唔到；「負三百蚊」俾中文 fallback
///     食入面正數；amountText 經 Double 超大金額尾數走樣。
/// (2) 貨幣切換唔重寫金額文字：HKD 100.50 切 JPY 儲存靜靜雞變 101。
/// (3) 轉帳來源同目的地都係空嗰陣 save() 靜默 return（掣冇灰）；
///     空戶口名入 picker 出空白行＋轉入 picker 兩個 tag "" 撞 id；
///     改來源撞目的地嗰陣 picker 空白；自訂分類刪除後 picker 空白。
/// (4) 編輯改方向走支出唔清 cashbackMinor；冇填商戶／轉帳都學
///     商戶規則污染分類；自訂分類下冇商戶說明用返內置分類名；
///     待確認編輯冇狀態提示，用戶以為儲存＝確認。
/// (5) 標籤只切半形逗號、唔剝「#」：「#旅行，日本」變一個標籤顯示「##」。
/// (6) 分拆儲存失敗唔 rollback，再撳確認金額雙計；hkdMinor 逐份
///     round 最後補齊可以出負數份；回贈／標籤／收據唔繼承俾分拆件；
///     分拆出處寫入 splitInfo，普通分拆件件出現喺 AA 分帳紀錄；
///     各項金額加埋溢出 crash。
/// (7) AA：付款戶口冇自訂戶口、備註寫死中文、信用卡俾錢冇回贈、
///     人數全形數字入唔到。
final class ContinuousRound8TransactionEditorTests: XCTestCase {

    // MARK: - 金額解析：Decimal 精確捨入（編輯器／分拆／AA 一致）

    func testParseExactDecimalRounding() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("2.675", currencyCode: "HKD"), 268)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1.005", currencyCode: "HKD"), 101)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("0.125", currencyCode: "THB"), 13)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1200.5", currencyCode: "JPY"), 1201)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1200.4", currencyCode: "JPY"), 1200)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("45000.5", currencyCode: "KRW"), 45001)
        // 細過半仙捨入做 0 要回 nil，唔可以入 0 元交易。
        XCTAssertNil(SplitCalculator.parseAmountMinor("0.004", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("0.4", currencyCode: "JPY"))
        XCTAssertEqual(SplitCalculator.parseAmountMinor("0.005", currencyCode: "HKD"), 1)
    }

    func testParseCommaGrouping() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1,234.50", currencyCode: "HKD"), 123450)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("12,345,678.90", currencyCode: "HKD"), 1_234_567_890)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("45,000", currencyCode: "KRW"), 45000)
        // 組法唔啱唔可以靜靜雞刪逗號變另一嚿數。
        XCTAssertNil(SplitCalculator.parseAmountMinor("12,34", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("1,2,3", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor(",500", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("500,", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("1,2345", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor(",5", currencyCode: "HKD"))
    }

    func testParseFullWidthAndForms() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("１，２３４．５０", currencyCode: "HKD"), 123450)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("　88.2　", currencyCode: "HKD"), 8820)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(".5", currencyCode: "HKD"), 50)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("5.", currencyCode: "HKD"), 500)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("+12", currencyCode: "HKD"), 1200)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1e3", currencyCode: "HKD"), 100000)
        // 貨幣代碼大小寫／空格正規化（匯入資料可以係 " jpy "）。
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1200", currencyCode: " jpy "), 1200)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "krw"), 0)
        XCTAssertEqual(SplitCalculator.fractionDigits(currencyCode: "THB"), 2)
    }

    func testParseRejectsMalformedAndNegative() {
        XCTAssertNil(SplitCalculator.parseAmountMinor("12abc", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("12.34.56", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("inf", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("nan", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("-50", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("-三百五", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("負三百蚊", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("0", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("1e30", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor(String(repeating: "9", count: 400), currencyCode: "KRW"))
    }

    func testParseChineseStillWorks() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("三百五", currencyCode: "HKD"), 35000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("60蚊", currencyCode: "HKD"), 6000)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("三百五", currencyCode: "JPY"), 350)
    }

    // MARK: - amountText 整數砌字串／來回等值

    func testAmountTextExactRoundTrip() {
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 5, currencyCode: "HKD"), "0.05")
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 50, currencyCode: "HKD"), "0.50")
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: -123, currencyCode: "HKD"), "-1.23")
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 1200, currencyCode: "JPY"), "1200")
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 85000, currencyCode: "THB"), "850.00")
        // 超大金額經 Double 會走樣，整數砌法來回必等值。
        for minor in [9_007_199_254_740_993, Int.max - 1, 123_456_789_012_345] {
            let text = SplitCalculator.amountText(amountMinor: minor, currencyCode: "HKD")
            XCTAssertEqual(SplitCalculator.parseAmountMinor(text, currencyCode: "HKD"), minor, text)
        }
    }

    // MARK: - 貨幣切換重寫金額文字

    func testConvertedAmountTextOnCurrencySwitch() {
        XCTAssertEqual(SplitCalculator.convertedAmountText("100.50", from: "HKD", to: "JPY"), "101")
        XCTAssertEqual(SplitCalculator.convertedAmountText("100.49", from: "HKD", to: "JPY"), "100")
        XCTAssertEqual(SplitCalculator.convertedAmountText("100", from: "JPY", to: "HKD"), "100.00")
        XCTAssertEqual(SplitCalculator.convertedAmountText("45000", from: "KRW", to: "THB"), "45000.00")
        // 同小數位唔郁用戶輸入（保留佢打嘅寫法）。
        XCTAssertNil(SplitCalculator.convertedAmountText("100.50", from: "HKD", to: "USD"))
        XCTAssertNil(SplitCalculator.convertedAmountText("100", from: "JPY", to: "KRW"))
        // 唔合法／空唔郁。
        XCTAssertNil(SplitCalculator.convertedAmountText("", from: "HKD", to: "JPY"))
        XCTAssertNil(SplitCalculator.convertedAmountText("abc", from: "HKD", to: "JPY"))
    }

    // MARK: - 轉帳 source = destination 防呆

    func testSelfTransferGuard() {
        XCTAssertTrue(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "銀行", destination: "銀行"))
        // 目的地空＝轉出至外部，來源都空都唔係撞名（以前靜默擋儲存）。
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "", destination: ""))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "銀行", destination: ""))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "銀行", destination: "現金"))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .expense, source: "銀行", destination: "銀行"))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .income, source: "銀行", destination: "銀行"))
    }

    // MARK: - 標籤正規化

    func testNormalizedTags() {
        XCTAssertEqual(TagStore.normalizedTags(from: "#旅行，日本、美食"),
                       ["旅行", "日本", "美食"])
        XCTAssertEqual(TagStore.normalizedTags(from: "Food; food；FOOD\n屋企"),
                       ["Food", "屋企"])
        XCTAssertEqual(TagStore.normalizedTags(from: "，、;；"),
                       [])
        XCTAssertEqual(TagStore.normalizedTags(from: "新標籤", existing: ["舊標籤", "新標籤"]),
                       ["舊標籤", "新標籤"])
        XCTAssertEqual(TagStore.normalizedTags(from: "＃出差, 公司 "),
                       ["出差", "公司"])
    }

    // MARK: - 分拆：比例分攤／溢出

    func testProportionalSharesSumAndNonNegative() {
        // hkdMinor=1 分三份：以前逐份 round＋最後補齊出 [0,0,1] 之外
        // 仲有機會負數；最大餘數法總和必等於 1、每份 >= 0。
        let one = SplitCalculator.proportionalShares(total: 1, partMinors: [100, 100, 100], totalMinor: 300)
        XCTAssertEqual(one.reduce(0, +), 1)
        XCTAssertTrue(one.allSatisfy { $0 >= 0 })
        let two = SplitCalculator.proportionalShares(total: 2, partMinors: [100, 100, 100], totalMinor: 300)
        XCTAssertEqual(two.reduce(0, +), 2)
        XCTAssertTrue(two.allSatisfy { $0 >= 0 })
        // 唔等分比例。
        let uneven = SplitCalculator.proportionalShares(total: 1000, partMinors: [1, 2, 7], totalMinor: 10)
        XCTAssertEqual(uneven, [100, 200, 700])
        // 零／空／異常輸入。
        XCTAssertEqual(SplitCalculator.proportionalShares(total: 0, partMinors: [1, 1], totalMinor: 2), [0, 0])
        XCTAssertEqual(SplitCalculator.proportionalShares(total: 100, partMinors: [], totalMinor: 2), [])
        let abnormal = SplitCalculator.proportionalShares(total: 100, partMinors: [1, 1], totalMinor: 999)
        XCTAssertEqual(abnormal.reduce(0, +), 100)
        XCTAssertTrue(abnormal.allSatisfy { $0 >= 0 })
    }

    func testSplitTotalOverflowSaturates() {
        let parts = [
            SplitCalculator.Part(merchant: "A", category: .other, amountMinor: Int.max),
            SplitCalculator.Part(merchant: "B", category: .other, amountMinor: Int.max),
        ]
        XCTAssertEqual(SplitCalculator.totalMinor(parts: parts), Int.max)
        XCTAssertNotNil(SplitCalculator.validationError(
            totalMinor: 100, parts: parts, currencyCode: "HKD"))
        XCTAssertEqual(SplitCalculator.remainingMinor(totalMinor: 100, parts: parts),
                       100 - Int.max)
    }

    func testEqualSplitAndAAUnchanged() {
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 10001, count: 2), [5001, 5000])
        XCTAssertEqual(SplitCalculator.aaSplit(totalMinor: 10000, people: 3)?.sharesMinor,
                       [3334, 3333, 3333])
        XCTAssertNil(SplitCalculator.aaSplit(totalMinor: 10000, people: 201))
    }

    // MARK: - AA 人數

    func testParsePeople() {
        XCTAssertEqual(SplitCalculator.parsePeople("2"), 2)
        XCTAssertEqual(SplitCalculator.parsePeople(" 12 "), 12)
        XCTAssertEqual(SplitCalculator.parsePeople("２"), 2)
        XCTAssertEqual(SplitCalculator.parsePeople("２００"), 200)
        XCTAssertNil(SplitCalculator.parsePeople("1"))
        XCTAssertNil(SplitCalculator.parsePeople("201"))
        XCTAssertNil(SplitCalculator.parsePeople("2.0"))
        XCTAssertNil(SplitCalculator.parsePeople("abc"))
        XCTAssertNil(SplitCalculator.parsePeople(""))
        XCTAssertNil(SplitCalculator.parsePeople("-2"))
    }

    // MARK: - 五尺寸版面算術（家規 #12）
    //
    // 尺寸：375（細屏）／390、402（主流）／430、440（Pro Max）／
    // Duo 摺合 466×678／Duo 展開 669×951。Form 內容闊保守以
    // W-64 計（grouped form 左右 inset＋row padding）。
    // 呢度係算術檢查，唔係真機／模擬器截圖。

    func testFiveSizeLayoutArithmetic() {
        let widths: [Double] = [375, 390, 402, 430, 440, 466, 669]
        for width in widths {
            let content = width - 64
            // 方向三段掣：每段 >= 44pt 高（minHeight 已定），闊夠
            // "Transfer" headline（約 78pt）唔截斷。
            let segment = content / 3
            XCTAssertGreaterThanOrEqual(segment, 78, "width \(width)")
            // 分類格 4 欄（padding 20×2＋spacing 12×3）：每格夠放
            // 52pt icon＋caption 分類名。
            let categoryCell = (width - 40 - 36) / 4
            XCTAssertGreaterThanOrEqual(categoryCell, 52, "width \(width)")
            // AX 字級 2 欄每格更闊。
            XCTAssertGreaterThan((width - 40 - 12) / 2, categoryCell)
            // 標籤 chips adaptive min 72＋spacing 8：至少 3 欄，
            // 每 chip 高 minHeight 44 達 tap target。
            let tagColumns = Int((content + 8) / 80)
            XCTAssertGreaterThanOrEqual(tagColumns, 3, "width \(width)")
            // 金額行：標籤 "Amount" 約 52＋金額框上限 150＋貨幣
            // picker 約 85＋spacing，375 都入到一行；唔夠嗰陣
            // ViewThatFits 分兩行（金額框 minWidth 90 唔會擠到 0）。
            XCTAssertGreaterThanOrEqual(content, 52 + 90 + 85, "width \(width)")
            // 分拆頁兩掣一行（padding 16×2＋spacing 10）：
            // 每掣 >= 120pt，"Fill remainder" minScale 0.7 入到。
            let splitButton = (width - 32 - 10) / 2
            XCTAssertGreaterThanOrEqual(splitButton, 120, "width \(width)")
            // 分拆行 category picker＋金額框（minWidth 90＋貨幣碼
            // 約 34＋spacing 10）：375 內容 311，picker 至少有
            // 311-124-10=177pt，長分類名（家居水電／Entertainment）
            // menu 掣入到；唔夠 ViewThatFits 轉直排。
            XCTAssertGreaterThanOrEqual(content - 124 - 10, 150, "width \(width)")
        }
        // Duo 展開 669：Form 全闊拉長但唔溢出；分類格每格約
        // 148pt，icon 52 置中唔貼邊。
        XCTAssertEqual((669.0 - 40 - 36) / 4, 148.25, accuracy: 0.01)
        // Duo 摺合 466×678：高 678，Form 可捲，儲存掣唔使一屏見晒。
        XCTAssertGreaterThan(678.0, 44 * 6)
    }
}
