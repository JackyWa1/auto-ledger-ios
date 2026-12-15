import XCTest
@testable import AutoLedgerHK

/// Overnight round10：戶口／結餘／轉賬審計回歸。
/// - 戶口頁總資產／負債／淨值飽和加總（Int 極端唔 crash）。
/// - 戶口詳情歸屬／有號金額：收入支出只認來源，目的地舊值
///   唔再令交易出現喺冇計佢結餘嘅戶口。
/// - 轉俾自己防呆認別名／大小寫／全形，空來源（當現金）→現金
///   都擋；目的地空仍然係轉出外部。
/// - 期初結餘解析：全形括號負數唔再變正資產、全形負號／
///   貨幣、HK$(5,000)、銀行尾負號；雙重否定唔合法。
/// - 卡還款 banner：卡名撞「現金」唔准記錄自己轉俾自己。
/// - Ching CSV：非轉賬目的地舊值唔存；新戶口身份去重，
///   Cash／mox 唔再報做新戶口。
final class OvernightRound10AccountsBalanceTransferTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency", "currentLedger",
        "openingBalances", "exchangeRates"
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
        FeatureStore.currentLedger = "個人"
        FeatureStore.openingBalances = [:]
        UserDefaults.standard.removeObject(forKey: "exchangeRates")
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

    private func txn(
        amountMinor: Int = 10000,
        direction: TransactionDirection = .expense,
        accountName: String = "銀行",
        destinationAccount: String = ""
    ) -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: date(2026, 12, 1),
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: "測試商戶",
            category: .other,
            fingerprint: UUID().uuidString,
            source: .manual,
            status: .confirmed,
            accountName: accountName)
        transaction.destinationAccount = destinationAccount
        return transaction
    }

    // MARK: - 戶口頁總數飽和

    func testTotalsNormalAndExtremes() {
        let normal = AccountBalanceCalculator.totals(balances: [
            .init(name: "銀行", balanceMinor: 500000),
            .init(name: "信用卡", balanceMinor: -200000),
            .init(name: "現金", balanceMinor: 0)
        ])
        XCTAssertEqual(normal.netMinor, 300000)
        XCTAssertEqual(normal.assetsMinor, 500000)
        XCTAssertEqual(normal.liabilitiesMinor, 200000)

        let extremes = AccountBalanceCalculator.totals(balances: [
            .init(name: "甲", balanceMinor: Int.max),
            .init(name: "乙", balanceMinor: Int.max),
            .init(name: "丙", balanceMinor: Int.min)
        ])
        XCTAssertEqual(extremes.assetsMinor, Int.max)
        XCTAssertEqual(extremes.liabilitiesMinor, Int.max)
        // Round158 fuzz：未飽和 Double 加總、最後先飽和——
        // 以前飽和逐個加出 -1，調轉次序出 Int.max-1，
        // 淨值跟次序跳；真額量級係 Int.max。
        XCTAssertEqual(extremes.netMinor, Int.max)
    }

    // MARK: - 詳情歸屬／有號金額

    func testStaleDestinationDoesNotBelongToDestinationAccount() {
        // 支出帶住目的地舊值：只屬於來源，目的地戶口詳情唔出、
        // 有號金額唔可以當目的地嘅支出。
        let expense = txn(direction: .expense, accountName: "信用卡",
                          destinationAccount: "八達通")
        XCTAssertTrue(AccountBalanceCalculator.belongsToAccount(
            expense, account: "信用卡"))
        XCTAssertFalse(AccountBalanceCalculator.belongsToAccount(
            expense, account: "八達通"))
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: expense, account: "信用卡"), -10000)
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: expense, account: "八達通"), 0)

        let income = txn(direction: .income, accountName: "銀行",
                         destinationAccount: "現金")
        XCTAssertFalse(AccountBalanceCalculator.belongsToAccount(
            income, account: "現金"))
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: income, account: "銀行"), 10000)
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: income, account: "現金"), 0)
    }

    func testTransferSignedMinorAndEmptySourceIsCash() {
        let transfer = txn(direction: .transfer, accountName: "銀行",
                           destinationAccount: "Mox")
        XCTAssertTrue(AccountBalanceCalculator.belongsToAccount(
            transfer, account: "mox"))
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: transfer, account: "銀行"), -10000)
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: transfer, account: "MOX"), 10000)
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: transfer, account: "現金"), 0)

        // 空來源當現金（同 balances 一致）；空目的地係外部，
        // 唔屬於任何戶口。
        let external = txn(direction: .transfer, accountName: "",
                           destinationAccount: "")
        XCTAssertTrue(AccountBalanceCalculator.belongsToAccount(
            external, account: "現金"))
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: external, account: "現金"), -10000)

        let selfTransfer = txn(direction: .transfer, accountName: "Cash",
                               destinationAccount: "現金")
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: selfTransfer, account: "現金"), 0)
    }

    // MARK: - 轉俾自己防呆

    func testSelfTransferAliases() {
        XCTAssertTrue(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "Cash", destination: "現金"))
        XCTAssertTrue(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "Mox", destination: "mox"))
        XCTAssertTrue(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: " 銀行 ", destination: "Bank"))
        // 空來源結餘當現金：空→現金係自己轉俾自己。
        XCTAssertTrue(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "", destination: "現金"))
        // 目的地空／全空格 = 轉出外部，唔擋。
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "銀行", destination: ""))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "", destination: "  "))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "", destination: "銀行"))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .expense, source: "Cash", destination: "現金"))
    }

    // MARK: - 期初結餘解析

    func testOpeningBalanceParserFullWidthAndForms() {
        // 全形括號負數以前跌落中文 fallback 變正數。
        XCTAssertEqual(OpeningBalanceParser.parseMinor("（５，０００）"),
                       -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("－5000"), -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("ＨＫ＄888.80"), 88880)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("HK$(5,000)"), -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("5,000-"), -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("(HK$5,000)"), -500000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor("-HK$5,000"), -500000)
        // 雙重否定／殘缺括號唔合法，唔好估。
        XCTAssertNil(OpeningBalanceParser.parseMinor("(-5,000)"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("-(5,000)"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("(5,000)-"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("-5,000-"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("--5"))
    }

    // MARK: - 卡還款自己轉俾自己

    func testCanRecordRepaymentTransfer() {
        XCTAssertTrue(CardRepaymentHelper.canRecordRepaymentTransfer(
            ruleName: "恒生信用卡"))
        XCTAssertTrue(CardRepaymentHelper.canRecordRepaymentTransfer(
            ruleName: "信用卡"))
        // Round126：來源避開張卡本身（現金卡由八達通還），
        // 唔再自己轉自己，可以記錄。
        XCTAssertTrue(CardRepaymentHelper.canRecordRepaymentTransfer(
            ruleName: "現金", hiddenAccounts: []))
        XCTAssertTrue(CardRepaymentHelper.canRecordRepaymentTransfer(
            ruleName: "Cash", hiddenAccounts: []))
        XCTAssertFalse(CardRepaymentHelper.canRecordRepaymentTransfer(
            ruleName: ""))
        XCTAssertFalse(CardRepaymentHelper.canRecordRepaymentTransfer(
            ruleName: "  "))
    }

    // MARK: - Ching CSV 目的地／新戶口身份

    func testChingCSVStaleDestinationAndAliasNewAccounts() {
        let text = """
        Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,Note,Description
        2026-10-18 12:00,expense,128.00,HKD,128.00,飲食,Cash,八達通,,拉麵
        2026-10-19 12:00,transfer,500.00,HKD,500.00,,銀行,mox,,轉去 Mox
        2026-10-20 12:00,expense,50.00,HKD,50.00,飲食,Mox,,,咖啡
        """
        let rows = ChingCSVImporter.parse(text: text)
        XCTAssertEqual(rows.count, 3)
        // 非轉賬目的地舊值唔存；轉賬照存。
        XCTAssertEqual(rows[0].destinationAccount, "")
        XCTAssertEqual(rows[1].destinationAccount, "mox")

        let preview = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: [],
            knownAccounts: AccountBalanceCalculator.presetAccounts,
            knownCategoryNames: Set(
                ExpenseCategory.allCases.map { $0.rawValue }))
        // Cash 係 preset 現金別名，唔係新戶口；mox／Mox 同一戶口
        // 只報一次（第一次出現嘅寫法）。
        XCTAssertEqual(preview.newAccounts, ["mox"])
        XCTAssertEqual(preview.accounts, ["Cash", "銀行", "mox"])
    }
}
