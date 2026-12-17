import Foundation
import SwiftData
import SwiftUI
import UserNotifications

// MARK: - v4.1.16 擷取核對／記錄成功提示／信用卡還款／分拆交易／每日總數
//
// 本檔只係新增元件，唔改現有流程：
// - CaptureChecklistView：捷徑設定核對頁（4 項自動檢查 + 6 項手動勾選 = 10 項）
// - RecordSuccessToast + RecordSuccessToastView + .recordSuccessToast(_:) modifier
// - CardRepaymentReminderView（slim banner + 收埋嘅提醒設定）/ CardRepaymentBannerView
// - SplitCalculator（純邏輯）+ SplitTransactionView
// - DailyTotals（純邏輯）+ DailyTotalRowView
// 版面一律流體寬度、設定收埋喺掣後面先展開（跟 Wong 嘅 UI 偏好）。

// MARK: - 記錄成功通知 helper + toast

/// 記錄成功提示嘅值型別：可以俾 toast overlay 顯示，亦可以經
/// NotificationHelper.notify 彈本機通知（跟返通知總開關＋擷取通知開關）。
enum RecordSuccessToast: Equatable {
    /// 已確認入帳。
    case recorded(merchant: String, amountText: String)
    /// 入咗待確認隊列。
    case pending(merchant: String, amountText: String)
    /// 自訂訊息。
    case custom(String)
    /// Round21：儲存失敗。以前失敗都用 .custom 彈綠剔「記錄成功」，
    /// 而家有專屬失敗樣式（紅色感嘆號＋停留耐啲俾用戶睇完）。
    case failure(String)

    static func from(_ transaction: LedgerTransaction) -> RecordSuccessToast {
        // Round8：toast 同佢彈嘅本機通知都唔可以繞過隱藏結餘。
        let amountText = FeatureStore.hideBalances
            ? "****"
            : LedgerTransaction.format(
                amountMinor: transaction.amountMinor,
                currencyCode: transaction.currencyCode
            )
        // Overnight round17：空白商戶唔好出「HK$68.00・」尾巴。
        let merchant = NotificationHelper.displayMerchant(transaction.merchant)
        if transaction.status == .pending {
            return .pending(merchant: merchant, amountText: amountText)
        }
        return .recorded(merchant: merchant, amountText: amountText)
    }

    var title: String {
        switch self {
        case .recorded:
            return AppLanguage.text("記錄成功", "Recorded")
        case .pending:
            return AppLanguage.text("已加入待確認", "Added to pending")
        case .custom:
            return AppLanguage.text("記錄成功", "Recorded")
        case .failure:
            return AppLanguage.text("儲存唔到", "Couldn't save")
        }
    }

    var message: String {
        switch self {
        case .recorded(let merchant, let amountText):
            return AppLanguage.text("已入帳 ", "Recorded ") + amountText + "・" + merchant
        case .pending(let merchant, let amountText):
            return amountText + "・" + merchant
        case .custom(let text), .failure(let text):
            return text
        }
    }

    var isFailure: Bool {
        if case .failure = self { return true }
        return false
    }

    var systemImage: String {
        switch self {
        case .recorded, .custom:
            return "checkmark.circle.fill"
        case .pending:
            return "clock.badge.checkmark.fill"
        case .failure:
            return "exclamationmark.triangle.fill"
        }
    }

    /// 彈本機通知（app 喺背景／捷徑擷取嗰陣用）。通知開關關咗就唔彈。
    func notify(identifier: String = "record-success-" + UUID().uuidString) {
        guard FeatureStore.notificationsEnabled && FeatureStore.captureNotificationsEnabled else { return }
        // Round31：撳通知去啱嘅頁——待確認開待確認列表、
        // 已入帳去最近；失敗唔跳頁（"none" 唔喺白名單）。
        let destination: String
        switch self {
        case .pending: destination = "pending"
        case .recorded, .custom: destination = "recent"
        case .failure: destination = "none"
        }
        NotificationHelper.notify(title: title, body: message,
                                  identifier: identifier,
                                  destination: destination)
    }

    /// Round90 fuzz6：通知 identifier 身份（純邏輯，可測）。
    /// 以前 Int(timeIntervalSince1970) 直轉，損壞還原嘅
    /// 極端日期（1e19 秒）overflow crash——round55 修咗
    /// 擷取／異常 identifier 夾值，呢度漏咗。跟返
    /// NotificationHelper.clampedEpochSeconds 同一把尺，
    /// 正常日期 identifier 不變。
    static func notificationIdentifier(
        fingerprint: String, createdAt: Date
    ) -> String {
        // Overnight round103：跟 round95 擷取／異常 identifier
        // 同一把尺——超長／夾空白換行雙向控制嘅 fingerprint
        // 以前原樣砌入 identifier，系統可能拒收成條通知；
        // 而家用穩定 hash 代替，正常 fingerprint 不變。
        // Round129：同擷取通知一把尺，毫秒分辨同秒孖生筆，
        // 整秒維持舊格式。
        "record-success-" + NotificationHelper
            .identifierComponent(fingerprint: fingerprint) + "-"
            + NotificationHelper
                .epochIdentityComponent(createdAt)
    }

    /// 由一筆交易直接彈「記錄成功」通知。Round24：identifier
    /// 用 fingerprint＋交易時間——同 fingerprint 嘅新交易唔好
    /// 取代舊通知唔彈（同擷取通知同一約定）。
    static func notify(transaction: LedgerTransaction) {
        from(transaction).notify(
            identifier: notificationIdentifier(
                fingerprint: transaction.fingerprint,
                createdAt: transaction.createdAt))
    }
}

/// 細細粒 toast 本體（overlay 用，唔阻撳：allowsHitTesting(false)）。
struct RecordSuccessToastView: View {
    var toast: RecordSuccessToast

    init(toast: RecordSuccessToast) {
        self.toast = toast
    }

    init(message: String) {
        self.toast = .custom(message)
    }

    init(transaction: LedgerTransaction) {
        self.toast = .from(transaction)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.systemImage)
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .foregroundStyle(toast.isFailure ? Theme.expense : Theme.income)
            Text(toast.message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardLight, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// Toast overlay：綁一個 optional toast，出現後自動消失（預設 2.5 秒）。
struct RecordSuccessToastOverlay<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var toast: RecordSuccessToast?
    var duration: TimeInterval
    var content: Content

    init(toast: Binding<RecordSuccessToast?>, duration: TimeInterval = 2.5, @ViewBuilder content: () -> Content) {
        self._toast = toast
        self.duration = duration
        self.content = content()
    }

    var body: some View {
        content
            .overlay(alignment: .bottom) {
                if let toast {
                    RecordSuccessToastView(toast: toast)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                        // A11y Round4：Reduce Motion 開咗唔好滑入，淨淡入。
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: toast)
            .task(id: toast) {
                guard let currentToast = toast else { return }
                // A11y Round4：toast 2.5 秒就消失，VoiceOver 用戶
                // 掃唔切就冇咗；出現即刻公告一次（訊息已跟語言／
                // 隱藏結餘遮罩，同畫面一致）。
                AccessibilityNotification.Announcement(currentToast.message).post()
                // Round21：失敗訊息長過成功提示，停留最少 5 秒睇得完。
                let effective = currentToast.isFailure ? max(duration, 5) : duration
                try? await Task.sleep(nanoseconds: UInt64(max(effective, 0.5) * 1_000_000_000))
                if !Task.isCancelled {
                    toast = nil
                }
            }
    }
}

extension View {
    /// 用法：@State private var toast: RecordSuccessToast? = nil
    ///       content.recordSuccessToast($toast)；成功嗰陣 toast = .from(transaction)
    func recordSuccessToast(_ toast: Binding<RecordSuccessToast?>, duration: TimeInterval = 2.5) -> some View {
        RecordSuccessToastOverlay(toast: toast, duration: duration) { self }
    }
}

// MARK: - 每日總數 helper + row

/// 每日總數（純邏輯）：只計已確認、未入垃圾桶嘅交易，
/// 金額一律經 FeatureStore.convertedMinor(for:) 換算做顯示貨幣先加總。
enum DailyTotals {
    struct DayTotal: Identifiable, Equatable {
        /// 當日 00:00（Calendar.startOfDay）。
        var date: Date
        var expenseMinor: Int
        var incomeMinor: Int
        var transferMinor: Int
        var count: Int

        var id: Date { date }
        /// 收入 − 支出（轉帳唔計）。Overnight round26：飽和減法，
        /// 同全 app 總額一致，損壞極端值唔好 overflow crash。
        var netMinor: Int {
            FeatureStore.saturatingSubtractMinor(incomeMinor, expenseMinor)
        }
    }

    /// 按日分組，最新嗰日排先。
    static func totals(for transactions: [LedgerTransaction], calendar: Calendar = .current) -> [DayTotal] {
        var grouped: [Date: DayTotal] = [:]
        for transaction in transactions where transaction.status == .confirmed && !transaction.isTrashed {
            let day = calendar.startOfDay(for: transaction.createdAt)
            var total = grouped[day] ?? DayTotal(date: day, expenseMinor: 0, incomeMinor: 0, transferMinor: 0, count: 0)
            let amount = FeatureStore.convertedMinor(for: transaction)
            // Overnight round26：飽和加法（以前普通 +=，同日夠多
            // 損壞大額交易會 overflow crash；其他總額一早飽和）。
            switch transaction.direction {
            case .expense:
                total.expenseMinor = FeatureStore.saturatingAddMinor(
                    total.expenseMinor, amount)
            case .income:
                total.incomeMinor = FeatureStore.saturatingAddMinor(
                    total.incomeMinor, amount)
            case .transfer:
                total.transferMinor = FeatureStore.saturatingAddMinor(
                    total.transferMinor, amount)
            }
            total.count += 1
            grouped[day] = total
        }
        return grouped.values.sorted { $0.date > $1.date }
    }

    /// 單日總數（冇交易嗰日回全 0）。
    static func total(for day: Date, transactions: [LedgerTransaction], calendar: Calendar = .current) -> DayTotal {
        let start = calendar.startOfDay(for: day)
        return totals(for: transactions, calendar: calendar).first { $0.date == start }
            ?? DayTotal(date: start, expenseMinor: 0, incomeMinor: 0, transferMinor: 0, count: 0)
    }
}

/// 每日總數細 row：日期 + 筆數，右邊支出／收入（跟隱藏結餘遮罩）。
struct DailyTotalRowView: View {
    var total: DailyTotals.DayTotal

    init(total: DailyTotals.DayTotal) {
        self.total = total
    }

    init(date: Date, transactions: [LedgerTransaction]) {
        self.total = DailyTotals.total(for: date, transactions: transactions)
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dayText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(AppLanguage.text("共 \(total.count) 筆", "\(total.count) transactions"))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("-" + FeatureStore.maskedBalanceText(total.expenseMinor))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("+" + FeatureStore.maskedBalanceText(total.incomeMinor))
                    .font(.caption)
                    .foregroundStyle(Theme.income)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var dayText: String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMM d (EEE)"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "M月d日（EEE）"
        }
        return formatter.string(from: total.date)
    }
}

// MARK: - 分拆交易（純邏輯）

/// 分拆交易純邏輯：驗證各部分金額加埋等於原總額（minor units，精確整數運算）。
enum SplitCalculator {
    struct Part: Identifiable, Equatable {
        var id: UUID
        var merchant: String
        var category: ExpenseCategory
        var amountMinor: Int

        init(id: UUID = UUID(), merchant: String, category: ExpenseCategory, amountMinor: Int) {
            self.id = id
            self.merchant = merchant
            self.category = category
            self.amountMinor = amountMinor
        }
    }

    static func totalMinor(parts: [Part]) -> Int {
        // Round8：各項金額各自合法都可以加到溢出（貼上超大數）；
        // 飽和加法，唔好喺 validation 計數嗰陣 crash。
        parts.reduce(0) { sum, part in
            let (next, overflow) = sum.addingReportingOverflow(part.amountMinor)
            return overflow ? (part.amountMinor >= 0 ? Int.max : Int.min) : next
        }
    }

    /// 仲差幾多先啱總額：正數 = 未填夠，負數 = 超出。
    static func remainingMinor(totalMinor: Int, parts: [Part]) -> Int {
        let (next, overflow) = totalMinor.subtractingReportingOverflow(self.totalMinor(parts: parts))
        return overflow ? (totalMinor >= 0 ? Int.max : Int.min) : next
    }

    static func isValid(totalMinor: Int, parts: [Part], currencyCode: String = FeatureStore.displayCurrency) -> Bool {
        validationError(totalMinor: totalMinor, parts: parts, currencyCode: currencyCode) == nil
    }

