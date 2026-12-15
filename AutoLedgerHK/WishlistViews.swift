import SwiftUI

// MARK: - 許願意見區（內置許願牆）
//
// 設定 → 許願意見區入嚟：公開許願列表（熱門／最新）、分類篩選、
// 提許願表單、許願詳情＋讚好（每部裝置每個許願只讚一次）、開發者回覆。
// 後端 API contract：
//   GET  {base}/api/wishes?sort=hot|new
//        -> { wishes: [{ id, nickname, category, title, body, likes, createdAt, devReply? }] }
//   POST {base}/api/wishes { nickname, category, title, body, deviceId, honeypot: "" }
//        -> 201 { ok, wish }（wish 即刻本機顯示，唔等 KV 最終一致性）
//   POST {base}/api/wishes/{id}/like { deviceId } -> { likes, liked, alreadyLiked }
// 錯誤格式：{ ok: false, error: { code, message } }（message 係中文，app 按 code 本地化）
// UI 截圖測試（-UITestSeedData）用本機示範許願，完全唔出網絡，截圖 deterministic。

enum WishlistAPI {
    // 後端 Cloudflare Worker（meowneys-wishlist，KV 儲存），唔好加尾斜線。
    static let baseURL = "https://meowneys-wishlist.jacky19325.workers.dev"

    private static func makeRequest(path: String, queryItems: [URLQueryItem] = []) throws -> URLRequest {
        guard var components = URLComponents(string: baseURL + path) else {
            throw WishlistError.invalidURL
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw WishlistError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        // 許願列表唔好食 URL cache 舊資料（提交／讚好後即刻刷新要見到最新）。
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// 檢查 HTTP 狀態；非 2xx 就抽後端 { error: { code, message } }，
    /// code 留返俾 WishlistError 本地化（後端 message 只有中文）。
    private static func validate(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw WishlistError.server(message: nil, code: nil, statusCode: 0)
        }
        guard (200..<300).contains(http.statusCode) else {
            var message: String? = nil
            var code: String? = nil
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let errorObject = object["error"] as? [String: Any] {
                    message = errorObject["message"] as? String
                    code = errorObject["code"] as? String
                }
                message = message ?? (object["error"] as? String) ?? (object["message"] as? String)
                code = code ?? (object["code"] as? String)
            }
            throw WishlistError.server(
                message: sanitizedServerMessage(message),
                code: code,
                statusCode: http.statusCode
            )
        }
    }

    /// 後端錯誤訊息顯示前清理：壓走換行／控制字元、截長，
    /// 唔好俾異常回覆喺 banner 塞一大段字或者偽造介面文字。
    static func sanitizedServerMessage(_ raw: String?) -> String? {
        guard let raw else { return nil }
        // Overnight round35：同 Wish.cleanedText 一致，雙向覆寫／
        // 零寬字元一齊剝走——以前後端錯誤訊息可以夾 bidi 字元
        // 喺 banner 偽造文字方向／介面字眼，列表文字反而有清理。
        let stripped = String(String.UnicodeScalarView(raw.unicodeScalars.filter {
            !(0x202A...0x202E).contains($0.value)
                && !(0x2066...0x2069).contains($0.value)
                && !(0x200B...0x200C).contains($0.value)
                && !(0x200E...0x200F).contains($0.value)
                && !(0x2060...0x2064).contains($0.value)
                && $0.value != 0x061C && $0.value != 0xFEFF
        }))
        let cleaned = stripped
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(200))
    }

    /// path segment 編碼：只留 unreserved 字元，
    /// id 入面嘅「/ ? #」一定要 encode，唔可以變成額外路徑段。
    /// （.urlPathAllowed 唔 encode「/」，唔啱用。）
    static func encodedPathComponent(_ value: String) -> String {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    /// 列表解碼（容錯）：一筆壞資料跳過、重複 id 去重，唔拖冧成個列表；
    /// 但成個回覆唔係預期形狀（冇 wishes 欄位等）就照 throw badResponse，
    /// 唔好扮「暫時未有許願」誤導用戶。
    static func decodeWishes(data: Data) throws -> [Wish] {
        // 後端最多回 200 筆、每筆欄位有長度上限；4MB 以上一定唔正常。
        guard data.count <= 4_000_000 else { throw WishlistError.badResponse }
        do {
            return try JSONDecoder().decode(WishListResponse.self, from: data).wishes
        } catch {
            throw WishlistError.badResponse
        }
    }

    /// 讚好回覆解碼（永不 throw）：HTTP 2xx 即係後端已計到，
    /// 回覆格式再怪都唔好當失敗還原樂觀讚好，否則用戶重撳只會撞 alreadyLiked。
    static func decodeLikeResponse(data: Data) -> WishLikeResponse {
        guard data.count <= 256_000,
              let decoded = try? JSONDecoder().decode(WishLikeResponse.self, from: data) else {
            return WishLikeResponse(likes: nil, liked: true, alreadyLiked: false)
        }
        return decoded
    }

    /// 提交回覆入面嘅新許願（解唔到就 nil）：201 即係已建立，
    /// 解碼失敗唔可以報「提交唔到」引用戶重複提交。
    static func decodeSubmittedWish(data: Data) -> Wish? {
        guard data.count <= 256_000 else { return nil }
        if let response = try? JSONDecoder().decode(WishSubmitResponse.self, from: data),
           let wish = response.wish {
            return wish
        }
        return try? JSONDecoder().decode(Wish.self, from: data)
    }

    static func fetchWishes(sort: WishSort) async throws -> [Wish] {
        let request = try makeRequest(
            path: "/api/wishes",
            queryItems: [URLQueryItem(name: "sort", value: sort.rawValue)]
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
        return try decodeWishes(data: data)
    }

    /// 回傳後端建立嘅許願（解唔到就 nil，但提交本身已成功）。
    static func submitWish(nickname: String, category: String, title: String, body: String, deviceID: String) async throws -> Wish? {
        var request = try makeRequest(path: "/api/wishes")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = WishSubmitPayload(
            nickname: nickname,
            category: category,
            title: title,
            body: body,
            deviceId: deviceID,
            honeypot: ""
        )
        request.httpBody = try JSONEncoder().encode(payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
        return decodeSubmittedWish(data: data)
    }

    static func likeWish(id: String, deviceID: String) async throws -> WishLikeResponse {
        var request = try makeRequest(path: "/api/wishes/\(encodedPathComponent(id))/like")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(WishLikePayload(deviceId: deviceID))
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
        return decodeLikeResponse(data: data)
    }
}

enum WishlistError: LocalizedError {
    case invalidURL
    case badResponse
    /// 本機驗證失敗（訊息已按 app 語言組好）。
    case validation(String)
    /// 後端非 2xx：message 係後端中文原文，code 用嚟本地化。
    case server(message: String?, code: String?, statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return AppLanguage.text("許願服務網址未設定好，請稍後再試。", "The wishlist service address is not set up yet. Please try again later.")
        case .badResponse:
            return AppLanguage.text("伺服器回覆格式唔啱，請稍後再試。", "The server returned an unexpected response. Please try again later.")
        case .validation(let message):
            return message
        case .server(let message, let code, let statusCode):
            return Self.serverMessage(message: message, code: code, statusCode: statusCode)
        }
    }

    /// 後端已知中文訊息 → 英文（英文介面唔好直接出中文原文）。
    private static let knownMessageTranslations: [String: String] = [
        "暱稱最多 20 個字": "Nickname can be at most 20 characters.",
        "標題要 2 至 60 個字": "Title must be 2 to 60 characters.",
        "內容最多 500 個字": "Details can be at most 500 characters.",
        "分類唔正確，可用：feature / bug / improvement / other（或新功能 / 報錯 / 改進建議 / 其他）":
            "That category is not valid. Please choose another category.",
        "需要 deviceId": "This device could not be identified. Please try again.",
        "連結太多，唔可以提交": "Too many links — this wish cannot be submitted.",
        "內容包含唔適當字眼，唔可以提交": "This wish contains inappropriate words and cannot be submitted.",
        "提交太頻密，請遲啲再試（每小時最多 3 個、每日最多 10 個願望）":
            "Submitting too often. Please try again later (max 3 wishes per hour, 10 per day).",
        "搵唔到呢個願望": "That wish could not be found. It may have been removed.",
        "搵唔到呢個路徑": "The wishlist service could not be found. Please try again later.",
        "請求內容唔係有效 JSON": "Submission failed. Please try again.",
        "提交失敗，請再試一次": "Submission failed. Please try again."
    ]

    private static func serverMessage(message: String?, code: String?, statusCode: Int) -> String {
        // 已知 code 優先用本地化訊息（rate limit／spam／搵唔到）。
        switch code {
        case "rate_limited":
            return AppLanguage.text(
                "提交太頻密，請遲啲再試（每小時最多 3 個、每日最多 10 個願望）。",
                "Submitting too often. Please try again later (max 3 wishes per hour, 10 per day).")
        case "invalid_json", "invalid_submission":
            return AppLanguage.text("提交失敗，請再試一次。", "Submission failed. Please try again.")
        default:
            break
        }
        if let message, !message.isEmpty {
            if !AppLanguage.isEnglish {
                return message
            }
            if let translated = knownMessageTranslations[message] {
                return translated
            }
            // 英文介面遇到未知中文訊息：出英文兜底，好過出睇唔明嘅原文；
            // 非中文訊息（例如英文原文）就照出，保留資訊。
            if !message.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
                return message
            }
            return "The server rejected the request. Please check your wish and try again."
        }
        switch statusCode {
        case 429:
            return AppLanguage.text("提交太頻密，請遲啲再試。", "Submitting too often. Please try again later.")
        case 404:
            return AppLanguage.text("搵唔到相關內容，可能已經被移除。", "That content could not be found. It may have been removed.")
        case 400..<500:
            return AppLanguage.text("提交唔到，請檢查內容再試。", "Could not submit. Please check your wish and try again.")
        default:
            return AppLanguage.text("伺服器暫時用唔到，請稍後再試。", "The server is unavailable right now. Please try again later.")
        }
    }

    /// 統一錯誤 → 用戶訊息：分開離線／逾時／取消，唔好一律「網絡連唔到」。
    static func message(for error: Error) -> String {
        if let wishlistError = error as? WishlistError, let description = wishlistError.errorDescription {
            return description
        }
        if isCancellation(error) {
            return AppLanguage.text("已取消。", "Cancelled.")
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
                 .internationalRoamingOff, .cannotFindHost, .dnsLookupFailed:
                return AppLanguage.text("網絡連唔到，請檢查連線再試。", "Could not connect. Check your connection and try again.")
            case .timedOut:
                return AppLanguage.text("連線逾時，請稍後再試。", "The connection timed out. Please try again later.")
            case .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .clientCertificateRejected:
                return AppLanguage.text("安全連線失敗，請稍後再試。", "The secure connection failed. Please try again later.")
            default:
                break
            }
        }
        return AppLanguage.text("網絡連唔到，請檢查連線再試。", "Could not connect. Check your connection and try again.")
    }

    /// 用戶離開頁面／下拉刷新被系統取消唔係錯誤，唔應該彈錯誤訊息。
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}

