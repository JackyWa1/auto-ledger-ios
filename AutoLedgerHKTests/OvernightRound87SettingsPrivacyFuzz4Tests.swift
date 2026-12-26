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

    func testMaskedAmountsWithBankSpacingSignsAndDirectionMarks() {
        for text in ["HK$1\u{202F}234.50", "HKD 1\u{00A0}234.50",
                     "1\u{2009}234.50 港元", "H\u{200B}KD 18.20", "15.80\u{2066}HKD",
                     "HK$1\u{200B}8.20", "USD +9.30", "HKD ＋１２８．５０",
                     "港\u{200E}幣一百二十八", "HK$ 1\u{202F}000\u{202F}000.40"] {
            assertNoLeak(text)
            XCTAssertEqual(FeatureStore.maskedText(text, hideBalances: false), text)
        }
        XCTAssertEqual(FeatureStore.maskedText("HK$15.80 · 今日 2 筆", hideBalances: true),
                       "**** · 今日 2 筆")
        XCTAssertEqual(FeatureStore.maskedText("👩‍💻 第 2 筆", hideBalances: true), "👩‍💻 第 2 筆")
        XCTAssertFalse(FeatureStore.maskedRawMessageText("港\u{2067}幣一百二十八", hideBalances: true)
            .contains("一百"))
    }

    func testMaskedRawJoinersAfterDigitDoNotExposeTheDigit() {
        for mark in ["\u{200D}", "\u{034F}", "\u{FE0F}"] {
            let text = "👩‍💻 · 1" + mark + "\u{202F}234.50" + mark + " HKD"
            let hidden = FeatureStore.maskedRawMessageText(text, hideBalances: true)
            XCTAssertTrue(hidden.hasPrefix("👩‍💻 · "))
            XCTAssertFalse(hidden.unicodeScalars.contains(where: CharacterSet.decimalDigits.contains))
            XCTAssertEqual(FeatureStore.maskedRawMessageText(text, hideBalances: false), text)
        }
    }

    func testMaskedLongImportedNumbersProtectBalancesAndAvoidBacktracking() {
        let long = String(repeating: "7", count: 300)
        let row = "AA " + long + " · HK$1\u{202F}234.50"
        XCTAssertEqual(FeatureStore.maskedText(row, hideBalances: false), row)
        assertNoLeak(row)
        let chinese = String(repeating: "一", count: 700)
        XCTAssertEqual(FeatureStore.maskedText(chinese, hideBalances: true), "****")
        XCTAssertEqual(FeatureStore.maskedRawMessageText(chinese, hideBalances: true), "****")
        XCTAssertEqual(FeatureStore.maskedText("👩‍💻 · H\u{200B}KD 15.80 · 2 筆", hideBalances: true),
                       "👩‍💻 · **** · 2 筆")
        XCTAssertEqual(FeatureStore.maskedText("2026年12月26日，3 筆", hideBalances: true),
                       "2026年12月26日，3 筆")
    }
}
