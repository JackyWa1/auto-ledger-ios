import XCTest
@testable import AutoLedgerHK

/// Round 7：擷取 Intent 模擬（合成香港場景，唔含真實個人資料）。
///
/// 覆蓋：ImportBankMessageIntent／RecordTransactionIntent 兩條路徑嘅
/// Wallet Title／Subtitle／Body 排列組合、捷徑 HK$1 測試交易、
/// 自動確認／信任商戶、待確認隊列排序。
/// 匯入器本身寫 SharedModelContainer（真 store），單元測試唔直接呼叫；
/// 改為測佢拆出嚟嘅純邏輯：parseDetailed 忽略分類、shortcutMerchant
/// 商戶 fallback、parseShortcutDate、ImportOutcome dialog、
/// captureNotificationText、PendingQueue、CaptureChecklistLogic。
///
/// Round 7 修咗嘅 bug（測試有對應回歸）：
/// (1) hard ignore（OTP／推廣／失敗／釣魚／結餘）唔再俾金額欄位
///     fallback 救返入帳；只有 noAmount 先 fallback。
/// (2) Title=銀包／Wallet／HSBC 唔再變商戶名；Subtitle 商戶會用返；
///     明確商戶欄位嘅數字名（759／7-11）照收。
/// (3) 自動確認 dialog／通知標題講明已入帳，唔再講待確認；
///     「未知商戶」唔可以做信任商戶。
/// (4) 待確認隊列 FIFO（最舊行先），預覽頭 2 筆唔俾新交易擠走舊嘅。
/// (5) 捷徑日期冇時區 ISO／dd/MM/yyyy 解析到，唔再跌用而家時間。
/// (6) HK$1 測試交易唔當捷徑擷取，核對頁提示同實際一致。
final class Round7CaptureIntentTests: XCTestCase {

