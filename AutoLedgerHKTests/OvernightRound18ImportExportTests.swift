import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round18（2026-12-15）import/export remaining audit：
/// - 引號入面首尾空白以前逐欄 trim 走，匯出特登加引號保住嘅
///   「 惠康 」再匯入靜靜雞變「惠康」（Part C C13 剩餘）。
/// - 商戶本身以「'=SUM」開頭，匯出冇再加引號，匯入剝引號
///   嗰陣連用戶原本個引號都剝走。
/// - Ching performImport 以前 save 之前就寫新分類／戶口，
///   save 失敗回 -1 但設定已經註冊咗（round10 剩餘）；
///   讀唔到現有交易當冇交易照入，去重失效成份重複。
/// - 備份還原清單原樣入庫：空白／padding／重複自訂分類
///   （round16 剩餘）、preset 別名自訂戶口、期初結餘別名
///   雙計、規則同 id 重複、非轉賬目的地舊值（round10 剩餘）。
/// - 備份日期小數秒成份解碼失敗；Ching 日期格式缺秒數／
///   dd-MM-yyyy／yyyy.MM.dd 變體；匯出預覽自訂分類塌做其他。
final class OvernightRound18ImportExportTests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "customAccounts", "customCategories",
        "recurringRules", "cardRules", "savingsGoals",
        "openingBalances", "ledgerNames", "currentLedger",
        "allTags", "transactionTags", "learnedMerchantMap",
        "cardAccountMap", "trustedMerchants", "exchangeRates",
        "subscriptionIgnoredKeys", "subscriptionHiddenReminderKeys",
        "subscriptionExpiryDates", "cardRemindDays",
        "cardRemindDaysList", "cardRepaymentPaidCycles",
        "recurringRuleFrequency", "monthlyBudgetHKD"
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

    // MARK: - CSV 引號空白 round-trip

    @MainActor
    func testExportRoundTripPreservesQuotedPaddingAndApostrophe() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        let date = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 2, hour: 12))!
        let padded = LedgerTransaction(
            createdAt: date, amountMinor: 12800, currencyCode: "HKD",
            direction: .expense, merchant: " 惠康 ",
            category: .other, fingerprint: "r18-pad-1", source: .manual,
            status: .confirmed, accountName: "現金",
            note: "\t買餸備註 ")
        padded.customCategoryName = " 貓咪 "
        // 非轉賬帶住舊目的地：匯出唔應該帶出去。
        padded.destinationAccount = "八達通"
        let apostrophe = LedgerTransaction(
            createdAt: date, amountMinor: 3800, currencyCode: "HKD",
            direction: .expense, merchant: "'=SUM(A1:A2)",
            category: .dining, fingerprint: "r18-pad-2", source: .manual,
            status: .confirmed, accountName: "現金")
        let spacedFormula = LedgerTransaction(
            createdAt: date, amountMinor: 1000, currencyCode: "HKD",
            direction: .expense, merchant: " '=SUM(A1)",
            category: .dining, fingerprint: "r18-pad-3", source: .manual,
            status: .confirmed, accountName: "現金")

        let csv = CSVExporter.csvText(
            transactions: [padded, apostrophe, spacedFormula])
        XCTAssertTrue(csv.contains("\" 惠康 \""),
                      "首尾空白要加引號保住：\(csv)")
        XCTAssertFalse(csv.contains("八達通"),
                       "非轉賬舊目的地唔好匯出：\(csv)")

        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: csv, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 3)
        let importedPadded = rows.first { $0.fingerprint == "r18-pad-1" }
        XCTAssertEqual(importedPadded?.merchant, " 惠康 ",
                       "引號入面空白係內容，唔可以 trim 走")
        XCTAssertEqual(importedPadded?.note, "\t買餸備註 ")
        XCTAssertEqual(importedPadded?.customCategoryName, "貓咪",
                       "自訂分類匯出正規化 trim")
        XCTAssertEqual(importedPadded?.destinationAccount, "")
        XCTAssertEqual(
            rows.first { $0.fingerprint == "r18-pad-2" }?.merchant,
            "'=SUM(A1:A2)",
            "用戶原本個引號唔可以俾防公式剝除食咗")
        XCTAssertEqual(
            rows.first { $0.fingerprint == "r18-pad-3" }?.merchant,
            " '=SUM(A1)")
    }

    func testEscapeApostropheFormulaAndTopItems() {
        XCTAssertEqual(CSVExporter.escape("'=SUM(A1)"), "''=SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("' =SUM(A1)"), "'' =SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("'普通商戶"), "'普通商戶")
        XCTAssertEqual(CSVExporter.escape("=SUM(A1)"), "'=SUM(A1)")

        let custom = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD",
            direction: .expense, merchant: "寵物店",
            category: .other, fingerprint: "r18-top-1", source: .manual,
            accountName: " Mox ")
        custom.customCategoryName = " 貓咪 "
        let blank = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD",
            direction: .expense, merchant: "雜項",
            category: .other, fingerprint: "r18-top-2", source: .manual,
            accountName: "  ")
        let dining = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD",
            direction: .expense, merchant: "茶餐廳",
            category: .dining, fingerprint: "r18-top-3", source: .manual,
            accountName: "Mox")
        let tops = CSVExporter.topCategories([custom, blank, dining])
        XCTAssertEqual(tops.map { $0.name }, ["其他", "貓咪", "餐飲"],
                       "自訂分類唔好塌做其他；同數按名排序")
        let accounts = CSVExporter.topAccounts([custom, blank, dining])
        XCTAssertEqual(accounts.first?.name, "Mox")
        XCTAssertEqual(accounts.first?.count, 2)
        XCTAssertEqual(accounts.last?.name, "現金",
                       "空白戶口預覽唔好出空白行")
    }

    @MainActor
    func testStatementTabBeforeQuotedMultilineMerchant() throws {
        // tab 之後嘅引號係欄首引號，引號入面換行唔切開。
        let context = try makeContext()
        let text = "Date,Description,Amount\n"
            + "2026-12-02,\t\"惠康\n第二行\",-128.00\n"
            + "2026-12-03,百佳,-86.50\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.contains { $0.merchant == "惠康\n第二行" },
                      "實際：\(rows.map { $0.merchant })")
    }

    // MARK: - Ching padding / 日期 / performImport

    func testChingQuotedPaddingAndDateVariants() {
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        02/12/2026 10:00:30,expense,38.00,HKD,38.00,餐飲,信用卡,," 備註 "," 咖啡 "
        03-12-2026 11:00,expense,128.00,HKD,128.00,超市,信用卡,,,惠康
        2026.12.04,expense,86.50,HKD,86.50,超市,信用卡,,,百佳
        2026-12-05T12:00:00.500,expense,12.50,HKD,12.50,交通,八達通,,,港鐵
        2026.02.31,expense,10.00,HKD,10.00,超市,信用卡,,,壞日期
        """
        let parsed = ChingCSVImporter.parseDetailed(text: text)
        XCTAssertEqual(parsed.rows.count, 4,
                       "dd/MM 秒數／dd-MM-yyyy／yyyy.MM.dd／ISO 小數秒都要入到")
        XCTAssertEqual(parsed.skippedCount, 1,
                       "2026.02.31 唔可以靜靜雞變 3 月入帳")
        XCTAssertEqual(parsed.rows.first?.merchant, " 咖啡 ")
        XCTAssertEqual(parsed.rows.first?.note, " 備註 ")

        // 指紋用 trim 版：padding 唔同嘅同一行去重身份一致，
        // 舊版（trim 入庫）匯入過嘅再入唔會重複。
        let unpadded = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        02/12/2026 10:00:30,expense,38.00,HKD,38.00,餐飲,信用卡,,備註,咖啡
        """
        XCTAssertEqual(
            ChingCSVImporter.parse(text: unpadded).first?.fingerprint,
            parsed.rows.first?.fingerprint)
    }

    @MainActor
    func testChingPerformImportRegistersSettingsAfterSave() throws {
        FeatureStore.customCategories = []
        UserDefaults.standard.set([String](), forKey: "customAccounts")
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-12-02 09:00,expense,38.00,HKD,38.00,貓咪開支,新錢包,,,貓糧
        """
        let rows = ChingCSVImporter.parse(text: text)
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: Set(
                ExpenseCategory.allCases.map { $0.rawValue }),
            existingFingerprintCounts: [:])
        XCTAssertEqual(preview.newAccounts, ["新錢包"])
        let context = try makeContext()
        let inserted = ChingCSVImporter.performImport(
            preview: preview,
            choices: ["貓咪開支": .addNew],
            context: context, ledgerName: " 個人 ")
        XCTAssertEqual(inserted, 1)
        let stored = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(stored.first?.customCategoryName, "貓咪開支",
                       "設定延後寫入唔可以影響 addNew 分類解析")
        XCTAssertEqual(stored.first?.ledgerName, "個人",
                       "帳本名正規化，唔好製造 padding 孤兒帳本")
        XCTAssertTrue(FeatureStore.customCategories.contains {
            $0.name == "貓咪開支"
        })
        XCTAssertEqual(
            UserDefaults.standard.stringArray(forKey: "customAccounts"),
            ["新錢包"])
    }

    // MARK: - 備份消毒

    func testBackupSanitizers() {
        let categories = BackupHelper.normalizedCustomCategories([
            CustomCategory(name: " 貓咪 ", icon: " 🐱 ", colorHex: " #123456 "),
            CustomCategory(name: "貓咪", icon: "🐶", colorHex: "#000000"),
            CustomCategory(name: "   ", icon: "", colorHex: ""),
            CustomCategory(name: "旅行", icon: " ", colorHex: "")
        ])
        XCTAssertEqual(categories.map { $0.name }, ["貓咪", "旅行"])
        XCTAssertEqual(categories.first?.icon, "🐱")
        XCTAssertEqual(categories.last?.icon, "🐾")
        XCTAssertEqual(categories.last?.colorHex, "#748695")

        let accounts = BackupHelper.normalizedCustomAccounts(
            [" Mox ", "mox", "Cash", "現金", "  ", "新錢包"])
        XCTAssertEqual(accounts, ["Mox", "新錢包"],
                       "preset 別名同大小寫重複唔入自訂戶口")

        let balances = BackupHelper.normalizedOpeningBalances([
            "Cash": 10000, "現金": 20000, " Mox ": 5000,
            "  ": 999, "銀行": Int.max
        ])
        XCTAssertEqual(balances.count, 3)
        XCTAssertEqual(balances["Mox"], 5000)
        XCTAssertEqual(balances["銀行"], FeatureStore.maxConvertedMinor)
        XCTAssertTrue(balances["現金"] == 10000
                      || balances["現金"] == 20000,
                      "別名只留一個，唔雙計")

        var rules = [
            RecurringRule(id: "r1", merchant: "Netflix", amountMinor: 100),
            RecurringRule(id: "r1", merchant: "Netflix 重複",
                          amountMinor: 100),
            RecurringRule(id: " ", merchant: "Spotify", amountMinor: 50),
            RecurringRule(id: "", merchant: "Disney", amountMinor: 50)
        ]
        rules = BackupHelper.normalizedRuleList(rules, id: \.id) {
            $0.id = $1
        }
        XCTAssertEqual(rules.count, 3,
                       "同 id 去重；空白 id 各自俾新 id 唔塌埋")
        XCTAssertEqual(Set(rules.map { $0.id }).count, 3)

        XCTAssertEqual(
            BackupHelper.restoredDestinationAccount(
                direction: .expense, raw: "八達通"), "")
        XCTAssertEqual(
            BackupHelper.restoredDestinationAccount(
                direction: .transfer, raw: " 八達通 "), "八達通")
    }

    @MainActor
    func testBackupRestoreOverwriteSanitizesAndFractionalDates() throws {
        let json = """
        {
          "version": 4,
          "exportedAt": "2026-12-14T12:00:00.500Z",
          "transactions": [
            {"createdAt": "2026-12-02T04:00:00.250Z",
             "amountMinor": 12800, "directionRaw": "expense",
             "merchant": "惠康", "fingerprint": "r18-bk-1",
             "destinationAccount": "八達通",
             "customCategoryName": " 貓咪 "},
            {"createdAt": "2026-12-03T04:00:00Z",
             "amountMinor": 10000, "directionRaw": "transfer",
             "merchant": "增值", "fingerprint": "r18-bk-2",
             "destinationAccount": " 八達通 "}
          ],
          "openingBalances": {"Cash": 10000, "現金": 20000},
          "customCategories": [
            {"name": " 貓咪 ", "icon": "🐱", "colorHex": "#123456"},
            {"name": "貓咪", "icon": "🐶", "colorHex": "#000000"},
            {"name": "  ", "icon": "", "colorHex": ""}
          ],
          "recurringRules": [
            {"id": "r1", "merchant": "Netflix", "amountMinor": 100},
            {"id": "r1", "merchant": "Netflix", "amountMinor": 100}
          ],
          "cardRules": [],
          "savingsGoals": [],
          "ledgers": ["個人"],
          "customAccounts": ["Cash", " Mox ", "mox"]
        }
        """
        let context = try makeContext()
        let message = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .overwrite)
        XCTAssertTrue(message.contains("新增 2"), "實際：\(message)")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        let expense = rows.first { $0.fingerprint == "r18-bk-1" }
        XCTAssertEqual(expense?.destinationAccount, "",
                       "非轉賬目的地舊值還原要清走")
        XCTAssertEqual(expense?.customCategoryName, "貓咪")
        XCTAssertEqual(
            expense.map {
                Int(($0.createdAt.timeIntervalSince1970 * 1000).rounded()) % 1000
            }, 250, "小數秒日期要解到，唔好成份備份失敗")
        XCTAssertEqual(
            rows.first { $0.fingerprint == "r18-bk-2" }?
                .destinationAccount, "八達通")
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name },
                       ["貓咪"])
        XCTAssertEqual(
            UserDefaults.standard.stringArray(forKey: "customAccounts"),
            ["Mox"])
        XCTAssertEqual(FeatureStore.openingBalances.count, 1,
                       "期初結餘別名唔雙計")
        XCTAssertEqual(FeatureStore.recurringRules.count, 1,
                       "同 id 定期規則唔重複生交易")
    }

    @MainActor
    func testBackupRestoreMergeCleansExistingLists() throws {
        FeatureStore.customCategories = [
            CustomCategory(name: " 貓咪 ", icon: "🐱", colorHex: "#123456"),
            CustomCategory(name: "  ", icon: "", colorHex: "")
        ]
        UserDefaults.standard.set(["Cash", "Mox"], forKey: "customAccounts")
        let json = """
        {
          "version": 4,
          "exportedAt": "2026-12-14T12:00:00Z",
          "transactions": [],
          "openingBalances": {},
          "customCategories": [
            {"name": "貓咪", "icon": "🐶", "colorHex": "#000000"},
            {"name": "旅行", "icon": "✈️", "colorHex": "#111111"}
          ],
          "recurringRules": [], "cardRules": [], "savingsGoals": [],
          "ledgers": ["個人"],
          "customAccounts": ["mox", "新錢包"]
        }
        """
        let context = try makeContext()
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context, mode: .merge)
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name },
                       ["貓咪", "旅行"],
                       "合併現有優先＋清走空白／padding 重複")
        XCTAssertEqual(FeatureStore.customCategories.first?.icon, "🐱",
                       "現有分類圖示唔俾合併覆寫")
        XCTAssertEqual(
            UserDefaults.standard.stringArray(forKey: "customAccounts"),
            ["Mox", "新錢包"])
    }

    func testImportReadMessage() {
        XCTAssertTrue(
            UserFacingError.message(.importRead, code: "zh-Hant")
                .contains("冇匯入"))
        XCTAssertTrue(
            UserFacingError.message(.importRead, code: "en")
                .contains("nothing was imported"))
    }
}
