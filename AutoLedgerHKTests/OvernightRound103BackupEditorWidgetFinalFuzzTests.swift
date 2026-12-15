import XCTest
@testable import AutoLedgerHK

/// Overnight round103：backup／editor／widget final fuzz
/// （接 round93 備份 fuzz7、round94 編輯器 fuzz5、
/// round95 widget fuzz6）。
/// - RecordSuccessToast identifier 超長／不安全
///   fingerprint 未跟 round95 hash（殘餘）。
/// - 收據英文標籤子字串（TOTALLY／TOTAL FITNESS）、
///   付款方式卡尾號、積分尾巴覆寫真總額。
/// - detectCurrency「YOU WON」／「POUNDS OF」誤判。
/// - 語音俾人工／出糧俾員工／花紅稅判收入。
/// - CSV 金額尾隨正／整計壞行。
final class OvernightRound103BackupEditorWidgetFinalFuzzTests:
    XCTestCase {

    func testToastIdentifierHashesUnsafeFingerprint() {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let longID = RecordSuccessToast.notificationIdentifier(
            fingerprint: String(repeating: "a", count: 300),
            createdAt: created)
        XCTAssertLessThanOrEqual(longID.count, 60)
        let unsafeID = RecordSuccessToast.notificationIdentifier(
            fingerprint: "abc def\nghi", createdAt: created)
        XCTAssertFalse(unsafeID.contains(" "))
        XCTAssertFalse(unsafeID.contains("\n"))
        // 正常 fingerprint identifier 完全不變。
        XCTAssertEqual(
            RecordSuccessToast.notificationIdentifier(
                fingerprint: "watch-ABC", createdAt: created),
            "record-success-watch-ABC-1700000000")
    }

    func testReceiptLabelBoundariesAndTails() {
        func token(_ text: String) -> String? {
            ReceiptOCRTextParser.extractAmount(from: text)?.token
        }
        XCTAssertEqual(token("TOTALLY BAKERY 500\nITEM 80.00"), "80.00")
        XCTAssertEqual(
            token("TOTAL FITNESS MEMBERSHIP 500\nITEM 80.00"), "80.00")
        XCTAssertEqual(
            token("ITEM 80.00\nPAYMENT METHOD: VISA 1234"), "80.00")
        XCTAssertEqual(
            token("貨品 80.00\n付款方式：信用卡 1234"), "80.00")
        XCTAssertEqual(token("TOTAL 80.00 POINTS EARNED 500"), "80.00")
        XCTAssertEqual(token("總計 80.00 積分 500"), "80.00")
        // 合法標籤寫法照收。
        XCTAssertEqual(token("TOTAL 80"), "80")
        XCTAssertEqual(token("TOTAL PRICE: 80"), "80")
        XCTAssertEqual(token("AMOUNT PAID 80"), "80")
        XCTAssertEqual(token("TOTAL HKD 80"), "80")
        XCTAssertEqual(token("PAYMENT 80"), "80")
        XCTAssertEqual(token("SUBTOTAL 100.00\nTOTAL 90.00"), "90.00")
    }

    func testDetectCurrencyVerbAndWeightGuards() {
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(
                from: "YOU WON 500 POINTS\nTOTAL $80.00"), "HKD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(
                from: "TOTAL 50000 WON"), "KRW")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(
                from: "2 POUNDS OF APPLES\nTOTAL $80.00"), "HKD")
        XCTAssertEqual(
            ReceiptOCRTextParser.detectCurrency(
                from: "TOTAL 50 POUNDS"), "GBP")
    }

    func testVoicePayingSalaryIsExpense() {
        XCTAssertEqual(
            VoiceEntryParser.direction(
                from: "paid salary fifty thousand dollars"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "bonus tax five hundred dollars"),
            .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "俾人工五萬蚊"), .expense)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "出糧俾員工五萬蚊"), .expense)
        // 收到人工照舊收入。
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "公司出糧俾我五萬蚊"), .income)
        XCTAssertEqual(
            VoiceEntryParser.direction(from: "salary received"), .income)
    }

    func testCSVAmountTrailingZheng() {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("128港幣正", currencyCode: "HKD"),
            12800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("128美元正", currencyCode: "USD"),
            12800)
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("128元整", currencyCode: "HKD"),
            12800)
        // 標記貨幣唔符照拒，唔俾尾隨正繞過把關。
        XCTAssertNil(
            ChingCSVImporter.minorUnits("128美元正", currencyCode: "HKD"))
        XCTAssertEqual(
            ChingCSVImporter.minorUnits("128.50", currencyCode: "HKD"),
            12850)
    }
}