/// 表單／後端共用長度上限。後端用 [...str].length（code point）計，
/// app 要跟 unicodeScalars 計，emoji 組合字先唔會 app 過到、後端先拒。
enum WishLimits {
    static let nickname = 20
    static let title = 60
    static let body = 500

    static func scalarCount(_ text: String) -> Int {
        text.unicodeScalars.count
    }

    static func truncated(_ text: String, scalarLimit: Int) -> String {
        guard scalarCount(text) > scalarLimit else { return text }
        // Overnight round35：按 grapheme 邊界截，唔好喺 scalar
        // 中間切開組合 emoji／旗幟／膚色修飾，留低爛字元俾
        // 表單預填暱稱。結果 scalar 數一定 ≤ 上限。
        var result = ""
        var used = 0
        for character in text {
            let width = character.unicodeScalars.count
            if used + width > scalarLimit { break }
            result.append(character)
            used += width
        }
        return result
    }
}

// MARK: - 資料模型

struct Wish: Identifiable, Equatable {
    var id: String
    var nickname: String
    var category: String
    var title: String
    var body: String
    var likes: Int
    var createdAt: Date
    var devReply: String? = nil
    /// 後端暫時未有呢個欄位；有就顯示（例如「進行中考慮」），冇就唔顯示。
    var status: String? = nil
}

