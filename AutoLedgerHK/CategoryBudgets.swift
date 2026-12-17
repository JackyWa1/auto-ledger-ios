import Foundation
import SwiftUI

// MARK: - 分類預算（Round3）
//
// 每月分類預算：UserDefaults 一個 key 存 JSON Data
// （[分類 rawValue: 港幣金額]），唔加 SwiftData schema。
// 跟每月總預算同一慣例：以港幣輸入／儲存，顯示同比較嗰陣
// 先換算做顯示貨幣。只包內置支出分類（薪金係收入，唔設預算）；
// 自訂分類交易喺統計／提醒都歸入佢嘅內置分類（同
// LedgerStats.categoryTotals 一致），所以預算都跟內置分類計。
// 備份經 BackupPreferences.categoryBudgetsHKD（覆寫還原先套用，
// 同其他偏好一致）；提醒去重 key 用 budgetAlerted- 前綴，
// 重置資料嗰陣會一齊清走。

enum CategoryBudgetStore {
    static let key = "categoryBudgetsHKD"
    /// 單一分類預算上限（港幣）：擋損壞備份寫入天文數字，
    /// 之後 Int(hkd * 100) 唔會 overflow。
    static let maxHKD: Double = 100_000_000

    /// 可以設預算嘅分類：全部內置分類除咗薪金（收入）。
    static var budgetableCategories: [ExpenseCategory] {
        ExpenseCategory.allCases.filter { $0 != .salary }
    }

    /// 分類 key 身份解析：canonical rawValue、簡體／全形／
    /// 空白／零寬變體（LedgerSearch identity 同搜尋同一把尺）、
    /// 英文顯示名都認得，統一返 canonical rawValue。
    /// Overnight round45：以前 exact key 先留低，備份／手改
    /// JSON 寫「餐饮」／「 Dining 」／「餐飲\u{200B}」嘅分類
    /// 預算還原嗰陣靜靜消失，提醒同統計卡都冇咗嗰類。
    static func canonicalCategoryRaw(_ raw: String) -> String? {
        // Round91 fuzz7：同統計分類身份同一把尺（共用
        // LedgerStats.categoryIdentityMatch）——以前呢度
        // 自帶一份英文別名表，utilities／transportation／
        // 飲食統計認得、預算唔認（或者調轉），預算卡已花
        // 同分類總額對唔上。薪金係收入唔設預算，照擋。
        guard let category = LedgerStats
            .categoryIdentityMatch(raw: raw),
              category != .salary else { return nil }
        return category.rawValue
    }

    /// 消毒：只留可設預算分類、有限正數、封頂；其餘丟棄。
    /// 同一分類多個寫法並存嗰陣 canonical 寫法優先、其餘按
    /// key 排序先到先得，結果唔受 Dictionary 次序影響。
    static func sanitized(_ budgets: [String: Double]) -> [String: Double] {
        var result: [String: Double] = [:]
        // canonical 解析逐 key 計一次，唔好喺 sort comparator
        // 入面重覆 folding（損壞備份 key 數量異常嗰陣好貴）。
        let resolved: [(raw: String, canonical: String, value: Double)] =
            budgets.compactMap { raw, value in
                canonicalCategoryRaw(raw).map {
                    (raw: raw, canonical: $0, value: value)
                }
            }
        let ordered = resolved.sorted { lhs, rhs in
            let lhsExact = lhs.canonical == lhs.raw
            let rhsExact = rhs.canonical == rhs.raw
            if lhsExact != rhsExact { return lhsExact }
            return lhs.raw < rhs.raw
        }
        for entry in ordered {
            let canonical = entry.canonical
            let value = entry.value
            guard result[canonical] == nil else { continue }
            guard value.isFinite, value > 0 else { continue }
            // Overnight round34：預算以仙為單位。0.004 以前留低
            // 但 texts 出「0.00」、再儲存就消失，configuredCount
            // 又當已設定；123.456 出「123.46」儲存靜靜改數。
            // 消毒即四捨五入到仙，唔夠一仙當未設定。
            let cents = (min(value, maxHKD) * 100.0).rounded()
            guard cents >= 1 else { continue }
            result[canonical] = cents / 100.0
        }
        return result
    }

