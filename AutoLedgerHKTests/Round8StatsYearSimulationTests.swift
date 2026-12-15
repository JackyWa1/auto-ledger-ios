import XCTest
@testable import AutoLedgerHK

/// Round 8：12 個月香港生活深度模擬（合成數據，唔含真實個人資料）。
///
/// 種子：2026 全年——出糧／年終獎金／利是、交租、平日港鐵＋茶餐廳、
/// 週末惠康／百佳、每日便利店、Netflix（大小寫三種寫法輪流）、iCloud、
/// 煤氣、雙月電費、戲院、八達通增值＋信用卡還款（轉賬）、4 月日本旅行
/// （JPY＋原檔港幣金額）、7 月深圳（CNY 匯率換算）、退款、待確認、
/// 垃圾桶、另一帳本、舊年／出年邊界交易。
///
/// 預期值一律用本檔 brute-force helper 獨立加總，唔用被測計算器反推，
/// 咁日／週／月／年總額、trend buckets、分類／商戶排名、預算 pace、
/// 預測先至係真對數。
final class Round8StatsYearSimulationTests: XCTestCase {

    // MARK: - Fixture

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2 // 星期一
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
    private let touchedKeys = [
        "appLanguage", "displayCurrency", "hideBalances",
        "monthlyBudgetHKD", "exchangeRates", "currentLedger"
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
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.hideBalances = false
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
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

    // MARK: - 12 個月種子

    private func makeYearSeed() -> [LedgerTransaction] {
        var result: [LedgerTransaction] = []
        var serial = 0
        func add(_ createdAt: Date, merchant: String, amountMinor: Int,
                 currencyCode: String = "HKD",
                 direction: TransactionDirection = .expense,
                 category: ExpenseCategory,
                 status: TransactionStatus = .confirmed,
                 accountName: String = "信用卡",
                 destinationAccount: String = "",
                 hkdMinor: Int = 0,
                 trashed: Bool = false,
                 ledgerName: String = "個人") {
            serial += 1
            let transaction = LedgerTransaction(
                createdAt: createdAt,
                amountMinor: amountMinor,
                currencyCode: currencyCode,
                direction: direction,
                merchant: merchant,
                category: category,
                fingerprint: "round8-\(serial)",
                source: .manual,
                status: status,
                accountName: accountName
            )
            transaction.destinationAccount = destinationAccount
            transaction.hkdMinor = hkdMinor
            transaction.ledgerName = ledgerName
            if trashed { transaction.isTrashed = true }
            result.append(transaction)
        }

        let netflixVariants = ["Netflix", "NETFLIX", " netflix "]
        for month in 1...12 {
            let daysInMonth = calendar.range(
                of: .day, in: .month, for: date(2026, month, 1))?.count ?? 30
            add(date(2026, month, 1), merchant: "業主", amountMinor: 1_450_000,
                category: .home, accountName: "銀行")
            add(date(2026, month, 25), merchant: "公司", amountMinor: 3_200_000,
                direction: .income, category: .salary, accountName: "銀行")
            for day in 1...daysInMonth {
                let dayDate = date(2026, month, day)
                let weekday = calendar.component(.weekday, from: dayDate) // 1=日 … 7=六
                if (2...6).contains(weekday) {
                    add(dayDate, merchant: "港鐵",
                        amountMinor: 2 * (1200 + month * 10),
                        category: .transport, accountName: "八達通")
                    add(dayDate, merchant: "茶餐廳",
                        amountMinor: 5800 + (day % 5) * 200,
                        category: .dining)
                }
                if weekday == 7 {
                    add(dayDate, merchant: "惠康",
                        amountMinor: 32_800 + month * 100, category: .supermarket)
                }
                if weekday == 1 {
                    add(dayDate, merchant: "百佳",
                        amountMinor: 21_400 + month * 50, category: .supermarket)
                }
                add(dayDate, merchant: "7-Eleven",
                    amountMinor: 1850 + (day % 3) * 100, category: .convenience,
                    accountName: "八達通")
            }
            add(date(2026, month, 5),
                merchant: netflixVariants[month % 3],
                amountMinor: 7800, category: .subscription)
            add(date(2026, month, 15), merchant: "iCloud",
                amountMinor: 2300, category: .subscription)
            add(date(2026, month, 10), merchant: "煤氣公司",
                amountMinor: 18_600 + month * 10, category: .home,
                accountName: "銀行")
            if month % 2 == 0 {
                add(date(2026, month, 18), merchant: "中電",
                    amountMinor: 86_400 + month * 100, category: .home,
                    accountName: "銀行")
            }
            add(date(2026, month, 20), merchant: "戲院",
                amountMinor: 12_000 + month * 50, category: .entertainment)
            add(date(2026, month, 2), merchant: "八達通", amountMinor: 50_000,
                direction: .transfer, category: .transport,
                accountName: "銀行", destinationAccount: "八達通")
            add(date(2026, month, 16), merchant: "八達通", amountMinor: 50_000,
                direction: .transfer, category: .transport,
                accountName: "銀行", destinationAccount: "八達通")
            add(date(2026, month, 21), merchant: "信用卡還款",
                amountMinor: 900_000 + month * 1000,
                direction: .transfer, category: .other,
                accountName: "銀行", destinationAccount: "信用卡")
            add(date(2026, month, 6), merchant: "屋企開支", amountMinor: 200_000,
                category: .home, accountName: "銀行", ledgerName: "屋企")
        }

        add(date(2026, 12, 24), merchant: "公司", amountMinor: 1_600_000,
            direction: .income, category: .salary, accountName: "銀行")
        add(date(2026, 2, 17), merchant: "利是", amountMinor: 280_000,
            direction: .income, category: .social, accountName: "現金")
        // 退款係收入，唔扣支出總額。
        add(date(2026, 3, 12), merchant: "惠康", amountMinor: 12_800,
            direction: .income, category: .supermarket)
        // 日本旅行：¥128,000，原檔港幣 $6,500（唔用估計匯率 $6,656）。
        add(date(2026, 4, 8), merchant: "東京酒店", amountMinor: 128_000,
            currencyCode: "JPY", category: .other, hkdMinor: 650_000)
        // 深圳：CNY 888.00 × 1.08 = HKD 959.04。
        add(date(2026, 7, 9), merchant: "深圳餐廳", amountMinor: 88_800,
            currencyCode: "CNY", category: .dining)
        add(date(2026, 9, 14), merchant: "診所", amountMinor: 45_000,
            category: .medical)
        add(date(2026, 11, 11), merchant: "服飾店", amountMinor: 89_900,
            category: .clothing)
        // 唔應該入任何統計嘅大額干擾項。
        add(date(2026, 12, 20), merchant: "待確認大額", amountMinor: 999_900,
            category: .shopping, status: .pending)
        add(date(2026, 6, 15), merchant: "已刪大額", amountMinor: 888_800,
            category: .shopping, trashed: true)
        add(date(2025, 12, 15), merchant: "舊年支出", amountMinor: 111_100,
            category: .dining)
        add(date(2027, 1, 5), merchant: "出年支出", amountMinor: 222_200,
            category: .dining)
        return result
    }

    // MARK: - Brute-force 預期值（獨立加總）

    /// 顯示貨幣（HKD）金額：原檔港幣優先，其次已知後備匯率。
    private func bruteMinor(_ transaction: LedgerTransaction) -> Int {
        if transaction.hkdMinor > 0 { return transaction.hkdMinor }
        switch transaction.currencyCode.uppercased() {
        case "HKD":
            return transaction.amountMinor
        case "JPY":
            return Int((Double(transaction.amountMinor) * 0.052 * 100.0).rounded())
        case "CNY":
            return Int((Double(transaction.amountMinor) / 100.0 * 1.08 * 100.0).rounded())
        default:
            return transaction.amountMinor
        }
    }

    private func bruteTotal(
        _ transactions: [LedgerTransaction],
        direction: TransactionDirection,
        year: Int? = 2026,
        month: Int? = nil,
        ledgerName: String = "個人"
    ) -> Int {
        var sum = 0
        for transaction in transactions {
            guard transaction.status == .confirmed,
                  !transaction.isTrashed,
                  transaction.direction == direction,
                  transaction.ledgerName == ledgerName else { continue }
            let components = calendar.dateComponents(
                [.year, .month], from: transaction.createdAt)
            if let year, components.year != year { continue }
            if let month, components.month != month { continue }
            sum += bruteMinor(transaction)
        }
        return sum
    }

    private func bruteRangeTotal(
        _ transactions: [LedgerTransaction],
        direction: TransactionDirection = .expense,
        start: Date,
        end: Date
    ) -> Int {
        var sum = 0
        for transaction in transactions {
            guard transaction.status == .confirmed,
                  !transaction.isTrashed,
                  transaction.direction == direction,
                  transaction.ledgerName == "個人",
                  transaction.createdAt >= start,
                  transaction.createdAt < end else { continue }
            sum += bruteMinor(transaction)
        }
        return sum
    }

    // MARK: - 月／年總額對數

    func testRound8MonthlyAndYearTotalsReconcile() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        var expenseYearFromMonths = 0
        var incomeYearFromMonths = 0
        for month in 1...12 {
            let confirmed = LedgerStats.confirmed(personal, in: date(2026, month, 15))
            let expense = LedgerStats.total(confirmed, direction: .expense)
            let income = LedgerStats.total(confirmed, direction: .income)
            let transfer = LedgerStats.total(confirmed, direction: .transfer)
            XCTAssertEqual(expense,
                           bruteTotal(seed, direction: .expense, month: month),
                           "\(month) 月支出")
            XCTAssertEqual(income,
                           bruteTotal(seed, direction: .income, month: month),
                           "\(month) 月收入")
            XCTAssertEqual(transfer,
                           bruteTotal(seed, direction: .transfer, month: month),
                           "\(month) 月轉賬")
            // 分類總額加總必須等於該月支出總額，排行由大至小。
            let categories = LedgerStats.categoryTotals(confirmed, direction: .expense)
            XCTAssertEqual(categories.reduce(0) { $0 + $1.total }, expense,
                           "\(month) 月分類加總")
            for index in 1..<categories.count {
                XCTAssertGreaterThanOrEqual(categories[index - 1].total,
                                            categories[index].total,
                                            "\(month) 月分類排行次序")
            }
            expenseYearFromMonths += expense
            incomeYearFromMonths += income
        }
        XCTAssertEqual(expenseYearFromMonths,
                       bruteTotal(seed, direction: .expense))
        XCTAssertEqual(incomeYearFromMonths,
                       bruteTotal(seed, direction: .income))
        // 已知全年錨點（Python 獨立模擬對過）：支出 $251,553.24。
        XCTAssertEqual(expenseYearFromMonths, 25_155_324)
        XCTAssertEqual(incomeYearFromMonths, 40_292_800)
        // 另一帳本全年 $24,000，唔入個人統計。
        XCTAssertEqual(bruteTotal(seed, direction: .expense, ledgerName: "屋企"),
                       2_400_000)
        // 4 月日本旅行係全年支出最高月份。
        let monthlyExpense = (1...12).map {
            bruteTotal(seed, direction: .expense, month: $0)
        }
        XCTAssertEqual(monthlyExpense.firstIndex(of: monthlyExpense.max() ?? 0), 3)
    }

