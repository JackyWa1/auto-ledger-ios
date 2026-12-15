import Foundation

// MARK: - Round3 AI 摘要 context + 備份範圍／提醒（純邏輯）
//
// 呢個檔刻意只 import Foundation、只收 value type，唔掂 SwiftData／
// SwiftUI：(1) 俾 unit test 直接餵假數據驗證；(2) 同 parser／widget／
// 分類預算嗰啲檔完全分開，唔會撞其他 round 嘅改動。
// LedgerTransaction／CardRule → value type 嘅轉換喺
// AISummaryBackupAdapter.swift。

// MARK: Token 上限

/// 粗略 token 估算 + 上限。Gemini／Apple Intelligence 嘅真 tokenizer
/// 唔同，呢度用保守估算封頂：中日韓字元當 1 token／字，其餘
/// 當 4 字元／token（向上取整）。寧願估多，唔好估少爆上限。
enum AITokenCap {
    /// 摘要 context 本身嘅上限（唔包問題同本機答案）。
    static let summaryMaxTokens = 800
    /// 成個 prompt 嘅上限（問題＋本機答案＋摘要＋指示）。
    static let promptMaxTokens = 2400

    static func estimatedTokens(_ text: String) -> Int {
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            // Overnight round54：非 ASCII 一律當 1 token／
            // scalar——以前 emoji／阿拉伯文／泰文／
            // combining mark 全部當 4 字元 1 token，
            // 商戶名夾大量 emoji 嗰陣嚴重低估，prompt
            // 實際 token 可以爆上限幾倍。寧估多唔估少。
            if isCJK(scalar) || !scalar.isASCII {
                cjk += 1
            } else {
                other += 1
            }
        }
        return cjk + (other + 3) / 4
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF,   // Hangul Jamo
             0x2E80...0x9FFF,   // CJK 部首／漢字
             0xA960...0xA97F,   // Hangul Jamo Extended-A
             0xAC00...0xD7AF,   // Hangul 音節
             0xF900...0xFAFF,   // CJK 相容漢字
             0xFE30...0xFE4F,   // CJK 相容形式
             0xFF00...0xFF60,   // 全形標點／字母
             0x20000...0x2FA1F: // CJK 擴展 B+
            return true
        default:
            return false
        }
    }
}

// MARK: AI 摘要 context

enum AISummaryDirection {
    case expense
    case income
    case transfer
}

/// 一筆交易嘅摘要用投影。amountMinor 已經係顯示貨幣 minor units
/// （adapter 經 FeatureStore.convertedMinor 換算），永遠當正數用。
struct AISummaryEntry {
    var date: Date
    var direction: AISummaryDirection
    /// 內置分類名（例如「餐飲」）。
    var category: String
    /// 子分類＝自訂分類名，空字串＝冇子分類。
    var subcategory: String
    var amountMinor: Int
    var isConfirmed: Bool
    var isTrashed: Bool
}

/// 一張卡嘅今期結欠／還款日（adapter 經 CardRepaymentHelper 計）。
struct AISummaryCard {
    var name: String
    var balanceMinor: Int
    var dueDate: Date
    /// 正數＝仲有幾多日，0＝今日，負數＝已逾期幾多日。
    var daysUntilDue: Int
    var isPaid: Bool
}

enum AISummaryContextBuilder {
    /// 最多列幾多個子分類（token 上限之外嘅硬上限）。
    static let maxSubcategoryLines = 8
    /// 最多列幾多張有結欠嘅卡。
    static let maxCardLines = 5
    /// 名稱（分類／子分類／卡名）入 prompt 前嘅長度上限。
    static let maxNameLength = 24
    /// 總額封頂（同 FeatureStore.maxConvertedMinor 一致量級），
    /// 損壞數據唔可以令總和溢出。
    static let maxTotalMinor = 100_000_000_000_000

