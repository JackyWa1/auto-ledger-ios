import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import LocalAuthentication
import UIKit
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Widget 快照

enum WidgetSnapshot {
    /// Overnight round27：快照待確認清單上限（見 figures）。
    static let maxPendingSnapshotItems = 100

    /// Round10：今日支出／待確認純計算（可測）。今日要有上界——
    /// 以前只 check >= 今日零時，聽日（未來日期）嘅支出都計入今日，
    /// 同 LocalAI「今日支出」對唔上；待確認要排除垃圾桶。
    struct PendingItem: Codable {
        var fingerprint: String
        var merchant: String
        var minor: Int
        var direction: String
        var date: Double
        var category: String
        var categoryEn: String
        // OvernightD：「請核對」標記要跟埋去 widget——以前快照冇
        // 呢欄，widget 可以直接確認標咗請核對嘅交易，批次確認
        // 專登排除、widget 係後門。Optional 係為咗舊快照 JSON
        // （冇呢欄）仍然 decode 到；widget 嗰邊 nil 當要核對，
        // 唔俾確認，等 app 刷新快照先放行。
        var needsReview: Bool? = nil
        // Round126：同 fingerprint＋同秒兩筆真待確認嘅
        // 第幾筆（0 起）。以前快照按身份去重，widget
        // 永遠見唔到第二筆；occurrence 跟埋去 widget／
        // 排隊動作，逐筆確認唔會撞。Optional 兼容舊快照。
        var occurrence: Int? = nil
    }
    struct RecentItem: Codable {
        var merchant: String
        var minor: Int
        var date: Double
        var category: String
        var categoryEn: String
        var direction: String
    }
    struct CategoryItem: Codable {
        var name: String
        var nameEn: String
        var minor: Int
    }

