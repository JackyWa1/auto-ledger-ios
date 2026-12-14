import XCTest
@testable import AutoLedgerHK

/// Overnight round42：accounts／ledgers／balances／transfer fuzz2。
/// 貼上黐住嘅不可見格式字元（零寬空格等）以前令「現金\u{200B}」
/// 同「現金」拆做兩個戶口、繞過自己轉俾自己守衛、淨零寬字元
/// 目的地喺結餘當現金但篩選當外部；期初結餘超封頂照儲存再
/// 靜默截斷、+(5,000) 雙重標記照收做負數；戶口 picker／篩選
/// 選項 exact 去重出兩行同一戶口。
final class OvernightRound42AccountsLedgersBalancesTransferFuzzTests:
    XCTestCase {

    private var savedDefaults: [String: Any] = [:]
    private let touchedKeys = [
        "appLanguage", "hideBalances", "displayCurrency",
        "currentLedger", "ledgerNames", "openingBalances",
        "exchangeRates"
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

    private func txn(fingerprint: String,
                     amountMinor: Int = 10_000,
                     direction: TransactionDirection = .expense,
                     accountName: String = "現金",
                     destination: String = "") -> LedgerTransaction {
        let transaction = LedgerTransaction(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: "商戶",
            category: .dining, fingerprint: fingerprint,
            source: .manual, status: .confirmed,
            accountName: accountName)
        transaction.destinationAccount = destination
        transaction.ledgerName = "個人"
        return transaction
    }

    private var reference: Date {
        Date(timeIntervalSince1970: 1_800_000_000)
    }

    func testInvisibleCharactersMergeAccountIdentity() {
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("現金\u{200B}"),
            "現金")
        XCTAssertEqual(
            AccountBalanceCalculator.canonicalAccountName("\u{FEFF}Mox\u{2060}"),
            "Mox")
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "現金\u{200B}", "Cash"))
        XCTAssertTrue(AccountBalanceCalculator.matchesAccount(
            "匯豐\u{00AD}銀行", "匯豐銀行"))
        // 淨不可見字元 = 實質空白：目的地當外部，唔當現金。
        XCTAssertTrue(AccountBalanceCalculator
            .isBlankAccountName("\u{200B}\u{FEFF}"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "\u{200B}", "現金"))
        XCTAssertFalse(AccountBalanceCalculator.matchesAccount(
            "\u{200B}", "\u{200B}"))
        // 自己轉俾自己守衛繞唔過零寬字元；淨零寬目的地 = 外部。
        XCTAssertTrue(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "現金",
            destination: "現金\u{200B}"))
        XCTAssertFalse(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "現金",
            destination: "\u{200B}"))
        XCTAssertTrue(TransactionEditorView.isSelfTransfer(
            direction: .transfer, source: "\u{200B}",
            destination: "現金"))
    }

    func testInvisibleDestinationIsExternalInBalances() {
        // 轉去淨零寬字元目的地 = 轉出外部，來源照扣，
        // 唔好變自己轉俾自己淨額零、亦唔好多個隱形戶口行。
        let balances = AccountBalanceCalculator.balances(
            transactions: [
                txn(fingerprint: "r42-ext", amountMinor: 30_000,
                    direction: .transfer, accountName: "銀行",
                    destination: "\u{200B}"),
                txn(fingerprint: "r42-invis", amountMinor: 5_000,
                    direction: .expense, accountName: "銀行\u{200B}")
            ],
            openingBalances: ["銀行": 100_000],
            referenceDate: reference)
        XCTAssertEqual(balances.count, 1)
        XCTAssertEqual(balances.first?.name, "銀行")
        XCTAssertEqual(balances.first?.balanceMinor, 65_000)
        // 詳情歸屬同結餘一致：淨零寬目的地唔屬於現金。
        let transfer = txn(fingerprint: "r42-ext2",
                           direction: .transfer,
                           accountName: "銀行",
                           destination: "\u{200B}")
        XCTAssertFalse(AccountBalanceCalculator.belongsToAccount(
            transfer, account: "現金"))
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: transfer, account: "銀行"), -10_000)
        XCTAssertEqual(AccountBalanceCalculator.signedMinor(
            for: transfer, account: "現金"), 0)
    }

    func testInvisibleLedgerNameNormalizes() {
        XCTAssertEqual(
            FeatureStore.normalizedLedgerName("\u{200B}家庭\u{FEFF}"),
            "家庭")
        XCTAssertEqual(
            FeatureStore.normalizedLedgers(
                ["\u{200B}", "家庭", "\u{FEFF}家庭"]),
            ["家庭"])
        XCTAssertTrue(FeatureStore.ledgerMatches(
            "\u{200B}个人", "個人"))
        // Overnight round48 audit：淨不可見字元帳本名同自己
        // 都唔相等（空名唔係任何帳本），快路徑以前漏咗。
        XCTAssertFalse(FeatureStore.ledgerMatches(
            "\u{200B}", "\u{200B}"))
        XCTAssertFalse(FeatureStore.ledgerMatches(
            "\u{FEFF}", "個人"))
    }

    func testOpeningBalanceParserCapAndDoubleMarking() {
        // 超封頂拒絕，唔好儲存完再俾編輯頁靜默截斷。
        XCTAssertNil(OpeningBalanceParser.parseMinor(
            "2,000,000,000,000"))
        XCTAssertNil(OpeningBalanceParser.parseMinor(
            "-2,000,000,000,000"))
        XCTAssertEqual(OpeningBalanceParser.parseMinor(
            "1,000,000,000,000"),
            FeatureStore.maxConvertedMinor)
        // 括號＋符號雙重標記一律拒絕（以前 +(5) 照收負數）。
        XCTAssertNil(OpeningBalanceParser.parseMinor("+(5,000)"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("(+5,000)"))
        XCTAssertNil(OpeningBalanceParser.parseMinor("(HK$+5,000)"))
        // 正常寫法唔受影響；貼上黐住零寬字元照認。
        XCTAssertEqual(OpeningBalanceParser.parseMinor("(5,000)"),
                       -500_000)
        XCTAssertEqual(OpeningBalanceParser.parseMinor(
            "\u{200B}-HK$5,000\u{FEFF}"), -500_000)
    }

    func testDeduplicatedAccountOptionsByIdentity() {
        XCTAssertEqual(
            AccountBalanceCalculator.deduplicatedAccountOptions(
                ["現金", "Cash", "mox", "Mox", "", "\u{200B}",
                 "銀行", "bank"]),
            ["現金", "mox", "銀行"])
        // 現值寫法保留俾 picker tag 對位，就算身份重複。
        XCTAssertEqual(
            AccountBalanceCalculator.deduplicatedAccountOptions(
                ["現金", "Cash", "銀行"],
                preservingExact: ["Cash"]),
            ["現金", "Cash", "銀行"])
        // 還原自訂戶口：淨零寬名唔入清單、顯示名 canonical。
        XCTAssertEqual(
            BackupHelper.normalizedCustomAccounts(
                ["\u{200B}", "Mox\u{200B}", "mox", "Cash"]),
            ["Mox"])
    }
}
