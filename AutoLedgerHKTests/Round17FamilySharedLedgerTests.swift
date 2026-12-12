import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round17 家庭共享帳本（香港）：多帳本正規化／幽靈帳本、備份檔
/// 共享單調同步（確認／刪除／AA）、匯出只包目前帳本名、AA 人數
/// 上限同名單解析、家庭開支分類（買餸／家用／交租／利是…）。
/// 以前：帳本名帶空白變三個帳本、currentLedger 指向唔存在帳本
/// 全版空白、屋企人確認／刪除咗嘅交易合併唔生效、家庭 AA 一律
/// 餐飲＋現金、買餸家用全部跌做「其他」。
final class Round17FamilySharedLedgerTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "ledgerNames", "currentLedger",
        "openingBalances", "customCategories", "recurringRules",
        "cardRules", "savingsGoals", "customAccounts"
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
        UserDefaults.standard.set([String](), forKey: "customAccounts")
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
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        return context
    }

    private func txn(fingerprint: String, amountMinor: Int = 12800,
                     status: TransactionStatus = .confirmed,
                     ledgerName: String = "家庭") -> LedgerTransaction {
        let transaction = LedgerTransaction(
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: .expense, merchant: "惠康", category: .supermarket,
            fingerprint: fingerprint, source: .manual, status: status,
            accountName: "現金")
        transaction.ledgerName = ledgerName
        return transaction
    }

    // MARK: - 多帳本正規化／幽靈帳本

    func testLedgerNamesNormalizedAndDeduped() {
        UserDefaults.standard.set(
            [" 家庭 ", "家庭", "", "家庭\u{3000}", "個人", "\n旅行\n"],
            forKey: "ledgerNames")
        XCTAssertEqual(FeatureStore.ledgers, ["家庭", "個人", "旅行"])
        // 寫返 defaults，@AppStorage 直接讀嘅版面都見到正規化版本。
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "ledgerNames"),
                       ["家庭", "個人", "旅行"])
        XCTAssertEqual(FeatureStore.normalizedLedgers([]), ["個人"])
        XCTAssertEqual(FeatureStore.normalizedLedgers(["  ", ""]), ["個人"])
    }

    func testGhostCurrentLedgerFallsBackAndPersists() {
        UserDefaults.standard.set(["個人", "家庭"], forKey: "ledgerNames")
        UserDefaults.standard.set("生意", forKey: "currentLedger")
        XCTAssertEqual(FeatureStore.currentLedger, "個人")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "currentLedger"), "個人")
        // 帶空白嘅目前帳本 trim 返，唔當幽靈帳本切走。
        UserDefaults.standard.set(" 家庭 ", forKey: "currentLedger")
        XCTAssertEqual(FeatureStore.currentLedger, "家庭")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "currentLedger"), "家庭")
    }

    func testSettingCurrentLedgerAutoAddsToList() {
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = " 屋企 "
        XCTAssertEqual(FeatureStore.currentLedger, "屋企")
        XCTAssertEqual(FeatureStore.ledgers, ["個人", "屋企"])
        // 空白唔可以將目前帳本整唔見。
        FeatureStore.currentLedger = "   "
        XCTAssertEqual(FeatureStore.currentLedger, "屋企")
    }

    // MARK: - 共享備份單調同步

    @MainActor
    func testMergeSyncsConfirmTrashAndSplitWithoutDowngrading() throws {
        let context = try makeContext()
        let pending = txn(fingerprint: "sync-1", amountMinor: 23850, status: .pending)
        let duplicate = txn(fingerprint: "sync-2")
        let confirmed = txn(fingerprint: "sync-4")
        context.insert(pending)
        context.insert(duplicate)
        context.insert(confirmed)
        try context.save()

        // 屋企人部機：sync-1 已確認＋補咗 AA（金額改咗都唔覆寫，
        // 冇 updatedAt 唔做 last-write-wins）、sync-2 已刪、
        // sync-4 仲係待確認（舊版，唔可以降級已確認）、
        // sync-3 新交易帳本名帶空白。
        let json = """
        {"version": 4,
         "transactions": [
          {"createdAt": "2026-12-01T04:00:00Z", "amountMinor": 99999,
           "currencyCode": "HKD", "directionRaw": "expense", "merchant": "買餸",
           "categoryRaw": "超市", "fingerprint": "sync-1", "needsReview": false,
           "sourceRaw": "manual", "statusRaw": "confirmed", "accountName": "現金",
           "note": "", "ledgerName": "家庭", "customCategoryName": "",
           "splitInfo": "總額 HKD 477.00・2 人・阿媽 欠你 HKD 238.50",
           "cashbackMinor": 0, "isTrashed": false},
          {"createdAt": "2026-12-01T04:00:00Z", "amountMinor": 12800,
           "currencyCode": "HKD", "directionRaw": "expense", "merchant": "惠康",
           "categoryRaw": "超市", "fingerprint": "sync-2", "needsReview": false,
           "sourceRaw": "manual", "statusRaw": "confirmed", "accountName": "現金",
           "note": "", "ledgerName": "家庭", "customCategoryName": "",
           "splitInfo": "", "cashbackMinor": 0,
           "isTrashed": true, "trashedAt": "2026-12-02T04:00:00Z"},
          {"createdAt": "2026-12-01T04:00:00Z", "amountMinor": 12800,
           "currencyCode": "HKD", "directionRaw": "expense", "merchant": "惠康",
           "categoryRaw": "超市", "fingerprint": "sync-4", "needsReview": true,
           "sourceRaw": "manual", "statusRaw": "pending", "accountName": "現金",
           "note": "", "ledgerName": "家庭", "customCategoryName": "",
           "splitInfo": "", "cashbackMinor": 0, "isTrashed": false},
          {"createdAt": "2026-12-03T04:00:00Z", "amountMinor": 50000,
           "currencyCode": "HKD", "directionRaw": "expense", "merchant": "交租",
           "categoryRaw": "家居水電", "fingerprint": "sync-3", "needsReview": false,
           "sourceRaw": "manual", "statusRaw": "confirmed", "accountName": "銀行",
           "note": "", "ledgerName": " 家庭 ", "customCategoryName": "",
           "splitInfo": "", "cashbackMinor": 0, "isTrashed": false}],
         "openingBalances": {}, "customCategories": [], "recurringRules": [],
         "cardRules": [], "savingsGoals": [], "ledgers": ["家庭"]}
        """
        let message = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        XCTAssertTrue(message.contains("新增 1"), "實際：\(message)")
        XCTAssertTrue(message.contains("同步咗 2"), "實際：\(message)")

        let all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(all.count, 4)
        let byFingerprint = Dictionary(uniqueKeysWithValues: all.map { ($0.fingerprint, $0) })
        XCTAssertEqual(byFingerprint["sync-1"]?.status, .confirmed)
        XCTAssertEqual(byFingerprint["sync-1"]?.needsReview, false)
        XCTAssertEqual(byFingerprint["sync-1"]?.amountMinor, 23850)
        XCTAssertTrue(byFingerprint["sync-1"]?.splitInfo.contains("阿媽") ?? false)
        XCTAssertEqual(byFingerprint["sync-2"]?.isTrashed, true)
        XCTAssertNotNil(byFingerprint["sync-2"]?.trashedAt)
        // 舊備份唔可以將已確認降級返待確認。
        XCTAssertEqual(byFingerprint["sync-4"]?.status, .confirmed)
        // 帳本名 trim，唔變孤兒。
        XCTAssertEqual(byFingerprint["sync-3"]?.ledgerName, "家庭")
    }

    func testExportScopesLedgerNamesAndNormalizesTransactionLedger() throws {
        FeatureStore.ledgers = ["個人", "家庭", "生意"]
        let transaction = txn(fingerprint: "exp-1", ledgerName: " 家庭 ")
        let data = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [transaction], ledgerNames: ["家庭"]))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(LedgerBackupFile.self, from: data)
        // 傳家庭帳本俾屋企人，唔好洩漏其他帳本名。
        XCTAssertEqual(backup.ledgers, ["家庭"])
        XCTAssertEqual(backup.transactions.first?.ledgerName, "家庭")
        // 唔指定 ledgerNames 就係完整備份，全部帳本名照寫。
        let fullData = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [transaction]))
        let full = try decoder.decode(LedgerBackupFile.self, from: fullData)
        XCTAssertEqual(full.ledgers, ["個人", "家庭", "生意"])
    }

    // MARK: - AA

    func testAAPeopleCap() {
        XCTAssertNil(SplitCalculator.aaSplit(totalMinor: 10000, people: 201))
        XCTAssertNil(SplitCalculator.aaSplit(totalMinor: 10000, people: 999_999_999))
        let banquet = SplitCalculator.aaSplit(totalMinor: 120000, people: 200)
        XCTAssertEqual(banquet?.sharesMinor.count, 200)
        XCTAssertEqual(banquet?.sharesMinor.reduce(0, +), 120000)
        // 家庭四人夾交租 $12,000：每人 $3,000，合共欠 $9,000。
        let rent = SplitCalculator.aaSplit(totalMinor: 1_200_000, people: 4)
        XCTAssertEqual(rent?.sharesMinor, [300000, 300000, 300000, 300000])
        XCTAssertEqual(rent?.owedMinor, 900000)
    }

    func testParseSplitNamesHKSeparators() {
        XCTAssertEqual(
            SplitCalculator.parseSplitNames("阿媽、阿爸，阿妹;Mary Jane／阿哥"),
            ["阿媽", "阿爸", "阿妹", "Mary Jane", "阿哥"])
        XCTAssertEqual(SplitCalculator.parseSplitNames(" 阿媽 , , 阿爸 "),
                       ["阿媽", "阿爸"])
        XCTAssertEqual(SplitCalculator.parseSplitNames(""), [])
        XCTAssertEqual(SplitCalculator.parseSplitNames("、，;"), [])
    }

    // MARK: - 家庭開支分類

    private func parsedCategory(_ message: String,
                                file: StaticString = #filePath,
                                line: UInt = #line) -> ExpenseCategory {
        switch BankMessageParser.parse(message) {
        case .transaction(let transaction):
            XCTAssertEqual(transaction.direction, .expense, message, file: file, line: line)
            return transaction.category
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)", file: file, line: line)
            return .other
        }
    }

    func testFamilyExpenseCategories() {
        XCTAssertEqual(parsedCategory("信用卡簽賬 HKD 238.50，商戶：買餸"), .supermarket)
        XCTAssertEqual(parsedCategory("付款 HKD 5,000.00，商戶：家用"), .home)
        XCTAssertEqual(parsedCategory("付款 HKD 12,000.00，商戶：交租"), .home)
        XCTAssertEqual(parsedCategory("付款 HKD 18,500.00，商戶：供樓"), .home)
        XCTAssertEqual(parsedCategory("付款 HKD 850.00，商戶：水電煤"), .home)
        XCTAssertEqual(parsedCategory("付款 HKD 4,990.00，商戶：家傭"), .home)
        XCTAssertEqual(parsedCategory("付款 HKD 500.00，商戶：利是"), .social)
        XCTAssertEqual(parsedCategory("付款 HKD 1,000.00，商戶：人情"), .social)
        XCTAssertEqual(parsedCategory("付款 HKD 1,200.00，商戶：書簿"), .education)
        XCTAssertEqual(parsedCategory("付款 HKD 680.00，商戶：校車"), .education)
        // 「家用電器」係電器購物，唔可以俾「家用」搶走變家居。
        XCTAssertEqual(parsedCategory("信用卡簽賬 HKD 2,999.00，商戶：家用電器"), .shopping)
    }
}