    /// 回 nil = 合格；否則回俾用戶睇嘅錯誤訊息。
    static func validationError(totalMinor: Int, parts: [Part], currencyCode: String = FeatureStore.displayCurrency) -> String? {
        if parts.count < 2 {
            return AppLanguage.text("至少要分拆做 2 項。", "Split into at least 2 parts.")
        }
        if parts.contains(where: { $0.amountMinor <= 0 }) {
            return AppLanguage.text("每一項金額都要大過 0。", "Every part must be more than 0.")
        }
        // Overnight round52：淨不可見字元嘅商戶名同空名一樣拒絕，
        // 唔好拆出一件睇唔到名嘅交易。
        if parts.contains(where: {
            LedgerSearch.strippingInvisibleFormatCharacters($0.merchant)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            return AppLanguage.text("每一項都要填商戶名稱。", "Every part needs a merchant name.")
        }
        let remaining = remainingMinor(totalMinor: totalMinor, parts: parts)
        if remaining > 0 {
            return AppLanguage.text(
                "各項加埋仲差 \(LedgerTransaction.format(amountMinor: remaining, currencyCode: currencyCode)) 先等於原總額。",
                "Parts are still \(LedgerTransaction.format(amountMinor: remaining, currencyCode: currencyCode)) short of the total."
            )
        }
        if remaining < 0 {
            // Overnight round82 fuzz4：remaining 飽和到 Int.min
            // 嗰陣 -remaining 直接 overflow crash（原總額負數＋
            // 各項超大）；封頂顯示，唔好喺出錯誤訊息嗰陣冧。
            let exceedMinor = remaining == Int.min ? Int.max : -remaining
            return AppLanguage.text(
                "各項加埋超出原總額 \(LedgerTransaction.format(amountMinor: exceedMinor, currencyCode: currencyCode))。",
                "Parts exceed the total by \(LedgerTransaction.format(amountMinor: exceedMinor, currencyCode: currencyCode))."
            )
        }
        return nil
    }

    /// OvernightD：分拆件繼承邊個 fingerprint。第一件繼承原交易
    /// fingerprint（recurring- 自動產生指紋除外，唔好令拆件變成
    /// 訂閱自動產生俾清掃合併），其餘件用新 split- UUID（回 nil
    /// 即係 caller 自己產生）。
    ///
    /// 以前原交易 hard delete、每件都新 UUID：同一銀行通知再
    /// 觸發嗰陣 fingerprint 查唔到、金額拆細咗 merge 又對唔上，
    /// 成筆重新入待確認，同拆咗嘅件雙計（split 復活）。第一件
    /// 保留原指紋之後，exact 去重照擋得住重觸發（捷徑帶通知
    /// 日期嗰種幾耐之後都擋；貼上訊息嗰種跟 24 小時窗）。
    /// 標籤／收據 sidecar 以 fingerprint 做 key，第一件繼承埋
    /// 嗰啲 sidecar，唔使搬。
    static func inheritedFingerprint(original: String, pieceIndex: Int) -> String? {
        // Round147：同 hasRecurringFingerprint 同一把尺——
        // 以前 exact hasPrefix，損壞匯入嘅「 Recurring-…」
        // 變體照繼承，第一件俾當訂閱自動產生，清掃可以
        // 合併掉一件；淨空白／零寬指紋亦照繼承，exact
        // 去重永遠對唔上。清洗後空／recurring 唔繼承，
        // padded hash 繼承清洗版，同一通知重觸發先擋得住。
        let cleaned = LedgerSearch
            .strippingInvisibleFormatCharacters(original)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard pieceIndex == 0, !cleaned.isEmpty,
              !cleaned.lowercased().hasPrefix("recurring-")
        else { return nil }
        return cleaned
    }

    /// OvernightD：拆件繼承備註之前清走系統標記。以前原備註
    /// 成份複製去每一件：「定期交易自動產生」令拆件俾當訂閱
    /// 自動產生（清掃可能合併掉一件）、「已退款配對」令拆件
    /// 永遠唔再配退款、「已合併重複通知」係原筆嘅合併歷史唔係
    /// 拆件嘅。用戶自己寫嘅備註內容保留。
    static func sanitizedInheritedNote(_ note: String) -> String {
        let markers = ["定期交易自動產生", "已合併重複通知", "已退款配對"]
        // Overnight round82 fuzz4：標記用，／；分隔兼帶冒號
        // 尾巴（「買餸，已退款配對：2026-12-10」）以前只按
        // 「・」分段，剝走標記剩「買餸，：日期」；標記排頭
        // 用；分隔（「已退款配對：日期；買餸」）成段俾當標記
        // 丟埋用戶備註。逐個標記連冒號尾巴（到下一個分隔符
        // 為止）成段剝走，用戶文字同分隔符保留。
        var result = note
        for marker in markers {
            let pattern = "(?:^|[・；;，,、\\s])?\\s*"
                + NSRegularExpression.escapedPattern(for: marker)
                + "(?:[:：][^・；;，,、]*)?(?=$|[・；;，,、])"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..<result.endIndex,
                                    in: result)
                result = regex.stringByReplacingMatches(
                    in: result, range: range, withTemplate: "")
            }
        }
        // 標記黐住用戶文字又冇冒號尾巴（「買餸定期交易自動
        // 產生」）上面 lookahead 唔中，逐字剝走標記本身，
        // 唔好俾拆件當系統標記。
        for marker in markers {
            result = result.replacingOccurrences(of: marker, with: "")
        }
        return result
            .replacingOccurrences(of: "・・", with: "・")
            .replacingOccurrences(of: "；；", with: "；")
            .replacingOccurrences(of: "，，", with: "，")
            .trimmingCharacters(
                in: CharacterSet(charactersIn: "・；;，,、 \t\n"))
    }

    /// 平均分拆：除唔盡嘅餘數逐 1 minor unit 派俾頭幾項，總和必等於 totalMinor。
    static func equalSplit(totalMinor: Int, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let base = totalMinor / count
        let remainder = totalMinor - base * count
        // 負總額（退款分拆）餘數係負數：逐 -1 派俾頭幾項，總和先等於總額。
        let step = remainder > 0 ? 1 : -1
        return (0..<count).map { index in base + (index < abs(remainder) ? step : 0) }
    }

    /// 貨幣小數位：跟 CurrencyMinorUnits 唯一定義（JPY／KRW／
    /// VND／IDR 零位、KWD／BHD／OMR 三位、其餘兩位）。
    /// Overnight round2：以前淨認 JPY／KRW，手動入 VND 會乘多
    /// 100 倍、KWD 會少一位小數，同 parser 入帳約定唔一致。
    static func fractionDigits(currencyCode: String) -> Int {
        CurrencyMinorUnits.exponent(for: currencyCode)
    }

