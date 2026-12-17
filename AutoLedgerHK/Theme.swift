import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// v4.1.13：撳鍵盤外任何位收鍵盤（好似 Muse app），但唔擋掣。
// 用 UIKit UITapGestureRecognizer 掛喺 key window：
// cancelsTouchesInView=false + simultaneous recognition，
// 撳同時照傳俾按鈕/Picker/TabBar，淨係順手 resign first responder。
// 絕對唔可以用 SwiftUI 全畫面 TapGesture：v4.1.11 實測佢會食晒啲撳。
#if canImport(UIKit)
final class KeyboardDismissHandler: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismissHandler()
    private var keyboardVisible = false
    private weak var installedWindow: UIWindow?

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillShow() { keyboardVisible = true }
    @objc private func keyboardWillHide() { keyboardVisible = false }

    func install(on window: UIWindow) {
        guard installedWindow !== window else { return }
        installedWindow = window
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard keyboardVisible, let window = recognizer.view as? UIWindow else { return }
        // 撳另一個輸入框就唔好 resign，等佢自己接手做 first responder。
        let point = recognizer.location(in: window)
        var hit = window.hitTest(point, with: nil)
        while let view = hit {
            if view is UITextField || view is UITextView { return }
            hit = view.superview
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // 鍵盤冇出嗰陣完全唔參與，零干擾。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        keyboardVisible
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

private struct KeyboardDismissInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            if let window = uiView.window {
                KeyboardDismissHandler.shared.install(on: window)
            }
        }
    }
}
#endif

extension View {
    /// Round13：內容闊度封頂置中（見 Theme.readableMaxWidth）。
    /// 手機／Duo 闊度未到上限，版面同以前一模一樣。
    func readableContentWidth() -> some View {
        self
            .frame(maxWidth: Theme.readableMaxWidth)
            .frame(maxWidth: .infinity)
    }

    func keyboardDismissable() -> some View {
        self
            .background {
                #if canImport(UIKit)
                KeyboardDismissInstaller()
                #endif
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppLanguage.text("完成", "Done")) {
                        #if canImport(UIKit)
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        #endif
                    }
                }
            }
    }
}

// MARK: - Meowneys 主題（v4.1.8：深啡奶油＋暹羅藍眼色，啡藍漸變主卡）
// 色號跟定案設計圖：bg #140E0C / card #201714 / text #F5EFE8 /
// secondary #748695 / accent #0099FF。

enum Theme {
    /// v4.1.16：全 app 統一頁邊距 16pt（Duo 全屏右邊直 tab bar 由系統 safe area 處理，內容唔好再自行加右邊距）。
    static let pageMargin: CGFloat = 16
    /// Round13：iPad／橫向 readable width 上限。Duo 內屏約 669pt、
    /// 所有 iPhone 直向都細過呢個數，完全唔受影響；只有 iPad
    /// （直向 820pt 起、橫向 1024pt 起）先至收窄置中，
    /// 唔好成行文字／卡片拉到成千 pt 闊。
    static let readableMaxWidth: CGFloat = 760
    // Round17 對比審計：色值以 RGB tuple 保存，unit test 可以直接
    // 計 WCAG 對比守衛（見 Round17ContrastTests），唔使靠人眼估。
    // 實測（改前）：白字 on accent #0099FF 得 3.00:1、secondary
    // #748695 on cardLight 得 4.18:1、on hero 得 3.86:1，全部細過
    // WCAG AA 細字 4.5:1。改後：實心掣底用 accentFill（白字
    // 5.23:1、奶油字 4.58:1），accent 本身保留俾深底上面嘅
    // 文字／圖示（on card 5.86:1）同半透明 FAB；secondary 調光
    // 一級（on cardLight 5.13:1、on hero 4.74:1），色相不變。
    typealias RGB = (red: Double, green: Double, blue: Double)

    static let backgroundRGB: RGB = (20.0 / 255.0, 14.0 / 255.0, 12.0 / 255.0)
    static let cardRGB: RGB = (32.0 / 255.0, 23.0 / 255.0, 20.0 / 255.0)
    static let cardLightRGB: RGB = (44.0 / 255.0, 33.0 / 255.0, 24.0 / 255.0)
    static let textRGB: RGB = (245.0 / 255.0, 239.0 / 255.0, 232.0 / 255.0)
    static let accentRGB: RGB = (0.0, 153.0 / 255.0, 1.0)
    /// 實心 accent 底（主掣／揀中 chip／用戶訊息泡）：上面放白字
    /// 或者奶油字都要過 4.5:1，所以比 accent 深一級。
    static let accentFillRGB: RGB = (0.0, 111.0 / 255.0, 190.0 / 255.0)
    /// accent 半透明底上面嘅藍字（accent 本身喺 0.22 tint 上得
    /// 3.88:1）；同 Gemini badge 字色一致。
    static let accentLightRGB: RGB = (102.0 / 255.0, 194.0 / 255.0, 1.0)
    static let secondaryTextRGB: RGB = (130.0 / 255.0, 150.0 / 255.0, 166.0 / 255.0)
    static let expenseRGB: RGB = (0.95, 0.35, 0.35)
    /// A11y Round4：紅字放喺紅色半透明底（垃圾桶／刪除掣、欠款
    /// badge）上面，expense 本身得約 4.0–4.5:1，細字唔過 AA；
    /// 同 accentLight 同理，tint 底上面用光一級嘅紅（on 紅
    /// 0.12 tint / cardLight 5.97:1）。
    static let expenseLightRGB: RGB = (1.0, 138.0 / 255.0, 128.0 / 255.0)
    /// A11y Round4：ChipView tint 濃度。0.18 嗰陣娛樂紫字得
    /// 4.20:1、醫療紅 4.43:1、雜費灰藍 4.39:1（caption 細字
    /// 要 4.5:1）；0.10 全部分類色都過（最差娛樂 4.74:1）。
    static let chipTintOpacity: Double = 0.10
    static let incomeRGB: RGB = (74.0 / 255.0, 222.0 / 255.0, 128.0 / 255.0)
    static let transferRGB: RGB = (0.35, 0.60, 0.98)
    static let heroBrownRGB: RGB = (58.0 / 255.0, 36.0 / 255.0, 23.0 / 255.0)
    static let heroBlueRGB: RGB = (13.0 / 255.0, 43.0 / 255.0, 69.0 / 255.0)
    static let heroCaptionRGB: RGB = (201.0 / 255.0, 184.0 / 255.0, 150.0 / 255.0)

