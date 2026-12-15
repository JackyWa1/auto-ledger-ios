import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round163 capture dedup／backup／CSV／Widget／Watch／
/// notification 審核回歸（Round151／155／159 之外新邊界）：
/// - 合併／清掃 keeper 唔丟 loser 先有嘅 hkdMinor／
///   標籤／分帳／備註／AI 建議／收據相；
/// - 備份 fingerprint 欄缺失行內容衍生身份，還原兩次
///   唔重複（以前每次俾隨機 UUID）；
/// - Ching CSV v5 備註欄 identity folding，簡繁變體
///   再匯入唔重複，舊四代指紋保留去重；
/// - Widget occurrence 定序包 AI 建議／原文／收據，
///   最近支出同日期同指紋孖生筆定序唔跟 fetch 次序；
/// - 通知身份包 rawMessage／收據 byte 數；
/// - Watch 空白貨幣成份拒、空白 ID 穩定 hash 防重。
final class OvernightRound163CaptureBackupCSVWidgetWatchNotificationTests:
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
        merchant: String,
        amountMinor: Int = 14800,
        currencyCode: String = "HKD",
        fingerprint: String,
        sender: String? = nil,
        note: String = "",
        status: TransactionStatus = .pending,
        tags: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: .expense,
            merchant: merchant,
            category: .subscription,
            sender: sender,
            rawMessage: sender.map {
                "\($0) HUTCHISON 簽賬 148.00"
            },
            fingerprint: fingerprint,
            source: .shortcut,
            status: status,
            accountName: "信用卡",
            note: note,
            tags: tags)
        transaction.ledgerName = "個人"
        return transaction
    }

    // MARK: - Capture：合併／清掃唔丟 loser 欄位

    @MainActor
    func testSweepTransfersLoserFieldsToGeneratedKeeper()
        throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        let keeper = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "Hutchison Telecom",
            currencyCode: "USD",
            fingerprint: "recurring-r163-2026-12",
            note: "定期交易自動產生",
            status: .confirmed)
        let loser = txn(
            dayStart.addingTimeInterval(10 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            currencyCode: "USD",
            fingerprint: "r163-sweep-bank",
            sender: "Mox",
            note: "公司報銷",
            tags: "[\"r163model\"]")
        loser.hkdMinor = 115000
        loser.splitInfo = "AA:2"
        loser.aiSuggestedCategoryRaw = "餐飲"
        loser.customCategoryName = "電訊"
        loser.receiptPhotoData = Data([1, 2, 3])
        context.insert(keeper)
        context.insert(loser)
        try context.save()
        TagStore.setTags(["r163sidecar"], for: loser)

        TransactionImporter.mergeExistingSubscriptionDuplicates(
            context: context)

        XCTAssertTrue(loser.isTrashed)
        XCTAssertFalse(keeper.isTrashed)
        XCTAssertEqual(keeper.hkdMinor, 115000)
        XCTAssertEqual(keeper.splitInfo, "AA:2")
        XCTAssertEqual(keeper.aiSuggestedCategoryRaw, "餐飲")
        XCTAssertEqual(keeper.customCategoryName, "電訊")
        XCTAssertEqual(keeper.receiptPhotoData, Data([1, 2, 3]))
        XCTAssertTrue(keeper.note.contains("公司報銷"))
        XCTAssertEqual(
            Set(TagStore.tags(for: keeper)),
            Set(["r163model", "r163sidecar"]))
    }

    @MainActor
    func testMergeTransfersCandidateFieldsToBankKeeper()
        throws {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let context = try makeContext()
        let bank = txn(
            dayStart.addingTimeInterval(9 * 3600),
            merchant: "HUTCHISON TELECOMMUNICATIONS (HONG KONG) LIMITED",
            fingerprint: "r163-merge-bank",
            sender: "Mox")
        context.insert(bank)
        try context.save()
        let generated = txn(
            dayStart.addingTimeInterval(10 * 3600),
            merchant: "Hutchison Telecom",
            fingerprint: "recurring-r163-merge-2026-12",
            note: "定期交易自動產生・r163note",
            tags: "[\"r163mergetag\"]")
        generated.splitInfo = "AA:3"
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: generated),
            .duplicate)
        XCTAssertEqual(bank.splitInfo, "AA:3")
        XCTAssertTrue(bank.note.contains("r163note"))
        XCTAssertEqual(TagStore.tags(for: bank), ["r163mergetag"])
    }

    // MARK: - Backup：缺 fingerprint 欄衍生身份

    @MainActor
    func testRestoreMissingFingerprintFieldTwiceNoDuplicate()
        throws {
        let context = try makeContext()
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let exported = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r163-will-be-removed",
            status: .confirmed,
            tags: "[\"r163backuptag\"]")
        let data = try XCTUnwrap(
            BackupHelper.makeBackupData(transactions: [exported]))
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data)
                as? [String: Any])
        var transactions = try XCTUnwrap(
            object["transactions"] as? [[String: Any]])
        transactions[0].removeValue(forKey: "fingerprint")
        object["transactions"] = transactions
        let stripped = try JSONSerialization.data(
            withJSONObject: object)

        _ = BackupHelper.restore(
            data: stripped, context: context, mode: .merge)
        _ = BackupHelper.restore(
            data: stripped, context: context, mode: .merge)
        let rows = try context.fetch(
            FetchDescriptor<LedgerTransaction>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(
            rows.first?.fingerprint
                .hasPrefix("backup-derived-") ?? false)
        XCTAssertEqual(
            rows.first.map { TagStore.tags(for: $0) } ?? [],
            ["r163backuptag"])
    }

    // MARK: - CSV：Ching v5 備註 identity

    func testChingNoteVariantSameFingerprint() {
        func csv(note: String) -> String {
            """
            Date,Description,Note,Amount,Currency,Amount (HKD),Category,Account,Type
            2026-12-01,中國移動,\(note),128.00,HKD,128.00,訂閱,現金,expense
            """
        }
        let simplified = ChingCSVImporter.parse(
            text: csv(note: "电话费"))
        let traditional = ChingCSVImporter.parse(
            text: csv(note: "電話費"))
        XCTAssertEqual(simplified.count, 1)
        XCTAssertEqual(traditional.count, 1)
        // v5 備註 identity folding：簡繁變體同一身份。
        XCTAssertEqual(
            simplified.first?.fingerprint,
            traditional.first?.fingerprint)
        // Round175：previous 而家係 v6、older 係 v5
        // （備註 identity，簡繁相同）；v4（oldest）
        // 備註原文，的確唔同——證明舊漏網。
        XCTAssertEqual(
            simplified.first?.previousFingerprint,
            traditional.first?.previousFingerprint)
        XCTAssertEqual(
            simplified.first?.olderFingerprint,
            traditional.first?.olderFingerprint)
        XCTAssertNotEqual(
            simplified.first?.oldestFingerprint,
            traditional.first?.oldestFingerprint)
        XCTAssertFalse(
            simplified.first?.oldestFingerprint.isEmpty ?? true)
        // 舊庫存 v6 指紋（previous）：preview 照認重複。
        let preview = ChingCSVImporter.preview(
            rows: traditional,
            existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: ["訂閱"],
            existingFingerprintCounts: [
                simplified[0].previousFingerprint: 1
            ])
        XCTAssertEqual(preview.duplicateCount, 1)
        XCTAssertTrue(preview.freshRows.isEmpty)
    }

    // MARK: - Widget 定序

    func testOccurrenceOrderDistinguishesAISuggestionTwins() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let first = txn(
            date, merchant: "Shop", amountMinor: 1000,
            fingerprint: "r163-widget")
        first.aiSuggestedCategoryRaw = "餐飲"
        let second = txn(
            date, merchant: "Shop", amountMinor: 1000,
            fingerprint: "r163-widget")
        second.aiSuggestedCategoryRaw = "交通"
        let forward = [first, second].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        let reversed = [second, first].sorted(
            by: WidgetSnapshot.occurrenceOrder)
        XCTAssertTrue(forward.first === reversed.first)
        let picked = WidgetSnapshot.queuedWidgetMatch(
            [first, second],
            actionDate: date.timeIntervalSince1970,
            occurrence: 0)
        let pickedReversed = WidgetSnapshot.queuedWidgetMatch(
            [second, first],
            actionDate: date.timeIntervalSince1970,
            occurrence: 0)
        XCTAssertTrue(picked === pickedReversed)
    }

    func testWidgetRecentSameFingerprintTwinOrderIndependent() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        func expense(
            _ merchant: String, _ amountMinor: Int
        ) -> LedgerTransaction {
            let transaction = txn(
                date, merchant: merchant,
                amountMinor: amountMinor,
                fingerprint: "r163-recent", status: .confirmed)
            transaction.ledgerName = FeatureStore.currentLedger
            return transaction
        }
        let shopB = expense("Shop B", 2000)
        let shopA = expense("Shop A", 1000)
        let reference = date.addingTimeInterval(3600)
        let forward = WidgetSnapshot.figures(
            transactions: [shopB, shopA], reference: reference)
        let reversed = WidgetSnapshot.figures(
            transactions: [shopA, shopB], reference: reference)
        XCTAssertEqual(forward.recentMerchant, "Shop A")
        XCTAssertEqual(reversed.recentMerchant, "Shop A")
        XCTAssertEqual(
            forward.recentItems.first?.merchant, "Shop A")
        XCTAssertEqual(
            reversed.recentItems.first?.merchant, "Shop A")
        XCTAssertEqual(
            forward.recentExpenseMinor, reversed.recentExpenseMinor)
    }

    // MARK: - Watch 空白貨幣／ID

    func testWatchBlankCurrencyRejectedBlankIDDeterministic() {
        // 空白貨幣唔靜靜當 HKD。
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "   ",
            "watchExpenseID": "r163-blank-currency"
        ]))
        XCTAssertNil(WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "\u{200B}",
            "watchExpenseID": "r163-zw-currency"
        ]))
        // 真空字串（舊版）照舊 HKD。
        XCTAssertEqual(
            WatchExpensePayload.parse([
                "watchExpenseMinor": 1000,
                "watchCurrency": "",
                "watchExpenseID": "r163-empty-currency"
            ])?.currencyCode,
            "HKD")
        // 空白 ID 重試砌返同一 fingerprint，防重唔失效。
        let first = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "HKD",
            "watchExpenseID": "   "
        ])
        let retry = WatchExpensePayload.parse([
            "watchExpenseMinor": 1000,
            "watchCurrency": "HKD",
            "watchExpenseID": "   "
        ])
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.fingerprint, retry?.fingerprint)
    }

    // MARK: - 通知身份包原文／收據

    func testNotificationIdentityDistinguishesRawMessageTwins() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let first = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r163-notif", sender: "Mox")
        first.rawMessage = "Mox 簽賬 HKD 68.00 結餘 1000"
        let second = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r163-notif", sender: "Mox")
        second.rawMessage = "Mox 簽賬 HKD 68.00 結餘 932"
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(second))
        // 淨差有冇收據相都分得開。
        let withReceipt = txn(
            date, merchant: "麥當勞", amountMinor: 6800,
            fingerprint: "r163-notif", sender: "Mox")
        withReceipt.rawMessage = first.rawMessage
        withReceipt.receiptPhotoData = Data([9, 9])
        XCTAssertNotEqual(
            NotificationHelper.transactionIdentityComponent(first),
            NotificationHelper.transactionIdentityComponent(
                withReceipt))
    }
}
