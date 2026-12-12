import XCTest
@testable import AutoLedgerHK

/// Round10：見圖入帳／收據配對／貼上文字深度審計（合成資料）。
///
/// 修咗嘅 bug（測試有對應回歸）：
/// (1) Gemini 回覆有解釋文字／多個 object／商戶名有 {} 嗰陣，
///     以前拎第一個 { 到最後一個 } 成份 JSON 爆晒；而家平衡括號逐個試。
/// (2) amount 字串以前抽走字母硬湊：「1e30」變 130、「(59.00)」
///     會計負數變正數支出、bool true 變 HK$1.00、全形小數點被抽走變 ×100。
/// (3) 外幣（TWD／SGD／AUD／MOP…）以前靜靜雞當港幣，Gemini prompt
///     甚至冇俾 KRW／THB 佢揀；貼上文字 NT$／S$／A$ 一樣當港幣。
/// (4) 收據配對：同 fingerprint 重複行、跨帳本配對、未知商戶候選
///     排喺相近商戶前面、已有收據相排喺未有相前面；「OK」⊂「BOOKSTORE」
///     呢類短 ASCII 名巧合包含當同一商戶。
/// (5) 貼上文字：超長貼上喺幾萬字亂揀金額、交易日期一律用今日、
///     同一條訊息貼兩次入兩筆（入帳指紋隨機 UUID）、八達通增值
///     目的地唔見、金額欄位「1e30」截段變 HK$1。
final class Round10ReceiptCaptureTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components) ?? .distantPast
    }

    private func txn(
        _ createdAt: Date,
        merchant: String = "百佳",
        amountMinor: Int = 10000,
        currencyCode: String = "HKD",
        direction: TransactionDirection = .expense,
        status: TransactionStatus = .confirmed,
        fingerprint: String = UUID().uuidString,
        ledgerName: String = "個人",
        receiptPhotoData: Data? = nil
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: createdAt,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: direction,
            merchant: merchant,
            category: .supermarket,
            fingerprint: fingerprint,
            source: .manual,
            status: status,
            accountName: "信用卡",
            receiptPhotoData: receiptPhotoData
        )
        transaction.ledgerName = ledgerName
        return transaction
    }

    // MARK: - Gemini JSON 抽取（malformed）

    func testGeminiJSONWithProseBraces() {
        let reply = "好的，以下係結果 {唔係 JSON}：\n{\"merchant\":\"百佳\",\"amount\":100.00,\"currency\":\"HKD\"}\n希望幫到你 {}"
        let fields = GeminiReceiptParser.parse(reply)
        XCTAssertEqual(fields?.merchant, "百佳")
        XCTAssertEqual(fields?.amountMinor, 10000)
    }

    func testGeminiJSONFencedWithProseAndArrayWrapper() {
        let fenced = "結果如下：\n```json\n{\"merchant\":\"惠康\",\"amount\":50,\"currency\":\"HKD\"}\n```\n完"
        XCTAssertEqual(GeminiReceiptParser.parse(fenced)?.merchant, "惠康")

        let array = "[{\"merchant\":\"麥當勞\",\"amount\":68,\"currency\":\"HKD\"}]"
        XCTAssertEqual(GeminiReceiptParser.parse(array)?.amountMinor, 6800)
    }

    func testGeminiJSONSkipsNonReceiptObjectAndMerchantBraces() {
        let twoObjects = "{\"note\":\"hello\"} {\"merchant\":\"Cafe } \\\"x\\\"\",\"amount\":10,\"currency\":\"HKD\"}"
        let fields = GeminiReceiptParser.parse(twoObjects)
        XCTAssertEqual(fields?.merchant, "Cafe } \"x\"")
        XCTAssertEqual(fields?.amountMinor, 1000)
    }

    func testGeminiJSONMalformedReturnsNil() {
        XCTAssertNil(GeminiReceiptParser.parse(""))
        XCTAssertNil(GeminiReceiptParser.parse("冇 JSON"))
        XCTAssertNil(GeminiReceiptParser.parse("{\"merchant\":\"百佳\",\"amount\":100"))
        XCTAssertNil(GeminiReceiptParser.parse("{\"note\":\"只有備註\"}"))
        // 巢狀深到唔合理：唔好拖冧 parser，亦唔好拎到最入面嗰筆。
        let deep = String(repeating: "{\"a\":", count: 100)
            + "{\"merchant\":\"百佳\",\"amount\":100}"
            + String(repeating: "}", count: 100)
        XCTAssertNil(GeminiReceiptParser.parse(deep))
    }

    func testGeminiFieldTypesMalformed() {
        // bool 唔係金額：以前 true 會變 HK$1.00 草稿。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":true,"currency":"HKD"}"#)?.amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":{"value":100},"currency":"HKD"}"#)?.amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":[100],"currency":"HKD"}"#)?.amountMinor)
        // 商戶／貨幣型別唔啱：留空／預設，唔好成筆失敗。
        let fields = GeminiReceiptParser.parse(
            #"{"merchant":711,"amount":10,"currency":123,"date":true}"#)
        XCTAssertEqual(fields?.merchant, "")
        XCTAssertEqual(fields?.currencyCode, "HKD")
        XCTAssertNil(fields?.date)
    }

    func testGeminiAliasesAndUnknownValues() {
        let fields = GeminiReceiptParser.parse(
            #"{"merchant_name":"台北餐廳","total_amount":"350.00","currency_code":"TWD","payment_method":"credit card"}"#)
        XCTAssertEqual(fields?.merchant, "台北餐廳")
        XCTAssertEqual(fields?.amountMinor, 35000)
        XCTAssertEqual(fields?.currencyCode, "TWD")
        XCTAssertEqual(fields?.accountName, "信用卡")

        let unknown = GeminiReceiptParser.parse(
            #"{"merchant":"unknown","amount":10,"currency":"HKD","account":"unknown","category":"unknown"}"#)
        XCTAssertEqual(unknown?.merchant, "")
        XCTAssertNil(unknown?.accountName)
        XCTAssertNil(unknown?.category)

        let cash = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":10,"currency":"HKD","account":"cash payment"}"#)
        XCTAssertEqual(cash?.accountName, "現金")
    }

    func testGeminiHugeFieldsCapped() {
        let hugeMerchant = String(repeating: "商", count: 5000)
        let json = "{\"merchant\":\"\(hugeMerchant)\\n第二行\",\"amount\":10,\"currency\":\"HKD\"}"
        let fields = GeminiReceiptParser.parse(json)
        XCTAssertEqual(fields?.merchant.count, 120)
        XCTAssertFalse(fields?.merchant.contains("\n") ?? true)

        // 超大回覆：有效 JSON 喺頭照 parse 到，唔使成份餵 parser。
        let hugeReply = "{\"merchant\":\"百佳\",\"amount\":100,\"currency\":\"HKD\"}"
            + String(repeating: "x", count: 500_000)
        XCTAssertEqual(GeminiReceiptParser.parse(hugeReply)?.amountMinor, 10000)
    }

    // MARK: - Gemini 金額（huge／畸形字串）

    func testGeminiAmountStringStrict() {
        // 科學記數正確計／超大拒絕，唔再抽走 e 變 130。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1e30","currency":"HKD"}"#)?.amountMinor)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1.2e3","currency":"HKD"}"#)?.amountMinor, 120000)
        // 字母夾雜／多個小數點：拒絕，唔硬湊。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"12abc34","currency":"HKD"}"#)?.amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1.2.3","currency":"HKD"}"#)?.amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"12.345","currency":"HKD"}"#)?.amountMinor)
        // 全形數字＋小數點唔好變 ×100。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"１２３．４５","currency":"HKD"}"#)?.amountMinor, 12345)
        // 歐洲格式。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1.234,56","currency":"EUR"}"#)?.amountMinor, 123456)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"12,34","currency":"EUR"}"#)?.amountMinor, 1234)
        // 零小數位貨幣有小數部分唔四捨五入。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1,200.50","currency":"JPY"}"#)?.amountMinor)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"1,200.00","currency":"JPY"}"#)?.amountMinor, 1200)
    }

    func testGeminiAmountCapAndRefund() {
        // 超過一萬億 minor（港幣一百億）拒絕，同銀行訊息 parser 一致。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":20000000000,"currency":"HKD"}"#)?.amountMinor)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":"99999999999.99","currency":"HKD"}"#)?.amountMinor)
        // 負金額／括號負數＝退款，唔再當冇金額或者正數支出。
        let refund = GeminiReceiptParser.parse(
            #"{"merchant":"百佳","amount":-59.00,"currency":"HKD"}"#)
        XCTAssertEqual(refund?.amountMinor, 5900)
        XCTAssertEqual(refund?.direction, .income)
        let bracketRefund = GeminiReceiptParser.parse(
            #"{"merchant":"百佳","amount":"(59.00)","currency":"HKD"}"#)
        XCTAssertEqual(bracketRefund?.amountMinor, 5900)
        XCTAssertEqual(bracketRefund?.direction, .income)
        let explicit = GeminiReceiptParser.parse(
            #"{"merchant":"百佳","amount":59,"currency":"HKD","direction":"refund"}"#)
        XCTAssertEqual(explicit?.direction, .income)
    }

    // MARK: - Gemini 外幣／分類／日期

    func testGeminiForeignCurrenciesNotHKD() {
        let cases: [(String, String)] = [
            ("NT$", "TWD"), ("台幣", "TWD"), ("TWD", "TWD"),
            ("S$", "SGD"), ("新加坡元", "SGD"),
            ("A$", "AUD"), ("澳元", "AUD"),
            ("澳門幣", "MOP"), ("MOP", "MOP"),
            ("C$", "CAD"), ("NZ$", "NZD"), ("CHF", "CHF"),
            ("RM", "MYR"), ("馬幣", "MYR"), ("₱", "PHP"),
            ("US$", "USD"), ("HK$", "HKD"), // US$ 入面有 S$，唔好當坡幣
            ("EUR", "EUR"), ("euro", "EUR"), ("€", "EUR"), ("yen", "JPY"),
            ("KWD", "KWD") // 認唔出嘅三字母代碼保留，唔當港幣
        ]
        for (raw, expected) in cases {
            let fields = GeminiReceiptParser.parse(
                "{\"merchant\":\"x\",\"amount\":100,\"currency\":\"\(raw)\"}")
            XCTAssertEqual(fields?.currencyCode, expected, raw)
        }
        // 子字串唔算代碼：「EUROPE」唔係 EUR、「AUDI」唔係 AUD。
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":100,"currency":"EUROPE"}"#)?.currencyCode, "HKD")
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":100,"currency":"AUDI"}"#)?.currencyCode, "HKD")
    }

    func testGeminiSimplifiedCategoryAndDateSanity() {
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"餐廳","amount":100,"currency":"CNY","category":"餐饮"}"#)?.category, .dining)
        XCTAssertEqual(GeminiReceiptParser.parse(
            #"{"merchant":"商店","amount":100,"currency":"CNY","category":"购物"}"#)?.category, .shopping)

        // 荒謬日期當冇日期，唔入去統計爆炸嘅年份。
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":10,"currency":"HKD","date":"2999-12-31"}"#)?.date)
        XCTAssertNil(GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":10,"currency":"HKD","date":"1900-01-01"}"#)?.date)
        // 香港日／月／年格式同 epoch 秒。
        let dmy = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":10,"currency":"HKD","date":"10/12/2025"}"#)?.date
        XCTAssertEqual(dmy.map { calendar.component(.day, from: $0) }, 10)
        XCTAssertEqual(dmy.map { calendar.component(.month, from: $0) }, 12)
        let epoch = GeminiReceiptParser.parse(
            #"{"merchant":"x","amount":10,"currency":"HKD","date":1765000000}"#)?.date
        XCTAssertNotNil(epoch)
    }

    // MARK: - 收據配對（duplicate／排名／帳本）

    func testReceiptMatcherDedupesFingerprint() {
        let base = date(2026, 12, 12)
        let withPhoto = txn(base, fingerprint: "dup", receiptPhotoData: Data([1]))
        let withoutPhoto = txn(base, fingerprint: "dup")
        let matches = ReceiptMatcher.matches(
            merchant: "百佳", amountMinor: 10000, currencyCode: "HKD",
            date: base, in: [withPhoto, withoutPhoto])
        XCTAssertEqual(matches.count, 1)
        XCTAssertNil(matches.first?.receiptPhotoData)
    }

    func testReceiptMatcherLedgerAndCurrencyCase() {
        let base = date(2026, 12, 12)
        let mine = txn(base, currencyCode: "hkd", fingerprint: "mine", ledgerName: "個人")
        let otherLedger = txn(base, fingerprint: "other", ledgerName: "屋企")
        let matches = ReceiptMatcher.matches(
            merchant: "百佳", amountMinor: 10000, currencyCode: "HKD",
            date: base, ledgerName: "個人", in: [otherLedger, mine])
        XCTAssertEqual(matches.map { $0.fingerprint }, ["mine"])
    }

    func testReceiptMatcherRankingUnknownAndPhoto() {
        let base = date(2026, 12, 12)
        // 未知商戶候選就算日期最接近，都排喺相近商戶之後。
        let unknown = txn(base, merchant: "未知商戶", fingerprint: "unknown")
        let similar = txn(base.addingTimeInterval(2 * 86_400),
                          merchant: "百佳超市", fingerprint: "similar")
        let matches = ReceiptMatcher.matches(
            merchant: "百佳", amountMinor: 10000, currencyCode: "HKD",
            date: base, in: [unknown, similar])
        XCTAssertEqual(matches.map { $0.fingerprint }, ["similar", "unknown"])

        // 同級：未有收據相行先，就算已有相嗰筆日期近啲。
        let hasPhoto = txn(base, fingerprint: "has-photo", receiptPhotoData: Data([1]))
        let noPhoto = txn(base.addingTimeInterval(86_400), fingerprint: "no-photo")
        let photoMatches = ReceiptMatcher.matches(
            merchant: "百佳", amountMinor: 10000, currencyCode: "HKD",
            date: base, in: [hasPhoto, noPhoto])
        XCTAssertEqual(photoMatches.map { $0.fingerprint }, ["no-photo", "has-photo"])
    }

    func testMerchantsSimilarShortASCIINotCoincidence() {
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("OK", "BOOKSTORE"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("OK", "OK便利店"))
        XCTAssertFalse(DuplicateDetector.merchantsSimilar("MTR", "SMTRADING"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("茶餐廳", "冰室茶餐廳有限公司"))
        XCTAssertTrue(DuplicateDetector.merchantsSimilar("超市", "百佳超市集團"))
    }

    func testDuplicateDetectorUnknownAndDedupe() {
        let base = date(2026, 12, 12)
        let unknownA = txn(base, merchant: "未知商戶", fingerprint: "ua")
        let unknownB = txn(base, merchant: "未知商戶", fingerprint: "ub")
        XCTAssertTrue(DuplicateDetector.suspectedDuplicates(
            merchant: "未知商戶", amountMinor: 10000, date: base,
            in: [unknownA, unknownB]).isEmpty)

        let dup1 = txn(base, fingerprint: "same")
        let dup2 = txn(base, fingerprint: "same")
        let found = DuplicateDetector.suspectedDuplicates(
            merchant: "百佳", amountMinor: 10000, date: base,
            currencyCode: "hkd", direction: .expense, in: [dup1, dup2])
        XCTAssertEqual(found.count, 1)
    }

    // MARK: - 貼上文字（外幣／超長／日期）

    func testPasteForeignCurrencies() {
        let cases: [(String, Int, String)] = [
            ("於台北餐廳簽賬 NT$350.00", 35000, "TWD"),
            ("付款成功 SGD 50.00，商戶：新加坡餐廳", 5000, "SGD"),
            ("A$20.00 purchase at Sydney Cafe", 2000, "AUD"),
            ("澳門幣 100.00 付款成功，商戶：澳門餐廳", 10000, "MOP"),
            ("RM 50.00 付款成功，商戶：吉隆坡餐廳", 5000, "MYR"),
            ("350台幣付款成功，商戶：台北餐廳", 35000, "TWD"),
            ("S$12.50 付款成功，商戶：新加坡咖啡店", 1250, "SGD")
        ]
        for (message, amountMinor, currencyCode) in cases {
            guard case .transaction(let parsed) = BankMessageParser.parse(message) else {
                XCTFail("應該解析到交易：\(message)")
                continue
            }
            XCTAssertEqual(parsed.amountMinor, amountMinor, message)
            XCTAssertEqual(parsed.currencyCode, currencyCode, message)
        }
    }

    func testParseAmountStringForeignAndScientific() {
        XCTAssertEqual(BankMessageParser.parseAmountString("NT$350")?.currencyCode, "TWD")
        XCTAssertEqual(BankMessageParser.parseAmountString("NT$350")?.amountMinor, 35000)
        XCTAssertEqual(BankMessageParser.parseAmountString("S$50")?.currencyCode, "SGD")
        XCTAssertEqual(BankMessageParser.parseAmountString("澳門幣 100")?.currencyCode, "MOP")
        XCTAssertEqual(BankMessageParser.parseAmountString("US$19.99")?.currencyCode, "USD")
        // 科學記數唔截段誤讀做 HK$1。
        XCTAssertNil(BankMessageParser.parseAmountString("1e30"))
        XCTAssertNil(BankMessageParser.parseAmountString("1e3"))
        XCTAssertNil(BankMessageParser.parseAmountString(String(repeating: "9", count: 500)))
    }

    func testPasteTooLongIgnoredAndBlocksFallback() {
        let huge = String(repeating: "簽賬 HKD 100.00，商戶：百佳。", count: 2000)
        XCTAssertGreaterThan(huge.count, 20_000)
        let detailed = BankMessageParser.parseDetailed(huge)
        guard case .ignored = detailed.result else {
            XCTFail("超長貼上應該忽略")
            return
        }
        XCTAssertEqual(detailed.ignoreKind, .tooLong)
        XCTAssertTrue(detailed.ignoreKind?.blocksAmountFallback ?? false)
    }

    func testPastedTextDateExtraction() {
        let now = date(2026, 12, 13)
        let withTime = PastedTextDateParser.extractDate(
            from: "2026-12-10 13:30 於百佳簽賬 HKD 100.00", now: now)
        XCTAssertEqual(withTime.map { calendar.component(.day, from: $0) }, 10)
        XCTAssertEqual(withTime.map { calendar.component(.hour, from: $0) }, 13)

        let dmy = PastedTextDateParser.extractDate(
            from: "10/12/2026 簽賬 HKD 100.00", now: now)
        XCTAssertEqual(dmy.map { calendar.component(.month, from: $0) }, 12)
        XCTAssertEqual(dmy.map { calendar.component(.day, from: $0) }, 10)

        // 到期日唔係交易日期；後面分句嘅真日期照拎。
        let dueThenTxn = PastedTextDateParser.extractDate(
            from: "還款到期日 2026-12-20，於2026-12-10簽賬 HKD 100.00", now: now)
        XCTAssertEqual(dueThenTxn.map { calendar.component(.day, from: $0) }, 10)
        XCTAssertNil(PastedTextDateParser.extractDate(
            from: "還款到期日 2026-12-20，應繳 HKD 100.00", now: now))

        // 2 月 30 日唔存在；未來太遠唔用。
        XCTAssertNil(PastedTextDateParser.extractDate(
            from: "2026-02-30 簽賬 HKD 100.00", now: now))
        XCTAssertNil(PastedTextDateParser.extractDate(
            from: "2027-06-01 簽賬 HKD 100.00", now: now))
        XCTAssertNil(PastedTextDateParser.extractDate(
            from: "冇日期簽賬 HKD 100.00", now: now))
    }
}
