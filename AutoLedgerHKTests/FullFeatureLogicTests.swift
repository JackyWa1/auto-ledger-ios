import XCTest
import SwiftData
@testable import AutoLedgerHK

/// 全功能純邏輯擴充測試（合成資料，唔含真實個人資料）。
///
/// 覆蓋：parser 推廣過濾／指紋去重／疑似重複／合併重複、Ching CSV 匯入、
/// 預算日週月公式、訂閱雷達計分、分拆驗證、商戶排名、趨勢分桶、
/// 自訂分類圖示（可測部分）、隱藏結餘遮罩、信用卡還款到期邏輯。
///
/// 會掂 UserDefaults 嘅測試一律喺 setUp/tearDown 保存還原，
/// 唔污染其他測試同 app 本身嘅設定。
final class FullFeatureLogicTests: XCTestCase {

    // MARK: - 共用 fixture

    /// 固定曆法：公曆 + 香港時區，令日期推算唔受 runner 時區影響。
    private var calendar: Calendar {
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2 // 星期一
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
        hour: Int = 12, minute: Int = 0, second: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components) ?? .distantPast
    }

    private func txn(
        _ createdAt: Date,
        merchant: String = "測試商戶",
        amountMinor: Int = 10000,
        currencyCode: String = "HKD",
        direction: TransactionDirection = .expense,
        category: ExpenseCategory = .other,
        status: TransactionStatus = .confirmed,
        accountName: String = "信用卡",
        fingerprint: String = UUID().uuidString,
        sender: String? = nil,
        cardLast4: String? = nil,
        rawMessage: String? = nil,
        destinationAccount: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: merchant,
            category: category,
            cardLast4: cardLast4,
            sender: sender,
            rawMessage: rawMessage,
            fingerprint: fingerprint,
            source:.manual,
            status: status,
            accountName: accountName
        )
        transaction.destinationAccount = destinationAccount
        return transaction
    }

    // UserDefaults 保存／還原
    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "hideBalances", "displayCurrency", "appLanguage", "customCategories",
        "monthlyBudgetHKD", "cardRepaymentPaidCycles", "cardRepaymentRemindDays"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        // 確定性環境：中文、港幣顯示、唔遮罩、冇自訂分類、冇月預算、冇還款記錄。
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.hideBalances = false
        FeatureStore.customCategories = []
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
        UserDefaults.standard.removeObject(forKey: "cardRepaymentPaidCycles")
        UserDefaults.standard.removeObject(forKey: "cardRepaymentRemindDays")
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private func assertIgnored(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case.ignored = BankMessageParser.parse(message) else {
            return XCTFail("預期被忽略：\(message)", file: file, line: line)
        }
    }

    private func assertParsed(_ message: String, file: StaticString = #filePath, line: UInt = #line) -> ParsedTransaction? {
        switch BankMessageParser.parse(message) {
            case.transaction(let parsed):
            return parsed
            case.ignored(let reason):
            XCTFail("預期成功解析（\(message)），但被忽略：\(reason)", file: file, line: line)
            return nil
        }
    }

    // MARK: - Parser 推廣過濾

    func testPromoVariantsIgnored() {
        // 各種推廣訊號、冇強交易字眼 → 全部忽略，唔入待確認。
        let promos = [
            "限時優惠：精選計劃每月 $88，立即申請！",
            "迎新獎賞高達 HKD 800，條款及細則約束",
            "禮遇呈獻：價值高達 $2,880，數量有限，送完即止",
            "原價 $1,999，特價 $999，輸入優惠碼即減",
            "親臨門市選購，售價低至 $50",
            "抽獎活動：現金回贈高達 HKD 500",
            "Special promotion offer: only $88 per month, apply now",
            "精選計劃每月 $88，詳情 https://bit.ly/example",
            "每月 $88，詳情 https://tinyurl.com/example",
            "每月 $88 [查詢：1000 | 取消：2000]"
        ]
        for promo in promos {
            assertIgnored(promo)
        }
    }

    func testPromoWithWeakExpenseKeywordStillIgnored() {
        // 「消費」唔係強交易字眼：推廣訊號仍然贏，唔可以俾廣告用消費字眼混入。
        assertIgnored("優惠消費計劃：每月只需 $88，立即選購")
        assertIgnored("推廣：消費滿 $500 送禮遇一份")
    }

    func testStrongTransactionKeywordsBeatPromoWording() {
        // 真交易字眼（付款成功／已扣賬／簽賬／交易成功／入賬）贏推廣字眼。
        let cases: [(String, Int)] = [
            ("閣下於惠康付款成功 HKD 88.20，已享會員優惠", 8820),
            ("已扣賬 HKD 120.00（優惠價），商戶：百佳", 12000),
            ("閣下於百佳簽賬 HKD 342.50（已扣減折扣）", 34250),
            ("交易成功 HKD 50.00，優惠碼已使用，商戶：7-Eleven", 5000),
            ("退款入賬 HKD 199.00，推廣退款已完成", 19900)
        ]
        for (message, expectedMinor) in cases {
            XCTAssertEqual(assertParsed(message)?.amountMinor, expectedMinor, message)
        }
    }

    func testParserEmptyAndAmountlessIgnored() {
        assertIgnored("")
        assertIgnored(" \n ")
        assertIgnored("閣下信用卡簽賬成功，多謝惠顧") // 冇金額
        assertIgnored("閣下戶口結餘 HKD 40,000.00") // 純結餘
        assertIgnored("熱線電話 2888 8888，歡迎查詢") // 電話唔係金額（冇貨幣標記）
    }

    func testParserAmbiguousCurrencyNeedsReview() {
        // ¥ 預設日圓但標待確認；「元」預設港幣但標待確認。
        let yen = assertParsed("閣下簽賬 ¥1,200")
        XCTAssertEqual(yen?.currencyCode, "JPY")
        XCTAssertEqual(yen?.amountMinor, 1200)
        XCTAssertTrue(yen?.needsReview ?? false)

        let yuan = assertParsed("閣下於百佳消費 88元")
        XCTAssertEqual(yuan?.currencyCode, "HKD")
        XCTAssertEqual(yuan?.amountMinor, 8800)
        XCTAssertTrue(yuan?.needsReview ?? false)
    }

    func testParseAmountStringCurrencies() {
        XCTAssertEqual(BankMessageParser.parseAmountString("US$19.99")?.currencyCode, "USD")
        XCTAssertEqual(BankMessageParser.parseAmountString("US$19.99")?.amountMinor, 1999)
        XCTAssertEqual(BankMessageParser.parseAmountString("€50.00")?.currencyCode, "EUR")
        XCTAssertEqual(BankMessageParser.parseAmountString("€50.00")?.amountMinor, 5000)
        XCTAssertEqual(BankMessageParser.parseAmountString("£10.50")?.currencyCode, "GBP")
        XCTAssertEqual(BankMessageParser.parseAmountString("£10.50")?.amountMinor, 1050)
        XCTAssertEqual(BankMessageParser.parseAmountString("港幣 1,234.50")?.amountMinor, 123450)
        XCTAssertEqual(BankMessageParser.parseAmountString(" HKD 88 ")?.amountMinor, 8800)
        // 負號當絕對值（錢包點卡有時傳負數表示支出）。
        XCTAssertEqual(BankMessageParser.parseAmountString("-HKD 50.00")?.amountMinor, 5000)
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 0.00"))
        XCTAssertNil(BankMessageParser.parseAmountString(" "))
    }

    func testIsRealMerchantName() {
        XCTAssertTrue(BankMessageParser.isRealMerchantName("百佳"))
        XCTAssertTrue(BankMessageParser.isRealMerchantName(" NETFLIX.COM "))
        XCTAssertFalse(BankMessageParser.isRealMerchantName(""))
        XCTAssertFalse(BankMessageParser.isRealMerchantName(" "))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("未知商戶"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("收據消費"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("銀行轉賬"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("八達通"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("Octopus"))
        XCTAssertFalse(BankMessageParser.isRealMerchantName("WeChat Pay"))
    }

    // MARK: - 指紋去重

    func testFingerprintNormalization() {
        let a = BankMessageParser.fingerprint(for: "簽賬 HKD 100.00\n百佳")
        let b = BankMessageParser.fingerprint(for: "簽賬 HKD 100.00 百佳")
        XCTAssertEqual(a, b, "空白正規化後指紋應該相同")
        let c = BankMessageParser.fingerprint(for: "NETFLIX HKD 78")
        let d = BankMessageParser.fingerprint(for: "netflix hkd 78")
        XCTAssertEqual(c, d, "大小楷正規化後指紋應該相同")
        XCTAssertNotEqual(a, BankMessageParser.fingerprint(for: "簽賬 HKD 100.01 百佳"))
        // SHA256 hex：64 個十六進制字元。
        XCTAssertEqual(a.count, 64)
        XCTAssertTrue(a.allSatisfy { $0.isHexDigit && !$0.isUppercase})
    }

    func testParsedFingerprintMatchesMessageFingerprint() {
        let message = "閣下於百佳簽賬 HKD 100.00"
        XCTAssertEqual(assertParsed(message)?.fingerprint,
            BankMessageParser.fingerprint(for: message))
    }

    // MARK: - 疑似重複（DuplicateDetector）

    func testDuplicateMerchantNormalization() {
        XCTAssertEqual(DuplicateDetector.normalizedMerchant("7-Eleven "), "7eleven")
        XCTAssertEqual(DuplicateDetector.normalizedMerchant("7 eleven"), "7eleven")
        XCTAssertEqual(DuplicateDetector.normalizedMerchant("Café"), "cafe")
        XCTAssertEqual(DuplicateDetector.normalizedMerchant("百佳 超市"), "百佳超市")
        XCTAssertEqual(DuplicateDetector.normalizedMerchant("!!!"), "")
        XCTAssertEqual(DuplicateDetector.normalizedMerchant(""), "")
    }

    func testMerchantsSimilarRules() {
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("7-Eleven", "7 eleven"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("百佳", "百佳超市")) // 包含、短邊 ≥2 字
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("NETFLIX", "netflix.com"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("茶", "茶餐廳")) // 單字唔亂配
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("", "百佳"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("百佳", "惠康"))
    }

    func testSuspectedDuplicateBoundaries() {
        let base = date(2026, 12, 12, hour: 12)
        let original = txn(base, merchant: "一蘭拉麵", amountMinor: 12800, fingerprint: "orig")
        let exactlyOneDay = txn(base.addingTimeInterval(86_400), merchant: "一蘭拉麵",
            amountMinor: 12800, fingerprint: "plus1d")
        let justOverOneDay = txn(base.addingTimeInterval(86_401), merchant: "一蘭拉麵",
            amountMinor: 12800, fingerprint: "over1d")
        let differentAmount = txn(base, merchant: "一蘭拉麵", amountMinor: 12801, fingerprint: "diffamt")
        let differentMerchant = txn(base, merchant: "元氣壽司", amountMinor: 12800, fingerprint: "diffmerch")
        let trashed = txn(base, merchant: "一蘭拉麵", amountMinor: 12800, fingerprint: "trashed")
        trashed.isTrashed = true

        // 啱啱 24 小時：計；過 1 秒：唔計。
        XCTAssertTrue(DuplicateDetector.hasSuspectedDuplicate(of: original, in: [original, exactlyOneDay]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(of: original, in: [original, justOverOneDay]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(of: original, in: [original, differentAmount]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(of: original, in: [original, differentMerchant]))
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(of: original, in: [original, trashed]))
        // 自己唔算自己嘅重複。
        XCTAssertFalse(DuplicateDetector.hasSuspectedDuplicate(of: original, in: [original]))
    }

    func testSuspectedDuplicatesRawAPI() {
        let base = date(2026, 12, 12)
        let a = txn(base, merchant: "7-Eleven", amountMinor: 5000, fingerprint: "a")
        let b = txn(base.addingTimeInterval(3600), merchant: "7 eleven", amountMinor: 5000, fingerprint: "b")
        // 正規化後同名 → 搵到；excludingFingerprint 排除自己。
        let found = DuplicateDetector.suspectedDuplicates(
            merchant: "7-ELEVEN", amountMinor: 5000, date: base,
            excludingFingerprint: "a", in: [a, b])
        XCTAssertEqual(found.map { $0.fingerprint}, ["b"])
        // 空商戶／零金額直接回空。
        XCTAssertTrue(DuplicateDetector.suspectedDuplicates(
                merchant: "!!!", amountMinor: 5000, date: base, in: [a, b]).isEmpty)
        XCTAssertTrue(DuplicateDetector.suspectedDuplicates(
                merchant: "7-Eleven", amountMinor: 0, date: base, in: [a, b]).isEmpty)
    }

    // MARK: - 收據配對（ReceiptMatcher）

    func testReceiptMatcherRules() {
        let base = date(2026, 12, 12)
        let exact = txn(base.addingTimeInterval(2 * 86_400), merchant: "百佳",
            amountMinor: 10000, fingerprint: "exact")
        let similar = txn(base, merchant: "百佳超市", amountMinor: 10000, fingerprint: "similar")
        let tooFar = txn(base.addingTimeInterval(3 * 86_400 + 1), merchant: "百佳",
            amountMinor: 10000, fingerprint: "far")
        let pending = txn(base, merchant: "百佳", amountMinor: 10000,
            status:.pending, fingerprint: "pending")
        let otherCurrency = txn(base, merchant: "百佳", amountMinor: 10000,
            currencyCode: "USD", fingerprint: "usd")
        let all = [similar, exact, tooFar, pending, otherCurrency]

        let matches = ReceiptMatcher.matches(
            merchant: "百佳", amountMinor: 10000, currencyCode: "HKD", date: base, in: all)
        // 完全同名行先（就算日期遠啲），跟住相近名；±3 日外／待確認／異幣排除。
        XCTAssertEqual(matches.map { $0.fingerprint}, ["exact", "similar"])

        // 草稿商戶未知：金額＋日期夠窄，照列出俾用戶揀。
        let unknownMatches = ReceiptMatcher.matches(
            merchant: "未知商戶", amountMinor: 10000, currencyCode: "HKD", date: base, in: all)
        XCTAssertEqual(Set(unknownMatches.map { $0.fingerprint}), ["exact", "similar"])

        XCTAssertTrue(ReceiptMatcher.matches(
                merchant: "百佳", amountMinor: 0, currencyCode: "HKD", date: base, in: all).isEmpty)
    }

    func testReceiptMatcherLimitFive() {
        let base = date(2026, 12, 12)
        let many = (0..<8).map { index in
            txn(base.addingTimeInterval(Double(index) * 3600), merchant: "百佳",
                amountMinor: 10000, fingerprint: "m\(index)")
        }
        let matches = ReceiptMatcher.matches(
            merchant: "百佳", amountMinor: 10000, currencyCode: "HKD", date: base, in: many)
        XCTAssertEqual(matches.count, 5)
        XCTAssertEqual(matches.first?.fingerprint, "m0") // 日期最接近行先
    }

    // MARK: - 合併重複通知（TransactionImporter.mergeDuplicateIfNeeded）

    @MainActor
    private func inMemoryContext() throws -> (ModelContainer, ModelContext) {
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return (container, container.mainContext)
    }

    @MainActor
    func testMergeDuplicateSameMerchantWithinTenMinutes() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container } // 保持 in-memory container 存活到 test 結束
        let base = date(2026, 12, 12)
        // OvernightD：10 分鐘內同商戶同金額要跨來源先合併——
        // 冇 sender／同一 sender 係真重複消費，唔食。
        let existing = txn(base, merchant: "百佳", amountMinor: 10000, fingerprint: "e1",
            sender: "Wallet")
        context.insert(existing)
        try context.save()

        let candidate = txn(base.addingTimeInterval(600), merchant: "百佳",
            amountMinor: 10000, fingerprint: "c1", sender: "HSBC")
        let outcome = TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate)
        XCTAssertEqual(outcome,.duplicate)
        XCTAssertTrue(existing.note.contains("已合併重複通知"))
    }

    @MainActor
    func testMergeDuplicateRejectsMismatches() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container } // 保持 in-memory container 存活到 test 結束
        let base = date(2026, 12, 12)
        let existing = txn(base, merchant: "百佳", amountMinor: 10000, fingerprint: "e1")
        context.insert(existing)
        try context.save()

        // 超過 10 分鐘
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context,
                candidate: txn(base.addingTimeInterval(601), merchant: "百佳",
                    amountMinor: 10000, fingerprint: "c-late")))
        // 金額唔同
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context,
                candidate: txn(base, merchant: "百佳", amountMinor: 10001, fingerprint: "c-amt")))
        // 貨幣唔同
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context,
                candidate: txn(base, merchant: "百佳", amountMinor: 10000,
                    currencyCode: "USD", fingerprint: "c-cur")))
        // 方向唔同
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context,
                candidate: txn(base, merchant: "百佳", amountMinor: 10000,
                    direction:.income, fingerprint: "c-dir")))
        // 同 fingerprint 嗰筆跳過（指紋去重喺上層處理）
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context,
                candidate: txn(base, merchant: "百佳", amountMinor: 10000, fingerprint: "e1")))
    }

    @MainActor
    func testMergeDuplicateUnknownMerchantsNeedStrongEvidence() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container } // 保持 in-memory container 存活到 test 結束
        let base = date(2026, 12, 12)
        let existing = txn(base, merchant: "未知商戶", amountMinor: 5000, fingerprint: "e1")
        context.insert(existing)
        try context.save()

        // 兩邊都未知、冇 sender／卡尾號／原文金額證據 → 唔合併（唔食真消費）。
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context,
                candidate: txn(base.addingTimeInterval(60), merchant: "未知商戶",
                    amountMinor: 5000, fingerprint: "c1")))

        // OvernightD：跨來源（Mox 未知商戶＋Wallet 已知商戶）先係
        // 強證據 → 合併，而且商戶名升級做已知嗰個；同一 sender
        // 唔再合併（真重複消費保護）。
        let candidate = txn(base.addingTimeInterval(60), merchant: "百佳",
            amountMinor: 5000, fingerprint: "c2", sender: "Wallet")
        existing.sender = "Mox"
        try context.save()
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.merchant, "百佳")
    }

    @MainActor
    func testMergeDuplicateCrossAppOctopus() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container } // 保持 in-memory container 存活到 test 結束
        let base = date(2026, 12, 12)
        // Mox 通知寫 OCTOPUS，八達通通知寫八達通：跨 app 同一筆。
        let existing = txn(base, merchant: "OCTOPUS", amountMinor: 1250,
            fingerprint: "e1", sender: "Mox")
        context.insert(existing)
        try context.save()
        let candidate = txn(base.addingTimeInterval(120), merchant: "八達通",
            amountMinor: 1250, fingerprint: "c1", sender: "Octopus")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate),
            .duplicate)
    }

    @MainActor
    func testMergeDuplicateIgnoresTrashed() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container } // 保持 in-memory container 存活到 test 結束
        let base = date(2026, 12, 12)
        let existing = txn(base, merchant: "百佳", amountMinor: 10000, fingerprint: "e1")
        existing.isTrashed = true
        context.insert(existing)
        try context.save()
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
                context: context,
                candidate: txn(base, merchant: "百佳", amountMinor: 10000, fingerprint: "c1")))
    }

    @MainActor
    func testRefundMatching() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container } // 保持 in-memory container 存活到 test 結束
        let base = date(2026, 12, 12)
        let expense = txn(base, merchant: "莎莎", amountMinor: 19900, fingerprint: "e1")
        context.insert(expense)
        try context.save()

        let refund = txn(base.addingTimeInterval(86_400), merchant: "莎莎",
            amountMinor: 19900, direction:.income, fingerprint: "r1")
        TransactionImporter.applyRefundMatching(context: context, transaction: refund)
        XCTAssertTrue(refund.note.contains("退款配對"))

        // 金額唔對 → 唔標記。
        let otherRefund = txn(base, merchant: "莎莎", amountMinor: 10000,
            direction:.income, fingerprint: "r2")
        TransactionImporter.applyRefundMatching(context: context, transaction: otherRefund)
        XCTAssertTrue(otherRefund.note.isEmpty)

        // 支出本身唔做退款配對。
        let anotherExpense = txn(base, merchant: "莎莎", amountMinor: 19900, fingerprint: "e2")
        TransactionImporter.applyRefundMatching(context: context, transaction: anotherExpense)
        XCTAssertTrue(anotherExpense.note.isEmpty)
    }
}

