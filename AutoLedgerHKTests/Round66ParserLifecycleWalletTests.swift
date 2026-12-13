import XCTest
@testable import AutoLedgerHK

/// Round66 parser round3：交易生命週期（沖正 reversal／
/// 作廢 void／凍結解除 hold released／拒付 chargeback／
/// 部分退款金額）、Tap&Go／BoC Pay／PayPal／八達通銀包
/// 錢包戶口、AlipayHK 兌現、虛擬銀行寄件人。
/// 作廢／凍結解除／處理中錢冇郁要忽略，沖正／拒付入賬／
/// 部分退款係收入抵銷原支出、拒付撤銷重新扣賬係支出；
/// 每類都有 completed control，唔好淨係驗忽略、誤殺真
/// 交易都唔知。
final class Round66ParserLifecycleWalletTests: XCTestCase {

    private var savedCustomCategories: [CustomCategory] = []
    private var savedDisplayCurrency: String?

    override func setUp() {
        super.setUp()
        savedCustomCategories = FeatureStore.customCategories
        FeatureStore.customCategories = []
        savedDisplayCurrency = UserDefaults.standard.string(forKey: "displayCurrency")
        FeatureStore.displayCurrency = "HKD"
    }

    override func tearDown() {
        FeatureStore.customCategories = savedCustomCategories
        if let savedDisplayCurrency {
            UserDefaults.standard.set(savedDisplayCurrency, forKey: "displayCurrency")
        } else {
            UserDefaults.standard.removeObject(forKey: "displayCurrency")
        }
        super.tearDown()
    }

    // MARK: - helpers

    private func assertIgnored(_ messages: [String],
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        for message in messages {
            let detailed = BankMessageParser.parseDetailed(message)
            guard case .ignored = detailed.result else {
                XCTFail("預期被忽略但入咗帳：\(message)",
                        file: file, line: line)
                continue
            }
            // Hard ignore：捷徑金額欄位 fallback 都唔可以救返入帳。
            XCTAssertEqual(detailed.ignoreKind?.blocksAmountFallback, true,
                           message, file: file, line: line)
        }
    }

    private func assertParsed(
        _ message: String, amountMinor: Int,
        direction: TransactionDirection,
        merchant: String? = nil,
        category: ExpenseCategory? = nil,
        accountName: String? = nil,
        destinationAccount: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        switch BankMessageParser.parse(message) {
        case .ignored(let reason):
            XCTFail("預期成功解析但被忽略（\(reason)）：\(message)",
                    file: file, line: line)
        case .transaction(let parsed):
            XCTAssertEqual(parsed.amountMinor, amountMinor, message,
                           file: file, line: line)
            XCTAssertEqual(parsed.direction, direction, message,
                           file: file, line: line)
            if let merchant {
                XCTAssertEqual(parsed.merchant, merchant, message,
                               file: file, line: line)
            }
            if let category {
                XCTAssertEqual(parsed.category, category, message,
                               file: file, line: line)
            }
            if let accountName {
                XCTAssertEqual(parsed.accountName, accountName, message,
                               file: file, line: line)
            }
            if let destinationAccount {
                XCTAssertEqual(parsed.destinationAccount, destinationAccount,
                               message, file: file, line: line)
            }
        }
    }

    private func assertPair(
        merchant: String, message: String,
        source: String, destination: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let pair = BankMessageParser.transferAccounts(
            merchant: merchant, message: message)
        XCTAssertEqual(pair?.source, source, message, file: file, line: line)
        XCTAssertEqual(pair?.destination, destination, message,
                       file: file, line: line)
    }

    // MARK: - 作廢 void／凍結解除 hold released：忽略，正式簽賬照入

