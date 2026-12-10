import SwiftUI
import SwiftData
import PhotosUI
import Vision
import Speech
import AVFoundation

// MARK: - 收據 OCR

struct ReceiptOCRView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var recognizedText = ""
    @State private var merchant = ""
    @State private var amountText = ""
    @State private var message = ""
    @State private var isWorking = false
    @State private var currencyCode = "HKD"
    @State private var receiptDate = Date()
    @State private var detectedCurrencyText = ""
    @State private var detectedDateText = ""

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Form {
                Section("影相 / 揀相") {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("揀收據相片", systemImage: "photo.on.rectangle")
                    }
                    Text("用 iPhone 本機 Vision 文字辨識，唔上傳。辨識完請核對金額先入帳。")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    if isWorking {
                        ProgressView("辨識緊…")
                    }
                }
                .listRowBackground(Theme.card)
                Section("辨識結果（可修改）") {
                    TextField("商戶", text: $merchant)
                    TextField("金額", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("幣別", selection: $currencyCode) {
                        ForEach(["HKD", "CNY", "JPY", "USD", "EUR", "GBP"], id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    if !detectedCurrencyText.isEmpty {
                        Text("偵測到幣別：" + detectedCurrencyText)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    DatePicker("交易日期", selection: $receiptDate, displayedComponents: [.date, .hourAndMinute])
                    if !detectedDateText.isEmpty {
                        Text("偵測到日期：" + detectedDateText)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    if !recognizedText.isEmpty {
                        Text(recognizedText)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(8)
                    }
                    Button("入帳（待確認）") { saveTransaction() }
                        .disabled(Double(amountText) == nil)
                    if !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("收據 OCR")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem = newItem else { return }
            Task {
                await recognize(item: newItem)
            }
        }
    }

    private func recognize(item: PhotosPickerItem) async {
        isWorking = true
        message = ""
        defer { isWorking = false }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data),
              let cgImage = image.cgImage else {
            message = "讀唔到相片。"
            return
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            message = "辨識失敗：" + error.localizedDescription
            return
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        recognizedText = lines.joined(separator: "\n")
        if let first = lines.first {
            merchant = first
        }
        if let parsed = BankMessageParser.parseAmountString(extractAmount(from: recognizedText)) {
            amountText = String(format: "%.2f", Double(parsed.amountMinor) / 100.0)
        }
        let detectedCurrency = detectCurrency(from: recognizedText)
        currencyCode = detectedCurrency
        detectedCurrencyText = detectedCurrency
        if let detectedDate = extractReceiptDate(from: recognizedText) {
            receiptDate = detectedDate
            detectedDateText = LedgerFormat.dateTimeText(detectedDate)
        } else {
            detectedDateText = ""
        }
        message = "辨識完成，請核對商戶、金額、幣別同日期。"
    }

    private func extractAmount(from text: String) -> String {
        let totalKeywords = ["總計", "合共", "TOTAL", "Total", "應付總額", "應付", "總額"]
        let ignoreKeywords = ["小計", "稅項", "服務費", "稅", "折扣", "找續"]
        let lines = text.components(separatedBy: .newlines)
        var totalBest = 0.0
        var totalBestText = ""
        for line in lines {
            for keyword in totalKeywords where line.contains(keyword) {
                if let number = firstNumber(in: line), let value = Double(number), value > totalBest {
                    totalBest = value
                    totalBestText = number
                }
            }
        }
        if !totalBestText.isEmpty {
            return totalBestText
        }
        var largest = 0.0
        var largestText = ""
        for line in lines {
            if ignoreKeywords.contains(where: { line.contains($0) }) {
                continue
            }
            if let number = firstNumber(in: line), let value = Double(number), value > largest {
                largest = value
                largestText = number
            }
        }
        return largestText
    }

    private func detectCurrency(from text: String) -> String {
        if text.contains("港幣") || text.contains("港元") || text.contains("HKD") || text.contains("HK$") {
            return "HKD"
        }
        if text.contains("人民幣") || text.contains("CNY") || text.contains("元") {
            return "CNY"
        }
        if text.contains("日圓") || text.contains("円") || text.contains("JPY") {
            return "JPY"
        }
        if text.contains("美元") || text.contains("USD") {
            return "USD"
        }
        if text.contains("歐元") || text.contains("EUR") {
            return "EUR"
        }
        if text.contains("英鎊") || text.contains("GBP") {
            return "GBP"
        }
        return "HKD"
    }

    private func extractReceiptDate(from text: String) -> Date? {
        let dateFormats = ["yyyy/MM/dd", "yyyy-MM-dd", "dd/MM/yyyy", "yyyy年M月d日"]
        let datePattern = "(\\d{4}[/-]\\d{1,2}[/-]\\d{1,2})|(\\d{1,2}/\\d{1,2}/\\d{4})|(\\d{4}年\\d{1,2}月\\d{1,2}日)"
        guard let dateRegex = try? NSRegularExpression(pattern: datePattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let dateMatch = dateRegex.firstMatch(in: text, range: range),
              let dateRange = Range(dateMatch.range, in: text) else { return nil }
        let dateText = String(text[dateRange])
        var foundDate: Date? = nil
        for format in dateFormats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let value = formatter.date(from: dateText) {
                foundDate = value
                break
            }
        }
        guard let baseDate = foundDate else { return nil }
        let timePattern = "([01]\\d|2[0-3]):[0-5]\\d"
        if let timeRegex = try? NSRegularExpression(pattern: timePattern),
           let timeMatch = timeRegex.firstMatch(in: text, range: range),
           let timeRange = Range(timeMatch.range, in: text) {
            let timeText = String(text[timeRange])
            let parts = timeText.components(separatedBy: ":")
            if parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) {
                var components = Calendar.current.dateComponents([.year, .month, .day], from: baseDate)
                components.hour = hour
                components.minute = minute
                return Calendar.current.date(from: components) ?? baseDate
            }
        }
        return baseDate
    }

    private func firstNumber(in line: String) -> String? {
        let pattern = "[0-9]+(\\.[0-9]{1,2})?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        let matches = regex.matches(in: line, range: range)
        var best: String? = nil
        var bestValue = 0.0
        for match in matches {
            if let matchRange = Range(match.range, in: line) {
                let text = String(line[matchRange])
                if let value = Double(text), value > bestValue {
                    bestValue = value
                    best = text
                }
            }
        }
        return best
    }

    private func saveTransaction() {
        guard let amount = Double(amountText), amount > 0 else { return }
        let finalMerchant = merchant.isEmpty ? "收據消費" : merchant
        let amountMinor = currencyCode == "JPY" ? Int(amount.rounded()) : Int((amount * 100.0).rounded())
        let transaction = LedgerTransaction(
            createdAt: receiptDate,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: .expense,
            merchant: finalMerchant,
            category: BankMessageParser.category(merchant: finalMerchant, message: recognizedText),
            rawMessage: recognizedText.isEmpty ? nil : recognizedText,
            fingerprint: "receipt-" + UUID().uuidString,
            source: .manual,
            status: .pending,
            accountName: "現金",
            note: "收據 OCR"
        )
        transaction.ledgerName = FeatureStore.currentLedger
        modelContext.insert(transaction)
        try? modelContext.save()
        message = "已入待確認隊列。"
    }
}

// MARK: - 語音入帳

struct VoiceEntryView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var transcript = ""
    @State private var isRecording = false
    @State private var message = ""
    @State private var recognizer = VoiceRecognizer()

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                Form {
                    Section("講一句就入帳") {
                    Text("例如：「食飯六十蚊」「搭車十二蚊五毫」。辨識優先用本機，唔得先用系統服務。")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Text(transcript.isEmpty ? "（未有錄音）" : transcript)
                        .foregroundStyle(transcript.isEmpty ? Theme.secondaryText : .white)
                    Button {
                        toggleRecording()
                    } label: {
                        Label(isRecording ? "停止錄音" : "開始講", systemImage: isRecording ? "stop.circle.fill" : "mic.circle.fill")
                    }
                    .foregroundStyle(isRecording ? Theme.expense : Theme.accent)
                    if !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .listRowBackground(Theme.card)
                Section("手動輸入（語音唔得時）") {
                    TextField("例如 食飯 60", text: $transcript)
                }
                .listRowBackground(Theme.card)
                }
                .scrollContentBackground(.hidden)
                Button {
                    saveFromTranscript()
                } label: {
                    Text(transcript.isEmpty ? "先撳「開始講」錄音" : "用呢句入帳（待確認）")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
                .foregroundStyle(transcript.isEmpty ? Theme.secondaryText : .black)
                .background(transcript.isEmpty ? Theme.cardLight : Theme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .disabled(transcript.isEmpty)
                .padding(16)
            }
        }
        .navigationTitle("語音入帳")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func toggleRecording() {
        if isRecording {
            recognizer.stop()
            isRecording = false
            return
        }
        recognizer.requestPermissions { granted in
            if !granted {
                message = "冇咪高峰/語音辨識權限，請去系統設定開啟，或者手動輸入。"
                return
            }
            do {
                try recognizer.start { text in
                    transcript = text
                }
                isRecording = true
                message = "錄音緊，講完撳停止。"
            } catch {
                message = "開唔到錄音：" + error.localizedDescription
            }
        }
    }

    private func saveFromTranscript() {
        let chineseDigits: [String: String] = [
            "一": "1", "二": "2", "兩": "2", "三": "3", "四": "4", "五": "5",
            "六": "6", "七": "7", "八": "8", "九": "9", "十": "10", "百": "100"
        ]
        var normalized = transcript
        for (chinese, digit) in chineseDigits {
            normalized = normalized.replacingOccurrences(of: chinese, with: digit)
        }
        guard let parsed = BankMessageParser.parseAmountString(extractNumber(from: normalized)) else {
            message = "聽唔到金額，請講清楚啲，例如「食飯六十蚊」。"
            return
        }
        let merchant = transcript
            .replacingOccurrences(of: "蚊", with: "")
            .trimmingCharacters(in: .whitespaces)
        let transaction = LedgerTransaction(
            amountMinor: parsed.amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant.isEmpty ? "語音入帳" : merchant,
            category: BankMessageParser.category(merchant: merchant, message: transcript),
            rawMessage: transcript,
            fingerprint: "voice-" + UUID().uuidString,
            source: .manual,
            status: .pending,
            accountName: "現金",
            note: "語音入帳"
        )
        transaction.ledgerName = FeatureStore.currentLedger
        modelContext.insert(transaction)
        try? modelContext.save()
        message = "已入待確認：" + LedgerFormat.hkd(parsed.amountMinor) + "。"
    }

    private func extractNumber(from text: String) -> String {
        let pattern = "[0-9]+(\\.[0-9]{1,2})?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return "" }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if let match = regex.firstMatch(in: text, range: range),
           let matchRange = Range(match.range, in: text) {
            return String(text[matchRange])
        }
        return ""
    }
}

final class VoiceRecognizer {
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-HK"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest? = nil
    private var task: SFSpeechRecognitionTask? = nil

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
                DispatchQueue.main.async {
                    completion(status == .authorized && micGranted)
                }
            }
        }
    }

    func start(onText: @escaping (String) -> Void) throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest.shouldReportPartialResults = true
        if speechRecognizer?.supportsOnDeviceRecognition == true {
            recognitionRequest.requiresOnDeviceRecognition = true
        }
        request = recognitionRequest
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            recognitionRequest.append(buffer)
        }
        audioEngine.prepare()
        try audioEngine.start()
        task = speechRecognizer?.recognitionTask(with: recognitionRequest) { result, _ in
            if let result = result {
                DispatchQueue.main.async {
                    onText(result.bestTranscription.formattedString)
                }
            }
        }
    }

    func stop() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }
}
