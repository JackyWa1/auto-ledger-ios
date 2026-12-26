import Foundation

/// The caller supplies only visible entries in one ledger. Nothing here mutates the ledger.
enum SmartCheck {
    enum Kind: String {
        case duplicate, topUp, unusual, subscription, refund, shortcut
    }

    struct Entry {
        let id: String
        let date: Date
        let amount: Int
        let currency: String
        let merchantKey: String
        let accountKey: String
        var expense = true
        var income = false
        var confirmed = true
        var shortcut = false
        var subscription = false
        var topUp = false
        var refundCredit = false
        var card: String?
    }

    struct Finding: Identifiable {
        let kind: Kind
        let entry: Entry
        var other: Entry? = nil
        var baseline: Int? = nil
        var requested: Date? = nil

        // A changed amount, comparison or refund request deserves a fresh review.
        // Only a digest of this value is persisted by the view.
        var id: String {
            var parts = [kind.rawValue, String(baseline ?? 0), String(requested?.timeIntervalSince1970 ?? 0)]
            for e in [entry, other].compactMap({ $0 }) {
                parts += [e.id, String(e.date.timeIntervalSince1970), String(e.amount),
                          e.currency, e.merchantKey, e.accountKey]
            }
            return parts.map { "\($0.utf8.count):\($0)" }.joined()
        }
    }

    struct FollowUp: Identifiable {
        let entry: Entry
        let requested: Date
        var credit: Entry?
        var id: String { entry.id }
    }

    struct Report {
        var findings: [Finding] = []
        var followUps: [FollowUp] = []
        var eligible: [Entry] = []
        var todayCount = 0
        var todayExpenses: [Entry] = []
        var recentCount = 0
    }

    private struct Merchant: Hashable {
        let name: String
        let currency: String
    }
    private struct Charge: Hashable {
        let merchant: Merchant
        let amount: Int
        let income: Bool
    }
    private struct CardCharge: Hashable {
        let charge: Charge
        let suffix: String
    }
    private struct Stream: Hashable {
        let merchant: Merchant
        let account: String
    }
    private struct Refund: Hashable {
        let stream: Stream
        let amount: Int
    }

    static func isTopUp(_ text: String) -> Bool {
        let key = text.folding(options: [.widthInsensitive], locale: nil).lowercased()
        guard ["八達通", "八达通", "octopus", "樂悠咭", "joyyou"].contains(where: key.contains) else { return false }
        let excluded = ["手續費", "服務費", "回贈", "津貼", "補貼", "增值上限", "增值設定", "請增值",
                        "請盡快增值", "增值失敗", "增值失败", "cashback", "service fee", "auto-reload limit"]
        guard !excluded.contains(where: key.contains) else { return false }
        if key.filter({ $0.isLetter || $0.isNumber }).contains("ocloctopus") { return true }
        let fare = ["車費", "船費", "票價", "巴士:", "港鐵:", "bus:", "mtr:", "fare"].contains(where: key.contains)
        if fare && !["已增值", "增值成功", "top-up successful"].contains(where: key.contains) { return false }
        return ["增值", "充值", "top up", "top-up", "topup", "add value", "add-value", "auto-reload", "auto reload", "aavs"]
            .contains(where: key.contains)
    }