    private static func color(_ rgb: RGB) -> Color {
        Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    static var background: Color { color(backgroundRGB) }
    static var card: Color { color(cardRGB) }
    static var cardLight: Color { color(cardLightRGB) }
    static let border = Color(red: 51.0 / 255.0, green: 38.0 / 255.0, blue: 29.0 / 255.0)
    static var text: Color { color(textRGB) }
    static var accent: Color { color(accentRGB) }
    static var accentFill: Color { color(accentFillRGB) }
    static var accentLight: Color { color(accentLightRGB) }
    /// Gemini badge 邊框：舊 #005C99 on card 得 2.50:1，撳得嘅
    /// 元件邊界最少 3:1，調光到 on card 4.06:1。
    static let badgeStroke = Color(red: 46.0 / 255.0, green: 127.0 / 255.0, blue: 184.0 / 255.0)
    static var expense: Color { color(expenseRGB) }
    static var expenseLight: Color { color(expenseLightRGB) }
    static var income: Color { color(incomeRGB) }
    static var transfer: Color { color(transferRGB) }
    static var secondaryText: Color { color(secondaryTextRGB) }
    static var heroBrown: Color { color(heroBrownRGB) }
    static var heroBlue: Color { color(heroBlueRGB) }
    static var heroCaption: Color { color(heroCaptionRGB) }

    /// WCAG 2.x 對比比值（1...21）。俾 unit test 守衛色板用。
    static func contrastRatio(_ foreground: RGB, on background: RGB) -> Double {
        func luminance(_ rgb: RGB) -> Double {
            func linear(_ component: Double) -> Double {
                component <= 0.03928
                    ? component / 12.92
                    : pow((component + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.red)
                + 0.7152 * linear(rgb.green)
                + 0.0722 * linear(rgb.blue)
        }
        let first = luminance(foreground)
        let second = luminance(background)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// 主卡啡藍漸變（左上深啡 → 中間卡色 → 右下深藍）。
    static var heroGradient: LinearGradient {
        LinearGradient(
            colors: [heroBrown, card, heroBlue],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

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
        case .transport: return accent
        case .supermarket: return Color(red: 0.45, green: 0.85, blue: 0.35)
        case .convenience: return Color(red: 0.30, green: 0.80, blue: 0.55)
        case .shopping: return Color(red: 0.95, green: 0.45, blue: 0.70)
        case .entertainment: return Color(red: 0.65, green: 0.45, blue: 0.98)
        case .medical: return Color(red: 0.95, green: 0.40, blue: 0.40)
        case .home: return Color(red: 0.85, green: 0.70, blue: 0.30)
        case .education: return Color(red: 0.35, green: 0.80, blue: 0.85)
        case .misc: return secondaryText
        case .clothing: return Color(red: 0.90, green: 0.55, blue: 0.85)
        case .subscription: return Color(red: 0.55, green: 0.55, blue: 0.98)
        case .social: return Color(red: 0.98, green: 0.75, blue: 0.35)
        case .beauty: return Color(red: 0.98, green: 0.50, blue: 0.60)
        case .salary: return income
        case .other: return secondaryText
        }
    }
}

// MARK: - 日期 / 金額 helper

enum LedgerFormat {
    static func startOfMonth(_ date: Date) -> Date {
        // Round210 fuzz：NaN／inf 日期（損壞備份／直入）以前
        // components 全 nil、date(from:) 回 nil 再跌返原
        // NaN 日期，month(byAdding:)／統計月份錨點成個 NaN
        // 對唔上任何交易；壞值跌今個月，同 mondayOfWeek
        // round206 一把尺。
        let date = date.timeIntervalSinceReferenceDate.isFinite
            ? date : Date()
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? date
    }

    static func month(byAdding offset: Int, to date: Date) -> Date {
        let base = startOfMonth(date)
        // Overnight round34：極端 offset 令 Calendar 回 nil 跌返
        // 今個月（統計靜靜顯示錯月）；夾 ±1000 年。
        let clamped = max(-12000, min(12000, offset))
        return Calendar.current.date(byAdding: .month, value: clamped, to: base) ?? base
    }

    static func isSameMonth(_ date: Date, as month: Date) -> Bool {
        Calendar.current.isDate(date, equalTo: month, toGranularity: .month)
    }

    /// 兩個月份相差幾多個月，from 早過 to 係正數，例如 2026-10 到 2026-12 回 2。
    static func monthsBetween(_ from: Date, _ to: Date) -> Int {
        // Round210 fuzz：任一邊 NaN／inf 日期以前 components
        // year nil 當 0 年計，maxMonthOffset／自動跳月跟住
        // 去到飽和上限 ±12000（導航卡喺 1000 年外）；壞日期
        // 當冇得跳，回 0（同 web _anchorDateKey 壞月份唔做
        // 錨點一把尺）。
        guard from.timeIntervalSinceReferenceDate.isFinite,
              to.timeIntervalSinceReferenceDate.isFinite else {
            return 0
        }
        let calendar = Calendar.current
        let fromComponents = calendar.dateComponents([.year, .month], from: from)
        let toComponents = calendar.dateComponents([.year, .month], from: to)
        let yearDiff = (toComponents.year ?? 0) - (fromComponents.year ?? 0)
        let monthDiff = (toComponents.month ?? 0) - (fromComponents.month ?? 0)
        // Overnight round61 fuzz3：極端日期（損壞數據年份
        // 幾億年）以前回幾百萬個月，monthOffset 跟住去到
        // 負幾百萬、month(byAdding:) 再夾 ±12000，顯示月份
        // 同跳月目標完全對唔上；年份再大 yearDiff * 12 仲
        // 會溢出 crash。飽和到同 month(byAdding:) 一致嘅
        // ±12000 個月（±1000 年）。
        let clampedYearDiff = max(-1000, min(1000, yearDiff))
        return max(-12000, min(12000, clampedYearDiff * 12 + monthDiff))
    }

    /// v4.1.5：跟語言切換。英文時顯示 December 2026，中文時顯示 12月 2026。
    static func monthTitle(_ month: Date) -> String {
        // Round8：formatter 快取（逐格新建好貴），輸出不變。
        AppLanguage.isEnglish
            ? FormatterCache.dateText(month, localeID: "en_US", pattern: "MMMM yyyy")
            : FormatterCache.dateText(month, localeID: "zh_HK", pattern: "M月 yyyy")
    }

    static func monthKey(_ month: Date) -> String {
        FormatterCache.dateText(month, localeID: "en_US_POSIX", pattern: "yyyy-MM")
    }

    /// v4.1.5：跟語言切換。英文時顯示 Dec，中文時顯示 12月。
    static func shortMonthTitle(_ month: Date) -> String {
        AppLanguage.isEnglish
            ? FormatterCache.dateText(month, localeID: "en_US", pattern: "MMM")
            : FormatterCache.dateText(month, localeID: "zh_HK", pattern: "M月")
    }

    /// v4.1.5：跟語言切換。英文時顯示 Friday，中文時顯示 星期五。
    static func dayTitle(_ date: Date) -> String {
        FormatterCache.dateText(
            date,
            localeID: AppLanguage.isEnglish ? "en_US" : "zh_HK",
            pattern: "EEEE")
    }

    /// v4.1.5：跟語言切換。英文時顯示 Dec 11, 2026 07:44。
    /// v4.1.7：跟「一般」設定——日期格式（預設／2026/12/11／11/12/2026）同顯示帳目時間開關。
    static func dateTimeText(_ date: Date) -> String {
        let choice = DateDisplayPolicy.format(
            dateFormat: FeatureStore.dateFormat,
            isEnglish: AppLanguage.isEnglish,
            showTime: FeatureStore.showTransactionTime)
        return FormatterCache.dateText(
            date, localeID: choice.localeID, pattern: choice.pattern)
    }

    /// Round7：全日期（唔包時間）顯示都跟「日期格式」設定。
    /// 以前多處自己砌 formatter 硬寫跟語言格式，揀咗
    /// 2026/12/11 嗰啲位照舊出「2026年12月11日」。
    static func dateText(_ date: Date) -> String {
        let choice = DateDisplayPolicy.format(
            dateFormat: FeatureStore.dateFormat,
            isEnglish: AppLanguage.isEnglish,
            showTime: false)
        return FormatterCache.dateText(
            date, localeID: choice.localeID, pattern: choice.pattern)
    }

    static func timeText(_ date: Date) -> String {
        FormatterCache.dateText(date, localeID: "zh_HK", pattern: "HH:mm")
    }

    /// 港幣金額（minor units）簡短顯示，例如 $1,234.50
    static func hkd(_ amountMinor: Int) -> String {
        let number = NSNumber(value: Double(amountMinor) / 100.0)
        let text = FormatterCache.decimalText(number, fractionDigits: 2)
            ?? "\(amountMinor)"
        return "$" + text
    }

    /// Round8 資料完整性：Int.min 取負會 overflow crash（損壞
    /// 備份／還原嘅極端總額行到顯示層）。幅度封頂 Int.max，
    /// 差 1 minor 只喺天文數字先出現，唔好 crash。
    static func magnitudeMinor(_ amountMinor: Int) -> Int {
        amountMinor == Int.min ? Int.max : abs(amountMinor)
    }

    static func signedHKD(_ amountMinor: Int) -> String {
        if amountMinor < 0 {
            return "-" + hkd(magnitudeMinor(amountMinor))
        }
        return hkd(amountMinor)
    }

    /// v4.1.3：顯示貨幣金額（minor units 已經係顯示貨幣，見 FeatureStore.convertedMinor）。
    /// 例如顯示貨幣 USD 就係「USD 1,234.50」，HKD 就係「HKD 1,234.50」。
    static func display(_ amountMinor: Int) -> String {
        let code = FeatureStore.displayCurrency
        if amountMinor < 0 {
            return "-" + LedgerTransaction.format(
                amountMinor: magnitudeMinor(amountMinor), currencyCode: code)
        }
        return LedgerTransaction.format(amountMinor: amountMinor, currencyCode: code)
    }

    static func signedDisplay(_ amountMinor: Int) -> String {
        display(amountMinor)
    }
}

// MARK: - 統計 helper（只計已確認交易；v4.1.3：金額一律換算做顯示貨幣先加總，唔再只計 HKD）

enum LedgerStats {
    /// 多帳本隔離：只留指定帳本嘅交易（統計／預測／預算共用同一規則）。
    /// ContinuousRound8：按帳本身份比對——大小寫／全形／空白變體
    /// （備份合併、舊數據）係同一帳本，exact 相等會令嗰啲交易
    /// 喺統計／預算通知入面消失，但帳目頁又睇得到，兩邊對唔上。
    static func inLedger(_ transactions: [LedgerTransaction], ledgerName: String) -> [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, ledgerName) }
    }

    static func confirmed(_ transactions: [LedgerTransaction], in month: Date) -> [LedgerTransaction] {
        transactions.filter { transaction in
            // 垃圾桶交易唔計統計：有 caller 直接 fetch 全部（例如預算提醒），
            // 唔可以靠 caller 預先過濾。
            transaction.status == .confirmed
                && !transaction.isTrashed
                && LedgerFormat.isSameMonth(transaction.createdAt, as: month)
        }
    }

    /// Overnight round78 fuzz6：Double 累計總額。飽和 Int
    /// 逐筆加係次序依賴——100,000 筆封頂額（1e14）加一筆
    /// 同額退款，退款排尾總額少咗成筆 cap、排頭就飽和
    /// Int.max，fetch 次序（日期倒序）一變統計數字就跳。
    /// Double 逐筆加唔受次序影響（同 round67 每日平均
    /// 同一把尺），顯示先 saturatingInt 夾返。
    static func doubleTotal(
        _ transactions: [LedgerTransaction],
        direction: TransactionDirection
    ) -> Double {
        var sum = 0.0
        // Round 8：同 confirmed() 一致，待確認唔計——唔可以靠
        // caller 預先過濾，有 caller 直接傳成個 fetch 結果
        // 入嚟嗰陣，pending 會被當已確認加總。
        for transaction in transactions
        where transaction.direction == direction
            && transaction.status == .confirmed
            && !transaction.isTrashed {
            sum += Double(FeatureStore.convertedMinor(for: transaction))
            // Round146 fuzz：唔好逐筆夾 Int.max 量級——夾完
            // 之後先嚟同額退款，總額俾拉低成筆 cap，退款排
            // 頭排尾結果唔同（round142 夾有限防 inf，但逐筆
            // 夾本身就係次序依賴）。每筆換算封頂 1e14，交易
            // 筆數去唔到令 Double 溢出 inf 嘅量級；顯示經
            // saturatingInt 飽和，佔比跟真額比例。
        }
        return sum
    }

    static func total(_ transactions: [LedgerTransaction], direction: TransactionDirection) -> Int {
        FeatureStore.saturatingInt(
            fromDouble: doubleTotal(transactions, direction: direction))
    }

    struct CategoryTotal: Identifiable {
        var category: ExpenseCategory
        var total: Int
        /// Round78 fuzz6：未飽和 Double 總額（佔比／排序／
        /// 段高用）。total 飽和咗之後兩類真額差一倍都同
        /// Int.max，佔比出 50/50、名次跟分類名唔跟金額。
        var doubleTotal: Double? = nil
        var id: ExpenseCategory { category }
        var effectiveDoubleTotal: Double {
            doubleTotal ?? Double(total)
        }
    }

    /// 分類身份解析（round58 fuzz4）：categoryRaw 變體寫法
    /// （簡體「餐饮」／padded／零寬／英文「Dining」／「Salary」）
    /// 以前經 transaction.category exact 比對全部跌「其他」，
    /// 但分類預算嗰邊認得變體——預算卡已花計 0、「其他」又脹咗，
    /// 統計同預算對唔上。統計歸屬同 CategoryBudgetStore 同一把尺
    /// （連薪金，收入統計要用）。未知／實質空白照舊「其他」。
    static func resolvedCategory(raw: String) -> ExpenseCategory {
        categoryIdentityMatch(raw: raw) ?? .other
    }

    /// Overnight round69 fuzz5：身份認到先回分類，未知回
    /// nil——匯入／備份正規化要用嚟分「變體寫法嘅內置
    /// 分類」同「未知／自訂名」，未知唔可以靜靜雞改做
    /// 「其他」食咗個名（overwrite 還原保留現值語意）。
    /// Round91 fuzz7：分類身份 key 再收合內部連續空白、
    /// 剝首尾標點／符號——「home  &  utilities」／
    /// 「Dining.」／「（餐飲）」／「餐飲🍜」（其他 app
    /// 匯出／手改備份）以前 identityKey 原樣保留，統計
    /// 跌「其他」、分類預算嗰邊又認唔到，兩邊對唔上。
    /// 只用喺分類身份，唔郁 LedgerSearch 全域身份
    /// （帳本／商戶名標點可能係身份一部分）。
    static func categoryIdentityKey(_ raw: String) -> String {
        let collapsed = LedgerSearch.identityKey(raw)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        // trimmingCharacters 剝唔走 emoji（grapheme 判定），
        // 逐 scalar 剝首尾標點／符號／空白。
        let trimSet = CharacterSet.punctuationCharacters
            .union(.symbols).union(.whitespacesAndNewlines)
        var scalars = Array(collapsed.unicodeScalars)
        while let first = scalars.first, trimSet.contains(first) {
            scalars.removeFirst()
        }
        while let last = scalars.last, trimSet.contains(last) {
            scalars.removeLast()
        }
        return String(String.UnicodeScalarView(scalars))
    }

    static func categoryIdentityMatch(
        raw: String
    ) -> ExpenseCategory? {
        if let exact = ExpenseCategory(rawValue: raw) { return exact }
        let key = categoryIdentityKey(raw)
        guard !key.isEmpty else { return nil }
        return categoryIdentityMap[key]
    }

    private static let categoryIdentityMap: [String: ExpenseCategory] = {
        var map: [String: ExpenseCategory] = [:]
        for category in ExpenseCategory.allCases {
            map[LedgerSearch.identityKey(category.rawValue)] = category
        }
        // Round91 fuzz7：別名跟 CSV autoMap／AI 分類建議／
        // LocalAI 關鍵字同一把尺——「飲食」CSV 一早自動對
        // 餐飲，但備份原樣帶入嗰陣統計跌「其他」；
        // transportation／utilities AI 建議認得、統計唔認；
        // 工資／月薪等薪金同義詞 CSV 自動對薪金、統計唔認，
        // 收入分類拆兩邊。家居／health 呢類含糊名唔加
        // （CSV 要問用戶，唔估）。
        let aliases: [String: ExpenseCategory] = [
            "dining": .dining, "food": .dining,
            "food & drink": .dining, "food and drink": .dining,
            "飲食": .dining, "外食": .dining, "餐費": .dining,
            "transport": .transport,
            "transportation": .transport, "交通費": .transport,
            "supermarket": .supermarket,
            "groceries": .supermarket, "grocery": .supermarket,
            "convenience": .convenience, "shopping": .shopping,
            "entertainment": .entertainment, "medical": .medical,
            "healthcare": .medical, "醫療保健": .medical,
            "home & utilities": .home, "home&utilities": .home,
            "home and utilities": .home, "home": .home,
            "utilities": .home, "utility": .home,
            "水電煤": .home, "家居水電費": .home,
            "education": .education, "教育學習": .education,
            "miscellaneous": .misc,
            "misc": .misc, "雜項": .misc,
            "clothing": .clothing, "clothes": .clothing,
            "服裝": .clothing,
            "subscriptions": .subscription,
            "subscription": .subscription, "訂閱服務": .subscription,
            "social": .social, "社交應酬": .social,
            "beauty": .beauty, "美容護膚": .beauty,
            "salary": .salary, "payroll": .salary,
            "工資": .salary, "月薪": .salary, "薪酬": .salary,
            "花紅": .salary, "雙糧": .salary, "獎金": .salary,
            "佣金": .salary, "薪金收入": .salary,
            // Overnight round115 fuzz2：AI 分類建議
            // round107 認得嘅中文同義詞（超級市場／
            // 便利商店／醫藥／學費／化妝／月費）統計
            // 身份唔認，備份帶入嗰陣跌「其他」、分類
            // 預算嗰邊又認唔到，兩邊對唔上。
            "超級市場": .supermarket,
            "便利商店": .convenience,
            "醫藥": .medical, "醫療費": .medical,
            "學費": .education,
            "化妝": .beauty, "化妝品": .beauty,
            "月費": .subscription,
            "應酬": .social, "娛樂費": .entertainment,
            // Overnight round119 fuzz3：其他記帳 app 匯出
            // 常用分類名（水電費／交通出行／娛樂休閒／
            // 醫療健康／日用品）CSV 建議一早認得，統計
            // 身份唔認，備份帶入跌「其他」、預算認唔到。
            "水電費": .home, "煤氣費": .home,
            "管理費": .home, "交通出行": .transport,
            "出行": .transport,
            "娛樂休閒": .entertainment,
            "休閒娛樂": .entertainment,
            "醫療健康": .medical,
            "日用品": .supermarket, "雜貨": .supermarket,
            "食物": .dining, "購物消費": .shopping,
            "教育培訓": .education, "培訓": .education,
            "美容美髮": .beauty, "社交聚會": .social,
            "other": .other, "其他支出": .other
        ]
        for (alias, category) in aliases { map[alias] = category }
        return map
    }()

    static func categoryTotals(_ transactions: [LedgerTransaction], direction: TransactionDirection) -> [CategoryTotal] {
        // Round78 fuzz6：Double 累計（理由見 doubleTotal）——
        // 飽和逐筆加次序依賴，退款排邊度總額就唔同。
        var totals: [ExpenseCategory: Double] = [:]
        // Round136 效能：categoryRaw 重複率極高，resolvedCategory
        // 變體寫法要 folding——按原字串 cache，50k 筆唔好逐筆
        // folding 同一個分類名。結果同逐筆解析完全一致。
        var categoryCache: [String: ExpenseCategory] = [:]
        // Round 8：同 total() 一致，待確認唔入分類總額。
        for transaction in transactions
        where transaction.direction == direction
            && transaction.status == .confirmed
            && !transaction.isTrashed {
            let category: ExpenseCategory
            if let cached = categoryCache[transaction.categoryRaw] {
                category = cached
            } else {
                category = resolvedCategory(raw: transaction.categoryRaw)
                categoryCache[transaction.categoryRaw] = category
            }
            totals[category, default: 0] +=
                Double(FeatureStore.convertedMinor(for: transaction))
            // Round146 fuzz：同 doubleTotal 一把尺唔逐筆夾
            // （理由見 doubleTotal）——分類總額同 grand 夾法
            // 唔一致嗰陣佔比仲會跌入 fallback 逐行夾。
        }
        var result: [CategoryTotal] = []
        // Round64：總額啱啱好 0（零金額／支出退款相抵）唔出分類行，
        // 唔係統計頁多一行 0% 佔位、圖例多個冇數嘅分類。
        for (category, doubleTotal) in totals where doubleTotal != 0 {
            result.append(CategoryTotal(
                category: category,
                total: FeatureStore.saturatingInt(fromDouble: doubleTotal),
                doubleTotal: doubleTotal))
        }
        // 同額按分類名排，排行結果穩定，唔受 Dictionary 次序影響（Round 5）。
        // Round78：按未飽和 Double 排——兩類都飽和 Int.max
        // 嗰陣以前跟分類名排，真額大嗰類可能排第二。
        result.sort {
            if $0.effectiveDoubleTotal != $1.effectiveDoubleTotal {
                return $0.effectiveDoubleTotal > $1.effectiveDoubleTotal
            }
            return $0.category.rawValue < $1.category.rawValue
        }
        return result
    }

    /// Round78 fuzz6：Double 版佔比（最大餘數法）。Int 版
    /// 入參本身已飽和嗰陣（兩類各 >Int.max）比例救唔返；
    /// 分類總額而家帶 doubleTotal，佔比跟真額計。
    static func categorySharePercents(
        doubleTotals: [Double], grandDoubleTotal: Double
    ) -> [Int] {
        // Round202 fuzz：±inf 分類並存以前正 inf 食晒
        // 100%（[inf,-inf,300,300] 出 [100,0,0,0]），同
        // Trend／Forecast round198 一把尺成對相抵、有限
        // 分類照計、淨低單邊 inf 照平分（同 web 一把尺）。
        var doubleTotals = doubleTotals
        var grandDoubleTotal = grandDoubleTotal
        let positiveInf = doubleTotals.filter {
            $0 == .infinity
        }.count
        let negativeInf = doubleTotals.filter {
            $0 == -.infinity
        }.count
        if positiveInf > 0, negativeInf > 0 {
            var pairsPositive = min(positiveInf, negativeInf)
            var pairsNegative = pairsPositive
            doubleTotals = doubleTotals.map { value in
                if value == .infinity, pairsPositive > 0 {
                    pairsPositive -= 1
                    return 0
                }
                if value == -.infinity, pairsNegative > 0 {
                    pairsNegative -= 1
                    return 0
                }
                return value
            }
            grandDoubleTotal = doubleTotals.reduce(0.0, +)
        }
        guard grandDoubleTotal > 0, !doubleTotals.isEmpty else {
            return doubleTotals.map { _ in 0 }
        }
        // Round150 fuzz：grand=inf（分類總額加總溢出）以前
        // 成排回 0%，統計分類行全部 0% 同總額對唔上。正 inf
        // 分類平分 100、其餘 0；有限值溢出按比例縮放再計
        // （同 web categorySharePercents 一把尺）。
        if !grandDoubleTotal.isFinite
            || doubleTotals.contains(where: { !$0.isFinite }) {
            let infCount = doubleTotals.filter {
                $0 == .infinity
            }.count
            if infCount > 0 {
                var remaining = 100 - (100 / infCount) * infCount
                return doubleTotals.map { value in
                    guard value == .infinity else { return 0 }
                    let extra = remaining > 0 ? 1 : 0
                    remaining -= extra
                    return 100 / infCount + extra
                }
            }
            let scale = doubleTotals
                .filter { $0.isFinite }
                .map { abs($0) }.max() ?? 0
            guard scale > 0 else {
                return doubleTotals.map { _ in 0 }
            }
            let scaled = doubleTotals.map {
                $0.isFinite ? $0 / scale : 0
            }
            return categorySharePercents(
                doubleTotals: scaled,
                grandDoubleTotal: scaled.reduce(0.0, +))
        }
        let sum = doubleTotals.reduce(0.0, +)
        // 總和同 grand 對唔上（有負數分類相抵／caller 傳錯）
        // 跌返逐行夾 0...100，唔扮加得埋 100（同 Int 版一致）。
        // v4.1.157 area C：容差只可以相對——以前絕對容差
        // 1.0，細總額（[1] 對 grand 2）差一倍都當對得上，
        // 最大餘數法補唔足出 51%（真佔比 50%）；分類總額
        // 係整數 minor 嘅 Double，總和同 grand 只差浮點
        // 次序誤差，相對 1e-9 綽綽有餘。
        guard doubleTotals.allSatisfy({ $0 >= 0 && $0.isFinite }),
              abs(sum - grandDoubleTotal)
                <= max(abs(grandDoubleTotal) * 1e-9, 1e-9) else {
            // Round142 fuzz：NaN 分類總額以前 min/max 夾唔走
            // NaN，Int(NaN) 直接 crash 統計頁；非有限當 0
            // （inf 就夾做 100%，同飽和總額一把尺）。
            return doubleTotals.map {
                guard !$0.isNaN else { return 0 }
                return Int((min(max($0 / grandDoubleTotal, 0), 1)
                    * 100).rounded())
            }
        }
        return largestRemainderPercents(
            exact: doubleTotals.map { $0 / grandDoubleTotal * 100 },
            doubleTotals: doubleTotals)
    }

    /// Overnight round22：分類佔比整數百分比（最大餘數法）。
    /// 以前逐行獨立四捨五入，三個各佔 1/3 嘅分類出 33+33+33
    /// =99%、其他組合出 101%，同總額對唔上（fuzz 20,000 組
    /// 約 35% 加唔到 100）。全部非負兼總和等於 grandTotal
    /// 嗰陣保證加埋 100；有負數分類（退款相抵）就跌返逐行
    /// 夾 0...100，唔扮加得埋。餘數同分嗰陣大額行先、
    /// 再按原次序，結果穩定。
    static func categorySharePercents(
        totals: [Int], grandTotal: Int
    ) -> [Int] {
        guard grandTotal > 0, !totals.isEmpty else {
            return totals.map { _ in 0 }
        }
        // Overnight round34 fuzz：totals 兩個 Int.max 嗰陣飽和
        // sum == grandTotal（Int.max）成立，逐行 exact=100%，
        // 加埋 200%。用 checked add 偵測溢出；溢出嗰陣以
        // totals 本身 Double 比例計（50/50），唔用飽和總額做分母。
        var sum = 0
        var sumOverflow = false
        for value in totals {
            let next = sum.addingReportingOverflow(value)
            sum = next.partialValue
            if next.overflow { sumOverflow = true }
        }
        if sumOverflow, totals.allSatisfy({ $0 >= 0 }) {
            let doubleSum = totals.reduce(0.0) { $0 + Double($1) }
            guard doubleSum > 0 else { return totals.map { _ in 0 } }
            return largestRemainderPercents(
                exact: totals.map { Double($0) / doubleSum * 100 },
                totals: totals)
        }
        guard sum == grandTotal, totals.allSatisfy({ $0 >= 0 }) else {
            return totals.map {
                Int((min(max(Double($0) / Double(grandTotal), 0), 1)
                    * 100).rounded())
            }
        }
        return largestRemainderPercents(
            exact: totals.map { Double($0) / Double(grandTotal) * 100 },
            totals: totals)
    }

    private static func largestRemainderPercents(
        exact: [Double], totals: [Int]
    ) -> [Int] {
        largestRemainderPercents(
            exact: exact, doubleTotals: totals.map { Double($0) })
    }

    private static func largestRemainderPercents(
        exact: [Double], doubleTotals: [Double]
    ) -> [Int] {
        var percents = exact.map { Int($0) }
        var remaining = 100 - percents.reduce(0, +)
        let order = doubleTotals.indices.sorted {
            let leftRemainder = exact[$0] - Double(percents[$0])
            let rightRemainder = exact[$1] - Double(percents[$1])
            if leftRemainder != rightRemainder {
                return leftRemainder > rightRemainder
            }
            if doubleTotals[$0] != doubleTotals[$1] {
                return doubleTotals[$0] > doubleTotals[$1]
            }
            return $0 < $1
        }
        for index in order where remaining > 0 {
            percents[index] += 1
            remaining -= 1
        }
        return percents
    }

    /// Round 8：統計快取簽名（FNV-1a，確定性，唔受 fetch 次序影響）。
    /// 舊快取 key 只睇交易筆數＋金額總和：改分類／商戶／日期／方向／狀態
    /// 但金額不變嗰陣，統計頁會繼續顯示舊快取。呢度涵蓋所有影響統計嘅欄位，
    /// 連匯率表一齊計（匯率更新後外幣總額要重計）。
    static func signature(
        transactions: [LedgerTransaction],
        exchangeRates: [String: Double] = FeatureStore.exchangeRates
    ) -> String {
        // Round14：以前起 5000 條字串、排序、join 做一條大字串再
        // FNV——而 signature 係統計頁每次 body 求值都要計嚟查快取，
        // 快取未命中之前已經先貴一輪。改做逐筆 FNV 後用可交換嘅
        // xor＋加總合併（同舊版一樣唔受 fetch 次序影響、涵蓋同一組
        // 欄位），唔排序、唔起大字串。簽名值本身同舊版唔同，但佢
        // 只係快取 key，唔係持久化數據。
        func fnv(_ fields: [String]) -> UInt64 {
            var hash: UInt64 = 0xcbf29ce484222325
            for field in fields {
                // Overnight round67 fuzz5：欄位長度前綴。以前只加
                // "|" 分隔，欄位本身有 "|" 嗰陣「商戶 x|y＋分類 z」
                // 同「商戶 x＋分類 y|z」byte 串完全一樣，改咗分類
                // 統計快取照舊唔失效。長度入 hash 先分得開邊界。
                var length = UInt64(field.utf8.count)
                for _ in 0..<8 {
                    hash ^= length & 0xff
                    hash = hash &* 0x100000001b3
                    length >>= 8
                }
                for byte in field.utf8 {
                    hash ^= UInt64(byte)
                    hash = hash &* 0x100000001b3
                }
            }
            return hash
        }
        var xorSum: UInt64 = 0
        var total: UInt64 = 0
        for transaction in transactions {
            let hash = fnv([
                "\(transaction.createdAt.timeIntervalSince1970)",
                "\(transaction.amountMinor)",
                "\(transaction.hkdMinor)",
                transaction.currencyCode,
                transaction.directionRaw,
                transaction.statusRaw,
                transaction.merchant,
                transaction.categoryRaw,
                transaction.customCategoryName,
                transaction.ledgerName,
                transaction.accountName,
                transaction.destinationAccount,
                transaction.isTrashed ? "1" : "0",
                // Round137：trashedAt 入簽名。訂閱雷達 detect
                // 同時睇 isTrashed 同 trashedAt（任何一個標咗
                // 都唔計證據）——還原／匯入帶嚟 isTrashed=false
                // 但 trashedAt 有值嗰陣，舊簽名唔變，雷達
                // memoize 會繼續出已入垃圾桶嘅候選。bitPattern
                // 分得開 nil／epoch 0／NaN，唔靠字串格式。
                transaction.trashedAt.map {
                    "trashed:\($0.timeIntervalSince1970.bitPattern)"
                } ?? "trashed:nil"
            ])
            xorSum ^= hash
            total = total &+ hash
        }
        for code in exchangeRates.keys.sorted() {
            let hash = fnv(["rate", code, "\(exchangeRates[code] ?? 0)"])
            xorSum ^= hash
            total = total &+ hash
        }
        // 筆數入簽名：兩筆完全相同嘅交易 xor 會互相抵消，
        // 加總＋筆數令「多一筆相同交易」簽名一定唔同。
        let combined = xorSum ^ (total &* 0x9e3779b97f4a7c15)
            ^ (UInt64(transactions.count) &* 0x100000001b3)
        return String(combined, radix: 16)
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
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.caption2)
            }
            Text(text)
                .font(.caption)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(Theme.chipTintOpacity))
        .foregroundStyle(color)
        .clipShape(Capsule())
    }
}

