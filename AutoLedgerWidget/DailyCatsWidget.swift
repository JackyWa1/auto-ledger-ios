import SwiftUI
import WidgetKit
import AppIntents
import UIKit

enum CatsWidgetFocus: String, AppEnum {
    case spending, review, discreet
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Display"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .spending: "Spending first", .review: "Smart Check first", .discreet: "Private"
    ]
}

struct CatsWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Daily cats"
    static var description = IntentDescription("Choose which total appears first, or hide all figures.")
    @Parameter(title: "Display", default: .spending)
    var focus: CatsWidgetFocus
}

// Synchronous locking keeps the read/modify/write operation together, never
// holds the lock across an await, and never calls the main app or a transaction action.
private enum CatsWidgetActions {
    static func turn(_ delta: Int, custom: Bool) {
        SnapshotStore.lock.lock()
        defer { SnapshotStore.lock.unlock() }
        guard let group = SnapshotStore.dailyDefaults else { return }
        DailyCatsPage.turn(delta, custom: custom, in: group)
    }

    static func mask(_ hidden: Bool, privateMode: Bool, revision: String, visibility: String) {
        SnapshotStore.lock.lock()
        defer { SnapshotStore.lock.unlock() }
        guard let group = SnapshotStore.dailyDefaults, LedgerWidgetPrivacy.isCurrent(revision, in: group) else { return }
        DailyCatsPage.setFromWidget(hidden: hidden, in: group, privateMode: privateMode, visibility: visibility)
    }
}

struct DailyCatsTurnIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch Daily Cats Page"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false
    @Parameter(title: "Step") var step: Int
    @Parameter(title: "Custom Widget") var custom: Bool
    init() { step = 1; custom = false }
    init(step: Int, custom: Bool) { self.step = step; self.custom = custom }
    func perform() async throws -> some IntentResult {
        CatsWidgetActions.turn(step, custom: custom)
        WidgetCenter.shared.reloadTimelines(ofKind: custom ? MeowneysDailyDigest.widgetKind : MeowneysDailyDigest.standardKind)
        return .result()
    }
}

struct DailyCatsMaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Hide Daily Cats Figures"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false
    @Parameter(title: "Hide") var hidden: Bool
    @Parameter(title: "Private Configuration") var privateMode: Bool
    @Parameter(title: "Snapshot revision") var revision: String
    @Parameter(title: "Visibility revision") var visibility: String
    init() { hidden = true; privateMode = true; revision = ""; visibility = "" }
    init(hidden: Bool, privateMode: Bool, revision: String, visibility: String) {
        self.hidden = hidden
        self.privateMode = privateMode
        self.revision = revision
        self.visibility = visibility
    }
    func perform() async throws -> some IntentResult {
        CatsWidgetActions.mask(hidden, privateMode: privateMode, revision: revision, visibility: visibility)
        for kind in MeowneysDailyDigest.widgetKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        return .result()
    }
}

struct CatsWidgetEntry: TimelineEntry {
    let date: Date
    let content: DailyWidgetContent
    let english: Bool
    let focus: CatsWidgetFocus
    var page: DailyCatsPage = .summary
    var custom: Bool = false
    var canToggle: Bool = false
    var hidden: Bool = false
    var details: DailyCatsDetails? = nil
    var revision: String? = nil
    var visibility: String? = nil
}

// Both configurations use the same validated data. Gallery snapshots must
// complete synchronously without resolving a suite or opening the ledger.
extension CatsWidgetEntry {
    static func placeholder() -> Self {
        Self(date: Date(), content: .loading, english: Locale.preferredLanguages.first?.hasPrefix("en") == true,
             focus: .spending)
    }

    static func read(focus: CatsWidgetFocus, custom: Bool, medium: Bool) -> Self {
        let now = Date()
        let group = SnapshotStore.dailyDefaults
        let revision = LedgerWidgetPrivacy.revision(in: group)
        let visibility = DailyCatsPage.visibilityID(group)
        let en = SnapshotStore.isEnglishValue(group?.string(forKey: "widgetLanguage") ?? Locale.preferredLanguages.first)
        let content = DailyWidgetContent.read(group: group, privateMode: focus == .discreet,
                                              now: now, supportedCurrency: CurrencyMinorUnits.isSupported)
        let page: DailyCatsPage = medium ? DailyCatsPage.read(group, custom: custom) : .summary
        let canToggle = revision != nil && visibility != nil
            && DailyCatsPage.canToggle(group, privateMode: focus == .discreet)
        let details = page == .summary ? nil : DailyCatsDetails.read(
            group, content: content, now: now, privateMode: focus == .discreet)
        return Self(date: now, content: content, english: en, focus: focus,
                    page: page, custom: custom, canToggle: canToggle,
                    hidden: DailyCatsPage.hidden(group), details: details, revision: revision, visibility: visibility)
    }

