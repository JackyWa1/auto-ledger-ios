import SwiftUI
import SwiftData
import Combine
import WidgetKit
import UserNotifications

/// One background scan supplies the home card, summary, Smart Check and
/// both widgets. UI observers never receive SwiftData objects from the worker.
@MainActor
final class DailyCheckCenter: ObservableObject {
    static let shared = DailyCheckCenter()
    @Published private(set) var snapshot = SmartCheckSnapshot()
    @Published private(set) var failed = false
    private var completed: DailyCheckScope?
    private var running: DailyCheckScope?
    private var task: Task<Void, Never>?
    private var revision = 0
    private var needsReload = false
    private let worker = DailyCheckWorker()

    var digest: MeowneysDailyDigest? { snapshot.digest }
    var ledger: String { completed?.ledger ?? "" }

    private func cancel() {
        revision &+= 1
        task?.cancel()
        task = nil
        running = nil
    }

    private func forget() {
        completed = nil
        if digest != nil { snapshot = SmartCheckSnapshot() }
    }

    /// Navigation can reuse the current result or attach to a running job.
    /// An explicit refresh or a saved transaction invalidates cached data.
    func ensureLoaded() {
        let scope = DailyCheckScope.current()
        guard !scope.masked, running != scope, completed != scope else { return }
        refresh()
    }

    func waitForRefresh() async {
        await task?.value
    }

    func refresh(forceReload: Bool = false, debounce: Bool = false) {
        let scope = DailyCheckScope.current()
        if scope.masked {
            clearWidget(forceReload: forceReload)
            return
        }
        if forceReload { needsReload = true }
        if running == scope && forceReload { return }
        cancel()
        if let old = completed, old.ledger != scope.ledger || old.hidden != scope.hidden
            || old.day != scope.day || old.currency != scope.currency {
            forget()
            removeSharedData()
        }
        if scope.locked { removeSharedData() }
        if failed { failed = false }
        running = scope
        let token = revision
        let container = SharedModelContainer.shared
        task = Task { @MainActor in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(150)) }
                try Task.checkCancellation()
                let result = try await worker.load(container: container, scope: scope)
                guard token == revision, !Task.isCancelled else { return }
                running = nil
                task = nil
                guard scope == DailyCheckScope.current() else {
                    refresh(debounce: true)
                    return
                }
                completed = scope
                snapshot = result
                publish(result.digest, details: result.widgetDetails, forceReload: needsReload)
                needsReload = false
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                running = nil
                task = nil
                forget()
                failed = true
                removeSharedData(forceReload: needsReload)
                needsReload = false
            }
        }
    }

    private var widgetDefaults: UserDefaults? {
        let id = SharedModelContainer.appGroupID
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil else { return nil }
        return UserDefaults(suiteName: id)
    }

    private func reloadWidgets() {
        for kind in MeowneysDailyDigest.widgetKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    func clearWidget(forceReload: Bool = false) {
        cancel()
        forget()
        if failed { failed = false }
        removeSharedData(forceReload: forceReload || needsReload)
        needsReload = false
    }

    private func removeSharedData(forceReload: Bool = false) {
        let group = widgetDefaults
        let wasVisible = group?.object(forKey: MeowneysDailyDigest.storageKey) != nil
            || group?.object(forKey: DailyCatsDetails.key) != nil
        let restricted = FeatureStore.hideBalances || FeatureStore.faceIDEnabled
        let changed = group.map { $0.bool(forKey: MeowneysDailyDigest.restrictedKey) != restricted } ?? false
        if changed { group?.set(restricted, forKey: MeowneysDailyDigest.restrictedKey) }
        if wasVisible {
            group?.removeObject(forKey: MeowneysDailyDigest.storageKey)
            group?.removeObject(forKey: DailyCatsDetails.key)
        }
        if forceReload || wasVisible || changed {
            reloadWidgets()
        }
    }

    private func publish(_ value: MeowneysDailyDigest?, details: DailyCatsDetails?, forceReload: Bool) {
        guard !FeatureStore.hideBalances, !FeatureStore.faceIDEnabled, let aggregate = value,
              let group = widgetDefaults,
              let encoded = try? JSONEncoder().encode(aggregate) else {
            removeSharedData(forceReload: forceReload)
            return
        }
        // A Daily cats update must not revive the previous ledger's
        // merchant lists under a new currency while its tab is off screen.
        if WidgetSnapshot.prepareScope(in: group) {
            WidgetCenter.shared.reloadTimelines(ofKind: LedgerWidgetPrivacy.kind)
        }
        // The ledger tab might never have appeared on this launch. Publish all
        // required metadata together before asking WidgetKit for a new timeline.
        let language = AppLanguage.isEnglish ? "en" : "zh-Hant"
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let panels = details.flatMap { try? encoder.encode($0) }
        if !forceReload,
           group.data(forKey: DailyCatsDetails.key) == panels,
           LedgerWidgetPrivacy.flag(group, MeowneysDailyDigest.restrictedKey) == false,
           LedgerWidgetPrivacy.flag(group, "widgetHideBalances") == false,
           group.string(forKey: "widgetDisplayCurrency") == aggregate.currency,
           group.string(forKey: "widgetLanguage") == language,
           let saved = group.data(forKey: MeowneysDailyDigest.storageKey),
           (try? JSONDecoder().decode(MeowneysDailyDigest.self, from: saved)) == aggregate { return }
        group.set(panels, forKey: DailyCatsDetails.key)
        group.set(encoded, forKey: MeowneysDailyDigest.storageKey)
        group.set(aggregate.currency, forKey: "widgetDisplayCurrency")
        group.set(language, forKey: "widgetLanguage")
        group.set(false, forKey: "widgetHideBalances")
        group.set(false, forKey: MeowneysDailyDigest.restrictedKey)
        reloadWidgets()
    }
}