// MARK: - Ching CSV 匯入

extension FullFeatureLogicTests {

    private var csvHeader: String {
        "Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description"
    }

    func testCSVSplitLineQuoting() {
        XCTAssertEqual(ChingCSVImporter.splitCSVLine("a,b,c"), ["a", "b", "c"])
        XCTAssertEqual(ChingCSVImporter.splitCSVLine("\"一蘭, 拉麵\",128"), ["一蘭, 拉麵", "128"])
        XCTAssertEqual(ChingCSVImporter.splitCSVLine("\"佢話 \"\"好\"\"\",x"), ["佢話 \"好\"", "x"])
        XCTAssertEqual(ChingCSVImporter.splitCSVLine("a,,c,"), ["a", "", "c", ""])
        XCTAssertEqual(ChingCSVImporter.splitCSVLine(" a , b "), ["a", "b"])
        XCTAssertEqual(ChingCSVImporter.splitCSVLine(""), [""])
    }

    func testCSVHeaderNormalizationAndDetection() {
        XCTAssertEqual(
            ChingCSVImporter.normalizedHeaderFields("\u{FEFF} Date , TYPE ,Amount (HKD)"),
            ["date", "type", "amount (hkd)"])
        XCTAssertTrue(ChingCSVImporter.isChingCSV(text: "\n\n" + csvHeader + "\n2026-10-19 12:00,expense,1,HKD,1,飲食,現金,,,,,,,x"))
        XCTAssertFalse(ChingCSVImporter.isChingCSV(text: "Date,Type,Amount,Category,Account\n2026-10-19,expense,1,飲食,現金"))
        XCTAssertFalse(ChingCSVImporter.isChingCSV(text: ""))
        XCTAssertFalse(ChingCSVImporter.isChingCSV(text: "隨便一段文字"))
    }

    func testCSVParseSkipsBadRowsAndFallbacks() {
        let text = """
        \(csvHeader)
        2026-10-19 12:00,expense,128.00,HKD,128.00,飲食,信用卡,,,,,,,"一蘭, 拉麵"
        唔係日期,expense,50.00,HKD,50.00,飲食,現金,,,,,,,壞日期行
        2026-10-20 09:00,expense,0,HKD,0,飲食,現金,,,,,,,零金額行
        2026-10-21 09:00,奇怪type,60.00,,60.00,交通,,,,,備註商戶,,,,
        2026-10-22 09:00,transfer,100.00,HKD,100.00,,信用卡,八達通,100.00,HKD,,,,
        2026-10-23 09:00,income,1000.00,HKD,,薪金,銀行,,,,,,,
        """
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 4, "壞日期同零金額行要跳過")
        // id 係原文行 offset，跳過嘅行都佔位。
        XCTAssertEqual(rows.map { $0.id }, [0, 3, 4, 5])
        XCTAssertEqual(rows[0].merchant, "一蘭, 拉麵")
        // 未知 type 當支出；空貨幣預設 HKD；空戶口預設現金；商戶用 Note。
        XCTAssertEqual(rows[1].direction, .expense)
        XCTAssertEqual(rows[1].currencyCode, "HKD")
        XCTAssertEqual(rows[1].accountName, "現金")
        XCTAssertEqual(rows[1].merchant, "備註商戶")
        // 轉賬冇描述：商戶名「轉賬」，目的地保留。
        XCTAssertEqual(rows[2].direction, .transfer)
        XCTAssertEqual(rows[2].merchant, "轉賬")
        XCTAssertEqual(rows[2].destinationAccount, "八達通")
        // Amount (HKD) 空 → hkdMinor 0（之後用匯率換算）；商戶用分類名。
        XCTAssertEqual(rows[3].direction, .income)
        XCTAssertEqual(rows[3].hkdMinor, 0)
        XCTAssertEqual(rows[3].merchant, "薪金")
    }

    func testCSVParseCRLFAndBOM() {
        let text = "\u{FEFF}" + csvHeader + "\r\n"
        + "2026-10-19 12:00,expense,128.00,HKD,128.00,飲食,信用卡,,,,,,,一蘭\r\n"
        + "2026-10-20 12:00,expense,50.00,HKD,50.00,交通,八達通,,,,,,,港鐵\r\n"
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.merchant, "一蘭")
        XCTAssertEqual(rows.last?.merchant, "港鐵")
    }

    func testCSVParseDateFormats() {
        // 匯入日期以香港時區解讀。
        let withTime = ChingCSVImporter.parseDate("2026-10-19 23:34")
        XCTAssertNotNil(withTime)
        if let withTime = withTime {
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: withTime)
            XCTAssertEqual(parts.year, 2026)
            XCTAssertEqual(parts.month, 10)
            XCTAssertEqual(parts.day, 19)
            XCTAssertEqual(parts.hour, 23)
            XCTAssertEqual(parts.minute, 34)
        }
        XCTAssertNotNil(ChingCSVImporter.parseDate("2026-10-19 23:34:56"))
        XCTAssertNotNil(ChingCSVImporter.parseDate("2026-10-19"))
        // 香港 dd/MM/yyyy 跟 ImportExportRound7 語意照認，
        // 19/10 係 10 月 19 號，唔再回 nil。
        let hkDayMonth = ChingCSVImporter.parseDate("19/10/2026")
        XCTAssertNotNil(hkDayMonth)
        if let hkDayMonth = hkDayMonth {
            let parts = calendar.dateComponents([.year, .month, .day], from: hkDayMonth)
            XCTAssertEqual(parts.year, 2026)
            XCTAssertEqual(parts.month, 10)
            XCTAssertEqual(parts.day, 19)
        }
        XCTAssertNil(ChingCSVImporter.parseDate(""))
        XCTAssertNil(ChingCSVImporter.parseDate("唔係日期"))
    }

    func testCSVMinorUnitsRounding() {
        XCTAssertEqual(ChingCSVImporter.minorUnits("1,234.50", currencyCode: "HKD"), 123450)
        XCTAssertEqual(ChingCSVImporter.minorUnits(" 88.2 ", currencyCode: "hkd"), 8820)
        XCTAssertEqual(ChingCSVImporter.minorUnits("1.005", currencyCode: "HKD"), 101) // 四捨五入
        XCTAssertEqual(ChingCSVImporter.minorUnits("1000", currencyCode: "JPY"), 1000)
        XCTAssertEqual(ChingCSVImporter.minorUnits("100.5", currencyCode: "jpy"), 101)
        // Round64：負號金額取絕對值（方向由 Type 欄決定），唔再係 nil。
        XCTAssertEqual(ChingCSVImporter.minorUnits("-50.00", currencyCode: "HKD"), 5000)
        XCTAssertNil(ChingCSVImporter.minorUnits("abc", currencyCode: "HKD"))
        XCTAssertNil(ChingCSVImporter.minorUnits("", currencyCode: "HKD"))
    }

    func testCSVPreviewWithinFileDuplicates() {
        let line = "2026-10-19 12:00,expense,128.00,HKD,128.00,飲食,信用卡,,,,,,,一蘭"
        let rows = ChingCSVImporter.parse(text: csvHeader + "\n" + line + "\n" + line)
        XCTAssertEqual(rows.count, 2)
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["信用卡"], knownCategoryNames: ["餐飲"])
        // 同一檔入面完全相同嘅行：第二行判重複。
        XCTAssertEqual(preview.freshRows.count, 1)
        XCTAssertEqual(preview.duplicateCount, 1)
        XCTAssertEqual(preview.expenseCount, 1)
        XCTAssertEqual(preview.incomeCount, 0)
        XCTAssertEqual(preview.transferCount, 0)
        XCTAssertEqual(preview.fromDate, preview.toDate)
        XCTAssertTrue(preview.newAccounts.isEmpty)
        XCTAssertTrue(preview.unmatchedCategories.isEmpty) // 飲食自動對餐飲
    }

    func testCSVPreviewUnmatchedCountsAndNewAccounts() {
        let text = """
        \(csvHeader)
        2026-10-19 12:00,expense,10.00,HKD,10.00,拼多多💸,新戶口A,,,,,,,拼多多
        2026-10-20 12:00,expense,20.00,HKD,20.00,家居,現金,,,,,,,中電
        2026-10-21 12:00,expense,30.00,HKD,30.00,拼多多💸,現金,,,,,,,拼多多
        2026-10-22 12:00,transfer,40.00,HKD,40.00,唔啱分類,現金,新戶口B,40.00,HKD,,,,
        2026-10-23 12:00,expense,50.00,HKD,50.00,,現金,,,,,,,冇分類
        """
        let rows = ChingCSVImporter.parse(text: text)
        let preview = ChingCSVImporter.preview(
            rows: rows, existingFingerprints: [],
            knownAccounts: ["現金"],
            knownCategoryNames: Set(ExpenseCategory.allCases.map { $0.rawValue }))
        XCTAssertEqual(preview.freshRows.count, 5)
        // 新戶口包括轉賬目的地，按出現次序。
        XCTAssertEqual(preview.newAccounts, ["新戶口A", "新戶口B"])
        // 唔啱分類按首次出現次序＋筆數；轉賬同空分類唔問。
        XCTAssertEqual(preview.unmatchedCategories.map { $0.name }, ["拼多多💸", "家居"])
        XCTAssertEqual(preview.unmatchedCategories.map { $0.count }, [2, 1])
        XCTAssertEqual(preview.expenseCount, 4)
        XCTAssertEqual(preview.transferCount, 1)
        XCTAssertNotNil(preview.fromDate)
        XCTAssertNotNil(preview.toDate)
        if let from = preview.fromDate, let to = preview.toDate {
            XCTAssertLessThan(from, to)
        }
    }

    func testCSVPreviewEmpty() {
        let preview = ChingCSVImporter.preview(
            rows: [], existingFingerprints: ["x"],
            knownAccounts: [], knownCategoryNames: [])
        XCTAssertTrue(preview.freshRows.isEmpty)
        XCTAssertEqual(preview.duplicateCount, 0)
        XCTAssertNil(preview.fromDate)
        XCTAssertNil(preview.toDate)
        XCTAssertTrue(preview.accounts.isEmpty)
        XCTAssertTrue(preview.unmatchedCategories.isEmpty)
    }

    func testCSVResolveCategoryMatrix() {
        func row(category: String, direction: TransactionDirection = .expense) -> ChingCSVRow {
            ChingCSVRow(id: 0, date: date(2026, 10, 19), direction: direction,
                amountMinor: 1000, currencyCode: "HKD", hkdMinor: 1000,
                categoryName: category, accountName: "現金",
                destinationAccount: "", merchant: "商戶", note: "",
                fingerprint: "fp-\(category)")
        }
        // 空分類 → 其他
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: row(category: ""), choices: [:]).category, .other)
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: row(category: ""), choices: [:]).customName, "")
        // 已知內置分類照用
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: row(category: "交通"), choices: [:]).category, .transport)
        // 自動對應
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: row(category: "飲食"), choices: [:]).category, .dining)
        // 用戶未揀：跟建議對應
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: row(category: "拼多多"), choices: [:]).category, .shopping)
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: row(category: "家居"), choices: [:]).category, .home)
        // 用戶未揀又冇建議 → 其他
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: row(category: "神秘分類"), choices: [:]).category, .other)
        // 加新分類 → 自訂名
        let added = ChingCSVImporter.resolveCategory(row: row(category: "神秘分類"), choices: ["神秘分類": .addNew])
        XCTAssertEqual(added.category, .other)
        XCTAssertEqual(added.customName, "神秘分類")
        // 對應去現有自訂分類名 → 其他＋自訂名
        let mappedCustom = ChingCSVImporter.resolveCategory(row: row(category: "神秘分類"), choices: ["神秘分類": .mapTo("我嘅分類")])
        XCTAssertEqual(mappedCustom.category, .other)
        XCTAssertEqual(mappedCustom.customName, "我嘅分類")
        // 已存在嘅自訂分類直接用
        FeatureStore.customCategories = [CustomCategory(name: "寵物", icon: "🐱", colorHex: "#748695")]
        let existing = ChingCSVImporter.resolveCategory(row: row(category: "寵物"), choices: [:])
        XCTAssertEqual(existing.category, .other)
        XCTAssertEqual(existing.customName, "寵物")
        // 轉賬固定其他＋「轉賬」
        let transfer = ChingCSVImporter.resolveCategory(row: row(category: "飲食", direction: .transfer), choices: [:])
        XCTAssertEqual(transfer.category, .other)
        XCTAssertEqual(transfer.customName, "轉賬")
    }

    func testCSVEmojiIcon() {
        XCTAssertEqual(ChingCSVImporter.emojiIcon(from: "拼多多💸"), "💸")
        XCTAssertEqual(ChingCSVImporter.emojiIcon(from: "🍜拉麵"), "🍜")
        XCTAssertEqual(ChingCSVImporter.emojiIcon(from: "寵物🐱用品"), "🐱")
        XCTAssertEqual(ChingCSVImporter.emojiIcon(from: "家居"), "🐾") // 冇 emoji 用預設
        XCTAssertEqual(ChingCSVImporter.emojiIcon(from: ""), "🐾")
    }
}

