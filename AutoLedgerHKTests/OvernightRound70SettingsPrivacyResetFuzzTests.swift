import XCTest
@testable import AutoLedgerHK

/// Overnight round70 settings/privacy/reset fuzz3（本地，未 push）。
/// 前兩輪：round35 audit、round47 fuzz2。今輪專攻新寫法變體：
/// 全形／中文設定值、遮罩新分隔符同貨幣寫法、顯示貨幣
/// Picker 包唔到備份還原貨幣、生物辨識鎖開關冇驗證、
/// 重置確認新不可見字元。
final class OvernightRound70SettingsPrivacyResetFuzzTests: XCTestCase {

    // MARK: 設定值變體

    func testLanguageFullwidthAndChineseVariants() {
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("ｅｎ"), "en")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("en\u{200B}"), "en")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("中文"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("yue-HK"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("fr"), "system")
    }

    func testAppearanceChineseAndAutoVariants() {
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance("ｌｉｇｈｔ"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance("淺色"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance("深色"), "dark")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance("跟隨系統"), "system")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance("auto"), "system")
        XCTAssertTrue(SettingsValuePolicy.isRecognizedAppearance("淺色"))
        XCTAssertTrue(SettingsValuePolicy.isRecognizedAppearance("auto"))
        XCTAssertFalse(SettingsValuePolicy.isRecognizedAppearance("purple"))
    }

    func testDateFormatPatternVariants() {
        XCTAssertEqual(
            SettingsValuePolicy.canonicalDateFormat("ｓｌａｓｈ－ｙｍｄ"),
            "slash-ymd")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalDateFormat("yyyy/mm/dd"), "slash-ymd")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalDateFormat("dd/mm/yyyy"), "slash-dmy")
        XCTAssertTrue(SettingsValuePolicy.isRecognizedDateFormat("yyyy/mm/dd"))
        XCTAssertEqual(
            SettingsValuePolicy.canonicalDateFormat("garbage"), "default")
    }

    // MARK: 顯示貨幣 Picker

    func testDisplayCurrencyPickerIncludesCurrentCode() {
        // 備份白名單認 AUD 等貨幣，Picker 以前得九個 tag，
        // 還原完 Picker 空白唔知顯示緊邊種貨幣。
        XCTAssertTrue(
            DisplayCurrencyPickerPolicy.codes(current: "AUD").contains("AUD"))
        XCTAssertTrue(
            DisplayCurrencyPickerPolicy.codes(current: "aud").contains("AUD"))
        XCTAssertEqual(
            DisplayCurrencyPickerPolicy.codes(current: "HKD")
                .filter { $0 == "HKD" }.count, 1)
        XCTAssertFalse(
            DisplayCurrencyPickerPolicy.codes(current: "garbage!!")
                .contains("garbage!!"))
    }

    // MARK: 隱藏結餘遮罩新寫法

    func testMaskedTextNewWritingsDoNotLeakDigits() {
        let cases = [
            "總額 HKD:\t128.50", "總額 HKD\u{00A0}128.50",
            "總額 HK $128.50", "總額 RM128.50", "總額 Rp128000",
            "總額 ₹128", "總額 ₱128", "總額 HKD 1'234.50",
            "總額 HKD 1_234.50", "總額 HKD 1 234.50",
            "每人 128 dollars", "總額 HKD −128.50",
            "總額 HKD128.50-"
        ]
        for text in cases {
            let masked = FeatureStore.maskedText(text, hideBalances: true)
            XCTAssertFalse(
                masked.unicodeScalars.contains {
                    CharacterSet.decimalDigits.contains($0)
                },
                "\(text) -> \(masked)")
        }
    }

    func testMaskedTextChineseNumeralAmounts() {
        XCTAssertFalse(
            FeatureStore.maskedText("總額 港幣一百二十八元", hideBalances: true)
                .contains("一百"))
        XCTAssertFalse(
            FeatureStore.maskedText("總額 一百二十八蚊", hideBalances: true)
                .contains("一百"))
    }

    func testMaskedTextControlsStayReadable() {
        XCTAssertEqual(
            FeatureStore.maskedText("共 3 筆", hideBalances: true), "共 3 筆")
        XCTAssertEqual(
            FeatureStore.maskedText("Dec 12, 2026", hideBalances: true),
            "Dec 12, 2026")
        XCTAssertEqual(
            FeatureStore.maskedText("一田百貨", hideBalances: true), "一田百貨")
        XCTAssertEqual(
            FeatureStore.maskedText("HKD 128", hideBalances: true), "****")
    }

    func testMaskedRawChineseNumeralWithCurrencyPrefix() {
        let masked = FeatureStore.maskedRawMessageText(
            "港幣一百二十八 已扣賬", hideBalances: true)
        XCTAssertFalse(masked.contains("一百"), masked)
    }

    // MARK: 重置確認

    func testResetConfirmationInvisibleVariants() {
        XCTAssertTrue(DataResetter.isConfirmationValid("RE\u{00AD}SET"))
        XCTAssertTrue(DataResetter.isConfirmationValid("RESET\u{FE0F}"))
        XCTAssertTrue(
            DataResetter.isConfirmationValid("\u{3000}RESET\u{3000}"))
        XCTAssertFalse(DataResetter.isConfirmationValid("RESET!"))
        XCTAssertFalse(DataResetter.isConfirmationValid("reset please"))
    }

    // MARK: 生物辨識鎖開關

    func testBiometricLockEnableAndDisablePolicy() {
        // 部機冇密碼驗證唔到就唔俾開，唔好下次開 app
        // fail-closed 入唔到；關鎖要驗證成功先俾關。
        XCTAssertTrue(AppLockPolicy.canEnableLock(canEvaluatePolicy: true))
        XCTAssertFalse(AppLockPolicy.canEnableLock(canEvaluatePolicy: false))
        XCTAssertTrue(AppLockPolicy.shouldDisableLock(authenticated: true))
        XCTAssertFalse(AppLockPolicy.shouldDisableLock(authenticated: false))
    }
}