    func testRound8DailyTotalsYearReconcile() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        let daily = DailyTotals.totals(for: personal, calendar: calendar)
        // 每日便利店保證 2026 每日都有交易；另加舊年／出年各一日。
        let days2026 = daily.filter {
            calendar.component(.year, from: $0.date) == 2026
        }
        XCTAssertEqual(days2026.count, 365)
        XCTAssertEqual(days2026.reduce(0) { $0 + $1.expenseMinor },
                       bruteTotal(seed, direction: .expense))
        XCTAssertEqual(days2026.reduce(0) { $0 + $1.incomeMinor },
                       bruteTotal(seed, direction: .income))
        XCTAssertEqual(days2026.reduce(0) { $0 + $1.transferMinor },
                       bruteTotal(seed, direction: .transfer))
        XCTAssertEqual(days2026.reduce(0) { $0 + $1.netMinor },
                       bruteTotal(seed, direction: .income)
                           - bruteTotal(seed, direction: .expense))
        // 最新嗰日排先；單日查詢同逐日表一致。
        XCTAssertEqual(daily.first?.date, calendar.startOfDay(for: date(2027, 1, 5)))
        let laiSeeDay = DailyTotals.total(
            for: date(2026, 2, 17), transactions: personal, calendar: calendar)
        XCTAssertEqual(laiSeeDay.incomeMinor, 280_000)
        XCTAssertEqual(
            laiSeeDay.expenseMinor,
            bruteRangeTotal(seed, start: date(2026, 2, 17, hour: 0),
                            end: date(2026, 2, 18, hour: 0)))
        // 冇交易嘅日子回全零。
        let empty = DailyTotals.total(
            for: date(2025, 6, 1), transactions: personal, calendar: calendar)
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.expenseMinor, 0)
    }

    // MARK: - Trend buckets

    func testRound8TrendMonthBucketsMatchMonthlyTotals() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        let buckets = TrendCalculator.buckets(
            transactions: personal, granularity: .month, direction: .expense,
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(buckets.count, 12)
        for month in 1...12 {
            XCTAssertEqual(buckets[month - 1].totalMinor,
                           bruteTotal(seed, direction: .expense, month: month),
                           "trend \(month) 月 bucket")
            XCTAssertEqual(buckets[month - 1].start,
                           calendar.startOfDay(for: date(2026, month, 1)))
        }
        let summary = TrendCalculator.summary(of: buckets)
        XCTAssertEqual(summary.totalMinor, bruteTotal(seed, direction: .expense))
        XCTAssertEqual(summary.averageMinor,
                       Int((Double(summary.totalMinor) / 12.0).rounded()))
        // 最高 bucket = 4 月（日本旅行）。
        XCTAssertEqual(summary.maxBucket?.index, 3)
        // 收入 trend：12 月有年終獎金，係最高。
        let incomeBuckets = TrendCalculator.buckets(
            transactions: personal, granularity: .month, direction: .income,
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(incomeBuckets.reduce(0) { $0 + $1.totalMinor },
                       bruteTotal(seed, direction: .income))
        XCTAssertEqual(TrendCalculator.summary(of: incomeBuckets).maxBucket?.index, 11)
        // 上一個窗口（2025 年）：只有 12 月舊年支出嗰一筆。
        let lastYear = TrendCalculator.buckets(
            transactions: personal, granularity: .month, direction: .expense,
            windowOffset: -1, referenceDate: date(2026, 12, 15),
            calendar: calendar)
        XCTAssertEqual(TrendCalculator.summary(of: lastYear).totalMinor, 111_100)
        XCTAssertEqual(lastYear[11].totalMinor, 111_100)
        XCTAssertEqual(lastYear[0].totalMinor, 0)
    }

    func testRound8TrendWeekAndDayBucketsMatchBruteForce() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        // 週：參考 2027-01-01（星期五），12 週窗跨年。
        let weekBuckets = TrendCalculator.buckets(
            transactions: personal, granularity: .week, direction: .expense,
            referenceDate: date(2027, 1, 1), calendar: calendar)
        XCTAssertEqual(weekBuckets.count, 12)
        for bucket in weekBuckets {
            XCTAssertEqual(
                bucket.totalMinor,
                bruteRangeTotal(seed, start: bucket.start, end: bucket.end),
                "week bucket \(bucket.index)")
            XCTAssertEqual(calendar.component(.weekday, from: bucket.start), 2,
                           "週 bucket 必須星期一起")
        }
        // 日：參考 2026-12-31，30 日窗 = 12 月 2 至 31 日。
        let dayBuckets = TrendCalculator.buckets(
            transactions: personal, granularity: .day, direction: .expense,
            referenceDate: date(2026, 12, 31), calendar: calendar)
        XCTAssertEqual(dayBuckets.count, 30)
        XCTAssertEqual(dayBuckets.first?.start,
                       calendar.startOfDay(for: date(2026, 12, 2)))
        for bucket in dayBuckets {
            XCTAssertEqual(
                bucket.totalMinor,
                bruteRangeTotal(seed, start: bucket.start, end: bucket.end),
                "day bucket \(bucket.index)")
        }
        // 12 月 1 日交租唔入 30 日窗：窗總額 = 12 月總額 − 12 月 1 日。
        XCTAssertEqual(
            TrendCalculator.summary(of: dayBuckets).totalMinor,
            bruteTotal(seed, direction: .expense, month: 12)
                - bruteRangeTotal(seed, start: date(2026, 12, 1, hour: 0),
                                  end: date(2026, 12, 2, hour: 0)))
    }

    func testRound8TrendSummaryTieTakesEarliestBucket() {
        // Round 8 修正：同額（包括全零）max 取最早，唔再同註解講法不符。
        let zeroBuckets = TrendCalculator.buckets(
            entries: [], granularity: .month,
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(TrendCalculator.summary(of: zeroBuckets).maxBucket?.index, 0)
        let tied = TrendCalculator.buckets(
            entries: [
                TrendCalculator.Entry(date: date(2026, 3, 10), minor: 5000),
                TrendCalculator.Entry(date: date(2026, 8, 10), minor: 5000),
                TrendCalculator.Entry(date: date(2026, 12, 10), minor: 4999)
            ],
            granularity: .month,
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(TrendCalculator.summary(of: tied).maxBucket?.index, 2)
    }

    // MARK: - 分類／商戶排名

    func testRound8CategoryRankingYear() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        let yearConfirmed = personal.filter {
            calendar.component(.year, from: $0.createdAt) == 2026
        }
        let categories = LedgerStats.categoryTotals(yearConfirmed, direction: .expense)
        XCTAssertEqual(categories.reduce(0) { $0 + $1.total },
                       bruteTotal(seed, direction: .expense))
        // 第一名家居水電（交租＋煤氣＋雙月電費），已知錨點。
        XCTAssertEqual(categories.first?.category, .home)
        XCTAssertEqual(categories.first?.total, 18_146_580)
        XCTAssertEqual(categories.dropFirst().first?.category, .supermarket)
        // 訂閱：Netflix 12 × $78 + iCloud 12 × $23 = $1,212。
        XCTAssertEqual(
            categories.first { $0.category == .subscription }?.total, 121_200)
        // 轉賬分類唔入支出排行；待確認購物／垃圾桶購物唔入。
        XCTAssertNil(categories.first { $0.category == .shopping })
        XCTAssertNil(categories.first { $0.category == .transport && $0.total == 0 })
    }

    func testRound8MerchantRankingYearMergesCaseVariants() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        let yearConfirmed = personal.filter {
            calendar.component(.year, from: $0.createdAt) == 2026
        }
        let ranking = MerchantRankingCalculator.ranking(
            transactions: yearConfirmed, direction: .expense, limit: 50)
        XCTAssertEqual(ranking.reduce(0) { $0 + $1.totalMinor },
                       bruteTotal(seed, direction: .expense))
        XCTAssertEqual(ranking.first?.merchant, "業主")
        XCTAssertEqual(ranking.first?.totalMinor, 17_400_000)
        XCTAssertEqual(ranking.first?.count, 12)
        // Round 8 修正：Netflix / NETFLIX / " netflix " 合併成一名，
        // 顯示名取有小寫字母嘅寫法。
        let netflix = ranking.filter {
            MerchantRankingCalculator.merchantKey($0.merchant) == "netflix"
        }
        XCTAssertEqual(netflix.count, 1)
        XCTAssertEqual(netflix.first?.merchant, "Netflix")
        XCTAssertEqual(netflix.first?.totalMinor, 93_600)
        XCTAssertEqual(netflix.first?.count, 12)
        // 惠康支出排行係總額，3 月退款（收入）唔扣。
        let wellcome = ranking.first { $0.merchant == "惠康" }
        XCTAssertEqual(wellcome?.totalMinor, 1_739_200)
        // 佔比加總 ≈ 1，排行由大至小、同額按名。
        XCTAssertEqual(ranking.reduce(0.0) { $0 + $1.share }, 1.0, accuracy: 0.0001)
        for index in 1..<ranking.count {
            let previous = ranking[index - 1]
            let current = ranking[index]
            XCTAssertTrue(
                previous.totalMinor > current.totalMinor
                    || (previous.totalMinor == current.totalMinor
                        && previous.merchant < current.merchant),
                "商戶排行次序 \(index)")
        }
        // 待確認／垃圾桶／轉賬商戶唔入支出排名。
        XCTAssertNil(ranking.first { $0.merchant == "待確認大額" })
        XCTAssertNil(ranking.first { $0.merchant == "已刪大額" })
        XCTAssertNil(ranking.first { $0.merchant == "信用卡還款" })
    }

    func testRound8MerchantRankingTieEmptyAndDisplayName() {
        func txn(_ merchant: String, _ amountMinor: Int,
                 _ fingerprint: String) -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 1), amountMinor: amountMinor,
                currencyCode: "HKD", direction: .expense, merchant: merchant,
                category: .dining, fingerprint: fingerprint,
                source: .manual, status: .confirmed, accountName: "現金")
        }
        let ranking = MerchantRankingCalculator.ranking(transactions: [
            txn("Beta", 10_000, "tie-beta"),
            txn("alpha", 10_000, "tie-alpha"),
            txn("  ", 5_000, "tie-empty-1"),
            txn("", 5_000, "tie-empty-2"),
            txn("SHOP", 3_000, "case-upper"),
            txn("Shop", 3_000, "case-mixed-1"),
            txn("Shop", 3_000, "case-mixed-2")
        ], limit: 10)
        // 同額按顯示名排；空名合併做「未命名商戶」。
        XCTAssertEqual(ranking.map { $0.merchant },
                       ["Beta", "alpha", "未命名商戶", "Shop"])
        XCTAssertEqual(ranking[2].totalMinor, 10_000)
        XCTAssertEqual(ranking[2].count, 2)
        // 大小寫合併，顯示名取最常見寫法。
        XCTAssertEqual(ranking[3].totalMinor, 9_000)
        XCTAssertEqual(ranking[3].count, 3)
    }

    // MARK: - 預算 pace

    func testRound8BudgetPaceEveryMonth() {
        let seed = makeYearSeed()
        // 月預算 $21,000：大部分月份啱啱好，4 月旅行超支。
        let budgetMinor = 2_100_000
        for month in 1...12 {
            let monthSpent = bruteTotal(seed, direction: .expense, month: month)
            let reference = date(2026, month, 15)
            let result = BudgetCalculator.calculate(
                monthlyBudgetMinor: budgetMinor,
                monthSpentMinor: monthSpent,
                weekSpentMinor: 0,
                todaySpentMinor: 0,
                referenceDate: reference, calendar: calendar)
            let daysInMonth = calendar.range(
                of: .day, in: .month, for: reference)?.count ?? 30
            XCTAssertEqual(result.daysInMonth, daysInMonth, "\(month) 月日數")
            XCTAssertEqual(result.remainingDaysIncludingToday,
                           daysInMonth - 15 + 1, "\(month) 月剩餘日數")
            XCTAssertEqual(result.remainingMinor, budgetMinor - monthSpent,
                           "\(month) 月剩餘")
            XCTAssertEqual(
                result.weeklyBudgetMinor,
                Int((Double(budgetMinor) * 7.0 / Double(daysInMonth)).rounded()),
                "\(month) 月週預算")
            XCTAssertEqual(
                result.dailyBudgetMinor,
                Int((Double(budgetMinor - monthSpent)
                    / Double(daysInMonth - 15 + 1)).rounded()),
                "\(month) 月日預算")
            XCTAssertEqual(result.isOverBudget, monthSpent > budgetMinor,
                           "\(month) 月超支旗")
        }
        // 2 月 28 日（2026 非閏年）剩 1 日；4 月超支日預算負數。
        let febEnd = BudgetCalculator.calculate(
            monthlyBudgetMinor: budgetMinor,
            monthSpentMinor: bruteTotal(seed, direction: .expense, month: 2),
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 2, 28), calendar: calendar)
        XCTAssertEqual(febEnd.remainingDaysIncludingToday, 1)
        XCTAssertEqual(febEnd.dailyBudgetMinor, febEnd.remainingMinor)
        let april = BudgetCalculator.calculate(
            monthlyBudgetMinor: budgetMinor,
            monthSpentMinor: bruteTotal(seed, direction: .expense, month: 4),
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 4, 15), calendar: calendar)
        XCTAssertTrue(april.isOverBudget)
        XCTAssertLessThan(april.dailyBudgetMinor, 0)
    }

    func testRound8BudgetFromYearSeedTransactions() {
        let seed = makeYearSeed()
        UserDefaults.standard.set(21_000.0, forKey: "monthlyBudgetHKD")
        // 2026-12-15 星期二；本週由星期一 12-14 起。
        // caller（ContentView）傳入嘅係已篩帳本嘅交易。
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        let result = BudgetCalculator.calculate(
            transactions: personal,
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(result.monthlyBudgetMinor, 2_100_000)
        // 本月已花包埋未來日子嘅已確認交易（既有語意），
        // 但唔包待確認大額。
        XCTAssertEqual(result.monthSpentMinor,
                       bruteTotal(seed, direction: .expense, month: 12))
        XCTAssertEqual(
            result.weekSpentMinor,
            bruteRangeTotal(seed, start: date(2026, 12, 14, hour: 0),
                            end: date(2026, 12, 16, hour: 0)))
        XCTAssertEqual(
            result.todaySpentMinor,
            bruteRangeTotal(seed, start: date(2026, 12, 15, hour: 0),
                            end: date(2026, 12, 16, hour: 0)))
        XCTAssertEqual(result.todaySpentMinor, 12_590)
        XCTAssertEqual(result.weekSpentMinor, 23_880)
        XCTAssertEqual(result.remainingMinor,
                       2_100_000 - bruteTotal(seed, direction: .expense, month: 12))
        XCTAssertEqual(result.remainingDaysIncludingToday, 17)
    }

    // MARK: - 預測（滾動 12 個月）

    func testRound8ForecastRollingThroughYear() {
        let seed = makeYearSeed()
        var yearly = RecurringRule(merchant: "年費保險", amountMinor: 120_000)
        yearly.frequencyRaw = "yearly"
        let rules = [yearly, RecurringRule(merchant: "Netflix", amountMinor: 7800)]
        // 定期每月等值：年費攤分 $100 + Netflix $78 = $178。
        for month in 1...12 {
            let summary = ForecastCalculator.summary(
                transactions: seed, recurringRules: rules,
                ledgerName: "個人", referenceDate: date(2026, month, 15))
            // 過去 3 個月平均（冇交易月份當 0，照除 3；2025 年只有 12 月一筆）。
            var incomeSum = 0
            var expenseSum = 0
            for offset in [-3, -2, -1] {
                var targetYear = 2026
                var targetMonth = month + offset
                if targetMonth < 1 {
                    targetMonth += 12
                    targetYear = 2025
                }
                incomeSum += bruteTotal(seed, direction: .income,
                                        year: targetYear, month: targetMonth)
                expenseSum += bruteTotal(seed, direction: .expense,
                                         year: targetYear, month: targetMonth)
            }
            let averageIncome = incomeSum / 3
            let averageExpense = expenseSum / 3
            let currentIncome = bruteTotal(seed, direction: .income, month: month)
            let currentExpense = bruteTotal(seed, direction: .expense, month: month)
            XCTAssertEqual(summary.averageIncomeMinor, averageIncome,
                           "\(month) 月平均收入")
            XCTAssertEqual(summary.averageExpenseMinor, averageExpense,
                           "\(month) 月平均支出")
            XCTAssertEqual(summary.recurringMonthlyMinor, 17_800,
                           "\(month) 月定期等值")
            XCTAssertEqual(summary.currentIncomeMinor, currentIncome,
                           "\(month) 月今月收入")
            XCTAssertEqual(summary.currentExpenseMinor, currentExpense,
                           "\(month) 月今月支出")
            // Overnight round45：規則 1 號到期、參考日 15 號，
            // 今個月未扣定期 = 0，預測唔再加每月等值。
            XCTAssertEqual(summary.remainingRecurringExpenseMinor, 0,
                           "\(month) 月未扣定期")
            XCTAssertEqual(summary.predictedExpenseMinor,
                           max(averageExpense, currentExpense),
                           "\(month) 月預測支出")
            XCTAssertEqual(summary.predictedBalanceMinor,
                           max(averageIncome, currentIncome)
                               - summary.predictedExpenseMinor,
                           "\(month) 月預測結餘")
        }
        // 12 月錨點：過去 3 個月平均支出 $20,565.93（整數除法截尾），
        // 今月有年終獎金，預測結餘跟今月收入走。
        let december = ForecastCalculator.summary(
            transactions: seed, recurringRules: rules,
            ledgerName: "個人", referenceDate: date(2026, 12, 15))
        XCTAssertEqual(december.averageExpenseMinor, 2_056_593)
        XCTAssertEqual(december.averageIncomeMinor, 3_200_000)
        // round45：今月已支 2,067,190，未扣定期 0。
        XCTAssertEqual(december.predictedExpenseMinor, 2_067_190)
        XCTAssertEqual(december.predictedBalanceMinor, 4_800_000 - 2_067_190)
    }

    // MARK: - 每週慳錢卡（全年抽樣）

    func testRound8WeeklySavingsSampledThroughYear() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        for month in 1...12 {
            let reference = date(2026, month, 15)
            let summary = WeeklySavingsCalculator.summary(
                transactions: personal, referenceDate: reference,
                calendar: calendar)
            let weekStart = TrendCalculator.mondayOfWeek(
                containing: reference, calendar: calendar)
            let tomorrow = calendar.date(
                byAdding: .day, value: 1,
                to: calendar.startOfDay(for: reference)) ?? reference
            let lastWeekStart = calendar.date(
                byAdding: .day, value: -7, to: weekStart) ?? weekStart
            XCTAssertEqual(
                summary.thisWeekExpenseMinor,
                bruteRangeTotal(seed, start: weekStart, end: tomorrow),
                "\(month) 月今週支出")
            // Round126：上週 elapsed（同今週日數一致）。
            let lastWeekElapsedEnd = calendar.date(
                byAdding: .day, value: -7, to: tomorrow) ?? weekStart
            XCTAssertEqual(
                summary.lastWeekExpenseMinor,
                bruteRangeTotal(seed, start: lastWeekStart,
                                end: lastWeekElapsedEnd),
                "\(month) 月上週支出")
            XCTAssertEqual(summary.monthExpenseMinor,
                           bruteTotal(seed, direction: .expense, month: month),
                           "\(month) 月月支出")
            // 訂閱月總額：Netflix $78 + iCloud $23（15 號兩筆都已入帳）。
            XCTAssertEqual(summary.subscriptionMonthMinor, 10_100,
                           "\(month) 月訂閱總額")
            XCTAssertEqual(summary.subscriptionMonthCount, 2,
                           "\(month) 月訂閱筆數")
            XCTAssertNotNil(summary.topCategoryName, "\(month) 月最高分類")
            XCTAssertGreaterThan(summary.topCategoryMinor, 0)
        }
    }

    func testRound8WeeklySavingsTopCategoryTieDeterministic() {
        // Round 8 修正：同額最高分類按名排，唔受 Dictionary 次序影響。
        func txn(_ category: ExpenseCategory, _ fingerprint: String)
            -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 15), amountMinor: 10_000,
                currencyCode: "HKD", direction: .expense, merchant: "商戶",
                category: category, fingerprint: fingerprint,
                source: .manual, status: .confirmed, accountName: "現金")
        }
        // 2026-12-15 星期二，兩筆都喺今週；餐飲 vs 交通同額，交通字典序較前。
        let summary = WeeklySavingsCalculator.summary(
            transactions: [txn(.dining, "tie-dining"), txn(.transport, "tie-transport")],
            referenceDate: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(summary.topCategoryName, "交通")
        XCTAssertEqual(summary.topCategoryMinor, 10_000)
    }

    // MARK: - 排除規則／外幣／退款

    func testRound8ExclusionsForeignCurrencyAndRefund() {
        let seed = makeYearSeed()
        let personal = LedgerStats.inLedger(seed, ledgerName: "個人")
        // 待確認＋垃圾桶大額唔入 12 月／6 月總額（brute 已排除，呢度再釘死）。
        let december = LedgerStats.confirmed(personal, in: date(2026, 12, 15))
        XCTAssertEqual(LedgerStats.total(december, direction: .expense),
                       bruteTotal(seed, direction: .expense, month: 12))
        XCTAssertLessThan(LedgerStats.total(december, direction: .expense), 2_100_000)
        let june = LedgerStats.confirmed(personal, in: date(2026, 6, 15))
        XCTAssertEqual(LedgerStats.total(june, direction: .expense),
                       bruteTotal(seed, direction: .expense, month: 6))
        // JPY 用原檔港幣 $6,500，唔係估計匯率 $6,656。
        let april = LedgerStats.confirmed(personal, in: date(2026, 4, 15))
        let hotel = april.first { $0.merchant == "東京酒店" }
        XCTAssertNotNil(hotel)
        if let hotel {
            XCTAssertEqual(FeatureStore.convertedMinor(for: hotel), 650_000)
        }
        // CNY 888 × 1.08 = HKD 959.04。
        let july = LedgerStats.confirmed(personal, in: date(2026, 7, 15))
        let shenzhen = july.first { $0.merchant == "深圳餐廳" }
        XCTAssertNotNil(shenzhen)
        if let shenzhen {
            XCTAssertEqual(FeatureStore.convertedMinor(for: shenzhen), 95_904)
        }
        // 3 月退款入收入，支出唔扣；超市分類支出唔受退款影響。
        let march = LedgerStats.confirmed(personal, in: date(2026, 3, 15))
        XCTAssertEqual(LedgerStats.total(march, direction: .income),
                       3_200_000 + 12_800)
        let marchCategories = LedgerStats.categoryTotals(march, direction: .expense)
        var expectedMarchSupermarket = 0
        for transaction in seed {
            let components = calendar.dateComponents(
                [.year, .month], from: transaction.createdAt)
            guard transaction.status == .confirmed,
                  !transaction.isTrashed,
                  transaction.direction == .expense,
                  transaction.category == .supermarket,
                  transaction.ledgerName == "個人",
                  components.year == 2026, components.month == 3 else { continue }
            expectedMarchSupermarket += bruteMinor(transaction)
        }
        XCTAssertEqual(
            marchCategories.first { $0.category == .supermarket }?.total,
            expectedMarchSupermarket)
    }

    func testRound8LedgerStatsTotalExcludesPendingWithoutPrefilter() {
        // Round 8 修正：total/categoryTotals 自己篩待確認，
        // caller 直接傳未過濾清單都唔會加錯。
        func txn(_ amountMinor: Int, status: TransactionStatus,
                 fingerprint: String) -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 1), amountMinor: amountMinor,
                currencyCode: "HKD", direction: .expense, merchant: "惠康",
                category: .supermarket, fingerprint: fingerprint,
                source: .manual, status: status, accountName: "現金")
        }
        let raw = [
            txn(10_000, status: .confirmed, fingerprint: "raw-confirmed"),
            txn(99_900, status: .pending, fingerprint: "raw-pending")
        ]
        XCTAssertEqual(LedgerStats.total(raw, direction: .expense), 10_000)
        XCTAssertEqual(
            LedgerStats.categoryTotals(raw, direction: .expense).first?.total,
            10_000)
    }

    // MARK: - 統計快取簽名

    func testRound8StatsSignatureDetectsSameAmountEdits() {
        // Round 8 修正：同額改分類／商戶／日期／方向／狀態／貨幣，
        // 簽名必須唔同，統計快取先會失效重計。
        func txn() -> LedgerTransaction {
            LedgerTransaction(
                createdAt: date(2026, 12, 1), amountMinor: 12_800,
                currencyCode: "HKD", direction: .expense, merchant: "惠康",
                category: .supermarket, fingerprint: "sig-1",
                source: .manual, status: .confirmed, accountName: "信用卡")
        }
        let base = LedgerStats.signature(transactions: [txn()])
        XCTAssertEqual(base, LedgerStats.signature(transactions: [txn()]))
        // 次序唔影響簽名。
        let second = txn()
        second.merchant = "百佳"
        XCTAssertEqual(
            LedgerStats.signature(transactions: [txn(), second]),
            LedgerStats.signature(transactions: [second, txn()]))

        let categoryEdit = txn()
        categoryEdit.categoryRaw = ExpenseCategory.dining.rawValue
        XCTAssertNotEqual(base, LedgerStats.signature(transactions: [categoryEdit]))

        let merchantEdit = txn()
        merchantEdit.merchant = "百佳"
        XCTAssertNotEqual(base, LedgerStats.signature(transactions: [merchantEdit]))

        let dateEdit = txn()
        dateEdit.createdAt = date(2026, 11, 1)
        XCTAssertNotEqual(base, LedgerStats.signature(transactions: [dateEdit]))

        let directionEdit = txn()
        directionEdit.directionRaw = TransactionDirection.income.rawValue
        XCTAssertNotEqual(base, LedgerStats.signature(transactions: [directionEdit]))

        let statusEdit = txn()
        statusEdit.status = .pending
        XCTAssertNotEqual(base, LedgerStats.signature(transactions: [statusEdit]))

        let currencyEdit = txn()
        currencyEdit.currencyCode = "CNY"
        XCTAssertNotEqual(base, LedgerStats.signature(transactions: [currencyEdit]))

        // 匯率更新都要令簽名唔同。
        var rates = FeatureStore.fallbackExchangeRates
        rates["CNY"] = 1.10
        XCTAssertNotEqual(
            base,
            LedgerStats.signature(transactions: [txn()], exchangeRates: rates))
    }
}
