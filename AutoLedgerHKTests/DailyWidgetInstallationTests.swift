import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class DailyWidgetInstallationTests: XCTestCase {
    func testDailyAndOriginalWidgetsHaveDifferentKinds() {
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: true, kinds: ["AutoLedgerWidget"]), .notAdded)
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: true, kinds: []), .notAdded)
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: nil, kinds: ["AutoLedgerWidget", MeowneysDailyDigest.widgetKind]), .customOnly)
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: true, kinds: [MeowneysDailyDigest.standardKind]), .added)
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: true, kinds: MeowneysDailyDigest.widgetKinds), .added)
    }

    func testCustomWidgetsKeepTheirOriginalKindAndSeparateConfiguration() {
        XCTAssertEqual(MeowneysDailyDigest.widgetKind, "MeowneysDailyWidget")
        XCTAssertNotEqual(MeowneysDailyDigest.standardKind, MeowneysDailyDigest.widgetKind)
        XCTAssertEqual(Set(MeowneysDailyDigest.widgetKinds), [MeowneysDailyDigest.standardKind, MeowneysDailyDigest.widgetKind])
    }

    func testUnavailableConfigurationDoesNotImplyMissingExtension() {
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: true, kinds: nil), .unknown)
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: nil, kinds: []), .unknown)
        XCTAssertEqual(DailyWidgetInstallation.resolve(embedded: false, kinds: []), .missingExtension)
    }

    func testInspectEmbeddedExtensionsByType() throws {
        let plugins = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: plugins, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: plugins) }
        XCTAssertEqual(DailyWidgetInstallation.hasWidget(in: plugins), false)
        let bundle = plugins.appendingPathComponent("Resigned.appex")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        XCTAssertNil(DailyWidgetInstallation.hasWidget(in: plugins))
        let url = bundle.appendingPathComponent("Info.plist")
        for name in ["com.apple.share-services", "com.apple.widgetkit-extension"] {
            let dict = ["NSExtension": ["NSExtensionPointIdentifier": name]]
            let bytes = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
            try bytes.write(to: url)
            XCTAssertEqual(DailyWidgetInstallation.hasWidget(in: plugins), name == "com.apple.widgetkit-extension")
        }
    }
}

extension DailyWidgetInstallationTests {
    func testUnsharedAndPrivateStatesCarryNoAmounts() {
        let now = Date()
        XCTAssertEqual(DailyWidgetContent.read(group: nil, privateMode: false, now: now,
                                              supportedCurrency: { _ in true }), .unavailable)
        XCTAssertEqual(DailyWidgetContent.read(group: nil, privateMode: true, now: now,
                                              supportedCurrency: { _ in true }), .restricted)
    }

    func testWidgetRequiresCurrentVisibleDataAndHonorsLock() throws {
        let suite = "DailyWidgetTests." + UUID().uuidString
        let group = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { group.removePersistentDomain(forName: suite) }
        let now = Date()
        let day = Calendar.current.startOfDay(for: now)
        let data = MeowneysDailyDigest(day: day, currency: "HKD", spending: 5200, entries: 3,
                                    expenses: 1, openChecks: 2, previousWeekAverage: nil)
        func read(_ date: Date, privateMode: Bool = false) -> DailyWidgetContent {
            DailyWidgetContent.read(group: group, privateMode: privateMode, now: date,
                                    supportedCurrency: { $0 == "HKD" })
        }
        XCTAssertEqual(read(now), .waiting)
        group.set(true, forKey: MeowneysDailyDigest.restrictedKey)
        XCTAssertEqual(read(now), .restricted)
        group.removeObject(forKey: MeowneysDailyDigest.restrictedKey)
        group.set(try JSONEncoder().encode(data), forKey: MeowneysDailyDigest.storageKey)
        group.set("HKD", forKey: "widgetDisplayCurrency")
        group.set(false, forKey: "widgetHideBalances")
        XCTAssertEqual(read(now), .waiting)
        group.set(false, forKey: MeowneysDailyDigest.restrictedKey)
        XCTAssertEqual(read(now), .summary(data))
        XCTAssertEqual(read(now, privateMode: true), .restricted)
        group.set(true, forKey: MeowneysDailyDigest.restrictedKey)
        XCTAssertEqual(read(now), .restricted)
        group.set(false, forKey: MeowneysDailyDigest.restrictedKey)
        group.set(true, forKey: "widgetHideBalances")
        XCTAssertEqual(read(now), .restricted)
        group.set("invalid", forKey: "widgetHideBalances")
        XCTAssertEqual(read(now), .waiting)
        group.set(false, forKey: "widgetHideBalances")
        XCTAssertEqual(read(Calendar.current.date(byAdding: .day, value: 1, to: day)!), .waiting)
        group.set("JPY", forKey: "widgetDisplayCurrency")
        XCTAssertEqual(read(now), .waiting)
        group.set("HKD", forKey: "widgetDisplayCurrency")
        group.removeObject(forKey: MeowneysDailyDigest.storageKey)
        XCTAssertEqual(read(now), .waiting)
    }

    func testDelayedWidgetReadRetriesBeforeMidnight() {
        let now = Date()
        let midnight = now.addingTimeInterval(8 * 3600)
        XCTAssertEqual(DailyWidgetContent.waiting.refreshDate(now: now, midnight: midnight), now.addingTimeInterval(900))
        XCTAssertEqual(DailyWidgetContent.waiting.refreshDate(now: midnight.addingTimeInterval(-120), midnight: midnight), midnight)
        XCTAssertEqual(DailyWidgetContent.restricted.refreshDate(now: now, midnight: midnight), midnight)
    }
}