    /// 近 6 個月（含今個月）摘要：逐月收入／支出／淨額、6 個月
    /// 子分類支出排行、信用卡今期結欠＋還款日。
    ///
    /// 只計已確認、未入垃圾桶、唔遲過 reference 嘅交易；轉賬唔計
    /// 入收入／支出（同 LocalAIAnswer 一致）。金額經 amountText
    /// 格式化——adapter 傳 maskedBalanceText，隱藏結餘開咗嗰陣
    /// 摘要入面都係「****」，唔會繞過遮罩將真數送去雲端。
    ///
    /// Token 上限：超限嗰陣由低優先行開始成行丟棄（子分類尾段 →
    /// 最舊月份 → 卡尾段），永遠唔斬半行／半個數字。
    static func build(entries: [AISummaryEntry],
                      cards: [AISummaryCard],
                      reference: Date = Date(),
                      calendar: Calendar = .current,
                      isEnglish: Bool,
                      amountText: (Int) -> String,
                      maxTokens: Int = AITokenCap.summaryMaxTokens) -> String {
        let monthStarts = (0..<6).reversed().compactMap { offset -> Date? in
            guard let month = calendar.date(byAdding: .month, value: -offset, to: reference) else {
                return nil
            }
            return startOfMonth(month, calendar: calendar)
        }
        guard let windowStart = monthStarts.first else { return "" }

        let scoped = entries.filter {
            $0.isConfirmed && !$0.isTrashed
                && $0.date >= windowStart && $0.date <= reference
                && $0.direction != .transfer
        }

        func t(_ zh: String, _ en: String) -> String { isEnglish ? en : zh }

        // 每行帶優先級：dropRank 越大越先丟。
        struct Line {
            var text: String
            var dropRank: Int
        }
        var lines: [Line] = []
        lines.append(Line(
            text: t("【近6個月摘要（本機計好，唔係今個月單月數）】",
                    "[Last 6 months summary (calculated on-device; not a single-month figure)]"),
            dropRank: 0))

        // 逐月總額（舊 → 新）。最舊月份 dropRank 較高，超限先丟舊月。
        var totalExpense = 0
        var totalIncome = 0
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.dateFormat = "yyyy-MM"
        for (index, monthStart) in monthStarts.enumerated() {
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart)
                ?? monthStart
            var expense = 0
            var income = 0
            for entry in scoped where entry.date >= monthStart && entry.date < nextMonth {
                switch entry.direction {
                case .expense: expense = saturatingAdd(expense, clamped(entry.amountMinor))
                case .income: income = saturatingAdd(income, clamped(entry.amountMinor))
                case .transfer: break
                }
            }
            totalExpense = saturatingAdd(totalExpense, expense)
            totalIncome = saturatingAdd(totalIncome, income)
            let label = monthFormatter.string(from: monthStart)
            // index 0＝最舊。保留今個月（index 5）同上個月（index 4）。
            let rank = index >= 4 ? 10 : 40 + (4 - index)
            lines.append(Line(
                text: label + t(" 支出 ", " expense ") + amountText(expense)
                    + t("・收入 ", " · income ") + amountText(income)
                    + t("・淨 ", " · net ") + amountText(income - expense),
                dropRank: rank))
        }
        let averageExpense = totalExpense / 6
        lines.append(Line(
            text: t("6個月合計支出 ", "6-month total expense ") + amountText(totalExpense)
                + t("・收入 ", " · income ") + amountText(totalIncome)
                + t("・每月平均支出 ", " · average monthly expense ") + amountText(averageExpense),
            dropRank: 5))