    /// 全形數字／小數點／逗號正規化（貼上「１，２３４．５０」都入到）。
    private static func normalizingFullWidthAmount(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "０": result.append("0")
            case "１": result.append("1")
            case "２": result.append("2")
            case "３": result.append("3")
            case "４": result.append("4")
            case "５": result.append("5")
            case "６": result.append("6")
            case "７": result.append("7")
            case "８": result.append("8")
            case "９": result.append("9")
            case "．", "。": result.append(".")
            case "，": result.append(",")
            case "＋": result.append("+")
            case "－", "−": result.append("-")
            // Overnight round94 fuzz5：全形貨幣符號／字母
            // （「＄60／￥60／ＨＫＤ６０」）以前唔正規化，
            // ＄／￥ 跌落中文 fallback 唔理欄位幣別照入數，
            // ＨＫＤ 就成筆拒絕。轉返半形俾標記身份把關。
            case "＄": result.append("$")
            case "￥": result.append("¥")
            case "￡": result.append("£")
            default:
                if let scalar = character.unicodeScalars.first,
                   character.unicodeScalars.count == 1,
                   (0xFF21...0xFF3A).contains(scalar.value)
                    || (0xFF41...0xFF5A).contains(scalar.value),
                   let converted = UnicodeScalar(scalar.value - 0xFEE0) {
                    result.unicodeScalars.append(converted)
                } else if character == "\u{3000}"
                            || character == "\u{00A0}"
                            || character == "\u{2009}"
                            || character == "\u{202F}" {
                    result.append(" ")
                } else {
                    result.append(character)
                }
            }
        }
        return result
    }

    /// 用戶輸入文字 → minor units（小數位跟 fractionDigits／
    /// CurrencyMinorUnits）。唔合法回 nil。
    /// Round13：阿拉伯數字解唔到嗰陣 fallback 中文金額（「三百五」「一百二十蚊」
    /// 「千二」「60蚊」），手動入帳／預算／分帳欄打中文都入到；負數唔 fallback。
    /// Round8：統一用 Decimal 精確捨入（以前 Double：2.675 入分拆／AA 變 267、
    /// 編輯器 Decimal 變 268，同一金額兩個答案）；千分位逗號要啱組
    /// （「12,34」以前靜靜雞變 1234、「,5」變 5）；「12abc」「12.34.56」
    /// 唔可以俾中文 fallback 食前綴當啱數。
    static func parseAmountMinor(_ text: String, currencyCode: String) -> Int? {
        let trimmed = normalizingFullWidthAmount(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let exponent = fractionDigits(currencyCode: currencyCode)
        // 負數一律唔收（包括「負三百蚊」——中文 parser 會搵到入面嘅正數）。
        if trimmed.hasPrefix("-") || trimmed.hasPrefix("負") || trimmed.hasPrefix("负") {
            return nil
        }
        var unsigned = trimmed.hasPrefix("+") ? String(trimmed.dropFirst()) : trimmed
        // Overnight round63：貼上帶貨幣標記嘅金額（「HK$60」
        // 「US$60」「60 HKD」）以前跌落中文 fallback，唔理欄位
        // 幣別照抽數字——US$ 貼入 HKD 欄靜靜雞當港幣。標記同
        // 欄位幣別相符先剝走照收，唔相符回 nil 等用戶改幣別；
        // 通用「$」只認美元系幣別、「¥」只認日圓／人民幣。
        let targetCurrency = currencyCode
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let markerCurrencies: [(String, Set<String>)] = [
            ("HK$", ["HKD"]), ("US$", ["USD"]), ("NT$", ["TWD"]),
            ("CA$", ["CAD"]), ("NZ$", ["NZD"]), ("AU$", ["AUD"]),
            ("S$", ["SGD"]), ("A$", ["AUD"]), ("C$", ["CAD"]),
            ("CN¥", ["CNY"]), ("JP¥", ["JPY"]),
            ("HKD", ["HKD"]), ("USD", ["USD"]), ("CNY", ["CNY"]),
            ("RMB", ["CNY"]), ("JPY", ["JPY"]), ("KRW", ["KRW"]),
            ("THB", ["THB"]), ("EUR", ["EUR"]), ("GBP", ["GBP"]),
            ("TWD", ["TWD"]), ("SGD", ["SGD"]), ("AUD", ["AUD"]),
            ("CAD", ["CAD"]), ("MOP", ["MOP"]), ("NZD", ["NZD"]),
            ("CHF", ["CHF"]), ("MYR", ["MYR"]), ("PHP", ["PHP"]),
            ("IDR", ["IDR"]), ("VND", ["VND"]), ("INR", ["INR"]),
            ("AED", ["AED"]), ("KWD", ["KWD"]), ("BHD", ["BHD"]),
            ("OMR", ["OMR"]),
            ("港幣", ["HKD"]), ("港元", ["HKD"]), ("港紙", ["HKD"]),
            ("美元", ["USD"]), ("美金", ["USD"]),
            ("人民幣", ["CNY"]), ("人仔", ["CNY"]),
            ("日圓", ["JPY"]), ("日元", ["JPY"]),
            ("韓元", ["KRW"]), ("韓圜", ["KRW"]),
            ("泰銖", ["THB"]), ("泰幣", ["THB"]), ("歐元", ["EUR"]),
            ("英鎊", ["GBP"]), ("新台幣", ["TWD"]), ("台幣", ["TWD"]),
            ("臺幣", ["TWD"]), ("新加坡幣", ["SGD"]), ("坡幣", ["SGD"]),
            ("澳門幣", ["MOP"]), ("澳元", ["AUD"]), ("澳幣", ["AUD"]),
            ("加元", ["CAD"]),
            // Overnight round115 fuzz2：美紙／坡紙／加幣／
            // 紐元／瑞士法郎／令吉／馬幣／韓幣／日幣／
            // 澳門元／新加坡元以前冇標記把關，「60美紙」
            // 貼入 HKD 欄跌落中文 fallback 靜靜雞當港幣。
            ("美紙", ["USD"]), ("坡紙", ["SGD"]),
            ("加幣", ["CAD"]), ("紐元", ["NZD"]),
            ("紐幣", ["NZD"]), ("瑞士法郎", ["CHF"]),
            ("令吉", ["MYR"]), ("馬幣", ["MYR"]),
            ("韓幣", ["KRW"]), ("日幣", ["JPY"]),
            ("澳門元", ["MOP"]),
            ("新加坡元", ["SGD"]), ("新加坡幣", ["SGD"]),
            // Overnight round94 fuzz5：披索／盧比／越南盾符號
            // 同 RM／Rp 別名以前金額欄認唔到——₱60 貼入 HKD
            // 欄跌落中文 fallback 靜靜雞當港幣，RM60 就連
            // MYR 欄都拒絕（收據／Gemini 路徑 round82 已認）。
            // Round133：簡體幣名（港币／人民币／欧元／英镑／
            // 韩元／泰铢／台币／澳门币等，OCR round115 已認）
            // 以前金額欄冇標記把關——「60港币」貼入 USD 欄跌落
            // 中文 fallback 靜靜雞當美金，「60韩元」貼入 KRW 欄
            // 就俾下面元字守衛拒絕，啱欄都入唔到。
            ("港币", ["HKD"]), ("人民币", ["CNY"]),
            ("欧元", ["EUR"]), ("英镑", ["GBP"]),
            ("韩元", ["KRW"]), ("韩币", ["KRW"]),
            ("泰铢", ["THB"]), ("新台币", ["TWD"]),
            ("台币", ["TWD"]), ("澳门币", ["MOP"]),
            ("澳门元", ["MOP"]), ("日币", ["JPY"]),
            ("日圆", ["JPY"]), ("纽元", ["NZD"]),
            ("纽币", ["NZD"]), ("马币", ["MYR"]),
            ("澳币", ["AUD"]), ("加币", ["CAD"]),
            ("新加坡币", ["SGD"]),
            ("RM", ["MYR"]), ("RP", ["IDR"]),
            ("$", ["HKD", "USD", "SGD", "AUD", "CAD", "TWD", "NZD", "MOP"]),
            ("¥", ["JPY", "CNY"]), ("€", ["EUR"]), ("£", ["GBP"]),
            ("₩", ["KRW"]), ("฿", ["THB"]), ("₱", ["PHP"]),
            ("₹", ["INR"]), ("₫", ["VND"])
        ]
        // Overnight round94 fuzz5：「60港幣正／60美元正」尾隨
        // 正／整令後綴標記對唔上，以前跌落中文 fallback
        // 唔理欄位幣別照入數。標記後面嘅正／整先剝走，
        // 俾下面標記身份把關（唔相符照拒絕）。
        if unsigned.hasSuffix("正") || unsigned.hasSuffix("整") {
            let withoutSuffix = String(unsigned.dropLast())
            let chineseMarkers = markerCurrencies
                .map { $0.0 }
                .filter { $0.contains(where: { !$0.isASCII }) }
            if chineseMarkers.contains(where: {
                withoutSuffix.hasSuffix($0)
            }) {
                unsigned = withoutSuffix
            }
        }
        // Round133：雙標記貼上（「HK$60 HKD／$60 HKD／
        // 港幣$60」）以前只剝第一個標記，剩低嗰個令成筆
        // 俾 looksNumeric 拒絕。逐個剝（上限 3 個），每個
        // 都要同欄位幣別相符，唔相符照回 nil。
        var markerStrips = 0
        while markerStrips < 3 {
            var strippedMarker = false
            for (marker, currencies) in markerCurrencies {
                let upperUnsigned = unsigned.uppercased()
                let hasMarker = upperUnsigned.hasPrefix(marker)
                    || upperUnsigned.hasSuffix(marker)
                guard hasMarker else { continue }
                // 標記要黐住數字（「HKD 60／60 HKD」空格可以），
                // 唔好將英文詞入面嘅字母當標記。
                let stripped = unsigned
                    .replacingOccurrences(
                        of: marker, with: "",
                        options: [.caseInsensitive, .anchored])
                let strippedSuffix = stripped
                    .replacingOccurrences(
                        of: marker, with: "",
                        options: [.caseInsensitive, .anchored, .backwards])
                let remainder = strippedSuffix
                    .trimmingCharacters(in: .whitespaces)
                guard remainder.contains(where: { $0.isNumber }) else {
                    continue
                }
                guard currencies.contains(targetCurrency) else { return nil }
                unsigned = remainder
                strippedMarker = true
                break
            }
            if !strippedMarker { break }
            markerStrips += 1
        }
        // Overnight round82 fuzz4：「60蚊」貼入 USD 欄、
        // 「60元」貼入 EUR 欄以前跌落中文 fallback，靜靜雞
        // 當欄位幣別入帳（同 round63 US$ 貼入 HKD 欄同一
        // 問題，中文標記漏咗）。蚊只認港幣；元／圓只認
        // 港／人民／台／澳門幣（日圓／港元上面標記已剝走，
        // 唔會誤傷）。唔相符回 nil 等用戶改幣別。
        if unsigned.contains("蚊"), targetCurrency != "HKD" {
            return nil
        }
        if unsigned.contains("元") || unsigned.contains("圓"),
           !["HKD", "CNY", "TWD", "MOP"].contains(targetCurrency) {
            return nil
        }
        // Overnight round111 final fuzz：粵語「五文／六十文」
        // 以前中文 fallback 唔認文單位入唔到，「60文」就靠
        // 裸數字入任何貨幣欄都得（貼入 USD 欄靜靜雞當美金，
        // 同 round82「60蚊」貼入 USD 欄同一問題）。文只認
        // 港幣，尾隨文／文錢／文正／文整轉蚊再解。
        for suffix in ["文錢", "文正", "文整", "文"]
        where unsigned.hasSuffix(suffix) && unsigned.count > suffix.count {
            guard targetCurrency == "HKD" else { return nil }
            let base = String(unsigned.dropLast(suffix.count))
            return parseAmountMinor(base + "蚊", currencyCode: "HKD")
        }
        if unsigned.contains("文") { return nil }
        // Overnight round111 final fuzz：「60仙／六十仙／
        // 十二毫」以前 fallback 唔認（得單字「五仙／五毫」
        // 入到），「五分」貼入 USD 欄仲靜靜雞當 5 美仙。
        // 仙／分／毫／角／毛尾只認港幣／澳門幣，按單位
        // 除返；base 解唔到（五仙嗰種）跌返下面 fallback。
        // base 帶蚊／元（「5蚊50仙」）唔截，fallback 本身
        // 識計蚊加仙位。
        if let last = unsigned.last,
           "仙分毫角毛".contains(last), unsigned.count > 1 {
            guard targetCurrency == "HKD"
                || targetCurrency == "MOP" else { return nil }
            let base = String(unsigned.dropLast())
            if !base.contains(where: { "蚊元圓文".contains($0) }),
               let baseMinor = parseAmountMinor(
                   base, currencyCode: "HKD") {
                let divisor = (last == "仙" || last == "分")
                    ? 100 : 10
                let minor = (baseMinor + divisor / 2) / divisor
                return minor > 0 ? minor : nil
            }
        }
        // Overnight round63：撇號千分位（瑞士收據「1'234.50」）
        // 以前跌落中文 fallback 只食頭「1」變 $1。
        if unsigned.range(
            of: "^[0-9]{1,3}(['\u{2019}][0-9]{3})+(\\.[0-9]*)?$",
            options: .regularExpression) != nil {
            unsigned = unsigned.replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: "\u{2019}", with: "")
        } else if unsigned.range(
            of: "^[0-9]{1,3}(['\u{2019}][0-9]{3})+,[0-9]{1,2}$",
            options: .regularExpression) != nil {
            unsigned = unsigned.replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: "\u{2019}", with: "")
                .replacingOccurrences(of: ",", with: ".")
        }
        // Overnight round52：空格千分位（歐洲收據貼上「1 234.50」）
        // 以前跌落中文 fallback，只食頭「1」變 $1.00；分組啱先
        // 剝空格當數字，唔啱分組嘅空格寫法下面 looksNumeric 拒絕。
        if unsigned.range(
            of: "^[0-9]{1,3}( [0-9]{3})+(\\.[0-9]*)?$",
            options: .regularExpression) != nil {
            unsigned = unsigned.replacingOccurrences(of: " ", with: "")
        } else if unsigned.range(
            of: "^[0-9]{1,3}( [0-9]{3})+,[0-9]{1,2}$",
            options: .regularExpression) != nil {
            // 歐洲寫法「1 234,50」：空格千分位＋逗號小數。
            unsigned = unsigned.replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: ",", with: ".")
        }
        // Overnight round82 fuzz4：EUR 欄貼歐洲寫法
        // 「12,34／1.234,56」以前俾千分位組法拒絕（收據／
        // Gemini 路徑一早認得，金額欄漏咗）。只限 EUR，
        // HKD「12,34」照舊拒絕唔亂估。
        if targetCurrency == "EUR" {
            if unsigned.range(
                of: "^[0-9]{1,3}(\\.[0-9]{3})+,[0-9]{1,2}$",
                options: .regularExpression) != nil {
                unsigned = unsigned
                    .replacingOccurrences(of: ".", with: "")
                    .replacingOccurrences(of: ",", with: ".")
            } else if unsigned.range(
                of: "^[0-9]+,[0-9]{1,2}$",
                options: .regularExpression) != nil {
                unsigned = unsigned
                    .replacingOccurrences(of: ",", with: ".")
            }
        }
        // 千分位：有逗號就要係 1,234 / 12,345,678.90 呢種組法。
        let mantissaText = String(unsigned.prefix(while: { $0 != "e" && $0 != "E" }))
        if mantissaText.contains(",") {
            let pieces = mantissaText.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            let integerPart = pieces.first.map(String.init) ?? ""
            let groups = integerPart.split(separator: ",", omittingEmptySubsequences: false)
            let groupingOK = groups.count > 1
                && (1...3).contains(groups[0].count)
                && groups.dropFirst().allSatisfy { $0.count == 3 }
                && groups.allSatisfy { $0.allSatisfy { $0.isNumber && $0.isASCII } }
            if !groupingOK { return nil }
        }
        let cleaned = unsigned.replacingOccurrences(of: ",", with: "")
        let numericPattern = "^[0-9]+(\\.[0-9]*)?([eE][+-]?[0-9]+)?$|^\\.[0-9]+([eE][+-]?[0-9]+)?$"
        if cleaned.range(of: numericPattern, options: .regularExpression) != nil {
            // 超長數字串 Decimal 都可能溢出／變 NaN，長度先封頂
            // （1e3 呢種短寫法唔受影響）。
            guard cleaned.count <= 40,
                  let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
                  value > 0, !value.isNaN else { return nil }
            var scaled = value
            for _ in 0..<exponent { scaled *= 10 }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &scaled, 0, .plain)
            guard !rounded.isNaN, rounded > 0, rounded <= Decimal(Int.max) else { return nil }
            let minor = NSDecimalNumber(decimal: rounded).intValue
            return minor > 0 ? minor : nil
        }
        // v4.1.195：阿拉伯數字＋中文量級（5千＝5000、
        // 5萬＝50000、1.5萬＝15000）。以前跌落中文
        // fallback，裸數字分支食頭「5」當 $5 靜靜入錯數
        // （差一千／一萬倍）。乾淨寫法先計；複合／壞寫法
        // （5萬5千／12千34）回 nil 等用戶改，唔好食前綴。
        // 純中文寫法（五千／五萬）照舊行下面 fallback。
        if unsigned.range(
            of: "^[0-9]+(\\.[0-9]+)?[千萬万億亿](蚊|元|圓|正|整)?$",
            options: .regularExpression) != nil {
            let unitMultipliers: [(String, Decimal)] = [
                ("億", 100_000_000), ("亿", 100_000_000),
                ("萬", 10_000), ("万", 10_000),
                ("千", 1_000)
            ]
            for (unit, multiplier) in unitMultipliers
            where unsigned.contains(unit) {
                var numberText = unsigned
                for suffix in ["蚊", "元", "圓", "正", "整"]
                where numberText.hasSuffix(suffix) {
                    numberText = String(numberText.dropLast())
                }
                numberText = String(
                    numberText.dropLast())
                guard numberText.count <= 40,
                      let value = Decimal(
                        string: numberText,
                        locale: Locale(
                            identifier: "en_US_POSIX")),
                      value > 0, !value.isNaN else {
                    return nil
                }
                var scaled = value * multiplier
                for _ in 0..<exponent { scaled *= 10 }
                var rounded = Decimal()
                NSDecimalRound(&rounded, &scaled, 0, .plain)
                guard !rounded.isNaN, rounded > 0,
                      rounded <= Decimal(Int.max) else {
                    return nil
                }
                let minor = NSDecimalNumber(
                    decimal: rounded).intValue
                return minor > 0 ? minor : nil
            }
            return nil
        }
        if let first = unsigned.first, first.isNumber,
           first.isASCII,
           unsigned.contains(where: {
               "千萬万億亿".contains($0)
           }) {
            return nil
        }
        // 似數字但寫法壞咗（12abc／12.34.56／1,2,3／inf／nan）：
        // 唔好 fallback 中文 parser 食前綴，寧願叫用戶改。
        // Overnight round52：空格／底線／斜線夾雜嘅數字垃圾
        // （「1 23」「12 34」「1_234」「12/34」「60 lunch」）以前
        // 唔算 looksNumeric，跌落中文 fallback 食頭一段入錯數；
        // 純 ASCII 數字加分隔符／英文嘅寫法一律拒絕等用戶改。
        // 中文單位寫法（「60 蚊」）有非 ASCII 字，照行 fallback。
        // Overnight round63：其他分隔符垃圾（「60~70」「(60)」
        // 「60|70」「1'23」）以前唔算 looksNumeric，跌落中文
        // fallback 食頭一段入錯數；一律拒絕等用戶改。
        let looksNumeric = trimmed.contains(where: { $0.isNumber && $0.isASCII })
            && trimmed.allSatisfy { ($0.isNumber && $0.isASCII) || $0.isLetter && $0.isASCII
                || ",.+-_ /'\u{2019}~–—|@#()[]:;*%!?&=".contains($0) }
        if looksNumeric { return nil }
        guard let chineseMinor = BankMessageParser.parseChineseAmount(text) else { return nil }
        // parseChineseAmount 回傳係兩位小數嘅 minor；按目標貨幣
        // 小數位縮放：零位除返 100、三位乘 10、兩位照舊。
        if exponent == 0 {
            // 唔用 (x + 50) / 100：x 近 Int.max 嗰陣加法溢出 crash。
            let minor = chineseMinor / 100 + (chineseMinor % 100 >= 50 ? 1 : 0)
            return minor > 0 ? minor : nil
        }
        if exponent > 2 {
            let (scaled, overflow) = chineseMinor
                .multipliedReportingOverflow(by: 10)
            guard !overflow else { return nil }
            return scaled > 0 ? scaled : nil
        }
        return chineseMinor > 0 ? chineseMinor : nil
    }

    /// minor units → 輸入框文字。Round8：整數運算砌字串，
    /// 以前經 Double，超大金額（>2^53）尾數會走樣、來回轉換唔等值。
    static func amountText(amountMinor: Int, currencyCode: String) -> String {
        let digits = fractionDigits(currencyCode: currencyCode)
        if digits == 0 {
            return String(amountMinor)
        }
        // Overnight round2：三位小數（KWD／BHD／OMR）除數 1000、
        // 小數補足三位；以前寫死 %100，KWD 10005 minor 會出
        // 「100.05」再讀返變 100050，來回唔等值。
        let divisor = UInt(CurrencyMinorUnits.divisor(for: currencyCode))
        let sign = amountMinor < 0 ? "-" : ""
        let magnitude = amountMinor.magnitude
        var fractionText = String(magnitude % divisor)
        while fractionText.count < digits {
            fractionText = "0" + fractionText
        }
        return sign + String(magnitude / divisor) + "." + fractionText
    }

    /// 切換貨幣嗰陣保留「數字本身」再按新貨幣小數位重寫輸入框：
    /// HKD 100.50 → JPY「101」、JPY 100 → HKD「100.00」。
    /// 同小數位（HKD→USD）新幣別解得到就回 nil 唔郁輸入，
    /// 解唔到（帶舊幣別標記）就重寫純數字；金額唔合法回 nil。
    static func convertedAmountText(_ text: String, from sourceCode: String, to targetCode: String) -> String? {
        let sourceDigits = fractionDigits(currencyCode: sourceCode)
        let targetDigits = fractionDigits(currencyCode: targetCode)
        guard let minor = parseAmountMinor(text, currencyCode: sourceCode)
        else { return nil }
        // Round133：同小數位切貨幣（HKD→USD）以前文字唔郁，
        // 「60蚊／60港幣」切完俾新幣別標記守衛拒絕，儲存掣
        // 灰咗又只講「填大過 0」。新幣別解唔到就按原數值
        // 重寫純數字（切貨幣保留數字本身，同下面一致）；
        // 解得到（「60」）唔郁用戶輸入。
        if sourceDigits == targetDigits {
            return parseAmountMinor(text, currencyCode: targetCode) == nil
                ? amountText(amountMinor: minor, currencyCode: targetCode)
                : nil
        }
        // Overnight round2：按小數位差縮放（唔再假設得 0↔2）：
        // HKD→KWD 乘 10、KWD→HKD 除 10 四捨五入、KWD→JPY 除
        // 1000 四捨五入；舊寫法 KWD→HKD 會乘 100 變大 1000 倍。
        let delta = targetDigits - sourceDigits
        if delta < 0 {
            var divisor = 1
            for _ in 0..<(-delta) { divisor *= 10 }
            let rounded = minor / divisor
                + (minor % divisor >= divisor / 2 ? 1 : 0)
            return amountText(amountMinor: rounded, currencyCode: targetCode)
        }
        var multiplier = 1
        for _ in 0..<delta { multiplier *= 10 }
        let (scaled, overflow) = minor
            .multipliedReportingOverflow(by: multiplier)
        guard !overflow else { return nil }
        return amountText(amountMinor: scaled, currencyCode: targetCode)
    }

    /// 按比例分一筆 minor 總額（原檔港幣／回贈）俾各部分：
    /// 最大餘數法，總和必等於 total、每份 >= 0（total >= 0 嗰陣）。
    /// 以前逐份 round、最後一份補齊：hkdMinor=1 分三份會出負數份。
    static func proportionalShares(total: Int, partMinors: [Int], totalMinor: Int) -> [Int] {
        guard !partMinors.isEmpty else { return [] }
        // P1: negative total (refund hkdMinor) shares keep the sign;
        // previously returned zeros and the refund vanished on split.
        if total < 0, total != Int.min, totalMinor > 0 {
            return proportionalShares(total: -total, partMinors: partMinors,
                                      totalMinor: totalMinor).map { -$0 }
        }
        guard total > 0, totalMinor > 0 else {
            return Array(repeating: 0, count: partMinors.count)
        }
        var floors: [Int] = []
        var remainders: [Decimal] = []
        for part in partMinors {
            let raw = Decimal(total) * Decimal(max(part, 0)) / Decimal(totalMinor)
            var floorValue = Decimal()
            var rawCopy = raw
            NSDecimalRound(&floorValue, &rawCopy, 0, .down)
            let floorInt = floorValue > Decimal(Int.max) ? total : NSDecimalNumber(decimal: floorValue).intValue
            floors.append(min(max(floorInt, 0), total))
            remainders.append(raw - floorValue)
        }
        let floorsTotal = floors.reduce(0) { sum, value in
            let (next, overflow) = sum.addingReportingOverflow(value)
            return overflow ? Int.max : next
        }
        var leftover = total - floorsTotal
        let order = partMinors.indices.sorted {
            remainders[$0] == remainders[$1] ? $0 < $1 : remainders[$0] > remainders[$1]
        }
        // 正常最大餘數法 leftover < 份數；parts 加埋唔等於 totalMinor
        // 嘅異常呼叫唔可以逐 1 派到天荒地老，成嚿俾第一份。
        if leftover > order.count, let first = order.first {
            floors[first] += leftover
            leftover = 0
        }
        var cursor = 0
        while leftover > 0 && !order.isEmpty {
            floors[order[cursor % order.count]] += 1
            leftover -= 1
            cursor += 1
        }
        // Decimal 除法尾差令 floors 加埋超 total 嗰陣（理論上唔會），
        // 由最後一份扣返，總和點都等於 total、唔出負數。
        while leftover < 0 {
            guard let index = floors.lastIndex(where: { $0 > 0 }) else { break }
            let deduction = min(floors[index], -leftover)
            floors[index] -= deduction
            leftover += deduction
        }
        return floors
    }

    /// AA 人數輸入：全形數字（「２」）同前後空格都接受，範圍外回 nil。
    static func parsePeople(_ text: String) -> Int? {
        let normalized = normalizingFullWidthAmount(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let people = Int(normalized),
              (2...maxAAPeople).contains(people) else { return nil }
        return people
    }

    // MARK: AA 分帳

    struct AASplit: Equatable {
        /// 每人嗰份（第一份係自己），加埋等於總額。
        var sharesMinor: [Int]
        var ownShareMinor: Int
        /// 朋友合共欠你嘅金額（總額 − 自己嗰份）。
        var owedMinor: Int
    }

    /// AA 人數上限：酒席一圍 12 人、公司聚餐都唔會過 200；
    /// 以前人數欄打 999999999 會整到 equalSplit 開億級陣列卡死／OOM。
    static let maxAAPeople = 200

    /// AA 分帳：除唔盡嘅餘數由自己嗰份包底（同 equalSplit 一致），
    /// 唔會出現自己俾少一仙、朋友夾多一仙嘅情況。
    /// 總額 <= 0、人數 < 2 或者超過上限回 nil。
    static func aaSplit(totalMinor: Int, people: Int) -> AASplit? {
        guard totalMinor > 0, people >= 2, people <= maxAAPeople else { return nil }
        let shares = equalSplit(totalMinor: totalMinor, count: people)
        guard let ownShare = shares.first else { return nil }
        return AASplit(sharesMinor: shares, ownShareMinor: ownShare,
                       owedMinor: totalMinor - ownShare)
    }

    /// Round17：AA 名單解析。香港人打名慣用頓號／全形逗號
    /// （「阿媽、阿爸」「阿媽，阿爸」），以前只當成一個名，
    /// splitInfo 寫「阿媽、阿爸 欠你 $X」分唔清邊個欠幾多。
    /// 分隔符：, ，、; ；/ ／換行。唔用空格分（英文名有空格）。
    static func parseSplitNames(_ text: String) -> [String] {
        // Overnight round63：&／|／・／tab 都係名單分隔符
        // （「阿媽 & 阿爸」以前當一個人，splitInfo 欠款人錯）。
        text.components(separatedBy: CharacterSet(
            charactersIn: ",，、;；/／&＆|｜・\n\t"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            // Overnight round52：淨不可見字元嘅「名」唔算一個人，
            // 以前會計入名單令 splitInfo 出一個睇唔到嘅欠款人、
            // 仲可能觸發名數多過人數嘅錯誤。
            .filter {
                !LedgerSearch.strippingInvisibleFormatCharacters($0)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
    }
}

// MARK: - 分拆交易頁

/// 分拆一筆交易做 2 項或以上（商戶／分類／金額逐項填），
/// 儲存嗰陣用各部分（已確認）取代原交易。總和唔等於原總額就唔俾儲存。
struct SplitTransactionView: View {
    var transaction: LedgerTransaction
    var onDone: (() -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [EditableRow]
    @State private var errorText: String? = nil

    private struct EditableRow: Identifiable {
        var id: UUID = UUID()
        var merchant: String
        var category: ExpenseCategory
        var amountText: String
    }

    init(transaction: LedgerTransaction, onDone: (() -> Void)? = nil) {
        self.transaction = transaction
        self.onDone = onDone
        let halves = SplitCalculator.equalSplit(totalMinor: transaction.amountMinor, count: 2)
        _rows = State(initialValue: halves.map { amount in
            EditableRow(
                merchant: transaction.merchant,
                category: transaction.category,
                amountText: SplitCalculator.amountText(amountMinor: amount, currencyCode: transaction.currencyCode)
            )
        })
    }

    private var parts: [SplitCalculator.Part] {
        rows.map { row in
            SplitCalculator.Part(
                id: row.id,
                merchant: row.merchant.trimmingCharacters(in: .whitespacesAndNewlines),
                category: row.category,
                amountMinor: SplitCalculator.parseAmountMinor(row.amountText, currencyCode: transaction.currencyCode) ?? 0
            )
        }
    }

    private var validationError: String? {
        SplitCalculator.validationError(totalMinor: transaction.amountMinor, parts: parts, currencyCode: transaction.currencyCode)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    header
                    Spacer(minLength: 8)
                    Button(AppLanguage.text("確認", "Confirm")) { save() }
                        .font(.headline)
                        .disabled(validationError != nil)
                }
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach($rows) { $row in
                        rowCard(row: $row)
                    }
                    HStack(spacing: 10) {
                        Button {
                            addRow()
                        } label: {
                            Label(AppLanguage.text("加一項", "Add part"), systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(Theme.accent)

                        Button {
                            fillRemainingIntoLastRow()
                        } label: {
                            Label(AppLanguage.text("餘額填入最後一項", "Fill remainder"), systemImage: "wand.and.stars")
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(Theme.accent)
                    }

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.expense)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let errorText {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(Theme.expense)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        save()
                    } label: {
                        Text(AppLanguage.text("確認分拆", "Confirm split"))
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(validationError != nil)

                    Button(AppLanguage.text("取消", "Cancel")) {
                        dismiss()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Theme.secondaryText)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            }
        }
        .keyboardDismissable()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AppLanguage.text("分拆交易", "Split transaction"))
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.text)
            Text(
                transaction.merchant + "・"
                    + LedgerTransaction.format(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
                    + AppLanguage.text("（各項加埋要等於呢個總額）", " (parts must add up to this total)")
            )
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowCard(row: Binding<EditableRow>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(AppLanguage.text("商戶", "Merchant"), text: row.merchant)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity, minHeight: 44)
                if rows.count > 2 {
                    Button(role: .destructive) {
                        rows.removeAll { $0.id == row.wrappedValue.id }
                    } label: {
                        Image(systemName: "trash")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(AppLanguage.text("刪除呢一項", "Delete this part"))
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    categoryPicker(row: row)
                    amountField(row: row)
                }
                VStack(alignment: .leading, spacing: 10) {
                    categoryPicker(row: row)
                    amountField(row: row)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        }
    }

    private func categoryPicker(row: Binding<EditableRow>) -> some View {
        Picker(AppLanguage.text("分類", "Category"), selection: row.category) {
            ForEach(ExpenseCategory.allCases) { category in
                Text(category.localizedLabel).tag(category)
            }
        }
        .pickerStyle(.menu)
        .tint(Theme.accent)
        .frame(minHeight: 44)
    }

    private func amountField(row: Binding<EditableRow>) -> some View {
        HStack(spacing: 6) {
            Text(transaction.currencyCode)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
            TextField("0.00", text: row.amountText)
                .keyboardType(.decimalPad)
                // Round16：placeholder「0.00」唔係 label，入咗數之後 VoiceOver 唔知係咩欄。
                .accessibilityLabel(AppLanguage.text("呢一項金額", "Amount for this part"))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 90, minHeight: 44)
        }
    }

    private func addRow() {
        // Round133：分拆項數封頂 50——以前無上限，撳住加項
        // 可以開幾百行卡死頁面，儲存仲 insert 幾百筆。
        guard rows.count < 50 else { return }
        rows.append(EditableRow(merchant: transaction.merchant, category: transaction.category, amountText: ""))
    }

    private func fillRemainingIntoLastRow() {
        guard !rows.isEmpty else { return }
        let others = Array(parts.dropLast())
        let remaining = SplitCalculator.remainingMinor(totalMinor: transaction.amountMinor, parts: others)
        guard remaining > 0 else { return }
        rows[rows.count - 1].amountText = SplitCalculator.amountText(
            amountMinor: remaining,
            currencyCode: transaction.currencyCode
        )
    }

    private func save() {
        let finalParts = parts
        guard SplitCalculator.isValid(totalMinor: transaction.amountMinor, parts: finalParts, currencyCode: transaction.currencyCode) else {
            errorText = validationError
            return
        }
        // 原交易有原檔港幣金額（hkdMinor）／回贈就按比例分俾各項，
        // 最大餘數法總和必等於原值、唔出負數份（Round8）。
        let partMinors = finalParts.map(\.amountMinor)
        let hkdShares = transaction.hkdMinor != 0
            && (transaction.hkdMinor > 0) == (transaction.amountMinor > 0)
            ? SplitCalculator.proportionalShares(total: transaction.hkdMinor, partMinors: partMinors, totalMinor: transaction.amountMinor)
            : []
        let cashbackShares = transaction.cashbackMinor > 0
            ? SplitCalculator.proportionalShares(total: transaction.cashbackMinor, partMinors: partMinors, totalMinor: transaction.amountMinor)
            : []

        let splitNote = AppLanguage.text("分拆自 ", "Split from ")
            + transaction.merchant + " "
            + LedgerTransaction.format(amountMinor: transaction.amountMinor, currencyCode: transaction.currencyCode)
        // Round8：分拆出處寫入備註，splitInfo 只保留原 AA 資料——
        // 以前 splitNote 寫入 splitInfo，普通分拆件件都出現喺 AA 分帳紀錄。
        // OvernightD：繼承備註先清系統標記（定期／合併／退款配對），
        // 唔好令拆件俾當訂閱自動產生或者永遠唔配退款。
        let inheritedNote = SplitCalculator.sanitizedInheritedNote(transaction.note)
        let pieceNote = inheritedNote.isEmpty ? splitNote : inheritedNote + "・" + splitNote
        var pieces: [LedgerTransaction] = []
        for (index, part) in finalParts.enumerated() {
            let piece = LedgerTransaction(
                createdAt: transaction.createdAt,
                amountMinor: part.amountMinor,
                currencyCode: transaction.currencyCode,
                direction: transaction.direction,
                merchant: part.merchant,
                category: part.category,
                cardLast4: transaction.cardLast4,
                sender: transaction.sender,
                // Overnight round39：原始訊息／AI 分類建議只俾第一件
                // （同 splitInfo 一致）——以前 rawMessage 一律 nil、
                // aiSuggestedCategoryRaw 冇複製，分拆待確認交易之後
                // 核對唔返原文、AI 建議又唔見晒；每件都複製又會令
                // 同一建議喺 N 筆待確認度重複出現。
                rawMessage: index == 0 ? transaction.rawMessage : nil,
                // OvernightD：第一件繼承原 fingerprint，同一通知再
                // 觸發俾 exact 去重擋住，唔會成筆復活同拆件雙計。
                fingerprint: SplitCalculator.inheritedFingerprint(
                    original: transaction.fingerprint, pieceIndex: index)
                    ?? "split-" + UUID().uuidString,
                needsReview: transaction.needsReview,
                source: transaction.source,
                // Round10：保留原狀態——分拆待確認交易唔可以未確認就入結餘。
                status: transaction.status,
                accountName: transaction.accountName,
                note: pieceNote,
                tags: transaction.tags
            )
            if index == 0 {
                piece.aiSuggestedCategoryRaw = transaction.aiSuggestedCategoryRaw
                // Overnight round39：model 欄收據相（編輯頁／見圖入帳
                // 貼嘅）以前分拆就唔見——下面只搬舊 UserDefaults
                // sidecar。成張收據係成筆消費嘅憑證，跟第一件，
                // 唔好每件複製一份大相。
                // Overnight round52：損壞／超政策上限嘅舊相唔好
                // 原樣傳俾拆件（編輯頁見唔到又刪唔走）。
                piece.receiptPhotoData = ReceiptStore
                    .sanitizedReceiptData(transaction.receiptPhotoData)
            }
            piece.destinationAccount = transaction.destinationAccount
            piece.ledgerName = transaction.ledgerName
            piece.customCategoryName = part.category == transaction.category ? transaction.customCategoryName : ""
            // OvernightD：AA splitInfo 只俾第一件——以前每件複製
            // 一份，AA 分帳紀錄出 N 筆同一份欠款資料。
            piece.splitInfo = index == 0 ? transaction.splitInfo : ""
            if index < hkdShares.count {
                piece.hkdMinor = hkdShares[index]
            }
            if index < cashbackShares.count {
                piece.cashbackMinor = cashbackShares[index]
            }
            modelContext.insert(piece)
            pieces.append(piece)
        }
        // 標籤／收據 sidecar 以 fingerprint 做 key，新件唔繼承就會唔見晒。
        let inheritedTags = TagStore.tags(for: transaction)
        let inheritedReceipt = ReceiptStore.data(for: transaction)
        modelContext.delete(transaction)
        do {
            try modelContext.save()
        } catch {
            // Round8：儲存失敗要 rollback——以前 insert 咗嘅件留低，
            // 用戶再撳確認分拆會再 insert 一套，成功嗰陣金額雙計。
            modelContext.rollback()
            errorText = AppLanguage.text("儲存失敗，請再試一次。", "Save failed — please try again.")
            return
        }
        if !inheritedTags.isEmpty {
            for piece in pieces {
                TagStore.setTags(inheritedTags, for: piece)
            }
        }
        if let inheritedReceipt = ReceiptStore
                .sanitizedReceiptData(inheritedReceipt),
           let firstPiece = pieces.first {
            ReceiptStore.save(inheritedReceipt, for: firstPiece)
        }
        // Overnight round39：第一件冇繼承原 fingerprint（recurring-
        // 自動產生）嗰陣，原指紋嘅標籤／收據 sidecar 要清走——
        // 以前留低做孤兒，定期交易再產生同一指紋嗰陣會無端端
        // 繼承返舊標籤同舊收據相。
        if let firstPiece = pieces.first,
           firstPiece.fingerprint != transaction.fingerprint {
            TagStore.removeTags(for: transaction)
            ReceiptStore.remove(for: transaction)
        }
        onDone?()
        dismiss()
    }
}

// MARK: - 信用卡還款提醒（邏輯）

/// 信用卡還款提醒邏輯：結欠、截數日／還款日推算、提前提醒日數（UserDefaults dict）、
/// 已還週期記錄（UserDefaults），全部唔掂現有 CardRule 結構。
enum CardRepaymentHelper {
    static let defaultRemindDays = 3
    /// Round6（通知）：每張卡最多揀幾多個提前提醒日數。
    /// 封頂亦係防 pending 通知爆 64 個上限（3 週期 × 3 提醒 + 截數）。
    static let maxRemindDaysCount = 3
    private static let remindDaysKey = "cardRepaymentRemindDays"
    /// Round6：多個提醒日數 sidecar（rule.id -> [日數]）。
    /// 舊 key（單值）保留唔刪：舊版 app／舊備份照讀到最早嗰個提醒，
    /// 新版冇 sidecar 嗰陣 fallback 返舊單值，升級唔使遷移。
    static let remindDaysListKey = "cardRepaymentRemindDaysList"
    private static let paidCyclesKey = "cardRepaymentPaidCycles"
    /// Round9：已排過 catch-up 補排嘅通知 identifier。
    /// 以前 plan 每次 refresh（帳目頁 onAppear）都重新產生「1 分鐘後」補排，
    /// 通知送達／俾用戶清走之後再開 app 又再彈，同一週期無限重複。
    static let catchUpNotifiedKey = "cardReminderCatchUpNotified"

    /// Round222 fuzz：reference 非有限（NaN／inf，損壞備份／
    /// 直入）以前截數／還款日推算成個 NaN、結欠 createdAt
    /// <= NaN 全 false 靜靜變零、通知計劃 fire > NaN 全
    /// false；同 BudgetCalculator round214 一把尺壞值跌今日，
    /// 各入口共用。
    private static func saneReference(_ reference: Date) -> Date {
        reference.timeIntervalSinceReferenceDate.isFinite
            ? reference : Date()
    }

    // MARK: 提前提醒日數（rule.id -> 日數）

    static var remindDaysByRuleID: [String: Int] {
        get {
            guard let data = UserDefaults.standard.data(forKey: remindDaysKey),
                  let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else {
                return [:]
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: remindDaysKey)
            }
        }
    }

    /// 最早嗰個提醒（banner 顯示窗口／舊版相容用）。
    static func remindDays(for rule: CardRule) -> Int {
        if let list = remindDaysListByRuleID[rule.id], !list.isEmpty {
            return normalizedRemindDaysList(list).first ?? defaultRemindDays
        }
        return min(max(remindDaysByRuleID[rule.id] ?? defaultRemindDays, 0), 14)
    }

    /// 單值設定（舊 caller）：同時同步 sidecar 做單元素，
    /// 唔好留低舊多值令設定改咗都唔生效。
    static func setRemindDays(_ days: Int, for rule: CardRule) {
        setRemindDaysList([days], for: rule)
    }

    // MARK: 多個提前提醒日數（rule.id -> [日數]，新 sidecar）

    static var remindDaysListByRuleID: [String: [Int]] {
        get {
            guard let data = UserDefaults.standard.data(forKey: remindDaysListKey),
                  let decoded = try? JSONDecoder().decode([String: [Int]].self, from: data) else {
                return [:]
            }
            return decoded
        }
        set {
            // 寫入前消毒：損壞備份／舊數據唔可以塞入超範圍／重複／過多日數。
            var cleaned: [String: [Int]] = [:]
            for (id, days) in newValue where !days.isEmpty {
                cleaned[id] = normalizedRemindDaysList(days)
            }
            if let data = try? JSONEncoder().encode(cleaned) {
                UserDefaults.standard.set(data, forKey: remindDaysListKey)
            }
        }
    }

    /// 夾 0...14、去重、由大至細（最早提醒行先）、封頂 maxRemindDaysCount。
    /// 空清單回 [defaultRemindDays]：每張卡最少有一個提醒，
    /// 唔俾 UI／備份整到完全冇提醒又冇開關講明。
    static func normalizedRemindDaysList(_ days: [Int]) -> [Int] {
        let unique = Set(days.map { min(max($0, 0), 14) })
        let sorted = unique.sorted(by: >)
        if sorted.isEmpty { return [defaultRemindDays] }
        return Array(sorted.prefix(maxRemindDaysCount))
    }

    /// 呢張卡全部提醒日數：有 sidecar 用 sidecar，
    /// 冇就 fallback 舊單值（升級前設定原封不動）。
    static func remindDaysList(for rule: CardRule) -> [Int] {
        if let list = remindDaysListByRuleID[rule.id], !list.isEmpty {
            return normalizedRemindDaysList(list)
        }
        return [remindDays(for: rule)]
    }

    static func setRemindDaysList(_ days: [Int], for rule: CardRule) {
        let normalized = normalizedRemindDaysList(days)
        var listMap = remindDaysListByRuleID
        listMap[rule.id] = normalized
        remindDaysListByRuleID = listMap
        // 舊單值同步做最早提醒：舊版 app／舊格式備份仍然提醒到。
        var legacyMap = remindDaysByRuleID
        legacyMap[rule.id] = normalized.first ?? defaultRemindDays
        remindDaysByRuleID = legacyMap
    }

    // MARK: 已還週期（rule.id|還款日 yyyy-MM-dd）

    static var paidCycleKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: paidCyclesKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: paidCyclesKey) }
    }

    static func paidCycleKey(rule: CardRule, dueDate: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return rule.id + "|" + formatter.string(from: dueDate)
    }

    static func isPaid(rule: CardRule, dueDate: Date, calendar: Calendar = .current) -> Bool {
        paidCycleKeys.contains(paidCycleKey(rule: rule, dueDate: dueDate, calendar: calendar))
    }

    static func markPaid(rule: CardRule, dueDate: Date, calendar: Calendar = .current) {
        var keys = paidCycleKeys
        keys.insert(paidCycleKey(rule: rule, dueDate: dueDate, calendar: calendar))
        // Overnight round17：順手清走一年前嘅已還週期，唔好
        // UserDefaults 無限增長（catch-up／訂閱隱藏 key 早已
        // 有清理，呢度一直漏咗）。以今次還款日做參考，啱啱
        // 標記嗰期永遠保留；相關還款日只睇上月逾期窗口，
        // 一年前嘅 key 已經冇去重用途。
        paidCycleKeys = prunedPaidCycleKeys(keys, reference: dueDate, calendar: calendar)
    }

    /// key 尾段係還款日 yyyy-MM-dd；過咗 400 日嘅清走。
    /// 解析唔到／未來日期保留（寧願唔重彈已還提醒）。
    static func prunedPaidCycleKeys(_ keys: Set<String>, reference: Date, calendar: Calendar = .current) -> Set<String> {
        let cutoff = calendar.date(byAdding: .day, value: -400,
                                   to: calendar.startOfDay(for: reference)) ?? reference
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return keys.filter { key in
            guard let last = key.split(separator: "|").last,
                  let date = formatter.date(from: String(last)) else {
                return true
            }
            return date >= cutoff
        }
    }

    // MARK: Catch-up 補排去重（identifier 集合）

    static var catchUpNotifiedIdentifiers: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: catchUpNotifiedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: catchUpNotifiedKey) }
    }

    static func markCatchUpNotified(identifier: String, reference: Date = Date(), calendar: Calendar = .current) {
        var identifiers = catchUpNotifiedIdentifiers
        identifiers.insert(identifier)
        catchUpNotifiedIdentifiers = prunedCatchUpIdentifiers(identifiers, reference: reference, calendar: calendar)
    }

    /// 總開關關閉嗰陣 refresh 會取消 pending 兼清已送達卡提醒；
    /// 現行週期嘅 catch-up marker 一齊清，重新開啟嗰陣先補排得返，
    /// 唔會俾「排過但俾用戶取消咗」嘅 marker 永久擋住。
    static func catchUpMarkersAfterDisable(markers: Set<String>, currentIdentifiers: Set<String>) -> Set<String> {
        markers.subtracting(currentIdentifiers)
    }

    /// identifier 尾段係 yyyy-MM-dd（還款／截數日）；過咗 40 日嘅 marker
    /// 已經冇去重用途，清走免無限增長。解析唔到嘅保留（寧願唔重彈）。
    static func prunedCatchUpIdentifiers(_ identifiers: Set<String>, reference: Date, calendar: Calendar = .current) -> Set<String> {
        let cutoff = calendar.date(byAdding: .day, value: -40, to: calendar.startOfDay(for: reference)) ?? reference
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return identifiers.filter { identifier in
            // Round6：多提醒 identifier 尾段係 |d<日數>，日期喺中間；
            // 逐段試解析，舊格式（日期喺尾）照認。
            let date = identifier.split(separator: "|")
                .compactMap { formatter.date(from: String($0)) }
                .first
            guard let date = date else { return true }
            return date >= cutoff
        }
    }

    // MARK: 日期推算

    /// 某個月入面指定日子（超出當月日數就夾到月尾，例如 31 號遇上 2 月）。
    static func date(day: Int, inMonthOf reference: Date, calendar: Calendar = .current) -> Date {
        let reference = saneReference(reference)
        let components = calendar.dateComponents([.year, .month], from: reference)
        var first = DateComponents()
        first.year = components.year
        first.month = components.month
        first.day = 1
        let monthStart = calendar.date(from: first) ?? reference
        let daysInMonth = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 28
        var target = DateComponents()
        target.year = components.year
        target.month = components.month
        target.day = min(max(day, 1), daysInMonth)
        return calendar.date(from: target) ?? monthStart
    }

    /// 最近一次截數日（今日或之前）。
    static func statementDate(for rule: CardRule, reference: Date = Date(), calendar: Calendar = .current) -> Date {
        let reference = saneReference(reference)
        let today = calendar.startOfDay(for: reference)
        let candidate = date(day: rule.statementDay, inMonthOf: today, calendar: calendar)
        if candidate <= today { return candidate }
        let previousMonth = calendar.date(byAdding: .month, value: -1, to: today) ?? today
        return date(day: rule.statementDay, inMonthOf: previousMonth, calendar: calendar)
    }

    /// 今期要跟進嘅還款日：未到就係今個月還款日；啱啱過咗（14 日內）又未還，
    /// 就繼續顯示嗰個已逾期還款日；再舊就跳去下個月。
    static func relevantDueDate(for rule: CardRule, reference: Date = Date(), calendar: Calendar = .current) -> Date {
        let reference = saneReference(reference)
        let today = calendar.startOfDay(for: reference)
        let candidate = date(day: rule.dueDay, inMonthOf: today, calendar: calendar)
        // 跨月逾期：上個月還款日過咗 14 日內又未還，唔好因為今個月還款日未到就唔見咗。
        let previousMonth = calendar.date(byAdding: .month, value: -1, to: today) ?? today
        let previousCandidate = date(day: rule.dueDay, inMonthOf: previousMonth, calendar: calendar)
        if previousCandidate < today {
            let previousOverdueDays = calendar.dateComponents([.day], from: previousCandidate, to: today).day ?? 0
            if previousOverdueDays <= 14 && !isPaid(rule: rule, dueDate: previousCandidate, calendar: calendar) {
                return previousCandidate
            }
        }
        if candidate >= today { return candidate }
        let overdueDays = calendar.dateComponents([.day], from: candidate, to: today).day ?? 0
        if overdueDays <= 14 && !isPaid(rule: rule, dueDate: candidate, calendar: calendar) {
            return candidate
        }
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: today) ?? today
        return date(day: rule.dueDay, inMonthOf: nextMonth, calendar: calendar)
    }

    /// 距離還款日幾多日：正數 = 仲有，0 = 今日，負數 = 已逾期。
    static func daysUntilDue(for rule: CardRule, reference: Date = Date(), calendar: Calendar = .current) -> Int {
        let reference = saneReference(reference)
        let today = calendar.startOfDay(for: reference)
        let due = relevantDueDate(for: rule, reference: reference, calendar: calendar)
        return calendar.dateComponents([.day], from: today, to: due).day ?? 0
    }

    // MARK: 結欠

    /// 今期截數日：還款日之前最近一次截數（截數 25／還款 15 會係上月 25）。
    static func statementDateForDueDate(rule: CardRule, dueDate: Date, calendar: Calendar = .current) -> Date {
        let dueDate = saneReference(dueDate)
        let dayBeforeDue = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: dueDate)) ?? dueDate
        return statementDate(for: rule, reference: dayBeforeDue, calendar: calendar)
    }

    /// 今期結欠（仲要還幾多）：上次截數之後至今次截數日（含）嘅
    /// 已確認卡支出＋由卡轉出嘅轉賬（例如信用卡增值八達通——戶口
    /// 結餘嗰邊卡已經扣咗，結欠唔計就少還），減同期入卡嘅退款／收入，
    /// 再減截數之後、參考時間之前已經入卡嘅還款轉賬（部分還款／
    /// 手動還款唔經 banner 都要扣，唔係 banner 照顯示全額，
    /// 撳「已還」會再入多一筆全額轉賬變還多咗）。
    /// 截數後新消費屬於下期，唔計；截數前入卡嘅還款係還上期，
    /// 唔扣今期。結果唔會負數（還多咗／退款多過支出當零結欠）。
    /// 戶口名經正規化比較（"信用卡 "／"Credit Card" 同一張卡）。
    static func balanceMinor(rule: CardRule, transactions: [LedgerTransaction], reference: Date = Date(), calendar: Calendar = .current, ledgerName: String? = nil) -> Int {
        let reference = saneReference(reference)
        let dueDate = relevantDueDate(for: rule, reference: reference, calendar: calendar)
        let statement = statementDateForDueDate(rule: rule, dueDate: dueDate, calendar: calendar)
        let previousStatementMonth = calendar.date(byAdding: .month, value: -1, to: statement) ?? statement
        let previousStatement = date(day: rule.statementDay, inMonthOf: previousStatementMonth, calendar: calendar)
        let startInclusive = calendar.date(byAdding: .day, value: 1, to: previousStatement) ?? previousStatement
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: statement) ?? statement
        let cardName = AccountBalanceCalculator.canonicalAccountName(rule.name)
        // Round8：目標帳本讀一次，唔好逐筆重讀 currentLedger。
        let targetLedger = ledgerName ?? FeatureStore.currentLedger
        // Overnight round10：飽和加減，損壞備份大量封頂金額
        // 唔好令結欠計算 overflow crash（逐筆換算封頂 1e14，
        // 筆數夠多普通 += 照爆）。
        var owed = 0
        for transaction in transactions
        where transaction.status == .confirmed
            && !transaction.isTrashed
            // Logic round2：未來日期交易未發生，唔入現時結欠
            // （截數窗口包到未來嗰陣都一樣；到嗰日先計）。
            && transaction.createdAt <= reference
            // 多帳本隔離：其他帳本同名卡嘅交易唔入今期結欠。
            && FeatureStore.ledgerMatches(transaction.ledgerName, targetLedger) {
            let converted = FeatureStore.convertedMinor(for: transaction)
            // 空來源戶口當現金（同結餘計算一致）。
            let source = AccountBalanceCalculator
                .isBlankAccountName(transaction.accountName)
                ? "現金" : transaction.accountName
            let destinationRaw = transaction.destinationAccount
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let destination = destinationRaw
            let inStatementWindow = transaction.createdAt >= startInclusive
                && transaction.createdAt < endExclusive
            // ContinuousRound8：卡規則名「mox」同交易戶口「Mox」
            // 係同一張卡，exact 相等會漏計結欠／還款。
            if inStatementWindow
                && AccountBalanceCalculator.matchesAccount(source, cardName) {
                switch transaction.direction {
                case .expense:
                    owed = FeatureStore.saturatingAddMinor(owed, converted)
                case .income:
                    // 退款／回贈入卡，扣減今期結欠。
                    owed = FeatureStore.saturatingSubtractMinor(owed, converted)
                case .transfer:
                    // 由卡轉出（增值八達通／提現去銀行）都係要還嘅錢；
                    // 目的地空嘅舊轉賬唔肯定係轉出定還款誤判，唔計。
                    if !AccountBalanceCalculator
                        .isBlankAccountName(destination)
                        && !AccountBalanceCalculator.matchesAccount(destination, cardName) {
                        owed = FeatureStore.saturatingAddMinor(owed, converted)
                    }
                }
            } else if transaction.direction == .transfer
                && AccountBalanceCalculator.matchesAccount(destination, cardName)
                && !AccountBalanceCalculator.matchesAccount(source, cardName)
                && transaction.createdAt >= endExclusive
                && transaction.createdAt <= reference {
                // 截數後已還（部分／全額／手動記錄）扣減剩餘結欠。
                owed = FeatureStore.saturatingSubtractMinor(owed, converted)
            }
        }
        return max(owed, 0)
    }

    /// Round126：還款來源跟 repaymentSourceAccountName
    /// （未隱藏 preset、現金優先、避開張卡本身）——現金
    /// 隱藏咗唔再扣隱藏戶口，卡名係現金都揀到其他來源。
    /// 空卡名冇目的地，照舊唔准經 banner 記錄。
    static func repaymentSourceAccountName(
        ruleName: String,
        hiddenAccounts: [String] = FeatureStore.hiddenAccounts
    ) -> String {
        AccountBalanceCalculator.repaymentSourceAccountName(
            cardName: ruleName, hiddenAccounts: hiddenAccounts)
    }

    static func canRecordRepaymentTransfer(
        ruleName: String,
        hiddenAccounts: [String] = FeatureStore.hiddenAccounts
    ) -> Bool {
        guard !AccountBalanceCalculator
            .isBlankAccountName(ruleName) else { return false }
        let source = repaymentSourceAccountName(
            ruleName: ruleName, hiddenAccounts: hiddenAccounts)
        // P1: every preset source hidden -> fallback is a hidden
        // account; recording would deduct a hidden account and mark
        // paid. Refuse instead (no false paid).
        guard !AccountBalanceCalculator.isHiddenAccount(
            source, hiddenAccounts: hiddenAccounts) else { return false }
        return !AccountBalanceCalculator.matchesAccount(
            source,
            AccountBalanceCalculator.canonicalAccountName(ruleName))
    }

    struct DueItem: Identifiable {
        var rule: CardRule
        var balanceMinor: Int
        var dueDate: Date
        var daysUntil: Int
        var id: String { rule.id }
    }

    /// Banner 顯示條件（純邏輯，可 unit test）：有結欠、未還、進入提前提醒窗口。
    static func dueItems(rules: [CardRule], transactions: [LedgerTransaction], reference: Date = Date(), calendar: Calendar = .current, hiddenAccounts: [String] = FeatureStore.hiddenAccounts) -> [DueItem] {
        // Round126：隱藏咗嘅卡唔出 banner（同戶口頁／
        // 淨資產唔顯示隱藏戶口一致，web 同一把尺）；
        // 恢復顯示之後 banner 即刻返嚟。
        // v4.1.198：重複 rule ID（還原／匯入）以前令
        // banner ForEach 撞 identity、每條重複規則仲要全表
        // 掃一次計結欠——開帳目頁即彈嘅頭號嫌疑。顯示層
        // 按 ID 去重（第一條為準）＋封頂 200 條，數據唔刪。
        var seenRuleIDs: Set<String> = []
        let uniqueRules = rules.filter { seenRuleIDs.insert($0.id).inserted }
        return Array(uniqueRules.prefix(200)).filter {
            !AccountBalanceCalculator.isHiddenAccount(
                $0.name, hiddenAccounts: hiddenAccounts)
        }.compactMap { rule in
            let balance = balanceMinor(rule: rule, transactions: transactions, reference: reference, calendar: calendar)
            guard balance > 0 else { return nil }
            let dueDate = relevantDueDate(for: rule, reference: reference, calendar: calendar)
            guard !isPaid(rule: rule, dueDate: dueDate, calendar: calendar) else { return nil }
            let days = daysUntilDue(for: rule, reference: reference, calendar: calendar)
            guard days <= remindDays(for: rule) else { return nil }
            return DueItem(rule: rule, balanceMinor: balance, dueDate: dueDate, daysUntil: days)
        }
        .sorted { $0.daysUntil < $1.daysUntil }
    }

    struct NotificationPlanItem: Equatable {
        var identifier: String
        var fireDate: Date
        var dueDate: Date
        var isStatement: Bool
        /// Round9：補排（原定 9 點已過、改排 1 分鐘後）。排程方要用
        /// time-interval trigger，唔好將 +60 秒截到分鐘變即刻彈；
        /// 排成功要 markCatchUpNotified，同一週期只補排一次。
        var isCatchUp: Bool = false
        /// 彈嗰陣距離還款日實際日數（補排嗰陣細過 remindDays，
        /// 內文唔可以再寫「仲有 remindDays 日」）。截數提醒係 0。
        var daysBeforeDue: Int = 0
    }

    /// 未來通知計劃：還款提醒喺 due-remindDays 朝早 9 點（可跨月），
    /// 截數提醒喺截數日朝早 9 點；只排未來、跳過已還今期。
    /// 已入窗口但 9 點已過（還款未到期／今日截數）補排一次，
    /// 已補排過（catchUpNotifiedIdentifiers）就唔再排，免每次開 app 重彈；
    /// 已逾期還款／已過截數日唔補排（banner 會顯示，唔追舊通知）。
    /// ignoringCatchUpMarkers 只俾 refresh 計「已送達邊啲仲有效」用：
    /// 已補排但未還／未刪嘅週期保留已送達提醒，已還／已刪／已過期就清。
    static func notificationPlan(rule: CardRule, reference: Date = Date(), calendar: Calendar = .current, cycles: Int = 3, ignoringCatchUpMarkers: Bool = false) -> [NotificationPlanItem] {
        let reference = saneReference(reference)
        let today = calendar.startOfDay(for: reference)
        let catchUpDone: Set<String> = ignoringCatchUpMarkers ? [] : catchUpNotifiedIdentifiers
        var items: [NotificationPlanItem] = []
        let remindList = remindDaysList(for: rule)
        let earliestRemind = remindList.first ?? defaultRemindDays
        var due = relevantDueDate(for: rule, reference: reference, calendar: calendar)
        for _ in 0..<max(cycles, 1) {
            if !isPaid(rule: rule, dueDate: due, calendar: calendar) {
                // Round6：多個提醒日數各排一項。最早嗰個沿用舊 identifier
                // 格式（card-due-<id>|<日期>），升級前 pending／catch-up
                // marker／已送達去重全部照認，唔會升級就重彈；
                // 其餘加 |d<日數> 尾段分開。
                var catchUpCandidate: (identifier: String, days: Int)? = nil
                for days in remindList {
                    let base = "card-due-" + paidCycleKey(rule: rule, dueDate: due, calendar: calendar)
                    let identifier = days == earliestRemind ? base : base + "|d" + String(days)
                    let remindDay = calendar.date(byAdding: .day, value: -days, to: due) ?? due
                    let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: remindDay) ?? remindDay
                    if fire > reference {
                        items.append(NotificationPlanItem(identifier: identifier, fireDate: fire, dueDate: due, isStatement: false, daysBeforeDue: days))
                    } else if due >= today {
                        // 已過嘅提醒唔逐個補排（開 app 一次彈三個重複提醒）：
                        // 只留最近嗰個（日數最小）補排一次。
                        if ignoringCatchUpMarkers {
                            // keep 集合要包晒已過嘅每個提醒 identifier，
                            // 唔好因為揀咗最近嗰個補排就清走之前已送達嗰個。
                            let actualDays = max(calendar.dateComponents([.day], from: today, to: due).day ?? 0, 0)
                            items.append(NotificationPlanItem(identifier: identifier, fireDate: reference.addingTimeInterval(60), dueDate: due, isStatement: false, isCatchUp: true, daysBeforeDue: actualDays))
                        } else if catchUpCandidate == nil || days < (catchUpCandidate?.days ?? Int.max) {
                            catchUpCandidate = (identifier: identifier, days: days)
                        }
                    }
                }
                if let candidate = catchUpCandidate, !catchUpDone.contains(candidate.identifier) {
                    let actualDays = max(calendar.dateComponents([.day], from: today, to: due).day ?? 0, 0)
                    items.append(NotificationPlanItem(identifier: candidate.identifier, fireDate: reference.addingTimeInterval(60), dueDate: due, isStatement: false, isCatchUp: true, daysBeforeDue: actualDays))
                }
            }
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: due) ?? due
            due = date(day: rule.dueDay, inMonthOf: nextMonth, calendar: calendar)
        }
        var statement = statementDate(for: rule, reference: reference, calendar: calendar)
        if statement < today {
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: statement) ?? statement
            statement = date(day: rule.statementDay, inMonthOf: nextMonth, calendar: calendar)
        }
        for _ in 0..<max(cycles, 1) {
            let identifier = "card-statement-" + paidCycleKey(rule: rule, dueDate: statement, calendar: calendar)
            let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: statement) ?? statement
            if fire > reference {
                items.append(NotificationPlanItem(identifier: identifier, fireDate: fire, dueDate: statement, isStatement: true))
            } else if statement == today && !catchUpDone.contains(identifier) {
                // Round9：今日截數但 9 點已過先開 app——以前直接跳下個月，
                // 今期截數提醒永遠唔彈。而家同還款一樣補排一次。
                items.append(NotificationPlanItem(identifier: identifier, fireDate: reference.addingTimeInterval(60), dueDate: statement, isStatement: true, isCatchUp: true))
            }
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: statement) ?? statement
            statement = date(day: rule.statementDay, inMonthOf: nextMonth, calendar: calendar)
        }
        // 同一 identifier 只留最早一項（備份還原可能有重複 id 嘅卡規則，
        // refresh 跨卡再去重一次）。
        var seen = Set<String>()
        return items
            .sorted { $0.fireDate < $1.fireDate }
            .filter { seen.insert($0.identifier).inserted }
    }
}