    static func decode(_ data: Data) -> [String: Double] {
        if let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            return sanitized(decoded)
        }
        // Round58 fuzz4：一格損壞（字串／null／bool）以前成份
        // 分類預算消失；逐格容錯，數字字串照認，壞格丟棄，
        // 其餘分類保留。頂層唔係 object 照舊回空。
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return [:] }
        var recovered: [String: Double] = [:]
        for (raw, value) in dict {
            // JSON bool 都係 NSNumber（objCType "c"），唔好當 1 元預算。
            if let number = value as? NSNumber,
               String(cString: number.objCType) != "c" {
                recovered[raw] = number.doubleValue
            } else if let text = value as? String {
                // Overnight round67 fuzz5：字串預算同設定頁同一把尺
                // ——「1,000」／「HK$1,000」／全形／中文金額以前
                // Double() 解唔到，嗰類預算靜靜消失；經
                // parseAmountMinor（HKD）認返，幣別唔符（USD）
                // 照舊丟棄唔亂當港幣。
                if let parsed = Double(text.trimmingCharacters(
                    in: .whitespacesAndNewlines)) {
                    recovered[raw] = parsed
                } else if let minor = SplitCalculator.parseAmountMinor(
                    text, currencyCode: "HKD") {
                    recovered[raw] = Double(minor) / 100.0
                }
            }
        }
        return sanitized(recovered)
    }

    /// 而家儲存緊嘅預算；未設定過／損壞都回空 dict。
    static func budgets(defaults: UserDefaults = .standard) -> [String: Double] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return decode(data)
    }

    /// 備份用：從未儲存過回 nil（舊備份語意：還原唔掂現有值）；
    /// 儲存過（包括清空做空 dict）就回實際值，覆寫還原照跟。
    static func storedBudgets(defaults: UserDefaults = .standard) -> [String: Double]? {
        guard defaults.data(forKey: key) != nil else { return nil }
        return budgets(defaults: defaults)
    }

    static func save(_ budgets: [String: Double], defaults: UserDefaults = .standard) {
        let cleaned = sanitized(budgets)
        if let data = try? JSONEncoder().encode(cleaned) {
            defaults.set(data, forKey: key)
        }
    }

    /// v4.1.195：自訂分類改名時遷移舊預算 key。預算而家
    /// 只支援內置分類（sanitized 會丟自訂 key），但舊版／
    /// 備份可能存咗自訂名 key 喺原始 JSON 入面——改名唔
    /// 遷移，嗰格預算就永遠掛喺舊名。原始 dict 逐格原樣
    /// 保留（唔經 sanitized，唔好順手丟走其他格），只改
    /// key 名；新 key 已有值就唔覆寫。內置分類／別名 key
    /// 唔經呢度（caller 守衛），唔好將餐飲預算搬去自訂名。
    static func renameBudgetKey(from oldName: String,
                                to newName: String,
                                defaults: UserDefaults = .standard) {
        guard oldName != newName,
              let data = defaults.data(forKey: key),
              let object = try? JSONSerialization.jsonObject(
                with: data),
              var dict = object as? [String: Any],
              let value = dict[oldName] else { return }
        dict.removeValue(forKey: oldName)
        if dict[newName] == nil {
            dict[newName] = value
        }
        if let encoded = try? JSONSerialization.data(
            withJSONObject: dict) {
            defaults.set(encoded, forKey: key)
        }
    }

    /// 港幣金額 → minor units（消毒後先叫，唔會 overflow）。
    static func budgetMinor(hkd: Double) -> Int {
        guard hkd.isFinite, hkd > 0 else { return 0 }
        return Int((min(hkd, maxHKD) * 100.0).rounded())
    }

    // MARK: 設定頁文字 <-> 預算

    static func texts(from budgets: [String: Double]) -> [String: String] {
        var result: [String: String] = [:]
        for (raw, value) in sanitized(budgets) {
            result[raw] = value == value.rounded()
                ? String(format: "%.0f", value)
                : String(format: "%.2f", value)
        }
        return result
    }

    /// 留空／0／唔係數字 = 唔設定嗰類。經 parseAmountMinor
    /// 擋 inf／超長數字，同每月預算同一條路。
    static func budgets(fromTexts texts: [String: String]) -> [String: Double] {
        // Round58 fuzz4：key 變體（簡體／英文／padded，備份或
        // 舊版寫入）以前 exact 對唔上靜靜消失，同 sanitized
        // 同一把尺；同一分類多寫法 canonical 優先、其餘按
        // key 排序，唔受 Dictionary 次序影響。
        // Round78 fuzz6：canonical 寫法嗰格空白／0／壞字串
        // 嗰陣以前照霸住個位，變體寫法嗰格有真預算都靜靜
        // 消失——同 sanitized「canonical 無效就用變體」唔
        // 一致。候選 canonical 優先、其餘按 key 排序，揀
        // 第一個解析到正額嘅。
        var candidates: [String: [String]] = [:]
        for raw in texts.keys.sorted() {
            guard let canonical = canonicalCategoryRaw(raw),
                  let text = texts[raw] else { continue }
            if raw == canonical {
                candidates[canonical, default: []].insert(text, at: 0)
            } else {
                candidates[canonical, default: []].append(text)
            }
        }
        var result: [String: Double] = [:]
        for category in budgetableCategories {
            for text in candidates[category.rawValue] ?? [] {
                if let minor = SplitCalculator.parseAmountMinor(
                    text, currencyCode: "HKD"), minor > 0 {
                    result[category.rawValue] = Double(minor) / 100.0
                    break
                }
            }
        }
        return sanitized(result)
    }

    // MARK: 狀態（純邏輯）

    struct Status: Identifiable, Equatable {
        var category: ExpenseCategory
        /// 本月已用（顯示貨幣 minor units）。
        var spentMinor: Int
        /// 預算（顯示貨幣 minor units）。
        var budgetDisplayMinor: Int
        /// 0 = 正常、1 = 用咗 80% 以上、2 = 已超支。
        var level: Int
        /// Round78 fuzz6：未飽和已花（percent／排序用）。
        var doubleSpentMinor: Double? = nil
        var id: ExpenseCategory { category }
        var effectiveDoubleSpent: Double {
            doubleSpentMinor ?? Double(spentMinor)
        }
        var percent: Double {
            // Round150 fuzz：未飽和已花有限大額除細預算可以
            // 溢出 inf 出「inf%」；封頂 Int.max 量級，排序照舊。
            guard budgetDisplayMinor > 0,
                  !effectiveDoubleSpent.isNaN else { return 0 }
            // Round154 fuzz：淨退款分類 percent 以前出負數
            // （-30%），同 web budgetPct 夾 0 一把尺；排序
            // 次序靠 statuses 次鍵 doubleSpent 保留。
            return max(0, min(
                effectiveDoubleSpent
                    / Double(budgetDisplayMinor) * 100.0,
                Double(Int.max)))
        }
        /// Round166 fuzz：排序用未封頂比例——percent 顯示
        /// 封頂 Int.max（round150）之後，兩類都爆 cap 嗰陣
        /// percent 同分、次鍵跟已花絕對值排，預算細嗰類
        /// 真比例大好多都排後。NaN 當 0，同 percent 一把尺。
        var sortRatio: Double {
            guard budgetDisplayMinor > 0,
                  !effectiveDoubleSpent.isNaN else { return 0 }
            // Round178 fuzz：未飽和已花 ±inf（直接入 Status，
            // statuses() 一早夾 Int.max 量級）以前 sortRatio
            // 出 ±inf，排序同 percent 封頂 Int.max 對唔上；
            // 夾返 ±Int.max 量級，次序不變。
            // 有限 >Int.max 真額照留（round166 未封頂排序），
            // 只夾 ±inf。
            let spent: Double
            if effectiveDoubleSpent == .infinity {
                spent = Double(Int.max)
            } else if effectiveDoubleSpent == -.infinity {
                spent = -Double(Int.max)
            } else {
                spent = effectiveDoubleSpent
            }
            return spent / Double(budgetDisplayMinor)
        }
        var remainingMinor: Int {
            // Round162 fuzz：跟未飽和已花計——真額 >Int.max
            // 嗰陣用飽和 spentMinor 計剩額，超支額俾夾細
            // 成倍（percent 一早跟真額，剩額漏咗）。
            // NaN 已花當 0，同 percent 一把尺。
            let spent = effectiveDoubleSpent.isNaN
                ? 0 : effectiveDoubleSpent
            return FeatureStore.saturatingInt(
                fromDouble: Double(budgetDisplayMinor) - spent)
        }
    }

    /// totalsByRaw：分類 rawValue → 本月支出（顯示貨幣 minor）。
    /// convert：港幣 minor → 顯示貨幣 minor（生產傳
    /// FeatureStore.convertedMinor(amountMinor:currencyCode: "HKD")）。
    /// 排序：用咗百分比高到低，同百分比按分類名，次序穩定。
    static func statuses(totalsByRaw: [String: Int],
                         budgets: [String: Double],
                         convert: (Int) -> Int,
                         // Round78 fuzz6：caller 有未飽和總額就傳
                         // 入嚟——totalsByRaw 本身飽和咗，percent
                         // 同排序救唔返真額。
                         doubleTotalsByRaw: [String: Double]? = nil
    ) -> [Status] {
        // totalsByRaw 嘅 key 變體（簡體／英文／空白）歸返
        // canonical 再加總，同 sanitized 同一把尺，唔好預算
        // 認得嗰類、已花嗰邊就當 0。Double 累計：飽和 Int
        // 逐格加次序依賴（變體格排邊度已花就唔同）。
        var canonicalTotals: [String: Double] = [:]
        if let doubleTotalsByRaw {
            for (raw, total) in doubleTotalsByRaw {
                // Round102：非有限總額（NaN／inf，損壞
                // caller 數據）以前入 canonicalTotals，
                // percent 出 NaN、排序次序亂。跳過壞格，
                // 其餘分類照計。
                guard total.isFinite,
                      let canonical = canonicalCategoryRaw(raw)
                else { continue }
                canonicalTotals[canonical, default: 0] += total
            }
        } else {
            for (raw, total) in totalsByRaw {
                guard let canonical = canonicalCategoryRaw(raw)
                else { continue }
                canonicalTotals[canonical, default: 0] += Double(total)
            }
        }
        var result: [Status] = []
        for (raw, hkd) in sanitized(budgets) {
            guard let category = ExpenseCategory(rawValue: raw) else { continue }
            let budgetDisplayMinor = convert(budgetMinor(hkd: hkd))
            guard budgetDisplayMinor > 0 else { continue }
            // Round142 fuzz：變體格有限值加總可以溢出 inf，
            // percent 之後出「inf%」、排序亦亂。±inf 夾
            // Int.max 量級。Round150：有限 >Int.max 真額
            // 照留（同 BudgetCalculator 一把尺），percent／
            // 排序跟真額，spent 顯示先飽和。
            let rawDoubleSpent = canonicalTotals[raw] ?? 0
            let doubleSpent: Double
            if rawDoubleSpent == .infinity {
                doubleSpent = Double(Int.max)
            } else if rawDoubleSpent == -.infinity {
                doubleSpent = Double(Int.min)
            } else if rawDoubleSpent.isNaN {
                doubleSpent = 0
            } else {
                doubleSpent = rawDoubleSpent
            }
            let spent = FeatureStore.saturatingInt(
                fromDouble: doubleSpent)
            // 同總預算提醒同一判定（80% / 100%），唔另寫一套。
            let level = NotificationHelper.budgetAlertLevel(
                expenseMinor: spent,
                budgetDisplayMinor: budgetDisplayMinor,
                alreadyAlerted: 0)
            result.append(Status(category: category,
                                 spentMinor: spent,
                                 budgetDisplayMinor: budgetDisplayMinor,
                                 level: level,
                                 doubleSpentMinor: doubleSpent))
        }
        result.sort {
            // Round166：跟未封頂 sortRatio 排（percent 顯示
            // 封頂後同分嗰陣唔好跟已花絕對值）；淨退款
            // ratio 負數，次序同 round154 跟真額一致（同
            // 預算嗰陣），唔跌返分類名次序。
            if $0.sortRatio != $1.sortRatio {
                return $0.sortRatio > $1.sortRatio
            }
            if $0.effectiveDoubleSpent != $1.effectiveDoubleSpent {
                return $0.effectiveDoubleSpent > $1.effectiveDoubleSpent
            }
            return $0.category.rawValue < $1.category.rawValue
        }
        return result
    }

    /// 提醒去重 key：月份＋帳本＋分類＋港幣預算值。
    /// 改預算金額可以再提醒（同總預算原設計一致）；
    /// budgetAlerted- 前綴令重置資料一齊清走。
    static func alertKey(monthKey: String, ledgerName: String,
                         categoryRaw: String, budgetHKDMinor: Int) -> String {
        // Overnight round67 fuzz5：帳本／分類按身份入 key——
        // 「Family」同「family 」係同一帳本（ledgerMatches），
        // 以前 exact 入 key，換個寫法入帳就再彈一次同一提醒；
        // 分類變體（餐饮）同 canonical 同理。
        let ledgerPart = Data(
            LedgerSearch.identityKey(ledgerName).utf8)
            .base64EncodedString()
        let categoryPart = Data(
            (canonicalCategoryRaw(categoryRaw)
                ?? LedgerSearch.identityKey(categoryRaw)).utf8)
            .base64EncodedString()
        return "budgetAlerted-cat-" + monthKey + "-" + ledgerPart
            + "-" + categoryPart + "-" + String(budgetHKDMinor)
    }
}

