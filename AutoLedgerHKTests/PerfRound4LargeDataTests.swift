import XCTest
@testable import AutoLedgerHK

/// PerfRound4：大數據效能審計（5000 筆，合成數據）。
///
/// 修咗嘅明確效能問題（避開今日改過嘅檔案，只掂較舊嘅
/// LedgerSubviews／InsightsViews／TransactionEditorView）：
/// (1) 日曆每格掃全表（31×N）、預算趨勢每條 bar 掃全表再計
///     max 又掃 31 次（約 1000×N）→ DailyExpenseTotals 一遍過。
/// (2) 趨勢／每週慳錢／商戶排名／預算卡嘅 computed var 喺 body
///     入面引用十幾至二十幾次，每次全表重掃 → body 計一次傳入。
/// (3) TrendCalculator 每筆 entry 做多次 Calendar 運算 →
///     邊界預先計好＋二分搜尋入桶。
/// (4) accountOptions 逐筆 options.contains 線性掃 → Set。
///
/// 呢度用舊算法 brute-force 對數證明結果一致，再用 5000 筆
/// measure（唔設硬門檻，避免 simulator 負載 flaky）。
final class PerfRound4LargeDataTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12, minute: Int = 0, second: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = ["displayCurrency", "exchangeRates"]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private var serial = 0

    private func txn(
        _ createdAt: Date,
        amountMinor: Int,
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .confirmed,
        trashed: Bool = false
    ) -> LedgerTransaction {
        serial += 1
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: "商戶\(serial % 50)",
            category: .dining,
            fingerprint: "perf4-\(serial)",
            source: .manual,
            status: status,
            accountName: "信用卡"
        )
        transaction.isTrashed = trashed
        return transaction
    }

    // MARK: - DailyExpenseTotals 對舊逐日掃描

    /// Round7 後語意：只計已確認、非垃圾桶支出（同
    /// LedgerStats.total／月總額同一集合，唔靠 caller
    /// 預先過濾）；月份篩選仍係 caller 責任。
    private func bruteDailyTotal(
        _ transactions: [LedgerTransaction], day: Int
    ) -> Int {
        var sum = 0
        for transaction in transactions {
            let transactionDay = calendar.component(.day, from: transaction.createdAt)
            if transactionDay == day && transaction.direction == .expense
                && transaction.status == .confirmed
                && !transaction.isTrashed {
                sum += FeatureStore.convertedMinor(for: transaction)
            }
        }
        return sum
    }

    func testDailyTotalsMatchBruteForceCrafted() {
        serial = 0
        let transactions = [
            txn(date(2026, 3, 1, hour: 0, minute: 0, second: 0), amountMinor: 1000),
            txn(date(2026, 3, 1, hour: 23, minute: 59, second: 59), amountMinor: 2500),
            txn(date(2026, 3, 15), amountMinor: 4500),
            txn(date(2026, 3, 31), amountMinor: 9900),
            // 收入／轉賬唔計
            txn(date(2026, 3, 15), amountMinor: 500_000, direction: .income),
            txn(date(2026, 3, 15), amountMinor: 70_000, direction: .transfer),
            // 只睇 day-of-month、唔篩月份（caller 傳
            // monthConfirmed）；待確認／垃圾桶 Round7 起
            // 喺 DailyExpenseTotals 內排除，唔計入每日總額。
            txn(date(2026, 2, 15), amountMinor: 1111),
            txn(date(2026, 3, 15), amountMinor: 2222, status: .pending),
            txn(date(2026, 3, 15), amountMinor: 3333, trashed: true)
        ]
        let totals = DailyExpenseTotals.totalsByDay(
            transactions: transactions, calendar: calendar)
        for day in 1...31 {
            XCTAssertEqual(totals[day] ?? 0, bruteDailyTotal(transactions, day: day),
                           "day \(day) 唔一致")
        }
        XCTAssertEqual(totals[1], 3500)
        XCTAssertEqual(totals[15], 4500 + 1111)
        XCTAssertNil(totals[2])
        XCTAssertTrue(DailyExpenseTotals.totalsByDay(
            transactions: [], calendar: calendar).isEmpty)
    }

    func testDailyTotals5000AgainstBruteForce() {
        serial = 0
        // 5000 筆全部塞入同一個月（日曆／預算頁最壞情況）。
        var transactions: [LedgerTransaction] = []
        transactions.reserveCapacity(5000)
        var state: UInt64 = 0x9E3779B97F4A7C15
        func nextRandom() -> UInt64 {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            return state &* 0x2545F4914F6CDD1D
        }
        for index in 0..<5000 {
            transactions.append(txn(
                date(2026, 3, index % 31 + 1, hour: index % 24),
                amountMinor: 100 + Int(nextRandom() % 20_000),
                direction: index % 11 == 0 ? .income : .expense
            ))
        }
        let totals = DailyExpenseTotals.totalsByDay(
            transactions: transactions, calendar: calendar)
        for day in 1...31 {
            XCTAssertEqual(totals[day] ?? 0, bruteDailyTotal(transactions, day: day),
                           "5000 筆 day \(day) 唔一致")
        }
        // 預算趨勢 max 語意：1...31 日、最低 0
        let maxDaily = max(0, (1...31).map { totals[$0] ?? 0 }.max() ?? 0)
        XCTAssertEqual(maxDaily, (1...31).map {
            bruteDailyTotal(transactions, day: $0)
        }.max())
        measure {
            _ = DailyExpenseTotals.totalsByDay(
                transactions: transactions, calendar: calendar)
        }
    }

    // MARK: - TrendCalculator 二分搜尋入桶對舊逐桶邊界檢查

    /// 舊算法等價 brute：每筆逐個 bucket 查 [start, end)。
    private func bruteBuckets(
        entries: [TrendCalculator.Entry],
        granularity: TrendGranularity,
        windowOffset: Int,
        referenceDate: Date
    ) -> [(total: Int, count: Int)] {
        let start = TrendCalculator.windowStart(
            granularity: granularity, windowOffset: windowOffset,
            referenceDate: referenceDate, calendar: calendar)
        var result = [(total: Int, count: Int)](
            repeating: (0, 0), count: granularity.bucketCount)
        for entry in entries {
            for index in 0..<granularity.bucketCount {
                let range = TrendCalculator.bucketRange(
                    granularity: granularity, windowStart: start,
                    index: index, calendar: calendar)
                if entry.date >= range.start, entry.date < range.end {
                    result[index].total += entry.minor
                    result[index].count += 1
                    break
                }
            }
        }
        return result
    }

    func testTrendBucketsMatchBruteForceAllGranularities() {
        let reference = date(2026, 12, 13)
        // 邊界日期：窗口起點前一秒／正點、今日、未來、好舊
        var entries: [TrendCalculator.Entry] = []
        for granularity in TrendGranularity.allCases {
            let start = TrendCalculator.windowStart(
                granularity: granularity, windowOffset: 0,
                referenceDate: reference, calendar: calendar)
            entries.append(.init(date: start.addingTimeInterval(-1), minor: 999))
            entries.append(.init(date: start, minor: 1000))
            entries.append(.init(date: reference, minor: 2000))
            entries.append(.init(
                date: reference.addingTimeInterval(400 * 86_400), minor: 888))
            entries.append(.init(
                date: reference.addingTimeInterval(-400 * 86_400), minor: 777))
        }
        // 攤開約 400 日嘅 2000 筆
        for index in 0..<2000 {
            entries.append(.init(
                date: reference.addingTimeInterval(-Double(index) * 17_280),
                minor: 100 + index % 500))
        }
        for granularity in TrendGranularity.allCases {
            for offset in [0, -1, -3] {
                let buckets = TrendCalculator.buckets(
                    entries: entries, granularity: granularity,
                    windowOffset: offset, referenceDate: reference,
                    calendar: calendar)
                let brute = bruteBuckets(
                    entries: entries, granularity: granularity,
                    windowOffset: offset, referenceDate: reference)
                XCTAssertEqual(buckets.count, granularity.bucketCount)
                for index in buckets.indices {
                    XCTAssertEqual(buckets[index].totalMinor, brute[index].total,
                                   "\(granularity) offset \(offset) bucket \(index) 總額唔一致")
                    XCTAssertEqual(buckets[index].count, brute[index].count,
                                   "\(granularity) offset \(offset) bucket \(index) 筆數唔一致")
                    // 邊界連續：end == 下一個 start
                    if index + 1 < buckets.count {
                        XCTAssertEqual(buckets[index].end, buckets[index + 1].start)
                    }
                }
            }
        }
    }

    func testTrendBuckets5000EntriesMeasure() {
        let reference = date(2026, 12, 13)
        let entries = (0..<5000).map { index in
            TrendCalculator.Entry(
                date: reference.addingTimeInterval(-Double(index) * 6_912),
                minor: 100 + index % 1000)
        }
        for granularity in TrendGranularity.allCases {
            let buckets = TrendCalculator.buckets(
                entries: entries, granularity: granularity,
                referenceDate: reference, calendar: calendar)
            let brute = bruteBuckets(
                entries: entries, granularity: granularity,
                windowOffset: 0, referenceDate: reference)
            XCTAssertEqual(buckets.map { $0.totalMinor }, brute.map { $0.total },
                           "\(granularity) 5000 筆唔一致")
            XCTAssertEqual(buckets.map { $0.count }, brute.map { $0.count })
        }
        measure {
            for granularity in TrendGranularity.allCases {
                _ = TrendCalculator.buckets(
                    entries: entries, granularity: granularity,
                    referenceDate: reference, calendar: calendar)
            }
        }
    }
}
