import SwiftUI
import SwiftData
import PhotosUI
import Vision
import Speech
import AVFoundation

// MARK: - 收據 OCR

struct ReceiptOCRView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("appLanguage") private var appLanguage = "system"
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
    @State private var detectedDirection: TransactionDirection = .expense
    @State private var detectedTypeText = ""

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Form {
                Section(AppLanguage.text("影相 / 揀相", "Take a photo / Choose a photo", code: appLanguage)) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(AppLanguage.text("揀收據相片", "Choose receipt photo", code: appLanguage), systemImage: "photo.on.rectangle")
                    }
                    Text(AppLanguage.text("用 iPhone 本機 Vision 文字辨識，唔上傳。辨識完請核對金額先入帳。", "On-device Vision text recognition — nothing is uploaded. Please check the amount before saving.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    if isWorking {
                        ProgressView(AppLanguage.text("辨識緊…", "Recognising…", code: appLanguage))
                    }
                }
                .listRowBackground(Theme.card)
                Section(AppLanguage.text("辨識結果（可修改）", "Recognition result (editable)", code: appLanguage)) {
                    if !detectedTypeText.isEmpty {
                        Text(detectedTypeText)
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                    }
                    Picker(AppLanguage.text("類型", "Type", code: appLanguage), selection: $detectedDirection) {
                        ForEach(TransactionDirection.allCases) { direction in
                            Text(direction.localizedLabel).tag(direction)
                        }
                    }
                    .pickerStyle(.segmented)
                    TextField(AppLanguage.text("商戶", "Merchant", code: appLanguage), text: $merchant)
                    TextField(AppLanguage.text("金額", "Amount", code: appLanguage), text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker(AppLanguage.text("幣別", "Currency", code: appLanguage), selection: $currencyCode) {
                        ForEach(["HKD", "CNY", "JPY", "USD", "EUR", "GBP"], id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    if !detectedCurrencyText.isEmpty {
                        Text(AppLanguage.text("偵測到幣別：", "Detected currency: ", code: appLanguage) + detectedCurrencyText)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    DatePicker(AppLanguage.text("交易日期", "Transaction date", code: appLanguage), selection: $receiptDate, displayedComponents: [.date, .hourAndMinute])
                    if !detectedDateText.isEmpty {
                        Text(AppLanguage.text("偵測到日期：", "Detected date: ", code: appLanguage) + detectedDateText)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    if !recognizedText.isEmpty {
                        Text(recognizedText)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(8)
                    }
                    Button(AppLanguage.text("入帳（待確認）", "Save (pending)", code: appLanguage)) { saveTransaction() }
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
        .navigationTitle(AppLanguage.text("收據 OCR", "Receipt OCR", code: appLanguage))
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
            message = AppLanguage.text("讀唔到相片。", "Couldn't read the photo.")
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
            message = AppLanguage.text("辨識失敗：", "Recognition failed: ") + error.localizedDescription
            return
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        recognizedText = lines.joined(separator: "\n")
        // 轉賬單：見到轉賬 / 收款人 / 付款人就判轉賬，唔係消費；收款人做對方名。
        let transferInfo = detectTransfer(from: recognizedText)
        detectedDirection = transferInfo.isTransfer ? .transfer : .expense
        if let counterparty = transferInfo.counterparty, !counterparty.isEmpty {
            merchant = counterparty
            detectedTypeText = AppLanguage.text("偵測到轉賬，收款人：", "Transfer detected, payee: ") + counterparty
        } else if transferInfo.isTransfer {
            merchant = "銀行轉賬"
            detectedTypeText = AppLanguage.text("偵測到轉賬單", "Transfer slip detected")
        } else {
            detectedTypeText = ""
            if let first = lines.first {
                merchant = first
            }
        }
        if let parsed = BankMessageParser.parseAmountString(extractAmount(from: recognizedText)) {
            amountText = String(format: "%.2f", Double(parsed.amountMinor) / 100.0)
        } else {
            amountText = ""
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
        message = AppLanguage.text("辨識完成，請核對商戶、金額、幣別同日期。", "Recognition done. Please check the merchant, amount, currency and date.")
    }

    // MARK: - 轉賬偵測
    // 見到「轉賬 / 即時轉賬 / 收款人 / 付款人 / 轉數快」就判轉賬，唔係消費。
    // 收款人行後面嗰個名就係對方名（例如中銀轉賬單「收款人 / 賬戶 LIAN J…」）。

    private func detectTransfer(from text: String) -> (isTransfer: Bool, counterparty: String?) {
        let transferKeywords = ["轉賬", "轉帳", "即時轉賬", "轉數快", "收款人", "付款人"]
        guard transferKeywords.contains(where: { text.contains($0) }) else {
            return (false, nil)
        }
        let lines = text.components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            guard line.contains("收款人") else { continue }
            // 同行「收款人 / 賬戶 LIAN J…」：取斜線後面嘅名。
            let afterSlash = line.components(separatedBy: "/").dropFirst().joined(separator: " ")
            let candidate = afterSlash.trimmingCharacters(in: .whitespaces)
            if !candidate.isEmpty, candidate.contains(where: { $0.isLetter }) {
                return (true, candidate)
            }
            // 下一行就係名。
            if index + 1 < lines.count {
                let next = lines[index + 1].trimmingCharacters(in: .whitespaces)
                if !next.isEmpty, next.contains(where: { $0.isLetter }) {
                    return (true, next)
                }
            }
            return (true, nil)
        }
        return (true, nil)
    }

    // MARK: - 金額抽取
    // 只認兩種情況，唔可以亂拎數字：
    // 1. 標籤行：「轉賬金額 / 金額 / 總計 / 合共」等標籤後面嗰個金額。
    // 2. 後備：行入面似金額格式嘅數字（有千分位逗號，或者有小數兩位）。
    // 絕對唔認：參考編號、賬戶號碼、轉賬編號、電話等長串純數字
    // （例如 2633905140974 唔可以變成 $263）。

    private let amountLabelKeywords = ["轉賬金額", "轉帳金額", "交易金額", "總計", "合共", "應付總額", "應付", "總額", "金額", "TOTAL", "Total"]
    private let amountLineIgnoreKeywords = ["參考編號", "編號", "賬戶", "帳戶", "轉賬編號", "轉帳編號", "電話", "卡號", "熱線"]

    private func extractAmount(from text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        // 1. 標籤行優先：標籤後面嘅金額，揀最大嗰個。
        var labelBest = 0.0
        var labelBestText = ""
        for line in lines {
            if amountLineIgnoreKeywords.contains(where: { line.contains($0) }) { continue }
            for keyword in amountLabelKeywords where line.contains(keyword) {
                guard let labelRange = line.range(of: keyword) else { continue }
                let afterLabel = String(line[labelRange.upperBound...])
                if let number = amountNumber(in: afterLabel), let value = amountValue(number), value > labelBest {
                    labelBest = value
                    labelBestText = number
                }
            }
        }
        if !labelBestText.isEmpty {
            return labelBestText
        }
        // 2. 後備：全篇似金額格式嘅數字，揀最大，忽略小計 / 稅 / 折扣行。
        let ignoreKeywords = ["小計", "稅項", "服務費", "稅", "折扣", "找續"]
        var largest = 0.0
        var largestText = ""
        for line in lines {
            if amountLineIgnoreKeywords.contains(where: { line.contains($0) }) { continue }
            if ignoreKeywords.contains(where: { line.contains($0) }) { continue }
            if let number = amountNumber(in: line), let value = amountValue(number), value > largest {
                largest = value
                largestText = number
            }
        }
        return largestText
    }

    /// 喺一段文字入面搵似金額嘅數字：要有千分位逗號（10,050.00），
    /// 或者有小數兩位（10,050.00 / 349.00），純整數長串唔計。
    private func amountNumber(in text: String) -> String? {
        let pattern = "[0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{1,2})?|[0-9]+\\.[0-9]{2}"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var best: String? = nil
        var bestValue = 0.0
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let token = String(text[matchRange])
            if let value = amountValue(token), value > bestValue {
                bestValue = value
                best = token
            }
        }
        return best
    }

    private func amountValue(_ token: String) -> Double? {
        Double(token.replacingOccurrences(of: ",", with: ""))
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

    private func saveTransaction() {
        guard let amount = Double(amountText), amount > 0 else { return }
        let finalMerchant = merchant.isEmpty ? (detectedDirection == .transfer ? "銀行轉賬" : "收據消費") : merchant
        let amountMinor = currencyCode == "JPY" ? Int(amount.rounded()) : Int((amount * 100.0).rounded())
        let transaction = LedgerTransaction(
            createdAt: receiptDate,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: detectedDirection,
            merchant: finalMerchant,
            category: detectedDirection == .transfer ? .other : BankMessageParser.category(merchant: finalMerchant, message: recognizedText),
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
        // v4.1.4：確認訊息入面嘅金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
        message = AppLanguage.text("已入待確認隊列：", "Added to pending queue: ") + detectedDirection.localizedLabel + " " + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: currencyCode)) + AppLanguage.text("。", ".")
    }
}

// MARK: - 語音入帳

struct VoiceEntryView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var transcript = ""
    @State private var isRecording = false
    @State private var message = ""
    @State private var recognizer = VoiceRecognizer()

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                Form {
                    Section(AppLanguage.text("講一句就入帳", "Say it to log it", code: appLanguage)) {
                    Text(AppLanguage.text("例如：「食飯六十蚊」「搭車十二蚊五毫」。辨識優先用本機，唔得先用系統服務。", "E.g. \"食飯六十蚊\" (lunch, sixty dollars) or \"搭車十二蚊五毫\" (bus fare, twelve dollars fifty). On-device recognition is tried first, then the system service.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Text(transcript.isEmpty ? AppLanguage.text("（未有錄音）", "(No recording yet)", code: appLanguage) : transcript)
                        .foregroundStyle(transcript.isEmpty ? Theme.secondaryText : .white)
                    Button {
                        toggleRecording()
                    } label: {
                        Label(isRecording ? AppLanguage.text("停止錄音", "Stop recording", code: appLanguage) : AppLanguage.text("開始講", "Start speaking", code: appLanguage), systemImage: isRecording ? "stop.circle.fill" : "mic.circle.fill")
                    }
                    .foregroundStyle(isRecording ? Theme.expense : Theme.accent)
                    if !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .listRowBackground(Theme.card)
                Section(AppLanguage.text("手動輸入（語音唔得時）", "Type it instead (if voice doesn't work)", code: appLanguage)) {
                    TextField(AppLanguage.text("例如 食飯 60", "e.g. Lunch 60", code: appLanguage), text: $transcript)
                }
                .listRowBackground(Theme.card)
                }
                .scrollContentBackground(.hidden)
                Button {
                    saveFromTranscript()
                } label: {
                    Text(transcript.isEmpty ? AppLanguage.text("先撳「開始講」錄音", "Tap \"Start speaking\" to record first", code: appLanguage) : AppLanguage.text("用呢句入帳（待確認）", "Save this as pending", code: appLanguage))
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
        .navigationTitle(AppLanguage.text("語音入帳", "Voice entry", code: appLanguage))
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
                message = AppLanguage.text("冇咪高峰/語音辨識權限，請去系統設定開啟，或者手動輸入。", "No microphone / speech-recognition permission. Please enable it in System Settings, or type it in manually.")
                return
            }
            do {
                try recognizer.start { text in
                    transcript = text
                }
                isRecording = true
                message = AppLanguage.text("錄音緊，講完撳停止。", "Recording — tap Stop when you're done.")
            } catch {
                message = AppLanguage.text("開唔到錄音：", "Couldn't start recording: ") + error.localizedDescription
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
            message = AppLanguage.text("聽唔到金額，請講清楚啲，例如「食飯六十蚊」。", "Couldn't hear an amount. Please say it more clearly, e.g. \"食飯六十蚊\".")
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
        // v4.1.4：確認訊息入面嘅金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
        message = AppLanguage.text("已入待確認：", "Added to pending: ") + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: parsed.amountMinor, currencyCode: parsed.currencyCode)) + AppLanguage.text("。", ".")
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