    // These hints only match existing confirmed income. If the nearby
    // wording is provisional or negative, keep the follow-up open.
    private static let unsettledRefund: NSRegularExpression? = {
        let zh = #"(?:退款|退回款[項项]|已退回|已退[還还][車车][費费]|[車车][費费]已退[還还])"#
        let en = #"(?:refund(?:ed|s)?|reversal)"#
        // Bound the search to a short clause. Allow decimals and grouping
        // marks within a figure, but stop before an unrelated next sentence.
        let gap = #"(?:[^.,，。；;!?！？\r\n]|[.,](?=[0-9])){0,40}"#
        let zhBefore = [
            #"未(?:[獲获]|能|有|曾|完成|[有能]?(?:收到|安排))?"#, #"不(?:[獲获設设]|予|能|可|支持)"#,
            #"[沒没]有?(?:收到)?"#, #"[無无]法?"#, "等待", "等候", "申[請请]", "[將将][會会]?",
            "[預预][計计]", "是否已?"
        ]
        let zhAfter = [
            "失[敗败]", "未", "待", "不成功", "不[獲获]", "被拒", "被[駁驳]回", "拒[絕绝]",
            "[審审][核批]中", "申[請请]", "[處处]理中", "(?:正在|尚在|仍在|[開开]始)(?:[處处]理|[辦办]理)",
            "[將将]", "取消", "撤[銷销]", "[預预][計计]", "[?？]"
        ]
        let enBefore = [
            "no", "not", "non", "not yet", "cannot", "unable to", "failed", "awaiting", "pending",
            "requested", "required for", "waiting for", "request for", "apply for", "expecting", "not eligible for"
        ]
        let enAfter = [
            "fail(?:ed|ure)?", "declined", "rejected", "denied", "pending", "processing", "being processed",
            "in progress", "request(?:ed)?", "application", "not", "will", "cancel(?:led|ed)", "expected",
            "refused", "unsuccessful", "due", "scheduled", "on the way", "should arrive", "yet to", "initiated"
        ]
        func any(_ words: [String]) -> String { "(?:" + words.joined(separator: "|") + ")" }
        let rules = [
            any(zhBefore) + #"\s*"# + zh,
            zh + #"中(?=$|[\s。！!])"#,
            zh + gap + #"\s*"# + any(zhAfter),
            #"refundabl[ey]|refunding|\b"# + any(enBefore) + #"[\s-]*(?:(?:a|the|your|card)\s+)?"# + en,
            en + gap + #"(?:\s+(?:is\s+)?)?(?:[?？]|\b"# + any(enAfter) + #"\b)"#
        ]
        return try? NSRegularExpression(pattern: rules.joined(separator: "|"))
    }()

    static func isRefundCredit(_ text: String) -> Bool {
        let key = text.lowercased()
        guard ["退款", "退回款項", "退回款项", "已退回", "已退還車費", "已退还车费",
               "車費已退還", "车费已退还", "refund", "reversal"].contains(where: key.contains),
              !["回贈", "回赠", "cashback", "cash back"].contains(where: key.contains),
              let unsettledRefund else { return false }
        return unsettledRefund.firstMatch(in: key, range: NSRange(location: 0, length: key.utf16.count)) == nil
    }

    static func scan(_ entries: [Entry], requests: [String: Date] = [:],
                     now: Date = Date(), calendar: Calendar = .current) -> Report {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        let history = calendar.date(byAdding: .day, value: -90, to: start) ?? start
        let due = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        var report = Report()
        var lastShortcut: Entry?
        var last: [Charge: Int] = [:]
        var lastOnCard: [CardCharge: Int] = [:]
        var samples: [Merchant: [Entry]] = [:]
        var prior: [Stream: Entry] = [:]
        var credits: [Refund: [Entry]] = [:]
        var followUps: [FollowUp] = []

        // A tracked purchase can be older than the ordinary review window.
        let oldest = min(history, requests.values.min() ?? history)
        let rows = entries.filter {
            $0.date <= now && $0.amount > 0 && ($0.date >= oldest || $0.shortcut || requests[$0.id] != nil)
        }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }

