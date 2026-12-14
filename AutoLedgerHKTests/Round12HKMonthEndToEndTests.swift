import XCTest
@testable import AutoLedgerHK

/// Round12 端到端：模擬一個完整香港月份（2026 年 11 月，連 10 月基線
/// 同 12 月 1 號跨月待確認），由銀行／付款訊息開始行完整條鏈：
/// BankMessageParser 解析 → 待確認隊列（PendingQueue FIFO）→ 用戶確認
/// （鏡像 ContentView.confirmTransaction：狀態、學習、回贈）→ 統計
/// （LedgerStats／DailyTotals／MerchantRankingCalculator）→ 戶口結餘
/// （AccountBalanceCalculator）→ 預算（BudgetCalculator）→ 本機 AI 回答
/// （LocalAIAnswer，固定 now = 11 月 30 號）逐項對數。
///
/// TransactionImporter 本身寫 SharedModelContainer 真 store，單元測試唔
/// 直接呼叫（同 Round7 註解一致）；下面 harness 逐行鏡像 importMessage
/// 嘅判斷次序（去重指紋、八達通增值、商戶學習、自動確認、戶口推斷），
/// 解析同所有下游計算都係用真 code，唔係複製一份嚟自己對自己。
///
/// 期望值全部人手／獨立計算：外幣用後備匯率（USD 7.8、CNY 1.08），
/// Netflix USD 19.99 → HKD 155.92、Amazon USD 49.99 → HKD 389.92、
/// 拼多多 CNY 66.80 → HKD 72.14。全部合成訊息，唔含真實個人資料。
final class Round12HKMonthEndToEndTests: XCTestCase {