        // 信用卡結欠／還款日：只列有結欠又未標已還嘅卡，
        // 跟到期先後排（逾期最前）。
        let owedCards = cards
            .filter { $0.balanceMinor > 0 && !$0.isPaid }
            .sorted {
                if $0.daysUntilDue != $1.daysUntilDue {
                    return $0.daysUntilDue < $1.daysUntilDue
                }
                return $0.balanceMinor > $1.balanceMinor
            }
            .prefix(maxCardLines)
        if !owedCards.isEmpty {
            lines.append(Line(
                text: t("【信用卡今期結欠】", "[Credit card balances due]"),
                dropRank: 15))
            let dayFormatter = DateFormatter()
            dayFormatter.locale = Locale(identifier: "en_US_POSIX")
            dayFormatter.timeZone = calendar.timeZone
            dayFormatter.dateFormat = "yyyy-MM-dd"
            for (index, card) in owedCards.enumerated() {
                let dueText: String
                if card.daysUntilDue < 0 {
                    // Overnight round25：-Int.min 直接 overflow
                    // crash（損壞數據餵入純邏輯嗰陣）。
                    // Overnight round74：顯示封頂 3650 日，
                    // 天文數字唔入 prompt 俾 AI 引用。
                    let overdueDays = min(
                        card.daysUntilDue == Int.min
                            ? Int.max : -card.daysUntilDue, 3650)
                    dueText = t("已逾期 \(overdueDays) 日",
                                "overdue by \(overdueDays) day(s)")
                } else if card.daysUntilDue == 0 {
                    dueText = t("今日到期", "due today")
                } else {
                    let daysLeft = min(card.daysUntilDue, 3650)
                    dueText = t("仲有 \(daysLeft) 日到期",
                                "due in \(daysLeft) day(s)")
                }
                lines.append(Line(
                    text: sanitizedName(card.name)
                        + t(" 結欠 ", " balance ") + amountText(clamped(card.balanceMinor))
                        + t("・還款日 ", " · due ") + dayFormatter.string(from: card.dueDate)
                        + "（" + dueText + "）",
                    // 第一張（最急）保留，其餘超限先丟。
                    dropRank: index == 0 ? 16 : 30 + index))
            }
        }

        // 子分類支出排行（6 個月合計）：有子分類就「分類/子分類」，
        // 冇就淨分類名。
        var subcategoryTotals: [String: (total: Int, count: Int)] = [:]
        for entry in scoped where entry.direction == .expense {
            // Overnight round25：分類名空（損壞數據）以前出
            // 一行冇名嘅排行，Gemini 唔知係乜分類。
            let rawCategory = sanitizedName(entry.category)
            let category = rawCategory.isEmpty
                ? t("其他", "Other") : rawCategory
            let subcategory = sanitizedName(entry.subcategory)
            let key = subcategory.isEmpty ? category : category + "/" + subcategory
            var bucket = subcategoryTotals[key] ?? (total: 0, count: 0)
            bucket.total = saturatingAdd(bucket.total, clamped(entry.amountMinor))
            bucket.count += 1
            subcategoryTotals[key] = bucket
        }
        let topSubcategories = subcategoryTotals
            .sorted {
                if $0.value.total != $1.value.total {
                    return $0.value.total > $1.value.total
                }
                return $0.key < $1.key
            }
            .prefix(maxSubcategoryLines)
        if !topSubcategories.isEmpty {
            lines.append(Line(
                text: t("【近6個月子分類支出排行】",
                        "[Top subcategories by spending, last 6 months]"),
                dropRank: 20))
            for (index, item) in topSubcategories.enumerated() {
                lines.append(Line(
                    text: item.key + " " + amountText(item.value.total)
                        + t("（\(item.value.count) 筆）", " (\(item.value.count) txn(s))"),
                    dropRank: 50 + index))
            }
        }

