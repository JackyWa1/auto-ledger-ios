import XCTest
import SwiftData
@testable import AutoLedgerHK

/// Round21：錯誤訊息 UX 審計。以前多處直接拼
/// error.localizedDescription（系統語言同 app 語言唔一致就
/// 睇唔明、可能帶路徑／技術細節）、淨講「失敗」唔講有冇
/// 入帳同下一步、儲存失敗照報成功／照 dismiss、備份產生
/// 失敗靜靜雞冇反應、Face ID 自己取消都出「驗證失敗」。
/// 統一出口 UserFacingError：跟 app 語言、講明咩冇做到＋
/// 下一步、取消唔出訊息、永遠唔拼系統原文。
final class Round21ErrorMessagesUXTests: XCTestCase {

    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        savedLanguage = UserDefaults.standard.string(forKey: "appLanguage")
    }

    override func tearDown() {
        if let savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: "appLanguage")
        } else {
            UserDefaults.standard.removeObject(forKey: "appLanguage")
        }
        super.tearDown()
    }

    private let allKinds: [UserFacingError.Kind] = [
        .save, .importFile, .importSave, .restoreSave,
        .backupCreate, .reset, .recognition, .recording, .fileRead
    ]

    // MARK: - 每種失敗：雙語、講明冇做到乜＋下一步

    func testEveryKindIsBilingualAndActionable() {
        for kind in allKinds {
            let zh = UserFacingError.message(kind, code: "zh-Hant")
            let en = UserFacingError.message(kind, code: "en")
            XCTAssertFalse(zh.isEmpty, "\(kind)")
            XCTAssertFalse(en.isEmpty, "\(kind)")
            XCTAssertNotEqual(zh, en, "\(kind) 英文介面唔可以出中文原文")
            // 中文訊息唔可以混入英文句子、反之亦然（專有名詞除外，
            // 呢批訊息本身冇專有名詞）。
            XCTAssertTrue(zh.contains("。"), "\(kind) zh: \(zh)")
            XCTAssertTrue(en.contains("."), "\(kind) en: \(en)")
            XCTAssertFalse(en.contains("。"), "\(kind) en: \(en)")
        }
    }

    func testSaveMessageSaysNotRecordedAndNextStep() {
        let zh = UserFacingError.message(.save, code: "zh-Hant")
        XCTAssertTrue(zh.contains("未入帳"), zh)
        XCTAssertTrue(zh.contains("再試"), zh)
        let en = UserFacingError.message(.save, code: "en")
        XCTAssertTrue(en.contains("not recorded"), en)
        XCTAssertTrue(en.contains("try again"), en)
    }

    func testImportMessagesSayNothingAdded() {
        XCTAssertTrue(UserFacingError.message(.importFile, code: "zh-Hant").contains("冇加入"))
        XCTAssertTrue(UserFacingError.message(.importSave, code: "en").contains("no transactions were added"))
        XCTAssertTrue(UserFacingError.message(.fileRead, code: "zh-Hant").contains("冇匯入"))
        XCTAssertTrue(UserFacingError.message(.backupCreate, code: "zh-Hant").contains("冇分享"))
        XCTAssertTrue(UserFacingError.message(.recognition, code: "zh-Hant").contains("冇入帳"))
        XCTAssertTrue(UserFacingError.message(.recording, code: "en").contains("nothing was recorded"))
    }

    func testRestoreSaveMessageIsHonestAboutSettings() {
        // Round6：交易先 save 成功先套用設定，失敗嗰陣要講明
        // 交易冇入帳、設定未改變（以前調轉次序，設定先冇咗）。
        let zh = UserFacingError.message(.restoreSave, code: "zh-Hant")
        XCTAssertTrue(zh.contains("設定亦未改變"), zh)
        XCTAssertTrue(zh.contains("再還原一次"), zh)
        let read = UserFacingError.message(.restoreRead, code: "en")
        XCTAssertTrue(read.contains("nothing was restored"), read)
    }

    func testResetMessageWarnsPartlyCleared() {
        XCTAssertTrue(UserFacingError.message(.reset, code: "zh-Hant").contains("一部份"))
        XCTAssertTrue(UserFacingError.message(.reset, code: "en").contains("partly cleared"))
    }

    // MARK: - 取消唔係錯誤；真錯誤唔拼系統原文

    func testCancellationProducesNoMessage() {
        XCTAssertNil(UserFacingError.message(for: CancellationError(), kind: .importFile, code: "zh-Hant"))
        XCTAssertNil(UserFacingError.message(for: URLError(.cancelled), kind: .importFile, code: "en"))
        // 揀檔器取消：NSCocoaErrorDomain / NSUserCancelledError。
        let pickerCancel = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        XCTAssertTrue(UserFacingError.isCancellation(pickerCancel))
        XCTAssertNil(UserFacingError.message(for: pickerCancel, kind: .importFile, code: "zh-Hant"))
    }

    func testRealErrorNeverLeaksSystemDescription() {
        let raw = NSError(
            domain: NSCocoaErrorDomain, code: 513,
            userInfo: [NSLocalizedDescriptionKey: "The file couldn't be saved in /private/var/mobile/secret-path"])
        let message = UserFacingError.message(for: raw, kind: .save, code: "en")
        XCTAssertNotNil(message)
        XCTAssertFalse(message?.contains("/private/") ?? true, message ?? "")
        XCTAssertFalse(message?.contains("513") ?? true, message ?? "")
        XCTAssertEqual(message, UserFacingError.message(.save, code: "en"))
    }

    func testNonCancellationErrorsAreNotCancellation() {
        XCTAssertFalse(UserFacingError.isCancellation(URLError(.notConnectedToInternet)))
        XCTAssertFalse(UserFacingError.isCancellation(
            NSError(domain: NSCocoaErrorDomain, code: 260)))
    }

    // MARK: - Face ID 取消 vs 真失敗

    func testAuthCancellationCodes() {
        // LAError: userCancel -2 / systemCancel -4 / appCancel -9。
        XCTAssertTrue(UserFacingError.isAuthCancellation(code: -2))
        XCTAssertTrue(UserFacingError.isAuthCancellation(code: -4))
        XCTAssertTrue(UserFacingError.isAuthCancellation(code: -9))
        // authenticationFailed -1 / biometryLockout -8 係真失敗。
        XCTAssertFalse(UserFacingError.isAuthCancellation(code: -1))
        XCTAssertFalse(UserFacingError.isAuthCancellation(code: -8))
        XCTAssertFalse(UserFacingError.isAuthCancellation(code: 0))
    }

    // MARK: - PIN 剩餘機會文法

    func testPinAttemptsSingularAndPlural() {
        XCTAssertEqual(
            UserFacingError.pinAttemptsMessage(left: 1, code: "en"),
            "Wrong PIN. 1 attempt left.")
        XCTAssertEqual(
            UserFacingError.pinAttemptsMessage(left: 4, code: "en"),
            "Wrong PIN. 4 attempts left.")
        XCTAssertTrue(
            UserFacingError.pinAttemptsMessage(left: 1, code: "zh-Hant").contains("仲有 1 次"))
    }

    // MARK: - 捷徑 dialog 唔好雙句號

    func testIgnoredDialogDoesNotDoublePeriod() {
        FeatureStore.appLanguage = "zh-Hant"
        let saveReason = UserFacingError.message(.save)
        let dialog = ImportOutcome.ignored(reason: saveReason).dialogText
        XCTAssertTrue(dialog.hasPrefix("冇入帳："), dialog)
        XCTAssertFalse(dialog.contains("。。"), dialog)

        FeatureStore.appLanguage = "en"
        let enDialog = ImportOutcome.ignored(
            reason: UserFacingError.message(.save)).dialogText
        XCTAssertTrue(enDialog.hasPrefix("Not added: "), enDialog)
        XCTAssertFalse(enDialog.contains(".."), enDialog)
    }

    func testIgnoredDialogStillAddsPeriodToBareReason() {
        FeatureStore.appLanguage = "zh-Hant"
        XCTAssertEqual(
            ImportOutcome.ignored(reason: "似係推廣訊息，已忽略").dialogText,
            "冇入帳：似係推廣訊息，已忽略。")
    }

    // MARK: - 還原／匯入錯誤講明冇匯入

    @MainActor
    func testRestoreGarbageSaysNothingRestored() throws {
        FeatureStore.appLanguage = "zh-Hant"
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let message = BackupHelper.restore(
            data: Data("not a backup".utf8),
            context: container.mainContext, mode: .merge)
        XCTAssertTrue(message.contains("冇還原任何數據"), message)
        XCTAssertTrue(message.contains("請揀返"), message)
    }

    func testFailureToastIsNotSuccessStyled() {
        FeatureStore.appLanguage = "zh-Hant"
        let toast = RecordSuccessToast.failure(UserFacingError.message(.save))
        XCTAssertTrue(toast.isFailure)
        XCTAssertEqual(toast.title, "儲存唔到")
        XCTAssertEqual(toast.systemImage, "exclamationmark.triangle.fill")
        XCTAssertFalse(RecordSuccessToast.custom("記錄成功").isFailure)
    }

    @MainActor
    func testImportEmptyAndHeaderOnlySayNothingImported() throws {
        FeatureStore.appLanguage = "zh-Hant"
        let container = try ModelContainer(
            for: LedgerTransaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let empty = StatementImporter.importCSV(
            text: "", context: container.mainContext, ledgerName: "個人")
        XCTAssertTrue(empty.contains("冇匯入任何數據"), empty)
        let headerOnly = StatementImporter.importCSV(
            text: "Date,Description,Amount\n",
            context: container.mainContext, ledgerName: "個人")
        XCTAssertTrue(headerOnly.contains("冇匯入任何數據"), headerOnly)
    }
}
