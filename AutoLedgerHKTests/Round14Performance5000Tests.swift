import XCTest
@testable import AutoLedgerHK

/// Round 14：5000 筆交易效能邏輯（合成數據，唔含真實個人資料）。
///
/// 審計結論（修咗嘅 O(N²)／重複重算）：
/// (1) 疑似重複 badge：每行各自 @Query 全表＋O(N) 掃 → 批量
///     DuplicateDetector.duplicateCounts（分組＋滑動窗），
///     待確認卡一次過計預覽嗰兩筆。
/// (2) 訂閱雷達：鏈存 index＋union Set 重疊檢查（舊：accepted ×
///     chain 雙重 contains）、商戶只正規化一次、已知／公用事業
///     關鍵字預先正規化、variableBill／knownMerchant 成組計一次。
/// (3) 統計簽名：逐筆 FNV＋可交換合併（舊：5000 條字串排序＋
///     join 大字串，每次 body 求值都做）。
/// (4) FeatureStore.load／TagStore.map 解碼快取（舊：逐行／逐筆
///     JSON decode customCategories／exchangeRates／tags map）。
/// (5) 商戶排名一遍過累計（舊：convertedMinor 計兩次＋每個商戶
///     都 sort 交易）；帳目日分組用查表（舊：每筆 firstIndex 掃）。
///
/// 呢度用 brute-force／逐筆舊算法對數，證明批量版結果一致，
/// 再用 5000 筆種子行 measure（CI 記錄時間，唔設硬性門檻，
/// 避免 simulator 負載令測試 flaky）。
final class Round14Performance5000Tests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2
        return cal
    }

    private var baseDate: Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 1
        components.day = 1
        components.hour = 12
        return calendar.date(from: components) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "displayCurrency", "exchangeRates", "customCategories",
        "transactionTags", "allTags", "appLanguage"
    ]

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
        dayOffset: Double,
        merchant: String,
        amountMinor: Int,
        currencyCode: String = "HKD",
        direction: TransactionDirection = .expense,
        category: ExpenseCategory = .dining,
        status: TransactionStatus = .confirmed,
        fingerprint: String? = nil,
        trashed: Bool = false
    ) -> LedgerTransaction {
        serial += 1
        let transaction = LedgerTransaction(
            createdAt: baseDate.addingTimeInterval(dayOffset * 86_400),
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: merchant,
            category: category,
            fingerprint: fingerprint ?? "round14-\(serial)",
            source: .manual,
            status: status,
            accountName: "信用卡"
        )
        if trashed { transaction.isTrashed = true }
        return transaction
    }

    // MARK: - 疑似重複批量版對數

    func testDuplicateCountsMatchBruteForceOnCraftedSet() {
        serial = 0
        let transactions: [LedgerTransaction] = [
            txn(dayOffset: 0, merchant: "麥當勞", amountMinor: 4500),
            // 中英 alias 同商戶、1 日內 → 疑似重複
            txn(dayOffset: 0.5, merchant: "MCDONALD'S HK", amountMinor: 4500),
            // 啱啱 1 日（86400 秒）→ 計
            txn(dayOffset: 1, merchant: "麥當勞", amountMinor: 4500),
            // 超過 1 日 → 唔計入第一筆
            txn(dayOffset: 1.01, merchant: "麥當勞", amountMinor: 4500),
            // 同 fingerprint 重複行（匯入異常）：只計一次，
            // 而且唔同日期嗰行各自計數唔同
            txn(dayOffset: 10, merchant: "百佳", amountMinor: 8800, fingerprint: "dup-fp"),
            txn(dayOffset: 10.2, merchant: "百佳", amountMinor: 8800, fingerprint: "dup-fp"),
            txn(dayOffset: 10.4, merchant: "PARKNSHOP", amountMinor: 8800),
            // 未知商戶唔互計
            txn(dayOffset: 20, merchant: BankMessageParser.unknownMerchant, amountMinor: 1000),
            txn(dayOffset: 20.1, merchant: BankMessageParser.unknownMerchant, amountMinor: 1000),
            // 垃圾桶唔計做候選
            txn(dayOffset: 30, merchant: "惠康", amountMinor: 6600),
            txn(dayOffset: 30.1, merchant: "惠康", amountMinor: 6600, trashed: true),
            // 異幣／異方向唔計；貨幣大小寫唔敏感
            txn(dayOffset: 40, merchant: "星巴克", amountMinor: 3800, currencyCode: "HKD"),
            txn(dayOffset: 40.1, merchant: "Starbucks", amountMinor: 3800, currencyCode: "hkd"),
            txn(dayOffset: 40.2, merchant: "星巴克", amountMinor: 3800, currencyCode: "USD"),
            txn(dayOffset: 40.3, merchant: "星巴克", amountMinor: 3800, direction: .income),
            // 金額 0 唔計
            txn(dayOffset: 50, merchant: "茶餐廳", amountMinor: 0),
            txn(dayOffset: 50.1, merchant: "茶餐廳", amountMinor: 0),
            // 空商戶唔計
            txn(dayOffset: 60, merchant: "!!!", amountMinor: 2200),
            txn(dayOffset: 60.1, merchant: "???", amountMinor: 2200)
        ]

        let counts = DuplicateDetector.duplicateCounts(in: transactions)
        for transaction in transactions {
            let brute = DuplicateDetector.suspectedDuplicates(
                of: transaction, in: transactions).count
            XCTAssertEqual(
                counts[ObjectIdentifier(transaction)], brute,
                "批量版同逐筆版唔一致：\(transaction.merchant) \(transaction.fingerprint)")
        }

        // targeted 版（待確認卡用法）：只計指定 targets，結果一樣
        let targets = Array(transactions.prefix(3))
        let targeted = DuplicateDetector.duplicateCounts(for: targets, in: transactions)
        for target in targets {
            XCTAssertEqual(targeted[ObjectIdentifier(target)],
                           counts[ObjectIdentifier(target)])
        }
        XCTAssertEqual(targeted.count, targets.count)
    }

    // MARK: - 5000 筆種子

    /// 確定性種子：100 個商戶輪流、金額偽隨機、日期攤開約 5 年，
    /// 加每月 Netflix 訂閱同雙月中電賬單，俾雷達有嘢偵測。
    private func make5000Seed() -> [LedgerTransaction] {
        serial = 0
        let merchants = (0..<100).map { "商戶\($0)" }
        var result: [LedgerTransaction] = []
        result.reserveCapacity(5000)
        var state: UInt64 = 0x2545F4914F6CDD1D
        func nextRandom() -> UInt64 {
            // xorshift64*，確定性，唔使靠系統隨機
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            return state &* 0x2545F4914F6CDD1D
        }
        for index in 0..<4800 {
            let merchant = merchants[index % merchants.count]
            let amount = 500 + Int(nextRandom() % 50_000)
            let day = Double(index) * 0.38 // 約 5 年
            result.append(txn(
                dayOffset: day,
                merchant: merchant,
                amountMinor: amount,
                category: index % 7 == 0 ? .supermarket : .dining,
                status: index % 97 == 0 ? .pending : .confirmed
            ))
        }
        // Netflix 每月 15 號，60 個月
        for month in 0..<60 {
            result.append(txn(
                dayOffset: Double(month * 30 + 14),
                merchant: "Netflix",
                amountMinor: 7800,
                category: .subscription
            ))
        }
        // 中電雙月賬單，金額浮動
        for index in 0..<30 {
            result.append(txn(
                dayOffset: Double(index * 61 + 5),
                merchant: "中電",
                amountMinor: 30_000 + (index % 5) * 4_000,
                category: .home
            ))
        }
        // 補到啱啱 5000
        while result.count < 5000 {
            result.append(txn(
                dayOffset: Double(result.count % 365),
                merchant: "便利店",
                amountMinor: 1200,
                category: .convenience
            ))
        }
        return result
    }

    func testDuplicateCounts5000SampledAgainstBruteForce() {
        let transactions = make5000Seed()
        XCTAssertEqual(transactions.count, 5000)
        let counts = DuplicateDetector.duplicateCounts(in: transactions)
        XCTAssertEqual(counts.count, 5000)
        // 抽樣每 173 筆同逐筆版對數（全對數本身就係 O(N²)，唔喺測試做）
        for index in stride(from: 0, to: transactions.count, by: 173) {
            let transaction = transactions[index]
            XCTAssertEqual(
                counts[ObjectIdentifier(transaction)],
                DuplicateDetector.suspectedDuplicates(of: transaction, in: transactions).count,
                "index \(index) 唔一致")
        }
        measure {
            _ = DuplicateDetector.duplicateCounts(in: transactions)
        }
    }

    func testRadar5000FindsSubscriptions() {
        let transactions = make5000Seed()
        let candidates = SubscriptionRadar.detect(
            transactions: transactions, calendar: calendar)
        XCTAssertTrue(
            candidates.contains { $0.normalizedMerchant == "netflix" },
            "5000 筆入面要偵測到 Netflix 月費：\(candidates.map { $0.normalizedMerchant })")
        XCTAssertTrue(
            candidates.contains { $0.normalizedMerchant == "中電" },
            "5000 筆入面要偵測到中電雙月賬單：\(candidates.map { $0.normalizedMerchant })")
        measure {
            _ = SubscriptionRadar.detect(transactions: transactions, calendar: calendar)
        }
    }

    /// 最壞情況：同一商戶每日一筆同金額，5000 筆（約 13.7 年）。
    /// 舊版重疊檢查係 accepted × chain 雙重 contains，呢度會爆；
    /// index＋union Set 版要即刻出到一條鏈。
    func testRadarDenseSingleMerchant5000() {
        serial = 0
        let transactions = (0..<5000).map { index in
            txn(dayOffset: Double(index), merchant: "茶餐廳",
                amountMinor: 4500, category: .dining)
        }
        let candidates = SubscriptionRadar.detect(
            transactions: transactions, calendar: calendar)
        // 每日同額會同時串到月鏈（約 167 筆）同唔重疊嘅年鏈，
        // 重點係最長嗰條鏈完整串到尾，唔係候選數目。
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertGreaterThan(candidates.map { $0.count }.max() ?? 0, 100)
        measure {
            _ = SubscriptionRadar.detect(transactions: transactions, calendar: calendar)
        }
    }

    // MARK: - 統計簽名／總額／排名

    func testSignature5000OrderIndependentAndSensitive() {
        let transactions = make5000Seed()
        let base = LedgerStats.signature(transactions: transactions)
        XCTAssertEqual(base, LedgerStats.signature(transactions: Array(transactions.reversed())))
        XCTAssertEqual(base, LedgerStats.signature(transactions: transactions))

        // 多一筆完全相同嘅交易，簽名要唔同（xor 抵消防護）
        let duplicate = txn(dayOffset: 0, merchant: "商戶0", amountMinor: 500)
        let withDuplicate = LedgerStats.signature(transactions: transactions + [duplicate])
        XCTAssertNotEqual(base, withDuplicate)

        // 改分類（金額不變）簽名要唔同
        let edited = make5000Seed()
        edited[10].categoryRaw = ExpenseCategory.transport.rawValue
        XCTAssertNotEqual(base, LedgerStats.signature(transactions: edited))

        // 匯率變簽名要唔同
        var rates = FeatureStore.fallbackExchangeRates
        rates["USD"] = 7.9
        XCTAssertNotEqual(
            base,
            LedgerStats.signature(transactions: transactions, exchangeRates: rates))

        measure {
            _ = LedgerStats.signature(transactions: transactions)
        }
    }

    func testStatsAndRanking5000AgainstBruteForce() {
        let transactions = make5000Seed()
        // HKD 顯示、HKD 交易：convertedMinor = amountMinor，brute 直接加
        let bruteExpense = transactions
            .filter { $0.status == .confirmed && !$0.isTrashed && $0.direction == .expense }
            .reduce(0) { $0 + $1.amountMinor }
        XCTAssertEqual(
            LedgerStats.total(transactions, direction: .expense), bruteExpense)

        let categoryTotals = LedgerStats.categoryTotals(transactions, direction: .expense)
        XCTAssertEqual(categoryTotals.reduce(0) { $0 + $1.total }, bruteExpense)
        // 同額按分類名排，次序穩定
        for index in 1..<categoryTotals.count {
            let previous = categoryTotals[index - 1]
            let current = categoryTotals[index]
            XCTAssertTrue(
                previous.total > current.total
                    || (previous.total == current.total
                        && previous.category.rawValue < current.category.rawValue))
        }

        // 商戶排名 brute：Netflix 60 × 7800（其他商戶每間 48 筆
        // 平均金額大好多，Netflix 唔入頭十，要用大 limit 先睇到）
        let ranking = MerchantRankingCalculator.ranking(
            transactions: transactions, direction: .expense, limit: 10)
        XCTAssertEqual(ranking.count, 10)
        let fullRanking = MerchantRankingCalculator.ranking(
            transactions: transactions, direction: .expense, limit: 200)
        let netflix = fullRanking.first { $0.merchant == "Netflix" }
        XCTAssertEqual(netflix?.totalMinor, 60 * 7800)
        XCTAssertEqual(netflix?.count, 60)
        XCTAssertEqual(netflix?.transactions.count, 60)
        // 排名按總額倒序
        for index in 1..<ranking.count {
            XCTAssertGreaterThanOrEqual(
                ranking[index - 1].totalMinor, ranking[index].totalMinor)
        }
        // share 加埋唔過 1
        XCTAssertLessThanOrEqual(ranking.reduce(0) { $0 + $1.share }, 1.0 + 0.0001)

        measure {
            _ = LedgerStats.categoryTotals(transactions, direction: .expense)
            _ = MerchantRankingCalculator.ranking(
                transactions: transactions, direction: .expense, limit: 10)
        }
    }

    // MARK: - 解碼快取失效

    func testFeatureStoreLoadCacheInvalidatesOnDirectDefaultsWrite() {
        FeatureStore.customCategories = [
            CustomCategory(name: "寵物", icon: "🐾", colorHex: "#748695")
        ]
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name }, ["寵物"])
        // 第二次讀行快取，結果一樣
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name }, ["寵物"])

        // 繞過 FeatureStore 直接寫 UserDefaults（備份還原／舊版數據），
        // 快取以原始 Data 驗證，唔可以讀到舊值
        let replacement = [CustomCategory(name: "旅行", icon: "✈️", colorHex: "#0099FF")]
        let data = try? JSONEncoder().encode(replacement)
        XCTAssertNotNil(data)
        UserDefaults.standard.set(data, forKey: "customCategories")
        XCTAssertEqual(FeatureStore.customCategories.map { $0.name }, ["旅行"])

        // 刪走 key 之後回空，唔好俾快取頂住
        UserDefaults.standard.removeObject(forKey: "customCategories")
        XCTAssertTrue(FeatureStore.customCategories.isEmpty)
    }

    func testTagStoreCacheInvalidatesOnDirectDefaultsWrite() {
        serial = 0
        let transaction = txn(dayOffset: 0, merchant: "百佳", amountMinor: 8800)
        TagStore.setTags(["超市"], for: transaction)
        XCTAssertEqual(TagStore.tags(for: transaction), ["超市"])
        XCTAssertEqual(TagStore.tags(for: transaction), ["超市"])

        let replacement = [transaction.fingerprint: ["旅行", "日本"]]
        let data = try? JSONEncoder().encode(replacement)
        XCTAssertNotNil(data)
        UserDefaults.standard.set(data, forKey: "transactionTags")
        XCTAssertEqual(TagStore.tags(for: transaction), ["旅行", "日本"])

        UserDefaults.standard.removeObject(forKey: "transactionTags")
        XCTAssertTrue(TagStore.tags(for: transaction).isEmpty)
    }

    func testExchangeRateCacheReflectsDirectWrite() {
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
        XCTAssertEqual(FeatureStore.exchangeRate(for: "USD"), 7.8, accuracy: 0.0001)
        var rates = FeatureStore.fallbackExchangeRates
        rates["USD"] = 8.1
        let data = try? JSONEncoder().encode(rates)
        XCTAssertNotNil(data)
        UserDefaults.standard.set(data, forKey: "exchangeRates")
        XCTAssertEqual(FeatureStore.exchangeRate(for: "USD"), 8.1, accuracy: 0.0001)
    }
}
