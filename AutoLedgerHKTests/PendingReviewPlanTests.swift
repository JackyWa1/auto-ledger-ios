import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class PendingReviewPlanTests: XCTestCase {
    private func row(_ second: Double, _ shop: String = "花園茶室") -> LedgerTransaction {
        LedgerTransaction(createdAt: Date(timeIntervalSince1970: 1_797_000_000 + second),
                          amountMinor: 3800, currencyCode: "HKD", direction: .expense, merchant: shop,
                          category: .dining, sender: "Wallet", fingerprint: UUID().uuidString,
                          source: .shortcut, status: .pending)
    }

    func testOffKeepsOriginalQueueAndBatchOrder() {
        let a = row(1), b = row(2), c = row(3), d = row(4)
        b.needsReview = true
        d.isTrashed = true
        let ledger = [c, b, d, a]
        let plan = PendingReviewPlan(ledger, holdDuplicates: false, scanAll: false)
        XCTAssertEqual(plan.rows(.all).map(\.fingerprint), [a,b,c].map(\.fingerprint))
        XCTAssertEqual(plan.batch.map(\.fingerprint), PendingQueue.batchConfirmable(ledger).map(\.fingerprint))
        XCTAssertEqual(plan.counts.count, 2)
        let sheet = PendingReviewPlan(ledger, holdDuplicates: false, scanAll: false, previewLimit: 0)
        XCTAssertTrue(sheet.counts.isEmpty)
        XCTAssertEqual(sheet.pending.count, 3)
    }

    func testFiltersDoNotChangeBatchEligibility() {
        let a = row(1), b = row(2), c = row(3, "文具店")
        c.needsReview = true
        let plan = PendingReviewPlan([c,b,a], holdDuplicates: false, scanAll: true)
        XCTAssertEqual(plan.rows(.review).map(\.fingerprint), [c.fingerprint])
        XCTAssertEqual(plan.rows(.duplicates).map(\.fingerprint), [a.fingerprint,b.fingerprint])
        XCTAssertEqual(plan.batch.count, 2)
    }

    func testGuardScansPastPreviewIncludingConfirmedRows() {
        let a = row(1, "菜檔"), b = row(2, "果欄"), c = row(3), paid = row(4)
        paid.status = .confirmed
        let plan = PendingReviewPlan([paid,b,a,c], holdDuplicates: true, scanAll: false)
        XCTAssertEqual(plan.pending.count, 3)
        XCTAssertEqual(plan.duplicateCount(c), 1)
        XCTAssertEqual(plan.batch.map(\.fingerprint), [a.fingerprint,b.fingerprint])
        XCTAssertEqual(c.status, .pending)
        XCTAssertFalse(c.needsReview)
    }

    func testNeverUsesTrashedUnrelatedOrDistantRows() {
        let a = row(0), b = row(1), c = row(2), d = row(3), e = row(4), f = row(400_000)
        b.ledgerName = "公司"
        c.currencyCode = "CNY"
        d.directionRaw = TransactionDirection.income.rawValue
        e.isTrashed = true
        let plan = PendingReviewPlan([a,b,c,d,e,f], holdDuplicates: true, scanAll: true)
        XCTAssertTrue(plan.rows(.duplicates).isEmpty)
        XCTAssertEqual(plan.batch.count, 5)
    }

    func testReevaluatingChangesOnlySelection() {
        let a = row(1), b = row(2)
        let pair = [a,b]
        XCTAssertTrue(PendingReviewPlan(pair, holdDuplicates: true, scanAll: false).batch.isEmpty)
        b.isTrashed = true
        XCTAssertEqual(PendingReviewPlan(pair, holdDuplicates: true, scanAll: false).batch.first?.fingerprint, a.fingerprint)
        a.needsReview = true
        XCTAssertTrue(PendingReviewPlan(pair, holdDuplicates: false, scanAll: true).batch.isEmpty)
        XCTAssertTrue(PendingReviewPlan([], holdDuplicates: true, scanAll: true).pending.isEmpty)
    }
}
