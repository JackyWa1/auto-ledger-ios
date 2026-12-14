import XCTest
@testable import AutoLedgerHK

/// Overnight round8：效能／資料完整性審計回歸測試。
/// - Formatter 快取輸出同逐次新建一致（唔同小數位／pattern 交錯唔串）。
/// - 金額總額飽和加法、Int.min 顯示唔 crash。
/// - 匯率合併表快取：直接寫 defaults 即刻失效、部份表補 fallback。
/// - Widget figures 最近 3 筆 top-3 插入同全表排序等價（同時間
///   fingerprint tie-break）。
/// - SwiftData store 遷移 copy 原子化：暫存檔清走、冇 sidecar
///   唔留舊 wal、內容一致。
/// - inCurrentLedger 身份比對（currentLedger 只讀一次係效能，
///   結果要同逐筆 filter 一樣）。
final class OvernightRound8PerfDataIntegrityTests: XCTestCase {

    private var savedExchangeRates: Data?
    private var savedDisplayCurrency: String?
    private var savedLedgerNames: [String]?
    private var savedCurrentLedger: String?

    override func setUp() {
        super.setUp()
        savedExchangeRates = UserDefaults.standard.data(forKey: "exchangeRates")
        savedDisplayCurrency = UserDefaults.standard.string(forKey: "displayCurrency")
        savedLedgerNames = UserDefaults.standard.stringArray(forKey: "ledgerNames")
        savedCurrentLedger = UserDefaults.standard.string(forKey: "currentLedger")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        restore(savedExchangeRates, key: "exchangeRates")
        restore(savedDisplayCurrency, key: "displayCurrency")
        restore(savedLedgerNames, key: "ledgerNames")
        restore(savedCurrentLedger, key: "currentLedger")
        super.tearDown()
    }

    private func restore<T>(_ value: T?, key: String) {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func tx(
        amountMinor: Int = 10000,
        merchant: String = "商戶",
        fingerprint: String,
        createdAt: Date,
        status: TransactionStatus = .confirmed,
        ledgerName: String = "個人"
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt, amountMinor: amountMinor,
            currencyCode: "HKD", direction: .expense, merchant: merchant,
            category: .dining, fingerprint: fingerprint, source: .manual,
            status: status, accountName: "現金")
        transaction.ledgerName = ledgerName
        return transaction
    }

    // MARK: - 飽和加法／Int.min

    func testSaturatingAddMinor() {
        XCTAssertEqual(FeatureStore.saturatingAddMinor(100, 250), 350)
        XCTAssertEqual(FeatureStore.saturatingAddMinor(-100, -250), -350)
        XCTAssertEqual(FeatureStore.saturatingAddMinor(Int.max, 1), Int.max)
        XCTAssertEqual(FeatureStore.saturatingAddMinor(Int.min, -1), Int.min)
        XCTAssertEqual(FeatureStore.saturatingAddMinor(Int.max, Int.max), Int.max)
        XCTAssertEqual(
            FeatureStore.saturatingAddMinor(
                FeatureStore.maxConvertedMinor, FeatureStore.maxConvertedMinor),
            2 * FeatureStore.maxConvertedMinor)
    }

    func testIntMinDisplayDoesNotCrash() {
        // 以前 signedHKD／display 對 Int.min 取負直接 overflow crash。
        XCTAssertTrue(LedgerFormat.signedHKD(Int.min).hasPrefix("-$"))
        XCTAssertTrue(LedgerFormat.display(Int.min).hasPrefix("-HKD "))
        XCTAssertEqual(LedgerFormat.magnitudeMinor(Int.min), Int.max)
        XCTAssertEqual(LedgerFormat.magnitudeMinor(-123), 123)
        XCTAssertEqual(LedgerFormat.signedHKD(-12345), "-$123.45")
        XCTAssertEqual(LedgerFormat.display(-12345), "-HKD 123.45")
    }

    // MARK: - Formatter 快取

    func testFormatterCacheMatchesFreshFormatters() {
        // 交錯唔同小數位，確保快取 key 冇串（JPY 零位／HKD 兩位／
        // KWD 三位）。
        for _ in 0..<3 {
            XCTAssertEqual(
                LedgerTransaction.format(amountMinor: 12345, currencyCode: "HKD"),
                "HKD 123.45")
            // 千分位跟裝置 locale，同新建 formatter 對數唔寫死。
            let jpyFresh = NumberFormatter()
            jpyFresh.numberStyle = .decimal
            jpyFresh.minimumFractionDigits = 0
            jpyFresh.maximumFractionDigits = 0
            XCTAssertEqual(
                LedgerTransaction.format(amountMinor: 12800, currencyCode: "JPY"),
                "JPY " + (jpyFresh.string(from: NSNumber(value: 12800)) ?? ""))
            XCTAssertEqual(
                LedgerTransaction.format(amountMinor: 10000, currencyCode: "KWD"),
                "KWD 10.000")
            XCTAssertEqual(LedgerFormat.hkd(12345), "$123.45")
        }
        // 日期：同新建 formatter 對數（同一 locale／時區）。
        let date = Calendar.current.date(
            from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        XCTAssertEqual(LedgerFormat.monthKey(date), "2026-12")
        XCTAssertEqual(LedgerFormat.timeText(date), "12:00")
        let fresh = DateFormatter()
        fresh.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "zh_HK")
        fresh.dateFormat = "EEEE"
        XCTAssertEqual(LedgerFormat.dayTitle(date), fresh.string(from: date))
        // 重複 call 結果穩定。
        XCTAssertEqual(LedgerFormat.dateTimeText(date), LedgerFormat.dateTimeText(date))
    }