    func testVoidAndHoldReleasedIgnored() {
        assertIgnored([
            "酒店預授權已作廢 HKD 5,000.00，商戶：曼谷酒店",
            "Authorization voided: HKD 5,000.00 hold at Bangkok Hotel",
            "Void successful HKD 200.00, merchant: Apple Store",
            "取消授權 HKD 200.00，商戶：Apple Store",
            "酒店預授權凍結已解除 HKD 5,000.00，商戶：曼谷酒店",
            "Hold released: HKD 5,000.00 authorization hold at Bangkok Hotel",
            "Pre-authorization hold has been released HKD 5,000.00",
            // 簡體作废正規化後一樣忽略。
            "酒店预授权已作废 HKD 5,000.00，商户：曼谷酒店",
        ])
        // Completed controls：解除凍結後正式簽賬係真支出、
        // 按金真退回係真收入、作廢費係真費用，唔俾守衛吞。
        assertParsed(
            "預授權凍結已解除，正式簽賬成功 HKD 3,200.00，商戶：曼谷酒店",
            amountMinor: 320000, direction: .expense, merchant: "曼谷酒店")
        assertParsed(
            "酒店按金已退回 HKD 5,000.00，商戶：曼谷酒店",
            amountMinor: 500000, direction: .income, merchant: "曼谷酒店")
        assertParsed(
            "支票作廢費 HKD 50.00 已扣賬",
            amountMinor: 5000, direction: .expense)
    }

    // MARK: - 沖正 reversal：完成入收入，處理中忽略

    func testReversalIncomeAndPendingIgnored() {
        assertIgnored([
            "沖正處理中 HKD 100.00，商戶：百佳",
            "交易沖正處理中 HKD 100.00，商戶：百佳",
            "Reversal pending HKD 100.00, merchant: PARKnSHOP",
        ])
        // Completed controls：沖正完成係錢返嚟，收入抵銷
        // 原支出，商戶分類照原商戶。
        assertParsed(
            "HSBC：交易沖正 HKD 100.00，商戶：百佳",
            amountMinor: 10000, direction: .income,
            merchant: "百佳", category: .supermarket)
        assertParsed(
            "原交易 HKD 100.00 已沖正，沖正金額 HKD 100.00，商戶：百佳",
            amountMinor: 10000, direction: .income, merchant: "百佳")
        assertParsed(
            "Transaction reversal credited HKD 100.00, merchant: PARKnSHOP, original transaction HKD 100.00",
            amountMinor: 10000, direction: .income, merchant: "PARKnSHOP")
        // 簡體冲正／商户正規化後一樣收入。
        assertParsed(
            "交易冲正 HKD 100.00，商户：百佳",
            amountMinor: 10000, direction: .income, merchant: "百佳")
    }

    // MARK: - 拒付 chargeback：入賬收入、處理中忽略、撤銷重新扣賬支出

    func testChargebackLifecycle() {
        assertIgnored([
            "拒付爭議處理中 HKD 800.00，商戶：淘寶",
            "Chargeback under review: HKD 800.00, merchant: Taobao",
            "已提交拒付申請 HKD 800.00，商戶：淘寶",
        ])
        // Completed controls：拒付成功入賬收入（揀拒付額
        // 唔係原交易額）、拒付撤銷重新扣賬支出、拒付
        // 手續費支出。
        assertParsed(
            "拒付成功，HKD 800.00 已入賬，商戶：淘寶，原交易 HKD 800.00",
            amountMinor: 80000, direction: .income,
            merchant: "淘寶", category: .shopping)
        assertParsed(
            "Chargeback credited HKD 800.00, merchant: Taobao, original transaction HKD 800.00",
            amountMinor: 80000, direction: .income, merchant: "Taobao")
        assertParsed(
            "拒付撤銷，重新扣賬 HKD 800.00，商戶：淘寶",
            amountMinor: 80000, direction: .expense, merchant: "淘寶")
        assertParsed(
            "Chargeback reversal: HKD 800.00 was debited, merchant: Taobao",
            amountMinor: 80000, direction: .expense, merchant: "Taobao")
        assertParsed(
            "拒付手續費 HKD 100.00 已扣賬",
            amountMinor: 10000, direction: .expense)
    }

    // MARK: - 部分退款金額：揀退款額唔係原交易額／餘額

    func testPartialRefundAmountSelection() {
        assertIgnored([
            "部分退款處理中 HKD 30.00，原交易 HKD 100.00，商戶：百佳",
            "原付款成功 HKD 100.00，退款處理中 HKD 30.00，商戶：百佳",
        ])
        // 原交易喺前、退款喺後；退款喺前、原交易喺後；
        // 英文兩種次序；順帶餘額都唔可以拎錯金額。
        assertParsed(
            "原交易 HKD 100.00，部分退款 HKD 30.00 已入賬，商戶：百佳",
            amountMinor: 3000, direction: .income,
            merchant: "百佳", category: .supermarket)
        assertParsed(
            "退款金額 HKD 30.00，原交易金額 HKD 100.00，商戶：百佳",
            amountMinor: 3000, direction: .income, merchant: "百佳")
        assertParsed(
            "Partial refund HKD 30.00 credited, original transaction HKD 100.00, merchant: PARKnSHOP",
            amountMinor: 3000, direction: .income, merchant: "PARKnSHOP")
        assertParsed(
            "Original transaction HKD 100.00, partial refund of HKD 30.00 credited, merchant: PARKnSHOP",
            amountMinor: 3000, direction: .income, merchant: "PARKnSHOP")
        assertParsed(
            "部分退款 HKD 30.00 已入賬，原交易 HKD 100.00，餘額 HKD 1,000.00，商戶：百佳",
            amountMinor: 3000, direction: .income, merchant: "百佳")
    }

