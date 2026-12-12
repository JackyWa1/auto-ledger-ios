import XCTest
import SwiftData
@testable import AutoLedgerHK

final class DataResetTests: XCTestCase {
    func testConfirmationText() {
        XCTAssertTrue(DataResetter.isConfirmationValid("清空"))
        XCTAssertTrue(DataResetter.isConfirmationValid(" RESET "))
        XCTAssertTrue(DataResetter.isConfirmationValid("reset"))
        XCTAssertFalse(DataResetter.isConfirmationValid(""))
        XCTAssertFalse(DataResetter.isConfirmationValid("delete"))
    }

    func testClearDefaultsPreservesLanguageAndSecurityState() throws {
        let suite = "DataResetTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("en", forKey: "appLanguage")
        defaults.set(3, forKey: "aiPinFailedAttempts")
        defaults.set("device", forKey: "wishlistDeviceID")
        defaults.set(["wish"], forKey: "wishlistLikedIDs")
        defaults.set(["Mox"], forKey: "customAccounts")
        defaults.set(18000.0, forKey: "monthlyBudgetHKD")
        defaults.set("note", forKey: "monthlyNote-2026-12")
        defaults.set(Data([1]), forKey: "receiptPhoto-abc")
        defaults.set(2, forKey: "budgetAlerted-2026-12-100")

        DataResetter.clearDefaults(defaults)

        XCTAssertEqual(defaults.string(forKey: "appLanguage"), "en")
        XCTAssertEqual(defaults.integer(forKey: "aiPinFailedAttempts"), 3)
        XCTAssertEqual(defaults.string(forKey: "wishlistDeviceID"), "device")
        XCTAssertEqual(defaults.stringArray(forKey: "wishlistLikedIDs"), ["wish"])
        XCTAssertNil(defaults.object(forKey: "customAccounts"))
        XCTAssertNil(defaults.object(forKey: "monthlyBudgetHKD"))
        XCTAssertNil(defaults.object(forKey: "monthlyNote-2026-12"))
        XCTAssertNil(defaults.object(forKey: "receiptPhoto-abc"))
        XCTAssertNil(defaults.object(forKey: "budgetAlerted-2026-12-100"))
    }

    @MainActor
    func testResetDeletesAllTransactionsIncludingPendingAndTrash() throws {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        defer { _ = container } // mainContext 唔保留 container，唔加呢句 container 可能提早釋放令 SwiftData reset model 而 crash
        let confirmed = LedgerTransaction(
            amountMinor: 100, currencyCode: "HKD", direction: .expense,
            merchant: "A", category: .dining, fingerprint: "a",
            source: .manual, status: .confirmed)
        let pending = LedgerTransaction(
            amountMinor: 200, currencyCode: "HKD", direction: .expense,
            merchant: "B", category: .dining, fingerprint: "b",
            source: .shortcut, status: .pending)
        let trashed = LedgerTransaction(
            amountMinor: 300, currencyCode: "HKD", direction: .expense,
            merchant: "C", category: .dining, fingerprint: "c",
            source: .manual, status: .pending)
        trashed.moveToTrash()
        context.insert(confirmed)
        context.insert(pending)
        context.insert(trashed)
        try context.save()

        let suite = "DataResetTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try DataResetter.resetAll(context: context, defaults: defaults)

        XCTAssertEqual(try context.fetch(FetchDescriptor<LedgerTransaction>()).count, 0)
    }
}
