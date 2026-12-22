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
    let digest: MeowneysDailyDigest?
    let english: Bool
    let focus: CatsWidgetFocus
    var placeholder = false
}

struct CatsWidgetProvider: AppIntentTimelineProvider {
    typealias Entry = CatsWidgetEntry
    typealias Intent = CatsWidgetConfiguration

    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), digest: nil, english: SnapshotStore.isEnglishValue(nil),
              focus: .spending, placeholder: true)
    }

    private func read(_ configuration: Intent) -> Entry {
        let now = Date()
        let group = SnapshotStore.defaults
        let en = SnapshotStore.isEnglishValue(group?.string(forKey: "widgetLanguage"))
        let hidden = configuration.focus == .discreet || (group.map {
            $0.object(forKey: "widgetHideBalances") == nil ||
            SnapshotStore.snapshotBool($0, key: "widgetHideBalances")
        } ?? true)
        let currency = CurrencyMinorUnits.normalizedCode(group?.string(forKey: "widgetDisplayCurrency") ?? "")
        let digest = MeowneysDailyDigest.read(
            hidden ? nil : group?.data(forKey: MeowneysDailyDigest.storageKey),
            now: now, currency: currency, hidden: hidden || !CurrencyMinorUnits.isSupported(currency))
        return Entry(date: now, digest: digest, english: en,
                     focus: hidden ? .discreet : configuration.focus)
    }

    func snapshot(for configuration: Intent, in context: Context) async -> Entry {
        read(configuration)
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry> {
        let current = read(configuration)
        let calendar = Calendar.current
        let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: current.date))
            ?? current.date.addingTimeInterval(86400)
        // A static zero or yesterday’s total would both be misleading at rollover.
        let expired = Entry(date: next, digest: nil, english: current.english, focus: current.focus)
        return Timeline(entries: [current, expired], policy: .after(next))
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
        .configurationDisplayName("Meowneys · Daily cats")
        .description("Today’s spending and Smart Check. Tap to review in Meowneys.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct CatsWidgetContent: View {
    let entry: CatsWidgetEntry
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

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            heading
            Spacer(minLength: 0)
            if let digest = entry.digest, entry.focus != .discreet {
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
            } else {
                Image(systemName: entry.focus == .discreet ? "eye.slash" : "checkmark.shield")
                    .foregroundStyle(blue)
                Text(t("雙貓今日總結", "Daily cats")).font(.headline).minimumScaleFactor(0.8)
                Text(t("打開 App 查看 ›", "Open Meowneys ›"))
                    .font(.caption).foregroundStyle(WT.muted).minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(WT.cream)
        .privacySensitive()
        .redacted(reason: entry.placeholder ? .placeholder : [])
        .widgetURL(URL(string: "meowneys://" + MeowneysDailyDigest.route))
    }
}