    func timeline() -> Timeline<Self> {
        let calendar = Calendar.current
        let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))
            ?? date.addingTimeInterval(86400)
        var entries = [self]
        if case .summary = content {
            // Never carry yesterday's actual figures over the day boundary.
            entries.append(Self(date: next, content: .waiting, english: english, focus: focus,
                                page: page, custom: custom, canToggle: canToggle, hidden: hidden,
                                revision: revision, visibility: visibility))
        }
        return Timeline(entries: entries, policy: .after(content.refreshDate(now: date, midnight: next)))
    }
}

// Same WidgetKit API as the original Meowneys widget. Does not require
// WidgetConfigurationIntent resolution or any user-provided parameters.
struct StandardCatsProvider: TimelineProvider {
    typealias Entry = CatsWidgetEntry

    func placeholder(in context: Context) -> Entry { .placeholder() }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? .placeholder() : .read(focus: .spending, custom: false, medium: context.family == .systemMedium))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry: Entry = context.isPreview ? .placeholder() : .read(focus: .spending, custom: false, medium: context.family == .systemMedium)
        completion(entry.timeline())
    }
}

struct StandardCatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: MeowneysDailyDigest.standardKind, provider: StandardCatsProvider()) { entry in
            CatsWidgetContent(entry: entry)
                .containerBackground(for: .widget) { WT.gradient }
        }
        .configurationDisplayName("Daily cats (Standard)")
        .description("Use the arrows on the medium widget for Daily cats, pending, categories and recent transactions.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct CatsWidgetProvider: AppIntentTimelineProvider {
    typealias Entry = CatsWidgetEntry
    typealias Intent = CatsWidgetConfiguration

    func placeholder(in context: Context) -> Entry { .placeholder() }
    func snapshot(for configuration: Intent, in context: Context) async -> Entry {
        context.isPreview ? .placeholder() : .read(focus: configuration.focus, custom: true, medium: context.family == .systemMedium)
    }
    func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry> {
        let entry: Entry = context.isPreview ? .placeholder() : .read(focus: configuration.focus, custom: true, medium: context.family == .systemMedium)
        return entry.timeline()
    }
}

