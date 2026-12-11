import SwiftUI
import SwiftData
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - AI 對話 A+C（＋ Gemini 雲端 B，經轉發）
// A：本機規則問答（計數）。C：Apple Intelligence 本機模型（iOS 26 + 支援機型先有）。
// B：Gemini 雲端（v4.1.7 經 Cloudflare Worker 轉發，新加坡出口；唔使喺 App 入面貼 key，
//    問題同本機計好嘅數字會經轉發傳去 Google；任何失敗都靜靜跌返去 A＋C。
// 記帳問題：AI（B／C）回傳嘅文字要通過數字驗證先會用：入面每個數字都要喺本機答案搵到，唔可以作新數。
// 一般問題（本機答唔到嗰啲）：由 Gemini／Apple Intelligence 直接答，唔做數字驗證，
// 但提示會禁佢作任何記帳數字。

struct ChatMessage: Identifiable {
    var id = UUID()
    var isUser: Bool
    var text: String
}

// v4.1.9：共用對話 store——問緊嗰陣可以離開去睇其他嘢，
// 請求唔會因導航取消，答案保留喺歷史，返嚟之前 AI tab 有紅點提示。
final class AIChatStore: ObservableObject {
    static let shared = AIChatStore()
    @Published var messages: [ChatMessage] = [
        ChatMessage(isUser: false, text: AppLanguage.text("你好，我係 Meowney AI 貓喵助理。你可以問我：今個月食飯使咗幾多？邊度使最多？預算用咗幾多？今日使咗幾多？", "Hello, I'm your Meowney AI cat assistant. You can ask me: How much did I spend on dining this month? Where did I spend the most? How much of my budget have I used? How much did I spend today?"))
    ]
    @Published var isThinking = false
    @Published var hasUnreadAnswer = false
    var isChatVisible = false
    var askTask: Task<Void, Never>? = nil
    var lastAnswerSource: AIAnswerSource? = nil
}

enum AIAnswerSource {
    case local
    case gemini
    case appleIntelligence
}

struct AIChatView: View {
    var initialQuestion: String = ""
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var didAskInitial = false
    @ObservedObject private var store = AIChatStore.shared
    @State private var input = ""
    private var messages: [ChatMessage] { store.messages }
    private var isThinking: Bool { store.isThinking }
    // v4.1.8：本機 AI 免費唔使密碼；Gemini 雲端只喺已解鎖嗰陣先用。
    @ObservedObject private var pinGate = AIPinGate.shared

