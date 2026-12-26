import XCTest
@testable import AutoLedgerHK

/// Overnight round14 widget／Watch 快照審核：
/// 快照簽名以前只包待確認 fingerprint 同最近商戶／金額，喺 app
/// 編輯待確認嘅金額／商戶／分類／日期／方向／「請核對」標記
/// 唔觸發快照刷新，widget 繼續顯示舊金額俾用家確認（實際入帳
/// 係新金額），標咗請核對都照出確認掣。簽名而家包全欄位；
/// 預算用換算後 minor，改匯率（冇交易）都要觸發。
/// 掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class OvernightRound14WidgetWatchSnapshotTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency",
        "ledgerNames", "currentLedger", "monthlyBudgetHKD",
        "featureBudgetEnabled", "exchangeRates"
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
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.set(0.0, forKey: "monthlyBudgetHKD")
        FeatureStore.featureBudgetEnabled = true
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private func signature(_ transactions: [LedgerTransaction]) -> String {
        WidgetSnapshot.signature(
            transactions: transactions,
            hideBalances: false,
            displayCurrency: "HKD",
            currentLedger: "個人",
            appLanguage: "zh-Hant")
    }

    private func pending() -> LedgerTransaction {
        let transaction = LedgerTransaction(
            amountMinor: 12800, currencyCode: "HKD", direction: .expense,
            merchant: "惠康", category: .supermarket,
            fingerprint: "r14-pending", source: .manual, status: .pending,
            accountName: "Mox")
        transaction.ledgerName = "個人"
        return transaction
    }

    func testSignatureStableWhenNothingChanges() {
        let transaction = pending()
        XCTAssertEqual(signature([transaction]), signature([transaction]))
        XCTAssertEqual(signature([]), signature([]))
    }

    func testHiddenSignatureHasNoLedgerDataAndPublicSignatureStaysStable() {
        let row = pending()
        func hidden() -> String {
            WidgetSnapshot.signature(transactions: [row], hideBalances: true,
                                     displayCurrency: "HKD", currentLedger: "個人", appLanguage: "zh-Hant")
        }
        let baseline = hidden()
        XCTAssertFalse(baseline.contains(row.merchant))
        XCTAssertFalse(baseline.contains(row.fingerprint))
        let snapshot = signature([row])
        XCTAssertEqual(Set((0..<40).map { _ in signature([row]) }), [snapshot])
        row.amountMinor += 1
        XCTAssertEqual(hidden(), baseline)
        XCTAssertNotEqual(signature([row]), snapshot)
    }

    func testSignatureChangesWhenPendingEdited() {
        let transaction = pending()
        let base = signature([transaction])

        // 編輯金額（fingerprint 不變）：widget 確認金額要跟。
        transaction.amountMinor = 9900
        XCTAssertNotEqual(signature([transaction]), base)
        transaction.amountMinor = 12800
        XCTAssertEqual(signature([transaction]), base)

        // 編輯商戶。
        transaction.merchant = "百佳"
        XCTAssertNotEqual(signature([transaction]), base)
        transaction.merchant = "惠康"

        // 標「請核對」：widget 確認掣要即刻收起。
        transaction.needsReview = true
        XCTAssertNotEqual(signature([transaction]), base)
        transaction.needsReview = false
        XCTAssertEqual(signature([transaction]), base)

        // 改分類。
        transaction.categoryRaw = ExpenseCategory.dining.rawValue
        XCTAssertNotEqual(signature([transaction]), base)
        transaction.categoryRaw = ExpenseCategory.supermarket.rawValue

        // 改日期。
        transaction.createdAt = transaction.createdAt.addingTimeInterval(-3600)
        XCTAssertNotEqual(signature([transaction]), base)
        transaction.createdAt = transaction.createdAt.addingTimeInterval(3600)
        XCTAssertEqual(signature([transaction]), base)

        // 改方向（支出 → 收入，總額唔受影響都要觸發）。
        transaction.directionRaw = TransactionDirection.income.rawValue
        XCTAssertNotEqual(signature([transaction]), base)
    }

    func testSignatureChangesWhenRecentEdited() {
        // 收入唔入今日／本週／本月支出總額同分類，淨係出現喺
        // 最近 3 筆；改佢分類／日期／方向都要觸發快照刷新。
        let transaction = LedgerTransaction(
            amountMinor: 500000, currencyCode: "HKD", direction: .income,
            merchant: "薪金", category: .other,
            fingerprint: "r14-recent", source: .manual, status: .confirmed,
            accountName: "銀行")
        transaction.ledgerName = "個人"
        let base = signature([transaction])

        transaction.categoryRaw = ExpenseCategory.dining.rawValue
        XCTAssertNotEqual(signature([transaction]), base)
        transaction.categoryRaw = ExpenseCategory.other.rawValue
        XCTAssertEqual(signature([transaction]), base)

        transaction.createdAt = transaction.createdAt.addingTimeInterval(-7200)
        XCTAssertNotEqual(signature([transaction]), base)
        transaction.createdAt = transaction.createdAt.addingTimeInterval(7200)
        XCTAssertEqual(signature([transaction]), base)

        transaction.directionRaw = TransactionDirection.transfer.rawValue
        XCTAssertNotEqual(signature([transaction]), base)
    }

    func testSignatureChangesWhenBudgetRateChangesWithoutTransactions() {
        // 冇交易嗰陣總額全部 0，改匯率只影響換算後預算 minor；
        // 簽名包預算 minor 先會觸發 widget 預算條刷新。
        FeatureStore.displayCurrency = "USD"
        UserDefaults.standard.set(7800.0, forKey: "monthlyBudgetHKD")
        FeatureStore.exchangeRates = ["USD": 7.8]
        let base = signature([])
        XCTAssertGreaterThan(WidgetSnapshot.currentBudgetMinor(), 0)

        FeatureStore.exchangeRates = ["USD": 3.9]
        XCTAssertNotEqual(signature([]), base)
    }

    func testCurrentBudgetMinorZeroWhenBudgetFeatureOff() {
        UserDefaults.standard.set(7800.0, forKey: "monthlyBudgetHKD")
        FeatureStore.featureBudgetEnabled = true
        XCTAssertEqual(WidgetSnapshot.currentBudgetMinor(), 780000)
        FeatureStore.featureBudgetEnabled = false
        XCTAssertEqual(WidgetSnapshot.currentBudgetMinor(), 0)
    }
}