struct DailyCatsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: MeowneysDailyDigest.widgetKind,
                               intent: CatsWidgetConfiguration.self,
                               provider: CatsWidgetProvider()) { entry in
            CatsWidgetContent(entry: entry)
                .containerBackground(for: .widget) { WT.gradient }
        }
        .configurationDisplayName("Daily cats (Custom)")
        .description("Use the arrows on the medium widget for Daily cats, pending, categories and recent transactions.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

private struct CatsWidgetContent: View {
    let entry: CatsWidgetEntry
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetContentMargins) private var margins
    private static let logo: UIImage? = {
        guard let path = Bundle.main.url(forResource: "MeowneyLogo-512.png", withExtension: "b64"),
              let bytes = try? Data(contentsOf: path),
              let data = Data(base64Encoded: bytes, options: .ignoreUnknownCharacters) else { return nil }
        return UIImage(data: data)
    }()

    private func t(_ zh: String, _ en: String) -> String { entry.english ? en : zh }
    private var blue: Color { Color(red: 0.48, green: 0.81, blue: 1) }
    private var gold: Color { Color(red: 1, green: 0.76, blue: 0.47) }
    private func money(_ minor: Int?, _ code: String) -> String {
        guard let minor else { return "—" }
        let symbol = code == "HKD" ? "HK$" : code + " "
        let major = Double(minor) / CurrencyMinorUnits.divisor(for: code)
        if let abbreviated = compactMajorText(major: major, symbol: symbol) { return abbreviated }
        let format = NumberFormatter()
        format.numberStyle = .decimal
        let digits = CurrencyMinorUnits.exponent(for: code)
        format.minimumFractionDigits = digits
        format.maximumFractionDigits = digits
        return symbol + (format.string(from: NSNumber(value: major)) ?? "—")
    }

    private func heading(_ visible: DailyWidgetContent) -> some View {
        HStack(spacing: 7) {
            if let image = Self.logo {
                Image(uiImage: image).resizable().scaledToFit().frame(width: family == .systemMedium ? 22 : 29, height: family == .systemMedium ? 22 : 29)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
            } else {
                Image(systemName: "cat.fill").foregroundStyle(gold)
            }
            Text("Meowneys").font(.subheadline.bold()).minimumScaleFactor(0.72)
            if family == .systemMedium {
                Spacer()
                if entry.page == .summary || visible == .restricted {
                    Text(entry.date, style: .date).font(.caption2).foregroundStyle(WT.muted)
                } else {
                    Text(entry.page.title(english: entry.english)).font(.caption.bold()).foregroundStyle(WT.muted)
                }
                if redaction.contains(.privacy) || entry.focus == .discreet || !entry.canToggle {
                    Image(systemName: visible == .restricted ? "lock.fill" : "eye.slash")
                        .foregroundStyle(WT.muted).frame(width: 30, height: 24)
                        .accessibilityLabel(hint(visible))
                } else {
                    Button(intent: DailyCatsMaskIntent(hidden: !entry.hidden, privateMode: entry.focus == .discreet,
                                                       revision: entry.revision ?? "", visibility: entry.visibility ?? "")) {
                        Image(systemName: entry.hidden ? "eye.slash" : "eye")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 34, height: 25).background(WT.boxFill, in: Capsule())
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(blue)
                        .accessibilityLabel(entry.hidden ? t("顯示雙貓資料", "Show Daily cats details")
                                                        : t("隱藏雙貓資料", "Hide Daily cats details"))
                }
            }
        }.lineLimit(1)
    }

    private func metric(_ digest: MeowneysDailyDigest, review: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(review ? t("伊路 · 待核對", "Yi Lo · Review") : t("艾路 · 今日支出", "Ai Lo · Spent today"))
                .font(.caption.bold()).foregroundStyle(review ? blue : gold)
            Text(review ? t("\(digest.openChecks) 項", "\(digest.openChecks) to review")
                 : money(digest.spending, digest.currency))
                .font(.title2.bold()).monospacedDigit()
            if family == .systemMedium {
                Text(review ? t("撳入去核對 ›", "Open Smart Check ›")
                     : t("已確認 \(digest.expenses) 筆", "\(digest.expenses) confirmed"))
                    .font(.caption2).foregroundStyle(WT.muted)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var visible: DailyWidgetContent {
        if entry.focus == .discreet || redaction.contains(.privacy) { return .restricted }
        if redaction.contains(.placeholder) { return .loading }
        if case .summary = entry.content {
            let group = SnapshotStore.dailyDefaults
            let result = entry.content.checkedForDisplay(group: group, details: entry.details, now: Date(),
                                                         supportedCurrency: CurrencyMinorUnits.isSupported)
            guard !entry.hidden, LedgerWidgetPrivacy.isCurrent(entry.revision, in: group),
                  let visibility = entry.visibility, visibility == DailyCatsPage.visibilityID(group),
                  DailyCatsPage.canToggle(group, privateMode: false),
                  !DailyCatsPage.hidden(group) else { return .restricted }
            return result
        }
        return entry.content
    }

    // The gallery illustrates the two metrics using only public labels.
    // WidgetKit may also ask for this view before the first live timeline.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("雙貓今日總結", "Daily cats")).font(.headline)
            Label(t("艾路 · 今日支出", "Ai Lo · Spent today"), systemImage: "cat.fill")
                .foregroundStyle(gold)
            Label(t("伊路 · 待核對", "Yi Lo · Review"), systemImage: "cat.fill")
                .foregroundStyle(blue)
        }
        .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
    }

    private func hint(_ visible: DailyWidgetContent) -> String {
        switch visible {
        case .loading: return t("撳入 App 睇總結 ›", "Open summary ›")
        case .restricted:
            if family == .systemMedium && entry.canToggle && entry.hidden && !redaction.contains(.privacy) {
                return t("已隱藏 · 撳右上角眼仔顯示", "Hidden · Tap the eye to show")
            }
            return t("已隱藏 · 入 App 查看 ›", "Private · Open app ›")
        case .unavailable: return t("未能同步 · 入 App 查看 ›", "No shared data · Open app ›")
        case .waiting: return t("打開 App 更新 ›", "Open app to update ›")
        case .summary: return ""
        }
    }

    @ViewBuilder
    private func figures(_ digest: MeowneysDailyDigest) -> some View {
        let review = entry.focus == .review
        if family == .systemSmall {
            metric(digest, review: review)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: review ? "creditcard" : "checkmark.shield")
                Text(review ? money(digest.spending, digest.currency)
                     : t("\(digest.openChecks) 項待核對", "\(digest.openChecks) to review"))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }.font(.caption.bold()).foregroundStyle(review ? gold : blue)
        } else {
            HStack(spacing: 12) {
                metric(digest, review: review)
                Rectangle().fill(WT.boxStroke).frame(width: 1, height: 54)
                metric(digest, review: !review)
            }
            Spacer(minLength: 0)
        }
    }

    private func arrow(_ step: Int) -> some View {
        Button(intent: DailyCatsTurnIntent(step: step, custom: entry.custom)) {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 12, weight: .bold)).frame(width: 46, height: 27)
                .background(WT.boxFill, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(WT.boxStroke, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((step < 0 ? t("上一頁，", "Previous, ") : t("下一頁，", "Next, "))
                            + entry.page.shifted(step).title(english: entry.english))
    }

    private var navigation: some View {
        HStack(spacing: 6) {
            arrow(-1)
            Spacer(minLength: 2)
            ForEach(DailyCatsPage.allCases) { page in
                Capsule().fill(entry.page == page ? WT.blue : Color.white.opacity(0.32))
                    .frame(width: entry.page == page ? 16 : 6, height: 6)
                    .accessibilityHidden(true)
            }
            Text("\(entry.page.rawValue + 1) / 4").font(.system(size: 11)).foregroundStyle(WT.muted)
                .accessibilityLabel(entry.page.title(english: entry.english) + " \(entry.page.rawValue + 1) / 4")
            Spacer(minLength: 2)
            arrow(1)
        }
    }

    private func detailView(_ data: DailyCatsDetails) -> LedgerWidgetView {
        // Reuse only the two read-only layouts. No widgetPage, queue, or
        // pending-selection state is shared with the old ledger widget.
        let categories = data.categories.map {
            CategoryItem(name: $0.name, nameEn: $0.nameEn, minor: $0.minor)
        }
        let recent = data.recent.map {
            RecentItem(merchant: $0.merchant, minor: $0.minor, date: $0.date,
                       category: $0.category, categoryEn: $0.categoryEn, direction: $0.direction)
        }
        let value = LedgerEntry(date: entry.date, todayExpenseMinor: 0, weekExpenseMinor: 0,
            pendingCount: 0, monthExpenseMinor: 0, budgetMinor: 0, pendingItems: [],
            recentItems: SnapshotStore.sanitizedRecent(recent),
            categories: SnapshotStore.normalizedCategories(categories),
            page: entry.page.rawValue, pendingIndex: 0, displayCurrency: data.currency,
            hideBalances: false, isEnglish: entry.english)
        return LedgerWidgetView(entry: value)
    }

    @ViewBuilder
    private func panel(_ digest: MeowneysDailyDigest) -> some View {
        if family != .systemMedium || entry.page == .summary {
            figures(digest)
        } else if let data = entry.details {
            switch entry.page {
            case .pending:
                VStack(alignment: .leading, spacing: 4) {
                    Text(data.pending == 0 ? t("冇待確認", "Nothing pending")
                         : t("有 \(data.pending) 筆待確認", "\(data.pending) pending"))
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    Text(data.pending == 0 ? t("近 120 日 · 全部入晒帳", "Last 120 days · All caught up")
                         : t("近 120 日 · 撳入去核對 ›", "Last 120 days · Tap to review ›"))
                        .font(.caption).foregroundStyle(WT.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            case .categories:
                detailView(data).categoryPage
            case .recent:
                detailView(data).recentList(compact: true)
            case .summary:
                figures(digest)
            }
        } else {
            Text(t("打開 App 更新 ›", "Open app to update ›")).font(.caption).foregroundStyle(WT.muted)
        }
    }

    private var icon: String {
        switch entry.page {
        case .summary: return "cat.fill"
        case .pending: return "checklist"
        case .categories: return "chart.pie.fill"
        case .recent: return "list.bullet.rectangle"
        }
    }

    @ViewBuilder
    private func content(_ visible: DailyWidgetContent) -> some View {
        if case .summary(let digest) = visible {
            panel(digest).privacySensitive()
        } else if visible == .loading {
            preview.unredacted()
        } else {
            VStack(alignment: .leading, spacing: family == .systemSmall ? 4 : 2) {
                Image(systemName: family == .systemSmall ? "eye.slash" : icon)
                    .font(.system(size: 16)).foregroundStyle(blue).accessibilityHidden(true)
                Text(entry.page.title(english: entry.english))
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                Text(hint(visible)).font(.caption).foregroundStyle(WT.muted).lineLimit(1).minimumScaleFactor(0.7)
            }.unredacted()
        }
    }

    var body: some View {
        // Validate once per render, including the VoiceOver hint.
        let display = visible
        VStack(alignment: .leading, spacing: family == .systemMedium ? 2 : 5) {
            heading(display).unredacted()
            if family == .systemMedium {
                content(display).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                navigation.unredacted()
            } else {
                Spacer(minLength: 0)
                content(display)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(family == .systemMedium ? EdgeInsets(top: 8, leading: 15, bottom: 8, trailing: 15) : margins)
        .foregroundStyle(WT.cream)
        .widgetURL(URL(string: "meowneys://" + entry.page.route))
    }
}
