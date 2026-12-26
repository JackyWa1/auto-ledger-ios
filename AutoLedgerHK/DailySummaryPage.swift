import SwiftUI
import WidgetKit

@MainActor
struct DailySummaryPage: View {
    @AppStorage(LedgerOptions.starryCats) private var starryCats = false
    @ObservedObject private var center = DailyCheckCenter.shared
    @AppStorage("appLanguage") private var language = "system"
    @AppStorage("hideBalances") private var hidden = false
    @AppStorage("currentLedger") private var ledger = "個人"
    private func t(_ zh: String, _ en: String) -> String { AppLanguage.text(zh, en, code: language) }

    private var today: MeowneysDailyDigest? {
        guard !hidden, !FeatureStore.hideBalances, center.ledger == ledger,
              let value = center.digest, Calendar.current.isDateInToday(value.day),
              value.currency == FeatureStore.displayCurrency else { return nil }
        return value
    }

    var body: some View {
        List {
            Section {
                if hidden || FeatureStore.hideBalances {
                    Label(t("已隱藏帳目。可以喺「設定 → 一般」關閉「隱藏結餘」。",
                            "To see amounts, turn off Hide balances in Settings → General."),
                          systemImage: "eye.slash")
                } else if let value = today {
                    summary(value)
                } else if center.failed {
                    Button {
                        center.refresh()
                    } label: {
                        Label(t("暫時讀唔到總結，撳呢度再試", "Couldn’t read the summary. Try again."),
                              systemImage: "arrow.clockwise")
                    }
                } else {
                    ProgressView(t("整理緊今日交易…", "Preparing today’s summary…"))
                }
            }
            .listRowBackground(starryCats ? StarryPalette.sky : Theme.heroGradient)
            Section {
                NavigationLink {
                    SmartCheckView()
                } label: {
                    HStack {
                        Label(t("智能查錯", "Smart Check"), systemImage: "checkmark.shield")
                        Spacer()
                        if let value = today, value.openChecks > 0 {
                            Text(t("\(value.openChecks) 項待核對", "\(value.openChecks) to review"))
                                .foregroundStyle(Theme.accentLight).privacySensitive()
                        }
                    }
                }
                .accessibilityIdentifier("summary.smartCheck")
                DailyReminderToggle()
                NavigationLink {
                    DailyWidgetGuide()
                } label: {
                    Label(t("主畫面小工具 Widget", "Home Screen widget"), systemImage: "rectangle.grid.2x2")
                }
                .accessibilityIdentifier("summary.dailyWidget")
            }
            .listRowBackground(starryCats ? StarryPalette.card : Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(starryCats ? StarryPalette.canvas : Theme.background)
        .readableContentWidth()
        .navigationTitle(t("雙貓每日總結", "Daily cat summary"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { if today == nil { center.ensureLoaded() } }
        .refreshable {
            await center.refresh()
            await center.waitForRefresh()
        }
    }

    private func summary(_ value: MeowneysDailyDigest) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if starryCats {
                    Image("CatsAtNight").resizable().scaledToFit()
                        .frame(width: 78).accessibilityHidden(true)
                } else {
                    MeowneyLogoAvatar(size: 44)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("今日已確認支出", "Confirmed spending today")).font(.subheadline)
                    Text(value.spending.map { LedgerFormat.display($0) } ?? "—")
                        .font(.title2.bold()).monospacedDigit().minimumScaleFactor(0.65)
                        .accessibilityIdentifier("summary.total")
                }
            }
            Text(t("今日 \(value.entries) 筆交易 · \(value.openChecks) 項待核對",
                   "\(value.entries) transactions today · \(value.openChecks) to review"))
                .font(.subheadline.bold())
            Divider()
            DailyCatSummary(digest: value, open: value.openChecks, starryCats: starryCats)
            if let average = value.previousWeekAverage {
                let amount = LedgerFormat.display(average)
                Text(t("過去 7 日平均每日支出 \(amount)", "7-day daily average \(amount)"))
                    .font(.footnote).foregroundStyle(starryCats ? StarryPalette.lavender : Theme.heroCaption)
            } else {
                Text(t("過去 7 日有至少 3 日錄得已確認支出，就可以比較每日平均。",
                       "Comparisons start with confirmed spending on at least 3 of the past 7 days."))
                    .font(.footnote).foregroundStyle(starryCats ? StarryPalette.lavender : Theme.heroCaption)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(starryCats ? Theme.text : Color.primary)
        .padding(.vertical, 8)
        .privacySensitive()
    }
}

@MainActor
struct DailyWidgetGuide: View {
    @AppStorage("appLanguage") private var language = "system"
    @AppStorage("hideBalances") private var hidden = false
    @AppStorage("faceIDEnabled") private var locked = false
    @Environment(\.scenePhase) private var phase
    @State private var installed: DailyWidgetInstallation?
    @ObservedObject private var center = DailyCheckCenter.shared
    @State private var requested = false
    @State private var generation = 0

    private func t(_ zh: String, _ en: String) -> String { AppLanguage.text(zh, en, code: language) }

    private var shared: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedModelContainer.appGroupID) != nil
    }

