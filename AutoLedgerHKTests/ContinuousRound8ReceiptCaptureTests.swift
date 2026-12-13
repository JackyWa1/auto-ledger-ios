import XCTest
import AVFoundation
import UIKit
@testable import AutoLedgerHK

/// Continuous test-fix round 8：收據 OCR／見圖／語音入帳審計（合成資料）。
///
/// 修咗嘅 bug（逐項有回歸測試）：
/// (1) OCR 金額：點式日期「2026.12.13」當 $2026.12、「$59.5」讀做 $59、
///     全形數字唔認、退款負數當支出、小計大過折扣後總計揀錯、
///     百分比當金額、EUR 歐洲格式、超大金額唔封頂。
/// (2) OCR 幣別子字串誤判（EUROPE→EUR）、NT$/S$/A$ 俾通用 $ 搶走；
///     日期拎到期日、未來年份照入、PM 時間讀錯、營業時間當交易時間；
///     轉賬收款人連標籤字入商戶名；商戶名盲拎第一行（地址／電話）。
/// (3) 語音：英文金額講法解唔到、商戶名剩「lunch dollars」、
///     出糧／退款一律當支出。
/// (4) Gemini：currency 缺失但 amount 帶 NT$ 標記當港幣、
///     數字金額 59.005 四捨五入、空草稿扮「辨識完成」、
///     所有失敗一律標籤做網絡問題（429／401／被擋分唔開）。
/// (5) 相片儲存：縮圖 renderer 冇 set scale=1（@3x 變 4800px）、
///     編輯頁存原圖入 UserDefaults、長收據按最長邊壓到睇唔清；
///     OCR／語音雙擊入兩筆冇去重守衛；相機權限拒絕開黑屏。
final class ContinuousRound8ReceiptCaptureTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components) ?? .distantPast
    }

    // MARK: - OCR 金額

    func testOCRDottedDateNotAmount() {
        let text = "百佳超級市場\n2026.12.13\n總計 HK$88.50"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: text)?.token, "88.50")
        // 冇總計標籤嗰陣，日期都唔可以俾後備邏輯揀中。
        let noLabel = "咖啡店\n2026.12.13\nHK$42.00"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: noLabel)?.token, "42.00")
        let slashDate = "咖啡店\n2026/12/13 13:30\nHK$42"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: slashDate)?.token, "42")
    }

    func testOCROneDecimalAndFullWidth() {
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(from: "茶餐廳\n總計 $59.5")?.token, "59.5")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(from: "茶餐廳\n總計：＄１２３．４５")?.token,
            "123.45")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(from: "超市\n合計 １，２３４")?.token, "1,234")
    }

    func testOCRRefundNegative() {
        let bracket = ReceiptOCRTextParser.extractAmount(from: "百佳\n退款總額 (59.00)")
        XCTAssertEqual(bracket?.token, "59.00")
        XCTAssertEqual(bracket?.isRefund, true)
        let minus = ReceiptOCRTextParser.extractAmount(from: "百佳\n總計 -59.00")
        XCTAssertEqual(minus?.isRefund, true)
        let normal = ReceiptOCRTextParser.extractAmount(from: "百佳\n總計 59.00")
        XCTAssertEqual(normal?.isRefund, false)
    }

    func testOCRTotalBeatsSubtotalAndChange() {
        // 小計 100、折扣後總計 90：以前揀最大入 100。
        let discounted = "百佳\n小計 100.00\n折扣 -10.00\n總計 90.00"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: discounted)?.token, "90.00")
        // 英文 SUBTOTAL 唔好俾 TOTAL 食中。
        let english = "Store\nSUBTOTAL 100.00\nTOTAL 90.00"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: english)?.token, "90.00")
        // 總計同找續同一行。
        let change = "茶餐廳\n總計 HK$88.00 找續 HK$12.00"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: change)?.token, "88.00")
    }

    func testOCRPercentAndReferenceNotAmount() {
        let text = "餐廳\n服務費 10.00%\n參考編號 2633905140974\n總計 HK$110.00"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: text)?.token, "110.00")
        // 只有百分比冇金額：唔好亂入。
        XCTAssertNil(ReceiptOCRTextParser.extractAmount(from: "全場 50.00% OFF"))
    }

    func testOCREuropeanAmountAndCap() {
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "Cafe\nTOTAL 1.234,56", currencyCode: "EUR")?.token, "1234.56")
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "Cafe\nTOTAL 12,34", currencyCode: "EUR")?.token, "12.34")
        // EUR 收據用美式格式都唔好讀錯。
        XCTAssertEqual(
            ReceiptOCRTextParser.extractAmount(
                from: "Cafe\nTOTAL 1,234.56", currencyCode: "EUR")?.token, "1,234.56")
        // 超過上限嘅誤讀金額拒絕。
        XCTAssertNil(ReceiptOCRTextParser.extractAmount(
            from: "商店\n總計 HK$99999999999.99"))
    }

    func testOCRTransferAmountLabel() {
        let slip = "即時轉賬\n收款人：陳大文\n轉賬金額 HK$1,000.00\n參考編號 123456789"
        XCTAssertEqual(ReceiptOCRTextParser.extractAmount(from: slip)?.token, "1,000.00")
    }

    // MARK: - OCR 幣別

    func testOCRCurrencyTokenBoundary() {
        // 子字串唔係幣別代碼。
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "EUROPEAN BAKERY\n總計 $50.00"), "HKD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "AUDI CAFE\n總計 $50.00"), "HKD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "Cafe\nTOTAL EUR 50.00"), "EUR")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "台北餐廳\n總計 NT$350"), "TWD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "新加坡餐廳\n總計 S$50.00"), "SGD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "澳門餐廳\n總計 MOP 100.00"), "MOP")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "百佳\n總計 HK$88.00"), "HKD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(from: "商店\n總計 人民幣 100元"), "CNY")
    }

    // MARK: - OCR 日期

    func testOCRDateSkipsExpiryAndFuture() {
        let now = date(2026, 12, 13)
        let expiryFirst = "有效期至 2027-12-31\n交易日期 2026-12-10 13:30\n總計 HK$100"
        let found = ReceiptOCRTextParser.extractDate(from: expiryFirst, now: now)
        XCTAssertEqual(found.map { calendar.component(.day, from: $0) }, 10)
        XCTAssertEqual(found.map { calendar.component(.hour, from: $0) }, 13)
        // 未來年份誤讀唔入帳。
        XCTAssertNil(ReceiptOCRTextParser.extractDate(
            from: "商店\n2999-12-31\n總計 HK$100", now: now))
        // 2 月 30 日唔存在。
        XCTAssertNil(ReceiptOCRTextParser.extractDate(
            from: "商店\n2026-02-30\n總計 HK$100", now: now))
        // 點式同日月年格式。
        XCTAssertEqual(ReceiptOCRTextParser.extractDate(
            from: "商店\n2026.12.10\n總計 HK$100", now: now)
            .map { calendar.component(.day, from: $0) }, 10)
        XCTAssertEqual(ReceiptOCRTextParser.extractDate(
            from: "Shop\n10/12/2026\nTOTAL HK$100", now: now)
            .map { calendar.component(.month, from: $0) }, 12)
    }

    func testOCRDateTimeMeridiemAndOpeningHours() {
        let now = date(2026, 12, 13)
        let pm = ReceiptOCRTextParser.extractDate(
            from: "咖啡店\n2026-12-10 03:30 PM\n總計 HK$42", now: now)
        XCTAssertEqual(pm.map { calendar.component(.hour, from: $0) }, 15)
        let afternoon = ReceiptOCRTextParser.extractDate(
            from: "咖啡店\n2026年12月10日 下午3:30\n總計 HK$42", now: now)
        XCTAssertEqual(afternoon.map { calendar.component(.hour, from: $0) }, 15)
        // 營業時間範圍唔係交易時間；同行冇時間就用正午。
        let opening = ReceiptOCRTextParser.extractDate(
            from: "營業時間 09:00-22:00\n2026-12-10\n總計 HK$42", now: now)
        XCTAssertEqual(opening.map { calendar.component(.hour, from: $0) }, 12)
    }

    // MARK: - OCR 轉賬／商戶名

    func testOCRTransferCounterparty() {
        let colon = ReceiptOCRTextParser.detectTransfer(
            from: "即時轉賬\n收款人：陳大文\n轉賬金額 HK$1,000")
        XCTAssertTrue(colon.isTransfer)
        XCTAssertEqual(colon.counterparty, "陳大文")

        let slash = ReceiptOCRTextParser.detectTransfer(
            from: "轉數快\n收款人 / 賬戶 LIAN J\n金額 HK$500")
        XCTAssertEqual(slash.counterparty, "LIAN J")

        let nextLine = ReceiptOCRTextParser.detectTransfer(
            from: "轉賬\n收款人\n陳大文\n金額 HK$500")
        XCTAssertEqual(nextLine.counterparty, "陳大文")

        let english = ReceiptOCRTextParser.detectTransfer(
            from: "Fund Transfer\nPayee: John Chan\nAmount HK$500")
        XCTAssertTrue(english.isTransfer)
        XCTAssertEqual(english.counterparty, "John Chan")

        // 普通收據唔係轉賬。
        XCTAssertFalse(ReceiptOCRTextParser.detectTransfer(
            from: "百佳\n總計 HK$88").isTransfer)
    }

    func testOCRMerchantCandidateSkipsJunkLines() {
        XCTAssertEqual(ReceiptOCRTextParser.merchantCandidate(lines: [
            "收據", "地址：尖沙咀廣東道 1 號", "電話 2123 4567",
            "百佳超級市場", "總計 HK$88.00"
        ]), "百佳超級市場")
        XCTAssertEqual(ReceiptOCRTextParser.merchantCandidate(lines: [
            "2026-12-10 13:30", "茶餐廳", "總計 HK$59.00"
        ]), "茶餐廳")
        XCTAssertNil(ReceiptOCRTextParser.merchantCandidate(lines: [
            "收據", "2026-12-10", "總計 HK$59.00"
        ]))
    }

    // MARK: - 語音

    func testVoiceEnglishAmounts() {
        XCTAssertEqual(VoiceEntryParser.amountMinor(from: "lunch sixty dollars"), 6000)
        XCTAssertEqual(VoiceEntryParser.amountMinor(from: "lunch sixty-five dollars"), 6500)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "dinner one hundred and twenty dollars"),
            12000)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "coffee twelve dollars fifty cents"), 1250)
        XCTAssertEqual(VoiceEntryParser.amountMinor(from: "bus 12 dollars 50 cents"), 1250)
        XCTAssertEqual(VoiceEntryParser.amountMinor(from: "candy fifty cents"), 50)
        // 中文講法照舊。
        XCTAssertEqual(VoiceEntryParser.amountMinor(from: "食飯六十蚊"), 6000)
        XCTAssertEqual(VoiceEntryParser.amountMinor(from: "搭車十二蚊五毫"), 1250)
    }

    func testVoiceMerchantStripsEnglishAmount() {
        XCTAssertEqual(
            VoiceEntryParser.merchantName(from: "lunch sixty dollars", fallback: "Voice entry"),
            "lunch")
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "paid sixty dollars for lunch", fallback: "Voice entry"),
            "lunch")
        XCTAssertEqual(
            VoiceEntryParser.merchantName(from: "食飯六十蚊", fallback: "語音入帳"),
            "食飯")
        // 單字單位商戶名唔誤刪。
        XCTAssertEqual(
            VoiceEntryParser.merchantName(from: "百佳一百蚊", fallback: "語音入帳"),
            "百佳")
        XCTAssertEqual(
            VoiceEntryParser.merchantName(from: "六十蚊", fallback: "語音入帳"),
            "語音入帳")
    }

    func testVoiceDirection() {
        XCTAssertEqual(VoiceEntryParser.direction(from: "出糧三萬蚊"), .income)
        XCTAssertEqual(VoiceEntryParser.direction(from: "百佳退款五十九蚊"), .income)
        XCTAssertEqual(VoiceEntryParser.direction(from: "salary thirty thousand dollars"),
                       .income)
        XCTAssertEqual(VoiceEntryParser.direction(from: "轉賬俾阿媽一千蚊"), .transfer)
        XCTAssertEqual(VoiceEntryParser.direction(from: "食飯六十蚊"), .expense)
    }

    // MARK: - Gemini 草稿

    func testGeminiCurrencyFromAmountMarker() {
        let twd = GeminiReceiptParser.parse(
            #"{"merchant":"台北餐廳","amount":"NT$350"}"#)
        XCTAssertEqual(twd?.currencyCode, "TWD")
        XCTAssertEqual(twd?.amountMinor, 35000)
        let sgd = GeminiReceiptParser.parse(
            #"{"merchant":"新加坡餐廳","amount":"S$50.00"}"#)
        XCTAssertEqual(sgd?.currencyCode, "SGD")
        // currency 欄有值嗰陣以佢為準。
        let explicit = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"NT$350","currency":"HKD"}"#)
        XCTAssertEqual(explicit?.currencyCode, "HKD")
    }

    func testGeminiNumericAmountFractionValidation() {
        // 59.005 唔四捨五入做 59.01。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":59.005,"currency":"HKD"}"#)?.amountMinor)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":59.5,"currency":"HKD"}"#)?.amountMinor, 5950)
        // JPY 非零小數拒絕，.00 照收。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":1200.5,"currency":"JPY"}"#)?.amountMinor)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":1200.0,"currency":"JPY"}"#)?.amountMinor, 1200)
    }

    func testGeminiEmptyDraftDetection() {
        let empty = GeminiReceiptParser.parse(
            #"{"merchant":null,"amount":null,"currency":"HKD","date":null}"#)
        XCTAssertEqual(empty?.isEmptyDraft, true)
        let real = GeminiReceiptParser.parse(
            #"{"merchant":"百佳","amount":88,"currency":"HKD"}"#)
        XCTAssertEqual(real?.isEmptyDraft, false)
    }

    func testGeminiVisionResponseClassification() {
        let ok = #"{"candidates":[{"content":{"parts":[{"text":"{\"merchant\":\"百佳\"}"}]}}]}"#
        XCTAssertEqual(
            GeminiVisionResponseParser.parse(data: Data(ok.utf8), statusCode: 200),
            .success("{\"merchant\":\"百佳\"}"))
        XCTAssertEqual(
            GeminiVisionResponseParser.parse(data: Data(), statusCode: 429),
            .httpError(429))
        XCTAssertEqual(
            GeminiVisionResponseParser.parse(data: Data(), statusCode: 403),
            .httpError(403))
        let blocked = #"{"promptFeedback":{"blockReason":"SAFETY"}}"#
        XCTAssertEqual(
            GeminiVisionResponseParser.parse(data: Data(blocked.utf8), statusCode: 200),
            .blocked)
        let safetyFinish = #"{"candidates":[{"finishReason":"SAFETY","content":{"parts":[]}}]}"#
        XCTAssertEqual(
            GeminiVisionResponseParser.parse(data: Data(safetyFinish.utf8), statusCode: 200),
            .blocked)
        XCTAssertEqual(
            GeminiVisionResponseParser.parse(data: Data("{}".utf8), statusCode: 200),
            .empty)
        XCTAssertEqual(
            GeminiVisionResponseParser.parse(data: Data("唔係 JSON".utf8), statusCode: 200),
            .malformed)
    }

    // MARK: - 相片政策／去重守衛／權限

    func testCaptureImagePolicy() {
        // 普通相：像素總量封頂。
        let photo = CaptureImagePolicy.targetSize(width: 4032, height: 3024)
        XCTAssertLessThanOrEqual(photo.width * photo.height,
                                 CaptureImagePolicy.maxPixels + photo.width)
        XCTAssertLessThan(photo.width, 4032)
        // 長收據：唔好按最長邊壓到闊得返百幾 px 睇唔清。
        let longReceipt = CaptureImagePolicy.targetSize(width: 1000, height: 8000)
        XCTAssertGreaterThan(longReceipt.width, 400)
        XCTAssertLessThanOrEqual(longReceipt.width * longReceipt.height,
                                 CaptureImagePolicy.maxPixels + longReceipt.width)
        // 細相唔放大。
        let small = CaptureImagePolicy.targetSize(width: 800, height: 600)
        XCTAssertEqual(small.width, 800)
        XCTAssertEqual(small.height, 600)
        XCTAssertTrue(CaptureImagePolicy.isAcceptableByteCount(1_000_000))
        XCTAssertFalse(CaptureImagePolicy.isAcceptableByteCount(2_000_000))
        XCTAssertFalse(CaptureImagePolicy.isAcceptableByteCount(0))
    }

    func testReceiptImageProcessorPixelSize() {
        // renderer scale=1：4000x3000 入，像素尺寸跟政策，唔係 @3x 放大。
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(
            size: CGSize(width: 4000, height: 3000), format: format).image { context in
                UIColor.brown.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
            }
        guard let jpeg = ReceiptImageProcessor.jpegData(from: source),
              let decoded = UIImage(data: jpeg),
              let cgImage = decoded.cgImage else {
            XCTFail("縮圖失敗")
            return
        }
        XCTAssertLessThanOrEqual(cgImage.width * cgImage.height,
                                 CaptureImagePolicy.maxPixels + cgImage.width)
        XCTAssertTrue(CaptureImagePolicy.isAcceptableByteCount(jpeg.count))
    }

    func testCaptureSaveGuard() {
        var guardState = CaptureSaveGuard()
        let signature = CaptureSaveGuard.signature(
            merchant: "百佳", amountMinor: 8800, currencyCode: "HKD",
            date: date(2026, 12, 13), direction: .expense)
        XCTAssertFalse(guardState.alreadySaved(signature))
        guardState.markSaved(signature)
        XCTAssertTrue(guardState.alreadySaved(signature))
        // 改咗金額（真係第二筆）簽名唔同，入得。
        let second = CaptureSaveGuard.signature(
            merchant: "百佳", amountMinor: 9000, currencyCode: "HKD",
            date: date(2026, 12, 13), direction: .expense)
        XCTAssertFalse(guardState.alreadySaved(second))
        guardState.reset()
        XCTAssertFalse(guardState.alreadySaved(signature))
    }

    func testCameraPermissionAction() {
        XCTAssertEqual(CameraPermissionAction.action(for: .authorized), .presentCamera)
        XCTAssertEqual(CameraPermissionAction.action(for: .notDetermined), .presentCamera)
        XCTAssertEqual(CameraPermissionAction.action(for: .denied), .showDeniedMessage)
        XCTAssertEqual(CameraPermissionAction.action(for: .restricted), .showDeniedMessage)
    }
}