// MARK: - 預算日／週／月

extension FullFeatureLogicTests {

    func testBudgetLeapFebruaryLastDay() {
        // 2024 閏年 2 月 29 日：剩 1 日。Overnight round5 (Part C
        // C8)：週預算逐日攤分，嗰週 2/26–3/3 = 4 日÷29 + 3 日÷31。
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 290000, monthSpentMinor: 261000,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2024, 2, 29), calendar: calendar)
        XCTAssertEqual(result.daysInMonth, 29)
        XCTAssertEqual(result.remainingDaysIncludingToday, 1)
        XCTAssertEqual(result.weeklyBudgetMinor, 68065)
        XCTAssertEqual(result.remainingMinor, 29000)
        XCTAssertEqual(result.dailyBudgetMinor, 29000)
        XCTAssertFalse(result.isOverBudget)
        XCTAssertTrue(result.hasBudget)
    }

    func testBudgetNonLeapFebruaryFirstDay() {
        // 2026-02-01 星期日，嗰週 1/26–2/1 = 6 日÷31 + 1 日÷28
        // （round5 逐日攤分，唔再成週用 2 月日數）。
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 280000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 2, 1), calendar: calendar)
        XCTAssertEqual(result.daysInMonth, 28)
        XCTAssertEqual(result.remainingDaysIncludingToday, 28)
        XCTAssertEqual(result.weeklyBudgetMinor, 64194)
        XCTAssertEqual(result.dailyBudgetMinor, 10000)
    }

    func testBudgetOverBudgetNegativeDaily() {
        // 超支：剩餘同日預算都係負數，唔夾做 0（畫面要顯示超支幾多）。
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 310000, monthSpentMinor: 341000,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 12, 31), calendar: calendar)
        XCTAssertEqual(result.remainingMinor, -31000)
        XCTAssertEqual(result.remainingDaysIncludingToday, 1)
        XCTAssertEqual(result.dailyBudgetMinor, -31000)
        XCTAssertTrue(result.isOverBudget)
    }

    func testBudgetZeroBudget() {
        let result = BudgetCalculator.calculate(
            monthlyBudgetMinor: 0, monthSpentMinor: 1000,
            weekSpentMinor: 1000, todaySpentMinor: 1000,
            referenceDate: date(2026, 12, 12), calendar: calendar)
        XCTAssertFalse(result.hasBudget)
        XCTAssertEqual(result.weeklyBudgetMinor, 0)
        XCTAssertEqual(result.remainingMinor, -1000)
        XCTAssertEqual(result.dailyBudgetMinor, -50) // -1000 ÷ 20 日
    }

    func testBudgetRounding() {
        // 週預算四捨五入：100000 × 7 ÷ 31 = 22580.645… → 22581
        let january = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100000, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 1, 1), calendar: calendar)
        XCTAssertEqual(january.weeklyBudgetMinor, 22581)
        // 日預算 .5 進位：100010 ÷ 20 = 5000.5 → 5001
        let december = BudgetCalculator.calculate(
            monthlyBudgetMinor: 100010, monthSpentMinor: 0,
            weekSpentMinor: 0, todaySpentMinor: 0,
            referenceDate: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(december.remainingDaysIncludingToday, 20)
        XCTAssertEqual(december.dailyBudgetMinor, 5001)
    }

    func testBudgetProgressFractionClamp() {
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: 0, budgetMinor: 10000), 0, accuracy: 0.0001)
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: 5000, budgetMinor: 10000), 0.5, accuracy: 0.0001)
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: 10000, budgetMinor: 10000), 1, accuracy: 0.0001)
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: 25000, budgetMinor: 10000), 1, accuracy: 0.0001)
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: -5000, budgetMinor: 10000), 0, accuracy: 0.0001)
        // Round162：cap ≤0 而已花 >0 即爆晒填滿（同 web
        // round154 零 cap 一把尺），唔再空條扮未用。
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: 5000, budgetMinor: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: 5000, budgetMinor: -10000), 1, accuracy: 0.0001)
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: 0, budgetMinor: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(BudgetCalculator.progressFraction(spentMinor: -5000, budgetMinor: 0), 0, accuracy: 0.0001)
    }

    func testBudgetFromTransactions() {
        // 月預算存 UserDefaults「monthlyBudgetHKD」（港幣元）。
        UserDefaults.standard.set(3100.0, forKey: "monthlyBudgetHKD")
        // 2026-12-12 星期六；本週由星期一 12-07 起。
        let reference = date(2026, 12, 12)
        let trashed = txn(reference, amountMinor: 32000, fingerprint: "trashed")
        trashed.isTrashed = true
        let transactions = [
            txn(reference, amountMinor: 1000, fingerprint: "today"),
            txn(date(2026, 12, 7), amountMinor: 2000, fingerprint: "monday"),
            txn(date(2026, 12, 6), amountMinor: 4000, fingerprint: "sunday-prev-week"),
            txn(date(2026, 11, 30), amountMinor: 8000, fingerprint: "last-month"),
            txn(date(2026, 12, 20), amountMinor: 16000, fingerprint: "future-this-month"),
            txn(reference, amountMinor: 32000, status: .pending, fingerprint: "pending"),
            txn(reference, amountMinor: 32000, direction: .income, fingerprint: "income"),
            txn(reference, amountMinor: 32000, direction: .transfer, fingerprint: "transfer"),
            trashed
        ]
        let result = BudgetCalculator.calculate(
            transactions: transactions, referenceDate: reference, calendar: calendar)
        XCTAssertEqual(result.monthlyBudgetMinor, 310000)
        // 本月：今日 1000 + 週一 2000 + 上週日 4000 + 未來 16000
        XCTAssertEqual(result.monthSpentMinor, 23000)
        // 本週（週一至今日，未來唔計）：1000 + 2000
        XCTAssertEqual(result.weekSpentMinor, 3000)
        XCTAssertEqual(result.todaySpentMinor, 1000)
        XCTAssertEqual(result.remainingMinor, 310000 - 23000)
    }

    func testBudgetFromTransactionsNoBudgetSet() {
        let result = BudgetCalculator.calculate(
            transactions: [txn(date(2026, 12, 12), amountMinor: 1000)],
            referenceDate: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(result.monthlyBudgetMinor, 0)
        XCTAssertFalse(result.hasBudget)
        XCTAssertEqual(result.monthSpentMinor, 1000)
    }
}

// MARK: - 分拆驗證

extension FullFeatureLogicTests {

    private func part(_ merchant: String, _ amountMinor: Int,
        category: ExpenseCategory = .dining) -> SplitCalculator.Part {
        SplitCalculator.Part(merchant: merchant, category: category, amountMinor: amountMinor)
    }

    func testSplitTotalsAndRemaining() {
        let parts = [part("A", 6000), part("B", 4000, category: .transport)]
        XCTAssertEqual(SplitCalculator.totalMinor(parts: parts), 10000)
        XCTAssertEqual(SplitCalculator.remainingMinor(totalMinor: 10000, parts: parts), 0)
        XCTAssertEqual(SplitCalculator.remainingMinor(totalMinor: 11000, parts: parts), 1000)  // 未填夠
        XCTAssertEqual(SplitCalculator.remainingMinor(totalMinor: 9000, parts: parts), -1000)  // 超出
        XCTAssertEqual(SplitCalculator.totalMinor(parts: []), 0)
    }

    func testSplitValidationErrors() {
        // 少過 2 項
        XCTAssertFalse(SplitCalculator.isValid(totalMinor: 10000, parts: []))
        XCTAssertFalse(SplitCalculator.isValid(totalMinor: 10000, parts: [part("A", 10000)]))
        XCTAssertNotNil(SplitCalculator.validationError(totalMinor: 10000, parts: [part("A", 10000)]))
        // 金額 ≤ 0
        XCTAssertFalse(SplitCalculator.isValid(totalMinor: 10000, parts: [part("A", 10000), part("B", 0)]))
        XCTAssertFalse(SplitCalculator.isValid(totalMinor: 10000, parts: [part("A", 11000), part("B", -1000)]))
        // 商戶名空白
        XCTAssertFalse(SplitCalculator.isValid(totalMinor: 10000, parts: [part("A", 5000), part("  ", 5000)]))
        XCTAssertFalse(SplitCalculator.isValid(totalMinor: 10000, parts: [part("A", 5000), part("", 5000)]))
        // 未填夠：錯誤訊息要講差幾多
        let shortError = SplitCalculator.validationError(
            totalMinor: 10000, parts: [part("A", 6000), part("B", 3900)], currencyCode: "HKD")
        XCTAssertNotNil(shortError)
        XCTAssertTrue(shortError?.contains("HKD 1.00") ?? false, "實際：\(shortError ?? "nil")")
        // 超出：錯誤訊息要講超出幾多
        let overError = SplitCalculator.validationError(
            totalMinor: 10000, parts: [part("A", 6000), part("B", 4100)], currencyCode: "HKD")
        XCTAssertNotNil(overError)
        XCTAssertTrue(overError?.contains("HKD 1.00") ?? false, "實際：\(overError ?? "nil")")
        // 啱啱好 → 合格、冇錯誤
        XCTAssertTrue(SplitCalculator.isValid(totalMinor: 10000, parts: [part("A", 6000), part("B", 4000)]))
        XCTAssertNil(SplitCalculator.validationError(
                totalMinor: 10000, parts: [part("A", 6000), part("B", 4000)], currencyCode: "HKD"))
        // 三項以上都得
        XCTAssertTrue(SplitCalculator.isValid(
                totalMinor: 10000, parts: [part("A", 3333), part("B", 3333), part("C", 3334)]))
    }

    func testSplitEqualSplitDistribution() {
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 100, count: 3), [34, 33, 33])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 99, count: 3), [33, 33, 33])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 10001, count: 2), [5001, 5000])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 5, count: 5), [1, 1, 1, 1, 1])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 2, count: 5), [1, 1, 0, 0, 0])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 0, count: 3), [0, 0, 0])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 10000, count: 0), [])
        XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: 10000, count: -2), [])
        // 總和永遠等於總額（正數情況逐一驗）
        for total in [1, 7, 100, 9999, 123457] {
            for count in [2, 3, 7] {
                XCTAssertEqual(SplitCalculator.equalSplit(totalMinor: total, count: count).reduce(0, +), total)
            }
        }
    }

    func testSplitAmountTextParsing() {
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1,234.50", currencyCode: "HKD"), 123450)
        XCTAssertEqual(SplitCalculator.parseAmountMinor(" 88.2 ", currencyCode: "HKD"), 8820)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1200", currencyCode: "JPY"), 1200)
        XCTAssertEqual(SplitCalculator.parseAmountMinor("1200.4", currencyCode: "JPY"), 1200)
        XCTAssertNil(SplitCalculator.parseAmountMinor("0", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("-50", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("abc", currencyCode: "HKD"))
        XCTAssertNil(SplitCalculator.parseAmountMinor("", currencyCode: "HKD"))

        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 123450, currencyCode: "HKD"), "1234.50")
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 5, currencyCode: "HKD"), "0.05")
        XCTAssertEqual(SplitCalculator.amountText(amountMinor: 1200, currencyCode: "JPY"), "1200")
    }
}