    @State private var hideDailyCats = false

    private var dailyGroup: UserDefaults? {
        shared ? UserDefaults(suiteName: SharedModelContainer.appGroupID) : nil
    }

    private func setDailyMask(_ value: Bool) {
        guard let group = dailyGroup else { return }
        hideDailyCats = value
        DailyCatsPage.setFromApp(hidden: value, in: group)
        for kind in MeowneysDailyDigest.widgetKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        if !value { center.refresh(forceReload: true) }
    }

    private var widgetPrivacy: some View {
        Section(t("顯示與私隱", "Display and privacy")) {
            Toggle(isOn: Binding(get: { hideDailyCats }, set: { setDailyMask($0) })) {
                Label(t("隱藏雙貓小工具資料", "Hide Daily cats details"),
                      systemImage: hideDailyCats ? "eye.slash" : "eye")
            }
            .disabled(dailyGroup == nil)
            .accessibilityIdentifier("dailyWidget.hideDetails")
            if hidden || FeatureStore.hideBalances {
                Label(t("已開啟「隱藏結餘」，所有記帳小工具都會隱藏交易同金額。",
                        "Hide balances is on. All ledger widgets hide transaction details and amounts."), systemImage: "eye.slash")
            }
            if locked || FeatureStore.faceIDEnabled {
                Label(t("生物辨識鎖已開啟，小工具會隱藏帳目。請解鎖 App 查看同確認交易。",
                        "Biometric lock hides your ledger on widgets. Unlock the app to see or confirm transactions."), systemImage: "lock.fill")
            }
            Text(t("中型卡撳左右箭嘴，原地切換今日總結、待確認、本月分類、最近交易。眼仔可切換所有雙貓小工具嘅顯示，包括商戶同金額。自訂版若揀咗「私隱模式」，長按該張卡，去「編輯小工具」改為「支出優先」或「查錯優先」。",
                   "Use the medium widget arrows for summary, pending, categories and recent. The eye controls visibility for all Daily cats widgets, including merchants and amounts. For a Custom widget set to Private, hold it and choose Edit Widget, then Spending first or Smart Check first."))
                .font(.footnote).foregroundStyle(Theme.secondaryText)
        }.listRowBackground(Theme.card)
    }

