import XCTest
@testable import AutoLedgerHK

/// Overnight round7：sheet 靜默關閉修復嘅純邏輯回歸測試。
/// View 層（凍結頂欄右上掣、錯誤文字）冇 unit test，靠 code review；
/// 呢度驗 SheetSavePolicy 三個判斷：預算金額、新增戶口重複、
/// 期初結餘唔合法名單。
final class OvernightRound7SheetSavePolicyTests: XCTestCase {

    // MARK: 預算

    func testBudgetValidAmounts() {
        XCTAssertEqual(SheetSavePolicy.budgetMinor(text: "8000"), 800_000)
        XCTAssertEqual(SheetSavePolicy.budgetMinor(text: "8,000.50"), 800_050)
        XCTAssertEqual(SheetSavePolicy.budgetMinor(text: " 100 "), 10_000)
    }

    func testBudgetInvalidAmountsReturnNil() {
        // 空／0／亂打／負數以前會靜默關 sheet 而家要留低出錯誤。
        XCTAssertNil(SheetSavePolicy.budgetMinor(text: ""))
        XCTAssertNil(SheetSavePolicy.budgetMinor(text: "   "))
        XCTAssertNil(SheetSavePolicy.budgetMinor(text: "0"))
        XCTAssertNil(SheetSavePolicy.budgetMinor(text: "abc"))
        XCTAssertNil(SheetSavePolicy.budgetMinor(text: "-500"))
        XCTAssertNil(SheetSavePolicy.budgetMinor(text: "12,34"))
    }

    // MARK: 新增戶口

    func testAddAccountNewName() {
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(rawName: "渣打銀行",
                                              customAccounts: []),
            .added("渣打銀行"))
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(rawName: "  Mox  ",
                                              customAccounts: ["渣打銀行"]),
            .added("Mox"))
    }

    func testAddAccountPresetAndAliasDuplicates() {
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(rawName: "現金",
                                              customAccounts: []),
            .presetDuplicate("現金"))
        // 別名 canonical 之後同 preset 撞，唔好靜默當加咗。
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(rawName: "Cash",
                                              customAccounts: []),
            .presetDuplicate("現金"))
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(rawName: "payme",
                                              customAccounts: []),
            .presetDuplicate("PayMe"))
    }

    func testAddAccountCustomDuplicateCaseInsensitive() {
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(rawName: "mox",
                                              customAccounts: ["Mox"]),
            .customDuplicate("mox"))
    }

    func testAddAccountEmpty() {
        XCTAssertEqual(
            SheetSavePolicy.accountAddOutcome(rawName: "   ",
                                              customAccounts: []),
            .empty)
    }

    // MARK: 期初結餘

    func testOpeningBalancesAllValid() {
        XCTAssertEqual(
            SheetSavePolicy.invalidOpeningBalanceNames(
                accountNames: ["現金", "信用卡"],
                texts: ["現金": "1000", "信用卡": "-500.25"]),
            [])
        // 空字串 = 0，跟 OpeningBalanceParser 既有語意，唔算唔合法。
        XCTAssertEqual(
            SheetSavePolicy.invalidOpeningBalanceNames(
                accountNames: ["現金"], texts: [:]),
            [])
    }

    func testOpeningBalancesInvalidNamesListed() {
        XCTAssertEqual(
            SheetSavePolicy.invalidOpeningBalanceNames(
                accountNames: ["現金", "銀行", "信用卡"],
                texts: ["現金": "abc", "銀行": "2000", "信用卡": "--5"]),
            ["現金", "信用卡"])
    }
}