// MARK: - 訂閱雷達計分

extension FullFeatureLogicTests {

    func testSubscriptionCertainFullScore() {
        let txns = [
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        let candidate = found.first
        XCTAssertEqual(candidate?.confidence, .certain)
        XCTAssertEqual(candidate?.score, 100) // 原始分 >100，夾到 100
        XCTAssertEqual(candidate?.count, 3)
        XCTAssertEqual(candidate?.amountMinor, 7800)
        XCTAssertEqual(candidate?.currencyCode, "HKD")
        XCTAssertEqual(candidate?.averageGapDays, 31) // 30 日 + 31 日平均四捨五入
        XCTAssertEqual(candidate?.priceUp, false)
        XCTAssertEqual(candidate?.evidence.count, 3)
        for reason in [SubscriptionRadar.Reason.monthlyGap, .similarDay, .sameAmount,
            .subscriptionCategory, .knownMerchant, .threePlusRegular] {
            XCTAssertTrue(candidate?.reasons.contains(reason) ?? false, "缺理由 \(reason)")
        }
        // ContinuousRound7：下次預計跟曆法月推（12 月 15 號），
        // 唔加平均間隔 31 日漂移到 12 月 16 號。
        XCTAssertEqual(candidate?.nextExpectedDate, date(2026, 12, 15))
    }

    func testSubscriptionSuspectedScoreBand() {
        // 未知商戶 + 其他分類：間隔 25 日（+40）+ 同金額（+25），日子差 6 日冇分 = 65 疑似。
        let txns = [
            txn(date(2026, 10, 1), merchant: "神秘服務", amountMinor: 5000),
            txn(date(2026, 10, 26), merchant: "神秘服務", amountMinor: 5000)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.score, 65)
        XCTAssertEqual(found.first?.confidence, .suspected)
        XCTAssertTrue(found.first?.reasons.contains(.monthlyGap) ?? false)
        XCTAssertTrue(found.first?.reasons.contains(.sameAmount) ?? false)
    }

    func testSubscriptionBelowThresholdNotReported() {
        // 間隔 20 日（冇月間隔分）、日子差遠、金額差 8%（串到鏈但冇金額分）→ 低過 55 唔提示。
        let txns = [
            txn(date(2026, 10, 1), merchant: "神秘服務", amountMinor: 10000),
            txn(date(2026, 10, 21), merchant: "神秘服務", amountMinor: 10800)
        ]
        XCTAssertTrue(SubscriptionRadar.detect(transactions: txns, calendar: calendar).isEmpty)
        // 得一筆唔成鏈。
        XCTAssertTrue(SubscriptionRadar.detect(transactions: [txns[0]], calendar: calendar).isEmpty)
        XCTAssertTrue(SubscriptionRadar.detect(transactions: [], calendar: calendar).isEmpty)
    }

    func testSubscriptionChainGapBoundaries() {
        func netflixPair(_ first: Date, _ second: Date) -> [LedgerTransaction] {
            [txn(first, merchant: "Netflix", amountMinor: 7800, category: .subscription),
                txn(second, merchant: "Netflix", amountMinor: 7800, category: .subscription)]
        }
        // 19 日：串唔到鏈（下限 20）
        XCTAssertTrue(SubscriptionRadar.detect(
                transactions: netflixPair(date(2026, 10, 1), date(2026, 10, 20)), calendar: calendar).isEmpty)
        // 20 日：串到（同金額 25 + 分類 20 + 已知商戶 20 = 65）
        XCTAssertEqual(SubscriptionRadar.detect(
                transactions: netflixPair(date(2026, 10, 1), date(2026, 10, 21)), calendar: calendar).first?.score, 65)
        // 40 日：串到（上限 40）
        XCTAssertEqual(SubscriptionRadar.detect(
                transactions: netflixPair(date(2026, 10, 1), date(2026, 11, 10)), calendar: calendar).count, 1)
        // 41 日：串唔到
        XCTAssertTrue(SubscriptionRadar.detect(
                transactions: netflixPair(date(2026, 10, 1), date(2026, 11, 11)), calendar: calendar).isEmpty)
    }

    func testSubscriptionAmountJumpBreaksChain() {
        // 金額差 >10% 串唔到鏈，就算月月出現都唔提示。
        let txns = [
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 10000, category: .subscription)
        ]
        XCTAssertTrue(SubscriptionRadar.detect(transactions: txns, calendar: calendar).isEmpty)
    }

    func testSubscriptionSimilarAmountAndPriceUp() {
        // 加價 4%：金額接近（+15，唔係同金額 +25），priceUp = true。
        // 40（間隔）+ 25（同日）+ 15 = 80，兩筆未到肯定線。
        let txns = [
            txn(date(2026, 10, 15), merchant: "神秘服務", amountMinor: 10000),
            txn(date(2026, 11, 15), merchant: "神秘服務", amountMinor: 10400)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.first?.score, 80)
        XCTAssertEqual(found.first?.confidence, .suspected)
        XCTAssertEqual(found.first?.priceUp, true)
        XCTAssertTrue(found.first?.reasons.contains(.similarAmount) ?? false)
        XCTAssertFalse(found.first?.reasons.contains(.sameAmount) ?? true)
        XCTAssertEqual(found.first?.amountMinor, 10400) // 用最近一筆金額
    }

    func testSubscriptionCloseDayPartialPoints() {
        // 日子差 4 日 → closeDay +15（唔係 similarDay +25）；間隔 35 日 +40、同金額 +25 = 80。
        let txns = [
            txn(date(2026, 10, 10), merchant: "神秘服務", amountMinor: 5000),
            txn(date(2026, 11, 14), merchant: "神秘服務", amountMinor: 5000)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.first?.score, 80)
        XCTAssertTrue(found.first?.reasons.contains(.closeDay) ?? false)
        XCTAssertFalse(found.first?.reasons.contains(.similarDay) ?? true)
    }

    func testSubscriptionDailyCategoryPenalty() {
        // 日常分類 -25：40 + 25 + 25 - 25 = 65，只到疑似，唔會誤判肯定。
        let txns = [
            txn(date(2026, 10, 15), merchant: "茶餐廳", amountMinor: 5000, category: .dining),
            txn(date(2026, 11, 15), merchant: "茶餐廳", amountMinor: 5000, category: .dining)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.first?.score, 65)
        XCTAssertEqual(found.first?.confidence, .suspected)
        XCTAssertTrue(found.first?.reasons.contains(.dailyCategory) ?? false)
    }

    @MainActor
    func testSubscriptionFiltersNonConfirmedAndGeneric() throws {
        // CI 修復（GH320）：每組用全新交易物件，唔共用 base 陣列
        // 再 subscript 改 @Model 物件（共用 reference 會累積改動，
        // 三組互相污染）；而且要 insert 入 in-memory context 之後
        // 先定第二筆嘅 raw 狀態——GH320 三組一齊漏入雷達，
        // 即係 detect 嗰刻第二筆睇落係 confirmed／expense／未刪；
        // insert 後先寫 raw 欄位，狀態先至確定落到 backing store。
        // 定完狀態即刻 assert raw 欄位，令 fixture 壞咗嗰陣
        // 失敗訊息直接指出係邊個欄位，唔使估。
        let (container, context) = try inMemoryContext()
        defer { _ = container } // 保持 in-memory container 存活到 test 結束
        func netflixPair(secondStatus: TransactionStatus = .confirmed,
                         secondDirection: TransactionDirection = .expense,
                         secondTrashed: Bool = false) throws -> [LedgerTransaction] {
            let first = txn(date(2026, 10, 15), merchant: "Netflix",
                            amountMinor: 7800, category: .subscription)
            let second = txn(date(2026, 11, 15), merchant: "Netflix",
                             amountMinor: 7800, direction: secondDirection,
                             category: .subscription, status: secondStatus)
            context.insert(first)
            context.insert(second)
            second.statusRaw = secondStatus.rawValue
            second.directionRaw = secondDirection.rawValue
            second.isTrashed = secondTrashed
            second.trashedAt = secondTrashed ? date(2026, 11, 16) : nil
            try context.save()
            XCTAssertEqual(second.statusRaw, secondStatus.rawValue)
            XCTAssertEqual(second.directionRaw, secondDirection.rawValue)
            XCTAssertEqual(second.isTrashed, secondTrashed)
            return [first, second]
        }
        // Positive control：兩筆都已確認支出 → 一定偵測到，
        // 證明下面三組空結果係 filter 擋走，唔係 fixture 壞。
        XCTAssertEqual(SubscriptionRadar.detect(
            transactions: try netflixPair(), calendar: calendar).count, 1)
        // 其中一筆待確認 → 得一筆已確認，唔成候選。
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: try netflixPair(secondStatus: .pending), calendar: calendar).isEmpty)
        // 收入唔計。
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: try netflixPair(secondDirection: .income), calendar: calendar).isEmpty)
        // 垃圾桶唔計。
        XCTAssertTrue(SubscriptionRadar.detect(
            transactions: try netflixPair(secondTrashed: true), calendar: calendar).isEmpty)
        // 通用商戶（八達通）唔當訂閱證據。
        let octopus = [
            txn(date(2026, 10, 15), merchant: "八達通", amountMinor: 50000, category: .subscription),
            txn(date(2026, 11, 15), merchant: "八達通", amountMinor: 50000, category: .subscription)
        ]
        XCTAssertTrue(SubscriptionRadar.detect(transactions: octopus, calendar: calendar).isEmpty)
    }

    func testSubscriptionCustomCategoryCounts() {
        // 自訂分類名「訂閱」都攞分類分，就算內置分類係其他。
        let first = txn(date(2026, 10, 15), merchant: "神秘服務", amountMinor: 5000)
        let second = txn(date(2026, 11, 15), merchant: "神秘服務", amountMinor: 5000)
        first.customCategoryName = "訂閱"
        second.customCategoryName = "訂閱"
        let found = SubscriptionRadar.detect(transactions: [first, second], calendar: calendar)
        // 40 + 25 + 25 + 20 = 110 → 夾 100 肯定
        XCTAssertEqual(found.first?.score, 100)
        XCTAssertEqual(found.first?.categoryName, "訂閱")
        XCTAssertTrue(found.first?.reasons.contains(.subscriptionCategory) ?? false)
    }

    func testSubscriptionIgnoredKeysSuppress() {
        let txns = [
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription)
        ]
        let key = SubscriptionRadar.ignoreKey(normalizedMerchant: "netflix", amountMinor: 7800, currencyCode: "HKD")
        XCTAssertEqual(key, "netflix|7800|HKD")
        XCTAssertTrue(SubscriptionRadar.detect(
                transactions: txns, ignoredKeys: [key], calendar: calendar).isEmpty)
        // 唔同金額嘅 ignore key 唔會誤殺。
        XCTAssertEqual(SubscriptionRadar.detect(
                transactions: txns, ignoredKeys: ["netflix|9999|HKD"], calendar: calendar).count, 1)
    }

    func testSubscriptionExistingRuleSuppressesUnlessPriceJump() {
        let txns = [
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription)
        ]
        // 已有差唔多金額嘅同商戶規則 → 唔再提示。
        let tracked = RecurringRule(merchant: "Netflix", amountMinor: 7800)
        XCTAssertTrue(SubscriptionRadar.detect(
                transactions: txns, existingRules: [tracked], calendar: calendar).isEmpty)
        // 加價超過 15%（規則 6000 → 而家 7800，+30%）→ 再提示。
        let oldPrice = RecurringRule(merchant: "Netflix", amountMinor: 6000)
        XCTAssertEqual(SubscriptionRadar.detect(
                transactions: txns, existingRules: [oldPrice], calendar: calendar).count, 1)
        // 其他商戶嘅規則唔影響。
        let other = RecurringRule(merchant: "Spotify", amountMinor: 7800)
        XCTAssertEqual(SubscriptionRadar.detect(
                transactions: txns, existingRules: [other], calendar: calendar).count, 1)
    }

    func testSubscriptionMerchantNormalizationAndKnown() {
        XCTAssertEqual(SubscriptionRadar.normalizedMerchant("NETFLIX.COM"), "netflix")
        XCTAssertEqual(SubscriptionRadar.normalizedMerchant("Apple Inc."), "apple")
        XCTAssertEqual(SubscriptionRadar.normalizedMerchant("HKBN Ltd"), "hkbn")
        XCTAssertEqual(SubscriptionRadar.normalizedMerchant("  Spotify  AB "), "spotify ab")
        XCTAssertEqual(SubscriptionRadar.normalizedMerchant("!!!"), "")
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("Netflix"))
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("iCloud"))
        XCTAssertTrue(SubscriptionRadar.isKnownMerchant("中電"))
        XCTAssertFalse(SubscriptionRadar.isKnownMerchant("神秘服務"))
        XCTAssertFalse(SubscriptionRadar.isKnownMerchant(""))
    }

    func testSubscriptionMakeRuleClampsDayAndDefaults() {
        let candidate = SubscriptionRadar.Candidate(
            merchant: "神秘服務", normalizedMerchant: "神秘服務", score: 90,
            confidence: .certain, count: 3, amountMinor: 5000, currencyCode: "HKD",
            accountName: "", categoryName: "", averageGapDays: 30,
            lastDate: date(2026, 1, 31), nextExpectedDate: date(2026, 3, 2),
            priceUp: false, reasons: [], evidence: [])
        let rule = SubscriptionRadar.makeRule(from: candidate, calendar: calendar)
        XCTAssertEqual(rule.merchant, "神秘服務")
        XCTAssertEqual(rule.amountMinor, 5000)
        XCTAssertEqual(rule.dayOfMonth, 28) // 31 號夾到 28，跟現有規則慣例
        XCTAssertEqual(rule.categoryRaw, "訂閱") // 空分類預設訂閱
        XCTAssertEqual(rule.accountName, "信用卡") // 空戶口預設信用卡
        XCTAssertEqual(rule.frequencyRaw, "monthly")
        XCTAssertEqual(rule.nextDate, date(2026, 3, 2))
        XCTAssertTrue(rule.enabled)
    }

    func testSubscriptionSortingCertainFirst() {
        let txns = [
            // 疑似（65 分）
            txn(date(2026, 10, 1), merchant: "神秘服務", amountMinor: 5000),
            txn(date(2026, 10, 26), merchant: "神秘服務", amountMinor: 5000),
            // 肯定（100 分）
            txn(date(2026, 9, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 10, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription),
            txn(date(2026, 11, 15), merchant: "Netflix", amountMinor: 7800, category: .subscription)
        ]
        let found = SubscriptionRadar.detect(transactions: txns, calendar: calendar)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found.first?.merchant, "Netflix")
        XCTAssertEqual(found.first?.confidence, .certain)
        XCTAssertEqual(found.last?.confidence, .suspected)
    }
}

