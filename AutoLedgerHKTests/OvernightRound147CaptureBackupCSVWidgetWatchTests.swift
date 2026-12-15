import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round147 capture dedup／merge＋backup／CSV＋Widget／Watch
/// 審核回歸：
/// - 八達通增值路徑補返「同一 sender 永遠唔合併」（以前
///   支出對轉賬方向唔同就合併，食第二次真增值）；
/// - 分拆第一件指紋繼承清洗（recurring 變體／淨零寬唔
///   繼承、padded hash 繼承清洗版）；
/// - 單帳本備份宣告帳本清單係空嗰陣唔再成份照入；
/// - 空指紋備份交易用內容衍生穩定指紋，同一份備份還原
///   兩次唔重複、標籤掛得返；
/// - CSV BOM／NBSP 喺引號欄之前照認欄首引號、Ching 引號
///   備註 CRLF／LF 指紋一致、月結單方向欄認轉入／轉出；
/// - Widget 快照簽名包最近支出商戶／金額，改商戶名會刷新。
/// Watch complication compact 金額冇共用 code，靠 harness
/// 模擬＋code review，CI 編譯 extension 驗證。
final class OvernightRound147CaptureBackupCSVWidgetWatchTests:
    XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "ledgerNames",
        "currentLedger", "openingBalances", "customCategories",
        "recurringRules", "cardRules", "savingsGoals",
        "customAccounts", "transactionTags", "allTags",
        "trustedMerchants", "autoConfirmThresholdHKD"
    ]
    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.openingBalances = [:]
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.savingsGoals = []
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 0
        UserDefaults.standard.set([String](), forKey: "customAccounts")
        UserDefaults.standard.removeObject(forKey: "transactionTags")
        UserDefaults.standard.set([String](), forKey: "allTags")
    }

    override func tearDown() {
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(
                isStoredInMemoryOnly: true))
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        return context
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        amountMinor: Int = 10000,
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .pending,
        accountName: String = "信用卡",
        fingerprint: String = UUID().uuidString,
        sender: String? = nil,
        rawMessage: String? = nil,
        destinationAccount: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: .transport,
            sender: sender,
            rawMessage: rawMessage,
            fingerprint: fingerprint,
            source: .shortcut,
            status: status,
            accountName: accountName)
        transaction.destinationAccount = destinationAccount
        transaction.ledgerName = "個人"
        return transaction
    }

    // MARK: - 八達通同一 sender 唔合併

    @MainActor
    func testOctopusSameSenderExpenseTransferPairDoesNotMerge()
        throws {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let context = try makeContext()
        // 同一 sender（Mox）連發兩次增值：一筆舊式支出、
        // 一筆轉賬，5 分鐘內同金額——係兩次真增值，唔合併。
        let existing = txn(
            base, merchant: "Octopus", direction: .expense,
            accountName: "八達通", fingerprint: "r147-oct-1",
            sender: "Mox",
            rawMessage: "Mox\nOCL*OCTOPUS 消費 HKD 100.00")
        context.insert(existing)
        try context.save()
        let candidate = txn(
            base.addingTimeInterval(5 * 60), merchant: "八達通",
            direction: .transfer, fingerprint: "r147-oct-2",
            sender: "Mox",
            rawMessage: "Mox\nOCL*OCTOPUS 消費 HKD 100.00",
            destinationAccount: "八達通")
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate))
        XCTAssertEqual(existing.direction, .expense)
    }

    @MainActor
    func testOctopusCrossSourcePairStillMerges() throws {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let context = try makeContext()
        let existing = txn(
            base, merchant: "Octopus", direction: .expense,
            accountName: "八達通", fingerprint: "r147-oct-3",
            sender: "Mox",
            rawMessage: "Mox\nOCL*OCTOPUS 消費 HKD 100.00")
        context.insert(existing)
        try context.save()
        let candidate = txn(
            base.addingTimeInterval(5 * 60), merchant: "八達通",
            direction: .transfer, fingerprint: "r147-oct-4",
            sender: "Wallet",
            rawMessage: "Wallet\nOctopus\nHK$100.00",
            destinationAccount: "八達通")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.direction, .transfer)
    }

    // MARK: - 分拆指紋繼承清洗

    func testSplitInheritedFingerprintNormalization() {
        // recurring 變體（padding／大楷／零寬）唔繼承。
        XCTAssertNil(SplitCalculator.inheritedFingerprint(
            original: " Recurring-abc", pieceIndex: 0))
        XCTAssertNil(SplitCalculator.inheritedFingerprint(
            original: "\u{200B}recurring-abc", pieceIndex: 0))
        // 淨空白／零寬唔繼承。
        XCTAssertNil(SplitCalculator.inheritedFingerprint(
            original: "  \u{200B} ", pieceIndex: 0))
        XCTAssertNil(SplitCalculator.inheritedFingerprint(
            original: "", pieceIndex: 0))
        // padded 真 hash 繼承清洗版，exact 去重對得返。
        XCTAssertEqual(SplitCalculator.inheritedFingerprint(
            original: "  abc123 \n", pieceIndex: 0), "abc123")
        // 第二件永遠唔繼承。
        XCTAssertNil(SplitCalculator.inheritedFingerprint(
            original: "abc123", pieceIndex: 1))
    }

    // MARK: - 單帳本備份空宣告

    @MainActor
    func testSingleLedgerBackupEmptyDeclaredLedgersImportsNone()
        throws {
        let context = try makeContext()
        // 手改／偽造單帳本檔：exportScope 話單帳本，但
        // ledgers 係空——以前跳過篩選成份照入，而家全部略過。
        let json = """
        {"version": 4, "exportScope": "currentLedger",
         "transactions": [
          {"createdAt": "2026-12-01T04:00:00Z",
           "amountMinor": 12800, "currencyCode": "HKD",
           "directionRaw": "expense", "merchant": "惠康",
           "categoryRaw": "超市", "fingerprint": "r147-scope-1",
           "needsReview": false, "sourceRaw": "manual",
           "statusRaw": "confirmed", "accountName": "現金",
           "note": "", "ledgerName": "家庭",
           "customCategoryName": "", "splitInfo": "",
           "cashbackMinor": 0, "isTrashed": false}],
         "openingBalances": {}, "customCategories": [],
         "recurringRules": [], "cardRules": [],
         "savingsGoals": [], "ledgers": []}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        let all = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.count, 0)
    }

    // MARK: - 空指紋備份衍生身份

    @MainActor
    func testEmptyFingerprintBackupTwinsDoNotDuplicateOnReimport()
        throws {
        let context = try makeContext()
        // 兩筆一模一樣、指紋空白（帶標籤）：第一次還原入
        // 兩筆孖生筆，第二次還原同一份檔唔再加，標籤掛得返。
        let item = """
          {"createdAt": "2026-12-01T04:00:00Z",
           "amountMinor": 6800, "currencyCode": "HKD",
           "directionRaw": "expense", "merchant": "麥當勞",
           "categoryRaw": "餐飲", "fingerprint": "  ",
           "needsReview": false, "sourceRaw": "manual",
           "statusRaw": "confirmed", "accountName": "現金",
           "note": "", "ledgerName": "個人",
           "customCategoryName": "", "splitInfo": "",
           "cashbackMinor": 0, "isTrashed": false,
           "tags": "[\\"午餐\\"]"}
        """
        let json = """
        {"version": 4,
         "transactions": [\(item), \(item)],
         "openingBalances": {}, "customCategories": [],
         "recurringRules": [], "cardRules": [],
         "savingsGoals": [], "ledgers": ["個人"]}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        var all = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.count, 2)
        XCTAssertTrue(all.allSatisfy {
            $0.fingerprint.hasPrefix("backup-derived-")
        })
        XCTAssertEqual(TagStore.tags(for: all[0]), ["午餐"])

        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.count, 2, "同一份備份再還原唔可以 2→4")
    }

    // MARK: - CSV BOM／NBSP 引號欄

    func testChingCSVQuotedHeaderAfterBOMAndNBSP() {
        let header = "\u{00A0}\"Date\",\u{FEFF}\"Type\",\"Amount\","
            + "\"Currency\",\"Amount (HKD)\",\"Category\","
            + "\"Account\",\"To account\",\"To amount\","
            + "\"To currency\",\"Note\",\"Sub-category\","
            + "\"Tags\",\"Description\""
        let row = "2026-12-01,expense,10,HKD,10,餐飲,現金,,,,,,麥當勞"
        let parsed = ChingCSVImporter.parseDetailed(
            text: header + "\n" + row)
        XCTAssertEqual(parsed.rows.count, 1)
        XCTAssertEqual(parsed.rows.first?.merchant, "麥當勞")
    }

    // MARK: - CSV 引號備註換行指紋

    func testChingCSVNoteNewlineFingerprintStable() {
        let header = "Date,Type,Amount,Currency,Amount (HKD),"
            + "Category,Account,To account,To amount,"
            + "To currency,Note,Sub-category,Tags,Description"
        func text(note: String) -> String {
            header + "\n2026-12-01,expense,10,HKD,10,餐飲,現金,,,,\""
                + note + "\",,,麥當勞"
        }
        let lf = ChingCSVImporter.parseDetailed(
            text: text(note: "line1\nline2"))
        let crlf = ChingCSVImporter.parseDetailed(
            text: text(note: "line1\r\nline2"))
        XCTAssertEqual(lf.rows.count, 1)
        XCTAssertEqual(crlf.rows.count, 1)
        XCTAssertEqual(lf.rows.first?.fingerprint,
                       crlf.rows.first?.fingerprint)
    }

    // MARK: - 月結單方向欄轉入／轉出

    @MainActor
    func testStatementDirectionTransferWordsChinese() throws {
        let context = try makeContext()
        let csv = """
        Date,Description,Amount,Direction
        2026-12-01,戶口調撥甲,100.00,轉入
        2026-12-02,戶口調撥乙,200.00,轉出
        """
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let all = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.count, 2)
        XCTAssertTrue(all.allSatisfy { $0.direction == .transfer },
                      "轉入／轉出要入做轉賬，唔係收入／支出")
    }

    // MARK: - Widget 簽名包最近支出

    func testWidgetSignatureTracksRecentExpenseMerchant() {
        let now = Date()
        func makeTransactions(merchant: String)
            -> [LedgerTransaction] {
            // 最近支出唔喺 recentItems 頭 3 筆（頭 3 筆係
            // 較新收入）：改商戶名以前簽名唔變、快照唔刷新。
            let expense = txn(
                now.addingTimeInterval(-4 * 3600),
                merchant: merchant, amountMinor: 6800,
                direction: .expense, status: .confirmed,
                fingerprint: "r147-widget-expense")
            let incomes = (1...3).map { offset in
                txn(now.addingTimeInterval(
                        -Double(offset) * 3600),
                    merchant: "收入\(offset)", amountMinor: 1000,
                    direction: .income, status: .confirmed,
                    fingerprint: "r147-widget-income-\(offset)")
            }
            return [expense] + incomes
        }
        let before = WidgetSnapshot.signature(
            transactions: makeTransactions(merchant: "麥當勞"),
            hideBalances: false, displayCurrency: "HKD",
            currentLedger: "個人", appLanguage: "zh-Hant")
        let after = WidgetSnapshot.signature(
            transactions: makeTransactions(merchant: "肯德基"),
            hideBalances: false, displayCurrency: "HKD",
            currentLedger: "個人", appLanguage: "zh-Hant")
        XCTAssertNotEqual(before, after)
    }
}
