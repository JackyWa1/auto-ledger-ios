import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round126-128 P1 回歸（parser 除外）：
/// (1) 隱藏現金／信用卡預設、還款來源、訂閱 picker；
/// (2) 隱藏卡 banner；(3) balances seed $0 行＋Double 累計；
/// (4) backup／CSV 同指紋 multiset 2→2、widget occurrence；
/// (5) Ching 指紋 canonical 變體＋legacy；(6) 每週 elapsed。
final class Round126HiddenDefaultsMultisetTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ y: Int, _ m: Int, _ d: Int,
                      hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: y, month: m, day: d, hour: hour)) ?? .distantPast
    }

    private var savedHidden: [String]?
    private var savedCurrency: String?

    override func setUp() {
        super.setUp()
        savedHidden = UserDefaults.standard
            .stringArray(forKey: "hiddenAccounts")
        savedCurrency = UserDefaults.standard
            .string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        if let savedHidden {
            UserDefaults.standard.set(
                savedHidden, forKey: "hiddenAccounts")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "hiddenAccounts")
        }
        if let savedCurrency {
            UserDefaults.standard.set(
                savedCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func txn(
        _ d: Date, _ amt: Int, account: String = "現金",
        direction: TransactionDirection = .expense,
        merchant: String = "m", fingerprint: String = UUID().uuidString,
        status: TransactionStatus = .confirmed,
        destination: String = ""
    ) -> LedgerTransaction {
        let t = LedgerTransaction(
            createdAt: d, amountMinor: amt, currencyCode: "HKD",
            direction: direction, merchant: merchant,
            category: .other, fingerprint: fingerprint,
            needsReview: false, source: .manual, status: status,
            accountName: account)
        t.destinationAccount = destination
        return t
    }

    // MARK: - 隱藏預設／還款來源

    func testDefaultAndRepaymentSourceSkipHidden() {
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: ["現金"]),
            "八達通")
        XCTAssertEqual(
            AccountBalanceCalculator.defaultAccountName(
                hiddenAccounts: ["信用卡"], preferred: "信用卡"),
            "現金")
        // 現金隱藏：還款唔扣隱藏現金
        XCTAssertEqual(
            AccountBalanceCalculator.repaymentSourceAccountName(
                cardName: "恒生信用卡", hiddenAccounts: ["現金"]),
            "八達通")
        // 卡名係現金：避開自己
        XCTAssertEqual(
            AccountBalanceCalculator.repaymentSourceAccountName(
                cardName: "現金", hiddenAccounts: []),
            "八達通")
        XCTAssertTrue(CardRepaymentHelper
            .canRecordRepaymentTransfer(
                ruleName: "現金", hiddenAccounts: []))
        XCTAssertFalse(CardRepaymentHelper
            .canRecordRepaymentTransfer(
                ruleName: "  ", hiddenAccounts: []))
    }

    func testSubscriptionDraftDefaultSkipsHiddenCard() {
        FeatureStore.hiddenAccounts = ["信用卡"]
        XCTAssertEqual(SubscriptionRuleDraft().accountName, "現金")
        let options = AccountBalanceCalculator
            .deduplicatedAccountOptions(
                AccountBalanceCalculator.presetAccounts
                    + ["信用卡", "Cash"],
                hiddenAccounts: ["信用卡", "現金"])
        XCTAssertFalse(options.contains("信用卡"))
        XCTAssertFalse(options.contains("現金"))
        XCTAssertFalse(options.contains("Cash"))
    }

    func testHiddenCardNoBanner() {
        let rule = CardRule(
            name: "恒生信用卡", statementDay: 1, dueDay: 16)
        let txns = [txn(date(2026, 11, 20), 50000,
                        account: "恒生信用卡")]
        let visible = CardRepaymentHelper.dueItems(
            rules: [rule], transactions: txns,
            reference: date(2026, 12, 15), calendar: calendar,
            hiddenAccounts: [])
        XCTAssertEqual(visible.count, 1)
        let hidden = CardRepaymentHelper.dueItems(
            rules: [rule], transactions: txns,
            reference: date(2026, 12, 15), calendar: calendar,
            hiddenAccounts: ["恒生信用卡"])
        XCTAssertTrue(hidden.isEmpty)
    }

    // MARK: - balances seed + Double

    func testBalancesSeedResetAndPrePeriodRows() {
        let ref = date(2026, 12, 15)
        // 只有上月交易＋每月重置、唔喺 known／期初：出 $0 行
        let balances = AccountBalanceCalculator.balances(
            transactions: [txn(date(2026, 11, 20), 50000,
                               account: "自訂戶口")],
            openingBalances: [:], knownAccounts: [],
            referenceDate: ref,
            resetSchedules: ["自訂戶口": "monthly"],
            hiddenAccounts: [], calendar: calendar)
        XCTAssertEqual(
            balances.first { $0.name == "自訂戶口" }?.balanceMinor, 0)
        // 有重置設定但完全冇交易：出 $0 行
        let resetOnly = AccountBalanceCalculator.balances(
            transactions: [], openingBalances: [:],
            knownAccounts: [], referenceDate: ref,
            resetSchedules: ["PayMe": "daily"],
            hiddenAccounts: [], calendar: calendar)
        XCTAssertEqual(
            resetOnly.first { $0.name == "PayMe" }?.balanceMinor, 0)
        // 轉賬目的地只有 pre-period：目的地出 $0 行
        let dest = AccountBalanceCalculator.balances(
            transactions: [txn(
                date(2026, 11, 20), 10000, account: "銀行",
                direction: .transfer, destination: "新戶口")],
            openingBalances: [:], knownAccounts: [],
            referenceDate: ref,
            resetSchedules: ["新戶口": "monthly"],
            hiddenAccounts: [], calendar: calendar)
        XCTAssertEqual(
            dest.first { $0.name == "新戶口" }?.balanceMinor, 0)
    }

    func testBalancesDoubleAccumulationOrderIndependent() {
        let ref = date(2026, 12, 15)
        let cap = FeatureStore.maxConvertedMinor
        // 封頂收入兩筆＋同額支出排尾：逐筆飽和 Int 會少
        // 一筆 cap，Double 累計最後先飽和要啱數。
        let txns = [
            txn(date(2026, 12, 1), cap, direction: .income),
            txn(date(2026, 12, 2), cap, direction: .income),
            txn(date(2026, 12, 3), cap, direction: .expense)
        ]
        let balances = AccountBalanceCalculator.balances(
            transactions: txns, openingBalances: [:],
            knownAccounts: ["現金"], referenceDate: ref,
            resetSchedules: [:], hiddenAccounts: [],
            calendar: calendar)
        XCTAssertEqual(
            balances.first { $0.name == "現金" }?.balanceMinor, cap)
    }

    // MARK: - 每週 elapsed

    func testWeeklySavingsSameElapsedWeekdays() {
        // 2026-12-15 星期二：今週一二 vs 上週一二，
        // 上週三至日唔入比較。
        let txns = [
            txn(date(2026, 12, 7), 10000),   // 上週一
            txn(date(2026, 12, 8), 10000),   // 上週二
            txn(date(2026, 12, 13), 90000),  // 上週日
            txn(date(2026, 12, 14), 10000),  // 今週一
            txn(date(2026, 12, 15), 10000)   // 今週二
        ]
        let summary = WeeklySavingsCalculator.summary(
            transactions: txns, referenceDate: date(2026, 12, 15),
            calendar: calendar)
        XCTAssertEqual(summary.thisWeekExpenseMinor, 20000)
        XCTAssertEqual(summary.lastWeekExpenseMinor, 20000)
        XCTAssertEqual(summary.weekChangeRatio ?? -1, 0,
                       accuracy: 0.0001)
    }

    // MARK: - Ching 指紋 canonical／legacy／multiset

    private func chingCSV(account: String, category: String,
                          merchant: String) -> String {
        """
        Date,Description,Amount,Currency,Category,Account,Type
        2026-12-01,\(merchant),128.00,HKD,\(category),\(account),expense
        """
    }

    func testChingFingerprintCanonicalVariants() {
        let a = ChingCSVImporter.parse(text: chingCSV(
            account: "Cash", category: "Dining",
            merchant: "McDonald's"))
        let b = ChingCSVImporter.parse(text: chingCSV(
            account: "現金", category: "餐饮",
            merchant: "ＭＣＤＯＮＡＬＤ'Ｓ"))
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(b.count, 1)
        XCTAssertEqual(a.first?.fingerprint, b.first?.fingerprint)
        // legacy 三代都保留俾去重查舊庫
        XCTAssertFalse(a.first?.previousFingerprint.isEmpty ?? true)
        XCTAssertFalse(a.first?.olderFingerprint.isEmpty ?? true)
        XCTAssertFalse(a.first?.legacyFingerprint.isEmpty ?? true)
        // 舊庫存 v3 指紋：preview 照認重複
        let preview = ChingCSVImporter.preview(
            rows: b,
            existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: ["餐飲"],
            existingFingerprintCounts: [
                a[0].previousFingerprint: 1
            ])
        XCTAssertEqual(preview.freshRows.count, 0)
        XCTAssertEqual(preview.duplicateCount, 1)
    }

    func testChingMultisetTwoToTwo() {
        let row = chingCSV(account: "現金", category: "餐飲",
                           merchant: "咖啡")
        let text = row + "\n"
            + "2026-12-01,咖啡,128.00,HKD,餐飲,現金,expense"
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 2)
        let empty = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金"], knownCategoryNames: ["餐飲"],
            existingFingerprintCounts: [:])
        XCTAssertEqual(empty.freshRows.count, 2)
        let oneExisting = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金"], knownCategoryNames: ["餐飲"],
            existingFingerprintCounts: [rows[0].fingerprint: 1])
        XCTAssertEqual(oneExisting.freshRows.count, 1)
        let twoExisting = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金"], knownCategoryNames: ["餐飲"],
            existingFingerprintCounts: [rows[0].fingerprint: 2])
        XCTAssertEqual(twoExisting.freshRows.count, 0)
    }

    // MARK: - 備份 multiset 2→2

    func testBackupRestoreIdenticalFingerprintTwoToTwo() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(
                isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let source = [
            txn(date(2026, 12, 1), 12800, merchant: "咖啡",
                fingerprint: "same-fp"),
            txn(date(2026, 12, 1), 12800, merchant: "咖啡",
                fingerprint: "same-fp")
        ]
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: source))
        _ = BackupHelper.restore(
            data: data, context: context, mode: .merge)
        var fetched = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(fetched.count, 2)
        // 再還原同一份：唔變 4 筆
        _ = BackupHelper.restore(
            data: data, context: context, mode: .merge)
        fetched = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(fetched.count, 2)
    }

    // MARK: - Widget occurrence

    func testWidgetPendingOccurrence() {
        let d = date(2026, 12, 15)
        let pending = [
            txn(d, 12800, merchant: "咖啡",
                fingerprint: "same-fp", status: .pending),
            txn(d, 12800, merchant: "咖啡",
                fingerprint: "same-fp", status: .pending)
        ]
        let figures = WidgetSnapshot.figures(
            transactions: pending, reference: d, calendar: calendar)
        XCTAssertEqual(figures.pendingCount, 2)
        XCTAssertEqual(figures.pendingItems.count, 2)
        XCTAssertEqual(
            figures.pendingItems.map { $0.occurrence }, [0, 1])
        // 排隊動作按 occurrence 揀到唔同筆
        let first = WidgetSnapshot.queuedWidgetMatch(
            pending, actionDate: d.timeIntervalSince1970,
            occurrence: 0)
        let second = WidgetSnapshot.queuedWidgetMatch(
            pending, actionDate: d.timeIntervalSince1970,
            occurrence: 1)
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertTrue(first !== second)
        // 冇 occurrence（舊 queue）同秒兩筆照舊唔估
        XCTAssertNil(WidgetSnapshot.queuedWidgetMatch(
            pending, actionDate: d.timeIntervalSince1970))
    }
}