// MARK: - 商戶排名

extension FullFeatureLogicTests {

    func testMerchantRankingOrderShareAndCount() {
        let base = date(2026, 12, 12)
        let txns = [
            txn(base, merchant: "百佳", amountMinor: 30000, fingerprint: "a1"),
            txn(base.addingTimeInterval(3600), merchant: "百佳", amountMinor: 10000, fingerprint: "a2"),
            txn(base, merchant: "惠康", amountMinor: 40000, fingerprint: "b1"),
            txn(base, merchant: "一田", amountMinor: 20000, fingerprint: "c1")
        ]
        let ranking = MerchantRankingCalculator.ranking(transactions: txns)
        XCTAssertEqual(ranking.count, 3)
        // 百佳同惠康同為 40000：打和按商戶名排序（惠 < 百？Unicode 惠 U+60E0 < 百 U+767E）
        XCTAssertEqual(ranking.map { $0.totalMinor }, [40000, 40000, 20000])
        XCTAssertEqual(ranking.map { $0.merchant }, ["惠康", "百佳", "一田"])
        let parknshop = ranking.first { $0.merchant == "百佳" }
        XCTAssertEqual(parknshop?.count, 2)
        XCTAssertEqual(parknshop?.share ?? 0, 0.4, accuracy: 0.0001)
        // 商戶交易新至舊
        XCTAssertEqual(parknshop?.transactions.map { $0.fingerprint }, ["a2", "a1"])
        let totalShare = ranking.reduce(0.0) { $0 + $1.share }
        XCTAssertEqual(totalShare, 1.0, accuracy: 0.0001)
    }

    func testMerchantRankingFiltersAndLimit() {
        let base = date(2026, 12, 12)
        let trashed = txn(base, merchant: "垃圾商戶", amountMinor: 99900, fingerprint: "t")
        trashed.isTrashed = true
        let txns = [
            txn(base, merchant: "百佳", amountMinor: 30000, fingerprint: "a"),
            txn(base, merchant: "惠康", amountMinor: 20000, fingerprint: "b"),
            txn(base, merchant: "一田", amountMinor: 10000, fingerprint: "c"),
            txn(base, merchant: "待確認商戶", amountMinor: 99900, status: .pending, fingerprint: "p"),
            txn(base, merchant: "收入商戶", amountMinor: 99900, direction: .income, fingerprint: "i"),
            txn(base, merchant: "轉賬商戶", amountMinor: 99900, direction: .transfer, fingerprint: "tr"),
            trashed
        ]
        let ranking = MerchantRankingCalculator.ranking(transactions: txns)
        XCTAssertEqual(ranking.map { $0.merchant }, ["百佳", "惠康", "一田"])
        XCTAssertEqual(MerchantRankingCalculator.ranking(transactions: txns, limit: 2).count, 2)
        XCTAssertTrue(MerchantRankingCalculator.ranking(transactions: txns, limit: 0).isEmpty)
        XCTAssertTrue(MerchantRankingCalculator.ranking(transactions: txns, limit: -5).isEmpty)
        // 收入方向排名只計收入
        let incomeRanking = MerchantRankingCalculator.ranking(transactions: txns, direction: .income)
        XCTAssertEqual(incomeRanking.map { $0.merchant }, ["收入商戶"])
        XCTAssertTrue(MerchantRankingCalculator.ranking(transactions: []).isEmpty)
    }

    func testMerchantRankingUnnamedTrimAndHkdMinor() {
        let base = date(2026, 12, 12)
        let foreign = txn(base, merchant: "東京商店", amountMinor: 1000,
            currencyCode: "JPY", fingerprint: "jpy")
        foreign.hkdMinor = 5230 // 匯入原檔港幣優先，唔用匯率重算
        let txns = [
            txn(base, merchant: "  百佳  ", amountMinor: 10000, fingerprint: "trim"),
            txn(base, merchant: "百佳", amountMinor: 5000, fingerprint: "plain"),
            txn(base, merchant: "   ", amountMinor: 7000, fingerprint: "blank"),
            foreign
        ]
        let ranking = MerchantRankingCalculator.ranking(transactions: txns)
        // trim 後同名合併
        XCTAssertEqual(ranking.first { $0.merchant == "百佳" }?.totalMinor, 15000)
        XCTAssertEqual(ranking.first { $0.merchant == "百佳" }?.count, 2)
        // 空名歸入「未命名商戶」
        XCTAssertEqual(ranking.first { $0.merchant == "未命名商戶" }?.totalMinor, 7000)
        XCTAssertEqual(ranking.first { $0.merchant == "東京商店" }?.totalMinor, 5230)
    }
}

// MARK: - 趨勢分桶

extension FullFeatureLogicTests {

    func testTrendGranularityBucketCounts() {
        XCTAssertEqual(TrendGranularity.day.bucketCount, 30)
        XCTAssertEqual(TrendGranularity.week.bucketCount, 12)
        XCTAssertEqual(TrendGranularity.month.bucketCount, 12)
        XCTAssertEqual(TrendGranularity.allCases.count, 3)
    }

    func testTrendMondayOfWeek() {
        // 2026-12-12 星期六 → 週一 12-07；12-13 星期日 → 都係 12-07；12-07 本身係週一。
        XCTAssertEqual(TrendCalculator.mondayOfWeek(containing: date(2026, 12, 12), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 7)))
        XCTAssertEqual(TrendCalculator.mondayOfWeek(containing: date(2026, 12, 13), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 7)))
        XCTAssertEqual(TrendCalculator.mondayOfWeek(containing: date(2026, 12, 7), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 7)))
        XCTAssertEqual(TrendCalculator.mondayOfWeek(containing: date(2026, 12, 14), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 14)))
    }

    func testTrendWindowStartAndOffsetClamp() {
        let reference = date(2026, 12, 12)
        // 日窗口：最近 30 日，第一個 bucket = 11-13
        XCTAssertEqual(TrendCalculator.windowStart(granularity: .day, windowOffset: 0,
                referenceDate: reference, calendar: calendar),
            calendar.startOfDay(for: date(2026, 11, 13)))
        // 上一個窗口再推前 30 日
        XCTAssertEqual(TrendCalculator.windowStart(granularity: .day, windowOffset: -1,
                referenceDate: reference, calendar: calendar),
            calendar.startOfDay(for: date(2026, 10, 14)))
        // 正 offset 夾到 0，窗口永遠唔去未來
        XCTAssertEqual(TrendCalculator.windowStart(granularity: .day, windowOffset: 5,
                referenceDate: reference, calendar: calendar),
            TrendCalculator.windowStart(granularity: .day, windowOffset: 0,
                referenceDate: reference, calendar: calendar))
        // 月窗口：最近 12 個月，第一個 = 2026-01-01
        XCTAssertEqual(TrendCalculator.windowStart(granularity: .month, windowOffset: 0,
                referenceDate: reference, calendar: calendar),
            calendar.startOfDay(for: date(2026, 1, 1)))
        // 週窗口：最近 12 週，第一個週一 = 12-07 減 11 週 = 09-21
        XCTAssertEqual(TrendCalculator.windowStart(granularity: .week, windowOffset: 0,
                referenceDate: reference, calendar: calendar),
            calendar.startOfDay(for: date(2026, 9, 21)))
    }

    func testTrendDayBucketsBoundaries() {
        let reference = date(2026, 12, 12)
        let entries = [
            TrendCalculator.Entry(date: date(2026, 11, 13, hour: 0), minor: 100),   // 窗口首日 00:00，計
            TrendCalculator.Entry(date: date(2026, 11, 12, hour: 23, minute: 59), minor: 200), // 窗口外，唔計
            TrendCalculator.Entry(date: date(2026, 12, 12, hour: 23, minute: 59), minor: 300), // 今日，計
            TrendCalculator.Entry(date: date(2026, 12, 13, hour: 0), minor: 400)    // 未來，唔計
        ]
        let buckets = TrendCalculator.buckets(
            entries: entries, granularity: .day, referenceDate: reference, calendar: calendar)
        XCTAssertEqual(buckets.count, 30)
        XCTAssertEqual(buckets.first?.totalMinor, 100)
        XCTAssertEqual(buckets.first?.count, 1)
        XCTAssertEqual(buckets.last?.totalMinor, 300)
        XCTAssertEqual(buckets.reduce(0) { $0 + $1.totalMinor }, 400)
        XCTAssertEqual(buckets.reduce(0) { $0 + $1.count }, 2)
        // bucket 範圍連續、[start, end)
        for index in 1..<buckets.count {
            XCTAssertEqual(buckets[index].start, buckets[index - 1].end)
            XCTAssertEqual(buckets[index].index, index)
        }
    }

    func testTrendWeekBucketsMondayBoundary() {
        let reference = date(2026, 12, 12) // 星期六，本週週一 12-07
        let entries = [
            TrendCalculator.Entry(date: date(2026, 12, 6), minor: 100),  // 星期日，屬上週 bucket
            TrendCalculator.Entry(date: date(2026, 12, 7), minor: 200),  // 星期一，本週 bucket
            TrendCalculator.Entry(date: date(2026, 12, 13), minor: 400)  // 星期日，仍屬本週
        ]
        let buckets = TrendCalculator.buckets(
            entries: entries, granularity: .week, referenceDate: reference, calendar: calendar)
        XCTAssertEqual(buckets.count, 12)
        XCTAssertEqual(buckets[10].totalMinor, 100)
        XCTAssertEqual(buckets[11].totalMinor, 600)
        XCTAssertEqual(buckets[11].count, 2)
        XCTAssertEqual(buckets[11].start, calendar.startOfDay(for: date(2026, 12, 7)))
    }

    func testTrendMonthBucketsAcrossYearAndLeap() {
        let reference = date(2026, 12, 12)
        let entries = [
            TrendCalculator.Entry(date: date(2026, 1, 31), minor: 100),
            TrendCalculator.Entry(date: date(2026, 2, 1), minor: 200),
            TrendCalculator.Entry(date: date(2025, 12, 31), minor: 400), // 窗口外
            TrendCalculator.Entry(date: date(2026, 12, 1), minor: 800)
        ]
        let buckets = TrendCalculator.buckets(
            entries: entries, granularity: .month, referenceDate: reference, calendar: calendar)
        XCTAssertEqual(buckets.count, 12)
        XCTAssertEqual(buckets[0].totalMinor, 100)
        XCTAssertEqual(buckets[1].totalMinor, 200)
        XCTAssertEqual(buckets[11].totalMinor, 800)
        XCTAssertEqual(buckets.reduce(0) { $0 + $1.totalMinor }, 1100)

        // 閏年 2 月 bucket 範圍：2024-02-01 至 2024-03-01
        let leapRange = TrendCalculator.bucketRange(
            granularity: .month, windowStart: calendar.startOfDay(for: date(2024, 2, 1)),
            index: 0, calendar: calendar)
        XCTAssertEqual(leapRange.end, calendar.startOfDay(for: date(2024, 3, 1)))
        XCTAssertEqual(calendar.dateComponents([.day], from: leapRange.start, to: leapRange.end).day, 29)
    }

    func testTrendSummary() {
        let empty = TrendCalculator.summary(of: [])
        XCTAssertEqual(empty.totalMinor, 0)
        XCTAssertEqual(empty.averageMinor, 0)
        XCTAssertNil(empty.maxBucket)

        let reference = date(2026, 12, 12)
        let zeroBuckets = TrendCalculator.buckets(
            entries: [], granularity: .day, referenceDate: reference, calendar: calendar)
        let zeroSummary = TrendCalculator.summary(of: zeroBuckets)
        XCTAssertEqual(zeroSummary.totalMinor, 0)
        XCTAssertEqual(zeroSummary.averageMinor, 0)
        // 全零時 maxBucket 唔係 nil、總額 0；打和時回邊個 bucket 唔鎖死
        //（TrendSummary 註解話最後一個，但 max(by:) 打和行為要 CI 實測先知）。
        XCTAssertEqual(zeroSummary.maxBucket?.totalMinor, 0)

        // 平均四捨五入：(100 + 101) ÷ 2 = 100.5 → 101
        let two = [
            TrendBucket(index: 0, start: reference, end: reference, totalMinor: 100, count: 1),
            TrendBucket(index: 1, start: reference, end: reference, totalMinor: 101, count: 1)
        ]
        let summary = TrendCalculator.summary(of: two)
        XCTAssertEqual(summary.totalMinor, 201)
        XCTAssertEqual(summary.averageMinor, 101)
        XCTAssertEqual(summary.maxBucket?.index, 1)
    }

    func testTrendBucketsFromTransactionsFilters() {
        let reference = date(2026, 12, 12)
        let trashed = txn(reference, amountMinor: 8000, fingerprint: "trashed")
        trashed.isTrashed = true
        let foreign = txn(reference, amountMinor: 1000, currencyCode: "JPY", fingerprint: "jpy")
        foreign.hkdMinor = 5230
        let txns = [
            txn(reference, amountMinor: 10000, fingerprint: "expense"),
            txn(reference, amountMinor: 20000, status: .pending, fingerprint: "pending"),
            txn(reference, amountMinor: 40000, direction: .income, fingerprint: "income"),
            txn(reference, amountMinor: 80000, direction: .transfer, fingerprint: "transfer"),
            trashed,
            foreign
        ]
        let expenseBuckets = TrendCalculator.buckets(
            transactions: txns, granularity: .day, direction: .expense,
            referenceDate: reference, calendar: calendar)
        // 只計已確認支出；外幣用原檔港幣 5230
        XCTAssertEqual(expenseBuckets.last?.totalMinor, 10000 + 5230)
        XCTAssertEqual(expenseBuckets.last?.count, 2)

        let incomeBuckets = TrendCalculator.buckets(
            transactions: txns, granularity: .day, direction: .income,
            referenceDate: reference, calendar: calendar)
        XCTAssertEqual(incomeBuckets.last?.totalMinor, 40000)
        XCTAssertEqual(incomeBuckets.last?.count, 1)
    }

    func testDailyTotalsGrouping() {
        let trashed = txn(date(2026, 12, 12), amountMinor: 9900, fingerprint: "trashed")
        trashed.isTrashed = true
        let txns = [
            txn(date(2026, 12, 12, hour: 9), amountMinor: 1000, fingerprint: "a"),
            txn(date(2026, 12, 12, hour: 21), amountMinor: 2000, direction: .income, fingerprint: "b"),
            txn(date(2026, 12, 12, hour: 22), amountMinor: 4000, direction: .transfer, fingerprint: "c"),
            txn(date(2026, 12, 11), amountMinor: 8000, fingerprint: "d"),
            txn(date(2026, 12, 12), amountMinor: 9900, status: .pending, fingerprint: "pending"),
            trashed
        ]
        let totals = DailyTotals.totals(for: txns, calendar: calendar)
        XCTAssertEqual(totals.count, 2)
        XCTAssertEqual(totals.first?.date, calendar.startOfDay(for: date(2026, 12, 12))) // 最新排先
        XCTAssertEqual(totals.first?.expenseMinor, 1000)
        XCTAssertEqual(totals.first?.incomeMinor, 2000)
        XCTAssertEqual(totals.first?.transferMinor, 4000)
        XCTAssertEqual(totals.first?.count, 3)
        XCTAssertEqual(totals.first?.netMinor, 1000) // 收入 - 支出，轉賬唔計
        XCTAssertEqual(totals.last?.expenseMinor, 8000)

        // 冇交易嗰日回全 0
        let emptyDay = DailyTotals.total(for: date(2026, 12, 10), transactions: txns, calendar: calendar)
        XCTAssertEqual(emptyDay.expenseMinor, 0)
        XCTAssertEqual(emptyDay.count, 0)
        XCTAssertEqual(emptyDay.date, calendar.startOfDay(for: date(2026, 12, 10)))
    }
}

