import XCTest
@testable import AutoLedgerHK

/// Overnight round35：onboarding／settings／reset／wishlist／privacy。
/// 覆蓋許願分類正規化、提交／顯示消毒、grapheme 安全截斷、
/// 分類儲存守衛、權限文案本地化。全部本機合成資料，唔出網絡。
final class OvernightRound35OnboardingSettingsResetWishlistPrivacyTests: XCTestCase {

    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        savedLanguage = FeatureStore.appLanguage
    }

    override func tearDown() {
        if let savedLanguage {
            FeatureStore.appLanguage = savedLanguage
        }
        super.tearDown()
    }

    // MARK: - Wishlist 分類正規化

    func testWishCategoryNormalization() throws {
        // 後端接受中文分類名提交，其他客戶端嘅許願要篩得到。
        XCTAssertEqual(WishCategory.normalizedCode("新功能"), "feature")
        XCTAssertEqual(WishCategory.normalizedCode("報錯"), "bug")
        XCTAssertEqual(WishCategory.normalizedCode("改進建議"), "improvement")
        XCTAssertEqual(WishCategory.normalizedCode("改善"), "improvement")
        XCTAssertEqual(WishCategory.normalizedCode("其他"), "other")
        XCTAssertEqual(WishCategory.normalizedCode(" Feature "), "feature")
        XCTAssertEqual(WishCategory.normalizedCode("BUG"), "bug")
        // 認唔到原樣保留，顯示照出原文。
        XCTAssertEqual(WishCategory.normalizedCode("something-else"), "something-else")

        let json = """
        [{"id": "a", "category": "新功能", "title": "加月曆"},
         {"id": "b", "category": "報錯", "title": "閃退"},
         {"id": "c", "category": "unknown-cat", "title": "未知分類"}]
        """
        let wishes = try WishlistAPI.decodeWishes(data: Data(json.utf8))
        XCTAssertEqual(wishes.map(\.category), ["feature", "bug", "unknown-cat"])
        // 篩選比 rawValue：正規化後篩得到。
        XCTAssertEqual(
            wishes.filter { $0.category == WishCategory.feature.rawValue }.map(\.id),
            ["a"])

        FeatureStore.appLanguage = "en"
        XCTAssertEqual(WishCategory.displayName(for: "新功能"), "New feature")
        XCTAssertEqual(WishCategory.displayName(for: "unknown-cat"), "unknown-cat")
    }

    // MARK: - Wishlist 消毒

    func testServerMessageStripsBidiAndZeroWidth() {
        let raw = "提交\u{202E}失敗\u{200B}，請\u{2066}再試\u{2069}"
        XCTAssertEqual(WishlistAPI.sanitizedServerMessage(raw), "提交失敗，請再試")
        XCTAssertNil(WishlistAPI.sanitizedServerMessage("\u{202E}\u{200B}"))
    }

    func testCleanedTextStripsZeroWidthButKeepsZWJ() {
        XCTAssertEqual(Wish.cleanedText("阿\u{200B}明\u{2060}", limit: 100), "阿明")
        // ZWJ 保留，組合 emoji 唔散開。
        XCTAssertEqual(Wish.cleanedText("👨‍👩‍👧", limit: 100), "👨‍👩‍👧")
    }

    // Round108：WishlistViewModel 係 @MainActor class，async test
    // 冇 @MainActor 會喺 init() 度 compile error（expression is
    // 'async' but is not marked with 'await'），同 Round12 嗰個
    // 同名 test 一樣加返。
    @MainActor
    func testSubmitRejectsControlOnlyFieldsBeforeNetwork() async {
        FeatureStore.appLanguage = "zh-Hant"
        let viewModel = WishlistViewModel()
        // 清理後變空／太短，要喺本機驗證擋走，唔可以公開提交。
        let invalidCases: [(nickname: String, title: String, body: String)] = [
            ("\u{202E}\u{200B}", "有效標題", "內容"),
            ("阿明", "\u{202E}x", "內容"),
            ("阿明", "有效標題", "\u{0007}\u{202E}")
        ]
        for invalid in invalidCases {
            do {
                try await viewModel.submit(nickname: invalid.nickname, category: .feature,
                                           title: invalid.title, body: invalid.body)
                XCTFail("應該驗證失敗：\(invalid)")
            } catch let error as WishlistError {
                guard case .validation = error else {
                    XCTFail("應該係 validation error，實際：\(error)")
                    continue
                }
            } catch {
                XCTFail("應該係 WishlistError，實際：\(error)")
            }
        }
    }

    func testTruncatedDoesNotSplitGrapheme() {
        // 家庭 emoji 係 5 個 scalar，截斷唔可以切一半。
        XCTAssertEqual(WishLimits.truncated("a👨‍👩‍👧b", scalarLimit: 6), "a👨‍👩‍👧")
        XCTAssertEqual(WishLimits.truncated("👨‍👩‍👧", scalarLimit: 4), "")
        // 膚色修飾（2 scalar）唔可以剩低半個。
        XCTAssertEqual(WishLimits.truncated("👍🏽x", scalarLimit: 1), "")
        XCTAssertEqual(WishLimits.truncated("👍🏽x", scalarLimit: 2), "👍🏽")
        // 未超限原樣回。
        XCTAssertEqual(WishLimits.truncated("阿明", scalarLimit: 20), "阿明")
    }

    // MARK: - 分類儲存守衛

    func testCategorySavePolicy() {
        let builtIns: Set<String> = ["餐飲", "交通"]
        // 新增重名（大小寫變體都算）擋。
        XCTAssertEqual(
            CategorySavePolicy.decision(oldName: nil, savedName: "travel",
                                        existingNames: ["Travel"], builtInNames: builtIns),
            .duplicateName)
        // 改名撞另一個現有分類擋，唔靜靜雞合併。
        XCTAssertEqual(
            CategorySavePolicy.decision(oldName: "旅行", savedName: "寵物",
                                        existingNames: ["旅行", "寵物"], builtInNames: builtIns),
            .duplicateName)
        // 改緊嗰個本身（換圖示／顏色）照存。
        XCTAssertEqual(
            CategorySavePolicy.decision(oldName: "旅行", savedName: "旅行",
                                        existingNames: ["旅行", "寵物"], builtInNames: builtIns),
            .allow)
        // 內置分類改名擋；同名換圖示照存。
        XCTAssertEqual(
            CategorySavePolicy.decision(oldName: "餐飲", savedName: "美食",
                                        existingNames: ["餐飲"], builtInNames: builtIns),
            .builtInRename)
        XCTAssertEqual(
            CategorySavePolicy.decision(oldName: "餐飲", savedName: "餐飲",
                                        existingNames: ["餐飲"], builtInNames: builtIns),
            .allow)
        // 全新名照存。
        XCTAssertEqual(
            CategorySavePolicy.decision(oldName: nil, savedName: "寵物",
                                        existingNames: ["旅行"], builtInNames: builtIns),
            .allow)
    }

    // MARK: - 權限文案本地化

    func testUsageDescriptionsLocalized() throws {
        // 英文用戶唔應該見到中文權限彈窗（project.yml 只有中文，
        // 靠 en.lproj/InfoPlist.strings 覆蓋）。
        let keys = [
            "NSCameraUsageDescription",
            "NSPhotoLibraryUsageDescription",
            "NSMicrophoneUsageDescription",
            "NSSpeechRecognitionUsageDescription",
            "NSFaceIDUsageDescription"
        ]
        for localization in ["en", "zh-Hant"] {
            let lprojPath = try XCTUnwrap(
                Bundle.main.path(forResource: localization, ofType: "lproj"),
                "搵唔到 \(localization).lproj")
            let stringsPath = (lprojPath as NSString)
                .appendingPathComponent("InfoPlist.strings")
            let text = try String(
                contentsOf: URL(fileURLWithPath: stringsPath), encoding: .utf8)
            for key in keys {
                // .strings 每行 "KEY" = "VALUE";，抽 VALUE 檢查。
                let line = try XCTUnwrap(
                    text.components(separatedBy: "\n")
                        .first { $0.hasPrefix("\"\(key)\"") },
                    "\(localization) 缺 \(key)")
                let value = line
                    .components(separatedBy: "\" = \"").last?
                    .replacingOccurrences(of: "\";", with: "") ?? ""
                XCTAssertFalse(value.isEmpty, "\(localization) \(key) 空值")
                if localization == "en" {
                    XCTAssertFalse(
                        value.unicodeScalars.contains {
                            (0x4E00...0x9FFF).contains($0.value)
                        },
                        "英文權限文案唔應該有中文：\(key) = \(value)")
                }
            }
        }
    }
}
