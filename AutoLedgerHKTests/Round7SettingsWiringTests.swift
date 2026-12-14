import XCTest
@testable import AutoLedgerHK

/// Round7（continuous test-fix）：設定接線完整性。
/// 半接線修復嘅純邏輯：外觀 sheet、日期格式、主列表第二行
/// （時間／標籤／備註開關）、功能開關對分頁以外入口嘅可見性、
/// AI 自動分類 in-flight 套用閘門。
final class Round7SettingsWiringTests: XCTestCase {

    // MARK: - 外觀

    func testAppearancePolicyMapsSettings() {
        XCTAssertEqual(AppearancePolicy.preferredSchemeName(appearance: "light"), "light")
        XCTAssertEqual(AppearancePolicy.preferredSchemeName(appearance: "dark"), "dark")
        XCTAssertNil(AppearancePolicy.preferredSchemeName(appearance: "system"))
        // 怪值（舊備份／損壞 defaults）當預設深色，同以前 root 一致。
        XCTAssertEqual(AppearancePolicy.preferredSchemeName(appearance: ""), "dark")
        // Overnight round47：大小寫變體認返（以前跌深色）。
        XCTAssertEqual(AppearancePolicy.preferredSchemeName(appearance: "LIGHT"), "light")
        XCTAssertEqual(AppearancePolicy.preferredScheme(appearance: "light"), .light)
        XCTAssertEqual(AppearancePolicy.preferredScheme(appearance: "dark"), .dark)
        XCTAssertNil(AppearancePolicy.preferredScheme(appearance: "system"))
    }

    // MARK: - 日期格式

    func testDateDisplayPolicyFollowsSettingAndLanguage() {
        var choice = DateDisplayPolicy.format(dateFormat: "slash-ymd", isEnglish: false, showTime: false)
        XCTAssertEqual(choice.pattern, "yyyy/MM/dd")
        choice = DateDisplayPolicy.format(dateFormat: "slash-dmy", isEnglish: true, showTime: true)
        XCTAssertEqual(choice.pattern, "dd/MM/yyyy HH:mm")
        choice = DateDisplayPolicy.format(dateFormat: "default", isEnglish: true, showTime: false)
        XCTAssertEqual(choice.pattern, "MMM d, yyyy")
        XCTAssertEqual(choice.localeID, "en_US")
        choice = DateDisplayPolicy.format(dateFormat: "default", isEnglish: false, showTime: true)
        XCTAssertEqual(choice.pattern, "yyyy年M月d日 HH:mm")
        XCTAssertEqual(choice.localeID, "zh_HK")
        // 怪值當 default。
        choice = DateDisplayPolicy.format(dateFormat: "iso", isEnglish: false, showTime: false)
        XCTAssertEqual(choice.pattern, "yyyy年M月d日")
    }

    func testLedgerFormatDateTextRespectsStoredSetting() {
        let defaults = UserDefaults.standard
        let oldFormat = defaults.string(forKey: "dateFormat")
        let oldLanguage = defaults.string(forKey: "appLanguage")
        let oldShowTime = defaults.object(forKey: "showTransactionTime")
        defer {
            if let oldFormat { defaults.set(oldFormat, forKey: "dateFormat") }
            else { defaults.removeObject(forKey: "dateFormat") }
            if let oldLanguage { defaults.set(oldLanguage, forKey: "appLanguage") }
            else { defaults.removeObject(forKey: "appLanguage") }
            if let oldShowTime { defaults.set(oldShowTime, forKey: "showTransactionTime") }
            else { defaults.removeObject(forKey: "showTransactionTime") }
        }
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 11
        components.hour = 7; components.minute = 44
        let date = Calendar.current.date(from: components)!

        defaults.set("slash-ymd", forKey: "dateFormat")
        defaults.set("zh-Hant", forKey: "appLanguage")
        defaults.set(true, forKey: "showTransactionTime")
        XCTAssertEqual(LedgerFormat.dateText(date), "2026/12/11")
        XCTAssertEqual(LedgerFormat.dateTimeText(date), "2026/12/11 07:44")

        defaults.set("slash-dmy", forKey: "dateFormat")
        defaults.set(false, forKey: "showTransactionTime")
        XCTAssertEqual(LedgerFormat.dateText(date), "11/12/2026")
        XCTAssertEqual(LedgerFormat.dateTimeText(date), "11/12/2026")

        defaults.set("default", forKey: "dateFormat")
        defaults.set("en", forKey: "appLanguage")
        XCTAssertEqual(LedgerFormat.dateText(date), "Dec 11, 2026")
    }

    // MARK: - 主列表第二行