    func testNormalizedCurrencyCode() {
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode("HKD"), "HKD")
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode(" jpy "), "JPY")
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode("kwd"), "KWD")
        XCTAssertEqual(CurrencyMinorUnits.normalizedCode(""), "")
        XCTAssertEqual(CurrencyMinorUnits.exponent(for: "JPY"), 0)
        XCTAssertEqual(CurrencyMinorUnits.exponent(for: " kwd "), 3)
        XCTAssertEqual(CurrencyMinorUnits.exponent(for: "HKD"), 2)
    }

    // MARK: - 匯率合併快取

    func testMergedExchangeRatesCacheInvalidatesOnDirectWrite() throws {
        // 部份表：USD 用儲存值，其餘補 fallback。
        var data = try JSONEncoder().encode(["USD": 8.1])
        UserDefaults.standard.set(data, forKey: "exchangeRates")
        XCTAssertEqual(FeatureStore.exchangeRates["USD"] ?? 0, 8.1, accuracy: 0.0001)
        XCTAssertEqual(
            FeatureStore.exchangeRates["JPY"] ?? 0,
            FeatureStore.fallbackExchangeRates["JPY"] ?? -1, accuracy: 0.0001)
        // 重讀（行快取）結果一樣。
        XCTAssertEqual(FeatureStore.exchangeRate(for: "USD"), 8.1, accuracy: 0.0001)
        // 直接寫 defaults（還原／測試路徑）即刻失效，唔讀舊快取。
        data = try JSONEncoder().encode(["USD": 9.0, " jpy ": 0.06])
        UserDefaults.standard.set(data, forKey: "exchangeRates")
        XCTAssertEqual(FeatureStore.exchangeRate(for: "USD"), 9.0, accuracy: 0.0001)
        XCTAssertEqual(FeatureStore.exchangeRate(for: "JPY"), 0.06, accuracy: 0.0001)
        // 刪走儲存表返 fallback。
        UserDefaults.standard.removeObject(forKey: "exchangeRates")
        XCTAssertEqual(
            FeatureStore.exchangeRate(for: "USD"),
            FeatureStore.fallbackExchangeRates["USD"] ?? -1, accuracy: 0.0001)
    }

    // MARK: - Widget figures top-3

    func testFiguresRecentTopThreeMatchesFullSort() {
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        let base = Date(timeIntervalSince1970: 1_767_000_000)
        // 同時間多筆靠 fingerprint 定序；未來日期唔入最近清單。
        let specs: [(offset: TimeInterval, fingerprint: String)] = [
            (0, "fp-b"), (0, "fp-a"), (0, "fp-c"), (-3600, "fp-z"),
            (3600, "fp-future"), (-7200, "fp-y"), (0, "fp-a2")
        ]
        let transactions = specs.enumerated().map { index, spec in
            tx(merchant: "M\(index)", fingerprint: spec.fingerprint,
               createdAt: base.addingTimeInterval(spec.offset))
        }
        let figures = WidgetSnapshot.figures(
            transactions: transactions, reference: base)
        // 全表排序（createdAt 倒序、fingerprint 正序）頭 3：
        // fp-a、fp-a2、fp-b（同時間組），fp-c 第 4 唔入。
        XCTAssertEqual(
            figures.recentItems.map { $0.merchant }, ["M1", "M6", "M0"])
    }

    func testInCurrentLedgerIdentityMatching() {
        FeatureStore.ledgers = ["Family"]
        FeatureStore.currentLedger = "Family"
        let now = Date()
        let mine = tx(fingerprint: "r8-1", createdAt: now, ledgerName: " family ")
        let fullWidth = tx(fingerprint: "r8-2", createdAt: now, ledgerName: "Ｆａｍｉｌｙ")
        let other = tx(fingerprint: "r8-3", createdAt: now, ledgerName: "生意")
        let result = FeatureStore.inCurrentLedger([mine, other, fullWidth])
        XCTAssertEqual(result.map { $0.fingerprint }, ["r8-1", "r8-2"])
        XCTAssertTrue(FeatureStore.ledgerMatches("個人", "個人"))
        XCTAssertFalse(FeatureStore.ledgerMatches("  ", "  "))
        XCTAssertFalse(FeatureStore.ledgerMatches("", ""))
    }

    // MARK: - Store 遷移 copy

    func testCopyLegacyStoreFilesAtomicAndCleansSidecars() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("round8-migration-\(UUID().uuidString)")
        let legacyDir = root.appendingPathComponent("legacy")
        let groupDir = root.appendingPathComponent("group")
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: groupDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let legacy = legacyDir.appendingPathComponent("default.store")
        let group = groupDir.appendingPathComponent("default.store")
        try Data("main-store".utf8).write(to: legacy)
        try Data("wal-data".utf8).write(
            to: URL(fileURLWithPath: legacy.path + "-wal"))
        // 舊 store 冇 -shm；目的地有上次殘留 -shm 同 .migrating
        // 暫存檔，搬完唔可以留低配新主檔。
        try Data("stale-shm".utf8).write(
            to: URL(fileURLWithPath: group.path + "-shm"))
        try Data("stale-tmp".utf8).write(
            to: URL(fileURLWithPath: group.path + ".migrating"))

        try SharedModelContainer.copyLegacyStoreFiles(
            from: legacy, to: group, fileManager: fm)

        XCTAssertEqual(
            try String(contentsOf: group, encoding: .utf8), "main-store")
        XCTAssertEqual(
            try String(
                contentsOf: URL(fileURLWithPath: group.path + "-wal"),
                encoding: .utf8),
            "wal-data")
        XCTAssertFalse(fm.fileExists(atPath: group.path + "-shm"))
        for suffix in ["", "-wal", "-shm"] {
            XCTAssertFalse(
                fm.fileExists(atPath: group.path + suffix + ".migrating"),
                "暫存檔要清走：\(suffix)")
        }
    }
}