        // Token 上限：成行丟棄低優先行，直至估算 token 入上限。
        // dropRank 細過 15 嘅行（標題、合計、近兩個月）永遠保留；
        // 就算上限細到連佢哋都超，都唔斬半行——回傳保留行，
        // 由 prompt 層嘅總上限再處理（見 AIChatView）。
        var kept = lines
        while AITokenCap.estimatedTokens(kept.map(\.text).joined(separator: "\n")) > maxTokens {
            guard let victim = kept.enumerated()
                .filter({ $0.element.dropRank >= 15 })
                .max(by: { $0.element.dropRank < $1.element.dropRank }) else {
                break
            }
            kept.remove(at: victim.offset)
        }
        // 丟到冇晒子分類／卡行嗰陣，孤兒標題一齊清走。
        let texts = kept.map(\.text)
        let cleaned = texts.enumerated().filter { index, text in
            let isSectionHeader = text.hasPrefix("【") || text.hasPrefix("[")
            if !isSectionHeader || index == 0 { return true }
            // 標題後面冇跟住內容行（下一行又係標題或者冇下一行）就丟。
            guard index + 1 < texts.count else { return false }
            let next = texts[index + 1]
            return !(next.hasPrefix("【") || next.hasPrefix("["))
        }.map(\.element)
        return cleaned.joined(separator: "\n")
    }

    /// 名稱入 prompt 前消毒：換行／控制字元換空格（防分類名／卡名
    /// 夾帶假指示行）、壓縮連續空格、截到 maxNameLength。
    static func sanitizedName(_ raw: String) -> String {
        let spaced = raw.unicodeScalars.map { scalar -> Character in
            if CharacterSet.controlCharacters.contains(scalar)
                || CharacterSet.newlines.contains(scalar)
                // Overnight round25：零寬／雙向控制字元
                // （U+200B–200F、202A–202E、2060–2064、FEFF）
                // 唔喺 controlCharacters 入面，以前原封不動
                // 入 prompt，可以夾帶睇唔到嘅指示文字。
                || (0x200B...0x200F).contains(scalar.value)
                || (0x202A...0x202E).contains(scalar.value)
                || (0x2060...0x2069).contains(scalar.value)
                || scalar.value == 0xFEFF
                // Overnight round54：補 bidi isolate／
                // Arabic letter mark／soft hyphen，同埋
                // NBSP／thin space／全形空格——以前唔當
                // 空格壓縮，名稱可以夾睇唔到嘅分隔扮
                // 另一行指示。
                || scalar.value == 0x00AD
                || scalar.value == 0x061C
                || scalar.value == 0x180E
                || scalar.value == 0x00A0
                || scalar.value == 0x2009
                || scalar.value == 0x202F
                || scalar.value == 0x3000
                // Overnight round74：補齊其餘 Unicode 空格
                // （en／em／hair space、medium math、
                // ogham）——以前唔當空格壓縮。
                || (0x2000...0x200A).contains(scalar.value)
                || scalar.value == 0x205F
                || scalar.value == 0x1680
                // Overnight round86 fuzz4：tag 字元／變體
                // 選擇符同引號以前原封入 prompt——分類／
                // 卡名夾「」可以扮完結引文另起指示，
                // tag 字元夾帶睇唔到嘅指示文字。
                || (0xFE00...0xFE0F).contains(scalar.value)
                || (0xE0100...0xE01EF).contains(scalar.value)
                || (0xE0000...0xE007F).contains(scalar.value)
                || scalar.value == 0x034F
                // Overnight round98 fuzz5：deprecated format／
                // Mongolian FVS／specials／keycap 同《》'`
                // 一齊當分隔，名稱唔可以夾帶睇唔到嘅指示
                // 或者扮完結引文。
                || (0x206A...0x206F).contains(scalar.value)
                || (0x180B...0x180D).contains(scalar.value)
                || scalar.value == 0x180F
                || (0xFFF0...0xFFF8).contains(scalar.value)
                || scalar.value == 0xFFFC || scalar.value == 0x20E3
                || scalar == "\u{300C}" || scalar == "\u{300D}"
                || scalar == "\u{300E}" || scalar == "\u{300F}"
                || scalar == "\u{300A}" || scalar == "\u{300B}"
                // Overnight round119 fuzz3：【】〈〉同
                // 半形 [] 以前原封入 prompt——分類／卡名
                // 夾「【假標題】」可以扮摘要段落標題
                // （build 段落標題正係【…】／[…] 開頭）。
                || scalar == "\u{3010}" || scalar == "\u{3011}"
                || scalar == "\u{3008}" || scalar == "\u{3009}"
                || scalar.value == 0x5B || scalar.value == 0x5D
                || scalar == "\"" || scalar == "'" || scalar == "`" {
                return " "
            }
            return Character(scalar)
        }
        let collapsed = String(spaced)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        // Overnight round54：scalar 都要封頂——combining
        // mark 疊字令 grapheme 數細但 scalar 幾千，
        // 以前原封入 prompt。
        let scalarCapped = String(String.UnicodeScalarView(
            collapsed.unicodeScalars.prefix(maxNameLength * 2)))
        if scalarCapped.count > maxNameLength {
            return String(scalarCapped.prefix(maxNameLength)) + "…"
        }
        return scalarCapped
    }

    private static func startOfMonth(_ date: Date, calendar: Calendar) -> Date {
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? date
    }

    private static func clamped(_ amountMinor: Int) -> Int {
        min(max(amountMinor, 0), maxTotalMinor)
    }

    private static func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
        min(lhs + rhs, maxTotalMinor)
    }
}

