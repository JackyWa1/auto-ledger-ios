import XCTest
import SwiftData
@testable import AutoLedgerHK

/// v4.1.157 area C audit（stats／budget／backup／CSV）：
/// - 分類佔比 Double 版絕對容差 1.0：細總額差一倍都當
///   對得上，最大餘數法出 51%（真佔比 50%）。
/// - 疊色段高 target * 段額溢出 inf，段高出 inf。
/// - 預測樣本平均加總溢出 inf 回 0；saturatingInt
///   ±inf 回 0，總額無啦啦變零。
/// - 逐帳本備份覆寫還原成份換走帳本清單，其他帳本
///   交易冇刪但變孤兒入唔返。
/// - 備份缺核心設定欄（舊版／手改）覆寫還原成份清走
///   期初結餘／自訂分類／規則／目標，同「冇欄保留
///   現有」語意不一致。
/// - 自己匯出 CSV 同一指紋行出現兩次，兩筆同身份
///   交易一齊入庫。
final class V4157AreaCStatsBudgetBackupCSVTests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

    private var savedOpeningBalances: [String: Int] = [:]
    private var savedCustomCategories: [CustomCategory] = []
    private var savedRecurringRules: [RecurringRule] = []
    private var savedCardRules: [CardRule] = []
    private var savedSavingsGoals: [SavingsGoal] = []
    private var savedLedgers: [String] = []
    private var savedCurrentLedger = "個人"

    override func setUp() {
        super.setUp()
        savedOpeningBalances = FeatureStore.openingBalances
        savedCustomCategories = FeatureStore.customCategories
        savedRecurringRules = FeatureStore.recurringRules
        savedCardRules = FeatureStore.cardRules
        savedSavingsGoals = FeatureStore.savingsGoals
        savedLedgers = FeatureStore.ledgers
        savedCurrentLedger = FeatureStore.currentLedger
    }

    override func tearDown() {
        FeatureStore.openingBalances = savedOpeningBalances
        FeatureStore.customCategories = savedCustomCategories
        FeatureStore.recurringRules = savedRecurringRules
        FeatureStore.cardRules = savedCardRules
        FeatureStore.savingsGoals = savedSavingsGoals
        FeatureStore.ledgers = savedLedgers
        FeatureStore.currentLedger = savedCurrentLedger
        retainedContexts.removeAll()
        retainedContainers.removeAll()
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

    // MARK: - 統計計算

    func testCategorySharePercentsSmallTotalsMismatch() {
        // 總和同 grand 差一倍：逐行夾 0...100，唔扮加埋 100。
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [1], grandDoubleTotal: 2),
            [50])
        XCTAssertEqual(
            LedgerStats.categorySharePercents(
                doubleTotals: [1, 1], grandDoubleTotal: 3),
            [33, 33])
        // 對得上照最大餘數法加埋 100。
        let thirds = LedgerStats.categorySharePercents(
            doubleTotals: [1, 1, 1], grandDoubleTotal: 3)
        XCTAssertEqual(thirds.reduce(0, +), 100)
    }

    func testSegmentHeightsHugeTotalsStayFinite() {
        let heights = StatsChartMath.segmentHeights(
            doubleSegmentTotals: [1e308, 1e308],
            barDoubleTotal: 1.7e308,
            barHeight: 150)
        XCTAssertTrue(heights.allSatisfy { $0.isFinite })
        XCTAssertEqual(heights.reduce(0, +), 150, accuracy: 0.001)
    }

    func testForecastAverageAndSaturatingOverflow() {
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [1e308, 1e308]),
            1e308)
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [1e308, 1e308]),
            Int.max)
        XCTAssertEqual(
            FeatureStore.saturatingInt(fromDouble: .infinity),
            Int.max)
        XCTAssertEqual(
            FeatureStore.saturatingInt(fromDouble: -.infinity),
            Int.min)
        XCTAssertEqual(
            FeatureStore.saturatingInt(fromDouble: .nan), 0)
    }

    // MARK: - 備份覆寫

    @MainActor
    func testOverwriteSingleLedgerBackupKeepsOtherLedgers()
        throws {
        let context = try makeContext()
        let family = LedgerTransaction(
            amountMinor: 5000, currencyCode: "HKD",
            direction: .expense, merchant: "超市",
            category: .supermarket, fingerprint: "area-c-family",
            source: .manual)
        family.ledgerName = "屋企"
        context.insert(family)
        try context.save()
        FeatureStore.ledgers = ["個人", "屋企", "生意"]
        FeatureStore.currentLedger = "屋企"

        // 逐帳本匯出嘅備份：得「個人」一個帳本。
        let json = """
        {"version":4,"ledgers":["個人"],"transactions":[
          {"createdAt":"2026-12-01T00:00:00Z","amountMinor":12800,
           "currencyCode":"HKD","directionRaw":"expense",
           "merchant":"茶餐廳","categoryRaw":"餐飲",
           "fingerprint":"area-c-personal","needsReview":false,
           "sourceRaw":"manual","statusRaw":"confirmed",
           "accountName":"現金","note":"","ledgerName":"個人"}]}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context,
            mode: .overwrite)
        // 屋企仲有交易，唔可以變孤兒；生意冇交易又唔喺
        // 備份，照覆寫清走。
        XCTAssertEqual(FeatureStore.ledgers, ["個人", "屋企"])
        XCTAssertEqual(FeatureStore.currentLedger, "屋企")
        XCTAssertEqual(
            try context.fetch(
                FetchDescriptor<LedgerTransaction>()).count, 2)
    }

    @MainActor
    func testOverwriteMissingCoreFieldsKeepsExisting() throws {
        FeatureStore.openingBalances = ["銀行": 100000]
        FeatureStore.customCategories = [
            CustomCategory(name: "寵物", icon: "🐾",
                           colorHex: "#748695")]
        FeatureStore.recurringRules = [
            RecurringRule(merchant: "Netflix", amountMinor: 7800)]
        FeatureStore.cardRules = [
            CardRule(name: "Mox信用卡", statementDay: 10,
                     dueDay: 21, cashbackPercent: 1,
                     last4: "1234")]
        FeatureStore.savingsGoals = [
            SavingsGoal(name: "旅行基金", targetMinor: 1000000,
                        savedMinor: 50000)]
        let context = try makeContext()

        // 舊版／手改備份冇核心設定欄：保留現有，唔清走。
        let missing = """
        {"version":4,"transactions":[],"ledgers":["個人"]}
        """
        _ = BackupHelper.restore(
            data: Data(missing.utf8), context: context,
            mode: .overwrite)
        XCTAssertEqual(FeatureStore.openingBalances,
                       ["銀行": 100000])
        XCTAssertEqual(FeatureStore.customCategories.count, 1)
        XCTAssertEqual(FeatureStore.recurringRules.count, 1)
        XCTAssertEqual(FeatureStore.cardRules.count, 1)
        XCTAssertEqual(FeatureStore.savingsGoals.count, 1)

        // 欄有出現兼真空：照覆寫清走。
        let explicitEmpty = """
        {"version":4,"transactions":[],"ledgers":["個人"],
         "openingBalances":{},"customCategories":[],
         "recurringRules":[],"cardRules":[],"savingsGoals":[]}
        """
        _ = BackupHelper.restore(
            data: Data(explicitEmpty.utf8), context: context,
            mode: .overwrite)
        XCTAssertTrue(FeatureStore.openingBalances.isEmpty)
        XCTAssertTrue(FeatureStore.customCategories.isEmpty)
        XCTAssertTrue(FeatureStore.recurringRules.isEmpty)
        XCTAssertTrue(FeatureStore.cardRules.isEmpty)
        XCTAssertTrue(FeatureStore.savingsGoals.isEmpty)
    }

    // MARK: - CSV 去重

    @MainActor
    func testCSVSameExportedFingerprintRowTwiceInsertsOnce()
        throws {
        let transaction = LedgerTransaction(
            amountMinor: 12800, currencyCode: "HKD",
            direction: .expense, merchant: "茶餐廳",
            category: .dining, fingerprint: "area-c-fp-1",
            source: .manual)
        let exported = CSVExporter.csvText(
            transactions: [transaction])
        let lines = exported.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        // 同一行複製多一次（兩份匯出黐埋／手滑複製）。
        let duplicated = exported + "\n" + lines[1]
        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: duplicated, context: context,
            ledgerName: "個人")
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.fingerprint, "area-c-fp-1")
    }

    @MainActor
    func testStatementIdenticalRowsStillInsertTwice() throws {
        // 月結單冇身份指紋：同日同額兩筆真交易照入兩筆。
        let text = "Date,Description,Amount\n"
            + "2026-12-01,茶餐廳,-128.00\n"
            + "2026-12-01,茶餐廳,-128.00\n"
        let context = try makeContext()
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        XCTAssertEqual(
            try context.fetch(
                FetchDescriptor<LedgerTransaction>()).count, 2)
    }
}