struct MonthSwitcher: View {
    @Binding var monthOffset: Int
    @AppStorage("appLanguage") private var appLanguage = "system"

    var body: some View {
        HStack(spacing: 16) {
            Button {
                monthOffset -= 1
            } label: {
                Image(systemName: "chevron.left")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.headline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(AppLanguage.text("上個月", "Previous month", code: appLanguage))
            Text(LedgerFormat.monthTitle(LedgerFormat.month(byAdding: monthOffset, to: Date())))
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minWidth: 110)
            Button {
                monthOffset += 1
            } label: {
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.headline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(monthOffset >= 0)
            .opacity(monthOffset >= 0 ? 0.3 : 1.0)
            .accessibilityLabel(AppLanguage.text("下個月", "Next month", code: appLanguage))
        }
        .foregroundStyle(Theme.text)
    }
}

// MARK: - Meowneys 共用頁首（v4.1.8）
// 每頁：左上角貓眼字樣 logo（高 28pt）、右上角月份／badge／新增、
// 頁面標題置中喺下面一行。子頁左邊加返回 chevron。
// 闊度 375–669pt 都唔重疊：logo 同右邊內容各佔一行兩邊，標題獨立一行置中。

struct MeowneyWordmark: View {
    var body: some View {
        Image("MeowneyWordmark")
            .resizable()
            .scaledToFit()
            .frame(height: 28)
            .accessibilityLabel("Meowneys")
            .accessibilityAddTraits(.isHeader)
    }
}

struct MeowneyLogoAvatar: View {
    var size: CGFloat = 30

