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
            DailyCatsPage.setFromWidget(hidden: true, in: d, privateMode: false,
                                        visibility: try XCTUnwrap(DailyCatsPage.visibilityID(d)))
            XCTAssertEqual(read(), .restricted)
            XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now, privateMode: false))
            DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false,
                                        visibility: try XCTUnwrap(DailyCatsPage.visibilityID(d)))
            XCTAssertEqual(read(), .summary(digest))
            XCTAssertEqual(DailyCatsDetails.read(d, content: read(), now: now, privateMode: false)?.recent.first?.merchant, "Demo")
            XCTAssertEqual(DailyCatsPage.read(d, custom: false), .recent)
        }
    }

    func testDelayedRevealCannotUndoANewHide() throws {
        try runWithGroup { d, now, _ in
            LedgerWidgetPrivacy.finishPublication(in: d)
            let scope = try XCTUnwrap(LedgerWidgetPrivacy.revision(in: d))
            DailyCatsPage.turn(-1, custom: true, in: d)
            for hideInApp in [true, false] {
                DailyCatsPage.setFromApp(hidden: true, in: d)
                let stale = try XCTUnwrap(DailyCatsPage.visibilityID(d))
                DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false, visibility: stale)
                XCTAssertFalse(DailyCatsPage.hidden(d))
                if hideInApp {
                    DailyCatsPage.setFromApp(hidden: true, in: d)
                } else {
                    DailyCatsPage.setFromWidget(hidden: true, in: d, privateMode: false, visibility: stale)
                }
                let current = try XCTUnwrap(DailyCatsPage.visibilityID(d))
                XCTAssertNotEqual(current, stale)
                for id in [stale, "", "initial", scope] {
                    DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false, visibility: id)
                    XCTAssertTrue(DailyCatsPage.hidden(d))
                    XCTAssertEqual(DailyWidgetContent.read(group: d, privateMode: false, now: now,
                                                           supportedCurrency: { _ in true }), .restricted)
                }
                // Simulate a show already in progress writing its old grant after the hide.
                d.set(stale, forKey: DailyCatsPage.grantKey)
                d.set(false, forKey: DailyCatsPage.hideKey)
                XCTAssertTrue(DailyCatsPage.hidden(d))
                DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false, visibility: current)
                XCTAssertFalse(DailyCatsPage.hidden(d))
                XCTAssertEqual(DailyCatsPage.read(d, custom: true), .recent)
                XCTAssertTrue(LedgerWidgetPrivacy.isCurrent(scope, in: d))
                XCTAssertTrue(LedgerWidgetPrivacy.canDisplay(d))
            }
        }
    }

    func testInitialEyeMigrationAndReset() throws {
        try runWithGroup { d, _, _ in
            XCTAssertFalse(DailyCatsPage.hidden(d))
            d.set(true, forKey: DailyCatsPage.hideKey)
            let previous = try XCTUnwrap(DailyCatsPage.visibilityID(d))
            DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false, visibility: "")
            XCTAssertTrue(DailyCatsPage.hidden(d))
            DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false, visibility: previous)
            XCTAssertFalse(DailyCatsPage.hidden(d))
            DailyCatsPage.setFromApp(hidden: true, in: d)
            DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false, visibility: previous)
            XCTAssertTrue(DailyCatsPage.hidden(d))
            DailyCatsPage.setFromApp(hidden: false, in: d)
            XCTAssertFalse(DailyCatsPage.hidden(d))
            DailyCatsPage.reset(d)
            for key in [DailyCatsPage.hideKey, DailyCatsPage.visibilityKey, DailyCatsPage.grantKey] {
                XCTAssertNil(d.object(forKey: key))
            }
            XCTAssertFalse(DailyCatsPage.hidden(d))
        }
    }

    func testDamagedEyeRequiresExplicitRepair() throws {
        try runWithGroup { d, _, _ in
            for key in [DailyCatsPage.hideKey, DailyCatsPage.visibilityKey] {
                for bad in ["", "initial", 0, true, Data([1]), nil] as [Any?] {
                    if key == DailyCatsPage.hideKey, bad is Bool { continue }
                    DailyCatsPage.setFromApp(hidden: true, in: d)
                    DailyCatsPage.setFromApp(hidden: false, in: d)
                    let old = try XCTUnwrap(DailyCatsPage.visibilityID(d))
                    d.set(bad, forKey: key)
                    XCTAssertNil(DailyCatsPage.visibilityID(d))
                    XCTAssertTrue(DailyCatsPage.hidden(d))
                    DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false, visibility: old)
                    XCTAssertTrue(DailyCatsPage.hidden(d))
                    DailyCatsPage.setFromApp(hidden: false, in: d)
                    XCTAssertFalse(DailyCatsPage.hidden(d))
                }
            }
        }
    }

    func testEyeCannotOverrideFaceIDGlobalMaskOrPrivateConfiguration() throws {
        try runWithGroup { d, now, digest in
            for key in [MeowneysDailyDigest.restrictedKey, "widgetHideBalances"] {
                d.set(true, forKey: DailyCatsPage.hideKey)
                for lockValue in [true, "invalid", nil] as [Any?] {
                    d.set(lockValue, forKey: key)
                    XCTAssertFalse(DailyCatsPage.canToggle(d, privateMode: false))
                    DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: false,
                                        visibility: try XCTUnwrap(DailyCatsPage.visibilityID(d)))
                    XCTAssertTrue(DailyCatsPage.hidden(d))
                    XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now, privateMode: false))
                }
                d.set(false, forKey: key)
            }
            DailyCatsPage.setFromWidget(hidden: false, in: d, privateMode: true,
                                        visibility: try XCTUnwrap(DailyCatsPage.visibilityID(d)))
            XCTAssertTrue(DailyCatsPage.hidden(d))
            d.set(false, forKey: DailyCatsPage.hideKey)
            XCTAssertNil(DailyCatsDetails.read(d, content: .summary(digest), now: now, privateMode: true))
            XCTAssertEqual(DailyWidgetContent.read(group: d, privateMode: true, now: now,
                                                    supportedCurrency: { _ in true }), .restricted)
        }
    }

    func testOldTimelineCannotDisplayClearedOrReplacedDetails() throws {
        try runWithGroup { d, now, digest in
            let content = DailyWidgetContent.summary(digest)
            let details = try XCTUnwrap(DailyCatsDetails.read(d, content: content, now: now, privateMode: false))
            func render(_ panel: DailyCatsDetails?) -> DailyWidgetContent {
                content.checkedForDisplay(group: d, details: panel, now: now, supportedCurrency: { $0 == "HKD" })
            }
            XCTAssertEqual(render(details), content)
            let changed = DailyCatsDetails(day: digest.day, currency: "HKD", pending: 0,
                                           categories: details.categories, recent: [])
            d.set(try JSONEncoder().encode(changed), forKey: DailyCatsDetails.key)
            XCTAssertEqual(render(details), .waiting)
            XCTAssertEqual(render(changed), content)
            XCTAssertEqual(render(nil), content)
            d.removeObject(forKey: DailyCatsDetails.key)
            XCTAssertEqual(render(details), .waiting)
            d.removeObject(forKey: MeowneysDailyDigest.storageKey)
            XCTAssertEqual(render(nil), .waiting)
        }
    }

    func testOldTotalsCannotBeCombinedWithNewDailyPanels() throws {
        try runWithGroup { d, now, digest in
            let content = DailyWidgetContent.summary(digest)
            let details = try XCTUnwrap(DailyCatsDetails.read(d, content: content, now: now, privateMode: false))
            func render(_ date: Date) -> DailyWidgetContent {
                content.checkedForDisplay(group: d, details: details, now: date, supportedCurrency: { $0 == "HKD" })
            }
            XCTAssertEqual(render(now), content)
            XCTAssertEqual(render(now.addingTimeInterval(100000)), .waiting)
            DailyCatsPage.setFromApp(hidden: true, in: d)
            XCTAssertEqual(render(now), .restricted)
            DailyCatsPage.setFromApp(hidden: false, in: d)
            let changed = MeowneysDailyDigest(day: digest.day, currency: digest.currency,
                spending: 700, entries: 1, expenses: 1, openChecks: 0, previousWeekAverage: nil)
            d.set(try JSONEncoder().encode(changed), forKey: MeowneysDailyDigest.storageKey)
            XCTAssertEqual(render(now), .waiting)
            d.set(true, forKey: "widgetHideBalances")
            XCTAssertEqual(render(now), .restricted)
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

    func testLedgerRequiresFreshPublicSnapshotAndPreservesDailyEye() throws {
        try runWithGroup { d, now, _ in
            XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(d))
            LedgerWidgetPrivacy.finishPublication(in: d)
            XCTAssertTrue(LedgerWidgetPrivacy.canDisplay(d))
            DailyCatsPage.setFromWidget(hidden: true, in: d, privateMode: false,
                                        visibility: try XCTUnwrap(DailyCatsPage.visibilityID(d)))
            XCTAssertTrue(LedgerWidgetPrivacy.canDisplay(d))
            XCTAssertEqual(DailyWidgetContent.read(group: d, privateMode: false, now: now,
                                                   supportedCurrency: { _ in true }), .restricted)
            XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(nil))
        }
    }

    func testLockClearsWidgetDataWithoutClearingNavigationOrQueue() throws {
        try runWithGroup { d, _, _ in
            LedgerWidgetPrivacy.finishPublication(in: d)
            d.set(3, forKey: "widgetPage")
            d.set("queued", forKey: "widgetQueuedActionsJSON")
            d.set(true, forKey: DailyCatsPage.hideKey)
            DailyCatsPage.turn(1, custom: true, in: d)
            let snapshot = ["widgetTodayExpenseMinor", "widgetMonthExpenseMinor", "widgetWeekExpenseMinor",
                            "widgetBudgetMinor", "widgetPendingCount", "widgetRecentMerchant", "widgetSnapshotDay",
                            "widgetRecentExpenseMinor", "widgetPendingItemsJSON", "widgetRecentItemsJSON",
                            "widgetCategoriesJSON"]
            for key in snapshot { d.set("Demo HK$38", forKey: key) }
            for _ in 0..<2 { LedgerWidgetPrivacy.conceal(in: d) }
            XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(d))
            for key in snapshot + [DailyCatsDetails.key, MeowneysDailyDigest.storageKey] {
                XCTAssertNil(d.object(forKey: key), key)
            }
            XCTAssertEqual(d.string(forKey: "widgetQueuedActionsJSON"), "queued")
            XCTAssertEqual(d.integer(forKey: "widgetPage"), 3)
            XCTAssertEqual(DailyCatsPage.read(d, custom: true), .pending)
            XCTAssertTrue(DailyCatsPage.hidden(d))
            d.set(false, forKey: MeowneysDailyDigest.restrictedKey)
            d.set(false, forKey: "widgetHideBalances")
            // A Daily cats refresh alone must not resurrect the old timeline.
            XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(d))
            LedgerWidgetPrivacy.finishPublication(in: d)
            XCTAssertTrue(LedgerWidgetPrivacy.canDisplay(d))
            XCTAssertTrue(DailyCatsPage.hidden(d))
        }
    }

    func testMalformedOrMissingWidgetPolicyNeverRevealsAmounts() throws {
        try runWithGroup { d, now, _ in
            LedgerWidgetPrivacy.finishPublication(in: d)
            for flag in [MeowneysDailyDigest.restrictedKey, "widgetHideBalances"] {
                for damaged in [true, 0, 0.0, 1, "false", "0", Data(), nil] as [Any?] {
                    d.set(damaged, forKey: flag)
                    XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(d))
                    XCTAssertFalse(DailyCatsPage.canToggle(d, privateMode: false))
                    let content = DailyWidgetContent.read(group: d, privateMode: false, now: now,
                                                          supportedCurrency: { _ in true })
                    if case .summary = content { XCTFail("Untrusted flag revealed data") }
                }
                d.set(false, forKey: flag)
            }
            for damaged in [false, "true", 1, 1.0, Data(), nil] as [Any?] {
                d.set(damaged, forKey: LedgerWidgetPrivacy.readyKey)
                XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(d))
            }
            d.set(0, forKey: DailyCatsPage.hideKey)
            XCTAssertTrue(DailyCatsPage.hidden(d))
        }
    }

    func testChangingWidgetScopeDropsBothCachesAndRejectsOldEntries() throws {
        try runWithGroup { d, _, _ in
            let localName = "test.scope." + UUID().uuidString
            let local = try XCTUnwrap(UserDefaults(suiteName: localName))
            defer { local.removePersistentDomain(forName: localName) }
            let privateScope = "synthetic-personal-hkd"
            XCTAssertTrue(LedgerWidgetPrivacy.prepare(scope: privateScope, in: d, local: local))
            let first = try XCTUnwrap(LedgerWidgetPrivacy.revision(in: d))
            XCTAssertTrue(LedgerWidgetPrivacy.isCurrent(first, in: d))
            d.set(false, forKey: "widgetHideBalances")
            d.set(false, forKey: DailyCatsPage.hideKey)
            d.set(3, forKey: "widgetPage")
            d.set("queued", forKey: "widgetQueuedActionsJSON")
            for key in LedgerWidgetPrivacy.snapshotKeys {
                d.set("demo", forKey: key)
                local.set("demo", forKey: key)
            }
            d.set(Data([1]), forKey: MeowneysDailyDigest.storageKey)
            d.set(Data([2]), forKey: DailyCatsDetails.key)
            LedgerWidgetPrivacy.finishPublication(in: d)
            XCTAssertFalse(LedgerWidgetPrivacy.prepare(scope: privateScope, in: d, local: local))
            XCTAssertTrue(LedgerWidgetPrivacy.canDisplay(d))
            XCTAssertEqual(d.string(forKey: "widgetRecentMerchant"), "demo")
            XCTAssertNil(d.object(forKey: LedgerWidgetPrivacy.localScopeKey))
            XCTAssertFalse(first.contains(privateScope))

            for next in ["other-hkd", "other-usd", privateScope] {
                XCTAssertTrue(LedgerWidgetPrivacy.prepare(scope: next, in: d, local: local))
                XCTAssertFalse(LedgerWidgetPrivacy.isCurrent(first, in: d))
                for key in LedgerWidgetPrivacy.snapshotKeys {
                    XCTAssertNil(d.object(forKey: key))
                    XCTAssertNil(local.object(forKey: key))
                }
                XCTAssertNil(d.data(forKey: MeowneysDailyDigest.storageKey))
                XCTAssertNil(d.data(forKey: DailyCatsDetails.key))
                XCTAssertEqual(d.string(forKey: "widgetQueuedActionsJSON"), "queued")
                XCTAssertEqual(d.integer(forKey: "widgetPage"), 3)
                XCTAssertFalse(DailyCatsPage.hidden(d))
                d.set(false, forKey: "widgetHideBalances")
                d.set(false, forKey: MeowneysDailyDigest.restrictedKey)
                XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(d))
                LedgerWidgetPrivacy.finishPublication(in: d)
                XCTAssertTrue(LedgerWidgetPrivacy.canDisplay(d))
                XCTAssertFalse(LedgerWidgetPrivacy.isCurrent(first, in: d))
            }
        }
    }

    func testConcealAndDamagedRevisionInvalidateRenderedAmounts() throws {
        try runWithGroup { d, _, _ in
            LedgerWidgetPrivacy.finishPublication(in: d)
            let prior = try XCTUnwrap(LedgerWidgetPrivacy.revision(in: d))
            LedgerWidgetPrivacy.conceal(in: d)
            XCTAssertNil(LedgerWidgetPrivacy.revision(in: d))
            XCTAssertFalse(LedgerWidgetPrivacy.isCurrent(prior, in: d))
            d.set(false, forKey: "widgetHideBalances")
            LedgerWidgetPrivacy.finishPublication(in: d)
            XCTAssertTrue(LedgerWidgetPrivacy.canDisplay(d))
            XCTAssertFalse(LedgerWidgetPrivacy.isCurrent(prior, in: d))
            for malformed in [nil, 1, "private", Data(), String(repeating: "0", count: 36)] as [Any?] {
                d.set(malformed, forKey: LedgerWidgetPrivacy.revisionKey)
                XCTAssertFalse(LedgerWidgetPrivacy.isCurrent(nil, in: d))
                XCTAssertFalse(LedgerWidgetPrivacy.canDisplay(d))
            }
        }
    }

    func testWidgetActionReferenceSurvivesReloadAndRejectsReplacement() throws {
        let first = UUID()
        let other = UUID()
        let original = try XCTUnwrap(LedgerWidgetPrivacy.actionReference(first))
        let copy = try JSONDecoder().decode(UUID.self, from: JSONEncoder().encode(first))
        XCTAssertEqual(original, LedgerWidgetPrivacy.actionReference(copy))
        XCTAssertNotEqual(original, LedgerWidgetPrivacy.actionReference(other))
        XCTAssertNil(LedgerWidgetPrivacy.actionReference(nil as UUID?))
        XCTAssertNil(LedgerWidgetPrivacy.actionReference(String(repeating: "x", count: 1200)))
    }

    func testDisplayReferenceRejectsStaleWidgetActionsAfterEditingTheSameRow() throws {
        let id = UUID()
        func ref(_ row: UUID?, _ amount: Int = 3800, _ merchant: String = "海岸冰室",
                 _ direction: String = "expense", _ category: String = "餐飲",
                 _ en: String = "Food") -> String? {
            LedgerWidgetPrivacy.displayReference(
                row, minor: amount, merchant: merchant, direction: direction,
                category: category, categoryEn: en)
        }
        let visible = try XCTUnwrap(ref(id))
        let reloaded = try JSONDecoder().decode(UUID.self, from: JSONEncoder().encode(id))
        XCTAssertEqual(visible, ref(reloaded))
        XCTAssertNil(ref(nil))
        XCTAssertNotEqual(visible, LedgerWidgetPrivacy.actionReference(id))
        XCTAssertNotEqual(visible, ref(UUID()))
        XCTAssertNotEqual(visible, ref(id, 6800))
        XCTAssertNotEqual(visible, ref(id, -3800))
        XCTAssertNotEqual(visible, ref(id, 3800, "早餐店"))
        XCTAssertNotEqual(visible, ref(id, 3800, "海岸冰室", "income"))
        XCTAssertNotEqual(visible, ref(id, 3800, "海岸冰室", "expense", "交通"))
        XCTAssertNotEqual(visible, ref(id, 3800, "海岸冰室", "expense", "餐飲", "Dining"))
        XCTAssertNotEqual(ref(id, 3800, "A|B", "C"), ref(id, 3800, "A", "B|C"))
        XCTAssertEqual(Data(base64Encoded: visible)?.count, 32)
        XCTAssertFalse(visible.contains("海岸冰室"))
    }
}
