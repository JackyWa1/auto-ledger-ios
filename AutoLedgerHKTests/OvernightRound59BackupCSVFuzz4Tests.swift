import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round59（2026-12-15）backup／CSV fuzz 4：
/// - NBSP 金額「128.50 NBSP DR」月結單成行跳過、
///   「HK$ NBSP 128」Ching 成行跳過。
/// - Ching header 全形／Amount(HKD) 冇空格認唔到，
///   成份檔跌去月結單匯入；貨幣欄冇長度上限。
/// - 月結單「Debit Card」／「Credit Limit」欄搶咗
///   Debit/Credit 金額位，卡尾號／信貸額當金額入帳。
/// - CSV 匯出欄內 VT／U+2028 冇加引號，試算表切行。
/// - UTF-32 CSV 俾 UTF-16 分支解做夾 NUL 亂碼。
/// - 備份 BOM／UTF-16 另存還原唔到；exportedAt／
///   可選設定一欄寫錯成份拒絕；金額 12800.0 拒絕。
/// - 規則／卡／目標數值冇消毒（goal remainingMinor
///   overflow crash）；設定字串冇長度上限；Ching
///   金額去到 Int.max、月結單負回贈入庫。
final class OvernightRound59BackupCSVFuzz4Tests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "trustedMerchants", "monthlyBudgetHKD",
        "exchangeRates", "customCategories", "recurringRules",
        "cardRules", "savingsGoals", "openingBalances",
        "ledgerNames", "currentLedger", "customAccounts",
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

    // MARK: - NBSP 金額

    @MainActor
    func testNBSPAmounts() throws {
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "HK$\u{00A0}128", currencyCode: "HKD"),
            12800, "HK$ NBSP 128 唔好成行跳過")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "1\u{202F}234,50", currencyCode: "EUR"),
            123450, "窄空格千分位照舊")
        let context = try makeContext()
        let text = "Date,Description,Amount\n"
            + "2026-12-02,惠康,128.50\u{00A0}DR\n"
            + "2026-12-03,薪金,500.00\u{202F}CR\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2, "NBSP DR/CR 兩行都要入到")
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 12850 && $0.direction == .expense
        }, "DR 係支出")
        XCTAssertTrue(rows.contains {
            $0.amountMinor == 50000 && $0.direction == .income
        }, "CR 係收入")
    }

    // MARK: - Ching header／貨幣

    func testChingHeaderVariantsAndCurrencyCap() {
        let variants = [
            "Date,Type,Amount,Currency,Amount(HKD),"
                + "Category,Account,To account,Note,Description",
            "Ｄａｔｅ,Ｔｙｐｅ,Ａｍｏｕｎｔ,Ｃｕｒｒｅｎｃｙ,"
                + "Ａｍｏｕｎｔ （ＨＫＤ）,Ｃａｔｅｇｏｒｙ,"
                + "Ａｃｃｏｕｎｔ,To account,Note,Description",
            "Date,Type,Amount,Currency,Amount  (HKD),"
                + "Category,Account,To account,Note,Description"
        ]
        for header in variants {
            let text = header
                + "\n2026-12-02,expense,10.00,HKD,10.00,"
                + "餐飲,信用卡,,,惠康\n"
            XCTAssertTrue(ChingCSVImporter.isChingCSV(text: text),
                          "header 變體要認到：\(header)")
            XCTAssertEqual(
                ChingCSVImporter.parse(text: text).count, 1,
                "header 變體要 parse 到")
        }
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(
                String(repeating: "X", count: 100)).count,
            16, "貨幣欄封頂，同備份還原一致")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode(" ｈｋｄ "),
            "HKD", "全形貨幣代碼要認到")
        XCTAssertEqual(
            ChingCSVImporter.normalizedCurrencyCode("XXX"), "XXX",
            "未知三字母代碼照保留")
    }

    // MARK: - 月結單 header 守衛

    @MainActor
    func testStatementDebitCardAndCreditLimitHeaders() throws {
        let context = try makeContext()
        let text = "Date,Description,Debit Card,Amount\n"
            + "2026-12-02,惠康,1234,-128.00\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amountMinor, 12800,
                       "Debit Card 係卡欄，唔好將卡尾號當借方金額")
        XCTAssertEqual(rows.first?.direction, .expense)

        let context2 = try makeContext()
        let text2 = "Date,Description,Credit Limit,Amount\n"
            + "2026-12-02,惠康,50000,-128.00\n"
        _ = StatementImporter.importCSV(
            text: text2, context: context2, ledgerName: "個人")
        rows = try context2.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amountMinor, 12800,
                       "Credit Limit 唔係貸方金額")
        XCTAssertEqual(rows.first?.direction, .expense)
    }

    // MARK: - 匯出控制字元／UTF-32

    func testExportEscapeControlAndLineSeparators() {
        for merchant in ["惠康\u{000B}超市", "惠康\u{2028}超市",
                         "惠康\u{0085}超市", "惠康\u{0001}超市"] {
            let escaped = CSVExporter.escape(merchant)
            XCTAssertTrue(escaped.hasPrefix("\"")
                            && escaped.hasSuffix("\""),
                          "控制／行分隔字元欄要加引號：\(merchant)")
        }
        XCTAssertEqual(CSVExporter.escape("惠康超市"), "惠康超市",
                       "普通商戶唔加引號")
    }

    func testDecodeTextUTF32() {
        let csv = "Date,Amount\n2026-12-01,128"
        for encoding in [String.Encoding.utf32, .utf32BigEndian] {
            let data = csv.data(using: encoding)
            XCTAssertNotNil(data)
            XCTAssertEqual(
                data.flatMap { StatementImporter.decodeText(data: $0) },
                csv, "UTF-32 唔好俾 UTF-16 分支解做亂碼")
        }
    }

    // MARK: - 備份解碼容錯

    func testBackupBOMUTF16AndLossyOptionalFields() {
        let json = #"{"version":4,"transactions":[]}"#
        XCTAssertNotNil(BackupHelper.decodeBackupFile(
            data: Data([0xEF, 0xBB, 0xBF]) + Data(json.utf8)),
            "UTF-8 BOM 備份照還原到")
        XCTAssertNotNil(json.data(using: .utf16).flatMap {
            BackupHelper.decodeBackupFile(data: $0)
        }, "UTF-16 另存備份照還原到")

        let lossy = #"""
        {"version":4,"exportedAt":"garbage",
         "monthlyBudgetHKD":"1000","trustedMerchants":"oops",
         "transactions":[
           {"createdAt":"2026-12-01T00:00:00Z",
            "amountMinor":12800.0,"cashbackMinor":100.0,
            "merchant":"惠康","fingerprint":"r59-lossy"}]}
        """#
        let backup = BackupHelper.decodeBackupFile(
            data: Data(lossy.utf8))
        XCTAssertEqual(backup?.transactions.count, 1,
                       "可選欄寫錯唔好成份拒絕")
        XCTAssertEqual(backup?.transactions.first?.amountMinor, 12800,
                       "整數值 Double 金額照收")
        XCTAssertNil(backup?.monthlyBudgetHKD,
                     "寫錯型別嘅可選欄當冇，保留現有值")
        XCTAssertNil(backup?.trustedMerchants)

        let fractional = #"""
        {"version":4,"transactions":[
          {"createdAt":"2026-12-01T00:00:00Z",
           "amountMinor":12800.5,"fingerprint":"r59-frac"}]}
        """#
        XCTAssertNil(BackupHelper.decodeBackupFile(
            data: Data(fractional.utf8)),
            "非整數 minor 金額照舊拒絕，唔估數")
    }

    // MARK: - 規則／卡／目標消毒

    func testRuleCardGoalSanitizers() {
        var rule = RecurringRule(
            merchant: String(repeating: "商", count: 600),
            amountMinor: Int.max)
        rule.dayOfMonth = 99
        rule.anchorDay = 0
        let rules = BackupHelper.normalizedRecurringRules([rule])
        XCTAssertEqual(rules.first?.amountMinor,
                       FeatureStore.maxConvertedMinor)
        XCTAssertEqual(rules.first?.dayOfMonth, 31)
        XCTAssertEqual(rules.first?.anchorDay, 1)
        XCTAssertEqual(rules.first?.merchant.count, 500)

        var card = CardRule(name: String(repeating: "卡", count: 300))
        card.statementDay = 99
        card.dueDay = 0
        card.cashbackPercent = 1e308
        let cards = BackupHelper.normalizedCardRules([card])
        XCTAssertEqual(cards.first?.statementDay, 31)
        XCTAssertEqual(cards.first?.dueDay, 1)
        XCTAssertEqual(cards.first?.cashbackPercent, 100)
        XCTAssertEqual(cards.first?.name.count, 200)

        var goal = SavingsGoal(name: "目標", targetMinor: Int.max)
        goal.savedMinor = Int.min
        XCTAssertEqual(goal.remainingMinor, Int.max,
                       "remainingMinor 唔可以 overflow crash")
        let goals = BackupHelper.normalizedSavingsGoals([goal])
        XCTAssertEqual(goals.first?.targetMinor,
                       FeatureStore.maxConvertedMinor)
        XCTAssertEqual(goals.first?.savedMinor, 0)

        let categories = BackupHelper.normalizedCustomCategories([
            CustomCategory(
                name: "貓咪",
                icon: String(repeating: "🐱", count: 100),
                colorHex: String(repeating: "#", count: 100))
        ])
        XCTAssertEqual(categories.first?.icon.count, 16)
        XCTAssertEqual(categories.first?.colorHex.count, 32)
    }

    // MARK: - 設定長度／數值上限

    func testBackupSettingsLengthAndNumericCaps() {
        UserDefaults.standard.set(
            5000.0, forKey: "monthlyBudgetHKD")
        var backup = LedgerBackupFile(
            transactions: [], openingBalances: [:],
            customCategories: [], recurringRules: [], cardRules: [],
            savingsGoals: [], ledgers: [])
        backup.trustedMerchants = [
            String(repeating: "商", count: 1000)]
        backup.monthlyBudgetHKD = 1e308
        backup.exchangeRates = ["USD": 1e308, "JPY": 0.052]
        BackupHelper.applyRestoredSettings(backup, mode: .overwrite)
        XCTAssertEqual(FeatureStore.trustedMerchants.first?.count, 500,
                       "信任商戶每項封頂，唔淨係封數量")
        XCTAssertEqual(
            UserDefaults.standard.double(forKey: "monthlyBudgetHKD"),
            5000, "異常大預算唔套用，保留現有值")
        let stored = FeatureStore.load(
            [String: Double].self, key: "exchangeRates")
        XCTAssertNil(stored?["USD"], "異常匯率丟棄")
        XCTAssertEqual(stored?["JPY"], 0.052, "正常匯率照套用")
    }

    // MARK: - 金額封頂／負回贈

    @MainActor
    func testImportAmountCapAndNegativeCashback() throws {
        XCTAssertNil(
            ChingCSVImporter.minorUnits(
                "9999999999999999.99", currencyCode: "HKD"),
            "Ching 金額上限同備份／換算封頂一致")
        XCTAssertEqual(
            ChingCSVImporter.minorUnits(
                "1000000000000.00", currencyCode: "HKD"),
            FeatureStore.maxConvertedMinor, "封頂值本身照入")

        let context = try makeContext()
        let text = "日期,方向,金額,貨幣,商戶,回贈\n"
            + "2026-12-02,支出,128.00,HKD,惠康,-5.00\n"
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.cashbackMinor, 0,
                       "負回贈夾做 0，同備份還原一致")
    }
}
