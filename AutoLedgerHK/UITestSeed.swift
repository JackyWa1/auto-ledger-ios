import Foundation
import SwiftData

#if DEBUG
// MARK: - UI 測試種子資料（只喺 launch argument 帶 -UITestSeedData 先啟動）
//
// 模擬器 UI 截圖測試用：in-memory store + 豐富示範資料（約 260 筆、橫跨 6 個月），
// 唔會掂真資料。正常開 app 冇呢個 argument，完全唔行呢度嘅 code。
// 所有日期相對「今日」推算（daysAgo / 每月系列），幾時跑截圖都係近期數據；
// 金額／商戶全部寫死，deterministic，唔用 random。
enum UITestSupport {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITestSeedData")
    }

    /// Round13：-UITestAXLarge 將成個 app 固定做 accessibility3 字級，
    /// UI test 唔使依賴模擬器系統字級設定都驗到大字級版面。
    static var isAXLarge: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITestAXLarge")
    }

    /// 固定語言／外觀／開關 + 示範設定（戶口、分類、訂閱規則、卡規則、預算…），
    /// 截圖每次一致；唔彈通知授權、唔鎖 Face ID。
    static func prepareDefaults() {
        let defaults = UserDefaults.standard
        let calendar = Calendar.current
        let now = Date()
        func daysFromNow(_ days: Int) -> Date {
            calendar.date(byAdding: .day, value: days, to: now) ?? now
        }
        // 每月規則嘅 dayOfMonth：跟下次到期日，夾 1–28（同 app 慣例一致）。
        func ruleDay(_ date: Date) -> Int {
            min(max(calendar.component(.day, from: date), 1), 28)
        }
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        monthFormatter.dateFormat = "yyyy-MM"
        let currentMonthKey = monthFormatter.string(from: now)
        let currentYearKey = String(calendar.component(.year, from: now))

        defaults.set(ProcessInfo.processInfo.arguments.contains("-UITestEnglish") ? "en" : "zh-Hant", forKey: "appLanguage")
        // Round17：-UITestLightAppearance 用淺色外觀開 app，
        // 驗深啡主題內容喺淺色外觀下標籤冇變黑字 on 深底。
        defaults.set(ProcessInfo.processInfo.arguments.contains("-UITestLightAppearance") ? "light" : "dark",
                     forKey: "appearance")
        defaults.set("HKD", forKey: "displayCurrency")
        defaults.set(false, forKey: "faceIDEnabled")
        let testArgs = ProcessInfo.processInfo.arguments
        defaults.set(testArgs.contains("-UITestHideBalances"), forKey: "hideBalances")
        defaults.set(testArgs.contains("-UITestStarryCats"), forKey: LedgerOptions.starryCats)
        defaults.set(testArgs.contains("-UITestPurchasePreview"), forKey: LedgerOptions.purchasePreview)
        defaults.set(testArgs.contains("-UITestReviewHints"), forKey: LedgerOptions.reviewHints)
        defaults.set(false, forKey: LedgerOptions.pendingFilters)
        defaults.set(false, forKey: LedgerOptions.holdDuplicates)
        defaults.set(false, forKey: "notificationsEnabled")
        // Round19：截圖測試唔彈首次開啟引導頁。
        defaults.set(true, forKey: OnboardingPolicy.completedKey)
        defaults.set(true, forKey: "featureCalendarEnabled")
        defaults.set(true, forKey: "featureBudgetEnabled")
        defaults.set(true, forKey: "featureNotesEnabled")
        defaults.set(true, forKey: "featureDailyNotesEnabled")
        defaults.set(true, forKey: "featureSubscriptionsEnabled")
        defaults.set(true, forKey: "featureTagsEnabled")
        defaults.set(true, forKey: "subscriptionReminderEnabled")
        defaults.set("個人", forKey: "currentLedger")
        defaults.set(["個人", "家庭"], forKey: "ledgerNames")
        // 月預算：租金 9,500 + 日常開支，18,000 先至唔會長期爆預算。
        defaults.set(18000.0, forKey: "monthlyBudgetHKD")
        defaults.set(0.0, forKey: "autoConfirmThresholdHKD")
        defaults.set(5000.0, forKey: "anomalyThresholdHKD")
        // 清走可能殘留嘅雷達忽略／提醒隱藏／已還週期，令截圖每次一致。
        defaults.set([String](), forKey: "subscriptionRadarIgnoredKeys")
        defaults.set([String](), forKey: "subscriptionReminderHiddenKeys")
        CardRepaymentHelper.paidCycleKeys = []

        // 戶口：preset（現金／八達通／信用卡／銀行／WeChat Pay／AlipayHK／PayMe）
        // 以外再加兩個自訂戶口；期初結餘單位係 minor（港幣分），信用卡係負數（結欠）。
        defaults.set(["Mox", "儲蓄戶口", "恒生信用卡"], forKey: "customAccounts")
        FeatureStore.openingBalances = [
            "現金": 120_000,          // HK$1,200
            "八達通": 35_000,          // HK$350
            "信用卡": -320_000,        // 結欠 HK$3,200
            "銀行": 8_500_000,         // HK$85,000
            "WeChat Pay": 50_000,
            "AlipayHK": 60_000,
            "PayMe": 80_000,
            "Mox": 1_200_000,          // HK$12,000
            "儲蓄戶口": 5_000_000,      // HK$50,000
            "恒生信用卡": -180_000      // 結欠 HK$1,800
        ]
        FeatureStore.cardAccountMap = ["1234": "信用卡"]

        // 自訂分類（交易 customCategoryName 對應呢啲名）。
        FeatureStore.customCategories = [
            CustomCategory(name: "貓咪", icon: "🐱", colorHex: "#748695"),
            CustomCategory(name: "健身", icon: "🏋️", colorHex: "#0099FF"),
            CustomCategory(name: "旅行", icon: "✈️", colorHex: "#E8A33D"),
            CustomCategory(name: "電訊", icon: "📱", colorHex: "#7C6BD9")
        ]

        // 信用卡還款規則：截數約 17 日前、還款約 3 日後，
        // 還款 banner（提前 7 日提醒）截圖一定見到；回贈 1.5%。
        let card = CardRule(
            id: "uitest-card-credit",
            name: "信用卡",
            statementDay: ruleDay(daysFromNow(-17)),
            dueDay: ruleDay(daysFromNow(3)),
            cashbackPercent: 1.5,
            last4: "1234"
        )
        // 逾期卡：還款日 2 日前、提前 7 日，banner 要紅字顯示已逾期。
        let overdueCard = CardRule(
            id: "uitest-card-mox", name: "Mox",
            statementDay: ruleDay(daysFromNow(-22)), dueDay: ruleDay(daysFromNow(-2)),
            cashbackPercent: 1.0, last4: "5678"
        )
        // 未入提醒窗口：還款 10 日後、提前 3 日，唔應該出 banner。
        let futureCard = CardRule(
            id: "uitest-card-hangseng", name: "恒生信用卡",
            statementDay: ruleDay(daysFromNow(-10)), dueDay: ruleDay(daysFromNow(10)),
            cashbackPercent: 0.4, last4: "9012"
        )
        FeatureStore.cardRules = [card, overdueCard, futureCard]
        CardRepaymentHelper.setRemindDays(7, for: card)
        CardRepaymentHelper.setRemindDays(7, for: overdueCard)
        CardRepaymentHelper.setRemindDays(3, for: futureCard)

        // 訂閱／定期規則（「我的訂閱」）。lastGeneratedMonth 填今個月（年費填今年），
        // 避免 RecurringGenerator 喺開 app 時即刻產生額外待確認，污染截圖。
        // YouTube／Spotify／香港寬頻／中電故意唔入規則，留俾訂閱雷達偵測做候選。
        let insuranceExpiry = daysFromNow(60)
        FeatureStore.recurringRules = [
            RecurringRule(
                id: "uitest-rule-netflix", merchant: "Netflix", amountMinor: 9_800,
                categoryRaw: "訂閱", accountName: "信用卡",
                dayOfMonth: ruleDay(daysFromNow(24)), lastGeneratedMonth: currentMonthKey,
                frequencyRaw: "monthly", nextDate: daysFromNow(24)
            ),
            RecurringRule(
                id: "uitest-rule-icloud", merchant: "iCloud", amountMinor: 2_800,
                categoryRaw: "訂閱", accountName: "信用卡",
                dayOfMonth: ruleDay(daysFromNow(18)), lastGeneratedMonth: currentMonthKey,
                frequencyRaw: "monthly", nextDate: daysFromNow(18)
            ),
            RecurringRule(
                id: "uitest-rule-csl", merchant: "CSL", amountMinor: 19_800,
                categoryRaw: "電訊", accountName: "信用卡",
                dayOfMonth: ruleDay(daysFromNow(22)), lastGeneratedMonth: currentMonthKey,
                frequencyRaw: "monthly", nextDate: daysFromNow(22)
            ),
            RecurringRule(
                id: "uitest-rule-gym", merchant: "健身室月費", amountMinor: 48_000,
                categoryRaw: "健身", accountName: "信用卡",
                dayOfMonth: ruleDay(daysFromNow(2)), lastGeneratedMonth: currentMonthKey,
                frequencyRaw: "monthly", nextDate: daysFromNow(2)
            ),
            RecurringRule(
                id: "uitest-rule-catfood", merchant: "貓糧訂購", amountMinor: 18_000,
                categoryRaw: "貓咪", accountName: "信用卡",
                dayOfMonth: ruleDay(daysFromNow(4)), lastGeneratedMonth: currentMonthKey,
                frequencyRaw: "weekly", nextDate: daysFromNow(4)
            ),
            RecurringRule(
                id: "uitest-rule-insurance", merchant: "家庭保險", amountMinor: 360_000,
                categoryRaw: "家居水電", accountName: "銀行",
                dayOfMonth: ruleDay(insuranceExpiry), lastGeneratedMonth: currentYearKey,
                frequencyRaw: "yearly", nextDate: insuranceExpiry
            )
        ]
        SubscriptionRadarStore.setExpiryDate(insuranceExpiry, forRuleID: "uitest-rule-insurance")

        FeatureStore.savingsGoals = [
            SavingsGoal(id: "uitest-goal-travel", name: "旅行基金", targetMinor: 3_000_000, savedMinor: 1_850_000),
            SavingsGoal(id: "uitest-goal-emergency", name: "緊急儲備", targetMinor: 10_000_000, savedMinor: 6_200_000),
            SavingsGoal(id: "uitest-goal-cat", name: "貓咪醫療基金", targetMinor: 2_000_000, savedMinor: 760_000)
        ]

        FeatureStore.allTags = ["日常", "工作", "朋友", "健康", "固定支出", "旅行", "貓咪"]
        // 商戶學習規則（分類|戶口），設定頁商戶規則列表有嘢睇。
        FeatureStore.learnedMap = [
            "百佳": "超市|信用卡",
            "港鐵": "交通|八達通",
            "茶餐廳": "餐飲|現金",
            "netflix": "訂閱|信用卡",
            "寵物店": "貓咪|信用卡"
        ]
        FeatureStore.trustedMerchants = ["港鐵", "Netflix"]
    }

    @MainActor
    static func seed(into container: ModelContainer) {
        let context = container.mainContext
        let calendar = Calendar.current
        let now = Date()

        func daysAgo(_ days: Int, hour: Int = 12, minute: Int = 30) -> Date {
            let base = calendar.date(byAdding: .day, value: -days, to: now) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
        }

        var counter = 0
        /// amount 係主單位（港幣元；JPY 係日圓整數）。hkd 只俾外幣交易填原檔港幣金額。
        func add(_ date: Date, _ amount: Double, _ direction: TransactionDirection,
                 _ merchant: String, _ category: ExpenseCategory, _ account: String,
                 status: TransactionStatus = .confirmed,
                 note: String = "", tags: String = "", custom: String = "",
                 destination: String = "", source: TransactionSource = .manual,
                 currency: String = "HKD", hkd: Double? = nil,
                 split: String = "", aiSuggested: String = "",
                 needsReview: Bool = false, sender: String? = nil,
                 rawMessage: String? = nil) {
            counter += 1
            let minor = Int((amount
                * CurrencyMinorUnits.divisor(for: currency)).rounded())
            let transaction = LedgerTransaction(
                createdAt: date,
                amountMinor: minor,
                currencyCode: currency,
                direction: direction,
                merchant: merchant,
                category: category,
                cardLast4: account == "信用卡" ? "1234" : nil,
                sender: sender,
                rawMessage: rawMessage,
                fingerprint: "uitest-seed-\(counter)",
                needsReview: needsReview,
                source: source,
                status: status,
                accountName: account,
                note: note,
                tags: tags
            )
            transaction.destinationAccount = destination
            transaction.customCategoryName = custom
            transaction.splitInfo = split
            transaction.aiSuggestedCategoryRaw = aiSuggested
            if let hkd {
                transaction.hkdMinor = Int((hkd * 100).rounded())
            }
            // 信用卡支出 1.5% 回贈（同 CardRule 一致）。
            if direction == .expense && account == "信用卡" && currency == "HKD" {
                transaction.cashbackMinor = Int((Double(minor) * 0.015).rounded())
            }
            context.insert(transaction)
        }

        if ProcessInfo.processInfo.arguments.contains("-UITestPairedSubscription") {
            add(now, 148, .expense, "Aurora Mobile", .subscription, "信用卡",
                note: "Family・定期交易自動產生：0123456789abcdef01234567・已合併重複通知",
                source: .shortcut, sender: "Mox")
        }

        /// 每月系列：anchor 係最近一筆（幾多日前），amounts 由新到舊，最多 6 個月。
        /// 同一日子供訂閱雷達認到規律；金額可逐月唔同（水電費）。
        func monthly(_ anchorDaysAgo: Int, hour: Int, _ amounts: [Double],
                     _ direction: TransactionDirection, _ merchant: String,
                     _ category: ExpenseCategory, _ account: String,
                     note: String = "", tags: String = "", custom: String = "",
                     destination: String = "") {
            let anchor = daysAgo(anchorDaysAgo, hour: hour)
            for (index, amount) in amounts.enumerated() {
                let date = calendar.date(byAdding: .month, value: -index, to: anchor) ?? anchor
                add(date, amount, direction, merchant, category, account,
                    note: note, tags: tags, custom: custom, destination: destination)
            }
        }

        // MARK: 每月固定收支（6 個月）

        monthly(3, hour: 9, [28500, 28500, 28500, 27800, 27800, 27800],
                .income, "薪金", .salary, "銀行", note: "月薪", tags: "工作")
        monthly(5, hour: 10, [9500, 9500, 9500, 9200, 9200, 9200],
                .expense, "租金", .home, "銀行", note: "每月租金", tags: "固定支出")
        monthly(6, hour: 21, [98, 98, 98, 98, 93, 93],
                .expense, "Netflix", .subscription, "信用卡", tags: "固定支出")
        monthly(12, hour: 8, [28, 28, 28, 28, 28, 28],
                .expense, "iCloud", .subscription, "信用卡", note: "200GB 儲存空間", tags: "固定支出")
        monthly(8, hour: 11, [198, 198, 198, 188, 188, 188],
                .expense, "CSL", .misc, "信用卡", note: "手機月費", tags: "固定支出", custom: "電訊")
        monthly(28, hour: 7, [480, 480, 480, 450, 450, 450],
                .expense, "健身室月費", .entertainment, "信用卡", tags: "健康,固定支出", custom: "健身")
        // 以下三個冇入定期規則，俾訂閱雷達偵測做候選。
        monthly(4, hour: 20, [138, 138, 138, 138, 128, 128],
                .expense, "YouTube Premium", .subscription, "信用卡")
        monthly(15, hour: 20, [68, 68, 68, 68, 68, 68],
                .expense, "Spotify", .subscription, "信用卡")
        monthly(11, hour: 10, [248, 248, 248, 238, 238, 238],
                .expense, "香港寬頻", .misc, "銀行", note: "家居寬頻", tags: "固定支出", custom: "電訊")
        // 水電煤：金額逐月浮動。
        monthly(14, hour: 10, [438, 512, 486, 395, 368, 421],
                .expense, "中電", .home, "銀行", note: "電費", tags: "固定支出")
        monthly(17, hour: 10, [186, 172, 158, 201, 214, 196],
                .expense, "煤氣公司", .home, "銀行", note: "煤氣費", tags: "固定支出")
        monthly(20, hour: 10, [132, 148, 126],
                .expense, "水務署", .home, "銀行", note: "水費（季繳）", tags: "固定支出")
        // 年費保險：上次繳費約 10 個月前，下次到期見 recurring rule。
        add(daysAgo(305, hour: 10), 3600, .expense, "家庭保險", .home, "銀行",
            note: "家居保險年費", tags: "固定支出")

        // MARK: 轉帳（雙邊戶口）

        monthly(9, hour: 12, [6240, 5810, 6935, 5420, 6105],
                .transfer, "信用卡還款", .other, "銀行",
                note: "全數還款", tags: "固定支出", destination: "信用卡")
        monthly(2, hour: 9, [300, 300, 200, 300, 200, 300],
                .transfer, "八達通增值", .transport, "銀行", destination: "八達通")
        monthly(4, hour: 9, [3000, 3000, 3000, 2500, 2500, 2500],
                .transfer, "儲蓄計劃", .other, "銀行",
                note: "每月儲蓄", tags: "固定支出", destination: "儲蓄戶口")
        monthly(13, hour: 18, [1000, 1000, 1500, 1000],
                .transfer, "櫃員機提款", .other, "銀行", destination: "現金")
        add(daysAgo(16, hour: 19), 500, .transfer, "PayMe 增值", .other, "銀行", destination: "PayMe")
        add(daysAgo(47, hour: 19), 500, .transfer, "PayMe 增值", .other, "銀行", destination: "PayMe")
        add(daysAgo(78, hour: 19), 800, .transfer, "轉去 Mox", .other, "銀行",
            note: "Mox 活期", destination: "Mox")

        // MARK: 其他收入

        monthly(21, hour: 9, [186.40, 172.15, 158.90],
                .income, "銀行利息", .other, "銀行", tags: "工作")
        add(daysAgo(38, hour: 15), 1250, .income, "股息", .other, "Mox", note: "港股股息")
        add(daysAgo(129, hour: 15), 980, .income, "股息", .other, "Mox", note: "港股股息")
        add(daysAgo(24, hour: 20), 1800, .income, "兼職收入", .salary, "PayMe",
            note: "週末兼職", tags: "工作")
        add(daysAgo(55, hour: 20), 1500, .income, "兼職收入", .salary, "PayMe", tags: "工作")
        add(daysAgo(86, hour: 20), 2100, .income, "兼職收入", .salary, "銀行", tags: "工作")
        add(daysAgo(7, hour: 21), 320, .income, "朋友還錢", .social, "PayMe",
            note: "上次食飯 AA", tags: "朋友")
        add(daysAgo(33, hour: 14), 459, .income, "網店退款", .shopping, "信用卡",
            note: "退款配對：網上購物")

        // MARK: 日常消費（deterministic 循環，橫跨約 6 個月；金額／日子有變化，
        // 避免日常商戶俾訂閱雷達誤判做訂閱）

        let transportMerchants = ["港鐵", "九巴", "港鐵", "小巴", "渡輪", "港鐵"]
        let transportAmounts: [Double] = [14.5, 32, 9.8, 45, 18.2, 26.5, 12, 38.6]
        for index in 0..<36 {
            add(daysAgo(1 + index * 5 + index % 3, hour: 8 + index % 10),
                transportAmounts[index % transportAmounts.count], .expense,
                transportMerchants[index % transportMerchants.count], .transport, "八達通",
                tags: "日常")
        }

        let diningMerchants = ["茶餐廳", "譚仔雲南米線", "麥當勞", "壽司郎", "星巴克", "大家樂", "一蘭拉麵", "茶木"]
        let diningAmounts: [Double] = [68, 54, 42.5, 186, 46, 58, 128, 92, 73, 215, 39, 164]
        let diningAccounts = ["現金", "PayMe", "信用卡", "WeChat Pay"]
        for index in 0..<32 {
            add(daysAgo(2 + index * 5 + index % 4, hour: 12 + index % 8),
                diningAmounts[index % diningAmounts.count], .expense,
                diningMerchants[index % diningMerchants.count], .dining,
                diningAccounts[index % diningAccounts.count],
                note: index % 8 == 3 ? "同朋友食飯" : "", tags: "日常")
        }

        let supermarketMerchants = ["百佳", "惠康", "Market Place"]
        let supermarketAmounts: [Double] = [286.4, 642.8, 418.2, 905.6, 354.9, 728.3, 512.7, 196.5]
        for index in 0..<20 {
            add(daysAgo(3 + index * 9 + index % 4, hour: 18),
                supermarketAmounts[index % supermarketAmounts.count], .expense,
                supermarketMerchants[index % supermarketMerchants.count], .supermarket, "信用卡",
                note: index % 5 == 0 ? "買餸同日用品" : "", tags: "日常")
        }

        let convenienceMerchants = ["7-Eleven", "Circle K"]
        let convenienceAmounts: [Double] = [24, 38.5, 16, 52, 29.9, 44]
        for index in 0..<16 {
            add(daysAgo(4 + index * 11 + index % 3, hour: 9 + index % 12),
                convenienceAmounts[index % convenienceAmounts.count], .expense,
                convenienceMerchants[index % convenienceMerchants.count], .convenience,
                index % 2 == 0 ? "八達通" : "AlipayHK", tags: "日常")
        }

        // 貓糧每週訂購（weekly 規則嘅實際扣款紀錄）。
        for index in 0..<8 {
            add(daysAgo(3 + index * 7, hour: 10), 180, .expense, "貓糧訂購", .misc, "信用卡",
                note: "貓貓罐頭同乾糧", tags: "貓咪", custom: "貓咪")
        }

        // MARK: 各分類雜項（購物／娛樂／醫療／教育／服飾／美容／社交／雜費／其他）

        add(daysAgo(9, hour: 16), 1299, .expense, "豐澤", .shopping, "信用卡",
            note: "無線耳機", tags: "日常")
        add(daysAgo(41, hour: 15), 899, .expense, "Apple Store", .shopping, "信用卡",
            note: "手機配件")
        add(daysAgo(73, hour: 14), 459, .expense, "網上購物", .shopping, "信用卡")
        add(daysAgo(112, hour: 17), 1680, .expense, "百老匯", .shopping, "信用卡",
            note: "空氣清新機")
        add(daysAgo(18, hour: 20), 240, .expense, "英皇戲院", .entertainment, "信用卡",
            note: "兩張戲飛", tags: "朋友")
        add(daysAgo(52, hour: 19), 135, .expense, "MCL 戲院", .entertainment, "PayMe", tags: "朋友")
        add(daysAgo(95, hour: 21), 680, .expense, "演唱會門票", .entertainment, "信用卡",
            note: "紅館演唱會", tags: "朋友")
        add(daysAgo(26, hour: 11), 480, .expense, "牙醫診所", .medical, "信用卡",
            note: "洗牙同檢查", tags: "健康")
        add(daysAgo(64, hour: 10), 350, .expense, "普通科診所", .medical, "現金",
            note: "感冒睇醫生", tags: "健康")
        add(daysAgo(27, hour: 11), 126.5, .expense, "藥房", .medical, "八達通",
            note: "感冒藥同維他命", tags: "健康")
        add(daysAgo(35, hour: 19), 2400, .expense, "語言課程", .education, "信用卡",
            note: "英語會話班（8 堂）", tags: "工作")
        add(daysAgo(58, hour: 14), 268, .expense, "誠品書店", .education, "信用卡",
            note: "買咗兩本書")
        add(daysAgo(6, hour: 15), 359, .expense, "Uniqlo", .clothing, "信用卡", tags: "日常")
        add(daysAgo(44, hour: 16), 529, .expense, "GU", .clothing, "信用卡")
        add(daysAgo(101, hour: 16), 899, .expense, "Zara", .clothing, "信用卡", note: "轉季買衫")
        add(daysAgo(10, hour: 18), 186, .expense, "屈臣氏", .beauty, "信用卡")
        add(daysAgo(49, hour: 18), 142.8, .expense, "萬寧", .beauty, "AlipayHK")
        add(daysAgo(22, hour: 20), 640, .expense, "火鍋店", .social, "信用卡",
            note: "朋友聚餐，先俾咗全數", tags: "朋友",
            split: "總額 HKD 640.00・4 人・阿明、阿May、阿強 欠你 HKD 480.00")
        add(daysAgo(68, hour: 20), 500, .expense, "利是", .social, "PayMe",
            note: "朋友結婚人情", tags: "朋友")
        add(daysAgo(30, hour: 12), 200, .expense, "慈善捐款", .misc, "信用卡", note: "月捐")
        add(daysAgo(83, hour: 13), 95, .expense, "文具店", .misc, "現金")
        add(daysAgo(15, hour: 9), 120, .expense, "停車場", .transport, "八達通", note: "時租停車")
        add(daysAgo(19, hour: 22), 84, .expense, "的士", .transport, "現金", note: "夜晚返屋企")
        add(daysAgo(37, hour: 8), 156, .expense, "Uber", .transport, "信用卡", note: "去機場")
        add(daysAgo(12, hour: 17), 268, .expense, "寵物店", .misc, "信用卡",
            note: "貓砂同玩具", tags: "貓咪", custom: "貓咪")
        add(daysAgo(76, hour: 12), 680, .expense, "獸醫診所", .misc, "信用卡",
            note: "貓貓打針同檢查", tags: "貓咪,健康", custom: "貓咪")
        add(daysAgo(90, hour: 11), 520, .expense, "健身用品店", .shopping, "信用卡",
            note: "瑜伽墊同啞鈴", tags: "健康", custom: "健身")

        // MARK: 外幣（旅行／網購，hkd 係原檔港幣金額）

        add(daysAgo(118, hour: 15), 68000, .expense, "東京酒店", .misc, "信用卡",
            note: "三晚住宿", tags: "旅行", custom: "旅行", currency: "JPY", hkd: 3536)
        add(daysAgo(117, hour: 19), 8500, .expense, "東京拉麵店", .dining, "現金",
            tags: "旅行", currency: "JPY", hkd: 442)
        add(daysAgo(116, hour: 10), 15800, .expense, "東京藥妝店", .shopping, "信用卡",
            tags: "旅行", currency: "JPY", hkd: 821.6)
        add(daysAgo(115, hour: 9), 1200, .expense, "東京地鐵", .transport, "現金",
            tags: "旅行", currency: "JPY", hkd: 62.4)
        add(daysAgo(29, hour: 21), 29.99, .expense, "Steam", .entertainment, "信用卡",
            note: "買遊戲", currency: "USD", hkd: 233.9)
        add(daysAgo(61, hour: 13), 188, .expense, "深圳餐廳", .dining, "WeChat Pay",
            note: "北上食飯", tags: "朋友", currency: "CNY", hkd: 203)

        // MARK: 最近幾日（帳目頁第一屏要有嘢睇）

        add(daysAgo(0, hour: 8, minute: 15), 14.5, .expense, "港鐵", .transport, "八達通",
            note: "返工", tags: "日常")
        add(daysAgo(0, hour: 8, minute: 40), 32, .expense, "7-Eleven", .convenience, "八達通",
            note: "咖啡", tags: "日常")
        add(daysAgo(0, hour: 13), 68, .expense, "茶餐廳", .dining, "現金",
            note: "午餐：焗豬扒飯", tags: "日常")
        add(daysAgo(1, hour: 19), 818.6, .expense, "百佳", .supermarket, "信用卡",
            note: "週末買餸", tags: "日常")
        add(daysAgo(1, hour: 20), 128, .expense, "一蘭拉麵", .dining, "信用卡", tags: "日常")
        add(daysAgo(2, hour: 18), 96, .expense, "寵物店", .misc, "PayMe",
            note: "貓貓零食", tags: "貓咪", custom: "貓咪")

        // 還款提醒種子結欠（入各自截數窗口）。
        add(daysAgo(30, hour: 15), 2345.60, .expense, "網上購物", .shopping, "Mox", note: "逾期卡結欠")
        add(daysAgo(15, hour: 15), 1234.50, .expense, "百貨公司", .shopping, "恒生信用卡", note: "未到期卡結欠")

        // MARK: 待確認隊列（3 筆，捷徑自動匯入）
        // GH341：用相對「幾多個鐘前」唔用今日固定鐘點——
        // CI 朝早跑嗰陣 11:00／14:00 係未來時間，FIFO 次序
        // 跟跑 test 嘅鐘點變，CRUD 新增嗰筆排第幾唔定。
        // 相對時間次序永遠 的士（26 小時前）→ 網上商店
        // （2 小時前）→ 快餐店（1 小時前），預覽頭 2 筆不變，
        // test 新增嗰筆永遠排最後。

        func hoursAgo(_ hours: Int) -> Date {
            calendar.date(byAdding: .hour, value: -hours, to: now) ?? now
        }
        if ProcessInfo.processInfo.arguments.contains("-UITestPrivatePending") {
            add(hoursAgo(28), 1234.50, .expense, "Aurora HK$1\u{202F}234.50", .other, "Mox 6789",
                status: .pending, note: WalletBankPairing.subscriptionReviewMarker,
                source: .shortcut, aiSuggested: "月費 HKD 777",
                needsReview: true, sender: "Mox 6789", rawMessage: "HK$1,234.50")
        }
        add(hoursAgo(1), 66, .expense, "快餐店", .dining, "PayMe",
            status: .pending, source: .shortcut, sender: "PayMe",
            rawMessage: "PayMe 付款 HKD 66.00 快餐店")
        add(hoursAgo(26), 84, .expense, "的士", .transport, "現金",
            status: .pending, source: .shortcut, needsReview: true, sender: "Mox",
            rawMessage: "Mox 卡消費 HKD 84.00 的士")
        add(hoursAgo(2), 459, .expense, "網上商店", .other, "信用卡",
            status: .pending, source: .shortcut, aiSuggested: "購物",
            needsReview: true, sender: "HSBC",
            rawMessage: "信用卡尾號 1234 消費 HKD 459.00 網上商店")

        try? context.save()
    }
}
#endif