    var body: some View {
        Image("MeowneyLogo")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(Circle())
            // Round16：頭像旁邊永遠有文字標題，唔好同 VoiceOver 重覆讀「Meowneys」。
            .accessibilityHidden(true)
    }
}

struct MeowneyHeader<RightContent: View>: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    var title: String
    var showBack: Bool = false
    var onBack: (() -> Void)? = nil
    @ViewBuilder var rightContent: () -> RightContent

    var body: some View {
        VStack(spacing: 7) {
            HStack(alignment: .center, spacing: 6) {
                if showBack {
                    Button {
                        onBack?()
                    } label: {
                        Image(systemName: "chevron.left")
                            .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                            .font(.headline)
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.accent)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppLanguage.text("返回", "Back", code: appLanguage))
                }
                MeowneyWordmark()
                Spacer(minLength: 8)
                rightContent()
            }
            .frame(minHeight: 44)
            Text(title)
                .font(.title3)
                .fontWeight(.bold)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

/// Gemini 未解鎖 badge（只准出現喺 AI 頁右上角同設定 AI 及私隱行）。
struct GeminiLockedBadge: View {
    var text: String

    var body: some View {
        HStack(spacing: 2) {
            Text(text)
                .font(.caption2)
                .fontWeight(.semibold)
                .lineLimit(1)
                // Round13：AX 字級下 badge 唔好同 wordmark 擠出畫面。
                .minimumScaleFactor(0.7)
            Image(systemName: "chevron.right")
                .font(.caption2)
                .fontWeight(.bold)
                .accessibilityHidden(true)
        }
        .foregroundStyle(Theme.accentLight)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Theme.accent.opacity(0.08))
        .overlay(
            Capsule()
                .stroke(Theme.badgeStroke, lineWidth: 1)
        )
        .clipShape(Capsule())
        .frame(minHeight: 44)
        .contentShape(Capsule())
    }
}

/// 分類圖示（全 App 共用）：自訂分類／內置分類覆寫有自訂圖示就顯示嗰個字元，
/// 冇就顯示內置 SF Symbol。v4.1.8 分類圖示自訂輸入儲存後全 App 生效。
struct CategoryIconView: View {
    var category: ExpenseCategory
    var customCategoryName: String = ""
    var size: CGFloat = 36
    var showBackground: Bool = true
    // Round13：圖示字體跟 Dynamic Type 放大，圓圈以前固定 size，
    // AX 字級下 emoji／SF Symbol 會凸出圓圈。圓圈跟住放大但封頂
    // 1.5 倍，唔好 AX5 撐爆成行；預設字級 scale = 1，版面不變。
    @ScaledMetric(relativeTo: .body) private var iconScale: CGFloat = 1