// MARK: - 信用卡還款到期邏輯

extension FullFeatureLogicTests {

    private func cardRule(id: String = "test-card-\(UUID().uuidString)",
        name: String = "測試信用卡",
        statementDay: Int = 10, dueDay: Int = 21) -> CardRule {
        CardRule(id: id, name: name, statementDay: statementDay, dueDay: dueDay)
    }

    func testRepaymentDateClamping() {
        // 31 號遇上細月夾到月尾；閏年 2 月夾到 29；0 號夾到 1 號。
        XCTAssertEqual(CardRepaymentHelper.date(day: 31, inMonthOf: date(2026, 2, 15), calendar: calendar),
            calendar.startOfDay(for: date(2026, 2, 28)))
        XCTAssertEqual(CardRepaymentHelper.date(day: 31, inMonthOf: date(2024, 2, 15), calendar: calendar),
            calendar.startOfDay(for: date(2024, 2, 29)))
        XCTAssertEqual(CardRepaymentHelper.date(day: 31, inMonthOf: date(2026, 4, 15), calendar: calendar),
            calendar.startOfDay(for: date(2026, 4, 30)))
        XCTAssertEqual(CardRepaymentHelper.date(day: 0, inMonthOf: date(2026, 4, 15), calendar: calendar),
            calendar.startOfDay(for: date(2026, 4, 1)))
        XCTAssertEqual(CardRepaymentHelper.date(day: 21, inMonthOf: date(2026, 12, 1), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 21)))
    }

    func testRepaymentStatementDate() {
        let rule = cardRule(statementDay: 10)
        // 截數日之後 → 今個月截數日
        XCTAssertEqual(CardRepaymentHelper.statementDate(for: rule, reference: date(2026, 12, 20), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 10)))
        // 啱啱截數日 → 今日
        XCTAssertEqual(CardRepaymentHelper.statementDate(for: rule, reference: date(2026, 12, 10), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 10)))
        // 截數日之前 → 上個月截數日（跨年都得）
        XCTAssertEqual(CardRepaymentHelper.statementDate(for: rule, reference: date(2026, 12, 9), calendar: calendar),
            calendar.startOfDay(for: date(2026, 11, 10)))
        XCTAssertEqual(CardRepaymentHelper.statementDate(for: rule, reference: date(2027, 1, 5), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 10)))
    }

    func testRepaymentRelevantDueDateFutureAndToday() {
        let rule = cardRule(dueDay: 21)
        XCTAssertEqual(CardRepaymentHelper.relevantDueDate(for: rule, reference: date(2026, 12, 12), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 21)))
        XCTAssertEqual(CardRepaymentHelper.daysUntilDue(for: rule, reference: date(2026, 12, 12), calendar: calendar), 9)
        XCTAssertEqual(CardRepaymentHelper.relevantDueDate(for: rule, reference: date(2026, 12, 21), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 21)))
        XCTAssertEqual(CardRepaymentHelper.daysUntilDue(for: rule, reference: date(2026, 12, 21), calendar: calendar), 0)
    }

    func testRepaymentOverdueWithinFourteenDays() {
        let rule = cardRule(dueDay: 21)
        // 逾期 5 日未還 → 繼續顯示今期還款日，daysUntilDue 負數。
        XCTAssertEqual(CardRepaymentHelper.relevantDueDate(for: rule, reference: date(2026, 12, 26), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 21)))
        XCTAssertEqual(CardRepaymentHelper.daysUntilDue(for: rule, reference: date(2026, 12, 26), calendar: calendar), -5)
        // 逾期啱啱 14 日（下月 4 號）仍顯示舊還款日。
        XCTAssertEqual(CardRepaymentHelper.relevantDueDate(for: rule, reference: date(2027, 1, 4), calendar: calendar),
            calendar.startOfDay(for: date(2026, 12, 21)))
    }

    func testRepaymentOverdueBeyondFourteenDaysRollsToNextMonth() {
        let rule = cardRule(dueDay: 21)
        // 逾期 15 日 → 跳去下個月還款日（跨年）。
        XCTAssertEqual(CardRepaymentHelper.relevantDueDate(for: rule, reference: date(2027, 1, 5), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 21)))
        XCTAssertEqual(CardRepaymentHelper.daysUntilDue(for: rule, reference: date(2027, 1, 5), calendar: calendar), 16)
    }

    func testRepaymentPaidCycleRollsToNextMonth() {
        let rule = cardRule(dueDay: 21)
        let due = calendar.startOfDay(for: date(2026, 12, 21))
        XCTAssertFalse(CardRepaymentHelper.isPaid(rule: rule, dueDate: due, calendar: calendar))
        CardRepaymentHelper.markPaid(rule: rule, dueDate: due, calendar: calendar)
        XCTAssertTrue(CardRepaymentHelper.isPaid(rule: rule, dueDate: due, calendar: calendar))
        // 已還：就算喺逾期 14 日窗口內，都跳去下個月。
        XCTAssertEqual(CardRepaymentHelper.relevantDueDate(for: rule, reference: date(2026, 12, 26), calendar: calendar),
            calendar.startOfDay(for: date(2027, 1, 21)))
        // 唔同週期唔受影響。
        XCTAssertFalse(CardRepaymentHelper.isPaid(
                rule: rule, dueDate: calendar.startOfDay(for: date(2027, 1, 21)), calendar: calendar))
    }

    func testRepaymentPaidCycleKeyFormat() {
        // 用本地曆法正午構造日期，key 格式同 runner 時區無關。
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 21; components.hour = 12
        let due = Calendar.current.date(from: components) ?? Date()
        let rule = cardRule(id: "card-abc")
        XCTAssertEqual(CardRepaymentHelper.paidCycleKey(rule: rule, dueDate: due), "card-abc|2026-12-21")
    }

    func testRepaymentRemindDaysClampAndDefault() {
        let rule = cardRule()
        XCTAssertEqual(CardRepaymentHelper.defaultRemindDays, 3)
        XCTAssertEqual(CardRepaymentHelper.remindDays(for: rule), 3) // 未設定用預設
        CardRepaymentHelper.setRemindDays(7, for: rule)
        XCTAssertEqual(CardRepaymentHelper.remindDays(for: rule), 7)
        CardRepaymentHelper.setRemindDays(99, for: rule)
        XCTAssertEqual(CardRepaymentHelper.remindDays(for: rule), 14) // 上限 14
        CardRepaymentHelper.setRemindDays(-5, for: rule)
        XCTAssertEqual(CardRepaymentHelper.remindDays(for: rule), 0) // 下限 0
        // 逐張卡獨立
        let other = cardRule()
        XCTAssertEqual(CardRepaymentHelper.remindDays(for: other), 3)
    }

    func testRepaymentBalanceMinor() {
        // 截數 10 號、還款 21 號；12-12 參考：今期窗口 11-11 至 12-10（含）。
        let rule = cardRule(name: "測試信用卡", statementDay: 10, dueDay: 21)
        let trashed = txn(date(2026, 12, 5), amountMinor: 9900,
            accountName: "測試信用卡", fingerprint: "trashed")
        trashed.isTrashed = true
        let txns = [
            txn(date(2026, 11, 10), amountMinor: 1000, accountName: "測試信用卡", fingerprint: "prev-statement"),
            txn(date(2026, 11, 11), amountMinor: 2000, accountName: "測試信用卡", fingerprint: "window-start"),
            txn(date(2026, 12, 10), amountMinor: 4000, accountName: "測試信用卡", fingerprint: "statement-day"),
            txn(date(2026, 12, 11), amountMinor: 8000, accountName: "測試信用卡", fingerprint: "next-cycle"),
            txn(date(2026, 12, 5), amountMinor: 16000, accountName: "其他戶口", fingerprint: "other"),
            // Round10：入卡退款扣減結欠；由卡轉出（增值八達通）加結欠。
            txn(date(2026, 12, 5), amountMinor: 1000, direction: .income,
                accountName: "測試信用卡", fingerprint: "income"),
            txn(date(2026, 12, 5), amountMinor: 500, direction: .transfer,
                accountName: "測試信用卡", fingerprint: "transfer",
                destinationAccount: "八達通"),
            txn(date(2026, 12, 5), amountMinor: 128000, status: .pending,
                accountName: "測試信用卡", fingerprint: "pending"),
            trashed
        ]
        // 支出 2000+4000 − 退款 1000 + 轉出 500 = 5500。
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(rule: rule, transactions: txns, reference: date(2026, 12, 12), calendar: calendar),
            5500)
        XCTAssertEqual(
            CardRepaymentHelper.balanceMinor(rule: rule, transactions: [], reference: date(2026, 12, 12), calendar: calendar),
            0)
    }

    func testRepaymentBalanceCrossMonthStatement() {
        // 截數 25、還款 15：12-12 今期係 11-25 截數，窗口 10-26 至 11-25。
        let rule = cardRule(name: "跨月卡", statementDay: 25, dueDay: 15)
        let txns = [
            txn(date(2026, 11, 20), amountMinor: 5000, accountName: "跨月卡", fingerprint: "in"),
            txn(date(2026, 12, 1), amountMinor: 9000, accountName: "跨月卡", fingerprint: "next")
        ]
        XCTAssertEqual(CardRepaymentHelper.statementDateForDueDate(
            rule: rule, dueDate: date(2026, 12, 15), calendar: calendar),
            calendar.startOfDay(for: date(2026, 11, 25)))
        XCTAssertEqual(CardRepaymentHelper.balanceMinor(
            rule: rule, transactions: txns, reference: date(2026, 12, 12), calendar: calendar), 5000)
    }

    func testRepaymentDueItemsWindowOverdueAndPaid() {
        let soon = cardRule(id: "soon", name: "快到期卡", statementDay: 25, dueDay: 15)
        let overdue = cardRule(id: "overdue", name: "逾期卡", statementDay: 20, dueDay: 10)
        let future = cardRule(id: "future", name: "未到期卡", statementDay: 2, dueDay: 22)
        CardRepaymentHelper.setRemindDays(7, for: soon)
        CardRepaymentHelper.setRemindDays(7, for: overdue)
        CardRepaymentHelper.setRemindDays(3, for: future)
        let txns = [
            txn(date(2026, 11, 20), amountMinor: 5000, accountName: "快到期卡", fingerprint: "soon-tx"),
            txn(date(2026, 11, 15), amountMinor: 6000, accountName: "逾期卡", fingerprint: "overdue-tx"),
            txn(date(2026, 11, 20), amountMinor: 7000, accountName: "未到期卡", fingerprint: "future-tx")
        ]
        let items = CardRepaymentHelper.dueItems(
            rules: [soon, overdue, future], transactions: txns,
            reference: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(items.map(\.rule.id), ["overdue", "soon"])
        XCTAssertEqual(items.map(\.daysUntil), [-2, 3])
        CardRepaymentHelper.markPaid(rule: overdue, dueDate: date(2026, 12, 10), calendar: calendar)
        let afterPaid = CardRepaymentHelper.dueItems(
            rules: [soon, overdue], transactions: txns,
            reference: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(afterPaid.map(\.rule.id), ["soon"])
    }

    func testRepaymentNotificationPlanAdvanceCrossMonth() {
        // 還款 1 月 2 號、提前 7 日 → 12 月 26 朝早 9 點（跨月）。
        let rule = cardRule(id: "notify", name: "通知卡", statementDay: 15, dueDay: 2)
        CardRepaymentHelper.setRemindDays(7, for: rule)
        let plan = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: date(2026, 12, 12), calendar: calendar)
        let dueItems = plan.filter { !$0.isStatement }
        XCTAssertEqual(dueItems.count, 2) // 上期已逾期唔補排，排未來兩期
        XCTAssertEqual(calendar.component(.month, from: dueItems[0].fireDate), 12)
        XCTAssertEqual(calendar.component(.day, from: dueItems[0].fireDate), 26)
        XCTAssertEqual(calendar.component(.hour, from: dueItems[0].fireDate), 9)
        XCTAssertTrue(plan.contains { $0.isStatement })
        XCTAssertTrue(plan.allSatisfy { $0.fireDate > date(2026, 12, 12) })
    }

    func testRepaymentNotificationPlanSkipsPaidCycle() {
        let rule = cardRule(id: "notify-paid", name: "已還卡", statementDay: 25, dueDay: 15)
        CardRepaymentHelper.setRemindDays(7, for: rule)
        CardRepaymentHelper.markPaid(rule: rule, dueDate: date(2026, 12, 15), calendar: calendar)
        let plan = CardRepaymentHelper.notificationPlan(
            rule: rule, reference: date(2026, 12, 12), calendar: calendar)
        XCTAssertFalse(plan.contains { !$0.isStatement && calendar.component(.month, from: $0.dueDate) == 12 })
    }
}