extension Wish: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, nickname, category, title, body, likes, createdAt, devReply, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // id 容忍字串或數字，後端用邊種都入到；空白／超長 id 當壞資料，
        // 喺列表層面跳過嗰筆（讚好 URL 同 likedIDs 都靠 id，唔可以係空）。
        let rawID: String
        if let stringID = try? container.decode(String.self, forKey: .id) {
            rawID = stringID
        } else if let intID = try? container.decode(Int.self, forKey: .id) {
            rawID = String(intID)
        } else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "Wish id missing")
        }
        let trimmedID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, trimmedID.count <= 512 else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "Wish id invalid")
        }
        id = trimmedID
        // 除 id 外全部容錯：一筆資料欄位唔齊都唔好拖冧成個列表。
        // 顯示文字一律清理控制／雙向字元同截長，防異常資料塞爆 UI 或偽造文字方向。
        nickname = Wish.cleanedText((try? container.decodeIfPresent(String.self, forKey: .nickname)) ?? nil, limit: 100)
        // Overnight round35：分類正規化做後端英文 code——後端
        // 接受中文分類名提交（見錯誤訊息翻譯表），其他客戶端
        // 提交嘅「新功能／報錯」以前原樣存低，app 分類篩選
        // （比 rawValue）永遠篩唔到嗰啲許願，英文介面仲出中文。
        category = WishCategory.normalizedCode(
            Wish.cleanedText((try? container.decodeIfPresent(String.self, forKey: .category)) ?? nil, limit: 100))
        title = Wish.cleanedText((try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil, limit: 300)
        body = Wish.cleanedText((try? container.decodeIfPresent(String.self, forKey: .body)) ?? nil, limit: 5000, allowNewlines: true)
        likes = Wish.flexibleLikes(from: container, forKey: .likes) ?? 0
        createdAt = (try? Wish.decodeDate(from: container)) ?? Date(timeIntervalSince1970: 0)
        let reply = Wish.cleanedText((try? container.decodeIfPresent(String.self, forKey: .devReply)) ?? nil, limit: 5000, allowNewlines: true)
        devReply = reply.isEmpty ? nil : reply
        let statusText = Wish.cleanedText((try? container.decodeIfPresent(String.self, forKey: .status)) ?? nil, limit: 100)
        status = statusText.isEmpty ? nil : statusText
    }

    /// 清理顯示文字：去控制字元（內文保留換行）、雙向覆寫字元、BOM，
    /// trim 頭尾，截到上限。ZWJ 保留，emoji 組合字唔受影響。
    static func cleanedText(_ raw: String?, limit: Int, allowNewlines: Bool = false) -> String {
        guard let raw else { return "" }
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            // Overnight round35：零寬字元（200B–200F、2060–2064）
            // 以前漏咗，暱稱夾零寬可以扮同名／繞過肉眼檢查。
            // ZWJ（200D）要保留，唔係組合 emoji 會散開。
            case 0x202A...0x202E, 0x2066...0x2069, 0x061C, 0xFEFF,
                 0x200B...0x200C, 0x200E...0x200F, 0x2060...0x2064:
                continue
            case 0x0A where allowNewlines:
                scalars.append(scalar)
            case 0x09 where allowNewlines:
                scalars.append(scalar)
            case 0x00...0x1F, 0x7F...0x9F:
                continue
            default:
                scalars.append(scalar)
            }
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(limit))
    }

    /// likes 容忍 Int／Double／數字字串，clamp 0...10 億；
    /// 超大／負數／NaN 唔好令 Int() 轉換 crash 或者顯示負讚。解唔到回 nil。
    static func flexibleLikes<Key: CodingKey>(from container: KeyedDecodingContainer<Key>, forKey key: Key) -> Int? {
        if let intLikes = try? container.decode(Int.self, forKey: key) {
            return min(max(intLikes, 0), 1_000_000_000)
        }
        let doubleLikes: Double?
        if let value = try? container.decode(Double.self, forKey: key) {
            doubleLikes = value
        } else if let text = try? container.decode(String.self, forKey: key) {
            doubleLikes = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            doubleLikes = nil
        }
        guard let doubleLikes, doubleLikes.isFinite else { return nil }
        return Int(min(max(doubleLikes.rounded(), 0), 1_000_000_000))
    }

    /// createdAt 容忍 ISO8601 字串（有冇小數秒／時區都得）、epoch 秒／毫秒
    /// 數字或數字字串；結果 clamp 喺 1970...2100，異常值唔好令相對時間亂晒。
    private static func decodeDate(from container: KeyedDecodingContainer<CodingKeys>) throws -> Date {
        func clamped(_ interval: TimeInterval) -> Date {
            Date(timeIntervalSince1970: min(max(interval, 0), 4_102_444_800))
        }
        if let text = try? container.decode(String.self, forKey: .createdAt) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: trimmed) {
                return clamped(date.timeIntervalSince1970)
            }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = plain.date(from: trimmed) {
                return clamped(date.timeIntervalSince1970)
            }
            // 無時區 ISO 字串當 UTC 解，唔好成筆跌去 epoch 0。
            for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = format
                if let date = formatter.date(from: trimmed) {
                    return clamped(date.timeIntervalSince1970)
                }
            }
            if let number = Double(trimmed), number.isFinite {
                return clamped(number > 100_000_000_000 ? number / 1000 : number)
            }
            throw DecodingError.dataCorruptedError(forKey: .createdAt, in: container, debugDescription: "createdAt is not ISO8601")
        }
        if let number = try? container.decode(Double.self, forKey: .createdAt), number.isFinite {
            // 大過 10^11 當毫秒，否則當秒。
            return clamped(number > 100_000_000_000 ? number / 1000 : number)
        }
        throw DecodingError.dataCorruptedError(forKey: .createdAt, in: container, debugDescription: "createdAt missing")
    }
}

/// 單筆容錯包裝：一筆解唔到回 nil，唔好拖冧成個 array 解碼。
private struct LossyWish: Decodable {
    var wish: Wish?

    init(from decoder: Decoder) throws {
        wish = try? Wish(from: decoder)
    }
}

private struct WishListResponse: Decodable {
    var wishes: [Wish]

    private enum CodingKeys: String, CodingKey {
        case wishes
    }

    init(from decoder: Decoder) throws {
        // 容忍頂層直接係 array（{ wishes: [...] } 係現行 contract）。
        if var unkeyed = try? decoder.unkeyedContainer() {
            wishes = Self.lossyWishes(from: &unkeyed)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.contains(.wishes) else {
            throw DecodingError.keyNotFound(
                CodingKeys.wishes,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "wishes missing")
            )
        }
        if try container.decodeNil(forKey: .wishes) {
            wishes = []
            return
        }
        // wishes 唔係 array 就 throw（nestedUnkeyedContainer 會 throw），
        // 唔好扮空列表。
        var nested = try container.nestedUnkeyedContainer(forKey: .wishes)
        wishes = Self.lossyWishes(from: &nested)
    }

    /// 跳過壞筆、重複 id 只留第一筆（ForEach id 重複會令 SwiftUI 行為唔定）、
    /// 最多 500 筆（後端最多回 200，留有餘地）。
    private static func lossyWishes(from container: inout UnkeyedDecodingContainer) -> [Wish] {
        var result: [Wish] = []
        var seenIDs = Set<String>()
        while !container.isAtEnd {
            guard let element = try? container.decode(LossyWish.self),
                  let wish = element.wish,
                  seenIDs.insert(wish.id).inserted else {
                continue
            }
            result.append(wish)
            if result.count >= 500 { break }
        }
        return result
    }
}

private struct WishSubmitResponse: Decodable {
    var wish: Wish?

    private enum CodingKeys: String, CodingKey {
        case wish
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let lossy = try? container.decodeIfPresent(LossyWish.self, forKey: .wish) {
            wish = lossy.wish
        } else {
            wish = nil
        }
    }
}

private struct WishSubmitPayload: Encodable {
    var nickname: String
    var category: String
    var title: String
    var body: String
    var deviceId: String
    var honeypot: String
}

private struct WishLikePayload: Encodable {
    var deviceId: String
}

struct WishLikeResponse {
    /// 後端回嘅最新讚數；回覆冇呢個欄位就 nil（保留樂觀數字，唔好歸零）。
    var likes: Int?
    var liked: Bool
    /// 後端話之前已經讚過：讚數已包含自己嗰讚，本機要保持已讚狀態。
    var alreadyLiked: Bool
}

