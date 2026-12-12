import SwiftUI

// MARK: - 許願意見區（內置許願牆）
//
// 設定 → 許願意見區入嚟：公開許願列表（熱門／最新）、分類篩選、
// 提許願表單、許願詳情＋讚好（每部裝置每個許願只讚一次）、開發者回覆。
// 後端 API contract：
//   GET  {base}/api/wishes?sort=hot|new
//        -> { wishes: [{ id, nickname, category, title, body, likes, createdAt, devReply? }] }
//   POST {base}/api/wishes { nickname, category, title, body, deviceId, honeypot: "" }
//   POST {base}/api/wishes/{id}/like { deviceId } -> { likes, liked }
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
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// 檢查 HTTP 狀態；非 2xx 就盡量抽後端 { error: "..." } 訊息俾用戶睇。
    private static func validate(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw WishlistError.server(nil)
        }
        guard (200..<300).contains(http.statusCode) else {
            var message: String? = nil
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                message = (object["error"] as? String)
                    ?? ((object["error"] as? [String: Any])?["message"] as? String)
                    ?? (object["message"] as? String)
            }
            throw WishlistError.server(message)
        }
    }

    static func fetchWishes(sort: WishSort) async throws -> [Wish] {
        let request = try makeRequest(
            path: "/api/wishes",
            queryItems: [URLQueryItem(name: "sort", value: sort.rawValue)]
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
        do {
            return try JSONDecoder().decode(WishListResponse.self, from: data).wishes
        } catch {
            throw WishlistError.badResponse
        }
    }

    static func submitWish(nickname: String, category: String, title: String, body: String, deviceID: String) async throws {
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
    }

    static func likeWish(id: String, deviceID: String) async throws -> WishLikeResponse {
        let encodedID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        var request = try makeRequest(path: "/api/wishes/\(encodedID)/like")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(WishLikePayload(deviceId: deviceID))
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
        do {
            return try JSONDecoder().decode(WishLikeResponse.self, from: data)
        } catch {
            throw WishlistError.badResponse
        }
    }
}

enum WishlistError: LocalizedError {
    case invalidURL
    case badResponse
    case server(String?)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return AppLanguage.text("許願服務網址未設定好，請稍後再試。", "The wishlist service address is not set up yet. Please try again later.")
        case .badResponse:
            return AppLanguage.text("伺服器回覆格式唔啱，請稍後再試。", "The server returned an unexpected response. Please try again later.")
        case .server(let message):
            if let message, !message.isEmpty {
                return message
            }
            return AppLanguage.text("伺服器暫時用唔到，請稍後再試。", "The server is unavailable right now. Please try again later.")
        }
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
        // id 容忍字串或數字，後端用邊種都入到。
        if let stringID = try? container.decode(String.self, forKey: .id) {
            id = stringID
        } else if let intID = try? container.decode(Int.self, forKey: .id) {
            id = String(intID)
        } else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "Wish id missing")
        }
        // 除 id 外全部容錯：一筆資料欄位唔齊都唔好拖冧成個列表。
        nickname = (try? container.decodeIfPresent(String.self, forKey: .nickname)) ?? nil ?? ""
        category = (try? container.decodeIfPresent(String.self, forKey: .category)) ?? nil ?? ""
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil ?? ""
        body = (try? container.decodeIfPresent(String.self, forKey: .body)) ?? nil ?? ""
        if let intLikes = try? container.decode(Int.self, forKey: .likes) {
            likes = max(0, intLikes)
        } else if let doubleLikes = try? container.decode(Double.self, forKey: .likes),
                  doubleLikes.isFinite {
            // 超大／負數 likes 唔好令 Int() 轉換 crash 或者顯示負讚。
            likes = Int(min(max(doubleLikes.rounded(), 0), 1_000_000_000))
        } else {
            likes = 0
        }
        createdAt = (try? Wish.decodeDate(from: container)) ?? Date(timeIntervalSince1970: 0)
        devReply = (try? container.decodeIfPresent(String.self, forKey: .devReply)) ?? nil
        status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? nil
    }

    /// createdAt 容忍 ISO8601 字串（有冇小數秒都得）或 epoch 秒／毫秒數字。
    private static func decodeDate(from container: KeyedDecodingContainer<CodingKeys>) throws -> Date {
        if let text = try? container.decode(String.self, forKey: .createdAt) {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: text) {
                return date
            }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = plain.date(from: text) {
                return date
            }
            throw DecodingError.dataCorruptedError(forKey: .createdAt, in: container, debugDescription: "createdAt is not ISO8601")
        }
        if let number = try? container.decode(Double.self, forKey: .createdAt) {
            // 大過 10^11 當毫秒，否則當秒。
            return Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
        }
        throw DecodingError.dataCorruptedError(forKey: .createdAt, in: container, debugDescription: "createdAt missing")
    }
}

private struct WishListResponse: Decodable {
    var wishes: [Wish]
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

struct WishLikeResponse: Decodable {
    var likes: Int
    var liked: Bool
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

    static func displayName(for rawValue: String) -> String {
        WishCategory(rawValue: rawValue)?.label ?? rawValue
    }