    /// 星期一制週首（同統計頁／預算卡一致，唔跟 locale firstWeekday）。
    /// Widget／Watch target 冇共用 code，嗰邊有同一份公式，要同步改。
    static func mondayWeekStart(
        containing date: Date, calendar: Calendar = .current
    ) -> Date {
        let today = calendar.startOfDay(for: date)
        let daysFromMonday = (calendar.component(.weekday, from: today) + 5) % 7
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: today)
            ?? today
    }

    /// 兩個日期係咪同一星期一制週。唔可以用
    /// `isDate(_:equalTo:toGranularity:.weekOfYear)`——zh_HK／en_US
    /// firstWeekday 係星期日，星期六快照去到星期日會俾當新週歸零、
    /// 星期日快照去到星期一又唔歸零，同快照本身星期一制打架。
    static func isSameMondayWeek(
        _ lhs: Date, _ rhs: Date, calendar: Calendar = .current
    ) -> Bool {
        mondayWeekStart(containing: lhs, calendar: calendar)
            == mondayWeekStart(containing: rhs, calendar: calendar)
    }

    /// Round95 fuzz6：待確認快照身份（同 widget
    /// sanitizedPending 一把尺：清洗後 fingerprint＋
    /// 四捨五入秒）。淨不可見／空白 fingerprint、壞日期
    /// （widget isValidItemDate 範圍外）以前照佔頭 100
    /// 個位，去到 widget 先俾清洗丟棄，下一筆入唔到、
    /// badge 有數但清單少筆；同身份重複行一樣佔位。
    /// 回 nil = 唔入快照（pendingCount 照報全數）。
    static func pendingSnapshotIdentity(
        fingerprint: String, date: Double
    ) -> String? {
        let cleaned = cleanedQueuedFingerprint(fingerprint)
        guard !cleaned.isEmpty, cleaned.count <= 512,
              date.isFinite,
              date > -2_208_988_800,
              date < 253_402_300_800 else { return nil }
        return cleaned + "|" + String(date.rounded())
    }

    /// Round95 fuzz6：快照總額 Double 累計後先夾返 Int
    /// （同 LedgerStats.doubleTotal round78 一把尺）。
    /// 以前飽和 Int 逐筆加係次序依賴：大量封頂額＋一筆
    /// 同額退款，退款排尾總額少成筆 cap、排頭飽和
    /// Int.max，widget 同統計頁對唔上。
    static func snapshotTotalMinor(_ doubleTotal: Double) -> Int {
        FeatureStore.saturatingInt(fromDouble: doubleTotal)
    }

    static func figures(
        transactions: [LedgerTransaction],
        reference: Date = Date(),
        calendar: Calendar = .current
    ) -> (todayExpenseMinor: Int, pendingCount: Int, monthExpenseMinor: Int, recentMerchant: String, recentExpenseMinor: Int,
          weekExpenseMinor: Int, pendingItems: [PendingItem], recentItems: [RecentItem], categories: [CategoryItem]) {
        let today = calendar.startOfDay(for: reference)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        // Round95 fuzz6：Double 累計（見 snapshotTotalMinor）。
        var todayExpense = 0.0
        var pending = 0
        var monthExpense = 0.0
        var weekExpense = 0.0
        var recentMerchant = ""
        var recentExpense = 0
        var recentDate = Date.distantPast
        // Round155：最近支出同秒孖生筆 tie-break 用
        // fingerprint（同 recentTx top-3 同一把尺）——
        // 以前淨 date >，邊筆做 recentMerchant 跟
        // fetch 次序，widget「最近」同 recentItems[0]
        // 可以係唔同筆、每次刷新跳嚟跳去。
        var recentFingerprint = ""
        // Round163：同日期同 fingerprint 孖生筆（split／
        // 批量匯入）Round155 嘅 fingerprint tie-break
        // 分唔開，最近支出同 recentItems 次序跟 fetch
        // 次序跳。留住現任最近嗰筆，同日期同指紋再用
        // occurrenceOrder 定序（同 recentTx 插入同一把尺）。
        var recentReference: LedgerTransaction? = nil
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: reference)) ?? today
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? tomorrow
        // Round7 統計審核：今週跟統計頁／預算卡／LocalAI 一律星期一
        // 開始。以前用 dateInterval(.weekOfYear) 跟裝置 locale
        // firstWeekday（en_US／zh_HK 都係星期日），星期日嗰日 widget
        // 「今週支出」只計嗰一日、統計頁週粒度計成個星期一至日，
        // 兩邊差成個星期。
        let weekStart = mondayWeekStart(containing: today, calendar: calendar)
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? tomorrow
        var pendingTx: [LedgerTransaction] = []
        // Round8 效能：最近 3 筆只保留 top-3（插入細陣列），
        // 唔再收集全部已確認交易再全表排序拎頭 3——呢個函數
        // 俾 widgetSignature 喺 ContentView 每次 body 求值都
        // call，5000 筆排序係最貴嗰步。排序規則不變：
        // createdAt 倒序、同時間 fingerprint 正序。
        var recentTx: [LedgerTransaction] = []
        // Round71 fuzz4：分類按身份合併（同統計頁
        // resolvedCategory 一把尺）——以前 exact 名做 key，
        // 「餐饮／餐飲／Dining／餐飲+零寬」喺 widget donut
        // 出幾行同一分類，佔比拆散同 app 統計對唔上。
        // key 用身份、顯示名優先 canonical 內置名。
        var catTotals: [String: (name: String, total: Double)] = [:]
        // Round136 效能：分類名→(identity, display) cache，
        // 本月幾千筆同分類唔好逐筆 identityKey folding＋
        // canonical 查表。
        var catIdentityCache: [String: (identity: String, display: String)] = [:]
        // 帳本名用 ledgerMatches 身份比對（大小寫／全形／空白變體
        // 同一帳本），同全 app 一致——以前 exact match，備份合併入嚟
        // 嘅「family 」交易統計頁計到、Widget 全部 0。
        // Round8：currentLedger 讀一次，唔好逐筆重讀 defaults。
        let currentLedger = FeatureStore.currentLedger
        for transaction in transactions
        where FeatureStore.ledgerMatches(
            transaction.ledgerName, currentLedger)
            && !transaction.isTrashed {
            if transaction.status == .pending {
                pending += 1
                pendingTx.append(transaction)
            } else if transaction.status == .confirmed {
                if transaction.createdAt <= reference {
                    // 插入 top-3：搵第一個「應該排喺佢後面」嘅位置。
                    let insertIndex = recentTx.firstIndex {
                        if transaction.createdAt != $0.createdAt {
                            return transaction.createdAt
                                > $0.createdAt
                        }
                        if transaction.fingerprint
                            != $0.fingerprint {
                            return transaction.fingerprint
                                < $0.fingerprint
                        }
                        // Round163：同日期同指紋孖生筆定序
                        // 唔跟 fetch 次序（見 recentReference）。
                        return Self.occurrenceOrder(
                            transaction, $0)
                    } ?? recentTx.count
                    if insertIndex < 3 {
                        recentTx.insert(transaction, at: insertIndex)
                        if recentTx.count > 3 { recentTx.removeLast() }
                    }
                }
                if transaction.direction == .expense {
                    // Round136 效能：換算只喺真係入到今日／今週／
                    // 今月總額、或者係最近支出候選嗰陣先計。
                    // 以前成個歷史（50k 筆舊支出）逐筆
                    // convertedMinor（讀顯示貨幣＋匯率表），
                    // 而 figures 係 widgetSignature 每次 body
                    // 求值都行。結果完全一致。
                    // P1: future-dated rows not yet spent (today/week/month).
                    let notFuture = transaction.createdAt <= reference
                    let inToday = notFuture && transaction.createdAt >= today
                        && transaction.createdAt < tomorrow
                    let inWeek = notFuture && transaction.createdAt >= weekStart
                        && transaction.createdAt < weekEnd
                    let inMonth = notFuture && transaction.createdAt >= monthStart
                        && transaction.createdAt < nextMonth
                    let isRecentCandidate = transaction.createdAt <= reference
                        && (transaction.createdAt > recentDate
                            || (transaction.createdAt == recentDate
                                && (transaction.fingerprint
                                        < recentFingerprint
                                    || (transaction.fingerprint
                                            == recentFingerprint
                                        && (recentReference.map {
                                            Self.occurrenceOrder(
                                                transaction, $0)
                                        } ?? false)))))
                    if inToday || inWeek || inMonth || isRecentCandidate {
                    let converted = FeatureStore.convertedMinor(for: transaction)
                    if inToday {
                        todayExpense += Double(converted)
                    }
                    if inWeek {
                        weekExpense += Double(converted)
                    }
                    if inMonth {
                        monthExpense += Double(converted)
                        // Round16：全空格自訂名以前喺 widget donut
                        // 出一行空白分類，同 app 篩選對唔上。
                        let cat = transaction.displayedCategoryName
                        let identity: String
                        let display: String
                        if let cached = catIdentityCache[cat] {
                            identity = cached.identity
                            display = cached.display
                        } else {
                            identity = LedgerSearch.identityKey(cat)
                            display = CategoryBudgetStore
                                .canonicalCategoryRaw(cat) ?? cat
                            catIdentityCache[cat] = (identity, display)
                        }
                        if var existing = catTotals[identity] {
                            existing.total += Double(converted)
                            // canonical 名贏變體寫法，顯示穩定。
                            if CategoryBudgetStore
                                .canonicalCategoryRaw(existing.name)
                                == nil,
                               CategoryBudgetStore
                                .canonicalCategoryRaw(display) != nil {
                                existing.name = display
                            }
                            catTotals[identity] = existing
                        } else {
                            catTotals[identity] = (display, Double(converted))
                        }
                    }
                    if isRecentCandidate {
                        recentDate = transaction.createdAt
                        recentFingerprint = transaction.fingerprint
                        recentReference = transaction
                        recentMerchant = String(transaction.merchant.prefix(24))
                        recentExpense = converted
                    }
                    }
                }
            }
        }
        // Overnight round27（10k 效能／完整性）：快照待確認清單
        // 封頂頭 100 筆（FIFO 最舊先，同 widget 逐筆確認次序
        // 一致）。以前 10k 待確認就成份 JSON 寫入 App Group
        // defaults，widgetSignature 每次 body 求值仲要成份
        // encode 一次做簽名——defaults 膨脹＋主畫面卡頓。
        // pendingCount 照報全數；widget 確認晒頭 100 筆之後
        // 開 app 刷新快照會補返下一批。
        // Round83 fuzz5：(1) direction 寫 canonical
        // rawValue，唔好原樣寫 directionRaw——store 寫
        // 「收入／轉賬」變體（round77 app 認得）以前
        // 去到 widget 當支出，標錯方向、確認加落支出
        // 總額。(2) 分類名封頂 60，超長自訂名唔好塞爆
        // 快照 JSON／簽名 encode。(3) 空／超長
        // fingerprint 嗰筆唔佔頭 100 個位，俾下一筆
        // 入到 widget（pendingCount 照報全數）。
        // Round126：同身份唔再去重，逐筆編 occurrence。
        // Round129：編號要同排隊匹配同一把尺——候選池係
        // 全部同身份交易（包已確認／垃圾桶孖生筆，例如
        // split 第一件已確認、同指紋同秒仲有一筆待確認），
        // 按 occurrenceOrder 定序編號。以前淨編待確認、
        // 次序跟 fetch，排隊嗰邊池包已確認又用另一套
        // 排序，編號移位會確認／忽略錯筆。
        // Round136 效能／快照大小：先揀頭 100 筆有效待確認，
        // occurrence 候選池只圍繞呢 100 筆嘅身份。以前
        // pendingIdentities 收晒全部待確認（幾萬個身份字串）、
        // compactMap 逐筆計 identity 先 prefix(100)——快照
        // 顯示得 100 筆，編號亦只需要呢 100 筆，結果一致。
        var displayedPending: [(tx: LedgerTransaction, identity: String)] = []
        for tx in PendingQueue.ordered(pendingTx) {
            if displayedPending.count >= Self.maxPendingSnapshotItems {
                break
            }
            // Round95 fuzz6：見 pendingSnapshotIdentity。
            guard let identity = Self.pendingSnapshotIdentity(
                fingerprint: tx.fingerprint,
                date: tx.createdAt.timeIntervalSince1970)
            else { continue }
            displayedPending.append((tx, identity))
        }
        let displayedIdentities = Set(displayedPending.map { $0.identity })
        var identityGroups: [String: [LedgerTransaction]] = [:]
        if !displayedIdentities.isEmpty {
            for tx in transactions {
                guard let identity = Self.pendingSnapshotIdentity(
                    fingerprint: tx.fingerprint,
                    date: tx.createdAt.timeIntervalSince1970),
                      displayedIdentities.contains(identity)
                else { continue }
                identityGroups[identity, default: []].append(tx)
            }
        }
        var occurrenceByObject: [ObjectIdentifier: Int] = [:]
        for group in identityGroups.values where group.count > 1 {
            for (index, tx) in group.sorted(
                by: Self.occurrenceOrder).enumerated() {
                occurrenceByObject[ObjectIdentifier(tx)] = index
            }
        }
        let pendingItems = displayedPending.map { tx, _ in
            PendingItem(
                // Round136 快照大小：fingerprint 原樣寫入以前
                // 冇上限——清洗後 ≤512 先入到快照，但原字串
                // 可以黐住幾 MB 空白／零寬 padding，成份
                // JSON 入 App Group defaults＋簽名 encode
                // 一齊爆。正常長度原樣保留（widget 直接寫
                // store 嘅 raw 後備不變）；超長先寫清洗版
                // （身份同一把尺，排隊套用照對得返）。
                fingerprint: tx.fingerprint.count <= 600
                    ? tx.fingerprint
                    : Self.cleanedQueuedFingerprint(tx.fingerprint),
                        merchant: String(tx.merchant.prefix(24)),
                        minor: FeatureStore.convertedMinor(for: tx),
                        direction: tx.direction.rawValue,
                        date: tx.createdAt.timeIntervalSince1970,
                        category: String(
                            tx.displayedCategoryName.prefix(60)),
                        categoryEn: String(DisplayNames.english(
                            tx.displayedCategoryName).prefix(60)),
                        needsReview: tx.needsReview,
                        occurrence: occurrenceByObject[
                            ObjectIdentifier(tx)] ?? 0)
        }
        // recentTx 已係 top-3 排序好（見上），直接 map。
        let recentItems = recentTx.map { tx in
            RecentItem(merchant: String(tx.merchant.prefix(24)),
                       minor: FeatureStore.convertedMinor(for: tx),
                       date: tx.createdAt.timeIntervalSince1970,
                       category: String(
                           tx.displayedCategoryName.prefix(60)),
                       categoryEn: String(DisplayNames.english(
                           tx.displayedCategoryName).prefix(60)),
                       // Round83 fuzz5：canonical 方向（見上）。
                       direction: tx.direction.rawValue)
        }
        // 同額用名稱定序，唔係 dictionary 排序令分類次序／顏色每次跳。
        // 換算後 0／負數嘅分類唔出，唔係 donut 會有 0% 行。
        let sortedCats = catTotals.values.filter { $0.total > 0 }.sorted {
            $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name
        }
        var categories = sortedCats.prefix(3).map {
            CategoryItem(name: String($0.name.prefix(60)),
                         nameEn: String(
                             DisplayNames.english($0.name)
                                 .prefix(60)),
                         minor: Self.snapshotTotalMinor($0.total))
        }
        // Round140：其他 = 本月有號總額減頭 3 名。以前
        // 淨加頭 3 名以外嘅正數分類——第 4 名打後有淨
        // 退款分類（負數）嗰陣 donut 總和大過本月支出，
        // 佔比同統計頁對唔上。residual 非正就唔出其他行
        // （donut 段唔可以負）。
        let othersMinor = Self.snapshotTotalMinor(
            monthExpense
                - sortedCats.prefix(3).reduce(0.0) { $0 + $1.total })
        if othersMinor > 0 {
            // 「其他」本身入咗頭 3 名嗰陣要合併，唔好出兩行同名分類。
            if let i = categories.firstIndex(where: {
                LedgerSearch.identityKey($0.name)
                    == LedgerSearch.identityKey("其他")
                    || LedgerSearch.identityKey($0.name) == "others"
            }) {
                categories[i].minor = FeatureStore.saturatingAddMinor(
                    categories[i].minor, othersMinor)
            } else {
                categories.append(CategoryItem(name: "其他", nameEn: "Others", minor: othersMinor))
            }
        }
        return (Self.snapshotTotalMinor(todayExpense), pending,
                Self.snapshotTotalMinor(monthExpense),
                recentMerchant, recentExpense,
                Self.snapshotTotalMinor(weekExpense),
                pendingItems, recentItems, categories)
    }

    /// Round18：快照係邊一日嘅「今日支出」。以前快照冇日期，用家
    /// 過咗午夜唔開 app，widget／Watch 每小時重讀同一份舊 defaults，
    /// 尋日嘅支出會無限期當今日顯示。快照日唔係今日（包括冇日期嘅
    /// 舊版快照、未來日期）就顯示 0；待確認數唔受日期影響照顯示。
    /// Widget／Watch target 冇共用 code，嗰邊有同一份邏輯，要同步改。
    static func displayedTodayExpenseMinor(
        snapshotMinor: Int,
        snapshotDay: TimeInterval?,
        reference: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard let snapshotDay = snapshotDay, snapshotDay > 0 else { return 0 }
        let snapshotDate = Date(timeIntervalSince1970: snapshotDay)
        return calendar.isDate(snapshotDate, inSameDayAs: reference) ? snapshotMinor : 0
    }

    /// Widget／Watch 快照嘅預算 minor（唯一算法，update 同
    /// signature 共用，唔好兩邊計出唔同數）。
    /// Round7：共用預算換算（四捨五入），widget 預算先同 app 內一致。
    /// Overnight round3：預算功能關咗寫 0，Widget 預算條收起，
    /// 唔好關咗開關主畫面照出預算 %／剩額。
    static func currentBudgetMinor() -> Int {
        FeatureVisibilityPolicy.widgetBudgetMinor(
            budgetEnabled: FeatureStore.featureBudgetEnabled,
            budgetMinor: FeatureStore.budgetDisplayMinor(
                hkd: UserDefaults.standard.double(forKey: "monthlyBudgetHKD")))
    }

    /// Overnight round14：快照簽名（ContentView onChange 用）。
    /// 以前簽名只包待確認 fingerprint 同最近商戶：金額、喺 app
    /// 編輯待確認嘅金額／商戶／分類／日期／方向／「請核對」標記，
    /// fingerprint 唔變，簽名唔變，快照唔刷新——widget 繼續顯示
    /// 舊金額俾用家確認，實際入帳係新金額；標咗請核對都照出
    /// 確認掣。最近交易改分類／日期／方向一樣唔觸發。而家成份
    /// 待確認／最近／分類 JSON 入簽名（同快照寫入同一份編碼），
    /// 預算用換算後 minor（改匯率、冇交易嗰陣預算條都要跟）。
    static func signature(
        transactions: [LedgerTransaction],
        hideBalances: Bool,
        displayCurrency: String,
        currentLedger: String,
        appLanguage: String
    ) -> String {
        let figures = figures(transactions: transactions)
        // Round147：最近支出商戶／金額（widgetRecentMerchant
        // 快照欄）以前唔入簽名——最近支出唔喺 recentItems
        // 頭 3 筆嗰陣（例如頭 3 筆係收入）改商戶名，簽名
        // 唔變，快照唔刷新，widget 繼續顯示舊商戶。
        return "\(figures.todayExpenseMinor)|\(figures.pendingCount)"
            + "|\(figures.monthExpenseMinor)|\(figures.weekExpenseMinor)"
            + "|\(figures.recentMerchant)|\(figures.recentExpenseMinor)"
            + "|\(json(figures.pendingItems))|\(json(figures.recentItems))"
            + "|\(json(figures.categories))|\(currentBudgetMinor())"
            + "|\(hideBalances)|\(displayCurrency)|\(currentLedger)|\(appLanguage)"
    }

    /// Round83 fuzz5：快照 index／page 型別清洗＋兩邊
    /// 夾值。以前 update 淨夾 index 上界、用
    /// integer(forKey:)——損壞 defaults 寫 Bool／小數／
    /// 負數嗰陣 index 變 1／截尾／負數留低，widget
    /// 顯示位置同實際 index 對唔上跳過一筆；page
    /// 損壞值亦冇人夾返（currentEntry 有夾，寫入端
    /// 冇）。非整數 NSNumber 一律當 0。
    static func clampedSnapshotIndex(
        _ raw: Any?, maxValue: Int
    ) -> Int {
        guard let number = raw as? NSNumber,
              String(cString: number.objCType) != "c",
              number.doubleValue.isFinite,
              number.doubleValue == number.doubleValue.rounded()
        else { return 0 }
        let value = number.doubleValue
        if value <= 0 { return 0 }
        if value >= Double(maxValue) { return max(0, maxValue) }
        return Int(value)
    }

    static func update(transactions: [LedgerTransaction]) {
        let figures = figures(transactions: transactions)
        let todayExpense = figures.todayExpenseMinor
        let pending = figures.pendingCount
        // Round18：連快照日同介面語言一齊寫——widget／Watch 唔可以
        // 讀 app 嘅 standard defaults，冇語言就永遠中文標籤。
        let snapshotDay = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let language = AppLanguage.isEnglish ? "en" : "zh-Hant"
        let budgetMinor = currentBudgetMinor()
        let values: [(String, Any)] = [
            ("widgetTodayExpenseMinor", todayExpense),
            ("widgetPendingCount", pending),
            ("widgetDisplayCurrency", FeatureStore.displayCurrency),
            ("widgetHideBalances", FeatureStore.hideBalances),
            ("widgetSnapshotDay", snapshotDay),
            ("widgetLanguage", language),
            ("widgetMonthExpenseMinor", figures.monthExpenseMinor),
            ("widgetBudgetMinor", budgetMinor),
            ("widgetRecentMerchant", figures.recentMerchant),
            ("widgetRecentExpenseMinor", figures.recentExpenseMinor),
            ("widgetWeekExpenseMinor", figures.weekExpenseMinor),
            ("widgetPendingItemsJSON", Self.json(figures.pendingItems)),
            ("widgetRecentItemsJSON", Self.json(figures.recentItems)),
            ("widgetCategoriesJSON", Self.json(figures.categories))
        ]
        if let defaults = UserDefaults(suiteName: SharedModelContainer.appGroupID) {
            for (key, value) in values { defaults.set(value, forKey: key) }
            // 待確認清單縮短咗（app 入面確認／忽略）就夾返 index，
            // 唔好 widget 顯示位置同實際 index 對唔上、跳過一筆。
            let maxIndex = max(0, figures.pendingItems.count - 1)
            let index = clampedSnapshotIndex(
                defaults.object(forKey: "widgetPendingIndex"),
                maxValue: maxIndex)
            defaults.set(index, forKey: "widgetPendingIndex")
            defaults.set(
                clampedSnapshotIndex(
                    defaults.object(forKey: "widgetPage"),
                    maxValue: 3),
                forKey: "widgetPage")
        }
        for (key, value) in values { UserDefaults.standard.set(value, forKey: key) }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        // Overnight round14：本週／本月／預算顯式傳入，唔好俾
        // pushSnapshot 偷讀 standard defaults 嘅舊快照值——
        // 呼叫次序一改（未寫 standard 先推）Watch 就收到上一份數。
        PhoneWatchSession.shared.pushSnapshot(
            todayExpenseMinor: todayExpense, pendingCount: pending,
            weekExpenseMinor: figures.weekExpenseMinor,
            monthExpenseMinor: figures.monthExpenseMinor,
            budgetMinor: budgetMinor)
    }

    private static func json<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    /// OvernightD：widget 排隊確認嘅守衛（純邏輯，可測）。
    /// 待確認兼標咗「請核對」嘅交易，widget 確認一律唔套用——
    /// 要用戶喺 app 入面逐筆睇。已經俾 widget 直接寫 store 確認
    /// 咗嗰啲（status 已 confirmed、needsReview 已清）照補做
    /// 學習／回贈／通知，唔受影響。
    static func queuedWidgetConfirmAllowed(
        status: TransactionStatus, needsReview: Bool
    ) -> Bool {
        // Round53 fuzz3：已確認但仲標住「請核對」嗰筆都唔
        // 補做學習／回贈——以前只擋 pending+review，舊排隊
        // 確認會學咗未核對嘅商戶規則。widget 直接寫 store
        // 確認嗰啲會清走標記，照補做唔受影響。
        !needsReview
    }

    /// Round129：同身份 occurrence 定序（快照編號同排隊
    /// 匹配共用同一把尺，widget extension 嗰邊有同一份）。
    static func occurrenceOrder(
        _ first: LedgerTransaction, _ second: LedgerTransaction
    ) -> Bool {
        if first.createdAt != second.createdAt {
            return first.createdAt < second.createdAt
        }
        if first.merchant != second.merchant {
            return first.merchant < second.merchant
        }
        if first.amountMinor != second.amountMinor {
            return first.amountMinor < second.amountMinor
        }
        if first.accountName != second.accountName {
            return first.accountName < second.accountName
        }
        if first.categoryRaw != second.categoryRaw {
            return first.categoryRaw < second.categoryRaw
        }
        if first.directionRaw != second.directionRaw {
            return first.directionRaw < second.directionRaw
        }
        if first.note != second.note {
            return first.note < second.note
        }
        // Round140：tie-breaker 擴到狀態／請核對／垃圾桶
        // 等欄（widget performer 同一份）。以前淨差
        // needsReview／status／isTrashed 嘅孖生筆定序跟
        // 輸入次序——快照（LedgerView query 次序）、
        // widget fetch、排隊 fetch 三邊次序可以唔同，
        // occurrence 揀錯筆（要核對嗰筆俾確認／唔使
        // 核對嗰筆俾擋）。
        if first.statusRaw != second.statusRaw {
            return first.statusRaw < second.statusRaw
        }
        if first.needsReview != second.needsReview {
            return !first.needsReview
        }
        if first.isTrashed != second.isTrashed {
            return !first.isTrashed
        }
        if first.ledgerName != second.ledgerName {
            return first.ledgerName < second.ledgerName
        }
        if first.currencyCode != second.currencyCode {
            return first.currencyCode < second.currencyCode
        }
        if first.hkdMinor != second.hkdMinor {
            return first.hkdMinor < second.hkdMinor
        }
        if first.customCategoryName != second.customCategoryName {
            return first.customCategoryName
                < second.customCategoryName
        }
        if first.destinationAccount != second.destinationAccount {
            return first.destinationAccount
                < second.destinationAccount
        }
        if first.sourceRaw != second.sourceRaw {
            return first.sourceRaw < second.sourceRaw
        }
        if first.cashbackMinor != second.cashbackMinor {
            return first.cashbackMinor < second.cashbackMinor
        }
        if first.splitInfo != second.splitInfo {
            return first.splitInfo < second.splitInfo
        }
        if first.tags != second.tags {
            return first.tags < second.tags
        }
        // Round171：可選欄 nil 同空字串以前 ?? "" 定序
        // 分唔開——淨差 cardLast4／sender／rawMessage
        // 係 nil 定 "" 嘅孖生筆跟 fetch 次序，快照
        // 編號／performer／排隊套用可以揀唔同筆
        // （widget extension 同一份同步）。nil 排先，
        // 之後先比真值。
        if (first.cardLast4 == nil) != (second.cardLast4 == nil) {
            return first.cardLast4 == nil
        }
        if (first.cardLast4 ?? "") != (second.cardLast4 ?? "") {
            return (first.cardLast4 ?? "") < (second.cardLast4 ?? "")
        }
        if (first.sender == nil) != (second.sender == nil) {
            return first.sender == nil
        }
        if (first.sender ?? "") != (second.sender ?? "") {
            return (first.sender ?? "") < (second.sender ?? "")
        }
        // Round163：淨差 AI 建議／原文／收據相嘅孖生筆
        // 以前定序跟輸入次序——快照編號、widget performer、
        // 排隊套用三邊 fetch 次序可以唔同，occurrence
        // 揀錯筆（同 Round140 補狀態欄同一類漏網，
        // widget extension 同一份要同步）。收據只比
        // byte 數，唔逐 byte 比成張相。
        if first.aiSuggestedCategoryRaw
            != second.aiSuggestedCategoryRaw {
            return first.aiSuggestedCategoryRaw
                < second.aiSuggestedCategoryRaw
        }
        if (first.rawMessage == nil)
            != (second.rawMessage == nil) {
            return first.rawMessage == nil
        }
        if (first.rawMessage ?? "") != (second.rawMessage ?? "") {
            return (first.rawMessage ?? "")
                < (second.rawMessage ?? "")
        }
        // Round167：清洗後同一身份嘅變體指紋孖生筆
        // （一筆 padded／夾零寬、一筆乾淨）同淨差
        // trashedAt 嘅孖生筆以前定序跟 fetch 次序——
        // 快照編號、performer、排隊套用三邊可以揀
        // 唔同筆（同 Round140／163 補欄同一類漏網，
        // widget extension 同一份要同步）。指紋原文
        // 同 trashedAt epoch 入定序尾。
        if first.fingerprint != second.fingerprint {
            return first.fingerprint < second.fingerprint
        }
        let firstTrashed = first.trashedAt?
            .timeIntervalSince1970 ?? -1
        let secondTrashed = second.trashedAt?
            .timeIntervalSince1970 ?? -1
        if firstTrashed != secondTrashed {
            return firstTrashed < secondTrashed
        }
        // Round171：收據以前淨比 byte 數——同大小、
        // 內容唔同（連中段唔同）嘅孖生筆定序跟 fetch
        // 次序。byte 數相同再比抽樣身份（同通知
        // receiptIdentityComponent 一把尺，widget
        // extension 有同一份算法）。
        let firstReceiptCount = first.receiptPhotoData?.count ?? -1
        let secondReceiptCount = second.receiptPhotoData?.count ?? -1
        if firstReceiptCount != secondReceiptCount {
            return firstReceiptCount < secondReceiptCount
        }
        return NotificationHelper.receiptIdentityComponent(
                first.receiptPhotoData)
            < NotificationHelper.receiptIdentityComponent(
                second.receiptPhotoData)
    }

    /// Round24：排隊動作身份。fingerprint 唔再係唯一身份——
    /// 24 小時窗外相同文字真重複消費、split 第一件繼承指紋，
    /// 同 fingerprint 可以有多筆。Widget 而家連交易日期一齊排隊，
    /// 套用嗰陣要對啱嗰一筆：以前揀「第一筆 pending」，Widget
    /// 直接確認咗 A 之後排隊補學習／回贈，開 app 會揀中另一筆
    /// 同 fingerprint 嘅 pending B 一齊確認埋。舊排隊（冇日期）
    /// 只喺得一筆非垃圾桶 match 嗰陣先套用，多筆就唔估、跳過。
    static func queuedWidgetMatch(
        _ matches: [LedgerTransaction], actionDate: Double?,
        occurrence: Int? = nil
    ) -> LedgerTransaction? {
        let live = matches.filter { !$0.isTrashed }
        if let actionDate {
            // Round55 fuzz3：日期存在但損壞（NaN／負數／0／
            // inf）以前跌返「冇日期」嘅唯一 match 後備，
            // 一筆損壞排隊動作照確認／忽略唯一嗰筆——
            // 身份對唔上就唔可以估。得真正冇日期（舊版
            // 排隊）先用唯一 match 後備。
            guard actionDate.isFinite, actionDate > 0 else {
                return nil
            }
            // Round83 fuzz5：最近日期匹配。以前 1 秒內
            // 有兩筆就回 nil——排隊日期係快照嗰筆嘅
            // 精確日期（距離 0），另一筆差 0.6 秒都令
            // 成個排隊確認俾丟棄，widget 樂觀更新加咗
            // 總額但帳入唔到。而家揀距離最近；打和但
            // 日期唔同先至唔估。
            let exact = live.filter {
                abs($0.createdAt.timeIntervalSince1970 - actionDate) <= 1
            }
            // Round126：有 occurrence 就按同秒候選嘅定序
            // 揀第 N 筆（同快照編號同一把尺：日期→商戶→
            // 金額→戶口…），同指紋同秒兩筆唔再當 ambiguous
            // 成個動作丟棄。候選包已確認（widget 直接寫
            // store 之後排隊補做學習，嗰筆已 confirmed，
            // 編號唔可以因為狀態變咗就移位）。
            if let occurrence {
                guard occurrence >= 0 else { return nil }
                // Round129：候選池包垃圾桶先編號（同快照
                // 編號同一池）。以前 exact 已濾走垃圾桶，
                // widget 忽略咗第 0 筆（直接寫 store 掉
                // 垃圾桶）之後排隊忽略第 0 筆會揀中第 1
                // 筆一齊掉、確認第 1 筆又出界丟棄。揀中
                // 垃圾桶嗰筆回 nil（已經處理咗，唔好估
                // 下一筆）。
                let sameSecond = matches.filter {
                    abs($0.createdAt.timeIntervalSince1970
                        - actionDate) <= 1
                        && $0.createdAt.timeIntervalSince1970.rounded()
                            == actionDate.rounded()
                }.sorted(by: Self.occurrenceOrder)
                guard occurrence < sameSecond.count else {
                    return nil
                }
                let selected = sameSecond[occurrence]
                return selected.isTrashed ? nil : selected
            }
            guard let nearest = exact.min(by: {
                abs($0.createdAt.timeIntervalSince1970 - actionDate)
                    < abs($1.createdAt.timeIntervalSince1970
                          - actionDate)
            }) else { return nil }
            let nearestDiff = abs(
                nearest.createdAt.timeIntervalSince1970 - actionDate)
            // 同一秒同 fingerprint 兩筆（距離同日期都
            // 一樣）身份一樣分唔開，照舊唔套用
            // （round24 期望不變）。
            let ambiguous = exact.contains {
                $0 !== nearest
                    && abs($0.createdAt.timeIntervalSince1970
                           - actionDate) == nearestDiff
            }
            return ambiguous ? nil : nearest
        }
        return live.count == 1 ? live[0] : nil
    }

    /// Round71 fuzz4：排隊 fingerprint 清洗（同 widget
    /// sanitizedPending 同一把尺）。快照 fingerprint 夾
    /// 空白／零寬嗰陣，widget 樂觀移除咗嗰筆先排隊，
    /// app 呢邊 exact fetch 對唔上 store 入面原 fingerprint，
    /// 確認靜靜唔見（widget 數字加咗、帳冇入）。剝不可見
    /// ＋trim 先查；真 fingerprint 唔會有呢啲字元。
    static func cleanedQueuedFingerprint(_ raw: String) -> String {
        LedgerSearch.strippingInvisibleFormatCharacters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Round83 fuzz5：兩個 fingerprint 清洗後係咪同一
    /// 身份。store 嗰筆可能真係帶住空白／零寬（figures
    /// 原樣寫入快照，widget 清洗後排隊），exact fetch
    /// 清洗版對唔上原始版，排隊確認靜靜唔見。
    static func queuedFingerprintEquivalent(
        _ lhs: String, _ rhs: String
    ) -> Bool {
        let cleaned = cleanedQueuedFingerprint(lhs)
        return !cleaned.isEmpty
            && cleaned == cleanedQueuedFingerprint(rhs)
    }

    /// Round55 fuzz3：排隊動作名正規化（大小寫／padded／
    /// 全形）。以前 "Confirm"／" confirm " 對唔上就跳過，
    /// 跟住成份 queue 清走，widget 嗰下確認靜靜唔見咗
    /// （快照已經樂觀移除咗嗰筆）。認唔到嘅動作回 nil，
    /// 照舊跳過唔估。
    static func normalizedQueuedAction(_ raw: String) -> String? {
        let normalized = DeepLinkPolicy.normalizedToken(raw)
        return normalized == "confirm" || normalized == "ignore"
            ? normalized : nil
    }

    /// Round55 fuzz3：逐筆容錯解碼。一筆損壞（型別錯／
    /// 缺欄位／1e400 溢出數字）以前令成份 queue JSON
    /// 解碼失敗，全部排隊確認／忽略一齊唔見；widget
    /// 快照清單同一問題（嗰邊有同一份 wrapper）。
    struct FailableDecodable<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws {
            value = try? T(from: decoder)
        }
    }

    /// Widget 互動掣排隊動作：Widget extension 掂唔到 store（簽名剝走
    /// App Group 等）嗰陣，確認／忽略先寫入 group defaults 排隊，
    /// app 一開／返前景就喺度真正套用，唔會唔見。正常情況 Widget
    /// 直接寫共用 store，呢度冇嘢做。
    @MainActor
    static func applyQueuedWidgetActions() {
        guard let defaults = UserDefaults(suiteName: SharedModelContainer.appGroupID),
              let raw = defaults.string(forKey: "widgetQueuedActionsJSON") else { return }
        // Round71 fuzz4：同 widget decodeList 一致封頂
        // 2MB——損壞 defaults 寫入幾 MB queue 以前每次開
        // app 都成份 decode 一次先 prefix 1000。超限當
        // 損壞清走，唔好每次重試。
        guard raw.count <= 2_000_000 else {
            defaults.removeObject(forKey: "widgetQueuedActionsJSON")
            return
        }
        guard let data = raw.data(using: .utf8),
              // Round55 fuzz3：逐筆容錯（見 FailableDecodable）
              // ＋封頂 1000 筆（快照待確認上限 100，正常
              // queue 唔會多過幾百；損壞超長 queue 唔好
              // 逐筆 fetch 拖死開 app）。
              let decoded = try? JSONDecoder().decode(
                  [FailableDecodable<QueuedAction>].self, from: data)
        else { return }
        // Round83 fuzz5：超過 1000 筆嗰陣剩低嗰批保留
        // 返 queue 下次開 app 再套用。以前 prefix 1000
        // 之後成份 queue 清走，1001 筆之後嘅確認／
        // 忽略靜靜唔見（widget 樂觀更新已經移除咗
        // 嗰啲筆）。
        let allActions = decoded.compactMap { $0.value }
        let actions = Array(allActions.prefix(1000))
        let remainingActions = Array(allActions.dropFirst(1000))
        guard !actions.isEmpty else {
            // 全部都係損壞筆：清走唔好每次開 app 重試。
            defaults.removeObject(forKey: "widgetQueuedActionsJSON")
            return
        }
        let context = SharedModelContainer.shared.mainContext
        var changed = false
        var confirmedForAlerts: [LedgerTransaction] = []
        // Round37：商戶學習等 save 成功先做（同主頁確認一致）——
        // 以前 learn 喺 save 之前寫入 defaults，save 失敗排隊
        // 保留重試，但學咗嘅規則已經生效，確認未入帳規則先行。
        var pendingLearns: [(merchant: String, category: String, account: String)] = []
        // Round37：同一排隊入面重複動作（widget 連撳／直接寫
        // store 又排隊補做）只套用一次，唔好重複學習／重複
        // 預算檢查。身份跟 Round24：動作＋fingerprint＋日期。
        var seenActions: Set<String> = []
        // Round55 fuzz3：同一筆交易嘅同一動作只套用一次，
        // 以 match 到嘅交易身份為準——以前用排隊日期字串
        // 去重，日期差 0.4 秒嘅兩筆排隊（都 match 同一
        // 交易）會重複學習／重複預算檢查。
        var appliedIdentities: Set<String> = []
        // Round83 fuzz5：exact fetch 唔到先至全表掃一次
        // 清洗等值（store fingerprint 帶空白／零寬），
        // 結果 cache 住唔好逐筆重掃。
        var fallbackTransactions: [LedgerTransaction]? = nil
        // Round151：fetch 失敗唔可以當「冇 match」——以前
        // exact／fallback fetch 失敗都跌做空陣列，嗰筆
        // 排隊確認／忽略跳過之後成份 queue 照清走，
        // widget 已經樂觀移除咗嗰筆，動作靜靜唔見。
        // fetch 失敗嗰筆跳過、成份 queue 保留下次再套用
        // （已套用嗰啲重試係冪等：已確認再確認只補學習／
        // 回贈重計、已掉垃圾桶嘅忽略 match 唔到）。
        var queueFetchFailed = false
        for action in actions {
            guard let actionName = Self.normalizedQueuedAction(
                action.action) else { continue }
            let fingerprint = Self.cleanedQueuedFingerprint(
                action.fingerprint)
            guard !fingerprint.isEmpty else { continue }
            let actionKey = actionName + "|" + fingerprint
                + "|" + String(action.date ?? 0)
                + "|" + String(action.occurrence ?? -1)
            guard seenActions.insert(actionKey).inserted else { continue }
            let descriptor = FetchDescriptor<LedgerTransaction>(
                predicate: #Predicate { $0.fingerprint == fingerprint }
            )
            // Round24：用 fingerprint＋日期對啱嗰一筆（見
            // queuedWidgetMatch），唔好揀第一筆 pending 將同
            // fingerprint 嘅另一筆一齊確認／忽略。
            guard var matches = try? context.fetch(descriptor)
            else {
                queueFetchFailed = true
                continue
            }
            // Round140：occurrence 池係清洗身份（figures
            // 分組）——孖生筆一筆 fingerprint 帶空白／
            // 零寬、一筆冇，exact fetch 只拎到一邊，
            // 編號移位揀錯筆／出界丟棄（widget performer
            // 同一修復）。有孖生跡象（occurrence >0 或
            // exact 同秒多筆）或者 exact 完全冇，先全表
            // 掃清洗等值補齊；單筆 occurrence 0 唔掃。
            // Round159：occurrence 0 都要掃——變體指紋孖生
            // 筆排 occurrence 0、乾淨嗰筆排 1 嗰陣，用戶喺
            // widget 處理變體嗰筆，queue 只帶清洗版指紋，
            // exact fetch 淨拎到乾淨嗰筆（同秒得一筆、
            // occurrence 0），舊條件唔掃，queuedWidgetMatch
            // 就揀咗乾淨孖生筆確認／忽略錯筆。只要動作帶
            // occurrence（快照編號語意）就補齊成個池；
            // fallback 全表 fetch 有 cache，一次套用最多掃
            // 一次。冇 occurrence 嘅舊 queue 維持舊行為。
            let exactSameSecondCount = action.date.map { date in
                matches.filter {
                    $0.createdAt.timeIntervalSince1970.rounded()
                        == date.rounded()
                }.count
            } ?? 0
            if matches.isEmpty
                || action.occurrence != nil
                || exactSameSecondCount > 1 {
                if fallbackTransactions == nil {
                    guard let fallback = try? context.fetch(
                        FetchDescriptor<LedgerTransaction>())
                    else {
                        queueFetchFailed = true
                        continue
                    }
                    fallbackTransactions = fallback
                }
                var seenObjects = Set(matches.map {
                    ObjectIdentifier($0)
                })
                for tx in fallbackTransactions ?? []
                where Self.queuedFingerprintEquivalent(
                    tx.fingerprint, fingerprint)
                    && seenObjects.insert(
                        ObjectIdentifier(tx)).inserted {
                    matches.append(tx)
                }
            }
            guard let tx = Self.queuedWidgetMatch(
                matches, actionDate: action.date,
                occurrence: action.occurrence) else { continue }
            let identity = actionName + "|" + tx.fingerprint
                + "|" + String(tx.createdAt.timeIntervalSince1970)
                + "|" + String(action.occurrence ?? -1)
            guard appliedIdentities.insert(identity).inserted
            else { continue }
            if actionName == "confirm" {
                // OvernightD：「請核對」嘅待確認唔俾 widget 確認，
                // 連學習／回贈／預算通知都唔補做，留返 app 逐筆核對。
                guard Self.queuedWidgetConfirmAllowed(
                    status: tx.status, needsReview: tx.needsReview) else { continue }
                // Widget 直接寫 store 確認咗嗰陣都會排隊嚟呢度補做
                // 商戶學習／回贈／預算通知，所以已確認都要處理，
                // 唔可以因為 status 唔係 pending 就跳過。
                if tx.status == .pending {
                    tx.status = .confirmed
                    tx.needsReview = false
                }
                // Round24：轉賬唔學商戶規則（同編輯器一致）——
                // 八達通增值學咗「八達通→交通|信用卡」，之後八達通
                // 消費會入錯戶口。
                if ConfirmLearningPolicy.shouldLearn(direction: tx.direction) {
                    pendingLearns.append((
                        merchant: tx.merchant,
                        category: tx.displayedCategoryName,
                        account: tx.accountName))
                }
                tx.cashbackMinor = CashbackHelper.cashbackMinor(for: tx)
                confirmedForAlerts.append(tx)
            } else if actionName == "ignore" {
                // 已確認嘅唔可以俾舊嘅忽略動作掉去垃圾桶。
                guard tx.status == .pending else { continue }
                tx.moveToTrash()
            } else { continue }
            changed = true
        }
        if changed {
            do {
                try context.save()
            } catch {
                // 儲存失敗保留排隊，下次開 app 再套用，唔好靜靜雞唔見。
                // Round37：同時 rollback——唔好將確認／掉垃圾桶
                // 改動留喺 context，等下一次任何 save 靜靜雞提交，
                // 到時排隊重試又會再學／再通知一次。
                context.rollback()
                return
            }
        }
        if queueFetchFailed {
            // Round151：保留成份原 queue 下次再套用（見上），
            // 唔清走、唔好淨保留 remaining 嗰批。
        } else if remainingActions.isEmpty {
            defaults.removeObject(forKey: "widgetQueuedActionsJSON")
        } else if let data = try? JSONEncoder().encode(
            remainingActions),
                  let text = String(data: data, encoding: .utf8) {
            defaults.set(text, forKey: "widgetQueuedActionsJSON")
        }
        for learn in pendingLearns {
            FeatureStore.learn(
                merchant: learn.merchant, categoryRaw: learn.category,
                accountName: learn.account)
        }
        for tx in confirmedForAlerts {
            NotificationHelper.checkBudgetAndAnomaly(context: context, newTransaction: tx)
        }
    }

    struct QueuedAction: Encodable {
        var action: String
        var fingerprint: String
        // Round24：交易日期（epoch 秒），同 fingerprint 一齊做身份；
        // Optional 兼容舊排隊 JSON（冇日期就只喺唯一 match 先套用）。
        var date: Double? = nil
        // Round126：同指紋同秒第幾筆，Optional 兼容舊 queue。
        var occurrence: Int? = nil
    }

    /// Round18：背景入帳（捷徑 App Intent、Watch 快速記帳）之後即刻
    /// 刷新快照。以前只有 ContentView onAppear／onChange 先 update，
    /// app 冇開過嘅話 widget 待確認數同今日支出一直係舊數。
    @MainActor
    static func refreshFromStore() {
        let context = SharedModelContainer.shared.mainContext
        applyQueuedWidgetActions()
        // Round136 效能：figures 只用下面欄位。以前全欄 fetch，
        // 50k 筆連 rawMessage／receiptPhotoData 一齊 fault 入
        // 記憶體（捷徑背景入帳每次都行）。propertiesToFetch
        // 之外嘅欄位真係掂到先逐筆 fault，結果不變。
        var descriptor = FetchDescriptor<LedgerTransaction>()
        descriptor.propertiesToFetch = [
            \.createdAt, \.amountMinor, \.hkdMinor, \.currencyCode,
            \.directionRaw, \.merchant, \.categoryRaw,
            \.fingerprint, \.needsReview, \.statusRaw,
            \.ledgerName, \.customCategoryName, \.isTrashed
        ]
        // Round151：fetch 失敗唔可以當「冇交易」寫快照——
        // 以前跌做空陣列，update 將 widget／Watch 今日／
        // 本週／本月／待確認全部寫做 0，啱嘅快照俾一次
        // 暫時性讀取失敗洗走。讀唔到就保留舊快照唔郁。
        guard let transactions = try? context.fetch(descriptor) else {
            return
        }
        update(transactions: transactions)
    }
}