    private var scaledSize: CGFloat {
        size * min(max(iconScale, 1), 1.5)
    }

    // Round16：padded 自訂名（還原／匯入）以前 exact match 唔到
    // 清單，跌返內置覆寫圖示／顏色，同顯示名對唔上；trim 先查。
    private var trimmedCustomCategoryName: String {
        LedgerSearch.normalizedCustomCategoryName(customCategoryName)
    }

    private var customIcon: String? {
        if !trimmedCustomCategoryName.isEmpty {
            if let custom = FeatureStore.customCategories.first(where: { $0.name == trimmedCustomCategoryName }) {
                return custom.icon
            }
        }
        if let override = FeatureStore.customCategories.first(where: { $0.name == category.rawValue }) {
            return override.icon
        }
        return nil
    }

    private var iconColor: Color {
        if !trimmedCustomCategoryName.isEmpty {
            if let custom = FeatureStore.customCategories.first(where: { $0.name == trimmedCustomCategoryName }) {
                return Color(hex: custom.colorHex)
            }
        }
        if let override = FeatureStore.customCategories.first(where: { $0.name == category.rawValue }) {
            return Color(hex: override.colorHex)
        }
        return Theme.categoryColor(category)
    }

    var body: some View {
        Group {
            if let icon = customIcon, !icon.isEmpty {
                // v4.1.198：自訂圖示只顯示第一個字元，壞數據
                // 塞入長字串唔好撐爆每一行 layout。
                Text(String(icon.prefix(1)))
                    .font(.body)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } else {
                Image(systemName: category.systemImageName)
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.body)
                    .foregroundStyle(iconColor)
            }
        }
        .frame(width: scaledSize, height: scaledSize)
        .background(showBackground ? iconColor.opacity(0.16) : Color.clear)
        .clipShape(Circle())
        // Round16：分類圖示係裝飾（旁邊永遠有分類名／商戶名文字），
        // 唔隱藏 VoiceOver 會逐行讀 SF Symbol 名／emoji，遮住真正內容。
        .accessibilityHidden(true)
    }
}
