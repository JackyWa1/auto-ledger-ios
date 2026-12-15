import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Overnight round27 效能／數據完整性／私隱回歸測試：
/// - DB 開唔到唔再 fatalError：損壞 store 隔離保留、重置清
///   舊副本／隔離檔（現行庫保留）。
/// - 隱藏金額遮蔽全形數字／中文金額／TWD 等貨幣／金額行先。
/// - 備份損壞防護：大小上限、逐筆字串截斷、日期夾範圍、
///   截斷 JSON 一筆都唔還原。
/// - 10k 交易：搜尋篩選正確性、Widget 待確認快照封頂、
///   備份匯出→還原完整。
/// - PrivacyInfo：FileTimestamp 理由、PhotosorVideos 拼寫、
///   AudioData／Name 申報。
final class OvernightRound27PerfIntegrityPrivacyTests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "displayCurrency", "ledgerNames", "currentLedger",
        "hideBalances", "appLanguage", "exchangeRates"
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
        FeatureStore.ledgers = ["個人"]
        FeatureStore.currentLedger = "個人"
        UserDefaults.standard.set("zh-Hant", forKey: "appLanguage")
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

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        retainedContainers.append(container)
        let context = ModelContext(container)
        retainedContexts.append(context)
        return context
    }

    private func transaction(
        _ index: Int, merchant: String, amount: Int = 1000,
        status: TransactionStatus = .confirmed,
        category: ExpenseCategory = .dining,
        tags: String = "", createdAt: Date = Date()
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt, amountMinor: amount,
            currencyCode: "HKD", direction: .expense,
            merchant: merchant, category: category,
            fingerprint: "r27-\(index)", source: .manual,
            status: status, tags: tags)
    }

    // MARK: - DB 隔離／重置清理

    func testQuarantineMovesStoreTrioAndPreservesContents() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("r27-quarantine-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let store = dir.appendingPathComponent("default.store")
        try Data("main".utf8).write(to: store)
        try Data("wal".utf8).write(
            to: URL(fileURLWithPath: store.path + "-wal"))
        try Data("shm".utf8).write(
            to: URL(fileURLWithPath: store.path + "-shm"))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let quarantined = try XCTUnwrap(
            SharedModelContainer.quarantineStoreFiles(at: store, now: now))
        XCTAssertFalse(fm.fileExists(atPath: store.path))
        XCTAssertFalse(fm.fileExists(atPath: store.path + "-wal"))
        XCTAssertEqual(
            try Data(contentsOf: quarantined), Data("main".utf8))
        XCTAssertEqual(
            try Data(contentsOf: URL(
                fileURLWithPath: quarantined.path + "-wal")),
            Data("wal".utf8))
        XCTAssertTrue(quarantined.lastPathComponent
            .hasPrefix("default.store.corrupt-"))

        // 同一秒再隔離唔好覆蓋第一次嗰份。
        try Data("main2".utf8).write(to: store)
        let second = try XCTUnwrap(
            SharedModelContainer.quarantineStoreFiles(at: store, now: now))
        XCTAssertNotEqual(second.path, quarantined.path)
        XCTAssertEqual(
            try Data(contentsOf: quarantined), Data("main".utf8))

        // 主檔唔存在回 nil，唔好亂搬 sidecar。
        XCTAssertNil(SharedModelContainer.quarantineStoreFiles(
            at: dir.appendingPathComponent("nope.store"), now: now))
    }

    func testPurgeStaleStoreFilesKeepsActiveAndUnrelated() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("r27-purge-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let names = [
            "default.store", "default.store-wal", "default.store-shm",
            "default.store.corrupt-123", "default.store.corrupt-123-wal",
            "default.store.migrating", "default.store-wal.migrating",
            "keep.txt"
        ]
        for name in names {
            try Data(name.utf8).write(
                to: dir.appendingPathComponent(name))
        }
        SharedModelContainer.purgeStaleStoreFiles(
            in: [dir],
            keeping: dir.appendingPathComponent("default.store"))
        let remaining = Set(try fm.contentsOfDirectory(atPath: dir.path))
        XCTAssertEqual(remaining, [
            "default.store", "default.store-wal",
            "default.store-shm", "keep.txt"
        ])

        // 冇現行庫（記憶體模式）：成份清走，keep.txt 唔掂。
        SharedModelContainer.purgeStaleStoreFiles(
            in: [dir], keeping: nil)
        XCTAssertEqual(
            Set(try fm.contentsOfDirectory(atPath: dir.path)),
            ["keep.txt"])
    }

    // MARK: - 隱藏金額遮蔽

    func testMaskedRawMessageFullWidthAndChineseAmounts() {
        let raw = "消費 ＨＫＤ １２８．００ 結餘 ５，０００ 卡尾號 １２３４"
        let masked = FeatureStore.maskedRawMessageText(raw, hideBalances: true)
        XCTAssertFalse(masked.contains("１２８"))
        XCTAssertFalse(masked.contains("５，０００"))
        XCTAssertFalse(masked.contains("１２３４"))
        XCTAssertTrue(masked.contains("消費"))

        // 中文金額遮、商戶名「一田」唔好誤遮。
        let chinese = FeatureStore.maskedRawMessageText(
            "港幣一百二十八元 一田超市", hideBalances: true)
        XCTAssertFalse(chinese.contains("一百二十八"))
        XCTAssertTrue(chinese.contains("一田超市"))

        // 關閉隱藏原樣顯示。
        XCTAssertEqual(
            FeatureStore.maskedRawMessageText(raw, hideBalances: false), raw)
    }

    func testMaskedTextCurrencyFormsAndBareNumbers() {
        XCTAssertEqual(
            FeatureStore.maskedText("總額 TWD 1,000.00・2 人",
                               hideBalances: true),
            "總額 ****・2 人")
        XCTAssertEqual(
            FeatureStore.maskedText("總額 ＨＫＤ １，０００．００",
                               hideBalances: true),
            "總額 ****")
        XCTAssertEqual(
            FeatureStore.maskedText("128.00 HKD", hideBalances: true), "****")
        XCTAssertEqual(
            FeatureStore.maskedText("128元", hideBalances: true), "****")
        // 裸數字（筆數／日期）唔係金額，保留。
        XCTAssertEqual(
            FeatureStore.maskedText("共 3 筆，2026年12月12日",
                               hideBalances: true),
            "共 3 筆，2026年12月12日")
        XCTAssertEqual(
            FeatureStore.maskedText("TWD 1,000.00", hideBalances: false),
            "TWD 1,000.00")
    }

    // MARK: - 備份損壞防護

    // Round104：restore 係 @MainActor（CI v4.1.135 annotations 實證）
    @MainActor
    func testOversizedBackupRejectedBeforeDecode() throws {
        let oversized = Data(
            count: BackupHelper.maxBackupDataBytes + 1)
        XCTAssertNil(BackupHelper.decodeBackupFile(data: oversized))
        let context = try makeContext()
        let message = BackupHelper.restore(
            data: oversized, context: context, mode: .merge)
        XCTAssertTrue(message.contains("太大") || message.contains("too large"),
                      message)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 0)
    }

    func testSanitizedBackupItemCapsStringsAndClampsDates() {
        var item = TransactionBackup(
            createdAt: Date(timeIntervalSince1970: 9_999_999_999),
            amountMinor: 100, currencyCode: "HKD",
            directionRaw: "expense",
            merchant: String(repeating: "商", count: 5000),
            categoryRaw: "dining", fingerprint: String(
                repeating: "f", count: 2000),
            needsReview: false,
            sourceRaw: "manual", statusRaw: "confirmed",
            accountName: "現金", note: "", ledgerName: "個人",
            customCategoryName: "", splitInfo: "", cashbackMinor: 0)
        item.note = String(repeating: "備", count: 9000)
        item.rawMessage = String(repeating: "訊", count: 9000)
        item.trashedAt = Date(timeIntervalSince1970: -9_999_999_999)
        let reference = Date(timeIntervalSince1970: 1_800_000_000)
        let cleaned = BackupHelper.sanitizedBackupItem(
            item, reference: reference)
        XCTAssertEqual(cleaned.merchant.count, 500)
        XCTAssertEqual(cleaned.note.count, 4000)
        XCTAssertEqual(cleaned.rawMessage?.count, 4000)
        // Round151：超長指紋改 hash 身份唔再截斷（截斷
        // 會令 512 字之後唔同嘅兩筆撞身份）。
        XCTAssertTrue(cleaned.fingerprint.hasPrefix("backup-long-"))
        XCTAssertLessThanOrEqual(cleaned.fingerprint.count, 512)
        XCTAssertLessThanOrEqual(
            cleaned.createdAt,
            reference.addingTimeInterval(5 * 365.25 * 86_400))
        XCTAssertEqual(
            cleaned.trashedAt, Date(timeIntervalSince1970: 0))
    }

    @MainActor
    func testTruncatedAndMalformedBackupRestoresNothing() throws {
        let context = try makeContext()
        context.insert(transaction(1, merchant: "原有"))
        try context.save()
        let good = try XCTUnwrap(BackupHelper.makeBackupData(
            transactions: [transaction(2, merchant: "備份")]))
        let truncated = good.prefix(good.count / 2)
        let message = BackupHelper.restore(
            data: Data(truncated), context: context, mode: .merge)
        XCTAssertTrue(message.contains("冇還原") || message.contains("nothing"),
                      message)
        let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.merchant, "原有")

        // 一筆交易欄位型別錯：成份拒絕、唔好還原一半。
        let malformed = Data("""
        {"version":4,"exportedAt":"2026-12-15T00:00:00Z","ledgers":[],\
        "transactions":[{"createdAt":"2026-12-15T00:00:00Z",\
        "amountMinor":"唔係數字","currencyCode":"HKD",\
        "directionRaw":"expense","merchant":"壞","categoryRaw":"dining",\
        "fingerprint":"bad-1","sourceRaw":"manual",\
        "statusRaw":"confirmed"}]}
        """.utf8)
        _ = BackupHelper.restore(
            data: malformed, context: context, mode: .merge)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 1)
    }

    // MARK: - 10k 效能／正確性

    func testTenThousandSearchFilterCorrectness() {
        let merchants = ["麥當勞", "一田超市", "港鐵", "星巴克", "7-Eleven"]
        let categories: [ExpenseCategory] = [
            .dining, .shopping, .transport, .dining, .shopping
        ]
        var rows: [LedgerTransaction] = []
        rows.reserveCapacity(10_000)
        for index in 0..<10_000 {
            rows.append(transaction(
                index, merchant: merchants[index % merchants.count],
                amount: 100 + index % 900,
                category: categories[index % categories.count],
                tags: index % 7 == 0 ? "公司" : ""))
        }
        var tagCalls = 0
        let result = LedgerFilter.apply(
            rows, searchText: "麥當勞", category: LedgerFilter.all,
            account: LedgerFilter.all,
            directionLabel: LedgerFilter.all, tag: "公司",
            tagsFor: { row in
                tagCalls += 1
                return TagStore.tags(for: row)
            },
            includeAmount: false)
        let expected = rows.filter {
            $0.merchant == "麥當勞" && $0.tags == "公司"
        }
        XCTAssertEqual(result.count, expected.count)
        XCTAssertEqual(
            result.map(\.fingerprint), expected.map(\.fingerprint))
        // tagsFor 逐筆最多 call 一次（以前標籤＋搜尋 call 兩次）。
        XCTAssertLessThanOrEqual(tagCalls, rows.count)
    }

    func testWidgetFiguresCapsPendingSnapshotAtTenThousand() {
        let now = Date()
        var rows: [LedgerTransaction] = []
        rows.reserveCapacity(10_000)
        for index in 0..<10_000 {
            rows.append(transaction(
                index, merchant: "商戶\(index % 50)",
                amount: 1000,
                status: index < 6000 ? .pending : .confirmed,
                createdAt: now.addingTimeInterval(
                    -Double(10_000 - index))))
        }
        let figures = WidgetSnapshot.figures(
            transactions: rows, reference: now)
        XCTAssertEqual(figures.pendingCount, 6000)
        XCTAssertEqual(
            figures.pendingItems.count,
            WidgetSnapshot.maxPendingSnapshotItems)
        // FIFO：最舊待確認排先（widget 逐筆確認次序唔變）。
        XCTAssertEqual(figures.pendingItems.first?.merchant, "商戶0")
    }

    @MainActor
    func testTenThousandBackupRoundTrip() throws {
        var rows: [LedgerTransaction] = []
        rows.reserveCapacity(10_000)
        for index in 0..<10_000 {
            rows.append(transaction(
                index, merchant: "商戶\(index % 100)",
                amount: 100 + index % 5000))
        }
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: rows))
        XCTAssertLessThan(data.count, BackupHelper.maxBackupDataBytes)
        let context = try makeContext()
        _ = BackupHelper.restore(data: data, context: context, mode: .merge)
        let restored = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(restored.count, 10_000)
        XCTAssertEqual(
            restored.reduce(0) { $0 + $1.amountMinor },
            rows.reduce(0) { $0 + $1.amountMinor })
        // 再還原同一份：指紋去重，唔好變 20k。
        _ = BackupHelper.restore(data: data, context: context, mode: .merge)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<LedgerTransaction>()).count,
            10_000)
    }

    func testMerchantAliasFieldsReverseLookup() {
        let fields = DuplicateDetector.searchAliasFields(for: "McDonald's")
        XCTAssertTrue(fields.contains("麥當勞"), "\(fields)")
        let chinese = DuplicateDetector.searchAliasFields(for: "麥當勞")
        XCTAssertTrue(
            chinese.contains { $0.lowercased().contains("mcdonald") },
            "\(chinese)")
        // 未知商戶：得返自己正規化名，唔好亂配 alias。
        XCTAssertEqual(
            DuplicateDetector.searchAliasFields(for: "不存在嘅商戶xyz"),
            ["不存在嘅商戶xyz"])
    }

    // MARK: - Privacy manifest

    func testPrivacyManifestDeclarations() throws {
        let url = Bundle.main.url(
            forResource: "PrivacyInfo", withExtension: "xcprivacy")
            ?? Bundle(for: LedgerTransaction.self).url(
                forResource: "PrivacyInfo", withExtension: "xcprivacy")
        let manifestURL = try XCTUnwrap(
            url, "PrivacyInfo.xcprivacy 唔喺 app bundle 入面")
        let data = try Data(contentsOf: manifestURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any])
        let accessed = try XCTUnwrap(
            plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let fileTimestamp = accessed.first {
            $0["NSPrivacyAccessedAPIType"] as? String
                == "NSPrivacyAccessedAPICategoryFileTimestamp"
        }
        XCTAssertEqual(
            fileTimestamp?["NSPrivacyAccessedAPITypeReasons"]
                as? [String],
            ["C617.1"])
        let collected = try XCTUnwrap(
            plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let types = Set(collected.compactMap {
            $0["NSPrivacyCollectedDataType"] as? String
        })
        // Apple 拼寫係 PhotosorVideos（細寫 o）；舊拼寫會俾
        // 審核當未知類型。
        XCTAssertTrue(types.contains(
            "NSPrivacyCollectedDataTypePhotosorVideos"), "\(types)")
        XCTAssertFalse(types.contains(
            "NSPrivacyCollectedDataTypePhotosOrVideos"))
        XCTAssertTrue(types.contains(
            "NSPrivacyCollectedDataTypeAudioData"), "\(types)")
        XCTAssertTrue(types.contains(
            "NSPrivacyCollectedDataTypeName"), "\(types)")
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
    }
}
