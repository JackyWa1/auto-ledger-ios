import XCTest
@testable import AutoLedgerHK

/// Round14 安全／私隱審核守衛。
final class Round14SecurityPrivacyTests: XCTestCase {

    /// 備份檔可分享，原始銀行訊息（可能有結餘／卡資料）唔可以入去；
    /// 交易本身照樣入，唔影響還原。
    func testBackupExcludesRawMessage() throws {
        let marker = "RAW-BANK-MESSAGE-MARKER-14"
        let transaction = LedgerTransaction(
            amountMinor: 6800,
            currencyCode: "HKD",
            direction: .expense,
            merchant: "麥當勞",
            category: .dining,
            cardLast4: "1234",
            sender: "HSBC",
            rawMessage: marker + " 結餘 HKD 999,999",
            fingerprint: "round14-raw",
            source: .shortcut
        )
        let data = try XCTUnwrap(BackupHelper.makeBackupData(transactions: [transaction]))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(marker), "備份檔唔可以包含原始銀行訊息")
        XCTAssertTrue(text.contains("麥當勞"), "交易本身要照入備份")
        XCTAssertTrue(text.contains("round14-raw"), "fingerprint 要保留俾還原去重")
    }

    /// PIN 鎖定期內 verify 本身要拒絕（唔淨靠 UI disable），
    /// 而且唔加失敗計數，免得鎖定期被無限延長。
    func testPinVerifyRefusesWhileLockedWithoutCounting() {
        let savedAttempts = AIPinStore.failedAttempts
        let savedLockedUntil = AIPinStore.lockedUntil
        defer {
            AIPinStore.failedAttempts = savedAttempts
            AIPinStore.lockedUntil = savedLockedUntil
        }
        AIPinStore.failedAttempts = 3
        AIPinStore.lockedUntil = Date().addingTimeInterval(60)
        XCTAssertTrue(AIPinStore.isLocked)
        XCTAssertFalse(AIPinStore.verify("000000"))
        XCTAssertEqual(AIPinStore.failedAttempts, 3,
                       "鎖定期內嘅嘗試唔可以加計數延長鎖定")
    }
}
