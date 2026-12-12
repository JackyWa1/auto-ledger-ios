import XCTest
@testable import AutoLedgerHK

/// Round 12：許願區後端／app 韌性。
/// 覆蓋列表 lossy 解碼、讚好／提交回覆容錯、錯誤本地化同離線分類、
/// 本機提交合併（KV 最終一致性）、後端長度計法對齊。
/// 全部本機合成資料，唔出網絡。
final class Round12WishlistResilienceTests: XCTestCase {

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

    private func wish(id: String, likes: Int = 0, createdAt: TimeInterval = 1_765_000_000) -> Wish {
        Wish(id: id, nickname: "貓友", category: "feature", title: "標題\(id)",
             body: "內容", likes: likes, createdAt: Date(timeIntervalSince1970: createdAt))
    }

    // MARK: - 列表解碼

    func testDecodeWishesSkipsBadElementsAndDedupes() throws {
        let json = """
        {"wishes": [
          {"id": "a", "nickname": "阿明", "category": "feature", "title": "加月曆",
           "body": "想睇每月總數", "likes": 3, "createdAt": "2026-12-01T00:00:00Z"},
          {"title": "冇 id 嗰筆要跳過"},
          null,
          "唔係 object",
          42,
          {"id": "   ", "title": "空白 id 跳過"},
          {"id": "a", "title": "重複 id 只留第一筆", "likes": 99},
          {"id": "b", "nickname": 123, "title": true, "likes": "7",
           "createdAt": "1765000000", "devReply": 5, "status": ""}
        ]}
        """
        let wishes = try WishlistAPI.decodeWishes(data: Data(json.utf8))
        XCTAssertEqual(wishes.map(\.id), ["a", "b"])
        XCTAssertEqual(wishes[0].likes, 3)
        // 欄位型別唔啱嗰筆唔拖冧列表：文字欄位變空、likes 字串照解。
        XCTAssertEqual(wishes[1].nickname, "")
        XCTAssertEqual(wishes[1].title, "")
        XCTAssertEqual(wishes[1].likes, 7)
        XCTAssertEqual(wishes[1].createdAt.timeIntervalSince1970, 1_765_000_000, accuracy: 1)
        XCTAssertNil(wishes[1].devReply)
        XCTAssertNil(wishes[1].status)
    }

