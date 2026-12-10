import SwiftUI
import SwiftData
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - AI 對話 A+C
// A：本機規則問答（計數）。C：Apple Intelligence 本機模型（iOS 26 + 支援機型先有）。
// 唔用雲端 API，帳目唔上傳。

struct ChatMessage: Identifiable {
    var id = UUID()
    var isUser: Bool
    var text: String
}

struct AIChatView: View {
    var initialQuestion: String = ""
    @Query(filter: #Predicate<LedgerTransaction> { !$0.isTrashed }, sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @State private var didAskInitial = false
    @State private var messages: [ChatMessage] = [
        ChatMessage(isUser: false, text: "你好，我係本機 AI。你可以問我：今個月食飯使咗幾多？邊度使最多？預算用咗幾多？今日使咗幾多？")
    ]
    @State private var input = ""
    @State private var isThinking = false

    private let suggestions = ["今個月使咗幾多", "今個月餐飲使咗幾多", "邊度使最多", "預算用咗幾多", "今日使咗幾多", "有幾多待確認"]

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
                            ProgressView("諗緊…")
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(16)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button(suggestion) {
                                ask(suggestion)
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
                HStack(spacing: 10) {
                    TextField("問下你嘅帳目…", text: $input)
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
        .navigationTitle("AI 對話（本機）")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !initialQuestion.isEmpty && !didAskInitial {
                didAskInitial = true
                ask(initialQuestion)
            }
        }
    }

    private func ask(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || isThinking { return }
        messages.append(ChatMessage(isUser: true, text: trimmed))
        input = ""
        isThinking = true
        let snapshot = transactions
        Task {
            let localAnswer = LocalAIAnswer.answer(question: trimmed, transactions: snapshot)
            var finalAnswer = localAnswer
            if let aiAnswer = await appleIntelligenceAnswer(question: trimmed, localAnswer: localAnswer) {
                finalAnswer = aiAnswer
            }
            messages.append(ChatMessage(isUser: false, text: finalAnswer))
            isThinking = false
        }
    }

    private func appleIntelligenceAnswer(question: String, localAnswer: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if SystemLanguageModel.default.availability != .available {
                return nil
            }
            let session = LanguageModelSession()
            let prompt = "你係一個香港記帳助手，用繁體中文簡潔回答。用戶問題：「" + question + "」。本機計好嘅數據：" + localAnswer + "。請用自然語氣覆述同畀一句建議，唔好作新數字。"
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