extension WishLikeResponse: Decodable {
    private enum CodingKeys: String, CodingKey {
        case likes, liked, alreadyLiked
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        likes = Wish.flexibleLikes(from: container, forKey: .likes)
        alreadyLiked = Self.flexibleBool(from: container, forKey: .alreadyLiked) ?? false
        // liked 缺失但 HTTP 2xx：當已計到；alreadyLiked 亦即係已讚。
        liked = (Self.flexibleBool(from: container, forKey: .liked) ?? true) || alreadyLiked
    }

    /// Bool 容忍 true/false、1/0、"true"/"false" 等寫法。
    private static func flexibleBool(from container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Bool? {
        if let value = try? container.decode(Bool.self, forKey: key) {
            return value
        }
        if let value = try? container.decode(Int.self, forKey: key) {
            return value != 0
        }
        if let value = try? container.decode(Double.self, forKey: key) {
            return value != 0
        }
        if let text = try? container.decode(String.self, forKey: key) {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }
}

enum WishSort: String, CaseIterable {
    case hot
    case newest = "new"
}

/// 分類 rawValue 係後端英文 code（feature/improvement/bug/other），顯示時先翻譯；
/// 後端回未知分類就照原文顯示。
enum WishCategory: String, CaseIterable, Identifiable {
    case feature
    case improvement
    case bug
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .feature: return AppLanguage.text("新功能", "New feature")
        case .improvement: return AppLanguage.text("改善", "Improvement")
        case .bug: return AppLanguage.text("報 bug", "Bug report")
        case .other: return AppLanguage.text("其他", "Other")
        }
    }

    /// 後端／其他客戶端可能回中文分類名或者大小寫唔同嘅 code，
    /// 統一做 rawValue；認唔到就原樣保留（顯示照出原文）。
    static func normalizedCode(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        // Overnight round119 fuzz3：其他客戶端／後端
        // 英文複數同中文同義詞（features／bug report／
        // 功能建議／意見反饋／故障）以前原樣存低，
        // app 分類篩選永遠篩唔到嗰啲許願。
        case "feature", "features", "new feature",
             "新功能", "功能建議", "功能建议":
            return WishCategory.feature.rawValue
        case "improvement", "improvements", "enhancement",
             "改善", "改進建議", "改进建议",
             "意見反饋", "意见反馈", "建議", "建议":
            return WishCategory.improvement.rawValue
        case "bug", "bugs", "bug report", "報錯", "报 bug",
             "報 bug", "错误", "錯誤", "故障",
             "問題回報", "问题反馈":
            return WishCategory.bug.rawValue
        case "other", "others", "其他":
            return WishCategory.other.rawValue
        default:
            return trimmed
        }
    }

    static func displayName(for rawValue: String) -> String {
        WishCategory(rawValue: normalizedCode(rawValue))?.label ?? rawValue
    }

    static func displayStatus(for rawValue: String) -> String {
        // Overnight round119 fuzz3：後端英文／簡體狀態
        // （planned／in progress／已规划／已上线）以前
        // 原樣顯示，英文介面出中文、中文介面出英文
        // code，同分類 normalizedCode 唔一致。
        switch rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() {
        case "進行中考慮", "考慮中", "考虑中", "進行中",
             "under consideration", "in progress",
             "considering":
            return AppLanguage.text("進行中考慮", "Under consideration")
        case "已計劃", "已规划", "已計畫", "planned":
            return AppLanguage.text("已計劃", "Planned")
        case "已完成", "完成", "已上線", "已上线",
             "done", "completed", "shipped":
            return AppLanguage.text("已完成", "Done")
        case "唔做住", "暫不考慮", "暂不考虑",
             "not planned", "wontfix", "won't fix":
            return AppLanguage.text("唔做住", "Not planned for now")
        default: return rawValue
        }
    }
}

/// 相對時間（跟 app 語言，唔用系統 locale，英文巡遊先至一致）。
enum WishTimeText {
    static func text(for date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 {
            return AppLanguage.text("剛剛", "just now")
        }
        // 先用 Double 比較先轉 Int：異常舊日期（epoch 0 兜底）唔會溢出 crash。
        let minutesValue = seconds / 60
        if minutesValue < 60 {
            let minutes = Int(minutesValue)
            return AppLanguage.text("\(minutes)分鐘前", "\(minutes)m ago")
        }
        let hoursValue = minutesValue / 60
        if hoursValue < 24 {
            let hours = Int(hoursValue)
            return AppLanguage.text("\(hours)小時前", "\(hours)h ago")
        }
        let daysValue = hoursValue / 24
        if daysValue < 30 {
            let days = Int(daysValue)
            return AppLanguage.text("\(days)日前", "\(days)d ago")
        }
        // Round7：跟「日期格式」設定。
        return LedgerFormat.dateText(date)
    }
}

// MARK: - ViewModel

@MainActor
final class WishlistViewModel: ObservableObject {
    @Published private(set) var wishes: [Wish] = []
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String? = nil
    @Published var actionError: String? = nil
    @Published var notice: String? = nil
    @Published private(set) var sort: WishSort = .hot
    @Published private(set) var likedIDs: Set<String> = []
    @Published private(set) var likingIDs: Set<String> = []

    /// UI 截圖測試模式：本機示範資料，唔出網絡、唔寫 UserDefaults。
    // Round15：immutable Bool，nonisolated 俾 View onAppear 等
    // 非 MainActor context 讀都唔使跳 actor（同 mergedWishes 一樣）。
    nonisolated let isSeedMode: Bool
    private let deviceID: String
    private var hasLoaded = false
    private var loadGeneration = 0
    private var seedSubmitCounter = 0
    /// 自己啱啱提交、後端列表未必即刻見到嘅許願（KV 最終一致性）：
    /// 刷新嗰陣合併返入去，直到後端列表真係包含佢為止，唔好俾用戶以為唔見咗而重複提交。
    private var locallySubmittedWishes: [Wish] = []
    /// 已確認讚好嘅讚數下限：後端列表 stale 嗰陣讚數唔好倒退。
    private var likeCountFloors: [String: Int] = [:]

    private static let deviceIDKey = "wishlistDeviceID"
    private static let likedIDsKey = "wishlistLikedIDs"
    nonisolated static let nicknameKey = "wishlistNickname"

