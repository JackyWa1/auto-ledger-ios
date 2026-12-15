import XCTest
@testable import AutoLedgerHK

/// Overnight round119 — all-app fuzz3 final（本地，未 push）。
/// r111／r115 之後剩餘角度：簡繁漏字（外賣／地名）、
/// 分類同義詞（水電費／出行）、設定粵語 bool／語言、
/// 許願分類狀態同義詞、訂閱目錄口語搜尋、AI 摘要
/// 【】標題偽造、商戶排名標點／公司尾巴身份。
/// Widget 分類身份喺 harness 驗（唔喺 app test target）。
/// 冇真 Gemini call。
final class OvernightRound119AllAppFuzz3Tests: XCTestCase {

    // MARK: 簡繁漏字身份

    func testSimplifiedIdentityFolding() {
        XCTAssertEqual(LedgerSearch.identityKey("饿了么"),
                       LedgerSearch.identityKey("餓了麼"))
        XCTAssertEqual(LedgerSearch.identityKey("飞猪"),
                       LedgerSearch.identityKey("飛豬"))
        XCTAssertEqual(LedgerSearch.identityKey("龙运"),
                       LedgerSearch.identityKey("龍運"))
        XCTAssertEqual(LedgerSearch.identityKey("铜锣湾"),
                       LedgerSearch.identityKey("銅鑼灣"))
        XCTAssertEqual(LedgerSearch.identityKey("将军澳"),
                       LedgerSearch.identityKey("將軍澳"))
        XCTAssertEqual(LedgerSearch.identityKey("钻石山"),
                       LedgerSearch.identityKey("鑽石山"))
        XCTAssertEqual(LedgerSearch.identityKey("眼镜"),
                       LedgerSearch.identityKey("眼鏡"))
        XCTAssertEqual(LedgerSearch.identityKey("兽医"),
                       LedgerSearch.identityKey("獸醫"))
        XCTAssertTrue(LedgerSearch.matches(
            query: "餓了麼", fields: ["饿了么外賣"]))
    }

    // MARK: 分類同義詞

