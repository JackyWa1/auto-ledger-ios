import XCTest
@testable import AutoLedgerHK

/// v4.1.11 Ching CSV 匯入測試。範例全部合成，數字跟 Wong 真檔嘅總額對帳方式一致：
/// 支出港幣總額用原檔 Amount (HKD)，唔用匯率重算。
final class ChingCSVImportTests: XCTestCase {

    private let sample = """
    \u{FEFF}Date,Type,Amount,Currency,Amount (HKD),Category,Account,To account,To amount,To currency,Note,Sub-category,Tags,Description
    2026-10-18 23:34,transfer,100.00,HKD,100.00,,信用卡,八達通,100.00,HKD,,,,Octopus top-up
    2026-10-19 12:00,expense,128.00,HKD,128.00,飲食,信用卡,,,,,,,"一蘭, 拉麵"
    2026-10-20 09:00,expense,1000,JPY,52.30,娛樂,信用卡,,,,,,,戲院
    2026-10-21 09:00,expense,50.00,CNY,54.10,拼多多💸,信用卡,,,,,,,拼多多
    2026-10-22 09:00,expense,200.00,HKD,200.00,家居,現金,,,,,,,中電
    2026-10-23 09:00,income,1000.00,HKD,1000.00,薪金,銀行,,,,,,,出糧
    """

    func testDetectAndParse() {
        XCTAssertTrue(ChingCSVImporter.isChingCSV(text: sample))
        let rows = ChingCSVImporter.parse(text: sample)
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows.filter { $0.direction == .expense }.count, 4)
        XCTAssertEqual(rows.filter { $0.direction == .transfer }.count, 1)
        XCTAssertEqual(rows.filter { $0.direction == .income }.count, 1)
        // 引號內逗號唔切開
        XCTAssertEqual(rows[1].merchant, "一蘭, 拉麵")
        // 轉賬目的地
        XCTAssertEqual(rows[0].destinationAccount, "八達通")
        XCTAssertEqual(rows[0].accountName, "信用卡")
    }

    func testHkdTotalsUseOriginalHkdAmount() {
        let rows = ChingCSVImporter.parse(text: sample)
        let expenseHkd = rows.filter { $0.direction == .expense }.reduce(0) { $0 + $1.hkdMinor }
        // 128.00 + 52.30 + 54.10 + 200.00 = 434.40
        XCTAssertEqual(expenseHkd, 43440)
        let transferHkd = rows.filter { $0.direction == .transfer }.reduce(0) { $0 + $1.hkdMinor }
        XCTAssertEqual(transferHkd, 10000)
        // 原幣保留：JPY 1000 冇小數
        let jpy = rows.first { $0.currencyCode == "JPY" }
        XCTAssertEqual(jpy?.amountMinor, 1000)
        XCTAssertEqual(jpy?.hkdMinor, 5230)
    }

    func testPreviewUnmatchedAndDedup() {
        let rows = ChingCSVImporter.parse(text: sample)
        let known: Set<String> = Set(ExpenseCategory.allCases.map { $0.rawValue })
        let preview = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: [],
            knownAccounts: ["現金", "八達通", "信用卡"],
            knownCategoryNames: known
        )
        XCTAssertEqual(preview.freshRows.count, 6)
        XCTAssertEqual(preview.duplicateCount, 0)
        XCTAssertEqual(preview.newAccounts, ["銀行"])
        // 飲食自動對餐飲唔問；拼多多💸、家居要問
        XCTAssertEqual(preview.unmatchedCategories.map { $0.name }, ["拼多多💸", "家居"])

        // 同一檔再入：全部重複，入 0 筆
        let again = ChingCSVImporter.preview(
            rows: rows,
            existingFingerprints: Set(rows.map { $0.fingerprint }),
            knownAccounts: ["現金", "八達通", "信用卡", "銀行"],
            knownCategoryNames: known
        )
        XCTAssertEqual(again.freshRows.count, 0)
        XCTAssertEqual(again.duplicateCount, 6)
    }

    func testResolveCategoryChoices() {
        let rows = ChingCSVImporter.parse(text: sample)
        let dining = rows[1]
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: dining, choices: [:]).category, .dining)

        let pinduoduo = rows[3]
        let added = ChingCSVImporter.resolveCategory(row: pinduoduo, choices: ["拼多多💸": .addNew])
        XCTAssertEqual(added.customName, "拼多多💸")
        let mapped = ChingCSVImporter.resolveCategory(row: pinduoduo, choices: ["拼多多💸": .mapTo("購物")])
        XCTAssertEqual(mapped.category, .shopping)
        XCTAssertEqual(mapped.customName, "")

        let home = rows[4]
        let homeMapped = ChingCSVImporter.resolveCategory(row: home, choices: ["家居": .mapTo("家居水電")])
        XCTAssertEqual(homeMapped.category, .home)

        let transfer = rows[0]
        XCTAssertEqual(ChingCSVImporter.resolveCategory(row: transfer, choices: [:]).customName, "轉賬")
    }

    func testMinorUnits() {
        XCTAssertEqual(ChingCSVImporter.minorUnits("1,234.50", currencyCode: "HKD"), 123450)
        XCTAssertEqual(ChingCSVImporter.minorUnits("1000", currencyCode: "JPY"), 1000)
        XCTAssertNil(ChingCSVImporter.minorUnits("", currencyCode: "HKD"))
        XCTAssertNil(ChingCSVImporter.minorUnits("0.00", currencyCode: "HKD"))
    }
}