// MARK: 備份範圍（目前帳本／全部帳本）

enum BackupExportScope: String {
    case currentLedger
    case allLedgers
}

enum BackupExportPlanner {
    /// 匯出要寫入備份檔嘅帳本名清單。
    /// - currentLedger：只寫目前帳本（Round17 私隱行為，唔洩漏
    ///   其他帳本名俾屋企人）。
    /// - allLedgers：已儲存帳本清單 ∪ 交易實際所屬帳本（交易可能
    ///   屬於已刪／未入清單嘅帳本，唔包埋還原嗰陣會變幽靈帳本）。
    /// 名稱一律 trim、去空、去重，保留原次序。
    static func ledgerNames(scope: BackupExportScope,
                            currentLedger: String,
                            storedLedgers: [String],
                            transactionLedgerNames: [String]) -> [String] {
        switch scope {
        case .currentLedger:
            let current = currentLedger.trimmingCharacters(in: .whitespacesAndNewlines)
            return [current.isEmpty ? "個人" : current]
        case .allLedgers:
            // ContinuousRound8：按帳本身份去重（大小寫／全形變體
            // 係同一帳本），同 FeatureStore.normalizedLedgers 一致。
            return FeatureStore.normalizedLedgers(
                storedLedgers + transactionLedgerNames)
        }
    }
}

// MARK: 上次備份紀錄 + 提醒

enum BackupReminderStatus: Equatable {
    /// 從未產生過備份檔。
    case never
    /// 仲喺提醒門檻之內。
    case ok(daysAgo: Int)
    /// 超過門檻，應該提醒用戶備份。
    case due(daysAgo: Int)
}

enum BackupReminderPolicy {
    /// 超過幾多日冇備份就提醒。
    static let thresholdDays = 30

    static func status(lastBackup: Date?,
                       now: Date = Date(),
                       calendar: Calendar = .current,
                       thresholdDays: Int = BackupReminderPolicy.thresholdDays)
        -> BackupReminderStatus {
        guard let lastBackup = lastBackup else { return .never }
        // Overnight round54：門檻異常（0／負數）以前
        // 日日出提醒；lastBackup 異常遠（損壞 defaults）
        // dateComponents 都唔可信，當從未備份提醒。
        let threshold = min(max(thresholdDays, 1), 3650)
        guard lastBackup.timeIntervalSince1970
                < 253_402_300_800 else { return .never }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: lastBackup),
            to: calendar.startOfDay(for: now)).day ?? 0
        // 未來日期（改過系統時間／還原舊機設定）當今日，唔好出負日數。
        let daysAgo = max(days, 0)
        return daysAgo >= threshold ? .due(daysAgo: daysAgo) : .ok(daysAgo: daysAgo)
    }
}

/// 上次成功產生備份檔嘅紀錄。ShareLink 冇完成回呼，冇辦法知用戶
/// 最後有冇真係存低個檔，所以紀錄嘅係「產生」時間，UI 文案照咁寫，
/// 唔扮知佢分享咗。
enum BackupExportRecord {
    static let lastBackupAtKey = "lastBackupExportedAt"
    static let lastBackupScopeKey = "lastBackupExportScope"

    static func record(scope: BackupExportScope,
                       at date: Date = Date(),
                       defaults: UserDefaults = .standard) {
        defaults.set(date.timeIntervalSince1970, forKey: lastBackupAtKey)
        defaults.set(scope.rawValue, forKey: lastBackupScopeKey)
    }

    static func lastBackup(defaults: UserDefaults = .standard)
        -> (date: Date, scope: BackupExportScope?)? {
        let epoch = defaults.double(forKey: lastBackupAtKey)
        // Overnight round54：天文數字 epoch 以前照回傳，
        // UI 日期格式化出怪年份、提醒永遠唔到期。
        guard epoch > 0, epoch.isFinite,
              epoch < 253_402_300_800 else { return nil }
        let scope = defaults.string(forKey: lastBackupScopeKey)
            .flatMap(BackupExportScope.init(rawValue:))
        return (date: Date(timeIntervalSince1970: epoch), scope: scope)
    }
}