    init() {
        #if DEBUG
        isSeedMode = UITestSupport.isEnabled
        #else
        isSeedMode = false
        #endif

        if isSeedMode {
            deviceID = "uitest-device"
            likedIDs = ["uitest-wish-1"]
        } else {
            let defaults = UserDefaults.standard
            // 空白 deviceId 後端會拒（需要 deviceId），當冇咁重新產生。
            if let existing = defaults.string(forKey: Self.deviceIDKey),
               !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                deviceID = existing
            } else {
                let generated = UUID().uuidString
                defaults.set(generated, forKey: Self.deviceIDKey)
                deviceID = generated
            }
            likedIDs = Set((defaults.stringArray(forKey: Self.likedIDsKey) ?? [])
                .filter { !$0.isEmpty && $0.count <= 512 })
        }
    }

    func isLiked(_ wish: Wish) -> Bool {
        likedIDs.contains(wish.id)
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load()
    }

    func load() async {
        actionError = nil
        if isSeedMode {
            wishes = Self.sortedSamples(sort: sort)
            loadError = nil
            isLoading = false
            hasLoaded = true
            return
        }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let fetched = try await WishlistAPI.fetchWishes(sort: sort)
            // 快速切換排序嗰陣，舊請求遲返唔好覆蓋新排序嘅結果。
            guard generation == loadGeneration else { return }
            let fetchedIDs = Set(fetched.map(\.id))
            wishes = Self.mergedWishes(
                fetched: fetched,
                locallySubmitted: locallySubmittedWishes,
                likeCountFloors: likeCountFloors,
                sort: sort
            )
            // 後端列表已經包含嘅本機許願唔使再合併。
            locallySubmittedWishes.removeAll { fetchedIDs.contains($0.id) }
            loadError = nil
            // 成功先算載入過：失敗／取消之後返嚟要自動重試，唔好停喺空列表。
            hasLoaded = true
        } catch {
            guard generation == loadGeneration else { return }
            // 離開頁面令請求取消唔係錯誤，唔彈訊息。
            if !WishlistError.isCancellation(error) {
                // 有舊資料就保留顯示，淨係喺冇資料嗰陣先出全屏錯誤。
                if wishes.isEmpty {
                    loadError = Self.message(for: error)
                } else {
                    actionError = Self.message(for: error)
                }
            }
        }
        if generation == loadGeneration {
            isLoading = false
        }
    }

    /// 合併後端列表＋本機啱提交嘅許願＋讚數下限。
    /// 本機許願後端未見到就按排序插入；已經喺列表就唔重複。
    nonisolated static func mergedWishes(
        fetched: [Wish],
        locallySubmitted: [Wish],
        likeCountFloors: [String: Int],
        sort: WishSort
    ) -> [Wish] {
        var result = fetched.map { wish in
            var wish = wish
            if let floor = likeCountFloors[wish.id] {
                wish.likes = max(wish.likes, floor)
            }
            return wish
        }
        let fetchedIDs = Set(result.map(\.id))
        for local in locallySubmitted where !fetchedIDs.contains(local.id) {
            var local = local
            if let floor = likeCountFloors[local.id] {
                local.likes = max(local.likes, floor)
            }
            let insertIndex: Int
            switch sort {
            case .newest:
                insertIndex = result.firstIndex { $0.createdAt < local.createdAt } ?? result.count
            case .hot:
                insertIndex = result.firstIndex { $0.likes < local.likes } ?? result.count
            }
            result.insert(local, at: insertIndex)
        }
        return result
    }

    func selectSort(_ newSort: WishSort) {
        guard newSort != sort else { return }
        sort = newSort
        if isSeedMode {
            wishes = Self.sortedSamples(sort: sort)
        } else {
            Task { await load() }
        }
    }

    /// 讚好（只可一次）：先樂觀更新，後端失敗就還原並顯示錯誤。
    func like(_ wish: Wish) {
        guard !wish.id.isEmpty,
              !likedIDs.contains(wish.id), !likingIDs.contains(wish.id) else { return }
        actionError = nil
        // 還原要用讚之前嘅數字做基準：期間刷新過列表嘅話，
        // 盲目 -1 會扣埋其他人嘅讚。
        let likesBefore = wishes.first(where: { $0.id == wish.id })?.likes ?? wish.likes
        likedIDs.insert(wish.id)
        updateLikes(id: wish.id, delta: 1)
        persistLikedIDs()

        if isSeedMode { return }
        likingIDs.insert(wish.id)
        Task {
            do {
                let response = try await WishlistAPI.likeWish(id: wish.id, deviceID: deviceID)
                if response.liked {
                    // alreadyLiked 都係已讚（讚數已包自己嗰讚），保持已讚狀態，
                    // 唔好還原俾用戶無限重撳。
                    if let likes = response.likes {
                        setLikes(id: wish.id, likes: likes)
                        likeCountFloors[wish.id] = max(0, likes)
                    } else if let current = wishes.first(where: { $0.id == wish.id })?.likes {
                        likeCountFloors[wish.id] = current
                    }
                } else {
                    // 後端話冇計到：還原本機讚好狀態同樂觀數字。
                    likedIDs.remove(wish.id)
                    likeCountFloors.removeValue(forKey: wish.id)
                    persistLikedIDs()
                    if let likes = response.likes {
                        setLikes(id: wish.id, likes: likes)
                    } else {
                        rollbackOptimisticLike(id: wish.id, likesBefore: likesBefore)
                    }
                }
            } catch {
                likedIDs.remove(wish.id)
                likeCountFloors.removeValue(forKey: wish.id)
                rollbackOptimisticLike(id: wish.id, likesBefore: likesBefore)
                persistLikedIDs()
                if !WishlistError.isCancellation(error) {
                    actionError = Self.message(for: error)
                }
            }
            likingIDs.remove(wish.id)
        }
    }

    /// 還原樂觀 +1：而家個數仲係「讚之前 +1」先至還原；
    /// 期間刷新攞到新數字就信新數字，唔好扣錯。
    private func rollbackOptimisticLike(id: String, likesBefore: Int) {
        guard let index = wishes.firstIndex(where: { $0.id == id }),
              wishes[index].likes == likesBefore + 1 else { return }
        wishes[index].likes = likesBefore
    }

    /// 提交許願；成功後切去「最新」，即刻本機顯示自己嗰個再背景刷新。
    /// 本機先驗證（長度跟後端 code point 計法），唔合規唔出網絡。
    func submit(nickname: String, category: WishCategory, title: String, body: String) async throws {
        // Overnight round35：公開提交前同顯示端同一套清理——
        // 以前只 trim，暱稱／標題夾雙向覆寫或控制字元會原封
        // 不動公開出去，其他客戶端未必有清理。清理後先驗長度，
        // 淨係得控制字元嘅輸入會俾下面驗證擋走，唔出網絡。
        // 清理上限要大過驗證上限，唔係超長輸入會俾截到啱啱好
        // 過關、靜靜雞截走用戶內容，唔係報驗證失敗。
        let nickname = Wish.cleanedText(nickname, limit: 1_000)
        let title = Wish.cleanedText(title, limit: 1_000)
        let body = Wish.cleanedText(body, limit: 10_000, allowNewlines: true)
        guard !nickname.isEmpty, WishLimits.scalarCount(nickname) <= WishLimits.nickname else {
            throw WishlistError.validation(AppLanguage.text(
                "暱稱要填，最多 \(WishLimits.nickname) 個字。",
                "Please enter a nickname (at most \(WishLimits.nickname) characters)."))
        }
        guard WishLimits.scalarCount(title) >= 2, WishLimits.scalarCount(title) <= WishLimits.title else {
            throw WishlistError.validation(AppLanguage.text(
                "標題要 2 至 \(WishLimits.title) 個字。",
                "Title must be 2 to \(WishLimits.title) characters."))
        }
        guard !body.isEmpty, WishLimits.scalarCount(body) <= WishLimits.body else {
            throw WishlistError.validation(AppLanguage.text(
                "詳細內容要填，最多 \(WishLimits.body) 個字。",
                "Please enter details (at most \(WishLimits.body) characters)."))
        }
        if isSeedMode {
            seedSubmitCounter += 1
            let wish = Wish(
                id: "uitest-wish-submitted-\(seedSubmitCounter)",
                nickname: nickname,
                category: category.rawValue,
                title: title,
                body: body,
                likes: 0,
                createdAt: Date()
            )
            wishes.insert(wish, at: 0)
            sort = .newest
            wishes.sort { $0.createdAt > $1.createdAt }
            notice = AppLanguage.text("許願已提交，多謝你！", "Wish submitted — thank you!")
            return
        }
        let submittedWish = try await WishlistAPI.submitWish(
            nickname: nickname,
            category: category.rawValue,
            title: title,
            body: body,
            deviceID: deviceID
        )
        UserDefaults.standard.set(nickname, forKey: Self.nicknameKey)
        sort = .newest
        if let submittedWish {
            // 後端 KV 最終一致性：列表未必即刻有自己嗰個，先本機插入，
            // 之後刷新靠 locallySubmittedWishes 合併，唔會閃走。
            locallySubmittedWishes.removeAll { $0.id == submittedWish.id }
            locallySubmittedWishes.insert(submittedWish, at: 0)
            locallySubmittedWishes = Array(locallySubmittedWishes.prefix(10))
            wishes.sort { $0.createdAt > $1.createdAt }
            wishes = Self.mergedWishes(
                fetched: wishes,
                locallySubmitted: locallySubmittedWishes,
                likeCountFloors: likeCountFloors,
                sort: sort
            )
            loadError = nil
            hasLoaded = true
            notice = AppLanguage.text("許願已提交，多謝你！", "Wish submitted — thank you!")
            // 背景刷新攞最新列表，唔好要用戶等刷新先閂到表單。
            Task { await load() }
        } else {
            // 回覆解唔到新許願：唯有等刷新，成功訊息照出（提交本身已成功）。
            await load()
            notice = AppLanguage.text("許願已提交，多謝你！", "Wish submitted — thank you!")
        }
    }

    private func updateLikes(id: String, delta: Int) {
        guard let index = wishes.firstIndex(where: { $0.id == id }) else { return }
        wishes[index].likes = max(0, wishes[index].likes + delta)
    }

    private func setLikes(id: String, likes: Int) {
        guard let index = wishes.firstIndex(where: { $0.id == id }) else { return }
        wishes[index].likes = max(0, likes)
    }

    private func persistLikedIDs() {
        guard !isSeedMode else { return }
        UserDefaults.standard.set(likedIDs.sorted(), forKey: Self.likedIDsKey)
    }

    private static func message(for error: Error) -> String {
        WishlistError.message(for: error)
    }

    /// 截圖示範許願（跟批准 mockup）；時間相對而家推算，顯示文字每次一致。
    private static func sortedSamples(sort: WishSort) -> [Wish] {
        let now = Date()
        let samples = [
            Wish(
                id: "uitest-wish-1",
                nickname: "貓奴阿May",
                category: WishCategory.feature.rawValue,
                title: "希望加雙貓育成小屋",
                body: "記帳賺喵幣，餵貓、買傢俬，唔好扣分懲罰。",
                likes: 129,
                createdAt: now.addingTimeInterval(-2 * 3600),
                devReply: "收到！研究緊點樣同記帳結合 🐱",
                status: "進行中考慮"
            ),
            Wish(
                id: "uitest-wish-2",
                nickname: "HK打工仔",
                category: WishCategory.improvement.rawValue,
                title: "統計圖可以揀自訂日期",
                body: "想睇出糧日到下次出糧日嘅支出。",
                likes: 86,
                createdAt: now.addingTimeInterval(-5 * 3600)
            ),
            Wish(
                id: "uitest-wish-3",
                nickname: "Meow",
                category: WishCategory.feature.rawValue,
                title: "信用卡還款加月曆顯示",
                body: "一眼睇晒幾張卡幾時到期。",
                likes: 54,
                createdAt: now.addingTimeInterval(-26 * 3600)
            ),
            Wish(
                id: "uitest-wish-4",
                nickname: "八達通用戶",
                category: WishCategory.other.rawValue,
                title: "希望有桌面小工具睇本月支出",
                body: "唔使開 app 都睇到今個月用咗幾多。",
                likes: 41,
                createdAt: now.addingTimeInterval(-8 * 3600)
            ),
            Wish(
                id: "uitest-wish-5",
                nickname: "夜貓子",
                category: WishCategory.bug.rawValue,
                title: "八達通增值有時入兩次",
                body: "同一次增值出咗兩筆待確認，希望可以自動合併。",
                likes: 23,
                createdAt: now.addingTimeInterval(-72 * 3600)
            )
        ]
        switch sort {
        case .hot:
            return samples.sorted { $0.likes > $1.likes }
        case .newest:
            return samples.sorted { $0.createdAt > $1.createdAt }
        }
    }
}

