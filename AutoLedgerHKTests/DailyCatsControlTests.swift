import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class DailyCatsControlTests: XCTestCase {
    private func runWithGroup(_ body: (UserDefaults, Date, MeowneysDailyDigest) throws -> Void) throws {
        let name = "test.cats." + UUID().uuidString
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let now = Date()
        let digest = MeowneysDailyDigest(day: Calendar.current.startOfDay(for: now),
            currency: "HKD", spending: 1200, entries: 2, expenses: 1, openChecks: 1,
            previousWeekAverage: nil)
        d.set(false, forKey: MeowneysDailyDigest.restrictedKey)
        d.set(false, forKey: "widgetHideBalances")
        d.set("HKD", forKey: "widgetDisplayCurrency")
        d.set(try JSONEncoder().encode(digest), forKey: MeowneysDailyDigest.storageKey)
        let data = DailyCatsDetails(day: digest.day, currency: digest.currency, pending: 2,
            categories: [.init(name: "餐飲", nameEn: "Dining", minor: 1200)],
            recent: [.init(merchant: "Demo", minor: 1200, date: now.timeIntervalSince1970 - 1,
                           category: "餐飲", categoryEn: "Dining", direction: "expense")])
        d.set(try JSONEncoder().encode(data), forKey: DailyCatsDetails.key)
        try body(d, now, digest)
    }

    func testArrowsCycleInPlaceAndStaySeparate() throws {
        try runWithGroup { d, _, _ in
            d.set(3, forKey: "widgetPage")
            d.set(5, forKey: "widgetPendingIndex")
            d.set("untouched", forKey: "widgetQueuedActionsJSON")
            for kind in [false, true] {
                for expected in [DailyCatsPage.pending, .categories, .recent, .summary] {
                    DailyCatsPage.turn(1, custom: kind, in: d)
                    XCTAssertEqual(DailyCatsPage.read(d, custom: kind), expected)
                    XCTAssertEqual(DailyCatsPage.read(d, custom: !kind), .summary)
                }
            }
            DailyCatsPage.turn(-1, custom: true, in: d)
            XCTAssertEqual(DailyCatsPage.read(d, custom: true), .recent)
            DailyCatsPage.turn(-1, custom: true, in: d)
            XCTAssertEqual(DailyCatsPage.read(d, custom: true), .categories)
            XCTAssertEqual(d.integer(forKey: "widgetPage"), 3)
            XCTAssertEqual(d.integer(forKey: "widgetPendingIndex"), 5)
            XCTAssertEqual(d.string(forKey: "widgetQueuedActionsJSON"), "untouched")
        }
    }

    func testShowHideAndRestoreSamePage() throws {
        try runWithGroup { d, now, digest in
            func read() -> DailyWidgetContent {
                DailyWidgetContent.read(group: d, privateMode: false, now: now, supportedCurrency: { $0 == "HKD" })
            }
            DailyCatsPage.turn(-1, custom: false, in: d)
            XCTAssertEqual(read(), .summary(digest))
            DailyCatsPage.setFromWidget(hidden: true, in: d, privateMode: false)
            XCTAssertEqual(read(), .restricted)
            XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now, privateMode: false))
            DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false)
            XCTAssertEqual(read(), .summary(digest))
            XCTAssertEqual(DailyCatsDetails.read(d, content: read(), now: now, privateMode: false)?.recent.first?.merchant, "Demo")
            XCTAssertEqual(DailyCatsPage.read(d, custom: false), .recent)
        }
    }

    func testEyeCannotOverrideFaceIDGlobalMaskOrPrivateConfiguration() throws {
        try runWithGroup { d, now, digest in
            for key in [MeowneysDailyDigest.restrictedKey, "widgetHideBalances"] {
                d.set(true, forKey: DailyCatsPage.hideKey)
                for lockValue in [true, "invalid", nil] as [Any?] {
                    d.set(lockValue, forKey: key)
                    XCTAssertFalse(DailyCatsPage.canToggle(d, privateMode: false))
                    DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false)
                    XCTAssertTrue(DailyCatsPage.hidden(d))
                    XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now, privateMode: false))
                }
                d.set(false, forKey: key)
            }
            DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: true)
            XCTAssertTrue(DailyCatsPage.hidden(d))
            d.set(false, forKey: DailyCatsPage.hideKey)
            XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now, privateMode: true))
            XCTAssertEqual(DailyWidgetContent.read(group: d, privateMode: true, now: now,
                                                    supportedCurrency: { _ in true }), .restricted)
        }
    }

    func testExpiredOrInvalidPanelsAreNotDisplayed() throws {
        try runWithGroup { d, now, digest in
            for content in [DailyWidgetContent.waiting, .loading, .unavailable, .restricted] {
                XCTAssertNil(DailyCatsDetails.read(d, content: content, now: now, privateMode: false))
            }
            XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now.addingTimeInterval(100000), privateMode: false))
            d.set(Data([0]), forKey: DailyCatsDetails.key)
            XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now, privateMode: false))
        }
    }

    func testDamagedPageAndDataReset() throws {
        try runWithGroup { d, _, _ in
            for value in [Int.min, Int.max, 3.25, true, "2", -1, 5] as [Any] {
                d.set(value, forKey: DailyCatsPage.key(custom: true))
                XCTAssertEqual(DailyCatsPage.read(d, custom: true), .summary)
            }
            XCTAssertEqual(DailyCatsPage.summary.shifted(Int.max), .recent)
            XCTAssertEqual(DailyCatsPage.summary.shifted(Int.min), .summary)
            DailyCatsPage.turn(1, custom: false, in: d)
            d.set(true, forKey: DailyCatsPage.hideKey)
            DailyCatsPage.reset(d)
            XCTAssertNil(d.object(forKey: DailyCatsDetails.key))
            XCTAssertFalse(DailyCatsPage.hidden(d))
            XCTAssertEqual(DailyCatsPage.read(d, custom: false), .summary)
        }
    }
}