/// Debounce saves and preference updates. Do not scan in the scrolling List's body.
struct DailyCheckMonitor: View {
    let transactions: [LedgerTransaction]
    @Environment(\.scenePhase) private var scene
    @State private var revision = 0
    @State private var hiddenAccounts = FeatureStore.hiddenAccounts
    @AppStorage("smartCheckV1") private var reviews = Data()
    @AppStorage("currentLedger") private var ledger = "個人"
    @AppStorage("hideBalances") private var hidden = false
    @AppStorage("faceIDEnabled") private var locked = false
    @AppStorage("displayCurrency") private var currency = "HKD"
    @AppStorage("exchangeRates") private var rates = Data()
    @AppStorage("recurringRules") private var rules = Data()
    @AppStorage("featureSubscriptionsEnabled") private var subscriptions = true

    private struct Inputs: Equatable {
        let count, revision: Int
        let ledger, currency: String
        let hidden, locked, subscriptions, active: Bool
        let accounts: [String]
        let reviews, rates, rules: Data
    }

    var body: some View {
        let inputs = Inputs(count: transactions.count, revision: revision,
                            ledger: ledger, currency: currency, hidden: hidden,
                            locked: locked, subscriptions: subscriptions, active: scene == .active,
                            accounts: hiddenAccounts, reviews: reviews, rates: rates, rules: rules)
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in
                revision &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                revision &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification,
                                                              object: UserDefaults.standard).receive(on: RunLoop.main)) { _ in
                let accounts = FeatureStore.hiddenAccounts
                if hiddenAccounts != accounts {
                    DailyCheckCenter.shared.clearWidget()
                    hiddenAccounts = accounts
                }
            }
            .task(id: inputs) { @MainActor in
                guard !Task.isCancelled else { return }
                let center = DailyCheckCenter.shared
                if inputs.hidden || (inputs.locked && !inputs.active) {
                    center.clearWidget()
                    return
                }
                guard inputs.active else { return }
                center.refresh(debounce: true)
            }
    }
}

struct SmartCheckDestination: ViewModifier {
    @Binding var isOpen: Bool
    @AppStorage("smartCheckOpenAt") private var requestedAt = 0.0
    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: $isOpen) { SmartCheckView() }
            .onChange(of: requestedAt, initial: true) { _, time in
                guard time != 0 else { return }
                requestedAt = 0
                if DeepLinkPolicy.isFresh(storedAt: time) { isOpen = true }
            }
    }
}

