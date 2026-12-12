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
                        ForEach(["HKD", "CNY", "JPY", "KRW", "THB", "TWD", "USD", "EUR", "GBP"], id: \.self) { code in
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
                        .disabled(SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode) == nil)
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
            message = UserFacingError.message(.recognition, code: appLanguage)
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
            message = UserFacingError.message(.recognition, code: appLanguage)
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
        let detectedCurrency = detectCurrency(from: recognizedText)
        currencyCode = detectedCurrency
        // 金額 token 要用偵測到嘅貨幣解讀：KRW／JPY 零小數位，唔可以一律除 100
        // （韓元 45,000 除 100 會變 450.00，入帳再乘返就錯晒）。
        if let minor = SplitCalculator.parseAmountMinor(extractAmount(from: recognizedText), currencyCode: detectedCurrency) {
            amountText = SplitCalculator.amountText(amountMinor: minor, currencyCode: detectedCurrency)
        } else {
            amountText = ""
        }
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
    // 只認三種情況，唔可以亂拎數字：
    // 1. 標籤行：「轉賬金額 / 金額 / 總計 / 合共」等標籤後面嗰個金額。
    // 2. 後備：行入面似金額格式嘅數字（有千分位逗號，或者有小數兩位）。
    // 3. 純整數（例如「$50」「¥1250」）：只限嗰行含有貨幣標記嗰陣先認，
    //    而且唔認長串數字（參考編號）同日期／時間入面嘅數字。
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
                if let number = amountNumber(in: afterLabel, allowPlainInteger: lineHasCurrencyMarker(line)), let value = amountValue(number), value > labelBest {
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
            if let number = amountNumber(in: line, allowPlainInteger: lineHasCurrencyMarker(line)), let value = amountValue(number), value > largest {
                largest = value
                largestText = number
            }
        }
        return largestText
    }

    /// 行入面有冇貨幣標記：純整數金額只喺有標記嗰陣先認，
    /// 避免參考編號／年份／電話被當金額。
    private let currencyMarkers = ["HKD", "HK$", "$", "¥", "￥", "€", "£", "₩", "원", "฿", "บาท", "KRW", "THB", "TWD", "NT$", "台幣", "新台幣", "港幣", "美元", "日圓", "韓元", "韓圜", "泰銖", "泰幣", "人民幣", "歐元", "英鎊", "元"]

    private func lineHasCurrencyMarker(_ line: String) -> Bool {
        currencyMarkers.contains(where: { line.contains($0) })
    }

    /// 喺一段文字入面搵似金額嘅數字：要有千分位逗號（10,050.00），
    /// 或者有小數兩位（10,050.00 / 349.00），純整數長串唔計。
    /// allowPlainInteger 開咗嗰陣，冇小數嘅整數都認（例如「$50」「¥1250」），
    /// 但會跳過超過 7 位嘅長串數字同日期／時間入面嘅數字。
    private func amountNumber(in text: String, allowPlainInteger: Bool = false) -> String? {
        var pattern = "[0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{1,2})?|[0-9]+\\.[0-9]{2}"
        if allowPlainInteger {
            pattern += "|[0-9]+"
        }
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var best: String? = nil
        var bestValue = 0.0
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let token = String(text[matchRange])
            if allowPlainInteger, !token.contains(","), !token.contains(".") {
                if token.count > 7 { continue }
                if isDateOrTimeFragment(around: matchRange, in: text) { continue }
            }
            if let value = amountValue(token), value > bestValue {
                bestValue = value
                best = token
            }
        }
        return best
    }

    /// 純整數係咪日期／時間嘅一部分（例如「2026/12/11」「12:30」）：
    /// 前後掂住「/」「-」「:」「年」「月」「日」就當係，唔當金額。
    private func isDateOrTimeFragment(around range: Range<String.Index>, in text: String) -> Bool {
        if range.lowerBound > text.startIndex {
            let before = text[text.index(before: range.lowerBound)]
            if before == "/" || before == "-" || before == ":" || before == "月" {
                return true
            }
        }
        if range.upperBound < text.endIndex {
            let after = text[range.upperBound]
            if after == "/" || after == "-" || after == ":" || after == "年" || after == "月" || after == "日" {
                return true
            }
        }
        return false
    }

    private func amountValue(_ token: String) -> Double? {
        Double(token.replacingOccurrences(of: ",", with: ""))
    }

    private func detectCurrency(from text: String) -> String {
        // 1. 完整詞（連埋幣別代碼）優先：「美元」「歐元」都含「元」，
        //    一定唔可以先認單字「元」做人民幣。
        // Round16：台幣行先——NT$ 含「$」，以前跌落下面當港幣，
        // 台灣收據 NT$1,200 入帳變 HKD 1,200（貴四倍）。
        if text.contains("新台幣") || text.contains("台幣") || text.contains("TWD") || text.contains("NT$") {
            return "TWD"
        }
        if text.contains("美元") || text.contains("USD") || text.contains("US$") {
            return "USD"
        }
        if text.contains("歐元") || text.contains("EUR") {
            return "EUR"
        }
        if text.contains("日圓") || text.contains("日元") || text.contains("円") || text.contains("JPY") {
            return "JPY"
        }
        // 「韓元」含「元」，一定要喺單字「元」兜底之前認。
        if text.contains("韓元") || text.contains("韓圜") || text.contains("KRW") || text.contains("₩") || text.contains("원") {
            return "KRW"
        }
        if text.contains("泰銖") || text.contains("泰幣") || text.contains("THB") || text.contains("฿") || text.contains("บาท") {
            return "THB"
        }
        if text.contains("人民幣") || text.contains("CNY") || text.contains("RMB") {
            return "CNY"
        }
        if text.contains("港幣") || text.contains("港元") || text.contains("HKD") || text.contains("HK$") {
            return "HKD"
        }
        if text.contains("英鎊") || text.contains("GBP") {
            return "GBP"
        }
        // 2. 符號：「$」要睇埋上下文，有「美元」先係 USD，否則係 HKD。
        if text.contains("€") {
            return "EUR"
        }
        if text.contains("£") {
            return "GBP"
        }
        if text.contains("¥") || text.contains("￥") {
            return "JPY"
        }
        if text.contains("$") {
            return text.contains("美元") ? "USD" : "HKD"
        }
        // 3. 最後先認單字「元」：香港情境預設港幣。
        if text.contains("元") {
            return "HKD"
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
        // 經 parseAmountMinor：擋 inf／超長數字貼上令 Int() crash，KRW 零小數位。
        guard let amountMinor = SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode) else {
            message = AppLanguage.text("金額唔啱，冇入帳。請填大過 0 嘅金額再試。", "Invalid amount — nothing was recorded. Enter an amount greater than 0 and try again.", code: appLanguage)
            return
        }
        let finalMerchant = merchant.isEmpty ? (detectedDirection == .transfer ? "銀行轉賬" : "收據消費") : merchant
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
        do {
            try modelContext.save()
        } catch {
            // Round21：儲存失敗唔好報已入待確認，rollback 埋。
            modelContext.rollback()
            message = UserFacingError.message(.save, code: appLanguage)
            return
        }
        // v4.1.7：OCR 商戶名係真名但規則認唔出分類嗰陣，背景問 AI 建議分類（只傳商戶名）。
        Task { @MainActor in
            AICategorySuggester.classifyIfNeeded(transaction: transaction)
        }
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
                    Text(AppLanguage.text("例如：「食飯六十蚊」「搭車十二蚊五毫」「食飯三百五」。辨識優先用本機，唔得先用系統服務。", "E.g. \"食飯六十蚊\" (lunch, sixty dollars), \"搭車十二蚊五毫\" (bus fare, twelve dollars fifty) or \"食飯三百五\" (lunch, three-fifty). On-device recognition is tried first, then the system service.", code: appLanguage))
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
                .foregroundStyle(transcript.isEmpty ? Theme.secondaryText : .white)
                .background(transcript.isEmpty ? Theme.cardLight : Theme.accentFill)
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
                message = UserFacingError.message(.recording, code: appLanguage)
            }
        }
    }

    private func saveFromTranscript() {
        // 用 BankMessageParser.parseChineseAmount 直接解中文數字金額
        // （「食飯六十蚊」→ 6000 minor units），唔再逐字取代中文數字
        // （舊做法會將「六十」變成「610」，入錯 $610）。
        guard let amountMinor = BankMessageParser.parseChineseAmount(transcript), amountMinor > 0 else {
            message = AppLanguage.text("聽唔到金額，請講清楚啲，例如「食飯六十蚊」。", "Couldn't hear an amount. Please say it more clearly, e.g. \"食飯六十蚊\".")
            return
        }
        let merchant = merchantName(from: transcript)
        let transaction = LedgerTransaction(
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: .expense,
            merchant: merchant,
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
        do {
            try modelContext.save()
        } catch {
            // Round21：儲存失敗唔好報已入待確認，rollback 埋，
            // 逐字稿保留俾用戶再撳一次。
            modelContext.rollback()
            message = UserFacingError.message(.save, code: appLanguage)
            return
        }
        // v4.1.4：確認訊息入面嘅金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
        message = AppLanguage.text("已入待確認：", "Added to pending: ") + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: "HKD")) + AppLanguage.text("。", ".")
    }

    /// 由語音逐字稿抽商戶名：先刪走金額部份，剩低嘅文字 trim 完就係商戶名。
    /// 刪走嘅包括中文數字金額（「六十蚊」「十二蚊五毫」「十二蚊半」「半蚊」）、
    /// 冇「蚊」嘅裸金額（「三百五」「千二」「萬五」）同阿拉伯數字金額
    /// （「12.5」「$60」「60蚊」）。裸金額 pattern 要有數字黐住單位，
    /// 「百佳」「萬寧」「十字牌」呢啲單字單位商戶名唔會誤刪。
    /// 剩低係空或者只剩數字，就用「語音入帳」。
    private func merchantName(from transcript: String) -> String {
        var cleaned = transcript
        cleaned = removingMatches(pattern: "[一二兩三四五六七八九零壹貳參肆伍陸柒捌玖十拾百佰千仟萬億廿卅點幾]+[蚊元圓毫仙角毛分](?:半)?|半[蚊元圓]", from: cleaned)
        cleaned = removingMatches(pattern: "(?:[一二兩三四五六七八九零壹貳參肆伍陸柒捌玖]+[十拾百佰千仟萬億廿卅][一二兩三四五六七八九零壹貳參肆伍陸柒捌玖十拾百佰千仟萬億廿卅]*|[十拾百佰千仟萬億廿卅][一二兩三四五六七八九零壹貳參肆伍陸柒捌玖]+)", from: cleaned)
        cleaned = removingMatches(pattern: "\\$\\s*[0-9][0-9,]*(?:\\.[0-9]{1,2})?|[0-9][0-9,]*(?:\\.[0-9]{1,2})?\\s*(?:蚊|元|圓|毫|仙|HKD|HK\\$)", from: cleaned)
        cleaned = removingBareNumbers(from: cleaned)
        let trimmed = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "，,。"))
        if trimmed.isEmpty || trimmed.allSatisfy({ $0.isNumber }) {
            return AppLanguage.text("語音入帳", "Voice entry")
        }
        return trimmed
    }

    private func removingMatches(pattern: String, from text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    /// 刪走剩低嘅純阿拉伯數字（例如「食飯 60」入面嘅 60），但唔刪連字符
    /// 商戶名入面嘅數字（例如「7-11」），亦唔刪掂住英文字母嘅數字。
    private func removingBareNumbers(from text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "[0-9][0-9,]*(?:\\.[0-9]{1,2})?") else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var result = ""
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let beforeOK = matchRange.lowerBound == text.startIndex || !isAsciiLetterOrHyphen(text[text.index(before: matchRange.lowerBound)])
            let afterOK = matchRange.upperBound == text.endIndex || !isAsciiLetterOrHyphen(text[matchRange.upperBound])
            result += text[cursor..<matchRange.lowerBound]
            if beforeOK && afterOK {
                // 係獨立金額數字，刪走佢。
            } else {
                result += text[matchRange]
            }
            cursor = matchRange.upperBound
        }
        result += text[cursor...]
        return result
    }

    private func isAsciiLetterOrHyphen(_ character: Character) -> Bool {
        character == "-" || ("a" <= character && character <= "z") || ("A" <= character && character <= "Z")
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
