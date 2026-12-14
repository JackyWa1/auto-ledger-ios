import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round93（2026-12-15）backup／CSV fuzz 7：
/// - 備份 ISO8601 溢出日期（2026-02-30T…Z）俾
///   ISO8601DateFormatter 靜靜雞滾去 3 月 2 號，24:00
///   變翌日、+08:60 照收；淨日期路徑一早拒絕。
/// - 方向 In／Out 同括號限定（收入（退款））三處認
///   唔到：備份 directionRaw「in」跌支出、Ching Type
///   計壞行、月結單 Direction「Out」金額正數變收入。
/// - 期初結餘合併直接迭代原始 dict，Cash＋現金邊個
///   贏隨機，同覆寫模式揀唔同值。
final class OvernightRound93BackupCSVFuzz7Tests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []

    override func tearDown() {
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

    private func backupData(
        date: String = "2026-12-01T00:00:00Z",
        direction: String = "expense",
        extra: String = ""
    ) -> Data {
        Data("""
        {"version":4,"transactions":[
          {"createdAt":"\(date)","amountMinor":12800,
           "currencyCode":"HKD","directionRaw":"\(direction)",
           "merchant":"茶餐廳","categoryRaw":"餐飲",
           "fingerprint":"r93-fp","needsReview":false,
           "sourceRaw":"manual","statusRaw":"confirmed",
           "accountName":"現金","note":"午餐",
           "ledgerName":"個人"}]\(extra)}
        """.utf8)
    }

    // MARK: - 備份 ISO 溢出日期

    func testBackupISOOverflowDatesRejected() {
        for bad in ["2026-02-30T00:00:00Z",
                    "2026-02-30T00:00:00.000Z",
                    "2026-02-30T00:00:00+08:00",
                    "2026-04-31T12:00:00Z",
                    "2026-02-29T00:00:00Z",
                    "2026-12-01T24:00:00Z",
                    "2026-12-01T00:00:00+24:00",
                    "2026-12-01T00:00:00+08:60",
                    "2026-02-30T00:00+08:00",
                    "2026-02-30"] {
            XCTAssertNil(
                BackupHelper.decodeBackupFile(
                    data: backupData(date: bad)),
                "溢出日期 \(bad) 唔好靜靜雞滾去第二日")
        }
        for good in ["2024-02-29T00:00:00Z",
                     "2026-12-01T00:00:00Z",
                     "2026-12-01T23:59:59+08:00",
                     "2026-01-31T00:00:00.500Z"] {
            XCTAssertNotNil(
                BackupHelper.decodeBackupFile(
                    data: backupData(date: good)),
                "真日期 \(good) 要照解到")
        }
    }

    // MARK: - 方向 In／Out＋括號限定

    @MainActor
    func testBackupDirectionInOut() throws {
        let incomeContext = try makeContext()
        _ = BackupHelper.restore(
            data: backupData(direction: "in"),
            context: incomeContext, mode: .merge)
        let incomeRows = try incomeContext.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(incomeRows.first?.direction, .income,
                       "directionRaw「in」唔好跌支出")

        let expenseContext = try makeContext()
        _ = BackupHelper.restore(
            data: backupData(direction: "out"),
            context: expenseContext, mode: .merge)
        let expenseRows = try expenseContext.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(expenseRows.first?.direction, .expense)

        XCTAssertEqual(
            RecurringRule.canonicalDirection("In"), .income)
        XCTAssertEqual(
            RecurringRule.canonicalDirection("Out"), .expense)
    }

    func testChingTypeInOutAndParenthetical() {
        func direction(_ type: String) -> TransactionDirection? {
            let text = "Date,Type,Amount,Amount (HKD),Currency,"
                + "Category,Account,To Account,Note,Description\n"
                + "2026-12-01,\(type),128,128,HKD,餐飲,現金,,x,店"
            return ChingCSVImporter.parseDetailed(text: text)
                .rows.first?.direction
        }
        XCTAssertEqual(direction("In"), .income)
        XCTAssertEqual(direction("Out"), .expense)
        XCTAssertEqual(direction("收入（退款）"), .income)
        XCTAssertEqual(direction("支出（退款）"), .expense)
        XCTAssertNil(direction("Sideways"),
                     "真未知 Type 照舊計壞行唔估")
    }

    @MainActor
    func testStatementDirectionInOut() throws {
        func direction(
            _ value: String
        ) throws -> TransactionDirection? {
            let context = try makeContext()
            _ = StatementImporter.importCSV(
                text: "Date,Description,Amount,Direction\n"
                    + "2026-12-01,店,128.00,\(value)",
                context: context, ledgerName: "個人")
            return try context.fetch(
                FetchDescriptor<LedgerTransaction>())
                .first?.direction
        }
        XCTAssertEqual(try direction("Out"), .expense,
                       "Direction「Out」金額正數唔好變收入")
        XCTAssertEqual(try direction("In"), .income)
        XCTAssertEqual(try direction("收入（退款）"), .income)
        XCTAssertEqual(try direction("支出（退款）"), .expense)
        XCTAssertEqual(try direction("Debit"), .expense)
    }

    // MARK: - 期初結餘合併／覆寫一致

    @MainActor
    func testOpeningBalancesMergeMatchesOverwrite() throws {
        let saved = FeatureStore.openingBalances
        defer { FeatureStore.openingBalances = saved }
        let extra = ",\"openingBalances\":"
            + "{\"Cash\":10000,\"現金\":20000}"

        FeatureStore.openingBalances = [:]
        _ = BackupHelper.restore(
            data: Data("{\"version\":4,\"transactions\":[]\(extra)}"
                .utf8),
            context: try makeContext(), mode: .merge)
        let mergeResult = FeatureStore.openingBalances

        FeatureStore.openingBalances = [:]
        _ = BackupHelper.restore(
            data: Data("{\"version\":4,\"transactions\":[]\(extra)}"
                .utf8),
            context: try makeContext(), mode: .overwrite)
        let overwriteResult = FeatureStore.openingBalances

        XCTAssertEqual(mergeResult.count, 1,
                       "Cash＋現金係同一戶口只留一個")
        XCTAssertEqual(mergeResult, overwriteResult,
                       "合併同覆寫要揀同一邊，唔好跟 dict 次序")
    }
}
