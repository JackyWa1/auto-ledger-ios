import XCTest
@testable import AutoLedgerHK

/// Round25：搜尋／篩選審查。
/// 以前嘅缺口：帳目搜尋原字串直比——頭尾空格、多關鍵字、
/// 全形英文、重音字全部搵唔到；自訂分類名搜唔到；分類／
/// 戶口／標籤存中文、顯示英文，照畫面打英文搵唔到；轉賬
/// 目的地戶口搜唔到；戶口篩選有狀態冇入口；分類篩選 raw
/// 同自訂任一中都算，同畫面顯示對唔上；標籤篩選大小寫
/// 變體唔中；商戶規則搜尋搜唔到顯示緊嘅戶口，冇結果仲
/// 話「未有學習紀錄」；訂閱目錄英文分類／計劃名搜唔到。
final class Round25SearchFilterTests: XCTestCase {

    private func txn(fingerprint: String,
                     amountMinor: Int = 34250,
                     direction: TransactionDirection = .expense,
                     merchant: String = "麥當勞",
                     category: ExpenseCategory = .dining,
                     accountName: String = "八達通") -> LedgerTransaction {
        LedgerTransaction(
            amountMinor: amountMinor, currencyCode: "HKD",
            direction: direction, merchant: merchant, category: category,
            fingerprint: fingerprint, source: .manual,
            status: .confirmed, accountName: accountName)
    }

    private func apply(_ transactions: [LedgerTransaction],
                       search: String = "",
                       category: String = "全部",
                       account: String = "全部",
                       direction: String = "全部",
                       tag: String = "全部",
                       tags: [String: [String]] = [:],
                       includeAmount: Bool = true) -> [LedgerTransaction] {
        LedgerFilter.apply(
            transactions, searchText: search, category: category,
            account: account, directionLabel: direction, tag: tag,
            tagsFor: { tags[$0.fingerprint] ?? [] },
            includeAmount: includeAmount)
    }

    // MARK: - 正規化／分詞

    func testWhitespaceOnlySearchIsInactive() {
        XCTAssertFalse(LedgerSearch.isActive(""))
        XCTAssertFalse(LedgerSearch.isActive("   "))
        XCTAssertFalse(LedgerSearch.isActive("　\n"))
        XCTAssertTrue(LedgerSearch.isActive(" 麥當勞 "))
        XCTAssertFalse(LedgerFilter.isFiltering(
            searchText: "  ", category: "全部", account: "全部",
            directionLabel: "全部", tag: "全部"))
        XCTAssertTrue(LedgerFilter.isFiltering(
            searchText: "", category: "餐飲", account: "全部",
            directionLabel: "全部", tag: "全部"))
    }

    func testTrimAndMultiTokenAcrossFields() {
        let tx = txn(fingerprint: "a")
        XCTAssertEqual(apply([tx], search: " 麥當勞 ").count, 1)
        // 兩個詞分佈喺商戶＋分類，詞序調轉都要中。
        XCTAssertEqual(apply([tx], search: "麥當勞 餐飲").count, 1)
        XCTAssertEqual(apply([tx], search: "餐飲 麥當勞").count, 1)
        XCTAssertEqual(apply([tx], search: "麥當勞 交通").count, 0)
    }

    func testFullWidthAndDiacriticFolding() {
        let mtr = txn(fingerprint: "mtr", merchant: "ＭＴＲ", category: .transport)
        XCTAssertEqual(apply([mtr], search: "MTR").count, 1)
        XCTAssertEqual(apply([mtr], search: "ｍｔｒ").count, 1)
        let cafe = txn(fingerprint: "cafe", merchant: "Café de Coral")
        XCTAssertEqual(apply([cafe], search: "cafe").count, 1)
        XCTAssertEqual(apply([cafe], search: "CAFÉ").count, 1)
    }

    func testEqualFoldsCaseAndWidth() {
        XCTAssertTrue(LedgerSearch.equal("mox", "Mox"))
        XCTAssertTrue(LedgerSearch.equal("Ｍｏｘ", "Mox"))
        XCTAssertFalse(LedgerSearch.equal("Mox", "恒生"))
    }

    // MARK: - 中英雙向／自訂分類／目的地戶口

    func testSearchMatchesChineseAndEnglishNames() {
        let tx = txn(fingerprint: "a")
        XCTAssertEqual(apply([tx], search: "Dining").count, 1)
        XCTAssertEqual(apply([tx], search: "餐飲").count, 1)
        XCTAssertEqual(apply([tx], search: "Octopus").count, 1)
        XCTAssertEqual(apply([tx], search: "八達通").count, 1)
    }

