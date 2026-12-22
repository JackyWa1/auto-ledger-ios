import SwiftData
import XCTest
@testable import AutoLedgerHK

final class DailyCheckWorkerTests: XCTestCase {
    private func scope(reviews: Data? = nil) -> DailyCheckScope {
        DailyCheckScope(ledger: "QA", hidden: ["Hidden"], currency: FeatureStore.displayCurrency,
                        day: Calendar.current.startOfDay(for: Date()), reviews: reviews,
                        rates: nil, rules: nil, subscriptions: false, masked: false, locked: false)
    }

    @MainActor
    private func insert(into context: ModelContext, merchant: String, account: String = "Visa",
                        ledger: String = "QA", source: TransactionSource = .manual,
                        when: Date = Date()) -> LedgerTransaction {
        let tx = LedgerTransaction(createdAt: when, amountMinor: 1200, currencyCode: FeatureStore.displayCurrency,
                                   direction: .expense, merchant: merchant, category: .other,
                                   fingerprint: UUID().uuidString, source: source, accountName: account)
        tx.ledgerName = ledger
        context.insert(tx)
        return tx
    }

    @MainActor
    func testBackgroundFetchResolvesSavedIDsAndReviewState() async throws {
        let container = try ModelContainer(for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let one = insert(into: context, merchant: "Cafe Orange")
        let two = insert(into: context, merchant: "Cafe Orange")
        _ = insert(into: context, merchant: "Other", ledger: "Work")
        _ = insert(into: context, merchant: "Hidden", account: "Hidden")
        insert(into: context, merchant: "Trash").moveToTrash()
        try context.save()

        let worker = DailyCheckWorker()
        let first = try await worker.load(container: container, scope: scope())
        XCTAssertEqual(first.digest?.spending, 2400)
        XCTAssertEqual(first.digest?.entries, 2)
        XCTAssertEqual(Set(first.records.values.map(\.id)), [one.persistentModelID, two.persistentModelID])
        XCTAssertEqual(first.open.count, 1)
        let item = try XCTUnwrap(first.open.first)
        var history = SmartCheckHistory()
        history.reviewed.insert(SmartCheckHistory.reviewKey(item))
        let reviews = try JSONEncoder().encode(history)
        let second = try await worker.load(container: container, scope: scope(reviews: reviews))
        XCTAssertTrue(second.open.isEmpty)
        XCTAssertEqual(second.reviewed.count, 1)
        XCTAssertEqual(second.digest?.openChecks, 0)

        two.moveToTrash()
        try context.save()
        let third = try await worker.load(container: container, scope: scope())
        XCTAssertEqual(third.digest?.spending, 1200)
        XCTAssertTrue(third.open.isEmpty)
    }

    @MainActor
    func testOldShortcutAndTrackedPurchaseSurviveWindowFilter() async throws {
        let container = try ModelContainer(for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let old = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -180, to: Date()))
        let tracked = insert(into: context, merchant: "Cafe Orange", when: old)
        _ = insert(into: context, merchant: "Train", source: .shortcut, when: old)
        try context.save()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let key = SmartCheckHistory.key(Data(FeatureStore.ledgerIdentityKey("QA").utf8)
            + (try encoder.encode(tracked.persistentModelID)))
        var history = SmartCheckHistory()
        history.requests[key] = old
        let worker = DailyCheckWorker()
        let normal = try await worker.load(container: container, scope: scope())
        XCTAssertEqual(normal.open.map(\.kind), [.shortcut])
        let reviews = try JSONEncoder().encode(history)
        let follow = try await worker.load(container: container, scope: scope(reviews: reviews))
        XCTAssertEqual(follow.report.followUps.first?.entry.id, key)
        XCTAssertTrue(follow.open.contains { $0.kind == .refund })
        XCTAssertEqual(follow.digest?.spending, 0)
    }
}
