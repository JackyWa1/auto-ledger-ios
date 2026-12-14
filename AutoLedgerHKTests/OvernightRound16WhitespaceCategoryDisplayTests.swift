import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round16：whitespace 自訂分類顯示掃尾（local，未 push）。
/// Round11 只修咗搜尋／篩選；行標籤、待確認 chip、widget 分類／
/// 待確認／最近、AI 摘要、商戶學習仲用
/// `customCategoryName.isEmpty ? categoryRaw : custom`，全空格
/// 自訂名（備份還原／匯入）嗰陣顯示空白、widget donut 出空白
/// 分類、學習規則俾 learn() 嘅空分類守衛成條丟棄。全 app 統一
/// 經 `LedgerTransaction.displayedCategoryName`；寫入位（編輯
/// 儲存／還原／合併／定期產生）trim 先存。
/// 掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class OvernightRound16WhitespaceCategoryDisplayTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "exchangeRates",
        "ledgerNames", "currentLedger", "customCategories",
        "learnedMerchantMap", "openingBalances", "recurringRules",
        "cardRules", "savingsGoals", "customAccounts",
        "allTags", "transactionTags"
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
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        FeatureStore.customCategories = []
        FeatureStore.learnedMap = [:]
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

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private func txn(fingerprint: String,
                     createdAt: Date? = nil,
                     amountMinor: Int = 10_000,
                     merchant: String = "商戶",
                     category: ExpenseCategory = .dining,
                     status: TransactionStatus = .confirmed,
                     sender: String? = nil,
                     customCategoryName: String = "") -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt ?? date(2026, 12, 10),
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: .expense, merchant: merchant, category: category,
            sender: sender, fingerprint: fingerprint, source: .manual,
            status: status, accountName: "現金")
        transaction.ledgerName = "個人"
        transaction.customCategoryName = customCategoryName
        return transaction
    }

    // MARK: - 顯示名／正規化

    func testDisplayedCategoryNameWhitespaceAndPadded() {
        XCTAssertEqual(txn(fingerprint: "a").displayedCategoryName, "餐飲")
        XCTAssertEqual(
            txn(fingerprint: "b", customCategoryName: "   ")
                .displayedCategoryName, "餐飲")
        XCTAssertEqual(
            txn(fingerprint: "c", customCategoryName: " \t\n ")
                .displayedCategoryName, "餐飲")
        XCTAssertEqual(
            txn(fingerprint: "d", category: .other,
                customCategoryName: " 手作市集 ").displayedCategoryName,
            "手作市集")
        XCTAssertEqual(
            LedgerSearch.normalizedCustomCategoryName("  手作市集\n"),
            "手作市集")
        XCTAssertEqual(LedgerSearch.normalizedCustomCategoryName("   "), "")
        XCTAssertEqual(LedgerSearch.normalizedCustomCategoryName(""), "")
    }

    // MARK: - Widget 快照分類

    func testWidgetFiguresWhitespaceCategoryFallsBack() {
        let reference = date(2026, 12, 13)
        let confirmed = txn(
            fingerprint: "w-confirmed", createdAt: date(2026, 12, 12),
            amountMinor: 4200, merchant: "茶餐廳",
            customCategoryName: "   ")
        let padded = txn(
            fingerprint: "w-padded", createdAt: date(2026, 12, 12),
            amountMinor: 1000, merchant: "市集檔", category: .other,
            customCategoryName: " 手作市集 ")
        let plain = txn(
            fingerprint: "w-plain", createdAt: date(2026, 12, 12),
            amountMinor: 2000, merchant: "市集檔二", category: .other,
            customCategoryName: "手作市集")
        let pending = txn(
            fingerprint: "w-pending", createdAt: date(2026, 12, 12),
            amountMinor: 3000, merchant: "待確認商戶",
            category: .supermarket, status: .pending,
            customCategoryName: "  ")
        let figures = WidgetSnapshot.figures(
            transactions: [confirmed, padded, plain, pending],
            reference: reference)
        // donut 分類：全空格跌返餐飲；padded 同 plain 合併做一行。
        let byName = Dictionary(
            uniqueKeysWithValues: figures.categories.map { ($0.name, $0.minor) })
        XCTAssertEqual(byName["餐飲"], 4200)
        XCTAssertEqual(byName["手作市集"], 3000)
        XCTAssertNil(byName["   "])
        XCTAssertNil(byName[" 手作市集 "])
        // 待確認／最近 item 分類唔可以空白。
        XCTAssertEqual(figures.pendingItems.first?.category, "超市")
        XCTAssertTrue(figures.recentItems.allSatisfy {
            !$0.category.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty
        })
        XCTAssertTrue(figures.recentItems.contains { $0.category == "餐飲" })
    }

    // MARK: - 商戶學習

    func testLearnWithWhitespaceCustomLearnsBuiltinCategory() {
        // 確認路徑而家傳 displayedCategoryName；以前傳全空格，
        // learn() 空分類守衛成條規則（連戶口）丟棄。
        let transaction = txn(
            fingerprint: "learn-1", merchant: "茶餐廳",
            customCategoryName: "   ")
        FeatureStore.learn(
            merchant: transaction.merchant,
            categoryRaw: transaction.displayedCategoryName,
            accountName: transaction.accountName)
        XCTAssertEqual(
            FeatureStore.learned(for: "茶餐廳")?.categoryRaw, "餐飲")
        XCTAssertEqual(
            FeatureStore.learned(for: "茶餐廳")?.accountName, "現金")
    }

    // MARK: - AI 摘要／本機問答

    func testAISummaryJSONCategoryWhitespaceFallback() throws {
        let whitespace = txn(
            fingerprint: "ai-1", createdAt: date(2026, 12, 12),
            customCategoryName: "   ")
        let padded = txn(
            fingerprint: "ai-2", createdAt: date(2026, 12, 11),
            category: .other, customCategoryName: " 手作市集 ")
        let json = LocalAIAnswer.aiSummaryJSON(
            transactions: [whitespace, padded],
            referenceDate: date(2026, 12, 13))
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8))
                as? [String: Any])
        let recent = try XCTUnwrap(
            object["recentTransactions"] as? [[String: Any]])
        XCTAssertEqual(recent.first?["category"] as? String, "餐飲")
        XCTAssertEqual(recent.last?["category"] as? String, "手作市集")
    }

    func testLocalAICustomCategoryTotalMatchesPaddedName() {
        FeatureStore.customCategories = [
            CustomCategory(name: "手作市集", icon: "🧶", colorHex: "#748695")]
        let padded = txn(
            fingerprint: "ai-custom", createdAt: date(2026, 12, 10),
            amountMinor: 12300, merchant: "市集檔", category: .other,
            customCategoryName: " 手作市集 ")
        let answer = LocalAIAnswer.answer(
            question: "今個月手作市集使咗幾多？",
            transactions: [padded], now: date(2026, 12, 13))
        XCTAssertTrue(answer.contains("手作市集"), "實際：\(answer)")
        XCTAssertTrue(answer.contains("HKD 123.00"), "實際：\(answer)")
    }

    // MARK: - 備份還原寫入正規化

    @MainActor
    func testRestoreTrimsCustomCategoryName() throws {
        let json = """
        {
          "transactions": [
            {
              "createdAt": "2026-12-01T04:00:00Z",
              "amountMinor": 12800, "currencyCode": "HKD",
              "directionRaw": "expense", "merchant": "惠康",
              "categoryRaw": "超市", "fingerprint": "r16-ws",
              "needsReview": false, "sourceRaw": "manual",
              "statusRaw": "confirmed", "accountName": "信用卡",
              "note": "", "ledgerName": "個人",
              "customCategoryName": "   ",
              "splitInfo": "", "cashbackMinor": 0
            },
            {
              "createdAt": "2026-12-02T04:00:00Z",
              "amountMinor": 5000, "currencyCode": "HKD",
              "directionRaw": "expense", "merchant": "市集檔",
              "categoryRaw": "其他", "fingerprint": "r16-padded",
              "needsReview": false, "sourceRaw": "manual",
              "statusRaw": "confirmed", "accountName": "現金",
              "note": "", "ledgerName": "個人",
              "customCategoryName": " 手作市集 ",
              "splitInfo": "", "cashbackMinor": 0
            }
          ],
          "openingBalances": {},
          "customCategories": [],
          "recurringRules": [], "cardRules": [], "savingsGoals": []
        }
        """
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        let message = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("新增 2"), "實際：\(message)")
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        let byFingerprint = Dictionary(
            uniqueKeysWithValues: restored.map { ($0.fingerprint, $0) })
        XCTAssertEqual(byFingerprint["r16-ws"]?.customCategoryName, "")
        XCTAssertEqual(
            byFingerprint["r16-ws"]?.displayedCategoryName, "超市")
        XCTAssertEqual(
            byFingerprint["r16-padded"]?.customCategoryName, "手作市集")
    }

    // MARK: - 合併去重唔俾全空格蓋走自訂分類

    @MainActor
    func testMergeWhitespaceCandidateKeepsExistingCustom() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        let base = date(2026, 12, 12)
        let existing = txn(
            fingerprint: "m-existing", createdAt: base,
            amountMinor: 5000, merchant: "未知商戶", category: .other,
            sender: "Mox", customCategoryName: "手作市集")
        context.insert(existing)
        try context.save()
        let candidate = txn(
            fingerprint: "m-candidate",
            createdAt: base.addingTimeInterval(60),
            amountMinor: 5000, merchant: "百佳", category: .supermarket,
            sender: "Wallet", customCategoryName: "   ")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.merchant, "百佳")
        XCTAssertEqual(existing.customCategoryName, "手作市集")
    }

    @MainActor
    func testMergePaddedCandidateCustomStoredTrimmed() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        defer { _ = container }
        let base = date(2026, 12, 12)
        let existing = txn(
            fingerprint: "m2-existing", createdAt: base,
            amountMinor: 5000, merchant: "未知商戶", category: .other,
            sender: "Mox")
        context.insert(existing)
        try context.save()
        let candidate = txn(
            fingerprint: "m2-candidate",
            createdAt: base.addingTimeInterval(60),
            amountMinor: 5000, merchant: "百佳", category: .supermarket,
            sender: "Wallet", customCategoryName: " 手作市集 ")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.customCategoryName, "手作市集")
    }
}
