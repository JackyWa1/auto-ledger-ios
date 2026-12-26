import SwiftUI

/// Shared by the optional starry ledger, review inbox and daily summary.
enum StarryPalette {
    static let sky = LinearGradient(
        colors: [Color(red: 0.13, green: 0.13, blue: 0.27),
                 Color(red: 0.21, green: 0.22, blue: 0.42),
                 Color(red: 0.32, green: 0.26, blue: 0.48)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let card = Color(red: 0.12, green: 0.13, blue: 0.21)
    static let canvas = Color(red: 0.064, green: 0.07, blue: 0.125)
    static let secondary = Color(red: 0.66, green: 0.69, blue: 0.79)
    static let border = Color.white.opacity(0.08)
    static let lavender = Color(red: 0.76, green: 0.76, blue: 1)
    static let ice = Color(red: 0.51, green: 0.83, blue: 1)
    static let gold = Color(red: 1, green: 0.86, blue: 0.56)
    static let mint = Color(red: 0.48, green: 0.93, blue: 0.79)
    static let peach = Color(red: 1, green: 0.67, blue: 0.61)
    static let debit = Color(red: 1, green: 0.60, blue: 0.56)
    static let addButton = Color(red: 0.39, green: 0.34, blue: 0.74)

    static func directionColor(_ direction: TransactionDirection) -> Color {
        switch direction {
        case .expense: return debit
        case .income: return mint
        case .transfer: return lavender
        }
    }
}

/// Both counts come from the same plan as the batch action. A row with
/// multiple warnings is held only once. Do not expose balances here.
struct StarryPendingSummary: View {
    let total: Int
    let ready: Int
    @AppStorage("appLanguage") private var language = "system"
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let held = total - ready
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 16))
        layout {
            Label(AppLanguage.text("可批次確認 \(ready) 筆", "Batch ready: \(ready)", code: language),
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(StarryPalette.mint)
            Label(AppLanguage.text("逐筆核對 \(held) 筆", "Check separately: \(held)", code: language),
                  systemImage: "magnifyingglass")
                .foregroundStyle(held > 0 ? StarryPalette.gold : StarryPalette.secondary)
        }
        .font(.caption.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pending.batchSummary")
    }
}

/// Reuse the batch eligibility decision from the unfiltered ledger queue.
/// No transaction details are needed by the illustration or its VoiceOver text.
struct StarryInboxHeader: View {
    let total: Int
    let ready: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("appLanguage") private var language = "system"

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 6))
        let held = total - ready
        layout {
            VStack(alignment: .leading, spacing: 5) {
                if total == 0 {
                    Label(AppLanguage.text("冇待確認交易", "No pending transactions", code: language),
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(StarryPalette.mint)
                } else {
                    Text(AppLanguage.text("共 \(total) 筆待確認", "Pending in total · \(total)", code: language))
                        .foregroundStyle(.white)
                    if held > 0 {
                        Text(AppLanguage.text("當中 \(held) 筆要逐筆核對", "Check \(held) individually", code: language))
                            .font(.subheadline).foregroundStyle(StarryPalette.gold)
                    } else {
                        Text(AppLanguage.text("可以喺帳目頁批次確認", "Batch confirmation available in Ledger", code: language))
                            .font(.subheadline).foregroundStyle(StarryPalette.mint)
                    }
                }
            }
            .font(.headline).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pending.inboxSummary")
            StarryCats(identifier: "pending.petCats").frame(width: 110)
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 12)
        .background(StarryPalette.sky, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// The only mutable state is local to the illustration. No timer or network.
private struct StarryCats: View {
    private let identifier: String

    init(identifier: String = "ledger.petCats") {
        self.identifier = identifier
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appLanguage") private var language = "system"
    @State private var happy = false

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.36)) {
                happy.toggle()
            }
        } label: {
            Image("CatsAtNight").resizable().scaledToFit()
                .overlay(alignment: .top) {
                    if happy {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color(red: 1, green: 0.56, blue: 0.67))
                            .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLanguage.text("摸摸雙貓", "Pet the cats", code: language))
        .accessibilityValue(happy ? AppLanguage.text("呼嚕呼嚕", "Purring", code: language) : "")
        .accessibilityIdentifier(identifier)
    }
}

struct StarryThemePreview: View {
    var identifier = "ledger.petCats"
    @AppStorage("appLanguage") private var language = "system"
    var body: some View {
        HStack(spacing: 6) {
            Text(AppLanguage.text("摸吓我哋！", "Tap to pet us!", code: language))
                .foregroundStyle(.white).font(.subheadline.bold())
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            StarryCats(identifier: identifier).frame(maxWidth: 138)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(StarryPalette.sky, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// All three strings arrive preformatted and masked by the ledger.
struct StarryLedgerSummary: View {
    let net: String
    let income: String
    let expense: String
    let filtered: Bool
    let hidden: Bool
    @AppStorage("appLanguage") private var language = "system"
    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: language)
    }

    private var netTitle: String {
        filtered ? t("篩選淨額", "Filtered net") : t("收支淨額", "Net")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(netTitle)
                        .font(.caption.weight(.medium)).foregroundStyle(StarryPalette.lavender)
                    Text(net).font(.system(.title2, design: .rounded, weight: .bold))
                        .monospacedDigit().foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .privacySensitive()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(netTitle + " " + (hidden ? t("金額已隱藏", "Amount hidden") : net))
                .accessibilityIdentifier("ledger.starryNet")
                StarryCats().frame(width: 132)
            }
            .padding(.leading, 16).padding(.trailing, 10).padding(.top, 4)
            HStack(spacing: 12) {
                metric(t("收入", "Income"), income, "arrow.down.left", StarryPalette.mint)
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 26)
                metric(t("支出", "Expenses"), expense, "arrow.up.right", StarryPalette.peach)
            }
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(.black.opacity(0.16))
        }
        .background(StarryPalette.sky)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1).allowsHitTesting(false)
        }
    }

    private func metric(_ title: String, _ amount: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.caption.bold()).foregroundStyle(color)
                .frame(width: 26, height: 26).background(color.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption2).foregroundStyle(.white.opacity(0.84))
                Text(amount).font(.system(.subheadline, design: .rounded, weight: .bold))
                    .monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.65)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + " " + (hidden ? t("金額已隱藏", "Amount hidden") : amount))
    }
}

