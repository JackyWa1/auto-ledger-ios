import XCTest
@testable import AutoLedgerHK

/// Round158：accounts/stats/budget/reset-hidden 新邊界
/// （避開 round146/150/154）。Web 修統計 hero／收入／轉賬
/// 清單唔跟選期、商戶詳情 exact 名、cardSettings 身份
/// 重複 banner、monthOffset 負下限、重置唔清統計全域、
/// weekly 身份拆分、預算負／NaN；Swift 修結餘總數飽和
/// 逐個加次序依賴＋排序飽和同值、預測 inf／NaN。
final class OvernightRound158AccountsStatsBudgetResetHiddenTests:
    XCTestCase {

    // MARK: - Balance totals order independence

    func testTotalsExtremesOrderIndependent() {
        let forward = AccountBalanceCalculator.totals(balances: [
            .init(name: "甲", balanceMinor: Int.max),
            .init(name: "乙", balanceMinor: Int.max),
            .init(name: "丙", balanceMinor: Int.min)
        ])
        let shuffled = AccountBalanceCalculator.totals(balances: [
            .init(name: "丙", balanceMinor: Int.min),
            .init(name: "甲", balanceMinor: Int.max),
            .init(name: "乙", balanceMinor: Int.max)
        ])
        // 真額 = Int.max（Double 量級），唔再跟次序出 -1／
        // Int.max-1 兩個答案。
        XCTAssertEqual(forward.netMinor, Int.max)
        XCTAssertEqual(shuffled.netMinor, forward.netMinor)
        XCTAssertEqual(forward.assetsMinor, Int.max)
        XCTAssertEqual(forward.liabilitiesMinor, Int.max)
    }

    func testTotalsUsesUnsaturatedDoubleBalance() {
        // 兩戶口顯示都飽和 Int.max，真額差一倍：淨值跟
        // 未飽和加總（2×真額 − 負債），唔俾飽和值夾細。
        let big = Double(Int.max) * 2
        let totals = AccountBalanceCalculator.totals(balances: [
            .init(name: "甲", balanceMinor: Int.max,
                  doubleBalanceMinor: big),
            .init(name: "乙", balanceMinor: -Int.max,
                  doubleBalanceMinor: -Double(Int.max))
        ])
        XCTAssertEqual(totals.netMinor, Int.max)
        XCTAssertEqual(totals.assetsMinor, Int.max)
        XCTAssertEqual(totals.liabilitiesMinor, Int.max)
    }

    func testTotalsNaNDoubleSkipped() {
        let totals = AccountBalanceCalculator.totals(balances: [
            .init(name: "甲", balanceMinor: 500,
                  doubleBalanceMinor: .nan),
            .init(name: "乙", balanceMinor: 300)
        ])
        XCTAssertEqual(totals.netMinor, 300)
        XCTAssertEqual(totals.assetsMinor, 300)
    }

    func testBalancesSortByUnsaturatedDouble() {
        // 期初各封頂 maxConvertedMinor，再入大額收入令
        // 兩戶口都飽和顯示；真額大嗰個排先，唔跟名。
        // 用 opening 直接構造 totals 排序經 balances()：
        // 甲／乙期初同額，甲多一筆收入，真額甲 > 乙（名排序會將乙排先）。
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            ?? .current
        let reference = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 15,
                                 hour: 12)) ?? .distantPast
        let income = LedgerTransaction(
            createdAt: reference,
            amountMinor: FeatureStore.maxConvertedMinor,
            currencyCode: "HKD",
            direction: .income,
            merchant: "測試",
            category: .salary,
            fingerprint: "round158",
            source: .manual,
            status: .confirmed,
            accountName: "甲戶口"
        )
        let balances = AccountBalanceCalculator.balances(
            transactions: [income],
            openingBalances: [
                "甲戶口": FeatureStore.maxConvertedMinor,
                "乙戶口": FeatureStore.maxConvertedMinor
            ],
            knownAccounts: ["甲戶口", "乙戶口"],
            referenceDate: reference,
            resetSchedules: [:],
            hiddenAccounts: [],
            calendar: calendar)
        XCTAssertEqual(balances.first?.name, "甲戶口")
        XCTAssertNotNil(balances.first?.doubleBalanceMinor)
    }

    // MARK: - Forecast inf / NaN

    func testForecastAverageInfiniteSampleSaturates() {
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [.infinity, .infinity]),
            Int.max)
        XCTAssertEqual(
            ForecastCalculator.averageMinor(
                doubleSamples: [-.infinity]),
            Int.min)
        // +inf 同 -inf 相抵係 NaN，跌返 0。
        XCTAssertEqual(
            ForecastCalculator.doubleAverageMinor(
                doubleSamples: [.infinity, -.infinity]),
            0)
    }

    func testForecastPredictedNaNSideIgnored() {
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: .nan, current: 100, remaining: 50),
            150)
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: 200, current: .nan, remaining: 50),
            200)
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: .nan, current: .nan, remaining: .nan),
            0)
        // 正常路徑不變：取較大邊。
        XCTAssertEqual(
            ForecastCalculator.doublePredictedMinor(
                average: 300, current: 100, remaining: 50),
            300)
    }
}