// Round83 fuzz5：排隊動作型別變體容錯解碼（同 widget
// 快照同一把尺）。以前 date 寫成字串／fingerprint 寫成
// 數字嗰筆成筆俾 FailableDecodable 丟棄，widget 已經
// 樂觀移除咗嗰筆，確認靜靜唔見。date 垃圾值用 -1
// 哨兵（queuedWidgetMatch 拒絕），唔跌返冇日期後備。
extension WidgetSnapshot.QueuedAction: Decodable {
    private enum CodingKeys: String, CodingKey {
        case action, fingerprint, date, occurrence
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        action = try Self.flexibleString(
            container, key: .action)
        fingerprint = try Self.flexibleString(
            container, key: .fingerprint)
        if container.contains(.date) {
            date = Self.flexibleDouble(container, key: .date)
                ?? -1
        } else {
            date = nil
        }
        // Round126：occurrence 垃圾值當冇（舊行為），
        // 負數夾做 nil 唔好亂揀筆。
        // Round140：型別變體（"1"／1.0／全形）同 widget
        // FlexibleSnapshotInt 同一把尺——以前淨認 Int，
        // 變體跌 nil，同指紋同秒兩筆當 ambiguous 成個
        // 排隊動作丟棄，widget 已樂觀移除嗰筆。
        if let value = Self.flexibleInt(
            container, key: .occurrence), value >= 0 {
            occurrence = value
        } else {
            occurrence = nil
        }
    }

