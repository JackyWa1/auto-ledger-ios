import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round171 capture／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round163／167 之外新邊界）：
/// - 合併備註逐段去重（子串唔當已存在）＋負數
///   hkd／cashback keeper 唔擋 loser 真值；
/// - 備份衍生指紋小數秒計毫秒，舊秒版身份後備查；
/// - 月結單 CSV 指紋 v5 金額欄包貨幣標記；
/// - Widget 定序分 nil／空字串＋同大小收據內容；
/// - Watch 超過 500 字商戶 fingerprint 包全名 hash；
/// - 通知身份分 nil／空字串＋收據中段抽樣。
final class OvernightRound171CaptureBackupCSVWidgetWatchNotificationTests:
    XCTestCase {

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

    private func txn(
        _ createdAt: Date,
        merchant: String = "Shop",
        amountMinor: Int = 1000,
        fingerprint: String,
        status: TransactionStatus = .pending
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
            category: .other,
            fingerprint: fingerprint,
            source: .shortcut,
            status: status,
            accountName: "現金")
        transaction.ledgerName = "個人"
        return transaction
    }

    // MARK: - Capture 備註子串／負數 keeper

    @MainActor
    func testTransferMergedFieldsNoteSegmentAndNegativeKeeper() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let keeper = txn(date, fingerprint: "r171-keeper")
        keeper.note = "旅行團"
        keeper.hkdMinor = -500
        keeper.cashbackMinor = -10
        let loser = txn(date, fingerprint: "r171-loser")
        loser.note = "旅行"
        loser.hkdMinor = 6800
        loser.cashbackMinor = 68

        _ = TransactionImporter.transferMergedFields(
            keeper: keeper, loser: loser)

        // 「旅行」係「旅行團」子串但唔係同一段，唔可以丟。
        XCTAssertEqual(keeper.note, "旅行團・旅行")
        XCTAssertEqual(keeper.hkdMinor, 6800)
        XCTAssertEqual(keeper.cashbackMinor, 68)
        // 同一段再搬唔重複；正值 keeper 唔俾蓋走。
        _ = TransactionImporter.transferMergedFields(
            keeper: keeper, loser: loser)
        XCTAssertEqual(keeper.note, "旅行團・旅行")
        XCTAssertEqual(keeper.hkdMinor, 6800)
    }

    // MARK: - Backup 衍生指紋小數秒

    @MainActor
    func testRestoreFractionalSecondDerivedTwinsBothKept()
        throws {
        let context = try makeContext()
        func itemJSON(_ fraction: String) -> String {
            """
            {"createdAt":"2026-12-01T09:00:00.\(fraction)+08:00",
             "amountMinor":6800,"currencyCode":"HKD",
             "directionRaw":"expense","merchant":"麥當勞",
             "categoryRaw":"餐飲","needsReview":false,
             "sourceRaw":"manual","statusRaw":"confirmed",
             "accountName":"現金","note":"","ledgerName":"個人",
             "customCategoryName":"","splitInfo":"",
             "cashbackMinor":0}
            """
        }
        let json = """
        {"version":4,"transactions":[\(itemJSON("100")),\(itemJSON("900"))]}
        """
        let data = Data(json.utf8)
        _ = BackupHelper.restore(
            data: data, context: context, mode: .merge)
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        // 同一份再還原：兩筆都對得返，唔變 4 筆。
        _ = BackupHelper.restore(
            data: data, context: context, mode: .merge)
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
    }

    @MainActor
    func testRestoreFractionalMatchesLegacyDerivedIdentity()
        throws {
        let context = try makeContext()
        // 舊版入庫嗰筆：指紋係秒版衍生身份。
        let item = TransactionBackup(
            createdAt: Date(
                timeIntervalSince1970: 1_797_000_000.1),
            amountMinor: 6800, currencyCode: "HKD",
            directionRaw: "expense", merchant: "麥當勞",
            categoryRaw: "餐飲", fingerprint: "",
            needsReview: false, sourceRaw: "manual",
            statusRaw: "confirmed", accountName: "現金",
            note: "", ledgerName: "個人",
            customCategoryName: "", splitInfo: "",
            cashbackMinor: 0)
        let legacy = BackupHelper.legacyRestoredFingerprint(
            for: item)
        let current = BackupHelper.restoredFingerprint(
            for: item)
        XCTAssertNotEqual(legacy, current)
        let existing = txn(
            item.createdAt, merchant: "麥當勞",
            amountMinor: 6800, fingerprint: legacy,
            status: .confirmed)
        context.insert(existing)
        try context.save()

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime,
                                   .withFractionalSeconds]
        let createdAt = formatter.string(from: item.createdAt)
        let json = """
        {"version":4,"transactions":[
          {"createdAt":"\(createdAt)","amountMinor":6800,
           "currencyCode":"HKD","directionRaw":"expense",
           "merchant":"麥當勞","categoryRaw":"餐飲",
           "needsReview":false,"sourceRaw":"manual",
           "statusRaw":"confirmed","accountName":"現金",
           "note":"","ledgerName":"個人",
           "customCategoryName":"","splitInfo":"",
           "cashbackMinor":0}]}
        """
        _ = BackupHelper.restore(
            data: Data(json.utf8), context: context,
            mode: .merge)
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        // 配對成功 canonicalize 做新身份。
        XCTAssertEqual(rows.first?.fingerprint, current)
    }

    // MARK: - 月結單 CSV v5 貨幣標記

    @MainActor
    func testStatementCurrencyMarkerTwinsBothKept() throws {
        let context = try makeContext()
        let text = """
        Date,Description,Debit,Credit,Balance
        2026-12-02,Shop,USD 100.00,,900.00
        2026-12-02,Shop,HKD 100.00,,900.00
        """
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        var rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(
            Set(rows.map { $0.currencyCode }), ["USD", "HKD"])
        // 同一檔再入：v5 指紋照擋，唔變 4 筆。
        _ = StatementImporter.importCSV(
            text: text, context: context, ledgerName: "個人")
        rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 2)
    }

    // MARK: - Widget 定序 nil／收據內容

    func testOccurrenceOrderNilVersusEmptyAndReceiptContent() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let nilCard = txn(date, fingerprint: "r171-widget")
        nilCard.cardLast4 = nil
        let emptyCard = txn(date, fingerprint: "r171-widget")
        emptyCard.cardLast4 = ""
        let forward = [emptyCard, nilCard].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        let reversed = [nilCard, emptyCard].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        XCTAssertTrue(forward.first === reversed.first)
        XCTAssertTrue(forward.first === nilCard)

        let first = txn(date, fingerprint: "r171-widget")
        first.receiptPhotoData = Data([1, 2, 3])
        let second = txn(date, fingerprint: "r171-widget")
        second.receiptPhotoData = Data([9, 8, 7])
        let sorted = [first, second].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        let sortedReversed = [second, first].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        XCTAssertTrue(sorted.first === sortedReversed.first)
    }

    // MARK: - Watch 超長商戶尾段

    func testWatchOverCapMerchantTailInFingerprint() {
        let head = String(repeating: "A", count: 500)
        func parse(_ merchant: String) -> WatchExpensePayload? {
            WatchExpensePayload.parse([
                "watchExpenseMinor": 1000,
                "watchCurrency": "HKD",
                "watchMerchant": merchant,
                "watchExpenseID": "r171-watch"
            ])
        }
        let first = parse(head + "X")
        let second = parse(head + "Y")
        // 顯示名截到一樣，但 fingerprint 分得開尾段。
        XCTAssertEqual(first?.merchant, second?.merchant)
        XCTAssertNotEqual(
            first?.fingerprint, second?.fingerprint)
        // 同一全名重試砌返同一 fingerprint，照去重。
        XCTAssertEqual(
            parse(head + "X")?.fingerprint, first?.fingerprint)
        // 正常長度 fingerprint 不變。
        XCTAssertEqual(
            parse("麥當勞")?.fingerprint, "watch-r171-watch")
    }

    // MARK: - 通知 nil／空字串＋收據中段

    func testNotificationIdentityNilVersusEmptyAndReceiptMiddle() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let nilSender = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r171-notif")
        nilSender.sender = nil
        let emptySender = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r171-notif")
        emptySender.sender = ""
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(
                nilSender),
            NotificationHelper.transactionIdentityComponent(
                emptySender))

        var firstPhoto = Data(repeating: 1, count: 20_000)
        var secondPhoto = Data(repeating: 1, count: 20_000)
        secondPhoto[10_000] = 9
        firstPhoto[0] = 1
        let first = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r171-notif")
        first.receiptPhotoData = firstPhoto
        let second = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r171-notif")
        second.receiptPhotoData = secondPhoto
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(second))
    }
}
