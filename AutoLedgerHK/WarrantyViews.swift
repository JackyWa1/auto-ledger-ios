import SwiftUI
import UIKit
import Combine
import ImageIO
import PhotosUI
import UserNotifications

private func wText(_ zh: String, _ en: String) -> String { AppLanguage.text(zh, en) }

private func wDate(_ day: WarrantyDay) -> String {
    day.date().formatted(.dateTime.year().month().day().locale(Locale(identifier: AppLanguage.isEnglish ? "en_HK" : "zh_HK")))
}

@MainActor
private struct WarrantyPermissionView: View {
    @ObservedObject private var library = WarrantyLibrary.shared
    @AppStorage("notificationsEnabled") private var master = true

    var body: some View {
        if !master {
            Text(wText("Meowneys 通知總開關已關閉。保養會照樣儲存，開返通知先會有提醒。",
                       "Meowneys notifications are off. Warranties can still be saved. Enable notifications to receive reminders."))
                .foregroundStyle(.orange)
        } else if library.permission == .denied {
            Text(wText("iPhone 未允許通知，暫時收唔到提醒。", "iPhone notifications are disabled. Reminders cannot be sent."))
                .foregroundStyle(.orange)
            Button(wText("打開 iPhone 設定", "Open iPhone Settings")) {
                NotificationHelper.openSystemSettings()
            }
        } else if library.permission == .notDetermined {
            Button(wText("允許保養提醒", "Allow reminders")) { library.askIfNeeded() }
        }
    }
}

@MainActor
struct WarrantyListView: View {
    @ObservedObject private var library = WarrantyLibrary.shared
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var now = Date()

