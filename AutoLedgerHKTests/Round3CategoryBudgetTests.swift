import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round3 分類預算：UserDefaults 儲存、備份偏好、80%／100% 狀態同提醒。
/// 合成資料；掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class Round3CategoryBudgetTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "currentLedger",
        "notificationsEnabled", "overBudgetAlertsEnabled", "monthlyBudgetHKD",
        "anomalyThresholdHKD", "categoryBudgetsHKD", "anomalyNotifiedFingerprints"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.hideBalances = false
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.currentLedger = "個人"
        FeatureStore.notificationsEnabled = true
        FeatureStore.overBudgetAlertsEnabled = true
        UserDefaults.standard.set(0.0, forKey: "monthlyBudgetHKD")
        UserDefaults.standard.removeObject(forKey: CategoryBudgetStore.key)
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        for key in UserDefaults.standard.dictionaryRepresentation().keys
        where key.hasPrefix("budgetAlerted-cat-") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        super.tearDown()
    }

    // MARK: 消毒／儲存

    func testSanitizedDropsInvalidAndCaps() {
        let cleaned = CategoryBudgetStore.sanitized([
            "餐飲": 3000,
            "薪金": 50000,          // 收入分類唔設預算
            "唔存在": 100,          // 未知分類
            "交通": -50,            // 負數
            "購物": 0,              // 零 = 未設定
            "娛樂": Double.infinity,
            "醫療": Double.nan,
            "超市": 999_999_999     // 封頂
        ])
        XCTAssertEqual(cleaned["餐飲"], 3000)
        XCTAssertEqual(cleaned["超市"], CategoryBudgetStore.maxHKD)
        XCTAssertNil(cleaned["薪金"])
        XCTAssertNil(cleaned["唔存在"])
        XCTAssertNil(cleaned["交通"])
        XCTAssertNil(cleaned["購物"])
        XCTAssertNil(cleaned["娛樂"])
        XCTAssertNil(cleaned["醫療"])
        XCTAssertEqual(cleaned.count, 2)
    }

    func testSaveLoadRoundTripAndStoredNilVsEmpty() {
        XCTAssertNil(CategoryBudgetStore.storedBudgets())
        XCTAssertTrue(CategoryBudgetStore.budgets().isEmpty)

        CategoryBudgetStore.save(["餐飲": 3000, "交通": 800.5])
        XCTAssertEqual(CategoryBudgetStore.budgets(), ["餐飲": 3000, "交通": 800.5])
        XCTAssertEqual(CategoryBudgetStore.storedBudgets(), ["餐飲": 3000, "交通": 800.5])

        // 清空都係「儲存過」：備份要分得出，覆寫還原先清得走。
        CategoryBudgetStore.save([:])
        XCTAssertEqual(CategoryBudgetStore.storedBudgets(), [:])
        XCTAssertTrue(CategoryBudgetStore.budgets().isEmpty)
    }

    func testDecodeCorruptDataIsEmpty() {
        XCTAssertTrue(CategoryBudgetStore.decode(Data("唔係JSON".utf8)).isEmpty)
        XCTAssertTrue(CategoryBudgetStore.decode(Data()).isEmpty)
    }

    func testBudgetableCategoriesExcludeSalaryOnly() {
        let raws = CategoryBudgetStore.budgetableCategories.map { $0.rawValue }
        XCTAssertFalse(raws.contains("薪金"))
        XCTAssertEqual(raws.count, ExpenseCategory.allCases.count - 1)
        XCTAssertTrue(raws.contains("餐飲"))
    }

    // MARK: 設定頁文字

    func testTextsRoundTrip() {
        let budgets: [String: Double] = ["餐飲": 3000, "交通": 800.5]
        let texts = CategoryBudgetStore.texts(from: budgets)
        XCTAssertEqual(texts["餐飲"], "3000")
        XCTAssertEqual(texts["交通"], "800.50")
        XCTAssertEqual(CategoryBudgetStore.budgets(fromTexts: texts), budgets)
    }

    func testBudgetsFromTextsDropsBlankInvalidZero() {
        let budgets = CategoryBudgetStore.budgets(fromTexts: [
            "餐飲": "3,000",
            "交通": "",
            "購物": "abc",
            "娛樂": "0",
            "醫療": "-100",
            "薪金": "50000"
        ])
        XCTAssertEqual(budgets, ["餐飲": 3000])
    }

    // MARK: 狀態（80% / 100%）

    func testStatusesLevelsSortingAndNoSpend() {
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": 240000, "交通": 100000, "購物": 79000],
            budgets: ["餐飲": 3000, "交通": 1000, "購物": 1000, "娛樂": 500],
            convert: { $0 })
        // 百分比高到低：交通 100%、餐飲 80%、購物 79%、娛樂 0%（未使都出）。
        XCTAssertEqual(statuses.map { $0.category }, [.transport, .dining, .shopping, .entertainment])
        XCTAssertEqual(statuses.map { $0.level }, [2, 1, 0, 0])
        XCTAssertEqual(statuses[1].percent, 80, accuracy: 0.001)
        XCTAssertEqual(statuses[0].remainingMinor, 0)
        XCTAssertEqual(statuses[3].spentMinor, 0)
        XCTAssertEqual(statuses[3].remainingMinor, 50000)
    }

    func testStatusesUseConverterAndSkipZeroDisplayBudget() {
        // 顯示貨幣換算後變 0（極細預算捨入）唔出狀態，免誤報超支。
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": 100],
            budgets: ["餐飲": 0.01, "交通": 1000],
            convert: { $0 / 1000 })
        XCTAssertEqual(statuses.map { $0.category }, [.transport])
        XCTAssertEqual(statuses.first?.budgetDisplayMinor, 100)
    }

    func testAlertKeyDistinctAndResetPrefix() {
        let base = CategoryBudgetStore.alertKey(
            monthKey: "2026-12", ledgerName: "個人",
            categoryRaw: "餐飲", budgetHKDMinor: 300000)
        XCTAssertTrue(base.hasPrefix("budgetAlerted-"))
        XCTAssertNotEqual(base, CategoryBudgetStore.alertKey(
            monthKey: "2026-12", ledgerName: "屋企",
            categoryRaw: "餐飲", budgetHKDMinor: 300000))
        XCTAssertNotEqual(base, CategoryBudgetStore.alertKey(
            monthKey: "2026-12", ledgerName: "個人",
            categoryRaw: "交通", budgetHKDMinor: 300000))
        XCTAssertNotEqual(base, CategoryBudgetStore.alertKey(
            monthKey: "2026-12", ledgerName: "個人",
            categoryRaw: "餐飲", budgetHKDMinor: 400000))
        XCTAssertNotEqual(base, CategoryBudgetStore.alertKey(
            monthKey: "2027-01", ledgerName: "個人",
            categoryRaw: "餐飲", budgetHKDMinor: 300000))
        XCTAssertTrue(DataResetter.resetKeys.contains(CategoryBudgetStore.key))
    }

    // MARK: 備份偏好

    func testBackupPreferencesRoundTripAndApply() throws {
        CategoryBudgetStore.save(["餐飲": 3000, "交通": 800])
        let prefs = BackupPreferences.current()
        XCTAssertEqual(prefs.categoryBudgetsHKD, ["餐飲": 3000, "交通": 800])

        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(BackupPreferences.self, from: data)
        XCTAssertEqual(decoded.categoryBudgetsHKD, ["餐飲": 3000, "交通": 800])

        CategoryBudgetStore.save(["購物": 999])
        decoded.apply()
        XCTAssertEqual(CategoryBudgetStore.budgets(), ["餐飲": 3000, "交通": 800])
    }

    func testBackupPreferencesNilLeavesAndEmptyClears() {
        CategoryBudgetStore.save(["餐飲": 3000])
        BackupPreferences().apply() // nil = 舊備份，唔掂
        XCTAssertEqual(CategoryBudgetStore.budgets(), ["餐飲": 3000])

        BackupPreferences(categoryBudgetsHKD: [:]).apply()
        XCTAssertTrue(CategoryBudgetStore.budgets().isEmpty)
    }

    func testBackupPreferencesApplySanitizes() {
        BackupPreferences(categoryBudgetsHKD: [
            "餐飲": 2000, "薪金": 1, "交通": -5, "未知": 100
        ]).apply()
        XCTAssertEqual(CategoryBudgetStore.budgets(), ["餐飲": 2000])
    }

    func testOldBackupPreferencesJSONDecodesNil() throws {
        let old = Data(#"{"hideBalances":true}"#.utf8)
        let decoded = try JSONDecoder().decode(BackupPreferences.self, from: old)
        XCTAssertNil(decoded.categoryBudgetsHKD)
        XCTAssertEqual(decoded.hideBalances, true)
    }

    // MARK: 提醒整合（冇總預算都要查分類）

    @MainActor
    func testCategoryAlertWithoutMonthlyBudget() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        FeatureStore.anomalyThresholdHKD = 100_000 // 唔好觸發異常提醒
        CategoryBudgetStore.save(["餐飲": 1000])
        let monthKey = LedgerFormat.monthKey(Date())
        let key = CategoryBudgetStore.alertKey(
            monthKey: monthKey, ledgerName: "個人",
            categoryRaw: "餐飲", budgetHKDMinor: 100000)

        func dining(_ minor: Int, _ fingerprint: String) -> LedgerTransaction {
            let transaction = LedgerTransaction(
                amountMinor: minor, currencyCode: "HKD", direction: .expense,
                merchant: "測試餐廳", category: .dining, fingerprint: fingerprint,
                source: .manual, status: .confirmed, accountName: "現金")
            transaction.ledgerName = "個人"
            context.insert(transaction)
            return transaction
        }

        // 79%：未到門檻，唔記狀態。
        let first = dining(79000, "r3-cat-79")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: first)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: key), 0)

        // 85%：80% 級別（總預算未設定，以前會 early return 查唔到）。
        let second = dining(6000, "r3-cat-85")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: second)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: key), 1)

        // 超支：升級做 2；再查唔降級。
        let third = dining(20000, "r3-cat-over")
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: third)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: key), 2)
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: third)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: key), 2)
    }

    @MainActor
    func testCategoryAlertRespectsOverBudgetSwitch() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        FeatureStore.anomalyThresholdHKD = 100_000
        FeatureStore.overBudgetAlertsEnabled = false
        CategoryBudgetStore.save(["餐飲": 1000])
        let transaction = LedgerTransaction(
            amountMinor: 200000, currencyCode: "HKD", direction: .expense,
            merchant: "測試餐廳", category: .dining, fingerprint: "r3-cat-off",
            source: .manual, status: .confirmed, accountName: "現金")
        transaction.ledgerName = "個人"
        context.insert(transaction)
        try context.save()
        NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: transaction)
        let key = CategoryBudgetStore.alertKey(
            monthKey: LedgerFormat.monthKey(Date()), ledgerName: "個人",
            categoryRaw: "餐飲", budgetHKDMinor: 100000)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: key), 0)
    }
}