    private var savedTrusted: [String]?
    private var savedThreshold: Double = 0
    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        savedTrusted = UserDefaults.standard.stringArray(forKey: "trustedMerchants")
        savedThreshold = UserDefaults.standard.double(forKey: "autoConfirmThresholdHKD")
        savedLanguage = UserDefaults.standard.string(forKey: "appLanguage")
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 0
        FeatureStore.appLanguage = "zh-Hant"
    }

    override func tearDown() {
        if let savedTrusted = savedTrusted {
            FeatureStore.trustedMerchants = savedTrusted
        } else {
            UserDefaults.standard.removeObject(forKey: "trustedMerchants")
        }
        FeatureStore.autoConfirmThresholdHKD = savedThreshold
        if let savedLanguage = savedLanguage {
            FeatureStore.appLanguage = savedLanguage
        } else {
            UserDefaults.standard.removeObject(forKey: "appLanguage")
        }
        super.tearDown()
    }

    private func parsed(_ message: String) -> ParsedTransaction? {
        guard case .transaction(let parsed) = BankMessageParser.parse(message) else {
            return nil
        }
        return parsed
    }

    private func txn(
        _ createdAt: Date,
        merchant: String = "麥當勞",
        status: TransactionStatus = .pending,
        fingerprint: String = UUID().uuidString,
        source: TransactionSource = .shortcut,
        direction: TransactionDirection = .expense,
        trashed: Bool = false
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: 6800,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: .dining,
            fingerprint: fingerprint,
            source: source,
            status: status,
            accountName: "信用卡"
        )
        transaction.isTrashed = trashed
        return transaction
    }

    // MARK: - Wallet Title／Subtitle／Body 組合

    func testR7WalletTitleSubtitleBodyPermutations() {
        // 標準錢包通知：Title=銀包、Subtitle=商戶、Body=金額＋卡。
        let standard = parsed("銀包\n麥當勞\nHK$68.00\nMox •••• 1234")
        XCTAssertEqual(standard?.merchant, "麥當勞")
        XCTAssertEqual(standard?.direction, .expense)
        XCTAssertEqual(standard?.amountMinor, 6800)
        XCTAssertEqual(standard?.cardLast4, "1234")

        // Subtitle=金額、Body=商戶：已知商戶 fallback 搵得返。
        let swapped = parsed("Wallet\nHK$68.00\n麥當勞")
        XCTAssertEqual(swapped?.merchant, "麥當勞")
        XCTAssertEqual(swapped?.direction, .expense)

        // Title=商戶、Subtitle=銀包、Body=金額。
        let merchantTitle = parsed("麥當勞\n銀包\nHK$68.00")
        XCTAssertEqual(merchantTitle?.merchant, "麥當勞")
        XCTAssertEqual(merchantTitle?.direction, .expense)

        // Title=金額、Subtitle=商戶、Body=銀包。
        let amountTitle = parsed("HK$68.00\n麥當勞\n銀包")
        XCTAssertEqual(amountTitle?.merchant, "麥當勞")
        XCTAssertEqual(amountTitle?.direction, .expense)

        // 未知商戶標準三行：第二行商戶名照抽到，方向支出。
        let unknownStandard = parsed("銀包\n阿婆麵家\nHK$45.00\nHSBC •••• 4321")
        XCTAssertEqual(unknownStandard?.merchant, "阿婆麵家")
        XCTAssertEqual(unknownStandard?.direction, .expense)

        // 八達通增值錢包通知：轉賬，唔係支出。
        let topUp = parsed("Wallet\nOctopus\nHK$100.00\nMox •••• 1234")
        XCTAssertEqual(topUp?.direction, .transfer)
        XCTAssertEqual(topUp?.merchant, "八達通")
        XCTAssertEqual(topUp?.destinationAccount, "八達通")
    }

    func testShortcutMerchantSkipsNoticeFieldsInAllPositions() {
        let statusFields = [
            "退款 HK$38.00 已退回你的戶口", "退款申請 HK$100 已受理", "已退回 HKD 38 至你的戶口",
            "退款 HK$38.00 已完成", "可用餘額 HK$1,889.00", "已收到退款 HK$38.00",
            "付款成功 HK$38.00", "HK$38.00 付款成功", "已付款 HK$38.00",
            "信用卡付款通知", "信用卡交易通知", "扣款成功", "已讀取卡", "交易通知",
            "付款成功", "退款已到賬", "信用卡 •••• 1234", "Visa •••• 1234",
            "Card ending 1234", "卡號末四位 1234", "Refund HKD 38 credited",
            "Payment successful HKD 38.00", "Available balance HK$1,889.00",
            "Credit card transaction", "Debit card payment", "ＲＥＦＵＮＤ ＨＫＤ ３８ credited",
            "退\u{200B}款申請 HK$100 已受理", "支付成功 CNY 38", "退款已到账 CNY 38"
        ]
        for raw in statusFields {
            let merchant = TransactionImporter.shortcutMerchant(
                merchant: raw, name: raw, title: raw, subtitle: "小米食堂", app: "銀包")
            XCTAssertEqual(merchant, "小米食堂", raw)
            let unknown = TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "Wallet", subtitle: raw, app: "Wallet")
            XCTAssertEqual(unknown, BankMessageParser.unknownMerchant, raw)
        }
    }

    func testShortcutMerchantPreservesGenuineNumericAndMixedNames() {
        for name in ["759", "7-11", "元氣壽司", "HK$68 麥當勞", "$12 Shop", "A-1 Bakery",
                     "香港01", "iPhone 17 Store", "Moxie", "Wallette", "Visa Pizza",
                     "八方雲集", "居酒屋 1234", "退款便利店", "信用卡優惠中心", "交易廣場"] {
            XCTAssertEqual(TransactionImporter.shortcutMerchant(
                merchant: name, name: "第二候選", title: "付款成功", subtitle: nil, app: "Wallet"), name)
        }
        XCTAssertEqual(TransactionImporter.shortcutMerchant(
            merchant: nil, name: "7-11", title: "已付款 HK$7.00", subtitle: nil, app: nil), "7-11")
        XCTAssertEqual(TransactionImporter.shortcutMerchant(
            merchant: "小米食堂", name: nil, title: "帳戶通知", subtitle: "可用餘額 HK$450", app: nil),
            "小米食堂")
    }

    func testR7ShortcutMerchantFallback() {
        // Title=銀包、Body 未知商戶＋金額（兩行）：以前商戶變「銀包」。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "銀包", subtitle: nil, app: "Wallet"),
            BankMessageParser.unknownMerchant)
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "Wallet", subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
        // 銀行 App 標題唔係商戶。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "HSBC", subtitle: nil, app: "HSBC"),
            BankMessageParser.unknownMerchant)
        // Subtitle 係商戶：以前完全唔用，而家用返。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "銀包", subtitle: "阿婆麵家", app: "Wallet"),
            "阿婆麵家")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: nil, subtitle: "阿婆麵家", app: nil),
            "阿婆麵家")
        // Title 係真商戶照用；Subtitle 金額樣唔搶。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: "阿婆麵家", subtitle: "HK$45.00", app: nil),
            "阿婆麵家")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: nil, subtitle: "HK$45.00", app: nil),
            BankMessageParser.unknownMerchant)
        // 明確商戶／名稱欄位優先，數字商戶名照收。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "759", name: nil, title: "銀包", subtitle: nil, app: "Wallet"),
            "759")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: "7-11", title: "Wallet", subtitle: nil, app: nil),
            "7-11")
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: "麥當勞", name: "其他", title: "銀包", subtitle: "阿婆麵家", app: nil),
            "麥當勞")
        // 全部空：未知商戶（入待確認標請核對）。
        XCTAssertEqual(
            TransactionImporter.shortcutMerchant(
                merchant: nil, name: nil, title: nil, subtitle: nil, app: nil),
            BankMessageParser.unknownMerchant)
    }

    // MARK: - Hard ignore 唔俾金額欄位 fallback

    func testR7HardIgnoreBlocksAmountFallback() {
        let hardCases: [(message: String, kind: BankMessageIgnoreKind)] = [
            ("HSBC：驗證碼 123456，請勿向任何人透露", .otp),
            ("驗證碼 654321，你正在付款 HKD 500.00，請確認", .otp),
            ("Mox 禮遇：用 Mox Card 簽賬滿 HKD 500 送 HKD 50，優惠期至月底，條款及細則適用，數量有限", .promo),
            ("自動轉賬失敗：中電 HKD 456.78 未能扣賬", .failedOrDue),
            ("信用卡應繳 HKD 3,200.00，最低還款額 HKD 320.00", .failedOrDue),
            ("閣下戶口已被凍結，請點擊連結登入驗證 HKD 100.00", .phishing),
            ("HSBC：閣下戶口結餘 HKD 12,345.00", .balanceOnly),
            ("", .empty)
        ]
        for hardCase in hardCases {
            let detailed = BankMessageParser.parseDetailed(hardCase.message)
            guard case .ignored = detailed.result else {
                XCTFail("應該忽略：\(hardCase.message)")
                continue
            }
            XCTAssertEqual(detailed.ignoreKind, hardCase.kind, hardCase.message)
            XCTAssertTrue(
                detailed.ignoreKind?.blocksAmountFallback ?? false,
                "金額欄位唔可以救返：\(hardCase.message)")
        }

        // 內文淨係商戶名、冇金額：唯一俾金額欄位 fallback 嘅情況。
        let noAmount = BankMessageParser.parseDetailed("銀包\n阿婆麵家")
        guard case .ignored = noAmount.result else {
            return XCTFail("冇金額應該 ignored 等 fallback")
        }
        XCTAssertEqual(noAmount.ignoreKind, .noAmount)
        XCTAssertFalse(noAmount.ignoreKind?.blocksAmountFallback ?? true)

        // 真交易：ignoreKind nil。
        let real = BankMessageParser.parseDetailed("銀包\n麥當勞\nHK$68.00")
        XCTAssertNil(real.ignoreKind)
    }

    // MARK: - 自動確認／信任商戶

    func testR7AutoConfirmAndTrusted() {
        // 信任商戶：大小寫／空格唔敏感，大額都自動確認。
        FeatureStore.trustedMerchants = [" 港鐵 ", "MTR"]
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "港鐵", amountMinor: 999900, currencyCode: "HKD"))
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "mtr", amountMinor: 999900, currencyCode: "HKD"))
        // alias 唔中信任名（精確比對，Round 6 已定設計）。
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "MTR Corporation", amountMinor: 999900, currencyCode: "HKD"))

        // 「未知商戶」唔可以做信任商戶。
        FeatureStore.trustedMerchants = [BankMessageParser.unknownMerchant]
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: BankMessageParser.unknownMerchant,
            amountMinor: 100, currencyCode: "HKD"))

        // 門檻邊界：等於門檻自動確認，過一仙唔會；0 = 關閉。
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 50
        XCTAssertTrue(FeatureStore.shouldAutoConfirm(
            merchant: "阿婆麵家", amountMinor: 5000, currencyCode: "HKD"))
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "阿婆麵家", amountMinor: 5001, currencyCode: "HKD"))
        FeatureStore.autoConfirmThresholdHKD = 0
        XCTAssertFalse(FeatureStore.shouldAutoConfirm(
            merchant: "阿婆麵家", amountMinor: 100, currencyCode: "HKD"))
    }

    func testShortcutUsesReviewFlagFromSavedRow() {
        let row = txn(Date(timeIntervalSince1970: 1_797_000_000))
        row.needsReview = true
        let result = ImportOutcome.saved(row, summary: "Demo")
        XCTAssertEqual(result, .inserted(summary: "Demo", needsReview: true, autoConfirmed: false))
        XCTAssertTrue(result.shortcutDialogText.contains("請核對"))
        row.needsReview = false
        XCTAssertEqual(ImportOutcome.saved(row, summary: "Demo"),
                       .inserted(summary: "Demo", needsReview: false, autoConfirmed: false))
        row.status = .confirmed
        XCTAssertEqual(ImportOutcome.saved(row, summary: "Demo"),
                       .inserted(summary: "Demo", needsReview: false, autoConfirmed: true))
    }

    func testR7AutoConfirmedDialogAndNotification() {
        let summary = "支出 HKD 68.00・麥當勞（餐飲）"
        let auto = ImportOutcome.inserted(
            summary: summary, needsReview: false, autoConfirmed: true)
        XCTAssertTrue(auto.dialogText.contains("已自動確認入帳"), auto.dialogText)
        XCTAssertFalse(auto.dialogText.contains("待確認"), auto.dialogText)

        let pending = ImportOutcome.inserted(
            summary: summary, needsReview: true, autoConfirmed: false)
        XCTAssertTrue(pending.dialogText.contains("已加入待確認（請核對）"), pending.dialogText)

        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let confirmed = txn(base, status: .confirmed)
        let confirmedText = NotificationHelper.captureNotificationText(transaction: confirmed)
        XCTAssertTrue(confirmedText.title.contains("已自動確認入帳"), confirmedText.title)
        XCTAssertFalse(confirmedText.title.contains("請確認"), confirmedText.title)

        let pendingTxn = txn(base, status: .pending)
        let pendingText = NotificationHelper.captureNotificationText(transaction: pendingTxn)
        XCTAssertTrue(pendingText.title.contains("待確認"), pendingText.title)

        let transferConfirmed = txn(base, status: .confirmed, direction: .transfer)
        XCTAssertTrue(
            NotificationHelper.captureNotificationText(transaction: transferConfirmed)
                .title.contains("轉賬已入帳"))
        let transferPending = txn(base, status: .pending, direction: .transfer)
        XCTAssertTrue(
            NotificationHelper.captureNotificationText(transaction: transferPending)
                .title.contains("請確認"))
    }

    // MARK: - 待確認隊列排序

    func testR7PendingQueueFIFOOrdering() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        let oldest = txn(base, merchant: "舊", fingerprint: "r7-old")
        let middle = txn(base.addingTimeInterval(3600), merchant: "中", fingerprint: "r7-mid")
        let newest = txn(base.addingTimeInterval(7200), merchant: "新", fingerprint: "r7-new")
        // 補登舊日期：入嚟最遲但日期最舊，FIFO 排頭位，唔沉底。
        let backdated = txn(
            base.addingTimeInterval(-86400), merchant: "補登", fingerprint: "r7-back")
        let confirmed = txn(
            base.addingTimeInterval(-90000), merchant: "已確認",
            status: .confirmed, fingerprint: "r7-confirmed")
        let trashed = txn(
            base.addingTimeInterval(-95000), merchant: "垃圾桶",
            fingerprint: "r7-trashed", trashed: true)

        // 模擬 @Query 倒序輸入（最新行先）。
        let ordered = PendingQueue.ordered(
            [newest, middle, oldest, backdated, confirmed, trashed])
        XCTAssertEqual(
            ordered.map { $0.fingerprint },
            ["r7-back", "r7-old", "r7-mid", "r7-new"])
        // 主頁預覽頭 2 筆係最舊兩筆，唔俾新交易擠走。
        XCTAssertEqual(
            Array(ordered.prefix(2)).map { $0.fingerprint },
            ["r7-back", "r7-old"])

        // 同一時間：fingerprint deterministic 排序。
        let tieB = txn(base, merchant: "B", fingerprint: "r7-tie-b")
        let tieA = txn(base, merchant: "A", fingerprint: "r7-tie-a")
        XCTAssertEqual(
            PendingQueue.ordered([tieB, tieA]).map { $0.fingerprint },
            ["r7-tie-a", "r7-tie-b"])
        XCTAssertTrue(PendingQueue.ordered([]).isEmpty)
    }

    // MARK: - 捷徑測試交易

    func testR7ChecklistTestTransactionNotShortcutCapture() {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        // 同 CaptureChecklistView.insertTestTransaction 一樣嘅形狀。
        let test = LedgerTransaction(
            createdAt: base,
            amountMinor: 100,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "測試交易",
            category: .misc,
            fingerprint: "checklist-test-" + UUID().uuidString,
            needsReview: true,
            source: .manual,
            status: .pending,
            accountName: "現金"
        )
        XCTAssertTrue(CaptureChecklistLogic.isChecklistTest(test))
        XCTAssertEqual(test.status, .pending)
        XCTAssertFalse(CaptureChecklistLogic.hasShortcutCapture([test]))

        // 就算來源誤標捷徑，測試指紋都唔計擷取成功。
        let mislabelled = txn(
            base, merchant: "測試交易",
            fingerprint: "checklist-test-abc", source: .shortcut)
        XCTAssertFalse(CaptureChecklistLogic.hasShortcutCapture([mislabelled]))

        // 真捷徑交易先剔到；垃圾桶入面嘅唔計。
        let real = txn(base, fingerprint: "r7-real", source: .shortcut)
        XCTAssertTrue(CaptureChecklistLogic.hasShortcutCapture([test, real]))
        let trashedReal = txn(
            base, fingerprint: "r7-real-trashed", source: .shortcut, trashed: true)
        XCTAssertFalse(CaptureChecklistLogic.hasShortcutCapture([trashedReal]))
        let manual = txn(base, fingerprint: "r7-manual", source: .manual)
        XCTAssertFalse(CaptureChecklistLogic.hasShortcutCapture([manual]))
    }

    // MARK: - 捷徑日期

    func testR7ShortcutDateFormats() {
        let calendar = Calendar.current
        func components(_ date: Date?) -> DateComponents? {
            guard let date = date else { return nil }
            return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        }
        // 冇時區 ISO（捷徑日期轉文字常見）。
        let iso = components(TransactionImporter.parseShortcutDate("2026-12-13T01:46:00"))
        XCTAssertEqual(iso?.year, 2026)
        XCTAssertEqual(iso?.month, 12)
        XCTAssertEqual(iso?.day, 13)
        XCTAssertEqual(iso?.hour, 1)
        XCTAssertEqual(iso?.minute, 46)
        // 香港 dd/MM/yyyy。
        let hk = components(TransactionImporter.parseShortcutDate("13/12/2026 01:46"))
        XCTAssertEqual(hk?.day, 13)
        XCTAssertEqual(hk?.month, 12)
        XCTAssertEqual(hk?.hour, 1)
        // 原有格式照得；垃圾輸入回 nil（呼叫方用而家時間）。
        XCTAssertNotNil(TransactionImporter.parseShortcutDate("2026-12-13 01:46"))
        XCTAssertNotNil(TransactionImporter.parseShortcutDate("2026-12-13"))
        XCTAssertNil(TransactionImporter.parseShortcutDate("唔係日期"))
        XCTAssertNil(TransactionImporter.parseShortcutDate(nil))
    }

    // MARK: - ImportBankMessageIntent 路徑模擬（parser 層）

    func testR7BankMessageIntentSimulations() {
        // 銀行訊息正常入帳形狀。
        let bank = parsed("HSBC：閣下信用卡於麥當勞簽賬 HKD 68.00，結餘 HKD 12,345.00")
        XCTAssertEqual(bank?.amountMinor, 6800)
        XCTAssertEqual(bank?.direction, .expense)

        // 空訊息／OTP／推廣：ignored，唔入帳。
        for message in ["", "   ", "驗證碼 123456", "禮遇優惠期：簽賬滿 HKD 500 送 HKD 50，條款及細則適用，數量有限"] {
            guard case .ignored = BankMessageParser.parse(message) else {
                XCTFail("應該忽略：\(message)")
                continue
            }
        }
    }
}