// MARK: - 設定頁：分類預算（摺疊區，跟 AlertSettingsView 一齊儲存）

struct CategoryBudgetSettingsSection: View {
    @Binding var texts: [String: String]
    var appLanguage: String
    @State private var expanded = false

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var configuredCount: Int {
        CategoryBudgetStore.budgets(fromTexts: texts).count
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                Text(t("每類每月預算（港幣），留空即係唔設定。支出去到嗰類預算 80% 同超支嗰陣會彈本機通知（跟上面超支提醒開關）。",
                       "Monthly budget per category (HKD); leave blank for none. You'll get a local notification at 80% and when a category goes over (follows the over-budget alerts switch above)."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                ForEach(CategoryBudgetStore.budgetableCategories) { category in
                    HStack(spacing: 10) {
                        CategoryIconView(category: category, size: 28)
                        Text(category.localizedLabel)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        TextField(t("未設定", "Not set"),
                                  text: Binding(
                                    get: { texts[category.rawValue] ?? "" },
                                    set: { texts[category.rawValue] = $0 }))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 110)
                            .accessibilityLabel(t("\(category.localizedLabel)每月預算（港幣）",
                                                  "\(category.localizedLabel) monthly budget (HKD)"))
                    }
                    .frame(minHeight: 44)
                }
            } label: {
                Label(configuredCount > 0
                        ? t("分類預算（已設定 \(configuredCount) 類）",
                            "Category budgets (\(configuredCount) set)")
                        : t("分類預算", "Category budgets"),
                      systemImage: "chart.pie.fill")
                    .frame(minHeight: 44)
            }
        }
        .listRowBackground(Theme.card)
    }
}

