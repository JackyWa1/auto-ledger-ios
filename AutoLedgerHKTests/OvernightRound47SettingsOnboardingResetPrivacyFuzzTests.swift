import XCTest
@testable import AutoLedgerHK

/// Overnight round47 — settings / onboarding / reset / privacy
/// fuzz2（round12 + round35 之後第二遍邊界）。
final class OvernightRound47SettingsOnboardingResetPrivacyFuzzTests: XCTestCase {

    // MARK: - 設定值變體正規化

    func testSettingsValueCanonicalization() {
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("EN"), "en")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("en-US"), "en")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("en_US"), "en")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(" zh-Hant "), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("zh_Hant"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("zh-HK"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("跟隨系統"), "system")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(""), "system")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage("fr"), "system")

        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance("LIGHT"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(" System "), "system")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance("banana"), "dark")
        XCTAssertTrue(SettingsValuePolicy.isRecognizedAppearance("Light"))
        XCTAssertFalse(SettingsValuePolicy.isRecognizedAppearance("banana"))

        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat("slash_ymd"), "slash-ymd")
        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat(" SLASH-DMY "), "slash-dmy")
        XCTAssertEqual(SettingsValuePolicy.canonicalDateFormat("iso"), "default")
        XCTAssertTrue(SettingsValuePolicy.isRecognizedDateFormat("slash_ymd"))
        XCTAssertFalse(SettingsValuePolicy.isRecognizedDateFormat("iso"))
    }

    func testLanguageVariantBeatsSystemLocale() {
        // 變體寫法要贏系統語言：英文系統揀繁中唔可以出英文。
        XCTAssertTrue(AppLanguage.isEnglish(code: "EN"))
        XCTAssertTrue(AppLanguage.isEnglish(code: "en-GB"))
        XCTAssertFalse(AppLanguage.isEnglish(code: " zh-Hant "))
        XCTAssertFalse(AppLanguage.isEnglish(code: "zh_Hant"))
    }

    func testAppearanceAndDateVariantPolicies() {
        XCTAssertEqual(
            AppearancePolicy.preferredSchemeName(appearance: " Light "), "light")
        XCTAssertNil(
            AppearancePolicy.preferredSchemeName(appearance: "SYSTEM"))
        XCTAssertEqual(
            DateDisplayPolicy.format(
                dateFormat: "slash_ymd", isEnglish: false, showTime: false
            ).pattern, "yyyy/MM/dd")
        XCTAssertEqual(
            DateDisplayPolicy.format(
                dateFormat: "SLASH-DMY", isEnglish: true, showTime: false
            ).pattern, "dd/MM/yyyy")
    }

    func testBackupPreferencesVariantApplyAndWhitelist() {
        let defaults = UserDefaults.standard
        let oldAppearance = defaults.string(forKey: "appearance")
        let oldDateFormat = defaults.string(forKey: "dateFormat")
        defer {
            if let oldAppearance {
                defaults.set(oldAppearance, forKey: "appearance")
            } else { defaults.removeObject(forKey: "appearance") }
            if let oldDateFormat {
                defaults.set(oldDateFormat, forKey: "dateFormat")
            } else { defaults.removeObject(forKey: "dateFormat") }
        }
        defaults.set("dark", forKey: "appearance")
        defaults.set("default", forKey: "dateFormat")
        // 變體照套用（以前靜靜丟棄）。
        BackupPreferences(
            dateFormat: "slash_ymd", appearance: "Light").apply()
        XCTAssertEqual(FeatureStore.appearance, "light")
        XCTAssertEqual(FeatureStore.dateFormat, "slash-ymd")
        // 真怪值白名單丟棄，保留現有設定。
        BackupPreferences(
            dateFormat: "iso", appearance: "banana").apply()
        XCTAssertEqual(FeatureStore.appearance, "light")
        XCTAssertEqual(FeatureStore.dateFormat, "slash-ymd")
    }

    func testAnomalyThresholdNonFiniteFallsBack() {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: "anomalyThresholdHKD")
        defer {
            if let old { defaults.set(old, forKey: "anomalyThresholdHKD") }
            else { defaults.removeObject(forKey: "anomalyThresholdHKD") }
        }
        defaults.set(Double.infinity, forKey: "anomalyThresholdHKD")
        XCTAssertEqual(FeatureStore.anomalyThresholdHKD, 5000)
        defaults.set(Double.nan, forKey: "anomalyThresholdHKD")
        XCTAssertEqual(FeatureStore.anomalyThresholdHKD, 5000)
        defaults.set(-100.0, forKey: "anomalyThresholdHKD")
        XCTAssertEqual(FeatureStore.anomalyThresholdHKD, 5000)
        defaults.set(8000.0, forKey: "anomalyThresholdHKD")
        XCTAssertEqual(FeatureStore.anomalyThresholdHKD, 8000)
    }

    // MARK: - 重置確認不可見字元

    func testResetConfirmationInvisibleCharacters() {
        XCTAssertTrue(DataResetter.isConfirmationValid("\u{FEFF}RESET"))
        XCTAssertTrue(DataResetter.isConfirmationValid("RE\u{200B}SET"))
        XCTAssertTrue(DataResetter.isConfirmationValid("\u{202E}reset\u{202C}"))
        XCTAssertTrue(DataResetter.isConfirmationValid("清\u{200D}空"))
        XCTAssertTrue(DataResetter.isConfirmationValid("　ＲＥＳＥＴ　"))
        // 近似但唔啱照舊拒。
        XCTAssertFalse(DataResetter.isConfirmationValid("reset please"))
        XCTAssertFalse(DataResetter.isConfirmationValid("清 空"))
        XCTAssertFalse(DataResetter.isConfirmationValid("RESET!"))
        XCTAssertFalse(DataResetter.isConfirmationValid(
            String(repeating: "reset", count: 100)))
        XCTAssertFalse(DataResetter.isConfirmationValid(""))
    }

    // MARK: - Onboarding 閘門

    func testOnboardingNegativeCountTreatedAsZero() {
        XCTAssertTrue(OnboardingPolicy.shouldShow(
            hasCompleted: false, transactionCount: -1))
        XCTAssertTrue(OnboardingPolicy.shouldShow(
            hasCompleted: false, transactionCount: 0))
        XCTAssertFalse(OnboardingPolicy.shouldShow(
            hasCompleted: false, transactionCount: 1))
        XCTAssertFalse(OnboardingPolicy.shouldShow(
            hasCompleted: true, transactionCount: 0))
    }

    // MARK: - 隱藏結餘遮罩 fuzz

    func testMaskedTextCurrencyVariants() {
        let cases: [(String, String)] = [
            ("總額 hkd 128.00", "總額 ****"),
            ("總額 128.00 hkd", "總額 ****"),
            ("總額 Hkd 128", "總額 ****"),
            ("總額 128港元", "總額 ****"),
            ("總額 128港幣", "總額 ****"),
            ("總額 港幣128", "總額 ****"),
            ("總額 128美元", "總額 ****"),
            ("總額 美元128", "總額 ****"),
            ("金額 128円", "金額 ****"),
            ("金額 128日圓", "金額 ****"),
            ("總額 ＄128", "總額 ****"),
            ("總額 HK＄128", "總額 ****"),
            ("總額 HKD-128", "總額 ****"),
            ("總額 128 ＄", "總額 ****"),
            ("總額 EUR 1.000,00", "總額 ****"),
            ("總額 1.000,00 EUR", "總額 ****"),
            ("總額 HKD 1,000.00・2 人", "總額 ****・2 人"),
            // 裸數字／日期／英文月份唔遮。
            ("共 3 筆，2026年12月12日", "共 3 筆，2026年12月12日"),
            ("Dec 12, 2026", "Dec 12, 2026"),
            ("AA 2 人", "AA 2 人")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(
                FeatureStore.maskedText(input, hideBalances: true),
                expected, input)
        }
        XCTAssertEqual(
            FeatureStore.maskedText("總額 hkd 128", hideBalances: false),
            "總額 hkd 128")
    }
}
