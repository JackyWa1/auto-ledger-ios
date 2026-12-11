import Foundation
import SwiftData

// MARK: - v4.1.7 AI 自動商家分類（參考 Ching「AI 自動商家分類」）
// 觸發：交易經 Shortcut／貼上測試／OCR 匯入嗰陣，規則分類認唔出商戶分類
// （分類係「其他」）＋商戶名係真名，先問 Gemini 建議分類。規則已經認得出
// 嘅商戶唔使問（慳 quota）；學過嘅商戶規則優先，唔使問。
//
// 傳送內容：只傳商戶名＋可選分類清單。唔傳金額、卡號、結餘、帳戶名或者
// 其他交易資料。經同一個 Cloudflare Worker 轉發問 Gemini，帶 X-Relay-Secret。
//
// 建議只係建議：寫入待確認交易嘅分類，等用戶確認先入帳，絕對唔會自動確認。
// 用戶確認嗰陣，confirmTransaction 會將商戶→分類記入商戶規則，
// 下次同一個商戶唔使再問 AI。Gemini 回覆唔係清單入面嘅分類，就當未知。
//
// v4.1.8：Gemini 未解鎖就唔做自動分類（唔傳任何嘢出去）；解鎖一次記住之後先做。

enum AICategorySuggester {

    /// 問 Gemini 嗰陣可以揀嘅分類（唔包薪金——商戶消費唔會係薪金；
    /// 唔包其他——答「其他」即係等於認唔出，唔當建議）。
    static let suggestableCategories: [ExpenseCategory] = [
        .dining, .transport, .supermarket, .convenience, .shopping, .entertainment,
        .medical, .home, .education, .misc, .clothing,
        .subscription, .social, .beauty
    ]

    /// 呢筆交易值唔值得問 AI：開關開咗、唔係轉賬、分類係「其他」、
    /// 商戶名係真名、未學過呢個商戶。
    static func shouldSuggest(
        merchant: String,
        category: ExpenseCategory,
        direction: TransactionDirection
    ) -> Bool {
        guard AIPinStore.isGeminiUnlocked else { return false }
        guard FeatureStore.aiAutoClassifyEnabled else { return false }
        guard direction != .transfer else { return false }
        guard category == .other else { return false }
        guard BankMessageParser.isRealMerchantName(merchant) else { return false }
        guard FeatureStore.learned(for: merchant) == nil else { return false }
        return true
    }

    /// 匯入之後喺背景問 AI 建議分類，返嚟嗰陣如果筆交易仲係待確認、
    /// 而且用戶未改過分類，就將建議寫入分類（仍然待確認，等用戶確認）。
    /// 任何失敗都靜靜算數，保留規則分類＋待確認。
    @MainActor
    static func classifyIfNeeded(transaction: LedgerTransaction) {
        guard transaction.status == .pending, !transaction.isTrashed else { return }
        guard let category = ExpenseCategory(rawValue: transaction.categoryRaw) else { return }
        guard shouldSuggest(merchant: transaction.merchant, category: category, direction: transaction.direction) else { return }
        let originalCategoryRaw = transaction.categoryRaw
        let merchant = transaction.merchant
        Task {
            guard let suggested = await suggestCategory(for: merchant) else { return }
            guard transaction.modelContext != nil else { return }
            guard transaction.status == .pending, !transaction.isTrashed else { return }
            guard transaction.categoryRaw == originalCategoryRaw else { return }
            guard FeatureStore.learned(for: merchant) == nil else { return }
            transaction.categoryRaw = suggested.rawValue
            transaction.aiSuggestedCategoryRaw = suggested.rawValue
            transaction.needsReview = true
            try? SharedModelContainer.shared.mainContext.save()
        }
    }

    /// 只傳商戶名＋分類清單問 Gemini，揀一個分類。回覆唔係清單入面就回 nil。
    static func suggestCategory(for merchant: String) async -> ExpenseCategory? {
        guard AIPinStore.isGeminiUnlocked else { return nil }
        guard FeatureStore.aiAutoClassifyEnabled else { return nil }
        guard let url = RelayConfig.relayURL, let secret = RelayConfig.relaySecret else { return nil }
        let list = suggestableCategories.map { $0.rawValue }.joined(separator: "、")
        let prompt = "商戶名：「\(merchant)」。請由以下分類揀一個最適合呢個商戶嘅分類，只回覆分類名，唔好加其他字。如果唔肯定，就只回覆「未知」。分類：\(list)。"
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(secret, forHTTPHeaderField: "X-Relay-Secret")
        request.httpBody = bodyData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else { return nil }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let candidates = json["candidates"] as? [[String: Any]],
                let firstCandidate = candidates.first,
                let content = firstCandidate["content"] as? [String: Any],
                let parts = content["parts"] as? [[String: Any]],
                let firstPart = parts.first,
                let text = firstPart["text"] as? String else { return nil }
            return parseSuggestion(text)
        } catch {
            return nil
        }
    }

    /// 由 Gemini 回覆抽出分類：先試全文完全相符，唔得就睇下入面係咪
    /// 只包含一個清單入面嘅分類名（例如「餐飲。」）。多過一個／一個都冇就當未知。
    static func parseSuggestion(_ text: String) -> ExpenseCategory? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "。、；,.!！"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "未知" { return nil }
        if let exact = ExpenseCategory(rawValue: trimmed), suggestableCategories.contains(exact) {
            return exact
        }
        let found = suggestableCategories.filter { trimmed.contains($0.rawValue) }
        if found.count == 1 { return found.first }
        return nil
    }
}
