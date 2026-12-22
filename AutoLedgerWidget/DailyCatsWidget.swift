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

struct CatsWidgetEntry: TimelineEntry {
    let date: Date
    let content: DailyWidgetContent
    let english: Bool
    let focus: CatsWidgetFocus
}

// Both configurations use the same validated data. Gallery snapshots must
// complete synchronously without resolving a suite or opening the ledger.
extension CatsWidgetEntry {
    static func placeholder() -> Self {
        Self(date: Date(), content: .loading, english: Locale.preferredLanguages.first?.hasPrefix("en") == true,
             focus: .spending)
    }

    static func read(focus: CatsWidgetFocus) -> Self {
        let now = Date()
        let group = SnapshotStore.dailyDefaults
        let en = SnapshotStore.isEnglishValue(group?.string(forKey: "widgetLanguage") ?? Locale.preferredLanguages.first)
        let content = DailyWidgetContent.read(group: group, privateMode: focus == .discreet,
                                              now: now, supportedCurrency: CurrencyMinorUnits.isSupported)
        return Self(date: now, content: content, english: en, focus: focus)
    }

    func timeline() -> Timeline<Self> {
        let calendar = Calendar.current
        let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))
            ?? date.addingTimeInterval(86400)
        var entries = [self]
        if case .summary = content {
            // Never carry yesterday's actual figures over the day boundary.
            entries.append(Self(date: next, content: .waiting, english: english, focus: focus))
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
        completion(context.isPreview ? .placeholder() : .read(focus: .spending))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry: Entry = context.isPreview ? .placeholder() : .read(focus: .spending)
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
        .description("Today’s spending and Smart Check. Tap to review in Meowneys.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct CatsWidgetProvider: AppIntentTimelineProvider {
    typealias Entry = CatsWidgetEntry
    typealias Intent = CatsWidgetConfiguration

    func placeholder(in context: Context) -> Entry { .placeholder() }
    func snapshot(for configuration: Intent, in context: Context) async -> Entry {
        context.isPreview ? .placeholder() : .read(focus: configuration.focus)
    }
    func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry> {
        let entry: Entry = context.isPreview ? .placeholder() : .read(focus: configuration.focus)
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
        .description("Today’s spending and Smart Check. Tap to review in Meowneys.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct CatsWidgetContent: View {
    let entry: CatsWidgetEntry
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.widgetFamily) private var family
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

    private var heading: some View {
        HStack(spacing: 7) {
            if let image = Self.logo {
                Image(uiImage: image).resizable().scaledToFit().frame(width: 29, height: 29)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
            } else {
                Image(systemName: "cat.fill").foregroundStyle(gold)
            }
            Text("Meowneys").font(.subheadline.bold()).minimumScaleFactor(0.72)
            if family == .systemMedium {
                Spacer()
                Text(entry.date, style: .date).font(.caption2).foregroundStyle(WT.muted)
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

    private var hint: String {
        switch visible {
        case .loading: return t("撳入 App 睇總結 ›", "Open summary ›")
        case .restricted: return t("已隱藏 · 入 App 查看 ›", "Private · Open app ›")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Only public branding and fixed help text can appear on a placeholder.
            heading.unredacted()
            Spacer(minLength: 0)
            if case .summary(let digest) = visible {
                figures(digest).privacySensitive()
            } else if visible == .loading {
                preview.unredacted()
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Image(systemName: visible == .restricted ? "eye.slash" : "checkmark.shield")
                        .foregroundStyle(blue)
                    Text(t("雙貓今日總結", "Daily cats")).font(.headline).minimumScaleFactor(0.8)
                    Text(hint).font(.caption).foregroundStyle(WT.muted).minimumScaleFactor(0.75)
                }.unredacted()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(WT.cream)
        .widgetURL(URL(string: "meowneys://" + MeowneysDailyDigest.route))
    }
}