    private var lastAnswerSource: AIAnswerSource? { store.lastAnswerSource }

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
        chatContent
            .navigationTitle(AppLanguage.text("AI 對話", "AI Chat", code: appLanguage))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                pinGate.refresh()
                store.isChatVisible = true
                store.hasUnreadAnswer = false
                askInitialIfNeeded()
            }
            .onDisappear {
                store.isChatVisible = false
            }
    }

    private func askInitialIfNeeded() {
        if !initialQuestion.isEmpty && !didAskInitial {
            didAskInitial = true
            ask(initialQuestion)
        }
    }

    private var chatContent: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { message in
                            HStack {
                                if message.isUser { Spacer() }
                                Text(message.text)
                                    .foregroundStyle(message.isUser ? .white : Theme.text)
                                    .padding(12)
                                    .background(message.isUser ? Theme.accent : Theme.card)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                if !message.isUser { Spacer() }
                            }
                        }
                        if isThinking {
                            HStack(spacing: 12) {
                                ProgressView(AppLanguage.text("諗緊…", "Thinking…", code: appLanguage))
                                    .foregroundStyle(Theme.secondaryText)
                                Button(AppLanguage.text("取消", "Cancel", code: appLanguage)) {
                                    store.askTask?.cancel()
                                }
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.accent)
                                .frame(minWidth: 44, minHeight: 44)
                            }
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
        if trimmed.isEmpty || store.isThinking { return }
        store.messages.append(ChatMessage(isUser: true, text: trimmed))
        input = ""
        store.isThinking = true
        let snapshot = transactions
        let languageCode = appLanguage
        let geminiUnlocked = pinGate.unlocked
        store.askTask = Task {
            let localAnswer = LocalAIAnswer.answer(question: trimmed, transactions: snapshot)
            let isLedger = LocalAIAnswer.isLedgerQuestion(question: trimmed)
            var finalAnswer = localAnswer
            var source: AIAnswerSource = .local
            // v4.1.7：經轉發問 Gemini（唔使 key）；失敗（nil）就跌返去 Apple Intelligence。
            // 記帳問題：數字驗證通過先用；作咗新數就棄用，用返本機答案。
            // 一般問題：唔做數字驗證（答案本身唔會有記帳數字）。
            var geminiFailed = false
            if geminiUnlocked {
                if let geminiAnswer = await geminiAnswer(question: trimmed, localAnswer: localAnswer, languageCode: languageCode, isLedger: isLedger) {
                    if !isLedger || numbersMatch(aiText: geminiAnswer, localAnswer: localAnswer) {
                        finalAnswer = geminiAnswer
                        source = .gemini
                    }
                } else if !Task.isCancelled {
                    geminiFailed = true
                }
            }
            if !geminiUnlocked && source == .local && !Task.isCancelled, let aiAnswer = await appleIntelligenceAnswer(question: trimmed, localAnswer: localAnswer, languageCode: languageCode, isLedger: isLedger) {
                // Apple Intelligence 一樣：記帳問題要通過數字驗證先用；一般問題直接用。
                if !isLedger || numbersMatch(aiText: aiAnswer, localAnswer: localAnswer) {
                    finalAnswer = aiAnswer
                    source = .appleIntelligence
                }
            }
            if Task.isCancelled {
                finalAnswer = localAnswer + AppLanguage.text("\n（已取消 Gemini，上面係本機回答。）", "\n(Gemini cancelled — the above is the on-device answer.)", code: languageCode)
                source = .local
            } else if geminiFailed && source == .local {
                finalAnswer = localAnswer + AppLanguage.text("\n（Gemini 冇回應，已用本機回答。）", "\n(Gemini did not respond — using the on-device answer.)", code: languageCode)
            }
            store.messages.append(ChatMessage(isUser: false, text: finalAnswer))
            store.lastAnswerSource = source
            store.isThinking = false
            store.askTask = nil
            if !store.isChatVisible {
                store.hasUnreadAnswer = true
            }
        }
    }

    // MARK: - Gemini 雲端 AI（option B，經轉發）
    // v4.1.7：經 Cloudflare Worker 轉發問 Gemini（新加坡出口，避開香港地區限制），
    // 唔使喺 App 入面貼 key；網址同 shared secret 喺 RelayConfig.swift 混淆存放，
    // 每次呼叫帶 X-Relay-Secret header。任何失敗都回 nil，唔彈 error。
    // 絕對唔好將 secret 或者解出嚟嘅網址寫入 log。
    private func geminiAnswer(question: String, localAnswer: String, languageCode: String, isLedger: Bool) async -> String? {
        guard let url = RelayConfig.relayURL, let secret = RelayConfig.relaySecret else { return nil }
        let prompt = geminiPrompt(question: question, localAnswer: localAnswer, languageCode: languageCode, isLedger: isLedger)
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        // v4.1.9：總預算——Gemini 15 秒逾時，唔再串連 Apple Intelligence 長等。
        request.timeoutInterval = 15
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
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        } catch {
            return nil
        }
    }

    // v4.1.7：兩個模式，同網頁版一致。
    // 記帳問題：數字／商戶名只可以用本機答案，照抄，唔好作新數。
    // 一般問題：本機答唔到，直接答，唔好作任何記帳數字／金額／商戶名。
    private func geminiPrompt(question: String, localAnswer: String, languageCode: String, isLedger: Bool) -> String {
        if isLedger {
            return AppLanguage.text("你係一個香港記帳助手，用繁體中文簡潔回答。用戶問題：「" + question + "」。本機計好嘅數據：" + localAnswer + "。請用自然語氣覆述同畀一句建議，金額照抄（例如 10,050 唔可以寫成 0,050），唔好作新數字。", "You are a Hong Kong expense-tracking assistant. Answer concisely in English. User question: \"" + question + "\". Data calculated on-device: " + localAnswer + ". Restate it in a natural tone and give one suggestion. Copy amounts verbatim (e.g. 10,050 must never become 0,050). Do not invent new figures.", code: languageCode)
        }
        return AppLanguage.text("你係記帳助手 Gemini。呢個唔係記帳問題，本機答唔到，你可以直接答（例如你係咩 model、你識做咩、一般知識）。規則：絕對唔好作任何記帳數字、金額、商戶名或者交易記錄出嚟；如果用戶追問記帳數字，就話要問記帳問題先計到。用同用戶問題一樣嘅語言回覆。用戶問題：「" + question + "」。", "You are the ledger assistant Gemini. This is not a ledger question and the on-device AI cannot answer it, so answer it directly (for example what model you are, what you can do, general knowledge). Rules: never invent any ledger figures, amounts, merchant names or transaction records; if the user asks for ledger figures, say they need to ask a ledger question first. Reply in the same language as the user's question. User question: \"" + question + "\".", code: languageCode)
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

    private func appleIntelligenceAnswer(question: String, localAnswer: String, languageCode: String, isLedger: Bool) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if SystemLanguageModel.default.availability != .available {
                return nil
            }
            let session = LanguageModelSession()
            let prompt = geminiPrompt(question: question, localAnswer: localAnswer, languageCode: languageCode, isLedger: isLedger)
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