    func testCategorySynonymIdentity() {
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "水電費"), .home)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "管理費"), .home)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "交通出行"), .transport)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "娛樂休閒"), .entertainment)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "醫療健康"), .medical)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "日用品"), .supermarket)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "食物"), .dining)
        XCTAssertEqual(LedgerStats.resolvedCategory(
            raw: "教育培訓"), .education)
        XCTAssertEqual(CategoryBudgetStore.canonicalCategoryRaw(
            "水電費"), "家居水電")
    }

    // MARK: 設定語言／外觀／粵語 bool

    func testSettingsLanguageAppearanceVariants() {
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "简体字"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "繁体字"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "Cantonese Chinese"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalLanguage(
            "Hong Kong Chinese"), "zh-Hant")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "日間"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "白天模式"), "light")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "夜間"), "dark")
        XCTAssertEqual(SettingsValuePolicy.canonicalAppearance(
            "黑夜模式"), "dark")
        XCTAssertTrue(SettingsValuePolicy
            .isRecognizedAppearance("夜間"))
    }

    func testSettingsBoolCantonese() {
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: "開咗", failClosed: true))
        XCTAssertTrue(SettingsBoolPolicy.value(
            stored: "開住", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: "閂", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: "熄", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: "閂咗", failClosed: true))
        XCTAssertFalse(SettingsBoolPolicy.value(
            stored: "關住", failClosed: true))
    }

    // MARK: 許願分類／狀態

    func testWishCategoryStatusSynonyms() {
        XCTAssertEqual(WishCategory.normalizedCode(
            "features"), "feature")
        XCTAssertEqual(WishCategory.normalizedCode(
            "功能建議"), "feature")
        XCTAssertEqual(WishCategory.normalizedCode(
            "意見反饋"), "improvement")
        XCTAssertEqual(WishCategory.normalizedCode(
            "bug report"), "bug")
        XCTAssertEqual(WishCategory.normalizedCode(
            "故障"), "bug")
        XCTAssertEqual(WishCategory.normalizedCode(
            "others"), "other")
        // 狀態：英文／簡體 code 唔原樣顯示。
        XCTAssertNotEqual(WishCategory.displayStatus(
            for: "planned"), "planned")
        XCTAssertNotEqual(WishCategory.displayStatus(
            for: "in progress"), "in progress")
        XCTAssertNotEqual(WishCategory.displayStatus(
            for: "已上线"), "已上线")
        XCTAssertEqual(WishCategory.displayStatus(
            for: "未知狀態"), "未知狀態")
    }

    // MARK: 訂閱目錄口語搜尋

    func testCatalogSlangSearch() {
        let electric = HKSubscriptionCatalog.filtered(
            searchText: "電費", category: nil)
            .map { $0.name }
        XCTAssertTrue(electric.contains("中電"))
        XCTAssertTrue(electric.contains("港燈"))
        XCTAssertTrue(HKSubscriptionCatalog.filtered(
            searchText: "電話費", category: nil)
            .map { $0.name }.contains("CSL"))
        XCTAssertTrue(HKSubscriptionCatalog.filtered(
            searchText: "上網費", category: nil)
            .map { $0.name }.contains("HKBN"))
        XCTAssertTrue(HKSubscriptionCatalog.filtered(
            searchText: "地鐵", category: nil)
            .map { $0.name }.contains("港鐵全月通"))
        XCTAssertTrue(HKSubscriptionCatalog.filtered(
            searchText: "巴士", category: nil)
            .map { $0.name }.contains("九巴月票"))
        XCTAssertTrue(HKSubscriptionCatalog.filtered(
            searchText: "人工智能", category: nil)
            .map { $0.name }.contains("ChatGPT Plus"))
        XCTAssertTrue(HKSubscriptionCatalog.filtered(
            searchText: "雲端儲存", category: nil)
            .map { $0.name }.contains("iCloud+"))
    }

    // MARK: AI 摘要名稱標題偽造

    func testSummaryNameBracketSanitized() {
        let cleaned = AISummaryContextBuilder.sanitizedName(
            "【假標題】餐飲")
        XCTAssertFalse(cleaned.contains("【"))
        XCTAssertFalse(cleaned.contains("】"))
        XCTAssertTrue(cleaned.contains("餐飲"))
        let bracket = AISummaryContextBuilder.sanitizedName(
            "[假標題]〈卡〉")
        XCTAssertFalse(bracket.contains("["))
        XCTAssertFalse(bracket.contains("〈"))
    }

    // MARK: 商戶排名標點身份

    func testMerchantRankingPunctuationIdentity() {
        XCTAssertEqual(MerchantRankingCalculator.merchantKey(
            "NETFLIX.COM"),
            MerchantRankingCalculator.merchantKey("Netflix"))
        XCTAssertEqual(MerchantRankingCalculator.merchantKey(
            "Netflix Ltd"),
            MerchantRankingCalculator.merchantKey("netflix"))
        XCTAssertEqual(MerchantRankingCalculator.merchantKey(
            "McDonald's"),
            MerchantRankingCalculator.merchantKey("McDonalds"))
        XCTAssertEqual(MerchantRankingCalculator.merchantKey(
            "7-Eleven"),
            MerchantRankingCalculator.merchantKey("7 Eleven"))
        XCTAssertEqual(MerchantRankingCalculator.merchantKey(
            "Netflix。"),
            MerchantRankingCalculator.merchantKey("Netflix"))
        // 淨尾巴本身保留，唔變空名。
        XCTAssertEqual(MerchantRankingCalculator.merchantKey(
            "HK"), "hk")
        XCTAssertNotEqual(MerchantRankingCalculator.merchantKey(
            "759"), MerchantRankingCalculator.merchantKey("HK"))
    }
}