struct DailyCheckHomeCard: View {
    @AppStorage(LedgerOptions.starryCats) private var starryCats = false
    // Keep presentation state local to this row. Changing it doesn't rerun
    // the ledger's widget signature, month grouping or navigation handlers.
    @State private var showingSummary = false

    @ObservedObject private var center = DailyCheckCenter.shared
    @AppStorage("appLanguage") private var language = "system"
    @AppStorage("currentLedger") private var ledger = "個人"
    @AppStorage("hideBalances") private var hidden = false
    @AppStorage("displayCurrency") private var currency = "HKD"

    private func t(_ zh: String, _ en: String) -> String { AppLanguage.text(zh, en, code: language) }

    var body: some View {
        Button {
            showingSummary = true
        } label: {
            HStack(spacing: 12) {
                if starryCats {
                    Image(systemName: "moon.stars.fill").font(.title3)
                        .foregroundStyle(StarryPalette.gold).frame(width: 42, height: 42)
                        .background(StarryPalette.sky, in: Circle()).accessibilityHidden(true)
                } else {
                    MeowneyLogoAvatar(size: 42)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("雙貓每日總結", "Daily cat summary"))
                        .font(.caption.bold()).foregroundStyle(Theme.secondaryText)
                        .accessibilityIdentifier("ledger.dailySummaryTitle")
                    if hidden || FeatureStore.hideBalances {
                        Text(t("智能查錯", "Smart Check")).font(.headline)
                        Text(t("已隱藏帳目詳情", "Details hidden")).font(.caption)
                    } else if let value = center.digest, center.ledger == ledger,
                              value.currency == FeatureStore.displayCurrency, Calendar.current.isDateInToday(value.day) {
                        Text(value.openChecks > 0
                             ? t("有 \(value.openChecks) 項待核對", "\(value.openChecks) to review")
                             : t("暫時冇項目要核對", "Nothing to review"))
                            .font(.headline)
                            .foregroundStyle(value.openChecks > 0 ? (starryCats ? StarryPalette.lavender : Theme.accentLight) : Theme.text)
                        let total = value.spending.map { LedgerFormat.display($0) } ?? "—"
                        Text(t("今日 \(value.entries) 筆 · 已確認支出 \(total)",
                               "\(value.entries) today · Confirmed spending \(total)"))
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    } else {
                        Text(t("智能查錯", "Smart Check")).font(.headline)
                        Text(t("睇雙貓今日總結", "Open today’s summary")).font(.caption)
                    }
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold())
                    .foregroundStyle(Theme.accentLight).accessibilityHidden(true)
            }.padding(12).foregroundStyle(Theme.text).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(t("開啟雙貓每日總結", "Open daily cat summary"))
        .accessibilityIdentifier("ledger.smartCheck")
        .privacySensitive()
        .sheet(isPresented: $showingSummary) {
            NavigationStack {
                DailySummaryPage()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(t("完成", "Done")) { showingSummary = false }
                                .accessibilityIdentifier("summary.done")
                        }
                    }
            }
        }
    }
}

struct DailyCatSummary: View {
    let digest: MeowneysDailyDigest
    let open: Int
    var starryCats = false
    @AppStorage("appLanguage") private var language = "system"
    private func t(_ zh: String, _ en: String) -> String { AppLanguage.text(zh, en, code: language) }

    private var spending: String {
        guard let delta = digest.change else {
            return t("今日有 \(digest.expenses) 筆已確認支出。",
                     "\(digest.expenses) confirmed expenses today.")
        }
        if delta == 0 { return t("今日支出同過去 7 日平均一樣。", "Spending matches the previous 7-day average.") }
        let amount = LedgerFormat.display(abs(delta))
        return delta > 0
            ? t("今日比過去 7 日平均多使 \(amount)。", "\(amount) above the previous 7-day average.")
            : t("今日比過去 7 日平均少使 \(amount)。", "\(amount) below the previous 7-day average.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            line(t("艾路", "Ai Lo"), spending, starryCats ? StarryPalette.gold : Color.orange)
            line(t("伊路", "Yi Lo"),
                 open > 0 ? t("有 \(open) 項待核對，喺「智能查錯」可以逐筆睇。",
                              "\(open) to review. See each item in Smart Check.")
                          : t("暫時冇發現要核對嘅項目。", "Nothing to review right now."),
                 starryCats ? StarryPalette.ice : Theme.accentLight)
        }
    }

