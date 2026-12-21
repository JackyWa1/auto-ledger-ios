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

    static func isRefundCredit(_ text: String) -> Bool {
        let key = text.lowercased()
        return ["退款", "退回款項", "已退回", "refund", "reversal"].contains { key.contains($0) }
            && !["回贈", "回赠", "cashback", "cash back", "不設退款", "non-refundable"].contains { key.contains($0) }
    }

    static func scan(_ entries: [Entry], requests: [String: Date] = [:],
                     now: Date = Date(), calendar: Calendar = .current) -> Report {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        let history = calendar.date(byAdding: .day, value: -90, to: start) ?? start
        let due = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        var report = Report()
        var lastShortcut: Entry?
        var last: [Charge: Entry] = [:]
        var samples: [Merchant: [Entry]] = [:]
        var prior: [Stream: Entry] = [:]
        var credits: [Refund: [Entry]] = [:]
        var followUps: [FollowUp] = []

        // A tracked purchase can be older than the ordinary review window.
        let oldest = min(history, requests.values.min() ?? history)
        let rows = entries.filter {
            $0.date <= now && $0.amount > 0 && ($0.date >= oldest || $0.shortcut || requests[$0.id] != nil)
        }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }

        for row in rows {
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
                if let prev = last[key], row.date.timeIntervalSince(prev.date) <= 300,
                   prev.card == nil || row.card == nil || prev.card == row.card {
                    duplicate = true
                    if recent {
                        report.findings.append(Finding(kind: .duplicate, entry: row, other: prev))
                    }
                }
                last[key] = row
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
        report.findings.sort { lhs, rhs in
            if lhs.entry.date != rhs.entry.date { return lhs.entry.date > rhs.entry.date }
            return lhs.id < rhs.id
        }
        return report
    }
}