/// Receives the same preformatted amount and counts as the classic summary.
/// Only created after the parent checks privacy, ledger, currency and date.
struct StarryReviewHeader: View {
    let digest: MeowneysDailyDigest
    let amount: String
    let open: Int
    let today: Int
    let recent: Int
    @AppStorage("appLanguage") private var language = "system"
    @Environment(\.dynamicTypeSize) private var size

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: language)
    }

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 12) {
            Text(t("雙貓每日總結", "Daily cat summary"))
                .font(.headline).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("smartCheck.dailySummary")
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("今日已確認支出", "Confirmed spending today"))
                        .font(.subheadline)
                    Text(amount)
                        .font(.title2.bold()).monospacedDigit()
                        .minimumScaleFactor(0.8)
                        .accessibilityIdentifier("smartCheck.total")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StarryCats(identifier: "smartCheck.petCats").frame(width: 108)
            }
            Text(t("今日 \(today) 筆交易 · \(open) 項待核對",
                   "\(today) transactions today · \(open) to review"))
                .font(.subheadline.bold())
                .foregroundStyle(open > 0 ? StarryPalette.gold : StarryPalette.mint)
            Divider()
            DailyCatSummary(digest: digest, open: open, starryCats: true)
            Text(t("已查最近 30 日 \(recent) 筆可見交易，另查跟進中退款同捷徑紀錄。只喺本機分析，唔會自動改帳。",
                   "Checked \(recent) visible entries in the last 30 days, plus refund requests and Shortcut activity. On device only. No automatic edits."))
                .font(.footnote)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .foregroundStyle(.white)
        .background(StarryPalette.sky, in: RoundedRectangle(cornerRadius: 18))
        .privacySensitive()
    }
}

/// The overview receives no monetary values in hidden mode. All spending
/// comes from the same selected-month total as the classic budget card.
struct StarryBudgetHeader: View {
    struct Figures {
        let spent: Int
        let budget: Int
        var over: Bool { spent > budget }
        var difference: Int {
            over ? FeatureStore.saturatingSubtractMinor(spent, budget)
                 : FeatureStore.saturatingSubtractMinor(budget, spent)
        }
        var fraction: Double {
            BudgetCalculator.progressFraction(spentMinor: spent, budgetMinor: budget)
        }
    }

    let month: String
    let figures: Figures?
    let edit: () -> Void
    @AppStorage("appLanguage") private var language = "system"
    @Environment(\.dynamicTypeSize) private var typeSize

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: language)
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(t("\(month)預算", "\(month) Budget"))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("budget.monthTitle")
                Spacer(minLength: 0)
                if figures != nil {
                    Button(action: edit) {
                        Image(systemName: "pencil")
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("修改每月預算", "Edit monthly budget"))
                    .accessibilityIdentifier("budget.editMonth")
                }
            }
            layout {
                balance
                    .frame(maxWidth: .infinity, alignment: .leading)
                StarryCats(identifier: "budget.petCats").frame(width: 106)
            }
            if let figures, figures.budget > 0 {
                usage(figures)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        .background(StarryPalette.sky, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var balance: some View {
        if let figures {
            if figures.budget > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text(figures.over ? t("已超出預算", "Over budget by") : t("仲剩", "Remaining"))
                        .font(.subheadline.weight(.medium))
                    Text(FeatureStore.maskedBalanceText(figures.difference))
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(figures.over ? StarryPalette.peach : StarryPalette.mint)
                        .monospacedDigit().minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                        .privacySensitive()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("budget.balance")
            } else {
                Text(t("換算後預算少於顯示單位", "Budget rounds to zero in this currency"))
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Label(t("金額已隱藏", "Amounts hidden"), systemImage: "eye.slash")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("budget.hidden")
        }
    }

    private func usage(_ values: Figures) -> some View {
        let fraction = values.fraction
        let used = FeatureStore.maskedBalanceText(values.spent)
        let limit = FeatureStore.maskedBalanceText(values.budget)
        return VStack(alignment: .leading, spacing: 9) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(StarryPalette.canvas)
                    Capsule()
                        .fill(values.over ? StarryPalette.peach : StarryPalette.mint)
                        .frame(width: geo.size.width * CGFloat(fraction))
                }
            }
            .frame(height: 9)
            .accessibilityHidden(true)
            Text(t("已用 \(used) / \(limit)", "Used \(used) / \(limit)"))
                .font(.subheadline).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .privacySensitive()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("budget.usage")
    }
}
