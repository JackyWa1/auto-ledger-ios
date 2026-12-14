import XCTest
@testable import AutoLedgerHK

/// Overnight round39：交易編輯器／分拆／標籤／收據／語音審計。
/// 覆蓋語音方向誤判（income tax 等）、英文金額 cents>=100／
/// million／超大數溢出、標籤刪除包垃圾桶指紋同 model tags 欄、
/// 相片政策超大尺寸。分拆繼承收據相／原文／AI 建議、編輯頁
/// 收據 load 競態、語音錄音生命週期係 View 層，靠 parse＋
/// code review，simulator／真機先驗到。掂 UserDefaults 嘅
/// setUp 保存、tearDown 還原。
final class OvernightRound39EditorSplitTagsReceiptVoiceTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = ["allTags", "transactionTags"]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
            UserDefaults.standard.removeObject(forKey: key)
        }
        TagStore.clearMapCache()
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        TagStore.clearMapCache()
        super.tearDown()
    }

    // MARK: - 語音方向

    func testVoiceDirectionExpensePhrasesBeatIncomeKeywords() {
        // 含 income／salary／refund／收入字眼但實際係支出。
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "income tax five thousand dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "salary tax two thousand dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "non-refundable deposit five hundred dollars"),
            .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "交收入稅五千蚊"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "薪俸稅三千蚊"), .expense)
        // 真收入／轉賬照舊。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "出糧三萬蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "salary thirty thousand dollars"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "百佳退款五十九蚊"), .income)
        // 明確轉俾人行先過收入字眼。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "轉賬俾阿媽一千蚊，佢收到錢"),
            .transfer)
    }

    // MARK: - 語音英文金額

    func testVoiceEnglishCentsAtLeastOneHundred() {
        // 以前 150 cents 只食尾 50 cents；one hundred cents 回 nil。
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "candy 150 cents"), 150)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(from: "candy one hundred cents"),
            100)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "coffee 12 dollars 150 cents"), 1350)
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "candy 150 cents", fallback: "Voice entry"), "candy")
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "coffee twelve dollars one hundred cents"), 1300)
    }

    func testVoiceEnglishMillionAndBillion() {
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "salary one million dollars"), 100_000_000)
        XCTAssertEqual(
            VoiceEntryParser.amountMinor(
                from: "house two million five hundred thousand dollars"),
            250_000_000)
        XCTAssertEqual(
            VoiceEntryParser.merchantName(
                from: "salary one million dollars",
                fallback: "Voice entry"), "salary")
    }

    func testVoiceHugeArabicAmountDoesNotOverflow() {
        // 以前 Int(dollars * 100) 溢出 crash（手動輸入貼上）。
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch 99999999999999999999 dollars"))
        XCTAssertNil(VoiceEntryParser.amountMinor(
            from: "lunch 99999999999999999999 cents"))
    }

    // MARK: - 標籤刪除

    func testDeleteTagClearsFingerprintsNotPassedIn() {
        // caller 只傳未入垃圾桶嘅指紋；垃圾桶／孤兒指紋都要清。
        let visible = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD", direction: .expense,
            merchant: "甲", category: .dining,
            fingerprint: "r39-visible", source: .manual)
        let trashed = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD", direction: .expense,
            merchant: "乙", category: .dining,
            fingerprint: "r39-trashed", source: .manual)
        TagStore.setTags(["旅行", "工作"], for: visible)
        TagStore.setTags(["旅行"], for: trashed)
        TagStore.deleteTag("旅行", fingerprints: ["r39-visible"])
        XCTAssertEqual(TagStore.tags(for: visible), ["工作"])
        XCTAssertEqual(TagStore.tags(for: trashed), [])
        XCTAssertFalse(TagStore.allTags.contains("旅行"))
    }

    func testRemovingTagFromModelTagsField() {
        // JSON array 編碼（新匯出／匯入）同舊逗號分隔都要剔得走，
        // 身份去重（大小寫變體一齊走），其他標籤保留。
        let json = BackupHelper.encodeTags(["Travel", "工作"])
        let strippedJSON = TagStore.removingTag(
            "travel", fromModelTags: json)
        XCTAssertEqual(BackupHelper.decodeTags(strippedJSON), ["工作"])
        let strippedLegacy = TagStore.removingTag(
            "旅行", fromModelTags: "旅行,工作")
        XCTAssertEqual(BackupHelper.decodeTags(strippedLegacy), ["工作"])
        XCTAssertEqual(
            TagStore.removingTag("旅行", fromModelTags: "旅行"), "")
        XCTAssertEqual(TagStore.removingTag("旅行", fromModelTags: ""), "")
    }

    // MARK: - 收據相片政策

    func testCaptureImagePolicyHugeDimensions() {
        // width * height 以前 Int 乘溢出；超大尺寸要縮到政策內。
        let target = CaptureImagePolicy.targetSize(
            width: 100_000, height: 100_000)
        XCTAssertGreaterThan(target.width, 0)
        XCTAssertLessThanOrEqual(
            target.width, CaptureImagePolicy.maxDimension)
        XCTAssertLessThanOrEqual(
            target.height, CaptureImagePolicy.maxDimension)
        XCTAssertEqual(
            CaptureImagePolicy.targetSize(width: 0, height: 100).width, 0)
    }
}