    // MARK: - Tap&Go／BoC Pay／PayPal／八達通銀包戶口

    func testWalletAccounts() {
        // 錢包付款商戶消費照支出跟商戶分類，戶口推斷入返
        // 各自錢包，唔跌做現金／銀行。
        assertParsed(
            "Tap&Go付款成功 HKD 68.00，商戶：麥當勞",
            amountMinor: 6800, direction: .expense,
            merchant: "麥當勞", category: .dining)
        assertParsed(
            "BoC Pay付款成功 HKD 68.00，商戶：惠康",
            amountMinor: 6800, direction: .expense,
            merchant: "惠康", category: .supermarket)
        assertParsed(
            "PayPal付款成功 HKD 120.00，商戶：Netflix",
            amountMinor: 12000, direction: .expense,
            merchant: "Netflix", category: .subscription)
        assertParsed(
            "八達通銀包付款成功 HKD 45.00，商戶：麥當勞",
            amountMinor: 4500, direction: .expense,
            merchant: "麥當勞", category: .dining)
        // 八達通車費照舊支出交通，唔俾錢包表搶。
        assertParsed(
            "八達通扣賬 HKD 12.50，商戶：港鐵",
            amountMinor: 1250, direction: .expense, category: .transport)
        // PayPal 收款係收入，唔係朋友轉帳。
        assertParsed(
            "PayPal收款成功 HKD 500.00 已入賬",
            amountMinor: 50000, direction: .income)

        let inferCases: [(String?, String, String)] = [
            ("Tap&Go", "付款成功 HKD 68.00，商戶：麥當勞", "Tap&Go"),
            (nil, "拍住賞付款成功 HKD 68.00，商戶：麥當勞", "Tap&Go"),
            ("BoC Pay", "付款成功 HKD 68.00，商戶：惠康", "BoC Pay"),
            (nil, "BoC Pay付款成功 HKD 68.00，中銀信用卡", "BoC Pay"),
            ("PayPal", "付款成功 HKD 120.00，商戶：Netflix", "PayPal"),
            (nil, "貝寶付款成功 HKD 120.00，商戶：Netflix", "PayPal"),
            (nil, "八達通銀包付款成功 HKD 45.00，商戶：麥當勞", "八達通"),
        ]
        for (sender, message, expected) in inferCases {
            XCTAssertEqual(
                BankMessageParser.inferAccountName(
                    sender: sender, message: message),
                expected, message)
        }

        // 增值／提現／轉帳俾朋友係轉賬，雙邊入返各自錢包。
        assertParsed(
            "Tap&Go增值 HKD 200.00 已扣賬",
            amountMinor: 20000, direction: .transfer, category: .other,
            accountName: "銀行", destinationAccount: "Tap&Go")
        assertParsed(
            "BoC Pay增值 HKD 200.00 已扣賬",
            amountMinor: 20000, direction: .transfer, category: .other,
            accountName: "銀行", destinationAccount: "BoC Pay")
        assertParsed(
            "PayPal增值 HKD 500.00 已扣賬",
            amountMinor: 50000, direction: .transfer, category: .other,
            accountName: "銀行", destinationAccount: "PayPal")
        assertParsed(
            "Tap&Go提現至銀行 HKD 500.00",
            amountMinor: 50000, direction: .transfer, category: .other,
            accountName: "Tap&Go", destinationAccount: "銀行")
        assertParsed(
            "BoC Pay提現至銀行 HKD 500.00",
            amountMinor: 50000, direction: .transfer, category: .other,
            accountName: "BoC Pay", destinationAccount: "銀行")
        assertParsed(
            "PayPal提現至銀行 HKD 1,000.00",
            amountMinor: 100000, direction: .transfer, category: .other,
            accountName: "PayPal", destinationAccount: "銀行")
        assertParsed(
            "Tap&Go轉帳俾朋友 HKD 300.00，收款人：陳大文",
            amountMinor: 30000, direction: .transfer, category: .other,
            accountName: "Tap&Go", destinationAccount: "")
        assertParsed(
            "PayPal轉帳俾朋友 HKD 300.00，收款人：陳大文",
            amountMinor: 30000, direction: .transfer, category: .other,
            accountName: "PayPal", destinationAccount: "")
        // 八達通銀包增值入八達通、轉帳俾朋友由八達通出。
        assertParsed(
            "八達通銀包增值 HKD 250.00 已扣賬",
            amountMinor: 25000, direction: .transfer,
            destinationAccount: "八達通")
        assertParsed(
            "八達通銀包轉帳俾朋友 HKD 100.00，收款人：陳大文",
            amountMinor: 10000, direction: .transfer,
            accountName: "八達通", destinationAccount: "")
        assertPair(merchant: "BoC Pay轉帳俾朋友",
                   message: "BoC Pay轉帳俾朋友 HKD 300.00",
                   source: "BoC Pay", destination: "")
    }