    func testDecodeWishesShapes() throws {
        // wishes: null 當空列表；頂層 array 照入。
        XCTAssertEqual(try WishlistAPI.decodeWishes(data: Data(#"{"wishes": null}"#.utf8)).count, 0)
        XCTAssertEqual(try WishlistAPI.decodeWishes(data: Data(#"{"wishes": []}"#.utf8)).count, 0)
        let bare = try WishlistAPI.decodeWishes(data: Data(#"[{"id": "x", "title": "hi"}]"#.utf8))
        XCTAssertEqual(bare.map(\.id), ["x"])
        // 形狀唔啱要 throw，唔好扮空列表誤導用戶。
        XCTAssertThrowsError(try WishlistAPI.decodeWishes(data: Data(#"{"ok": true}"#.utf8)))
        XCTAssertThrowsError(try WishlistAPI.decodeWishes(data: Data(#"{"wishes": "nope"}"#.utf8)))
        XCTAssertThrowsError(try WishlistAPI.decodeWishes(data: Data("not json".utf8)))
        XCTAssertThrowsError(try WishlistAPI.decodeWishes(data: Data()))
        // 超大回覆拒絕解碼。
        let huge = Data(repeating: 0x20, count: 4_000_001)
        XCTAssertThrowsError(try WishlistAPI.decodeWishes(data: huge))
    }

    func testWishDecodeSanitizesAndClamps() throws {
        let longTitle = String(repeating: "題", count: 400)
        let json = """
        [{"id": "s", "nickname": "阿\\u0007明\\u202E", "title": "\(longTitle)",
          "body": "第一行\\n第二行\\u0000", "likes": -2,
          "createdAt": "9999-01-01T00:00:00Z"},
         {"id": "t", "likes": 1e30, "createdAt": -99999999999},
         {"id": "u", "createdAt": "2026-12-01T12:00:00"}]
        """
        let wishes = try JSONDecoder().decode([Wish].self, from: Data(json.utf8))
        XCTAssertEqual(wishes[0].nickname, "阿明")
        XCTAssertEqual(wishes[0].title.count, 300)
        XCTAssertEqual(wishes[0].body, "第一行\n第二行")
        XCTAssertEqual(wishes[0].likes, 0)
        // 未來異常日期 clamp 去 2100，唔好永遠顯示「剛剛」。
        XCTAssertEqual(wishes[0].createdAt.timeIntervalSince1970, 4_102_444_800, accuracy: 1)
        XCTAssertEqual(wishes[1].likes, 1_000_000_000)
        XCTAssertEqual(wishes[1].createdAt.timeIntervalSince1970, 0, accuracy: 1)
        // 無時區 ISO 當 UTC。
        XCTAssertEqual(wishes[2].createdAt.timeIntervalSince1970, 1_796_126_400, accuracy: 1)
    }

    // MARK: - 讚好／提交回覆

    func testDecodeLikeResponseTolerance() {
        let normal = WishlistAPI.decodeLikeResponse(
            data: Data(#"{"ok": true, "likes": 12, "liked": true, "alreadyLiked": false}"#.utf8))
        XCTAssertEqual(normal.likes, 12)
        XCTAssertTrue(normal.liked)
        XCTAssertFalse(normal.alreadyLiked)

        // alreadyLiked：就算 liked 寫 false 都係已讚，唔可以還原俾用戶重撳。
        let already = WishlistAPI.decodeLikeResponse(
            data: Data(#"{"likes": 12.0, "liked": false, "alreadyLiked": true}"#.utf8))
        XCTAssertEqual(already.likes, 12)
        XCTAssertTrue(already.liked)
        XCTAssertTrue(already.alreadyLiked)

        // 型別怪異／缺欄位：likes 解唔到就 nil（保留樂觀數字），liked 當已計到。
        let weird = WishlistAPI.decodeLikeResponse(data: Data(#"{"likes": "9", "liked": 1}"#.utf8))
        XCTAssertEqual(weird.likes, 9)
        XCTAssertTrue(weird.liked)
        let missing = WishlistAPI.decodeLikeResponse(data: Data(#"{"ok": true}"#.utf8))
        XCTAssertNil(missing.likes)
        XCTAssertTrue(missing.liked)

        // 2xx 但回覆係垃圾：唔 throw、唔還原讚好。
        let garbage = WishlistAPI.decodeLikeResponse(data: Data("<html>ok</html>".utf8))
        XCTAssertNil(garbage.likes)
        XCTAssertTrue(garbage.liked)
        let negative = WishlistAPI.decodeLikeResponse(data: Data(#"{"likes": -5, "liked": true}"#.utf8))
        XCTAssertEqual(negative.likes, 0)
    }

    func testDecodeSubmittedWishTolerance() {
        let wrapped = WishlistAPI.decodeSubmittedWish(data: Data("""
        {"ok": true, "wish": {"id": "new1", "nickname": "阿明", "category": "bug",
         "title": "報錯", "body": "內容", "likes": 0, "createdAt": "2026-12-13T00:00:00Z"}}
        """.utf8))
        XCTAssertEqual(wrapped?.id, "new1")
        // 裸 wish object 都入到；垃圾／壞 wish 回 nil，唔當提交失敗。
        XCTAssertEqual(WishlistAPI.decodeSubmittedWish(
            data: Data(#"{"id": "bare", "title": "hi"}"#.utf8))?.id, "bare")
        XCTAssertNil(WishlistAPI.decodeSubmittedWish(data: Data(#"{"ok": true}"#.utf8)))
        XCTAssertNil(WishlistAPI.decodeSubmittedWish(data: Data(#"{"wish": {"title": "冇 id"}}"#.utf8)))
        XCTAssertNil(WishlistAPI.decodeSubmittedWish(data: Data("garbage".utf8)))
    }

    func testEncodedPathComponent() {
        XCTAssertEqual(WishlistAPI.encodedPathComponent("abc-123_X.y~z"), "abc-123_X.y~z")
        XCTAssertEqual(WishlistAPI.encodedPathComponent("a/b"), "a%2Fb")
        XCTAssertEqual(WishlistAPI.encodedPathComponent("a?b#c d"), "a%3Fb%23c%20d")
        XCTAssertEqual(WishlistAPI.encodedPathComponent("../like"), "..%2Flike")
    }

    // MARK: - 錯誤訊息

    func testServerErrorLocalization() {
        FeatureStore.appLanguage = "en"
        // 後端中文 validation 訊息要譯做英文，唔好直接出中文。
        let validation = WishlistError.server(message: "標題要 2 至 60 個字",
                                              code: "validation_error", statusCode: 400)
        XCTAssertEqual(validation.errorDescription, "Title must be 2 to 60 characters.")
        let rateLimited = WishlistError.server(message: "提交太頻密，請遲啲再試（每小時最多 3 個、每日最多 10 個願望）",
                                               code: "rate_limited", statusCode: 429)
        XCTAssertTrue(rateLimited.errorDescription?.contains("too often") ?? false)
        // 未知中文訊息出英文兜底；英文原文照出。
        let unknownChinese = WishlistError.server(message: "某啲未知錯誤", code: nil, statusCode: 400)
        XCTAssertFalse(unknownChinese.errorDescription?.contains("未知") ?? true)
        let english = WishlistError.server(message: "Custom backend note", code: nil, statusCode: 400)
        XCTAssertEqual(english.errorDescription, "Custom backend note")
        // 冇訊息按 status 分。
        XCTAssertTrue(WishlistError.server(message: nil, code: nil, statusCode: 503)
            .errorDescription?.contains("unavailable") ?? false)
        XCTAssertTrue(WishlistError.server(message: nil, code: nil, statusCode: 404)
            .errorDescription?.contains("could not be found") ?? false)

        FeatureStore.appLanguage = "zh-Hant"
        XCTAssertEqual(validation.errorDescription, "標題要 2 至 60 個字")
        XCTAssertTrue(rateLimited.errorDescription?.contains("頻密") ?? false)
    }

    func testOfflineTimeoutCancellationMessages() {
        FeatureStore.appLanguage = "zh-Hant"
        let offline = WishlistError.message(for: URLError(.notConnectedToInternet))
        let timeout = WishlistError.message(for: URLError(.timedOut))
        XCTAssertTrue(offline.contains("網絡連唔到"))
        XCTAssertTrue(timeout.contains("逾時"))
        XCTAssertNotEqual(offline, timeout)
        XCTAssertTrue(WishlistError.isCancellation(URLError(.cancelled)))
        XCTAssertTrue(WishlistError.isCancellation(CancellationError()))
        XCTAssertFalse(WishlistError.isCancellation(URLError(.timedOut)))
        // 後端錯誤訊息清理：換行壓走、截長。
        XCTAssertEqual(WishlistAPI.sanitizedServerMessage("  第一行\n第二行  "), "第一行 第二行")
        XCTAssertEqual(WishlistAPI.sanitizedServerMessage(String(repeating: "x", count: 500))?.count, 200)
        XCTAssertNil(WishlistAPI.sanitizedServerMessage("   \n "))
        XCTAssertNil(WishlistAPI.sanitizedServerMessage(nil))
    }

    // MARK: - 本機提交合併

    func testMergedWishesKeepsLocalSubmittedAndLikeFloors() {
        let fetched = [wish(id: "old", likes: 5, createdAt: 1_765_000_000),
                       wish(id: "older", likes: 1, createdAt: 1_764_000_000)]
        let mine = wish(id: "mine", likes: 0, createdAt: 1_766_000_000)
        // 最新排序：自己嗰個（最新）排頭，後端未見到都唔會唔見。
        let newest = WishlistViewModel.mergedWishes(
            fetched: fetched, locallySubmitted: [mine],
            likeCountFloors: ["old": 8], sort: .newest)
        XCTAssertEqual(newest.map(\.id), ["mine", "old", "older"])
        // 讚數下限：stale 列表嘅 5 唔可以蓋過已確認嘅 8。
        XCTAssertEqual(newest[1].likes, 8)
        // 熱門排序：0 讚嘅本機許願排尾。
        let hot = WishlistViewModel.mergedWishes(
            fetched: fetched, locallySubmitted: [mine],
            likeCountFloors: [:], sort: .hot)
        XCTAssertEqual(hot.map(\.id), ["old", "older", "mine"])
        // 後端已經有自己嗰個就唔重複。
        let caughtUp = WishlistViewModel.mergedWishes(
            fetched: [mine] + fetched, locallySubmitted: [mine],
            likeCountFloors: [:], sort: .newest)
        XCTAssertEqual(caughtUp.filter { $0.id == "mine" }.count, 1)
    }

    // MARK: - 長度計法同提交驗證

    func testWishLimitsScalarCountingMatchesBackend() {
        // 家庭 emoji：1 個 grapheme、5 個 code point；後端用 code point 計。
        let family = "👨‍👩‍👧"
        XCTAssertEqual(family.count, 1)
        XCTAssertEqual(WishLimits.scalarCount(family), 5)
        XCTAssertEqual(WishLimits.truncated("abcdef", scalarLimit: 3), "abc")
        XCTAssertEqual(WishLimits.truncated("ab", scalarLimit: 3), "ab")
    }

    @MainActor
    func testSubmitValidationRejectsBeforeNetwork() async {
        FeatureStore.appLanguage = "zh-Hant"
        let defaults = UserDefaults.standard
        let savedDeviceID = defaults.string(forKey: "wishlistDeviceID")
        let savedLiked = defaults.stringArray(forKey: "wishlistLikedIDs")
        defer {
            if let savedDeviceID { defaults.set(savedDeviceID, forKey: "wishlistDeviceID") }
            if let savedLiked { defaults.set(savedLiked, forKey: "wishlistLikedIDs") }
        }
        let viewModel = WishlistViewModel()
        // 以下全部本機驗證失敗，唔應該出網絡（出咗就會唔係 validation error）。
        let invalidCases: [(nickname: String, title: String, body: String)] = [
            ("", "有效標題", "內容"),
            ("   ", "有效標題", "內容"),
            (String(repeating: "名", count: 21), "有效標題", "內容"),
            ("阿明", "x", "內容"),
            ("阿明", String(repeating: "題", count: 61), "內容"),
            ("阿明", "有效標題", ""),
            ("阿明", "有效標題", String(repeating: "文", count: 501)),
            // 101 個家庭 emoji = 101 grapheme 但 505 code point，後端會拒。
            ("阿明", "有效標題", String(repeating: "👨‍👩‍👧", count: 101))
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
                XCTFail("唔應該出網絡／其他錯誤：\(error)")
            }
        }
    }
}
