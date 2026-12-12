import XCTest
@testable import AutoLedgerHK

/// Round19：onboarding 首次開啟 + 空狀態。
/// 以前第一次開 app 直接跌入空帳目頁：冇引導、通知授權未講
/// 用途就彈、空狀態叫未設定捷徑嘅用家「等銀行訊息」，
/// 搜尋／篩選冇結果同得待確認亦共用同一句錯提示。
final class Round19OnboardingFirstRunTests: XCTestCase {

    // MARK: - Onboarding 顯示閘門

    func testOnboardingShowsOnlyForBrandNewUser() {
        // 全新用家：未完成 + 冇交易 → 顯示。
        XCTAssertTrue(OnboardingPolicy.shouldShow(hasCompleted: false, transactionCount: 0))
        // 已完成（跳過／完成）→ 唔再彈，就算仲未入帳。
        XCTAssertFalse(OnboardingPolicy.shouldShow(hasCompleted: true, transactionCount: 0))
        // 舊用家升級：有交易 → 永遠唔彈（ContentView 靜靜標記完成）。
        XCTAssertFalse(OnboardingPolicy.shouldShow(hasCompleted: false, transactionCount: 1))
        XCTAssertFalse(OnboardingPolicy.shouldShow(hasCompleted: false, transactionCount: 5000))
        XCTAssertFalse(OnboardingPolicy.shouldShow(hasCompleted: true, transactionCount: 10))
    }

    func testNotificationAuthorizationDeferredUntilOnboardingDone() {
        // 全新用家啟動嗰陣唔彈授權框，等引導頁關閉先請求。
        XCTAssertFalse(OnboardingPolicy.shouldRequestNotificationsOnLaunch(hasCompleted: false))
        XCTAssertTrue(OnboardingPolicy.shouldRequestNotificationsOnLaunch(hasCompleted: true))
    }

    func testResetClearsOnboardingCompletion() {
        // 重置後當新用家：完成標記要入 resetKeys，唔入 preserved。
        XCTAssertTrue(DataResetter.resetKeys.contains(OnboardingPolicy.completedKey))
        XCTAssertFalse(DataResetter.preservedKeys.contains(OnboardingPolicy.completedKey))
        let defaults = UserDefaults(suiteName: "Round19OnboardingTests")!
        defaults.removePersistentDomain(forName: "Round19OnboardingTests")
        defaults.set(true, forKey: OnboardingPolicy.completedKey)
        DataResetter.clearDefaults(defaults)
        XCTAssertFalse(defaults.bool(forKey: OnboardingPolicy.completedKey))
        defaults.removePersistentDomain(forName: "Round19OnboardingTests")
    }

    // MARK: - 帳目空狀態分類

    func testLedgerEmptyStateKinds() {
        // 首次使用。
        XCTAssertEqual(
            LedgerEmptyStateKind.decide(hasAnyTransaction: false, hasPending: false, isFiltering: false),
            .firstRun)
        // 篩選／搜尋緊：就算冇任何交易，都要講「搵唔到」，
        // 唔好叫人新增（清除掣先係啱嘅下一步）。
        XCTAssertEqual(
            LedgerEmptyStateKind.decide(hasAnyTransaction: false, hasPending: false, isFiltering: true),
            .noMatches)
        XCTAssertEqual(
            LedgerEmptyStateKind.decide(hasAnyTransaction: true, hasPending: true, isFiltering: true),
            .noMatches)
        // 得待確認未確認。
        XCTAssertEqual(
            LedgerEmptyStateKind.decide(hasAnyTransaction: true, hasPending: true, isFiltering: false),
            .pendingOnly)
        // 有交易但呢個月冇已確認、亦冇待確認。
        XCTAssertEqual(
            LedgerEmptyStateKind.decide(hasAnyTransaction: true, hasPending: false, isFiltering: false),
            .monthEmpty)
    }
}