    func testCustomCategorySearchableAndFilterUsesDisplayed() {
        let pet = txn(fingerprint: "pet", merchant: "寵物店", category: .other)
        pet.customCategoryName = "寵物"
        XCTAssertEqual(apply([pet], search: "寵物").count, 1)
        XCTAssertEqual(apply([pet], category: "寵物").count, 1)
        // 畫面顯示「寵物」，篩底層 raw「其他」唔應該出。
        XCTAssertEqual(apply([pet], category: "其他").count, 0)
    }

    func testTransferDestinationAccountSearchAndFilter() {
        let topUp = txn(fingerprint: "top", direction: .transfer,
                        merchant: "增值", category: .transport,
                        accountName: "銀行")
        topUp.destinationAccount = "八達通"
        XCTAssertEqual(apply([topUp], search: "八達通").count, 1)
        XCTAssertEqual(apply([topUp], search: "Octopus").count, 1)
        XCTAssertEqual(apply([topUp], account: "八達通").count, 1)
        XCTAssertEqual(apply([topUp], account: "銀行").count, 1)
        XCTAssertEqual(apply([topUp], account: "現金").count, 0)
    }

    func testAccountFilterCaseVariant() {
        let tx = txn(fingerprint: "a", accountName: "mox")
        XCTAssertEqual(apply([tx], account: "Mox").count, 1)
    }

    // MARK: - 標籤／方向／金額

    func testTagSearchAndFilter() {
        let tx = txn(fingerprint: "a")
        let tags = ["a": ["旅行", "Travel"]]
        XCTAssertEqual(apply([tx], search: "#旅行", tags: tags).count, 1)
        XCTAssertEqual(apply([tx], search: "旅行", tags: tags).count, 1)
        XCTAssertEqual(apply([tx], tag: "旅行", tags: tags).count, 1)
        XCTAssertEqual(apply([tx], tag: "travel", tags: tags).count, 1)
        XCTAssertEqual(apply([tx], tag: "公司", tags: tags).count, 0)
    }

    func testDirectionFilter() {
        let expense = txn(fingerprint: "e")
        let income = txn(fingerprint: "i", direction: .income, merchant: "薪金")
        XCTAssertEqual(apply([expense, income], direction: "支出").map(\.fingerprint), ["e"])
        XCTAssertEqual(apply([expense, income], direction: "收入").map(\.fingerprint), ["i"])
        XCTAssertEqual(apply([expense, income], search: "income").map(\.fingerprint), ["i"])
    }

    func testAmountSearchAndHiddenBalancesGuard() {
        let tx = txn(fingerprint: "a", amountMinor: 123450)
        XCTAssertEqual(apply([tx], search: "1234").count, 1)
        XCTAssertEqual(apply([tx], search: "1,234.50").count, 1)
        XCTAssertEqual(apply([tx], search: "1234.5").count, 1)
        // 隱藏結餘嗰陣唔俾用金額探邊筆係邊個數。
        XCTAssertEqual(apply([tx], search: "1234", includeAmount: false).count, 0)
        XCTAssertEqual(apply([tx], search: "麥當勞", includeAmount: false).count, 1)
    }

    // MARK: - 訂閱目錄

    func testSubscriptionCatalogBilingualMultiToken() {
        let byEnglishCategory = HKSubscriptionCatalog.filtered(
            searchText: "utilities", category: nil)
        XCTAssertTrue(byEnglishCategory.contains { $0.name == "中電" })

        let swapped = HKSubscriptionCatalog.filtered(
            searchText: "standard netflix", category: nil)
        XCTAssertEqual(swapped.map(\.name), ["Netflix"])

        let chinese = HKSubscriptionCatalog.filtered(
            searchText: "標準 netflix", category: nil)
        XCTAssertEqual(chinese.map(\.name), ["Netflix"])

        let fullWidth = HKSubscriptionCatalog.filtered(
            searchText: "ｎｅｔｆｌｉｘ", category: nil)
        XCTAssertTrue(fullWidth.contains { $0.name == "Netflix" })

        // 分類篩選同搜尋一齊用：Netflix 唔係 utilities。
        let combined = HKSubscriptionCatalog.filtered(
            searchText: "netflix", category: .utilities)
        XCTAssertTrue(combined.isEmpty)
    }
}