// MARK: - 信用卡還款提醒（banner + 收埋設定）

/// Slim 一行還款 banner（每張到期卡一行）：卡名・結欠・到期日，右邊「已還」掣。
/// 冇到期卡嗰陣乜都唔顯示（EmptyView），啱放喺帳目頁頂。
struct CardRepaymentBannerView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @Environment(\.modelContext) private var modelContext
    @State private var pendingRule: CardRule? = nil
    @State private var refreshToken = 0
    @State private var errorText: String? = nil

    init() {}

    private var dueItems: [CardRepaymentHelper.DueItem] {
        _ = refreshToken
        return CardRepaymentHelper.dueItems(rules: FeatureStore.cardRules, transactions: transactions)
    }

    private var pendingSourceName: String {
        pendingRule.map {
            DisplayNames.localized(
                CardRepaymentHelper.repaymentSourceAccountName(
                    ruleName: $0.name))
        } ?? ""
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(dueItems) { item in
                bannerRow(item: item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog(
            pendingRule.map { rule in
                AppLanguage.text("標記 \(NotificationHelper.displayCardName(rule.name)) 已還款？", "Mark \(NotificationHelper.displayCardName(rule.name)) as paid?")
            } ?? "",
            isPresented: Binding(
                get: { pendingRule != nil },
                set: { if !$0 { pendingRule = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let rule = pendingRule {
                Button(AppLanguage.text("已還，記錄轉帳", "Paid — record transfer")) {
                    markPaid(rule: rule)
                    pendingRule = nil
                }
            }
            Button(AppLanguage.text("取消", "Cancel"), role: .cancel) {
                pendingRule = nil
            }
        } message: {
            // Round126：講明實際來源戶口（現金隱藏咗會
            // 係第一個未隱藏 preset，唔再寫死現金）。
            Text(AppLanguage.text(
                "會記錄一筆由「\(pendingSourceName)」轉去呢張卡戶口嘅轉帳，金額等於今期結欠。",
                "Records a transfer from \(pendingSourceName) to this card account for the current balance."
            ))
        }
        .alert(AppLanguage.text("儲存唔到", "Couldn't save"), isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button(AppLanguage.text("好", "OK"), role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func bannerRow(item: CardRepaymentHelper.DueItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "creditcard.fill")
                .foregroundStyle(item.daysUntil < 0 ? Theme.expense : Theme.accent)
                .accessibilityHidden(true)
            Text(bannerText(item: item))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(AppLanguage.text("已還", "Paid")) {
                pendingRule = item.rule
            }
            .font(.subheadline.weight(.bold))
            .frame(minWidth: 52, minHeight: 44)
            // Round16：多張卡時「已還」掣要講明邊張卡。
            .accessibilityLabel(AppLanguage.text("標記 \(NotificationHelper.displayCardName(item.rule.name)) 已還款", "Mark \(NotificationHelper.displayCardName(item.rule.name)) as paid"))
            .buttonStyle(.bordered)
            .tint(Theme.accent)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(item.daysUntil < 0 ? Theme.expense.opacity(0.6) : Theme.border, lineWidth: 1)
        }
    }

    private func bannerText(item: CardRepaymentHelper.DueItem) -> String {
        let formatter = DateFormatter()
        if AppLanguage.isEnglish {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MMM d"
        } else {
            formatter.locale = Locale(identifier: "zh_HK")
            formatter.dateFormat = "M月d日"
        }
        let when: String
        if item.daysUntil < 0 {
            when = AppLanguage.text("已逾期 \(-item.daysUntil) 日", "\(-item.daysUntil)d overdue")
        } else if item.daysUntil == 0 {
            when = AppLanguage.text("今日到期", "due today")
        } else {
            when = AppLanguage.text("仲有 \(item.daysUntil) 日", "in \(item.daysUntil)d")
        }
        return NotificationHelper.displayCardName(item.rule.name) + AppLanguage.text("・", " · ")
            + AppLanguage.text("結欠 ", "Balance ")
            + FeatureStore.maskedBalanceText(item.balanceMinor)
            + "・" + formatter.string(from: item.dueDate)
            + AppLanguage.text("到期（", " due (") + when + ")"
    }

    /// 標記已還：記錄一筆「來源戶口 → 卡戶口」轉帳（金額 = 今期結欠，顯示貨幣），
    /// 並記低今期已還，banner 即刻收起。來源係未隱藏
    /// preset（現金優先，見 repaymentSourceAccountName）。
    private func markPaid(rule: CardRule) {
        guard CardRepaymentHelper.canRecordRepaymentTransfer(
            ruleName: rule.name) else {
            errorText = AppLanguage.text(
                "呢張卡冇有效名稱，還款轉賬入唔到卡戶口。請喺設定改返卡名再標記已還。",
                "This card has no valid name, so the repayment cannot reach the card account. Rename the card in Settings, then mark it paid.")
            return
        }
        let balance = CardRepaymentHelper.balanceMinor(rule: rule, transactions: transactions)
        let dueDate = CardRepaymentHelper.relevantDueDate(for: rule)
        // P1 idempotent: a second tap / stale dialog must not record a
        // second transfer or re-mark the cycle.
        guard !CardRepaymentHelper.isPaid(rule: rule, dueDate: dueDate) else { return }
        guard balance > 0 else {
            errorText = AppLanguage.text(
                "呢張卡今期冇結欠，唔使標記已還。",
                "This card has no balance due this cycle, so there is nothing to mark paid.")
            return
        }
        // P1: source must actually cover the owed amount; otherwise do
        // not record a transfer the account cannot fund and do not
        // mark the cycle paid.
        let sourceName = CardRepaymentHelper
            .repaymentSourceAccountName(ruleName: rule.name)
        // v4.1.195：全部 preset 隱藏／撞名嗰陣來源可能跌返
        // 張卡自己——自轉賬還唔到錢，擋走等用戶手動記錄。
        guard !AccountBalanceCalculator.matchesAccount(
            sourceName, rule.name) else {
            errorText = AppLanguage.text(
                "搵唔到卡以外嘅來源戶口，未記錄還款轉賬。請先恢復一個戶口，或者手動記錄還款。",
                "No source account other than the card itself is available, so no repayment transfer was recorded. Restore an account first, or record the repayment manually.")
            return
        }
        let sourceBalance = AccountBalanceCalculator.balanceMinor(
            forAccount: sourceName, transactions: transactions)
        guard sourceBalance >= balance else {
            errorText = AppLanguage.text(
                "來源戶口結餘唔夠還今期結欠，未記錄轉帳，亦未標記已還。請先入錢去來源戶口，或者手動記錄還款。",
                "The source account balance does not cover this cycle's balance, so no transfer was recorded and the cycle was not marked paid. Top up the source account first, or record the repayment manually.")
            return
        }
        let transfer = LedgerTransaction(
            createdAt: Date(),
            amountMinor: balance,
            currencyCode: FeatureStore.displayCurrency,
            direction: .transfer,
            merchant: DisplayNames.localized(rule.name) + AppLanguage.text(" 還款", " repayment"),
            category: .other,
            fingerprint: "card-repayment-" + UUID().uuidString,
            needsReview: false,
            source: .manual,
            status: .confirmed,
            accountName: sourceName,
            note: AppLanguage.text("信用卡還款", "Credit card repayment")
        )
        transfer.destinationAccount = rule.name
        transfer.ledgerName = FeatureStore.currentLedger
        modelContext.insert(transfer)
        // Round6：轉帳 save 成功先標記已還；以前 save 失敗都標記，
        // banner 收埋但冇還款紀錄，結餘仲係欠住。
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            errorText = UserFacingError.message(.save)
            return
        }
        CardRepaymentHelper.markPaid(rule: rule, dueDate: dueDate)
        NotificationHelper.refreshCardReminders()
        refreshToken += 1
    }
}

/// 還款提醒完整元件：上面 slim banner，下面一個掣收埋／展開提醒設定
/// （逐張卡列出截數日、還款日、結欠同提前提醒日數）。
struct CardRepaymentReminderView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var settingsExpanded = false
    @State private var remindDaysMap: [String: [Int]] = [:]

    init() {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardRepaymentBannerView()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    settingsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bell.badge.fill")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .foregroundStyle(Theme.accent)
                    Text(AppLanguage.text("信用卡還款提醒設定", "Card repayment reminder settings"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Image(systemName: settingsExpanded ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(settingsExpanded
                ? AppLanguage.text("已展開", "Expanded")
                : AppLanguage.text("已收埋", "Collapsed"))

            if settingsExpanded {
                settingsList
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            remindDaysMap = Dictionary(
                FeatureStore.cardRules.map { ($0.id, CardRepaymentHelper.remindDaysList(for: $0)) },
                uniquingKeysWith: { first, _ in first })
        }
    }

    @ViewBuilder
    private var settingsList: some View {
        if FeatureStore.cardRules.isEmpty {
            Text(AppLanguage.text(
                "未設定信用卡規則。喺設定加入卡名、截數日同還款日之後，呢度就會顯示結欠同提醒。",
                "No card rules yet. Add a card name, statement day and due day in Settings to see balances and reminders here."
            ))
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 8) {
                ForEach(FeatureStore.cardRules) { rule in
                    ruleRow(rule: rule)
                }
            }
        }
    }

    private func ruleRow(rule: CardRule) -> some View {
        let balance = CardRepaymentHelper.balanceMinor(rule: rule, transactions: transactions)
        let selected = remindDaysMap[rule.id] ?? CardRepaymentHelper.remindDaysList(for: rule)
        // 常用日數 + 用戶現有自訂日數（舊 stepper 揀嘅 5 日之類唔好唔見）。
        let options = Array(Set([7, 3, 1, 0] + selected)).sorted(by: >)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(NotificationHelper.displayCardName(rule.name))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(AppLanguage.text("結欠 ", "Balance ") + FeatureStore.maskedBalanceText(balance))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(AppLanguage.text(
                "截數日：每月 \(rule.statementDay) 號・還款日：每月 \(rule.dueDay) 號",
                "Statement day: \(rule.statementDay) · Due day: \(rule.dueDay)"
            ))
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            // Round6：多個提醒日數（例如 7 日前 + 1 日前 + 當日），
            // 最多揀 3 個、最少保留 1 個。
            Text(AppLanguage.text(
                "提前提醒（可揀最多 \(CardRepaymentHelper.maxRemindDaysCount) 個）",
                "Remind me (pick up to \(CardRepaymentHelper.maxRemindDaysCount))"
            ))
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.self) { days in
                        let isSelected = selected.contains(days)
                        Button {
                            toggleRemindDay(days, rule: rule, selected: selected)
                        } label: {
                            Text(days == 0
                                 ? AppLanguage.text("當日", "Due day")
                                 : AppLanguage.text("\(days) 日前", "\(days)d before"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(isSelected ? Theme.accentFill : Theme.background,
                                            in: Capsule())
                                .overlay {
                                    Capsule().stroke(Theme.border, lineWidth: 1)
                                }
                                .foregroundStyle(Theme.text)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppLanguage.text(
                            "提前 \(days) 日提醒\(NotificationHelper.displayCardName(rule.name))",
                            "Remind \(days) day(s) before \(NotificationHelper.displayCardName(rule.name)) due"))
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        }
    }

    private func toggleRemindDay(_ days: Int, rule: CardRule, selected: [Int]) {
        var updated = selected
        if updated.contains(days) {
            guard updated.count > 1 else { return } // 最少保留一個提醒
            updated.removeAll { $0 == days }
        } else {
            guard updated.count < CardRepaymentHelper.maxRemindDaysCount else { return }
            updated.append(days)
        }
        let normalized = CardRepaymentHelper.normalizedRemindDaysList(updated)
        remindDaysMap[rule.id] = normalized
        CardRepaymentHelper.setRemindDaysList(normalized, for: rule)
        NotificationHelper.refreshCardReminders()
    }
}

// MARK: - 捷徑設定核對頁

/// 捷徑設定核對頁：進度環 x/10。
/// 自動檢查 4 項（捷徑交易／通知授權／Gemini 解鎖／戶口或規則），
/// Round7：核對頁純邏輯。HK$1 測試交易係手動來源、指紋 checklist-test-，
/// 只驗證待確認隊列＋通知，唔可以當捷徑真係擷取過（以前提示文字叫用家
/// 用測試掣，但撳完自動檢查嗰項永遠唔會剔到）。
enum CaptureChecklistLogic {
    static func isChecklistTest(_ transaction: LedgerTransaction) -> Bool {
        transaction.fingerprint.hasPrefix("checklist-test-")
    }

    static func hasShortcutCapture(_ transactions: [LedgerTransaction]) -> Bool {
        transactions.contains {
            $0.source == .shortcut && !$0.isTrashed && !isChecklistTest($0)
        }
    }
}

/// 手動勾選 6 項（UserDefaults 持久化），另有測試交易掣同收埋嘅教學步驟。
struct CaptureChecklistView: View {
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var pinGate = AIPinGate.shared
    @State private var notificationAuthorized: Bool? = nil
    @State private var notificationDenied = false
    @State private var manualChecks: [String: Bool] = CaptureChecklistView.loadManualChecks()
    @State private var tutorialExpanded = false
    @State private var toast: RecordSuccessToast? = nil

    init() {}

    private static let manualChecksKey = "captureChecklistManualChecks"

    private struct ManualItem: Identifiable {
        var id: String
        var title: String
        var detail: String
    }

    private var manualItems: [ManualItem] {
        [
            ManualItem(
                id: "shortcutInstalled",
                title: AppLanguage.text("已安裝自動記帳捷徑", "Auto-logging Shortcut installed"),
                detail: AppLanguage.text("喺「捷徑」app 入面見到 Meowneys 記帳捷徑", "The Meowneys logging Shortcut is in the Shortcuts app")
            ),
            // v4.1.195：同 ShortcutSetupView 對返——觸發係
            // 「通知」同「錢包點卡」兩個自動化，唔係「App
            // 已開啟」；以前核對頁教學叫揀 App 觸發＋已開啟，
            // 跟住做永遠擷取唔到交易。
            ManualItem(
                id: "automationTriggerApps",
                title: AppLanguage.text("通知／錢包自動化觸發已揀好", "Notification / Wallet automation triggers chosen"),
                detail: AppLanguage.text("通知自動化揀銀行／支付 app（AlipayHK、WeChat、PayMe、八達通、Mox、HSBC 等預選名單）；錢包自動化揀「點一下任何卡」或者指定卡。每張卡只揀一個主要觸發，唔好通知同點卡一齊開入兩筆", "Notifications automation: pick your bank/payment apps (pre-selected list includes AlipayHK, WeChat, PayMe, Octopus, Mox, HSBC etc.). Wallet automation: “Tap any card” or a specific card. Pick one primary trigger per card — don't enable both notifications and card tap, or purchases may record twice")
            ),
            ManualItem(
                id: "runImmediately",
                title: AppLanguage.text("已關「執行前確認」／開「立即執行」", "“Confirm Before Run” off / “Run Immediately” on"),
                detail: AppLanguage.text("iOS 27：關「執行前確認」（Confirm Before Run），再喺 ⓘ →「私隱」開「鎖定時允許執行」；iOS 26 或之前：揀「立即執行」，唔好揀「執行前詢問」。自動化唔使每次撳確認先行", "iOS 27: turn off “Confirm Before Run”, then ⓘ → Privacy → turn on “Allow Running When Locked”. iOS 26 or earlier: choose “Run Immediately”, not “Ask Before Running”. The automation runs without asking each time")
            ),
            ManualItem(
                id: "automationFieldsConnected",
                title: AppLanguage.text("自動化欄位已接好", "Automation fields connected"),
                detail: AppLanguage.text("通知自動化：「Body」→「內文」必須接（Title／Subtitle／App 建議接埋），金額／商戶等欄留空。錢包自動化：「金額」必須接，商戶／卡或票證建議接埋，其餘留空", "Notifications automation: “Body” → “Body” is required (Title / Subtitle / App recommended); leave Amount / Merchant etc. blank. Wallet automation: “Amount” is required (Merchant / Card recommended); leave the rest blank")
            ),
            ManualItem(
                id: "realTransactionTested",
                title: AppLanguage.text("已用真交易試過一次", "Tested with a real transaction"),
                detail: AppLanguage.text("碌卡／轉帳之後，待確認隊列出現嗰筆", "After a real payment, it appears in the pending queue")
            ),
            ManualItem(
                id: "backupDone",
                title: AppLanguage.text("已做一次備份", "Backup done once"),
                detail: AppLanguage.text("設定入面匯出備份檔，換機唔怕唔見數", "Exported a backup from Settings")
            ),
        ]
    }

    // MARK: 自動檢查

    private var hasShortcutTransaction: Bool {
        CaptureChecklistLogic.hasShortcutCapture(transactions)
    }

    private var hasAccountsOrRules: Bool {
        !FeatureStore.openingBalances.isEmpty
            || !FeatureStore.cardRules.isEmpty
            || !FeatureStore.learnedMap.isEmpty
    }

    private var autoDoneCount: Int {
        var count = 0
        if hasShortcutTransaction { count += 1 }
        if notificationAuthorized == true && FeatureStore.notificationsEnabled { count += 1 }
        if pinGate.unlocked { count += 1 }
        if hasAccountsOrRules { count += 1 }
        return count
    }

    private var manualDoneCount: Int {
        manualItems.filter { manualChecks[$0.id] == true }.count
    }

    private var doneCount: Int { autoDoneCount + manualDoneCount }
    private var totalCount: Int { 10 }

    private var testTransactions: [LedgerTransaction] {
        transactions.filter { $0.fingerprint.hasPrefix("checklist-test-") }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    autoSection
                    manualSection
                    testSection
                    tutorialSection
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .recordSuccessToast($toast)
        .task {
            pinGate.refresh()
            await refreshNotificationStatus()
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            progressRing
            VStack(alignment: .leading, spacing: 4) {
                Text(AppLanguage.text("捷徑設定核對", "Shortcut setup checklist"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(doneCount == totalCount
                    ? AppLanguage.text("全部搞掂，自動記帳可以放心用。", "All set — auto-logging is ready.")
                    : AppLanguage.text("跟住逐項核對，自動記帳先唔會漏單。", "Check each item so auto-logging never misses a transaction."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(Theme.border, lineWidth: 8)
            Circle()
                .trim(from: 0, to: totalCount > 0 ? Double(doneCount) / Double(totalCount) : 0)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.35), value: doneCount)
            Text("\(doneCount)/\(totalCount)")
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(width: 84, height: 84)
        .accessibilityLabel(AppLanguage.text("完成 \(doneCount) / \(totalCount) 項", "\(doneCount) of \(totalCount) done"))
    }

    // MARK: 自動檢查區

    private var autoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(AppLanguage.text("自動檢查", "Automatic checks"))
            checkRow(
                done: hasShortcutTransaction,
                title: AppLanguage.text("捷徑已成功擷取過交易", "Shortcut has captured a transaction"),
                detail: hasShortcutTransaction
                    ? AppLanguage.text("已有捷徑來源嘅待確認／已確認交易", "A pending/confirmed Shortcut transaction exists")
                    : AppLanguage.text("未見過捷徑來源交易，碌卡／轉帳一次先會剔到呢項（下面測試掣只驗證隊列，唔計捷徑擷取）", "No Shortcut transaction yet — a real payment ticks this; the test button below only verifies the queue")
            )
            checkRow(
                done: notificationAuthorized == true && FeatureStore.notificationsEnabled,
                title: AppLanguage.text("通知已開啟", "Notifications enabled"),
                detail: notificationDetail,
                actionTitle: notificationAuthorized == true ? nil : AppLanguage.text("開啟", "Enable"),
                action: {
                    // Round6：已被拒嗰陣 requestAuthorization 唔會再彈窗，
                    // 直接帶去 iOS 設定；未決定先彈授權窗。
                    if notificationDenied {
                        NotificationHelper.openSystemSettings()
                    } else {
                        NotificationHelper.requestAuthorization()
                        Task {
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                            await refreshNotificationStatus()
                        }
                    }
                }
            )
            checkRow(
                done: pinGate.unlocked,
                title: AppLanguage.text("Gemini 已解鎖", "Gemini unlocked"),
                detail: pinGate.unlocked
                    ? AppLanguage.text("AI 分類同 Gemini 回答可以用", "AI classification and Gemini answers are available")
                    : AppLanguage.text("去「設定 → AI 及私隱」輸入 PIN 解鎖", "Unlock with the PIN in Settings → AI & Privacy")
            )
            checkRow(
                done: hasAccountsOrRules,
                title: AppLanguage.text("已設定戶口／規則", "Accounts / rules set up"),
                detail: AppLanguage.text(
                    "戶口期初結餘 \(FeatureStore.openingBalances.count) 個・信用卡規則 \(FeatureStore.cardRules.count) 張・商戶規則 \(FeatureStore.learnedMap.count) 條",
                    "\(FeatureStore.openingBalances.count) opening balances · \(FeatureStore.cardRules.count) card rules · \(FeatureStore.learnedMap.count) merchant rules"
                )
            )
        }
    }

    private var notificationDetail: String {
        if !FeatureStore.notificationsEnabled {
            return AppLanguage.text("app 入面嘅通知總開關關咗", "The in-app notification switch is off")
        }
        switch notificationAuthorized {
        case .some(true):
            return AppLanguage.text("系統已授權，擷取成功會彈通知", "System permission granted — captures will notify")
        case .some(false):
            return AppLanguage.text("系統未授權，去 iOS 設定開返通知", "Not authorised — enable notifications in iOS Settings")
        case .none:
            return AppLanguage.text("檢查緊通知狀態…", "Checking notification status…")
        }
    }

    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationDenied = settings.authorizationStatus == .denied
        NotificationHelper.lastKnownAuthorizationDenied = notificationDenied
        // Overnight round17：未決定一樣彈唔到，唔好消耗去重 marker。
        NotificationHelper.lastKnownAuthorizationUnavailable =
            !NotificationHelper.canDeliverImmediately(status: settings.authorizationStatus)
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            notificationAuthorized = true
        default:
            notificationAuthorized = false
        }
    }

    // MARK: 手動勾選區

    private var manualSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(AppLanguage.text("手動核對（撳一下勾選）", "Manual checks (tap to tick)"))
            ForEach(manualItems) { item in
                let done = manualChecks[item.id] == true
                Button {
                    manualChecks[item.id] = !done
                    Self.saveManualChecks(manualChecks)
                } label: {
                    checkRowContent(done: done, title: item.title, detail: item.detail)
                }
                .buttonStyle(.plain)
                // Round16：勾選狀態以前淨係靠圖示顏色，VoiceOver 讀唔出做咗未。
                .accessibilityValue(done
                    ? AppLanguage.text("已完成", "Done")
                    : AppLanguage.text("未完成", "Not done"))
                .accessibilityAddTraits(done ? [.isButton, .isSelected] : [.isButton])
            }
        }
    }

    private static func loadManualChecks() -> [String: Bool] {
        guard let data = UserDefaults.standard.data(forKey: manualChecksKey),
              let decoded = try? JSONDecoder().decode([String: Bool].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveManualChecks(_ checks: [String: Bool]) {
        if let data = try? JSONEncoder().encode(checks) {
            UserDefaults.standard.set(data, forKey: manualChecksKey)
        }
    }

    // MARK: 測試交易

    private var testSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(AppLanguage.text("測試交易", "Test transaction"))
            Text(AppLanguage.text(
                "撳掣會加一筆 HK$1「測試交易」入待確認隊列，驗證隊列同通知係咪正常；試完可以喺度或者喺待確認入面刪走。",
                "Adds a HK$1 “Test transaction” to the pending queue to verify the queue and notifications. Delete it here or from Pending afterwards."
            ))
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                insertTestTransaction()
            } label: {
                Label(AppLanguage.text("加入 HK$1 測試交易（待確認）", "Add HK$1 test transaction (pending)"), systemImage: "flask.fill")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)

            if !testTransactions.isEmpty {
                Button(role: .destructive) {
                    deleteTestTransactions()
                } label: {
                    Label(
                        AppLanguage.text("刪除測試交易（\(testTransactions.count) 筆）", "Delete test transactions (\(testTransactions.count))"),
                        systemImage: "trash"
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func insertTestTransaction() {
        let transaction = LedgerTransaction(
            createdAt: Date(),
            amountMinor: 100,
            currencyCode: "HKD",
            direction: .expense,
            merchant: AppLanguage.text("測試交易", "Test transaction"),
            category: .misc,
            fingerprint: "checklist-test-" + UUID().uuidString,
            needsReview: true,
            source: .manual,
            status: .pending,
            accountName: AccountBalanceCalculator.defaultAccountName(),
            note: AppLanguage.text("捷徑核對頁測試交易，可刪除", "Checklist test transaction — safe to delete")
        )
        transaction.ledgerName = FeatureStore.currentLedger
        modelContext.insert(transaction)
        // Round6：儲存失敗唔好出成功 toast。
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            toast = .failure(UserFacingError.message(.save))
            return
        }
        toast = .from(transaction)
        RecordSuccessToast.notify(transaction: transaction)
    }

    private func deleteTestTransactions() {
        for transaction in testTransactions {
            modelContext.delete(transaction)
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            toast = .failure(UserFacingError.message(.save))
            return
        }
        toast = .custom(AppLanguage.text("測試交易已刪除", "Test transactions deleted"))
    }

    // MARK: 教學（收埋）

    private var tutorialSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    tutorialExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "list.number")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .foregroundStyle(Theme.accent)
                    Text(AppLanguage.text("設定教學步驟", "Setup tutorial steps"))
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Spacer(minLength: 4)
                    Image(systemName: tutorialExpanded ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(tutorialExpanded
                ? AppLanguage.text("已展開", "Expanded")
                : AppLanguage.text("已收埋", "Collapsed"))

            if tutorialExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(tutorialSteps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.text)
                                .frame(width: 24, height: 24)
                                .background(Theme.accent.opacity(0.25), in: Circle())
                            Text(step)
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                }
            }
        }
    }

    // v4.1.195：教學步驟同 ShortcutSetupView 一致（通知＋
    // 錢包點卡兩個自動化、「記錄交易」動作、欄位接法）。
    // 以前寫「App 觸發＋已開啟＋執行時通知」，同正確設定
    // 完全唔同，跟住做擷取唔到。
    private var tutorialSteps: [String] {
        [
            AppLanguage.text(
                "喺 Meowneys 設定撳「一鍵設定自動記帳」，撳「加入完整版捷徑（一撳加入）」加入捷徑。",
                "In Meowneys Settings, tap the one-tap auto-logging setup, then “Add the full Shortcut (one tap)”."
            ),
            AppLanguage.text(
                "自動化一（通知）：開「捷徑」app。iOS 27 去「資料庫 → 自動化」撳「＋」（見到「描述捷徑」就撳「編輯」）；iOS 26 或之前去底部「自動化」→ 右上角「＋」。揀「通知」觸發，app 用預選名單（AlipayHK、WeChat、PayMe、八達通、支付寶、銀包、Mox、ZA Bank、HSBC、恒生、BOCHK、渣打、DBS、訊息、拼多多、淘寶），冇裝嘅唔使理；可以加標題／內文包含「付款」或「簽賬」篩走推廣。",
                "Automation 1 (Notifications): open Shortcuts. On iOS 27 go to “Library → Automation” → “+” (tap “Edit” if you see “Describe a Shortcut”); on iOS 26 or earlier use “Automation” at the bottom → “+”. Choose the “Notifications” trigger with the pre-selected apps (AlipayHK, WeChat, PayMe, Octopus, Alipay, Wallet, Mox, ZA Bank, HSBC, Hang Seng, BOCHK, Standard Chartered, DBS, Messages, Pinduoduo, Taobao) — apps you haven't installed can be ignored. Optionally filter title/body containing “付款” or “簽賬” to weed out promos."
            ),
            AppLanguage.text(
                "唔好要佢問先執行：iOS 27 撳觸發步驟右邊箭咀，關「執行前確認」（Confirm Before Run），再撳 ⓘ →「私隱」開「鎖定時允許執行」（Allow Running When Locked）；iOS 26 或之前揀「立即執行」，唔好揀「執行前詢問」。",
                "Don't make it ask first: on iOS 27 tap the arrow beside the trigger step and turn off “Confirm Before Run”, then tap ⓘ → “Privacy” and turn on “Allow Running When Locked”; on iOS 26 or earlier choose “Run Immediately”, not “Ask Before Running”."
            ),
            AppLanguage.text(
                "加動作：搜尋「記錄交易」，加入本 app 嘅「記錄交易」動作（iOS 26 或之前先撳「下一步」→「新增空白捷徑」）。接欄位：「Body」→「內文」必須接；「Title」→「標題」、「Subtitle」→「副標題」、「App」→「App 名稱」建議接埋。「金額／商戶／卡或票證／名稱／日期」留空。完成儲存。",
                "Add the action: search for “Record Transaction” and add this app's action (on iOS 26 or earlier tap “Next” → “New Blank Automation” first). Connect fields: “Body” → “Body” is required; “Title”, “Subtitle” and “App” are recommended. Leave “Amount / Merchant / Card / Name / Date” blank. Save."
            ),
            AppLanguage.text(
                "自動化二（錢包點卡，八達通／Apple Pay）：同樣開新自動化，揀「錢包」→「點一下任何卡」（或者指定卡），一樣關「執行前確認」／揀「立即執行」，加「記錄交易」動作，接「金額」→「數量／金額」（必須）、「商戶」同「卡或票證」建議接埋，其餘欄留空，儲存。每張卡只揀一個主要觸發：用咗點卡就將嗰間銀行 app 由通知名單移除，唔好入兩筆。",
                "Automation 2 (Wallet card tap, Octopus / Apple Pay): create another automation, choose “Wallet” → “Tap any card” (or a specific card), turn off “Confirm Before Run” / choose “Run Immediately” as above, add “Record Transaction”, connect “Amount” (required), “Merchant” and “Card” (recommended), leave the rest blank, and save. Pick one primary trigger per card: if you use card tap, remove that bank's app from the notifications list so purchases don't record twice."
            ),
            AppLanguage.text(
                "真金白銀碌一次卡／轉一次帳，返 Meowneys 睇待確認隊列有冇嗰筆（自動化只處理設定好之後嘅新通知／新交易，舊嘅唔會補入）。確認無誤之後，返嚟呢頁逐項勾選，進度環去到 10/10 就完成。",
                "Make one real payment, then check Meowneys's pending queue for it (automations only handle new notifications/transactions after setup — older ones are not imported). Once it works, tick every item here until the ring reaches 10/10."
            ),
        ]
    }

    // MARK: 共用 row

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checkRow(
        done: Bool,
        title: String,
        detail: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 10) {
            checkRowContent(done: done, title: title, detail: detail, boxed: false)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.bold))
                    .frame(minWidth: 52, minHeight: 44)
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        }
    }

    private func checkRowContent(done: Bool, title: String, detail: String, boxed: Bool = true) -> some View {
        let content = HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .font(.title3)
                .foregroundStyle(done ? Theme.income : Theme.secondaryText)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())

        if boxed {
            return AnyView(
                content
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    }
            )
        }
        return AnyView(content)
    }
}
