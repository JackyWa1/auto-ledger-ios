import SwiftUI
import SwiftData
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - AI 對話 A+C（＋ Gemini 雲端 B）
// A：本機規則問答（計數）。C：Apple Intelligence 本機模型（iOS 26 + 支援機型先有）。
// B：Gemini 雲端（要喺設定入面填 Gemini API key 先用；有 key 嗰陣優先用，
//    問題同本機計好嘅數字會傳去 Google；任何失敗都靜靜跌返去 A＋C。
// AI（B／C）回傳嘅文字要通過數字驗證先會用：入面每個數字都要喺本機答案搵到，唔可以作新數。

struct ChatMessage: Identifiable {
    var id = UUID()
    var isUser: Bool
    var text: String
}

struct AIChatView: View {
    var initialQuestion: String = ""
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var didAskInitial = false
    @State private var messages: [ChatMessage] = [
        ChatMessage(isUser: false, text: AppLanguage.text("你好，我係本機 AI。你可以問我：今個月食飯使咗幾多？邊度使最多？預算用咗幾多？今日使咗幾多？", "Hello, I'm your on-device AI. You can ask me: How much did I spend on dining this month? Where did I spend the most? How much of my budget have I used? How much did I spend today?"))
    ]
    @State private var input = ""
    @State private var isThinking = false

    // 上一次答案嘅來源（nil = 未答過任何問題）。Gemini 嗰陣要寫明係雲端回答（資料會傳去 Google）。
    private enum AnswerSource {
        case local
        case gemini
        case appleIntelligence
    }
    @State private var lastAnswerSource: AnswerSource? = nil

