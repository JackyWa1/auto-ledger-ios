import SwiftUI
import UserNotifications

@MainActor
final class WarrantyLibrary: ObservableObject {
    static let shared = WarrantyLibrary()
    @Published private(set) var records: [ReceiptWarranty] = []
    @Published private(set) var readFailed = false
    @Published private(set) var permission: UNAuthorizationStatus?
    @Published private(set) var queued = Set<String>()
    @Published private(set) var syncing = false
    private var revision = 0
    private var loaded = false
    private let files = WarrantyFiles.device

    func refresh() {
        if !loaded {
            do {
                records = try files.read()
                readFailed = false
                loaded = true
            } catch {
                readFailed = true
                if FeatureStore.notificationsEnabled { return }
            }
        }
        revision += 1
        if syncing { return }
        syncing = true
        Task { @MainActor in
            // Serialize reconciliations. A save, deletion or switch change that
            // overlaps an async iOS call always gets a subsequent pass.
            while true {
                let version = revision
                await reconcile(version)
                if version == revision { break }
            }
            syncing = false
        }
    }

    func save(_ value: ReceiptWarranty, previous: ReceiptWarranty?, replacement: Data?) throws {
        guard loaded, records.first(where: { $0.id == value.id }) == previous else {
            throw CocoaError(.fileWriteUnknown)
        }
        var item = value
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.reminder = item.plannedDay(previous: previous)
        var attachment: (UUID, Data)?
        if let replacement {
            let id = UUID()
            item.photo = id
            attachment = (id, replacement)
        }
        let next = records.filter { $0.id != item.id } + [item]
        try files.commit(next, newPhoto: attachment)
        records = next
        invalidate(item.noticeID)
        refresh()
        if let date = item.reminder, date.date() > Date(), FeatureStore.notificationsEnabled {
            askIfNeeded()
        }
    }

    func remove(_ record: ReceiptWarranty) throws {
        guard loaded, records.contains(record) else { throw CocoaError(.fileWriteUnknown) }
        let next = records.filter { $0.id != record.id }
        try files.commit(next)
        records = next
        invalidate(record.noticeID)
        refresh()
    }

    func erase() throws {
        try files.erase()
        records = []
        loaded = true
        readFailed = false
        queued = []
        refresh()
    }

    func askIfNeeded() {
        Task { @MainActor in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard FeatureStore.notificationsEnabled, settings.authorizationStatus == .notDetermined else { return }
            NotificationHelper.requestAuthorization { _ in
                Task { @MainActor in WarrantyLibrary.shared.refresh() }
            }
        }
    }

    private func invalidate(_ id: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [id])
        center.removePendingNotificationRequests(withIdentifiers: [id])
        queued.remove(id)
    }

    private func reconcile(_ version: Int) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let pending = await center.pendingNotificationRequests()
        guard version == revision else { return }
        permission = status
        let enabled = FeatureStore.notificationsEnabled && NotificationHelper.canDeliverImmediately(status: status)
        let ours = pending.filter { $0.identifier.hasPrefix(ReceiptWarranty.prefix) }
        let desired = enabled ? ReceiptWarranty.upcoming(records, at: Date(),
                            otherPending: pending.count - ours.count) : []
        let keep = Set(desired.map(\.noticeID))
        let stale = ours.map(\.identifier).filter { !keep.contains($0) }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        if !enabled {
            let delivered = await center.deliveredNotifications()
            guard version == revision else { return }
            let ids = delivered.map(\.request.identifier).filter { $0.hasPrefix(ReceiptWarranty.prefix) }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
        let title = AppLanguage.text("收據保養提醒", "Warranty reminder")
        let body = AppLanguage.text("有保養就快到期，打開 Meowneys 查看收據。", "A warranty is expiring soon. Open Meowneys to check your receipt.")
        var accepted = Set<String>()
        for item in desired {
            guard version == revision, FeatureStore.notificationsEnabled else { break }
            guard let date = item.reminder, date.date() > Date() else { continue }
            if let old = ours.first(where: { $0.identifier == item.noticeID }),
               let trigger = old.trigger as? UNCalendarNotificationTrigger,
               trigger.dateComponents == date.trigger, old.content.title == title, old.content.body == body {
                accepted.insert(item.noticeID)
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: date.trigger, repeats: false)
            let request = UNNotificationRequest(identifier: item.noticeID, content: content, trigger: trigger)
            do {
                try await center.add(request)
                accepted.insert(item.noticeID)
            } catch {
                // Only show queued status for requests accepted by the system.
                continue
            }
        }
        if version == revision { queued = accepted }
    }
}

struct WarrantyReminderSync: ViewModifier {
    @AppStorage("notificationsEnabled") private var master = true
    @AppStorage("appLanguage") private var language = "system"
    @Environment(\.scenePhase) private var phase
    private struct Key: Equatable {
        let master, active: Bool
        let language: String
    }

    func body(content: Content) -> some View {
        let key = Key(master: master, active: phase == .active, language: language)
        return content.onChange(of: key, initial: true) { _, value in
            if value.active || !value.master { WarrantyLibrary.shared.refresh() }
        }
    }
}
