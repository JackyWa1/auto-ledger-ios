import XCTest
@testable import AutoLedgerHK

/// 所有範例訊息都係合成嘅，唔係真實銀行訊息，唔含任何個人資料。
final class BankMessageParserTests: XCTestCase {

    private func parsed(_ message: String, file: StaticString = #filePath, line: UInt = #line) -> ParsedTransaction {
        switch BankMessageParser.parse(message) {
            case .transaction(let transaction):
            return transaction
            case .ignored(let reason):
            XCTFail("預期成功解析，但被忽略：\(reason)", file: file, line: line)
            // XCTFail 之後仍然要回傳一個值俾 compiler。
            return ParsedTransaction(
            amountMinor: 0,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "",
            category: .other,
            cardLast4: nil,
            needsReview: true,
            reviewReasons: [reason],
            fingerprint: ""
        )
        }
    }

    func testSupermarketExpenseIgnoresBalance() {
        let result = parsed("【合成範例】閣下信用卡(尾1234)於百佳簽賬 HKD 342.50，結餘 HKD 12,345.67")
        XCTAssertEqual(result.amountMinor, 34250)
        XCTAssertEqual(result.currencyCode, "HKD")
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "百佳")
        XCTAssertEqual(result.category, .supermarket)
        XCTAssertEqual(result.cardLast4, "1234")
        XCTAssertFalse(result.needsReview)
    }

    func testIncomeSalary() {
        let result = parsed("【合成範例】閣下戶口已存入薪金 HKD 25,000.00，結餘 HKD 40,000.00")
        XCTAssertEqual(result.amountMinor, 2_500_000)
        XCTAssertEqual(result.direction, .income)
        // 冇商戶名，應該標記待確認。
        XCTAssertTrue(result.needsReview)
    }

    func testOTPIgnored() {
        let result = BankMessageParser.parse("【合成範例】你的一次性密碼是 123456，切勿向任何人透露。")
        guard case .ignored = result else {
            return XCTFail("驗證碼訊息應該被忽略")
        }
    }

    func testPromotionIgnored() {
        let result = BankMessageParser.parse("【合成範例】推廣優惠：立即申請信用卡，迎新獎賞高達 HKD 800！")
        guard case .ignored = result else {
            return XCTFail("推廣訊息應該被忽略")
        }
    }

    func testForeignCurrencyExpense() {
        let result = parsed("【合成範例】Your card ending 9876 was charged USD 19.99 at NETFLIX.COM. Available balance USD 500.00")
        XCTAssertEqual(result.amountMinor, 1999)
        XCTAssertEqual(result.currencyCode, "USD")
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.category, .subscription)
        XCTAssertEqual(result.cardLast4, "9876")
    }

    func testOctopusMTRTransport() {
        let result = parsed("【合成範例】八達通於港鐵站扣賬 HK$12.50")
        XCTAssertEqual(result.amountMinor, 1250)
        XCTAssertEqual(result.currencyCode, "HKD")
        XCTAssertEqual(result.category, .transport)
    }

    func testSupermarketDollarSign() {
        let result = parsed("【合成範例】閣下於惠康付款 $88.20")
        XCTAssertEqual(result.amountMinor, 8820)
        XCTAssertEqual(result.currencyCode, "HKD")
        XCTAssertEqual(result.merchant, "惠康")
        XCTAssertEqual(result.category, .supermarket)
    }

    func testRefundIsIncome() {
        let result = parsed("【合成範例】商戶：莎莎 已退款 HKD 199.00 入閣下信用卡(尾1234)")
        XCTAssertEqual(result.amountMinor, 19900)
        XCTAssertEqual(result.direction, .income)
        XCTAssertEqual(result.merchant, "莎莎")
    }

    func testJapaneseYenNoMinorUnits() {
        let result = parsed("【合成範例】閣下於東京購物簽賬 JPY 12,000")
        XCTAssertEqual(result.amountMinor, 12000)
        XCTAssertEqual(result.currencyCode, "JPY")
    }

    func testBalanceOnlyIgnored() {
        let result = BankMessageParser.parse("【合成範例】閣下戶口結餘 HKD 40,000.00")
        guard case .ignored = result else {
            return XCTFail("純結餘通知應該被忽略")
        }
    }

    func testInferAccountName() {
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "Octopus", message: "扣賬 HK$12.50"), "八達通")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "Mox", message: "簽賬 HKD 100"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "WeChat Pay 付款 HKD 50"), "WeChat Pay")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "微信支付 HKD 50"), "WeChat Pay")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "信用卡簽賬 HKD 100"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: nil, message: "付款 HKD 100"), "現金")
    }

    func testFingerprintStableAndDistinct() {
        let a = BankMessageParser.fingerprint(for: "簽賬 HKD 100")
        let b = BankMessageParser.fingerprint(for: "簽賬 HKD 100")
        let c = BankMessageParser.fingerprint(for: "簽賬 HKD 101")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    // MARK: - v3 捷徑「記錄交易」

    func testParseAmountStringHKD() {
        let result = BankMessageParser.parseAmountString("HK$12.50")
        XCTAssertEqual(result?.amountMinor, 1250)
        XCTAssertEqual(result?.currencyCode, "HKD")
    }

    func testParseAmountStringPlainNumberDefaultsHKD() {
        let result = BankMessageParser.parseAmountString("342.5")
        XCTAssertEqual(result?.amountMinor, 34250)
        XCTAssertEqual(result?.currencyCode, "HKD")
    }

    func testParseAmountStringCNYAndYenJPY() {
        // v4.1.6：¥ / ￥ 改做 JPY（同 parse() 嘅 normalizeCurrency 一致）；
        // CNY 只喺明確寫 CNY／RMB／人民幣嗰陣先判。
        // 舊期望「¥88.00 → CNY 8800」已按新規則改做 JPY 88（日圓冇小數位）。
        let yen = BankMessageParser.parseAmountString("¥88.00")
        XCTAssertEqual(yen?.amountMinor, 88)
        XCTAssertEqual(yen?.currencyCode, "JPY")
        let fullWidthYen = BankMessageParser.parseAmountString("￥1,200")
        XCTAssertEqual(fullWidthYen?.amountMinor, 1200)
        XCTAssertEqual(fullWidthYen?.currencyCode, "JPY")
        let cny = BankMessageParser.parseAmountString("CNY 88.00")
        XCTAssertEqual(cny?.amountMinor, 8800)
        XCTAssertEqual(cny?.currencyCode, "CNY")
        let rmb = BankMessageParser.parseAmountString("RMB 1,200.00")
        XCTAssertEqual(rmb?.amountMinor, 120000)
        XCTAssertEqual(rmb?.currencyCode, "CNY")
    }

    func testParseAmountStringInvalid() {
        XCTAssertNil(BankMessageParser.parseAmountString(""))
        XCTAssertNil(BankMessageParser.parseAmountString("冇金額"))
        XCTAssertNil(BankMessageParser.parseAmountString("HKD 0"))
    }

    func testCombinedNotificationTextParses() {
        // 模擬通知自動化傳入嘅 Title + Body 合併文字（合成範例）。
        let combined = "Mox\n你喺百佳消費咗 HKD 342.50"
        let result = parsed(combined)
        XCTAssertEqual(result.amountMinor, 34250)
        XCTAssertEqual(result.currencyCode, "HKD")
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "百佳")
        XCTAssertEqual(result.category, .supermarket)
    }

    func testCategoryAndIncomeHelpers() {
        XCTAssertEqual(BankMessageParser.category(merchant: "港鐵", message: ""), .transport)
        XCTAssertEqual(BankMessageParser.category(merchant: "麥當勞", message: ""), .dining)
        XCTAssertTrue(BankMessageParser.looksLikeIncome("收到退款 HKD 50"))
        XCTAssertFalse(BankMessageParser.looksLikeIncome("消費 HKD 50"))
    }

    func testCardLast4FromCardText() {
        XCTAssertEqual(BankMessageParser.cardLast4(fromCardText: "八達通 •••• 1234"), "1234")
        XCTAssertEqual(BankMessageParser.cardLast4(fromCardText: "Mox Card 9876"), "9876")
        XCTAssertNil(BankMessageParser.cardLast4(fromCardText: "八達通"))
    }

    func testInferAccountNameV3Apps() {
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "BOCHK", message: "簽賬 HKD 100"), "銀行")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "恒生", message: "簽賬 HKD 100"), "銀行")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "銀包", message: "付款 HKD 100"), "信用卡")
        XCTAssertEqual(BankMessageParser.inferAccountName(sender: "AlipayHK", message: "付款 HKD 100"), "AlipayHK")
    }

    func testExchangeRateConversion() {
        XCTAssertEqual(FeatureStore.hkdEquivalent(amountMinor: 10000, currencyCode: "HKD"), 10000)
        XCTAssertGreaterThan(FeatureStore.hkdEquivalent(amountMinor: 10000, currencyCode: "USD"), 70000)
    }

    func testLocalAIAnswerPending() {
        // v4.1.5：答案跟語言切換，測試要明確指定語言，唔可以靠 runner 嘅系統語言
        //（GitHub runner 係 en_US，預設會行英文分支，答案入面就冇「0 筆」）。
        FeatureStore.appLanguage = "zh-Hant"
        let zhAnswer = LocalAIAnswer.answer(question: "有幾多待確認", transactions: [])
        XCTAssertTrue(zhAnswer.contains("0 筆"))
        FeatureStore.appLanguage = "en"
        let enAnswer = LocalAIAnswer.answer(question: "how many pending", transactions: [])
        XCTAssertTrue(enAnswer.contains("0 pending"))
        FeatureStore.appLanguage = "system"
    }

    func testCategoryLearningRoundTrip() {
        FeatureStore.learn(merchant: "測試商戶XYZ", categoryRaw: "餐飲", accountName: "信用卡")
        let learned = FeatureStore.learned(for: "測試商戶XYZ")
        XCTAssertEqual(learned?.categoryRaw, "餐飲")
        XCTAssertEqual(learned?.accountName, "信用卡")
    }

    // MARK: - v4.1.6

    // 規則 1：OTP 誤判 — footer 行刪走之後，真交易唔會消失。

    func testOTPTransactionWithFooterLineParses() {
        // footer 喺獨立一行，真交易要照常解析。
        let result = parsed("【合成範例】閣下信用卡於百佳簽賬 HKD 342.50\n切勿向任何人透露驗證碼")
        XCTAssertEqual(result.amountMinor, 34250)
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "百佳")
        XCTAssertEqual(result.category, .supermarket)
        XCTAssertFalse(result.needsReview)
    }

    func testOTPShortCodeWithoutTransactionIgnored() {
        // 邊界：4 位驗證碼＋驗證碼字眼＋冇交易關鍵字 → 忽略。
        let result = BankMessageParser.parse("【合成範例】你的一次性密碼是 1234，請勿向任何人透露。")
        guard case .ignored = result else {
            return XCTFail("4 位驗證碼訊息應該被忽略")
        }
    }

    func testOTPCodeWithTransactionKeywordParses() {
        // 有驗證碼字眼＋6 位碼，但同時有交易關鍵字＋金額 → 當交易解析，唔可以消失。
        let result = parsed("【合成範例】你的一次性密碼是 123456，閣下於百佳簽賬 HKD 100.00")
        XCTAssertEqual(result.amountMinor, 10000)
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "百佳")
    }

    func testTransactionWithFooterOnSameLineParses() {
        // 邊界：footer 同交易喺同一行，footer 部分刪走，前面交易內容保留。
        let result = parsed("【合成範例】閣下於百佳簽賬 HKD 50.00，切勿向任何人透露")
        XCTAssertEqual(result.amountMinor, 5000)
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "百佳")
    }

    // 規則 2：還款／增值當轉賬，唔再當支出。

    func testRepaymentIsTransfer() {
        let result = parsed("【合成範例】閣下信用卡還款 HKD 5,000.00")
        XCTAssertEqual(result.amountMinor, 500000)
        XCTAssertEqual(result.direction, .transfer)
        XCTAssertTrue(result.needsReview)
    }

    func testOctopusTopUpIsTransfer() {
        let result = parsed("【合成範例】八達通增值 HKD 500.00")
        XCTAssertEqual(result.amountMinor, 50000)
        XCTAssertEqual(result.direction, .transfer)
        XCTAssertEqual(result.merchant, "八達通")
        XCTAssertTrue(result.needsReview)
    }

    // 規則 3：轉賬方向 — 離金額最近嘅方向詞決定。

    func testDirectionNearestExpenseWins() {
        // 收入詞（收到／退款）喺遠處，支出詞（消費）貼住金額 → 支出。
        let result = parsed("【合成範例】閣下已收到退款通知，請注意，閣下於百佳消費 HKD 100.00")
        XCTAssertEqual(result.amountMinor, 10000)
        XCTAssertEqual(result.direction, .expense)
        XCTAssertFalse(result.needsReview)
    }

    func testDirectionNearestIncomeWins() {
        // 支出詞（消費）喺遠處，收入詞（退款）貼住金額 → 收入。
        let result = parsed("【合成範例】閣下於百佳消費咗好多嘢，之後商戶退款 HKD 100.00 入閣下戶口")
        XCTAssertEqual(result.amountMinor, 10000)
        XCTAssertEqual(result.direction, .income)
    }

    func testDirectionTieIsTransferAmbiguous() {
        // 邊界：消費同退款離金額距離相差少過 10 個字符 → 轉賬＋待確認。
        let result = parsed("【合成範例】消費退款 HKD 100.00")
        XCTAssertEqual(result.amountMinor, 10000)
        XCTAssertEqual(result.direction, .transfer)
        XCTAssertTrue(result.needsReview)
    }

    func testDirectionNoKeywordIsTransferAmbiguous() {
        // 邊界：80 個字符內完全冇方向詞 → 轉賬＋待確認，唔再預設支出。
        let result = parsed("【合成範例】閣下戶口 HKD 100.00")
        XCTAssertEqual(result.amountMinor, 10000)
        XCTAssertEqual(result.direction, .transfer)
        XCTAssertTrue(result.needsReview)
    }

    // 規則 4：¥ 統一做 JPY。

    func testParseAmountStringYenIsJPY() {
        let yen = BankMessageParser.parseAmountString("¥88.00")
        XCTAssertEqual(yen?.amountMinor, 88)
        XCTAssertEqual(yen?.currencyCode, "JPY")
        let fullWidthYen = BankMessageParser.parseAmountString("￥1,200")
        XCTAssertEqual(fullWidthYen?.amountMinor, 1200)
        XCTAssertEqual(fullWidthYen?.currencyCode, "JPY")
    }

    func testYenSignInMessageIsJPY() {
        let result = parsed("【合成範例】閣下簽賬 ¥1,200")
        XCTAssertEqual(result.amountMinor, 1200)
        XCTAssertEqual(result.currencyCode, "JPY")
        XCTAssertEqual(result.direction, .expense)
    }

    // 規則 5：八達通商戶優先分類。

    func testMcDonaldsWithOctopusIsDining() {
        // 麥當勞用八達通付款：商戶表飲食行先，唔可以變交通。
        let result = parsed("【合成範例】閣下以八達通於麥當勞付款 HKD 68.00")
        XCTAssertEqual(result.amountMinor, 6800)
        XCTAssertEqual(result.merchant, "麥當勞")
        XCTAssertEqual(result.category, .dining)
    }

    func testMerchantTableBeatsMessageKeywords() {
        // 邊界：商戶係麥當勞（飲食），就算訊息入面有港鐵都唔可以變交通。
        let result = parsed("【合成範例】閣下於麥當勞付款 HKD 68.00，港鐵站內分店")
        XCTAssertEqual(result.merchant, "麥當勞")
        XCTAssertEqual(result.category, .dining)
    }

    func testFallbackStripsPaymentMethodWords() {
        // 商戶表搵唔到（某餐廳），全文規則嗰陣要剔走八達通，
        // 剩低「餐廳」先決定到飲食，唔可以因為八達通變交通。
        let result = parsed("【合成範例】閣下以八達通於某餐廳付款 HKD 100.00")
        XCTAssertEqual(result.amountMinor, 10000)
        XCTAssertEqual(result.merchant, "某餐廳")
        XCTAssertEqual(result.category, .dining)
    }

    func testOctopusOnlyMessageDefaultsTransport() {
        // 得八達通、冇商戶名：預設交通，等用戶喺待確認改。
        let result = parsed("【合成範例】八達通扣賬 HK$12.50")
        XCTAssertEqual(result.amountMinor, 1250)
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.category, .transport)
    }

    // 規則 6：商戶抽取 — 按訊息入面最早出現位置揀。

    func testExtractMerchantEarliestPositionWins() {
        // 麥當勞喺訊息入面先出現，八達通後出現：舊 list 順序會揀錯八達通，
        // 最早位置要揀麥當勞。
        let result = parsed("麥當勞 八達通 消費 HKD 68.00")
        XCTAssertEqual(result.merchant, "麥當勞")
        XCTAssertEqual(result.category, .dining)
    }

    // 規則 7：中文數字解析器。

    func testParseChineseAmountExamples() {
        XCTAssertEqual(BankMessageParser.parseChineseAmount("六十蚊"), 6000)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("一百蚊"), 10000)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("十二蚊五毫"), 1250)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("三百四十五蚊六毫"), 34560)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("兩千蚊"), 200000)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("一萬二千三百四十五蚊"), 1234500)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("60蚊"), 6000)
    }

    func testParseChineseAmountBoundaries() {
        // 邊界：單字「十」、毫＋仙、搵第一個金額、搵唔到回 nil。
        XCTAssertEqual(BankMessageParser.parseChineseAmount("十蚊"), 1000)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("一蚊五仙"), 105)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("六十蚊同三十蚊"), 6000)
        XCTAssertEqual(BankMessageParser.parseChineseAmount("六十點五蚊"), 6050)
        XCTAssertNil(BankMessageParser.parseChineseAmount(""))
        XCTAssertNil(BankMessageParser.parseChineseAmount("冇金額"))
        XCTAssertNil(BankMessageParser.parseChineseAmount("今日天氣好好"))
        XCTAssertNil(BankMessageParser.parseChineseAmount("零蚊"))
    }

    // MARK: - v4.1.8 推廣訊息過濾

    func testPromo3SupremeIgnored() {
        // Wong 2026-12-11 報告嘅 3SUPREME 廣告（姓名已遮）：禮遇／價值高達／
        // 優惠期／條款及細則／親臨門市／數量有限／送完即止／查詢…取消 footer／
        // bit.ly 全部齊，冇強交易字眼，唔可以入待確認。
        let message = """
        親愛的MR X：
        🎅佳節未至，禮遇率先呈獻！3SUPREME為你準備節日數據GB賞🎁，選用精選5G 計劃每月送多12GB內地及澳門數據（首12個月），價值高達$2,880💰❗無論留港歡度佳節或北上暢遊，隨時隨地自在連繫✨。
        🎄更有外遊禮遇：
        🎁上指定Plan送24程跨境巴車票* 💰價值高達$7,200❗
        🎁「世界PLAN」玩盡全世界兼送台北來回機票✈️
        現晉升至3SUPREME更可享私人助理服務及多項非凡體驗！
        📍親臨門市查詢：尖沙咀金馬倫道14A號
        📍更多禮遇詳情： https://bit.ly/4l2pDk0
        優惠期至2026年12月31日。須簽指定合約。於指定地區及網絡使用。*只適用於指定路線及時段。數量有限，售/送完即止。受條款及細則約束。
        和記電話有限公司|青衣長輝路99號和記電訊大廈
        [查詢：1033 | 取消：21864818]
        """
        let result = BankMessageParser.parse(message)
        guard case .ignored = result else {
            return XCTFail("3SUPREME 推廣訊息應該被忽略，唔入待確認")
        }
    }

    func testPromoPriceClaimIgnored() {
        // 價錢宣稱（原價／低至／只需）＋優惠碼，冇強交易字眼 → 忽略。
        let result = BankMessageParser.parse("【合成範例】限時優惠：原價 $1,999，低至 $999，只需輸入優惠碼 SALE50，立即選購！")
        guard case .ignored = result else {
            return XCTFail("價錢宣稱推廣訊息應該被忽略")
        }
    }

    func testPromoOptOutFooterIgnored() {
        // 「查詢…取消」opt-out footer 本身就係推廣訊號。
        let result = BankMessageParser.parse("【合成範例】精選計劃每月 $88，詳情 bit.ly/example [查詢：1000 | 取消：2000]")
        guard case .ignored = result else {
            return XCTFail("有查詢／取消 footer 嘅推廣訊息應該被忽略")
        }
    }

    func testRealReceiptWithPromoWordingStillImports() {
        // 真收據寫住「優惠」但有強交易字眼（付款成功）→ 照常入帳，唔好誤殺。
        let result = parsed("【合成範例】閣下於惠康付款成功 HKD 88.20，已享會員優惠，結餘 HKD 1,000.00")
        XCTAssertEqual(result.amountMinor, 8820)
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "惠康")
    }

    func testRealCardChargeWithDiscountStillImports() {
        // 簽賬係強交易字眼，就算訊息提折扣都要入帳。
        let result = parsed("【合成範例】閣下信用卡(尾1234)於百佳簽賬 HKD 342.50（已扣減折扣），結餘 HKD 12,345.67")
        XCTAssertEqual(result.amountMinor, 34250)
        XCTAssertEqual(result.direction, .expense)
        XCTAssertEqual(result.merchant, "百佳")
    }

    // MARK: - v4.1.19 Mox 推廣誤判（Wong 2026-12-12 截圖）

    func testMoxKeetaPromoIgnored() {
        // 原始訊息照錄：「用 Mox Card 簽賬」係推廣叫人去簽，
        // 唔係真交易；消費滿門檻 HKD100 唔可以入做 Keeta 支出。
        let message = "[Mox四維賺] 做聖誕 party 搞手都可以好輕鬆！ Keeta 消費滿 HKD100 賺 HKD20 現金回贈 歡聚聖誕，美食直送！立即開 Mox app 登記 Mox 四維賺，「參加」優惠後用 Mox Card 簽賬，邊食邊賺！受條款及細則約束。借定唔借？還得到先好借！"
        guard case .ignored = BankMessageParser.parse(message) else {
            return XCTFail("Mox Keeta 推廣訊息應該被忽略，唔入待確認")
        }
    }

    func testPromoVariantsWithGenericChargeWordingIgnored() {
        let promos = [
            "消費滿 HKD500 賺 HKD50 現金回贈，立即登記參加優惠，用信用卡簽賬即享！受條款約束。",
            "立即登記：於指定商戶消費滿 $200 回贈 $20，參加優惠後簽賬，借定唔借？還得到先好借！",
            "[銀行推廣] Foodpanda 消費滿 HKD150 賺 HKD30 回贈，立即參加，優惠受條款及細則約束。"
        ]
        for promo in promos {
            guard case .ignored = BankMessageParser.parse(promo) else {
                return XCTFail("推廣變體應該被忽略：\(promo)")
            }
        }
    }

    func testRealKeetaPaymentStillImports() {
        // 真 Keeta 付款：明確完成字眼贏推廣字眼。
        let paid = parsed("Keeta 付款成功 HKD 128.50，已享優惠，商戶：Keeta")
        XCTAssertEqual(paid.amountMinor, 12850)
        XCTAssertEqual(paid.direction, .expense)
        // Mox 真消費通知（冇推廣訊號）。
        let mox = parsed("你喺 Keeta 消費咗 HKD 96.00")
        XCTAssertEqual(mox.amountMinor, 9600)
        XCTAssertEqual(mox.direction, .expense)
        // 真簽賬提一句回贈（得一組推廣訊號）唔好誤殺。
        let charge = parsed("閣下信用卡(尾1234)於 Keeta 簽賬 HKD 110.00，可享現金回贈")
        XCTAssertEqual(charge.amountMinor, 11000)
        XCTAssertEqual(charge.direction, .expense)
    }

    func testDirectionGuardRegressions() {
        // 「將獲」回贈同「可享」一樣係未入賬優惠，簽賬金額照舊支出。
        let charge = parsed("閣下信用卡(尾1234)於 Keeta 簽賬 HKD 110.00，將獲現金回贈")
        XCTAssertEqual(charge.amountMinor, 11000)
        XCTAssertEqual(charge.direction, .expense)
        // 真回贈入賬照舊收入，唔俾方向守衛拗走。
        let cashback = parsed("現金回贈 HKD 50.00 已入賬")
        XCTAssertEqual(cashback.amountMinor, 5000)
        XCTAssertEqual(cashback.direction, .income)
        // 簡寫收入（消費券／客戶已付款）唔俾最近支出詞守衛拗走。
        let voucher = parsed("消費券 HKD 500.00")
        XCTAssertEqual(voucher.amountMinor, 50000)
        XCTAssertEqual(voucher.direction, .income)
        let clientPaid = parsed("客戶已付款 HKD 5,000.00，設計費")
        XCTAssertEqual(clientPaid.amountMinor, 500000)
        XCTAssertEqual(clientPaid.direction, .income)
        // 泛稱「花紅」同「薪金」一樣唔係僱主名，冇僱主標籤要待確認；
        // 有僱主名就唔使。
        let bonus = parsed("【合成範例】閣下戶口已存入花紅 HKD 10,000.00，結餘 HKD 40,000.00")
        XCTAssertEqual(bonus.direction, .income)
        XCTAssertTrue(bonus.needsReview)
        let salary = parsed("僱主：ABC有限公司\n薪金入賬 HKD 31,000.00")
        XCTAssertEqual(salary.direction, .income)
        XCTAssertEqual(salary.merchant, "ABC有限公司")
        XCTAssertFalse(salary.needsReview)
    }

    // MARK: - Round145 corpus18

    func testRound145PendingNoticesIgnored() {
        // 申請退款等批核／年費已豁免／指示已提交等待處理／
        // 支票存入待結算／自動增值設定／自動轉賬指示設立，
        // 錢未郁唔入帳；OTP 夾金額冇完成字眼一樣忽略。
        let notices = [
            "你已向商戶申請退款 HKD 268.00，等待商戶批核",
            "信用卡年費 HKD 1,800.00 已豁免，毋須繳付",
            "政府差餉寬減 HKD 1,000.00 已抵扣應繳差餉，毋須付款",
            "轉賬指示已提交 HKD 9,000.00，等待處理",
            "支票已存入，金額 HKD 15,000.00，待銀行結算後入賬",
            "你嘅八達通自動增值金額為 HKD 250.00，餘額不足時將自動增值",
            "自動轉賬指示已設立，每月繳付電費，上限 HKD 2,000.00",
            "驗證碼 483920，交易金額 HKD 1,299.00，請勿向任何人透露",
            "OTP: 731204 for payment of HKD 2,480.00. Do not share."
        ]
        for notice in notices {
            guard case .ignored = BankMessageParser.parse(notice) else {
                return XCTFail("錢未郁通知應該被忽略：\(notice)")
            }
        }
        // control：真完成唔俾守衛吞。
        let refund = parsed("商戶已退款 HKD 268.00 至你的信用卡")
        XCTAssertEqual(refund.amountMinor, 26800)
        XCTAssertEqual(refund.direction, .income)
        let fee = parsed("年費 HKD 1,800.00 已扣除，其後獲豁免退回 HKD 1,800.00 將於下月入賬")
        XCTAssertEqual(fee.amountMinor, 180000)
        XCTAssertEqual(fee.direction, .expense)
        let cheque = parsed("支票 HKD 8,000.00 已兌現並存入你的戶口")
        XCTAssertEqual(cheque.amountMinor, 800000)
        XCTAssertEqual(cheque.direction, .income)
    }

    func testRound145AmountSelection() {
        // 優惠減／手續費／原交易金額唔係入帳額；合共扣除／
        // 已付款嗰截先係。
        let takeaway = parsed("外賣訂單 HKD 156.00，平台優惠減 HKD 30.00，你已付款 HKD 126.00")
        XCTAssertEqual(takeaway.amountMinor, 12600)
        XCTAssertEqual(takeaway.direction, .expense)
        let atm = parsed("提款 HKD 2,000.00 成功，提款手續費 HKD 15.00 已另行扣除，合共扣除 HKD 2,015.00")
        XCTAssertEqual(atm.amountMinor, 201500)
        let refund = parsed("退款 HKD 199.00 已退回信用卡，原交易金額 HKD 599.00")
        XCTAssertEqual(refund.amountMinor, 19900)
        XCTAssertEqual(refund.direction, .income)
        let wire = parsed("電匯匯款 USD 1,000.00 已匯出，手續費 USD 25.00 另計，合共扣除 USD 1,025.00")
        XCTAssertEqual(wire.amountMinor, 102500)
        XCTAssertEqual(wire.currencyCode, "USD")
        // 賬單全數自動繳付夾最低還款額照入（還款轉賬）。
        let bill = parsed("賬單總額 HKD 1,240.00，最低還款額 HKD 62.00，已自動繳付全數 HKD 1,240.00")
        XCTAssertEqual(bill.amountMinor, 124000)
        XCTAssertEqual(bill.direction, .transfer)
    }

    func testRound145DirectionAndChineseNumerals() {
        // 薪金實收淨額係收入；消費券付款係支出；海外簽賬
        // 兌換結算係支出唔係唱錢轉賬。
        let salary = parsed("薪金 HKD 42,500.00 已入賬，扣除強積金 HKD 1,500.00 及稅款 HKD 2,000.00，實收 HKD 39,000.00")
        XCTAssertEqual(salary.amountMinor, 3900000)
        XCTAssertEqual(salary.direction, .income)
        let voucher = parsed("你使用消費券付款 HKD 350.00 成功")
        XCTAssertEqual(voucher.amountMinor, 35000)
        XCTAssertEqual(voucher.direction, .expense)
        let overseas = parsed("海外簽賬 USD 50.00，兌換金額 HKD 390.00，另收跨境手續費 HKD 7.80，總扣除 HKD 397.80")
        XCTAssertEqual(overseas.amountMinor, 39780)
        XCTAssertEqual(overseas.direction, .expense)
        // 外幣中文數字前綴。
        let cny = parsed("人民幣二百元已付款成功")
        XCTAssertEqual(cny.amountMinor, 20000)
        XCTAssertEqual(cny.currencyCode, "CNY")
        XCTAssertEqual(cny.direction, .expense)
    }

    // MARK: - Round149 corpus19

    func testRound149PendingNoticesIgnored() {
        // 待結算／試用將結束其後收費／自動轉賬退回未能扣除／
        // 要求付款／單位價格／限額更改／申請已接獲／處理中／
        // 積分相當於將到賬／結餘提示／定期利率推廣，錢未郁。
        let notices = [
            "你的信用卡有一筆待結算交易 HKD 456.00，商戶：KEETA，結算後將正式入賬",
            "試用期將於明日結束，其後每月收費 HKD 98.00，如需取消請於今日辦理",
            "自動轉賬退回：電費 HKD 612.40 因戶口結餘不足未能扣除，已退回指示",
            "朋友向你要求付款 HKD 450.00，備註：夾份買禮物，撳連結付款",
            "強積金基金單位價格 HKD 18.42，你的強積金結餘 HKD 312,450.00",
            "信用限額已提升至 HKD 120,000.00，即時生效",
            "提款限額已更改為每日 HKD 20,000.00",
            "停車場月租 HKD 3,200.00 申請已接獲，批核後將通知繳費",
            "交易處理中：付款 HKD 128.00 正在處理，完成後會通知你",
            "你已賺取 12,800 積分，相當於 HKD 51.20，積分將於月底到賬",
            "戶口結餘提示：你的戶口結餘為 HKD 1,240.55，低於你設定的 HKD 2,000.00",
            "定期存款利率高達年息 4.2%，存入 HKD 100,000.00 可賺利息 HKD 4,200.00，立即開立"
        ]
        for notice in notices {
            guard case .ignored = BankMessageParser.parse(notice) else {
                return XCTFail("錢未郁通知應該被忽略：\(notice)")
            }
        }
        // control：真完成唔俾守衛吞。
        let cashback = parsed("現金回贈 HKD 320.00 已入賬至你的信用卡戶口")
        XCTAssertEqual(cashback.amountMinor, 32000)
        XCTAssertEqual(cashback.direction, .income)
        let trial = parsed("免費試用已結束，訂閱月費 HKD 98.00 已自動扣除")
        XCTAssertEqual(trial.amountMinor, 9800)
        XCTAssertEqual(trial.direction, .expense)
    }

    func testRound149AmountSelection() {
        // 實退／最低還款額已繳付嗰截先係入帳額。
        let deposit = parsed("租金按金 HKD 30,000.00 已退回你的戶口，扣除清潔費 HKD 800.00，實退 HKD 29,200.00")
        XCTAssertEqual(deposit.amountMinor, 2920000)
        XCTAssertEqual(deposit.direction, .income)
        let minimum = parsed("信用卡最低還款額 HKD 310.00 已繳付，賬單總額 HKD 6,200.00，尚欠 HKD 5,890.00")
        XCTAssertEqual(minimum.amountMinor, 31000)
        XCTAssertEqual(minimum.direction, .transfer)
        let bounce = parsed("支票退票：支票 HKD 20,000.00 因存款不足被退回，退票手續費 HKD 150.00 已從戶口扣除")
        XCTAssertEqual(bounce.amountMinor, 15000)
        XCTAssertEqual(bounce.direction, .expense)
    }

    func testRound149Direction() {
        // 多扣更正退回／佣金收入係收入；家傭薪金轉賬係支出。
        let correction = parsed("重複扣賬更正：多扣的 HKD 245.00 已退回你的戶口")
        XCTAssertEqual(correction.amountMinor, 24500)
        XCTAssertEqual(correction.direction, .income)
        let commission = parsed("佣金收入 HKD 7,840.00 已入賬，扣除稅款 HKD 0.00")
        XCTAssertEqual(commission.amountMinor, 784000)
        XCTAssertEqual(commission.direction, .income)
        let helper = parsed("家傭薪金 HKD 4,990.00 已轉賬成功，收款人：MARIA S")
        XCTAssertEqual(helper.amountMinor, 499000)
        XCTAssertEqual(helper.direction, .expense)
    }

    func testRound153PendingNoticesIgnored() {
        // 新股凍結／兌換指示／賠償俾索償人／押金凍結／紅包
        // 過期／夾份連結目標／回贈上限，錢未郁唔入帳。
        for message in [
            "新股認購凍結資金 HKD 50,000.00，抽籤結果公布後退回未中籤款項",
            "外幣兌換指示已提交：以匯率 7.81 買入 USD 5,000.00，成交後通知你",
            "汽車保險第三者索償，賠償 HKD 45,000.00 已支付俾索償人",
            "共享充電寶押金 HKD 99.00 已凍結，歸還後自動解凍",
            "你的紅包 HKD 88.00 已過期未領取，款項已退回發送者",
            "夾份收款連結已建立，目標金額 HKD 2,400.00，已收 HKD 0.00",
            "信用卡回贈上限已達，本月簽賬 HKD 28,000.00，超出部分不再獲回贈",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真退回／真入賬照入。
        XCTAssertEqual(parsed("充電寶押金 HKD 99.00 已退回你的錢包").direction, .income)
        XCTAssertEqual(parsed("夾份已收齊 HKD 2,400.00，已存入你的錢包").amountMinor, 240000)
    }

    func testRound153AmountSelection() {
        // 八達通按金連餘額合共退回揀合共；現金透支夾手續費
        // 揀透支本金；外幣定存到期連利息本息相加轉賬；裝修
        // 首期已轉賬夾工程總額唔俾總額守衛吞。
        let octopus = parsed("八達通按金 HKD 50.00 連餘額 HKD 132.40 合共 HKD 182.40 已退回你的戶口")
        XCTAssertEqual(octopus.amountMinor, 18240)
        XCTAssertEqual(octopus.direction, .income)
        let advance = parsed("現金透支 HKD 5,000.00 已提取，手續費 HKD 200.00 已扣除")
        XCTAssertEqual(advance.amountMinor, 500000)
        XCTAssertEqual(advance.direction, .expense)
        let deposit = parsed("外幣定期存款到期，USD 10,000.00 連利息 USD 185.00 已存入你的外幣戶口")
        XCTAssertEqual(deposit.amountMinor, 1018500)
        XCTAssertEqual(deposit.currencyCode, "USD")
        XCTAssertEqual(deposit.direction, .transfer)
        let renovation = parsed("裝修工程首期 HKD 45,000.00 已轉賬俾承辦商，工程總額 HKD 150,000.00")
        XCTAssertEqual(renovation.amountMinor, 4500000)
        XCTAssertEqual(renovation.direction, .expense)
    }

    func testRound153Direction() {
        // 定存利息／花紅實收／朋友還款俾你係收入。
        let interest = parsed("定期存款利息 HKD 2,150.00 已存入你的戶口，本金自動續存")
        XCTAssertEqual(interest.amountMinor, 215000)
        XCTAssertEqual(interest.direction, .income)
        let bonus = parsed("花紅 HKD 15,600.00 已存入你的戶口，扣除強積金 HKD 780.00 後實收 HKD 14,820.00")
        XCTAssertEqual(bonus.amountMinor, 1482000)
        XCTAssertEqual(bonus.direction, .income)
        let repaid = parsed("朋友已還款 HKD 1,800.00 俾你，已存入你的戶口")
        XCTAssertEqual(repaid.amountMinor, 180000)
        XCTAssertEqual(repaid.direction, .income)
    }

    func testRound157PendingNoticesIgnored() {
        // 補償評估須支付／買家尚未付款／提現申請／中獎未領／
        // 英文指示失敗／支票 uncleared／保障額，錢未郁唔入帳。
        for message in [
            "勞工處通知：你的工傷補償評估金額為 HKD 96,000.00，僱主須於14日內支付",
            "買家尚未付款，訂單金額 HKD 6,800.00 將於48小時後自動取消",
            "平台錢包提現申請已提交，金額 HKD 6,460.00，預計3個工作天到賬",
            "你中了六合彩獎金 HKD 640.00，請於60日內到投注站領取",
            "Your standing instruction of HKD 5,000.00 could not be executed due to insufficient funds.",
            "Cheque deposited: HKD 18,000.00 is uncleared and subject to clearing.",
            "Autopay rejected: HKD 2,340.00 insurance premium was not paid due to insufficient funds.",
            "保單保障額 HKD 1,000,000.00，免賠額 HKD 5,000.00，保單已生效",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真兌現／真獎金入賬照入。
        XCTAssertEqual(parsed("支票已兌現，HKD 18,000.00 已存入你的戶口").direction, .income)
        XCTAssertEqual(parsed("六合彩三獎獎金 HKD 38,640.00 已存入你的戶口").amountMinor, 3864000)
    }

    func testRound157AmountSelection() {
        // 按金扣費用後餘款退回揀餘款；訂金／第一期已付款夾
        // 其後合共／總額揀俾咗嗰截；估價費已從戶口扣除夾
        // 物業估值唔俾守衛吞。
        let vet = parsed("獸醫住院按金 HKD 6,000.00 扣除治療費 HKD 4,275.00 後，餘款 HKD 1,725.00 已退回你的信用卡")
        XCTAssertEqual(vet.amountMinor, 172500)
        XCTAssertEqual(vet.direction, .income)
        let hospital = parsed("醫院按金 HKD 20,000.00 扣除住院費用 HKD 16,420.00 後，餘款 HKD 3,580.00 已退回你的信用卡")
        XCTAssertEqual(hospital.amountMinor, 358000)
        XCTAssertEqual(hospital.direction, .income)
        let petHotel = parsed("寵物酒店訂金 HKD 800.00 已付款，住宿5晚合共 HKD 2,400.00")
        XCTAssertEqual(petHotel.amountMinor, 80000)
        XCTAssertEqual(petHotel.direction, .expense)
        let levy = parsed("大廈維修集資第一期 HKD 18,500.00 已繳付，集資總額 HKD 74,000.00 分4期")
        XCTAssertEqual(levy.amountMinor, 1850000)
        XCTAssertEqual(levy.direction, .expense)
        let valuation = parsed("按揭估價費 HKD 2,800.00 已從戶口扣除，物業估值 HKD 5,600,000.00")
        XCTAssertEqual(valuation.amountMinor, 280000)
        XCTAssertEqual(valuation.direction, .expense)
    }

    func testRound157Direction() {
        // 二手賣出實收收入；自願性強積金供款轉賬；貸款撥款
        // 已存入收入。
        let resale = parsed("二手平台賣出相機，買家付款 HKD 6,800.00 扣除平台佣金 HKD 340.00 後，實收 HKD 6,460.00 已存入你的錢包")
        XCTAssertEqual(resale.amountMinor, 646000)
        XCTAssertEqual(resale.direction, .income)
        let mpf = parsed("自願性強積金供款 HKD 3,000.00 已從銀行戶口扣除")
        XCTAssertEqual(mpf.amountMinor, 300000)
        XCTAssertEqual(mpf.direction, .transfer)
        let loan = parsed("貸款撥款 HKD 200,000.00 已存入你的戶口，還款期60個月")
        XCTAssertEqual(loan.amountMinor, 20000000)
        XCTAssertEqual(loan.direction, .income)
    }

    func testRound161PendingNoticesIgnored() {
        // 遺產審批中／贍養費追討／孖展追繳／窩輪無價值／
        // 索償調查中／現金價值可取回／託管待放款／分期
        // 批核中／支票尚未兌現，錢未郁唔入帳。
        for message in [
            "遺產分配申請審批中，預計分配金額 HKD 380,000.00，批核後通知",
            "贍養費拖欠追討通知：尚欠贍養費 HKD 24,000.00，請於14日內繳付",
            "孖展追繳通知：你的孖展戶口欠款 HKD 76,000.00，請於今日下午3時前存入按金",
            "窩輪已到期並無價值，行使價 HKD 120.00，正股收市價 HKD 98.50",
            "家居保險賠償申請已接獲，索償金額 HKD 22,000.00，公證行調查後通知結果",
            "人壽保單現金價值為 HKD 132,600.00，退保後可取回此金額",
            "買家已付款 HKD 4,200.00 託管於平台，你確認收貨後平台將放款俾賣家",
            "分期付款申請批核中，申請金額 HKD 18,000.00 分12期",
            "你的戶口已開出支票 HKD 7,500.00，收款人尚未兌現支票",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真分配／真退保／真放款照入。
        XCTAssertEqual(parsed("遺產承辦完成，遺產分配 HKD 380,000.00 已存入你的戶口").direction, .income)
        XCTAssertEqual(parsed("儲蓄保險退保價值 HKD 86,300.00 已存入你的戶口，保單已終止").amountMinor, 8630000)
        XCTAssertEqual(parsed("平台已放款 HKD 4,116.00 已存入你的錢包，扣除服務費 HKD 84.00").direction, .income)
    }

    func testRound161AmountSelection() {
        // 遺產總值／每單位分派係明細；裝修扣保留金後實付；
        // 戲票夾爆谷套餐揀戲票。
        let probate = parsed("遺囑認證申請費 HKD 2,600.00 已繳付，遺產總值 HKD 1,900,000.00")
        XCTAssertEqual(probate.amountMinor, 260000)
        XCTAssertEqual(probate.direction, .expense)
        let reit = parsed("房地產投資信託分派 HKD 1,860.00 已存入你的戶口，每單位分派 HKD 0.31")
        XCTAssertEqual(reit.amountMinor, 186000)
        XCTAssertEqual(reit.direction, .income)
        let renovation = parsed("裝修尾數 HKD 45,000.00 扣除保留金 HKD 5,000.00 後，實付 HKD 40,000.00 已轉賬俾承辦商")
        XCTAssertEqual(renovation.amountMinor, 4000000)
        XCTAssertEqual(renovation.direction, .expense)
        let cinema = parsed("戲票 HKD 240.00 已付款，2張戲票連爆谷套餐 HKD 85.00")
        XCTAssertEqual(cinema.amountMinor, 24000)
        XCTAssertEqual(cinema.direction, .expense)
    }

    func testRound161Direction() {
        // 股票買入連佣金／新股認購本金轉賬；補發卡／本票
        // 申請費支出；匯票兌現收入；投注戶口存款轉賬；
        // 海外簽賬夾兌換率支出；戶口結清結餘轉入轉賬。
        let buy = parsed("買入股票結算：買入 500 股，連佣金合共 HKD 31,240.00 已從戶口扣除")
        XCTAssertEqual(buy.amountMinor, 3124000)
        XCTAssertEqual(buy.direction, .transfer)
        let ipo = parsed("新股中籤通知：你獲配 200 股，認購金額 HKD 5,600.00 已從戶口扣除")
        XCTAssertEqual(ipo.amountMinor, 560000)
        XCTAssertEqual(ipo.direction, .transfer)
        let cardFee = parsed("補發提款卡費用 HKD 50.00 已從戶口扣除，新卡將郵寄俾你")
        XCTAssertEqual(cardFee.amountMinor, 5000)
        XCTAssertEqual(cardFee.direction, .expense)
        let draftFee = parsed("銀行本票申請費 HKD 60.00 已扣除，本票金額 HKD 150,000.00")
        XCTAssertEqual(draftFee.amountMinor, 6000)
        XCTAssertEqual(draftFee.direction, .expense)
        let draft = parsed("匯票兌現 HKD 33,000.00 已存入你的戶口，扣除手續費 HKD 50.00")
        XCTAssertEqual(draft.amountMinor, 3300000)
        XCTAssertEqual(draft.direction, .income)
        let betting = parsed("馬會投注戶口存款 HKD 2,000.00 已從銀行戶口轉入投注戶口")
        XCTAssertEqual(betting.amountMinor, 200000)
        XCTAssertEqual(betting.direction, .transfer)
        let overseas = parsed("海外簽賬 USD 86.20 已扣除，兌換率 7.82，港幣等值 HKD 674.08")
        XCTAssertEqual(overseas.amountMinor, 8620)
        XCTAssertEqual(overseas.direction, .expense)
        let closure = parsed("戶口結清：結餘 HKD 4,276.80 已轉入你的另一戶口，戶口已取消")
        XCTAssertEqual(closure.amountMinor, 427680)
        XCTAssertEqual(closure.direction, .transfer)
    }

    func testRound165PendingNoticesIgnored() {
        // 共享逾期未還將收取賠償／上網電價審批中／集運待
        // 付款／抽籤中籤後才扣除／維修估價確認後才收費／
        // 資助獲批將分期發放／機票候補確認後才扣款。
        for message in [
            "共享充電寶逾期未還，將收取賠償金 HKD 99.00，請盡快歸還",
            "上網電價申請審批中，預計每月回購收入 HKD 1,800.00",
            "集運包裹待付款：運費 HKD 186.00，請於3日內繳付以安排派送",
            "馬拉松抽籤結果未公布，報名費 HKD 600.00 中籤後才會扣除",
            "汽車維修估價 HKD 7,850.00，確認維修後才會收費",
            "研究資助申請獲批，資助額 HKD 180,000.00 將分期發放",
            "機票候補訂位，票價 HKD 3,280.00 確認訂位後才會扣款",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真回購收入／真資助撥款／真集運費照入。
        XCTAssertEqual(parsed("上網電價回購收入 HKD 1,842.00 已存入你的戶口，本月發電 368 度").direction, .income)
        XCTAssertEqual(parsed("研究資助撥款 HKD 180,000.00 已存入你的戶口，大學研究項目").amountMinor, 18000000)
        XCTAssertEqual(parsed("集運運費 HKD 186.00 已付款，包裹重量 4.2 公斤").direction, .expense)
    }

    func testRound165Direction() {
        // 跨境支付通轉入自己內地戶口／跨境理財通贖回轉賬；
        // 跨境匯款匯出跟既有設計轉賬；收到內地匯款收入。
        let own = parsed("跨境支付通轉賬 HKD 5,000.00 已成功轉入你嘅內地銀行戶口")
        XCTAssertEqual(own.amountMinor, 500000)
        XCTAssertEqual(own.direction, .transfer)
        let wmc = parsed("跨境理財通贖回 HKD 52,300.00 已存入你的戶口，贖回基金單位")
        XCTAssertEqual(wmc.amountMinor, 5230000)
        XCTAssertEqual(wmc.direction, .transfer)
        let remit = parsed("跨境匯款俾內地家人 CNY 3,000.00 已成功匯出，手續費 HKD 25.00")
        XCTAssertEqual(remit.amountMinor, 300000)
        XCTAssertEqual(remit.direction, .transfer)
        let received = parsed("收到內地親友匯款 CNY 2,000.00 已存入你的戶口")
        XCTAssertEqual(received.amountMinor, 200000)
        XCTAssertEqual(received.direction, .income)
    }

    func testRound169PendingNoticesIgnored() {
        // 預約待確認／成績未公布不予退還／延期改期或退款／
        // 託管保管中／估價未成交／課金優惠推廣／預約確認
        // 重提已繳付舊數。
        for message in [
            "寵物寄養預約待確認：預計費用 HKD 1,050.00，確認後才會收取訂金",
            "音樂考試成績未公布，報名費 HKD 1,380.00 不予退還",
            "跳傘體驗因天氣延期，費用 HKD 3,880.00 將安排改期或退款，請選擇",
            "買家付款 HKD 4,500.00 託管平台保管中，你確認寄出後才會放款",
            "二手物品估價 HKD 4,500.00，僅供參考未成交",
            "遊戲課金優惠：充值 HKD 648.00 送額外鑽石，限時推廣",
            "簽證面試預約確認，申請費 HKD 1,240.00 已於預約時繳付",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真寄養費／真索償／真賣出照入。
        XCTAssertEqual(parsed("貓酒店寄養費 HKD 1,050.00 已扣除，寄養7晚每晚 HKD 150.00").amountMinor, 105000)
        XCTAssertEqual(parsed("寵物保險索償 HKD 3,420.00 已存入你的戶口，醫療費用總額 HKD 4,275.00").amountMinor, 342000)
        XCTAssertEqual(parsed("二手平台賣出相機 HKD 4,500.00 已存入你的錢包，買家已確認收貨").direction, .income)
    }

    func testRound169AmountAndDirection() {
        // 託兒總費贏每日單價；手續費贏成交金額（web 對齊）；
        // 積分兌現收入；平台提現存入銀行轉賬。
        let childcare = parsed("託兒服務費 HKD 3,600.00 已付款，託管18日每日 HKD 200.00")
        XCTAssertEqual(childcare.amountMinor, 360000)
        XCTAssertEqual(childcare.direction, .expense)
        let points = parsed("平台積分兌現 HKD 60.00 已存入你的錢包，6000積分兌換")
        XCTAssertEqual(points.amountMinor, 6000)
        XCTAssertEqual(points.direction, .income)
        let withdraw = parsed("二手平台提現 HKD 4,455.00 已存入你的銀行戶口，錢包餘額提現")
        XCTAssertEqual(withdraw.amountMinor, 445500)
        XCTAssertEqual(withdraw.direction, .transfer)
    }

    func testRound173PendingNoticesIgnored() {
        // 預訂待確認確認後才收取訂金／療程優惠送禮券推廣。
        for message in [
            "盆菜預訂待確認：預計費用 HKD 1,688.00，確認後才會收取訂金",
            "美容療程優惠：買 HKD 4,800.00 療程送 HKD 1,000.00 禮券，限時推廣",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真盆菜已付款／真療程訂金照入。
        XCTAssertEqual(parsed("盆菜訂購費 HKD 1,688.00 已付款，8人盆菜").amountMinor, 168800)
        XCTAssertEqual(parsed("美容療程訂金 HKD 500.00 已付款，療程全費 HKD 4,800.00").amountMinor, 50000)
    }

    func testRound173AmountAndDirection() {
        // 洗冷氣總費贏每部單價；家務助理總費贏每次單價
        // 兼支出方向；工程延期賠償已存入收入。
        let aircon = parsed("洗冷氣服務費 HKD 1,350.00 已付款，3部每部 HKD 450.00")
        XCTAssertEqual(aircon.amountMinor, 135000)
        XCTAssertEqual(aircon.direction, .expense)
        let helper = parsed("鐘點家務助理費 HKD 2,880.00 已轉賬，本月12次每次 HKD 240.00")
        XCTAssertEqual(helper.amountMinor, 288000)
        XCTAssertEqual(helper.direction, .expense)
        let comp = parsed("裝修工程延期賠償 HKD 5,000.00 已存入你的戶口，承建商賠償")
        XCTAssertEqual(comp.amountMinor, 500000)
        XCTAssertEqual(comp.direction, .income)
    }

    func testRound177PendingNoticesIgnored() {
        // 意向登記尚未扣款／申請待審批審批後才收取／
        // 文具健身優惠送禮券限時推廣。
        for message in [
            "捐款意向登記：意向捐款 HKD 1,000.00 尚未扣款，確認後才扣款",
            "義賣攤位申請待審批：攤位費 HKD 800.00 審批後才收取",
            "文具店優惠：買 HKD 500.00 文具送 HKD 100.00 禮券，限時推廣",
            "健身優惠：買 HKD 6,000.00 教練堂送 HKD 1,200.00 禮券，限時推廣",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真捐款已扣除／真攤位費已繳付照入。
        XCTAssertEqual(parsed("慈善捐款 HKD 1,000.00 已扣除，捐助兒童醫院").amountMinor, 100000)
        XCTAssertEqual(parsed("義賣攤位租金 HKD 800.00 已繳付，慈善義賣攤位").amountMinor, 80000)
    }

    func testRound177AmountAndDirection() {
        // 貨運總費贏每箱單價；搬運總費贏每名單價；
        // 義賣收益已存入收入；儲值卡增值已付款轉賬。
        let freight = parsed("貨運費 HKD 3,850.00 已付款，運送12箱貨物每箱 HKD 320.00")
        XCTAssertEqual(freight.amountMinor, 385000)
        XCTAssertEqual(freight.direction, .expense)
        let movers = parsed("搬運工人費 HKD 2,400.00 已付款，4名工人每名 HKD 600.00")
        XCTAssertEqual(movers.amountMinor, 240000)
        let bazaar = parsed("農產品義賣收益 HKD 4,320.00 已存入你的錢包，農墟義賣")
        XCTAssertEqual(bazaar.amountMinor, 432000)
        XCTAssertEqual(bazaar.direction, .income)
        let stored = parsed("咖啡店儲值卡增值 HKD 500.00 已付款，儲值卡增值")
        XCTAssertEqual(stored.amountMinor, 50000)
        XCTAssertEqual(stored.direction, .transfer)
    }

    func testRound181PendingNoticesIgnored() {
        // 候補通知後才扣款收取繳付／優惠送禮券限時推廣。
        for message in [
            "戲院候補通知：戲票 HKD 240.00 有位後才扣款，候補成功再通知",
            "學位候補通知：留位費 HKD 5,000.00 確認入讀後才繳付，候補成功再通知",
            "酒店候補通知：房費 HKD 2,680.00 有房後才扣款，候補成功再通知",
            "訂座候補通知：訂金 HKD 1,000.00 有位後才收取，候補成功再通知",
            "配鏡優惠：買 HKD 2,000.00 眼鏡送 HKD 400.00 禮券，限時推廣",
            "超市優惠：買 HKD 800.00 貨品送 HKD 100.00 禮券，限時推廣",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真戲票已付款／真超市購物照入。
        XCTAssertEqual(parsed("戲票 HKD 240.00 已付款，2張戲票每張 HKD 120.00").amountMinor, 24000)
        XCTAssertEqual(parsed("超市購物 HKD 642.80 已付款，商戶：沙田超市").amountMinor, 64280)
    }

    func testRound181AmountAndDirection() {
        // 營具總費贏每套單價；租場費／批發費已轉賬支出；
        // 傢俬尾數已轉賬夾舊訂金入帳係尾數。
        let gear = parsed("營具租借費 HKD 900.00 已付款，3套營具每套 HKD 300.00")
        XCTAssertEqual(gear.amountMinor, 90000)
        XCTAssertEqual(gear.direction, .expense)
        let venue = parsed("劇場租場費 HKD 15,000.00 已轉賬，租用劇場演出")
        XCTAssertEqual(venue.amountMinor, 1500000)
        XCTAssertEqual(venue.direction, .expense)
        let wholesale = parsed("鞋履批發費 HKD 24,000.00 已轉賬，批發40對鞋履")
        XCTAssertEqual(wholesale.amountMinor, 2400000)
        XCTAssertEqual(wholesale.direction, .expense)
        let tail = parsed("傢俬尾數 HKD 36,000.00 已轉賬，訂金 HKD 12,000.00 已付")
        XCTAssertEqual(tail.amountMinor, 3600000)
        XCTAssertEqual(tail.direction, .expense)
    }

    func testRound185PendingNoticesIgnored() {
        // 預訂／預約通知確認後才扣款、成功再通知。
        for message in [
            "樂器預訂通知：色士風 HKD 18,800.00 到貨確認後才扣款，預訂成功再通知",
            "清潔預約通知：清潔費 HKD 1,980.00 確認時間後才扣款，預約成功再通知",
            "治療預約通知：治療費 HKD 600.00 確認時間後才扣款，預約成功再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真清潔費已付款／真治療費已付款照入。
        XCTAssertEqual(parsed("家居清潔費 HKD 1,980.00 已付款，深度清潔服務").amountMinor, 198000)
        XCTAssertEqual(parsed("脊醫治療費 HKD 1,100.00 已付款，脊醫診症治療").amountMinor, 110000)
    }

    func testRound185AmountAndDirection() {
        // 總費贏每支／每台單價；租借費／翻譯費已轉賬支出；
        // 印刷尾數已轉賬夾舊訂金入帳係尾數。
        let cctv = parsed("閉路電視安裝費 HKD 18,600.00 已付款，6支鏡頭每支 HKD 3,100.00")
        XCTAssertEqual(cctv.amountMinor, 1860000)
        XCTAssertEqual(cctv.direction, .expense)
        let audio = parsed("音響租借費 HKD 9,600.00 已付款，4台音響每台 HKD 2,400.00")
        XCTAssertEqual(audio.amountMinor, 960000)
        let studio = parsed("錄音室租借費 HKD 3,600.00 已轉賬，租用錄音室錄音")
        XCTAssertEqual(studio.amountMinor, 360000)
        XCTAssertEqual(studio.direction, .expense)
        let translation = parsed("翻譯費 HKD 6,000.00 已轉賬，文件翻譯服務")
        XCTAssertEqual(translation.amountMinor, 600000)
        XCTAssertEqual(translation.direction, .expense)
        let tail = parsed("印刷尾數 HKD 65,000.00 已轉賬，訂金 HKD 20,000.00 已付")
        XCTAssertEqual(tail.amountMinor, 6500000)
        XCTAssertEqual(tail.direction, .expense)
    }

    func testRound189PendingNoticesIgnored() {
        // 登記／投標通知確認後才收費、成功再通知。
        for message in [
            "寬頻登記通知：月費 HKD 298.00 名額確認後才收費，登記成功再通知",
            "工程投標通知：工程費 HKD 480,000.00 中標後才收取訂金，投標結果再通知",
            "展覽登記通知：攤位費 HKD 66,000.00 名額確認後才收費，登記成功再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真寬頻月費已扣除／真攤位費已付款照入。
        XCTAssertEqual(parsed("寬頻月費 HKD 298.00 已自動扣除，光纖寬頻月費").amountMinor, 29800)
        XCTAssertEqual(parsed("展覽攤位費 HKD 66,000.00 已付款，展覽攤位租金").amountMinor, 6600000)
    }

    func testRound189AmountAndDirection() {
        // 總費贏每噸／每打／每塊／每卷單價；代理／承建／運／
        // 媒體／工程費已轉賬、數據增值已付款、臨時工工資已
        // 扣除支出；推廣尾數已轉賬唔俾 promo 守衛吞。
        let steel = parsed("鋼筋訂購 HKD 85,000.00 已付款，10噸鋼筋每噸 HKD 8,500.00")
        XCTAssertEqual(steel.amountMinor, 8500000)
        XCTAssertEqual(steel.direction, .expense)
        XCTAssertEqual(parsed("傳單派發費 HKD 9,600.00 已付款，12,000張傳單每打 HKD 9.60").amountMinor, 960000)
        XCTAssertEqual(parsed("展板訂購 HKD 14,400.00 已付款，12塊展板每塊 HKD 1,200.00").amountMinor, 1440000)
        XCTAssertEqual(parsed("電線訂購 HKD 7,200.00 已付款，18卷電線每卷 HKD 400.00").amountMinor, 720000)
        let agent = parsed("代理費 HKD 14,000.00 已轉賬，物業代理服務")
        XCTAssertEqual(agent.amountMinor, 1400000)
        XCTAssertEqual(agent.direction, .expense)
        XCTAssertEqual(parsed("運費 HKD 18,600.00 已轉賬，貨櫃運輸服務").direction, .expense)
        XCTAssertEqual(parsed("流動數據增值 HKD 1,200.00 已付款，20GB數據每GB HKD 60.00").direction, .expense)
        let wages = parsed("臨時工工資 HKD 24,000.00 已扣除，6名臨時工每名 HKD 4,000.00")
        XCTAssertEqual(wages.amountMinor, 2400000)
        XCTAssertEqual(wages.direction, .expense)
        let tail = parsed("推廣尾數 HKD 60,000.00 已轉賬，訂金 HKD 20,000.00 已付")
        XCTAssertEqual(tail.amountMinor, 6000000)
        XCTAssertEqual(tail.direction, .expense)
    }

    func testRound193PendingNoticesIgnored() {
        // 排期／試用／申請／輪候通知確認後才收費、再通知。
        for message in [
            "審計排期通知：審計費 HKD 68,000.00 排期確認後才收費，排期結果再通知",
            "軟件試用通知：訂閱費 HKD 28,800.00 試用期滿後才扣款，試用結果再通知",
            "護理輪候通知：護理費 HKD 32,000.00 輪候確認後才收費，輪候結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真審計費已付款／真護理費已付款照入。
        XCTAssertEqual(parsed("審計費 HKD 68,000.00 已付款，年度審計服務").amountMinor, 6800000)
        XCTAssertEqual(parsed("護理費 HKD 32,000.00 已付款，院舍護理服務").amountMinor, 3200000)
    }

    func testRound193AmountAndDirection() {
        // 總費贏每間／每櫃／每席位／每分店／每戶／每班次
        // 單價；冷鏈／軟件／製作／授權／處理／維修保養費
        // 已轉賬支出。
        let secretary = parsed("公司秘書費 HKD 9,600.00 已付款，8間公司每間 HKD 1,200.00")
        XCTAssertEqual(secretary.amountMinor, 960000)
        XCTAssertEqual(secretary.direction, .expense)
        XCTAssertEqual(parsed("貨櫃運輸費 HKD 96,000.00 已付款，6櫃貨物每櫃 HKD 16,000.00").amountMinor, 9600000)
        XCTAssertEqual(parsed("伺服器租用費 HKD 48,000.00 已付款，8台伺服器每席位 HKD 6,000.00").amountMinor, 4800000)
        XCTAssertEqual(parsed("零售系統費 HKD 43,200.00 已付款，12間分店每分店 HKD 3,600.00").amountMinor, 4320000)
        XCTAssertEqual(parsed("上門護理費 HKD 19,200.00 已付款，16次上門每戶 HKD 1,200.00").amountMinor, 1920000)
        XCTAssertEqual(parsed("廚餘處理費 HKD 31,200.00 已付款，26班次廚餘每班次 HKD 1,200.00").amountMinor, 3120000)
        let cold = parsed("冷鏈費 HKD 28,800.00 已轉賬，冷凍倉儲運輸")
        XCTAssertEqual(cold.amountMinor, 2880000)
        XCTAssertEqual(cold.direction, .expense)
        XCTAssertEqual(parsed("軟件費 HKD 32,000.00 已轉賬，企業軟件授權").direction, .expense)
        XCTAssertEqual(parsed("製作費 HKD 39,000.00 已轉賬，影視製作服務").direction, .expense)
        XCTAssertEqual(parsed("授權費 HKD 54,000.00 已轉賬，品牌授權服務").direction, .expense)
        XCTAssertEqual(parsed("處理費 HKD 17,400.00 已轉賬，廢物處理服務").direction, .expense)
        XCTAssertEqual(parsed("維修保養費 HKD 29,000.00 已轉賬，設備維修保養").direction, .expense)
    }

    func testRound197PendingNoticesIgnored() {
        // 聆訊／檢查／驗車／試菜／告別／鑑定／採收／漁獲／
        // 報價通知確認後才收費、再通知。
        for message in [
            "聆訊通知：律師費 HKD 88,000.00 聆訊確認後才收費，聆訊結果再通知",
            "檢查通知：獸醫費 HKD 12,600.00 檢查確認後才收費，檢查結果再通知",
            "驗車通知：驗車費 HKD 9,600.00 驗車確認後才收費，驗車結果再通知",
            "試菜通知：婚宴費 HKD 168,000.00 試菜確認後才收費，試菜結果再通知",
            "告別通知：殯儀費 HKD 78,000.00 告別確認後才收費，告別安排再通知",
            "鑑定通知：鑑定費 HKD 15,000.00 鑑定確認後才收費，鑑定結果再通知",
            "採收通知：種植費 HKD 36,000.00 採收確認後才收費，採收結果再通知",
            "漁獲通知：海產費 HKD 57,600.00 漁獲確認後才收費，漁獲結果再通知",
            "報價通知：文具費 HKD 23,400.00 報價確認後才收費，報價結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真律師費已付款／真獸醫費已付款照入。
        XCTAssertEqual(parsed("律師費 HKD 88,000.00 已付款，民事訴訟法律服務").amountMinor, 8800000)
        XCTAssertEqual(parsed("獸醫費 HKD 12,600.00 已付款，貓隻手術治療").amountMinor, 1260000)
    }

    func testRound197AmountAndDirection() {
        // 總費贏每份／每網／每本單價；花卉／海產費已轉賬支出。
        let notary = parsed("文件認證費 HKD 18,000.00 已付款，12份文件每份 HKD 1,500.00")
        XCTAssertEqual(notary.amountMinor, 1800000)
        XCTAssertEqual(notary.direction, .expense)
        XCTAssertEqual(parsed("魚苗訂購 HKD 30,000.00 已付款，15網魚苗每網 HKD 2,000.00").amountMinor, 3000000)
        XCTAssertEqual(parsed("筆記簿訂購 HKD 14,400.00 已付款，720本筆記簿每本 HKD 20.00").amountMinor, 1440000)
        let florist = parsed("花卉費 HKD 19,800.00 已轉賬，節日花卉訂購")
        XCTAssertEqual(florist.amountMinor, 1980000)
        XCTAssertEqual(florist.direction, .expense)
        XCTAssertEqual(parsed("海產費 HKD 26,400.00 已轉賬，新鮮海產訂購").direction, .expense)
    }

    func testRound201PendingNoticesIgnored() {
        // 面試／試譯／估價／到貨／烘焙／窖藏／驗光／租借／
        // 入倉通知確認後才收費、再通知。
        for message in [
            "面試通知：留學顧問費 HKD 68,000.00 面試確認後才收費，面試結果再通知",
            "試譯通知：翻譯費 HKD 42,000.00 試譯確認後才收費，試譯結果再通知",
            "估價通知：估價費 HKD 18,000.00 估價確認後才收費，估價結果再通知",
            "到貨通知：模型費 HKD 33,600.00 到貨確認後才收費，到貨結果再通知",
            "烘焙通知：咖啡烘焙費 HKD 26,400.00 烘焙確認後才收費，烘焙結果再通知",
            "窖藏通知：窖藏費 HKD 60,000.00 窖藏確認後才收費，窖藏結果再通知",
            "驗光通知：驗光費 HKD 9,600.00 驗光確認後才收費，驗光結果再通知",
            "租借通知：器材租費 HKD 38,400.00 租借確認後才收費，租借結果再通知",
            "入倉通知：倉儲費 HKD 43,200.00 入倉確認後才收費，入倉結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真留學顧問費已付款／真翻譯費已付款照入。
        XCTAssertEqual(parsed("留學顧問費 HKD 68,000.00 已付款，海外升學申請顧問").amountMinor, 6800000)
        XCTAssertEqual(parsed("翻譯費 HKD 42,000.00 已付款，法律文件翻譯服務").amountMinor, 4200000)
    }

    func testRound201AmountAndDirection() {
        // 總費贏每個／每平方米／每瓶單價；收藏／眼鏡費已轉賬支出。
        let cases = parsed("器材箱訂購 HKD 16,000.00 已付款，20項每個器材箱 HKD 800.00")
        XCTAssertEqual(cases.amountMinor, 1600000)
        XCTAssertEqual(cases.direction, .expense)
        XCTAssertEqual(parsed("倉庫租用費 HKD 54,000.00 已付款，60項每平方米 HKD 900.00").amountMinor, 5400000)
        XCTAssertEqual(parsed("窖藏服務費 HKD 60,000.00 已扣除，20項每瓶 HKD 3,000.00").amountMinor, 6000000)
        let collectibles = parsed("收藏費 HKD 34,000.00 已轉賬，古董收藏服務")
        XCTAssertEqual(collectibles.amountMinor, 3400000)
        XCTAssertEqual(collectibles.direction, .expense)
        XCTAssertEqual(parsed("眼鏡費 HKD 12,300.00 已轉賬，鏡片訂製服務").direction, .expense)
    }

    func testRound205PendingNoticesIgnored() {
        // 試刻／試香／試吹／勘察／試打／測試／驗水／試騎／
        // 掃描通知確認後才收費、再通知。
        for message in [
            "試刻通知：篆刻訂製費 HKD 28,800.00 試刻確認後才收費，試刻結果再通知",
            "試香通知：香薰蠟燭訂製費 HKD 21,600.00 試香確認後才收費，試香結果再通知",
            "試吹通知：玻璃吹製費 HKD 34,200.00 試吹確認後才收費，試吹結果再通知",
            "勘察通知：無人機航拍費 HKD 45,600.00 勘察確認後才收費，勘察結果再通知",
            "試打通知：3D打印代工費 HKD 38,400.00 試打確認後才收費，試打結果再通知",
            "測試通知：消防檢測費 HKD 52,800.00 測試確認後才收費，測試結果再通知",
            "驗水通知：泳池保養費 HKD 43,200.00 驗水確認後才收費，驗水結果再通知",
            "試騎通知：馬術課程費 HKD 50,400.00 試騎確認後才收費，試騎結果再通知",
            "掃描通知：檔案數碼化費 HKD 46,800.00 掃描確認後才收費，掃描結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真篆刻訂製費已付款／真航拍費已付款照入。
        XCTAssertEqual(parsed("篆刻訂製費 HKD 28,800.00 已付款，手工印章篆刻").amountMinor, 2880000)
        XCTAssertEqual(parsed("無人機航拍費 HKD 45,600.00 已付款，樓盤航拍攝影服務").amountMinor, 4560000)
    }

    func testRound205AmountAndDirection() {
        // 總費贏每聯／每座／每爐／每航次／每層／每星期／
        // 每節／每檔單價；新費用名已轉賬支出。
        let cases = parsed("對聯書法費 HKD 18,000.00 已付款，9項每聯 HKD 2,000.00")
        XCTAssertEqual(cases.amountMinor, 1800000)
        XCTAssertEqual(cases.direction, .expense)
        XCTAssertEqual(parsed("香薰座訂購 HKD 16,200.00 已付款，18項每座 HKD 900.00").amountMinor, 1620000)
        XCTAssertEqual(parsed("窯爐租用費 HKD 24,000.00 已付款，12項每爐 HKD 2,000.00").amountMinor, 2400000)
        XCTAssertEqual(parsed("航拍任務費 HKD 30,000.00 已付款，15項每航次 HKD 2,000.00").amountMinor, 3000000)
        XCTAssertEqual(parsed("分層打印費 HKD 25,200.00 已付款，28項每層 HKD 900.00").amountMinor, 2520000)
        XCTAssertEqual(parsed("樓層消防巡檢費 HKD 42,000.00 已付款，14項每層樓 HKD 3,000.00").amountMinor, 4200000)
        XCTAssertEqual(parsed("泳池週期保養費 HKD 28,600.00 已付款，26項每星期 HKD 1,100.00").amountMinor, 2860000)
        XCTAssertEqual(parsed("騎乘訓練費 HKD 36,000.00 已付款，24項每節 HKD 1,500.00").amountMinor, 3600000)
        XCTAssertEqual(parsed("電子檔案處理費 HKD 27,000.00 已付款，30項每檔 HKD 900.00").amountMinor, 2700000)
        let seal = parsed("篆刻費 HKD 19,200.00 已轉賬，手工印章篆刻")
        XCTAssertEqual(seal.amountMinor, 1920000)
        XCTAssertEqual(seal.direction, .expense)
        XCTAssertEqual(parsed("航拍費 HKD 30,400.00 已轉賬，樓盤航拍攝影服務").direction, .expense)
        XCTAssertEqual(parsed("數碼化費 HKD 31,200.00 已轉賬，企業檔案掃描數碼化").direction, .expense)
    }

    func testRound209PendingNoticesIgnored() {
        // 試剪／試縫／試刨／試拉／試繡／試潛／試攀／試滑／
        // 試航通知確認後才收費、再通知。
        for message in [
            "試剪通知：盆景造型費 HKD 28,800.00 試剪確認後才收費，試剪結果再通知",
            "試縫通知：皮革訂製費 HKD 21,600.00 試縫確認後才收費，試縫結果再通知",
            "試刨通知：傢俬訂造費 HKD 34,200.00 試刨確認後才收費，試刨結果再通知",
            "試拉通知：陶藝課程費 HKD 38,400.00 試拉確認後才收費，試拉結果再通知",
            "試繡通知：刺繡訂製費 HKD 45,600.00 試繡確認後才收費，試繡結果再通知",
            "試潛通知：潛水課程費 HKD 52,800.00 試潛確認後才收費，試潛結果再通知",
            "試攀通知：攀石課程費 HKD 50,400.00 試攀確認後才收費，試攀結果再通知",
            "試滑通知：滑雪課程費 HKD 43,200.00 試滑確認後才收費，試滑結果再通知",
            "試航通知：帆船租賃費 HKD 46,800.00 試航確認後才收費，試航結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真盆景造型費已付款／真帆船租賃費已付款照入。
        XCTAssertEqual(parsed("盆景造型費 HKD 28,800.00 已付款，名貴盆景造型修剪").amountMinor, 2880000)
        XCTAssertEqual(parsed("帆船租賃費 HKD 46,800.00 已付款，帆船出海租賃服務").amountMinor, 4680000)
    }

    func testRound209AmountAndDirection() {
        // 總費贏每株／每平方呎／每隻／每千針／每潛次／每面／
        // 每雙／每艘單價；新費用名已轉賬支出。
        let bonsai = parsed("盆景養護費 HKD 18,000.00 已付款，9項每株 HKD 2,000.00")
        XCTAssertEqual(bonsai.amountMinor, 1800000)
        XCTAssertEqual(bonsai.direction, .expense)
        XCTAssertEqual(parsed("皮革加工費 HKD 16,200.00 已付款，18項每平方呎 HKD 900.00").amountMinor, 1620000)
        XCTAssertEqual(parsed("陶器燒製費 HKD 25,200.00 已付款，28項每隻陶杯 HKD 900.00").amountMinor, 2520000)
        XCTAssertEqual(parsed("刺繡加工費 HKD 30,000.00 已付款，15項每千針 HKD 2,000.00").amountMinor, 3000000)
        XCTAssertEqual(parsed("潛水船費 HKD 42,000.00 已付款，14項每潛次 HKD 3,000.00").amountMinor, 4200000)
        XCTAssertEqual(parsed("攀石牆租費 HKD 36,000.00 已付款，24項每面牆 HKD 1,500.00").amountMinor, 3600000)
        XCTAssertEqual(parsed("滑雪裝備費 HKD 28,600.00 已付款，26項每雙雪鞋 HKD 1,100.00").amountMinor, 2860000)
        XCTAssertEqual(parsed("帆船包船費 HKD 27,000.00 已付款，30項每艘帆船 HKD 900.00").amountMinor, 2700000)
        let bonsaiFee = parsed("盆景費 HKD 19,200.00 已轉賬，名貴盆景造型修剪")
        XCTAssertEqual(bonsaiFee.amountMinor, 1920000)
        XCTAssertEqual(bonsaiFee.direction, .expense)
        XCTAssertEqual(parsed("陶藝費 HKD 25,600.00 已轉賬，陶藝拉坯課程").direction, .expense)
        XCTAssertEqual(parsed("帆船費 HKD 31,200.00 已轉賬，帆船出海租賃服務").direction, .expense)
    }

    func testRound213PendingNoticesIgnored() {
        // 試鍛／試編／試漆／試抄／試染／試浪／試射／試劍／
        // 試槳通知確認後才收費、再通知。
        for message in [
            "試鍛通知：銀器訂製費 HKD 26,400.00 試鍛確認後才收費，試鍛結果再通知",
            "試編通知：竹編訂製費 HKD 19,800.00 試編確認後才收費，試編結果再通知",
            "試漆通知：漆器訂製費 HKD 32,400.00 試漆確認後才收費，試漆結果再通知",
            "試抄通知：造紙課程費 HKD 25,200.00 試抄確認後才收費，試抄結果再通知",
            "試染通知：染布課程費 HKD 23,400.00 試染確認後才收費，試染結果再通知",
            "試浪通知：沖浪課程費 HKD 39,600.00 試浪確認後才收費，試浪結果再通知",
            "試射通知：射箭課程費 HKD 34,200.00 試射確認後才收費，試射結果再通知",
            "試劍通知：擊劍課程費 HKD 46,800.00 試劍確認後才收費，試劍結果再通知",
            "試槳通知：獨木舟租賃費 HKD 30,600.00 試槳確認後才收費，試槳結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真銀器訂製費已付款／真獨木舟租賃費已付款照入。
        XCTAssertEqual(parsed("銀器訂製費 HKD 26,400.00 已付款，手工銀器鍛造訂製").amountMinor, 2640000)
        XCTAssertEqual(parsed("獨木舟租賃費 HKD 30,600.00 已付款，獨木舟出海租賃服務").amountMinor, 3060000)
    }

    func testRound213AmountAndDirection() {
        // 總費贏每件／每籃／每道／每刀／每缸／每靶／每局／
        // 每航段單價；新費用名已轉賬支出。
        let silver = parsed("銀器拋光費 HKD 16,800.00 已付款，14項每件銀器 HKD 1,200.00")
        XCTAssertEqual(silver.amountMinor, 1680000)
        XCTAssertEqual(silver.direction, .expense)
        XCTAssertEqual(parsed("竹籃編織費 HKD 16,200.00 已付款，18項每籃 HKD 900.00").amountMinor, 1620000)
        XCTAssertEqual(parsed("漆器髹漆費 HKD 25,200.00 已付款，14項每道漆 HKD 1,800.00").amountMinor, 2520000)
        XCTAssertEqual(parsed("手工紙批發費 HKD 21,600.00 已付款，18項每刀紙 HKD 1,200.00").amountMinor, 2160000)
        XCTAssertEqual(parsed("染缸租用費 HKD 18,000.00 已付款，15項每缸 HKD 1,200.00").amountMinor, 1800000)
        XCTAssertEqual(parsed("射箭靶場費 HKD 25,200.00 已付款，14項每靶 HKD 1,800.00").amountMinor, 2520000)
        XCTAssertEqual(parsed("擊劍對練費 HKD 33,600.00 已付款，14項每局 HKD 2,400.00").amountMinor, 3360000)
        XCTAssertEqual(parsed("獨木舟航段費 HKD 23,400.00 已付款，13項每航段 HKD 1,800.00").amountMinor, 2340000)
        let silverFee = parsed("銀器費 HKD 17,600.00 已轉賬，手工銀器鍛造訂製")
        XCTAssertEqual(silverFee.amountMinor, 1760000)
        XCTAssertEqual(silverFee.direction, .expense)
        XCTAssertEqual(parsed("造紙費 HKD 16,800.00 已轉賬，手工造紙體驗課程").direction, .expense)
        XCTAssertEqual(parsed("獨木舟費 HKD 20,400.00 已轉賬，獨木舟出海租賃服務").direction, .expense)
    }

    func testRound217PendingNoticesIgnored() {
        // 試繪／試捏／試澆／試演／試偶／試舞／試划／試放／
        // 試紮通知確認後才收費、再通知。
        for message in [
            "試繪通知：琺瑯彩繪訂製費 HKD 26,400.00 試繪確認後才收費，試繪結果再通知",
            "試捏通知：麵塑工藝訂製費 HKD 19,800.00 試捏確認後才收費，試捏結果再通知",
            "試澆通知：糖畫工藝訂製費 HKD 32,400.00 試澆確認後才收費，試澆結果再通知",
            "試演通知：皮影戲演出費 HKD 25,200.00 試演確認後才收費，試演結果再通知",
            "試偶通知：木偶戲演出費 HKD 23,400.00 試偶確認後才收費，試偶結果再通知",
            "試舞通知：舞獅課程費 HKD 39,600.00 試舞確認後才收費，試舞結果再通知",
            "試划通知：龍舟課程費 HKD 34,200.00 試划確認後才收費，試划結果再通知",
            "試放通知：風箏課程費 HKD 46,800.00 試放確認後才收費，試放結果再通知",
            "試紮通知：燈籠課程費 HKD 30,600.00 試紮確認後才收費，試紮結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真琺瑯彩繪訂製費已付款／真燈籠課程費已付款照入。
        XCTAssertEqual(parsed("琺瑯彩繪訂製費 HKD 26,400.00 已付款，手工琺瑯彩繪訂製").amountMinor, 2640000)
        XCTAssertEqual(parsed("燈籠課程費 HKD 30,600.00 已付款，燈籠製作課程").amountMinor, 3060000)
    }

    func testRound217AmountAndDirection() {
        // 總費贏每窯／每籠／每齣／每棚／每隊／每鼓／每軸／
        // 每架單價；新費用名已轉賬支出。
        let enamel = parsed("琺瑯燒製費 HKD 16,800.00 已付款，14項每窯 HKD 1,200.00")
        XCTAssertEqual(enamel.amountMinor, 1680000)
        XCTAssertEqual(enamel.direction, .expense)
        XCTAssertEqual(parsed("麵塑蒸製費 HKD 16,200.00 已付款，18項每籠 HKD 900.00").amountMinor, 1620000)
        XCTAssertEqual(parsed("皮影戲包場費 HKD 21,600.00 已付款，18項每齣 HKD 1,200.00").amountMinor, 2160000)
        XCTAssertEqual(parsed("木偶戲包棚費 HKD 18,000.00 已付款，15項每棚 HKD 1,200.00").amountMinor, 1800000)
        XCTAssertEqual(parsed("舞獅表演費 HKD 28,800.00 已付款，16項每隊 HKD 1,800.00").amountMinor, 2880000)
        XCTAssertEqual(parsed("龍舟鼓手費 HKD 25,200.00 已付款，14項每鼓 HKD 1,800.00").amountMinor, 2520000)
        XCTAssertEqual(parsed("風箏線軸訂購費 HKD 33,600.00 已付款，14項每軸 HKD 2,400.00").amountMinor, 3360000)
        XCTAssertEqual(parsed("燈籠骨架訂製費 HKD 23,400.00 已付款，13項每架 HKD 1,800.00").amountMinor, 2340000)
        let enamelFee = parsed("琺瑯費 HKD 17,600.00 已轉賬，手工琺瑯彩繪訂製")
        XCTAssertEqual(enamelFee.amountMinor, 1760000)
        XCTAssertEqual(enamelFee.direction, .expense)
        XCTAssertEqual(parsed("糖畫費 HKD 21,600.00 已轉賬，手工糖畫工藝訂製").direction, .expense)
        XCTAssertEqual(parsed("燈籠費 HKD 20,400.00 已轉賬，燈籠製作課程").direction, .expense)
    }

    func testRound221PendingNoticesIgnored() {
        // 試剪／試塑／試結／試刻／試雕／試琢／試印／試拓／
        // 試鑿通知確認後才收費、再通知。
        for message in [
            "試剪通知：剪紙藝術訂製費 HKD 26,400.00 試剪確認後才收費，試剪結果再通知",
            "試塑通知：泥塑工藝訂製費 HKD 19,800.00 試塑確認後才收費，試塑結果再通知",
            "試結通知：繩結編織訂製費 HKD 32,400.00 試結確認後才收費，試結結果再通知",
            "試刻通知：葫蘆雕刻訂製費 HKD 25,200.00 試刻確認後才收費，試刻結果再通知",
            "試雕通知：蛋雕工藝訂製費 HKD 23,400.00 試雕確認後才收費，試雕結果再通知",
            "試琢通知：貝雕工藝訂製費 HKD 39,600.00 試琢確認後才收費，試琢結果再通知",
            "試印通知：木版年畫訂製費 HKD 34,200.00 試印確認後才收費，試印結果再通知",
            "試拓通知：拓印工藝訂製費 HKD 46,800.00 試拓確認後才收費，試拓結果再通知",
            "試鑿通知：石雕工藝訂製費 HKD 30,600.00 試鑿確認後才收費，試鑿結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真剪紙藝術訂製費已付款／真石雕工藝訂製費已付款照入。
        XCTAssertEqual(parsed("剪紙藝術訂製費 HKD 26,400.00 已付款，手工剪紙藝術訂製").amountMinor, 2640000)
        XCTAssertEqual(parsed("石雕工藝訂製費 HKD 30,600.00 已付款，手工石雕工藝訂製").amountMinor, 3060000)
    }

    func testRound221AmountAndDirection() {
        // 總費贏每框／每龕／每串／每盒／每沓／每方單價；
        // 新費用名已轉賬支出。
        let paperCut = parsed("剪紙裝裱費 HKD 16,800.00 已付款，14項每框 HKD 1,200.00")
        XCTAssertEqual(paperCut.amountMinor, 1680000)
        XCTAssertEqual(paperCut.direction, .expense)
        XCTAssertEqual(parsed("泥塑入龕費 HKD 12,600.00 已付款，14項每龕 HKD 1,200.00").amountMinor, 1260000)
        XCTAssertEqual(parsed("葫蘆串製費 HKD 16,100.00 已付款，14項每串葫蘆 HKD 1,200.00").amountMinor, 1610000)
        XCTAssertEqual(parsed("蛋雕包裝費 HKD 14,900.00 已付款，14項每盒蛋雕 HKD 1,200.00").amountMinor, 1490000)
        XCTAssertEqual(parsed("年畫批發費 HKD 21,800.00 已付款，14項每沓年畫 HKD 1,200.00").amountMinor, 2180000)
        XCTAssertEqual(parsed("拓印碑刻費 HKD 29,900.00 已付款，14項每方石碑 HKD 1,200.00").amountMinor, 2990000)
        XCTAssertEqual(parsed("石雕開料費 HKD 19,500.00 已付款，14項每方石料 HKD 1,200.00").amountMinor, 1950000)
        let paperCutFee = parsed("剪紙費 HKD 17,600.00 已轉賬，手工剪紙藝術訂製")
        XCTAssertEqual(paperCutFee.amountMinor, 1760000)
        XCTAssertEqual(paperCutFee.direction, .expense)
        XCTAssertEqual(parsed("蛋雕費 HKD 15,600.00 已轉賬，手工蛋雕工藝訂製").direction, .expense)
        XCTAssertEqual(parsed("石雕費 HKD 20,500.00 已轉賬，手工石雕工藝訂製").direction, .expense)
    }

    func testRound225PendingNoticesIgnored() {
        // 試鑲／試貼／試鑄／試搓／試撐／試穿／試彈／試磨／
        // 試燒通知確認後才收費、再通知。
        for message in [
            "試鑲通知：馬賽克鑲嵌訂製費 HKD 26,400.00 試鑲確認後才收費，試鑲結果再通知",
            "試貼通知：金箔貼金訂製費 HKD 19,800.00 試貼確認後才收費，試貼結果再通知",
            "試鑄通知：銅鑼鑄造訂製費 HKD 32,400.00 試鑄確認後才收費，試鑄結果再通知",
            "試搓通知：線香製作訂製費 HKD 25,200.00 試搓確認後才收費，試搓結果再通知",
            "試撐通知：油紙傘製作訂製費 HKD 23,400.00 試撐確認後才收費，試撐結果再通知",
            "試穿通知：粵劇戲服訂製費 HKD 39,600.00 試穿確認後才收費，試穿結果再通知",
            "試彈通知：古琴製作訂製費 HKD 34,200.00 試彈確認後才收費，試彈結果再通知",
            "試磨通知：象棋雕刻訂製費 HKD 46,800.00 試磨確認後才收費，試磨結果再通知",
            "試燒通知：紫砂茶壺訂製費 HKD 30,600.00 試燒確認後才收費，試燒結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真馬賽克鑲嵌訂製費已付款／真紫砂茶壺訂製費已付款照入。
        XCTAssertEqual(parsed("馬賽克鑲嵌訂製費 HKD 26,400.00 已付款，手工馬賽克鑲嵌訂製").amountMinor, 2640000)
        XCTAssertEqual(parsed("紫砂茶壺訂製費 HKD 30,600.00 已付款，手工紫砂茶壺訂製").amountMinor, 3060000)
    }

    func testRound225AmountAndDirection() {
        // 總費贏每牆／每尊／每束／每柄／每床／每盤單價；
        // 新費用名已轉賬支出。
        let mosaic = parsed("馬賽克加工費 HKD 16,800.00 已付款，14項每牆馬賽克 HKD 1,200.00")
        XCTAssertEqual(mosaic.amountMinor, 1680000)
        XCTAssertEqual(mosaic.direction, .expense)
        XCTAssertEqual(parsed("金箔加工費 HKD 12,600.00 已付款，14項每尊佛像 HKD 1,200.00").amountMinor, 1260000)
        XCTAssertEqual(parsed("線香加工費 HKD 16,100.00 已付款，14項每束線香 HKD 1,200.00").amountMinor, 1610000)
        XCTAssertEqual(parsed("油紙傘加工費 HKD 14,900.00 已付款，14項每柄油紙傘 HKD 1,200.00").amountMinor, 1490000)
        XCTAssertEqual(parsed("古琴加工費 HKD 21,800.00 已付款，14項每床古琴 HKD 1,200.00").amountMinor, 2180000)
        XCTAssertEqual(parsed("象棋加工費 HKD 29,900.00 已付款，14項每盤象棋 HKD 1,200.00").amountMinor, 2990000)
        let mosaicFee = parsed("馬賽克費 HKD 17,600.00 已轉賬，手工馬賽克鑲嵌訂製")
        XCTAssertEqual(mosaicFee.amountMinor, 1760000)
        XCTAssertEqual(mosaicFee.direction, .expense)
        XCTAssertEqual(parsed("戲服費 HKD 26,500.00 已轉賬，手工粵劇戲服訂製").direction, .expense)
        XCTAssertEqual(parsed("紫砂費 HKD 20,500.00 已轉賬，手工紫砂茶壺訂製").direction, .expense)
    }

    func testRound229PendingNoticesIgnored() {
        // 試熔／試敲／試鑽／試彎／試針／試蠟／試捲／試鋸／
        // 試織通知確認後才收費、再通知。
        for message in [
            "試熔通知：琉璃燒製訂製費 HKD 26,400.00 試熔確認後才收費，試熔結果再通知",
            "試敲通知：錫器敲打訂製費 HKD 19,360.00 試敲確認後才收費，試敲結果再通知",
            "試鑽通知：椰殼雕刻訂製費 HKD 31,680.00 試鑽確認後才收費，試鑽結果再通知",
            "試彎通知：藤編傢俬訂製費 HKD 24,640.00 試彎確認後才收費，試彎結果再通知",
            "試針通知：蘇繡刺繡訂製費 HKD 38,720.00 試針確認後才收費，試針結果再通知",
            "試蠟通知：蠟染布藝訂製費 HKD 22,880.00 試蠟確認後才收費，試蠟結果再通知",
            "試捲通知：吹製玻璃訂製費 HKD 33,440.00 試捲確認後才收費，試捲結果再通知",
            "試鋸通知：根雕工藝訂製費 HKD 45,760.00 試鋸確認後才收費，試鋸結果再通知",
            "試織通知：草編織品訂製費 HKD 29,920.00 試織確認後才收費，試織結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真琉璃燒製訂製費已付款／真草編織品訂製費已付款照入。
        XCTAssertEqual(parsed("琉璃燒製訂製費 HKD 26,400.00 已付款，手工琉璃燒製訂製").amountMinor, 2640000)
        XCTAssertEqual(parsed("草編織品訂製費 HKD 29,920.00 已付款，手工草編織品訂製").amountMinor, 2992000)
    }

    func testRound229AmountAndDirection() {
        // 總費贏每批／每組／每籮／每捆／每屏／每筒／每托／
        // 每樽／每紮單價；新費用名已轉賬支出。
        let liuli = parsed("琉璃加工費 HKD 16,800.00 已付款，14項每批琉璃珠 HKD 1,200.00")
        XCTAssertEqual(liuli.amountMinor, 1680000)
        XCTAssertEqual(liuli.direction, .expense)
        XCTAssertEqual(parsed("錫器加工費 HKD 12,320.00 已付款，14項每組錫器 HKD 1,200.00").amountMinor, 1232000)
        XCTAssertEqual(parsed("椰雕加工費 HKD 20,160.00 已付款，14項每籮椰雕 HKD 1,200.00").amountMinor, 2016000)
        XCTAssertEqual(parsed("藤編加工費 HKD 15,680.00 已付款，14項每捆藤條 HKD 1,200.00").amountMinor, 1568000)
        XCTAssertEqual(parsed("蘇繡加工費 HKD 24,640.00 已付款，14項每屏蘇繡 HKD 1,200.00").amountMinor, 2464000)
        XCTAssertEqual(parsed("蠟染加工費 HKD 14,560.00 已付款，14項每筒蠟液 HKD 1,200.00").amountMinor, 1456000)
        XCTAssertEqual(parsed("玻璃加工費 HKD 21,280.00 已付款，14項每托玻璃 HKD 1,200.00").amountMinor, 2128000)
        XCTAssertEqual(parsed("根雕加工費 HKD 29,120.00 已付款，14項每樽根雕 HKD 1,200.00").amountMinor, 2912000)
        XCTAssertEqual(parsed("草編加工費 HKD 19,040.00 已付款，14項每紮草編 HKD 1,200.00").amountMinor, 1904000)
        let liuliFee = parsed("琉璃費 HKD 17,600.00 已轉賬，手工琉璃燒製訂製")
        XCTAssertEqual(liuliFee.amountMinor, 1760000)
        XCTAssertEqual(liuliFee.direction, .expense)
        XCTAssertEqual(parsed("蘇繡費 HKD 26,000.00 已轉賬，手工蘇繡刺繡訂製").direction, .expense)
        XCTAssertEqual(parsed("草編費 HKD 20,000.00 已轉賬，手工草編織品訂製").direction, .expense)
    }

    func testRound233PendingNoticesIgnored() {
        // 試點／試掐／試壓／試拋／試削／試剔／試嵌／試錘／
        // 試熨通知確認後才收費、再通知。
        for message in [
            "試點通知：景泰藍工藝訂製費 HKD 29,920.00 試點確認後才收費，試點結果再通知",
            "試掐通知：花絲鑲嵌訂製費 HKD 22,880.00 試掐確認後才收費，試掐結果再通知",
            "試壓通知：皮雕工藝訂製費 HKD 36,960.00 試壓確認後才收費，試壓結果再通知",
            "試拋通知：玉雕工藝訂製費 HKD 56,320.00 試拋確認後才收費，試拋結果再通知",
            "試削通知：竹雕工藝訂製費 HKD 24,640.00 試削確認後才收費，試削結果再通知",
            "試剔通知：核雕工藝訂製費 HKD 21,120.00 試剔確認後才收費，試剔結果再通知",
            "試嵌通知：螺鈿鑲嵌訂製費 HKD 31,680.00 試嵌確認後才收費，試嵌結果再通知",
            "試錘通知：鐵畫工藝訂製費 HKD 28,160.00 試錘確認後才收費，試錘結果再通知",
            "試熨通知：麥稈畫藝訂製費 HKD 40,480.00 試熨確認後才收費，試熨結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真景泰藍工藝訂製費已付款／真麥稈畫藝訂製費已付款照入。
        XCTAssertEqual(parsed("景泰藍工藝訂製費 HKD 29,920.00 已付款，手工景泰藍工藝訂製").amountMinor, 2992000)
        XCTAssertEqual(parsed("麥稈畫藝訂製費 HKD 40,480.00 已付款，手工麥稈畫藝訂製").amountMinor, 4048000)
    }

    func testRound233AmountAndDirection() {
        // 總費贏每對／每筐／每袋／每包／每簍／每扎／每疊／
        // 每碟／每團單價；新費用名已轉賬支出。
        let cloisonne = parsed("景泰藍加工費 HKD 19,040.00 已付款，14項每對景泰藍瓶 HKD 1,200.00")
        XCTAssertEqual(cloisonne.amountMinor, 1904000)
        XCTAssertEqual(cloisonne.direction, .expense)
        XCTAssertEqual(parsed("花絲加工費 HKD 14,560.00 已付款，14項每筐花絲料 HKD 1,200.00").amountMinor, 1456000)
        XCTAssertEqual(parsed("皮雕加工費 HKD 23,520.00 已付款，14項每袋皮料 HKD 1,200.00").amountMinor, 2352000)
        XCTAssertEqual(parsed("玉雕加工費 HKD 35,840.00 已付款，14項每包玉料 HKD 1,200.00").amountMinor, 3584000)
        XCTAssertEqual(parsed("竹雕加工費 HKD 15,680.00 已付款，14項每簍竹雕 HKD 1,200.00").amountMinor, 1568000)
        XCTAssertEqual(parsed("核雕加工費 HKD 13,440.00 已付款，14項每扎核雕 HKD 1,200.00").amountMinor, 1344000)
        XCTAssertEqual(parsed("螺鈿加工費 HKD 20,160.00 已付款，14項每疊螺鈿片 HKD 1,200.00").amountMinor, 2016000)
        XCTAssertEqual(parsed("鐵畫加工費 HKD 17,920.00 已付款，14項每碟鐵粉 HKD 1,200.00").amountMinor, 1792000)
        XCTAssertEqual(parsed("麥稈加工費 HKD 25,760.00 已付款，14項每團麥稈 HKD 1,200.00").amountMinor, 2576000)
        let cloisonneFee = parsed("景泰藍費 HKD 20,000.00 已轉賬，手工景泰藍工藝訂製")
        XCTAssertEqual(cloisonneFee.amountMinor, 2000000)
        XCTAssertEqual(cloisonneFee.direction, .expense)
        XCTAssertEqual(parsed("玉雕費 HKD 37,600.00 已轉賬，手工玉雕工藝訂製").direction, .expense)
        XCTAssertEqual(parsed("麥稈費 HKD 27,000.00 已轉賬，手工麥稈畫藝訂製").direction, .expense)
    }

    func testRound237PendingNoticesIgnored() {
        // 試銼／試刮／試劈／試割／試剖／試鏤／試鏨／試銑／
        // 試磋通知確認後才收費、再通知。
        for message in [
            "試銼通知：骨雕工藝訂製費 HKD 31,680.00 試銼確認後才收費，試銼結果再通知",
            "試刮通知：角雕工藝訂製費 HKD 25,520.00 試刮確認後才收費，試刮結果再通知",
            "試劈通知：珊瑚雕工藝訂製費 HKD 42,240.00 試劈確認後才收費，試劈結果再通知",
            "試割通知：琥珀雕工藝訂製費 HKD 29,040.00 試割確認後才收費，試割結果再通知",
            "試剖通知：水晶雕工藝訂製費 HKD 48,400.00 試剖確認後才收費，試剖結果再通知",
            "試鏤通知：瑪瑙雕工藝訂製費 HKD 36,080.00 試鏤確認後才收費，試鏤結果再通知",
            "試鏨通知：壽山石雕工藝訂製費 HKD 54,560.00 試鏨確認後才收費，試鏨結果再通知",
            "試銑通知：綠松石雕工藝訂製費 HKD 23,760.00 試銑確認後才收費，試銑結果再通知",
            "試磋通知：青金石雕工藝訂製費 HKD 33,440.00 試磋確認後才收費，試磋結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真骨雕工藝訂製費已付款／真青金石雕工藝訂製費已付款照入。
        XCTAssertEqual(parsed("骨雕工藝訂製費 HKD 31,680.00 已付款，手工骨雕工藝訂製").amountMinor, 3168000)
        XCTAssertEqual(parsed("青金石雕工藝訂製費 HKD 33,440.00 已付款，手工青金石雕工藝訂製").amountMinor, 3344000)
    }

    func testRound237AmountAndDirection() {
        // 總費贏每摞／每垛／每桶／每碗／每甕／每壇／每艙／
        // 每排／每車單價；新費用名已轉賬支出。
        let bone = parsed("骨雕加工費 HKD 20,160.00 已付款，14項每摞骨雕 HKD 1,200.00")
        XCTAssertEqual(bone.amountMinor, 2016000)
        XCTAssertEqual(bone.direction, .expense)
        XCTAssertEqual(parsed("角雕加工費 HKD 16,240.00 已付款，14項每垛角雕 HKD 1,200.00").amountMinor, 1624000)
        XCTAssertEqual(parsed("珊瑚雕加工費 HKD 26,880.00 已付款，14項每桶珊瑚珠 HKD 1,200.00").amountMinor, 2688000)
        XCTAssertEqual(parsed("琥珀雕加工費 HKD 18,480.00 已付款，14項每碗琥珀珠 HKD 1,200.00").amountMinor, 1848000)
        XCTAssertEqual(parsed("水晶雕加工費 HKD 30,800.00 已付款，14項每甕水晶雕 HKD 1,200.00").amountMinor, 3080000)
        XCTAssertEqual(parsed("瑪瑙雕加工費 HKD 22,960.00 已付款，14項每壇瑪瑙雕 HKD 1,200.00").amountMinor, 2296000)
        XCTAssertEqual(parsed("壽山石加工費 HKD 34,720.00 已付款，14項每艙壽山石雕 HKD 1,200.00").amountMinor, 3472000)
        XCTAssertEqual(parsed("綠松石加工費 HKD 15,120.00 已付款，14項每排綠松石雕 HKD 1,200.00").amountMinor, 1512000)
        XCTAssertEqual(parsed("青金石加工費 HKD 21,280.00 已付款，14項每車青金石雕 HKD 1,200.00").amountMinor, 2128000)
        let boneFee = parsed("骨雕費 HKD 21,200.00 已轉賬，手工骨雕工藝訂製")
        XCTAssertEqual(boneFee.amountMinor, 2120000)
        XCTAssertEqual(boneFee.direction, .expense)
        XCTAssertEqual(parsed("水晶雕費 HKD 32,300.00 已轉賬，手工水晶雕工藝訂製").direction, .expense)
        XCTAssertEqual(parsed("青金石費 HKD 22,300.00 已轉賬，手工青金石雕工藝訂製").direction, .expense)
    }

    func testRound241PendingNoticesIgnored() {
        // 試研／試潤／試養／試盤／試聞／試品／試燃／試薰／
        // 試沁通知確認後才收費、再通知。
        for message in [
            "試研通知：端硯工藝訂製費 HKD 34,320.00 試研確認後才收費，試研結果再通知",
            "試潤通知：田黃石工藝訂製費 HKD 51,040.00 試潤確認後才收費，試潤結果再通知",
            "試養通知：雞血石工藝訂製費 HKD 40,480.00 試養確認後才收費，試養結果再通知",
            "試盤通知：巴林石工藝訂製費 HKD 27,280.00 試盤確認後才收費，試盤結果再通知",
            "試聞通知：青田石工藝訂製費 HKD 23,760.00 試聞確認後才收費，試聞結果再通知",
            "試品通知：沉香木工藝訂製費 HKD 56,320.00 試品確認後才收費，試品結果再通知",
            "試燃通知：檀木工藝訂製費 HKD 30,800.00 試燃確認後才收費，試燃結果再通知",
            "試薰通知：黃花梨木工藝訂製費 HKD 63,360.00 試薰確認後才收費，試薰結果再通知",
            "試沁通知：紅木工藝訂製費 HKD 43,120.00 試沁確認後才收費，試沁結果再通知",
        ] {
            XCTAssertNil(BankMessageParser.parse(message), message)
        }
        // control：真端硯工藝訂製費已付款／真紅木工藝訂製費已付款照入。
        XCTAssertEqual(parsed("端硯工藝訂製費 HKD 34,320.00 已付款，手工端硯工藝訂製").amountMinor, 3432000)
        XCTAssertEqual(parsed("紅木工藝訂製費 HKD 43,120.00 已付款，手工紅木工藝訂製").amountMinor, 4312000)
    }

    func testRound241AmountAndDirection() {
        // 總費贏每丸／每縷／每瓣／每圓／每眼／每尾／每嶺／
        // 每巢／每鬃單價；新費用名已轉賬支出。
        let first = parsed("端硯加工費 HKD 21,840.00 已付款，14項每丸端硯 HKD 1,200.00")
        XCTAssertEqual(first.amountMinor, 2184000)
        XCTAssertEqual(first.direction, .expense)
        XCTAssertEqual(parsed("田黃石加工費 HKD 32,480.00 已付款，14項每縷田黃石 HKD 1,200.00").amountMinor, 3248000)
        XCTAssertEqual(parsed("雞血石加工費 HKD 25,760.00 已付款，14項每瓣雞血石 HKD 1,200.00").amountMinor, 2576000)
        XCTAssertEqual(parsed("巴林石加工費 HKD 17,360.00 已付款，14項每圓巴林石 HKD 1,200.00").amountMinor, 1736000)
        XCTAssertEqual(parsed("青田石加工費 HKD 15,120.00 已付款，14項每眼青田石 HKD 1,200.00").amountMinor, 1512000)
        XCTAssertEqual(parsed("沉香木加工費 HKD 35,840.00 已付款，14項每尾沉香木 HKD 1,200.00").amountMinor, 3584000)
        XCTAssertEqual(parsed("檀木加工費 HKD 19,600.00 已付款，14項每嶺檀木 HKD 1,200.00").amountMinor, 1960000)
        XCTAssertEqual(parsed("黃花梨木加工費 HKD 40,320.00 已付款，14項每巢黃花梨木 HKD 1,200.00").amountMinor, 4032000)
        XCTAssertEqual(parsed("紅木加工費 HKD 27,440.00 已付款，14項每鬃紅木 HKD 1,200.00").amountMinor, 2744000)
        let firstFee = parsed("端硯費 HKD 22,900.00 已轉賬，手工端硯工藝訂製")
        XCTAssertEqual(firstFee.amountMinor, 2290000)
        XCTAssertEqual(firstFee.direction, .expense)
        XCTAssertEqual(parsed("青田石費 HKD 15,900.00 已轉賬，手工青田石工藝訂製").direction, .expense)
        XCTAssertEqual(parsed("紅木費 HKD 28,800.00 已轉賬，手工紅木工藝訂製").direction, .expense)
    }

    // MARK: - v4.1.8 本機問答同義詞

    func testLocalAIThisMonthSynonyms() {
        FeatureStore.appLanguage = "zh-Hant"
        for question in ["今個月使咗幾多？", "呢個月用咗幾多？", "本月花咗幾多？", "呢個月洗咗幾多？"] {
            let answer = LocalAIAnswer.answer(question: question, transactions: [])
            XCTAssertTrue(answer.contains("0.00"), "問題「\(question)」應該答今個月支出 0，實際：\(answer)")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question))
        }
        FeatureStore.appLanguage = "system"
    }

    func testLocalAIChipQuestionsZeroData() {
        FeatureStore.appLanguage = "zh-Hant"
        for question in ["邊度使最多？", "邊間商戶使最多？", "同上個月比點？", "預算仲剩幾多？", "邊日使最多？", "訂閱每月幾多？", "淨資產幾多？"] {
            let answer = LocalAIAnswer.answer(question: question, transactions: [])
            XCTAssertFalse(answer.isEmpty, "問題「\(question)」唔應該冇答案")
            XCTAssertTrue(LocalAIAnswer.isLedgerQuestion(question: question), "問題「\(question)」應該係記帳問題")
        }
        FeatureStore.appLanguage = "system"
    }
}