    // MARK: - AlipayHK 兌現：提現轉賬，支票／積分兌現唔入

    func testAlipayHKCashOut() {
        assertIgnored([
            "AlipayHK兌現申請已提交 HKD 500.00，處理中",
            "兌現處理中 HKD 500.00",
            "支票待兌現 HKD 10,000.00",
        ])
        // Completed controls：兌現成功去銀行係 AlipayHK →
        // 銀行轉賬（有空格都認），唔係收入。
        assertParsed(
            "AlipayHK兌現成功 HKD 500.00，已存入銀行戶口",
            amountMinor: 50000, direction: .transfer, category: .other,
            accountName: "AlipayHK", destinationAccount: "銀行")
        assertParsed(
            "AlipayHK 兌現成功 HKD 500.00，已存入銀行戶口",
            amountMinor: 50000, direction: .transfer, category: .other,
            accountName: "AlipayHK", destinationAccount: "銀行")
        assertPair(merchant: "支付寶兌現",
                   message: "支付寶兌現 HKD 500.00",
                   source: "AlipayHK", destination: "銀行")
        // 支票兌現係支票入賬收入、積分兌現係回贈收入，
        // 唔好當錢包提現轉賬。
        assertParsed(
            "支票兌現成功 HKD 10,000.00 已入賬",
            amountMinor: 1000000, direction: .income,
            destinationAccount: "")
        assertParsed(
            "AlipayHK積分兌現 HKD 50.00 已存入AlipayHK餘額",
            amountMinor: 5000, direction: .income,
            destinationAccount: "")
        // AlipayHK 商戶付款照舊支出跟商戶分類。
        assertParsed(
            "AlipayHK付款成功 HKD 68.00，商戶：惠康",
            amountMinor: 6800, direction: .expense,
            merchant: "惠康", category: .supermarket)
    }

    // MARK: - 虛擬銀行寄件人

