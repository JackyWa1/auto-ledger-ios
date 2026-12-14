import XCTest
@testable import AutoLedgerHK

/// Overnight round87 settings/privacy fuzz4（本地，未 push）。
/// 前三輪：round35 audit、round47 fuzz2、round70 fuzz3。
/// 今輪：遮罩中文後綴／簡體／括號／指數／標記配搭、
/// 設定值英文名／模式寫法／ISO 日期 pattern、私隱 bool
/// 型別變體 fail-closed、顯示貨幣符號寫法、重置不可見字元。
final class OvernightRound87SettingsPrivacyFuzz4Tests: XCTestCase {

    private func assertNoLeak(_ text: String,
                              file: StaticString = #filePath,
                              line: UInt = #line) {
        let masked = FeatureStore.maskedText(text, hideBalances: true)
        XCTAssertFalse(
            masked.unicodeScalars.contains {
                CharacterSet.decimalDigits.contains($0)
            }, "\(text) -> \(masked)", file: file, line: line)
        XCTAssertFalse(masked.contains("一百"),
                       "\(text) -> \(masked)", file: file, line: line)
    }

    func testMaskedTextChineseSuffixAndSimplifiedCurrency() {
        // 中文數字＋貨幣後綴、簡體貨幣名以前原額照出。
        assertNoLeak("總額 一百二十八港幣")
        assertNoLeak("總額 一百二十八美元")
        assertNoLeak("總額 港币一百二十八")
        assertNoLeak("總額 128港币")
        assertNoLeak("總額 人民币128")
    }

    func testMaskedTextAccountingExponentFractionEnglish() {
        assertNoLeak("總額 HKD (128.50)")
        assertNoLeak("總額 128.50 (HKD)")
        assertNoLeak("總額 HKD 1.28e2")
        assertNoLeak("每人 128 Hong Kong dollars")
        XCTAssertFalse(
            FeatureStore.maskedText("總額 HKD 128½",
                                    hideBalances: true)
                .contains("½"))
    }

    func testMaskedTextMarkerAmountCombos() {
        // 碼／符號＋中文數字、中文數字＋碼、數字＋HK$ 後綴。
        assertNoLeak("總額 HKD 一百二十八")
        assertNoLeak("總額 一百二十八 HKD")
        assertNoLeak("總額 €一百二十八")
        assertNoLeak("總額 128 HK$")
        // Control 照舊唔遮爛。
        XCTAssertEqual(
            FeatureStore.maskedText("共 3 筆", hideBalances: true),
            "共 3 筆")
        XCTAssertEqual(
            FeatureStore.maskedText("Dec 12, 2026",
                                    hideBalances: true),
            "Dec 12, 2026")
        XCTAssertEqual(
            FeatureStore.maskedText("一田百貨", hideBalances: true),
            "一田百貨")
    }

    func testMaskedRawChineseSuffixSimplifiedDecimal() {
        for text in ["一百二十八港幣已扣賬", "港币一百二十八已扣賬",
                     "一百二十八点五元已扣賬"] {
            let masked = FeatureStore.maskedRawMessageText(
                text, hideBalances: true)
            XCTAssertFalse(masked.contains("一百"),
                           "\(text) -> \(masked)")
            XCTAssertFalse(masked.contains("点五"),
                           "\(text) -> \(masked)")
        }
        XCTAssertEqual(
            FeatureStore.maskedRawMessageText(
                "一田百貨", hideBalances: true),
            "一田百貨")
    }

    func testLanguageEnglishAndCantoneseVariants() {
        XCTAssertEqual(
            SettingsValuePolicy.canonicalLanguage("廣東話"),
            "zh-Hant")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalLanguage("粤语"), "zh-Hant")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalLanguage("繁中"), "zh-Hant")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalLanguage(
                "Traditional Chinese"), "zh-Hant")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalLanguage("Chinese"),
            "zh-Hant")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalLanguage("fr"), "system")
    }

    func testAppearanceModeAndDatePatternVariants() {
        XCTAssertEqual(
            SettingsValuePolicy.canonicalAppearance("light mode"),
            "light")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalAppearance("深色模式"),
            "dark")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalAppearance("淺色模式"),
            "light")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalAppearance("automatic"),
            "system")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalAppearance("跟隨系統設定"),
            "system")
        XCTAssertTrue(
            SettingsValuePolicy.isRecognizedAppearance("light mode"))
        XCTAssertFalse(
            SettingsValuePolicy.isRecognizedAppearance("purple"))
        XCTAssertEqual(
            SettingsValuePolicy.canonicalDateFormat("yyyy-mm-dd"),
            "slash-ymd")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalDateFormat("dd-mm-yyyy"),
            "slash-dmy")
        XCTAssertEqual(
            SettingsValuePolicy.canonicalDateFormat("yyyy.mm.dd"),
            "slash-ymd")
        XCTAssertTrue(
            SettingsValuePolicy.isRecognizedDateFormat("yyyy-mm-dd"))
        // mm/dd 同 dd/mm 撞義，唔估。
        XCTAssertFalse(
            SettingsValuePolicy.isRecognizedDateFormat("mm/dd/yyyy"))
    }

    func testPrivacyBoolVariantsFailClosed() {
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: "true", failClosed: true))
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: "是", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: "false", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: "否", failClosed: true))
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: NSNumber(value: 1), failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: NSNumber(value: 0), failClosed: true))
        // 有值認唔到當開住，冇 key 先係預設關。
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: "garbage", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: nil, failClosed: true))
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: true, failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: false, failClosed: true))
    }

    func testDisplayCurrencySymbolWritings() {
        let saved = FeatureStore.displayCurrency
        defer { FeatureStore.displayCurrency = saved }
        FeatureStore.displayCurrency = "HK$"
        XCTAssertEqual(FeatureStore.displayCurrency, "HKD")
        FeatureStore.displayCurrency = "港幣"
        XCTAssertEqual(FeatureStore.displayCurrency, "HKD")
        FeatureStore.displayCurrency = "S$"
        XCTAssertEqual(FeatureStore.displayCurrency, "SGD")
        FeatureStore.displayCurrency = " jpy "
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
    }

    func testResetConfirmationInvisibleVariants() {
        XCTAssertTrue(DataResetter.isConfirmationValid(
            "RE\u{061C}SET"))
        XCTAssertTrue(DataResetter.isConfirmationValid(
            "RE\u{206A}SET"))
        XCTAssertTrue(DataResetter.isConfirmationValid(
            "清\u{034F}空"))
        XCTAssertFalse(DataResetter.isConfirmationValid("RESET!"))
        XCTAssertFalse(DataResetter.isConfirmationValid("清 空"))
    }
}
