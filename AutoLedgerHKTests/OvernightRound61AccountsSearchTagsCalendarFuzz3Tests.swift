import XCTest
@testable import AutoLedgerHK

/// Overnight round61 fuzz3：accounts／search／tags／calendar。
/// 簡繁表缺常用財務字（报销／工资／税务同繁體拆身份）、
/// 電子錢包中文產品名（微信支付／支付寶香港）同 preset
/// 拆戶口、標籤冇數量／長度上限＋損壞 JSON 變垃圾標籤、
/// 金額黐住貨幣搜尋（HKD342.50／342.50港幣）搵唔到、
/// 日曆格 day 越界跳去第二個月、monthsBetween 極端日期
/// 回幾百萬個月。掂 UserDefaults 嘅 setUp 保存、tearDown 還原。
final class OvernightRound61AccountsSearchTagsCalendarFuzz3Tests: XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = ["allTags", "transactionTags"]

    override func setUp() {
        super.setUp()
        savedDefaults = [:]
        for key in touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        UserDefaults.standard.removeObject(forKey: "allTags")
        UserDefaults.standard.removeObject(forKey: "transactionTags")
        TagStore.clearMapCache()
    }

    override func tearDown() {
        for key in touchedKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        TagStore.clearMapCache()
        super.tearDown()
    }

    private func txn(fingerprint: String,
                     amountMinor: Int = 34_250,
                     currencyCode: String = "HKD",
                     accountName: String = "現金") -> LedgerTransaction {
        LedgerTransaction(
            amountMinor: amountMinor, currencyCode: currencyCode,
            direction: .expense, merchant: "麥當勞", category: .dining,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: accountName)
    }

    func testSimplifiedFinanceWordsShareIdentity() {
        let pairs: [(String, String)] = [
            ("工资", "工資"), ("报销", "報銷"), ("税务", "稅務"),
            ("兑换", "兌換"), ("通讯", "通訊"), ("投资", "投資"),
            ("负债", "負債"), ("价格", "價格"), ("财务", "財務"),
            ("协议", "協議"), ("违约", "違約"), ("责任", "責任"),
            ("权利", "權利"), ("风险", "風險"), ("经营", "經營"),
            ("资产", "資產"), ("亏损", "虧損"), ("担保", "擔保"),
            ("理赔", "理賠"), ("养老", "養老"), ("工伤", "工傷"),
            ("公积金", "公積金"), ("离职", "離職"), ("年终", "年終"),
            ("丧假", "喪假"), ("调休", "調休"), ("绩效", "績效"),
            ("面试", "面試"), ("个税", "個稅"), ("企业", "企業"),
            ("团队", "團隊"), ("领导", "領導"), ("经理", "經理"),
            ("供应商", "供應商"), ("竞争", "競爭"), ("专业", "專業"),
            ("技术", "技術"), ("质量", "質量"), ("环境", "環境"),
            ("创新", "創新"), ("期权", "期權"), ("广告", "廣告"),
            ("传媒", "傳媒"), ("艺术", "藝術"), ("体育", "體育"),
            ("冠军", "冠軍"), ("联赛", "聯賽"), ("奥运会", "奧運會"),
            ("凭证", "憑證"), ("审计", "審計"), ("理财", "理財"),
            ("房产", "房產"), ("电脑", "電腦"), ("服装", "服裝"),
            ("护肤", "護膚"), ("海鲜", "海鮮"), ("办公", "辦公"),
            ("会议", "會議"), ("培训", "培訓"), ("考试", "考試"),
            ("课程", "課程"), ("兴趣", "興趣"), ("露营", "露營"),
            ("钓鱼", "釣魚"), ("摄影", "攝影"), ("绘画", "繪畫"),
            ("写作", "寫作"), ("翻译", "翻譯"), ("设计", "設計"),
            ("维护", "維護"), ("运营", "運營"), ("车辆", "車輛"),
            ("化妆", "化妝"), ("香烟", "香煙"), ("茶叶", "茶葉"),
            ("签证", "簽證"), ("护照", "護照"), ("建筑", "建築"),
            ("区块链", "區塊鏈"), ("互联网", "互聯網"),
            ("大数据", "大數據"), ("云计算", "雲計算"),
            ("半导体", "半導體"), ("租赁", "租賃"),
            ("众安银行", "眾安銀行"), ("赠品", "贈品"),
            ("满减", "滿減"), ("借记卡", "借記卡"),
        ]
        for (simplified, traditional) in pairs {
            XCTAssertTrue(
                LedgerSearch.equal(simplified, traditional),
                "\(simplified) should equal \(traditional)")
        }
        // 歧義字照舊唔合併（既有設計）。
        XCTAssertFalse(LedgerSearch.equal("干杯", "乾杯"))
        XCTAssertFalse(LedgerSearch.equal("头发", "頭髮"))
        // 標籤身份跟同一把尺。
        XCTAssertTrue(TagStore.sameTag("报销", "報銷"))
    }

    func testChineseWalletNamesCanonicalizeToPresets() {
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("微信支付"),
            "WeChat Pay")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("微信"),
            "WeChat Pay")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("支付寶"),
            "AlipayHK")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("支付寶香港"),
            "AlipayHK")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("支付宝香港"),
            "AlipayHK")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("PayMe by HSBC"),
            "PayMe")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("WeChat-Pay"),
            "WeChat Pay")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("Alipay-HK"),
            "AlipayHK")
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "微信支付", "WeChat Pay"))
        // 唔係已知別名嘅自訂名原樣保留，唔亂合併。
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("微信支付寶"),
            "微信支付寶")
    }

    func testTagCapsAndMalformedJSONSalvage() {
        let many = (1...150).map { "tag\($0)" }.joined(separator: ",")
        XCTAssertEqual(
            TagStore.normalizedTags(from: many).count, 100)
        XCTAssertEqual(
            TagStore.cleanedTag(String(repeating: "旅", count: 150)).count,
            100)
        XCTAssertEqual(
            BackupHelper.decodeTags("[123,\"旅行\",null,\"工作\"]"),
            ["旅行", "工作"])
        XCTAssertEqual(
            BackupHelper.decodeTags("[旅行,工作]"), ["旅行", "工作"])
        // 正常 JSON（含逗號標籤）唔受影響。
        XCTAssertEqual(
            BackupHelper.decodeTags("[\"出差,公司\",\"旅行\"]"),
            ["出差,公司", "旅行"])
        // Legacy 分隔符語意不變。
        XCTAssertEqual(
            BackupHelper.decodeTags("#屋企,超市;屋企",
                                    legacySeparator: ","),
            ["屋企", "超市;屋企"])
        XCTAssertEqual(
            BackupHelper.decodeTags(
                (1...150).map { "t\($0)" }.joined(separator: ",")).count,
            100)
        // setTags 同一上限，交易標籤照存頭 100 個。
        let transaction = txn(fingerprint: "r61-tags")
        TagStore.setTags((1...150).map { "s\($0)" }, for: transaction)
        XCTAssertEqual(TagStore.tags(for: transaction).count, 100)
    }

    func testCompactAmountSearchForms() {
        let transaction = txn(fingerprint: "r61-amt")
        func matches(_ query: String,
                     _ target: LedgerTransaction? = nil,
                     includeAmount: Bool = true) -> Bool {
            LedgerSearch.matches(
                query: query,
                fields: LedgerSearch.fields(
                    for: target ?? transaction, tags: [],
                    includeAmount: includeAmount))
        }
        XCTAssertTrue(matches("342.50蚊"))
        XCTAssertTrue(matches("HKD342.50"))
        XCTAssertTrue(matches("342.50HKD"))
        XCTAssertTrue(matches("342.50港幣"))
        XCTAssertTrue(matches("港幣342.50"))
        XCTAssertTrue(matches("342.50港元"))
        // 342.50 唔係 342 蚊／元，唔好亂中（既有規格）。
        XCTAssertFalse(matches("342蚊"))
        XCTAssertFalse(matches("342元"))
        let big = txn(fingerprint: "r61-big", amountMinor: 123_450)
        XCTAssertTrue(matches("HKD1234.50", big))
        XCTAssertTrue(matches("1234.50港幣", big))
        let usd = txn(fingerprint: "r61-usd", currencyCode: "USD")
        XCTAssertTrue(matches("USD342.50", usd))
        XCTAssertFalse(matches("342.50港幣", usd))
        // 隱藏結餘嗰陣金額欄位唔入，黐住寫法都探唔到。
        XCTAssertFalse(matches("HKD342.50", includeAmount: false))
    }

    func testCalendarGridClampsDayAndMonthsBetweenSaturates() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        let february = calendar.date(from: DateComponents(
            year: 2026, month: 2, day: 15, hour: 12)) ?? .distantPast
        XCTAssertEqual(
            CalendarGrid.daysInMonth(month: february, calendar: calendar),
            28)
        XCTAssertEqual(
            calendar.component(.day, from: CalendarGrid.date(
                day: 0, month: february, calendar: calendar)), 1)
        XCTAssertEqual(
            calendar.component(.day, from: CalendarGrid.date(
                day: 32, month: february, calendar: calendar)), 28)
        XCTAssertEqual(
            calendar.component(.month, from: CalendarGrid.date(
                day: -5, month: february, calendar: calendar)), 2)
        XCTAssertEqual(
            calendar.component(.day, from: CalendarGrid.date(
                day: 15, month: february, calendar: calendar)), 15)

        // monthsBetween 用 Calendar.current，日期都用同一曆法建。
        let january = Calendar.current.date(from: DateComponents(
            year: 2026, month: 1, day: 31)) ?? .distantPast
        let december = Calendar.current.date(from: DateComponents(
            year: 2026, month: 12, day: 1)) ?? .distantPast
        XCTAssertEqual(LedgerFormat.monthsBetween(january, december), 11)
        XCTAssertEqual(LedgerFormat.monthsBetween(december, january), -11)
        let farFuture = Date(timeIntervalSince1970: 8.0e15)
        let farPast = Date(timeIntervalSince1970: -8.0e15)
        XCTAssertEqual(
            LedgerFormat.monthsBetween(farPast, farFuture), 12_000)
        XCTAssertEqual(
            LedgerFormat.monthsBetween(farFuture, farPast), -12_000)
    }
}
