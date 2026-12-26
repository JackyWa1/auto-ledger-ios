import SwiftUI
import SwiftData

@MainActor
struct SmartCheckView: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var center = DailyCheckCenter.shared
    @AppStorage("appLanguage") private var language = "system"
    @AppStorage(LedgerOptions.starryCats) private var starryCats = false
    @AppStorage("hideBalances") private var hideBalances = false
    @AppStorage("currentLedger") private var currentLedger = "個人"
    @AppStorage("smartCheckV1") private var saved = Data()
    private var snapshot: SmartCheckSnapshot { center.snapshot }
    private var history: SmartCheckHistory {
        (try? JSONDecoder().decode(SmartCheckHistory.self, from: saved)) ?? SmartCheckHistory()
    }
    @State private var tab = 0
    @State private var editing: LedgerTransaction?
    @State private var choosing = false
    @State private var selection: String?
    @State private var requested = Date()
    @State private var search = ""

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: language)
    }

    private var checkCard: Color { starryCats ? StarryPalette.card : Theme.card }
    private var secondary: Color { starryCats ? StarryPalette.secondary : Theme.secondaryText }

    private var masked: Bool { hideBalances || FeatureStore.hideBalances }

    private var ready: Bool {
        guard let digest = center.digest else { return false }
        return center.ledger == currentLedger && digest.currency == FeatureStore.displayCurrency
            && Calendar.current.isDateInToday(digest.day)
    }

    private func store(_ state: SmartCheckHistory) {
        guard !masked, ready, let data = try? JSONEncoder().encode(state) else { return }
        // DailyCheckMonitor observes this key and schedules just one new scan.
        saved = data
    }

    private func edit(_ record: SmartCheckRecord) {
        // Resolve only the tapped transaction on the main context. A matching
        // fingerprint alone isn't enough for intentionally identical items.
        guard !masked, ready else { return }
        let fingerprint = record.fingerprint
        let request = FetchDescriptor<LedgerTransaction>(
            predicate: #Predicate { $0.fingerprint == fingerprint })
        guard let rows = try? context.fetch(request),
              let tx = rows.first(where: { $0.persistentModelID == record.id }),
              !tx.isTrashed, FeatureStore.ledgerMatches(tx.ledgerName, currentLedger),
              !AccountBalanceCalculator.isHiddenAccount(tx.accountName),
              !AccountBalanceCalculator.isHiddenAccount(tx.destinationAccount)
        else {
            center.refresh()
            return
        }
        editing = tx
    }

    private func updateRequest(_ id: String, date: Date?) {
        var state = history
        state.requests[id] = date
        store(state)
    }

    var body: some View {
        ScrollView {
            if masked {
                Label(t("已隱藏結餘。請喺「一般」取消隱藏，先至核對帳目。", "Turn off Hide balances in General to review transactions."), systemImage: "eye.slash")
                    .accessibilityIdentifier("smartCheck.masked")
                    .padding()
            } else if ready {
                content
            } else if center.failed {
                Button(t("暫時讀唔到交易，撳呢度再試", "Can’t load transactions. Try again.")) {
                    center.refresh()
                }.padding()
            } else {
                ProgressView(t("整理緊交易…", "Reading transactions…")).padding()
            }
        }
        .background(starryCats ? StarryPalette.canvas : Theme.background)
        .foregroundStyle(starryCats ? Color.white : Theme.text)
        .navigationTitle(t("智能查錯", "Smart Check"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if !ready { center.ensureLoaded() } }
        .refreshable {
            await center.refresh()
            await center.waitForRefresh()
        }
        .onChange(of: masked) { _, hidden in
            if hidden { choosing = false; editing = nil }
        }
        .onChange(of: currentLedger) { _, _ in
            choosing = false
            editing = nil
        }
        .sheet(item: $editing, onDismiss: { center.refresh(debounce: true) }) { tx in
            TransactionEditorView(transaction: tx)
        }
        .sheet(isPresented: $choosing) { refundPicker }
        .privacySensitive()
    }

    private var content: some View {
        let report = snapshot.report
        let open = snapshot.open
        let shown = tab == 2 ? snapshot.reviewed : open
        return LazyVStack(alignment: .leading, spacing: 14) {
            if starryCats, let digest = snapshot.digest {
                StarryReviewHeader(digest: digest, amount: snapshot.spend.map { LedgerFormat.display($0) } ?? "—",
                                   open: open.count, today: report.todayCount, recent: report.recentCount)
            } else {
                classicSummary
            }
            DailyReminderToggle()
                .padding(.horizontal, 4)
            Picker(t("檢查項目", "Checks"), selection: $tab) {
                Text(t("待核對", "Review")).tag(0)
                Text(t("跟進退款", "Refunds")).tag(1)
                Text(t("已核對", "Reviewed")).tag(2)
            }.pickerStyle(.segmented)
            if tab == 1 {
                refundList
            } else {
                if shown.isEmpty {
                    Label(tab == 0 ? t("暫時冇項目要核對", "Nothing to review right now")
                          : t("未有已核對項目", "No reviewed items yet"), systemImage: "checkmark.circle")
                        .padding(.vertical, 12)
                }
                ForEach(shown) { finding in
                    card(finding, done: tab == 2)
                }
            }
            Text(t("只可以檢查已記錄嘅交易。完全冇收到通知嘅消費，未必發現到。下拉可重新檢查。",
                   "Only recorded transactions can be checked. Missing notifications can go undetected. Pull down to check again."))
                .font(.footnote).foregroundStyle(secondary)
        }.padding()
    }

    private var classicSummary: some View {
        let report = snapshot.report
        let open = snapshot.open
        return VStack(alignment: .leading, spacing: 12) {
            Text(t("雙貓每日總結", "Daily cat summary"))
                .font(.headline).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("smartCheck.dailySummary")
            HStack {
                MeowneyLogoAvatar(size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("今日已確認支出", "Confirmed spending today")).font(.caption)
                    Text(snapshot.spend.map { LedgerFormat.display($0) } ?? "—")
                        .font(.title2.bold()).monospacedDigit()
                }
            }
            if let digest = snapshot.digest {
                DailyCatSummary(digest: digest, open: open.count)
            }
            Divider()
            Text(t("今日 \(report.todayCount) 筆交易 · \(open.count) 項待核對",
                   "\(report.todayCount) transactions today · \(open.count) to review")).font(.subheadline.bold())
            Text(t("已查最近 30 日 \(report.recentCount) 筆可見交易，另查跟進中退款同捷徑紀錄。只喺本機分析，唔會自動改帳。",
                   "Checked \(report.recentCount) visible entries in the last 30 days, plus refund requests and Shortcut activity. On device only. No automatic edits."))
                .font(.footnote).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func details(_ item: SmartCheck.Finding) -> (String, String, String) {
        switch item.kind {
        case .duplicate:
            return (t("可能重複入帳", "Possible duplicate"), "square.on.square",
                    t("兩筆交易相隔 5 分鐘內，商戶、幣種同金額相同。請核對有冇扣兩次錢。",
                      "Same merchant, currency and amount within 5 minutes. Check whether both charges went through."))
        case .topUp:
            return (t("八達通增值", "Octopus top-up"), "arrow.left.arrow.right",
                    t("如果有記低八達通消費，可以將增值改做轉帳，避免計多次支出。",
                      "If you also log Octopus spending, consider recording this top-up as a transfer."))
        case .unusual:
            let amount = LedgerTransaction.format(amountMinor: item.baseline ?? 0, currencyCode: item.entry.currency)
            return (t("金額比平時高", "Unusually high amount"), "chart.line.uptrend.xyaxis",
                    t("過去 90 日喺呢間商戶嘅支出中位數係 \(amount)。今次至少係 3 倍（按最近 20 筆以內嘅已確認支出計）。",
                      "Median of up to 20 earlier charges here in 90 days was \(amount). This is at least 3 times as much."))
        case .subscription:
            return (t("訂閱金額有變", "Subscription price changed"), "repeat",
                    t("同一戶口今次同上次扣款唔同，睇吓有冇轉計劃或者優惠完咗。",
                      "This charge differs from the previous one on this account. Check for plan changes or expired offers."))
        case .refund:
            let day = item.requested?.formatted(date: .abbreviated, time: .omitted) ?? ""
            return (t("退款待核對", "Check refund"), "arrow.uturn.backward.circle",
                    t("\(day) 申請，已過 7 日。未見相符嘅全額退款，請核對入帳紀錄。",
                      "Requested \(day), at least 7 days ago. No matching full refund found. Check the account."))
        case .shortcut:
            return (t("捷徑記錄中斷？", "Check Shortcut activity"), "bolt",
                    t("上次捷徑交易係 \(item.entry.date.formatted())。已經 72 小時冇新紀錄，期間冇消費亦屬正常。",
                      "Last Shortcut entry was \(item.entry.date.formatted()), at least 72 hours ago. This can be normal if you haven't spent anything."))
        }
    }

    private func card(_ item: SmartCheck.Finding, done: Bool) -> some View {
        let (title, icon, explanation) = details(item)
        return VStack(alignment: .leading, spacing: 12) {
            if starryCats {
                Label(title, systemImage: icon).font(.headline)
                    .foregroundStyle(done ? StarryPalette.mint : StarryPalette.gold)
            } else {
                Label(title, systemImage: icon).font(.headline)
            }
            Text(explanation).font(.subheadline)
            if item.kind == .shortcut {
                NavigationLink { CaptureChecklistView() } label: {
                    Text(t("核對捷徑設定", "Check Shortcut setup")).frame(minHeight: 44)
                }
            } else {
                transactionButton(item.entry)
                if let other = item.other { transactionButton(other) }
            }
            Button {
                var updated = history
                let key = SmartCheckHistory.reviewKey(item)
                if done { updated.reviewed.remove(key) } else { updated.reviewed.insert(key) }
                store(updated)
            } label: {
                Label(done ? t("還原至待核對", "Return to review") : t("標記已核對", "Mark reviewed"),
                      systemImage: done ? "arrow.uturn.backward" : "checkmark")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered).tint(starryCats ? StarryPalette.lavender : Theme.accentLight)
        }.padding().background(checkCard, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func transactionButton(_ entry: SmartCheck.Entry, picking: Bool = false) -> some View {
        if let tx = snapshot.records[entry.id] {
            Button {
                if picking {
                    selection = entry.id
                    requested = Date()
                } else {
                    edit(tx)
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tx.merchant).font(.subheadline.bold())
                        Text(tx.formattedAmount).monospacedDigit()
                        Text(entry.date.formatted() + " · " + tx.accountName)
                        Text(tx.source.localizedLabel + (entry.confirmed ? "" : t(" · 待確認", " · Pending")))
                    }.font(.caption).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }.padding(12).background(starryCats ? StarryPalette.canvas : Theme.cardLight, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain)
        }
    }

    private var refundList: some View {
        Group {
            Button {
                selection = nil
                search = ""
                choosing = true
            } label: {
                Label(t("跟進一筆退款", "Track a refund"), systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent).tint(starryCats ? StarryPalette.addButton : Theme.accentFill)
            Text(t("揀一筆已確認支出同申請日。滿 7 日仍未見同商戶、戶口、幣種同金額嘅退款收入，就會提示你。停止跟進唔會改帳。",
                   "Choose a purchase and request date. After 7 days we flag refunds without a matching credit for the same merchant, account, currency and amount. Stopping tracking leaves transactions unchanged."))
                .font(.footnote).foregroundStyle(secondary)
            ForEach(snapshot.report.followUps) { follow in
                VStack(alignment: .leading, spacing: 10) {
                    Text(t("申請日 ", "Requested ") + follow.requested.formatted(date: .abbreviated, time: .omitted))
                    transactionButton(follow.entry)
                    if let credit = follow.credit {
                        Text(t("可能已退款，請核對", "Possible refund found")).font(.headline)
                        transactionButton(credit)
                    }
                    Button(t("停止跟進", "Stop tracking")) { updateRequest(follow.id, date: nil) }
                        .frame(minHeight: 44)
                }.padding().background(checkCard, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var refundPicker: some View {
        NavigationStack {
            Group {
                if masked || !ready {
                    Text(t("暫時未能顯示交易", "Transactions unavailable"))
                } else if let id = selection, let tx = snapshot.records[id] {
                    Form {
                        Text(tx.merchant + " · " + tx.formattedAmount)
                        DatePicker(t("申請日", "Requested"), selection: $requested,
                                   in: Calendar.current.startOfDay(for: tx.createdAt)...max(Date(), tx.createdAt),
                                   displayedComponents: .date)
                        Button(t("開始跟進", "Start tracking")) {
                            let day = Calendar.current.startOfDay(for: requested)
                            guard day <= Date(), day >= Calendar.current.startOfDay(for: tx.createdAt) else { return }
                            updateRequest(id, date: day)
                            choosing = false
                        }
                    }
                } else {
                    let matches = snapshot.report.eligible.filter {
                        search.isEmpty || snapshot.records[$0.id]?.merchant.localizedCaseInsensitiveContains(search) == true
                    }
                    List {
                        Section(t("近 120 日已確認支出", "Confirmed purchases in the last 120 days")) {
                            if matches.isEmpty { Text(t("冇符合嘅交易", "No matching transactions")) }
                            ForEach(matches, id: \.id) { row in transactionButton(row, picking: true) }
                        }
                    }.searchable(text: $search, prompt: t("搜尋商戶", "Search merchants"))
                }
            }
            .navigationTitle(t("跟進退款", "Track a refund"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) { choosing = false }
                }
            }
        }
    }
}
