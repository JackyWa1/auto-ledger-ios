import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round23 匯出完整性審計：
/// - 備份 JSON 以前漏咗商戶學習規則、卡戶口對應、標籤（UI 標籤
///   存 TagStore sidecar，唔係交易 tags 欄）、月預算、每月備註、
///   信任商戶／門檻、自訂匯率、訂閱／還款提醒 sidecar、偏好設定，
///   換機還原全部唔見晒。
/// - CSV 以前冇自訂分類／轉入戶口／標籤／回贈／港幣金額欄，
///   「本月／最近30日」冇上限會混入未來交易，冇 BOM 令 Excel
///   開中文亂碼，跳脫擋唔到前置空白公式同淨 \r 欄。
/// 掂 UserDefaults 嘅一律 setUp 保存、tearDown 還原。
final class Round23ExportCompletenessTests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "customAccounts",
        "ledgerNames", "currentLedger", "openingBalances", "customCategories",
        "recurringRules", "cardRules", "savingsGoals",
        "learnedMerchantMap", "cardAccountMap", "allTags", "transactionTags",
        "monthlyBudgetHKD", "monthlyNote-2026-12", "monthlyNote-2026-11",
        "trustedMerchants", "autoConfirmThresholdHKD", "anomalyThresholdHKD",
        "exchangeRates", "subscriptionRadarIgnoredKeys",
        "subscriptionReminderHiddenKeys", "subscriptionRuleExpiryDates",
        "subscriptionReminderEnabled", "cardRepaymentRemindDays",
        "cardRepaymentPaidCycles", "recurringRuleFrequency",
        "dateFormat", "showTransactionTime", "appearance",
        "notificationsEnabled", "captureNotificationsEnabled",
        "overBudgetAlertsEnabled", "featureTagsEnabled", "featureNotesEnabled",
        "featureDailyNotesEnabled", "featureCalendarEnabled",
        "featureBudgetEnabled", "featureSubscriptionsEnabled",
        "aiAutoClassifyEnabled"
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
        FeatureStore.openingBalances = [:]
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.savingsGoals = []
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.set([String](), forKey: "customAccounts")
    }

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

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

    private func txn(fingerprint: String,
                     amountMinor: Int = 12800,
                     currencyCode: String = "HKD",
                     direction: TransactionDirection = .expense,
                     merchant: String = "惠康",
                     category: ExpenseCategory = .supermarket,
                     createdAt: Date = Date()) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: currencyCode, direction: direction,
            merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: "Mox")
    }

    // MARK: - 備份：新欄位 roundtrip（覆寫）

    @MainActor
    func testBackupRoundtripNewFieldsOverwrite() throws {
        let transaction = txn(fingerprint: "r23-1")
        // UI 標籤只存 sidecar，交易 tags 欄係空——以前匯出就係空。
        TagStore.setTags(["屋企", "糧油"], for: transaction)
        FeatureStore.learnedMap = ["惠康": "超市|Mox"]
        FeatureStore.cardAccountMap = ["1234": "Mox"]
        UserDefaults.standard.set(15000.0, forKey: "monthlyBudgetHKD")
        UserDefaults.standard.set("聖誕大餐", forKey: "monthlyNote-2026-12")
        FeatureStore.trustedMerchants = ["惠康"]
        FeatureStore.autoConfirmThresholdHKD = 50
        FeatureStore.anomalyThresholdHKD = 3000
        FeatureStore.exchangeRates = ["HKD": 1.0, "JPY": 0.05]
        SubscriptionRadarStore.ignoredKeys = ["netflix|7800"]
        SubscriptionRadarStore.hiddenReminderKeys = ["rule-1"]
        SubscriptionRadarStore.expiryMap = ["rule-1": 1798761600]
        CardRepaymentHelper.remindDaysByRuleID = ["card-1": 5]
        CardRepaymentHelper.paidCycleKeys = ["card-1|2026-12-21"]
        RecurringFrequencyStore.map = ["rule-1": "每兩個月"]
        FeatureStore.displayCurrency = "JPY"
        FeatureStore.hideBalances = true
        FeatureStore.dateFormat = "slash-ymd"
        FeatureStore.appearance = "light"
        FeatureStore.featureTagsEnabled = false

        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: [transaction]))
        let text = String(decoding: data, as: UTF8.self)
        for key in ["learnedMerchantMap", "cardAccountMap", "allTags",
                    "monthlyBudgetHKD", "monthlyNotes", "trustedMerchants",
                    "exchangeRates", "subscriptionExpiryDates",
                    "cardPaidCycles", "preferences"] {
            XCTAssertTrue(text.contains(key), "備份檔缺 \(key)")
        }
        XCTAssertTrue(text.contains("屋企"), "sidecar 標籤冇入備份")

        // 清走全部，再覆寫還原去新資料庫。
        TagStore.removeTags(for: transaction)
        TagStore.allTags = []
        FeatureStore.learnedMap = [:]
        FeatureStore.cardAccountMap = [:]
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
        UserDefaults.standard.removeObject(forKey: "monthlyNote-2026-12")
        UserDefaults.standard.set("舊備註", forKey: "monthlyNote-2026-11")
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 0
        FeatureStore.anomalyThresholdHKD = 5000
        FeatureStore.exchangeRates = ["HKD": 1.0]
        SubscriptionRadarStore.ignoredKeys = []
        SubscriptionRadarStore.hiddenReminderKeys = []
        SubscriptionRadarStore.expiryMap = [:]
        CardRepaymentHelper.remindDaysByRuleID = [:]
        CardRepaymentHelper.paidCycleKeys = []
        RecurringFrequencyStore.map = [:]
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.hideBalances = false
        FeatureStore.dateFormat = "default"
        FeatureStore.appearance = "dark"
        FeatureStore.featureTagsEnabled = true

        let context = try makeContext()
        _ = BackupHelper.restore(data: data, context: context, mode: .overwrite)

        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(TagStore.tags(for: restored[0]).sorted(),
                       ["屋企", "糧油"])
        XCTAssertTrue(TagStore.allTags.contains("屋企"))
        XCTAssertEqual(FeatureStore.learnedMap, ["惠康": "超市|Mox"])
        XCTAssertEqual(FeatureStore.cardAccountMap, ["1234": "Mox"])
        XCTAssertEqual(UserDefaults.standard.double(forKey: "monthlyBudgetHKD"),
                       15000)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "monthlyNote-2026-12"),
                       "聖誕大餐")
        // 覆寫：備份冇嘅月份備註要清走。
        XCTAssertNil(UserDefaults.standard.string(forKey: "monthlyNote-2026-11"))
        XCTAssertEqual(FeatureStore.trustedMerchants, ["惠康"])
        XCTAssertEqual(FeatureStore.autoConfirmThresholdHKD, 50)
        XCTAssertEqual(FeatureStore.anomalyThresholdHKD, 3000)
        XCTAssertEqual(FeatureStore.exchangeRates["JPY"], 0.05)
        XCTAssertEqual(SubscriptionRadarStore.ignoredKeys, ["netflix|7800"])
        XCTAssertEqual(SubscriptionRadarStore.hiddenReminderKeys, ["rule-1"])
        XCTAssertEqual(SubscriptionRadarStore.expiryMap["rule-1"], 1798761600)
        XCTAssertEqual(CardRepaymentHelper.remindDaysByRuleID["card-1"], 5)
        XCTAssertEqual(CardRepaymentHelper.paidCycleKeys, ["card-1|2026-12-21"])
        XCTAssertEqual(RecurringFrequencyStore.map["rule-1"], "每兩個月")
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
        XCTAssertEqual(FeatureStore.hideBalances, true)
        XCTAssertEqual(FeatureStore.dateFormat, "slash-ymd")
        XCTAssertEqual(FeatureStore.appearance, "light")
        XCTAssertEqual(FeatureStore.featureTagsEnabled, false)
    }

    // MARK: - 備份：合併唔覆寫

    @MainActor
    func testBackupMergeKeepsExistingSettingsAndPreferences() throws {
        let transaction = txn(fingerprint: "r23-merge")
        TagStore.setTags(["新標籤"], for: transaction)
        FeatureStore.learnedMap = ["惠康": "超市|Mox", "百佳": "超市|現金"]
        UserDefaults.standard.set(15000.0, forKey: "monthlyBudgetHKD")
        UserDefaults.standard.set("備份備註", forKey: "monthlyNote-2026-12")
        FeatureStore.trustedMerchants = ["惠康"]
        FeatureStore.displayCurrency = "JPY"
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: [transaction]))

        // 對方部機已有自己嘅設定。
        FeatureStore.learnedMap = ["惠康": "餐飲|銀行"]
        UserDefaults.standard.set(9000.0, forKey: "monthlyBudgetHKD")
        UserDefaults.standard.set("自己備註", forKey: "monthlyNote-2026-12")
        FeatureStore.trustedMerchants = ["百佳"]
        FeatureStore.displayCurrency = "HKD"
        TagStore.removeTags(for: transaction)

        let context = try makeContext()
        _ = BackupHelper.restore(data: data, context: context, mode: .merge)

        // 已有 key 唔覆寫，缺嘅補上；預算／備註／偏好保留自己嘅。
        XCTAssertEqual(FeatureStore.learnedMap["惠康"], "餐飲|銀行")
        XCTAssertEqual(FeatureStore.learnedMap["百佳"], "超市|現金")
        XCTAssertEqual(UserDefaults.standard.double(forKey: "monthlyBudgetHKD"),
                       9000)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "monthlyNote-2026-12"),
                       "自己備註")
        // union 次序：自己已有嘅排先，備份補入嘅排後（唔用
        // sorted()——中文排序「惠」<「百」，會同 union 次序倒轉）。
        XCTAssertEqual(FeatureStore.trustedMerchants, ["百佳", "惠康"])
        XCTAssertEqual(FeatureStore.displayCurrency, "HKD")
        // 交易標籤 union 入嚟。
        let restored = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(TagStore.tags(for: restored[0]), ["新標籤"])
    }

    // MARK: - 備份：舊格式冇新欄，覆寫唔清現有

    @MainActor
    func testBackupOldFormatKeepsNewSettingsOnOverwrite() throws {
        FeatureStore.learnedMap = ["惠康": "超市|Mox"]
        UserDefaults.standard.set(15000.0, forKey: "monthlyBudgetHKD")
        UserDefaults.standard.set("自己備註", forKey: "monthlyNote-2026-12")
        FeatureStore.displayCurrency = "JPY"
        let oldJSON = """
        {"version": 4, "transactions": [], "openingBalances": {},
         "customCategories": [], "recurringRules": [], "cardRules": [],
         "savingsGoals": [], "ledgers": ["個人"], "customAccounts": []}
        """
        let context = try makeContext()
        _ = BackupHelper.restore(
            data: Data(oldJSON.utf8), context: context, mode: .overwrite)
        XCTAssertEqual(FeatureStore.learnedMap, ["惠康": "超市|Mox"])
        XCTAssertEqual(UserDefaults.standard.double(forKey: "monthlyBudgetHKD"),
                       15000)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "monthlyNote-2026-12"),
                       "自己備註")
        XCTAssertEqual(FeatureStore.displayCurrency, "JPY")
    }

    func testMonthlyNoteKeyValidation() {
        XCTAssertTrue(BackupHelper.isValidMonthlyNoteKey("2026-12"))
        XCTAssertFalse(BackupHelper.isValidMonthlyNoteKey("2026-13"))
        XCTAssertFalse(BackupHelper.isValidMonthlyNoteKey("2026-1"))
        XCTAssertFalse(BackupHelper.isValidMonthlyNoteKey("appLanguage"))
        XCTAssertFalse(BackupHelper.isValidMonthlyNoteKey("2026-12-extra"))
    }

    // MARK: - CSV 欄位完整性

    func testCSVIncludesCustomCategoryDestinationTagsCashbackHKD() {
        let transfer = txn(fingerprint: "r23-csv-1", amountMinor: 10000,
                           direction: .transfer, merchant: "八達通",
                           category: .transport)
        transfer.destinationAccount = "八達通"
        let custom = txn(fingerprint: "r23-csv-2", amountMinor: 10000,
                         currencyCode: "JPY", merchant: "東京戲院",
                         category: .other)
        custom.customCategoryName = "旅行✈️"
        custom.cashbackMinor = 150
        custom.hkdMinor = 52300
        custom.sender = "Mox"
        custom.needsReview = true
        TagStore.setTags(["日本"], for: custom)

        let csv = CSVExporter.csvText(transactions: [transfer, custom])
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}"), "CSV 要有 BOM，Excel 先唔亂碼")
        let lines = csv.dropFirst().split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasSuffix(
            "自訂分類,轉入戶口,標籤,回贈,港幣金額,寄件人,需要核對,指紋,是否已刪除"))
        XCTAssertTrue(lines[1].contains("八達通"), "轉入戶口欄缺失")
        XCTAssertTrue(lines[2].contains("旅行✈️"), "自訂分類欄缺失")
        XCTAssertTrue(lines[2].contains("日本"), "標籤欄缺失")
        // JPY 回贈 minor = 円，唔可以除 100。
        XCTAssertTrue(lines[2].contains(",150.00,523.00,Mox,是"),
                      "回贈／港幣金額／寄件人／需要核對唔啱：\(lines[2])")
    }

    func testCSVEscapeFormulaAndCarriageReturn() {
        XCTAssertEqual(CSVExporter.escape("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("  =SUM(A1)"), "'  =SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("\t@cmd"), "'\t@cmd")
        XCTAssertEqual(CSVExporter.escape("a\rb"), "\"a\rb\"")
        XCTAssertEqual(CSVExporter.escape("惠康"), "惠康")
    }

    // MARK: - CSV 範圍邊界

    func testCSVRangeExcludesFutureTransactions() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(
                year: y, month: m, day: d, hour: 12))!
        }
        let now = date(2026, 12, 15)
        let thisMonthTxn = txn(fingerprint: "r23-r1", createdAt: date(2026, 12, 1))
        let nextMonthTxn = txn(fingerprint: "r23-r2", createdAt: date(2027, 1, 5))
        let tomorrowTxn = txn(fingerprint: "r23-r3", createdAt: date(2026, 12, 16))
        let oldTxn = txn(fingerprint: "r23-r4", createdAt: date(2026, 11, 1))
        let all = [thisMonthTxn, nextMonthTxn, tomorrowTxn, oldTxn]

        let month = CSVExporter.filtered(
            all, range: .thisMonth, now: now,
            customStart: now, customEnd: now, calendar: calendar)
        XCTAssertEqual(Set(month.map { $0.fingerprint }),
                       ["r23-r1", "r23-r3"],
                       "本月唔可以包下個月預先入嘅交易")

        let last30 = CSVExporter.filtered(
            all, range: .last30Days, now: now,
            customStart: now, customEnd: now, calendar: calendar)
        XCTAssertEqual(Set(last30.map { $0.fingerprint }),
                       ["r23-r1"],
                       "最近30日唔可以包聽日打後嘅交易")

        let custom = CSVExporter.filtered(
            all, range: .custom, now: now,
            customStart: date(2026, 12, 1), customEnd: date(2026, 12, 1),
            calendar: calendar)
        XCTAssertEqual(custom.map { $0.fingerprint }, ["r23-r1"],
                       "自訂範圍要包埋結束日當日")
    }
}
