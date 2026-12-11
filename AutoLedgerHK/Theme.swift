import SwiftUI

// MARK: - 深色綠主題

enum Theme {
    static let background = Color(red: 0.02, green: 0.06, blue: 0.04)
    static let card = Color(red: 0.06, green: 0.11, blue: 0.08)
    static let cardLight = Color(red: 0.10, green: 0.16, blue: 0.12)
    static let accent = Color(red: 0.18, green: 0.85, blue: 0.42)
    static let expense = Color(red: 0.95, green: 0.35, blue: 0.35)
    static let income = Color(red: 0.25, green: 0.90, blue: 0.45)
    static let transfer = Color(red: 0.35, green: 0.60, blue: 0.98)
    static let secondaryText = Color(red: 0.62, green: 0.72, blue: 0.66)

    static func directionColor(_ direction: TransactionDirection) -> Color {
        switch direction {
        case .expense: return expense
        case .income: return income
        case .transfer: return transfer
        }
    }

    static func categoryColor(_ category: ExpenseCategory) -> Color {
        switch category {
        case .dining: return Color(red: 0.98, green: 0.60, blue: 0.25)
        case .transport: return Color(red: 0.30, green: 0.65, blue: 0.98)
        case .supermarket: return Color(red: 0.45, green: 0.85, blue: 0.35)
        case .shopping: return Color(red: 0.95, green: 0.45, blue: 0.70)
        case .entertainment: return Color(red: 0.65, green: 0.45, blue: 0.98)
        case .medical: return Color(red: 0.95, green: 0.40, blue: 0.40)
        case .home: return Color(red: 0.85, green: 0.70, blue: 0.30)
        case .education: return Color(red: 0.35, green: 0.80, blue: 0.85)
        case .misc: return Color(red: 0.60, green: 0.65, blue: 0.60)
        case .clothing: return Color(red: 0.90, green: 0.55, blue: 0.85)
        case .subscription: return Color(red: 0.55, green: 0.55, blue: 0.98)
        case .social: return Color(red: 0.98, green: 0.75, blue: 0.35)
        case .beauty: return Color(red: 0.98, green: 0.50, blue: 0.60)
        case .salary: return Color(red: 0.25, green: 0.90, blue: 0.45)
        case .other: return Color(red: 0.55, green: 0.60, blue: 0.58)
        }
    }
}

// MARK: - 日期 / 金額 helper

enum LedgerFormat {
    static func startOfMonth(_ date: Date) -> Date {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? date
    }

    static func month(byAdding offset: Int, to date: Date) -> Date {
        let base = startOfMonth(date)
        return Calendar.current.date(byAdding: .month, value: offset, to: base) ?? base
    }

    static func isSameMonth(_ date: Date, as month: Date) -> Bool {
        Calendar.current.isDate(date, equalTo: month, toGranularity: .month)
    }

    /// 兩個月份相差幾多個月，from 早過 to 係正數，例如 2026-10 到 2026-12 回 2。
    static func monthsBetween(_ from: Date, _ to: Date) -> Int {
        let calendar = Calendar.current
        let fromComponents = calendar.dateComponents([.year, .month], from: from)
        let toComponents = calendar.dateComponents([.year, .month], from: to)
        let yearDiff = (toComponents.year ?? 0) - (fromComponents.year ?? 0)
        let monthDiff = (toComponents.month ?? 0) - (fromComponents.month ?? 0)
        return yearDiff * 12 + monthDiff
    }

