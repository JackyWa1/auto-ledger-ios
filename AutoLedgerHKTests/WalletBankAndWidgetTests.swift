import XCTest
import SwiftData
@testable import AutoLedgerHK

final class WalletBankAndWidgetTests: XCTestCase {
    private func item(_ sender: String?, _ seconds: Double, _ merchant: String,
                      source: TransactionSource = .shortcut) -> LedgerTransaction {
        LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_797_000_000 + seconds),
            amountMinor: 3800, currencyCode: "HKD", direction: .expense,
            merchant: merchant, category: .dining, sender: sender,
            fingerprint: UUID().uuidString, source: source, status: .pending)
    }

    private func defaultsTest(_ test: (UserDefaults) throws -> Void) throws {
        let suite = "Meowneys.tests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        try test(store)
    }

    @MainActor
    private func withLedger(_ test: @MainActor (ModelContext, UserDefaults) throws -> Void) throws {
        let model = try ModelContainer(for: LedgerTransaction.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try defaultsTest { store in
            store.set(true, forKey: WalletBankPairing.settingKey)
            try test(model.mainContext, store)
        }
    }

    @MainActor
    func testInclusiveWindowAndOffByDefault() throws {
        try withLedger { context, store in
            let kept = item("銀包", 0, "Cafe Aurora")
            context.insert(kept)
            try context.save()
            let incoming = item("Mox", 10, "Market Store")
            incoming.status = .confirmed
            store.removeObject(forKey: WalletBankPairing.settingKey)
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: incoming, store: store))
            store.set(true, forKey: WalletBankPairing.settingKey)
            let late = item("Mox", 10.01, "Market Store")
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: late, store: store))
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: incoming, store: store), .duplicate)
            XCTAssertEqual(kept.status, .pending)
            XCTAssertTrue(kept.needsReview)
            XCTAssertTrue(kept.note.contains(WalletBankPairing.reviewMarker))
        }
    }

    @MainActor
    func testOnlyBankAndWalletExpenseInSameLedgerAndCurrency() throws {
        try withLedger { context, store in
            let bank = item("BOCHK 中銀香港", 8, "Market Store")
            context.insert(bank)
            try context.save()
            let refund = item("Wallet", 4, "Cafe Aurora")
            refund.directionRaw = TransactionDirection.income.rawValue
            let otherCurrency = item("Wallet", 4, "Cafe Aurora")
            otherCurrency.currencyCode = "CNY"
            let otherLedger = item("Wallet", 4, "Cafe Aurora")
            otherLedger.ledgerName = "家庭"
            let otherAmount = item("Wallet", 4, "Cafe Aurora")
            otherAmount.amountMinor = 3810
            for other in [refund, otherCurrency, otherLedger, otherAmount,
                          item("BOCHK 中銀香港", 4, "Market Store"), item("拼多多", 4, "Cafe Aurora"),
                          item("Wallet", 4, "Cafe Aurora", source: .manual)] {
                XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: other, store: store))
            }
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Apple Pay", 0, "Cafe Aurora"), store: store), .duplicate)
        }
    }

    @MainActor
    func testTwoPurchasesAndReplayedBankEvent() throws {
        try withLedger { context, store in
            let first = item("Wallet", 0, "Cafe Aurora")
            let second = item("Wallet", 3, "Cafe Aurora")
            let event = item("Mox", 2, "Market Store")
            context.insert(first)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: event, store: store), .duplicate)
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Mox", 3, "Cafe Aurora"), store: store))
            context.insert(second)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: event, store: store), .duplicate)
            XCTAssertTrue(second.note.isEmpty)
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Mox", 5, "Market Store"), store: store), .duplicate)
            XCTAssertTrue(second.note.contains(WalletBankPairing.marker))
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<LedgerTransaction>()), 2)
        }
    }

    @MainActor
    func testOriginalMerchantRuleStillWorksAfterTenSeconds() throws {
        try withLedger { context, store in
            let first = item("Wallet", 0, "Cafe Aurora")
            context.insert(first)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Mox", 12, "Cafe Aurora"), store: store), .duplicate)
            XCTAssertFalse(first.note.contains(WalletBankPairing.reviewMarker))
        }
    }


    @MainActor
    func testReplayedSecondCaptureAcrossMinuteCannotTakeTheNextPurchase() throws {
        try withLedger { context, store in
            let first = item("Wallet", 56, "Cafe Aurora")
            let event = item("Mox", 59, "Market Store")
            let fields = ["3800", "Market Store", "Mox"]
            let bucket = Int(event.createdAt.timeIntervalSince1970 / 60)
            let previous = TransactionImporter.minuteBoundaryAlternateFingerprints(
                normalizedFields: fields, legacyFields: fields, previousMinuteBucket: bucket)
            event.fingerprint = try XCTUnwrap(previous.first)
            context.insert(first)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: event, store: store), .duplicate)

            let replay = item("Mox", 61, "Market Store")
            replay.fingerprint = BankMessageParser.fingerprint(for:
                TransactionImporter.shortcutFingerprintSeed(fields: fields, dateSeed: "minute-\(bucket + 1)"))
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: replay,
                store: store, previousMinuteFingerprint: previous.first), .duplicate)
            let next = item("Wallet", 60, "Paper Shop")
            context.insert(next)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: replay,
                store: store, previousMinuteFingerprint: previous.first), .duplicate)
            XCTAssertTrue(next.note.isEmpty)
            XCTAssertFalse(next.needsReview)
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(context: context,
                candidate: item("Mox", 62, "Another Shop"), store: store,
                previousMinuteFingerprint: "other-notification"), .duplicate)
            XCTAssertTrue(next.note.contains(WalletBankPairing.marker))
        }
    }

    func testReplayWindowUsesSecondTimestampAndSupportsOlderReceipts() throws {
        try defaultsTest { store in
            let first = item("Wallet", 45, "Cafe Aurora")
            let second = item("Mox", 55, "Market Store")
            WalletBankPairing.remember(first, second, store: store)
            func replay(_ elapsed: Double) -> Bool {
                let owners = WalletBankPairing.replayOwners(for: "new-bucket", store: store,
                    previousMinuteFingerprint: second.fingerprint,
                    capturedAt: second.createdAt.addingTimeInterval(elapsed))
                return WalletBankPairing.contains(first, in: owners)
            }
            XCTAssertTrue(replay(60))
            XCTAssertFalse(replay(60.01))
            XCTAssertFalse(replay(-1))
            let encoded = try XCTUnwrap(store.data(forKey: WalletBankPairing.cacheKey))
            var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
            old[0].removeValue(forKey: "secondAt")
            store.set(try JSONSerialization.data(withJSONObject: old), forKey: WalletBankPairing.cacheKey)
            XCTAssertFalse(replay(6))
            XCTAssertTrue(WalletBankPairing.contains(first, in:
                WalletBankPairing.replayOwners(for: second.fingerprint, store: store)))
        }
    }

    @MainActor
    func testSeparateIssuingBanksDoNotConsumeSamePriceExpenses() throws {
        for enabled in [false, true] {
            for shop in ["Cafe Aurora", BankMessageParser.unknownMerchant] {
                try withLedger { context, store in
                    store.set(enabled, forKey: WalletBankPairing.settingKey)
                    let first = item("Ｍｏｘ Bank", 0, shop)
                    first.cardLast4 = "••1234"
                    first.needsReview = true
                    let other = item("匯豐銀行", 3, "Cafe Aurora")
                    other.cardLast4 = "5678"
                    other.status = .confirmed
                    context.insert(first)
                    try context.save()
                    XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: other, store: store))
                    XCTAssertTrue(first.note.isEmpty)
                    XCTAssertTrue(first.needsReview)
                    XCTAssertEqual(first.status, .pending)
                    XCTAssertEqual(first.merchant, shop)
                    XCTAssertEqual(first.cardLast4, "••1234")
                }
            }
        }
    }

    @MainActor
    func testMerchantMatchWinsOverCloserSamePriceOrMissingMerchant() throws {
        for enabled in [false, true] {
            for closerShop in [BankMessageParser.unknownMerchant, "Paper Shop"] {
                try withLedger { context, store in
                    store.set(enabled, forKey: WalletBankPairing.settingKey)
                    let actual = item("銀包", 0, "麥當勞")
                    let closer = item("Wallet", 9, closerShop)
                    let event = item("Mox", 10, "MCDONALD'S HK")
                    context.insert(actual)
                    context.insert(closer)
                    try context.save()
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: event, store: store), .duplicate)
                    XCTAssertTrue(actual.note.contains("已合併重複通知"))
                    XCTAssertFalse(actual.needsReview)
                    XCTAssertTrue(closer.note.isEmpty)
                    XCTAssertEqual(closer.merchant, closerShop)
                    XCTAssertFalse(closer.needsReview)
                    if enabled {
                        XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(context: context,
                            candidate: item("Mox", 11, "Paper Shop"), store: store), .duplicate)
                        XCTAssertTrue(closer.note.contains(WalletBankPairing.marker))
                        XCTAssertFalse(closer.note.contains(WalletBankPairing.reviewMarker))
                    }
                }
            }
        }
    }

    @MainActor
    func testDisablingOptionalPairingCannotReuseAnAlreadyPairedPurchase() throws {
        try withLedger { context, store in
            let first = item("Wallet", 0, "Cafe Aurora")
            context.insert(first)
            try context.save()
            let event = item("Mox", 2, "Market Store")
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: event, store: store), .duplicate)
            let originalNote = first.note
            store.set(false, forKey: WalletBankPairing.settingKey)
            let later = item("Mox", 120, "Cafe Aurora")
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: later, store: store))
            XCTAssertEqual(first.note, originalNote)
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: event, store: store), .duplicate)
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: item("Mox", 9, "Another Shop"), store: store))
        }
    }

    @MainActor
    func testKnownAccountAndUserNoteSurvivePendingMatch() throws {
        for account in ["旅行儲蓄戶口", "家庭信用卡", "八達通", "PayMe", "信用卡 1234", "基金", "Current"] {
            try withLedger { context, store in
                let kept = item("Wallet", 0, "Cafe Aurora")
                kept.accountName = account
                kept.note = "唔係定期交易自動產生嗰種"
                let bank = item("Mox", 4, "Cafe Aurora")
                bank.accountName = "Mox 5678"
                context.insert(kept)
                try context.save()
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: bank, store: store), .duplicate)
                XCTAssertEqual(kept.accountName, account)
                XCTAssertTrue(kept.note.hasPrefix("唔係定期交易自動產生嗰種"))
                XCTAssertNil(TransactionImporter.mergedRecurringFingerprintHash(kept.note))
            }
        }
    }

    @MainActor
    func testSubscriptionCanOnlyMatchOneOccurrenceAcrossImportAndSweep() throws {
        try withLedger { context, store in
            let bank = item("Mox", 0, "Cafe Aurora")
            bank.note = "家庭月費"
            let first = item(nil, 5, "Cafe Aurora")
            first.fingerprint = "recurring-synthetic-rule-A"
            let second = item(nil, 6, "Cafe Aurora")
            second.fingerprint = "recurring-synthetic-rule-B"
            context.insert(bank)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: first, store: store), .duplicate)
            XCTAssertTrue(bank.note.hasPrefix("家庭月費"))
            XCTAssertFalse(bank.note.contains(first.fingerprint))
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: second, store: store))
            let note = bank.note
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: first, store: store), .duplicate)
            XCTAssertEqual(bank.note, note)
            context.insert(second)
            try context.save()
            TransactionImporter.mergeExistingSubscriptionDuplicates(context: context)
            XCTAssertFalse(second.isTrashed)
            XCTAssertFalse(bank.isTrashed)
        }
    }

    @MainActor
    func testSubscriptionReplayPrefersItsRecordedBankEntry() throws {
        for sweep in [false, true] {
            try withLedger { context, store in
                let first = item("Mox", 0, "Cafe Aurora")
                let generated = item(nil, 900, "Cafe Aurora", source: .manual)
                generated.fingerprint = "recurring-test-cycle-A"
                let other = item("Mox", 899, "Cafe Aurora")
                context.insert(first)
                try context.save()
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: generated, store: store), .duplicate)
                let previous = first.note
                context.insert(other)
                try context.save()

                if sweep {
                    context.insert(generated)
                    try context.save()
                    TransactionImporter.mergeExistingSubscriptionDuplicates(context: context)
                    XCTAssertTrue(generated.isTrashed)
                } else {
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: generated, store: store), .duplicate)
                }
                XCTAssertEqual(first.note, previous)
                XCTAssertFalse(first.isTrashed)
                XCTAssertTrue(other.note.isEmpty)
                XCTAssertFalse(other.isTrashed)
                let second = item(nil, 901, "Cafe Aurora", source: .manual)
                second.fingerprint = "recurring-test-cycle-B"
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: second, store: store), .duplicate)
                XCTAssertEqual(TransactionImporter.mergedRecurringFingerprintHash(other.note),
                    TransactionImporter.recurringFingerprintHash(second.fingerprint))
            }
        }
    }

    @MainActor
    func testSweepDoesNotSubstituteAnotherPaymentForConfirmedPair() throws {
        try withLedger { context, _ in
            let first = item("Mox", 0, "Cafe Aurora")
            let generated = item(nil, 900, "Cafe Aurora", source: .manual)
            generated.fingerprint = "recurring-test-confirmed"
            first.status = .confirmed
            generated.status = .confirmed
            TransactionImporter.recordSubscriptionPair(keeper: first, generated: generated)
            let other = item("Mox", 898, "Cafe Aurora")
            for row in [first, generated, other] { context.insert(row) }
            try context.save()
            TransactionImporter.mergeExistingSubscriptionDuplicates(context: context)
            XCTAssertTrue(other.note.isEmpty)
            XCTAssertFalse(other.isTrashed)
            XCTAssertFalse(first.isTrashed)
            XCTAssertFalse(generated.isTrashed)
        }
    }

    @MainActor
    func testRecordedPairCannotClaimAnotherLedgerOrCurrency() throws {
        for variant in 0..<4 {
            try withLedger { context, store in
                let old = item("Mox", 0, "Cafe Aurora")
                let generated = item(nil, 900, "Cafe Aurora", source: .manual)
                generated.fingerprint = "recurring-test-separate"
                TransactionImporter.recordSubscriptionPair(keeper: old, generated: generated)
                switch variant {
                case 0: old.ledgerName = "Family"
                case 1: old.currencyCode = "USD"
                case 2: old.isTrashed = true
                default: old.directionRaw = TransactionDirection.income.rawValue
                }
                context.insert(old)
                try context.save()
                XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: generated, store: store))
            }
        }
    }

    func testEditingSubscriptionHidesReceiptAndPreservesItOnSave() {
        let id = TransactionImporter.recurringFingerprintHash("recurring-mobile-2026")
        let system = "定期交易自動產生：" + id + "・已合併重複通知"
        let raw = "公司報銷・" + system + "・保留收據"
        let note = TransactionImporter.SubscriptionNote(raw)
        XCTAssertTrue(note.paired)
        XCTAssertEqual(note.editable, "公司報銷・保留收據")
        XCTAssertEqual(note.display(label: "已配對訂閱"), "公司報銷・保留收據・已配對訂閱")
        XCTAssertEqual(note.saving(note.editable), raw)
        for text in ["", "家庭開支", "Client・Team", "旅行團\n旅行"] {
            let updated = note.saving(text)
            XCTAssertEqual(TransactionImporter.mergedRecurringFingerprintHash(updated), id)
            XCTAssertEqual(TransactionImporter.SubscriptionNote(updated).editable, text)
            XCTAssertFalse(TransactionImporter.SubscriptionNote(updated).display(label: "Paired").contains(id))
        }
    }

    func testEditingOrdinaryNotesNeverConvertsProseToPair() {
        for raw in ["", "已合併重複通知", "定期交易自動產生", "唔係定期交易自動產生・已合併重複通知",
                    "定期交易自動產生：12月・已合併重複通知", "轉入：家庭・測試", "已退款配對"] {
            let note = TransactionImporter.SubscriptionNote(raw)
            XCTAssertFalse(note.paired)
            XCTAssertEqual(note.editable, raw)
            XCTAssertEqual(note.display(label: "已配對訂閱"), raw)
            XCTAssertEqual(note.saving("試改"), "試改")
        }
        let older = TransactionImporter.SubscriptionNote("定期交易自動產生・已合併重複通知")
        XCTAssertTrue(older.paired)
        XCTAssertEqual(older.display(label: "Paired"), "Paired")
        XCTAssertTrue(TransactionImporter.noteHasMarker(older.saving("家庭"), "已合併重複通知"))
    }

    @MainActor
    func testSubscriptionCannotLoseReviewFromEitherSideOrEnterBatch() throws {
        for flaggedBank in [false, true] {
            for generatedFirst in [false, true] {
                try withLedger { context, store in
                    let bank = item("Mox", 0, "Cafe Aurora")
                    let generated = item(nil, 3600, "Cafe Aurora", source: .manual)
                    generated.fingerprint = "recurring-test-review"
                    bank.needsReview = flaggedBank
                    generated.needsReview = !flaggedBank
                    let kept = generatedFirst ? generated : bank
                    let incoming = generatedFirst ? bank : generated
                    context.insert(kept)
                    try context.save()
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: incoming, store: store), .duplicate)
                    XCTAssertEqual(kept.status, .pending)
                    XCTAssertTrue(kept.needsReview)
                    for hold in [false, true] {
                        let plan = PendingReviewPlan([kept], holdDuplicates: hold, scanAll: true)
                        XCTAssertTrue(plan.batch.isEmpty)
                        XCTAssertTrue(plan.rows(.review).first === kept)
                    }
                }
            }
        }
    }

    @MainActor
    func testPairedSubscriptionStaysHeldAndRejectsThirdCharge() throws {
        try withLedger { context, store in
            let bank = item("Mox", 0, "Cafe Aurora")
            bank.needsReview = true
            let generated = item(nil, 3600, "Cafe Aurora", source: .manual)
            generated.fingerprint = "recurring-test-flagged"
            let wallet = item("Wallet", 6, "Cafe Aurora")
            wallet.status = .confirmed
            context.insert(bank)
            try context.save()
            for next in [generated, wallet] {
                // A third charge must not be absorbed by an already paired subscription.
                let result = TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: next, store: store)
                if next === generated {
                    XCTAssertEqual(result, .duplicate)
                } else {
                    XCTAssertNil(result)
                }
                XCTAssertEqual(bank.status, .pending)
                XCTAssertTrue(bank.needsReview)
                XCTAssertTrue(PendingQueue.batchConfirmable([bank]).isEmpty)
            }
        }
    }

    @MainActor
    func testPendingWalletCaptureInheritsBankWarningWithoutChangingConfirmedHistory() throws {
        for confirmed in [false, true] {
            try withLedger { context, store in
                let wallet = item("Wallet", 0, "Cafe Aurora")
                if confirmed { wallet.status = .confirmed }
                let bank = item("Mox", 5, "Cafe Aurora")
                bank.needsReview = true
                context.insert(wallet)
                try context.save()
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: bank, store: store), .duplicate)
                XCTAssertEqual(wallet.status, confirmed ? .confirmed : .pending)
                XCTAssertEqual(wallet.needsReview, !confirmed)
                XCTAssertTrue(PendingReviewPlan([wallet], holdDuplicates: false, scanAll: false).batch.isEmpty)
            }
        }
    }

    @MainActor
    func testKnownMerchantCannotResolveOutstandingAmountConflict() throws {
        try withLedger { context, store in
            let bank = item("Mox", 0, BankMessageParser.unknownMerchant)
            bank.rawMessage = "Mox HKD 38.00 / alternate amount HKD 83.00"
            bank.needsReview = true
            bank.cardLast4 = "5678"
            let wallet = item("Wallet", 5, "Cafe Aurora")
            wallet.cardLast4 = "5678"
            wallet.status = .confirmed
            context.insert(bank)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: wallet, store: store), .duplicate)
            XCTAssertEqual(bank.merchant, wallet.merchant)
            XCTAssertEqual(bank.status, .pending)
            XCTAssertTrue(bank.needsReview)
            XCTAssertTrue(PendingQueue.batchConfirmable([bank]).isEmpty)

            let generated = item(nil, 3600, "Cafe Aurora", source: .manual)
            generated.fingerprint = "recurring-test-third"
            generated.status = .confirmed
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: generated, store: store), .duplicate)
            XCTAssertEqual(bank.status, .pending)
            XCTAssertTrue(bank.needsReview)
            XCTAssertTrue(PendingReviewPlan([bank], holdDuplicates: true, scanAll: true).batch.isEmpty)
        }
    }

    @MainActor
    func testCleanMatchesStillAllowBatchAndConfirmedInheritance() throws {
        for confirmed in [false, true] {
            try withLedger { context, store in
                let wallet = item("Wallet", 0, "Cafe Aurora")
                let bank = item("Mox", 5, "Cafe Aurora")
                if confirmed { bank.status = .confirmed }
                context.insert(wallet)
                try context.save()
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: bank, store: store), .duplicate)
                XCTAssertEqual(wallet.status, confirmed ? .confirmed : .pending)
                XCTAssertFalse(wallet.needsReview)
                XCTAssertEqual(PendingReviewPlan([wallet], holdDuplicates: true, scanAll: true).batch.count,
                               confirmed ? 0 : 1)
            }
        }
    }

    @MainActor
    func testRecurringOwnerRecognizesAbsorbedShortcutAndMinuteReplay() throws {
        for enabled in [false, true] {
            for source in ["Mox", "Wallet"] {
                try withLedger { context, store in
                    store.set(enabled, forKey: WalletBankPairing.settingKey)
                    let rule = item(nil, 3600, "Aurora Mobile", source: .manual)
                    rule.fingerprint = "recurring-synthetic-A"
                    let notification = item(source, 58, "Aurora Mobile")
                    context.insert(rule)
                    try context.save()
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: notification, store: store), .duplicate)
                    XCTAssertEqual(rule.createdAt, notification.createdAt)
                    let retry = item(source, 59, "Aurora Mobile")
                    retry.fingerprint = notification.fingerprint
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: retry, store: store), .duplicate)
                    let next = item(source == "Mox" ? "Wallet" : "Mox", 60, "Aurora Mobile")
                    context.insert(next)
                    try context.save()
                    let minute = item(source, 61, "Aurora Mobile")
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: minute, store: store,
                        previousMinuteFingerprint: notification.fingerprint), .duplicate)
                    XCTAssertTrue(next.note.isEmpty)
                    let other = item(source, 62, "Aurora Mobile")
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: other, store: store), .duplicate)
                    XCTAssertTrue(next.note.contains(WalletBankPairing.marker))
                    XCTAssertFalse(other.needsReview)
                }
            }
        }
    }

    @MainActor
    func testRegularWalletMatchAlsoConsumesOnlyOnePartner() throws {
        for source in ["Wallet", "Mox"] {
            try withLedger { context, store in
                store.removeObject(forKey: WalletBankPairing.settingKey)
                let first = item(source, 1, "Aurora Mobile")
                let other = source == "Wallet" ? "Mox" : "Wallet"
                let bank = item(other, 3, "Aurora Mobile")
                context.insert(first)
                try context.save()
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: bank, store: store), .duplicate)
                let secondCharge = item(other, 6, "Aurora Mobile")
                XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: secondCharge, store: store))
                let next = item(source, 8, "Aurora Mobile")
                context.insert(next)
                try context.save()
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: bank, store: store), .duplicate)
                XCTAssertTrue(next.note.isEmpty)
                XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: secondCharge, store: store), .duplicate)
                XCTAssertFalse(next.note.isEmpty)
            }
        }
    }

    @MainActor
    func testThirdSubscriptionNotificationRequiresReviewWithoutSwallowingPurchase() throws {
        for generatedFirst in [false, true] {
            for source in ["Wallet", "Mox"] {
                try withLedger { context, store in
                    let rule = item(nil, 3600, "Aurora Mobile", source: .manual)
                    rule.fingerprint = "recurring-synthetic-A"
                    let bank = item(source, 5, "Aurora Mobile")
                    bank.status = .confirmed
                    let kept = generatedFirst ? rule : bank
                    let incoming = generatedFirst ? bank : rule
                    context.insert(kept)
                    try context.save()
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: incoming, store: store), .duplicate)
                    let other = source == "Mox" ? "Wallet" : "Mox"
                    let third = item(other, 15, "Aurora Mobile")
                    third.status = .confirmed
                    third.cashbackMinor = 28
                    let original = kept.note
                    XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: third, store: store))
                    XCTAssertEqual(kept.note, original)
                    XCTAssertEqual(kept.status, .confirmed)
                    XCTAssertEqual(third.status, .pending)
                    XCTAssertTrue(third.needsReview)
                    XCTAssertEqual(third.cashbackMinor, 0)
                    XCTAssertTrue(PendingReviewPlan([kept, third], holdDuplicates: false, scanAll: false).batch.isEmpty)
                    for real in [item(other, 15.01, "Aurora Mobile"), item(source, 8, "Aurora Mobile"),
                                 item(other, 7, "Paper Shop"), item("DBS", 8, "Paper Shop")] {
                        real.status = .confirmed
                        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                            context: context, candidate: real, store: store))
                        XCTAssertFalse(real.needsReview)
                        XCTAssertEqual(real.status, .confirmed)
                        XCTAssertTrue(real.note.isEmpty)
                    }
                }
            }
        }
    }

    @MainActor
    func testEditingNotesCannotReopenWalletPairOrRemoveReviewMarker() throws {
        for amountOnly in [true, false] {
            for withSubscription in [true, false] {
                try withLedger { context, store in
                    let first = item("Wallet", 5, "Aurora Mobile")
                    first.note = "工作・收據"
                    context.insert(first)
                    try context.save()
                    let other = item("Mox", 7, amountOnly ? "Paper Shop" : "Aurora Mobile")
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: other, store: store), .duplicate)
                    if withSubscription {
                        let generated = item(nil, 1200, "Aurora Mobile", source: .manual)
                        generated.fingerprint = "recurring-synthetic-A"
                        XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                            context: context, candidate: generated, store: store), .duplicate)
                    }
                    let note = TransactionImporter.SubscriptionNote(first.note)
                    XCTAssertEqual(note.paired, withSubscription)
                    XCTAssertEqual(note.editable, "工作・收據")
                    XCTAssertEqual(note.saving(note.editable), first.note)
                    for text in ["", "新備註", "家庭・旅行"] {
                        first.note = note.saving(text)
                        XCTAssertTrue(TransactionImporter.noteHasMarker(first.note, WalletBankPairing.marker))
                        XCTAssertEqual(TransactionImporter.noteHasMarker(first.note, WalletBankPairing.reviewMarker), amountOnly)
                        XCTAssertEqual(TransactionImporter.SubscriptionNote(first.note).editable, text)
                        XCTAssertEqual(TransactionImporter.SubscriptionNote(first.note).paired, withSubscription)
                        let fresh = item("Mox", 9, "Aurora Mobile")
                        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                            context: context, candidate: fresh, store: store))
                        XCTAssertFalse(fresh.needsReview)
                    }
                }
            }
        }
    }

    func testPartialOrProseWalletLabelsRemainEditable() {
        for raw in ["銀包與銀行已配對", "唔係銀包與銀行已配對・已合併重複通知",
                    "已合併重複通知・銀包與銀行已配對？", WalletBankPairing.reviewMarker] {
            let note = TransactionImporter.SubscriptionNote(raw)
            XCTAssertFalse(note.paired)
            XCTAssertEqual(note.editable, raw)
            XCTAssertEqual(note.saving(""), "")
        }
    }

    func testOctopusHintsUseCurrentFieldsAndPreservePairingPriority() {
        let row = item("Wallet", 0, "鐵路")
        row.accountName = "八達通"
        row.categoryRaw = ExpenseCategory.transport.rawValue
        row.needsReview = true
        let fareTip = PendingReviewHint.hint(for: row)
        XCTAssertTrue(fareTip?.message.zh.contains("餘額") == true)
        XCTAssertTrue(fareTip?.message.en.contains("fare") == true)
        row.merchant = "Cafe Aurora"
        XCTAssertEqual(PendingReviewHint.hint(for: row), .general)
        row.merchant = "MTR"
        row.accountName = "信用卡"
        XCTAssertEqual(PendingReviewHint.hint(for: row), .general)
        row.accountName = "八達通"
        row.directionRaw = TransactionDirection.income.rawValue
        XCTAssertTrue(PendingReviewHint.hint(for: row)?.message.zh.contains("實收") == true)
        row.directionRaw = TransactionDirection.transfer.rawValue
        XCTAssertEqual(PendingReviewHint.hint(for: row), .transfer)
        row.accountName = "信用卡"
        row.destinationAccount = "八達通"
        row.merchant = "八達通"
        XCTAssertTrue(PendingReviewHint.hint(for: row)?.message.zh.contains("增值") == true)
        row.note = "定期交易自動產生・已合併重複通知"
        XCTAssertEqual(PendingReviewHint.hint(for: row), .matchedSubscription)
        row.note = ""
        row.sourceRaw = TransactionSource.manual.rawValue
        XCTAssertEqual(PendingReviewHint.hint(for: row), .transfer)
        row.sourceRaw = TransactionSource.shortcut.rawValue
        row.status = .confirmed
        XCTAssertNil(PendingReviewHint.hint(for: row))
    }

    func testHintsUseOnlyEvidenceAndNeverEchoPrivateText() {
        let row = item("Wallet", 0, "Aurora Mobile")
        row.rawMessage = "PRIVATE DETAILS 5789"
        row.note = "PRIVATE DETAILS 5789"
        XCTAssertNil(PendingReviewHint.hint(for: row))
        row.needsReview = true
        XCTAssertEqual(PendingReviewHint.hint(for: row), .general)
        row.merchant = BankMessageParser.unknownMerchant
        XCTAssertEqual(PendingReviewHint.hint(for: row), .merchant)
        row.directionRaw = TransactionDirection.income.rawValue
        XCTAssertEqual(PendingReviewHint.hint(for: row), .credit)
        row.directionRaw = TransactionDirection.transfer.rawValue
        XCTAssertEqual(PendingReviewHint.hint(for: row), .transfer)
        row.directionRaw = TransactionDirection.expense.rawValue
        row.note = "唔係" + WalletBankPairing.subscriptionReviewMarker
        XCTAssertEqual(PendingReviewHint.hint(for: row), .merchant)
        row.note = "定期交易自動產生・已合併重複通知"
        XCTAssertEqual(PendingReviewHint.hint(for: row), .matchedSubscription)
        row.note += "・" + WalletBankPairing.marker + "・" + WalletBankPairing.reviewMarker
        XCTAssertEqual(PendingReviewHint.hint(for: row), .amountOnly)
        row.note = WalletBankPairing.subscriptionReviewMarker
        XCTAssertEqual(PendingReviewHint.hint(for: row), .subscriptionEcho)
        row.status = .confirmed
        XCTAssertNil(PendingReviewHint.hint(for: row))
        row.status = .pending
        row.moveToTrash()
        XCTAssertNil(PendingReviewHint.hint(for: row))
        for hint in PendingReviewHint.allCases {
            for message in [hint.message.zh, hint.message.en] {
                XCTAssertFalse(message.isEmpty)
                XCTAssertFalse(message.contains("Aurora"))
                XCTAssertFalse(message.contains("5789"))
                XCTAssertFalse(message.contains("PRIVATE"))
            }
        }
    }

    @MainActor
    func testSubscriptionReceiptsStayInTheirLiveLedgerAndExpireAcrossMinute() throws {
        try withLedger { context, store in
            let keeper = item(nil, 1200, "Aurora Mobile", source: .manual)
            keeper.fingerprint = "recurring-synthetic-guard"
            let captured = item("Mox", 59, "Aurora Mobile")
            context.insert(keeper)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: captured, store: store), .duplicate)
            let attempt = item("Mox", 61, "Aurora Mobile")
            attempt.fingerprint = captured.fingerprint
            attempt.ledgerName = "Other ledger"
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: attempt, store: store))
            attempt.ledgerName = keeper.ledgerName
            attempt.currencyCode = "USD"
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: attempt, store: store))
            attempt.currencyCode = keeper.currencyCode
            attempt.fingerprint = UUID().uuidString
            attempt.createdAt = captured.createdAt.addingTimeInterval(60.01)
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: attempt, store: store,
                previousMinuteFingerprint: captured.fingerprint))
            keeper.moveToTrash()
            try context.save()
            attempt.fingerprint = captured.fingerprint
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: attempt, store: store))
        }
    }

    @MainActor
    func testConfirmedSubscriptionEchoDoesNotDisplayOpenReviewRequest() throws {
        try withLedger { context, store in
            let rule = item(nil, 1200, "Aurora Mobile", source: .manual)
            rule.fingerprint = "recurring-synthetic-after-review"
            let bank = item("Mox", 59, "Aurora Mobile")
            context.insert(rule)
            try context.save()
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: bank, store: store), .duplicate)
            let extra = item("Wallet", 60, "Aurora Mobile")
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: extra, store: store))
            XCTAssertEqual(PendingReviewHint.hint(for: extra), .subscriptionEcho)
            extra.status = .confirmed
            extra.needsReview = false
            XCTAssertNil(PendingReviewHint.hint(for: extra))
            let history = TransactionImporter.SubscriptionNote(extra.note).display(label: "已配對訂閱")
            XCTAssertFalse(history.contains("請核對"))
        }
    }

    @MainActor
    func testAbsorbedCaptureCannotReappearAfterSplittingPayment() throws {
        for enabled in [true, false] {
            for first in ["Wallet", "Mox"] {
                try withLedger { context, store in
                    store.set(enabled, forKey: WalletBankPairing.settingKey)
                    let owner = item(first, 58, "Cafe Aurora")
                    let second = item(first == "Mox" ? "Wallet" : "Mox", 59, "Cafe Aurora")
                    context.insert(owner)
                    try context.save()
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: second, store: store), .duplicate)
                    let piece = item(first, 58, "Tea")
                    piece.fingerprint = owner.fingerprint
                    piece.amountMinor = 1500
                    let rest = item(first, 58, "Lunch")
                    rest.amountMinor = 2300
                    context.insert(piece)
                    context.insert(rest)
                    let source = WalletBankPairing.splitSource(owner)
                    context.delete(owner)
                    try context.save()
                    WalletBankPairing.recordSplit(source, first: piece, store: store)
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: second, store: store), .duplicate)
                    let newPurchase = item(first, 61, "Cafe Aurora")
                    context.insert(newPurchase)
                    try context.save()
                    let replay = item(second.sender, 62, "Cafe Aurora")
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: replay, store: store,
                        previousMinuteFingerprint: second.fingerprint), .duplicate)
                    XCTAssertTrue(newPurchase.note.isEmpty)
                    let different = item(second.sender, 64, "Cafe Aurora")
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: different, store: store), .duplicate)
                    XCTAssertTrue(newPurchase.note.contains(WalletBankPairing.marker))
                    XCTAssertTrue(piece.note.isEmpty && rest.note.isEmpty)
                }
            }
        }
    }

    @MainActor
    func testSplitProofBoundToFirstPieceAndOriginalAmount() throws {
        try withLedger { context, store in
            let owner = item("Wallet", 1, "Cafe Aurora")
            let notification = item("Mox", 2, "Cafe Aurora")
            WalletBankPairing.remember(owner, notification, store: store)
            let part = item("Wallet", 1, "Tea")
            part.fingerprint = owner.fingerprint
            part.amountMinor = 1500
            context.insert(part)
            try context.save()
            WalletBankPairing.recordSplit(WalletBankPairing.splitSource(owner), first: part, store: store)
            for reason in ["amount", "currency", "ledger", "unrelated"] {
                let candidate = item("Mox", 3, "Cafe Aurora")
                if reason != "unrelated" { candidate.fingerprint = notification.fingerprint }
                if reason == "amount" { candidate.amountMinor = 3999 }
                if reason == "currency" { candidate.currencyCode = "USD" }
                if reason == "ledger" { candidate.ledgerName = "Other" }
                XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: candidate, store: store))
            }
            let source = WalletBankPairing.splitSource(part)
            part.amountMinor = 900
            try context.save()
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: notification, store: store))
            WalletBankPairing.recordSplit(source, first: part, store: store)
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: notification, store: store), .duplicate)
            part.moveToTrash()
            try context.save()
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: notification, store: store))
        }
    }

    @MainActor
    func testSubscriptionSplitCanMoveAnchorWithoutExposingPrivateText() throws {
        try withLedger { context, store in
            let owner = item(nil, 1, "Cafe Aurora", source: .manual)
            owner.fingerprint = "recurring-demo-private-id"
            owner.ledgerName = "Demo Home"
            let notification = item("Mox", 2, "Cafe Aurora")
            notification.ledgerName = owner.ledgerName
            WalletBankPairing.remember(owner, notification, store: store)
            let piece = item(nil, 1, "Tea", source: .manual)
            piece.fingerprint = "split-demo-piece"
            piece.ledgerName = owner.ledgerName
            piece.amountMinor = 1500
            context.insert(piece)
            try context.save()
            WalletBankPairing.recordSplit(WalletBankPairing.splitSource(owner), first: piece, store: store)
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: notification, store: store), .duplicate)
            let bytes = try XCTUnwrap(store.data(forKey: WalletBankPairing.cacheKey))
            let text = String(decoding: bytes, as: UTF8.self)
            for privateText in ["Demo Home", "Cafe Aurora", "Tea", "Mox", "HKD", owner.fingerprint,
                                piece.fingerprint, notification.fingerprint] {
                XCTAssertFalse(text.contains(privateText))
            }
            let different = item("Mox", 70, "Cafe Aurora")
            different.ledgerName = owner.ledgerName
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: different, store: store,
                previousMinuteFingerprint: notification.fingerprint))
        }
    }

    private func ride(_ tap: Bool, _ offset: Double, suffix: String? = "1234",
                      label: String = "鐵路") -> LedgerTransaction {
        let row = item(tap ? nil : "銀包", offset, tap ? "MTR" : label)
        row.categoryRaw = ExpenseCategory.transport.rawValue
        row.accountName = "八達通"
        row.cardLast4 = suffix
        row.rawMessage = tap ? "八達通" + (suffix.map { " •••• " + $0 } ?? "")
            : "八達通\n" + label + "：HK$38.00\n你的新餘額為 HK$126.00。"
        return row
    }

    @MainActor
    func testOctopusTapAndReceiptMatchOnceWithoutUsingBankOption() throws {
        for tapFirst in [true, false] {
            for enabled in [true, false] {
                try withLedger { context, store in
                    store.set(enabled, forKey: WalletBankPairing.settingKey)
                    let kept = ride(tapFirst, 0)
                    kept.note = "車程"
                    kept.status = .confirmed
                    kept.cashbackMinor = 85
                    let incoming = ride(!tapFirst, 10)
                    context.insert(kept)
                    try context.save()
                    let message = kept.rawMessage
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: incoming, store: store), .duplicate)
                    XCTAssertEqual(kept.rawMessage, message)
                    XCTAssertEqual(kept.status, .confirmed)
                    XCTAssertEqual(kept.cashbackMinor, 85)
                    XCTAssertEqual(kept.accountName, "八達通")
                    let matched = TransactionImporter.SubscriptionNote(kept.note)
                    XCTAssertTrue(matched.ridePaired)
                    XCTAssertFalse(matched.walletPaired)
                    XCTAssertEqual(matched.editable, "車程")
                    kept.note = matched.saving("改咗備註")
                    XCTAssertEqual(TransactionImporter.SubscriptionNote(kept.note).editable, "改咗備註")
                    XCTAssertTrue(TransactionImporter.SubscriptionNote(kept.note).ridePaired)
                    XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: incoming, store: store), .duplicate)
                    let another = ride(!tapFirst, 9)
                    XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: another, store: store))
                    XCTAssertFalse(another.needsReview)
                    XCTAssertFalse(String(decoding: store.data(forKey: WalletBankPairing.cacheKey) ?? Data(),
                                          as: UTF8.self).contains("八達通"))
                }
            }
        }
    }

    @MainActor
    func testRideRequiresComplementarySourceCardModeAndWindow() throws {
        for tapFirst in [true, false] {
            try withLedger { context, store in
                let first = ride(tapFirst, 0)
                context.insert(first)
                try context.save()
                var others = [ride(!tapFirst, 10.01), ride(!tapFirst, 1, suffix: "4432"), ride(tapFirst, 3)]
                let bus = ride(!tapFirst, 1, label: "巴士")
                bus.merchant = "巴士"
                others.append(bus)
                let work = ride(!tapFirst, 2)
                work.ledgerName = "辦公室"
                others.append(work)
                let personal = ride(!tapFirst, 4)
                personal.sourceRaw = TransactionSource.manual.rawValue
                others.append(personal)
                let bank = item("Mox", 1, "MTR")
                bank.accountName = "信用卡"
                others.append(bank)
                for other in others {
                    XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: other, store: store))
                    XCTAssertFalse(other.needsReview)
                }
                XCTAssertTrue(first.note.isEmpty)
            }
        }
    }

    @MainActor
    func testUncertainRideIsHeldBeforeAutoConfirmationOrBatch() throws {
        for variant in 0...3 {
            try withLedger { context, store in
                let first = ride(true, 0)
                context.insert(first)
                let second = ride(false, 4, suffix: variant == 0 ? nil : "1234")
                if variant == 1 { first.needsReview = true }
                if variant == 2 { context.insert(ride(true, 2)) }
                if variant == 3 { second.needsReview = true }
                try context.save()
                second.status = .confirmed
                second.cashbackMinor = 100
                XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                    context: context, candidate: second, store: store))
                XCTAssertTrue(second.needsReview)
                XCTAssertEqual(second.status, .pending)
                XCTAssertEqual(second.cashbackMinor, 0)
                XCTAssertTrue(first.note.isEmpty)
                XCTAssertEqual(PendingReviewHint.hint(for: second), .similarFare)
                let plan = PendingReviewPlan([first, second], holdDuplicates: false, scanAll: false)
                XCTAssertFalse(plan.batch.contains { $0 === second })
                second.status = .confirmed
                XCTAssertNil(PendingReviewHint.hint(for: second))
            }
        }
    }

    @MainActor
    func testOctopusMergeFindsCorrectCardWithoutTouchingAnotherFare() throws {
        try withLedger { context, store in
            let nearest = ride(true, 3, suffix: "4432")
            let correct = ride(true, 0)
            context.insert(nearest)
            context.insert(correct)
            try context.save()
            let slip = ride(false, 4)
            slip.status = .confirmed
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: slip, store: store), .duplicate)
            XCTAssertTrue(nearest.note.isEmpty)
            XCTAssertEqual(correct.status, .pending)
            XCTAssertTrue(TransactionImporter.SubscriptionNote(correct.note).ridePaired)
            let matchingOther = ride(false, 6, suffix: "4432")
            XCTAssertEqual(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: matchingOther, store: store), .duplicate)
            XCTAssertTrue(TransactionImporter.SubscriptionNote(nearest.note).ridePaired)
        }
    }

    @MainActor
    func testTransitTapScopesOldAndNewCapturesWithIdenticalLastFour() throws {
        typealias Key = TransactionImporter.TransitTapKey
        let octopus = try XCTUnwrap(Key(merchant: "MTR", card: "八達通 •••• 1234", hasMessage: false))
        let other = try XCTUnwrap(Key(merchant: "MTR", card: "Mox •••• 1234", hasMessage: false))
        let alias = try XCTUnwrap(Key(merchant: "MTR", card: "Octopus Card (1234)", hasMessage: false))
        let masked = try XCTUnwrap(Key(merchant: "MTR", card: "****1234", hasMessage: false))
        let digits = try XCTUnwrap(Key(merchant: "MTR", card: "1234", hasMessage: false))
        XCTAssertNil(Key(merchant: "MTR", card: "八達通", hasMessage: false))
        XCTAssertNil(Key(merchant: "Bus Cafe", card: "八達通 •••• 1234", hasMessage: false))
        XCTAssertNil(Key(merchant: "MTR", card: "八達通 •••• 1234", hasMessage: true))
        for seed in ["same-minute", "previous-minute", "dated-event"] {
            XCTAssertNotEqual(octopus.scoped(seed), other.scoped(seed))
            XCTAssertEqual(octopus.scoped(seed), alias.scoped(seed))
            XCTAssertEqual(masked.scoped(seed), digits.scoped(seed))
            XCTAssertNotEqual(octopus.scoped(seed), seed)
            XCTAssertNotEqual(other.scoped(seed), seed)
            let kept = ride(true, 0)
            kept.fingerprint = seed
            for deleted in [true, false] {
                kept.isTrashed = deleted
                kept.rawMessage = "八達通 •••• 1234"
                XCTAssertTrue(octopus.accepts(kept, scopedKey: octopus.scoped(seed)))
                XCTAssertFalse(other.accepts(kept, scopedKey: other.scoped(seed)))
                kept.rawMessage = "Mox •••• 1234"
                XCTAssertFalse(octopus.accepts(kept, scopedKey: octopus.scoped(seed)))
                XCTAssertTrue(other.accepts(kept, scopedKey: other.scoped(seed)))
            }
        }
    }

    @MainActor
    func testFareReceiptCannotReplaceTopUpRefundOrDifferentAmount() throws {
        let row = ride(false, 1)
        XCTAssertEqual(TransactionImporter.OctopusCapture(row)?.channel, .notice)
        for text in ["八達通 鐵路：HK$38.00 付款失敗",
                     "八達通 鐵路：HK$38.00 已退回 HK$38",
                     "八達通 鐵路：HK$38.00 自動增值成功 HK$38",
                     "八達通 鐵路：HK$38.00 扣款成功 交易失敗",
                     "八達通 鐵路：HK$33.80 你的新餘額為 HK$38.00。"] {
            row.rawMessage = text
            XCTAssertNotEqual(TransactionImporter.OctopusCapture(row)?.channel, .notice, text)
        }
    }

    @MainActor
    func testRestoredFareWithoutPrivateNoticeCannotAbsorbBankPurchase() throws {
        for enabled in [true, false] {
            for firstFare in [false, true] {
                try withLedger { context, store in
                    store.set(enabled, forKey: WalletBankPairing.settingKey)
                    let fare = ride(false, 2)
                    fare.merchant = "八達通"
                    fare.rawMessage = nil
                    let bank = item("Mox", 5, "海岸冰室")
                    bank.accountName = "信用卡"
                    bank.cardLast4 = "1234"
                    context.insert(firstFare ? fare : bank)
                    try context.save()
                    XCTAssertTrue(TransactionImporter.OctopusCapture.protects(fare))
                    XCTAssertNil(TransactionImporter.OctopusCapture(fare))
                    XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                        context: context, candidate: firstFare ? bank : fare, store: store))
                    XCTAssertNil(fare.rawMessage)
                    XCTAssertTrue(bank.note.isEmpty && fare.note.isEmpty)
                }
            }
        }
    }

    @MainActor
    func testRestoredLegacyTapUsesOnlyRecognizedAccountConflicts() throws {
        typealias Key = TransactionImporter.TransitTapKey
        let card = try XCTUnwrap(Key(merchant: "MTR", card: "Mox •••• 1234", hasMessage: false))
        let octopus = try XCTUnwrap(Key(merchant: "MTR", card: "八達通 •••• 1234", hasMessage: false))
        let restored = ride(true, 0)
        restored.rawMessage = nil
        for name in ["八達通", "信用卡", "銀行", "自訂付款"] {
            restored.accountName = name
            XCTAssertEqual(card.accepts(restored, scopedKey: "new"), name != "八達通")
            XCTAssertEqual(octopus.accepts(restored, scopedKey: "new"), name == "八達通" || name == "自訂付款")
            XCTAssertTrue(card.accepts(restored, scopedKey: restored.fingerprint))
            XCTAssertTrue(octopus.accepts(restored, scopedKey: restored.fingerprint))
        }
    }

    func testExplicitOctopusFaresDoNotSilentlyLearnAnotherPaymentAccount() {
        typealias Capture = TransactionImporter.OctopusCapture
        for other in ["銀行", "信用卡", "現金", "公司戶口"] {
            XCTAssertNil(Capture.learnedAccount(other, explicitFare: true))
            XCTAssertEqual(Capture.learnedAccount(other, explicitFare: false), other)
        }
        for account in ["八達通", " 八達通 ", "八达通"] {
            XCTAssertEqual(Capture.learnedAccount(account, explicitFare: true), "八達通")
        }
    }

    @MainActor
    func testUserCategoryOnExplicitRideDoesNotAllowSameAmountBankPair() throws {
        try withLedger { context, store in
            let fare = ride(true, 0)
            fare.categoryRaw = ExpenseCategory.dining.rawValue
            fare.customCategoryName = "公幹交通"
            fare.sender = "Wallet"
            fare.needsReview = true
            context.insert(fare)
            try context.save()
            let bank = item("Mox", 2, "海岸冰室")
            bank.accountName = "信用卡"
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: bank, store: store))
            XCTAssertTrue(fare.needsReview)
            XCTAssertEqual(fare.accountName, "八達通")
            XCTAssertEqual(fare.customCategoryName, "公幹交通")
            XCTAssertTrue(PendingReviewHint.hint(for: fare)?.message.zh.contains("付款戶口") == true)
            XCTAssertTrue(PendingReviewHint.hint(for: fare)?.message.en.contains("account") == true)
            let slip = ride(false, 5)
            slip.categoryRaw = ExpenseCategory.dining.rawValue
            XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context, candidate: slip, store: store))
            XCTAssertEqual(PendingReviewHint.hint(for: slip), .similarFare)
            fare.merchant = "Bus Cafe"
            XCTAssertEqual(PendingReviewHint.hint(for: fare), .general)
            XCTAssertFalse(TransactionImporter.OctopusCapture.protects(fare))
        }
    }
}
