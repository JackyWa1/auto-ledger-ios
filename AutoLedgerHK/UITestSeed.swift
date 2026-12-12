import Foundation
import SwiftData

#if DEBUG
// MARK: - UI 測試種子資料（只喺 launch argument 帶 -UITestSeedData 先啟動）
//
// 模擬器 UI 截圖測試用：in-memory store + 示範交易，唔會掂真資料。
// 正常開 app 冇呢個 argument，完全唔行呢度嘅 code。
enum UITestSupport {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITestSeedData")
    }

    /// 固定語言／外觀／開關，截圖每次一致；唔彈通知授權、唔鎖 Face ID。
    static func prepareDefaults() {
        let defaults = UserDefaults.standard
        defaults.set("zh-Hant", forKey: "appLanguage")
        defaults.set("dark", forKey: "appearance")
        defaults.set(false, forKey: "faceIDEnabled")
        defaults.set(false, forKey: "hideBalances")
        defaults.set(false, forKey: "notificationsEnabled")
        defaults.set(true, forKey: "featureCalendarEnabled")
        defaults.set(true, forKey: "featureBudgetEnabled")
        defaults.set(true, forKey: "featureNotesEnabled")
        defaults.set(true, forKey: "featureSubscriptionsEnabled")
        defaults.set(true, forKey: "featureTagsEnabled")
        defaults.set("個人", forKey: "currentLedger")
        defaults.set(8000.0, forKey: "monthlyBudgetHKD")
    }

    @MainActor
    static func seed(into container: ModelContainer) {
        let context = container.mainContext
        let calendar = Calendar.current
        let now = Date()

        func daysAgo(_ days: Int, hour: Int = 12) -> Date {
            let base = calendar.date(byAdding: .day, value: -days, to: now) ?? now
            return calendar.date(bySettingHour: hour, minute: 30, second: 0, of: base) ?? base
        }
        func monthsAgo(_ months: Int) -> Date {
            calendar.date(byAdding: .month, value: -months, to: daysAgo(2)) ?? now
        }

        var counter = 0
        func add(_ date: Date, _ amountHKD: Double, _ direction: TransactionDirection,
                 _ merchant: String, _ category: ExpenseCategory, _ account: String,
                 status: TransactionStatus = .confirmed) {
            counter += 1
            context.insert(LedgerTransaction(
                createdAt: date,
                amountMinor: Int((amountHKD * 100).rounded()),
                currencyCode: "HKD",
                direction: direction,
                merchant: merchant,
                category: category,
                fingerprint: "uitest-seed-\(counter)",
                source: .manual,
                status: status,
                accountName: account
            ))
        }

        add(daysAgo(9, hour: 9), 25000, .income, "薪金", .salary, "銀行")
        add(daysAgo(0, hour: 8), 25, .expense, "八達通", .transport, "八達通")
        add(daysAgo(0, hour: 13), 68, .expense, "茶餐廳", .dining, "現金")
        add(daysAgo(1, hour: 19), 818, .expense, "百佳", .supermarket, "信用卡")
        add(daysAgo(1, hour: 20), 128, .expense, "一蘭拉麵", .dining, "信用卡")
        add(daysAgo(2, hour: 10), 420, .expense, "中電", .home, "銀行")
        add(daysAgo(3, hour: 18), 186, .expense, "屈臣氏", .beauty, "信用卡")
        add(daysAgo(4, hour: 15), 359, .expense, "Uniqlo", .clothing, "信用卡")
        add(daysAgo(5, hour: 11), 45, .expense, "港鐵", .transport, "八達通")
        add(daysAgo(6, hour: 21), 98, .expense, "Netflix", .subscription, "信用卡")
        add(monthsAgo(1), 98, .expense, "Netflix", .subscription, "信用卡")
        add(monthsAgo(2), 98, .expense, "Netflix", .subscription, "信用卡")
        add(daysAgo(7, hour: 9), 28, .expense, "Apple", .subscription, "信用卡")
        add(monthsAgo(1), 28, .expense, "Apple", .subscription, "信用卡")
        add(monthsAgo(2), 28, .expense, "Apple", .subscription, "信用卡")
        // 一筆待確認，待確認隊列截圖有嘢睇。
        add(daysAgo(0, hour: 14), 66, .expense, "快餐店", .dining, "PayMe", status: .pending)

        try? context.save()
    }
}
#endif