    private func line(_ name: String, _ message: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "cat.fill").foregroundStyle(color).accessibilityHidden(true)
            (Text(name + "  ").bold().foregroundColor(color) + Text(message))
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DailyReminderToggle: View {
    @AppStorage("appLanguage") private var language = "system"
    @AppStorage("notificationsEnabled") private var master = true
    @AppStorage("dailyCheckReminder") private var enabled = false
    @State private var denied = false
    private func t(_ zh: String, _ en: String) -> String { AppLanguage.text(zh, en, code: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { master && enabled }, set: { newValue in
                if !newValue {
                    enabled = false
                    denied = false
                    DailyReminderSync.cancel()
                    return
                }
                denied = false
                NotificationHelper.requestAuthorization { granted in
                    enabled = granted && master
                    denied = !granted
                }
            })) {
                Label(t("晚上 9 點提醒睇總結", "Daily summary at 9 PM"), systemImage: "moon.stars")
            }
            .accessibilityIdentifier("daily.reminder")
            .disabled(!master)
            Text(master
                 ? t("通知唔會顯示金額或商戶。撳入去睇雙貓總結。",
                     "Tap for the cats’ summary. Notifications hide amounts and merchants.")
                 : t("請先喺一般設定啟用通知。", "Enable notifications in General first."))
                .font(.footnote).foregroundStyle(Theme.secondaryText)
            if denied {
                Button(t("去 iOS 設定開啟通知", "Open notification settings")) {
                    NotificationHelper.openSystemSettings()
                }
            }
        }
    }
}

/// A repeating local prompt works offline, even when iOS suspends the app.
/// All figures are calculated when opened, so the lock screen never shows old totals.
struct DailyReminderSync: ViewModifier {
    @AppStorage("dailyCheckReminder") private var enabled = false
    @AppStorage("notificationsEnabled") private var master = true
    @AppStorage("appLanguage") private var language = "system"
    @Environment(\.scenePhase) private var phase
    private struct Key: Equatable {
        let enabled, master, active: Bool
        let language: String
    }

    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [MeowneysDailyDigest.notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [MeowneysDailyDigest.notificationID])
    }

    func body(content: Content) -> some View {
        let key = Key(enabled: enabled, master: master, active: phase == .active, language: language)
        return content.task(id: key) { @MainActor in
            guard key.master && key.enabled else { Self.cancel(); return }
            guard key.active else { return }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard !Task.isCancelled else { return }
            let granted = NotificationHelper.canDeliverImmediately(status: settings.authorizationStatus)
            guard MeowneysDailyDigest.canNotify(optedIn: enabled, master: master, authorized: granted)
            else {
                Self.cancel()
                if !granted { enabled = false }
                return
            }
            let notice = UNMutableNotificationContent()
            notice.title = AppLanguage.text("雙貓今日總結", "Your daily cat summary", code: language)
            notice.body = AppLanguage.text("艾路同伊路等你一齊睇今日支出同待核對項目。",
                                           "Review today’s spending and Smart Check with Ai Lo and Yi Lo.", code: language)
            notice.userInfo = ["meowneysDestination": MeowneysDailyDigest.route]
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: DateComponents(hour: MeowneysDailyDigest.reminderHour, minute: 0), repeats: true)
            let request = UNNotificationRequest(identifier: MeowneysDailyDigest.notificationID,
                                                content: notice, trigger: trigger)
            do { try await center.add(request) }
            catch { if !Task.isCancelled { enabled = false } }
            if !master || !enabled { Self.cancel() }
        }
    }
}