        for (index, row) in rows.enumerated() {
            if row.shortcut { lastShortcut = row }
            let recent = row.date >= start
            if recent { report.recentCount += 1 }
            if row.date >= today {
                report.todayCount += 1
                if row.expense && row.confirmed { report.todayExpenses.append(row) }
            }
            let merchant = Merchant(name: row.merchantKey, currency: row.currency)
            let stream = Stream(merchant: merchant, account: row.accountKey)
            let known = !merchant.name.isEmpty
            if row.expense && row.confirmed {
                if let request = requests[row.id], request <= now, request >= calendar.startOfDay(for: row.date) {
                    followUps.append(FollowUp(entry: row, requested: request))
                } else if row.date >= history {
                    report.eligible.append(row)
                }
            }
            if known && row.income && row.confirmed && row.refundCredit {
                credits[Refund(stream: stream, amount: row.amount), default: []].append(row)
            }
            guard row.date >= history, row.expense || row.income else { continue }
            var duplicate = false
            if known {
                let key = Charge(merchant: merchant, amount: row.amount, income: row.income)
                // A different card can arrive between two matching alerts.
                // Keep the adjacent rule for missing suffixes. Look farther
                // back only when the current four digits match exactly.
                var candidate = last.updateValue(index, forKey: key)
                if let card = row.card, card.utf8.count == 4,
                   card.utf8.allSatisfy({ (48...57).contains($0) }) {
                    let onCard = CardCharge(charge: key, suffix: card)
                    let earlier = lastOnCard.updateValue(index, forKey: onCard)
                    if let i = candidate, let previousCard = rows[i].card, previousCard != card {
                        candidate = earlier
                    }
                }
                if let i = candidate, row.date.timeIntervalSince(rows[i].date) <= 300,
                   rows[i].card == nil || row.card == nil || rows[i].card == row.card {
                    duplicate = true
                    if recent {
                        report.findings.append(Finding(kind: .duplicate, entry: row, other: rows[i]))
                    }
                }
            }
            guard row.expense else { continue }
            if row.topUp {
                if recent { report.findings.append(Finding(kind: .topUp, entry: row)) }
                continue
            }
            guard known else { continue }
            var amounts = samples[merchant] ?? []
            let cutoff = calendar.date(byAdding: .day, value: -90, to: row.date) ?? history
            amounts.removeAll { $0.date < cutoff }
            if recent && !duplicate {
                if row.subscription, let prev = prior[stream],
                   prev.date >= cutoff, prev.date < calendar.startOfDay(for: row.date),
                   prev.amount != row.amount {
                    report.findings.append(Finding(kind: .subscription, entry: row, other: prev))
                } else if !row.subscription, amounts.count >= 3 {
                    let sorted = amounts.map(\.amount).sorted()
                    let lo = sorted[(sorted.count - 1) / 2], hi = sorted[sorted.count / 2]
                    let median = lo + (hi - lo) / 2
                    if row.amount / 3 >= median {
                        report.findings.append(Finding(kind: .unusual, entry: row, baseline: median))
                    }
                }
            }
            if row.confirmed && !duplicate {
                if row.subscription { prior[stream] = row }
                amounts.append(row)
                samples[merchant] = Array(amounts.suffix(20))
            }
        }

        // Match each explicitly identified credit at most once. Keep it visible for review.
        followUps.sort { $0.requested == $1.requested ? $0.entry.date < $1.entry.date : $0.requested < $1.requested }
        var cursor: [Refund: Int] = [:]
        for var follow in followUps {
            let row = follow.entry
            let merchant = Merchant(name: row.merchantKey, currency: row.currency)
            let key = Refund(stream: Stream(merchant: merchant, account: row.accountKey), amount: row.amount)
            let candidates = credits[key] ?? []
            var i = cursor[key] ?? 0
            while i < candidates.count && candidates[i].date < max(follow.requested, row.date) { i += 1 }
            if i < candidates.count {
                follow.credit = candidates[i]
                i += 1
            } else if follow.requested <= due {
                report.findings.append(Finding(kind: .refund, entry: row, requested: follow.requested))
            }
            cursor[key] = i
            report.followUps.append(follow)
        }
        if let lastShortcut, now.timeIntervalSince(lastShortcut.date) >= 72 * 3600 {
            report.findings.append(Finding(kind: .shortcut, entry: lastShortcut))
        }
        report.eligible.reverse()
        // Imported items often share a timestamp. Generate the full review
        // identity once per tied finding instead of twice per comparison.
        report.findings.sort { $0.entry.date > $1.entry.date }
        var offset = 0
        while offset < report.findings.count {
            let date = report.findings[offset].entry.date
            var end = offset + 1
            while end < report.findings.count, report.findings[end].entry.date == date { end += 1 }
            if end - offset > 1 {
                let ordered = report.findings[offset..<end].map { ($0.id, $0) }.sorted { $0.0 < $1.0 }
                for (index, item) in ordered.enumerated() {
                    report.findings[offset + index] = item.1
                }
            }
            offset = end
        }
        return report
    }
}