    func testTransactionDetailPartsFollowSwitches() {
        let all = TransactionDetailPolicy.parts(
            category: "餐飲", account: "現金", timeText: "07:44", showTime: true,
            tags: ["#日常"], showTags: true, note: "同朋友食", showNote: true)
        XCTAssertEqual(all, ["餐飲", "現金", "07:44", "#日常", "同朋友食"])

        // 三個開關全關：只剩分類・戶口。
        let none = TransactionDetailPolicy.parts(
            category: "餐飲", account: "現金", timeText: "07:44", showTime: false,
            tags: ["#日常"], showTags: false, note: "同朋友食", showNote: false)
        XCTAssertEqual(none, ["餐飲", "現金"])

        // 開住但冇標籤／備註：唔出空段。
        let empty = TransactionDetailPolicy.parts(
            category: "Dining", account: "Cash", timeText: "07:44", showTime: true,
            tags: [], showTags: true, note: "", showNote: true)
        XCTAssertEqual(empty, ["Dining", "Cash", "07:44"])
    }

    // MARK: - 功能開關可見性

    func testFeatureVisibilityPolicy() {
        XCTAssertTrue(FeatureVisibilityPolicy.showsSubscriptionBanner(subscriptionsEnabled: true))
        XCTAssertFalse(FeatureVisibilityPolicy.showsSubscriptionBanner(subscriptionsEnabled: false))
        XCTAssertFalse(FeatureVisibilityPolicy.showsTagsEntry(tagsEnabled: false))
        XCTAssertFalse(FeatureVisibilityPolicy.showsRecurringEntry(subscriptionsEnabled: false))
        XCTAssertFalse(FeatureVisibilityPolicy.showsCategoryBudgetCard(budgetEnabled: false))
        XCTAssertTrue(FeatureVisibilityPolicy.showsCategoryBudgetCard(budgetEnabled: true))
    }

    func testBudgetAlertsNeedBothSwitches() {
        XCTAssertTrue(FeatureVisibilityPolicy.budgetAlertsAllowed(
            budgetEnabled: true, overBudgetAlertsEnabled: true))
        XCTAssertFalse(FeatureVisibilityPolicy.budgetAlertsAllowed(
            budgetEnabled: false, overBudgetAlertsEnabled: true))
        XCTAssertFalse(FeatureVisibilityPolicy.budgetAlertsAllowed(
            budgetEnabled: true, overBudgetAlertsEnabled: false))
        XCTAssertFalse(FeatureVisibilityPolicy.budgetAlertsAllowed(
            budgetEnabled: false, overBudgetAlertsEnabled: false))
    }

    func testSearchableTagsHiddenWhenTagsOff() {
        XCTAssertEqual(
            FeatureVisibilityPolicy.searchableTags(tags: ["日常", "工作"], tagsEnabled: true),
            ["日常", "工作"])
        XCTAssertEqual(
            FeatureVisibilityPolicy.searchableTags(tags: ["日常", "工作"], tagsEnabled: false),
            [])
    }

    // MARK: - AI 自動分類套用閘門

    func testAIClassifyApplyPolicy() {
        func apply(enabled: Bool = true, unlocked: Bool = true, pending: Bool = true,
                   trashed: Bool = false, unchanged: Bool = true, learned: Bool = false) -> Bool {
            AIClassifyApplyPolicy.shouldApply(
                autoClassifyEnabled: enabled, geminiUnlocked: unlocked,
                isPending: pending, isTrashed: trashed,
                categoryUnchanged: unchanged, alreadyLearned: learned)
        }
        XCTAssertTrue(apply())
        // 請求期間關咗開關／鎖返 Gemini：唔套用。
        XCTAssertFalse(apply(enabled: false))
        XCTAssertFalse(apply(unlocked: false))
        XCTAssertFalse(apply(pending: false))
        XCTAssertFalse(apply(trashed: true))
        XCTAssertFalse(apply(unchanged: false))
        XCTAssertFalse(apply(learned: true))
    }

    // MARK: - 預設標籤英文名（語言切換）

    func testPresetTagEnglishNamesExist() {
        // UITestSeed 預設標籤全部要有英文顯示名，英文介面唔好出中文。
        for tag in ["日常", "工作", "朋友", "健康", "固定支出", "旅行", "貓咪"] {
            let english = DisplayNames.english(tag)
            XCTAssertNotEqual(english, tag, "preset tag \(tag) missing English name")
            XCTAssertFalse(english.unicodeScalars.contains {
                (0x4E00...0x9FFF).contains(Int($0.value))
            }, "preset tag \(tag) English name still has Chinese: \(english)")
        }
    }
}