    func testDigitalBankSenders() {
        // Mox 照舊信用卡、ZA 照舊銀行，其餘虛擬銀行入銀行，
        // 唔跌做現金。
        let senders: [(String, String)] = [
            ("Mox", "信用卡"), ("ZA Bank", "銀行"),
            ("Livi", "銀行"), ("理慧銀行", "銀行"),
            ("WeLab Bank", "銀行"), ("匯立銀行", "銀行"),
            ("Fusion Bank", "銀行"), ("富融銀行", "銀行"),
            ("Ant Bank", "銀行"), ("螞蟻銀行", "銀行"),
            ("Airstar Bank", "銀行"), ("天星銀行", "銀行"),
            ("PAO Bank", "銀行"), ("平安壹賬通", "銀行"),
        ]
        for (sender, expected) in senders {
            XCTAssertEqual(
                BankMessageParser.inferAccountName(
                    sender: sender,
                    message: "付款成功 HKD 68.00，商戶：惠康"),
                expected, sender)
            assertParsed(
                "\(sender)：付款成功 HKD 68.00，商戶：惠康",
                amountMinor: 6800, direction: .expense,
                merchant: "惠康", category: .supermarket)
        }
        // 裸 Fusion 係超市、裸平安係保險，唔好當虛擬銀行。
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: nil, message: "Fusion付款成功 HKD 150.00，商戶：Fusion"),
            "現金")
        assertParsed(
            "Fusion付款成功 HKD 150.00，商戶：Fusion",
            amountMinor: 15000, direction: .expense)
        XCTAssertEqual(
            BankMessageParser.inferAccountName(
                sender: "平安保險", message: "付款成功 HKD 68.00，商戶：惠康"),
            "現金")
    }

    // MARK: - Mox exact bug／OK便利店／available credit

    func testMoxCashbackSpendingRegression() {
        // Exact bug：交易已完成＋已消費＋可獲 CashBack，
        // 金額係消費額支出，永遠唔可以當回贈收入／推廣。
        assertParsed(
            "交易已完成並可賺取現金回贈 你已在Hutchison Telecom消費HKD148.00，可獲1% CashBack",
            amountMinor: 14800, direction: .expense,
            merchant: "Hutchison Telecom", category: .home)
        // Control：真回贈入賬照舊收入。
        assertParsed(
            "現金回贈 HKD 50.00 已入賬",
            amountMinor: 5000, direction: .income)
    }

    func testOKConvenienceStoreMerchant() {
        assertParsed(
            "於OK便利店消費 HKD 25.00",
            amountMinor: 2500, direction: .expense,
            merchant: "OK便利店", category: .convenience)
        assertParsed(
            "OK便利店付款成功 HKD 25.00",
            amountMinor: 2500, direction: .expense,
            merchant: "OK便利店", category: .convenience)
        assertParsed(
            "OK 便利店 HKD 25.00",
            amountMinor: 2500, direction: .expense,
            category: .convenience)
    }

    func testAvailableCreditPlusCharge() {
        // 簽賬額贏可用信用額，兩個次序都揀簽賬額。
        assertParsed(
            "HSBC: Card charged HKD 500.00 at PARKnSHOP. Available credit HKD 20,000.00",
            amountMinor: 50000, direction: .expense, merchant: "PARKnSHOP")
        assertParsed(
            "Available credit HKD 20,000.00. Card charged HKD 500.00 at PARKnSHOP.",
            amountMinor: 50000, direction: .expense, merchant: "PARKnSHOP")
        assertParsed(
            "信用卡簽賬 HKD 500.00，商戶：百佳，可用信用額 HKD 20,000.00",
            amountMinor: 50000, direction: .expense,
            merchant: "百佳", category: .supermarket)
        // Control：淨可用信用額冇簽賬，照舊忽略。
        assertIgnored([
            "Available credit HKD 20,000.00",
            "可用信用額 HKD 20,000.00",
        ])
    }

    // MARK: - 捷徑 fallback 共用判斷

    func testShortcutFallbackHelpers() {
        for title in ["交易沖正", "部分退款", "拒付已入賬"] {
            XCTAssertTrue(BankMessageParser.looksLikeIncome(title), title)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: title, message: ""), title)
        }
        for title in ["預授權作廢", "凍結解除", "部分退款處理中",
                      "拒付撤銷重新扣賬"] {
            XCTAssertFalse(BankMessageParser.looksLikeIncome(title), title)
        }
        XCTAssertTrue(BankMessageParser.isKnownExpenseMerchant(
            merchant: "麥當勞", message: ""))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "Tap&Go增值 HKD 200.00"))
        XCTAssertTrue(BankMessageParser.hasStrongTransferWording(
            "AlipayHK兌現 HKD 500.00"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "交易沖正 HKD 100.00 轉賬成功"))
        XCTAssertFalse(BankMessageParser.hasStrongTransferWording(
            "PayPal付款成功 HKD 120.00，商戶：Netflix"))
        for merchant in ["Tap&Go增值", "BoC Pay提現",
                         "PayPal轉帳俾朋友", "AlipayHK兌現"] {
            XCTAssertEqual(
                BankMessageParser.category(merchant: merchant, message: ""),
                .other, merchant)
            XCTAssertFalse(BankMessageParser.isKnownExpenseMerchant(
                merchant: merchant, message: ""), merchant)
        }
        XCTAssertEqual(
            BankMessageParser.category(merchant: "麥當勞", message: ""),
            .dining)
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "交易沖正", message: "交易沖正 HKD 100.00"))
        XCTAssertNil(BankMessageParser.transferAccounts(
            merchant: "支票", message: "支票兌現成功 HKD 10,000.00 已入賬"))
    }
}
