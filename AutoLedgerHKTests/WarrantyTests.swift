import XCTest
#if canImport(AutoLedgerHK)
@testable import AutoLedgerHK
#endif

final class WarrantyTests: XCTestCase {
    private var calendar: Calendar {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return g
    }
    private func time(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func day(_ y: Int, _ m: Int, _ d: Int) -> WarrantyDay {
        WarrantyDay(time(y,m,d), calendar: calendar)
    }
    private func sample() -> ReceiptWarranty {
        var item = ReceiptWarranty(title: "耳機")
        item.purchased = day(2026,1,31)
        item.expiry = day(2027,1,31)
        return item
    }
    private var temporary: WarrantyFiles {
        WarrantyFiles(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    func testMonthEndAndLeapAnniversary() {
        XCTAssertEqual(day(2024,2,29).adding(.month, 12, calendar: calendar), day(2025,2,28))
        XCTAssertEqual(day(2027,1,31).adding(.month, 3, calendar: calendar), day(2027,4,30))
        XCTAssertEqual(day(2026,12,31).remaining(from: time(2027,1,1,0), calendar: calendar), -1)
        XCTAssertEqual(day(2026,12,31).remaining(from: time(2026,12,31,23), calendar: calendar), 0)
    }

    func testCivilDatesSurviveTimeZoneAndDST() {
        var ny = calendar
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        let date = day(2026,3,9)
        XCTAssertEqual(ny.component(.hour, from: date.date(ny)), 9)
        XCTAssertEqual(ny.component(.day, from: date.date(ny)), 9)
        XCTAssertEqual(date.remaining(from: day(2026,3,7).date(ny), calendar: ny), 2)
    }

    func testReminderLeadAndLateEntry() {
        var item = sample()
        let now = time(2026,12,1)
        for (lead, result) in [(30,1), (14,17), (7,24)] {
            item.leadDays = lead
            XCTAssertEqual(item.plannedDay(previous: nil, now: now, calendar: calendar), day(2027,1,result))
        }
        XCTAssertEqual(item.plannedDay(previous: nil, now: time(2027,1,29,8), calendar: calendar), day(2027,1,29))
        XCTAssertEqual(item.plannedDay(previous: nil, now: time(2027,1,29,9), calendar: calendar), day(2027,1,30))
        XCTAssertEqual(item.plannedDay(previous: nil, now: time(2027,1,31,8), calendar: calendar), item.expiry)
        XCTAssertNil(item.plannedDay(previous: nil, now: time(2027,1,31,9), calendar: calendar))
        XCTAssertNil(item.plannedDay(previous: nil, now: time(2027,2,1), calendar: calendar))
    }

    func testEditingPhotoDoesNotRefireAndSwitchOffWorks() {
        var saved = sample()
        saved.reminder = day(2027,1,1)
        let after = time(2027,1,8)
        var edit = saved
        edit.photo = UUID()
        edit.title = "New name"
        edit.reminder = edit.plannedDay(previous: saved, now: after, calendar: calendar)
        XCTAssertEqual(edit.reminder, saved.reminder)
        XCTAssertTrue(ReceiptWarranty.upcoming([edit], at: after, otherPending: 0, calendar: calendar).isEmpty)
        edit.leadDays = 7
        XCTAssertEqual(edit.plannedDay(previous: saved, now: after, calendar: calendar), day(2027,1,24))
        edit.leadDays = nil
        XCTAssertTrue(edit.validDetails)
        edit.reminder = edit.plannedDay(previous: saved, now: after, calendar: calendar)
        XCTAssertNil(edit.reminder)
        XCTAssertTrue(edit.valid)
        edit.expiry = day(2025,12,31)
        XCTAssertFalse(edit.validDetails)
    }

    func testAdmissionLeavesSlotsAndOrdersByReminderDate() {
        let now = time(2026,12,1)
        let items = (1...28).reversed().map { n -> ReceiptWarranty in
            var w = sample()
            w.reminder = day(2027,1,n)
            return w
        }
        let selected = ReceiptWarranty.upcoming(items, at: now, otherPending: 58, calendar: calendar)
        XCTAssertEqual(selected.map(\.reminder), [day(2027,1,1), day(2027,1,2)])
        XCTAssertEqual(ReceiptWarranty.upcoming(items, at: now, otherPending: 0, calendar: calendar).count, 24)
        XCTAssertTrue(ReceiptWarranty.upcoming(items, at: now, otherPending: 64, calendar: calendar).isEmpty)
        XCTAssertTrue(ReceiptWarranty.upcoming(items, at: time(2027,2,1), otherPending: 0, calendar: calendar).isEmpty)
    }

    func testOnlyInternalNotificationRoutesToSettings() {
        XCTAssertEqual(DeepLinkPolicy.notificationDestination(identifier: sample().noticeID, userInfoDestination: nil), "warranty")
        XCTAssertNil(DeepLinkPolicy.notificationDestination(identifier: "warranty-garbage", userInfoDestination: nil))
        XCTAssertNil(DeepLinkPolicy.notificationDestination(identifier: sample().noticeID, userInfoDestination: "none"))
        XCTAssertEqual(DeepLinkPolicy.tabIndex(for: "warranty"), 4)
        XCTAssertNil(DeepLinkPolicy.destination(for: URL(string: "meowneys://warranty")!))
    }

    func testAttachmentReplaceRemoveAndReset() throws {
        let store = temporary
        defer { try? store.erase() }
        XCTAssertEqual(try store.read(), [])
        var first = sample()
        let a = UUID(), b = UUID()
        first.photo = a
        try store.commit([first], newPhoto: (a,Data([1,2,3])))
        XCTAssertEqual(try store.read(), [first])
        XCTAssertEqual(try Data(contentsOf: store.url(for: a)), Data([1,2,3]))
        first.photo = b
        try store.commit([first], newPhoto: (b,Data([7])))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: a).path))
        XCTAssertEqual(try Data(contentsOf: store.url(for: b)), Data([7]))
        first.photo = nil
        try store.commit([first])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: b).path))
        try store.commit([])
        XCTAssertEqual(try store.read(), [])
        try store.commit([first])
        try store.erase()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder.path))
        try store.erase()
    }

    func testInvalidReplacementKeepsOriginalAndCorruptIndexFailsClosed() throws {
        let store = temporary
        defer { try? store.erase() }
        let item = sample()
        try store.commit([item])
        XCTAssertThrowsError(try store.commit([item,item]))
        var edit = item
        edit.title = "  "
        XCTAssertThrowsError(try store.commit([edit]))
        let file = UUID()
        edit = item
        edit.photo = file
        XCTAssertThrowsError(try store.commit([edit], newPhoto: (file,Data())))
        XCTAssertEqual(try store.read(), [item])
        try Data([0x42]).write(to: store.index)
        XCTAssertThrowsError(try store.read())
    }
}