// MARK: - 隱藏結餘遮罩同金額格式

extension FullFeatureLogicTests {

    func testMaskedBalanceTextWhenHidden() {
        FeatureStore.hideBalances = true
        XCTAssertEqual(FeatureStore.maskedBalanceText(12345), "****")
        XCTAssertEqual(FeatureStore.maskedBalanceText(0), "****")
        XCTAssertEqual(FeatureStore.maskedBalanceText(-12345), "****")
        XCTAssertEqual(FeatureStore.maskedBalanceText(999999999), "****")
    }

    func testMaskedBalanceTextWhenVisible() {
        FeatureStore.hideBalances = false
        FeatureStore.displayCurrency = "HKD"
        XCTAssertEqual(FeatureStore.maskedBalanceText(12345), "HKD 123.45")
        XCTAssertEqual(FeatureStore.maskedBalanceText(0), "HKD 0.00")
        XCTAssertEqual(FeatureStore.maskedBalanceText(-12345), "-HKD 123.45")
        // 顯示貨幣 JPY：冇小數位
        FeatureStore.displayCurrency = "JPY"
        XCTAssertEqual(FeatureStore.maskedBalanceText(120), "JPY 120")
        XCTAssertEqual(FeatureStore.maskedBalanceText(-120), "-JPY 120")
    }

    func testMaskedTextEmbeddedAmounts() {
        let splitInfo = "總額 HKD 1,000.00，你嗰份 HKD 500.00，朋友欠 HKD 500.00"
        FeatureStore.hideBalances = false
        XCTAssertEqual(FeatureStore.maskedText(splitInfo), splitInfo)
        FeatureStore.hideBalances = true
        XCTAssertEqual(FeatureStore.maskedText(splitInfo),
            "總額 ****，你嗰份 ****，朋友欠 ****")
        // 多種貨幣一齊遮；JPY 冇小數都遮到
        XCTAssertEqual(FeatureStore.maskedText("USD 19.99 同 JPY 1200 同 EUR 50.00"),
            "**** 同 **** 同 ****")
        // 冇貨幣標記嘅數字唔遮（例如筆數、日期）
        XCTAssertEqual(FeatureStore.maskedText("共 3 筆，2026年12月12日"), "共 3 筆，2026年12月12日")
        XCTAssertEqual(FeatureStore.maskedText(""), "")
    }

    func testAmountFormattingSigns() {
        XCTAssertEqual(LedgerTransaction.format(amountMinor: 12345, currencyCode: "HKD"), "HKD 123.45")
        XCTAssertEqual(LedgerTransaction.format(amountMinor: 120, currencyCode: "JPY"), "JPY 120")
        XCTAssertEqual(LedgerTransaction.format(amountMinor: 5, currencyCode: "USD"), "USD 0.05")

        let base = date(2026, 12, 12)
        XCTAssertEqual(txn(base, amountMinor: 12345, direction: .expense).formattedAmount, "-HKD 123.45")
        XCTAssertEqual(txn(base, amountMinor: 12345, direction: .income).formattedAmount, "+HKD 123.45")
        XCTAssertEqual(txn(base, amountMinor: 12345, direction: .transfer).formattedAmount, "HKD 123.45")
        XCTAssertEqual(txn(base, amountMinor: 120, currencyCode: "JPY").amountMajor, 120, accuracy: 0.0001)
        XCTAssertEqual(txn(base, amountMinor: 12345).amountMajor, 123.45, accuracy: 0.0001)
    }

    func testLedgerFormatDisplayAndHkd() {
        FeatureStore.displayCurrency = "HKD"
        XCTAssertEqual(LedgerFormat.display(12345), "HKD 123.45")
        XCTAssertEqual(LedgerFormat.display(-12345), "-HKD 123.45")
        XCTAssertEqual(LedgerFormat.display(0), "HKD 0.00")
        XCTAssertEqual(LedgerFormat.signedDisplay(-12345), "-HKD 123.45")
        XCTAssertEqual(LedgerFormat.hkd(12345), "$123.45")
        XCTAssertEqual(LedgerFormat.signedHKD(12345), "$123.45")
        XCTAssertEqual(LedgerFormat.signedHKD(-12345), "-$123.45")
    }

    func testHideBalancesTogglePersistence() {
        FeatureStore.hideBalances = true
        XCTAssertTrue(FeatureStore.hideBalances)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "hideBalances"))
        FeatureStore.hideBalances = false
        XCTAssertFalse(FeatureStore.hideBalances)
    }
}

// MARK: - 自訂分類圖示（可測部分）
//
// 注意：編輯器「打 emoji／文字攞第一個 grapheme」嘅 effectiveIcon 同
// CategoryIconView 嘅 customIcon 都係 private View 邏輯，冇公開 API，
// 呢度只測得到儲存層（customOverride / customCategories / emojiIcon）。
// 詳見交付報告嘅 API gap。

extension FullFeatureLogicTests {

    func testCustomCategoryOverrideLookup() {
        XCTAssertNil(FeatureStore.customOverride(for: .dining))
        FeatureStore.customCategories = [
            CustomCategory(name: "餐飲", icon: "🍜", colorHex: "#FF0000"),
            CustomCategory(name: "寵物", icon: "🐱", colorHex: "#748695")
        ]
        XCTAssertEqual(FeatureStore.customOverride(for: .dining)?.icon, "🍜")
        XCTAssertEqual(FeatureStore.customOverride(for: .dining)?.colorHex, "#FF0000")
        XCTAssertNil(FeatureStore.customOverride(for: .transport))
        // 自訂分類（非內置名）唔會誤中內置分類覆寫
        XCTAssertNil(FeatureStore.customOverride(for: .other))
    }

    func testCustomCategoryPersistenceRoundTrip() {
        let categories = [
            CustomCategory(name: "寵物", icon: "🐱", colorHex: "#748695"),
            CustomCategory(name: "旅行", icon: "✈️", colorHex: "#0099FF")
        ]
        FeatureStore.customCategories = categories
        XCTAssertEqual(FeatureStore.customCategories, categories)
        XCTAssertEqual(FeatureStore.customCategories.first?.id, "寵物")
        FeatureStore.customCategories = []
        XCTAssertTrue(FeatureStore.customCategories.isEmpty)
    }

    func testCustomCategoryCodableRoundTrip() throws {
        let original = CustomCategory(name: "健身", icon: "🏋️", colorHex: "#2ED573")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(CustomCategory.self, from: data)
        XCTAssertEqual(decoded, original)
    }

    func testBuiltInCategoryIconsPresentAndUnique() {
        let icons = ExpenseCategory.allCases.map { $0.systemImageName }
        XCTAssertTrue(icons.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(icons).count, icons.count, "內置分類 SF Symbol 唔應該重複")
        let rawValues = ExpenseCategory.allCases.map { $0.rawValue }
        XCTAssertEqual(Set(rawValues).count, rawValues.count)
    }
}

// MARK: - Foodpanda 等外賣商戶方向 + Apple Pay 跨來源合併
//
// Bug 1：Foodpanda 通知冇方向詞／淨係寫「轉賬」嗰陣，以前跌入
// 「方向唔肯定 → 轉賬」，外賣變轉賬。已知消費商戶方向唔肯定
// 要當支出（外賣固定餐飲），淨係強轉賬字眼先當轉賬。
// Bug 2：Apple Pay 點卡同銀行通知同一筆入兩次待確認。跨來源
// （sender 唔同／一邊錢包證據）30 分鐘內同金額、商戶相近或
// 一邊未知、支出對唔肯定轉賬都要合併；同一來源隔耐再買
// 同一商戶同一金額係真重複消費，唔合併。

extension FullFeatureLogicTests {

    func testFoodDeliveryMerchantsAmbiguousDirectionIsExpenseDining() {
        // 冇方向詞／淨係寫「轉賬」／方向打和：全部支出＋餐飲，唔係轉賬。
        let cases: [(String, Int, String)] = [
            ("Foodpanda HKD 128.00", 12800, "Foodpanda"),
            ("FOODPANDA*HK HKD 88.50", 8850, "Foodpanda"),
            ("food panda HKD 77.00", 7700, "Food Panda"),
            ("閣下戶口轉賬 HKD 120.00，商戶：Foodpanda", 12000, "Foodpanda"),
            ("Deliveroo HKD 99.00", 9900, "Deliveroo"),
            ("KeeTa HKD 66.00", 6600, "Keeta"),
            ("消費退款 Foodpanda HKD 100.00", 10000, "Foodpanda")
        ]
        for (message, expectedMinor, expectedMerchant) in cases {
            let parsed = assertParsed(message)
            XCTAssertEqual(parsed?.amountMinor, expectedMinor, message)
            XCTAssertEqual(parsed?.direction, .expense, message)
            XCTAssertEqual(parsed?.category, .dining, message)
            XCTAssertEqual(parsed?.merchant, expectedMerchant, message)
        }
    }

    func testKnownExpenseMerchantAmbiguousDirectionIsExpense() {
        // 外賣以外嘅已知消費商戶一樣：冇方向詞當支出，分類照商戶表。
        let supermarket = assertParsed("百佳 HKD 342.50")
        XCTAssertEqual(supermarket?.direction, .expense)
        XCTAssertEqual(supermarket?.category, .supermarket)

        let coffee = assertParsed("Starbucks HKD 42.00")
        XCTAssertEqual(coffee?.direction, .expense)
        XCTAssertEqual(coffee?.category, .dining)
    }

    func testFoodDeliveryStrongTransferWordingStaysTransfer() {
        // 強轉賬字眼贏已知商戶：轉賬成功／轉帳成功／轉入／還款／
        // 增值去戶口，先至當轉賬。
        let transfers = [
            "轉賬成功 HKD 120.00，商戶：Foodpanda",
            "轉帳成功 HKD 120.00 Foodpanda",
            "轉入 HKD 120.00 Foodpanda",
            "還款 HKD 120.00 Foodpanda",
            "增值至戶口 HKD 500.00 Foodpanda",
            "八達通增值 HKD 500.00"
        ]
        for message in transfers {
            XCTAssertEqual(assertParsed(message)?.direction, .transfer, message)
        }
        // 淨係寫「增值」、冇講增值去邊個戶口：已知商戶當支出。
        let topUpOnly = assertParsed("Foodpanda 增值 HKD 100.00")
        XCTAssertEqual(topUpOnly?.direction, .expense)
        XCTAssertEqual(topUpOnly?.category, .dining)
    }

    func testFoodDeliveryRefundStaysIncomeAndUnknownAmbiguousStaysTransfer() {
        // 方向肯定係退款：唔好俾已知商戶規則搶走，照舊收入。
        let refund = assertParsed("Foodpanda 退款 HKD 88.00")
        XCTAssertEqual(refund?.direction, .income)
        XCTAssertEqual(refund?.category, .dining)

        // 未知商戶＋冇方向詞：維持舊行為，轉賬＋待確認。
        let unknown = assertParsed("HKD 100.00")
        XCTAssertEqual(unknown?.direction, .transfer)
        XCTAssertEqual(unknown?.merchant, BankMessageParser.unknownMerchant)
        XCTAssertTrue(unknown?.needsReview ?? false)

        // 未知商戶「轉入」維持收入判斷（例如薪金轉入），唔變轉賬。
        let salaryIn = assertParsed("薪金轉入 HKD 20,000.00")
        XCTAssertEqual(salaryIn?.direction, .income)
    }

    @MainActor
    func testMergeWalletExpenseWithBankAmbiguousTransferWithinThirtyMinutes() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let base = date(2026, 12, 12)
        // Apple Pay 點卡先入：支出、已知商戶。
        let existing = txn(base, merchant: "Foodpanda", amountMinor: 12800,
            direction: .expense, category: .dining, status: .pending,
            fingerprint: "wallet-1", sender: "Apple Pay",
            rawMessage: "Apple Pay Foodpanda HKD 128.00")
        context.insert(existing)
        try context.save()
        // 銀行通知 25 分鐘後先到：方向唔肯定判咗轉賬、商戶寫法唔同。
        let candidate = txn(base.addingTimeInterval(25 * 60), merchant: "FOODPANDA*HK",
            amountMinor: 12800, direction: .transfer, status: .pending,
            fingerprint: "bank-1", sender: "HSBC",
            rawMessage: "轉賬 HKD 128.00 FOODPANDA*HK")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate),
            .duplicate)
        // 保留一筆：已知商戶＋支出方向唔變。
        XCTAssertEqual(existing.merchant, "Foodpanda")
        XCTAssertEqual(existing.direction, .expense)
        XCTAssertEqual(existing.category, .dining)
        XCTAssertTrue(existing.note.contains("已合併重複通知"))
    }

    @MainActor
    func testMergeBankAmbiguousTransferUpgradedByWalletExpense() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let base = date(2026, 12, 12)
        // 銀行通知先入：轉賬＋未知商戶＋待確認。
        let existing = txn(base, merchant: BankMessageParser.unknownMerchant,
            amountMinor: 12800, direction: .transfer, status: .pending,
            fingerprint: "bank-2", sender: "HSBC",
            rawMessage: "HKD 128.00")
        existing.needsReview = true
        context.insert(existing)
        try context.save()
        // 錢包點卡 20 分鐘後入：支出＋已知商戶，合併並升級保留嗰筆。
        let candidate = txn(base.addingTimeInterval(20 * 60), merchant: "Foodpanda",
            amountMinor: 12800, direction: .expense, category: .dining,
            status: .pending, fingerprint: "wallet-2", sender: "銀包",
            rawMessage: "銀包 Foodpanda HKD 128.00")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.merchant, "Foodpanda")
        XCTAssertEqual(existing.direction, .expense)
        XCTAssertEqual(existing.category, .dining)
        XCTAssertFalse(existing.needsReview)
    }

    @MainActor
    func testMergeCrossSourceUnknownMerchantWithinThirtyMinutes() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let base = date(2026, 12, 12)
        let existing = txn(base, merchant: BankMessageParser.unknownMerchant,
            amountMinor: 5000, direction: .expense, status: .pending,
            fingerprint: "bank-3", sender: "HSBC", rawMessage: "消費 HKD 50.00")
        context.insert(existing)
        try context.save()
        // 跨來源、一邊未知商戶、29 分鐘內：合併，商戶升級做已知嗰個。
        let candidate = txn(base.addingTimeInterval(29 * 60), merchant: "百佳",
            amountMinor: 5000, direction: .expense, category: .supermarket,
            status: .pending, fingerprint: "wallet-3", sender: "Wallet",
            rawMessage: "Wallet 百佳 HKD 50.00")
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(context: context, candidate: candidate),
            .duplicate)
        XCTAssertEqual(existing.merchant, "百佳")
        XCTAssertEqual(existing.category, .supermarket)
    }

    @MainActor
    func testMergeDoesNotMergeRepeatPurchaseSameSource() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let base = date(2026, 12, 12)
        let existing = txn(base, merchant: "Foodpanda", amountMinor: 12800,
            direction: .expense, category: .dining, status: .pending,
            fingerprint: "bank-4", sender: "HSBC", cardLast4: "1234",
            rawMessage: "Foodpanda HKD 128.00")
        context.insert(existing)
        try context.save()
        // 同一 sender、同一卡、同一商戶同一金額，20 分鐘後再買：
        // 係真重複消費，唔可以俾 30 分鐘跨來源路徑食咗。
        let repeatPurchase = txn(base.addingTimeInterval(20 * 60), merchant: "Foodpanda",
            amountMinor: 12800, direction: .expense, category: .dining,
            status: .pending, fingerprint: "bank-5", sender: "HSBC",
            cardLast4: "1234", rawMessage: "Foodpanda HKD 128.00")
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context, candidate: repeatPurchase))
    }

    @MainActor
    func testMergeCrossSourceRejectsDissimilarLateStrongTransferAndIncome() throws {
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let base = date(2026, 12, 12)
        let existing = txn(base, merchant: "Foodpanda", amountMinor: 12800,
            direction: .expense, category: .dining, status: .pending,
            fingerprint: "wallet-6", sender: "Apple Pay",
            rawMessage: "Apple Pay Foodpanda HKD 128.00")
        context.insert(existing)
        try context.save()

        // 跨來源但商戶唔相近、兩邊都已知：唔合併。
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context,
            candidate: txn(base.addingTimeInterval(15 * 60), merchant: "惠康",
                amountMinor: 12800, direction: .expense, status: .pending,
                fingerprint: "bank-6", sender: "HSBC",
                rawMessage: "惠康 HKD 128.00")))
        // 跨來源商戶相近但超過 30 分鐘：唔合併。
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context,
            candidate: txn(base.addingTimeInterval(31 * 60), merchant: "FOODPANDA*HK",
                amountMinor: 12800, direction: .transfer, status: .pending,
                fingerprint: "bank-7", sender: "HSBC",
                rawMessage: "轉賬 HKD 128.00 FOODPANDA*HK")))
        // 有強轉賬字眼嘅真轉賬：唔可以同支出合併。
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context,
            candidate: txn(base.addingTimeInterval(15 * 60), merchant: "Foodpanda",
                amountMinor: 12800, direction: .transfer, status: .pending,
                fingerprint: "bank-8", sender: "HSBC",
                rawMessage: "轉賬成功 HKD 128.00 Foodpanda")))
        // 收入（退款）對支出：唔合併。
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context,
            candidate: txn(base.addingTimeInterval(15 * 60), merchant: "Foodpanda",
                amountMinor: 12800, direction: .income, status: .pending,
                fingerprint: "bank-9", sender: "HSBC",
                rawMessage: "Foodpanda 退款 HKD 128.00")))
    }
}

