import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round12：onboarding／重置／私隱審核（local，未 push）。
/// 重置以前只清持久化數據：AI 分類建議 session 快取（商戶名）
/// 同解碼快取仲留喺記憶體，重置完學過嘅分類即刻復活，飛緊
/// 嘅分類請求仲可以掂已刪除交易；onboarding 引導頁重置後
/// 要等下次開 app 先再出；全形「ＲＥＳＥＴ」確認唔認。
/// 私隱文案（「所有資料唔會上傳」同 Gemini／許願實際傳送
/// 矛盾）已改文案，屬 UI 文字，唔喺度測。
final class OvernightRound12OnboardingResetPrivacyTests: XCTestCase {

    // MARK: - 重置確認輸入

    func testConfirmationAcceptsFullWidthReset() {
        XCTAssertTrue(DataResetter.isConfirmationValid("ＲＥＳＥＴ"))
        XCTAssertTrue(DataResetter.isConfirmationValid("ｒｅｓｅｔ"))
        XCTAssertTrue(DataResetter.isConfirmationValid("　Ｒｅｓｅｔ　"))
        XCTAssertTrue(DataResetter.isConfirmationValid("清空"))
        XCTAssertTrue(DataResetter.isConfirmationValid(" reset "))
        XCTAssertFalse(DataResetter.isConfirmationValid("ＲＥＳＥ"))
        XCTAssertFalse(DataResetter.isConfirmationValid("reset please"))
        XCTAssertFalse(DataResetter.isConfirmationValid("清 空"))
        XCTAssertFalse(DataResetter.isConfirmationValid(""))
    }

    // MARK: - Onboarding 重置後再顯示

    func testOnboardingReshowsAfterResetOnlyWhenUnlocked() {
        XCTAssertTrue(
            OnboardingPolicy.shouldShowAfterCompletionCleared(isUnlocked: true))
        XCTAssertFalse(
            OnboardingPolicy.shouldShowAfterCompletionCleared(isUnlocked: false))
        // 原有閘門不變：完成咗／有資料永遠唔彈。
        XCTAssertTrue(OnboardingPolicy.shouldShow(
            hasCompleted: false, transactionCount: 0))
        XCTAssertFalse(OnboardingPolicy.shouldShow(
            hasCompleted: true, transactionCount: 0))
        XCTAssertFalse(OnboardingPolicy.shouldShow(
            hasCompleted: false, transactionCount: 1))
    }

    // MARK: - Session 記憶清除

    @MainActor
    func testResetSessionStateClearsSuggestionCacheAndInFlight() {
        AICategorySuggester.suggestionCache = ["某商戶": .dining]
        AICategorySuggester.inFlightMerchants = ["某商戶"]
        AICategorySuggester.resetSessionState()
        XCTAssertTrue(AICategorySuggester.suggestionCache.isEmpty)
        XCTAssertTrue(AICategorySuggester.inFlightMerchants.isEmpty)
    }

    /// resetAll 要連 session 快取一齊清（唔係淨係清 defaults）：
    /// 重置後同一商戶唔可以再食到重置前嘅 AI 建議。
    @MainActor
    func testResetAllClearsAISuggestionSessionCache() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        defer { _ = container }
        let suite = "OvernightRound12Tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AICategorySuggester.suggestionCache = ["某商戶": .dining]
        AICategorySuggester.inFlightMerchants = ["某商戶"]
        try DataResetter.resetAll(context: context, defaults: defaults)
        XCTAssertTrue(AICategorySuggester.suggestionCache.isEmpty)
        XCTAssertTrue(AICategorySuggester.inFlightMerchants.isEmpty)
    }

    /// 解碼快取清除後讀取照常（唔可以清到之後讀唔返數據）：
    /// 寫入自訂分類 → 清快取 → 仍然讀得返；刪走 key 再清 →
    /// 讀到空，唔會復活舊值。
    func testClearLoadCacheKeepsReadsCorrect() {
        let key = "customCategories"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved {
                UserDefaults.standard.set(saved, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
            FeatureStore.clearLoadCache()
        }
        FeatureStore.customCategories = [
            CustomCategory(name: "Round12測試", icon: "🐾", colorHex: "#748695")
        ]
        FeatureStore.clearLoadCache()
        XCTAssertEqual(FeatureStore.customCategories.map(\.name),
                       ["Round12測試"])
        UserDefaults.standard.removeObject(forKey: key)
        FeatureStore.clearLoadCache()
        XCTAssertTrue(FeatureStore.customCategories.isEmpty)
    }

    /// TagStore map 快取清除後標籤讀取照常，刪走 sidecar 後
    /// 唔復活。
    @MainActor
    func testClearTagMapCacheKeepsReadsCorrect() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        defer { _ = container }
        let savedTags = UserDefaults.standard.object(forKey: "transactionTags")
        let savedAll = UserDefaults.standard.object(forKey: "allTags")
        defer {
            if let savedTags {
                UserDefaults.standard.set(savedTags, forKey: "transactionTags")
            } else {
                UserDefaults.standard.removeObject(forKey: "transactionTags")
            }
            if let savedAll {
                UserDefaults.standard.set(savedAll, forKey: "allTags")
            } else {
                UserDefaults.standard.removeObject(forKey: "allTags")
            }
            TagStore.clearMapCache()
        }
        let transaction = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD", direction: .expense,
            merchant: "A", category: .dining, fingerprint: "round12-tag",
            source: .manual, status: .confirmed)
        context.insert(transaction)
        try context.save()
        TagStore.setTags(["旅行"], for: transaction)
        TagStore.clearMapCache()
        XCTAssertEqual(TagStore.tags(for: transaction), ["旅行"])
        UserDefaults.standard.removeObject(forKey: "transactionTags")
        TagStore.clearMapCache()
        XCTAssertTrue(TagStore.tags(for: transaction).isEmpty)
    }
}
