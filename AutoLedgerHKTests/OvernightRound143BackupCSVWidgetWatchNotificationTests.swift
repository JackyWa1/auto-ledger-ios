import XCTest
@testable import AutoLedgerHK

/// Round143 backup／CSV／widget／watch／notification fuzz：
/// - 備份 preferences 逐欄 lossy（一欄垃圾唔再成嚿丟棄，
///   hideBalances 解唔到 fail-closed、categoryBudgets
///   逐格丟壞值）；
/// - 備份匯出超過還原 48MB 上限改 compact，自己匯出
///   嘅備份還原得返；
/// - CSV 匯入行數封頂（月結單成份拒絕、Ching 超額
///   計 skipped 預覽報數）；
/// - 通知 epoch 身份負數唔再同正數碰撞；
/// - 預算提醒舊月份 marker 清理。
/// Widget sanitizedPending limit 早停同 Watch widget
/// placeholder 語言共用判斷冇共用 code，靠 code review
/// 同 CI 編譯 extension 驗證。
final class OvernightRound143BackupCSVWidgetWatchNotificationTests:
    XCTestCase {

    // MARK: - Backup preferences 逐欄 lossy

    func testPreferencesPerFieldLossyDecode() throws {
        let json = """
        {"version":4,"transactions":[],"preferences":{
          "displayCurrency":"JPY",
          "hideBalances":"maybe",
          "featureBudgetEnabled":true,
          "notificationsEnabled":"maybe",
          "categoryBudgetsHKD":{"餐飲":"1000","交通":true,"購物":500}
        }}
        """
        let decoded = try XCTUnwrap(BackupHelper.decodeBackupFile(
            data: Data(json.utf8)))
        let preferences = try XCTUnwrap(decoded.preferences)
        XCTAssertEqual(preferences.displayCurrency, "JPY")
        // 有寫但解唔到：fail-closed 遮住，唔好還原完露金額。
        XCTAssertEqual(preferences.hideBalances, true)
        XCTAssertEqual(preferences.featureBudgetEnabled, true)
        // 壞欄當冇寫，還原唔掂現有值。
        XCTAssertNil(preferences.notificationsEnabled)
        // categoryBudgets 逐格丟壞值，好格保留。
        XCTAssertEqual(preferences.categoryBudgetsHKD,
                       ["餐飲": 1000, "購物": 500])
    }

    func testPreferencesHideBalancesVariants() throws {
        func hideBalances(_ fragment: String) throws -> Bool? {
            let json = """
            {"version":4,"transactions":[],"preferences":{\(fragment)}}
            """
            let decoded = try XCTUnwrap(
                BackupHelper.decodeBackupFile(data: Data(json.utf8)))
            return try XCTUnwrap(decoded.preferences).hideBalances
        }
        XCTAssertEqual(try hideBalances("\"hideBalances\":false"), false)
        XCTAssertEqual(try hideBalances("\"hideBalances\":true"), true)
        XCTAssertNil(try hideBalances("\"hideBalances\":null"))
        XCTAssertNil(try hideBalances("\"displayCurrency\":\"HKD\""))
    }

    // MARK: - Backup 匯出 compact fallback

    func testEncodeBackupDataCompactFallback() throws {
        let backup = LedgerBackupFile(
            transactions: [], openingBalances: [:],
            customCategories: [], recurringRules: [],
            cardRules: [], savingsGoals: [], ledgers: ["個人"])
        let pretty = try XCTUnwrap(
            BackupHelper.encodeBackupData(backup))
        XCTAssertTrue(String(decoding: pretty, as: UTF8.self)
            .contains("\n"))
        // 上限細過 pretty 大小：改 compact，仍然解得返。
        let compact = try XCTUnwrap(
            BackupHelper.encodeBackupData(backup, maxBytes: 10))
        XCTAssertLessThan(compact.count, pretty.count)
        XCTAssertFalse(String(decoding: compact, as: UTF8.self)
            .contains("\n"))
        let decoded = try XCTUnwrap(
            BackupHelper.decodeBackupFile(data: compact))
        XCTAssertEqual(decoded.ledgers, ["個人"])
    }

    // MARK: - CSV 行數封頂

    func testChingParseRowCapCountsSkipped() {
        let header = "Date,Type,Amount,Currency,Amount (HKD),"
            + "Category,Account,To account,To amount,"
            + "To currency,Note,Sub-category,Tags,Description"
        let row = "2026-12-01,expense,10,HKD,10,餐飲,現金,,,,,,麥當勞"
        let text = ([header] + Array(repeating: row, count: 5))
            .joined(separator: "\n")
        let parsed = ChingCSVImporter.parseDetailed(
            text: text, maxRows: 3)
        XCTAssertEqual(parsed.rows.count, 3)
        XCTAssertEqual(parsed.skippedCount, 2)
    }

    // MARK: - Notification epoch 身份

    func testEpochIdentityNegativeNoCollision() {
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: 0.5)), "0-500")
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: -0.5)), "-1-500")
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: -1.5)), "-2-500")
        // 整秒／正數格式不變，舊 marker 照對得上。
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: -60)), "-60")
        XCTAssertEqual(
            NotificationHelper.epochIdentityComponent(
                Date(timeIntervalSince1970: 60.25)), "60-250")
    }

    // MARK: - Budget marker 清理

    func testStaleBudgetAlertKeys() {
        let keys = [
            "budgetAlerted-2026-11-abc-100000",
            "budgetAlerted-cat-2026-11-abc-def-50000",
            "budgetAlerted-2026-12-abc-100000",
            "budgetAlerted-cat-2026-12-abc-def-50000",
            "budgetAlerted-2027-01-abc-100000",
            "budgetAlerted-garbage",
            "monthlyNote-2026-11",
            "hideBalances"
        ]
        XCTAssertEqual(
            NotificationHelper.staleBudgetAlertKeys(
                keys, currentMonthKey: "2026-12"),
            ["budgetAlerted-2026-11-abc-100000",
             "budgetAlerted-cat-2026-11-abc-def-50000"])
    }
}