    // 建議問題：顯示跟語言翻譯，問嗰陣用返中文原句（LocalAIAnswer 嘅「邊度使最多」等分支只認中文，見 CoreFeatures.swift）。
    private let suggestions: [(zh: String, en: String)] = [
        (zh: "今個月使咗幾多", en: "How much did I spend this month"),
        (zh: "今個月餐飲使咗幾多", en: "How much did I spend on dining this month"),
        (zh: "邊度使最多", en: "Where did I spend the most"),
        (zh: "預算用咗幾多", en: "How much of my budget have I used"),
        (zh: "今日使咗幾多", en: "How much did I spend today"),
        (zh: "有幾多待確認", en: "How many pending transactions")
    ]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { message in
                            HStack {
                                if message.isUser { Spacer() }
                                Text(message.text)
                                    .foregroundStyle(message.isUser ? .black : .white)
                                    .padding(12)
                                    .background(message.isUser ? Theme.accent : Theme.card)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                if !message.isUser { Spacer() }
                            }
                        }
                        if isThinking {
                            ProgressView(AppLanguage.text("諗緊…", "Thinking…", code: appLanguage))
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(16)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.zh) { suggestion in
                            Button(AppLanguage.text(suggestion.zh, suggestion.en, code: appLanguage)) {
                                ask(suggestion.zh)
                            }
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.cardLight)
                            .foregroundStyle(Theme.accent)
                            .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                if let sourceText = lastAnswerSourceText {
                    Text(sourceText)
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                }
                HStack(spacing: 10) {
                    TextField(AppLanguage.text("問下你嘅帳目…", "Ask about your ledger…", code: appLanguage), text: $input)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        ask(input)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || isThinking)
                }
                .padding(16)
            }
        }
        .navigationTitle(AppLanguage.text("AI 對話（本機）", "AI Chat (On-device)", code: appLanguage))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !initialQuestion.isEmpty && !didAskInitial {
                didAskInitial = true
                ask(initialQuestion)
            }
        }
    }

    // 上一次答案來源嘅顯示文字（nil = 未答過，唔顯示）。
    private var lastAnswerSourceText: String? {
        guard let lastAnswerSource = lastAnswerSource else { return nil }
        switch lastAnswerSource {
        case .local:
            return AppLanguage.text("上一次由本機回答", "Last answer from on-device AI", code: appLanguage)
        case .gemini:
            return AppLanguage.text("上一次由 Gemini 雲端回答（資料會傳去 Google）", "Last answer from Gemini cloud (data is sent to Google)", code: appLanguage)
        case .appleIntelligence:
            return AppLanguage.text("上一次由 Apple Intelligence 回答", "Last answer from Apple Intelligence", code: appLanguage)
        }
    }

    private func ask(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || isThinking { return }
        messages.append(ChatMessage(isUser: true, text: trimmed))
        input = ""
        isThinking = true
        let snapshot = transactions
        let languageCode = appLanguage
        Task {
            let localAnswer = LocalAIAnswer.answer(question: trimmed, transactions: snapshot)
            var finalAnswer = localAnswer
            var source: AnswerSource = .local
            // 有 Gemini key 嗰陣優先用 Gemini；失敗（nil）就跌返去 Apple Intelligence。
            if let geminiAnswer = await geminiAnswer(question: trimmed, localAnswer: localAnswer, languageCode: languageCode) {
                // Gemini 有回覆：數字驗證通過先用；作咗新數就棄用，用返本機答案。
                if numbersMatch(aiText: geminiAnswer, localAnswer: localAnswer) {
                    finalAnswer = geminiAnswer
                    source = .gemini
                }
            } else if let aiAnswer = await appleIntelligenceAnswer(question: trimmed, localAnswer: localAnswer) {
                // Apple Intelligence 一樣要通過數字驗證先用。
                if numbersMatch(aiText: aiAnswer, localAnswer: localAnswer) {
                    finalAnswer = aiAnswer
                    source = .appleIntelligence
                }
            }
            messages.append(ChatMessage(isUser: false, text: finalAnswer))
            lastAnswerSource = source
            isThinking = false
        }
    }

    // MARK: - Gemini 雲端 AI（option B）
    // 有 GeminiKeyStore.apiKey（CoreFeatures.swift，Keychain 儲存）先會呼叫；
    // 冇 key 就直接回 nil，維持而家嘅本機 A＋C 行為。任何失敗都回 nil，唔彈 error。
    // 絕對唔好將 API key 寫入 log。
    private func geminiAnswer(question: String, localAnswer: String, languageCode: String) async -> String? {
        guard let key = GeminiKeyStore.apiKey, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent?key=" + key) else { return nil }
        let prompt = AppLanguage.text("你係一個香港記帳助手，用繁體中文簡潔回答。用戶問題：「" + question + "」。本機計好嘅數據：" + localAnswer + "。請用自然語氣覆述同畀一句建議，唔好作新數字。", "You are a Hong Kong expense-tracking assistant. Answer concisely in English. User question: \"" + question + "\". Data calculated on-device: " + localAnswer + ". Restate it in a natural tone and give one suggestion. Do not invent new figures.", code: languageCode)
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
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
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        } catch {
            return nil
        }
    }

    // MARK: - AI 數字驗證（審計第 14 項）
    // AI 文字入面每一個數字都要喺本機答案入面搵到相同數值（容差 0.01）先接受；
    // AI 文字完全冇數字嗰陣直接接受。
    private func numbersMatch(aiText: String, localAnswer: String) -> Bool {
        let aiNumbers = extractNumbers(from: aiText)
        if aiNumbers.isEmpty { return true }
        let localNumbers = extractNumbers(from: localAnswer)
        for number in aiNumbers {
            if !localNumbers.contains(where: { abs($0 - number) <= 0.01 }) { return false }
        }
        return true
    }

    // 由文字抽出全部十進制數字（金額／百分比／筆數），忽略千分位逗號。
    private func extractNumbers(from text: String) -> [Double] {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
        var numbers: [Double] = []
        let pattern = #"\d+(?:\.\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(cleaned.startIndex..., in: cleaned)
        for match in regex.matches(in: cleaned, range: range) {
            if let matchRange = Range(match.range, in: cleaned), let value = Double(cleaned[matchRange]) {
                numbers.append(value)
            }
        }
        return numbers
    }

    private func appleIntelligenceAnswer(question: String, localAnswer: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if SystemLanguageModel.default.availability != .available {
                return nil
            }
            let session = LanguageModelSession()
            let prompt = AppLanguage.text("你係一個香港記帳助手，用繁體中文簡潔回答。用戶問題：「" + question + "」。本機計好嘅數據：" + localAnswer + "。請用自然語氣覆述同畀一句建議，唔好作新數字。", "You are a Hong Kong expense-tracking assistant. Answer concisely in English. User question: \"" + question + "\". Data calculated on-device: " + localAnswer + ". Restate it in a natural tone and give one suggestion. Do not invent new figures.")
            do {
                let response = try await session.respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}