    private func check() {
        hideDailyCats = DailyCatsPage.hidden(dailyGroup)
        generation += 1
        let id = generation
        let plugins = Bundle.main.builtInPlugInsURL ?? Bundle.main.bundleURL.appendingPathComponent("PlugIns")
        let embedded = DailyWidgetInstallation.hasWidget(in: plugins)
        WidgetCenter.shared.getCurrentConfigurations { result in
            let kinds = (try? result.get())?.map(\.kind)
            DispatchQueue.main.async {
                guard generation == id else { return }
                installed = DailyWidgetInstallation.resolve(embedded: embedded, kinds: kinds)
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch installed {
        case .added:
            Label(t("已加入標準版雙貓小工具", "Standard Daily cats added"), systemImage: "checkmark.circle.fill")
        case .customOnly:
            Label(t("已加入自訂版雙貓小工具", "Custom Daily cats added"), systemImage: "checkmark.circle.fill")
        case .notAdded:
            Label(t("未偵測到雙貓小工具", "Daily cats not detected"), systemImage: "rectangle.badge.plus")
        case .missingExtension:
            Label(t("安裝包缺少小工具，請核對簽署時有冇保留 Widget Extension。",
                    "This installation has no widget extension. Check that signing preserved the extension."),
                  systemImage: "exclamationmark.triangle")
        case .unknown:
            Label(t("暫時查唔到狀態，請喺主畫面確認。", "Status unavailable. Check your Home Screen."),
                  systemImage: "questionmark.circle")
        case nil:
            ProgressView(t("檢查緊小工具…", "Checking widgets…"))
        }
    }

    var body: some View {
        List {
            widgetPrivacy
            Section(t("雙貓今日總結", "Daily cats")) {
                status.font(.headline).accessibilityIdentifier("dailyWidget.status")
                if installed == .customOnly {
                    Text(t("如果見到灰格，請移除嗰張小工具，再加「雙貓今日總結（標準）」。保留 Meowneys App 同帳目。",
                           "If you see grey blocks, replace that widget with Daily cats (Standard). Keep the app and your records."))
                        .font(.subheadline)
                }
                if !shared {
                    Text(t("App 讀唔到共用資料夾。請核對 App 同小工具嘅 App Group 簽署權限。你仍然可以喺 App 睇每日總結。",
                           "Shared storage is unavailable. Check App Group signing for the app and extension. Your summary is still available in the app."))
                        .foregroundStyle(Theme.accentLight)
                }
                Button {
                    center.refresh(forceReload: true)
                    requested = true
                    check()
                } label: {
                    Label(t("重新整理小工具", "Refresh widget"), systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("dailyWidget.refresh")
                if requested {
                    Text(center.failed
                         ? t("讀取總結失敗，請再試一次。", "Couldn’t load the summary. Try again.")
                         : t("已收到更新要求，顯示時間由 iOS 決定。如果仍然係灰格，移除呢張小工具再加返，保留 App。",
                             "Refresh requested. iOS decides when to update. If grey blocks remain, remove and add the widget again. Keep the app installed."))
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                        .accessibilityIdentifier("dailyWidget.requested")
                }
            }.listRowBackground(Theme.card)
            Section(t("點樣加入主畫面", "Add to Home Screen")) {
                step(1, t("返 iPhone 主畫面，長按空白位，揀「編輯」→「加入小工具」或「＋」。",
                          "Hold an empty spot on your Home Screen. Tap Edit → Add Widget or +."))
                step(2, t("搜尋 Meowneys，左右掃到「雙貓今日總結（標準）」，揀小型或中型，再撳「加入小工具」。",
                          "Search for Meowneys. Swipe to Daily cats (Standard), choose small or medium, then tap Add Widget."))
                step(3, t("中型卡可以撳箭嘴轉頁。想調整總結次序，請加「雙貓今日總結（自訂）」，再長按揀「編輯小工具」。",
                          "Use the medium widget arrows to change pages. To reorder the summary, add Daily cats (Custom), then hold it and tap Edit Widget."))
            }.listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .readableContentWidth()
        .navigationTitle(t("主畫面小工具 Widget", "Home Screen widget"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onChange(of: phase, initial: true) { _, state in if state == .active { check() } }
    }

    private func step(_ number: Int, _ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "\(number).circle.fill").foregroundStyle(Theme.accentLight)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
    }
}
