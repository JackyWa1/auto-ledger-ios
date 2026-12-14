import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round90 capture/dedup fuzz6（本地未 push）：新角度。
/// - 捷徑日期變體：fractional ISO／中文上午下午／epoch
///   小數／時區後綴以前 parse 唔到用而家時間。
/// - 訂閱合併跨午夜：23:55 自動產生＋00:05 銀行通知
///   以前唔同曆日唔合併，變兩筆待確認。
/// - auto-confirm 門檻浮點邊界（0.29*100=28.999…）、
///   信任商戶零／負金額、未知貨幣估匯率放行。
/// - Watch 同 ID 同額唔同商戶俾當重試丟棄；記錄成功
///   通知 identifier 極端日期 overflow。
final class OvernightRound90CaptureDedupFuzz6Tests: XCTestCase {

    private var retainedContainers: [ModelContainer] = []
    private var retainedContexts: [ModelContext] = []
    private var savedTrusted: [String] = []
    private var savedThreshold: Double = 0

    override func setUp() {
        super.setUp()
        savedTrusted = FeatureStore.trustedMerchants
        savedThreshold = FeatureStore.autoConfirmThresholdHKD
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 0
    }

    override func tearDown() {
        FeatureStore.trustedMerchants = savedTrusted
        FeatureStore.autoConfirmThresholdHKD = savedThreshold
        retainedContexts.removeAll()
        retainedContainers.removeAll()
        super.tearDown()
    }

