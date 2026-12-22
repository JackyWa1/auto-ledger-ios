import Foundation

/// Treat a date printed on a receipt as a civil date, even after a time-zone change.
struct WarrantyDay: Codable, Equatable, Comparable {
    let year, month, day: Int

    static var local: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .autoupdatingCurrent
        return cal
    }

    init(_ date: Date, calendar: Calendar = local) {
        year = calendar.component(.year, from: date)
        month = calendar.component(.month, from: date)
        day = calendar.component(.day, from: date)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    var trigger: DateComponents {
        DateComponents(year: year, month: month, day: day, hour: 9, minute: 0)
    }

    func date(_ calendar: Calendar = local) -> Date {
        calendar.date(from: trigger) ?? .distantPast
    }

    func adding(_ unit: Calendar.Component, _ value: Int, calendar: Calendar = local) -> Self {
        Self(calendar.date(byAdding: unit, value: value, to: date(calendar)) ?? date(calendar),
             calendar: calendar)
    }

    func remaining(from now: Date = Date(), calendar: Calendar = local) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                to: calendar.startOfDay(for: date(calendar))).day ?? 0
    }
}

struct ReceiptWarranty: Codable, Equatable, Identifiable {
    let id: UUID
    var title: String
    var purchased, expiry: WarrantyDay
    var photo: UUID?
    var leadDays: Int?
    var reminder: WarrantyDay?

    static let prefix = "warranty-"
    var noticeID: String { Self.prefix + id.uuidString }
    static let leads = [7, 14, 30]
    static let terms = [3, 6, 12, 24, 36]

    init(title: String = "", purchase: Date = Date()) {
        id = UUID()
        self.title = title
        purchased = WarrantyDay(purchase)
        expiry = purchased.adding(.month, 12)
        leadDays = 30
    }

    var validDetails: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && purchased <= expiry
        && (leadDays.map { Self.leads.contains($0) } ?? true)
    }

    var valid: Bool {
        validDetails && (reminder.map { $0 <= expiry && leadDays != nil } ?? true)
    }

    /// If added late, choose the next 09:00 once, at save time. Opening the app or
    /// editing only the photo must never roll a delivered reminder into tomorrow.
    func plannedDay(previous: Self?, now: Date = Date(), calendar: Calendar = WarrantyDay.local) -> WarrantyDay? {
        guard let leadDays, Self.leads.contains(leadDays), expiry.date(calendar) > now else { return nil }
        if let previous, previous.id == id, previous.leadDays == leadDays, previous.expiry == expiry {
            return previous.reminder
        }
        let nominal = expiry.adding(.day, -leadDays, calendar: calendar)
        if nominal.date(calendar) > now { return nominal }
        let today = WarrantyDay(now, calendar: calendar)
        let next = today.date(calendar) > now ? today : today.adding(.day, 1, calendar: calendar)
        return next <= expiry ? next : nil
    }

    static func upcoming(_ all: [Self], at now: Date, otherPending: Int, calendar: Calendar = WarrantyDay.local) -> [Self] {
        let capacity = max(0, min(24, 60 - max(0, otherPending)))
        let future = all.filter { record in
            guard record.valid, let day = record.reminder else { return false }
            return day.date(calendar) > now
        }.sorted {
            if $0.reminder != $1.reminder { return ($0.reminder ?? $0.expiry) < ($1.reminder ?? $1.expiry) }
            return $0.noticeID < $1.noticeID
        }
        return Array(future.prefix(capacity))
    }
}

/// No SwiftData migration or ledger backup fields. The small index is read on
/// launch and a single receipt is read on demand. Each replacement writes a
/// fresh file before atomically committing its name, preserving the old copy on error.
struct WarrantyFiles {
    let folder: URL
    var index: URL { folder.appendingPathComponent("records.json") }
    func url(for id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".jpg") }

    static var device: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(folder: base.appendingPathComponent("ReceiptWarranties", isDirectory: true))
    }

    func read() throws -> [ReceiptWarranty] {
        let data: Data
        do { data = try Data(contentsOf: index) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        let records = try JSONDecoder().decode([ReceiptWarranty].self, from: data)
        guard records.allSatisfy({ $0.valid }), Set(records.map({ $0.id })).count == records.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return records
    }

    func commit(_ records: [ReceiptWarranty], newPhoto: (UUID, Data)? = nil) throws {
        guard records.allSatisfy({ $0.valid }), Set(records.map({ $0.id })).count == records.count else {
            throw CocoaError(.fileWriteUnknown)
        }
        let fm = FileManager.default
        var dir = folder
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var options: Data.WritingOptions = .atomic
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        options.insert(.completeFileProtection)
        #endif
        if let (key, data) = newPhoto {
            guard !data.isEmpty, !fm.fileExists(atPath: url(for: key).path),
                  records.contains(where: { $0.photo == key }) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url(for: key), options: options)
        }
        do {
            try JSONEncoder().encode(records).write(to: index, options: options)
        } catch {
            if let (key, _) = newPhoto { try? fm.removeItem(at: url(for: key)) }
            throw error
        }
        let keep = Set(records.compactMap { $0.photo }.map { url(for: $0).lastPathComponent })
        let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in entries where file.pathExtension == "jpg" && !keep.contains(file.lastPathComponent) {
            try? fm.removeItem(at: file)
        }
    }

    func erase() throws {
        do { try FileManager.default.removeItem(at: folder) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { return }
    }
}