    // MARK: - Fixture

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        cal.firstWeekday = 2 // 星期一
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      hour: Int = 12, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "openingBalances",
        "learnedMerchantMap", "trustedMerchants", "autoConfirmThresholdHKD",
        "monthlyBudgetHKD", "exchangeRates", "customCategories",
        "recurringRules", "currentLedger", "cardRules", "cardAccountMap",
        "dateFormat", "showTransactionTime"
    ]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        FeatureStore.appLanguage = "zh-Hant"
        FeatureStore.hideBalances = false
        FeatureStore.displayCurrency = "HKD"
        FeatureStore.learnedMap = [:]
        FeatureStore.trustedMerchants = []
        FeatureStore.autoConfirmThresholdHKD = 0
        FeatureStore.customCategories = []
        FeatureStore.recurringRules = []
        FeatureStore.cardRules = []
        FeatureStore.cardAccountMap = [:]
        FeatureStore.exchangeRates = FeatureStore.fallbackExchangeRates
        FeatureStore.currentLedger = "個人"
        FeatureStore.dateFormat = "default"
        FeatureStore.showTransactionTime = true
        UserDefaults.standard.removeObject(forKey: "monthlyBudgetHKD")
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

    // MARK: - Harness（鏡像 TransactionImporter.importMessage + confirmTransaction）

    private enum HarnessOutcome {
        case inserted(LedgerTransaction)
        case duplicate
        case ignored
    }

    /// 一條訊息入帳：解析 → 指紋去重 → 八達通增值修正 → 商戶學習 →
    /// 自動確認判斷 → 入待確認（或自動確認）。次序同 Models.swift 一致。
    @discardableResult
    private func importMessage(
        _ message: String,
        sender: String?,
        at createdAt: Date,
        into transactions: inout [LedgerTransaction]
    ) -> HarnessOutcome {
        guard case .transaction(let parsed) = BankMessageParser.parse(message) else {
            return .ignored
        }
        if transactions.contains(where: { $0.fingerprint == parsed.fingerprint }) {
            return .duplicate
        }
        var finalCategory = parsed.category
        var finalDirection = parsed.direction
        var finalMerchant = parsed.merchant
        var destinationAccount = parsed.destinationAccount
        var finalAccount = parsed.accountName.isEmpty
            ? BankMessageParser.inferAccountName(sender: sender, message: message)
            : parsed.accountName
        if BankMessageParser.isOctopusTopUp(
            merchant: finalMerchant,
            message: (sender ?? "") + " " + message) {
            finalDirection = .transfer
            if finalMerchant == BankMessageParser.unknownMerchant
                || finalMerchant.lowercased().contains("octopus")
                || finalMerchant.contains("八達通") {
                finalMerchant = "八達通"
            }
            finalAccount = BankMessageParser.transferAccounts(
                merchant: finalMerchant,
                message: (sender ?? "") + " " + message)?.source ?? "信用卡"
            destinationAccount = "八達通"
            finalCategory = .transport
        }
        var customName = ""
        if let learned = FeatureStore.learned(for: finalMerchant) {
            if let learnedCategory = ExpenseCategory(rawValue: learned.categoryRaw) {
                finalCategory = learnedCategory
            } else {
                customName = learned.categoryRaw
            }
            if destinationAccount.isEmpty {
                finalAccount = learned.accountName
            }
        }
        let autoConfirm = FeatureStore.shouldAutoConfirm(
            merchant: finalMerchant,
            amountMinor: parsed.amountMinor,
            currencyCode: parsed.currencyCode
        )
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: parsed.amountMinor,
            currencyCode: parsed.currencyCode,
            direction: finalDirection,
            merchant: finalMerchant,
            category: finalCategory,
            cardLast4: parsed.cardLast4,
            sender: sender,
            rawMessage: message,
            fingerprint: parsed.fingerprint,
            needsReview: parsed.needsReview && !autoConfirm,
            source: .shortcut,
            status: autoConfirm ? .confirmed : .pending,
            accountName: finalAccount
        )
        transaction.ledgerName = FeatureStore.currentLedger
        transaction.customCategoryName = customName
        transaction.destinationAccount = destinationAccount
        transactions.append(transaction)
        return .inserted(transaction)
    }

    /// 鏡像 ContentView.confirmTransaction（唔含通知同 toast）。
    private func confirm(_ transaction: LedgerTransaction) {
        transaction.status = .confirmed
        transaction.needsReview = false
        let learnedCategory = transaction.customCategoryName.isEmpty
            ? transaction.categoryRaw : transaction.customCategoryName
        FeatureStore.learn(
            merchant: transaction.merchant,
            categoryRaw: learnedCategory,
            accountName: transaction.accountName)
        transaction.cashbackMinor = CashbackHelper.cashbackMinor(for: transaction)
    }

    // MARK: - 全月腳本

    private enum Disposition {
        case confirm          // 月內確認入帳
        case leavePending     // 月尾仍然待確認
        case trashAfterConfirm // 確認後移去垃圾桶
    }

    private struct Entry {
        var month: Int
        var day: Int
        var hour: Int = 12
        var minute: Int = 0
        var sender: String?
        var message: String
        var amountMinor: Int
        var currencyCode: String = "HKD"
        var direction: TransactionDirection
        var merchant: String
        var category: ExpenseCategory
        var accountName: String
        var destinationAccount: String = ""
        var disposition: Disposition = .confirm
    }

    /// 10 月基線 2 筆 + 11 月 32 筆確認 + 11 月尾待確認／垃圾桶各 1 筆
    /// + 12 月 1 號待確認 1 筆。訊息格式全部沿用已驗證嘅香港格式。
    private var monthScript: [Entry] {
        [
            // 10 月基線（上個月比較用）：支出共 HKD 250.00
            Entry(month: 10, day: 10, sender: "HSBC信用卡",
                  message: "HSBC：閣下信用卡（尾號4321）於惠康簽賬 HKD 200.00",
                  amountMinor: 20000, direction: .expense, merchant: "惠康",
                  category: .supermarket, accountName: "信用卡"),
            Entry(month: 10, day: 20, sender: "銀包",
                  message: "銀包\n麥當勞\nHK$50.00\nMox •••• 1234",
                  amountMinor: 5000, direction: .expense, merchant: "麥當勞",
                  category: .dining, accountName: "信用卡"),
            // 11 月 1 號：出糧 + 交租（轉賬去外部，唔入支出）
            Entry(month: 11, day: 1, hour: 9, sender: "HSBC",
                  message: "僱主：ABC有限公司\n薪金入賬 HKD 30,000.00",
                  amountMinor: 3000000, direction: .income, merchant: "ABC有限公司",
                  category: .salary, accountName: "銀行"),
            Entry(month: 11, day: 1, hour: 10, sender: "HSBC",
                  message: "轉賬成功 HKD 8,500.00，收款人：陳大文，備註：租金",
                  amountMinor: 850000, direction: .transfer, merchant: "陳大文",
                  category: .home, accountName: "銀行"),
            Entry(month: 11, day: 2, hour: 8, sender: "八達通",
                  message: "八達通於港鐵站扣賬 HK$12.50，餘額 HK$87.50",
                  amountMinor: 1250, direction: .expense, merchant: "港鐵站",
                  category: .transport, accountName: "八達通"),
            Entry(month: 11, day: 2, hour: 13, sender: "HSBC信用卡",
                  message: "HSBC：閣下信用卡（尾號4321）於星巴克簽賬 HKD 58.00，可用額度 HKD 20,000.00",
                  amountMinor: 5800, direction: .expense, merchant: "星巴克",
                  category: .dining, accountName: "信用卡"),
            Entry(month: 11, day: 3, sender: "中銀信用卡",
                  message: "中銀香港：信用卡尾號9876於惠康消費港幣213.60元，結餘港幣8,888.00元",
                  amountMinor: 21360, direction: .expense, merchant: "惠康",
                  category: .supermarket, accountName: "信用卡"),
            Entry(month: 11, day: 4, sender: "AlipayHK",
                  message: "AlipayHK\n付款成功\n商戶：百佳\n金額：HK$156.30\n支付寶餘額 HK$500.00",
                  amountMinor: 15630, direction: .expense, merchant: "百佳",
                  category: .supermarket, accountName: "AlipayHK"),
            Entry(month: 11, day: 5, sender: "PayMe",
                  message: "PayMe\n你已向大快活付款 HK$52.00",
                  amountMinor: 5200, direction: .expense, merchant: "大快活",
                  category: .dining, accountName: "PayMe"),
            Entry(month: 11, day: 6, sender: "微信支付",
                  message: "微信支付\n支付成功\n商戶全稱：星巴克\n支付金額 HK$38.00",
                  amountMinor: 3800, direction: .expense, merchant: "星巴克",
                  category: .dining, accountName: "WeChat Pay"),
            // 八達通增值：信用卡 → 八達通轉賬，唔係支出
            Entry(month: 11, day: 7, sender: "八達通",
                  message: "八達通自動增值 HKD 250.00，已由信用卡扣賬",
                  amountMinor: 25000, direction: .transfer, merchant: "八達通",
                  category: .transport, accountName: "信用卡",
                  destinationAccount: "八達通"),
            Entry(month: 11, day: 8, sender: "HSBC",
                  message: "自動轉賬繳費：中電 HKD 456.78 已扣賬",
                  amountMinor: 45678, direction: .expense, merchant: "中電",
                  category: .home, accountName: "銀行"),
            Entry(month: 11, day: 9, sender: "HSBC",
                  message: "港燈電費繳費成功 HKD 320.10",
                  amountMinor: 32010, direction: .expense, merchant: "港燈",
                  category: .home, accountName: "銀行"),
            Entry(month: 11, day: 10, sender: "銀包",
                  message: "Wallet\nNETFLIX.COM\nUSD 19.99\nMox •••• 9876",
                  amountMinor: 1999, currencyCode: "USD", direction: .expense,
                  merchant: "NETFLIX.COM", category: .subscription,
                  accountName: "信用卡"),
            Entry(month: 11, day: 11, sender: "HSBC信用卡",
                  message: "HKTVmall付款成功 HKD 299.00，結餘 HKD 1,000.00",
                  amountMinor: 29900, direction: .expense, merchant: "HKTVmall",
                  category: .shopping, accountName: "信用卡"),
            // 部分退款：收入方向入信用卡，唔扣支出總額
            Entry(month: 11, day: 12, sender: "HSBC信用卡",
                  message: "HKTVmall退回 HKD 150.00 至閣下戶口",
                  amountMinor: 15000, direction: .income, merchant: "HKTVmall",
                  category: .shopping, accountName: "信用卡"),
            Entry(month: 11, day: 13, sender: "Mox",
                  message: "Foodpanda HKD 128.00",
                  amountMinor: 12800, direction: .expense, merchant: "Foodpanda",
                  category: .dining, accountName: "信用卡"),
            Entry(month: 11, day: 14, sender: "八達通",
                  message: "八達通於7-Eleven扣賬 HK$23.50，餘額 HK$76.50",
                  amountMinor: 2350, direction: .expense, merchant: "7-Eleven",
                  category: .convenience, accountName: "八達通"),
            Entry(month: 11, day: 15, sender: "微信支付",
                  message: "微信支付\n支付成功\n商戶：拼多多\n支付金額 人民幣 66.80",
                  amountMinor: 6680, currencyCode: "CNY", direction: .expense,
                  merchant: "拼多多", category: .shopping,
                  accountName: "WeChat Pay"),
            Entry(month: 11, day: 16, sender: "HSBC信用卡",
                  message: "Your card ending 4321 was charged USD 49.99 at AMAZON.COM",
                  amountMinor: 4999, currencyCode: "USD", direction: .expense,
                  merchant: "AMAZON", category: .shopping,
                  accountName: "信用卡"),
            Entry(month: 11, day: 17, hour: 8, sender: "八達通",
                  message: "八達通於港鐵站扣賬 HK$12.50，餘額 HK$75.00",
                  amountMinor: 1250, direction: .expense, merchant: "港鐵站",
                  category: .transport, accountName: "八達通"),
            Entry(month: 11, day: 18, sender: "銀包",
                  message: "銀包\n麥當勞\nHK$68.00\nMox •••• 1234",
                  amountMinor: 6800, direction: .expense, merchant: "麥當勞",
                  category: .dining, accountName: "信用卡"),
            Entry(month: 11, day: 19, sender: "恒生信用卡",
                  message: "Hang Seng: Your txn of HKD186.40 at PARKNSHOP on 19/11/2026 by card ending 1234 was approved.",
                  amountMinor: 18640, direction: .expense, merchant: "PARKNSHOP",
                  category: .supermarket, accountName: "信用卡"),
            // 轉數快收款：入嗰陣租金未確認，唔受商戶學習影響，分類其他
            Entry(month: 11, day: 20, sender: "HSBC",
                  message: "轉數快收款 HKD 500.00，付款人：陳大文",
                  amountMinor: 50000, direction: .income, merchant: "陳大文",
                  category: .other, accountName: "銀行"),
            // 信用卡還款：銀行 → 信用卡轉賬，欠款減少、唔入支出
            Entry(month: 11, day: 21, sender: "HSBC",
                  message: "HSBC信用卡還款 HKD 2,000.00 已扣賬",
                  amountMinor: 200000, direction: .transfer, merchant: "未知商戶",
                  category: .other, accountName: "銀行",
                  destinationAccount: "信用卡"),
            // 支付寶增值：銀行 → AlipayHK 轉賬
            Entry(month: 11, day: 22, sender: "支付寶",
                  message: "支付寶增值 HKD 500.00，已由銀行戶口扣賬",
                  amountMinor: 50000, direction: .transfer, merchant: "未知商戶",
                  category: .other, accountName: "銀行",
                  destinationAccount: "AlipayHK"),
            Entry(month: 11, day: 23, sender: "渣打信用卡",
                  message: "Standard Chartered: Card ending 2468 was charged HKD 320.00 at WATSONS. Available balance HKD 9,000.00",
                  amountMinor: 32000, direction: .expense, merchant: "WATSONS",
                  category: .shopping, accountName: "信用卡"),
            Entry(month: 11, day: 24, sender: "Mox",
                  message: "Uber 行程付款成功 HKD 86.50",
                  amountMinor: 8650, direction: .expense, merchant: "Uber",
                  category: .transport, accountName: "信用卡"),
            Entry(month: 11, day: 25, sender: "HSBC",
                  message: "管理費付款成功 HKD 1,850.00，商戶：物業管理公司",
                  amountMinor: 185000, direction: .expense, merchant: "物業管理公司",
                  category: .home, accountName: "銀行"),
            Entry(month: 11, day: 26, sender: "HSBC",
                  message: "繳費成功 HKD 298.00，商戶：香港寬頻",
                  amountMinor: 29800, direction: .expense, merchant: "香港寬頻",
                  category: .home, accountName: "銀行"),
            Entry(month: 11, day: 27, sender: "Mox",
                  message: "轉賬 HKD 96.00，商戶：Keeta",
                  amountMinor: 9600, direction: .expense, merchant: "Keeta",
                  category: .dining, accountName: "信用卡"),
            Entry(month: 11, day: 28, sender: "HSBC信用卡",
                  message: "UNIQLO HK 簽賬 HKD 299.00",
                  amountMinor: 29900, direction: .expense, merchant: "Uniqlo",
                  category: .shopping, accountName: "信用卡"),
            Entry(month: 11, day: 29, sender: "AEON信用卡",
                  message: "AEON信用卡：於AEON簽賬 HKD 210.50",
                  amountMinor: 21050, direction: .expense, merchant: "AEON",
                  category: .supermarket, accountName: "信用卡"),
            Entry(month: 11, day: 30, hour: 12, minute: 30, sender: "Mox",
                  message: "Mox\n你喺譚仔雲南米線消費咗 HKD 62.00",
                  amountMinor: 6200, direction: .expense, merchant: "譚仔雲南米線",
                  category: .dining, accountName: "信用卡"),
            // 月尾未確認：唔入統計／結餘／預算
            Entry(month: 11, day: 30, hour: 13, sender: "八達通",
                  message: "Circle K 付款 HK$18.00",
                  amountMinor: 1800, direction: .expense, merchant: "Circle K",
                  category: .convenience, accountName: "八達通",
                  disposition: .leavePending),
            // 確認後先發現入錯，移去垃圾桶：唔入任何總數
            Entry(month: 11, day: 30, hour: 14, sender: nil,
                  message: "於翠華茶餐廳付款 HKD 58.00",
                  amountMinor: 5800, direction: .expense, merchant: "翠華茶餐廳",
                  category: .dining, accountName: "現金",
                  disposition: .trashAfterConfirm),
            // 跨月待確認：12 月先確認，唔可以污染 11 月統計
            Entry(month: 12, day: 1, hour: 9, sender: "中銀信用卡",
                  message: "中銀香港：信用卡尾號9876於惠康消費港幣999.00元",
                  amountMinor: 99900, direction: .expense, merchant: "惠康",
                  category: .supermarket, accountName: "信用卡",
                  disposition: .leavePending)
        ]
    }

    private let ignoredMessages = [
        "保險推廣：首年保費 HKD 1,200，迎新禮遇價值高達 HKD 500，立即登記，條款及細則適用",
        "驗證碼：123456，金額 HKD 500.00，切勿向任何人透露",
        "自動轉賬失敗：中電 HKD 456.78 未能扣賬，請確保戶口有足夠結餘",
        "信用卡結單：最低還款額 HKD 500.00，到期日2026-12-01",
        "電子結單已發出：結餘 HKD 5,000.00"
    ]

    // MARK: - 主測試：全月端到端

    func testFullHKMonthMessagesToStatsAccountsBudgetAndAI() {
        FeatureStore.openingBalances = [
            "銀行": 2000000, "八達通": 10000, "信用卡": 0, "現金": 50000,
            "AlipayHK": 20000, "PayMe": 10000, "WeChat Pay": 20000
        ]
        UserDefaults.standard.set(6000.0, forKey: "monthlyBudgetHKD")
        FeatureStore.recurringRules = [RecurringRule(merchant: "Netflix", amountMinor: 7800)]

        var transactions: [LedgerTransaction] = []
        var dispositions: [String: Disposition] = [:] // fingerprint -> disposition
        for entry in monthScript {
            let outcome = importMessage(
                entry.message, sender: entry.sender,
                at: date(2026, entry.month, entry.day, hour: entry.hour, minute: entry.minute),
                into: &transactions)
            guard case .inserted(let transaction) = outcome else {
                XCTFail("預期成功入待確認：\(entry.message)")
                continue
            }
            dispositions[transaction.fingerprint] = entry.disposition
            XCTAssertEqual(transaction.amountMinor, entry.amountMinor, entry.message)
            XCTAssertEqual(transaction.currencyCode, entry.currencyCode, entry.message)
            XCTAssertEqual(transaction.direction, entry.direction, entry.message)
            XCTAssertEqual(transaction.merchant, entry.merchant, entry.message)
            XCTAssertEqual(transaction.category, entry.category, entry.message)
            XCTAssertEqual(transaction.accountName, entry.accountName, entry.message)
            XCTAssertEqual(transaction.destinationAccount, entry.destinationAccount, entry.message)
            XCTAssertEqual(transaction.status, .pending, entry.message)
            XCTAssertEqual(transaction.ledgerName, "個人", entry.message)
        }
        XCTAssertEqual(transactions.count, 37)

        // 月內垃圾訊息：推廣／OTP／失敗／最低還款／純結餘，一律唔入帳。
        for message in ignoredMessages {
            guard case .ignored = importMessage(
                message, sender: "HSBC", at: date(2026, 11, 15),
                into: &transactions) else {
                XCTFail("預期被忽略：\(message)")
                continue
            }
        }
        XCTAssertEqual(transactions.count, 37)

        // 同一條薪金訊息重複觸發：指紋去重，唔重複入帳。
        guard case .duplicate = importMessage(
            "僱主：ABC有限公司\n薪金入賬 HKD 30,000.00", sender: "HSBC",
            at: date(2026, 11, 2), into: &transactions) else {
            XCTFail("重複訊息預期 duplicate")
            return
        }
        XCTAssertEqual(transactions.count, 37)

        // 未確認之前：隊列 FIFO（最舊行先）、統計／預算／結餘全部未郁。
        let queue = PendingQueue.ordered(transactions)
        XCTAssertEqual(queue.count, 37)
        XCTAssertEqual(queue.first?.merchant, "惠康")       // 10 月 10 號
        XCTAssertEqual(queue.last?.amountMinor, 99900)      // 12 月 1 號
        let november = LedgerFormat.month(byAdding: 0, to: date(2026, 11, 15))
        XCTAssertTrue(LedgerStats.confirmed(transactions, in: november).isEmpty)
        let budgetBefore = BudgetCalculator.calculate(
            transactions: transactions, referenceDate: date(2026, 11, 30),
            calendar: calendar)
        XCTAssertEqual(budgetBefore.monthSpentMinor, 0)
        XCTAssertEqual(
            AccountBalanceCalculator.netAssets(transactions: transactions),
            2110000) // 期初總和
        let pendingAnswer = LocalAIAnswer.answer(
            question: "有幾多筆待確認？", transactions: transactions,
            now: date(2026, 11, 30, hour: 20))
        XCTAssertTrue(pendingAnswer.contains("37 筆待確認"), "實際：\(pendingAnswer)")

        // 用戶逐筆確認（FIFO），月尾兩筆留待確認、一筆確認後入垃圾桶。
        for transaction in PendingQueue.ordered(transactions) {
            switch dispositions[transaction.fingerprint] ?? .confirm {
            case .confirm:
                confirm(transaction)
            case .leavePending:
                break
            case .trashAfterConfirm:
                confirm(transaction)
                transaction.moveToTrash()
            }
        }
        let remainingQueue = PendingQueue.ordered(transactions)
        XCTAssertEqual(remainingQueue.map { $0.merchant }, ["Circle K", "惠康"])

        // MARK: 統計（11 月）
        let novemberConfirmed = LedgerStats.confirmed(transactions, in: november)
        XCTAssertEqual(novemberConfirmed.count, 32)
        let expense = LedgerStats.total(novemberConfirmed, direction: .expense)
        let income = LedgerStats.total(novemberConfirmed, direction: .income)
        let transfer = LedgerStats.total(novemberConfirmed, direction: .transfer)
        XCTAssertEqual(expense, 586466)   // HKD 5,864.66（25 筆支出）
        XCTAssertEqual(income, 3065000)   // 薪金 30,000 + 退款 150 + 轉數快 500
        XCTAssertEqual(transfer, 1125000) // 租金 8,500 + 增值 250 + 還款 2,000 + 支付寶增值 500

        let categoryTotals = LedgerStats.categoryTotals(
            novemberConfirmed, direction: .expense)
        XCTAssertEqual(
            categoryTotals.map { "\($0.category.rawValue)=\($0.total)" },
            ["家居水電=292488", "購物=138006", "超市=76680", "餐飲=50200",
             "訂閱=15592", "交通=11150", "便利店=2350"])
        XCTAssertEqual(categoryTotals.reduce(0) { $0 + $1.total }, expense)

        // 10 月基線唔入 11 月，12 月待確認唔入 11 月。
        let october = LedgerFormat.month(byAdding: -1, to: date(2026, 11, 15))
        XCTAssertEqual(
            LedgerStats.total(
                LedgerStats.confirmed(transactions, in: october),
                direction: .expense),
            25000)
        let december = LedgerFormat.month(byAdding: 1, to: date(2026, 11, 15))
        XCTAssertTrue(LedgerStats.confirmed(transactions, in: december).isEmpty)

        // 每日總數：11 月逐日加總要同月總數對得上。
        let novemberDaily = DailyTotals.totals(
            for: novemberConfirmed, calendar: calendar)
        XCTAssertEqual(novemberDaily.reduce(0) { $0 + $1.expenseMinor }, expense)
        XCTAssertEqual(novemberDaily.reduce(0) { $0 + $1.incomeMinor }, income)
        XCTAssertEqual(novemberDaily.reduce(0) { $0 + $1.transferMinor }, transfer)
        let novemberFirst = DailyTotals.total(
            for: date(2026, 11, 1), transactions: transactions, calendar: calendar)
        XCTAssertEqual(novemberFirst.incomeMinor, 3000000)
        XCTAssertEqual(novemberFirst.transferMinor, 850000)
        XCTAssertEqual(novemberFirst.expenseMinor, 0)
        XCTAssertEqual(novemberFirst.netMinor, 3000000) // 轉賬唔入淨額
        let novemberLast = DailyTotals.total(
            for: date(2026, 11, 30), transactions: transactions, calendar: calendar)
        XCTAssertEqual(novemberLast.expenseMinor, 6200) // 待確認同垃圾桶唔計
        XCTAssertEqual(novemberLast.count, 1)

        // 商戶排行：同商戶跨渠道合併（星巴克信用卡＋微信、港鐵兩筆）。
        let ranking = MerchantRankingCalculator.ranking(
            transactions: novemberConfirmed, direction: .expense, limit: 30)
        XCTAssertEqual(ranking.first?.merchant, "物業管理公司")
        XCTAssertEqual(ranking.first?.totalMinor, 185000)
        XCTAssertEqual(ranking.dropFirst().first?.merchant, "中電")
        XCTAssertEqual(ranking.dropFirst().first?.totalMinor, 45678)
        XCTAssertEqual(ranking.dropFirst(2).first?.merchant, "AMAZON")
        XCTAssertEqual(ranking.dropFirst(2).first?.totalMinor, 38992)
        let starbucks = ranking.first { $0.merchant == "星巴克" }
        XCTAssertEqual(starbucks?.totalMinor, 9600)
        XCTAssertEqual(starbucks?.count, 2)
        let mtr = ranking.first { $0.merchant == "港鐵站" }
        XCTAssertEqual(mtr?.totalMinor, 2500)
        XCTAssertEqual(mtr?.count, 2)

        // MARK: 戶口結餘（期初 + 10 月 + 11 月已確認；待確認／垃圾桶唔郁）
        let balances = AccountBalanceCalculator.balanceMap(transactions: transactions)
        XCTAssertEqual(balances["銀行"], 3657512)
        XCTAssertEqual(balances["八達通"], 30150)
        XCTAssertEqual(balances["信用卡"], -92284) // 欠款 HKD 922.84
        XCTAssertEqual(balances["現金"], 50000)
        XCTAssertEqual(balances["AlipayHK"], 54370)
        XCTAssertEqual(balances["PayMe"], 4800)
        XCTAssertEqual(balances["WeChat Pay"], 8986)
        let netAssets = AccountBalanceCalculator.netAssets(transactions: transactions)
        XCTAssertEqual(netAssets, 3713534)
        // 不變式：淨資產 = 期初 + 全部收入 − 全部支出 − 轉出外部（租金）。
        XCTAssertEqual(
            netAssets,
            2110000 + income - (expense + 25000) - 850000)

        // MARK: 預算（11 月 30 號星期一，預算 HKD 6,000）
        let budget = BudgetCalculator.calculate(
            transactions: transactions, referenceDate: date(2026, 11, 30),
            calendar: calendar)
        XCTAssertEqual(budget.monthlyBudgetMinor, 600000)
        // round5 逐日攤分：嗰週 11/30–12/6 = 1 日÷30 + 6 日÷31。
        XCTAssertEqual(budget.weeklyBudgetMinor, 136129)
        XCTAssertEqual(budget.monthSpentMinor, 586466)
        XCTAssertEqual(budget.weekSpentMinor, 6200)     // 今週由今日（星期一）起
        XCTAssertEqual(budget.todaySpentMinor, 6200)
        XCTAssertEqual(budget.remainingMinor, 13534)
        XCTAssertEqual(budget.daysInMonth, 30)
        XCTAssertEqual(budget.remainingDaysIncludingToday, 1)
        XCTAssertEqual(budget.dailyBudgetMinor, 13534)
        XCTAssertFalse(budget.isOverBudget)
        XCTAssertEqual(
            BudgetCalculator.progressFraction(
                spentMinor: budget.monthSpentMinor,
                budgetMinor: budget.monthlyBudgetMinor),
            586466.0 / 600000.0, accuracy: 0.0001)

        // MARK: 本機 AI 回答（now = 11 月 30 號晚）
        let now = date(2026, 11, 30, hour: 20)
        func answer(_ question: String) -> String {
            LocalAIAnswer.answer(question: question, transactions: transactions, now: now)
        }
        XCTAssertTrue(answer("今個月使咗幾多？")
            .contains("今個月支出 HKD 5,864.66，收入 HKD 30,650.00"),
            "實際：\(answer("今個月使咗幾多？"))")
        XCTAssertTrue(answer("上個月使咗幾多？")
            .contains("上個月支出 HKD 250.00，收入 HKD 0.00"),
            "實際：\(answer("上個月使咗幾多？"))")
        let comparison = answer("同上個月比，今個月使多咗幾多？")
        XCTAssertTrue(comparison.contains("多咗 HKD 5,614.66（升咗 2245.9%）"),
            "實際：\(comparison)")
        XCTAssertTrue(comparison.contains("「家居水電」，比上個月多咗 HKD 2,924.88"),
            "實際：\(comparison)")
        XCTAssertTrue(answer("餐飲使咗幾多？")
            .contains("今個月「餐飲」支出 HKD 502.00，共 7 筆"),
            "實際：\(answer("餐飲使咗幾多？"))")
        XCTAssertTrue(answer("邊度使最多？")
            .contains("使最多嘅分類係「家居水電」，今個月總額 HKD 2,924.88"),
            "實際：\(answer("邊度使最多？"))")
        XCTAssertTrue(answer("邊間商戶使最多？")
            .contains("使最多嘅商戶係「物業管理公司」HKD 1,850.00"),
            "實際：\(answer("邊間商戶使最多？"))")
        let merchantRanking = answer("商戶排行頭幾名？")
        XCTAssertTrue(merchantRanking.contains("1. 物業管理公司 HKD 1,850.00"),
            "實際：\(merchantRanking)")
        XCTAssertTrue(merchantRanking.contains("2. 中電 HKD 456.78"),
            "實際：\(merchantRanking)")
        XCTAssertTrue(merchantRanking.contains("3. AMAZON HKD 389.92"),
            "實際：\(merchantRanking)")
        XCTAssertTrue(answer("最大一筆係咩？")
            .contains("最大一筆消費係「物業管理公司」HKD 1,850.00"),
            "實際：\(answer("最大一筆係咩？"))")
        XCTAssertTrue(answer("今日使咗幾多？").contains("今日支出 HKD 62.00"),
            "實際：\(answer("今日使咗幾多？"))")
        XCTAssertTrue(answer("預算仲可以洗幾多？")
            .contains("今個月預算仲剩 HKD 135.34（預算 HKD 6,000.00，已支出 HKD 5,864.66）"),
            "實際：\(answer("預算仲可以洗幾多？"))")
        XCTAssertTrue(answer("預算用咗幾多？").contains("已用 97.7%"),
            "實際：\(answer("預算用咗幾多？"))")
        XCTAssertTrue(answer("今個月收入幾多？")
            .contains("今個月收入 HKD 30,650.00，支出 HKD 5,864.66，結餘 HKD 24,785.34"),
            "實際：\(answer("今個月收入幾多？"))")
        XCTAssertTrue(answer("儲蓄率幾多？").contains("儲蓄率約 80.9%"),
            "實際：\(answer("儲蓄率幾多？"))")
        XCTAssertTrue(answer("淨資產幾多？").contains("淨資產係 HKD 37,135.34"),
            "實際：\(answer("淨資產幾多？"))")
        XCTAssertTrue(answer("八達通仲有幾多？").contains("八達通結餘 HKD 301.50"),
            "實際：\(answer("八達通仲有幾多？"))")
        let cardAnswer = answer("信用卡欠幾多？")
        XCTAssertTrue(cardAnswer.contains("信用卡結餘 -HKD 922.84"),
            "實際：\(cardAnswer)")
        XCTAssertTrue(cardAnswer.contains("欠款 HKD 922.84"), "實際：\(cardAnswer)")
        XCTAssertTrue(answer("有幾多筆待確認？").contains("2 筆待確認"),
            "實際：\(answer("有幾多筆待確認？"))")
        let subscriptionAnswer = answer("訂閱每月幾多錢？")
        XCTAssertTrue(subscriptionAnswer.contains("訂閱每月約 HKD 78.00"),
            "實際：\(subscriptionAnswer)")
        XCTAssertTrue(subscriptionAnswer.contains("今個月訂閱實際支出 HKD 155.92"),
            "實際：\(subscriptionAnswer)")
        XCTAssertTrue(answer("邊日使最多？").contains("支出 HKD 1,850.00"),
            "實際：\(answer("邊日使最多？"))")

        // AI 摘要 JSON（Gemini 用）：結餘同戶口頁一致、預算、最近 35 筆
        // 唔含原始訊息／卡尾號。月份欄位跟真實今日，唔喺度 assert。
        let summaryData = Data(
            LocalAIAnswer.aiSummaryJSON(transactions: transactions).utf8)
        let summary = (try? JSONSerialization.jsonObject(with: summaryData))
            as? [String: Any] ?? [:]
        XCTAssertEqual(summary["accountBalances"] as? [String: Int], balances)
        XCTAssertEqual(summary["budgetMinor"] as? Int, 600000)
        let recent = summary["recentTransactions"] as? [[String: Any]] ?? []
        XCTAssertEqual(recent.count, 35) // 36 筆非垃圾桶，截頭 35
        XCTAssertTrue(recent.allSatisfy { $0["rawMessage"] == nil && $0["cardLast4"] == nil })
        // Round12：最近清單入面嘅待確認要標明 status，唔可以當已入帳。
        XCTAssertEqual(recent.filter { ($0["status"] as? String) == "pending" }.count, 2)
        XCTAssertEqual(recent.filter { ($0["status"] as? String) == "confirmed" }.count, 33)

        // MARK: 跨月：12 月確認埋兩筆待確認，11 月統計要跟住更新 Circle K，
        // 12 月支出只計惠康 999，唔可以將 11 月嗰筆搬去 12 月。
        for transaction in PendingQueue.ordered(transactions) {
            confirm(transaction)
        }
        XCTAssertTrue(PendingQueue.ordered(transactions).isEmpty)
        XCTAssertEqual(
            LedgerStats.total(
                LedgerStats.confirmed(transactions, in: november),
                direction: .expense),
            586466 + 1800)
        XCTAssertEqual(
            LedgerStats.total(
                LedgerStats.confirmed(transactions, in: december),
                direction: .expense),
            99900)
        let decemberNow = date(2026, 12, 1, hour: 20)
        let decemberAnswer = LocalAIAnswer.answer(
            question: "今個月使咗幾多？", transactions: transactions, now: decemberNow)
        XCTAssertTrue(decemberAnswer.contains("今個月支出 HKD 999.00"),
            "實際：\(decemberAnswer)")
        let lastMonthAnswer = LocalAIAnswer.answer(
            question: "上個月使咗幾多？", transactions: transactions, now: decemberNow)
        XCTAssertTrue(lastMonthAnswer.contains("上個月支出 HKD 5,882.66"),
            "實際：\(lastMonthAnswer)")
        let balancesAfter = AccountBalanceCalculator.balanceMap(transactions: transactions)
        XCTAssertEqual(balancesAfter["八達通"], 30150 - 1800)
        XCTAssertEqual(balancesAfter["信用卡"], -92284 - 99900)
    }

    // MARK: - 確認時修正 → 商戶學習 → 下一條訊息

    func testConfirmCorrectionLearnsCategoryAndAccountForNextMessage() {
        var transactions: [LedgerTransaction] = []

        // 第一筆星巴克：parser 推斷信用卡，用戶喺待確認改做八達通先確認。
        guard case .inserted(let first) = importMessage(
            "HSBC：閣下信用卡（尾號4321）於星巴克簽賬 HKD 58.00",
            sender: "HSBC信用卡", at: date(2026, 11, 2), into: &transactions) else {
            XCTFail("第一筆星巴克預期入待確認")
            return
        }
        XCTAssertEqual(first.accountName, "信用卡")
        first.accountName = "八達通"
        confirm(first)
        XCTAssertEqual(FeatureStore.learned(for: "星巴克")?.accountName, "八達通")
        XCTAssertEqual(FeatureStore.learned(for: "星巴克")?.categoryRaw, "餐飲")

        // 第二筆星巴克（金額唔同，唔係重複訊息）：跟學習規則入八達通。
        guard case .inserted(let second) = importMessage(
            "HSBC：閣下信用卡（尾號4321）於星巴克簽賬 HKD 42.00",
            sender: "HSBC信用卡", at: date(2026, 11, 9), into: &transactions) else {
            XCTFail("第二筆星巴克預期入待確認")
            return
        }
        XCTAssertEqual(second.accountName, "八達通")
        XCTAssertEqual(second.category, .dining)
        XCTAssertEqual(second.status, .pending)

        // 自訂分類修正：拼多多改做自訂分類確認，下一筆自動套用。
        guard case .inserted(let pinduoduo) = importMessage(
            "微信支付\n支付成功\n商戶：拼多多\n支付金額 人民幣 66.80",
            sender: "微信支付", at: date(2026, 11, 15), into: &transactions) else {
            XCTFail("拼多多預期入待確認")
            return
        }
        pinduoduo.customCategoryName = "拼多多"
        pinduoduo.categoryRaw = ExpenseCategory.other.rawValue
        confirm(pinduoduo)
        guard case .inserted(let pinduoduoAgain) = importMessage(
            "拼多多付款成功 HKD 45.90",
            sender: "AlipayHK", at: date(2026, 11, 22), into: &transactions) else {
            XCTFail("第二筆拼多多預期入待確認")
            return
        }
        XCTAssertEqual(pinduoduoAgain.customCategoryName, "拼多多")
        XCTAssertEqual(pinduoduoAgain.accountName, "WeChat Pay") // 學習戶口贏 sender 推斷
    }

    // MARK: - 自動確認（門檻／信任商戶）喺全月流程入面

    func testAutoConfirmThresholdAndTrustedMerchantSkipPendingQueue() {
        var transactions: [LedgerTransaction] = []
        FeatureStore.autoConfirmThresholdHKD = 100

        // 細額港鐵 HK$12.50 ≤ 門檻：直接確認，唔入隊列，即刻入統計。
        guard case .inserted(let mtr) = importMessage(
            "八達通於港鐵站扣賬 HK$12.50，餘額 HK$87.50",
            sender: "八達通", at: date(2026, 11, 2), into: &transactions) else {
            XCTFail("港鐵預期入帳")
            return
        }
        XCTAssertEqual(mtr.status, .confirmed)
        XCTAssertFalse(mtr.needsReview)
        XCTAssertTrue(PendingQueue.ordered(transactions).isEmpty)

        // 大額惠康 HK$213.60 > 門檻：入待確認，統計未計。
        guard case .inserted(let wellcome) = importMessage(
            "中銀香港：信用卡尾號9876於惠康消費港幣213.60元",
            sender: "中銀信用卡", at: date(2026, 11, 3), into: &transactions) else {
            XCTFail("惠康預期入待確認")
            return
        }
        XCTAssertEqual(wellcome.status, .pending)
        let november = LedgerFormat.month(byAdding: 0, to: date(2026, 11, 15))
        XCTAssertEqual(
            LedgerStats.total(
                LedgerStats.confirmed(transactions, in: november),
                direction: .expense),
            1250)

        // 信任商戶之後大額都自動確認；未知商戶唔可以做信任商戶。
        FeatureStore.trustedMerchants = ["惠康", "未知商戶"]
        guard case .inserted(let trusted) = importMessage(
            "中銀香港：信用卡尾號9876於惠康消費港幣999.00元",
            sender: "中銀信用卡", at: date(2026, 11, 4), into: &transactions) else {
            XCTFail("信任商戶惠康預期入帳")
            return
        }
        XCTAssertEqual(trusted.status, .confirmed)
        guard case .inserted(let salary) = importMessage(
            "HSBC：薪金 HKD 28,500.00 已存入閣下戶口，結餘 HKD 45,000.00",
            sender: "HSBC", at: date(2026, 11, 1), into: &transactions) else {
            XCTFail("薪金預期入待確認")
            return
        }
        XCTAssertEqual(salary.merchant, "未知商戶")
        XCTAssertEqual(salary.status, .pending)
        XCTAssertTrue(salary.needsReview)
        XCTAssertEqual(PendingQueue.ordered(transactions).count, 2)
    }
}
