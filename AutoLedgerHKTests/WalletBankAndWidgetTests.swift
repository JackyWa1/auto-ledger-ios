import XCTest
import SwiftData
@testable import AutoLedgerHK

final class WalletBankAndWidgetTests: XCTestCase {
    private func item(_ sender: String?, _ seconds: Double, _ merchant: String,
                      source: TransactionSource = .shortcut) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_797_000_000 + seconds),
            amountMinor: 3800, currencyCode: "HKD", direction: .expense,
            merchant: merchant, category: .dining, sender: sender,
            fingerprint: UUID().uuidString, source: source, status: .pending)
    }

    private func defaultsTest(_ test: (UserDefaults) throws -> Void) throws {
        let suite = "Meowneys.tests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        try test(store)
    }

    @MainActor
    private func withLedger(_ test: @MainActor (ModelContext, UserDefaults) throws -> Void) throws {
        let model = try ModelContainer(for: LedgerTransaction.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try defaultsTest { store in
            store.set(true, forKey: WalletBankPairing.settingKey)
            try test(model.mainContext, store)
        }
    }

    @MainActor
    func testInclusiveWindowAndOffByDefault() throws {
        try withLedger { context, store in
            let kept = item("銀包", 0, "Cafe Aurora")
            context.insert(kept)
            try context.save()
            let incoming = item("Mox", 10, "Market Store")
            incoming.status = .confirmed
            store.removeObject(forKey: WalletBankPairing.settingKey)
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: incoming, store: store))
            store.set(true, forKey: WalletBankPairing.settingKey)
            let late = item("Mox", 10.01, "Market Store")
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: late, store: store))
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: incoming, store: store), .duplicate)
            XCTAssertEqual(kept.status, .pending)
            XCTAssertTrue(kept.needsReview)
            XCTAssertTrue(kept.note.contains(WalletBankPairing.reviewMarker))
        }
    }

    @MainActor
    func testOnlyBankAndWalletExpenseInSameLedgerAndCurrency() throws {
        try withLedger { context, store in
            let bank = item("BOCHK 中銀香港", 8, "Market Store")
            context.insert(bank)
            try context.save()
            let refund = item("Wallet", 4, "Cafe Aurora")
            refund.directionRaw = TransactionDirection.income.rawValue
            let otherCurrency = item("Wallet", 4, "Cafe Aurora")
            otherCurrency.currencyCode = "CNY"
            let otherLedger = item("Wallet", 4, "Cafe Aurora")
            otherLedger.ledgerName = "家庭"
            let otherAmount = item("Wallet", 4, "Cafe Aurora")
            otherAmount.amountMinor = 3810
            for other in [refund, otherCurrency, otherLedger, otherAmount,
                          item("BOCHK 中銀香港", 4, "Market Store"), item("拼多多", 4, "Cafe Aurora"),
                          item("Wallet", 4, "Cafe Aurora", source: .manual)] {
                XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: other, store: store))
            }
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Apple Pay", 0, "Cafe Aurora"), store: store), .duplicate)
        }
    }

    @MainActor
    func testTwoPurchasesAndReplayedBankEvent() throws {
        try withLedger { context, store in
            let first = item("Wallet", 0, "Cafe Aurora")
            let second = item("Wallet", 3, "Cafe Aurora")
            let event = item("Mox", 2, "Market Store")
            context.insert(first)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: event, store: store), .duplicate)
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Mox", 3, "Cafe Aurora"), store: store))
            context.insert(second)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: event, store: store), .duplicate)
            XCTAssertTrue(second.note.isEmpty)
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Mox", 5, "Market Store"), store: store), .duplicate)
            XCTAssertTrue(second.note.contains(WalletBankPairing.marker))
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<LedgerTransaction>()), 2)
        }
    }

    @MainActor
    func testOriginalMerchantRuleStillWorksAfterTenSeconds() throws {
        try withLedger { context, store in
            let first = item("Wallet", 0, "Cafe Aurora")
            context.insert(first)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Mox", 12, "Cafe Aurora"), store: store), .duplicate)
            XCTAssertFalse(first.note.contains(WalletBankPairing.reviewMarker))
        }
    }

    func testPageLinksPreserveOriginalRoutes() throws {
        for page in LedgerSwipePage.allCases {
            let url = try XCTUnwrap(page.url)
            XCTAssertEqual(DeepLinkPolicy.destination(for: url), page.route)
            XCTAssertEqual(LedgerSwipePage(route: page.route), page)
            XCTAssertNil(DeepLinkPolicy.notificationDestination(identifier: "unknown", userInfoDestination: page.route))
            for suffix in ["?amount=3", "/extra", "#frag", ":80"] {
                let invalid = try XCTUnwrap(URL(string: url.absoluteString + suffix))
                XCTAssertNil(DeepLinkPolicy.destination(for: invalid))
            }
        }
        for route in ["summary", "pending", "categories", "recent"] {
            let url = try XCTUnwrap(URL(string: "meowneys://" + route))
            XCTAssertEqual(DeepLinkPolicy.destination(for: url), route)
            XCTAssertNil(LedgerSwipePage(route: route))
        }
        XCTAssertNil(DeepLinkPolicy.destination(for: try XCTUnwrap(URL(string: "meowneys://swipe-invalid"))))
    }

    func testRememberPageLeavesPendingSelectionAndActionsUntouched() throws {
        try defaultsTest { store in
            store.set(2, forKey: "widgetPendingIndex")
            store.set("unchanged", forKey: "widgetQueuedActionsJSON")
            for page in LedgerSwipePage.allCases {
                page.remember(in: store)
                XCTAssertEqual(store.integer(forKey: "widgetPage"), page.rawValue)
                XCTAssertEqual(page.shifted(1).shifted(-1), page)
                XCTAssertEqual(page.shifted(Int.max), page.shifted(-1))
                XCTAssertEqual(page.shifted(Int.min), page)
            }
            XCTAssertEqual(LedgerSwipePage.recent.shifted(-1), .categories)
            XCTAssertEqual(LedgerSwipePage.categories.shifted(1), .recent)
            XCTAssertEqual(LedgerSwipePage.recent.shifted(1), .summary)
            XCTAssertEqual(store.integer(forKey: "widgetPendingIndex"), 2)
            XCTAssertEqual(store.string(forKey: "widgetQueuedActionsJSON"), "unchanged")
        }
    }
}