    var body: some View {
        let ordered = library.records.sorted { $0.expiry < $1.expiry }
        let today = WarrantyDay(now)
        List {
            Section {
                if library.readFailed {
                    Text(wText("暫時讀唔到保養紀錄，請解鎖後重試。", "Unable to read warranties. Unlock the device and try again."))
                    Button(wText("重試", "Retry")) { library.refresh() }
                } else {
                    NavigationLink { WarrantyEditView() } label: {
                        Label(wText("新增保養紀錄", "Add warranty"), systemImage: "plus.circle.fill")
                            .foregroundStyle(Theme.accentLight)
                    }
                    .accessibilityIdentifier("warranty.add")
                    WarrantyPermissionView()
                }
            } footer: {
                Text(wText("所有帳本共用。保養同另存嘅收據相片只留喺呢部機，唔包括喺帳本備份。請保留收據正本。",
                           "Shared across ledgers on this device. Ledger backups exclude warranties and receipt copies. Keep your original receipts."))
            }
            .listRowBackground(Theme.card)
            if ordered.isEmpty && !library.readFailed {
                Section {
                    Label(wText("買咗新電器？由交易嘅「收據」欄另存保養，或者喺上面新增一項。",
                                "Bought an appliance? Save a warranty from the receipt in a transaction, or add one here."),
                          systemImage: "calendar.badge.clock")
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Theme.card)
            }
            rows(ordered.filter { $0.expiry >= today }, title: wText("保養中", "In warranty"))
            rows(ordered.filter { $0.expiry < today }.reversed(), title: wText("已過期", "Expired"))
            if ordered.contains(where: { $0.reminder != nil }) {
                Section {
                    Text(wText("按到期提醒時間，優先安排最近 24 項。iOS 通知名額不足時會減少，重新打開 App 會再檢查。",
                               "Up to 24 of the nearest reminders are scheduled, subject to available iOS slots. Reopening the app checks again."))
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                .listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(wText("收據保養提醒", "Receipt warranties"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear { now = Date(); library.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            now = Date()
            library.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in now = Date() }
    }

    @ViewBuilder
    private func rows(_ items: [ReceiptWarranty], title: String) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    NavigationLink {
                        WarrantyEditView(existing: item)
                    } label: {
                        row(item)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    private func row(_ item: ReceiptWarranty) -> some View {
        let days = item.expiry.remaining(from: now)
        return VStack(alignment: .leading, spacing: 6) {
            Label(hideBalances ? wText("保養紀錄", "Warranty") : item.title,
                  systemImage: item.photo == nil ? "doc" : "photo")
                .font(.headline).foregroundStyle(Theme.text).lineLimit(2)
            let left = days < 0 ? wText("已過期", "Expired") :
                days == 0 ? wText("今日到期", "Expires today") : wText("仲有 \(days) 日", "\(days) days left")
            Text(left + " · " + wDate(item.expiry)).font(.subheadline)
                .foregroundStyle(days <= 30 ? Theme.expenseLight : Theme.secondaryText)
            if let day = item.reminder, day.date() > now {
                if library.queued.contains(item.noticeID) {
                    Label(wDate(day) + " 09:00", systemImage: "bell.fill")
                        .font(.caption).foregroundStyle(Theme.accentLight)
                } else if !library.syncing {
                    Label(wText("未排到通知", "Reminder not scheduled"), systemImage: "bell.slash")
                        .font(.caption).foregroundStyle(.orange)
                }
            } else if days >= 0 {
                Text(item.leadDays == nil ? wText("提醒已關閉", "Reminder off") :
                        wText("提醒時間已過", "Reminder time has passed"))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .privacySensitive()
        .padding(.vertical, 3)
    }
}

@MainActor
struct WarrantyEditView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = WarrantyLibrary.shared
    private let previous: ReceiptWarranty?
    @State private var draft: ReceiptWarranty
    @State private var months: Int
    @State private var replacement: Data?
    @State private var image: UIImage?
    @State private var selection: PhotosPickerItem?
    @State private var failedPhoto = false
    @State private var largePhoto = false
    @State private var confirmDeletion = false
    @State private var saveFailed = false

    init(existing: ReceiptWarranty? = nil, merchant: String = "", date: Date = Date(), photo: Data? = nil) {
        previous = existing
        let initial = existing ?? ReceiptWarranty(title: merchant, purchase: date)
        _draft = State(initialValue: initial)
        _months = State(initialValue: ReceiptWarranty.terms.first {
            initial.purchased.adding(.month, $0) == initial.expiry
        } ?? 0)
        _replacement = State(initialValue: photo)
    }

    var body: some View {
        Form {
            product
            receipt
            reminder
            Section {
                if previous != nil {
                    Button(wText("刪除保養紀錄", "Delete warranty"), role: .destructive) { confirmDeletion = true }
                }
            } footer: {
                Text(wText("呢份保養紀錄同收據副本獨立儲存，所有帳本共用。取消、修改或刪除原交易都唔會改動呢份紀錄。帳本備份唔包括保養資料。",
                           "Warranties and receipt copies are saved separately across all ledgers on this device. Canceling, changing or deleting the transaction leaves them intact. Ledger backups exclude them."))
            }
            .listRowBackground(Theme.card)
        }
        .privacySensitive()
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(previous == nil ? wText("新增保養", "Add warranty") : wText("保養詳情", "Warranty details"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(wText("儲存", "Save")) {
                    do {
                        try library.save(draft, previous: previous, replacement: replacement)
                        dismiss()
                    } catch { saveFailed = true }
                }
                .disabled(!draft.validDetails || selection != nil || library.readFailed)
                .accessibilityIdentifier("warranty.save")
            }
        }
        .onAppear {
            library.refresh()
            if image == nil {
                let data = replacement ?? draft.photo.flatMap { try? Data(contentsOf: WarrantyFiles.device.url(for: $0)) }
                image = data.flatMap { UIImage(data: $0) }
                failedPhoto = image == nil && (draft.photo != nil || replacement != nil)
            }
        }
        .task(id: selection) { await loadPhoto() }
        .alert(wText("未能儲存變更", "Changes could not be saved"), isPresented: $saveFailed) {
            Button(wText("知道", "OK"), role: .cancel) {}
        } message: {
            Text(wText("請檢查可用空間，再開啟紀錄重試。", "Check available storage and reopen the record to try again."))
        }
        .confirmationDialog(wText("永久刪除保養同收據副本？原交易會保留。", "Delete this warranty and receipt copy? The transaction will be kept."),
                            isPresented: $confirmDeletion, titleVisibility: .visible) {
            Button(wText("永久刪除", "Delete permanently"), role: .destructive) {
                guard let previous else { return }
                do { try library.remove(previous); dismiss() }
                catch { saveFailed = true }
            }
        }
    }

    private var product: some View {
        Section(wText("貨品", "Item")) {
            TextField(wText("貨品或商戶名稱", "Item or merchant name"), text: $draft.title)
                .accessibilityIdentifier("warranty.title")
            DatePicker(wText("購買日期", "Purchase date"), selection: Binding(
                get: { draft.purchased.date() }, set: {
                    draft.purchased = WarrantyDay($0)
                    if months > 0 { draft.expiry = draft.purchased.adding(.month, months) }
                }), displayedComponents: .date)
            Picker(wText("保養期", "Warranty period"), selection: $months) {
                ForEach(ReceiptWarranty.terms, id: \.self) { n in
                    Text(wText("\(n) 個月", "\(n) months")).tag(n)
                }
                Text(wText("自訂", "Custom")).tag(0)
            }
            .onChange(of: months) { _, n in
                if n > 0 { draft.expiry = draft.purchased.adding(.month, n) }
            }
            DatePicker(wText("到期日", "Expires"), selection: Binding(
                get: { draft.expiry.date() }, set: { draft.expiry = WarrantyDay($0); months = 0 }
            ), displayedComponents: .date)
            if draft.expiry < draft.purchased {
                Text(wText("到期日唔可以早過購買日期。", "Expiry cannot be before purchase."))
                    .foregroundStyle(Theme.expenseLight)
            } else {
                Text(wText("請核對保養證上嘅到期日，可以直接改日期。","Check the expiry on your warranty certificate. You can change the date above."))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .listRowBackground(Theme.card)
    }

    private var reminder: some View {
        Section(wText("一次性本機提醒", "One-time local notification")) {
            Picker(wText("提醒時間", "Remind me"), selection: $draft.leadDays) {
                Text(wText("關閉", "Off")).tag(nil as Int?)
                ForEach(ReceiptWarranty.leads, id: \.self) { n in
                    Text(wText("提早 \(n) 日", "\(n) days before")).tag(Optional(n))
                }
            }
            if draft.leadDays != nil {
                if let day = draft.plannedDay(previous: previous), day.date() > Date() {
                    Label(wText("預計 ", "Planned for ") + wDate(day) + " 09:00", systemImage: "bell")
                        .font(.subheadline).foregroundStyle(Theme.accentLight)
                    Text(wText("如果已過提前日子，會改用到期前或當日最近一次朝早 9 點。通知唔會顯示商戶、貨品或金額。",
                               "Late entries use the next 9 am through the expiry date. Notifications omit the merchant, item and amount."))
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                    WarrantyPermissionView()
                } else {
                    Text(wText("提醒時間已過，只會儲存紀錄。", "The reminder time has passed. Only the record will be saved."))
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
        }
        .listRowBackground(Theme.card)
    }

    private var receipt: some View {
        Section(wText("收據相片", "Receipt photo")) {
            PhotosPicker(selection: $selection, matching: .images) {
                Label(image == nil ? wText("附上相片", "Attach photo") : wText("更換相片", "Replace photo"),
                      systemImage: "photo.on.rectangle")
            }
            if selection != nil { ProgressView() }
            if failedPhoto {
                Text(wText("讀唔到相片，請再揀一張。", "Could not read the image. Choose another photo."))
                    .font(.footnote).foregroundStyle(Theme.expenseLight)
            }
            if let image {
                Button { largePhoto.toggle() } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxHeight: largePhoto ? nil : 160)
                        .accessibilityLabel(wText("放大或縮細收據", "Expand or collapse receipt"))
                }
            }
            if image != nil || draft.photo != nil || replacement != nil {
                Button(wText("移除收據副本", "Remove receipt copy"), role: .destructive) {
                    selection = nil
                    draft.photo = nil
                    replacement = nil
                    image = nil
                    failedPhoto = false
                }
            }
        }
        .listRowBackground(Theme.card)
    }

    private func loadPhoto() async {
        guard let item = selection else { return }
        let data = try? await item.loadTransferable(type: Data.self)
        guard !Task.isCancelled, selection == item else { return }
        defer { if !Task.isCancelled, selection == item { selection = nil } }
        guard let data, data.count <= 64 * 1024 * 1024 else { failedPhoto = true; return }
        let jpeg = await Task.detached(priority: .userInitiated) { () -> Data? in
            // Decode a bounded, correctly rotated thumbnail instead of the
            // full camera image. Only the re-encoded JPEG reaches storage.
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3000,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { return nil }
            return ReceiptImageProcessor.jpegData(from: UIImage(cgImage: photo))
        }.value
        guard !Task.isCancelled, selection == item else { return }
        guard let jpeg, let small = UIImage(data: jpeg) else { failedPhoto = true; return }
        image = small
        replacement = jpeg
        failedPhoto = false
    }
}
