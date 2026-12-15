import XCTest
@testable import AutoLedgerHK

/// Round136 — 大型帳本（5k–50k）效能／資料完整性審計修復。
/// 全部係行為不變嘅 cache／lazy／上限修復，呢度驗：
/// 篩選選項身份合併、widget figures 頭 100＋occurrence＋
/// fingerprint 快照大小、分類總額／結餘／帳本名 cache
/// 結果、CSV preview 大批量、備份收據相封頂。
final class OvernightRound136PerfDataIntegrityTests: XCTestCase {

    private var savedDisplayCurrency: Any?

    override func setUp() {
        super.setUp()
        savedDisplayCurrency = UserDefaults.standard
            .object(forKey: "displayCurrency")
        UserDefaults.standard.set("HKD", forKey: "displayCurrency")
    }

    override func tearDown() {
        if let savedDisplayCurrency {
            UserDefaults.standard.set(
                savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "displayCurrency")
        }
        super.tearDown()
    }

    private func txn(
        _ createdAt: Date, amountMinor: Int,
        status: TransactionStatus = .confirmed,
        fingerprint: String,
        merchant: String = "麥當勞",
        category: ExpenseCategory = .dining,
        accountName: String = "現金"
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense,
            merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: status, accountName: accountName)
        transaction.ledgerName = FeatureStore.currentLedger
        return transaction
    }

    // MARK: - LedgerFilterOptions

    func testFilterOptionsMergedPreservesBaseAndDedupsVariants() {
        // base 原樣保留（連既有身份重複都唔郁，同舊版一致）。
        XCTAssertEqual(
            LedgerFilterOptions.merged(
                base: ["餐飲", "餐饮"],
                observed: ["Dining", "餐飲", "寵物", "寵物", ""],
                current: nil),
            ["餐飲", "餐饮", "Dining", "寵物"])
        // current 未見過補尾；變體寫法唔重複補。
        XCTAssertEqual(
            LedgerFilterOptions.merged(
                base: ["餐飲"], observed: [],
                current: "旅行"),
            ["餐飲", "旅行"])
        XCTAssertEqual(
            LedgerFilterOptions.merged(
                base: ["餐飲"], observed: [],
                current: "餐饮"),
            ["餐飲"])
        // 全空格 observed 只入一次（身份同為空，同舊 equal 一致）。
        XCTAssertEqual(
            LedgerFilterOptions.merged(
                base: ["餐飲"], observed: ["  ", " "],
                current: nil),
            ["餐飲", "  "])
    }

    func testFilterOptionsMergedLargeObserved() {
        let observed = (0..<50_000).map { "分類\($0 % 25)" }
        let options = LedgerFilterOptions.merged(
            base: ["餐飲"], observed: observed, current: nil)
        XCTAssertEqual(options.count, 26)
        XCTAssertEqual(options.first, "餐飲")
        XCTAssertEqual(options.last, "分類24")
    }

    // MARK: - Widget figures 大型帳本

    @MainActor
    func testFiguresLargeLedgerPendingCapAndTotals() {
        let reference = Date(timeIntervalSince1970: 1_797_000_000)
        var transactions: [LedgerTransaction] = []
        // 20k 筆舊已確認支出（唔入今日／今週／今月）。
        for index in 0..<20_000 {
            transactions.append(txn(
                reference.addingTimeInterval(
                    -Double(400 + index) * 86_400),
                amountMinor: 100,
                fingerprint: "r136-old-\(index)"))
        }
        // 今日一筆＋最近支出。
        transactions.append(txn(
            reference.addingTimeInterval(-3600),
            amountMinor: 12_345, fingerprint: "r136-today",
            merchant: "今日商戶"))
        // 5k 筆待確認，FIFO 最舊先。
        for index in 0..<5_000 {
            transactions.append(txn(
                reference.addingTimeInterval(
                    -Double(5_000 - index) * 60),
                amountMinor: 500, status: .pending,
                fingerprint: "r136-pending-\(index)"))
        }
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: reference)
        XCTAssertEqual(figures.pendingCount, 5_000)
        XCTAssertEqual(
            figures.pendingItems.count,
            WidgetSnapshot.maxPendingSnapshotItems)
        XCTAssertEqual(
            figures.pendingItems.first?.fingerprint,
            "r136-pending-0")
        XCTAssertEqual(
            figures.pendingItems.last?.fingerprint,
            "r136-pending-99")
        XCTAssertEqual(figures.todayExpenseMinor, 12_345)
        XCTAssertEqual(figures.recentMerchant, "今日商戶")
        XCTAssertEqual(figures.recentExpenseMinor, 12_345)
        XCTAssertEqual(figures.recentItems.count, 3)
    }

    @MainActor
    func testFiguresOccurrenceTwinOfDisplayedPending() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        var transactions: [LedgerTransaction] = []
        // 已確認孖生筆（同指紋同秒）排 occurrence 0。
        transactions.append(txn(
            base, amountMinor: 100, status: .confirmed,
            fingerprint: "r136-twin"))
        transactions.append(txn(
            base, amountMinor: 200, status: .pending,
            fingerprint: "r136-twin"))
        // 大量其他待確認唔影響頭 100 入面嘅編號。
        for index in 0..<2_000 {
            transactions.append(txn(
                base.addingTimeInterval(Double(index + 1) * 60),
                amountMinor: 300, status: .pending,
                fingerprint: "r136-other-\(index)"))
        }
        let figures = WidgetSnapshot.figures(
            transactions: transactions,
            reference: base.addingTimeInterval(3600))
        XCTAssertEqual(figures.pendingItems.first?.occurrence, 1)
    }

    @MainActor
    func testFiguresPendingFingerprintSnapshotSizeBound() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        // 清洗後短、原字串黐幾千零寬 padding：快照寫清洗版。
        let padded = String(repeating: "\u{200B}", count: 5_000)
            + "r136-pad"
        let longPadded = txn(
            base, amountMinor: 100, status: .pending,
            fingerprint: padded)
        // 短 padding 原樣保留（widget raw 後備不變）。
        let shortPadded = txn(
            base.addingTimeInterval(60), amountMinor: 100,
            status: .pending, fingerprint: " r136-short ")
        let figures = WidgetSnapshot.figures(
            transactions: [longPadded, shortPadded],
            reference: base.addingTimeInterval(3600))
        XCTAssertEqual(figures.pendingItems.count, 2)
        XCTAssertEqual(
            figures.pendingItems.first?.fingerprint, "r136-pad")
        XCTAssertEqual(
            figures.pendingItems.last?.fingerprint, " r136-short ")
    }

    // MARK: - 分類總額／結餘／帳本名 cache 結果

    func testCategoryTotalsLargeVariantRaw() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        var transactions: [LedgerTransaction] = []
        for index in 0..<20_000 {
            let transaction = txn(
                base, amountMinor: 100,
                fingerprint: "r136-cat-\(index)")
            // 變體寫法要 folding 先認到餐飲，cache 唔可以改結果。
            transaction.categoryRaw = index % 2 == 0
                ? "餐饮" : "Dining"
            transactions.append(transaction)
        }
        let totals = LedgerStats.categoryTotals(
            transactions, direction: .expense)
        XCTAssertEqual(totals.count, 1)
        XCTAssertEqual(totals.first?.category, .dining)
        XCTAssertEqual(totals.first?.total, 2_000_000)
    }

    func testBalancesLargeAliasAccounts() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        var transactions: [LedgerTransaction] = []
        for index in 0..<20_000 {
            transactions.append(txn(
                base, amountMinor: 100,
                fingerprint: "r136-bal-\(index)",
                accountName: index % 2 == 0 ? "現金" : "Cash"))
        }
        let balances = AccountBalanceCalculator.balances(
            transactions: transactions,
            openingBalances: [:],
            knownAccounts: ["現金"],
            referenceDate: base.addingTimeInterval(3600),
            resetSchedules: [:],
            hiddenAccounts: [])
        XCTAssertEqual(balances.count, 1)
        XCTAssertEqual(balances.first?.name, "現金")
        XCTAssertEqual(balances.first?.balanceMinor, -2_000_000)
    }

    func testNormalizedLedgersLargeRepeatedNames() {
        var names = Array(repeating: "個人", count: 50_000)
        names.append("Family")
        names.append("family")
        names.append("Ｆａｍｉｌｙ")
        XCTAssertEqual(
            FeatureStore.normalizedLedgers(names),
            ["個人", "Family"])
    }

    // MARK: - TagStore snapshot

    func testTagSnapshotEquivalence() {
        let transaction = txn(
            Date(), amountMinor: 100, fingerprint: "r136-tag")
        let snapshot = ["r136-tag": ["#旅行", "旅行", "日本"]]
        XCTAssertEqual(
            TagStore.tags(for: transaction, in: snapshot),
            TagStore.cleanedTags(["#旅行", "旅行", "日本"]))
        XCTAssertEqual(
            TagStore.tags(for: transaction, in: [:]), [])
    }

    // MARK: - CSV 大批量

    func testCSVPreviewLargeRows() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let rows = (0..<20_000).map { index in
            ChingCSVRow(
                id: index, date: base, direction: .expense,
                amountMinor: 100, currencyCode: "HKD",
                hkdMinor: 100,
                categoryName: index % 2 == 0 ? "飲食" : "神秘分類",
                accountName: "現金", destinationAccount: "",
                merchant: "商戶", note: "",
                fingerprint: "r136-csv-\(index)")
        }
        let preview = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: Set(
                ExpenseCategory.allCases.map { $0.rawValue }))
        XCTAssertEqual(preview.freshRows.count, 20_000)
        XCTAssertEqual(preview.accounts, ["現金"])
        XCTAssertEqual(
            preview.unmatchedCategories.map { $0.name },
            ["神秘分類"])
        XCTAssertEqual(
            preview.unmatchedCategories.first?.count, 10_000)
    }

    func testResolveCategoryIdentityVariant() {
        // padded 變體 exact 對唔上 autoMap，身份表要認到。
        let row = ChingCSVRow(
            id: 0, date: Date(), direction: .expense,
            amountMinor: 100, currencyCode: "HKD", hkdMinor: 100,
            categoryName: " 飲食 ", accountName: "現金",
            destinationAccount: "", merchant: "商戶", note: "",
            fingerprint: "r136-resolve")
        XCTAssertEqual(
            ChingCSVImporter.resolveCategory(
                row: row, choices: [:]).category,
            .dining)
    }

    // MARK: - 備份收據相封頂

    func testSanitizedBackupItemDropsOversizedReceiptPhoto() {
        var item = TransactionBackup(
            createdAt: Date(), amountMinor: 100,
            currencyCode: "HKD", directionRaw: "expense",
            merchant: "商戶", categoryRaw: "餐飲",
            fingerprint: "r136-photo", needsReview: false,
            sourceRaw: "manual", statusRaw: "confirmed",
            accountName: "現金", note: "", ledgerName: "個人",
            customCategoryName: "", splitInfo: "",
            cashbackMinor: 0)
        item.receiptPhotoData = Data(
            count: CaptureImagePolicy.maxStoredBytes + 1)
        XCTAssertNil(
            BackupHelper.sanitizedBackupItem(item).receiptPhotoData)
        item.receiptPhotoData = Data(count: 1024)
        XCTAssertEqual(
            BackupHelper.sanitizedBackupItem(item)
                .receiptPhotoData?.count,
            1024)
    }
}