    /// v4.1.5：跟語言切換。英文時顯示 December 2026，中文時顯示 12月 2026。
    static func monthTitle(_ month: Date) -> String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMMM yyyy"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "M月 yyyy"
        }
        return formatter.string(from: month)
    }

    static func monthKey(_ month: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: month)
    }

    /// v4.1.5：跟語言切換。英文時顯示 Dec，中文時顯示 12月。
    static func shortMonthTitle(_ month: Date) -> String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMM"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "M月"
        }
        return formatter.string(from: month)
    }

    /// v4.1.5：跟語言切換。英文時顯示 Friday，中文時顯示 星期五。
    static func dayTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish {
            formatter.locale = Locale(identifier: "en_US")
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
        }
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date)
    }

    /// v4.1.5：跟語言切換。英文時顯示 Dec 11, 2026 07:44。
    /// v4.1.7：跟「一般」設定——日期格式（預設／2026/12/11／11/12/2026）同顯示帳目時間開關。
    static func dateTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        let format: String
        switch FeatureStore.dateFormat {
        case "slash-ymd":
            formatter.locale = Locale(identifier: "en_US_POSIX")
            format = "yyyy/MM/dd"
        case "slash-dmy":
            formatter.locale = Locale(identifier: "en_US_POSIX")
            format = "dd/MM/yyyy"
        default:
            if AppLanguage.isEnglish {
                formatter.locale = Locale(identifier: "en_US")
                format = "MMM d, yyyy"
            } else {
                formatter.locale = Locale(identifier: "zh_HK")
                format = "yyyy年M月d日"
            }
        }
        formatter.dateFormat = FeatureStore.showTransactionTime ? format + " HH:mm" : format
        return formatter.string(from: date)
    }

    static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_HK")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// 港幣金額（minor units）簡短顯示，例如 $1,234.50
    static func hkd(_ amountMinor: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let number = NSNumber(value: Double(amountMinor) / 100.0)
        let text = formatter.string(from: number) ?? "\(amountMinor)"
        return "$" + text
    }

    static func signedHKD(_ amountMinor: Int) -> String {
        if amountMinor < 0 {
            return "-" + hkd(-amountMinor)
        }
        return hkd(amountMinor)
    }

    /// v4.1.3：顯示貨幣金額（minor units 已經係顯示貨幣，見 FeatureStore.convertedMinor）。
    /// 例如顯示貨幣 USD 就係「USD 1,234.50」，HKD 就係「HKD 1,234.50」。
    static func display(_ amountMinor: Int) -> String {
        let code = FeatureStore.displayCurrency
        if amountMinor < 0 {
            return "-" + LedgerTransaction.format(amountMinor: -amountMinor, currencyCode: code)
        }
        return LedgerTransaction.format(amountMinor: amountMinor, currencyCode: code)
    }

    static func signedDisplay(_ amountMinor: Int) -> String {
        display(amountMinor)
    }
}

// MARK: - 統計 helper（只計已確認交易；v4.1.3：金額一律換算做顯示貨幣先加總，唔再只計 HKD）

enum LedgerStats {
    static func confirmed(_ transactions: [LedgerTransaction], in month: Date) -> [LedgerTransaction] {
        transactions.filter { transaction in
            transaction.status == .confirmed
                && LedgerFormat.isSameMonth(transaction.createdAt, as: month)
        }
    }

    static func total(_ transactions: [LedgerTransaction], direction: TransactionDirection) -> Int {
        var sum = 0
        for transaction in transactions where transaction.direction == direction {
            sum += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        }
        return sum
    }

    struct CategoryTotal: Identifiable {
        var category: ExpenseCategory
        var total: Int
        var id: ExpenseCategory { category }
    }

    static func categoryTotals(_ transactions: [LedgerTransaction], direction: TransactionDirection) -> [CategoryTotal] {
        var totals: [ExpenseCategory: Int] = [:]
        for transaction in transactions where transaction.direction == direction {
            totals[transaction.category, default: 0] += FeatureStore.convertedMinor(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        }
        var result: [CategoryTotal] = []
        for (category, total) in totals {
            result.append(CategoryTotal(category: category, total: total))
        }
        result.sort { $0.total > $1.total }
        return result
    }
}

// MARK: - 共用小元件

struct ChipView: View {
    var text: String
    var systemImage: String? = nil
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage = systemImage {
                Image(systemName: systemImage)
                    .font(.caption2)
            }
            Text(text)
                .font(.caption)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.18))
        .foregroundStyle(color)
        .clipShape(Capsule())
    }
}

struct MonthSwitcher: View {
    @Binding var monthOffset: Int

    var body: some View {
        HStack(spacing: 16) {
            Button {
                monthOffset -= 1
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            Text(LedgerFormat.monthTitle(LedgerFormat.month(byAdding: monthOffset, to: Date())))
                .font(.headline)
                .frame(minWidth: 110)
            Button {
                monthOffset += 1
            } label: {
                Image(systemName: "chevron.right")
                    .font(.headline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(monthOffset >= 0)
            .opacity(monthOffset >= 0 ? 0.3 : 1.0)
        }
        .foregroundStyle(.white)
    }
}