    // Round255：排隊編號／日期地區數字映射
    // （widget FlexibleSnapshotInt Round251／
    // Double Round255 一早認）以前阿拉伯／
    // 波斯／泰文數字編號跌 nil、日期跌 -1
    // 哨兵，widget 已樂觀移除嗰筆確認唔見。
    private static func mappingRegionalDigits(
        _ raw: String
    ) -> String {
        var mapped = ""
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x0660...0x0669:
                mapped.append(String(scalar.value - 0x0660))
            case 0x06F0...0x06F9:
                mapped.append(String(scalar.value - 0x06F0))
            case 0x0966...0x096F:
                mapped.append(String(scalar.value - 0x0966))
            case 0x09E6...0x09EF:
                mapped.append(String(scalar.value - 0x09E6))
            case 0x0E50...0x0E59:
                mapped.append(String(scalar.value - 0x0E50))
// Round259：其餘地區數字（老撾／高棉／
            // 緬甸／藏文／蒙古文／印度各文／僧伽羅／
            // 數學／分段數字，MMK／KHR 金額日常寫法）
            // 以前認唔到——金額成行跳過／編號跌哨兵。
            case 0x0ED0...0x0ED9:
                mapped.append(String(scalar.value - 0x0ED0))
            case 0x17E0...0x17E9:
                mapped.append(String(scalar.value - 0x17E0))
            case 0x1040...0x1049:
                mapped.append(String(scalar.value - 0x1040))
            case 0x0F20...0x0F29:
                mapped.append(String(scalar.value - 0x0F20))
            case 0x1810...0x1819:
                mapped.append(String(scalar.value - 0x1810))
            case 0x0A66...0x0A6F:
                mapped.append(String(scalar.value - 0x0A66))
            case 0x0AE6...0x0AEF:
                mapped.append(String(scalar.value - 0x0AE6))
            case 0x0B66...0x0B6F:
                mapped.append(String(scalar.value - 0x0B66))
            case 0x0BE6...0x0BEF:
                mapped.append(String(scalar.value - 0x0BE6))
            case 0x0C66...0x0C6F:
                mapped.append(String(scalar.value - 0x0C66))
            case 0x0CE6...0x0CEF:
                mapped.append(String(scalar.value - 0x0CE6))
            case 0x0DE6...0x0DEF:
                mapped.append(String(scalar.value - 0x0DE6))
            case 0x1D7CE...0x1D7D7:
                mapped.append(String(scalar.value - 0x1D7CE))
            case 0x1D7D8...0x1D7E1:
                mapped.append(String(scalar.value - 0x1D7D8))
            case 0x1D7E2...0x1D7EB:
                mapped.append(String(scalar.value - 0x1D7E2))
            case 0x1D7EC...0x1D7F5:
                mapped.append(String(scalar.value - 0x1D7EC))
            case 0x1D7F6...0x1D7FF:
                mapped.append(String(scalar.value - 0x1D7F6))
            case 0x1FBF0...0x1FBF9:
                mapped.append(String(scalar.value - 0x1FBF0))
            case 0x066C:
                mapped.append(",")
            default:
                mapped.unicodeScalars.append(scalar)
            }
        }
        return mapped
    }

    private static func flexibleString(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) throws -> String {
        if let string = try? container.decode(
            String.self, forKey: key) {
            return string
        }
        // Round251：排隊字串欄 bool／非整數
        // 小數（備份 BackupFlexibleString／
        // widget FlexibleSnapshotString 一把
        // 尺）以前成筆排隊動作俾丟棄，widget
        // 已樂觀移除嗰筆確認靜靜唔見。
        if let bool = try? container.decode(
            Bool.self, forKey: key) {
            return bool ? "true" : "false"
        }
        if let int = try? container.decode(
            Int.self, forKey: key) {
            return String(int)
        }
        if let double = try? container.decode(
            Double.self, forKey: key),
           double.isFinite {
            if double == double.rounded(),
               double >= Double(Int.min),
               double < Double(Int.max) {
                return String(Int(double))
            }
            return String(double)
        }
        throw DecodingError.dataCorruptedError(
            forKey: key, in: container,
            debugDescription: "not a string")
    }

    private static func flexibleInt(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> Int? {
        if let int = try? container.decode(Int.self, forKey: key) {
            return int
        }
        if let double = try? container.decode(
            Double.self, forKey: key),
           double.isFinite, double == double.rounded(),
           double >= Double(Int.min),
           double < Double(Int.max) {
            return Int(double)
        }
        if let raw = try? container.decode(
            String.self, forKey: key) {
            // Round175：排隊日期／編號字串變體（夾零寬
            // 編號 "​１"）以前 Int／Double 解唔到跌 nil，
            // 同指紋同秒兩筆當 ambiguous 成個排隊動作
            // 丟棄。剝不可見先解，同 fingerprint 清洗
            // 同一把尺。
            // Round255：地區數字／撇號底線千分位
            // 同 widget FlexibleSnapshotInt 一把尺。
            let text = mappingRegionalDigits(LedgerSearch
                .strippingInvisibleFormatCharacters(raw))
                .folding(options: [.widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(
                    of: "(?<=\\d)['’_](?=\\d)", with: "",
                    options: .regularExpression)
                .replacingOccurrences(of: ",", with: "")
            if let int = Int(text) { return int }
            if let double = Double(text), double.isFinite,
               double == double.rounded(),
               double >= Double(Int.min),
               double < Double(Int.max) {
                return Int(double)
            }
        }
        return nil
    }

    private static func flexibleDouble(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> Double? {
        // Round179：排隊日期毫秒 epoch——其他工具轉手
        // defaults 將 date 寫成毫秒（1797000000000，
        // 備份日期一早認毫秒）以前照當秒，queuedWidgetMatch
        // 永遠對唔上交易日期，成個排隊確認俾丟棄，
        // widget 已樂觀移除嗰筆。毫秒範圍同秒範圍唔
        // 重疊（同備份 epoch 同一把尺 1e11），除返
        // 1000；正常秒數不變。
        func normalizedEpoch(_ value: Double) -> Double {
            // Round187：排隊日期微秒／納秒 epoch——
            // 其他工具轉手 defaults 將 date 寫成微秒
            // （1797000000000000）／納秒（Python／
            // JS 高精度時間戳）以前除 1000 當毫秒，
            // queuedWidgetMatch 永遠對唔上交易日期，
            // 成個排隊確認俾丟棄，widget 已樂觀移除
            // 嗰筆。秒／毫秒／微秒／納秒範圍唔重疊
            // （1e11／1e14／1e17 分界），逐級除返；
            // 正常秒數不變，垃圾照舊哨兵。
            if value >= 100_000_000_000_000_000 {
                return value / 1_000_000_000
            }
            if value >= 100_000_000_000_000 {
                return value / 1_000_000
            }
            return value >= 100_000_000_000
                ? value / 1000 : value
        }
        if let double = try? container.decode(
            Double.self, forKey: key), double.isFinite {
            return normalizedEpoch(double)
        }
        if let raw = try? container.decode(
            String.self, forKey: key),
           // Round175：排隊日期／編號字串變體（千分位
           // "1,797,000,000"／夾零寬 epoch，其他工具
           // 轉手 defaults 常見）以前 Double 解唔到，
           // date 跌 -1 哨兵成個排隊確認俾拒，widget
           // 已樂觀移除嗰筆。剝不可見＋去千分位先解；
           // 真垃圾值照舊 nil 跌哨兵唔估。
           let double = Double(mappingRegionalDigits(
               LedgerSearch
               .strippingInvisibleFormatCharacters(raw))
               .folding(options: [.widthInsensitive], locale: nil)
               .trimmingCharacters(
                   in: .whitespacesAndNewlines)
               .replacingOccurrences(
                   of: "(?<=\\d)['’_](?=\\d)", with: "",
                   options: .regularExpression)
               .replacingOccurrences(of: ",", with: "")),
           double.isFinite {
            return normalizedEpoch(double)
        }
        // Round183：排隊日期 ISO 字串（其他工具轉手
        // defaults 將 date 寫成 "2026-12-01T09:00:00
        // +08:00"／"2026-12-01 09:00:00"，備份日期
        // 一早認 ISO）以前 Double 解唔到跌 -1 哨兵，
        // 成個排隊確認俾拒，widget 已樂觀移除嗰筆。
        // ISO8601（連小數秒）先試，冇時區當香港時間；
        // 真垃圾照舊 nil 跌哨兵唔估。
        if let raw = try? container.decode(
            String.self, forKey: key) {
            // Round255：日期字串地區數字／全形
            // （widget FlexibleSnapshotDouble
            // 一把尺）以前格式表解唔到跌哨兵。
            let text = mappingRegionalDigits(LedgerSearch
                .strippingInvisibleFormatCharacters(raw))
                .folding(options: [.widthInsensitive],
                         locale: nil)
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [
                .withInternetDateTime,
                .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = fractional.date(from: text)
                ?? plain.date(from: text) {
                return date.timeIntervalSince1970
            }
            // Round191：排隊日期斜線寫法（其他工具
            // 轉手 defaults 將 date 寫成
            // "2026/12/01 09:00:00"，備份日期一早認
            // yyyy/MM/dd）以前格式表冇斜線，跌 -1
            // 哨兵成個排隊確認俾拒，widget 已樂觀
            // 移除嗰筆。冇時區當香港時間＋回讀驗證
            // 同上；真垃圾照舊哨兵。
            for format in ["yyyy-MM-dd HH:mm:ss",
                           "yyyy-MM-dd HH:mm",
                           "yyyy-MM-dd",
                           "yyyy/MM/dd HH:mm:ss",
                           "yyyy/MM/dd HH:mm",
                           "yyyy/MM/dd",
                           // Round195：排隊日期點號寫法
                           // （"2026.12.01 09:00:00"，其他
                           // 工具轉手 defaults；月結單／
                           // Ching 日期一早認 yyyy.MM.dd）
                           // 以前格式表冇點號，跌 -1 哨兵
                           // 成個排隊確認俾拒，widget 已
                           // 樂觀移除嗰筆。冇時區當香港
                           // 時間＋回讀驗證同上；真垃圾
                           // 照舊哨兵。
                           "yyyy.MM.dd HH:mm:ss",
                           "yyyy.MM.dd HH:mm",
                           "yyyy.MM.dd",
                           // Round199：排隊日期中文寫法
                           // （"2026年12月01日 09:00:00"，
                           // 其他工具轉手 defaults；月結
                           // 單／Ching 日期一早認
                           // yyyy年M月d日）以前格式表冇
                           // 中文，跌 -1 哨兵成個排隊確認
                           // 俾拒，widget 已樂觀移除嗰筆。
                           // 冇時區當香港時間＋回讀驗證
                           // 同上；真垃圾照舊哨兵。
                           "yyyy年MM月dd日 HH:mm:ss",
                           "yyyy年MM月dd日 HH:mm",
                           "yyyy年MM月dd日",
                           // Round203：排隊日期香港日／月／
                           // 年斜線寫法（"01/12/2026
                           // 09:00:00"，其他工具轉手
                           // defaults；月結單／Ching 日期
                           // 一早認 dd/MM/yyyy）以前格式表
                           // 得年行先，跌 -1 哨兵成個排隊
                           // 確認俾拒，widget 已樂觀移除嗰
                           // 筆。香港解法日行先（同月結單
                           // 一把尺，唔估美式），冇時區當
                           // 香港時間＋回讀驗證同上；
                           // 31/02/2026／真垃圾照舊哨兵。
                           "dd/MM/yyyy HH:mm:ss",
                           "dd/MM/yyyy HH:mm",
                           "dd/MM/yyyy",
                           // Round207：排隊日期香港日-月-年
                           // 橫線寫法（"01-12-2026
                           // 09:00:00"，其他工具轉手
                           // defaults；月結單／Ching 日期
                           // 一早認 dd-MM-yyyy）以前格式
                           // 表得年行先橫線，跌 -1 哨兵，
                           // 成個排隊確認俾拒，widget 已
                           // 樂觀移除嗰筆。香港解法日行先
                           // （唔估美式），冇時區當香港
                           // 時間＋回讀驗證同上；
                           // 31-02-2026／真垃圾照舊哨兵。
                           "dd-MM-yyyy HH:mm:ss",
                           "dd-MM-yyyy HH:mm",
                           "dd-MM-yyyy",
                           // Round211：排隊日期香港日.月.年
                           // 點號寫法（"01.12.2026
                           // 09:00:00"，其他工具轉手
                           // defaults；Ching 日期一早認
                           // dd.MM.yyyy）以前格式表得年行
                           // 先點號，跌 -1 哨兵，成個排隊
                           // 確認俾拒，widget 已樂觀移除
                           // 嗰筆。香港解法日行先（唔估
                           // 美式），冇時區當香港時間＋
                           // 回讀驗證同上；31.02.2026／
                           // 真垃圾照舊哨兵。
                           "dd.MM.yyyy HH:mm:ss",
                           "dd.MM.yyyy HH:mm",
                           "dd.MM.yyyy",
                           // Round215：排隊日期香港
                           // 日／月／兩位年斜線寫法
                           // （"01/12/26 09:00:00"，其他
                           // 工具轉手 defaults；月結單／
                           // Ching 日期一早認 dd/MM/yy）
                           // 以前格式表得四位年，跌 -1
                           // 哨兵成個排隊確認俾拒，widget
                           // 已樂觀移除嗰筆。香港解法日行
                           // 先（唔估美式），冇時區當香港
                           // 時間＋回讀驗證同上；
                           // 31/02/26／真垃圾照舊哨兵。
                           "dd/MM/yy HH:mm:ss",
                           "dd/MM/yy HH:mm",
                           "dd/MM/yy",
                           // Round219：排隊日期香港
                           // 日-月-兩位年橫線寫法
                           // （"01-12-26 09:00:00"，其他
                           // 工具轉手 defaults；dd-MM-yyyy
                           // 同 dd/MM/yy 一早認）以前格式
                           // 表得四位年橫線，跌 -1 哨兵，
                           // 成個排隊確認俾拒，widget 已
                           // 樂觀移除嗰筆。香港解法日行先
                           // （唔估美式），冇時區當香港
                           // 時間＋回讀驗證同上；
                           // 31-02-26／真垃圾照舊哨兵。
                           "dd-MM-yy HH:mm:ss",
                           "dd-MM-yy HH:mm",
                           "dd-MM-yy",
                           // Round223：排隊日期香港
                           // 日.月.兩位年點號寫法
                           // （"01.12.26 09:00:00"，其他
                           // 工具轉手 defaults；dd.MM.yyyy
                           // 同 dd/MM/yy 一早認）以前格式
                           // 表得四位年點號，跌 -1 哨兵成
                           // 個排隊確認俾拒，widget 已樂觀
                           // 移除嗰筆。香港解法日行先（唔估
                           // 美式），冇時區當香港時間＋回讀
                           // 驗證同上；31.02.26／真垃圾照舊
                           // 哨兵。
                           "dd.MM.yy HH:mm:ss",
                           "dd.MM.yy HH:mm",
                           "dd.MM.yy"] {
                let formatter = DateFormatter()
                formatter.locale = Locale(
                    identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(
                    identifier: "Asia/Hong_Kong")
                formatter.dateFormat = format
                formatter.isLenient = false
                // 回讀驗證：2026-02-31 唔好寬鬆變 3 月。
                if let date = formatter.date(from: text),
                   formatter.string(from: date) == text {
                    return date.timeIntervalSince1970
                }
            }
        }
        return nil
    }
}

// MARK: - 功能中心（設定入面）

struct FeatureCenterView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("featureSubscriptionsEnabled") private var featureSubscriptionsEnabled = true
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            List {
                Section(AppLanguage.text("自動化規則", "Automation Rules", code: appLanguage)) {
                    NavigationLink { AutoConfirmView() } label: {
                        Label(AppLanguage.text("自動確認規則", "Auto-Confirm Rules", code: appLanguage), systemImage: "checkmark.seal.fill")
                    }
                    NavigationLink { LearnedMerchantsView() } label: {
                        Label(AppLanguage.text("分類學習紀錄", "Learned Categories", code: appLanguage), systemImage: "brain.head.profile")
                    }
                    if FeatureVisibilityPolicy.showsRecurringEntry(subscriptionsEnabled: featureSubscriptionsEnabled) {
                        NavigationLink { RecurringRulesView() } label: {
                            Label(AppLanguage.text("訂閱 / 定期自動產生", "Subscriptions / Recurring", code: appLanguage), systemImage: "repeat.circle.fill")
                        }
                    }
                    NavigationLink { AlertSettingsView() } label: {
                        Label(AppLanguage.text("預算 / 異常提醒", "Budget / Anomaly Alerts", code: appLanguage), systemImage: "bell.badge.fill")
                    }
                }
                .listRowBackground(Theme.card)
                Section(AppLanguage.text("入帳方式", "Ways to Record", code: appLanguage)) {
                    NavigationLink { ReceiptOCRView() } label: {
                        Label(AppLanguage.text("收據影相 OCR 入帳", "Receipt Photo OCR", code: appLanguage), systemImage: "camera.viewfinder")
                    }
                    NavigationLink { VoiceEntryView() } label: {
                        Label(AppLanguage.text("語音入帳", "Voice Entry", code: appLanguage), systemImage: "mic.fill")
                    }
                    NavigationLink { StatementImportView() } label: {
                        Label(AppLanguage.text("匯入月結單 CSV / PDF", "Import Statement CSV / PDF", code: appLanguage), systemImage: "doc.text.fill")
                    }
                }
                .listRowBackground(Theme.card)
                Section(AppLanguage.text("財務工具", "Finance Tools", code: appLanguage)) {
                    NavigationLink { CardRulesView() } label: {
                        Label(AppLanguage.text("信用卡還款 / 回贈", "Credit Card Repayment / Cashback", code: appLanguage), systemImage: "creditcard.fill")
                    }
                    NavigationLink { SplitBillView() } label: {
                        Label(AppLanguage.text("AA 分帳", "Split Bill", code: appLanguage), systemImage: "person.2.fill")
                    }
                    NavigationLink { ForecastView() } label: {
                        Label(AppLanguage.text("現金流預測", "Cash Flow Forecast", code: appLanguage), systemImage: "chart.line.uptrend.xyaxis")
                    }
                    NavigationLink { SavingsGoalsView() } label: {
                        Label(AppLanguage.text("儲蓄目標", "Savings Goals", code: appLanguage), systemImage: "target")
                    }
                    NavigationLink { CurrencyView() } label: {
                        Label(AppLanguage.text("多貨幣換算", "Multi-Currency Conversion", code: appLanguage), systemImage: "dollarsign.arrow.circlepath")
                    }
                }
                .listRowBackground(Theme.card)
                Section(AppLanguage.text("資料同共享", "Data & Sharing", code: appLanguage)) {
                    NavigationLink { BackupView() } label: {
                        Label(AppLanguage.text("備份 / 還原 / 共享帳本", "Backup / Restore / Shared Ledger", code: appLanguage), systemImage: "externaldrive.fill")
                    }
                    NavigationLink { LedgersView() } label: {
                        Label(AppLanguage.text("多帳本", "Multiple Ledgers", code: appLanguage), systemImage: "books.vertical.fill")
                    }
                    NavigationLink { CustomCategoriesView() } label: {
                        Label(AppLanguage.text("自訂分類", "Custom Categories", code: appLanguage), systemImage: "square.grid.2x2.fill")
                    }
                    NavigationLink { SecurityView() } label: {
                        Label(AppLanguage.text("生物辨識鎖", "Biometric Lock", code: appLanguage), systemImage: "lock.shield.fill")
                    }
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(AppLanguage.text("全部功能", "All Features", code: appLanguage))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func featureForm<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
    ZStack {
        Theme.background.ignoresSafeArea()
        Form { content() }
            .scrollContentBackground(.hidden)
    }
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
}

// MARK: - 自動確認

struct AutoConfirmView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var thresholdText = ""
    @State private var trustedText = ""
    @State private var trusted: [String] = []
    @State private var thresholdFeedback = ""

    var body: some View {
        featureForm(title: AppLanguage.text("自動確認規則", "Auto-Confirm Rules", code: appLanguage)) {
            Section(AppLanguage.text("細額自動確認", "Small-Amount Auto-Confirm", code: appLanguage)) {
                Text(AppLanguage.text("金額細過或等於門檻嘅自動交易會直接入帳，唔入待確認（外幣按匯率折合港幣）。0 = 關閉。", "Auto transactions at or below the threshold go straight into the ledger without pending confirmation (foreign currency converted to HKD). 0 = off.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                HStack {
                    Text(AppLanguage.text("門檻（港幣）", "Threshold (HKD)", code: appLanguage))
                    Spacer()
                    TextField("0", text: $thresholdText)
                        .keyboardType(.decimalPad)
                        .accessibilityLabel(AppLanguage.text("自動確認門檻（港幣），0 係關閉", "Auto-confirm threshold (HKD), 0 is off", code: appLanguage))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 130)
                }
                Button(AppLanguage.text("儲存門檻", "Save Threshold", code: appLanguage)) {
                    // 經 parseAmountMinor 擋 inf／超長數字，唔俾門檻變無限大。
                    // Round24：打錯字唔可以靜靜雞變 0 關閉——講明冇儲存。
                    let trimmed = thresholdText
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed == "0" || trimmed.isEmpty {
                        FeatureStore.autoConfirmThresholdHKD = 0
                        thresholdText = "0"
                        thresholdFeedback = AppLanguage.text(
                            "已關閉細額自動確認。", "Small-amount auto-confirm is off.", code: appLanguage)
                    } else if let minor = SplitCalculator.parseAmountMinor(
                        thresholdText, currencyCode: "HKD") {
                        FeatureStore.autoConfirmThresholdHKD = Double(minor) / 100.0
                        thresholdText = FeatureStore.autoConfirmThresholdText(
                            FeatureStore.autoConfirmThresholdHKD)
                        thresholdFeedback = AppLanguage.text(
                            "已儲存門檻。", "Threshold saved.", code: appLanguage)
                    } else {
                        thresholdFeedback = AppLanguage.text(
                            "門檻唔係有效金額，冇儲存（原本門檻不變）。",
                            "That threshold is not a valid amount — not saved (previous threshold unchanged).",
                            code: appLanguage)
                    }
                }
                if !thresholdFeedback.isEmpty {
                    Text(thresholdFeedback)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("信任商戶（永遠自動確認）", "Trusted Merchants (Always Auto-Confirm)", code: appLanguage)) {
                ForEach(trusted, id: \.self) { name in
                    Text(DisplayNames.localized(name))
                }
                .onDelete { offsets in
                    trusted.remove(atOffsets: offsets)
                    FeatureStore.trustedMerchants = trusted
                }
                HStack {
                    TextField(AppLanguage.text("商戶名，例如 港鐵", "Merchant name, e.g. MTR", code: appLanguage), text: $trustedText)
                    Button(AppLanguage.text("新增", "Add", code: appLanguage)) {
                        // Round24：大小寫變體去重、「未知商戶」唔入清單。
                        if let name = FeatureStore.normalizedTrustedMerchant(
                            trustedText, existing: trusted) {
                            trusted.append(name)
                            FeatureStore.trustedMerchants = trusted
                        }
                        trustedText = ""
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            thresholdText = FeatureStore.autoConfirmThresholdText(FeatureStore.autoConfirmThresholdHKD)
            trusted = FeatureStore.trustedMerchants
        }
    }
}

struct LearnedMerchantsView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var map: [String: String] = [:]
    @State private var searchText = ""
    @State private var newMerchant = ""
    @State private var newCategoryRaw = "餐飲"
    // Round123 fuzz：預設戶口避開隱藏戶口，picker 唔出
    // 隱藏戶口（現值除外）——同交易編輯器同一把尺，唔好
    // 新規則指向隱藏戶口、自動入帳入完唔見。
    @State private var newAccount = AccountBalanceCalculator
        .defaultAccountName()
    @State private var editingMerchant: String? = nil
    @State private var editingCategoryRaw = "餐飲"
    @State private var editingAccount = "現金"

    private var accountOptions: [String] {
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts,
            preservingExact: [newAccount],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    private var categoryOptions: [String] {
        var options = ExpenseCategory.allCases.map { $0.rawValue }
        for custom in FeatureStore.customCategories where !options.contains(custom.name) {
            options.append(custom.name)
        }
        return options
    }

    private struct MerchantItem {
        var merchant: String
        var account: String
    }

    private struct MerchantGroup {
        var category: String
        var items: [MerchantItem]
    }

    private var groupedMerchants: [MerchantGroup] {
        var groups: [String: [MerchantItem]] = [:]
        for (key, value) in map {
            // Round37：只切第一個分隔符——戶口名本身有「|」
            // （learned() 一早咁切），以前呢度 components 全切，
            // 顯示／搜尋嘅戶口俾截斷成前半截。
            let parts = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let category = parts.first.map(String.init) ?? "其他"
            let account = parts.count > 1 ? String(parts[1]) : ""
            // Round25：同帳目搜尋同一套（多詞／全形／重音 folding），
            // 而且要搜到畫面顯示嘅戶口同中英分類／戶口名——以前
            // 搜戶口（明明每行都顯示）同英文名都搵唔到。
            if !LedgerSearch.matches(query: searchText, fields: [
                key, category, DisplayNames.english(category),
                account, DisplayNames.english(account),
            ]) {
                continue
            }
            groups[category, default: []].append(MerchantItem(merchant: key, account: account))
        }
        var result: [MerchantGroup] = []
        for category in groups.keys.sorted() {
            let items = (groups[category] ?? []).sorted { $0.merchant < $1.merchant }
            result.append(MerchantGroup(category: category, items: items))
        }
        return result
    }

    var body: some View {
        featureForm(title: AppLanguage.text("分類學習", "Learned Categories", code: appLanguage)) {
            Section {
                Text(AppLanguage.text("你編輯交易改分類/戶口之後，app 會記住商戶，下次自動入帳會用返。", "When you change a transaction's category or account, the app remembers the merchant and reuses it next time.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                TextField(AppLanguage.text("搜尋商戶或分類", "Search merchants or categories", code: appLanguage), text: $searchText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("自己加商戶規則", "Add Your Own Merchant Rule", code: appLanguage)) {
                TextField(AppLanguage.text("商戶名，例如 麥當勞", "Merchant name, e.g. McDonald's", code: appLanguage), text: $newMerchant)
                Picker(AppLanguage.text("分類", "Category", code: appLanguage), selection: $newCategoryRaw) {
                    ForEach(categoryOptions, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
                Picker(AppLanguage.text("戶口", "Account", code: appLanguage), selection: $newAccount) {
                    ForEach(accountOptions, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
                Button(AppLanguage.text("新增規則", "Add Rule", code: appLanguage)) {
                    let name = newMerchant.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        FeatureStore.learn(merchant: name, categoryRaw: newCategoryRaw, accountName: newAccount)
                        map = FeatureStore.learnedMap
                        newMerchant = ""
                    }
                }
                .disabled(newMerchant.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .listRowBackground(Theme.card)
            if groupedMerchants.isEmpty {
                Section {
                    // Round25：搜尋冇結果同真係未有紀錄要分開講——
                    // 以前搜唔到都話「未有學習紀錄」，用戶以為規則唔見晒。
                    if map.isEmpty {
                        Text(AppLanguage.text("未有學習紀錄。", "No learned merchants yet.", code: appLanguage))
                            .foregroundStyle(Theme.secondaryText)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(AppLanguage.text("搵唔到符合搜尋嘅商戶規則。", "No merchant rules match your search.", code: appLanguage))
                                .foregroundStyle(Theme.secondaryText)
                            Button(AppLanguage.text("清除搜尋", "Clear search", code: appLanguage)) {
                                searchText = ""
                            }
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            ForEach(groupedMerchants, id: \.category) { group in
                // v4.1.7：組標題加數量（例如「餐飲（3）」）。
                // Round25：英文介面組標題／戶口跟住譯（以前照出中文，
                // 同搜尋打英文對唔上）。
                Section(DisplayNames.localized(group.category) + "（\(group.items.count)）") {
                    ForEach(group.items, id: \.merchant) { item in
                        Button {
                            editingMerchant = item.merchant
                            let parts = (map[item.merchant] ?? "")
                                .split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                            editingCategoryRaw = parts.first.map(String.init) ?? group.category
                            editingAccount = parts.count > 1 ? String(parts[1]) : "現金"
                        } label: {
                            HStack {
                                Text(item.merchant)
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Text(DisplayNames.localized(item.account))
                                    .foregroundStyle(Theme.secondaryText)
                                Image(systemName: "chevron.right")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            map.removeValue(forKey: group.items[index].merchant)
                        }
                        FeatureStore.learnedMap = map
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .onAppear { map = FeatureStore.learnedMap }
        // v4.1.7：編輯改用對話框（商戶名稱＋分類＋戶口，底部刪除／取消／儲存）。
        .sheet(isPresented: Binding(get: { editingMerchant != nil }, set: { if !$0 { editingMerchant = nil } })) {
            if let editingMerchant = editingMerchant {
                MerchantRuleEditSheet(originalMerchant: editingMerchant, categoryRaw: editingCategoryRaw, account: editingAccount) {
                    map = FeatureStore.learnedMap
                    self.editingMerchant = nil
                }
            }
        }
    }
}

// MARK: - 商戶規則編輯對話框（v4.1.7）

struct MerchantRuleEditSheet: View {
    var originalMerchant: String
    var onDone: () -> Void
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var categoryRaw: String
    @State private var account: String

    // Round123 fuzz：隱藏戶口唔入 picker，規則現值就算
    // 隱藏都保留（唔好 picker 變空白、儲存靜靜改戶口）。
    private var accountOptions: [String] {
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts + [account],
            preservingExact: [account],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    private var categoryOptions: [String] {
        var options = ExpenseCategory.allCases.map { $0.rawValue }
        for custom in FeatureStore.customCategories where !options.contains(custom.name) {
            options.append(custom.name)
        }
        return options
    }

    init(originalMerchant: String, categoryRaw: String, account: String, onDone: @escaping () -> Void) {
        self.originalMerchant = originalMerchant
        self.onDone = onDone
        _name = State(initialValue: originalMerchant)
        _categoryRaw = State(initialValue: categoryRaw)
        _account = State(initialValue: account)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    Section(AppLanguage.text("商戶名稱", "Merchant name", code: appLanguage)) {
                        TextField(AppLanguage.text("商戶名，例如 麥當勞", "Merchant name, e.g. McDonald's", code: appLanguage), text: $name)
                    }
                    .listRowBackground(Theme.card)
                    Section(AppLanguage.text("分類", "Category", code: appLanguage)) {
                        Picker(AppLanguage.text("分類", "Category", code: appLanguage), selection: $categoryRaw) {
                            ForEach(categoryOptions, id: \.self) { option in
                                // Overnight round3：顯示名本地化，tag 保留原始值。
                                Text(DisplayNames.localized(option)).tag(option)
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                    Section(AppLanguage.text("戶口", "Account", code: appLanguage)) {
                        Picker(AppLanguage.text("戶口", "Account", code: appLanguage), selection: $account) {
                            ForEach(accountOptions, id: \.self) { option in
                                Text(DisplayNames.localized(option)).tag(option)
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                }
                .scrollContentBackground(.hidden)
                HStack(spacing: 12) {
                    Button(AppLanguage.text("刪除", "Delete", code: appLanguage), role: .destructive) {
                        FeatureStore.removeLearned(merchant: originalMerchant)
                        dismiss()
                        onDone()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.cardLight)
                    .foregroundStyle(Theme.expense)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                        dismiss()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.cardLight)
                    .foregroundStyle(Theme.text)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    Button(AppLanguage.text("儲存", "Save", code: appLanguage)) {
                        save()
                        dismiss()
                        onDone()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.accentFill)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(AppLanguage.text("編輯商戶規則", "Edit Merchant Rule", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLanguage.text("儲存", "Save", code: appLanguage)) { save(); dismiss(); onDone() }
                        .font(.headline)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let newName = name.trimmingCharacters(in: .whitespaces)
        guard !newName.isEmpty else { return }
        // 改咗商戶名就刪舊規則、寫新規則；淨係改分類／戶口就直接覆蓋。
        if newName != originalMerchant {
            FeatureStore.removeLearned(merchant: originalMerchant)
        }
        FeatureStore.learn(merchant: newName, categoryRaw: categoryRaw, accountName: account)
    }
}

// MARK: - 定期交易

struct RecurringRulesView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.modelContext) private var modelContext
    @State private var rules: [RecurringRule] = []
    @State private var merchant = ""
    @State private var amountText = ""
    @State private var dayText = "1"
    @State private var categoryRaw = "訂閱"
    // Round123 fuzz：信用卡隱藏咗就預設第一個未隱藏戶口。
    @State private var accountName = AccountBalanceCalculator
        .defaultAccountName(preferred: "信用卡")

    private var accountOptions: [String] {
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts,
            preservingExact: [accountName],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    var body: some View {
        featureForm(title: AppLanguage.text("定期自動產生", "Recurring Transactions", code: appLanguage)) {
            Section(AppLanguage.text("規則", "Rules", code: appLanguage)) {
                if rules.isEmpty {
                    Text(AppLanguage.text("未有規則。加咗之後，每月到指定日子開 app 就會自動產生一筆入待確認。", "No rules yet. Once added, opening the app on the set day each month will auto-create a pending transaction.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(rules) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.merchant)
                            Text(cycleLabel(rule) + " " + String(rule.dayOfMonth) + AppLanguage.text(" 號・", " ・ ", code: appLanguage) + DisplayNames.localized(rule.categoryRaw) + "・" + DisplayNames.localized(rule.accountName))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: rule.amountMinor, currencyCode: rule.currencyCode)))
                            .foregroundStyle(Theme.expense)
                    }
                }
                .onDelete { offsets in
                    // ContinuousRound7：頻率／到期日 sidecar 一齊清，
                    // 同其他刪除入口一致。
                    for index in offsets {
                        RecurringFrequencyStore.removeFrequency(for: rules[index])
                        SubscriptionRadarStore.setExpiryDate(nil, forRuleID: rules[index].id)
                    }
                    rules.remove(atOffsets: offsets)
                    FeatureStore.recurringRules = rules
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("新增規則", "Add Rule", code: appLanguage)) {
                TextField(AppLanguage.text("名稱，例如 Netflix", "Name, e.g. Netflix", code: appLanguage), text: $merchant)
                TextField(AppLanguage.text("金額（港幣）", "Amount (HKD)", code: appLanguage), text: $amountText)
                    .keyboardType(.decimalPad)
                TextField(AppLanguage.text("每月幾號（1-28）", "Day of month (1-28)", code: appLanguage), text: $dayText)
                    .keyboardType(.numberPad)
                Picker(AppLanguage.text("分類", "Category", code: appLanguage), selection: $categoryRaw) {
                    ForEach(ExpenseCategory.allCases) { category in
                        Text(category.localizedLabel).tag(category.rawValue)
                    }
                }
                Picker(AppLanguage.text("戶口", "Account", code: appLanguage), selection: $accountName) {
                    ForEach(accountOptions, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
                Button(AppLanguage.text("新增", "Add", code: appLanguage)) { addRule() }
                    .disabled(LedgerSearch.strippingInvisibleFormatCharacters(merchant).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || SplitCalculator.parseAmountMinor(amountText, currencyCode: "HKD") == nil)
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { rules = FeatureStore.recurringRules }
    }

    private func cycleLabel(_ rule: RecurringRule) -> String {
        switch rule.normalizedFrequencyRaw {
        case "bimonthly": return AppLanguage.text("每兩個月", "Every 2 months, day", code: appLanguage)
        case "yearly": return AppLanguage.text("每年", "Yearly, day", code: appLanguage)
        case "weekly": return AppLanguage.text("每週", "Weekly, day", code: appLanguage)
        case "daily": return AppLanguage.text("每日", "Daily, day", code: appLanguage)
        default: return AppLanguage.text("每月", "Monthly, day", code: appLanguage)
        }
    }

    private func addRule() {
        // 經 parseAmountMinor 擋 inf／超長數字貼上令 Int() crash。
        guard let amountMinor = SplitCalculator.parseAmountMinor(amountText, currencyCode: "HKD") else { return }
        // Round51：淨零寬商戶名以前入到規則；全形日子
        // 「２８」Int() 認唔到跌做 1 號。
        guard !LedgerSearch.strippingInvisibleFormatCharacters(merchant)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        // Round75 fuzz4：「28號」／「每月28日」貼上以前 Int()
        // 認唔到跌做 1 號，扣款日靜靜雞錯。抽第一組數字。
        let dayTextFolded = dayText.folding(
            options: [.widthInsensitive], locale: nil)
        let dayDigits = dayTextFolded.components(
            separatedBy: CharacterSet.decimalDigits.inverted)
            .first { !$0.isEmpty } ?? ""
        let day = min(max(Int(dayDigits) ?? 1, 1), 28)
        var newRule = RecurringRule(
            merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            amountMinor: amountMinor,
            categoryRaw: categoryRaw,
            accountName: accountName,
            dayOfMonth: day
        )
        newRule.anchorDay = day
        rules.append(newRule)
        FeatureStore.recurringRules = rules
        RecurringGenerator.generateDue(context: modelContext)
        merchant = ""
        amountText = ""
    }
}

// MARK: - 提醒設定

struct AlertSettingsView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("monthlyBudgetHKD") private var budgetHKD: Double = 0
    // v4.1.7：超支提醒開關由設定頁搬入嚟（顯示與功能 → 預算提示）。
    @AppStorage("overBudgetAlertsEnabled") private var overBudgetAlertsEnabled = true
    @State private var budgetText = ""
    @State private var anomalyText = ""
    @State private var message = ""
    // Round3：分類預算輸入（分類 rawValue → 港幣文字），跟下面儲存掣一齊存。
    @State private var categoryBudgetTexts: [String: String] = [:]

    var body: some View {
        featureForm(title: AppLanguage.text("預算 / 異常提醒", "Budget / Anomaly Alerts", code: appLanguage)) {
            Section(AppLanguage.text("超支提醒", "Over-budget alerts", code: appLanguage)) {
                Toggle(AppLanguage.text("超支提醒", "Over-budget alerts", code: appLanguage), isOn: $overBudgetAlertsEnabled)
                Text(AppLanguage.text("開咗先會喺超出預算嗰陣彈本機通知。", "Only alerts you on-device when you go over budget."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("每月預算", "Monthly Budget", code: appLanguage)) {
                TextField(AppLanguage.text("預算（港幣）", "Budget (HKD)", code: appLanguage), text: $budgetText)
                    .keyboardType(.decimalPad)
                Text(AppLanguage.text("支出去到預算 80% 同超支嗰陣會彈本機通知。", "You'll get a local notification when spending reaches 80% of budget and when it goes over.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            CategoryBudgetSettingsSection(texts: $categoryBudgetTexts, appLanguage: appLanguage)
            Section(AppLanguage.text("異常消費", "Unusual Spending", code: appLanguage)) {
                TextField(AppLanguage.text("單筆門檻（港幣）", "Single-transaction threshold (HKD)", code: appLanguage), text: $anomalyText)
                    .keyboardType(.decimalPad)
                Text(AppLanguage.text("單筆支出達到或大過門檻會即刻提醒核對（外幣折合港幣）。", "You'll be alerted right away to check any single expense at or above this amount (foreign currency converted to HKD).", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section {
                Button(AppLanguage.text("儲存並開啟通知權限", "Save & Enable Notifications", code: appLanguage)) {
                    // 經 parseAmountMinor 擋 inf／超長數字，唔俾預算／門檻變無限大。
                    budgetHKD = Double(SplitCalculator.parseAmountMinor(budgetText, currencyCode: "HKD") ?? 0) / 100.0
                    CategoryBudgetStore.save(
                        CategoryBudgetStore.budgets(fromTexts: categoryBudgetTexts))
                    if let minor = SplitCalculator.parseAmountMinor(anomalyText, currencyCode: "HKD") {
                        FeatureStore.anomalyThresholdHKD = Double(minor) / 100.0
                    }
                    NotificationHelper.requestAuthorization()
                    NotificationHelper.refreshCardReminders()
                    message = AppLanguage.text("已儲存。通知權限如果之前拒絕咗，要去系統設定開啟。", "Saved. If you previously declined notifications, enable them in System Settings.", code: appLanguage)
                }
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            budgetText = budgetHKD > 0 ? String(format: "%.0f", budgetHKD) : ""
            categoryBudgetTexts = CategoryBudgetStore.texts(from: CategoryBudgetStore.budgets())
            anomalyText = String(format: "%.0f", FeatureStore.anomalyThresholdHKD)
        }
    }
}

// MARK: - 信用卡 / 回贈

struct CardRulesView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var cards: [CardRule] = []
    @State private var cardAccountMap: [String: String] = [:]
    @State private var newLast4 = ""
    // Round123 fuzz：信用卡隱藏咗就預設第一個未隱藏戶口；
    // 撳現有對應嗰陣現值（就算隱藏）picker 照保留。
    @State private var newCardAccount = AccountBalanceCalculator
        .defaultAccountName(preferred: "信用卡")

    private var cardAccountOptions: [String] {
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts + [newCardAccount],
            preservingExact: [newCardAccount],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }
    @State private var name = ""
    @State private var statementText = "1"
    @State private var dueText = "21"
    @State private var cashbackText = ""

    // v4.1.6：只計目前帳本嘅交易，唔計其他帳本。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    // v4.1.4：回贈按逐筆交易原貨幣換算做顯示貨幣先加總，唔再當全部係港幣。
    private var totalCashback: Int {
        // Overnight round22：飽和加法（round8 剩餘 += 聚合）。
        ledgerTransactions.filter { $0.status == .confirmed }.reduce(0) {
            FeatureStore.saturatingAddMinor(
                $0, FeatureStore.convertedMinor(
                    amountMinor: $1.cashbackMinor,
                    currencyCode: $1.currencyCode))
        }
    }

    var body: some View {
        featureForm(title: AppLanguage.text("信用卡還款 / 回贈", "Credit Card Repayment / Cashback", code: appLanguage)) {
            Section(AppLanguage.text("回贈總覽", "Cashback Overview", code: appLanguage)) {
                Text(AppLanguage.text("已記錄回贈：", "Cashback recorded: ", code: appLanguage) + FeatureStore.maskedBalanceText(totalCashback))
                Text(AppLanguage.text("回贈率設定好之後，新交易入帳會按戶口名配對卡名計算回贈。", "Once cashback rates are set, new transactions earn cashback by matching the account name to the card name.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("我嘅卡", "My Cards", code: appLanguage)) {
                ForEach(cards) { card in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(DisplayNames.localized(card.name))
                        Text(AppLanguage.text("截數每月 ", "Statement day ", code: appLanguage) + String(card.statementDay) + AppLanguage.text(" 號・還款每月 ", " ・ Payment due day ", code: appLanguage) + String(card.dueDay) + AppLanguage.text(" 號・回贈 ", " ・ Cashback ", code: appLanguage) + String(format: "%.2f%%", card.cashbackPercent))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                        Text(AppLanguage.text("本月支出：", "This month's spending: ", code: appLanguage) + FeatureStore.maskedBalanceText(monthSpend(cardName: card.name)))
                            .font(.caption)
                            .foregroundStyle(Theme.expense)
                    }
                }
                .onDelete { offsets in
                    cards.remove(atOffsets: offsets)
                    FeatureStore.cardRules = cards
                    NotificationHelper.refreshCardReminders()
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("卡片對應（卡尾號 → 戶口）", "Card Mapping (Last 4 Digits → Account)", code: appLanguage)) {
                Text(AppLanguage.text("收到銀行訊息嗰陣，app 會用卡尾號搵返對應戶口入帳。", "When a bank message arrives, the app uses the card's last 4 digits to find the matching account.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if cardAccountMap.isEmpty {
                    Text(AppLanguage.text("未有對應。", "No mappings yet.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(cardAccountMap.keys.sorted()), id: \.self) { last4 in
                    Button {
                        newLast4 = last4
                        newCardAccount = cardAccountMap[last4] ?? "信用卡"
                    } label: {
                        HStack {
                            Text(AppLanguage.text("尾號 ", "Last 4 digits ", code: appLanguage) + last4)
                                .foregroundStyle(Theme.text)
                            Text("→")
                                .foregroundStyle(Theme.secondaryText)
                            Text(cardAccountMap[last4] ?? "")
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    let keys = Array(cardAccountMap.keys.sorted())
                    for index in offsets {
                        cardAccountMap.removeValue(forKey: keys[index])
                    }
                    FeatureStore.cardAccountMap = cardAccountMap
                }
                TextField(AppLanguage.text("卡尾號 4 位，例如 1234", "Last 4 digits, e.g. 1234", code: appLanguage), text: $newLast4)
                    .keyboardType(.numberPad)
                Picker(AppLanguage.text("對應戶口", "Linked Account", code: appLanguage), selection: $newCardAccount) {
                    ForEach(cardAccountOptions, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
                Button(cardAccountMap[newLast4] == nil ? AppLanguage.text("新增對應", "Add Mapping", code: appLanguage) : AppLanguage.text("更新對應", "Update Mapping", code: appLanguage)) {
                    let last4 = newLast4.trimmingCharacters(in: .whitespaces)
                    if last4.count == 4 {
                        cardAccountMap[last4] = newCardAccount
                        FeatureStore.cardAccountMap = cardAccountMap
                        newLast4 = ""
                    }
                }
                .disabled(newLast4.trimmingCharacters(in: .whitespaces).count != 4)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("新增卡", "Add Card", code: appLanguage)) {
                TextField(AppLanguage.text("卡名（要同戶口名一樣先配對到）", "Card name (must match the account name to pair)", code: appLanguage), text: $name)
                TextField(AppLanguage.text("截數日（1-28）", "Statement day (1-28)", code: appLanguage), text: $statementText)
                    .keyboardType(.numberPad)
                TextField(AppLanguage.text("還款日（1-28）", "Payment due day (1-28)", code: appLanguage), text: $dueText)
                    .keyboardType(.numberPad)
                TextField(AppLanguage.text("回贈率 %，例如 2", "Cashback %, e.g. 2", code: appLanguage), text: $cashbackText)
                    .keyboardType(.decimalPad)
                Button(AppLanguage.text("新增並設定提醒", "Add Card & Set Reminder", code: appLanguage)) { addCard() }
                    // Overnight round17：全空白卡名以前撳得到，
                    // 提醒／banner 出空白名又配對唔到戶口。
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { cards = FeatureStore.cardRules; cardAccountMap = FeatureStore.cardAccountMap }
    }

    // v4.1.4：唔再只計 HKD，外幣按匯率換算做顯示貨幣計入。
    private func monthSpend(cardName: String) -> Int {
        let month = LedgerFormat.month(byAdding: 0, to: Date())
        return ledgerTransactions
            .filter { AccountBalanceCalculator.matchesAccount($0.accountName, cardName) && $0.status == .confirmed && $0.direction == .expense && LedgerFormat.isSameMonth($0.createdAt, as: month) }
            .reduce(0) {
                FeatureStore.saturatingAddMinor(
                    $0, FeatureStore.convertedMinor(for: $1))
            }
    }

    private func addCard() {
        let parsedCashback = Double(cashbackText) ?? 0
        cards.append(CardRule(
            // Overnight round17：padded 卡名（" 信用卡 "）配對唔到
            // 戶口、英文介面又譯唔到，存入前 trim。
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            statementDay: min(max(Int(statementText) ?? 1, 1), 28),
            dueDay: min(max(Int(dueText) ?? 21, 1), 28),
            cashbackPercent: parsedCashback.isFinite && parsedCashback > 0 ? parsedCashback : 0
        ))
        FeatureStore.cardRules = cards
        NotificationHelper.requestAuthorization()
        NotificationHelper.refreshCardReminders()
        name = ""
        cashbackText = ""
    }
}

// MARK: - AA 分帳

struct SplitBillView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("hideBalances") private var hideBalances = false
    @State private var merchant = ""
    @State private var totalText = ""
    @State private var peopleText = "2"
    @State private var namesText = ""
    @State private var message = ""
    // Round17：以前 AA 一律入餐飲＋現金——家庭 AA 交租／水電／買餸
    // 全部變餐飲，PayMe／信用卡俾嘅又扣錯現金結餘。俾用戶揀。
    @State private var categoryRaw = ExpenseCategory.dining.rawValue
    // Round123 fuzz：現金隱藏咗就預設第一個未隱藏戶口。
    @State private var accountName = AccountBalanceCalculator
        .defaultAccountName()

    // v4.1.6：只計目前帳本嘅交易，唔計其他帳本。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    private var splits: [LedgerTransaction] {
        ledgerTransactions.filter { !$0.splitInfo.isEmpty }
    }

    // Round8：付款戶口要包括自訂戶口（同編輯器一致），
    // 以前 AA 用自訂戶口俾錢只能揀預設、扣錯結餘。
    private var accountOptions: [String] {
        // Round123 fuzz：按身份去重＋隱藏戶口唔入 picker
        // （現值除外），同交易編輯器同一把尺——以前 exact
        // 去重出別名重複行，隱藏戶口照揀到入帳唔見。
        AccountBalanceCalculator.deduplicatedAccountOptions(
            AccountBalanceCalculator.presetAccounts
                + (UserDefaults.standard
                    .stringArray(forKey: "customAccounts") ?? []),
            preservingExact: [accountName],
            hiddenAccounts: FeatureStore.hiddenAccounts)
    }

    var body: some View {
        featureForm(title: AppLanguage.text("AA 分帳", "Split Bill", code: appLanguage)) {
            Section(AppLanguage.text("新增分帳", "New Split", code: appLanguage)) {
                TextField(AppLanguage.text("項目，例如 同朋友食飯", "Item, e.g. dinner with friends", code: appLanguage), text: $merchant)
                TextField(AppLanguage.text("總額（港幣）", "Total (HKD)", code: appLanguage), text: $totalText)
                    .keyboardType(.decimalPad)
                TextField(AppLanguage.text("人數（包括你）", "Number of people (including you)", code: appLanguage), text: $peopleText)
                    .keyboardType(.numberPad)
                TextField(AppLanguage.text("朋友名（逗號／頓號分隔，可選）", "Friends' names (comma-separated, optional)", code: appLanguage), text: $namesText)
                Picker(AppLanguage.text("分類", "Category", code: appLanguage), selection: $categoryRaw) {
                    ForEach(ExpenseCategory.allCases.filter { $0 != .salary }) { category in
                        Text(category.localizedLabel).tag(category.rawValue)
                    }
                }
                Picker(AppLanguage.text("付款戶口", "Paid from", code: appLanguage), selection: $accountName) {
                    ForEach(accountOptions, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
                Button(AppLanguage.text("入帳（你嗰份入支出，其餘記應收）", "Record (your share as expense, the rest as owed to you)", code: appLanguage)) { addSplit() }
                    .disabled(merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || SplitCalculator.parseAmountMinor(totalText, currencyCode: "HKD") == nil)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("分帳紀錄", "Split History", code: appLanguage)) {
                if splits.isEmpty {
                    Text(AppLanguage.text("未有分帳紀錄。", "No splits yet.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(splits) { transaction in
                    VStack(alignment: .leading, spacing: 2) {
                        // v4.1.4：金額經 maskedBalanceText 遮住；splitInfo 係已拼好嘅字串，用 maskedText 遮入面嘅金額。
                        Text(FeatureStore.maskedText(transaction.merchant) + " " + (hideBalances ? "****" : transaction.formattedAmount)) // Round131
                        Text(FeatureStore.maskedText(transaction.splitInfo))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        // Round133：AA 分帳凍結頂欄入帳——以前得表單入面嗰粒
        // 掣，分帳紀錄長／鍵盤彈起嗰陣捲走咗要碌返上去先入到。
        // 同表單掣同一動作／disabled 條件（人數唔啱照撳得，
        // 出訊息俾用戶改，同下面一致）。
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(AppLanguage.text("入帳", "Record", code: appLanguage)) {
                    addSplit()
                }
                .font(.headline)
                .disabled(merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || SplitCalculator.parseAmountMinor(totalText, currencyCode: "HKD") == nil)
                .accessibilityLabel(AppLanguage.text("入帳（你嗰份入支出，其餘記應收）", "Record (your share as expense, the rest as owed to you)", code: appLanguage))
            }
        }
    }

    private func addSplit() {
        // 經 parseAmountMinor 擋 inf／超長數字；餘數由自己嗰份包底。
        guard let totalMinor = SplitCalculator.parseAmountMinor(totalText, currencyCode: "HKD") else { return }
        // Round17：人數唔再靜靜雞 max(…,2)——打錯「0」「abc」「9999」
        // 以前會當 2 人或者開超大陣列入錯帳，而家講明俾用戶改。
        guard let people = SplitCalculator.parsePeople(peopleText),
              let split = SplitCalculator.aaSplit(totalMinor: totalMinor, people: people) else {
            message = AppLanguage.text(
                "人數要係 2 至 \(SplitCalculator.maxAAPeople) 之間（包括你）。",
                "Number of people must be between 2 and \(SplitCalculator.maxAAPeople) (including you).",
                code: appLanguage)
            return
        }
        let parsedNames = SplitCalculator.parseSplitNames(namesText)
        if parsedNames.count > people - 1 {
            message = AppLanguage.text(
                "填咗 \(parsedNames.count) 個名，但除你之外得 \(people - 1) 人——改返人數或者名單先入帳。",
                "You listed \(parsedNames.count) names but there are only \(people - 1) other people — fix the count or the names first.",
                code: appLanguage)
            return
        }
        let shareMinor = split.ownShareMinor
        let owedMinor = split.owedMinor
        // 逐人欠款：名唔夠就用「朋友」補位，每份金額逐個寫明，
        // 家庭 AA（阿媽欠幾多、阿爸欠幾多）唔使再心算。
        let friendLabel = AppLanguage.text("朋友", "Friend", code: appLanguage)
        let names = parsedNames + Array(repeating: friendLabel,
                                        count: people - 1 - parsedNames.count)
        let transaction = LedgerTransaction(
            amountMinor: shareMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            category: ExpenseCategory(rawValue: categoryRaw) ?? .dining,
            fingerprint: "split-" + UUID().uuidString,
            source: .manual,
            status: .confirmed,
            accountName: accountName,
            // Round8：備註跟入帳嗰陣嘅語言，英文介面唔好寫中文備註。
            note: AppLanguage.text("AA 分帳", "Split bill", code: appLanguage)
        )
        transaction.ledgerName = FeatureStore.currentLedger
        // Round8：信用卡俾 AA 都要有回贈，同手動支出一致。
        transaction.cashbackMinor = CashbackHelper.cashbackMinor(for: transaction)
        // v4.1.4：分帳總額以港幣輸入，換算做顯示貨幣先儲存；
        // 注意：splitInfo 存唔遮嘅金額（顯示嗰陣先經 maskedText 遮），唔好將「****」寫入資料。
        let displayTotal = LedgerFormat.display(FeatureStore.convertedMinor(amountMinor: totalMinor, currencyCode: "HKD"))
        let displayShare = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: shareMinor, currencyCode: "HKD"))
        let displayOwedMasked = FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: owedMinor, currencyCode: "HKD"))
        let perPerson = zip(names, split.sharesMinor.dropFirst()).map { name, share in
            name + AppLanguage.text(" 欠你 ", " owes you ", code: appLanguage)
                + LedgerFormat.display(FeatureStore.convertedMinor(amountMinor: share, currencyCode: "HKD"))
        }.joined(separator: AppLanguage.text("、", ", ", code: appLanguage))
        transaction.splitInfo = AppLanguage.text("總額 ", "Total ", code: appLanguage) + displayTotal + "・" + String(people) + AppLanguage.text(" 人・", " people・", code: appLanguage) + perPerson
        modelContext.insert(transaction)
        do {
            try modelContext.save()
        } catch {
            // Round21：儲存失敗唔好報已入帳兼清走輸入欄。
            modelContext.rollback()
            message = UserFacingError.message(.save, code: appLanguage)
            return
        }
        message = AppLanguage.text("已入帳，你嗰份 ", "Recorded. Your share ", code: appLanguage) + displayShare + AppLanguage.text("，其他人合共欠你 ", ", others owe you ", code: appLanguage) + displayOwedMasked + AppLanguage.text("。", ".", code: appLanguage)
        merchant = ""
        totalText = ""
        namesText = ""
    }
}

// MARK: - 現金流預測

struct ForecastView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]

    private var forecastLines: [String] {
        var lines: [String] = []
        // 純邏輯喺 ForecastCalculator：過去 3 個月平均做底，
        // 今月已支加今個月未到期定期全額（round45，唔再將
        // 每月等值成份加落已支雙重計算），只計目前帳本。
        let summary = ForecastCalculator.summary(
            transactions: transactions,
            recurringRules: FeatureStore.recurringRules,
            ledgerName: currentLedger)
        // 上面嘅平均數／今個月數已經係顯示貨幣 minor，直接經 maskedBalanceText 顯示，
        // 唔好再經 convertedMinor 換算多次；隱藏結餘開咗就變「****」。
        lines.append(AppLanguage.text("過去 3 個月平均收入：", "Average income (past 3 months): ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.averageIncomeMinor))
        lines.append(AppLanguage.text("過去 3 個月平均支出：", "Average expenses (past 3 months): ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.averageExpenseMinor))
        lines.append(AppLanguage.text("每月定期支出合計：", "Monthly recurring expenses: ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.recurringMonthlyMinor))
        lines.append(AppLanguage.text("今個月已支出：", "Spent so far this month: ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.currentExpenseMinor))
        // v4.1.195：現結餘係月尾預測嘅底（期初＋已確認），
        // 出埋嚟用戶先對得返戶口頁淨資產。
        lines.append(AppLanguage.text("現時結餘（期初加已確認）：", "Current balance (opening + confirmed): ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.currentBalanceMinor))
        if summary.remainingRecurringExpenseMinor > 0 {
            lines.append(AppLanguage.text("今個月仲有定期支出未扣：", "Recurring expenses still due this month: ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.remainingRecurringExpenseMinor))
        }
        if summary.remainingRecurringIncomeMinor > 0 {
            lines.append(AppLanguage.text("今個月仲有定期收入未入（例如未出糧）：", "Recurring income still due this month (e.g. salary): ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.remainingRecurringIncomeMinor))
        }
        if summary.duePendingExpenseMinor != 0
            || summary.duePendingIncomeMinor != 0 {
            lines.append(AppLanguage.text("到期／今個月到期嘅待確認（收入 ", "Due pending items (income ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.duePendingIncomeMinor) + AppLanguage.text("、支出 ", ", expenses ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.duePendingExpenseMinor) + AppLanguage.text("）已計入預測，確認咗先會郁現結餘。", ") are included in the forecast; they move your balance once confirmed.", code: appLanguage))
        }
        lines.append(AppLanguage.text("預測今個月總支出約：", "Predicted total spending this month: ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.predictedExpenseMinor))
        lines.append(AppLanguage.text("預測月尾結餘約：", "Predicted end-of-month balance: ", code: appLanguage) + FeatureStore.maskedBalanceText(summary.predictedBalanceMinor))
        if summary.predictedBalanceMinor < 0 {
            lines.append(AppLanguage.text("預測會入不敷支，建議減少非必要支出或者調整預算。", "Forecast shows spending may exceed income. Consider cutting non-essential spending or adjusting your budget.", code: appLanguage))
        }
        return lines
    }

    var body: some View {
        featureForm(title: AppLanguage.text("現金流預測", "Cash Flow Forecast", code: appLanguage)) {
            Section(AppLanguage.text("預測（本機計算）", "Forecast (calculated on-device)", code: appLanguage)) {
                ForEach(forecastLines, id: \.self) { line in
                    Text(line)
                }
                Text(AppLanguage.text("月尾結餘以現時結餘做底，加過去 3 個月平均、未到期定期同到期待確認推算，只供參考。暫停咗嘅定期同隱藏戶口唔計。", "End-of-month balance starts from your current balance, plus past-3-month averages, recurring items still due and due pending items. For reference only. Paused recurring rules and hidden accounts are excluded.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
    }
}

// MARK: - 儲蓄目標

struct SavingsGoalsView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var goals: [SavingsGoal] = []
    @State private var name = ""
    @State private var targetText = ""
    @State private var addText: [String: String] = [:]

    var body: some View {
        featureForm(title: AppLanguage.text("儲蓄目標", "Savings Goals", code: appLanguage)) {
            Section(AppLanguage.text("目標", "Goals", code: appLanguage)) {
                if goals.isEmpty {
                    Text(AppLanguage.text("未有目標。", "No goals yet.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(goals) { goal in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(goal.name)
                            Spacer()
                            // v4.1.4：儲蓄目標以港幣儲存，換算做顯示貨幣顯示；隱藏結餘開咗就遮住。
                            Text(FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: goal.savedMinor, currencyCode: "HKD")) + " / " + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: goal.targetMinor, currencyCode: "HKD")))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        ProgressView(value: goal.progressFraction)
                            .tint(Theme.accent)
                            .accessibilityLabel(AppLanguage.text("\(goal.name) 儲蓄進度", "\(goal.name) savings progress", code: appLanguage))
                            .accessibilityValue(AppLanguage.text("已儲 \(Int((goal.progressFraction * 100).rounded()))%", "\(Int((goal.progressFraction * 100).rounded()))% saved", code: appLanguage))
                        HStack {
                            TextField(AppLanguage.text("存入金額", "Amount to deposit", code: appLanguage), text: binding(for: goal.id))
                                .keyboardType(.decimalPad)
                            Button(AppLanguage.text("存入", "Deposit", code: appLanguage)) { deposit(goalID: goal.id) }
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                .onDelete { offsets in
                    goals.remove(atOffsets: offsets)
                    FeatureStore.savingsGoals = goals
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("新增目標", "New Goal", code: appLanguage)) {
                TextField(AppLanguage.text("名稱，例如 旅行基金", "Name, e.g. Travel Fund", code: appLanguage), text: $name)
                TextField(AppLanguage.text("目標金額（港幣）", "Target amount (HKD)", code: appLanguage), text: $targetText)
                    .keyboardType(.decimalPad)
                Button(AppLanguage.text("新增", "Add", code: appLanguage)) {
                    // 經 parseAmountMinor 擋 inf／超長數字。
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let targetMinor = SplitCalculator.parseAmountMinor(targetText, currencyCode: "HKD"),
                          !trimmedName.isEmpty else { return }
                    goals.append(SavingsGoal(name: trimmedName, targetMinor: targetMinor))
                    FeatureStore.savingsGoals = goals
                    name = ""
                    targetText = ""
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear { goals = FeatureStore.savingsGoals }
    }

    private func binding(for id: String) -> Binding<String> {
        Binding(
            get: { addText[id] ?? "" },
            set: { addText[id] = $0 }
        )
    }

    private func deposit(goalID: String) {
        guard let amountMinor = SplitCalculator.parseAmountMinor(addText[goalID] ?? "", currencyCode: "HKD") else { return }
        for index in goals.indices where goals[index].id == goalID {
            // Round136 溢位：savedMinor 嚟自損壞備份可以係
            // Int.max，+= 直接 overflow crash。飽和加，
            // 正常金額結果不變。
            goals[index].savedMinor = FeatureStore
                .saturatingAddMinor(goals[index].savedMinor, amountMinor)
        }
        FeatureStore.savingsGoals = goals
        addText[goalID] = ""
    }
}

// MARK: - 多貨幣

struct CurrencyView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("hideBalances") private var hideBalances = false
    // v4.1.7：顯示貨幣由設定頁搬入嚟（記帳 → 貨幣）。
    @AppStorage("displayCurrency") private var displayCurrency = "HKD"
    @State private var rates: [String: Double] = [:]
    @State private var message = ""

    private let codes = ["USD", "JPY", "KRW", "THB", "TWD", "CNY", "EUR", "GBP"]

    // v4.1.6：只計目前帳本嘅交易，唔計其他帳本。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    var body: some View {
        featureForm(title: AppLanguage.text("多貨幣換算", "Multi-Currency Conversion", code: appLanguage)) {
            Section(AppLanguage.text("顯示貨幣", "Display currency", code: appLanguage)) {
                Picker(AppLanguage.text("顯示貨幣", "Display currency", code: appLanguage), selection: $displayCurrency) {
                    // Overnight round70 fuzz3：目前值唔喺九個
                    // 基本 tag 入面（備份還原 AUD／SGD 等）
                    // 以前 Picker 空白；包埋目前值先顯示到。
                    ForEach(DisplayCurrencyPickerPolicy.codes(
                        current: displayCurrency), id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
                Text(AppLanguage.text("帳目總計、統計同戶口結餘會換算做呢個貨幣顯示；交易本身保留原本貨幣。", "Ledger totals, stats and account balances are converted to this currency. Each transaction keeps its original currency."))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("匯率（1 單位 = 港幣）", "Exchange Rates (1 unit = HKD)", code: appLanguage)) {
                ForEach(codes, id: \.self) { code in
                    HStack {
                        Text(code)
                        Spacer()
                        Text(String(format: "%.4f", rates[code] ?? 0))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Button(AppLanguage.text("上網更新匯率（免費來源）", "Update Rates Online (Free Source)", code: appLanguage)) {
                    Task {
                        let ok = await FeatureStore.refreshExchangeRates()
                        rates = FeatureStore.exchangeRates
                        message = ok ? AppLanguage.text("匯率已更新。", "Rates updated.", code: appLanguage) : AppLanguage.text("更新唔到匯率，繼續用上次／預設匯率。請檢查網絡，再試一次。", "Couldn't update rates — continuing with the last saved / default rates. Check your connection and try again.", code: appLanguage)
                    }
                }
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
                Text(AppLanguage.text("冇網絡嗰陣會用上次/預設匯率，唔會阻住記帳。", "Without a connection, the last saved or default rates are used, so recording isn't interrupted.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("外幣交易折合港幣", "Foreign Transactions (Converted)", code: appLanguage)) {
                let foreign = ledgerTransactions.filter { $0.currencyCode.uppercased() != "HKD" && $0.status == .confirmed }
                if foreign.isEmpty {
                    Text(AppLanguage.text("未有外幣交易。", "No foreign-currency transactions yet.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(foreign.prefix(20))) { transaction in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(FeatureStore.maskedText(transaction.merchant)) // Round131
                            // v4.1.4：原貨幣金額同換算金額都要遮；換算改做顯示貨幣，唔再硬寫港幣。
                            Text(hideBalances ? "****" : transaction.formattedAmount)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        Text(hideBalances ? "****" : "≈ " + LedgerTransaction.format(amountMinor: FeatureStore.convertedMinor(for: transaction), currencyCode: FeatureStore.displayCurrency))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            rates = FeatureStore.exchangeRates
            // Overnight round70 fuzz3：defaults 寫小寫／全形
            // （jpy／ＪＰＹ）嗰陣 @AppStorage 原始值對唔上
            // Picker tag 變空白；入頁寫返正規值（同一般
            // 設定頁 round47 處理一致）。垃圾值唔係三字
            // 代碼就跌返 HKD，唔好留住換算當 1.0 嘅怪碼。
            let canonical = FeatureStore.displayCurrency
            displayCurrency = DisplayCurrencyPickerPolicy
                .codes(current: canonical).contains(canonical)
                ? canonical : "HKD"
        }
    }
}

// MARK: - 備份 / 還原 / 共享

struct BackupView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("currentLedger") private var currentLedger = "個人"
    @Environment(\.modelContext) private var modelContext
    // Round17：匯出要包垃圾桶交易——以前排除咗，屋企人刪咗嘅重複
    // 交易傳唔到對方部機，合併幾多次都仲喺度（刪除唔同步）。
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var exportURL: URL? = nil
    @State private var showingImporter = false
    @State private var message = ""
    @State private var pendingRestoreData: Data? = nil
    @State private var showingRestoreChoice = false
    @State private var pendingRestorePreviewText = ""
    @State private var hasPreRestoreUndo = BackupHelper.hasPreRestoreUndo

    // v4.1.6：備份只包目前帳本嘅交易，唔包其他帳本。
    private var ledgerTransactions: [LedgerTransaction] {
        transactions.filter { FeatureStore.ledgerMatches($0.ledgerName, currentLedger) }
    }

    var body: some View {
        featureForm(title: AppLanguage.text("備份 / 還原 / 共享", "Backup / Restore / Sharing", code: appLanguage)) {
            Section(AppLanguage.text("備份", "Backup", code: appLanguage)) {
                if let exportURL = exportURL {
                    ShareLink(item: exportURL) {
                        Label(AppLanguage.text("分享備份檔", "Share Backup File", code: appLanguage), systemImage: "square.and.arrow.up")
                    }
                } else {
                    Button(AppLanguage.text("產生備份檔", "Create Backup File", code: appLanguage)) {
                        // Round21：以前失敗靜靜雞乜都冇發生，撳極都係咁。
                        exportURL = makeBackupFile()
                        message = exportURL == nil
                            ? UserFacingError.message(.backupCreate, code: appLanguage)
                            : ""
                    }
                }
                Text(AppLanguage.text("備份包含目前帳本嘅全部交易（包括垃圾桶入面嘅，等屋企人合併嗰陣刪除都會同步；其他帳本唔包，要逐個帳本匯出），加埋呢啲交易用到嘅自訂分類、標籤同自訂戶口名。期初結餘、定期規則、卡、目標、商戶學習規則、月預算、每月備註、信任商戶、匯率、提醒同偏好設定呢啲全局設定唔入單帳本檔，屋企人匯入亦唔會俾呢份檔覆寫佢哋嘅設定；要完整備份全部帳本同設定，去「一般設定 → 資料 → 備份匯出」揀全部帳本（原始銀行訊息同收據相片唔會入備份）。備份檔係明文 JSON，任何人開到就睇到入面嘅帳目，唔好亂傳。存去檔案/iCloud Drive 就得。", "The backup includes all transactions of the current ledger (including trashed ones, so deletions sync when family merge it; other ledgers are not included — export each ledger separately), plus the custom categories, tags and custom account names those transactions use. Global settings — opening balances, recurring rules, cards, goals, learned merchant rules, monthly budget and notes, trusted merchants, exchange rates, reminders and preferences — are not in a single-ledger file, and importing it will not overwrite the recipient's settings. For a complete backup of all ledgers and settings, use Settings → Data → Backup Export with All ledgers (raw bank messages and receipt photos are excluded). The backup file is plain-text JSON — anyone who opens it can read the ledger inside, so do not share it carelessly. Save it to Files or iCloud Drive.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("還原 / 共享帳本", "Restore / Shared Ledger", code: appLanguage)) {
                Button(AppLanguage.text("匯入備份檔…", "Import Backup File…", code: appLanguage)) {
                    showingImporter = true
                }
                if hasPreRestoreUndo {
                    Button(AppLanguage.text("復原還原前資料", "Undo Last Restore", code: appLanguage)) {
                        message = BackupHelper.restorePreRestoreUndo(context: modelContext)
                        hasPreRestoreUndo = BackupHelper.hasPreRestoreUndo
                    }
                }
                Text(AppLanguage.text("揀咗備份檔之後會問你「合併定覆寫」：合併係交易去重加入，設定只合併唔覆寫；覆寫係同指紋交易用備份檔嘅編輯取代（金額／商戶／狀態／刪除等照備份），新交易加入，設定全部用備份檔嘅值取代；備份以外嘅交易唔會刪。共享帳本做法：將備份檔傳畀屋企人（AirDrop/訊息/iCloud Drive 共享資料夾），對方喺度匯入就會合併，重複交易自動略過。證書簽名版用唔到 CloudKit 即時同步，所以用檔案共享代替，唔使開帳戶。", "After you pick a backup file, you'll be asked \"Merge or overwrite?\": Merge adds transactions with duplicates skipped and merges settings without overwriting them; Overwrite replaces matching transactions with the backup's edits (amount, merchant, status, deletion and so on), adds new ones, and replaces all settings with the backup's values; transactions not in the backup are not deleted. To share a ledger: send the backup file to family (AirDrop, Messages, or a shared iCloud Drive folder). When they import it here, transactions merge and duplicates are skipped automatically. The certificate-signed build can't use CloudKit live sync, so file sharing is used instead — no account needed.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json, .data]) { result in
            handleImport(result)
        }
        // Round23：編輯交易／改設定唔改筆數，onChange(count) 唔會
        // 觸發，舊備份檔會俾人分享出去。入返呢版就失效，要重新產生。
        .onAppear {
            exportURL = nil
        }
        // Round8：切帳本／交易數變咗就失效已產生嘅備份檔，唔好分享舊帳本
        // 或者舊內容嘅備份（以前產生一次之後永遠分享同一份）。
        .onChange(of: currentLedger) { _, _ in
            exportURL = nil
        }
        .onChange(of: transactions.count) { _, _ in
            exportURL = nil
        }
        // v4.1.6：揀咗備份檔之後先問「合併定覆寫」，用戶揀咗先至還原，唔再無條件覆寫設定。
        .confirmationDialog(AppLanguage.text("合併定覆寫？", "Merge or overwrite?", code: appLanguage), isPresented: $showingRestoreChoice) {
            Button(AppLanguage.text("合併", "Merge", code: appLanguage)) {
                restorePending(mode: .merge)
            }
            Button(AppLanguage.text("覆寫", "Overwrite", code: appLanguage), role: .destructive) {
                restorePending(mode: .overwrite)
            }
            Button(AppLanguage.text("取消", "Cancel", code: appLanguage), role: .cancel) {
                pendingRestoreData = nil
                pendingRestorePreviewText = ""
            }
        } message: {
            Text(pendingRestorePreviewText + AppLanguage.text("合併：交易去重加入，設定只合併，唔會覆寫你而家嘅設定。覆寫：同指紋交易用備份檔嘅編輯取代，新交易加入，設定全部用備份檔嘅值取代，你而家嘅設定會冇咗；備份以外嘅交易唔會刪。單帳本共享檔例外：揀覆寫都只覆寫交易編輯，設定只合併，唔會清走你嘅設定。", "Merge: transactions are added with duplicates skipped, and settings are only merged — your current settings are not overwritten. Overwrite: matching transactions are replaced with the backup's edits, new ones are added, and all settings are replaced with the backup's values — your current settings will be lost. Transactions not in the backup are not deleted. Exception: for a single-ledger shared file, Overwrite only replaces transaction edits — settings are merged, never cleared.", code: appLanguage))
        }
    }

    private func restorePending(mode: BackupRestoreMode) {
        guard let data = pendingRestoreData else { return }
        pendingRestoreData = nil
        pendingRestorePreviewText = ""
        // v4.1.194：還原前先存 undo 快照，存唔到就取消還原。
        guard BackupHelper.savePreRestoreUndo(context: modelContext) else {
            message = AppLanguage.text(
                "存唔到還原前快照，為免冇得復原，已取消還原，現有數據冇變。",
                "Could not save a pre-restore snapshot, so the restore was cancelled and your data is unchanged.",
                code: appLanguage)
            return
        }
        hasPreRestoreUndo = true
        message = BackupHelper.restore(data: data, context: modelContext, mode: mode)
    }

    private func makeBackupFile() -> URL? {
        // Round17：只寫目前帳本名入備份檔，唔好將其他帳本名一齊傳俾屋企人。
        guard let data = BackupHelper.makeBackupData(
            transactions: ledgerTransactions, ledgerNames: [currentLedger],
            scope: .currentLedger) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("auto-ledger-backup.json")
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            // Round6：舊 BackupView 以前唔記上次備份，喺呢度產生完
            // 備份，備份匯出頁仲話「未產生過備份」。呢度匯出嘅係
            // 目前帳本，照 BackupExportSection 咁記低。
            BackupExportRecord.record(scope: .currentLedger)
            return url
        } catch {
            return nil
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            // Overnight round59：讀入記憶體之前先查檔案
            // 大小（同 CSV 匯入 round46 一致）——以前揀錯
            // 幾百 MB／GB 檔成份讀入先發現太大，讀嘅過程
            // 已經 OOM。resourceValues 查唔到先跌返讀後
            // 檢查兜底。
            let backupFileSize = (try? url.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize
            if let backupFileSize = backupFileSize,
               backupFileSize > BackupHelper.maxBackupDataBytes {
                message = AppLanguage.text(
                    "備份檔太大（超過 48MB），唔似正常 Meowneys 備份，冇還原任何數據。",
                    "This backup file is too large (over 48 MB) and does not look like a normal Meowneys backup, so nothing was restored.",
                    code: appLanguage)
                return
            }
            guard let data = try? Data(contentsOf: url) else {
                message = UserFacingError.message(.fileRead, code: appLanguage)
                return
            }
            // Overnight round27：太大嘅檔即刻拒絕，唔好成份
            // 留喺 pendingRestoreData 等用戶揀模式嗰陣佔住記憶體
            // （BackupHelper.restore 嗰邊有同一上限兜底）。
            guard data.count <= BackupHelper.maxBackupDataBytes else {
                message = AppLanguage.text(
                    "備份檔太大（超過 48MB），唔似正常 Meowneys 備份，冇還原任何數據。",
                    "This backup file is too large (over 48 MB) and does not look like a normal Meowneys backup, so nothing was restored.",
                    code: appLanguage)
                return
            }
            // v4.1.194 (r687)：確認前先驗證，壞檔唔出覆寫對話；
            // 對話顯示筆數／匯出日期／空檔同舊檔警告。
            guard let preview = BackupHelper.preview(data: data) else {
                message = AppLanguage.text(
                    "檔案格式唔啱，唔係本 app 嘅備份檔，冇還原任何數據。請揀返 Meowneys 匯出嘅備份檔。",
                    "File format doesn't match — this isn't a backup file from this app, so nothing was restored. Please choose a backup exported from Meowneys.",
                    code: appLanguage)
                return
            }
            var lines: [String] = []
            lines.append(AppLanguage.text(
                "備份檔有 \(preview.transactionCount) 筆交易（包括垃圾桶 \(preview.trashedCount) 筆）；你而家有 \(transactions.count) 筆。",
                "The backup has \(preview.transactionCount) transactions (including \(preview.trashedCount) trashed); you currently have \(transactions.count).",
                code: appLanguage))
            if let exportedAt = preview.exportedAt {
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                formatter.timeStyle = .short
                lines.append(AppLanguage.text(
                    "備份匯出日期：\(formatter.string(from: exportedAt))。",
                    "Backup exported: \(formatter.string(from: exportedAt)).",
                    code: appLanguage))
                if exportedAt < Date().addingTimeInterval(-30 * 86_400) {
                    lines.append(AppLanguage.text(
                        "警告：呢份備份超過 30 日，可能好舊。",
                        "Warning: this backup is over 30 days old.",
                        code: appLanguage))
                }
                if exportedAt > Date().addingTimeInterval(86_400) {
                    lines.append(AppLanguage.text(
                        "警告：備份日期係未來，檔案可能有問題。",
                        "Warning: the backup date is in the future.",
                        code: appLanguage))
                }
            } else {
                lines.append(AppLanguage.text(
                    "警告：備份檔冇匯出日期，唔知有幾舊。",
                    "Warning: the backup has no export date.",
                    code: appLanguage))
            }
            if preview.transactionCount == 0 {
                lines.append(AppLanguage.text(
                    "警告：呢份備份係空嘅（0 筆交易），覆寫可能清走設定！",
                    "Warning: this backup is empty (0 transactions); overwriting may clear settings!",
                    code: appLanguage))
            }
            pendingRestorePreviewText = lines.joined(separator: "\n") + "\n\n"
            pendingRestoreData = data
            showingRestoreChoice = true
        case .failure(let error):
            // Round21：取消唔出訊息；其他失敗講明冇匯入＋下一步，
            // 唔拼系統原文。
            message = UserFacingError.message(for: error, kind: .importFile, code: appLanguage) ?? "" 
        }
    }
}

// MARK: - 多帳本

struct LedgersView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Query private var allTransactions: [LedgerTransaction]
    @State private var ledgers: [String] = []
    @State private var current = "個人"
    @State private var newName = ""
    @State private var message = ""

    private func transactionCount(in ledger: String) -> Int {
        allTransactions.filter {
            FeatureStore.ledgerMatches($0.ledgerName, ledger)
        }.count
    }

    var body: some View {
        featureForm(title: AppLanguage.text("多帳本", "Multiple Ledgers", code: appLanguage)) {
            Section(AppLanguage.text("目前帳本", "Current Ledger", code: appLanguage)) {
                ForEach(ledgers, id: \.self) { name in
                    Button {
                        current = name
                        FeatureStore.currentLedger = name
                    } label: {
                        HStack {
                            Text(DisplayNames.localized(name))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            if name == current {
                                Image(systemName: "checkmark.circle.fill")
                                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    // Round17：以前刪帳本只刪名，交易變孤兒——帳目頁
                    // 睇唔到、備份匯唔出，但 CSV／垃圾桶仲有，重新加返
                    // 同名帳本又全部「復活」。有交易嘅帳本唔俾刪，
                    // 講明有幾多筆；「個人」唔俾刪亦唔再靜靜雞成批取消。
                    let removed = offsets.map { ledgers[$0] }
                    var blocked: [String] = []
                    var deletable: [String] = []
                    for name in removed {
                        // Overnight round42：預設帳本守衛按身份比，
                        // 唔好 exact——清單寫法係簡體「个人」
                        // （簡體備份還原）嗰陣以前刪得走預設帳本。
                        if FeatureStore.ledgerMatches(name, "個人") {
                            blocked.append(AppLanguage.text(
                                "「個人」係預設帳本，唔可以刪。",
                                "\"Personal\" is the default ledger and cannot be deleted.",
                                code: appLanguage))
                        } else if transactionCount(in: name) > 0 {
                            blocked.append(AppLanguage.text(
                                "「\(name)」仲有 \(transactionCount(in: name)) 筆交易，唔可以刪——刪咗啲交易會變孤兒。要清走請先逐筆刪交易，或者保留帳本。",
                                "\"\(name)\" still has \(transactionCount(in: name)) transactions and cannot be deleted — they would become orphans. Delete the transactions first, or keep the ledger.",
                                code: appLanguage))
                        } else {
                            deletable.append(name)
                        }
                    }
                    if !deletable.isEmpty {
                        ledgers.removeAll { deletable.contains($0) }
                        if ledgers.isEmpty {
                            ledgers = ["個人"]
                        }
                        FeatureStore.ledgers = ledgers
                        if !ledgers.contains(current) {
                            current = ledgers[0]
                            FeatureStore.currentLedger = current
                        }
                    }
                    message = blocked.joined(separator: "\n")
                }
                Text(AppLanguage.text("新交易會入目前帳本；帳目頁只顯示目前帳本。有交易嘅帳本唔可以刪。", "New transactions go into the current ledger; the Ledger tab only shows the current ledger. A ledger with transactions cannot be deleted.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .listRowBackground(Theme.card)
            Section(AppLanguage.text("新增帳本", "New Ledger", code: appLanguage)) {
                HStack {
                    TextField(AppLanguage.text("名稱，例如 旅行 / 生意", "Name, e.g. Travel / Business", code: appLanguage), text: $newName)
                    Button(AppLanguage.text("新增", "Add", code: appLanguage)) {
                        // Round17：正規化（全形空格／換行都 trim）＋
                        // 大小寫唔敏感去重——「Family」同「family」
                        // 以前係兩個帳本，屋企人一人入一個永遠對唔上。
                        let name = FeatureStore.normalizedLedgerName(newName)
                        if name.isEmpty {
                            message = AppLanguage.text("帳本名唔可以係空白。", "Ledger name cannot be blank.", code: appLanguage)
                        } else if ledgers.contains(where: {
                            // Overnight round26：按帳本身份去重（全形／
                            // 簡繁／連續空白），以前只 lowercased，
                            // 「Ｆａｍｉｌｙ」／「个人」加得入本地清單，
                            // 寫入 defaults 嗰陣俾 normalizedLedgers
                            // 靜靜雞丟棄，用戶以為加咗、重開又唔見。
                            FeatureStore.ledgerMatches($0, name)
                        }) {
                            message = AppLanguage.text(
                                "已經有「\(name)」帳本，唔使重複加。",
                                "A \"\(name)\" ledger already exists.",
                                code: appLanguage)
                        } else {
                            ledgers.append(name)
                            FeatureStore.ledgers = ledgers
                            // 顯示返正規化後清單，同 defaults 一致。
                            ledgers = FeatureStore.ledgers
                            message = ""
                        }
                        newName = ""
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            ledgers = FeatureStore.ledgers
            current = FeatureStore.currentLedger
        }
    }
}

// MARK: - 自訂分類

struct CustomCategoriesView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var categories: [CustomCategory] = []
    @State private var showingEditor = false
    @State private var editingOldName: String? = nil
    @State private var editingName = ""
    @State private var editingIcon = "🏷️"
    @State private var editingColorHex = "2ED573"
    @State private var message = ""

    var body: some View {
        featureForm(title: AppLanguage.text("自訂分類", "Custom Categories", code: appLanguage)) {
            Section(AppLanguage.text("我嘅分類（撳入去改名、換圖示、改顏色）", "My Categories (tap to rename, change icon or colour)", code: appLanguage)) {
                if categories.isEmpty {
                    Text(AppLanguage.text("未有自訂分類。", "No custom categories yet.", code: appLanguage))
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(categories) { category in
                    Button {
                        openEditor(oldName: category.name, name: category.name, icon: category.icon, colorHex: category.colorHex)
                    } label: {
                        HStack(spacing: 12) {
                            Text(category.icon)
                                .font(.title2)
                                .frame(width: 34, height: 34)
                                .background(Color(hex: category.colorHex).opacity(0.16))
                                .clipShape(Circle())
                            Text(DisplayNames.localized(category.name))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    categories.remove(atOffsets: offsets)
                    FeatureStore.customCategories = categories
                }
            }
            .listRowBackground(Theme.card)
            Section {
                Button(AppLanguage.text("新增分類", "Add Category", code: appLanguage)) {
                    openEditor(oldName: nil, name: "", icon: "🏷️", colorHex: "2ED573")
                }
                .foregroundStyle(Theme.accent)
                Text(AppLanguage.text("新增交易嗰陣可以揀自訂分類；分類學習亦會記住。", "You can pick a custom category when adding a transaction; merchant learning remembers it too.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.expense)
                }
            }
            .listRowBackground(Theme.card)
        }
        .sheet(isPresented: $showingEditor) {
            CustomCategoryEditor(
                initialName: editingName,
                initialIcon: editingIcon,
                initialColorHex: editingColorHex,
                nameLocked: editingOldName.map { ExpenseCategory(rawValue: $0) != nil } ?? false
            ) { saved in
                saveEdited(saved)
            }
            .meowneysAppearance() // Overnight round35：跟外觀設定
        }
        .onAppear { categories = FeatureStore.customCategories }
    }

    private func openEditor(oldName: String?, name: String, icon: String, colorHex: String) {
        editingOldName = oldName
        editingName = name
        editingIcon = icon
        editingColorHex = colorHex
        showingEditor = true
    }

    private func saveEdited(_ saved: CustomCategory) {
        let previous = FeatureStore.customCategories
        // Overnight round35：重名／內置改名先擋（同設定頁分類
        // 列表共用 CategorySavePolicy），唔好靜靜雞合併分類。
        switch CategorySavePolicy.decision(
            oldName: editingOldName,
            savedName: saved.name,
            existingNames: previous.map(\.name),
            builtInNames: Set(ExpenseCategory.allCases.map(\.rawValue))) {
        case .duplicateName:
            message = AppLanguage.text(
                "已經有一個叫「\(saved.name)」嘅分類（或者佢係內置分類嘅別名），請改另一個名。",
                "A category named \"\(saved.name)\" already exists (or it is an alias of a built-in category). Please choose another name.",
                code: appLanguage)
            return
        case .builtInRename:
            message = AppLanguage.text(
                "內置分類唔可以改名，只可以換圖示同顏色。",
                "Built-in categories can't be renamed — only their icon and colour can change.",
                code: appLanguage)
            return
        case .allow:
            break
        }
        var updated = previous
        if let oldName = editingOldName {
            updated.removeAll { $0.name == oldName }
        }
        updated.removeAll { $0.name == saved.name }
        updated.append(saved)
        FeatureStore.customCategories = updated
        categories = updated
        message = ""
        if let oldName = editingOldName, oldName != saved.name,
           ExpenseCategory(rawValue: oldName) == nil,
           !FeatureStore.renameCustomCategory(from: oldName, to: saved.name, context: modelContext) {
            // Round6：交易改名儲存失敗，還原分類清單，唔好兩邊唔同名。
            FeatureStore.customCategories = previous
            categories = previous
            message = UserFacingError.message(.save, code: appLanguage)
        }
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "").replacingOccurrences(of: "0x", with: "")
        Scanner(string: cleaned).scanHexInt64(&value)
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}

// MARK: - 生物辨識鎖（Face ID / Touch ID，儲存 key 沿用 faceIDEnabled）

struct SecurityView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var enabled = false
    @State private var message = ""
    // 彈返開關嗰陣 onChange 會再觸發，呢個旗分開
    // 「用戶撳」同「程式還原」，唔好還原嗰陣又驗證一次。
    @State private var reverting = false

    var body: some View {
        featureForm(title: AppLanguage.text("生物辨識鎖", "Biometric Lock", code: appLanguage)) {
            Section {
                Toggle(AppLanguage.text("開 app 需要生物辨識（Face ID / Touch ID）/ 密碼", "Require biometrics (Face ID / Touch ID) / passcode to open the app", code: appLanguage), isOn: $enabled)
                    .onChange(of: enabled) { _, newValue in
                        if reverting {
                            reverting = false
                            return
                        }
                        if newValue {
                            // Overnight round70 fuzz3：部機冇設
                            // 定密碼就唔俾開——以前照寫入，
                            // 下次開 app fail-closed 入唔到。
                            let canEvaluate = LAContext()
                                .canEvaluatePolicy(
                                    .deviceOwnerAuthentication,
                                    error: nil)
                            if AppLockPolicy.canEnableLock(
                                canEvaluatePolicy: canEvaluate) {
                                FeatureStore.faceIDEnabled = true
                                message = ""
                            } else {
                                reverting = true
                                enabled = false
                                message = AppLanguage.text(
                                    "呢部機未設定密碼，開唔到生物辨識鎖。請先去 iOS 設定設定密碼，再返嚟開。",
                                    "This device has no passcode set, so the biometric lock cannot be enabled. Set a passcode in iOS Settings first, then come back.",
                                    code: appLanguage)
                            }
                        } else {
                            // Overnight round70 fuzz3：關鎖要
                            // 再驗證一次，唔好部機解鎖狀態
                            // 俾人攞住就靜靜雞拆走個鎖。
                            // 先還原開關，驗證成功先真關。
                            reverting = true
                            enabled = true
                            let context = LAContext()
                            context.evaluatePolicy(
                                .deviceOwnerAuthentication,
                                localizedReason: AppLanguage.text(
                                    "驗證後關閉生物辨識鎖",
                                    "Verify to turn off the biometric lock",
                                    code: appLanguage)) { success, _ in
                                DispatchQueue.main.async {
                                    if AppLockPolicy.shouldDisableLock(
                                        authenticated: success) {
                                        FeatureStore.faceIDEnabled = false
                                        reverting = true
                                        enabled = false
                                        message = ""
                                    } else {
                                        message = AppLanguage.text(
                                            "驗證唔成功，生物辨識鎖保持開啟。",
                                            "Verification didn't succeed — the biometric lock stays on.",
                                            code: appLanguage)
                                    }
                                }
                            }
                        }
                    }
                Text(AppLanguage.text("開啟之後，每次開 app 都要驗證先睇到帳目。", "Once enabled, you'll need to verify every time you open the app to see your ledger.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.expense)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .listRowBackground(Theme.card)
        }
        .onAppear {
            // Overnight round72 audit：入頁載入唔係用戶撳開關，
            // 唔好觸發 onChange 嘅開鎖驗證——以前鎖開住但部機
            // 之後刪咗密碼嗰陣，入頁就彈返開關兼出錯誤訊息，
            // 但 faceIDEnabled 其實仲係 true，畫面同真狀態唔一致，
            // 用戶仲冇得經開關熄返個鎖。
            let stored = FeatureStore.faceIDEnabled
            if enabled != stored {
                reverting = true
                enabled = stored
            }
        }
    }
}

// MARK: - 月結單匯入

struct StatementImportView: View {
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var allTransactions: [LedgerTransaction]
    @State private var showingImporter = false
    @State private var message = ""
    @State private var chingPreview: ChingCSVPreview? = nil
    @State private var showingChingPreview = false

    var body: some View {
        featureForm(title: AppLanguage.text("從其他 App 匯入", "Import from other apps", code: appLanguage)) {
            Section {
                Button(AppLanguage.text("揀 CSV / PDF 月結單", "Choose a CSV / PDF Statement", code: appLanguage)) {
                    showingImporter = true
                }
                Text(AppLanguage.text("支援 Ching 匯出 CSV（預覽、唔啱分類逐個問、確認先入已確認）、銀行 CSV 同文字型 PDF（入待確認）。重複行自動略過。", "Supports Ching CSV exports (preview, unmatched categories asked one by one, confirmed on import), bank CSVs and text-based PDFs (go to Pending). Duplicate rows are skipped.", code: appLanguage))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .listRowBackground(Theme.card)
        }
        // v4.1.14：SwiftUI fileImporter 就算加 .item，冇副檔名嘅 Ching 檔
        // 喺 Duo 真機仍然灰咗撳唔到。改用 UIKit UIDocumentPicker
        // （asCopy，forOpeningContentTypes [.item]），任何檔案都揀得，
        // 揀完喺 handleImport 驗內容，唔啱格式先出清楚錯誤。
        .sheet(isPresented: $showingImporter) {
            StatementDocumentPicker { result in
                showingImporter = false
                handleImport(result)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showingChingPreview) {
            if let preview = chingPreview {
                ChingCSVImportPreviewView(
                    preview: preview,
                    onConfirm: { choices in
                        let inserted = ChingCSVImporter.performImport(
                            preview: preview,
                            choices: choices,
                            context: modelContext,
                            ledgerName: FeatureStore.currentLedger
                        )
                        // Round21：-1 = 儲存失敗（交易已 rollback），
                        // 唔好報「新增 -1／0 筆」扮匯入完成。
                        // Round7：壞行數都要報，唔好用戶以為成個檔入晒。
                        message = inserted < 0
                            ? UserFacingError.message(.importSave, code: appLanguage)
                            : AppLanguage.text(
                                "匯入完成：新增 " + String(inserted) + " 筆已確認交易，重複 " + String(preview.duplicateCount) + " 筆已跳過，認唔到 " + String(preview.skippedCount) + " 行已略過。",
                                "Import done: added " + String(inserted) + " confirmed transactions, skipped " + String(preview.duplicateCount) + " duplicates, skipped " + String(preview.skippedCount) + " unrecognised lines.",
                                code: appLanguage
                            )
                        showingChingPreview = false
                        chingPreview = nil
                    },
                    onCancel: {
                        showingChingPreview = false
                        chingPreview = nil
                    }
                )
            }
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            // Overnight round46：讀入記憶體之前先查檔案大小，
            // 揀錯幾百 MB 檔唔好成份讀入先發現唔啱（備份
            // 還原 round27 已封頂，CSV／PDF 匯入漏咗）。
            let fileSize = (try? url.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize
            if let fileSize = fileSize,
               fileSize > StatementImporter.maxImportDataBytes {
                message = AppLanguage.text(
                    "檔案太大（超過 48MB），唔似正常月結單，冇匯入任何數據。請揀返銀行／Ching 匯出嘅 CSV 或者文字型 PDF。",
                    "This file is too large (over 48 MB) and does not look like a normal statement, so nothing was imported. Please choose a bank / Ching CSV export or a text-based PDF.",
                    code: appLanguage)
                return
            }
            // v4.1.13：冇副檔名都認到 PDF（睇 %PDF 檔頭），唔靠 pathExtension。
            let fileData = try? Data(contentsOf: url)
            let isPDF = url.pathExtension.lowercased() == "pdf"
                || (fileData?.starts(with: Array("%PDF".utf8)) ?? false)
            if isPDF {
                message = StatementImporter.importPDF(url: url, context: modelContext, ledgerName: FeatureStore.currentLedger)
            } else if let data = fileData,
                      // Round7：Big5／GB18030 銀行 CSV 都解到，
                      // 唔好淨係 UTF-8／UTF-16。
                      let text = StatementImporter.decodeText(data: data) {
                if ChingCSVImporter.isChingCSV(text: text) {
                    // v4.1.11：Ching 格式行預覽流程，唔啱分類逐個問，確認先入。
                    let parsed = ChingCSVImporter.parseDetailed(text: text)
                    let rows = parsed.rows
                    var knownAccounts = ["現金", "八達通", "信用卡", "銀行", "WeChat Pay", "AlipayHK", "PayMe"]
                    for name in UserDefaults.standard.stringArray(forKey: "customAccounts") ?? [] {
                        if !knownAccounts.contains(name) { knownAccounts.append(name) }
                    }
                    for transaction in allTransactions {
                        if !knownAccounts.contains(transaction.accountName) {
                            knownAccounts.append(transaction.accountName)
                        }
                        if !transaction.destinationAccount.isEmpty && !knownAccounts.contains(transaction.destinationAccount) {
                            knownAccounts.append(transaction.destinationAccount)
                        }
                    }
                    let knownCategories = Set(ExpenseCategory.allCases.map { $0.rawValue })
                        .union(FeatureStore.customCategories.map { $0.name })
                    // Round7 multiset 去重：俾指紋筆數，同一檔
                    // 兩筆相同真交易唔好第二筆俾當重複。
                    var fingerprintCounts: [String: Int] = [:]
                    for transaction in allTransactions {
                        fingerprintCounts[transaction.fingerprint, default: 0] += 1
                    }
                    chingPreview = ChingCSVImporter.preview(
                        rows: rows,
                        existingFingerprints: Set(fingerprintCounts.keys),
                        knownAccounts: knownAccounts,
                        knownCategoryNames: knownCategories,
                        existingFingerprintCounts: fingerprintCounts,
                        skippedCount: parsed.skippedCount
                    )
                    showingChingPreview = true
                } else if text.contains(",") || text.contains("\t")
                            || text.contains(";") {
                    message = StatementImporter.importCSV(text: text, context: modelContext, ledgerName: FeatureStore.currentLedger)
                } else {
                    message = AppLanguage.text("呢個檔案唔似 CSV 月結單（冇逗號分隔欄位）。請揀 Ching 匯出 CSV、銀行 CSV 或者文字型 PDF。", "This file doesn't look like a CSV statement (no comma-separated fields). Please choose a Ching CSV export, a bank CSV, or a text-based PDF.", code: appLanguage)
                }
            } else {
                message = AppLanguage.text("讀唔到檔案內容，佢可能唔係 CSV / PDF。請揀 Ching 匯出 CSV、銀行 CSV 或者文字型 PDF。", "Couldn't read the file — it may not be a CSV / PDF. Please choose a Ching CSV export, a bank CSV, or a text-based PDF.", code: appLanguage)
            }
        case .failure(let error):
            // Round21：取消唔出訊息；其他失敗講明冇匯入＋下一步，
            // 唔拼系統原文。
            message = UserFacingError.message(for: error, kind: .importFile, code: appLanguage) ?? "" 
        }
    }
}

// MARK: - 文件揀選器（UIKit，任何檔案都揀得）

struct StatementDocumentPicker: UIViewControllerRepresentable {
    let onPick: (Result<URL, Error>) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (Result<URL, Error>) -> Void
        init(onPick: @escaping (Result<URL, Error>) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                onPick(.success(url))
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            // 用戶取消，唔當錯誤，唔出訊息。
        }
    }
}
