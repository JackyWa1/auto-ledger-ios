import SwiftUI
import SwiftData
import PhotosUI
import Vision
import ImageIO
import Speech
import AVFoundation

// MARK: - 收據 OCR

struct ReceiptOCRView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var batchProgress = ""
    @State private var batchResults: [String] = []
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
    // Round8：入帳去重守衛（雙擊／重掃同一張唔入兩筆）＋辨識競態代號
    // （揀相 A 未 load 完又揀 B，慢嗰張唔好覆蓋快嗰張）。
    @State private var saveGuard = CaptureSaveGuard()
    @State private var recognitionGeneration = 0
    // Overnight round39：揀咗嘅收據相縮圖跟住入帳——以前 OCR
    // 入帳唔貼相，用戶揀完相入完帳，交易冇收據憑證（見圖入帳
    // 一早有貼，兩邊唔一致）。
    @State private var receiptJPEGData: Data? = nil

    private var draftAmountMinor: Int? {
        SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode)
    }

    private var draftSignature: String? {
        guard let amountMinor = draftAmountMinor else { return nil }
        return CaptureSaveGuard.signature(
            merchant: merchant, amountMinor: amountMinor,
            currencyCode: currencyCode, date: receiptDate,
            direction: detectedDirection)
    }

    private var suspectedDuplicateCount: Int {
        guard let amountMinor = draftAmountMinor else { return 0 }
        return DuplicateDetector.suspectedDuplicates(
            merchant: merchant, amountMinor: amountMinor, date: receiptDate,
            currencyCode: currencyCode, direction: detectedDirection,
            in: FeatureStore.inCurrentLedger(transactions)
        ).count
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Form {
                Section(AppLanguage.text("收據相片", "Receipt photo", code: appLanguage)) {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 10, matching: .images) {
                        Label(AppLanguage.text("揀收據相片（可批次揀最多 10 張）", "Choose receipt photos (batch, up to 10)", code: appLanguage), systemImage: "photo.on.rectangle")
                    }
                    if !batchProgress.isEmpty {
                        HStack(spacing: 8) { ProgressView(); Text(batchProgress).font(.caption).foregroundStyle(Theme.secondaryText) }
                    }
                    ForEach(batchResults, id: \.self) { line in
                        Text(line).font(.caption).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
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
                        ForEach(["HKD", "CNY", "JPY", "KRW", "THB", "TWD", "USD", "EUR", "GBP", "SGD", "AUD", "CAD", "MOP", "NZD", "CHF", "MYR", "PHP", "IDR", "VND", "INR", "AED", "KWD", "BHD", "OMR"], id: \.self) { code in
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
                    if suspectedDuplicateCount > 0 {
                        HStack(spacing: 8) {
                            DuplicateBadgeView(count: suspectedDuplicateCount)
                            Text(AppLanguage.text("同商戶同金額、±1 日內已經有紀錄，可能係同一筆，入帳前睇清楚。", "Same merchant and amount within ±1 day already exists — this may be the same purchase. Check before saving.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button(AppLanguage.text("入帳（待確認）", "Save (pending)", code: appLanguage)) { saveTransaction() }
                        .disabled(draftAmountMinor == nil || isWorking
                            || draftSignature.map { saveGuard.alreadySaved($0) } == true)
                    if let draftSignature = draftSignature, saveGuard.alreadySaved(draftSignature) {
                        Text(AppLanguage.text("呢筆已經入咗待確認，唔會重複入帳。真係第二筆就改少少欄位（例如日期）再入。", "Already saved to pending — it will not be saved again. If this is really a second purchase, change a field (e.g. the date) first.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
        // Overnight round7：推入式表單凍結頂欄右上入帳，
        // 同表單入面嗰粒掣同一動作／disabled 條件。
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(AppLanguage.text("入帳", "Save", code: appLanguage)) {
                    saveTransaction()
                }
                .font(.headline)
                .disabled(draftAmountMinor == nil || isWorking
                    || draftSignature.map { saveGuard.alreadySaved($0) } == true)
                .accessibilityLabel(AppLanguage.text("入帳（待確認）", "Save (pending)", code: appLanguage))
            }
        }
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task {
                if newItems.count == 1, let only = newItems.first {
                    await recognize(item: only)
                } else {
                    await processBatchOCR(Array(newItems.prefix(10)))
                }
            }
        }
        .onChange(of: currencyCode) { oldCode, newCode in
            // Overnight round39：同編輯頁一致，切貨幣按新小數位
            // 重寫金額——以前 JPY 45000 切 HKD 變 HKD 45000.00，
            // 入帳差 100 倍。辨識套用嗰陣 amountText 之後會俾
            // 偵測金額覆寫，唔受影響。
            if let converted = SplitCalculator.convertedAmountText(
                amountText, from: oldCode, to: newCode) {
                amountText = converted
            }
        }
    }


    // v4.1.201 批次 OCR：逐張辨識、逐張入待確認；失敗唔阻其他；
    // saveGuard 簽名去重（同批重複／已入過跳過）。
    private func processBatchOCR(_ items: [PhotosPickerItem]) async {
        batchResults = []
        var saved = 0
        for (index, item) in items.enumerated() {
            batchProgress = AppLanguage.text("批次辨識緊 \(index + 1)/\(items.count)…", "Batch reading \(index + 1)/\(items.count)…", code: appLanguage)
            let label = AppLanguage.text("第 \(index + 1)/\(items.count) 張", "Photo \(index + 1)/\(items.count)", code: appLanguage)
            await recognize(item: item)
            guard let amountMinor = draftAmountMinor, amountMinor > 0 else {
                batchResults.append(label + AppLanguage.text("：辨識失敗／抽唔到金額，跳過（其他照處理）。", ": recognition failed / no amount, skipped (others continue).", code: appLanguage))
                continue
            }
            if let sig = draftSignature, saveGuard.alreadySaved(sig) {
                batchResults.append(label + AppLanguage.text("：疑似重複，跳過冇入帳。", ": likely duplicate, skipped.", code: appLanguage))
                continue
            }
            // 對現有交易去重（同商戶同金額同分鐘簽名）
            let existing = Set(FeatureStore.inCurrentLedger(transactions).filter { !$0.isTrashed }
                .map { CaptureSaveGuard.signature(merchant: $0.merchant, amountMinor: $0.amountMinor, currencyCode: $0.currencyCode, date: $0.createdAt, direction: $0.direction) })
            if let sig = draftSignature, existing.contains(sig) {
                batchResults.append(label + AppLanguage.text("：同現有紀錄重複，跳過冇入帳。", ": duplicates an existing record, skipped.", code: appLanguage))
                continue
            }
            saveTransaction()
            if let sig = draftSignature, saveGuard.alreadySaved(sig) {
                saved += 1
                batchResults.append(label + "：✓ " + merchant + " " + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: currencyCode)) + AppLanguage.text(" 已入待確認", " added to pending", code: appLanguage))
            } else {
                batchResults.append(label + AppLanguage.text("：儲存失敗，跳過。", ": save failed, skipped.", code: appLanguage))
            }
        }
        batchProgress = ""
        message = AppLanguage.text("批次完成：\(saved)/\(items.count) 張已入待確認，失敗／重複見上面逐張結果。", "Batch done: \(saved)/\(items.count) added to pending; failures/duplicates listed above.", code: appLanguage)
    }

    private func recognize(item: PhotosPickerItem) async {
        recognitionGeneration += 1
        let generation = recognitionGeneration
        isWorking = true
        message = ""
        defer { if generation == recognitionGeneration { isWorking = false } }
        guard let data = try? await item.loadTransferable(type: Data.self),
              data.count <= 64 * 1024 * 1024,
              let image = UIImage(data: data),
              let cgImage = image.cgImage else {
            if generation == recognitionGeneration {
                message = UserFacingError.message(.recognition, code: appLanguage)
            }
            return
        }
        // 揀相期間用戶揀咗另一張：呢張結果作廢，唔好覆蓋新嗰張。
        guard generation == recognitionGeneration else { return }
        receiptJPEGData = ReceiptImageProcessor.jpegData(from: image)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        // Round8：傳埋相片方向。以前直接用 cgImage，橫影／直影嘅
        // 收據 EXIF 方向俾忽略，Vision 當打側咗嘅圖認，成張亂碼。
        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            orientation: CGImagePropertyOrientation(image.imageOrientation),
            options: [:])
        do {
            try handler.perform([request])
        } catch {
            message = UserFacingError.message(.recognition, code: appLanguage)
            return
        }
        guard generation == recognitionGeneration else { return }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        recognizedText = lines.joined(separator: "\n")
        // 新一張相：日期唔好沿用上一張偵測到嘅舊日期。
        receiptDate = Date()
        detectedDateText = ""
        guard !recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // 認唔到任何文字唔好標籤做「辨識完成」。
            merchant = ""
            amountText = ""
            detectedTypeText = ""
            detectedCurrencyText = ""
            message = AppLanguage.text("相片入面認唔到文字，請影清楚啲、光啲再試，或者手填商戶同金額。", "No text could be read from that photo. Try a clearer, brighter photo, or fill in the merchant and amount manually.", code: appLanguage)
            return
        }
        // 轉賬單：見到轉賬 / 收款人 / 付款人就判轉賬，唔係消費；收款人做對方名。
        let transferInfo = ReceiptOCRTextParser.detectTransfer(from: recognizedText)
        if transferInfo.isTransfer {
            detectedDirection = .transfer
            if let counterparty = transferInfo.counterparty, !counterparty.isEmpty {
                merchant = counterparty
                detectedTypeText = AppLanguage.text("偵測到轉賬，收款人：", "Transfer detected, payee: ", code: appLanguage) + counterparty
            } else {
                merchant = AppLanguage.text("銀行轉賬", "Bank transfer", code: appLanguage)
                detectedTypeText = AppLanguage.text("偵測到轉賬單", "Transfer slip detected", code: appLanguage)
            }
        } else {
            merchant = ReceiptOCRTextParser.merchantCandidate(lines: lines) ?? ""
            detectedTypeText = ""
        }
        let detectedCurrency = ReceiptOCRTextParser.detectCurrency(from: recognizedText)
        currencyCode = detectedCurrency
        // 金額 token 要用偵測到嘅貨幣解讀：KRW／JPY 零小數位，唔可以一律除 100
        // （韓元 45,000 除 100 會變 450.00，入帳再乘返就錯晒）。
        if let extracted = ReceiptOCRTextParser.extractAmount(
                from: recognizedText, currencyCode: detectedCurrency),
           let minor = SplitCalculator.parseAmountMinor(
                extracted.token, currencyCode: detectedCurrency) {
            amountText = SplitCalculator.amountText(amountMinor: minor, currencyCode: detectedCurrency)
            // 退款收據（負金額／退款標籤）判收入，唔好當支出入帳。
            if extracted.isRefund, !transferInfo.isTransfer {
                detectedDirection = .income
                detectedTypeText = AppLanguage.text("偵測到退款", "Refund detected", code: appLanguage)
            } else if !transferInfo.isTransfer {
                detectedDirection = .expense
            }
        } else {
            amountText = ""
            if !transferInfo.isTransfer {
                detectedDirection = .expense
            }
        }
        detectedCurrencyText = detectedCurrency
        if let detectedDate = ReceiptOCRTextParser.extractDate(from: recognizedText) {
            receiptDate = detectedDate
            detectedDateText = LedgerFormat.dateTimeText(detectedDate)
        }
        message = AppLanguage.text("辨識完成，請核對商戶、金額、幣別同日期。", "Recognition done. Please check the merchant, amount, currency and date.", code: appLanguage)
    }

    private func saveTransaction() {
        // 經 parseAmountMinor：擋 inf／超長數字貼上令 Int() crash，KRW 零小數位。
        guard let amountMinor = SplitCalculator.parseAmountMinor(amountText, currencyCode: currencyCode) else {
            message = AppLanguage.text("金額唔啱，冇入帳。請填大過 0 嘅金額再試。", "Invalid amount — nothing was recorded. Enter an amount greater than 0 and try again.", code: appLanguage)
            return
        }
        // Round8：雙擊／重掃同一張唔入兩筆（欄位改過先再入得）。
        if let draftSignature = draftSignature, saveGuard.alreadySaved(draftSignature) {
            message = AppLanguage.text("呢筆已經入咗待確認，冇重複入帳。", "Already saved to pending — not saved again.", code: appLanguage)
            return
        }
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalMerchant = trimmedMerchant.isEmpty
            ? (detectedDirection == .transfer
                ? AppLanguage.text("銀行轉賬", "Bank transfer", code: appLanguage)
                : AppLanguage.text("收據消費", "Receipt purchase", code: appLanguage))
            : trimmedMerchant
        let transaction = LedgerTransaction(
            createdAt: receiptDate,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            direction: detectedDirection,
            merchant: finalMerchant,
            category: detectedDirection == .transfer ? .other : BankMessageParser.category(merchant: finalMerchant, message: recognizedText),
            rawMessage: recognizedText.isEmpty ? nil : String(recognizedText.prefix(4000)),
            fingerprint: "receipt-" + UUID().uuidString,
            source: .manual,
            status: .pending,
            accountName: AccountBalanceCalculator.defaultAccountName(),
            note: AppLanguage.text("收據 OCR", "Receipt OCR", code: appLanguage),
            receiptPhotoData: receiptJPEGData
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
        if let draftSignature = draftSignature {
            saveGuard.markSaved(draftSignature)
        }
        // v4.1.7：OCR 商戶名係真名但規則認唔出分類嗰陣，背景問 AI 建議分類（只傳商戶名）。
        Task { @MainActor in
            AICategorySuggester.classifyIfNeeded(transaction: transaction)
        }
        // v4.1.4：確認訊息入面嘅金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
        message = AppLanguage.text("已入待確認隊列：", "Added to pending queue: ", code: appLanguage) + detectedDirection.localizedLabel + " " + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: currencyCode)) + AppLanguage.text("。", ".", code: appLanguage)
    }
}

// MARK: - 語音入帳

struct VoiceEntryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \LedgerTransaction.createdAt, order: .reverse)
    private var transactions: [LedgerTransaction]
    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var transcript = ""
    @State private var isRecording = false
    @State private var message = ""
    @State private var recognizer = VoiceRecognizer()
    // Overnight round39：授權係 async——撳開始之後離開頁面，
    // 或者連撳兩次，舊 completion 以前照開錄音（咪一直開住、
    // 頁面已經走咗）。代號對唔上就作廢。
    @State private var recordingGeneration = 0
    // Round8：入帳去重守衛，同一句唔入兩筆（改過逐字稿先再入得）。
    @State private var saveGuard = CaptureSaveGuard()

    private var parsedAmountMinor: Int? {
        VoiceEntryParser.amountMinor(from: transcript)
    }

    private var parsedMerchant: String {
        VoiceEntryParser.merchantName(
            from: transcript,
            fallback: AppLanguage.text("語音入帳", "Voice entry", code: appLanguage))
    }

    private var parsedDirection: TransactionDirection {
        VoiceEntryParser.direction(from: transcript)
    }

    private var draftSignature: String? {
        guard let amountMinor = parsedAmountMinor else { return nil }
        // 語音簽名用逐字稿本身做身份（日期固定），唔好過咗一分鐘
        // 就俾同一句再入一次。
        return CaptureSaveGuard.signature(
            merchant: parsedMerchant + "|" + transcript, amountMinor: amountMinor,
            currencyCode: "HKD", date: Date(timeIntervalSince1970: 0),
            direction: parsedDirection)
    }

    private var suspectedDuplicateCount: Int {
        guard let amountMinor = parsedAmountMinor else { return 0 }
        return DuplicateDetector.suspectedDuplicates(
            merchant: parsedMerchant, amountMinor: amountMinor, date: Date(),
            currencyCode: "HKD", direction: parsedDirection,
            in: FeatureStore.inCurrentLedger(transactions)
        ).count
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                Form {
                    Section(AppLanguage.text("講一句就入帳", "Say it to log it", code: appLanguage)) {
                    Text(AppLanguage.text("例如：「食飯六十蚊」「搭車十二蚊五毫」「食飯三百五」「出糧三萬」。辨識優先用本機，唔得先用系統服務。", "E.g. \"lunch sixty dollars\", \"食飯六十蚊\" (lunch, sixty dollars) or \"salary thirty thousand dollars\". On-device recognition is tried first, then the system service.", code: appLanguage))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Text(transcript.isEmpty ? AppLanguage.text("（未有錄音）", "(No recording yet)", code: appLanguage) : transcript)
                        // Overnight round39：以前寫死白字，淺色主題
                        // 卡底淺色嗰陣逐字稿睇唔到。
                        .foregroundStyle(transcript.isEmpty ? Theme.secondaryText : Theme.text)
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
                    if suspectedDuplicateCount > 0 {
                        HStack(spacing: 8) {
                            DuplicateBadgeView(count: suspectedDuplicateCount)
                            Text(AppLanguage.text("同商戶同金額、±1 日內已經有紀錄，可能係同一筆，入帳前睇清楚。", "Same merchant and amount within ±1 day already exists — this may be the same purchase. Check before saving.", code: appLanguage))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let draftSignature = draftSignature, saveGuard.alreadySaved(draftSignature) {
                        Text(AppLanguage.text("呢句已經入咗待確認，唔會重複入帳。真係第二筆就改少少講法再入。", "Already saved to pending — it will not be saved again. If this is really a second purchase, change the wording slightly first.", code: appLanguage))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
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
                .disabled(transcript.isEmpty || isRecording
                    || draftSignature.map { saveGuard.alreadySaved($0) } == true)
                .padding(16)
            }
        }
        .navigationTitle(AppLanguage.text("語音入帳", "Voice entry", code: appLanguage))
        .navigationBarTitleDisplayMode(.inline)
        // Overnight round7：同底部大掣同一動作／disabled 條件。
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(AppLanguage.text("入帳", "Save", code: appLanguage)) {
                    saveFromTranscript()
                }
                .font(.headline)
                .disabled(transcript.isEmpty || isRecording
                    || draftSignature.map { saveGuard.alreadySaved($0) } == true)
                .accessibilityLabel(AppLanguage.text("用呢句入帳（待確認）", "Save this as pending", code: appLanguage))
            }
        }
        .onDisappear {
            // Round8：離開頁面要停錄音。以前 engine 繼續行，
            // 咪高峰一直開住，用戶唔知。
            // Overnight round39：授權未返就離開，completion
            // 之後唔好再開錄音。
            recordingGeneration += 1
            recognizer.stop()
            isRecording = false
        }
    }

    private func toggleRecording() {
        if isRecording {
            recordingGeneration += 1
            recognizer.stop()
            isRecording = false
            return
        }
        recordingGeneration += 1
        let generation = recordingGeneration
        recognizer.requestPermissions { granted in
            guard generation == recordingGeneration else { return }
            if !granted {
                message = AppLanguage.text("冇咪高峰/語音辨識權限，請去系統設定開啟，或者手動輸入。", "No microphone / speech-recognition permission. Please enable it in System Settings, or type it in manually.", code: appLanguage)
                return
            }
            do {
                // 英文介面用英文辨識，中文介面用廣東話辨識。
                try recognizer.start(
                    localeIdentifier: AppLanguage.isEnglish(code: appLanguage) ? "en-HK" : "zh-HK",
                    onText: { text in transcript = text },
                    onError: {
                        // 辨識中途出錯（冇聲／服務中斷）：停錄音狀態，
                        // 唔好扮仲錄緊。
                        isRecording = false
                        message = UserFacingError.message(.recording, code: appLanguage)
                    },
                    onFinished: {
                        // Overnight round39：辨識器自己完咗（講完
                        // 停頓／到時限）以前 isRecording 照 true、
                        // engine 照行，入帳掣一直灰，要用戶撳停止
                        // 先入到帳。而家自動停，逐字稿照入得。
                        isRecording = false
                        message = AppLanguage.text("錄音完成，核對逐字稿先入帳。", "Recording finished — check the transcript before saving.", code: appLanguage)
                    })
                isRecording = true
                message = AppLanguage.text("錄音緊，講完撳停止。", "Recording — tap Stop when you're done.", code: appLanguage)
            } catch {
                isRecording = false
                message = UserFacingError.message(.recording, code: appLanguage)
            }
        }
    }

    private func saveFromTranscript() {
        // 中文金額經 BankMessageParser.parseChineseAmount 直接解
        // （「食飯六十蚊」→ 6000 minor units）；英文講法
        // （sixty dollars）同方向（出糧／退款）經 VoiceEntryParser。
        guard let amountMinor = parsedAmountMinor, amountMinor > 0 else {
            message = AppLanguage.text("聽唔到金額，請講清楚啲，例如「食飯六十蚊」。", "Couldn't hear an amount. Please say it more clearly, e.g. \"食飯六十蚊\".", code: appLanguage)
            return
        }
        if let draftSignature = draftSignature, saveGuard.alreadySaved(draftSignature) {
            message = AppLanguage.text("呢句已經入咗待確認，冇重複入帳。", "Already saved to pending — not saved again.", code: appLanguage)
            return
        }
        let merchant = parsedMerchant
        let direction = parsedDirection
        let transaction = LedgerTransaction(
            amountMinor: amountMinor,
            currencyCode: "HKD",
            direction: direction,
            merchant: merchant,
            category: (transcript.contains("出糧") || transcript.contains("薪金")
                || transcript.contains("工資")
                || transcript.lowercased().contains("salary"))
                ? .salary
                : BankMessageParser.category(merchant: merchant, message: transcript),
            rawMessage: transcript,
            fingerprint: "voice-" + UUID().uuidString,
            source: .manual,
            status: .pending,
            accountName: AccountBalanceCalculator.defaultAccountName(),
            note: AppLanguage.text("語音入帳", "Voice entry", code: appLanguage)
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
        if let draftSignature = draftSignature {
            saveGuard.markSaved(draftSignature)
        }
        // v4.1.4：確認訊息入面嘅金額經 maskedBalanceText，隱藏結餘開咗就變「****」。
        message = AppLanguage.text("已入待確認：", "Added to pending: ", code: appLanguage) + direction.localizedLabel + " " + FeatureStore.maskedBalanceText(FeatureStore.convertedMinor(amountMinor: amountMinor, currencyCode: "HKD")) + AppLanguage.text("。", ".", code: appLanguage)
    }
}

final class VoiceRecognizer {
    private let audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer? = nil
    private var request: SFSpeechAudioBufferRecognitionRequest? = nil
    private var task: SFSpeechRecognitionTask? = nil
    private var tapInstalled = false
    // Overnight round39：每次 start／stop 推進代號，舊 task 嘅
    // 遲到 error／result 唔好停咗新一輪錄音或者覆寫逐字稿。
    private var generation = 0

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            // 語音辨識已經拒絕就唔好再彈咪高峰授權框騷擾用戶；
            // 佢去設定開返語音之後，下次先問咪高峰。
            guard status == .authorized else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
                DispatchQueue.main.async {
                    completion(micGranted)
                }
            }
        }
    }

    enum StartError: Error {
        case recognizerUnavailable
    }

    func start(localeIdentifier: String,
               onText: @escaping (String) -> Void,
               onError: @escaping () -> Void,
               onFinished: @escaping () -> Void = {}) throws {
        stop()
        generation += 1
        let startGeneration = generation
        // 語言唔支援／辨識器唔可用嗰陣照直報錯，唔好開住 engine
        // 扮錄緊但永遠冇逐字稿。
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-HK"))
        guard let recognizer = recognizer, recognizer.isAvailable else {
            throw StartError.recognizerUnavailable
        }
        speechRecognizer = recognizer
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            recognitionRequest.requiresOnDeviceRecognition = true
        }
        request = recognitionRequest
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            recognitionRequest.append(buffer)
        }
        tapInstalled = true
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            // 開唔到 engine 要拆 tap，唔係下次 installTap 會 crash
            // （tap already installed）。
            stop()
            throw error
        }
        task = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            // 舊一輪嘅遲到 callback 作廢，唔好掂新一輪。
            guard let self = self, self.generation == startGeneration else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                let isFinal = result.isFinal
                DispatchQueue.main.async {
                    // 排隊期間用戶停咗再開新一輪：舊逐字稿唔好
                    // 覆寫新嗰輪，更加唔好停咗新錄音。
                    guard self.generation == startGeneration else { return }
                    onText(text)
                    if isFinal {
                        self.stop()
                        onFinished()
                    }
                }
                if isFinal { return }
            }
            if error != nil {
                // 用戶自己撳停止觸發嘅取消唔係錯誤（stop() 已推進
                // 代號，上面 guard 已擋走）。
                self.stop()
                let stoppedGeneration = self.generation
                DispatchQueue.main.async {
                    guard self.generation == stoppedGeneration else { return }
                    onError()
                }
            }
        }
    }

    func stop() {
        generation += 1
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        // 無論 engine 行唔行緊都要拆 tap（start 失敗嗰陣 engine
        // 冇行但 tap 已裝，唔拆下次 installTap 就 crash）。
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        speechRecognizer = nil
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