// MARK: - 統計頁：分類預算卡（月粒度＋支出先顯示，冇預算就唔出卡）

struct CategoryBudgetStatsCard: View {
    var totals: [LedgerStats.CategoryTotal]
    var periodLabel: String

    @AppStorage("categoryBudgetsHKD") private var budgetsData = Data()
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("hideBalances") private var hideBalances = false
    // 觀察顯示貨幣：轉貨幣嗰陣要重畫（換算經 FeatureStore 讀 defaults）。
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var statuses: [CategoryBudgetStore.Status] {
        var totalsByRaw: [String: Int] = [:]
        var doubleTotalsByRaw: [String: Double] = [:]
        for item in totals {
            totalsByRaw[item.category.rawValue, default: 0] =
                FeatureStore.saturatingAddMinor(
                    totalsByRaw[item.category.rawValue, default: 0],
                    item.total)
            doubleTotalsByRaw[item.category.rawValue, default: 0] +=
                item.effectiveDoubleTotal
        }
        return CategoryBudgetStore.statuses(
            totalsByRaw: totalsByRaw,
            budgets: CategoryBudgetStore.decode(budgetsData),
            convert: { FeatureStore.convertedMinor(amountMinor: $0, currencyCode: "HKD") },
            doubleTotalsByRaw: doubleTotalsByRaw)
    }