    static func displayStatus(for rawValue: String) -> String {
        switch rawValue {
        case "進行中考慮": return AppLanguage.text("進行中考慮", "Under consideration")
        case "已計劃": return AppLanguage.text("已計劃", "Planned")
        case "已完成": return AppLanguage.text("已完成", "Done")
        case "唔做住": return AppLanguage.text("唔做住", "Not planned for now")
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
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "zh_HK")
        formatter.dateFormat = AppLanguage.isEnglish ? "MMM d, yyyy" : "yyyy年M月d日"
        return formatter.string(from: date)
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
    let isSeedMode: Bool
    private let deviceID: String
    private var hasLoaded = false
    private var loadGeneration = 0
    private var seedSubmitCounter = 0

    private static let deviceIDKey = "wishlistDeviceID"
    private static let likedIDsKey = "wishlistLikedIDs"
    static let nicknameKey = "wishlistNickname"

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
            if let existing = defaults.string(forKey: Self.deviceIDKey), !existing.isEmpty {
                deviceID = existing
            } else {
                let generated = UUID().uuidString
                defaults.set(generated, forKey: Self.deviceIDKey)
                deviceID = generated
            }
            likedIDs = Set(defaults.stringArray(forKey: Self.likedIDsKey) ?? [])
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
        hasLoaded = true
        actionError = nil
        if isSeedMode {
            wishes = Self.sortedSamples(sort: sort)
            loadError = nil
            isLoading = false
            return
        }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let fetched = try await WishlistAPI.fetchWishes(sort: sort)
            // 快速切換排序嗰陣，舊請求遲返唔好覆蓋新排序嘅結果。
            guard generation == loadGeneration else { return }
            wishes = fetched
            loadError = nil
        } catch {
            guard generation == loadGeneration else { return }
            // 有舊資料就保留顯示，淨係喺冇資料嗰陣先出全屏錯誤。
            if wishes.isEmpty {
                loadError = Self.message(for: error)
            } else {
                actionError = Self.message(for: error)
            }
        }
        isLoading = false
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
        guard !likedIDs.contains(wish.id), !likingIDs.contains(wish.id) else { return }
        actionError = nil
        likedIDs.insert(wish.id)
        updateLikes(id: wish.id, delta: 1)
        persistLikedIDs()

        if isSeedMode { return }
        likingIDs.insert(wish.id)
        Task {
            do {
                let response = try await WishlistAPI.likeWish(id: wish.id, deviceID: deviceID)
                setLikes(id: wish.id, likes: response.likes)
                if !response.liked {
                    // 後端話冇計到（例如之前已經讚過）：還原本機讚好狀態。
                    likedIDs.remove(wish.id)
                    persistLikedIDs()
                }
            } catch {
                likedIDs.remove(wish.id)
                updateLikes(id: wish.id, delta: -1)
                persistLikedIDs()
                actionError = Self.message(for: error)
            }
            likingIDs.remove(wish.id)
        }
    }

    /// 提交許願；成功後切去「最新」重新載入，等用戶即刻見到自己嗰個。
    func submit(nickname: String, category: WishCategory, title: String, body: String) async throws {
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
        try await WishlistAPI.submitWish(
            nickname: nickname,
            category: category.rawValue,
            title: title,
            body: body,
            deviceID: deviceID
        )
        UserDefaults.standard.set(nickname, forKey: Self.nicknameKey)
        sort = .newest
        await load()
        notice = AppLanguage.text("許願已提交，多謝你！", "Wish submitted — thank you!")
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
        UserDefaults.standard.set(Array(likedIDs), forKey: Self.likedIDsKey)
    }

    private static func message(for error: Error) -> String {
        if let wishlistError = error as? WishlistError, let description = wishlistError.errorDescription {
            return description
        }
        return AppLanguage.text("網絡連唔到，請檢查連線再試。", "Could not connect. Check your connection and try again.")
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
            WishFormView(viewModel: viewModel)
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
                    .font(.subheadline)
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? Theme.accent : Color.clear)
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
                .background(isSelected ? Theme.accent : Theme.cardLight)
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
                    .background(Theme.accent)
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
                    .font(.subheadline)
                Text("\(wish.likes)")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(isLiked ? Color.white : Theme.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isLiked ? Theme.accent : Color.clear)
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
            .background(isLiked ? Theme.accent : Color.clear)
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

    private let nicknameLimit = 20
    private let titleLimit = 60
    private let bodyLimit = 500

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var trimmedNickname: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedBody: String { bodyText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isValid: Bool {
        !trimmedNickname.isEmpty && trimmedNickname.count <= nicknameLimit
            && trimmedTitle.count >= 2 && trimmedTitle.count <= titleLimit
            && !trimmedBody.isEmpty && trimmedBody.count <= bodyLimit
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
                        fieldLabel(t("暱稱", "Nickname"), count: trimmedNickname.count, limit: nicknameLimit)
                        textField(placeholder: t("例如：貓奴阿May", "e.g. CatFanMay"), text: $nickname)
                        fieldLabel(t("分類", "Category"), count: nil, limit: nil)
                        categoryPicker
                        fieldLabel(t("標題", "Title"), count: trimmedTitle.count, limit: titleLimit)
                        textField(placeholder: t("一句講晒你想要咩", "Sum up your wish in one line"), text: $title)
                        fieldLabel(t("詳細講下", "Details"), count: trimmedBody.count, limit: bodyLimit)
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
            }
            .safeAreaInset(edge: .bottom) {
                submitButton
                    .padding(.horizontal, Theme.pageMargin)
                    .padding(.vertical, 12)
                    .background(Theme.background.opacity(0.95))
            }
        }
        .keyboardDismissable()
        .interactiveDismissDisabled(isSubmitting)
        .onAppear {
            if nickname.isEmpty, !viewModel.isSeedMode {
                nickname = UserDefaults.standard.string(forKey: WishlistViewModel.nicknameKey) ?? ""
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
            .background(Theme.accent)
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
                if let wishlistError = error as? WishlistError {
                    errorMessage = wishlistError.errorDescription
                } else {
                    errorMessage = t("提交唔到，請檢查網絡再試。", "Could not submit. Check your connection and try again.")
                }
                isSubmitting = false
            }
        }
    }
}
