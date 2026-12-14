import XCTest
import LocalAuthentication
@testable import AutoLedgerHK

/// Overnight round3 P2 修復回歸測試（partA–D 清單揀安全高價值）：
/// - A4 OTP 分組碼（空格／連字號／9 位）＋認證碼等字眼繞過守衛。
/// - A5 退款／轉賬／付款「待處理／待確認」變體提早入帳雙計。
/// - D§5 預算開關半接線：Widget 預算條、AI 預算卡唔跟開關。
/// - B 鎖定畫面寫死 Face ID（Duo 係 Touch ID）→ 跟 biometryType。
/// - B 英文模式原始中文直出（DisplayNames 漏網位嘅底層對照）。
/// - D§5/§8.1 hideBalances 俾 rawMessage 原文繞過；HK$ 遮唔到。
/// - D§4.2 測試通知掣三個假訊號。
final class OvernightRound3P2Tests: XCTestCase {

    private var savedLanguage: String?
    private var savedHideBalances = false

    override func setUp() {
        super.setUp()
        savedLanguage = UserDefaults.standard.string(forKey: "appLanguage")
        savedHideBalances = FeatureStore.hideBalances
    }

    override func tearDown() {
        if let savedLanguage = savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: "appLanguage")
        } else {
            UserDefaults.standard.removeObject(forKey: "appLanguage")
        }
        FeatureStore.hideBalances = savedHideBalances
        super.tearDown()
    }

    private func assertIgnored(_ message: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        if case .transaction(let txn) = BankMessageParser.parse(message) {
            XCTFail("應該忽略「\(message)」，實際入帳 "
                    + "\(txn.currencyCode) \(txn.amountMinor)",
                    file: file, line: line)
        }
    }

    private func parsedAmountMinor(_ message: String,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) -> Int {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            return txn.amountMinor
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)",
                    file: file, line: line)
            return -1
        }
    }

    // MARK: - A4 OTP 分組碼

    func testOTPSpacedAndHyphenatedCodesIgnored() {
        // 審計原例：分組碼每組 1–3 位，以前當已付款入帳。
        assertIgnored("驗證碼 1 2 3 4 5 6，你正在付款 HKD 500.00 予 APPLE")
        assertIgnored("驗證碼 123-456，你正在付款 HKD 500.00 予 APPLE")
        assertIgnored("驗證碼 123 456，你正在付款 HKD 500.00 予 APPLE")
        assertIgnored("認證碼 123456，你正在付款 HKD 500.00 予 APPLE")
        assertIgnored("安全碼 123 456，你正在付款 HKD 500.00 予 APPLE")
        assertIgnored("動態口令 123456，你正在付款 HKD 500.00 予 APPLE")
        // 9 位碼以前漏咗（只認 4–8 位）。
        assertIgnored("驗證碼 123456789，你正在付款 HKD 500.00 予 APPLE")
    }

    func testOTPCompletedTransactionStillParses() {
        // 完成字眼豁免保留：分組碼＋付款成功照入帳。
        XCTAssertEqual(
            parsedAmountMinor("驗證碼 1 2 3 4 5 6，付款成功 HKD 500.00 予 APPLE"),
            50000)
        // 冇 OTP 字眼嘅正常簽賬唔受影響（日期唔當碼）。
        XCTAssertEqual(
            parsedAmountMinor("HSBC: 信用卡簽賬 HKD 500.00，商戶：APPLE，2026-12-15"),
            50000)
    }

    // MARK: - A5 待處理／待確認變體

    func testPendingStatusVariantsIgnored() {
        assertIgnored("HSBC: 退款待處理 HKD 59.00，商戶：HKTVmall")
        assertIgnored("HSBC: 待退款 HKD 59.00，商戶：HKTVmall")
        assertIgnored("中銀香港: 轉賬待處理 HKD 500.00，收款人：LEE SIU MING")
        assertIgnored("付款待確認 HKD 500.00")
    }

    func testPendingCompletedControlsStillParse() {
        // 真完成嗰陣照入帳，唔好俾待處理字眼誤吞。
        XCTAssertEqual(
            parsedAmountMinor("HSBC: 退款已入賬 HKD 59.00，商戶：HKTVmall"),
            5900)
        XCTAssertEqual(
            parsedAmountMinor("HSBC: 退款成功 HKD 59.00，商戶：HKTVmall"),
            5900)
        XCTAssertEqual(
            parsedAmountMinor("中銀香港: 轉賬成功 HKD 500.00，收款人：LEE SIU MING"),
            50000)
    }

    // MARK: - 預算開關（Widget／AI）

    func testBudgetToggleGatesWidgetAndAI() {
        XCTAssertEqual(
            FeatureVisibilityPolicy.widgetBudgetMinor(
                budgetEnabled: true, budgetMinor: 310000),
            310000)
        XCTAssertEqual(
            FeatureVisibilityPolicy.widgetBudgetMinor(
                budgetEnabled: false, budgetMinor: 310000),
            0)
        XCTAssertEqual(
            FeatureVisibilityPolicy.aiBudgetDisplayMinor(
                budgetEnabled: true, budgetMinor: 310000),
            310000)
        XCTAssertEqual(
            FeatureVisibilityPolicy.aiBudgetDisplayMinor(
                budgetEnabled: false, budgetMinor: 310000),
            0)
    }

    // MARK: - 生物辨識種類（Duo Touch ID）

    func testBiometryKindMapping() {
        XCTAssertEqual(AppLockPolicy.biometryKind(.faceID), .faceID)
        XCTAssertEqual(AppLockPolicy.biometryKind(.touchID), .touchID)
        XCTAssertEqual(AppLockPolicy.biometryKind(.none), .none)
        XCTAssertEqual(AppLockPolicy.BiometryKind.touchID.symbolName, "touchid")
        XCTAssertEqual(AppLockPolicy.BiometryKind.touchID.zhName, "Touch ID")
        XCTAssertEqual(AppLockPolicy.BiometryKind.faceID.symbolName, "faceid")
        XCTAssertEqual(AppLockPolicy.BiometryKind.none.symbolName, "lock.fill")
        XCTAssertEqual(AppLockPolicy.BiometryKind.none.zhName, "生物辨識")
        XCTAssertEqual(AppLockPolicy.BiometryKind.none.enName, "Biometrics")
    }

    // MARK: - 英文模式顯示名

    func testDisplayNamesLocalizedForLeakSites() {
        // 商戶規則 picker／期初結餘行／預算戶口拆分改用
        // DisplayNames.localized，底層對照要齊呢啲名。
        FeatureStore.appLanguage = "en"
        XCTAssertEqual(DisplayNames.localized("餐飲"), "Dining")
        XCTAssertEqual(DisplayNames.localized("現金"), "Cash")
        XCTAssertEqual(DisplayNames.localized("信用卡"), "Credit Card")
        // 用戶自訂名唔喺對照表就原樣出，唔好變空白。
        XCTAssertEqual(DisplayNames.localized("我間舖"), "我間舖")
        FeatureStore.appLanguage = "zh-Hant"
        XCTAssertEqual(DisplayNames.localized("餐飲"), "餐飲")
        XCTAssertEqual(DisplayNames.localized("現金"), "現金")
    }

    // MARK: - hideBalances rawMessage 遮罩

    func testMaskedRawMessageHidesNumbersWhenHideBalancesOn() {
        let raw = "HSBC: 信用卡簽賬 HKD 500.00，商戶：APPLE，"
            + "卡尾號 1234，結餘 HKD 12,345.67"
        let masked = FeatureStore.maskedRawMessageText(
            raw, hideBalances: true)
        XCTAssertFalse(masked.contains("500"))
        XCTAssertFalse(masked.contains("1234"))
        XCTAssertFalse(masked.contains("12,345"))
        XCTAssertTrue(masked.contains("APPLE"))
        XCTAssertTrue(masked.contains("****"))
        // 關咗隱藏原文照出，核對唔受影響。
        XCTAssertEqual(
            FeatureStore.maskedRawMessageText(raw, hideBalances: false),
            raw)
    }

    func testMaskedTextCoversHKDollarSign() {
        FeatureStore.hideBalances = true
        XCTAssertEqual(
            FeatureStore.maskedText("總額 HK$1,000.00"),
            "總額 ****")
        XCTAssertEqual(
            FeatureStore.maskedText("總額 HKD 1,000.00"),
            "總額 ****")
        FeatureStore.hideBalances = false
        XCTAssertEqual(
            FeatureStore.maskedText("總額 HK$1,000.00"),
            "總額 HK$1,000.00")
    }

    // MARK: - 測試通知假訊號

    func testTestNotificationPolicyOutcomes() {
        XCTAssertEqual(
            TestNotificationPolicy.outcome(
                masterEnabled: true, captureEnabled: true, authorized: true),
            .send)
        // 總開關關：以前靜默冇反應。
        XCTAssertEqual(
            TestNotificationPolicy.outcome(
                masterEnabled: false, captureEnabled: true, authorized: true),
            .masterOff)
        // 擷取開關關：以前照彈，俾假訊號。
        XCTAssertEqual(
            TestNotificationPolicy.outcome(
                masterEnabled: true, captureEnabled: false, authorized: true),
            .captureOff)
        // 系統授權被拒：以前擷取開關關嗰陣警告唔出。
        XCTAssertEqual(
            TestNotificationPolicy.outcome(
                masterEnabled: true, captureEnabled: true, authorized: false),
            .authorizationDenied)
        // 次序：總開關優先講。
        XCTAssertEqual(
            TestNotificationPolicy.outcome(
                masterEnabled: false, captureEnabled: false, authorized: false),
            .masterOff)
    }
}