// MARK: - 八達通增值（Apple Pay Mox）三通知去重
//
// 真實個案（id 已遮）：八達通增值 HK$100，經 Apple Pay 用 Mox 俾錢，
// 同一時間收到三個通知——Mox「OCL*OCTOPUS 消費 HKD100」、
// Wallet「Mox Octopus HK$100」、八達通 app「增值 +HK$100 新餘額」。
// 以前結果係一筆已確認轉賬 + 一筆多餘待確認支出 Octopus -100。
// 修正：OCL*OCTOPUS／Octopus 增值一律信用卡 → 八達通轉賬，
// 「消費」字眼唔可以變支出；三個通知任何次序到達都合併成一筆。

extension FullFeatureLogicTests {

    // 三個通知嘅原文（卡尾號／餘額係合成遮罩值）。
    private var octopusMoxMessage: String {
        "Mox\nOCL*OCTOPUS 消費 HKD 100.00\n信用卡 •••• 1234"
    }

    private var octopusWalletMessage: String {
        "Wallet\nOctopus\nHK$100.00\nMox •••• 1234"
    }

    private var octopusAppMessage: String {
        "八達通\n增值 +HK$100.00\n新餘額 HKD 250.50"
    }

    func testOctopusTopUpNotificationsParseAsTransfer() {
        for message in [octopusMoxMessage, octopusWalletMessage, octopusAppMessage] {
            let parsed = assertParsed(message)
            XCTAssertEqual(parsed?.amountMinor, 10000, message)
            XCTAssertEqual(parsed?.currencyCode, "HKD", message)
            XCTAssertEqual(parsed?.direction, .transfer, message)
            XCTAssertEqual(parsed?.merchant, "八達通", message)
            XCTAssertEqual(parsed?.category, .transport, message)
            XCTAssertEqual(parsed?.accountName, "信用卡", message)
            XCTAssertEqual(parsed?.destinationAccount, "八達通", message)
        }
        // Mox／Wallet 兩邊方向肯定，唔使待確認；八達通 app 寫住
        // 「增值」維持舊行為標待確認（合併嗰陣會俾肯定嗰邊清走）。
        XCTAssertFalse(assertParsed(octopusMoxMessage)?.needsReview ?? true)
        XCTAssertFalse(assertParsed(octopusWalletMessage)?.needsReview ?? true)
    }

    func testOctopusTopUpDescriptorVariantsAndFareStaysExpense() {
        // OCL 描述符號／空格／大小楷變化都係增值轉賬。
        for message in [
            "OCL * OCTOPUS 消費 HKD 100.00",
            "ocl*octopus 簽賬 HKD 50.00",
            "商戶：OCL*OCTOPUS 消費 HKD 100.00",
            "Mox Octopus 消費 HKD 100.00"
        ] {
            let parsed = assertParsed(message)
            XCTAssertEqual(parsed?.direction, .transfer, message)
            XCTAssertEqual(parsed?.destinationAccount, "八達通", message)
        }
        // 用八達通俾錢唔係增值：照舊支出，目的地唔填。
        for message in [
            "八達通扣賬 HK$12.50",
            "八達通於港鐵站扣賬 HK$12.50",
            "閣下以八達通於麥當勞付款 HKD 68.00"
        ] {
            let parsed = assertParsed(message)
            XCTAssertEqual(parsed?.direction, .expense, message)
            XCTAssertEqual(parsed?.destinationAccount, "", message)
        }
        // 捷徑金額欄位路徑嘅判斷（商戶 + app／卡證據）：
        // Wallet 商戶 Octopus、卡 Mox → 增值；八達通 app 車費 → 唔係。
        XCTAssertTrue(BankMessageParser.isOctopusTopUp(
            merchant: "Octopus", message: "Wallet Mox •••• 1234"))
        XCTAssertTrue(BankMessageParser.isOctopusTopUp(
            merchant: "OCL*OCTOPUS", message: "消費"))
        XCTAssertFalse(BankMessageParser.isOctopusTopUp(
            merchant: "八達通", message: "Octopus 八達通 •••• 1234"))
        XCTAssertFalse(BankMessageParser.isOctopusTopUp(
            merchant: "麥當勞", message: "八達通付款"))
    }

    /// 按匯入路徑嘅形狀，由 parse 結果砌一筆紀錄（sender／原文／狀態）。
    private func octopusTopUpRecord(
        _ message: String,
        sender: String,
        createdAt: Date,
        status: TransactionStatus,
        fingerprintSuffix: String = ""
    ) -> LedgerTransaction {
        let parsed = assertParsed(message)
        let parsedAccount = parsed?.accountName ?? ""
        return txn(
            createdAt,
            merchant: parsed?.merchant ?? "八達通",
            amountMinor: parsed?.amountMinor ?? 10000,
            direction: parsed?.direction ?? .transfer,
            category: parsed?.category ?? .transport,
            status: status,
            accountName: parsedAccount.isEmpty ? "信用卡" : parsedAccount,
            fingerprint: "octopus-\(sender)\(fingerprintSuffix)",
            sender: sender,
            rawMessage: message,
            destinationAccount: parsed?.destinationAccount ?? ""
        )
    }

    @MainActor
    func testOctopusTopUpThreeNotificationsMergeToOneInAnyOrder() throws {
        let base = date(2026, 12, 12)
        // 三個來源固定時間（相差 1 分鐘），到達次序逐個排列試晒。
        let sources: [(message: String, sender: String, offset: TimeInterval)] = [
            (octopusWalletMessage, "Wallet", 0),
            (octopusMoxMessage, "Mox", 60),
            (octopusAppMessage, "八達通", 120)
        ]
        let orders = [
            [0, 1, 2], [0, 2, 1], [1, 0, 2],
            [1, 2, 0], [2, 0, 1], [2, 1, 0]
        ]
        for order in orders {
            let (container, context) = try inMemoryContext()
            defer { _ = container }
            var kept: LedgerTransaction? = nil
            for (position, sourceIndex) in order.enumerated() {
                let source = sources[sourceIndex]
                // 八達通 app 嗰筆可能俾自動確認規則確認咗，其餘待確認。
                let status: TransactionStatus = source.sender == "八達通" ? .confirmed : .pending
                let record = octopusTopUpRecord(
                    source.message,
                    sender: source.sender,
                    createdAt: base.addingTimeInterval(source.offset),
                    status: status)
                if position == 0 {
                    context.insert(record)
                    try context.save()
                    kept = record
                } else {
                    XCTAssertEqual(
                        TransactionImporter.mergeDuplicateIfNeeded(
                            context: context, candidate: record),
                        .duplicate,
                        "次序 \(order) 第 \(position) 筆應該合併")
                }
            }
            let all = try context.fetch(FetchDescriptor<LedgerTransaction>())
            XCTAssertEqual(all.count, 1, "次序 \(order) 應該剩一筆")
            XCTAssertEqual(kept?.direction, .transfer, "次序 \(order)")
            XCTAssertEqual(kept?.merchant, "八達通", "次序 \(order)")
            XCTAssertEqual(kept?.accountName, "信用卡", "次序 \(order)")
            XCTAssertEqual(kept?.destinationAccount, "八達通", "次序 \(order)")
            XCTAssertEqual(kept?.amountMinor, 10000, "次序 \(order)")
            XCTAssertTrue(kept?.note.contains("已合併重複通知") ?? false, "次序 \(order)")
        }
    }

    @MainActor
    func testOctopusTopUpMergeKeepsTransferOverLegacyExpense() throws {
        let base = date(2026, 12, 12)

        // 舊紀錄先入：Mox「消費」誤判支出 Octopus -100（待確認），
        // 之後八達通 app 增值轉賬到達 → 合併，保留嗰筆改返轉賬。
        let (containerA, contextA) = try inMemoryContext()
        defer { _ = containerA }
        let legacyExpense = txn(
            base, merchant: "Octopus", amountMinor: 10000,
            direction: .expense, category: .transport, status: .pending,
            accountName: "八達通", fingerprint: "legacy-expense",
            sender: "Mox", rawMessage: octopusMoxMessage)
        contextA.insert(legacyExpense)
        try contextA.save()
        let appTransfer = octopusTopUpRecord(
            octopusAppMessage, sender: "八達通",
            createdAt: base.addingTimeInterval(60), status: .confirmed)
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: contextA, candidate: appTransfer),
            .duplicate)
        XCTAssertEqual(legacyExpense.direction, .transfer)
        XCTAssertEqual(legacyExpense.merchant, "八達通")
        XCTAssertEqual(legacyExpense.accountName, "信用卡")
        XCTAssertEqual(legacyExpense.destinationAccount, "八達通")

        // 轉賬先入（已確認），舊式支出通知後到 → 合併，方向唔俾搶走。
        let (containerB, contextB) = try inMemoryContext()
        defer { _ = containerB }
        let confirmedTransfer = octopusTopUpRecord(
            octopusAppMessage, sender: "八達通",
            createdAt: base, status: .confirmed)
        contextB.insert(confirmedTransfer)
        try contextB.save()
        let lateExpense = txn(
            base.addingTimeInterval(60), merchant: "Octopus", amountMinor: 10000,
            direction: .expense, category: .transport, status: .pending,
            accountName: "八達通", fingerprint: "late-expense",
            sender: "Mox", rawMessage: octopusMoxMessage)
        XCTAssertEqual(
            TransactionImporter.mergeDuplicateIfNeeded(
                context: contextB, candidate: lateExpense),
            .duplicate)
        XCTAssertEqual(confirmedTransfer.direction, .transfer)
        XCTAssertEqual(confirmedTransfer.status, .confirmed)
        XCTAssertEqual(confirmedTransfer.destinationAccount, "八達通")
    }

    @MainActor
    func testOctopusTopUpMergeRejectsRepeatLateAndUnrelated() throws {
        let base = date(2026, 12, 12)
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        let existing = octopusTopUpRecord(
            octopusMoxMessage, sender: "Mox", createdAt: base, status: .pending)
        context.insert(existing)
        try context.save()

        // 同一 sender 20 分鐘後再增值同一金額：真第二次增值，唔合併。
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context,
            candidate: octopusTopUpRecord(
                octopusMoxMessage, sender: "Mox",
                createdAt: base.addingTimeInterval(20 * 60), status: .pending,
                fingerprintSuffix: "-repeat")))
        // 跨來源但超過 30 分鐘：唔合併。
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context,
            candidate: octopusTopUpRecord(
                octopusAppMessage, sender: "八達通",
                createdAt: base.addingTimeInterval(31 * 60), status: .pending)))
    }

    @MainActor
    func testOctopusTopUpDoesNotMergeUnrelatedExpense() throws {
        let base = date(2026, 12, 12)
        let (container, context) = try inMemoryContext()
        defer { _ = container }
        // 同金額 Foodpanda 支出（Apple Pay）唔可以俾八達通增值食咗。
        let foodpanda = txn(
            base, merchant: "Foodpanda", amountMinor: 10000,
            direction: .expense, category: .dining, status: .pending,
            fingerprint: "foodpanda-100", sender: "Apple Pay",
            rawMessage: "Apple Pay Foodpanda HKD 100.00")
        context.insert(foodpanda)
        try context.save()
        XCTAssertNil(TransactionImporter.mergeDuplicateIfNeeded(
            context: context,
            candidate: octopusTopUpRecord(
                octopusMoxMessage, sender: "Mox",
                createdAt: base.addingTimeInterval(60), status: .pending)))
        XCTAssertEqual(foodpanda.direction, .expense)
        XCTAssertEqual(foodpanda.merchant, "Foodpanda")
    }
}