    var body: some View {
        let rows = statuses
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(t("\(periodLabel)分類預算", "\(periodLabel) Category Budgets"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                ForEach(rows) { status in
                    statusRow(status)
                }
            }
            .padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private func levelColor(_ level: Int) -> Color {
        switch level {
        case 2: return Theme.expense
        case 1: return .orange
        default: return Theme.accent
        }
    }

    private func statusText(_ status: CategoryBudgetStore.Status) -> String {
        // Round78 fuzz6：隱藏結餘嗰陣「已超支 ****／接近
        // 上限」加紅／橙色本身洩露預算狀態（% 同金額遮咗
        // 都冇用），出中性文案。
        if hideBalances {
            return t("金額已隱藏", "Amounts hidden")
        }
        switch status.level {
        case 2 where status.remainingMinor == 0:
            // Round67：啱啱用晒（100%）唔係超支 $0。
            return t("啱啱用晒預算", "Budget exactly used up")
        case 2:
            return t("已超支 ", "Over by ")
                + FeatureStore.maskedBalanceText(
                    LedgerFormat.magnitudeMinor(status.remainingMinor))
        case 1:
            return t("接近上限・仲剩 ", "Near limit · ")
                + FeatureStore.maskedBalanceText(status.remainingMinor)
                + t("", " left")
        default:
            return t("仲剩 ", "")
                + FeatureStore.maskedBalanceText(status.remainingMinor)
                + t("", " left")
        }
    }

    private func statusRow(_ status: CategoryBudgetStore.Status) -> some View {
        let color = hideBalances ? Theme.accent : levelColor(status.level)
        let progress = min(max(status.percent / 100.0, 0), 1.0)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                CategoryIconView(category: status.category, size: 28)
                Text(status.category.localizedLabel)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Text(hideBalances
                        ? "****"
                        : FeatureStore.maskedBalanceText(status.spentMinor)
                            + " / " + FeatureStore.maskedBalanceText(status.budgetDisplayMinor))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(hideBalances ? "****" : String(format: "%.0f%%", status.percent))
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .frame(minWidth: 44, alignment: .trailing)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.cardLight)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color)
                        .frame(width: hideBalances ? 0 : geometry.size.width * CGFloat(progress))
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
            Text(statusText(status))
                .font(.caption)
                .foregroundStyle(hideBalances || status.level == 0 ? Theme.secondaryText : color)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