    private func txn(
        _ createdAt: Date,
        merchant: String,
        amountMinor: Int = 6800,
        fingerprint: String = UUID().uuidString,
        sender: String? = nil
    ) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
            category: .dining,
            sender: sender,
            fingerprint: fingerprint,
            source: .shortcut,
            status: .pending,
            accountName: "信用卡"
        )
    }

    @MainActor
    private func makeContext(
        inserting existing: [LedgerTransaction]
    ) throws -> ModelContext {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(
                isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        retainedContainers.append(container)
        retainedContexts.append(context)
        for transaction in existing { context.insert(transaction) }
        try context.save()
        return context
    }

    private func localDate(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int, _ minute: Int
    ) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components)!
    }

    // MARK: - 捷徑日期變體

    func testShortcutDateFractionalISOAndEpochDecimal() {
        let fractional = TransactionImporter.parseShortcutDate(
            "2026-12-13T01:46:00.123+08:00")
        XCTAssertNotNil(fractional)
        XCTAssertEqual(
            fractional!.timeIntervalSince1970,
            1_797_097_560.123, accuracy: 0.001)
        XCTAssertNotNil(TransactionImporter.parseShortcutDate(
            "2026-12-13T01:46:00.123Z"))
        let epochDecimal = TransactionImporter.parseShortcutDate(
            "1797000000.5")
        XCTAssertEqual(
            epochDecimal?.timeIntervalSince1970, 1_797_000_000.5)
        // 位數唔啱嘅小數唔當 epoch（金額唔好變日期）。
        XCTAssertNil(TransactionImporter.parseShortcutDate(
            "12345678.5"))
        XCTAssertNil(TransactionImporter.parseShortcutDate(
            "1797000000."))
    }

    func testShortcutDateChineseAMPM() {
        let afternoon = TransactionImporter.parseShortcutDate(
            "2026年12月13日 下午1:46")
        XCTAssertEqual(
            afternoon, localDate(2026, 12, 13, 13, 46))
        let morning = TransactionImporter.parseShortcutDate(
            "13/12/2026 上午1:46")
        XCTAssertEqual(morning, localDate(2026, 12, 13, 1, 46))
        let hkAfternoon = TransactionImporter.parseShortcutDate(
            "13/12/2026 下午1:46")
        XCTAssertEqual(
            hkAfternoon, localDate(2026, 12, 13, 13, 46))
        // 唔存在嘅日期照舊拒絕，唔滾去下個月。
        XCTAssertNil(TransactionImporter.parseShortcutDate(
            "2026年2月31日 下午1:46"))
    }

    func testShortcutDateTimezoneSuffixAndEnglishVariants() {
        let plus0800 = TransactionImporter.parseShortcutDate(
            "2026-12-13 01:46:00 +0800")
        XCTAssertEqual(
            plus0800?.timeIntervalSince1970, 1_797_097_560)
        let plusColon = TransactionImporter.parseShortcutDate(
            "2026-12-13 01:46:00 +08:00")
        XCTAssertEqual(
            plusColon?.timeIntervalSince1970, 1_797_097_560)
        XCTAssertEqual(
            TransactionImporter.parseShortcutDate(
                "Dec 13, 2026 at 1:46 PM"),
            localDate(2026, 12, 13, 13, 46))
        XCTAssertEqual(
            TransactionImporter.parseShortcutDate(
                "13 Dec 2026, 01:46"),
            localDate(2026, 12, 13, 1, 46))
    }

    // MARK: - 訂閱合併跨午夜

    func testSubscriptionMergeTimingAcrossMidnight() {
        let lateEvening = localDate(2026, 12, 13, 23, 55)
        let afterMidnight = localDate(2026, 12, 14, 0, 5)
        XCTAssertTrue(TransactionImporter.isSubscriptionMergeTiming(
            existing: lateEvening, candidate: afterMidnight))
        XCTAssertTrue(TransactionImporter.isSubscriptionMergeTiming(
            existing: afterMidnight, candidate: lateEvening))
        // 跨午夜但相隔超過 2 小時：隔日第二筆，唔合。
        XCTAssertFalse(TransactionImporter.isSubscriptionMergeTiming(
            existing: localDate(2026, 12, 13, 21, 0),
            candidate: localDate(2026, 12, 14, 0, 30)))
        // 同曆日相隔幾耐都照舊合（自動產生時間係開 app 嗰刻）。
        XCTAssertTrue(TransactionImporter.isSubscriptionMergeTiming(
            existing: localDate(2026, 12, 13, 0, 5),
            candidate: localDate(2026, 12, 13, 23, 55)))
        // 壞日期唔合。
        XCTAssertFalse(TransactionImporter.isSubscriptionMergeTiming(
            existing: Date(timeIntervalSince1970: .nan),
            candidate: afterMidnight))
    }

    @MainActor
    func testSubscriptionMergeAcrossMidnight() throws {
        let generated = txn(
            localDate(2026, 12, 13, 23, 55),
            merchant: "Hutchison",
            fingerprint: "recurring-rule1-2026-12")
        let candidate = txn(
            localDate(2026, 12, 14, 0, 5),
            merchant: "Hutchison", sender: "HSBC")
        let context = try makeContext(inserting: [generated])
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: candidate),
            .duplicate)
    }

    @MainActor
    func testSubscriptionNoMergeAcrossMidnightBeyondTwoHours()
        throws {
        let generated = txn(
            localDate(2026, 12, 13, 21, 0),
            merchant: "Hutchison",
            fingerprint: "recurring-rule1-2026-12")
        let candidate = txn(
            localDate(2026, 12, 14, 0, 30),
            merchant: "Hutchison", sender: "HSBC")
        let context = try makeContext(inserting: [generated])
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: candidate))
    }

    @MainActor
    func testSubscriptionSweepAcrossMidnight() throws {
        let generated = txn(
            localDate(2026, 12, 13, 23, 55),
            merchant: "Hutchison",
            fingerprint: "recurring-rule1-2026-12")
        let bank = txn(
            localDate(2026, 12, 14, 0, 5),
            merchant: "Hutchison", sender: "HSBC")
        let context = try makeContext(inserting: [generated, bank])
        TransactionImporter.mergeExistingSubscriptionDuplicates(
            context: context)
        // 兩筆合併成一筆，輸嗰筆入垃圾桶。
        XCTAssertTrue(generated.isTrashed != bank.isTrashed)
    }

    // MARK: - auto-confirm 門檻

    func testAutoConfirmThresholdFloatBoundary() {
        FeatureStore.autoConfirmThresholdHKD = 0.29
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 29,
            currencyCode: "HKD"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 30,
            currencyCode: "HKD"))
        FeatureStore.autoConfirmThresholdHKD = 19.99
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 1999,
            currencyCode: "HKD"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 2000,
            currencyCode: "HKD"))
    }

    func testAutoConfirmTrustedMerchantZeroOrNegativeAmount() {
        FeatureStore.trustedMerchants = ["麥當勞"]
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 0,
            currencyCode: "HKD"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: -6800,
            currencyCode: "HKD"))
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 6800,
            currencyCode: "HKD"))
    }

    func testAutoConfirmUnknownCurrencyNoThresholdGuess() {
        FeatureStore.autoConfirmThresholdHKD = 100
        // XXX 匯率係 1.0 佔位估算，唔可以靠估放行自動確認。
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 5000,
            currencyCode: "XXX"))
        // 識得嘅外幣照舊折合比較（USD 10 ≈ HKD 78 < 100）。
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 1000,
            currencyCode: "USD"))
        // 信任商戶唔受未知貨幣影響（用戶自己揀嘅商戶）。
        FeatureStore.trustedMerchants = ["麥當勞"]
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "麥當勞", amountMinor: 5000,
            currencyCode: "XXX"))
    }

    // MARK: - Watch 重試身份／通知 identifier／商戶封頂

    func testWatchRetryMatchRequiresSameMerchant() {
        XCTAssertTrue(WatchExpensePayload.isRetryMatch(
            existingAmountMinor: 6800,
            existingCurrencyCode: "HKD",
            existingMerchant: "麥當勞",
            amountMinor: 6800, currencyCode: "HKD",
            merchant: "麦当劳"))
        XCTAssertFalse(WatchExpensePayload.isRetryMatch(
            existingAmountMinor: 6800,
            existingCurrencyCode: "HKD",
            existingMerchant: "麥當勞",
            amountMinor: 6800, currencyCode: "HKD",
            merchant: "百佳"))
        XCTAssertFalse(WatchExpensePayload.isRetryMatch(
            existingAmountMinor: 6800,
            existingCurrencyCode: "HKD",
            existingMerchant: "麥當勞",
            amountMinor: 6900, currencyCode: "HKD",
            merchant: "麥當勞"))
    }

    func testRecordSuccessIdentifierClampsExtremeDate() {
        let extreme = RecordSuccessToast.notificationIdentifier(
            fingerprint: "abc",
            createdAt: Date(timeIntervalSince1970: 1e19))
        XCTAssertEqual(extreme, "record-success-abc-\(Int.max)")
        let nan = RecordSuccessToast.notificationIdentifier(
            fingerprint: "abc",
            createdAt: Date(timeIntervalSince1970: .nan))
        XCTAssertEqual(nan, "record-success-abc-0")
        let normal = RecordSuccessToast.notificationIdentifier(
            fingerprint: "abc",
            createdAt: Date(timeIntervalSince1970: 1_797_000_000))
        XCTAssertEqual(normal, "record-success-abc-1797000000")
    }

    func testShortcutMerchantCappedAtSixty() {
        let longName = String(repeating: "麥", count: 100)
        let merchant = TransactionImporter.shortcutMerchant(
            merchant: longName, name: nil,
            title: nil, subtitle: nil, app: nil)
        XCTAssertEqual(merchant.count, 60)
    }
}
