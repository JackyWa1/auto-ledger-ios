import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round102 capture/stats final fuzz（本地未 push）：
/// - sender 身份同戶口銀行身份唔一致：東亞／花旗／livi
///   等當跨來源、Title 銀行名變商戶名。
/// - 捷徑日期長格式帶星期／中文時分 parse 唔到。
/// - 退款配對非退款收入漏薪金同義詞（月薪／佣金）。
/// - 合併商戶升級嗰陣戶口停喺泛稱、分類升級唔跟自訂名。
/// - 定期規則薪金別名跌訂閱、零額草稿照儲存、負額
///   每月等值出負數、分類預算 NaN 總額污染排序。
final class OvernightRound102CaptureStatsFinalFuzzTests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "displayCurrency", "recurringRules", "currentLedger"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.recurringRules = []
        FeatureStore.currentLedger = "個人"
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        super.tearDown()
    }

    @MainActor
    private func makeContext(
        inserting existing: [LedgerTransaction] = []
    ) throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(
                isStoredInMemoryOnly: true))
        retainedContainers.append(container)
        retainedContexts.append(container.mainContext)
        for transaction in existing {
            container.mainContext.insert(transaction)
        }
        try container.mainContext.save()
        return container.mainContext
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        direction: TransactionDirection = .expense,
        category: ExpenseCategory = .dining,
        sender: String? = nil,
        accountName: String = "信用卡",
        note: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: 6800,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: category,
            sender: sender,
            fingerprint: UUID().uuidString,
            source: .shortcut,
            status: .pending,
            accountName: accountName,
            note: note
        )
        transaction.ledgerName = "個人"
        return transaction
    }

    // MARK: - sender 身份

    func testSenderBankAliasesAlignWithAccountIdentity() {
        let pairs: [(String, String)] = [
            ("Bank of East Asia", "東亞銀行"),
            ("BEA", "東亞"),
            ("Dah Sing Bank", "大新銀行"),
            ("Citibank", "花旗銀行"),
            ("Citi", "Citibank Hong Kong"),
            ("livi bank", "理慧銀行"),
            ("WeLab Bank", "匯立銀行"),
            ("Ant Bank", "螞蟻銀行"),
            ("Fusion Bank", "富融銀行"),
            ("Airstar Bank", "天星銀行"),
            ("Tap & Go", "拍住賞"),
            ("BoC Pay", "bocpay"),
            ("PayPal", "貝寶")
        ]
        for (lhs, rhs) in pairs {
            XCTAssertEqual(
                TransactionImporter.canonicalSenderKey(lhs),
                TransactionImporter.canonicalSenderKey(rhs),
                "\(lhs) vs \(rhs)")
            XCTAssertNotNil(
                TransactionImporter.canonicalSenderKey(lhs))
        }
        // 唔同銀行唔可以撞身份。
        XCTAssertNotEqual(
            TransactionImporter.canonicalSenderKey("東亞銀行"),
            TransactionImporter.canonicalSenderKey("大新銀行"))
    }

    func testShortcutMerchantRejectsBankAndWalletTitles() {
        for title in ["東亞銀行", "Citibank", "livi bank",
                      "Tap & Go", "拍住賞", "PayPal"] {
            XCTAssertEqual(
                TransactionImporter.shortcutMerchant(
                    merchant: nil, name: nil, title: title,
                    subtitle: "麥當勞", app: nil),
                "麥當勞", title)
        }
    }

    // MARK: - 捷徑日期

    func testShortcutDateWeekdayAndChineseTimeFormats() {
        let calendar = Calendar.current
        let cases: [(String, Int, Int)] = [
            ("Sunday, December 13, 2026", 0, 0),
            ("Sunday, December 13, 2026 at 1:46 PM", 13, 46),
            ("Sun, 13 Dec 2026 13:46", 13, 46),
            ("2026年12月13日星期日 下午1:46", 13, 46),
            ("2026年12月13日13時46分", 13, 46),
            ("2026年12月13日 13時46分", 13, 46)
        ]
        for (text, hour, minute) in cases {
            let parsed = TransactionImporter.parseShortcutDate(text)
            XCTAssertNotNil(parsed, text)
            guard let parsed else { continue }
            let components = calendar.dateComponents(
                [.year, .month, .day, .hour, .minute], from: parsed)
            XCTAssertEqual(components.year, 2026, text)
            XCTAssertEqual(components.month, 12, text)
            XCTAssertEqual(components.day, 13, text)
            XCTAssertEqual(components.hour, hour, text)
            XCTAssertEqual(components.minute, minute, text)
        }
        // 唔存在日期照舊拒，唔滾月。
        XCTAssertNil(TransactionImporter.parseShortcutDate(
            "Sunday, February 31, 2026"))
    }

    // MARK: - 退款配對

    @MainActor
    func testRefundMatchingSkipsSalarySynonymIncome() throws {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let expense = txn(base, merchant: "僱主公司")
        let context = try makeContext(inserting: [expense])
        for wording in ["月薪", "薪酬", "雙糧", "佣金",
                        "commission"] {
            let income = txn(
                base.addingTimeInterval(3600),
                merchant: "僱主公司",
                direction: .income,
                category: .salary,
                note: wording)
            TransactionImporter.applyRefundMatching(
                context: context, transaction: income)
            XCTAssertFalse(
                income.note.contains("退款配對"), wording)
            XCTAssertFalse(
                expense.note.contains("已退款配對"), wording)
        }
        // 真退款照配。
        let refund = txn(
            base.addingTimeInterval(7200),
            merchant: "僱主公司",
            direction: .income,
            category: .other,
            note: "退款")
        TransactionImporter.applyRefundMatching(
            context: context, transaction: refund)
        XCTAssertTrue(refund.note.contains("退款配對"))
        XCTAssertTrue(expense.note.contains("已退款配對"))
    }

    // MARK: - 合併升級

    @MainActor
    func testMergeMerchantUpgradeAdoptsSpecificAccount() throws {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let existing = txn(
            base, merchant: "未知商戶",
            category: .other,
            sender: "Wallet", accountName: "現金")
        let context = try makeContext(inserting: [existing])
        let candidate = txn(
            base.addingTimeInterval(300),
            merchant: "麥當勞",
            sender: "HSBC", accountName: "匯豐銀行")
        let outcome = TransactionImporter
            .mergeDuplicateIfNeeded(
                context: context, candidate: candidate)
        XCTAssertNotNil(outcome)
        XCTAssertEqual(existing.merchant, "麥當勞")
        XCTAssertEqual(existing.accountName, "匯豐銀行")
    }

    @MainActor
    func testMergeKeepsSpecificAccountAndCopiesCustomCategory()
        throws {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        // 兩邊都實名戶口：保留 existing，唔俾 candidate 蓋。
        let existing = txn(
            base, merchant: "麥當勞",
            category: .other,
            sender: "Wallet", accountName: "Mox")
        let context = try makeContext(inserting: [existing])
        let candidate = txn(
            base.addingTimeInterval(300),
            merchant: "McDonald's HK",
            sender: "HSBC", accountName: "匯豐銀行")
        candidate.customCategoryName = "快餐"
        let outcome = TransactionImporter
            .mergeDuplicateIfNeeded(
                context: context, candidate: candidate)
        XCTAssertNotNil(outcome)
        XCTAssertEqual(existing.accountName, "Mox")
        // 分類由其他升級做餐飲嗰陣自訂名一齊跟。
        XCTAssertEqual(existing.category, .dining)
        XCTAssertEqual(existing.customCategoryName, "快餐")
    }

    // MARK: - 定期／預算

    @MainActor
    func testRecurringSalaryAliasCategoryGeneratesSalary()
        throws {
        let context = try makeContext()
        let today = Calendar.current.startOfDay(for: Date())
        for alias in ["工資", "月薪", "payroll"] {
            var rule = RecurringRule(
                merchant: "僱主公司", amountMinor: 2_000_000)
            rule.directionRaw = "income"
            rule.categoryRaw = alias
            rule.frequencyRaw = "monthly"
            rule.nextDate = today
            FeatureStore.recurringRules = [rule]
            RecurringGenerator.generateDue(context: context)
            let generated = try context.fetch(
                FetchDescriptor<LedgerTransaction>())
                .filter { $0.fingerprint.hasPrefix("recurring-") }
            XCTAssertEqual(generated.count, 1, alias)
            XCTAssertEqual(
                generated.first?.category, .salary, alias)
            XCTAssertEqual(
                generated.first?.customCategoryName, "", alias)
            for transaction in generated {
                context.delete(transaction)
            }
            try context.save()
        }
    }

    func testSubscriptionDraftZeroAmountInvalid() {
        let zero = SubscriptionRuleDraft(
            name: "Netflix", amountText: "0")
        XCTAssertFalse(zero.isValid)
        XCTAssertNil(zero.makeRule())
        let positive = SubscriptionRuleDraft(
            name: "Netflix", amountText: "98")
        XCTAssertTrue(positive.isValid)
        XCTAssertNotNil(positive.makeRule())
    }

    func testMonthlyEquivalentNonPositiveRuleIsZero() {
        var rule = RecurringRule(
            merchant: "Netflix", amountMinor: -9800)
        rule.frequencyRaw = "weekly"
        XCTAssertEqual(
            SubscriptionDueDate.monthlyEquivalentMinor(for: rule),
            0)
        rule.amountMinor = 0
        XCTAssertEqual(
            SubscriptionDueDate.monthlyEquivalentMinor(for: rule),
            0)
        rule.amountMinor = 9800
        rule.frequencyRaw = "monthly"
        XCTAssertEqual(
            SubscriptionDueDate.monthlyEquivalentMinor(for: rule),
            9800)
    }

    func testCategoryBudgetStatusesSkipNonFiniteTotals() {
        let statuses = CategoryBudgetStore.statuses(
            totalsByRaw: ["餐飲": 5000, "交通": 3000],
            budgets: ["餐飲": 100, "交通": 100],
            convert: { $0 },
            doubleTotalsByRaw: [
                "餐飲": .nan, "交通": 3000
            ])
        XCTAssertEqual(statuses.count, 2)
        for status in statuses {
            XCTAssertTrue(status.percent.isFinite)
        }
        let dining = statuses.first { $0.category == .dining }
        XCTAssertEqual(dining?.spentMinor, 0)
        let transport = statuses.first {
            $0.category == .transport
        }
        XCTAssertEqual(transport?.spentMinor, 3000)
    }
}