// MARK: - 許願列表

struct WishlistView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @StateObject private var viewModel = WishlistViewModel()
    @State private var selectedCategory: WishCategory? = nil
    @State private var showingForm = false

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var filteredWishes: [Wish] {
        guard let selectedCategory else { return viewModel.wishes }
        return viewModel.wishes.filter { $0.category == selectedCategory.rawValue }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    MeowneyHeader(title: t("許願意見區", "Wishlist & Feedback"), showBack: true, onBack: { dismiss() }) {
                        Button {
                            showingForm = true
                        } label: {
                            Image(systemName: "plus")
                                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                                .font(.headline)
                                .fontWeight(.bold)
                                .foregroundStyle(Theme.text)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("提許願", "Make a wish"))
                    }
                    headline
                    sortPicker
                    categoryChips
                    if let notice = viewModel.notice {
                        banner(text: notice, systemImage: "checkmark.circle.fill", color: Theme.income) {
                            viewModel.notice = nil
                        }
                    }
                    if let actionError = viewModel.actionError {
                        banner(text: actionError, systemImage: "exclamationmark.triangle.fill", color: Theme.expense) {
                            viewModel.actionError = nil
                        }
                    }
                    content
                }
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 8)
            }
            // FAB（46pt＋底距 16）浮喺列表上面：透明 scroll 底 inset，
            // 捲到尾嗰陣最後一張卡唔會俾 FAB 遮住（取代舊 .padding(.bottom, 88)）。
            .contentMargins(.bottom, 88, for: .scrollContent)
            .accessibilityIdentifier("wishlistList")
            .refreshable {
                await viewModel.load()
            }
            addButton
        }
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await viewModel.loadIfNeeded()
        }
        .sheet(isPresented: $showingForm) {
            // Overnight round35：sheet 根跟外觀設定（同 Round7
            // 其他 sheet 一致），淺色／跟隨系統唔好入到表單失效。
            WishFormView(viewModel: viewModel)
                .meowneysAppearance()
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(t("大家想要咩？", "What does everyone want?"))
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "pawprint.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            Text(t("公開許願，讚好支持想要嘅功能", "Wish in public and like the features you want"))
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sortPicker: some View {
        HStack(spacing: 4) {
            sortButton(.hot, title: t("熱門", "Hot"), systemImage: "flame.fill")
            sortButton(.newest, title: t("最新", "Newest"), systemImage: "clock.fill")
        }
        .padding(4)
        .background(Theme.cardLight)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wishlistSort")
    }

    private func sortButton(_ sort: WishSort, title: String, systemImage: String) -> some View {
        let isSelected = viewModel.sort == sort
        return Button {
            viewModel.selectSort(sort)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline)
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? Theme.accentFill : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: t("全部", "All"), isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(WishCategory.allCases) { category in
                    categoryChip(title: category.label, isSelected: selectedCategory == category) {
                        selectedCategory = category
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .fontWeight(isSelected ? .bold : .regular)
                .lineLimit(1)
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(isSelected ? Theme.accentFill : Theme.cardLight)
                .overlay(
                    Capsule().stroke(isSelected ? Color.clear : Theme.border, lineWidth: 1)
                )
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading && viewModel.wishes.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(Theme.accent)
                Text(t("載入緊許願…", "Loading wishes…"))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
        } else if let loadError = viewModel.loadError, viewModel.wishes.isEmpty {
            stateCard(
                systemImage: "wifi.exclamationmark",
                title: t("載入唔到許願", "Could not load wishes"),
                message: loadError,
                buttonTitle: t("重試", "Retry")
            ) {
                Task { await viewModel.load() }
            }
        } else if filteredWishes.isEmpty {
            if selectedCategory == nil {
                stateCard(
                    systemImage: "pawprint",
                    title: t("暫時未有許願", "No wishes yet"),
                    message: t("做第一個許願嘅人，講下你想要咩功能。", "Be the first to wish for a feature."),
                    buttonTitle: t("提許願", "Make a wish")
                ) {
                    showingForm = true
                }
            } else {
                stateCard(
                    systemImage: "magnifyingglass",
                    title: t("呢個分類未有許願", "No wishes in this category"),
                    message: t("試下睇其他分類，或者自己提一個。", "Try another category, or make a wish yourself."),
                    buttonTitle: t("睇全部", "View all")
                ) {
                    selectedCategory = nil
                }
            }
        } else {
            LazyVStack(spacing: 12) {
                ForEach(filteredWishes) { wish in
                    WishCardView(wish: wish, viewModel: viewModel)
                }
            }
        }
    }

    private func stateCard(systemImage: String, title: String, message: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: action) {
                Text(buttonTitle)
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 44)
                    .background(Theme.accentFill)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 18).stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func banner(text: String, systemImage: String, color: Color, onDismiss: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("關閉", "Dismiss"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(color.opacity(0.14))
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(color.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var addButton: some View {
        Button {
            showingForm = true
        } label: {
            // 跟全 app FAB 規格：46pt 半透明藍，冇黑邊。
            Image(systemName: "plus")
                .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                .font(.headline)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(Theme.accent.opacity(0.35))
                .clipShape(Circle())
                .overlay(
                    Circle().stroke(Color.white.opacity(0.35), lineWidth: 1)
                )
        }
        .padding(.trailing, Theme.pageMargin)
        .padding(.bottom, 16)
        .accessibilityIdentifier("wishlistAdd")
        .accessibilityLabel(t("提許願", "Make a wish"))
    }
}

// MARK: - 許願卡

private struct WishCardView: View {
    var wish: Wish
    @ObservedObject var viewModel: WishlistViewModel
    @AppStorage("appLanguage") private var appLanguage = "system"

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 文字區係 NavigationLink，讚好掣喺 link 外面，唔會撳讚好同時跳頁。
            NavigationLink {
                WishDetailView(wishID: wish.id, fallbackWish: wish, viewModel: viewModel)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(WishCategory.displayName(for: wish.category))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                    Text(wish.title)
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if !wish.body.isEmpty {
                        Text(wish.body)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) {
                Text("\(wish.nickname) · \(WishTimeText.text(for: wish.createdAt))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                likeButton
            }
        }
        .padding(16)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 18).stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var likeButton: some View {
        let isLiked = viewModel.isLiked(wish)
        let isLiking = viewModel.likingIDs.contains(wish.id)
        return Button {
            viewModel.like(wish)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                    .font(.subheadline)
                Text("\(wish.likes)")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(isLiked ? Color.white : Theme.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isLiked ? Theme.accentFill : Color.clear)
            .overlay(
                Capsule().stroke(Theme.accent, lineWidth: 1)
            )
            .clipShape(Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLiked || isLiking)
        .opacity(isLiking ? 0.6 : 1)
        .accessibilityLabel(isLiked
            ? t("已讚好，\(wish.likes) 個讚", "Liked, \(wish.likes) likes")
            : t("讚好，現有 \(wish.likes) 個讚", "Like, currently \(wish.likes) likes"))
    }
}

// MARK: - 許願詳情

private struct WishDetailView: View {
    var wishID: String
    var fallbackWish: Wish
    @ObservedObject var viewModel: WishlistViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    /// 由 viewModel 拎最新版本，讚好後數字即刻同步返列表。
    private var wish: Wish {
        viewModel.wishes.first(where: { $0.id == wishID }) ?? fallbackWish
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    MeowneyHeader(title: t("許願詳情", "Wish details"), showBack: true, onBack: { dismiss() }) {
                        EmptyView()
                    }
                    wishCard
                    likeButton
                    Text(t("每部裝置每個許願只可讚好一次", "Each device can like each wish once"))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .center)
                    if let actionError = viewModel.actionError {
                        Text(actionError)
                            .font(.subheadline)
                            .foregroundStyle(Theme.expense)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    if let devReply = wish.devReply, !devReply.isEmpty {
                        devReplyCard(devReply)
                    }
                }
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
    }

    private var wishCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(categoryLine)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
            Text(wish.title)
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if !wish.body.isEmpty {
                Text(wish.body)
                    .font(.body)
                    .foregroundStyle(Theme.text.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(wish.nickname) · \(WishTimeText.text(for: wish.createdAt))")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 18).stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var categoryLine: String {
        let category = WishCategory.displayName(for: wish.category)
        if let status = wish.status, !status.isEmpty {
            return "\(category) · \(WishCategory.displayStatus(for: status))"
        }
        return category
    }

    private var likeButton: some View {
        let isLiked = viewModel.isLiked(wish)
        let isLiking = viewModel.likingIDs.contains(wish.id)
        return Button {
            viewModel.like(wish)
        } label: {
            HStack(spacing: 8) {
                if isLiking {
                    ProgressView()
                        .tint(Color.white)
                } else {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .accessibilityHidden(true) // Round16 裝飾圖示，唔好讀 symbol 名
                        .font(.headline)
                }
                Text(isLiked
                    ? t("已讚好 \(wish.likes)", "Liked · \(wish.likes)")
                    : t("讚好支持 \(wish.likes)", "Like · \(wish.likes)"))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isLiked ? Color.white : Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isLiked ? Theme.accentFill : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 14).stroke(Theme.accent, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(isLiked || isLiking)
        .opacity(isLiking ? 0.7 : 1)
    }

    private func devReplyCard(_ reply: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("開發者回覆", "Developer reply"))
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text(reply)
                .font(.body)
                .foregroundStyle(Theme.text.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: 18).stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - 提許願表單

private struct WishFormView: View {
    @ObservedObject var viewModel: WishlistViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"

    @State private var nickname = ""
    @State private var category: WishCategory = .feature
    @State private var title = ""
    @State private var bodyText = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String? = nil

    private let nicknameLimit = WishLimits.nickname
    private let titleLimit = WishLimits.title
    private let bodyLimit = WishLimits.body

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var trimmedNickname: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedBody: String { bodyText.trimmingCharacters(in: .whitespacesAndNewlines) }

    // 長度跟後端用 code point 計（unicodeScalars），emoji 組合字
    // 唔會 app 顯示未超限、提交先俾後端拒。
    private var isValid: Bool {
        !trimmedNickname.isEmpty && WishLimits.scalarCount(trimmedNickname) <= nicknameLimit
            && WishLimits.scalarCount(trimmedTitle) >= 2 && WishLimits.scalarCount(trimmedTitle) <= titleLimit
            && !trimmedBody.isEmpty && WishLimits.scalarCount(trimmedBody) <= bodyLimit
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(t("你想要咩功能？", "What feature do you want?"))
                            .font(.largeTitle)
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        fieldLabel(t("暱稱", "Nickname"), count: WishLimits.scalarCount(trimmedNickname), limit: nicknameLimit)
                        textField(placeholder: t("例如：貓奴阿May", "e.g. CatFanMay"), text: $nickname)
                        fieldLabel(t("分類", "Category"), count: nil, limit: nil)
                        categoryPicker
                        fieldLabel(t("標題", "Title"), count: WishLimits.scalarCount(trimmedTitle), limit: titleLimit)
                        textField(placeholder: t("一句講晒你想要咩", "Sum up your wish in one line"), text: $title)
                        fieldLabel(t("詳細講下", "Details"), count: WishLimits.scalarCount(trimmedBody), limit: bodyLimit)
                        bodyEditor
                        privacyWarning
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(Theme.expense)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if !isValid {
                            Text(t("請填暱稱、標題同詳細內容先提交到。", "Fill in your nickname, title and details to submit."))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, Theme.pageMargin)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(t("提許願", "Make a wish"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) {
                        dismiss()
                    }
                    .disabled(isSubmitting)
                }
                // Overnight round7：凍結頂欄右上提交，同底部大掣
                // 同一動作／同一 disabled 條件，碌到邊都撳到。
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("提交", "Submit")) {
                        submit()
                    }
                    .font(.headline)
                    .disabled(!isValid || isSubmitting)
                    .accessibilityIdentifier("wishlistSubmitTop")
                }
            }
            .safeAreaInset(edge: .bottom) {
                submitButton
                    .padding(.horizontal, Theme.pageMargin)
                    .padding(.vertical, 12)
                    .background(Theme.background.opacity(0.95))
            }
            // GH333：keyboardDismissable 要掛喺 NavigationStack
            // 入面，鍵盤 toolbar（完成／Done）先出到；掛喺出面
            // 嗰陣 toolbar 唔入 stack，鍵盤冇得收、英文版標題欄
            // 俾鍵盤遮住填唔到，submit 一直 disable。
            .keyboardDismissable()
        }
        .interactiveDismissDisabled(isSubmitting)
        .onAppear {
            if nickname.isEmpty, !viewModel.isSeedMode {
                nickname = WishLimits.truncated(UserDefaults.standard.string(forKey: WishlistViewModel.nicknameKey) ?? "", scalarLimit: nicknameLimit)
            }
        }
    }

    private func fieldLabel(_ text: String, count: Int?, limit: Int?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.text)
            Spacer()
            if let count, let limit {
                Text("\(count)/\(limit)")
                    .font(.caption2)
                    .foregroundStyle(count > limit ? Theme.expense : Theme.secondaryText)
            }
        }
    }

    private func textField(placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            // Round16：placeholder 入咗字就消失，固定做 accessibility label。
            .accessibilityLabel(placeholder)
            .font(.body)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(Theme.cardLight)
            .overlay(
                RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .autocorrectionDisabled(false)
    }

    private var categoryPicker: some View {
        Picker(t("分類", "Category"), selection: $category) {
            ForEach(WishCategory.allCases) { option in
                Text(option.label).tag(option)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityLabel(t("分類", "Category"))
        .tint(Theme.text)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .padding(.horizontal, 8)
        .background(Theme.cardLight)
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var bodyEditor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $bodyText)
                .accessibilityLabel(t("詳細講下", "Details"))
                .font(.body)
                .foregroundStyle(Theme.text)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            if bodyText.isEmpty {
                Text(t("記帳賺喵幣、餵貓、買傢俬…", "Tell us more about your wish…"))
                    .font(.body)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 16)
                    .allowsHitTesting(false)
            }
        }
        .background(Theme.cardLight)
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var privacyWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(red: 0.91, green: 0.64, blue: 0.24))
                .accessibilityHidden(true)
            Text(t("公開顯示：唔好填真名、電話、卡號、結餘或交易截圖。", "Publicly visible: do not include your real name, phone, card numbers, balances, or transaction screenshots."))
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(red: 0.23, green: 0.15, blue: 0.05))
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(Color(red: 0.45, green: 0.30, blue: 0.10), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                        .tint(Color.white)
                }
                Text(isSubmitting ? t("提交緊…", "Submitting…") : t("提交許願", "Submit wish"))
                    .font(.headline)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.accentFill)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(!isValid || isSubmitting)
        .opacity(!isValid || isSubmitting ? 0.45 : 1)
        .accessibilityIdentifier("wishlistSubmit")
    }

    private func submit() {
        guard isValid, !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        Task {
            do {
                try await viewModel.submit(
                    nickname: trimmedNickname,
                    category: category,
                    title: trimmedTitle,
                    body: trimmedBody
                )
                dismiss()
            } catch {
                // 離線／逾時／後端拒絕分開講；表單內容保留，唔使重打。
                errorMessage = WishlistError.message(for: error)
                isSubmitting = false
            }
        }
    }
}
